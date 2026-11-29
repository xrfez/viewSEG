## The coordinate library's seam: the one module that imports nimProjStatic (PROJ
## and the EPSG database, compiled in). No library type is exported from here.
##
## The library is in Linux builds made with gcc and in Windows builds made with zig
## (`nim winRelease`). A Linux build made with zig has none, because the library's
## C++ parts are built against another C++ runtime. `-d:noCoords` leaves it out
## anywhere. Other builds get the stub: `HaveCoords` is false and every proc raises
## `CoordError`.
##
## **For job threads only, never the UI thread.** Each thread that calls in here
## has a library context of its own (a context belongs to the thread that made
## it), made on first use with the grid folders `setGridFolders` last gave, made
## again when they changed, and freed when the thread ends. A `Placer` belongs to
## the thread that made it and lives inside one job: it is not kept across jobs,
## so a grid file put into a grid folder is used by the next one.
##
## Coordinates go in and come out as x = easting or longitude, y = northing or
## latitude, in the system's own unit (degrees for a geographic system), whatever
## axis order the system defines itself.
##
## It uses the SQLite compiled in `core/store/sqlite` (`-d:nimProjStaticExternalSqlite`,
## set in config.nims), so this module imports `store/db`: a program that links the
## coordinate library always links that SQLite too, once.

import std/[locks, options, strutils]
import ./coordreport

const HaveCoords* = not defined(noCoords) and
  ((defined(linux) and not defined(zigcc)) or (defined(windows) and defined(zigcc)))
  ## Whether this build has the coordinate library.

type CoordError* = object of CatchableError
  ## The coordinate library failed, or this build has none.

const NoLibrary = "this build has no coordinate library"

when HaveCoords:
  import std/math
  import nimProjStatic
  {.push warning[UnusedImport]: off.}
  import ./store/db # not used here: it brings the SQLite the library runs on
  {.pop.}

  type
    ThreadContext = object
      ctx: ProjContext
      generation: int
      hooked: bool

    Placer* = object
      ## Places points from one system into another. Made, used and finished on
      ## one thread, inside one job.
      t: Transformer
      made: bool ## `t` is a transformer (not when the systems are the same)
      report: CoordReport
      ops: seq[tuple[name: string, ballpark: bool, accuracy: Option[float]]]
      usedOps: seq[bool] ## by candidate index: used by a point
      opsKnown: bool
      box: tuple[west, south, east, north: float]
      inputX, inputY: seq[float]
      used: seq[int16]

  var
    folderLock: Lock
    folders: seq[string]
    generation: int

  folderLock.initLock()

  var tls {.threadvar.}: ThreadContext

  template translate(body: untyped) =
    ## The library's failures, in its words, as `CoordError`.
    try:
      body
    except ProjError as e:
      raise newException(CoordError, "the coordinate library failed: " & e.msg)
    except ValueError as e:
      raise newException(CoordError, "the coordinate library failed: " & e.msg)

  proc freeContext() {.gcsafe.} =
    tls.ctx = default(ProjContext)
    tls.generation = 0

  proc context(): var ProjContext =
    ## This thread's context, made when missing or when the grid folders changed.
    var dirs: seq[string]
    var gen = 0
    {.cast(gcsafe).}:
      withLock folderLock:
        dirs = folders
        gen = generation
    if tls.ctx.isNil or tls.generation != gen:
      translate:
        tls.ctx = newProjContext(dirs)
      tls.generation = gen
      if not tls.hooked:
        tls.hooked = true
        onThreadDestruction(freeContext)
    return tls.ctx

  proc setGridFolders*(dirs: seq[string]) =
    ## The folders searched for grid files, in order. Callable from any thread;
    ## each job thread makes its context again at its next use when they changed.
    {.cast(gcsafe).}:
      withLock folderLock:
        if dirs != folders:
          folders = dirs
          inc generation

  proc crsOf(ctx: ProjContext; def: CrsDef): Crs =
    let text = if def.code.len > 0: def.code else: def.wkt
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

  proc labelOf(c: Crs): CrsLabel =
    let axes = c.axes
    result = CrsLabel(id: c.id, name: c.name)
    if axes.len > 0:
      result.unit = unitOf(axes[0])
      result.unitName = axes[0].unitName
      result.geographic = axes[0].angular

  proc crsFacts*(def: CrsDef): CrsLabel =
    ## The system's name, code, unit (from its first axis: metres, feet, US
    ## survey feet, degrees; any other unit is `suNotGiven` with `unitName`
    ## kept) and whether it is geographic.
    translate:
      result = labelOf(crsOf(context(), def))

  proc crsWkt*(def: CrsDef): string =
    ## The system as WKT2 on one line.
    translate:
      result = crsOf(context(), def).toWkt(multiline = false)

  proc sameCrs*(a, b: CrsDef): bool =
    ## Whether the library finds the two systems equivalent.
    translate:
      let ctx = addr context()
      result = crsOf(ctx[], a).isEquivalentTo(crsOf(ctx[], b))

  proc coordVersions*(): tuple[proj, epsg: string] =
    ## The PROJ release and the EPSG dataset version compiled in.
    translate:
      result = (projVersion(), context().databaseMetadata("EPSG.VERSION"))

  proc newPlacer*(src, dst: CrsDef): Placer =
    ## A placer from `src` into `dst`. When they are the same system nothing is
    ## transformed and the report says so.
    translate:
      let ctx = addr context() # one context for both: a folder change cannot split them
      let a = crsOf(ctx[], src)
      let b = crsOf(ctx[], dst)
      result.report.source = labelOf(a)
      result.report.target = labelOf(b)
      result.box = (Inf, Inf, -Inf, -Inf)
      if a.isEquivalentTo(b):
        result.report.sameSystem = true
      else:
        result.t = newTransformer(a, b)
        result.made = true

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

  proc place*(p: var Placer; x, y: var openArray[float]; labels: openArray[string]) =
    ## Transforms the points (`x[i]`, `y[i]`) in place: easting or longitude in
    ## x, northing or latitude in y. A point that cannot be transformed becomes
    ## NaN in both (never infinity). `labels[i]` names point i (a station) in the
    ## report. May be called again for more points; `finish` reports them all.
    ## Raises `CoordError`.
    if labels.len != x.len or y.len != x.len:
      raise newException(ValueError, "place: x, y and labels differ in length")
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
      let o = p.t.transform(x, y, p.used)
      inc p.report.outsideArea, o.outsideArea
      for i in 0 ..< x.len:
        let u = int(p.used[i])
        if u == -1:
          x[i] = NaN
          y[i] = NaN
          inc p.report.failed
          p.report.failedStations.add labels[i]
        else:
          if u >= 0:
            p.usedOps[u] = true
            if p.ops[u].ballpark:
              inc p.report.ballpark
              p.report.ballparkStations.add labels[i]
          else:
            p.report.worstAccuracy = none(float) # an operation of no known accuracy
          p.box.west = min(p.box.west, p.inputX[i])
          p.box.east = max(p.box.east, p.inputX[i])
          p.box.south = min(p.box.south, p.inputY[i])
          p.box.north = max(p.box.north, p.inputY[i])

  proc finish*(p: var Placer): CoordReport =
    ## The report of every point placed so far, with what a better operation
    ## would be and the grid files it needs that are missing, for the area the
    ## points cover. Raises `CoordError`.
    result = p.report
    if not p.made:
      return
    translate:
      var unknown = false
      for i, used in p.usedOps:
        if used:
          let op = p.ops[i]
          if op.name notin result.operations:
            result.operations.add op.name
          if op.accuracy.isNone:
            unknown = true
          elif result.worstAccuracy.isNone or op.accuracy.get > result.worstAccuracy.get:
            result.worstAccuracy = op.accuracy
      if unknown:
        result.worstAccuracy = none(float)
      if p.box.west <= p.box.east:
        let b = p.box
        let better = p.t.betterIn([b.west, b.east, b.west, b.east],
          [b.south, b.south, b.north, b.north])
        for g in missingGrids(better):
          var m = MissingGrid(name: g.name, url: g.url, packageName: g.packageName,
            openLicense: g.openLicense)
          for op in better:
            for need in op.grids:
              if need.name == g.name and op.accuracy.isSome and
                  (m.accuracy.isNone or op.accuracy.get < m.accuracy.get):
                m.accuracy = op.accuracy
          result.missingGrids.add m
          if m.accuracy.isSome and
              (result.betterAccuracy.isNone or m.accuracy.get < result.betterAccuracy.get):
            result.betterAccuracy = m.accuracy

  proc coordsSelfCheck*(): string =
    ## One line that shows the library works: the PROJ version, the EPSG
    ## dataset's version, and WGS 84 (EPSG:4326) at longitude -99, latitude 0
    ## as UTM 14N (EPSG:32614), which is easting 500000 and northing 0.
    ## Raises `CoordError` when the library fails, which includes a SQLite
    ## that does not suit it (thread-unsafe, or older than 3.11).
    try:
      let ctx = newProjContext()
      let t = ctx.newTransformer("EPSG:4326", "EPSG:32614")
      let p = t.transform(Coord(x: -99.0, y: 0.0))
      result = "PROJ " & projVersion() & ", EPSG dataset " &
        ctx.databaseMetadata("EPSG.VERSION") & ", EPSG:4326 -> EPSG:32614 at (-99, 0): " &
        formatFloat(p.x, ffDecimal, 3) & " " & formatFloat(p.y, ffDecimal, 3)
    except ProjError as e:
      raise newException(CoordError, "the coordinate library failed: " & e.msg)
else:
  type Placer* = object
    ## Stands in where the build has no coordinate library.

  proc setGridFolders*(dirs: seq[string]) =
    ## Does nothing: this build has no coordinate library.
    discard

  proc crsFacts*(def: CrsDef): CrsLabel =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc crsWkt*(def: CrsDef): string =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc sameCrs*(a, b: CrsDef): bool =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc coordVersions*(): tuple[proj, epsg: string] =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc newPlacer*(src, dst: CrsDef): Placer =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc place*(p: var Placer; x, y: var openArray[float]; labels: openArray[string]) =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc finish*(p: var Placer): CoordReport =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)

  proc coordsSelfCheck*(): string =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, NoLibrary)
