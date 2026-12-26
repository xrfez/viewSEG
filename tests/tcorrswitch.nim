## The Correlate toggle holds the correlated copy in memory when it fits, and shows a
## correlated view of the raw file when it would be larger than the state's limit.
##
## A refusal adopts nothing under either limit, and a sweep of one sample is refused by the
## view's build in the words the copy's job gives.
##
## The plot of a view draws what the plot of the copy draws: when a record is first shown,
## after Next and Previous, zoomed in, and after each pause of its reader (a join, a station
## move, a leap-second change). Compare takes a trace of it as correlated, as A and as B,
## and takes the same samples from the in-memory copy. A plot of the raw file beside it
## draws the raw file, and Compare copies the raw trace of it.
##
## Seen to fail: with the limit ignored, "a view was not adopted with a small limit"; with
## a view for every copy, "the copy that fits was adopted as a view"; with the sentence
## not said, "the on-demand sentence was logged 0 times". With the view left out of the source
## `newSource` makes, "the view, first shown: the plot does not show the correlated samples";
## left out in one of the three resumes, the same "after a join", "after a station move" or
## "after a leap-second change". With the view not given to `compareTraceWork`, "Compare's A
## holds 200 samples of the view's trace, not the 149 correlated"; with its check of the
## numbers left out, "Compare holds samples that are not numbers"; with its check of the rows
## not read left out, "a trace that cannot be read gave 90 samples".

import std/[assertions, math, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[comparejobs, correlatejobs, correlateread, inbox, jobs, leapfile,
  references, session, threads]
import viewSEG/core/state {.all.}
when not defined(windows): import std/posix
import utils/[fixtures, waiting]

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

proc twoRecordsSegy(fx: Fixtures): string =
  ## Two records of one trace each, `LongSamples` samples: sines of 25 and of 40 Hz.
  result = fx.dir / "two-records.sgy"
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 viewSEG test fixture: two records of one trace"]))
  for i, hz in [25.0, 40.0]:
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) = (float64(i + 1), 1.0, 0.0,
      DtMs * 1000, tsLive)
    let samples = toSeq(0 ..< LongSamples).mapIt(
      float32(sin(2 * PI * hz * float64(it) * DtMs / 1000)))
    w.writeTrace(k, samples)
  let log = w.close()
  doAssert log.len == 0, $log

proc asked(st: var AppState; id: PanelId; view: Viewport): Tile =
  ## The tile that panel `id` draws `view` from.
  st.apply Command(kind: ckView, panel: id, view: view)
  let k = st.findPanel(id)
  template p: untyped = st.panels[k]
  doAssert st.settle(p.laidOut and p.pending.gen == p.requestGen and st.tiles(k).len > 0 and
    st.tiles(k)[^1].request == p.pending), "the view was not answered"
  st.tiles(k)[^1]

proc drawn(st: var AppState; id: PanelId): seq[seq[float32]] =
  ## What panel `id` draws of a record of one trace, with no gain: every sample; those of a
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
  let few = layout.fitAll(640, layout.samples div 4)
  let resampled = st.asked(id, few)
  doAssert resampled.request.decimation > 1, "the plot was not resampled"
  let (first, count) = (layout.samples div 2, layout.samples div 10)
  var part = whole
  part.timeMs.lo = layout.t0Ms + float64(first) * layout.dtMs
  part.timeMs.hi = part.timeMs.lo + float64(count) * layout.dtMs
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

proc goTo(st: var AppState; id: PanelId; gather: int) =
  ## Shows record `gather` of the file panel `id` shows, as Next and Previous do.
  st.apply Command(kind: ckGather, panel: id, gather: gather)
  doAssert st.settle(st.panel(id).layers[0].source.gather == gather and st.panel(id).laidOut),
    "record " & $(gather + 1) & " was not shown"

type Resume = enum
  ## What pauses a plot's reader and has it take its file again.
  reJoin = "join"
  reMove = "station move"
  reLeap = "leap-second change"

proc pausedBy(st: var AppState; what: Resume) =
  ## The reader of every plot lets go of its file for `what`, and takes it again.
  let before = st.panels.mapIt((it.sourceGen, it.jumps))
  case what
  of reJoin:
    # Called as a join calls them: which of the open files a join takes is not looked at here.
    for k in 0 ..< st.panels.len: st.pauseReaders(st.sessions[st.shownFile(k)].path)
    st.resumeReaders()
  of reMove: st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
    moveIndex: 1, moveX: OriginX + 7, moveY: OriginY)
  of reLeap: st.apply Command(kind: ckAddLeap, leapYear: 2028, leapMonth: 1, leapStep: 1)
  for k in 0 ..< st.panels.len:
    doAssert st.settle(st.panels[k].sourceGen != before[k][0] and
      st.panels[k].jumps != before[k][1] and st.jobs.active.len == 0),
      "a plot was not paused and laid out again by a " & $what

proc leapsAsShipped() =
  ## The leap table and its count of changes, one of each for the process, as at the start: a
  ## file opened after a change has its times read again before it is shown.
  useLeapTable(defaultLeapTable())
  publishLeapGen(0)

proc drawnFromItsCorrelation(fx: Fixtures) =
  ## The plot of a view, and Compare's copies of its trace, against those of the copy in memory;
  ## the raw file on a second plot beside it.
  let raw = fx.twoRecordsSegy()
  var copyDrawn, rawDrawn: array[2, seq[seq[float32]]] # by record
  block theCopy:
    var st = initAppState(watchEvery = initDuration(hours = 1))
    st.correlating(raw, 100, MaxPrepareBytes)
    doAssert st.settle(st.shownSession != nil and st.shownSession.derived and
      st.jobs.active.len == 0), "the correlated record was not shown"
    doAssert not st.shownSession.isCorrelatedView
    for g in 0 .. 1:
      st.goTo(MainPanel, g)
      copyDrawn[g] = st.drawn(MainPanel)
    st.goTo(MainPanel, 0)
    st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: st.shownSession.base)
    doAssert st.settle(st.compareA.filled and not st.compareA.waiting),
      "Compare did not copy the in-memory trace"
    doAssert st.compareA.samples == copyDrawn[0][0], "Compare's in-memory trace differs"
    st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
    doAssert st.settle(not st.shownSession.derived and st.jobs.active.len == 0)
    for g in 0 .. 1:
      st.goTo(MainPanel, g)
      rawDrawn[g] = st.drawn(MainPanel)
      doAssert rawDrawn[g][0].len == LongSamples and rawDrawn[g][0] != copyDrawn[g][0]
    doAssert copyDrawn[0] != copyDrawn[1], "the two records look the same"
    discard st.shutdown()

  var st = initAppState(watchEvery = initDuration(hours = 1))
  st.correlating(raw, 100, 1)
  doAssert st.settle(st.shownSession != nil and st.shownSession.isCorrelatedView and
    st.jobs.active.len == 0), "the view was not shown"
  template check(id: PanelId; want: seq[seq[float32]]; when0: string) =
    doAssert st.drawn(id) == want, when0 & ": the plot does not show the " &
      (if id == MainPanel: "correlated" else: "raw file's") & " samples"
  check(MainPanel, copyDrawn[0], "the view, first shown")
  st.goTo(MainPanel, 1)
  check(MainPanel, copyDrawn[1], "the view, after Next")
  st.goTo(MainPanel, 0)
  check(MainPanel, copyDrawn[0], "the view, after Previous")

  let beside = st.addPanel()
  st.apply Command(kind: ckShowFile, panel: beside, path: raw)
  doAssert st.settle(st.panel(beside).laidOut and st.jobs.active.len == 0)
  doAssert not st.sessions[st.shownFile(st.findPanel(beside))].derived
  check(beside, rawDrawn[0], "the raw file beside the view")

  block compared:
    let ofView = st.shownSession.base
    let ofRaw = st.sessions[st.shownFile(st.findPanel(beside))].base
    for viewSlot in [cwA, cwB]:
      let rawSlot = if viewSlot == cwA: cwB else: cwA
      st.apply Command(kind: ckSetCompare, compareSlot: viewSlot, compareTrace: ofView)
      st.apply Command(kind: ckSetCompare, compareSlot: rawSlot, compareTrace: ofRaw)
      doAssert st.settle(st.compareA.filled and st.compareB.filled and not st.compareWaiting)
      let (a, b) = (st.compareA.samples, st.compareB.samples)
      let (got, gotRaw) = if viewSlot == cwA: (a, b) else: (b, a)
      let name = if viewSlot == cwA: "A" else: "B"
      doAssert got == copyDrawn[0][0], "Compare's " & name & " holds " & $got.len &
        " samples of the view's trace, not the " & $copyDrawn[0][0].len & " correlated"
      doAssert gotRaw == rawDrawn[0][0], "Compare does not hold the raw trace"

  for what in Resume:
    st.pausedBy(what)
    doAssert st.shownSession.isCorrelatedView, "a " & $what & " took the view off the plot"
    check(MainPanel, copyDrawn[0], "the view, after a " & $what)
    check(beside, rawDrawn[0], "the raw file, after a " & $what)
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
    when not defined(windows):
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
  doAssert odd.failure.len == 0 and odd.samples.len > 80, odd.failure
  doAssert odd.samples.allIt(abs(it) < Inf), "Compare holds samples that are not numbers"
  when not defined(windows): # (it refuses to cut a file that is mapped)
    let cut = compareOf(fx.tracesSegy("cut.sgy", [samples]), cutTo = 3700)
    doAssert "the trace could not be read" in cut.failure,
      "a trace that cannot be read gave " & $cut.samples.len & " samples: " & cut.failure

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

proc main*() =
  withFixtures fx:
    fx.drawnFromItsCorrelation()
    fx.compareReadsAView()
    let raw = fx.oneTraceSegy()
    var inMemory: seq[float32] = @[]

    block fits:
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlating(raw, 100, MaxPrepareBytes)
      doAssert st.settle(st.shownSession != nil and st.shownSession.derived and
        st.jobs.active.len == 0), "the correlated record was not shown"
      doAssert not st.shownSession.isCorrelatedView,
        "the copy that fits was adopted as a view"
      doAssert st.said(OnDemand) == 0, "the on-demand sentence was said for a copy that fits"
      inMemory = listenOf(st.shownSession)
      discard st.shutdown()

    block tooLarge:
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
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      doAssert st.settle(not st.correlateOn and not st.sessions.anyIt(it.derived) and
        st.shownSession != nil and not st.shownSession.derived), "the raw record was not shown"
      doAssert st.settle(close(rawSession)), "a view still holds the raw file"
      discard st.shutdown()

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
