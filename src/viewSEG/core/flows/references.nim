## Coordinates reference archive commands, the preview and windows of references, and applies
## replies from reference jobs.

import std/[importutils, sequtils, strutils]
import parseSEG
from ../agentlevels import knChange
import ../[analysis, appstate, command, edits, inbox, jobs, log, panels, project,
  referencejobs, references, session, tracerules]
import ../app/[refindexask, refviewread, vibchoices]
from ../reads/files import chosenReference, editsAt, gatherOf, nextRefView, pilotOfRecord,
  reversedOwnOrRule, traceRules
from ../reads/spectra import pilotKeyOf
from ../reads/survey import derivedShown, originIndex, pilotKey, refsWritable, shownDtMs,
  shownRecord
from base import commitKept, ignore
from files import outdatedShown, startCorrelate
from plots import fileClosed, showCorrelationProblem
from survey import projectChanged

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(RefView)

proc keepChoice(state: var AppState; origin: CommandOrigin; id: string) =
  # Only a window selection changes the saved id.
  state.commitKept(origin, knChange):
    inc state.refsRev
  do:
    state.project.doc.referenceId = id
    state.projectChanged()
  state.project.vib.choose(state.project.doc.referenceId, id)

proc storeReference*(state: var AppState; cmd: Command) =
  ## Queues a job to store the chosen span of a recorded trace in the reference archive.
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  let name = cmd.refStore.name.strip
  if name.len == 0:
    state.ignore(cmd, "a reference needs a name")
    return
  if state.refsLoaded:
    let problem = state.refs.nameProblem(name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  let i = state.findTrace(cmd.refStore.trace)
  if i < 0:
    state.ignore(cmd, "the trace is in no open file")
    return
  var s = state.sessions[i]
  let local = cmd.refStore.trace - s.base
  if s.derived:
    let oi = state.originIndex(s.diskPath)
    if oi < 0 or local notin 0 ..< state.sessions[oi].len:
      state.ignore(cmd, "the raw record is not open")
      return
    s = state.sessions[oi]
  let edits = state.editsAt(s.path)
  if cmd.refStore.phaseDeg != 0 and cmd.refStore.phaseDeg != 180:
    state.ignore(cmd, "the phase of a recorded trace is 0 or 180 degrees")
    return
  if edits.has(teKilled, local) or (s.filePtr != nil and
      state.traceRules.ruleHolds(s.filePtr[], local, rkKilled)):
    state.ignore(cmd, "the trace is killed")
    return
  if local in 0 ..< s.filePtr[].index.keys.len and s.filePtr[].index.keys[local].status == tsDead:
    state.ignore(cmd, "the trace is marked dead")
    return
  var record = NaN
  let g = s.gatherOf(local)
  if g >= 0 and g < s.records.len: record = s.records[g].record
  let span = indexedSpan(s.filePtr, local)
  let repair = repairOf(cmd)
  let job = state.jobs.submit(JobSpec(title: "Store a reference", lane: jlInteractive,
    reads: @[s.path], userWrite: true), storeWork(s.filePtr, s.path, s.size, local,
    cmd.refStore.fromMs,
    cmd.refStore.toMs, span.intervalUs, record, s.name, name, state.refsHome, local + 1,
    state.reversedOwnOrRule(s, local), edits.shiftOf(local), cmd.refStore.phaseDeg, repair,
    state.inbox.poster))
  if repair == irAsk: state.refIndexAsk.sent(job, cmd)

proc generateReference*(state: var AppState; cmd: Command) =
  ## Queues a job to generate a reference and store it in the archive.
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var g = cmd.refGenerate
  if not (g.dtMs > 0): g.dtMs = state.shownDtMs
  if not (g.dtMs > 0):
    state.ignore(cmd, "no sample interval: name one, or show a file that has one")
    return
  let tooLong = sweepTooLong(g)
  if tooLong.len > 0:
    state.ignore(cmd, tooLong)
    return
  if g.name.isEmptyOrWhitespace: g.name = defaultGenerateName(g)
  if state.refsLoaded:
    let problem = state.refs.nameProblem(g.name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  let repair = repairOf(cmd)
  let job = state.jobs.submit(JobSpec(title: "Generate a reference", lane: jlInteractive,
    userWrite: true),
    generateWork(g, state.refsHome, repair, state.inbox.poster))
  if repair == irAsk: state.refIndexAsk.sent(job, Command(kind: ckGenerateReference,
    refGenerate: g))

proc selectReference*(state: var AppState; cmd: Command) =
  ## Chooses the reference used by plots and refreshes correlation when it is on.
  let id = cmd.refId
  if id.len > 0 and state.refsLoaded and state.refs.findId(id) < 0:
    state.ignore(cmd, "there is no reference \"" & id & "\" in the archive")
    return
  state.keepChoice(cmd.origin, id)
  if id.len == 0:
    state.log.add(sevInfo, "references", NoReferenceChosen)
  else:
    let i = state.refs.findId(id)
    let name = if i >= 0: state.refs.entries[i].name else: id
    state.log.add(sevInfo, "references", "The plots use the reference \"" & name & "\".")
  if state.correlateOn:
    let k = state.findPanel(MainPanel)
    if k >= 0:
      let shown = state.shownFile(k)
      if shown >= 0:
        let path = state.sessions[shown].diskPath
        let oi = state.originIndex(path)
        if oi >= 0: state.startCorrelate(oi, keepView = state.derivedShown(path))

proc deleteReference*(state: var AppState; cmd: Command) =
  ## Queues a job to delete the named reference from the archive.
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.refId.len == 0:
    state.ignore(cmd, "no reference was named")
    return
  discard state.jobs.submit(JobSpec(title: "Delete a reference", lane: jlInteractive),
    deleteWork(state.refsHome, cmd.refId, state.inbox.poster))

proc renameReference*(state: var AppState; cmd: Command) =
  ## Queues a job to rename an entry in the archive.
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.refId.len == 0:
    state.ignore(cmd, "no reference was named")
    return
  if cmd.refNewName.isEmptyOrWhitespace:
    state.ignore(cmd, "a reference needs a name")
    return
  discard state.jobs.submit(JobSpec(title: "Rename a reference", lane: jlInteractive),
    renameWork(state.refsHome, cmd.refId, cmd.refNewName, state.inbox.poster))

proc clearGoneChoice(state: var AppState; id, name: string): bool =
  # A temporary selection can hide the saved id. Clear each only if it was deleted.
  let live = state.chosenReference
  if state.project.doc.referenceId == id:
    state.project.doc.referenceId = ""
    state.projectChanged()
  result = live == id
  if not result:
    state.project.vib.choose(state.project.doc.referenceId, live)
    return
  state.project.vib.choose(state.project.doc.referenceId, "")
  let sentence = referenceGone(name)
  state.log.add(sevInfo, "references", sentence & " " & NoReferenceChosen)
  for w in 0 ..< state.plots.len:
    if not state.plots[w].frozen and state.fileClosed(state.plots[w]):
      discard # `followPlots` treats it as any other change of the choice
    elif state.plots[w].view == avCorrelation and not state.plots[w].frozen and
        not state.plots[w].params.fileReference:
      state.showCorrelationProblem(w, sentence, name)
    elif state.plots[w].view == avVibrator and state.plots[w].params.projectReference and
        (not state.plots[w].frozen or state.plots[w].reference == name & " (archive)"):
      state.plots[w].goneNote = sentence &
        " The choice is the recorded reference, or the aux reference."
      state.plots[w].goneGen = state.plots[w].asked
      state.plots[w].result.note = state.plots[w].goneNote
      inc state.plots[w].revision

proc replaceOutdated(state: var AppState) =
  ## The archive is known anew: a correlated view older than its raw file, kept on show
  ## meanwhile, is made again, or the raw file is shown when it cannot be.
  for i in 0 ..< state.sessions.len:
    let path = state.sessions[i].diskPath
    if state.outdatedShown(path):
      state.startCorrelate(state.originIndex(path), keepView = true)
      break

proc takeReferences*(state: var AppState; m: sink Msg) =
  ## Applies archive replies, sparing record references on deletion. Logs even closed View failures.
  let n = m.refNews
  state.refIndexAsk.answered(m.job, n.indexBroken, n.failure)
  if n.act in {raPilotShown, raViewed} and n.pilotTrace >= 0 and
      state.findTrace(n.pilotTrace) < 0:
    return # a pilot of a file closed since: dropped
  if n.act == raPilotShown:
    if n.key == state.pilotShown.key:
      inc state.pilotShown.gen
      state.pilotShown.waiting = false
      state.pilotShown.record = n.record
      state.pilotShown.problem = n.failure
      state.pilotShown.samples = @[]
      state.pilotShown.hz = n.hz
      state.pilotShown.db = n.amps
      state.pilotShown.dtMs = n.dtMs
      state.pilotShown.note = n.note
      if n.failure.len == 0:
        state.pilotShown.samples = newSeq[float32](n.ys.len)
        for k, v in n.ys: state.pilotShown.samples[k] = float32(v)
    return
  if n.act == raViewed or (n.act == raFailed and n.window > 0):
    let i = state.refViews.findIt(it.id == n.window and it.read.answers(m.job))
    if i >= 0:
      if n.act == raFailed or n.failure.len > 0:
        state.refViews[i].waiting = false
        state.refViews[i].note = n.failure
      else:
        state.refViews[i].waiting = false
        state.refViews[i].name = n.name
        state.refViews[i].fromMs = n.fromMs
        state.refViews[i].dtMs = n.dtMs
        state.refViews[i].ys = n.ys
        state.refViews[i].hz = n.hz
        state.refViews[i].amps = n.amps
        state.refViews[i].note = ""
        if n.record.len > 0: state.refViews[i].record = n.record
        if n.pilotTrace >= 0:
          state.refViews[i].pilotTrace = n.pilotTrace
          state.refViews[i].pilotNote = n.note
          state.refViews[i].pilotTraceMs = n.pilotTraceMs
          state.refViews[i].pilotFrom = n.pilotFrom
          state.refViews[i].pilotTo = n.pilotTo
      inc state.refViews[i].revision
    if n.act == raFailed and n.failure.len > 0:
      state.log.add(sevWarning, "references", n.failure & ".")
    return
  if n.home.len > 0 and n.home == state.refsHome:
    state.refs = n.index
    state.refsLoaded = true
    inc state.refsRev
    state.replaceOutdated()
  var clearedChoice = false
  if n.act == raRenamed:
    for w in state.refViews.mitems:
      if w.refId == n.id: w.name = n.name
  elif n.act == raDeleted:
    for w in state.refViews.mitems:
      if w.refId == n.id:
        w.gone = true
        w.name = n.name
        w.note = "The reference \"" & n.name & "\" was deleted."
    clearedChoice = state.clearGoneChoice(n.id, n.name)
  if n.act == raFailed or (n.act == raListed and n.failure.len > 0):
    if n.failure.len > 0:
      state.log.add(sevWarning, "references", n.failure & ".")
  elif n.act == raStored:
    state.log.add(sevInfo, "references", "Stored the reference \"" & n.name & "\"" &
      n.index.lengthSaid(n.id) & ".")
  elif n.act == raGenerated:
    state.log.add(sevInfo, "references", "Generated the reference \"" & n.name & "\"" &
      n.index.lengthSaid(n.id) & ".")
  elif n.act == raRuleStored:
    state.log.add(sevInfo, "references",
      "Stored the reference \"" & n.name & "\", a trace of each record.")
  elif n.act == raRenamed:
    state.log.add(sevInfo, "references", "Renamed the reference to \"" & n.name & "\".")
  elif n.act == raDeleted:
    if not clearedChoice:
      state.log.add(sevInfo, "references", "Deleted the reference \"" & n.name & "\".")

proc pilotPreviewAsk*(state: var AppState; cmd: Command) =
  ## The pilot `cmd.refFromRecord` would take from the record on show, read off the
  ## UI thread; what the dialog keeps until the new one is ready.
  let rule = cmd.refFromRecord
  let (i, g) = state.shownRecord
  template shown: untyped = state.pilotShown
  proc say(state: var AppState; problem, record: string; key: string) =
    inc state.pilotShown.gen
    state.pilotShown = PilotPreview(key: key, record: record, problem: problem,
      gen: state.pilotShown.gen)
  let bad = pilotProblem(rule)
  if bad.len > 0:
    state.say(bad, "", "bad")
    return
  if i < 0:
    state.say(NoFilePilot, "", "none")
    return
  let s = state.sessions[i]
  let edits = state.editsAt(s.path)
  let (trace, record, problem) = s.pilotOfRecord(g, rule, edits,
    state.traceRules)
  let flip = trace >= 0 and state.reversedOwnOrRule(s, trace)
  let key = pilotKey(rule, s.path, record, trace, flip, "",
    if trace >= 0: pilotKeyOf(edits, trace) else: "")
  if problem.len > 0:
    state.say(problem, record, key)
    return
  if shown.key == key and (shown.waiting or shown.problem.len == 0): return
  shown.key = key
  shown.waiting = true
  shown.record = record
  shown.problem = ""
  discard state.jobs.submit(JobSpec(title: "Read this record's reference", lane: jlInteractive,
    reads: @[s.path]), pilotWork(s.filePtr, s.path, s.size, trace, rule, flip,
    (if trace >= 0: edits.shiftOf(trace) else: 0.0), record, s.base + trace, 0, key,
    rule.name, state.refsHome, state.inbox.poster))

proc pilotReference*(state: var AppState; cmd: Command) =
  ## Queues a job to store the pilot rule of `cmd.refFromRecord` in the reference archive.
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var rule = cmd.refFromRecord
  let bad = pilotProblem(rule)
  if bad.len > 0:
    state.ignore(cmd, bad)
    return
  if rule.name.isEmptyOrWhitespace: rule.name = defaultPilotName(rule)
  if state.refsLoaded:
    let problem = state.refs.nameProblem(rule.name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  discard state.jobs.submit(JobSpec(title: "Store a trace of each record", lane: jlInteractive,
    userWrite: true),
    pilotRuleWork(rule, state.refsHome, state.inbox.poster))

proc readPilotView(state: var AppState; wi: int; s: Session; trace: int; edits: FileEdits) =
  ## Reads the pilot of trace `trace` of `s` for the window `refViews[wi]`, with the trace's
  ## own reversal and time shift as they are now.
  template w: untyped = state.refViews[wi]
  w.waiting = true
  w.noFile = false
  w.pilotTrace = s.base + trace
  w.pilotFlip = state.reversedOwnOrRule(s, trace)
  w.pilotShiftMs = edits.shiftOf(trace)
  let job = state.jobs.submit(JobSpec(title: "Read the reference " & w.name,
    lane: jlInteractive, reads: @[s.path]), pilotWork(s.filePtr, s.path, s.size, trace,
    w.pilot, w.pilotFlip, w.pilotShiftMs, w.record, s.base + trace, w.id, "", w.name,
    state.refsHome, state.inbox.poster))
  w.read = initRefViewRead(job)

proc refreshPilotViews*(state: var AppState) =
  ## A View opened from a record follows its source trace's reversal and time shift.
  ## It takes the next record shown after its source file closes. The View, preview and a
  ## fixed copy show the same waveform for the same trace and rule once pending reads finish.
  for wi in 0 ..< state.refViews.len:
    template w: untyped = state.refViews[wi]
    if w.pilot.trace > 0 and not w.waiting:
      if w.pilotTrace >= 0:
        let i = state.findTrace(w.pilotTrace)
        if i >= 0:
          let s = state.sessions[i]
          let edits = state.editsAt(s.path)
          if state.reversedOwnOrRule(s, w.pilotTrace - s.base) != w.pilotFlip or
              edits.shiftOf(w.pilotTrace - s.base) != w.pilotShiftMs:
            state.readPilotView(wi, s, w.pilotTrace - s.base, edits)
      elif w.noFile:
        let (si, g) = state.shownRecord
        if si >= 0:
          let s = state.sessions[si]
          let edits = state.editsAt(s.path)
          let (trace, record, problem) = s.pilotOfRecord(g, w.pilot, edits,
            state.traceRules)
          w.record = record
          w.noFile = false
          if problem.len > 0:
            w.note = problem
          else:
            w.note = ""
            state.readPilotView(wi, s, trace, edits)

proc viewReference*(state: var AppState; cmd: Command) =
  ## Opens `cmd.refId` in its own window. The file under QC is not closed
  ## and no plot is retargeted.
  if not state.refsLoaded:
    state.ignore(cmd, "the reference archive is still being read")
    return
  let i = state.refs.findId(cmd.refId)
  if i < 0:
    state.ignore(cmd, "there is no reference \"" & cmd.refId & "\" in the archive")
    return
  let e = state.refs.entries[i]
  if e.isPilot:
    let id = state.nextRefView()
    let rule = pilotRuleOf(e)
    var w = RefView(id: id, refId: e.id, name: e.name, pilot: rule, pilotTrace: -1)
    let (si, g) = state.shownRecord
    if si < 0:
      w.note = NoFilePilot
      w.noFile = true
      state.refViews.add w
      return
    let s = state.sessions[si]
    let edits = state.editsAt(s.path)
    let (trace, record, problem) = s.pilotOfRecord(g, rule, edits,
      state.traceRules)
    w.record = record
    if problem.len > 0:
      w.note = problem
      state.refViews.add w
      return
    state.refViews.add w
    state.readPilotView(state.refViews.high, s, trace, edits)
    return
  if e.blocked or not singleFileName(e.file):
    state.ignore(cmd, "the reference \"" & e.name &
      "\" names a file outside the archive: it was not opened")
    return
  if e.missing:
    state.ignore(cmd, "the reference \"" & e.name & "\" has no file: it was not opened")
    return
  let id = state.nextRefView()
  let job = state.jobs.submit(JobSpec(title: "Read the reference " & e.name,
    lane: jlInteractive), viewWork(state.refsHome, e.file, e.id, e.name, id,
    timeStart(e), state.inbox.poster))
  state.refViews.add RefView(id: id, refId: e.id, name: e.name, waiting: true,
    read: initRefViewRead(job), fromMs: timeStart(e),
    dtMs: (if e.intervalUs > 0: e.intervalUs / 1000 else: 0.0))

proc closeRefView*(state: var AppState; cmd: Command) =
  ## Closes the reference window `cmd.refWindow`.
  let i = state.refViews.findIt(it.id == cmd.refWindow)
  if i >= 0: state.refViews.delete i
