## The piece maths of drawn pictures (`core/underlaytiles`) on invented numbers, no files:
##
## - level choice at the scale boundaries (a level up to 6 % coarser than a screen pixel
##   is taken, so rounding noise at 1:1 changes nothing), the coarsest level far out, level 0
##   zoomed in, levels of no size skipped, scales that are not numbers;
## - the wanted set: the pieces a view overlaps (an edge touch is not an overlap), centre
##   out, the count bound with the true total, the ring after the view, every empty case
##   (backwards, NaN, infinite, outside, no size, refused placement, bad level);
## - a property test on random views, pictures and affines (north-up and rotated) and on
##   mesh placements: every sampled point of the view that lies in the picture is in
##   exactly one wanted piece of the chosen level, no piece is listed twice, the bound holds;
## - the vertices of a piece: corners of a direct placement, a clipped edge piece, mesh
##   lines, and the points of two neighbouring pieces' shared edge identical bit for bit on
##   every level; refusals;
## - the budget choice: the order of dropping, a wanted piece never dropped, only as many
##   as needed, saturating sums, negative sizes.
##
## Seen to fail (one at a time): with `LevelSlack` 0 the 1:1 noise case; with the
## `levelFor` limit test `<` instead of `<=` the exact-boundary case; with the strict
## overlap made non-strict and `lastIndex` made inclusive together (each alone is covered by
## the other) the edge-touch case; with the heap's `before` reversed the
## "nearest first" and bound cases; with the ring flag always false the ring case; with the
## clamp of the last piece index removed the clipped picture case; with the vertex stride
## ignored (every mesh node a line) the line count case; with the `lastUsed` comparison
## reversed the order case; with the `wanted` guard dropped, the dropping of a wanted piece.

import std/[math, random]
import viewSEG/core/[underlayplace, underlaytiles]

func pyramid(w, h, n: int): seq[LevelSize] =
  result = @[]
  var a = w
  var b = h
  for k in 0 ..< n:
    result.add LevelSize(width: max(a, 1), height: max(b, 1))
    a = (a + 1) div 2
    b = (b + 1) div 2

func direct(a, b, c, d, e, f: float64): Placement =
  Placement(kind: pkDirect, affine: Affine(a: a, b: b, c: c, d: d, e: e, f: f))

func northUp(x0, y0, step: float64): Placement =
  direct(step, 0, x0, 0, -step, y0)

func view(w, s, e, n: float64): Bounds =
  Bounds(west: w, south: s, east: e, north: n)

func keys(found: seq[WantedPiece]): seq[(int, int, int)] =
  result = @[]
  for w in found:
    result.add (w.key.level, w.key.col, w.key.row)

proc bits(x: float64): uint64 =
  cast[uint64](x)

proc meshOf(w, h: int, nx, ny: int, f: proc (x, y: float64): tuple[x, y: float64]): Placement =
  ## A mesh over a `w` x `h` picture of `nx` x `ny` nodes (the last on the far edge) whose
  ## node (c, r) is `f` of its picture position.
  var m = Mesh(cols: nx, rows: ny, stepX: float64(w) / float64(nx - 1),
    stepY: float64(h) / float64(ny - 1))
  for r in 0 ..< ny:
    for c in 0 ..< nx:
      let p = f(float64(c) * m.stepX, float64(r) * m.stepY)
      m.x.add p.x
      m.y.add p.y
  Placement(kind: pkMesh, mesh: m, pixelSize: 1.0)

proc warp(x, y: float64): tuple[x, y: float64] =
  (1000.0 + x + 40.0 * sin(y / 700.0), 9000.0 - y + 30.0 * cos(x / 500.0))

var found: seq[WantedPiece] = @[]
var scratch = WantedScratch()

proc main*() =
  block level_boundaries:
    let lv = pyramid(4096, 2048, 3) # shrinking 1, 2, 4
    doAssert levelFor(lv, 1.0, 0.5) == 0, "zoomed in: level 0"
    doAssert levelFor(lv, 1.0, 1.0) == 0
    doAssert levelFor(lv, 1.0, 1.0 * (1 - 1e-12)) == 0
    doAssert levelFor(lv, 1.0, 1.0 * (1 + 1e-12)) == 0, "rounding noise at 1:1 changes nothing"
    doAssert levelFor(lv, 1.0, 1.88) == 0, "level 1 is 6 % too coarse here"
    doAssert levelFor(lv, 1.0, 1.89) == 1
    doAssert levelFor(lv, 1.0, 2.0) == 1
    doAssert levelFor(lv, 1.0, 2.0 * (1 - 1e-12)) == 1
    doAssert levelFor(lv, 1.0, 2.0 * (1 + 1e-12)) == 1
    doAssert levelFor(lv, 1.0, 3.76) == 1
    doAssert levelFor(lv, 1.0, 3.77) == 2
    doAssert levelFor(lv, 1.0, 1e12) == 2, "far out: the coarsest"
    doAssert levelFor(lv, 4.0, 4.0) == 0, "the local pixel size scales every level"
    doAssert levelFor(lv, 4.0, 8.0) == 1
    # exact limit: pixel == limit is allowed
    doAssert levelFor(lv, 1.0, 2.0 / 1.0625) == 1

  block level_edge_cases:
    doAssert levelFor([], 1.0, 1.0) == 0
    let lv = pyramid(4096, 4096, 3)
    for bad in [NaN, Inf, -Inf, 0.0, -1.0]:
      doAssert levelFor(lv, bad, 1.0) == 0
      doAssert levelFor(lv, 1.0, bad) == 0
    doAssert levelFor([LevelSize(width: 0, height: 5)], 1.0, 1.0) == 0
    # a level of no size is never chosen: level 1 is empty, level 2 is a quarter
    let holes = @[LevelSize(width: 4096, height: 4096), LevelSize(width: 0, height: 0),
      LevelSize(width: 1024, height: 1024)]
    doAssert levelFor(holes, 1.0, 2.0) == 0
    doAssert levelFor(holes, 1.0, 4.0) == 2
    # sides that shrink unevenly use the geometric mean
    let odd = @[LevelSize(width: 4000, height: 3000), LevelSize(width: 2000, height: 750)]
    doAssert levelFor(odd, 1.0, 2.0) == 0 # sqrt(2 * 4) = 2.83
    doAssert levelFor(odd, 1.0, 2.9) == 1

  block placement_pixel_size:
    doAssert localPixelSize(northUp(0, 0, 2.5)) == 2.5
    doAssert localPixelSize(direct(3, 4, 0, 0, 0, 1)) == 4.0
    doAssert localPixelSize(Placement(kind: pkRefused)).isNaN
    doAssert localPixelSize(direct(Inf, 0, 0, 0, 1, 0)).isNaN
    doAssert localPixelSize(Placement(kind: pkMesh, pixelSize: 7.0)) == 7.0

  block wanted_direct:
    let lv = pyramid(4096, 4096, 4)
    let p = northUp(1000, 5000, 1) # map x = 1000 + col, y = 5000 - row
    var total = wanted(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 100)
    doAssert total == 4 and found.len == 4
    var ks = found.keys
    doAssert (0, 1, 0) in ks and (0, 2, 0) in ks and (0, 1, 1) in ks and (0, 2, 1) in ks
    for i in 1 ..< found.len:
      doAssert not found[i].ring and found[i - 1].dist <= found[i].dist, "nearest first"
    # a view exactly one piece: touching neighbours are not wanted
    total = wanted(found, scratch, p, lv, 0, view(1512, 5000 - 1024, 2024, 5000 - 512), 100)
    doAssert total == 1 and found.keys == @[(0, 1, 1)], $found.keys
    # a bound smaller than the set keeps the nearest and says how many there are
    total = wanted(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 3)
    doAssert total == 4 and found.len == 3
    let near3 = found.keys
    discard wanted(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 100)
    doAssert near3 == found.keys[0 .. 2], "the bound keeps the nearest, in order"
    # a coarser level: level 2 is 1024 square, shrinking 4
    total = wanted(found, scratch, p, lv, 2, view(1000, 5000 - 4096, 5096, 5000), 100)
    doAssert total == 4 and found.len == 4 and found.keys[0][0] == 2
    # the whole picture at level 3 (512 square) is one piece
    total = wanted(found, scratch, p, lv, 3, view(-1e6, -1e6, 1e6, 1e6), 100)
    doAssert total == 1 and found.keys == @[(3, 0, 0)]

  block wanted_clipped_picture:
    let lv = @[LevelSize(width: 1000, height: 700)] # 2 x 2 pieces, the last clipped
    let p = northUp(0, 700, 1)
    let total = wanted(found, scratch, p, lv, 0, view(-50, -50, 5000, 5000), 100)
    doAssert total == 4 and found.len == 4
    doAssert wanted(found, scratch, p, lv, 0, view(990, 0, 999.5, 5), 100) == 1
    doAssert found.keys == @[(0, 1, 1)]

  block wanted_ring:
    let lv = pyramid(4096, 4096, 1)
    let p = northUp(0, 4096, 1)
    # one piece in the middle: col 3, row 3 -> map x 1536..2048, y 1536..2048 (y = 4096 - row)
    let v = view(1600, 1600, 1900, 1900)
    var total = wanted(found, scratch, p, lv, 0, v, 100)
    doAssert total == 1 and found.len == 1
    total = wanted(found, scratch, p, lv, 0, v, 100, ring = true)
    doAssert total == 1 and found.len == 9, $found.len
    doAssert not found[0].ring
    for i in 1 .. 8:
      doAssert found[i].ring
    # the bound applies to the view first
    total = wanted(found, scratch, p, lv, 0, v, 5, ring = true)
    doAssert total == 1 and found.len == 5 and not found[0].ring and found[1].ring
    # a ring at the picture edge stays inside the picture
    total = wanted(found, scratch, p, lv, 0, view(0, 4000, 10, 4090), 100, ring = true)
    doAssert found.len == 4, $found.keys
    # a ring does not pass ring pieces ahead of view pieces even when they are nearer
    discard wanted(found, scratch, p, lv, 0, view(0, 0, 4096, 4096), 100, ring = true)
    doAssert found.len == 64

  block wanted_empty_cases:
    let lv = pyramid(4096, 4096, 3)
    let p = northUp(0, 4096, 1)
    let ok = view(100, 100, 900, 900)
    doAssert wanted(found, scratch, p, lv, 0, ok, 10) > 0
    template none(call: untyped) =
      doAssert call == 0 and found.len == 0
    none wanted(found, scratch, p, lv, 0, ok, 0)
    none wanted(found, scratch, p, lv, 0, ok, -3)
    none wanted(found, scratch, p, lv, 3, ok, 10)
    none wanted(found, scratch, p, lv, -1, ok, 10)
    none wanted(found, scratch, p, [], 0, ok, 10)
    none wanted(found, scratch, p, [LevelSize(width: 0, height: 10)], 0, ok, 10)
    none wanted(found, scratch, p, lv, 0, view(900, 100, 100, 900), 10) # west > east
    none wanted(found, scratch, p, lv, 0, view(100, 900, 900, 100), 10)
    none wanted(found, scratch, p, lv, 0, view(NaN, 0, 10, 10), 10)
    none wanted(found, scratch, p, lv, 0, view(0, 0, NaN, 10), 10)
    none wanted(found, scratch, p, lv, 0, view(0, -Inf, 10, 10), 10)
    none wanted(found, scratch, p, lv, 0, view(0, 0, 10, Inf), 10)
    none wanted(found, scratch, p, lv, 0, view(-1e301, 0, 1e301, 10), 10)
    none wanted(found, scratch, p, lv, 0, view(10000, 100, 11000, 900), 10) # outside
    none wanted(found, scratch, p, lv, 0, view(100, 5000, 900, 6000), 10)
    none wanted(found, scratch, p, lv, 0, view(-900, 100, -100, 900), 10)
    none wanted(found, scratch, Placement(kind: pkRefused), lv, 0, ok, 10)
    none wanted(found, scratch, Placement(kind: pkCancelled), lv, 0, ok, 10)
    none wanted(found, scratch, direct(0, 0, 0, 0, 0, 0), lv, 0, ok, 10)
    none wanted(found, scratch, direct(NaN, 0, 0, 0, 1, 0), lv, 0, ok, 10)
    none wanted(found, scratch, direct(1e-200, 0, 0, 0, 1e-200, 0), lv, 0, ok, 10)
    none wanted(found, scratch, Placement(kind: pkMesh), lv, 0, ok, 10)
    var bad = meshOf(4096, 4096, 3, 3, warp)
    bad.mesh.x.setLen(4)
    none wanted(found, scratch, bad, lv, 0, ok, 10)
    # NaN in a node: its cells are never reached, nothing raises
    var holey = meshOf(4096, 4096, 5, 5, warp)
    holey.mesh.x[12] = NaN
    discard wanted(found, scratch, holey, lv, 0, view(0, 0, 1e6, 1e6), 1000)
    # a huge but finite view and a picture 1 pixel wide
    doAssert wanted(found, scratch, p, lv, 0, view(-1e299, -1e299, 1e299, 1e299), 1000) == 64
    doAssert wanted(found, scratch, northUp(0, 1, 1), [LevelSize(width: 1, height: 1)], 0,
      view(0.2, 0.2, 0.4, 0.4), 4) == 1
    # a view with no area still finds the piece it lies in
    doAssert wanted(found, scratch, p, lv, 0, view(300, 300, 300, 300), 4) == 1

  block wanted_big_picture_bounded:
    # a picture at the reader's limit: 2048 x 2048 pieces; a view of exactly all of it, bound 128
    let lv = pyramid(1_048_576, 1_048_576, 1)
    let p = northUp(0, 1_048_576, 1)
    let total = wanted(found, scratch, p, lv, 0, view(0, 0, 1_048_576, 1_048_576), MaxWantedPieces)
    doAssert total == 2048 * 2048 and found.len == MaxWantedPieces
    for i in 1 ..< found.len:
      doAssert found[i - 1].dist <= found[i].dist
    # the nearest to the centre is one of the four around it
    doAssert found[0].key.col in [1023, 1024] and found[0].key.row in [1023, 1024]

  block wanted_property_direct:
    var rng = initRand(20260129)
    for iter in 0 ..< 300:
      let w = rng.rand(1 .. 6000)
      let h = rng.rand(1 .. 6000)
      let lv = pyramid(w, h, rng.rand(1 .. 5))
      let level = rng.rand(0 .. lv.high)
      let rot = if iter mod 2 == 0: 0.0 else: rng.rand(-1.0 .. 1.0)
      let s = rng.rand(0.1 .. 20.0)
      let ca = cos(rot) * s
      let sa = sin(rot) * s
      let p = direct(ca, sa, rng.rand(-5000.0 .. 5000.0), sa, -ca, rng.rand(-5000.0 .. 5000.0))
      # a view around somewhere in the picture, of random size
      let c = p.affine.apply(rng.rand(0.0 .. float64(w)), rng.rand(0.0 .. float64(h)))
      let hw = rng.rand(0.5 .. 3000.0)
      let hh = rng.rand(0.5 .. 3000.0)
      let v = view(c.x - hw, c.y - hh, c.x + hw, c.y + hh)
      let limit = rng.rand(1 .. 300)
      let total = wanted(found, scratch, p, lv, level, v, limit)
      doAssert found.len == min(total, limit) and found.len <= limit, "count bound"
      var seen: seq[(int, int)] = @[]
      for f in found:
        doAssert (f.key.col, f.key.row) notin seen, "no piece twice"
        seen.add (f.key.col, f.key.row)
        doAssert f.key.col >= 0 and f.key.col * 512 < lv[level].width
        doAssert f.key.row >= 0 and f.key.row * 512 < lv[level].height
      # sample points of the view that lie in the picture
      let big = wanted(found, scratch, p, lv, level, v, 1_000_000)
      doAssert big == found.len
      for k in 0 ..< 200:
        let m = (x: rng.rand(v.west .. v.east), y: rng.rand(v.south .. v.north))
        # to picture pixels by the inverse of the affine
        let det = p.affine.determinant
        let dx = m.x - p.affine.c
        let dy = m.y - p.affine.f
        let px = (p.affine.e * dx - p.affine.b * dy) / det
        let py = (p.affine.a * dy - p.affine.d * dx) / det
        if px >= 0 and py >= 0 and px < float64(w) and py < float64(h):
          let col = int(px * float64(lv[level].width) / float64(w)) div 512
          let row = int(py * float64(lv[level].height) / float64(h)) div 512
          var hits = 0
          for f in found:
            if f.key.col == col and f.key.row == row:
              inc hits
          doAssert hits == 1, "every point of the view in the picture is in exactly one piece"

  block wanted_property_mesh:
    var rng = initRand(77)
    for iter in 0 ..< 60:
      let w = rng.rand(300 .. 9000)
      let h = rng.rand(300 .. 9000)
      let lv = pyramid(w, h, rng.rand(1 .. 4))
      let level = rng.rand(0 .. lv.high)
      let nx = rng.rand(2 .. 40)
      let ny = rng.rand(2 .. 40)
      let p = meshOf(w, h, nx, ny, warp)
      let cx = rng.rand(0.0 .. float64(w))
      let cy = rng.rand(0.0 .. float64(h))
      let c = p.meshAt(cx, cy)
      let hw = rng.rand(10.0 .. 4000.0)
      let hh = rng.rand(10.0 .. 4000.0)
      let v = view(c.x - hw, c.y - hh, c.x + hw, c.y + hh)
      let total = wanted(found, scratch, p, lv, level, v, 1_000_000)
      doAssert total == found.len
      var seen: seq[(int, int)] = @[]
      for f in found:
        doAssert (f.key.col, f.key.row) notin seen
        seen.add (f.key.col, f.key.row)
      for k in 0 ..< 300:
        let px = rng.rand(0.0 .. float64(w) * 0.99999)
        let py = rng.rand(0.0 .. float64(h) * 0.99999)
        let m = p.meshAt(px, py)
        if m.x > v.west and m.x < v.east and m.y > v.south and m.y < v.north:
          let col = int(px * float64(lv[level].width) / float64(w)) div 512
          let row = int(py * float64(lv[level].height) / float64(h)) div 512
          doAssert (col, row) in seen, "a mesh point in the view is in a wanted piece"
      let limited = wanted(found, scratch, p, lv, level, v, 3)
      doAssert limited == total and found.len == min(3, total)

  block vertices_direct:
    let lv = pyramid(1000, 700, 2)
    let p = northUp(100, 900, 2) # x = 100 + 2 col, y = 900 - 2 row
    var pm = PieceMesh()
    doAssert pieceVertices(pm, p, lv, PieceKey(level: 0, col: 0, row: 0))
    doAssert pm.cols == 2 and pm.rows == 2 and pm.x.len == 4
    doAssert pm.x == @[100.0, 1124.0, 100.0, 1124.0], $pm.x
    doAssert pm.y == @[900.0, 900.0, -124.0, -124.0], $pm.y
    doAssert pm.u == @[0.0'f32, 1.0] and pm.v == @[0.0'f32, 1.0]
    # the clipped piece at column 1 (pixels 512 .. 999) and row 1 (512 .. 699)
    doAssert pieceVertices(pm, p, lv, PieceKey(level: 0, col: 1, row: 1))
    doAssert pm.x == @[1124.0, 2100.0, 1124.0, 2100.0], $pm.x
    doAssert pm.y == @[-124.0, -124.0, -500.0, -500.0], $pm.y
    doAssert pm.u == @[0.0'f32, 1.0]
    # level 1 is 500 x 350, one piece, covering the whole picture
    doAssert pieceVertices(pm, p, lv, PieceKey(level: 1, col: 0, row: 0))
    doAssert pm.x == @[100.0, 2100.0, 100.0, 2100.0] and pm.y[2] == -500.0
    # a rotated placement
    doAssert pieceVertices(pm, direct(0, -1, 5, 1, 0, 7), lv, PieceKey(level: 0, col: 0, row: 0))
    doAssert pm.x[1] == 5.0 - 0.0 and pm.y[1] == 7.0 + 512.0

  block vertices_refusals:
    let lv = pyramid(1000, 700, 2)
    let p = northUp(0, 0, 1)
    var pm = PieceMesh()
    doAssert pieceVertices(pm, p, lv, PieceKey(level: 0, col: 0, row: 0))
    for k in [PieceKey(level: 0, col: 2, row: 0), PieceKey(level: 0, col: 0, row: 2),
        PieceKey(level: 0, col: -1, row: 0), PieceKey(level: 2, col: 0, row: 0),
        PieceKey(level: -1, col: 0, row: 0)]:
      doAssert not pieceVertices(pm, p, lv, k)
      doAssert pm.cols == 0 and pm.x.len == 0 and pm.u.len == 0 and pm.lineX.len == 0
    doAssert not pieceVertices(pm, Placement(kind: pkRefused), lv, PieceKey())
    doAssert not pieceVertices(pm, p, [], PieceKey())
    doAssert not pieceVertices(pm, direct(Inf, 0, 0, 0, 1, 0), lv, PieceKey())
    var holey = meshOf(1000, 700, 4, 4, warp)
    holey.mesh.x[5] = NaN
    doAssert not pieceVertices(pm, holey, lv, PieceKey())
    doAssert pm.x.len == 0

  block vertices_mesh:
    let w = 4096
    let h = 3000
    let lv = pyramid(w, h, 4)
    let p = meshOf(w, h, 257, 188, warp) # a node every 16 pixels
    var pm = PieceMesh()
    doAssert pieceVertices(pm, p, lv, PieceKey(level: 0, col: 2, row: 1))
    doAssert pm.cols == 33, $pm.cols # 31 nodes between 2 edges
    doAssert pm.rows in 33 .. 34, $pm.rows # a step of 16.04 rows
    doAssert pm.u[0] == 0.0'f32 and pm.u[32] == 1.0'f32 and pm.v[pm.rows - 1] == 1.0'f32
    for i in 1 ..< pm.cols:
      doAssert pm.u[i] > pm.u[i - 1] and pm.lineX[i] > pm.lineX[i - 1]
    # each point is the mesh's value there
    for j in 0 ..< pm.rows:
      for i in 0 ..< pm.cols:
        let m = p.meshAt(pm.lineX[i], pm.lineY[j])
        doAssert bits(pm.x[j * pm.cols + i]) == bits(m.x) and bits(pm.y[j * pm.cols + i]) == bits(m.y)
    # a coarse level has about as many lines (thinned), never more than 34 a side
    for level in 0 .. 3:
      let g = (lv[level].width + 511) div 512
      let gr = (lv[level].height + 511) div 512
      for row in 0 ..< gr:
        for col in 0 ..< g:
          doAssert pieceVertices(pm, p, lv, PieceKey(level: level, col: col, row: row))
          doAssert pm.cols <= 34 and pm.rows <= 34 and pm.cols >= 2 and pm.rows >= 2,
            $(level, col, row, pm.cols, pm.rows)
          doAssert pm.x.len == pm.cols * pm.rows and pm.u.len == pm.cols
    # a mesh made of the affine's own values gives the direct vertices
    let q = northUp(1000, 9000, 0.5)
    let exact = meshOf(w, h, 17, 13, proc (x, y: float64): tuple[x, y: float64] =
      (1000.0 + 0.5 * x, 9000.0 - 0.5 * y))
    var a = PieceMesh()
    var b = PieceMesh()
    doAssert pieceVertices(a, exact, lv, PieceKey(level: 1, col: 1, row: 0))
    doAssert pieceVertices(b, q, lv, PieceKey(level: 1, col: 1, row: 0))
    doAssert a.x[0] == b.x[0] and a.y[0] == b.y[0]
    doAssert abs(a.x[a.cols - 1] - b.x[1]) < 1e-9 and abs(a.y[^1] - b.y[3]) < 1e-9

  block shared_edges_identical:
    let w = 3000
    let h = 2300
    let lv = pyramid(w, h, 4)
    for p in [meshOf(w, h, 101, 77, warp), northUp(10, 20, 0.37),
        direct(0.3, 0.1, 5, -0.1, -0.3, 90)]:
      for level in 0 .. 3:
        let g = (lv[level].width + 511) div 512
        let gr = (lv[level].height + 511) div 512
        var a = PieceMesh()
        var b = PieceMesh()
        for row in 0 ..< gr:
          for col in 0 ..< g:
            doAssert pieceVertices(a, p, lv, PieceKey(level: level, col: col, row: row))
            if col + 1 < g:
              doAssert pieceVertices(b, p, lv, PieceKey(level: level, col: col + 1, row: row))
              doAssert a.rows == b.rows
              for j in 0 ..< a.rows:
                let ia = j * a.cols + a.cols - 1
                let ib = j * b.cols
                doAssert bits(a.x[ia]) == bits(b.x[ib]) and bits(a.y[ia]) == bits(b.y[ib]),
                  "right edge of a piece = left edge of the next"
            if row + 1 < gr:
              doAssert pieceVertices(b, p, lv, PieceKey(level: level, col: col, row: row + 1))
              doAssert a.cols == b.cols
              for i in 0 ..< a.cols:
                let ia = (a.rows - 1) * a.cols + i
                doAssert bits(a.x[ia]) == bits(b.x[i]) and bits(a.y[ia]) == bits(b.y[i]),
                  "bottom edge of a piece = top edge of the one below"

  block budget:
    func kp(id, gap: int, bytes, used: int64, wanted = false): KeptPiece =
      KeptPiece(id: id, levelGap: gap, bytes: bytes, lastUsed: used, wanted: wanted)

    var drops: seq[KeptPiece] = @[]
    chooseDrops([kp(1, 0, 10, 5), kp(2, 1, 10, 6)], 20, drops)
    doAssert drops.len == 0, "within the budget: nothing"
    chooseDrops([], 0, drops)
    doAssert drops.len == 0
    # farthest level first, then the oldest; only as many as needed
    let k = [kp(1, 0, 10, 1), kp(2, 2, 10, 9), kp(3, 1, 10, 2), kp(4, 2, 10, 3),
      kp(5, 0, 10, 0, true)]
    chooseDrops(k, 35, drops)
    doAssert drops.len == 2, $drops
    doAssert drops[0].id == 4 and drops[1].id == 2, "level gap 2 first, older (3) before newer (9)"
    chooseDrops(k, 20, drops)
    doAssert drops.len == 3 and drops[2].id == 3
    chooseDrops(k, 10, drops)
    doAssert drops.len == 4 and drops[2].id == 3 and drops[3].id == 1
    # the wanted piece stays though the budget cannot be met
    chooseDrops(k, 0, drops)
    doAssert drops.len == 4
    for d in drops:
      doAssert not d.wanted
    chooseDrops(k, -5, drops)
    doAssert drops.len == 4
    # negative gaps count by size; ties go by older, then larger, then id
    chooseDrops([kp(1, -3, 10, 5), kp(2, 2, 10, 5), kp(3, 2, 10, 5), kp(4, 2, 99, 5)], 0, drops)
    doAssert drops[0].id == 1 and drops[1].id == 4 and drops[2].id == 2 and drops[3].id == 3,
      $drops
    # sizes: negative is nothing, sums saturate
    chooseDrops([kp(1, 0, -50, 0), kp(2, 0, 10, 0)], 10, drops)
    doAssert drops.len == 0
    let huge = high(int64)
    chooseDrops([kp(1, 0, huge, 0), kp(2, 0, huge, 1), kp(3, 0, 5, 2)], 5, drops)
    doAssert drops.len >= 1 and drops[0].id == 1
    # no wanted piece is ever dropped, over random inputs, and what remains fits
    var rng = initRand(5)
    for iter in 0 ..< 200:
      var kept: seq[KeptPiece] = @[]
      for i in 0 ..< rng.rand(0 .. 30):
        kept.add kp(i, rng.rand(-3 .. 3), rng.rand(1 .. 1000).int64, rng.rand(0 .. 50).int64,
          rng.rand(0 .. 3) == 0)
      let budget = rng.rand(0 .. 8000).int64
      chooseDrops(kept, budget, drops)
      var left = 0'i64
      var wantedBytes = 0'i64
      for p in kept:
        left += p.bytes
        if p.wanted:
          wantedBytes += p.bytes
      for d in drops:
        doAssert not d.wanted
        left -= d.bytes
      doAssert left <= budget or left == wantedBytes, "fits, or only wanted pieces remain"
      if drops.len > 0:
        doAssert left + drops[^1].bytes > budget, "takes no more than needed"

  echo "tunderlaytiles: ok"

when isMainModule:
  main()
