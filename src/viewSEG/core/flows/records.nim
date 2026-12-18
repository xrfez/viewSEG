## The station moves and trace rules lists of the project: what follows a change of either list
## (a station edit, `followMoves`: with a stored change the project marked changed and the lists
## written, the open files given the moves; a rule edit, `followRules`: with a stored change the
## project marked changed and the lists written, the panels that show traces read again), the
## edits that change a list and keep it in the history (`applyMoveEdit`, `rememberRuleEdit`),
## what refuses an edit while the lists are opening or the database is imported
## (`listsEditProblem`), the lists written to the store (`writeLists`), the two calls that
## replace a list (`setStationMoves`, `setTraceRules`) and the two commands that edit one
## (`stationMove`, `traceRuleCommand`).

import std/[importutils, math, options, sequtils, strutils, tables]
import parseSEG
import ../[agentlevels, appstate, command, jobs, log, project, stationindex, stationmoves, threads,
  tracerules]
import ../records/storeprotocol
import ../app/[dbfind, listsync, rulechanges]
from ../reads/files import importRunning, shownTraces
from ../reads/settings import stores
from ../reads/helpers import utcWords
from ../reads/panels import moveDistanceWords
from ../reads/survey import stationMoves, stationWords
from base import EditKept, KeptFit, editOverlay, ignore, keptWhere, pushKept
from geometry as flowGeometry import queueOpenMoves
from plots import resample
from survey as flowSurvey import projectChanged

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(KeptStep)
privateAccess(Overlay)
privateAccess(RecWrite)

proc writeLists*(state: var AppState; parts: set[ListPart]) =
  ## The lists, owed when `parts` change. Not on every document write (that races the open-read).
  if state.project.dir.len == 0: return
  let id = state.lists.write(state.records, state.project.doc.stationMoves,
    state.project.doc.traceRules, parts)
  if id != NoRequest: state.recRequests[uint64(id)] = RecWrite(kind: rwLists)

proc followMoves*(state: var AppState; docChanged: bool) =
  ## A station-move list changed: with a project open and `docChanged` (the document's list),
  ## the project is marked changed and the lists are written; the open files take the moves.
  if docChanged and state.project.dir.len > 0:
    state.projectChanged()
    state.writeLists({lpMoves})
  inc state.project.revision
  state.queueOpenMoves()

proc applyMoveEdit*(state: var AppState; origin: CommandOrigin;
    edit: proc(value: var StationMoves): KeptFit): EditKept =
  ## Applies `edit` to the moves in effect, and again to the document when it has both an
  ## active overlay and keep authority (`stores`). The document is never assigned the list in
  ## effect.
  let live0 = state.stationMoves
  let kept0 = state.project.doc.stationMoves
  let on0 = state.moveOverlay.on
  result = state.editOverlay(origin, knKeep, state.moveOverlay, state.project.doc.stationMoves,
    edit)
  if result.fit != kfSame: state.followMoves(result.stored)
  if origin == coWindow and result.fit != kfSame:
    state.pushKept(KeptStep(kind: kuMoves, agentEntry: result.agentEntry,
      touchedKept: result.stored, moveLive0: live0, moveLive1: state.stationMoves,
      moveKept0: kept0, moveKept1: state.project.doc.stationMoves, moveOn0: on0,
      moveOn1: state.moveOverlay.on))

proc setStationMoves*(state: var AppState; moves: StationMoves; origin: CommandOrigin) =
  ## Replaces the station moves with `moves` (the list the caller means to keep,
  ## not a copy of what is in effect) and has every open file take them.
  ## What a save writes changes only when `stores`. Never reads a file on this thread.
  assertUiThread()
  discard state.applyMoveEdit(origin, proc(value: var StationMoves): KeptFit =
    if value == moves: return kfSame
    value = moves
    kfApplied)

proc followRules*(state: var AppState; docChanged: bool) =
  ## The trace rules changed: with a project open and `docChanged` (the document's list), the
  ## project is marked changed and the lists are written; the panels that show traces read again.
  if docChanged and state.project.dir.len > 0:
    state.projectChanged()
    state.writeLists({lpRules})
  else:
    inc state.project.revision
  inc state.rulesRevision
  for j in 0 ..< state.panels.len:
    if state.shownTraces(j)[0] >= 0: state.resample(j, relevel = true)

proc listsEditProblem*(state: AppState): string =
  ## Why the lists cannot be edited now, or empty: a records database import runs, the project
  ## waits for its records database, or the lists are still opening.
  if state.importRunning:
    result = "a records database import is running"
  elif state.dbFind.waits(state.project.dir):
    result = "the project is waiting for its records database"
  elif state.lists.opening or (not state.inProject and state.project.job != NoJob):
    result = StillOpeningWords

proc rememberRuleEdit*(state: var AppState; step: sink RuleStep; origin: CommandOrigin) =
  ## Keeps the rule edit `step` in the history and follows the change (`followRules`).
  let stored = step.stored
  if origin == coAgent and (step.agentEntry or not stores(origin, knKeep, state.agentLevel)):
    state.notKept = true
  state.pushKept(KeptStep(kind: kuRules, agentEntry: step.agentEntry, touchedKept: stored,
    ruleStep: step))
  state.followRules(stored)

proc setTraceRules*(state: var AppState; rules: TraceRules; origin: CommandOrigin) =
  ## Replaces the live list with `rules`. With keep authority, replaces the kept list too.
  ## A changed pair makes one history step and has the panels read their records again.
  ## Leaves both copies alone while the lists are opening or the database is being imported.
  assertUiThread()
  if state.listsEditProblem().len > 0: return
  var step = replaceTraceRules(state.ruleOverlay.value, state.project.doc.traceRules,
    state.ruleOverlay.on, rules,
    stores(origin, knKeep, state.agentLevel), origin)
  if step.isSome: state.rememberRuleEdit(move step.get, origin)

const MaxMovePosition = 1e9 ## the largest x, y or elevation of a move, in the survey's units

proc stationMove*(state: var AppState; cmd: Command) =
  ## `ckStationMove`: a receiver station sits at another position (from a time on), or its
  ## move is taken away. Kept in the project, or for this run when none is open, and said
  ## so; the open files take it at once (`setStationMoves`).
  func finite(x: float64): bool = x == x and abs(x) < Inf
  if not (finite(cmd.moveLine) and finite(cmd.movePoint)) or cmd.moveIndex notin 0 .. 32767:
    state.ignore(cmd, "a receiver station is a line, a point and an index from 0")
    return
  if abs(cmd.moveLine) >= MaxStationNumber or abs(cmd.movePoint) >= MaxStationNumber:
    state.ignore(cmd, "a line or point is below " & $int64(MaxStationNumber) &
      " (a survey file's number has eight digits and two decimals)")
    return
  if cmd.moveHasFrom and not finite(cmd.moveFrom):
    state.ignore(cmd, "the time a move holds from is not a number")
    return
  if cmd.moveHasFrom and not keptTime(cmd.moveFrom):
    state.ignore(cmd, KeptTimeWords)
    return
  if not cmd.moveForget:
    if not (finite(cmd.moveX) and finite(cmd.moveY) and
        (not cmd.moveHasElev or finite(cmd.moveElev))):
      state.ignore(cmd, "the position of a station is a number for x and y, and for the " &
        "elevation when given")
      return
    if abs(cmd.moveX) > MaxMovePosition or abs(cmd.moveY) > MaxMovePosition or
        (cmd.moveHasElev and abs(cmd.moveElev) > MaxMovePosition):
      state.ignore(cmd, "a position is within " & $int64(MaxMovePosition) & " units of the origin")
      return
  let key = stationKey(cmd.moveLine, cmd.movePoint, int16(cmd.moveIndex))
  let whenFrom = if cmd.moveHasFrom: some(cmd.moveFrom) else: none(float64)
  func holds(moves: StationMoves): bool =
    for m in moves:
      if m.station == key and m.fromTime == whenFrom: return true
  let present = holds(state.stationMoves)
  let station = "receiver " & stationWords(key)
  let fromWords = if cmd.moveHasFrom: " from " & utcWords(cmd.moveFrom) & " on" else: ""
  let forgetting = cmd.moveForget
  if forgetting and not present:
    state.ignore(cmd, "no move of " & station & fromWords & " is kept")
    return
  if not forgetting and not state.stationMoves.fits(key, whenFrom):
    state.ignore(cmd, "at most " & $MaxStationMoves & " station moves are kept")
    return
  let move = StationMove(station: key, fromTime: whenFrom, x: cmd.moveX, y: cmd.moveY,
    elev: (if cmd.moveHasElev: some(cmd.moveElev) else: none(float64)),
    note: cleanNote(cmd.moveNote))
  if not forgetting and not present and stores(cmd.origin, knKeep, state.agentLevel):
    if not state.project.doc.stationMoves.fits(key, whenFrom):
      state.ignore(cmd, "at most " & $MaxStationMoves & " station moves are kept")
      return
  let dated = not forgetting and not cmd.moveHasFrom and
    state.stationMoves.anyIt(it.station == key and it.fromTime.isSome)
  let outcome = state.applyMoveEdit(cmd.origin, proc(value: var StationMoves): KeptFit =
    if forgetting or present:
      if not holds(value): return kfAbsent
      if forgetting: discard value.remove(key, whenFrom)
      else: value.add move
      return kfApplied
    value.add move
    kfApplied)
  let keptIn = state.keptWhere(cmd.origin, outcome)
  if cmd.moveForget:
    state.log.add(sevInfo, "project", "The move of " & station & fromWords & " is removed " &
      keptIn & ": its position comes from the survey or the headers again.")
  else:
    let target = "(" & formatFloat(cmd.moveX, ffDecimal, 2) & ", " &
      formatFloat(cmd.moveY, ffDecimal, 2) & ")"
    let how =
      if cmd.moveHasWas:
        let d = hypot(cmd.moveX - cmd.moveWasX, cmd.moveY - cmd.moveWasY)
        " is moved " & state.moveDistanceWords(d) & ": (" &
          formatFloat(cmd.moveWasX, ffDecimal, 2) & ", " &
          formatFloat(cmd.moveWasY, ffDecimal, 2) & ") → " & target
      else: " is moved to " & target
    state.log.add(sevInfo, "project", station.capitalizeAscii & how & fromWords & ", " &
      keptIn & "." & (if dated: " A move of this station from a time on is kept: the traces " &
      "from that time on keep its position." else: ""))

proc traceRuleCommand*(state: var AppState; cmd: Command) =
  ## `ckTraceRule`: a rule edit of the trace-rules window or an agent, kept where its authority
  ## says and said so; a refused edit is said with its reason.
  var edit = editTraceRule(state.ruleOverlay.value, state.project.doc.traceRules,
    state.ruleOverlay.on, cmd, stores(cmd.origin, knKeep, state.agentLevel), utcWords, stationWords)
  var step = edit.takeStep()
  if edit.problem.len > 0:
    state.ignore(cmd, edit.problem)
  elif step.isSome:
    let keptIn = state.keptWhere(cmd.origin, EditKept(agentEntry: step.get.agentEntry))
    state.log.add(sevInfo, "project", edit.words & ", " & keptIn & ".")
    state.rememberRuleEdit(move step.get, cmd.origin)
