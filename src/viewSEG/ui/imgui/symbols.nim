## Seismic symbols that no icon font has, drawn as vector shapes with the
## window's draw list, so they are crisp at any size and take any theme colour:
## the display modes (wiggle, positive fill, negative fill, greyscale density,
## wiggle over density),
## the gather domains (shot, receiver), the map markers (source, receiver),
## the cursor's time line, the plot's turn (time across) and the first-break
## overlay (a trace that is quiet down to a bar, the pick, and swings below it).
##
## Traces run downwards (time increases down the screen), as in the trace
## panel; drawn `turned`, the plot's symbols turn with a plot whose time
## runs across (a quarter turn anticlockwise: time to the right, a positive
## swing up). The display buttons' symbols are one family, few bold strokes
## that stay apart at 20 px; a positive or negative fill is the trace with its
## large lobe solid on that side. The density bands are neutral greys
## whatever the theme, like the density display itself. Every colour takes the
## style's alpha, so that a greyed-out control's symbol is dimmed whole.

import std/math
import imguin/cimgui
import ../../core/[geometry, seismicdocs]
import ../../view/theme
import style

type
  Symbol* = enum
    syWiggle = seismicWords(soWiggle).label
    syWigglePositive = seismicWords(soPositive).label
    syWiggleNegative = seismicWords(soNegative).label
    syDensity = seismicWords(soDensity).label
    syWiggleDensity = seismicWords(soWiggleDensity).label
    syShotGather = "Shot gather"
    syReceiverGather = "Receiver gather"
    sySource = "Source"
    syReceiver = "Receiver"
    syCursorTime = seismicWords(soCursorLine).label
    syTimeAcross = seismicWords(soAcross).label
    syFirstBreaks = seismicWords(soBreak).label

  SymbolColours* = object
    line*: Rgba ## strokes and markers
    fill*: Rgba ## wiggle fills

const
  wiggleSteps = 40
  bandGreys = [70'u8, 215, 110, 235] ## the density bands, top to bottom

func wavelet*(u: float32): float32 =
  ## The time-across symbol's trace: two cycles under a half-sine
  ## envelope, zero at both ends (u in 0..1), starting with a positive lobe.
  sin(2 * PI * 2 * u) * sin(PI * u)

func p(x, y: float32): ImVec2_c = ImVec2_c(x: x, y: y)

type Box = object
  ## The square a symbol is drawn in, and whether it is turned.
  x0, y0, s: float32
  turned: bool

func at(b: Box; u, v: float32): ImVec2_c =
  ## The point `u` across and `v` down the box (fractions of its side),
  ## turned a quarter turn anticlockwise about its centre when the box is:
  ## down becomes right, right becomes up.
  if b.turned: p(b.x0 + b.s * v, b.y0 + b.s * (1 - u)) else: p(b.x0 + b.s * u, b.y0 + b.s * v)

proc rectFilled(dl: ptr ImDrawList; b: Box; u0, v0, u1, v1: float32; col: ImU32) =
  ## The rectangle between box fractions (`u0`, `v0`) and (`u1`, `v1`).
  let (a, c) = (b.at(u0, v0), b.at(u1, v1))
  ImDrawList_AddRectFilled(dl, p(min(a.x, c.x), min(a.y, c.y)), p(max(a.x, c.x), max(a.y, c.y)),
    col, 0, 0)

proc line(dl: ptr ImDrawList; b: Box; u0, v0, u1, v1: float32; col: ImU32; thick: float32) =
  ImDrawList_AddLine(dl, b.at(u0, v0), b.at(u1, v1), col, thick)

proc shade(c: Rgba): ImU32 =
  ## `c` packed, at the style's alpha.
  igGetColorU32_U32(u32(c), 1)

proc corners(b: Box; uv: openArray[(float32, float32)]): array[wiggleSteps + 1, ImVec2_c] =
  ## The points of at most a whole trace, its first `uv.len` set.
  result = default(array[wiggleSteps + 1, ImVec2_c])
  for i, (u, v) in uv:
    result[i] = b.at(u, v)

proc poly(dl: ptr ImDrawList; b: Box; uv: openArray[(float32, float32)]; col: ImU32) =
  ## A filled polygon, its corners as box fractions.
  var pts = b.corners(uv)
  ImDrawList_AddConcavePolyFilled(dl, addr pts[0], uv.len.cint, col)

proc stroke(dl: ptr ImDrawList; b: Box; uv: openArray[(float32, float32)]; col: ImU32;
    thick: float32) =
  var pts = b.corners(uv)
  ImDrawList_AddPolyline(dl, addr pts[0], uv.len.cint, col, thick, 0)

proc wiggle(dl: ptr ImDrawList; b: Box; cx: float32; c: SymbolColours; fillSign: int;
    thick: float32) =
  ## One trace with its baseline at `cx` (a fraction of the box), filled on
  ## the side `fillSign` (+1, -1, or 0 for none).
  let amp = 0.19'f32
  var uv: array[wiggleSteps + 1, (float32, float32)]
  var pts: array[wiggleSteps + 1, ImVec2_c]
  for i in 0 .. wiggleSteps:
    let u = i.float32 / wiggleSteps
    uv[i] = (cx + amp * wavelet(u), 0.1'f32 + 0.8'f32 * u)
    pts[i] = b.at(uv[i][0], uv[i][1])
  if fillSign != 0:
    let col = shade(c.fill)
    for i in 0 ..< wiggleSteps:
      # one trapezoid per step between the baseline and the clipped trace
      let ((ua, va), (ub, vb)) = (uv[i], uv[i + 1])
      let (xa, xb) = if fillSign > 0: (max(ua, cx), max(ub, cx))
                     else: (min(ua, cx), min(ub, cx))
      var quad = [b.at(cx, va), b.at(xa, va), b.at(xb, vb), b.at(cx, vb)]
      # off the baseline, in pixels
      if quad[1].x != quad[0].x or quad[1].y != quad[0].y or quad[2].x != quad[3].x or
          quad[2].y != quad[3].y:
        ImDrawList_AddConvexPolyFilled(dl, addr quad[0], 4, col)
  ImDrawList_AddPolyline(dl, addr pts[0], pts.len.cint, shade(c.line), thick, 0)

proc hyperbola(dl: ptr ImDrawList; x0, y0, s, apex: float32; col: ImU32; thick: float32) =
  ## A moveout curve with its apex at height `apex` in the middle of the box.
  var pts: array[17, ImVec2_c]
  for i in 0 .. 16:
    let x = 0.1'f32 + 0.8 * i.float32 / 16
    let y = apex + 1.3 * (sqrt(0.03 + (x - 0.5) * (x - 0.5)) - sqrt(0.03'f32))
    pts[i] = p(x0 + s * x, y0 + s * y)
  ImDrawList_AddPolyline(dl, addr pts[0], pts.len.cint, col, thick, 0)

proc star(dl: ptr ImDrawList; cx, cy, r: float32; col: ImU32) =
  var pts: array[10, ImVec2_c]
  for i in 0 ..< 10:
    let a = -PI / 2 + i.float * PI / 5
    let rr = if i mod 2 == 0: r else: r * 0.45
    pts[i] = p(cx + rr * cos(a).float32, cy + rr * sin(a).float32)
  ImDrawList_AddConcavePolyFilled(dl, addr pts[0], pts.len.cint, col)

proc triangleDown(dl: ptr ImDrawList; cx, cy, r: float32; col: ImU32) =
  ImDrawList_AddTriangleFilled(dl, p(cx - r, cy - 0.6 * r), p(cx + r, cy - 0.6 * r),
    p(cx, cy + r), col)

func swing(): array[wiggleSteps + 1, (float32, float32)] =
  ## One large cycle down the box: right first, then left.
  result = default(array[wiggleSteps + 1, (float32, float32)])
  for i in 0 .. wiggleSteps:
    let u = i.float32 / wiggleSteps
    let x = 0.5'f32 + 0.38'f32 * sin(2 * PI * u).float32
    result[i] = (x, 0.07'f32 + 0.86'f32 * u) # the end caps stay inside the box

proc lobedTrace(dl: ptr ImDrawList; b: Box; c: SymbolColours; side, thick: float32) =
  ## One trace with a large lobe to the right (`side` 1) or left (-1), solid,
  ## and a small one the other way. The large one is above when it is
  ## positive and below when it is negative.
  const
    large = 0.68'f32 # the large lobe's share of the trace
    wide = 0.60'f32
    narrow = 0.22'f32
  let
    axis = 0.5'f32 - 0.14'f32 * side
    split = if side > 0: large else: 1 - large
    first = round(split * wiggleSteps).int
    (right, left) = if side > 0: (wide, narrow) else: (narrow, wide)
  var pts = default(array[wiggleSteps + 1, (float32, float32)])
  for i in 0 .. wiggleSteps:
    let v = i.float32 / wiggleSteps
    let x = if i <= first: right * sin(PI * v / split)
            else: -left * sin(PI * (v - split) / (1 - split))
    pts[i] = (axis + x, 0.04'f32 + 0.92'f32 * v)
  if side > 0:
    poly(dl, b, pts.toOpenArray(0, first), shade(c.fill))
  else:
    poly(dl, b, pts.toOpenArray(first, wiggleSteps), shade(c.fill))
  line(dl, b, axis, 0.02, axis, 0.98, shade(c.line), thick * 0.7)
  stroke(dl, b, pts, shade(c.line), thick * 0.8)

proc bands(dl: ptr ImDrawList; b: Box; alpha: uint8) =
  ## Four wide greyscale bands dipping to the right.
  const
    left = [0.04'f32, 0.20, 0.42, 0.64, 0.96]
    right = [0.04'f32, 0.38, 0.60, 0.82, 0.96]
  for k, g in bandGreys:
    poly(dl, b, [(0.04'f32, left[k]), (0.96'f32, right[k]), (0.96'f32, right[k + 1]),
      (0.04'f32, left[k + 1])], shade(Rgba(r: g, g: g, b: g, a: alpha)))

proc drawSymbol*(dl: ptr ImDrawList; sym: Symbol; topLeft: ImVec2_c; size: float32;
    c: SymbolColours; turned = false) =
  ## Draws `sym` in the square of side `size` at `topLeft` (pixels); the
  ## plot's symbols (the display modes, the fills, the cursor's time line)
  ## `turned` with a plot whose time runs across.
  let (x0, y0, s) = (topLeft.x, topLeft.y, size)
  let b = Box(x0: x0, y0: y0, s: s, turned: turned)
  let thick = max(1'f32, s / 14)
  let bold = max(1.6'f32, s / 10) # the display buttons' strokes
  let line = shade(c.line)
  case sym
  of syWiggle:
    stroke(dl, b, swing(), line, bold * 1.3)
  of syWigglePositive:
    lobedTrace(dl, b, c, 1, bold)
  of syWiggleNegative:
    lobedTrace(dl, b, c, -1, bold)
  of syDensity:
    bands(dl, b, 255)
  of syWiggleDensity:
    bands(dl, b, 120) # faint, so that the trace reads on either theme
    stroke(dl, b, swing(), line, bold * 1.3)
  of syShotGather, syReceiverGather:
    hyperbola(dl, x0, y0, s, 0.38, line, thick)
    hyperbola(dl, x0, y0, s, 0.62, line, thick)
    if sym == syShotGather:
      star(dl, x0 + s * 0.5, y0 + s * 0.17, s * 0.16, shade(c.fill))
    else:
      triangleDown(dl, x0 + s * 0.5, y0 + s * 0.14, s * 0.13, shade(c.fill))
  of sySource:
    star(dl, x0 + s * 0.5, y0 + s * 0.53, s * 0.42, line)
  of syReceiver:
    triangleDown(dl, x0 + s * 0.5, y0 + s * 0.45, s * 0.38, line)
  of syCursorTime:
    # a time axis at the left, its ticks, and a line from the pointer (a
    # cross at the right) across to it, in the fill colour
    line(dl, b, 0.22, 0.08, 0.22, 0.92, line, thick)
    for k in 0 .. 3:
      let v = 0.14'f32 + 0.24'f32 * k.float32
      line(dl, b, 0.10, v, 0.22, v, line, thick)
    line(dl, b, 0.22, 0.5, 0.78, 0.5, shade(c.fill), thick * 1.5)
    line(dl, b, 0.78, 0.34, 0.78, 0.66, line, thick)
    line(dl, b, 0.62, 0.5, 0.94, 0.5, line, thick)
  of syFirstBreaks:
    # quiet, then the arrival; the pick is a solid bar at the onset
    rectFilled(dl, b, 0.04, 0.42, 0.96, 0.56, shade(c.fill))
    stroke(dl, b, [(0.5'f32, 0.06'f32), (0.5, 0.49), (0.82, 0.66), (0.22, 0.80), (0.5, 0.93)],
      line, bold)
  of syTimeAcross:
    # a trace lying along a time axis that points to the right: the plot
    # turned, time across and a positive swing up
    let tb = Box(x0: x0, y0: y0, s: s, turned: true)
    wiggle(dl, tb, 0.58, c, 1, thick)
    line(dl, tb, 0.16, 0.06, 0.16, 0.94, line, thick)
    line(dl, tb, 0.06, 0.82, 0.16, 0.94, line, thick)
    line(dl, tb, 0.26, 0.82, 0.16, 0.94, line, thick)

func symbolColours*(t: Theme): SymbolColours =
  ## A symbol uses the theme's text for strokes and accent for fills.
  SymbolColours(line: t.roles[rlText], fill: t.roles[rlAccent])
