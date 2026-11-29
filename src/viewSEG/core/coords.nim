## The coordinate library's seam: the one module that imports nimProjStatic (PROJ
## and the EPSG database, compiled in). No library type is exported from here.
##
## The library is in Linux builds made with gcc and in Windows builds made with zig
## (`nim winRelease`). A Linux build made with zig has none, because the library's
## C++ parts are built against another C++ runtime. `-d:noCoords` leaves it out
## anywhere. Other builds get the stub: `HaveCoords` is false and every proc raises
## `CoordError`.
##
## It uses the SQLite compiled in `core/store/sqlite` (`-d:nimProjStaticExternalSqlite`,
## set in config.nims), so this module imports `store/db`: a program that links the
## coordinate library always links that SQLite too, once.

const HaveCoords* = not defined(noCoords) and
  ((defined(linux) and not defined(zigcc)) or (defined(windows) and defined(zigcc)))
  ## Whether this build has the coordinate library.

type CoordError* = object of CatchableError
  ## The coordinate library failed, or this build has none.

when HaveCoords:
  import std/strutils
  import nimProjStatic
  {.push warning[UnusedImport]: off.}
  import ./store/db # not used here: it brings the SQLite the library runs on
  {.pop.}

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
  proc coordsSelfCheck*(): string =
    ## Raises `CoordError`: this build has no coordinate library.
    raise newException(CoordError, "this build has no coordinate library")
