## The options the New plot windows remember: per kind of plot, the set the
## user set last, which a new window of that kind opens with, and which the
## settings file keeps (`Settings.plotOptions`).
##
## Only a kind's own options are remembered: the spectrogram's frame, overlap,
## floor and colour map; the correlation's lags; the vibrator signature's
## harmonics, masses and limits; the f-k's floor, colour map and Raw; the
## envelope's phase against the reference or of the trace itself; for the
## envelope, correlation and vibrator signature, whether a phase is shown
## Followed, Absolute or Signed (`phaseshow`). What is not an option is not: which traces,
## the vibrator's roles, the f-k's time box (they belong to a file), the frozen
## state, the cursor, the axes' zoom. The node orientation has no options.
##
## An `AnalysisParams` holds a window's options with those; `remember` takes
## the options of a kind out of one, `applied` puts them into one and
## `builtin` puts the built-in values into one (Reset options).

import std/[math, strutils]
import analysis, colourmaps, phaseshow

type
  SpectrogramOptions* = object
    windowMs*: float64 = 128.0
    overlap*: float64 = 75.0
    floorDb*: float64 = -60.0
    colourMap*: ColourMap = cmViridis

  CorrelationOptions* = object
    maxLagMs*: float64 = 250.0
    phaseShow*: PhaseShow = psFollowed

  VibratorOptions* = object
    reactionMassKg*: float64 = NaN ## NaN: none entered
    baseplateMassKg*: float64 = NaN
    harmonics*: int = 5
    phaseShow*: PhaseShow = psFollowed
    projectReference*: bool = true
    rolesOpen*: bool = false
    details*: bool = false
    setupOpen*: bool = false
    setupSet*: bool = false
    tops*: seq[TopFrequency]
    qcWindowMs*: float64 = 500.0
    qc*: QcLimits
    targetPct*: float64 = 100.0
    targetTyped*: bool = false
      ## The target was typed. This distinguishes an explicit 100 % on SEG-Y from the
      ## built-in value, which Set from this sweep ignores.
    forceHundredPct*: float64 = NaN
    forceHundredWeighted*: float64 = NaN
    forceHundredRecordedOrigin*: HundredOrigin
      ## Source of the recorded force.
    forceHundredWeightedOrigin*: HundredOrigin
      ## Source of the made force.

  EnvelopeOptions* = object
    phaseAgainst*: PhaseAgainst = paReference
    phaseShow*: PhaseShow = psFollowed

  FkOptions* = object
    floorDb*: float64 = -60.0
    colourMap*: ColourMap = cmViridis
    raw*: bool = false

  PlotOptions* = object
    ## The remembered options, one set per kind that has any.
    spectrogram*: SpectrogramOptions
    correlation*: CorrelationOptions
    envelope*: EnvelopeOptions
    vibrator*: VibratorOptions
    fk*: FkOptions

const OptionViews* = {avSpectrogram, avEnvelope, avCorrelation, avVibrator, avFk}
  ## the kinds of plot that have options to remember

const EmptySweepForce* = AnalysisParams(targetPct: NaN)
  ## The blank force and drive of a signature window before it has a trace.

func isVibratorForceField*(name: static[string]): bool =
  ## Whether a field belongs to the 100 % force, its provenance, or the drive level.
  name in ["targetPct", "targetTyped"] or name.startsWith("forceHundred")

func copyVibratorForce*[T, U: AnalysisParams | VibratorOptions](dest: var T; source: U) =
  ## Copies forces, their sources and the drive between options and window settings.
  for name, value in fieldPairs(dest):
    when isVibratorForceField(name):
      for field, before in fieldPairs(source):
        when name == field: value = before
  when T is AnalysisParams and U is VibratorOptions:
    dest.setRecordedOrigin(source.forceHundredRecordedOrigin)
  elif T is VibratorOptions and U is AnalysisParams:
    let origin = source.hundredOrigin(false)
    dest.forceHundredRecordedOrigin = if origin.how == hhSweep: origin
      else: HundredOrigin(how: origin.how)

func `==`*(a, b: PlotOptions): bool =
  ## Whether two are the same, a NaN (a mass or a limit not set) equal to a NaN.
  func same(x, y: float64): bool {.inline.} = x == y or (x.isNaN and y.isNaN)
  func equal[T: object](x, y: T): bool =
    for u, v in fields(x, y):
      when u is float64:
        if not same(u, v): return false
      elif u is object:
        if not equal(u, v): return false
      else:
        if u != v: return false
    true
  equal(a, b)

func hasOptions*(view: AnalysisView): bool = view in OptionViews

func optionsOf*(p: AnalysisParams; view: AnalysisView): PlotOptions =
  ## The options of kind `view` that `p` holds, the other kinds' left built in.
  result = PlotOptions()
  case view
  of avSpectrogram:
    result.spectrogram = SpectrogramOptions(windowMs: p.windowMs, overlap: p.overlap,
      floorDb: p.floorDb, colourMap: p.colourMap)
  of avCorrelation: result.correlation = CorrelationOptions(maxLagMs: p.maxLagMs,
    phaseShow: p.phaseShow)
  of avEnvelope: result.envelope = EnvelopeOptions(phaseAgainst: p.phaseAgainst,
    phaseShow: p.phaseShow)
  of avVibrator:
    result.vibrator = VibratorOptions(reactionMassKg: p.reactionMassKg,
      baseplateMassKg: p.baseplateMassKg, harmonics: p.harmonics,
      phaseShow: p.phaseShow, projectReference: p.projectReference,
      rolesOpen: p.rolesOpen, details: p.details,
      setupOpen: p.setupOpen, setupSet: p.setupSet, tops: p.tops,
      qcWindowMs: p.qcWindowMs, qc: p.qc)
    result.vibrator.copyVibratorForce(p)
  of avFk: result.fk = FkOptions(floorDb: p.floorDb, colourMap: p.colourMap, raw: p.fkRaw)
  of avOrientation: discard

func remember*(o: var PlotOptions; view: AnalysisView; p: AnalysisParams; owner = foUser) =
  ## Takes the options of kind `view` out of `p`, keeping the user's force and drive
  ## when the window holds a signature file's.
  var got = p.optionsOf(view)
  case view
  of avSpectrogram: o.spectrogram = got.spectrogram
  of avCorrelation: o.correlation = got.correlation
  of avEnvelope: o.envelope = got.envelope
  of avVibrator:
    if owner == foSignature: got.vibrator.copyVibratorForce(o.vibrator)
    o.vibrator = got.vibrator
  of avFk: o.fk = got.fk
  of avOrientation: discard

func applied*(o: PlotOptions; view: AnalysisView; p: AnalysisParams): AnalysisParams =
  ## `p` with the options of kind `view` as `o` has them; the rest as it was.
  result = p
  case view
  of avSpectrogram:
    (result.windowMs, result.overlap, result.floorDb, result.colourMap) =
      (o.spectrogram.windowMs, o.spectrogram.overlap, o.spectrogram.floorDb,
       o.spectrogram.colourMap)
  of avCorrelation: (result.maxLagMs, result.phaseShow) = (o.correlation.maxLagMs,
      o.correlation.phaseShow)
  of avEnvelope: (result.phaseAgainst, result.phaseShow) = (o.envelope.phaseAgainst,
      o.envelope.phaseShow)
  of avVibrator:
    (result.reactionMassKg, result.baseplateMassKg, result.harmonics, result.phaseShow,
     result.projectReference) = (o.vibrator.reactionMassKg, o.vibrator.baseplateMassKg,
       o.vibrator.harmonics, o.vibrator.phaseShow, o.vibrator.projectReference)
    (result.details, result.setupOpen, result.setupSet) = (o.vibrator.details,
      o.vibrator.setupOpen, o.vibrator.setupSet)
    result.copyVibratorForce(o.vibrator)
    result.rolesOpen = o.vibrator.rolesOpen
    (result.tops, result.qcWindowMs, result.qc) = (o.vibrator.tops, o.vibrator.qcWindowMs,
      o.vibrator.qc)
  of avFk: (result.floorDb, result.colourMap, result.fkRaw) = (o.fk.floorDb,
      o.fk.colourMap, o.fk.raw)
  of avOrientation: discard

func builtin*(view: AnalysisView; p: AnalysisParams; signature = false): AnalysisParams =
  ## `p` with the options of kind `view` at their built-in values. A `signature` file's
  ## Vibrator window keeps nothing typed: no drive level, no 100 % force and no unit.
  result = PlotOptions().applied(view, p)
  if view == avVibrator:
    result.copyVibratorForce(if signature: EmptySweepForce else: AnalysisParams())

func builtin*(w: AnalysisWindow; p: AnalysisParams; signature = false): AnalysisParams {.inline.} =
  ## Reset options for this window. A sweep keeps its empty drive box after its file closes.
  builtin(w.view, p, signature or w.forces == foSignature)
