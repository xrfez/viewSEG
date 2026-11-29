## The arithmetic of drawing a large picture in pieces: which level to draw at a given zoom,
## which pieces of that level the map's view needs (nearest the centre first), the corner
## positions and texture coordinates of one piece in the map, and which resident pieces to
## let go of when memory is over its budget.
##
## Pure: no files, no threads, no toolkit types, no global state. Every proc is total: an
## empty or backwards view, NaN or infinite numbers, a picture of no size, a placement that
## is refused all give an empty result, never an exception.
##
## Pieces. Every level is cut into a grid of pieces `PieceSide` (512) pixels square from its
## top-left corner; the last piece of a row or column is the remainder. Level 0 is the full
## picture and the next levels are its overviews. Picture positions are continuous pixel
## coordinates of level 0 (column 0 is the left edge of the first pixel), as in
## `core/underlayplace`; a level whose size is `width` x `height` shows level-0 position
## `x` at its own `x * width / width0`.
##
## Integer arithmetic is on `int` (64 bits) with every size at most `MaxLevelSide`, so no
## product of two sizes or piece counts can overflow; floats are clamped before they become
## integers.

import std/[algorithm, bitops, math]
import ./underlayplace

const
  PieceSide* = 512
    ## Pixels along a side of a full piece (the same as `core/tiffpixels.MaxPieceSide`).
  MaxWantedPieces* = 128
    ## A sensible `maxCount` for `wanted`: a 4K screen needs about 70 pieces of one picture.
  MaxLevelSide* = 1 shl 24
    ## Sizes beyond this are taken as not a picture (the reader's limit is 2^20).
  LevelSlack = 1.0 / 16.0
    ## A level may be this much (6 %) coarser than a screen pixel and still be chosen, so
    ## that a zoom of exactly 1:1 does not flip levels on rounding noise.
  MaxLinesPerPiece = 32
    ## The most mesh-node lines `pieceVertices` puts inside a piece along one axis (before
    ## thinning to a power-of-two stride).
  MaxCoordinate = 1.0e300

type
  LevelSize* = object
    ## The size of one level in pixels; level 0 is the picture.
    width*, height*: int

  PieceKey* = object
    ## A piece: its level (an index into the levels), its column and its row in that
    ## level's grid.
    level*, col*, row*: int

  WantedPiece* = object
    ## One piece a view needs.
    key*: PieceKey
    ring*: bool
      ## Outside the view, within one piece of it (only asked for with `ring`): lower
      ## priority than every piece in the view.
    dist*: float64 ## from the centre of the piece to the centre of the view, map units

  WantedScratch* = object
    ## Memory `wanted` reuses between calls (mesh placements only).
    inView, inRing: seq[uint64]

  PieceMesh* = object
    ## The vertices of one piece as a grid of `cols` x `rows` points, row by row from the
    ## top: point (i, j) is at index `j * cols + i`, lies at map position (`x`, `y`) and
    ## shows the piece's picture at (`u[i]`, `v[j]`), each from 0 (the piece's left or top
    ## edge) to 1 (its right or bottom edge). A direct placement has 2 x 2 points; a mesh
    ## placement has a line at every mesh node the piece crosses (thinned the same way for
    ## every piece of a level), so two pieces side by side have identical points, bit for
    ## bit, along their shared edge.
    cols*, rows*: int
    x*, y*: seq[float64]
    u*, v*: seq[float32]
    lineX*, lineY*: seq[float64] ## level-0 pixel position of each column and row of points

  KeptPiece* = object
    ## A piece resident in memory, as `chooseDrops` sees it.
    id*: int         ## the caller's name for it, passed back
    levelGap*: int   ## how many levels it is from the one now drawn (the sign is ignored)
    bytes*: int64
    lastUsed*: int64 ## a counter the caller raises when the piece is drawn; larger is newer
    wanted*: bool    ## the current frame needs it: never dropped

  Geom = object
    ## One level against level 0.
    rx, ry: float64 ## level-0 pixels per pixel of this level
    w, h: int       ## this level's size
    cols, rows: int ## pieces in the grid

func validSize(l: LevelSize): bool =
  l.width >= 1 and l.height >= 1 and l.width <= MaxLevelSide and l.height <= MaxLevelSide

func gridCount(size: int): int =
  (size + PieceSide - 1) div PieceSide

func geomOf(levels: openArray[LevelSize], level: int, g: var Geom): bool =
  ## False unless level 0 and `level` are both pictures.
  result = false
  if levels.len > 0 and level >= 0 and level < levels.len and validSize(levels[0]) and
      validSize(levels[level]):
    let l = levels[level]
    g = Geom(rx: float64(levels[0].width) / float64(l.width),
      ry: float64(levels[0].height) / float64(l.height), w: l.width, h: l.height,
      cols: gridCount(l.width), rows: gridCount(l.height))
    result = true

func localPixelSize*(p: Placement): float64 =
  ## The larger side of a level-0 pixel in map units: from the affine of a direct
  ## placement, from `pixelSize` of a mesh. NaN for a placement that is not drawn or
  ## whose numbers are not usable.
  result = NaN
  case p.kind
  of pkDirect:
    let s = max(hypot(p.affine.a, p.affine.d), hypot(p.affine.b, p.affine.e))
    if s.finiteNumber and s > 0.0:
      result = s
  of pkMesh:
    if p.pixelSize.finiteNumber and p.pixelSize > 0.0:
      result = p.pixelSize
  else:
    discard

func levelFor*(levels: openArray[LevelSize], pixelSize, mapPerPixel: float64): int =
  ## The level to draw: of the levels whose pixel (`pixelSize` times the level's
  ## shrinking of level 0, the geometric mean of its two sides) is not more than one
  ## screen pixel (`mapPerPixel` map units) plus 6 %, the coarsest; when even level 0 is
  ## coarser than that (zoomed in) level 0, and a tie goes to the finer level. The 6 % keeps
  ## the choice from flipping on rounding noise at an exact 1:1 zoom. Gives 0 for no levels,
  ## a level 0 of no size or a size or scale that is not a positive finite number. Levels
  ## of no size are never chosen.
  result = 0
  if levels.len > 0 and validSize(levels[0]) and pixelSize.finiteNumber and pixelSize > 0.0 and
      mapPerPixel.finiteNumber and mapPerPixel > 0.0:
    let limit = mapPerPixel * (1.0 + LevelSlack)
    var best = -1
    var bestPx = 0.0
    var finest = 0
    var finestPx = Inf
    for k in 0 ..< levels.len:
      if validSize(levels[k]):
        let ratio = sqrt((float64(levels[0].width) / float64(levels[k].width)) *
          (float64(levels[0].height) / float64(levels[k].height)))
        let px = pixelSize * ratio
        if px <= limit and px > bestPx:
          best = k
          bestPx = px
        if px < finestPx:
          finest = k
          finestPx = px
    result = if best >= 0: best else: finest

func pieceIndex(v: float64, count: int): int =
  ## `floor(v)` clamped to 0 .. count - 1; `v` may be any float.
  if v.isNaN:
    0
  else:
    int(clamp(floor(v), 0.0, float64(count - 1)))

func lastIndex(v: float64, count: int): int =
  ## The last piece a range ending at `v` (in pieces) reaches: a range ending exactly on an
  ## edge does not reach the piece behind it.
  pieceIndex(ceil(v) - 1.0, count)

func viewOk(v: Bounds): bool =
  v.west.finiteNumber and v.east.finiteNumber and v.south.finiteNumber and
    v.north.finiteNumber and v.west <= v.east and v.south <= v.north and
    abs(v.west) <= MaxCoordinate and abs(v.east) <= MaxCoordinate and
    abs(v.south) <= MaxCoordinate and abs(v.north) <= MaxCoordinate

func before(a, b: WantedPiece): bool =
  ## `a` is wanted sooner than `b`: in the view before the ring, then nearer the centre,
  ## then by row and column so that the order is the same on every run.
  if a.ring != b.ring:
    not a.ring
  elif a.dist != b.dist:
    a.dist < b.dist
  elif a.key.row != b.key.row:
    a.key.row < b.key.row
  else:
    a.key.col < b.key.col

func cmpWanted(a, b: WantedPiece): int =
  if before(a, b): -1
  elif before(b, a): 1
  else: 0

proc offer(found: var seq[WantedPiece], maxCount: int, w: WantedPiece) =
  ## Keeps the `maxCount` soonest pieces offered in `found`, a heap whose root is the latest
  ## of them.
  if found.len < maxCount:
    found.add w
    var i = found.high
    while i > 0 and before(found[(i - 1) div 2], found[i]):
      swap(found[(i - 1) div 2], found[i])
      i = (i - 1) div 2
  elif before(w, found[0]):
    found[0] = w
    var i = 0
    while true:
      let l = 2 * i + 1
      let r = l + 1
      var m = i
      if l < found.len and before(found[m], found[l]):
        m = l
      if r < found.len and before(found[m], found[r]):
        m = r
      if m == i:
        break
      swap(found[m], found[i])
      i = m

func rectHits(lo, hi, rlo, rhi: float64, strict: bool): bool =
  if strict: hi > rlo and lo < rhi else: hi >= rlo and lo <= rhi

func quadHits(q: array[4, tuple[x, y: float64]], v: Bounds, strict: bool): bool =
  ## Whether the parallelogram `q` (corners in the order top left, top right, bottom left,
  ## bottom right) and the rectangle `v` overlap: with `strict`, in an area, else touching
  ## counts. The separating axes are the rectangle's two and the parallelogram's two.
  var lox = q[0].x
  var hix = q[0].x
  var loy = q[0].y
  var hiy = q[0].y
  for p in q:
    lox = min(lox, p.x)
    hix = max(hix, p.x)
    loy = min(loy, p.y)
    hiy = max(hiy, p.y)
  result = rectHits(lox, hix, v.west, v.east, strict) and
    rectHits(loy, hiy, v.south, v.north, strict)
  if result and (q[1].y != q[0].y or q[2].y != q[0].y):
    let rc = [(v.west, v.south), (v.east, v.south), (v.west, v.north), (v.east, v.north)]
    for k in 1 .. 2:
      let nx = -(q[k].y - q[0].y)
      let ny = q[k].x - q[0].x
      if result and (nx != 0.0 or ny != 0.0):
        var qlo = Inf
        var qhi = -Inf
        var rlo = Inf
        var rhi = -Inf
        for p in q:
          let d = p.x * nx + p.y * ny
          qlo = min(qlo, d)
          qhi = max(qhi, d)
        for p in rc:
          let d = p[0] * nx + p[1] * ny
          rlo = min(rlo, d)
          rhi = max(rhi, d)
        result = rectHits(qlo, qhi, rlo, rhi, strict)

func levelPixelRect(g: Geom, col, row: int): tuple[x0, y0, x1, y1: int] =
  ## The pixels of the piece, in its own level.
  let x0 = col * PieceSide
  let y0 = row * PieceSide
  (x0, y0, min(x0 + PieceSide, g.w), min(y0 + PieceSide, g.h))

func edge0(g: Geom, px, py: int): tuple[x, y: float64] =
  ## A level pixel position as level-0 pixels. The one expression every neighbour uses, so
  ## that a shared edge is bit for bit the same.
  (float64(px) * g.rx, float64(py) * g.ry)

proc wantedDirect(found: var seq[WantedPiece], total: var int, p: Placement, g: Geom,
    level: int, view, wide: Bounds, ring: bool, maxCount: int) =
  let t = p.affine
  if t.isUsable:
    let det = t.determinant
    var lox = Inf
    var hix = -Inf
    var loy = Inf
    var hiy = -Inf
    for c in [(wide.west, wide.south), (wide.east, wide.south), (wide.west, wide.north),
        (wide.east, wide.north)]:
      let dx = c[0] - t.c
      let dy = c[1] - t.f
      let px = (t.e * dx - t.b * dy) / det / g.rx / float64(PieceSide)
      let py = (t.a * dy - t.d * dx) / det / g.ry / float64(PieceSide)
      lox = min(lox, px)
      hix = max(hix, px)
      loy = min(loy, py)
      hiy = max(hiy, py)
    if lox.finiteNumber and hix.finiteNumber and loy.finiteNumber and hiy.finiteNumber and
        hix >= 0.0 and hiy >= 0.0 and lox <= float64(g.cols) and loy <= float64(g.rows):
      let c0 = pieceIndex(lox, g.cols)
      let c1 = max(c0, lastIndex(hix, g.cols))
      let r0 = pieceIndex(loy, g.rows)
      let r1 = max(r0, lastIndex(hiy, g.rows))
      let strictView = view.east > view.west and view.north > view.south
      let strictWide = wide.east > wide.west and wide.north > wide.south
      let cx = view.west + (view.east - view.west) / 2.0
      let cy = view.south + (view.north - view.south) / 2.0
      for row in r0 .. r1:
        for col in c0 .. c1:
          let r = g.levelPixelRect(col, row)
          let a = g.edge0(r.x0, r.y0)
          let b = g.edge0(r.x1, r.y1)
          let q = [t.apply(a.x, a.y), t.apply(b.x, a.y), t.apply(a.x, b.y),
            t.apply(b.x, b.y)]
          let inView = quadHits(q, view, strictView)
          if inView or (ring and quadHits(q, wide, strictWide)):
            let m = t.apply((a.x + b.x) / 2.0, (a.y + b.y) / 2.0)
            let d = hypot(m.x - cx, m.y - cy)
            if d.finiteNumber:
              if inView:
                inc total
              found.offer(maxCount, WantedPiece(key: PieceKey(level: level, col: col,
                row: row), ring: not inView, dist: d))

func meshUsable(m: Mesh): bool =
  m.cols >= 2 and m.rows >= 2 and m.cols <= MaxMeshNodes and m.rows <= MaxMeshNodes and
    m.x.len == m.cols * m.rows and m.y.len == m.x.len and m.stepX > 0.0 and
    m.stepX.finiteNumber and m.stepY > 0.0 and m.stepY.finiteNumber

proc wantedMesh(found: var seq[WantedPiece], scratch: var WantedScratch, total: var int,
    p: Placement, g: Geom, level: int, w0, h0: float64, view, wide: Bounds, ring: bool,
    maxCount: int) =
  let m = p.mesh
  if m.meshUsable:
    let strictView = view.east > view.west and view.north > view.south
    let strictWide = wide.east > wide.west and wide.north > wide.south
    let cx = view.west + (view.east - view.west) / 2.0
    let cy = view.south + (view.north - view.south) / 2.0
    var cmin = high(int)
    var cmax = -1
    var rmin = high(int)
    var rmax = -1
    # Each mesh cell that may touch the view (its four nodes' box does) names the pieces
    # its picture area lies in. A cell's mapped area is inside the box of its nodes, so the
    # set holds every piece the view needs and a few more at a bent edge.
    template eachCell(body: untyped) =
      for r in 0 ..< m.rows - 1:
        for c in 0 ..< m.cols - 1:
          let i = r * m.cols + c
          let j = i + m.cols
          let bx0 = min(min(m.x[i], m.x[i + 1]), min(m.x[j], m.x[j + 1]))
          let bx1 = max(max(m.x[i], m.x[i + 1]), max(m.x[j], m.x[j + 1]))
          let by0 = min(min(m.y[i], m.y[i + 1]), min(m.y[j], m.y[j + 1]))
          let by1 = max(max(m.y[i], m.y[i + 1]), max(m.y[j], m.y[j + 1]))
          if rectHits(bx0, bx1, wide.west, wide.east, strictWide) and
              rectHits(by0, by1, wide.south, wide.north, strictWide):
            let inView {.inject.} = rectHits(bx0, bx1, view.west, view.east, strictView) and
              rectHits(by0, by1, view.south, view.north, strictView)
            let xa = float64(c) * m.stepX
            let xb = min(float64(c + 1) * m.stepX, w0)
            let ya = float64(r) * m.stepY
            let yb = min(float64(r + 1) * m.stepY, h0)
            if xa < w0 and ya < h0:
              let pc0 {.inject.} = pieceIndex(xa / g.rx / float64(PieceSide), g.cols)
              let pc1 {.inject.} = max(pc0, lastIndex(xb / g.rx / float64(PieceSide), g.cols))
              let pr0 {.inject.} = pieceIndex(ya / g.ry / float64(PieceSide), g.rows)
              let pr1 {.inject.} = max(pr0, lastIndex(yb / g.ry / float64(PieceSide), g.rows))
              body

    eachCell:
      cmin = min(cmin, pc0)
      cmax = max(cmax, pc1)
      rmin = min(rmin, pr0)
      rmax = max(rmax, pr1)
    if cmax >= 0:
      let bw = cmax - cmin + 1
      let words = (bw * (rmax - rmin + 1) + 63) div 64
      scratch.inView.setLen(words)
      scratch.inRing.setLen(words)
      for k in 0 ..< words:
        scratch.inView[k] = 0
        scratch.inRing[k] = 0
      eachCell:
        for pr in pr0 .. pr1:
          for pc in pc0 .. pc1:
            let k = (pr - rmin) * bw + (pc - cmin)
            scratch.inRing[k shr 6] = scratch.inRing[k shr 6] or (1'u64 shl (k and 63))
            if inView:
              scratch.inView[k shr 6] = scratch.inView[k shr 6] or (1'u64 shl (k and 63))
      for wi in 0 ..< words:
        var word = scratch.inRing[wi]
        while word != 0:
          let bit = countTrailingZeroBits(word)
          word = word and (word - 1)
          let k = wi * 64 + bit
          let col = cmin + k mod bw
          let row = rmin + k div bw
          let isView = (scratch.inView[k shr 6] and (1'u64 shl (k and 63))) != 0
          if isView or ring:
            let r = g.levelPixelRect(col, row)
            let a = g.edge0(r.x0, r.y0)
            let b = g.edge0(r.x1, r.y1)
            let c = p.meshAt((a.x + b.x) / 2.0, (a.y + b.y) / 2.0)
            let d = hypot(c.x - cx, c.y - cy)
            if d.finiteNumber:
              if isView:
                inc total
              found.offer(maxCount, WantedPiece(key: PieceKey(level: level, col: col,
                row: row), ring: not isView, dist: d))

proc wanted*(found: var seq[WantedPiece], scratch: var WantedScratch, p: Placement,
    levels: openArray[LevelSize], level: int, view: Bounds, maxCount: int,
    ring = false): int =
  ## Fills `found` with the pieces of `level` that the map rectangle `view` (in the
  ## placement's coordinates) overlaps, nearest the view's centre first, at most
  ## `maxCount` of them (the nearest ones when more are needed); with `ring`, the pieces
  ## within one piece's width outside the view follow them, flagged `ring`, as far as the
  ## count allows. Returns how many pieces lie in the view, whether or not `found` holds
  ## them all.
  ##
  ## A direct placement gives exactly the pieces whose parallelogram overlaps the view in
  ## an area (touching an edge or corner does not count, unless the view has no area). A
  ## mesh placement gives every such piece and possibly a few more where a mesh cell is
  ## bent; its work is proportional to the mesh's cells. Empty for no levels, a `level` out
  ## of range, a refused placement, or a view that is empty (west > east or south > north),
  ## has a NaN or infinite edge or reaches past 1e300.
  ##
  ## Allocates only when `found` or `scratch` must grow; reuse both between calls.
  found.setLen(0)
  result = 0
  var g: Geom
  if maxCount >= 1 and view.viewOk and geomOf(levels, level, g):
    let px = localPixelSize(p)
    var pad = 0.0
    if ring and px.finiteNumber:
      pad = float64(PieceSide) * px * max(g.rx, g.ry)
      if not (pad.finiteNumber and pad < MaxCoordinate / 4.0):
        pad = 0.0
    let wide = Bounds(west: view.west - pad, south: view.south - pad, east: view.east + pad,
      north: view.north + pad)
    let w0 = float64(levels[0].width)
    let h0 = float64(levels[0].height)
    case p.kind
    of pkDirect:
      wantedDirect(found, result, p, g, level, view, wide, ring, maxCount)
    of pkMesh:
      wantedMesh(found, scratch, result, p, g, level, w0, h0, view, wide, ring, maxCount)
    else:
      discard
    found.sort(cmpWanted)

proc clearVertices(pm: var PieceMesh) =
  pm.cols = 0
  pm.rows = 0
  pm.x.setLen(0)
  pm.y.setLen(0)
  pm.u.setLen(0)
  pm.v.setLen(0)
  pm.lineX.setLen(0)
  pm.lineY.setLen(0)

proc nodeLines(lines: var seq[float64], lo, hi, step: float64, nodes: int, full: float64) =
  ## `lo`, then the mesh nodes (every `stride`-th, the stride a power of two chosen from
  ## the span of a whole piece `full`) strictly between `lo` and `hi`, then `hi`.
  lines.add lo
  let perPiece = full / step
  var stride = 1
  while float64(stride) * float64(MaxLinesPerPiece) < perPiece and stride < (1 shl 20):
    stride *= 2
  var i = int(clamp(floor(lo / step), 0.0, float64(nodes))) + 1
  i = ((i + stride - 1) div stride) * stride
  while i < nodes and float64(i) * step < hi:
    let pos = float64(i) * step
    if pos > lo:
      lines.add pos
    i += stride
  lines.add hi

proc pieceVertices*(pm: var PieceMesh, p: Placement, levels: openArray[LevelSize],
    key: PieceKey): bool =
  ## Fills `pm` with the vertices of one piece (see `PieceMesh`). A direct placement gives
  ## its four corners from the affine; a mesh placement gives a grid with a line at the
  ## mesh nodes the piece crosses, each point from `meshAt`. Returns false, with `pm` empty,
  ## for a key that is not a piece of the picture, a placement that is not drawn, or a
  ## position that is not a finite number. Allocates only when `pm`'s arrays must grow.
  result = false
  pm.clearVertices
  var g: Geom
  if geomOf(levels, key.level, g) and key.col >= 0 and key.col < g.cols and key.row >= 0 and
      key.row < g.rows and (p.kind == pkDirect or (p.kind == pkMesh and p.mesh.meshUsable)):
    let r = g.levelPixelRect(key.col, key.row)
    let a = g.edge0(r.x0, r.y0)
    let b = g.edge0(r.x1, r.y1)
    if p.kind == pkDirect:
      pm.lineX.add a.x
      pm.lineX.add b.x
      pm.lineY.add a.y
      pm.lineY.add b.y
    else:
      let m = p.mesh
      let full = g.edge0(PieceSide, PieceSide)
      nodeLines(pm.lineX, a.x, b.x, m.stepX, m.cols - 1, full.x)
      nodeLines(pm.lineY, a.y, b.y, m.stepY, m.rows - 1, full.y)
    pm.cols = pm.lineX.len
    pm.rows = pm.lineY.len
    let wpx = float64(r.x1 - r.x0)
    let hpx = float64(r.y1 - r.y0)
    for i in 0 ..< pm.cols:
      pm.u.add(if i == 0: 0.0'f32
        elif i == pm.cols - 1: 1.0'f32
        else: float32((pm.lineX[i] / g.rx - float64(r.x0)) / wpx))
    for j in 0 ..< pm.rows:
      pm.v.add(if j == 0: 0.0'f32
        elif j == pm.rows - 1: 1.0'f32
        else: float32((pm.lineY[j] / g.ry - float64(r.y0)) / hpx))
    var finite = true
    for j in 0 ..< pm.rows:
      for i in 0 ..< pm.cols:
        let pos = if p.kind == pkDirect: p.affine.apply(pm.lineX[i], pm.lineY[j])
          else: p.mesh.meshAt(pm.lineX[i], pm.lineY[j])
        finite = finite and pos.x.finiteNumber and pos.y.finiteNumber
        pm.x.add pos.x
        pm.y.add pos.y
    if finite:
      result = true
    else:
      pm.clearVertices

func dropsFirst(a, b: KeptPiece): int =
  ## Order of letting go: the frame does not need it (those only are ever dropped), the
  ## furthest from the level drawn, the oldest, the largest, then the lowest id.
  result = cmp(abs(b.levelGap), abs(a.levelGap))
  if result == 0:
    result = cmp(a.lastUsed, b.lastUsed)
  if result == 0:
    result = cmp(b.bytes, a.bytes)
  if result == 0:
    result = cmp(a.id, b.id)

proc chooseDrops*(kept: openArray[KeptPiece], budget: int64, drops: var seq[KeptPiece]) =
  ## Sets `drops` to the pieces to let go of, in the order to let them go, so that what
  ## remains of `kept` is within `budget` bytes (a negative budget is 0). Only pieces
  ## not `wanted` are ever chosen, those furthest in level from the one drawn first, then
  ## the least recently used, so if the wanted pieces alone are over the budget, all
  ## the others go and the rest stays. Takes no more than needed: none when `kept` is within
  ## the budget. A negative size counts as 0; sums stop at the largest `int64`.
  ## Allocates only when `drops` must grow.
  drops.setLen(0)
  var total = 0'i64
  for k in kept:
    let b = max(k.bytes, 0'i64)
    total = if total > high(int64) - b: high(int64) else: total + b
  let limit = max(budget, 0'i64)
  if total > limit:
    for k in kept:
      if not k.wanted:
        drops.add k
    drops.sort(dropsFirst)
    var left = total
    var n = 0
    while n < drops.len and left > limit:
      left -= max(drops[n].bytes, 0'i64)
      inc n
    drops.setLen(n)
