## The tools agent control offers, answered on the UI thread from the
## application state, as the windows read it and with the commands they
## issue (docs/agent-control.md describes them for a user):
##
## - `command`: one `Command` from JSON (`remote/schema`), given to `apply`.
##   A project Open replies after the destination has been checked on a job.
## - `state`: the file list, the open files, the panels (view, display, gain,
##   order, the traces at each position, the edits), the selection, the jobs,
##   the newest messages, the survey, the Headers window (its tab, the traces
##   it is about and what its reader read of them, the file's facts), and a page of
##   the project's stored job counts (`jobCounts`: read by the store thread, pending
##   until it has answered; a call that names no parts gives the summary only;
##   `agenttables`);
## - `headers`: one trace's keys and header fields, read on a job (the
##   file's map may be on a drive that does not answer): `askTraceHeaders`,
##   then `headersAnswer` in later frames (`remote/control` keeps the call);
## - `screenshot`: a PNG of the window or a part of it: the frontend reads
##   the pixels back (`Frontend.shoot`, the only part on the UI thread);
##   `pictureAnswer` scales them down and encodes them on the server thread,
##   with the encoder the frontend gave (`PngEncoder`);
## - `wait`: until no job runs, every panel's picture is complete and the
##   Headers window's reader has answered (`remote/control` keeps it across
##   frames; `busy` says what is left).
##
## Each tool's answer is the JSON text of an MCP tool result. Input comes
## from an agent: every problem with it is a result with `isError`, never an
## exception.

import std/[algorithm, base64, json, math, monotimes, options, os, sets, strutils, tables, times]
import parseSEG
from ../core/analysis import HundredOrigin, hhTyped
from ../core/headercodes import HeaderRules, headerCodeName, rulesOf
from ../core/headers import UnknownStartText
import ../core/[agentask, agentlevel, geometry, join, log, reportdocs, shotlogsps, state,
  tracerules]
from ../core/app/agentoptions import componentColourOptionsOf, headersOptionsOf, noiseOptionsOf
from ../core/app/jobcountcommit import NothingSelected, clearRefusal, jobCountQuestion
from ../core/qclimits import LimitsKeepCounts
from ../core/app/jobcountsstate import readySelection
from ../core/app/pickstate import Replaced, known, mark
from ../core/app/relaunch import startsAgainWords
from ../core/records/jobcountread import MaxCountPage, crAll
import protocol, schema, agenttables, toolargs, stateparts
import ../core/reportrun # registers the folder reports' runs

export ShotTargets, isShotTarget, args, intArg, refused, Shot, PlotAxes, Frontend, agentJson
export StatePart, StatePartList, StateParts, stateReport

const
  ToolNames* = ["command", "state", "headers", "screenshot", "wait"]
  DefaultShotSide* = 1600          ## the longest side of a screenshot, unless asked
  MaxShotSide* = 4096
  MaxShotBytes* = 16 * 1024 * 1024 ## the largest PNG a screenshot returns
  DefaultWaitSeconds* = 30
  PanelKinds = {ckGather, ckView, ckDisplay, ckHeader, ckSort, ckReverseAll, ckBack,
    ckShowFile, ckShowTrace, ckEdit, ckOwnFilter, ckTimeShift, ckUndoEdit, ckRedoEdit,
    ckClearEdits, ckFilter, ckProcessing, ckDisplayPreset, ckPickVerdict}
    ## the kinds of `Command`'s branch with `panel`, a display, a view, a filter
  RunKinds = {ckRunMissing, ckRunQuality, ckRunVibratorQc}
    ## the run commands: answered with the run's job

type
  Picture* = object
    ## A picture to answer with, for the server thread to scale and encode.
    shot*: Shot
    maxSide*: int ## its longest side, at most
    target*: string

  PngEncoder* = proc (pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.}
    ## PNG bytes of `pixels` (`w` by `h`, rows from the top), or "" and why
    ## not; called on the server thread

# ---------------------------------------------------------- the list --

func refusalSentence*(): string =
  ## Describes write-class kinds omitted from the command schema and names
  ## the kinds refused at every level, as classified by `NeedOf`.
  var alwaysRefused: seq[string] = @[]
  var writes: seq[string] = @[]
  for kind in CommandKind:
    if NeedOf[kind] == nNever: alwaysRefused.add $kind
    elif NeedOf[kind] == nWrite: writes.add $kind
  "The " & $classCount(nWrite) & " write-class kinds omitted from this schema (" &
    writes.join(", ") & ") " & WriteApproval & " What the project stores (the survey, the shot-log copy, the references) " &
    "follows the level. The kinds refused at every level are " & alwaysRefused.join(", ") & "."

proc toolList*(): string =
  ## The JSON text `tools/list` answers with.
  var shotEnum = newJArray()
  for t in ShotTargets: shotEnum.add newJString(t)
  var parts = newJArray()
  for p in StateParts: parts.add newJString(p)
  var allFilters = newJArray()
  for f in PickRows:
    allFilters.add newJString(f)
  for f in GeometryRows:
    if f != "all": allFilters.add newJString(f)
  let tools = %*[
    {"name": "command",
     "description": "Do one thing the windows do: open or list files, show a file, a " &
       "record or a trace, change a panel's view, display, gain, clip percentile, density " &
       "colour map, display presets, filters (\"processing\": " &
       "DC removal, low-cut, high-cut, band-pass, notches; raw or processed; Aux filtered " &
        "or not), correlate with the selected reference (\"correlate\": true or false), " &
        "display header, sort or trace filter, kill or reverse traces (kept beside " &
        "the file, which is never " &
       "changed), select traces, load survey files, move the map, show or hide its " &
       "layers, select or hover points on it, show a point's record. The arguments are " &
       "the command: " &
       "its \"kind\" and the fields that kind takes. A panel (1 is the Seismic window) " &
       "keeps what is not given: {\"kind\": \"display\", \"display\": {\"mode\": " &
       "\"density\"}} changes the mode only. \"panel\" defaults to 1; \"edit traces\" " &
       "without \"edited\" edits the selected traces of the panel's file, and \"on\" " &
       "defaults to true; \"map layer\" without \"shown\" shows it. A relative path is " &
       "read against the program's folder (`state`'s program.folder): the program may " &
       "run on another machine than you, with other paths. Trace ids are survey-wide: " &
       "`state` gives each file's firstTrace and each panel's positions (the trace " &
       "index in its file at each position, in the order shown). Use `wait` before reading " &
       "results of background work. An admitted `open project` that switches projects replies after the folder check. " &
       "See the Agent control guide (docs/agent-control.md). " &
       refusalSentence(),
     "inputSchema": commandSchema()},
    {"name": "state",
     "description": "What viewSEG holds now: its own folder and working folder " &
        "(program, with shortcuts when named in `parts`: each gesture's group, keys and what it " &
        "does; else shortcutCount), " &
        "the Seismic controls (seismicOptions, only when named), " &
        "the Map controls (mapOptions, only when named), " &
        "the Spectrum controls (spectrumOptions, only when named), " &
        "the Spectrogram controls (spectrogramOptions, only when named), " &
        "the Envelope controls (envelopeOptions, only when named), " &
        "the Correlation controls (correlationOptions, only when named), " &
        "the F-K controls (fkOptions, only when named), " &
        "the Vibrator analysis controls (vibratorOptions, only when named), " &
        "the Vibrator QC controls (vibratorQcOptions, only when named), " &
        "the Shot log controls (shotLogOptions, only when named), " &
        "the shot-log import's Columns controls (shotColumnsOptions, only when named), " &
        "the Trace quality and Missing traces controls (qualityOptions and missingOptions, " &
        "only when named), " &
        "the Headers controls (headersOptions, only when named), " &
        "the file list (fileList), the Reopen with options controls (reopenOptions, only " &
        "when named in parts), the open files (files), the panels " &
       "(panels: the file, record, layout, view, display and gain, filters, display header, " &
       "order, trace filter, polarity, the traces at each position, the edits, whether " &
       "the picture is complete), the selection, the map (its view, its options: each " &
        "filter and layer explained as its tooltip says, with its value and the command " &
        "that changes it, its layers, each " &
       "in its group, Preplot (the survey files) or Recorded (the seismic files' trace " &
       "header positions), shown or hidden by its own toggle and drawn or not, the groups " &
       "hidden, the template box: the spread planned for the record on show, its X or O " &
       "record and stations, read or generated, the folder's shots: its files read and the " &
       "survey's sources that have one, the filters shown on the record shown with what " &
       "each found, the points selected and hovered), the jobs, " &
       "the newest messages, the survey (with surveyMissingGrids), the project " &
       "(with survey.missingGrids), and the Headers window (headers: the tab shown, " &
       "what it has on screen, the traces its Trace tab is about and what its reader read " &
       "of them, and the facts its Summary gives of the file the plot shows), and what " &
       "is remembered about files (memory: as the File memory window last listed it; the " &
       "command \"list file memory\" reads it again), and the named display presets " &
       "(displayPresets: each one's name and display; each panel's displayPreset names the " &
        "one it shows, \"\" for none). The compare window (compare: slot A, slot B, " &
        "the correlation table, why a difference is not shown, and each pane's Explain text " &
        "while open). Generate's previews " &
        "(generate), and open reference windows (references), give each preview's Explain text " &
        "when it is available, as do the panels, map and Headers graph. " &
        "`picks` and `geometry` are " &
        "tables of numbers for the record a panel shows, a row per trace (columns, then rows; " &
        "`total`, `offset`, `rows` page them; `only` picks the rows): the first-break picks " &
        "with the model's time, the residual and the flags, and the stations, positions and " &
        "offsets with the header position's distance from the survey's; each with a " &
        "`summary`, and a sentence in place of rows when there are none to give. " &
        "`flaggedStations` is a table of the stations the last Import survey report flags, " &
        "paged the same way: each row gives the survey file's imported `path` and the station " &
        "line as `words`, and `files` each file's number of rows. `traceRules` and " &
        "`stationMoves` are tables of the project's trace rules and station moves in effect, " &
        "paged the same way, each with `kept` (\"kept\", \"not kept\" or \"session only\") " &
        "and `notes` saying why. `shotLog` has the shot table under `table`: its `columns` and " &
        "a page of `rows`, each with the `row` number `select shot log rows` and `edit shot " &
        "log cell` take, paged the same way. `missing` and `quality` (with their window's " &
        "options) and `vibratorQc` give the report's latest folder run (`run missing traces`, " &
        "`run trace quality`, `run vibrator qc`): its state, job and folder, and the window's " &
        "table, paged the same way. All parts unless some are named. `picks`, `geometry`, " &
        "`flaggedStations`, `traceRules`, `stationMoves`, `shotLog`, `missing`, `quality` and " &
        "`vibratorQc` give their rows only when named; " &
        "`rows` and `offset` are refused when none of them is named, and a non-zero `offset` " &
        "when more than one is. `agent` is the " &
        "level this run is at (and the saved one when it differs), what each class of " &
         "command may do at it, and `asks` (each a write waiting for an answer: its id, kind, folder and words). " &
         "`jobCounts` is a page of the project's stored job counts (receivers or shots, the " &
        "Missing and Quality figures with their errors). Each row includes `snrSum`, " &
        "`snrCount`, `snrMean`, `errorSnrSum` and `errorSnrCount`. The Database tab " &
        "calculates the mean SNR error as (sum error + |mean| × count error) / count. " &
        "Named in `parts`, the first call says " &
        "`pending` and a later one with the same `jobCounts` gives the page (`columns`, " &
        "`table`, `summary` on the first page, `next`), bound to its `revision`; each later " &
        "call gives the one read last and reads it again, so it is at most one call behind. " &
        "A call that names no parts gives the summary of every receiver row, read the same " &
        "way, and no rows. `empty` before " &
        "any count, `stale` when the counts changed since the `after` page.",
     "inputSchema": {"type": "object", "properties": {
       "parts": {"type": "array", "items": {"type": "string", "enum": parts},
         "description": "the parts to give; all when not given"},
       "messages": {"type": "integer", "minimum": 0, "maximum": MaxMessages,
         "description": "how many of the newest messages (default " & $DefaultMessages & ")"},
       "since": {"type": "integer", "minimum": 0,
         "description": "only the messages from this serial on"},
       "limit": {"type": "integer", "minimum": 1, "maximum": MaxListed,
         "description": "the longest list given: files listed, positions, selected " &
           "traces and points, edits (default " & $DefaultListed & ")"},
       "panel": {"type": "integer", "minimum": 1,
         "description": "for `picks` and `geometry`: the panel whose record they are of " &
           "(default 1)"},
       "offset": {"type": "integer", "minimum": 0,
         "description": "for `picks`, `geometry`, `flaggedStations`, `traceRules`, " &
           "`stationMoves`, `shotLog`, `missing`, `quality` and `vibratorQc`: the first row " &
           "of the page (default 0)"},
       "rows": {"type": "integer", "minimum": 1, "maximum": MaxRows,
         "description": "for `picks`, `geometry`, `flaggedStations`, `traceRules`, " &
           "`stationMoves`, `shotLog`, `missing`, `quality` and `vibratorQc`: the rows in a " &
           "page (default " &
           $DefaultRows & ", at most " & $MaxRows & "); `total` says how many there are"},
       "only": {"type": "string", "enum": allFilters,
         "description": "for `picks`: all, picked, unpicked, offModel, offNeighbours, " &
           "flagged; for `geometry`: all, disagree, noPosition, notJudged (default all)"},
       "jobCounts": {"type": "object", "additionalProperties": false,
         "description": "for `jobCounts`: which page of the stored counts",
         "properties": {
           "side": {"type": "string", "enum": ["receivers", "sources"],
             "description": "receiver stations or shots (default receivers)"},
           "rows": {"type": "string", "enum": ["missing", "all"],
             "description": "a positive missing count only, or every row (default missing)"},
           "sort": {"type": "string", "enum": ["station", "missing", "faults", "unusable"],
             "description": "by station (shots by time), or the most first; ties by row id " &
               "(default station)"},
           "component": {"type": "string", "enum": CountComponents,
             "description": "the quality figures of all traces or of one component group " &
               "(default all)"},
           "limit": {"type": "integer", "minimum": 1, "maximum": MaxCountPage,
             "description": "the rows in a page (default " & $DefaultRows & ")"},
            "after": {"type": "string",
              "description": "the `next` of the page before; it binds that page's side, " &
                "rows, sort, component and revision, and one made under another question " &
                "is refused; leave out for the first page"}}}},
       "additionalProperties": false}},
    {"name": "headers",
     "description": "One trace's keys (geometry, stations, offset, status) and every " &
       "header field of it as the file has it (block, field, value, byte offset). Name " &
       "the trace by its survey-wide id (\"trace\"), by a panel's position " &
       "(\"panel\", \"position\": 0 is the leftmost), or by an open file's id and its " &
       "index in that file (\"file\", \"index\").",
     "inputSchema": {"type": "object", "properties": {
       "trace": {"type": "integer", "minimum": 0},
       "panel": {"type": "integer", "minimum": 1},
       "position": {"type": "integer", "minimum": 0},
       "file": {"type": "integer", "minimum": 1},
       "index": {"type": "integer", "minimum": 0}},
       "additionalProperties": false}},
    {"name": "screenshot",
     "description": "A PNG of what the user sees now: the whole window, the Seismic " &
       "window's picture of the traces alone (\"plot\": its pixels are the data, at " &
       "the panel's view), or one window (\"map\" is the Map window, \"headers\" the " &
       "Headers window). Call `wait` first " &
       "after a command that " &
       "reads data.",
     "inputSchema": {"type": "object", "properties": {
       "window": {"anyOf": [{"type": "string", "enum": shotEnum},
           {"type": "string", "pattern": "^fft [1-9][0-9]{0,3}$"},
           {"type": "string", "pattern": "^new plot [1-9][0-9]{0,3}$"}],
         "description": "what to take (default \"window\"): \"spectrum\" is the live " &
           "spectrum panel, \"fft\" the FFT window opened last, \"fft 2\" FFT window 2, " &
           "\"new plot 3\" analysis window 3 (New plot)"},
       "maxSize": {"type": "integer", "minimum": 64, "maximum": MaxShotSide,
         "description": "the longest side in pixels; larger pictures are scaled down " &
           "(default " & $DefaultShotSide & ", with `strip` 800)"},
       "strip": {"type": "object",
         "description": "instead of a window: the Seismic window's plot cut to the strip " &
           "around the first-break picks (the overlay must be on), marks drawn: the traces " &
           "that have a pick (those within `traces`) and the time from the earliest pick " &
           "less `windowMs` to the latest plus `windowMs`; the part of that the plot shows",
         "properties": {
           "panel": {"type": "integer", "minimum": 1,
             "description": "the panel (default 1, the Seismic window)"},
           "traces": {"type": "array", "items": {"type": "integer", "minimum": 0},
             "minItems": 2, "maxItems": 2,
             "description": "[first, last]: survey-wide trace ids, as `picks` gives them " &
               "(default every trace with a pick)"},
           "windowMs": {"type": "number", "minimum": 0, "maximum": 5000,
             "description": "the time shown either side of the picks (default 100 ms)"}},
         "additionalProperties": false}},
       "additionalProperties": false}},
    {"name": "wait",
      "description": "Waits until no job runs or waits, every panel's picture is " &
        "complete (read, sorted and drawn), the Headers window's reader has read what " &
        "it has on screen, and no write is waiting for an answer (an open ask is named), " &
        "at least one frame after the last command; " &
        "or until the timeout. Says whether it is idle, and what is still going if not.",
     "inputSchema": {"type": "object", "properties": {
       "timeout": {"type": "number", "minimum": 0, "maximum": MaxWaitSeconds,
         "description": "seconds (default " & $DefaultWaitSeconds & ")"}},
       "additionalProperties": false}}]
  $(%*{"tools": tools})

# ------------------------------------------------------------- command --

proc prefill(state: AppState; given: Command; c: var Command) =
  ## What a command of `c`'s kind keeps when not given: its panel's display,
  ## filters, display header, view, trace filter, order and polarity now (`c` is
  ## fresh; `given` is the command as first read, for its panel). An SPS export
  ## starts from the options its window starts with.
  if c.kind in PanelKinds:
    c.panel = if given.panel == NoPanel: MainPanel else: given.panel
    let k = state.findPanel(c.panel)
    if k >= 0:
      template p: untyped = state.panels[k]
      c.view = p.view
      c.header = p.header
      if p.layers.len > 0:
        c.display = p.layers[0].display
        c.filter = p.layers[0].filter
        c.order = p.layers[0].order
        c.reverse = p.layers[0].reversed
        c.processing = p.layers[0].processing
  case c.kind
  of ckEdit, ckOwnFilter, ckTimeShift: c.on = true
  of ckMapView: c.mapView = state.map.view
  of ckMapFilters: c.mapFilters = state.settings.map.filters
  of ckNoiseOptions: c.noiseOptions = state.settings.noise.noiseOptionsOf
  of ckHeadersOptions: c.headersOptions = state.settings.headers.headersOptionsOf
  of ckShotLogOptions: c.shotLogOptions = state.settings.shotLog
  of ckExportShotSps: c.spsOptions = initShotSpsOptions()
  of ckComponentColours:
    c.componentColours = state.settings.componentColours.componentColourOptionsOf
  of ckMapLayer: c.shown = true
  of ckSpectrum:
    c.spectrumOf = if given.spectrumOf == NoPanel: MainPanel else: given.spectrumOf
    c.spectrumShow = state.settings.spectrum.window
  of ckSpectrumDisplay:
    c.spectrum = given.spectrum
    let w = state.findSpectrum(given.spectrum)
    if w >= 0:
      c.spectrumShow = state.spectra[w].display
      c.frozen = state.spectra[w].frozen
  of ckCloseSpectrum, ckSpectrumCursor: c.spectrum = given.spectrum
  of ckStepTrace: (c.spectrumOf, c.stepBy) = (MainPanel, 1)
  of ckOpenPlot: c.plotOf = if given.plotOf == NoPanel: MainPanel else: given.plotOf
  of ckPlotDisplay, ckPlotCursor:
    # what the window has, so that what is not given stays
    c.plot = given.plot
    let w = state.findPlot(given.plot)
    if w >= 0:
      c.plotParams = state.plots[w].params
      c.plotFrozen = state.plots[w].frozen
      c.plotCursor = state.plots[w].cursor
      c.plotCursorOn = state.plots[w].cursorOn
  of ckClosePlot: c.plot = given.plot
  of ckSpectrumPanel: c.onScreen = true
  of ckAuxWindow: c.onScreen = true
  of ckCompareDisplay: c.compareShow = state.compareOptions
  of ckCompareWindow: c.compareOpen = true
  of ckSubfolders: c.subfolders = true
  of ckIdleDraw: c.idleDraw = state.settings.idleDraw
  of ckUiSize: c.uiSize = state.settings.uiSize
  of ckReportOptions:
    c.reportWindow = given.reportWindow
    case c.reportWindow
    of rwQuality:
      let v = state.settings.quality
      c.reportOptions = ReportOptions(folder: v.folder, subfolders: v.subfolders, untold: v.untold)
    of rwMissing:
      let v = state.settings.missing
      c.reportOptions = ReportOptions(folder: v.folder, subfolders: v.subfolders, untold: v.untold)
  of ckWindows:
    # a setting given in part changes only the fields given
    c.window = given.window
    c.windowPatch = state.windows.given(given.window, given.windowPatch)
  of ckCorrelate:
    c.correlate = true
    if given.panel == NoPanel: c.panel = MainPanel
  of ckSetCompare:
    c.compareSlot = if given.compareSlot == cwBoth: cwA else: given.compareSlot
    c.compareTrace = given.compareTrace
  of ckJoin, ckSelectUnmatched:
    # the file the plot shows, and the join window's options
    let i = state.shownFile(state.findPanel(MainPanel))
    let file = if i >= 0: state.sessions[i].id else: NoSession
    if c.kind == ckJoin: (c.joinFile, c.joinOptions) = (file, state.settings.join)
    else: c.unmatchedOf = file
  else: discard

proc fromProgram(path: string): string =
  ## `path` made absolute against the program's folder, when it is relative.
  if path.len == 0 or path.isAbsolute: path
  else: normalizedPath(getAppDir() / path)

proc selectedIn(state: AppState; panel: PanelId): seq[int] =
  ## The selected traces of the file `panel` shows, survey-wide ids, ascending.
  let k = state.findPanel(panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i >= 0:
    for t in state.selection.selected:
      if t in state.sessions[i]: result.add t
  result.sort()

func correlateSentence(state: AppState): string =
  ## What the last correlate command left: the raw record, a job under way, the
  ## correlated record, or why it cannot.
  if not state.correlateOn: return "Showing the raw record."
  if state.correlateNote.len > 0: return state.correlateNote
  if state.correlating: return "Correlating with the selected reference."
  "Showing the correlated record."

type CommandCall* = object
  ## A command reply, possibly waiting for a project folder inspection or an SPS export.
  answer: string
  job*: JobId = NoJob ## the inspection awaiting a reply, if any
  reply: JsonNode
  exporting: bool     ## an `export SPS` started and its reply waits for the job
  exportFrom: int     ## then: the first message that can say how it ended

func replacedJson(r: Replaced): JsonNode =
  ## The mark a verdict replaced; null for none, "unknown" when the marks were not read.
  if not r.known: %"unknown"
  elif r.mark.isNone: newJNull()
  else:
    let m = r.mark.get
    %*{"verdict": $m.verdict, "pickMs": (if m.pickMs.isSome: %m.pickMs.get else: newJNull()),
      "reason": m.reason, "madeAt": m.madeAt}

func restartingAnswer(dir: string): string =
  startsAgainWords(dir) & ": the socket connection ends."

proc applyCommand(state: var AppState; fe: Frontend; arguments: string;
    applied: var bool; call: var CommandCall): string =
  var n: JsonNode
  var why = args(arguments, n)
  if why.len > 0: return refused([why])
  var kind: CommandKind
  why = kindOf(n, kind)
  if why.len > 0: return refused([why])
  if kind == ckCmpGather and not (n.hasKey("cmpInline") and n.hasKey("cmpCrossline")):
    return refused(["cmpInline and cmpCrossline are required for cmp gather"])
  if kind == ckPickVerdict and not n.hasKey("trace"):
    return refused(["trace is required for pick verdict"])
  if kind == ckReportOptions and not n.hasKey("reportWindow"):
    return refused(["reportWindow is required for report options"])
  if kind == ckFollowLatest and not n.hasKey("followLatest"):
    return refused(["followLatest is required for follow latest"])
  var problems: seq[string]
  if kind == ckHover:
    for key in n.keys:
      if not docAllows(key, kind):
        problems.add "\"" & $kind & "\" takes no field " & escapeJson(key.substr(0, 79))
  var first = newCommand(kind)
  if problems.len == 0: decodeFields(n, first, problems)
  if problems.len > 0: return refused(problems)
  var c = newCommand(kind)
  state.prefill(first, c)
  let recordedHow = if kind in {ckOpenPlot, ckPlotDisplay}: c.plotParams.forceHundredHow
    else: hhTyped
  decodeFields(n, c, problems)
  if problems.len > 0: return refused(problems)
  if kind in {ckEdit, ckOwnFilter, ckTimeShift} and not n.hasKey("edited"):
    c.edited = state.selectedIn(c.panel)
  if kind == ckOwnFilter and not n.hasKey("processing"):
    c.processing = Processing()
  case kind
  of ckOpenPlot, ckPlotDisplay:
    let p = n{"plotParams"}
    if p != nil:
      let how = first.plotParams.forceHundredHow
      if p.hasKey("forceHundredWeighted"):
        let madeHow = if p.hasKey("forceHundredWeightedOrigin"):
            first.plotParams.forceHundredWeightedOrigin.how
          else: how
        c.plotParams.forceHundredWeightedOrigin = HundredOrigin(how: madeHow)
      if p.hasKey("forceHundredPct"):
        c.plotParams.forceHundredHow = how
        c.plotParams.forceHundredFile = ""
      else:
        c.plotParams.forceHundredHow = recordedHow
  of ckOpen, ckBrowse, ckLoadSurvey:
    for p in c.paths.mitems: p = fromProgram(p)
  of ckShowFile, ckShowTrace: c.path = fromProgram(c.path)
  of ckTreatAs: c.treatPath = fromProgram(c.treatPath)
  of ckFileAuxMark: c.auxFile = fromProgram(c.auxFile)
  of ckRunVibratorQc: c.vibFolder = fromProgram(c.vibFolder)
  of ckReportOptions:
    if n.hasKey("reportOptions") and n["reportOptions"].hasKey("folder"):
      c.reportOptions.folder = fromProgram(c.reportOptions.folder)
  of ckJoin:
    # The decoded overwrite flag goes to the project import (the window has no overwrite option).
    # Its pre-import description is returned with the command's messages.
    for f in c.joinFiles.mitems: f.path = fromProgram(f.path)
    # Not given: what the headers say, worked out by the import as it reads
    # the files (as the window does for a unit nobody chose).
    if not n.hasKey("joinUnits"):
      c.joinUnits = JoinUnits(surveyFromHeaders: true, fileFromHeaders: true)
  of ckSurveyUnits:
    for f in c.unitsOf.mitems: f.path = fromProgram(f.path)
  of ckChooseUnit:
    for p in c.unitChoice.survey.mitems: p = fromProgram(p)
    if c.unitChoice.file.len > 0: c.unitChoice.file = fromProgram(c.unitChoice.file)
  of ckChooseCrs: c.crsChoice.path = fromProgram(c.crsChoice.path)
  else: discard
  var need = needOf(c)
  # no project: a survey, a shot log or a stored reference is a write
  if not state.inProject and kind in RaisedWithoutProject:
    need = nWrite
  # not in the command's fields: the same reason clear itself would give
  if kind == ckClearSurvey: why = state.clearSurveyRefusal(coAgent)
  else: why = doorWords(kind, state.agentLevel, need)
  if why.len > 0: return refused([why])
  c.origin = coAgent # core applies the command's persistence rules
  var passed = false
  if kind == ckImportDatabase and state.inProject:
    # No project: nothing can be replaced, so core refuses in words and nothing is asked.
    let door = state.considerAsk(c, state.importQuestion())
    case door.door
    of wdRefuse: return refused([door.why])
    of wdAsked:
      return textResult($(%*{"status": "asked", "ask": door.id, "words": door.words}))
    of wdApply:
      inc state.askPass
      passed = true
  elif kind in {ckAddJobCounts, ckClearJobCounts} and state.inProject:
    # an add with no ready preview has nothing to ask about
    if kind == ckAddJobCounts and not state.jobCounts.readySelection(c.jobConsumer).found:
      return refused([NothingSelected])
    var question = jobCountQuestion(false, choice = state.jobCounts.switchChoice)
    if kind == ckClearJobCounts:
      # what the window's button is greyed for is refused before the user is asked
      let why = clearRefusal(state.jobCounts.writing, true, c.jobSetKind,
        c.jobKind)
      if why.len > 0: return refused([why])
      question = jobCountQuestion(true, state.project.doc.name,
        if c.jobSetKind: c.jobKind else: "")
    let door = state.considerAsk(c, question)
    case door.door
    of wdRefuse: return refused([door.why])
    of wdAsked:
      return textResult($(%*{"status": "asked", "ask": door.id, "words": door.words}))
    of wdApply:
      inc state.askPass
      passed = true
  elif need == nWrite:
    # a project change that would stop running work is refused before the user is asked
    let leave = state.leaveRefusal(c)
    if leave.len > 0: return refused([leave])
    let door = state.considerWrite(c)
    case door.door
    of wdRefuse: return refused([door.why])
    of wdAsked:
      return textResult($(%*{"status": "asked", "ask": door.id, "words": door.words}))
    of wdApply:
      inc state.askPass
      passed = true
  let before = state.log.nextSerial
  let replaced = if kind == ckPickVerdict: state.replacedPick(c.panel, c.trace) else: Replaced()
  let restarting = state.relaunchWanted
  let preparing = state.relaunchPreparation
  let limits = state.project.doc.qcLimits
  try:
    if kind == ckView and fe.showView != nil and fe.showView(c.panel, c.view):
      discard # the frontend moves its plot next frame and reports the view (ckView)
    elif kind == ckMapView and fe.showMapView != nil and fe.showMapView(c.mapView):
      discard # likewise the map
    else:
      if kind == ckNewProject: state.takeLiveArrangement(fe.arrangement)
      state.apply c
    applied = true
    if kind == ckOpenProject and state.relaunchPreparation != preparing:
      call.job = state.relaunchPreparation
    var said = newJArray()
    var ignored = false
    for e in state.log.since(before):
      said.add %*{"severity": $e.severity, "source": e.source, "text": e.text}
      if e.source == "commands" and e.severity >= sevWarning: ignored = true
    var done = %*{"command": $kind, "ignored": ignored, "messages": said}
    if kind == ckCorrelate: done["sentence"] = %correlateSentence(state)
    if kind in RunKinds and not ignored:
      let run = state.folderRun(case kind
        of ckRunMissing: frMissing
        of ckRunQuality: frQuality
        else: frVibrator)
      done["job"] = %int(if run.job != NoJob: run.job else: run.listJob)
      done["run"] = %($run.stage)
    # said only when the project's own limits are now others: not for a refusal or a no-op
    if kind == ckQcLimits and state.project.doc.qcLimits != limits:
      done["sentence"] = %LimitsKeepCounts
    if kind == ckMapFilters: done["filters"] = state.mapFilterResults(DefaultListed)
    if kind == ckPickVerdict and not ignored:
      done["handed"] = %true
      done["replaced"] = replacedJson(replaced)
    if state.takeNotKept: done["kept"] = %false
    if state.relaunchWanted and not restarting:
      done["restarting"] = %restartingAnswer(state.relaunchProject)
    if kind == ckExportShotSps and not ignored:
      call.exporting = true
      call.exportFrom = before
    call.reply = done
    result = textResult($done, isError = ignored)
  finally:
    if passed: dec state.askPass

proc startCommand*(state: var AppState; fe: Frontend; arguments: string;
    applied: var bool): CommandCall =
  ## Applies the admitted command. Poll `commandAnswer` after draining the inbox
  ## to get its reply once any Open inspection or SPS export has finished. The caller must
  ## complete a checked Open with `finishOpenReply` after queuing its answer.
  ## Call `cancelOpenCheck` if an Open request expires with an empty command answer.
  result.job = NoJob
  result.answer = state.applyCommand(fe, arguments, applied, result)
  if result.job != NoJob: state.replyBeforeOpen(result.job)

proc exportAnswer(state: AppState; call: CommandCall): string =
  ## The reply of an `export SPS` once its job's message is in, else "". An
  ## export that wrote no file is answered as a refused command.
  for e in state.log.since(call.exportFrom):
    if e.source == "export SPS":
      let failed = e.severity >= sevWarning
      call.reply["ignored"] = %failed
      call.reply["messages"].add %*{"severity": $e.severity, "source": e.source, "text": e.text}
      return textResult($call.reply, isError = failed)

proc commandAnswer*(state: AppState; call: CommandCall): string =
  ## The reply, or "" while a job still checks the folder or writes the SPS file.
  if call.exporting: return state.exportAnswer(call)
  if call.job == NoJob: return call.answer
  if state.relaunchWanted:
    return refused(["The project open was stopped."])
  let dir = state.checkedOpen(call.job)
  if dir.len > 0:
    call.reply["restarting"] = %restartingAnswer(dir)
    return textResult($call.reply)
  if state.relaunchPreparation == call.job: return ""
  if state.openRefusal.len > 0: return refused([state.openRefusal])
  result = refused(["The project open was stopped."])

proc runCommand*(state: var AppState; fe: Frontend; arguments: string;
    applied: var bool): string =
  ## Applies a command as an agent at the live level. Sets `applied` on dispatch
  ## and returns the immediate reply and messages. The socket uses `startCommand`
  ## and `commandAnswer` to wait for an Open inspection or an SPS export before replying.
  var call: CommandCall
  result = state.applyCommand(fe, arguments, applied, call)

# ------------------------------------------------------------- headers --

type
  HeaderCall* = object
    ## A `headers` call (`askTraceHeaders`): answered at once when it is
    ## refused, else once the job that reads the trace has ended
    ## (`headersAnswer`).
    answer*: string ## the tool's answer; "" while the trace is read
    job*: JobId = NoJob ## the job that reads it
    head: JsonNode ## what the answer says besides what the job reads
    rules: HeaderRules
    what: string ## "trace 6 of shot.sgy", for an answer that it could not be read

proc askTraceHeaders*(state: var AppState; arguments: string): HeaderCall =
  ## The `headers` tool: one trace's keys and header fields. The trace's
  ## headers are read from the file's map on a job, never here: a call
  ## that names a trace is answered by `headersAnswer` once the job has read
  ## it; one that does not is refused at once (`answer`).
  result = HeaderCall(job: NoJob)
  var n: JsonNode
  let why = args(arguments, n)
  if why.len > 0:
    result.answer = refused([why])
    return
  var problems: seq[string]
  for key, _ in n.pairs:
    if key notin ["trace", "panel", "position", "file", "index"]:
      problems.add "no argument " & escapeJson(key.substr(0, 79))
  var session = -1
  var index = -1
  if n.hasKey("trace"):
    let id = intArg(n, "trace", -1, 0, int.high, problems)
    session = state.findTrace(id)
    if problems.len == 0 and session < 0: problems.add "no open file holds trace " & $id
    elif session >= 0: index = id - state.sessions[session].base
  elif n.hasKey("position"):
    let panel = PanelId(intArg(n, "panel", 1, 1, int.high, problems))
    let position = intArg(n, "position", -1, 0, int.high, problems)
    let k = state.findPanel(panel)
    if problems.len > 0: discard
    elif k < 0: problems.add $panel & " does not exist"
    elif position >= state.panels[k].shown.len:
      problems.add $panel & " has " & $state.panels[k].shown.len & " positions"
    else:
      session = state.shownFile(k)
      index = state.panels[k].shown[position]
      if session < 0: problems.add $panel & " shows no open file"
  elif n.hasKey("file"):
    let file = SessionId(intArg(n, "file", 0, 1, int.high, problems))
    index = intArg(n, "index", -1, 0, int.high, problems)
    session = state.findSession(file)
    if problems.len == 0 and session < 0: problems.add $file & " is not open"
    elif problems.len == 0 and index >= state.sessions[session].len:
      problems.add $file & " has " & $state.sessions[session].len & " traces"
  else:
    problems.add "name the trace: \"trace\", or \"panel\" and \"position\", or \"file\" " &
      "and \"index\""
  if problems.len > 0 or session < 0 or index < 0:
    result.answer = refused(problems)
    return
  let s = state.sessions[session]
  var r = %*{"trace": s.base + index, "file": int(s.id), "index": index,
    "edits": toJson(state.traceEdits(s.base + index))}
  r.noteSession(s)
  if s.startUnknown(index):
    r["startTime"] = %UnknownStartText
  for g, gather in s.gathers:
    if index in gather.traces: r["gather"] = %g
  result.head = r
  result.what = "trace " & $(index + 1) & " of " & s.name
  result.rules = s.file.rulesOf(index)
  result.job = state.readTraceHeaders(session, index)

proc headersAnswer*(state: var AppState; c: var HeaderCall): bool =
  ## Whether `headers` call `c` is answered now (`c.answer`): its job has
  ## read the trace, or failed, or its drive has not answered for
  ## `StallAfter` (then the job is cancelled: an agent is not kept waiting
  ## on a drive that may never answer). Once a frame, after `drainInbox`.
  if c.answer.len > 0: return true
  var keys: TraceKeys
  var rows: seq[HeaderRow]
  var vendor: VendorShown
  if state.takeTraceRead(c.job, keys, rows, vendor):
    var r = c.head
    r["keys"] = toJson(keys)
    var list = newJArray()
    for h in rows:
      let row = %*{"block": h.blockName, "field": h.field, "value": $h.value,
        "offset": h.offset, "size": h.size}
      if h.value.kind == fvInt:
        let meaning = headerCodeName(h.kind, h.field, h.value.intVal, c.rules)
        if meaning.len > 0:
          row["meaning"] = %meaning
      list.add row
    r["headers"] = list
    r["vendor"] = vendorJson(vendor)
    c.answer = textResult($r)
    return true
  let info = state.jobs.info(c.job)
  # Done, its trace not taken in yet: the job may have ended after this
  # frame's inbox was drained, and what it posted comes with the next.
  let late = info.isSome and info.get.state == jsDone and
    getMonoTime() - info.get.finishedAt < initDuration(seconds = 2)
  if not late and (info.isNone or info.get.state in {jsDone, jsFailed, jsCancelled}):
    let why = if info.isSome and info.get.error.len > 0: info.get.error else: "it was stopped"
    c.answer = textResult("cannot read the headers of " & c.what & ": " & why, isError = true)
    return true
  if late: return false
  let silent = info.get.notAnsweringFor
  if silent > initDuration():
    discard state.jobs.cancel(c.job)
    c.answer = textResult("cannot read the headers of " & c.what & " now: its drive has not " &
      "answered for " & $max(1, silent.inSeconds) & " s", isError = true)
    return true
  false

# ---------------------------------------------------------- screenshot --

proc screenshot*(fe: Frontend; arguments: string; picture: var Picture): string =
  ## The `screenshot` tool, on the UI thread: "" when `picture` holds what
  ## the frontend took, to be answered with `pictureAnswer`; else the answer
  ## (a refusal, or why there is no picture).
  var n: JsonNode
  let why = args(arguments, n)
  if why.len > 0: return refused([why])
  var problems: seq[string]
  var target = "window"
  for key, v in n.pairs:
    if key == "window":
      if v.kind != JString or not v.str.isShotTarget:
        problems.add "window: one of " & ShotTargets.join(", ") & ", \"fft N\" or \"new plot N\""
      else: target = v.str
    elif key != "maxSize":
      problems.add "no argument " & escapeJson(key.substr(0, 79))
  let side = intArg(n, "maxSize", DefaultShotSide, 64, MaxShotSide, problems)
  if problems.len > 0: return refused(problems)
  if fe.shoot == nil:
    return textResult("there is no window to take a picture of", isError = true)
  var shot = fe.shoot(target)
  if shot.error.len > 0:
    return textResult("no picture: " & shot.error, isError = true)
  if shot.width <= 0 or shot.height <= 0 or shot.pixels.len != shot.width * shot.height:
    return textResult("no picture: the frontend gave none", isError = true)
  picture = Picture(shot: move shot, maxSide: side, target: target)
  ""

func scaledDown*(pixels: openArray[Rgba]; w, h, maxSide: int): (seq[Rgba], int, int) =
  ## `pixels` (`w` by `h`) made at most `maxSide` on its longer side, each
  ## pixel the mean of the pixels it covers; a copy when they fit.
  if max(w, h) <= maxSide or w <= 0 or h <= 0:
    return (@pixels, w, h)
  let s = maxSide / max(w, h)
  let (nw, nh) = (max(1, int(float(w) * s)), max(1, int(float(h) * s)))
  var res = newSeq[Rgba](nw * nh)
  for j in 0 ..< nh:
    let (y0, y1) = (j * h div nh, max(j * h div nh + 1, (j + 1) * h div nh))
    for i in 0 ..< nw:
      let (x0, x1) = (i * w div nw, max(i * w div nw + 1, (i + 1) * w div nw))
      var r, g, b, n = 0
      for y in y0 ..< y1:
        for x in x0 ..< x1:
          let p = pixels[y * w + x]
          r += p.r.int
          g += p.g.int
          b += p.b.int
          inc n
      res[j * nw + i] = Rgba(r: uint8(r div n), g: uint8(g div n), b: uint8(b div n), a: 255)
  (res, nw, nh)

proc pictureAnswer*(p: Picture; encode: PngEncoder): string =
  ## The answer to a `screenshot` call: `p` scaled down, encoded as PNG and
  ## wrapped as an image result. Pure work on plain data, for the server
  ## thread: the UI thread only read the pixels back.
  if encode == nil:
    return textResult("no picture: this viewSEG has no PNG encoder", isError = true)
  let (small, w, h) = scaledDown(p.shot.pixels, p.shot.width, p.shot.height, p.maxSide)
  let (png, why) = encode(small, w, h)
  if why.len > 0:
    textResult("no picture: " & why, isError = true)
  elif png.len > MaxShotBytes:
    textResult("the picture is larger than " & $(MaxShotBytes div (1024 * 1024)) &
      " MiB; ask for a smaller maxSize", isError = true)
  else:
    $(%*{"content": [
      {"type": "image", "data": base64.encode(png), "mimeType": "image/png"},
      {"type": "text", "text": p.target & ": " & $w & " x " & $h & " pixels"}],
      "isError": false})

# ---------------------------------------------------------------- wait --

proc busy*(state: AppState; fe: Frontend): seq[string] =
  ## What `wait` still waits for: the jobs running or waiting, a job's end not
  ## yet taken in, the listing, the Headers window's reader, each panel whose picture is not complete,
  ## and each write waiting for an answer; none when everything is done.
  for a in state.openAsks:
    result.add "ask " & a.id & ": " & a.words
  for j in state.jobs.active:
    result.add "job \"" & j.spec.title & "\" (" & $j.state & ")"
  # An ended job is no longer active, and what it made shows only once its end is taken.
  if state.jobs.finishPending: result.add "a job's end, to be taken in"
  if state.fileList.scanning: result.add "the folder's listing"
  if state.inspection.waiting:
    let w = state.headersWait
    result.add "the Headers window's reader" & (if w.kind == wkNone: "" else: ": " & w.words)
  for w in state.spectra:
    if w.waiting: result.add w.title & ": its spectrum"
  if state.compareWaiting: result.add "a compare slot: its copy"
  for w in state.pickWritesOut: result.add w
  for title in state.plotsWaiting: result.add title & ": its numbers"
  for k in 0 ..< state.panels.len:
    if state.panels[k].role == prAux and not state.auxOpen: continue
    let picture = state.pictureOf(k, fe)
    if picture notin ["complete", "nothing shown", "nothing to draw", "no room to draw"]:
      result.add state.windowTitle(state.panels[k].id) & " (" & $state.panels[k].id &
        "): " & picture

proc waitArgs*(arguments: string; seconds: var float): string =
  ## The `wait` tool's timeout in seconds, from its arguments (JSON text):
  ## "" when they are right, else the answer that refuses them.
  seconds = DefaultWaitSeconds
  var n: JsonNode
  let why = args(arguments, n)
  if why.len > 0: return refused([why])
  var problems: seq[string]
  for key, v in n.pairs:
    if key != "timeout":
      problems.add "no argument " & escapeJson(key.substr(0, 79))
    elif v.kind notin {JInt, JFloat} or v.getFloat.isNaN or v.getFloat < 0 or
        v.getFloat > float(MaxWaitSeconds):
      problems.add "timeout: seconds, from 0 to " & $MaxWaitSeconds
    else:
      seconds = v.getFloat
  if problems.len > 0: refused(problems) else: ""

proc waited*(idle: bool; since, now: MonoTime; reasons: openArray[string]): string =
  ## The `wait` tool's answer.
  var r = %*{"idle": idle, "waitedMs": (now - since).inMilliseconds}
  if not idle:
    var b = newJArray()
    for x in reasons: b.add newJString(x)
    r["busy"] = b
  textResult($r)
