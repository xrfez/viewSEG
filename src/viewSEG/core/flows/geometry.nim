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
import ../[command, crsdef, filejobs, filesystem, inbox, jobs, log, project, reader, session,
  stationmoves, surveyjobs, underlays, underlaystate, underlaywork, viewport]
import ../appstate
import ../app/surveystate
from ../reads/helpers import plural
from ../reads/panels import surveyMatchable
from ../reads/settings import keeps, stores
from ../reads/survey import copyKept, gridFolders, importing, keptPatched, mapCrs, moveBasesOf,
  stationMoves, storesKept, underlayPaths
from base import enqueueMoves, followMap, ignore, newSource, putMoveBases, refuseBelowKeep
from survey import projectChanged, readPositions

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
