## The coordinate service gives the published and the exact values, reports what
## a better operation would be and which grid file is missing, names the points
## it could not place or placed by a ballpark, and keeps one library context per
## thread that is freed when the thread ends. Every case runs on a worker thread:
## the service is for job threads, never the UI thread.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## The context lifetime: 200 short threads each make a context; the bytes the
## C library holds (`mallinfo2`) and the open file handles are compared before
## and after. With the hook that frees the context removed (the thread's context
## left to leak) the same test fails (860 MB over 200 threads, bound 1 MB); with
## the hook it grows by 0 bytes and 0 handles. Making a failed point +Inf instead
## of NaN also fails it.

import std/[math, options, os, atomics, strutils]
import parseSEG/common/diagnostics
import ../src/viewSEG/core/[coords, coordreport]

type
  Mallinfo2 {.importc: "struct mallinfo2", header: "<malloc.h>".} = object
    arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks,
      keepcost: csize_t

proc mallinfo2(): Mallinfo2 {.importc, header: "<malloc.h>".}

func def(code: string): CrsDef =
  CrsDef(code: code)

proc run(src, dst: string; x, y: openArray[float]; labels: seq[string] = @[]):
    tuple[x, y: seq[float]; report: CoordReport] =
  var xs = @x
  var ys = @y
  var names = labels
  if names.len == 0:
    for i in 0 ..< xs.len:
      names.add "p" & $i
  var p = newPlacer(def(src), def(dst))
  p.place(xs, ys, names)
  result = (xs, ys, p.finish())

proc near(a, b, tol: float): bool =
  abs(a - b) <= tol

proc handles(): int =
  for _ in walkDir("/proc/self/fd"):
    inc result

proc liveBytes(): int =
  let m = mallinfo2()
  int(m.uordblks) + int(m.hblkhd)

proc onWorker(body: proc () {.nimcall, gcsafe.}) =
  var th: Thread[proc () {.nimcall, gcsafe.}]
  createThread(th, proc (b: proc () {.nimcall, gcsafe.}) {.thread.} = b(), body)
  joinThread(th) # an uncaught failure in the thread ends the program

proc published() =
  # GN 7-2: LCC 2SP, Texas South Central (NAD27), US survey feet
  let t = run("EPSG:4267", "EPSG:32040", [-96.0], [28.5])
  doAssert near(t.x[0], 2_963_503.91, 0.01) and near(t.y[0], 254_759.80, 0.01), $t.x & $t.y
  doAssert t.report.points == 1 and t.report.failed == 0 and t.report.ballpark == 0
  # GN 7-2: transverse Mercator, British National Grid
  let b = run("EPSG:4277", "EPSG:27700", [0.5], [50.5])
  doAssert near(b.x[0], 577_274.99, 0.01) and near(b.y[0], 69_740.50, 0.01), $b.x & $b.y

proc origins() =
  const lat = 27.833333333333333 # 27 degrees 50 minutes
  for target in ["EPSG:26914"]:
    let u = run("EPSG:4269", target, [-99.0], [0.0])
    doAssert near(u.x[0], 500_000.0, 1e-6) and near(u.y[0], 0.0, 1e-6), $u.x & $u.y
  let w = run("EPSG:4326", "EPSG:32614", [-99.0], [0.0])
  doAssert near(w.x[0], 500_000.0, 1e-6) and near(w.y[0], 0.0, 1e-6), $w.x & $w.y
  let m = run("EPSG:4269", "EPSG:32140", [-99.0], [lat])
  doAssert near(m.x[0], 600_000.0, 1e-5) and near(m.y[0], 4_000_000.0, 1e-5), $m.x & $m.y
  let f = run("EPSG:4269", "EPSG:2278", [-99.0], [lat])
  doAssert near(f.x[0], 1_968_500.000, 1e-3) and near(f.y[0], 13_123_333.333, 1e-3),
    $f.x & $f.y
  # every 2278 result is the 32140 result times 3937/1200
  var lon, la: seq[float]
  for i in 0 ..< 50:
    lon.add -100.0 + float(i) * 0.06
    la.add 26.0 + float(i) * 0.048
  let metres = run("EPSG:4269", "EPSG:32140", lon, la)
  let feet = run("EPSG:4269", "EPSG:2278", lon, la)
  for i in 0 ..< 50:
    let ex = metres.x[i] * 3937.0 / 1200.0
    let ey = metres.y[i] * 3937.0 / 1200.0
    doAssert abs(feet.x[i] - ex) <= 1e-6 * abs(ex), $i
    doAssert abs(feet.y[i] - ey) <= 1e-6 * abs(ey), $i
  # Arizona Central in international feet: its unit and false easting, read from the WKT
  let wkt = crsWkt(def("EPSG:2223"))
  doAssert "\"foot\"" in wkt and "US survey" notin wkt and "0.3048" in wkt, wkt
  # the WKT states the false easting as 700000 foot (0.3048 m), which is 213 360 m
  doAssert "PARAMETER[\"False easting\",700000,LENGTHUNIT[\"foot\",0.3048]" in wkt, wkt
  let a = run("EPSG:4269", "EPSG:2223", [-111.916666667], [31.0])
  doAssert near(a.x[0], 700_000.0, 1e-3) and near(a.y[0], 0.0, 1e-3), $a.x & $a.y
  # NAD27 origin of Texas South Central, US survey feet
  let n = run("EPSG:4267", "EPSG:32040", [-99.0], [lat])
  doAssert near(n.x[0], 2_000_000.0, 1e-3) and near(n.y[0], 0.0, 1e-3), $n.x & $n.y

proc units() =
  doAssert crsFacts(def("EPSG:2278")).unit == suUsFeet
  doAssert crsFacts(def("EPSG:2223")).unit == suFeet
  doAssert crsFacts(def("EPSG:32140")).unit == suMetres
  let g = crsFacts(def("EPSG:4326"))
  doAssert g.unit == suDegrees and g.geographic and g.id == "EPSG:4326" and g.name == "WGS 84"
  let p = crsFacts(def("EPSG:2278"))
  doAssert not p.geographic and p.id == "EPSG:2278" and "Texas South Central" in p.name
  doAssert sameCrs(def("EPSG:2278"), def("EPSG:2278"))
  doAssert not sameCrs(def("EPSG:2278"), def("EPSG:32140"))
  doAssert coordVersions().proj.len > 0 and coordVersions().epsg.startsWith("v")
  doAssertRaises CoordError:
    discard crsFacts(def("EPSG:99999999"))
  doAssertRaises CoordError:
    discard crsFacts(CrsDef())

proc sameSystem() =
  let s = run("EPSG:2278", "EPSG:2278", [1.0, 2.0], [3.0, 4.0])
  doAssert s.report.sameSystem and s.x == @[1.0, 2.0] and s.y == @[3.0, 4.0]
  doAssert s.report.points == 2
  let words = coordWords(s.report, "a.sps")
  doAssert words.len == 1 and words[0][0] == sevInfo and "no transform" in words[0][1],
    $words

var tmpDir: string # set before the worker threads start

proc tempRoot(): string =
  {.cast(gcsafe).}:
    result = tmpDir

proc grids() =
  let dir = tempRoot()
  setGridFolders(@[])
  let without = run("EPSG:32039", "EPSG:2277", [2_100_000.0], [500_000.0])
  let r = without.report
  # PROJ also lists the NADCON5 grid for this pair; the one this test keeps is NADCON's
  var conus = -1
  for i, g in r.missingGrids:
    if g.name == "us_noaa_conus.tif":
      conus = i
  doAssert conus >= 0, $r.missingGrids
  doAssert r.missingGrids[conus].url == "https://cdn.proj.org/us_noaa_conus.tif"
  doAssert r.worstAccuracy.isSome and near(r.worstAccuracy.get, 11.0, 1e-9), $r.worstAccuracy
  doAssert r.betterAccuracy.isSome and near(r.betterAccuracy.get, 0.15, 1e-9)
  let words = coordWords(r, "a.sps")
  var grid = ""
  for (severity, text) in words:
    if text.startsWith("Grid not found"):
      doAssert severity == sevWarning
      grid = text
  doAssert "us_noaa_conus.tif" in grid and "https://cdn.proj.org/us_noaa_conus.tif" in grid
  doAssert "0.15 m" in grid and "11 m" in grid and "viewSEG downloads nothing." in grid, grid
  echo "grid line: ", grid
  for line in words:
    echo line[0], ": ", line[1]

  createDir(dir / "grids")
  copyFile("tests/data/grids/us_noaa_conus.tif", dir / "grids" / "us_noaa_conus.tif")
  setGridFolders(@[dir / "grids"])
  let with = run("EPSG:32039", "EPSG:2277", [2_100_000.0], [500_000.0])
  doAssert with.report.missingGrids.len == 0, $with.report.missingGrids
  doAssert with.report.worstAccuracy.isSome and
    near(with.report.worstAccuracy.get, 0.15, 1e-9), $with.report.worstAccuracy
  let d = hypot(with.x[0] - without.x[0], with.y[0] - without.y[0])
  doAssert near(d, 7.17, 0.05), $d
  echo "grid shift ftUS: ", d
  setGridFolders(@[])

proc perPoint() =
  # NAD27 -> NAD83 / UTM 14N: 50N 10E is far from every area of use and gets a
  # ballpark operation; a latitude of 100 cannot be transformed
  let t = run("EPSG:4267", "EPSG:26914", [-96.0, -99.0, 10.0, -96.0],
    [28.5, 27.833333333333, 50.0, 100.0], @["2001/101", "2001/102", "2050/1", "2050/999"])
  doAssert t.report.points == 4 and t.report.failed == 1 and t.report.ballpark == 1, $t.report
  doAssert t.report.failedStations == @["2050/999"]
  doAssert t.report.ballparkStations == @["2050/1"]
  doAssert t.x[3].isNaN and t.y[3].isNaN and not (t.x[3] == Inf), $t.x
  doAssert not t.x[0].isNaN and not t.x[2].isNaN and t.x[2] != Inf
  let text = coordWords(t.report, "a.sps")
  var counts = ""
  for (severity, line) in text:
    if "of 4 points" in line:
      doAssert severity == sevWarning
      counts = line
  doAssert "1 went through a ballpark operation" in counts and "station 2050/1." in counts, counts
  doAssert "1 could not be transformed" in counts and "station 2050/999." in counts, counts
  # more than ten stations: ten named, then the rest counted
  var xs, ys: seq[float]
  var names: seq[string]
  for i in 0 ..< 13:
    xs.add 10.0
    ys.add 50.0
    names.add "s" & $i
  let many = run("EPSG:4267", "EPSG:26914", xs, ys, names)
  doAssert many.report.ballparkStations.len == 13
  let line = coordWords(many.report, "b.sps")[^1][1]
  doAssert "and 3 more" in line and "s9" in line and "s10" notin line, line

var
  phase: Atomic[int]
  first, second, other: Atomic[int] # accuracy in centimetres, per thread

proc accuracyCm(): int =
  let r = run("EPSG:32039", "EPSG:2277", [2_100_000.0], [500_000.0]).report
  int(round(r.worstAccuracy.get * 100.0))

proc firstThread() {.thread.} =
  first.store accuracyCm()
  phase.store 1
  while phase.load != 2:
    sleep 1
  second.store accuracyCm()

proc otherThread() {.thread.} =
  other.store accuracyCm()

proc outsideArea() =
  # into a state plane system PROJ has no ballpark: it uses the operation of the
  # system's own area, and the point is counted as outside that area
  let t = run("EPSG:4267", "EPSG:2278", [-96.0, 10.0], [28.5, 50.0])
  doAssert t.report.ballpark == 0 and t.report.failed == 0 and t.report.outsideArea == 1,
    $t.report
  let words = coordWords(t.report, "a.sps")
  doAssert words.len >= 2 and words[1][0] == sevWarning and
    "1 lies outside the stated area of use" in words[1][1], $words

proc contextGenerations() =
  let dir = tempRoot()
  setGridFolders(@[])
  var a, b: Thread[void]
  createThread(a, firstThread)
  while phase.load != 1:
    sleep 1
  setGridFolders(@[dir / "grids"])
  phase.store 2
  createThread(b, otherThread)
  joinThread(a)
  joinThread(b)
  doAssert first.load == 1100, $first.load
  doAssert second.load == 15, $second.load # the same thread made its context again
  doAssert other.load == 15, $other.load
  setGridFolders(@[])

proc contextFreed() =
  proc brief() {.thread.} =
    discard crsFacts(def("EPSG:2278"))
  var th: Thread[void]
  for _ in 1 .. 10: # warm-up: the library's one-time setup
    createThread(th, brief)
    joinThread(th)
  let bytes = liveBytes()
  let fds = handles()
  for _ in 1 .. 200:
    createThread(th, brief)
    joinThread(th)
  let grown = liveBytes() - bytes
  echo "200 threads: live bytes grew by ", grown, ", handles by ", handles() - fds
  doAssert grown < 1_000_000, "contexts leak: " & $grown
  doAssert handles() <= fds, "handles grow"

proc main*() =
  doAssert HaveCoords
  let dir = getTempDir() / "tcoords-" & $getCurrentProcessId()
  createDir(dir)
  defer: removeDir(dir)
  tmpDir = dir
  onWorker(published)
  onWorker(origins)
  onWorker(units)
  onWorker(sameSystem)
  onWorker(grids)
  onWorker(perPoint)
  onWorker(outsideArea)
  onWorker(contextGenerations)
  contextFreed()

when isMainModule:
  main()
