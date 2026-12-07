## The error figure beside each stored job count.
## Seen to fail when: an unchanged status was charged; a negative stored count gave
## a negative error; a zero denominator was divided by; a figure that already
## carried an error was moved; a zero count was charged; a removal of every
## opportunity, or of more than there are, was not told apart; the RMS weight
## moved without its sum; a mean was formed with no measured trace.

import std/[assertions, options]
import viewSEG/core/records/[jobcounterrors, jobcountrows]

proc main*() =
  block ownersExample:
    # One of 100 shots changes status at receivers missing 100 %, 50 % and 0 %.
    doAssert statusChange(0, 100, -1) == JobChange(), "missing on all shots: unaffected"
    doAssert statusChange(50, 100, -1) == JobChange(error: 0.5, basis: jebRate),
      "missing on half: half a shot"
    doAssert statusChange(100, 100, -1) == JobChange(delta: -1), "missing on none: exact"
    doAssert statusChange(50, 100, 1) == JobChange(error: 0.5, basis: jebRate),
      "a restored shot is charged the same"
    doAssert statusChange(100, 100, 1) == JobChange(delta: 1), "restore at a full receiver"

  block ownRates:
    # Two categories of one row, each from its own population.
    doAssert statusChange(10, 100, -2).error == 0.2
    doAssert statusChange(40, 50, -2).error == 1.6

  block unchangedStatus:
    doAssert statusChange(50, 100, 0) == JobChange(), "same status: nothing"
    doAssert statusChange(0, 0, 0) == JobChange(), "same status without a population"
    doAssert relationExposure(5, 0, 0) == JobChange(), "same relation: nothing"
    doAssert rmsStatusChange(5, 2, 0, 0) == JobRmsChange()

  block zeroDenominator:
    doAssert statusChange(0, 0, -3) == JobChange(error: 3, basis: jebPopulation)
    doAssert relationExposure(2, 0, 3) == JobChange(error: 3, basis: jebPopulation)
    doAssert rmsStatusChange(6, 2, 0, -3) ==
      JobRmsChange(sumError: 9, weightError: 3, basis: jebPopulation)
    doAssert rmsStatusChange(0, 0, 0, -3) ==
      JobRmsChange(weightError: 3, basis: jebPopulation)

  block alreadyUncertain:
    # A count that already carries an error determines nothing, at either end.
    doAssert statusChange(100, 100, -1, 0.5) == JobChange(error: 1, basis: jebRate)
    doAssert statusChange(0, 100, -1, 0.5).basis == jebRate
    doAssert rmsStatusChange(8, 4, 4, -4, 0.5).basis == jebRate

  block everyOpportunity:
    doAssert statusChange(3, 10, -10) == JobChange(delta: -3), "all go: what was there goes"
    doAssert statusChange(10, 10, -11).delta == 0, "more than there are: not determined"
    doAssert statusChange(10, 10, -11).error == 11

  block relationChange:
    # One of two calls goes, with two faults observed: one fault of exposure.
    doAssert relationExposure(2, 2, 1) == JobChange(error: 1, basis: jebRate)
    doAssert relationExposure(2, 2, -1).error == 1, "a magnitude, whatever the direction"

  block negativeCount:
    doAssert relationExposure(-1, 2, 1).error == 0, "an error is never negative"

  block magnitudes:
    let error = statusChange(5, 10, -1).error + statusChange(5, 10, 1).error
    doAssert error == 1, "a change and its undo do not cancel"

  block rmsSumAndWeight:
    # Full weight: the count of traces is known, their values are not.
    doAssert rmsStatusChange(40, 10, 10, -1) ==
      JobRmsChange(sumError: 4, weightError: 1, basis: jebRate)
    doAssert rmsStatusChange(40, 5, 10, -2) ==
      JobRmsChange(sumError: 8, weightError: 1, basis: jebRate)
    doAssert rmsStatusChange(40, 10, 10, -10) == JobRmsChange(sum: -40, weight: -10)
    doAssert rmsStatusChange(0, 0, 10, -1) == JobRmsChange(), "nothing was measured"

  block cleanReset:
    var counts = JobCountRow(expected: 4, loaded: 3)
    counts.all.traces = 3
    let row = cleanRow(counts)
    doAssert row.counts == counts and row.errors == JobRowErrors()

  block derived:
    doAssert missingError(JobRowErrors(expected: 1, loaded: 0.5)) == 1.5
    let counts = JobTraceCounts(rmsSum: 20, rmsCount: 4)
    doAssert meanRmsError(counts, JobTraceErrors(rmsSum: 2, rmsCount: 1)) == some(1.75)
    doAssert meanRmsError(JobTraceCounts(), JobTraceErrors(rmsSum: 2)).isNone

when isMainModule:
  main()
