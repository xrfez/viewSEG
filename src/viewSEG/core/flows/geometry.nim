## The station moves of the open files: every open file and gather takes the moves
## (`queueOpenMoves`, `followMoves`), the exclusive job that applies them and its result and end
## (`takeMoves`, `finishMoves`), the readers of the panels that show the file paused for it and
## resumed, and the read of a trace's own header position (`askOwnPosition`).
## It also holds the underlays of the map: the list changed by a command (`underlayCommand`),
## each picture opened on a job (`takeUnderlay`), the project's list loaded and dropped, and the
## stall notes and job ends of those opens. It coordinates survey units and coordinate
## systems, plot and map selection links, showing a point's shot record, and receiver and
## CMP gather jobs and results.

import std/[importutils, intsets, options, os, sequtils, strutils, times]
import parseSEG
from ../agentlevels import knKeep
from ../components import ckOther
from ../filekinds import SeismicKinds, SignatureFileKinds
from ../join import headerUnitOf
from ../panels import MainPanel
from ../selection import forgetGoneLayers, setHoverAt, setHoverPoints
from ../spatial import x, y
from ../survey import PointRef, PointRole, find, known, layers, len, loSurveyFile, loTraces, points,
  stationCount, tracesAt
from ../surveyunit import SurveyUnit, suNotGiven, unitOfWord
import ../[cmpgather, command, crsdef, edits, filejobs, filesystem, inbox, jobs, log, project, reader,
  receivergather, session, stationmoves, surveyjobs, underlays, underlaystate,
  underlaywork, viewport]
import ../appstate
import ../app/[cmpgathers, crsstate, gatheredits, gathersources, surveystate]
from ../reads/helpers import plural
from ../reads/files import editsAt, gatherOf, recordsAccess, shownTraces, surveyLoaded, traceRules
from ../reads/linking import noPointNote, pointsOfTrace
from ../reads/panels import fileList, joinedOf, layerUnit, projectSurveyLoading, surveyLoading,
  surveyMatchable, surveyPositionUnit
from ../reads/settings import keeps, stores
from ../reads/survey import joinOptions, copyKept, crsLocked, differingUnits, fileCrsLockedWords,
    gridFolders,
  importing, keptPatched, mapCrs, moveBasesOf,
  stationMoves, storesKept, underlayPaths
from base import enqueueMoves, followMap, holdGeometry, holdRef, ignore, newSource, putMoveBases,
    refuseBelowKeep,
  release, show, watchOpen
from files import gatherWords, indexCache, mirrorGather, noteSessionFiles, refuseSurveyWork,
  sayUnknownStarts, showListedShot, showReplacing
from survey import dropChosenOnSurvey, keepChosenOnSurvey, loadSurvey, projectChanged,
  readPositions

privateAccess(AppState)
privateAccess(ProjectState)

const
  GatherRunning* = "a gather is already being collected"
    ## A gather of either kind runs.
  GatherNoSensor* = "a component number names no sensor without the trace it is from: name " &
    "the sensor in gatherKind (hydrophone, vertical, inline or crossline), or ask for any " &
    "component (-1)" ## A numbered component requires a sensor family or kind.
  GatherNoFiles* = "no seismic file is listed in the Files window, so there is nothing to " &
    "gather from"    ## The Files window lists no seismic file to gather from.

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
    if why.len == 0 and not cmd.underlayCode.isEmptyOrWhitespace:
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
  ## Looks up `code` for all files waiting in the Files window. For a geographic
  ## system, records the choices and requests a load. A non-geographic system is
  ## refused. If other survey work is running, the load is refused. In both cases
  ## the files stay waiting.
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

func noTraceNote(state: AppState): string =
  ## Why no trace lights up in the plot for the points under the map's
  ## pointer: none of the open files' traces was recorded there, or those
  ## that were are in other records; "" when the plot shows one, or no point
  ## is hovered.
  template sel: untyped = state.selection
  if sel.hoverPoints.len == 0: return ""
  let role = $sel.hoverPoints[0].role
  if sel.hoverTraces.len > 0:
    let (i, traces) = state.shownTraces(state.findPanel(MainPanel))
    if i < 0: return ""
    let base = state.sessions[i].base
    for t in sel.hoverTraces:
      if t - base in traces: return ""
    var records: seq[string]
    var seen: IntSet
    var looked = 0
    for t in sel.hoverTraces:
      if looked < 200 and records.len < 4:
        inc looked
        let j = state.findTrace(t)
        if j >= 0:
          let s = state.sessions[j]
          let g = s.gatherOf(t - s.base)
          if g >= 0 and j * 1_000_000_000 + g notin seen:
            seen.incl j * 1_000_000_000 + g
            let f = s.records[g].record
            records.add (if abs(f) < 1e15: "FFID " & $int64(f) else: "record " & $(g + 1))
    let named = if records.len > 3: records[0 .. 2].join(", ") & ", ..." else: records.join(", ")
    return plural(sel.hoverTraces.len, "trace") & " recorded at this " & role &
      ", none in the record shown" & (if named.len > 0: " (" & named & ")" else: "") & "."
  if state.sessions.len == 0: return "No trace here: no seismic file is open."
  if state.survey.loading.anyIt(it.session != NoSession):
    return "No trace here yet: the open files' positions are being read."
  var stations = false
  for j in 0 ..< state.survey.layers.layers.len:
    template l: untyped = state.survey.layers.layers[j]
    if l.origin == loTraces and l.stationCount(sel.hoverPoints[0].role) > 0: stations = true
  if stations: "No trace of the open files was recorded at this " & role & "."
  else: "No trace is matched to this " & role & ": the open files' headers give no " & role &
    " stations."

proc relink*(state: var AppState) =
  ## Refreshes plot and map hover links and drops selected points on removed layers
  ## when the survey changes. Updates the hover note when its inputs change.
  template sel: untyped = state.selection
  let now: Linked = (state.survey.layers.revision, sel.revision, state.survey.loading.len,
      sel.activeGather)
  if now == state.linked: return
  if state.survey.layers.revision != state.linked.survey:
    sel.forgetGoneLayers(state.survey.layers)
    sel.setHoverAt(state.pointsOfTrace(sel.hover))
    var points: seq[PointRef]
    var traces: IntSet
    for p in sel.hoverPoints:
      if state.survey.layers.find(p.layer) >= 0:
        points.add p
        for t in state.survey.layers.tracesAt(p): traces.incl t
    sel.setHoverPoints(points, traces)
  state.hoverNote = if sel.hover >= 0: state.noPointNote() else: state.noTraceNote()
  state.linked = (state.survey.layers.revision, sel.revision, state.survey.loading.len,
      sel.activeGather)

proc showPoints*(state: var AppState; cmd: Command) =
  ## `ckShowPoints`: the main panel shows the record of the traces recorded
  ## at `cmd.points` (a source's shot record), in the file it shows when it
  ## has some, else in the file that has the first; nothing changes when it
  ## shows one of them already. With `shotPath`, that listed file's record of
  ## the shot (the point's menu chose it).
  let k = state.findPanel(MainPanel)
  if cmd.shotPath.len > 0 and state.showListedShot(cmd): return
  var traces: seq[int]
  for p in cmd.points: traces.add state.survey.layers.tracesAt(p)
  if traces.len == 0:
    if not state.showListedShot(cmd):
      state.ignore(cmd, "no trace of the open files was recorded there")
    return
  let (shown, gather) = state.shownTraces(k)
  var pick = -1
  for t in traces:
    if shown >= 0 and t in state.sessions[shown]:
      if t - state.sessions[shown].base in gather: return # on show already
      if pick < 0 or t < pick: pick = t
  if pick < 0:
    pick = traces[0]
    for t in traces: pick = min(pick, t)
  let i = state.findTrace(pick)
  if i < 0: return
  let s = state.sessions[i]
  let g = s.gatherOf(pick - s.base)
  if g < 0: return
  if state.shownFile(k) != i: state.showReplacing(k, s.id, g)
  else: state.show(MainPanel, s.id, g)

proc showGathered(state: var AppState; s: sink Session; looks: sink seq[SourceLook];
    source, said: string) =
  if s.isNil:
    state.log.add(sevWarning, source, said)
  else:
    let id = SessionId(state.nextFile)
    inc state.nextFile
    s.register(id, state.nextBase)
    state.nextBase += s.len
    state.sessions.add s # (no identity, recent file or map position: it is no file)
    let i = state.sessions.high
    state.noteSessionFiles(looks)
    state.gatherEdits.seen(looks, state.edits, state.parked) # (a source rewritten leaves the old)
    state.gatherSources.bindGather(state.sessions[i].path, move looks)
    state.mirrorGather(i) # (its edits are its files')
    state.putMoveBases(id, state.sessions[i].gatherMoved)
    state.enqueueMoves(id) # (a move may have changed while it was gathered)
    state.log.add(sevInfo, source, said & state.gatherWords(i))
    state.sayUnknownStarts(state.sessions[i])
    state.watchOpen()
    let k = state.findPanel(MainPanel)
    if k >= 0: state.showReplacing(k, id, 0)

proc takeGathered*(state: var AppState; m: sink Msg) =
  ## Opens the current receiver gather's answer and releases any stale session.
  if m.job == state.gatherJob:
    state.showGathered(move m.gathered, move m.gatherLooks, "receiver gather", m.gatherSaid)
  else:
    state.release(move m.gathered)

func surveyWait(state: AppState; gather: string): string =
  ## Why the survey is not ready for a `gather` ("receiver gather", "CMP gather") to be asked
  ## for: it loads, is restored, or is being imported or updated. "" when it is ready.
  result = ""
  if state.project.survey == srKeeping and not state.project.geometry.isNil:
    # a first import, a new project made with the map's survey, or "Update survey" on one
    # already loaded while an import is in progress
    result = "the survey is being imported into the project: ask for the " & gather &
      " again when it is done"
  elif state.projectSurveyLoading or (state.importing and not state.survey.joining.auto) or
      state.project.survey == srKeeping or
      state.survey.loading.anyIt(it.session == NoSession):
    result = "the survey is still loading: ask for the " & gather & " again when it is on the map"

func gatherRuns(state: AppState): bool =
  ## Whether a receiver or a CMP gather is being collected: one gather job runs at a time.
  state.gatherJob != NoJob or state.cmpGathers.pending

proc startReceiverGather*(state: var AppState; cmd: Command) =
  ## Starts a job for `ckReceiverGather` to collect traces at one receiver station into
  ## an in-memory session. The job reads the listed seismic files and skips signature files.
  ## Refused while a gather of either kind runs, for a component with no sensor named, while
  ## the survey loads or updates, and when no seismic file is listed (and for a component out
  ## of range).
  if state.gatherRuns:
    state.ignore(cmd, GatherRunning)
    return
  if cmd.gatherComponent notin AnyComponent .. 255:
    state.ignore(cmd, "a component is a number from 0 to 255, or -1 for any")
    return
  if cmd.gatherComponent != AnyComponent and cmd.gatherFamily == sfNotGiven and
      cmd.gatherKind == ckOther:
    state.ignore(cmd, GatherNoSensor)
    return
  let wait = state.surveyWait("receiver gather")
  if wait.len > 0:
    state.ignore(cmd, wait)
    return
  # the survey that places the recorded fold's traces: the survey files loaded on the map
  var relations: ref SurveyGeometry = nil
  var stations: array[PointRole, GatherStations]
  for i in 0 ..< state.survey.layers.layers.len:
    template l: untyped = state.survey.layers.layers[i]
    if l.origin == loSurveyFile:
      if relations.isNil and l.xRuns > 0: relations = l.relations
      for r in PointRole:
        template p: untyped = l.points[r]
        for k in 0 ..< p.len:
          if p.station[k].known:
            stations[r].stations.add p.station[k]
            stations[r].xs.add p.index.x(k)
            stations[r].ys.add p.index.y(k)
  var ask = GatherAsk(line: cmd.gatherLine, point: cmd.gatherPoint,
    component: cmd.gatherComponent, sensor: TraceSensor(family: cmd.gatherFamily,
      kind: cmd.gatherKind, component: cmd.gatherComponent),
    relations: (if relations.isNil: nil else: addr relations[]), stations: stations,
    options: (if state.inProject: state.project.doc.options else: state.settings.join),
    moves: state.stationMoves, cacheDir: state.indexCache, access: state.recordsAccess,
    surveyNotLoaded: state.inProject and state.project.surveyHeld and
      state.project.geometry.isNil, projectUnit: state.surveyPositionUnit)
  for i in 0 ..< state.fileList.entries.len:
    if state.fileList.entries[i].kind in SeismicKinds - SignatureFileKinds:
      ask.files.add GatherFile(path: state.fileList.entries[i].path,
        size: state.fileList.entries[i].size)
  if ask.files.len == 0:
    state.ignore(cmd, GatherNoFiles)
    return
  state.gatherJob = state.jobs.submit(gatherSpec(ask), gatherWork(ask, state.inbox.poster))
  if not relations.isNil: # (the work reads them through a pointer)
    state.survey.batchSurvey.held.add (state.gatherJob, relations)

proc cmpUnit(state: AppState): SurveyUnit =
  result = if state.project.doc.crs.isSome: unitOfWord(state.project.doc.crs.get.unit)
           else: suNotGiven
  if result == suNotGiven: result = state.surveyPositionUnit

proc startCmpGather*(state: var AppState; cmd: Command) =
  ## Starts a job for `ckCmpGather` to collect the labelled bin from the current Files list.
  ## Refused while a gather of either kind runs, while the survey loads or updates, or for
  ## the reasons given by `prepare`. The job checks the bin even when it reuses a grid.
  var ask = CmpGatherAsk()
  var why = if state.gatherRuns: GatherRunning else: state.surveyWait("CMP gather")
  if why.len == 0:
    why = state.cmpGathers.prepare(cmd, state.inProject, state.survey.layers, state.cmpUnit, ask)
  if why.len > 0:
    state.ignore(cmd, why)
  else:
    for i in 0..<state.fileList.entries.len:
      template file: untyped = state.fileList.entries[i]
      if file.kind in SeismicKinds - SignatureFileKinds:
        ask.files.add CmpGatherFile(path: file.path, size: file.size,
          kills: state.editsAt(file.path).shown.lists[teKilled])
    if ask.files.len == 0:
      state.ignore(cmd, GatherNoFiles)
    else:
      ask.options = state.joinOptions
      ask.moves = state.stationMoves
      ask.rules = state.traceRules
      ask.cacheDir = state.indexCache
      ask.access = state.recordsAccess
      template doc: untyped = state.project.doc
      let started = state.cmpGathers.start(state.jobs, state.inbox, cmd,
        state.survey.layers, doc.foldAlong, doc.foldAcross, ask)
      state.holdRef(started.job, started.source)

proc takeCmpMail*(state: var AppState; m: sink Msg) =
  ## Keeps a grid for reuse or opens a gather if the job, survey and bin sizes still match.
  ## Releases stale answers without changing the panel.
  case m.kind
  of mkCmpGrid: state.cmpGathers.takeGrid(m)
  of mkCmpGathered:
    template doc: untyped = state.project.doc
    if state.cmpGathers.accepts(m.job, state.survey.layers, doc.foldAlong, doc.foldAcross,
        state.log):
      state.showGathered(move m.gathered, move m.gatherLooks, "CMP gather", m.gatherSaid)
    else:
      state.release(move m.gathered)
  else: discard
