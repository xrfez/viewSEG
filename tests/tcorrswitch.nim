## The Correlate toggle holds the correlated copy in memory when it fits, and shows a
## correlated view of the raw file when it would be larger than the state's limit.
##
## A refusal adopts nothing under either limit, and a sweep of one sample is refused by the
## view's build in the words the copy's job gives.
##
## The plot of a view draws what the plot of the copy draws, when it is first shown and after
## each pause of its reader (a leap-second change, a station move, a join), and Compare takes a
## trace of it as correlated; a plot of the raw file beside it draws the raw file. A hidden
## trace stays hidden after each pause.
##
## Seen to fail: with the limit ignored, "a view was not adopted with a small limit"; with
## a view for every copy, "the copy that fits was adopted as a view"; with the sentence
## not said, "the on-demand sentence was logged 0 times". With the position check decoding the
## headers of a view that has no Recorded layer of its own, "the correlated view reread headers".
## With a revision of the keys kept by the view itself, "a view and its raw file have other
## revisions of the same keys". With the view left out of `gatherSource`, "the plot of the view
## does not show the copy's samples"; left out in one of the three resumes, the same after a
## "leap-second change", a "station move" or a "join"; with `hidden` left out there, "the hidden
## trace is back on the plot" after each. With the view not given to `compareTraceWork`,
## "Compare holds 200 samples of the view's trace, not the 149 correlated"; with its
## check of the numbers left out, "Compare holds samples that are not numbers"; with its check
## of the rows not read left out, "a trace that cannot be read gave 90 samples". With the cut
## compiled for Windows too, the compile for Windows stops at "undeclared identifier:
## 'ftruncate'".

import std/[assertions, math, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[comparejobs, correlatejobs, correlateread, filesystem, inbox, jobs,
  leapfile, references, session, threads]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey as flowSurvey {.all.} import pauseReaders, resumeReaders
when defined(posix): import std/posix
import utils/[faultyfs, fixtures, waiting, tilefixtures]

const OnDemand = "Correlated on demand: the correlated copy would be"

proc said(st: AppState; text: string): int =
  for e in st.log:
    if text in e.text: inc result

proc shownSession(st: AppState): Session =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: st.sessions[i] else: nil

proc correlating(st: var AppState; raw: string; toMs: float64; limit: int64) =
  ## Shows `raw`, stores a sweep of `toMs` from its trace, and turns Correlate on.
  let name = "sweep" & $int(toMs)
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  st.rememberFilesIn(raw.parentDir / "switch-config")
  st.setCorrelateLimit(limit)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: raw)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
    "the raw file was not shown"
  doAssert st.settle(st.referencesLoaded), "the archive was not read"
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: name,
    trace: st.sessions[0].base, fromMs: 0, toMs: toMs))
  doAssert st.settle(st.references.entries.anyIt(it.name == name)),
    "the sweep was not stored"
  for e in st.references.entries:
    if e.name == name: st.apply Command(kind: ckSelectReference, refId: e.id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)

proc listenOf(s: Session): seq[float32] =
  ## Trace 0 of `s` in listen time, whichever way `s` holds it.
  if s.isCorrelatedView:
    var ws = newWorkspace(s.correlatedView)
    markWorkerThread() # the read is a worker's
    let x = readListenChunk(s.correlatedView, s.filePtr, 0 .. 0, ws)
    markUiThread()
    for j in 0 ..< x.shape[1]: result.add x[0, j]
  else:
    let x = s.filePtr[].readTraces(0 .. 0)
    for j in 0 ..< x.shape[1]: result.add x[0, j]

proc asked(st: var AppState; id: PanelId; view: Viewport): Tile =
  ## The tile `view` of panel `id` is drawn from.
  st.apply Command(kind: ckView, panel: id, view: view)
  let k = st.findPanel(id)
  template p: untyped = st.panels[k]
  doAssert st.settle(p.laidOut and p.pending.gen == p.requestGen and st.tiles(k).len > 0 and
    st.tiles(k).lastTile.request == p.pending), "the view was not answered"
  st.tiles(k).lastTile.copyTile

proc drawn(st: var AppState; id: PanelId): seq[seq[float32]] =
  ## What panel `id` draws of a file of one trace, with no gain: every sample; those of a
  ## tenth of the time, zoomed in; the whole at a few samples a pixel; and the whole as wiggles
  ## (the values and their extremes).
  doAssert st.settle(st.panel(id).laidOut), "the plot was not laid out"
  var display = st.panel(id).layers[0].display
  (display.gain, display.mode) = (dgNone, dmDensity)
  st.apply Command(kind: ckDisplay, panel: id, display: display)
  let layout = st.panel(id).layout
  let whole = layout.fitAll(640, 2 * layout.samples)
  let every = st.asked(id, whole)
  doAssert every.request.decimation == 1 and every.columns == layout.samples
  let (first, count) = (layout.samples div 2, layout.samples div 10)
  var part = whole
  part.timeMs.lo = layout.t0Ms + float64(first) * layout.dtMs
  part.timeMs.hi = part.timeMs.lo + float64(count) * layout.dtMs
  let few = layout.fitAll(640, layout.samples div 4)
  let resampled = st.asked(id, few)
  doAssert resampled.request.decimation > 1, "the plot was not resampled"
  let zoomed = st.asked(id, part) # after the resampled one, so that it is read anew
  doAssert zoomed.request.decimation == 1, "not zoomed in"
  # (how far a request reads ahead of the view follows the drive's speed: the view alone)
  let at = first - zoomed.request.firstSample
  result = @[every.data, zoomed.data[at ..< at + count], resampled.data]
  display.mode = dmWiggle
  st.apply Command(kind: ckDisplay, panel: id, display: display)
  let wiggles = st.asked(id, few)
  doAssert wiggles.envelope.len > 0, "no wiggles were asked for"
  result.add wiggles.data
  result.add wiggles.envelope

type Resume = enum
  ## What pauses a plot's reader and has it take its file again.
  reLeap = "leap-second change"
  reMove = "station move"
  reJoin = "join"

proc pausedBy(st: var AppState; what: Resume) =
  ## The reader of every plot lets go of its file for `what`, and takes it again.
  let before = st.panels.mapIt((it.sourceGen, it.jumps))
  case what
  of reLeap: st.apply Command(kind: ckAddLeap, leapYear: 2028, leapMonth: 1, leapStep: 1)
  of reMove: st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
    moveIndex: 1, moveX: OriginX + 7, moveY: OriginY)
  of reJoin:
    # Called as a join calls them: which of the open files a join takes is not looked at here.
    for k in 0 ..< st.panels.len: st.pauseReaders([st.sessions[st.shownFile(k)].path])
    st.resumeReaders()
  for k in 0 ..< st.panels.len:
    doAssert st.settle(st.panels[k].sourceGen != before[k][0] and
      st.panels[k].jumps != before[k][1] and st.jobs.active.len == 0),
      "a plot was not paused and laid out again by a " & $what

proc leapsAsShipped() =
  ## The leap table and its count of changes, one of each for the process, as at the start: a
  ## file opened after a change has its times read again before it is shown.
  useLeapTable(defaultLeapTable())
  publishLeapGen(0)

proc refusedBy(raw: string; limit: int64): CorrelateResult =
  ## The job on a pilot of one sample, finished: `limit` picks the copy or the view.
  var file = openSeismic(raw, keys = true)
  var jobs = initJobs()
  try:
    let ask = CorrelateAsk(file: addr file, path: raw, marked: @[])
    let load = CorrelateLoad(pilotTrace: 0, record: "the record",
      pilot: PilotRule(name: "one", trace: 1, startMs: 0, spanMs: DtMs))
    let spec = JobSpec(title: "Correlate", lane: jlBackground, reads: @[raw],
      cancellable: true)
    let id = jobs.submit(spec, correlateOrView(ask, load, limit, addr result))
    doAssert waitUntil(jobs.list.anyIt(it.id == id and
      it.state in {jsDone, jsFailed, jsCancelled})),
      "the job did not finish"
  finally:
    jobs.stop()
  file.close()

proc hiddenStaysHidden(fx: Fixtures) =
  ## A killed trace left out of the plot stays out when the reader takes its file again.
  const Killed = 3
  var st = initAppState(watchEvery = initDuration(hours = 1))
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.longRecordSegy())
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
  var settings = st.settings
  settings.hideKilled = true
  st.apply Command(kind: ckSettings, settings: settings)
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[0].base + Killed], on: true)
  template left(): seq[int] = toSeq(0 ..< Channels).filterIt(it != Killed)
  doAssert st.settle(st.panel(MainPanel).shown == left), "the killed trace was not hidden"
  for what in Resume:
    st.pausedBy(what)
    doAssert st.panel(MainPanel).shown == left and
      st.panel(MainPanel).layout.traces == Channels - 1,
      "the hidden trace is back on the plot after a " & $what
  discard st.shutdown()
  leapsAsShipped()

func wave(i: int): float32 = float32(sin(0.4 * float64(i + 1)))

proc compareOf(path: string; cutTo = 0): CompareNews =
  ## What Compare's job posts for the one trace of the record at `path`, read through a view
  ## made with a sweep of ten samples. `cutTo` above 0 cuts the open file to that many bytes.
  var file = openSeismic(path, keys = true)
  var jobs = initJobs()
  let box = initInbox()
  try:
    let sweep = toSeq(0 ..< 10).mapIt(wave(it))
    let built = initCorrelateView(addr file, sweep, DtMs, [])
    doAssert built.refusal.len == 0, built.refusal
    when defined(posix):
      if cutTo > 0:
        let f = open(path, fmReadWriteExisting)
        doAssert ftruncate(f.getFileHandle, Off(cutTo)) == 0
        f.close()
    discard jobs.submit(JobSpec(title: "Copy a trace for compare", lane: jlInteractive),
      compareTraceWork(addr file, path, getFileSize(path), 0, OwnFilter(), false, 0, 1,
        box.poster, built.view))
    var got: seq[Msg] = @[]
    doAssert waitUntil((box.drainInto(got); got.anyIt(it.kind == mkCompare))), "nothing was posted"
    for m in got:
      if m.kind == mkCompare: result = m.compareNews
  finally:
    jobs.stop()
  file.close()

proc compareReadsAView(fx: Fixtures) =
  ## A sample that is not a number is 0 in Compare's copy of a view's trace, and a trace that
  ## cannot be read is said, not shown as zeros.
  var samples = toSeq(0 ..< 100).mapIt(wave(it))
  samples[50] = NaN
  let odd = compareOf(fx.tracesSegy("not-a-number.sgy", [samples]))
  doAssert odd.failure.len == 0 and odd.samples.len == 90, odd.failure
  doAssert odd.samples.allIt(abs(it) < Inf), "Compare holds samples that are not numbers"
  when defined(posix): # (Windows refuses to cut a file that is mapped)
    let cut = compareOf(fx.tracesSegy("cut.sgy", [samples]), cutTo = 3700)
    doAssert "the trace could not be read" in cut.failure,
      "a trace that cannot be read gave " & $cut.samples.len & " samples: " & cut.failure

proc main*() =
  withFixtures fx:
    fx.hiddenStaysHidden()
    fx.compareReadsAView()
    let raw = fx.oneTraceSegy()
    var inMemory: seq[float32] = @[]
    var copyDrawn: seq[seq[float32]] = @[] # what the plot of the copy in memory draws
    var rawDrawn: seq[seq[float32]] = @[]

    block fits:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlating(raw, 100, MaxPrepareBytes)
      doAssert st.settle(st.shownSession != nil and st.shownSession.derived and
        st.jobs.active.len == 0), "the correlated record was not shown"
      doAssert not st.shownSession.isCorrelatedView,
        "the copy that fits was adopted as a view"
      doAssert st.said(OnDemand) == 0, "the on-demand sentence was said for a copy that fits"
      inMemory = listenOf(st.shownSession)
      copyDrawn = st.drawn(MainPanel)
      doAssert copyDrawn[0] == inMemory, "the copy's plot does not show the copy's samples"
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      doAssert st.settle(not st.shownSession.derived and st.jobs.active.len == 0)
      rawDrawn = st.drawn(MainPanel)
      doAssert rawDrawn[0].len == LongSamples and rawDrawn[0] != copyDrawn[0]
      discard st.shutdown()

    block tooLarge:
      install()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlating(raw, 100, 1)
      doAssert st.settle(st.shownSession != nil and st.shownSession.derived and
        st.jobs.active.len == 0), "the correlated record was not shown"
      block checks:
        # in a block of its own: no reference to the view is left to hold the raw file
        let view = st.shownSession
        doAssert view.isCorrelatedView, "a view was not adopted with a small limit"
        doAssert inMemory.len > 0 and listenOf(view) == inMemory,
          "the view's samples differ from the in-memory copy's"
      doAssert st.said(OnDemand) == 1,
        "the on-demand sentence was logged " & $st.said(OnDemand) & " times"
      doAssert st.said("listen time") >= 1, "the job's report lines were not logged"
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      doAssert st.said(OnDemand) == 1, "the on-demand sentence was logged again"
      let rawSession = st.sessions[st.originIndex(raw)]
      doAssert st.survey.findTraces(rawSession.id) >= 0
      let reads = calls(foHeaders)
      for filters in [{mfPositionOff}, {mfNoPosition}, {mfPositionOff}]:
        var settings = st.settings
        settings.map.filters = filters
        st.apply Command(kind: ckSettings, settings: settings)
        doAssert st.settle(st.jobs.active.len == 0)
        if mfPositionOff in filters:
          doAssert st.recordQc.geometry.ready
          doAssert calls(foHeaders) == reads, "the correlated view reread headers"
      let shown = st.sessions.findIt(it.isCorrelatedView)
      st.sessions[shown].setKeysRevision(3)
      doAssert st.sessions[shown].keysRevision == 3 and rawSession.keysRevision == 3,
        "a view and its raw file have other revisions of the same keys"
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      doAssert st.settle(not st.correlateOn and not st.sessions.anyIt(it.derived) and
        st.shownSession != nil and not st.shownSession.derived), "the raw record was not shown"
      doAssert st.settle(close(rawSession)), "a view still holds the raw file"
      discard st.shutdown()

    block drawnFromTheView:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlating(raw, 100, 1)
      doAssert st.settle(st.shownSession.isCorrelatedView and st.jobs.active.len == 0)
      doAssert st.drawn(MainPanel) == copyDrawn,
        "the plot of the view does not show the copy's samples"
      let beside = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: beside, path: raw)
      doAssert st.settle(st.panel(beside).laidOut and st.jobs.active.len == 0)
      doAssert not st.sessions[st.shownFile(st.findPanel(beside))].derived
      doAssert st.drawn(beside) == rawDrawn, "the raw file beside the view does not show its own"
      block compared:
        let traces = [cwA: st.shownSession.base,
          cwB: st.sessions[st.shownFile(st.findPanel(beside))].base]
        for slot in [cwA, cwB]:
          st.apply Command(kind: ckSetCompare, compareSlot: slot, compareTrace: traces[slot])
        doAssert st.settle(st.compareA.filled and st.compareB.filled and not st.compareWaiting)
        doAssert st.compareA.samples == inMemory, "Compare holds " & $st.compareA.samples.len &
          " samples of the view's trace, not the " & $inMemory.len & " correlated"
        doAssert st.compareB.samples == rawDrawn[0], "Compare does not hold the raw trace"
      for what in Resume:
        st.pausedBy(what)
        doAssert st.shownSession.isCorrelatedView, "a " & $what & " took the view off the plot"
        doAssert st.drawn(MainPanel) == copyDrawn,
          "after a " & $what & ", the plot of the view does not show the copy's samples"
        doAssert st.drawn(beside) == rawDrawn,
          "after a " & $what & ", the raw file does not show its own samples"
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      doAssert st.settle(st.shownSession != nil and not st.shownSession.derived and
        st.jobs.active.len == 0), "the raw record was not shown"
      doAssert st.drawn(MainPanel) == rawDrawn, "with Correlate off, the plot is not the raw file's"
      discard st.shutdown()
      leapsAsShipped()

    for limit in [MaxPrepareBytes, 1'i64]:
      # a sweep as long as the record: refused the same way under either limit
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlating(raw, -1, limit)
      doAssert st.settle(not st.correlateOn and st.jobs.active.len == 0),
        "the toggle stayed on after a refusal: " & st.log.mapIt(it.text).join(" / ")
      doAssert not st.sessions.anyIt(it.derived), "a refused correlation adopted a session"
      doAssert st.said("there is no listen time") == 1, "the refusal was not logged once"
      discard st.shutdown()
    # a sweep of one sample fits the estimate and is refused by the view's own build
    let copy = refusedBy(raw, MaxPrepareBytes)
    let view = refusedBy(raw, 1)
    doAssert not copy.ok and copy.opened.isNil and "at least two samples" in copy.failure,
      "the copy's refusal was " & copy.failure
    doAssert not view.ok and view.opened.isNil and not view.onDemand and
      view.failure == copy.failure, "the view's refusal was " & view.failure
  echo "tcorrswitch: ok"

when isMainModule: main()
