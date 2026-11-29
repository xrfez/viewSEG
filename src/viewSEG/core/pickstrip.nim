## The part of the plot an agent's strip picture takes: a range of positions
## and of time, as pixels of the window, whichever way the plot is turned.
## Pure arithmetic on the plot's view, its turn and its rectangle on the screen;
## the frontend reads the pixels (`remote/tools`' `Frontend.shootStrip`).
##
## Position `k` covers `k - 0.5 .. k + 0.5` along the traces' axis
## (`core/viewport`); a range of positions takes whole traces.

import std/math
import geometry, orientation, viewport

type
  StripAsk* = object
    ## What the strip is of.
    firstPos*, lastPos*: int ## the plot's positions, `firstPos <= lastPos`
    loMs*, hiMs*: float64    ## the time, as the plot draws it (ms)

  PixelRect* = object
    ## A rectangle of the window's pixels, from its top-left corner.
    x*, y*, w*, h*: int

func isEmpty*(r: PixelRect): bool {.inline.} = r.w <= 0 or r.h <= 0

func screenOf*(view: Viewport; m: Turn; plot: Rect; axis: Axis; value: float64): float32 =
  ## Where `value` (a position, or ms) lies on the screen along `axis`'s screen axis, in a
  ## plot at `plot` drawn with `view` and turned as `m`: the one mapping between the data and
  ## the screen (the first-break marks and the strip use it).
  let s = m.along[axis]
  let span = if axis == axTraces: view.traces else: view.timeMs
  let (extent, origin) = if s == saX: (plot.size.x, plot.pos.x) else: (plot.size.y, plot.pos.y)
  let d = float32((value - span.lo) * float64(extent) / max(span.hi - span.lo, 1e-9))
  if m.reversed[axis]: origin + extent - d else: origin + d

func stripRect*(view: Viewport; m: Turn; plot: Rect; ask: StripAsk): PixelRect =
  ## The pixels of `plot` (its rectangle in the window's pixels, drawn with `view`)
  ## that `ask` covers, rounded outwards and kept within the plot; empty when the
  ## strip lies outside what the plot shows.
  let (a0, a1) = (float64(screenOf(view, m, plot, axTraces, float64(ask.firstPos) - 0.5)),
    float64(screenOf(view, m, plot, axTraces, float64(ask.lastPos) + 0.5)))
  let (b0, b1) = (float64(screenOf(view, m, plot, axTime, ask.loMs)),
    float64(screenOf(view, m, plot, axTime, ask.hiMs)))
  # the screen axis each data axis runs along: the traces' span and the time's
  var (x0, x1, y0, y1) = (float64(plot.pos.x), float64(plot.pos.x + plot.size.x),
    float64(plot.pos.y), float64(plot.pos.y + plot.size.y))
  let (ta, tb) = (m.along[axTraces], m.along[axTime])
  func lowHigh(a, b: float64): (float64, float64) = (min(a, b), max(a, b))
  let (tl, th) = lowHigh(a0, a1)
  let (ml, mh) = lowHigh(b0, b1)
  if ta == saX: (x0, x1) = (max(x0, tl), min(x1, th))
  else: (y0, y1) = (max(y0, tl), min(y1, th))
  if tb == saX: (x0, x1) = (max(x0, ml), min(x1, mh))
  else: (y0, y1) = (max(y0, ml), min(y1, mh))
  if x1 > x0 and y1 > y0:
    let (ix0, iy0) = (int(floor(x0)), int(floor(y0)))
    result = PixelRect(x: ix0, y: iy0, w: int(ceil(x1)) - ix0, h: int(ceil(y1)) - iy0)
