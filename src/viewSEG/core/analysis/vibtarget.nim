## The target force of a Vibrator window and the 100 % force set from its sweep: whether a
## target was given, whether the value is of the sweep on show, and what a change of either
## makes of the other. `core/analysis` re-exports every name here.

import std/math
import plotmodel, plotnames

const TargetFirst* = "type the target force first"
  ## Why Set from this sweep waits: said beside its button and to an agent that asks the same.

func judgedWeighted*(w: AnalysisWindow): bool =
  ## Whether the signal judged is the ground force made from M and B.
  w.result.judged == "GF (M, B)" and not w.result.sameAsRecorded

func givenTarget*(p: AnalysisParams; owner: ForceOwner): float64 =
  ## The target force (%) somebody gave; NaN when none was. A sweep's window holds NaN until
  ## then. A SEG-Y window holds the built-in 100 until then, so a 100 there counts only when
  ## it was typed (`targetTyped`).
  if owner == foSignature or p.targetTyped or p.targetPct != AnalysisParams().targetPct:
    p.targetPct
  else: NaN

func hundredSetHere*(w: AnalysisWindow): bool =
  ## Whether the 100 % force was set from the very sweep window `w` shows. A signature file
  ## is one sweep; another file may hold several, told apart by their record.
  w.params.forceHundredHow == hhSweep and w.params.forceHundredFile == w.file and
    (w.forces == foSignature or w.params.forceHundredRecord == w.record)

func sameValue(x, y: float64): bool = x == y or (x.isNaN and y.isNaN)

func sameHundreds(a, b: AnalysisParams): bool =
  sameValue(a.forceHundredPct, b.forceHundredPct) and
    sameValue(a.forceHundredWeighted, b.forceHundredWeighted)

func targetFirstProblem*(had, now: AnalysisParams; owner: ForceOwner): string =
  ## Why a command may not change a window's options from `had` to `now`: it gives a 100 %
  ## force set from a sweep, and no target force was given. "" when it may.
  func gives(was, becomes: float64): bool = not becomes.isNaN and becomes != was
  if now.forceHundredHow == hhSweep and now.givenTarget(owner).isNaN and
      (gives(had.forceHundredPct, now.forceHundredPct) or
        gives(had.forceHundredWeighted, now.forceHundredWeighted)):
    result = TargetFirst & ": a 100 % force set from a sweep is the sweep's average force " &
      "divided by targetPct (with targetTyped true for a target of 100); one that is not from " &
      "a sweep has forceHundredHow \"" & $hhTyped & "\""
  else: result = ""

func settleHundred*(w: AnalysisWindow; vibrator: int; params: var AnalysisParams): string =
  ## Before Vibrator window `w`, on a sweep of `vibrator` (0: not known), takes `params`: a
  ## 100 % force set from this sweep is worked out again when only the target was changed (the
  ## value of the signal judged; a target cleared leaves it), and a value given now is noted
  ## with where and at which target. Returns the warning when a value from the sweep does not
  ## fit the force its controller reports, else "".
  result = ""
  let target = params.givenTarget(w.forces)
  if sameHundreds(params, w.params) and w.hundredSetHere and not target.isNaN and
      not sameValue(target, w.params.givenTarget(w.forces)):
    # the value times the target it was set at is the sweep's average, in the value's own unit
    # and accelerometer set whatever is judged now; one kept with no target was set at 100
    let was = w.params.forceHundredAtPct
    let ratio = (if was.isNaN: 100.0 else: was) / target
    if w.judgedWeighted: params.forceHundredWeighted *= ratio
    else: params.forceHundredPct *= ratio
  if not sameHundreds(params, w.params):
    params.forceHundredFromProfile = false
    if params.forceHundredPct.isNaN and params.forceHundredWeighted.isNaN:
      (params.forceHundredFile, params.forceHundredRecord) = ("", "")
      (params.forceHundredAtPct, params.forceHundredVibrator) = (NaN, 0)
    else:
      (params.forceHundredFile, params.forceHundredRecord) = (w.file, w.record)
      (params.forceHundredAtPct, params.forceHundredVibrator) = (params.targetPct, vibrator)
      if params.forceHundredHow == hhSweep:
        result = hundredGuard(w.result.controllerAvgForcePct, params.targetPct)
