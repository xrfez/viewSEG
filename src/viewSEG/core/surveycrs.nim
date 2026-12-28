## What a survey file's headers say of its coordinate system (`headCrsOf`),
## read from the start of the file only, as a proposal: **pure**, no
## coordinate library, nothing applied to a coordinate, and a datum the
## table (`crsnames`) lacks is named but proposes no code.
##
## - SPS: parseSEG's `crs` of H12 (datum), H18 (projection) and H19 (zone);
## - OGP P1/11: `parseCrsText` of the HC records, EPSG codes as stated;
## - P1/90: the text of H1400 and H1500; two that name different datums
##   propose nothing and set `datumsDisagree`;
## - SEG P1 (1983): "DATUM:", "SPHEROID:", "PROJECTION:" and "ZONE:" lines.
##
## `latLonOf` says whether the headers give the coordinates as angles (SPS
## H20 and H201 say degrees).
##
## `Placing` is the seam through which one survey file's points are put into
## the project's system (`place`, `finish`). The grid-aware `place` overloads
## then put geographic positions on a survey measuring grid in metres. The grid takes
## degrees only: `takesGrid` holds that rule, refuses every other unit of angle and
## converts none.
## **For job threads only**, as `core/coords` is. PROJ is reached through that module alone.
## A file that gives latitude and longitude and is to be placed into a system is refused in a
## build with no coordinate library, even when the two systems are the same code.

import std/[math, options, strutils]
import parseSEG
from processSEG/survey/measuregrid import GridDef, LonLat, initMeasureGrid, toGrid
import surveyread
from parseSEG/survey/cards import col, parseFortranFloat
import crsnames, join, coords, coordreport

func quoted(line: string): string =
  line.strip

func datumField(line: string): string =
  ## The datum name of a P1/90 H1400 or H1500 record: its columns 33 to 44
  ## (12 characters), trimmed. The layout is taken from the SPS H12 copy of
  ## it and was not checked against the P1/90 text. A name that runs past
  ## column 44 (non-blank in columns 44 and 45) is cut: nothing is read.
  if line.len > 44 and line[43] != ' ' and line[44] != ' ': ""
  elif line.len > 32: line[32 ..< min(line.len, 44)].strip
  else: ""

func setDatum(h: var HeadCrs; name: string) =
  h.datum = name
  h.datumEpsg = datumCodeOf(name)

proc fromSps(lines: openArray[string]; h: var HeadCrs) =
  var text = ""
  var names: seq[string]
  var unreadable = false # an H12 with content whose datum cannot be read
  var records = 0
  for line in lines:
    if line.len > 0 and line[0] in {'S', 'R', 'X', 'O'}: break
    if line.len > 0 and line[0] == 'H':
      text.add line & "\n"
      for id in ["H12", "H18", "H19"]:
        if line.startsWith(id) and (line.len == id.len or line[id.len] notin Digits):
          h.said.add quoted(line)
      if line.startsWith("H12") and (line.len == 3 or line[3] notin Digits):
        var n = ""
        try:
          let datum = readHeaderRecords(line & "\n").crs.datum
          n = datum.name.strip(chars = Whitespace + {';'})
        except CatchableError: discard
        if n.len > 0: names.add n
        elif not line[3 .. ^1].isEmptyOrWhitespace: unreadable = true
        inc records
  var c = CoordinateReference()
  try: c = readHeaderRecords(text).crs
  except CatchableError: discard # (header text never raises)
  for n in names:
    if plainName(n) != plainName(names[0]): h.datumsDisagree = true
  # with several H12 records, one that cannot be read counts against the rest
  if not h.datumsDisagree and not (records > 1 and unreadable): h.setDatum c.datum.name.strip(
      chars = Whitespace + {';'})
  h.projection = c.projection.name
  h.zone = c.projection.zone

proc fromP111(lines: openArray[string]; h: var HeadCrs) =
  var text = ""
  for line in lines:
    if line.startsWith("HC,"):
      text.add line & "\n"
      h.said.add quoted(line)
  var c = CoordinateReference()
  try: c = parseCrsText(text)
  except CatchableError: discard # (a header that says nothing)
  h.epsg = c.epsg
  h.setDatum c.datum.name
  if c.datum.epsg != 0:
    ## the code is the stronger statement: a code the table lacks proposes
    ## nothing, and a code and a name that name different datums disagree
    let byCode = datumCodeOfEpsg(c.datum.epsg)
    if byCode != 0 and h.datumEpsg != 0 and h.datumEpsg != byCode:
      h.datumsDisagree = true
      h.datumEpsg = 0
    else: h.datumEpsg = byCode
  h.projection = c.projection.name
  h.zone = c.projection.zone

proc fromP190(lines: openArray[string]; h: var HeadCrs) =
  ## H1400 and H1500 name the datum in their columns 33-44. Both naming the
  ## same one, or one record alone naming one, propose it; two that differ set
  ## `datumsDisagree`; one blank against one named, or a blank alone, name
  ## nothing (`said` says which record).
  var present: seq[(string, string)] # record id, datum field
  for line in lines:
    for id in ["H1400", "H1500"]:
      if line.startsWith(id):
        present.add (id, datumField(line))
        h.said.add quoted(line)
  var named: seq[string]
  for (id, d) in present:
    if d.len > 0: named.add d
    else: h.said.add id & " names no datum"
  if named.len == present.len and named.len > 0:
    for n in named:
      if plainName(n) != plainName(named[0]): h.datumsDisagree = true
    if not h.datumsDisagree: h.setDatum named[0]

proc fromSegP1(lines: openArray[string]; h: var HeadCrs) =
  ## SEG P1 (1983): "KEY: value" lines, the informal convention of its
  ## example header. The datum is named by "DATUM:"; "SPHEROID:" only says
  ## the ellipsoid and names a datum when it is the only one given.
  var datum, spheroid = ""
  for line in lines:
    let colon = line.find(':')
    if colon > 0:
      let key = line[0 ..< colon].strip.toUpperAscii
      let value = line[colon + 1 .. ^1].strip
      if value.len > 0:
        case key
        of "DATUM":
          if datum.len == 0: datum = value
          h.said.add quoted(line)
        of "SPHEROID":
          if spheroid.len == 0: spheroid = value
          h.said.add quoted(line)
        of "PROJECTION":
          if h.projection.len == 0: h.projection = value
          h.said.add quoted(line)
        of "ZONE":
          if h.zone.len == 0: h.zone = value
          h.said.add quoted(line)
        else: discard
  h.setDatum datum

proc headCrsOf*(head: string; kind: JoinFileKind; whole = false): HeadCrs =
  ## What the start of a survey file, `head` (its first `HeadBytes` or
  ## fewer), says of its coordinate system. `whole`: `head` is the whole
  ## file. Never raises: a file that says nothing gives an empty `HeadCrs`.
  let lines = headLines(head, whole)
  var ogp = false
  for line in lines:
    if line.startsWith("HC,1,"): ogp = true
  if ogp: fromP111(lines, result)
  else:
    case kind
    of jkSps: fromSps(lines, result)
    of jkP1:
      fromP190(lines, result)
      if result.datum.len == 0 and not result.datumsDisagree: fromSegP1(lines, result)

proc latLonOf*(head: string; kind: JoinFileKind; whole = false): bool =
  ## Whether the headers give the coordinates as angles (SPS H20: degrees, the
  ## only unit of angle read from a survey file's headers).
  headUnitOf(head, kind, whole).unit in {suDegrees, suArcSeconds, suDms}

# ------------------------------------------------------------------ placing --

type
  FilePlace* = object
    ## What a job needs to place one survey file's points.
    source*: Option[SourceCrs] ## the file's system; none: the headers name none
    target*: Option[CrsDef]    ## the project's or the run's system; none: nothing to place into
    gridFolders*: seq[string]  ## ordered paths the job checks for datum grids
    latLon*: bool              ## the file gives latitude and longitude only
    name*: string              ## the file's name, for messages
    headUnit*: HeadUnit        ## the header unit for conflict notes and measuring-grid placement
    headDatum*: string
      ## the datum the headers name when they state no system (as written); "" for none: said
      ## in the report when the file is taken to be in the target's system
    headDatumEpsg*: int ## the EPSG geographic code of `headDatum` from the table; 0 when it has none
    headCrs*: HeadCrs ## what the headers say of their system, kept on the layer as a proposal

  PlaceMode = enum
    pmNone   ## no target: points are counted and left as they are
    pmSame   ## the same system by code: counted, left as they are
    pmPlacer ## through the coordinate library (which also finds a same system)

  Placing* = object
    ## Places the points of one survey file, in as many parts as the reader hands over.
    ## Made per file on a job thread; the two buffers are reused across calls.
    fp: FilePlace
    mode: PlaceMode
    placer: Placer
    report: CoordReport ## of the modes that do not use the library
    xs, ys: seq[float]
    at: seq[int] ## the index in the part of each point in the buffers

proc labelOf(def: CrsDef): CrsLabel =
  ## A system as people read it: the library's facts (the unit and whether it is
  ## geographic come from its axes, never from the unit word the project keeps), with
  ## the name the project keeps for it. When the library cannot resolve the system (or
  ## the build has none) the label carries the def's own code and name, no unit and not
  ## geographic: a file drawn as read still has its words.
  result = CrsLabel(id: if def.custom: "" else: normalCode(def.code), name: def.name)
  when HaveCoords:
    try:
      result = crsFacts(def)
      if def.name.len > 0:
        result.name = def.name
    except CoordError:
      discard

func normal(def: CrsDef): CrsDef =
  result = def
  result.code = normalCode(def.code)

func identical(a, b: CrsDef): bool =
  ## The same code, spelled alike once normalised, or the same custom WKT. A differing WKT snapshot of the same
  ## code is not looked at here: the project-open check of the EPSG version handles it.
  (a.code.len > 0 and a.code == b.code and not a.custom and not b.custom) or
    (a.custom and b.custom and a.wkt.len > 0 and a.wkt == b.wkt)

func named(def: CrsDef): string =
  if def.code.len > 0 and def.name.len > 0: def.name & " (" & def.code & ")"
  elif def.code.len > 0: def.code
  elif def.name.len > 0: def.name
  else: "a custom system"

const
  NoDatumClause* = " gives latitude and longitude, and its headers name no datum: "
    ## What the refusal of a file that needs a system of its own says after the file's name.
  ChooseButton = "use Choose system... in the Files window."
    ## The no-datum refusal names this button. A file already on the map does not wait, so
    ## its refusal does not.
  ImportAgain = " Import the survey again to match them to the open file's traces."
    ## Added when the refusal is an import with a seismic file open: the user starts it again.

func noDatumWords*(names: openArray[string]; joined = false): string =
  ## The refusal of the latitude and longitude survey files `names` (one or more) whose
  ## headers name no datum, all in one sentence. It names the Files window's Choose
  ## system... button. `joined`: an import with a seismic file open, which the user starts
  ## again after the files load on the map.
  let tail = ChooseButton & (if joined: ImportAgain else: "")
  if names.len == 1:
    names[0] & NoDatumClause & tail
  else:
    names[0..^2].join(", ") & " and " & names[^1] &
      " give latitude and longitude, and their headers name no datum: " & tail

func onMapDatumWords*(name: string): string =
  ## The refusal of survey file `name`, already on the map, that gives latitude and
  ## longitude and names no datum. It does not wait, so this does not name the button.
  name & NoDatumClause & "it is already on the map, so its system is not chosen until " &
    "the survey is cleared (Project > Survey > Clear survey)."

func cannotLoadWords*(path, error: string): string =
  ## "Cannot load `path`: `error`.", with one period also when `error` ends in its own.
  var why = error
  why.removeSuffix('.')
  "Cannot load " & path & ": " & why & "."

func refusedForCrs*(error, name: string): bool =
  ## Whether `error`, why a load of survey file `name` failed, is the refusal of a file that
  ## gives latitude and longitude and names no datum: a system chosen for it lets it load.
  error.startsWith(name & NoDatumClause)

func refusedNotGeographic*(error: string): bool =
  ## Whether `error` is the refusal of a latitude/longitude file because the system the user
  ## chose for it is not a geographic one. A system the headers state is not this: that choice
  ## is not forgotten.
  "is not a geographic one" in error and "the system chosen for it" in error

proc refuseAngles(fp: FilePlace; src: Option[SourceCrs]) =
  ## A file that gives latitude and longitude is never placed on a guess: it needs a
  ## geographic system of its own. Raises `CoordError` with the refusal in words. A system
  ## the headers state, or one the file is taken to be in, that is not geographic stays
  ## refused and does not offer a choice. Only a system the user chose says to choose again.
  if src.isNone: raise newException(CoordError, noDatumWords([fp.name]))
  let def = src.get.def
  if not crsFacts(def).geographic:
    let which = case src.get.origin
      of coHeader: "the system its headers state"
      of coUser: "the system chosen for it"
      of coAssumed: "the system it is taken to be in"
    var words = fp.name & " gives latitude and longitude, but " & which &
      ", " & named(def) & ", is not a geographic one"
    if src.get.origin == coUser: words.add ": choose its datum"
    raise newException(CoordError, words & ".")

func baseGeographicCode*(wkt: string): int =
  ## The EPSG code of the geographic system a WKT2 text is based on (`BASEGEOGCRS`), or is
  ## itself (`GEOGCRS`, `GEODCRS`); 0 when the text names none.
  result = 0
  var at = wkt.find("BASEGEOGCRS[")
  if at < 0:
    for key in ["GEOGCRS[", "GEODCRS["]:
      if wkt.startsWith(key): at = 0
  if at >= 0:
    var depth = 0
    var quoted = false
    var i = at
    while i < wkt.len:
      let c = wkt[i]
      if quoted:
        if c == '"': quoted = false
      elif c == '"': quoted = true
      elif c == '[': inc depth
      elif c == ']':
        dec depth
        if depth <= 0: break
      elif depth == 1 and wkt.continuesWith("ID[\"EPSG\",", i):
        var j = i + 10
        var n = 0
        while j < wkt.len and wkt[j] in Digits and n <= 100_000_000:
          n = n * 10 + ord(wkt[j]) - ord('0')
          inc j
        if n in 1 .. 100_000_000: result = n
      inc i

proc targetDatumIsSame(target: CrsDef; headEpsg: int): bool =
  ## Whether the datum the headers name is the target's (their geographic codes).
  var wkt = target.wkt
  if wkt.len == 0:
    try: wkt = crsWkt(target)
    except CoordError: discard
  headEpsg != 0 and headEpsg == baseGeographicCode(wkt)

proc newPlacing*(fp: FilePlace): Placing =
  ## Raises `CoordError` when the library cannot make the transform (or the build has
  ## none and one is needed), and, for a file that gives latitude and longitude
  ## (`latLon`) and is to be placed into a system, when it has no source system or its
  ## source is not geographic.
  var fp = fp
  if fp.source.isSome:
    fp.source.get.def = normal(fp.source.get.def)
  if fp.target.isSome:
    fp.target = some(normal(fp.target.get))
  result.fp = fp
  var src = SourceCrs()
  var assumed = false
  if fp.latLon and fp.target.isSome:
    refuseAngles(fp, fp.source)
  if fp.source.isSome:
    src = fp.source.get
  elif fp.target.isSome:
    src = SourceCrs(def: fp.target.get, origin: coAssumed)
    assumed = true
  result.report.assumed = assumed
  if assumed and fp.headDatum.len > 0:
    result.report.headerDatum = fp.headDatum
    result.report.datumSame = targetDatumIsSame(fp.target.get, fp.headDatumEpsg)
  result.report.sourceFromHeader = src.origin == coHeader
  if fp.target.isNone:
    result.mode = pmNone
    result.report.noTarget = true
    if fp.source.isSome:
      result.report.source = labelOf(src.def)
  elif identical(src.def, fp.target.get):
    result.mode = pmSame
    result.report.sameSystem = true
    result.report.source = labelOf(src.def)
    result.report.target = labelOf(fp.target.get)
  else:
    result.mode = pmPlacer
    result.placer = newPlacer(src.def, fp.target.get, fp.gridFolders)

proc usable(x, y: float): bool {.inline.} =
  not (x.isNaN or y.isNaN)

proc gather(p: var Placing) =
  p.xs.setLen 0
  p.ys.setLen 0
  p.at.setLen 0

proc run(p: var Placing; label: proc (i: int): string; tableLabel: proc (i: int): string = nil;
    writtenCoordinates: proc (i: int): string = nil) =
  ## Places the gathered points, in the buffers, unless this mode leaves them.
  if p.mode == pmPlacer and p.xs.len > 0:
    p.placer.place(p.xs, p.ys, label, tableLabel, writtenCoordinates)
  elif p.mode != pmPlacer:
    inc p.report.points, p.xs.len

proc place*(p: var Placing; part: var SpsFile) =
  ## Places the points of `part` (SPS R and S records): their easting and northing
  ## become the system's, a point that fails becomes NaN in both. A record with no
  ## coordinates is left alone and counted. May be called for each part of a file;
  ## `finish` reports them all. Raises `CoordError`.
  p.gather()
  let pts = addr part.points
  for i in 0 ..< pts[].len:
    if usable(pts[][i].easting, pts[][i].northing):
      p.xs.add pts[][i].easting
      p.ys.add pts[][i].northing
      p.at.add i
    else:
      inc p.report.withoutCoordinates
  let at = addr p.at
  let label = proc (k: int): string =
    let r = addr pts[][at[][k]]
    r.lineName & "/" & r.pointName
  let tableLabel = proc (k: int): string =
    let r = addr pts[][at[][k]]
    if not r.line.isNaN or not r.point.isNaN:
      let line = if r.line.isNaN: r.lineName else: $r.line
      let point = if r.point.isNaN: r.pointName else: $r.point
      result = line & "/" & point
  p.run(label, tableLabel)
  if p.mode == pmPlacer:
    for k, i in p.at:
      pts[][i].easting = p.xs[k]
      pts[][i].northing = p.ys[k]

func p1Angle(raw: string; first, digits: int; unit: AngleUnit): string =
  # P1 packs the angle and hemisphere into the same field.
  let hemi = raw[first + digits + 5]
  if unit == auGrads:
    let value = parseFortranFloat(raw.col(first, first + digits + 5), 5).get(NaN)
    if not value.isNaN: result = $(if hemi in {'S', 'W'}: -value else: value)
  else:
    let degrees = raw.col(first, first + digits - 1).strip
    let minutes = raw.col(first + digits, first + digits + 1).strip
    let seconds = parseFortranFloat(raw.col(first + digits + 2, first + digits + 5), 2).get(0.0)
    result = (if degrees.len == 0: "0" else: degrees) & " " &
      (if minutes.len == 0: "0" else: minutes) & " " &
      (if seconds.isNaN: "0.0" else: $seconds) & " " & hemi

func p1WrittenCoordinates(r: P1Record): string =
  if r.raw.len >= 45 and r.angleUnit != auAuto:
    let unit = if r.angleUnit == auGrads: "grads" else: "DMS"
    let x = p1Angle(r.raw, 36, 3, r.angleUnit)
    let y = p1Angle(r.raw, 27, 2, r.angleUnit)
    if x.len > 0 and y.len > 0:
      result = x & " | " & y & " (" & unit & ")"

proc place*(p: var Placing; pf: var P1File) =
  ## Places the records of `pf`. With the file's `latLon` the input is each record's longitude and
  ## latitude (degrees, negative west and south, as parseSEG reads them) and the results
  ## go into its easting and northing; a record with neither is left alone and counted.
  ## Without it the input is the records' easting and northing, and a record with none
  ## is left alone and counted. With no target system nothing is written. Raises
  ## `CoordError`. The flagged table uses the angular fields as written in a P1 card.
  let latLon = p.fp.latLon
  for lf in pf.files.mitems:
    p.gather()
    let recs = addr lf.records
    for i in 0 ..< recs[].len:
      let r = addr recs[][i]
      let (x, y) = if latLon: (r.longitude, r.latitude) else: (r.easting, r.northing)
      if usable(x, y):
        p.xs.add x
        p.ys.add y
        p.at.add i
      else:
        inc p.report.withoutCoordinates
    let at = addr p.at
    let label = proc (k: int): string =
      let r = addr recs[][at[][k]]
      r.lineName & "/" & r.pointName
    let p1Angles = latLon and lf.format == pfP1
    let writtenCoordinates = proc (k: int): string =
      if p1Angles:
        result = p1WrittenCoordinates(recs[][at[][k]])
    p.run(label, writtenCoordinates = writtenCoordinates)
    if p.mode == pmPlacer or (latLon and p.mode == pmSame):
      for k, i in p.at:
        recs[][i].easting = p.xs[k]
        recs[][i].northing = p.ys[k]

iterator gridPoints(parts: var openArray[SpsFile]): var SpsPoint =
  for part in parts.mitems:
    for point in part.points.mitems:
      yield point

iterator gridPoints(file: var P1File; angles: bool): var P1Record =
  for part in file.files.mitems:
    for point in part.records.mitems:
      if not angles or usable(point.longitude, point.latitude):
        yield point

const DegreesOnly = ": the measuring grid takes degrees only."
  ## How every refusal of `takesGrid` ends.

func namesOtherUnit(h: HeadUnit): bool =
  ## Whether the headers name a unit that is not degrees: a unit known, or a word that is
  ## none (`said` quotes it: "\"seconds of arc\" (H20)").
  h.unit notin {suNotGiven, suDegrees} or (h.unit == suNotGiven and '"' in h.said)

proc takesGrid(p: Placing): bool =
  ## Whether this file's positions go on a measuring grid: its target is geographic.
  ## Holds the one rule of units there: a position reaches the grid as degrees, and
  ## nothing is converted to make it so. Degrees are what a transform into a target in
  ## degrees gives, what parseSEG makes of SEG P1 latitudes and longitudes (written as
  ## degrees, minutes and seconds or as grads), and a file's own numbers when its headers
  ## say degrees or name no unit. Raises `CoordError` with one sentence for the rest: a
  ## target whose angles are not degrees (grads; the library refuses such a system in a
  ## transform, so here it is the file's too), and a file read as it stands in a
  ## geographic system whose headers name another unit (a length, arc seconds, grads).
  ## Called before anything is placed, so a refused file is unchanged.
  let target = if p.mode == pmPlacer: p.placer.targetLabel else: p.report.target
  result = target.geographic
  if result:
    if target.unit != suDegrees:
      let unit = if target.unitName.len > 0: target.unitName else: "a unit that is not degrees"
      raise newException(CoordError, p.fp.name & " cannot be placed in " &
        named(p.fp.target.get) & ", which gives latitude and longitude in " & unit & DegreesOnly)
    # The numbers are angles as they stand when the file's system is geographic: the
    # target itself (the same system, or none named and taken to be in it) or another.
    let angles = p.mode != pmPlacer or p.fp.source.isNone or
      labelOf(p.fp.source.get.def).geographic
    # With `latLon` the headers say degrees (SPS) or parseSEG has made them (SEG P1,
    # whose H2000 is the unit of its grid columns, not of its angles).
    if angles and not p.fp.latLon and namesOtherUnit(p.fp.headUnit):
      raise newException(CoordError, p.fp.name & "'s headers give its coordinates in " &
        p.fp.headUnit.said & DegreesOnly)

template applyGrid(p: var Placing; grid: var Option[GridDef]; points: untyped) =
  var positions: seq[LonLat] = @[] # of the survey that centres the grid
  for point in points:
    if usable(point.easting, point.northing):
      # A longitude past 360 is no degrees, and the grid would wrap it to a false place.
      if abs(point.northing) < 90.0 and abs(point.easting) <= 360.0:
        if grid.isNone:
          positions.add LonLat(lon: point.easting, lat: point.northing)
      else:
        (point.easting, point.northing) = (NaN, NaN)
        inc p.report.failedOnGrid
  if positions.len > 0:
    grid = some(initSurveyGrid(p.fp.target.get, positions))
  if grid.isSome:
    p.report.placedUnit = suMetres
    let g = initMeasureGrid(grid.get)
    for point in points:
      if usable(point.easting, point.northing):
        let xy = toGrid(g, LonLat(lon: point.easting, lat: point.northing))
        (point.easting, point.northing) = xy
        if xy.x.isNaN:
          inc p.report.failedOnGrid
        elif abs(xy.x) > 180_000.0:
          # At this easting the length distortion reaches about 400 ppm.
          inc p.report.farFromMeridian

proc place*(p: var Placing; parts: var openArray[SpsFile]; grid: var Option[GridDef]) =
  ## Places SPS parts in the target system and onto `grid` in a geographic target.
  ## Pass all parts of the first survey together so their positions can centre an
  ## empty `grid`. Reuse the definition for later surveys in that target. Raises `CoordError`
  ## if the transform or grid cannot be made, and, before anything is placed, if the
  ## positions would not reach the grid as degrees (a system in grads, headers that name
  ## another unit). A point at or beyond a pole or past 360 degrees
  ## of longitude does not count for the centre; it, and a point outside the grid, becomes NaNs
  ## and is counted. With no other point an empty `grid` stays empty.
  let onGrid = p.takesGrid
  for part in parts.mitems:
    p.place(part)
  if onGrid: p.applyGrid(grid, gridPoints(parts))

proc place*(p: var Placing; file: var P1File; grid: var Option[GridDef]) =
  ## Places P1 records in the target system and onto `grid` in a geographic target.
  ## An empty `grid` is centred on the placed positions across the file. Raises
  ## `CoordError` if the transform or grid cannot be made, and, before anything is placed,
  ## if the positions would not reach the grid as degrees, as for SPS parts. Points no grid
  ## can hold are left off as for SPS parts, with NaNs in easting and northing.
  let onGrid = p.takesGrid
  p.place(file)
  if onGrid: p.applyGrid(grid, gridPoints(file, p.fp.latLon))

proc finish*(p: var Placing): CoordReport =
  ## Reports every point placed so far. A geographic target keeps its unit
  ## unless placement used a measuring grid, in which case the unit is metres.
  ## Raises `CoordError`.
  if p.mode == pmPlacer:
    result = p.placer.finish()
    result.withoutCoordinates = p.report.withoutCoordinates
    result.assumed = p.report.assumed
    result.sourceFromHeader = p.report.sourceFromHeader
  else:
    result = p.report
  result.placedUnit =
    if p.report.placedUnit == suMetres: suMetres
    elif p.fp.target.isSome: result.target.unit
    else: result.source.unit
  result.failedOnGrid = p.report.failedOnGrid
  result.farFromMeridian = p.report.farFromMeridian
  let head = p.fp.headUnit.unit
  if head != suNotGiven and result.source.unit != suNotGiven and head != result.source.unit and
      not result.source.geographic and not p.fp.latLon:
    result.unitConflict =
      if p.fp.headUnit.said.len > 0: p.fp.headUnit.said else: $head
