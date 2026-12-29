## The target force of a Vibrator window and the 100 % force set from its sweep: whether a
## target was given, and where each 100 % force given came from. A 100 % force changes only
## when one is given (its button, its box, a command): a target changed later moves none.
## `core/analysis` re-exports every name here.

import std/math
import plotmodel, plotnames

const TargetFirst* = "type the target force first"
  ## Why Set from this sweep waits: said beside its button and to an agent that asks the same.

func targetForceWhyNot*(w: AnalysisWindow): string =
  ## Why the target force and the 100 % force cannot be given while the window has no trace,
  ## or "". Said by their greyed boxes and to an agent that gives one.
  if w.traces.len == 0: "Select a trace of the sweep first." else: ""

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

func sameValue(x, y: float64): bool = x == y or (x.isNaN and y.isNaN)

func edited(was, now: float64; oldSource, source: HundredOrigin): bool =
  not sameValue(was, now) or oldSource != source

func targetFirstProblem*(had, now: AnalysisParams; owner: ForceOwner): string =
  ## Why a command may not change a window's options from `had` to `now`: it gives a 100 %
  ## force set from a sweep, and no target force was given. "" when it may.
  func gives(was, value: float64; oldSource, source: HundredOrigin): bool =
    source.how == hhSweep and not value.isNaN and edited(was, value, oldSource, source)
  if now.givenTarget(owner).isNaN and
      (gives(had.forceHundredPct, now.forceHundredPct, had.hundredOrigin(false),
        now.hundredOrigin(false)) or
      gives(had.forceHundredWeighted, now.forceHundredWeighted, had.forceHundredWeightedOrigin,
        now.forceHundredWeightedOrigin)):
    result = TargetFirst & ": a 100 % force set from a sweep is the sweep's average force " &
      "divided by targetPct (with targetTyped true for a target of 100); one that is not from " &
      "a sweep has forceHundredHow \"" & $hhTyped & "\""
  else: result = ""

func changesForce*(had, now: AnalysisParams): bool =
  ## Whether `now` gives another target force or 100 % force than `had`.
  not (sameValue(had.targetPct, now.targetPct) and had.targetTyped == now.targetTyped and
    sameValue(had.forceHundredPct, now.forceHundredPct) and
    had.forceHundredUnit == now.forceHundredUnit and
    sameValue(had.forceHundredWeighted, now.forceHundredWeighted))

func settleHundred*(w: AnalysisWindow; vibrator: int; params: var AnalysisParams): string =
  ## Records the source of each 100 % force `params` gives anew: how it was given and, for one
  ## set from a sweep or a sweep file's recorded force, the file `w` shows, the target and
  ## `vibrator` (0: not known). A value not given anew keeps its value and source, whatever the
  ## target. Returns a warning when a sweep's value given now misfits its controller's force.
  let requested = params.targetPct
  func settle(value: float64; source: var HundredOrigin; was: float64; weighted: bool): bool =
    result = false
    if edited(was, value, w.params.hundredOrigin(weighted), source):
      if value.isNaN:
        source = HundredOrigin()
      elif source.how == hhSweep or (w.forces == foSignature and not weighted):
        source = HundredOrigin(how: source.how, file: w.file, atPct: requested,
          vibrator: vibrator)
      else:
        source = HundredOrigin(how: source.how)
      result = source.how == hhSweep

  var recorded = params.hundredOrigin(false)
  let recordedSet = settle(params.forceHundredPct, recorded, w.params.forceHundredPct, false)
  let madeSet = settle(params.forceHundredWeighted, params.forceHundredWeightedOrigin,
    w.params.forceHundredWeighted, true)
  if recorded != w.params.hundredOrigin(false) or
      not sameValue(params.forceHundredPct, w.params.forceHundredPct):
    params.forceHundredFromProfile = false
  params.setRecordedOrigin(recorded)
  result = if recordedSet or madeSet:
      hundredGuard(w.result.controllerAvgForcePct, params.givenTarget(w.forces))
    else: ""
