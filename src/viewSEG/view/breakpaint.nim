## The first-break overlay painted onto a picture of the plot's pixels: the same marks
## (`view/breakbars`) a frontend draws over the plot, as filled rectangles in the picture, so
## that a picture taken from the plot's own image (an agent's strip) shows the picks and the
## model without a toolkit's drawing. Every mark is axis-aligned.

import std/math
import ../core/[geometry, panels]
import breakbars

func blend(dst: var Rgba; src: Rgba; alpha: float32) =
  let a = clamp(alpha, 0'f32, 1'f32)
  dst.r = uint8(round(float32(dst.r) * (1 - a) + float32(src.r) * a))
  dst.g = uint8(round(float32(dst.g) * (1 - a) + float32(src.g) * a))
  dst.b = uint8(round(float32(dst.b) * (1 - a) + float32(src.b) * a))
  dst.a = 255

proc paintMarks*(pixels: var seq[Rgba]; w, h: int; g: BreakGeometry; size: BreakSize;
    scale: float32; showPicks, showModel: bool; pick, model, kept: Rgba) =
  ## Paints the marks of `g` (in the pixels of the `w` by `h` picture `pixels`, rows from the
  ## top) with `pick` and `model`, as the overlay draws them: a bar `barThickness * scale`
  ## pixels thick (`scale`: the overlay's interface scale in the picture's pixels), a flagged
  ## trace's link in the pick's colour at 0.55, a weak pick (`faint`) at 0.45, a mark that
  ## `showPicks` and `showModel` do not ask for left out. Extents are rounded to the nearest
  ## pixel (at least one), so a bar is as long and as thick as the overlay's to within a pixel.
  ## A stored mark is painted in `kept`, never in `pick`; when it is `stale` only its outline
  ## (one `scale` pixels wide) is painted. A stale mark thinner than that outline is grown on
  ## its thin axis so the interior stays visible.
  if pixels.len != w * h: return
  for m in g.marks:
    if m.kind.shows(showPicks, showModel):
      let t = barThickness(size, m.kind, m.heavy, g.lines) * scale
      var (x0, x1) = (min(m.a.x, m.b.x), max(m.a.x, m.b.x))
      var (y0, y1) = (min(m.a.y, m.b.y), max(m.a.y, m.b.y))
      let across = y1 - y0 <= x1 - x0
      if across: (y0, y1) = (y0 - t / 2, y1 + t / 2) # a bar across a trace
      else: (x0, x1) = (x0 - t / 2, x1 + t / 2) # a bar along time
      var px0 = int(round(x0))
      var py0 = int(round(y0))
      var px1 = max(px0 + 1, int(round(x1)))
      var py1 = max(py0 + 1, int(round(y1)))
      let colour = if m.kind == bmModel: model elif m.kind.isStored: kept else: pick
      let edge = max(1, int(round(scale)))
      if m.stale:
        let need = 2 * edge + 1
        if across and py1 - py0 < need:
          let mid = (py0 + py1) div 2
          py0 = mid - need div 2
          py1 = py0 + need
        elif not across and px1 - px0 < need:
          let mid = (px0 + px1) div 2
          px0 = mid - need div 2
          px1 = px0 + need
      let alpha = case m.kind
        of bmLink: 0.55'f32
        of bmPick: (if m.faint: 0.45'f32 else: 1'f32)
        of bmModel, bmKept, bmRefused, bmUnjudged, bmOverride: 1'f32
      for y in max(0, py0) ..< min(h, py1):
        for x in max(0, px0) ..< min(w, px1):
          let hollow = m.stale and x in px0 + edge ..< px1 - edge and y in py0 + edge ..< py1 - edge
          if not hollow: pixels[y * w + x].blend(colour, alpha)
