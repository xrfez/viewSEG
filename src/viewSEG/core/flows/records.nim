## The station moves and trace rules lists of the project: what follows a change of either list
## (`followMoves`, `followRules`: the project marked changed, the lists written, the open
## files taking the moves, the panels read again), the edits that change a list and keep it
## in the history (`applyMoveEdit`, `rememberRuleEdit`), what refuses an edit while the lists
## are opening or the database is imported (`listsEditProblem`), the lists written to the
## store (`writeLists`) and the two calls that replace a list (`setStationMoves`,
## `setTraceRules`).

import std/[importutils, options, tables]
import ../[agentlevels, appstate, command, jobs, project, threads, tracerules]
import ../stationmoves
import ../records/storeprotocol
import ../app/[dbfind, listsync, rulechanges]
from ../reads/files import importRunning, shownTraces
from ../reads/settings import stores
from ../reads/survey import stationMoves
from base import EditKept, KeptFit, editOverlay, pushKept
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
  ## Applies `edit` to the moves in effect, and again to the document when
  ## `stores`. The document is never assigned the list in effect.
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
