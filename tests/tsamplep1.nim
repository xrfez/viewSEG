## samples/land/land.p1: a SEG P1/90 file whose header states WGS 84 and whose point
## records carry latitude and longitude only, one per source of samples/land/land.s,
## in the same order. The program proposes EPSG:4326 from its header, and each point
## transformed back to EPSG:2278 through the coordinate module lands within one US
## survey foot of its source in land.s.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail: with samples/land/land.p1 not written, the test stopped at "missing";
## with the writer's angles rounded to whole seconds, the distance check
## failed at 71.9 ft.

import std/[assertions, math, os, strutils]
import parseSEG
import ../src/viewSEG/core/[coords, crsdef, join, surveycrs]

const root = currentSourcePath().parentDir.parentDir

proc main*() =
  doAssert HaveCoords
  let path = root / "samples" / "land" / "land.p1"
  doAssert fileExists(path), "missing samples/land/land.p1"
  let sources = readSps(root / "samples" / "land" / "land.s").points
  let p1 = readP1(path)
  doAssert p1.files.len == 1 and p1.files[0].format == pfP1, "not one P1 file"
  let recs = p1.files[0].records
  doAssert recs.len == sources.len and recs.len > 0, $recs.len & " records"
  let head = readFile(path)
  let h = headCrsOf(head, jkP1, whole = true)
  doAssert h.datumEpsg == 4326 and not h.datumsDisagree, $h
  var p = newPlacer(CrsDef(code: "EPSG:4326"), CrsDef(code: "EPSG:2278"))
  var worst = 0.0
  for i, r in recs:
    doAssert r.lineName == $int(sources[i].line), r.lineName
    doAssert r.point == sources[i].point, $r.point
    doAssert not r.latitude.isNaN and not r.longitude.isNaN, "no angles at " & $i
    doAssert r.easting.isNaN and r.northing.isNaN, "grid coordinates at " & $i
    var x = [r.longitude]
    var y = [r.latitude]
    p.place(x, y, proc (k: int): string = $k)
    worst = max(worst, hypot(x[0] - sources[i].easting, y[0] - sources[i].northing))
  doAssert p.finish().failed == 0
  echo "  land.p1: ", recs.len, " sources, worst distance to land.s ", worst.formatFloat(ffDecimal,
      3), " ft"
  doAssert worst < 1.0, "worst " & $worst & " ft"

when isMainModule:
  main()
