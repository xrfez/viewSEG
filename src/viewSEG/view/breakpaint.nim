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
    showPicks, showModel: bool; pick, model: Rgba) =
  ## Paints the marks of `g` (in the pixels of the `w` by `h` picture `pixels`, rows from the
  ## top) with `pick` and `model`; a link in the pick's colour, thinner. A weak pick (`faint`)
  ## is half transparent; a mark that `showPicks` and `showModel` do not ask for is left out.
  if pixels.len != w * h: return
  for m in g.marks:
    if m.kind.shows(showPicks, showModel):
      let t = barThickness(size, m.kind, m.heavy, g.lines)
      var (x0, x1) = (min(m.a.x, m.b.x), max(m.a.x, m.b.x))
      var (y0, y1) = (min(m.a.y, m.b.y), max(m.a.y, m.b.y))
      if y1 - y0 <= x1 - x0: (y0, y1) = (y0 - t / 2, y1 + t / 2) # a bar across a trace
      else: (x0, x1) = (x0 - t / 2, x1 + t / 2) # a bar along time
      let colour = if m.kind == bmModel: model else: pick
      let alpha = if m.faint: 0.5'f32 else: 1'f32
      for y in max(0, int(floor(y0))) ..< min(h, int(ceil(y1))):
        for x in max(0, int(floor(x0))) ..< min(w, int(ceil(x1))):
          pixels[y * w + x].blend(colour, alpha)
