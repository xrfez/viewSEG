## The QC limits a project keeps (`docs/project.md`): amplitude thresholds, the
## noise exclusion, the header-position tolerance, and the optional minimum SNR.
## One set for the survey. The minimum SNR has no fallback.
## A part not set is absent: a reader uses today's value (the library's amplitude
## limits, the settings' noise, the settings' position tolerance), not a copy
## taken when the project was made. A set part is used as stored, including when
## it equals today's value. Giving a group back removes its fields, as if never
## set: readers use today's value again, and a later change of today's value is
## followed. The amplitude window (`startMs`, `endMs`) is not stored: a stored
## copy keeps the library's.

import std/[math, options, strutils]
import processSEG/qc/amplitude
import analysis, mapkinds, nif, noisearea

export amplitude.AmplitudeParams

const
  LimitsKeepCounts* = "Changing a limit leaves stored job counts and earlier reports as they were."
    ## Said by the Project window's QC limits, and to an agent whose command changed them.
  SnrLimitNeeded* = "set Minimum SNR (dB) in Project > Project settings..., under QC limits"
    ## Why the shown record's low SNR filter is unavailable without a limit.
  ClipRunLo* = 2
  ClipRunHi* = 1_000_000
  MaxAmplitude* = 1e9 ## the largest amplitude limit a project stores
  NoiseTimeLo* = 1e-3
  NoiseTimeHi* = 1e9
  NoiseRadiusLo* = 1e-6
  NoiseRadiusHi* = 1e12
  ClipToleranceRange* = SettingRange(lo: 0, hi: 1, hiOpen: true,
    words: "from 0 to below 1")
  PositiveLimitRange* = SettingRange(lo: 0, loOpen: true, hi: MaxAmplitude,
    words: "above 0 and at most 1000000000")
  NoiseTimeRange* = SettingRange(lo: NoiseTimeLo, hi: NoiseTimeHi,
    words: "from 0.001 to 1000000000")
  NoiseRadiusRange* = SettingRange(lo: NoiseRadiusLo, hi: NoiseRadiusHi,
    words: "from 0.000001 to 1000000000000")
  ToleranceWords* = "0 or from 0.1 to 1000"

type
  AmpKept* {.pure.} = enum
    ## One stored amplitude field. One left out is the library's, and is not written.
    ClipRun, ClipTolerance, SpikeFactor, SpikeHalfWindow, DcRatio, OutlierZ
  NoiseKept* {.pure.} = enum
    ## One stored noise field. One left out is that part's own default, and is not written.
    Area, Time, Radius, Steps, AllLines, TemplateOnly
  JobLimits* = object
    ## What the project stores. A flag is set when a field of that part was
    ## accepted, not when the node was seen and not when the value differs from
    ## today's. A refused field is absent. `later` is children of `qcLimits`
    ## this version does not know; `amplitudeLater` and `noiseLater` are the
    ## unknown children of those parts, written back inside them.
    hasAmplitude*: bool
    amplitude*: AmplitudeParams
    amplitudeSet*: set[AmpKept]
    amplitudeLater*: seq[NifNode]
    hasNoise*: bool
    noise*: NoiseSettings
    noiseSet*: set[NoiseKept]
    noiseLater*: seq[NifNode]
    hasPositionTolerance*: bool
    positionTolerance*: float64
    minSnrDb*: Option[float64] ## Minimum measured SNR in dB, if set. Stored values are finite.
    later*: seq[NifNode]

func stored*(d: JobLimits): bool {.inline.} =
  ## Whether `d` holds anything to write.
  d.hasAmplitude or d.hasNoise or d.hasPositionTolerance or d.minSnrDb.isSome or d.later.len > 0 or
    d.amplitudeLater.len > 0 or d.noiseLater.len > 0

func keptAmplitude*(p: AmplitudeParams): AmplitudeParams =
  ## The six stored fields of `p`. The window stays at the library's.
  result = AmplitudeParams()
  result.clipRun = p.clipRun
  result.clipTolerance = p.clipTolerance
  result.spikeFactor = p.spikeFactor
  result.spikeHalfWindowMs = p.spikeHalfWindowMs
  result.dcRatio = p.dcRatio
  result.outlierZ = p.outlierZ

func positionOk*(x: float64): bool =
  ## 0 (the built-in default, explicit when set) or a tolerance the settings keep.
  x == 0 or (x >= MinPositionTolerance and x <= MaxPositionTolerance)

func amplitudeOf*(open: bool; stored: JobLimits): AmplitudeParams =
  ## The amplitude limits in effect: the project's when `open` and that part
  ## was set, else the library's.
  if open and stored.hasAmplitude: keptAmplitude(stored.amplitude)
  else: AmplitudeParams()

func noiseOf*(open: bool; stored: JobLimits; global: NoiseSettings): NoiseSettings =
  ## The noise exclusion in effect. Each field the project accepted is the
  ## project's; a field it left out, including one it refused, is `global`.
  if not (open and stored.hasNoise): return global
  result = global
  let n = stored.noise
  if NoiseKept.Area in stored.noiseSet: result.choice = n.choice
  if NoiseKept.Time in stored.noiseSet: result.edgeMs = n.edgeMs
  if NoiseKept.Radius in stored.noiseSet: result.radius = n.radius
  if NoiseKept.Steps in stored.noiseSet: result.steps = n.steps
  if NoiseKept.AllLines in stored.noiseSet: result.allLines = n.allLines
  if NoiseKept.TemplateOnly in stored.noiseSet: result.templateOnly = n.templateOnly

func noiseOverrideWords*(fields: set[NoiseKept]): string =
  ## Names the noise fields the project keeps. All other fields follow program settings.
  const names: array[NoiseKept, string] = [
    "area method", "time", "radius", "station count", "count on every line",
    "template restriction"]
  var kept: seq[string]
  for field in NoiseKept:
    if field in fields: kept.add names[field]
  if fields == {}: "Noise settings come from the program."
  else: "Project noise overrides: " & kept.join(", ") & "."

func noiseAreaTip*(fields: set[NoiseKept]): string =
  ## The map's tip for the noisy-trace exclusion and its project overrides.
  "The noisy-trace test leaves the traces near the source out of the judgement. " &
    noiseOverrideWords(fields)

func toleranceOf*(open: bool; stored: JobLimits; global: float64): float64 =
  ## The position-tolerance setting in effect: the project's when `open` and
  ## that part was set, else `global`. 0 stays 0 (the filter's built-in default).
  if open and stored.hasPositionTolerance: stored.positionTolerance
  else: global

func snrLimitOf*(open: bool; stored: JobLimits): Option[float64] {.inline.} =
  ## The minimum SNR in effect, in dB, when the open project sets one.
  if open: stored.minSnrDb else: none(float64)

func badNumber(name, words: string; v: float64): string =
  if v.isNaN: name & " must be " & words & ", not a number"
  else: name & " must be " & words & ", not " & $v

func limitProblem(name: string; v: float64; r: SettingRange): string =
  if r.allows(v): ""
  else: badNumber(name, r.words, v)

func limitsProblem*(setAmplitude, setNoise, setTolerance: bool; amplitude: AmplitudeParams;
    noise: NoiseSettings; tolerance: float64;
    noiseFields: set[NoiseKept] = {NoiseKept.low .. NoiseKept.high};
    setSnr = false; minSnrDb = NaN): string =
  ## Why these values cannot be stored, the first one; "" when they can. A part
  ## whose flag is clear is not judged. Only the named noise fields are judged.
  ## A bad value refuses the whole command.
  if setAmplitude:
    if amplitude.clipRun < ClipRunLo or amplitude.clipRun > ClipRunHi:
      return "clip run must be a whole number from " & $ClipRunLo & " to " &
        $ClipRunHi & ", not " & $amplitude.clipRun
    result = limitProblem("clip tolerance", amplitude.clipTolerance, ClipToleranceRange)
    if result.len > 0: return
    result = limitProblem("spike factor", amplitude.spikeFactor, PositiveLimitRange)
    if result.len > 0: return
    result = limitProblem("spike half-window", amplitude.spikeHalfWindowMs, PositiveLimitRange)
    if result.len > 0: return
    result = limitProblem("DC ratio", amplitude.dcRatio, PositiveLimitRange)
    if result.len > 0: return
    result = limitProblem("outlier z-score", amplitude.outlierZ, PositiveLimitRange)
    if result.len > 0: return
  if setNoise:
    let selected = noiseOf(true, JobLimits(hasNoise: true, noise: noise, noiseSet: noiseFields),
      NoiseSettings())
    result = limitProblem("noise time", selected.edgeMs, NoiseTimeRange)
    if result.len > 0: return
    result = limitProblem("noise radius", selected.radius, NoiseRadiusRange)
    if result.len > 0: return
    if selected.steps < 0 or selected.steps > MaxStations:
      return "noise steps must be a whole number from 0 to " & $MaxStations &
        ", not " & $selected.steps
  if setTolerance and not positionOk(tolerance):
    return badNumber("position tolerance", ToleranceWords, tolerance)
  if setSnr and minSnrDb.classify in {fcNan, fcInf, fcNegInf}:
    result = badNumber("minimum SNR (dB)", "a finite number", minSnrDb)
