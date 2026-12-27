## The FFT window's recorded trace uses samples prepared by the spectrum reader.

import std/[math, options]
import imguin/cimgui
import ../../core/[explain, geometry, spectra]
import ../../view/[curveplot, spectrumview, theme]
import explainmenu, marks, style

type
  TraceView = tuple[lo, hi: float64; columns: int] ## the time on show and its pixels

  FftStripsUi* = object
    ## The recorded trace and its axes, kept between draws of an FFT window.
    trace: tuple[session, index: int]
    bounds, time, amplitude: Span
    key: PlotKey         ## what `plot` was made from
    plot: CurvePlot      ## every sample
    fitted: Span         ## its value limits
    screen: seq[Curve]   ## what ImPlot is handed: `plot` thinned to the pixel columns
    screenOf: TraceView  ## the view `screen` was made for
    made*, thinned*: int ## times `plot` and `screen` were made (tests)
    points*: int         ## points of the trace handed to ImPlot last (tests)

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
  let key = plotKey(w, t)
  if ui.key != key:
    ui.key = key
    ui.plot = fftTracePlot(sp, t)
    ui.fitted = ui.plot.yLimits
    ui.screenOf.columns = 0 # the screen copy is of the plot that went
    inc ui.made
  template p: untyped = ui.plot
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
      let amplitude = ui.fitted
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
      let seen = ImPlot_GetPlotLimits(ImAxis_X1.cint, ImAxis_Y1.cint).X
      let view: TraceView = (float64(seen.Min), float64(seen.Max),
        max(1, int(area.x * igGetIO_Nil().DisplayFramebufferScale.x)))
      if ui.screenOf != view:
        ui.screenOf = view
        # two points a column, its minimum and its maximum; a sample beyond each end, so that
        # zoomed in between two samples their line still crosses
        ui.screen = p.forScreen(view.lo - sp.dtMs, view.hi + sp.dtMs, 2 * view.columns)
        inc ui.thinned
      ui.points = ui.screen[0].ys.len
      if ui.points > 0:
        ImPlot_SetNextLineStyle(vec4(c.colour), 1)
        ImPlot_PlotLine_doublePtrdoublePtr("##trace", addr ui.screen[0].xs[0],
          addr ui.screen[0].ys[0], cint(ui.points), 0, 0, cint(sizeof(float64)))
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
