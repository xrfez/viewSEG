## The edits on a trace, from the file, the project and the panel.

import std/[options, strutils]
from parseSEG import stationKey
import ../[appstate, edits, jobs, session, stationmoves, tracerules]
from ../app/pickstate import firstMark, markWords, msCurrent
from ../editmarks import shiftWords
from ../records/pickstore import psAgent
from ./panels import breaksOn, jobs, panels, sessions
import files, helpers, survey

const
  NoStart = "No start time recorded"
  TraceMenu = "Right-click the trace > "
  EditMark = "Right-click its edit mark > "
  Rules = "View > Grids > Trace rules"
  AuxMenu = TraceMenu & "Correlate auxiliary trace > "
  FileMemoryDoor = "Edit > File memory... > Remove (forgets every edit and pick of the file)"
  AgentPickDoor = "Only an agent can replace this mark. " & FileMemoryDoor
  PickOverlayNote = "Pick marks: turn on the first-break overlay to list them"
  HeldBack = "Rules, station moves and auxiliary marks are listed once "
  EditNames: array[TraceEdit, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters"]
  RemoveNames: array[TraceEdit, string] = ["Remove reversal", "Remove kill",
    "Remove the exclusion from the plot's filters"]
  RuleNames: array[RuleKind, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters", "Own filter"]

type TraceEditLine* = object
  ## One edit on a trace and where to remove it.
  what*: string   ## What the edit does.
  source*: string ## Where the edit comes from.
  since*: string  ## Its start time or the scope recorded for it.
  undo*: string   ## The window and control that can remove the edit.

proc pendingTitle(state: AppState; path: string): string =
  ## The title of exclusive work on `path`, or "that work" when none is listed.
  result = "that work"
  for info in state.jobs.active:
    if result == "that work" and path in info.spec.exclusive and info.spec.title.len > 0:
      result = info.spec.title

proc editsOn*(state: AppState; trace: int): seq[TraceEditLine] =
  ## Lists the edits on survey-wide `trace` using state already in memory.
  ## Includes cached pick marks when a panel shows the file with the first-break
  ## overlay on. A line says to turn that overlay on when it is off.
  ## Index-dependent edits are left out while exclusive work on the file is pending,
  ## and a line names that work.
  result = @[]
  let i = state.findTrace(trace)
  if i >= 0:
    let s = state.sessions[i]
    let local = trace - s.base
    template own: untyped = state.editsAt(s.path)
    for edit in state.traceFileEdits(trace):
      result.add TraceEditLine(what: EditNames[edit], source: "File edit", since: NoStart,
        undo: EditMark & RemoveNames[edit])
    if own.allReversed:
      result.add TraceEditLine(what: "Polarity reversed for all traces", source: "File edit",
        since: NoStart, undo: TraceMenu & "Reverse polarity of all traces")
    let (filtered, filter) = state.ownAt(s.path, local)
    if filtered:
      result.add TraceEditLine(what: "Own filter (" & filterWords(filter) & ")",
        source: "File edit", since: NoStart, undo: EditMark & "Remove the trace's filter")
    if own.hasShift(local):
      result.add TraceEditLine(what: capitalizeAscii(shiftWords(own.shiftOf(local))),
        source: "File edit", since: NoStart, undo: EditMark & "Remove the time shift")

    var fileShown = false
    var overlayOn = false
    for k in 0..<state.panels.len:
      if state.shownFile(k) == i:
        fileShown = true
        if state.breaksOn(state.panels[k].id):
          overlayOn = true
          let rows {.cursor.} = state.shownPickRows(k)
          var at = rows.firstMark(local)
          while at < rows.len and rows[at].trace == local:
            let row {.cursor.} = rows[at]
            result.add TraceEditLine(what: "Pick (" & markWords(row, msCurrent, s.gathered) & ")",
              source: "Pick mark", since: utcWords(float64(row.madeAt) / 1e9),
              undo: (if row.source == psAgent: AgentPickDoor else: FileMemoryDoor))
            inc at
          if rows.len > 0: break
    if fileShown and not overlayOn:
      result.add TraceEditLine(what: PickOverlayNote)

    if state.jobs.exclusivePending(s.path):
      result.add TraceEditLine(what: HeldBack & pendingTitle(state, s.path) & " finishes")
    else:
      let keys = state.keysInMemory(trace)
      if keys.isSome and state.traceIsSeismic(trace):
        var rule = none(RuleMark)
        for k in 0..<state.panels.len:
          let (shown, span) = state.shownTraces(k)
          if shown == i and local in span:
            rule = state.cachedEffective(k).markAt(local)
            if rule.isSome: break
        let mark = if rule.isSome: rule.get else: state.traceRules.markOf(keys.get)
        for kind in mark.kinds:
          let since = if kind in mark.everywhere: "All records"
                      else: "From " & utcWords(mark.since[kind]) & " on"
          result.add TraceEditLine(what: RuleNames[kind], source: "Project rule", since: since,
            undo: Rules & " > Remove")

        let key = stationKey(keys.get.rcvLine, keys.get.rcvPoint, keys.get.rcvIndex)
        let move = state.stationMoveAt(key, keys.get.time)
        if move.isSome:
          let m = move.get
          let since = if m.fromTime.isSome: "From " & utcWords(m.fromTime.get) & " on"
                      else: "All records"
          let elev = if m.elev.isSome: ", elevation " & $m.elev.get else: ""
          result.add TraceEditLine(what: "Receiver moved to " & $m.x & ", " & $m.y & elev,
            source: "Station move (" & stationWords(m.station) & ")", since: since,
            undo: Rules & " > Station moves > Remove")

      let position = state.auxPositionOf(trace)
      if position > 0:
        let fileMark = state.editsAt(s.diskPath).shown.auxEntry(position)
        if fileMark.has:
          let entry = fileMark.entry
          let mode = if entry.marked: amMarked else: amNotMarked
          result.add TraceEditLine(what: auxMarkWords(position, mode, entry.ms),
            source: "File mark", since: "This file", undo: AuxMenu & "In this file")
        for entry in state.projectAuxMarks:
          if entry.position == position:
            let mode = if entry.marked: amMarked else: amNotMarked
            let source = if fileMark.has: "Project mark overridden by this file"
              else: "Project mark"
            result.add TraceEditLine(what: auxMarkWords(position, mode, entry.ms), source: source,
              since: "All files", undo: AuxMenu & "In the project (every file)")
