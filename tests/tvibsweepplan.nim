## A sweep's shape is measured with one Hilbert plan per reference length (the plan and its
## workspace are reused), and none is built for a reference without a readable sweep: a
## silent reference builds no plan. The builds are counted through the public QC path
## (`vibratorOf`), so only a rebuild of the plan counts, not the plan's size.
##
## Seen to fail: with the length check in `measureSweep` (`samples != hp.samples`) made
## `if true`, two readable records of equal length built 2 plans ("equal lengths built 2
## plans"); with the extent check made `if false`, a silent recorded pilot of another length
## built a plan of its own ("a silent pilot built 1 plans of its own"); with the length check
## made `hp.samples == 0`, a readable recorded pilot half the reference length reused its plan
## instead of building a second one.

import std/assertions
import viewSEG/core/[analysis, vibanalysis]
import processSEG/vibroseis/sweeptrack
import utils/vibsynth

proc main*() =
  ## Counts plan builds of `vibratorOf` for a silent reference and for two readable records.
  let gf = SynthSweep(amp: 1000, phaseDeg: 1, h2: 0.02, h3: 0.0)
  let good = gf.referenceOf.sweepRow
  let silent = newSeq[float32](good.len)
  let p = AnalysisParams(forceHundredPct: 1000.0)

  proc builds(rows: seq[seq[float32]]; recorded: int;
      allowProblem = false): int =
    let before = planBuilds
    let r = vibratorOf(rows, @["R", "GF", "P"], [vsReference: 0, vsGroundForce: 1,
      vsMass: -1, vsBaseplate: -1], gf.dtMs, p, recorded, 100.0)
    result = planBuilds - before
    doAssert allowProblem or r.problem == "", r.problem

  block a_silent_reference_builds_no_plan:
    let n = builds(@[silent, gf.sweepRow, silent], 2, allowProblem = true)
    doAssert n == 0, "a silent reference built " & $n & " plans"

  block a_silent_recorded_pilot_of_another_length_builds_no_plan:
    let n = builds(@[good, gf.sweepRow, silent[0 ..< good.len div 2]], 2)
    doAssert n == 1, "a silent pilot built " & $(n - 1) & " plans of its own"

  block a_readable_recorded_pilot_of_half_the_reference_length_builds_its_own_plan:
    let n = builds(@[good, gf.sweepRow, good[0 ..< good.len div 2]], 2)
    doAssert n == 2, "a readable pilot built " & $(n - 1) & " plans"

  block two_readable_records_of_equal_length_build_one_plan:
    let n = builds(@[good, gf.sweepRow, good], 2)
    doAssert n == 1, "equal lengths built " & $n & " plans"
  echo "tvibsweepplan: ok"

when isMainModule:
  main()
