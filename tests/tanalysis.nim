## With frequency help in the Envelope note, the note still said "Frequency uses".
## The signal-analysis views' numbers (`core/analysis`), against what is
## known of synthetic traces, worked out apart:
##
## - spectrogram: a linear chirp (20 to 120 Hz over 2 s) peaks, frame by
##   frame, at the frequency it sweeps through at the frame's centre (to a
##   bin), and the image is in dB from its largest amplitude, 0 at the top;
## - envelope: of `A(t)·cos(2π·f·t)` with a slow Gaussian `A`, the envelope
##   is `A` and the instantaneous frequency `f` away from the ends;
## - phase spectrum: an impulse at sample m has the phase `-360·f·m·dt`
##   (degrees, unwrapped) where the amplitude is within the threshold, and
##   none (NaN) where it is not; wrapped, it stays within ±180; of a linear
##   sweep over most of its trace, the unwrapped phase falls all the way
##   and by the sweep's own amount;
## - cross-correlation: a Ricker wavelet delayed 40 ms against itself peaks
##   at +40 ms, scaled by 0.5 its amplitude ratio is -6 dB in band, and
##   none is given where the reference has no energy (past 150 Hz).
##
## - envelope, faded: a 20 to 60 Hz sweep whose amplitude falls 100 dB over
##   its length has no instantaneous frequency below the envelope floor,
##   and the frequencies it has stay in the sweep's band;
## - envelope, noisy tail: an 8 to 110 Hz sweep leaves gaps after the sweep
##   in the frequency and reference phase plots, and the largest phase
##   difference comes from the part drawn.
##
## Seen to fail: with the frames' times taken at their start rather than
## their centre, "frame 4: peak 31.25 Hz, the chirp at 17.6"; with the
## instantaneous frequency not divided by the two samples' span, "frequency
## 60.00009145758993 at 1000.0 ms, want 30.0"; with the unwrap's offset not
## kept between bins, "phase at 6.8359375 Hz: 177.89..., want -182.109375";
## with the comparison not cut to the reference's band, "a ratio at 150.39
## Hz: -6.02" (noise read as a ratio); with the phase's transform not
## zero-padded (the power of two past the trace), "the phase rises from
## -102735.49838558499 at 77.63671875 Hz to -102555.57570173252 at
## 77.69775390625 Hz" (the unwrap aliases past half the trace's length);
## with the spectrogram's mean not removed, "a direct-current offset changed
## the spectrogram: peak at 7.8125 Hz"; with an empty trace left out of the
## average, "the spectrogram used 1 traces, not 2"; with a short trace's
## samples not copied, "a short trace was left out of the average".
## With a line per trace in a correlation's note, "the cross-correlation note ... was ..."
## for eight traces; with the plot's filters joined to a note, the same for the
## spectrogram once a band-pass is on. With a line for each copy of the reference, "two
## copies of the reference"; with a line for a trace of no clear match, "two traces with no
## clear match"; with what the filters did not do joined to the note, not the warning,
## "this trace uses its own filter instead of the plot's:  / " (an empty warning).
## With the verdicts left out of Best match, a peak beyond the lags read "-" and
## a weak match was just a number. With only undrawn copies marked, two copies
## of the reference had plain trace names.

import std/[assertions, json, math, os, sequtils, strutils]
import parseSEG
from processSEG/synth import addNoise
import viewSEG/core/[analysis, processing, state]
from viewSEG/core/explain import ExplainFacts, explain, pkInstFrequency, pkInstPhase
from viewSEG/ui/imgui/plotviews import entry, tip
from viewSEG/remote/tools import stateReport
from viewSEG/remote/toolargs import Frontend
import utils/[chosenref, fixtures, waiting]

const DtMs = 2.0

func near(a, b, tol: float64): bool = abs(a - b) <= tol

const
  NotedViews = [avSpectrogram, avEnvelope, avPhase, avCorrelation]
  CorrelationAt = 3 ## where `NotedViews` has the correlation

proc plotResults(st: var AppState; first, count: int; filtered: bool): seq[AnalysisResult] =
  ## What a window of each of `NotedViews` answers for `count` traces from `first`, in
  ## that order; the windows are closed again. With `filtered`, each window names the
  ## plot's filters, as the line above its note draws them.
  var traces: seq[int] = @[]
  for t in first ..< first + count: traces.add t
  for view in NotedViews:
    st.apply Command(kind: ckOpenPlot, plotView: view, plotTraces: traces)
  doAssert waitUntil((discard st.drainInbox(); st.plots.len == NotedViews.len and
    st.plots.allIt(it.result.gen > 0 and not it.waiting))), "a plot did not answer"
  result = @[]
  for w in st.plots:
    doAssert w.result.problem == "", $w.view & ": " & w.result.problem
    doAssert ("20-25" in w.filters) == filtered, $w.view & " names the filters: " & w.filters
    # against a reference nothing is filtered, and the line does not say it was
    let raw = w.view in [avEnvelope, avCorrelation]
    doAssert ("filters: 20-25" in w.headLine) == (filtered and not raw), $w.view &
      " draws above its note: " & w.headLine
    result.add w.result
  # an agent reads the same note, and each trace's match and shift in the `table` alone
  let read = parseJson(parseJson(st.stateReport(Frontend(), """{"parts":["plots"]}"""))[
    "content"][0]["text"].getStr)["plots"]
  for i, w in st.plots:
    doAssert read[i]["note"].getStr == w.result.note, $w.view & ": " & $read[i]["note"]
  let table = read[CorrelationAt]["table"]
  doAssert table.len == count + 1, $table
  for row in 1 .. count:
    doAssert table[row][1].getStr == st.plots[CorrelationAt].result.table[row][1] and
      table[row][2].getStr == "+" & $(2 * row) & ".0", $table[row]
  while st.plots.len > 0:
    st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)

proc main*() =

  block spectrogramRidge:
    let n = 1001 # 2 s
    var x = newSeq[float32](n)
    let (f0, f1, T) = (20.0, 120.0, 2.0)
    for i in 0 ..< n:
      let t = float64(i) * DtMs / 1000
      x[i] = float32(sin(2 * PI * (f0 * t + (f1 - f0) / (2 * T) * t * t)))
    let r = spectrogramOf([x], DtMs, 0, AnalysisParams(windowMs: 512, overlap: 90))
    doAssert r.problem == "", r.problem
    let img = r.image
    doAssert img.cols > 20 and img.rows > 20, $(img.cols, img.rows)
    var top = -Inf
    for v in img.values: top = max(top, float64(v))
    doAssert near(top, 0, 1e-6), "the image's largest is " & $top & " dB"
    # frames well inside the trace: the peak bin is the chirp's frequency at
    # the frame's centre
    for col in 4 ..< img.cols - 4:
      let t = (img.x0 + float64(col) * img.dx) / 1000
      let want = f0 + (f1 - f0) / T * t
      var best = 0
      for row in 0 ..< img.rows:
        if img.valueAt(col, row) > img.valueAt(col, best): best = row
      let got = img.y0 + float64(best) * img.dy
      doAssert near(got, want, 1.0 * img.dy), "frame " & $col & ": peak " & $got &
        " Hz, the chirp at " & $want
    # two traces: their power average
    let two = spectrogramOf([x, x], DtMs, 0, AnalysisParams())
    doAssert two.image.values == spectrogramOf([x], DtMs, 0, AnalysisParams()).image.values

  block spectrogramDirectCurrent:
    # a direct-current offset is removed before the transform, so it is not
    # the brightest row. Seen to fail: without the mean removed, "a
    # direct-current offset changed the spectrogram: peak at 7.8125 Hz".
    var x = newSeq[float32](256)
    for i in 0 ..< x.len:
      x[i] = float32(sin(2 * PI * 40 * float64(i) * DtMs / 1000))
    var y = x
    for v in y.mitems: v += 80
    let a = spectrogramOf([x], DtMs, 0, AnalysisParams())
    let b = spectrogramOf([y], DtMs, 0, AnalysisParams())
    doAssert a.problem == "" and b.problem == "", a.problem & b.problem
    proc peakHz(img: AnalysisImage): float64 =
      var (bc, br) = (0, 0)
      for c in 0 ..< img.cols:
        for r in 0 ..< img.rows:
          if img.valueAt(c, r) > img.valueAt(bc, br): (bc, br) = (c, r)
      img.y0 + float64(br) * img.dy
    let got = peakHz(b.image)
    doAssert near(got, peakHz(a.image), a.image.dy),
      "a direct-current offset changed the spectrogram: peak at " & $got & " Hz"

  block shortTraceInTheAverage:
    # a short or empty trace still enters the average (one zero if empty),
    # so the divisor stays the number of traces. Seen to fail: with an empty
    # trace left out, "the spectrogram used 1 traces, not 2"; with a short
    # trace's samples not copied, "a short trace was left out of the average".
    var x = newSeq[float32](128)
    for i in 0 ..< x.len: x[i] = float32(sin(float64(i) / 5))
    let one = spectrogramOf([x], DtMs, 0, AnalysisParams())
    let withShort = spectrogramOf([x, x[0 .. 2]], DtMs, 0, AnalysisParams())
    let withEmpty = spectrogramOf([x, newSeq[float32](0)], DtMs, 0, AnalysisParams())
    doAssert withShort.problem == "", withShort.problem
    doAssert withEmpty.problem == "", withEmpty.problem
    doAssert "2 traces" in withShort.note, withShort.note
    doAssert "2 traces" in withEmpty.note, withEmpty.note
    doAssert withShort.image.cols == one.image.cols and withShort.image.rows == one.image.rows
    # a zero trace only scales the average, which dB from the peak cancels
    doAssert withEmpty.image.values == one.image.values
    doAssert withShort.image.values != one.image.values, "a short trace was left out of the average"

  block envelopeOfAModulatedCosine:
    let n = 2001
    let f = 30.0
    var x = newSeq[float32](n)
    var a = newSeq[float64](n)
    for i in 0 ..< n:
      let t = float64(i) * DtMs
      a[i] = exp(-(((t - 2000) / 600) ^ 2))
      x[i] = float32(a[i] * cos(2 * PI * f * t / 1000))
    let r = envelopeOf(x, "trace 1", DtMs, 0)
    doAssert r.problem == "" and r.plots.len == 3
    let env = r.plots[0].curves[1].ys
    let freq = r.plots[2].curves[0].ys
    for i in countup(500, 1500, 50):
      doAssert near(env[i], a[i], 0.01), "envelope at " & $(float64(i) * DtMs) & " ms: " &
        $env[i] & ", want " & $a[i]
      doAssert near(freq[i], f, 0.2), "frequency " & $freq[i] & " at " & $(float64(i) * DtMs) &
        " ms, want " & $f
    doAssert r.plots[0].xs[10] == 20.0

  block envelopeWithoutASampleInterval:
    # Seen to fail: "analyticInto" asserts on a sample interval of 0 and the
    # envelope raises instead of reporting the problem.
    let x = @[1'f32, 0, -1, 0, 1, 0, -1, 0]
    let r = envelopeOf(x, "trace", 0.0, 0)
    doAssert r.problem == "the sample interval is not known", r.problem
    doAssert r.plots.len == 0

  block frequencyWhereTheSignalFades:
    # The phase of a signal below the floor is noise. With the floor disabled,
    # "frequency 35.43 at 1538.0 ms, where the envelope is 0.00979 of the peak".
    let n = 2001
    var x = newSeq[float32](n)
    for i in 0 ..< n:
      let t = float64(i) * DtMs / 1000
      x[i] = float32(exp(-2.88 * t) * cos(2 * PI * (20 * t + 5 * t * t)))
    let r = envelopeOf(x, "sweep", DtMs, 0)
    doAssert r.problem == "", r.problem
    let env = r.plots[0].curves[1].ys
    let freq = r.plots[2].curves[0].ys
    var peak = 0.0
    for e in env: peak = max(peak, e)
    let floor = pow(10.0, EnvelopeFloorDb / 20)
    for i in 0 ..< n:
      if env[i] < peak * floor:
        doAssert freq[i].isNaN, "frequency " & $freq[i] & " at " & $(float64(i) * DtMs) &
          " ms, where the envelope is " & $(env[i] / peak) & " of the peak"
      elif not freq[i].isNaN:
        doAssert freq[i] in 10.0 .. 70.0, "frequency " & $freq[i] & " at " &
          $(float64(i) * DtMs) & " ms, outside the sweep's band"
    doAssert freq[n - 1].isNaN
    doAssert not freq[n div 4].isNaN and abs(freq[n div 4] - 30) < 1,
      "frequency " & $freq[n div 4] & " at 1000 ms, want 30"

  block envelopeFrequencyWords:
    # Seen to fail with the old menu sentence: "the Envelope tooltip omits frequency".
    const guide = staticRead("../docs/plot-window.md")
    let note = envelopeOf([1'f32, 0, -1, 0], "trace", DtMs, 0).note
    doAssert "Frequency uses" notin note, note
    let options = EnvelopeFrequencyOptions
    let window = "±" & $options.halfWidthSamples & " samples"
    var floorDb = $(-options.floorDb)
    floorDb.removeSuffix(".0")
    let floor = "envelope is within " & floorDb & " dB of its peak"
    let agreement = "phase-step agreement is at least " & $options.minAgreement
    for (label, text) in [("frequency Explain", explain(pkInstFrequency)),
        ("plot-window guide", guide.splitWhitespace().join(" "))]:
      for words in [window, floor, agreement]:
        doAssert words in text, label & " is missing " & words
    let phaseExplain = explain(pkInstPhase, ExplainFacts(against: true))
    doAssert floor in phaseExplain and agreement in phaseExplain, phaseExplain
    doAssert "phase and frequency" in avEnvelope.entry.tip(true), "the Envelope tooltip omits frequency"

  block sweepWithANoisyTail:
    # With the old gate: 471 tail frequencies, top 249.8 Hz, largest difference 18.5°.
    # With agreement disabled: three tail frequencies, top 138.5 Hz.
    const
      sweepLen = 1500
      traceLen = 2048
    var clean, shifted = newSeq[float32](traceLen)
    for i in 0..<sweepLen:
      let t = float64(i) * DtMs / 1000
      let edge = min(float64(i) / 24, float64(sweepLen - 1 - i) / 48)
      let taper = 0.5 - 0.5 * cos(PI * min(edge, 1.0))
      let angle = 2 * PI * (8 * t + 17 * t * t) - PI / 4
      let offset = PI * (0.95 + 0.1 * float64(i) / float64(sweepLen))
      clean[i] = float32(taper * sin(angle))
      shifted[i] = float32(taper * sin(angle + offset))
    var noisy = clean
    noisy.toOpenArray(sweepLen, traceLen - 1).addNoise(pow(10.0, -50.0 / 20), seed = 11)
    let own = envelopeOf(noisy, "sweep", DtMs, 0)
    let compared = envelopeOf(noisy, "sweep", DtMs, 0, AnalysisParams(), clean, "clean sweep")
    doAssert own.problem == "" and compared.problem == "", own.problem & compared.problem
    var freqInside, freqTail, phaseInside, phaseTail, cleanInside = 0
    var top = -Inf
    var largest = 0.0
    let phasePlot = compared.plots[1]
    for i, hz in own.plots[2].curves[0].ys:
      if not hz.isNaN:
        if i < sweepLen: inc freqInside
        else: inc freqTail
        top = max(top, hz)
      let phase = phasePlot.curves[0].ys[i]
      if not phase.isNaN:
        if i < sweepLen: inc phaseInside
        else: inc phaseTail
        largest = max(largest, abs(phase))
      if i < sweepLen and not compared.plots[2].curves[1].ys[i].isNaN:
        inc cleanInside
    let counts = $freqInside & " frequency and " & $phaseInside & " phase samples inside, " &
      $freqTail & " frequency and " & $phaseTail & " phase samples in the tail, " &
      $cleanInside & " clean frequency samples inside, top " & $top & " Hz. " & phasePlot.aside
    echo counts
    doAssert freqTail == 0 and phaseTail == 0 and top < 120.0 and largest < 5.0, counts
    doAssert min(freqInside, min(phaseInside, cleanInside)) > 1450, counts
    let largestText = "largest " & formatFloat(largest, ffDecimal, 1) & "°"
    doAssert largestText in phasePlot.aside and largestText in compared.note, compared.note

    # Louder noise exceeds the envelope floor but fails agreement. Both traces must pass.
    # Seen to fail with either frequency check removed: phase drawn at that trace's gap.
    # With the centered window disabled: only 79 frequency gaps in the noisy tail.
    noisy = clean
    noisy.toOpenArray(sweepLen, traceLen - 1).addNoise(pow(10.0, -30.0 / 20), seed = 11)
    var tone = newSeq[float32](traceLen)
    for i in 0..<traceLen:
      tone[i] = float32(sin(2 * PI * 40 * float64(i) * DtMs / 1000))
    for noisyOnReference in [false, true]:
      let trace = if noisyOnReference: tone else: noisy
      let reference = if noisyOnReference: noisy else: tone
      let pair = envelopeOf(trace, "trace", DtMs, 0, AnalysisParams(), reference, "reference")
      let noisyIndex = ord(noisyOnReference)
      let freq = pair.plots[2].curves
      let phase = pair.plots[1].curves[0].ys
      let env = pair.plots[0].curves[1].ys
      let floor = max(env) * pow(10.0, EnvelopeFloorDb / 20)
      var gaps, aboveFloor = 0
      for i in sweepLen + EnvelopeFrequencyOptions.halfWidthSamples..<traceLen:
        if freq[noisyIndex].ys[i].isNaN and not freq[1 - noisyIndex].ys[i].isNaN:
          let side = if noisyOnReference: "reference" else: "trace"
          doAssert phase[i].isNaN, "phase drawn at a " & side & " frequency gap"
          inc gaps
          if not noisyOnReference and env[i] >= floor:
            inc aboveFloor
      doAssert gaps > 100, $gaps & " frequency gaps in the noisy tail"
      if not noisyOnReference:
        doAssert aboveFloor > 100, $aboveFloor & " frequency gaps above the floor"

    # Signed phase can cross 180° around its mean. The note follows the plotted values.
    # Seen to fail when the largest uses the wrapped phase: it misses values beyond 180°.
    let signed = envelopeOf(shifted, "shifted sweep", DtMs, 0,
      AnalysisParams(phaseShow: psSigned), clean, "clean sweep")
    var signedLargest = 0.0
    for phase in signed.plots[1].curves[0].ys:
      if not phase.isNaN:
        signedLargest = max(signedLargest, abs(phase))
    doAssert signedLargest > 185, "largest drawn signed phase " & $signedLargest
    let signedText = "largest " & formatFloat(signedLargest, ffDecimal, 1) & "°"
    doAssert signedText in signed.plots[1].aside and signedText in signed.note, signed.note

  block phaseOfAnImpulse:
    let n = 512
    let m = 37
    var x = newSeq[float32](n)
    x[m] = 1
    # an impulse's amplitude is flat: every bin within 20 dB, the phase a line
    let r = phaseOf(x, "impulse", DtMs, AnalysisParams(phaseWithinDb: 20,
      phasePicture: ppUnwrapped))
    doAssert r.problem == ""
    let hz = r.plots[1].xs
    let ph = r.plots[1].curves[0].ys
    # The trace's mean is removed: that adds the boxcar's sinc, whose size against
    # the impulse's flat amplitude is 1/(π·f·T) radians at most.
    let span = float64(n) * DtMs / 1000
    for k in 1 ..< hz.len - 1:
      let want = -360 * hz[k] * float64(m) * DtMs / 1000
      let slack = 1e-3 + 360 / (PI * PI * hz[k] * span)
      doAssert abs(ph[k] - want) <= slack,
        "phase at " & $hz[k] & " Hz: " & $ph[k] & ", want " & $want
    let wrapped = phaseOf(x, "impulse", DtMs, AnalysisParams(phasePicture: ppSigned))
    var lo, hi = 0.0
    for v in wrapped.plots[1].curves[0].ys:
      if not v.isNaN:
        lo = min(lo, v)
        hi = max(hi, v)
    doAssert hi - lo <= 360 + 1e-3, "the signed picture spans a turn at most: " & $(lo, hi)
    # a band-limited pulse: no phase where its amplitude is 20 dB under its peak
    var y = newSeq[float32](n)
    for i in 0 ..< n:
      let t = (float64(i - 200) * DtMs / 1000) * PI * 25
      y[i] = float32((1 - 2 * t * t) * exp(-t * t)) # a 25 Hz Ricker
    let rp = phaseOf(y, "ricker", DtMs, AnalysisParams(phaseWithinDb: 20))
    let db = rp.plots[0].curves[0].ys
    let yp = rp.plots[1].curves[0].ys
    var shown, hidden = 0
    for k in 0 ..< db.len:
      if db[k] >= -20:
        doAssert not yp[k].isNaN
        inc shown
      else:
        doAssert yp[k].isNaN, "a phase at " & $db[k] & " dB"
        inc hidden
    doAssert shown > 5 and hidden > 5, $(shown, hidden)
    doAssert unwrapWhere([170.0, -170, -150, 170], [true, true, true, true]) ==
      @[170.0, 190, 210, 170]

  block phaseOfALongSweep:
    # A linear up-sweep (8 to 110 Hz) over 12 s of a 12.5 s trace: frequency
    # f arrives at t(f) = 12·(f - 8)/102 s, so the phase falls with
    # frequency all the way (its slope is -360°·t(f)), steeper and steeper,
    # past half the trace's length: the unwrap must not alias there.
    let n = 6251
    let (f0, f1, T) = (8.0, 110.0, 12.0)
    var x = newSeq[float32](n)
    for i in 0 ..< n:
      let t = float64(i) * DtMs / 1000
      if t <= T:
        let taper = min(1.0, min(t, T - t) / 0.25) # 250 ms ramps
        x[i] = float32(taper * sin(2 * PI * (f0 * t + (f1 - f0) / (2 * T) * t * t)))
    let r = phaseOf(x, "sweep", DtMs, AnalysisParams(phaseWithinDb: 20,
      phasePicture: ppUnwrapped))
    doAssert r.problem == "", r.problem
    let hz = r.plots[1].xs
    let ph = r.plots[1].curves[0].ys
    var last = NaN
    var lastHz = NaN
    var shown = 0
    for k in 0 ..< hz.len:
      if not ph[k].isNaN:
        inc shown
        if not last.isNaN:
          doAssert ph[k] < last, "the phase rises from " & $last & " at " & $lastHz &
            " Hz to " & $ph[k] & " at " & $hz[k] & " Hz"
        (last, lastHz) = (ph[k], hz[k])
    doAssert shown > 100, $shown & " bins shown"
    # and it is the sweep's: from 12 to 100 Hz it falls by 360°·∫t(f)df,
    # within 1 %
    var at100 = -1
    for k in 0 ..< hz.len:
      if at100 < 0 and hz[k] >= 100: at100 = k
    var firstK = -1
    for k in 0 ..< hz.len:
      if firstK < 0 and not ph[k].isNaN and hz[k] >= 12: firstK = k
    proc integral(f: float64): float64 = T * (f - f0) * (f - f0) / (2 * (f1 - f0))
    let want = -360 * (integral(hz[at100]) - integral(hz[firstK]))
    let got = ph[at100] - ph[firstK]
    doAssert abs(got - want) < 0.01 * abs(want), "the phase falls " & $got & "° from " &
      $hz[firstK] & " to " & $hz[at100] & " Hz, the sweep's " & $want & "°"

  block correlationLag:
    let n = 1001
    var r, s, half = newSeq[float32](n)
    for i in 0 ..< n:
      let t = (float64(i - 300) * DtMs / 1000) * PI * 25
      r[i] = float32((1 - 2 * t * t) * exp(-t * t))
    for i in 0 ..< n:
      let j = i - 20 # 40 ms later
      s[i] = if j >= 0: r[j] else: 0
      half[i] = 0.5'f32 * r[i]
    let c = correlationOf([("delayed", s), ("half", half)], r, "the reference", DtMs,
      AnalysisParams(maxLagMs: 200))
    doAssert c.problem == "", c.problem
    doAssert c.plots.len == 3 and c.plots[0].curves.len == 4
    doAssert near(c.peakLagMs(0), 40, 1e-9), "peak at " & $c.peakLagMs(0) & " ms, want 40"
    doAssert near(c.peakLagMs(1), 0, 1e-9)
    # the half-amplitude copy: -6.02 dB where the reference has energy
    let hz = c.plots[1].xs
    let ratio = c.plots[1].curves[1].ys
    for k in 0 ..< hz.len:
      if hz[k] >= 15 and hz[k] <= 40:
        doAssert near(ratio[k], 20 * log10(0.5), 0.05), "ratio at " & $hz[k] & " Hz: " & $ratio[k]
    # where the reference has no energy (a 25 Hz Ricker at 150 Hz): no ratio, no phase
    for k in 0 ..< hz.len:
      if hz[k] >= 150:
        doAssert ratio[k].isNaN and c.plots[2].curves[1].ys[k].isNaN, "a ratio at " & $hz[k] &
          " Hz: " & $ratio[k]

  block noteIsTheSameForOneAndEightTraces:
    # Seen to fail on the notes as they were: eight traces' correlation note went on after
    # its first line with a packed code per trace ("1.00@+2.0ms/0° ..."), and with a
    # band-pass on, the spectrogram's note ended in "; through 20-25-35-40 Hz band-pass".
    const
      Short = "pilot"
      Long = "A stored reference whose name runs to sixty letters, 8-80 Hz"
    doAssert Long.len == 60
    withFixtures fx:
      var st = initAppState()
      # trace 1 is the sweep the references are stored from; each of the eight after it
      # is that sweep one sample later than the trace before
      var sweep = newSeq[float32](2000)
      for i in 0 ..< sweep.len:
        let t = float64(i) * DtMs / 1000
        sweep[i] = float32(sin(2 * PI * (8 * t + 9 * t * t)))
      let path = fx.dir / "nine.sgy"
      var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1,
        text: @["C01 viewSEG test: a sweep and eight later copies"]))
      for late in 0 .. 8:
        var k = initTraceKeys()
        (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, float64(late + 1), 0.0, 2000.0)
        k.status = tsLive
        var row = newSeq[float32](sweep.len)
        for i in late ..< row.len: row[i] = sweep[i - late]
        w.writeTrace(k, row)
      doAssert w.close().len == 0, "the sweeps were not written"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert waitUntil((discard st.drainInbox(); st.sessions.len == 1 and
        st.panel(MainPanel).laidOut)), "the file was not shown"
      let base = st.sessions[0].base
      let band = Processing(band: pbBandPass, f1: 20, f2: 25, f3: 35, f4: 40)
      var seen: array[2, seq[AnalysisResult]] # of one trace and of eight, as first read
      for name in [Short, Long]:
        discard st.chooseStored(fx.dir / "refs", base, name)
        for filters in [Processing(), band]:
          st.apply Command(kind: ckProcessing, panel: MainPanel, processing: filters)
          for n, count in [1, 8]:
            let label = name & (if filters.hasFilters: ", filtered, " else: ", ") & $count
            let got = st.plotResults(base + 1, count, filters.hasFilters)
            doAssert got[CorrelationAt].table.len == count + 1, label & ": " &
              $got[CorrelationAt].table
            doAssert name in got[CorrelationAt].plots[0].title, got[CorrelationAt].plots[0].title
            if seen[n].len == 0: seen[n] = got
            for i, r in got:
              doAssert r.note == seen[n][i].note, label & ": the " & $r.view & " note \"" &
                r.note & "\" was \"" & seen[n][i].note & "\""
              doAssert r.warning == seen[n][i].warning, label & ": the " & $r.view &
                " warning \"" & r.warning & "\" was \"" & seen[n][i].warning & "\""
      # one trace and eight: the same note but for the count of traces, and a
      # correlation's one trace has its match, shift and turn in a line of its own
      let (one, eight) = (seen[0], seen[1])
      doAssert eight[0].note == one[0].note & ", 8 traces", eight[0].note & " / " & one[0].note
      doAssert one[1].note.len > 0, "an envelope against a reference has no note"
      for i in [1, 2]:
        doAssert eight[i].note == one[i].note, $one[i].view & ": " & eight[i].note & " / " &
          one[i].note
      let lines = one[CorrelationAt].note.splitLines
      doAssert lines.len == 2 and "best match 1.00 at +2.0 ms" in lines[1],
        one[CorrelationAt].note
      doAssert eight[CorrelationAt].note == lines[0], eight[CorrelationAt].note
      for row in 1 .. 8:
        doAssert eight[CorrelationAt].table[row][1] == "1.00" and
          eight[CorrelationAt].table[row][2] == "+" & $(2 * row) & ".0",
          $eight[CorrelationAt].table[row]
      # With two traces the table carries the verdicts that a single trace's note gives.
      let copies = correlationOf([("a", sweep), ("b", sweep)], sweep, Short, DtMs,
        AnalysisParams())
      doAssert copies.note == lines[0], "two copies of the reference: " & copies.note
      doAssert copies.table[1][0] == "a (the reference)" and
        copies.table[2][0] == "b (the reference)", $copies.table
      var tones: array[2, seq[float32]]
      for k, hz in [180.0, 210.0]:
        tones[k] = newSeq[float32](sweep.len)
        for i in 0 ..< sweep.len: tones[k][i] = float32(sin(2 * PI * hz * float64(i) * DtMs / 1000))
      # A short span gives a weak peak no sidelobes to distinguish it from noise.
      for i in 0..<sweep.len: tones[0][i] += 0.06'f32 * sweep[i]
      let narrow = AnalysisParams(maxLagMs: 5)
      let unclear = correlationOf([("a", tones[0]), ("b", tones[1])], sweep, Short, DtMs,
        narrow)
      doAssert unclear.peakLagMs(0).isNaN and unclear.peakLagMs(1).isNaN, "a tone matches"
      doAssert unclear.note == "Time shifts shown: ±6.0 ms; sample interval 2.0 ms.", unclear.note
      doAssert unclear.table[1][1] == "no clear match (0.06)" and
        unclear.table[2][1] == "no clear match (0.00)", $unclear.table
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation,
        plotTraces: @[base + 1, base + 8], plotParams: narrow)
      doAssert waitUntil((discard st.drainInbox(); not st.plots[0].waiting))
      let pair = st.plots[0].result
      doAssert pair.problem == "", pair.problem
      doAssert pair.note == unclear.note, pair.note
      doAssert pair.table[1][1] == "1.00" and pair.table[1][2] == "+2.0" and
        pair.table[1][5] == "0", $pair.table[1]
      doAssert pair.table[2][1] == "no peak within ±6.0 ms: widen the time shifts" and
        pair.table[2][2] == "-" and pair.table[2][5] == "-", $pair.table[2]
      let read = parseJson(parseJson(st.stateReport(Frontend(), """{"parts":["plots"]}"""))[
        "content"][0]["text"].getStr)["plots"][0]
      doAssert read["table"] == %pair.table, $read["table"]
      st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)
      # what did not go as asked is a warning, and the note stays as it was: a trace's own
      # filter run instead of the plot's, then filters with no corner below Nyquist
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: band)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 1], on: true,
        processing: Processing(band: pbBandPass, f1: 30, f2: 35, f3: 45, f4: 50),
        filterPlace: fpInstead)
      for (filters, said) in [(band, insteadWords(1, 1)),
          (Processing(band: pbBandPass, f1: 300, f2: 310, f3: 320, f4: 330),
          "the filters (none of them below Nyquist) did not run")]:
        st.apply Command(kind: ckProcessing, panel: MainPanel, processing: filters)
        st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[base + 1])
        doAssert waitUntil((discard st.drainInbox(); st.plots.len == 1 and
          st.plots[0].result.gen > 0 and not st.plots[0].waiting)), "no answer"
        let r = st.plots[0].result
        doAssert r.problem == "" and r.warning == said, said & ": " & r.warning & " / " &
          r.problem
        doAssert r.note == one[0].note, said & ": the note is " & r.note
        st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)
        st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 1], on: false)
      st.shutdown()

  echo "tanalysis: ok"

when isMainModule:
  main()
