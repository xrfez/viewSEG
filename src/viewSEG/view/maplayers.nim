## The map's view models: the layers it draws, each with its colour and
## shape; the highlight (the points of the trace under the pointer in the
## plot, of the selection, and of the gather on show); the point under the
## map's own pointer and what the map says of it; what a click on a point
## does (shows its record, or selects it); and the coordinates and units the
## status bar shows. Toolkit-neutral: the frontend draws what these say.
##
## **Layers** (`mapLayers`), drawn in this order: the survey files'
## receivers, then their sources, as filled discs (sources over receivers);
## the open files' own receivers and sources (their traces' coordinates), as
## rings, so where they
## agree with the survey files each disc sits in a ring and where they do
## not both show; the highlight on top. Each can be hidden, and so can each
## group of them as a whole: the survey files are the **Preplot** (what the
## survey planned), the open files' own positions the **Recorded** (what
## the seismic files say, as their headers give them or as a join made
## them), so that planned against recorded reads at a glance.
##
## **Colours** (`mapInk`): the plot's background (paper by default, or the
## theme's, as the plot window's colour scheme says), sources and receivers
## in the theme's `source` and `receiver` roles (its red, and its blue or
## green: `deriveRoles`), each made readable on the background; the
## hovered points in the highlight colour and the selected ones in the
## `selected` colour, as in the plot; the receivers of the record on show in a
## darker shade of the receivers' colour, its source larger and outlined.

import std/[algorithm, hashes, intsets, math, os, sets, strutils]
from parseSEG import GatherKind, gkReceiver, gkUnknown, known, recordsAt, stationKey
import ../core/[geometry, optiondocs, shotlog, shotselect, state]
export optiondocs.filterLabel, optiondocs.roleName
import plotink, shotlogwords, theme

type
  MapShape* = enum
    msDisc = "disc"       ## a filled disc: a survey file's point
    msRing = "ring"       ## a ring: an open file's own position
    msDiamond = "diamond" ## a filled diamond: a shot of a shot log

  MapInk* = object
    ## The map's colours.
    background*: Rgba
    roles*: array[PointRole, Rgba] ## sources, receivers
    shotLog*: Rgba
      ## a shot log's shots: the sources' and the receivers' colours halfway, so
      ## the theme gives it a hue of its own (a diamond, apart from the discs and rings)
    hover*: Rgba ## the points under the pointer, in the map or in the plot
    selected*: Rgba ## the selected points
    outline*: Rgba ## round the highlighted points: the background's opposite
    active*: Rgba
      ## the receivers of the record on show: the receivers' colour, darker
      ## on paper (on a dark background lighter, or darker where they are
      ## light already), so the spread shows as a whole

  MapLayerView* = object
    ## One layer of the map, as the frontend draws and lists it.
    key*: MapLayerKey
    layer*: SurveyLayerId ## `NoSurveyLayer` for the highlight
    role*: PointRole
    group*: MapGroup      ## its group in the Layers list (the highlight: none, `mgPreplot`)
    name*: string         ## "Receivers of line3.rps"
    file*: string         ## the file's name; "" for the highlight
    points*: int
    colour*: Rgba
    shape*: MapShape
    shown*: bool          ## drawn: its own toggle on and its group shown
    own*: bool            ## its own toggle (the Layers list's tick, also while its group is hidden)
    spacing*: float64     ## how far apart its points typically are (`core/maplod`)
    scale*: float32       ## the size scale of its items (1: automatic), from the layer's row

  MapHighlight* = object
    ## The points the map highlights.
    hovered*: seq[PointRef]  ## of the trace under the pointer in the plot
    selected*: seq[PointRef] ## selected on the map, and of the selected traces

  PointInfo* = object
    ## What the map says of a point: a title and lines under it.
    title*: string
    lines*: seq[string]

const
  MaxHighlighted* = 200_000 ## selected points drawn at most
  MinMarker* = 2'f32        ## the smallest disc, pixels at 100 %: points crowded on the screen
  DiamondMin* = 5'f32       ## the smallest diamond of a shot log's shot, pixels at 100 %
  MaxMarker* = 5'f32        ## the largest disc: points far apart on the screen
  RingRoom* = 4'f32         ## how much wider than its disc an open file's ring is
  InfoRecords = 6           ## records named one by one in a point's information

func mapInk*(t: Theme; colours: PlotColours; custom = CustomColours()): MapInk =
  ## The map's colours in theme `t`, on the background of the plot's colour
  ## scheme `colours`.
  let plot = plotInk(t, DisplaySettings(colours: colours, custom: custom))
  let bg = plot.background
  result = MapInk(background: bg, hover: plot.wiggle.hover, selected: plot.wiggle.selected,
    outline: (if luminance(bg) > 0.18: PaperInk else: PaperBackground))
  result.roles[prSource] = readableOn(t.roles[rlSource], bg)
  result.roles[prReceiver] = readableOn(t.roles[rlReceiver], bg)
  result.shotLog = readableOn(mix(t.roles[rlSource], t.roles[rlReceiver], 0.5), bg)
  # Toward the outline (darker on paper); where the receivers are close to
  # it already (light receivers on a dark map), toward the background.
  let rcv = result.roles[prReceiver]
  let (toOutline, toBackground) = (mix(rcv, result.outline, 0.45),
    readableOn(mix(rcv, bg, 0.45), bg))
  result.active = if deltaE(toOutline, rcv) >= deltaE(toBackground, rcv): toOutline
                  else: toBackground

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func layerShown*(st: AppState; l: SurveyLayer; r: PointRole): bool {.inline.} =
  ## Whether the map draws role `r` of survey layer `l` (and finds its
  ## points under the pointer and in a box): its own toggle on, its group
  ## (Preplot, Recorded) not hidden.
  st.map.drawn(st.settings.map.hiddenGroups, l, r)

func mapLayers*(st: AppState; ink: MapInk): seq[MapLayerView] =
  ## The map's layers, in the order they are drawn (`mapLayers` above), the
  ## highlight last. Each is in its group: the survey files' points in the
  ## Preplot, the open files' own positions (as their headers give them, or
  ## as a join made them) in the Recorded.
  for origin in [loSurveyFile, loTraces, loShotLog]:
    for r in [prReceiver, prSource]:
      for i in 0 ..< st.survey.layers.len:
        # An alias, not a copy: a layer of a million points is 100 MB.
        template l: untyped = st.survey.layers[i]
        if l.origin == origin and l.points[r].len > 0:
          let key = l.keyOf(r)
          let joined = origin == loTraces and st.joinedOf(l.session) >= 0
          result.add MapLayerView(key: key, layer: l.id, role: r, group: l.groupOf,
            file: l.name, points: l.points[r].len,
            colour: (if origin == loShotLog: ink.shotLog else: ink.roles[r]),
            shown: st.layerShown(l, r), own: st.map.shown(key), scale: st.map.scaleOf(key),
            spacing: l.levels[r].spacing, shape: (case origin
            of loTraces: msRing
            of loSurveyFile: msDisc
            of loShotLog: msDiamond),
            name: layerName(key.kind, r, l.name, joined))
  result.add MapLayerView(key: HighlightKey, name: layerName(mlHighlight, prSource, "", false),
    colour: ink.hover, shape: msDisc,
    shown: st.map.shown(HighlightKey), own: st.map.shown(HighlightKey), scale: 1)

func markerSize*(spacing, pixel: float64): float32 =
  ## The diameter, in pixels at 100 %, of a survey file's point whose
  ## layer's points are typically `spacing` apart, on a map where a pixel at
  ## 100 % is `pixel` survey units: `MaxMarker` where they are far apart on
  ## the screen, smaller as they crowd, down to `MinMarker`, so lines of
  ## points stay lines when zoomed out.
  if not (spacing > 0 and pixel > 0): return MaxMarker
  clamp(float32(spacing / pixel * 0.9), MinMarker, MaxMarker)

func scaled*(size, scale: float32): float32 {.inline.} =
  ## `size`, a marker's automatic diameter, times the layer's size `scale`
  ## (after the clamp of `markerSize`, so the scale can go past `MaxMarker`).
  size * scale

func ringSize*(spacing, pixel: float64): float32 =
  ## The diameter of an open file's ring round a point: its disc's and
  ## `RingRoom` more; below `MaxMarker` it is drawn as a disc (a ring that
  ## small is a blot).
  markerSize(spacing, pixel) + RingRoom * (markerSize(spacing, pixel) - MinMarker) /
    (MaxMarker - MinMarker)

func itemSize*(l: MapLayerView; pixel: float64): float32 =
  ## The diameter, pixels at 100 %, of the items layer `l` draws on a map
  ## where a pixel at 100 % is `pixel` survey units: the automatic size of
  ## its shape times its size scale.
  case l.shape
  of msRing: ringSize(l.spacing, pixel).scaled(l.scale)
  of msDiamond: max(markerSize(l.spacing, pixel), DiamondMin).scaled(l.scale)
  of msDisc: markerSize(l.spacing, pixel).scaled(l.scale)

func highlightOf*(st: AppState): MapHighlight =
  ## The points of the trace under the pointer in the plot (`hoverAt`, as
  ## `core` found them), and those selected (on the map, and of the selected
  ## traces; at most `MaxHighlighted`), each once.
  template sel: untyped = st.selection # an alias: a `let` copies the selection
  for p in sel.hoverAt:
    if st.survey.find(p.layer) >= 0: result.hovered.add p
  # The points selected are each once already (`pointKeys`); those of the
  # selected traces are told from them by that set, not one made again (a
  # box of half a million points took a frame).
  var seen: IntSet
  var last = (NoSurveyLayer, false)
  result.selected = newSeqOfCap[PointRef](sel.points.len)
  for p in sel.points:
    if p.layer != last[0]: last = (p.layer, st.survey.find(p.layer) >= 0)
    if last[1]: result.selected.add p
  for t in sel.selected:
    if result.selected.len >= MaxHighlighted: break
    for p in st.survey.tracePointsOf(t):
      if p.key notin sel.pointKeys and not seen.containsOrIncl(p.key):
        result.selected.add p

proc activePoints*(st: AppState): array[PointRole, seq[PointRef]] =
  ## Where the traces of the gather on show were recorded, by role, each
  ## point once (`recordPoints`): in a shot record its source and the
  ## receivers it recorded at, in every layer; for a record whose headers
  ## name no station, the stations its relation file plans for it. The map
  ## always marks them.
  let g = st.selection.activeGather
  let i = st.findSession(g.file)
  if i < 0 or g.gather notin 0 ..< st.sessions[i].gathers.len: return
  let s = st.sessions[i]
  # A record whose headers name no station: the survey files' station at its
  # own place stands in, in the domain of its kind (never its record number).
  let domain = st.shownDomain
  let placed = st.shownPlace(s, g.gather, domain)
  for p in st.survey.recordPoints(s.base, s.gathers[g.gather].traces, domain,
      placed.station, placed.found, st.madeRelations(domain)):
    result[p.role].add p

func recordKind(st: AppState; trace: int): (bool, GatherKind) =
  ## The kind of the gather that holds survey-wide trace `trace`; false when
  ## no open file has it.
  let i = st.findTrace(trace)
  if i < 0: return (false, gkUnknown)
  let s = st.sessions[i]
  let g = s.gatherOf(trace - s.base)
  if g < 0: (false, gkUnknown) else: (true, s.gathers[g].kind)

func opensRecord*(st: AppState; p: PointRef): bool =
  ## Whether a click on map point `p` shows its record (`ckShowPoints`)
  ## rather than selecting it: a source whose traces are in a record of an
  ## open file that is not a receiver gather (its shot record), or a
  ## receiver whose traces form a receiver gather; a survey file's source
  ## no open file's trace was recorded at whose record a file of the folder
  ## listed holds.
  let at = st.survey.find(p.layer)
  if at >= 0 and st.survey.layers[at].origin == loShotLog: return false # a click selects it
  let traces = st.survey.tracesAt(p)
  if traces.len == 0: return p.role == prSource and st.shots.shotsAt(p).len > 0 # a listed file's
  let (found, kind) = st.recordKind(traces[0])
  found and (if p.role == prSource: kind != gkReceiver else: kind == gkReceiver)

func stationRole*(st: AppState; panelIndex: int): PointRole =
  ## The station `M` selects on the map for a trace of `panels[panelIndex]`:
  ## its receiver, or in a receiver gather its source.
  if panelIndex >= 0 and st.panels[panelIndex].kind == gkReceiver: prSource else: prReceiver

func stationsOf*(st: AppState; traces: openArray[int]; role: PointRole): seq[PointRef] =
  ## The points of `role` that survey-wide traces `traces` were recorded at,
  ## each once: the hovered trace's as `core` found them with its keys
  ## (`hoverAt`), the others' as their files' traces layers have them.
  var seen: IntSet
  for t in traces:
    let pts = if t == st.selection.hover: st.selection.hoverAt else: st.survey.tracePointsOf(t)
    for p in pts:
      if p.role == role and p.key notin seen:
        seen.incl p.key
        result.add p

func positionOf*(st: AppState; p: PointRef): MapPoint =
  ## Where point `p` is; NaN when its layer is gone.
  let i = st.survey.find(p.layer)
  if i < 0 or p.point notin 0 ..< st.survey.layers[i].points[p.role].len:
    return mapPoint(NaN, NaN)
  let ix = addr st.survey.layers[i].points[p.role].index
  mapPoint(ix[].x(p.point), ix[].y(p.point))

func pointsAt*(st: AppState; at: MapPoint; radius: float64): seq[PointRef] =
  ## The point of a shown layer nearest `at`, no farther than `radius`
  ## (survey units), first; then the points of the other shown layers on
  ## the same spot (within a hundredth of `radius`): a survey file's
  ## receiver and the open file's own, say. None when no point is that near.
  var best = -1.0
  var found: seq[(float64, PointRef)]
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i] # (`for l in` would copy every layer)
    for r in PointRole:
      if st.layerShown(l, r):
        let q = l.points[r].index.nearest(at.x, at.y, radius)
        if q >= 0:
          let d = hypot(l.points[r].index.x(q) - at.x, l.points[r].index.y(q) - at.y)
          found.add (d, PointRef(layer: l.id, role: r, point: q))
          if best < 0 or d < best: best = d
  if best < 0: return
  var first = -1
  for i, (d, _) in found:
    if first < 0 and d == best: first = i
  let here = st.positionOf(found[first][1])
  result.add found[first][1]
  for i, (_, p) in found:
    if i != first:
      let q = st.positionOf(p)
      if hypot(q.x - here.x, q.y - here.y) <= radius / 100: result.add p

func pointsIn*(st: AppState; box: Bounds): seq[PointRef] =
  ## The points of the shown layers in `box` (survey coordinates).
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    for r in PointRole:
      if st.layerShown(l, r):
        for q in l.points[r].index.within(box):
          result.add PointRef(layer: l.id, role: r, point: q)

func surveyUnit*(st: AppState): SurveyUnit =
  ## The unit of the survey's coordinates, as the data say it, never guessed:
  ## the one the user confirmed when joining a file with its survey files,
  ## else the first survey file's that says (SPS H20 and H201: `feet` with
  ## 0.3048006096 m a unit is US survey feet), else the first open seismic
  ## file's headers' (SEG-Y's measurement system, a CRS); not given when
  ## nothing says (`unitSources`; when they disagree, `unitsDisagree` says
  ## so in the Layers list and the messages).
  let all = st.unitSources
  if all.len > 0: all[0].unit else: suNotGiven

func unitsOf*(st: AppState): string =
  ## The survey's unit as the status bar writes coordinates: "m", "ft" or
  ## "ftUS" (`surveyUnit`); "" when nothing says.
  st.surveyUnit.abbreviation

func shownLengths*(st: AppState): tuple[unit: SurveyUnit; factor: float64] =
  ## The unit the scale bar and the ruler state lengths in, and what a length
  ## in the survey's units is multiplied by to be in it: the survey's own
  ## (1), or the one the map's settings choose, converted exactly (1 ft =
  ## 0.3048 m, 1 ftUS = 1200/3937 m) when the survey's unit is a length; the
  ## survey's own when it is not known (nothing to convert from).
  let u = st.surveyUnit
  let want = case st.settings.map.lengths
    of dlSurvey: u
    of dlMetres: suMetres
    of dlFeet: suFeet
    of dlUsFeet: suUsFeet
  if want == u or metresPerUnit(u).isNaN: (u, 1.0)
  else: (want, metresPerUnit(u) / metresPerUnit(want))

func fixed(x: float64; decimals: int): string =
  if x.isNaN: ""
  elif decimals <= 0: formatFloat(round(x), ffDecimal, 0).strip(leading = false, chars = {'.'})
  else: formatFloat(x, ffDecimal, decimals)

func coordinatesText*(at: MapPoint; perPixel: float64; units: string): string =
  ## The pointer's coordinates as the status bar shows them: "E 1833476.1
  ## N 417000.8 ft", to a pixel's step.
  let d = decimalsFor(perPixel)
  "E " & fixed(at.x, d) & "   N " & fixed(at.y, d) & (if units.len > 0: " " & units
    else: "  (units not given)")

func lengthUnitName*(u: SurveyUnit): string =
  ## The unit a length is stated in, as the ruler's tooltip names it.
  case u
  of suMetres: "metres (m)"
  of suFeet: "feet (ft)"
  of suUsFeet: "US survey feet (ftUS)"
  of suNotGiven: "the survey's units"
  of suDegrees: "degrees"
  of suArcSeconds: "arc seconds"
  of suDms: "degrees, minutes and seconds"

type
  MapRuler* = object
    ## The map's one ruler, on or off. On, the button is lit and a plain
    ## drag measures. A line, when one is drawn, runs from `a` to `b`
    ## (`shown`). Off, there is no line.
    on*: bool
    shown*: bool
    a*, b*: MapPoint

proc placeRuler*(r: var MapRuler; a, b: MapPoint) =
  ## A measure draws the line and turns the ruler on, whichever way it
  ## was started (Ctrl+drag, or a plain drag while it is already on).
  r.on = true
  r.shown = true
  r.a = a
  r.b = b

proc clickRuler*(r: var MapRuler) =
  ## The button. Off turns measure mode on, with no line. On turns it off
  ## and clears the line, so the next one starts fresh.
  if r.on: r = MapRuler()
  else: r.on = true

proc endRulerLine*(r: var MapRuler) =
  ## Escape ends the line. The mode stays, so the button stays lit and the
  ## next plain drag still measures.
  r.shown = false
  r.a = MapPoint()
  r.b = MapPoint()

func rulerReading*(distance: float64; lengths: tuple[unit: SurveyUnit; factor: float64]): string =
  ## The ruler's length: `distance` (survey units) in the unit lengths are
  ## shown in, with that unit's short name (`m`, `ft`, `ftUS`). An unknown
  ## unit keeps the survey's number and names no unit (never "units").
  let n = distance * lengths.factor
  let num = if n == round(n) and abs(n) < 1e15: $int64(n)
            else: formatFloat(n, ffDecimal, (if abs(n) >= 10: 1 else: 2))
  let u = lengths.unit.abbreviation
  if u.len == 0: num else: num & " " & u

func lengthText*(length: float64; units: string): string =
  ## A length as the scale bar and the ruler write it: "500 ft", "1.25 km"
  ## in metres from 1 km on.
  let u = if units.len > 0: units else: "units"
  if units == "m" and length >= 1000:
    let km = length / 1000
    (if km == round(km) and km < 1e15: $int64(km) else: formatFloat(km, ffDecimal, 2)) & " km"
  elif length == round(length) and abs(length) < 1e15: $int64(length) & " " & u
  else: formatFloat(length, ffDecimal, (if length >= 10: 1 else: 2)) & " " & u

func stationText(s: Station): string =
  if not s.known: return "no station"
  func num(x: float64): string =
    if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 2)
  "line " & num(s.line) & ", point " & num(s.point) &
    (if s.index > 1: ", index " & $s.index else: "")

proc recordsText(st: AppState; traces: openArray[int]): string =
  ## "12 traces in 3 records: FFID 12900, 12901, 12902" for survey-wide
  ## traces of the open files.
  var names: seq[(bool, string)] # an FFID, or a place in the file
  var seen: IntSet
  var records = 0
  for t in traces:
    let i = st.findTrace(t)
    if i >= 0:
      let s = st.sessions[i]
      let g = s.gatherOf(t - s.base)
      let key = i * 1_000_000_000 + g
      if g >= 0 and key notin seen:
        seen.incl key
        inc records
        if names.len < InfoRecords:
          let f = s.records[g].record
          names.add (if abs(f) < 1e15: (true, $int64(f)) else: (false, "record " & $(g + 1)))
  result = plural(traces.len, "trace", "traces")
  if records > 0:
    var all = true
    for (ffid, _) in names: all = all and ffid
    var parts: seq[string]
    for (ffid, text) in names: parts.add (if ffid and not all: "FFID " & text else: text)
    result.add " in " & plural(records, "record", "records") & ": " &
      (if all: "FFID " else: "") & parts.join(", ") & (if records > names.len: ", ..." else: "")

func elided*(name: string; most = 44): string =
  ## `name`, its middle given up for "..." when it is longer than `most`
  ## characters (survey files often have long names that end in what tells
  ## them apart).
  if name.len <= most: name
  else: name[0 ..< most - most div 3 - 3] & "..." & name[^(most div 3) .. ^1]

func merged*(infos: openArray[PointInfo]): seq[PointInfo] =
  ## What is said of several points on one spot (a survey file's receiver
  ## and the open file's own): each line once, and a title only where it
  ## names another point.
  var seen: seq[string]
  for i in infos:
    var m = PointInfo(title: if i.title in seen: "" else: i.title)
    seen.add i.title
    for l in i.lines:
      if l notin seen:
        m.lines.add l
        seen.add l
    if m.title.len > 0 or m.lines.len > 0: result.add m

func shotName*(place: ShotPlace): string =
  ## A listed record as the map names it: "shot-3.sgy (FFID 1003)".
  elided(place.path.extractFilename) & (if abs(place.record) < 1e15 and
    place.record == round(place.record): " (FFID " & $int64(place.record) & ")" else: "")

func shotLines*(st: AppState; p: PointRef): seq[string] =
  ## For a survey file's source whose record a file of the folder listed
  ## holds: "Shot in the folder: shot-3.sgy (FFID 1003)"; for several, the
  ## latest first (`ShotIndex.points`, what a click shows), each other on a
  ## line of its own ("also in ..."), and where the others are; none for
  ## another point.
  let places = st.shots.shotsAt(p)
  if places.len == 0: return
  result.add "Shot in the folder: " & places[0].shotName
  for k in 1 ..< min(places.len, 3): result.add "  also in " & places[k].shotName
  if places.len > 3: result.add "  and " & $(places.len - 3) & " more"
  if places.len > 1: result.add "A click shows the newest" # (the menu lists each)

const ShotIdentity = [crSailLine, crSourceLine, crShotPoint, crPointIndex, crFileNumber,
  crSequence, crGpsMicros, crTime, crStatus]
  ## the columns that say which shot a row is, as the column map names them

func shotLogRows(st: AppState; l: SurveyLayer; point: int): seq[string] =
  ## The identifying cells of the first row at `point` of shot log layer `l`, as
  ## "column: value" (the column's header, or its role's name when it has none).
  for i in 0 ..< st.shotLogCount:
    if st.shotLogId(i) == l.shotLog:
      for row in l.shotRows(point):
        let map = st.shotLogMap(i)
        for role in ShotIdentity:
          for col, r in map.roles:
            let cell = st.shotCell(i, row, col)
            if r == role and cell.len > 0:
              let name = st.shotLogColumn(i, col)
              result.add (if name.len > 0: name else: $role) & ": " & cell
        return

proc shotTakes(st: AppState; l: SurveyLayer; point: int): seq[string] =
  ## For a shot taken more than once ("Taken 2 times"), when each was: the log's times.
  let rows = l.rowsAtPoint(point, st.shotIndexOf(l.shotLog))
  let i = st.findShotLog(l.shotLog)
  if rows.len < 2 or i < 0: return
  result.add "Taken " & $rows.len & " times"
  var times: seq[string]
  for row in rows:
    let us = st.shotView(i).rows[row].timeUtcUs
    if us.isSome: times.add utcMicrosText(us.get)
  if times.len > 0: result.add "At " & times.join(", ")

proc pointInfo*(st: AppState; p: PointRef; units: string): PointInfo =
  ## What the map says of point `p`: its role, station and file; its
  ## coordinates and elevation; the traces of the open files recorded there
  ## and their records; for a survey file's source, the field records the
  ## loaded relation files give it.
  let i = st.survey.find(p.layer)
  if i < 0 or p.point notin 0 ..< st.survey.layers[i].points[p.role].len: return
  template l: untyped = st.survey.layers[i]
  let ps = addr l.points[p.role]
  let station = ps.station[p.point]
  result.title = roleName(p.role, false) & ", " & stationText(station)
  let d = 1
  let u = if units.len > 0: " " & units else: ""
  var place = "E " & fixed(ps.index.x(p.point), d) & "   N " & fixed(ps.index.y(p.point), d)
  if not ps.z[p.point].isNaN: place.add "   Z " & fixed(ps.z[p.point], d)
  result.lines.add place & u
  if l.origin == loShotLog:
    result.title = "Shot, " & stationText(station)
    result.lines.add "In the shot log " & elided(l.name)
    result.lines.add st.shotLogRows(l, p.point)
    result.lines.add st.shotTakes(l, p.point)
    return
  result.lines.add (if l.origin == loTraces: "In the traces of " else: "In ") & elided(l.name)
  let traces = st.survey.tracesAt(p)
  if traces.len > 0: result.lines.add st.recordsText(traces)
  elif l.origin == loSurveyFile and st.sessions.len > 0:
    result.lines.add "No trace of the open files"
  if l.origin == loSurveyFile and p.role == prSource and station.known:
    var records: seq[int64]
    for k in 0 ..< st.survey.layers.len:
      template m: untyped = st.survey.layers[k]
      if m.origin == loSurveyFile and m.relationRuns > 0:
        for r in m.relations[].recordsAt(stationKey(station.line, station.point,
            station.index)):
          if r notin records: records.add r
    if records.len > 0:
      var names: seq[string]
      for r in records:
        if names.len < InfoRecords: names.add $r
      result.lines.add "Field " & (if records.len == 1: "record " else: "records ") &
        names.join(", ") & (if records.len > names.len: ", ... (" & $records.len & ")"
        else: "") & " in the relation file"
  result.lines.add st.shotLines(p)

# ------------------------------------------------------------- filters --

const FlagRoles*: array[FlagFamily, Role] = [rlFlagFailed, rlFlagAmplitude, rlFlagEdited,
  rlFlagSpread]
  ## the theme's role for each kind of finding's marks

func filterInk*(t: Theme; f: MapFilter; background: Rgba): Rgba =
  ## The colour the map marks filter `f`'s points in: its kind of finding's
  ## role in the theme (`FilterMarks`), readable on `background`.
  readableOn(t.roles[FlagRoles[FilterMarks[f].family]], background)

func filterRole*(st: AppState): PointRole =
  ## The role a filter's traces are marked at on the map: where the record
  ## shown's traces differ, their receivers (their sources in a receiver
  ## gather).
  if st.shownDomain == rdReceiver: prSource else: prReceiver

type MarkPlace* = tuple[at: MapPoint; key: int64]
  ## where a filter marks something, and what: a trace's id (0 or more), or
  ## a station's (less than 0); one thing may be marked at two places (its
  ## file's own position and its survey station's)

proc filterPlaces*(st: AppState; f: MapFilter; h: FilterHits): seq[MarkPlace] =
  ## Where the map marks what filter `f` found (`h`): its traces at their
  ## points of `filterRole` (their file's own and the survey files' of
  ## their station), its stations at the survey files' points of them, its
  ## sources at the survey files' sources. A trace the map cannot place
  ## (an auxiliary trace, one without a position) is counted, not marked.
  result = @[]
  let role = st.filterRole
  for t in h.traces:
    for p in st.survey.tracePointsOf(t):
      if p.role == role: result.add (st.positionOf(p), int64(t))
  template station(r: PointRole; k: StationKey) =
    let key = -1 - int64(abs(hash((ord(r), k.line, k.point, k.index))) shr 1)
    for i in 0 ..< st.survey.layers.len:
      template l: untyped = st.survey.layers[i]
      if l.origin == loSurveyFile:
        let p = l.stationPoint(r, Station(line: k.line, point: k.point, index: k.index))
        if p >= 0: result.add (st.positionOf(PointRef(layer: l.id, role: r, point: p)), key)
  for k in h.stations: station(plannedRole(st.shownDomain), k)
  for k in h.sources: station(prSource, k)

type
  MarkSpot* = object
    ## One place a filter marks, however many things it marks there: one
    ## glyph.
    at*: MapPoint
    first*, count*: int32
      ## its things: `MarkSpots.keys[first ..< first + count]`, each once

  MarkSpots* = object
    ## What one filter marks, merged by place (`markSpots`), with a grid
    ## over the places so the hover finds those under the pointer without
    ## looking at the others.
    spots*: seq[MarkSpot]
    keys*: seq[int64] ## each spot's things, a run a spot
    lo: MapPoint ## the grid's lower-left corner
    cell: float64 ## its cells' side, survey units
    side: int ## cells across and up
    cellStart: seq[int32]
      ## per cell, row by row, and one more: its first spot (the spots are
      ## kept cell by cell)

  MarksNear* = object
    ## What `markedHere` found last: the spots under the pointer, filter by
    ## filter, and what they count, so a pointer that stays over the same
    ## marks costs a look at the grid and no counting.
    at: seq[seq[int32]]
    counts: seq[(MapFilter, int)]
    valid: bool

proc markSpots*(places: openArray[MarkPlace]): MarkSpots =
  ## `places` (a filter's, `filterPlaces`) merged by place: one spot a
  ## position, with the things marked there each once. Places that are not
  ## numbers (not drawn) are left out.
  ##
  ## The places are sorted into the grid's cells (a counting sort), each
  ## cell's few by position and thing, and a pass over them makes the spots
  ## in the grid's order: no table of positions (a million places, 350 ms
  ## with one).
  var b = Bounds(minX: Inf, minY: Inf, maxX: -Inf, maxY: -Inf)
  var n = 0
  for p in places:
    if not (p.at.x.isNaN or p.at.y.isNaN):
      b.incl(p.at.x, p.at.y)
      inc n
  if n == 0: return
  # about one place a cell, at most 1024 cells across
  result.side = clamp(int(sqrt(float64(n))), 1, 1024)
  result.lo = mapPoint(b.minX, b.minY)
  result.cell = max(b.width, b.height) / float64(result.side)
  if not (result.cell > 0 and result.cell < Inf): (result.side, result.cell) = (1, 1.0)
  let side = result.side
  func cellOf(m: MarkSpots; p: MapPoint): int32 {.inline.} =
    let cx = int(clamp((p.x - m.lo.x) / m.cell, 0.0, float64(m.side - 1)))
    let cy = int(clamp((p.y - m.lo.y) / m.cell, 0.0, float64(m.side - 1)))
    int32(cy * m.side + cx)
  var start = newSeq[int32](side * side + 1)
  for p in places:
    if not (p.at.x.isNaN or p.at.y.isNaN): inc start[result.cellOf(p.at) + 1]
  for c in 1 .. side * side: start[c] += start[c - 1]
  var sorted = newSeq[MarkPlace](n)
  block:
    var fill = start
    for p in places:
      if not (p.at.x.isNaN or p.at.y.isNaN):
        let c = result.cellOf(p.at)
        sorted[fill[c]] = p
        inc fill[c]
  func before(a, b: MarkPlace): int =
    result = cmp(a.at.x, b.at.x)
    if result == 0: result = cmp(a.at.y, b.at.y)
    if result == 0: result = cmp(a.key, b.key)
  result.cellStart = newSeq[int32](side * side + 1)
  result.keys = newSeqOfCap[int64](n)
  for c in 0 ..< side * side:
    let (a, z) = (int(start[c]), int(start[c + 1]))
    if z - a > 1:
      var one = true # one position (a station): only the things to sort
      for k in a + 1 ..< z:
        if sorted[k].at != sorted[a].at:
          one = false
          break
      if not one: sort(sorted.toOpenArray(a, z - 1), before)
      elif not isSorted(sorted.toOpenArray(a, z - 1), before):
        sort(sorted.toOpenArray(a, z - 1), before)
    for k in a ..< z:
      let p = sorted[k]
      if k == a or p.at != sorted[k - 1].at:
        result.spots.add MarkSpot(at: p.at, first: int32(result.keys.len))
        inc result.cellStart[c + 1]
      elif p.key == sorted[k - 1].key: continue # one thing listed twice at one place
      result.keys.add p.key
      inc result.spots[^1].count
  for c in 1 .. side * side: result.cellStart[c] += result.cellStart[c - 1]

func positions*(m: MarkSpots): seq[MapPoint] =
  ## Where `m`'s glyphs are: one a spot.
  result = newSeqOfCap[MapPoint](m.spots.len)
  for s in m.spots: result.add s.at

func things*(m: MarkSpots): int {.inline.} = m.keys.len
  ## The marks' things, a spot's each once (one at two spots counts twice).

proc spotsNear(m: MarkSpots; at: MapPoint; r: float64; dst: var seq[int32]) =
  ## Into `dst`: the spots of `m` within `r` of `at`, from the grid's cells
  ## that reach.
  dst.setLen 0
  if m.spots.len == 0 or not (r >= 0) or at.x.isNaN or at.y.isNaN: return
  let span = float64(m.side) * m.cell
  if at.x + r < m.lo.x or at.y + r < m.lo.y or at.x - r > m.lo.x + span or
      at.y - r > m.lo.y + span:
    return
  func cellAt(v, lo, cell: float64; side: int): int =
    int(clamp(floor((v - lo) / cell), 0.0, float64(side - 1)))
  let (cx0, cx1) = (cellAt(at.x - r, m.lo.x, m.cell, m.side), cellAt(at.x + r, m.lo.x, m.cell,
    m.side))
  let (cy0, cy1) = (cellAt(at.y - r, m.lo.y, m.cell, m.side), cellAt(at.y + r, m.lo.y, m.cell,
    m.side))
  for cy in cy0 .. cy1:
    # a row's cells from cx0 to cx1 are one run of the spots
    for k in m.cellStart[cy * m.side + cx0] ..< m.cellStart[cy * m.side + cx1 + 1]:
      let p = m.spots[k].at
      if hypot(p.x - at.x, p.y - at.y) <= r: dst.add k

proc markedHere*(near: var MarksNear; marks: openArray[(MapFilter, MarkSpots)]; at: MapPoint;
    reach: proc (f: MapFilter): float64 {.noSideEffect.}): seq[(MapFilter, int)] =
  ## How many things each filter marks with a mark that covers `at` (its
  ## glyph `reach(f)` survey units round its place), each thing once: where
  ## marks crowd onto one spot of the screen, what lies there. `near` holds
  ## what was found last: the same spots under the pointer are not counted
  ## again (reset it when the marks change).
  if near.at.len != marks.len:
    near.at.setLen marks.len
    near.valid = false
  var same = near.valid
  var found: seq[int32]
  # (`marks[i][1]`, not a tuple unpacked in the `for`: that copies the spots)
  for i in 0 ..< marks.len:
    marks[i][1].spotsNear(at, reach(marks[i][0]), found)
    if found != near.at[i]:
      same = false
      near.at[i] = found
  if same: return near.counts
  near.counts.setLen 0
  for i in 0 ..< marks.len:
    template m: untyped = marks[i][1]
    let f = marks[i][0]
    template hit: untyped = near.at[i]
    var n = 0
    if hit.len == 1: n = int(m.spots[hit[0]].count)
    elif hit.len > 1:
      # One thing may be marked at two spots (its file's position and its
      # station's): counted once. The largest spot's things are counted as
      # they are, and the others' that it lacks (its keys are sorted: a
      # binary search each) once each, so a station of 20 000 marked traces
      # beside a few others costs a few searches, not a set of 20 000.
      var big = hit[0]
      for s in hit:
        if m.spots[s].count > m.spots[big].count: big = s
      let b = m.spots[big]
      template bigKeys: untyped = m.keys.toOpenArray(int(b.first), int(b.first + b.count) - 1)
      var others = initHashSet[int64]()
      for s in hit:
        if s != big:
          let x = m.spots[s]
          for k in x.first ..< x.first + x.count:
            if bigKeys.binarySearch(m.keys[k]) < 0: others.incl m.keys[k]
      n = int(b.count) + others.len
    if n > 0: near.counts.add (f, n)
  near.valid = true
  near.counts

func markedHereText*(counts: openArray[(MapFilter, int)]): string =
  ## "Marked here: 1 dead in the headers, 2 noisy" ("" for nothing).
  if counts.len == 0: return ""
  var parts: seq[string] = @[]
  for (f, n) in counts: parts.add $n & " " & $f
  "Marked here: " & parts.join(", ")

type FilterIndex* = array[MapFilter, IntSet]
  ## each filter's traces as a set, for `filterLines`

func filterIndex*(hits: array[MapFilter, FilterHits]): FilterIndex =
  ## The traces each filter found, as sets (made once each time the filters'
  ## findings change, so a hover asks a set, not a list).
  for f in MapFilter:
    for t in hits[f].traces: result[f].incl t

func filterLines*(st: AppState; p: PointRef; hits: array[MapFilter, FilterHits];
    index: FilterIndex): seq[string] =
  ## What the filters shown mark at point `p`: "Marked: noisy, clipped";
  ## none when they mark nothing there.
  let i = st.survey.find(p.layer)
  if i < 0 or p.point notin 0 ..< st.survey.layers[i].points[p.role].len: return
  let traces = st.survey.tracesAt(p)
  let station = st.survey.layers[i].points[p.role].station[p.point]
  var named: seq[string]
  for f in st.settings.map.filters:
    var marked = false
    for t in traces:
      if t in index[f]: marked = true
    if station.known:
      for k in hits[f].stations:
        if p.role == plannedRole(st.shownDomain) and k.line == station.line and
            k.point == station.point: marked = true
      for k in hits[f].sources:
        if p.role == prSource and k.line == station.line and k.point == station.point:
          marked = true
    if marked: named.add $f
  if named.len > 0: result.add "Marked: " & named.join(", ")
