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

func hundredSetHere*(w: AnalysisWindow; weighted = false): bool =
  ## Whether the chosen signal's 100 % force was set from the sweep `w` shows.
  ## A signature file holds one sweep. SEG-Y sweeps are distinguished by record.
  let source = w.params.hundredOrigin(weighted)
  source.how == hhSweep and source.path.len > 0 and source.path == w.path and
    (w.forces == foSignature or source.record == w.record)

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

func settleHundred*(w: AnalysisWindow; vibrator: int; params: var AnalysisParams): string =
  ## Records the source of each new full-scale force. When the target changes, rescales
  ## each retained value set from this sweep at its previous target. Clearing the target
  ## retains those values and their sources. Returns a warning if the controller's reported
  ## force differs from the target used to set a value, or "".
  let target = params.givenTarget(w.forces)
  let requested = params.targetPct
  let targetChanged = not target.isNaN and not sameValue(target, w.params.givenTarget(w.forces))
  func settle(value: var float64; source: var HundredOrigin; was: float64;
      weighted: bool): bool =
    let oldSource = w.params.hundredOrigin(weighted)
    result = false
    if edited(was, value, oldSource, source):
      if value.isNaN:
        source = HundredOrigin()
      elif source.how == hhSweep or (w.forces == foSignature and not weighted):
        source = HundredOrigin(how: source.how, file: w.file, path: w.path, record: w.record,
          atPct: requested, vibrator: vibrator)
      else:
        source = HundredOrigin(how: source.how)
      result = source.how == hhSweep
    elif targetChanged and w.hundredSetHere(weighted):
      # The old value times its target is the same sweep average in the same unit.
      let at = if source.atPct.isNaN: 100.0 else: source.atPct
      value *= at / target
      source.atPct = target
      result = true

  var recorded = params.hundredOrigin(false)
  let recordedSet = settle(params.forceHundredPct, recorded, w.params.forceHundredPct, false)
  let madeSet = settle(params.forceHundredWeighted, params.forceHundredWeightedOrigin,
    w.params.forceHundredWeighted, true)
  if recorded != w.params.hundredOrigin(false) or
      not sameValue(params.forceHundredPct, w.params.forceHundredPct):
    params.forceHundredFromProfile = false
  params.setRecordedOrigin(recorded)
  result = if recordedSet or madeSet: hundredGuard(w.result.controllerAvgForcePct, target) else: ""
