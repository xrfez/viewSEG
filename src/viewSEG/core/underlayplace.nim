## Where a picture lies in the map's coordinate system: its own affine when the two
## systems are the same, otherwise a mesh of exactly transformed nodes over the picture
## whose bilinear values stay within half a picture pixel of the exact transform at the
## cell centres and the edge midpoints, or a refusal in a sentence.
##
## No file access and no toolkit types. For job threads only (it makes a coordinate
## placer, see `core/coords`); it keeps no global state.
##
## Picture positions are continuous pixel coordinates: column 0 is the left edge of the
## first pixel, column `width` the right edge of the last.

import std/[math, strutils]
import ./[coordreport, coords, crsdef, worldfile]
export coordreport, crsdef, worldfile

const
  MinCells = 8             ## cells along a side at the first pass, where the picture is that long
  MaxLongitudeSpan* = 30.0 ## degrees of longitude drawn into a projected map
  MaxLatitude* = 85.0      ## degrees; a picture reaching further is refused

type
  PlaceLimits* = object
    ## How fine the mesh may get and how close it must come.
    startStep*: int       ## level-0 pixels between nodes at the first pass
    finestStep*: int      ## the smallest step tried
    maxNodes*: int        ## nodes along one side of the mesh, at most
    boundPixels*: float64 ## the largest error accepted, in picture pixels

  PlacementKind* = enum
    pkDirect  ## the picture's affine into the map's coordinates
    pkMesh    ## a mesh of target positions over the picture
    pkRefused ## the picture is not drawn; `problem` says why

  Mesh* = object
    ## Target positions at the nodes of a grid over the picture, row by row from the top.
    ## Node (`c`, `r`) lies at picture position (`c * stepX`, `r * stepY`); the last
    ## node of each axis lies at the picture's far edge.
    cols*, rows*: int ## nodes along each axis, at least 2
    stepX*, stepY*: float64 ## picture pixels between nodes
    x*, y*: seq[float64] ## `rows * cols` target positions

  Bounds* = object
    ## The box around a placement in target coordinates.
    west*, south*, east*, north*: float64

  Placement* = object
    ## Where one picture lies in the map's system.
    kind*: PlacementKind
    affine*: Affine       ## `pkDirect`: picture pixels to target coordinates
    mesh*: Mesh           ## `pkMesh`
    step*: int            ## `pkMesh`: the nominal step of the pass kept (256, 128, ... 16)
    errorPixels*: float64 ## `pkMesh`: the largest error found at the check points
    errorMap*: float64    ## `pkMesh`: the same in target units
    pixelSize*: float64   ## `pkMesh`: the target size of the centre pixel, which is "a pixel"
    withinBound*: bool    ## `pkMesh`: `errorPixels` is at most half a pixel
    checkPoints*: int     ## `pkMesh`: how many points the error was measured at
    bounds*: Bounds       ## not for `pkRefused`
    report*: CoordReport
    problem*: string      ## `pkRefused`: the sentence

const DefaultLimits* = PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 1025,
  boundPixels: 0.5)
  ## A node every 256 pixels to start, halved down to 16 and at most 1025 x 1025 nodes,
  ## until the error is within half a picture pixel.

func meshAt*(m: Mesh, col, row: float64): tuple[x, y: float64] =
  ## The bilinear value of the mesh at the picture position (`col`, `row`); positions
  ## outside the picture take the value of the nearest edge cell.
  let fc = clamp(col / m.stepX, 0.0, float64(m.cols - 1))
  let fr = clamp(row / m.stepY, 0.0, float64(m.rows - 1))
  let c = min(int(fc), m.cols - 2)
  let r = min(int(fr), m.rows - 2)
  let tx = fc - float64(c)
  let ty = fr - float64(r)
  let i = r * m.cols + c
  let j = i + m.cols
  let top = (m.x[i] * (1.0 - tx) + m.x[i + 1] * tx, m.y[i] * (1.0 - tx) + m.y[i + 1] * tx)
  let bottom = (m.x[j] * (1.0 - tx) + m.x[j + 1] * tx, m.y[j] * (1.0 - tx) + m.y[j + 1] * tx)
  (top[0] * (1.0 - ty) + bottom[0] * ty, top[1] * (1.0 - ty) + bottom[1] * ty)

func noLibrary(name: string, src, dst: CrsDef): string =
  ## The refusal of a build with no coordinate library.
  func said(d: CrsDef): string =
    if d.name.len > 0: d.name
    elif d.code.len > 0: d.code
    else: "its own system"

  "This build of viewSEG has no coordinate library: " & name & " is in " & src.said &
    ", not the map's " & dst.said & ", and is not drawn."

func refused(why: string): Placement =
  Placement(kind: pkRefused, problem: why)

func cornerBounds(t: Affine, width, height: float64): Bounds =
  let c = [t.apply(0.0, 0.0), t.apply(width, 0.0), t.apply(0.0, height),
    t.apply(width, height)]
  result = Bounds(west: c[0].x, east: c[0].x, south: c[0].y, north: c[0].y)
  for p in c:
    result.west = min(result.west, p.x)
    result.east = max(result.east, p.x)
    result.south = min(result.south, p.y)
    result.north = max(result.north, p.y)

func label(m: Mesh, i: int): string =
  ## The node's picture position, for a failure.
  "pixel column " & formatFloat(float64(i mod m.cols) * m.stepX, ffDecimal, 0) & ", row " &
    formatFloat(float64(i div m.cols) * m.stepY, ffDecimal, 0)

func cellsFor(size: float64, step, maxNodes: int): int =
  ## Cells along a side of `size` pixels at nominal `step`: at least `MinCells`, or one
  ## per pixel for a shorter picture, and at most `maxNodes - 1`.
  let fine = int(min(ceil(size / float64(step)), float64(maxNodes - 1)))
  min(max(fine, min(MinCells, int(ceil(size)))), maxNodes - 1)

func systemName(l: CrsLabel, d: CrsDef, other: string): string =
  if l.name.len > 0 and l.name != "unknown": l.name
  elif d.name.len > 0: d.name
  elif d.code.len > 0: d.code
  else: other

func codesAgree(a, b: CrsDef): bool =
  ## Both name the same authority code, so no library is needed to tell they agree.
  not a.custom and not b.custom and a.code.len > 0 and
    normalCode(a.code) == normalCode(b.code)

when HaveCoords:
  type Grid = object
    ## What one pass's check made of the mesh.
    errorMap: float64
    points: int
    failed: bool ## a node or a check point could not be transformed

  proc buildMesh(p: var Placer, t: Affine, width, height: float64, cols, rows: int,
      mesh: var Mesh): bool =
    ## Transforms the nodes of a `cols` x `rows` mesh into `mesh`. False when one fails.
    mesh = Mesh(cols: cols, rows: rows, stepX: width / float64(cols - 1),
      stepY: height / float64(rows - 1))
    mesh.x.setLen cols * rows
    mesh.y.setLen cols * rows
    for r in 0 ..< rows:
      let row = if r == rows - 1: height else: float64(r) * mesh.stepY
      for c in 0 ..< cols:
        let col = if c == cols - 1: width else: float64(c) * mesh.stepX
        let q = t.apply(col, row)
        mesh.x[r * cols + c] = q.x
        mesh.y[r * cols + c] = q.y
    let m = addr mesh
    p.place(mesh.x, mesh.y, proc (i: int): string = label(m[], i))
    result = true
    for i in 0 ..< mesh.x.len:
      if not (mesh.x[i] - mesh.x[i] == 0.0 and mesh.y[i] - mesh.y[i] == 0.0):
        return false

  proc check(p: var Placer, t: Affine, mesh: Mesh): Grid =
    ## The largest distance, in target units, between the exact transform and the mesh's
    ## bilinear value at every cell centre and every cell edge midpoint.
    let cols = mesh.cols
    let rows = mesh.rows
    var
      xs, ys, ex, ey: seq[float64] = @[]
      cols0, rows0: seq[float64] = @[]
    for r in 0 ..< rows:
      xs.setLen 0
      ys.setLen 0
      ex.setLen 0
      ey.setLen 0
      cols0.setLen 0
      rows0.setLen 0
      template point(col, row, vx, vy: float64) =
        let q = t.apply(col, row)
        xs.add q.x
        ys.add q.y
        cols0.add col
        rows0.add row
        ex.add vx
        ey.add vy
      let i0 = r * cols
      for c in 0 ..< cols - 1:
        let i = i0 + c
        point((float64(c) + 0.5) * mesh.stepX, float64(r) * mesh.stepY,
          0.5 * (mesh.x[i] + mesh.x[i + 1]), 0.5 * (mesh.y[i] + mesh.y[i + 1]))
      if r < rows - 1:
        for c in 0 ..< cols - 1:
          let i = i0 + c
          let j = i + cols
          point((float64(c) + 0.5) * mesh.stepX, (float64(r) + 0.5) * mesh.stepY,
            0.25 * (mesh.x[i] + mesh.x[i + 1] + mesh.x[j] + mesh.x[j + 1]),
            0.25 * (mesh.y[i] + mesh.y[i + 1] + mesh.y[j] + mesh.y[j + 1]))
        for c in 0 ..< cols:
          let i = i0 + c
          let j = i + cols
          point(float64(c) * mesh.stepX, (float64(r) + 0.5) * mesh.stepY,
            0.5 * (mesh.x[i] + mesh.x[j]), 0.5 * (mesh.y[i] + mesh.y[j]))
      p.place(xs, ys, proc (k: int): string =
        "pixel column " & formatFloat(cols0[k], ffDecimal, 1) & ", row " &
          formatFloat(rows0[k], ffDecimal, 1))
      result.points += xs.len
      for k in 0 ..< xs.len:
        let d = hypot(xs[k] - ex[k], ys[k] - ey[k])
        if d.isNaN:
          result.failed = true
        else:
          result.errorMap = max(result.errorMap, d)

  proc placeThrough(name: string, width, height: int, t: Affine, src, dst: CrsDef,
      lim: PlaceLimits): Placement =
    var p = newPlacer(src, dst)
    var rep = p.finish()
    let w = float64(width)
    let h = float64(height)
    if rep.sameSystem:
      return Placement(kind: pkDirect, affine: t, bounds: cornerBounds(t, w, h), report: rep)
    let target = systemName(rep.target, dst, "the map's system")
    let source = systemName(rep.source, src, "the picture's system")
    if rep.source.geographic:
      let b = cornerBounds(t, w, h)
      if b.west < -180.0 or b.east > 180.0:
        return refused(name & " covers the antimeridian, which viewSEG cannot draw on a " &
          "flat map.")
      if b.south < -MaxLatitude or b.north > MaxLatitude:
        return refused(name & " covers the pole, which viewSEG cannot draw on a flat map.")
      if not rep.target.geographic and b.east - b.west > MaxLongitudeSpan:
        return refused(name & " spans " & formatFloat(b.east - b.west, ffDecimal, 1) &
          "° of longitude, too much of the earth to draw in " & target & ".")
    let cannot = "Parts of " & name & " cannot be transformed from " & source & " to " &
      target
    # the size of the centre pixel in the target: the larger side
    var cx = [t.apply(w / 2, h / 2).x, t.apply(w / 2 + 1, h / 2).x, t.apply(w / 2, h / 2 + 1).x]
    var cy = [t.apply(w / 2, h / 2).y, t.apply(w / 2 + 1, h / 2).y, t.apply(w / 2, h / 2 + 1).y]
    p.place(cx, cy, proc (i: int): string = "the centre of the picture")
    let pixel = max(hypot(cx[1] - cx[0], cy[1] - cy[0]), hypot(cx[2] - cx[0], cy[2] - cy[0]))
    if not (pixel > 0.0 and pixel < Inf):
      return refused(cannot & " (at the centre of the picture): it is not drawn.")
    var found = Placement(kind: pkMesh, pixelSize: pixel)
    var prevCols, prevRows = 0
    var step = lim.startStep
    while step >= lim.finestStep:
      let cols = cellsFor(w, step, lim.maxNodes) + 1
      let rows = cellsFor(h, step, lim.maxNodes) + 1
      if cols != prevCols or rows != prevRows:
        prevCols = cols
        prevRows = rows
        var mesh: Mesh
        if not p.buildMesh(t, w, h, cols, rows, mesh):
          rep = p.finish()
          return refused(cannot & " (first at " &
            (if rep.failedStations.len > 0: rep.failedStations[0] else: "a mesh node") &
            "): it is not drawn.")
        let g = p.check(t, mesh)
        if g.failed:
          rep = p.finish()
          return refused(cannot & " (first at " &
            (if rep.failedStations.len > 0: rep.failedStations[0] else: "a check point") &
            "): it is not drawn.")
        found.mesh = mesh
        found.step = step
        found.errorMap = g.errorMap
        found.errorPixels = g.errorMap / pixel
        found.checkPoints = g.points
        found.withinBound = found.errorPixels <= lim.boundPixels
        if found.withinBound:
          break
      step = step div 2
    found.report = p.finish()
    if found.report.failed > 0:
      return refused(cannot & ": it is not drawn.")
    found.bounds = Bounds(west: Inf, south: Inf, east: -Inf, north: -Inf)
    for i in 0 ..< found.mesh.x.len:
      found.bounds.west = min(found.bounds.west, found.mesh.x[i])
      found.bounds.east = max(found.bounds.east, found.mesh.x[i])
      found.bounds.south = min(found.bounds.south, found.mesh.y[i])
      found.bounds.north = max(found.bounds.north, found.mesh.y[i])
    result = found

proc placePicture*(name: string, width, height: int, affine: Affine, src, dst: CrsDef,
    lim = DefaultLimits): Placement =
  ## Where the picture `name`, `width` x `height` pixels, lies in the map's system `dst`,
  ## given its pixel-to-`src` `affine`. `pkDirect` when the systems are the same;
  ## otherwise `pkMesh` whose nodes are exact transforms: it starts at a node every
  ## `lim.startStep` pixels (at least 9 x 9 nodes where the picture is long enough) and
  ## halves the step down to `lim.finestStep` (at most `lim.maxNodes` nodes a side) until
  ## the bilinear value is within `lim.boundPixels` of the exact transform at every cell
  ## centre and edge midpoint. The error reached is in the result, `withinBound` false
  ## when even the densest mesh missed the bound. `pkRefused` for a picture that has no
  ## size or no usable affine, that reaches the antimeridian or a pole, that spans more
  ## than `MaxLongitudeSpan` degrees of longitude into a projected map, that has a point
  ## which cannot be transformed, or (a build with no coordinate library) that needs a
  ## transform. For a job thread.
  if width < 1 or height < 1:
    return refused(name & " has no size: it is not drawn.")
  if not affine.isUsable:
    return refused(name & " has no usable position: it is not drawn.")
  let w = float64(width)
  let h = float64(height)
  if codesAgree(src, dst):
    return Placement(kind: pkDirect, affine: affine, bounds: cornerBounds(affine, w, h),
      report: CoordReport(sameSystem: true))
  when HaveCoords:
    try:
      result = placeThrough(name, width, height, affine, src, dst, lim)
    except CatchableError as e:
      result = refused(name & " cannot be placed in the map's system: " & e.msg)
  else:
    result = refused(noLibrary(name, src, dst))
