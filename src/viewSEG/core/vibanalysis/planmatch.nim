## Inputs and judgments for comparing a recorded reference with the project's reference.

from std/math import round
from ../vibjudge import SweepMatchPct, SweepDelaySamples, plain, refWords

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

func silent*(ys: openArray[float32]): bool =
  ## True when every sample is exactly zero, including an empty input.
  for y in ys:
    if y != 0: return false
  true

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
