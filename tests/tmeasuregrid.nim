## Measures a local transverse Mercator against PROJ, including geodesic lengths.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail with the leading forward coefficient changed for the projection,
## geodesic distances and convergence, and with the leading inverse coefficient
## changed for the round trip. The array check fails if an ordinate is changed.
## The extent, series limits and invalid-input checks fail with their checks removed.

import std/[assertions, math]
when defined(release):
  import std/[monotimes, times]
import nimProjStatic
from nimProjStatic/private/abi import PJ, PJ_COORD, proj_create, proj_destroy, proj_errno
import viewSEG/core/[mapview, measuregrid]
from viewSEG/core/store/sqlite import nil

type ProjFactors {.importc: "PJ_FACTORS", header: "proj.h", bycopy, completeStruct.} = object
  meridional_scale, parallel_scale, areal_scale, angular_distortion,
    meridian_parallel_angle, meridian_convergence, tissot_semimajor, tissot_semiminor,
    dx_dlam, dx_dphi, dy_dlam, dy_dphi: cdouble

proc proj_factors(p: ptr PJ; lp: PJ_COORD): ProjFactors {.importc, cdecl, header: "proj.h".}
proc proj_lp_dist(p: ptr PJ; a, b: PJ_COORD): cdouble {.importc, cdecl, header: "proj.h".}

static:
  doAssert sizeof(ProjFactors) == 12 * sizeof(cdouble)
  doAssert offsetOf(ProjFactors, meridian_convergence) == 5 * sizeof(cdouble)

const
  Meridian = -96.2
  Wgs84 = (a: 6378137.0, invF: 298.257223563)
  Grs80 = (a: 6378137.0, invF: 298.257222101)
  Clarke1866 = (a: 6378206.4, invF: 294.9786982138982)

func radians(p: LonLat): PJ_COORD =
  result.v = [degToRad(p.lon), degToRad(p.lat), 0.0, 0.0]

proc ellipsoid(a, invF: float64): string =
  "+a=" & $a & " +rf=" & $invF

proc projection(latitude, a, invF: float64): string =
  "+proj=tmerc +algo=poder_engsager +lon_0=" & $Meridian & " +lat_0=" & $latitude &
    " +k_0=1 +x_0=0 +y_0=0 +units=m " & ellipsoid(a, invF)

proc reference(ctx: ProjContext; latitude, a, invF: float64): Transformer =
  let geographic = ctx.newCrs("+proj=longlat " & ellipsoid(a, invF) & " +type=crs")
  let projected = ctx.newCrs(projection(latitude, a, invF) & " +type=crs")
  result = newTransformer(ctx, geographic.toWkt(), projected.toWkt())

proc referenceLonLat(t: Transformer; x, y: float64): LonLat =
  let p = t.inverse(Coord(x: x, y: y))
  result = LonLat(lon: p.x, lat: p.y)

proc lattice() =
  let ctx = newProjContext()
  var maxGrid, maxRoundTrip, maxConvergence = 0.0
  for (a, invF) in [Wgs84, Grs80, Clarke1866]:
    for latitude in [0.0, 32.0, 62.0, -45.0]:
      let g = initMeasureGrid(initGridDef(Meridian, latitude, a, invF))
      let t = reference(ctx, latitude, a, invF)
      let p = proj_create(nil, projection(latitude, a, invF).cstring)
      doAssert p != nil, "PROJ transverse Mercator"
      defer: proj_destroy(p)
      for i in -12..12:
        for j in -12..12:
          let x = float64(i) * 25_000.0
          let y = float64(j) * 25_000.0
          let ll = referenceLonLat(t, x, y)
          let xy = toGrid(g, ll)
          let back = toLonLat(g, xy)
          let expected = proj_factors(p, radians(ll))
          doAssert proj_errno(p) == 0, "PROJ convergence"
          let gridError = hypot(xy.x - x, xy.y - y)
          let roundTrip = max(abs(back.lon - ll.lon), abs(back.lat - ll.lat))
          let angleError = abs(convergence(g, ll) - radToDeg(expected.meridian_convergence))
          doAssert gridError < 0.0001, "PROJ lattice error (m) " & $gridError
          doAssert abs(back.lon - ll.lon) < 1e-10 and abs(back.lat - ll.lat) < 1e-10,
            "round-trip error (degrees) " & $roundTrip
          doAssert angleError < 1e-7, "convergence error (degrees) " & $angleError
          maxGrid = max(maxGrid, gridError)
          maxRoundTrip = max(maxRoundTrip, roundTrip)
          maxConvergence = max(maxConvergence, angleError)
  echo "Maximum error vs PROJ (m) ", maxGrid, ", round trip (degrees) ", maxRoundTrip,
    ", convergence (degrees) ", maxConvergence

proc geodesicLengths() =
  let ctx = newProjContext()
  let (a, invF) = Wgs84
  let g = initMeasureGrid(initGridDef(Meridian, 32.0, a, invF))
  let t = reference(ctx, 32.0, a, invF)
  let p = proj_create(nil, projection(32.0, a, invF).cstring)
  doAssert p != nil, "PROJ ellipsoid for geodesics"
  defer: proj_destroy(p)

  proc excess(x1, y1, x2, y2: float64): float64 =
    let first = referenceLonLat(t, x1, y1)
    let last = referenceLonLat(t, x2, y2)
    let aGrid = toGrid(g, first)
    let bGrid = toGrid(g, last)
    result = hypot(bGrid.x - aGrid.x, bGrid.y - aGrid.y) -
      proj_lp_dist(p, radians(first), radians(last))

  for (width, acrossPpm, edgeMetres) in
      [(5_000.0, 0.03, 0.0006), (50_000.0, 2.6, 0.026), (500_000.0, 257.0, 2.34)]:
    let edge = width / 2.0
    let across = excess(-edge, 0.0, edge, 0.0)
    var edgeError = 0.0
    for middle in [1_500.0 - edge, 0.0, edge - 1_500.0]:
      edgeError = max(edgeError, abs(excess(edge, middle - 1_500.0, edge, middle + 1_500.0)))
    doAssert abs(across) <= acrossPpm * width / 1e6, "geodesic width error (m) " & $across
    doAssert edgeError <= edgeMetres, "geodesic edge offset error (m) " & $edgeError
    echo width / 1_000.0, " km width (m) ", across, ", 3 km edge offset (m) ", edgeError

proc beyondSurveyExtent() =
  block widerLongitude:
    let ctx = newProjContext()
    let t = reference(ctx, 32.0, Wgs84.a, Wgs84.invF)
    let g = initMeasureGrid(initGridDef(Meridian, 32.0, Wgs84.a, Wgs84.invF))
    let ll = LonLat(lon: Meridian + 45.0, lat: 32.0)
    let expected = t.transform(Coord(x: ll.lon, y: ll.lat))
    let actual = toGrid(g, ll)
    let error = hypot(actual.x - expected.x, actual.y - expected.y)
    doAssert error < 0.0001, "wide longitude error (m) " & $error

  block largerFlattening:
    const inverseFlattening = 5.0
    let g = initMeasureGrid(initGridDef(Meridian, 0.0, Wgs84.a, inverseFlattening))
    let p = proj_create(nil, projection(0.0, Wgs84.a, inverseFlattening).cstring)
    doAssert p != nil, "PROJ ellipsoid with larger flattening"
    defer: proj_destroy(p)
    let ll = LonLat(lon: Meridian, lat: 70.0)
    let expected = proj_lp_dist(p, radians(LonLat(lon: Meridian)), radians(ll))
    let actual = toGrid(g, ll).y
    let error = abs(actual - expected)
    # This artificial ellipsoid exercises the fallback outside the survey accuracy range.
    doAssert error < 3.0, "ellipsoid with larger flattening error (m) " & $error

proc arrays() =
  let g = initMeasureGrid(initGridDef(Meridian, 32.0, Wgs84.a, Wgs84.invF))
  let lons = [Meridian, -95.7, -97.1, NaN, -97.0]
  let lats = [32.0, 31.8, 33.6, 34.0, NaN]
  let batch = placeOnGrid(g, lons, lats)
  doAssert batch.len == lons.len, "array result has one point per input"
  for i, p in batch:
    let single = toGrid(g, LonLat(lon: lons[i], lat: lats[i]))
    doAssert cast[uint64](p.x) == cast[uint64](single.x) and
      cast[uint64](p.y) == cast[uint64](single.y), "array differs from single point"
  doAssert placeOnGrid(g, [], []).len == 0, "empty arrays"
  doAssertRaises(ValueError):
    discard placeOnGrid(g, [], lats)

proc surveyExtent() =
  let points = [LonLat(lon: 179.81, lat: 31.92), LonLat(lon: -179.75, lat: 32.152),
    LonLat(lon: 179.9, lat: 31.94)]
  let d = centredOn(points, Grs80.a, Grs80.invF)
  doAssert d.origin == LonLat(lon: -179.97, lat: 32.04), "extent crosses the antimeridian"
  doAssert d.semiMajorAxis == Grs80.a and d.inverseFlattening == Grs80.invF
  let g = initMeasureGrid(d)
  let west = toGrid(g, points[0])
  let east = toGrid(g, points[1])
  doAssert west.x < 0.0 and east.x > 0.0 and east.x - west.x < 50_000.0,
    "grid positions stay close across the antimeridian"
  doAssert abs(toLonLat(g, west).lon - points[0].lon) < 1e-10,
    "inverse longitude wraps at the antimeridian"
  let wide = [LonLat(lon: 0.0), LonLat(lon: 160.0), LonLat(lon: -170.0)]
  doAssert centredOn(wide, Wgs84.a, Wgs84.invF).origin.lon == 95.0, "shortest longitude arc"
  let sphere = initMeasureGrid(initGridDef(0.0, 0.0, Wgs84.a, 0.0))
  doAssert abs(toGrid(sphere, LonLat(lat: 31.0)).y - Wgs84.a * degToRad(31.0)) < 1e-8,
    "a sphere is a valid ellipsoid"

proc invalidInputs() =
  block definitions:
    for (axis, invF) in [(0.0, Wgs84.invF), (Inf, Wgs84.invF), (NaN, Wgs84.invF),
        (Wgs84.a, 1.0), (Wgs84.a, Inf), (Wgs84.a, NaN)]:
      doAssertRaises(ValueError):
        discard initGridDef(0.0, 0.0, axis, invF)
    doAssertRaises(ValueError):
      discard initGridDef(0.0, NaN, Wgs84.a, Wgs84.invF)
    doAssertRaises(ValueError):
      discard initGridDef(0.0, 90.0, Wgs84.a, Wgs84.invF)
    doAssertRaises(ValueError):
      discard initGridDef(Inf, 0.0, Wgs84.a, Wgs84.invF)
    doAssertRaises(ValueError):
      discard centredOn([], Wgs84.a, Wgs84.invF)
    for invalid in [LonLat(lon: NaN, lat: 1.0), LonLat(lon: 1.0, lat: 91.0)]:
      doAssertRaises(ValueError):
        discard centredOn([LonLat(lon: 0.0, lat: 0.0), invalid], Wgs84.a, Wgs84.invF)

  block forwardDomain:
    let g = initMeasureGrid(initGridDef(0.0, 0.0, Wgs84.a, Wgs84.invF))
    for p in [LonLat(lat: 90.0), LonLat(lat: -90.0), LonLat(lon: 90.0, lat: 32.0),
        LonLat(lon: -90.0), LonLat(lon: 89.0), LonLat(lon: Inf), LonLat(lon: NaN),
        LonLat(lat: NaN)]:
      let xy = toGrid(g, p)
      doAssert xy.x.isNaN and xy.y.isNaN, "invalid forward position " & $p
      doAssert convergence(g, p).isNaN, "invalid convergence position " & $p

  block inverseDomain:
    let g = initMeasureGrid(initGridDef(0.0, 0.0, Wgs84.a, Wgs84.invF))
    for p in [MapPoint(y: 20_000_000.0), MapPoint(x: 20_000_000.0),
        MapPoint(x: NaN), MapPoint(y: NaN), MapPoint(x: Inf)]:
      let ll = toLonLat(g, p)
      doAssert ll.lon.isNaN and ll.lat.isNaN, "invalid inverse position " & $p

when defined(release):
  proc measurePlacement() =
    const Count = 1_000_000
    let g = initMeasureGrid(initGridDef(Meridian, 32.0, Wgs84.a, Wgs84.invF))
    var lons = newSeq[float64](Count)
    var lats = newSeq[float64](Count)
    for i in 0..<Count:
      lons[i] = Meridian - 3.0 + float64(i mod 1_000) * 0.006
      lats[i] = 29.3 + float64(i div 1_000) * 0.0054
    let cpuStart = cpuTime()
    let start = getMonoTime()
    let points = placeOnGrid(g, lons, lats)
    let elapsed = (getMonoTime() - start).inNanoseconds
    let cpuElapsed = cpuTime() - cpuStart
    doAssert points.len == Count and points[^1].x > 0.0
    echo "Placed one million points in ", float64(elapsed) / 1e6, " ms elapsed, ",
      cpuElapsed * 1e3, " ms CPU"

proc main*() =
  lattice()
  geodesicLengths()
  beyondSurveyExtent()
  arrays()
  surveyExtent()
  invalidInputs()
  when defined(release):
    measurePlacement()

when isMainModule:
  main()
