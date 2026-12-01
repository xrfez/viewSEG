## The QC limits a project keeps (`docs/project.md`): amplitude thresholds, the
## noise exclusion, and the header-position tolerance. One set for the survey.
## A part not set is absent: a reader uses today's value (the library's amplitude
## limits, the settings' noise, the settings' position tolerance), not a copy
## taken when the project was made. A set part is used as stored, including when
## it equals today's value. The amplitude window (`startMs`, `endMs`) is not
## stored: a stored copy keeps the library's.

import std/math
import processSEG/qc/amplitude
import analysis, mapkinds, nif, noisearea

export amplitude.AmplitudeParams

const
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
  JobLimits* = object
    ## What the project stores. A flag is set when that part was stored, not
    ## when the value differs from today's. `later` is children this version
    ## does not know, written back.
    hasAmplitude*: bool
    amplitude*: AmplitudeParams
    hasNoise*: bool
    noise*: NoiseSettings
    hasPositionTolerance*: bool
    positionTolerance*: float64
    later*: seq[NifNode]

func stored*(d: JobLimits): bool {.inline.} =
  ## Whether `d` holds anything to write.
  d.hasAmplitude or d.hasNoise or d.hasPositionTolerance or d.later.len > 0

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
  ## The noise exclusion in effect: the project's when `open` and that part was
  ## set, else `global` (the settings, as they are now).
  if open and stored.hasNoise: stored.noise
  else: global

func toleranceOf*(open: bool; stored: JobLimits; global: float64): float64 =
  ## The position-tolerance setting in effect: the project's when `open` and
  ## that part was set, else `global`. 0 stays 0 (the filter's built-in default).
  if open and stored.hasPositionTolerance: stored.positionTolerance
  else: global

func badNumber(name, words: string; v: float64): string =
  if v.isNaN: name & " must be " & words & ", not a number"
  else: name & " must be " & words & ", not " & $v

func limitProblem(name: string; v: float64; r: SettingRange): string =
  if r.allows(v): ""
  else: badNumber(name, r.words, v)

func limitsProblem*(setAmplitude, setNoise, setTolerance: bool; amplitude: AmplitudeParams;
    noise: NoiseSettings; tolerance: float64): string =
  ## Why these values cannot be stored, the first one; "" when they can. A part
  ## whose flag is clear is not judged. A bad value refuses the whole command.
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
    result = limitProblem("noise time", noise.edgeMs, NoiseTimeRange)
    if result.len > 0: return
    result = limitProblem("noise radius", noise.radius, NoiseRadiusRange)
    if result.len > 0: return
    if noise.steps < 0 or noise.steps > MaxStations:
      return "noise steps must be a whole number from 0 to " & $MaxStations &
        ", not " & $noise.steps
  if setTolerance and not positionOk(tolerance):
    result = badNumber("position tolerance", ToleranceWords, tolerance)
