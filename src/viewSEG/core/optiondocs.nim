## What each option of the map window says about itself: one table for the
## filters and the layers that both the window's tooltips and the agent's
## `state` read, so the two cannot differ. An `OptionDoc` is one option: its
## label as the window shows it, what it does, its value now, whether it can be
## used now, and how an agent changes it (or why it cannot).
##
## The window draws a tooltip from `filterTip` and `layerTip`; `filterDocs`
## and `layerDocs` give the same sentences, with the state, to the agent.
## `noiseDocs` describes the global noise exclusion controls in the map state, and
## `headersDocs` the Headers window's saved options in the headers state, and
## `shotLogDocs` the Shot log window's in the shot log state, and
## `componentColourDocs` the component colours in their state part.

import std/[math, strutils]
import firstbreaks, geometry, mapkinds, mapstate, noisearea, state, survey
from settingsnif import colourText

type
  OptionDoc* = object
    ## One option of a window, described for the window's tooltip and for the agent.
    id*: string
      ## stable, lower case, dotted: "map.filter.dead", "map.layer.highlight"; layer and underlay IDs end
      ## with their number, so two files with the same name still differ
    label*: string ## as the window shows it
    explain*: string ## what it does, in the tooltip's words
    unit*: string ## "" when it has none
    value*: string ## now, as text: "on", "off", a number
    available*: bool ## it can be used now
    whyNot*: string ## when it cannot: the reason the window shows
    change*: string
      ## how an agent changes it: the `command` kind and its arguments, as
      ## docs/agent-control.md spells them; "" when none is offered
    refused*: string ## when `change` is "": why no command is offered

const ResetLabel* = "Reset options" ## The button that puts a kind's options back.

func resetTip*(kind, opens: string): string =
  ## Reset's tooltip: back to the built-in options for `kind`, then what `opens` opens with.
  "Back to the built-in options for " & kind & ". They are then what " & opens & " opens with"

const ClearCase = "A station marked both by a first-break filter and by \"header position" &
  " disagrees with the survey\" is the clear case for \"Move this station\" in the" &
  " station-move menu"
  ## what the position filter's and the first-break filters' tips end with

const filterTips: array[MapFilter, string] = [
  "Traces the file marks dead in their headers",
  "Traces whose samples could not be decoded",
  "Traces you killed (the plot's menu, K)",
  "Traces outside the exclusion area (near the source) whose RMS is far above the others'" &
    " (robust z over 3.5)",
  "Traces with runs of samples at their maximum: a recorder or a conversion that saturated",
  "Traces with samples far above their neighbours (spikes)",
  "Traces whose every sample is the same value, not zero",
  "Traces whose RMS is far below the others' (robust z under -3.5), judged against the traces" &
    " outside the exclusion area",
  "Traces whose mean is large against their deviation",
  "Traces whose every sample is 0, whatever the header says",
  "Traces with a sample that is not a number, or infinite",
  "Stations the template (the relation records) plans for the record that it has no trace of",
  "Traces at stations the template does not list for the record",
  "Stations recorded twice in one component",
  "Traces that are not seismic (time breaks, aux references): counted, they have no place on the map",
  "Seismic traces the map cannot place (no coordinates, and no survey file has their station)",
  "Traces whose polarity you reversed (the plot's menu, R)",
  "Shots whose listed receivers are not those of the template the relation records describe",
  "Traces outside the exclusion area far louder than those either side of them on their own" &
    " line (a station that is loud against its neighbours, not noisy against the record)",
  "Traces whose noise was not judged: inside the exclusion area, whose sensor or station is" &
    " not known, or of a node with a component missing. They are not shown as good",
  "Traces whose own header receiver or source position is not where the survey puts their" &
    " station (a station that moved, or a survey that is not the file's). Any format. In the" &
    " station-move menu, \"Move this station > To the position in this trace's headers\"" &
    " follows it. " & ClearCase,
  "Traces whose first-break pick is further from the refraction model fitted to the record" &
    " than the record's own scatter allows (three times the scatter of the picks near the" &
    " model, never less than 12 ms), or whose break was found 100 to 400 ms from it (far off" &
    " the model): the first-break overlay's flags, the same traces it joins with a line on the" &
    " Seismic plot. Ticked with the overlay off, it has the overlay's picks made all the same;" &
    " the overlay stays off. " & ClearCase,
  "Traces whose first-break pick differs from those of the traces beside it on its receiver" &
    " line by more than the record's scatter allows: a wrong station, even where the breaks" &
    " bend away from a straight model. The first-break overlay's flags, as for \"off the" &
    " model\". " & ClearCase]

const FilterOrder* = [mfDead, mfUndecodable, mfKilled, mfNoisy, mfLouder, mfWeak, mfNotJudged,
  mfClipped, mfSpiky, mfConstant, mfDcOffset, mfAllZero, mfNotANumber, mfMissing, mfUnlisted,
  mfDuplicate, mfAuxiliary, mfNoPosition, mfReversed, mfSpreadDiffers, mfPositionOff,
  mfBreakOffModel, mfBreakOffNeighbours]
  ## the order the filters are listed in: the noisy-trace test's findings together
static: doAssert FilterOrder.len == ord(high(MapFilter)) + 1, "a filter is not listed"

const
  FilterChange = "command \"" & $ckMapFilters & "\": mapFilters (the whole enabled list, by" &
    " filter name, or [] to clear it). Requires keep."
  NoiseChange = "command \"" & $ckNoiseOptions & "\": noiseOptions (choice, edgeMs, radius)" &
    " sets the global values from Project > Settings. Project overrides take precedence." &
    " Requires keep."
  HeadersChange = "command \"" & $ckHeadersOptions & "\": headersOptions (tab, traceTab," &
    " followPointer, asDisplayed, columns, tableFields, tableScope; omitted fields stay)." &
    " Requires keep."
  ShotLogChange = "command \"" & $ckShotLogOptions & "\": shotLogOptions (followPlot)." &
    " Requires keep."
  ComponentColoursChange = "command \"" & $ckComponentColours & "\": componentColours" &
    " (hydrophone, vertical, inline, crossline; omitted fields stay). Requires keep."
  LayerChange = "command \"" & $ckMapLayer & "\": mapLayer (the layer's \"mapLayer\" in" &
    " state's map layers; the highlight's is {\"kind\": \"highlight\"}), shown (true or false," &
    " true when left out), mapScale (the size of the layer's items" &
    " from 0.25 to 8, 1 the automatic size; left out, the size stays)"

func slug(s: string): string =
  ## A word for an id: lower case, spaces as dashes.
  s.toLowerAscii.replace(' ', '-')

const FilterSelectLabel* = "Select" ## The filter button that selects its traces.

func filterId*(f: MapFilter): string =
  ## The stable ID of a filter's checkbox.
  result = "map.filter." & slug($f)

func filterSelectTip*(count: int): string =
  ## The tooltip for selecting the traces found by a filter.
  result = "Select these " & $count & " traces in the plot"

func filterLabel*(f: MapFilter; h: FilterHits): string =
  ## A filter's line in the Layers list: its name and what it found,
  ## "noisy  (3)", "missing from the template  (computing...)".
  let name = ($f)[0 .. 0].toUpperAscii & ($f)[1 .. ^1]
  name & (case h.state
    of fsOff: ""
    of fsComputing: "  (computing...)"
    of fsDone: "  (" & $h.count & ")"
    of fsNotChecked: "  (not checked)")

func zText(z: float64): string =
  ## `z` as a tip shows it: "6", "3.5".
  if z == round(z) and abs(z) < 1e15: $int64(z) else: $z

func filterTip*(f: MapFilter; h: FilterHits; outlierZ: float64): string =
  ## A filter's tooltip: what it marks, what it found or why it was not
  ## checked, and how the map marks it. The noisy and weak tips name `outlierZ`,
  ## the robust-z limit in effect, not the library's number.
  let what = case f
    of mfNoisy:
      "Traces outside the exclusion area (near the source) whose RMS is far above the " &
        "others' (robust z over " & zText(outlierZ) & ")"
    of mfWeak:
      "Traces whose RMS is far below the others' (robust z under -" & zText(outlierZ) &
        "), judged against the traces outside the exclusion area"
    else: filterTips[f]
  what & (if h.note.len > 0 and h.state == fsNotChecked: ".\nNot checked: " &
    h.note & "." elif h.note.len > 0 and h.state == fsDone: " (" & h.note & ")." else: ".") &
    "\nMarked on the map with a " & $f.shapeOf & (if FilterMarks[f].symbol == syNone: ""
    else: " with " & $FilterMarks[f].symbol & " inside") & ": the shape and the colour of " &
    $FilterMarks[f].family & "."

func lacks(st: AppState; f: MapFilter): string =
  ## What a filter that is off needs and does not have now; "" when it has it. A filter
  ## that is on says so itself, in its findings' note.
  let g = st.selection.activeGather
  let i = st.findSession(g.file)
  let recordShown = i >= 0 and g.gather in 0 ..< st.sessions[i].gathers.len
  if f in BreakFilters:
    if not recordShown:
      result = "needs a record shown: the first breaks are found in one record"
    elif st.sessions[i].isSignature: result = "does not apply to a signature file"
    elif st.sessions[i].gathered: result = GatherFilterWhy
    elif st.sessions[i].derived:
      result = "no first breaks are found for a record derived from another file"
  elif f in {mfMissing, mfUnlisted, mfDuplicate}:
    let domain = st.shownDomain
    if st.qcRelations(domain)[0].isNil and (domain != rdReceiver or st.surveyXSource.isNil):
      result = "needs a relation file: the template says which stations a record plans for"

iterator filterRows*(st: AppState): (MapFilter, FilterHits, OptionDoc) =
  ## Yields each filter, its effective hits and its checkbox doc in draw order.
  let hits = st.filterHits
  for f in FilterOrder:
    let on = f in st.settings.map.filters
    let h = if on: hits[f] else: FilterHits()
    let blocked = on and h.state == fsNotChecked
    let why = if blocked: h.note elif on: "" else: st.lacks(f)
    yield (f, h, OptionDoc(id: filterId(f),
      label: filterLabel(f, h), explain: filterTip(f, h, st.amplitudeInEffect.outlierZ),
      value: (if on: "on" else: "off"),
      available: why.len == 0, whyNot: why, change: FilterChange))

func filterDocs*(st: AppState): seq[OptionDoc] =
  ## The map's filter checkboxes, in draw order, with their state now.
  for (_, _, doc) in st.filterRows: result.add doc

func noiseDocs*(noise: NoiseSettings): array[3, OptionDoc] =
  ## The global noise exclusion options and the command that keeps them.
  [OptionDoc(id: "noise.choice", label: "Noise exclusion area",
    value: $noise.choice, available: true, change: NoiseChange,
    explain: "How the noisy-trace test sets the area it leaves out of its judgement."),
    OptionDoc(id: "noise.edge-ms", label: "A fixed time", unit: "ms",
      value: $noise.edgeMs, available: true, change: NoiseChange,
      explain: "With a fixed time, traces whose modelled first break arrives earlier are left out."),
    OptionDoc(id: "noise.radius", label: "A radius", unit: "offsets' length unit",
      value: $noise.radius, available: true, change: NoiseChange,
      explain: "With a radius, traces within this distance of the shot or receiver are left out.")]

func headersDocs*(view: HeadersView): array[7, OptionDoc] =
  ## The Headers window's saved options and the command that keeps them.
  template doc(i, name, what, why: string): OptionDoc =
    OptionDoc(id: "headers." & i, label: name, value: what, available: true,
      change: HeadersChange, explain: why)
  var columns: seq[string]
  for c in view.columns: columns.add $c
  [doc("tab", "Tab", $view.tab, "The tab the Headers window shows."),
    doc("trace-tab", "Trace tab", $view.traceTab,
      "Whether the Trace tab shows the header fields or the samples."),
    doc("follow-pointer", "Follow the pointer", (if view.followPointer: "on" else: "off"),
      "With no trace selected, the Trace tab shows the trace under the pointer."),
    doc("as-displayed", "As displayed", (if view.asDisplayed: "on" else: "off"),
      "The Data tab's samples after the edits, the polarity and the display gain."),
    doc("columns", "Columns of the header tables", columns.join(", "),
      "The columns the header tables show. " & $hcDescription & " is always one."),
    doc("table-fields", "Trace table columns", view.tableFields.join(", "),
      "The header fields the trace table shows as columns."),
    doc("table-scope", "Trace table rows", $view.tableScope,
      "A row per trace of the record shown, or of the whole file.")]

func shotLogDocs*(view: ShotLogView): array[1, OptionDoc] =
  ## The Shot log window's saved option and the command that keeps it.
  [OptionDoc(id: "shot-log.follow-plot", label: "Follow the plot",
    value: (if view.followPlot: "on" else: "off"), available: true, change: ShotLogChange,
    explain: "The grid shows the row of the trace under the pointer, of a selected" &
      " signature, or of the selected file.")]

const ComponentColourNoun* = "colour of that component's traces and its button"
  ## What a component colour row says it sets, without its article or full stop: the row's
  ## explanation and the Seismic window's tip are both built from it.
const ComponentColourExplain* = "The " & ComponentColourNoun & "."
  ## The explanation of a component colour row.

func componentColourDocs*(colours: array[4, Rgba]): array[4, OptionDoc] =
  ## The four component colours, each as `#rrggbb`, and the command that keeps them.
  template doc(i: int; key, name: string): OptionDoc =
    OptionDoc(id: "component-colours." & key, label: name,
      value: colourText(Rgba(r: colours[i].r, g: colours[i].g, b: colours[i].b, a: 255)),
      available: true, change: ComponentColoursChange,
      explain: ComponentColourExplain)
  [doc(0, "hydrophone", "Hydrophone"), doc(1, "vertical", "Vertical"),
    doc(2, "inline", "Inline"), doc(3, "crossline", "Crossline")]

func roleName*(r: PointRole; many: bool): string =
  ## "Sources", "Receiver": a point's role as the map says it.
  case r
  of prSource: (if many: "Sources" else: "Source")
  of prReceiver: (if many: "Receivers" else: "Receiver")

func layerName*(kind: MapLayerKind; role: PointRole; file: string; joined: bool): string =
  ## A layer's name in the Layers list: "Receivers of line3.rps",
  ## "Sources in a.sgy (joined)".
  case kind
  of mlHighlight: "Highlight: the trace under the pointer, the selection"
  of mlShotLog: "Shots of " & file
  of mlSurveyFile, mlTraces:
    roleName(role, true) & (if kind == mlTraces: " in " else: " of ") & file &
      (if joined: " (joined)" else: "")

func layerLabel*(name: string; points: int): string =
  ## A layer's line in the Layers list: its name and its number of points.
  name & (if points > 0: "  (" & $points & ")" else: "")

func layerTip*(kind: MapLayerKind; role: PointRole): string =
  ## A layer's tooltip: what it draws.
  case kind
  of mlSurveyFile:
    "The " & (if role == prSource: "sources" else: "receivers") & " this survey file (SPS or" &
      " SEG P1) planned, as filled discs. Tick to show or hide them"
  of mlTraces:
    "The " & (if role == prSource: "source" else: "receiver") & " positions the open file's" &
      " trace headers give (or a join made), as rings round the survey's discs: where they" &
      " agree each disc sits in its ring. Tick to show or hide them"
  of mlShotLog:
    "The shot table's shots, as diamonds. Tick to show or hide them"
  of mlHighlight:
    "The points of the trace under the pointer in the plot, and of the selection. Tick to" &
      " show or hide them"

func layerDocs*(st: AppState): seq[OptionDoc] =
  ## The map's layers as the Layers list shows them, in the order they are
  ## drawn, the highlight last.
  for kind in [loSurveyFile, loTraces, loShotLog]:
    for r in [prReceiver, prSource]:
      for i in 0 ..< st.survey.layers.len:
        # An alias, not a copy: a layer of a million points is 100 MB.
        template l: untyped = st.survey.layers[i]
        if l.origin == kind and l.points[r].len > 0:
          let key = l.keyOf(r)
          let joined = kind == loTraces and st.joinedOf(l.session) >= 0
          let own = st.map.shown(key)
          result.add OptionDoc(id: "map.layer." & slug($key.kind) & "." & $r & "." &
              slug(l.name) & "." & $int(l.id), label: layerLabel(layerName(key.kind, r, l.name,
                  joined),
              l.points[r].len), explain: layerTip(key.kind, r),
            value: (if not own: "off" elif st.map.drawn(st.settings.map.hiddenGroups, l, r): "on"
            else: "on, hidden with its group") & (if st.map.scaleOf(key) != 1: ", size x" &
              $st.map.scaleOf(key) else: ""),
            available: true, change: LayerChange)
  let on = st.map.shown(HighlightKey)
  result.add OptionDoc(id: "map.layer.highlight",
    label: layerName(mlHighlight, prSource, "", false),
    explain: layerTip(mlHighlight, prSource), value: (if on: "on" else: "off"),
    available: true, change: LayerChange)
