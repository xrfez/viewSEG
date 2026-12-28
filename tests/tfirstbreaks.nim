## The first-break overlay's data (`core/firstbreaks`, `core/firstbreakjobs`):
## the pick and the model's time of each trace of a synthetic shot with a known
## geometry and a known velocity, the offsets from the headers or from the
## file's coordinates (and no model without either), a planted mis-positioned
## trace that shows as a difference, killed traces left out, and the job on
## the state: made off the UI thread, kept per record and guide (two panels with two models
## each keep theirs), a newer key cancelling the older job and its late answer dropped, a
## stopped picking said, and what each panel shows made once rather than on every frame.
##
## Seen to fail: with the model's time taken from the pick, "the model is off by
## 10.0 ms"; with the killed traces not passed as not live, "killed trace picked";
## with the offsets taken from nowhere, "coordinates: source none"; with the state
## filling the entry of the newer key from the older job's answer, "stale answer
## kept: the newer key's entry was filled by the older job's"; with a trace of another
## interval left live, "a trace of another interval is live"; with the node record fitted
## whole, "vertical 3"; with the raw residual against 12 ms for the flag, "trace 0 flagged,
## difference 23.9"; with a header offset of 0 fitted, the zero-offset trace modelled; with
## `hasModel` counting the picks used, "not b.hasModel"; with the second record's rows not
## taken from the record's start, "trace 650: 572.0, pickInto nan"; with one result per record
## whatever the guide, "200 jobs in 200 frames" for two panels with two models; with a stopped
## picking for a given model leaving the fit's picks shown without a word, the stop's check;
## with the views not kept, "the views are made again on every frame"; with the neighbour rule
## leaving the traces off the model out, "trace 19 off its neighbours" on the drift;
## with the range ending at the first bin where few breaks are seen, "the range ends at 1102.5"
## on the 80 ms drift;
## with the pick choice left out of the key, "0 jobs in 200 frames" for the choice (the picks
## were not made again on the samples as recorded); with the readout's signal-to-noise words left
## out, the planted trace's "SNR" check.
## Omitting the joined positions' metre unit lost the survey as the model's source.
## The axis-only rule measured none of a joined record's nodes of three unnamed components.
## With the unnamed-node reason restricted to three rows, the last station with two components
## gave "its node is not three components, one on each axis".
## With the traces without an offset left out of the fit's mask, "used 8 The first pass left too
## few confident picks"; with the killed rows live for the fit, "row 7 is in the fit"; with 8
## picks enough for a line, "15 traces: used 9"; with the trim dropping no pick, "45 % noise:
## used 82"; with a bend wanting 17 picks beyond it, "16 picks beyond the bend: used 46"; with 10
## enough, "14 picks beyond the bend".
## With the fit pointing into the list the later passes add unreadable traces to: "1 of 200, as
## recorded, given true, on a view false: another result in run 1", and a heap-use-after-free in
## `fitBreakLine` under the address sanitizer, there and with the traces lost in the second pass.

## Using the picker without its earlier-onset output failed "missing earlier onset".
## Keeping the onset of a discarded edge pick failed "an onset survived a pick on the guided
## window's edge". Keeping absent onsets inflated the key's count. Keeping the first pass's
## onset after a later guide excluded it failed "onset inherited from the first pass".
## Explaining a missing onset gave an ordinary pick an earlier-onset reason.
## Omitting the readout reason or the key's count lost the corresponding onset explanation.
## Keeping the first pass's onsets after a cut left an onset in the failed result's summary.
## Seen to fail with the picker's origin used as the plot's: filtering out the first trace
## drew the bars 10 px late or early (50 ms). The picks table and strip time were off too.

import std/[algorithm, assertions, json, math, os, strutils]
import parseSEG
from parseSEG/model/traceindex import mindex
import processSEG/core/[types, workspace]
import processSEG/qc/firstbreak
import viewSEG/core/[breakmodel, correlateread, cutfile, displaypresets, firstbreakjobs,
  firstbreaks, geometry, join, orientation, pickstrip, snrwindows, threads, viewport]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/mapqc import breakKeyFor
from viewSEG/core/edits import FileEdits
from viewSEG/remote/agenttables import Page, PickColumns, PickContext, TableAsk, picksPart,
  picksTable
from viewSEG/remote/strips import stripShot
from viewSEG/remote/tools import Frontend, Picture, Shot
import viewSEG/view/breakbars
import utils/[breakfiles, fixtures, waiting]

var
  holdBreaks, breaksHeld: Gate

proc breaksHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the first-break job at its phase, so a newer key can replace it.
  discard id
  if phase != "picking and fitting the first breaks" or back: return
  breaksHeld.open()
  var n = 0
  while not holdBreaks.isOpen and n < 30000:
    sleep 1
    inc n

proc breaksOf(path: string; killed: openArray[int] = []): FirstBreaks =
  var f = openSeismic(path, keys = true)
  result = breaksOfRecord(addr f, path, 0 ..< f.len, killed)
  f.close()

func noiseAt(i: int): int =
  ## 0 to 99 for trace `i`, from a fixed generator: which picks are noise, and where.
  int((uint64(i) * 2862933555777941757'u64 + 12345) shr 40 and 0xffff) mod 100

func bentMs(x, crossover, second: float64): float64 =
  ## A break at 20 ms plus 0.4 ms a metre up to `crossover`, then `second` ms a metre.
  20 + 0.4 * min(x, crossover) + second * max(0.0, x - crossover)

proc bentShot(fx: Fixtures; traces, noisePercent: int): string =
  ## A shot over 3000 m that bends at 1500 m to 5000 m/s, with breaks in the wrong place on
  ## `noisePercent` of its traces.
  fx.customShot("bent" & $traces & "_" & $noisePercent & ".sgy", traces,
    proc (i: int; k: var TraceKeys): float64 =
    k.offset = 50 + 3000 * float64(i) / float64(traces)
    if noiseAt(i) < noisePercent: float64(noiseAt(i + 7000) * 17)
    else: bentMs(k.offset, 1500, 0.2))

proc checkFit(b: FirstBreaks; used: int; v1, v2, crossover: float64; what: string) =
  ## The fit's numbers; `v2` NaN for one part.
  let words = what & ": used " & $b.used & ", v1 " & $b.fit.v1 & ", v2 " & $b.fit.v2 &
    ", crossover " & $b.fit.crossover & " " & b.passNote
  doAssert b.hasFit and b.used == used and abs(b.fit.v1 - v1) < 0.01, words
  if v2.isNaN: doAssert b.fit.v2.isNaN and b.fit.crossover == Inf, words
  else: doAssert abs(b.fit.v2 - v2) < 0.01 and abs(b.fit.crossover - crossover) < 0.01, words

proc spoil(f: var SeismicFile; rows: openArray[int]) =
  ## Makes the traces `rows` undecodable: every read of them fails from now on.
  if rows.len > 0:
    f.mindex.codecs.add TraceCodec(kind: skSegy)
    for t in rows: f.mindex.entries[t].record = uint32(f.index.codecs.high)

proc mixedShot(fx: Fixtures; name: string; traces: int; oneInterval = false): string =
  ## A bent shot of `traces` traces, no two at one offset; trace 30 has another interval
  ## unless `oneInterval`.
  fx.customShot(name, traces, proc (i: int; k: var TraceKeys): float64 =
    k.offset = 50 + 3000 * float64(i) / float64(traces)
    if i == 30 and not oneInterval: k.intervalUs = 4000
    bentMs(k.offset, 1500, 0.2))

proc breaksWith(path: string; killed, spoiled: openArray[int]; guide: BreakModel;
    pick: PickBasis; onView: bool): FirstBreaks =
  ## The breaks of the whole file with the traces `spoiled` undecodable and trace 12's offset in
  ## another unit; `onView`: of the file correlated on demand.
  var f = openSeismic(path, keys = true)
  defer: f.close()
  var view = CorrelateView()
  if onView:
    let built = initCorrelateView(addr f, [1.0'f32, -1, 1, -1], Dt, [])
    doAssert built.refusal == "", built.refusal
    view = built.view
  f.spoil(spoiled)
  result = breaksOfRecord(addr f, path, 0 ..< f.len, killed, guide = guide, pick = pick,
    view = view, unitOff = [12])

proc main*() =

  block earlierOnsetWithoutOffsets:
    withFixtures fx:
      let b = breaksOf(fx.earlierShot())
      doAssert b.pickOf(0) == 480 and b.confidenceOf(0) == 0 and b.faintOf(0)
      doAssert b.picks[0].col == 240 and b.picks[0].snrDb > 20
      let words = b.readoutText(0)
      doAssert "cannot judge: earlier onset at 418.0 ms" in words, "missing earlier onset: " &
        words
      let summary = b.modelWords(suMetres)
      doAssert "Cannot judge picks with an earlier onset: 1" in summary,
        "missing or wrong earlier-onset count: " & summary
      doAssert abs(b.pickOf(1) - 418) <= 8 and b.confidenceOf(1) >= ConfidentPick
      doAssert "cannot judge" notin b.readoutText(1),
        "an ordinary pick got an earlier-onset reason"
      doAssert b.confidenceOf(2) < ConfidentPick and "cannot judge" notin b.readoutText(2),
        b.readoutText(2)

  block earlierOnsetsFollowTheGuidedPass:
    withFixtures fx:
      let path = fx.earlierShot(traces = BreakChunk + 4, offset = 400)
      var f = openSeismic(path, keys = true)
      defer: f.close()
      let rows = 0 ..< f.len
      let laterChunk = 3 * ((BreakChunk + 2) div 3)
      let wide = BreakModel(source: bmGiven, v1: 2000, interceptMs: 280)
      for workers in [1, 2]:
        let b = breaksOfRecord(addr f, path, rows, [3], guide = wide, pick = pbAsRecorded,
          workers = workers, gather = true)
        doAssert b.twoPass and b.receiverGather and b.pickOf(0) > 460
        for i in [0, laterChunk]:
          doAssert "earlier onset at 416.0 ms" in b.readoutText(i), "missing guided onset: " &
            b.readoutText(i)
        doAssert "earlier onset" notin b.readoutText(3), "a killed trace has an onset"
      let late = BreakModel(source: bmGiven, v1: 2000, interceptMs: 350)
      let b = breaksOfRecord(addr f, path, rows, [], guide = late, pick = pbAsRecorded)
      doAssert b.pickOf(0) > 460 and b.confidenceOf(0) >= ConfidentPick
      doAssert "earlier onset" notin b.readoutText(0), "onset inherited from the first pass"
      let edge = BreakModel(source: bmGiven, v1: 2000, interceptMs: 180)
      let dropped = breaksOfRecord(addr f, path, rows, [], guide = edge, pick = pbAsRecorded)
      doAssert dropped.pickOf(0).isNaN and "earlier onset" notin dropped.readoutText(0),
        "an onset survived a pick on the guided window's edge"
      when not defined(windows):
        let whole = readFile(path)
        let cutAfterFirstPass = proc (done, total: int): bool =
          if done == rows.len: writeFile(path, whole[0 ..< whole.len - 1000])
          true
        let cut = breaksOfRecord(addr f, path, rows, [], progress = cutAfterFirstPass,
          guide = wide, pick = pbAsRecorded)
        doAssert cut.state == bkFailed and cut.picked == 0, cut.why
        doAssert "earlier onset" notin cut.modelWords(suMetres), "a cut file kept the first onset"

  block modelAndPicksMatchTheGeometry:
    withFixtures fx:
      let b = breaksOf(fx.shotSegy("header.sgy", gHeaderOffset))
      doAssert b.state == bkDone and b.source == bsFile and b.hasModel,
        "source " & $b.source & " used " & $b.used
      doAssert b.modelNote == "" and b.statusWords == ""
      var worstModel, worstPick = 0.0
      for i in 0 ..< Traces:
        if i == PlantedTrace: continue
        let truth = arrivalMs(offsetOf(i))
        worstModel = max(worstModel, abs(b.modelOf(i) - truth))
        worstPick = max(worstPick, abs(b.pickOf(i) - truth))
        doAssert not b.mismatched(i), "trace " & $i & " differs by " & $b.differenceMs(i)
      doAssert worstModel <= 8, "the model is off by " & $worstModel & " ms"
      doAssert worstPick <= 12, "a pick is off by " & $worstPick & " ms"

  block plantedTraceShowsADifference:
    withFixtures fx:
      let b = breaksOf(fx.shotSegy("planted.sgy", gHeaderOffset))
      let d = b.differenceMs(PlantedTrace)
      doAssert abs(d - PlantedMs) <= 12, "planted difference " & $d
      doAssert b.mismatched(PlantedTrace)
      let truth = arrivalMs(offsetOf(PlantedTrace))
      doAssert abs(b.modelOf(PlantedTrace) - truth) <= 8, "the model followed the planted trace"
      let say = b.readoutText(PlantedTrace)
      doAssert "model" in say and "pick" in say and "+" in say, say
      # its signal-to-noise ratio and the record's median follow
      doAssert not b.snrOf(PlantedTrace).isNaN and
        ("SNR " & formatFloat(b.snrOf(PlantedTrace), ffDecimal, 1) & " dB") in say and
        b.snr.summaryWords in say and b.snr.measured > Traces div 2, say
      doAssert b.readoutText(Traces + 5) == "", "a trace outside the record has no words"

  block offsetsFromTheFilesOwnCoordinates:
    withFixtures fx:
      let b = breaksOf(fx.shotSegy("coords.sgy", gCoordinates))
      doAssert b.source == bsFile and b.hasModel, "coordinates: source " & $b.source
      let truth = arrivalMs(offsetOf(3))
      doAssert abs(b.modelOf(3) - truth) <= 8, "model " & $b.modelOf(3)

  block withoutOffsetsThePicksAloneAndWhy:
    withFixtures fx:
      let b = breaksOf(fx.shotSegy("none.sgy", gNothing))
      doAssert b.state == bkDone and b.source == bsNone and not b.hasModel
      doAssert b.picked >= Traces - 2, "picks " & $b.picked
      for i in 0 ..< Traces: doAssert b.modelOf(i).isNaN
      doAssert not b.pickOf(10).isNaN
      doAssert "survey" in b.modelNote and "coordinates" in b.modelNote, b.modelNote
      doAssert "pick" in b.readoutText(10) and "no model" in b.readoutText(10),
        b.readoutText(10)

  block killedTracesAreSkipped:
    withFixtures fx:
      let path = fx.shotSegy("killed.sgy", gHeaderOffset)
      let all = breaksOf(path)
      let some = breaksOf(path, [10, 11])
      for t in [10, 11]:
        doAssert some.pickOf(t).isNaN, "killed trace picked"
        doAssert some.modelOf(t).isNaN, "killed trace modelled"
      doAssert some.picked == all.picked - 2
      doAssert abs(some.modelOf(30) - all.modelOf(30)) <= 2, "the others' model moved"

  block cancelledByTheProgressHook:
    withFixtures fx:
      let path = fx.shotSegy("cancel.sgy", gHeaderOffset)
      var f = openSeismic(path, keys = true)
      var stopped = false
      try:
        discard breaksOfRecord(addr f, path, 0 ..< f.len, [],
          proc (done, total: int): bool = false)
      except JobCancelledError: stopped = true
      f.close()
      doAssert stopped, "a stop from the progress hook did not stop the work"

  block theJobKeepsOneResultPerRecordAndDropsStaleAnswers:
    withFixtures fx:
      let path = fx.shotSegy("job.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      doAssert st.firstBreaks.len == 0, "work was done with the overlay off"
      var d = st.panel(MainPanel).layers[0].display
      doAssert not d.firstBreaks
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      let first = st.breaksIndex(0)
      doAssert first >= 0 and st.firstBreaks[first].state == bkComputing,
        "the overlay did not ask for its job"
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.firstBreaks[0].job == NoJob and st.jobs.active.len == 0)
      doAssert st.firstBreaks[0].hasModel
      doAssert abs(st.firstBreaks[0].modelOf(st.sessions[0].base) - arrivalMs(offsetOf(0))) <= 8
      # a kill is a new key: the old result goes, a new one is made without the trace
      let base = st.sessions[0].base
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 5],
        on: true)
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.firstBreaks[0].key.killed == @[5] and st.jobs.active.len == 0)
      doAssert st.firstBreaks[0].pickOf(5).isNaN, "killed trace picked"
      # off: the result may stay (stepping back is instant), nothing new is asked
      d.firstBreaks = false
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.jobs.active.len == 0)
      st.shutdown()

  block aGivenModelIsShownAtOnceAndTheGuidedPickingFollowsInTheBackground:
    # applying a given model: the rule runs on the picks there at once and the old result stays
    # (it is not blanked, no new job is the record's key), the picks guided by the model follow
    # on a job; the record's check keeps its key (no guide), so it does not start again
    withFixtures fx:
      let path = fx.shotSegy("guide.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.jobs.active.len == 0)
      let keyBefore = st.breakKeyFor(0, 0)
      holdBreaks.close()
      breaksHeld.close()
      setJobHook(breaksHook)
      d.breakModel = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert waitUntil(breaksHeld.isOpen), "the guided picking was not asked for"
      # held: the old result is still there, done, and shown with the given model already, saying
      # its picks are the fit's; the given model's own result is being made beside it
      doAssert st.firstBreaks.len == 2 and st.firstBreaks[0].state == bkDone and
        st.firstBreaks[1].state == bkComputing and st.firstBreaks[1].job != NoJob,
        "the result was blanked, or no job is making new picks"
      let shown = st.shownBreaks(0)
      doAssert shown.state == bkDone and shown.isGiven and shown.rule.nFlagged > 0,
        "the given model was not applied to the picks there"
      doAssert shown.guided == gdMaking and "being made" in shown.guideNote and
        "picking again" in shown.keyNote, shown.guideNote
      doAssert st.breakKeyFor(0, 0) == keyBefore, "the record's check would start again"
      doAssert st.firstBreaks[1].key.guide.v1 == 2000
      holdBreaks.open()
      setJobHook(nil)
      doAssert st.settle(st.firstBreaks[^1].job == NoJob and st.jobs.active.len == 0)
      doAssert st.firstBreaks[^1].state == bkDone and st.firstBreaks[^1].twoPass
      doAssert st.breaksIndex(0) == st.firstBreaks.high and st.shownBreaks(0).guided == gdOwn
      st.shutdown()

  block aStoppedRePickSaysThePicksAreAnotherModels:
    # the picking for a given model is stopped: the picks shown are the fit's, and the overlay
    # says so (they were once shown as if the given model's, the key naming it)
    withFixtures fx:
      let path = fx.shotSegy("stopped.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.jobs.active.len == 0)
      holdBreaks.close()
      breaksHeld.close()
      setJobHook(breaksHook)
      d.breakModel = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert waitUntil(breaksHeld.isOpen), "the guided picking was not asked for"
      var job = NoJob
      for b in st.firstBreaks:
        if b.key.guide.given: job = b.job
      doAssert job != NoJob
      discard st.jobs.cancel(job)
      holdBreaks.open()
      setJobHook(nil)
      doAssert st.settle(st.jobs.active.len == 0 and st.shownBreaks(0).guided == gdFailed),
        "the stop was not said"
      let shown = st.shownBreaks(0)
      doAssert shown.state == bkDone and shown.isGiven, "the fit's picks are no longer shown"
      doAssert "could not be made (stopped)" in shown.guideNote and
        "the record's fit" in shown.guideNote, shown.guideNote
      doAssert "could not be made" in shown.modelWords(suMetres) and
        "stopped" in shown.keyNote, shown.keyNote
      # it is not asked for again on its own: the next frames start no job
      for frame in 0 ..< 20:
        discard st.drainInbox()
        doAssert st.jobs.active.len == 0, "a stopped picking was started again"
      st.shutdown()

  block twoPanelsOnOneRecordWithTwoModelsEachKeepTheirs:
    # one panel fitted, the other with a given model, on the same record: each has its own
    # result, the jobs settle, and nothing is cancelled and submitted again frame after frame
    # (it once was: each panel's key took the one result over in turn)
    withFixtures fx:
      let path = fx.shotSegy("two.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      let other = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: other, path: path)
      doAssert st.settle(st.panel(other).laidOut and st.jobs.active.len == 0)
      for (id, given) in [(MainPanel, false), (other, true)]:
        var d = st.panel(id).layers[0].display
        d.firstBreaks = true
        if given: d.breakModel = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
        st.apply Command(kind: ckDisplay, panel: id, display: d)
      var jobs: seq[JobId]
      for frame in 0 ..< 200:
        discard st.drainInbox()
        for b in st.firstBreaks:
          if b.job != NoJob and b.job notin jobs: jobs.add b.job
        sleep 2
      doAssert jobs.len <= 3, $jobs.len & " jobs in 200 frames"
      doAssert st.settle(st.jobs.active.len == 0), "the jobs do not settle"
      let (a, b) = (st.shownBreaks(st.findPanel(MainPanel)), st.shownBreaks(st.findPanel(other)))
      doAssert a.state == bkDone and b.state == bkDone and a.guided == gdOwn and
        b.guided == gdOwn, $a.guided & ", " & $b.guided
      doAssert not a.isGiven and b.isGiven and b.key.guide.v1 == 2000 and
        not a.key.guide.given, "each panel shows its own"
      # the view each shows is made once, not on every frame
      doAssert st.shownBreaksKept(st.findPanel(MainPanel)) and
        st.shownBreaksKept(st.findPanel(other)), "the views are made again on every frame"
      st.shutdown()

  block changingWhatThePickingReadsPicksOnceAndSettles:
    # the choice is part of the result's key: a new one is made, the old one given up, and no
    # frame afterwards asks again; the weak picks' switch is only a drawing choice, so it asks
    # for nothing; the record's check (which uses the guided picks) follows the choice only
    # while the overlay is on
    withFixtures fx:
      let path = fx.shotSegy("basis.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      var d = st.panel(MainPanel).layers[0].display
      doAssert d.breakPickOn == pbSmoothed and not d.breakShowWeak
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.jobs.active.len == 0)
      doAssert st.firstBreaks[0].pickedOn == pbSmoothed and st.firstBreaks[0].highCutHz == 60
      doAssert st.breakKeyFor(0, 0).pick == pbSmoothed
      d.breakShowWeak = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      for frame in 0 ..< 20:
        discard st.drainInbox()
        doAssert st.jobs.active.len == 0 and st.firstBreaks.len == 1 and
          st.firstBreaks[0].state == bkDone, "the weak picks' switch asked for new picking"
      d.breakPickOn = pbAsRecorded
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      var jobs: seq[JobId]
      for frame in 0 ..< 200:
        discard st.drainInbox()
        for b in st.firstBreaks:
          if b.job != NoJob and b.job notin jobs: jobs.add b.job
        sleep 2
      doAssert jobs.len == 1, $jobs.len & " jobs in 200 frames"
      # (the smoothed result stays, to step back to: results of other picks coexist)
      let shown = st.breaksIndex(0)
      doAssert st.firstBreaks.len == 2 and shown >= 0 and st.firstBreaks[shown].state == bkDone and
        st.firstBreaks[shown].key.pick == pbAsRecorded and
        st.firstBreaks[shown].pickedOn == pbAsRecorded and st.firstBreaks[shown].highCutHz == 0 and
        st.jobs.active.len == 0, "the picks were not made again on the samples as recorded"
      doAssert st.shownBreaks(0).key.pick == pbAsRecorded
      doAssert st.breakKeyFor(0, 0).pick == pbAsRecorded, "the record's check follows the choice"
      d.firstBreaks = false
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.breakKeyFor(0, 0).pick == pbSmoothed, "the check follows a hidden overlay"
      st.shutdown()

  block twoPanelsOnOneRecordWithTwoPickChoicesEachKeepTheirs:
    # one panel picking on the smoothed copy, the other on the samples as recorded: each has its
    # own result, and neither cancels the other's job frame after frame (the choice was once part
    # of what a result is "of", so each panel's key made the other's result out of date).
    # Seen to fail: with a result of another choice taken for out of date, "400 jobs in 200
    # frames"; with the components switched off taken for it, the key check.
    withFixtures fx:
      let path = fx.shotSegy("twopick.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      let other = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: other, path: path)
      doAssert st.settle(st.panel(other).laidOut and st.jobs.active.len == 0)
      for (id, basis) in [(MainPanel, pbSmoothed), (other, pbAsRecorded)]:
        var d = st.panel(id).layers[0].display
        d.firstBreaks = true
        d.breakPickOn = basis
        st.apply Command(kind: ckDisplay, panel: id, display: d)
      var jobs: seq[JobId]
      for frame in 0 ..< 200:
        discard st.drainInbox()
        for b in st.firstBreaks:
          if b.job != NoJob and b.job notin jobs: jobs.add b.job
        sleep 2
      doAssert jobs.len <= 3, $jobs.len & " jobs in 200 frames"
      doAssert st.jobs.active.len == 0
      let (a, b) = (st.shownBreaks(st.findPanel(MainPanel)), st.shownBreaks(st.findPanel(other)))
      doAssert a.state == bkDone and b.state == bkDone and a.key.pick == pbSmoothed and
        b.key.pick == pbAsRecorded and a.pickedOn == pbSmoothed and b.pickedOn == pbAsRecorded,
        $a.state & "/" & $a.key.pick & " " & $b.state & "/" & $b.key.pick
      st.shutdown()

  block resultsOfOtherChoicesAreNotOutOfDate:
    # a result is out of date for a wanted key only when the file's keys or the killed traces
    # differ; the guide, the components switched off and the picking choice make results of
    # their own (two node panels with different component filters share a record)
    let base: BreakKey = (SessionId(1), 0, 5, @[2], newSeq[uint8](), BreakModel(), pbSmoothed)
    var other = base
    other.pick = pbAsRecorded
    doAssert not base.supersededBy(other), "another picking choice"
    other = base
    other.off = @[uint8(1)]
    doAssert not base.supersededBy(other), "another component filter"
    other = base
    other.guide = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
    doAssert not base.supersededBy(other), "another guide"
    other = base
    other.keys = 6
    doAssert base.supersededBy(other), "another keys revision"
    other = base
    other.killed = @[2, 3]
    doAssert base.supersededBy(other), "another killed set"
    other = base
    other.gather = 1
    doAssert not base.supersededBy(other), "another record"

  block aNewKeyCancelsTheRunningJobAndItsLateAnswerIsDropped:
    withFixtures fx:
      let path = fx.shotSegy("late.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      holdBreaks.close()
      breaksHeld.close()
      setJobHook(breaksHook)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert waitUntil(breaksHeld.isOpen), "the first breaks were not found on a job"
      doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkComputing
      let old = st.firstBreaks[0].job
      # a kill changes the key while the job is held: it is given up and a new one asked for
      let base = st.sessions[0].base
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 7],
        on: true)
      doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].job != old and
        st.firstBreaks[0].key.killed == @[7], "the older job was not replaced"
      # the older job's answer, late (as one that did not stop in time would post it):
      # the entry of the newer key, still being made, is not filled by it
      var stale = FirstBreaks(state: bkDone, first: 0, dtMs: Dt, pickMs: newSeq[float64](Traces),
        modelMs: newSeq[float64](Traces), confidence: newSeq[float64](Traces))
      for i in 0 ..< Traces: stale.pickMs[i] = 1.0
      st.mailbox.post Msg(job: old, kind: mkFirstBreaks, breaks: stale)
      discard st.drainInbox()
      doAssert st.firstBreaks[0].state == bkComputing and st.firstBreaks[0].pickMs.len == 0,
        "stale answer kept: the newer key's entry was filled by the older job's"
      holdBreaks.open()
      setJobHook(nil)
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.jobs.active.len == 0)
      doAssert st.firstBreaks[0].key.killed == @[7] and st.firstBreaks[0].pickOf(7).isNaN,
        "stale answer kept: trace 7 has a pick"
      st.shutdown()

  block aTraceOfAnotherIntervalIsNotLive:
    # the plot's axis is the first seismic trace's interval: a trace of another one is
    # drawn at it, so it is not picked (the writer refuses a trace without an interval,
    # so the record without any, `bkFailed`, is not a file to make)
    withFixtures fx:
      let path = fx.customShot("interval.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        if i == 5: k.intervalUs = 4000
        arrivalMs(k.offset))
      let b = breaksOf(path)
      doAssert b.state == bkDone and abs(b.dtMs - Dt) < 1e-9, "dt " & $b.dtMs
      doAssert b.pickOf(5).isNaN and b.modelOf(5).isNaN, "a trace of another interval is live"
      doAssert abs(b.pickOf(20) - arrivalMs(offsetOf(20))) <= 12, "pick " & $b.pickOf(20)

  block twoRecordsADelayAndKilledTracesPickOnTheirOwnAxes:
    # the second record starts at trace 600 of the file, past a read chunk, and its data
    # start at 100 ms: every killed trace has no pick, and every other trace whose break
    # lies in the data is picked on that record's time axis (the picks are the second,
    # guided pass's). A break before the data is not picked: the guided window does not
    # reach into the record to take noise there.
    withFixtures fx:
      let path = fx.customShot("two.sgy", 1200, proc (i: int; k: var TraceKeys): float64 =
        k.record = float64(1 + i div 600)
        if i >= 600: k.t0Ms = 100
        arrivalMs(k.offset))
      let killed = [650, 1111, 1112]
      var f = openSeismic(path, keys = true)
      let rec = 600 .. 1199
      let b = breaksOfRecord(addr f, path, rec, killed)
      var none: seq[int]
      var checked, near = 0
      for t in rec:
        let got = b.pickOf(t)
        if got.isNaN: none.add t
        elif arrivalMs(offsetOf(t mod Traces)) >= 100 + 30:
          inc checked
          if abs(got - arrivalMs(offsetOf(t mod Traces))) <= 12: inc near
      for t in killed: doAssert b.pickOf(t).isNaN, "killed trace " & $t & " has a pick"
      for t in none:
        doAssert arrivalMs(offsetOf(t mod Traces)) < 100 or t in killed, "no pick at " & $t
      doAssert b.twoPass and checked > 400 and near * 100 >= checked * 95,
        $near & " of " & $checked & " picks within 12 ms of the arrival"
      doAssert abs(b.pickOf(700) - arrivalMs(offsetOf(700 mod Traces))) <= 12,
        "delayed record: " & $b.pickOf(700)
      doAssert b.plotShift(700, b.originMs) == 0.0
      f.close()

  block aTraceThatStartsLaterIsDrawnWhereItsSamplesAre:
    withFixtures fx:
      let path = fx.customShot("t0.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        if i == 5: k.t0Ms = 50
        arrivalMs(k.offset))
      let b = breaksOf(path)
      doAssert b.plotShift(5, b.originMs) == -50.0 and b.plotShift(6, b.originMs) == 0.0,
        $b.plotShift(5, b.originMs)
      # its time is on its own axis (its break is at the true time), the plot's is 50 ms earlier
      doAssert abs(b.pickOf(5) - arrivalMs(offsetOf(5))) <= 12 and
        abs(b.modelOf(5) - arrivalMs(offsetOf(5))) <= 8

  block filteringTheFirstTraceKeepsBarsAtTheirSamples:
    withFixtures fx:
      const firstComponent = 12
      var misses: seq[string]
      for delay in [100.0, 0.0, 50.0]:
        let firstStart = delay
        proc shotKeys(i: int; k: var TraceKeys): float64 =
          k.t0Ms = (if i == 0: firstStart elif i == 20: 60.0 else: 50.0)
          k.traceCode = if i == 0: firstComponent else: 13
          result = arrivalMs(k.offset)
        let path = fx.customShot("first-start-" & $int(firstStart) & ".sgy", Traces, shotKeys)
        var st = initAppState()
        defer: st.shutdown()
        var settings = st.settings
        settings.hideKilled = true
        st.apply Command(kind: ckSettings, settings: settings)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.panel(MainPanel).laidOut and st.jobs.active.len == 0)
        let plot = Rect(size: vec2(600, 400))
        var shownView = st.panel(MainPanel).view
        shownView.columns = int(plot.size.x)
        shownView.rows = int(plot.size.y)
        st.apply Command(kind: ckView, panel: MainPanel, view: shownView)
        var display = st.panel(MainPanel).layers[0].display
        display.firstBreaks = true
        display.breakShowWeak = true
        display.breakModel = BreakModel(source: bmGiven, v1: 2500, interceptMs: 20)
        holdBreaks.close()
        breaksHeld.close()
        setJobHook(breaksHook)
        defer:
          holdBreaks.open()
          setJobHook(nil)
        st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
        doAssert waitUntil(breaksHeld.isOpen), "the first-break job did not start"
        let base = st.sessions[0].base
        let all = st.panel(MainPanel).layers[0].filter
        var filtered = all
        filtered.components = {uint8(firstComponent)}
        for mode in ["component off", "all", "killed and hidden"]:
          if mode == "component off":
            st.apply Command(kind: ckFilter, panel: MainPanel, filter: filtered)
            holdBreaks.open()
            setJobHook(nil)
            st.apply Command(kind: ckSort, panel: MainPanel,
              order: @[SortKey(field: hfChannel, descending: true)])
          elif mode == "all":
            st.apply Command(kind: ckFilter, panel: MainPanel, filter: all)
          else:
            st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
              edited: @[base])
          let hidden = mode != "all"
          let start = if hidden: 50.0 else: firstStart
          let count = Traces - ord(hidden)
          let label = "first trace at " & $firstStart & " ms, " & mode
          doAssert st.settle(st.panel(MainPanel).shown.len == count and
            st.panel(MainPanel).layout.t0Ms == start and st.jobs.active.len == 0 and
            not st.sorting(0)), label & ", layout start " & $st.panel(MainPanel).layout.t0Ms &
              ", traces shown " & $st.panel(MainPanel).shown.len & ", sorting " & $st.sorting(0)
          let p = st.panel(MainPanel)
          let b = st.shownBreaks(0)
          doAssert b.state == bkDone and (0 notin p.shown) == hidden
          if hidden:
            doAssert p.shown[0] == Traces - 1
          let view = Viewport(traces: Span(lo: -0.5, hi: float64(count) - 0.5),
            timeMs: Span(lo: 0, hi: 2000))
          let g = breakGeometry(b, p.shown, p.layout, view, TimeDown, plot)
          var seen: set[MarkKind]
          for mark in g.marks:
            if mark.trace == 20 and mark.kind in {bmModel, bmPick}:
              seen.incl mark.kind
              let fileMs = if mark.kind == bmModel: b.modelOf(20) else: b.pickOf(20)
              let want = (start + fileMs - 60.0) / 5
              if abs(mark.a.y - want) > 0.01:
                misses.add(label & " " & $mark.kind & " at " & $mark.a.y &
                  " px, sample at " & $want & " px")
          doAssert seen == {bmModel, bmPick}, label & " has " & $seen & ": " & b.readoutText(20)
          let picks = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: Traces)))
          doAssert picks["available"].getBool, $picks
          let row = picks["rows"][20]
          doAssert row[PickColumns.find("pickMs")].getFloat == b.pickOf(20)
          doAssert row[PickColumns.find("modelMs")].getFloat == b.modelOf(20)
          let expectPick = b.pickOf(20) + start - 60.0
          let expectModel = b.modelOf(20) + start - 60.0
          if abs(row[PickColumns.find("drawnPickMs")].getFloat - expectPick) > 0.01 or
              abs(row[PickColumns.find("drawnModelMs")].getFloat - expectModel) > 0.01:
            misses.add(label & " picks table disagrees with the plot time")
          var request: StripAsk
          let frontend = Frontend(shootStrip: proc (panel: PanelId; ask: StripAsk;
              breaks: FirstBreaks; region: var PixelRect): Shot =
            request = ask
            region = PixelRect(w: 1, h: 1)
            result = Shot(pixels: @[Rgba()], width: 1, height: 1))
          var picture: Picture
          let strip = %*{"strip": {"windowMs": 10, "traces": [base + 20, base + 20]}}
          let refusal = st.stripShot(frontend, $strip, picture)
          doAssert refusal.len == 0, refusal
          if abs(request.loMs - (expectPick - 10)) > 0.01 or
              abs(request.hiMs - (expectPick + 10)) > 0.01:
            misses.add(label & " strip is not centred on the pick's plot time")
      doAssert misses.len == 0, misses.join("\n")

  block aSmoothDriftIsNotOffItsNeighbours:
    # the residual from the model drifts past 12 ms along the spread, an 80 ms bump over 28
    # traces (the record's limit flags it), the residual against the neighbours' does not: no
    # trace is off its neighbours. The top of the bump is outside this record's 20 ms window, so
    # traces 15 to 33 are far off, and the range runs across them to the breaks beyond. (Before
    # the rule had two parts, the fit's `suspect` alone was the test and nothing was flagged;
    # with the traces off the model left out of the neighbours, the whole bump was off them;
    # with the range ending at the bump, trace 14 had only its flat side and was off it.)
    withFixtures fx:
      let path = fx.customShot("drift.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        let u = (float64(i) - 24) / 14
        arrivalMs(k.offset) + (if abs(u) < 1: 80 * (0.5 + 0.5 * cos(PI * u)) else: 0.0))
      let b = breaksOf(path)
      doAssert b.geometry.guideWindowMs == 20, "window " & $b.geometry.guideWindowMs
      doAssert b.geometry.rangeMax >= offsetOf(44), "the range ends at " & $b.geometry.rangeMax
      var worst = 0.0
      for t in 0 ..< Traces:
        doAssert not b.rule.offNeighbours[t], "trace " & $t & " off its neighbours, difference " &
          $b.differenceMs(t)
        if not b.differenceMs(t).isNaN: worst = max(worst, abs(b.differenceMs(t)))
      for t in 15 .. 33:
        doAssert b.rule.farOff[t], "trace " & $t & " not far off"
      doAssert worst > 12, "the drift is only " & $worst & " ms: the test is not one"
      doAssert b.rule.nOffModel < Traces div 2, $b.rule.nOffModel & " off the model"

  block offsetZeroIsUnset:
    withFixtures fx:
      let path = fx.customShot("zero.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        if i < 4: k.offset = 0
        arrivalMs(offsetOf(i)))
      let b = breaksOf(path)
      for t in 0 ..< 4:
        doAssert b.modelOf(t).isNaN and not b.mismatched(t), "trace " & $t & " modelled at 0"
        doAssert not b.pickOf(t).isNaN
      doAssert b.modelled == Traces - 4, "modelled " & $b.modelled
      doAssert abs(b.modelOf(10) - arrivalMs(offsetOf(10))) <= 8

  block noModelWhenAllPicksShareAnOffset:
    withFixtures fx:
      let path = fx.customShot("same.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        k.offset = 1000
        arrivalMs(1000))
      let b = breaksOf(path)
      doAssert b.used >= 3 and b.modelled == 0, "used " & $b.used & " modelled " & $b.modelled
      doAssert not b.hasModel and b.modelNote.len > 0 and b.statusWords.len > 0

  block tooFewPicksForALine:
    withFixtures fx:
      for (traces, used) in [(1, 1), (2, 2), (15, 8), (16, 9)]:
        let b = breaksOf(fx.bentShot(traces, 0))
        doAssert not b.hasFit and b.used == used and b.modelled == 0 and
          ("(" & $used & ", at least 10 are needed)") in b.passNote,
          $traces & " traces: used " & $b.used & " " & b.passNote
      let path = fx.bentShot(2, 0)
      var f = openSeismic(path, keys = true)
      let none = breaksOfRecord(addr f, path, 0 ..< 0, [])
      f.close()
      doAssert none.state == bkDone and not none.hasFit and none.pickMs.len == 0
      let quiet = breaksOf(fx.customShot("quiet.sgy", 60,
        proc (i: int; k: var TraceKeys): float64 = NaN))
      doAssert not quiet.hasFit and quiet.used == 0 and "(0, at least 10" in quiet.passNote,
        "no confident pick: used " & $quiet.used & " " & quiet.passNote

  block noisePicksDoNotSetTheLine:
    withFixtures fx:
      breaksOf(fx.bentShot(200, 0)).checkFit(200, 2500.11, 5000.87, 1505.03, "no noise")
      breaksOf(fx.bentShot(200, 20)).checkFit(156, 2500.11, 5000.87, 1505.02, "20 % noise")
      breaksOf(fx.bentShot(200, 45)).checkFit(102, 2499.93, 4982.56, 1499.74, "45 % noise")

  block aBendNeedsPicksBeyondIt:
    withFixtures fx:
      proc shot(beyond: int): FirstBreaks =
        breaksOf(fx.customShot("beyond" & $beyond & ".sgy", 60,
          proc (i: int; k: var TraceKeys): float64 =
          k.offset = 50 + 40 * float64(i)
          bentMs(k.offset, 50 + 40 * (59.5 - float64(beyond)), 0.15)))
      shot(14).checkFit(47, 2500.38, NaN, Inf, "14 picks beyond the bend")
      shot(16).checkFit(60, 2500.14, 6671.86, 1794.03, "16 picks beyond the bend")

  block rowsWithoutAPickOrAnOffsetInTheFit:
    # dead, auxiliary and killed rows, offsets of both signs and some unset
    withFixtures fx:
      let path = fx.customShot("rows.sgy", 200, proc (i: int; k: var TraceKeys): float64 =
        k.offset = (if i mod 2 == 0: -1.0 else: 1.0) * (50 + 15 * float64(i))
        result = bentMs(abs(k.offset), 1500, 0.2)
        if i mod 11 == 3: k.status = tsDead
        if i mod 13 == 4: (k.traceCode, k.status) = (6'i16, tsAuxiliary)
        if i mod 17 == 5: k.offset = 0
        (k.srcLine, k.srcPoint) = (1.0, float64(i)))
      var f = openSeismic(path, keys = true)
      for gather in [false, true]:
        let b = breaksOfRecord(addr f, path, 0 ..< f.len, [5, 6, 7, 99], gather = gather)
        b.checkFit(154, 2500.20, 5000.72, 1505.02, if gather: "a receiver gather" else: "a record")
        for t in [3, 4, 7, 14, 17, 99]:
          doAssert b.pickOf(t).isNaN and b.modelOf(t).isNaN, "row " & $t & " is in the fit"
      f.close()

  block unreadableTracesAreLeftOutAsKilledOnes:
    # every pass meets the unreadable traces again: the picks, the line and the words are those
    # of the record with the same traces killed, whichever passes are made
    markWorkerThread() # the reads of a view are a worker's
    withFixtures fx:
      const Guide = BreakModel(source: bmGiven, v1: 2500, interceptMs: 20)
      for (traces, count) in [(200, 0), (200, 1), (200, 40), (BreakChunk + 188, 300)]:
        var bad: seq[int] = @[]
        for i in 0 ..< count: bad.add 40 + i * (traces - 40) div count
        # a view of one of the records is enough; a file of two intervals is not correlated
        for onView in false .. (count == 40):
          let path = fx.mixedShot("unreadable" & $traces & "_" & $count & "_" & $onView & ".sgy",
            traces, oneInterval = onView)
          for (guide, pick) in [(BreakModel(), pbSmoothed), (Guide, pbSmoothed),
              (Guide, pbAsRecorded)]:
            let what = $count & " of " & $traces & ", " & $pick & ", given " & $guide.given &
              ", on a view " & $onView
            var asKilled = breaksWith(path, sorted(@[5, 6, 31] & bad), [], guide, pick, onView)
            doAssert asKilled.twoPass and asKilled.hasFit, what & ": " & asKilled.passNote
            for t in bad: # the reason alone tells the two apart
              (asKilled.skipped[t], asKilled.snrWhy[t]) = (srUnreadable, snUnreadable)
            for run in 1 .. 2:
              let b = breaksWith(path, [5, 6, 31], bad, guide, pick, onView)
              doAssert $b.fit == $asKilled.fit, what & ": another line in run " & $run
              doAssert b.statusWords == asKilled.statusWords, what & ": " & b.statusWords
              doAssert $b == $asKilled, what & ": another result in run " & $run

  block tracesUnreadableOnlyInTheSecondPass:
    # they have no guided pick, so the first pass's stands, and they keep the model's time:
    # only the first pass settles the rows the fit leaves out
    withFixtures fx:
      let path = fx.mixedShot("late.sgy", 200)
      var f = openSeismic(path, keys = true)
      defer: f.close()
      let file = addr f
      var late: seq[int] = @[]
      for i in 0 ..< 40: late.add 40 + 3 * i # within the offsets a break is expected at
      proc spoilLate(done, total: int): bool =
        if done == file[].len: file[].spoil(late) # the first pass has ended
        true
      let b = breaksOfRecord(file, path, 0 ..< f.len, [5], spoilLate)
      doAssert b.twoPass and b.pickOf(5).isNaN and b.modelOf(5).isNaN, b.passNote
      for t in late:
        let words = "trace " & $t & ": guided " & $b.pickMs[t] & ", pick " & $b.pickOf(t) &
          ", model " & $b.modelOf(t) & ", " & $b.skipped[t] & ", " & $b.snrWhy[t]
        doAssert b.pickMs[t].isNaN and b.pickOf(t) == b.geometry.firstMs[t], words
        doAssert abs(b.pickOf(t) - bentMs(b.offsetAbs[t], 1500, 0.2)) <= 12, words
        doAssert not b.modelOf(t).isNaN and b.skipped[t] == srNone and
          b.snrWhy[t] == snUnreadable, words

  block picksWithoutAnOffsetCountInTheWords:
    # 8 traces have an offset, 12 a pick and none: 20 confident picks, and no line
    withFixtures fx:
      let b = breaksOf(fx.customShot("few.sgy", 20, proc (i: int; k: var TraceKeys): float64 =
        result = arrivalMs(k.offset)
        if i >= 8: k.offset = 0))
      doAssert not b.hasFit and b.used == 20 and "they share one offset" in b.passNote,
        "used " & $b.used & " " & b.passNote

  block unnamedNodeComponents:
    withFixtures fx:
      let path = fx.customShot("ordinals.sgy", Traces - 1, proc (i: int;
          k: var TraceKeys): float64 =
        k.traceCode = 1
        k.offset = NaN
        result = arrivalMs(offsetOf(i - i mod 3)))
      var f = openSeismic(path, keys = true)
      defer: f.close()
      var survey = initSurveyGeometry()
      survey.multiComponent = true
      survey.addSource(1, 1, 0, 1000, 500)
      for i in 0 ..< Traces div 3:
        survey.addReceiver(1, float64(i + 1), 0, 1000 + offsetOf(3 * i), 500)
      survey.addSps(SpsFile(relations: @[SpsRelation(fieldRecord: 1, srcLine: 1, srcPoint: 1,
        fromChannel: 1, toChannel: Traces - 2, channelIncrement: 3, rcvLine: 1,
        fromReceiver: 1, toReceiver: Traces div 3)]))
      doAssert f.applySurvey(survey) == f.len, "survey did not join all the traces"
      for i, k in f.index.keys:
        doAssert k.traceCode == 1 and k.sensorType == 0 and k.component == uint8(1 + i mod 3)
      let b = breaksOfRecord(addr f, path, 0 ..< f.len, [], positionUnit = suMetres)
      doAssert b.hasModel and b.source == bsSurvey
      doAssert b.snr.measured == Traces - 3, "joined unnamed nodes measured " & $b.snr.measured
      for i in countup(0, Traces - 4, 3):
        let db = b.snrOf(i)
        doAssert not db.isNaN and db == b.snrOf(i + 1) and db == b.snrOf(i + 2),
          "joined station " & $(i div 3) & " lacks one shared SNR"
      doAssert b.snrOf(9) != b.snrOf(12), "two stations share an SNR"
      const Reason = "its node's components name no axis"
      for i in f.len - 2 ..< f.len:
        doAssert b.snrOf(i).isNaN and $b.snrWhyOf(i) == Reason, $b.snrWhyOf(i)
        doAssert ("SNR not measured: " & Reason) in b.readoutText(i)
      let table = picksTable(b, f.index.keys, FileEdits(), PickContext(dtMs: b.dtMs),
        "all", Page(offset: f.len - 3, limit: 3))
      doAssert Reason in table["nulls"]["snrDb"].getStr
      let snrCol = PickColumns.find("snrDb")
      let rows = table["rows"]
      doAssert rows.len == 3 and rows[0][snrCol].getFloat == b.snrOf(f.len - 3)
      for i in 1..2:
        doAssert rows[i][snrCol].kind == JNull and
          ("no SNR: " & Reason) in rows[i][PickColumns.find("why")].getStr

  block nodesAreFittedFromOneSensor:
    # unrotated node components are never fitted together: the horizontals here arrive late
    withFixtures fx:
      let vertical = fx.customShot("nodes.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        k.traceCode = int16(12 + i mod 3) # vertical, crossline, inline
        if i mod 3 == 0: arrivalMs(k.offset) else: 20 + 0.8 * k.offset)
      var b = breaksOf(vertical)
      doAssert b.fittedFrom == "the vertical traces", "fitted from " & b.fittedFrom
      for t in [0, 3, 30]:
        doAssert abs(b.modelOf(t) - arrivalMs(offsetOf(t))) <= 8, "vertical " & $t
      doAssert abs(b.modelOf(4) - arrivalMs(offsetOf(4))) <= 8, "the model is a function " &
        "of offset: a horizontal trace is given the vertical's"
      doAssert abs(b.pickOf(4) - (20 + 0.8 * offsetOf(4))) <= 12, "its own pick is shown"
      # the panel's filter: the verticals switched off, the next kind in order is fitted
      var f = openSeismic(vertical, keys = true)
      b = breaksOfRecord(addr f, vertical, 0 ..< f.len, [], nil, [12'u8])
      f.close()
      doAssert b.fittedFrom == "the inline traces" or b.fittedFrom == "the crossline traces",
        b.fittedFrom
      # a hydrophone, when there is one
      let hydro = fx.customShot("hydro.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        k.traceCode = int16(11 + i mod 3)
        if i mod 3 == 0: arrivalMs(k.offset) else: 20 + 0.8 * k.offset)
      b = breaksOf(hydro)
      doAssert b.fittedFrom == "the hydrophone traces", b.fittedFrom
      doAssert abs(b.modelOf(5) - arrivalMs(offsetOf(5))) <= 8, "model " & $b.modelOf(5)
      doAssert "hydrophone" in b.statusWords, b.statusWords

  block theOverlayIsPerPanelAndOneResultServesBoth:
    withFixtures fx:
      let path = fx.shotSegy("panels.sgy", gHeaderOffset)
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      let second = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      doAssert st.settle(st.panel(second).laidOut and st.jobs.active.len == 0)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.breaksOn(MainPanel) and not st.breaksOn(second), "the overlay is not per panel"
      doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.jobs.active.len == 0)
      doAssert st.breaksIndex(st.findPanel(second)) == 0,
        "the same record's result is not found for the other panel"
      let asked = st.firstBreaks[0].revision
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: second, display: d)
      doAssert st.breaksOn(second)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].revision == asked,
        "a second panel on the same record made its own job"
      # a display preset does not carry the overlay
      doAssert not asPreset(st.panel(MainPanel).layers[0].display).firstBreaks
      st.shutdown()

  block cutShortStopsThePicks:
    ## A file truncated mid-trace after it was opened. The first read returns
    ## a zero tail and no error unless the picker asks `cutShort`.
    ## Seen to fail: with that ask taken out, the result was `bkDone` and a
    ## pick was finite. Windows will not shrink a mapped file.
    when not defined(windows):
      withFixtures fx:
        let path = fx.shotSegy("cut-open.sgy", gHeaderOffset)
        var f = openSeismic(path, keys = true)
        let last = f.len - 1
        let earlier = f.traceEntry(last - 1)
        let tail = f.traceEntry(last)
        let earlierData = earlier.offset + int64(earlier.headerBytes)
        let span = tail.offset - earlierData
        doAssert span mod int64(earlier.numSamples) == 0
        let sampleBytes = span div int64(earlier.numSamples)
        let data = tail.offset + int64(tail.headerBytes)
        let cutAt = data + (int64(tail.numSamples) div 2) * sampleBytes
        writeFile(path, readFile(path)[0 ..< int(cutAt)])
        let b = breaksOfRecord(addr f, path, 0 ..< f.len, [])
        doAssert b.state == bkFailed, "a cut file was picked: " & $b.state & " " & b.why
        doAssert cutWords(false) in b.why, b.why
        doAssert path.extractFilename in b.why, b.why
        doAssert b.picked == 0, "picks kept: " & $b.picked
        for i in 0 ..< b.pickMs.len:
          doAssert b.pickMs[i].isNaN, "trace " & $i & " was picked"
        doAssert b.statusWords.startsWith("First breaks: "), b.statusWords
        f.close()
        let shown = fx.shotSegy("cut-shown.sgy", gHeaderOffset)
        var st = initAppState()
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
        let full = readFile(shown)
        writeFile(shown, full[0 ..< full.len div 2])
        var d = st.panel(MainPanel).layers[0].display
        d.firstBreaks = true
        st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
        doAssert st.settle(st.jobs.active.len == 0 and st.firstBreaks.len == 1)
        doAssert st.firstBreaks[0].state == bkFailed, st.firstBreaks[0].why
        doAssert cutWords(false) in st.firstBreaks[0].why, st.firstBreaks[0].why
        doAssert shown.extractFilename in st.firstBreaks[0].why, st.firstBreaks[0].why
        st.shutdown()

  echo "tfirstbreaks: ok"

when isMainModule:
  main()
