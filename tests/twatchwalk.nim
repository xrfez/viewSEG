## Random orders of five things that happen to an open file, one before each look of
## its watch: nothing, bytes added, a new time, other samples with the same size and
## time, the first size and time again, gone. The program is the real one; its watch
## is asked for each look here, and each open is held at its end for no look, one or
## two; a third of the orders begin with a reopen with options. At the end the file is
## there and holds still.
##
## - The samples shown are the file's. The one exception: a replacement with the size
##   and time of the file read, when no look since found it gone or other.
## - Nothing is waited for or opened any more.
##
## Seen to fail, each with one thing taken out: a file that is gone not marked unread,
## a change seen by a look not marked unread, the time taken after the open, the looks
## made during an open not asked: "old samples"; the wait dropped before the open:
## "not shown".
##
## The orders come from a fixed seed. `-d:WalkRuns=<n>` walks another number of them.
##
## Not on Windows: a file that is open mapped cannot be removed or replaced there.

import std/[assertions, atomics, importutils, os, random, sequtils, strutils, times]
import viewSEG/core/[appstate, filesystem, jobs]
import viewSEG/core/watch {.all.}
import viewSEG/core/state {.all.}
from parseSEG import index
from viewSEG/core/flows/base import watchOpen
import utils/[fixtures, waiting]

privateAccess(AppState)
privateAccess(Pending)
privateAccess(FolderWatch)
privateAccess(WatchObj)
privateAccess(Watcher)

const
  WalkRuns {.intdefine.} = 240
  Steps = 5
  Looks = Steps + 7   ## enough for the last open and the look after it
  FirstTrace = 3600 + 3200
  TraceBytes = 480 + LongSamples * 4
  RecordAt = [8, 260] ## the field record's bytes in a trace header and its extension

type
  Event = enum
    evSame = "same"
    evGrow = "grown"
    evRetime = "new time"
    evSwap = "swapped"
    evFirst = "first size and time"
    evGone = "gone"

  Disk = object
    ## The file as it is, or as it was read: `content` is its field record number.
    exists: bool
    traces, stamp, content: int

  Walk = object
    st: AppState
    watcher: Watcher
    path, trace, head: string
    disk, first: Disk
    contents: seq[Disk]  ## every version there was; `content` counts from 1
    seenOther: seq[bool] ## of each: a look since found the file gone, or with another size or time
    left: int            ## looks the open under way is still held for

var
  target: string       ## the file whose opens are held; set while no job runs
  letEnd: Atomic[bool] ## the open held at its end may go on
  heldNow: Atomic[int] ## opens held at their end
type OpenStep = enum
  osNone, osIndexing, osMapped
var step {.threadvar.}: OpenStep ## of the open this thread runs

proc noteIndexing(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  step = if not back and phase == "indexing": osIndexing else: osNone

proc holdOpens(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Holds an open where it asks for the file's size, the last it sees of the disk.
  {.cast(gcsafe).}:
    if step != osNone and path == target:
      if op == foMapped: step = osMapped
      elif op == foStat and step == osMapped:
        step = osNone
        discard heldNow.fetchAdd(1)
        var n = 0
        while not letEnd.load and n < 60_000:
          sleep 1
          inc n
        discard heldNow.fetchSub(1)

func bytes(w: Walk; d: Disk): string =
  result = w.head
  var trace = w.trace
  for at in RecordAt:
    trace[at] = '\0'
    trace[at + 1] = char(d.content shr 16 and 255)
    trace[at + 2] = char(d.content shr 8 and 255)
    trace[at + 3] = char(d.content and 255)
  for t in 1 .. d.traces: result.add trace

proc put(w: var Walk; traces, stamp: int) =
  ## A new version of the file, in one step.
  w.disk = Disk(exists: true, traces: traces, stamp: stamp, content: w.contents.len + 1)
  w.contents.add w.disk
  w.seenOther.add false
  let aside = w.path.parentDir.parentDir / "aside.tmp"
  writeFile(aside, w.bytes(w.disk))
  setLastModificationTime(aside, fromUnix(1_700_000_000 + stamp))
  moveFile(aside, w.path)

proc happens(w: var Walk; e: Event) =
  let stamp = w.contents.len + 1 # a time no version had
  case e
  of evSame: discard
  of evGrow: w.put(w.disk.traces + 1, stamp)
  of evRetime: w.put(w.disk.traces, stamp)
  of evSwap: w.put(w.disk.traces, w.disk.stamp)
  of evFirst: w.put(w.first.traces, w.first.stamp)
  of evGone:
    if w.disk.exists: removeFile(w.path)
    w.disk.exists = false

proc held(w: Walk): bool = heldNow.load > 0

proc quiet(w: Walk): bool =
  ## Whether every job but an open held at its end has ended.
  let active = w.st.jobs.active
  if w.held: active.countIt(it.state == jsRunning) == heldNow.load
  else: active.len == 0

proc goOn(w: var Walk) =
  ## Lets what is held end, and what follows from it.
  letEnd.store(true)
  doAssert w.st.settle(w.st.jobs.active.len == 0), "an open did not end"
  letEnd.store(false)

proc settled(w: var Walk; hold: int) =
  ## Waits until nothing moves by itself; an open that has just got to its end is held
  ## for `hold` looks, one no longer wanted for none.
  let was = w.held
  doAssert w.st.settle(w.quiet()), "the jobs did not come to rest"
  if w.held:
    if not was: w.left = hold
    if w.st.opening.allIt(it.path != w.path or it.unwanted): w.goOn()

proc look(w: var Walk) =
  w.watcher.take()
  for i, d in w.contents:
    if not w.disk.exists or (d.traces, d.stamp) != (w.disk.traces, w.disk.stamp):
      w.seenOther[i] = true
  let news = w.watcher.look()
  if news.len > 0:
    w.st.mailbox.post Msg(kind: mkWatched, watchGen: w.watcher.gen, watched: news)

func shown(w: Walk): int =
  ## The version shown; 0 for none.
  if w.st.sessions.len == 1: int(w.st.sessions[0].file.index.keys[0].record) else: 0

proc run(w: var Walk; events: array[Steps, Event]; hold: int; early, optioned: bool): string =
  ## Walks `events`; "" or what is wrong in the end. An open ends before (`early`) or
  ## after the look of its turn. `optioned`: a reopen with options is under way.
  w.put(2, w.contents.len + 1)
  w.first = w.disk
  for _ in 1 .. 3:
    w.look()
    w.settled(0)
    if w.held: w.goOn()
  result = ""
  if w.shown != w.disk.content: return "the first version is not shown"
  if optioned:
    w.st.apply Command(kind: ckReopen, reopenPath: w.path, openChoice: OpenChoice(verifyAll: true))
    w.settled(hold)
  for turn in 0 ..< Looks:
    if turn < Steps: w.happens(events[turn])
    elif turn == Steps and not w.disk.exists: w.happens(evFirst)
    template endOfOpen() =
      if w.held:
        if w.left == 0: w.goOn()
        else: dec w.left
        w.settled(hold)
    if early: endOfOpen()
    w.look()
    w.settled(hold)
    if not early: endOfOpen()
  if w.held: result = "still being opened"
  elif w.st.reopens.len > 0: result = "still waited for"
  elif w.shown != w.disk.content:
    let i = w.shown - 1
    if i < 0: result = "not shown"
    elif w.seenOther[i]: result = "old samples"
  if w.held: w.goOn()

proc walk(fx: Fixtures; listed: bool; seed: int; runs: int) =
  let dir = fx.dir / ("walk " & $listed)
  createDir(dir)
  let one = readFile(fx.oneTraceSegy)
  doAssert one.len == FirstTrace + TraceBytes
  var w = Walk(st: initAppState(watchEvery = initDuration(hours = 1)),
    path: canonical(dir / "shot.sgy"), head: one[0 ..< FirstTrace], trace: one[FirstTrace .. ^1])
  w.put(2, 1)
  target = w.path
  letEnd.store(true)
  if listed: w.st.apply Command(kind: ckBrowse, paths: @[dir], showFirst: true)
  else: w.st.apply Command(kind: ckShowFile, panel: MainPanel, path: w.path)
  doAssert w.st.settle(w.shown == 1 and w.st.jobs.active.len == 0 and
    not w.st.fileList.scanning), "not shown"
  letEnd.store(false)
  # From here on the looks are made here, with the notes the watch is given.
  w.st.watch.stop()
  discard w.st.drainInbox()
  w.watcher = Watcher(p: w.st.watch.p)
  w.watcher.p.fresh = listed
  w.st.watchOpen()
  var rand = initRand(seed)
  var bad: seq[string] = @[]
  for _ in 1 .. runs:
    var events: array[Steps, Event]
    for e in events.mitems: e = rand.rand(Event)
    let hold = rand.rand(2)
    let early = rand.rand(1) == 0
    let optioned = rand.rand(2) == 0
    let why = w.run(events, hold, early, optioned)
    if why.len > 0:
      bad.add why & ": " & events.join(", ") & "; held for " & $hold & ", early " & $early &
        ", optioned " & $optioned
  letEnd.store(true)
  discard w.st.shutdown()
  doAssert bad.len == 0, $bad.len & " of " & $runs & (if listed: " (listed)" else: "") &
    " ended wrong; the first: " & bad[0]

proc main*() =
  setFsHook(holdOpens)
  setJobHook(noteIndexing)
  defer:
    letEnd.store(true)
    setFsHook(nil)
    setJobHook(nil)
  withFixtures fx:
    for listed in [false, true]: walk(fx, listed, 20261225 + ord(listed), WalkRuns div 2)

when isMainModule:
  main()
