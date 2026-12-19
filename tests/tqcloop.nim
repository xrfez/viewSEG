## The record QC job never restarts for a key it has answered (it did, without end, on a record whose
## first breaks could not be picked: the key said "shared" only for a finished pick, a failed one
## left it at 0 and the next frame started the job again). Counted in frames, not waited for:
## the starts must stop growing.
##
## - a signature `.dat` and `.vib` (no receivers) with the noise and template filters on: no job
##   starts at all, and each of those filters says "does not apply to a signature file", done, 0;
## - a seismic record with no offsets and no survey: one check, never a second;
## - a check or an overlay job cancelled stays cancelled while its key holds.
##
## Seen to fail: with the signature test out of `followRecordQc`, the `.dat` started a
## job; with the notes out of `filterHits`, "no note"; with the key test out of `followRecordQc`
## (a job for every frame), the seismic record never settled.
## Omitting "low SNR" from the map filter list failed "low SNR filter is missing".
## Removing the missing-limit guards exposed the option, started a record job or left no reason.
## Without the signature exemption, the signature started a job. Without checking the toggle,
## a disabled filter asked for first breaks. Leaving low SNR out of the picking schedule left
## the job without ownership of the picks. Omitting the limit from the job key kept the old
## count on a limit change. Adding low SNR to the amplitude filters started a separate pass.
## Removing the no-measurement result reported a noise record as checked.
## Dropping a failed pick the record check still owns restarted its check without end
## ("weak check did not settle" on the auxiliary-only record). Low SNR alone is checked once too.
## Queuing a second Noisy check before the 25 frames failed the exact count.
## Skipping receiver-gather SNR left no measured traces flagged. Using raw samples for a
## correlated view made its SNR match the uncorrelated record.

import std/[assertions, atomics, math, os, sequtils, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[firstbreaks, mapkinds, optiondocs, references, session, state]
from viewSEG/core/receivergather import AnyComponent
import utils/[fixtures, noisefiles, sigfiles, waiting]

var starts: Atomic[int]

proc countHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  discard id
  if not back and phase in ["judging the noisy traces", "picking the first breaks",
      "picking and fitting the first breaks", "reading the record"]: starts.atomicInc

const Filters = {mfNoisy, mfWeak, mfLouder, mfNotJudged, mfMissing}

proc setFilters(st: var AppState; filters: set[MapFilter]) =
  var s = st.settings
  s.map.filters = filters
  st.apply Command(kind: ckSettings, settings: s)

proc open(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
    st.jobs.active.len == 0)

proc frames(st: var AppState; n: int) =
  for i in 0 ..< n:
    discard st.drainInbox()
    sleep 2

proc queued(st: AppState): int =
  for j in st.jobs.list:
    if j.spec.title == "Check the record shown for the map's filters": inc result

proc noiseRecord(path: string; auxiliary: bool) =
  ## No offsets or coherent signal. An auxiliary-only record has no pickable trace.
  var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
  for i in 0 ..< 8:
    var trace = newSeq[float32](1000)
    trace.addNoise(0.1, int64(i + 1))
    var keys = initTraceKeys()
    (keys.record, keys.channel, keys.intervalUs, keys.status) =
      (1.0, float64(i + 1), 2000.0, tsLive)
    if auxiliary:
      (keys.traceCode, keys.status) = (6'i16, tsAuxiliary)
    writer.writeTrace(keys, trace)
  doAssert writer.close().len == 0

proc shotsForReceiver(dir: string) =
  ## A line of sources shooting into one receiver, with breaks following the offsets.
  createDir(dir)
  for i in 0 ..< 24:
    let offset = 250.0 + 50.0 * float64(i)
    var trace = newSeq[float32](1000)
    trace.addRicker(2, 35 + 0.4 * offset, 30, 1)
    trace.addNoise(0.03, int64(i + 1))
    var keys = initTraceKeys()
    (keys.record, keys.channel, keys.intervalUs, keys.status) =
      (float64(i + 1), 1.0, 2000.0, tsLive)
    keys.time = 1_700_000_000.0 + float64(i)
    (keys.rcvLine, keys.rcvPoint) = (10.0, 1.0)
    (keys.srcLine, keys.srcPoint) = (20.0, float64(i + 1))
    (keys.rcvX, keys.rcvY) = (1000.0, 1000.0)
    (keys.srcX, keys.srcY, keys.offset) = (1000.0 + offset, 1000.0, offset)
    var writer = openSeismicWriter(dir / ("shot-" & $i & ".sgd"),
      SegdOutputOptions(sampleIntervalUs: 2000, numSamples: trace.len))
    writer.writeTrace(keys, trace)
    doAssert writer.close().len == 0

proc checkShownSnr(st: var AppState; s: Session; label: string) =
  ## The high limit marks each measured trace in the view's own numbering.
  doAssert st.settle(st.recordQc.job == NoJob and st.recordQc.key.file == s.id),
    label & ": QC did not finish for the shown record"
  let h = st.filterHits[mfLowSnr]
  doAssert h.state == fsDone and h.count > 0, label & ": no measured traces were flagged"
  let picks = st.firstBreaks.filterIt(it.key.file == s.id and it.state == bkDone)
  doAssert picks.len == 1 and picks[0].receiverGather == s.gathered
  var measured: seq[int] = @[]
  for trace in s.gathers[0].traces:
    if not picks[0].snrOf(trace).isNaN: measured.add s.base + trace
  doAssert h.traces == measured and h.count == measured.len, label & ": wrong trace IDs"

proc main*() =
  block optionalSnrFilter:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.open(fx.noisyShot("snr.sgy", leadingDead = 1))
      proc row(st: AppState): OptionDoc =
        let rows = st.filterDocs.filterIt(it.id == "map.filter.low-snr")
        doAssert rows.len == 1, "low SNR filter is missing"
        result = rows[0]
      doAssert not st.row.available and "Minimum SNR" in st.row.whyNot, "low SNR needs a limit"
      st.setFilters({mfLowSnr})
      doAssert st.queued == 0, "unset SNR started a record check"
      doAssert st.filterHits[mfLowSnr].state == fsNotChecked, "unset SNR must say why"
      st.setFilters({mfDead})
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
      doAssert st.settle(st.recordQc.job == NoJob)
      doAssert st.firstBreaks.len == 0, "a disabled low SNR filter asked for first breaks"
      st.setFilters({mfLowSnr})
      doAssert st.recordQc.picks, "the low SNR job must own picking while it runs"
      doAssert not st.recordQc.key.samples, "low SNR asked for a separate amplitude pass"
      doAssert st.settle(st.recordQc.job == NoJob and st.filterHits[mfLowSnr].state == fsDone)
      let flagged = st.filterHits[mfLowSnr]
      doAssert st.row.available and flagged.count > 0 and st.sessions[0].base notin flagged.traces,
        "low SNR must flag measured traces only"
      doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
        st.firstBreaks[0].key.file == st.sessions[0].id,
        "low SNR must ask for first breaks with the overlay off"
      let first = st.queued
      st.frames 50
      doAssert st.queued == first, "low SNR started another check for the same record"
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100)
      doAssert st.settle(st.recordQc.job == NoJob and st.filterHits[mfLowSnr].state == fsDone)
      doAssert st.filterHits[mfLowSnr].count == 0, "changing the limit must refresh low SNR"
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
      doAssert st.settle(st.recordQc.job == NoJob and st.filterHits[mfLowSnr].count == flagged.count)
      st.apply Command(kind: ckQcLimits, qcClearSnr: true)
      let cleared = st.filterHits[mfLowSnr]
      doAssert cleared.state == fsNotChecked and cleared.traces.len == 0 and cleared.count == 0 and
        not st.row.available and "Minimum SNR" in st.row.whyNot, "clear must remove low SNR hits"

      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0)
      for auxiliary in [false, true]:
        let noisePath = fx.dir / (if auxiliary: "auxiliary.sgy" else: "noise.sgy")
        noiseRecord(noisePath, auxiliary)
        st.setFilters({})
        st.open(noisePath)
        st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
        let before = st.queued
        st.setFilters({mfLowSnr})
        let check = st.recordQc.job
        doAssert check != NoJob
        doAssert st.settle(st.jobs.list.anyIt(it.id == check and it.state == jsDone))
        st.frames(25)
        doAssert st.recordQc.job == NoJob and st.queued == before + 1,
          "a record with no SNR measurements must be checked just once"
        let unchecked = st.filterHits[mfLowSnr]
        let pickState = if auxiliary: bkFailed else: bkDone
        doAssert st.firstBreaks.anyIt(it.key.file == st.sessions[0].id and
          it.state == pickState and it.snr.measured == 0), "expected a pick with no SNR"
        doAssert unchecked.state == fsNotChecked and unchecked.count == 0 and
          unchecked.traces.len == 0 and unchecked.note == "no trace of the record has an SNR",
          "a record with no SNR measurements must say not checked"
        doAssert not st.row.available and st.row.whyNot == unchecked.note and
          "not checked" in st.row.label and unchecked.note in st.row.explain
        st.setFilters({})
        doAssert st.settle(st.firstBreaks.allIt(it.state != bkFailed)),
          "a failed pick stayed after Low SNR was disabled"
        if auxiliary:
          st.apply Command(kind: ckQcLimits, qcClearSnr: true)
          for filter in [mfNoisy, mfWeak, mfLouder, mfNotJudged]:
            let queuedBefore = st.queued
            st.setFilters({filter})
            doAssert st.settle(st.recordQc.job == NoJob and st.queued > queuedBefore),
              $filter & " check did not settle"
            st.frames(25)
            doAssert st.queued == queuedBefore + 1,
              "a record whose pick failed must have exactly one " & $filter & " check"
            doAssert st.firstBreaks.anyIt(it.state == bkFailed),
              $filter & " dropped the failed pick"
            st.setFilters({})
            doAssert st.settle(st.firstBreaks.allIt(it.state != bkFailed)),
              "a failed pick stayed after " & $filter & " was disabled"
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0)

    block receiverGather:
      withFixtures fx:
        let shots = fx.dir / "shots"
        shotsForReceiver(shots)
        var st = initAppState(indexCache = fx.dir / "cache")
        defer: st.shutdown()
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
        doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        st.apply Command(kind: ckBrowse, paths: @[shots])
        doAssert st.settle(not st.fileList.scanning and st.fileList.folder == shots)
        st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
        st.setFilters({mfLowSnr})
        st.apply Command(kind: ckReceiverGather, gatherLine: 10, gatherPoint: 1,
          gatherComponent: AnyComponent)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.sessions.len == 1 and st.sessions[0].gathered and st.panel(MainPanel).laidOut,
          "the receiver gather was not shown"
        st.checkShownSnr(st.sessions[0], "receiver gather")

    block correlatedView:
      withFixtures fx:
        let raw = fx.noisyShot("uncorrelated.sgy")
        var st = initAppState(indexCache = fx.dir / "cache")
        defer: st.shutdown()
        st.rememberFilesIn(fx.dir / "config")
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
        doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.referencesLoaded)
        st.open(raw)
        st.setCorrelateLimit(1)
        st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "pulse",
          trace: st.sessions[0].base + NoisyTraces - 1, fromMs: 680, toMs: 728))
        doAssert st.settle(st.references.entries.len == 1), "the reference was not stored"
        st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
        st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 100)
        st.setFilters({mfLowSnr})
        doAssert st.settle(st.recordQc.job == NoJob and st.filterHits[mfLowSnr].state == fsDone)
        let rawFile = st.sessions[0].id
        let rawSnr = st.firstBreaks.filterIt(it.key.file == rawFile)[0].snrDb
        st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.sessions.anyIt(it.isCorrelatedView and it.id == st.selection.activeGather.file),
          "the correlated view was not shown"
        let shown = st.selection.activeGather.file
        st.checkShownSnr(st.session(shown), "correlated view")
        let listenSnr = st.firstBreaks.filterIt(it.key.file == shown)[0].snrDb
        doAssert listenSnr.len == rawSnr.len and
          (0 ..< listenSnr.len).anyIt(abs(listenSnr[it] - rawSnr[it]) > 0.01),
          "correlated view must measure listen-time samples"

  for kind in ["dat", "vib"]:
    withFixtures fx:
      let path = if kind == "dat": datFile(fx.dir, "0042_x.dat") else: vibFile(fx.dir, "0042_x.vib")
      var st = initAppState()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 0)
      st.open(path)
      starts.store 0
      setJobHook(countHook)
      st.setFilters(Filters + {mfLowSnr})
      st.frames 200
      doAssert st.recordQc.job == NoJob and starts.load == 0 and st.queued == 0,
        kind & ": a job ran for a signature file: " & $starts.load & " " & $st.queued
      let h = st.filterHits
      for f in Filters + {mfLowSnr}:
        doAssert h[f].state == fsDone and h[f].count == 0 and
          h[f].note == "does not apply to a signature file",
          kind & ": no note for " & $f & ": " & $h[f].state & " '" & h[f].note & "'"
      setJobHook(nil)
      st.shutdown()

  block seismicWithoutOffsets:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      st.open(fx.noisyShot("bare.sgy", stations = false, offsets = false))
      starts.store 0
      setJobHook(countHook)
      st.setFilters(Filters - {mfMissing})
      doAssert st.settle(st.recordQc.job == NoJob and st.recordQc.hits[mfNoisy].state == fsDone)
      let first = st.queued
      st.frames 50
      doAssert st.queued == first and st.recordQc.job == NoJob, "restarted: " & $first
      st.frames 200
      doAssert st.queued == first and st.recordQc.job == NoJob,
        "restarted: " & $first & " -> " & $st.queued
      setJobHook(nil)
      st.shutdown()

  block cancelledStaysCancelled:
    withFixtures fx:
      var st = initAppState()
      st.open(fx.noisyShot("cancel.sgy", stations = false, offsets = false))
      st.setFilters(Filters - {mfMissing})
      let q = st.recordQc.job
      doAssert q != NoJob
      discard st.jobs.cancel(q)
      st.frames 50
      let n = st.queued
      st.frames 200
      doAssert st.queued == n and st.recordQc.job == NoJob, "restarted after the cancel"
      st.shutdown()

  echo "tqcloop: ok"

when isMainModule:
  main()
