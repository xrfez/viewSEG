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
## (a job for every frame), the seismic record never settled. Not tested: the failed pick of the first breaks
## (`bkFailed`, counted as an answer in `followRecordQc`'s key): no fixture makes the picker fail
## (a SEG-Y without a sample interval cannot be written, and one patched by hand still read one);
## the `.dat` of the report hit it, and the signature exemption now keeps it out of reach.
## Omitting "low SNR" from the map filter list failed "low SNR filter is missing".
## Removing the missing-limit guards exposed the option, started a record job or left no reason.
## Without the signature exemption, the signature started a job. Without checking the toggle,
## a disabled filter asked for first breaks. Leaving low SNR out of the picking schedule left
## the job without ownership of the picks. Omitting the limit from the job key kept the old
## count on a limit change. Adding low SNR to the amplitude filters started a separate pass.

import std/[atomics, os, sequtils, strutils]
import parseSEG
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
