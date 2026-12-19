## The error figure kept beside every stored job count (D323, D324): how much of
## a field a later change may have affected, in the field's own units. Values
## only, no I/O.
##
## A field holding `count` occurrences in `opportunities` eligible ones carries
## `changed * count / opportunities` for `changed` affected opportunities. Errors
## are magnitudes: they only grow, until a clean overwrite replaces the row.

import std/options
import jobcountrows
import ../[components, qualityreport]

type
  JobErrorBasis* = enum ## Where a change's figures come from.
    jebExact            ## The totals determine the change.
    jebRate             ## Estimated from the field's own rate.
    jebPopulation       ## No rate can be formed: the affected population itself.

  JobChange* = object     ## What a change of opportunities does to one count.
    delta*: int64         ## Add to the stored count. Zero when estimated.
    error*: float64       ## Add to the stored error. Never negative.
    basis*: JobErrorBasis ## Why.

  JobRmsChange* = object  ## What a change of opportunities does to an RMS sum and its weight.
    sum*: float64         ## Add to the stored sum.
    weight*: int64        ## Add to the stored weight.
    sumError*: float64    ## Add to the sum's error, in the measured units.
    weightError*: float64 ## Add to the weight's error, in traces.
    basis*: JobErrorBasis ## Why. The sum and the weight move together or not at all.

  JobTraceErrors* = object ## The stored uncertainties of the figures in `JobTraceCounts`.
    traces*, unusable*, nonKilled*: float64
    faults*: array[Finding, float64]
    rmsSum*, rmsCount*: float64
    noisyTested*, noisy*, weakTested*, weak*, missingComponents*: float64
    snrSum*: float64       ## Error of the signed dB sum, charged from the absolute dB sum.
    snrCount*: float64     ## Error of the measured-unit count.

  JobRowErrors* = object ## The error of each field of `JobCountRow`, in the same order.
    expected*, loaded*: float64
    all*: JobTraceErrors
    components*: array[ckHydrophone .. ckCrossline, JobTraceErrors]

  JobStoredRow* = object ## One source or receiver row's figures with their errors.
    counts*: JobCountRow
    errors*: JobRowErrors

func exposure(amount: float64; opportunities, changed: int64): tuple[error: float64;
    basis: JobErrorBasis] =
  if changed == 0:
    (0.0, jebExact)
  elif opportunities <= 0:
    (abs(changed.float64), jebPopulation)
  else:
    (abs(changed.float64) * max(amount, 0.0) / opportunities.float64, jebRate)

func statusChange*(count, opportunities, changed: int64; uncertainty = 0.0): JobChange =
  ## A shot-status change adds (`changed > 0`) or takes away (`changed < 0`)
  ## opportunities. The count moves only where the totals determine it: nothing
  ## occurs (0), everything does (`count == opportunities`), or every opportunity
  ## goes. `uncertainty` is the error the count and its opportunities already
  ## carry: with any, the totals determine nothing and the count stays.
  if opportunities > 0 and uncertainty == 0:
    if count == 0:
      return
    if changed == -opportunities:
      return JobChange(delta: -count)
    if count == opportunities and changed > -opportunities:
      return JobChange(delta: changed)
  let (error, basis) = exposure(count.float64, opportunities, changed)
  result = JobChange(error: error, basis: basis)

func relationExposure*(count: float64; opportunities, changed: int64): JobChange =
  ## A new relation file changes which stations were called. The counted value
  ## stays (D438), so even a value the totals determine is only charged.
  let (error, basis) = exposure(count, opportunities, changed)
  result = JobChange(error: error, basis: basis)

func rmsStatusChange*(sum: float64; weight, opportunities, changed: int64;
    uncertainty = 0.0): JobRmsChange =
  ## `statusChange` for an RMS sum and its weight. Which traces' RMS values a
  ## partial change concerns is not stored, so the two move only when nothing was
  ## measured or every opportunity goes. Otherwise both stay and both are charged.
  if opportunities > 0 and uncertainty == 0:
    if weight == 0:
      return
    if changed == -opportunities:
      return JobRmsChange(sum: -sum, weight: -weight)
  let (weightError, basis) = exposure(weight.float64, opportunities, changed)
  let sumError =
    if basis != jebPopulation: exposure(sum, opportunities, changed).error
    elif weight > 0: weightError * sum / weight.float64
    else: 0.0
  result = JobRmsChange(sumError: sumError, weightError: weightError, basis: basis)

func cleanRow*(counts: JobCountRow): JobStoredRow =
  ## A row set whole from a measurement: the new figures carry no error.
  JobStoredRow(counts: counts)

func missingError*(errors: JobRowErrors): float64 =
  ## The error of Missing, which is `expected - loaded`.
  errors.expected + errors.loaded

func meanRmsError*(counts: JobTraceCounts; errors: JobTraceErrors): Option[float64] =
  ## The error of the mean RMS, `rmsSum / rmsCount`, from both operands' errors.
  ## None without a measured trace, where there is no mean.
  if counts.rmsCount > 0:
    let n = counts.rmsCount.float64
    result = some((errors.rmsSum + abs(counts.rmsSum / n) * errors.rmsCount) / n)
