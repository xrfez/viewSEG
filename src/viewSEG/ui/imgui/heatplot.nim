## Shared rendering of analysis images in ImPlot.

import imguin/cimgui
import ../../core/[analysis, colourmaps]
import ../../view/analysisview
import style

type
  HeatMaps* = array[ColourMap, int]
    ## ImPlot's index of each density colour map plus one, or zero before registration.

  HeatCache* = object
    ## An image cut down to the plot's pixels (`reduceImage`), kept while what it
    ## was made from (the answer, the view, the plot's size) is the same.
    gen: uint64
    xShift: float64
    view: array[4, float64]
    pixels: array[2, int]
    cells*: ImageReduction ## Bins visible in the rendered plot.

proc colourMapOf*(maps: var HeatMaps; m: ColourMap): int =
  ## ImPlot's index of density colour map `m`, added once.
  if maps[m] == 0:
    let name = "viewSEG " & $m
    var index = int(ImPlot_GetColormapIndex(name.cstring))
    if index < 0:
      let lut = lutOf(m)
      var cols = newSeq[ImU32](lut.len)
      for i, c in lut: cols[i] = u32(c)
      index = int(ImPlot_AddColormap_U32Ptr(name.cstring, addr cols[0], cint(cols.len), false))
    maps[m] = index + 1
  maps[m] - 1

proc drawHeat*(cache: var HeatCache; img: AnalysisImage; gen: uint64; area: ImVec2_c;
    xShift = 0.0) =
  ## Draws the part in view, reduced to pixels and cached until the answer or view changes.
  ## A time-axis offset moves the displayed cells without changing the source image.
  let lim = ImPlot_GetPlotLimits(ImAxis_X1.cint, ImAxis_Y1.cint)
  let view = [lim.X.Min, lim.X.Max, lim.Y.Min, lim.Y.Max]
  let pixels = [max(1, int(area.x)), max(1, int(area.y))]
  if cache.gen != gen or cache.view != view or cache.pixels != pixels or cache.xShift != xShift:
    cache = HeatCache(gen: gen, view: view, pixels: pixels, xShift: xShift,
      cells: img.reduceImage(view[0] - xShift, view[1] - xShift, view[2], view[3],
        pixels[0], pixels[1]))
  template cut: untyped = cache.cells
  if cut.cols > 0:
    ImPlot_PlotHeatmap_FloatPtr("##image", addr cut.values[0], cint(cut.rows), cint(cut.cols),
      cdouble(img.lo), cdouble(img.hi), nil, ImPlotPoint_c(x: cut.xMin + xShift, y: cut.yMin),
      ImPlotPoint_c(x: cut.xMax + xShift, y: cut.yMax), 0)
