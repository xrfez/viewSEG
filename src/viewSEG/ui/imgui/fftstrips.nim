## The FFT window's time plots share one horizontal range. Their source images
## and recorded samples are already prepared by the background readers.

import std/[math, options]
import imguin/cimgui
import ../../core/[analysis, explain, geometry, spectra]
import ../../view/[analysisview, curveplot, spectrumview, theme]
import explainmenu, heatplot, marks, style

type
  FftStripsUi* = object
    ## The time zoom and reduced Spectrogram image kept between draws of an FFT window.
    trace: tuple[session, index: int]
    bounds, time, amplitude, frequency: Span
    heat: HeatCache

const
  EdgeWidth = 2'f32 ## pixels of the line inside each end of the analysis span
  StripFlags = ImPlot_Flags_NoLegend.cint or ImPlot_Flags_NoMenus.cint or
    ImPlot_Flags_NoMouseText.cint

proc linkTime(ui: var FftStripsUi; bounds: Span) =
  ImPlot_SetupAxisLimitsConstraints(ImAxis_X1.cint, bounds.lo, bounds.hi)
  ImPlot_SetupAxisLinks(ImAxis_X1.cint, addr ui.time.lo, addr ui.time.hi)

proc fillTime(first, last: float32; pos, endPos: ImVec2_c; ink: Rgba) =
  ## Fills the plot area `pos`..`endPos` from the bottom to the top between two pixel columns.
  ImPlot_PushPlotClipRect(0)
  ImDrawList_AddRectFilled(ImPlot_GetPlotDrawList(), ImVec2_c(x: first, y: pos.y),
    ImVec2_c(x: last, y: endPos.y), u32(ink), 0, 0)
  ImPlot_PopPlotClipRect()

proc drawTrace*(ui: var FftStripsUi; w: SpectrumWindow; t: Theme; name: string; size: ImVec2_c;
    marks: var Marks) =
  ## Draws the recorded trace, the samples entering the FFT marked when they are part of it.
  template sp: untyped = w.spectrum
  let p = fftTracePlot(sp, t)
  if p.curves.len > 0:
    template c: untyped = p.curves[0]
    let bounds = p.xLimits
    let trace = (sp.trace.session, sp.trace.index)
    if ui.trace != trace or ui.bounds != bounds:
      ui.trace = trace
      ui.bounds = bounds
      ui.time = bounds
    let title = c.name & " (recorded)###" & name
    if ImPlot_BeginPlot(title.cstring, size, StripFlags):
      ImPlot_SetupAxes(p.xLabel.cstring, p.yLabel.cstring, 0, 0)
      ui.linkTime(bounds)
      var peak: float64
      let amplitude = p.yLimits(peak)
      if ui.amplitude != amplitude:
        ImPlot_SetupAxisLimits(ImAxis_Y1.cint, amplitude.lo, amplitude.hi, ImPlot_Cond_Always.cint)
        ui.amplitude = amplitude
      let pos = ImPlot_GetPlotPos()
      let area = ImPlot_GetPlotSize()
      let endPos = ImVec2_c(x: pos.x + area.x, y: pos.y + area.y)
      let span = sp.partSpan
      var first, last: float32
      if span.isSome:
        template pixelAt(ms: float64): float32 =
          round(ImPlot_PlotToPixels_double(ms, amplitude.lo, ImAxis_X1.cint, ImAxis_Y1.cint).x)
        first = pixelAt(span.get.lo)
        last = pixelAt(span.get.hi)
        fillTime(first, last, pos, endPos, withAlpha(t.roles[rlAccent], 38))
      ImPlot_SetNextLineStyle(vec4(c.colour), 1)
      ImPlot_PlotLine_doublePtrdoublePtr("##trace", addr p.xs[0], addr c.ys[0], cint(p.xs.len),
        0, 0, cint(sizeof(float64)))
      if span.isSome:
        # over the trace: a dense one fills the strip and would cover them
        fillTime(first, first + EdgeWidth, pos, endPos, t.spanInk)
        fillTime(last - EdgeWidth, last, pos, endPos, t.spanInk)
        marks.markRect(name & ".span", ImVec2_c(x: clamp(first, pos.x, endPos.x), y: pos.y),
          ImVec2_c(x: clamp(last, pos.x, endPos.x), y: endPos.y))
      marks.markRect(name & ".data", pos, endPos)
      notePlot(pos, area)
      ImPlot_EndPlot()
      explainMenu(name & ".explain", pos, t, marks, explainFftTrace(w))
  elif ImPlot_BeginPlot(("Recorded trace###" & name).cstring, size, StripFlags):
    ImPlot_SetupAxes("Time (ms)", "Amplitude", 0, 0)
    ImPlot_EndPlot()

proc drawSpectrogram*(ui: var FftStripsUi; sp: Spectrum; answer: AnalysisResult;
    params: AnalysisParams; cmap: ImPlotColormap; fileOpen: bool; name: string;
    size: ImVec2_c; t: Theme; marks: var Marks): string =
  ## Draws the packet's Spectrogram on the trace's time axis and returns its hover readout.
  let title = if sp.trace.samples.len > 0:
    "Spectrogram · trace " & $(sp.trace.index + 1)
  else:
    "Spectrogram"
  if ImPlot_BeginPlot((title & "###" & name).cstring, size, StripFlags):
    template img: untyped = answer.image
    ImPlot_SetupAxes("Time (ms)", "Frequency (Hz)", 0, 0)
    if sp.trace.samples.len > 0:
      ui.linkTime(ui.bounds)
    var pos, area: ImVec2_c
    if not img.isEmpty:
      let lo = img.y0 - img.dy / 2
      let hi = img.yOf(img.rows - 1) + img.dy / 2
      let frequency = Span(lo: lo, hi: hi)
      if ui.frequency != frequency:
        ImPlot_SetupAxisLimits(ImAxis_Y1.cint, lo, hi, ImPlot_Cond_Always.cint)
        ui.frequency = frequency
      ImPlot_SetupAxisLimitsConstraints(ImAxis_Y1.cint, lo, hi)
      pos = ImPlot_GetPlotPos()
      area = ImPlot_GetPlotSize()
      let shift = sp.trace.firstMs - sp.trace.fileStartMs
      ImPlot_PushColormap_PlotColormap(cmap)
      ui.heat.drawHeat(img, answer.gen, area, shift)
      ImPlot_PopColormap(1)
      marks.markRect(name & ".data", pos, ImVec2_c(x: pos.x + area.x, y: pos.y + area.y))
      if ImPlot_IsPlotHovered():
        let m = ImPlot_GetPlotMousePos(ImAxis_X1.cint, ImAxis_Y1.cint)
        let cell = img.cellAt(m.x - shift, m.y)
        if cell.x >= 0:
          result = valueText(img.xOf(cell.x) + shift) & " ms   " &
            valueText(img.yOf(cell.y)) & " Hz   " & valueText(img.valueAt(cell.x, cell.y)) & " dB"
    else:
      let words = if answer.problem.len > 0: answer.problem
        elif sp.trace.samples.len == 0: "No usable trace"
        elif not fileOpen: "The trace's file is closed"
        else: "Computing spectrogram..."
      let box = ImPlot_GetPlotLimits(ImAxis_X1.cint, ImAxis_Y1.cint)
      ImPlot_PlotText(words.cstring, (box.X.Min + box.X.Max) / 2, (box.Y.Min + box.Y.Max) / 2,
        ImVec2_c(), 0)
    ImPlot_EndPlot()
    if not img.isEmpty:
      notePlot(pos, area)
      explainMenu(name & ".explain", pos, t, marks, explainFftImage(sp, params))
