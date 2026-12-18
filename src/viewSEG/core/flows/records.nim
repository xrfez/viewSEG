## The station moves and trace rules lists of the project: what follows a change of either list
## (a station edit, `followMoves`: with a stored change the project marked changed and the lists
## written, the open files given the moves; a rule edit, `followRules`: with a stored change the
## project marked changed and the lists written, the panels that show traces read again), the
## edits that change a list and keep it in the history (`applyMoveEdit`, `rememberRuleEdit`),
## what refuses an edit while the lists are opening or the database is imported
## (`listsEditProblem`), the lists written to the store (`writeLists`), the two calls that
## replace a list (`setStationMoves`, `setTraceRules`) and the two commands that edit one
## (`stationMove`, `traceRuleCommand`).
##
## Apply remembered treat-as choices and queue records writes for treat-as choices and
## kept trace edits. Open paths that share content share their edits.
##
## What is treated as what (`showTreat`, `loadTreat`, `storeTreat`), the content made at a
## file's first kept edit (`makeContent`), the kept edits written (`storeEdits`) and the
## words for edits not confirmed written (`sayUnwritten`) are here, with the identity of an
## open file: what the records database holds of its stamp (`takeIdentified`, `takeLookup`),
## the content it is confirmed to be or the new one it becomes (`confirm`, `becomeNew`), its
## hash of every byte (`takeHashed`, `reidentify`), the files that share a content
## (`linkSame`) and the contents the user asked to forget (`forgetFiles`).

import std/[importutils, math, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
import ../[agentlevels, appstate, command, edits, filelist, filememory, identity, inbox, jobs,
  log, pathlist, project, session, stationindex, stationmoves, threads, tracerules, treatas]
import ../records/[storeprotocol, storethread]
from ../crashlogs import writeDiagnostic
from ../records/queries import `==`, confirmedOf, ContentId, ContentRow, kcApart, Lookup, nsOf,
  parseRecordKey, partValue, RecordKeyKind, timeOfNs, toEditLists, treatOf
import ../app/[dbfind, gatheredits, listsync, rulechanges]
from ../reads/files import editsAt, importRunning, keyOf, pendingParts, recordsOn, rememberedAt,
    shownTraces,
  shownTreat, storeFor
from ../reads/settings import keeps, stores
from ../reads/helpers import utcWords
from ../reads/panels import moveDistanceWords
from ../reads/survey import stationMoves, stationWords
from base import EditKept, KeptFit, NoContent, editOverlay, ignore, keptWhere, offer, pushKept,
  sendRecords
from files as flowFiles import askLookup, detach, editsChanged, hashFile, identify, lostRecords
from geometry as flowGeometry import queueOpenMoves
from plots import resample
from survey as flowSurvey import projectChanged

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

proc makeContent*(state: var AppState; i: int) =
  ## Queues the creation of a new content for the file at `remembered[i]` on its first
  ## kept edit or choice. The same transaction writes any kept edits, so a content is never
  ## left made without them; the files that share its edits are bound to it once it is made
  ## (`takeMade`). A file of unknown full hash is created without using its size and quick
  ## hash to match another content.
  template r: untyped = state.remembered[i]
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
  ## content at a time. Called once a frame, so a crash loses at most a frame's edits.
  ## Nothing is written while no records store is open (the edits are kept for the session
  ## only) or while an import holds the store.
  if state.importHold or not state.recordsOn: return
  var done = initHashSet[int64]()
  for i in 0 ..< state.remembered.len:
    let key = state.keyOf(state.remembered[i].path)
    let c = state.remembered[i].content
    if key in state.edits:
      case state.remembered[i].state
      of rsNew:
        if c == NoContent and not state.edits[key].kept.isEmpty: state.makeContent(i)
      of rsConfirmed:
        if int64(c) notin done and int64(c) in state.bound:
          done.incl int64(c)
          state.writeEdits(c, state.edits[key], state.remembered[i].path)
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

proc linkSame*(state: var AppState; i: int) =
  ## Links `remembered[i]`'s file to another path opened this run that holds the same
  ## content (`link`): bound to the same content, or of the same hash of every byte. Two of
  ## one size and ends whose content is not known to be one (neither bound to it) are hashed
  ## to tell: their size, ends and time agreeing is not enough to give one's edits to the
  ## other. Two files bound to two contents are never linked.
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

proc becomeNew*(state: var AppState; i: int) =
  ## No content remembered is `remembered[i]`'s file's: it may be edited, nothing it is
  ## treated as comes from what is remembered, and its content is made at its first kept edit
  ## or choice (`makeContent`).
  template r: untyped = state.remembered[i]
  (r.state, r.content, r.hashWhy) = (rsNew, NoContent, "")
  r.candidates.setLen 0
  state.loadTreat(r.path, TreatAs())
  state.linkSame(i)
  if state.remembered[i].state == rsNew and
      (state.treatParts.getOrDefault(r.path) != {} or not state.editsAt(r.path).kept.isEmpty):
    state.makeContent(i)

proc takeLookup*(state: var AppState; i: int; l: Lookup) =
  ## What the records database holds of `remembered[i]`'s stamp decides where it stands: the
  ## one content the stamp confirms is its own (`confirm`); with no content of its size and
  ## ends it is new (`becomeNew`); with such contents and none confirmed, it is checked by the
  ## hash of every byte, its edits waiting (`rsChecking`).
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
  ## database, each said in the log; a file open now that was one of them is shown as it is on
  ## disk, its content made again at its next kept edit.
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
      state.log.add(sevInfo, "file memory", "Forgot " & name & " (" & keptWords(rec.edits) &
        (if rec.path.len > 0: ", last seen at " & rec.path else: "") & ").")
      state.memoryList.records.keepItIf(it.doc != key)
      inc state.memoryList.revision
  if ops.len > 0: discard state.sendRecords(ops, rwOther)
