## The map's wrapping control strip and its Layers and settings popovers.

import std/[math, options, strutils]
import imguin/cimgui
import ../../core/app/mapcounts
import ../../core/[geometry, noisearea, optiondocs, qclimits, state]
import ../../view/[maplayers, theme]
import icons, mapfoldui, mapmenu, mapoutput, mapunderlays, marks, style

const
  layersId = "##maplayers"
  moreId = "##mapmore"

type
  MapStripUi* = object
    ## Caches group widths, filter labels and tolerance input.
    toleranceBuf: array[24, char]          # The position tolerance as typed.
    toleranceFor: float64                  # The setting the input shows.
    toleranceSet: bool                     # Whether the input has been synced with the setting.
    filterLabels: array[MapFilter, string] # The filter labels the Layers popover last drew.
    stripWidths: array[4, float32]         # Each group's width as drawn last frame.

  MapAskKind* = enum ## View changes requested by the strip.
    maNone,          ## Leave the view as it is.
    maFit,           ## Fit all map content.
    maZoomIn,        ## Zoom in one step.
    maZoomOut        ## Zoom out one step.

  MapStripOutput* = object ## Actions from drawing the strip and popovers.
    output*: MapOutput     ## Commands and dialog requests to carry out after drawing.
    ask*: MapAskKind       ## View change for the plot to apply.
    rulerClicked*: bool    ## Whether the ruler button was clicked this frame.

func filterLine*(p: MapStripUi; kind: MapFilter): lent string {.inline.} =
  ## Returns the filter label cached when the Layers popover was last drawn.
  p.filterLabels[kind]

template stripGroup(p: var MapStripUi; i: int; right, spacing: float32; body: untyped) =
  ## Group `i` of the strip, on the line of the group before it when it fits
  ## left of `right` (its width as drawn last frame), else on a new line.
  if i > 0 and igGetItemRectMax().x + spacing + p.stripWidths[i] <= right:
    igSameLine(0, spacing)
  igBeginGroup()
  body
  igEndGroup()
  p.stripWidths[i] = igGetItemRectSize().x

proc swatch(c: Rgba; id: string) =
  let s = igGetFrameHeight() * 0.6
  discard igColorButton(id.cstring, vec4(c), ImGui_ColorEditFlags_NoTooltip.cint or
    ImGui_ColorEditFlags_NoPicker.cint, ImVec2_c(x: s, y: s))

proc glyphIcon(c, background: Rgba; shape: FlagShape; symbol: FlagSymbol; id: string) =
  ## A filter's mark as the map draws it, on the map's background, the size
  ## of a swatch: the legend of the filters' marks.
  let s = igGetFrameHeight() * 0.8
  let at = igGetCursorScreenPos()
  discard igInvisibleButton(id.cstring, ImVec2_c(x: s, y: s), 0)
  let dl = igGetWindowDrawList()
  ImDrawList_AddRectFilled(dl, at, ImVec2_c(x: at.x + s, y: at.y + s), u32(background), 2, 0)
  let (cx, cy, r) = (at.x + s / 2, at.y + s / 2, s / 2 - 1.5)
  let (col, w) = (u32(c), 1.6'f32)
  template p(dx, dy: float32): ImVec2_c = ImVec2_c(x: cx + dx, y: cy + dy)
  case shape
  of shCircle: ImDrawList_AddCircle(dl, p(0, 0), r, col, 0, w)
  of shSquare: ImDrawList_AddRect(dl, p(-0.82 * r, -0.82 * r), p(0.82 * r, 0.82 * r), col, 0, w, 0)
  of shDiamond: ImDrawList_AddQuad(dl, p(0, -r), p(r, 0), p(0, r), p(-r, 0), col, w)
  of shTriangle: ImDrawList_AddTriangle(dl, p(0, -r), p(0.866 * r, 0.5 * r),
    p(-0.866 * r, 0.5 * r), col, w)
  # the symbol inside, as the map's shader draws it
  let k = 0.6 * r * (case shape
    of shCircle: 1'f32
    of shSquare: 0.82
    of shDiamond: 0.7071
    of shTriangle: 0.6)
  let ws = w * 0.8
  case symbol
  of syNone: discard
  of syCross:
    let q = 0.8 * k
    ImDrawList_AddLine(dl, p(-q, -q), p(q, q), col, ws)
    ImDrawList_AddLine(dl, p(-q, q), p(q, -q), col, ws)
  of syPlus:
    ImDrawList_AddLine(dl, p(-k, 0), p(k, 0), col, ws)
    ImDrawList_AddLine(dl, p(0, -k), p(0, k), col, ws)
  of syBar: ImDrawList_AddLine(dl, p(-k, 0), p(k, 0), col, ws)
  of syUpright: ImDrawList_AddLine(dl, p(0, -k), p(0, k), col, ws)
  of syRing: ImDrawList_AddCircle(dl, p(0, 0), 0.7 * k, col, 0, ws)
  of syDot: ImDrawList_AddCircleFilled(dl, p(0, 0), 0.35 * k, col, 0)
  of syDash: ImDrawList_AddLine(dl, p(-0.7 * k, 0.7 * k), p(0.7 * k, -0.7 * k), col, ws)
  of syBackslash: ImDrawList_AddLine(dl, p(-0.7 * k, -0.7 * k), p(0.7 * k, 0.7 * k), col, ws)

const scaleTip = "Size of this layer's items: drag, or double-click to type; right-click " &
  "for automatic"

proc scaleWidth(): float32 =
  ## The width of a layer row's size control.
  round(igCalcTextSize("x8.00", nil, false, -1).x + 2 * igGetStyle().FramePadding.x)

proc postLayerBook(res: var MapOutput; key: MapLayerKey; dir: string; on: bool;
    scale: float32) =
  ## A change of the user's, kept with the project when the file is inside it. A file
  ## outside, or none open, is not posted: the tick and the size last the session.
  if key.kind == mlHighlight: return
  let token = mapFileToken(dir, key.path)
  if token.len == 0: return
  let kind = case key.kind
    of mlSurveyFile: mbkSurvey
    of mlTraces: mbkTraces
    of mlShotLog: mbkShotLog
    of mlHighlight: return
  var layer = MapLayerPatch(file: token,
    role: (if key.role == prReceiver: mbrReceiver else: mbrSource), kind: kind)
  if scale == 0: layer.shown = some(on) else: layer.scale = some(scale)
  res.commands.add Command(kind: ckWindows, window: widMap,
    windowPatch: WindowPatch(map: MapPatch(layers: @[layer])))

proc layerRow(l: MapLayerView; i: int; dir: string; marks: var Marks; res: var MapOutput) =
  ## One layer of the popover: its colour, its own toggle and its points.
  igPushID_Int(cint(i))
  swatch(l.colour, "##colour")
  tip("This layer's colour")
  igSameLine(0, -1)
  var on = l.own
  if igCheckbox(layerLabel(l.name, l.points).cstring, addr on):
    res.commands.add Command(kind: ckMapLayer, mapLayer: l.key, shown: on)
    res.postLayerBook(l.key, dir, on, 0)
  let suffix = if l.key.kind == mlHighlight: "highlight" else: l.file & " " & roleWord(l.role)
  marks.mark("map.layer " & suffix)
  tip(layerTip(l.key.kind, l.role))
  if l.key.kind != mlHighlight:
    # Right-aligned in every row: the names differ in length.
    igSameLine(0, -1)
    let width = scaleWidth()
    igSetCursorPosX(igGetCursorPosX() + max(0'f32, igGetContentRegionAvail().x - width))
    igSetNextItemWidth(width)
    var scale = cfloat(l.scale)
    if igDragFloat("##size", addr scale, 0.02, MinLayerScale, MaxLayerScale, "x%.3g",
        ImGui_SliderFlags_AlwaysClamp.cint) and scale != l.scale:
      res.commands.add Command(kind: ckMapLayer, mapLayer: l.key, shown: on, mapScale: scale)
      res.postLayerBook(l.key, dir, on, scale)
    elif igIsItemClicked(1) and l.scale != 1:
      res.commands.add Command(kind: ckMapLayer, mapLayer: l.key, shown: on, mapScale: 1)
      res.postLayerBook(l.key, dir, on, 1)
    marks.mark("map.layer size " & suffix)
    tip(scaleTip)
  igPopID()

const NoUnderlays = "No underlay. Add one from the map's gear menu, or drop a GeoTIFF on " &
  "the map."

const groupTips: array[MapGroup, string] = [
  "The survey files (SPS, SEG P1): the sources and receivers the survey planned",
  "What the seismic files say: their traces' own positions, as their headers give " &
    "them or as a join with the survey files made them",
  "The underlays: GeoTIFF files drawn under the survey, the top one over the others"]

proc numberEntry(id: string; value: float64; format: string; typed: var float64): bool =
  ## A box for a number: true once the user has finished typing into it
  ## (Enter, or clicking away), the value in `typed`.
  var v = cdouble(value)
  igSetNextItemWidth(round(igCalcTextSize("0000000.0", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  discard igInputDouble(id.cstring, addr v, 0, 0, format.cstring, 0)
  typed = float64(v)
  igIsItemDeactivatedAfterEdit()

const TemplateLabel = "Template box: the spread planned for the shot"
const templateTip = "Off by default. A box round the receivers the relation (X) records " &
  "plan for the record shown (dark) and for the source under the pointer (the hover " &
  "colour); for a file of receiver gathers, round the shots the O records plan for the " &
  "receiver. With no relation file loaded, the planned spreads are generated from the " &
  "template given here."

proc drawTemplateRow(st: AppState; marks: var Marks; res: var MapOutput) =
  ## The template box's tick, under the Preplot: what the planned spreads
  ## come from, and the template they are generated from when no relation
  ## file is loaded.
  var s = st.settings
  var on = s.map.templateBox
  if igCheckbox(TemplateLabel, addr on):
    s.map.templateBox = on
    res.commands.add Command(kind: ckSettings, settings: s)
  marks.mark("map.template")
  tip(templateTip)
  if not on: return
  igIndent(0)
  let listed = st.survey.listedLayer(st.shownDomain)
  if listed >= 0:
    wrapped("From the relation records of " & st.survey.layers[listed].name & ".")
  for w in st.spreads.words: wrapped(w)
  if st.spreads.job != NoJob: wrapped("Making the planned spreads...")
  if st.recordQc.job != NoJob: wrapped("Checking the record shown...")
  if st.survey.listedLayer(rdSource) < 0:
    var t = s.map.spreadTemplate
    var changed = false
    igTextUnformatted("Template (no relation file is loaded):", nil)
    for (shape, label) in [(tsPatch, "Lines × stations"), (tsBox, "A distance box")]:
      if igRadioButton_Bool(label.cstring, t.shape == shape) and t.shape != shape:
        t.shape = shape
        changed = true
      marks.mark("map.template " & (if shape == tsPatch: "patch" else: "box"))
      igSameLine(0, -1)
    igNewLine()
    var typed = 0.0
    case t.shape
    of tsPatch:
      if numberEntry("##lines", float64(t.lines), "%.0f", typed):
        (t.lines, changed) = (int(clamp(typed, 1, MaxTemplateLines)), true)
      marks.mark("map.template lines")
      igSameLine(0, -1)
      igTextUnformatted("lines ×", nil)
      igSameLine(0, -1)
      if numberEntry("##channels", float64(t.channels), "%.0f", typed):
        (t.channels, changed) = (int(clamp(typed, 1, MaxTemplateChannels)), true)
      marks.mark("map.template channels")
      igSameLine(0, -1)
      igTextUnformatted("stations, centred on the source", nil)
    of tsBox:
      igTextUnformatted("±", nil)
      igSameLine(0, 2)
      if numberEntry("##inline", t.inlineHalf, "%.1f", typed) and typed > 0:
        (t.inlineHalf, changed) = (typed, true)
      marks.mark("map.template inline")
      igSameLine(0, -1)
      igTextUnformatted("along the receiver lines, ±", nil)
      igSameLine(0, 2)
      if numberEntry("##crossline", t.crosslineHalf, "%.1f", typed) and typed > 0:
        (t.crosslineHalf, changed) = (typed, true)
      marks.mark("map.template crossline")
      igSameLine(0, -1)
      igTextUnformatted(("across " & st.unitsOf).cstring, nil)
    if changed:
      s.map.spreadTemplate = bounded(t)
      res.commands.add Command(kind: ckSettings, settings: s)
  igUnindent(0)

const shotsTip = "The survey's sources whose record is in a file of the folder listed are " &
  "ringed, and a click on one shows that file at its record. The files are read in the " &
  "background (their shots are kept beside the index cache, so the folder listed again " &
  "reads none), while a survey file with sources is loaded."

proc drawShotsRow(st: AppState; marks: var Marks; res: var MapOutput) =
  ## The folder's shots' tick, under the Recorded: how many of the survey's
  ## sources have a file, and how far the files' reading is.
  var s = st.settings
  var on = s.map.folderShots
  template x: untyped = st.shots
  var sources = 0
  for i in 0 ..< st.survey.layers.len:
    if st.survey.layers[i].origin == loSurveyFile:
      sources += st.survey.layers[i].points[prSource].len
  let label = if sources == 0: "Shots in the folder (with a survey file's sources loaded)"
              else: "Shots in the folder: " & $x.pointRefs.len & " of " & $sources &
                " sources have a file"
  if igCheckbox(label.cstring, addr on):
    s.map.folderShots = on
    res.commands.add Command(kind: ckSettings, settings: s)
  marks.mark("map.shots")
  tip(shotsTip)
  if on and sources > 0:
    igIndent(0)
    let left = x.pending.len + x.jobPaths.len
    if left > 0:
      wrapped("Reading the folder's files: " & $x.shotFiles & " read, " & $left & " to go.")
    let lost = x.unplacedShots
    if lost > 0:
      wrapped($lost & (if lost == 1: " shot has" else: " shots have") &
        " no source line and point and " & (if lost == 1: "is" else: "are") &
        " not on the map.")
    if x.waiting:
      wrapped("The folder does not answer: its files are read on once it does.")
    elif x.later.len > 0:
      wrapped($x.later.len & (if x.later.len == 1: " file does" else: " files do") &
        " not answer: tried again in a minute.")
    igUnindent(0)

const NoiseWrapEm = 30'f32 ## the words' lines wrap at this many font sizes

func geometryShown(st: AppState): seq[string] =
  ## The lines the position filter's and the first-break filters' words take under
  ## "Filters": why the position is not judged, what the header positions share, the traces
  ## the first breaks do not judge (none while those filters are off).
  if mfPositionOff in st.settings.map.filters: result = st.recordQc.geometry.geometryLines
  let breaks = st.breakFilterWords
  if breaks.len > 0 and st.settings.map.filters * BreakFilters != {}: result.add breaks

func noiseLines(st: AppState): seq[string] =
  ## The lines the noisy-trace test's words take under "Filters" (none while no
  ## noise filter is on or the record has no result), each as the list shows it.
  let n = st.recordQc.noise
  if n.ready and st.settings.map.filters * NoiseFilters != {}:
    for line in [n.areaWords & ".", n.notesWords, "Not judged: " & n.notJudgedWords & "."]:
      if line.len > 1: result.add line

proc toleranceRow(p: var MapStripUi; st: AppState; marks: var Marks; res: var MapOutput) =
  ## Beside the position filter: how far a header position may be from the position in
  ## force, in the survey's unit ("more than [ 5 ] m from the survey"); emptied, the default.
  let g = st.recordQc.geometry
  let unit = if g.ready and g.tolerance > 0: g.positionUnit else: st.surveyUnit
  let shown = positionTolerance(st.positionToleranceSetting, unit)
  if not p.toleranceSet or p.toleranceFor != shown:
    p.toleranceBuf.fillBox(mapoutput.numberText(shown))
    (p.toleranceFor, p.toleranceSet) = (shown, true)
  igIndent(0)
  igAlignTextToFramePadding()
  igTextUnformatted("more than", nil)
  igSameLine(0, -1)
  if binBox("##positiontolerance", p.toleranceBuf, mapoutput.numberText(positionTolerance(0, unit))):
    let v = boxValue(p.toleranceBuf)
    if v == 0 or v in MinPositionTolerance .. MaxPositionTolerance:
      if st.inProject and st.project.doc.qcLimits.hasPositionTolerance:
        res.commands.add Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: v)
      else:
        var s = st.settings
        s.map.positionTolerance = v
        res.commands.add Command(kind: ckSettings, settings: s)
    p.toleranceSet = false # (refused: the box shows the tolerance in force again)
  marks.mark("map.filter tolerance")
  marks.mark("map.filter tolerance " & mapoutput.numberText(shown))
  tip("How far a trace's own header position may be from its station's position in force " &
    "(the survey's, or a station move's) before it is marked, in the survey's unit: from " &
    $MinPositionTolerance & " to " & $MaxPositionTolerance & ". Empty: " &
    lengthWords(DefaultMetres, suMetres) & ", or " & lengthWords(DefaultFeet, suFeet) &
    " when the survey is in feet. A number typed is kept as typed: when a survey in another " &
    "unit is loaded it is read in that unit, not converted.")
  igSameLine(0, -1)
  let words = if unit.abbreviation.len > 0: unit.abbreviation & " from the survey"
              else: "from the survey (in its unit)"
  igTextUnformatted(words.cstring, nil)
  igUnindent(0)

proc drawFilters(p: var MapStripUi; st: AppState; hits: array[MapFilter, FilterHits]; t: Theme;
    marks: var Marks; res: var MapOutput) =
  ## The map's filters on the record shown: each with its colour, its tick
  ## and what it found (a count, "..." while its job runs, "not checked"
  ## with the reason in its tooltip), and Select for those that found
  ## traces (they are selected in the plot).
  igSeparatorText("Filters: the record shown")
  let words = noiseLines(st)
  if words.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igPushTextWrapPos(igGetCursorPosX() + NoiseWrapEm * igGetFontSize())
    for line in words: igTextUnformatted(line.cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("map.noise area")
    let fields = if st.inProject and st.project.doc.qcLimits.hasNoise:
        st.project.doc.qcLimits.noiseSet
      else: {}
    let hint = noiseAreaTip(fields) &
      (if fields != {}: " Change these in Project > Project..., QC limits." else: "")
    marks.mark("map.noise tip " & hint)
    tip(hint)
  let ink = mapInk(t, st.settings.plot.display.colours, st.settings.plot.display.custom)
  for f in FilterOrder:
    igPushID_Int(cint(ord(f) + 1000))
    # its mark, as the map draws it: a shape of its own, the colour of its kind
    glyphIcon(filterInk(t, f, ink.background), ink.background, f.shapeOf, FilterMarks[f].symbol,
      "##mark")
    marks.mark("map.filter mark " & $f)
    igSameLine(0, -1)
    var on = f in st.settings.map.filters
    let h = if on: hits[f] else: FilterHits()
    p.filterLabels[f] = filterLabel(f, h)
    if igCheckbox(filterLabel(f, h).cstring, addr on):
      var s = st.settings
      if on: s.map.filters.incl f else: s.map.filters.excl f
      res.commands.add Command(kind: ckSettings, settings: s)
    marks.mark("map.filter " & $f)
    tip(filterTip(f, h, st.amplitudeInEffect.outlierZ))
    if on and h.traces.len > 0:
      igSameLine(0, -1)
      if igSmallButton("Select"):
        res.commands.add Command(kind: ckSelect, traces: h.traces, mode: smReplace)
      marks.mark("map.filter select " & $f)
      tip("Select these " & $h.traces.len & " traces in the plot")
    if f == mfPositionOff and on: p.toleranceRow(st, marks, res)
    igPopID()
  let geometry = geometryShown(st)
  if geometry.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igPushTextWrapPos(igGetCursorPosX() + NoiseWrapEm * igGetFontSize())
    for line in geometry: igTextUnformatted(line.cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("map.geometry")
    tip("The file's own header positions are compared with the positions in force: the " &
      "survey's stations, or their station moves. A trace with no position, or whose station " &
      "the survey lacks, cannot be compared. The first-break filters do not judge a trace " &
      "where no break was found, nor one beyond the offsets where breaks are seen, as the " &
      "overlay does not." & (if st.recordQc.geometry.projectSurvey:
      " This file is not joined to the project's survey: its headers are compared with it " &
      "by the stations they name." else: ""))

proc colourPick(id, mark, now: string; items, itemMarks: openArray[string]; picked: int;
    marks: var Marks): int =
  ## The choice made in the combo, or -1 when it was not changed.
  result = -1
  igSetNextItemWidth(round(igCalcTextSize("Crossline".cstring, nil, false, -1).x +
    2 * igGetStyle().FramePadding.x + 24))
  if igBeginCombo(id.cstring, now.cstring, 0):
    for k, item in items:
      if igSelectable_Bool((item & "##" & id & $k).cstring, k == picked, 0,
          ImVec2_c(x: 0, y: 0)):
        result = k
      if k < itemMarks.len: marks.mark(itemMarks[k])
    igEndCombo()
  marks.mark(mark)

proc drawColourBy(st: AppState; marks: var Marks; res: var MapOutput) =
  ## Colour by stored faults or mean RMS, in the Layers list, before the groups.
  igAlignTextToFramePadding()
  igTextUnformatted("Colour by", nil)
  igSameLine(0, 8)
  var s = st.settings
  const byItems = ["Off", "Faults", "Mean RMS"]
  let by = colourPick("##map.colour.by", "map.colour by", $s.map.colourBy, byItems,
    ["map.colour by off", "map.colour by faults", "map.colour by mean"], ord(s.map.colourBy),
    marks)
  if by >= 0: s.map.colourBy = ColourBy(by)
  tip("Colour each survey station by its stored faults, or by its mean RMS. " &
    "Unmeasured stations stay a labelled no-data colour.")
  if s.map.colourBy != cbOff:
    igSameLine(0, 8)
    const sides = ["Receivers", "Sources"]
    let side = colourPick("##map.colour.side", "map.colour side", sides[s.map.colourSide],
      sides, ["map.colour side receivers", "map.colour side sources"], s.map.colourSide, marks)
    if side >= 0: s.map.colourSide = side
    igSameLine(0, 8)
    const comps = ["All traces", "Hydrophone", "Vertical", "Inline", "Crossline"]
    let compAt = s.map.colourComponent + 1
    let comp = colourPick("##map.colour.component", "map.colour component", comps[compAt],
      comps, ["map.colour component all", "map.colour component 0", "map.colour component 1",
        "map.colour component 2", "map.colour component 3"], compAt, marks)
    if comp >= 0: s.map.colourComponent = comp - 1
    let note = st.mapCounts.status
    if note.len > 0:
      igTextUnformatted(note.cstring, nil)
      marks.mark("map.colour status")
  if s.map != st.settings.map: res.commands.add Command(kind: ckSettings, settings: s)

proc drawLayers(p: var MapStripUi; st: AppState; layers: openArray[MapLayerView];
    marks: var Marks; hits: array[MapFilter, FilterHits]; t: Theme;
    folds: var FoldUi; unders: var UnderlayUi; res: var MapOutput) =
  ## The layers popover, in groups: the Preplot (the survey files), then the
  ## Recorded (the open files' own positions), each with its own toggle and
  ## its layers under it (each with its colour and toggle; greyed out while
  ## the group is hidden), then the highlight. Units the files disagree on
  ## are said first. Its commands and the underlay found go into `res`.
  let disagree = st.unitsDisagree
  if disagree.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igPushTextWrapPos(igGetCursorPosX() + 34 * igGetFontSize())
    igTextUnformatted((disagree & ".").cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("map.units disagree")
  drawColourBy(st, marks, res)
  for g in MapGroup:
    var on = g notin st.settings.map.hiddenGroups
    let label = $g & (case g
      of mgPreplot: ": the survey files"
      of mgRecorded: ": the seismic files"
      of mgUnderlays: ": GeoTIFF files under the map")
    if igCheckbox(label.cstring, addr on):
      var s = st.settings
      if on: s.map.hiddenGroups.excl g else: s.map.hiddenGroups.incl g
      res.commands.add Command(kind: ckSettings, settings: s)
    marks.mark("map.group " & ($g).toLowerAscii)
    tip(groupTips[g])
    igIndent(0)
    var any = false
    igBeginDisabled(not on)
    if g == mgUnderlays:
      any = st.underlays.len > 0
      unders.drawRows(st, marks, res.commands, t, res.findUnderlay)
    else:
      for i, l in layers:
        if l.key.kind notin {mlHighlight, mlShotLog} and l.group == g:
          any = true
          layerRow(l, i, st.project.dir, marks, res)
    igEndDisabled()
    if not any and g == mgUnderlays:
      igPushTextWrapPos(igGetCursorPosX() + 34 * igGetFontSize())
      igTextDisabled("%s", NoUnderlays.cstring)
      igPopTextWrapPos()
      marks.mark("map.no underlays")
    if not any and g != mgUnderlays:
      let none = if g == mgPreplot: "No survey file loaded (open SPS or SEG P1 files)"
                 else: "No seismic file whose traces carry positions is open"
      igTextDisabled("%s", none.cstring)
    case g
    of mgPreplot:
      drawTemplateRow(st, marks, res)
      folds.drawFoldRow(st, marks, res.commands)
    of mgRecorded: drawShotsRow(st, marks, res)
    of mgUnderlays: discard
    igUnindent(0)
  var shotLogs = false # a log with positions only: no entry, not even an empty one, else
  for l in layers: shotLogs = shotLogs or l.key.kind == mlShotLog
  if shotLogs:
    igTextUnformatted("Shot log".cstring, nil)
    marks.mark("map.shotlogs")
    tip("The shot table's shots, when its columns give positions")
    igIndent(0)
    for i, l in layers:
      if l.key.kind == mlShotLog: layerRow(l, i, st.project.dir, marks, res)
    igUnindent(0)
  p.drawFilters(st, hits, t, marks, res)
  igSeparator()
  for i, l in layers:
    if l.key.kind == mlHighlight: layerRow(l, i, st.project.dir, marks, res)

proc widest(texts: openArray[string]): float32 =
  for t in texts: result = max(result, igCalcTextSize(t.cstring, nil, false, -1).x)

proc placePopover(at: ImVec2_c; width: float32) =
  ## Opens the next popup with its top-left corner at `at`, moved left as
  ## far as needed for a popup `width` wide (its widest line) to stay inside
  ## the main window. Crossing the edge during a press can put the release
  ## in a different window even when focus stays put.
  let vp = igGetMainViewport()
  let room = width + 2 * igGetStyle().WindowPadding.x + 3 * igGetFrameHeight()
  let x = max(vp.WorkPos.x, min(at.x, vp.WorkPos.x + vp.WorkSize.x - room))
  igSetNextWindowPos(ImVec2_c(x: x, y: at.y), ImGui_Cond_Always.cint, ImVec2_c(x: 0, y: 0))
  # Never past the main window's bottom either: a longer one scrolls.
  igSetNextWindowSizeConstraints(ImVec2_c(x: 0, y: 0), ImVec2_c(x: vp.WorkSize.x,
    y: max(igGetFrameHeight() * 4, vp.WorkPos.y + vp.WorkSize.y - at.y - 8)), nil, nil)

proc layersWidth(layers: openArray[MapLayerView]; words: openArray[string]): float32 =
  # Reserve the scrollbar too. Fold totals can make the popover scroll during
  # a click, when spilling into a separate window would lose the press.
  let style = igGetStyle()
  var lines = @[$mgPreplot & ": the survey files", TemplateLabel,
    $mgUnderlays & ": GeoTIFF files under the map",
    "Shots in the folder: 10000 of 10000 sources have a file",
    "Missing from the template  (not checked)  Select",
    "No survey file loaded (open SPS or SEG P1 files)",
    "No seismic file whose traces carry positions is open",
    "Pre-plot fold: max fold 99999", "Bin along the receiver lines:  natural  US survey ft"]
  for l in layers: lines.add l.name & "  (" & $l.points & ")"
  max(widest(lines), min(widest(words), NoiseWrapEm * igGetFontSize())) +
    style.IndentSpacing + scaleWidth() + style.ItemSpacing.x + style.ScrollbarSize

proc drawStrip*(p: var MapStripUi; st: AppState; layers: openArray[MapLayerView];
    hits: array[MapFilter, FilterHits]; rulerOn: bool; t: Theme; folds: var FoldUi;
    unders: var UnderlayUi; marks: var Marks): MapStripOutput =
  ## Draws the strip and popovers, returning commands, dialog requests, the view request
  ## and whether the ruler button was clicked.
  let right = igGetCursorScreenPos().x + igGetContentRegionAvail().x
  var under: array[2, ImVec2_c] # below the Layers button and below the gear
  p.stripGroup(0, right, 0):
    if button(IconLayers & "  Layers##layers", marks, "map.layers"):
      igOpenPopup_Str(layersId, 0)
    under[0] = ImVec2_c(x: igGetItemRectMin().x, y: igGetItemRectMax().y)
    tip("Show or hide each group of layers and each layer: the Preplot (the survey " &
      "files' sources and receivers), the Recorded (the seismic files' own positions), " &
      "the highlight")
  p.stripGroup(1, right, 14):
    if button(IconZoomOut & "##zoomout", marks, "map.zoom out"): result.ask = maZoomOut
    tip("Zoom out (-, or the wheel)")
    igSameLine(0, 2)
    if button(IconZoomIn & "##zoomin", marks, "map.zoom in"): result.ask = maZoomIn
    tip("Zoom in (+, or the wheel)")
    igSameLine(0, 2)
    if button(IconFit & "##fit", marks, "map.fit"): result.ask = maFit
    tip("Fit all: the whole survey, or the underlays when there is no survey (Ctrl+0)")
    igSameLine(0, 2)
    igBeginDisabled(st.map.back.len == 0)
    if button(IconPrevious & "##back", marks, "map.back"):
      result.output.commands.add Command(kind: ckMapBack)
    igEndDisabled()
    tip("Back to the view before (Backspace, Alt+Left)")
  p.stripGroup(2, right, 14):
    if rulerOn:
      igPushStyleColor_Vec4(ImGui_Col_Button.cint, vec4(t.roles[rlSelection]))
      igPushStyleColor_Vec4(ImGui_Col_ButtonHovered.cint, vec4(t.roles[rlHover]))
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
    result.rulerClicked = button(IconRuler & "  Ruler##ruler", marks, "map.ruler button")
    if rulerOn: igPopStyleColor(3)
    tip("Ruler (on/off): drag on the map to measure a distance and bearing, in " &
      lengthUnitName(st.shownLengths.unit) & ". Ctrl+drag measures and turns it on. " &
      "Clicking it while it is on takes the line away.")
  p.stripGroup(3, right, 14):
    if button(IconSettings & "##more", marks, "map.more"): igOpenPopup_Str(moreId, 0)
    under[1] = ImVec2_c(x: igGetItemRectMin().x, y: igGetItemRectMax().y)
    tip("Where the map describes the point under the pointer, and the unit of its lengths")
  placePopover(under[0], layersWidth(layers, noiseLines(st)))
  if igBeginPopup(layersId, 0):
    p.drawLayers(st, layers, marks, hits, t, folds, unders, result.output)
    igEndPopup()
  placePopover(under[1], widest(["In US survey feet (ftUS: 1200/3937 m)",
    "As the survey gives them (US survey feet, ftUS)", "In a strip along the map's bottom"]))
  if igBeginPopup(moreId, 0):
    igSeparatorText("Underlays")
    if igMenuItem_Bool("Add underlay...", nil, false, true): result.output.addUnderlay = true
    marks.mark("map.more.add underlay")
    tip("Draw a GeoTIFF file under the map (a .tif or .tiff dropped on the map does the same)")
    igSeparatorText("The point under the pointer")
    let now = st.settings.map.info
    for (m, label) in [(miPopup, "In a popup beside the pointer"),
        (miStrip, "In a strip along the map's bottom")]:
      if igRadioButton_Bool(label.cstring, now == m) and now != m:
        var s = st.settings
        s.map.info = m
        result.output.commands.add Command(kind: ckSettings, settings: s)
      marks.mark("map.more." & $m)
      tip(if m == miPopup: "Describe the point in a popup beside the pointer"
          else: "Describe the point in a strip along the map's bottom")
    igSeparatorText("Lengths (the scale bar, the ruler)")
    let u = st.surveyUnit
    let convertible = not metresPerUnit(u).isNaN
    let own = if u == suNotGiven: "not given" else: $u & ", " & u.abbreviation
    for (m, label) in [(dlSurvey, "As the survey gives them (" & own & ")"),
        (dlMetres, "In metres (m)"), (dlFeet, "In feet (ft: 0.3048 m)"),
        (dlUsFeet, "In US survey feet (ftUS: 1200/3937 m)")]:
      igBeginDisabled(m != dlSurvey and not convertible)
      let now = st.settings.map.lengths
      if igRadioButton_Bool(label.cstring, now == m) and now != m:
        var s = st.settings
        s.map.lengths = m
        result.output.commands.add Command(kind: ckSettings, settings: s)
      igEndDisabled()
      marks.mark("map.more." & $m)
      if m != dlSurvey and not convertible and igIsItemHovered(
          ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
        igTextUnformatted("Nothing says what the survey's unit is, so lengths cannot be " &
          "converted (the scale bar says \"units\")", nil)
        igEndTooltip()
      elif igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
        igTextUnformatted("The unit of the scale bar, the ruler and the lengths read out", nil)
        igEndTooltip()
    igEndPopup()
