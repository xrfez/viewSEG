## The pixel of a trace in the main plot, for GUI tests: found from the view the panel
## drew, not from a share of the plot's width. A view that holds every trace of a record
## can leave a blank beside a few traces (they are drawn at 80 pixels each, in the middle),
## so a share of the width would miss them.

import std/math
import viewSEG/core/[geometry, viewport]
import viewSEG/ui/imgui/app

proc tracePixel*(f: FrameInfo; position: int; timeFraction: float64): Vec2 =
  ## The pixel of trace `position` (its index among the panel's shown traces) at
  ## `timeFraction` of the plot's height, time down, from the plot's left edge.
  let r = f.markOf("plot.data")
  let v = f.tracePanel.drawnView
  result = vec2(
    round(r.pos.x + float32((float64(position) - v.traces.lo) / v.traces.width) * r.size.x),
    round(r.pos.y + float32(timeFraction) * r.size.y))
