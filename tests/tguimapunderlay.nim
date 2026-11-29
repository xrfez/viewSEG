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
## Seen to fail: with the cell split along the other diagonal, "a cell is split along the
## diagonal" failed (the diagonal's midpoint showed texture position 0.25, not 0.5); with
## the vertices made absolute in float32 (no origin subtracted), "an edge a pixel apart at
## 5 000 000" failed (the edge fell on a pixel it should not: float32 steps are 0.5 at that size); with the
## pieces drawn in the frame's order, not coarsest first, "a coarse piece under a fine one,
## given fine first" failed (the stand-in covered the fine piece).
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`
## (the tester does). `VIEWSEG_SCREENSHOTS=<dir>` saves the scenes as PNG files there.

import std/[math, options, os, strutils]
import viewSEG/core/[geometry, mapview, spatial, survey, underlaytiles]
import viewSEG/gpu/[gl, mappoints]
import viewSEG/ui/imgui/[agentshot, app]
import utils/fixtures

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

when isMainModule:
  main()
