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
## Dropping a failed pick still used by Low SNR restarted its check on an auxiliary-only record.

import std/[assertions, atomics, os, sequtils, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[firstbreaks, mapkinds, optiondocs, state]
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
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0)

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
