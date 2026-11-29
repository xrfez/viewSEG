## What a coordinate transform did, as plain data, and the words for it. **Pure:**
## no coordinate library; `core/coords` fills these types and the program shows
## them. A `CoordReport` says how many points went through, which went through a
## ballpark operation or failed (by their labels, all kept), the operations used
## and their stated accuracy, and which grid files would give a better one.

import std/[options, strutils]
import parseSEG/common/diagnostics
import ./join
export join.SurveyUnit

type
  CrsDef* = object
    ## A coordinate system as the project keeps it: the authority code is its
    ## identity, the WKT a snapshot; a system with no code is `custom`.
    code*: string ## such as "EPSG:2278"; "" for a custom system
    wkt*: string
    name*: string
    custom*: bool

  CrsLabel* = object
    ## A system as people read it.
    id*: string       ## "EPSG:2278"; "" when it has none
    name*: string
    unit*: SurveyUnit ## the unit of its first axis
    unitName*: string ## the library's name of that unit, kept where `unit` is not given
    geographic*: bool ## longitude and latitude in angles

  CrsOrigin* = enum
    ## Where a survey file's system comes from.
    coHeader = "header"
    coUser = "user"
    coAssumed = "assumed"

  SourceCrs* = object
    ## The system a survey file's coordinates are in, and why it is believed.
    def*: CrsDef
    origin*: CrsOrigin
    said*: string ## the header text it comes from

  MissingGrid* = object
    ## A grid file that would give a better operation and is not in the grid folders.
    name*: string            ## such as "us_noaa_conus.tif"
    url*: string             ## "" when PROJ's database gives none
    packageName*: string
    openLicense*: bool
    accuracy*: Option[float] ## the stated accuracy (metres) of the operation it enables

  CoordReport* = object
    ## The outcome of placing one file's points, summed over its calls.
    source*, target*: CrsLabel
    sameSystem*: bool                               ## both systems are the same: nothing was transformed
    points*: int
    ballpark*: int                                  ## points that went through a ballpark operation
    failed*: int                                    ## points that could not be transformed
    outsideArea*: int                               ## points outside the stated area of use of the operation used
    ballparkStations*, failedStations*: seq[string] ## their labels, all kept
    operations*: seq[string]                        ## the names of the operations used, each once
    worstAccuracy*: Option[float]
      ## the worst stated accuracy (metres) of the operations used; none when
      ## any of them states none
    betterAccuracy*: Option[float]
      ## the best stated accuracy (metres) a missing grid would give
    missingGrids*: seq[MissingGrid]
    failure*: string ## why the transform could not be made, when it could not

func accuracyText(m: float): string =
  ## "0.15 m", "11 m".
  result = formatFloat(m, ffDecimal, 2)
  result = result.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'}) & " m"

func countText(n: int): string =
  ## 1200 as "1 200".
  let digits = $n
  for i, c in digits:
    if i > 0 and (digits.len - i) mod 3 == 0:
      result.add ' '
    result.add c

func labelText(l: CrsLabel; fileName: string): string =
  if l.id.len > 0: l.name & " (" & l.id & ")" else: "custom (from " & fileName & "'s headers)"

func stationsText(stations: seq[string]): string =
  ## "station 2001/101" or "stations a, b, c and 40 more (...)": at most 10 named.
  result = if stations.len == 1: "station " else: "stations "
  result.add stations[0 ..< min(stations.len, 10)].join(", ")
  if stations.len > 10:
    result.add " and " & $(stations.len - 10) & " more (the Import survey report lists them all)"

func transformedText(r: CoordReport; fileName: string): string =
  result = fileName & ": coordinates transformed from " & labelText(r.source, fileName) &
    " to " & labelText(r.target, fileName) & ", the project's system, by "
  if r.operations.len == 1:
    result.add r.operations[0] & ", stated accuracy " &
      (if r.worstAccuracy.isSome: accuracyText(r.worstAccuracy.get) else: "unknown")
  else:
    result.add $r.operations.len & " operations (" & r.operations.join("; ") &
      "), worst stated accuracy " &
      (if r.worstAccuracy.isSome: accuracyText(r.worstAccuracy.get) else: "unknown")
  result.add ": " & countText(r.points) & (if r.points == 1: " point." else: " points.")

func countsText(r: CoordReport; fileName: string): string =
  result = fileName & ": of " & countText(r.points) & (if r.points ==
      1: " point, " else: " points, ")
  var parts: seq[string]
  if r.ballpark > 0:
    parts.add countText(r.ballpark) & " went through a ballpark operation (datum " &
      "differences ignored: errors of up to hundreds of metres): " &
      stationsText(r.ballparkStations) & "."
  if r.outsideArea > 0:
    parts.add countText(r.outsideArea) & (if r.outsideArea == 1: " lies" else: " lie") &
      " outside the stated area of use of the operation used."
  if r.failed > 0:
    parts.add countText(r.failed) & " could not be transformed and " &
      (if r.failed == 1: "is" else: "are") & " left off the map: " &
      stationsText(r.failedStations) & "."
  result.add parts.join(" ")

func gridText(r: CoordReport; g: MissingGrid; fileName: string): string =
  var about: seq[string]
  if g.packageName.len > 0:
    about.add "package " & g.packageName
  if g.openLicense:
    about.add "open licence"
  result = "Grid not found: " & g.name
  if about.len > 0:
    result.add " (" & about.join(", ") & ")"
  result.add "."
  if g.accuracy.isSome:
    result.add " With it " & fileName & " is transformed to a stated " &
      accuracyText(g.accuracy.get) & ";"
    result.add (if r.worstAccuracy.isSome and r.operations.len > 0:
      " without it viewSEG used " & r.operations.join("; ") & ", stated to " &
        accuracyText(r.worstAccuracy.get) & "."
    else:
      " without it the transform is less accurate.")
  result.add (if g.url.len > 0: " Download it from " & g.url & " and put it in "
    else: " PROJ's database gives no download address for it. Put it in ")
  result.add "<project>/grids (this project) or <program folder>/grids (every project), " &
    "then import the survey again. viewSEG downloads nothing."

func coordWords*(report: CoordReport; fileName: string): seq[(Severity, string)] =
  ## The Messages lines for one file's report: the failure alone, or "same
  ## system" alone, or the transform, the counts of points that were not clean,
  ## and a line for each missing grid.
  if report.failure.len > 0:
    return @[(sevError, fileName & ": cannot transform from " &
      labelText(report.source, fileName) & " to " & labelText(report.target, fileName) &
      ": " & report.failure & ". The survey was not imported.")]
  if report.sameSystem:
    return @[(sevInfo, fileName & " is in the project's system, " &
      labelText(report.target, fileName) & ": no transform.")]
  if report.operations.len > 0:
    result.add (sevInfo, transformedText(report, fileName))
  if report.ballpark > 0 or report.outsideArea > 0 or report.failed > 0:
    result.add (sevWarning, countsText(report, fileName))
  for g in report.missingGrids:
    result.add (sevWarning, gridText(report, g, fileName))
