## The first-break overlay painted onto a picture (`view/breakpaint`) without a window: each
## bar is as long as its mark and `barThickness * scale` thick (to within a pixel: the extents
## are rounded to the nearest pixel, not outwards), at scale 1 and at the scale a 200 % display
## gives; a flagged trace's link is blended at 0.55 and a weak pick at 0.45, not opaque; a line
## (traces closer than `LineBelow` pixels) is painted as a vertical bar of its own thickness; a
## mark that `showPicks` or `showModel` hides is not painted.
##
## Seen to fail: with the scale left out of the thickness, "scale 2: 4 rows, wanted 6.8"; with
## the link painted opaque, "the link is not 0.55 of the pick's colour: 0"; with a stored mark
## painted in `pick`, "bmKept is not painted in the stored ink"; with the stale outline,
## "bmKept has no dimmed stored ink".
## Without drawing the diagonal of a hand-pick line, "the strip lost the hand-pick line";
## drawing it as a rectangle or blending where it has no coverage paints outside the line.
## Inferring a line from unequal endpoints makes a standalone dot draw to the origin.
## Sending a point mark through the diagonal painter loses its ink.

import std/[assertions, math, options]
from parseSEG import initTraceKeys
import viewSEG/core/[firstbreaks, geometry, orientation, panels, viewport]
from viewSEG/core/records/pickstore import PickMark, psUser
import viewSEG/view/[breakbars, breakpaint]

const (W, H) = (60, 60)

func bar(kind: MarkKind; a, b: Vec2; heavy = false; faint = false): BreakMark =
  BreakMark(kind: kind, a: a, b: b, trace: 0, heavy: heavy, faint: faint)

proc painted(g: BreakGeometry; scale: float32; picks = true; model = true): seq[Rgba] =
  result = newSeq[Rgba](W * H)
  for p in result.mitems: p = Rgba(r: 255, g: 255, b: 255, a: 255)
  result.paintMarks(W, H, g, bzMedium, scale, picks, model, Rgba(r: 0, g: 0, b: 0, a: 255),
    Rgba(r: 0, g: 0, b: 255, a: 255), Rgba(r: 0, g: 255, b: 0, a: 255))

proc inked(px: seq[Rgba]): tuple[cols, rows: int] =
  ## The width and the height of the painted pixels' extent.
  var (x0, x1, y0, y1) = (W, -1, H, -1)
  for y in 0 ..< H:
    for x in 0 ..< W:
      if px[y * W + x] != Rgba(r: 255, g: 255, b: 255, a: 255):
        (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y))
  (x1 - x0 + 1, y1 - y0 + 1)

proc main*() =
  let across = BreakGeometry(marks: @[bar(bmPick, Vec2(x: 10, y: 30), Vec2(x: 30, y: 30))])
  for scale in [1'f32, 2'f32]:
    let want = barThickness(bzMedium, bmPick, false, false) * scale                 # 3.4, 6.8
    let (cols, rows) = across.painted(scale).inked
    doAssert abs(float(rows) - want) <= 1.0, "scale " & $scale & ": " & $rows & " rows, wanted " &
      $want
    doAssert abs(cols - 20) <= 1, "scale " & $scale & ": " & $cols & " columns, the bar is 20 long"
  # a line through the times (traces closer than a few pixels): vertical, as thick as the line
  let line = BreakGeometry(lines: true,
    marks: @[bar(bmPick, Vec2(x: 20, y: 10), Vec2(x: 20, y: 35))])
  for scale in [1'f32, 2'f32]:
    let want = barThickness(bzMedium, bmPick, false, true) * scale
    let (cols, rows) = line.painted(scale).inked
    doAssert abs(float(cols) - want) <= 1.0 and abs(rows - 25) <= 1, $(cols, rows, want)
  # a link is not opaque (0.55 of the pick's colour over the paper), a weak pick 0.45
  let link = BreakGeometry(marks: @[bar(bmLink, Vec2(x: 20, y: 10), Vec2(x: 20, y: 40))])
  let l = link.painted(1)[25 * W + 20]
  doAssert abs(int(l.r) - int(round(255 * (1 - 0.55)))) <= 1,
    "the link is not 0.55 of the pick's colour: " & $l.r
  let weak = BreakGeometry(marks: @[bar(bmPick, Vec2(x: 10, y: 30), Vec2(x: 30, y: 30),
    faint = true)])
  doAssert abs(int(weak.painted(1)[30 * W + 20].r) - int(round(255 * (1 - 0.45)))) <= 1
  # the model's bar is its own colour; a hidden kind is not painted
  let both = BreakGeometry(marks: @[bar(bmModel, Vec2(x: 10, y: 20), Vec2(x: 30, y: 20)),
    bar(bmPick, Vec2(x: 10, y: 40), Vec2(x: 30, y: 40))])
  let px = both.painted(1)
  doAssert px[20 * W + 20] == Rgba(r: 0, g: 0, b: 255, a: 255) and
    px[40 * W + 20] == Rgba(r: 0, g: 0, b: 0, a: 255)
  doAssert both.painted(1, picks = false)[40 * W + 20] == Rgba(r: 255, g: 255, b: 255, a: 255)
  doAssert both.painted(1, model = false)[20 * W + 20] == Rgba(r: 255, g: 255, b: 255, a: 255)
  # Every stored glyph keeps its footprint and uses the dimmed stored ink when stale.
  let green = Rgba(r: 0, g: 255, b: 0, a: 255)
  let white = Rgba(r: 255, g: 255, b: 255, a: 255)
  for lines in [false, true]:
    let centre = vec2(30, 30)
    let dot = BreakGeometry(lines: lines, marks: @[BreakMark(kind: bmHandDot, a: centre)])
    let explicit = BreakGeometry(lines: lines, marks: @[bar(bmHandDot, centre, centre)])
    doAssert dot.painted(1) == explicit.painted(1), "the strip drew a line from a standalone dot"
  block handPoint:
    let p = vec2(30, 30)
    let g = BreakGeometry(lines: true, marks: @[bar(bmHand, p, p)])
    let point = g.painted(1)
    doAssert point[30 * W + 30] == green and point.inked == (1, 2), "the strip lost a point mark"
  block handLine:
    var key = initTraceKeys()
    key.t0Ms = 0
    let view = Viewport(traces: Span(lo: -15, hi: 15), timeMs: Span(lo: 0, hi: 60))
    let marks = [PickMark(trace: 0, source: psUser, pickMs: some(10.0)),
      PickMark(trace: 1, source: psUser, pickMs: some(35.0))]
    let g = breakGeometry(FirstBreaks(), [0, 1], PanelLayout(traces: 2, samples: H, dtMs: 1),
      view, TimeDown, Rect(size: vec2(W.float32, H.float32)), stored = marks, keys = [key, key])
    let paper = Rgba(r: 255, g: 255, b: 255, a: 70)
    var pixels = newSeq[Rgba](W * H)
    for pixel in pixels.mitems: pixel = paper
    pixels.paintMarks(W, H, g, bzMedium, 1, true, true, white, white, green)
    doAssert pixels[22 * W + 31].r < 80, "the strip lost the hand-pick line"
    doAssert pixels[10 * W + 28] == green, "the strip lost the dot at the start of a line"
    doAssert pixels[16 * W + 32] == paper, "the strip painted outside the hand-pick line"
  for lines in [false, true]:
    for kind in bmKept .. bmOverride:
      let solid = BreakGeometry(lines: lines,
        marks: @[bar(kind, Vec2(x: 30, y: 10), Vec2(x: 30, y: 40))])
      let current = solid.painted(1)
      let centre = 25 * W + 30
      doAssert current[centre] == green, $kind & " is not painted in the stored ink"
      doAssert solid.painted(1, picks = false)[centre] == white, $kind & " with picks hidden"
      var stale = solid
      stale.marks[0].stale = true
      let dimmed = stale.painted(1)
      let shade = dimmed[centre]
      doAssert shade.g == 255 and shade.r == shade.b and shade.r in 1'u8..254'u8,
        $kind & " has no dimmed stored ink"
      for i, pixel in current:
        doAssert dimmed[i] == (if pixel == green: shade else: white),
          $kind & " changes shape or shade when stale"

when isMainModule:
  main()
  echo "tbreakpaint: ok"
