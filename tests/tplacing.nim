## Placing one survey file's points: the counts of several parts of a file merge into
## one report, a point that fails is NaN and named by its station, a ballpark point is
## named, a P1 file with latitude and longitude only is projected into the target's
## unit while one with grid coordinates leaves its lat/long-only records alone, no
## target and the same system change no coordinate bit and say so, a file's unit
## against its system's is noted, and a missing grid file is named. Every case runs
## on a worker thread, as the service is for job threads.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail: with the no-datum refusal still saying "choose the file's coordinate
## system before loading it", angles found that sentence instead of the Files button.
## With a header-stated projected system still ending "choose its datum", angles found
## that offer.
## With the count of records without coordinates left out, the P1
## case failed; with the results not written back into the points, the chunk case
## found its failed point not NaN; with the unit comparison turned round, the unit
## conflict was not noted. Before the P1 table read the raw angular fields,
## its grads row showed 15.075 and 51.075 decimal degrees. Appending the
## formatted table with two sequence adds allocated over 4,096 new strings.
## Without either P1 angular fallback check, incomplete grads fields became
## written coordinates. With the summary fallback forced, a written station
## name disappeared. Without the consumed-table check, another copy's empty
## table was taken again.
## With the grid step omitted, geographic placement returned degrees. With grid reuse
## disabled, the second file lost its far-point warning. Dropping the coordinate guards
## admitted missing coordinates, changed the P1 centre or attempted to centre an empty grid.
## Removing the 180 km limit warned about local points. Dropping either warning lost its
## count, and dropping the ellipsoid refusal exposed a generic grid-definition error.

import std/[assertions, importutils, math, options, streams, strutils]
import parseSEG
import parseSEG/common/diagnostics
from processSEG/qc/fold import FoldOptions, addFold, binned, initFoldMap, offsetClass
from processSEG/qc/geometry import checkGeometry
from processSEG/stack/binning import binOf, lineBinning
import processSEG/survey/measuregrid
import ../src/viewSEG/core/[coords, coordreport, join, mapview, surveycrs, surveyunit]

proc onWorker(body: proc () {.nimcall.}) =
  var th: Thread[proc () {.nimcall.}]
  createThread(th, proc (b: proc () {.nimcall.}) {.thread.} =
    {.cast(gcsafe).}:
      b(), body)
  joinThread(th) # an uncaught failure in the thread ends the program

func src(code: string; origin = coHeader; unit = ""): Option[SourceCrs] =
  some(SourceCrs(def: CrsDef(code: code, unit: unit), origin: origin))

func tgt(code: string; unit = ""): Option[CrsDef] =
  some(CrsDef(code: code, unit: unit))

func near(a, b, tol: float): bool =
  abs(a - b) <= tol

func spsPoint(line, point: string; x, y: float): SpsPoint =
  result = initSpsPoint()
  result.lineName = line
  result.pointName = point
  result.easting = x
  result.northing = y

func spsPart(points: varargs[SpsPoint]): SpsFile =
  result.points = @points

func p1Record(line, point: string; lon, lat, e, n: float): P1Record =
  result = initP1Record()
  result.lineName = line
  result.pointName = point
  result.longitude = lon
  result.latitude = lat
  result.easting = e
  result.northing = n

func p1Of(records: varargs[P1Record]): P1File =
  result.files = @[PLogicalFile(format: pfP1, records: @records)]

proc chunks() =
  var p = newPlacing(FilePlace(source: src("EPSG:4267"), target: tgt("EPSG:4269"),
    name: "a.sps"))
  var a = spsPart(spsPoint("1", "1", -99.0, 30.0), spsPoint("1", "2", -98.9, 30.1),
    spsPoint("10", "3", 10.0, 50.0)) # the last lies in Europe: a ballpark
  var b = spsPart(spsPoint("2", "1", -98.8, 30.2), spsPoint("2001", "102", -99.0, 95.0),
    spsPoint("2", "9", NaN, NaN))
  p.place(a)
  p.place(b)
  let r = p.finish()
  doAssert r.points == 5 and r.failed == 1 and r.ballpark == 1, $r
  doAssert r.withoutCoordinates == 1, $r.withoutCoordinates
  doAssert r.failedStations == @["2001/102"], $r.failedStations
  doAssert r.ballparkStations == @["10/3"], $r.ballparkStations
  doAssert b.points[1].easting.isNaN and b.points[1].northing.isNaN
  doAssert b.points[2].easting.isNaN
  doAssert not a.points[0].easting.isNaN and near(a.points[0].easting, -99.0, 0.01)
  doAssert r.sourceFromHeader and r.target.id == "EPSG:4269", $r

proc latLonP1() =
  var p = newPlacing(FilePlace(source: src("EPSG:4267"), target: tgt("EPSG:32040"),
    latLon: true, name: "land.p1"))
  var f = p1Of(
    p1Record("L1", "1", -96.0, 28.5, NaN, NaN),
    p1Record("L1", "2", -99.0, 27.833333333333333, NaN, NaN),
    p1Record("L1", "3", NaN, NaN, NaN, NaN))
  p.place(f)
  let r = p.finish()
  let rs = f.files[0].records
  doAssert near(rs[0].easting, 2_963_503.91, 0.01) and near(rs[0].northing, 254_759.80, 0.01),
    $rs[0].easting & " " & $rs[0].northing
  doAssert near(rs[1].easting, 2_000_000.0, 0.01) and near(rs[1].northing, 0.0, 0.01),
    $rs[1].easting & " " & $rs[1].northing
  doAssert rs[2].easting.isNaN and rs[2].northing.isNaN
  doAssert r.points == 2 and r.withoutCoordinates == 1 and r.failed == 0, $r
  doAssert r.placedUnit == suUsFeet, $r.placedUnit
  # the geographic fields stay as they were read
  doAssert rs[0].longitude == -96.0 and rs[0].latitude == 28.5

proc p1FlaggedAngles() =
  for unit in [auGrads, auDms]:
    var station = p1Record("L1", "1", 16.75 * 0.9, 56.75 * 0.9, NaN, NaN)
    let row = if unit == auGrads: "L1/1 | ballpark | 16.75 | 56.75 (grads)"
              else: "L1/1 | ballpark | 015 04 30.0 E | 51 04 30.0 N (DMS)"
    station.angleUnit = unit
    let data = newStringStream("H0100 Test\n" & station.encodeP1 & "\n")
    defer: data.close()
    var f = readP1(data, opts = P1Options(angleUnit: unit))
    doAssert f.files.len == 1 and f.files[0].records.len == 1, $f
    var p = newPlacing(FilePlace(source: src("EPSG:4267"), target: tgt("EPSG:26914"),
      latLon: true, name: "angles.p1"))
    p.place(f)
    var r = p.finish()
    r.buildFlaggedStationTable("angles.p1")
    var words: seq[string] = @[]
    words.moveFlaggedStationWords(r)
    doAssert words.join("\n").endsWith(row), $words

proc p1IncompleteFlaggedAngles() =
  for fieldStart in [26, 35]:
    var station = p1Record("L1", "1", 15.075, 51.075, NaN, NaN)
    station.angleUnit = auGrads
    station.raw = station.encodeP1
    # Keep the parsed coordinates, with one unusable field on the card.
    station.raw[fieldStart] = '?'
    var f = p1Of(station)
    var p = newPlacing(FilePlace(source: src("EPSG:4267"), target: tgt("EPSG:26914"),
      latLon: true, name: "angles.p1"))
    p.place(f)
    var r = p.finish()
    r.buildFlaggedStationTable("angles.p1")
    var words: seq[string] = @[]
    words.moveFlaggedStationWords(r)
    let row = "L1/1 | ballpark | " & $station.longitude & " | " & $station.latitude
    doAssert words.len == 3 and words[^1] == row,
      "Incomplete P1 angular fields should use the parsed coordinates: " & $words

proc flagSummary() =
  let r = CoordReport(points: 2, failed: 2, failedStations: @["line/point", "/"],
    failedInput: @[FlaggedInput(), FlaggedInput(label: "2050/2")])
  let summary = mapImportFlagWords(r, "points.s")
  doAssert "stations line/point, 2050/2." in summary,
    "Short summary chose the wrong station labels: " & summary

proc consumedFlaggedTable() =
  privateAccess(CoordReport)
  var r = CoordReport(ballparkStations: @["2050/1"],
    ballparkInput: @[FlaggedInput(x: 16.75, y: 56.75)])
  r.buildFlaggedStationTable("points.s")
  var other = r
  let shared = other.flaggedStationTable
  var words: seq[string] = @[]
  words.moveFlaggedStationWords(r)
  doAssert words.len == 3 and shared[].len == 0
  words.moveFlaggedStationWords(other)
  doAssert words.len == 3 and other.flaggedStationTable == shared,
    "Consuming an already empty shared table changed its report"

when defined(nimAllocStats):
  proc allocs(): int =
    cast[tuple[allocs, deallocs: int]](getAllocStats()).allocs

  proc appendFlaggedRows() =
    const Rows = 4_096
    var r: CoordReport
    for i in 1..Rows:
      r.ballparkStations.add "2050/" & $i
      r.ballparkInput.add FlaggedInput(x: 16.75, y: 56.75)
    r.buildFlaggedStationTable("points.s")
    var other = r
    var words = @["On the map."]
    let before = allocs()
    words.moveFlaggedStationWords(r)
    let added = allocs() - before
    doAssert added <= 16, $added & " allocations to append formatted rows"
    doAssert words.len == Rows + 3
    doAssert words[0] == "On the map."
    doAssert words[1] == "Flagged stations in points.s (coordinates as read)"
    doAssert words[^1] == "2050/4096 | ballpark | 16.75 | 56.75"
    words.moveFlaggedStationWords(other)
    doAssert words.len == Rows + 3

proc gridP1() =
  var p = newPlacing(FilePlace(source: src("EPSG:32140"), target: tgt("EPSG:2278"),
    name: "grid.p1"))
  var f = p1Of(
    p1Record("L1", "1", NaN, NaN, 600_000.0, 4_000_000.0),
    p1Record("L1", "2", -99.0, 28.0, NaN, NaN))
  p.place(f)
  let r = p.finish()
  let rs = f.files[0].records
  doAssert near(rs[0].easting, 600_000.0 * 3937.0 / 1200.0, 1e-3), $rs[0].easting
  doAssert near(rs[0].northing, 4_000_000.0 * 3937.0 / 1200.0, 1e-3), $rs[0].northing
  doAssert rs[1].easting.isNaN and rs[1].northing.isNaN and rs[1].longitude == -99.0
  doAssert r.points == 1 and r.withoutCoordinates == 1, $r
  doAssert r.placedUnit == suUsFeet

proc bits(x: float): uint64 =
  cast[uint64](x)

proc noOps() =
  # no target
  var a = spsPart(spsPoint("1", "1", 600_000.0, 4_000_000.0), spsPoint("1", "2", NaN, 5.0))
  let before = (a.points[0].easting.bits, a.points[0].northing.bits, a.points[1].easting.bits,
    a.points[1].northing.bits)
  var none = newPlacing(FilePlace(source: src("EPSG:32140", unit = "metres"), name: "a.sps"))
  none.place(a)
  let n = none.finish()
  doAssert before == (a.points[0].easting.bits, a.points[0].northing.bits,
    a.points[1].easting.bits, a.points[1].northing.bits)
  doAssert n.noTarget and n.points == 1 and n.withoutCoordinates == 1, $n
  doAssert n.placedUnit == suMetres, $n.placedUnit
  let nw = coordWords(n, "a.sps")
  doAssert nw.len == 1 and "no coordinate system" in nw[0][1] and
    "as its headers say" in nw[0][1], $nw
  # the same system
  var same = newPlacing(FilePlace(source: src("EPSG:2278"), target: tgt("EPSG:2278"),
    name: "b.sps"))
  var b = spsPart(spsPoint("1", "1", 1.5, 2.5))
  let bb = (b.points[0].easting.bits, b.points[0].northing.bits)
  same.place(b)
  let s = same.finish()
  doAssert bb == (b.points[0].easting.bits, b.points[0].northing.bits)
  doAssert s.sameSystem and s.points == 1 and not s.noTarget, $s
  let sw = coordWords(s, "b.sps")
  doAssert sw.len == 1 and "no transform" in sw[0][1], $sw
  # the same system found by the library: a code and a name for it
  var same2 = newPlacing(FilePlace(source: src("EPSG:4326"),
    target: some(CrsDef(wkt: crsWkt(CrsDef(code: "EPSG:4326")))), name: "d.sps"))
  var d = spsPart(spsPoint("1", "1", -99.0, 28.0))
  same2.place(d)
  let s2 = same2.finish()
  doAssert s2.sameSystem and s2.points == 1 and d.points[0].easting == -99.0, $s2
  # a file that names no system, in a project that has one
  var asm1 = newPlacing(FilePlace(source: none(SourceCrs), target: tgt("EPSG:2278"),
    name: "c.sps"))
  var c = spsPart(spsPoint("1", "1", 1.5, 2.5))
  asm1.place(c)
  let r = asm1.finish()
  doAssert r.assumed and r.sameSystem and c.points[0].easting == 1.5, $r
  let aw = coordWords(r, "c.sps")
  doAssert aw.len == 1 and "name no coordinate system" in aw[0][1] and
    "taken to be in" in aw[0][1], $aw

proc unitConflict() =
  let feet = HeadUnit(unit: suFeet, said: "\"feet\" (H20)")
  var p = newPlacing(FilePlace(source: src("EPSG:32140", unit = "metres"),
    target: tgt("EPSG:32140", unit = "metres"), name: "u.sps", headUnit: feet))
  var a = spsPart(spsPoint("1", "1", 600_000.0, 4_000_000.0))
  p.place(a)
  let r = p.finish()
  doAssert r.unitConflict == "\"feet\" (H20)" and r.placedUnit == suMetres, $r
  let w = coordWords(r, "u.sps")
  doAssert w[^1][0] == sevWarning and "headers say \"feet\" (H20)" in w[^1][1] and
    "is in metres: the system's unit is used" in w[^1][1], $w
  # through the library: the unit is the system's
  var q = newPlacing(FilePlace(source: src("EPSG:32140"), target: tgt("EPSG:2278"),
    name: "u.sps", headUnit: feet))
  var b = spsPart(spsPoint("1", "1", 600_000.0, 4_000_000.0))
  q.place(b)
  let rq = q.finish()
  doAssert rq.unitConflict.len > 0 and rq.source.unit == suMetres, $rq
  # agreeing units: no note
  var g = newPlacing(FilePlace(source: src("EPSG:32140"), target: tgt("EPSG:2278"),
    name: "u.sps", headUnit: HeadUnit(unit: suMetres, said: "\"metres\" (H20)")))
  var c = spsPart(spsPoint("1", "1", 600_000.0, 4_000_000.0))
  g.place(c)
  doAssert g.finish().unitConflict == ""

proc missingGrid() =
  var p = newPlacing(FilePlace(source: src("EPSG:32039"), target: tgt("EPSG:2277"),
    name: "g.sps"))
  var a = spsPart(spsPoint("1", "1", 2_100_000.0, 500_000.0))
  p.place(a)
  let r = p.finish()
  var found = false
  for (sev, text) in coordWords(r, "g.sps"):
    if text.startsWith("Grid not found: us_noaa_conus.tif"):
      found = true
      doAssert sev == sevWarning
  doAssert found, $coordWords(r, "g.sps")

proc refuses(fp: FilePlace): string =
  try:
    discard newPlacing(fp)
  except CoordError as e:
    result = e.msg

proc angles() =
  # no source system: refused, for P1 and SPS alike, with a project or a custom target
  let none = refuses(FilePlace(source: none(SourceCrs), target: tgt("EPSG:2278"),
    latLon: true, name: "land.p1"))
  doAssert none == "land.p1 gives latitude and longitude, and its headers name no datum: " &
    "use Choose system... in the Files window.", none
  let custom = refuses(FilePlace(source: none(SourceCrs),
    target: some(CrsDef(wkt: crsWkt(CrsDef(code: "EPSG:2278")), custom: true)),
    latLon: true, name: "a.sps"))
  doAssert "name no datum" in custom, custom
  # a projected source
  let proj = refuses(FilePlace(source: src("EPSG:32040"), target: tgt("EPSG:2278"),
    latLon: true, name: "a.sps"))
  doAssert proj.startsWith(
    "a.sps gives latitude and longitude, but the system its headers state, ") and
    "EPSG:32040" in proj and proj.endsWith("is not a geographic one.") and
    "choose" notin proj, proj
  # no target: allowed, nothing is written
  var f = p1Of(p1Record("L1", "1", -96.0, 28.5, NaN, NaN))
  var n = newPlacing(FilePlace(source: none(SourceCrs), latLon: true, name: "n.p1"))
  n.place(f)
  doAssert f.files[0].records[0].easting.isNaN and n.finish().noTarget
  # a geographic project system, the file's the same: lon/lat go to easting/northing
  var g = newPlacing(FilePlace(source: src("EPSG:4326"), target: tgt("EPSG:4326"),
    latLon: true, name: "g.p1"))
  g.place(f)
  let r = g.finish()
  doAssert r.sameSystem and f.files[0].records[0].easting == -96.0 and
    f.files[0].records[0].northing == 28.5, $r
  # a code is read as the library reads it
  var h = newPlacing(FilePlace(source: src(" epsg:4326 "), target: tgt("EPSG:4326"),
    latLon: true, name: "h.p1"))
  doAssert h.finish().sameSystem
  # words: the project's system keeps its own name; no blank before a bare code
  var a = newPlacing(FilePlace(source: src("EPSG:32140", unit = "metres"),
    target: some(CrsDef(code: "EPSG:32140", name: "NAD83 / TX SC", unit: "metres")),
    name: "w.sps"))
  doAssert a.finish().target.name == "NAD83 / TX SC"
  var bare = newPlacing(FilePlace(source: src("EPSG:32140", unit = "metres"),
    target: tgt("EPSG:32140", unit = "metres"), name: "w.sps"))
  let w = coordWords(bare.finish(), "w.sps")[0][1]
  doAssert "(EPSG:32140)" in w and "  (" notin w, w
  # an assumed system is said so
  var asm1 = newPlacing(FilePlace(source: none(SourceCrs),
    target: tgt("EPSG:32140", unit = "metres"), name: "w.sps",
    headUnit: HeadUnit(unit: suFeet, said: "\"feet\" (H20)")))
  let aw = coordWords(asm1.finish(), "w.sps")
  doAssert "the system it is taken to be in" in aw[^1][1], $aw

proc unitWords() =
  # the unit word a project keeps is shown, never believed
  let lie = refuses(FilePlace(source: src("EPSG:2278", unit = "degrees"),
    target: tgt("EPSG:2278"), latLon: true, name: "a.p1"))
  doAssert "is not a geographic one" in lie and "its headers state" in lie, lie
  let chosen = refuses(FilePlace(source: src("EPSG:2278", origin = coUser),
    target: tgt("EPSG:2278"), latLon: true, name: "a.p1"))
  doAssert "the system chosen for it, " in chosen, chosen
  var p = newPlacing(FilePlace(source: src("EPSG:4267", unit = "metres"),
    target: tgt("EPSG:32040"), latLon: true, name: "b.p1"))
  var f = p1Of(p1Record("L1", "1", -96.0, 28.5, NaN, NaN))
  p.place(f)
  doAssert near(f.files[0].records[0].easting, 2_963_503.91, 0.01)
  # no unit word in the project's system: the unit is the library's
  var q = newPlacing(FilePlace(source: src("EPSG:2278"), target: tgt("EPSG:2278")))
  doAssert q.finish().placedUnit == suUsFeet

proc unresolved() =
  # a system the library cannot resolve: drawn as read where no transform is needed
  let broken = CrsDef(wkt: "PROJCRS[not wkt", custom: true, name: "mine")
  let defs = [CrsDef(code: "EPSG:99999999", name: "from a newer build"), broken]
  for def in defs:
    var a = spsPart(spsPoint("1", "1", 1.5, 2.5), spsPoint("1", "2", NaN, 3.0))
    let before = (a.points[0].easting.bits, a.points[0].northing.bits)
    var n = newPlacing(FilePlace(source: some(SourceCrs(def: def, origin: coHeader)),
      name: "x.sps", headUnit: HeadUnit(unit: suFeet, said: "feet")))
    n.place(a)
    let r = n.finish()
    doAssert before == (a.points[0].easting.bits, a.points[0].northing.bits)
    doAssert r.noTarget and r.points == 1 and r.withoutCoordinates == 1, $r
    doAssert r.source.unit == suNotGiven and r.unitConflict == "" and r.source.name == def.name,
      $r
    doAssert r.source.id == (if def.custom: "" else: def.code), $r
    # the same definition on both sides
    var s = newPlacing(FilePlace(source: some(SourceCrs(def: def, origin: coHeader)),
      target: some(def), name: "x.sps"))
    var b = spsPart(spsPoint("1", "1", 1.5, 2.5))
    s.place(b)
    doAssert b.points[0].easting == 1.5 and s.finish().sameSystem
  # a lat/long file whose system cannot be resolved is not placed
  let err = refuses(FilePlace(source: src("EPSG:99999999"), target: tgt("EPSG:2278"),
    latLon: true, name: "y.p1"))
  doAssert err.len > 0 and "coordinate library failed" in err, err
  # and a transform from one is raised, as before
  doAssertRaises CoordError:
    discard newPlacing(FilePlace(source: src("EPSG:99999999"), target: tgt("EPSG:2278")))

proc measuringGrid() =
  block projectedSource:
    let fp = FilePlace(source: src("EPSG:32614"), target: tgt("EPSG:4326"), name: "line.sps")
    var grid = none(GridDef)
    var parts = [spsPart(spsPoint("1", "1", 500_000.0, 3_540_000.0)),
      spsPart(spsPoint("1", "2", 500_051.52, 3_540_000.0))]
    var p = newPlacing(fp)
    p.place(parts, grid)
    let report = p.finish()
    doAssert grid.isSome and report.placedUnit == suMetres, "Geographic survey needs grid metres"
    doAssert report.target.id == "EPSG:4326" and report.points == 2, $report
    let a = parts[0].points[0]
    let b = parts[1].points[0]
    let length = distance(MapPoint(x: a.easting, y: a.northing),
      MapPoint(x: b.easting, y: b.northing))
    doAssert near(length, 51.54, 0.001), "Map distance in metres: " & $length
    let survey = JoinSurvey(coords: @[(name: fp.name, path: fp.name, report: report)])
    doAssert resolved(JoinUnits(survey: suDegrees), survey, suNotGiven).survey == suMetres,
      "Join must use grid metres"
    var keys = initTraceKeys()
    (keys.srcX, keys.srcY) = (a.easting, a.northing)
    (keys.rcvX, keys.rcvY) = (b.easting, b.northing)
    (keys.cmpX, keys.cmpY) = ((a.easting + b.easting) / 2.0, (a.northing + b.northing) / 2.0)
    keys.offset = 51.54
    let bins = lineBinning(a.easting, a.northing, 90.0, 10.0, 5)
    doAssert bins.binOf(keys) == 3, "CMP belongs to the third metre interval"
    let classes = FoldOptions(offsetBounds: @[0.0, 50.0, 60.0])
    var fold = initFoldMap(bins, classes)
    fold.addFold(rowsOf([keys], [0]))
    doAssert fold.binned == 1 and classes.offsetClass(keys) == 1,
      "Fold must count the CMP in the 50 to 60 m offset class"
    let checked = checkGeometry(keys)
    doAssert checked.flags == {} and near(checked.distance, 51.54, 0.001),
      "Geometry check must compare the offset to the placed metre distance"
    let firstWords = $coordWords(report, fp.name)
    doAssert "180 km" notin firstWords and "could not be placed" notin firstWords,
      "Local positions should produce no measuring-grid warnings"
    var legacy = newPlacing(fp)
    var aLegacy = spsPart(spsPoint("1", "1", 500_000.0, 3_540_000.0))
    legacy.place(aLegacy)
    doAssert near(aLegacy.points[0].easting, -99.0, 1e-12) and
      legacy.finish().placedUnit == suDegrees,
      "Ordinary placing still reports geographic degrees"
    var far = [spsPart(spsPoint("1", "3", 700_000.0, 3_540_000.0))]
    var next = newPlacing(fp)
    next.place(far, grid)
    doAssert "1 survey point lies" in $coordWords(next.finish(), fp.name),
      "A transformed far point must be reported in the singular"

  block acrossAntimeridian:
    let fp = FilePlace(source: src("EPSG:4326"), target: tgt("EPSG:4326"), latLon: true,
      name: "extent.p1")
    var grid = none(GridDef)
    var file = p1Of(p1Record("1", "1", 179.92, -32.04, NaN, NaN))
    file.files.add p1Of(p1Record("1", "2", -179.92, -31.96, NaN, NaN)).files[0]
    file.files[1].records.add p1Record("1", "3", NaN, NaN, 7.0, 8.0)
    var p = newPlacing(fp)
    p.place(file, grid)
    let r = p.finish()
    doAssert grid.get.origin == LonLat(lon: -180.0, lat: -32.0),
      "Centre must use both logical files"
    let west = file.files[0].records[0]
    let east = file.files[1].records[0]
    let missing = file.files[1].records[1]
    doAssert west.easting < 0.0 and east.easting > 0.0 and east.easting < 8_000.0
    doAssert west.northing < 0.0 and east.northing > 0.0 and west.longitude == 179.92
    doAssert missing.easting == 7.0 and missing.northing == 8.0 and r.withoutCoordinates == 1,
      "P1 record without input coordinates must be left alone"
    doAssert r.placedUnit == suMetres

    let established = grid.get
    let g = initMeasureGrid(established)
    let westFar = toLonLat(g, -181_000.0, 0.0)
    let eastFar = toLonLat(g, 181_000.0, 0.0)
    let eastNear = toLonLat(g, 179_000.0, 0.0)
    let north = toLonLat(g, 0.0, 200_000.0)
    var later = [
      spsPart(spsPoint("2", "1", westFar.lon, westFar.lat),
        spsPoint("2", "2", north.lon, north.lat)),
      spsPart(spsPoint("2", "3", eastFar.lon, eastFar.lat),
        spsPoint("2", "4", eastNear.lon, eastNear.lat), spsPoint("2", "5", -180.0, -90.0),
        spsPoint("2", "6", NaN, 5.0))]
    var q = newPlacing(fp)
    q.place(later, grid)
    let laterReport = q.finish()
    doAssert grid.get.origin == established.origin, "Later file must keep the first grid"
    doAssert near(later[0].points[0].easting, -181_000.0, 1e-6)
    doAssert near(later[1].points[0].easting, 181_000.0, 1e-6)
    doAssert near(later[0].points[1].northing, 200_000.0, 1e-6)
    let words = coordWords(laterReport, "second.sps")
    doAssert "positions are on the measuring grid in metres" in $words, $words
    var farWarnings = 0
    for (severity, message) in words:
      if "180 km" in message:
        doAssert severity == sevWarning and "2 survey points" in message, $words
        inc farWarnings
    doAssert farWarnings == 1, "One warning for both sides of the meridian: " & $words
    doAssert laterReport.failedOnGrid == 1 and later[1].points[2].easting.isNaN,
      "Position outside the grid domain must be counted and left off the map"
    doAssert later[1].points[3].northing == 5.0 and laterReport.withoutCoordinates == 1,
      "SPS point without both ordinates must be left alone"
    doAssert "1 survey point could not be placed" in $words, $words

    var assumed = newPlacing(FilePlace(target: fp.target, headDatum: "NAD27"))
    var assumedParts = [spsPart(spsPoint("3", "1", 179.9, -32.0))]
    assumed.place(assumedParts, grid)
    let assumedWords = coordWords(assumed.finish(), "assumed.sps")
    doAssert "placed on the measuring grid using the project's system" in
      assumedWords[0][1], $assumedWords

  block unchangedPlacement:
    for target in [none(CrsDef), tgt("EPSG:2278")]:
      let source = if target.isSome: src("EPSG:32140") else: src("EPSG:4326")
      let x = if target.isSome: 600_000.0 else: 179.9
      let y = if target.isSome: 4_000_000.0 else: -32.0
      let fp = FilePlace(source: source, target: target, name: "unchanged.sps")
      var base = spsPart(spsPoint("1", "1", x, y))
      var parts = [base]
      var legacy = newPlacing(fp)
      legacy.place(base)
      var optIn = newPlacing(fp)
      var grid = none(GridDef)
      optIn.place(parts, grid)
      doAssert grid.isNone and optIn.finish() == legacy.finish(),
        "Projected or absent project system must preserve the placement report"
      let point = parts[0].points[0]
      doAssert (point.easting.bits, point.northing.bits) ==
        (base.points[0].easting.bits, base.points[0].northing.bits),
        "Projected or absent project system must preserve the coordinate bits"

proc gridEllipsoid() =
  let def = CrsDef(code: "EPSG:4267")
  let points = [LonLat(lon: -99.02, lat: 30.0), LonLat(lon: -98.98, lat: 30.0)]
  let grid = initSurveyGrid(def, points)
  doAssert near(grid.semiMajorAxis, 6_378_206.4, 1e-8), "NAD27 ellipsoid semi-major axis"
  doAssert near(grid.inverseFlattening, 294.9786982138982, 1e-9), "NAD27 ellipsoid flattening"
  try:
    discard initSurveyGrid(CrsDef(code: "EPSG:5703"), points)
    doAssert false, "A system without an ellipsoid must be refused"
  except CoordError as e:
    doAssert "no usable ellipsoid" in e.msg, e.msg

proc emptyMeasuringGrid() =
  let fp = FilePlace(source: src("EPSG:4326"), target: tgt("EPSG:4326"), name: "empty.sps")
  var grid = none(GridDef)
  var parts = [spsPart(spsPoint("1", "1", NaN, 0.0))]
  var p = newPlacing(fp)
  p.place(parts, grid)
  doAssert grid.isNone and p.finish().placedUnit == suMetres, "Empty file cannot centre a grid"

proc main*() =
  onWorker(measuringGrid)
  onWorker(gridEllipsoid)
  onWorker(emptyMeasuringGrid)
  doAssert HaveCoords
  onWorker(chunks)
  onWorker(latLonP1)
  onWorker(p1FlaggedAngles)
  onWorker(p1IncompleteFlaggedAngles)
  flagSummary()
  consumedFlaggedTable()
  when defined(nimAllocStats): appendFlaggedRows()
  onWorker(gridP1)
  onWorker(noOps)
  onWorker(unitConflict)
  onWorker(missingGrid)
  onWorker(angles)
  onWorker(unitWords)
  onWorker(unresolved)

when isMainModule:
  main()
