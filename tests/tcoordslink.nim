## nimProjStatic runs on viewSEG's own SQLite and gives the published answers:
## the SQLite check passes, a point at the false origin of its UTM zone lands on
## the false easting, a state plane zone in US survey feet matches the worked
## example of the EPSG guidance note, `coordsSelfCheck` makes its line, and a
## worker thread does the same with a context of its own (a context belongs to
## the thread that made it).
##
## Not on Windows: nimProjStatic is built for Windows only with zig.

import std/strutils
import nimProjStatic
import nimProjStatic/private/sqlitecheck
import ../src/viewSEG/core/coords

proc sqlite3_compileoption_used(name: cstring): cint {.importc, cdecl.}

type Answer = tuple[utm, texas: Coord, line: string]

proc compute(): Answer =
  ## Everything this test asks of the library, in the calling thread.
  let ctx = newProjContext()
  let toUtm = ctx.newTransformer("EPSG:4326", "EPSG:32614")
  result.utm = toUtm.transform(Coord(x: -99.0, y: 0.0))
  # GN 7-2, Texas South Central (G): NAD27 geographic to NAD27 / Texas South
  # Central, US survey feet
  let toTexas = ctx.newTransformer("EPSG:4267", "EPSG:32040")
  result.texas = toTexas.transform(Coord(x: -96.0, y: 28.5))
  result.line = coordsSelfCheck()

proc check(a: Answer) =
  doAssert abs(a.utm.x - 500_000.0) < 1e-6, $a.utm
  doAssert abs(a.utm.y) < 1e-6, $a.utm
  doAssert abs(a.texas.x - 2_963_503.91) < 0.01, $a.texas
  doAssert abs(a.texas.y - 254_759.80) < 0.01, $a.texas
  doAssert "PROJ " in a.line and "EPSG dataset " in a.line and "500000.000" in a.line, a.line

var workerAnswer: Answer

proc work() {.thread.} =
  {.gcsafe.}:
    workerAnswer = compute()

proc main*() =
  block viewSegSqliteSuitsProj:
    doAssert HaveCoords
    doAssert sqliteProblem() == "", sqliteProblem()
    doAssert sqlite3_compileoption_used("DQS=0") == 1, "not viewSEG's own SQLite"

  block publishedValues:
    check compute()

  block sameOnAWorkerThread:
    var th: Thread[void]
    createThread(th, work)
    joinThread(th) # the join orders the thread's write before this read
    check workerAnswer

when isMainModule:
  main()
