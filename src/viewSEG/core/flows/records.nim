## The station moves and trace rules lists of the project: what follows a change of either list
## (a station edit, `followMoves`: with a stored change the project marked changed and the lists
## written, the open files given the moves; a rule edit, `followRules`: with a stored change the
## project marked changed and the lists written, the panels that show traces read again), the
## edits that change a list and keep it in the history (`applyMoveEdit`, `rememberRuleEdit`),
## what refuses an edit while the lists are opening or the database is imported
## (`listsEditProblem`), the lists written to the store (`writeLists`), the two calls that
## replace a list (`setStationMoves`, `setTraceRules`) and the commands that edit one
## (`stationMove`, `traceRuleCommand`, `keptListCommand`, `traceRulesAction`). What a trace's
## rules say (`traceRuleWords`), the keys copied while no job has the file (`keysHeld`), and
## the shared undo of moves, rules and roles (`undoKeptEdit`, `redoKeptEdit`, `undoTraceRules`,
## `redoTraceRules`) are here.
##
## Apply remembered treat-as choices and queue records writes for treat-as choices and
## kept trace edits. A treat-as command (`treatAs`) forces the kind and the order and, when
## the choice is kept, remembers it; the look-up's answer is `takeTreated`. Open paths that
## share content share their edits.
##
## What is treated as what (`showTreat`, `loadTreat`, `storeTreat`), the content made at a
## file's first kept edit (`makeContent`), the kept edits written (`storeEdits`) and the
## words for edits not confirmed written (`sayUnwritten`) are here, with the identity of an
## open file: what the records database holds of its stamp (`takeIdentified`, `takeLookup`),
## the content it is confirmed to be or the new one it becomes (`confirm`, `becomeNew`), its
## hash of every byte (`takeHashed`, `reidentify`), the files that share a content
## (`linkSame`) and the contents the user asked to forget (`forgetFiles`).
## File memory retries unanswered lookups, refuses edits while the file is being checked,
## lists remembered files and checks their locations, and handles the end of those jobs.
## Trace edits update the shown file or the source files of a gather. Open
## gathers follow edits made to their source files.
## Kept edits can be exported to a file. Imported lists and earlier offers apply as one undo step.
## Store replies update bindings and revisions, merge conflicting edits, join duplicate
## content, apply the answers for gather edits, and report write failures.
##
## Hand pending edits to the store before switching databases or quitting. Process store
## replies during the wait, keep other mail for the inbox, and rebind open files when the
## database changes. A late close after an import can reopen the same project's store.

import std/[algorithm, importutils, math, monotimes, options, os, sequtils, sets, strutils,
  tables, times]
import parseSEG
from ../firstbreaks import FirstBreaks
import ../[agentlevels, appstate, command, edits, filelist, filememory, identity, inbox, jobs,
  log, panels, pathlist, project, recordingkind, session, stationindex, stationmoves, threads,
  tracerules, treatas]
from ../diskio import replace
from ../memoryjobs import exportEditsWork, importEditsWork, listMemoryWork, LookFolder,
  lookWork, treatWork
from ../shotfollowtarget import drop
from ../shotselect import ShotRows
from ../survey import findShotLog, layers, remove
import ../records/[storeprotocol, storethread]
from ../records/travelnames import isProjectId
from ../crashlogs import writeDiagnostic
from ../records/queries import `==`, confirmedOf, ContentId, ContentRow, ewConflict, ewGone,
  ewWritten, kcApart, Lookup, LookupItem, nsOf, Stamp, OpenStamp, parseRecordKey, partValue,
  RecordKeyKind, sfDuplicate, timeOfNs, toEditLists, treatOf
import ../app/[dbfind, gatheredits, gathersources, jobcountpoll, jobcounttabs, listsync, mapcounts,
  mapfold, pickstate, recordspage, rulechanges, shottable]
from ../app/surveystate import waitingForHeldStore
from ../app/vibchoices import setRoles
from ../reads/files import boundPath, canonical, checkingWords, editsAt, editsWaitWords,
  cachedEffective, editsOf, importRunning, keyOf, pendingParts, pickMarksStore, pickReadTarget,
  recordsAccess, recordsOn, recordsWanted, rememberedAt,
  shownTraces, shownTreat, showsOpen, storeFor, tableAccess, traceRules, unwritten
from ../reads/settings import keeps, stores
from ../reads/helpers import plural, utcWords
from ../reads/panels import breaksIndex, moveDistanceWords, shownBreaks
from ../reads/project import readRow, spared
from ../reads/survey import keysInMemory, stationMoves, stationWords
from base import diskIo, EditKept, KeptFit, NoContent, editOverlay, holdRef, ignore, keptWhere,
  logProblems, offer, pushKept, refusedWrite, sendRecords, walkKeptHistory
from files as flowFiles import askLookup, detach, editsChanged, hashFile, identify,
  lostRecords, mirrorGather
from geometry as flowGeometry import queueOpenMoves
from panelviews import resample
from plots import traceDtMs
from survey as flowSurvey import askHeldSurvey, projectChanged, takeHeldAsk

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(KeptStep)
privateAccess(Overlay)
privateAccess(RecWrite)
privateAccess(Remembered)
privateAccess(Bound)

proc writeLists*(state: var AppState; parts: set[ListPart]) =
  ## The lists, owed when `parts` change. Not on every document write (that races the open-read).
  if state.project.dir.len == 0: return
  let id = state.lists.write(state.records, state.project.doc.stationMoves,
    state.project.doc.traceRules, parts)
  if id != NoRequest: state.recRequests[uint64(id)] = RecWrite(kind: rwLists)

proc followMoves*(state: var AppState; docChanged: bool) =
  ## A station-move list changed: with a project open and `docChanged` (the document's list),
  ## the project is marked changed and the lists are written. Advances the moves revision
  ## and queues the open files to take the moves.
  if docChanged and state.project.dir.len > 0:
    state.projectChanged()
    state.writeLists({lpMoves})
  inc state.project.revision
  inc state.project.stationMovesRevision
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

proc adoptRuleBaseline*(state: var AppState; rules: TraceRules) =
  ## Adopt `rules` after a store reply or database import. Clear the rule overlay and
  ## rule history, keep other undo and redo steps, and refresh trace panels without a write.
  state.keptUndo.keepItIf(it.kind != kuRules)
  state.keptRedo.keepItIf(it.kind != kuRules)
  reset state.ruleOverlay
  state.project.doc.traceRules = rules
  state.followRules(false)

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
  ## Handles `ckStationMove` to move a receiver station, optionally from a given time, or
  ## remove its move. Agent-only moves stay in the session overlay, outside the database.
  ## The command reports where it kept the edit, and `applyMoveEdit` queues file updates.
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
  ## Handles `ckTraceRule` for one rule from the Trace rules window, the plot menu
  ## (Reverse polarity, From this record on), or an agent. Reports where the edit is kept
  ## or why it was refused.
  var edit = editTraceRule(state.ruleOverlay.value, state.project.doc.traceRules,
    state.ruleOverlay.on, cmd, stores(cmd.origin, knKeep, state.agentLevel), utcWords, stationWords)
  var step = edit.takeStep()
  if edit.problem.len > 0:
    state.ignore(cmd, edit.problem)
  elif step.isSome:
    let keptIn = state.keptWhere(cmd.origin, EditKept(agentEntry: step.get.agentEntry))
    state.log.add(sevInfo, "project", edit.words & ", " & keptIn & ".")
    state.rememberRuleEdit(move step.get, cmd.origin)

func showTreat*(state: AppState; e: var FileEntry) =
  ## Sets the displayed treat-as choice and its pending parts on the file entry.
  e.treat = state.shownTreat(e.path)
  e.treatPending = state.pendingParts(e.path)

proc loadTreat*(state: var AppState; path: string; t: TreatAs; pending = false) =
  ## What the store keeps of what the user forced for the file at `path`, as its document was
  ## read: by the kinds of a listing (`takeKinds`), or with the document an open takes
  ## (`applyRecord`). A choice made by a command this session stays.
  let own = state.treatsOwn.getOrDefault(path)
  if pending:
    # (only the parts no command of this session set)
    let rest = t.merged(TreatAs(), own)
    if rest.isSet: state.treatsPending[path] = rest else: state.treatsPending.del path
    if path notin state.treatsTouched:
      state.treats.del path
      state.treatsKept.del path
  else:
    state.treatsPending.del path
    # (the commands' parts stay over what the document says)
    let now = t.merged(state.treats.getOrDefault(path), own)
    let kept = t.merged(state.treatsKept.getOrDefault(path),
      state.treatsOwnKept.getOrDefault(path))
    if now.isSet: state.treats[path] = now else: state.treats.del path
    if kept.isSet: state.treatsKept[path] = kept else: state.treatsKept.del path
  let i = state.files.find(path)
  if i >= 0:
    let shown = state.shownTreat(path)
    if state.files.entries[i].treat != shown or
        state.files.entries[i].treatPending != state.pendingParts(path):
      state.showTreat(state.files.entries[i])
      state.files.changedAt(i)

proc makeContent(state: var AppState; r: Remembered) =
  if r.state != rsNew or r.making != NoRequest or r.content != NoContent: return
  var traces = 0
  for s in state.sessions:
    if not s.derived and s.diskPath == r.path: traces = s.len
  let full = if r.identity.fullKnown: some(r.identity.full) else: none(uint64)
  let key = state.keyOf(r.path)
  let kept = if key in state.edits: state.edits[key].kept else: EditLists()
  let sentRev = if key in state.edits: state.edits[key].keptRevision else: 0
  let now = nsOf(getTime())
  let op = if kept.isEmpty: makeOp(r.identity.size, r.identity.quick, full, traces, now,
      r.path, r.path.extractFilename, nsOf(r.modified))
    else: makeOp(r.identity.size, r.identity.quick, full, traces, now, r.path,
      r.path.extractFilename, nsOf(r.modified), kept)
  let id = state.records.send(writeRequest(state.storeFor(r.path), @[op]))
  if id != NoRequest:
    state.recRequests[uint64(id)] = RecWrite(kind: rwMake, path: r.path, sent: kept,
      sentRev: if kept.isEmpty: -2 else: sentRev)
  for x in state.remembered.mitems:
    if x.state == rsNew and x.content == NoContent and state.keyOf(x.path) == key:
      x.making = id

proc makeContent*(state: var AppState; i: int) =
  ## Queues the creation of a new content for the file at `remembered[i]` on its first
  ## kept edit, choice or pick mark. The transaction includes any kept edits. The files
  ## that share its edits are bound to it once it is made
  ## (`takeMade`). A file of unknown full hash is created without using its size and quick
  ## hash to match another content.
  state.makeContent(state.remembered[i])

proc writeEdits(state: var AppState; c: ContentId; e: FileEdits; path: string) =
  ## Hands the store thread content `c`'s edits as `e` keeps them now, when they changed since
  ## they were last written: one write in flight at a time, the next once its answer came (a
  ## write handed over before the answer would be taken over another program's write,
  ## `queries.writeEdits`); never one of a row this version cannot read, nor of a content
  ## being joined into another.
  template b: untyped = state.bound[int64(c)]
  if b.unreadable or b.joining or b.writing != NoRequest:
    discard
  elif b.revision == 0 and e.kept.isEmpty:
    b.savedRev = e.keptRevision # (no row, and nothing to keep: none is made)
  elif e.keptRevision != b.savedRev:
    let id = state.sendRecords(@[editsOp(c, b.revision, e.kept, nsOf(getTime()), b.extra)],
      rwEdits, c, path) # (made into a row on the store thread)
    if id != NoRequest:
      (b.writing, b.sent, b.sentRev) = (id, e.kept, e.keptRevision)

proc storeEdits*(state: var AppState) =
  ## Queues changed kept edits for open files and for content parked when a file was
  ## rewritten. Creates content first for new files and sends at most one write per
  ## content at a time. Called once a frame.
  ## Nothing is written while no records store is open (the edits are kept for the session
  ## only) or while an import holds the store.
  if state.importHold or not state.recordsOn: return
  var done = initHashSet[int64]()
  for file in state.remembered:
    let key = state.keyOf(file.path)
    let c = file.content
    if key in state.edits:
      case file.state
      of rsNew:
        if c == NoContent and not state.edits[key].kept.isEmpty: state.makeContent(file)
      of rsConfirmed:
        if int64(c) notin done and int64(c) in state.bound:
          done.incl int64(c)
          state.writeEdits(c, state.edits[key], file.path)
      else: discard
  for c, e in state.parked:
    if c notin done and c in state.bound: state.writeEdits(ContentId(c), e, "")

proc sayUnwritten*(state: var AppState; names: seq[string]; whenWords: string;
    stderrToo: bool) =
  ## Says that the edits of `names` are not known to be written (`handOverRecords`).
  if names.len > 0:
    let text = "The edits of " & $names.len & (if names.len == 1: " file (" else: " files (") &
      names.join(", ") &
      ") were not confirmed written to what is remembered " & whenWords &
      ": they may be lost."
    state.log.add(sevWarning, "file memory", text)
    if stderrToo:
      writeDiagnostic(text)

proc link(state: var AppState; i, j: int) =
  ## `remembered[i]`'s file is `remembered[j]`'s, opened under another path
  ## (a copy, a link): from now on their paths share one `FileEdits`, the
  ## edits of both kept (`merge`), and one content.
  let key = state.keyOf(state.remembered[j].path)
  let was = state.keyOf(state.remembered[i].path)
  if key == was: return
  var moved = @[was]
  for p, k in state.editKey:
    if k == was: moved.add p
  var mine: FileEdits
  inc state.editsMoved
  if state.edits.pop(was, mine) and (mine.steps != (0, 0) or not mine.kept.isEmpty):
    state.edits.mgetOrPut(key, FileEdits()).merge(move mine)
  for p in moved: state.editKey[p] = key
  state.editKey.del key
  let c = if state.remembered[j].content != NoContent: state.remembered[j].content
          else: state.remembered[i].content
  if c != NoContent:
    let now = nsOf(getTime())
    var seen: seq[WriteOp] = @[]
    for x in state.remembered.mitems:
      if state.keyOf(x.path) == key and x.state in {rsNew, rsConfirmed}:
        if x.content != c: # bound now: seen here, so its stamp confirms it next time
          seen.add sightingOp(c, x.path, x.path.extractFilename, nsOf(x.modified), now)
        (x.content, x.state) = (c, rsConfirmed)
    if seen.len > 0 and state.recordsOn: discard state.sendRecords(seen, rwOther, c)
  let (a, b) = (state.remembered[j].path.extractFilename,
    state.remembered[i].path.extractFilename)
  state.log.add(sevInfo, b, b & " holds what " & a & " holds (a copy or a link of it, " &
    "opened under two paths): they share their kills and polarity reversals now, and " &
    "they are remembered once, for both.")
  state.editsChanged(state.remembered[j].path)

proc linkSame(state: var AppState; i: int) =
  # Links `remembered[i]`'s file to another path opened this run that holds the same
  # content (`link`): bound to the same content, or of the same hash of every byte. Two of
  # one size and ends whose content is not known to be one (neither bound to it) are hashed
  # to tell: their size, ends and time agreeing is not enough to give one's edits to the
  # other. Two files bound to two contents are never linked.
  template r: untyped = state.remembered[i]
  if r.state notin {rsNew, rsConfirmed}: return
  for j in 0 ..< state.remembered.len:
    template o: untyped = state.remembered[j]
    if j != i and o.state in {rsNew, rsConfirmed} and o.identity.size == r.identity.size and
        o.identity.quick == r.identity.quick and state.keyOf(o.path) != state.keyOf(r.path):
      let one = r.content == NoContent or o.content == NoContent or r.content == o.content
      let same = (r.content != NoContent and r.content == o.content) or
        (r.identity.fullKnown and o.identity.fullKnown and r.identity.full == o.identity.full)
      if one and same: state.link(i, j)
      elif one and not (r.identity.fullKnown and o.identity.fullKnown):
        state.hashFile(i)
        state.hashFile(j)

proc storeTreat*(state: var AppState; c: ContentId; path: string) =
  ## Hands the store thread the parts of the user's choice for the file at `path` changed
  ## since they were last handed over (`treatParts`), as they are now, for content `c`: each
  ## part a write of its own, so another program's choice of another part stays.
  var parts: set[TreatPart] = {}
  discard state.treatParts.pop(path, parts)
  if parts == {} or not state.recordsOn: return
  let t = state.treatsKept.getOrDefault(path)
  let now = nsOf(getTime())
  var ops: seq[WriteOp] = @[]
  for p in parts: ops.add treatOp(c, p, partValue(t, p), now)
  discard state.sendRecords(ops, rwTreat, c, path)

proc confirm(state: var AppState; i: int; row: ContentRow) =
  ## `remembered[i]`'s file is the content of `row`: bound to it, its edits and what it is
  ## treated as brought back in the same step that lets it be edited (a content another path
  ## of this run shows already shares that path's edits instead; one parked when its file was
  ## rewritten comes back with its history), and seen now at its path.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  (r.state, r.content, r.hashWhy) = (rsConfirmed, row.id, "")
  r.candidates.setLen 0
  if row.full.isSome and not r.identity.fullKnown:
    (r.identity.full, r.identity.fullKnown) = (row.full.get, true)
  var other = -1
  for j in 0 ..< state.remembered.len:
    if j != i and other < 0 and state.remembered[j].state == rsConfirmed and
        state.remembered[j].content == row.id:
      other = j
  var theirs = EditLists()
  var unreadable = false
  if row.edits.isSome:
    # (read here, on the UI thread: a row of 3.3 MB, a million kills scattered, took 47 ms)
    var problems: seq[string] = @[]
    var outside = 0
    theirs = row.edits.get.toEditLists(problems, high(int), outside)
    unreadable = problems.len > 0
    if unreadable:
      state.log.add(sevWarning, name, "What is remembered about " & name & " cannot all be " &
        "read (" & problems[0] & "): what could be read is shown; its edits are kept for " &
        "this session only, and what is remembered is left as it is.")
  let revision = if row.edits.isSome: row.edits.get.revision else: 0'i64
  if other >= 0:
    state.link(i, other)
  else:
    let key = state.keyOf(r.path)
    var e = FileEdits()
    let back = state.parked.pop(int64(row.id), e)
    if not back:
      discard state.edits.pop(key, e) # (none: an edit waits until this is decided)
      e.remembered(theirs)
    var b = state.bound.getOrDefault(int64(row.id), Bound(savedRev: -1))
    if back and b.revision != revision: e.adopt(merged(b.base, e.kept, theirs))
    (b.revision, b.base, b.unreadable) = (revision, theirs, unreadable)
    b.extra = if row.edits.isSome: row.edits.get.extra else: ""
    b.savedRev = if e.kept == theirs: e.keptRevision else: -1
    state.edits[key] = move e
    state.bound[int64(row.id)] = b
    if back:
      state.log.add(sevInfo, name, name & " holds again the content its edits were made on: " &
        "they are back, with their history (Edit > Undo): " &
        keptWords(state.edits[key].kept) & ".")
    elif not theirs.isEmpty:
      var said = name & ": " & keptWords(theirs) & ", as you left it"
      if row.edits.get.changedAt > 0:
        said.add " (" & timeOfNs(row.edits.get.changedAt).local.format("yyyy-MM-dd HH:mm") & ")"
      state.log.add(sevInfo, name, said & ". The file itself holds none of it.")
  state.loadTreat(r.path, row.treatOf)
  let now = nsOf(getTime())
  var ops = @[sightingOp(row.id, r.path, name, nsOf(r.modified), now),
    touchOp(@[row.id], now, opened = true)]
  if row.full.isNone and r.identity.fullKnown: ops.add fullOp(row.id, r.identity.full)
  discard state.sendRecords(ops, rwOther, row.id, r.path)
  if not r.identity.fullKnown: state.hashFile(i) # (its content gains its hash)
  if state.treatParts.getOrDefault(r.path) != {}: state.storeTreat(row.id, r.path)
  state.editsChanged(r.path)

proc becomeNew(state: var AppState; i: int) =
  # No content remembered is `remembered[i]`'s file's: it may be edited, nothing it is
  # treated as comes from what is remembered, and its content is made at its first kept edit,
  # choice or pick verdict (`makeContent`).
  template r: untyped = state.remembered[i]
  state.verdicts.dropPending(r.path, "the file was identified again", state.log)
  (r.state, r.content, r.hashWhy) = (rsNew, NoContent, "")
  r.candidates.setLen 0
  state.loadTreat(r.path, TreatAs())
  state.linkSame(i)
  if state.remembered[i].state == rsNew and
      (state.treatParts.getOrDefault(r.path) != {} or not state.editsAt(r.path).kept.isEmpty):
    state.makeContent(i)

proc takeLookup(state: var AppState; i: int; l: Lookup) =
  # What the records database holds of `remembered[i]`'s stamp decides where it stands: the
  # one content the stamp confirms is its own (`confirm`); with no content of its size and
  # ends it is new (`becomeNew`); with such contents and none confirmed, it is checked by the
  # hash of every byte, its edits waiting (`rsChecking`).
  template r: untyped = state.remembered[i]
  r.offers = l.offers
  let mine = confirmedOf(l)
  if mine.isSome:
    for c in l.contents:
      if c.id == mine.get: state.confirm(i, c)
    state.offer(i)
  elif l.contents.len == 0:
    state.becomeNew(i)
    state.offer(i)
  else:
    (r.state, r.candidates) = (rsChecking, l.contents)
    state.hashFile(i)

proc takeIdentified*(state: var AppState; m: sink Msg) =
  ## A file's stamp and what the records database holds of it (`takeLookup`); when the
  ## database did not answer the job in time, it is asked again and the file waits
  ## (`rsLookingUp`).
  var i = state.rememberedAt(m.identPath)
  if i < 0 or state.remembered[i].job != m.job: return
  template r: untyped = state.remembered[i]
  r.job = NoJob
  if r.verifying:
    r.verifying = false
    if m.identity.size == r.identity.size and m.identity.quick == r.identity.quick and
        m.identModified == r.modified:
      if r.state == rsConfirmed:
        discard state.sendRecords(@[touchOp(@[r.content], nsOf(getTime()), opened = true)],
          rwOther, r.content, r.path)
      return
    # rewritten keeping its size and time: another content, looked up now
    state.detach(i, m.identModified)
    let was = state.remembered[i]
    state.remembered.replaceAt i, Remembered(path: was.path, size: was.size,
      openModified: was.openModified, opened: was.opened, state: rsReading,
      identity: m.identity, modified: m.identModified)
    state.askLookup(i)
    return
  (r.identity, r.modified, r.stamped) = (m.identity, m.identModified, true)
  state.gatherEdits.seen(r.path, r.identity, state.edits, state.parked)
  if not state.recordsOn:
    if state.records.isNone: r.state = rsSession
    else: state.lostRecords(i, state.recordsWhy) # (said once; the stamp is kept)
    return
  r.state = rsLookingUp
  case m.identAnswer.kind
  of akOk:
    if m.identAnswer.lookups.len == 1: state.takeLookup(i, m.identAnswer.lookups[0])
    else: state.lostRecords(i, "the records database gave no answer")
  of akTimeout: state.askLookup(i)
  else: state.lostRecords(i, m.identAnswer.why)

proc reidentify(state: var AppState; path: string) =
  ## Reads the stamp of the open file at `path` again (it changed while it was hashed).
  for k in 0 ..< state.sessions.len:
    if not state.sessions[k].derived and state.sessions[k].diskPath == path:
      let i = state.rememberedAt(path)
      if i >= 0: state.remembered[i].openModified = Time() # (not the same any more)
      state.identify(state.sessions[k])
      return

proc takeHashed*(state: var AppState; m: sink Msg) =
  ## The hash of every byte of a file. Being checked, it decides: the content it is is
  ## confirmed; none, and the file is new, said when a content of its size and ends had
  ## edits (those stay that content's), and the contents no hash tells are offered. Bound to a
  ## content without the hash, the content gains it.
  let i = state.rememberedAt(m.hashedPath)
  if i < 0 or state.remembered[i].hashJob != m.job: return
  template r: untyped = state.remembered[i]
  r.hashJob = NoJob
  if m.hashChanged:
    if r.state == rsChecking: state.reidentify(r.path) # back to reading its stamp
    return
  if m.hashed.size != r.identity.size or m.hashed.quick != r.identity.quick:
    return # another file under this name since
  r.identity = m.hashed
  case r.state
  of rsChecking:
    let candidates = r.candidates
    var at = -1
    for j, c in candidates:
      if at < 0 and c.full.isSome and c.full.get == r.identity.full: at = j
    if at >= 0:
      state.confirm(i, candidates[at])
      state.offer(i, candidates.filterIt(it.full.isNone and it.id != candidates[at].id))
    else:
      let name = r.path.extractFilename
      if candidates.anyIt(it.full.isSome and (it.edits.isSome or it.treatOf.isSet)):
        state.log.add(sevWarning, name, name & " holds other content than the file its " &
          "edits were made on (the same size and first and last 64 KiB, but not every byte): " &
          "those edits are not applied; they stay remembered for that content.")
      state.becomeNew(i)
      state.offer(i, candidates.filterIt(it.full.isNone))
  of rsConfirmed:
    discard state.sendRecords(@[fullOp(r.content, r.identity.full)], rwOther, r.content,
      r.path)
    state.linkSame(i)
  of rsNew:
    state.linkSame(i)
    if state.remembered[i].state == rsNew and not state.editsAt(r.path).kept.isEmpty:
      state.makeContent(i) # it waited for the hash (another file has its size and ends)
  else: discard

proc forgetFiles*(state: var AppState; cmd: Command) =
  ## `ckForgetFiles`: the contents and the edit sets set apart named by their keys
  ## (`recordKey`, `apartKey`: File memory's and the offers' `doc`) are removed from the records
  ## database along with any pick marks. The log names each entry and its kept marks.
  ## Forgetting an open file clears its trace edits and
  ## history while its active treat-as choice stays. Its content is made again at its next
  ## kept edit or pick mark.
  if not keeps(cmd.origin):
    state.ignore(cmd, "what is remembered about files is the user's: an agent cannot remove it")
    return
  if not state.recordsOn:
    state.ignore(cmd, "nothing is remembered in this run")
    return
  var ops: seq[WriteOp] = @[]
  for key in cmd.forget:
    var kind: RecordKeyKind
    var n = 0'i64
    if not parseRecordKey(key, kind, n):
      state.ignore(cmd, "\"" & key & "\" is not a key of what is remembered")
    elif key in state.memoryRetired:
      state.ignore(cmd, "\"" & key & "\" is from the database that was replaced")
    else:
      var rec = FileRecord()
      for r in state.memoryList.records:
        if r.doc == key and rec.doc.len == 0: rec = r
      for path, list in state.earlier.mpairs:
        for x in list:
          if x.doc == key and rec.doc.len == 0: rec = x
        list.keepItIf(it.doc != key)
      if kind == kcApart: ops.add removeApartOp(n)
      else:
        let c = ContentId(n)
        ops.add removeOp(@[c])
        for i in 0 ..< state.remembered.len:
          template r: untyped = state.remembered[i]
          if r.content == c:
            state.verdicts.dropPending(r.path, "the file was forgotten", state.log)
            (r.content, r.state) = (NoContent, rsNew)
            if state.keyOf(r.path) in state.edits:
              state.edits[state.keyOf(r.path)].forget()
              state.editsChanged(r.path)
          if r.candidates.anyIt(it.id == c): # being checked against it: never its own now
            r.candidates.keepItIf(it.id != c)
            if r.state == rsChecking and r.candidates.len == 0: state.becomeNew(i)
        state.bound.del n
        state.parked.del n
      let name = if rec.name.len > 0: rec.name else: key
      let kept = keptWords(rec.edits, rec.marks)
      state.log.add(sevInfo, "file memory", "Forgot " & name & " (" & kept &
        (if rec.path.len > 0: ", last seen at " & rec.path else: "") & ").")
      state.memoryList.records.keepItIf(it.doc != key)
      inc state.memoryList.revision
  if ops.len > 0: discard state.sendRecords(ops, rwOther)

var lookupWait* = initDuration(seconds = 10)
  ## how long a lookup the program asked for itself is waited for before it is asked again
  ## (UI thread; a test shortens it)

proc followLookups*(state: var AppState) =
  ## Once a frame: a lookup unanswered for `lookupWait` is asked again, and said.
  for i, r in state.remembered.pairs:
    if r.state == rsLookingUp and r.lookup != NoRequest and
        getMonoTime() - r.lookupAt >= lookupWait:
      let name = r.path.extractFilename
      state.log.add(sevInfo, name, "What is remembered about " & name & " was not looked up " &
        "in " & $lookupWait.inMilliseconds & " ms: asked again; its edits wait meanwhile.")
      state.askLookup(i)

proc refusesEdits*(state: var AppState; cmd: Command; path: string): bool =
  ## Refuses, with words, an edit of the open file at `path` while what is remembered of it is
  ## not decided (`editsChecking`): an edit made on a base that may still change is never right.
  let words = state.checkingWords(path)
  result = words.len > 0
  if result: state.ignore(cmd, "its edits wait: " & words)

proc endMemoryWork*(state: var AppState; job: JobInfo): bool =
  ## Handles completion of a file-memory, edit-import or edit-export job.
  ## Returns whether `job` was handled.
  let w = state.memoryWork.find(job.id)
  if w >= 0: state.memoryWork.delete(w)
  var ended = ""
  for path, j in state.treatJobs:
    if j == job.id: ended = path
  if ended.len > 0: # (one that ended without its message: the next choice looks again)
    state.treatJobs.del ended
    let name = ended.extractFilename
    if job.state == jsFailed:
      state.log.add(sevWarning, name, "What " & name & " is treated as is kept for this " &
        "session only: " & job.error & ".")
    elif job.state == jsCancelled:
      state.log.add(sevWarning, name, "The choice for " & name & " is kept for this session " &
        "only: its look-up was stopped.")
  for r in state.remembered.mitems:
    let name = r.path.extractFilename
    if job.id == r.job:
      r.job = NoJob
      if job.state != jsDone and r.state == rsReading:
        r.state = rsSession
        state.log.add(sevWarning, name, "What is remembered about " & name & " cannot be " &
          "looked up: " & (if job.state == jsFailed: job.error else: "it was stopped") &
          ". Its edits are kept for this session only, until it is opened again.")
      return true
    if job.id == r.hashJob:
      r.hashJob = NoJob
      if job.state != jsDone and r.state == rsChecking:
        # (a file that changed is a message of its own, `hashChanged`: never a failure)
        r.hashWhy = if job.state == jsFailed: job.error else: "it was stopped"
        state.log.add(sevWarning, name, name & " cannot be checked against what is " &
          "remembered (" & r.hashWhy & "): its edits wait; show it again to check again.")
      elif job.state == jsFailed:
        state.log.add(sevInfo, name, name & " could not be read whole to confirm what it " &
          "holds (" & job.error & "); it is known by its first and last bytes.")
      return true
  if w >= 0: return true # its message came: said then
  if job.id in state.memoryLooks:
    if state.memoryLooks.len > 0 and job.id == state.memoryLooks[^1] and job.state != jsDone:
      # it ended without a word of some folders (failed): they are not
      # looked at, so never taken as gone
      for r in state.memoryList.records.mitems:
        if r.looking: (r.looking, r.unreached) = (false, true)
      inc state.memoryList.revision
    return true
  if job.id == state.memoryJob:
    state.memoryJob = NoJob
    state.memoryList.listing = false
    if job.state == jsFailed:
      state.memoryList.problems.add "what is remembered cannot be read: " & job.error
    inc state.memoryList.revision
    return true
  for j, x in state.editImports:
    if x.job == job.id:
      if job.state == jsFailed:
        state.log.add(sevError, "edits", "Cannot import the edits: " & job.error & ".")
      if job.state != jsDone: state.editImports.delete j # its message never comes
      return true
  let x = state.exports.find(job.id)
  if x >= 0:
    state.exports.delete(x)
    if job.state == jsFailed:
      state.log.add(sevError, "edits", "Cannot export the edits: " & job.error & ".")
    return true
  false

const
  GatherReadOnly* = ## Why edit lists are imported into source files of a gather.
    "a receiver gather takes no list of edits: import it into each source " &
    "file itself (an edit made on the gather's traces is made in their files)"

proc followGatherSources*(state: var AppState) =
  ## Refreshes open receiver and CMP gathers when source edits change since the last check.
  ## Compares the sum of `shownChangesHere` and `editsMoved` each frame.
  if not state.gatherSources.behind(shownChangesHere() + state.editsMoved): return
  for i in 0 ..< state.sessions.len:
    if state.sessions[i].gathered: state.mirrorGather(i)
  state.gatherSources.saw(shownChangesHere() + state.editsMoved)

proc editGather(state: var AppState; cmd: Command; i, k: int) =
  # An edit asked on gather `sessions[i]` (shown in `panels[k]`): made now in its
  # source files (`gatheredits.ask`), or refused with words. A kept edit goes to the records
  # database in ONE request, each file open in this run bound as for its own write.
  # An agent's edit is kept from level keep up (`stores`), at change not written. A file whose
  # kept edits are unchanged since they were last written is left out of the request.
  let looks = state.gatherSources.sourcesOf(state.sessions[i].path)
  var facts: seq[SourceFacts]
  var keys, paths: seq[string]
  for look in looks:
    let r = state.rememberedAt(look.path)
    facts.add SourceFacts(opened: r >= 0, same: r >= 0 and state.showsOpen(look),
      wait: state.editsWaitWords(look.path))
    keys.add state.keyOf(look.path)
  let dt = if state.panels[k].laidOut and not state.panels[k].layout.noInterval:
    state.panels[k].layout.dtMs else: 0.0
  var refused: bool
  var said = state.gatherEdits.ask(cmd, state.sessions[i], looks, facts, dt,
    stores(cmd.origin, knKeep, state.agentLevel), keys, state.edits, paths, refused)
  if refused:
    if said.len > 0: state.ignore(cmd, said)
    return
  let saving = paths.len > 0 and state.recordsOn and not state.importHold and
    state.gatherEdits.writesKept
  if saving: said.add " It is saved in the background. A file changed on disk since the " &
    "gather read it will not take it."
  if said.len > 0:
    state.log.add(if paths.len > 0: sevInfo else: sevWarning, state.sessions[i].editSource, said)
  for p in paths: state.editsChanged(p)
  if not saving: return
  var opened = newSeq[OpenedWrite](looks.len)
  for f, look in looks:
    let r = state.rememberedAt(look.path)
    let c = if r >= 0: int64(state.remembered[r].content) else: 0
    if r >= 0: opened[f].kind = okApart # (for this session only, or a write of its own going)
    if r >= 0 and state.remembered[r].state == rsNew and state.remembered[r].making == NoRequest:
      opened[f].kind = okNew
    elif r >= 0 and state.remembered[r].state == rsConfirmed and c in state.bound and
        not state.bound[c].unreadable and state.bound[c].writing == NoRequest:
      opened[f] = OpenedWrite(kind: okBound, content: ContentId(c),
        revision: state.bound[c].revision, extra: state.bound[c].extra,
        savedRev: state.bound[c].savedRev)
  var entries: seq[WriteEntry]
  let ops = state.gatherEdits.writeOps(paths, looks, keys, opened, state.edits, entries)
  let id = if ops.len == 0: NoRequest
           else: state.records.send(writeRequest(state.recordsStore, ops, whole = true))
  if id == NoRequest: return
  state.recRequests[uint64(id)] = RecWrite(kind: rwGather)
  for e in entries:
    if e.opened and not e.make:
      (state.bound[int64(e.content)].writing, state.bound[int64(e.content)].sent,
        state.bound[int64(e.content)].sentRev) = (id, e.sent, e.sentRev)
    for x in state.remembered.mitems:
      if e.make and e.opened and x.state == rsNew and state.keyOf(x.path) == e.key: x.making = id
  state.gatherEdits.noteSent(id, entries)

proc editTraces*(state: var AppState; cmd: Command) =
  ## Applies the trace edit command to the file shown in `cmd.panel` or to a receiver
  ## gather's sources. For a single file, the step is kept with the
  ## file when `stores` (an agent's from level keep up; at change it is for
  ## the session only); the panels that show a gather the step touches make
  ## their tiles again. Shifts use the panel interval or cached trace intervals.
  let k = state.findPanel(cmd.panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if k < 0:
    state.ignore(cmd, $cmd.panel & " does not exist")
    return
  if i < 0:
    state.ignore(cmd, $cmd.panel & (if cmd.kind == ckReverseAll: " shows nothing"
      else: " shows no file"))
    return
  let s = state.sessions[i]
  if s.gathered:
    state.editGather(cmd, i, k)
    return
  if state.refusesEdits(cmd, s.diskPath): return
  let keep = stores(cmd.origin, knKeep, state.agentLevel)
  var changed = EditStep()
  var said = ""
  template e: untyped = state.edits.mgetOrPut(state.keyOf(s.path), FileEdits())
  case cmd.kind
  of ckEdit:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    var n = 0
    if traces.len > 0 and not cmd.on and (cmd.alsoDrop != {} or cmd.alsoFilter or
        cmd.alsoShift):
      var kinds = cmd.alsoDrop
      kinds.incl cmd.edit
      n = e.dropEdits(traces, kinds, cmd.alsoFilter, keep, shifts = cmd.alsoShift)
    elif traces.len > 0:
      n = e.change(cmd.edit, traces, cmd.on, keep)
    if n > 0:
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckOwnFilter:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    let n = if cmd.on: e.setOwnFilters(traces, bounded(OwnFilter(spec: cmd.processing,
      place: cmd.filterPlace)), keep)
            else: e.clearOwnFilters(traces, keep)
    if n > 0:
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckTimeShift:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    var dt = 0.0
    if state.panels[k].laidOut and not state.panels[k].layout.noInterval:
      dt = state.panels[k].layout.dtMs
    if not (dt > 0) and traces.len > 0 and s.filePtr != nil:
      let f = s.filePtr
      for t in traces:
        if t in 0 ..< f[].len and isSeismic(f[].index, t):
          dt = s.traceDtMs(t)
          if dt > 0: break
    if traces.len > 0 and cmd.on and not shiftStorable(cmd.ms):
      state.ignore(cmd, shiftRefusal(cmd.ms))
    elif traces.len > 0 and cmd.on and not (dt > 0):
      state.ignore(cmd, "the sample interval is not known")
    elif traces.len > 0:
      let n = if cmd.on: e.setTimeShifts(traces, cmd.ms, dt, keep)
              else: e.clearTimeShifts(traces, keep)
      let snapped = if cmd.on: e.shiftOf(traces[0]) else: 0.0
      let text = if snapped == trunc(snapped) and abs(snapped) < 1e15: $int64(snapped)
                 else: formatFloat(snapped, ffDecimal, 3)
      said = "Shifted " & plural(traces.len, "trace") & " by " & text & " ms."
      if n > 0:
        changed = e.nextUndo
  of ckReverseAll:
    if e.setAllReversed(cmd.reverse, keep):
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckUndoEdit:
    if state.keyOf(s.path) in state.edits: changed = state.edits[state.keyOf(s.path)].undo(keep)
    said = if changed.kind == skNone: "Nothing to undo."
           else: "Undone: " & describe(changed) & "."
  of ckRedoEdit:
    if state.keyOf(s.path) in state.edits: changed = state.edits[state.keyOf(s.path)].redo(keep)
    said = if changed.kind == skNone: "Nothing to redo."
           else: "Redone: " & describe(changed) & "."
  of ckClearEdits:
    if state.keyOf(s.path) in state.edits and state.edits[state.keyOf(s.path)].clearAll(keep):
      changed = state.edits[state.keyOf(s.path)].nextUndo
      said = "All edits cleared: the traces are shown as the file has them (Edit > Undo, " &
        "Ctrl+Z, brings the edits back)."
    else: said = "No edits to clear."
  else: discard
  if said.len > 0:
    state.log.add(sevInfo, s.name, said & (if keep or changed.kind == skNone: ""
      else: " (For this session only: " & AgentSessionEdit & " with the file.)"))
  if changed.kind != skNone:
    state.editsChanged(s.diskPath, changed)

proc exportEdits*(state: var AppState; cmd: Command) =
  ## `ckExportEdits`: writes the kept edits of the file `cmd.panel` shows to
  ## `cmd.listPath` (`.csv` or NIF). Refuses while those edits wait for a check.
  ## A job adds record and channel from the keys, then the disk thread writes
  ## the list. Reports session-only edits left out of the export.
  let k = state.findPanel(cmd.panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
    return
  if state.refusedWrite(cmd, cmd.listPath): return
  var s = state.sessions[i]
  if s.derived:
    var oi = -1
    for j, x in state.sessions:
      if not x.derived and x.diskPath == s.diskPath: oi = j
    if oi < 0:
      state.ignore(cmd, "the file on disk is not open")
      return
    s = state.sessions[oi]
  let disk = s.diskPath
  if state.refusesEdits(cmd, disk): return
  template e: untyped = state.editsAt(disk)
  # What is kept, as the next run shows it: an export is handed on and
  # outlives the session, which an agent's edit does not.
  var r = FileRecord(name: s.name, path: disk, opened: getTime(), modified: s.modified,
    edits: e.kept)
  let left = e.shown.minus(e.kept).count
  let hidden = e.kept.minus(e.shown).count
  if left > 0 or hidden > 0:
    var said = "The export of the edits of " & s.name
    if left > 0:
      said.add " leaves out " & plural(left, "edit") & " shown for this session only " &
        "(made through agent control: not remembered; make them yourself to keep them)"
    if hidden > 0:
      said.add (if left > 0: ", and" else: "") & " holds " & plural(hidden, "remembered edit") &
        " that agent control hid for this session"
    state.log.add(sevInfo, s.name, said & ".")
  let at = state.rememberedAt(disk)
  if at >= 0 and state.remembered[at].state notin {rsReading, rsSession}:
    r.identity = state.remembered[at].identity
  else: r.identity.size = s.size
  state.exports.add state.jobs.submit(JobSpec(title: "Export the edits of " & s.name,
    lane: jlInteractive, userWrite: true, reads: @[disk]), exportEditsWork(s.filePtr, r,
    cmd.listPath,
    state.inbox.poster))

proc takeEditsList*(state: var AppState; m: sink Msg) =
  ## An export's text, handed to the disk thread.
  state.diskIo.replace(m.listDest, move m.listText, "the edits of " & m.listName,
    done = "The edits of " & m.listName & " are written in " & m.listDest & ".")

proc applyOffer(state: var AppState; cmd: Command; path: string; c: FileRecord) =
  ## Applies the edits of an offer (`earlierOf`) to the open file at `path` as one step (Undo
  ## takes it back): with `cmd.replaceEdits` they become the file's edits (`setTo`: edits
  ## nothing proved were made on this content, as the user left them), else they are added
  ## (`takeIn`: an earlier output's).
  let target = path.extractFilename
  let label = "the edits made on " & (if c.name.len > 0: c.name else: target) & " on " &
    (if c.opened == Time(): "an earlier day" else: c.opened.local.format("yyyy-MM-dd HH:mm"))
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let given = c.edits.minus(e.shown).count
  let takenOff = e.shown.minus(c.edits).count
  let n = if cmd.replaceEdits: e.setTo(c.edits, label, keeps(cmd.origin))
          else: e.takeIn(c.edits, label, keeps(cmd.origin))
  if n == 0:
    state.log.add(sevInfo, "edits", "The edits of " & label & " were on " & target & " already.")
  else:
    state.log.add(sevInfo, target, (if cmd.replaceEdits: target & "'s edits became " & label &
      ": " & plural(given, "edit") & " given, " & plural(takenOff, "edit") &
      " taken off. Edit > Undo takes it back." else: e.undoText.capitalizeAscii & "."))
    state.editsChanged(path, e.nextUndo)

proc importEdits*(state: var AppState; cmd: Command) =
  ## `ckImportEdits`: reads and takes apart `cmd.listPath` on a job
  ## (`importEditsWork`), for the file `cmd.panel` shows (`takeImported`); a `listPath` that is
  ## the key of an offer of that file (`earlierOf`) applies the offer's edits (`applyOffer`).
  ## Refused while the file's edits wait (`refusesEdits`).
  let k = state.findPanel(cmd.panel)
  if k < 0 or state.shownFile(k) < 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
  elif cmd.listPath.len == 0: state.ignore(cmd, "no file was named")
  else:
    let path = state.sessions[state.shownFile(k)].diskPath
    if state.sessions[state.shownFile(k)].gathered:
      state.ignore(cmd, GatherReadOnly)
      return
    if state.refusesEdits(cmd, path): return
    for c in state.earlier.getOrDefault(path):
      if c.doc == cmd.listPath:
        state.applyOffer(cmd, path, c)
        return
    let job = state.jobs.submit(JobSpec(title: "Import the edits in " &
      cmd.listPath.extractFilename, lane: jlInteractive, userWrite: true), importEditsWork(
      cmd.listPath, path.extractFilename,
      state.sessions[state.shownFile(k)].len, state.inbox.poster))
    state.editImports.add (job, path, cmd.origin, cmd.replaceEdits, "")

proc takeImported*(state: var AppState; m: sink Msg) =
  ## Applies imported edits to the target file in one undo step, adding or replacing edits.
  ## Nothing is applied when the read failed, the file is closed or its edits wait for a check.
  var w = -1
  for j, x in state.editImports:
    if x.job == m.job: w = j
  if w < 0: return
  let (_, path, by, replace, label) = state.editImports[w]
  state.editImports.delete w
  let disk = diskOf(path)
  let name = m.importedList.extractFilename
  let target = disk.extractFilename
  if m.importFailure.len > 0:
    state.log.add(sevError, "edits", "Cannot import the edits in " & m.importedList & ": " &
      m.importFailure & ". Nothing was changed.")
    return
  var problems = move m.importProblems
  let id = m.importIdentity
  let hasId = m.importHasIdentity
  var l = move m.importedEdits
  state.logProblems("edits", problems)
  let i = block:
    var at = -1
    for j, s in state.sessions:
      if not s.derived and s.diskPath == disk: at = j
    at
  if i < 0:
    state.log.add(sevWarning, "edits", target & " was closed before its edits in " & name &
      " were read: nothing was changed.")
    return
  let s = state.sessions[i]
  var outside = m.importOutside # left out by the job: past the last trace
  for edit in TraceEdit: # a file of that name opened again since, shorter
    let before = l.lists[edit].len
    l.lists[edit].keepItIf(it < s.len)
    outside += before - l.lists[edit].len
  if outside > 0:
    state.log.add(sevWarning, "edits", plural(outside, "trace") & " of " & name &
      " are past the last trace of " & target & " (" & $s.len & "): left out.")
  let words = state.checkingWords(disk)
  if words.len > 0:
    state.log.add(sevWarning, "edits", "The edits in " & name & " were not applied: " & words &
      ". Import them again once that is done.")
    return
  let at = state.rememberedAt(path)
  if hasId and (id.size != s.size or (id.quick != 0 and at >= 0 and
      state.remembered[at].state notin {rsReading, rsSession} and
      not sameData(id, state.remembered[at].identity))):
    state.log.add(sevWarning, "edits", name & (if id.size != s.size: "'s stored file size"
      else: "'s file identity") & " differs from " & target & ". Edit > Undo takes it back.")
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let what = if replace and label.len > 0: label else: name
  let n = if replace: e.setTo(l, what, keeps(by)) else: e.takeIn(l, what, keeps(by))
  let sizeOnly = hasId and
    (id.quick == 0 or at < 0 or state.remembered[at].state in {rsReading, rsSession})
  if n == 0:
    let said = "Every edit in " & name & " was on " & target & " already"
    state.log.add(sevInfo, "edits", importSaid(said, sizeOnly))
  else:
    state.log.add(sevInfo, target, importSaid(e.undoText, sizeOnly))
    state.editsChanged(path, e.nextUndo)

proc listMemory*(state: var AppState) =
  ## `ckFileMemory`: lists what is remembered, on a job (`memoryList`).
  if not state.recordsOn:
    state.memoryList = MemoryList(listed: true, revision: state.memoryList.revision + 1,
      problems: @[if state.records.isNone: "nothing is remembered in this run (it keeps no " &
        "settings)" else: "what is remembered cannot be read (" & state.recordsWhy & ")"])
    return
  if state.memoryJob != NoJob: return
  state.memoryList.listing = true
  inc state.memoryList.revision
  state.memoryJob = state.jobs.submit(JobSpec(title: "List what is remembered about files",
    lane: jlInteractive), listMemoryWork(state.recordsAccess, state.inbox.poster))
  state.memoryExpect = state.memoryJob

proc lookAt(state: var AppState; folders: sink seq[LookFolder]) =
  ## Looks at the files of `folders` on a job (`lookWork`).
  if folders.len > 0:
    state.memoryLooks.add state.jobs.submit(JobSpec(title: "Look for the files File memory " &
      "lists", lane: jlInteractive), lookWork(folders, state.inbox.poster))
    state.lookGiven = folders

proc takeLooked*(state: var AppState; m: sink Msg) =
  ## Where the files remembered in one folder stand.
  if m.job notin state.memoryLooks: return # a listing before
  var at = initTable[string, int]()
  for i, r in state.memoryList.records: at[r.doc] = i
  for x in m.looked:
    if x.doc in at:
      template r: untyped = state.memoryList.records[at[x.doc]]
      (r.gone, r.unreached, r.looking, r.silent) = (x.gone, x.unreached, false, false)
  inc state.memoryList.revision

proc followMemoryLook*(state: var AppState) =
  ## Once a frame: a look whose folder's drive has not answered for
  ## `StallAfter` has that folder's files said "not answering" (never gone),
  ## and the folders after it looked at by a new job; the one held is left
  ## (cancelled), and what it posts if its drive answers is still taken.
  if state.memoryLooks.len == 0: return
  let job = state.memoryLooks[^1]
  let info = state.jobs.info(job)
  if info.isNone or info.get.state != jsRunning or
      info.get.notAnsweringFor < StallAfter: return
  let i = int(info.get.progress.done)
  if i notin 0 ..< state.lookGiven.len: return
  var docs = initHashSet[string]()
  for f in state.lookGiven[i].files: docs.incl f.doc
  for r in state.memoryList.records.mitems:
    if r.doc in docs and r.looking: (r.looking, r.silent) = (false, true)
  inc state.memoryList.revision
  discard state.jobs.cancel(job)
  let rest = state.lookGiven[i + 1 .. ^1]
  state.lookGiven.setLen 0
  state.lookAt(rest)

proc takeMemoryList*(state: var AppState; m: sink Msg) =
  ## What the listing read. A list asked before the database was replaced is not applied:
  ## its content ids are row ids of the database that was.
  if m.job != state.memoryExpect or state.memoryExpect == NoJob: return
  state.memoryExpect = NoJob
  var records = move m.records
  # Whether each file is where it was seen: on a job, folder by folder, so
  # that a drive that does not answer holds none of the listing
  # (`followMemoryLook`).
  var at = initTable[string, int]()
  var folders: seq[LookFolder]
  for r in records:
    if r.looking:
      let dir = r.path.parentDir
      if dir notin at:
        at[dir] = folders.len
        folders.add (dir, @[])
      folders[at[dir]].files.add (r.doc, r.path, r.identity.size)
  folders.sort(proc (a, b: LookFolder): int = cmp(a.folder, b.folder))
  for r in records: state.memoryRetired.excl r.doc
  state.memoryList = MemoryList(records: records, problems: move m.listProblems,
    listed: true, revision: state.memoryList.revision + 1)
  state.memoryLooks.setLen 0
  state.lookAt(folders)

proc sayWriteFailed(state: var AppState; path, failed: string) =
  ## A write of what is remembered failed: said once until a write is made (`writeSaid`).
  if not state.writeSaid:
    state.writeSaid = true
    let name = if path.len > 0: path.extractFilename else: "file memory"
    state.log.add(sevWarning, name, "What is remembered " & (if path.len > 0: "about " &
      name & " " else: "") & "cannot be written (" & failed & "): it is kept for this " &
      "session; the next change tries again.")

proc takeTheirs(state: var AppState; c: int64; theirs: EditLists) =
  ## Another program (a second viewSEG) wrote content `c`'s edits: what both kept is kept
  ## (`merged`, from what this run last knew the row to hold), shown on the files bound to it
  ## (or kept with its parked edits), written back when it differs from theirs, and said.
  template b: untyped = state.bound[c]
  let at = state.boundPath(ContentId(c))
  if at < 0:
    if c in state.parked:
      let now = merged(b.base, state.parked[c].kept, theirs)
      if now != state.parked[c].kept: state.parked[c].adopt(now)
      b.savedRev = if now == theirs: state.parked[c].keptRevision else: -1
    b.base = theirs
    return
  let path = state.remembered[at].path
  let name = path.extractFilename
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let now = merged(b.base, e.kept, theirs)
  b.base = theirs
  if now != e.kept: e.adopt(now)
  b.savedRev = if now == theirs: e.keptRevision else: -1
  state.log.add(sevInfo, name, "Another viewSEG changed the edits remembered for " & name &
    " meanwhile; both are kept: " & keptWords(e.kept) & " now.")
  state.editsChanged(path)

proc takeEditsWritten(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  ## What an edits write came to (`writeEdits`): the revision it made, and what the row holds
  ## now (the base of the next merge); another program's write first (`ewConflict`: merged,
  ## `takeTheirs`; a row this version cannot read is left as it is); the content gone
  ## (`ewGone`: another program forgot it: made again once, by its stamp, with these edits,
  ## and said).
  let c = int64(w.content)
  if c notin state.bound or state.bound[c].writing != ans.request: return
  template b: untyped = state.bound[c]
  b.writing = NoRequest
  if failed.len > 0:
    b.savedRev = b.sentRev # (tried again at the next change, not every frame)
    if not b.failSaid:
      b.failSaid = true
      state.sayWriteFailed(w.path, failed)
    return
  let res = ans.results[0].edits
  case res.outcome
  of ewWritten:
    (b.revision, b.base, b.savedRev, b.failSaid) = (res.revision, b.sent, b.sentRev, false)
    state.writeSaid = false
  of ewConflict:
    b.revision = if res.stored.isSome: res.stored.get.revision else: 0
    var theirs = EditLists()
    if res.stored.isSome:
      var problems: seq[string] = @[]
      theirs = readRow(res.stored.get, problems)
      b.extra = res.stored.get.extra
      if problems.len > 0:
        b.unreadable = true
        let name = if w.path.len > 0: w.path.extractFilename else: "a file"
        state.log.add(sevWarning, name, "Another viewSEG wrote what is remembered about " &
          name & " in a form this version cannot read (" & problems[0] & "): it is left " &
          "as it is, and the edits shown are kept for this session only.")
        return
    state.takeTheirs(c, theirs)
  of ewGone:
    let at = state.boundPath(w.content)
    if b.remade or at < 0:
      b.savedRev = b.sentRev
      state.sayWriteFailed(w.path, "its record was removed")
    else:
      b.remade = true
      template r: untyped = state.remembered[at]
      let name = r.path.extractFilename
      if not b.goneSaid:
        b.goneSaid = true
        state.log.add(sevInfo, name, name & "'s record was removed by another viewSEG; it " &
          "is remembered again with the edits shown here.")
      let full = if r.identity.fullKnown: some(r.identity.full) else: none(uint64)
      let e = state.editsAt(r.path)
      let id = state.records.send(writeRequest(state.storeFor(r.path), @[makeOp(
        r.identity.size, r.identity.quick, full, 0, nsOf(getTime()), r.path, name,
        nsOf(r.modified), e.kept, b.extra)]))
      if id != NoRequest:
        b.writing = id # (no other write of it meanwhile)
        state.recRequests[uint64(id)] = RecWrite(kind: rwRemake, content: w.content,
          path: r.path, sent: e.kept, sentRev: e.keptRevision)

func awaitsContent(r: Remembered): bool {.inline.} =
  r.state == rsNew and r.content == NoContent

proc finishPickMake(state: var AppState; ans: Answer; failed, key: string): bool =
  # Use the same binding rule as takeMade, including the make request for this path.
  result = failed.len > 0 or ans.results.len == 0
  for path in state.verdicts.makingPaths(ans.request, key):
    let i = state.rememberedAt(path)
    if result:
      let why = if failed.len > 0: failed else: "no answer"
      state.verdicts.dropPending(path, "the file's content could not be made (" & why & ")",
        state.log)
    elif state.remembered[i].making != ans.request or
        not state.remembered[i].awaitsContent:
      state.verdicts.dropPending(path, "the file changed before its verdict could be written",
        state.log)
    else:
      state.verdicts.made(path, state.records, ans.store, ans.results[0].id, state.log)

proc takeMade(state: var AppState; w: RecWrite; ans: Answer; failed: string; key = "") =
  ## A content made for a file with its first edits (`makeContent`), or made again after
  ## another program removed it: the files waiting for it are bound to it, its hash of every
  ## byte given or taken, the choice of what it is treated as handed over; a content that had
  ## edits already (another program's) is merged as a conflict is.
  if state.finishPickMake(ans, failed, key):
    for i in 0 ..< state.remembered.len:
      if state.remembered[i].making == ans.request:
        state.remembered[i].making = NoRequest
        state.remembered[i].state = rsSession
    if w.kind == rwRemake and int64(w.content) in state.bound:
      state.bound[int64(w.content)].writing = NoRequest
    state.sayWriteFailed(w.path, if failed.len > 0: failed else: "no answer")
    return
  let res = ans.results[0]
  let id = res.id
  var b = Bound(savedRev: -1)
  if w.kind == rwRemake:
    if not state.bound.pop(int64(w.content), b): return
    for x in state.remembered.mitems:
      if x.content == w.content: x.content = id
    var e: FileEdits
    if state.parked.pop(int64(w.content), e): state.parked[int64(id)] = move e
  else:
    var made: seq[int] = @[]
    for i in 0 ..< state.remembered.len:
      template r: untyped = state.remembered[i]
      if r.making == ans.request:
        r.making = NoRequest
        if r.awaitsContent:
          (r.state, r.content) = (rsConfirmed, id)
          made.add i
    if made.len == 0: return
    if int64(id) in state.bound: b = state.bound[int64(id)]
    var seen: seq[WriteOp] = @[]
    for i in made:
      template r: untyped = state.remembered[i]
      if r.path != w.path: # (a path that shares its edits: seen too, so its stamp confirms it)
        seen.add sightingOp(id, r.path, r.path.extractFilename, nsOf(r.modified),
          nsOf(getTime()))
      if r.identity.fullKnown:
        discard state.sendRecords(@[fullOp(id, r.identity.full)], rwOther, id, r.path)
      else: state.hashFile(i)
      if state.treatParts.getOrDefault(r.path) != {}: state.storeTreat(id, r.path)
    if seen.len > 0: discard state.sendRecords(seen, rwOther, id)
  b.writing = NoRequest
  if w.sentRev == -2: # (made for a choice alone: no edits written with it)
    state.bound[int64(id)] = b
  else:
    case res.edits.outcome
    of ewWritten:
      (b.revision, b.base, b.savedRev) = (res.edits.revision, w.sent, w.sentRev)
      state.bound[int64(id)] = b
    of ewConflict:
      b.revision = if res.edits.stored.isSome: res.edits.stored.get.revision else: 0
      state.bound[int64(id)] = b
      var theirs = EditLists()
      if res.edits.stored.isSome:
        var problems: seq[string] = @[]
        theirs = readRow(res.edits.stored.get, problems)
        state.bound[int64(id)].extra = res.edits.stored.get.extra
      state.takeTheirs(int64(id), theirs)
    of ewGone:
      state.bound[int64(id)] = b
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == id: state.linkSame(i)

proc joinInto(state: var AppState; dup, keep: ContentId; path: string) =
  ## Content `dup` turned out to have the hash of every byte of `keep` (two rows of one
  ## content: made before either hash was known): the store thread joins them in one write
  ## (`joinContents`), and the files of `dup` are bound to `keep` once it has (`takeJoinedEdits`).
  ## No write of `dup`'s edits is handed over meanwhile.
  if int64(dup) in state.bound:
    if state.bound[int64(dup)].joining: return
    state.bound[int64(dup)].joining = true
  let id = state.records.send(writeRequest(state.storeFor(path), @[joinOp(dup, keep,
    nsOf(getTime()))]))
  if id != NoRequest:
    state.recRequests[uint64(id)] = RecWrite(kind: rwJoin, content: dup, other: keep,
      path: path)

proc takeJoinedEdits(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  ## Two contents of one hash joined (`joinInto`): the files bound to the one that went are
  ## bound to the one kept, with the joined edits (said in one line when they differed); the
  ## files already bound to that one share their edits now (`link`).
  let dup = int64(w.content)
  let keep = int64(w.other)
  if ans.results.len == 0 or failed.len > 0 or not ans.results[0].join.done:
    if dup in state.bound: state.bound[dup].joining = false
    return
  let j = ans.results[0].join
  var joined = EditLists()
  var problems: seq[string] = @[]
  if j.edits.isSome: joined = readRow(j.edits.get, problems)
  var b = Bound(savedRev: -1)
  discard state.bound.pop(dup, b)
  b.joining = false
  var e: FileEdits
  if state.parked.pop(dup, e): state.parked[keep] = move e
  var said = false
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == ContentId(dup):
      state.remembered[i].content = ContentId(keep)
      template fe: untyped = state.edits.mgetOrPut(state.keyOf(state.remembered[i].path),
        FileEdits())
      let now = merged(b.base, fe.kept, joined)
      if now != fe.kept:
        fe.adopt(now)
        state.editsChanged(state.remembered[i].path)
      if j.differed and not said:
        said = true
        let name = state.remembered[i].path.extractFilename
        state.log.add(sevInfo, name, name & " holds the content remembered under another " &
          "name too: their edits are joined, " & keptWords(now) & " now.")
  for i in 0 ..< state.remembered.len: # (a file being checked against the row that went)
    template r: untyped = state.remembered[i]
    if r.candidates.anyIt(it.id == ContentId(dup)):
      r.candidates.keepItIf(it.id != ContentId(dup))
      if r.state == rsChecking and r.candidates.len == 0: state.becomeNew(i)
  if keep notin state.bound:
    state.bound[keep] = Bound(savedRev: -1)
  template k: untyped = state.bound[keep]
  if j.edits.isSome:
    (k.revision, k.base, k.extra) = (j.edits.get.revision, joined, j.edits.get.extra)
  k.savedRev = -1 # (written if what is shown differs from what was joined)
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == ContentId(keep): state.linkSame(i)

proc takeGatherWritten(state: var AppState; ans: Answer) =
  ## What the write of an edit made on a gather came to: the files open in this run
  ## take their part as their own write's (`takeEditsWritten`, `takeMade`); a refusal is said.
  var said = ""
  let w = state.gatherEdits.taken(ans, state.edits, state.parked, said)
  if said.len > 0: state.log.add(sevWarning, w.source, said)
  var waiting: seq[int] # (the files made in it: each takes its own content, `takeMade`)
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].making == ans.request: waiting.add i
  for n, e in w.entries:
    let one = Answer(store: ans.store, request: ans.request, kind: ans.kind,
      results: if n < w.results.len: @[w.results[n]] else: @[])
    let failed = if one.results.len > 0 and one.results[0].failed.len > 0:
      one.results[0].failed else: w.failed
    for i in waiting:
      state.remembered[i].making = if state.keyOf(state.remembered[i].path) == e.key and
        state.remembered[i].making in [ans.request, NoRequest]: ans.request else: NoRequest
    if e.opened and failed == NotWhole:
      discard state.finishPickMake(one, failed, e.key)
      for x in state.remembered.mitems:
        if x.making == ans.request: x.making = NoRequest
      if int64(e.content) in state.bound: state.bound[int64(e.content)].writing = NoRequest
    elif e.opened and e.make:
      state.takeMade(RecWrite(kind: rwMake, path: e.path, sent: e.sent, sentRev: e.sentRev), one,
        failed, e.key)
    elif e.opened: state.takeEditsWritten(RecWrite(kind: rwEdits, content: e.content,
      path: e.path), one, failed)
    state.editsChanged(e.path)
  # Paths can leave their file group while the batch is in flight.
  for path in state.verdicts.makingPaths(ans.request, ""):
    state.verdicts.dropPending(path, "the file changed before its verdict could be written",
      state.log)

proc takeWriteAnswer(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  # Dispatches a matched store answer using the saved request kind. Updates bindings and
  # edits, handles joins and list writes, and handles refusals.
  case w.kind
  of rwEdits: state.takeEditsWritten(w, ans, failed)
  of rwMake, rwRemake: state.takeMade(w, ans, failed)
  of rwTreat, rwOther:
    if failed.len > 0: state.sayWriteFailed(w.path, failed)
    else:
      for r in ans.results:
        if r.full.outcome == sfDuplicate and r.full.other.isSome and
            w.content != NoContent and r.full.other.get != w.content:
          state.joinInto(w.content, r.full.other.get, w.path)
  of rwJoin: state.takeJoinedEdits(w, ans, failed)
  of rwLists: state.lists.written(ans, failed, state.log)
  of rwGather: state.takeGatherWritten(ans)
  of rwChanged:
    for row in ans.rows:
      let c = int64(row.id)
      if c in state.bound and state.bound[c].writing == NoRequest and row.edits.isSome and
          row.edits.get.revision != state.bound[c].revision:
        state.bound[c].revision = row.edits.get.revision
        var problems: seq[string] = @[]
        var outside = 0
        state.takeTheirs(c, row.edits.get.toEditLists(problems, high(int), outside))

proc pinHeld*(state: var AppState; held: JobHeld) =
  ## Keep the job's output alive until its work returns. Ignore `NoJob` and nil pins.
  state.holdRef(held.job, held.pin)

proc pinHeld*(state: var AppState; pins: seq[JobHeld]) =
  ## Keep each job's output alive until that job's work returns.
  for held in pins: state.pinHeld(held)

proc dropShotTableView*(state: var AppState) =
  ## Cancel the table's jobs and discard its view, history, follow slot, map layer and
  ## row selection when the project or database changes.
  state.follow.drop(ShotTableLogId)
  let at = state.survey.layers.findShotLog(ShotTableLogId)
  if at >= 0: discard state.survey.layers.remove(state.survey.layers.layers[at].id)
  if state.shotRows.log == ShotTableLogId:
    state.shotRows = ShotRows(revision: state.shotRows.revision + 1)
  state.shotTable.forgetShotTable(state.jobs)
  inc state.shotLogsRev

type DropOldJoins* = proc (state: var AppState) {.nimcall.}
  ## Clears stale joins: closes a joined file no panel shows, checks again the records of
  ## files that were not joined, drains project moves and reopens shown files with their
  ## own keys.

proc takeRecords*(state: var AppState; m: sink Msg; dropOldJoins: DropOldJoins)

type
  SourceProblem = enum
    spNone, spChanged, spUnknown

  MarkSource = object
    path: string
    fileTrace: int = -1
    remembered: int = -1
    content: ContentId
    stamp: Stamp
    standing: FileStanding = fsSession
    problem: SourceProblem
    why: string

when defined(testPickCount):
  var rememberedVisits* {.threadvar.}: int ## Remembered entries inspected for source marks.

func openMarkSource(state: AppState; r: int): MarkSource =
  result = MarkSource(remembered: r)
  if r >= 0:
    when defined(testPickCount):
      {.cast(noSideEffect).}:
        inc rememberedVisits
    let file {.cursor.} = state.remembered[r]
    result.content = file.content
    result.stamp = Stamp(size: file.identity.size, quick: file.identity.quick,
      modified: nsOf(file.modified))
    result.standing =
      if file.verifying: fsIdentifying
      else:
        case file.state
        of rsConfirmed: fsConfirmed
        of rsNew: fsNew
        of rsReading, rsLookingUp, rsChecking: fsIdentifying
        of rsSession: fsSession

func sourceMarks(state: AppState; look: SourceLook): MarkSource =
  result = state.openMarkSource(state.rememberedAt(look.path))
  if result.remembered >= 0:
    let file {.cursor.} = state.remembered[result.remembered]
    if file.state != rsReading and (file.state != rsSession or file.stamped) and
        not look.showsOpen(file.identity):
      result.problem = spChanged
  else:
    let content = state.gatherEdits.contentFor(look)
    if content.isNone:
      result.problem = spChanged
    elif content.get != NoContent:
      result.standing = fsConfirmed
      result.content = content.get
    else:
      result.problem = spUnknown

func unknownMarkWords(standing: SourceStanding): string =
  case standing
  of ssUnconfirmed:
    "not yet known to be a remembered content: open it to check (command open file), " &
      "call wait and send it again"
  of ssNothing:
    "has no content in the records database yet: open it (command open file) and send it again"
  of ssChanged, ssRemembered:
    "is not known to this gather: open it (command open file) and send it again"
  of ssUnread, ssNotLooked: ""

func sourceLookupWhy(look: SourceLook): string =
  if look.why.len > 0:
    result = look.why
  else:
    result = "this gather could not look up the source in the records database"

func markNote(source: MarkSource; look: SourceLook): string =
  case source.problem
  of spChanged:
    result = "gather again"
  of spUnknown:
    case look.standing
    of ssUnread, ssNotLooked: result = look.sourceLookupWhy
    else: result = unknownMarkWords(look.standing)
  of spNone:
    case source.standing
    of fsConfirmed: discard
    of fsNew: result = "no content in the records database yet"
    of fsIdentifying: result = IdentifyingMarkWords
    of fsSession: result = "nothing is remembered in this run"

func sourceMarkTarget(state: AppState; gather: Session; trace: int): MarkSource =
  let g = if trace < gather.base: -1 else: trace - gather.base
  let f = gather.gatherSourceIndex(g)
  let looks {.cursor.} = state.gatherSources.sourcesOf(gather.path)
  let ft = gather.gatherSourceTrace(g)
  if ft < 0 or f notin 0..<looks.len: return MarkSource()
  let look {.cursor.} = looks[f]
  result = state.sourceMarks(look)
  result.path = look.path
  result.stamp = Stamp(size: look.identity.size, quick: look.identity.quick,
    modified: nsOf(look.modified))
  result.fileTrace = ft
  let name = look.path.extractFilename
  case result.problem
  of spNone: discard
  of spChanged:
    result.why = name & " has changed on disk since this gather read it: gather again"
  of spUnknown:
    result.why = case look.standing
      of ssUnconfirmed: name & " is " & unknownMarkWords(look.standing)
      of ssUnread, ssNotLooked:
        "what is remembered of " & name & " is not known (" & look.sourceLookupWhy & ")"
      of ssNothing, ssChanged, ssRemembered: name & " " & unknownMarkWords(look.standing)

when defined(testPickCount):
  var sourceResolutions* {.threadvar.}: int ## Gather contents resolved on this thread in tests.

proc gatherContent(source: MarkSource): ContentId =
  when defined(testPickCount):
    inc sourceResolutions
  if source.problem == spNone and source.standing == fsConfirmed:
    result = source.content

proc pickVerdict*(state: var AppState; cmd: Command) =
  ## Keep a verdict with the panel's picks on the source file trace. Only an open
  ## source can start making its first content.
  let k = state.findPanel(cmd.panel)
  let i = if k < 0: -1 else: state.shownFile(k)
  let file = if i < 0: nil else: state.sessions[i]
  let source =
    if file.isNil: MarkSource()
    elif file.gathered: state.sourceMarkTarget(file, cmd.trace)
    else: state.openMarkSource(state.rememberedAt(file.path))
  let path = if file.isNil or file.gathered: source.path else: file.path
  let target = markTarget(state.inProject, state.tableAccess.store, state.recordsState,
    state.recordsWhy, cmd.panel, k >= 0, file, source.standing, source.content,
    i >= 0 and state.panels[k].layers[0].display.firstBreaks, i >= 0 and state.breaksIndex(k) >= 0,
    (if i < 0: FirstBreaks() else: state.shownBreaks(k)), path, source.fileTrace, source.why)
  let why = state.verdicts.verdict(state.records, cmd, target, nsOf(getTime()))
  if why.len > 0:
    state.ignore(cmd, why)
  else:
    if file.gathered:
      let label = target.traceWords(cmd.trace)
      state.log.add(sevInfo, "first breaks", "Pick verdict on " & label & ".")
    if source.standing == fsNew:
      let r = source.remembered
      state.makeContent(r)
      state.verdicts.awaitContent(path, state.keyOf(path), state.remembered[r].making,
        state.log)

proc handPickWhy*(state: AppState; k: int): string =
  ## Why panel index `k` cannot keep hand picks, or empty when it can.
  let i = if k < 0: -1 else: state.shownTraces(k)[0]
  let file = if i < 0: nil else: state.sessions[i]
  handWhy(state.inProject, state.tableAccess.store, state.recordsState, state.recordsWhy,
    state.records, file)

func handSource(state: AppState; file: Session; trace: int): MarkSource =
  if file.gathered:
    result = state.sourceMarkTarget(file, file.base + trace)
    if result.problem == spUnknown:
      result.why = "Open " & result.path.extractFilename & " and try again."
  else:
    result = state.openMarkSource(state.rememberedAt(file.path))
    (result.path, result.fileTrace) = (file.path, trace)

proc handPick*(state: var AppState; cmd: Command) =
  ## Keeps or removes the user's picks, using the content and trace of each source file.
  let k = state.findPanel(cmd.pickPanel)
  let why = if cmd.origin != coWindow: "Only the user can make or remove hand picks."
            else: state.handPickWhy(k)
  if why.len > 0:
    state.ignore(cmd, why)
  else:
    let (i, traces) = state.shownTraces(k)
    let file = state.sessions[i]
    let at = nsOf(getTime())
    var batches: OrderedTable[int64, HandBatch]
    var newFile: HandBatch
    var newSource: MarkSource
    var newCount, skipped = 0
    var firstWhy = ""
    for pick in cmd.handPicks:
      let trace = if pick.trace < file.base: -1 else: pick.trace - file.base
      let dead = state.cachedEffective(k).killed.binarySearch(trace) >= 0 or
        state.editsOf(k).has(teKilled, trace)
      var reason = file.handTraceWhy(trace, traces, pick.fileMs, dead)
      if reason.len == 0:
        let source = state.handSource(file, trace)
        reason = source.why
        if reason.len == 0:
          let stamp = LookupItem(path: source.path, stamp: source.stamp)
          case source.standing
          of fsConfirmed:
            batches.mgetOrPut(int64(source.content), HandBatch()).add(
              source.fileTrace, pick.fileMs, at, stamp)
          of fsNew:
            if pick.fileMs.isSome or state.verdicts.holdsHand(source.path): # else none to remove
              if file.gathered:
                reason = source.path.extractFilename & " is not yet kept in the records database."
              else:
                newSource = source
                newFile.add(source.fileTrace, pick.fileMs, at, stamp)
                inc newCount
          of fsIdentifying:
            reason = source.path.extractFilename & " is still being identified. Try again."
          of fsSession:
            reason = "The trace's source is unavailable in the records database."
      if reason.len > 0:
        inc skipped
        if firstWhy.len == 0: firstWhy = reason
    if newCount > 0:
      let (path, r) = (newSource.path, newSource.remembered)
      state.verdicts.queueHand(path, file.name, newFile)
      state.makeContent(r)
      state.verdicts.awaitContent(path, state.keyOf(path), state.remembered[r].making, state.log)
    for content, batch in batches.mpairs:
      let failed = state.verdicts.keep(state.records, state.tableAccess.store,
        ContentId(content), move(batch), file.name)
      if failed.len > 0: state.ignore(cmd, failed)
    if skipped > 0:
      state.ignore(cmd, cmd.handPicks.skippedWords(skipped, firstWhy))

proc shownPickMarks*(state: AppState; panel: int): PickMarks =
  ## Marks of the shown record or gather, or why they cannot be read. Ready gather
  ## sources stay visible during other sources' first reads. Notes name unavailable
  ## sources with their standing or read failure. `panel` is the panel index.
  let store = state.pickMarksStore()
  let target = state.pickReadTarget(panel, store)
  if target.whyNot.len > 0:
    result = unavailableMarks(target.whyNot)
  elif target.gather.isNil:
    result = state.verdicts.marksFor(store, target.content)
  else:
    let looks {.cursor.} = state.gatherSources.sourcesOf(target.gather.path)
    var contents = newSeq[ContentId](looks.len)
    var reasons: Table[int, string]
    for i, look in looks:
      let source = state.sourceMarks(look)
      contents[i] = source.gatherContent
      reasons[i] = source.markNote(look)
    result = state.verdicts.gatherMarks(store, target.gather, contents, reasons)

proc replacedPick*(state: AppState; panel: PanelId; trace: int): Replaced =
  ## The agent's stored mark on survey-wide trace `trace` of the record `panel` shows, from
  ## the marks last read for its source. It is unknown while a write for the same content and
  ## file trace is outstanding, or when the marks are being read or are unavailable.
  let k = state.findPanel(panel)
  let i = if k < 0: -1 else: state.shownFile(k)
  if i < 0: return Replaced()
  let file = state.sessions[i]
  if trace < file.base: return Replaced()
  let store = state.pickMarksStore()
  var fileTrace = trace - file.base
  var content = NoContent
  if file.gathered:
    let source = state.sourceMarkTarget(file, trace)
    if source.why.len > 0 or source.standing != fsConfirmed: return Replaced()
    fileTrace = source.fileTrace
    content = source.content
  else:
    content = state.pickReadTarget(k, store).content
  if state.verdicts.waitsOn(content, fileTrace): return Replaced()
  result = state.verdicts.agentMarkAt(store, content, fileTrace, fresh = true)

proc followPickMarks(state: var AppState) =
  ## Follow confirmed contents and bind each shown gather to its sources for the overlay.
  let store = state.pickMarksStore()
  var shown: HashSet[int64]
  var gathers: HashSet[int]
  for panel in 0..<state.panels.len:
    let target = state.pickReadTarget(panel, store)
    if target.content != NoContent:
      shown.incl int64(target.content)
    elif not target.gather.isNil:
      gathers.incl int(target.gather.id)
  var inputs: GatherFollow
  if gathers.len > 0:
    let looks = state.gatherSources.bindingRevision
    let edits = state.gatherEdits.contentRevision
    let remembered = state.remembered.revision
    if state.verdicts.resumeGather(state.records, store, gathers, shown, looks, edits,
        remembered): return
    inputs = initGatherFollow(gathers, shown, looks, edits, remembered)
    for id in gathers:
      let gather = state.sessions[state.findSession(SessionId(id))]
      let sources {.cursor.} = state.gatherSources.sourcesOf(gather.path)
      var contents = newSeq[ContentId](sources.len)
      var changed = false
      for i, look in sources:
        let source = state.sourceMarks(look)
        changed = changed or source.problem == spChanged
        contents[i] = source.gatherContent
        if contents[i] != NoContent: shown.incl int64(contents[i])
      inputs.addGather(gather, contents, changed)
  state.verdicts.followMarks(state.records, store, shown, inputs)

proc followRecords*(state: var AppState) =
  ## Reconcile the shown marks and hand over the frame's accumulated edits.
  state.followPickMarks()
  state.storeEdits()

proc takePickWrite(state: var AppState; m: Msg): bool {.inline.} =
  m.kind == mkRecordsDone and state.verdicts.written(m.recAnswer, state.log)

proc takeStagedPickWrites(state: var AppState) =
  # A database switch can happen while drainInbox is still processing its current mail.
  if state.verdicts.writesInFlight:
    for m in state.mail: discard state.takePickWrite(m)

proc takePostedPickWrites(state: var AppState) =
  state.takeStagedPickWrites()
  if state.verdicts.writesInFlight:
    var got: seq[Msg] = @[]
    state.inbox.drainInto(got)
    for m in got.mitems:
      if not state.takePickWrite(m): state.heldMail.add move m

proc takePickAnswer(state: var AppState; m: var Msg): bool =
  case m.kind
  of mkRecordsDone: result = state.takePickWrite(m)
  of mkRecordsPage:
    let content = state.verdicts.readContent(m.recAnswer)
    if content != NoContent:
      state.verdicts.takeRead(content, move m.recAnswer)
      result = true
  else: discard

proc takeStoreChange(state: var AppState; ch: StoreChange) =
  state.verdicts.changed(ch)
  if not state.mapCounts.isNil: state.mapCounts.noteChanged(ch.store)
  if not state.mapFold.isNil: state.mapFold.noteChanged(ch.store)
  if ch.store == state.recordsStore and state.recordsOn:
    var ids: seq[ContentId] = @[]
    for c in state.bound.keys:
      if ch.overflow or ContentId(c) in ch.ids: ids.add ContentId(c)
    if ids.len > 0:
      let id = state.records.send(contentsRequest(state.recordsStore, ids))
      if id != NoRequest: state.recRequests[uint64(id)] = RecWrite(kind: rwChanged)
  ## Apply store status, read and write replies, and changes made by another program.
  ## An empty held-survey answer calls `dropOldJoins` to clear stale file joins.

const HandOverWait* = initDuration(seconds = 2)
  ## The longest wait to hand over pending edits when the project or records database changes.

proc handOverRecords*(state: var AppState; wait: Duration;
    dropOldJoins: DropOldJoins; projectChanging = false): seq[string] =
  ## Queue pending edits and return the file names whose writes remain unconfirmed.
  ## With no active store, return immediately with no names. On quit or a project switch,
  ## all retries share one deadline (`HandOverWait` for a project switch). Process store
  ## replies as usual, including merges and retries. Keep other mail in `heldMail` for
  ## the next `drainInbox`. Poll the inbox on the UI thread, sleeping 1 ms when empty.
  ## Wait for pick writes too. When the project changes, report pick changes still
  ## waiting for a file's content.
  if projectChanging: state.verdicts.dropPending("the project changed", state.log)
  state.takeStagedPickWrites()
  if not state.recordsOn: return
  let deadline = getMonoTime() + wait
  var got: seq[Msg] = @[]
  while true:
    state.storeEdits()
    var waiting = false
    for w in state.recRequests.values:
      if w.kind in {rwEdits, rwMake, rwRemake, rwJoin}: waiting = true
    if (not waiting and not state.verdicts.writesInFlight and state.unwritten.len == 0) or
        getMonoTime() >= deadline or
        not state.recordsOn:
      break
    state.inbox.drainInto(got)
    if got.len == 0: sleep 1
    for m in got.mitems:
      if m.kind in {mkRecordsState, mkRecordsLookedUp, mkRecordsWritten, mkRecordsChanged,
          mkRecordsPage, mkRecordsPlan, mkRecordsDone}:
        state.takeRecords(move m, dropOldJoins)
      else: state.heldMail.add move m
  result = state.unwritten

proc forgetFileMemory*(state: var AppState; dropOldJoins: DropOldJoins) =
  ## Hand pending edits to the store, waiting at most `HandOverWait`, report unconfirmed writes,
  ## then clear local edits and bindings so the next project looks up its files afresh.
  state.sayUnwritten(state.handOverRecords(HandOverWait, dropOldJoins, projectChanging = true),
    "before the project changed", stderrToo = false)
  state.edits.clear()
  state.editKey.clear()
  inc state.editsMoved
  state.remembered.clear()
  state.bound.clear()
  state.parked.clear()

proc rebindRecords(state: var AppState) =
  # Content ids belong to the old database. Look up open files again and keep edits visible.
  state.remembered.clear()
  state.bound.clear()
  state.parked.clear()
  for s in state.sessions:
    if not s.derived: state.identify(s)

proc adoptRecords*(state: var AppState; dropOldJoins: DropOldJoins; force = false) =
  ## Switch to `recordsWanted` if it differs from the open database. Hand pending edits
  ## to the old store before closing it, then rebind open files to the new store.
  ## Stop tracking pending pick changes even when no edit had to wait for a reply. While
  ## the choice of a database from a missing folder is pending, leave the store closed.
  ## After an import, `force` reopens even the same path and skips the hand-over because
  ## the import already closed or replaced the file.
  if state.records.isNone: return
  let waiting = state.dbFind.waits(state.project.dir)
  let path = if waiting: "" else: state.recordsWanted
  if not waiting and (path.len == 0 or (not force and path == state.recordsPath)): return
  let kind = if path == state.userRecordsPath: skUser else: skProject
  if not force:
    state.sayUnwritten(state.handOverRecords(HandOverWait, dropOldJoins),
      "before the records database changed", stderrToo = false)
  state.dropShotTableView()
  if state.recordsStore != NoStore: discard state.records.closeStore(state.recordsStore)
  state.takePostedPickWrites()
  state.recordsPath = path
  if waiting:
    (state.recordsStore, state.recordsState, state.recordsWhy, state.recordsSaid) =
      (NoStore, ssClosed, "", false)
    state.lists.restart(NoStore, false)
    state.verdicts.restart(state.log)
    return
  (state.recordsState, state.recordsWhy, state.recordsSaid) = (ssOpening, "", false)
  state.recordsStore = state.records.openStore(path, kind, stamp = if kind == skUser:
    OpenStamp() else: OpenStamp(folder: state.project.dir, name: state.project.doc.name,
    at: nsOf(getTime())))
  state.lists.restart(state.recordsStore, kind == skProject)
  state.verdicts.restart(state.log)
  if state.recordsStore == NoStore:
    (state.recordsState, state.recordsWhy) = (ssUnavailable, "the store thread has stopped")
  if state.sessions.len > 0 or state.remembered.len > 0: state.rebindRecords()

proc reopenIfImportClosed*(state: var AppState; store: StoreId; dropOldJoins: DropOldJoins) =
  ## Reopen after a late import close only for the expected store and project folder.
  ## A running import defers the reopen to its completion. Clear the request before
  ## forcing the database open again.
  if not state.importReopenOnClose or state.importHold: return
  if store != state.importReopenStore or store == NoStore: return
  if state.project.dir != state.importFolder or state.importFolder.len == 0: return
  state.importReopenOnClose = false
  state.adoptRecords(dropOldJoins, force = true)

proc takeRecords(state: var AppState; m: sink Msg; dropOldJoins: DropOldJoins) =
  case m.kind
  of mkRecordsState:
    let st = m.recStatus
    # A late close can open a new store. Compare ids after the reopen so the old
    # store's closed status cannot overwrite the new store's opening status.
    if st.state == ssClosed: state.reopenIfImportClosed(st.store, dropOldJoins)
    if st.store == state.recordsStore and st.store != NoStore:
      (state.recordsState, state.recordsWhy) = (st.state, st.why)
      if st.state in {ssReady, ssReadOnly}:
        state.pinHeld(state.shotTable.loadShotTable(state.jobs, state.tableAccess))
        state.recordsPage.autoLook(state.jobs, state.inbox.poster, state.recordsAccess,
          state.settings.recordsAgeDays, state.spared)
      if state.lists.takeStatus(st):
        if st.stationMoves != state.project.doc.stationMoves:
          state.project.doc.stationMoves = st.stationMoves
          state.followMoves(false)
        if st.traceRules != state.project.doc.traceRules:
          state.adoptRuleBaseline(st.traceRules)
      if state.survey.waitingForHeldStore: state.askHeldSurvey()
      if st.state == ssUnavailable:
        if not state.recordsSaid:
          state.recordsSaid = true
          state.log.add(sevWarning, "file memory", "What is remembered about files cannot be " &
            "kept in this run: " & st.path & " cannot be opened (" & st.why & "). Edits are " &
            "kept for this session only.")
        for r in state.remembered.mitems: r.state = rsSession
  of mkRecordsLookedUp:
    let ans = m.recAnswer
    for i in 0 ..< state.remembered.len:
      if state.remembered[i].lookup == ans.request and ans.request != NoRequest:
        state.remembered[i].lookup = NoRequest
        if ans.kind == akOk and ans.lookups.len == 1: state.takeLookup(i, ans.lookups[0])
        else: state.lostRecords(i, ans.why)
        return
  of mkRecordsWritten, mkRecordsPage, mkRecordsDone:
    if m.kind == mkRecordsDone and state.recordsPage.takeCompacted(state.jobs,
        state.inbox.poster, state.log, state.recordsAccess, m.recAnswer, state.spared): return
    if state.takePickAnswer(m): return
    if m.kind == mkRecordsPage and not state.mapCounts.isNil:
      discard state.mapCounts.take(m.recAnswer)
    if m.kind == mkRecordsPage and not state.mapFold.isNil:
      discard state.mapFold.take(m.recAnswer)
    if m.kind == mkRecordsPage and state.jobCountPoll.take(state.records, m.recAnswer): return
    if m.kind == mkRecordsPage:
      if state.takeHeldAsk(m.recAnswer, dropOldJoins) or state.jobCounts.job.take(
          m.recAnswer): return
      for tab in state.jobCounts.tabs.mitems:
        if tab.take(m.recAnswer): return
    var w: RecWrite
    if not state.recRequests.pop(uint64(m.recAnswer.request), w): return
    var failed = ""
    if m.recAnswer.kind != akOk: failed = m.recAnswer.why
    for r in m.recAnswer.results:
      if failed.len == 0 and r.failed.len > 0: failed = r.failed
    state.takeWriteAnswer(w, m.recAnswer, failed)
  of mkRecordsChanged:
    state.takeStoreChange(m.recChange)
  else: discard

proc traceRuleWords*(state: AppState; id: int): seq[string] =
  ## What the project's trace rules hold for survey-wide trace `id`, one sentence for each
  ## (killed, polarity reversed, excluded from the plot's filters, filtered by its own
  ## filter), each "... from <UTC time> on by a project rule"; none when no rule holds, the
  ## file is not open or the trace is auxiliary. For the status bar and the Headers window,
  ## beside what the file's own edits say.
  let i = state.findTrace(id)
  if i < 0 or state.traceRules.len == 0: return
  let s = state.sessions[i]
  let t = id - s.base
  if s.filePtr != nil and s.filePtr[].hasKeys and t in 0 ..< s.filePtr[].len and
      isSeismic(s.filePtr[].index, t):
    result = state.traceRules.ruleWords(s.filePtr[].index.keys[t], utcWords)

proc keysHeld*(state: AppState; trace: int): tuple[keys: Option[TraceKeys]; busy: bool] =
  ## `keysInMemory`, copied only while no job has the file to itself (a job replaces its keys);
  ## `busy` when one has, and then no keys.
  result = (keys: none(TraceKeys), busy: false)
  let i = state.findTrace(trace)
  if i < 0: return
  let path = state.sessions[i].path
  if not state.jobs.hold(path):
    result.busy = true
    return
  result.keys = state.keysInMemory(trace)
  discard state.jobs.release(path)

proc restoreKept(state: var AppState; step: KeptStep; back: bool) =
  case step.kind
  of kuMoves:
    let live = if back: step.moveLive0 else: step.moveLive1
    let kept = if back: step.moveKept0 else: step.moveKept1
    let on = if back: step.moveOn0 else: step.moveOn1
    let docWas = state.project.doc.stationMoves
    state.moveOverlay = Overlay[StationMoves](on: on, value: live)
    state.project.doc.stationMoves = kept
    state.followMoves(kept != docWas)
  of kuRules:
    state.followRules(restoreTraceRules(state.ruleOverlay.value, state.project.doc.traceRules,
      state.ruleOverlay.on, step.ruleStep, back))
  of kuRoles:
    let live = if back: step.roleLive0 else: step.roleLive1
    let kept = if back: step.roleKept0 else: step.roleKept1
    if step.touchedKept:
      state.project.doc.vibRoles = kept
      state.projectChanged()
    state.project.vib.setRoles(state.project.doc.vibRoles, live)

proc undoKeptEdit*(state: var AppState): bool {.inline.} =
  ## Restores the previous live and kept copies of the last move, rule or plot-role edit
  ## recorded in the shared history.
  state.walkKeptHistory(true, false, listsEditProblem, restoreKept)

proc redoKeptEdit*(state: var AppState): bool {.inline.} =
  ## Restores the live and kept copies of the edit most recently undone in the shared history.
  state.walkKeptHistory(false, false, listsEditProblem, restoreKept)

proc undoTraceRules*(state: var AppState): bool {.inline.} =
  ## Undoes the newest trace-rule edit in the shared history, preserving moves and roles.
  state.walkKeptHistory(true, true, listsEditProblem, restoreKept)

proc redoTraceRules*(state: var AppState): bool {.inline.} =
  ## Redoes the most recently undone rule edit, preserving moves and roles in the redo history.
  state.walkKeptHistory(false, true, listsEditProblem, restoreKept)

proc keptListCommand*(state: var AppState; cmd: Command) =
  ## Applies a station-move or trace-rule command, or ignores it while the lists
  ## cannot be edited.
  let why = state.listsEditProblem()
  if why.len > 0: state.ignore(cmd, why)
  elif cmd.kind == ckStationMove: stationMove(state, cmd)
  else: traceRuleCommand(state, cmd)

proc traceRulesAction*(state: var AppState; cmd: Command) =
  ## Applies one Trace rules window action, or ignores a command that is not from
  ## that window, that the lists cannot take, or that names a stale revision.
  let why = state.listsEditProblem()
  if cmd.origin != coWindow:
    state.ignore(cmd, "the user does this in the Trace rules window")
  elif why.len > 0:
    state.ignore(cmd, why)
  elif cmd.rulesAction notin {traUndo, traRedo} and
      cmd.rulesRevision != state.rulesRevision:
    state.ignore(cmd, "the trace rules have changed, so select them again")
  else:
    case cmd.rulesAction
    of traUndo:
      if not state.undoTraceRules():
        state.ignore(cmd, "no trace-rule edit to undo")
    of traRedo:
      if not state.redoTraceRules():
        state.ignore(cmd, "no trace-rule edit to redo")
    of traRemove, traSetOn, traSetOff:
      let action = if cmd.rulesAction == traRemove: raRemove
                   elif cmd.rulesAction == traSetOn: raSetOn
                   else: raSetOff
      let writable = state.inProject and isProjectId(state.project.doc.id) and
        state.recordsStore != NoStore and state.recordsState == ssReady
      var edit = editRuleGroup(state.ruleOverlay.value, state.project.doc.traceRules,
        state.ruleOverlay.on, cmd.rulesKeys, action, writable)
      var step = edit.takeStep()
      if edit.problem.len > 0:
        state.ignore(cmd, edit.problem)
      elif step.isSome:
        state.log.add(sevInfo, "project", edit.words & ".")
        state.rememberRuleEdit(move step.get, cmd.origin)

proc submitTreat(state: var AppState; path: string; hashing: bool) =
  ## Starts the look-up of the content that keeps what the user forced for the file at `path`
  ## (`treatWork`), made when there is none.
  let job = state.jobs.submit(JobSpec(title: "Remember what " & path.extractFilename &
    " is treated as", lane: if hashing: jlHashes else: jlInteractive, auto: true),
    treatWork(path, state.recordsAccess, hashing, state.inbox.poster))
  state.treatJobs[path] = job
  state.memoryWork.add job

proc rememberTreat(state: var AppState; path: string) =
  ## Has the user's choice for the file at `path` kept with its content: at once for an open
  ## file bound to one (made first for a new one); once it is decided for an open file being
  ## checked (`confirm`, `becomeNew`); else by a look-up (`submitTreat`), unless one is under
  ## way for the file, whose answer hands over the choice as it is then.
  if not state.recordsOn: return
  let i = state.rememberedAt(path)
  if i >= 0 and state.remembered[i].state != rsSession:
    case state.remembered[i].state
    of rsConfirmed: state.storeTreat(state.remembered[i].content, path)
    of rsNew: state.makeContent(i)
    else: discard
  elif path notin state.treatJobs: state.submitTreat(path, hashing = false)

proc treatAs*(state: var AppState; cmd: Command) =
  ## `ckTreatAs`: forces, or gives back to the file, the kind and the order a file is treated as,
  ## and, when `stores` (not an agent's at change), has the choice remembered for the file (its
  ## document in the store, found by its identity, made on demand: `treatWork`).
  let path = canonical(cmd.treatPath)
  let words = state.checkingWords(path)
  if words.len > 0: # (a choice for a file not decided yet: on which content?)
    state.ignore(cmd, "its choice waits: " & words)
    return
  # a seismic file of the list, or one open: known to be there and to be seismic without a look
  # at the disk here
  let listed = state.files.find(path)
  if not (listed >= 0 and state.files.entries[listed].kind.isSeismic or
      state.sessions.anyIt(it.path == path and not it.derived)):
    state.ignore(cmd, path & " is not a seismic file listed in Files or open")
    return
  let kept = stores(cmd.origin, knKeep, state.agentLevel)
  var t = (if kept: state.treatsKept else: state.treats).getOrDefault(path)
  let before = t
  var bad = ""
  if cmd.treatKind == "automatic": t.kind = none(RecordingKind)
  elif cmd.treatKind.len > 0:
    var k: RecordingKind
    if parseKindName(cmd.treatKind, k): t.kind = some k
    else: bad = cmd.treatKind & " is not a kind (shot, continuous, sliced or automatic)"
  if cmd.treatGrouping == "automatic": t.grouping = none(TraceGrouping)
  elif cmd.treatGrouping.len > 0:
    var g: TraceGrouping
    if parseGroupingName(cmd.treatGrouping, g): t.grouping = some g
    else: bad = cmd.treatGrouping & " is not a grouping (none, flag, component or automatic)"
  if cmd.treatSubSort == "automatic": t.subSort = none(TraceSubSort)
  elif cmd.treatSubSort.len > 0:
    var s: TraceSubSort
    if parseSubSortName(cmd.treatSubSort, s): t.subSort = some s
    else: bad = cmd.treatSubSort & " is not a sort (station, time or automatic)"
  if bad.len > 0:
    state.ignore(cmd, bad)
    return
  if cmd.treatKind.len == 0 and cmd.treatGrouping.len == 0 and cmd.treatSubSort.len == 0:
    state.ignore(cmd, "nothing was given to treat the file as")
    return
  # (a kept choice picked again after a session-only one: that one goes; and a kept one is
  # written whatever this run knew: another viewSEG may have set the part since)
  if t == before and state.treats.getOrDefault(path) == t and not kept: return
  state.treatsTouched.incl path
  var named: set[TreatPart] = {}
  if cmd.treatKind.len > 0: named.incl tpKind
  if cmd.treatGrouping.len > 0: named.incl tpGrouping
  if cmd.treatSubSort.len > 0: named.incl tpSubSort
  state.treatsOwn[path] = state.treatsOwn.getOrDefault(path) + named
  if kept: state.treatsOwnKept[path] = state.treatsOwnKept.getOrDefault(path) + named
  if path in state.treatsPending: # (what this command names is set now)
    let rest = state.treatsPending[path].merged(TreatAs(), named)
    if rest.isSet: state.treatsPending[path] = rest else: state.treatsPending.del path
  if t.isSet: state.treats[path] = t else: state.treats.del path
  if kept:
    if t.isSet: state.treatsKept[path] = t else: state.treatsKept.del path
  if listed >= 0:
    state.showTreat(state.files.entries[listed])
    state.files.changedAt(listed)
  if kept:
    var parts = state.treatParts.getOrDefault(path)
    if cmd.treatKind.len > 0: parts.incl tpKind
    if cmd.treatGrouping.len > 0: parts.incl tpGrouping
    if cmd.treatSubSort.len > 0: parts.incl tpSubSort
    state.treatParts[path] = parts
    state.rememberTreat(path)

proc takeTreated*(state: var AppState; m: sink Msg) =
  ## Which content keeps what the user forced for a file (`treatWork`): the choice as it is
  ## now is handed to the store thread (`storeTreat`); an open file of that stamp with no
  ## content yet is bound to it. The hash of every byte, when it was needed, is taken on its
  ## lane first.
  let path = m.treatPath
  let name = path.extractFilename
  if state.treatJobs.getOrDefault(path) == m.job: state.treatJobs.del path
  if m.treatHash:
    if path notin state.treatJobs:
      state.submitTreat(path, hashing = true)
  elif m.treatFailure.len > 0:
    state.log.add(sevWarning, name, "What " & name & " is treated as is kept for this session " &
      "only: " & m.treatFailure & ".")
  elif m.treatContent != NoContent:
    let c = m.treatContent
    let i = state.rememberedAt(path)
    if i >= 0:
      template r: untyped = state.remembered[i]
      if r.state == rsNew and r.content == NoContent and r.making == NoRequest and
          r.identity.size == m.treatIdentity.size and
          r.identity.quick == m.treatIdentity.quick and r.modified == m.treatModified:
        (r.state, r.content) = (rsConfirmed, c)
        if int64(c) notin state.bound: state.bound[int64(c)] = Bound(savedRev: -1)
    state.storeTreat(c, path)
