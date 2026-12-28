## Station moves of a raw file whose correlated view, made on demand, is on show. The view's
## traces have the raw file's keys, so the two take a move once and give it back once: the raw
## file while it is open, the view when it is left alone.
##
## On a SEG-D record as opened and joined to a survey 50 m east of its headers, and on a joined
## SEG-Y survey (`Setup`):
## - a receiver moved 40 m and the move forgotten: every key is what it was (on a file not
##   joined, what a fresh open reads), sources too, with Correlate on and after it is off; the
##   move shows in both, in the position check and in the position of the trace;
## - Correlate turned on or off before, between and after the move and the undo (`Turn`);
## - two moves of one station, taken back one after the other;
## - the readers of both let go while the keys are written, by a job of the moves or by a join,
##   and a panel turned to the other file or to another record meanwhile shows it afterwards; a
##   view made just before is shown only once the keys are written; the reader of a view that is
##   closing is waited for;
## - the raw file closed under the view, before the move, at rest, and with the move waiting or
##   being written: the view takes the moves from there on;
## - in a project: a station the survey lacks, a survey imported with the view on show, and a
##   station moved during that import.
## - closing the view, by Correlate off or another reference, while the raw file's move job or join
##   waits for a reader: the job stays; the raw file closed while a join writes: the view takes the
##   result, and while one still reads: the view takes the move; the raw file opened again;
## - what is the view's alone still ends with it, and with both files closed the jobs go.
## A station move names a receiver: no command moves a source.
##
## Seen to fail: with a move job for the view too, "SEG-D, as opened: forgotten: trace 2 has the
## receiver at 500040.0, not 500000.0". With the view matched to the project's survey for a move
## too, "4 matches for two moves"; with one left in the queue served, "got a job of its own".
## With the job holding only its own file's path, "a reader could take hold of" the view, and
## with a closing view's path left out, "the move does not wait for a reader"; with the view's
## panel not paused, the job never started. The same of a join: "a reader of the view holds the
## keys while a join writes them", "the join waits for the reader of the view". With a blocked
## panel not kept for the job's end, "is busy" in Messages. With a view shown without asking for
## such a job, "a view was shown while its keys were written".
## With what the moves replaced not handed to the view, "closed at rest: trace 2 has the receiver
## at 500040.0"; with the job's result left to the closed file, the same "with the move being
## written"; without a turn for the view, the move was lost ("has 500000.0 and not 500040.0");
## handed over when the view closes as well, "off after the move: ... 500090.0, not 500050.0".
## With the view's join keeping what the moves replaced for the view, "given back 500040.0, not
## 500000.0"; starting from nothing, "the station the survey lacks at 500040.0".
## With closing the view cancelling the raw file's jobs, "a move's job queued, Correlate off"
## finds the job cancelled; with a join kept whether or not its file is open, "the read of a
## closed file goes on"; without the handover to the view, no "Station moves applied to".

## Without the exclusive job checks, selecting read keys during a move and changing
## gather found a trace during a join. Caching the empty answer lost it after the join.

import std/[assertions, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[jobs, session, stationmoves]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/base import enqueueMoves
import utils/[farsurvey, fixtures, steps, waiting]

const
  Applying = "applying station moves" ## the phase of the job that writes the keys
  Matching = "matching"               ## that of a join's job, which applies the moves too
  Reading = "matching the traces"     ## that of its read before, which writes no key
  Own = "reading for the view alone"  ## that of the test's own job
  Metres = 40.0

type
  Setup = enum
    segdOpened = "SEG-D, as opened"
    segdJoined = "SEG-D, joined"
    segyJoined = "SEG-Y, joined"

  Turn = enum ## when Correlate is turned
    onAfterMove = "on after the move"
    offAfterMove = "off after the move"
    offAndOn = "off and on after the move"

  Placed = tuple[srcX, srcY, rcvX, rcvY, rcvZ, offset, cmpX, cmpY: float64]

func placedOf(k: TraceKeys): Placed =
  (k.srcX, k.srcY, k.rcvX, k.rcvY, k.rcvZ, k.offset, k.cmpX, k.cmpY)

func same(a, b: Placed): bool =
  result = true
  for x, y in fields(a, b):
    if not (x == y or (x != x and y != y)): result = false

func near(a, b: float64): bool = abs(a - b) <= 0.01

proc keysOf(s: Session): seq[Placed] =
  for t in 0 ..< s.len: result.add placedOf(s.filePtr[].traceKeys(t))

proc keysOnDisk(path: string): seq[Placed] =
  var file = openSeismic(path, keys = true)
  for t in 0 ..< file.len: result.add placedOf(file.traceKeys(t))
  file.close()

proc hasKeys(s: Session; want: seq[Placed]; what: string) =
  let now = s.keysOf
  doAssert now.len == want.len, what
  for t in 0 ..< want.len:
    doAssert same(now[t], want[t]), what & ": trace " & $t & " has the receiver at " &
      $now[t].rcvX & ", not " & $want[t].rcvX & " (" & $now[t] & ", " & $want[t] & ")"

proc raw(st: AppState): Session = st.sessions.filterIt(not it.derived)[0]
proc view(st: AppState): Session = st.sessions.filterIt(it.isCorrelatedView)[0]
proc onShow(st: AppState): Session = st.sessions[st.shownFile(st.findPanel(MainPanel))]
proc said(st: AppState): string = st.log.mapIt(it.text).join(" / ")

proc quiet(st: AppState): bool =
  ## Nothing runs, the panel has its record, and the position check has its answer.
  st.jobs.active.len == 0 and st.panel(MainPanel).laidOut and st.recordQc.job == NoJob

proc storesSweep(st: var AppState; fromMs = 0.0) =
  ## Stores 20 ms of the first trace from `fromMs` on in the archive and chooses it.
  doAssert st.settle(st.referencesLoaded), "the archive was not read"
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
    trace: st.sessions[0].base, fromMs: fromMs, toMs: fromMs + 20))
  doAssert st.settle(st.references.entries.anyIt(it.name == "sweep")), st.said
  for e in st.references.entries:
    if e.name == "sweep": st.apply Command(kind: ckSelectReference, refId: e.id)

proc opens(st: var AppState; path, home: string; sweepMs = 0.0) =
  st.rememberFilesIn(home)
  var settings = st.settings
  settings.files.prepareNext = false
  settings.map.filters = {mfPositionOff}
  st.apply Command(kind: ckSettings, settings: settings)
  st.setCorrelateLimit(1) # a view, never a copy
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.quiet), st.said
  st.storesSweep(sweepMs)

proc joins(st: var AppState; survey: tuple[s, r, x: string]) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.raw.id, joinFiles: @[
    JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
    JoinFile(path: survey.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
    joinUnits: JoinUnits(survey: suMetres))
  doAssert st.settle(st.joinReport.serial > before and not st.importing and st.quiet), st.said

proc correlate(st: var AppState; on: bool) =
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: on)

proc correlated(st: var AppState; on: bool) =
  st.correlate(on)
  doAssert st.settle(st.onShow.isCorrelatedView == on and st.quiet), st.said
  doAssert st.sessions.len == (if on: 2 else: 1), st.said

proc start(st: var AppState; fx: Fixtures; setup: Setup): int =
  ## Opens the file of `setup`; gives the trace whose receiver is moved.
  case setup
  of segdOpened, segdJoined:
    st.opens(fx.twoSetSegd(), fx.dir / "home")
    result = 2 # (a time break and a pilot first)
  of segyJoined:
    st.opens(fx.surveySegy(), fx.dir / "home", FlatS * 1000 - 10) # (the first event)
    result = 0
  if setup != segdOpened: st.joins(fx.surveyFarther())

proc moveOf(k: TraceKeys; dx: float64; fromTime = none(float64)): Command =
  Command(kind: ckStationMove, moveLine: k.rcvLine, movePoint: k.rcvPoint, moveIndex: 0,
    moveX: k.rcvX + dx, moveY: k.rcvY, moveHasFrom: fromTime.isSome,
    moveFrom: fromTime.get(0.0))

func forgotten(move: Command): Command =
  result = move
  result.moveForget = true

proc does(st: var AppState; cmd: Command) =
  st.apply cmd
  doAssert st.settle(st.quiet and not st.importing and st.joinUnderWay.job == NoJob), st.said

proc showsMove(st: AppState; t: int; want: seq[Placed]; dx: float64; what: string) =
  for s in st.sessions:
    let now = s.filePtr[].traceKeys(t)
    doAssert near(now.rcvX, want[t].rcvX + dx), what & ": " & s.name & " has " & $now.rcvX &
      " and not " & $(want[t].rcvX + dx)
    doAssert near(now.srcX, want[t].srcX), what & ": the source moved"

proc undone(fx: Fixtures; setup: Setup) =
  let what = $setup
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, setup)
  let path = st.raw.path
  let was = st.raw.keysOf
  if setup == segdOpened: st.raw.hasKeys(keysOnDisk(path), what & ", opened")
  st.correlated(true)
  let off = st.recordQc.geometry.receiversOff
  if setup != segdOpened: doAssert off > 1, what & ": " & $off & " off"
  let (revision, gen) = (st.view.keysRevision, st.panel(MainPanel).sourceGen)
  # to its header's position in a joined file, so that the check's count falls
  let dx = if setup == segdOpened: Metres else: -50.0
  let move = moveOf(st.raw.filePtr[].traceKeys(t), dx)
  st.does move
  st.showsMove(t, was, dx, what & ", moved")
  # the view is asked for nothing: its panel read again, its keys' revision and the check new
  doAssert st.panel(MainPanel).sourceGen > gen, what & ": the view was not read again"
  doAssert st.view.keysRevision > revision and st.recordQc.key.file == st.view.id, what
  if setup != segdOpened:
    doAssert st.recordQc.geometry.receiversOff < off, what & ": the check still says " & $off
  doAssert st.log.countIt("Station moves applied to" in it.text) == 1, what & ": " & st.said
  st.does move.forgotten
  st.view.hasKeys(was, what & ": forgotten")
  doAssert st.recordQc.geometry.receiversOff == off, what & ": the check after the undo"
  st.correlated(false)
  st.raw.hasKeys(was, what & ": forgotten, Correlate off")
  if setup == segdOpened: st.raw.hasKeys(keysOnDisk(path), what & ": not the file's")

proc turned(fx: Fixtures; turn: Turn) =
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdJoined)
  let was = st.raw.keysOf
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  if turn != onAfterMove: st.correlated(true)
  st.does move
  if turn == onAfterMove: st.correlated(true)
  else: st.correlated(false)
  if turn == offAndOn: st.correlated(true)
  st.showsMove(t, was, Metres, $turn)
  st.does move.forgotten
  st.raw.hasKeys(was, $turn)
  st.correlated(turn == offAfterMove)
  st.raw.hasKeys(was, $turn & ", turned again")

proc twoMoves(fx: Fixtures; setup: Setup) =
  # one for every record, one from a time before the record on, which wins
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, setup)
  let was = st.raw.keysOf
  st.correlated(true)
  let keys = st.raw.filePtr[].traceKeys(t)
  let first = moveOf(keys, Metres)
  st.does first
  if setup == segyJoined: # (its records have no time: the second takes the first's place)
    st.does moveOf(keys, 2 * Metres)
    st.showsMove(t, was, 2 * Metres, $setup & ", moved twice")
  else:
    let second = moveOf(keys, 2 * Metres, some(1.0))
    st.does second
    st.showsMove(t, was, 2 * Metres, $setup & ", moved twice")
    st.does second.forgotten
    st.showsMove(t, was, Metres, $setup & ", the second forgotten")
  st.does first.forgotten
  st.view.hasKeys(was, $setup & ", both forgotten")

proc lettingGo(fx: Fixtures; change: string) =
  ## The move's job at its writing step: no reader of the raw file or of the view holds it,
  ## and none can take hold. `change` is what the user does to the panel meanwhile.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segyJoined)
  let was = st.raw.keysOf
  st.correlated(true)
  let paths = [st.raw.path, st.view.path]
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  holdStep(Applying)
  st.apply move
  doAssert waitUntil((discard st.drainInbox(); inStep(Applying).len == 1)), st.said
  for path in paths:
    doAssert st.jobs.held(path) == 0, "a reader holds " & path.escape & " while keys change"
    doAssert st.jobs.exclusivePending(path), "a reader could take hold of " & path.escape
  # a trace selected now is not looked for in the next record: its keys are half written
  st.apply Command(kind: ckSelect, traces: @[st.raw.base + t], mode: smReplace)
  doAssert st.lastTracesKept == 0, "keys a job is writing were read for the traces selected last"
  st.apply Command(kind: ckClearSelection)
  case change
  of "Correlate off": st.correlate(false)
  of "another record": st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
  else: discard
  for path in paths:
    doAssert st.jobs.held(path) == 0, change & ": a reader took hold of " & path.escape
  releaseStep(Applying)
  doAssert st.settle(st.quiet), change & ": the panel shows nothing; " & st.said
  doAssert "is busy" notin st.said, change & ": " & st.said
  st.showsMove(t, was, Metres, change)
  st.does move.forgotten
  st.raw.hasKeys(was, change)

proc madeMeanwhile(fx: Fixtures) =
  ## The view is made, not yet taken in, when the move's job starts to write.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  let was = st.raw.keysOf
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  st.correlate(true)
  doAssert waitUntil(st.jobs.active.len == 0 and st.jobs.finishPending), "no view was made"
  doAssert st.sessions.len == 1
  holdStep(Applying)
  st.apply move
  doAssert waitUntil(inStep(Applying).len == 1), "the move's job did not start"
  for i in 0 ..< 20: discard st.drainInbox()
  doAssert st.sessions.len == 1, "a view was shown while its keys were written"
  releaseStep(Applying)
  doAssert st.settle(st.onShow.isCorrelatedView and st.quiet), st.said
  st.showsMove(t, was, Metres, "made meanwhile")
  st.does move.forgotten
  st.view.hasKeys(was, "made meanwhile")

proc heldOff(fx: Fixtures) =
  ## A view that is closing, whose reader has not let go yet, keeps the move's job waiting; and
  ## a view that has a turn in the queue all the same gets no job.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  let was = st.raw.keysOf
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  st.correlated(true)
  st.enqueueMoves(st.view.id)
  st.does move
  doAssert st.jobs.list.countIt(it.spec.title.startsWith("Apply station moves")) == 1,
    "a view waiting in the queue got a job of its own"
  st.does move.forgotten
  st.raw.hasKeys(was, "the view in the queue")
  let path = st.view.path
  doAssert st.jobs.hold(path)
  st.correlate(false)
  doAssert st.sessions.len == 1 and st.isClosing(path)
  st.apply move
  let jobs = st.jobs.list.filterIt(it.spec.title.startsWith("Apply station moves") and
    it.state in {jsQueued, jsRunning})
  doAssert jobs.len == 1 and path in jobs[0].spec.exclusive,
    "the move does not wait for a reader of the view that is closing"
  doAssert st.jobs.release(path)
  doAssert st.settle(st.quiet), st.said
  st.showsMove(t, was, Metres, "held off")

type Closing = enum
  atRest = "closed at rest"
  jobWaits = "closed with the move's job waiting for a reader"
  queued = "closed with the move queued"
  writing = "closed with the move being written"
  beforeMove = "closed before the move"

proc rawClosed(fx: Fixtures; closing: Closing) =
  ## The raw file closed under the view, which then takes the moves for the keys it reads.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  let was = st.raw.keysOf
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  st.correlated(true)
  let close = Command(kind: ckClose, file: st.raw.id)
  case closing
  of atRest:
    st.does move
    st.apply close
  of jobWaits: # (the close cancels it)
    let path = st.raw.path
    doAssert st.jobs.hold(path)
    st.apply move
    st.apply close
    doAssert st.jobs.release(path)
  of queued:
    # another move's job is at its writing step, so this one waits in the queue
    holdStep(Applying)
    st.apply moveOf(st.raw.filePtr[].traceKeys(t + 1), Metres)
    doAssert waitUntil((discard st.drainInbox(); inStep(Applying).len == 1)), st.said
    st.apply move
    st.apply close
    releaseStep(Applying)
  of writing:
    holdStep(Applying)
    st.apply move
    doAssert waitUntil((discard st.drainInbox(); inStep(Applying).len == 1)), st.said
    st.apply close
    releaseStep(Applying)
  of beforeMove:
    st.apply close
    doAssert st.settle(st.sessions.len == 1 and st.quiet), st.said
    st.apply move
  doAssert st.settle(st.sessions.len == 1 and st.quiet), $closing & ": " & st.said
  st.showsMove(t, was, Metres, $closing)
  st.does move.forgotten
  if closing == queued:
    doAssert near(st.view.filePtr[].traceKeys(t).rcvX, was[t].rcvX), $closing
    st.does moveOf(st.view.filePtr[].traceKeys(t + 1), 0).forgotten
  st.view.hasKeys(was, $closing)

proc makesProject(st: var AppState; fx: Fixtures; sweepMs = 0.0) =
  createDir(fx.dir / "field")
  st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job",
    dataFolders: @[fx.dir / "field"])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.quiet), st.said
  st.storesSweep(sweepMs) # (a project has an archive of its own)

proc matches(st: AppState): int =
  ## How many matches of the open files to the project's survey were asked for.
  st.jobs.list.countIt(it.spec.title.startsWith("Match "))

proc inProject(fx: Fixtures; importedLast: bool) =
  ## Line 100 is in the survey and line 101 is not, so a join leaves the latter's keys alone.
  ## With `importedLast` the survey comes when the stations are moved and the view is on show.
  let what = if importedLast: "imported last" else: "imported first"
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  let lacking = t + 12
  let own = st.raw.keysOf
  st.makesProject(fx)
  if not importedLast: st.joins(fx.surveyFarther())
  let was = st.raw.keysOf
  st.correlated(true)
  let moves = [moveOf(st.raw.filePtr[].traceKeys(t), Metres),
    moveOf(st.raw.filePtr[].traceKeys(lacking), Metres)]
  let before = st.matches
  for move in moves: st.does move
  if not importedLast:
    doAssert st.matches == before + 2, what & ": " & $(st.matches - before) &
      " matches for two moves of one file's keys"
  if importedLast:
    st.joins(fx.surveyFarther())
    doAssert st.settle(st.quiet and not st.importing), st.said
  for i in [t, lacking]:
    let now = st.view.filePtr[].traceKeys(i).rcvX
    doAssert near(now, was[i].rcvX + Metres), what & ": moved, at " & $now
  for move in moves: st.does move.forgotten
  for s in st.sessions:
    let now = s.keysOf
    doAssert near(now[t].rcvX, own[t].rcvX + 50), what & ": the survey's station at " &
      $now[t].rcvX
    doAssert near(now[lacking].rcvX, own[lacking].rcvX), what &
      ": the station the survey lacks at " & $now[lacking].rcvX & ", not " & $own[lacking].rcvX
  if not importedLast: st.raw.hasKeys(was, what)

proc movedWhileImporting(fx: Fixtures) =
  ## A station moved while the raw file is matched to the survey just imported: the view, next in
  ## the queue, is matched before the raw file is again, and its join is the first to apply the
  ## move. What the move replaced is the raw file's to give back.
  var st = initAppState()
  defer: st.shutdown()
  let lacking = st.start(fx, segdOpened) + 12
  let own = st.raw.keysOf
  st.makesProject(fx)
  st.correlated(true)
  let survey = fx.surveyFarther()
  let move = moveOf(st.raw.filePtr[].traceKeys(lacking), Metres)
  holdStep(Matching)
  st.apply Command(kind: ckJoin, joinFile: st.raw.id, joinFiles: @[
    JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
    JoinFile(path: survey.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
    joinUnits: JoinUnits(survey: suMetres))
  doAssert waitUntil((discard st.drainInbox(); inStep(Matching).len == 1)), st.said
  doAssert st.joinUnderWay.session == st.raw.id
  st.apply move
  releaseStep(Matching)
  doAssert st.settle(st.quiet and not st.importing and st.joinUnderWay.job == NoJob), st.said
  let now = st.view.filePtr[].traceKeys(lacking).rcvX
  doAssert near(now, own[lacking].rcvX + Metres), "moved while importing, at " & $now
  st.does move.forgotten
  let back = st.view.filePtr[].traceKeys(lacking).rcvX
  doAssert near(back, own[lacking].rcvX), "moved while importing: given back " & $back &
    ", not " & $own[lacking].rcvX

proc closedBehind(fx: Fixtures; project: bool) =
  ## Two files open: the raw file waits for its turn behind the other one (for a job of its own,
  ## or in a `project` for a join) when it is closed. Its view takes that turn.
  let what = "closed behind another file" & (if project: ", in a project" else: "")
  var st = initAppState()
  defer: st.shutdown()
  st.opens(fx.exactLengthSegd(), fx.dir / "home")
  if project:
    st.makesProject(fx)
    st.joins(fx.surveyFarther())
  let other = st.sessions[0].id
  # (opened beside the first, which stays open, and shown in its place)
  st.apply Command(kind: ckOpen, paths: @[fx.twoSetSegd()])
  doAssert st.settle(st.sessions.len == 2 and st.quiet and not st.importing), st.said
  let second = st.onShow.id
  doAssert st.sessions[0].id == other and st.sessions[1].id == second
  st.correlate(true)
  doAssert st.settle(st.onShow.isCorrelatedView and st.quiet), st.said
  let was = st.view.keysOf
  let move = moveOf(st.view.filePtr[].traceKeys(2), Metres)
  let phase = if project: Matching else: Applying
  holdStep(phase)
  st.apply move
  doAssert waitUntil((discard st.drainInbox(); inStep(phase).len == 1)), st.said
  st.apply Command(kind: ckClose, file: second)
  doAssert near(st.view.filePtr[].traceKeys(2).rcvX, was[2].rcvX), what & ": it did not wait"
  releaseStep(phase)
  doAssert st.settle(st.quiet and not st.importing), what & ": " & st.said
  let now = st.view.filePtr[].traceKeys(2).rcvX
  doAssert near(now, was[2].rcvX + Metres), what & ": the view has the receiver at " & $now
  st.does move.forgotten
  st.view.hasKeys(was, what)

proc joinLettingGo(fx: Fixtures) =
  ## In a project with a survey the move is applied by a join: the view's reader lets go too,
  ## and what the panel turns to meanwhile is shown once the join is done.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segyJoined)
  st.makesProject(fx, FlatS * 1000 - 10)
  st.joins(fx.surveyFarther())
  let was = st.raw.keysOf
  st.correlated(true)
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  let path = st.view.path
  let k = st.findPanel(MainPanel)
  st.apply Command(kind: ckSelect, traces: @[st.view.base + 4], mode: smReplace)
  doAssert st.lastTracesKept == 1
  holdStep(Matching)
  st.apply move
  let started = waitUntil((discard st.drainInbox(); inStep(Matching).len == 1))
  if not started: # (or the quit waits for the join for good)
    releaseStep(Matching)
    discard st.jobs.release(path)
  doAssert started, "the join waits for the reader of the view"
  doAssert st.jobs.held(path) == 0 and st.jobs.exclusivePending(path),
    "a reader of the view holds the keys while a join writes them"
  st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
  doAssert st.jobs.held(path) == 0
  doAssert "is busy" notin st.said, st.said
  let during = st.lastTracesHere(k)
  releaseStep(Matching)
  doAssert during.traces.len == 0 and during.missing.len == 0, "searched during join"
  # Ask again before a layout or the join's reply can change the panel's stamp.
  doAssert waitUntil(not st.jobs.exclusivePending(path))
  st.apply Command(kind: ckHover, trace: -1)
  let expected = @[st.view.gathers[1].traces.a + 4]
  doAssert st.lastTracesHere(k).traces == expected, "no search after join"
  doAssert st.settle(st.onShow.isCorrelatedView and st.quiet and not st.importing), st.said
  doAssert st.lastTracesHere(k).traces == expected, "lost the match after layout"
  doAssert "is busy" notin st.said, st.said
  st.showsMove(t, was, Metres, "by a join")
  st.does move.forgotten
  st.raw.hasKeys(was, "by a join")

type
  Waits = enum ## the job held queued by a reader of the raw file
    movesOwn = "the move's job"
    movesByProject = "a project's join"
    movesByImport = "the user's import"

  ViewGone = enum ## how the view is closed meanwhile
    byOff = "Correlate off"
    byReference = "another reference"

proc imports(st: var AppState; survey: tuple[s, r, x: string]) =
  ## The user's import of `survey` for the raw file, not waited for.
  st.apply Command(kind: ckJoin, joinFile: st.raw.id, joinFiles: @[
    JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
    JoinFile(path: survey.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
    joinUnits: JoinUnits(survey: suMetres))

proc secondReference(st: var AppState; fromMs: float): tuple[first, second: string] =
  ## Stores another sweep and leaves the first one chosen.
  for e in st.references.entries:
    if e.name == "sweep": result.first = e.id
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "other",
    trace: st.sessions[0].base, fromMs: fromMs, toMs: fromMs + 12))
  doAssert st.settle(st.references.entries.anyIt(it.name == "other") and st.quiet), st.said
  for e in st.references.entries:
    if e.name == "other": result.second = e.id
  st.apply Command(kind: ckSelectReference, refId: result.first)
  doAssert st.settle(st.quiet and st.onShow.isCorrelatedView), st.said

proc queuedKept(fx: Fixtures; waits: Waits; gone: ViewGone) =
  ## The view is closed while the job that will write the raw file's keys waits.
  let what = $waits & " queued, " & $gone
  var st = initAppState()
  defer: st.shutdown()
  var t = st.start(fx, if waits == movesByProject: segyJoined else: segdOpened)
  let own = st.raw.keysOf
  if waits == movesByProject:
    st.makesProject(fx, FlatS * 1000 - 10)
    st.joins(fx.surveyFarther())
  elif waits == movesByImport:
    t += 12 # (a station the survey lacks)
  let survey = if waits == movesByImport: fx.surveyFarther() else: default(
    tuple[s, r, x: string])
  let was = st.raw.keysOf
  st.correlated(true)
  var refs: tuple[first, second: string]
  if gone == byReference:
    refs = st.secondReference(if waits == movesByProject: FlatS * 1000 - 10 else: 0.0)
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  if waits == movesByImport: st.does move
  let applied = st.log.countIt("Station moves applied to" in it.text)
  let oldView = st.view.id
  let path = st.raw.path
  doAssert st.jobs.hold(path)
  case waits
  of movesOwn:
    st.apply move
    doAssert st.jobs.list.anyIt(it.spec.title.startsWith("Apply station moves") and
      it.state == jsQueued), what
  of movesByProject, movesByImport:
    if waits == movesByProject: st.apply move
    else: st.imports(survey)
    doAssert waitUntil((discard st.drainInbox(); st.joinUnderWay.step == jpJoining and
      st.joinUnderWay.job != NoJob)), what & ": " & st.said
  case gone
  of byOff: st.correlate(false)
  of byReference: st.apply Command(kind: ckSelectReference, refId: refs.second)
  doAssert st.jobs.release(path)
  doAssert st.settle(st.quiet and not st.importing and st.joinUnderWay.job == NoJob and
    st.onShow.isCorrelatedView == (gone == byReference)), what & ": " & st.said
  if gone == byReference: doAssert st.view.id != oldView, what & ": the same view"
  doAssert "import was cancelled" notin st.said, what & ": " & st.said
  doAssert not st.jobs.list.anyIt(it.state == jsCancelled and
    (it.spec.title.startsWith("Apply station moves") or
    it.spec.title.startsWith("Import the survey"))), what & ": " & st.said
  let now = st.raw.filePtr[].traceKeys(t).rcvX
  doAssert near(now, was[t].rcvX + Metres), what & ": the raw file has " & $now
  doAssert st.log.countIt("Station moves applied to" in it.text) == applied + 1,
    what & ": " & st.said
  st.does move.forgotten
  if waits == movesByImport:
    let back = st.raw.filePtr[].traceKeys(t).rcvX
    doAssert near(back, own[t].rcvX), what & ": given back " & $back
  else:
    st.raw.hasKeys(was, what)

type Writes = enum ## the join that writes while the raw file is closed
  projectsJoin = "a project's join"
  forgottenMeanwhile = "a project's join, the move forgotten meanwhile"
  usersImport = "the user's import"
  viewClosedToo = "a project's join, the view closed after it"

proc rawClosedJoining(fx: Fixtures; writes: Writes) =
  ## The view takes what the running join does to the keys.
  let what = "closed while " & $writes & " writes"
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened) + 12 # (a station the survey lacks)
  let own = st.raw.keysOf
  var survey: tuple[s, r, x: string]
  if writes == usersImport: survey = fx.surveyFarther()
  else:
    st.makesProject(fx)
    st.joins(fx.surveyFarther())
  let was = st.raw.keysOf
  st.correlated(true)
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  if writes == usersImport: st.does move
  let revision = st.view.keysRevision
  holdStep(Matching)
  if writes == usersImport: st.imports(survey)
  else: st.apply move
  doAssert waitUntil((discard st.drainInbox(); inStep(Matching).len == 1)), what & ": " & st.said
  st.apply Command(kind: ckClose, file: st.raw.id)
  if writes == forgottenMeanwhile: st.apply move.forgotten
  if writes == viewClosedToo: st.apply Command(kind: ckClose, file: st.view.id)
  releaseStep(Matching)
  let left = if writes == viewClosedToo: 0 else: 1
  doAssert st.settle(st.sessions.len == left and st.jobs.active.len == 0 and not st.importing and
    st.joinUnderWay.job == NoJob), what & ": " & st.said
  if writes == viewClosedToo: return
  doAssert st.settle(st.quiet), what & ": " & st.said
  if writes != forgottenMeanwhile:
    doAssert st.log.countIt("Station moves applied to" in it.text) >= 1, what & ": " & st.said
    doAssert st.view.keysRevision > revision, what & ": the view's keys are not taken in"
    let now = st.view.filePtr[].traceKeys(t).rcvX
    doAssert near(now, was[t].rcvX + Metres), what & ": the view has " & $now
    st.does move.forgotten
  if writes == usersImport:
    let back = st.view.filePtr[].traceKeys(t).rcvX
    doAssert near(back, own[t].rcvX), what & ": given back " & $back & ", not " & $own[t].rcvX
  else:
    st.view.hasKeys(was, what)

proc rawClosedReading(fx: Fixtures) =
  ## Closed while a project's join still reads: that join ends with its file, and the view
  ## takes the move on its own.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segyJoined)
  st.makesProject(fx, FlatS * 1000 - 10)
  st.joins(fx.surveyFarther())
  let was = st.raw.keysOf
  st.correlated(true)
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  holdStep(Reading)
  st.apply move
  doAssert waitUntil((discard st.drainInbox(); inStep(Reading).len == 1)), st.said
  let read = st.joinUnderWay.job
  st.apply Command(kind: ckClose, file: st.raw.id)
  doAssert st.jobs.list.anyIt(it.id == read and it.cancelRequested),
    "the read of a closed file goes on"
  releaseStep(Reading)
  doAssert st.settle(st.sessions.len == 1 and st.quiet and not st.importing and
    st.joinUnderWay.job == NoJob), st.said
  let now = st.view.filePtr[].traceKeys(t).rcvX
  doAssert near(now, was[t].rcvX + Metres), "closed while the join reads: the view has " & $now
  st.does move.forgotten
  st.view.hasKeys(was, "closed while the join reads")

proc reopened(fx: Fixtures) =
  ## The raw file closed and opened again while the move waits: the open waits behind the move's
  ## job, and each of the two files then takes the move and gives it back.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  let was = st.raw.keysOf
  st.correlated(true)
  let move = moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  let path = st.raw.path
  doAssert st.jobs.hold(path)
  st.apply move
  st.apply Command(kind: ckClose, file: st.raw.id)
  st.apply Command(kind: ckOpen, paths: @[path])
  doAssert st.jobs.release(path)
  doAssert st.settle(st.sessions.len == 2 and st.quiet and not st.importing), st.said
  st.showsMove(t, was, Metres, "opened again")
  st.does move.forgotten
  for s in st.sessions: s.hasKeys(was, "opened again: " & s.name)

proc ownJobsEnd(fx: Fixtures) =
  ## A job that reads the view alone ends with it (one that stands for its read or its record
  ## check). With both files closed, the move's job goes too.
  var st = initAppState()
  defer: st.shutdown()
  let t = st.start(fx, segdOpened)
  st.correlated(true)
  holdStep(Own)
  let job = st.jobs.submit(JobSpec(title: "Read the view", lane: jlBackground,
    reads: @[st.view.path]), proc (ctx: JobContext) {.gcsafe.} = ctx.setPhase Own)
  doAssert waitUntil(inStep(Own).len == 1), "the view's job did not start"
  st.correlate(false)
  doAssert st.jobs.list.anyIt(it.id == job and it.cancelRequested), "the view's job outlived it"
  releaseStep(Own)
  doAssert st.settle(st.quiet), st.said
  st.correlated(true)
  let raw = st.raw.path
  doAssert st.jobs.hold(raw)
  st.apply moveOf(st.raw.filePtr[].traceKeys(t), Metres)
  st.apply Command(kind: ckClose, file: st.raw.id)
  st.apply Command(kind: ckClose, file: st.view.id)
  doAssert st.jobs.list.anyIt(it.spec.title.startsWith("Apply station moves") and
    it.state == jsCancelled), "a move's job outlived both files: " & st.said
  doAssert st.jobs.release(raw)
  doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0), st.said

proc importEnds(fx: Fixtures) =
  ## Both files closed while the user's import waits to write: it is cancelled.
  var st = initAppState()
  defer: st.shutdown()
  discard st.start(fx, segdOpened)
  let survey = fx.surveyFarther()
  st.correlated(true)
  let raw = st.raw.path
  doAssert st.jobs.hold(raw)
  st.imports(survey)
  doAssert waitUntil((discard st.drainInbox(); st.joinUnderWay.step == jpJoining and
    st.joinUnderWay.job != NoJob)), st.said
  let job = st.joinUnderWay.job
  st.apply Command(kind: ckClose, file: st.raw.id)
  st.apply Command(kind: ckClose, file: st.view.id)
  doAssert st.jobs.list.anyIt(it.id == job and it.state == jsCancelled),
    "the import outlived both files: " & st.said
  doAssert st.jobs.release(raw)
  doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0), st.said

proc main*() =
  installSteps()
  defer: setJobHook(nil)
  for setup in Setup:
    block:
      withFixtures fx: undone(fx, setup)
    block:
      withFixtures fx: twoMoves(fx, setup)
  for turn in Turn:
    withFixtures fx: turned(fx, turn)
  for change in ["nothing", "Correlate off", "another record"]:
    withFixtures fx: lettingGo(fx, change)
  block:
    withFixtures fx: madeMeanwhile(fx)
  block:
    withFixtures fx: heldOff(fx)
  for closing in Closing:
    withFixtures fx: rawClosed(fx, closing)
  for importedLast in [false, true]:
    withFixtures fx: inProject(fx, importedLast)
  for project in [false, true]:
    withFixtures fx: closedBehind(fx, project)
  block:
    withFixtures fx: movedWhileImporting(fx)
  block:
    withFixtures fx: joinLettingGo(fx)
  for waits in Waits:
    for gone in ViewGone:
      withFixtures fx: queuedKept(fx, waits, gone)
  for writes in Writes:
    withFixtures fx: rawClosedJoining(fx, writes)
  block:
    withFixtures fx: rawClosedReading(fx)
  block:
    withFixtures fx: reopened(fx)
  block:
    withFixtures fx: ownJobsEnd(fx)
  block:
    withFixtures fx: importEnds(fx)
  echo "tstationmoveview: ok"

when isMainModule: main()
