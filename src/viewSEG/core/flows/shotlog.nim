## Coordinates shot-table follow, incremental sorting and display of selected shot traces.

import std/[algorithm, importutils, options, sequtils]
import ../[appstate, filelist, jobs, log, panels, recordingkind, selection, session,
  shotfollowtarget, shotselect, shotselectjobs, shotsort, survey]
import ../app/[shottable, surveystate]
from ../reads/files import gatherOf, shownTraces
from ../reads/panels import fileQueryOf, followStamp, pointerQuery, seismicTrace, shotTableListed,
  shotTableMap, shotTableView, shotTraceKey, shownGather, signatureQueryOf
from ../shotfollow import ShotQuery, ShotMatch
from base import holdRef, show
from files import showReplacing
from project import stopShotTraces

privateAccess(AppState)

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
