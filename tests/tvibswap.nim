## Compare the viewer and library vibrator measurements on the same inputs, including the
## bit patterns of missing values. Seen to fail with the library's whole-hertz share
## reduced from 0.005 to 0.004: the readings just inside the rounding boundary differ.

import std/[assertions, math, random]
import processSEG/core/workspace
import processSEG/fft/hilbert
import processSEG/vibroseis/[sweeptrack, vibqc]
import processSEG/vibroseis/sweepedge as libraryEdge
import processSEG/vibroseis/sweepshape as libraryShape
import viewSEG/core/vibanalysis {.all.}
import viewSEG/core/vibanalysis/sweepfacts as viewerShape {.all.}
import utils/vibsynth

proc sameBits(actual, expected: float64; reading: string) =
  doAssert cast[uint64](actual) == cast[uint64](expected),
    reading & ": library " & $actual & ", viewer " & $expected

proc edgeReadings() =
  for hz in [NaN, -Inf, -0.0, 0.0, 99.49, 99.51, 100.0, 249.99, 250.0, Inf]:
    for chord in [NaN, 100.0]:
      doAssert libraryEdge.plausible(hz, chord, 250) == vibanalysis.plausible(hz, chord, 250)
  for a in [NaN, 96.0, 115.0]:
    for b in [NaN, 117.0, 300.0]:
      for c in [NaN, 108.0, 119.0]:
        sameBits(libraryEdge.markedTopHz(a, b, c, 100, 250),
          vibanalysis.markedTopHz(a, b, c, 100, 250), "markedTopHz")
  for hz in [NaN, -0.0, -3.28, 49.73, 49.76, 50.24, 50.27, 120.0, 220.4]:
    sameBits(libraryEdge.roundedTop(hz), vibanalysis.roundedTop(hz), "roundedTop at " & $hz)
  for n in [19, 20, 22]:
    for endMs in [304.0, 380.0, 394.0, 396.0]:
      for taperHz in [@[51.0 / 0.991, 52, 53], @[51.0 / 0.989, 52, 53], @[51.0, 52, 53],
          @[51.0, NaN, 53], newSeq[float64]()]:
        var track = lineTopTrack(n, endMs, taperHz)
        for falling in [false, true]:
          if falling:
            let rising = track
            for i in 0..<rising.len:
              track.timeMs[i] = 450 - rising.timeMs[rising.len - 1 - i]
              track.referenceHz[i] = rising.referenceHz[rising.len - 1 - i]
            track.extent = SweepExtent(startMs: 450 - endMs, endMs: 450,
              flatStartMs: 450 - rising.extent.flatEndMs,
              flatEndMs: 450 - rising.extent.flatStartMs)
          sameBits(libraryEdge.lineTopHz(track, track.extent),
            vibanalysis.lineTopHz(track, track.extent), "lineTopHz " & $falling & " " & $taperHz)
  let flat = lineTopTrack(22, 380, [])
  sameBits(libraryEdge.lineTopHz(flat, SweepExtent()),
    vibanalysis.lineTopHz(flat, SweepExtent()), "lineTopHz without extent")
  var exponential = flat
  for i, t in exponential.timeMs: exponential.referenceHz[i] = 25 * exp(t / 400)
  sameBits(libraryEdge.lineTopHz(exponential, exponential.extent),
    vibanalysis.lineTopHz(exponential, exponential.extent), "exponential lineTopHz")
  var constantTime = flat
  for t in constantTime.timeMs.mitems: t = 100
  sameBits(libraryEdge.lineTopHz(constantTime, constantTime.extent),
    vibanalysis.lineTopHz(constantTime, constantTime.extent), "lineTopHz at one time")

proc shortReadings() =
  let params = TrackParams()
  let at = [vsReference: 0, vsGroundForce: 1, vsMass: 2, vsBaseplate: 3]
  var track = lineTopTrack(22, 394, [51.0, NaN, 53.0])
  track.referenceHz[5] = 0
  for shortest in [0, 80, 180, 316, 386, 401]:
    let counts = [401, 401, shortest, 401]
    sameBits(vibqc.shortEndMs(track, params, shortest, 401, 1),
      vibanalysis.shortEndMs(track, params, counts, at, 1, 401), "shortEndMs " & $shortest)

  block window_rounding:
    # D626 allows a difference within 1e-9 of a window edge. Just above four periods
    # the tracker keeps four and the viewer's strict test advanced to six.
    let onEdge = 40.0 * (1 + 0.5e-9)
    let beyondEdge = 40.0 * (1 + 2e-9)
    let counts = [201, 110, 201, 201]
    for hz in [40.0, onEdge, beyondEdge]:
      let point = SweepTrack(timeMs: @[50.0], referenceHz: @[hz])
      let before = vibanalysis.shortEndMs(point, params, counts, at, 1, 201)
      let after = vibqc.shortEndMs(point, params, 110, 201, 1)
      if hz == onEdge:
        doAssert before.isNaN and after == 50, "tracker window at the rounding edge"
      else:
        sameBits(after, before, "shortEndMs away from the window rounding edge")

  let e = SweepExtent(startMs: 100, endMs: 400)
  for extent in [e, SweepExtent(), SweepExtent(startMs: 100, endMs: 100)]:
    for traceEnd in [-1.0, 0.0, 100.0, 389.0, 390.0, 391.0, 400.0]:
      for cut in [NaN, 80.0, 350.0, 390.0]:
        sameBits(vibqc.recordedPct(extent, traceEnd, cut, 10),
          recordedShare(extent, int(traceEnd) + 1, traceEnd, cut, 10), "recordedPct")

proc forceReadings() =
  let track = SweepTrack(timeMs: @[0.0, 25, 75, 100, 125, 200, 275, 300],
    phaseDeg: @[179.0, -178, NaN, -9, -9, 0, NaN, Inf])
  for db in [2.9, 3.1]:
    for degrees in [9.9, 10.1]:
      let reference = SweepTrack(timeMs: track.timeMs,
        phaseDeg: @[-181.0, 182, 10, -9 + degrees, -9 + degrees, NaN, 0, NaN])
      let recorded = WindowStats(windowMs: 100, startMs: @[0.0, 100, 200, 300],
        meanForce: @[3.0, 3.0 * pow(10.0, db / 20), 0.0, NaN])
      let formed = WindowStats(windowMs: 100, startMs: @[0.0, 100, 200],
        meanForce: @[1.0, 1, 1])
      for other in [formed, WindowStats()]:
        let (rangeDb, maxPhaseDeg) = measuredForceAgreement(recorded, other, track, reference)
        let after = forceAgreement(recorded, other, track, reference)
        sameBits(after.rangeDb, rangeDb, "force range dB")
        sameBits(after.maxPhaseDeg, maxPhaseDeg, "force phase difference")
        doAssert after.mismatch == (rangeDb > 3 or maxPhaseDeg > 10)

proc compareReading(before: viewerShape.SweepShape; after: libraryShape.SweepShape;
    label: string) =
  let why = case after.why
    of srNone: ""
    of srNoSweep: "its envelope is nowhere within " & $TrackParams().minReferenceDb &
      " dB of its peak"
    of srFewPoints: "too few points of it could be tracked"
    of srNoHalfPeak: "its envelope does not rise to half its peak"
    of srNoPhase: "its frequency could not be read off its phase"
  doAssert before.why == why and before.lastCut == after.lastCut, label & ": " & $after
  sameBits(after.startHz, before.startHz, label & " startHz")
  sameBits(after.endHz, before.endHz, label & " endHz")
  sameBits(after.lengthMs, before.lengthMs, label & " lengthMs")
  sameBits(after.firstMs, before.firstMs, label & " firstMs")
  sameBits(after.lastMs, before.lastMs, label & " lastMs")
  sameBits(after.startStepHz, before.startStepHz, label & " startStepHz")
  sameBits(after.endStepHz, before.endStepHz, label & " endStepHz")
  sameBits(after.stepMs, before.stepMs, label & " stepMs")

proc trackOf(x: seq[float32]; dtMs: float64): SweepTrack =
  let p = initSweepTrackPlan(float32, TrackParams(harmonics: 1), dtMs, x.len)
  var ws = initWorkspace()
  ws.reserve(p.workspaceSize)
  var refSweep = initSweepReference(p)
  p.referenceInto(x, refSweep, ws)
  result = initSweepTrack(p)
  p.trackInto(x, refSweep, result, ws)

proc checkShape(x: seq[float32]; t: SweepTrack; dtMs: float64;
    reason: ShapeReason; label: string; checkOwn = false) =
  let hp = initHilbertPlan(float32, max(x.len, 1))
  var ws = initWorkspace()
  ws.reserve(hp.shapeWorkspace)
  let reading = measureShape(x, t, dtMs, hp, ws)
  doAssert reading.why == reason, label & ": " & $reading
  compareReading(viewerShape.sweepShape(t, x, dtMs), reading, label)
  if checkOwn:
    compareReading(vibanalysis.ownShape(x, dtMs), reading, "ownShape " & label)

proc shapeReadings() =
  var rng = initRand(0x5A31)
  for falling in [false, true]:
    for cut in [false, true]:
      for holes in [false, true]:
        var sweep = SynthSweep(f0: 13, f1: 84, seconds: 3, delayMs: 120, taperS: 0.3,
          dtMs: 1, tailS: 0.2, amp: 1)
        if falling: swap(sweep.f0, sweep.f1)
        if cut: sweep.cutAtS = 2.1
        var x = sweepRow(sweep)
        for i, v in x.mpairs:
          if v != 0: v += float32(rng.rand(-0.001..0.001))
          if holes and i in 900..950: v = 0
        checkShape(x, trackOf(x, sweep.dtMs), sweep.dtMs, srNone,
          "sweep " & $falling & " " & $cut & " " & $holes, checkOwn = true)

  let silence = newSeq[float32](500)
  checkShape(silence, trackOf(silence, 1), 1, srNoSweep, "silence", checkOwn = true)
  checkShape(@[], SweepTrack(), 1, srNoSweep, "empty")
  var track = SweepTrack(extent: SweepExtent(startMs: 0, endMs: 100),
    timeMs: @[0.0, 10, 20, 30], referenceHz: @[20.0, 20, NaN, 0])
  checkShape(silence, track, 1, srFewPoints, "fewer than three points")
  track.referenceHz[2] = 20
  checkShape(silence, track, 1, srNoHalfPeak, "no crests")
  checkShape(@[0.0'f32, 0, 1, 0, 0], track, 1, srNoHalfPeak, "coincident crests")
  checkShape(@[0.0'f32, 1, 1, 1, 1, 1, 1, 0], track, 1000, srNoPhase, "singular fit")

func libraryReading(s: viewerShape.SweepShape): libraryShape.SweepShape =
  result = libraryShape.SweepShape(startHz: s.startHz, endHz: s.endHz, lengthMs: s.lengthMs,
    firstMs: s.firstMs, lastMs: s.lastMs, startStepHz: s.startStepHz, endStepHz: s.endStepHz,
    stepMs: s.stepMs, lastCut: s.lastCut,
    why: if s.why.len == 0: srNone else: srNoSweep)

proc shapeComparisons() =
  let oldTolerances = [viewerShape.SweepTimeSteps, viewerShape.SweepLengthShare,
    viewerShape.SweepLengthFloorMs, viewerShape.SweepHzSteps, viewerShape.SweepHzFloor,
    viewerShape.SweepBandShare, viewerShape.SweepEndDb]
  let newTolerances = [libraryShape.SweepTimeSteps, libraryShape.SweepLengthShare,
    libraryShape.SweepLengthFloorMs, libraryShape.SweepHzSteps, libraryShape.SweepHzFloor,
    libraryShape.SweepBandShare, libraryShape.SweepEndDb]
  for i, value in oldTolerances: sameBits(newTolerances[i], value, "Sweep tolerance " & $i)
  for plan in [
      viewerShape.SweepShape(startHz: 8, endHz: 80, lengthMs: 10000, stepMs: 10,
        startStepHz: 0.1, endStepHz: 0.2, firstMs: 0, lastMs: 10000),
      viewerShape.SweepShape(startHz: 8, endHz: 30, lengthMs: 2000, stepMs: 10,
        startStepHz: 0.1, endStepHz: 0.2, firstMs: 0, lastMs: 2000),
      viewerShape.SweepShape(startHz: 8, endHz: 30, lengthMs: 2000, stepMs: 70,
        startStepHz: 1.2, endStepHz: 1.2, firstMs: 0, lastMs: 2000)]:
    for lengthDelta in [0.0, -49.0, -51.0, -69.0, -71.0, -99.0, -101.0]:
      for hzDelta in [0.0, -0.49, 0.51, 0.71, 0.73, 1.19, 1.21]:
        for startMs in [0.0, -plan.stepMs + 1, -plan.stepMs - 1]:
          for lastMs in [plan.lastMs - plan.stepMs - 1, plan.lastMs - plan.stepMs + 1]:
            for lastCut in [false, true]:
              var pilot = plan
              pilot.lengthMs += lengthDelta
              pilot.startHz += hzDelta
              pilot.endHz -= hzDelta
              pilot.firstMs = startMs
              pilot.lastMs = lastMs
              pilot.lastCut = lastCut
              let (lenOff, startOff, endOff) = viewerShape.offs(plan, pilot)
              let reading = compareShapes(libraryReading(plan), libraryReading(pilot),
                plan.lastMs)
              doAssert reading.lengthOff == lenOff and reading.startOff == startOff and
                reading.endOff == endOff, $reading
              doAssert reading.fails == viewerShape.sweepFails(plan, pilot, plan.lastMs), $reading
    let unread = viewerShape.SweepShape(why: "unread")
    for (a, b) in [(plan, unread), (unread, plan)]:
      let reading = compareShapes(libraryReading(a), libraryReading(b), plan.lastMs)
      doAssert reading == ShapeDiff() and not viewerShape.sweepFails(a, b, plan.lastMs)

proc main*() =
  edgeReadings()
  shortReadings()
  forceReadings()
  shapeReadings()
  shapeComparisons()

when isMainModule:
  main()
