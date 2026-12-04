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
## Also: the oracle block (every piece tested by separating axes, order by distance), a
## north-up mesh against the direct placement (same set, same nearest few), the thinning
## bound on curved meshes at every level, no allocation with presized buffers, a full view
## of a 2^20 picture, the index that must fit, clamped byte sizes.
##
## Seen to fail (one at a time): with `LevelSlack` 0 the 1:1 noise case; with the
## `levelFor` limit test `<` instead of `<=` the exact-boundary case; with the last-piece
## rule of a mesh cell or of a direct row made inclusive the one-piece edge cases; with
## the heap's `before` reversed in `offer`, or the streams' order, the nearest-first cases;
## with the ring flag always false the ring case; with `u` divided by the other axis's
## shrink the uneven overviews case; with the thinning stride allowed to double once more
## the half-pixel bound case; with a mesh of no bend given a stride of 1 the corners-only
## case; with sizes unclamped the budget case; with the `lastUsed` comparison reversed the
## order case; with the `wanted` guard dropped the dropping of a wanted piece; with a
## closure inside `pieceQuad` the allocation case; with the window anchored on the middle
## of the pieces' box instead of the piece holding the centre the windowed case; with the
## fingerprint compare removed the stale index case; with the mixed difference left out of
## the bend the twisted and turning meshes; with the cap on lines removed the sharp mesh
## case; with the strict row test non-strict the ring on a row boundary case. The row
## range taken from the view's box made inclusive is almost dead code (the strict row test
## of `rowRange` covers it): kept.
## The allocation case also fails with 20 allocations if `pieceVertices` copies the mesh.

import std/[algorithm, math, random, sequtils]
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

proc gentle(x, y: float64): tuple[x, y: float64] =
  (2000.0 + 0.5 * x + 2.0e-6 * y * y, 9000.0 - 0.5 * y + 2.0e-6 * x * x)

proc bent(x, y: float64): tuple[x, y: float64] =
  (2000.0 + 0.5 * x + 1.0e-4 * y * y, 9000.0 - 0.5 * y + 1.0e-4 * x * x)

proc sharp(x, y: float64): tuple[x, y: float64] =
  (2000.0 + 0.5 * x + 3.0e-3 * y * y, 9000.0 - 0.5 * y + 3.0e-3 * x * x)

proc twist(x, y: float64): tuple[x, y: float64] =
  (x + 2.0e-6 * x * y, -y)

proc turning(x, y: float64): tuple[x, y: float64] =
  let th = 0.2618 * x / 65536.0 # about 15 degrees over the picture
  (x * cos(th) - y * sin(th), -(x * sin(th) + y * cos(th)))

proc eastUp(x, y: float64): tuple[x, y: float64] =
  (0.5 * x, -0.5 * y)

proc turned(x, y: float64): tuple[x, y: float64] =
  (0.5 * (0.866 * x - 0.5 * y), -0.5 * (0.5 * x + 0.866 * y))

proc wavy(x, y: float64): tuple[x, y: float64] =
  (0.5 * x + 4000.0 * sin(y / 1.0e5), -0.5 * y + 3000.0 * cos(x / 1.0e5))

proc wantedAt(found: var seq[WantedPiece], sc: var WantedScratch, p: Placement,
    levels: openArray[LevelSize], level: int, v: Bounds, maxCount: int, ring = false): int =
  wanted(found, sc, p, buildMeshIndex(p), levels, level, v, maxCount, ring)

proc vertsAt(pm: var PieceMesh, p: Placement, levels: openArray[LevelSize],
    key: PieceKey): bool =
  pieceVertices(pm, p, buildMeshIndex(p), levels, key)

proc allocs(): int =
  cast[tuple[allocs, deallocs: int]](getAllocStats()).allocs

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
    var total = wantedAt(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 100)
    doAssert total == 4 and found.len == 4
    var ks = found.keys
    doAssert (0, 1, 0) in ks and (0, 2, 0) in ks and (0, 1, 1) in ks and (0, 2, 1) in ks
    for i in 1 ..< found.len:
      doAssert not found[i].ring and found[i - 1].dist <= found[i].dist, "nearest first"
    # a view exactly one piece: touching neighbours are not wanted
    total = wantedAt(found, scratch, p, lv, 0, view(1512, 5000 - 1024, 2024, 5000 - 512), 100)
    doAssert total == 1 and found.keys == @[(0, 1, 1)], $found.keys
    # a bound smaller than the set keeps the nearest and says how many there are
    total = wantedAt(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 3)
    doAssert total == 4 and found.len == 3
    let near3 = found.keys
    discard wantedAt(found, scratch, p, lv, 0, view(1600, 4300, 2500, 4900), 100)
    doAssert near3 == found.keys[0 .. 2], "the bound keeps the nearest, in order"
    # a coarser level: level 2 is 1024 square, shrinking 4
    total = wantedAt(found, scratch, p, lv, 2, view(1000, 5000 - 4096, 5096, 5000), 100)
    doAssert total == 4 and found.len == 4 and found.keys[0][0] == 2
    # the whole picture at level 3 (512 square) is one piece
    total = wantedAt(found, scratch, p, lv, 3, view(-1e6, -1e6, 1e6, 1e6), 100)
    doAssert total == 1 and found.keys == @[(3, 0, 0)]

  block wanted_clipped_picture:
    let lv = @[LevelSize(width: 1000, height: 700)] # 2 x 2 pieces, the last clipped
    let p = northUp(0, 700, 1)
    let total = wantedAt(found, scratch, p, lv, 0, view(-50, -50, 5000, 5000), 100)
    doAssert total == 4 and found.len == 4
    doAssert wantedAt(found, scratch, p, lv, 0, view(990, 0, 999.5, 5), 100) == 1
    doAssert found.keys == @[(0, 1, 1)]

  block wanted_ring:
    let lv = pyramid(4096, 4096, 1)
    let p = northUp(0, 4096, 1)
    # one piece in the middle: col 3, row 3 -> map x 1536..2048, y 1536..2048 (y = 4096 - row)
    let v = view(1600, 1600, 1900, 1900)
    var total = wantedAt(found, scratch, p, lv, 0, v, 100)
    doAssert total == 1 and found.len == 1
    total = wantedAt(found, scratch, p, lv, 0, v, 100, ring = true)
    doAssert total == 1 and found.len == 9, $found.len
    doAssert not found[0].ring
    for i in 1 .. 8:
      doAssert found[i].ring
    # the bound applies to the view first
    total = wantedAt(found, scratch, p, lv, 0, v, 5, ring = true)
    doAssert total == 1 and found.len == 5 and not found[0].ring and found[1].ring
    # a ring at the picture edge stays inside the picture
    total = wantedAt(found, scratch, p, lv, 0, view(0, 4000, 10, 4090), 100, ring = true)
    doAssert found.len == 4, $found.keys
    # a ring does not pass ring pieces ahead of view pieces even when they are nearer
    discard wantedAt(found, scratch, p, lv, 0, view(0, 0, 4096, 4096), 100, ring = true)
    doAssert found.len == 64

  block wanted_ring_on_a_row_boundary:
    # a view that is exactly one piece, edges on the boundaries between rows and columns,
    # with the ring: one in the view, the eight around it
    let lv = pyramid(4096, 4096, 1)
    let p = northUp(0, 4096, 1)
    let total = wantedAt(found, scratch, p, lv, 0, view(1536, 4096 - 2048, 2048, 4096 - 1536),
      100, ring = true)
    var inView = 0
    for f in found:
      if not f.ring:
        inc inView
    doAssert total == 1 and inView == 1 and found.len == 9, $(total, inView, found.len)

  block wanted_empty_cases:
    let lv = pyramid(4096, 4096, 3)
    let p = northUp(0, 4096, 1)
    let ok = view(100, 100, 900, 900)
    doAssert wantedAt(found, scratch, p, lv, 0, ok, 10) > 0
    template none(call: untyped) =
      doAssert call == 0 and found.len == 0
    none wantedAt(found, scratch, p, lv, 0, ok, 0)
    none wantedAt(found, scratch, p, lv, 0, ok, -3)
    none wantedAt(found, scratch, p, lv, 3, ok, 10)
    none wantedAt(found, scratch, p, lv, -1, ok, 10)
    none wantedAt(found, scratch, p, [], 0, ok, 10)
    none wantedAt(found, scratch, p, [LevelSize(width: 0, height: 10)], 0, ok, 10)
    none wantedAt(found, scratch, p, lv, 0, view(900, 100, 100, 900), 10) # west > east
    none wantedAt(found, scratch, p, lv, 0, view(100, 900, 900, 100), 10)
    none wantedAt(found, scratch, p, lv, 0, view(NaN, 0, 10, 10), 10)
    none wantedAt(found, scratch, p, lv, 0, view(0, 0, NaN, 10), 10)
    none wantedAt(found, scratch, p, lv, 0, view(0, -Inf, 10, 10), 10)
    none wantedAt(found, scratch, p, lv, 0, view(0, 0, 10, Inf), 10)
    none wantedAt(found, scratch, p, lv, 0, view(-1e301, 0, 1e301, 10), 10)
    none wantedAt(found, scratch, p, lv, 0, view(10000, 100, 11000, 900), 10) # outside
    none wantedAt(found, scratch, p, lv, 0, view(100, 5000, 900, 6000), 10)
    none wantedAt(found, scratch, p, lv, 0, view(-900, 100, -100, 900), 10)
    none wantedAt(found, scratch, Placement(kind: pkRefused), lv, 0, ok, 10)
    none wantedAt(found, scratch, Placement(kind: pkCancelled), lv, 0, ok, 10)
    none wantedAt(found, scratch, direct(0, 0, 0, 0, 0, 0), lv, 0, ok, 10)
    none wantedAt(found, scratch, direct(NaN, 0, 0, 0, 1, 0), lv, 0, ok, 10)
    none wantedAt(found, scratch, direct(1e-200, 0, 0, 0, 1e-200, 0), lv, 0, ok, 10)
    none wantedAt(found, scratch, Placement(kind: pkMesh), lv, 0, ok, 10)
    var bad = meshOf(4096, 4096, 3, 3, warp)
    bad.mesh.x.setLen(4)
    none wantedAt(found, scratch, bad, lv, 0, ok, 10)
    # NaN in a node: its cells are never reached, nothing raises
    var holey = meshOf(4096, 4096, 5, 5, warp)
    holey.mesh.x[12] = NaN
    discard wantedAt(found, scratch, holey, lv, 0, view(0, 0, 1e6, 1e6), 1000)
    # a huge but finite view and a picture 1 pixel wide
    doAssert wantedAt(found, scratch, p, lv, 0, view(-1e299, -1e299, 1e299, 1e299), 1000) == 64
    doAssert wantedAt(found, scratch, northUp(0, 1, 1), [LevelSize(width: 1, height: 1)], 0,
      view(0.2, 0.2, 0.4, 0.4), 4) == 1
    # a view with no area still finds the piece it lies in
    doAssert wantedAt(found, scratch, p, lv, 0, view(300, 300, 300, 300), 4) == 1

  block wanted_big_picture_bounded:
    # a picture at the reader's limit: 2048 x 2048 pieces; a view of exactly all of it, bound 128
    let lv = pyramid(1_048_576, 1_048_576, 1)
    let p = northUp(0, 1_048_576, 1)
    let total = wantedAt(found, scratch, p, lv, 0, view(0, 0, 1_048_576, 1_048_576),
      MaxWantedPieces)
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
      let total = wantedAt(found, scratch, p, lv, level, v, limit)
      doAssert found.len == min(total, limit) and found.len <= limit, "count bound"
      var seen: seq[(int, int)] = @[]
      for f in found:
        doAssert (f.key.col, f.key.row) notin seen, "no piece twice"
        seen.add (f.key.col, f.key.row)
        doAssert f.key.col >= 0 and f.key.col * 512 < lv[level].width
        doAssert f.key.row >= 0 and f.key.row * 512 < lv[level].height
      # sample points of the view that lie in the picture
      let big = wantedAt(found, scratch, p, lv, level, v, 1_000_000)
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
      let total = wantedAt(found, scratch, p, lv, level, v, 1_000_000)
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
      let limited = wantedAt(found, scratch, p, lv, level, v, 3)
      doAssert limited == total and found.len == min(3, total)

  block vertices_direct:
    let lv = pyramid(1000, 700, 2)
    let p = northUp(100, 900, 2) # x = 100 + 2 col, y = 900 - 2 row
    var pm = PieceMesh()
    doAssert vertsAt(pm, p, lv, PieceKey(level: 0, col: 0, row: 0))
    doAssert pm.cols == 2 and pm.rows == 2 and pm.x.len == 4
    doAssert pm.x == @[100.0, 1124.0, 100.0, 1124.0], $pm.x
    doAssert pm.y == @[900.0, 900.0, -124.0, -124.0], $pm.y
    doAssert pm.u == @[0.0'f32, 1.0] and pm.v == @[0.0'f32, 1.0]
    # the clipped piece at column 1 (pixels 512 .. 999) and row 1 (512 .. 699)
    doAssert vertsAt(pm, p, lv, PieceKey(level: 0, col: 1, row: 1))
    doAssert pm.x == @[1124.0, 2100.0, 1124.0, 2100.0], $pm.x
    doAssert pm.y == @[-124.0, -124.0, -500.0, -500.0], $pm.y
    doAssert pm.u == @[0.0'f32, 1.0]
    # level 1 is 500 x 350, one piece, covering the whole picture
    doAssert vertsAt(pm, p, lv, PieceKey(level: 1, col: 0, row: 0))
    doAssert pm.x == @[100.0, 2100.0, 100.0, 2100.0] and pm.y[2] == -500.0
    # a rotated placement
    doAssert vertsAt(pm, direct(0, -1, 5, 1, 0, 7), lv, PieceKey(level: 0, col: 0, row: 0))
    doAssert pm.x[1] == 5.0 - 0.0 and pm.y[1] == 7.0 + 512.0

  block vertices_refusals:
    let lv = pyramid(1000, 700, 2)
    let p = northUp(0, 0, 1)
    var pm = PieceMesh()
    doAssert vertsAt(pm, p, lv, PieceKey(level: 0, col: 0, row: 0))
    for k in [PieceKey(level: 0, col: 2, row: 0), PieceKey(level: 0, col: 0, row: 2),
        PieceKey(level: 0, col: -1, row: 0), PieceKey(level: 2, col: 0, row: 0),
        PieceKey(level: -1, col: 0, row: 0)]:
      doAssert not vertsAt(pm, p, lv, k)
      doAssert pm.cols == 0 and pm.x.len == 0 and pm.u.len == 0 and pm.lineX.len == 0
    doAssert not vertsAt(pm, Placement(kind: pkRefused), lv, PieceKey())
    doAssert not vertsAt(pm, p, [], PieceKey())
    doAssert not vertsAt(pm, direct(Inf, 0, 0, 0, 1, 0), lv, PieceKey())
    var holey = meshOf(1000, 700, 4, 4, warp)
    holey.mesh.x[5] = NaN
    doAssert not vertsAt(pm, holey, lv, PieceKey())
    doAssert pm.x.len == 0

  block vertices_mesh:
    let w = 4096
    let h = 3000
    let lv = pyramid(w, h, 4)
    let p = meshOf(w, h, 257, 188, warp) # a node every 16 pixels
    var pm = PieceMesh()
    doAssert vertsAt(pm, p, lv, PieceKey(level: 0, col: 2, row: 1))
    doAssert pm.u[0] == 0.0'f32 and pm.u[pm.cols - 1] == 1.0'f32
    doAssert pm.v[pm.rows - 1] == 1.0'f32
    for i in 1 ..< pm.cols:
      doAssert pm.u[i] > pm.u[i - 1] and pm.lineX[i] > pm.lineX[i - 1]
    # each point is the mesh's value there
    for j in 0 ..< pm.rows:
      for i in 0 ..< pm.cols:
        let m = p.meshAt(pm.lineX[i], pm.lineY[j])
        doAssert bits(pm.x[j * pm.cols + i]) == bits(m.x)
        doAssert bits(pm.y[j * pm.cols + i]) == bits(m.y)
    # a strongly bent mesh keeps every node (33 columns across 512 pixels at step 16)
    let bent = meshOf(4096, 3072, 257, 193, proc (x, y: float64): tuple[x, y: float64] =
      (x + 0.003 * y * y, -y + 0.003 * x * x))
    doAssert vertsAt(pm, bent, lv, PieceKey(level: 0, col: 2, row: 1))
    doAssert pm.cols == 33 and pm.rows == 33, $(pm.cols, pm.rows)
    # a mesh made of the affine's own values gives the direct vertices
    let q = northUp(1000, 9000, 0.5)
    let exact = meshOf(w, h, 17, 13, proc (x, y: float64): tuple[x, y: float64] =
      (1000.0 + 0.5 * x, 9000.0 - 0.5 * y))
    var a = PieceMesh()
    var b = PieceMesh()
    doAssert vertsAt(a, exact, lv, PieceKey(level: 1, col: 1, row: 0))
    doAssert vertsAt(b, q, lv, PieceKey(level: 1, col: 1, row: 0))
    doAssert a.cols == 2 and a.rows == 2, "a mesh with no bend keeps only the piece's corners"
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
            doAssert vertsAt(a, p, lv, PieceKey(level: level, col: col, row: row))
            if col + 1 < g:
              doAssert vertsAt(b, p, lv, PieceKey(level: level, col: col + 1, row: row))
              doAssert a.rows == b.rows
              for j in 0 ..< a.rows:
                let ia = j * a.cols + a.cols - 1
                let ib = j * b.cols
                doAssert bits(a.x[ia]) == bits(b.x[ib]) and bits(a.y[ia]) == bits(b.y[ib]),
                  "right edge of a piece = left edge of the next"
            if row + 1 < gr:
              doAssert vertsAt(b, p, lv, PieceKey(level: level, col: col, row: row + 1))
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

  block thinning_stays_within_half_a_pixel:
    # curved, twisted and turning meshes at every level: a point of the grid drawn as
    # triangles (each cell split from its top-left to its bottom-right point) is within half
    # a pixel of the level drawn of the mesh's own value, or within what `stray` says
    var strayed = 0
    var thinned = 0
    for kind in 0 .. 4:
      let size = if kind >= 3: 65536 else: 4097
      let nodes = if kind >= 3: 129 else: 95
      let p = case kind
        of 0: meshOf(size, 3000, nodes, 70, gentle)
        of 1: meshOf(size, 3000, nodes, 70, bent)
        of 2: meshOf(size, 3000, nodes, 70, sharp)
        of 3: meshOf(size, size, nodes, nodes, twist)
        else: meshOf(size, size, nodes, nodes, turning)
      let h = if kind >= 3: size else: 3000
      let lv = pyramid(size, h, if kind >= 3: 8 else: 6)
      let idx = buildMeshIndex(p)
      var pm = PieceMesh()
      var rng = initRand(11 + kind)
      for level in 0 ..< lv.len:
        let rx = float64(size) / float64(lv[level].width)
        let ry = float64(h) / float64(lv[level].height)
        let levelPx = p.pixelSize * min(rx, ry)
        for k in 0 ..< 10:
          let col = rng.rand(0 ..< (lv[level].width + 511) div 512)
          let row = rng.rand(0 ..< (lv[level].height + 511) div 512)
          doAssert pieceVertices(pm, p, idx, lv, PieceKey(level: level, col: col, row: row))
          doAssert pm.cols <= 129 and pm.rows <= 129
          if pm.stray > 0:
            inc strayed
          if pm.cols < 30 and level == 0 or pm.cols < 100 and level > 0:
            inc thinned
          for t in 0 ..< 200:
            let i = rng.rand(0 .. pm.cols - 2)
            let j = rng.rand(0 .. pm.rows - 2)
            let tx = rng.rand(0.0 .. 1.0)
            let ty = rng.rand(0.0 .. 1.0)
            let px = pm.lineX[i] + (pm.lineX[i + 1] - pm.lineX[i]) * tx
            let py = pm.lineY[j] + (pm.lineY[j + 1] - pm.lineY[j]) * ty
            func at(pm: PieceMesh, i, j: int): tuple[x, y: float64] =
              (pm.x[j * pm.cols + i], pm.y[j * pm.cols + i])

            let a = pm.at(i, j)
            let b = pm.at(i + 1, j)
            let c = pm.at(i, j + 1)
            let d = pm.at(i + 1, j + 1)
            var gx, gy: float64
            if tx >= ty:
              gx = a.x + (b.x - a.x) * tx + (d.x - b.x) * ty
              gy = a.y + (b.y - a.y) * tx + (d.y - b.y) * ty
            else:
              gx = a.x + (c.x - a.x) * ty + (d.x - c.x) * tx
              gy = a.y + (c.y - a.y) * ty + (d.y - c.y) * tx
            let m = p.meshAt(px, py)
            let err = hypot(gx - m.x, gy - m.y) / levelPx
            if kind == 0 or kind == 3:
              doAssert pm.stray == 0, $(kind, level, pm.stray)
            let allowed = if pm.stray == 0: 0.5 else: pm.stray
            doAssert err <= allowed * (1.0 + 1e-9), $(kind, level, err, pm.stray)
    doAssert thinned > 20, "gentle meshes are thinned: " & $thinned

  block sharp_mesh_is_capped_and_says_so:
    # one displaced node in a 1025 x 1025 mesh: the bound would ask for every node, a piece
    # of a coarse level stops at 129 lines and reports how far it may stray
    let size = 4096
    var m = Mesh(cols: 1025, rows: 1025, stepX: 4.0, stepY: 4.0)
    for r in 0 ..< 1025:
      for c in 0 ..< 1025:
        m.x.add float64(c * 4)
        m.y.add -float64(r * 4)
    m.x[500 * 1025 + 500] += 60.0
    let p = Placement(kind: pkMesh, mesh: m, pixelSize: 1)
    let idx = buildMeshIndex(p)
    let lv = pyramid(size, size, 4)
    var pm = PieceMesh()
    doAssert pieceVertices(pm, p, idx, lv, PieceKey(level: 3, col: 0, row: 0))
    doAssert pm.cols <= 129 and pm.rows <= 129 and pm.cols > 50, $pm.cols
    doAssert pm.stray > 0.5, $pm.stray
    # level 0: a mesh step of 4 pixels is 128 nodes across a piece, which is 129 lines with
    # the edges: the cap allows that, and even every node cannot make the twist of the
    # displaced node (60 pixels) go away, so `stray` reports at least what is drawn wrong
    doAssert pieceVertices(pm, p, idx, lv, PieceKey(level: 0, col: 3, row: 3))
    doAssert pm.cols == 129 and pm.rows == 129, $(pm.cols, pm.rows)
    doAssert pm.stray > 0.5
    var worst = 0.0
    var rng = initRand(5)
    for t in 0 ..< 4000:
      # the cells around the displaced node (pixel 2000 is point 116 of the piece)
      let i = rng.rand(110 .. 122)
      let j = rng.rand(110 .. 122)
      let tx = rng.rand(0.0 .. 1.0)
      let ty = rng.rand(0.0 .. 1.0)
      let px = pm.lineX[i] + (pm.lineX[i + 1] - pm.lineX[i]) * tx
      let py = pm.lineY[j] + (pm.lineY[j + 1] - pm.lineY[j]) * ty
      func at(pm: PieceMesh, i, j: int): tuple[x, y: float64] =
        (pm.x[j * pm.cols + i], pm.y[j * pm.cols + i])

      let a = pm.at(i, j)
      let b = pm.at(i + 1, j)
      let c = pm.at(i, j + 1)
      let d = pm.at(i + 1, j + 1)
      let (gx, gy) = if tx >= ty: (a.x + (b.x - a.x) * tx + (d.x - b.x) * ty,
        a.y + (b.y - a.y) * tx + (d.y - b.y) * ty)
        else: (a.x + (c.x - a.x) * ty + (d.x - c.x) * tx, a.y + (c.y - a.y) * ty + (d.y - c.y) * tx)
      let m = p.meshAt(px, py)
      worst = max(worst, hypot(gx - m.x, gy - m.y))
    doAssert worst <= pm.stray * (1.0 + 1e-9), $(worst, pm.stray)

  block small_bend_at_every_node_says_so:
    # one node 3 pixels off on a 4-pixel mesh: even every node draws the triangles 0.75 pixel
    # wrong at the node's cell, and `stray` says 0.75 (the gentle and twisted meshes say 0)
    var m = Mesh(cols: 1025, rows: 1025, stepX: 4.0, stepY: 4.0)
    for r in 0 ..< 1025:
      for c in 0 ..< 1025:
        m.x.add float64(c * 4)
        m.y.add -float64(r * 4)
    m.x[500 * 1025 + 500] += 3.0
    let p = Placement(kind: pkMesh, mesh: m, pixelSize: 1)
    var pm = PieceMesh()
    let lv = pyramid(4096, 4096, 2)
    doAssert pieceVertices(pm, p, buildMeshIndex(p), lv, PieceKey(level: 0, col: 3, row: 3))
    doAssert abs(pm.stray - 0.75) < 1e-9, $pm.stray
    doAssert pm.cols == 129

  block thin_lines_keep_the_overview_ratio:
    # a picture whose overviews shrink differently by axis: u divides by the shrink of x,
    # v by the shrink of y
    let lv = @[LevelSize(width: 4000, height: 2000), LevelSize(width: 1000, height: 1000)]
    let p = meshOf(4000, 2000, 41, 21, proc (x, y: float64): tuple[x, y: float64] =
      (x + 0.001 * y * y, -y + 0.001 * x * x))
    var pm = PieceMesh()
    doAssert vertsAt(pm, p, lv, PieceKey(level: 1, col: 1, row: 1))
    doAssert pm.cols > 2 and pm.rows > 2
    for i in 0 ..< pm.cols:
      let expect = (pm.lineX[i] * 1000.0 / 4000.0 - 512.0) / 488.0
      doAssert abs(float64(pm.u[i]) - expect) < 1e-6, $(i, pm.u[i], expect)
    for j in 0 ..< pm.rows:
      let expect = (pm.lineY[j] * 1000.0 / 2000.0 - 512.0) / 488.0
      doAssert abs(float64(pm.v[j]) - expect) < 1e-6

  block mesh_edges_and_rotation:
    # a mesh view inside piece (0, 0) near its right edge: one piece, not two
    var m = Mesh(cols: 129, rows: 129, stepX: 16, stepY: 16)
    for r in 0 ..< 129:
      for c in 0 ..< 129:
        m.x.add float64(c * 16)
        m.y.add -float64(r * 16)
    let mp = Placement(kind: pkMesh, mesh: m, pixelSize: 1)
    let total = wantedAt(found, scratch, mp, [LevelSize(width: 2048, height: 2048)], 0,
      view(500, -300, 505, -200), 100)
    doAssert total == 1 and found.keys == @[(0, 0, 0)], $found.keys
    # a picture turned 45 degrees: a view inside piece (3, 3) with the ring: one in view
    let s = sqrt(0.5)
    let rp = direct(s, s, 0, s, -s, 0)
    let c = rp.affine.apply(1792, 1792)
    let n = wantedAt(found, scratch, rp, [LevelSize(width: 4096, height: 4096)], 0,
      view(c.x - 20, c.y - 20, c.x + 20, c.y + 20), 100, ring = true)
    var inView = 0
    for f in found:
      if not f.ring:
        inc inView
    doAssert n == 1 and inView == 1 and found.len > 1, $(n, inView, found.len)

  block wanted_equals_oracle:
    # the sets and the order against a brute-force test of every piece: the parallelogram
    # against the view by separating axes, the distance from the full square's centre
    var rng = initRand(4242)
    for iter in 0 ..< 200:
      let w = rng.rand(1 .. 5000)
      let h = rng.rand(1 .. 5000)
      let lv = pyramid(w, h, 3)
      let level = rng.rand(0 .. 2)
      let rot = if iter mod 3 == 0: 0.0 else: rng.rand(-3.0 .. 3.0)
      let sc = rng.rand(0.2 .. 5.0)
      let p = direct(cos(rot) * sc, sin(rot) * sc, rng.rand(-900.0 .. 900.0), sin(rot) * sc,
        -cos(rot) * sc, rng.rand(-900.0 .. 900.0))
      let mid = p.affine.apply(rng.rand(0.0 .. float64(w)), rng.rand(0.0 .. float64(h)))
      let hw = rng.rand(1.0 .. 2500.0)
      let hh = rng.rand(1.0 .. 2500.0)
      let v = view(mid.x - hw, mid.y - hh, mid.x + hw, mid.y + hh)
      let g = (rx: float64(w) / float64(lv[level].width),
        ry: float64(h) / float64(lv[level].height))
      var expect: seq[tuple[d: float64, col, row: int]] = @[]
      for row in 0 ..< (lv[level].height + 511) div 512:
        for col in 0 ..< (lv[level].width + 511) div 512:
          let x0 = float64(col * 512) * g.rx
          let x1 = float64(min(col * 512 + 512, lv[level].width)) * g.rx
          let y0 = float64(row * 512) * g.ry
          let y1 = float64(min(row * 512 + 512, lv[level].height)) * g.ry
          let q = [p.affine.apply(x0, y0), p.affine.apply(x1, y0), p.affine.apply(x0, y1),
            p.affine.apply(x1, y1)]
          # separating axes: the view's two, the parallelogram's two
          var sep = false
          var lox = Inf
          var hix = -Inf
          var loy = Inf
          var hiy = -Inf
          for pt in q:
            lox = min(lox, pt.x)
            hix = max(hix, pt.x)
            loy = min(loy, pt.y)
            hiy = max(hiy, pt.y)
          sep = hix <= v.west or lox >= v.east or hiy <= v.south or loy >= v.north
          for k in 1 .. 2:
            let nx = -(q[k].y - q[0].y)
            let ny = q[k].x - q[0].x
            var qlo = Inf
            var qhi = -Inf
            for pt in q:
              qlo = min(qlo, pt.x * nx + pt.y * ny)
              qhi = max(qhi, pt.x * nx + pt.y * ny)
            var rlo = Inf
            var rhi = -Inf
            for pt in [(v.west, v.south), (v.east, v.south), (v.west, v.north),
                (v.east, v.north)]:
              rlo = min(rlo, pt[0] * nx + pt[1] * ny)
              rhi = max(rhi, pt[0] * nx + pt[1] * ny)
            sep = sep or qhi <= rlo or qlo >= rhi
          if not sep:
            let cen = p.affine.apply(float64(col * 512 + 256) * g.rx,
              float64(row * 512 + 256) * g.ry)
            expect.add (hypot(cen.x - (v.west + v.east) / 2, cen.y - (v.south + v.north) / 2),
              col, row)
      expect.sort(proc (a, b: tuple[d: float64, col, row: int]): int = cmp(a.d, b.d))
      let limit = rng.rand(1 .. 40)
      let total = wantedAt(found, scratch, p, lv, level, v, limit)
      doAssert total == expect.len, $(iter, total, expect.len)
      doAssert found.len == min(limit, expect.len)
      for i in 0 ..< found.len:
        doAssert abs(found[i].dist - expect[i].d) <= 1e-9 * (1.0 + expect[i].d),
          "nearest first: " & $(iter, i, found[i].dist, expect[i].d)
      # with no bound the same set
      discard wantedAt(found, scratch, p, lv, level, v, 1_000_000)
      var got: seq[(int, int)] = @[]
      for f in found:
        got.add (f.key.col, f.key.row)
      var want: seq[(int, int)] = @[]
      for e in expect:
        want.add (e.col, e.row)
      got.sort()
      want.sort()
      doAssert got == want, $iter

  block mesh_equals_direct_when_aligned:
    # a north-up mesh made of the affine's values with cells of 64 pixels, so a cell is
    # inside a piece: the mesh's pieces in view are exactly the direct placement's
    var rng = initRand(99)
    for iter in 0 ..< 100:
      let w = 4096 * rng.rand(1 .. 3) # every piece full: no clipped square to differ on
      let h = 4096 * rng.rand(1 .. 3)
      let lv = pyramid(w, h, 4)
      let level = rng.rand(0 .. 3)
      let mp = meshOf(w, h, w div 64 + 1, h div 64 + 1,
        proc (x, y: float64): tuple[x, y: float64] =
        (1000.0 + x, 9000.0 - y))
      let dp = northUp(1000, 9000, 1)
      let cx = rng.rand(0.0 .. float64(w))
      let cy = rng.rand(0.0 .. float64(h))
      let hw = rng.rand(1.0 .. 3000.0)
      let hh = rng.rand(1.0 .. 3000.0)
      let v = view(1000 + cx - hw, 9000 - cy - hh, 1000 + cx + hw, 9000 - cy + hh)
      let tm = wantedAt(found, scratch, mp, lv, level, v, 1_000_000)
      var a = found.keys
      let td = wantedAt(found, scratch, dp, lv, level, v, 1_000_000)
      var b = found.keys
      a.sort()
      b.sort()
      doAssert a == b and tm == td, $(iter, tm, td)
      # and the nearest few, in the same order
      let k = rng.rand(1 .. 12)
      discard wantedAt(found, scratch, mp, lv, level, v, k)
      let nearMesh = found.mapIt(it.dist)
      discard wantedAt(found, scratch, dp, lv, level, v, k)
      let nearDirect = found.mapIt(it.dist)
      doAssert nearMesh.len == nearDirect.len
      for i in 0 ..< nearMesh.len:
        doAssert abs(nearMesh[i] - nearDirect[i]) < 1e-6, $(iter, i, nearMesh, nearDirect)

  block no_allocation_with_presized_buffers:
    let lv = pyramid(8192, 8192, 4)
    let dp = northUp(0, 8192, 1)
    let rp = direct(0.7, 0.7, 0, 0.7, -0.7, 0)
    let mp = meshOf(8192, 8192, 65, 65, warp)
    let idx = buildMeshIndex(mp)
    let v = view(1000, 6000, 5000, 9000)
    var f = newSeqOfCap[WantedPiece](256)
    var sc = WantedScratch()
    var pm = PieceMesh()
    var kept: seq[KeptPiece] = @[]
    for i in 0 ..< 60:
      kept.add KeptPiece(id: i, bytes: 100, lastUsed: i.int64, levelGap: i mod 3)
    var drops = newSeqOfCap[KeptPiece](100)
    for pl in [dp, rp, mp]:
      let pidx = if pl.kind == pkMesh: idx else: MeshIndex()
      for rep in 0 ..< 3: # the first calls size the scratch
        discard wanted(f, sc, pl, pidx, lv, 0, v, 100, ring = true)
        discard pieceVertices(pm, pl, pidx, lv, PieceKey(level: 0, col: 2, row: 2))
        chooseDrops(kept, 1000, drops)
      let before = allocs()
      for rep in 0 ..< 10:
        discard wanted(f, sc, pl, pidx, lv, 0, v, 100, ring = true)
        discard pieceVertices(pm, pl, pidx, lv, PieceKey(level: 0, col: 2, row: 2))
        chooseDrops(kept, 1000, drops)
      doAssert allocs() == before, "allocations: " & $(allocs() - before)

  block budget_clamps_sizes:
    var drops: seq[KeptPiece] = @[]
    let huge = high(int64)
    chooseDrops([KeptPiece(id: 1, bytes: huge, lastUsed: 0), KeptPiece(id: 2, bytes: huge,
      lastUsed: 1), KeptPiece(id: 3, bytes: 5, lastUsed: 2)], 5, drops)
    doAssert drops.len == 2 and drops[0].id == 1 and drops[1].id == 2, $drops
    chooseDrops([KeptPiece(id: 1, bytes: huge, lastUsed: 0), KeptPiece(id: 2, bytes: 7,
      lastUsed: 1)], (1'i64 shl 40) + 7, drops)
    doAssert drops.len == 0, "a piece counts as at most 2^40"
    chooseDrops([KeptPiece(id: 1, bytes: huge, lastUsed: 0), KeptPiece(id: 2, bytes: 7,
      lastUsed: 1)], 1'i64 shl 40, drops)
    doAssert drops.len == 1 and drops[0].id == 1

  block big_views_are_cheap:
    # the bound on work, not on time: a full view of a picture at the reader's limit,
    # straight and turned, and a big mesh
    let lv = pyramid(1_048_576, 1_048_576, 1)
    let rp = direct(0.7, 0.7, 0, 0.7, -0.7, 0)
    let n = wantedAt(found, scratch, rp, lv, 0, view(-1e7, -1e7, 1e7, 1e7), MaxWantedPieces)
    doAssert n == 2048 * 2048 and found.len == MaxWantedPieces
    for i in 1 ..< found.len:
      doAssert found[i - 1].dist <= found[i].dist
    # a mesh over it: millions of pieces in view, a bounded and ordered answer near the
    # middle; the count is still exact
    let big = meshOf(1_048_576, 1_048_576, 129, 129, proc (x, y: float64): tuple[x, y: float64] =
      (x, 1_048_576.0 - y))
    let nm = wantedAt(found, scratch, big, lv, 0, view(524288 - 1e7, 524288 - 1e7, 524288 + 1e7,
        524288 + 1e7),
      MaxWantedPieces)
    doAssert nm == 2048 * 2048 and found.len == MaxWantedPieces
    for i in 1 ..< found.len:
      doAssert found[i - 1].dist <= found[i].dist
    # the window sits on the piece that holds the centre, the exact middle of the picture
    doAssert found[0].key.col in [1023, 1024] and found[0].key.row in [1023, 1024],
      $found[0].key

  block windowed_mesh_contract:
    # views of thousands of pieces on 33, 129 and 1025 node meshes over a 2^20 picture:
    # never empty, the first is the piece holding the view's centre, the nearest 128 are the
    # true nearest (north-up, against every piece of the view)
    let side = 1 shl 20
    let lv = pyramid(side, side, 1)
    var rng = initRand(31)
    var windowedRuns = 0
    for nodes in [33, 129, 1025]:
      for kind in 0 .. 2:
        let p = meshOf(side, side, nodes, nodes, case kind
          of 0: eastUp
          of 1: turned
          else: wavy)
        let idx = buildMeshIndex(p)
        for iter in 0 ..< 12:
          # a pixel well inside a piece, so that the holder is not in doubt
          let col = rng.rand(0 .. 2047)
          let row = rng.rand(0 .. 2047)
          let px = (float64(col) + rng.rand(0.2 .. 0.8)) * 512.0
          let py = (float64(row) + rng.rand(0.2 .. 0.8)) * 512.0
          let c = p.meshAt(px, py)
          let half = rng.rand(50.0 .. 150.0) * 256.0
          let v = view(c.x - half, c.y - half * 0.56, c.x + half, c.y + half * 0.56)
          let total = wanted(found, scratch, p, idx, lv, 0, v, 128)
          doAssert total > 0 and found.len > 0, $(nodes, kind, iter, total)
          doAssert found[0].key.col == col and found[0].key.row == row,
            $(nodes, kind, iter, found[0].key, col, row, total)
          if total > 8192:
            inc windowedRuns
          if kind == 0:
            var d: seq[float64] = @[]
            let cx = (v.west + v.east) / 2
            let cy = (v.south + v.north) / 2
            for r in max(0, int(floor(-v.north / 256))) .. min(2047, int(ceil(-v.south / 256)) - 1):
              for cc in max(0, int(floor(v.west / 256))) .. min(2047, int(ceil(v.east / 256)) - 1):
                d.add hypot(float64(cc) * 256 + 128 - cx, -(float64(r) * 256 + 128) - cy)
            d.sort()
            doAssert found.len == min(128, d.len)
            for i in 0 ..< found.len:
              doAssert abs(found[i].dist - d[i]) <= 1e-9 * (1.0 + d[i]),
                $(nodes, iter, i, found[i].dist, d[i])
    doAssert windowedRuns > 20, $windowedRuns
    # a centre outside the picture: still something, from the nearest cell
    let p = meshOf(side, side, 129, 129, eastUp)
    let idx = buildMeshIndex(p)
    let total = wanted(found, scratch, p, idx, lv, 0, view(-1.0e5, -1.0e5, 3.0e5, 3.0e5), 128)
    doAssert total > 8192 and found.len == 128
    # the centre lies above the picture at pixel column 200000 (piece 390): the nearest is
    # in the top row there
    doAssert found[0].key.row == 0 and abs(found[0].key.col - 390) <= 1, $found[0].key

  block index_is_not_stale:
    # the same picture placed again in another system has the same size
    func place(x0, y0: float64): Placement =
      var m = Mesh(cols: 65, rows: 65, stepX: 64, stepY: 64)
      for r in 0 ..< 65:
        for c in 0 ..< 65:
          m.x.add x0 + float64(c * 64)
          m.y.add y0 - float64(r * 64)
      Placement(kind: pkMesh, mesh: m, pixelSize: 1)

    let lv = @[LevelSize(width: 4096, height: 4096)]
    let old = place(0, 4096)
    let now = place(500000, 7000000)
    let shifted = place(320, 4096) # overlaps the old one's map area, five nodes over
    let v = view(500000, 7000000 - 4096, 504096, 7000000)
    doAssert wanted(found, scratch, now, buildMeshIndex(now), lv, 0, v, 100) == 64
    doAssert wanted(found, scratch, now, buildMeshIndex(old), lv, 0, v, 100) == 0
    doAssert wanted(found, scratch, shifted, buildMeshIndex(old), lv, 0, view(0, 0, 4096, 4096),
      100) == 0
    doAssert wanted(found, scratch, old, buildMeshIndex(old), lv, 0, view(0, 0, 4096, 4096),
      100) == 64
    var pm = PieceMesh()
    doAssert not pieceVertices(pm, now, buildMeshIndex(old), lv, PieceKey())

  block index_must_fit_the_mesh:
    let lv = pyramid(2048, 2048, 1)
    let a = meshOf(2048, 2048, 17, 17, warp)
    let b = meshOf(2048, 2048, 9, 9, warp)
    let v = view(0, 0, 1e5, 1e5)
    doAssert wanted(found, scratch, a, buildMeshIndex(a), lv, 0, v, 10) > 0
    doAssert wanted(found, scratch, a, buildMeshIndex(b), lv, 0, v, 10) == 0
    doAssert found.len == 0
    doAssert wanted(found, scratch, a, MeshIndex(), lv, 0, v, 10) == 0
    var pm = PieceMesh()
    doAssert not pieceVertices(pm, a, buildMeshIndex(b), lv, PieceKey())
    doAssert not pieceVertices(pm, a, MeshIndex(), lv, PieceKey())


  echo "tunderlaytiles: ok"

when isMainModule:
  main()
