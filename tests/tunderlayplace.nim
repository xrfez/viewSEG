## Where a picture lies in the map's system, with invented numbers, on a worker thread:
##
## - the same system gives `pkDirect` (by code, and by the library for a custom system
##   that is equivalent), with the corners exact;
## - UTM 14N into UTM 15N, a geographic picture into UTM and into Mercator give a mesh whose
##   reported error is true: every cell centre checked independently is within it, and 500
##   random pixels transformed exactly are within the bound of half a pixel;
## - a strongly curved case halves the step, and a case limited to 9 nodes stops at the cap
##   with the error reported and `withinBound` false;
## - each refusal sentence: antimeridian, pole, 31 degrees of longitude into a projected map,
##   a point that cannot be transformed, no size, no usable affine, no system;
## - a 1 x 1 picture and a 100000 x 2 one;
## - `-d:noCoords` (run: `nim c -r -d:noCoords -d:nimProjStaticNoAutoBuild
##   tests/tunderlayplace.nim`) gives the refusals of a build with no library and still
##   draws a direct picture.
##
## Seen to fail: with the reported error cut to a tenth, "true error" failed; with the
## halving loop run for the first step only, "halving" (the Mercator case) failed; with the
## antimeridian check removed, "antimeridian" failed.

import std/[math, random, strutils]
import viewSEG/core/[coords, underlayplace]

func def(code: string): CrsDef =
  CrsDef(code: code)

proc onWorker(body: proc () {.nimcall.}) =
  var th: Thread[proc () {.nimcall.}]
  createThread(th, proc (b: proc () {.nimcall.}) {.thread.} =
    {.cast(gcsafe).}:
      b(), body)
  joinThread(th)

func affineAt(x0, y0, dx, dy: float64): Affine =
  ## North-up: `x0`, `y0` the top-left corner, `dx` and `dy` the step in x and down.
  Affine(a: dx, e: -dy, c: x0, f: y0)

when HaveCoords:
  proc exact(src, dst: string, pts: seq[tuple[x, y: float64]]): seq[tuple[x, y: float64]] =
    var xs, ys: seq[float64] = @[]
    for p in pts:
      xs.add p.x
      ys.add p.y
    var p = newPlacer(def(src), def(dst))
    p.place(xs, ys, proc (i: int): string = "p")
    for i in 0 ..< xs.len:
      result.add (xs[i], ys[i])

  proc verify(pl: Placement, t: Affine, w, h: int, src, dst: string) =
    ## The reported error is true: cell centres checked independently stay within it,
    ## and random pixels are within the bound.
    doAssert pl.kind == pkMesh
    let m = pl.mesh
    var centres: seq[tuple[x, y: float64]] = @[]
    for r in 0 ..< m.rows - 1:
      for c in 0 ..< m.cols - 1:
        centres.add t.apply((float64(c) + 0.5) * m.stepX, (float64(r) + 0.5) * m.stepY)
    let ex = exact(src, dst, centres)
    var worst = 0.0
    var k = 0
    for r in 0 ..< m.rows - 1:
      for c in 0 ..< m.cols - 1:
        let v = m.meshAt((float64(c) + 0.5) * m.stepX, (float64(r) + 0.5) * m.stepY)
        worst = max(worst, hypot(v.x - ex[k].x, v.y - ex[k].y))
        inc k
    doAssert worst <= pl.errorMap + 1e-6, "true error: centres " & $worst & " > " & $pl.errorMap
    var rng = initRand(7)
    var pts: seq[tuple[x, y: float64]] = @[]
    var cols: seq[tuple[x, y: float64]] = @[]
    for _ in 0 ..< 500:
      let col = rng.rand(float64(w))
      let row = rng.rand(float64(h))
      cols.add (col, row)
      pts.add t.apply(col, row)
    let ex2 = exact(src, dst, pts)
    for i in 0 ..< 500:
      let v = m.meshAt(cols[i].x, cols[i].y)
      let d = hypot(v.x - ex2[i].x, v.y - ex2[i].y)
      doAssert d <= 0.5 * pl.pixelSize, "true error: random pixel off by " & $d & " m"

proc direct() =
  let t = affineAt(500_000, 3_000_000, 10, 10)
  let a = placePicture("a.tif", 400, 300, t, def("EPSG:32614"), def("epsg:32614"))
  doAssert a.kind == pkDirect and a.affine == t, "direct by code"
  doAssert a.bounds.west == 500_000 and a.bounds.east == 504_000
  doAssert a.bounds.north == 3_000_000 and a.bounds.south == 2_997_000
  when HaveCoords:
    let wkt = crsWkt(def("EPSG:32614"))
    let b = placePicture("a.tif", 400, 300, t, CrsDef(wkt: wkt, custom: true),
      def("EPSG:32614"))
    doAssert b.kind == pkDirect and b.report.sameSystem, "direct by the library: " & b.problem

proc noSystem() =
  let t = affineAt(500_000, 3_000_000, 10, 10)
  let a = placePicture("a.tif", 40, 30, t, def(""), def("EPSG:32614"))
  doAssert a.kind == pkDirect and a.affine == t and a.report.assumed, "picture has none"
  let b = placePicture("a.tif", 40, 30, t, def("EPSG:32614"), def(""))
  doAssert b.kind == pkDirect and b.report.noTarget and not b.report.assumed, "map has none"
  let c = placePicture("a.tif", 40, 30, t, def(""), def(""))
  doAssert c.kind == pkDirect and c.report.noTarget, "neither"


when HaveCoords:
  proc meshes() =
    # UTM 14N picture lying east of its zone, into the neighbouring zone 15N
    let t = affineAt(790_000, 3_300_000, 5, 5)
    let u = placePicture("z.tif", 4000, 3000, t, def("EPSG:32614"), def("EPSG:32615"))
    doAssert u.kind == pkMesh and u.withinBound, u.problem
    doAssert u.step == 256 and u.mesh.cols == 17 and u.mesh.rows == 13, $u.mesh.cols
    doAssert u.errorPixels <= 0.5 and u.checkPoints > 0 and u.report.failed == 0
    verify(u, t, 4000, 3000, "EPSG:32614", "EPSG:32615")
    # a geographic picture into UTM
    let g = affineAt(-100.0, 30.5, 0.001, 0.001)
    let gp = placePicture("g.tif", 2000, 1500, g, def("EPSG:4326"), def("EPSG:32614"))
    doAssert gp.kind == pkMesh and gp.withinBound, gp.problem
    verify(gp, g, 2000, 1500, "EPSG:4326", "EPSG:32614")
    doAssert gp.pixelSize > 80 and gp.pixelSize < 120, $gp.pixelSize

  proc halving() =
    # 20 x 20 degrees into Mercator: 256-pixel cells miss, so the step is halved
    let t = affineAt(-110.0, 50.0, 0.005, 0.005)
    let p = placePicture("big.tif", 4000, 4000, t, def("EPSG:4326"), def("EPSG:3857"))
    doAssert p.kind == pkMesh and p.withinBound, p.problem
    doAssert p.step < 256, "halving: step " & $p.step
    verify(p, t, 4000, 4000, "EPSG:4326", "EPSG:3857")
    # the same, limited to 9 nodes a side: it stops there with its error
    let cap = placePicture("big.tif", 4000, 4000, t, def("EPSG:4326"), def("EPSG:3857"),
      PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 9, boundPixels: 0.5))
    doAssert cap.kind == pkMesh and not cap.withinBound, "cap"
    doAssert cap.mesh.cols == 9 and cap.mesh.rows == 9
    doAssert cap.errorPixels > 0.5 and cap.errorMap > 0.0
    doAssert cap.errorMap > cap.errorPixels * cap.pixelSize * 0.1 and
      cap.errorMap < cap.errorPixels * cap.pixelSize * 10
    doAssert cap.errorPixels > p.errorPixels

  proc refusals() =
    let g = affineAt(-100.0, 30.0, 0.001, 0.001)
    let utm = def("EPSG:32614")
    let ll = def("EPSG:4326")
    let a = placePicture("w.tif", 2000, 2000, affineAt(179.0, 30.0, 0.001, 0.001), ll, utm)
    doAssert a.kind == pkRefused and a.problem ==
      "w.tif covers the antimeridian, which viewSEG cannot draw on a flat map.", "antimeridian"
    let b = placePicture("w.tif", 2000, 2000, affineAt(-100.0, 86.0, 0.001, 0.001), ll, utm)
    doAssert b.kind == pkRefused and b.problem ==
      "w.tif covers the pole, which viewSEG cannot draw on a flat map.", b.problem
    let c = placePicture("w.tif", 3100, 100, affineAt(-100.0, 30.0, 0.01, 0.01), ll, utm)
    doAssert c.kind == pkRefused and c.problem.startsWith("w.tif spans 31.0° of longitude, " &
      "too much of the earth to draw in "), c.problem
    # 31 degrees into a geographic map is allowed
    let d = placePicture("w.tif", 3100, 100, affineAt(-100.0, 30.0, 0.01, 0.01), ll,
      def("EPSG:4269"))
    doAssert d.kind == pkMesh, d.problem
    # a point on the far side of an orthographic map cannot be transformed
    let ortho = CrsDef(wkt: "+proj=ortho +lat_0=0 +lon_0=0 +datum=WGS84 +type=crs", custom: true)
    let e = placePicture("w.tif", 100, 100, affineAt(100.0, 30.0, 0.1, 0.1), ll, ortho)
    doAssert e.kind == pkRefused and e.problem.startsWith("Parts of w.tif cannot be " &
      "transformed from "), e.problem
    let f = placePicture("w.tif", 0, 10, g, ll, utm)
    doAssert f.kind == pkRefused and f.problem == "w.tif has no size: it is not drawn."
    let h = placePicture("w.tif", 10, 10, Affine(), ll, utm)
    doAssert h.kind == pkRefused and h.problem ==
      "w.tif has no usable position: it is not drawn.", h.problem
    # polar stereographic: its axes are north, north
    let polar = placePicture("w.tif", 100, 100, affineAt(0, 0, 10, 10), def("EPSG:3031"), utm)
    doAssert polar.kind == pkRefused and polar.problem == "w.tif is in a system whose axes " &
      "are not east and north, which viewSEG cannot draw.", polar.problem
    # a picture across the cut of the projection folds
    let fold = placePicture("w.tif", 1000, 1000, affineAt(80.5, 0.5, 0.001, 0.001), ll, utm)
    doAssert fold.kind == pkRefused and fold.problem.startsWith("w.tif cannot be drawn on " &
      "a flat map in WGS 84 / UTM zone 14N: its shape folds or tears there."), "fold"
    let z44 = placePicture("w.tif", 1000, 1000, affineAt(300_000, 0, 200, 200),
      def("EPSG:32644"), utm)
    doAssert z44.kind == pkRefused and "folds or tears" in z44.problem, "fold zone 44"

  proc limits() =
    let t = affineAt(790_000, 3_300_000, 5, 5)
    let u = def("EPSG:32614")
    let v = def("EPSG:32615")
    for lim in [PlaceLimits(startStep: 256, finestStep: 0, maxNodes: 1025, boundPixels: 0.5),
        PlaceLimits(startStep: 8, finestStep: 16, maxNodes: 1025, boundPixels: 0.5),
        PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 1, boundPixels: 0.5),
        PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 4098, boundPixels: 0.5),
        PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 1025, boundPixels: 0.0),
        PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 1025, boundPixels: NaN)]:
      let p = placePicture("a.tif", 400, 300, t, u, v, lim)
      doAssert p.kind == pkRefused and p.problem.startsWith("The mesh limits cannot be used"),
        "limits " & $lim

  proc meshAtNeverRaises() =
    let t = affineAt(790_000, 3_300_000, 5, 5)
    let p = placePicture("a.tif", 400, 300, t, def("EPSG:32614"), def("EPSG:32615"))
    doAssert p.kind == pkMesh
    doAssert not p.meshAt(10, 10).x.isNaN
    for v in [(NaN, 1.0), (1.0, Inf), (-Inf, 0.0)]:
      doAssert p.meshAt(v[0], v[1]).x.isNaN and p.meshAt(v[0], v[1]).y.isNaN, "not finite"
    doAssert Mesh().meshAt(1, 1).x.isNaN, "empty mesh"
    var bad = p.mesh
    bad.cols = 1
    doAssert bad.meshAt(1, 1).y.isNaN, "one column"
    bad = p.mesh
    bad.x.setLen 3
    doAssert bad.meshAt(1, 1).x.isNaN, "short array"
    doAssert Placement(kind: pkRefused).meshAt(1, 1).x.isNaN, "not a mesh"
    doAssert Placement(kind: pkDirect).meshAt(1, 1).y.isNaN, "direct"

  proc ballparkLabels() =
    # NAD27 far from its area of use goes through a ballpark operation at every point
    let t = affineAt(10.0, 50.0, 0.001, 0.001)
    let p = placePicture("a.tif", 4000, 4000, t, def("EPSG:4267"), def("EPSG:26914"))
    doAssert p.kind == pkMesh, p.problem
    doAssert p.report.ballpark > 100 and p.report.ballparkStations.len in 1 .. 8,
      "ballpark labels " & $p.report.ballparkStations.len
    doAssert p.report.ballparkStations[0].startsWith("pixel column"), $p.report.ballparkStations
    var said = ""
    for (_, text) in coordWords(p.report, "a.tif"):
      said.add text & "\n"
    doAssert "stations pixel column" in said and "stations ." notin said, said

  proc areaOfUse() =
    let inside = placePicture("a.tif", 100, 100, affineAt(-99.0, 28.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:2278"))
    doAssert inside.kind == pkMesh and not inside.outsideAreaOfUse and inside.notes.len == 0
    let far = placePicture("a.tif", 100, 100, affineAt(10.0, 30.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:2278"))
    doAssert far.kind == pkMesh and far.outsideAreaOfUse, "outside the area of use"
    doAssert far.notes.len == 1 and "outside the area of use" in far.notes[0], $far.notes

  proc cancelling() =
    let t = affineAt(790_000, 3_300_000, 5, 5)
    let u = def("EPSG:32614")
    let v = def("EPSG:32615")
    let now = placePicture("a.tif", 4000, 3000, t, u, v, cancelled = proc (): bool = true)
    doAssert now.kind == pkCancelled and now.mesh.x.len == 0 and now.problem.len == 0
    for after in [1, 5, 25]:
      let limit = after
      var calls = 0
      let p = placePicture("a.tif", 4000, 3000, t, u, v, cancelled = proc (): bool =
        inc calls
        calls > limit)
      doAssert p.kind == pkCancelled, "cancelled after " & $after
      doAssert p.mesh.x.len == 0 and p.mesh.y.len == 0
    var never = 0
    let q = placePicture("a.tif", 4000, 3000, t, u, v, cancelled = proc (): bool =
      inc never
      false)
    doAssert q.kind == pkMesh and never > 10, "never cancelled"

  proc beyondOneEighty() =
    # 185 to 186 degrees east is -175 to -174: UTM zone 1N
    let t = affineAt(185.0, 30.0, 0.01, 0.01)
    let p = placePicture("e.tif", 100, 100, t, def("EPSG:4326"), def("EPSG:32601"))
    doAssert p.kind == pkMesh and p.notes.len == 1 and "360 degrees to the west" in p.notes[0]
    let ex = exact("EPSG:4326", "EPSG:32601", @[(-175.0, 30.0), (-174.0, 29.0)])
    let a = p.meshAt(0, 0)
    let b = p.meshAt(100, 100)
    doAssert hypot(a.x - ex[0].x, a.y - ex[0].y) < 1e-3 and
      hypot(b.x - ex[1].x, b.y - ex[1].y) < 1e-3, "shifted by 360"
    let w = placePicture("e.tif", 100, 100, affineAt(-186.0, 30.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:32601"))
    doAssert w.kind == pkMesh and "east" in w.notes[0], w.problem
    # written 0..360, a picture at 350 to 351 lies at -10 to -9: Greenwich, not the antimeridian
    let g = placePicture("e.tif", 100, 100, affineAt(350.0, 10.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:32630"))
    doAssert g.kind == pkMesh and g.notes.len == 1, g.problem
    let g2 = placePicture("e.tif", 100, 100, affineAt(359.5, 10.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:32630"))
    doAssert g2.kind == pkMesh, g2.problem
    let across = placePicture("e.tif", 100, 100, affineAt(179.5, 30.0, 0.01, 0.01),
      def("EPSG:4326"), def("EPSG:32601"))
    doAssert across.kind == pkRefused and "antimeridian" in across.problem

  proc guards() =
    let ll = def("EPSG:4326")
    # an azimuthal equal-area map centred on 0, 0 with a picture reaching its far side: the
    # cells turn over with no change of size that the size test would see (orientation only)
    let laea = CrsDef(wkt: "+proj=laea +lat_0=0 +lon_0=0 +datum=WGS84 +type=crs", custom: true)
    let a = placePicture("g.tif", 300, 300, affineAt(150.0, 0.0, 28.0 / 300, 28.0 / 300), ll,
      laea)
    doAssert a.kind == pkRefused and "folds or tears" in a.problem, "orientation only"
    # a stereographic map centred on 0, 0 with a picture near its antipode: the pixels grow
    # over 100 times without turning over (size ratio only)
    let ster = CrsDef(wkt: "+proj=stere +lat_0=0 +lon_0=0 +datum=WGS84 +type=crs", custom: true)
    let b = placePicture("g.tif", 300, 300, affineAt(150.0, 0.0, 28.0 / 300, 28.0 / 300), ll,
      ster)
    doAssert b.kind == pkRefused and "folds or tears" in b.problem, "size ratio only"
    # and the same stereographic map for a picture well away from the antipode is drawn
    let c = placePicture("g.tif", 300, 300, affineAt(0.0, 10.0, 10.0 / 300, 10.0 / 300), ll,
      ster)
    doAssert c.kind == pkMesh, c.problem

  proc localPixelError() =
    # Web Mercator metres over latitudes 0 to 80 into UTM 14N: the pixel is 1 / cos(lat)
    # times larger at the top, so the error in a cell's own pixel differs from the error in
    # the centre pixel
    let t = affineAt(-11.12e6, 15.5e6, 5000, 5000)
    let p = placePicture("m.tif", 40, 3100, t, def("EPSG:3857"), def("EPSG:32614"))
    doAssert p.kind == pkMesh, p.problem
    let m = p.mesh
    # dense truth: the check points again, each error over the exact larger side of its own
    # pixel (a step of one pixel from the exact transform)
    var at: seq[tuple[x, y: float64]] = @[]
    var want: seq[tuple[x, y: float64]] = @[]
    for r in 0 ..< m.rows:
      for c in 0 ..< m.cols:
        for (fc, fr) in [(0.5, 0.0), (0.5, 0.5), (0.0, 0.5)]:
          if (fc > 0.0 or c < m.cols - 1) and (fr > 0.0 or r < m.rows - 1):
            let col = (float64(c) + fc) * m.stepX
            let row = (float64(r) + fr) * m.stepY
            if col <= 40 and row <= 3100:
              at.add t.apply(col, row)
              at.add t.apply(col + 1, row)
              at.add t.apply(col, row + 1)
              let v = m.meshAt(col, row)
              want.add v
    let ex = exact("EPSG:3857", "EPSG:32614", at)
    var truth = 0.0
    var viaCentre = 0.0
    for k in 0 ..< want.len:
      let o = ex[3 * k]
      let local = max(hypot(ex[3 * k + 1].x - o.x, ex[3 * k + 1].y - o.y),
        hypot(ex[3 * k + 2].x - o.x, ex[3 * k + 2].y - o.y))
      let d = hypot(want[k].x - o.x, want[k].y - o.y)
      truth = max(truth, d / local)
      viaCentre = max(viaCentre, d / p.pixelSize)
    doAssert abs(p.errorPixels / truth - 1.0) < 0.03, "local pixel: " & $p.errorPixels &
      " against dense truth " & $truth
    doAssert viaCentre < 0.95 * p.errorPixels, "centre pixel gives " & $viaCentre &
      ", local " & $p.errorPixels

  proc edgeMidpoints() =
    # A transform between zones is close to conformal: on square cells the error of the
    # bilinear value cancels at the cell centre but not at the edge midpoints, so a check
    # at the centres alone reads about a million times too small.
    let t = affineAt(790_000, 3_300_000, 5, 5)
    let p = placePicture("z.tif", 4000, 3000, t, def("EPSG:32614"), def("EPSG:32615"))
    let m = p.mesh
    var centres: seq[tuple[x, y: float64]] = @[]
    for r in 0 ..< m.rows - 1:
      for c in 0 ..< m.cols - 1:
        centres.add t.apply((float64(c) + 0.5) * m.stepX, (float64(r) + 0.5) * m.stepY)
    let ex = exact("EPSG:32614", "EPSG:32615", centres)
    var worst = 0.0
    var k = 0
    for r in 0 ..< m.rows - 1:
      for c in 0 ..< m.cols - 1:
        let v = m.meshAt((float64(c) + 0.5) * m.stepX, (float64(r) + 0.5) * m.stepY)
        worst = max(worst, hypot(v.x - ex[k].x, v.y - ex[k].y))
        inc k
    doAssert p.errorMap > 1000.0 * worst, "edge midpoints: " & $p.errorMap & " vs " & $worst
    # cells + horizontal edges + vertical edges
    let cells = (m.cols - 1) * (m.rows - 1)
    doAssert p.checkPoints == cells + m.rows * (m.cols - 1) + (m.rows - 1) * m.cols,
      "check points " & $p.checkPoints

  proc extremes() =
    # a picture one pixel tall, across the cut of the projection (opposite its meridian)
    let sliver = placePicture("p.tif", 1000, 1, affineAt(80.7, 0.0005, 0.001, 0.001),
      def("EPSG:4326"), def("EPSG:32614"))
    doAssert sliver.kind == pkRefused and "folds or tears" in sliver.problem, "sliver"
    let one = placePicture("p.tif", 1, 1, affineAt(-100.0, 30.0, 0.001, 0.001),
      def("EPSG:4326"), def("EPSG:32614"))
    doAssert one.kind == pkMesh and one.mesh.cols == 3 and one.mesh.rows == 3, one.problem
    doAssert one.withinBound and one.mesh.x.len == 9
    let t = affineAt(300_000, 3_000_000, 5, 5)
    let thin = placePicture("p.tif", 100_000, 2, t, def("EPSG:32614"), def("EPSG:32615"))
    doAssert thin.kind == pkMesh and thin.mesh.rows == 3, thin.problem
    doAssert thin.mesh.cols <= 1025 and thin.mesh.cols > 100
    let tall = placePicture("p.tif", 2, 100_000, t, def("EPSG:32614"), def("EPSG:32615"))
    doAssert tall.kind == pkMesh and tall.mesh.cols == 3, tall.problem
    verify(thin, t, 100_000, 2, "EPSG:32614", "EPSG:32615")

else:
  proc noLibrary() =
    let t = affineAt(500_000, 3_000_000, 10, 10)
    let p = placePicture("a.tif", 40, 30, t, def("EPSG:32614"), def("EPSG:32615"))
    doAssert p.kind == pkRefused and p.problem.startsWith("This build of viewSEG has no " &
      "coordinate library: a.tif is in EPSG:32614, not the map's EPSG:32615"), p.problem

proc all() =
  direct()
  noSystem()
  when HaveCoords:
    meshes()
    halving()
    refusals()
    limits()
    meshAtNeverRaises()
    ballparkLabels()
    areaOfUse()
    cancelling()
    beyondOneEighty()
    edgeMidpoints()
    guards()
    localPixelError()
    extremes()
  else:
    noLibrary()

proc main*() =
  onWorker(all)
  echo "tunderlayplace ok"

when isMainModule:
  main()
