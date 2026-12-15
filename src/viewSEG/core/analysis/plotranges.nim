## The ranges an analysis window's settings may take, and the check of a set of
## settings against them (`settingProblem`).
## `core/analysis` re-exports every name here.

import std/math
import plotmodel

type
  SettingRange* = object
    ## The values an analysis window's setting may take: the GUI's boxes and
    ## an agent's `plotParams` alike judge a value by it, so they agree.
    ## Finite always; `lo` and `hi` are included unless `loOpen` or `hiOpen`.
    lo*, hi*: float64
    loOpen*, hiOpen*: bool
    words*: string ## the range in words, for a message

const
  MaxTimeMs* = 3_600_000.0 ## the longest time a setting may be: an hour
  MaxLimit* = 1e9          ## the largest limit or mass a setting may be
  WindowMsRange* = SettingRange(lo: 0, loOpen: true, hi: MaxTimeMs,
    words: "above 0 and at most 3600000 ms")
  OverlapRange* = SettingRange(lo: 0, hi: 95, words: "from 0 to 95 %")
  FloorDbRange* = SettingRange(lo: -400, hi: 0, hiOpen: true,
    words: "from -400 to below 0 dB")
  PhaseWithinRange* = SettingRange(lo: 0, loOpen: true, hi: 400,
    words: "above 0 and at most 400 dB")
  LagMsRange* = SettingRange(lo: 0, loOpen: true, hi: MaxTimeMs,
    words: "above 0 and at most 3600000 ms")
  TimeMsRange* = SettingRange(lo: -MaxTimeMs, hi: MaxTimeMs,
    words: "from -3600000 to 3600000 ms")
  HarmonicRange* = SettingRange(lo: 2, hi: 16, words: "from 2 to 16")
  TopHzRange* = SettingRange(lo: 0, loOpen: true, hi: 100_000,
    words: "above 0 and at most 100000 Hz")
  TargetPctRange* = SettingRange(lo: 0, loOpen: true, hi: 1000,
    words: "above 0 and at most 1000 %")
  MassKgRange* = SettingRange(lo: 0, loOpen: true, hi: MaxLimit,
    words: "above 0 and at most 1000000000 kg")
  ForceHundredRange* = SettingRange(lo: 0, loOpen: true, hi: MaxLimit,
    words: "above 0 and at most 1000000000 in its unit")
    ## a 100 % force: in the unit of the signal judged (counts, pound-counts, newtons, or kg
    ## times the traces' unit), never a mass
  HundredUnits* = ["", "counts", "pound-counts", "N"]
    ## the units a typed 100 % force may be in ("": not said)
  ForceScaleRange* = SettingRange(lo: 0, loOpen: true, hi: MaxLimit,
    words: "above 0 and at most 1000000000")
  NumberRange* = SettingRange(lo: -MaxLimit, hi: MaxLimit,
    words: "from -1000000000 to 1000000000")
    ## a limit: any value in its range
  SweepMatchRange* = SettingRange(lo: 0, loOpen: true, hi: MaxLimit,
    words: "above 0 and at most 1000000000 %")
    ## the same-sweep difference, percent of the signal: above zero, or it is not a limit
  SweepDelayRange* = SettingRange(lo: 0, hi: MaxLimit,
    words: "0 or above, at most 1000000000 samples")
    ## the largest late or early start that is matched, in samples: 0 accepts none

func allows*(r: SettingRange; v: float64): bool =
  ## Whether `v` is a finite value within `r`; NaN (a setting that may be
  ## none) is not one.
  if v.isNaN or abs(v) == Inf: return false
  (if r.loOpen: v > r.lo else: v >= r.lo) and (if r.hiOpen: v < r.hi else: v <= r.hi)

func settingProblem*(p: AnalysisParams; view: AnalysisView; signature = false): string =
  ## Why `p` cannot be the settings of a window of `view`, naming the first
  ## setting the view uses that is out of its range, and that range; ""
  ## when it can. A null (NaN) is refused, except where the setting may be
  ## none: an f-k's box ends, the vibrator's masses and limits, and the drive
  ## level of a `signature` file's window (not typed), whose 100 % force has
  ## one of `HundredUnits`.
  template check(name: string; v: float64; r: SettingRange; none = false) =
    if not (r.allows(v) or (none and v.isNaN)):
      return name & " must be " & r.words & ", not " &
        (if v.isNaN: "null" else: $v)
  case view
  of avSpectrogram:
    check("windowMs", p.windowMs, WindowMsRange)
    check("overlap", p.overlap, OverlapRange)
    check("floorDb", p.floorDb, FloorDbRange)
  of avEnvelope, avOrientation: discard
  of avPhase:
    check("phaseWithinDb", p.phaseWithinDb, PhaseWithinRange)
  of avCorrelation:
    check("maxLagMs", p.maxLagMs, LagMsRange)
  of avFk:
    check("fkFromMs", p.fkFromMs, TimeMsRange, none = true)
    check("fkToMs", p.fkToMs, TimeMsRange, none = true)
    check("floorDb", p.floorDb, FloorDbRange)
  of avVibrator:
    check("reactionMassKg", p.reactionMassKg, MassKgRange, none = true)
    check("baseplateMassKg", p.baseplateMassKg, MassKgRange, none = true)
    check("harmonics", float64(p.harmonics), HarmonicRange)
    check("qcWindowMs", p.qcWindowMs, WindowMsRange)
    for name, v in fieldPairs(p.qc):
      if name == "sweepMatchPct":
        check("qc." & name, v, SweepMatchRange, none = true)
      elif name == "sweepDelaySamples":
        check("qc." & name, v, SweepDelayRange)
      else:
        check("qc." & name, v, NumberRange, none = true)
    check("forceHundredPct", p.forceHundredPct, ForceHundredRange, none = true)
    check("forceHundredWeighted", p.forceHundredWeighted, ForceHundredRange, none = true)
    check("targetPct", p.targetPct, TargetPctRange, none = signature)
    if signature and p.forceHundredUnit notin HundredUnits:
      return "forceHundredUnit must be one of \"\", \"counts\", \"pound-counts\" and \"N\", " &
        "not \"" & p.forceHundredUnit.substr(0, 39) & "\""
    for t in p.tops: check("tops[" & t.reference & "].hz", t.hz, TopHzRange)
  ""
