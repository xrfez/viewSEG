## Coordinates shot-table follow, incremental sorting and display of selected shot traces, and
## takes back what the shot log and shot table jobs return, and applies the shot log's commands.

import std/[algorithm, importutils, options, sequtils, strutils]
from std/os import extractFilename, splitFile
import ../[agentlevels, appstate, command, filelist, inbox, jobs, log, panels, project,
  recordingkind, selection, session, shotfollowtarget, shotlayout, shotlog, shotlogjobs,
  shotlogstore, shotselect, shotselectjobs, shotsort, survey]
import ../records/[jobqueries, storethread]
import ../app/[shotimport, shottable, surveystate]
from ../reads/files import canonical, gatherOf, shotTableAccess, shownTraces, tableAccess
from ../reads/project import headerNamesOf, headerTooLong
from ../reads/panels import fileQueryOf, followStamp, pointerQuery, seismicTrace, shotTableListed,
  shotTableMap, shotTableView, shotTraceKey, shownGather, signatureQueryOf, tableMap
from ../shotfollow import ShotQuery, ShotMatch
from base import busyJobCounts, holdGeometry, holdRef, ignore, refuseBelowKeep, refuseLook,
  show
from files import showReplacing
from project import dropShotLogs, stopShotTraces
from records import pinHeld
from survey import adoptMapFile, holdShotCalls, projectChanged, shotCallSource

privateAccess(AppState)
privateAccess(ShotLogWork)
privateAccess(ProjectState)

const
  ShotLogNotStored* = "The shot log is shown for this run only and not kept: no project " &
    "is open."
    ## said when a shot log is read with no project open
  ShotLogNotKept* = "The shot log is shown for this run only and not kept: the project's " &
    "database is not open."
    ## said when a shot log is read and the project's database is not open
  ColumnsAsLast* = "Columns set as in the last shot log."
    ## said when an import's columns were completed from the last shot log's map

proc shownId(state: AppState): int =
  ## The id of the file the main panel shows, or 0 when it shows none.
  result = 0
  var k = -1
  for i in 0 ..< state.panels.len:
    if state.panels[i].id == MainPanel:
      k = i
      break
  if k < 0: return
  let i = state.shownFile(k)
  if i < 0: return
  result = int(state.sessions[i].id)

proc followedTrace(state: var AppState): int =
  ## The seismic trace under the pointer, or the last one hovered while the
  ## file on show is unchanged and that trace is still open. -1 when none has
  ## been hovered since this file was shown.
  let shown = state.shownId()
  if shown == 0 or shown != state.followShown:
    state.followTrace = -1
    state.followShown = shown
  let hover = state.selection.hover
  if hover >= 0:
    if state.seismicTrace(hover):
      state.followTrace = hover
      state.followShown = shown
      return hover
    state.followTrace = -1
    return -1
  if state.seismicTrace(state.followTrace): return state.followTrace
  state.followTrace = -1
  -1

proc followAnswer*(state: var AppState): ShotFollowAnswer {.raises: [].} =
  ## The shot of the shot table the plot follows: the trace under the pointer, or the last
  ## one hovered while this file is still on show, then the selected signature, then the
  ## selected open file. Leaving the plot does not jump until the shown file changes,
  ## that file is closed, or another trace is hovered. With no shots in the table, none.
  ## Nothing is moved or scrolled.
  ## No allocation when the pointer, the chosen file and the table are unchanged.
  let table = shotTableView(state)
  if table == nil or table.view.rows.len == 0:
    return ShotFollowAnswer(source: sfNone, match: noMatch(), logId: -1)
  const id = ShotTableLogId
  let logRev = int(table.revision)
  let trace = state.followedTrace()
  var stamp = followStamp(state)
  stamp.hover = trace
  if trace >= 0:
    let i = state.findTrace(trace)
    if i >= 0:
      stamp.hoverSession = int(state.sessions[i].id)
      stamp.hoverKeys = state.sessions[i].keysRevision
    else:
      stamp.hoverSession = -1
      stamp.hoverKeys = 0
  else:
    stamp.hoverSession = -1
    stamp.hoverKeys = 0
  if state.follow.unchanged(id, logRev, stamp.hover, stamp.hoverSession, stamp.hoverKeys,
      stamp.chosenSession, stamp.chosenKeys, stamp.filesRev, stamp.sessions):
    return state.follow.lastAnswer(id)
  let none = noMatch()
  template put(source: ShotFollowSource; matched: ShotMatch): ShotFollowAnswer =
    state.follow.publish(id, logRev, source, matched, stamp.hover, stamp.hoverSession,
      stamp.hoverKeys, stamp.chosenSession, stamp.chosenKeys, stamp.filesRev, stamp.sessions)
  let index = state.follow.indexOf(id)
  if index == nil: return put(sfNone, none)
  var q = ShotQuery()
  if pointerQuery(state, trace, q): return put(sfPointer, matched(index, q))
  if signatureQueryOf(state, q): return put(sfSignature, matched(index, q))
  if fileQueryOf(state, q): return put(sfFile, matched(index, q))
  put(sfNone, none)

proc shotSortStep*(state: AppState; sort: SortBuild; batch: int): bool =
  ## Reads `batch` more rows of the shot table into `sort`, by its own columns
  ## (`shotTableMap`); true once it is done, or when there is no table.
  if state.shotTable.view == nil: return true
  sort.advanceTableSort(state.shotTable.view, state.shotTableMap, batch)

proc showShotTraces(state: var AppState; k: int; found: seq[int]) =
  ## The main panel `k` shows the record that holds the first of survey-wide traces `found`
  ## (ascending); a record on show that holds one of them stays.
  let (shown, gather) = state.shownTraces(k)
  for t in found:
    if shown >= 0 and t in state.sessions[shown] and t - state.sessions[shown].base in gather:
      return
  let i = state.findTrace(found[0])
  let g = if i >= 0: state.sessions[i].gatherOf(found[0] - state.sessions[i].base) else: -1
  if g >= 0:
    if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, g)
    else: state.show(MainPanel, state.sessions[i].id, g)


proc shotTracesFor(state: var AppState; k: int; rows: seq[int]; found: var seq[int];
    removing: bool): string =
  ## The traces (survey-wide, ascending) of the file panel `k` shows that belong to `rows` of
  ## the shot table, in `found`: by look-up in the map of the file against the table,
  ## which a job makes once (`ShotTraceMap`; until it answers `found` stays empty and the
  ## answer is applied then, `applyShotTraces`). Else why there are none, as a sentence.
  let i = state.shownFile(k)
  if i < 0: return "No file is shown, so no trace was chosen."
  let s = state.sessions[i]
  if s.isSignature: return s.name & " is a signature file: it has no shots to choose."
  let e = state.files.find(s.diskPath)
  if e >= 0 and state.files.entries[e].recordingOf == some(rkReceiverContinuous):
    return s.name & " is a continuous receiver gather: its traces are not shots; " &
      "slice it by the shot log first."
  if not state.shotTableListed: return "No shot log is loaded, so no trace was chosen."
  let key = state.shotTraceKey(i)
  if state.stHave and state.stKey == key:
    if state.stMap.unreadable:
      return s.name & " was opened without trace keys, so its traces cannot be told to " &
        "shots; no trace was chosen."
    for t in state.stMap.tracesOfRows(rows): found.add s.base + t
    if found.len == 0 and not removing:
      result = "No trace of " & s.name & " belongs to " &
        (if rows.len == 1: "that shot." else: "those shots.")
  else:
    if state.stHave or (state.stJob != NoJob and state.stKey != key): state.stopShotTraces()
    if state.stJob == NoJob:
      let index = state.follow.indexOf(ShotTableLogId)
      if index == nil: return
      let nRows = shotTableView(state).view.rows.len
      state.stKey = key
      state.stSink = ShotTraceSink()
      state.stJob = state.jobs.submit(traceMapSpec(s.name, s.diskPath),
        traceMapWork(s.filePtr, addr index[], nRows, addr state.stSink[]))
      state.holdRef(state.stJob, state.stSink)
      state.holdRef(state.stJob, index)
    state.stWant = state.shotRows.revision

proc applyShotTraces*(state: var AppState) =
  ## The map of traces is ready: the traces of the rows chosen are selected (those of rows taken
  ## out meanwhile unselected) and shown, when nothing has changed since the click that asked:
  ## the same rows, the same trace selection, the file and the log the map is for. The record
  ## is not changed when the user stepped to another meanwhile.
  let want = state.stWant
  state.stWant = -1
  let removed = state.stRemoved
  state.stRemoved.setLen 0
  if want != state.shotRows.revision or state.shotRows.log < 0: return
  if state.selection.selectedRevision != state.stSelRev: return
  let k = state.findPanel(MainPanel)
  let i = state.shownFile(k)
  if i < 0 or state.shotRows.log != ShotTableLogId or shotTableView(state) == nil: return
  if state.shotTraceKey(i) != state.stKey: return
  var found: seq[int]
  var why = ""
  if state.stMap.unreadable:
    why = state.sessions[i].name & " was opened without trace keys, so its traces cannot be " &
      "told to shots; no trace was chosen."
  else:
    var gone: seq[int]
    for r in removed:
      if r notin state.shotRows.rows: gone.add r
    var taken: seq[int]
    for t in state.stMap.tracesOfRows(gone): taken.add state.sessions[i].base + t
    if taken.len > 0: state.selection.select(taken, smRemove)
    for t in state.stMap.tracesOfRows(state.shotRows.rows): found.add state.sessions[i].base + t
    if found.len == 0:
      why = "No trace of " & state.sessions[i].name & " belongs to " &
        (if state.shotRows.rows.len == 1: "that shot." else: "those shots.")
  if found.len > 0:
    state.selection.select(found, smAdd)
    if state.shownGather(k) == state.stShown: state.showShotTraces(k, found)
  elif why.len > 0: state.log.add(sevInfo, "Shot log", why)

proc selectShotRows*(state: var AppState; wanted: seq[int]; traces: bool;
    mode = smReplace; others = false) =
  ## `ckSelectShotRows`: `wanted` rows of the shot table become the rows chosen (a replace;
  ## with `mode` add, remove or toggle (their shot's rows in or out), the choice changes by
  ## them), their points on the map selected, and, with `traces`, the traces of the file shown
  ## that belong to those shots, the main panel showing the first. A replace with no row in the
  ## table clears the choice, the points and the traces. `others`: the command selected points of
  ## other layers already, which a replace leaves. A sentence says why, once, when no trace was
  ## chosen.
  const logId = ShotTableLogId
  let fromTable = state.shotTableListed
  var valid: seq[int]
  if fromTable:
    let n = shotTableView(state).view.rows.len
    for r in wanted.sorted:
      if r in 0 ..< n and (valid.len == 0 or valid[^1] != r): valid.add r
  let was = if state.shotRows.log == logId: state.shotRows.rows else: @[]
  let op = case mode
    of smReplace, smRange: smReplace
    of smAdd: smAdd
    of smRemove: smRemove
    of smToggle: (if valid.len > 0 and valid[0] in was: smRemove else: smAdd)
  var final = valid
  if op == smAdd:
    final = was & valid
    final.sort()
    final = final.deduplicate(isSorted = true)
  elif op == smRemove:
    final = @[]
    for r in was:
      if r notin valid: final.add r
  elif valid.len == 0 and op != smReplace: return
  state.shotRows = ShotRows(log: (if final.len > 0: logId else: -1), rows: final,
    revision: state.shotRows.revision + 1)
  let k = state.findPanel(MainPanel)
  let asked = if op == smReplace: final else: valid
  var found: seq[int]
  var why = ""
  if op == smReplace: state.stRemoved.setLen 0
  if traces and asked.len > 0 and fromTable:
    why = state.shotTracesFor(k, asked, found, op == smRemove)
    if state.stWant == state.shotRows.revision: # the map is not ready: its answer settles it
      if op == smRemove: state.stRemoved.add valid
      else: state.stRemoved.keepItIf(it notin valid)
  var points: seq[PointRef]
  let layer = state.survey.layers.findShotLog(logId)
  if layer >= 0:
    template l: untyped = state.survey.layers.layers[layer]
    for p in l.pointsOfRows(asked): points.add PointRef(layer: l.id, role: prSource, point: p)
  case op
  of smReplace:
    if traces or final.len == 0: state.selection.select(found, if others: smAdd else: smReplace)
    state.selection.selectPoints(points, if others: smAdd else: smReplace)
  of smRemove:
    state.selection.selectPoints(points, smRemove)
    if traces: state.selection.select(found, smRemove)
  else:
    state.selection.selectPoints(points, smAdd)
    if traces: state.selection.select(found, smAdd)
  if found.len > 0 and op != smRemove: state.showShotTraces(k, found)
  elif why.len > 0 and found.len == 0: state.log.add(sevInfo, "Shot log", why)
  if state.stWant == state.shotRows.revision:
    state.stSelRev = state.selection.selectedRevision
    state.stShown = state.shownGather(k)

proc settleShotMap(state: var AppState; log: ShotLog; map: ShotLogMap) =
  ## Remembers the column map a shot log ended with. With no project, nothing
  ## is remembered. A file with a header name longer than a shot
  ## log's name, after trimming, is not remembered.
  if not state.inProject: return
  if log.headerTooLong: return
  var kept = LastShotMap()
  if state.project.doc.lastShotMap.isSome:
    kept = state.project.doc.lastShotMap.get
  state.project.doc.lastShotMap = some(LastShotMap(map: map,
    headers: headerNamesOf(log, map), mapLater: kept.mapLater, later: kept.later))
  state.projectChanged()

proc holdShotWrites*(state: AppState) =
  ## The edit and any staged import just asked: their workers read the calls source by
  ## address, so it stays until each job's work is back.
  let edit = state.shotTable.pendingEdit
  state.holdShotCalls(edit.job, edit.calls)
  for held in state.shotImport.pendingImports:
    state.holdShotCalls(held.job, held.calls)

proc tookShotImport(state: var AppState; w: ShotLogWork) =
  ## A read import goes to the shot table's merge and its question when the project's
  ## table can take it (`core/app/shotimport`). In a project whose database is not
  ## open, or with no project, it fills a table for this run only, said
  ## in Messages; a map with no time is refused, as for the merge.
  state.shotTable.noteRead(w.source)
  let access = state.shotTableAccess
  if access.isNone:
    let r = w.sink.result
    if not mappedTime(r.map):
      state.log.add(sevError, "shot log", noTime(w.name))
      return
    if not state.inProject: state.log.add(sevInfo, "shot log", ShotLogNotStored)
    else: state.log.add(sevWarning, "shot log", ShotLogNotKept)
    let table = ShotTableSink()
    let shown = state.shotTable.holdSessionTable(state.jobs, r.staged, table)
    state.holdRef(shown, w.sink) # staged lives here; not written while that job reads it
    state.holdRef(shown, table) # the job fills it through its address
    state.shotTable.noteFound(r.found, r.foundCount)
    state.settleShotMap(r.log, r.map)
    if r.usedLast: state.log.add(sevInfo, "shot log", ColumnsAsLast)
  else:
    var pins: seq[JobHeld] = @[]
    state.shotImport.stage(w.sink.result, w.name, w.source, access, state.recordsPath,
      state.jobs, state.log, pins, w.showMap, w.answer, state.shotCallSource)
    state.pinHeld pins
    state.holdShotWrites()

proc dropEndedStores*(state: var AppState) =
  ## Forgets the shot store jobs that ended; the live ones stay listed.
  var live: seq[JobId] = @[]
  for id in state.shotStoreJobs:
    let info = state.jobs.info(id)
    if info.isSome and info.get.state in {jsQueued, jsRunning}: live.add id
  state.shotStoreJobs = live

proc submitShotTotals(state: var AppState) =
  ## One background ask of the shot table's template totals from the survey geometry
  ## loaded now (`templateTotalsWork`), after an import's merge committed. Nothing is
  ## submitted when no geometry is loaded, when that database is not the one open, or
  ## when the project is not a writable one with an id.
  if state.project.geometry.isNil: return
  let access = state.shotTableAccess
  if access.isNone: return
  state.dropEndedStores()
  let id = state.jobs.submit(templateTotalsSpec(state.recordsPath),
    templateTotalsWork(addr state.project.geometry[], access, state.inbox.poster))
  state.holdGeometry(id, state.project.geometry)
  state.shotStoreJobs.add id
  state.shotTable.reloadAfter(id)

proc tookShotMerge*(state: var AppState; job: JobInfo): bool =
  ## An import's ask of the shot table ended; true when `job` was one. A committed
  ## merge remembers its column map, reads the table again (its edit history no longer
  ## names the table's cells) and, when geometry and database access are available,
  ## requests table-wide totals.
  var done: seq[ShotImported] = @[]
  var pins: seq[JobHeld] = @[]
  result = state.shotImport.ended(job, state.jobs, state.log, done, pins)
  state.pinHeld pins
  state.holdShotWrites()
  for d in done:
    state.shotTable.noteLeftOut(d.left)
    state.shotTable.noteFound(d.read.found, d.read.foundCount)
    state.settleShotMap(d.read.log, d.read.map)
    if d.read.usedLast: state.log.add(sevInfo, "shot log", ColumnsAsLast)
  if done.len > 0:
    state.shotTable.clearShotHistory()
    state.pinHeld(state.shotTable.loadShotTable(state.jobs, state.tableAccess))
    state.submitShotTotals()

proc adoptShotTable(state: var AppState; before: ref ShotTableView) =
  ## The shot table's view changed. Follow and the map read it; a choice of its rows
  ## is carried by time onto the new revision.
  let now = state.shotTableView
  if now == nil or now == before: return
  inc state.shotLogsRev
  if now.view.rows.len == 0:
    state.follow.drop(ShotTableLogId)
    let at = state.survey.layers.findShotLog(ShotTableLogId)
    if at >= 0: discard state.survey.layers.remove(state.survey.layers.layers[at].id)
    return
  state.follow.keep(ShotTableLogId, now.index)
  let old = state.survey.layers.findShotLog(ShotTableLogId)
  if now.layer == nil:
    if old >= 0: discard state.survey.layers.remove(state.survey.layers.layers[old].id)
  else:
    var layer = now.layer[]
    layer.shotLog = ShotTableLogId
    layer.path = ShotTablePath
    layer.name = "Shot table"
    discard state.survey.layers.add(layer)
    if old < 0: state.adoptMapFile(loShotLog, ShotTablePath)
  if before != nil and state.shotRows.log == ShotTableLogId:
    let carried = carryRows(state.shotRows, before.view, now.view)
    state.selectShotRows(carried.rows, false)

proc shotTableEnded*(state: var AppState; job: JobInfo): bool =
  ## A shot table job ended (a read, an edit, its undo or redo, or a job registered for
  ## reload); true when `job` was one. A changed view is adopted by follow, the map and the
  ## shots chosen.
  let before = state.shotTableView
  let access = state.tableAccess
  var pins: seq[JobHeld] = @[]
  result = state.shotTable.tookShotTable(job, state.jobs, access, state.log, pins) or
    state.shotTable.tookShotEdit(job, state.jobs, access, state.log, pins)
  state.pinHeld pins
  if result and state.shotTableView != before: state.adoptShotTable(before)

proc takeShotLog*(state: var AppState; job: JobInfo): bool =
  ## A shot log's job ended. The sink is read only here, after the job ended.
  ## A cancel leaves it unread. True when `job` was one.
  var at = -1
  for i, w in state.shotWork:
    if w.job == job.id: at = i
  if at < 0: return false
  result = true
  let w = state.shotWork[at]
  state.shotWork.delete(at)
  if job.state == jsCancelled: return
  if job.state != jsDone or w.sink == nil or not w.sink.result.ok:
    let why = if w.sink != nil and w.sink.result.reason.len > 0: w.sink.result.reason
              elif job.error.len > 0: job.error else: "The shot log could not be read."
    state.log.add(sevError, "shot log", if why.endsWith('.'): why else: why & ".")
    return
  state.tookShotImport(w)

const
  ShotEditNeedsTable* = "The cell was not changed: the shot table holds no shots."
    ## a cell edit, undo or redo with no shot table to write: the file is input only

proc importShotLogCmd*(state: var AppState; cmd: Command) =
  ## `ckImportShotLog`: reads a shot log on a job, or, when the command drops or accepts a map
  ## under review, answers that review. A refusal is said through `ignore`.
  if state.busyJobCounts(cmd): return
  if cmd.logDropMap:
    var pins: seq[JobHeld] = @[]
    let why = state.shotImport.cancelMap(cmd.logReview, state.jobs, state.log, pins)
    state.pinHeld pins
    state.holdShotWrites()
    if why.len > 0: state.ignore(cmd, why)
    return
  if cmd.logAcceptMap:
    var pins: seq[JobHeld] = @[]
    let why = state.shotImport.acceptMap(cmd.logReview, cmd.logMap, state.jobs, state.log,
      pins)
    state.pinHeld pins
    state.holdShotWrites()
    if why.len > 0: state.ignore(cmd, why)
    return
  if cmd.logPath.len == 0:
    state.ignore(cmd, "no file was named")
    return
  if cmd.logAnswer == some(siaCancel):
    state.ignore(cmd, "an import's own answer is remove or keep: without one it asks")
    return
  if cmd.logMapped:
    let fault = mapFault(cmd.logMap)
    if fault.len > 0:
      state.ignore(cmd, fault.strip(leading = false, chars = {'.'}))
      return
  let path = canonical(cmd.logPath)
  var name = path.extractFilename.splitFile.name
  if name.len == 0: name = path.extractFilename
  if name.len > MaxShotLogName: name.setLen(MaxShotLogName)
  var remembered = ShotLogMap()
  var headers: seq[string] = @[]
  var remember = false
  if not cmd.logMapped and state.inProject and state.project.doc.lastShotMap.isSome:
    let kept = state.project.doc.lastShotMap.get
    remembered = kept.map
    headers = kept.headers
    remember = true
  let sink = ShotLogSink()
  let job = state.jobs.submit(importSpec(path),
    importShotLog(path, cmd.logMap, cmd.logMapped, addr sink[], remembered, remember, headers))
  state.holdRef(job, sink)
  state.shotWork.add ShotLogWork(job: job, sink: sink,
    name: name, source: path, map: cmd.logMap, showMap: cmd.logShowMap, answer: cmd.logAnswer)

proc submitShotTableClear(state: var AppState)

proc clearShotLogCmd*(state: var AppState; cmd: Command) =
  ## `ckClearShotLog`: the shot log is taken away wherever it is held: a read under way
  ## (cancelled, nothing of it applied later), the shot table's map layer, follow and row
  ## choice, a table held for this run only, and the project's shot table, which is
  ## emptied. The files the log was read from are never opened or changed.
  var reading = state.shotImport.busy
  for w in state.shotWork:
    if w.job != NoJob: reading = true
  let shown = state.shotTableListed
  let session = state.shotTable.session
  let tabled = state.inProject and shown and not session
  if not reading and not shown:
    state.ignore(cmd, "no shot log is loaded")
  elif state.refuseBelowKeep(cmd): discard
  else:
    state.dropShotLogs()
    state.shotTable.noteLeftOut(@[])
    state.shotTable.noteFound(@[], 0)
    if session: state.pinHeld(state.shotTable.loadShotTable(state.jobs, state.tableAccess))
    elif state.inProject: state.submitShotTableClear()
    state.log.add(sevInfo, "shot log", "The shot log was cleared" &
      (if tabled: "; the project " & state.project.doc.name & " keeps none now" else: "") &
      ". The files it was read from are not touched.")

proc layOutShotTable(state: var AppState; layout: ShotLayout; storing: bool) =
  ## Lays the shot table's grid out: kept with a project when `storing`, else for
  ## this run only.
  if state.shotTable.layOut(state.project.doc.shotLayout, layout,
      storing and state.inProject): state.projectChanged()

proc shotLayoutCmd*(state: var AppState; cmd: Command) =
  ## Lays the shot table's grid out: kept with a project, else for this run only.
  if not state.inProject and state.shotTable.view == nil:
    state.ignore(cmd, NoShotTable)
    return
  if state.refuseLook(cmd): return
  var layout = cmd.slogLayout
  # the widths readLayout accepts: 0 to 1000 font sizes (NaN fails the test: 0)
  for c in layout.columns.mitems:
    if not (c.width >= 0 and c.width < 1000): c.width = 0
  if layout.columns.len > MaxLayoutColumns: layout.columns.setLen MaxLayoutColumns
  if layout.sort.len > MaxLayoutSort: layout.sort.setLen MaxLayoutSort
  let storing = cmd.origin == coWindow or state.agentLevel >= alKeep
  if not storing: state.log.add(sevInfo, "shot log", "The grid layout is for this run only.")
  if not storing or not state.inProject: state.notKept = true
  state.layOutShotTable(layout, storing)

proc editShotTableCell*(state: var AppState; shot: int64; column: ShotColumn;
  before, after: string): string {.discardable.}
proc undoShotTableEdit*(state: var AppState): string {.discardable.}
proc redoShotTableEdit*(state: var AppState): string {.discardable.}

proc editShotCellCmd*(state: var AppState; cmd: Command) =
  ## A cell edit of the shot table: the shot named by `logTime`, or without one the shot of
  ## table row `logRow`, and catalogue column `logCol`, checked by `catalogueEdit`.
  if state.refuseBelowKeep(cmd): return
  let table = shotTableView(state)
  if not state.shotTableListed:
    state.log.add(sevWarning, "shot log", ShotEditNeedsTable)
    return
  var time = cmd.logTime
  if time.isNone and cmd.logRow in 0 ..< table.view.rows.len:
    time = table.view.rows[cmd.logRow].timeUtcUs
  let e = table[].catalogueEdit(time, cmd.logCol, cmd.logCell)
  if e.refused: state.ignore(cmd, e.why)
  elif e.why.len > 0: state.log.add(sevWarning, "shot log", e.why)
  else: editShotTableCell(state, e.shot, e.column, e.before, cmd.logCell)

proc undoShotEditCmd*(state: var AppState; cmd: Command) =
  ## `ckUndoShotEdit`: takes the last shot table edit back; with no shot table it is logged.
  if state.refuseBelowKeep(cmd): return
  if state.shotTableListed: undoShotTableEdit(state)
  else: state.log.add(sevWarning, "shot log", ShotEditNeedsTable)

proc redoShotEditCmd*(state: var AppState; cmd: Command) =
  ## `ckRedoShotEdit`: writes the last undone shot table edit again; with no shot table it
  ## is logged.
  if state.refuseBelowKeep(cmd): return
  if state.shotTableListed: redoShotTableEdit(state)
  else: state.log.add(sevWarning, "shot log", ShotEditNeedsTable)

proc answerShotImportCmd*(state: var AppState; cmd: Command) =
  ## `ckAnswerShotImport`: the user's or agent's answer to the question an import asks.
  var pins: seq[JobHeld] = @[]
  let why = state.shotImport.answer(cmd.shotAsked, cmd.shotAnswer, state.jobs, state.log, pins)
  state.pinHeld pins
  state.holdShotWrites()
  if why.len > 0: state.ignore(cmd, why)

proc editShotTableCell*(state: var AppState; shot: int64; column: ShotColumn;
    before, after: string): string {.discardable.} =
  ## Writes one cell of the shot table, by the shot's id and the column, through the
  ## store (`editShotTable`); a refusal is logged. Returns why it was refused, or "".
  var held: JobHeld
  result = state.shotTable.editShotTable(state.jobs, state.tableAccess, shot, column,
    before, after, state.tableMap, held, state.shotCallSource)
  state.pinHeld held
  state.holdShotWrites()
  if result.len > 0: state.log.add(sevWarning, "shot log", result)

proc undoShotTableEdit*(state: var AppState): string {.discardable.} =
  ## Takes the last shot table edit back (`undoShotTable`); a refusal is logged.
  ## Returns why it was refused, or "".
  var held: JobHeld
  result = state.shotTable.undoShotTable(state.jobs, state.tableAccess, state.tableMap,
    held, state.shotCallSource)
  state.pinHeld held
  state.holdShotWrites()
  if result.len > 0: state.log.add(sevWarning, "shot log", result)

proc redoShotTableEdit*(state: var AppState): string {.discardable.} =
  ## Writes the last undone shot table edit again (`redoShotTable`). Returns why it
  ## was refused, or "".
  var held: JobHeld
  result = state.shotTable.redoShotTable(state.jobs, state.tableAccess, state.tableMap,
    held, state.shotCallSource)
  state.pinHeld held
  state.holdShotWrites()
  if result.len > 0: state.log.add(sevWarning, "shot log", result)

proc submitShotTableClear(state: var AppState) =
  ## One background clear of the project's shot table. Nothing is submitted when
  ## the project database is not the one open, or when the project is not a
  ## writable one with an id.
  let access = state.shotTableAccess
  if access.isNone: return
  state.dropEndedStores()
  let id = state.jobs.submit(clearShotTableSpec(state.recordsPath),
    clearShotTableWork(access, state.inbox.poster))
  state.shotStoreJobs.add id
  state.shotTable.reloadAfter(id)
