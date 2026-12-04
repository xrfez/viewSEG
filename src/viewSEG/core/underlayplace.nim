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
    pkDirect    ## the picture's affine into the map's coordinates
    pkMesh      ## a mesh of target positions over the picture
    pkRefused   ## the picture is not drawn; `problem` says why
    pkCancelled ## the caller's `cancelled` hook said stop; nothing else is set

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
    affine*: Affine     ## `pkDirect`: picture pixels to target coordinates
    mesh*: Mesh         ## `pkMesh`
    step*: int          ## `pkMesh`: the nominal step of the pass kept (256, 128, ... 16)
    errorPixels*: float64
      ## `pkMesh`: the largest error at a check point, each measured in the pixel size of
      ## its own cell (the larger side of the cell over its picture step)
    errorMap*: float64 ## `pkMesh`: the largest error in target units
    pixelSize*: float64
      ## `pkMesh`: the target size of the pixel in the centre cell (its larger side)
    withinBound*: bool ## `pkMesh`: `errorPixels` is within the limit (half a pixel)
    checkPoints*: int ## `pkMesh`: how many points the error was measured at
    bounds*: Bounds ## not for `pkRefused`
    report*: CoordReport
    notes*: seq[string] ## things worth saying about a placement that is drawn
    outsideAreaOfUse*: bool
      ## `pkMesh`: the picture's centre lies outside the area of use of the operation
      ## chosen to transform it (a warning; `notes` says it in a sentence)
    problem*: string ## `pkRefused`: the sentence

const DefaultLimits* = PlaceLimits(startStep: 256, finestStep: 16, maxNodes: 1025,
  boundPixels: 0.5)
  ## A node every 256 pixels to start, halved down to 16 and at most 1025 x 1025 nodes,
  ## until the error is within half a picture pixel.


type CancelCheck* = proc (): bool {.gcsafe, raises: [].}
  ## Says whether the work should stop; asked between passes and between node rows.

const MaxMeshNodes* = 4097 ## the most nodes along a side `PlaceLimits.maxNodes` may ask for

func meshAt*(m: Mesh, col, row: float64): tuple[x, y: float64] =
  ## The bilinear value of the mesh at the picture position (`col`, `row`); positions
  ## outside the picture take the value of the nearest edge cell. Never raises: a position
  ## that is not a finite number, or a mesh that is not usable (fewer than 2 nodes a side,
  ## arrays of the wrong length, a step that is not positive), gives (NaN, NaN).
  if m.cols < 2 or m.rows < 2 or m.x.len != m.cols * m.rows or m.y.len != m.x.len or
      not (m.stepX > 0.0 and m.stepX.finiteNumber and m.stepY > 0.0 and m.stepY.finiteNumber) or
      not (col.finiteNumber and row.finiteNumber):
    return (NaN, NaN)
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

func meshAt*(p: Placement, col, row: float64): tuple[x, y: float64] =
  ## `meshAt` of the placement's mesh; (NaN, NaN) when it is not a mesh placement.
  if p.kind == pkMesh:
    p.mesh.meshAt(col, row)
  else:
    (NaN, NaN)

func noLibrary(name: string, src, dst: CrsDef): string =
  ## The refusal of a build with no coordinate library.
  func said(d: CrsDef): string =
    if d.name.len > 0: d.name
    elif d.code.len > 0: d.code
    else: "a system given by its definition"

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

func whole(x: float64): string =
  ## A picture position as a whole number of pixels.
  $int64(round(x))

func at(col, row: float64): string =
  "pixel column " & whole(col) & ", row " & whole(row)

func cellsFor(size: float64, step, maxNodes: int): int =
  ## Cells along a side of `size` pixels at nominal `step`: at least `MinCells`, or one
  ## per pixel for a shorter picture, never fewer than 2 (so a cut across a picture one
  ## pixel wide is seen), and at most `maxNodes - 1`.
  let fine = int(min(ceil(size / float64(step)), float64(maxNodes - 1)))
  min(max(2, max(fine, min(MinCells, int(ceil(size))))), maxNodes - 1)

func systemName(l: CrsLabel, d: CrsDef, other: string): string =
  if l.name.len > 0 and l.name != "unknown": l.name
  elif d.name.len > 0: d.name
  elif d.code.len > 0: d.code
  else: other

func codesAgree(a, b: CrsDef): bool =
  ## Both name the same authority code, so no library is needed to tell they agree.
  not a.custom and not b.custom and a.code.len > 0 and
    normalCode(a.code) == normalCode(b.code)

func hasNoSystem(d: CrsDef): bool =
  d.code.len == 0 and d.wkt.len == 0

func limitsProblem(lim: PlaceLimits): string =
  ## Why the limits cannot be used: "" when they can.
  if lim.finestStep < 1:
    "the finest mesh step is " & $lim.finestStep & ", not at least 1"
  elif lim.startStep < lim.finestStep:
    "the first mesh step " & $lim.startStep & " is below the finest, " & $lim.finestStep
  elif lim.maxNodes < 2 or lim.maxNodes > MaxMeshNodes:
    "the most nodes a side is " & $lim.maxNodes & ", not from 2 to " & $MaxMeshNodes
  elif not (lim.boundPixels > 0.0 and lim.boundPixels.finiteNumber):
    "the error bound is not a positive number"
  else:
    ""

proc stopped(cancelled: CancelCheck): bool =
  not cancelled.isNil and cancelled()

when HaveCoords:
  type
    Shape = object
      ## What the mesh's cells say of how the picture lies in the target.
      folds: bool
      sizes: seq[float64] ## per cell, row by row: the larger side over its picture step
      centre: float64     ## the size of the centre cell

    Grid = object
      ## What one pass's check made of the mesh.
      errorMap, errorPixels: float64
      points: int
      failedAt: string ## where a point could not be transformed; "" when none failed
      cancelled: bool

    Built = enum
      bOk, bFailed, bCancelled

  type Labels = ref object
    ## The first few failed or ballpark points are named; the rest only counted.
    left: int

  proc newLabels(): Labels =
    Labels(left: 8)

  func named(stations: seq[string]): seq[string] =
    ## The stations that have a name.
    for s in stations:
      if s.len > 0:
        result.add s

  proc label(l: Labels, col, row: float64): string =
    if l.left > 0:
      dec l.left
      at(col, row)
    else:
      ""

  func cellArea(m: Mesh, i: int): float64 =
    ## The signed area of the cell whose top-left node is `i` (shoelace, from its corner).
    let tr = i + 1
    let bl = i + m.cols
    let br = bl + 1
    let ax = m.x[tr] - m.x[i]
    let ay = m.y[tr] - m.y[i]
    let bx = m.x[br] - m.x[i]
    let by = m.y[br] - m.y[i]
    let cx = m.x[bl] - m.x[i]
    let cy = m.y[bl] - m.y[i]
    0.5 * ((ax * by - bx * ay) + (bx * cy - cx * by))

  func cellSize(m: Mesh, i: int): float64 =
    ## The cell's larger side in target units per picture pixel.
    let bl = i + m.cols
    let sx = 0.5 * (hypot(m.x[i + 1] - m.x[i], m.y[i + 1] - m.y[i]) +
      hypot(m.x[bl + 1] - m.x[bl], m.y[bl + 1] - m.y[bl])) / m.stepX
    let sy = 0.5 * (hypot(m.x[bl] - m.x[i], m.y[bl] - m.y[i]) +
      hypot(m.x[bl + 1] - m.x[i + 1], m.y[bl + 1] - m.y[i + 1])) / m.stepY
    max(sx, sy)

  func shapeOf(m: Mesh): Shape =
    ## The cells' sizes, and whether the mesh folds or tears: a cell turned the other way
    ## than the centre cell, a cell with no area or no finite size, or pixel sizes that
    ## differ by more than 100 times.
    let nc = m.cols - 1
    let nr = m.rows - 1
    result.sizes = newSeq[float64](nc * nr)
    let centreCell = (nr div 2) * m.cols + nc div 2
    let sign = cellArea(m, centreCell)
    result.folds = not (sign.finiteNumber and sign != 0.0)
    var lo = Inf
    var hi = 0.0
    for r in 0 ..< nr:
      for c in 0 ..< nc:
        let i = r * m.cols + c
        let a = cellArea(m, i)
        let s = cellSize(m, i)
        result.sizes[r * nc + c] = s
        if not (a.finiteNumber and s.finiteNumber and s > 0.0 and a * sign > 0.0):
          result.folds = true
        else:
          lo = min(lo, s)
          hi = max(hi, s)
    if hi > 100.0 * lo:
      result.folds = true
    result.centre = result.sizes[(nr div 2) * nc + nc div 2]

  proc buildMesh(p: var Placer, t: Affine, width, height: float64, cols, rows: int,
      mesh: var Mesh, at: var string, labels: Labels, cancelled: CancelCheck): Built =
    ## Transforms the nodes of a `cols` x `rows` mesh into `mesh`, a row at a time.
    mesh = Mesh(cols: cols, rows: rows, stepX: width / float64(cols - 1),
      stepY: height / float64(rows - 1))
    mesh.x.setLen cols * rows
    mesh.y.setLen cols * rows
    result = bOk
    for r in 0 ..< rows:
      if result == bOk:
        if cancelled.stopped:
          result = bCancelled
        else:
          let row = if r == rows - 1: height else: float64(r) * mesh.stepY
          for c in 0 ..< cols:
            let col = if c == cols - 1: width else: float64(c) * mesh.stepX
            let q = t.apply(col, row)
            mesh.x[r * cols + c] = q.x
            mesh.y[r * cols + c] = q.y
          let a = r * cols
          let ms = addr mesh
          p.place(mesh.x.toOpenArray(a, a + cols - 1), mesh.y.toOpenArray(a, a + cols - 1),
            proc (i: int): string =
            labels.label(float64(i) * ms[].stepX, float64(r) * ms[].stepY))
          for c in 0 ..< cols:
            let i = a + c
            if result == bOk and not (mesh.x[i].finiteNumber and mesh.y[i].finiteNumber):
              result = bFailed
              at = at(float64(c) * mesh.stepX, float64(r) * mesh.stepY)

  proc check(p: var Placer, t: Affine, mesh: Mesh, shape: Shape, labels: Labels,
      cancelled: CancelCheck): Grid =
    ## The largest distance between the exact transform and the mesh's bilinear value at
    ## every cell centre and every cell edge midpoint: in target units, and in pixels of
    ## the cell the point belongs to (the smaller of two for a point on an edge).
    let cols = mesh.cols
    let rows = mesh.rows
    let nc = cols - 1
    let nr = rows - 1
    func sizeAt(r, c: int): float64 =
      if r < 0 or r >= nr or c < 0 or c >= nc: Inf else: shape.sizes[r * nc + c]

    var
      xs, ys, ex, ey, pxs, pys, sz: seq[float64] = @[]
    for r in 0 ..< rows:
      if result.failedAt.len == 0 and not result.cancelled:
        if cancelled.stopped:
          result.cancelled = true
        else:
          xs.setLen 0
          ys.setLen 0
          ex.setLen 0
          ey.setLen 0
          pxs.setLen 0
          pys.setLen 0
          sz.setLen 0
          template point(col, row, vx, vy, size: float64) =
            let q = t.apply(col, row)
            xs.add q.x
            ys.add q.y
            pxs.add col
            pys.add row
            ex.add vx
            ey.add vy
            sz.add size
          let i0 = r * cols
          for c in 0 ..< nc:
            let i = i0 + c
            point((float64(c) + 0.5) * mesh.stepX, float64(r) * mesh.stepY,
              0.5 * (mesh.x[i] + mesh.x[i + 1]), 0.5 * (mesh.y[i] + mesh.y[i + 1]),
              min(sizeAt(r - 1, c), sizeAt(r, c)))
          if r < nr:
            for c in 0 ..< nc:
              let i = i0 + c
              let j = i + cols
              point((float64(c) + 0.5) * mesh.stepX, (float64(r) + 0.5) * mesh.stepY,
                0.25 * (mesh.x[i] + mesh.x[i + 1] + mesh.x[j] + mesh.x[j + 1]),
                0.25 * (mesh.y[i] + mesh.y[i + 1] + mesh.y[j] + mesh.y[j + 1]),
                sizeAt(r, c))
            for c in 0 ..< cols:
              let i = i0 + c
              let j = i + cols
              point(float64(c) * mesh.stepX, (float64(r) + 0.5) * mesh.stepY,
                0.5 * (mesh.x[i] + mesh.x[j]), 0.5 * (mesh.y[i] + mesh.y[j]),
                min(sizeAt(r, c - 1), sizeAt(r, c)))
          p.place(xs, ys, proc (k: int): string = labels.label(pxs[k], pys[k]))
          result.points += xs.len
          for k in 0 ..< xs.len:
            let d = hypot(xs[k] - ex[k], ys[k] - ey[k])
            if d.isNaN:
              if result.failedAt.len == 0:
                result.failedAt = at(pxs[k], pys[k])
            else:
              result.errorMap = max(result.errorMap, d)
              result.errorPixels = max(result.errorPixels, d / sz[k])

  proc placeThrough(name: string, width, height: int, affine: Affine, src, dst: CrsDef,
      lim: PlaceLimits, cancelled: CancelCheck; gridFolders: openArray[string]): Placement =
    var p = newPlacer(src, dst, gridFolders)
    var rep = p.finish()
    let labels = newLabels()
    let w = float64(width)
    let h = float64(height)
    if rep.sameSystem:
      return Placement(kind: pkDirect, affine: affine, bounds: cornerBounds(affine, w, h),
        report: rep)
    let target = systemName(rep.target, dst, "the map's system")
    let source = systemName(rep.source, src, "the underlay's system")
    var t = affine
    var notes: seq[string] = @[]
    if rep.source.geographic:
      var b = cornerBounds(t, w, h)
      if b.west >= 180.0 and b.east <= 540.0:
        t.c -= 360.0
        notes.add name & " lies beyond longitude 180; it is placed 360 degrees to the west."
      elif b.east <= -180.0 and b.west >= -540.0:
        t.c += 360.0
        notes.add name & " lies beyond longitude -180; it is placed 360 degrees to the east."
      b = cornerBounds(t, w, h)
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
    # the centre of the picture, and whether the operation's area of use holds it
    var cx = [t.apply(w / 2, h / 2).x]
    var cy = [t.apply(w / 2, h / 2).y]
    p.place(cx, cy, proc (i: int): string = labels.label(w / 2, h / 2))
    if not (cx[0].finiteNumber and cy[0].finiteNumber):
      return refused(cannot & " (at the centre of the underlay): it is not drawn.")
    let outside = p.finish().outsideArea > 0
    var found = Placement(kind: pkMesh, outsideAreaOfUse: outside)
    if outside:
      notes.add "The centre of " & name & " lies outside the area of use of the operation " &
        "that transforms it into " & target & "; its position there may be poor."
    var prevCols, prevRows = 0
    var step = lim.startStep
    while step >= lim.finestStep:
      let cols = cellsFor(w, step, lim.maxNodes) + 1
      let rows = cellsFor(h, step, lim.maxNodes) + 1
      if cols != prevCols or rows != prevRows:
        prevCols = cols
        prevRows = rows
        var mesh: Mesh
        var failedAt = ""
        case p.buildMesh(t, w, h, cols, rows, mesh, failedAt, labels, cancelled)
        of bCancelled:
          return Placement(kind: pkCancelled)
        of bFailed:
          return refused(cannot & " (first at " & failedAt & "): it is not drawn.")
        of bOk:
          discard
        let shape = shapeOf(mesh)
        if shape.folds:
          return refused(name & " cannot be drawn on a flat map in " & target &
            ": its shape folds or tears there.")
        let g = p.check(t, mesh, shape, labels, cancelled)
        if g.cancelled:
          return Placement(kind: pkCancelled)
        if g.failedAt.len > 0:
          return refused(cannot & " (first at " & g.failedAt & "): it is not drawn.")
        found.mesh = mesh
        found.step = step
        found.pixelSize = shape.centre
        found.errorMap = g.errorMap
        found.errorPixels = g.errorPixels
        found.checkPoints = g.points
        found.withinBound = found.errorPixels <= lim.boundPixels
        if found.withinBound:
          break
      step = step div 2
    found.report = p.finish()
    # the placer holds one label per point; only the first few were named
    found.report.failedStations = found.report.failedStations.named
    found.report.ballparkStations = found.report.ballparkStations.named
    if found.report.failed > 0:
      return refused(cannot & ": it is not drawn.")
    found.notes = notes
    found.bounds = Bounds(west: Inf, south: Inf, east: -Inf, north: -Inf)
    for i in 0 ..< found.mesh.x.len:
      found.bounds.west = min(found.bounds.west, found.mesh.x[i])
      found.bounds.east = max(found.bounds.east, found.mesh.x[i])
      found.bounds.south = min(found.bounds.south, found.mesh.y[i])
      found.bounds.north = max(found.bounds.north, found.mesh.y[i])
    result = found

proc placePicture*(name: string, width, height: int, affine: Affine, src, dst: CrsDef,
    lim = DefaultLimits, cancelled: CancelCheck = nil; gridFolders: openArray[string] = []): Placement =
  ## Where the picture `name`, `width` x `height` pixels, lies in the map's system `dst`,
  ## given its pixel-to-`src` `affine`. The transform searches `gridFolders` in order.
  ##
  ## - `pkDirect` when the systems are the same, and also when the map has no system or the
  ##   picture has none: it is drawn in its own coordinates (`report.noTarget`, or
  ##   `report.assumed` for a picture with no system; the caller says so in words).
  ## - `pkMesh` otherwise: nodes that are exact transforms. It starts at a node every
  ##   `lim.startStep` pixels (at least 9 x 9 nodes where the picture is long enough) and
  ##   halves the step down to `lim.finestStep` (at most `lim.maxNodes` nodes a side) until
  ##   the bilinear value is within `lim.boundPixels` of the exact transform at every cell
  ##   centre and edge midpoint, the error of each point measured in the pixel size of its
  ##   own cell. The error reached is in the result, `withinBound` false when even the
  ##   densest mesh missed the bound. A geographic picture wholly beyond longitude 180 (or
  ##   -180) is moved 360 degrees. `notes` and `outsideAreaOfUse` carry warnings.
  ## - `pkRefused` for unusable limits, a picture with no size or usable affine, one that
  ##   crosses the antimeridian or reaches a pole, one spanning more than
  ##   `MaxLongitudeSpan` degrees of longitude into a projected map, a system whose axes
  ##   are not east and north, a mesh that folds or tears (its cells turn over, have no
  ##   area, or differ over 100 times in pixel size), a point that cannot be transformed,
  ##   or (a build with no coordinate library) a picture that needs a transform.
  ## - `pkCancelled` when `cancelled` returned true (asked between passes and between
  ##   node rows).
  ##
  ## For a job thread.
  let bad = limitsProblem(lim)
  if bad.len > 0:
    return refused("The mesh limits cannot be used: " & bad & ".")
  if width < 1 or height < 1:
    return refused(name & " has no size: it is not drawn.")
  if not affine.isUsable:
    return refused(name & " has no usable position: it is not drawn.")
  let w = float64(width)
  let h = float64(height)
  if cancelled.stopped:
    return Placement(kind: pkCancelled)
  if dst.hasNoSystem or src.hasNoSystem:
    return Placement(kind: pkDirect, affine: affine, bounds: cornerBounds(affine, w, h),
      report: CoordReport(sameSystem: true, noTarget: dst.hasNoSystem,
        assumed: src.hasNoSystem and not dst.hasNoSystem))
  if codesAgree(src, dst):
    return Placement(kind: pkDirect, affine: affine, bounds: cornerBounds(affine, w, h),
      report: CoordReport(sameSystem: true))
  when HaveCoords:
    try:
      result = placeThrough(name, width, height, affine, src, dst, lim, cancelled, gridFolders)
    except CatchableError as e:
      # coords.nim gives the library's message and no kind or flag for this, so the text
      # is matched
      if "axes are not east, north" in e.msg:
        result = refused(name & " is in a system whose axes are not east and north, which " &
          "viewSEG cannot draw.")
      else:
        result = refused(name & " cannot be placed in the map's system: " & e.msg)
  else:
    result = refused(noLibrary(name, src, dst))
