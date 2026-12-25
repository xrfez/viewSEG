## Stored edits on a trace and notes about any gaps in the list.

import std/[options, strutils]
from std/importutils import privateAccess
from parseSEG import stationKey
import ../[appstate, edits, jobs, session, stationmoves, tracerules]
from ../app/pickstate import firstMark, markReadNote, markWords, msCurrent
from ../editmarks import shiftWords
from ../processing import ownBrief
from ../recordtime import shotTime
from ./panels import jobs, panels, sessions
import files, helpers, survey

privateAccess(AppState)

const
  NoStart = "No start time recorded"
  PickShowNote = "show this record with the first-break overlay on to list them"
  HeldBack = "Rules, station moves and auxiliary marks are listed once "
  EditNames: array[TraceEdit, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters"]
  RuleNames: array[RuleKind, string] = ["Polarity reversed", "Killed",
    "Excluded from the plot's filters", "Own filter"]

type TraceEditLine* = object
  ## A stored edit on a trace or a note about a gap in the list.
  what*: string   ## The stored edit or the reason for the gap.
  source*: string ## Where the edit comes from.
  since*: string  ## Its start time or the scope recorded for it.

proc pendingTitle(state: AppState; path: string): string =
  ## The title of exclusive work on `path`, or "that work" when none is listed.
  result = "that work"
  for info in state.jobs.active:
    if result == "that work" and path in info.spec.exclusive and info.spec.title.len > 0:
      result = info.spec.title

proc editsOn*(state: AppState; trace: int): seq[TraceEditLine] =
  ## Lists stored edits on survey-wide `trace` using state already in memory.
  ## Lists cached pick marks as stored. A note explains when they are unavailable
  ## or their first read is pending. The file's own filter includes its
  ## placement on the plot unless exclusive work is pending. A line names that work
  ## while placement, rules, station moves and auxiliary marks await the index.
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
    let pending = state.jobs.exclusivePending(s.path)
    let effective =
      if pending: EffectiveEdits()
      else: state.traceRules.effectiveEdits(s.filePtr[], own, local..local)
    # Exclusions and rule filters can also put an entry in effective.own.
    if own.hasFilter(local):
      let words =
        if pending: capitalizeAscii(ownBrief(own.ownOf(local).filter))
        else: filterWords(effective.own[0].filter)
      result.add TraceEditLine(what: "Own filter (" & words & ")", source: "File edit",
        since: NoStart)
    if own.hasShift(local):
      result.add TraceEditLine(what: capitalizeAscii(shiftWords(own.shiftOf(local))),
        source: "File edit", since: NoStart)

    var whyNot = PickShowNote
    let store = state.pickMarksStore
    for k in 0..<state.panels.len:
      if state.shownFile(k) == i:
        let target = state.pickReadTarget(k, store)
        whyNot = target.whyNot
        if whyNot.len == 0:
          whyNot = state.verdicts.markReadNote(store, target.content, target.gather, local)
          let rows {.cursor.} = state.shownPickRows(k)
          var at = rows.firstMark(local)
          while at < rows.len and rows[at].trace == local:
            let row {.cursor.} = rows[at]
            let words = markWords(row, msCurrent, s.gathered)
            result.add TraceEditLine(what: "Pick (" & words & ")", source: "Pick mark",
              since: utcWords(float64(row.madeAt) / 1e9))
            inc at
          break
    if whyNot.len > 0:
      result.add TraceEditLine(what: "Pick marks: " & whyNot)

    if pending:
      result.add TraceEditLine(what: HeldBack & pendingTitle(state, s.path) & " finishes")
    else:
      for mark in effective.ruled:
        for kind in mark.kinds:
          let since = if kind in mark.everywhere: "All records"
                      else: "From " & utcWords(mark.since[kind]) & " on"
          result.add TraceEditLine(what: RuleNames[kind], source: "Project rule", since: since)

      let keys = state.keysInMemory(trace)
      if keys.isSome:
        let key = stationKey(keys.get.rcvLine, keys.get.rcvPoint, keys.get.rcvIndex)
        let move = state.stationMoveAt(key, keys.get.shotTime)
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
