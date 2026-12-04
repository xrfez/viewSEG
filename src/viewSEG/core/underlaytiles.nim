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
## For whoever draws the pieces:
## - A piece's texture is its own `w` x `h` pixels (the last piece of a row or column is
##   smaller than 512; it is never padded). `PieceMesh.u` and `v` run from 0 at the
##   texture's outer edge to 1 at its opposite outer edge, so an edge piece's coordinates
##   are already divided by its real size. Linear filtering at a piece's border reads past
##   the texture: the drawer needs a one-texel gutter or clamping to the edge texel.
## - Pieces of different levels do not share edge vertices (their grids differ), so a piece
##   of a coarser level that stands in for a missing finer one must be drawn UNDER the finer
##   ones (painter's order, coarse first), never beside them: side by side the two meet in
##   slivers and cracks. Pieces of one level share their edges exactly (see `PieceMesh`).
##
## Cost of a call. `wanted` for a direct placement takes time proportional to `maxCount`
## plus the number of piece rows the view crosses (at most 2048), however many pieces are in
## the view. For a mesh placement it takes time proportional to the mesh's 32 x 32 cell
## blocks, plus the cells of the blocks only partly in the view, plus a word per 64 pieces
## of the box around the view, plus `maxCount` times the log of itself; see `wanted`.
##
## Integer arithmetic is on `int` (64 bits) with every size at most `MaxLevelSide`, so no
## product of two sizes or piece counts can overflow; floats are clamped before they become
## integers.

import std/[bitops, math]
import ./underlayplace

const
  PieceSide* = 512
    ## Pixels along a side of a full piece (the same as `core/tiffpixels.MaxPieceSide`).
  MaxWantedPieces* = 256
    ## A sensible `maxCount` for `wanted`. A 3840 x 2160 view of one picture needs most at the
    ## coarse end of a level (the level a little under twice as fine as a screen pixel): over
    ## a zoom sweep of 1 % steps and five offsets of the view, 135 pieces in the view and
    ## 187 with the ring of one piece around it; 256 covers that with room.
  MaxLevelSide* = 1 shl 20
    ## Sizes beyond this are taken as not a picture (the reader's limit).
  MaxKeptBytes* = 1'i64 shl 40
    ## `chooseDrops` counts no piece as larger than this.
  BlockCells = 32
  MeshSelectCap = 8192
  MeshWindow = 45
  LevelSlack = 1.0 / 16.0
    ## A level may be this much (6 %) coarser than a screen pixel and still be chosen, so
    ## that a zoom of exactly 1:1 does not flip levels on rounding noise.
  MaxStride = 1 shl 20
  MaxLines = 129
    ## The most lines a piece has along one side (two edges and 127 mesh lines).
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
    dist*: float64
      ## From the centre of the piece's full 512-pixel square to the centre of the view, in
      ## map units. (A last piece smaller than 512 keeps its full square's centre, which
      ## may lie past the picture: a mesh placement takes it at the picture's edge.)

  Stream = object
    ## The pieces of one row segment, outwards from the one nearest the view's centre.
    row, a, b, l, r: int
    ld, rd, bd: float64
    bcol: int
    bleft, alive: bool

  WantedScratch* = object
    ## Memory `wanted` reuses between calls.
    inView, inRing: seq[uint64]
    streams: seq[Stream]
    heap: seq[int32]
    vLo, vHi, wLo, wHi: seq[int]

  MeshIndex* = object
    ## What `wanted` and `pieceVertices` need to know about one mesh placement, built once
    ## by `buildMeshIndex`: the box around each block of 32 x 32 cells, how much the mesh
    ## bends (the largest second difference of its nodes along each axis, and the largest
    ## mixed difference over a cell, in map units), and a fingerprint of the mesh (its two
    ## steps, its four corner nodes and its middle node, bit for bit).
    ## An index only fits the placement it was built from; one whose size or fingerprint
    ## differs makes `wanted` and `pieceVertices` give nothing. (A mesh that differs only in
    ## nodes other than those five is not noticed: build a new index when a placement is
    ## made again.)
    usable: bool
    cols, rows, blocksX, blocksY: int
    x0, x1, y0, y1: seq[float64]
    clean: seq[bool]
    d2x, d2y, dxy: float64
    print: array[12, float64]

  PieceMesh* = object
    ## The vertices of one piece as a grid of `cols` x `rows` points, row by row from the
    ## top: point (i, j) is at index `j * cols + i`, lies at map position (`x`, `y`) and
    ## shows the piece's picture at (`u[i]`, `v[j]`), each from 0 (the piece's left or top
    ## edge) to 1 (its right or bottom edge). A direct placement has 2 x 2 points; a mesh
    ## placement has a line at every mesh node the piece crosses, thinned by a stride that
    ## depends only on the level (so two pieces side by side have identical points, bit for
    ## bit, along their shared edge). The thinning keeps the grid, drawn as two triangles per
    ## cell, within half a pixel of the level drawn of the mesh's own surface, unless
    ## `stray` says otherwise (`pieceVertices`). At most 129 x 129 points: 266 KB of
    ## positions.
    ##
    ## Draw each grid cell as two triangles split along the diagonal from point (i, j) to
    ## point (i + 1, j + 1). (The bound on `stray` holds for the other diagonal too, but the
    ## surface differs, so use one throughout.)
    cols*, rows*: int
    stray*: float64
      ## 0 when the bound above holds; otherwise an upper bound, in pixels of the level
      ## drawn, of how far a point of the drawn surface may lie from the mesh's (the cap of
      ## 129 lines a side made the bound unreachable, or the mesh bends more than even every
      ## node can follow). 0 too when the placement gives no pixel size.
    x*, y*: seq[float64]
    u*, v*: seq[float32]
    lineX*, lineY*: seq[float64] ## level-0 pixel position of each column and row of points

  KeptPiece* = object
    ## A piece resident in memory, as `chooseDrops` sees it.
    id*: int         ## the caller's name for it, passed back
    levelGap*: int   ## how many levels it is from the one now drawn (the sign is ignored)
    bytes*: int64    ## counted as 0 to `MaxKeptBytes`
    lastUsed*: int64 ## a counter the caller raises when the piece is drawn; larger is newer
    wanted*: bool    ## the current frame needs it: never dropped

  Geom = object
    ## One level against level 0.
    rx, ry: float64 ## level-0 pixels per pixel of this level
    w, h: int       ## this level's size
    cols, rows: int ## pieces in the grid

  Pt = tuple[x, y: float64]
  Quad = array[4, Pt]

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
  ##
  ## There is no memory here. A caller that wants hysteresis keeps its previous level while
  ## the scale has moved by less than that 6 % since it last changed level, and calls this
  ## only when it has moved by more.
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

proc siftDown[T](a: var seq[T], start, n: int, less: proc (x, y: T): bool {.nimcall.}) =
  ## Restores the heap whose root `start` is the latest by `less`, among the first `n`.
  var i = start
  while true:
    let l = 2 * i + 1
    let r = l + 1
    var m = i
    if l < n and less(a[m], a[l]):
      m = l
    if r < n and less(a[m], a[r]):
      m = r
    if m == i:
      break
    swap(a[m], a[i])
    i = m

proc heapSort[T](a: var seq[T], less: proc (x, y: T): bool {.nimcall.}) =
  ## Sorts `a` in place, soonest first by `less`; allocates nothing.
  for i in countdown(a.len div 2 - 1, 0):
    siftDown(a, i, a.len, less)
  for e in countdown(a.len - 1, 1):
    swap(a[0], a[e])
    siftDown(a, 0, e, less)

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
    siftDown(found, 0, found.len, before)

func rectHits(lo, hi, rlo, rhi: float64, strict: bool): bool =
  if strict: hi > rlo and lo < rhi else: hi >= rlo and lo <= rhi

func levelPixelRect(g: Geom, col, row: int): tuple[x0, y0, x1, y1: int] =
  ## The pixels of the piece, in its own level.
  let x0 = col * PieceSide
  let y0 = row * PieceSide
  (x0, y0, min(x0 + PieceSide, g.w), min(y0 + PieceSide, g.h))

func edge0(g: Geom, px, py: int): tuple[x, y: float64] =
  ## A level pixel position as level-0 pixels. The one expression every neighbour uses, so
  ## that a shared edge is bit for bit the same.
  (float64(px) * g.rx, float64(py) * g.ry)

func centre0(g: Geom, col, row: int): tuple[x, y: float64] =
  ## The centre of the piece's full square, in level-0 pixels.
  (float64(col * PieceSide + PieceSide div 2) * g.rx,
    float64(row * PieceSide + PieceSide div 2) * g.ry)

# ---- direct placements

func pieceAt(t: Affine, g: Geom, x, y: float64): Pt =
  ## The map position (`x`, `y`) in the level's piece units, by the inverse of the affine.
  let det = t.determinant
  let dx = x - t.c
  let dy = y - t.f
  ((t.e * dx - t.b * dy) / det / g.rx / float64(PieceSide),
    (t.a * dy - t.d * dx) / det / g.ry / float64(PieceSide))

func pieceQuad(t: Affine, g: Geom, r: Bounds): Quad =
  ## The map rectangle `r` in the level's piece units, corners in order.
  [pieceAt(t, g, r.west, r.south), pieceAt(t, g, r.east, r.south),
    pieceAt(t, g, r.east, r.north), pieceAt(t, g, r.west, r.north)]

func clipHalf(src: openArray[Pt], n: int, dst: var array[8, Pt], y: float64,
    above: bool): int =
  ## Sutherland-Hodgman against the half-plane `y' >= y` (`above`) or `y' <= y`.
  result = 0
  for i in 0 ..< n:
    let p = src[i]
    let q = src[(i + 1) mod n]
    let pin = if above: p.y >= y else: p.y <= y
    let qin = if above: q.y >= y else: q.y <= y
    if pin:
      dst[result] = p
      inc result
    if pin != qin:
      dst[result] = (p.x + (y - p.y) * (q.x - p.x) / (q.y - p.y), y)
      inc result

func rowRange(q: Quad, qylo, qyhi: float64, row: int, w, h: float64, cols: int,
    strict: bool, c0, c1: var int): bool =
  ## The columns of piece row `row` that the quad `q` (the view in piece units) overlaps,
  ## `c0 .. c1`; false if none. The picture is `w` x `h` pieces. With `strict` an overlap
  ## is an area; otherwise touching counts.
  result = false
  let ylo = float64(row)
  let yhi = min(float64(row + 1), h)
  if (if strict: qyhi > ylo and qylo < yhi else: qyhi >= ylo and qylo <= yhi):
    var a, b: array[8, Pt]
    var n = clipHalf(q, 4, a, ylo, true)
    if n > 0:
      n = clipHalf(a, n, b, yhi, false)
    if n > 0:
      var xs = b[0].x
      var xe = b[0].x
      for i in 1 ..< n:
        xs = min(xs, b[i].x)
        xe = max(xe, b[i].x)
      xs = max(xs, 0.0)
      xe = min(xe, w)
      if (if strict: xe > xs else: xe >= xs):
        c0 = pieceIndex(xs, cols)
        c1 = max(c0, if strict: lastIndex(xe, cols) else: pieceIndex(xe, cols))
        result = true

proc streamBest(s: var Stream) =
  ## Sets the stream's best candidate: the nearer of its next piece to the left and to the
  ## right.
  let lOk = s.l >= s.a
  let rOk = s.r <= s.b
  s.alive = lOk or rOk
  if lOk and (not rOk or s.ld < s.rd or (s.ld == s.rd and s.l < s.r)):
    s.bd = s.ld
    s.bcol = s.l
    s.bleft = true
  elif rOk:
    s.bd = s.rd
    s.bcol = s.r
    s.bleft = false

func streamBefore(a, b: Stream): bool =
  ## `a`'s best candidate comes before `b`'s.
  if a.bd != b.bd: a.bd < b.bd
  elif a.row != b.row: a.row < b.row
  else: a.bcol < b.bcol

proc heapDown(sc: var WantedScratch, start, n: int) =
  var i = start
  while true:
    let l = 2 * i + 1
    let r = l + 1
    var m = i
    if l < n and streamBefore(sc.streams[sc.heap[l]], sc.streams[sc.heap[m]]):
      m = l
    if r < n and streamBefore(sc.streams[sc.heap[r]], sc.streams[sc.heap[m]]):
      m = r
    if m == i:
      break
    swap(sc.heap[m], sc.heap[i])
    i = m

type DirectCtx = object
  t: Affine
  g: Geom
  cx, cy: float64

func pieceDist(c: DirectCtx, col, row: int): float64 =
  let p = c.g.centre0(col, row)
  let m = c.t.apply(p.x, p.y)
  hypot(m.x - c.cx, m.y - c.cy)

proc addStream(sc: var WantedScratch, c: DirectCtx, row, a, b: int) =
  ## A segment `a .. b` of piece row `row`, if it has pieces.
  if a <= b:
    # distance from the view's centre along the row is a convex quadratic in the column,
    # least at `cstar`; the pieces to its left and to its right are each in order
    let p0 = c.g.centre0(0, row)
    let m0 = c.t.apply(p0.x, p0.y)
    let ux = c.t.a * float64(PieceSide) * c.g.rx
    let uy = c.t.d * float64(PieceSide) * c.g.rx
    let cstar = -((m0.x - c.cx) * ux + (m0.y - c.cy) * uy) / (ux * ux + uy * uy)
    let s0 = if cstar.finiteNumber: int(clamp(floor(cstar), float64(a - 1), float64(b)))
      else: (a + b) div 2
    var s = Stream(row: row, a: a, b: b, l: s0, r: s0 + 1)
    if s.l >= a:
      s.ld = c.pieceDist(s.l, row)
    if s.r <= b:
      s.rd = c.pieceDist(s.r, row)
    streamBest(s)
    if s.alive:
      sc.streams.add s

proc emitStreams(found: var seq[WantedPiece], sc: var WantedScratch, c: DirectCtx,
    level: int, ring: bool, maxCount: int) =
  ## Appends to `found`, nearest first, the pieces of the streams in `sc.streams` until it
  ## holds `maxCount`, then empties the streams.
  let n0 = sc.streams.len
  sc.heap.setLen(n0)
  for i in 0 ..< n0:
    sc.heap[i] = int32(i)
  for i in countdown(n0 div 2 - 1, 0):
    sc.heapDown(i, n0)
  var n = n0
  while n > 0 and found.len < maxCount:
    let si = sc.heap[0]
    let s = sc.streams[si]
    found.add WantedPiece(key: PieceKey(level: level, col: s.bcol, row: s.row), ring: ring,
      dist: s.bd)
    if s.bleft:
      dec sc.streams[si].l
      if sc.streams[si].l >= s.a:
        sc.streams[si].ld = c.pieceDist(sc.streams[si].l, s.row)
    else:
      inc sc.streams[si].r
      if sc.streams[si].r <= s.b:
        sc.streams[si].rd = c.pieceDist(sc.streams[si].r, s.row)
    streamBest(sc.streams[si])
    if not sc.streams[si].alive:
      sc.heap[0] = sc.heap[n - 1]
      dec n
    sc.heapDown(0, n)
  sc.streams.setLen(0)

proc quadExtent(q: Quad, ylo, yhi: var float64): bool =
  ylo = q[0].y
  yhi = q[0].y
  result = true
  for p in q:
    ylo = min(ylo, p.y)
    yhi = max(yhi, p.y)
    result = result and p.x.finiteNumber and p.y.finiteNumber

proc wantedDirect(found: var seq[WantedPiece], sc: var WantedScratch, total: var int,
    p: Placement, g: Geom, level: int, view, wide: Bounds, ring: bool, maxCount: int) =
  let t = p.affine
  if t.isUsable:
    let qv = pieceQuad(t, g, view)
    let qw = if ring: pieceQuad(t, g, wide) else: qv
    var vylo, vyhi, wylo, wyhi: float64
    let w = float64(g.w) / float64(PieceSide)
    let h = float64(g.h) / float64(PieceSide)
    if quadExtent(qv, vylo, vyhi) and quadExtent(qw, wylo, wyhi) and wyhi > 0.0 and
        wylo < h:
      let strictV = view.east > view.west and view.north > view.south
      let strictW = wide.east > wide.west and wide.north > wide.south
      let rA = pieceIndex(wylo, g.rows)
      let rB = max(rA, lastIndex(wyhi, g.rows))
      let n = rB - rA + 1
      sc.vLo.setLen(n)
      sc.vHi.setLen(n)
      sc.wLo.setLen(n)
      sc.wHi.setLen(n)
      let c = DirectCtx(t: t, g: g, cx: view.west + (view.east - view.west) / 2.0,
        cy: view.south + (view.north - view.south) / 2.0)
      sc.streams.setLen(0)
      for k in 0 ..< n:
        let row = rA + k
        var c0, c1: int
        if rowRange(qv, vylo, vyhi, row, w, h, g.cols, strictV, c0, c1):
          sc.vLo[k] = c0
          sc.vHi[k] = c1
          total += c1 - c0 + 1
          sc.addStream(c, row, c0, c1)
        else:
          sc.vLo[k] = 0
          sc.vHi[k] = -1
      emitStreams(found, sc, c, level, false, maxCount)
      if ring and found.len < maxCount:
        for k in 0 ..< n:
          let row = rA + k
          var c0, c1: int
          if rowRange(qw, wylo, wyhi, row, w, h, g.cols, strictW, c0, c1):
            if sc.vLo[k] > sc.vHi[k]:
              sc.addStream(c, row, c0, c1)
            else:
              sc.addStream(c, row, c0, sc.vLo[k] - 1)
              sc.addStream(c, row, sc.vHi[k] + 1, c1)
        emitStreams(found, sc, c, level, true, maxCount)

# ---- mesh placements

func meshUsable(m: Mesh): bool =
  m.cols >= 2 and m.rows >= 2 and m.cols <= MaxMeshNodes and m.rows <= MaxMeshNodes and
    m.x.len == m.cols * m.rows and m.y.len == m.x.len and m.stepX > 0.0 and
    m.stepX.finiteNumber and m.stepY > 0.0 and m.stepY.finiteNumber

func fingerprint(m: Mesh): array[12, float64] =
  let last = m.cols * m.rows - 1
  let mid = (m.rows div 2) * m.cols + m.cols div 2
  [m.stepX, m.stepY, m.x[0], m.y[0], m.x[m.cols - 1], m.y[m.cols - 1], m.x[last - m.cols + 1],
    m.y[last - m.cols + 1], m.x[last], m.y[last], m.x[mid], m.y[mid]]

proc buildMeshIndex*(p: Placement): MeshIndex =
  ## The index of a mesh placement for `wanted` and `pieceVertices`; an index that fits
  ## nothing for any other placement. Allocates the index (at most about 550 KB: four
  ## floats and a flag for each of at most 129 x 129 blocks) and reads every node twice:
  ## about 0.5 s for 4097 x 4097 nodes, 30 ms for 1025 x 1025. Build it on a job thread when
  ## the placement is made, never on the UI thread and not per frame.
  result = MeshIndex()
  if p.kind == pkMesh and p.mesh.meshUsable:
    let m = p.mesh
    let bx = (m.cols - 1 + BlockCells - 1) div BlockCells
    let by = (m.rows - 1 + BlockCells - 1) div BlockCells
    result.usable = true
    result.cols = m.cols
    result.rows = m.rows
    result.blocksX = bx
    result.blocksY = by
    result.x0 = newSeq[float64](bx * by)
    result.x1 = newSeq[float64](bx * by)
    result.y0 = newSeq[float64](bx * by)
    result.y1 = newSeq[float64](bx * by)
    result.clean = newSeq[bool](bx * by)
    for jb in 0 ..< by:
      for ib in 0 ..< bx:
        var x0 = Inf
        var x1 = -Inf
        var y0 = Inf
        var y1 = -Inf
        var clean = true
        for r in jb * BlockCells .. min(jb * BlockCells + BlockCells, m.rows - 1):
          for c in ib * BlockCells .. min(ib * BlockCells + BlockCells, m.cols - 1):
            let i = r * m.cols + c
            if m.x[i].finiteNumber and m.y[i].finiteNumber:
              x0 = min(x0, m.x[i])
              x1 = max(x1, m.x[i])
              y0 = min(y0, m.y[i])
              y1 = max(y1, m.y[i])
            else:
              clean = false
        let k = jb * bx + ib
        result.x0[k] = x0
        result.x1[k] = x1
        result.y0[k] = y0
        result.y1[k] = y1
        result.clean[k] = clean
    for r in 0 ..< m.rows:
      for c in 0 ..< m.cols:
        let i = r * m.cols + c
        if c > 0 and c < m.cols - 1:
          let d = hypot(m.x[i - 1] - 2.0 * m.x[i] + m.x[i + 1],
            m.y[i - 1] - 2.0 * m.y[i] + m.y[i + 1])
          if d.finiteNumber:
            result.d2x = max(result.d2x, d)
        if r > 0 and r < m.rows - 1:
          let d = hypot(m.x[i - m.cols] - 2.0 * m.x[i] + m.x[i + m.cols],
            m.y[i - m.cols] - 2.0 * m.y[i] + m.y[i + m.cols])
          if d.finiteNumber:
            result.d2y = max(result.d2y, d)
        if c < m.cols - 1 and r < m.rows - 1:
          let j = i + m.cols
          let d = hypot(m.x[i] - m.x[i + 1] - m.x[j] + m.x[j + 1],
            m.y[i] - m.y[i + 1] - m.y[j] + m.y[j + 1])
          if d.finiteNumber:
            result.dxy = max(result.dxy, d)
    result.print = fingerprint(m)

func fits(idx: MeshIndex, m: Mesh): bool =
  result = idx.usable and m.meshUsable and idx.cols == m.cols and idx.rows == m.rows
  if result:
    let f = fingerprint(m)
    for i in 0 ..< f.len:
      result = result and cast[uint64](f[i]) == cast[uint64](idx.print[i])

func boxDist(x0, x1, y0, y1, px, py: float64): float64 =
  ## How far the point is from the box (0 inside it).
  hypot(max(max(x0 - px, px - x1), 0.0), max(max(y0 - py, py - y1), 0.0))

func cross(ax, ay, bx, by, px, py: float64): float64 =
  (bx - ax) * (py - ay) - (by - ay) * (px - ax)

func inTriangle(a, b, c, p: Pt): bool =
  let d1 = cross(a.x, a.y, b.x, b.y, p.x, p.y)
  let d2 = cross(b.x, b.y, c.x, c.y, p.x, p.y)
  let d3 = cross(c.x, c.y, a.x, a.y, p.x, p.y)
  not ((d1 < 0.0 or d2 < 0.0 or d3 < 0.0) and (d1 > 0.0 or d2 > 0.0 or d3 > 0.0))

proc cellParams(m: Mesh, i: int, px, py: float64): tuple[tx, ty: float64] =
  ## Where in the cell whose top-left node is `i` the map point lies, as fractions of the
  ## cell (Newton's method on the bilinear map, kept inside the cell).
  let j = i + m.cols
  var tx = 0.5
  var ty = 0.5
  for it in 0 ..< 10:
    let bx = m.x[i + 1] - m.x[i]
    let by = m.y[i + 1] - m.y[i]
    let cx = m.x[j] - m.x[i]
    let cy = m.y[j] - m.y[i]
    let dx = m.x[i] - m.x[i + 1] - m.x[j] + m.x[j + 1]
    let dy = m.y[i] - m.y[i + 1] - m.y[j] + m.y[j + 1]
    let fx = m.x[i] + bx * tx + cx * ty + dx * tx * ty - px
    let fy = m.y[i] + by * tx + cy * ty + dy * tx * ty - py
    let ax = bx + dx * ty
    let ay = by + dy * ty
    let qx = cx + dx * tx
    let qy = cy + dy * tx
    let det = ax * qy - ay * qx
    if det != 0.0 and det.finiteNumber:
      tx = clamp(tx - (fx * qy - fy * qx) / det, 0.0, 1.0)
      ty = clamp(ty - (ax * fy - ay * fx) / det, 0.0, 1.0)
  (tx, ty)

proc anchorPiece(p: Placement, idx: MeshIndex, g: Geom, w0, h0: float64, view: Bounds,
    cx, cy: float64, col, row: var int): bool =
  ## The piece that holds the view's centre: the mesh cell the centre lies in (found in the
  ## blocks nearest to it) and the place in the cell by Newton's method. A centre outside
  ## the picture gives the piece under the nearest cell that meets the view.
  result = false
  let m = p.mesh
  var dmin = Inf
  for k in 0 ..< idx.blocksX * idx.blocksY:
    if rectHits(idx.x0[k], idx.x1[k], view.west, view.east, false) and
        rectHits(idx.y0[k], idx.y1[k], view.south, view.north, false):
      dmin = min(dmin, boxDist(idx.x0[k], idx.x1[k], idx.y0[k], idx.y1[k], cx, cy))
  if dmin < Inf:
    var bestD = Inf
    var bestI = -1
    var bestC = 0
    var bestR = 0
    for jb in 0 ..< idx.blocksY:
      for ib in 0 ..< idx.blocksX:
        let k = jb * idx.blocksX + ib
        if bestD > 0.0 and rectHits(idx.x0[k], idx.x1[k], view.west, view.east, false) and
            rectHits(idx.y0[k], idx.y1[k], view.south, view.north, false) and
            boxDist(idx.x0[k], idx.x1[k], idx.y0[k], idx.y1[k], cx, cy) <= dmin:
          for r in jb * BlockCells ..< min((jb + 1) * BlockCells, m.rows - 1):
            for c in ib * BlockCells ..< min((ib + 1) * BlockCells, m.cols - 1):
              let i = r * m.cols + c
              let j = i + m.cols
              let d = boxDist(min(min(m.x[i], m.x[i + 1]), min(m.x[j], m.x[j + 1])),
                max(max(m.x[i], m.x[i + 1]), max(m.x[j], m.x[j + 1])),
                min(min(m.y[i], m.y[i + 1]), min(m.y[j], m.y[j + 1])),
                max(max(m.y[i], m.y[i + 1]), max(m.y[j], m.y[j + 1])), cx, cy)
              if d < bestD or (d == 0.0 and bestD == 0.0 and bestI < 0):
                var inside = d > 0.0
                if d == 0.0:
                  let pt = (x: cx, y: cy)
                  let n00 = (x: m.x[i], y: m.y[i])
                  let n10 = (x: m.x[i + 1], y: m.y[i + 1])
                  let n11 = (x: m.x[j + 1], y: m.y[j + 1])
                  let n01 = (x: m.x[j], y: m.y[j])
                  inside = inTriangle(n00, n10, n11, pt) or inTriangle(n00, n11, n01, pt)
                if inside:
                  bestD = if d == 0.0: 0.0 else: d
                  bestI = i
                  bestC = c
                  bestR = r
    if bestI >= 0:
      let t = m.cellParams(bestI, cx, cy)
      let px = (float64(bestC) + t.tx) * m.stepX
      let py = (float64(bestR) + t.ty) * m.stepY
      col = pieceIndex(min(px, w0) / g.rx / float64(PieceSide), g.cols)
      row = pieceIndex(min(py, h0) / g.ry / float64(PieceSide), g.rows)
      result = true

proc setBits(bits: var seq[uint64], start, n: int) =
  ## Sets the bits `start ..< start + n`.
  var i = start
  let e = start + n
  while i < e:
    let w = i shr 6
    let lo = i and 63
    let cnt = min(64 - lo, e - i)
    let mask = if cnt == 64: not 0'u64 else: ((1'u64 shl cnt) - 1) shl lo
    bits[w] = bits[w] or mask
    i += cnt

type PieceRange = object
  c0, c1, r0, r1: int

func piecesOfRect(g: Geom, w0, h0, xa, xb, ya, yb: float64, pr: var PieceRange): bool =
  ## The pieces holding the level-0 pixel rectangle; false when it is outside the picture.
  result = false
  if xa < w0 and ya < h0:
    let c0 = pieceIndex(xa / g.rx / float64(PieceSide), g.cols)
    let r0 = pieceIndex(ya / g.ry / float64(PieceSide), g.rows)
    pr = PieceRange(c0: c0, r0: r0,
      c1: max(c0, lastIndex(min(xb, w0) / g.rx / float64(PieceSide), g.cols)),
      r1: max(r0, lastIndex(min(yb, h0) / g.ry / float64(PieceSide), g.rows)))
    result = true

proc wantedMesh(found: var seq[WantedPiece], sc: var WantedScratch, total: var int,
    p: Placement, idx: MeshIndex, g: Geom, level: int, w0, h0: float64, view, wide: Bounds,
    ring: bool, maxCount: int) =
  let m = p.mesh
  if idx.fits(m):
    let strictV = view.east > view.west and view.north > view.south
    let strictW = wide.east > wide.west and wide.north > wide.south
    let cx = view.west + (view.east - view.west) / 2.0
    let cy = view.south + (view.north - view.south) / 2.0
    var cmin = high(int)
    var cmax = -1
    var rmin = high(int)
    var rmax = -1
    var pr = PieceRange()
    # Pass 1: the box of pieces under the blocks that meet the view.
    for jb in 0 ..< idx.blocksY:
      for ib in 0 ..< idx.blocksX:
        let k = jb * idx.blocksX + ib
        if rectHits(idx.x0[k], idx.x1[k], wide.west, wide.east, strictW) and
            rectHits(idx.y0[k], idx.y1[k], wide.south, wide.north, strictW) and
            piecesOfRect(g, w0, h0, float64(ib * BlockCells) * m.stepX,
              float64((ib + 1) * BlockCells) * m.stepX, float64(jb * BlockCells) * m.stepY,
              float64((jb + 1) * BlockCells) * m.stepY, pr):
          cmin = min(cmin, pr.c0)
          cmax = max(cmax, pr.c1)
          rmin = min(rmin, pr.r0)
          rmax = max(rmax, pr.r1)
    if cmax >= 0:
      let bw = cmax - cmin + 1
      let words = (bw * (rmax - rmin + 1) + 63) div 64
      sc.inView.setLen(words)
      sc.inRing.setLen(words)
      for k in 0 ..< words:
        sc.inView[k] = 0
        sc.inRing[k] = 0
      template fill(bits: var seq[uint64], q: PieceRange) =
        for r in q.r0 .. q.r1:
          setBits(bits, (r - rmin) * bw + (q.c0 - cmin), q.c1 - q.c0 + 1)

      # Pass 2: the pieces under each cell that meets the view, a block at a time; a block
      # whose box lies inside the view needs no look at its cells.
      for jb in 0 ..< idx.blocksY:
        for ib in 0 ..< idx.blocksX:
          let k = jb * idx.blocksX + ib
          let bx0 = idx.x0[k]
          let bx1 = idx.x1[k]
          let by0 = idx.y0[k]
          let by1 = idx.y1[k]
          if rectHits(bx0, bx1, wide.west, wide.east, strictW) and
              rectHits(by0, by1, wide.south, wide.north, strictW) and
              piecesOfRect(g, w0, h0, float64(ib * BlockCells) * m.stepX,
                float64((ib + 1) * BlockCells) * m.stepX, float64(jb * BlockCells) * m.stepY,
                float64((jb + 1) * BlockCells) * m.stepY, pr):
            if idx.clean[k] and bx0 >= view.west and bx1 <= view.east and by0 >= view.south and
                by1 <= view.north:
              sc.inView.fill(pr)
              sc.inRing.fill(pr)
            else:
              for r in jb * BlockCells ..< min((jb + 1) * BlockCells, m.rows - 1):
                for c in ib * BlockCells ..< min((ib + 1) * BlockCells, m.cols - 1):
                  let i = r * m.cols + c
                  let j = i + m.cols
                  let cx0 = min(min(m.x[i], m.x[i + 1]), min(m.x[j], m.x[j + 1]))
                  let cx1 = max(max(m.x[i], m.x[i + 1]), max(m.x[j], m.x[j + 1]))
                  let cy0 = min(min(m.y[i], m.y[i + 1]), min(m.y[j], m.y[j + 1]))
                  let cy1 = max(max(m.y[i], m.y[i + 1]), max(m.y[j], m.y[j + 1]))
                  var q = PieceRange()
                  if rectHits(cx0, cx1, wide.west, wide.east, strictW) and
                      rectHits(cy0, cy1, wide.south, wide.north, strictW) and
                      piecesOfRect(g, w0, h0, float64(c) * m.stepX, float64(c + 1) * m.stepX,
                        float64(r) * m.stepY, float64(r + 1) * m.stepY, q):
                    sc.inRing.fill(q)
                    if rectHits(cx0, cx1, view.west, view.east, strictV) and
                        rectHits(cy0, cy1, view.south, view.north, strictV):
                      sc.inView.fill(q)
      for k in 0 ..< words:
        total += countSetBits(sc.inView[k])
      var candidates = 0
      for k in 0 ..< words:
        candidates += countSetBits(sc.inRing[k])
      # The nearest `maxCount` of the candidates; of a very large set (a view far larger
      # than a screen) only those in a window of 91 x 91 pieces around the piece that holds
      # the view's centre are ranked.
      var ac = (cmin + cmax) div 2
      var ar = (rmin + rmax) div 2
      let windowed = candidates > MeshSelectCap
      if windowed:
        discard anchorPiece(p, idx, g, w0, h0, view, cx, cy, ac, ar)
      template consider(tc, tr: int, isView: bool) =
        if isView or ring:
          let cen = g.centre0(tc, tr)
          let pos = p.meshAt(cen.x, cen.y)
          let d = hypot(pos.x - cx, pos.y - cy)
          if d.finiteNumber:
            found.offer(maxCount, WantedPiece(key: PieceKey(level: level, col: tc, row: tr),
              ring: not isView, dist: d))

      if windowed:
        for row in max(rmin, ar - MeshWindow) .. min(rmax, ar + MeshWindow):
          for col in max(cmin, ac - MeshWindow) .. min(cmax, ac + MeshWindow):
            let k = (row - rmin) * bw + (col - cmin)
            if (sc.inRing[k shr 6] and (1'u64 shl (k and 63))) != 0:
              consider(col, row, (sc.inView[k shr 6] and (1'u64 shl (k and 63))) != 0)
      if windowed and found.len == 0 and total > 0:
        # nothing in the window (a centre the mesh cannot place): the first pieces found
        var seen = 0
        for wi in 0 ..< words:
          var word = sc.inView[wi]
          while word != 0 and seen < MeshSelectCap:
            let k = wi * 64 + countTrailingZeroBits(word)
            word = word and (word - 1)
            inc seen
            consider(cmin + k mod bw, rmin + k div bw, true)
      if not windowed:
        for wi in 0 ..< words:
          var word = sc.inRing[wi]
          while word != 0:
            let k = wi * 64 + countTrailingZeroBits(word)
            word = word and (word - 1)
            consider(cmin + k mod bw, rmin + k div bw,
              (sc.inView[k shr 6] and (1'u64 shl (k and 63))) != 0)
      found.heapSort(before)

proc wanted*(found: var seq[WantedPiece], scratch: var WantedScratch, p: Placement,
    idx: MeshIndex, levels: openArray[LevelSize], level: int, view: Bounds, maxCount: int,
    ring = false): int =
  ## Fills `found` with the pieces of `level` that the map rectangle `view` (in the
  ## placement's coordinates) overlaps, nearest the view's centre first, at most
  ## `maxCount` of them (the nearest ones when more are needed); with `ring`, the pieces
  ## within one piece's width outside the view follow them, flagged `ring`, as far as the
  ## count allows. Returns how many pieces lie in the view, whether or not `found` holds
  ## them all. `idx` is `buildMeshIndex(p)` for a mesh placement and is ignored for a direct
  ## one (pass `MeshIndex()`).
  ##
  ## A direct placement gives every piece whose parallelogram overlaps the view in an area.
  ## A piece that only touches the view's edge or corner may be included (rounding decides),
  ## never one that lies apart from it; the count in the view is of the pieces listed that
  ## way. Its cost is proportional to `maxCount` and the number of piece rows the view
  ## crosses (at most 2048), not to the pieces in view: each row's columns come from
  ## clipping the view against the row, and the nearest pieces are taken by merging the rows
  ## outwards from the one nearest the centre. The nearest are exactly the nearest, by
  ## `WantedPiece.dist`.
  ##
  ## A mesh placement gives every such piece and possibly a few more where a mesh cell is
  ## bent or larger than a piece (the count includes those). Its cost is proportional to the
  ## number of mesh blocks (at most 16 384), plus the cells of the blocks that cross the
  ## view's edge, plus the words of the bitmap of the pieces' box, plus the candidates
  ## ranked times their log. At most 8192 candidates are ranked: with more (a view of many
  ## thousands of pieces), only those within 45 pieces of the piece that holds the view's
  ## centre are, the piece found by locating the centre in its mesh cell (a centre outside
  ## the picture: the piece under the nearest cell that meets the view). Then `found` is
  ## never empty when the count is above 0, `found[0]` is the piece holding the centre when
  ## it is in the picture, and the nearest 128 are the true nearest as long as they lie
  ## within that window (they do for any mesh that is not stretched past 45 : 1 between
  ## its axes); beyond that window the choice is approximate. With 8192 candidates or
  ## fewer, every candidate is ranked and the nearest are exact.
  ##
  ## Empty for no levels, a `level` out of range, a refused placement, an index that does
  ## not fit the mesh, or a view that is empty (west > east or south > north), has a NaN or
  ## infinite edge or reaches past 1e300.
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
    case p.kind
    of pkDirect:
      wantedDirect(found, scratch, result, p, g, level, view, wide, ring, maxCount)
    of pkMesh:
      wantedMesh(found, scratch, result, p, idx, g, level, float64(levels[0].width),
        float64(levels[0].height), view, wide, ring, maxCount)
    else:
      discard

# ---- vertices

proc clearVertices(pm: var PieceMesh) =
  pm.cols = 0
  pm.rows = 0
  pm.stray = 0.0
  pm.x.setLen(0)
  pm.y.setLen(0)
  pm.u.setLen(0)
  pm.v.setLen(0)
  pm.lineX.setLen(0)
  pm.lineY.setLen(0)

func strideFor(k, tol: float64): int =
  ## The largest power of two `s` with `k * (s + 1)^2 <= tol`, where `k` is the bend of the
  ## mesh: `(d2x + d2y) / 8 + dxy / 4`. Dropping all but every `s`-th line moves the
  ## bilinear surface by at most the second differences times (s + 1)^2 / 8 along each axis,
  ## and drawing it as triangles moves it by at most the mixed difference times (s + 1)^2 / 4
  ## more. 1 when `tol` is not positive.
  result = 1
  if tol.finiteNumber and tol > 0.0:
    if not (k > 0.0):
      result = MaxStride
    elif k.finiteNumber:
      let q = sqrt(tol / k) - 1.0
      while float64(result) * 2.0 <= q and result < MaxStride:
        result *= 2

func countLines(lo, hi, step: float64, nodes, stride: int): int =
  ## The lines `nodeLines` makes between `lo` and `hi`, edges included.
  result = 2
  var i = int(clamp(floor(lo / step), 0.0, float64(nodes))) + 1
  i = ((i + stride - 1) div stride) * stride
  while i < nodes and float64(i) * step < hi:
    if float64(i) * step > lo:
      inc result
    i += stride

func linesFit(g: Geom, alongX: bool, step: float64, nodes, stride: int): bool =
  ## No piece of the level has more than `MaxLines` lines along this axis at this stride.
  let rate = if alongX: g.rx else: g.ry
  let size = if alongX: g.w else: g.h
  let count = if alongX: g.cols else: g.rows
  # a piece covers `span` nodes and holds at most ceil(span / stride) of them
  result = ceil(float64(PieceSide) * rate / step / float64(stride)) <= float64(MaxLines - 2)
  if not result:
    result = true
    for k in 0 ..< count:
      let lo = float64(k * PieceSide) * rate
      let hi = float64(min(k * PieceSide + PieceSide, size)) * rate
      if countLines(lo, hi, step, nodes, stride) > MaxLines:
        result = false
        break

proc nodeLines(lines: var seq[float64], lo, hi, step: float64, nodes, stride: int) =
  ## `lo`, then the mesh nodes (every `stride`-th) strictly between `lo` and `hi`, then
  ## `hi`.
  lines.add lo
  var i = int(clamp(floor(lo / step), 0.0, float64(nodes))) + 1
  i = ((i + stride - 1) div stride) * stride
  while i < nodes and float64(i) * step < hi:
    let pos = float64(i) * step
    if pos > lo:
      lines.add pos
    i += stride
  lines.add hi

proc pieceVertices*(pm: var PieceMesh, p: Placement, idx: MeshIndex,
    levels: openArray[LevelSize], key: PieceKey): bool =
  ## Fills `pm` with the vertices of one piece (see `PieceMesh`). A direct placement gives
  ## its four corners from the affine (`idx` is ignored: pass `MeshIndex()`); a mesh
  ## placement gives a grid with a line at the mesh nodes the piece crosses, each point from
  ## `meshAt`, and `idx` must be `buildMeshIndex(p)`.
  ##
  ## Thinning. Every piece of a level keeps the same nodes: every `s`-th by column and by
  ## row, `s` a power of two chosen from the level, the mesh's bending (`idx`) and the
  ## placement's `pixelSize`, so that the grid drawn as triangles (see `PieceMesh`) stays
  ## within half a pixel of the level drawn of the mesh's own surface. The bound is
  ## `(d2x + d2y) * (s + 1)^2 / 8 + dxy * (s + 1)^2 / 4` in map units, from the mesh's
  ## largest second differences and mixed difference over all of it. A mesh with no
  ## `pixelSize` keeps every node.
  ##
  ## A piece has at most 129 lines a side, so `s` is raised when the bound would need more;
  ## then the bound may not hold and `pm.stray` says how far the surface may lie from the
  ## mesh, in pixels of the level. A piece's vertices then take at most 129 x 129 x 16 bytes
  ## (266 KB). One sharp node anywhere in a mesh sets the bend for all of it; per-region
  ## bends would thin the rest better, and are possible later work.
  ##
  ## Returns false, with `pm` empty, for a key that is not a piece of the picture, a
  ## placement that is not drawn, an index that does not fit, or a position that is not a
  ## finite number. Allocates only when `pm`'s arrays must grow.
  result = false
  pm.clearVertices
  var g: Geom
  if geomOf(levels, key.level, g) and key.col >= 0 and key.col < g.cols and key.row >= 0 and
      key.row < g.rows and (p.kind == pkDirect or (p.kind == pkMesh and idx.fits(p.mesh))):
    let r = g.levelPixelRect(key.col, key.row)
    let a = g.edge0(r.x0, r.y0)
    let b = g.edge0(r.x1, r.y1)
    if p.kind == pkDirect:
      pm.lineX.add a.x
      pm.lineX.add b.x
      pm.lineY.add a.y
      pm.lineY.add b.y
    else:
      let m {.cursor.} = p.mesh # borrow the coordinate buffers from the placement
      let px = localPixelSize(p) * min(g.rx, g.ry) # a pixel of this level, in map units
      let bend = (idx.d2x + idx.d2y) / 8.0 + idx.dxy / 4.0
      var stride = strideFor(bend, 0.5 * px)
      # no more than `MaxLines` lines a side on any piece of the level, counted exactly
      var capStride = 1
      while capStride < MaxStride and not (linesFit(g, true, m.stepX, m.cols - 1, capStride) and
          linesFit(g, false, m.stepY, m.rows - 1, capStride)):
        capStride *= 2
      stride = max(stride, capStride)
      # what the drawn triangles may lie from the mesh at this stride, in pixels of the
      # level: along each axis a chord of `s` steps, and the twist of a cell of `s` steps
      let sq = float64(stride) * float64(stride)
      let strayMap = (idx.d2x + idx.d2y) * (sq - 1.0) / 8.0 + idx.dxy * sq / 4.0
      if px.finiteNumber and px > 0.0 and strayMap > 0.5 * px:
        pm.stray = strayMap / px
      nodeLines(pm.lineX, a.x, b.x, m.stepX, m.cols - 1, stride)
      nodeLines(pm.lineY, a.y, b.y, m.stepY, m.rows - 1, stride)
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

# ---- budget

func dropsFirst(a, b: KeptPiece): bool =
  ## `a` is let go before `b`: the furthest from the level drawn, the oldest, the largest,
  ## then the lowest id.
  if abs(a.levelGap) != abs(b.levelGap): abs(a.levelGap) > abs(b.levelGap)
  elif a.lastUsed != b.lastUsed: a.lastUsed < b.lastUsed
  elif a.bytes != b.bytes: a.bytes > b.bytes
  else: a.id < b.id

func counted(k: KeptPiece): int64 =
  clamp(k.bytes, 0'i64, MaxKeptBytes)

proc chooseDrops*(kept: openArray[KeptPiece], budget: int64, drops: var seq[KeptPiece]) =
  ## Sets `drops` to the pieces to let go of, in the order to let them go, so that what
  ## remains of `kept` is within `budget` bytes (a negative budget is 0). Only pieces
  ## not `wanted` are ever chosen, those furthest in level from the one drawn first, then
  ## the least recently used, so if the wanted pieces alone are over the budget, all
  ## the others go and the rest stays. Takes no more than needed: none when `kept` is within
  ## the budget. A piece counts as 0 to `MaxKeptBytes` (2^40) bytes, so no sum can overflow.
  ## Allocates only when `drops` must grow; sorts in place.
  drops.setLen(0)
  var total = 0'i64
  for k in kept:
    total += k.counted
  let limit = max(budget, 0'i64)
  if total > limit:
    for k in kept:
      if not k.wanted:
        drops.add k
    drops.heapSort(dropsFirst)
    var left = total
    var n = 0
    while n < drops.len and left > limit:
      left -= drops[n].counted
      inc n
    drops.setLen(n)
