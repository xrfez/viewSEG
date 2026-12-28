## The coordinate library's seam: the one module that imports nimProjStatic (PROJ
## and the EPSG database, compiled in). No PROJ type is exported from here.
##
## The library is in Linux builds made with gcc and in Windows builds made with zig
## (`nim winRelease`). A Linux build made with zig has none, because the library's
## C++ parts are built against another C++ runtime. `-d:noCoords` leaves it out
## anywhere. Other builds get the stub: `HaveCoords` is false and every proc raises
## `CoordError`.
##
## **For job threads only, never the UI thread.** A library context belongs to
## the thread that made it. `newPlacer` makes a fresh context for its placer (about
## 8 ms; the placer keeps it alive), so a grid file put into a grid folder is
## used by the next placer with nothing to reload; a placer belongs to the thread
## that made it and lives inside one job. `crsFacts`, `crsWkt`, `sameCrs` and
## `coordVersions` do not depend on grid files. They share a context made on
## first use and freed when the thread ends.
##
## Coordinates go in and come out as x = easting or longitude, y = northing or
## latitude, in the system's own unit (degrees for a geographic system), whatever
## axis order the system defines itself.
##
## It uses the SQLite compiled in `core/store/sqlite` (`-d:nimProjStaticExternalSqlite`,
## set in config.nims), so this module imports `store/db`: a program that links the
## coordinate library always links that SQLite too, once.

import std/[options, strutils]
from processSEG/survey/measuregrid import GridDef, LonLat
import ./[coordreport, crsrows]

const HaveCoords* = not defined(noCoords) and
  ((defined(linux) and not defined(zigcc)) or (defined(windows) and defined(zigcc)))
  ## Whether this build has the coordinate library.


type CoordError* = object of CatchableError
  ## The coordinate library failed, or this build has none.

type CoordsCheck* = object
  ## What `coordsCheck` found out.
  projVersion*, epsgVersion*: string
  easting*, northing*: float ## WGS 84 at longitude -99, latitude 0, as UTM 14N

const NoLibrary = "this build has no coordinate library"

when HaveCoords:
  import std/[algorithm, math]
  import nimProjStatic
  from nimProjStatic/private/abi import proj_destroy, proj_ellipsoid_get_parameters,
    proj_get_ellipsoid
  from nimProjStatic/private/core import ctxOf, handle, pj
  from processSEG/survey/measuregrid import centredOn
  {.push warning[UnusedImport]: off.}
  import ./filesystem
  import ./store/db # not used here: it brings the SQLite the library runs on
  {.pop.}

  type
    Placer* = object
      ## Places points from one system into another. Made, used and finished on
      ## one thread, inside one job.
      t: Transformer
      made: bool ## `t` is a transformer (not when the systems are the same)
      srcGeographic: bool
      report: CoordReport
      ops: seq[tuple[name: string, ballpark: bool, accuracy: Option[float]]]
      usedOps: seq[bool] ## by candidate index: used by a point
      unknownOp: bool ## a point used an operation PROJ did not list
      opsKnown: bool
      haveBox: bool
      box: tuple[west, south, east, north: float]
      inputX, inputY: seq[float]
      used: seq[int16]

  const UnlistedOperation = "an operation PROJ did not list"

  var tls {.threadvar.}: ProjContext

  template translate(body: untyped) =
    ## The library's failures, in its words, as `CoordError`.
    try:
      body
    except ProjError as e:
      raise newException(CoordError, "the coordinate library failed: " & e.msg)
    except ValueError as e:
      raise newException(CoordError, "the coordinate library failed: " & e.msg)

  proc freeContext() {.gcsafe.} =
    tls = default(ProjContext)

  proc context(): var ProjContext =
    ## This thread's context for CRS metadata, made on first use.
    if tls.isNil:
      translate:
        tls = newProjContext()
      onThreadDestruction(freeContext)
    return tls

  proc crsOf(ctx: ProjContext; def: CrsDef): Crs =
    let text =
      if def.custom and def.wkt.len > 0: def.wkt
      elif def.code.len > 0: def.code
      else: def.wkt
    if text.len == 0:
      raise newException(CoordError, "a coordinate system with no code and no WKT")
    translate:
      result = ctx.newCrs(text)

  proc unitOf(axis: Axis): SurveyUnit =
    if axis.angular:
      (if abs(axis.unitFactor - PI / 180.0) < 1e-12: suDegrees else: suNotGiven)
    elif abs(axis.unitFactor - 1.0) < 1e-12: suMetres
    elif abs(axis.unitFactor - 0.3048) < 1e-9: suFeet
    elif abs(axis.unitFactor - 1200.0 / 3937.0) < 1e-9: suUsFeet
    else: suNotGiven

  proc labelOf(c: Crs; def: CrsDef): CrsLabel =
    ## A custom system is never labelled with an authority code, even when its
    ## WKT still carries one.
    let axes = c.axes
    let custom = def.code.len == 0 or def.custom
    result = CrsLabel(id: if custom: "" else: c.id,
      name: if custom and def.name.len > 0: def.name else: c.name)
    if axes.len > 0:
      result.unit = unitOf(axes[0])
      result.unitName = axes[0].unitName
      result.geographic = axes[0].angular

  proc crsFacts*(def: CrsDef): CrsLabel =
    ## The system's name, code, unit (from its first axis: metres, feet, US
    ## survey feet, degrees; any other unit is `suNotGiven` with `unitName`
    ## kept) and whether it is geographic. A custom system has no code.
    translate:
      result = labelOf(crsOf(context(), def), def)

  proc crsWkt*(def: CrsDef): string =
    ## The system as WKT2 on one line.
    translate:
      result = crsOf(context(), def).toWkt(multiline = false)

  proc initSurveyGrid*(def: CrsDef; points: openArray[LonLat]): GridDef =
    ## Centres a measuring grid on survey `points` in the geographic system `def`.
    ## Raises `CoordError` if the system has no usable ellipsoid or the positions
    ## cannot define a grid.
    result = try:
      let crs = crsOf(context(), def)
      let ctx = crs.ctxOf.handle
      let ellipsoid = proj_get_ellipsoid(ctx, crs.pj)
      defer: proj_destroy(ellipsoid)
      var axis, inverseFlattening: cdouble
      if ellipsoid != nil and proj_ellipsoid_get_parameters(ctx, ellipsoid,
          addr axis, nil, nil, addr inverseFlattening) != 0:
        centredOn(points, axis, inverseFlattening)
      else:
        raise newException(CoordError, "The project's coordinate system has no usable ellipsoid.")
    except ProjError, ValueError:
      raise newException(CoordError, "The measuring grid could not be defined: " &
        getCurrentExceptionMsg())

  proc sameCrs*(a, b: CrsDef): bool =
    ## Whether the library finds the two systems equivalent.
    translate:
      let ctx = addr context()
      result = crsOf(ctx[], a).isEquivalentTo(crsOf(ctx[], b))

  proc coordVersions*(): tuple[proj, epsg: string] =
    ## The PROJ release and the EPSG dataset version compiled in.
    translate:
      result = (projVersion(), context().databaseMetadata("EPSG.VERSION"))

  proc catalogUnit(axis: Axis): CatalogUnit =
    case unitOf(axis)
    of suMetres: cuMetres
    of suUsFeet: cuFtUs
    of suFeet: cuFt
    else: cuOther

  func numberOf(code: string): int =
    ## The code's number; 0 for a code that is not one.
    try: parseInt(code)
    except ValueError: 0

  proc crsCatalogRows*(): seq[CrsRow] =
    ## Every projected and geographic (2D) system of the EPSG dataset, deprecated
    ## ones marked, sorted by code as text. The unit of each is read from the
    ## library (the first axis of the system itself, which the list does not
    ## give): about 0.4 s for the 6 000 systems, so it is for a job, made once and
    ## kept. A code that is not a number keeps its row with number 0. A system the library cannot make has the unit `cuOther` and no unit
    ## name. Raises `CoordError`.
    translate:
      let ctx = addr context()
      for info in ctx[].crsCatalog(deprecated = true):
        var row = CrsRow(code: info.id, number: numberOf(info.code), name: info.name,
          kind: if info.kind == ckProjected: rkProjected else: rkGeographic,
          deprecated: info.deprecated, areaName: info.areaName,
          projectionMethod: info.projectionMethod, hasArea: info.area.isSome)
        if info.area.isSome:
          let a = info.area.get
          row.west = a.west
          row.south = a.south
          row.east = a.east
          row.north = a.north
        try:
          let axes = ctx[].newCrs(info.id).axes
          if axes.len > 0:
            row.unit = catalogUnit(axes[0])
            row.unitName = axes[0].unitName
        except ProjError:
          discard # the row stays, its unit unknown
        result.add move(row)

  proc newPlacer*(src, dst: CrsDef; gridFolders: openArray[string] = []): Placer =
    ## A placer from `src` into `dst` that searches the existing `gridFolders`
    ## in order. When the systems are equivalent the placer leaves points as they are.
    var dirs: seq[string]
    for dir in gridFolders:
      if fs.dirExists(dir):
        dirs.add dir
    translate:
      let ctx = newProjContext(dirs)
      let a = crsOf(ctx, src)
      let b = crsOf(ctx, dst)
      result.report.source = labelOf(a, src)
      result.report.target = labelOf(b, dst)
      result.srcGeographic = result.report.source.geographic
      result.box = (Inf, Inf, -Inf, -Inf)
      if a.isEquivalentTo(b):
        result.report.sameSystem = true
      else:
        result.t = newTransformer(a, b)
        result.made = true

  func targetLabel*(p: Placer): CrsLabel {.inline, raises: [].} =
    ## The target system's name and axis units.
    p.report.target

  proc operationName(full: string): string =
    ## PROJ's name without its axis order and unit steps.
    var kept: seq[string]
    for step in full.split(" + "):
      if not (step.startsWith("axis order change") or step.startsWith("unit conversion")):
        kept.add step
    result = if kept.len > 0: kept.join(" + ") else: full

  proc learnOperations(p: var Placer) =
    if not p.opsKnown:
      for op in p.t.candidates:
        p.ops.add (operationName(op.name), op.ballpark, op.accuracy)
      p.usedOps = newSeq[bool](p.ops.len)
      p.opsKnown = true

  proc outOfRange(x, y: float): bool =
    ## A longitude or latitude no geographic system has.
    abs(y) > 90.0 or abs(x) > 360.0

  proc record(p: var Placer; u: int) =
    ## One transformed point that used candidate `u` (-2: one PROJ did not list).
    if u >= 0:
      p.usedOps[u] = true
      if p.ops[u].accuracy.isNone:
        inc p.report.unknownAccuracyPoints
    else:
      p.unknownOp = true
      inc p.report.unknownAccuracyPoints

  proc place*(p: var Placer; x, y: var openArray[float]; label: proc (i: int): string;
      tableLabel: proc (i: int): string; writtenCoordinates: proc (i: int): string = nil) =
    ## Transforms the points (`x[i]`, `y[i]`) in place: easting or longitude in
    ## x, northing or latitude in y. A point that cannot be transformed becomes
    ## NaN in both (never infinity); so does a point of a geographic source with a
    ## latitude outside -90..90 or a longitude outside -360..360. `label(i)` names
    ## point i of this call (a station); it is called only for a point that
    ## failed or went through a ballpark operation. `tableLabel` can give a fuller
    ## label for the table, or return an empty string to use the summary label.
    ## `writtenCoordinates` can supply the file's formatted X and Y for a flagged
    ## point when they differ from the placer input. May be called again for more
    ## points. Raises `CoordError`, and `ValueError`
    ## when `x` and `y` differ in length.
    if y.len != x.len:
      raise newException(ValueError, "place: x and y differ in length: " & $x.len &
        ", " & $y.len)
    inc p.report.points, x.len
    if not p.made or x.len == 0:
      return
    translate:
      p.learnOperations()
      p.inputX.setLen x.len
      p.inputY.setLen x.len
      p.used.setLen x.len
      for i in 0 ..< x.len:
        p.inputX[i] = x[i]
        p.inputY[i] = y[i]
        if p.srcGeographic and outOfRange(x[i], y[i]):
          x[i] = NaN
          y[i] = NaN
      let o = p.t.transform(x, y, p.used)
      inc p.report.outsideArea, o.outsideArea
      for i in 0 ..< x.len:
        template recordFlag(stations, inputs: untyped) =
          stations.add label(i)
          inputs.add FlaggedInput(x: p.inputX[i], y: p.inputY[i],
            label: (if tableLabel == nil: "" else: tableLabel(i)),
            writtenCoordinates: (if writtenCoordinates == nil: "" else: writtenCoordinates(i)))
        let u = int(p.used[i])
        if u == -1:
          x[i] = NaN
          y[i] = NaN
          inc p.report.failed
          recordFlag(p.report.failedStations, p.report.failedInput)
        else:
          let ballpark = u >= 0 and p.ops[u].ballpark
          p.record(u)
          if ballpark:
            inc p.report.ballpark
            recordFlag(p.report.ballparkStations, p.report.ballparkInput)
          elif u >= 0:
            p.haveBox = true
            p.box.west = min(p.box.west, p.inputX[i])
            p.box.east = max(p.box.east, p.inputX[i])
            p.box.south = min(p.box.south, p.inputY[i])
            p.box.north = max(p.box.north, p.inputY[i])

  proc place*(p: var Placer; x, y: var openArray[float]; label: proc (i: int): string) =
    ## Places points in place and uses `label` for both the summary and the table.
    p.place(x, y, label, nil)

  proc finish*(p: var Placer): CoordReport =
    ## The report of every point placed so far, with up to three more accurate
    ## operations that need grid files that are missing, searched for in the area
    ## of the points that went through an ordinary (not ballpark) operation.
    ## The report holds the original coordinates for flagged points.
    ## Raises `CoordError`.
    result = p.report
    if not p.made:
      return
    translate:
      for i, used in p.usedOps:
        if used:
          let op = p.ops[i]
          if op.name notin result.operations:
            result.operations.add op.name
          if op.accuracy.isSome and
              (result.worstAccuracy.isNone or op.accuracy.get > result.worstAccuracy.get):
            result.worstAccuracy = op.accuracy
      if p.unknownOp:
        result.operations.add UnlistedOperation
      if not p.haveBox:
        result.noSearch = result.points > 0
        return
      let b = p.box
      var ways: seq[BetterWay]
      var seen: seq[string]
      for op in p.t.betterIn([b.west, b.east, b.west, b.east],
          [b.south, b.south, b.north, b.north]):
        if op.accuracy.isNone or (result.worstAccuracy.isSome and
            op.accuracy.get >= result.worstAccuracy.get):
          continue
        var way = BetterWay(accuracy: op.accuracy)
        var key = ""
        for g in op.grids:
          if not g.available:
            way.grids.add MissingGrid(name: g.name, url: g.url, packageName: g.packageName,
              openLicense: g.openLicense)
            key.add g.name & "|"
        if way.grids.len > 0 and key notin seen:
          seen.add key
          ways.add way
      ways.sort(proc (a, b: BetterWay): int = cmp(a.accuracy.get, b.accuracy.get))
      result.better = ways[0 ..< min(ways.len, 3)]
      result.betterLeftOut = ways.len - result.better.len

  proc coordsCheck*(gridFolders: openArray[string] = []): CoordsCheck =
    ## Shows the library works: the PROJ version, the EPSG dataset's version, and
    ## WGS 84 (EPSG:4326) at longitude -99, latitude 0 as UTM 14N (EPSG:32614),
    ## which is easting 500000 and northing 0. Supply existing `gridFolders` in search order.
    ## Raises `CoordError` when the library fails, which includes a SQLite
    ## that does not suit it (thread-unsafe, or older than 3.11).
    translate:
      let ctx = newProjContext(gridFolders)
      let t = ctx.newTransformer("EPSG:4326", "EPSG:32614")
      let p = t.transform(Coord(x: -99.0, y: 0.0))
      result = CoordsCheck(projVersion: projVersion(),
        epsgVersion: ctx.databaseMetadata("EPSG.VERSION"), easting: p.x, northing: p.y)
else:
  type Placer* = object
    ## Stands in where the build has no coordinate library.

  proc crsFacts*(def: CrsDef): CrsLabel =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc crsWkt*(def: CrsDef): string =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc initSurveyGrid*(def: CrsDef; points: openArray[LonLat]): GridDef =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc sameCrs*(a, b: CrsDef): bool =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc coordVersions*(): tuple[proj, epsg: string] =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc crsCatalogRows*(): seq[CrsRow] =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc newPlacer*(src, dst: CrsDef; gridFolders: openArray[string] = []): Placer =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  func targetLabel*(p: Placer): CrsLabel {.inline, raises: [].} =
    ## Returns an empty label in a build with no coordinate library.
    CrsLabel()

  proc place*(p: var Placer; x, y: var openArray[float]; label: proc (i: int): string) =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc place*(p: var Placer; x, y: var openArray[float]; label: proc (i: int): string;
      tableLabel: proc (i: int): string; writtenCoordinates: proc (i: int): string = nil) =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc finish*(p: var Placer): CoordReport =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc coordsCheck*(gridFolders: openArray[string] = []): CoordsCheck =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, "this build has no coordinate library")

proc coordsSelfCheck*(): string =
  ## One line that shows the library works: `coordsCheck`'s findings in words.
  ## Raises `CoordError` as `coordsCheck` does.
  let c = coordsCheck()
  result = "PROJ " & c.projVersion & ", EPSG dataset " & c.epsgVersion &
    ", EPSG:4326 -> EPSG:32614 at (-99, 0): " &
    formatFloat(c.easting, ffDecimal, 3) & " " & formatFloat(c.northing, ffDecimal, 3)
