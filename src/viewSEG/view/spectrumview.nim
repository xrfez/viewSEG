## What a spectrum window draws (`core/spectra`): its curves as a
## `CurvePlot`, amplitude against frequency from 0 Hz to Nyquist, in dB
## (0 dB at the larger peak of the raw and processed curves, so the two
## compare) or linear, and under them, thin and faint, the response the
## filters apply (on a grid of its own, measured through them: its gain 1
## at that 0 dB, at the larger peak when linear), drawn only when they
## reached some of the traces; and its lines of words: what it is of,
## what was left out, over which time.

import std/[math, sequtils, strutils]
import ../core/[orientation, phasepicture, spectra]
import curveplot, theme

const
  FloorDb* = -120.0 ## the lowest level a dB plot shows

func curveColours*(t: Theme): array[3, Rgba] =
  ## The raw curve's colour, the processed one's and the filters'
  ## response's: the theme's dimmed text, its accent, so the filtered curve
  ## stands out, and its second series colour (distinct from the accent,
  ## `deriveSeries`), so the response is told from the processed curve it
  ## runs along.
  [t.roles[rlTextDim], t.roles[rlAccent], t.series[1]]

type
  PlotKey* = object
    ## Everything of a window and a theme that its plots are made from: while it stays
    ## equal, `spectrumPlot`, `phasePlot` and `fftTracePlot` give the same again.
    gen: uint64 ## names the answer: no two that hold curves share one
    display: SpectrumDisplay
    waiting, traced: bool ## with `problem`, what an empty plot's note says
    problem: string
    colours: array[3, Rgba]

func plotKey*(w: SpectrumWindow; t: Theme): PlotKey =
  ## The key of `w`'s plots in theme `t`.
  PlotKey(gen: w.spectrum.gen, display: w.display, waiting: w.waiting,
    traced: w.traces.len > 0, problem: w.spectrum.problem, colours: curveColours(t))

func responseCurve(sp: Spectrum; db: bool; reference: float64; ink: Rgba): Curve =
  ## The response, under the data: a thin faint line in the response
  ## colour over a fainter shade down to the floor (its pass band reads as
  ## a lit area behind the curves);
  ## in dB its gain (0 dB at the top of the curves), clamped at the floor
  ## (and its name says so), linear its gain times the larger peak; the
  ## readout says its true gain in dB either way.
  let gainDb = dbOf(sp.response, 1.0, -1000)
  var ys = newSeq[float64](gainDb.len)
  var clamped = false
  for k in 0 ..< ys.len:
    ys[k] = if db: max(gainDb[k], FloorDb) else: sp.response[k] * reference
    if gainDb[k] < FloorDb: clamped = true
  let name = if db and clamped: "filter response (below " & valueText(FloorDb) &
                 " dB drawn at it)"
             else: "filter response"
  Curve(name: name, colour: Rgba(r: ink.r, g: ink.g, b: ink.b, a: 170), ys: ys,
    xs: sp.responseHz, reads: gainDb, unit: "dB", short: "response", width: 1.0,
    shadeTo: (if db: FloorDb else: 0.0))

func spectrumPlot*(w: SpectrumWindow; t: Theme; along = saX): CurvePlot =
  ## Window `w`'s curves, as its display asks: the raw one, the processed
  ## one (when the plot has filters), in dB or linear, the frequency axis
  ## linear or logarithmic.
  template sp: untyped = w.spectrum
  let db = w.display.scale == ssDb
  result = CurvePlot(xLabel: "Frequency (Hz)", xUnit: "Hz",
    yLabel: (if db: "Amplitude (dB)" else: "Amplitude"), yUnit: (if db: "dB" else: ""),
    logX: w.display.logFrequency, along: along, yFloor: (if db: FloorDb else: NaN))
  if sp.raw.len == 0:
    result.note = if sp.problem.len > 0: "No spectrum: " & sp.problem & "."
                  elif w.waiting: "Computing the spectrum..."
                  elif w.traces.len == 0: "Click a trace in the Seismic window to show its spectrum."
                  else: ""
    return
  result.xs = newSeq[float64](sp.raw.len)
  for k in 0 ..< sp.raw.len: result.xs[k] = float64(k) * sp.binHz
  let reference = max(sp.raw.peakOf, sp.processed.peakOf)
  let colours = curveColours(t)
  template add(called: string; amps: seq[float64]; ink: Rgba) =
    # In dB drawn at the floor at least, read at its true level (none for an
    # amplitude of 0, as agents are told): the readout and the axis agree.
    result.curves.add Curve(name: called, colour: ink,
      ys: (if db: dbOf(amps, reference, FloorDb) else: amps),
      reads: (if db: amps.mapIt(levelDb(it, reference)) else: @[]),
      unit: (if db: "dB" else: ""))
  # In `drawnCurves`' order (the response first, so the data is drawn over
  # it), which the held cursor's curve counts in.
  for c in w.drawnCurves:
    case c
    of scResponse: result.curves.add sp.responseCurve(db, reference, colours[2])
    of scRaw: add("raw", sp.raw, colours[0])
    of scProcessed:
      # Of fewer traces than the raw curve when the filters passed some by:
      # the legend says so, as the two then differ by those traces too.
      let called = if sp.passedBy > 0: "processed (" & $sp.filtered & " of " & $sp.averaged &
                     ")"
                   else: "processed"
      add(called, sp.processed, colours[1])
  if result.curves.len == 0: result.note = "The curves are hidden: tick Raw, Processed or Response."

func fftTracePlot*(sp: Spectrum; t: Theme): CurvePlot =
  ## The recorded waveform, with the full trace fitted on the FFT's time axis.
  template trace: untyped = sp.trace
  result = CurvePlot(xLabel: "Time (ms)", xUnit: "ms", yLabel: "Amplitude",
    legend: false, xFloor: trace.firstMs - sp.dtMs / 2, xCeil: trace.lastMs + sp.dtMs / 2)
  if trace.samples.len > 0:
    result.xs = trace.times
    result.curves = @[Curve(name: "Trace " & $(trace.index + 1), colour: t.roles[rlAccent],
      ys: trace.samples)]

func spanInk*(t: Theme): Rgba =
  ## The lines on the recorded trace at the ends of the samples that entered the FFT: the
  ## theme's highlight, apart from the trace's accent, readable on the plot's background.
  readable(withAlpha(t.roles[rlHighlight], 255), t.roles[rlPlotBackground], InkContrast)

func phasePlot*(w: SpectrumWindow; t: Theme; along = saX): CurvePlot =
  ## A one-trace window's phase, in degrees against frequency, its raw and
  ## processed curves as its amplitude plot draws them, in the picture the
  ## window asks for. Below `PhaseFloorDb` of that curve's peak the phase
  ## is left out. Magnitude is drawn on a fixed 0 to 180 axis.
  template sp: untyped = w.spectrum
  let picture = w.display.phasePicture
  result = CurvePlot(xLabel: "Frequency (Hz)", xUnit: "Hz", yLabel: "Phase (degrees)",
    yUnit: "deg", logX: w.display.logFrequency, along: along)
  if picture == ppMagnitude: (result.yFloor, result.yCeil) = (0.0, 180.0)
  if not w.hasPhase: return
  result.xs = newSeq[float64](sp.rawPhase.len)
  for k in 0 ..< sp.rawPhase.len: result.xs[k] = float64(k) * sp.binHz
  let colours = curveColours(t)
  var named: seq[tuple[name: string; ms: float64]] = @[]
  template addPhase(called: string; wrapped, level: seq[float64]; finer: FinePhase; ink: Rgba) =
    if wrapped.len > 0:
      var drawn = drawnPhase(wrapped, shownAbove(level, PhaseFloorDb), result.xs, picture)
      if picture in {ppUnwrapped, ppDelayRemoved} and finer.phase.len > 0:
        # unwrapped on the finer grid, then read at the bins
        var fineHz = newSeq[float64](finer.phase.len)
        for j in 0 ..< fineHz.len: fineHz[j] = float64(j) * sp.binHz / float64(PhaseStep)
        let onFine = drawnPhase(finer.phase, shownAbove(finer.amp, PhaseFloorDb, level), fineHz, picture)
        drawn = (ys: onFine.ys.atBins(wrapped.len), signed: drawn.signed,
          delayMs: onFine.delayMs)
      var curve = Curve(name: called, colour: ink, ys: drawn.ys)
      if picture != ppSigned: curve.brackets = drawn.signed
      result.curves.add curve
      if picture == ppDelayRemoved: named.add (called, drawn.delayMs)
  if w.display.raw: addPhase("raw", sp.rawPhase, sp.raw, sp.rawFine, colours[0])
  if w.display.processed and sp.processedPhase.len > 0:
    addPhase("processed", sp.processedPhase, sp.processed, sp.processedFine, colours[1])
  var said: seq[string] = @[]
  for d in named:
    if not d.ms.isNaN:
      said.add (if named.len > 1: d.name & " " else: "") & delayWords(d.ms)
  if said.len > 0: result.aside = said.join("   ")

func timeText(sp: Spectrum): string =
  if sp.fromMs.isNaN: "" else: valueText(sp.fromMs) & " to " & valueText(sp.toMs) & " ms"

func summaryText*(w: SpectrumWindow): string =
  ## What the spectrum is of, in a line: "12 traces averaged (2 killed
  ## left out) · 0 to 3998 ms · 2 ms, Nyquist 250 Hz"; while it is computed,
  ## or when there is none, why.
  template sp: untyped = w.spectrum
  if sp.raw.len == 0:
    return if sp.problem.len > 0: "No spectrum: " & sp.problem
           elif w.waiting: "Computing..."
           elif w.traces.len == 0: "" # the plot says what to click
           else: "Nothing to show"
  result = if sp.averaged == 1: "1 trace" else: $sp.averaged & " traces averaged"
  var left: seq[string]
  if sp.killed > 0: left.add $sp.killed & " killed"
  if sp.dead > 0: left.add $sp.dead & " dead"
  if sp.failed > 0: left.add $sp.failed & " unreadable or empty"
  if sp.atOtherInterval > 0: left.add $sp.atOtherInterval & " at another interval"
  if left.len > 0: result.add " (" & left.join(", ") & " left out)"
  if w.chosenCount > w.traces.len:
    result.add ", spread evenly over the " & $w.chosenCount & " " &
      (if w.chosen == soVisible: "in view" else: "selected")
  result.add " · " & timeText(sp)
  result.add " · " & valueText(sp.dtMs) & " ms, Nyquist " & valueText(500 / sp.dtMs) & " Hz"
  if w.display.scale == ssDb:
    # Each window has a 0 dB of its own: which amplitude it is, so that two
    # windows (two records, two times) compare.
    let (raw, processed) = (sp.raw.peakOf, sp.processed.peakOf)
    if max(raw, processed) > 0:
      result.add " · 0 dB = amplitude " & valueText(max(raw, processed)) &
        (if processed > raw: " (processed peak)" else: " (raw peak)")
    else: result.add " · every amplitude is 0"
  if w.waiting: result.add " · updating..."
