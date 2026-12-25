## What each option of the map window says about itself: one table for the
## filters and the layers that both the window's tooltips and the agent's
## `state` read, so the two cannot differ. An `OptionDoc` is one option: its
## label as the window shows it, what it does, its value now, whether it can be
## used now, and how an agent changes it (or why it cannot).
##
## The window draws a tooltip from `filterTip` and `layerTip`; `filterDocs`
## and `layerDocs` give the same sentences, with the state, to the agent.
## `noiseDocs` serves the Map state and the Settings window, and
## `shotLogDocs` the Shot log window's controls, and
## `shotColumnsDocs` the Columns window of a shot-log import, and
## `componentColourDocs` the component colours in their state part.

import std/[math, options, strutils]
import firstbreaks, geometry, mapkinds, mapstate, noisearea, shotlog, state, survey
from settingsnif import colourText
from app/shotimport import MapOffer
from qclimits import SnrLimitNeeded, snrLimitOf
from shotlayout import sortColumns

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
    " model\". " & ClearCase,
  "Traces whose measured signal-to-noise ratio is below the project's Minimum SNR (dB)"]

const FilterOrder* = [mfDead, mfUndecodable, mfKilled, mfNoisy, mfLouder, mfWeak, mfNotJudged,
  mfLowSnr, mfClipped, mfSpiky, mfConstant, mfDcOffset, mfAllZero, mfNotANumber, mfMissing,
  mfUnlisted, mfDuplicate, mfAuxiliary, mfNoPosition, mfReversed, mfSpreadDiffers, mfPositionOff,
  mfBreakOffModel, mfBreakOffNeighbours]
  ## the order the filters are listed in: the noisy-trace test's findings together
static: doAssert FilterOrder.len == ord(high(MapFilter)) + 1, "a filter is not listed"

const
  FilterChange = "command \"" & $ckMapFilters & "\": mapFilters (the whole enabled list, by" &
    " filter name, or [] to clear it). Requires keep."
  NoiseChange = "command \"" & $ckNoiseOptions & "\": noiseOptions (choice, edgeMs, radius)" &
    " sets the global values from Project > Program settings. Project overrides take precedence." &
    " Requires keep."
  ShotLogChange = "command \"" & $ckShotLogOptions & "\": shotLogOptions (followPlot)." &
    " Requires keep."
  ComponentColoursChange = "command \"" & $ckComponentColours & "\": componentColours" &
    " (hydrophone, vertical, inline, crossline; omitted fields stay). Requires keep."
  LayerChange = "command \"" & $ckMapLayer & "\": mapLayer (the layer's \"mapLayer\" in" &
    " state's map layers; the highlight's is {\"kind\": \"highlight\"}; {\"kind\": \"marks\"}" &
    " is the size of all the filters' marks, with mapScale alone), shown (true or false," &
    " true when left out), mapScale (the size of the layer's items" &
    " from " & $MinLayerScale & " to " & $MaxLayerScale & ", the marks' to " & $MaxMarksScale &
    ", 1 the automatic size; left out, the size stays)"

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
  if f == mfLowSnr and snrLimitOf(st.inProject, st.project.doc.qcLimits).isNone:
    result = SnrLimitNeeded
  elif f in BreakFilters:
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

type
  NoiseDocView* = enum ## Where the program's noise options are presented.
    ndMap              ## The Map state part's summary of the options.
    ndSettings         ## The Settings window's labels and tooltips.

const
  NoiseChoiceLabels: array[NoiseDocView, string] = ["Noise exclusion area", $ncAuto]
  NoiseTimeLabels: array[NoiseDocView, string] = [$ncTime, "ms, on the first-break model"]
  NoiseRadiusLabels: array[NoiseDocView, string] =
    [$ncRadius, "from the source, in the offsets' unit"]
  NoiseChoiceTips: array[NoiseDocView, string] = [
    "How the noisy-trace test sets the area it leaves out of its judgement.",
    "The area is found from the record: the first-break model's arrival when there is one, " &
      "else a radius from the offsets or from the header coordinates, else a number of " &
      "stations either side of the source; with none of these every trace is judged. " &
      "The result says which one it used."]
  NoiseTimeTips: array[NoiseDocView, string] = [
    "With a fixed time, traces whose modelled first break arrives earlier are left out.",
    "The traces whose first break the model puts earlier than this time are left out of the " &
      "judgement. It needs the first-break model: a record without one has every trace judged."]
  NoiseRadiusTips: array[NoiseDocView, string] = [
    "With a radius, traces within this distance of the shot or receiver are left out.",
    "The traces nearer the source than this distance are left out of the judgement, in the " &
      "length unit of the offsets (metres or feet). It needs offsets or coordinates."]

func noiseDocs*(noise: NoiseSettings; view: NoiseDocView): array[3, OptionDoc] =
  ## The shared program noise options with the labels and explanations for `view`.
  [OptionDoc(id: "noise.choice", label: NoiseChoiceLabels[view],
    value: $noise.choice, available: true, change: NoiseChange, explain: NoiseChoiceTips[view]),
    OptionDoc(id: "noise.edge-ms", label: NoiseTimeLabels[view], unit: "ms",
      value: $noise.edgeMs, available: true, change: NoiseChange, explain: NoiseTimeTips[view]),
    OptionDoc(id: "noise.radius", label: NoiseRadiusLabels[view], unit: "offsets' length unit",
      value: $noise.radius, available: true, change: NoiseChange, explain: NoiseRadiusTips[view])]

func noiseDocs*(noise: NoiseSettings): array[3, OptionDoc] {.inline.} =
  ## The global noise exclusion options as summarized in the Map state part.
  noise.noiseDocs(ndMap)

type
  ShotLogOption* = enum ## Controls of the Shot log window in draw order.
    slUndo = "undo"
    slRedo = "redo"
    slFilter = "filter"
    slProblemsOnly = "problems-only"
    slOnlySelected = "only-selected"
    slAllowEditing = "allow-editing"
    slFollowPlot = "follow-plot"
    slFollowPointer = "follow-pointer"
    slExportSps = "export-sps"
    slSpsRevision = "sps.revision"
    slSpsLine = "sps.line"
    slSpsIndex = "sps.index"
    slSpsCode = "sps.code"
    slSpsTime = "sps.time"
    slSpsChoose = "sps.choose"
    slSpsRun = "sps.run"
    slSpsClose = "sps.close"
    slGrid = "grid"
    slSort = "sort"
    slHideColumn = "hide-column"
    slClearSort = "clear-sort"
    slResetColumns = "reset-columns"
    slShowColumns = "show-columns"
    slSelectRow = "select-row"
    slEditCell = "edit-cell"
    slProblems = "problems"
    slProblemRow = "problem-row"
    slLeftOut = "left-out"

func shotLogWord(option: ShotLogOption; label, explain: string): OptionDoc =
  OptionDoc(id: "shot-log." & $option, label: label, explain: explain)

const
  ShotLogTable = [
    slUndo: shotLogWord(slUndo, "Undo",
      "Undo the last cell edit"),
    slRedo: shotLogWord(slRedo, "Redo",
      "Redo the cell edit undone last"),
    slFilter: shotLogWord(slFilter, "Filter",
      "Show rows whose time or cells hold this text"),
    slProblemsOnly: shotLogWord(slProblemsOnly, "Problems only",
      "Show only the rows with problems."),
    slOnlySelected: shotLogWord(slOnlySelected, "Only selected",
      "Show only the selected rows."),
    slAllowEditing: shotLogWord(slAllowEditing, "Allow editing",
      "Change cells here. A log corrected outside the program is better " &
        "imported again."),
    slFollowPlot: shotLogWord(slFollowPlot, "Follow the plot",
      "Show the row of the trace under the pointer, of a selected vibrator " &
        "signature, or of the selected file, matched by time."),
    slFollowPointer: shotLogWord(slFollowPointer, "Follow the pointer",
      "Scroll the grid to the selected rows when the selection changes, and, " &
        "with no row selected, to the rows of the shot under the pointer on the map (the trace " &
        "under the pointer in the plot is Follow the plot's). Off: the grid never " &
        "scrolls by itself."),
    slExportSps: shotLogWord(slExportSps, "Export SPS...",
      "Write the shots of the project's shot table, with the edits made here, as " &
        "an SPS file of source points."),
    slSpsRevision: shotLogWord(slSpsRevision, "Revision",
      "SPS revision used to write the source records."),
    slSpsLine: shotLogWord(slSpsLine, "Line where a row has none",
      "Source line used for rows with no line. Leave empty for none: such " &
        "rows are left out and listed."),
    slSpsIndex: shotLogWord(slSpsIndex, "Point index where a row has none",
      "Point index used for rows with no index, from 0 to 9."),
    slSpsCode: shotLogWord(slSpsCode, "Point code",
      "At most two printable ASCII characters. Empty writes none."),
    slSpsTime: shotLogWord(slSpsTime, "Write the time",
      "Day of year and time of day in UTC, from each row's time. SPS has no " &
        "year, and the fraction of a second is dropped."),
    slSpsChoose: shotLogWord(slSpsChoose, "Choose file...",
      "Choose the destination file for the SPS export."),
    slSpsRun: shotLogWord(slSpsRun, "Export",
      "Write the file; the Jobs window shows the job and Messages the result."),
    slSpsClose: shotLogWord(slSpsClose, "Close",
      "Close the SPS export options."),
    slGrid: shotLogWord(slGrid, "Grid",
      "Show the shot table."),
    slSort: shotLogWord(slSort, "Column header",
      "Click a header to sort by it, again to reverse; Shift-click adds a further " &
        "key. Drag a header to move the column; right-click for more."),
    slHideColumn: shotLogWord(slHideColumn, "Hide this column",
      "Hide the column under this menu."),
    slClearSort: shotLogWord(slClearSort, "Clear sort",
      "Show the rows in the file's order again."),
    slResetColumns: shotLogWord(slResetColumns, "Reset columns",
      "Show every column, in the file's order, at its first width."),
    slShowColumns: shotLogWord(slShowColumns, "Columns",
      "Choose the columns shown in the grid."),
    slSelectRow: shotLogWord(slSelectRow, "Row",
      "Select a row and show its shot on the map."),
    slEditCell: shotLogWord(slEditCell, "Cell",
      "Double-click a cell to edit it when Allow editing is ticked. " &
      "Right-click to copy the cell, or use Ctrl+C to copy the row."),
    slProblems: shotLogWord(slProblems, "Problems",
      "Show the problems from the last import."),
    slProblemRow: shotLogWord(slProblemRow, "row",
      "Show this row in the grid"),
    slLeftOut: shotLogWord(slLeftOut, "file row",
      "This row of the file is not in the shot table")]
  ShotLogUserChoice = "The user's choice in the Shot log window."
  NoUndoShot = "No cell edit to undo."
  NoRedoShot = "No cell edit to redo."
  NoShotSort = "No column sort is set."
  SpsReading = "The log is still being read."
  ShotLayoutChange = "command \"" & $ckShotLayout & "\": slogLayout (columns, sort)."

func shotLogWords*(option: ShotLogOption): OptionDoc {.inline.} =
  ## The label and explanation the window uses for this control.
  ShotLogTable[option]

func shotLogDocs*(view: ShotLogView): array[1, OptionDoc] =
  ## The saved Follow the plot row also returned by the shot table read.
  var follow = shotLogWords(slFollowPlot)
  follow.value = if view.followPlot: "on" else: "off"
  follow.available = true
  follow.change = ShotLogChange
  [follow]

func clearShotSortWhy*(sortCount: int): string =
  ## Why Clear sort is disabled for this number of sort keys.
  if sortCount == 0: NoShotSort else: ""

func shotLogWhy*(st: AppState; option: ShotLogOption): string =
  ## The reason shown for an unavailable Shot log control.
  let history = st.shotTableState
  case option
  of slUndo: (if history.undoCount == 0: NoUndoShot else: "")
  of slRedo: (if history.redoCount == 0: NoRedoShot else: "")
  of slExportSps, slSpsRun:
    let table = st.shotTableView
    if option == slSpsRun and st.spsRunning: SpsRunning
    elif option == slExportSps and st.shotLogReading: SpsReading
    elif table == nil or table.view.rows.len == 0: EmptyShotTable
    elif not table[].hasShotPoint: NoSpsRows
    else: ""
  of slLeftOut: shotLogWords(slLeftOut).explain
  else: ""

func shotLogDocs*(st: AppState): seq[OptionDoc] =
  ## Describes saved options, edit history and layout independently of the frontend.
  ## Unsubmitted SPS options and the other window choices belong to the user.
  let history = st.shotTableState
  let layout = st.shotLayout
  var sort, columns: seq[string]
  let keys = st.shotGridKeys
  for key in layout.sortColumns(keys):
    sort.add keys[key.col] & (if key.descending: " descending" else: " ascending")
  for col in layout.columns:
    columns.add col.name & (if col.hidden: " hidden" else: " shown") &
      (if col.width > 0: " (" & $col.width & " em)" else: "")
  for option in ShotLogOption:
    var row = shotLogWords(option)
    row.whyNot = case option
      of slSpsRun: st.shotSpsWhy(hasDestination = true)
      of slClearSort: clearShotSortWhy(sort.len)
      else: st.shotLogWhy(option)
    case option
    of slFollowPlot:
      row = st.settings.shotLog.shotLogDocs[0]
    of slFollowPointer:
      row.value = if st.settings.headers.followPointer: "on" else: "off"
      row.change = "command \"" & $ckHeadersOptions & "\": headersOptions (followPointer)." &
        " Requires keep."
    of slUndo, slRedo:
      let kind = if option == slUndo: ckUndoShotEdit else: ckRedoShotEdit
      row.value = $(if option == slUndo: history.undoCount else: history.redoCount)
      row.change = "command \"" & $kind & "\". Requires keep."
    of slSort, slClearSort, slHideColumn, slResetColumns, slShowColumns:
      row.value = if option in {slSort, slClearSort}: sort.join(", ") else: columns.join(", ")
      row.change = ShotLayoutChange
      if not st.inProject and st.shotTableView == nil: row.whyNot = NoShotTable
    of slSelectRow:
      row.change = "command \"" & $ckSelectShotRows & "\": shotRows, shotTraces."
    of slEditCell:
      row.change = "command \"" & $ckEditShotCell & "\": logTime or logRow, logCol, logCell." &
        " Requires keep."
      if not st.shotTableListed: row.whyNot = ShotEditNeedsTable
      elif history.session: row.whyNot = SessionNotEdited
    of slSpsRun:
      row.change = "command \"" & $ckExportShotSps & "\": spsOptions, spsDest." &
        " Requires a file name."
    of slLeftOut:
      row.refused = row.whyNot
    else:
      row.refused = ShotLogUserChoice
      if row.whyNot.len == 0: row.whyNot = row.refused
    row.available = row.whyNot.len == 0
    result.add row

type
  ColumnsOption* = enum ## Controls of the shot-log import's Columns window in draw order.
    coDelimiter = "delimiter"
    coSkip = "skip-lines"
    coHeader = "header-row"
    coClock = "clock"
    coPattern = "time-pattern"
    coPresets = "time-presets"
    coSentinels = "missing-values"
    coRole = "column-role"
    coName = "column-name"
    coApply = "apply"
    coCancel = "cancel"
    coGuess = "guess"

func columnsWord(option: ColumnsOption; label, explain: string): OptionDoc =
  OptionDoc(id: "shot-columns." & $option, label: label, explain: explain)

const
  TimeSourceText* = "Slicing and matching use GPSTB when that column is chosen: a row " &
    "whose GPSTB is empty or does not read has no time (Problems says GPSTB missing), " &
    "and Time (UTC) is not used instead. Without GPSTB they use Time (UTC)."
    ## what the Columns window says of the time a row has
  ColumnsTable = [
    coDelimiter: columnsWord(coDelimiter, "Delimiter",
      "What separates the fields of a row: comma, tab, semicolon or spaces."),
    coSkip: columnsWord(coSkip, "lines to skip",
      "Lines at the top of the file left out before the header row, or before the first " &
        "row when there is no header."),
    coHeader: columnsWord(coHeader, "header row",
      "The first line after the skipped ones holds the column names, not a shot."),
    coClock: columnsWord(coClock, "Clock",
      "The clock of a time written as a calendar date; seconds or microseconds since " &
        "1970 are always UTC"),
    coPattern: columnsWord(coPattern, "Time pattern",
      "How the cell of the Time (UTC) column reads as a time.\n" &
        "yyyy: year, four digits      yy: two digits (50 to 99 is 19xx, 0 to 49 is 20xx)\n" &
        "ddd: day of year      mo: month      dd: day of month\n" &
        "hh: hour      mi: minute      ss: second\n" &
        "f: the digits of the fraction of a second, after a dot or a comma\n" &
        "u: whole microseconds      any other character must be there as written\n" &
        "mm is not a field: write mo for the month and mi for the minute.\n" &
        "Example: yyyy-mo-dd hh:mi:ss.ffffff      a trailing Z is accepted.\n" &
        "Seconds or microseconds since 1970: epoch seconds, epoch microseconds.\n" &
        "Empty: the form the first rows decide is used; when they decide none, type it.\n" &
        TimeSourceText),
    coPresets: columnsWord(coPresets, "Presets",
      "Fill the pattern box with a form that is often needed. The box stays free text."),
    coSentinels: columnsWord(coSentinels, "Missing values, one per line",
      "Cell text that means missing, besides a blank cell. One text per line."),
    coRole: columnsWord(coRole, "Meaning",
      "What the column means. Each system column, Time (UTC) too, can be chosen for one " &
        "column only. Ignore leaves the column out. User defined keeps it under a name."),
    coName: columnsWord(coName, "Name",
      "The name of a user defined column. It cannot be one of the system's names " &
        "(whatever the capitals, spaces or punctuation), Ignore, or another column's name. " &
        "Empty: the header's name."),
    coApply: columnsWord(coApply, "Apply",
      "Import with this map"),
    coCancel: columnsWord(coCancel, "Cancel",
      "Discard this file; the shot table is not changed"),
    coGuess: columnsWord(coGuess, "Guess again",
      "Fill the map from the header names and the first rows")]
  NoColumnsImport = "No shot log is being imported."
  ColumnsCommand = "command \"" & $ckImportShotLog & "\": "
  ColumnsDraft = " Unapplied edits are the user's in the Columns window."
  ColumnsPresetsRefused = "Presets fills the user's Time pattern in the window. Set " &
    "dateTimePattern to supply a pattern with the command."
  ColumnsGuessRefused = "Guess again fills the user's unapplied map in the Columns window."

func applyChange(review: string; edit = ""): string =
  # Apply takes the whole object returned beside the rows.
  ColumnsCommand & "logAcceptMap (true), " & review & " and logMap (shotColumnsOptions.map" &
    edit & "). Requires keep."

func valueChange(review, field: string): string =
  # The displayed value describes the staged map, even while the user edits the draft.
  applyChange(review, ", with its " & field & " changed") &
    " Apply sends the whole map. The value shown is from the staged map." & ColumnsDraft

func columnsWords*(option: ColumnsOption): OptionDoc {.inline.} =
  ## The label and explanation the Columns window uses for this control.
  ColumnsTable[option]

func columnsDocs*(offer: MapOffer; writingJobCounts = false): seq[OptionDoc] =
  ## Describes the staged map and its Apply validation. A value row's change is Apply's
  ## command with the corresponding field changed in `shotColumnsOptions.map`. A job-count
  ## write blocks both Apply and Cancel. Unapplied edits belong to the user in the window.
  ## A missing offer leaves the controls without values.
  let map = offer.map
  var roles, names: seq[string]
  var review = "logReview (matching the staged import)"
  if offer.open:
    review = "logReview (" & $offer.review & ")"
    for c in 0 ..< offer.log.width:
      let role = if c < map.roles.len: map.roles[c] else: crText
      roles.add "Column " & $(c + 1) & ": " & label(role)
      if role == crText and c < map.names.len and map.names[c].len > 0:
        names.add "Column " & $(c + 1) & ": " & map.names[c]
  for option in ColumnsOption:
    var row = columnsWords(option)
    row.whyNot = if not offer.open: NoColumnsImport
                 elif writingJobCounts and option notin {coPresets, coGuess}:
                   "job counts are being committed"
                 elif option == coApply: mapFault(map)
                 else: ""
    case option
    of coDelimiter:
      if offer.open: row.value = $map.delimiter
      row.change = valueChange(review, "delimiter")
    of coSkip:
      if offer.open: row.value = $map.skipLines
      row.change = valueChange(review, "skipLines")
    of coHeader:
      if offer.open: row.value = if map.hasHeader: "on" else: "off"
      row.change = valueChange(review, "hasHeader")
    of coClock:
      if offer.open: row.value = $map.clock
      row.change = valueChange(review, "clock")
    of coPattern:
      if offer.open: row.value = map.dateTimePattern
      row.change = valueChange(review, "dateTimePattern")
    of coSentinels:
      if offer.open: row.value = map.sentinels.join(", ")
      row.change = valueChange(review, "sentinels")
    of coRole:
      row.value = roles.join("; ")
      row.change = valueChange(review, "roles")
    of coName:
      row.value = names.join("; ")
      row.change = valueChange(review, "names")
    of coPresets: row.refused = ColumnsPresetsRefused
    of coApply:
      row.change = applyChange(review) &
        " Availability is for the staged map." & ColumnsDraft
    of coCancel:
      row.change = ColumnsCommand & "logDropMap (true) and " & review & ". Requires keep."
    of coGuess: row.refused = ColumnsGuessRefused
    row.available = row.whyNot.len == 0
    result.add row

func shotColumnsDocs*(st: AppState): seq[OptionDoc] {.inline.} =
  ## The staged import's controls with the current availability of Apply and Cancel.
  columnsDocs(st.shotImportMapping, st.jobCounts.writing)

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
  of mlMarks: "Mark size"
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
  of mlMarks:
    "The size of the marks of everything the filters find, all kinds together"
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
  result.add OptionDoc(id: "map.layer.marks", label: layerName(mlMarks, prSource, "", false),
    explain: layerTip(mlMarks, prSource), value: "size x" & $st.map.scaleOf(MarksKey),
    available: true, change: LayerChange)
