## The thread that reads and writes the program's own files, so the UI
## thread can leave work without waiting: the session log, appended as the log
## grows; documents (the settings, layouts) replaced whole; and documents
## the user imports, read.
##
## The UI thread only leaves work under a lock (`append`, `replace`,
## `prune`, `read`) and goes on; the thread does it in order. What it could
## not do comes back as a warning through the inbox, in plain words, and a
## document read comes back as an `mkRead` message. At quit, the UI gives
## the last log append a short time to finish while still taking events.
##
## - **Replace** writes a document atomically: to a temporary file next to
##   it, flushed to the disk, then renamed over it, so a crash or a full
##   disk leaves the old document or the new one, never half of one. A
##   replace of a path waiting to be written takes the place of the one
##   before it: only the newest is written.
## - **Append** adds text to the end of a file, kept open between appends
##   (the few appended to last) and flushed after each, so a crash keeps every
##   line written. When a file cannot be written, that is said once, and
##   nothing more is tried for it this run. A `fresh` append starts a file of
##   its own: the first goes under the first name no file has (`-2`, `-3` ...
##   before the extension), and the later ones to that same file.
## - **Log entries** given to an append or a replace are written as the
##   session log's lines (`fileLine`) here, not on the UI thread: a line
##   costs a few microseconds (the local time zone), so a full log is a
##   tenth of a second.
## - **Prune** keeps the newest files of a folder whose names match.
## - **Remove** deletes one of the program's own files, and takes the place of
##   a replace of it waiting to be written.
## - **Place** puts a closed copy of a records database in place of a file, when the file
##   there is still the one the caller last saw (`copyStamp`); the copy handed over is
##   removed in every case. A job waits for that place (`placeDbWait`), and may be stopped
##   before the rename: the earlier file then stays.
## - **Read** reads a whole file up to a size, and posts it (or why it could
##   not be read) for the UI thread, with its NIF tree (`parseNif`) or why
##   it is not NIF, so the UI thread only takes in a tree.
##
## The thread takes one task at a time, in order; a task left `first` (the
## settings and the layout at the quit) goes before those waiting.
##
## `flush` waits until everything left so far is done (tests); `stop` (and
## destroying the `DiskIo`) does what is left, then ends the thread, waiting
## for it until a deadline only: a slow disk that goes on writing is waited
## for, but a configuration or log folder on a drive that does not answer
## must not hold the quit. A drive answers when, before a task, the thread
## looks at the task's folder and the look comes back (or a task in that
## folder ended before); a task whose folder has not answered is given only
## `stuckAfter`. The thread is then left to end on its own, with its memory,
## and what it had left is not written (`stuckOn` says what it was held
## on). While it is held so, the tasks left `first` (the settings and the
## layout at the quit) are written by a thread of their own, so a drive that
## held the thread before the quit does not keep them from their folder.

import std/[algorithm, atomics, locks, monotimes, os, strutils, tables, times]
import filesystem, inbox, jobs, layouts, log, nif, threads

when not defined(windows):
  import std/posix

type
  TaskKind = enum
    tkAppend, tkReplace, tkPrune, tkRead, tkList, tkRemove, tkPlace, tkStat

  PlaceReply = object
    lock: Lock
    cond: Cond
    done: bool
    outcome: int
    errorLen: int
    error: array[480, char]

  PlaceWait* = object
    ## How a place a job waited for ended. `queued` false: the disk thread had stopped
    ## and did not take the copy, so the caller still owns it.
    outcome*: PlacedAs
    error*: string
    queued*: bool

  Task = object
    kind: TaskKind
    path: string           ## the file; for a prune, the folder
    text: string           ## what to write; for a prune, the names' start
    entries: seq[LogEntry] ## an append or a replace: written after `text`, a line each
    what: string           ## what the file is, for a message: "the settings"
    failNote: string       ## appended to a failed save, when not ""
    keep: int              ## a prune: how many to keep
    suffix: string         ## a prune: the names' end
    spare: string          ## a prune: a file never removed
    done: string           ## a replace: what to say once it is written ("" for nothing)
    fresh: bool
      ## a replace, or the first append to a path: under a name no file has (`-2`, `-3` ...
      ## before the extension)
    source: string ## a place: the closed copy handed over (`path` is its target)
    beside: string ## a place: a file of the project folder that must be there; "" for none
    expect: string ## a place: the stamp the target must have; "" for no file there
    reply: ptr PlaceReply ## a place: where the job waiting for it is told how it ended
    stop: JobContext ## a waiting place: asked to stop before the rename; none when it names no job
    purpose: ReadPurpose ## a read: what for
    limit: int ## a read: the largest file read, in bytes
    dirs: seq[string] ## a list of the layouts: the folders of the presets
    first: bool ## left before the tasks waiting (after those left so before it)
    report: SavedDoc
      ## a replace: which document it is, reported as written or failed (`mkSaved`)
    revision: int ## ... and the revision of it that this write holds
    serial: int
      ## ... and which handing of the document it is (told back, to tell old from new)

  DiskObj = object
    lock: Lock
    changed, idle: Cond
    tasks: seq[Task]
    appends: int          # queued batches, including those already written
    finished: Atomic[int] # only the main writer handles appends, in order
    busy, quit, started, ended, abandoned: bool
    since: MonoTime       ## `busy`: when the task in hand was taken
    current: string       ## `busy`: what it writes, and where ("the settings (/home/...)")
    answering: bool       ## `busy`: the task's folder answered (`answered`, or a look just now)
    holding: string       ## `busy`: the file of the task in hand
    answered: seq[string] ## the folders a task ended in, this run
    helper: Thread[ptr DiskObj]
      ## writes the tasks left `first` while the thread is held (`stop`)
    helperStarted, helperEnded, helperBusy, helperAnswering: bool
    helperSince: MonoTime
    helperCurrent: string
    poster: Poster
    thread: Thread[ptr DiskObj]

  DiskIo* = object
    ## The disk thread. Move-only; destroying it does what is left, then
    ## stops the thread. A default `DiskIo` is none: work given to it is
    ## dropped.
    p: ptr DiskObj

  OpenLog = object
    path: string ## as the appends name it
    file: File

  Writer = object
    ## The thread's own state.
    d: ptr DiskObj
    logs: seq[OpenLog]           ## the files appended to last, the newest last
    failed: seq[string]          ## the files an append failed on, this run: never tried again
    named: Table[string, string] ## a `fresh` append's path: the file it was given
    cur: SavedDoc                ## the reported document being written; `sdNone` for none
    curFirst: bool               ## ... it is a quit's write: its warning is always said
    lastWarn: array[SavedDoc, string]
      ## per reported document, the warning said last for it, until it is written: the same
      ## warning again (a retry that fails as before) is not said again

proc `=destroy`*(x: DiskIo)
proc `=wasMoved`*(x: var DiskIo) = x.p = nil
proc `=copy`*(dest: var DiskIo; src: DiskIo) {.error.}
proc `=dup`*(src: DiskIo): DiskIo {.error.}

func isNil*(x: DiskIo): bool {.inline.} =
  ## Whether `x` is none (never started).
  x.p == nil

# ------------------------------------------------------------ the thread --

proc say(w: Writer; severity: Severity; text: string) =
  w.d.poster.post Msg(job: NoJob, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: severity, source: "files", text: text))

proc warn(w: var Writer; text: string) =
  if w.cur != sdNone:
    if text == w.lastWarn[w.cur] and not w.curFirst: return
    w.lastWarn[w.cur] = text
  w.say(sevWarning, text)

proc body(t: Task): string =
  ## What `t` writes: its text, then its log entries, a line each.
  result = t.text
  for e in t.entries: result.add fileLine(e)

proc freshName(path: string): string =
  ## `path`, or, when a file has that name, the first of `<stem>-2<ext>`,
  ## `<stem>-3<ext>` ... that none has.
  result = path
  let (dir, name, ext) = path.splitFile
  var n = 2
  while fs.fileExists(result):
    result = dir / name & "-" & $n & ext
    inc n

proc replaceFile(w: var Writer; t: Task): bool {.discardable.} =
  ## Writes the document; true when it is written.
  var t = t
  if t.fresh: t.path = freshName(t.path)
  result = true
  var tmp = "" # the temporary file this call made, once it has
  try:
    fs.createDir(t.path.parentDir)
    var f: File
    tmp = fs.createTemporary(f, t.path)
    var opened = true
    try:
      f.write t.body
      fs.syncChecked(f, tmp)
      opened = false # closed by the next call, whatever it says
      fs.closeChecked(f, tmp)
    finally:
      if opened: f.close()
    fs.moveFile(tmp, t.path)
    tmp = "" # in place: no longer ours to remove
    if t.done.len > 0: w.say(sevInfo, if t.fresh: t.done & t.path & "." else: t.done)
  except IOError, OSError:
    result = false
    let why = getCurrentExceptionMsg()
    if tmp.len > 0: discard fs.tryRemoveFile(tmp)
    var msg = "Could not save " & t.what & " in " & t.path & ": " & why
    if t.failNote.len > 0:
      msg.add " "
      msg.add t.failNote
    w.warn(msg)

proc replaceReporting(w: var Writer; t: Task) =
  ## `replaceFile`, and for a reported document (`t.report`) says how it ended. A write that
  ## fails again for the same cause (a retry) does not repeat the warning, except at the
  ## quit (`t.first`), which must tell it; another cause is said.
  (w.cur, w.curFirst) = (t.report, t.first)
  let ok = w.replaceFile(t)
  w.cur = sdNone
  if t.report != sdNone:
    if ok: w.lastWarn[t.report] = ""
    w.d.poster.post Msg(job: NoJob, kind: mkSaved, outcomeDoc: t.report,
      outcomeRev: t.revision, outcomeSerial: t.serial, outcomeOk: ok)

proc isAbsent(e: ref OSError): bool =
  ## Whether `e` says that the file is not there (Windows: error 2 only; error 3 is a
  ## folder that is not there). The folder is looked at apart (`copyStamp`).
  when defined(windows): e.errorCode == 2'i32
  else: e.errorCode == posix.ENOENT

proc isNoFolder(e: ref OSError): bool =
  ## Whether `e` says that a folder on the way is not there (Windows error 3; elsewhere a
  ## part of the path that is no folder).
  when defined(windows): e.errorCode == 3'i32
  else: e.errorCode == posix.ENOTDIR

proc copyStamp*(path: string): string {.raises: [OSError].} =
  ## The identity of the file at `path` as a text, its size and its modification time
  ## (seconds and nanoseconds since 1970): what a copy of a records database is known by
  ## after it was written. "" when no file is there and the folder it would be in is;
  ## raises `OSError` when it cannot be looked at, also when its folder is not there (a
  ## share that is not mounted is not a file that is gone).
  try:
    let info = fs.getFileInfo(path)
    let t = info.lastWriteTime
    result = $info.size & ":" & $t.toUnix & "." & $t.nanosecond
  except OSError as e:
    if not (e.isAbsent or e.isNoFolder): raise
    let folder = if path.parentDir.len > 0: path.parentDir else: "."
    if not fs.dirExists(folder):
      raise newException(OSError, "the folder " & folder & " is not there")

proc sameCopy(a, b: string): bool {.raises: [IOError].} =
  ## Whether `a` and `b` are one file (the same name, or two names of it). Raises
  ## `IOError` when that cannot be told: `a` is the copy and must be there, `b` may not be.
  if a.normalizedPath == b.normalizedPath: return true
  try:
    discard fs.getFileInfo(a)
    try:
      discard fs.getFileInfo(b)
    except OSError as e:
      # (not there, or its folder is not: it is no file of ours; Windows says 3 for that)
      if e.isAbsent or e.isNoFolder: return false
      raise
    result = fs.sameFile(a, b)
  except OSError as e:
    raise newException(IOError, "the copy cannot be looked at: " & e.msg)

proc fillReply(r: ptr PlaceReply; outcome: PlacedAs; error: string) =
  if r == nil: return
  withLock r.lock:
    r.outcome = ord(outcome)
    let n = min(error.len, r.error.len)
    if n > 0:
      copyMem(addr r.error[0], addr error[0], n)
    r.errorLen = n
    r.done = true
    signal(r.cond)

proc placeFor(w: var Writer; t: Task) =
  ## Puts the copy `t.source` in `t.path`'s place when the file there has the stamp
  ## `t.expect`, then removes the copy; says how it went. Nothing escapes: every failure
  ## is an outcome.
  var outcome = plFailed
  var error = ""
  var placed = false # the target is another file now
  var keep = true # the copy is removed only once it is known to be another file
  try:
    if sameCopy(t.source, t.path):
      raise newException(IOError, "the copy and " & t.path & " are one file")
    keep = false
    if t.beside.len > 0:
      try:
        discard fs.getFileInfo(t.beside)
      except OSError:
        raise newException(IOError, "the project folder is not there")
    if copyStamp(t.path) != t.expect:
      outcome = plMoved
    else:
      let job = t.stop
      proc halt(): bool {.gcsafe, raises: [].} =
        stopAsked(job)
      discard fs.placeClosedDb(t.source, t.path, halt)
      placed = true
      outcome = plWritten
      var known = false
      var tries = 0
      while tries < 2 and not known:
        inc tries
        try:
          if copyStamp(t.path).len == 0:
            raise newException(OSError, t.path & " is not there")
          known = true
        except OSError as e:
          error = "placed, but cannot be looked at afterwards: " & e.msg
      if known: error = ""
  except Exception as e: # the thread must go on whatever a call raised
    if placed:
      error = "placed, but not looked at afterwards: " & e.msg
    else:
      outcome = plFailed
      error = if e.msg.len > 0: e.msg else: "it cannot be placed"
  if not keep: # (a copy that may be the target itself is never removed)
    try:
      fs.removeClosedDb(t.source)
    except Exception as e:
      w.warn("Could not remove the copy of the records " & t.source & ": " & e.msg)
  fillReply(t.reply, outcome, error)

const OpenLogs = 4 ## files kept open for appends; the one appended to longest ago is closed

proc closeLogs(w: var Writer) =
  for l in w.logs: l.file.close()
  w.logs.setLen 0

proc appendFailed(w: var Writer; t: Task; path, why: string) =
  ## Said once: nothing more is tried for `t.path` this run.
  w.failed.add t.path
  w.warn("Could not write " & t.what & " to " & path & ": " & why &
    ". The Messages window still has every message.")

proc appendTo(w: var Writer; t: Task) =
  if t.path in w.failed: return # said once already
  var at = w.logs.high
  while at >= 0 and w.logs[at].path != t.path: dec at
  var path = w.named.getOrDefault(t.path, t.path)
  if at < 0:
    var f: File = nil
    try:
      if t.fresh and t.path notin w.named:
        path = freshName(t.path)
        w.named[t.path] = path
      fs.createDir(path.parentDir)
      if not fs.open(f, path, fmAppend):
        raise newException(IOError, "it cannot be opened")
    except IOError, OSError:
      w.appendFailed(t, path, getCurrentExceptionMsg())
      return
    if w.logs.len == OpenLogs:
      w.logs[0].file.close()
      w.logs.delete 0
    w.logs.add OpenLog(path: t.path, file: f)
    at = w.logs.high
  try:
    w.logs[at].file.write t.body
    w.logs[at].file.flushFile()
  except IOError:
    w.logs[at].file.close()
    w.logs.delete at
    w.appendFailed(t, path, getCurrentExceptionMsg())

proc pruneDir(w: var Writer; t: Task) =
  var names: seq[string]
  try:
    for kind, path in fs.walkDir(t.path):
      let name = path.extractFilename
      if kind == pcFile and name.startsWith(t.text) and name.endsWith(t.suffix) and
          path != t.spare:
        names.add path
  except OSError:
    discard # nothing to prune
  names.sort()
  for i in 0 ..< names.len - t.keep:
    try:
      fs.removeFile(names[i])
    except OSError, IOError:
      w.warn("Could not remove the old file " & names[i] & ": " & getCurrentExceptionMsg())

proc removeFor(w: var Writer; t: Task) =
  try:
    if fs.fileExists(t.path): fs.removeFile(t.path)
    if t.done.len > 0: w.say(sevInfo, t.done)
  except OSError, IOError:
    w.warn("Could not remove " & t.what & " (" & t.path & "): " & getCurrentExceptionMsg())

proc readFor(w: var Writer; t: Task) =
  var msg = Msg(job: NoJob, kind: mkRead, purpose: t.purpose, readPath: t.path)
  try:
    let size = fs.getFileSize(t.path)
    if not fs.fileExists(t.path): # a named pipe would hold this thread until written to
      msg.readError = "it is not a regular file"
    elif size > t.limit:
      msg.readError = "it is larger than " & $(t.limit shr 20) & " MB"
    else:
      msg.content = fs.readFile(t.path)
  except IOError, OSError:
    msg.readError = getCurrentExceptionMsg()
    if msg.readError.len == 0: msg.readError = "it cannot be read"
  if msg.readError.len == 0:
    try:
      msg.doc = parseNif(msg.content, t.path.extractFilename)
    except NifError as e:
      msg.docError = e.msg
  w.d.poster.post msg

proc statCopies(w: Writer; t: Task) =
  ## Looks at the folder copy (`t.path`) and the local database (`t.source`). The answer
  ## is a log the UI thread takes (`folder-copy`), never a wait here for the window.
  proc one(path: string): tuple[status: string; size: int64; unix: int64] =
    if path.len == 0: return (status: "no", size: 0, unix: 0)
    try:
      let info = fs.getFileInfo(path)
      if info.kind != pcFile: return (status: "no", size: 0, unix: 0)
      (status: "yes", size: info.size, unix: info.lastWriteTime.toUnix)
    except OSError as e:
      if e.errorCode in [2'i32, 3, 20]: (status: "no", size: 0, unix: 0)
      else: (status: "silent", size: 0, unix: 0)
    except CatchableError:
      (status: "silent", size: 0, unix: 0)
  let copy = one(t.path)
  let local = one(t.source)
  let text = $t.serial & "\t" & copy.status & "\t" & $copy.size & "\t" & $copy.unix &
    "\t" & local.status & "\t" & $local.size & "\t" & $local.unix
  w.d.poster.post Msg(job: NoJob, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevInfo, source: "folder-copy", text: text))

func named(t: Task): string =
  ## What `t` is about, and where, for a message.
  let what = if t.what.len > 0: t.what
             else:
               case t.kind
               of tkPrune: "the old files of a folder"
               of tkList: "the list of the layouts"
               of tkRead: "a file to read"
               else: "a file"
  what & " (" & t.path & ")"

func folder(t: Task): string =
  ## The folder `t` works in.
  if t.kind in {tkPrune, tkList}: t.path else: t.path.parentDir

proc knows(d: ptr DiskObj; t: Task): bool =
  ## Whether a task ended in `t`'s folder before, this run.
  withLock d.lock:
    result = t.folder in d.answered

proc look(t: Task) =
  ## Looks at `t`'s folder: what it says does not matter, only that it came
  ## back (a drive that does not answer holds it).
  discard fs.dirExists(t.folder)

proc take(d: ptr DiskObj; t: Task) =
  ## Before a task (the thread's): whether its folder answers, by a look at
  ## it, unless a task ended there before.
  let known = d.knows(t)
  withLock d.lock:
    d.answering = known
  if not known:
    look(t)
    withLock d.lock:
      d.answering = true

proc answeredIn(d: ptr DiskObj; t: Task) =
  ## After a task (the thread's): its folder answered.
  withLock d.lock:
    if t.folder notin d.answered: d.answered.add t.folder

proc run(d: ptr DiskObj) {.thread.} =
  markWorkerThread()
  var w = Writer(d: d)
  while true:
    var t: Task
    withLock d.lock:
      while d.tasks.len == 0 and not d.quit:
        wait(d.changed, d.lock)
      if d.tasks.len == 0:
        break # quit, and nothing is left
      t = move d.tasks[0]
      d.tasks.delete 0
      d.busy = true
      d.since = getMonoTime()
      d.current = t.named
      d.holding = t.path
    d.take(t)
    case t.kind
    of tkAppend:
      w.appendTo(t)
      d.finished.atomicInc()
    of tkReplace: w.replaceReporting(t)
    of tkPrune: w.pruneDir(t)
    of tkRead: w.readFor(t)
    of tkRemove: w.removeFor(t)
    of tkPlace: w.placeFor(t)
    of tkStat: w.statCopies(t)
    of tkList:
      w.d.poster.post Msg(job: NoJob, kind: mkRead, purpose: rpLayouts, readPath: t.path,
        layouts: listLayouts(t.path, t.dirs))
    d.answeredIn(t)
    withLock d.lock:
      d.busy = false
      if d.tasks.len == 0: broadcast(d.idle)
  w.closeLogs()
  clearCycleRoots() # e.g. a caught exception's; and free the list before the thread ends
  withLock d.lock:
    d.ended = true
    broadcast(d.idle)

proc rescue(d: ptr DiskObj) {.thread.} =
  ## The helper: writes the tasks left `first`, one at a time, while the
  ## thread is held on a task in a folder that does not answer (`stop`);
  ## never the file the thread holds (its newer version waits for it).
  markWorkerThread()
  var w = Writer(d: d)
  while true:
    var t = Task()
    var found = false
    withLock d.lock:
      var i = 0
      while i < d.tasks.len and d.tasks[i].first and not found:
        if d.tasks[i].path != d.holding or not d.busy:
          t = move d.tasks[i]
          d.tasks.delete i
          found = true
        else:
          inc i
      if found:
        d.helperBusy = true
        d.helperSince = getMonoTime()
        d.helperCurrent = t.named
        d.helperAnswering = false
    if not found: break
    if not d.knows(t): look(t)
    withLock d.lock:
      d.helperAnswering = true
    w.replaceReporting(t) # (only replaces are left first)
    d.answeredIn(t)
    withLock d.lock:
      d.helperBusy = false
  clearCycleRoots()
  withLock d.lock:
    d.helperEnded = true

# ------------------------------------------------------------- the handle --

const DiskStopWait* = initDuration(milliseconds = 800)
  ## how long `stop` waits for the thread by default

proc askStop*(x: DiskIo) =
  ## Asks the thread to end once it has done what is left, without waiting.
  if x.p != nil:
    withLock x.p.lock:
      x.p.quit = true
      signal(x.p.changed)

proc stop*(x: DiskIo; deadline = getMonoTime() + DiskStopWait;
    stuckAfter = DiskStopWait; tick: proc () {.closure, raises: [].} = nil): bool {.discardable.} =
  ## Does what is left, then ends the thread, waiting for it until
  ## `deadline`, and no longer once a task whose folder has not answered
  ## (the module documentation) has been in hand for `stuckAfter`, after
  ## the tasks left `first` were given to the helper (`rescue`) and it is
  ## done or held too: true when it has ended; false when it is held by a
  ## drive that does not answer (or `deadline` came first), and it is then
  ## left to end on its own. `tick`, when given, is called about every 16 ms
  ## meanwhile (the caller draws). Idempotent; destroying the `DiskIo` does
  ## it.
  if x.p == nil or not x.p.started: return true
  if x.p.abandoned: return false
  x.askStop()
  var ended = false
  var ticked = getMonoTime()
  while true:
    var stuck, firsts, helped, helperDone = false
    let now = getMonoTime()
    withLock x.p.lock:
      helped = x.p.helperStarted
      ended = x.p.ended and (not helped or x.p.helperEnded)
      stuck = x.p.busy and not x.p.answering and now - x.p.since >= stuckAfter
      firsts = x.p.tasks.len > 0 and x.p.tasks[0].first
      helperDone = x.p.helperEnded or (x.p.helperBusy and not x.p.helperAnswering and
        now - x.p.helperSince >= stuckAfter)
    if ended or now >= deadline: break
    if stuck:
      if not helped and firsts:
        withLock x.p.lock:
          x.p.helperStarted = true
        createThread(x.p.helper, rescue, x.p)
      elif not helped or helperDone: break
    if tick != nil and now - ticked >= initDuration(milliseconds = 16):
      ticked = now
      tick()
    sleep 1
  if ended:
    joinThread(x.p.thread)
    if x.p.helperStarted: joinThread(x.p.helper)
    x.p.started = false
  else:
    x.p.abandoned = true
  ended

proc stuckOn*(x: DiskIo): string =
  ## What the thread is held on, when `stop` left it: the task in hand
  ## ("the settings (/home/...)"), and how many more wait; "" for nothing.
  if x.p != nil and x.p.abandoned:
    withLock x.p.lock:
      if x.p.busy: result = x.p.current
      if x.p.helperBusy:
        result.add (if result.len > 0: ", " else: "") & x.p.helperCurrent
      if x.p.tasks.len > 0:
        result.add (if result.len > 0: ", and " else: "") & $x.p.tasks.len &
          (if x.p.tasks.len == 1: " more file" else: " more files") & " to write"

proc `=destroy`*(x: DiskIo) =
  if x.p != nil:
    try: discard x.stop()
    except ResourceExhaustedError: discard # stop's own wait failed: the thread keeps its memory
    if not x.p.started: # else the thread still runs: its memory stays with it
      deinitCond(x.p.changed)
      deinitCond(x.p.idle)
      deinitLock(x.p.lock)
      `=destroy`(x.p[])
      deallocShared(x.p)

proc newDiskIo*(poster: sink Poster): DiskIo =
  ## Starts the disk thread; it reports through `poster`.
  let p = cast[ptr DiskObj](allocShared0(sizeof(DiskObj)))
  initLock p.lock
  initCond p.changed
  initCond p.idle
  p.poster = poster
  result = DiskIo(p: p)
  createThread(p.thread, run, p)
  p.started = true

proc leave(x: DiskIo; t: sink Task; batch: var int): bool {.discardable.} =
  ## Hands `t` to the thread: after the tasks waiting, or, `t.first`, before
  ## them (after those left `first` before it). False when the thread has stopped
  ## or was never started: `t` was not queued, and a waiter must not wait.
  if x.p == nil: return false
  withLock x.p.lock:
    if x.p.quit: return false
    case t.kind
    of tkReplace, tkRemove: # only the newest document of a path is written (or removed)
      # ... but a write under a name no file has (`fresh`: a backup) is a
      # file of its own, whatever name it was asked under: two resets in one
      # second ask for one name and must keep two backups
      if not t.fresh:
        for i in countdown(x.p.tasks.high, 0):
          if x.p.tasks[i].kind in {tkReplace, tkRemove} and not x.p.tasks[i].fresh and
              x.p.tasks[i].path == t.path:
            x.p.tasks.delete(i)
    of tkAppend: # one write for a run of appends to one file
      batch = x.p.appends # a merged append shares the last batch's acknowledgement
      if x.p.tasks.len > 0 and x.p.tasks[^1].kind == tkAppend and
          x.p.tasks[^1].path == t.path:
        template last: untyped = x.p.tasks[^1]
        if last.entries.len == 0: # its text, then this one's text and entries
          last.text.add t.text
          last.entries = move t.entries
          return true
        if t.text.len == 0:
          last.entries.add t.entries
          return true
      inc x.p.appends
      batch = x.p.appends
    of tkStat:
      for i in countdown(x.p.tasks.high, 0):
        if x.p.tasks[i].kind == tkStat and x.p.tasks[i].path == t.path:
          x.p.tasks.delete(i)
    of tkPrune, tkRead, tkList, tkPlace: discard
    if t.first:
      var at = 0
      while at < x.p.tasks.len and x.p.tasks[at].first: inc at
      x.p.tasks.insert(t, at)
    else: x.p.tasks.add t
    signal(x.p.changed)
    result = true

proc leave(x: DiskIo; t: sink Task): bool {.discardable.} =
  var batch = 0
  result = x.leave(t, batch)

proc replace*(x: DiskIo; path: string; text: sink string; what: string; done = "";
    entries: sink seq[LogEntry] = @[]; fresh = false; first = false; failNote = "";
    report = sdNone; revision = 0; serial = 0) =
  ## Writes `text`, then each of `entries` as a line (`fileLine`), to `path`
  ## atomically, soon (the module documentation); `what` names the document
  ## in a message ("the settings"), and `done`, when not "", is logged once
  ## it is written. With `fresh`, never over a file: under the first name
  ## no file has (`path`, or `-2`, `-3` ... before its extension), and
  ## `done` is followed by that path and a full stop. With `first`, before
  ## what waits to be written. `failNote`, when not "", ends the warning if
  ## the save fails. With a `report`, how the write ended comes back as an `mkSaved` message
  ## with `revision` and `serial`; the same warning again for it is not said again.
  if x.p != nil:
    x.leave Task(kind: tkReplace, path: path, text: text, what: what, done: done,
      entries: entries, fresh: fresh, first: first, failNote: failNote, report: report,
      revision: revision, serial: serial)

proc read*(x: DiskIo; path: string; purpose: ReadPurpose; limit: int) =
  ## Reads `path`, soon, and posts it as an `mkRead` message for `purpose`,
  ## with its NIF tree; a file larger than `limit` bytes is not read (the
  ## message says so).
  if x.p != nil:
    x.leave Task(kind: tkRead, path: path, purpose: purpose, limit: limit)

proc append*(x: DiskIo; path: string; text: sink string; what: string;
    entries: sink seq[LogEntry] = @[]; fresh = false;
    tick: proc () {.closure.} = nil) =
  ## Adds `text`, then each of `entries` as a line (`fileLine`), to the end
  ## of `path`, soon; `what` names the file in a message ("the session
  ## log"). With `fresh`, the first append to `path` this run starts a file of
  ## its own, never one an earlier run wrote: under the first name no file has
  ## (`path`, or `-2`, `-3` ... before its extension); the later appends to `path`
  ## go to that file. A file that could not be written is said once and not
  ## tried again this run. With `tick`, the caller checks completion and the
  ## deadline, calls `tick`, then sleeps 1 ms, while waiting up to 200 ms for
  ## this batch to flush or fail. A timed-out wait leaves the write queued, or
  ## running if it is already under way, and nothing is cancelled. Only the
  ## quit path passes `tick`, so `tick` runs on the UI thread only (it pumps
  ## the events there).
  if x.p != nil and (text.len > 0 or entries.len > 0):
    var batch = 0
    discard x.leave(Task(kind: tkAppend, path: path, text: text, what: what, entries: entries,
      fresh: fresh), batch)
    if tick != nil:
      let deadline = getMonoTime() + initDuration(milliseconds = 200)
      while x.p.finished.load < batch and getMonoTime() < deadline:
        tick()
        sleep 1

proc remove*(x: DiskIo; path: string; what: string; done = "") =
  ## Removes the file `path`, soon, in place of a replace of it waiting to
  ## be written; `what` names it in a message, and `done`, when not "", is
  ## logged once it is removed. A file that is not there is no problem.
  if x.p != nil:
    x.leave Task(kind: tkRemove, path: path, what: what, done: done)

proc prune*(x: DiskIo; dir, prefix, suffix: string; keep: Natural; spare = "") =
  ## Removes the files of `dir` whose names start with `prefix` and end with
  ## `suffix`, all but the `keep` last in name order, and never `spare`.
  if x.p != nil:
    x.leave Task(kind: tkPrune, path: dir, text: prefix, suffix: suffix, keep: keep,
      spare: spare)

proc statCopies*(x: DiskIo; copyPath, localPath: string; serial: int) =
  ## Looks at the folder copy and the local database on this thread and posts the answer
  ## (`folder-copy`). A stat of the same copy already waiting is replaced. A folder that
  ## does not answer holds this thread, not the one that asked.
  if x.p != nil:
    discard x.leave(Task(kind: tkStat, path: copyPath, source: localPath, serial: serial,
      what: "the folder's records copy"))

proc listLayouts*(x: DiskIo; configDir: string; presetDirs: seq[string]) =
  ## Lists the layouts in `configDir` and the presets in `presetDirs`
  ## (`layouts.listLayouts`), soon, and posts them as an `mkRead` message
  ## (`rpLayouts`).
  if x.p != nil:
    x.leave Task(kind: tkList, path: configDir, dirs: presetDirs)

proc freeReply(r: ptr PlaceReply) =
  deinitCond(r.cond)
  deinitLock(r.lock)
  `=destroy`(r[])
  deallocShared(r)

proc placeDbWait*(x: DiskIo; source, target, expect, beside: string;
    stop = JobContext()): PlaceWait =
  ## Puts the closed records database copy `source` in the place of `target` (`placeClosedDb`),
  ## when the file there has the stamp `expect` (`copyStamp`: "" when none is expected), and
  ## waits for that place; `source` is removed in every case. `plWritten` when it is in
  ## place, `plMoved` when the file there is not as expected (nothing is written), `plFailed`
  ## with the reason (the file there is as it was). A copy that is the target itself, or that
  ## cannot be looked at to tell, is `plFailed` and is not removed. With `beside` (a file of
  ## the project folder), the project folder not having it is `plFailed`: an unmounted share
  ## leaves an empty folder behind. `queued` false: the thread had stopped and did not take the copy
  ## (the caller still owns it). The pointer in the task is not owned
  ## by the thread: this frees it after the place, or at once when the task was not queued.
  ## `stop`, when it names a job, is asked inside the place, as the last thing before the
  ## rename: asked to stop, the file there stays and the temporary file is removed
  ## (`plFailed`, "cannot place ...: stopped").
  if x.p == nil:
    return PlaceWait(outcome: plFailed, error: "the disk thread has stopped")
  let reply = cast[ptr PlaceReply](allocShared0(sizeof(PlaceReply)))
  initLock reply.lock
  initCond reply.cond
  if not x.leave(Task(kind: tkPlace, path: target, source: source, expect: expect,
      beside: beside, reply: reply, stop: stop)):
    freeReply(reply)
    return PlaceWait(outcome: plFailed, error: "the disk thread has stopped")
  withLock reply.lock:
    while not reply.done:
      wait(reply.cond, reply.lock)
    result.outcome = PlacedAs(reply.outcome)
    result.queued = true
    if reply.errorLen > 0:
      result.error = newString(reply.errorLen)
      copyMem(addr result.error[0], addr reply.error[0], reply.errorLen)
  freeReply(reply)

proc placeDbWait*(x: ptr DiskIo; source, target, expect, beside: string;
    stop = JobContext()): PlaceWait {.gcsafe.} =
  ## `placeDbWait` of the disk thread `x` points at. The pointer is not owned.
  ## `stop` is asked inside the place, as the last thing before the rename.
  if x == nil:
    return PlaceWait(outcome: plFailed, error: "the disk thread has stopped")
  {.cast(gcsafe).}:
    result = x[].placeDbWait(source, target, expect, beside, stop)

proc flush*(x: DiskIo) =
  ## Waits until everything left so far is done.
  if x.p != nil:
    withLock x.p.lock:
      while x.p.started and (x.p.tasks.len > 0 or x.p.busy):
        wait(x.p.idle, x.p.lock)

proc flush*(x: ptr DiskIo) {.gcsafe.} =
  ## `flush` of the disk thread `x` points at, for a job that must read a
  ## document a queued write has not landed yet. The pointer is not owned.
  if x == nil or x.p == nil: return
  withLock x.p.lock:
    while x.p.started and (x.p.tasks.len > 0 or x.p.busy):
      wait(x.p.idle, x.p.lock)
