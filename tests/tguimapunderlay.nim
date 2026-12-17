## The pictures under the map (`gpu/mapunderlay`, drawn by `MapRenderer`), straight through
## the renderer into an offscreen image whose pixels are read back, headless:
##
## - four pieces of one picture (placed directly) land on the right pixels, with the exact
##   colour at each centre and the edges where the corners put them;
## - pieces meeting on an edge that falls inside a pixel leave no seam: every pixel across
##   the edge is one of the pieces' colours, at full opacity and at half;
## - opacity 0.5 blends as premultiplied maths says, over a known background, also for a
##   texel with alpha;
## - two pictures stack in the frame's list order; a picture switched off draws nothing;
## - a bent piece (a grid of 5 x 5 points) puts each interior point's texture position at
##   that point, within a pixel, and a cell is split along the diagonal from point (i, j)
##   to (i + 1, j + 1);
## - a coarse stand-in piece lies under a fine one (given in either order), with no gap
##   at the fine piece's edge;
## - a preview is mapped over the covered extent, not the picture's own, and no texel past
##   the source's extent (bright magenta here) tints a drawn pixel, the edge included;
## - at coordinates of 5 000 000 the picture does not jitter: eight views a pixel apart put
##   an edge exactly a pixel apart;
## - the points layer still draws over the pictures in its own colours, and a call to
##   `draw` leaves the GL state (program, vertex array, texture and unit, blend function)
##   as it found it;
## - the texture bytes reported are the bytes uploaded, and are 0 again after removal;
##   a piece of the wrong size is refused.
##
## The map window with underlays (`ui/imgui/mapwindow`, `mapunderlays`), in the running frontend,
## with real clicks, on a GeoTIFF the test writes (flat colour, its file states its system):
##
## - with NO survey, the `ckUnderlay` command adds it; the Layers list has the group Underlays
##   with one row of its name; the map is drawn (not the "no survey" note), the pixels inside
##   the underlay's rectangle are its colour and those outside are the background;
## - unticking the row removes those pixels and ticking it brings them back; the slider at
##   50 % blends them with the background; a menu of the row has its items, and Find... is not
##   offered for a file that is there; Remove from the map leaves no row and the note returns;
## - an underlay whose file is missing keeps a dimmed row that says so, and its Find... is on;
##   choosing it relinks that underlay through the dialog's test door;
## - with a survey, the points draw OVER the underlay: a source's pixels keep the source
##   colour, the pixels beside it are the underlay's.
##
## The user's ways in, in a window with no survey and the system's file dialog answered by the
## test: the Underlays group with no row says how to add one; the map's gear has "Add
## underlay..." and the dialog it opens (GeoTIFF files, several) adds each file chosen, drawn on
## the map; a `.tif` dropped over the Files panel adds nothing, one dropped over the map adds a
## row; a file chosen twice is refused once in Messages; a text file named `.tif` gets a refused
## row with its sentence and nothing is drawn for it. With the map in its own OS window, a
## `.tif` or `.tiff` drop at the same window-relative point adds an underlay only on the map's
## window; the main-window drop is checked when its path reaches the browse handler.
## The underlay's coordinate-system chooser draws while a grid count stalls and shows the
## reason when folder creation is refused. Neither operation reaches the UI thread.
##
## Seen to fail (the window part): with the frame's underlays left empty, "the underlay added"
## never saw the underlay's pixels; with the Underlays group skipped in the list, "the Layers
## list" never saw the group; with the underlays drawn after the points, "the points over it"
## found the source's pixel not in the source's colour.
##
## Seen to fail (the user's ways in): with the hint's mark left out, "the hint of an empty group"; with
## the gear item's request not acted on, "the item chosen did not happen"; with a drop taken for
## the map wherever it lands, "a file dropped over the Files panel added an underlay"; with a
## drop never taken for the map, "a file dropped over the map did not happen".
## With the Files-panel drop left out, "a file dropped over the Files panel did not happen" failed;
## with the main-window drop left out, "a file dropped on the main window after the map floated
## did not happen" failed;
## with `.tiff` recognition reduced to `.tif`, "a file dropped over the floated map did not happen".
## With the SDL window ID comparison removed from the map hit test, "a file dropped on the main
## window after the map floated did not happen" failed.
##
## Seen to fail (the renderer part): with the cell split along the other diagonal, "a cell is
## split along the diagonal" failed (the diagonal's midpoint showed texture position 0.25, not 0.5); with
## the vertices made absolute in float32 (no origin subtracted), "an edge a pixel apart at
## 5 000 000" failed (the edge fell on a pixel it should not: float32 steps are 0.5 at that size); with the
## pieces drawn in the frame's order, not coarsest first, "a coarse piece under a fine one,
## given fine first" failed (the stand-in covered the fine piece).
##
## With the named read using the last Layers draw, the underlay is absent before the first
## opening and its opacity stays at 50% after a closed-menu change to 75%.
## Putting opacity before the menu in the read failed the widget submission-order check.
## With the hidden-group check omitted, the underlay tick reads available while disabled.
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`
## (the tester does). `VIEWSEG_SCREENSHOTS=<dir>` saves the scenes as PNG files there.
## Polling grid-folder replies inside the popup lost the launch after Cancel.
## Dropping a mkdir refusal after Cancel left no reason in Messages.

import std/[math, monotimes, options, os, strutils]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, mapview, spatial, state, survey, underlayrows, underlaytiles]
import viewSEG/gpu/[gl, mappoints]
import viewSEG/ui/imgui/[agentshot, app]
from viewSEG/ui/imgui/outputwindow import fileUrl
import viewSEG/view/maplayers
import utils/[faultyfs, fixtures, folderlaunch, mapwords, tiffwrite, waiting]

const
  Side = 200 ## the image's width and height in pixels, one map unit a pixel
  Bg = Rgba(r: 30, g: 60, b: 90, a: 255)
  Red = Rgba(r: 255, g: 0, b: 0, a: 255)
  Green = Rgba(r: 0, g: 255, b: 0, a: 255)
  Blue = Rgba(r: 0, g: 0, b: 255, a: 255)
  Yellow = Rgba(r: 255, g: 255, b: 0, a: 255)

var failures: seq[string]
var shots: seq[(string, seq[Rgba])]

proc expect(ok: bool; what: string) =
  if not ok: failures.add what

func near(a, b: Rgba; by = 2): bool =
  abs(int(a.r) - int(b.r)) <= by and abs(int(a.g) - int(b.g)) <= by and
    abs(int(a.b) - int(b.b)) <= by and abs(int(a.a) - int(b.a)) <= by

func show(c: Rgba): string = "(" & $c.r & "," & $c.g & "," & $c.b & "," & $c.a & ")"

func solid(width, height: int; c: Rgba): seq[byte] =
  for i in 0 ..< width * height: result.add [c.r, c.g, c.b, c.a]

func quad(x0, y0, x1, y1: float64): PieceMesh =
  ## The piece's four corners; rows from the top.
  PieceMesh(cols: 2, rows: 2, x: @[x0, x1, x0, x1], y: @[y1, y1, y0, y0], u: @[0'f32, 1],
    v: @[0'f32, 1])

func key(level = 0; col = 0; row = 0): PieceKey = PieceKey(level: level, col: col, row: row)

func frame(minX, minY: float64; ups: seq[UnderlayDraw]): MapFrame =
  MapFrame(area: Bounds(minX: minX, maxX: minX + Side, minY: minY, maxY: minY + Side),
    columns: Side, rows: Side, background: Bg, underlays: ups)

func at(img: seq[Rgba]; x, y: int): Rgba = img[y * Side + x]

func pic(id: int; keys: seq[PieceKey]; opacity = 1'f32; preview = false): UnderlayDraw =
  UnderlayDraw(id: id, shown: true, opacity: opacity, preview: preview, pieces: keys)

proc render(r: var MapRenderer; f: MapFrame): seq[Rgba] =
  doAssert r.render(f, Survey()) != 0, "the map renders"
  result = r.readImage
  doAssert result.len == Side * Side

proc put(r: var MapRenderer; id: int; k: PieceKey; width, height: int; c: Rgba;
    m: PieceMesh; origin: MapPoint): bool =
  r.underlayGpu.setPiece(id, k, width, height, solid(width, height, c), m, origin)

proc count(img: seq[Rgba]; x0, y0, x1, y1: int; ok: proc (c: Rgba): bool): int =
  ## The pixels of the box (rows from the top, ends excluded) that `ok` refuses.
  for y in y0 ..< y1:
    for x in x0 ..< x1:
      if not ok(img.at(x, y)): inc result

func blend(c: Rgba; opacity: float32; over = Bg): Rgba =
  ## Premultiplied `c` times `opacity` over `over`.
  let a = float32(c.a) / 255 * opacity
  Rgba(r: uint8(round(float32(c.r) * opacity + float32(over.r) * (1 - a))),
    g: uint8(round(float32(c.g) * opacity + float32(over.g) * (1 - a))),
    b: uint8(round(float32(c.b) * opacity + float32(over.b) * (1 - a))), a: 255)

proc fourPieces(r: var MapRenderer; id: int; x1, y1: float64; origin: MapPoint): bool =
  ## The picture 40..160 square in two columns and rows meeting at (`x1`, `y1`): top left
  ## red, top right green, bottom left blue, bottom right yellow.
  result = r.put(id, key(0, 0, 0), 4, 4, Red, quad(40, y1, x1, 160), origin) and
    r.put(id, key(0, 1, 0), 4, 4, Green, quad(x1, y1, 160, 160), origin) and
    r.put(id, key(0, 0, 1), 4, 4, Blue, quad(40, 40, x1, y1), origin) and
    r.put(id, key(0, 1, 1), 4, 4, Yellow, quad(x1, 40, 160, y1), origin)

func fourKeys(): seq[PieceKey] = @[key(0, 0, 0), key(0, 1, 0), key(0, 0, 1), key(0, 1, 1)]

proc grey(width, height: int): seq[byte] =
  ## Red grows to the right (255 at the last column), green downward.
  for y in 0 ..< height:
    for x in 0 ..< width:
      result.add [byte(x * 255 div (width - 1)), byte(y * 255 div (height - 1)), 0, 255]

proc direct(r: var MapRenderer) =
  let origin = mapPoint(40, 40)
  expect r.fourPieces(1, 100, 100, origin), "four pieces uploaded"
  var img = r.render(frame(0, 0, @[pic(1, fourKeys())]))
  shots.add ("four-pieces", img)
  template cell(x, y: int; c: Rgba; what: string) =
    expect img.at(x, y).near(c, 1), "four pieces: " & what & " is " & img.at(x, y).show
  cell(70, 70, Red, "the top left centre")
  cell(130, 70, Green, "the top right centre")
  cell(70, 130, Blue, "the bottom left centre")
  cell(130, 130, Yellow, "the bottom right centre")
  # the picture spans x 40..160, y 40..160: image rows 40..160 (y up, rows from the top)
  cell(39, 100, Bg, "just left of the picture")
  cell(40, 70, Red, "its first column")
  cell(159, 70, Green, "its last column")
  cell(160, 100, Bg, "just right of the picture")
  cell(100, 39, Bg, "just above the picture")
  cell(70, 40, Red, "its first row")
  cell(70, 159, Blue, "its last row")
  cell(100, 160, Bg, "just below the picture")
  # the shared edge at x 100 (pixel 99 ends there) and y 100
  cell(99, 70, Red, "the pixel left of the vertical edge")
  cell(100, 70, Green, "the pixel right of the vertical edge")
  cell(70, 99, Red, "the pixel above the horizontal edge")
  cell(70, 100, Blue, "the pixel below the horizontal edge")
  expect r.underlayGpu.drawn == 4, "four pieces drawn, not " & $r.underlayGpu.drawn

  # an edge inside a pixel: every pixel of the picture is a piece's colour
  expect r.fourPieces(1, 100.3, 100.7, origin), "four pieces replaced"
  let all = [Red, Green, Blue, Yellow]
  for level in [1'f32, 0.5]:
    let opacity = level
    img = r.render(frame(0, 0, @[pic(1, fourKeys(), opacity)]))
    if opacity == 1: shots.add ("seam-inside-a-pixel", img)
    let bad = img.count(40, 40, 160, 160, proc (c: Rgba): bool =
      for k in all:
        if c.near(k.blend(opacity), 1): return true)
    expect bad == 0, "seam at opacity " & $opacity & ": " & $bad & " pixels are no piece's colour"
    var seen: array[4, bool]
    for y in [70, 130]:
      for x in 90 .. 110:
        for k, c in all:
          if img.at(x, y).near(c.blend(opacity), 1): seen[k] = true
    expect seen[0] and seen[1] and seen[2] and seen[3], "seam: all four colours near the corner"
  r.underlayGpu.removePicture(1)

proc halfOpaque(r: var MapRenderer) =
  # opaque colour at opacity 0.5, over a known background
  let origin = mapPoint(0, 0)
  expect r.put(1, key(), 4, 4, Rgba(r: 200, g: 100, b: 50, a: 255), quad(40, 40, 160, 160),
    origin), "opaque piece uploaded"
  var img = r.render(frame(0, 0, @[pic(1, @[key()], 0.5)]))
  var want = Rgba(r: 115, g: 80, b: 70, a: 255)
  expect img.at(100, 100).near(want, 1), "half opaque: " & img.at(100, 100).show &
    ", wanted " & want.show
  # a texel with alpha 128 (premultiplied (128, 0, 0, 128)), at 0.5: source (64, 0, 0, 64)
  expect r.put(2, key(), 4, 4, Rgba(r: 128, g: 0, b: 0, a: 128), quad(40, 40, 160, 160),
    origin), "translucent piece uploaded"
  img = r.render(frame(0, 0, @[pic(2, @[key()], 0.5)]))
  let k = 1 - 64.0 / 255
  want = Rgba(r: uint8(round(64 + 30 * k)), g: uint8(round(60 * k)), b: uint8(round(90 * k)),
    a: 255)
  expect img.at(100, 100).near(want, 1), "premultiplied texel at half: " &
    img.at(100, 100).show & ", wanted " & want.show
  shots.add ("half-opaque", img)
  # an opacity of zero, or NaN, or a picture switched off, draws nothing
  for (what, d) in [("opacity 0", pic(2, @[key()], 0)), ("opacity NaN", pic(2, @[key()], float32(
      NaN))), ("switched off", UnderlayDraw(id: 2, shown: false, opacity: 1, pieces: @[key()]))]:
    img = r.render(frame(0, 0, @[d]))
    expect img.count(0, 0, Side, Side, proc (c: Rgba): bool = c == Bg) == 0,
      what & ": the picture drew"
  r.underlayGpu.removePicture(1)
  r.underlayGpu.removePicture(2)

proc stacking(r: var MapRenderer) =
  expect r.put(1, key(), 4, 4, Red, quad(30, 30, 130, 130), mapPoint(0, 0)), "red uploaded"
  expect r.put(2, key(), 4, 4, Green, quad(70, 70, 170, 170), mapPoint(0, 0)),
    "green uploaded"
  var img = r.render(frame(0, 0, @[pic(1, @[key()]), pic(2, @[key()])]))
  shots.add ("two-pictures", img)
  let overlap = (100, 100) # map (100.5, 99.5): in both
  expect img.at(100, 100).near(Green, 1), "the second picture is over the first: " &
    img.at(overlap[0], overlap[1]).show
  expect img.at(50, 150).near(Red, 1), "the first alone"
  expect img.at(150, 50).near(Green, 1), "the second alone"
  img = r.render(frame(0, 0, @[pic(2, @[key()]), pic(1, @[key()])]))
  expect img.at(100, 100).near(Red, 1), "reversed, the first is over: " & img.at(100, 100).show
  r.underlayGpu.removePicture(1)
  r.underlayGpu.removePicture(2)

proc bent(r: var MapRenderer) =
  # 5 x 5 points, bent: where each interior point lands, its texture position shows
  var m = PieceMesh(cols: 5, rows: 5)
  for j in 0 ..< 5:
    for i in 0 ..< 5:
      m.x.add 50 + 25 * float64(i) + 8 * sin(float64(j) * 0.9)
      m.y.add 150 - 25 * float64(j) + 6 * cos(float64(i) * 1.1)
  for i in 0 ..< 5: m.u.add float32(i) / 4
  for j in 0 ..< 5: m.v.add float32(j) / 4
  expect r.underlayGpu.setPiece(1, key(), 64, 64, grey(64, 64), m, mapPoint(50, 50)),
    "bent piece uploaded"
  var img = r.render(frame(0, 0, @[pic(1, @[key()])]))
  shots.add ("bent-piece", img)
  func texel(u: float32): int = clamp(int(round((u * 64 - 0.5) * 255 / 63)), 0, 255)
  for j in 1 .. 3:
    for i in 1 .. 3:
      let k = j * 5 + i
      let c = img.at(int(floor(m.x[k])), int(floor(float64(Side) - m.y[k])))
      let want = Rgba(r: uint8(texel(m.u[i])), g: uint8(texel(m.v[j])), b: 0, a: 255)
      expect c.near(want, 9), "bent: point (" & $i & ", " & $j & ") shows " & c.show &
        ", wanted " & want.show
  r.underlayGpu.removePicture(1)

  # one cell with a corner pulled in: the diagonal from the top left to the bottom right
  # is the split; its midpoint (70, 130) shows texture position (0.5, 0.5)
  let c = PieceMesh(cols: 2, rows: 2, x: @[40.0, 160, 40, 100], y: @[160.0, 160, 40, 100],
    u: @[0'f32, 1], v: @[0'f32, 1])
  expect r.underlayGpu.setPiece(1, key(), 64, 64, grey(64, 64), c, mapPoint(40, 40)),
    "one cell uploaded"
  img = r.render(frame(0, 0, @[pic(1, @[key()])]))
  let mid = img.at(70, 70)
  let half = uint8(texel(0.5))
  expect mid.near(Rgba(r: half, g: half, b: 0, a: 255), 6), "a cell is split along the " &
    "diagonal (i, j) to (i + 1, j + 1): its midpoint shows " & mid.show
  r.underlayGpu.removePicture(1)

proc standIn(r: var MapRenderer) =
  let coarse = Rgba(r: 0, g: 0, b: 200, a: 255)
  # the coarse piece (level 1) covers the whole picture, the fine ones (level 0) its left
  # part to an edge inside a pixel
  expect r.put(1, key(1), 4, 4, coarse, quad(20, 20, 180, 180), mapPoint(20, 20)),
    "coarse piece uploaded"
  expect r.put(1, key(0, 0, 0), 4, 4, Red, quad(20, 100.3, 100.3, 180), mapPoint(30, 30)),
    "fine piece uploaded"
  expect r.put(1, key(0, 0, 1), 4, 4, Red, quad(20, 20, 100.3, 100.3), mapPoint(30, 30)),
    "second fine piece uploaded"
  for order in [@[key(0, 0, 0), key(0, 0, 1), key(1)], @[key(1), key(0, 0, 0), key(0, 0, 1)]]:
    let img = r.render(frame(0, 0, @[pic(1, order)]))
    if order[0].level == 0: shots.add ("stand-in-under-fine", img)
    let gaps = img.count(20, 20, 180, 180, proc (c: Rgba): bool =
      c.near(Red, 1) or c.near(coarse, 1))
    let given = if order[0].level == 0: "fine first" else: "coarse first"
    expect gaps == 0, "a coarse piece under a fine one, given " & given & ": " & $gaps &
      " pixels are neither"
    expect img.at(99, 60).near(Red, 1) and img.at(99, 140).near(Red, 1),
      "a coarse piece under a fine one, given " & given & ": the fine piece is on top, " &
      img.at(99, 60).show
    expect img.at(100, 60).near(coarse, 1) and img.at(101, 140).near(coarse, 1),
      "the coarse piece shows past the fine piece's edge, " & img.at(100, 60).show
  r.underlayGpu.removePicture(1)

proc previewScene(r: var MapRenderer) =
  # a preview of 4 x 2 pixels covers 4 x 2 source pixels of which the picture has 3 x 1: the
  # texels past that (the whole fourth column and the second row) are bright magenta and
  # must not tint any drawn pixel, not even at the picture's edge
  let magenta = Rgba(r: 255, g: 0, b: 255, a: 255)
  let cols = [Red, Green, Blue, magenta]
  var bytes: seq[byte]
  for c in cols: bytes.add [c.r, c.g, c.b, c.a]
  for i in 0 ..< 4: bytes.add [magenta.r, magenta.g, magenta.b, magenta.a]
  expect r.underlayGpu.setPreview(1, 4, 2, bytes, 3, 1, 4, 2, quad(40, 40, 160, 160),
    mapPoint(40, 40)), "preview uploaded"
  expect r.underlayGpu.previewBytes(1) == 32, "preview bytes"
  let img = r.render(frame(0, 0, @[pic(1, @[], preview = true)]))
  shots.add ("preview", img)
  for (x, c) in [(60, Red), (100, Green), (140, Blue)]:
    expect img.at(x, 100).near(c, 6), "preview at " & $x & " is " & img.at(x, 100).show
  # the last real column keeps its true colour, to the picture's last pixel
  for y in [40, 100, 159]:
    expect img.at(159, y).near(Blue, 2), "preview's last column at row " & $y & " is " &
      img.at(159, y).show
    expect img.at(160, y).near(Bg, 0), "past the preview's picture is the background"
  let tinted = img.count(40, 40, 160, 160, proc (c: Rgba): bool = c.r < 10 or c.b < 10)
  expect tinted == 0, "preview: " & $tinted & " pixels tinted by the uncovered texels"
  expect r.underlayGpu.setPreview(1, 4, 2, bytes, 5, 1, 4, 2, quad(40, 40, 160, 160),
    mapPoint(40, 40)) == false, "a source larger than the covered extent is refused"
  r.underlayGpu.removePicture(1)
  expect r.underlayGpu.previewBytes(1) == 0, "preview gone with its picture"

proc far(r: var MapRenderer) =
  # an edge at 5 000 100.7 between two pieces, the views a pixel apart
  let origin = mapPoint(5_000_000, 3_000_000)
  const edge = 5_000_100.7
  expect r.put(1, key(0, 0, 0), 4, 4, Red, quad(5_000_020, 3_000_020, edge, 3_000_180),
    origin), "far piece uploaded"
  expect r.put(1, key(0, 1, 0), 4, 4, Green, quad(edge, 3_000_020, 5_000_180, 3_000_180),
    origin), "far piece uploaded"
  var last = -1
  for step in 0 .. 7:
    let img = r.render(frame(5_000_000 + float64(step), 3_000_000,
      @[pic(1, @[key(0, 0, 0), key(0, 1, 0)])]))
    var col = -1
    for x in 0 ..< Side:
      if col < 0 and img.at(x, 100).near(Green, 1): col = x
    # the edge is at x = edge - minX; the first pixel centre past it is the next whole + .5
    let want = int(ceil(edge - (5_000_000 + float64(step)) - 0.5))
    expect col == want, "an edge a pixel apart at 5 000 000: step " & $step & " edge at " &
      $col & ", wanted " & $want
    if step > 0: expect col == last - 1, "an edge a pixel apart: " & $last & " then " & $col
    last = col
    if step == 0: shots.add ("far-from-origin", img)
  r.underlayGpu.removePicture(1)

proc onTop(r: var MapRenderer) =
  # a mark (a magenta disc of 11 pixels) over the picture keeps its colours; without the
  # picture the same pixels are as the mark alone gives them
  var f = frame(0, 0, @[pic(1, fourKeys())])
  var s = MapStyle(colour: Rgba(r: 255, g: 0, b: 255, a: 255), size: 11, shape: skDisc)
  f.marks = @[s]
  expect r.fourPieces(1, 100, 100, mapPoint(40, 40)), "pieces uploaded"
  r.setMarks(mapPoint(100, 100), [@[mapPoint(70, 130), mapPoint(100, 100)]])
  let withPic = r.render(f)
  shots.add ("points-on-top", withPic)
  f.underlays = @[]
  let alone = r.render(f)
  for (x, y) in [(70, 70), (100, 100), (67, 70), (73, 70)]:
    expect withPic.at(x, y) == alone.at(x, y), "a mark's pixel (" & $x & ", " & $y &
      ") changed under the picture: " & withPic.at(x, y).show & ", alone " &
      alone.at(x, y).show
  expect withPic.at(70, 70) == Rgba(r: 255, g: 0, b: 255, a: 255), "the mark's own colour"
  r.setMarks(mapPoint(0, 0), newSeq[seq[MapPoint]]())
  r.underlayGpu.removePicture(1)

proc hygiene(r: var MapRenderer) =
  expect r.fourPieces(1, 100, 100, mapPoint(40, 40)), "pieces uploaded"
  var fbo, tex, other, vao, prog: GLuint
  glGenFramebuffers(1, addr fbo)
  glGenTextures(1, addr tex)
  glBindTexture(GL_TEXTURE_2D, tex)
  glTexImage2D(GL_TEXTURE_2D, 0, GLint(GL_RGBA8), 64, 64, 0, GL_RGBA, GL_UNSIGNED_BYTE, nil)
  glGenTextures(1, addr other)
  glGenVertexArrays(1, addr vao)
  var lastFbo: GLint
  glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, addr lastFbo)
  glBindFramebuffer(GL_FRAMEBUFFER, fbo)
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0)
  glViewport(0, 0, 64, 64)
  # a sentinel state: unit 2 active with `other` bound, a vertex array, a blend function
  glActiveTexture(GL_TEXTURE0 + 2)
  glBindTexture(GL_TEXTURE_2D, other)
  glBindVertexArray(vao)
  glEnable(GL_BLEND)
  glBlendFunc(GL_ONE, GL_ONE)
  prog = 0
  var before, after: array[6, GLint]
  template snap(a: var array[6, GLint]) =
    glGetIntegerv(GL_CURRENT_PROGRAM, addr a[0])
    glGetIntegerv(GL_VERTEX_ARRAY_BINDING, addr a[1])
    glGetIntegerv(GL_ACTIVE_TEXTURE, addr a[2])
    glGetIntegerv(GL_TEXTURE_BINDING_2D, addr a[3])
    glGetIntegerv(GL_BLEND_SRC_RGB, addr a[4])
    glGetIntegerv(GL_BLEND_DST_RGB, addr a[5])
  snap(before)
  glClearColor(0, 0, 0, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  r.underlayGpu.draw([pic(1, fourKeys())], Bounds(minX: 40, maxX: 160, minY: 40, maxY: 160))
  snap(after)
  expect before == after, "GL state after draw: " & $after & ", before " & $before
  expect r.underlayGpu.drawn == 4, "the hygiene draw drew"
  var px: array[4, uint8]
  glPixelStorei(GL_PACK_ALIGNMENT, 1)
  glReadPixels(16, 48, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, addr px[0])
  expect px[0] == 255 and px[3] == 255, "the hygiene draw put a red piece at its place: " & $px
  glActiveTexture(GL_TEXTURE0)
  glBindFramebuffer(GL_FRAMEBUFFER, GLuint(lastFbo))
  glBindVertexArray(0)
  glDeleteFramebuffers(1, addr fbo)
  glDeleteTextures(1, addr tex)
  glDeleteTextures(1, addr other)
  glDeleteVertexArrays(1, addr vao)
  r.underlayGpu.removePicture(1)

proc accounting(r: var MapRenderer) =
  template g: untyped = r.underlayGpu
  doAssert g.textureBytes == 0
  expect r.put(1, key(0, 0, 0), 4, 4, Red, quad(0, 0, 1, 1), mapPoint(0, 0)), "up 1"
  expect r.put(1, key(0, 1, 0), 8, 2, Red, quad(1, 0, 2, 1), mapPoint(0, 0)), "up 2"
  expect r.put(2, key(0, 0, 0), 512, 512, Red, quad(0, 0, 1, 1), mapPoint(0, 0)), "up 3"
  expect g.textureBytes == 64 + 64 + 512 * 512 * 4, "bytes " & $g.textureBytes
  expect g.pieceBytes(1, key(0, 1, 0)) == 64 and g.pieceCount == 3, "piece bytes"
  # replace: a different size changes the count by the difference
  expect r.put(1, key(0, 0, 0), 16, 16, Red, quad(0, 0, 1, 1), mapPoint(0, 0)), "replace"
  expect g.textureBytes == 1024 + 64 + 512 * 512 * 4 and g.pieceCount == 3,
    "bytes after a replace " & $g.textureBytes
  # refusals change nothing
  let version = g.version
  expect not g.setPiece(1, key(0, 9, 9), 4, 4, solid(4, 3, Red), quad(0, 0, 1, 1),
    mapPoint(0, 0)), "bytes of the wrong size refused"
  expect not g.setPiece(1, key(0, 9, 9), 4, 4, solid(4, 4, Red), PieceMesh(),
    mapPoint(0, 0)), "an empty mesh refused"
  expect not g.setPiece(1, key(0, 9, 9), 4, 4, solid(4, 4, Red),
    quad(0, 0, NaN, 1), mapPoint(0, 0)), "a NaN position refused"
  expect not g.setPiece(1, key(0, 9, 9), 4096, 1, solid(4096, 1, Red), quad(0, 0, 1, 1),
    mapPoint(0, 0)), "a texture beyond the limit refused"
  expect g.version == version and g.pieceCount == 3, "refusals changed something"
  g.dropPiece(1, key(0, 1, 0))
  g.dropPiece(1, key(7, 7, 7)) # not resident: nothing
  expect g.textureBytes == 1024 + 512 * 512 * 4, "bytes after a drop"
  # a mesh replaced leaves the texture
  expect g.setMesh(1, key(0, 0, 0), quad(0, 0, 2, 2), mapPoint(0, 0)), "setMesh"
  expect not g.setMesh(1, key(0, 5, 5), quad(0, 0, 2, 2), mapPoint(0, 0)),
    "setMesh of a piece not resident"
  expect g.textureBytes == 1024 + 512 * 512 * 4, "bytes after setMesh"
  g.removePicture(1)
  g.removePicture(2)
  expect g.textureBytes == 0 and g.pieceCount == 0, "bytes after removal " &
    $g.textureBytes

# ------------------------------------------------------------------- the window ---

const
  Utm14 = [uint64 1, 1, 0, 3, 1024, 0, 1, 1, 1025, 0, 1, 1, 3072, 0, 1, 32614]
    ## a GeoKey directory: projected, pixel is area, EPSG:32614
  PictureColour = Rgba(r: 20, g: 180, b: 200, a: 255)
  UnderlayName = "ortho.tif"

proc writeUnderlay(path: string; side: int; sx, tx, ty: float64) =
  ## A `side` x `side` GeoTIFF of one colour, `sx` map units a pixel, its top left corner at
  ## (`tx`, `ty`), stating EPSG:32614.
  var p = picture(side, side, 8, 3, 2)
  p.rowsPerStrip = 4
  var y = 0
  while y < side:
    var data: seq[byte] = @[]
    for r in y ..< min(y + 4, side):
      for x in 0 ..< side:
        data.add [PictureColour.r, PictureColour.g, PictureColour.b]
    p.content.add data
    y += 4
  p.extra.add doubleTag(33550, [sx, sx, 0.0], false)
  p.extra.add doubleTag(33922, [0.0, 0.0, 0.0, tx, ty, 0.0], false)
  p.extra.add intTag(34735, 3, Utm14, false)
  let made = build(TiffSpec(pictures: @[p])).data
  var text = newString(made.len)
  for i, b in made: text[i] = char(b)
  writeFile(path, text)

type
  Act = proc (f: FrameInfo)
  Done = proc (f: FrameInfo): bool
  AddStep = proc (name: string; act: Act; done: Done)
  Step = object
    name: string
    act: Act
    done: Done

var stepWait = 0 ## the frames since the step began

func same(a, b: Rgba; by = 2): bool = near(a, b, by)

proc screen(f: FrameInfo; x, y: float64): Vec2 =
  f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y))

proc pixelAt(f: FrameInfo; x, y: float64): Rgba =
  let p = f.screen(x, y)
  f.readPixel(int(floor(p.x)), int(floor(p.y)))

proc around(f: FrameInfo; at: Vec2; c: Rgba; reach = 7): int =
  for dy in -reach .. reach:
    for dx in -reach .. reach:
      if f.readPixel(int(floor(at.x)) + dx, int(floor(at.y)) + dy).same(c, 0): inc result

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc tick(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.y / 2), round(r.pos.y + r.size.y / 2))

proc runSteps(fx: Fixtures; paths: seq[string]; build: proc (add: AddStep);
    dialogs: DialogHook = nil; project = false) =
  ## Runs the steps `build` adds, a frame at a time, in a window with `paths` opened.
  ## `dialogs` answers the system's file dialogs.
  var steps: seq[Step]
  var at = 0
  var started = false
  var since = getMonoTime()
  var failed = ""
  build(proc (name: string; act: Act; done: Done) =
    steps.add Step(name: name, act: act, done: done))
  proc onFrame(f: FrameInfo) =
    if f.index == 0: f.moveMouse(vec2(4, 4))
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      (stepWait, since) = (0, getMonoTime())
    else:
      inc stepWait
      if stepWait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif overdue(stepWait, 900, since):
        failed = steps[at].name & " did not happen"
        f.stop()
  let code = run(RunOptions(openPaths: paths, windowSize: (1400, 900), theme: forceDark,
    persist: project, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
    userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
    dialogs: dialogs, onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc windowNoSurvey(fx: Fixtures; tif, gone: string; shots: string) =
  ## The first run: no survey, one underlay.
  let (x0, y1) = (1000.0, 2000.0) # the picture's west edge and north edge, side 100 m
  let inside = (x0 + 50, y1 - 50)
  let outside = (x0 + 50, y1 + 6) # just north of it: the plot is taller than wide
  let found = gone.parentDir / "found.tif"
  found.writeUnderlay(16, 1.0, 3000, 4000)
  var grids: string
  defer:
    when canCaptureFolderLaunches: captureFolderLaunches = false
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  var ink: MapInk
  proc shot(f: FrameInfo; name: string) =
    if shots.len > 0:
      createDir(shots)
      discard f.savePng(shots / name)
  proc rowsNow(f: FrameInfo): seq[UnderlayRowView] = underlayRows(f.core.underlays)
  proc click(f: FrameInfo; p: Vec2) =
    f.moveMouse(p)
    f.pressMouse(p, true)
    f.pressMouse(p, false)
  proc escape(f: FrameInfo) =
    f.pressKey(skEscape, true)
    f.pressKey(skEscape, false)
  var answer: seq[string] = @[]
  let hook = proc (kind: DialogKind; location: string): seq[string] =
    discard kind
    discard location
    answer
  proc closed(f: FrameInfo): bool = stepWait > 4 and f.markOf("map.group underlays").size.x == 0
  proc pictureShown(f: FrameInfo): bool =
    f.mapWindow.mapShown.isSet and f.pixelAt(inside[0], inside[1]).same(PictureColour)
  proc scenario(add: AddStep) =
    proc noop(f: FrameInfo) = discard
    add("nothing on the map", noop, proc (f: FrameInfo): bool =
      stepWait > 3 and f.core.inProject and f.markOf("map.data").size.x == 0 and
        f.core.survey.layers.len == 0)
    add("the underlay added", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: tif)),
      proc (f: FrameInfo): bool =
        result = f.rowsNow.len == 1 and f.rowsNow[0].word == swReady and f.pictureShown
        if result:
          ink = mapInk(f.theme, f.core.settings.plot.display.colours,
            f.core.settings.plot.display.custom)
          doAssert f.markOf("map.data").size.x > 0, "the map is drawn, not the note"
          let out0 = f.pixelAt(outside[0], outside[1])
          doAssert out0.same(ink.background, 3), "outside the underlay is the background " & show(
              ink.background) & ": " &
            show(out0)
          let row = f.frontend.mapOptions().mapRow("map.underlay.show." & $f.core.underlays[0].id)
          doAssert row.value == "on", "Map options lost the underlay before Layers opened"
          f.shot("underlay-map.png"))
    add("the Layers list", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = stepWait > 3 and f.markOf("map.group underlays").size.x > 0
      if result:
        let g = f.markOf("map.group underlays")
        let r = f.markOf("map.underlay " & UnderlayName)
        doAssert r.size.x > 0, "the group Underlays is listed with its row " & UnderlayName
        doAssert g.pos.y < r.pos.y and r.pos.x > g.pos.x, "the row under its group, indented"
        for what in ["opacity", "up", "down", "menu"]:
          doAssert f.markOf("map.underlay " & what & " " & UnderlayName).size.x > 0, what
        doAssert f.rowsNow[0].percent == 100 and f.rowsNow[0].tick
        let rows = f.frontend.mapOptions()
        let id = "." & $f.core.underlays[0].id
        doAssertDrawnAreRows(mapDrawnWords(), rows, ["map.underlay.show" & id,
          "map.underlay.menu" & id, "map.underlay.opacity" & id, "map.underlay.up" & id,
          "map.underlay.down" & id])
        f.shot("underlay-layers.png"))
    add("the row's menu", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay menu " & UnderlayName).centre),
      proc (f: FrameInfo): bool =
      result = stepWait > 3 and f.markOf("map.underlay item Remove from the map").size.x > 0
      if result:
        for item in ["Choose system...", "As the file says"]:
          doAssert f.markOf("map.underlay item " & item).size.x > 0, item
        doAssert f.markOf("map.underlay item Find...").size.x == 0, "Find... for a file there"
        let id = "." & $f.core.underlays[0].id
        doAssertDrawnAreRows(mapDrawnWords(), f.frontend.mapOptions(),
          ["map.underlay.menu" & id, "map.underlay.system" & id, "map.underlay.remove" & id,
            "map.underlay.opacity" & id]))
    add("the menu seen", noop, proc (f: FrameInfo): bool =
      result = stepWait > 5
      if result: f.shot("underlay-menu.png"))
    add("the menu closed", escape, proc (f: FrameInfo): bool =
      stepWait > 4 and f.markOf("map.underlay item Remove from the map").size.x == 0)
    add("the row unticked", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay " & UnderlayName).tick), proc (f: FrameInfo): bool =
      f.core.underlays.len == 1 and not f.core.underlays[0].entry.shown)
    add("its pixels are gone", escape, proc (f: FrameInfo): bool =
      result = f.closed
      if result:
        doAssert f.around(f.screen(inside[0], inside[1]), PictureColour, 3) == 0,
          "the underlay's pixels with its tick off")
    add("the row ticked", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.group underlays").size.x > 0)
    add("ticked again", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay " & UnderlayName).tick), proc (f: FrameInfo): bool =
      f.core.underlays[0].entry.shown)
    add("the pixels are back", escape, proc (f: FrameInfo): bool =
      f.closed and f.pictureShown)
    add("opacity 50", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.group underlays").size.x > 0)
    add("the slider clicked at its middle", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay opacity " & UnderlayName).centre),
      proc (f: FrameInfo): bool = f.core.underlays[0].entry.opacity == 0.5)
    add("the blended pixels", escape, proc (f: FrameInfo): bool =
      result = f.closed
      if result:
        let c = f.pixelAt(inside[0], inside[1])
        let want = blend(PictureColour, 0.5, ink.background)
        doAssert c.same(want, 4), "half an underlay over the background: " & show(c) &
          ", wanted " & show(want)
        doAssert not c.same(PictureColour, 8), "opacity 50 % changed nothing")
    add("the opacity changes while Layers is closed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: tif,
        underlayOpacity: 0.75)), proc (f: FrameInfo): bool =
      result = f.closed and f.core.underlays[0].entry.opacity == 0.75
      if result:
        let row = f.frontend.mapOptions().mapRow("map.underlay.opacity." & $f.core.underlays[0].id)
        doAssert row.value == "75%", "Map options kept the old opacity: " & row.value)
    add("the group is hidden while Layers is closed", proc (f: FrameInfo) =
      var settings = f.core.settings
      settings.map.hiddenGroups.incl mgUnderlays
      f.apply(Command(kind: ckSettings, settings: settings)), proc (f: FrameInfo): bool =
      result = f.closed and mgUnderlays in f.core.settings.map.hiddenGroups
      if result:
        let row = f.frontend.mapOptions().mapRow("map.underlay.show." & $f.core.underlays[0].id)
        doAssert row.id.len > 0 and not row.available and row.whyNot == "Underlays is hidden",
          "Map options offered the tick of an underlay in a hidden group")
    add("the group is shown again", proc (f: FrameInfo) =
      var settings = f.core.settings
      settings.map.hiddenGroups.excl mgUnderlays
      f.apply(Command(kind: ckSettings, settings: settings))
      f.apply(Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: tif,
        underlayOpacity: 0.5)), proc (f: FrameInfo): bool =
      mgUnderlays notin f.core.settings.map.hiddenGroups and f.core.underlays[0].entry.opacity == 0.5)
    add("the chooser's list", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.underlay menu " & UnderlayName).size.x > 0)
    add("the chooser's menu", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay menu " & UnderlayName).centre),
      proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.underlay item Choose system...").size.x > 0)
    add("Choose system... opens the chooser", proc (f: FrameInfo) =
      faultyfs.install()
      grids = f.core.gridFolders[0]
      fault(grids, fkHang, {foStat})
      f.click(f.markOf("map.underlay item Choose system...").centre),
      proc (f: FrameInfo): bool =
        if hung() == 0: return false
        doAssert f.markOf("crs.grids.counting").size.x > 0,
          "the underlay chooser draws while its grid count waits"
        release(grids)
        fault(grids, fkFail, {foWrite})
        true)
    add("the underlay chooser's counts arrive", noop, proc (f: FrameInfo): bool =
      f.markOf("crs.grids.counting").size.x == 0 and f.markOf("crs.grids.open").size.x > 0)
    add("the underlay chooser requests the grids folder", proc (f: FrameInfo) =
      f.click(f.markOf("crs.grids.open").centre), proc (f: FrameInfo): bool =
      if f.markOf("crs.grids.problem").size.x == 0: return false
      for call in uiCalls():
        doAssert not call.endsWith(grids), "called on the UI thread: " & call
      doAssert calls(foWrite, grids) == 1
      true)
    when canCaptureFolderLaunches:
      add("the underlay grids folder creation waits", proc (f: FrameInfo) =
        folderLaunches.setLen 0
        captureFolderLaunches = true
        fault(grids, fkHang, {foWrite})
        f.click(f.markOf("crs.grids.open").centre), proc (f: FrameInfo): bool =
        hung() > 0)
    add("the chooser cancelled", proc (f: FrameInfo) =
      f.click(f.markOf("crs.cancel").centre), proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("crs.cancel").size.x == 0 and
        f.core.underlays[0].entry.crs.isNone)
    when canCaptureFolderLaunches:
      add("the underlay grids folder job finishes", proc (f: FrameInfo) = release(grids),
        proc (f: FrameInfo): bool =
        for job in f.core.jobs.active:
          if job.spec.title == "Make the project grids folder": return false
        true)
      add("the closed underlay chooser opens the folder", noop, proc (f: FrameInfo): bool =
        doAssert folderLaunches == @[fileUrl(grids)],
          "the closed underlay chooser opens the folder: " & $folderLaunches
        captureFolderLaunches = false
        true)
    add("the underlay layers menu reopens", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      f.markOf("map.underlay menu " & UnderlayName).size.x > 0)
    add("the underlay row menu reopens", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay menu " & UnderlayName).centre), proc (f: FrameInfo): bool =
      f.markOf("map.underlay item Choose system...").size.x > 0)
    add("the underlay chooser reopens", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay item Choose system...").centre), proc (f: FrameInfo): bool =
      f.markOf("crs.grids.open").size.x > 0)
    add("mkdir waits while the underlay chooser is open", proc (f: FrameInfo) =
      fault(grids, fkHang, {foWrite})
      f.click(f.markOf("crs.grids.open").centre), proc (f: FrameInfo): bool = hung() > 0)
    add("the underlay chooser closes before mkdir is refused", proc (f: FrameInfo) =
      f.click(f.markOf("crs.cancel").centre), proc (f: FrameInfo): bool =
      f.markOf("crs.cancel").size.x == 0)
    add("mkdir is refused with the Underlay chooser closed", proc (f: FrameInfo) =
      fault(grids, fkFail, {foWrite}), proc (f: FrameInfo): bool =
      for job in f.core.jobs.active:
        if job.spec.title == "Make the project grids folder": return false
      true)
    add("Messages keeps the closed Underlay chooser's refusal", noop, proc (f: FrameInfo): bool =
      let reason = osErrorMsg(OSErrorCode(5)).splitLines[0]
      var refusals = 0
      for e in f.core.log:
        if e.source == "grid folders" and reason in e.text: inc refusals
      doAssert refusals == 1,
        "Messages must show the closed Underlay chooser's mkdir refusal exactly once"
      true)
    add("a file that is not there", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: gone)),
      proc (f: FrameInfo): bool =
        f.rowsNow.len == 2 and f.rowsNow[1].word == swMissing)
    add("its row", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = stepWait > 3 and f.markOf("map.underlay gone.tif").size.x > 0
      if result:
        doAssert f.markOf("map.underlay status gone.tif").size.x > 0, "its status line"
        doAssert f.rowsNow[1].tone == tnDim and f.rowsNow[1].menu.len == 4
        f.shot("underlay-missing.png"))
    add("its menu", proc (f: FrameInfo) =
      f.click(f.markOf("map.underlay menu gone.tif").centre), proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.underlay item Find...").size.x > 0)
    add("the missing one's menu seen", noop, proc (f: FrameInfo): bool =
      result = stepWait > 5
      if result: f.shot("underlay-missing-menu.png"))
    add("Find... chosen", proc (f: FrameInfo) =
      answer = @[found]
      f.click(f.markOf("map.underlay item Find...").centre),
      proc (f: FrameInfo): bool =
        f.core.underlays.len == 2 and f.rowsNow[1].word == swReady and
          f.core.underlays[1].entry.key == found.absolutePath)
    add("the found one removed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUnderlay, underlayDo: uaRemove,
        underlayFile: found.absolutePath)),
      proc (f: FrameInfo): bool = f.core.underlays.len == 1)
    add("the underlay removed from its menu", proc (f: FrameInfo) =
      discard, proc (f: FrameInfo): bool =
      result = stepWait > 4 and f.markOf("map.underlay menu " & UnderlayName).size.x > 0
      if result:
        f.click(f.markOf("map.underlay menu " & UnderlayName).centre))
    add("Remove clicked", noop, proc (f: FrameInfo): bool =
      result = f.markOf("map.underlay item Remove from the map").size.x > 0
      if result: f.click(f.markOf("map.underlay item Remove from the map").centre))
    add("no row and the note", noop, proc (f: FrameInfo): bool =
      result = f.core.underlays.len == 0 and stepWait > 4 and f.markOf("map.data").size.x == 0
      if result:
        doAssert f.markOf("map.underlay " & UnderlayName).size.x == 0, "a row left")
  fx.runSteps(@[], scenario, hook, project = true)

proc windowSurvey(fx: Fixtures; tif: string; sps: tuple[s, r: string]; shots: string) =
  ## The second run: a survey, and an underlay under its points.
  let (sx, sy) = mapSrc(1, 6)
  var ink: MapInk
  proc shot(f: FrameInfo; name: string) =
    if shots.len > 0:
      createDir(shots)
      discard f.savePng(shots / name)
  proc rowsNow(f: FrameInfo): seq[UnderlayRowView] = underlayRows(f.core.underlays)
  proc scenario(add: AddStep) =
    var waited = 0
    add("the survey", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      inc waited
      f.core.survey.layers.len == 2 and f.mapWindow.mapImagesDrawn > 0 and waited > 8)
    add("the underlay added", proc (f: FrameInfo) =
      ink = mapInk(f.theme, f.core.settings.plot.display.colours,
            f.core.settings.plot.display.custom)
      f.apply(Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: tif)),
      proc (f: FrameInfo): bool =
        f.rowsNow.len == 1 and f.rowsNow[0].word == swReady and
          f.around(f.screen(sx, sy), PictureColour, 12) > 0)
    add("the points over it", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      result = true
      let at = f.screen(sx, sy)
      doAssert f.readPixel(int(floor(at.x)), int(floor(at.y))).same(ink.roles[prSource], 1),
        "the points over the underlay: the source's pixel is not the source's colour"
      doAssert f.around(at, PictureColour, 12) > 0, "the underlay's colour beside the source"
      f.shot("underlay-survey.png"))
  fx.runSteps(@[sps.s, sps.r], scenario)

proc floatMap(f: FrameInfo) =
  ## Reload the layout with the map undocked across the main window's right edge.
  const MapSection = "[Window][###map]"
  var layout = ""
  for section in f.layoutText.split("\n\n"):
    if section.len > 0 and not section.startsWith(MapSection & "\n"):
      layout.add section & "\n\n"
  let x = int(f.mainWindowRect.size.x) - 100
  layout.add MapSection & "\nPos=" & $x & ",300\nSize=320,360\nCollapsed=0\n\n"
  f.arrangeWindows(layout)

proc dropOnWindow(path: string; id: SDL_WindowID; at: Vec2) =
  ## The path is kept by the frame callbacks until SDL has delivered the drop.
  var event: SDL_Event
  event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_BEGIN, windowID: id)
  doAssert SDL_PushEvent(addr event), "queue the start of the drop"
  event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_FILE, windowID: id,
    x: at.x, y: at.y, data: path.cstring)
  doAssert SDL_PushEvent(addr event), "queue the file"
  event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_COMPLETE, windowID: id)
  doAssert SDL_PushEvent(addr event), "queue the end of the drop"

proc windowAdd(fx: Fixtures; tif, second, fake, floated: string; shots: string) =
  ## The third run: the user's ways in. No survey; the gear's "Add underlay..." (the dialog
  ## answered by the test), then GeoTIFF drops over the Files panel and the docked and floated map.
  let (x0, y1) = (1000.0, 2000.0)
  let inside = (x0 + 50, y1 - 50)
  var answer: seq[string] = @[]
  var asked: seq[DialogKind] = @[]
  var mapId: SDL_WindowID
  var dropPoint: Vec2
  let hook = proc (kind: DialogKind; location: string): seq[string] =
    asked.add kind
    answer
  proc shot(f: FrameInfo; name: string) =
    if shots.len > 0:
      createDir(shots)
      discard f.savePng(shots / name)
  proc rowsNow(f: FrameInfo): seq[UnderlayRowView] = underlayRows(f.core.underlays)
  proc click(f: FrameInfo; p: Vec2) =
    f.moveMouse(p)
    f.pressMouse(p, true)
    f.pressMouse(p, false)
  proc escape(f: FrameInfo) =
    f.pressKey(skEscape, true)
    f.pressKey(skEscape, false)
  proc wordOf(f: FrameInfo; name: string): string =
    for r in f.rowsNow:
      if r.name == name: result = $r.word
  proc said(f: FrameInfo; needle: string): int =
    for e in f.core.log:
      if needle in e.text: inc result
  proc scenario(add: AddStep) =
    proc noop(f: FrameInfo) = discard
    proc gear(f: FrameInfo) = f.click(f.markOf("map.more").centre)
    proc gearOpen(f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.more.add underlay").size.x > 0
    proc choose(f: FrameInfo) = f.click(f.markOf("map.more.add underlay").centre)
    add("nothing on the map", noop, proc (f: FrameInfo): bool =
      stepWait > 3 and f.markOf("map.data").size.x == 0 and f.core.underlays.len == 0)
    add("the Layers list", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = stepWait > 3 and f.markOf("map.group underlays").size.x > 0
      if result:
        doAssert f.markOf("map.no underlays").size.x > 0, "the hint of an empty group"
        f.shot("underlay-hint.png"))
    add("the Layers list closed", escape, proc (f: FrameInfo): bool =
      stepWait > 4 and f.markOf("map.group underlays").size.x == 0)
    add("the gear", gear, proc (f: FrameInfo): bool =
      result = f.gearOpen
      if result:
        doAssertDrawnAreRows(mapDrawnWords(), f.frontend.mapOptions(),
          ["map.more.add-underlay", "map.more.info.popup", "map.more.info.strip",
            "map.more.lengths.survey", "map.more.lengths.metres", "map.more.lengths.feet",
            "map.more.lengths.us-feet"])
        f.shot("underlay-gear.png"))
    add("the item chosen", proc (f: FrameInfo) =
      answer = @[tif]
      f.choose, proc (f: FrameInfo): bool =
        result = f.rowsNow.len == 1 and f.rowsNow[0].word == swReady and
          f.mapWindow.mapShown.isSet and f.pixelAt(inside[0], inside[1]).same(PictureColour)
        if result:
          doAssert asked == @[dkAddUnderlay], "the dialog asked for: " & $asked
          f.shot("underlay-added.png"))
    add("a file dropped over the Files panel", proc (f: FrameInfo) =
      f.dropPaths([second], f.markOf("files.folder").centre),
      proc (f: FrameInfo): bool =
        result = f.core.fileList.asked == @[second]
        if result:
          doAssert f.markOf("files.folder").size.x > 0, "the Files panel is on screen"
          doAssert f.rowsNow.len == 1, "a file dropped over the Files panel added an underlay")
    add("a file dropped over the map", proc (f: FrameInfo) =
      let p = f.mapWindow.mapPlot
      f.dropPaths([second], vec2(p.pos.x + p.size.x / 2, p.pos.y + p.size.y / 2)),
      proc (f: FrameInfo): bool =
        f.rowsNow.len == 2 and f.wordOf("second.tif") == $swReady)
    add("the same file chosen again", proc (f: FrameInfo) =
      answer = @[second]
      f.gear, proc (f: FrameInfo): bool = f.gearOpen)
    add("the item chosen again", choose, proc (f: FrameInfo): bool =
      result = f.said("is under the map already") == 1
      if result: doAssert f.rowsNow.len == 2, "a second row for one file")
    add("a text file named .tif", proc (f: FrameInfo) =
      answer = @[fake]
      f.gear, proc (f: FrameInfo): bool = f.gearOpen)
    add("the text file chosen", choose, proc (f: FrameInfo): bool =
      result = f.rowsNow.len == 3 and f.wordOf("fake.tif") == $swRefused
      if result:
        for r in f.rowsNow:
          doAssert r.name != "fake.tif" or r.status.len > 0, "the refusal is the row's line"
        doAssert asked == @[dkAddUnderlay, dkAddUnderlay, dkAddUnderlay], $asked
        doAssert f.pixelAt(inside[0], inside[1]).same(PictureColour), "the others are drawn")
    add("the map floated into its own OS window", floatMap, proc (f: FrameInfo): bool =
      let place = f.windowPlace("map")
      if not (place.inSight and place.apart and not place.docked): return false
      let map = igFindWindowByName("###map")
      let viewport = map.Viewport.internal_ImGuiViewport
      mapId = SDL_WindowID(cast[uint](viewport.PlatformHandle))
      if mapId == 0 or SDL_GetWindowFromID(mapId) == nil: return false
      let centre = place.rect.centre
      dropPoint = vec2(centre.x - viewport.Pos.x, centre.y - viewport.Pos.y)
      result = true)
    add("a file dropped on the main window after the map floated", proc (f: FrameInfo) =
      let mainId = SDL_WindowID(cast[uint](igGetMainViewport().PlatformHandle))
      doAssert mainId != 0 and mainId != mapId, "the map has a different SDL window ID"
      dropOnWindow(floated, mainId, dropPoint),
      proc (f: FrameInfo): bool =
        result = f.core.fileList.asked == @[floated]
        if result:
          doAssert f.rowsNow.len == 3, "a file dropped on the main window added an underlay " &
            "for the floated map")
    add("a file dropped over the floated map", proc (f: FrameInfo) =
      dropOnWindow(floated, mapId, dropPoint),
      proc (f: FrameInfo): bool =
        f.rowsNow.len == 4 and f.wordOf("floated.tiff") == $swReady)
  fx.runSteps(@[], scenario, hook)

proc windowPart() =
  withFixtures fx:
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let tif = fx.dir / UnderlayName
    tif.writeUnderlay(100, 1.0, 1000, 2000)
    let wide = fx.dir / "wide" / UnderlayName
    createDir(parentDir(wide))
    wide.writeUnderlay(100, 40.0, OriginX - 2000, OriginY + 2000)
    fx.windowNoSurvey(tif, fx.dir / "gone.tif", shots)
    fx.windowSurvey(wide, fx.mapSps, shots)
    let second = fx.dir / "more" / "second.tif"
    createDir(parentDir(second))
    second.writeUnderlay(100, 1.0, 1300, 2000)
    let fake = fx.dir / "fake.tif"
    writeFile(fake, "this is a text file, not a picture\n")
    let floated = fx.dir / "floated.tiff"
    floated.writeUnderlay(100, 1.0, 1600, 2000)
    fx.windowAdd(tif, second, fake, floated, shots)

var done = false

proc onFrame(f: FrameInfo) =
  if f.index < 2 or done: return # the renderer's GL functions are loaded by then
  done = true
  var (r, err) = newMapRenderer()
  doAssert err.len == 0, err
  r.direct()
  r.halfOpaque()
  r.stacking()
  r.bent()
  r.standIn()
  r.previewScene()
  r.far()
  r.onTop()
  r.hygiene()
  r.accounting()
  r.free()
  f.stop()

proc main*() =
  withFixtures fx:
    let code = run(RunOptions(maxFrames: 100, windowSize: (640, 480), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert done, "the checks did not run"
    let dir = getEnv("VIEWSEG_SCREENSHOTS")
    if dir.len > 0:
      createDir(dir)
      for (name, img) in shots:
        let (png, why) = encodePng(img, Side, Side)
        doAssert why.len == 0, why
        writeFile(dir / ("underlay-" & name & ".png"), png)
    for what in failures: echo "tguimapunderlay: FAILED ", what
    doAssert failures.len == 0, $failures.len & " checks failed, the first: " & failures[0]
    echo "tguimapunderlay: all checks passed"
  windowPart()
  echo "tguimapunderlay: the window part passed"

when isMainModule:
  main()
