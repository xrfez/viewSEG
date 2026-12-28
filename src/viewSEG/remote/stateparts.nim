## The `state` tool (`remote/tools`): the list of its parts and the report that
## answers a call, as the windows read the application state.

import std/[algorithm, json, math, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
from ../core/headers import UnknownStartText
import ../core/[agentask, agentlevel, comparedocs, crsdocs, explain, firstbreaks, gainlabel,
  gendocs, geometry, geophonefix, join, leapdocs, log, filesdocs, headersdocs, mapdocs, mapunits,
  memorydocs,
  optiondocs,
  outputbinarydocs, outputdocs, outputtextdocs, plotdocs, properties, refdocs, reopendocs,
  reportdocs,
  projectdocs, seismicdocs, settingsdocs,
  shortcuts, slicedocs, spectrogramdocs, spectrumdocs,
  state, traceorder,
  tracerules, treatas, units, versions, vibdocs, vibqcdocs]
from ../core/app/agentoptions import componentColourOptionsOf, headersOptionsOf, noiseOptionsOf
from ../core/app/projectdbs import dbs, openedText, readStatus, shownName
from ../core/app/dbfind import question, taking
from ../core/leapfile import dateText, pathLine
from ../core/qclimits import LimitsKeepCounts, snrLimitOf
from ../core/records/jobcountread import MaxCountPage, crAll
from ../core/records/queries import keepsSomething
from ../core/reportrun import visibleJob
from ../core/shortcutdocs import ShortcutOptions
import protocol, schema, agenttables, reportparts, toolargs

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
      about: "The file list and the Follow the latest file setting.", args: @["limit"]),
    StatePart(name: "reopenOptions",
      about: "The Reopen with options controls and their current values, only when named."),
    StatePart(name: "seismicOptions",
      about: "The Seismic window's controls and their current values, only when named."),
    StatePart(name: "mapOptions",
      about: "The Map window's controls and their current values, only when named."),
    StatePart(name: "spectrumOptions",
      about: "The Spectrum window's controls and their current values, only when named."),
    StatePart(name: "spectrogramOptions",
      about: "Each Spectrogram window's controls and their current values, only when named."),
    StatePart(name: "envelopeOptions",
      about: "Each Envelope window's controls and their current values, only when named."),
    StatePart(name: "correlationOptions",
      about: "Each Correlation window's controls and their current values, only when named."),
    StatePart(name: "fkOptions",
      about: "Each F-K window's controls and their current values, only when named."),
    StatePart(name: "vibratorOptions",
      about: "Each Vibrator analysis window's controls and their current values, only when named."),
    StatePart(name: "vibratorQcOptions",
      about: "The going or last Vibrator QC run and availability of the agent command, " &
        "only when named."),
    StatePart(name: "shotLogOptions",
      about: "The Shot log window's controls and the values the application holds, " &
        "only when named."),
    StatePart(name: "shotColumnsOptions",
      about: "The shot-log import's Columns window controls and the map the import was " &
        "staged with, only when named."),
    StatePart(name: "qualityOptions",
      about: "The Trace quality window's controls and the values the application holds, " &
        "only when named."),
    StatePart(name: "missingOptions",
      about: "The Missing traces window's controls and the values the application holds, " &
        "only when named."),
    StatePart(name: "headersOptions",
      about: "Headers controls and their values, plus saved and default column arrays, " &
        "only when named."),
    StatePart(name: "outputOptions",
      about: "The Output window's controls and the write choices the application holds, " &
        "only when named."),
    StatePart(name: "outputTextOptions",
      about: "The Text header template editor's controls and kept template count, only when " &
        "named. See project.textHeaders.items for the templates."),
    StatePart(name: "outputBinaryOptions",
      about: "The Binary header set editor's controls and kept set count, only when " &
        "named. See project.binaryHeaders.items for the sets."),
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
      about: "The Headers window: its tab, options and what it has on screen. " &
        "When named, trace.edits lists the chosen traces' edit lines.", args: @["limit"]),
    StatePart(name: "memory",
      about: "What is remembered about files, as File memory listed it last, and what " &
        "the records database holds.", args: @["limit"]),
    StatePart(name: "leapSeconds",
      about: "The Leap seconds window's file, Known complete through date and entries."),
    StatePart(name: "spectra",
      about: "The live Spectrum panel and the FFT windows, with their curves.", args: @["limit"]),
    StatePart(name: "displayPresets",
      about: "The named display presets."),
    StatePart(name: "plots",
      about: "The analysis windows (New plot), with their settings and numbers.", args: @["limit"]),
    StatePart(name: "project",
      about: "The open project, its data folders and survey, and the grid folders."),
    StatePart(name: "projectDatabases",
      about: "The last list from Project databases: name, project folder, last opened, " &
        "size with side files, state and the database read error if any, and the list's status."),
    StatePart(name: "properties",
      about: "The properties of the file the Seismic window shows."),
    StatePart(name: "compare",
      about: "The compare window: slots A and B, the correlation table and the Explain texts."),
    StatePart(name: "compareOptions",
      about: "The Compare two traces controls and display settings, only when named."),
    StatePart(name: "settingsOptions",
      about: "The Settings window controls and their current values, only when named."),
    StatePart(name: "projectOptions",
      about: "The current Project controls and the New project rows with empty values " &
        "even when New project is closed. Only when named."),
    StatePart(name: "crsOptions",
      about: "The Choose the coordinate system controls, with empty values even " &
        "when the window is closed. Only when named."),
    StatePart(name: "archive",
      about: "The project's references, the one in use and any archive problems. Only when named."),
    StatePart(name: "referenceOptions",
      about: "The reference archive and Store as reference controls. Only when named."),
    StatePart(name: "generateOptions",
      about: "The Generate a reference controls without draft edits. Only when named."),
    StatePart(name: "sliceOptions",
      about: "The Slice by shot log controls and accepted choices. Only when named."),
    StatePart(name: "leapOptions",
      about: "The Leap seconds controls and reasons for disabled actions. Only when named."),
    StatePart(name: "memoryOptions",
      about: "The File memory controls and reasons for disabled actions. Only when named."),
    StatePart(name: "shortcutsOptions",
      about: "The Keyboard shortcuts filter and group controls. Only when named."),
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
      about: "The first-break picks and stored marks of a panel's record, a row per trace. " &
        "`shotTime` is the trace's start in a continuous record.",
      args: @["panel", "only"], table: true),
    StatePart(name: "geometry",
      about: "The stations, positions and offsets of a panel's record, a row per trace. " &
        "`shotTime` is the trace's start in a continuous record.",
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

proc pictureOf*(state: AppState; k: int; fe: Frontend): string =
  ## Where `panels[k]`'s picture stands: "complete", or what it waits for.
  template p: untyped = state.panels[k]
  template tiles: untyped = state.tiles(k)
  let (waitingFor, waiting) = state.reopening(p.id)
  if waitingFor.len > 0:
    result = if not waiting: "opening its file"
             elif state.brokenOnDisk(waitingFor): "its file cannot be opened until it changes again"
             else: "waiting for its file to stop changing"
  elif p.layers.len == 0 or p.layers[0].source.kind != lsRecord or
      state.shownFile(k) < 0:
    result = "nothing shown"
  elif p.templateWait: result = "waiting for the check of the record against its template"
  elif not p.laidOut: result = "laying out"
  elif p.layout.traces == 0 or p.layout.samples == 0:
    result = "nothing to draw" # the trace filter hides every trace, or none has samples
  elif state.sorting(k): result = "sorting"
  elif not p.pending.isEmpty and (p.pending.gen != p.requestGen or tiles.len == 0 or
      tiles[tiles.high].request != p.pending):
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

proc noteSession*(node: JsonNode; s: Session) =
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

proc geophoneJson(state: AppState; p: Panel): JsonNode =
  ## The low-end choice of `p`. While it is on: whether its samples are restored now, with
  ## what, how many of the traces shown are and how many stay as recorded for each reason,
  ## and why it cannot run (the Seismic options say that while it is off too). Until the
  ## traces shown are known, `runs`, `traces` and `leftAsRecorded` are null.
  result = %*{"on": p.layers[0].processing.geophone.on}
  if p.layers[0].processing.geophone.on:
    let run = state.geophoneRun(p)
    let tally = state.geophoneTally(p, run)
    let counts = tally.counts
    let runs = state.geophoneShown(p).runs and counts[gfRestored] > 0
    result["runs"] = if run.waits: newJNull() else: %runs
    result["lowestHz"] = if run.lowestHz > 0: %run.lowestHz else: newJNull()
    if run.lowestHz > 0:
      result["lowestFrom"] = %(if run.fromReference: "reference" else: "typed")
    result["limitDb"] = %run.limitDb
    if run.waits:
      result["traces"] = newJNull()
      result["leftAsRecorded"] = newJNull()
    else:
      result["traces"] = %(if runs: counts[gfRestored] else: 0)
      var left = newJObject()
      for fit in GeophoneFit:
        if fit != gfRestored and counts[fit] > 0: left[$fit] = %counts[fit]
      result["leftAsRecorded"] = left
    let why = run.why(tally)
    if why.len > 0: result["why"] = %why
    if runs:
      result["words"] = %run.describe
      if p.layers[0].display.firstBreaks:
        result["picks"] = %PickedAsRecorded
      let i = state.findSession(p.layers[0].source.file)
      result["note"] = %run.firstMomentsNote(i >= 0 and
        state.sessions[i].openKind in {okCorrelatedView, okCorrelatedCopy})

proc panelJson(state: AppState; k: int; fe: Frontend; limit: int; rules: TraceRules): JsonNode =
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
    if state.lastTracesKept > 0:
      # what the windows that follow are of while this record has no selection of its own
      let found = state.lastTracesHere(k)
      result["lastTraces"] = %*{"traces": clipped(found.traces.mapIt(it + s.base), limit),
        "missing": found.missing}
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
    let presets {.cursor.} = state.livePresets
    let shown = presets.shownPreset(layer.display)
    result["displayPreset"] = %(if shown >= 0: presets[shown].name else: "")
    result["filter"] = toJson(layer.filter)
    if layer.filter.templateOnly: result["templateWait"] = %p.templateWait
    result["order"] = toJson(layer.order)
    result["reversed"] = %layer.reversed
    result["processing"] = toJson(layer.processing)
    result["filtersReach"] = %($state.filterReach(p))
    let note = layer.processing.filterNote(p.layout)
    if note.len > 0: result["processingNote"] = %note
    result["geophone"] = state.geophoneJson(p)
  result["positionCount"] = %p.shown.len
  result["positions"] = clipped(p.shown, limit)
  # how many each edit list below has before `limit` cuts it; 0 with no file shown
  var killedCount, reversedCount, excludedCount, ruleCount, filterCount = 0
  if i >= 0:
    let s = state.sessions[i]
    let e {.cursor.} = state.editsAt(s.path)
    let all = 0 ..< s.len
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
      let shown = shownOwnAt(rules, s, e, f.trace).filter
      own.add %*{"trace": f.trace, "place": $shown.place, "words": filterWords(shown),
        "band": $f.filter.spec.band, "dc": $f.filter.spec.dc,
        "f1": f.filter.spec.f1, "f2": f.filter.spec.f2, "f3": f.filter.spec.f3,
        "f4": f.filter.spec.f4}
    result["ownFilters"] = own
    result["allReversed"] = %e.allReversed
    result["canUndoEdit"] = %e.canUndo
    result["canRedoEdit"] = %e.canRedo
    result["undo"] = %e.undoText
    result["redo"] = %e.redoText
    let r = state.remembering(s.path)
    result["remembered"] = %*{"state": recordWord(r.state),
      "identityKnown": r.state notin {rsReading, rsSession},
      "confirmed": r.state == rsConfirmed, "content": r.content,
      "checking": state.editsChecking(s.path),
      "checkingWords": state.checkingWords(s.path)}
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
  template l: untyped = state.fileList
  result = %*{"title": l.title, "folder": l.folder, "scanning": l.scanning,
    "chosen": l.chosen, "subfolders": l.recursive, "capped": l.capped,
    "looked": l.looked, "count": l.entries.len, "others": l.others,
    "unreadable": l.unreadable, "failed": l.failed, "error": l.error}
  var entries = newJArray()
  for i in 0 ..< min(l.entries.len, limit):
    template e: untyped = l.entries[i]
    var row = %*{"name": e.name, "path": e.path, "kind": $e.kind, "size": e.size,
      "status": $e.status, "new": e.isNew, "folder": e.folder}
    if e.kind in SignatureFileKinds: row["sweep"] = sweepJson(state, e)
    if e.kind.isSeismic: row["treated"] = treatedJson(e)
    entries.add row
  result["entries"] = entries
  result["signatureFiles"] = %state.settings.files.listSignatureFiles
  result["followLatest"] = %state.settings.files.followLatest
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

proc reopenOptionsJson(state: AppState; fe: Frontend): JsonNode =
  optionsJson(if fe.reopenOptions != nil: fe.reopenOptions() else: state.reopenDocs)

proc mapJson(state: AppState; fe: Frontend; limit: int): JsonNode =
  ## The map: its view, its layers (each role of each survey layer, shown or
  ## hidden, with its points), the points selected and hovered.
  let m = state.map
  let hiddenGroups = state.settings.map.hiddenGroups
  var groups = newJArray()
  for g in hiddenGroups: groups.add %($g)
  result = %*{"view": toJson(m.view), "canGoBack": m.back.len > 0,
    "highlightShown": m.shown(HighlightKey), "groupsHidden": groups,
    "marks": {"mapLayer": toJson(MarksKey), "size": m.scaleOf(MarksKey)}}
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
  let map = state.settings.map
  var spread = toJson(map.spreadTemplate)
  spread["shown"] = %map.templateBox
  if map.templateBox:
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
  let layer = if map.foldDifference: flDifference
              elif map.foldActual: flActual
              elif map.foldLayer: flPreplot
              else: flOff
  result["fold"] = %*{"layer": $layer, "stored": map.foldStored,
    "along": state.project.doc.foldAlong, "across": state.project.doc.foldAcross,
    "offsets": map.foldOffsets, "offsetClass": map.foldOffsetClass,
    "sectors": map.foldSectors, "sector": map.foldSector}
  # The kind uses the same spelling as the map options command.
  result["colourBy"] = %*{"kind": $map.colourBy, "side": $MapColourSide(map.colourSide),
    "component": $MapColourComponent(map.colourComponent + 1)}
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
  # what the numbers are of (`r.pick`), never the traces `waiting` says are worked out
  result = %*{"id": w.id, "title": w.title, "view": $w.view, "frozen": w.frozen,
    "params": toJson(w.params), "traces": clipped(r.pick.traces, limit),
    "reference": w.reference,
    "filters": r.pick.filters, "waiting": w.waiting, "cursor": toJson(w.cursor),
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
  if r.pick.sweep.given:
    # which sweep a signature file's window is of (null: the file does not give it)
    let i = r.pick.sweep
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
      limits.add %*{"limit": row.limit.measureName, "measured": toJson(row.measured),
        "bound": toJson(row.bound), "unit": row.limit.measureUnit,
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
      planRows.add %*{"limit": row.limit.measureName, "measured": toJson(row.measured),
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
    "display": toJson(w.display), "of": $sp.pick.chosen, "file": sp.pick.file,
    "record": sp.pick.record, "traces": clipped(sp.pick.traces, limit),
    "traceCount": sp.pick.traces.len, "filters": sp.pick.filters,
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

proc vendorJson*(v: VendorShown): JsonNode =
  ## The blocks the vendor maps decode, each under its map; the fields by name
  ## with their values.
  result = newJArray()
  for b in v.blocks:
    var fields = newJArray()
    for f in b.fields:
      fields.add %*{"name": f.name, "value": f.value, "unit": f.unit, "label": f.label,
        "flags": f.flags}
    result.add %*{"map": b.map, "mapFile": b.mapFile, "block": b.name, "fields": fields}

proc headersJson(state: AppState; fe: Frontend; limit: int; overview: bool): JsonNode =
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
  for o in state.headersDocs(overview): options.add optionJson(o)
  result["options"] = options
  var answered = newJArray()
  let statuses = state.surveyStatuses(ins.answer.traces)
  for i in 0 ..< min(ins.answer.traces.len, limit):
    let d = ins.answer.traces[i]
    var detail = %*{"trace": d.id, "file": d.file, "index": d.trace, "fields": d.rows.len,
      "samples": d.samples.len, "samplesLeftOut": d.cut, "asDisplayed": d.displayed,
      "joined": toJson(d.joined), "survey": $statuses[i], "problem": d.problem,
      "vendor": vendorJson(d.vendor)}
    if d.startUnknown:
      detail["startTime"] = %UnknownStartText
    answered.add detail
  result["trace"] = %*{"chosenBy": $ins.chosen.by, "traces": clipped(ins.chosen.traces, limit),
    "total": ins.chosen.total, "reading": ins.waiting, "read": answered}
  if not overview:
    var edits = newJArray()
    for i in 0..<min(ins.chosen.traces.len, limit):
      edits.add state.traceEditsJson(ins.chosen.traces[i])
    result["trace"]["edits"] = edits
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
  ## the project stores it), `vibProfile`, `vibWeights` (in effect;
  ## `vibWeightsStored`: the document holds some),
  ## `sensors` (in effect, a `sensor` row each: `sensorComponent` and, when typed,
  ## `sensorValue` with `sensorUnit`, `sensorNaturalHz` and `sensorDamping`, the fields that
  ## command reads; `sensorsStored`: the document holds some) and
  ## the output's `namePatterns`, `textHeaders` and `binaryHeaders` (`name pattern`, `output
  ## text`, `output binary`: `chosen` and `items` from the catalog in effect, `stored` from
  ## the document).
  let d = state.project.doc
  let crs = state.mapCrs
  var sensors = newJArray()
  for row in state.sensors:
    var one = %*{"sensorComponent": int(row.component)}
    if row.value != 0:
      one["sensorValue"] = %row.value
      one["sensorUnit"] = %($row.unit)
    if row.naturalHz != 0: one["sensorNaturalHz"] = %row.naturalHz
    if row.damping != 0: one["sensorDamping"] = %row.damping
    sensors.add one
  result = %*{"crsCode": (if crs.isSome: crs.get.code else: ""),
    "crsName": (if crs.isSome: crs.get.name else: ""),
    "qcLimits": {"amplitudeStored": d.qcLimits.hasAmplitude,
      "qcAmplitude": toJson(state.amplitudeInEffect),
      "noiseStored": d.qcLimits.hasNoise, "qcNoise": toJson(state.noiseInEffect),
      "toleranceStored": d.qcLimits.hasPositionTolerance,
      "qcPositionTolerance": state.positionToleranceSetting,
      "snrStored": d.qcLimits.minSnrDb.isSome,
      "qcMinSnrDb": toJson(snrLimitOf(state.inProject, d.qcLimits))},
    "vibProfile": (if d.hasVibProfile: toJson(d.vibProfile) else: newJNull()),
    "vibWeights": toJson(state.vibWeightsInEffect),
    "vibWeightsStored": toJson(d.vibJobWeights) != toJson(VibJobWeights()),
    "sensors": sensors, "sensorsStored": d.sensors.len > 0,
    "namePatterns": {"stored": d.hasOutputPatterns, "chosen": state.outputPatternInEffect,
      "items": toJson(state.outputPatternsInEffect)},
    "textHeaders": {"stored": d.hasOutputTexts, "chosen": state.outputTextInEffect,
      "items": toJson(state.outputTextsInEffect)},
    "binaryHeaders": {"stored": d.hasOutputBinaries, "chosen": state.outputBinaryInEffect,
      "items": toJson(state.outputBinariesInEffect)}}

proc projectJson(state: AppState; limit: int): JsonNode =
  ## The `project` part: the project open (`open` false for none), its data
  ## folders, its survey and where it stands, and its own settings (`projectSettingsJson`).
  let p = state.project
  var earlier = newJArray() # of the file the plot shows: other files once at its path
  let shown = state.shownFile(state.findPanel(MainPanel))
  if shown >= 0:
    for c in state.earlierOf(state.sessions[shown].path):
      earlier.add %*{"key": c.doc, "kept": keptWords(c.edits, c.marks), "marks": c.marks,
        "traces": c.traces,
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
    files.add %*{"name": c.original.displayName, "kind": $c.kind, "original": c.original.absolute,
      "state": $o.state, "foundAt": o.path, "size": c.size}
  var unheld = newJArray()
  for c in p.doc.unheld:
    unheld.add %*{"name": c.original.displayName, "kind": $c.kind,
      "original": c.original.absolute, "path": c.original.path, "state": SurveyNotImported}
  result = %*{"open": true, "path": p.dir, "name": p.doc.name,
    "version": p.doc.version, "dataFolders": folders,
    "survey": {"files": files, "unheld": unheld, "state": $p.survey,
      "notice": state.surveyNotice, "note": p.surveyNote,
      "updateOffered": p.offer, "options": toJson(p.doc.options), "units": toJson(p.doc.units),
      "sources": p.doc.store.sources, "receivers": p.doc.store.receivers,
      "relations": p.doc.store.relations, "receiverRelations": p.doc.store.receiverRelations,
      "relationsSplit": p.doc.store.splitKnown,
      "storeBytes": p.doc.store.bytes,
      "restoreMs": p.restoreMs, "missingGrids": state.missingGridsJson},
    "displayPresets": p.doc.displayPresets.len,
    "opening": state.projectOpening,
    "recordsQuestion": state.dbFind.question, "recordsTaking": state.dbFind.taking,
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

type
  ArchiveRowKind = enum
    arkStored = "stored"
    arkGenerated = "generated"
    arkFromRecord = "from record"

proc archiveJson(state: AppState): JsonNode =
  ## Lists the project's last archive read. For an unusable index, `why` repeats the
  ## first problem shown in References, before any warnings about unlisted files.
  let entries = newJArray()
  var problems = newJArray()
  var why = ""
  if not state.inProject:
    why = "No project is open."
  elif not state.referencesLoaded:
    why = "The reference archive has not been read yet."
  else:
    problems = %state.references.problems
    let chosen = state.chosenReference
    for e in state.references.entries:
      let kind = if e.origin.generated: arkGenerated
        elif e.isPilot: arkFromRecord
        else: arkStored
      entries.add %*{"id": e.id, "name": e.name, "kind": $kind, "samples": e.samples,
        "intervalUs": e.intervalUs, "inUse": e.id == chosen, "missing": e.missing,
        "blocked": e.blocked}
    if state.references.damaged or state.references.newer or state.references.unreadable:
      why = state.references.problems[0]
    elif entries.len == 0:
      why = "The project has no references."
  result = %*{"entries": entries, "problems": problems, "why": why}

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

proc slotJson(state: AppState; slot: CompareSlot): JsonNode =
  ## One compare slot: what it holds, not every sample.
  result = %*{"filled": slot.filled, "waiting": slot.waiting, "problem": slot.problem,
    "file": slot.fileName, "path": slot.path, "trace": slot.trace,
    "record": slot.recordText, "channel": slot.channelText, "station": slot.stationText,
    "dtMs": toJson(slot.dtMs), "t0Ms": toJson(slot.t0Ms), "fromMs": toJson(slot.fromMs),
    "toMs": toJson(slot.toMs), "samples": slot.samples.len, "reversed": slot.reversed,
    "filtered": slot.filtered,
    "filter": slot.filterWords, "shift": slot.shiftWords}
  if slot.path.len > 0 and state.restoredInPlot(slot.path, slot.trace):
    result["note"] = %LowEndNotHere

proc compareJson(state: AppState; fe: Frontend): JsonNode =
  ## Both slots, the correlation table, and what the drawn panes tell you.
  let p {.cursor.} = state.comparePicture
  let t {.cursor.} = p.table
  result = %*{"open": state.compareOpen, "slotA": state.slotJson(state.compareA),
    "slotB": state.slotJson(state.compareB), "chipA": state.compareChip(cwA),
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
  if "fileList" in wanted:
    r["fileList"] = state.fileListJson(limit)
    var options = newJArray()
    for o in state.filesDocs(overview = parts == nil): options.add optionJson(o)
    r["fileList"]["options"] = options
  if parts != nil and "reopenOptions" in wanted:
    r["reopenOptions"] = state.reopenOptionsJson(fe)
  if parts != nil and "seismicOptions" in wanted:
    r["seismicOptions"] = optionsJson(
      if fe.seismicOptions != nil: fe.seismicOptions() else: state.seismicDocs)
  if parts != nil and "mapOptions" in wanted:
    r["mapOptions"] = optionsJson(
      if fe.mapOptions != nil: fe.mapOptions() else: state.mapDocs(MapInputs()))
  if parts != nil and "spectrumOptions" in wanted:
    r["spectrumOptions"] = optionsJson(state.spectrumDocs)
  if parts != nil and "spectrogramOptions" in wanted:
    r["spectrogramOptions"] = optionsJson(state.spectrogramDocs)
  if parts != nil and "envelopeOptions" in wanted:
    r["envelopeOptions"] = optionsJson(state.envelopeDocs)
  if parts != nil and "correlationOptions" in wanted:
    r["correlationOptions"] = optionsJson(state.correlationDocs)
  if parts != nil and "fkOptions" in wanted:
    r["fkOptions"] = optionsJson(state.fkDocs)
  if parts != nil and "vibratorOptions" in wanted:
    r["vibratorOptions"] = optionsJson(state.vibratorDocs)
  if parts != nil and "vibratorQcOptions" in wanted:
    r["vibratorQcOptions"] = optionsJson(state.vibratorQcDocs)
  if parts != nil and "shotLogOptions" in wanted:
    r["shotLogOptions"] = optionsJson(state.shotLogDocs)
  if parts != nil and "shotColumnsOptions" in wanted:
    let offer = state.shotImportMapping
    let columns = optionsJson(columnsDocs(offer, state.jobCounts.writing))
    if offer.open: columns["map"] = toJson(offer.map)
    r["shotColumnsOptions"] = columns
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
    let rules = state.traceRules
    for k in 0 ..< state.panels.len:
      # the Aux window's panel is listed while the window is open
      if state.panels[k].role != prAux or state.auxOpen:
        panels.add state.panelJson(k, fe, limit, rules)
    r["panels"] = panels
  if "selection" in wanted:
    var selected: seq[int]
    for t in state.selection.selected: selected.add t
    selected.sort()
    r["selection"] = %*{"hover": state.selection.hover, "anchor": state.selection.anchor,
      "count": selected.len, "selected": clipped(selected, limit),
      "last": state.lastTracesKept}
  if "jobs" in wanted:
    var jobs = newJArray()
    for job in state.jobs.list:
      let j = state.visibleJob(job)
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
      "idleDraw": state.settings.idleDraw,
      "uiSize": state.settings.uiSize,
      "agentLevel": agentLevelWord(state.agentLevel),
      "started": state.startedAt, "themes": state.themeNames, "versions": versions,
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
  if "headers" in wanted: r["headers"] = state.headersJson(fe, limit, overview = parts == nil)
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
    for p in state.livePresets:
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
  if "projectDatabases" in wanted:
    var databases = newJArray()
    for d in state.projectDbs.dbs:
      databases.add %*{"name": d.shownName, "path": d.folder,
        "lastOpened": openedText(d.lastOpened), "size": bytesText(d.size),
        "state": $d.place, "why": d.why, "fromRecent": d.fromRecent}
    r["projectDatabases"] = %*{"status": state.projectDbs.readStatus, "databases": databases}
  if "generate" in wanted: r["generate"] = fe.generateJson
  if "references" in wanted: r["references"] = state.referencesJson(fe)
  if "compare" in wanted: r["compare"] = state.compareJson(fe)
  if parts != nil and "compareOptions" in wanted:
    let part = optionsJson(state.compareDocs)
    part["compareShow"] = toJson(state.compareOptions)
    r["compareOptions"] = part
  if parts != nil and "settingsOptions" in wanted:
    let options = newJArray()
    for row in state.settings.settingsRows(state.agentLevel): options.add optionJson(row)
    r["settingsOptions"] = %*{"options": options,
      "noiseOptions": toJson(state.settings.noise.noiseOptionsOf)}
  if parts != nil and "projectOptions" in wanted:
    let options = newJArray()
    for row in state.projectRows: options.add optionJson(row)
    r["projectOptions"] = %*{"options": options}
  if parts != nil and "crsOptions" in wanted:
    let options = newJArray()
    for row in state.crsRows: options.add optionJson(row)
    r["crsOptions"] = %*{"options": options}
  if parts != nil and "archive" in wanted:
    r["archive"] = state.archiveJson()
  if parts != nil and "referenceOptions" in wanted:
    r["referenceOptions"] = optionsJson(state.referenceDocs)
  if parts != nil and "generateOptions" in wanted:
    r["generateOptions"] = optionsJson(generateDocs(state.refsWritable))
  if parts != nil and "sliceOptions" in wanted:
    r["sliceOptions"] = optionsJson(state.sliceDocs)
  if parts != nil and "leapOptions" in wanted:
    let why = if fe.leapProblem != nil: fe.leapProblem() else: ""
    r["leapOptions"] = optionsJson(leapDocs(state.leapFilePath(), why))
  if parts != nil and "memoryOptions" in wanted:
    r["memoryOptions"] = optionsJson(state.memoryDocs())
  if parts != nil and "shortcutsOptions" in wanted:
    r["shortcutsOptions"] = optionsJson(ShortcutOptions)
  if "vendorMaps" in wanted: r["vendorMaps"] = state.vendorMapsJson
  if parts == nil: table.page.limit = 0 # all parts: the summaries; the rows when named
  if "picks" in wanted: r["picks"] = state.picksPart(table)
  if "geometry" in wanted: r["geometry"] = state.geometryPart(table)
  if "flaggedStations" in wanted:
    r["flaggedStations"] = flaggedStationsPart(state.surveyImportReport, table.page)
  if "traceRules" in wanted: r["traceRules"] = state.traceRulesPart(table.page)
  if "stationMoves" in wanted: r["stationMoves"] = state.stationMovesPart(table.page)
  if "shotLog" in wanted: r["shotLog"]["table"] = state.shotTablePart(table.page)
  if parts != nil and "headersOptions" in wanted:
    let opts = state.settings.headers.headersOptionsOf
    let part = optionsJson(state.headersDocs)
    part["columns"] = toJson(opts.columns)
    part["tableFields"] = toJson(opts.tableFields)
    part["defaultTableFields"] = toJson(@DefaultTableFields)
    r["headersOptions"] = part
  if parts != nil and "outputOptions" in wanted:
    r["outputOptions"] = optionsJson(state.outputDocs)
  if parts != nil and "outputTextOptions" in wanted:
    r["outputTextOptions"] = optionsJson(state.textDocs)
  if parts != nil and "outputBinaryOptions" in wanted:
    r["outputBinaryOptions"] = optionsJson(state.binaryDocs)
  if parts != nil and "qualityOptions" in wanted:
    r["qualityOptions"] = optionsJson(state.qualityDocs)
  if "quality" in wanted:
    r["quality"] = optionsJson(state.qualityDocs(overview = parts == nil))
    r["quality"]["run"] = qualityRun(state, table.page)
  if parts != nil and "missingOptions" in wanted:
    r["missingOptions"] = optionsJson(state.missingDocs)
  if "missing" in wanted:
    r["missing"] = optionsJson(state.missingDocs(overview = parts == nil))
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
        keptWords(f.edits, f.marks), "marks": f.marks, "size": f.identity.size, "gone": f.gone,
            "unreached": f.unreached,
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
        "withMarks": c.withMarks, "marks": c.marks, "placesSeen": c.sightings, "setApart": c.apart,
        "jobRows": c.jobRows,
        "bytes": c.bytes, "freeBytes": c.freeBytes, "compacting": page.compacting,
        "plan": {"planned": page.planned, "files": page.plan.len, "keeping": page.plan.countIt(
          it.keepsSomething), "why": page.planWhy}}}
  if "leapSeconds" in wanted:
    let path = state.leapFilePath()
    let leaps = currentLeapTable()
    var entries = newJArray()
    for i in countdown(leaps.entries.high, 0):
      let entry = leaps.entries[i]
      let date = dateText(LeapDate(year: entry.year, month: entry.month, day: entry.day))
      entries.add %*{"date": date, "gpsMinusUtc": entry.gpsMinusUtc}
    r["leapSeconds"] = %*{"path": pathLine(path),
      "knownCompleteThrough": dateText(leaps.checkedTo), "entries": entries}
  textResult($r)

proc stateReport*(state: AppState; fe: Frontend; arguments: string): string =
  ## The `state` tool. Its table parts (picks, geometry, flaggedStations, traceRules,
  ## stationMoves, and the folder runs of missing, quality and vibratorQc) give rows, paged,
  ## only when named; the shortcuts list is given only when `program` is named.
  ## `rows` and `offset` are refused when no table part is named, a non-zero `offset` when
  ## more than one is.
  ## Its survey and project parts include missing grid names and URLs.
  ## A successful Trace quality folder job is done in `jobs` once `messages` has its end.
  ## File memory includes stored pick counts per file and across the database.
  ## The project counts stored display presets. The displayPresets part lists
  ## the presets in effect, including temporary changes.
  ## Reopen, Seismic, Map, Spectrum, Spectrogram, Envelope, Correlation, F-K,
  ## Vibrator analysis, Vibrator QC, Shot log and its Columns give their controls when the
  ## corresponding part is named: `reopenOptions`, `seismicOptions`, `mapOptions`,
  ## `spectrumOptions`, `spectrogramOptions`, `envelopeOptions`,
  ## `correlationOptions`, `fkOptions`, `vibratorOptions`, `vibratorQcOptions`,
  ## `shotLogOptions` or `shotColumnsOptions`. When a shot log is staged, the latter
  ## gives both the option rows and the complete `map` object to pass as `logMap`.
  ## `qualityOptions`, `missingOptions`, `headersOptions`, `outputOptions`,
  ## `outputTextOptions` and `outputBinaryOptions` give each window's controls when named,
  ## independently of the frontend. `compareOptions` gives the Compare controls and
  ## its `compareShow` object in the form the display command takes, only when named.
  ## `settingsOptions` gives the Settings controls and the command-ready `noiseOptions`.
  ## `projectOptions` gives the current Project controls, followed by the New project rows
  ## with empty values even while New project is closed.
  ## `crsOptions` gives the Choose the coordinate system controls, with empty values even
  ## while that window is closed, only when named.
  ## `archive` lists project references, selection and read problems only when named.
  ## An empty list includes a reason, including when the index is damaged or newer.
  ## `referenceOptions` gives archive and store controls without the window's draft edits.
  ## `sliceOptions` gives Slice by shot log controls without dialog drafts.
  ## `generateOptions` gives the Generate dialog's controls and the availability of its archive.
  ## `headersOptions` includes the saved columns, trace-table fields and default fields as arrays.
  ## `leapSeconds` gives the current table in the window's order.
  ## `leapOptions` includes the open window's Apply refusal and omits draft values.
  ## When named, `memoryOptions` gives the File memory controls and disabled reasons from AppState.
  ## When named, `shortcutsOptions` gives the Keyboard shortcuts controls in draw order.
  ## The Project databases part gives the window's last listing from this session.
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
