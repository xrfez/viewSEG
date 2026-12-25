## The map window's state in `core`: the view it shows and the views before
## it (for back), and the layers the user hid. Changed only by commands
## (`core/state`: `ckMapView`, `ckMapBack`, `ckMapLayer`).
##
## **Layers.** The map draws one layer per role of each survey layer that
## has points (a survey file's sources or receivers, an open file's own
## sources or receivers) and the highlight on top. A hidden layer is named
## by its file and role (`MapLayerKey`), not by the survey layer's id, so it
## stays hidden when its file is loaded again. The layers are in groups
## (`core/mapkinds`): the survey files' are the Preplot, the open files' own
## positions the Recorded (a shot log's shots are a layer of their own); a group hidden as a whole (the settings'
## `map.hiddenGroups`) hides its layers whatever their own toggles say
## (`drawn`).
##
## **The survey changes** (a file loaded, one closed): a map that showed the
## whole survey shows the whole new one; another view stays where it is,
## kept within the new bounds (`followed`).

import std/tables
import mapkinds, mapview, survey

export mapkinds, mapview

const
  MaxMapBack* = 50          ## views kept for back
  MinLayerScale* = 0.25'f32 ## the smallest size scale of a layer's items
  MaxLayerScale* = 8'f32    ## the largest of a layer's items
  MaxMarksScale* = 3'f32
    ## the largest of the filters' marks: every one is drawn, none thinned, so their
    ## cost grows with their area

type
  MapLayerKind* = enum
    mlSurveyFile = "survey file" ## an SPS or P1 file's points
    mlTraces = "traces"          ## an open file's own positions
    mlShotLog = "shot log"       ## the shot table's shots
    mlHighlight = "highlight"    ## the hovered and selected points
    mlMarks = "marks"            ## the filters' marks on the points: a size, no tick

  MapLayerKey* = object
    ## Names a layer of the map.
    kind*: MapLayerKind
    path*: string    ## the file; "" for the highlight and the marks
    role*: PointRole ## sources or receivers (the highlight and the marks: sources)

  MapState* = object
    view*: MapView       ## what the map shows; not set until the frontend gives its size
    back*: seq[MapView]  ## the views before the last gestures, for back
    jumps*: int          ## bumped when `core` sets the view itself (back, a new survey)
    hidden*: seq[MapLayerKey]
    scales*: Table[MapLayerKey, float32]
      ## the size scale of a layer's items, 1 (automatic) where absent; kept like `hidden`
    surveyRevision*: int ## the survey's revision the view last followed
    limits*: MapLimits   ## the limits the view was kept within then
    revision*: int       ## bumped on every change

const
  HighlightKey* = MapLayerKey(kind: mlHighlight)
  MarksKey* = MapLayerKey(kind: mlMarks) ## the one size of all the filters' marks

func keyOf*(l: SurveyLayer; r: PointRole): MapLayerKey =
  ## The map layer of role `r` of survey layer `l`.
  MapLayerKey(kind: (case l.origin
    of loTraces: mlTraces
    of loSurveyFile: mlSurveyFile
    of loShotLog: mlShotLog), path: l.path, role: r)

func shown*(m: MapState; key: MapLayerKey): bool =
  ## Whether the layer `key` names is shown by its own toggle (its group's
  ## may still hide it: `drawn`).
  key notin m.hidden

func scaleOf*(m: MapState; key: MapLayerKey): float32 =
  ## The size scale of the items of layer `key`: 1 is the automatic size.
  m.scales.getOrDefault(key, 1'f32)

func maxScale*(kind: MapLayerKind): float32 =
  ## The largest size scale a layer of `kind` can have.
  if kind == mlMarks: MaxMarksScale else: MaxLayerScale

func validScale*(x, largest: float32): bool =
  ## Whether `x` is a size scale from `MinLayerScale` to `largest`.
  x >= MinLayerScale and x <= largest

func groupOf*(l: SurveyLayer): MapGroup {.inline.} =
  ## The group of the Layers list survey layer `l` is in: a survey file's
  ## points are the Preplot, an open file's own positions the Recorded. A
  ## shot log's layer has a list of its own (`drawn` ignores the groups).
  if l.origin == loSurveyFile: mgPreplot else: mgRecorded

func drawn*(m: MapState; hiddenGroups: set[MapGroup]; l: SurveyLayer; r: PointRole): bool =
  ## Whether the map draws (and finds points in) role `r` of survey layer
  ## `l`: its own toggle on and its group not hidden (a shot log's layer is
  ## in no group the user can hide).
  (l.origin == loShotLog or l.groupOf notin hiddenGroups) and m.shown(l.keyOf(r))

proc show*(m: var MapState; key: MapLayerKey; on: bool) =
  ## Shows or hides layer `key`.
  let at = m.hidden.find(key)
  if on and at >= 0: m.hidden.delete(at)
  elif not on and at < 0: m.hidden.add key
  inc m.revision

proc setScale*(m: var MapState; key: MapLayerKey; scale: float32) =
  ## Sets the size scale of layer `key`'s items; 1 is the automatic size.
  ## A scale `validScale` refuses is not taken.
  if validScale(scale, maxScale(key.kind)):
    if scale == 1'f32: m.scales.del key else: m.scales[key] = scale
    inc m.revision

proc takeLayer*(m: var MapState; key: MapLayerKey; shown: bool; scale: float32): string =
  ## Takes a change of layer `key`: its tick and, unless `scale` is 0, its size.
  ## Why it is refused, in words; "" when it is taken. The marks have no tick and
  ## only one key, `MarksKey`.
  let largest = maxScale(key.kind)
  if scale != 0 and not validScale(scale, largest):
    result = (if key.kind == mlMarks: "the marks'" else: "a layer's") &
      " size scale is from " & $MinLayerScale & " to " & $largest
  elif key.kind == mlMarks and (key != MarksKey or not shown):
    result = "the marks are {\"kind\": \"marks\"} alone and take a size; " &
      "the map's filters show and hide them"
  else:
    result = ""
    m.show(key, shown)
    if scale != 0: m.setScale(key, scale)

proc setView*(m: var MapState; v: MapView; remember: bool) =
  ## The view the frontend shows now; with `remember` (a gesture starts),
  ## the one it replaces is kept for back.
  if remember and m.view.isSet and not sameMapView(m.view, v):
    m.back.add m.view
    if m.back.len > MaxMapBack: m.back.delete(0)
  if v != m.view:
    m.view = v
    inc m.revision

proc goBack*(m: var MapState): bool =
  ## The view before the last gesture, at the plot's size; false when there
  ## is none.
  result = m.back.len > 0
  if result:
    var v = m.back.pop()
    (v.columns, v.rows) = (m.view.columns, m.view.rows)
    m.view = keptMap(v, m.limits)
    inc m.jumps
    inc m.revision

proc followed*(m: var MapState; s: Survey; extra = Bounds()) =
  ## Follows a change of the survey: a view of the whole survey shows the
  ## whole new one; another stays, within the new bounds. The map's limits
  ## are the survey's bounds and `extra` (the pictures under the map, which
  ## may be larger than the survey) together; an empty `extra` adds nothing.
  var all = s.bounds
  all.incl extra
  let now = mapLimits(all)
  if s.revision == m.surveyRevision and now == m.limits: return
  m.surveyRevision = s.revision
  if m.view.isSet and not now.bounds.isEmpty:
    let v = if m.view.showsAll(m.limits) or m.limits.bounds.isEmpty:
        fitMap(now, m.view.columns, m.view.rows)
      else: keptMap(m.view, now)
    if v != m.view:
      m.view = v
      inc m.jumps
  m.limits = now
  inc m.revision
