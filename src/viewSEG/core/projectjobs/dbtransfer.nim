## Copies records databases between local storage and the project folder.
## Backup sweeps leftover snapshots and temporaries before writing its copy.

import std/[os, strutils, times]
import ../[diskio, filesystem, inbox, jobs, log, project, threads]
import ../records/[storeprotocol, storethread, travelnames, travelstore]
from ../writeest import sizeWords

func isRecordsTemp(name: string): bool =
  ## Whether `name` is a temporary copy of the records database as the file system makes
  ## one beside it: `records.vsdb.<process id>.tmp`, with a digit and a dot before `.tmp`
  ## when that name was taken.
  const (head, tail) = (FolderCopyName & ".", ".tmp")
  if not (name.len > head.len + tail.len and name.startsWith(head) and name.endsWith(tail)):
    return false
  let middle = name.substr(head.len, name.len - tail.len - 1).split('.')
  result = middle.len in 1 .. 2 and middle[0].len > 0 and middle[0].allCharsInSet(Digits) and
    (middle.len == 1 or (middle[1].len == 1 and middle[1][0] in {'1' .. '9'}))

func isOutgoing(name: string): bool =
  ## A snapshot left on its way to a project folder: `outgoing-<pid>-<n>.vsdb` only.
  const (head, tail) = ("outgoing-", ".vsdb")
  if not (name.len > head.len + tail.len and name.startsWith(head) and name.endsWith(tail)):
    return false
  let parts = name.substr(head.len, name.len - tail.len - 1).split('-')
  result = parts.len == 2 and parts[0].len > 0 and parts[1].len > 0 and
    parts[0].allCharsInSet(Digits) and parts[1].allCharsInSet(Digits)

proc sweepOutgoing(dir: string) =
  ## Removes leftover snapshots in the local records folder. A name that is not a
  ## closed database file stays.
  if not fs.dirExists(dir): return
  try:
    for kind, path in fs.walkDir(dir):
      if kind == pcFile and isOutgoing(path.extractFilename):
        try: fs.removeClosedDb(path)
        except CatchableError: discard
  except CatchableError:
    discard

proc freeOutgoing(dir: string): string =
  ## A free `outgoing-<pid>-<n>.vsdb` in `dir`, or "" when every name tried is taken.
  let pid = Natural(getCurrentProcessId())
  for n in 0 ..< 1000:
    let path = dir / outgoingName(pid, Natural(n))
    if not fs.fileExists(path) and not fs.dirExists(path): return path

proc sweepRecordsTemps(dir: string; removed: var seq[string]) =
  ## Removes the temporary copies of the records database in `dir` that a program left
  ## (regular files with one name only: a link, a folder, a pipe, a hard link or any other name stays). Named in
  ## `removed` when gone; a file that stays or a folder that cannot be listed is left.
  try:
    for kind, path in fs.walkDir(dir):
      let name = path.extractFilename
      if kind == pcFile and isRecordsTemp(name) and fs.isPlainFile(path) and
          fs.tryRemoveFile(path):
        removed.add name
  except CatchableError:
    discard

const BackupAskMs = 30 * 60 * 1000

var importCloseAskMs* = BackupAskMs
  ## how long Import waits for the bare close; a test shortens it. A timeout gives the
  ## close up: the store stays open, or is opened again if the close already finished.

proc noteProject(to: Poster; job: JobId; severity: Severity; text: string) =
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: severity, source: "project", text: text))

const
  ImportSwapped* = "import-swapped" ## the local file is the folder's copy; reopen, drop edits
  ImportReopen* = "import-reopen"   ## this job closed the store and did not replace the file
  ImportIdle* = "import-idle"       ## nothing was closed; clear the hold, reopen a late close
  ImportCloseLeft* = "import-close-left"
    ## the close finished after the ask gave up; reopen the same file
  ImportCloseLater* = "import-close-later"
    ## the close will finish; reopen when it does
  ClosedMeanwhile* = "The project closed meanwhile."
    ## the store closed under the import
  EarlierCloseEnded* = "The records database was not replaced: the close an earlier " &
    "Import gave up ended meanwhile, and the database is opened again."
    ## what the UI says instead when a close an earlier import gave up closed that store

proc noteControl(to: Poster; job: JobId; source: string; severity: Severity; text: string) =
  ## A log the UI rewrites to source "project" after it has finished the import.
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: severity, source: source, text: text))

proc clockWords(t: Time): string =
  let c = t.local
  intToStr(c.year, 4) & "-" & intToStr(ord(c.month), 2) & "-" & intToStr(c.monthday, 2) & " " &
    intToStr(c.hour, 2) & ":" & intToStr(c.minute, 2)

func closedWords(why: string): bool =
  let w = why.toLowerAscii
  "closing" in w or "no such database" in w

func ended(text: string): string =
  if text.len == 0: "it cannot be placed."
  elif text[^1] == '.': text
  else: text & "."

proc dropSnap(path: string) =
  if path.len == 0: return
  try: fs.removeClosedDb(path)
  except CatchableError: discard

proc backupDatabaseWork*(folder, local, projectId: string; access: RecordsAccess; disk: ptr DiskIo;
    to: Poster): JobWork {.jobMaker.} =
  ## Copies the open project's records database into `folder` as `records.vsdb`.
  ## The snapshot is made in `local` and placed only into `folder`, the folder captured
  ## when the backup was asked. A second start is the caller's to refuse. A cancel
  ## asked for before the rename leaves the earlier copy and says the backup was
  ## stopped; one that arrives after the rename is told as backed up. A backup
  ## that cannot place its copy posts the reason and fails the job.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      var snap = ""
      var ownSnap = false
      proc stopped() {.noreturn.} =
        noteProject(to, ctx.id, sevWarning, "The backup was stopped.")
        raise newException(JobCancelledError, "cancelled")
      proc failed(words: string) {.noreturn.} =
        noteProject(to, ctx.id, sevWarning, words)
        raise newException(ReportedJobError, words)
      proc notCopied(why: string) {.noreturn.} =
        failed("The records database was not copied: " & ended(why))
      try:
        if ctx.cancelled: stopped()
        ctx.setPhase("Removing a leftover temporary")
        var removed: seq[string] = @[]
        sweepRecordsTemps(folder, removed)
        sweepOutgoing(local)
        if ctx.cancelled: stopped()
        ctx.setPhase("Writing the snapshot")
        if ctx.cancelled: stopped()
        let fence = access.link.ask(fenceRequest(access.store), jobAskMs)
        if fence.kind == akUnavailable or closedWords(fence.why):
          failed("The project closed meanwhile.")
        if fence.kind == akFailed: notCopied(fence.why)
        try:
          fs.createDir(local)
        except CatchableError as e:
          notCopied(e.msg)
        snap = freeOutgoing(local)
        if snap.len == 0: notCopied("no free name for the snapshot")
        let ans = access.link.ask(backupRequest(access.store, snap, projectId), BackupAskMs)
        if ans.kind == akTimeout: notCopied("no answer within 30 minutes")
        if ans.kind == akUnavailable or closedWords(ans.why):
          failed("The project closed meanwhile.")
        if ans.kind != akOk: notCopied(ans.why)
        ownSnap = true
        let target = folder / FolderCopyName
        var expect = ""
        try:
          expect = copyStamp(target)
        except CatchableError as e:
          notCopied(e.msg)
        if ctx.cancelled: stopped()
        ctx.setPhase("Placing the copy")
        let placed = disk.placeDbWait(snap, target, expect, documentOf(folder), ctx)
        if not placed.queued:
          if ctx.cancelled: stopped()
          notCopied(if placed.error.len > 0: placed.error else: "the disk thread has stopped")
        ownSnap = false
        if placed.outcome == plWritten:
          var words = "Backed up the records database"
          try:
            words.add " (" & sizeWords(fs.getFileSize(target)) & ")"
          except CatchableError:
            discard
          noteProject(to, ctx.id, sevInfo, words & ".")
        elif ctx.cancelled:
          stopped()
        elif placed.outcome == plMoved:
          failed("The project folder's file changed meanwhile, so it was not replaced.")
        else:
          notCopied(placed.error)
      finally:
        if ownSnap: dropSnap(snap)

proc importDatabaseWork*(folder, recordsPath, projectId: string; access: RecordsAccess;
    disk: ptr DiskIo; to: Poster): JobWork {.jobMaker.} =
  ## Replaces the local records file `recordsPath` with the copy in `folder`. The copy
  ## is read into a local temporary, checked on the store thread, and placed only after
  ## that store is closed without a write-back. Nothing in `folder` is written or
  ## deleted. A cancel before the rename leaves the local file as it was. An import
  ## that cannot replace it posts the reason and fails the job.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      var snap = ""
      var ownSnap = false
      var failureSource = ImportIdle
      proc failed(source, text: string) {.noreturn.} =
        noteControl(to, ctx.id, source, sevWarning, text)
        raise newException(ReportedJobError, text)
      proc notReplaced(why: string) {.noreturn.} =
        failed(failureSource, "The records database was not replaced: " & ended(why))
      proc unreadable(why: string) {.noreturn.} =
        failed(failureSource, "The folder's copy could not be read, so it was not imported. " &
          ended(why))
      proc stopped() {.noreturn.} =
        noteControl(to, ctx.id, failureSource, sevWarning, "The import was stopped.")
        raise newException(JobCancelledError, "cancelled")
      try:
        ctx.setPhase("Checking the copy")
        if ctx.cancelled: stopped()
        let source = folder / FolderCopyName
        if not fs.fileExists(source):
          failed(failureSource, "the project folder has no records copy")
        var before = ""
        try:
          before = copyStamp(source)
        except CatchableError as e:
          unreadable(e.msg)
        if before.len == 0:
          failed(failureSource, "the project folder has no records copy")
        let fence = access.link.ask(fenceRequest(access.store), jobAskMs)
        if fence.kind == akUnavailable or closedWords(fence.why):
          failed(failureSource, ClosedMeanwhile)
        if fence.kind == akFailed: notReplaced(fence.why)
        let localDir = recordsPath.parentDir
        fs.createDir(localDir)
        snap = freeOutgoing(localDir)
        if snap.len == 0: notReplaced("no free name for the copy")
        try:
          fs.copyClosedDb(source, snap)
        except CatchableError as e:
          unreadable(e.msg)
        ownSnap = true
        var after = ""
        try:
          after = copyStamp(source)
        except CatchableError as e:
          unreadable(e.msg)
        if after != before:
          failed(failureSource, "The folder's copy changed while being read, so it was not imported.")
        var copiedAt = "not there"
        var copiedSize = ""
        try:
          let info = fs.getFileInfo(source)
          copiedAt = clockWords(info.lastWriteTime)
          copiedSize = sizeWords(info.size)
        except CatchableError:
          discard
        let looked = access.link.ask(inspectRequest(access.store, snap, projectId),
          BackupAskMs)
        if looked.kind == akTimeout: notReplaced("no answer within 30 minutes")
        if looked.kind == akUnavailable or closedWords(looked.why):
          failed(failureSource, ClosedMeanwhile)
        if looked.kind != akOk:
          if looked.inspectProblem != 0:
            failed(failureSource, importRefusal(CopyProblem(looked.inspectProblem)))
          notReplaced(looked.why)
        ctx.setPhase("Replacing the local database")
        if ctx.cancelled: stopped()
        let closed = access.link.ask(
          closeRequest(access.store, truncate = true), importCloseAskMs)
        if closed.kind == akTimeout:
          let dropped = access.link.ask(dropCloseRequest(access.store), jobAskMs)
          let words = "The records database was not replaced: the close did not answer " &
            "in time, so it was given up."
          let source = if dropped.kind == akOk: ImportIdle
                       elif dropped.kind == akTimeout or "closing" in dropped.why.toLowerAscii:
                         ImportCloseLater
                       else: ImportCloseLeft
          failed(source, words)
        if closed.kind == akUnavailable or closedWords(closed.why):
          failed(failureSource, ClosedMeanwhile)
        if closed.kind != akOk: notReplaced(closed.why)
        failureSource = ImportReopen
        if ctx.cancelled: stopped()
        let expect = copyStamp(recordsPath)
        let placed = disk.placeDbWait(snap, recordsPath, expect, "", ctx)
        if not placed.queued:
          if ctx.cancelled: stopped()
          notReplaced(if placed.error.len > 0: placed.error else: "the disk thread has stopped")
        ownSnap = false
        if placed.outcome == plWritten:
          var words = "Imported the records database (copy from " & copiedAt
          if copiedSize.len > 0: words.add ", " & copiedSize
          words.add ")."
          noteControl(to, ctx.id, ImportSwapped, sevInfo, words)
        elif ctx.cancelled:
          stopped()
        elif placed.outcome == plMoved:
          failed(failureSource, "The records database changed meanwhile, so it was not replaced.")
        else:
          notReplaced(placed.error)
      except JobCancelledError, ReportedJobError:
        raise
      except CatchableError as e:
        notReplaced(e.msg)
      finally:
        if ownSnap: dropSnap(snap)
