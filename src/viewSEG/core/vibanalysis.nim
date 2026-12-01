## The vibrator signature of New plot (wireline tests): a vibrator unit's
## reference (Ref), ground force (GF), reaction-mass (M) and
## baseplate (B) accelerations, each a trace of the window as its roles
## (`VibRoles`) say, measured against the reference along the sweep by
## processSEG's `analyzeVibrators`, and drawn against sweep time:
##
## | Plot | Curves |
## |---|---|
## | Phase to Ref | the judged signal's phase (degrees) |
## | Force | the judged signal's fundamental amplitude and peak, in % of its 100 % force when that is given |
## | Frequency | the reference's and the judged signal's instantaneous frequency |
## | Distortion | THD of the judged signal |
##
## The windows past a peak limit of the verdict (the QC windows of the judged signal) are
## drawn in the error colour (`csFail`), no limit lines. With `AnalysisParams.details` the
## other ground force (its force on a plot and an axis of its own: another unit), M and B,
## the recorded reference and the harmonics are drawn too, and the table says each signal's
## numbers.
##
## - **GF (M, B)** is the ground force generated from M and B, `Mr·a_M +
##   Mb·a_B`, once both masses are entered. Its unit is not the recorded
##   force's (kg × counts, uncalibrated without accelerometer sensitivities).
## - The values are as recorded (no calibration): the force in the
##   recorded units, or N from M and B in m/s² (they are not, unscaled).
##
## Pure: samples in, an `AnalysisResult` out; never raises.

import std/[algorithm, math, sequtils, strutils]
import parseSEG
import processSEG/core/[rows, types, units, workspace]
from processSEG/core/shift import sincInto
import processSEG/fft/hilbert
import processSEG/vibroseis/[sweeptrack, vibqc]
import analysis, compare, references, signalend, sweepedge, vibalign, vibjudge

export VibRole, VibSignal

const
  OrderMarginDeg* = 20.0
    ## the made ground force's mean phase to the reference must be lower by more than this with
    ## the two weights the other way round for the window to say so (a converter file's right
    ## order read 1.0 degrees, the wrong one 35.9)
  AgainstFile* = "against the recorded reference"
    ## a phase line's words when it is measured against the recorded reference (a vibrator's
    ## own record); a seismic record's is `againstOwn(true)`
  AgainstStored* = "against the project's reference"
    ## ... and when it is measured against the project's reference
  FileRefName* = "recorded reference"
    ## the frequency plot's line of the recorded reference; a seismic record's is
    ## `ownLineName(true)`
  StoredRefName* = "project's reference"
    ## the frequency plot's line of the project's reference
  RecordedRef* = "Ref (recorded)"
    ## the recorded pilot measured against the project's reference: its name in the plots
    ## and the table
  AgainstAux* = "against the aux reference"
    ## `AgainstFile` for the aux reference of a seismic record
  AuxRefName* = "aux reference"
    ## `FileRefName` for the aux reference of a seismic record
  Shown = [vsReference, vsGroundForce, vsWeightedSum, vsMass, vsBaseplate]
    ## the signals in the order the plots and the table give them
  SweepTimeSteps* = 1.0
    ## a sweep's end against a trace's agrees within this many tracked steps
    ## (`TrackParams.stepMs`, 10 ms): a sweep's first and last tracked points fall on that
    ## grid, so an identical sweep can read one step apart; two sweeps' lengths agree within
    ## one step at least (`SweepLengthShare`)
  SweepLengthShare* = 0.01
    ## two sweeps' lengths agree within this share of the planned one (10 s: 100 ms), or
    ## `SweepLengthFloorMs`, or one tracked step, whichever is the most: a taper of another
    ## length, or noise on the pilot, moves its ends by a few tens of ms
  SweepLengthFloorMs* = 50.0
    ## ... and never closer than this (a 2 s sweep: 50 ms, not 20)
  SweepHzSteps* = 1.0
    ## two sweeps' start (end) frequencies agree within this many times the frequency the
    ## sweep moves through in one tracked step at that end (8-80 Hz in 10 s: 0.07 Hz), or
    ## `SweepHzFloor`, or `SweepBandShare` of the band, whichever is the most
  SweepHzFloor* = 0.5
    ## ... and never closer than this many hertz: a frequency read off half a second of the
    ## sweep's phase and taken on through a taper to its end, whose place noise moves by a few
    ## tens of ms, is no finer
  SweepBandShare* = 0.01
    ## ... nor than this share of the planned band (8-80 Hz: 0.72 Hz)
  SweepEndDb* = -20.0
    ## a sweep's ends are read where its envelope crosses this level below its peak (and
    ## half the peak), well above the noise of a recorded pilot (-40 dB, the tracker's own
    ## level, lies in it)

  FitMs = 500.0
    ## the span of the sweep (from its half-peak point inwards) its start or end frequency is
    ## read from

type
  PlanAsk* = object
    ## What the reference of `vibratorOf` is.
    stored*: bool
      ## the project's stored reference (the plan); false: the file's own pilot
    shiftMs*: float64 = NaN
      ## the stored reference was moved by this to the recorded pilot (`alignStored`); NaN:
      ## it was not aligned
    storedRow*: seq[float32]
      ## the stored reference's samples as stored, before that move: the plan's sweep is read
      ## off them, as a move that cuts its start or end would misstate it; empty: off the
      ## reference row
    fromMs*: float64 = NaN
      ## the reference's start, ms; NaN: its own samples from time 0
    toMs*: float64 = NaN
      ## the time of its last sample; NaN: its own length
    planDtMs*: float64 = NaN
      ## the stored reference's sample interval; NaN: the record's
    planWhere*: string
      ## the stored reference's file and trace, for the count and rate words
    pilotWhere*: string
      ## the recorded reference's file and trace
    aux*: bool
      ## the record is a seismic record and the reference it holds is on an auxiliary trace
      ## (the words say "the aux reference"); false: a vibrator's record, "the recorded
      ## reference"

  SweepShape* = object
    ## A reference's sweep as its own track reads it: the frequencies at the sweep's first
    ## and last samples (the track's first and last points taken on to the sweep's ends at
    ## their own rate) and its length; `why` says why there is none.
    startHz*, endHz*, lengthMs*: float64
    firstMs*, lastMs*: float64 ## the sweep's first and last samples, ms from the row's first
    startStepHz*, endStepHz*: float64 ## the frequency moved through in one step at each end
    stepMs*: float64
    lastCut*: bool
      ## the envelope is still up at the row's last sample that is not zero: the sweep stops
      ## there with no taper, or the row does while the sweep runs (`sweepFails` tells which)
    why*: string ## "" when the shape is read

func number(x: float64; digits = 1): string =
  if x.isNaN or abs(x) == Inf: "–"
  elif digits == 0: $int64(round(x))
  else: formatFloat(x, ffDecimal, digits)

func forceCell(x: float64): string =
  ## A force for the table: four significant digits whatever its size (a force in volts is
  ## 0.001 2, one in counts 13 202), scientific outside 0.001 to 10 million.
  forceNumber(x)

func addFailing(curves: var seq[AnalysisCurve]; c: AnalysisCurve) =
  ## `c`, the stretches past a limit, when there is any.
  for y in c.ys:
    if not y.isNaN:
      curves.add c
      return

func phaseCurve(name: string; deg: seq[float64]; mode: PhaseShow): AnalysisCurve =
  ## A phase to the reference as `mode` shows it (`phaseshow`); Absolute keeps the signed
  ## value for the readout's brackets.
  let shown = shownPhase(deg, mode)
  result = AnalysisCurve(name: name, ys: shown.ys)
  if mode == psAbsolute: result.brackets = shown.signed

func forceUnit(u: AmplitudeUnit): string =
  if u == auForce: "N" elif u == auRecorded: "as recorded" else: $u

func gfUnit(u: AmplitudeUnit; sig: SignatureAsk; scaled: bool): string =
  ## The unit of a recorded ground force: newtons from the user's scale, else what a signature
  ## file's trace is in (counts, pound-counts), else as recorded.
  if scaled: "N"
  elif sig.given: (if sig.isDat: "counts" else: "pound-counts")
  else: forceUnit(u)

func weightedUnit(u: AmplitudeUnit): string =
  ## The unit of the weighted sum of the masses: the masses are in kg, the
  ## traces as recorded (counts) unless calibrated.
  if u == auForce: "N" elif u == auRecorded: "kg × as recorded" else: "kg × " & $u

func windowPeriods(p: TrackParams; f: float64): int =
  ## The periods of the tracker's window at reference frequency `f`: `cycles`, or where
  ## those are shorter than `minWindowMs` the smallest even number that reaches it.
  result = p.cycles
  let need = p.minWindowMs * f / 1000
  if float64(result) / f * 1000 < p.minWindowMs: result = 2 * int(ceil(need / 2))

func shortEndMs(track: SweepTrack; p: TrackParams; counts: openArray[int];
    at: array[VibRole, int]; dtMs: float64; cols: int): float64 =
  ## The last point (ms) of the reference's track whose window lies inside the shortest
  ## of the signal rows, when one is shorter than the reference (or than the longest row);
  ## NaN when none is, or no point does.
  result = NaN
  var shortest = cols
  for role in [vsGroundForce, vsMass, vsBaseplate]:
    if at[role] >= 0: shortest = min(shortest, counts[at[role]])
  if shortest < cols and shortest > 0:
    let last = float64(shortest - 1) * dtMs
    for m in countdown(track.len - 1, 0):
      let f = track.referenceHz[m]
      if result.isNaN and not f.isNaN and f > 0 and
          track.timeMs[m] + 500.0 * float64(windowPeriods(p, f)) / f <= last:
        result = track.timeMs[m]

func levelAtMs(x: openArray[float32]; dtMs, level: float64;
    fromEnd: bool): tuple[ms: float64; rose: bool] =
  ## Where the envelope of `x` first reaches `level` (from its start, or from its end with
  ## `fromEnd`), in ms: read on the crests of `|x|` (one each half period), between the last
  ## crest below `level` and the first at it or above, so that a slow start is not late by a
  ## half period. When no crest comes before, it rose from nothing within a half period (a
  ## sweep from the record's first sample, or after exact zeros): its first sample that is not
  ## zero, `rose` true. NaN when no crest reaches it.
  result = (NaN, false)
  var (prevAt, prevV) = (-1, 0.0)
  for k in 1 ..< x.len - 1:
    let i = if fromEnd: x.len - 1 - k else: k
    let v = abs(float64(x[i]))
    if v > 0 and v >= abs(float64(x[i - 1])) and v >= abs(float64(x[i + 1])):
      if v >= level:
        if prevAt < 0:
          for q in 0 ..< x.len:
            let j = if fromEnd: x.len - 1 - q else: q
            if x[j] != 0: return (float64(j) * dtMs, true)
        let f = (level - prevV) / (v - prevV)
        return ((float64(prevAt) + f * float64(i - prevAt)) * dtMs, false)
      (prevAt, prevV) = (i, v)

func sweepEnds(x: openArray[float32]; dtMs: float64): tuple[firstMs, lastMs, halfFromMs,
    halfToMs: float64; lastCut: bool] =
  ## The first and last samples (ms) of the sweep in `x`: where its envelope leaves zero, read
  ## where it crosses `SweepEndDb` below its peak and half the peak, and taken on through the
  ## rest of a cos² taper (that level lies a share of the taper in, half the peak half of it);
  ## a sweep that rises to that level from nothing within a half period starts there. With
  ## the half-peak crossings (`halfFromMs .. halfToMs`), the part of the sweep well above
  ## the noise. NaN without both levels. `lastCut`: the envelope is still at that level at
  ## the last sample that is not zero (the sweep stops there with no taper, or `x` does).
  result = (NaN, NaN, NaN, NaN, false)
  var peak = 0.0
  for v in x: peak = max(peak, abs(float64(v)))
  if not (peak > 0): return
  let low = pow(10.0, -abs(SweepEndDb) / 20)
  let share = 2 / PI * arcsin(sqrt(low)) # of the taper, at `low`
  for fromEnd in [false, true]:
    let a = levelAtMs(x, dtMs, low * peak, fromEnd)
    let b = levelAtMs(x, dtMs, 0.5 * peak, fromEnd)
    if not (a.ms.isNaN or b.ms.isNaN):
      let taper = if a.rose: 0.0 else: abs(b.ms - a.ms) / (0.5 - share)
      if fromEnd:
        (result.lastMs, result.halfToMs, result.lastCut) = (a.ms + share * taper, b.ms, a.rose)
      else: (result.firstMs, result.halfFromMs) = (a.ms - share * taper, b.ms)

func phaseLine(x, h: openArray[float32]; lo, hi: int;
    dtMs: float64): tuple[hz, rate: float64] =
  ## The frequency (Hz) at sample `lo` and its rate (Hz per ms) of the least-squares
  ## quadratic through the unwrapped phase of the analytic signal `x + i·h` over samples
  ## `lo .. hi`: the sweep's frequency there, averaged over the span, as a tracked point's
  ## instantaneous frequency (one sample's, ±7 Hz with 20 % noise on an 8 Hz pilot) is not.
  var (s0, s1, s2, s3, s4, t0, t1, t2) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
  let mid = 0.5 * float64(lo + hi)
  var psi = 0.0
  for j in lo .. hi:
    if j > lo:
      # arg(z_j · conj(z_{j-1})): one sample's step, never a 2π jump
      let (a, b) = (float64(x[j]), float64(h[j]))
      let (c, d) = (float64(x[j - 1]), float64(h[j - 1]))
      psi += arctan2(b * c - a * d, a * c + b * d)
    let tau = (float64(j) - mid) * dtMs / 1000
    s0 += 1
    s1 += tau
    s2 += tau * tau
    s3 += tau * tau * tau
    s4 += tau * tau * tau * tau
    t0 += psi
    t1 += psi * tau
    t2 += psi * tau * tau
  # psi = c0 + c1·τ + c2·τ²: the normal equations, by Cramer's rule
  func det(a, b, c, d, e, f, g, k, l: float64): float64 =
    a * (e * l - f * k) - b * (d * l - f * g) + c * (d * k - e * g)
  let dd = det(s0, s1, s2, s1, s2, s3, s2, s3, s4)
  if dd == 0 or dd.isNaN: return (NaN, NaN)
  let c1 = det(s0, t0, s2, s1, t1, s3, s2, t2, s4) / dd
  let c2 = det(s0, s1, t0, s1, s2, t1, s2, s3, t2) / dd
  let tauLo = (float64(lo) - mid) * dtMs / 1000
  ((c1 + 2 * c2 * tauLo) / (2 * PI), 2 * c2 / (2 * PI) / 1000)

proc sweepShape*(t: SweepTrack; x: openArray[float32]; dtMs: float64): SweepShape =
  ## The sweep of the reference `x` (at `dtMs`) whose own track `t` is: its first and last
  ## samples (`sweepEnds`), the frequencies there (`phaseLine` over `FitMs` from each
  ## half-peak crossing inwards, taken on to them), and its length.
  result = SweepShape(startHz: NaN, endHz: NaN, lengthMs: NaN, startStepHz: NaN,
    endStepHz: NaN, stepMs: NaN, firstMs: NaN, lastMs: NaN)
  let e = t.extent
  if e.startMs.isNaN or e.endMs.isNaN:
    result.why = "its envelope is nowhere within " & $TrackParams().minReferenceDb &
      " dB of its peak"
    return
  var tracked = 0
  for f in t.referenceHz:
    if not f.isNaN and f > 0: inc tracked
  if tracked < 3:
    result.why = "too few points of it could be tracked"
    return
  let ends = sweepEnds(x, dtMs)
  if ends.firstMs.isNaN or ends.lastMs.isNaN:
    result.why = "its envelope does not rise to half its peak"
    return
  var h = newSeq[float32](x.len)
  try:
    let hp = initHilbertPlan(float32, x.len)
    var ws = initWorkspace()
    ws.reserve(hp.workspaceSize)
    hp.hilbertInto(x, h, ws)
  except ValueError as err:
    result.why = err.msg
    return
  let (a, b) = (int(round(ends.halfFromMs / dtMs)), int(round(ends.halfToMs / dtMs)))
  let span = int(round(FitMs / dtMs))
  if b - a < 2:
    result.why = "its envelope does not rise to half its peak"
    return
  let head = phaseLine(x, h, a, min(b, a + span), dtMs)
  let tailLo = max(a, b - span)
  let tail = phaseLine(x, h, tailLo, b, dtMs)
  result.stepMs = if t.len > 1: t.timeMs[1] - t.timeMs[0] else: TrackParams().stepMs
  result.startHz = head.hz - head.rate * (float64(a) * dtMs - ends.firstMs)
  result.endHz = tail.hz + tail.rate * (ends.lastMs - float64(tailLo) * dtMs)
  result.lengthMs = ends.lastMs - ends.firstMs
  (result.firstMs, result.lastMs, result.lastCut) = (ends.firstMs, ends.lastMs, ends.lastCut)
  result.startStepHz = abs(head.rate) * result.stepMs
  result.endStepHz = abs(tail.rate) * result.stepMs
  if result.startHz.isNaN or result.endHz.isNaN or result.lengthMs.isNaN:
    # (a NaN compares as no difference: never the same sweep unread)
    result.why = "its frequency could not be read off its phase"

proc ownShape(x: openArray[float32]; dtMs: float64): SweepShape =
  ## The sweep of `x` tracked as a reference of its own (`sweepShape`): the stored reference
  ## as stored, before it is moved to a recorded pilot.
  try:
    let tp = initSweepTrackPlan(float32, TrackParams(harmonics: 1), dtMs, x.len)
    var ws = initWorkspace()
    ws.reserve(tp.workspaceSize)
    var r = initSweepReference(tp)
    tp.referenceInto(x, r, ws)
    var t = initSweepTrack(tp)
    tp.trackInto(x, r, t, ws)
    result = sweepShape(t, x, dtMs)
  except ValueError as e:
    result = SweepShape(startHz: NaN, endHz: NaN, lengthMs: NaN, startStepHz: NaN,
      endStepHz: NaN, stepMs: NaN, firstMs: NaN, lastMs: NaN, why: e.msg)

func gapText(ms: float64): string =
  ## A gap between two sweeps' (or a sweep's and a trace's) ends for a sentence: in ms below
  ## a tenth of a second ("30 ms", where "0.0 s" would hide it), else in seconds ("2.0 s").
  if round(ms) < 100: plain(round(ms), 0) & " ms" else: seconds(ms)

func shapeWords(s: SweepShape; hzDigits, sDigits: int): string =
  plain(s.startHz, hzDigits) & "-" & plain(s.endHz, hzDigits) & " Hz in " &
    formatFloat(s.lengthMs / 1000, ffDecimal, sDigits) & " s"

func againstOwn*(aux: bool): string =
  ## A phase line's words against the reference the record holds.
  if aux: AgainstAux else: AgainstFile

func ownLineName*(aux: bool): string =
  ## The frequency plot's line of the reference the record holds.
  if aux: AuxRefName else: FileRefName

func offs(plan, pilot: SweepShape): tuple[length, start, stop: bool] =
  ## Which of the two read sweeps' length, start and end frequency differ beyond the
  ## tolerances (`sweepDifference`).
  let step = max(plan.stepMs, pilot.stepMs)
  let hzFloor = max(SweepHzFloor, SweepBandShare * abs(plan.endHz - plan.startHz))
  (abs(plan.lengthMs - pilot.lengthMs) > max([SweepTimeSteps * step,
    SweepLengthShare * plan.lengthMs, SweepLengthFloorMs]),
    abs(plan.startHz - pilot.startHz) >
      max(SweepHzSteps * max(plan.startStepHz, pilot.startStepHz), hzFloor),
    abs(plan.endHz - pilot.endHz) >
      max(SweepHzSteps * max(plan.endStepHz, pilot.endStepHz), hzFloor))

func sweepDifference*(plan, pilot: SweepShape; aux = false): tuple[same: bool; words, readAs,
    planIs, pilotIs: string] =
  ## Whether the recorded pilot's sweep `pilot` is the stored reference's `plan`: the same
  ## start and end frequencies (within `SweepHzSteps` of a step's change, `SweepHzFloor` and
  ## `SweepBandShare` of the band, whichever is the most) and length (within one tracked
  ## step, `SweepLengthShare` and `SweepLengthFloorMs`, the most of them). When not, both
  ## sweeps in words, each number with the decimals that tell the two apart (`words`: "the
  ## project reference sweeps 8-80 Hz in 12.0 s; the recorded pilot sweeps 8-80 Hz in 10.0 s";
  ## `readAs`, for a note: "sweeps read as 8-80 Hz in 12.0 s (the project reference) and 8-80
  ## Hz in 10.0 s (the recorded pilot)"; `planIs` and `pilotIs` each alone, "8-80 Hz in
  ## 12.0 s"); when either cannot be read, "sweeps not compared" and why, never the same.
  if plan.why.len > 0:
    return (false, "sweeps not compared: the project's reference's sweep cannot be read (" &
      plan.why & ")", "", "", "")
  if pilot.why.len > 0:
    return (false, "sweeps not compared: " & refWords(aux) & "'s sweep cannot be read (" &
      pilot.why & ")", "", "", "")
  let (lengthOff, startOff, endOff) = offs(plan, pilot)
  if not (lengthOff or startOff or endOff):
    return (true, "", "", "", "")
  var hzDigits = 1
  while hzDigits < 3 and ((startOff and plain(plan.startHz, hzDigits) ==
      plain(pilot.startHz, hzDigits)) or (endOff and plain(plan.endHz, hzDigits) ==
      plain(pilot.endHz, hzDigits))):
    inc hzDigits
  var sDigits = 1
  while sDigits < 3 and lengthOff and formatFloat(plan.lengthMs / 1000, ffDecimal, sDigits) ==
      formatFloat(pilot.lengthMs / 1000, ffDecimal, sDigits):
    inc sDigits
  let (a, b) = (shapeWords(plan, hzDigits, sDigits), shapeWords(pilot, hzDigits, sDigits))
  (false, "the project's reference sweeps " & a & "; " & refWords(aux) & " sweeps " & b,
    "sweeps read as " & a & " (the project's reference) and " & b & " (" & refWords(aux) & ")",
    a, b)

func sweepFails*(plan, pilot: SweepShape; traceEndMs: float64): bool =
  ## Whether the recorded pilot's sweep `pilot` is another sweep than the plan's `plan`, as a
  ## failing plan check is, whatever its phase where the two overlap: both read, and the
  ## length or an end frequency beyond the tolerances of `sweepDifference`. An end read
  ## outside the traces is no reading of the sweep's, and is not compared (nor the length):
  ## the pilot's end where its envelope is still up within one step of `traceEndMs` (the
  ## traces' end, the shortest of the pilot and the force traces: they stop while the sweep
  ## runs; a sweep that stops with no taper before them is read), or its start taken on to
  ## before the row's first sample (a taper that is not cos²). An unread sweep never fails.
  if plan.why.len > 0 or pilot.why.len > 0: return false
  let tol = SweepTimeSteps * max(plan.stepMs, pilot.stepMs)
  let startRead = pilot.firstMs >= -tol
  let endRead = not (pilot.lastCut and pilot.lastMs >= traceEndMs - tol)
  let (lengthOff, startOff, endOff) = offs(plan, pilot)
  (startOff and startRead) or (endOff and endRead) or (lengthOff and startRead and endRead)

type
  PilotPlan* = object
    ## The stored reference and the recorded pilot, as samples, for `pilotMatchesPlan`.
    plan*, pilot*: seq[float32]
    planDtMs*, pilotDtMs*: float64
    fromMs*: float64 = NaN
      ## the reference's start, ms; NaN: its own samples from time 0
    toMs*: float64 = NaN
      ## the time of its last sample; NaN: its own length
    shiftMs*: float64 = NaN
      ## not used for the comparison: the delay is measured (`alignStored`)
    limitPct*: float64 = SweepMatchPct
      ## the difference, % of the signal; not above zero: `SweepMatchPct`
    delayLimitSamples*: float64 = SweepDelaySamples
      ## the largest late or early start that is matched, in samples. 0 accepts none.
      ## Not a number, or negative: `SweepDelaySamples`
    planWhere*, pilotWhere*: string
    aux*: bool ## the words say "the aux reference", not "the recorded reference"

  PilotPlanResult* = object
    ## What `pilotMatchesPlan` found. `same` is false when the count, the rate, the delay
    ## or the difference fails. `judged` is false when lining up leaves fewer than half
    ## the samples. The row shows `measuredText` against `boundText`.
    same*, opposite*: bool
    judged*: bool = true
    delayFails*, diffFails*: bool
    words*: string
    measured*, bound*: float64 = NaN
    measuredText*, boundText*: string
    delayMs*: float64 = NaN
    delaySamples*: float64 = NaN
    leftOut*: int

func whoOf(where, fallback: string): string =
  if where.len > 0: where else: fallback

func groupedCount(n: int): string =
  insertSep($n, ' ')

func rateSaid(dtMs: float64): string =
  if dtMs > 0 and dtMs < Inf: plain(dtMs, 3) & " ms" else: "no sample interval"

func missed(words, measured, bound: string; measuredN, boundN: float64): PilotPlanResult =
  PilotPlanResult(words: words, measuredText: measured, boundText: bound, measured: measuredN,
    bound: boundN)

func rmsOf(ys: openArray[float64]): float64 =
  var (s, n) = (0.0, 0)
  for y in ys:
    if not y.isNaN:
      s += y * y
      inc n
  if n == 0: NaN else: sqrt(s / float64(n))

func phaseMeanOf(ys: openArray[float64]): float64 =
  var (s, n) = (0.0, 0)
  for y in ys:
    if not y.isNaN:
      s += abs(y)
      inc n
  if n == 0: NaN else: s / float64(n)

func spanOf(ask: PilotPlan): tuple[fromMs, toMs: float64] =
  ## The reference's time range: the one passed, else its own samples from time 0.
  if ask.fromMs == ask.fromMs and ask.toMs == ask.toMs and ask.toMs >= 0:
    return (ask.fromMs, ask.toMs)
  let dt = ask.planDtMs
  if ask.plan.len == 0 or not (dt > 0 and dt < Inf): return (0.0, -1.0)
  (0.0, float64(ask.plan.len - 1) * dt)

type
  SweepAlign = object
    ## What `alignedSweep` compared: the samples, the delay the correlation found (`NaN`
    ## when the two were not compared), and the row's result.
    plan, pilot: seq[float32]
    delayMs: float64
    found: PilotPlanResult

proc countMiss(need, got: int; planWhere, pilotWhere: string; aux: bool): PilotPlanResult =
  let why = if got < need:
      "the project's reference has " & groupedCount(need) & " samples (" & planWhere &
        "); " & refWords(aux) & " ends before it, with " & groupedCount(got) &
        " samples in that range (" & pilotWhere & ")"
    else:
      "the project's reference has " & groupedCount(need) & " samples (" & planWhere &
        "); " & refWords(aux) & " cut to the same range has " & groupedCount(got) &
        " samples (" & pilotWhere & ")"
  missed(why, groupedCount(got) & " samples", groupedCount(need) & " samples",
    float64(got), float64(need))

func silent(ys: openArray[float32]): bool =
  for y in ys:
    if y != 0: return false
  true

func msSaid(ms: float64): string =
  ## Enough decimals that a delay that is not zero is not written "0".
  delayMsText(ms)

func sampleWord(n: string): string =
  if n == "1": "sample" else: "samples"

func delaySentence(ms: float64; aux: bool): string =
  refWords(aux) & " is " & msSaid(ms) & " ms " &
    (if ms > 0: "later" else: "earlier") & " than the project's reference"

func delaySaid(ms: float64; aux: bool): string =
  ## The delay words, said only between the same sweep. 0 is "the delay is 0", not "earlier".
  if ms == 0: "the delay is 0" else: delaySentence(ms, aux)

func announce(words: string; ms: float64; over: bool): string =
  ## The row words with the late or early start first when `over`, and the lining-up note
  ## once when the delay is not zero.
  var parts: seq[string] = @[]
  let lead = if over: startedLate(ms) else: ""
  if lead.len > 0: parts.add lead
  if words.len > 0: parts.add words
  let note = liningBy(ms)
  if note.len > 0 and note notin words: parts.add note
  parts.join("; ")

func samplesSaid(n: float64): string =
  ## Enough decimals that a delay that is not zero is not written "0".
  if n == 0: return "0"
  var digits = 1
  while digits < 4 and plain(abs(n), digits) == "0": inc digits
  plain(abs(n), digits)

func delayOverWords(samples, limit: float64): string =
  let (a, b) = (samplesSaid(samples), samplesSaid(limit))
  "the delay is " & a & " " & sampleWord(a) & " (limit " & b & " " & sampleWord(b) & ")"

func leftOutWords(n: int; later: bool): string =
  let where = if later: "end" else: "start"
  if n == 1: "1 sample at the " & where & " is left out"
  else: $n & " samples at the " & where & " are left out"

proc overlapDiff(plan, pilot: openArray[float32]; dt: float64; aux: bool):
    tuple[share, phase: float64; reversed: bool; why: string] =
  ## The RMS-matched difference of two already lined-up traces, % of the signal.
  ## Polarity is named, never flipped. `why` when the difference cannot be read.
  result = (NaN, NaN, false, "")
  var pic: ComparePicture
  try:
    pic = pictureOf(
      CompareSlot(filled: true, dtMs: dt, t0Ms: 0, samples: @plan, trace: 1),
      CompareSlot(filled: true, dtMs: dt, t0Ms: 0, samples: @pilot, trace: 1),
      CompareOptions(difference: true, matchRms: true))
  except CatchableError as e:
    return (NaN, NaN, false, "sweeps not compared: " & e.msg)
  if pic.difference.ys.len == 0 or not pic.table.available:
    let why = if pic.refusal.len > 0: pic.refusal
              elif pic.table.whyNot.len > 0: pic.table.whyNot
              else: "the difference could not be read"
    return (NaN, NaN, false, "sweeps not compared: " & why)
  if "no RMS" in pic.alignNote:
    return (NaN, NaN, false, "the delay between " & refWords(aux) & " and the project's " &
      "reference cannot be measured (one side has no amplitude)")
  let sig = rmsOf(pic.signalA.ys)
  let diff = rmsOf(pic.difference.ys)
  result.share = if sig > 0: 100 * diff / sig elif diff == 0: 0.0 else: Inf
  result.reversed = pic.table.polarity == "reversed" and pic.table.peak <= -0.99
  result.phase = phaseMeanOf(pic.phase.ys)

func rangeWords(ms: float64): string =
  ## The search, for a sentence: a whole number of seconds as "2 s", else milliseconds.
  let whole = round(ms)
  if whole >= 1000 and abs(whole - round(whole / 1000) * 1000) < 0.5:
    plain(whole / 1000, 0) & " s"
  else: plain(whole, 0) & " ms"

func noClearMatchWords*(rangeMs: float64; aux = false): string =
  ## A delay is said only when it was measured, and always then, including 0. A match under
  ## `NoClearMatch`, or a peak at
  ## an end of the lags, is not one: the record fails in this one sentence, and nothing else
  ## is said against the project's reference.
  refWords(aux) & " does not match the project's reference within " &
    rangeWords(rangeMs) & ": the sweep did not start at the planned time, or it is not " &
    "the planned sweep"

proc linedByDelay(plan, pilot: openArray[float32]; dt, limit, delayLimit: float64;
    aux: bool): PilotPlanResult =
  ## The recorded reference lined up with the project's reference by the delay
  ## `alignStored` measures, then the RMS-matched difference of the overlap. The delay
  ## is said only when the sweeps are the same. When the difference is over the limit, or
  ## the polarity is reversed, it is measured and not said: not earlier or later, not
  ## samples left out, not "the delay is". A match under `NoClearMatch`, or a peak at an
  ## edge of the search, is not a delay: the row says there is no clear match and fails
  ## for that reason, and a sidelobe is never named as the delay. Samples shifted in at
  ## an end are left out of the comparison. Neither trace is altered.
  if silent(plan) or silent(pilot):
    var none = missed("the delay between " & refWords(aux) & " and the project's reference " &
      "cannot be measured (one side has no amplitude)", "–", "–", NaN, NaN)
    none.delayFails = true
    return none
  let al = alignStored(pilot, plan, dt)
  if not delayMeasured(al):
    var none = missed(noClearMatchWords(searchRangeMs(dt, max(plan.len, pilot.len)), aux),
      "–", "–", NaN, NaN)
    none.delayFails = true
    return none
  # below what the measurement resolves: said and judged as 0, before any sample is dropped
  let rawSamples = if abs(al.shiftMs) < 1e-12: 0.0 else: al.shiftMs / dt
  let below = abs(rawSamples) < DelayResolutionSamples
  let shiftSamples = if below: 0.0 else: rawSamples
  let shiftMs = if below: 0.0 else: al.shiftMs
  let drop = if shiftSamples == 0: 0 else: int(ceil(abs(shiftSamples)))
  let n = plan.len
  let left = n - drop
  result.judged = true
  result.delayMs = shiftMs
  result.delaySamples = shiftSamples
  result.leftOut = drop
  if left * 2 < n:
    result.judged = false
    result.words = "cannot be judged: lining up by the measured delay leaves " & $left &
      " samples, fewer than half of " & $n
    return
  var lined = newSeq[float32](n)
  sincInto(pilot, lined, 0, shiftSamples)
  let (lo, hi) = if shiftSamples >= 0: (0, n - drop) else: (drop, n)
  let compared = overlapDiff(plan[lo ..< hi], lined[lo ..< hi], dt, aux)
  if compared.why.len > 0:
    var bad = missed(compared.why, "–", "≤ " & plain(limit, 1) & " %", NaN, limit)
    bad.delayMs = shiftMs
    bad.delaySamples = shiftSamples
    bad.leftOut = drop
    if "cannot be measured" in compared.why: bad.delayFails = true
    return bad
  let over = compared.share > limit
  let delayOver = abs(shiftSamples) > delayLimit
  let differ = over or compared.reversed
  var parts: seq[string] = @[]
  if compared.reversed: parts.add "opposite polarity"
  # a different sweep is not a start time: the delay is measured, not said
  if not differ:
    parts.add delaySaid(shiftMs, aux)
    if drop > 0: parts.add leftOutWords(drop, shiftSamples >= 0)
    if delayOver: parts.add delayOverWords(shiftSamples, delayLimit)
  if over or compared.reversed:
    parts.add "the difference is " & plain(compared.share, 1) & " % of the signal (limit " &
      plain(limit, 1) & " %)"
  if (over or compared.reversed) and compared.phase == compared.phase and compared.phase <= 180:
    parts.add "the phase differs by " & plain(compared.phase, 0) & "° across the band"
  result.opposite = compared.reversed
  result.words = parts.join("; ")
  # the delay fails only between the same sweep; a difference is not a start time
  result.delayFails = delayOver and not differ
  result.diffFails = differ
  result.same = not (over or delayOver or compared.reversed)
  if over or compared.reversed:
    result.measured = compared.share
    result.bound = limit
    result.measuredText = plain(compared.share, 1) & " %"
    result.boundText = "≤ " & plain(limit, 1) & " %"
  elif delayOver:
    result.measured = abs(shiftSamples)
    result.bound = delayLimit
    let (a, b) = (samplesSaid(shiftSamples), samplesSaid(delayLimit))
    result.measuredText = a & " " & sampleWord(a)
    result.boundText = b & " " & sampleWord(b)
  else:
    result.measured = compared.share
    result.bound = limit

proc alignedSweep(ask: PilotPlan; limit, delayLimit: float64; planWhere,
    pilotWhere: string): SweepAlign =
  ## The samples the same-sweep check compares. The recorded reference is cut to the
  ## project's reference's time range (`spanOf`); that count is exact. The delay is the
  ## one `alignStored` measures, fractions of a sample included, and the comparison is
  ## of the overlap after that lining up.
  let (fromMs, toMs) = spanOf(ask)
  result.plan = ask.plan
  result.delayMs = NaN
  if toMs < 0: result.pilot = newSeq[float32]()
  else: result.pilot = cutSamples(ask.pilot, ask.pilotDtMs * 1000, fromMs, toMs)
  let (need, got) = (result.plan.len, result.pilot.len)
  if got != need:
    result.found = countMiss(need, got, planWhere, pilotWhere, ask.aux)
    return
  if need == 0:
    result.found = missed("the project's reference has no sample in the range (" & planWhere & ")",
      "0 samples", "–", 0, NaN)
    return
  result.found = linedByDelay(result.plan, result.pilot, ask.planDtMs, limit, delayLimit, ask.aux)
  result.delayMs = result.found.delayMs

proc pilotMatchesPlan*(ask: PilotPlan): PilotPlanResult =
  ## Whether the recorded reference is the project's reference: cut to the reference's time
  ## range, the same sample count and sample rate, and, only then, lined up by the delay
  ## the program measures and nearly the same signal (`pictureOf`, amplitudes matched,
  ## polarity not flipped). The delay is always said when it was measured (a match of at least
  ## `NoClearMatch`, the peak inside the search); otherwise the row says there is no clear
  ## match within the search range and fails for that reason. The difference is the RMS of
  ## what remains divided by the RMS of the reference, in percent, at most `ask.limitPct`
  ## (`SweepMatchPct` when that is not above zero). The delay fails only above
  ## `ask.delayLimitSamples` (0 accepts none; `SweepDelaySamples` when that is not a number or
  ## is negative), and only when the sweeps are the same: a difference over the limit is not
  ## a start time, so the delay is said and is not a failure. A count or a
  ## rate that differs is said with both files; a recorded reference that ends before the
  ## project's is a difference, not "not compared".
  let planWhere = whoOf(ask.planWhere, "the project's reference")
  let pilotWhere = whoOf(ask.pilotWhere, refWords(ask.aux))
  let limit = if ask.limitPct > 0 and ask.limitPct < Inf: ask.limitPct else: SweepMatchPct
  let delayLimit = if ask.delayLimitSamples >= 0 and ask.delayLimitSamples < Inf:
      ask.delayLimitSamples else: SweepDelaySamples
  if ask.plan.len == 0:
    return missed("the project's reference has no sample (" & planWhere & ")", "0 samples", "–",
      0, NaN)
  let (planDt, pilotDt) = (ask.planDtMs, ask.pilotDtMs)
  if not (planDt > 0 and pilotDt > 0 and abs(planDt - pilotDt) <= 1e-9 * max(planDt, pilotDt)):
    return missed("the project's reference is sampled every " & rateSaid(planDt) & " (" &
      planWhere & "); " & refWords(ask.aux) & " every " & rateSaid(pilotDt) & " (" & pilotWhere & ")",
      rateSaid(pilotDt), rateSaid(planDt), pilotDt, planDt)
  alignedSweep(ask, limit, delayLimit, planWhere, pilotWhere).found

func unusable(r: TopReading; chordHz, nyquistHz: float64): string =
  ## Why a reading is not made the band's edge ("" when it is): the median of the estimates that fit stands in.
  if r.hz >= nyquistHz: "it lies at or above half the sampling rate"
  elif not chordHz.isNaN and r.hz < 0.995 * chordHz:
    "it lies below the largest frequency Ref shows"
  elif r.uncertaintyHz > 0.05 * r.hz: "it is uncertain by more than 5 %"
  else: ""

func lineTopHz(track: SweepTrack; e: SweepExtent): float64 =
  ## The top frequency of the line through the reference's frequency track over the flat part
  ## (f or ln f against time, whichever fits better), taken to the sweep's measured end with a
  ## cosine-squared taper's share added (the estimate before `readTop`, unrounded). NaN without
  ## a sweep or enough points.
  result = NaN
  if e.startMs.isNaN or e.endMs.isNaN or e.flatStartMs.isNaN or e.flatEndMs.isNaN: return
  var ts, fs: seq[float64] = @[]
  for m in 0 ..< track.len:
    let (t, f) = (track.timeMs[m], track.referenceHz[m])
    if not f.isNaN and f > 0 and t >= e.flatStartMs and t <= e.flatEndMs:
      ts.add t / 1000
      fs.add f
  if ts.len < 20: return
  func line(xs, ys: seq[float64]): (float64, float64) =
    ## least squares: intercept and slope
    var (sx, sy, sxx, sxy) = (0.0, 0.0, 0.0, 0.0)
    for i in 0 ..< xs.len:
      sx += xs[i]
      sy += ys[i]
      sxx += xs[i] * xs[i]
      sxy += xs[i] * ys[i]
    let n = float64(xs.len)
    let d = n * sxx - sx * sx
    if d == 0: return (sy / n, 0.0)
    let b = (n * sxy - sx * sy) / d
    ((sy - b * sx) / n, b)
  let lf = fs.mapIt(ln(it))
  let (a1, b1) = line(ts, fs)
  let (a2, b2) = line(ts, lf)
  var (e1, e2) = (0.0, 0.0)
  for i in 0 ..< ts.len:
    e1 += (a1 + b1 * ts[i] - fs[i]) ^ 2
    e2 += (exp(a2 + b2 * ts[i]) - fs[i]) ^ 2
  let rising = fs[^1] > fs[0]
  # the sweep's envelope is measured down to `minReferenceDb` below its peak: a cos² taper
  # goes on a little past that point (this fraction of its length, of the rest of it)
  let share = 2 / PI * arcsin(sqrt(pow(10.0, -abs(TrackParams().minReferenceDb) / 20)))
  let more = share / (1 - share)
  func predict(t: float64): float64 =
    if e1 <= e2: a1 + b1 * t else: exp(a2 + b2 * t)
  # the sweep's end: the stretch of the track beyond the flat part that keeps to the line (a
  # window's frequency within 1 % of it), a window longer at most; noise or a transient after
  # the sweep (or before a sweep that falls) lies beyond it and stretches no taper
  let (p0, flatStart, flatEnd) = (TrackParams(), e.flatStartMs, e.flatEndMs)
  var edge = if rising: flatEnd else: flatStart
  var lost = false # the line is lost (not just the end of the measured points)
  for k in 0 ..< track.len:
    let m = if rising: k else: track.len - 1 - k
    let (t, f) = (track.timeMs[m], track.referenceHz[m])
    if not ((rising and t <= flatEnd) or (not rising and t >= flatStart)):
      if (rising and t > e.endMs) or (not rising and t < e.startMs): break
      if f.isNaN: break
      if abs(f - predict(t / 1000)) > 0.01 * f:
        lost = true
        break
      edge = t
  let endHz = max(1.0, if rising: fs[^1] else: fs[0])
  let slack = 500.0 * float64(windowPeriods(p0, endHz)) / endHz
  # the measured points end a half window short of the sweep's own end: the sweep's end is
  # then known (`endMs`); where they stop for another reason the sweep ends about there
  # (a half window on where the line was lost: its taper is down in the noise)
  let toEnd = abs((if rising: e.endMs - edge else: edge - e.startMs) - slack)
  let clean = toEnd <= 0.25 * slack
  let reach = if lost: slack else: 0.0
  let endMs = if clean: e.endMs else: min(e.endMs, edge + reach)
  let startMs = if clean: e.startMs else: max(e.startMs, edge - reach)
  let at = (if rising: endMs + more * max(0.0, endMs - flatEnd)
    else: startMs - more * max(0.0, flatStart - startMs)) / 1000
  let est = if e1 <= e2: a1 + b1 * at else: exp(a2 + b2 * at)
  if not (est > 0 and est < Inf): return
  result = est

func plausible*(hz, chordHz, nyquistHz: float64): bool =
  ## a top frequency below half the sampling rate and not below the largest one measured
  hz > 0 and hz < nyquistHz and (chordHz.isNaN or hz >= 0.995 * chordHz)

func markedTopHz*(readHz, lineHz, libraryHz, chordHz, nyquistHz: float64): float64 =
  ## The band's edge when the reading is marked: the median of those of the reading, the line's
  ## top (`lineTopHz`) and the library's estimate that are plausible (two: their mean); NaN when
  ## none is.
  var c: seq[float64] = @[]
  for v in [readHz, lineHz, libraryHz]:
    if plausible(v, chordHz, nyquistHz): c.add v
  c.sort()
  if c.len == 0: NaN elif c.len == 2: 0.5 * (c[0] + c[1]) else: c[c.len div 2]

func roundedTop*(est: float64): float64 =
  ## `est` rounded to a whole hertz when it lies within 0.5 % of one (a designed 6 to 220 Hz
  ## sweep reads 220, not 220.4), else to a tenth.
  let whole = round(est)
  if abs(est - whole) <= 0.005 * est: whole else: round(est * 10) / 10

func ratesDiffer(planDt, recordDt: float64): bool =
  ## True when both intervals are lengths and they are not the same rate.
  planDt > 0 and recordDt > 0 and abs(planDt - recordDt) > 1e-9 * max(planDt, recordDt)

func dropJudged(note: string): string =
  ## `note` without the clauses that judge a sweep: where it was judged, the window, the peak.
  var kept: seq[string] = @[]
  for part in note.split("; "):
    let p = part.strip
    if p.startsWith("judged from ") or p.startsWith("verdict: windows") or
        p.startsWith("peak force "):
      continue
    if p.len > 0: kept.add part
  kept.join("; ")

func clearedStats(): QcStats =
  ## No window was judged against the project's reference: every figure is not a number.
  result.windowMs = NaN
  result.avgPhaseDeg = NaN
  result.peakPhaseDeg = NaN
  result.peakPhaseAtMs = NaN
  result.avgDistortionPct = NaN
  result.peakDistortionPct = NaN
  result.peakDistortionAtMs = NaN
  result.avgForce = NaN
  result.minForce = NaN
  result.minForceAtMs = NaN
  result.peakForce = NaN
  result.peakForceAtMs = NaN
  result.avgForcePct = NaN
  result.minForcePct = NaN
  result.peakForcePct = NaN
  result.fundamentalPeak = NaN
  result.fundamentalPeakPct = NaN

proc vibratorOf*(rows: openArray[seq[float32]]; names: openArray[string];
    at: array[VibRole, int]; dtMs: float64; p: AnalysisParams;
    recorded = -1; topHz = NaN; exactTopHz = NaN; forceNote = "";
    sig = SignatureAsk(); converterOrder = false; plan = PlanAsk()): AnalysisResult =
  ## The vibrator signature of the unit whose role `r` is row `at[r]` of
  ## `rows` (traces from their first sample at `dtMs`, named `names`; -1:
  ## the unit has none), with the masses, polarities, harmonics and limits
  ## of `p`: four plots against sweep time (five when the force generated from the
  ## masses has an axis of its own), and the table per signal. `recorded` (a
  ## row, -1: none): the unit's recorded pilot when the reference is another
  ## (the project's); it is measured against the reference as a signal of its own,
  ## "Ref (recorded)": a row in the table, a line in the phase and frequency plots.
  ## Distortion is the harmonics within a band whose edge is `topHz` (typed; NaN: none
  ## typed), else `exactTopHz` (a generated reference's end frequency; NaN: not generated),
  ## else the reference's own estimated top (`result.band` says which).
  ## `forceNote`, for a signature file, says that the ground force is in the file (a trace of
  ## its own) and no typed mass is applied: GF (M, B) is not formed, whatever the masses say.
  ## `sig` says what a signature file adds (its force scale, a 100 % force from the file, the
  ## controller's QC): the ground force's polarity is then reported, never changed, and the
  ## Automatic polarity is not honoured.
  ## `plan` says whether the reference is the project's stored one: the recorded pilot is
  ## then judged against it too (`judgePlan`, its samples compared, `pilotMatchesPlan`), else the
  ## verdict says it is judged against the file's own pilot (`withBasis`). The verdict says
  ## what of the reference sweep lies past the traces' end, and passes only on the part recorded.
  ## When that stored reference does not line up with the recorded one (`delayMeasured` false),
  ## the record fails in one sentence and nothing else is computed against the project's
  ## reference: the plots are of the recorded signals.
  result = AnalysisResult(view: avVibrator, dtMs: dtMs)
  if at[vsReference] notin 0 ..< rows.len:
    result.problem = "no Ref: give the trace that holds " & refWords(plan.aux) & " that role"
    return
  var cols = 0
  for r in rows: cols = max(cols, r.len)
  if cols < 2:
    result.problem = "the traces have no samples"
    return
  for role in VibRole:
    if at[role] >= rows.len: return AnalysisResult(view: avVibrator, dtMs: dtMs,
      problem: "the " & $role & " role's trace is not among the window's")
    if at[role] >= 0: inc result.used
  let withRecorded = recorded in 0 ..< rows.len and recorded != at[vsReference]
  if plan.stored and withRecorded:
    let storedSamples = if plan.storedRow.len > 0: plan.storedRow
      else: rows[at[vsReference]]
    let recordedSamples = rows[recorded]
    if not ratesDiffer(plan.planDtMs, dtMs) and recordedSamples.len >= 8 and
        storedSamples.len >= 8 and not silent(recordedSamples) and
        not silent(storedSamples) and dtMs > 0 and dtMs < Inf:
      if not delayMeasured(alignStored(recordedSamples, storedSamples, dtMs)):
        let sentence = noClearMatchWords(searchRangeMs(dtMs,
          max(recordedSamples.len, storedSamples.len)), plan.aux)
        var ownAt = at
        ownAt[vsReference] = recorded
        result = vibratorOf(rows, names, ownAt, dtMs, p, -1, topHz, NaN, forceNote, sig,
          converterOrder, PlanAsk(aux: plan.aux))
        result.problem = ""
        result.qc = QcReport(verdict: qvFail, line: "✗ FAIL: " & sentence, worst: -1,
          stats: clearedStats(), hundredPct: NaN, recordedPct: NaN,
          plan: PlanCheck(compared: true, verdict: qvFail, shiftMs: NaN, sweep: sentence,
            delayFails: true, aux: plan.aux))
        result.note = dropJudged(result.note)
        for i in 1 ..< result.table.len:
          for c in 3 ..< result.table[i].len: result.table[i][c] = "—"
        for row in result.controller.mitems: row.viewseg = "—"
        return
  var work = newSeq[float32](rows.len * cols)
  var keys = newSeq[TraceKeys](rows.len)
  var counts = newSeq[int](rows.len)
  for i, r in rows:
    keys[i] = initTraceKeys()
    counts[i] = r.len
    if r.len > 0: copyMem(addr work[i * cols], unsafeAddr r[0], r.len * sizeof(float32))
  let scaled = sig.given and at[vsGroundForce] >= 0 and sig.gfToN > 0 and sig.gfToN < Inf
  if scaled:
    # the user's force scale, for the display and the verdict: the samples in memory stay
    # raw, this copy is the analysis's
    for k in 0 ..< counts[at[vsGroundForce]]:
      work[at[vsGroundForce] * cols + k] = float32(float64(work[at[vsGroundForce] * cols + k]) *
        sig.gfToN)
  var unit = VibUnit()
  unit.rows = at
  let pair = at[vsMass] >= 0 and at[vsBaseplate] >= 0
  # The weights the ground force is made from M and B with: the typed masses (a SEG-Y: the
  # masses of the unit, or, for a converter's file, the weights its scaling divided by); a
  # signature file's own (a `.dat`'s two force channels are weighted already: 1 and 1; a
  # `.vib`'s are its header's), only when the user chose to make it (`JudgeOn`), and in the
  # force unit of the scale given
  let signature = forceNote.len > 0
  let made = p.roles.judge == joWeighted
  var (massR, massB) = (p.reactionMassKg, p.baseplateMassKg)
  if signature:
    (massR, massB) = if sig.given and made: (sig.madeReaction, sig.madeBaseplate)
      else: (NaN, NaN)
    if scaled:
      massR *= sig.gfToN
      massB *= sig.gfToN
  let masses = massR > 0 and massR < Inf and massB > 0 and massB < Inf
  let canMake = at[vsGroundForce] >= 0 and pair
  var said: seq[string] = @[]
  unit.polarity[vsGroundForce] = p.roles.groundForcePolarity
  if sig.given and unit.polarity[vsGroundForce] == poAutomatic:
    unit.polarity[vsGroundForce] = poAsRecorded # (a signature file's polarity is never decided for the user)
  var mb = p.roles.massPolarity
  if mb == poAutomatic and not (pair and masses):
    mb = poAsRecorded
    if forceNote.len == 0: said.add "M and B as recorded (their automatic polarity is decided from the force " &
      "they make: it needs both, and both masses)"
  if signature and made:
    # the ground force the user's polarity choice reverses is the one judged: a signature file's
    # made one takes it too (its M and B have no polarity of their own), so both choices agree
    mb = unit.polarity[vsGroundForce]
  unit.polarity[vsMass] = mb
  unit.polarity[vsBaseplate] = mb
  var results: seq[UnitSignature[float32]] = @[]
  var limits = VibLimits()
  var cutMs = NaN # the judged part ends here: the shortest trace's last measurable point
  var band = NaN
  var fitted = NaN # the top frequency read from the reference's samples
  var reading = TopReading(hz: NaN) # ... and how far to trust it
  var readWhy = "" # the sentence shown when that reading is not sure, or unusable
  var otherPhase = NaN # the made ground force's mean |phase| with the two weights the other way
  var pilotOwn: seq[UnitSignature[float32]] = @[] # the recorded pilot as a reference of its own
  try:
    if pair and masses:
      unit.reactionMass = mass(massR, muKilogram)
      unit.baseplateMass = mass(massB, muKilogram)
    let meta = initChunkMeta(rowsOf(keys, counts), dtMs)
    band = if topHz.isNaN: exactTopHz else: topHz
    func planFor(band: float64): SweepTrackPlan[float32] =
      initSweepTrackPlan(float32, TrackParams(harmonics: clamp(p.harmonics, 2, 16),
        thdHarmonics: thAllThatFit, harmonicBandHz: band, harmonicBandAuto: band.isNaN),
        dtMs, cols)
    var tp = planFor(band)
    var ws = initWorkspace()
    ws.reserve(vibratorWorkspace(tp))
    var units = @[unit]
    if withRecorded:
      units.add VibUnit(rows: [vsReference: at[vsReference], vsGroundForce: recorded,
        vsMass: -1, vsBaseplate: -1])
    var bandSet = not band.isNaN # typed, or a generated reference's own
    var cutLooked = false
    for pass in 0 .. 3:
      tp.analyzeVibrators(rowBlock(work, rows.len, cols), meta, units, limits,
          results, ws)
      if not bandSet:
        # no top frequency given: the reference's own, from its frequency track (the same
        # for every record), and the pass made again with it as the band's edge
        bandSet = true
        reading = readTop(rows[at[vsReference]], dtMs, results[0].tracks[vsReference],
          results[0].reference.extent)
        let (chord0, nyquist) = (largestChordHz(results[0].reference), 500.0 / dtMs)
        var edge = reading.hz
        let unfit = if reading.hz.isNaN: why(reading.why)
          else: unusable(reading, chord0, nyquist)
        if unfit.len > 0 or reading.uncertaintyHz > 0.03 * reading.hz:
          # a reading uncertain by more than 3 %, or unusable: the median of the plausible estimates
          edge = markedTopHz(reading.hz, lineTopHz(results[0].tracks[vsReference],
            results[0].reference.extent), topFrequencyHz(results[0].reference), chord0, nyquist)
        if unfit.len > 0:
          reading = TopReading(hz: NaN)
          readWhy = unfit
        else:
          readWhy = why(reading.why)
        if not edge.isNaN:
          let est = roundedTop(edge)
          (band, fitted) = (est, est)
          tp = planFor(band)
          ws.reserve(vibratorWorkspace(tp))
          continue
      if cutLooked: break
      cutLooked = true
      # a trace shorter than the reference ends the judged part: its zero-padded rest is no
      # measurement (a point whose window reaches past its last sample stays out)
      let cut = shortEndMs(results[0].tracks[vsReference], tp.params, counts, at, dtMs, cols)
      if cut.isNaN: break
      cutMs = cut
      limits.toMs = if limits.toMs.isNaN: cutMs else: min(limits.toMs, cutMs)
    if converterOrder and made and masses and pair and not signature:
      # the converter's two force channels are in one order: is the other order the better fit?
      var other = unit
      other.reactionMass = mass(massB, muKilogram)
      other.baseplateMass = mass(massR, muKilogram)
      var again: seq[UnitSignature[float32]] = @[]
      tp.analyzeVibrators(rowBlock(work, rows.len, cols), meta, @[other], limits, again, ws)
      if vsWeightedSum in again[0].signals:
        otherPhase = again[0].summaries[vsWeightedSum].meanAbsPhaseDeg
    if withRecorded:
      # the unit against the file's own reference trace: that trace's sweep, tracked as a
      # reference, to compare with the plan's, and the ground force against it (did the
      # vibrator do what its pilot said), measured the same way
      var mine = unit
      mine.rows[vsReference] = recorded
      tp.analyzeVibrators(rowBlock(work, rows.len, cols), meta, @[mine], limits, pilotOwn, ws)
  except ValueError as e:
    result.problem = e.msg
    return
  template u: untyped = results[0]
  let xs = u.tracks[vsReference].timeMs
  var measured = 0
  for f in u.tracks[vsReference].referenceHz:
    if not f.isNaN: inc measured
  if xs.len == 0 or u.reference.extent.startMs.isNaN or measured == 0:
    result.problem = names[at[vsReference]] & ", Ref, is not a sweep: no point " &
      "of it could be measured (" & (if u.reference.extent.startMs.isNaN: "its envelope " &
      "is nowhere within " & $TrackParams().minReferenceDb & " dB of its peak" else:
      "no frequency rises or falls through it: an impulse, a time break?") & ")"
    return
  let forces = [vsGroundForce, vsWeightedSum]
  let main = if vsGroundForce in u.signals: vsGroundForce else: vsWeightedSum
  # The verdict: statistics per window of the sweep, judged against the QC limits. The
  # judged part is the sweep less its tapers (or the skips of the point limits), to the
  # trace's end when it is shorter than the reference. With both ground forces the
  # choice is the user's (`roles.judge`); the recorded one is the default.
  let both = vsGroundForce in u.signals and vsWeightedSum in u.signals
  let judged = if both and made: vsWeightedSum else: main
  # a signature file's ground force made from M and B is in the unit of its recorded one (the
  # same sum), so it is judged against the same 100 % force
  let sameUnit = signature and judged == vsWeightedSum
  func madeUnit(): string =
    ## the unit of the ground force made from M and B: a signature file's is its recorded one's
    if signature: gfUnit(u.units[vsGroundForce], sig, scaled)
    else: weightedUnit(u.units[vsWeightedSum])
  result.canMake = canMake
  result.sameAsRecorded = sameUnit
  if made and not both and canMake:
    result.judgeWarning = if signature:
        "the file gives no weights to make the ground force from M and B with: the ground " &
        "force in the record is judged"
      else: "the ground force is made from M and B once both masses are typed (Masses): the " &
        "ground force in the record is judged until then"
  elif made and not canMake and vsGroundForce in u.signals:
    result.judgeWarning = "the ground force cannot be made from M and B: the file has no " &
      "trace for the M or the B role. The ground force in the record is judged"
  if not otherPhase.isNaN and vsWeightedSum in u.signals:
    let here = u.summaries[vsWeightedSum].meanAbsPhaseDeg
    if here - otherPhase > OrderMarginDeg:
      result.judgeWarning.add (if result.judgeWarning.len > 0: "; " else: "") &
        "the ground force made from M and B follows Ref better with the two " &
        "weights on the other traces (mean phase " & number(otherPhase, 1) & "° instead of " &
        number(here, 1) & "°): check which channel is the reaction mass's (Swap mass and " &
        "baseplate in Roles); nothing was swapped"
  if canMake and signature and sig.given:
    result.madeNote = if sig.isDat:
        "In this file the two force channels are already weighted: both choices give the " &
        "same ground force."
      else: "In this file the ground force is made from the two accelerations with the " &
        "header's weights: both choices give the same ground force."
  let judging = VibLimits(skipStartMs: limits.skipStartMs,
    skipEndMs: limits.skipEndMs,
    fromMs: limits.fromMs, toMs: limits.toMs)
  let span = u.reference.extent.judgedPart(judging)
  func statsOf(t: SweepTrack): WindowStats =
    try: windowStats(t, judging, p.qcWindowMs)
    except ValueError: windowStats(t, judging)
  let stats = statsOf(u.tracks[judged])
  # each signal has its own full scale (counts, or kg × counts)
  var hundredFor = if judged == vsWeightedSum and not sameUnit: p.forceHundredWeighted
    else: p.forceHundredPct
  var hundredFromFile = false
  if sig.given and (judged == vsGroundForce or sameUnit) and hundredFor > 0 and
      hundredFor < Inf:
    # a typed 100 % force keeps the unit it was typed in. It is converted only from this
    # file's own raw unit (counts of a .dat, pound-counts of a .vib) to newtons with the scale
    # now given; pound-counts are those of the accelerometer set they were typed on. Any
    # other mismatch is not applied, and said.
    let now = gfUnit(u.units[vsGroundForce], sig, scaled)
    let raw = if sig.isDat: "counts" else: "pound-counts"
    let typedIn = p.forceHundredUnit
    if typedIn == "pound-counts" and not sig.isDat and
        (not p.forceHundredSetKnown or p.forceHundredSet != p.accelSet):
      hundredFor = NaN
      if p.forceHundredSetKnown:
        result.hundredProblem = "typed in pound-counts of accelerometer set " &
          $p.forceHundredSet & "; the window now judges set " & $p.accelSet &
          " (another sensitivity): type it again"
      else:
        result.hundredProblem = "typed in pound-counts of an accelerometer set " &
          "this project does not record; the window now judges set " &
          $p.accelSet & " (another sensitivity): type it again"
    elif typedIn != now:
      if typedIn == raw and now == "N" and scaled: hundredFor *= sig.gfToN
      else:
        hundredFor = NaN
        result.hundredProblem = (if typedIn.len == 0: "typed with no unit" else: "typed in " &
          typedIn) & "; the axis is now in " & (if now == "N": "newtons" else: now) &
          ": type it again"
  let typedHundred = hundredFor > 0 and hundredFor < Inf
  let fileHundred = sig.hundredN > 0 and sig.hundredN < Inf
  # (a typed force not applied is said, and the file's own does not take its place unseen)
  if sig.given and (judged == vsGroundForce or sameUnit) and scaled and not typedHundred and
      fileHundred and
      result.hundredProblem.len == 0:
    (hundredFor, hundredFromFile) = (sig.hundredN, true)
    result.hundredWords = sig.hundredWords
  if sig.given and not typedHundred and not hundredFromFile and result.hundredProblem.len == 0:
    result.hundredHint = sig.hundredHint
  let judgedOn = if both:
      (if judged == vsWeightedSum: "GF from M and B" else: "GF as recorded")
    else: ""
  result.qc = judge(stats.summary, p.qcWindowMs, p.qc, hundredFor, p.targetPct, judgedOn)
  result.judged = $judged
  let stepMs = if xs.len > 1: xs[1] - xs[0] else: TrackParams().stepMs
  let e0 = u.reference.extent
  var phaseFails = false
  if withRecorded:
    # what the vibrator was told to do (its recorded pilot) against what it should do (the
    # plan), with the ground force's phase limits, after the same alignment
    result.qc.plan = judgePlan(statsOf(results[1].tracks[vsGroundForce]).summary,
      p.qcWindowMs, p.qc, plan.shiftMs)
    phaseFails = result.qc.plan.verdict == qvFail
    if pilotOwn.len > 0 and judged in pilotOwn[0].signals:
      # the judged ground force against the file's own reference: shown beside the judged one
      # (what the vibrator did against what it was told), never judged
      result.qc.plan.fileRows = judgePlan(statsOf(pilotOwn[0].tracks[judged]).summary,
        p.qcWindowMs, p.qc).rows
    var planShape = if plan.storedRow.len > 0: ownShape(plan.storedRow, dtMs)
      else: sweepShape(u.tracks[vsReference], rows[at[vsReference]], dtMs)
    if plan.storedRow.len > 0 and not plan.shiftMs.isNaN:
      # where the plan's sweep lies in this record: moved as its samples were
      planShape.firstMs += plan.shiftMs
      planShape.lastMs += plan.shiftMs
    let pilotShape = if pilotOwn.len > 0: sweepShape(pilotOwn[0].tracks[vsReference],
      rows[recorded], dtMs)
      else: SweepShape(why: "it was not tracked")
    let d = sweepDifference(planShape, pilotShape, plan.aux)
    let match = pilotMatchesPlan(PilotPlan(
      plan: if plan.storedRow.len > 0: plan.storedRow else: rows[at[vsReference]],
      pilot: rows[recorded],
      planDtMs: if plan.planDtMs > 0: plan.planDtMs else: dtMs,
      pilotDtMs: dtMs, fromMs: plan.fromMs, toMs: plan.toMs, shiftMs: plan.shiftMs,
      limitPct: p.qc.sweepMatchPct, delayLimitSamples: p.qc.sweepDelaySamples,
      planWhere: plan.planWhere, pilotWhere: plan.pilotWhere, aux: plan.aux))
    if not match.delayMs.isNaN: result.qc.plan.shiftMs = match.delayMs
    elif match.delayFails: result.qc.plan.shiftMs = NaN
    if not match.judged:
      result.qc.plan.sweep = match.words
      result.qc.plan.sameSweep = false
    elif not match.same:
      var words = match.words
      if d.words.len > 0 and not d.words.startsWith("sweeps not compared"):
        words.add "; " & d.words
      # a different sweep does not say "after lining up" or "the sweep started"
      if match.diffFails: result.qc.plan.sweep = words
      else: result.qc.plan.sweep = announce(words, match.delayMs, match.delayFails)
      result.qc.plan.sameSweep = false
      result.qc.plan.verdict = qvFail
      result.qc.plan.diffFails = match.diffFails
      if match.delayFails: result.qc.plan.delayFails = true
      # a count or a rate that differs is not the plan, though neither flag is set
      if match.diffFails or not match.delayFails: result.qc.plan.sweepFails = true
      result.qc.plan.sweepAs = (match.boundText, match.measuredText)
      (result.qc.plan.sweepMeasured, result.qc.plan.sweepBound) =
        (match.measured, match.bound)
    else:
      result.qc.plan.sameSweep = true
      result.qc.plan.sweep = announce(match.words, match.delayMs, false)
    let avgPhase = result.qc.plan.rows[ord(qlAvgPhase)].measured
    # the plan's sweep negated (as a pilot wired the other way reads): a finding, said as it
    # is; neither signal is reversed. Opposite polarity is another sweep, so the delay is
    # not said (the correlation envelope still measures it; the sign does not move it).
    result.qc.plan.opposite = phaseFails and not (avgPhase.isNaN or p.qc.avgPhaseDeg.isNaN) and
      180 - avgPhase <= p.qc.avgPhaseDeg
    var past: seq[string] = @[]
    # the gaps are the sweeps' as read (-20 dB, as `sweepFails` trusts), not the tracker's
    # extent, which reads noise in a listen time or before a lead-in as sweep
    if planShape.why.len == 0 and pilotShape.why.len == 0:
      # beyond the length's tolerance: two sweeps' ends are read no closer than that
      let tolMs = max([SweepTimeSteps * stepMs, SweepLengthShare * planShape.lengthMs,
        SweepLengthFloorMs])
      if pilotShape.lastMs - planShape.lastMs > tolMs:
        past.add "the last " & gapText(pilotShape.lastMs - planShape.lastMs) & " of " &
          refWords(plan.aux) & "'s sweep lie past the end of the project's reference " &
          "sweep: not judged"
      if planShape.firstMs - pilotShape.firstMs > tolMs:
        past.add "the first " & gapText(planShape.firstMs - pilotShape.firstMs) & " of " &
          refWords(plan.aux) & "'s sweep lie before the start of the project's reference " &
          "sweep: not judged"
    result.qc.lengthWords = past.join("; ")
  block coverage:
    # the reference sweep past the force traces' end (zero-padded, never judged): the verdict
    # passes only on the part recorded. A reference longer only by time after its sweep (its
    # listen time) loses nothing.
    var shortest = cols
    for role in [vsGroundForce, vsMass, vsBaseplate]:
      if at[role] >= 0: shortest = min(shortest, counts[at[role]])
    let traceEnd = float64(shortest - 1) * dtMs
    if shortest > 0 and not (e0.startMs.isNaN or e0.endMs.isNaN) and
        e0.endMs > e0.startMs and traceEnd + SweepTimeSteps * stepMs < e0.endMs:
      # the share judged: to the judged part's end (the last point whose window lies in the
      # traces, `cutMs`), not to their last sample
      let judgedEnd = if cutMs.isNaN: traceEnd else: min(cutMs, traceEnd)
      result.qc.recordedPct = 100 * max(0.0, judgedEnd - e0.startMs) / (e0.endMs - e0.startMs)
      let words = "the last " & gapText(e0.endMs - max(traceEnd, e0.startMs)) &
        " of the project's reference sweep lie past the end of this file's traces: not judged"
      result.qc.lengthWords = if result.qc.lengthWords.len > 0:
          words & "; " & result.qc.lengthWords
        else: words
  result.qc.ownPilot = not (plan.stored or withRecorded)
  result.qc.plan.aux = plan.aux
  result.qc.withBasis()
  if sig.given and sig.ctl.valid and sig.ctl.forceAvgPct >= 0:
    result.controllerAvgForcePct = float64(sig.ctl.forceAvgPct)
  result.bothSignals = both
  result.judgedAxis = if judged == vsWeightedSum:
      "GF (M, B) (" & madeUnit() & ")"
    else: "Force (" & gfUnit(u.units[vsGroundForce], sig, scaled) & ")"
  if both and p.roles.judge == joRecorded:
    # the recorded GF is the weighted sum the recorder wrote with its own masses: say so when
    # the sum formed here with the typed masses tells another story (phase by window, the
    # level ratio's range in dB)
    let other = statsOf(u.tracks[vsWeightedSum])
    # window by window: the level ratio recorded / formed here in dB (its range along the
    # sweep: a constant gain is no mismatch) and the difference of the signed phases
    var lo, hi = NaN
    for i in 0 ..< min(stats.startMs.len, other.startMs.len):
      if stats.meanForce[i] > 0 and other.meanForce[i] > 0:
        let r = 20 * log10(stats.meanForce[i] / other.meanForce[i])
        lo = if lo.isNaN: r else: min(lo, r)
        hi = if hi.isNaN: r else: max(hi, r)
    let rangeDb = if lo.isNaN: NaN else: hi - lo
    var maxPhase = NaN
    let tg = u.tracks[vsGroundForce]
    let tw = u.tracks[vsWeightedSum]
    for i in 0 ..< min(stats.startMs.len, other.startMs.len):
      var sx, sy = 0.0
      var n = 0
      for m in 0 ..< tg.len:
        let t = tg.timeMs[m]
        if t >= stats.startMs[i] and t < stats.startMs[i] + stats.windowMs and
            not (tg.phaseDeg[m].isNaN or tw.phaseDeg[m].isNaN):
          let d = degToRad(tg.phaseDeg[m] - tw.phaseDeg[m])
          sx += cos(d)
          sy += sin(d)
          inc n
      if n > 0:
        let d = abs(radToDeg(arctan2(sy, sx)))
        maxPhase = if maxPhase.isNaN: d else: max(maxPhase, d)
    if rangeDb > 3 or maxPhase > 10:
      result.judgeWarning = "the recorded GF does not match M and B with the typed masses " &
        "(level ratio varies by " & number(rangeDb, 1) & " dB along the sweep, phase differs " &
        "by up to " & number(maxPhase, 0) & " degrees): check the masses, or judge GF from " &
        "M and B"
  # What is judged, drawn: the judged signal alone (with Details: the other signals, M and B,
  # the recorded pilot and the harmonics too), the windows past a peak limit in the error colour
  let details = p.details
  func nameOf(s: VibSignal): string =
    ## A signal as the plots call it: the ground force judged is simply "GF" (the verdict says
    ## which); with Details, when the unit has both, they are told apart
    if s notin {vsGroundForce, vsWeightedSum}: $s
    elif details and both: (if s == vsGroundForce: "GF as recorded" else: "GF from M and B")
    else: "GF"
  let q = p.qc
  func overlay(name: string; ys: seq[float64]; values: seq[float64]; limit: float64;
      scale = 1.0): AnalysisCurve =
    ## `ys` where the window the point lies in has `values` (one per window) past `limit`.
    result = AnalysisCurve(name: name & " (past a limit)", style: csFail,
      ys: newSeq[float64](ys.len))
    for m in 0 ..< ys.len: result.ys[m] = NaN
    if limit.isNaN or limit == Inf: return
    for i in 0 ..< min(stats.startMs.len, values.len):
      if values[i] * scale > limit:
        for m in 0 ..< min(xs.len, ys.len):
          if xs[m] >= stats.startMs[i] and xs[m] < stats.startMs[i] + stats.windowMs and
              (span.a.isNaN or xs[m] >= span.a) and (span.b.isNaN or xs[m] <= span.b):
            result.ys[m] = ys[m]
  let hundredRaw = if hundredFor > 0 and hundredFor < Inf: hundredFor
                   else: NaN
  let percentScale = if hundredRaw.isNaN: 1.0 else: 100 / hundredRaw
  var others: seq[VibSignal] = @[] # the ground forces that are not judged
  for s in forces:
    if s in u.signals and s != judged: others.add s
  # Phase to the reference
  var phase = AnalysisPlot(title: "Phase to Ref", xLabel: "Sweep time (ms)",
    xUnit: "ms", yLabel: "Phase (°)", yUnit: "°", xs: xs)
  # the judged line says which reference it is against; with a stored reference and the file's
  # own reference trace both, the line against the file's (shown, not judged: did the vibrator
  # do what its pilot said) comes first, in the plot's first colour, then the judged one
  let storedRef = plan.stored or withRecorded
  let fileLine = withRecorded and pilotOwn.len > 0 and judged in pilotOwn[0].signals
  let judgedName = nameOf(judged) & " " & (if storedRef: AgainstStored else: againstOwn(plan.aux))
  if fileLine:
    phase.curves.add phaseCurve(nameOf(judged) & " " & againstOwn(plan.aux),
      pilotOwn[0].tracks[judged].phaseDeg, p.phaseShow)
  let judgedPhase = phaseCurve(judgedName, u.tracks[judged].phaseDeg, p.phaseShow)
  phase.curves.add judgedPhase
  phase.curves.addFailing overlay(judgedName, judgedPhase.ys, stats.meanAbsPhaseDeg,
    q.peakPhaseDeg)
  if details:
    for s in others & @[vsMass, vsBaseplate]:
      if s in u.signals: phase.curves.add phaseCurve(nameOf(s), u.tracks[s].phaseDeg, p.phaseShow)
  if withRecorded and (details or phaseFails):
    # (a recorded pilot that is not the plan is drawn whatever Details says)
    phase.curves.add phaseCurve(RecordedRef, results[1].tracks[vsGroundForce].phaseDeg,
      p.phaseShow)
  block fitPhase:
    # the axis holds the judged curve as drawn, with a margin (signed, it runs up to a turn
    # either side of its centre); the others may run off it, and the legend says so
    var top = 0.0
    for v in judgedPhase.ys:
      if not v.isNaN: top = max(top, abs(v))
    top = max(15.0, min(if p.phaseShow == psSigned: 360.0 else: 180.0, 1.3 * top))
    var off: seq[string] = @[]
    if details:
      for s in [vsMass, vsBaseplate]:
        if s in u.signals and s != judged:
          var m = 0.0
          for v in u.tracks[s].phaseDeg:
            if not v.isNaN: m = max(m, abs(v))
          if m > top: off.add $s
    if off.len > 0:
      phase.curves.add AnalysisCurve(name: off.join(", ") & " off scale",
        ys: newSeq[float64](0))
    if p.phaseShow == psAbsolute:
      (phase.yLo, phase.yHi) = (-0.04 * top, top) # a line at 0 is clear of the border
    else: (phase.yLo, phase.yHi) = (-top, top)
  # Force: the judged signal, in % of its 100 % force when that is given, else as recorded
  # (the recorded ground force and the one from M and B are in different units)
  func forcePlotOf(s: VibSignal; percent: bool): AnalysisPlot =
    let fromMasses = s == vsWeightedSum
    result = AnalysisPlot(xLabel: "Sweep time (ms)", xUnit: "ms", xs: xs,
      title: (if fromMasses: "Force from M and B" elif s == judged: "Force"
      else: "Force (GF as recorded)"),
      yLabel: (if percent: "Force (% of 100 % force)"
      elif fromMasses:
        (if details and both: "GF from M and B" else: "Force") & " (" & madeUnit() & ")"
      else: "Force (" & (if s == vsGroundForce: gfUnit(u.units[s], sig, scaled)
        else: forceUnit(u.units[s])) & ")"),
      yUnit: (if percent: "%" else: ""))
    let k = if percent: percentScale else: 1.0
    func scaled(v: seq[float64]): seq[float64] =
      result = newSeq[float64](v.len)
      for m in 0 ..< v.len: result[m] = v[m] * k
    let named = nameOf(s)
    let fundamental = AnalysisCurve(name: named & " fundamental",
      ys: scaled(u.tracks[s].amplitude[0]))
    let peak = AnalysisCurve(name: named & " peak (with harmonics)", ys: scaled(u.tracks[s].peak))
    result.curves.add [fundamental, peak]
    if s == judged and not hundredRaw.isNaN:
      result.curves.addFailing overlay(named & " peak (with harmonics)", peak.ys, stats.peak,
        q.peakForcePct,
        percentScale)
  var plots: seq[AnalysisPlot] = @[phase, forcePlotOf(judged, not hundredRaw.isNaN)]
  if details:
    for s in others: plots.add forcePlotOf(s, false)
  # Frequency
  var freq = AnalysisPlot(title: "Frequency", xLabel: "Sweep time (ms)", xUnit: "ms",
    yLabel: "Frequency (Hz)", yUnit: "Hz", xs: xs)
  # each reference's own sweep, as its own track reads it: the file's reference trace, the
  # stored reference, or both
  if withRecorded and pilotOwn.len > 0:
    freq.curves.add AnalysisCurve(name: ownLineName(plan.aux),
      ys: pilotOwn[0].tracks[vsReference].referenceHz)
  freq.curves.add AnalysisCurve(name: (if storedRef: StoredRefName else: ownLineName(plan.aux)),
    ys: u.tracks[vsReference].referenceHz)
  for s in @[judged] & others:
    if (s == judged or details) and s in u.signals:
      freq.curves.add AnalysisCurve(name: nameOf(s), ys: u.tracks[s].frequencyHz)
  # Distortion: the judged signal's THD; with Details the other's, and each harmonic
  var dist = AnalysisPlot(title: "Distortion", xLabel: "Sweep time (ms)", xUnit: "ms",
    yLabel: "Distortion (%)", yUnit: "%", xs: xs)
  let thd = AnalysisCurve(name: nameOf(judged) & " THD", ys: u.tracks[judged].thdPct)
  dist.curves.add thd
  dist.curves.addFailing overlay(nameOf(judged) & " THD", thd.ys, stats.meanThdPct,
    q.peakDistortionPct)
  if details:
    for s in others: dist.curves.add AnalysisCurve(name: nameOf(s) & " THD", ys: u.tracks[s].thdPct)
    let t = u.tracks[judged]
    # the harmonics drawn: those asked for, of the tracked ones (a band tracks all 16)
    let tracked = trackedHarmonics(TrackParams(harmonics: clamp(p.harmonics, 2, 16),
      harmonicBandHz: band, harmonicBandAuto: band.isNaN))
    for k in 2 .. min(t.amplitude.len, min(tracked, clamp(p.harmonics, 2, 16))):
      var pct = newSeq[float64](xs.len)
      for m in 0 ..< xs.len:
        let a1 = t.amplitude[0][m]
        pct[m] = if a1 > 0: 100 * t.amplitude[k - 1][m] / a1 else: NaN
      dist.curves.add AnalysisCurve(name: nameOf(judged) & " H" & $k, ys: pct)
  plots.add [freq, dist]
  result.plots = plots
  if vsGroundForce in u.signals:
    # the ground force against the reference over the judged part, as recorded: reported,
    # never changed (any window with a recorded ground force says it)
    var phases: seq[float64] = @[]
    let t = u.tracks[vsGroundForce]
    for m in 0 ..< min(xs.len, t.phaseDeg.len):
      if (span.a.isNaN or xs[m] >= span.a) and (span.b.isNaN or xs[m] <= span.b):
        phases.add t.phaseDeg[m]
    result.polarity = polarityOf(phases, vsGroundForce in u.reversed,
      p.roles.groundForcePolarity == poReversed, sig)
  if sig.given:
    result.controller = controllerRows(sig, result.qc.stats, hundredFor, hundredFromFile)
    result.controllerNote = controllerNote(sig)
    result.scaleWords = sig.scaleWords
  # The table: one row per signal
  var head = @["Signal", "Trace", "Polarity", "Mean |phase| (°)", "Max |phase| (°)",
    "Mean THD (%)", "Max THD (%)", "Mean force", "Min force", "Max peak"]
  result.table.add head
  for s in Shown:
    if s notin u.signals: continue
    let m = u.summaries[s]
    let trace = if s == vsWeightedSum: "M, B" else: names[at[VibRole(s)]]
    var row = @[$s, trace, (if s in u.reversed: "reversed" else: "as recorded"),
      number(m.meanAbsPhaseDeg), number(m.maxAbsPhaseDeg), number(m.meanThdPct),
      number(m.maxThdPct), forceCell(m.meanForce), forceCell(m.minForce),
      forceCell(m.maxPeak)]
    result.table.add row
    result.forceUnits.add(if s == vsWeightedSum: madeUnit()
                           elif s == vsGroundForce: gfUnit(u.units[s], sig, scaled)
                           else: forceUnit(u.units[s]))
  if withRecorded:
    # the recorded pilot, measured against the reference: just after the Ref row
    let m = results[1].summaries[vsGroundForce]
    var row = @[RecordedRef, names[recorded], "as recorded", number(m.meanAbsPhaseDeg),
      number(m.maxAbsPhaseDeg), number(m.meanThdPct), number(m.maxThdPct),
      forceCell(m.meanForce), forceCell(m.minForce), forceCell(m.maxPeak)]
    var at1 = result.table.len
    for i in 1 ..< result.table.len:
      if result.table[i][0] == $vsReference: at1 = i + 1
    result.table.insert(row, at1)
    result.forceUnits.insert(forceUnit(results[1].units[vsGroundForce]), at1 - 1)
  let usedHz = u.tracks[main].bandHz
  let chord = largestChordHz(u.reference)
  result.band = BandReport(hz: usedHz, suggestedHz: (if fitted.isNaN: topFrequencyHz(
      u.reference) else: fitted), chordHz: chord,
    typed: not topHz.isNaN, exact: topHz.isNaN and not exactTopHz.isNaN)
  if not usedHz.isNaN and not chord.isNaN and chord > 0:
    # the chord is a lower bound of the top, short of it by the sweep's rate over its end
    # (a down sweep's start) taper and half the chord's length: below it by more than 0.5 % is wrong, above it by
    # more than that slack (with 25 % over and 1 % of the chord) is
    let e0 = u.reference.extent
    let hz = u.tracks[vsReference].referenceHz
    var first, last = -1
    for m in 1 ..< xs.len:
      if not hz[m].isNaN and not hz[m - 1].isNaN:
        if first < 0: first = m
        last = m
    # the top is where the frequency is highest: the end of an up sweep, the start of a down
    # sweep (the rate and the taper are those of that side)
    var rate = 0.0
    var taperS = 0.0
    if first > 0:
      let atStart = hz[first - 1] > hz[last]
      let m = if atStart: first else: last
      # the rate over the last ten points (one difference of two is the noise of a window)
      var o = if atStart: min(m + 10, last) else: max(m - 10, first - 1)
      if hz[o].isNaN: o = m - 1
      if o == m: o = m - 1
      rate = abs(hz[m] - hz[o]) / (abs(xs[m] - xs[o]) / 1000)
      if atStart:
        if not (e0.startMs.isNaN or e0.flatStartMs.isNaN):
          taperS = max(0.0, e0.flatStartMs - e0.startMs) / 1000
      elif not (e0.endMs.isNaN or e0.flatEndMs.isNaN):
        taperS = max(0.0, e0.endMs - e0.flatEndMs) / 1000
    if not reading.hz.isNaN and not e0.flatStartMs.isNaN:
      # read from the samples: the rate and the taper are those of the sweep itself, not of
      # a ring-down after it (whose frequency stands still and whose level stretches the extent)
      rate = reading.rateHzS
      taperS = max(0.0, (if first > 0 and hz[first - 1] > hz[last]: e0.flatStartMs - reading.endMs
        else: reading.endMs - e0.flatEndMs)) / 1000
    let slack = rate * (taperS + 0.125) * 1.25 + 0.01 * chord
    if usedHz < chord * 0.995 or usedHz > chord + slack:
      result.band.warning = "top frequency " & number(usedHz, 1) & " Hz does not fit the " &
        "largest frequency measured in the flat part of Ref (" &
        number(chord, 1) & " Hz, the top lies " & (if usedHz < chord: "not below" else:
        "within " & number(slack, 1) & " Hz above") & " it): check it"
  if topHz.isNaN and exactTopHz.isNaN:
    # the top frequency was read from the reference's samples: say when it is not sure
    var said = ""
    if reading.hz.isNaN:
      said = "Ref's top frequency could not be read reliably (" & readWhy &
        "): the band follows the median of the estimates that fit; type the top frequency to be " &
        "sure"
    elif reading.uncertain:
      result.band.uncertain = true
      result.band.uncertaintyHz = reading.uncertaintyHz
      said = "the top frequency " & number(usedHz, 1) & " Hz, read from Ref, is " &
        "uncertain (about " & number(reading.uncertaintyHz, 1) & " Hz either way; " &
        readWhy & "): check it, or type it"
    if said.len > 0:
      result.band.warning.add (if result.band.warning.len > 0: "; " else: "") & said
  # the tapers, dimmed on the plots that run along the sweep
  if not (span.a.isNaN or span.b.isNaN):
    for plot in result.plots.mitems:
      if plot.xs.len > 0:
        if plot.xs[0] < span.a: plot.dimmed.add plot.xs[0] .. span.a
        if plot.xs[^1] > span.b: plot.dimmed.add span.b .. plot.xs[^1]
  # The words: which trace is which, and how
  var roles: seq[string] = @[]
  for role in VibRole:
    if at[role] >= 0: roles.add $role & " " & names[at[role]]
  var words = roles.join(" · ")
  if vsWeightedSum in u.signals and signature:
    words.add "; GF (M, B) = M + B with the file's own weights, made here (" & forceNote & ")"
  elif vsWeightedSum in u.signals:
    words.add "; GF (M, B) = " & number(p.reactionMassKg, 0) & " kg·M + " &
      number(p.baseplateMassKg, 0) & " kg·B"
  elif forceNote.len > 0:
    words.add "; " & forceNote
    if sig.scaleWords.len > 0:
      words.add "; the ground force is in force units from your scale (" & sig.scaleWords &
        "), for the display and the verdict only: the samples stay as recorded"
    elif sig.given:
      words.add "; the ground force is in " & (if sig.isDat: "counts" else: "pound-counts") &
        " until you give a scale"
  elif pair:
    words.add "; enter both masses to generate GF from M and B"
  words.add "; phase plot: " & PhaseShowWords[p.phaseShow] & "; the table's phases are " &
    "sizes (|phase|)"
  words.add "; values as recorded; distortion is the in-band one, as a vibrator controller " &
    "reports it: the harmonics (to the 16th) whose frequency stays within the top frequency " &
    (if usedHz.isNaN: "(none set: every harmonic to the " & $clamp(p.harmonics,
        2, 16) &
       "th counts)" else: number(usedHz, 1) & " Hz (" & (
           if not topHz.isNaN: "typed"
      elif not exactTopHz.isNaN: "the generated sweep's end frequency"
      else: "estimated from Ref's frequency track") & ")") &
    ", never one above 80 % of Nyquist"
  if vsWeightedSum in u.signals and not signature:
    words.add "; GF (M, B) is uncalibrated without accelerometer sensitivities: in " &
      weightedUnit(u.units[vsWeightedSum]) & ", on an axis of its own"
  let e = u.reference.extent
  if not hundredRaw.isNaN:
    words.add "; peak force (with harmonics) " & number(result.qc.stats.peakForcePct, 1) &
      " % of the 100 % force (judged); peak fundamental force " &
      number(result.qc.stats.fundamentalPeakPct, 1) & " % (shown, not judged): the " &
      "fundamental says whether the drive level is at target, a raw peak well above it " &
      "points at distortion or decoupling"
  words.add "; judged from " & number(span.a, 0) & " to " & number(span.b, 0) &
      " ms (" &
    (if judging.skipStartMs.isNaN and judging.skipEndMs.isNaN: "the sweep less its tapers"
      else: "the sweep less " & (if judging.skipStartMs.isNaN: "its start taper"
        else: number(max(0.0, judging.skipStartMs), 0) & " ms at its start") &
            " and " &
        (if judging.skipEndMs.isNaN: "its end taper"
        else: number(max(0.0, judging.skipEndMs), 0) & " ms at its end")) &
    (if not cutMs.isNaN: "; judged to the trace's end" else: "") & ")"
  words.add "; verdict: windows of " & number(p.qcWindowMs, 0) & " ms from the sweep's start"
  if u.tracks[vsReference].fundamentalCut:
    words.add "; the fundamental is measured only below 80 % of Nyquist (to " &
      number(u.tracks[vsReference].lastFundamentalMs, 0) & " ms of Ref)"
  for s in said: words.add "; " & s
  result.note = words
  # a trace that cannot be matched to the whole of the reference: shorter than it, or its
  # signal stopped early (the force's fundamental, measured by the tracker, ends at about
  # the time shown, the reference's sweep at `extent.endMs`)
  let traceRow = if main == vsGroundForce: at[vsGroundForce] else: at[vsMass]
  if traceRow in 0 ..< rows.len:
    let traceMs = float64(rows[traceRow].len) * dtMs
    let refMs = float64(rows[at[vsReference]].len) * dtMs
    if traceMs < refMs and not e.endMs.isNaN and e.endMs <=
        traceMs - dtMs + SweepTimeSteps * stepMs:
      # longer only by time after its sweep: no part of the sweep is lost
      result.note.add "; " & (if plan.stored: "the project's reference" else: refWords(plan.aux)) &
        " is longer than the traces only by time after its " &
        "sweep (its listen time): the whole sweep is judged"
    else:
      result.warning = shortWords("trace", traceMs, refMs)
    # where the reference's own fundamental is last measured, not the sweep's end: above 80 %
    # of Nyquist (2 and 4 ms sampling) the fundamental is not measured, and that is no
    # signal ending
    let refEnd = if u.tracks[vsReference].fundamentalCut and
                   not u.tracks[vsReference].lastFundamentalMs.isNaN:
                   u.tracks[vsReference].lastFundamentalMs
                 else: e.endMs
    let early = endWords("", lastLoudMs(u.tracks[main].amplitude[0], xs),
        refEnd, traceMs)
    if early.len > 0:
      result.warning.add (if result.warning.len > 0: "\n" else: "") & early
  # said once, and only between the same sweep (a different sweep does not line up in words)
  if not result.qc.plan.diffFails and (result.qc.plan.sameSweep or
      result.qc.plan.delayFails or "the delay is" in result.qc.plan.sweep):
    let linedNote = liningBy(result.qc.plan.shiftMs)
    if linedNote.len > 0 and linedNote notin result.note:
      result.note.add "; " & linedNote
