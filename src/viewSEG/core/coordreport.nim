## What a coordinate transform did, as plain data, and the words for it. **Pure:**
## no coordinate library; `core/coords` fills these types and the program shows
## them. A `CoordReport` says how many points went through, which went through a
## ballpark operation or failed (by label and original coordinates), the operations used
## and their stated accuracy, and which grid files would give a better one.

import std/[math, options, strutils]
import parseSEG/common/diagnostics
import ./[crsdef, surveyunit]
export crsdef, surveyunit

type
  CrsLabel* = object
    ## A system as people read it.
    id*: string       ## "EPSG:2278"; "" when it has none or is custom
    name*: string
    unit*: SurveyUnit ## the unit of its first axis
    unitName*: string ## the library's name of that unit, kept where `unit` is not given
    geographic*: bool ## longitude and latitude in angles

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

  FlaggedInput* = object
    ## A flagged station's coordinates before placement.
    x*, y*: float               ## X and Y handed to the placer before transformation.
    label*: string              ## Fallback label when the station lacks a written line or point.
    writtenCoordinates*: string ## Formatted X and Y when the file uses another representation.

  FlaggedStationRange* = object
    ## One survey file's flagged station rows in the Import survey report.
    path*: string     ## The survey file's path as imported.
    rows*: Slice[int] ## Indices of the station lines, after the headings.

  CoordReport* = object
    ## The outcome of placing one file's points, summed over its calls.
    source*, target*: CrsLabel
    sourceFromHeader*: bool                         ## the source system is what the file's headers say
    sameSystem*: bool                               ## source and target systems are equivalent
    points*: int
    ballpark*: int                                  ## points that went through a ballpark operation
    failed*: int                                    ## points that could not be transformed
    outsideArea*: int                               ## points outside the stated area of use of the operation used
    ballparkStations*, failedStations*: seq[string] ## their labels, all kept
    ballparkInput*, failedInput*: seq[FlaggedInput] ## In label order, until the worker discards them.
    flaggedStationTable: ref seq[string]            # shared by copies until the import takes the rows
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
    noTarget*: bool ## there was no system to place into: the points are as the file gives them
    assumed*: bool ## the file names no system: taken to be in the target's
    headerDatum*: string
      ## the datum the file's headers name when they state no system (as written); "" when
      ## they name none
    datumSame*: bool
      ## `headerDatum` is the datum of the target system (compared by its geographic code)
    unitConflict*: string
      ## what the file's headers say of its unit ("\"feet\" (H20)") when that is another
      ## unit than the source system's; "" when they agree or say nothing
    placedUnit*: SurveyUnit
      ## the positions' unit after placement. Grid placement uses metres. Other
      ## placement uses the target's unit, or without a target the source's unit, or
      ## arc seconds when the file's headers say so.
    withoutCoordinates*: int ## records that had no coordinates to place (left as they were)
    failedOnGrid*: int ## positions outside the usable measuring grid (set to NaNs)
    farFromMeridian*: int ## placed positions more than 180 km from the grid's meridian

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
    (if l.name.len > 0: l.name & " " else: "") & "(" & l.id & ")"
  elif l.name.len > 0:
    "custom (" & l.name & ")"
  elif fromHeader:
    "custom (from " & fileName & "'s headers)"
  else:
    "custom"

func sourceText*(r: CoordReport; fileName: string): string =
  ## The source system as people read it: "name (EPSG:code)", or "custom ...".
  labelText(r.source, fileName, r.sourceFromHeader)

func targetText(r: CoordReport; fileName: string): string =
  ## "NAD83 / Texas South Central (ftUS) (EPSG:2278), the project's system".
  if r.target.id.len > 0:
    labelText(r.target, fileName) & ", the project's system"
  else:
    "the project's system, " & labelText(r.target, fileName)

const StationSummaryLimit = 10

func stationName(label: string; input: seq[FlaggedInput]; i: int): string =
  let hasLabel = i < input.len and input[i].label.len > 0
  if hasLabel: input[i].label else: label

func stationsText(stations: seq[string]; moreHint: string; input: seq[FlaggedInput]): string =
  ## "station 2001/101" or "stations a, b, c and 40 more (...)": at most 10 named.
  result = if stations.len == 1: "station " else: "stations "
  for i in 0 ..< min(stations.len, StationSummaryLimit):
    if i > 0: result.add ", "
    result.add stationName(stations[i], input, i)
  if stations.len > StationSummaryLimit:
    result.add " and " & $(stations.len - StationSummaryLimit) & " more"
    if moreHint.len > 0: result.add " (" & moreHint & ")"

const FlaggedStationsHeading* = "Flagged stations in "
  ## Prefix of the first line of each file's flagged-station table.

func addFlaggedRows(table: var seq[string]; labels: seq[string]; coordinates: seq[FlaggedInput];
    flag, fileName: string) =
  for i in 0 ..< min(labels.len, coordinates.len):
    let xy = coordinates[i]
    let label = if xy.label.len > 0: xy.label else: labels[i]
    if label.len > 0:
      if table.len == 0:
        table.add FlaggedStationsHeading & fileName.multiReplace(("\r", " "), ("\n", " ")) &
          " (coordinates as read)"
        table.add "Line/point | Outcome | X | Y"
      let shown = if xy.writtenCoordinates.len > 0: xy.writtenCoordinates
                        else: $xy.x & " | " & $xy.y
      table.add label & " | " & flag & " | " & shown

func buildFlaggedStationTable*(r: var CoordReport; fileName: string) =
  ## Formats the heading and rows on the worker for a direct Import survey.
  var rows: seq[string] = @[]
  rows.addFlaggedRows(r.ballparkStations, r.ballparkInput, "ballpark", fileName)
  rows.addFlaggedRows(r.failedStations, r.failedInput, "failed", fileName)
  r.flaggedStationTable = nil
  if rows.len > 0:
    new(r.flaggedStationTable)
    r.flaggedStationTable[] = ensureMove(rows)

func keepSummaryNames(stations: var seq[string]; input: var seq[FlaggedInput]) =
  for i in 0 ..< min(stations.len, StationSummaryLimit):
    stations[i] = stationName(stations[i], input, i)
  input = @[]

func discardFlaggedInput*(r: var CoordReport) =
  ## Keeps the labels needed by the short summaries and releases the raw input arrays.
  ## The worker calls this after building the table if the report needs one.
  keepSummaryNames(r.ballparkStations, r.ballparkInput)
  keepSummaryNames(r.failedStations, r.failedInput)

func moveFlaggedStationWords*(words: var seq[string]; r: var CoordReport) =
  ## Appends the formatted table once. Copies of the report share the same rows,
  ## which are consumed when the Import survey report takes them.
  if r.flaggedStationTable != nil and r.flaggedStationTable[].len > 0:
    var rows = move r.flaggedStationTable[]
    r.flaggedStationTable = nil
    let first = words.len
    words.setLen(first + rows.len)
    for i in 0 ..< rows.len:
      words[first + i] = move rows[i]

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

func operationWords*(r: CoordReport): string =
  ## "<operation>, stated accuracy 2 m", or with several operations "3 operations (a; b;
  ## c), worst stated accuracy 16 m": how a transform was made. "" when none was run.
  if r.operations.len == 1:
    result = r.operations[0] & ", " & accuracyPhrase(r, false)
  elif r.operations.len > 1:
    result = $r.operations.len & " operations (" & r.operations.join("; ") & "), " &
      accuracyPhrase(r, true)

func transformedText(r: CoordReport; fileName: string): string =
  result = fileName & ": coordinates transformed from " & sourceText(r, fileName) &
    " to " & targetText(r, fileName) & ", by " & operationWords(r)
  result.add ": " & countText(r.points) & (if r.points == 1: " point." else: " points.")

func countsText(r: CoordReport; fileName, moreHint: string): string =
  result = fileName & ": of " & countText(r.points) &
    (if r.points == 1: " point, " else: " points, ")
  var parts: seq[string]
  if r.ballpark > 0:
    parts.add countText(r.ballpark) & " went through a ballpark operation (datum " &
      "differences ignored: errors of up to hundreds of metres): " &
      stationsText(r.ballparkStations, moreHint, r.ballparkInput) & "."
  if r.outsideArea > 0:
    parts.add countText(r.outsideArea) & (if r.outsideArea == 1: " lies" else: " lie") &
      " outside the stated area of use of the operation used."
  if r.failed > 0:
    parts.add countText(r.failed) & " could not be transformed and " &
      (if r.failed == 1: "is" else: "are") & " left off the map: " &
      stationsText(r.failedStations, moreHint, r.failedInput) & "."
  result.add parts.join(" ")

func mapImportFlagWords*(r: CoordReport; fileName: string): string =
  ## The coordinate warnings in a map-only import report, naming up to ten stations per kind
  ## by line and point, using their numeric values when needed.
  if r.ballpark > 0 or r.outsideArea > 0 or r.failed > 0:
    result = countsText(r, fileName, "")

func wayText(r: CoordReport; w: BetterWay; fileName: string; mapLoad = false): string =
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
    (if mapLoad: "then load the file again. " else: "then import the survey again. ") &
    "viewSEG downloads nothing."

func unitConflictWords(r: CoordReport; fileName: string): seq[(Severity, string)] =
  if r.unitConflict.len > 0:
    result.add (sevWarning, fileName & "'s headers say " & r.unitConflict &
      (if r.assumed: ", but the system it is taken to be in, "
        else: ", but the system chosen for it, ") & sourceText(r, fileName) & ", is in " &
      $r.source.unit & ": the system's unit is used.")

func coordWords*(report: CoordReport; fileName: string;
    mapLoad = false): seq[(Severity, string)] =
  ## The Messages lines for one file's report: the failure alone, or "same
  ## system" alone, or the transform, the counts of points that were not clean,
  ## and a line for each better way that needs missing grid files. The line that names the
  ## system says when positions are on the measuring grid. Measuring-grid warnings
  ## count positions outside the grid and positions more than 180 km from the meridian.
  ## Short station lists give line and point, using numeric values when needed. With `mapLoad`
  ## the file was loaded for the map only, and the lists end with any remaining station count.
  if report.failure.len > 0:
    return @[(sevError, fileName & ": cannot transform from " &
      sourceText(report, fileName) & " to " & targetText(report, fileName) &
      ": " & report.failure & ". " &
      (if mapLoad: "The file was not loaded." else: "The survey was not imported."))]
  if report.noTarget:
    if report.source.id.len > 0 or report.source.name.len > 0:
      result.add (sevInfo, fileName & " is in " & sourceText(report, fileName) &
        (if report.sourceFromHeader: ", as its headers say" else: "") &
        "; the project has no coordinate system, so its coordinates are drawn as they " &
        "are. Choose the project's system (Project window) to have surveys in other " &
        "systems transformed.")
    result.add unitConflictWords(report, fileName)
    return
  if report.farFromMeridian > 0:
    result.add (sevWarning, fileName & ": " & countText(report.farFromMeridian) &
      (if report.farFromMeridian == 1: " survey point lies" else: " survey points lie") &
      " more than 180 km east or west of the measuring grid's meridian.")
  if report.failedOnGrid > 0:
    let points = if report.failedOnGrid == 1: " survey point" else: " survey points"
    result.add (sevWarning, fileName & ": " & countText(report.failedOnGrid) &
      points & " could not be placed on the measuring grid and " &
      (if report.failedOnGrid == 1: "is" else: "are") & " left off the map.")
  # An empty file, or one whose points were all left off, has nothing on the grid.
  let onGrid = report.target.geographic and report.placedUnit == suMetres and
    report.points > report.failed + report.failedOnGrid
  let gridWords = if onGrid: " Its positions are on the measuring grid in metres." else: ""
  if report.sameSystem:
    if report.assumed and report.headerDatum.len > 0:
      if report.datumSame:
        result.add (sevInfo, fileName & "'s headers name " & report.headerDatum &
          ", the datum of " & labelText(report.target, fileName) & ": taken to be in it." &
          gridWords)
      else:
        result.add (sevWarning, fileName & "'s headers name " & report.headerDatum &
          "; the project is in " & labelText(report.target, fileName) &
          (if onGrid: ". The survey is placed on the measuring grid using the project's system."
            elif report.failedOnGrid > 0: "."
            else: ". The coordinates are drawn as they are, not converted."))
    elif report.assumed:
      result.add (sevInfo, fileName & "'s headers name no coordinate system: taken to " &
        "be in " & labelText(report.target, fileName) & "." & gridWords)
    else:
      result.add (sevInfo, fileName & " is in the project's system, " &
        labelText(report.target, fileName) &
        (if onGrid: "." & gridWords else: ": no transform."))
    result.add unitConflictWords(report, fileName)
    return
  if report.operations.len > 0:
    result.add (sevInfo, transformedText(report, fileName) & gridWords)
  if report.ballpark > 0 or report.outsideArea > 0 or report.failed > 0:
    let moreHint = if mapLoad: "" else: "the Import survey report lists them all"
    result.add (sevWarning, countsText(report, fileName, moreHint))
  result.add unitConflictWords(report, fileName)
  for w in report.better:
    result.add (sevWarning, wayText(report, w, fileName, mapLoad))
  if report.betterLeftOut > 0:
    result.add (sevWarning, countText(report.betterLeftOut) &
      (if report.betterLeftOut == 1: " more way needs" else: " more ways need") &
      " other grids (" &
      (if mapLoad: "the Messages list names them" else: "the Import survey report lists them") &
      ")")
