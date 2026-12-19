## The thread that closes files, so the UI thread never does.
##
## Closing a seismic file unmaps it and closes its descriptor. On a network
## share that no longer answers, the close can wait for the share; and
## parseSEG 0.11 unmaps and closes under one lock of its own, so while one
## close waits, every other open and close in the program waits for it too.
## The UI thread hands a file it no longer needs to this thread (`drop`)
## and goes on; the thread releases the files one after another.
##
## - **When.** Only once nothing reads the file: `AppState` drops a file
##   after its close job (which waits for every job and every reader's hold
##   on it), or one it never handed to a reader (an open no longer wanted, a
##   prepared file not stepped to).
## - **Told.** A file handed over with `report` is announced (`mkClosed`) once that mapping
##   is let go. `AppState` says "Closed" only when no mapping of the path remains.
## - **ORC.** The UI thread empties its list of cycle roots before it hands
##   a file over (`core/threads`, "Handing objects to another thread"), and
##   the thread empties its own after each file.
## - **Stop.** `stop` waits until a deadline for the files handed over to be
##   closed; a thread held by a share is left to end on its own, with its
##   memory and the files it has not closed yet.

import std/[locks, monotimes, os, times]
import inbox, jobs, session, threads

const CloserStopWait* = initDuration(milliseconds = 500)
  ## how long `stop` waits by default

type
  Handed = object
    ## A file handed over, and whether the state waits to hear it let go.
    session: Session
    path: string
    report: bool

  CloserObj = object
    lock: Lock
    changed: Cond
    files: seq[Handed] ## to close, oldest first
    poster: Poster     ## where a released file is reported (`mkClosed`)
    held: bool         ## the thread takes no file (`hold`)
    quit, ended, abandoned: bool
    started: bool
    thread: Thread[ptr CloserObj]

  Closer* = object
    ## The thread. Move-only; a default `Closer` is none (`drop` then
    ## releases the file where it is called).
    p: ptr CloserObj

proc `=destroy`*(x: Closer)
proc `=wasMoved`*(x: var Closer) = x.p = nil
proc `=copy`*(dest: var Closer; src: Closer) {.error.}
proc `=dup`*(src: Closer): Closer {.error.}

func isNil*(x: Closer): bool {.inline.} =
  ## Whether `x` is none.
  x.p == nil

proc take(p: ptr CloserObj): Handed =
  ## The oldest file handed over, waiting for one while none is or the thread is
  ## held; none (a nil session) once `stop` asked and none is left.
  withLock p.lock:
    while (p.files.len == 0 or p.held) and not p.quit:
      wait(p.changed, p.lock)
    if p.files.len > 0:
      result = move p.files[0]
      p.files.delete(0)

proc run(p: ptr CloserObj) {.thread.} =
  markWorkerThread()
  while true:
    # Taken by a call, not in place under the lock: Nim 2.4 compiles a
    # `s = nil` after `s` was moved into inside `withLock`'s try as a plain
    # store, which left every file open and mapped to the end of the run.
    var h = p.take()
    if h.session.isNil: break
    h.session = nil # unmapped and closed here
    clearCycleRoots()
    if h.report: p.poster.post Msg(job: NoJob, kind: mkClosed, closedPath: h.path)
  withLock p.lock:
    p.ended = true

proc newCloser*(poster: sink Poster): Closer =
  ## Starts the thread; it reports the files it released through `poster`.
  let p = cast[ptr CloserObj](allocShared0(sizeof(CloserObj)))
  initLock p.lock
  p.poster = poster
  initCond p.changed
  result = Closer(p: p)
  createThread(p.thread, run, p)
  p.started = true

proc drop*(x: Closer; s: sink Session; report = false) =
  ## Hands `s`, which nothing reads any more, to the thread, which closes
  ## its file. With `report`, the thread posts `mkClosed` with the file's path
  ## once the file is closed. UI thread.
  if s.isNil: return
  if x.p == nil:
    return # (`s` is released here)
  clearCycleRoots() # nothing of `s` stays listed on this thread
  withLock x.p.lock:
    x.p.files.add Handed(session: s, path: s.path, report: report)
    signal(x.p.changed)

proc hold*(x: Closer; on: bool) =
  ## Makes the thread take no file while `on`, so a test sees the state between a
  ## hand-over and the close. `stop` ends a hold.
  if x.p == nil: return
  withLock x.p.lock:
    x.p.held = on
    signal(x.p.changed)

proc stop*(x: Closer; deadline = getMonoTime() + CloserStopWait): bool {.discardable.} =
  ## Closes what was handed over, then ends the thread, waiting for it
  ## until `deadline`: true when it ended; false when a share holds it (it
  ## is then left, with the files it has not closed). Idempotent.
  if x.p == nil or not x.p.started: return true
  if x.p.abandoned: return false
  withLock x.p.lock:
    x.p.quit = true
    x.p.held = false
    signal(x.p.changed)
  var ended = false
  while true:
    withLock x.p.lock:
      ended = x.p.ended
    if ended or getMonoTime() >= deadline: break
    sleep 1
  if ended:
    joinThread(x.p.thread)
    x.p.started = false
  else:
    x.p.abandoned = true
  ended

proc `=destroy`*(x: Closer) =
  if x.p != nil:
    discard x.stop()
    if not x.p.started: # else the thread still runs: its memory stays with it
      deinitCond(x.p.changed)
      deinitLock(x.p.lock)
      `=destroy`(x.p[])
      deallocShared(x.p)
