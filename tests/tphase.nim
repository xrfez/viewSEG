## Phase pictures (`core/phasepicture`, and the Spectrum panel that draws
## them): the unwrapped line by default, the absolute value, the signed
## value, and that line with its delay taken off.
##
## - known phases: a straight line, a parabola, and a line with a gap, each
##   unwrapped back to what it was; the unwrap starts again after the gap
##   from the last drawn value, and does not follow a jump that sits in the
##   gap;
## - magnitude stays in 0 to 180; signed is the wrapped value, with the
##   gaps; the default picture is unwrapped (the Spectrum panel's);
## - an impulse's unwrapped phase follows its arrival time and a long sweep keeps
##   falling past half the FFT length. The FFT floor masks a band-limited pulse.
## - an impulse's delay-removed phase is flat, and the delay it reports is
##   the impulse's time;
## - the sample pilot (`samples/vib/vib_uncorrelated.sgd`, the source
##   reference) has an unwrapped phase that falls smoothly inside 8 to 80 Hz
##   and is absent outside that band.
##
## Seen to fail: with `unwrapPhase` adjusting a bin but not keeping the
## offset for the next, "parabola at 15: 180.0"; with the disabled spectrum
## boxes still given the stored flag, the GUI test's "processed drawn
## ticked while no filter is on".

import std/[assertions, math, os, strutils]
import parseSEG
import viewSEG/core/[phasepicture, spectra]
import viewSEG/view/[spectrumview, theme]

func near(a, b, tol: float64): bool = abs(a - b) <= tol

func wrap(p: float64): float64 =
  result = p
  while result > 180: result -= 360
  while result <= -180: result += 360

proc oneTrace(x: seq[float32]; dtMs: float64): SpectrumWindow =
  var sum = initSpectrumSum(dtMs, x.len)
  let fine = sum.phaseOf(x)
  SpectrumWindow(id: LiveSpectrum, display: SpectrumDisplay(phase: true), spectrum: Spectrum(
    binHz: sum.binHz, raw: fine.amp.atBins(sum.bins), rawPhase: fine.phase.atBins(sum.bins),
    rawFine: fine, averaged: 1))

proc main*() =
  const DtMs = 2.0

  block unwrapKnown:
    # A line that crosses 180 once, and a parabola that crosses it many times.
    var line, shown = newSeq[float64](8)
    var on = newSeq[bool](8)
    for k in 0 ..< 8:
      line[k] = wrap(20.0 * float64(k))
      on[k] = true
    let got = unwrapPhase(line, on)
    for k in 0 ..< 8:
      doAssert near(got[k], 20.0 * float64(k), 1e-9), "unwrapped " & $got[k] &
        ", want " & $(20.0 * float64(k))
    var quad = newSeq[float64](30)
    var qOn = newSeq[bool](30)
    for k in 0 ..< 30:
      quad[k] = wrap(-0.8 * float64(k * k))
      qOn[k] = true
    let q = unwrapPhase(quad, qOn)
    for k in 0 ..< 30:
      doAssert near(q[k], -0.8 * float64(k * k), 1e-6), "parabola at " & $k & ": " & $q[k]

  block unwrapGap:
    # 0, a hidden 179, then -179. Continuing from 0, -179 stays -179. Drawing
    # the hidden bin carries the offset on, and -179 becomes 181.
    let wrapped = [0.0, 179.0, -179.0]
    let got = unwrapPhase(wrapped, [true, false, true])
    doAssert got[1].isNaN, "the gap was drawn"
    doAssert near(got[0], 0, 1e-9)
    doAssert near(got[2], -179, 1e-6), "after the gap: " & $got[2] & ", want -179.0"
    let through = unwrapPhase(wrapped, [true, true, true])
    doAssert near(through[1], 179, 1e-6) and near(through[2], 181, 1e-6), $through

  block pictures:
    let wrapped = [10.0, 170.0, -170.0, -20.0, 5.0]
    let shown = [true, true, false, true, true]
    let hz = [0.0, 1.0, 2.0, 3.0, 4.0]
    let mag = drawnPhase(wrapped, shown, hz, ppMagnitude)
    for y in mag.ys:
      doAssert y.isNaN or (y >= -1e-6 and y <= 180 + 1e-4), "magnitude " & $y &
        " is outside 0..180"
    doAssert mag.ys[2].isNaN and near(mag.ys[1], 170, 1e-9) and near(mag.ys[3], 20, 1e-9)
    let signed = drawnPhase(wrapped, shown, hz, ppSigned)
    doAssert near(signed.ys[1], 170, 1e-9) and signed.ys[2].isNaN and
      near(signed.ys[3], -20, 1e-9)
    let unwrapped = drawnPhase(wrapped, shown, hz, ppUnwrapped)
    doAssert unwrapped.ys[2].isNaN
    doAssert near(unwrapped.ys[3], -20, 1e-6) or near(unwrapped.ys[3], 340, 1e-6)
    doAssert PhasePicture(0) == ppUnwrapped, "the default is not unwrapped"
    doAssert SpectrumDisplay().phasePicture == ppUnwrapped,
      "the spectrum display does not default to unwrapped"

  block delayOfAnImpulse:
    let n = 512
    let m = 40
    var x = newSeq[float32](n)
    x[m] = 1
    var fft = oneTrace(x, DtMs)
    fft.display.phasePicture = ppDelayRemoved
    let r = fft.phasePlot(EverforestDark)
    let ph = r.curves[0].ys
    var nDrawn = 0
    let hz = r.xs
    for k, y in ph:
      if not y.isNaN:
        inc nDrawn
        # (removing the mean adds a sinc, 1/(π·f·T) radians of the impulse's flat amplitude)
        let slack = 1.0 + 2 * 360 / (PI * PI * hz[k] * 1.024)
        doAssert abs(y) < slack, "residual " & $y & " after the delay was taken off"
    doAssert nDrawn > 10
    doAssert "delay 80.0 ms" in r.aside, r.aside
    fft.display.phasePicture = ppMagnitude
    let mag = fft.phasePlot(EverforestDark)
    doAssert mag.yFloor == 0 and mag.yCeil == 180, "FFT magnitude axis is not 0..180"
    for y in mag.curves[0].ys:
      doAssert y.isNaN or (y >= -1e-6 and y <= 180 + 1e-4), $y
    doAssert mag.aside.len == 0, mag.aside

  block pilotOfTheSample:
    let path = currentSourcePath().parentDir.parentDir / "samples" / "vib" /
      "vib_uncorrelated.sgd"
    var f = openSeismic(path, keys = true)
    var pilot = -1
    for i in 0 ..< f.len:
      if not f.traceKeys(i).isSeismic and f.traceEntry(i).channelSetIndex == 1:
        pilot = i
    doAssert pilot >= 0, "no pilot trace"
    let dtMs = f.traceKeys(pilot).intervalUs / 1000
    let samples = f.readTraces(pilot .. pilot)
    var x = newSeq[float32](samples.shape[1])
    for i in 0 ..< x.len: x[i] = samples[0, i]
    f.close()
    var fft = oneTrace(x, dtMs)
    let r = fft.phasePlot(EverforestDark)
    let hz = r.xs
    let ph = r.curves[0].ys
    var last = Inf
    var lastHz = 0.0
    var inside = 0
    for k in 0 ..< hz.len:
      let inBand = hz[k] >= 8.0 and hz[k] <= 80.0
      if inBand:
        doAssert not ph[k].isNaN, "no phase at " & $hz[k] & " Hz"
        if last < Inf:
          doAssert ph[k] < last, "the phase rises from " & $last & " at " & $lastHz &
            " to " & $ph[k] & " at " & $hz[k]
          let slope = (last - ph[k]) / (hz[k] - lastHz)
          doAssert slope < 8000, "a jump of " & $slope & " deg/Hz at " & $hz[k]
        (last, lastHz) = (ph[k], hz[k])
        inc inside
      elif hz[k] > 100.0:
        doAssert ph[k].isNaN, "a phase at " & $hz[k] & " Hz, outside the sweep"
    doAssert inside > 50, "only " & $inside & " bins inside 8-80 Hz"
    fft.display.phasePicture = ppMagnitude
    let mag = fft.phasePlot(EverforestDark)
    for y in mag.curves[0].ys:
      doAssert y.isNaN or (y >= -1e-6 and y <= 180 + 1e-4), $y

  block phaseOfAnImpulse:
    let n = 512
    let m = 37
    var x = newSeq[float32](n)
    x[m] = 1
    # The impulse's spectrum is flat away from DC, so its phase is a line.
    var fft = oneTrace(x, DtMs)
    let r = fft.phasePlot(EverforestDark)
    let hz = r.xs
    let ph = r.curves[0].ys
    # The trace's mean is removed: that adds the boxcar's sinc, whose size against
    # the impulse's flat amplitude is 1/(π·f·T) radians at most.
    let span = float64(n) * DtMs / 1000
    for k in 1 ..< hz.len - 1:
      let want = -360 * hz[k] * float64(m) * DtMs / 1000
      let slack = 1e-3 + 360 / (PI * PI * hz[k] * span)
      doAssert abs(ph[k] - want) <= slack,
        "phase at " & $hz[k] & " Hz: " & $ph[k] & ", want " & $want
    fft.display.phasePicture = ppSigned
    let wrapped = fft.phasePlot(EverforestDark)
    var lo, hi = 0.0
    for v in wrapped.curves[0].ys:
      if not v.isNaN:
        lo = min(lo, v)
        hi = max(hi, v)
    doAssert hi - lo <= 360 + 1e-3, "the signed picture spans a turn at most: " & $(lo, hi)
    # A band-limited pulse has no phase below the FFT's floor.
    var y = newSeq[float32](n)
    for i in 0 ..< n:
      let t = (float64(i - 200) * DtMs / 1000) * PI * 25
      y[i] = float32((1 - 2 * t * t) * exp(-t * t)) # a 25 Hz Ricker
    let ricker = oneTrace(y, DtMs)
    let db = ricker.spectrumPlot(EverforestDark).curves[0].ys
    let yp = ricker.phasePlot(EverforestDark).curves[0].ys
    var shown, hidden = 0
    for k in 0 ..< db.len:
      if db[k] >= PhaseFloorDb:
        doAssert not yp[k].isNaN
        inc shown
      else:
        doAssert yp[k].isNaN, "a phase at " & $db[k] & " dB"
        inc hidden
    doAssert shown > 5 and hidden > 5, $(shown, hidden)
    doAssert unwrapPhase([170.0, -170, -150, 170], [true, true, true, true]) ==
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
    let r = oneTrace(x, DtMs).phasePlot(EverforestDark)
    let hz = r.xs
    let ph = r.curves[0].ys
    var last = NaN
    var lastHz = NaN
    var shown = 0
    for k in 0 ..< hz.len:
      if hz[k] >= 12 and hz[k] <= 100:
        doAssert not ph[k].isNaN, "no FFT phase at " & $hz[k] & " Hz"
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

  echo "tphase: ok"

when isMainModule:
  main()
