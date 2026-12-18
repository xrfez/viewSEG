## A sweep's shape is measured with one Hilbert plan per reference length (the plan and its
## workspace are reused), and none is built for a reference without a readable sweep: a
## silent or dead-pilot reference allocates no plan and no scratch.
##
## Seen to fail: with the plan built before the reference's extent is looked at (the check
## in `measureSweep` removed), the silent reference left a plan of its own length in `hp`
## ("a silent reference built a plan").

import std/[assertions, math]
import processSEG/core/workspace
import processSEG/fft/hilbert
import processSEG/vibroseis/[sweepshape, sweeptrack]
import viewSEG/core/vibanalysis

proc main*() =
  const
    Samples = 512
    DtMs = 2.0
  let tp = initSweepTrackPlan(float32, TrackParams(harmonics: 1), DtMs, Samples)
  let x = newSeq[float32](Samples)

  block a_silent_reference_builds_no_plan:
    var hp: HilbertPlan[float32]
    var ws = initWorkspace()
    var track = initSweepTrack(tp)
    doAssert track.extent.startMs.isNaN
    let shape = measureSweep(x, track, DtMs, hp, ws)
    doAssert shape.why == srNoSweep
    doAssert hp.samples == 0, "a silent reference built a plan"
    doAssert not ws.fits(hp.shapeWorkspace), "a silent reference reserved a workspace"

  block a_start_without_an_end_builds_no_plan:
    var hp: HilbertPlan[float32]
    var ws = initWorkspace()
    var track = initSweepTrack(tp)
    track.extent.startMs = 100
    discard measureSweep(x, track, DtMs, hp, ws)
    doAssert hp.samples == 0, "a reference without an end built a plan"

  block a_readable_extent_builds_one_plan_and_reuses_it:
    var hp: HilbertPlan[float32]
    var ws = initWorkspace()
    var track = initSweepTrack(tp)
    track.extent.startMs = 100
    track.extent.endMs = 800
    discard measureSweep(x, track, DtMs, hp, ws)
    doAssert hp.samples == Samples
    doAssert ws.fits(hp.shapeWorkspace)
    discard measureSweep(x, track, DtMs, hp, ws)
    doAssert hp.samples == Samples and ws.fits(hp.shapeWorkspace)
  echo "tvibsweepplan: ok"

when isMainModule:
  main()
