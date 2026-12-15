## The jobs of a project (docs/project.md), each off the UI thread: a project
## folder may be on a drive that does not answer, and its survey is large.
##
## - `inspectProjectWork` checks the document, lock and writability before a restart.
##   It leaves the new copy to open the project and keep its lock.
## - `openProjectWork` (interactive lane) reads the project document, takes
##   the lock between programs, reads the project's window arrangement,
##   removes leftover shot-log and survey write files, and looks at its data folders
##   and at its survey files' originals; with a
##   `NewProject`, it makes the folder, takes its lock before writing the document, and copies in
##   what the program remembers about the files of its data folders.
## - `keepSurveyWork` (background lane) copies the survey files imported
##   into the project and writes `survey.bin` from the copies;
##   `updateSurveyWork` copies the originals that changed again.
## - `clearSurveyWork` (background lane) takes the survey's copies and
##   `survey.bin` out of the project folder again (Clear survey).
## - `restoreWork` (background lane) makes the survey from `survey.bin`: the
##   map's layers (`mkSurvey`, one per file) and the joins' geometry
##   (`pnSurvey`), placed into the project's system, without reading a survey file.
## - `planWork` (interactive lane) works out a file's join with the project's
##   survey as the import does, from the geometry already made
##   (`mkJoining`): every file opened in a project is matched without the
##   import's window.
## - `lookWork` looks at the data folders and originals again;
##   `unlockWork` lets the lock go.
## - `backupDatabaseWork` (background lane) copies the open project's records
##   database into the project folder as `records.vsdb`, when the user asks.
## - `importDatabaseWork` (background lane) replaces that local database with
##   the folder's copy, when the user asks. It never writes the project folder.
##
## What they find is posted as `mkProject` (`ProjectNews`).

import std/[locks, math, monotimes, options, os, sequtils, strutils, sysrand, times]
when not defined(windows):
  from std/posix import ENOENT, ENOTDIR
from numbertext import toFloatGuarded
from command import coAgent, coWindow
import parseSEG
from coordreport import discardFlaggedInput
import coords, diskio, displaypresets, filejobs, filekinds, filesystem, identity, inbox, jobs, join,
  layouts, log, ofile, persist, processing, project, projectnif, session, shotlogjobs, survey,
  surveycrs, surveyjobs, surveystore, threads, vendormaps
import app/[defaultproject, relaunch, surveygrids]
import records/[jobqueries, storeprotocol, storethread, travelnames, travelstore]
from writeest import sizeWords

type NewProject* = object
  ## What Project > New project makes.
  name*: string
  data*: seq[string] ## the data folders, absolute
  presets*: seq[DisplayPreset]
  takePresets*: bool
  processing*: Processing
  takeProcessing*: bool

proc post(to: Poster; job: JobId; news: sink ProjectNews) =
  to.post Msg(job: job, kind: mkProject, news: news)

proc writeWhole(path, text: string) =
  ## `text` written to `path` atomically (`fs.writeTextAtomic`).
  fs.writeTextAtomic(path, text)

proc lookPlace*(p: ProjectPath; dir: string): PlaceLook =
  ## Where data folder `p` of the project in `dir` is now.
  result = PlaceLook(state: psMissing)
  for c in p.candidates(dir):
    if fs.dirExists(c): return PlaceLook(state: psFound, path: c)

proc lookOriginal*(c: SurveyCopy; dir: string;
    progress: proc (done, total: int64): bool {.gcsafe.} = nil): OriginalLook =
  ## Where survey file `c`'s original is now, and whether its content
  ## changed since it was copied into the project in `dir`: by its size and
  ## the hash of its first and last 64 KiB, and, when those agree but its
  ## modification time moved, by the hash of every byte against the copy's
  ## (read with `progress`, which may raise to stop). A file touched, renamed
  ## or copied with its content as it was has not changed (`confirmed` when
  ## its time moved: the new time is then the one to record); one whose
  ## content differs has, whatever its time says.
  result = OriginalLook(state: osNotFound)
  for path in c.original.candidates(dir):
    if path.len > 0 and fs.fileExists(path):
      try:
        var t: Time
        let id = quickIdentity(path, t)
        result = OriginalLook(state: osAsCopied, path: path, size: id.size, modified: t)
        if id.size != c.size or id.quick != c.quick: result.state = osChanged
        elif t != c.modified and c.full != 0:
          if t == c.changedModified: result.state = osChanged # found so, as it stands now
          elif fullHash(path, progress) != c.full:
            result.state = osChanged # other content between
            result.readChanged = true
          else: result.confirmed = true
        return
      except IOError, OSError:
        discard

proc looks(doc: ProjectDoc; dir: string; folders: var seq[PlaceLook];
    originals: var seq[OriginalLook]) =
  ## The data folders looked at; the originals only listed as not looked at
  ## yet (`originalsWork` does that: they may be large, or on a drive that does
  ## not answer, and no open waits for them).
  for p in doc.data: folders.add lookPlace(p, dir)
  for c in doc.survey: originals.add OriginalLook(state: osLooking)

proc hostName(): string =
  result = getEnv("HOSTNAME")
  if result.len == 0: result = getEnv("COMPUTERNAME")
  if result.len == 0:
    try: result = fs.readFile("/etc/hostname").strip
    except IOError, OSError: discard

proc realPath(path: string): string =
  ## `path` with its links resolved when it exists, as given when it does
  ## not: a job compares a project's folder with its data folders by these
  ## (a link to a data folder is that folder). Worker-only: it reads the disk.
  result = path
  if fs.dirExists(path) or fs.fileExists(path):
    try: result = fs.expandFilename(path)
    except OSError: discard

const IgnoredFolderFiles = [".ds_store", "desktop.ini", "thumbs.db"]
  ## the files a file manager leaves in a folder: a folder holding only these
  ## is empty (lower case)

proc isEmptyFolder(dir: string): bool =
  # The lock is already held. Only it and the file manager's files may be present.
  for kind, path in fs.walkDirChecked(dir):
    let name = path.extractFilename
    if kind != pcFile or (cmpPaths(name, LockName) != 0 and
        name.toLowerAscii notin IgnoredFolderFiles): return false
  true

proc newProjectId*(): string =
  ## A random id for a new project: 32 lower-case hexadecimal characters.
  result = newStringOfCap(32)
  for b in urandom(16): result.add toHex(int(b), 2).toLowerAscii

type ProjectCreation = object
  dirs, files: seq[string]
  rootDirs: int ## the prefix of dirs ending at the destination, before its subfolders

proc takeBack(made: ProjectCreation; lockPath: string; lock: var FileLock): seq[string] =
  defer: fs.unlock(lock)
  for i in countdown(made.files.high, 0):
    if not fs.tryRemoveFile(made.files[i]): result.add made.files[i]
  for i in countdown(made.dirs.high, made.rootDirs):
    if not fs.tryRemoveEmptyDir(made.dirs[i]): result.add made.dirs[i]
  if not fs.tryRemoveCreatedLock(lockPath, lock): result.add lockPath
  # The lock's containing folder can only be empty after its entry is gone.
  for i in countdown(made.rootDirs - 1, 0):
    if not fs.tryRemoveEmptyDir(made.dirs[i]): result.add made.dirs[i]

proc makeProjectDir(dir: string; made: var ProjectCreation) =
  var missing = @[dir]
  for parent in parentDirs(dir, inclusive = false):
    if fs.dirExists(parent): break
    missing.add parent
  for i in countdown(missing.high, 0):
    let folder = missing[i]
    if not fs.existsOrCreateDir(folder): made.dirs.add folder

proc checkFolderFree(dir: string) =
  ## Raises when a project is already in `dir` or `dir` is not empty.
  if fs.fileExists(documentOf(dir)):
    raise newException(IOError, "there is a project in " & dir & " already")
  if not isEmptyFolder(dir):
    raise newException(IOError, "the folder " & dir & " is not empty: a project is made in " &
      "an empty folder, or in a new one")

proc makeProject(dir: string; np: NewProject; made: var ProjectCreation): ProjectDoc =
  checkFolderFree(dir) # again under the lock: the folder may have been filled meanwhile
  for part in [SurveyFolder, SurveyCopies, CacheFolder, VendorFolderName]:
    makeProjectDir(dir.partOf(part), made)
  result = ProjectDoc(id: newProjectId(), name: np.name, created: getTime())
  for d in np.data:
    if result.data.len < MaxProjectData: result.data.add placeOf(dir, d)
  if np.takePresets: (result.displayPresets, result.hasPresets) = (np.presets, true)
  if np.takeProcessing: (result.processing, result.hasProcessing) = (np.processing, true)
  let doc = documentOf(dir)
  writeWhole(doc, projectDocument(result))
  made.files.add doc
  for (name, text) in VendorNotes:
    let note = dir.partOf(VendorFolderName) / name
    writeWhole(note, text)
    made.files.add note

proc prepareVendorFolder(dir: string) =
  ## The project's `vendormaps` folder and its notes, made when they are not
  ## there (a project made by an older program); what cannot be made is left,
  ## and nothing says so. Never replaces a file.
  let folder = dir.partOf(VendorFolderName)
  try:
    if not fs.dirExists(folder): fs.createDir(folder)
    for (name, text) in VendorNotes:
      if name == VendorReadmeName and fs.fileExists(folder / "README.md"): continue # one note
      if not fs.fileExists(folder / name): writeWhole(folder / name, text)
  except CatchableError:
    discard

var
  releasing: seq[tuple[id: int; dir: string; lock: FileLock]]
    ## the locks that are to be let go by a job queued but not yet run
  releasingNext = 0
  releasingGuard: Lock

initLock releasingGuard

proc stageRelease*(dir: string; lock: FileLock): int =
  ## Notes that `lock` of the project in `dir` is to be let go by `unlockWork(id)`: a program
  ## that opens that project first lets it go itself, so that a project closed and opened at
  ## once is not found held by the program that has just closed it.
  withLock releasingGuard:
    inc releasingNext
    result = releasingNext
    {.cast(gcsafe).}:
      releasing.add (releasingNext, dir, lock)

proc letGo(id: int; dir: string) =
  ## Lets go the staged lock `id`, or every one staged for `dir` when `id` is 0.
  var mine: seq[FileLock] = @[]
  withLock releasingGuard:
    {.cast(gcsafe).}:
      var kept: seq[tuple[id: int; dir: string; lock: FileLock]] = @[]
      for r in releasing:
        if (id != 0 and r.id == id) or (id == 0 and r.dir == dir): mine.add r.lock
        else: kept.add r
      releasing = kept
  for l in mine.mitems: fs.unlock(l)

proc letGoStaged*() =
  ## Lets go every lock `stageRelease` noted and no job let go yet: at a quit, so that the
  ## program started after it (a project change) finds none of them held.
  var mine: seq[FileLock] = @[]
  withLock releasingGuard:
    {.cast(gcsafe).}:
      for r in releasing: mine.add r.lock
      releasing.setLen 0
  for l in mine.mitems: fs.unlock(l)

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

func projectRefusal(name, dir, why: string): string =
  let shown = if name.len > 0: name else: untitled(dir)
  "The project " & shown & " (" & dir & "): " & why & "; it was not opened."

proc projectOpenProblem(available: bool; failure: string; version: int; owner: Owner): string =
  if not available and failure.len > 0:
    result = "the project's lock file cannot be opened (" & failure & ")"
  elif not available:
    result = owner.words & " has it open"
  elif version > ProjectVersion:
    result = "a newer viewSEG made it"

proc refusedOpen*(name, dir: string; lock: FileLock; version: int; owner: Owner): string =
  ## The one sentence when the project in `dir` cannot be written; "" when it can.
  ## Names the project and the cause, and ends "it was not opened".
  let reason = projectOpenProblem(lock.locked, lock.failure, version, owner)
  if reason.len > 0: result = projectRefusal(name, dir, reason)

proc folderWriteProblem(dir: string; made: var ProjectCreation): string =
  # An old lock file can be writable while the directory denies new files.
  # Use the same exclusive temporary creation as a project layout save.
  var f: File
  try:
    let probe = fs.createTemporary(f, dir / ProjectLayoutName)
    made.files.add probe
    try:
      fs.closeChecked(f, probe)
    finally:
      fs.removeFile(probe)
      discard made.files.pop()
  except IOError, OSError:
    result = getCurrentExceptionMsg().splitLines()[0]

proc projectDocumentExists(path: string): bool =
  ## A missing document is distinct from a document that cannot be inspected.
  try:
    let info = fs.getFileInfo(path)
    result = info.kind in {pcFile, pcLinkToFile} and not info.isSpecial
  except OSError as e:
    when defined(windows):
      let missing = e.errorCode in [2'i32, 3] # ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
    else:
      let missing = e.errorCode in [ENOENT, ENOTDIR]
    if not missing:
      raise newException(IOError, ProjectFileName & " cannot be read (" & e.msg.splitLines()[0] & ")")

proc sweepTemporaries(dir: string; recorded: openArray[SurveyCopy]; problems: var seq[string];
    inputs: seq[string])

proc readOrMakeProject(ctx: JobContext; dir: string; make, orMake: bool;
    np: NewProject; probe = false): ProjectNews =
  result = ProjectNews(dir: dir, kind: pnOpened, created: make)
  var made = ProjectCreation()
  let lockPath = dir / LockName
  {.cast(gcsafe).}:
    try:
      let doc = documentOf(dir)
      if not make:
        let exists = projectDocumentExists(doc)
        result.created = orMake and not exists
        if not exists and not result.created:
          raise newException(IOError, "there is no " & ProjectFileName)
      ctx.setPhase(if result.created: "making the project" else: "reading the project")
      if result.created:
        result.doc.name = np.name
        for d in np.data:
          if realPath(dir).isInside(realPath(d)):
            raise newException(IOError, "it would be inside its data folder " & d &
              ", and data folders are never written to")
        if fs.dirExists(dir): checkFolderFree(dir) # before the lock: a refusal leaves no lock
        else: makeProjectDir(dir, made)
        made.rootDirs = made.dirs.len
      else:
        var text = ""
        let why = readDocument(doc, text)
        if why.len > 0: raise newException(IOError, ProjectFileName & " cannot be read (" &
          why & ")")
        result.doc = readProject(text, ProjectFileName, result.problems)
      var check: LockProbe
      if probe:
        check = fs.probeLockFile(lockPath)
      else:
        letGo(0, dir) # (a close of this project not yet carried out: see `stageRelease`)
        result.lock = fs.lockFile(lockPath, initDuration(), trackCreation = result.created)
        check = LockProbe(available: result.lock.locked, failure: result.lock.failure)
      if not check.available:
        try: result.owner = readOwner(fs.readFile(dir / OwnerName))
        except CatchableError: discard
      result.refusal = projectOpenProblem(check.available, check.failure, result.doc.version,
        result.owner)
      if result.refusal.len == 0:
        if result.created: result.doc = makeProject(dir, np, made)
        let why = folderWriteProblem(dir, made)
        if why.len > 0:
          result.refusal = "the project folder cannot be written (" & why & ")"
      if result.doc.name.len == 0: result.doc.name = untitled(dir)
      if result.refusal.len > 0:
        if result.created:
          let left = made.takeBack(lockPath, result.lock)
          if left.len > 0: result.refusal.add "; could not remove " & left.join(", ")
        else:
          fs.unlock(result.lock)
        ctx.setPhase(result.refusal)
        return
      if probe: return
      prepareVendorFolder(dir)
      try:
        writeWhole(dir / OwnerName, ownerDocument(Owner(host: hostName(),
          user: getEnv("USER", getEnv("USERNAME")), pid: getCurrentProcessId(),
          since: getTime())))
      except CatchableError:
        discard # a note only
      var inputs: seq[string] = @[]
      for f in result.doc.importing: inputs.add f.original.candidates(dir)
      sweepTemporaries(dir, result.doc.survey, result.problems, inputs)
      let layout = dir / ProjectLayoutName
      if fs.fileExists(layout):
        let l = loadLayoutFile(layout)
        if l.found:
          result.layout = l.layout.imgui
          result.windows = l.layout.windows
          result.layoutFound = true
        for n in l.notes: result.problems.add n.text
      ctx.setPhase "looking at its folders"
      looks(result.doc, dir, result.folders, result.originals)
      let store = dir.partOf(SurveyStoreName)
      result.storeThere = result.doc.hasStore and fs.fileExists(store) and
        fs.getFileSize(store) == result.doc.store.bytes
    except JobCancelledError:
      if result.lock.locked: fs.unlock(result.lock)
      raise
    except CatchableError as e:
      result.failure = e.msg.splitLines()[0]
      if result.created:
        let left = made.takeBack(lockPath, result.lock)
        if left.len > 0: result.failure.add "; could not remove " & left.join(", ")
      else:
        fs.unlock(result.lock)

proc postResult(to: Poster; ctx: JobContext; news: sink ProjectNews; failure: string) =
  discard ctx.progress(1, 1)
  to.post(ctx.id, news)
  if failure.len > 0:
    raise newException(ReportedJobError, failure)

proc openProjectWork*(dir: string; to: Poster; make = false; np = NewProject();
    writes: ptr DiskIo = nil; orMake = false): JobWork {.jobMaker.} =
  ## Opens a project on a job and posts its document and lock. With `make` it locks the
  ## destination and makes the project if the folder is empty. With `orMake` it makes
  ## the project only if there is no project document.
  ## On a creation failure, removes the new files and empty folders it made and names
  ## any it could not remove in the error. It holds any lock it took through cleanup
  ## and only removes a lock file it made.
  ## With `writes`, it waits for earlier writes, including a fast reopen's project save.
  ## An open that is refused posts the reason and fails the job.
  ## After taking the lock, it removes abandoned survey backups and temporaries.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if not make and writes != nil: writes.flush()
    var news = readOrMakeProject(ctx, dir, make, orMake, np)
    if news.refusal.len > 0:
      news.refusal = projectRefusal(news.doc.name, dir, news.refusal)
    let failure = news.failure & news.refusal
    to.postResult(ctx, news, failure)

func requestedProjectFailure(dir, reason: string): string =
  reason & "\nCannot open the project " & dir & "."

proc inspectProjectWork*(dir: string; to: Poster): JobWork {.jobMaker.} =
  ## Checks whether `dir` can open, including a temporary write in its folder.
  ## Posts `pnInspected` with the problem, or an empty one: a project that cannot be
  ## written gets the one sentence of an open in this program ("The project <name>
  ## (<dir>): <why>; it was not opened."). A problem also fails the job.
  ## A successful check leaves project ownership for the program that opens it.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let inspected = readOrMakeProject(ctx, dir, false, false, NewProject(), probe = true)
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    let failure =
      if inspected.failure.len > 0: requestedProjectFailure(dir, inspected.failure)
      elif inspected.refusal.len > 0: projectRefusal(inspected.doc.name, dir, inspected.refusal)
      else: ""
    to.postResult(ctx, ProjectNews(dir: dir, kind: pnInspected, openProblem: failure), failure)

proc isStartupProject(path, dir, defaultDir: string): bool =
  if dir != path or dir == defaultDir: return true
  try:
    result = projectDocumentExists(documentOf(dir)) or fs.fileExists(dir / LockName)
  except IOError:
    result = true # Opening the project reports the document error.

proc startProjectWork*(request: StartRequest; paths: seq[string]; gap: ProjectGap;
    np: NewProject; keepRefusal: string; to: Poster): JobWork {.jobMaker.} =
  ## Classifies startup paths and opens the chosen project on the same job.
  ## On refusal, opens the default and returns the first reason with the result: a
  ## requested project that cannot be written gets the one sentence of an open in this
  ## program ("The project <name> (<dir>): <why>; it was not opened.").
  ## The refusal fails the job even when the default opens.
  ## The opened project's abandoned survey backups and temporaries are removed.
  ## If creation of a new default fails, takes back what it just made and reports any leftovers.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var classified: seq[StartPath] = @[]
    for path in paths:
      let dir = projectDirOf(path)
      let project = if isStartupProject(path, dir, request.defaultProject): dir else: ""
      classified.add StartPath(path: path, project: project)
    var choice = chooseStartProject(request, classified)
    let asked = choice.dir
    var news = ProjectNews(kind: pnOpened)
    var refusal = ""

    proc tryProject(dir: string; makeDefault: bool; denied: string): ProjectNews =
      if denied.len > 0:
        result = ProjectNews(kind: pnOpened, dir: dir, failure: denied)
      else:
        result = readOrMakeProject(ctx, dir, false, makeDefault, np)
      if result.failure.len == 0 and result.refusal.len > 0:
        result.failure =
          if makeDefault: gap.failureWords(dir, result.refusal, result.created)
          else: projectRefusal(result.doc.name, dir, result.refusal)
      elif result.failure.len > 0:
        if makeDefault and denied.len == 0:
          result.failure = gap.failureWords(dir, result.failure, result.created)
        else:
          result.failure = requestedProjectFailure(dir, result.failure)

    if asked.len > 0:
      let denied = if choice.by == coAgent: keepRefusal else: ""
      news = tryProject(asked, choice.makeDefault, denied)
      if news.failure.len > 0 and request.defaultProject.len > 0 and
          (not choice.makeDefault or denied.len > 0):
        refusal = news.failure
        choice.by = coWindow
        news = tryProject(request.defaultProject, true, "")
    if news.failure.len > 0 and refusal.len > 0:
      news.failure = refusal & "\n\n" & news.failure
      refusal = ""
    let failure = news.failure & refusal
    news.startup = some(StartProjectNews(files: move choice.files, quiet: choice.quiet,
      useOrigin: choice.by != coWindow, refusal: move refusal))
    to.postResult(ctx, news, failure)

proc lookWork*(dir: string; doc: ProjectDoc; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that looks at the data folders of the project in
  ## `dir` again (`pnLooked`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnLooked)
    {.cast(gcsafe).}:
      looks(doc, dir, news.folders, news.originals)
    news.originals.setLen 0
    to.post(ctx.id, news)

proc originalsWork*(dir: string; doc: ProjectDoc; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job (the lane of hashes) that looks at the survey
  ## originals of the project in `dir` (`pnOriginals`): their size and ends,
  ## and, when their time moved, every byte against the copy's, with
  ## progress; a cancel stops it between files and within a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnOriginals)
    {.cast(gcsafe).}:
      for i, c in doc.survey:
        ctx.setPhase "looking at " & c.original.displayName
        if not ctx.progress(i, doc.survey.len): raise newException(JobCancelledError, "cancelled")
        if c.original.path.startsWith("survey/made/"):
          news.originals.add OriginalLook(state: osAsCopied) # made by the program: no original
        else: news.originals.add lookOriginal(c, dir, proc (done, total: int64): bool =
          if not ctx.progress(done, total): raise newException(JobCancelledError, "cancelled")
          true)
    discard ctx.progress(doc.survey.len, doc.survey.len)
    to.post(ctx.id, news)

proc unlockWork*(id: int): JobWork {.jobMaker.} =
  ## The work of a job that lets a project's lock go (a close on a share
  ## may take a moment); nothing when the program that opens the project has done it.
  result = proc (ctx: JobContext) {.gcsafe.} =
    letGo(id, "")

proc stopAtCancel(ctx: JobContext; done, total: int64): bool =
  ## A progress callback for `fullHash`: a cancel stops the job.
  if not ctx.progress(done, total): raise newException(JobCancelledError, "cancelled")
  true

proc copyIn(ctx: JobContext; dir, source, name: string; tmps: var seq[(string, string)]):
    string =
  ## Copies `source` for the project's survey copies as `name`, in pieces,
  ## each one a place for a cancel (the temporary file is removed then); its
  ## path relative to the project folder. The copy is written beside its
  ## place, to a temporary file named for the job (no other job's is the
  ## same), noted in `tmps` (temporary, final): `commitCopies` puts it in
  ## place once the survey that reads it is written.
  result = SurveyCopies & "/" & name
  let dest = dir.partOf(result)
  let tmp = dest & "." & $int(ctx.id) & ".tmp"
  fs.createDir(dest.parentDir)
  tmps.add (tmp, dest)
  var (src, dst) = (File(nil), File(nil))
  if not fs.open(src, source, fmRead): raise newException(IOError, "cannot read " & source)
  try:
    if not fs.open(dst, tmp, fmWrite): raise newException(IOError, "cannot write " & tmp)
    try:
      var buf = newSeq[byte](1 shl 20)
      let total = try: fs.getFileSize(source) except OSError: 0'i64
      var done = 0'i64
      while true:
        let n = fs.readBuffer(src, source, addr buf[0], buf.len)
        if n <= 0: break
        if fs.writeBuffer(dst, tmp, addr buf[0], n) != n:
          raise newException(IOError, "the disk did not take " & tmp.extractFilename)
        done += n
        discard stopAtCancel(ctx, done, total)
      fs.flushChecked(dst, tmp)
    finally:
      fs.closeChecked(dst, tmp)
  finally:
    close(src)

proc commitCopies(tmps: seq[(string, string)]; job: JobId) =
  ## Puts the copies written to temporary files in place: each old copy is
  ## first set aside (a name made from the job), the new one moved in. When a
  ## move fails, rollback removes the new copies and restores the previous
  ## ones where possible. A refused rollback can leave mixed versions.
  ## The set-aside copies are removed after a successful replacement.
  var aside: seq[(string, string)] = @[] # (copy, where its old one is)
  var placed: seq[string] = @[]
  try:
    for (tmp, dest) in tmps:
      if fs.fileExists(dest):
        let old = dest & "." & $int(job) & ".old"
        fs.moveFile(dest, old)
        aside.add (dest, old)
      fs.moveFile(tmp, dest)
      placed.add dest
  except CatchableError:
    for dest in placed: discard fs.tryRemoveFile(dest)
    for (dest, old) in aside:
      try: fs.moveFile(old, dest)
      except CatchableError: discard # nothing more can be done: the old copy stays under its set-aside name
    raise
  for (_, old) in aside: discard fs.tryRemoveFile(old)

proc dropCopies(tmps: seq[(string, string)]) =
  ## Removes the temporary files of copies that were not put in place.
  for (tmp, _) in tmps: discard fs.tryRemoveFile(tmp)

func jobFileBase(stem: string): string =
  ## The name before the final dot and decimal job number. An empty result
  ## means the stem does not have the form written by a survey job.
  let dot = stem.rfind('.')
  let number = stem.substr(dot + 1)
  try:
    let id = parseInt(number)
    if id >= 0 and $id == number: result = stem.substr(0, dot - 1)
  except ValueError:
    discard

proc sweepSurveyFolder(folder, storeName: string; protected: openArray[string];
    problems: var seq[string]) =
  try:
    for _, path in fs.walkDir(folder):
      let (_, stem, ext) = path.splitFile
      let base = jobFileBase(stem)
      let plainCopy = base notin ["", ".", ".."] and base.find({'\\', ':'}) < 0
      let matches = if storeName.len > 0: ext == ".tmp" and base == storeName
                    else: ext in [".tmp", ".old"] and plainCopy
      if matches and protected.allIt(cmpPaths(path, it) != 0):
        try:
          let info = fs.getFileInfo(path, followSymlink = false)
          if info.kind == pcFile and not info.isSpecial and not fs.tryRemoveFile(path):
            problems.add "The leftover survey file " & path & " was not removed."
        except OSError as e:
          problems.add "The leftover survey file " & path & " could not be checked (" &
            e.msg.splitLines()[0] & ")."
  except OSError as e:
    problems.add "The leftover survey files in " & folder & " could not be listed (" &
      e.msg.splitLines()[0] & ")."

proc sweepTemporaries(dir: string; recorded: openArray[SurveyCopy]; problems: var seq[string];
    inputs: seq[string]) =
  ## Called after taking the project lock at open, or while holding the survey
  ## job's exclusive folder. The published survey is left as it stands.
  let survey = dir.partOf(SurveyFolder)
  let copies = dir.partOf(SurveyCopies)
  var protected = inputs
  for c in recorded:
    protected.add normalizedPath(dir.partOf(c.copy))
    protected.add c.original.candidates(dir)
  try:
    if fs.getFileInfo(survey, followSymlink = false).kind == pcDir:
      sweepSurveyFolder(survey, SurveyStoreName.extractFilename, protected, problems)
      try:
        if fs.getFileInfo(copies, followSymlink = false).kind == pcDir:
          sweepSurveyFolder(copies, "", protected, problems)
      except OSError as e:
        problems.add "The leftover survey files folder " & copies &
          " could not be checked (" & e.msg.splitLines()[0] & ")."
  except OSError as e:
    problems.add "The leftover survey folder " & survey & " could not be checked (" &
      e.msg.splitLines()[0] & ")."

proc clearSurveyWork*(dir: string): JobWork {.jobMaker.} =
  ## The work of a job that removes the survey folder of the project in `dir`
  ## (its copies of the survey files, `survey.bin`, a copy's temporaries):
  ## Clear survey. The survey files the copies were made from are not touched.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      discard fs.tryRemoveDir(dir.partOf(SurveyFolder)) # (`os.removeDir`: with what is in it)

type Resumed = tuple[path: string; outside: bool]

proc resolveResume(dir: string; f: ImportFile; existing: seq[SurveyCopy];
    roots: seq[string]): Resumed =
  ## The original of a file of an import that was cut short, if it is the
  ## file the import began with: at the path recorded (relative to the
  ## project, or absolute; never searched for beside the project or by its
  ## name), of the size and the first and last 64 KiB recorded, and inside
  ## the project folder or one of its data folders `roots` (resolved paths
  ## compared: a project handed over may name any path). A path inside the
  ## survey copies is accepted when it is one of the `existing` copies, of
  ## the size and ends recorded for it. "" when it is not; `outside` when a
  ## path recorded is elsewhere (never copied without a click).
  var places: seq[string] = @[]
  if f.original.path.len > 0:
    places.add normalizedPath(dir / f.original.path.replace('/', DirSep))
  if f.original.absolute.len > 0 and f.original.absolute notin places:
    places.add f.original.absolute
  let copies = realPath(dir.partOf(SurveyCopies))
  for path in places:
    var inside = false
    let real = realPath(path)
    for r in roots:
      if real.isInside(realPath(r)): inside = true
    if not inside:
      result.outside = true
      continue
    try:
      if fs.fileExists(path):
        var t: Time
        let id = quickIdentity(path, t)
        if real.isInside(copies):
          for c in existing:
            if normalizedPath(dir.partOf(c.copy)) == normalizedPath(path) and
                id.size == c.size and id.quick == c.quick: return (path, false)
        elif f.known and id.size == f.size and id.quick == f.quick: return (path, false)
    except IOError, OSError:
      discard

proc ownCopy*(dir, copy: string): tuple[path, why: string] =
  ## The path of `copy` (a name from a project's document) when it is a plain file name
  ## directly in the project's own survey/files folder and no folder on the way there is a
  ## symlink; else "" and why not. The entry itself may be a link: only the link goes.
  let name = copy.extractFilename
  if name.len == 0 or name in [".", ".."] or copy != SurveyCopies & "/" & name or
      name.find({'\\', ':', '\0'}) >= 0:
    return ("", "it is not a plain file name in " & SurveyCopies)
  for folder in [dir.partOf("survey"), dir.partOf(SurveyCopies)]:
    var kind = pcDir
    try: kind = fs.getFileInfo(folder, followSymlink = false).kind
    except OSError: return ("", folder & " cannot be looked at")
    if kind in {pcLinkToDir, pcLinkToFile}:
      return ("", folder & " is a link")
  (dir.partOf(copy), "")

proc sweepMade(dir: string; copies: openArray[SurveyCopy]; pending: seq[string]) =
  ## Removes what the O files the program makes leave in `survey/made`: a file no copy names as
  ## its original, and a temporary file of a write cut short. Only names that program gives
  ## them (`<name>.ops`, `<name>.ops.<job>.tmp`), only plain files (no links), only in that
  ## folder, and only when it and the survey folder are folders, not links (`folderProblem`).
  let survey = dir.partOf(SurveyFolder)
  let made = survey / "made"
  var named: seq[string] = @[]
  for path in pending: named.add path.extractFilename
  for c in copies:
    if c.original.path.startsWith("survey/made/"): named.add c.original.path.extractFilename
  try:
    if folderProblem([survey, made]).len == 0 and fs.dirExists(made):
      for kind, path in fs.walkDir(made):
        let name = path.extractFilename
        if kind == pcFile and name notin named and (name.endsWith(".ops") or
            (name.endsWith(".tmp") and ".ops." in name)): discard fs.tryRemoveFile(path)
  except OSError:
    discard

func generatedO(c: SurveyCopy): bool =
  c.original.path.startsWith(SurveyFolder & "/made/")

proc surveyCopyKinds(ctx: JobContext; kind: JoinFileKind; path: string): set[SurveyContent] =
  # A head can hide a kind that occurs later. Use the same records the store keeps.
  if kind != jkSps: return {}
  let domain = relationDomainOf(path)
  var kinds: set[SurveyContent]
  if fs.fileExists(path):
    var done = 0'i64
    eachSpsChunk(path, ctx, done, fs.getFileSize(path), proc (part: SpsFile) =
      for point in part.points:
        kinds.incl point.kind.spsContent
      for relation in part.relations:
        kinds.incl spsContent(relation.recordType, domain))
  result = if kinds == {}: contentsOf(spsByName(path), domain) else: kinds

proc acceptedKinds(ctx: JobContext; copy: SurveyCopy; path: string): set[SurveyContent] =
  if copy.onlyKinds == {}: ctx.surveyCopyKinds(copy.kind, path) else: copy.onlyKinds

proc keepSurveyWork*(dir: string; files: seq[JoinFile]; existing: seq[SurveyCopy];
    to: Poster; resume: seq[ImportFile] = @[]; dataFolders: seq[string] = @[];
    relationsOnly = false; mergeKinds = false; pendingO: seq[string] = @[];
    mapOnly = false; grids = none(SurveyGrids)): JobWork {.jobMaker.} =
  ## The work of a job that copies survey files `files` into the project in
  ## `dir` (a file already a copy of it is kept as it is), writes
  ## `survey.bin` from the copies and posts both (`pnKept`); the copies come
  ## in place after `survey.bin` is written. Cancellation before publication
  ## leaves the previous copies and store in place. With `mergeKinds`, an SPS
  ## or CSV import keeps the omitted kinds, including when one file holds
  ## several kinds. Copies still supplying a kind keep their original bytes and
  ## contribute only the kinds that remain accepted. Importing X also replaces
  ## its O. Old copies are removed after the new ones are in place.
  ## Abandoned survey backups and temporaries are swept before copying.
  ## It first posts the identity of each original (`pnImporting`), which the
  ## project document keeps. With `resume` (one per file: an import that a
  ## previous run left incomplete, taken up again at the next open), each
  ## original is taken only if it is the file the import began with and lies
  ## in the project folder or one of `dataFolders`. `relationsOnly` marks a generated
  ## O copy so the database can refresh counts without replacing station rows.
  ## `pendingO` names generated files waiting to be copied by later work.
  ## `mapOnly` marks a copy whose result restores the map without updating the database.
  ## A copy error is posted in `pnKept` and fails the job.
  ## `grids` follows the copy result so a successful copy can publish the import's grid list.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnKept, relationsOnly: relationsOnly,
      mapOnly: mapOnly, keptGrids: grids)
    var tmps: seq[(string, string)] = @[]
    {.cast(gcsafe).}:
      try:
        var inputs: seq[string] = @[]
        for f in files: inputs.add normalizedPath(f.path)
        for f in resume: inputs.add f.original.candidates(dir)
        sweepTemporaries(dir, existing, news.problems, inputs)
        var taken: seq[string] = @[]
        let copies = dir.partOf(SurveyCopies)
        var paths: seq[string] = @[]
        for i, jf in files:
          if i < resume.len:
            let found = resolveResume(dir, resume[i], existing, @[dir] & dataFolders)
            if found.path.len == 0:
              if found.outside:
                raise newException(IOError, "the import of the survey was interrupted, and " &
                  resume[i].original.displayName & " is not in the project or its data " &
                  "folders, so it is not copied again by itself: import the survey again")
              raise newException(IOError, "the import of the survey was interrupted and its " &
                "files are not as they were (" & resume[i].original.displayName & "): import " &
                "the survey again")
            paths.add found.path
          else: paths.add jf.path
        var supplied: set[SurveyContent]
        var csvRoles: set[CsvRole]
        var partial = mergeKinds
        if partial:
          for i, jf in files:
            if jf.kind == jkCsv:
              csvRoles.incl jf.role
            else:
              let kinds = ctx.surveyCopyKinds(jf.kind, paths[i])
              if kinds == {}:
                partial = false
                break
              supplied = supplied + kinds
        var sources: seq[string] = @[]
        if partial:
          let replaced = supplied + (if scXRecords in supplied: {scORecords} else: {})
          for c in existing:
            let path = dir.partOf(c.copy)
            let kinds = ctx.acceptedKinds(c, path)
            let remaining = kinds - replaced
            let replacedCsv = c.kind == jkCsv and c.role in csvRoles
            if (kinds == {} or remaining != {}) and not replacedCsv and path notin paths:
              var kept = c
              if remaining != kinds: kept.onlyKinds = remaining
              news.copies.add kept
              sources.add ""
              taken.add c.copy.extractFilename
        for path in paths:
          if path.isInside(copies):
            for c in existing:
              if dir.partOf(c.copy) == path: taken.add c.copy.extractFilename
        if resume.len == 0: # the identities the document keeps, until the copy is whole
          var identities = ProjectNews(dir: dir, kind: pnImporting)
          for i, jf in files:
            var f = ImportFile(kind: jf.kind, role: jf.role, original: placeOf(dir, paths[i]))
            if not paths[i].isInside(copies):
              var t: Time
              let id = quickIdentity(paths[i], t)
              (f.known, f.size, f.modified, f.quick) = (true, id.size, t, id.quick)
            identities.identities.add f
          to.post(ctx.id, identities)
        for i, jf in files:
          let path = paths[i]
          ctx.setPhase "copying " & path.extractFilename & " into the project"
          if path.isInside(copies):
            var kept = false
            for c in existing:
              if dir.partOf(c.copy) == path:
                var copy = c
                if partial: copy.onlyKinds = {}
                news.copies.add copy
                sources.add ""
                taken.add c.copy.extractFilename
                kept = true
            if not kept: raise newException(IOError, path & " is not a survey file of it")
          else:
            var t: Time
            let id = quickIdentity(path, t)
            let name = copyName(path.extractFilename, taken)
            taken.add name
            let copy = ctx.copyIn(dir, path, name, tmps)
            sources.add tmps[^1][0]
            news.copies.add SurveyCopy(kind: jf.kind, role: jf.role, copy: copy,
              original: placeOf(dir, path), size: id.size, modified: t, quick: id.quick,
              full: fullHash(tmps[^1][0], proc (done, total: int64): bool =
              ctx.stopAtCancel(done, total)))
          if partial: news.stationCopies.add news.copies[^1].copy
          if not ctx.progress(i + 1, files.len + 1):
            raise newException(JobCancelledError, "cancelled")
        news.store = writeStore(dir, news.copies, ctx, sources, commitJob = true)
        commitCopies(tmps, ctx.id)
        tmps.setLen 0
        for c in existing:
          var still = false
          for x in news.copies:
            if x.copy == c.copy: still = true
          if not still:
            let (old, why) = ownCopy(dir, c.copy)
            if old.len > 0: discard fs.tryRemoveFile(old)
            else: news.refused.add c.copy & " was not removed: " & why
        sweepMade(dir, news.copies, pendingO)
      except JobCancelledError:
        dropCopies(tmps)
        raise
      except CatchableError as e:
        dropCopies(tmps)
        let failure = e.msg.splitLines()[0]
        news.keptFailure = failure
        to.post(ctx.id, news)
        raise newException(ReportedJobError, failure)
    to.post(ctx.id, news)

proc updateSurveyWork*(dir: string; copies: seq[SurveyCopy]; originals: seq[OriginalLook];
    to: Poster; pendingO: seq[string] = @[]): JobWork {.jobMaker.} =
  ## The work of a job that copies the originals that changed (`osChanged`
  ## in `originals`) for their copies in the project in `dir`, writes
  ## `survey.bin` again from them and only then puts them over the copies,
  ## and posts it (`pnKept`, `updated`). An update refused (an original written
  ## while it is copied) or cancelled before publication leaves the copies
  ## and store in place. A partially accepted copy is updated for its accepted
  ## kinds. A revised X drops its previous generated O. `pendingO`
  ## names generated files waiting to be copied by later work. The result
  ## identifies the replaced copies whose station tables Update can write.
  ## A copy error is posted in `pnKept` and fails the job.
  ## Abandoned survey backups and temporaries are swept before copying.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnKept, updated: true, copies: copies)
    var tmps: seq[(string, string)] = @[]
    {.cast(gcsafe).}:
      try:
        var inputs: seq[string] = @[]
        for original in originals: inputs.add original.path
        sweepTemporaries(dir, copies, news.problems, inputs)
        var sources = newSeq[string](copies.len)
        var revisedX = false
        for i, c in copies:
          if i < originals.len and originals[i].state == osChanged:
            let src = originals[i].path
            # The identity taken after the copy, and the same as before it: a
            # file written while it was copied is not recorded as a state the
            # copy is not (one more try, then it is refused).
            var t: Time
            var id: FileIdentity
            var same = false
            let mark = tmps.len
            for attempt in 1 .. 2:
              var before: Time
              let first = quickIdentity(src, before)
              ctx.setPhase "copying " & src.extractFilename & " into the project again" &
                (if attempt > 1: " (once more)" else: "")
              dropCopies(tmps[mark ..< tmps.len])
              tmps.setLen mark
              discard ctx.copyIn(dir, src, c.copy.extractFilename, tmps)
              id = quickIdentity(src, t)
              same = id.size == first.size and id.quick == first.quick and t == before
              if same: break
            if not same:
              raise newException(IOError, src.extractFilename & " changed while it was " &
                "copied; update again when it is not being written")
            news.copies[i].size = id.size
            news.copies[i].modified = t
            news.copies[i].quick = id.quick
            news.copies[i].full = fullHash(tmps[^1][0], proc (done, total: int64): bool =
              ctx.stopAtCancel(done, total))
            news.copies[i].original = placeOf(dir, src)
            news.copies[i].changedModified = Time()
            news.copies[i].forgetStatedCrs
            sources[i] = tmps[^1][0]
            news.stationCopies.add c.copy
            revisedX = revisedX or scXRecords in ctx.acceptedKinds(c, dir.partOf(c.copy))
        var oldO: seq[SurveyCopy] = @[]
        if revisedX:
          for i in countdown(copies.high, 0):
            if copies[i].generatedO:
              oldO.add copies[i]
              news.copies.delete(i)
              sources.delete(i)
        news.store = writeStore(dir, news.copies, ctx, sources, commitJob = true)
        commitCopies(tmps, ctx.id)
        tmps.setLen 0
        for c in oldO:
          let (path, why) = ownCopy(dir, c.copy)
          if path.len > 0: discard fs.tryRemoveFile(path)
          else: news.refused.add c.copy & " was not removed: " & why
        sweepMade(dir, news.copies, pendingO)
      except JobCancelledError:
        dropCopies(tmps)
        raise
      except CatchableError as e:
        dropCopies(tmps)
        let failure = e.msg.splitLines()[0]
        news.keptFailure = failure
        to.post(ctx.id, news)
        raise newException(ReportedJobError, failure)
    to.post(ctx.id, news)

func roleOf(k: SpsPointKind): PointRole {.inline.} =
  if k == pkSource: prSource else: prReceiver

func pointIndex(i: int): int16 {.inline.} =
  int16(clamp(i, int(low(int16)), int(high(int16))))

func p1Number(lineName: string): float64 =
  result = NaN
  if not lineName.isEmptyOrWhitespace:
    try: result = toFloatGuarded(lineName.strip)
    except ValueError: discard

proc restoreWork*(dir: string; doc: ProjectDoc; layers: bool; places: seq[FilePlace];
    to: Poster; relationsOnly = false; stationCopies: seq[string] = @[];
    collectRows = false): JobWork {.jobMaker.} =
  ## The work of a job that makes the survey of the project in `dir` from
  ## its `survey.bin`: with `layers`, the map's layer of each SPS and P1
  ## file (`mkSurvey`, as a survey file loaded is) and their missing grids, then the joins' geometry
  ## with the project's options (`pnSurvey`). Each file is placed into the
  ## project's system through `places` (one `FilePlace` a file, matched by
  ## name; a missing one is drawn as stored), from the header text the store
  ## kept, with no survey file read. A file that cannot be placed is left out
  ## and refused in the map load's words; the others are made, and the project
  ## still opens. The restore job fails with the placement errors.
  ## `collectRows` includes a database payload for an import or update.
  ## `relationsOnly` limits that payload to template counts. A nonempty `stationCopies`
  ## limits its stations to the listed copies. The store's SPS records are
  ## already limited to each copy's accepted kinds. The restored survey keeps a short
  ## placement report per point file, including when its map layers are already loaded.
  ## already limited to each copy's accepted kinds. When the store cannot be read,
  ## the job posts `pnSurvey` with the reason and fails.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let began = getMonoTime()
    var news = ProjectNews(dir: dir, kind: pnSurvey, relationsOnly: relationsOnly)
    var built: seq[SurveyLayer] = @[]
    var failures: seq[string] = @[]
    proc refusePlacement(path, error: string) =
      failures.add error
      refuseLoad(to, ctx.id, path, error)
    {.cast(gcsafe).}:
      try:
        ctx.setPhase "making the survey kept in the project"
        let opts = doc.options
        let held = places
        var g = new SurveyGeometry
        g[] = initSurveyGeometry()
        g.trailingDigits = opts.trailingDigits
        g.multiComponent = opts.multiComponent
        for ln in opts.lineNames: g[].mapLine(ln.name, ln.line)
        var naming: seq[(string, float64)] = @[]
        for ln in opts.lineNames: naming.add (ln.name, ln.line)
        var names: seq[string] = @[]
        var reports: typeof(news.survey.coords) = @[]
        var b: SurveyFileBuilder
        var building = false
        var fillStations = false
        var preplot = if collectRows: new SurveyPreplot else: nil
        var fileRows = SurveyPreplot()
        var ordinal = 0
        var hasSpsRecords = false
        var earlierX = 0
        var spsHeaders: seq[SpsHeader] = @[]
        var seenHeaders = false
        var placing = Placing()
        var havePlace = false
        var refused = false
        var fileHead = ""
        var fileFp = FilePlace()
        # one file of each kind: of two the store holds the later is used, the earlier is
        # neither on the map nor in the geometry (a project saved when more were allowed)
        # Its record blocks are passed over here so the store is read once, below.
        proc onlyKinds(copy: string): set[SurveyContent] =
          for c in doc.survey:
            if c.copy == copy: return c.onlyKinds
        var stored: seq[tuple[copy: string; kinds: set[SurveyContent]]] = @[]
        try:
          for f in storeFiles(dir.partOf(SurveyStoreName)):
            let selected = onlyKinds(f.copy)
            let kinds = if selected == {}: contentsOf(f.fileKind, f.domain) else: selected
            stored.add (f.copy, kinds)
        except IOError:
          discard # the read below says why the store cannot be used
        var skip = newSeq[bool](stored.len)
        var taken: set[SurveyContent] = {}
        for k in countdown(stored.high, 0):
          if stored[k].kinds * taken != {}:
            skip[k] = true
            news.unused.add stored[k].copy
          else: taken = taken + stored[k].kinds
        var at = -1
        var skipping = false
        var (rows, skipped) = (0, 0)
        var problems: seq[string] = @[]
        proc placeFor(name: string): FilePlace =
          for fp in held:
            if fp.name == name: return fp
          FilePlace(name: name)
        proc markRefused(f: StoredFile; error: string) =
          refused = true
          havePlace = false
          building = false
          refusePlacement(dir.partOf(f.copy), error)
        proc beginPlace(f: StoredFile; kind: JoinFileKind; head: string; whole, angles: bool) =
          if havePlace or refused: return
          fileFp = placeFor(f.name)
          if fileFp.name.len == 0: fileFp.name = f.name
          try:
            fileFp = headPlace(fileFp, kind, head, whole, angles)
            placing = newPlacing(fileFp)
            havePlace = true
          except CoordError as e:
            markRefused(f, e.msg)
        proc copyAngles(pf: var P1File) =
          for lf in pf.files.mitems:
            for r in lf.records.mitems:
              if r.easting.isNaN: r.easting = r.longitude
              if r.northing.isNaN: r.northing = r.latitude
        proc onFile(f: StoredFile) =
          inc at
          skipping = at < skip.len and skip[at]
          fillStations = collectRows and not relationsOnly and
            (stationCopies.len == 0 or f.copy in stationCopies)
          fileRows = SurveyPreplot()
          ordinal = 0
          hasSpsRecords = false
          earlierX = g[].relationCount(rdSource)
          refused = false
          havePlace = false
          placing = Placing()
          fileHead = ""
          fileFp = FilePlace()
          building = false
          spsHeaders = @[]
          seenHeaders = false
          if skipping: return
          if layers and f.kind != jkCsv:
            b = initSurveyFileBuilder(dir.partOf(f.copy), f.fileKind, f.size, f.modified,
              naming, opts.trailingDigits)
            building = true
        proc onHead(f: StoredFile; text: string) =
          if skipping or refused: return
          fileHead = text
        proc onSps(f: StoredFile; part: SpsFile) =
          if skipping or refused: return
          hasSpsRecords = hasSpsRecords or part.points.len > 0 or part.relations.len > 0
          var got = part
          let relations = f.fileKind == fkSpsRelation
          if not relations:
            if not seenHeaders:
              seenHeaders = true
              spsHeaders = got.headers
            if not havePlace:
              beginPlace(f, jkSps, headerText(got.headers), true, false)
            if refused: return
            if havePlace:
              try: placing.place(got)
              except CoordError as e:
                markRefused(f, e.msg)
                return
          elif not seenHeaders:
            seenHeaders = true
            spsHeaders = got.headers
          if fillStations: fileRows.addStations(got, g[], ordinal)
          if building:
            for q in got.points:
              b.addPoint(roleOf(q.kind), b.lineOf(q.lineName, q.line), q.point,
                pointIndex(q.index), q.easting, q.northing, q.elevation, q.code)
            var rel = got
            b.addRelations(rel, f.domain)
          g[].addSps(got, f.domain)
        proc onP1(f: StoredFile; pf: P1File) =
          if skipping or refused: return
          var got = pf
          if not havePlace:
            let whole = fileHead.len > 0 and int64(fileHead.len) >= f.size
            beginPlace(f, jkP1, fileHead, whole, got.anglesOnly)
          if refused: return
          if havePlace:
            try: placing.place(got)
            except CoordError as e:
              markRefused(f, e.msg)
              return
            if fileFp.latLon and fileFp.target.isNone: copyAngles(got)
          if building:
            for lf in got.files:
              if lf.format == pfP1:
                for r in lf.records:
                  let line = b.lineOf(r.lineName, p1Number(r.lineName))
                  let index = if r.reshoot in {'A' .. 'Z'}:
                                int16(ord(r.reshoot) - ord('A') + 2)
                              else: 0'i16
                  b.addPoint(prSource, line, r.point, index, r.easting, r.northing, NaN)
          g[].addP1(got)
        proc onCsv(f: StoredFile; text: string) =
          if skipping or refused: return
          if fillStations and f.role == crReceivers:
            preplot.csvReceiversSupplied = true
          let receivers = if fillStations: addr preplot.csvReceivers else: nil
          rows += g[].addCsv(text, f.name, f.role, problems, skipped, receivers)
        proc onEnd(f: StoredFile) =
          if skipping: return
          if refused:
            building = false
            return
          names.add f.name
          if havePlace:
            try:
              var report = placing.finish()
              report.discardFlaggedInput()
              reports.add (f.name, dir.partOf(f.copy), report)
            except CoordError as e:
              # Without a layer to make, the file stays in the survey with no report.
              if building:
                markRefused(f, e.msg)
                return
          if building:
            var l = b.finish()
            if havePlace:
              l.placed = reports[^1].report
              l.keepHeadCrs(fileFp)
            else:
              l.keepHeadOf(spsHeaders)
            l.withLevels()
            built.add l
            building = false
          if collectRows and g[].relationCount(rdSource) > earlierX:
            for copy in doc.survey:
              if copy.copy == f.copy:
                news.xIdentity.add copy.original.absolute & '\t' & $copy.size & '\t' &
                  $copy.modified.toUnix & '.' & $copy.modified.nanosecond & '\n'
                break
          if f.kind == jkSps and fillStations:
            # A header-only file may have been identified under its temporary copy name.
            let kind = if not hasSpsRecords and f.fileKind in {fkUnknown, fkSps}:
                         spsByName(f.name)
                       else: f.fileKind
            let selected = onlyKinds(f.copy)
            if selected == {}: fileRows.supplyStations(kind)
            else:
              if scReceivers in selected: fileRows.supplied.incl ppReceiver
              if scSources in selected: fileRows.supplied.incl ppSource
            for kind in fileRows.supplied:
              if kind in preplot.supplied: preplot.stations[kind].add fileRows.stations[kind]
              else: preplot.stations[kind] = move fileRows.stations[kind]
              preplot.supplied.incl kind
        readStore(dir.partOf(SurveyStoreName), ctx, StoreReader(onFile: onFile, onSps: onSps,
          onP1: onP1, onHead: onHead, onCsv: onCsv, onEnd: onEnd))
        news.survey = surveyOf(g[], names)
        news.survey.coords = move reports
        news.preplot = move preplot
        news.survey.notes = doc.notes
        (news.survey.csvRows, news.survey.csvSkipped) = (rows, skipped)
        news.geometry = move g
      except JobCancelledError:
        raise
      except CoordError as e:
        refusePlacement(dir, e.msg)
        if news.geometry.isNil:
          var empty = new SurveyGeometry
          empty[] = initSurveyGeometry()
          news.survey = surveyOf(empty[], @[])
          news.geometry = empty
      except CatchableError as e:
        news.surveyFailure = e.msg.splitLines()[0]
        failures.add news.surveyFailure
        built.setLen 0
    ctx.checkCancelled()
    news.layers = built.len
    if layers:
      news.surveyGrids = some(collectSurveyGrids(built,
        doc.survey.mapIt((it.original.absolute, dir.partOf(it.copy)))))
    for l in built.mitems:
      to.post Msg(job: ctx.id, kind: mkSurvey, layer: move l)
    news.restoreMs = float64((getMonoTime() - began).inMicroseconds) / 1000
    clearCycleRoots()
    # `news` is captured by the restore callbacks. Transfer it out of their environment.
    to.postResult(ctx, move news, failures.join("\n"))

proc planWork*(file: ptr SeismicFile; session: SessionId; g: ptr SurveyGeometry;
    names, notes: seq[string]; opts: JoinOptions; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that works out what joining the project's survey `g`
  ## (already made) to open file `session` does (`planJoin`), and posts it
  ## as the import's first job does (`mkJoining`, its geometry nil: the
  ## project keeps its own). Submitted with the file in `reads`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var plan: JoinPlan
    var survey: JoinSurvey
    {.cast(gcsafe).}:
      ctx.setPhase "matching the traces"
      plan = planJoin(file, g[], opts, proc (done, total: int): bool =
        ctx.progress(done, total))
      survey = surveyOf(g[], names)
    if plan.traces != file[].len: raise newException(JobCancelledError, "cancelled")
    survey.notes = notes
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkJoining, planSession: session, plan: move plan,
      joinSurvey: move survey)
