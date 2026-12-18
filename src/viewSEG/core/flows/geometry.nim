## The station moves of the open files: every open file and gather takes the moves
## (`queueOpenMoves`, `followMoves`), the exclusive job that applies them and its result and end
## (`takeMoves`, `finishMoves`), the readers of the panels that show the file paused for it and
## resumed, and the read of a trace's own header position (`askOwnPosition`).

import std/[importutils, sequtils]
import parseSEG
import ../[command, filejobs, inbox, jobs, log, reader, session, stationmoves, surveyjobs, viewport]
import ../appstate
import ../app/surveystate
from ../reads/helpers import plural
from ../reads/panels import surveyMatchable
from ../reads/survey import importing, moveBasesOf, stationMoves
from base import enqueueMoves, newSource, putMoveBases
from survey import readPositions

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
