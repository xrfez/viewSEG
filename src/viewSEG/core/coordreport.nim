## What a coordinate transform did, as plain data, and the words for it. **Pure:**
## no coordinate library; `core/coords` fills these types and the program shows
## them. A `CoordReport` says how many points went through, which went through a
## ballpark operation or failed (by their labels, all kept), the operations used
## and their stated accuracy, and which grid files would give a better one.

import std/[math, options, strutils]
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
    unit*: SurveyUnit
    epsgVersion*: string ## the EPSG dataset version it was chosen under

  CrsLabel* = object
    ## A system as people read it.
    id*: string       ## "EPSG:2278"; "" when it has none or is custom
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
    ## A grid file that is not in the grid folders.
    name*: string ## such as "us_noaa_conus.tif"
    url*: string  ## "" when PROJ's database gives none
    packageName*: string
    openLicense*: bool

  BetterWay* = object
    ## One more accurate operation PROJ could run if its grid files were there.
    grids*: seq[MissingGrid] ## all of those it needs that are missing
    accuracy*: Option[float] ## its stated accuracy (metres)

  CoordReport* = object
    ## The outcome of placing one file's points, summed over its calls.
    source*, target*: CrsLabel
    sourceFromHeader*: bool                         ## the source system is what the file's headers say
    sameSystem*: bool                               ## both systems are the same: nothing was transformed
    points*: int
    ballpark*: int                                  ## points that went through a ballpark operation
    failed*: int                                    ## points that could not be transformed
    outsideArea*: int                               ## points outside the stated area of use of the operation used
    ballparkStations*, failedStations*: seq[string] ## their labels, all kept
    operations*: seq[string]                        ## the names of the operations used, each once
    worstAccuracy*: Option[float]
      ## the worst stated accuracy (metres) among the operations used; none only
      ## when none of them states one
    unknownAccuracyPoints*: int ## points whose operation states no accuracy
    better*: seq[BetterWay]
      ## up to 3 operations strictly more accurate than the worst one used that
      ## need missing grid files, best first
    betterLeftOut*: int ## how many more were left out of `better`
    noSearch*: bool
      ## no point went through a non-ballpark operation, so no search for better
      ## operations was made
    failure*: string ## why the transform could not be made, when it could not

func accuracyText(m: float): string =
  ## "0.15 m", "11 m", "0.004 m"; 0 is "exact (a conversion)".
  if m <= 0.0:
    return "exact (a conversion)"
  let decimals = if m >= 0.01: 2 else: 1 - int(floor(log10(m)))
  result = formatFloat(m, ffDecimal, decimals)
  result = result.strip(leading = false, chars = {'0'}).strip(leading = false, chars = {'.'})
  if result.len == 0:
    result = "0"
  result.add " m"

func countText(n: int): string =
  ## 1200 as "1 200".
  let digits = $n
  for i, c in digits:
    if i > 0 and (digits.len - i) mod 3 == 0:
      result.add ' '
    result.add c

func labelText(l: CrsLabel; fileName: string; fromHeader = false): string =
  if l.id.len > 0:
    l.name & " (" & l.id & ")"
  elif l.name.len > 0:
    "custom (" & l.name & ")"
  elif fromHeader:
    "custom (from " & fileName & "'s headers)"
  else:
    "custom"

func sourceText(r: CoordReport; fileName: string): string =
  labelText(r.source, fileName, r.sourceFromHeader)

func targetText(r: CoordReport; fileName: string): string =
  ## "NAD83 / Texas South Central (ftUS) (EPSG:2278), the project's system".
  if r.target.id.len > 0:
    labelText(r.target, fileName) & ", the project's system"
  else:
    "the project's system, " & labelText(r.target, fileName)

func stationsText(stations: seq[string]): string =
  ## "station 2001/101" or "stations a, b, c and 40 more (...)": at most 10 named.
  result = if stations.len == 1: "station " else: "stations "
  result.add stations[0 ..< min(stations.len, 10)].join(", ")
  if stations.len > 10:
    result.add " and " & $(stations.len - 10) & " more (the Import survey report lists them all)"

func accuracyPhrase(r: CoordReport; several: bool): string =
  ## "stated accuracy 0.15 m", or with several operations "worst stated accuracy 16 m
  ## (unknown for the 3 points ...)".
  result = if several: "worst stated accuracy " else: "stated accuracy "
  if r.worstAccuracy.isSome:
    result.add accuracyText(r.worstAccuracy.get)
    if r.unknownAccuracyPoints > 0:
      let n = r.unknownAccuracyPoints
      let which = if n == r.ballpark: "went through a ballpark operation"
        else: "went through an operation that states none"
      result.add " (unknown for the " & (if n == 1: "point that " else: $n & " points that ") &
        which & ")"
  else:
    result.add "unknown"

func transformedText(r: CoordReport; fileName: string): string =
  result = fileName & ": coordinates transformed from " & sourceText(r, fileName) &
    " to " & targetText(r, fileName) & ", by "
  if r.operations.len == 1:
    result.add r.operations[0] & ", " & accuracyPhrase(r, false)
  else:
    result.add $r.operations.len & " operations (" & r.operations.join("; ") & "), " &
      accuracyPhrase(r, true)
  result.add ": " & countText(r.points) & (if r.points == 1: " point." else: " points.")

func countsText(r: CoordReport; fileName: string): string =
  result = fileName & ": of " & countText(r.points) &
    (if r.points == 1: " point, " else: " points, ")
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

func wayText(r: CoordReport; w: BetterWay; fileName: string): string =
  let many = w.grids.len > 1
  var names: seq[string]
  var noUrl: seq[string]
  for g in w.grids:
    var about: seq[string]
    if g.packageName.len > 0:
      about.add "package " & g.packageName
    if g.openLicense:
      about.add "open licence"
    if g.url.len > 0:
      about.add g.url
    else:
      noUrl.add g.name
    names.add g.name & (if about.len > 0: " (" & about.join(", ") & ")" else: "")
  result = "Grid not found: " & names.join(" and ") & "."
  if w.accuracy.isSome:
    result.add " With " & (if many: "them " else: "it ") & fileName &
      " is transformed to a stated " & accuracyText(w.accuracy.get) & ";"
    result.add " without, viewSEG used " & r.operations.join("; ")
    if r.worstAccuracy.isSome:
      result.add ", stated to " & accuracyText(r.worstAccuracy.get)
    result.add "."
  if noUrl.len > 0:
    result.add " PROJ's database gives no download address for " & noUrl.join(" and ") & "."
  let it = if many: "them" else: "it"
  result.add (if noUrl.len == 0: " Download " & it & " from " &
      (if many: "the addresses above" else: w.grids[0].url) & " and put " & it & " in "
    else: " Put " & it & " in ")
  result.add "<project>/grids (this project) or <program folder>/grids (every project), " &
    "then import the survey again. viewSEG downloads nothing."

func coordWords*(report: CoordReport; fileName: string): seq[(Severity, string)] =
  ## The Messages lines for one file's report: the failure alone, or "same
  ## system" alone, or the transform, the counts of points that were not clean,
  ## and a line for each better way that needs missing grid files.
  if report.failure.len > 0:
    return @[(sevError, fileName & ": cannot transform from " &
      sourceText(report, fileName) & " to " & targetText(report, fileName) &
      ": " & report.failure & ". The survey was not imported.")]
  if report.sameSystem:
    return @[(sevInfo, fileName & " is in the project's system, " &
      labelText(report.target, fileName) & ": no transform.")]
  if report.operations.len > 0:
    result.add (sevInfo, transformedText(report, fileName))
  if report.ballpark > 0 or report.outsideArea > 0 or report.failed > 0:
    result.add (sevWarning, countsText(report, fileName))
  for w in report.better:
    result.add (sevWarning, wayText(report, w, fileName))
  if report.betterLeftOut > 0:
    result.add (sevWarning, countText(report.betterLeftOut) &
      (if report.betterLeftOut == 1: " more way needs" else: " more ways need") &
      " other grids (the Import survey report lists them)")
