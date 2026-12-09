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

import std/[algorithm, base64, json, math, monotimes, os, sequtils, sets, strutils, tables,
  times]
import parseSEG
import ../core/[agentask, agentlevel, explain, firstbreaks, gainlabel, geometry, join, log,
  mapunits, optiondocs,
  pickstrip, properties, reportdocs, shortcuts, shotlogsps, state, traceorder,
  tracerules, treatas, units, versions]
from ../core/app/agentoptions import componentColourOptionsOf, headersOptionsOf, noiseOptionsOf
from ../core/app/jobcountcommit import NothingSelected, clearRefusal, jobCountQuestion
from ../core/qclimits import LimitsKeepCounts
from ../core/app/jobcountsstate import readySelection
from ../core/app/relaunch import startsAgainWords
from ../core/records/jobcountread import MaxCountPage, crAll
from ../core/records/queries import keepsSomething
import protocol, schema, agenttables, reportparts
import ../core/reportrun # registers the folder reports' runs

type
  StatePart* = object  ## One part of the `state` tool, as docs/agent-control.md lists it.
    name*: string      ## what `parts` calls it
    about*: string     ## one sentence: what it gives
    args*: seq[string] ## the arguments it reads, besides `rows` and `offset` of a table part
    table*: bool       ## a row per survey item: rows only when named, paged by `rows` and `offset`

const
  StatePartList* = [
    StatePart(name: "program",
      about: "The program's folders, theme, versions and author, and the shortcuts when named."),
    StatePart(name: "fileList",
      about: "The file list.", args: @["limit"]),
    StatePart(name: "files",
      about: "The open files, each with the survey-wide id of its first trace."),
    StatePart(name: "panels",
      about: "The Seismic and Aux panels: the file and record shown, view, display, filters, " &
        "edits and first breaks.", args: @["limit"]),
    StatePart(name: "selection",
      about: "The selected and hovered traces.", args: @["limit"]),
    StatePart(name: "map",
      about: "The map's view, layers, options, filters and selected points.", args: @["limit"]),
    StatePart(name: "jobs",
      about: "The jobs, with their state, progress and error."),
    StatePart(name: "messages",
      about: "The newest messages.", args: @["messages", "since"]),
    StatePart(name: "survey",
      about: "The survey's layers and missing datum grids."),
    StatePart(name: "headers",
      about: "The Headers window: its tab, options and what it has on screen.", args: @["limit"]),
    StatePart(name: "memory",
      about: "What is remembered about files, as File memory listed it last, and what " &
        "the records database holds.", args: @["limit"]),
    StatePart(name: "spectra",
      about: "The live Spectrum panel and the FFT windows, with their curves.", args: @["limit"]),
    StatePart(name: "displayPresets",
      about: "The named display presets."),
    StatePart(name: "plots",
      about: "The analysis windows (New plot), with their settings and numbers.", args: @["limit"]),
    StatePart(name: "project",
      about: "The open project, its data folders and survey, and the grid folders."),
    StatePart(name: "properties",
      about: "The properties of the file the Seismic window shows."),
    StatePart(name: "compare",
      about: "The compare window: slots A and B, the correlation table and the Explain texts."),
    StatePart(name: "vendorMaps",
      about: "The vendor header maps, their folders and problems."),
    StatePart(name: "quality",
      about: "The Trace quality window's controls and its folder run: running, done, " &
        "cancelled or failed, and its table of stations, paged.", table: true),
    StatePart(name: "missing",
      about: "The Missing traces window's controls and its folder run: running, done, " &
        "cancelled or failed, and its table of stations, paged.", table: true),
    StatePart(name: "vibratorQc",
      about: "The Vibrator QC window's run: listing, running, done, cancelled or failed, " &
        "and its table of files, paged.", table: true),
    StatePart(name: "picks",
      about: "The first-break picks of a panel's record, a row per trace.",
      args: @["panel", "only"], table: true),
    StatePart(name: "geometry",
      about: "The stations, positions and offsets of a panel's record, a row per trace.",
      args: @["panel", "only"], table: true),
    StatePart(name: "flaggedStations",
      about: "The stations the last Import survey report flags, a row per station line.",
      table: true),
    StatePart(name: "traceRules",
      about: "The project's trace rules, a row per rule, and whether the list is kept.",
      table: true),
    StatePart(name: "stationMoves",
      about: "The project's station moves, a row per move, and whether the list is kept.",
      table: true),
    StatePart(name: "agent",
      about: "The agent level, what each class of command may do and the writes waiting for an " &
        "answer."),
    StatePart(name: "generate",
      about: "The Explain texts of Generate's previews."),
    StatePart(name: "references",
      about: "The open reference windows and the Explain texts of their plots."),
    StatePart(name: "shotLog",
      about: "The Shot log window's saved option, and its shot table: the columns and a " &
        "page of rows, each with the row number `select shot log rows` takes and the " &
        "problems the window flags.",
      table: true),
    StatePart(name: "componentColours",
      about: "The component colours."),
    StatePart(name: "jobCounts",
      about: "A page of the project's stored job counts, read from the database when named.")]
    ## Every part of `state`, in the order the tool names them.
  StateParts* = StatePartList.mapIt(it.name)
    ## The parts readers can request from `state`.
  TableParts = StatePartList.filterIt(it.table).mapIt(it.name)
  ToolNames* = ["command", "state", "headers", "screenshot", "wait"]
  ShotTargets* = ["window", "plot", "seismic", "aux", "aux plot", "map", "files", "records",
    "headers", "messages",
    "jobs", "toolbar", "statusbar", "spectrum", "fft", "compare"]
    ## what `screenshot` takes a picture of: the whole window, the Seismic
    ## window's picture of the traces alone ("aux plot": the Aux window's), or one window
    ## ("aux" the Aux window, "spectrum" the
    ## live spectrum panel, "fft" the FFT window opened last; "fft 2" names
    ## FFT window 2, "new plot 3" the analysis window 3)
  DefaultShotSide* = 1600 ## the longest side of a screenshot, unless asked
  MaxShotSide* = 4096
  MaxShotBytes* = 16 * 1024 * 1024 ## the largest PNG a screenshot returns
  DefaultListed = 200 ## the longest list `state` returns, unless asked
  MaxListed = 100_000
  DefaultMessages = 20
  MaxMessages = 1000
  DefaultWaitSeconds* = 30
  PanelKinds = {ckGather, ckView, ckDisplay, ckHeader, ckSort, ckReverseAll, ckBack,
    ckShowFile, ckShowTrace, ckEdit, ckOwnFilter, ckTimeShift, ckUndoEdit, ckRedoEdit,
    ckClearEdits, ckFilter,
    ckProcessing,
    ckDisplayPreset}
    ## the kinds of `Command`'s branch with `panel`, a display, a view, a filter
  RunKinds = {ckRunMissing, ckRunQuality, ckRunVibratorQc}
    ## the run commands: answered with the run's job

type
  Shot* = object
    ## A picture the frontend took, as it took it.
    pixels*: seq[Rgba] ## rows from the top; empty when there is none
    width*, height*: int
    error*: string     ## why there is none, in plain words

  Picture* = object
    ## A picture to answer with, for the server thread to scale and encode.
    shot*: Shot
    maxSide*: int ## its longest side, at most
    target*: string

  PngEncoder* = proc (pixels: openArray[Rgba]; w, h: int): (string, string) {.nimcall, gcsafe.}
    ## PNG bytes of `pixels` (`w` by `h`, rows from the top), or "" and why
    ## not; called on the server thread

  PlotAxes* = object
    ## The axes of one plot of an analysis window as the frontend drew them last
    ## frame (NaN limits: not drawn, or not numbers) and whether the user moved
    ## each off its fit.
    xLo*, xHi*, yLo*, yHi*: float64
    xZoomed*, yZoomed*: bool

  Frontend* = object
    ## What only the frontend can do. A nil hook: that part is not available
    ## (a test without a window).
    shoot*: proc (target: string): Shot {.closure.}
      ## the pixels of `target` (one of `ShotTargets`) as the last frame drew
      ## them
    drawnView*: proc (panel: PanelId; view: var Viewport): bool {.closure.}
      ## the view `panel`'s picture was last drawn for; false when the
      ## frontend draws no picture of that panel
    plotDrawn*: proc (mark: string): bool {.closure.}
      ## Whether a plot's drawing area was marked in the last frame.
    generateExplain*: proc (): GenerateExplain {.closure.}
      ## The explanations of Generate's previews, as drawn in the last frame.
    plotAxes*: proc (id: string): PlotAxes {.closure.}
      ## the axes of plot `id` ("new plot 2.plot 3": the window's mark, the plot's index)
    showView*: proc (panel: PanelId; view: Viewport): bool {.closure.}
      ## shows `view` in `panel`'s plot, as a pan or zoom of the user's would;
      ## false when the frontend has no plot for it
    shootStrip*: proc (panel: PanelId; ask: StripAsk; breaks: FirstBreaks;
        region: var PixelRect): Shot {.closure.}
      ## the pixels of the part of `panel`'s plot image (as `plot` takes it) that `ask`
      ## covers, with the first-break marks of `breaks` (the result the panel shows) painted
      ## on them, and where it lies in that image;
      ## an `error` when the plot is not drawn or the part is outside what it shows
    showMapView*: proc (view: MapView): bool {.closure.}
      ## shows `view` in the map, as a pan or zoom of the user's would; false
      ## when the frontend has no map

# ---------------------------------------------------------- the list --

const WriteApproval = "need write and the user's approval in Messages. A run grant covers " &
  "the same kind of write into the same folder."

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

func classSentence(level: AgentLevel; need: Need): string =
  ## One class of the `agent` part: how many kinds, and whether `level` allows them.
  let n = offeredCount(need)
  let kinds = $n & (if n == 1: " kind" else: " kinds")
  if need == nWrite:
    $classCount(need) & " kinds have the write class. They " & WriteApproval
  elif ord(need) <= ord(level): kinds & ": allowed."
  else: kinds & ": need " & needWord(need) & "; this run is at " & agentLevelWord(level) & "."

proc agentJson*(state: AppState): JsonNode =
  ## The `agent` part of `state`: the level this run is at, the saved level when it
  ## differs (the run was started with `--mcp-level`), a sentence for each class, and how
  ## many kinds are offered now, need a higher level (by the level) or are refused at every
  ## level. All counts come from `NeedOf` and the two refused sets. `asks` lists each
  ## write waiting for an answer.
  let level = state.agentLevel
  var classes = newJObject()
  var offered = 0
  var higher = newJObject()
  for need in nLook .. nWrite:
    classes[needWord(need)] = %classSentence(level, need)
    if need != nWrite:
      if ord(need) <= ord(level): offered += offeredCount(need)
      else: higher[needWord(need)] = %offeredCount(need)
  var asks = newJArray()
  for a in state.openAsks:
    asks.add %*{"id": a.id, "kind": a.kind, "folder": a.folder, "words": a.words}
  result = %*{"level": agentLevelWord(level), "classes": classes, "offeredNow": offered,
    "needHigherLevel": higher, "refusedAtEveryLevel": refusedCount(), "asks": asks}
  if state.settings.agent.level != level:
    result["savedLevel"] = %agentLevelWord(state.settings.agent.level)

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
        "the file list (fileList), the open files (files), the panels " &
       "(panels: the file, record, layout, view, display and gain, filters, display header, " &
       "order, trace filter, polarity, the traces at each position, the edits, whether " &
       "the picture is complete), the selection, the map (its view, its options: each " &
        "filter and layer explained as its tooltip says, with its value and the command " &
        "that changes it, its layers, each " &
       "in its group, Preplot (the survey files) or Recorded (the seismic files' own " &
       "positions), shown or hidden by its own toggle and drawn or not, the groups " &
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
        "Missing and Quality figures with their errors). Named in `parts`, the first call says " &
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

# ------------------------------------------------------------ helpers --

func isShotTarget*(t: string): bool =
  ## Whether `screenshot` can take `t`: one of `ShotTargets`, or "fft N",
  ## FFT window N.
  if t in ShotTargets: return true
  for (prefix, longest) in [("fft ", 8), ("new plot ", 13)]:
    if t.len in prefix.len + 1 .. longest and t.startsWith(prefix) and
        t[prefix.len] in {'1' .. '9'}:
      for c in t.substr(prefix.len):
        if c notin Digits: return false
      return true
  false

proc args*(text: string; n: var JsonNode): string =
  ## Parses a call's arguments into `n`; "" when they are a JSON object.
  result = parseBounded(text, n)
  if result.len == 0 and n.kind != JObject: result = "the arguments are an object"

proc intArg*(n: JsonNode; key: string; default, lo, hi: int; problems: var seq[string]): int =
  ## The integer `n[key]` within `lo .. hi`, `default` when not given.
  result = default
  let v = n.getOrDefault(key)
  if v != nil:
    if v.kind != JInt: problems.add key & ": an integer"
    elif v.num < lo or v.num > hi: problems.add key & ": from " & $lo & " to " & $hi
    else: result = int(v.num)

proc refused*(problems: openArray[string]): string =
  textResult("refused: " & problems.join("; "), isError = true)

func clipped(xs: openArray[int]; limit: int): JsonNode =
  result = newJArray()
  for i in 0 ..< min(xs.len, limit): result.add newJInt(xs[i])

# ------------------------------------------------------------- command --

proc mapFilterResults(state: AppState; limit: int): JsonNode =
  ## The enabled Map filters and their findings on the record shown.
  result = newJObject()
  let hits = state.filterHits
  for f in state.settings.map.filters:
    result[$f] = %*{"state": $hits[f].state, "count": hits[f].count, "note": hits[f].note,
      "traces": clipped(hits[f].traces, limit)}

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
  if kind == ckReportOptions and not n.hasKey("reportWindow"):
    return refused(["reportWindow is required for report options"])
  var problems: seq[string]
  var first = newCommand(kind)
  decodeFields(n, first, problems)
  if problems.len > 0: return refused(problems)
  var c = newCommand(kind)
  state.prefill(first, c)
  decodeFields(n, c, problems)
  if problems.len > 0: return refused(problems)
  if kind in {ckEdit, ckOwnFilter, ckTimeShift} and not n.hasKey("edited"):
    c.edited = state.selectedIn(c.panel)
  if kind == ckOwnFilter and not n.hasKey("processing"):
    c.processing = Processing()
  case kind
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
      let why = clearRefusal(state.jobCounts.writing, true, state.readOnlyWhy, c.jobSetKind,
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
  let restarting = state.relaunchWanted
  let preparing = state.relaunchPreparation
  let limits = state.project.doc.qcLimits
  try:
    if kind == ckView and fe.showView != nil and fe.showView(c.panel, c.view):
      discard # the frontend moves its plot next frame and reports the view (ckView)
    elif kind == ckMapView and fe.showMapView != nil and fe.showMapView(c.mapView):
      discard # likewise the map
    else:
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

# --------------------------------------------------------------- state --

func recordWord(s: RecordState): string =
  ## How the `state` tool names where a file stands in what is remembered.
  case s
  of rsReading: "reading"
  of rsLookingUp: "lookingUp"
  of rsChecking: "checking"
  of rsNew: "new"
  of rsConfirmed: "confirmed"
  of rsSession: "session"

func storeWord(s: StoreState): string =
  ## How the `state` tool names where the records database stands.
  case s
  of ssOpening: "opening"
  of ssReady: "ready"
  of ssReadOnly: "readOnly"
  of ssUnavailable: "unavailable"
  of ssClosed: "closed"

proc pictureOf(state: AppState; k: int; fe: Frontend): string =
  ## Where `panels[k]`'s picture stands: "complete", or what it waits for.
  template p: untyped = state.panels[k]
  let tiles = state.tiles(k)
  let (waitingFor, waiting) = state.reopening(p.id)
  if waitingFor.len > 0:
    result = if waiting: "waiting for its file to stop changing" else: "opening its file"
  elif p.layers.len == 0 or p.layers[0].source.kind != lsRecord or
      state.shownFile(k) < 0:
    result = "nothing shown"
  elif p.templateWait: result = "waiting for the check of the record against its template"
  elif not p.laidOut: result = "laying out"
  elif p.layout.traces == 0 or p.layout.samples == 0:
    result = "nothing to draw" # the trace filter hides every trace, or none has samples
  elif state.sorting(k): result = "sorting"
  elif not p.pending.isEmpty and (p.pending.gen != p.requestGen or tiles.len == 0 or
      tiles[^1].request != p.pending):
    result = "reading"
  elif p.relevel and p.levelAsked: result = "taking the record's level"
  elif p.view.columns <= 0 or p.view.rows <= 0:
    result = "no room to draw" # the window leaves the plot no pixels: nothing to wait for
  else:
    var drawn: Viewport
    if fe.drawnView != nil and fe.drawnView(p.id, drawn) and not drawn.sameSpans(p.view):
      result = "not drawn yet"
    else:
      result = "complete"

proc breaksJson(b: FirstBreaks; unit: SurveyUnit; fromSurvey: bool): JsonNode =
  ## What the first-break overlay's model is (`core/firstbreaks`), for the panel's `state`.
  result = %*{"state": $b.state, "picked": b.picked, "modelled": b.modelled,
    "offsetsFrom": $b.source, "words": b.modelWords(unit, fromSurvey),
    "unitFromSurvey": fromSurvey, "key": {"given": b.keyParts.given, "off": b.keyParts.off}}
  if b.state == bkDone:
    # what the guided passes read (`core/firstbreakjobs`)
    result["pickedOn"] = %($b.pickedOn)
    result["highCutHz"] = %b.highCutHz
    result["pickWindowMs"] = %b.pickWindowMs
    if b.pickNote.len > 0: result["pickNote"] = %b.pickNote
  result["model"] = %(if b.isGiven: "given" else: "fitted")
  if b.isGiven:
    let m = b.given
    result["velocityUnit"] = %unit.velocityUnit
    result["velocities"] = %(if m.segments == 2: @[m.v1, m.v2] else: @[m.v1])
    result["interceptMs"] = %m.interceptMs
    result["crossover"] = (if m.segments == 2: %m.crossover else: newJNull())
    result["picksUsed"] = %b.used
  elif b.segments > 0:
    result["velocityUnit"] = %unit.velocityUnit
    result["velocities"] = %(if b.segments == 1: @[b.fit.v1] else: @[b.fit.v1, b.fit.v2])
    result["interceptMs"] = %b.fit.interceptMs
    result["crossover"] = (if b.segments == 2: %b.fit.crossover else: newJNull())
    result["picksUsed"] = %b.used
  if b.hasModel:
    # what the rule found (`core/breakrule`): the same numbers the key, the marks and the
    # words use
    let r = b.rule
    func num(x: float64): JsonNode = (if x.isNaN: newJNull() else: %x)
    result["comparableTraces"] = %r.nComparable
    result["noBreakFoundTraces"] = %r.nNoBreak
    result["beyondRangeTraces"] = %r.nBeyond
    result["farOffModelTraces"] = %r.nFarOff
    result["givenModelMismatch"] = %(b.isGiven and r.mismatch)
    result["offModelTraces"] = %r.nOffModel
    result["offNeighbourTraces"] = %r.nOffNeighbours
    result["flaggedTraces"] = %r.nFlagged
    result["limitMs"] = num(r.limitMs)
    result["sigmaMs"] = num(r.sigmaMs)
    result["neighbourLimitMs"] = num(r.stationLimitMs)
    result["medianPickMinusModelMs"] = num(r.medianMs)
    result["secondPass"] = %b.twoPass
    result["sourceStatement"] = %r.statementWords
    result["earlyBearingDeg"] = num(r.earlyBearingDeg)
    result["earlyTowardAngleDeg"] = num(r.earlyTowardDeg)
    if b.passNote.len > 0: result["passNote"] = %b.passNote
    result["picksGuided"] = %(case b.guided
      of gdOwn: "by this model"
      of gdMaking: "by another model, while this one's are made"
      of gdFailed: "by another model: this one's could not be made")
    if b.guided != gdOwn: result["guideNote"] = %b.guideNote

proc noteSession(node: JsonNode; s: Session) =
  ## `path` is the file on disk. A derived session says so, and names its origin.
  if s.gathered:
    node["path"] = %s.name # (its key is no path, and holds a NUL)
    node["gathered"] = %true
    return
  node["path"] = %s.diskPath
  if s.derived:
    node["derived"] = %true
    node["origin"] = %s.origin

proc plotWasDrawn(fe: Frontend; mark: string): bool =
  fe.plotDrawn != nil and fe.plotDrawn(mark)

proc panelJson(state: AppState; k: int; fe: Frontend; limit: int): JsonNode =
  template p: untyped = state.panels[k]
  result = %*{"id": int(p.id), "title": state.windowTitle(p.id), "role": $p.role,
    "shows": $p.shows,
    "picture": state.pictureOf(k, fe), "laidOut": p.laidOut, "layout": toJson(p.layout),
    "view": toJson(p.view), "canGoBack": p.back.len > 0, "header": toJson(p.header),
    "correlate": state.correlateOn, "correlating": state.correlating,
    "level": toJson(p.level), "levelOver": p.levelSampling}
  let mark = if p.id == MainPanel: "plot.explain" else: "aux.explain"
  if p.laidOut and p.layout.traces > 0 and p.layout.samples > 0 and fe.plotWasDrawn(mark):
    result["explain"] = %state.explainSeismic(k)
  let i = state.shownFile(k)
  if i >= 0:
    let s = state.sessions[i]
    var file = %*{"id": int(s.id), "firstTrace": s.base}
    file.noteSession(s)
    result["file"] = file
  if p.layers.len > 0:
    let layer = p.layers[0]
    if layer.source.kind == lsRecord:
      let g = layer.source.gather
      result["gather"] = %g
      if i >= 0:
        result["gathers"] = %state.sessions[i].gathers.len
        if g in 0 ..< state.sessions[i].records.len:
          result["record"] = toJson(state.sessions[i].records[g])
    result["display"] = toJson(layer.display)
    result["gainDbApplied"] = %layer.display.appliedGainDb(p.kind)
    if layer.display.normalizesAround(p.kind):
      result["normAround"] = %*{"mode": $p.around.effective, "traces": p.around.traces,
        "wholeTrace": p.around.wholeCount, "interpolated": p.around.interpolated,
        "label": gainBarLabel(layer.display, p.kind, p.around)}
    if layer.display.firstBreaks:
      if state.breaksIndex(k) >= 0:
        result["firstBreaks"] = breaksJson(state.shownBreaks(k), state.breakOffsetUnit(k),
          state.breakUnitFromSurvey(k))
    let shown = state.settings.displayPresets.shownPreset(layer.display)
    result["displayPreset"] = %(if shown >= 0: state.settings.displayPresets[shown].name else: "")
    result["filter"] = toJson(layer.filter)
    if layer.filter.templateOnly: result["templateWait"] = %p.templateWait
    result["order"] = toJson(layer.order)
    result["reversed"] = %layer.reversed
    result["processing"] = toJson(layer.processing)
    result["filtersReach"] = %($state.filterReach(p))
    let note = layer.processing.filterNote(p.layout)
    if note.len > 0: result["processingNote"] = %note
  result["positionCount"] = %p.shown.len
  result["positions"] = clipped(p.shown, limit)
  # how many each edit list below has before `limit` cuts it; 0 with no file shown
  var killedCount, reversedCount, excludedCount, ruleCount, filterCount = 0
  if i >= 0:
    let e = state.editsOf(k)
    let all = 0 ..< state.sessions[i].len
    # the effective lists: the file's own, with the traces of the gather shown that a project
    # rule edits (`ruleEdits` says which, and since when)
    let eff = state.cachedEffective(k)
    let killed = sortedUnion(e.listIn(teKilled, all), eff.killed)
    let reversed = sortedUnion(e.listIn(teReversed, all), eff.reversed)
    let excluded = sortedUnion(e.listIn(teExcluded, all), eff.excluded)
    (killedCount, reversedCount, excludedCount) = (killed.len, reversed.len, excluded.len)
    result["killed"] = clipped(killed, limit)
    result["reversedTraces"] = clipped(reversed, limit)
    result["excludedTraces"] = clipped(excluded, limit)
    ruleCount = eff.ruled.len
    var ruled = newJArray()
    for m in eff.ruled:
      if ruled.len >= limit: break
      var kinds = newJObject()
      for kind in RuleKind:
        if kind in m.kinds:
          kinds[$kind] =
            if kind in m.everywhere: %*{"always": true, "sinceWords": "in all records"}
            else: %*{"since": m.since[kind], "sinceWords": utcWords(m.since[kind])}
      ruled.add %*{"trace": m.trace, "kinds": kinds}
    result["ruleEdits"] = ruled
    var own = newJArray()
    let filters = e.filtersIn(all)
    filterCount = filters.len
    for f in filters:
      if own.len >= limit: break
      own.add %*{"trace": f.trace, "place": $f.filter.place, "words": filterWords(f.filter),
        "band": $f.filter.spec.band, "dc": $f.filter.spec.dc,
        "f1": f.filter.spec.f1, "f2": f.filter.spec.f2, "f3": f.filter.spec.f3,
        "f4": f.filter.spec.f4}
    result["ownFilters"] = own
    result["allReversed"] = %e.allReversed
    result["canUndoEdit"] = %e.canUndo
    result["canRedoEdit"] = %e.canRedo
    result["undo"] = %e.undoText
    result["redo"] = %e.redoText
    let r = state.remembering(state.sessions[i].path)
    result["remembered"] = %*{"state": recordWord(r.state),
      "identityKnown": r.state notin {rsReading, rsSession},
      "confirmed": r.state == rsConfirmed, "content": r.content,
      "checking": state.editsChecking(state.sessions[i].path),
      "checkingWords": state.checkingWords(state.sessions[i].path)}
  result["killedCount"] = %killedCount
  result["reversedTraceCount"] = %reversedCount
  result["excludedTraceCount"] = %excludedCount
  result["ruleEditCount"] = %ruleCount
  result["ownFilterCount"] = %filterCount

proc sweepJson(state: AppState; e: FileEntry): JsonNode =
  ## What the file list knows of a signature file from its header: its trigger (a `.vib`'s start
  ## second), controller, vibrator, line, station, shot, sweep id, length, state, pair and the
  ## controller's QC numbers. A `.vib` with a pair takes the controller, vibrator and QC of its
  ## `.dat`.
  let i = e.sweep
  if i.problem.len > 0: return %*{"problem": i.problem}
  let list = state.fileList
  var partner = list.pairs.getOrDefault(e.path)
  var info = i
  var controllerFrom = i.serialFrom
  if e.kind == fkVib and partner.len > 0:
    let d = list.find(partner)
    if d >= 0 and list.entries[d].kind == fkDat:
      info.controller = list.entries[d].sweep.controller
      info.vibrator = list.entries[d].sweep.vibrator
      info.qc = list.entries[d].sweep.qc
      controllerFrom = sfPair
  result = %*{"kind": (if e.kind == fkDat: "dat" else: "vib"),
    "trigger": timeText(i.triggerNs, if e.kind == fkDat: 9 else: 0),
    "triggerIsStart": i.timeIsStart,
    "controller": (if controllerFrom == sfNone: newJNull() else: %info.controller),
    "controllerFrom": (case controllerFrom
    of sfFile: "file"
    of sfPair: "pair"
    else: ""),
    "vibrator": (if info.vibrator > 0: %info.vibrator else: newJNull()),
    "fileNumber": i.fileNumber, "samples": i.samples, "declared": i.declared,
    "intervalUs": i.intervalUs, "lengthS": float(i.samples) * i.intervalUs / 1e6,
    "complete": i.complete, "pulse": e.kind == fkDat and i.sweepNumber == 16,
    "pair": (if partner.len > 0: %partner else: newJNull())}
  if e.kind == fkDat:
    for (k, v) in [("line", i.line), ("station", i.station), ("shot", i.shotId),
        ("sweepId", i.sweepId)]:
      result[k] = if v > 0: %v else: newJNull()
  var limits = ""
  for l in info.qc.limits: limits.add $l
  result["qc"] = if info.qc.valid: %*{"forceAvgPct": int(info.qc.forceAvgPct),
    "thdMaxPct": int(info.qc.thdMaxPct), "limits": limits} else: newJNull()

func treatedJson(e: FileEntry): JsonNode =
  ## What a seismic file of the list is treated as, in the words of the `treat as` command: its
  ## kind (`recording`) and the order of its traces (`grouping`, `sort`), each null while it is
  ## not read or for a file without one ("unknown" when it is known only once the file is opened),
  ## and which of them the user or an agent set (`forced`), and which of those no job uses yet
  ## because the file's content is not checked (`pending`).
  let unknown = e.kindState in {ksNotKnown, ksMultiplexed}
  proc word(known: bool; words: string): JsonNode =
    if known: %words elif unknown: %"unknown" else: newJNull()
  let k = e.recordingOf
  let o = e.traceOrderOf.get(TraceOrder())
  result = %*{"recording": word(k.isSome, k.map(kindName).get("")),
    "grouping": word(e.traceOrderOf.isSome, groupingName(o.grouping)),
    "sort": word(e.traceOrderOf.isSome, subSortName(o.subSort)),
    "forced": {"recording": e.treat.kind.isSome, "grouping": e.treat.grouping.isSome,
      "sort": e.treat.subSort.isSome},
    "pending": {"recording": tpKind in e.treatPending, "grouping": tpGrouping in e.treatPending,
      "sort": tpSubSort in e.treatPending}}

proc fileListJson(state: AppState; limit: int): JsonNode =
  let l = state.fileList
  result = %*{"title": l.title, "folder": l.folder, "scanning": l.scanning,
    "chosen": l.chosen, "subfolders": l.recursive, "capped": l.capped,
    "looked": l.looked, "count": l.entries.len, "others": l.others,
    "unreadable": l.unreadable, "failed": l.failed, "error": l.error}
  var entries = newJArray()
  for i in 0 ..< min(l.entries.len, limit):
    let e = l.entries[i]
    var row = %*{"name": e.name, "path": e.path, "kind": $e.kind, "size": e.size,
      "status": $e.status, "new": e.isNew, "folder": e.folder}
    if e.kind in SignatureFileKinds: row["sweep"] = sweepJson(state, e)
    if e.kind.isSeismic: row["treated"] = treatedJson(e)
    entries.add row
  result["entries"] = entries
  result["signatureFiles"] = %state.settings.files.listSignatureFiles
  result["pairs"] = %(l.pairs.len div 2)

proc pointJson(state: AppState; p: PointRef): JsonNode =
  ## A map point: its layer, role and index, and where it is.
  result = %*{"layer": int(p.layer), "role": $p.role, "point": p.point}
  let i = state.survey.find(p.layer)
  if i >= 0 and p.point in 0 ..< state.survey.layers[i].points[p.role].len:
    template ps: untyped = state.survey.layers[i].points[p.role]
    result["x"] = toJson(ps.index.x(p.point))
    result["y"] = toJson(ps.index.y(p.point))
    if p.point < ps.station.len: result["station"] = toJson(ps.station[p.point])

proc optionJson(o: OptionDoc): JsonNode =
  ## One option's description; what is empty is left out.
  result = %*{"id": o.id, "label": o.label, "value": o.value, "available": o.available}
  for (k, v) in [("explain", o.explain), ("unit", o.unit), ("whyNot", o.whyNot),
      ("change", o.change), ("refused", o.refused)]:
    if v.len > 0: result[k] = %v

proc optionsJson(docs: openArray[OptionDoc]): JsonNode =
  ## A window's options, each as `optionJson` describes it.
  result = newJObject()
  var options = newJArray()
  for o in docs: options.add optionJson(o)
  result["options"] = options

proc mapJson(state: AppState; fe: Frontend; limit: int): JsonNode =
  ## The map: its view, its layers (each role of each survey layer, shown or
  ## hidden, with its points), the points selected and hovered.
  let m = state.map
  let hiddenGroups = state.settings.map.hiddenGroups
  var groups = newJArray()
  for g in hiddenGroups: groups.add %($g)
  result = %*{"view": toJson(m.view), "canGoBack": m.back.len > 0,
    "highlightShown": m.shown(HighlightKey), "groupsHidden": groups}
  var layers = newJArray()
  for i in 0 ..< state.survey.layers.len: # by index: `for l in` copies every layer
    template l: untyped = state.survey.layers[i]
    for role in PointRole:
      if l.points[role].len > 0:
        let key = l.keyOf(role)
        layers.add %*{"layer": int(l.id), "name": l.name, "kind": $l.kind,
          "group": $l.groupOf, "mapLayer": toJson(key), "points": l.points[role].len,
          "shown": m.shown(key), "drawn": m.drawn(hiddenGroups, l, role)}
  result["layers"] = layers
  var underlays = newJArray()
  let underlayRows {.cursor.} = state.underlays
  for i in 0 ..< underlayRows.len:
    let r {.cursor.} = underlayRows[i]
    underlays.add %*{"path": r.entry.key, "name": if r.entry.name.len > 0: r.entry.name
      else: r.entry.key.extractFilename, "shown": r.entry.shown, "opacity": r.entry.opacity,
      "status": $r.status, "sentence": r.sentence, "sessionOnly": r.sessionOnly,
      "byAgent": r.entry.byAgent,
      "system": (if r.entry.crs.isSome: r.entry.crs.get.def.code else: ""),
      "systemFrom": (if r.entry.crs.isSome: $r.entry.crs.get.origin else: ""),
      "placement": (if r.status == usShown: $r.placement.kind else: ""),
      "width": r.info.width, "height": r.info.height, "levels": r.info.levels.len}
  result["underlays"] = underlays
  if fe.plotWasDrawn("map.explain"):
    let facts = state.mapFacts(state.unitsOf, state.shownLengths.unit.abbreviation)
    result["explain"] = %explain(pkMap, facts)
  var options = newJArray()
  for o in state.filterDocs: options.add optionJson(o)
  for o in state.settings.noise.noiseDocs: options.add optionJson(o)
  for o in state.layerDocs: options.add optionJson(o)
  result["options"] = options
  result["noiseOptions"] = toJson(state.settings.noise.noiseOptionsOf)
  # The template box: the spread planned for the record on show.
  var spread = %*{"shown": state.settings.map.templateBox}
  if state.settings.map.templateBox:
    let sp = state.shownSpread
    spread["domain"] = %($sp.domain)
    spread["record"] = %sp.record
    spread["planned"] = %sp.stations
    spread["placed"] = %sp.places.len
    spread["generated"] = %sp.generated
    spread["byPlace"] = %sp.byPlace
    spread["from"] = %sp.source
    spread["made"] = %state.spreads.words
  result["template"] = spread
  # The units the files name, and whether they disagree.
  var units = newJArray()
  for (what, u) in state.unitSources: units.add %*{"from": what, "unit": $u}
  var heads = newJArray() # what survey files' headers say (`read survey units`)
  for h in state.heads:
    heads.add %*{"path": h.file.path, "read": h.done, "unit": $h.head.unit,
      "said": h.head.said, "problem": h.problem}
  result["units"] = %*{"named": units, "disagree": state.unitsDisagree, "surveyFiles": heads}
  # The folder's shots: its files read, and the survey's sources that have one.
  template x: untyped = state.shots
  result["folderShots"] = %*{"shown": state.settings.map.folderShots, "filesRead": x.shotFiles,
    "toRead": x.pending.len + x.jobPaths.len, "notAnswering": x.later.len,
    "folderNotAnswering": x.waiting,
    "sourcesWithFile": x.pointRefs.len}
  # The filters shown, on the record shown: what each found.
  if state.settings.map.filters != {}:
    result["filters"] = state.mapFilterResults(limit)
    let n = state.recordQc.noise
    if n.ready:
      result["noise"] = %*{"area": n.areaWords, "notes": n.notesWords,
        "choice": NoiseChoiceNames[n.asked.choice], "judged": n.judged, "inArea": n.inArea,
        "outsideTemplate": n.outsideCount,
        "sensorOrStationUnknown": n.unknown, "incompleteNodes": n.incomplete,
        "noSamples": n.unusable, "notJudged": n.notJudged, "noisy": n.noisy, "weak": n.weak,
        "louder": n.louderCount, "lines": n.lines, "linesReached": n.linesReached}
    let g = state.recordQc.geometry
    if g.ready:
      result["geometry"] = %*{"words": g.geometryLines, "positionNotJudged": g.positionWhy,
        "positionTolerance": g.tolerance}
      if g.positionWhy.len == 0: # a count of a check that did not judge would read as clean
        for name, count in {"positionDisagrees": g.positionOff, "receiversOff": g.receiversOff,
            "sourcesOff": g.sourcesOff, "notInSurvey": g.notInSurvey,
            "movedToAgree": g.movedAgree, "sharedShiftStations": g.shift.stations,
            "furtherOff": g.furtherOff}.items:
          result["geometry"][name] = %count
    if state.settings.map.filters * BreakFilters != {}:
      result["firstBreaks"] = %*{"notJudged": state.breakFilterWords}
  var selected = newJArray()
  for i in 0 ..< min(state.selection.points.len, limit):
    selected.add state.pointJson(state.selection.points[i])
  result["selectedCount"] = %state.selection.points.len
  result["selected"] = selected
  var hovered = newJArray()
  for p in state.selection.hoverPoints: hovered.add state.pointJson(p)
  result["hovered"] = hovered

func evenlyOf(n, limit: int): seq[int] =
  ## At most `limit` indices of `0 ..< n`, evenly, the first and the last
  ## among them.
  if n <= limit or limit < 2:
    for i in 0 ..< min(n, max(limit, 1)): result.add i
  else:
    for k in 0 ..< limit: result.add int(round(float64(k) * float64(n - 1) /
      float64(limit - 1)))

func rangeJson(lo, hi: float64): JsonNode =
  ## `[lo, hi]`; null when either is not a number (the plot was not drawn, or its
  ## axis has no numbers: nothing to read on it).
  if lo.classify in {fcNan, fcInf, fcNegInf} or hi.classify in {fcNan, fcInf, fcNegInf}:
    newJNull()
  else: %*[lo, hi]

proc plotJson(w: AnalysisWindow; fe: Frontend; units: UnitSystem; limit: int): JsonNode =
  ## An analysis window: what it shows and how, and its numbers: each plot's
  ## curves at most `limit` points (evenly), an image's size, axes and, per
  ## column (at most `limit`), the y of its largest value.
  template r: untyped = w.result
  var plots = newJArray()
  for p in r.plots:
    let at = evenlyOf(p.xs.len, limit)
    var xs = newJArray()
    for i in at: xs.add toJson(p.xs[i])
    var curves = newJArray()
    for c in p.curves:
      var ys = newJArray()
      if c.xs.len > 0:
        # its own xs (a limit's two ends): all of them
        var own = newJArray()
        for i in evenlyOf(c.xs.len, limit):
          own.add toJson(c.xs[i])
          ys.add toJson(if i < c.ys.len: c.ys[i] else: NaN)
        curves.add %*{"name": c.name, "style": $c.style, "xs": own, "ys": ys}
      else:
        for i in at: ys.add toJson(if i < c.ys.len: c.ys[i] else: NaN)
        curves.add %*{"name": c.name, "style": $c.style, "ys": ys}
    var axes = PlotAxes(xLo: NaN, xHi: NaN, yLo: NaN, yHi: NaN)
    if fe.plotAxes != nil: axes = fe.plotAxes("new plot " & $w.id & ".plot " & $plots.len)
    plots.add %*{"title": p.title, "x": p.xLabel, "y": p.yLabel, "xs": xs, "curves": curves,
      "xRange": rangeJson(axes.xLo, axes.xHi), "yRange": rangeJson(axes.yLo, axes.yHi),
      "zoomed": {"x": axes.xZoomed, "y": axes.yZoomed},
      "explain": explainPane(w, units, plots.len)}
  result = %*{"id": w.id, "title": w.title, "view": $w.view, "frozen": w.frozen,
    "params": toJson(w.params), "traces": clipped(w.traces, limit), "reference": w.reference,
    "filters": w.filters, "waiting": w.waiting, "cursor": toJson(w.cursor),
    "cursorOn": w.cursorOn,
    "problem": r.problem, "note": r.note, "warning": r.warning, "measuredAgainst": r.against,
        "used": r.used, "leftOut": r.leftOut, "notNumber": r.notNumber, "zeroed": r.zeroed,
    "passedBy": r.passedBy, "notDrawn": r.notDrawn,
    "dtMs": toJson(r.dtMs), "plots": plots, "explain": explainWindow(w, units)}
  if r.table.len > 0:
    var rows = newJArray()
    for row in r.table:
      var cells = newJArray()
      for c in row: cells.add newJString(c)
      rows.add cells
    result["table"] = rows
  if w.sweep.given:
    # which sweep a signature file's window is of (null: the file does not give it)
    let i = w.sweep
    func given(n: int64): JsonNode = (if n > 0: %n else: newJNull())
    result["sweep"] = %*{"triggerUtc": (if i.triggerNs == 0: newJNull()
      else: %timeText(i.triggerNs, (if i.fromStart: 0 else: 9))),
      "triggerIsRecordingStart": i.fromStart, "controller": given(i.controller),
      "vibrator": given(i.vibrator), "line": given(i.line), "station": given(i.station),
      "shotId": given(i.shotId), "sweepId": given(i.sweepId), "words": i.identityLine,
      "copyLine": w.identityCopy}
  if r.view == avVibrator and r.problem.len == 0 and
      (r.qc.rows.len > 0 or r.qc.plan.delayFails):
    # the verdict, judged the way a vibrator controller's QC reports it
    let q = r.qc
    var limits = newJArray()
    for row in q.rows:
      limits.add %*{"limit": $row.limit, "measured": toJson(row.measured),
        "bound": toJson(row.bound), "unit": row.limit.unitOf.strip,
        "pass": (if row.status == qsNotJudged: newJNull() else: %(row.status ==
            qsPass)),
        "status": $row.status, "worstWindowMs": toJson(row.atMs),
            "why": row.why}
    let s = q.stats
    result["verdict"] = %($q.verdict)
    result["verdictLine"] = %q.line
    result["judged"] = %r.judged # the signal judged: GF, or GF (M, B)
    result["bothSignals"] = %r.bothSignals # the unit has both: `roles.judge` chooses
    result["canMake"] = %r.canMake # the ground force can be made from M and B: `roles.judge`
    result["madeNote"] = %r.madeNote
    result["judgeWarning"] = %r.judgeWarning
    result["qcLimits"] = limits
    var planRows = newJArray()
    for row in q.plan.rows:
      planRows.add %*{"limit": $row.limit, "measured": toJson(row.measured),
        "bound": toJson(row.bound), "status": $row.status, "worstWindowMs": toJson(row.atMs),
        "why": row.why}
    # the recorded reference against the project's reference (the plan), and what the verdict
    # was judged against
    # a different sweep: the delay is not a start time, so the plan's delay is null too
    let delay = if not q.plan.compared or q.plan.diffFails: newJNull()
      elif q.plan.delayFails and q.plan.shiftMs.isNaN: %"no clear match"
      else: toJson(q.plan.shiftMs)
    result["plan"] = %*{"compared": q.plan.compared, "verdict": $q.plan.verdict,
      "limits": planRows, "shiftMs": (if q.plan.diffFails: newJNull() else: toJson(q.plan.shiftMs)),
      "sameSweep": q.plan.sameSweep,
      "sweepFails": q.plan.sweepFails, "delayFails": q.plan.delayFails, "delay": delay,
      "sweep": q.plan.sweep, "sweepMeasured": toJson(q.plan.sweepMeasured),
      "sweepBound": toJson(q.plan.sweepBound),
      "sweepMeasuredText": q.plan.sweepAs.pilot, "sweepBoundText": q.plan.sweepAs.plan,
      "opposite": q.plan.opposite,
      "ownRecord": q.ownPilot,
      "recordedPct": toJson(q.recordedPct), "notJudged": q.lengthWords}
    if r.qc.rows.len > 0:
      result["windowStats"] = %*{"windowMs": toJson(s.windowMs),
          "windows": s.windows,
        "avgPhaseDeg": toJson(s.avgPhaseDeg), "peakPhaseDeg": toJson(
            s.peakPhaseDeg),
        "peakPhaseAtMs": toJson(s.peakPhaseAtMs),
        "avgDistortionPct": toJson(s.avgDistortionPct),
        "peakDistortionPct": toJson(s.peakDistortionPct),
        "peakDistortionAtMs": toJson(s.peakDistortionAtMs),
        "avgForce": toJson(s.avgForce), "minForce": toJson(s.minForce),
        "minForceAtMs": toJson(s.minForceAtMs), "peakForce": toJson(s.peakForce),
        "peakForceAtMs": toJson(s.peakForceAtMs), "avgForcePct": toJson(
            s.avgForcePct),
        "minForcePct": toJson(s.minForcePct), "peakForcePct": toJson(
            s.peakForcePct),
        "hundredPctForce": toJson(q.hundredPct), "forceNote": q.forceNote}
    result["band"] = %*{"hz": toJson(r.band.hz), "suggestedHz": toJson(
        r.band.suggestedHz),
      "largestChordHz": toJson(r.band.chordHz), "typed": r.band.typed,
      "exact": r.band.exact, "warning": r.band.warning, "uncertain": r.band.uncertain,
      "uncertaintyHz": toJson(r.band.uncertaintyHz)}
    if r.polarity.line.len > 0 or r.controller.len > 0:
      # a signature file's: the ground force's relation to the reference (reported, never
      # changed) and the controller's QC beside this analysis's
      result["polarity"] = %*{"kind": $r.polarity.kind,
        "meanPhaseDeg": toJson(r.polarity.meanPhaseDeg),
        "consistency": toJson(r.polarity.consistency), "reversedForAnalysis": r.polarity.reversed,
        "line": r.polarity.line}
      var ctl = newJArray()
      for c in r.controller:
        ctl.add %*{"measure": c.label, "thisWindow": c.viewseg, "controller": c.controller}
      result["controller"] = ctl
      result["controllerNote"] = %r.controllerNote
      result["hundredForce"] = %r.hundredWords
      result["hundredHint"] = %r.hundredHint
      result["hundredProblem"] = %r.hundredProblem
      result["forceScale"] = %r.scaleWords
    # a different sweep: the delay is not a start time, so the alignment numbers are null
    let different = r.qc.plan.diffFails
    result["alignment"] = %*{"kind": r.alignment.kind,
      "shiftMs": if different: newJNull() else: toJson(r.alignment.shiftMs),
      "match": if different: newJNull() else: toJson(r.alignment.match),
      "words": if different: "" else: r.alignment.words}
  if r.view == avCorrelation and r.plots.len > 0:
    # one entry per table row; null for a trace not drawn (the reference itself)
    var lags = newJArray()
    var verdicts = newJArray()
    var drawn = 0
    if r.table.len > 1:
      for row in r.table[1 .. ^1]:
        if row.len > 3 and row[3] == "not drawn":
          lags.add newJNull()
          verdicts.add newJNull()
        else:
          lags.add toJson(r.peakLagMs(drawn))
          verdicts.add newJString(r.verdictOf(drawn))
          inc drawn
    else:
      for c in 0 ..< r.plots[0].curves.len div 2:
        lags.add toJson(r.peakLagMs(c))
        verdicts.add newJString(r.verdictOf(c))
    result["peakLagMs"] = lags
    result["verdicts"] = verdicts
  if not r.image.isEmpty:
    let img = r.image
    var peaks = newJArray()
    var times = newJArray()
    for col in evenlyOf(img.cols, limit):
      var best = 0
      for row in 0 ..< img.rows:
        if img.valueAt(col, row) > img.valueAt(col, best): best = row
      times.add toJson(img.x0 + float64(col) * img.dx)
      peaks.add toJson(img.y0 + float64(best) * img.dy)
    result["image"] = %*{"columns": img.cols, "rows": img.rows, "x": img.xLabel,
      "y": img.yLabel, "unit": img.unit, "x0": img.x0, "dx": img.dx, "y0": img.y0,
      "dy": img.dy, "lo": img.lo, "hi": img.hi, "peakXs": times, "peakYs": peaks}

proc spectrumJson(w: SpectrumWindow; units: UnitSystem; limit: int): JsonNode =
  ## A spectrum window: what it shows and how, and its numbers: per curve
  ## the amplitude at most `limit` points from 0 Hz to Nyquist (the largest
  ## of each run of `step` bins, so a peak is kept), and its peak.
  template sp: untyped = w.spectrum
  let bins = sp.raw.len
  let step = if bins > limit: (bins + limit - 1) div limit else: 1
  proc curve(amps: seq[float64]; reference: float64): JsonNode =
    if amps.len == 0: return newJNull()
    var lin = newJArray()
    var k = 0
    while k < amps.len:
      var top = 0.0
      for j in k ..< min(k + step, amps.len): top = max(top, amps[j])
      lin.add toJson(top)
      k += step
    let peak = amps.peakBin
    %*{"amplitude": lin, "peakHz": (if peak >= 0: toJson(float(peak) * sp.binHz) else: newJNull()),
      "peakAmplitude": toJson(amps.peakOf),
      "peakDb": toJson(levelDb(amps.peakOf, reference))}
  proc gains(hz, g: seq[float64]): JsonNode =
    # on its own grid, at most `limit` points: the smallest of each run, at
    # its frequency, so a notch is kept
    if g.len == 0 or g.len != hz.len: return newJNull()
    let run = max(1, (g.len + limit - 1) div max(limit, 1))
    var at, gain = newJArray()
    var k = 0
    while k < g.len:
      var least = k
      for j in k ..< min(k + run, g.len):
        if g[j] < g[least]: least = j
      at.add toJson(hz[least])
      gain.add toJson(g[least])
      k += run
    result = %*{"hz": at, "gain": gain, "points": g.len}
  let reference = max(sp.raw.peakOf, sp.processed.peakOf)
  proc atBin(amps: seq[float64]; k: int): JsonNode =
    if k notin 0 ..< amps.len: newJNull()
    else: %*{"amplitude": toJson(amps[k]), "db": toJson(levelDb(amps[k], reference))}
  let k = w.cursor.x
  let cursor = if not w.cursor.held: %*{"held": false}
               else: %*{"held": true, "bin": k, "hz": toJson(float64(k) * sp.binHz),
                 "heldHz": toJson(w.cursorHz), "curve": w.cursor.y,
                 "curveName": $w.cursorCurve, "raw": sp.raw.atBin(k),
                 "processed": sp.processed.atBin(k)}
  result = %*{"id": w.id, "title": w.title, "live": w.id == LiveSpectrum,
    "onScreen": (if w.id == LiveSpectrum: w.shown else: true), "frozen": w.frozen,
    "display": toJson(w.display), "of": $w.chosen, "file": w.file, "record": w.record,
    "traces": clipped(w.traces, limit), "traceCount": w.traces.len, "filters": w.filters,
    "waiting": w.waiting, "requests": w.asks,
    "spectrum": {"asked": sp.asked, "averaged": sp.averaged, "killed": sp.killed,
      "dead": sp.dead, "failed": sp.failed, "atOtherInterval": sp.atOtherInterval,
      "readFromFile": sp.read, "dtMs": toJson(sp.dtMs), "fromMs": toJson(sp.fromMs),
      "toMs": toJson(sp.toMs), "windowSamples": sp.windowLen, "nfft": sp.nfft,
      "binHz": toJson(sp.binHz), "bins": bins, "step": step,
      "nyquistHz": toJson(if sp.dtMs > 0: 500 / sp.dtMs else: NaN),
      "raw": curve(sp.raw, reference), "processed": curve(sp.processed, reference),
      "processedWith": (if sp.processed.len > 0: sp.filters else: ""),
      "filtersAsked": sp.filters, "filterAux": sp.filterAux, "filtered": sp.filtered,
      "passedBy": sp.passedBy, "filterNote": sp.filterNote,
      "filterProblem": sp.filterProblem, "response": gains(sp.responseHz, sp.response),
      "problem": sp.problem},
    "filterWords": w.filterText, "cursor": cursor,
    "explain": explainSpectrumWindow(w, units)}

proc vendorJson(v: VendorShown): JsonNode =
  ## The blocks the vendor maps decode, each under its map; the fields by name
  ## with their values.
  result = newJArray()
  for b in v.blocks:
    var fields = newJArray()
    for f in b.fields:
      fields.add %*{"name": f.name, "value": f.value, "unit": f.unit, "label": f.label,
        "flags": f.flags}
    result.add %*{"map": b.map, "mapFile": b.mapFile, "block": b.name, "fields": fields}

proc headersJson(state: AppState; fe: Frontend; limit: int): JsonNode =
  ## The Headers window: its saved options (with what each does, and the command
  ## that sets it), what it has on screen (what its
  ## reader reads), the traces its Trace tab is about and what was read of
  ## them, and the facts its Summary gives of the file the plot shows (read
  ## with the file: nothing is read here).
  let view = state.settings.headers
  template ins: untyped = state.inspection
  result = %*{"tab": $view.tab, "traceTab": $view.traceTab,
    "followPointer": view.followPointer, "asDisplayed": view.asDisplayed,
    "columns": toJson(view.columns), "tableFields": toJson(view.tableFields),
    "tableScope": $view.tableScope, "onScreen": toJson(ins.parts)}
  var options = newJArray()
  for o in view.headersDocs: options.add optionJson(o)
  result["options"] = options
  var answered = newJArray()
  let statuses = state.surveyStatuses(ins.answer.traces)
  for i in 0 ..< min(ins.answer.traces.len, limit):
    let d = ins.answer.traces[i]
    answered.add %*{"trace": d.id, "file": d.file, "index": d.trace, "fields": d.rows.len,
      "samples": d.samples.len, "samplesLeftOut": d.cut, "asDisplayed": d.displayed,
      "joined": toJson(d.joined), "survey": $statuses[i], "problem": d.problem,
          "vendor": vendorJson(d.vendor)}
  result["trace"] = %*{"chosenBy": $ins.chosen.by, "traces": clipped(ins.chosen.traces, limit),
    "total": ins.chosen.total, "reading": ins.waiting, "read": answered}
  result["notAnswering"] = %state.headersWait.words # "" while its reader answers
  template tab: untyped = ins.answer.table
  var rows = newJArray()
  for r in 0 ..< min(tab.rowTraces.len, limit):
    rows.add %*{"row": tab.first + r, "index": tab.rowTraces[r], "values": toJson(tab.values[r])}
  result["table"] = %*{"asked": toJson(ins.table), "file": tab.path, "view": toJson(tab.view),
    "count": tab.count, "traces": tab.traces.len, "rows": rows,
    "graphBuckets": tab.graphMin.len, "problems": toJson(tab.problems),
    "fields": tab.catalogue.len}
  let k = state.findPanel(MainPanel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0:
    result["file"] = newJNull()
  else:
    let s = state.sessions[i]
    let g = state.panels[k].layers[0].source.gather
    let wanted = if ins.table.scope == tsFile: 0 ..< s.len
                 elif g in 0 ..< s.gathers.len: s.gathers[g].traces
                 else: 0 .. -1
    if fe.plotWasDrawn("table.explain") and ipTable in ins.parts and tab.hasGraphFor(ins.table) and
        tab.isAnswerOf(s.path, int(s.id), wanted, ins.table):
      result["table"]["explain"] = %explainHeaderGraph(ins.table, tab.catalogue)
    template facts: untyped = s.facts
    var f = %*{"id": int(s.id), "summary": toJson(facts.summary),
      "coordinateUnits": $unitOf(s.crs.units), "crs": s.crs.text.substr(0, 4095),
      "textualHeader": facts.textEncoding, "extendedTextualHeaders": facts.extendedText.len,
      "fileHeaderFields": facts.rows.len, "channelSets": facts.channelSets.len,
      "problems": toJson(facts.problems)}
    f.noteSession(s)
    let j = state.joinedOf(s.id)
    if j >= 0:
      let joined = state.joins[j]
      var files = newJArray()
      for jf in joined.files: files.add newJString(jf.path)
      f["join"] = %*{"files": files, "units": toJson(joined.units),
        "matched": joined.plan.matched, "seismic": joined.plan.seismic,
        "changed": joined.plan.changes}
    result["file"] = f

proc missingGridsJson(state: AppState): JsonNode =
  result = newJArray()
  for grid in state.surveyMissingGrids:
    result.add %*{"name": grid.name, "url": grid.url}

proc projectSettingsJson(state: AppState): JsonNode =
  ## The project's own settings an agent can set, under the names the commands' fields have:
  ## `crsCode` (`project crs`), `qcLimits` (`qc limits`: each part as in effect, and whether
  ## the project stores it), `vibProfile`, `vibWeights`, `sensors` (a `sensor` row each:
  ## `sensorComponent`, `sensorValue`, `sensorUnit`, the fields that command reads) and
  ## the output's `namePatterns`, `textHeaders` and `binaryHeaders` (`name pattern`, `output
  ## text`, `output binary`: the items, the one chosen, and whether the project stores them).
  let d = state.project.doc
  let crs = state.mapCrs
  var sensors = newJArray()
  for row in d.sensors:
    sensors.add %*{"sensorComponent": int(row.component), "sensorValue": row.value,
      "sensorUnit": $row.unit}
  result = %*{"crsCode": (if crs.isSome: crs.get.code else: ""),
    "crsName": (if crs.isSome: crs.get.name else: ""),
    "qcLimits": {"amplitudeStored": d.qcLimits.hasAmplitude,
      "qcAmplitude": toJson(state.amplitudeInEffect),
      "noiseStored": d.qcLimits.hasNoise, "qcNoise": toJson(state.noiseInEffect),
      "toleranceStored": d.qcLimits.hasPositionTolerance,
      "qcPositionTolerance": state.positionToleranceSetting},
    "vibProfile": (if d.hasVibProfile: toJson(d.vibProfile) else: newJNull()),
    "vibWeights": toJson(d.vibJobWeights), "sensors": sensors,
    "namePatterns": {"stored": d.hasOutputPatterns, "chosen": d.outputPattern,
      "items": toJson(d.outputPatterns)},
    "textHeaders": {"stored": d.hasOutputTexts, "chosen": d.outputText,
      "items": toJson(d.outputTexts)},
    "binaryHeaders": {"stored": d.hasOutputBinaries, "chosen": d.outputBinary,
      "items": toJson(d.outputBinaries)}}

proc projectJson(state: AppState; limit: int): JsonNode =
  ## The `project` part: the project open (`open` false for none), its data
  ## folders, its survey and where it stands, and its own settings (`projectSettingsJson`).
  let p = state.project
  var earlier = newJArray() # of the file the plot shows: other files once at its path
  let shown = state.shownFile(state.findPanel(MainPanel))
  if shown >= 0:
    for c in state.earlierOf(state.sessions[shown].path):
      earlier.add %*{"key": c.doc, "kept": keptWords(c.edits), "traces": c.traces,
        "opened": $c.opened, "unconfirmed": c.unconfirmed}
  if not state.inProject:
    let crs = state.mapCrs
    return %*{"open": false, "opening": state.projectOpening, "earlierOutputs": earlier,
      "crsCode": (if crs.isSome: crs.get.code else: ""),
      "crsName": (if crs.isSome: crs.get.name else: "")}
  var folders = newJArray()
  for i, d in p.doc.data:
    let look = if i < p.folders.len: p.folders[i] else: PlaceLook()
    folders.add %*{"name": d.displayName, "path": d.path, "absolute": d.absolute,
      "state": $look.state, "foundAt": look.path}
  var files = newJArray()
  for i, c in p.doc.survey:
    let o = if i < p.originals.len: p.originals[i] else: OriginalLook()
    files.add %*{"copy": c.copy, "kind": $c.kind, "original": c.original.absolute,
      "state": $o.state, "foundAt": o.path, "size": c.size}
  result = %*{"open": true, "path": p.dir, "name": p.doc.name, "readOnly": p.readOnly,
    "whyReadOnly": p.whyReadOnly, "version": p.doc.version, "dataFolders": folders,
    "survey": {"files": files, "state": $p.survey, "note": p.surveyNote,
      "updateOffered": p.offer, "options": toJson(p.doc.options), "units": toJson(p.doc.units),
      "sources": p.doc.store.sources, "receivers": p.doc.store.receivers,
      "relations": p.doc.store.relations, "receiverRelations": p.doc.store.receiverRelations,
      "relationsSplit": p.doc.store.splitKnown,
      "storeBytes": p.doc.store.bytes,
      "restoreMs": p.restoreMs, "missingGrids": state.missingGridsJson},
    "displayPresets": (if p.doc.hasPresets: p.doc.displayPresets.len else: -1),
    "filters": p.doc.hasProcessing, "opening": state.projectOpening,
    "earlierOutputs": earlier, "gridFolders": state.gridFolders}
  let settings = state.projectSettingsJson
  for k, v in settings.pairs: result[k] = v

proc vendorMapsJson(state: AppState): JsonNode =
  ## The `vendorMaps` part: the folders maps are loaded from, in order of
  ## preference, the maps loaded, and what went wrong with a map.
  let load = state.vendorLoad
  var folders = newJArray()
  for f in load.folders:
    folders.add %*{"path": f.dir, "from": $f.origin, "exists": f.there, "maps": f.loaded}
  var maps = newJArray()
  for m in load.maps:
    maps.add %*{"name": m.name, "file": m.file, "folder": m.folder, "from": $m.origin,
      "appliesTo": m.appliesTo}
  var problems = newJArray()
  for p in load.problems:
    problems.add %*{"file": p.file, "problem": p.text, "loaded": p.loaded}
  %*{"choice": state.vendorChoice.choiceWords, "folders": folders, "maps": maps,
    "problems": problems, "shadowed": load.shadowed,
    "loads": state.vendorGen}

proc signatureJson(f: SignatureFacts): JsonNode =
  ## What `state.files[]` says of a vibrator controller's signature file decoded in memory.
  let i = f.info
  let stopped = if f.kind == sgDat: (if i.complete: "" else: f.warnings.join(" "))
                elif f.endsInSweep: "the record ends inside the sweep" else: ""
  result = %*{"kind": (if f.kind == sgDat: "dat" else: "vib"),
    "samples": i.samples, "intervalUs": f.choice.intervalUs,
    "intervalAssumed": not f.intervalStated, "complete": i.complete and not f.endsInSweep,
    "stopped": stopped, "decodedAs": f.decodedAs, "traces": newJArray()}
  for t in f.traces: result["traces"].add %*{"name": t.name, "code": int(t.code), "unit": t.unit}
  if f.kind == sgDat:
    result["controller"] = %i.controller
    result["vibrator"] = %i.vibrator
    result["fileNumber"] = %i.fileNumber
    result["trigger"] = %timeText(i.triggerNs)
    result["declared"] = %i.declared
    result["forceChannels"] = %true
    result["swapped"] = %f.choice.swapForces
  else:
    result["controller"] = (if i.serialFrom == sfNone: newJNull() else: %i.controller)
    result["controllerFrom"] = %(case i.serialFrom
      of sfPair: "pair"
      else: "")
    result["fileCounter"] = %i.fileNumber
    result["recordingBegan"] = %timeText(i.triggerNs, 0)
    result["frames"] = %i.samples
    result["trigger"] = %*{"source": (case f.trigger.source
      of trEstimated: "estimated"
      of trGiven: "given"
      else: "none"), "frame": (if f.trigger.frame.isNaN: newJNull() else: %f.trigger.frame),
      "sigmaFrames": (if f.trigger.sigmaFrames.isNaN: newJNull() else: %f.trigger.sigmaFrames),
      "startHz": (if f.trigger.startHz.isNaN: newJNull() else: %f.trigger.startHz),
      "rateHzPerS": (if f.trigger.rateHzPerS.isNaN: newJNull() else: %f.trigger.rateHzPerS),
      "crossings": f.trigger.crossings}
    result["timeZero"] = %f.trigger.timeZero
    result["primarySet"] = %"B"
    result["pair"] = if f.pair.len > 0: %f.pair else: newJNull()

proc propertiesJson(state: AppState): JsonNode =
  ## The properties of the file the Seismic window shows, as its Headers
  ## window's Summary gives them (sections of lines: what it is, how it was
  ## opened, its coordinates, the record shown), with the options it opens
  ## with and what its open did, as values; null when no file is shown.
  let k = state.findPanel(MainPanel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0: return newJNull()
  let s = state.sessions[i]
  let gather = state.panels[k].layers[0].source.gather
  var sections = newJArray()
  var section: JsonNode = nil
  for l in summaryLines(s, gather, state.joins, state.unitChoices):
    if l.heading:
      section = %*{"title": l.label, "lines": newJArray()}
      sections.add section
    elif section != nil:
      section["lines"].add %*{"label": l.label, "value": l.value}
  result = %*{"file": int(s.id), "sections": sections,
    "openChoice": toJson(state.openChoiceOf(s.diskPath)), "opened": toJson(s.facts.opened)}
  result.noteSession(s)

proc generateJson(fe: Frontend): JsonNode =
  ## The drawn Generate previews.
  result = newJObject()
  if fe.generateExplain == nil: return
  let preview = fe.generateExplain()
  for (key, text) in [("signal", preview.signal), ("spectrum", preview.spectrum)]:
    if text.len > 0: result[key] = %*{"explain": text}

proc referencesJson(state: AppState; fe: Frontend): JsonNode =
  ## The open reference windows and the plots each drew.
  result = newJArray()
  for i in 0..<state.refViews.len:
    template w: untyped = state.refViews[i]
    var view = %*{"id": w.id, "name": w.name}
    if not w.gone and not w.waiting and (w.ys.len > 0 or w.note.len == 0):
      let facts = refViewFacts(w)
      let mark = "reference.view " & $w.id & "."
      for (key, kind) in [("signal", pkReferenceSignal), ("spectrum", pkReferenceSpectrum)]:
        if fe.plotWasDrawn(mark & key):
          view[key] = %*{"explain": explain(kind, facts)}
    result.add view

proc slotJson(slot: CompareSlot): JsonNode =
  ## One compare slot: what it holds, not every sample.
  %*{"filled": slot.filled, "waiting": slot.waiting, "problem": slot.problem,
    "file": slot.fileName, "path": slot.path, "trace": slot.trace,
    "record": slot.recordText, "channel": slot.channelText, "station": slot.stationText,
    "dtMs": toJson(slot.dtMs), "t0Ms": toJson(slot.t0Ms), "fromMs": toJson(slot.fromMs),
    "toMs": toJson(slot.toMs), "samples": slot.samples.len, "reversed": slot.reversed,
    "filtered": slot.filtered,
    "filter": slot.filterWords, "shift": slot.shiftWords}

proc compareJson(state: AppState; fe: Frontend): JsonNode =
  ## Both slots, the correlation table, and what the drawn panes tell you.
  let p {.cursor.} = state.comparePicture
  let t {.cursor.} = p.table
  result = %*{"open": state.compareOpen, "slotA": slotJson(state.compareA),
    "slotB": slotJson(state.compareB), "chipA": state.compareChip(cwA),
    "chipB": state.compareChip(cwB),
    "table": {"available": t.available, "peak": toJson(t.peak), "shiftMs": toJson(t.shiftMs),
      "polarity": t.polarity, "whyNot": t.whyNot, "match": toJson(t.match.match),
      "matchShiftMs": toJson(t.match.shiftMs), "rotationDeg": toJson(t.match.rotationDeg),
      "words": t.matchWords},
    "refusal": p.refusal, "align": p.alignNote, "sameGrid": p.sameGrid,
    "options": toJson(state.compareOptions)}
  if state.compareOpen:
    let facts = state.compareFacts
    for (key, kind) in [("signal", pkCompareSignal), ("spectrum", pkCompareSpectrum),
        ("phase", pkComparePhase), ("correlation", pkCompareCorrelation)]:
      if fe.plotWasDrawn("compare." & key & ".data"):
        result[key] = %*{"explain": explain(kind, facts)}

proc reportOf(state: AppState; fe: Frontend; arguments: string; counts: JsonNode): string =
  ## The `state` tool's answer, with `counts` the `jobCounts` part when it was read
  ## (nil: it was not).
  var n: JsonNode
  let why = args(arguments, n)
  if why.len > 0: return refused([why])
  var problems: seq[string]
  var wanted: HashSet[string]
  let parts = n.getOrDefault("parts")
  if parts == nil:
    for p in StateParts: wanted.incl p
  elif parts.kind != JArray:
    problems.add "parts: an array of " & StateParts.join(", ")
  else:
    for p in parts.elems:
      if p.kind != JString or p.str notin StateParts:
        problems.add "parts: each is one of " & StateParts.join(", ")
      else: wanted.incl p.str
  let count = intArg(n, "messages", DefaultMessages, 0, MaxMessages, problems)
  let since = intArg(n, "since", 0, 0, int.high, problems)
  let limit = intArg(n, "limit", DefaultListed, 1, MaxListed, problems)
  var table = TableAsk(panel: intArg(n, "panel", 1, 1, int.high, problems),
    page: Page(offset: intArg(n, "offset", 0, 0, int.high, problems),
      limit: intArg(n, "rows", DefaultRows, 1, MaxRows, problems)))
  let only = n.getOrDefault("only")
  if only != nil:
    if only.kind != JString or (only.str notin PickRows and only.str notin GeometryRows):
      problems.add "only: one of " & PickRows.join(", ") & " (picks) or " &
        GeometryRows.join(", ") & " (geometry)"
    else: table.only = only.str
  if table.only.len > 0 and parts == nil:
    problems.add "only: name the part it is for in `parts` (picks or geometry)"
  if table.only.len > 0:
    if parts != nil and "picks" in wanted and table.only notin PickRows:
      problems.add "only \"" & table.only & "\" is not for picks: " & PickRows.join(", ")
    if parts != nil and "geometry" in wanted and table.only notin GeometryRows:
      problems.add "only \"" & table.only & "\" is not for geometry: " &
        GeometryRows.join(", ")
  var tables = 0 # the table parts named
  if parts != nil:
    for p in TableParts:
      if p in wanted: inc tables
  if tables == 0 and (n.hasKey("rows") or n.hasKey("offset")):
    problems.add "rows, offset: name the table part they page in `parts` (" &
      TableParts.join(", ") & ")"
  if tables > 1 and table.page.offset > 0:
    problems.add "offset: name one table part in `parts`: one table's `next` is not " &
      "another's offset"
  let countArg = n.getOrDefault("jobCounts")
  discard countAskOf(countArg, problems)
  if countArg != nil and (parts == nil or "jobCounts" notin wanted):
    problems.add "jobCounts: name the part it is for in `parts`"
  for key, _ in n.pairs:
    if key notin ["parts", "messages", "since", "limit", "panel", "offset", "rows", "only",
        "jobCounts"]:
      problems.add "no argument " & escapeJson(key.substr(0, 79))
  if problems.len > 0: return refused(problems)
  var r = newJObject()
  if "fileList" in wanted: r["fileList"] = state.fileListJson(limit)
  if "files" in wanted:
    var files = newJArray()
    for s in state.sessions:
      var f = %*{"id": int(s.id), "name": s.name, "traces": s.len,
        "firstTrace": s.base, "gathers": s.gathers.len}
      f.noteSession(s)
      if s.isSignature: f["signature"] = signatureJson(s.signature)
      files.add f
    r["files"] = files
  if "panels" in wanted:
    var panels = newJArray()
    for k in 0 ..< state.panels.len:
      # the Aux window's panel is listed while the window is open
      if state.panels[k].role != prAux or state.auxOpen:
        panels.add state.panelJson(k, fe, limit)
    r["panels"] = panels
  if "selection" in wanted:
    var selected: seq[int]
    for t in state.selection.selected: selected.add t
    selected.sort()
    r["selection"] = %*{"hover": state.selection.hover, "anchor": state.selection.anchor,
      "count": selected.len, "selected": clipped(selected, limit)}
  if "jobs" in wanted:
    var jobs = newJArray()
    for j in state.jobs.list:
      jobs.add %*{"id": int(j.id), "title": j.spec.title, "lane": $j.spec.lane,
        "state": $j.state, "done": j.progress.done, "total": j.progress.total,
        "phase": j.progress.phase, "error": j.error, "cancellable": j.spec.cancellable}
    r["jobs"] = jobs
  if "messages" in wanted:
    var messages = newJArray()
    let log = state.log
    let first = max(log.nextSerial - log.len, max(since, log.nextSerial - count))
    for e in log.since(first):
      messages.add %*{"serial": e.serial, "time": e.stamp, "severity": $e.severity,
        "source": e.source,
        "text": e.text, "where": e.loc.where}
    r["messages"] = messages
  if "program" in wanted:
    var working = ""
    try:
      working = getCurrentDir()
    except OSError:
      discard
    var versions = newJObject()
    for l in aboutLines(): versions[l.name] = %l.version
    r["program"] = %*{"folder": getAppDir(), "workingFolder": working,
      "theme": state.settings.theme,
      "agentLevel": agentLevelWord(state.agentLevel),
      "themes": state.themeNames, "versions": versions,
      "author": ProgramAuthor, "email": AuthorEmail, "copyright": CopyrightLine}
    if parts == nil:
      r["program"]["shortcutCount"] = %shortcutRows().len
      r["program"]["notes"] = %*["shortcuts are not listed unless `program` is named in `parts`"]
    else:
      var shortcuts = newJArray()
      for row in shortcutRows():
        shortcuts.add %*{"group": $row.group, "keys": row.keys, "what": row.what,
          "mouse": row.gesture == gsMouse}
      r["program"]["shortcuts"] = shortcuts
  if "agent" in wanted: r["agent"] = state.agentJson()
  if "map" in wanted: r["map"] = state.mapJson(fe, limit)
  if "survey" in wanted:
    var layers = newJArray()
    for l in state.survey.layers:
      layers.add %*{"id": int(l.id), "origin": $l.origin, "kind": $l.kind, "name": l.name,
        "path": l.path, "sources": l.points[prSource].len,
        "receivers": l.points[prReceiver].len, "counts": {
          "sources": toJson(l.counts[prSource]), "receivers": toJson(l.counts[prReceiver])}}
    r["survey"] = layers
    r["surveyMissingGrids"] = state.missingGridsJson
  if "headers" in wanted: r["headers"] = state.headersJson(fe, limit)
  if "shotLog" in wanted:
    let view = state.settings.shotLog
    var options = newJArray()
    for o in view.shotLogDocs: options.add optionJson(o)
    r["shotLog"] = %*{"followPlot": view.followPlot, "options": options}
  if "componentColours" in wanted:
    var colours = newJObject()
    var options = newJArray()
    const names = ["hydrophone", "vertical", "inline", "crossline"]
    for i, o in state.settings.componentColours.componentColourDocs:
      colours[names[i]] = %o.value
      options.add optionJson(o)
    colours["options"] = options
    r["componentColours"] = colours
  if "properties" in wanted: r["properties"] = state.propertiesJson()
  if "displayPresets" in wanted:
    var list = newJArray()
    for p in state.settings.displayPresets:
      list.add %*{"name": p.name, "display": toJson(p.display)}
    r["displayPresets"] = list
  if "spectra" in wanted:
    var list = newJArray()
    for w in state.spectra: list.add spectrumJson(w, state.settings.units, limit)
    r["spectra"] = list
  if "plots" in wanted:
    var list = newJArray()
    for w in state.plots: list.add plotJson(w, fe, state.settings.units, limit)
    r["plots"] = list
  if "project" in wanted: r["project"] = state.projectJson(limit)
  if "generate" in wanted: r["generate"] = fe.generateJson
  if "references" in wanted: r["references"] = state.referencesJson(fe)
  if "compare" in wanted: r["compare"] = state.compareJson(fe)
  if "vendorMaps" in wanted: r["vendorMaps"] = state.vendorMapsJson
  if parts == nil: table.page.limit = 0 # all parts: the summaries; the rows when named
  if "picks" in wanted: r["picks"] = state.picksPart(table)
  if "geometry" in wanted: r["geometry"] = state.geometryPart(table)
  if "flaggedStations" in wanted:
    r["flaggedStations"] = flaggedStationsPart(state.surveyImportReport, table.page)
  if "traceRules" in wanted: r["traceRules"] = state.traceRulesPart(table.page)
  if "stationMoves" in wanted: r["stationMoves"] = state.stationMovesPart(table.page)
  if "shotLog" in wanted: r["shotLog"]["table"] = state.shotTablePart(table.page)
  if "quality" in wanted:
    r["quality"] = optionsJson(state.qualityDocs)
    r["quality"]["run"] = qualityRun(state.folderRun(frQuality), table.page)
  if "missing" in wanted:
    r["missing"] = optionsJson(state.missingDocs)
    r["missing"]["run"] = missingRun(state.folderRun(frMissing), table.page)
  if "vibratorQc" in wanted:
    r["vibratorQc"] = state.vibratorRun(state.folderRun(frVibrator), table.page)
  if "jobCounts" in wanted:
    r["jobCounts"] =
      if counts != nil: counts
      else: %*{"state": "notAsked", "why": "name jobCounts in `parts` to read a " &
        "page of the project's stored job counts"}
  if "memory" in wanted:
    let m = state.memoryList
    var files = newJArray()
    for i in 0 ..< min(m.records.len, limit):
      let f = m.records[i]
      files.add %*{"name": f.name, "path": f.path, "opened": $f.opened, "kept":
        keptWords(f.edits), "size": f.identity.size, "gone": f.gone, "unreached": f.unreached,
        "looking": f.looking, "notAnswering": f.silent, "key": f.doc}
    let rec = state.recordsStatus
    let page = state.recordsPage
    let c = page.dbCounts
    r["memory"] = %*{"records": {"state": (if state.recordsFile.len == 0: "none"
      else: storeWord(rec.state)), "path": state.recordsFile, "why": rec.why},
      "listed": m.listed, "listing": m.listing, "count": m.records.len,
      "files": files, "problems": m.problems,
      "database": {"counted": page.counted, "looking": page.looking, "why": page.lookWhy,
        "files": c.contents, "withEdits": c.withEdits, "withChoice": c.withTreat,
        "placesSeen": c.sightings, "setApart": c.apart, "jobRows": c.jobRows,
        "bytes": c.bytes, "freeBytes": c.freeBytes, "compacting": page.compacting,
        "plan": {"planned": page.planned, "files": page.plan.len, "keeping": page.plan.countIt(
          it.keepsSomething), "why": page.planWhy}}}
  textResult($r)

proc stateReport*(state: AppState; fe: Frontend; arguments: string): string =
  ## The `state` tool. Its table parts (picks, geometry, flaggedStations, traceRules,
  ## stationMoves, and the folder runs of missing, quality and vibratorQc) give rows, paged,
  ## only when named; the shortcuts list is given only when `program` is named.
  ## `rows` and `offset` are refused when no table part is named, a non-zero `offset` when
  ## more than one is.
  ## Its survey and project parts include missing grid names and URLs.
  ## It includes the Explain text of the plots drawn in the windows. A state that cannot
  ## change sends no read: its `jobCounts` part says it was not asked.
  reportOf(state, fe, arguments, nil)

proc stateReport*(state: var AppState; fe: Frontend; arguments: string): string =
  ## The `state` tool as the agent's calls are answered: a well-formed `jobCounts`
  ## named in `parts` sends its page to the store thread (`jobCountsPart`) and never
  ## waits for it. A call that names no parts sends one summary read of every
  ## receiver row and no rows. The rest is the same as for a state that cannot change.
  var n: JsonNode
  var counts: JsonNode = nil
  if args(arguments, n).len == 0:
    let parts = n.getOrDefault("parts")
    let named = parts != nil and parts.kind == JArray and %"jobCounts" in parts.elems
    let overview = parts == nil and n.getOrDefault("jobCounts") == nil
    if named or overview:
      var problems: seq[string]
      var ask = countAskOf(if named: n.getOrDefault("jobCounts") else: nil, problems)
      if overview:
        ask.rows = crAll
        ask.summaryOnly = true
      if problems.len == 0: counts = state.jobCountsPart(ask)
  reportOf(state, fe, arguments, counts)

# ------------------------------------------------------------- headers --

type
  HeaderCall* = object
    ## A `headers` call (`askTraceHeaders`): answered at once when it is
    ## refused, else once the job that reads the trace has ended
    ## (`headersAnswer`).
    answer*: string ## the tool's answer; "" while the trace is read
    job*: JobId = NoJob ## the job that reads it
    head: JsonNode ## what the answer says besides what the job reads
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
  for g, gather in s.gathers:
    if index in gather.traces: r["gather"] = %g
  result.head = r
  result.what = "trace " & $(index + 1) & " of " & s.name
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
      list.add %*{"block": h.blockName, "field": h.field, "value": $h.value,
        "offset": h.offset, "size": h.size}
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
  ## What `wait` still waits for: the jobs running or waiting, the listing,
  ## the Headers window's reader, each panel whose picture is not complete,
  ## and each write waiting for an answer; none when everything is done.
  for a in state.openAsks:
    result.add "ask " & a.id & ": " & a.words
  for j in state.jobs.active:
    result.add "job \"" & j.spec.title & "\" (" & $j.state & ")"
  if state.fileList.scanning: result.add "the folder's listing"
  if state.inspection.waiting:
    let w = state.headersWait
    result.add "the Headers window's reader" & (if w.kind == wkNone: "" else: ": " & w.words)
  for w in state.spectra:
    if w.waiting: result.add w.title & ": its spectrum"
  if state.compareWaiting: result.add "a compare slot: its copy"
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
