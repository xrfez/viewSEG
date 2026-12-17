## First-break rules from processSEG with guides, bearings and wording for viewSEG.

import std/math
import processSEG/qc/breakfit
import processSEG/qc/breakrule as pickRule
import breakmodel

export ConfidentPick, MadToSigma, TrimSigmas, TrimFloorMs, TrimRounds, MinTrimmedPicks,
  StartLines, MinSecondPicks, SecondGain, SecondGainMs, RestartSigmaShare, RestartSigmaFloorMs,
  ModelFn, Trimmed, median, robustSigma, lineFit, medianIfCloser, medianLineStart, trimmedModel,
  keepSecond

export GuideSigmas, GuideMinMs, GuideMaxMs, LimitFloorMs, LimitSigmas, StationSigmas,
  NeighbourCount, NeighbourReach, MinNeighbours, DriftMinTraces, FarOffMaxMs, RangeBins,
  RangeBinTraces, RangeShare, RangeSupportedPercentile, MinLeanEigen, MismatchSigmas,
  StatementFloorMs, StatementSigmas, LeanMinSpanDeg, LeanMinTraces, guideWindowMs,
  RuleGeometry, LeanKind, BreakRule, isComparable, isSupported, stationLines, expectedRange,
  applyRule

type
  GuideLine* = object
    ## One straight piece of a model as the picker's guide: the break at offset `x` is at
    ## `t0Ms + 1000 x / velocity` for `x` in `above < x <= upTo`.
    velocity*, t0Ms*: float64
    above*, upTo*: float64

func guideLines*(m: BreakModel): seq[GuideLine] =
  ## The picker's guide for `m` as one line per segment (its own velocity and intercept: the
  ## second segment is continuous with the first at the crossover).
  if m.v1 <= 0: return
  if m.segments == 2:
    let t2 = m.interceptMs + 1000 * m.crossover * (1 / m.v1 - 1 / m.v2)
    @[GuideLine(velocity: m.v1, t0Ms: m.interceptMs, above: -Inf, upTo: m.crossover),
      GuideLine(velocity: m.v2, t0Ms: t2, above: m.crossover, upTo: Inf)]
  else:
    @[GuideLine(velocity: m.v1, t0Ms: m.interceptMs, above: -Inf, upTo: Inf)]

func earlyBearingDeg*(r: BreakRule): float64 =
  ## The direction the picks are earliest in as a compass bearing, clockwise from north, taking
  ## x as east and y as north; NaN without a lean.
  if r.earlyTowardDeg.isNaN: NaN else: (450.0 - r.earlyTowardDeg) mod 360.0

func statementWords*(r: BreakRule; receiverGather = false): string =
  ## The record's words about the source; "" when the rule finds nothing. In a receiver
  ## gather every trace is another shot and the sources are taken as placed right, so the
  ## words are about the receiver: a lean of the picks is the receiver displaced, and a
  ## constant is its own static or a time-zero or delay error common to all the shots.
  func ms(x: float64): string = $int(round(x)) & " ms"
  if lkSide in r.statement:
    if receiverGather:
      result = "the picks lean to one side by " & ms(r.leanMs) & ": the receiver appears " &
        "displaced toward bearing " & $int(round((r.earlyBearingDeg + 180.0) mod 360.0)) &
        " degrees, clockwise from north if x is east and y north (the sources are taken as " &
        "placed right): it may be placed or named wrongly"
    else:
      result = "the picks lean to one side of the source by " & ms(r.leanMs) &
        " (earliest towards bearing " & $int(round(r.earlyBearingDeg)) &
        " degrees, clockwise from north if x is east and y north): the source may be placed " &
        "or named wrongly"
  if lkConstant in r.statement:
    if result.len > 0: result.add "; "
    result.add "every pick is " & (if r.constantMs < 0: "early" else: "late") & " by " &
      ms(abs(r.constantMs))
    if lkSide in r.statement: discard
    elif receiverGather:
      result.add ": the receiver's own static, or a time-zero or delay error common to all " &
        "the shots (shot time zeros that differ scatter the picks instead)"
    else: result.add ": the source may be placed or named wrongly"
