## The edits on a trace, from the file, the project and the panel.

import std/[options, strutils]
from parseSEG import stationKey
import ../[appstate, edits, jobs, session, stationmoves, tracerules]
from ../app/pickstate import basisOf, firstMark, markWords, msCurrent, staleOf
from ../editmarks import shiftWords
from ../firstbreaks import BreakState, bkDone, bkFailed, pickOf
from ./panels import breaksOn, jobs, panels, sessions, shownBreaks
import files, helpers, survey

const
  NoStart = "No start time recorded"
  PickOverlayNote = "Pick marks: turn on the first-break overlay to list them"
  PickShowNote = "Pick marks: show this record with the first-break overlay on to list them"
  HeldBack = "Rules, station moves and auxiliary marks are listed once "
  EditNames: array[TraceEdit, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters"]
  RuleNames: array[RuleKind, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters", "Own filter"]

type TraceEditLine* = object
  ## One edit on a trace: what it does, where it comes from and since when.
  what*: string   ## What the edit does.
  source*: string ## Where the edit comes from.
  since*: string  ## Its start time or the scope recorded for it.

proc pendingTitle(state: AppState; path: string): string =
  ## The title of exclusive work on `path`, or "that work" when none is listed.
  result = "that work"
  for info in state.jobs.active:
    if result == "that work" and path in info.spec.exclusive and info.spec.title.len > 0:
      result = info.spec.title

proc editsOn*(state: AppState; trace: int): seq[TraceEditLine] =
  ## Lists the edits on survey-wide `trace` using state already in memory.
  ## Includes cached pick marks when a panel shows the file with the first-break
  ## overlay on, each compared with the shown picks as the plot compares it; a line
  ## says to turn that overlay on when it is off, or to show the record when no panel
  ## shows the file. Index-dependent edits are left out while exclusive work on the
  ## file is pending, and a line names that work.
  result = @[]
  let i = state.findTrace(trace)
  if i >= 0:
    let s = state.sessions[i]
    let local = trace - s.base
    template own: untyped = state.editsAt(s.path)
    for edit in state.traceFileEdits(trace):
      result.add TraceEditLine(what: EditNames[edit], source: "File edit", since: NoStart)
    if own.allReversed:
      result.add TraceEditLine(what: "Polarity reversed for all traces", source: "File edit",
        since: NoStart)
    let (filtered, filter) = state.ownAt(s.path, local)
    if filtered:
      result.add TraceEditLine(what: "Own filter (" & filterWords(filter) & ")",
        source: "File edit", since: NoStart)
    if own.hasShift(local):
      result.add TraceEditLine(what: capitalizeAscii(shiftWords(own.shiftOf(local))),
        source: "File edit", since: NoStart)

    var fileShown = false
    var overlayOn = false
    for k in 0..<state.panels.len:
      if state.shownFile(k) == i:
        fileShown = true
        if state.breaksOn(state.panels[k].id):
          overlayOn = true
          let rows {.cursor.} = state.shownPickRows(k)
          var at = rows.firstMark(local)
          if at < rows.len and rows[at].trace == local:
            let breaks = state.shownBreaks(k)
            let basis = basisOf(breaks)
            while at < rows.len and rows[at].trace == local:
              let row {.cursor.} = rows[at]
              let words =
                if breaks.state == bkDone:
                  markWords(row, row.staleOf(basis, breaks.pickOf(local)), breaks.receiverGather)
                else:
                  markWords(row, msCurrent, s.gathered) & "; not compared with the live pick: " &
                    (if breaks.state == bkFailed: "the picks could not be made"
                     else: "the picks are still being made")
              result.add TraceEditLine(what: "Pick (" & words & ")", source: "Pick mark",
                since: utcWords(float64(row.madeAt) / 1e9))
              inc at
          if rows.len > 0: break
    if not fileShown:
      result.add TraceEditLine(what: PickShowNote)
    elif not overlayOn:
      result.add TraceEditLine(what: PickOverlayNote)

    if state.jobs.exclusivePending(s.path):
      result.add TraceEditLine(what: HeldBack & pendingTitle(state, s.path) & " finishes")
    else:
      let keys = state.keysInMemory(trace)
      if keys.isSome:
        if state.traceIsSeismic(trace):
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
            result.add TraceEditLine(what: RuleNames[kind], source: "Project rule", since: since)

        let key = stationKey(keys.get.rcvLine, keys.get.rcvPoint, keys.get.rcvIndex)
        let move = state.stationMoveAt(key, keys.get.time)
        if move.isSome:
          let m = move.get
          let since = if m.fromTime.isSome: "From " & utcWords(m.fromTime.get) & " on"
                      else: "All records"
          let elev = if m.elev.isSome: ", elevation " & $m.elev.get else: ""
          result.add TraceEditLine(what: "Receiver moved to " & $m.x & ", " & $m.y & elev,
            source: "Station move (" & stationWords(m.station) & ")", since: since)

      let position = state.auxPositionOf(trace)
      if position > 0:
        let fileMark = state.editsAt(s.diskPath).shown.auxEntry(position)
        if fileMark.has:
          let entry = fileMark.entry
          let mode = if entry.marked: amMarked else: amNotMarked
          result.add TraceEditLine(what: auxMarkWords(position, mode, entry.ms),
            source: "File mark", since: "This file")
        for entry in state.projectAuxMarks:
          if entry.position == position:
            let mode = if entry.marked: amMarked else: amNotMarked
            let source = if fileMark.has: "Project mark overridden by this file"
              else: "Project mark"
            result.add TraceEditLine(what: auxMarkWords(position, mode, entry.ms), source: source,
              since: "All files")
