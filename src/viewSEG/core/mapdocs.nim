## The Map window's control words and the named `mapOptions` read. One table gives each
## control's label and tooltip to the window and to the agent. The layer rows of the Layers
## popover are not here (`layerDocs` describes them); the filters and the noise exclusion
## come from `filterDocs` and `noiseDocs`. A control with no tooltip has an empty
## explanation. The window supplies its fold display, underlay progress and ruler state.

import std/[json, math, strutils]
import foldjobs, foldsplit, geometryqc, mapkinds, mapunits, optiondocs, settings, spread, state,
    underlayrows, underlays
from reads/panels import positionToleranceSetting

type
  MapOption* = enum ## A control of the Map window, in draw order.
    moLayers
    moZoomOut
    moZoomIn
    moFit
    moBack
    moRuler
    moMore
    moColourBy
    moColourSide
    moColourComponent
    moGroupPreplot
    moTemplate
    moTemplatePatch
    moTemplateBox
    moTemplateLines
    moTemplateChannels
    moTemplateInline
    moTemplateCrossline
    moFoldStored
    moFoldPreplot
    moFoldActual
    moFoldDifference
    moBinAlong
    moBinAcross
    moOffsets
    moOffsetPick
    moSectors
    moSectorPick
    moGroupRecorded
    moShots
    moGroupUnderlays
    moTolerance
    moAddUnderlay
    moInfoPopup
    moInfoStrip
    moLenSurvey
    moLenMetres
    moLenFeet
    moLenUsFeet

  UnderlayControl* = enum ## A control of one underlay's row.
    ucShow
    ucOpacity
    ucMenu
    ucUp
    ucDown
    ucChooseSystem
    ucAsTheFileSays
    ucFind
    ucRemove

  MapInputs* = object
    ## Display state held by the Map window.
    foldLabels*: array[FoldKind, string] ## "" gives the layer's name.
    foldWhy*: array[FoldKind, string]    ## Why a fold layer cannot be ticked, "" when it can.
    underlayPieces*: seq[UnderlayPieces] ## Progress of the window's underlay reads.
    rulerOn*: bool                       ## Whether the ruler button is on.

template underlayWord(key, name: string; tip = ""): OptionDoc =
  OptionDoc(id: "map.underlay." & key, label: name, explain: tip)

const
  OpacityStep* = 5                       ## the opacity slider moves in steps of this many per cent
  NoUnderlays* = "No underlay. Add one from the map's gear menu, or drop a GeoTIFF on " &
    "the map."                           ## what the Layers popover says when no underlay is listed
  FoldNames*: array[FoldKind, string] = ["Pre-plot fold", "Actual fold", "Fold difference"]
    ## the fold layers' names
  ColourByItems*: array[ColourBy, string] = ["Off", "Faults", "Mean RMS"]
    ## the choices of the Colour by list
  ColourSides*: array[2, string] = ["Receivers", "Sources"]
    ## the choices of the list that picks the stations to colour
  ColourComponents*: array[5, string] = ["All traces", "Hydrophone", "Vertical", "Inline",
    "Crossline"]                         ## the choices of the list that picks the traces to colour by
  SplitTip* = "Restricts the fold layers to one class of offsets (the distance from source " &
    "to receiver; the edges are in the survey's length unit, such as 0, 1000, 2000, 4000: a " &
    "class holds its first edge up to but not including the next) or to one sector of the " &
    "bearing from source to receiver (2 to 36 sectors, the first starting at north, " &
    "clockwise; many sectors on a fine grid need much memory, and are refused beyond the " &
    "budget). Draw one of them, or All. Only one restriction applies at a time: " &
    "choosing an offset class sets the azimuth to All, and the reverse. The recorded fold " &
    "of every class is counted at once, so another class draws without reading the files " &
    "again."                             ## the tooltip of the offset and azimuth boxes and their pickers
  FoldTips*: array[FoldKind, string] = [
    "Off by default. The pre-plot fold: how many source-receiver pairs the " &
      "relation (X) records plan for each bin of a grid laid on the survey's midpoints, as a " &
      "heat map under the points. The grid follows the receiver lines; the bin is half the " &
      "receiver interval by half the source interval unless you give one below. One fold " &
      "layer is drawn at a time: ticking one unticks the others.",
    "Off by default. The fold of the traces recorded in the seismic files the Files " &
      "window lists (its subfolders' files when it includes them), over the same bins as the " &
      "pre-plot fold. Each trace is counted once, at the midpoint of its source and receiver " &
      "(the map's survey and the station moves applied in memory; the files are not " &
      "changed); traces that are not live, that have no positions or that fall outside the " &
      "grid are left out and counted; killed traces (yours or a trace rule's) are counted " &
      "like any other, and their number is told. A file reached twice through a link is " &
      "counted once, but copies of one recording in the folder (a converted copy beside its " &
      "original) are counted twice. Files are read with the default options, also one " &
      "opened with Reopen with options. One fold layer is drawn at a time: ticking one " &
      "unticks the others.",
    "Off by default. The pre-plot fold less the recorded fold, per bin: " &
      "positive is short of the plan (red), negative is more than planned (blue), 0 (as " &
      "planned) is a light grey; a bin with neither a plan nor a trace is left clear. " &
      "The files are those of the recorded fold layer. One fold layer is drawn at a time: " &
      "ticking one unticks the others."] ## the fold layers' tooltips
  GroupLabels*: array[MapGroup, string] = [": the survey files", ": the seismic files",
    ": GeoTIFF files under the map"]     ## what follows the group's name in its tick

  MapChange = "command \"" & $ckMapOptions & "\": mapOptions ("
  NeedsKeep = ". Requires keep."
  UnderlayChange = "command \"" & $ckUnderlay & "\": underlayDo "
  NoGroupCommand = "No command hides a group; `map layer` shows or hides one layer. The " &
    "group is a setting that only the window keeps."
  NoLocalCommand = "A setting only the window keeps: no command sets it."
  NoPopoverCommand = "It opens a popover of the window; no command opens it."

  Words: array[MapOption, OptionDoc] = block:
    template row(key, name: string; tip = ""): OptionDoc =
      OptionDoc(id: "map." & key, label: name, explain: tip)
    [
      moLayers: row("layers", "Layers", "Show or hide each group of layers and each layer: " &
        "the Preplot (the survey files' sources and receivers), the Recorded (the seismic " &
        "files' own positions), the highlight"),
      moZoomOut: row("zoom.out", "Zoom out", "Zoom out (-, or the wheel)"),
      moZoomIn: row("zoom.in", "Zoom in", "Zoom in (+, or the wheel)"),
      moFit: row("fit", "Fit all", "Fit all: the whole survey, or the underlays when " &
        "there is no survey (Ctrl+0)"),
      moBack: row("back", "Back", "Back to the view before (Backspace, Alt+Left)"),
      moRuler: row("ruler", "Ruler"),
      moMore: row("more", "Map settings", "Where the map describes the point under the " &
        "pointer, and the unit of its lengths"),
      moColourBy: row("colour.by", "Colour by", "Colour each survey station by its stored " &
        "faults, or by its mean RMS. Unmeasured stations stay a labelled no-data colour."),
      moColourSide: row("colour.side", "Colour by, stations list (beside Colour by)"),
      moColourComponent: row("colour.component",
        "Colour by, traces list (beside the stations)"),
      moGroupPreplot: row("group.preplot", $mgPreplot & GroupLabels[mgPreplot],
        "The survey files (SPS, SEG P1): the sources and receivers the survey planned"),
      moTemplate: row("template", "Template box: the spread planned for the shot",
        "Off by default. A box round the receivers the relation (X) records plan for the " &
        "record shown (dark) and for the source under the pointer (the hover colour); for " &
        "a file of receiver gathers, round the shots the O records plan for the receiver. " &
        "With no relation file loaded, the planned spreads are generated from the " &
        "template given here."),
      moTemplatePatch: row("template.patch", "Lines × stations"),
      moTemplateBox: row("template.box", "A distance box"),
      moTemplateLines: row("template.lines", "lines ×"),
      moTemplateChannels: row("template.channels", "stations, centred on the source"),
      moTemplateInline: row("template.inline", "along the receiver lines, ±"),
      moTemplateCrossline: row("template.crossline", "across"),
      moFoldStored: row("fold.stored", "Stored fold", "The project's stored fold, not a " &
        "count of the files: the folder, the bin size and the azimuth do not change its " &
        "bins. Pre-plot fold is the survey's; Fold difference is that less the stored " &
        "fold, where both are on one grid."),
      moFoldPreplot: row("fold.preplot", FoldNames[fkPreplot], FoldTips[fkPreplot]),
      moFoldActual: row("fold.actual", FoldNames[fkActual], FoldTips[fkActual]),
      moFoldDifference: row("fold.difference", FoldNames[fkDifference],
        FoldTips[fkDifference]),
      moBinAlong: row("fold.along", "Bin along the receiver lines:"),
      moBinAcross: row("fold.across", "Bin across them:"),
      moOffsets: row("fold.offsets", "Offsets:", SplitTip),
      moOffsetPick: row("fold.offsets.pick", "Draw:", SplitTip),
      moSectors: row("fold.sectors", "Azimuth sectors:", SplitTip),
      moSectorPick: row("fold.sectors.pick", "Draw:", SplitTip),
      moGroupRecorded: row("group.recorded", $mgRecorded & GroupLabels[mgRecorded],
        "What the seismic files say: their traces' own positions, as their headers give " &
        "them or as a join with the survey files made them"),
      moShots: row("shots", "Shots in the folder", "The survey's sources whose record is " &
        "in a file of the folder listed are ringed, and a click on one shows that file at " &
        "its record. The files are read in the background (their shots are kept beside " &
        "the index cache, so the folder listed again reads none), while a survey file " &
        "with sources is loaded."),
      moGroupUnderlays: row("group.underlays", $mgUnderlays & GroupLabels[mgUnderlays],
        "The underlays: GeoTIFF files drawn under the survey, the top one over the others"),
      moTolerance: row("filter.tolerance", "more than", "How far a trace's own header " &
        "position may be from its station's position in force (the survey's, or a station " &
        "move's) before it is marked, in the survey's unit: from " & $MinPositionTolerance &
        " to " & $MaxPositionTolerance & ". Empty: " & lengthWords(DefaultMetres, suMetres) &
        ", or " & lengthWords(DefaultFeet, suFeet) & " when the survey is in feet. A " &
        "number typed is kept as typed: when a survey in another unit is loaded it is " &
        "read in that unit, not converted."),
      moAddUnderlay: row("more.add-underlay", "Add underlay...", "Draw a GeoTIFF file " &
        "under the map (a .tif or .tiff dropped on the map does the same)"),
      moInfoPopup: row("more.info.popup", "In a popup beside the pointer",
        "Describe the point in a popup beside the pointer"),
      moInfoStrip: row("more.info.strip", "In a strip along the map's bottom",
        "Describe the point in a strip along the map's bottom"),
      moLenSurvey: row("more.lengths.survey", "As the survey gives them",
        "The unit of the scale bar, the ruler and the lengths read out"),
      moLenMetres: row("more.lengths.metres", "In metres (m)",
        "The unit of the scale bar, the ruler and the lengths read out"),
      moLenFeet: row("more.lengths.feet", "In feet (ft: 0.3048 m)",
        "The unit of the scale bar, the ruler and the lengths read out"),
      moLenUsFeet: row("more.lengths.us-feet", "In US survey feet (ftUS: 1200/3937 m)",
        "The unit of the scale bar, the ruler and the lengths read out")]

  UnderlayWords*: array[UnderlayControl, OptionDoc] = [
    ucShow: underlayWord("show", "", "Show or hide this underlay"),
    ucOpacity: underlayWord("opacity", "Opacity",
      "How much of the underlay shows, in steps of 5 per cent"),
    ucMenu: underlayWord("menu", "...",
      "More for this underlay: its coordinate system, taking it off the map"),
    ucUp: underlayWord("up", "Up", "Move this underlay up: it is drawn over the ones below it"),
    ucDown: underlayWord("down", "Down", "Move this underlay down"),
    ucChooseSystem: underlayWord("system", $riChooseSystem, "Choose the coordinate system " &
      "the file's numbers are in, when it states none or states the wrong one"),
    ucAsTheFileSays: underlayWord("file-system", $riAsTheFileSays,
      "Go back to the system the file states"),
    ucFind: underlayWord("find", $riFind, "Say where this file is now"),
    ucRemove: underlayWord("remove", $riRemove,
      "Take the underlay off the map (the file is not touched)")]
    ## the words of one underlay's controls; a row's ID adds the underlay's ID

template mapWords*(o: MapOption): untyped =
  ## The ID, label and tooltip of a control, read in place from the static table.
  Words[o]

func foldKindOf(o: MapOption): FoldKind =
  case o
  of moFoldActual: fkActual
  of moFoldDifference: fkDifference
  else: fkPreplot

func rulerTip*(unit: string): string =
  ## The Ruler button's tooltip, with the unit lengths are stated in.
  "Ruler (on/off): drag on the map to measure a distance and bearing, in " & unit &
    ". Ctrl+drag measures and turns it on. Clicking it while it is on takes the line away."

func shotsLabel*(sources, withFile: int): string =
  ## The Shots in the folder tick: how many of the survey's sources have a file.
  let title = Words[moShots].label
  if sources == 0: result = title & " (with a survey file's sources loaded)"
  else: result = title & ": " & $withFile & " of " & $sources & " sources have a file"

func described(o: MapOption; value: string; change = ""; refused = ""; why = ""; label = "";
    explain = ""): OptionDoc =
  ## A control's row: the table's words (or the live `label` and `explain`), its value and
  ## whether it can be used.
  result = Words[o]
  if label.len > 0: result.label = label
  if explain.len > 0: result.explain = explain
  result.value = value
  result.whyNot = why
  result.available = why.len == 0
  result.change = change
  result.refused = (if change.len == 0: refused else: "")

func lengthLabel*(m: MapLengths; own: string): string =
  ## The line of a length unit in the gear popover; `own` names the survey's unit.
  if m == dlSurvey: Words[moLenSurvey].label & " (" & own & ")"
  else:
    case m
    of dlMetres: Words[moLenMetres].label
    of dlFeet: Words[moLenFeet].label
    else: Words[moLenUsFeet].label

const NotConvertible* = "Nothing says what the survey's unit is, so lengths cannot be " &
  "converted (the scale bar says \"units\")" ## why the metre and feet choices are disabled

func onOff(on: bool): string = (if on: "on" else: "off")

func boxText(v: float64): string = (if v > 0: $v else: "natural")

func halfText(v: float64): string =
  ## A template half-width as its box draws it, with one decimal.
  formatFloat(v, ffDecimal, 1)

func shotSources(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: result += l.points[prSource].len

func mapNumberText*(v: float64): string =
  ## Formats a number as the map's input box shows it.
  if v == round(v) and abs(v) < 1e15: $int64(v) else: $v

func toleranceUnit*(st: AppState): SurveyUnit =
  ## The unit of the position tolerance box, from the active check or the survey.
  let g = st.recordQc.geometry
  if g.ready and g.tolerance > 0: g.positionUnit else: st.surveyUnit

func underlayControl*(item: RowItem): UnderlayControl =
  ## The option row matching an underlay menu item.
  result = [riChooseSystem: ucChooseSystem, riAsTheFileSays: ucAsTheFileSays,
    riFind: ucFind, riRemove: ucRemove][item]

func underlayControlId*(c: UnderlayControl; id: int): string =
  ## Identifies a control by the underlay's ID, which survives reorder and relinking.
  result = UnderlayWords[c].id & "." & $id

func underlayRow(u: UnderlayRowView; c: UnderlayControl; kept, hidden: bool;
    why = ""): OptionDoc =
  result = UnderlayWords[c]
  result.id = underlayControlId(c, u.id)
  result.whyNot = if hidden: "Underlays is hidden" else: why
  result.available = result.whyNot.len == 0
  case c
  of ucShow:
    result.label = u.name
    if u.tooltip.len > 0: result.explain = u.tooltip
    result.value = onOff(u.tick)
  of ucOpacity: result.value = $u.percent & "%"
  else: discard
  let action = case c
    of ucShow: uaShow
    of ucOpacity: uaOpacity
    of ucUp: uaMoveUp
    of ucDown: uaMoveDown
    of ucChooseSystem: uaSystem
    of ucAsTheFileSays: uaClearSystem
    of ucFind: uaFind
    of ucRemove: uaRemove
    of ucMenu:
      result.refused = NoPopoverCommand
      return
  result.refused = underlayAgentRefusal(action, u.key, u.byAgent, kept)
  if result.refused.len == 0:
    result.change = UnderlayChange & escapeJson($action) & ", underlayFile " & escapeJson(u.key)
    result.change.add(case action
      of uaShow: ", underlayShown"
      of uaOpacity: ", underlayOpacity (0 to 1)"
      of uaSystem: ", underlayCode (\"EPSG:32614\")"
      of uaFind: ", underlayFound (the path it is now at)"
      else: "")
    result.change.add(if kept: NeedsKeep else: ". Requires change.")
    if not kept or action in {uaShow, uaOpacity}: result.change.add " For this session."

proc mapDocs*(st: AppState; inputs: MapInputs): seq[OptionDoc] =
  ## The window's controls in draw order, with their state now: the strip, the Layers popover
  ## (the underlays' rows after their group, the filters and the noise exclusion from
  ## `filterDocs` and `noiseDocs`) and the gear popover.
  let m = st.settings.map
  let relation = st.survey.listedLayer(rdSource) >= 0
  let foldAny = m.foldLayer or m.foldActual or m.foldDifference
  result.add described(moLayers, "", refused = NoPopoverCommand)
  let view = "command \"" & $ckMapView & "\": mapView (centre: x, y; perPixel: survey " &
    "units a pixel)"
  result.add described(moZoomOut, "", view)
  result.add described(moZoomIn, "", view)
  result.add described(moFit, "",
      refused = "No command fits the view; `map view` sets the centre and the " &
    "scale")
  result.add described(moBack, "", "command \"" & $ckMapBack & "\"",
    why = (if st.map.back.len == 0: "There is no earlier view" else: ""))
  result.add described(moRuler, onOff(inputs.rulerOn),
      refused = "A measure made by dragging on the map: no command draws it",
    explain = rulerTip(lengthUnitName(st.shownLengths.unit)))
  result.add described(moMore, "", refused = NoPopoverCommand)
  result.add described(moColourBy, $m.colourBy, MapChange &
    "colourBy: \"off\", \"faults\" or \"mean RMS\")" &
    NeedsKeep)
  let colourOff = if m.colourBy == cbOff: "Shown once Colour by is not Off" else: ""
  result.add described(moColourSide, ColourSides[m.colourSide].toLowerAscii,
    MapChange & "colourSide: \"receivers\" or \"sources\")" & NeedsKeep, why = colourOff)
  result.add described(moColourComponent, ColourComponents[m.colourComponent + 1].toLowerAscii,
    MapChange & "colourComponent: \"all traces\", \"hydrophone\", \"vertical\", " &
    "\"inline\" or \"crossline\")" & NeedsKeep, why = colourOff)
  result.add described(moGroupPreplot, onOff(mgPreplot notin m.hiddenGroups),
      refused = NoGroupCommand)
  let shape = "command \"" & $ckMapOptions & "\": mapOptions (spreadTemplate: "
  let noTemplate = if not m.templateBox: "Shown once the template box is ticked"
    elif relation: "Not used: a relation file is loaded and gives the planned spreads"
    else: ""
  result.add described(moTemplate, onOff(m.templateBox),
      refused = "No command shows or hides the template " &
    "box; `mapOptions.spreadTemplate` sets the template it is drawn from")
  result.add described(moTemplatePatch, onOff(m.spreadTemplate.shape == tsPatch),
    shape & "shape: \"lines × channels\")" & NeedsKeep, why = noTemplate)
  result.add described(moTemplateBox, onOff(m.spreadTemplate.shape == tsBox),
    shape & "shape: \"box\")" & NeedsKeep, why = noTemplate)
  let patch = if m.spreadTemplate.shape == tsPatch: noTemplate else: "Used by a patch"
  let box = if m.spreadTemplate.shape == tsBox: noTemplate else: "Used by a distance box"
  result.add described(moTemplateLines, $m.spreadTemplate.lines, shape & "lines)" & NeedsKeep,
      why = patch)
  result.add described(moTemplateChannels, $m.spreadTemplate.channels, shape & "channels)" &
    NeedsKeep,
    why = patch)
  result.add described(moTemplateInline, m.spreadTemplate.inlineHalf.halfText,
    shape & "inlineHalf)" &
    NeedsKeep,
    why = box)
  result.add described(moTemplateCrossline, m.spreadTemplate.crosslineHalf.halfText, shape &
    "crosslineHalf)" &
    NeedsKeep, why = box, label = Words[moTemplateCrossline].label & " " & st.unitsOf)
  let fold = "command \"" & $ckMapOptions & "\": mapOptions (fold: "
  result.add described(moFoldStored, onOff(m.foldStored), fold & "stored)" & NeedsKeep)
  for o in [moFoldPreplot, moFoldActual, moFoldDifference]:
    let kind = foldKindOf(o)
    let on = [m.foldLayer, m.foldActual, m.foldDifference][ord(kind)]
    result.add described(o, onOff(on),
        fold & "layer: \"off\", \"pre-plot\", \"actual\" or \"difference\")" &
      NeedsKeep, why = (if on: "" else: inputs.foldWhy[kind]),
      label = (if inputs.foldLabels[kind].len > 0: inputs.foldLabels[kind] else: ""),
      explain = inputs.foldWhy[kind])
  let noFold = if foldAny: "" else: "Shown once a fold layer is ticked"
  result.add described(moBinAlong, boxText(m.foldAlong), fold & "along)" & NeedsKeep, why = noFold)
  result.add described(moBinAcross, boxText(m.foldAcross), fold & "across)" & NeedsKeep,
      why = noFold)
  result.add described(moOffsets, (if m.foldOffsets.len > 0: m.foldOffsets else: "all"),
    fold & "offsets: edges as text, \"\" for all)" & NeedsKeep, why = noFold)
  result.add described(moOffsetPick, $m.foldOffsetClass, fold & "offsetClass: 1-based, 0 for all)" &
    NeedsKeep,
    why = (if m.foldOffsets.len == 0: "Shown once offset edges are given" else: noFold))
  result.add described(moSectors, (if m.foldSectors > 0: $m.foldSectors else: "all"),
    fold & "sectors: 2 to 36, 0 for none)" & NeedsKeep, why = noFold)
  result.add described(moSectorPick, $m.foldSector, fold & "sector: 1-based, 0 for all)" &
    NeedsKeep,
    why = (if m.foldSectors < MinSectors: "Shown once azimuth sectors are given" else: noFold))
  result.add described(moGroupRecorded, onOff(mgRecorded notin m.hiddenGroups),
      refused = NoGroupCommand)
  let sources = st.shotSources
  result.add described(moShots, onOff(m.folderShots), MapChange & "folderShots)" & NeedsKeep,
    label = shotsLabel(sources, st.shots.pointRefs.len))
  result.add described(moGroupUnderlays, onOff(mgUnderlays notin m.hiddenGroups),
      refused = NoGroupCommand)
  let hidden = mgUnderlays in m.hiddenGroups
  for u in underlayRows(st.underlays, inputs.underlayPieces):
    let kept = st.inProject and not u.sessionOnly
    result.add underlayRow(u, ucShow, kept, hidden)
    result.add underlayRow(u, ucMenu, kept, hidden)
    for item in u.menu:
      result.add underlayRow(u, underlayControl(item.item), kept, hidden,
        (if item.enabled: "" else: "Not on offer for this underlay now"))
    result.add underlayRow(u, ucOpacity, kept, hidden)
    result.add underlayRow(u, ucUp, kept, hidden, (if u.canMoveUp: "" else: "It is the top one"))
    result.add underlayRow(u, ucDown, kept, hidden,
      (if u.canMoveDown: "" else: "It is the last one"))
  # The filters, the position tolerance after its filter, then the noise exclusion.
  var tolerance = mapWords(moTolerance)
  tolerance.value = mapNumberText(positionTolerance(st.positionToleranceSetting, st.toleranceUnit))
  tolerance.available = mfPositionOff in m.filters
  tolerance.whyNot = if tolerance.available: "" else: "Shown once the header position " &
    "filter is on"
  tolerance.change = "command \"" & $ckQcLimits & "\": qcSetTolerance true, " &
    "qcPositionTolerance (0 for the built-in default). Requires keep and a project"
  for (filter, hits, doc) in st.filterRows:
    result.add doc
    if hits.traces.len > 0:
      result.add OptionDoc(id: doc.id & ".select", label: FilterSelectLabel,
        explain: filterSelectTip(hits.traces.len), available: true,
        change: "command \"" & $ckSelect & "\": traces (the survey-wide IDs in " &
          "map.filters[" & escapeJson($filter) & "].traces), mode \"replace\"")
    if filter == mfPositionOff:
      result.add tolerance
  for n in st.settings.noise.noiseDocs: result.add n
  result.add described(moAddUnderlay, "", UnderlayChange &
    "\"add\", underlayFile (an absolute path). Requires change. At keep in a project, " &
    "the project keeps the underlay.")
  let info = [(moInfoPopup, miPopup), (moInfoStrip, miStrip)]
  for (o, i) in info: result.add described(o, onOff(m.info == i), refused = NoLocalCommand)
  let convertible = not metresPerUnit(st.surveyUnit).isNaN
  for (o, l) in [(moLenSurvey, dlSurvey), (moLenMetres, dlMetres), (moLenFeet, dlFeet),
      (moLenUsFeet, dlUsFeet)]:
    let why = if l != dlSurvey and not convertible: NotConvertible else: ""
    result.add described(o, onOff(m.lengths == l), refused = NoLocalCommand, label = lengthLabel(l,
      (if st.surveyUnit == suNotGiven: "not given" else: $st.surveyUnit & ", " &
        st.surveyUnit.abbreviation)),
      why = why, explain = why)
