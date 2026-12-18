## The station moves of the open files: every open file and gather takes the moves
## (`queueOpenMoves`, `followMoves`), the exclusive job that applies them and its result and end
## (`takeMoves`, `finishMoves`), the readers of the panels that show the file paused for it and
## resumed, and the read of a trace's own header position (`askOwnPosition`).
## It also holds the underlays of the map: the list changed by a command (`underlayCommand`),
## each picture opened on a job (`takeUnderlay`), the project's list loaded and dropped, and the
## stall notes and job ends of those opens.

import std/[importutils, options, os, sequtils, strutils, times]
import parseSEG
from ../agentlevels import knKeep
from ../join import headerUnitOf
from ../survey import layers, loSurveyFile
from ../surveyunit import SurveyUnit, suNotGiven, unitOfWord
import ../[command, crsdef, filejobs, filesystem, inbox, jobs, log, project, reader, session,
  stationmoves, surveyjobs, underlays, underlaystate, underlaywork, viewport]
import ../appstate
import ../app/[crsstate, surveystate]
from ../reads/helpers import plural
from ../reads/files import surveyLoaded
from ../reads/panels import joinedOf, layerUnit, surveyLoading, surveyMatchable
from ../reads/settings import keeps, stores
from ../reads/survey import copyKept, crsLocked, differingUnits, fileCrsLockedWords, gridFolders,
  importing, keptPatched, mapCrs, moveBasesOf,
  stationMoves, storesKept, underlayPaths
from base import enqueueMoves, followMap, ignore, newSource, putMoveBases, refuseBelowKeep
from files import refuseSurveyWork
from survey import dropChosenOnSurvey, keepChosenOnSurvey, loadSurvey, projectChanged,
  readPositions

privateAccess(AppState)
privateAccess(ProjectState)

proc pauseMoveReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## station-move job that needs it to itself; their tiles stay drawn meanwhile.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.movesPaused:
        state.movesPaused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc resumeMoveReaders(state: var AppState) =
  ## The panels the station-move job paused show their file again: the same
  ## gather at the same scales, the tiles from before drawn until the first
  ## new one (made from the moved keys) comes.
  for id in state.movesPaused:
    let k = state.findPanel(id)
    let i = if k >= 0: state.shownFile(k) else: -1
    if i >= 0:
      template p: untyped = state.panels[k]
      let s = state.sessions[i]
      let g = p.layers[0].source.gather
      if p.laidOut and p.layout.traces > 0 and not state.readers[k].isNil and
          g in 0 ..< s.gathers.len and state.jobs.hold(s.path):
        if p.view.traces.width > 0:
          p.carry = p.view
          p.carryLayout = p.layout
        inc p.requestGen
        p.sourceGen = p.requestGen
        p.samplesGen = p.requestGen # the first new tile replaces those from before
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id,
          path: s.path, size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order))
      else:
        state.newSource(k)
  state.movesPaused.setLen 0

proc takeMoves*(state: var AppState; m: Msg) =
  ## A station-move job did it (its end, `finishMoves`, refreshes the map).
  if m.job != state.movesJob or m.movedSession != state.movesSession: return
  state.movesDone = true
  state.movesChanged = m.movedCount
  state.movesRevision = m.movedRevision
  if state.findSession(m.movedSession) >= 0:
    state.putMoveBases(m.movedSession, m.movedBases)

proc queueOpenMoves*(state: var AppState) =
  ## Has every open file and gather take the station moves: a file the survey can
  ## still match is joined again (one still reading is left: its join reads the
  ## list when it applies), a gather and any other file get a job of their own.
  let moves = state.stationMoves
  let matchable = state.surveyMatchable
  for s in state.sessions:
    if s.isSignature or s.noSeismic: continue
    # (a move job under way has not posted its bases yet: it is not "nothing to take back")
    let underWay = (state.movesJob != NoJob and state.movesSession == s.id) or
      (state.survey.joining.job != NoJob and state.survey.joining.session == s.id and
        state.survey.joining.step == jpJoining)
    if moves.len == 0 and state.moveBasesOf(s.id).len == 0 and not underWay: continue
    if matchable and not s.gathered: # (a gather is not matched to the survey)
      if state.survey.joining.job != NoJob and state.survey.joining.session == s.id and
          state.survey.joining.step == jpReading: continue
      state.moveQueue.keepItIf(it != s.id)
      if s.id notin state.project.queue: state.project.queue.add s.id
    else:
      state.enqueueMoves(s.id)

proc followMoves*(state: var AppState) =
  ## The next queued file or gather takes the station moves, once no import and no
  ## other move job runs. A file a survey can still match goes to that queue.
  if state.movesJob != NoJob or state.importing or state.leapJob != NoJob: return
  while state.moveQueue.len > 0:
    let id = state.moveQueue[0]
    state.moveQueue.delete(0)
    let i = state.findSession(id)
    if i < 0: continue
    let s = state.sessions[i]
    if s.isSignature or s.noSeismic: continue
    if state.surveyMatchable and not s.gathered:
      if id notin state.project.queue: state.project.queue.add id
      continue
    let moves = state.stationMoves
    let bases = state.moveBasesOf(id)
    if moves.len == 0 and bases.len == 0: continue
    state.pauseMoveReaders(s.path)
    state.movesSession = id
    state.movesDone = false
    state.movesChanged = 0
    state.movesJob = state.jobs.submit(JobSpec(title: "Apply station moves for " & s.name,
      lane: jlInteractive, exclusive: @[s.path]), movesApplyWork(s.filePtr, s.path, s.id, moves,
      bases, state.jobs.holdRelease, state.inbox.poster, s.gatherOffsetScale))
    return

proc finishMoves*(state: var AppState; job: JobInfo) =
  ## The station-move job ended: the panels it paused read their file again,
  ## and a file whose keys changed has its positions read again.
  state.resumeMoveReaders()
  let session = state.movesSession
  let changed = state.movesChanged
  let revision = state.movesRevision
  let done = state.movesDone
  state.movesJob = NoJob
  state.movesDone = false
  state.movesChanged = 0
  if job.state == jsDone and done:
    let i = state.findSession(session)
    if i >= 0 and changed > 0:
      let s = state.sessions[i]
      s.setKeysRevision(revision)
      state.readPositions(s)
      state.log.add(sevInfo, s.name, "Station moves applied to " & plural(changed, "trace") &
        " of " & s.name & ".")
  elif job.state == jsFailed:
    state.log.add(sevError, "station moves", "Station moves were not applied: " & job.error & ".")

proc askOwnPosition*(state: var AppState; cmd: Command) =
  ## `ckOwnPosition`: has a job read the position trace `ownTrace`'s own header gives, unless
  ## it is known (an answer of none too) or being read; a file in memory or a derived view has
  ## no header of its own to read.
  let i = state.findTrace(cmd.ownTrace)
  if i < 0: return
  let s = state.sessions[i]
  if s.derived or s.isSignature or s.noSeismic or s.file.inMemory: return
  let local = cmd.ownTrace - s.base
  for o in state.ownPositions:
    if o.session == s.id and o.index == local: return
  for o in state.ownAsking:
    if o.session == s.id and o.index == local: return
  state.ownAsking.add (session: s.id, index: local)
  inc state.ownReadCount
  discard state.jobs.submit(JobSpec(title: "Read the header position of a trace of " & s.name,
    lane: jlInteractive, reads: @[s.path]),
    ownPositionWork(s.filePtr, s.path, s.id, local, state.inbox.poster))

proc dropUnderlays*(state: var AppState) =
  ## The pictures under the map are taken off, and a cancel is asked of each open job: a
  ## worker blocked in a file read may still run until the read returns.
  for r in state.underlays.mitems:
    if r.job != NoJob:
      discard state.jobs.cancel(r.job)
      r.job = NoJob
  state.underlays.setLen 0

proc startUnderlay(state: var AppState; i: int) =
  ## Starts the job that opens row `i`, in the map's system; a cancel is asked of an open
  ## still under way for it, and its late answer is dropped as stale.
  template r: untyped = state.underlays[i]
  if r.job != NoJob: discard state.jobs.cancel(r.job)
  let chosen = if r.entry.crs.isSome: some(r.entry.crs.get.def) else: none(CrsDef)
  let paths = state.underlayPaths(r.entry)
  r.status = usOpening
  r.sentence = ""
  r.job = state.jobs.submit(JobSpec(title: "Read " & r.entry.key.extractFilename,
    lane: jlInteractive, reads: paths), underlayOpenWork(r.id, paths, r.entry.identified,
    r.entry.size, r.entry.modified, r.entry.quick, state.mapCrs.get(CrsDef()), chosen,
    state.inbox.poster, state.gridFolders))

proc loadProjectUnderlays*(state: var AppState) =
  ## The open project's underlays become the map's: what was there is dropped, and each kept
  ## picture is opened on a job (off this thread).
  state.dropUnderlays()
  for e in state.project.doc.underlays:
    inc state.underlayNext
    state.underlays.add UnderlayRow(id: state.underlayNext, entry: e, kept: e)
  for i in 0 ..< state.underlays.len: state.startUnderlay(i)
  state.followMap()

proc writeUnderlays(state: var AppState; next: seq[UnderlayEntry]) =
  ## `next` is what the project keeps, already decided: the kept rows in the order they
  ## appear. A run with no project writes nothing.
  if not state.inProject: return
  if next == state.project.doc.underlays: return
  state.project.doc.underlays = next
  state.projectChanged()

proc reopenUnderlays*(state: var AppState) =
  ## The map's system changed: every picture is placed again.
  for i in 0 ..< state.underlays.len: state.startUnderlay(i)

proc underlayCommand*(state: var AppState; cmd: Command) =
  ## `ckUnderlay`: the list of underlays changed by `apply` (which says in a sentence why it
  ## cannot), then the ones that need it opened on a job. Below keep an agent cannot change
  ## an underlay the project keeps: the command is refused and nothing changes. An agent's
  ## add below keep is for the session, and so is a change of that row. At keep an agent's
  ## fade or hide lasts the session; its add, move, remove and Find are kept. The
  ## project's kept list is those rows, in the order they appear (a session-only row sits in
  ## the session list and is not in the kept list). An agent may not choose the system of an
  ## underlay the user added, nor remove, move or find one when no project keeps it.
  let fromAgent = not cmd.origin.keeps
  let writable = state.inProject
  let agentKeeps = fromAgent and stores(cmd.origin, knKeep, state.agentLevel) and writable
  let key = cmd.underlayFile
  let at = state.underlays.find(key)
  let sessionOnly = at >= 0 and state.underlays[at].sessionOnly
  let own = sessionOnly or (at >= 0 and state.underlays[at].entry.byAgent)
  let keptByProject = state.inProject and at >= 0 and not sessionOnly
  if fromAgent and keptByProject and cmd.underlayDo != uaAdd and state.refuseBelowKeep(cmd):
    return
  var a = UnderlayAction(kind: cmd.underlayDo)
  var why = ""
  case cmd.underlayDo
  of uaAdd:
    if key.len == 0 or not key.isAbsolute: why = "an underlay is named by its absolute path"
    else:
      let placed = if state.inProject: placeOf(state.project.dir, key)
                   else: ProjectPath(absolute: key)
      a.entry = initUnderlayEntry(placed.path, if placed.absolute.len >
          0: placed.absolute else: key)
      a.entry.byAgent = fromAgent
    if why.len == 0 and cmd.underlayCode.strip.len > 0:
      why = crsCodeProblem(cmd.underlayCode)
      if why.len == 0:
        a.entry.crs = some(SourceCrs(def: CrsDef(code: normalCode(cmd.underlayCode)),
          origin: coUser))
  of uaRemove, uaMoveUp, uaMoveDown, uaClearSystem: a.file = key
  of uaShow:
    a.showFile = key
    a.shown = cmd.underlayShown
  of uaOpacity:
    a.opacityFile = key
    a.opacity = cmd.underlayOpacity
  of uaSystem:
    a.systemFile = key
    why = crsCodeProblem(cmd.underlayCode)
    if why.len == 0: a.def = CrsDef(code: normalCode(cmd.underlayCode))
  of uaFind:
    if key.len == 0: why = "an underlay needs a file"
    elif cmd.underlayFound.len == 0 or not cmd.underlayFound.isAbsolute:
      why = "the file found is named by its absolute path"
    elif at < 0: why = "no underlay " & key & " is under the map"
    else:
      let placed = if state.inProject: placeOf(state.project.dir, cmd.underlayFound)
                   else: ProjectPath(absolute: cmd.underlayFound)
      a.findFile = key
      a.foundPath = placed.path
      a.foundAbsolute = if placed.absolute.len > 0: placed.absolute else: cmd.underlayFound
  if why.len == 0 and fromAgent and at >= 0:
    why = underlayAgentRefusal(cmd.underlayDo, key, own, keptByProject and agentKeeps)
  let writeKept = why.len == 0 and storesKept(fromAgent, agentKeeps, own, sessionOnly,
    at >= 0, cmd.underlayDo)
  if why.len == 0:
    var list: seq[UnderlayEntry] = @[]
    for r in state.underlays: list.add r.entry
    why = list.apply(a)
    if why.len == 0:
      for r in state.underlays: # a picture taken away stops its open
        if r.job != NoJob and list.find(r.entry.key) < 0: discard state.jobs.cancel(r.job)
      var rows: seq[UnderlayRow] = @[]
      for e in list:
        var old = state.underlays.find(e.key)
        if old < 0 and cmd.underlayDo == uaFind: old = state.underlays.find(key)
        if old >= 0:
          var r = move state.underlays[old]
          r.entry = e
          let named = case cmd.underlayDo
            of uaFind: e.key == a.foundAbsolute
            of uaAdd: false
            else: e.key == key
          if writeKept and not r.sessionOnly and named: r.copyKept(cmd.underlayDo)
          rows.add move(r)
        else:
          inc state.underlayNext
          rows.add UnderlayRow(id: state.underlayNext, entry: e, kept: e,
            sessionOnly: fromAgent and not agentKeeps)
      state.underlays = move rows
      if cmd.underlayDo in {uaAdd, uaSystem, uaClearSystem, uaFind}:
        let openKey = case cmd.underlayDo
          of uaAdd: a.entry.key
          of uaFind: a.foundAbsolute
          else: key
        state.startUnderlay(state.underlays.find(openKey))
      if writeKept and writable:
        var next: seq[UnderlayEntry] = @[]
        for r in state.underlays:
          if not r.sessionOnly: next.add r.kept
        state.writeUnderlays(next)
      state.followMap()
  if why.len > 0: state.ignore(cmd, why)

proc takeUnderlay*(state: var AppState; m: Msg) =
  ## What the open job of a picture found. An answer from an open that was replaced, or for a
  ## picture taken away, is dropped.
  let id = if m.kind == mkUnderlayOpened: m.underlayId else: m.failedId
  var i = -1
  for k, r in state.underlays:
    if r.id == id: i = k
  if i >= 0 and state.underlays[i].job == m.job:
    template r: untyped = state.underlays[i]
    r.job = NoJob
    if m.kind == mkUnderlayFailed:
      r.info = m.failedInfo
      r.status = if m.underlayMissing: usMissing else: usRefused
      r.sentence = m.failedInfo.problem
    else:
      r.info = m.underlayInfo
      r.placement = m.underlayPlace
      if m.underlayPlace.kind == pkRefused:
        r.status = usRefused
        r.sentence = m.underlayPlace.problem
      else:
        let opened = m.underlayInfo.path
        let keptKey = r.kept.key
        let keepsThis = not r.sessionOnly
        var dirty = false
        if opened.len > 0 and opened != r.entry.absolute and
            normalizedPath(opened) != normalizedPath(r.entry.absolute):
          let placed = if state.inProject: placeOf(state.project.dir, opened)
                       else: ProjectPath(absolute: opened)
          r.entry.path = placed.path
          r.entry.absolute = if placed.absolute.len > 0: placed.absolute else: opened
          if keepsThis:
            r.kept.path = r.entry.path
            r.kept.absolute = r.entry.absolute
            dirty = true
        if m.underlayHasQuick and (not r.entry.identified or r.entry.size != m.underlayInfo.size or
            r.entry.modified != m.underlayInfo.modified or r.entry.quick != m.underlayQuick):
          r.entry.identified = true
          r.entry.size = m.underlayInfo.size
          r.entry.modified = m.underlayInfo.modified
          r.entry.quick = m.underlayQuick
          if keepsThis:
            r.kept.identified = true
            r.kept.size = r.entry.size
            r.kept.modified = r.entry.modified
            r.kept.quick = r.entry.quick
            dirty = true
        elif not m.underlayHasQuick and keepsThis and r.entry.identified and
            (r.entry.size != m.underlayInfo.size or r.entry.modified != m.underlayInfo.modified):
          r.entry.size = m.underlayInfo.size
          r.entry.modified = m.underlayInfo.modified
          r.kept.size = r.entry.size
          r.kept.modified = r.entry.modified
          dirty = true
        let changed = m.underlayChanged and not r.sessionOnly
        r.status = if changed: usChanged else: usShown
        if changed:
          let name = if r.info.name.len > 0: r.info.name
                     else: extractFilename(if r.entry.absolute.len > 0: r.entry.absolute
                       else: r.entry.path)
          r.sentence = changedSinceAdded(name)
        else: r.sentence = ""
        if dirty: state.writeUnderlays(state.keptPatched(r.kept, keptKey))
    state.followMap()

proc noteUnderlayStalls*(state: var AppState) =
  ## An open that has not reported for StallAfter is stalled, as a file open is: the row
  ## says so, and says opening again once the drive answers. No file is touched here.
  let now = fs.now()
  for r in state.underlays.mitems:
    if r.job == NoJob or r.status notin {usOpening, usStalled}: continue
    let info = state.jobs.info(r.job)
    if info.isNone: continue
    if info.get.notAnsweringFor(now) > initDuration():
      r.status = usStalled
      r.sentence = ""
    elif r.status == usStalled:
      r.status = usOpening

proc underlayJobEnded*(state: var AppState; id: JobId; cancelled = true) =
  ## A job ended without an answer (cancelled, failed, or done with nothing posted, or taken
  ## off the list while it waited): the underlay it was opening is refused, in words, so it
  ## does not stay "opening". `cancelled` (a cancel, or a queued job taken off the list) says
  ## "the open was cancelled"; otherwise the open ended without a result. A stalled open is
  ## the same job.
  for r in state.underlays.mitems:
    if r.job == id and r.status in {usOpening, usStalled}:
      r.job = NoJob
      r.status = usRefused
      r.sentence = if cancelled: "the open was cancelled"
                   else: "the open ended without a result"

func waitingForCrs*(state: AppState): seq[string] =
  ## The survey files refused for want of a coordinate system, in the order refused, but one
  ## being loaded: the Files window's line names them.
  state.crs.waitingForCrs.filterIt(not state.surveyLoading(it))

proc chooseWaitingCrs*(state: var AppState; code: string) =
  ## Choose system...'s OK in the Files window: `code` is chosen for every file of
  ## `waitingForCrs`, one system for all (D331); they load together once it is looked up
  ## and survey work is admitted (they keep waiting while other survey work runs).
  state.crs.chooseWaiting(code, state.waitingForCrs, state.jobs, state.log, state.inbox)

proc projectCrs*(state: var AppState; cmd: Command) =
  ## `ckProjectCrs`: the project's coordinate system (the run's, with no project open) set
  ## from a code (looked up on a job: `crsCheckWork`, taken in by `takeCrs`), or taken away.
  ## A project's system is not changed while the project has a survey (set or taken away
  ## alike: the lock is checked when the system is asked for and again when its look-up
  ## answers, so an answer that lands after the survey came in is refused). Taking the
  ## system away makes a look-up still to be answered stale, whether or not a system is set.
  template p: untyped = state.project
  if state.refuseBelowKeep(cmd): discard
  else:
    let was = state.mapCrs.isSome
    if state.crs.projectCrs(cmd, state.jobs, state.log, state.inbox, state.crsLocked):
      if not was: state.ignore(cmd, "no coordinate system is set")
      else:
        if state.inProject:
          p.doc.crs = none(CrsDef)
          p.doc.crsLater = @[]
          state.projectChanged()
        state.log.add(sevInfo, "project", (if state.inProject: "The project's coordinate system"
          else: "The coordinate system for this run") & " is taken away.")
        state.reopenUnderlays()

proc chooseCrs*(state: var AppState; cmd: Command) =
  ## `ckChooseCrs`: a survey file's system chosen from a code (looked up on a job), or taken
  ## back (an answer still to come is stale). Once that file is loaded, a change or a
  ## clearing is refused and changes nothing.
  let c = cmd.crsChoice
  let loaded = c.path.len > 0 and state.surveyLoaded(c.path)
  let lockedWords = if loaded: state.fileCrsLockedWords(c.path.extractFilename, cmd.origin) else: ""
  let mayStore = stores(cmd.origin, knKeep, state.agentLevel)
  let drop = state.crs.chooseCrs(cmd, state.jobs, state.log, state.inbox, loaded, lockedWords,
    mayStore)
  if drop.len > 0: state.dropChosenOnSurvey(drop)

proc takeCrs*(state: var AppState; m: Msg) =
  ## A system the job looked up: set as the project's (kept in the project; the run's with no
  ## project open) or kept as a survey file's; or why it was not. An answer that is not the
  ## latest ask for its target is dropped. One that arrives after that survey file is loaded
  ## is refused and stores nothing, as a change asked then is.
  template p: untyped = state.project
  let asked = state.crs.fileAsk(m.crsKey)
  let loaded = m.crsFor == cfFile and state.surveyLoaded(m.crsKey)
  let lockedWords = if loaded: state.fileCrsLockedWords(m.crsKey.extractFilename,
      asked.origin) else: ""
  let tail = state.crs.takeCrs(m, state.log, state.mapCrs, state.crsLocked, state.inProject,
    loaded, lockedWords)
  if tail.keepPath.len > 0: state.keepChosenOnSurvey(tail.keepPath, tail.keepDef)
  if tail.setProject:
    p.doc.crs = some(m.crsDef)
    state.projectChanged()
  if tail.say.len > 0: state.log.add(tail.sev, "project", tail.say)
  if tail.reopen: state.reopenUnderlays()
  for path in tail.waited: state.keepChosenOnSurvey(path, m.crsDef)
  if tail.waited.len > 0 and not state.refuseSurveyWork():
    for path in tail.waited: state.loadSurvey(path)

func unitSources*(state: AppState): seq[tuple[what: string; unit: SurveyUnit]] =
  ## Each unit the data name for the survey's coordinates, in the order the
  ## map takes them (the first is the map's): the project's coordinate system (or the one
  ## chosen for this run: its axes' unit), then the units confirmed with an
  ## import (or worked out by it from the headers), then each survey file's
  ## (SPS H20, H201), then each open seismic file's: the unit it was
  ## imported with, else its headers' (SEG-Y's measurement system, a CRS:
  ## `headerUnitOf`).
  let crs = state.mapCrs
  if crs.isSome and unitOfWord(crs.get.unit) != suNotGiven:
    result.add ((if state.crs.runCrs == crs: "the coordinate system chosen for this run"
      else: "the project's coordinate system"), unitOfWord(crs.get.unit))
  for j in state.survey.joins:
    if j.units.survey != suNotGiven:
      let i = state.findSession(j.session)
      result.add ((if j.units.surveyFromHeaders: "the survey imported for "
        else: "the units confirmed for ") & (if i >= 0: state.sessions[i].name
        else: "an import"), j.units.survey)
  for i in 0 ..< state.survey.layers.layers.len:
    template l: untyped = state.survey.layers.layers[i]
    if l.origin == loSurveyFile and l.layerUnit != suNotGiven:
      result.add (l.name, l.layerUnit)
  for s in state.sessions:
    if s.noSeismic: continue # auxiliary traces have no place on the map
    let j = state.joinedOf(s.id)
    if j >= 0 and state.survey.joins[j].units.file != suNotGiven:
      result.add ((if state.survey.joins[j].units.fileFromHeaders: s.name & "'s headers, as imported"
        else: "the units confirmed for " & s.name & "'s headers"), state.survey.joins[j].units.file)
    else:
      let u = headerUnitOf(s.crs)
      if u != suNotGiven: result.add (s.name & "'s headers", u)

func unitsDisagree*(state: AppState): string =
  ## When the loaded files name different units: what each says and which
  ## the map uses, "map.s says US survey feet, shot.sgy's headers metres:
  ## the map uses US survey feet"; "" when they agree (or none says).
  let all = state.unitSources
  let units = state.differingUnits(all)
  if units.len < 2: return
  var parts: seq[string]
  for u in units:
    var names: seq[string]
    for (what, v) in all:
      if v == u and names.len < 3: names.add what
    parts.add names.join(", ") & " " & $u
  "The coordinates' units disagree (" & parts.join("; ") & "): the map uses " & $units[0] &
    ", the first, and converts nothing"

proc followUnits*(state: var AppState) =
  ## Says once in the log when the loaded files' units come to disagree.
  let words = state.unitsDisagree
  if words != state.crs.unitsWarned:
    # Once a session for the same units (stepping through files that say the same
    # does not repeat it with another file's name).
    let kind = state.differingUnits(state.unitSources).mapIt($it).join(",")
    state.crs.followUnits(state.log, words, kind)

proc needCrsCatalog*(state: var AppState) =
  ## Asks for the list of coordinate systems: the first call starts the job,
  ## later ones (while it reads, or once it is read) do nothing. After a job
  ## that was cancelled or failed, a later call starts it again; not in a build
  ## with no coordinate library, which says so for good.
  state.crs.needCrsCatalog(state.jobs, state.inbox)
