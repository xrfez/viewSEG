## The screen reducer keeps a break where a missing run spans a pixel.
## With only the extrema of each bin kept, "a mixed bin bridged the gap".
## Without measuring on the logarithmic axis, the logarithmic case bridges its gap.
## Without checking the log range, "a range starting at zero lost its break".
## Without checking for zero width, "a zero-width view kept subpixel gaps".
## Without the pixel cutoff, "a subpixel gap stayed open". Without keeping edge
## gaps, "the left edge lost its break" or "the right edge lost its break".
## With a strict cutoff, "a one-pixel gap closed".

import std/[assertions, math]
import viewSEG/core/[analysis, vibanalysis]
import viewSEG/view/[analysisview, curveplot, theme]

proc checkBreak(d: Curve; first, last: float64; context: string) =
  var left, gap, right = false
  for i, x in d.xs:
    if x < first and abs(d.ys[i]) < Inf: left = true
    if x in first..last and d.ys[i].isNaN: gap = true
    if x > last and abs(d.ys[i]) < Inf: right = true
  doAssert left and gap and right, context

proc checkPhase(plot: CurvePlot; name: string) =
  let ys = plot.curves[0].ys
  let xs = plot.xs
  var before = -1
  var first = 0
  var count = 0
  for i, y in ys:
    if abs(y) < Inf:
      if before >= 0 and i - before - 1 > count:
        first = before + 1
        count = i - first
      before = i
  doAssert count > 0, name & " needs a phase gap between finite values"
  let last = first + count - 1
  let middle = first + count div 2
  doAssert plot.readingAt(xs[middle]).values[0].isNaN, name & " hover read through the gap"
  for px in [300, 500, 1500]:
    plot.forScreen(xs[0], xs[^1], px)[0].checkBreak(xs[first], xs[last],
      name & " bridged a gap at " & $px & " pixels")
    plot.forScreen(xs[first - 1], xs[last + 1], px)[0].checkBreak(xs[first], xs[last],
      name & " bridged a gap after zooming")

proc main*() =
  block mixedBins:
    const last = 6000
    for logX in [false, true]:
      var xs = newSeq[float64](last + 1)
      for i in 0..last:
        xs[i] = if logX: exp(float64(i) / 100) else: float64(i)
      for px in [300, 500, 1500]:
        let bin = 2 * last div px + 1
        let first = 2 * bin + 1
        let after = first + last div px
        var ys = newSeq[float64](xs.len)
        ys[first - 1] = 1
        ys[after] = -1
        for i in first..<after:
          ys[i] = NaN
        let c = Curve(xs: xs, ys: ys, reads: ys, brackets: ys)
        let p = CurvePlot(curves: @[c], logX: logX)
        let draw = p.forScreen(xs[0], xs[^1], px)[0]
        draw.checkBreak(xs[first], xs[after - 1],
          "a mixed bin bridged the gap at " & $px & " pixels, log X " & $logX)
        doAssert draw.xs.len == draw.ys.len and draw.ys.len == draw.reads.len and
          draw.ys.len == draw.brackets.len, "gap marker fields are misaligned"
        let zoom = p.forScreen(xs[first - 1], xs[after], px)[0]
        doAssert zoom.ys[1] == 1 and zoom.ys[^2] == -1
        doAssert zoom.ys[2].isNaN and zoom.ys[^3].isNaN, "zoom lost the original gap"

  block edgesAndSubpixelGap:
    var p = CurvePlot(xs: newSeq[float64](21), curves: @[Curve(ys: newSeq[float64](21))])
    for i in 0..20: p.xs[i] = float64(i)
    p.curves[0].ys[1] = Inf
    p.curves[0].ys[10] = NaN
    p.curves[0].ys[19] = -Inf
    let draw = p.forScreen(1, 19, 4)[0]
    doAssert draw.xs[1] == 1 and draw.ys[1].isNaN, "the left edge lost its break"
    doAssert draw.xs[^2] == 19 and draw.ys[^2].isNaN, "the right edge lost its break"
    for i in 2 ..< draw.ys.high - 1:
      doAssert not draw.ys[i].isNaN, "a subpixel gap stayed open"
    doAssert p.forScreen(9, 11, 4)[0].ys[2].isNaN, "zoom lost the subpixel gap"

  block pixelBoundary:
    var p = CurvePlot(xs: newSeq[float64](21), curves: @[Curve(ys: newSeq[float64](21))])
    for i in 0..20: p.xs[i] = float64(i)
    for i in 6..9: p.curves[0].ys[i] = NaN
    p.forScreen(0, 20, 4)[0].checkBreak(6, 9, "a one-pixel gap closed")
    p.logX = true
    p.forScreen(0, 20, 4)[0].checkBreak(6, 9, "a range starting at zero lost its break")

  block zeroWidth:
    var p = CurvePlot(xs: newSeq[float64](20), curves: @[Curve(ys: newSeq[float64](20))])
    for i in 0..<20:
      if i mod 2 == 1: p.curves[0].ys[i] = NaN
    doAssert p.forScreen(0, 0, 4)[0].ys.len <= 5, "a zero-width view kept subpixel gaps"

  block analysisPlots:
    const n = 8192
    var sweep, interrupted, tones: seq[float32] = newSeq[float32](n)
    for i in 0..<n:
      let t = float64(i) / 1000
      sweep[i] = float32(sin(2 * PI * (8 * t + 5 * t * t)))
      if i notin 3700..4500: interrupted[i] = sweep[i]
      let cycle = 2 * PI * float64(i) / n
      tones[i] = float32(sin(256 * cycle) + sin(1024 * cycle))
    let envelope = envelopeOf(interrupted, "trace", 1, 0, AnalysisParams(), sweep, "reference")
    let corr = correlationOf([("trace", tones)], tones, "reference", 1, AnalysisParams())
    let roles = [vsReference: 0, vsGroundForce: 1, vsMass: -1, vsBaseplate: -1]
    let vib = vibratorOf([sweep, interrupted], ["reference", "force"], roles, 1,
      AnalysisParams(), exactTopHz = 90)
    envelope.curvePlots(EverforestDark)[1].checkPhase("Envelope")
    corr.curvePlots(EverforestDark)[2].checkPhase("Cross-correlation")
    vib.curvePlots(EverforestDark)[0].checkPhase("Vibrator")

when isMainModule:
  main()
