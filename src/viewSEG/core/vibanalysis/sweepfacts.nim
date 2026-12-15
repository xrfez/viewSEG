## Sweep envelope and phase measurements, and tolerances for comparing sweep shapes.

import std/[math, strutils]
import processSEG/core/workspace
import processSEG/fft/hilbert
import processSEG/vibroseis/sweeptrack
from ../vibjudge import plain, refWords

const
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

func shapeWords(s: SweepShape; hzDigits, sDigits: int): string =
  plain(s.startHz, hzDigits) & "-" & plain(s.endHz, hzDigits) & " Hz in " &
    formatFloat(s.lengthMs / 1000, ffDecimal, sDigits) & " s"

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
