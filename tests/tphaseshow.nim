## Followed carries the phase difference across half turns and resumes after gaps.
## Absolute preserves the size and Signed stays around the circular mean.
##
## Seen to fail: with `shownPhase` returning `wrapTurn(v)` for Signed (the old wrapped
## picture), "signed is flat at 180" saw 180 and -180 alternate; with Absolute
## returning the signed value, "absolute never goes below 0" failed.
## The old default failed "Followed must be first". Without holding the last drawn
## value across a gap, the drift test loses its turns after a silent sample.

import std/[assertions, math, strutils]
import viewSEG/core/[analysis, phaseshow, plotoptions]
from viewSEG/view/curveplot import Curve, CurvePlot, readingOf, readoutText

proc main*() =
  block followed:
    let mode = psFollowed
    doAssert low(PhaseShow) == mode, "Followed must be first"
    let r = shownPhase([NaN, 530.0, -180.0, -170.0, -80.0, NaN, 10.0,
      100.0, -170.0, Inf, -80.0, NaN], mode)
    doAssert r.ys[0].isNaN and r.ys[5].isNaN and r.ys[9].isNaN and r.ys[11].isNaN,
      "missing points must leave gaps"
    doAssert r.ys[1..4] == @[170.0, 180.0, 190.0, 280.0], "start near zero and pass 180"
    doAssert r.ys[6..8] == @[370.0, 460.0, 550.0] and r.ys[10] == 640.0,
      "follow through 360 and resume from the last drawn value"
    doAssert r.signed[6] == 10.0 and r.signed[8] == -170.0, "brackets are within 180"
    let plot = CurvePlot(xs: @[0.0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], yUnit: "°",
      curves: @[Curve(name: "phase", ys: r.ys, brackets: r.signed)])
    doAssert "550.0 ° (signed -170.0)" in plot.readoutText(plot.readingOf(8)),
      "the cursor must report both phase values"
    doAssert meanText([170.0, -170.0, 0.0], mode) == "mean |phase| 113.3°",
      "Followed summaries use wrapped sizes"

  block rule:
    let alternating = [179.5, -179.5, 179.9, -179.9, 180.0, -180.0]
    let a = shownPhase(alternating, psAbsolute)
    for v in a.ys: doAssert v >= 0 and v <= 180, "absolute never goes below 0: " & $v
    let s = shownPhase(alternating, psSigned)
    for v in s.ys:
      doAssert abs(abs(v) - 180) < 1.0 and v * s.ys[0] > 0, "signed is flat at 180: " & $v
    let near0 = shownPhase([1.0, -1.0, 0.5], psSigned)
    for k, v in [1.0, -1.0, 0.5]:
      doAssert abs(near0.ys[k] - v) < 1e-9, "around 0 the signed value is as it was"
    doAssert shownPhase([NaN, 10.0], psSigned).ys[0].isNaN
    doAssert meanText([10.0, -20.0], psAbsolute) == "mean |phase| 15.0°"
    doAssert meanText([179.0, -179.0], psSigned) in ["mean 180.0°", "mean -180.0°"]
    doAssert meanText([NaN], psSigned) == ""

  block envelopeReversed:
    var sweep = newSeq[float32](2000)
    for i in 0 ..< sweep.len:
      let t = float64(i) * 0.002
      sweep[i] = float32(sin(2 * PI * (8 * t + 12 * t * t)))
    var rev = newSeq[float32](sweep.len)
    for i in 0 ..< sweep.len: rev[i] = -sweep[i] + float32(0.001 * sin(float64(i)))
    for mode in PhaseShow:
      let r = envelopeOf(rev, "rev", 2.0, 0.0, AnalysisParams(phaseShow: mode), sweep, "ref")
      var n = 0
      var first = 0.0
      for v in r.plots[1].curves[0].ys:
        if not v.isNaN:
          inc n
          if n == 1: first = v
          doAssert abs(abs(v) - 180) < 10 and v * first > 0,
            $mode & " is flat near 180, not alternating: " & $v
      doAssert n > 500
      doAssert ("|phase|" in r.plots[1].aside) == (mode != psSigned), r.plots[1].aside

  block correlationItself:
    var x = newSeq[float32](1000)
    var seed = 12345'u32
    for i in 0 ..< x.len: # broadband, so many bins carry a phase
      seed = seed * 1664525'u32 + 1013904223'u32
      x[i] = float32(int(seed shr 16) mod 2001 - 1000) / 1000

    var y = x
    for i in 0 ..< y.len: y[i] = -x[i] # reversed
    for mode in PhaseShow:
      let r = correlationOf([("rev", y)], x, "ref", 2.0, AnalysisParams(phaseShow: mode))
      doAssert r.problem == "", r.problem
      var n, near = 0
      for v in r.plots[2].curves[0].ys:
        if not v.isNaN:
          inc n
          if abs(abs(v) - 180) < 30: inc near
          if mode == psAbsolute: doAssert v >= 0 and v <= 180, $v
      doAssert n > 5 and near * 10 >= n * 9, $mode & ": " & $(near, n)
      doAssert r.table[0][4] == (if mode == psSigned: "Phase, circular mean (°)"
        else: "Mean |phase| (°)")
      if mode == psFollowed:
        let phase = r.plots[2]
        doAssert phase.curves[0].brackets.len == phase.xs.len, "correlation signed readout missing"
        let absolute = correlationOf([("rev", y)], x, "ref", 2.0,
          AnalysisParams(phaseShow: psAbsolute))
        doAssert r.table == absolute.table, "Followed changed the correlation table"

  block options:
    var p = AnalysisParams(phaseShow: psSigned)
    var o = PlotOptions()
    for v in [avEnvelope, avCorrelation, avVibrator]:
      o.remember(v, p)
      doAssert o.applied(v, AnalysisParams()).phaseShow == psSigned, $v
      doAssert builtin(v, p).phaseShow == psFollowed, "Reset options: Followed, " & $v

  block envelopeDelay:
    var sweep, delayed = newSeq[float32](4000)
    const Delay = 28
    for i in 250..<sweep.len:
      let t = float64(i - 250) * 0.002
      let taper = clamp(min(t, 7.0 - t) / 0.25, 0.0, 1.0)
      sweep[i] = float32(taper * taper * sin(2 * PI * (8 * t + 6 * t * t)))
      if i >= 250 + Delay: delayed[i] = sweep[i - Delay]
    let inStep = envelopeOf(sweep, "in step", 2.0, 0.0, reference = sweep)
    let flat = inStep.plots[1]
    doAssert flat.yLo == -10 and flat.yHi == 10, "in step needs the minimum phase height"
    let r = envelopeOf(delayed, "late", 2.0, 0.0, reference = sweep)
    let phase = r.plots[1]
    let c = phase.curves[0]
    doAssert c.ys[40].isNaN, "silent start should be gated out"
    doAssert abs(c.ys[900] - c.ys[3400]) > 720, "the delay must show more than two turns"
    for v in c.ys:
      if not v.isNaN:
        doAssert v in phase.yLo..phase.yHi, "the Envelope axis clipped a followed value"
    doAssert c.brackets.len == c.ys.len, "the followed Envelope needs a signed readout"
    var largest = 0.0
    for v in c.brackets: largest = max(largest, abs(v))
    doAssert ", largest |phase| " & formatFloat(largest, ffDecimal, 1) & "°" in phase.aside,
      "the Envelope's largest phase must be a wrapped size"

when isMainModule: main()
