## The percentages a failed plan match gives in its explanation and limits row.
##
## Seen to fail: with the extra decimals left out (the loop condition `digits < 4` made
## `digits < 1`), 1.0491 against a limit of 1 read "1 % ... limit 1 %".
## Rounding the row separately to one decimal loses the measured 1.02 % or the 1.01 % limit.
## Rounding the comparison at its call site also loses 1.02 % in the explanation.
## Without the four decimals, a measurement just beyond the limit reads "1 % ... limit 1 %"
## (with "just over" in place of them, the wording vibjudge's limits row does not use).

import std/assertions
from std/strutils import contains
import viewSEG/core/vibanalysis/planmatch
from utils/vibsynth import SynthSweep, referenceOf, sweepRow

proc matchWithHarmonic(h2: float64; limit = 1.0): PilotPlanResult =
  let pilot = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1, h2: h2)
  result = pilotMatchesPlan(PilotPlan(plan: pilot.referenceOf.sweepRow, pilot: pilot.sweepRow,
    planDtMs: pilot.dtMs, pilotDtMs: pilot.dtMs, limitPct: limit))

proc main*() =
  ## Checks the displayed percentages in a sweep comparison.
  block differentAtOneDecimal:
    doAssert percentsSaid(4.1, 1.0) == ("4.1", "1")
  block sameAtOneDecimalGetsMore:
    let (a, b) = percentsSaid(1.0491, 1.0)
    doAssert a == "1.05" and b == "1", a & " / " & b
  block equalStaysShort:
    doAssert percentsSaid(1.0, 1.0) == ("1", "1")
  block explanationAndRowUseTheSamePrecision:
    for (limit, limitText) in [(1.0, "1 %"), (1.01, "1.01 %")]:
      let found = matchWithHarmonic(0.0102, limit)
      let reason = "the difference is 1.02 % of the signal (limit " & limitText & ")"
      doAssert found.diffFails and reason in found.words, found.words
      doAssert found.measuredText == "1.02 %" and found.boundText == "≤ " & limitText,
        "the row reads " & found.measuredText & " against " & found.boundText
  block roundedTieStillExplainsFailure:
    let found = matchWithHarmonic(0.010001)
    doAssert found.diffFails, found.words & " (measured " & $found.measured & " %)"
    doAssert "the difference is 1.0000 % of the signal (limit 1 %)" in found.words,
      found.words & " (measured " & $found.measured & " %)"
    doAssert found.measuredText == "1.0000 %" and found.boundText == "≤ 1 %",
      "the row reads " & found.measuredText & " against " & found.boundText

  echo "tplanmatch: ok"

when isMainModule:
  main()
