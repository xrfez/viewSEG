## Inputs and judgments for comparing a recorded reference with the project's reference.

import std/[math, strutils]
from processSEG/core/shift import sincInto
from ../compare import CompareOptions, ComparePicture, CompareSlot, pictureOf
from ../references import cutSamples
from ../vibalign import alignStored, delayMeasured, searchRangeMs
from ../vibjudge import DelayResolutionSamples, SweepDelaySamples, SweepMatchPct, delayMsText,
  plain, refWords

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
    ## the samples. The row shows `measuredText` against `boundText` and uses the
    ## same wording for the sweep difference and limit as the explanation.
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

func silent*(ys: openArray[float32]): bool =
  ## True when every sample is exactly zero, including an empty input.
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

func samplesSaid(n: float64): string =
  ## Enough decimals that a delay that is not zero is not written "0".
  if n == 0: return "0"
  var digits = 1
  while digits < 4 and plain(abs(n), digits) == "0": inc digits
  plain(abs(n), digits)

func percentsSaid*(share, limit: float64): (string, string) =
  ## Both percentages to one decimal, with more decimals (up to 4) while they read the same
  ## but are not equal: 1.049 against a limit of 1 is not "1 % (limit 1 %)".
  var digits = 1
  while digits < 4 and share != limit and plain(share, digits) == plain(limit, digits):
    inc digits
  (plain(share, digits), plain(limit, digits))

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
  ## The no-clear-match sentence for a search of `rangeMs`; `aux` names the aux reference.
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
    let (said, limitSaid) = percentsSaid(compared.share, limit)
    let bound = limitSaid & " %"
    # a tie at four decimals shows the measured value with them, as vibjudge's limits row does
    let measured = if over and said == limitSaid: formatFloat(compared.share, ffDecimal, 4)
      else: said
    result.measuredText = measured & " %"
    result.boundText = "≤ " & bound
    parts.add "the difference is " & result.measuredText & " of the signal (limit " & bound & ")"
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
  ## polarity not flipped). An unclear match fails with the search range in the result.
  ## For a clear match, the difference is the RMS of what remains divided by the RMS of the
  ## reference, in percent. The limit is `ask.limitPct` when positive and finite, otherwise
  ## `SweepMatchPct`. Once the sweeps agree within that limit and have the same polarity,
  ## the result describes the delay. The delay fails above `ask.delayLimitSamples`, and only
  ## when the sweeps agree (0 accepts none; `SweepDelaySamples` applies to negative or
  ## non-finite limits). A count or a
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
