## First-break rule on seeded records. Run with -d:recordParity to write the inputs
## and results. Every float is a hexadecimal uint64 so signed zero and NaN payloads survive.
## Seen to fail with LimitSigmas changed from 3 to 4 in a scratch copy of breakrule
## and with each support check removed separately.

import std/[assertions, json, jsonutils, math, os, random, sequtils, strutils]
import viewSEG/core/breakrule

const
  Fixture = currentSourcePath().parentDir / "data" / "breakparity.json"
  Seed = 7821

type Record = object
  pickMs, confidence, modelMs: seq[float64]
  geometry: RuleGeometry
  given: bool
  interceptMs: float64 = NaN

func toJsonHook(x: float64): JsonNode {.inline.} =
  %toHex(cast[uint64](x))

func judged(r: Record): JsonNode =
  let rule = applyRule(r.pickMs, r.confidence, r.modelMs, r.geometry, r.given, r.interceptMs)
  result = %*{"input": toJson(r), "applyRule": toJson(rule)}

func record(picks: seq[float64]): Record =
  Record(pickMs: picks, confidence: newSeqWith(picks.len, 1.0),
    modelMs: newSeqWith(picks.len, 200.0))

func isSupported(pickMs, confidence, modelMs: float64; kept: bool; sigmaMs: float64): bool =
  # The support test is inline in firstbreakjobs.breaksOfRecord, beside seenNear.
  # max also gives the floor for an unknown sigma.
  let cut = max(TrimFloorMs, TrimSigmas * sigmaMs)
  result = kept and confidence >= ConfidentPick and abs(pickMs - modelMs) <= cut

func probe(pickMs: float64; confidence = 0.5; modelMs = 200.0; kept = true;
    sigmaMs = 8.0): JsonNode =
  let band = guideWindowMs(sigmaMs)
  result = %*{"pickMs": toJson(pickMs), "confidence": toJson(confidence),
    "modelMs": toJson(modelMs), "kept": kept, "sigmaMs": toJson(sigmaMs),
    "guideWindowMs": toJson(band), "isComparable": isComparable(pickMs, confidence, modelMs, band),
    "isSupported": isSupported(pickMs, confidence, modelMs, kept, sigmaMs)}

func rangeCase(offsets: seq[float64]; eligible, seen, supported: seq[bool]): JsonNode =
  let limit = expectedRange(offsets, eligible, seen, supported)
  result = %*{"offsetAbs": toJson(offsets), "eligible": eligible, "seen": seen,
    "supported": supported, "expectedRange": toJson(limit)}

proc cases(): JsonNode =
  # A float constant would lose the payload before it reached the rule.
  let missing = cast[float64](0x7ff8000000000042'u64)
  result = %*{"seed": Seed}
  block thresholds:
    result["picks"] = %*[
      probe(224), probe(175.5), probe(231.5), probe(232), probe(168),
      probe(200, confidence = 0.499), probe(200, kept = false),
      probe(missing), probe(200, confidence = NaN), probe(200, modelMs = NaN),
      probe(212, sigmaMs = NaN), probe(213, sigmaMs = NaN), probe(213, sigmaMs = -0.0),
      probe(220, sigmaMs = 1),
      probe(200, sigmaMs = -1), probe(299, sigmaMs = 30)]

  block sparse:
    let
      line = @[3.0, NaN, 1, 3, 1, 3, NaN, 1, 3, 2]
      point = @[9.0, 8, 4, 1, missing, 1, 2, 3, 0, 7]
      eligible = @[true, true, true, true, true, true, true, true, false, true]
      lines = stationLines(line, point, eligible)
    result["stations"] = %*{"line": toJson(line), "point": toJson(point),
      "eligible": eligible, "stationLines": lines}
    var r = record(@[200.0, missing, 221, 198, 203, 210, 202, 188, 220, 203])
    r.modelMs[9] = NaN
    r.confidence[4] = NaN
    r.geometry = RuleGeometry(eligible: eligible, lines: lines, rangeMax: 50,
      offsetAbs: @[50.0, NaN, 51, 7, 12, 49, 99, 47, 51, 53], guideWindowMs: NaN)
    result["sparse"] = judged(r)

  block rangeBins:
    # The third group qualifies beyond a gap. The short outer group merges inward.
    var distances = newSeq[float64](55)
    for i in 0..<distances.len:
      distances[i] = float64(i + 1)
    distances[0] = missing
    var eligible = newSeqWith(distances.len, true)
    eligible[1] = false
    var seen = newSeq[bool](distances.len)
    for i in [2, 3, 4, 5, 25, 26, 27, 54]:
      seen[i] = true
    result["mergedBins"] = rangeCase(distances, eligible, seen, eligible)
    result["percentile"] = rangeCase(distances, eligible, eligible, eligible)
    result["noSeen"] = rangeCase(@[9.0, 4.0], @[true, true], @[false, false], @[false, true])
    result["unsupported"] = rangeCase(@[NaN, 42.0], @[true, true], @[true, true], @[true, false])
    result["zeroOffset"] = rangeCase(@[-0.0], @[true], @[true], @[true])

  block noGeometry:
    result["empty"] = judged(Record())
    result["noPicks"] = judged(record(@[NaN, missing]))
    var rng = initRand(Seed)
    var r = record(newSeqWith(25, 200.0 + float64(rng.rand(-12..12))))
    r.pickMs[8] = 245
    result["own"] = judged(r)
    r.given = true
    r.geometry = RuleGeometry(ownSigmaMs: 8, ownComparable: 25)
    result["matching"] = judged(r)
    r.geometry.ownSigmaMs = 1
    result["misfit"] = judged(r)
    r.geometry.ownSigmaMs = 8
    r.modelMs = newSeqWith(25, 160.0)
    result["shifted"] = judged(r)
    r.given = false
    result["constant"] = judged(r)
    r.given = true
    r.modelMs = newSeqWith(25, 200.0)
    for i in 10..<r.pickMs.len:
      r.pickMs[i] = NaN
    result["tooFew"] = judged(r)

  block firstPass:
    var r = record(@[200.0, 201, 199, 218, 220, NaN, 200, 200, 181, 200, 200, 200,
      204, NaN, NaN, NaN, NaN])
    r.confidence[12] = 0.25
    r.interceptMs = 100
    r.geometry = RuleGeometry(guideWindowMs: 20, ownSigmaMs: 7,
      firstMs: @[200.0, 201, 199, 218, 220, 260, 200, 200, 181, 200, 200, 200,
        190, 600, 601, 78, 79], firstConf: newSeqWith(r.pickMs.len, 1.0))
    result["drift"] = judged(r)

  block lean:
    var r = record(newSeq[float64](24))
    for i, pick in r.pickMs.mpairs:
      pick = [236.0, 228, 188, 196][i mod 4]
      r.geometry.azimuth.add [0.0, PI / 2, PI, -PI / 2][i mod 4]
    result["lean"] = judged(r)
    r.given = true
    r.geometry.ownSigmaMs = 4
    result["leanMismatch"] = judged(r)
    for i in 0..<r.pickMs.len:
      r.geometry.azimuth[i] = float64(i) / 16
    r.geometry.azimuth[0] = missing
    r.geometry.ownSigmaMs = NaN
    r.given = false
    result["narrow"] = judged(r)

proc main*() =
  ## Record the synthetic inputs and rule results, or check both against the fixture.
  let actual = cases()
  when defined(recordParity):
    writeFile(Fixture, actual.pretty & "\n")
  else:
    let expected = parseFile(Fixture)
    doAssert actual.len == expected.len, "first-break case count changed"
    for name, sample in actual:
      doAssert sample == expected[name], "first-break parity changed in " & name

when isMainModule:
  main()
