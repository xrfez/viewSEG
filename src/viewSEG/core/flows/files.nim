## File choices, replacement of a panel's file, correlation and recording watches.
## The file on disk stays open while a derived view of it is shown. The recording
## job reads the file on a worker and keeps its result pinned until the job ends.
##
## Identify opened files before applying remembered edits, mirror edits into
## receiver gathers, and queue time reads after a leap-second change.

import std/[importutils, math, monotimes, os, sequtils, strutils, tables, times]
import parseSEG
from processSEG/core/types import sameInterval
import ../[appstate, correlatejobs, correlateread, edits, filejobs, filelist, filememory,
  identity, inbox, jobs, leapfile, log, memoryjobs, panels, pathlist, project, reader,
  recordingkind, references, selection, session, signatures, sweeppairs, survey, surveyjobs,
  vendormaps]
import ../app/[crsstate, gathersources, surveystate]
import ../records/[queries, storeprotocol, storethread]
from ../cutfile import readProblem
from ../reads/files import editsAt, gatherOf, importRunning, keyOf, killedInTraces, pilotOfRecord,
  recordsAccess, recordsOn, rememberedAt, reversedOwnOrRule, shownTraces, showsOpen, storeFor,
  traceRules
from ../reads/panels import fileTrace
from ../reads/spectra import spectraUse
from ../reads/survey import chosenSignature, derivedShown, ended, importing, madeWith, marksKey,
  originIndex, projectAuxMarks
import base
from plots import plotsUse, resample

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(VendorState)
privateAccess(Pending)
privateAccess(CorrelateHold)
privateAccess(Remembered)

const
  MaxNotices* = 20 ## notices kept

proc hashFile*(state: var AppState; i: int) =
  ## Hashes every byte of `remembered[i]`'s file, on the lane of hashes (a
  ## large file's hash never holds the background work), unless that is
  ## known or under way.
  template r: untyped = state.remembered[i]
  if r.state notin {rsReading, rsLookingUp, rsSession} and not r.identity.fullKnown and
      r.hashJob == NoJob:
    let name = r.path.extractFilename
    r.hashWhy = ""
    r.hashJob = state.jobs.submit(JobSpec(title: "Confirm what " & name & " holds",
      lane: jlHashes), fullHashWork(r.path, FileIdentity(size: r.identity.size,
      quick: r.identity.quick), r.modified, state.inbox.poster))
    state.memoryWork.add r.hashJob

const SurveyBusyWords = "Survey work is running: try again when it ends"

func surveyBusy*(state: AppState): bool =
  ## Whether survey work, including an admitted file open, is still in progress.
  state.importing or state.survey.loading.anyIt(it.session == NoSession) or
    state.opening.anyIt(it.surveyOpen[] == soAdmitted) or state.project.surveyJob != NoJob or
    state.survey.surveyDbJobs.len > 0 or state.autoJob != NoJob or state.autoAwaits.len > 0

proc surveyRefused*(state: AppState): bool = state.surveyBusy or state.importRunning # D510
  ## Whether survey work or a database import prevents a new survey request.

proc refuseSurveyWork*(state: var AppState; busyAtOpen = false): bool =
  ## Warn and return true if the survey was busy at open or cannot accept work now.
  result = busyAtOpen or state.surveyRefused
  if result: state.log.add(sevWarning, "commands", SurveyBusyWords)

proc surveyOpen*(state: AppState): ref SurveyOpen =
  ## Record whether a new open can still be admitted as a survey file.
  new result
  result[] = if state.surveyRefused: soInitiallyBusy else: soUnseen

func sigIndex*(k: SignatureKind): int {.inline.} = (if k == sgVib: 1 else: 0)
  ## Index of the shared open options for this signature kind (one for .vib, zero otherwise).

func openChoiceOf*(state: AppState; path: string): OpenChoice =
  ## The options file `path` (canonical) opens with this run: those
  ## "Reopen with options" gave it, else (for a signature file) those given for every file of
  ## its kind in the listing, else the defaults.
  if path in state.openChoices: return state.openChoices[path]
  let e = state.files.find(path)
  if e >= 0 and state.files.entries[e].kind in SignatureFileKinds:
    result.signature = state.sigChoices[sigIndex(state.files.entries[e].kind.sweepKindOf)]

func partnerOf*(state: AppState; path: string): string =
  ## The other file of the sweep of signature file `path`: the list's pair, else what a search
  ## found; "" when none is known.
  result = state.files.pairs.getOrDefault(path)
  if result.len == 0 and path in state.pairAnswers: result = state.pairAnswers[path].partner

func pairArgOf*(state: AppState; path: string): SignaturePair =
  ## The `.dat` of the sweep of `.vib` `path` as an open job is given it; none for any other file
  ## or when no `.dat` is known.
  let e = state.files.find(path)
  var vib = e >= 0 and state.files.entries[e].kind == fkVib
  if not vib and path in state.pairAnswers: vib = state.pairAnswers[path].info.kind == sgDat
  let partner = if vib: state.partnerOf(path) else: ""
  if partner.len > 0:
    var info = SweepInfo()
    let d = state.files.find(partner)
    if d >= 0 and state.files.entries[d].kind == fkDat: info = state.files.entries[d].sweep
    elif path in state.pairAnswers and state.pairAnswers[path].info.kind == sgDat:
      info = state.pairAnswers[path].info
    if info.kind == sgDat and info.problem.len == 0:
      result = SignaturePair(path: partner, triggerNs: info.triggerNs,
        controller: info.controller, vibrator: info.vibrator,
        fileNumber: info.fileNumber, qc: info.qc)

func signatureKindOfPath*(state: AppState; path: string): SignatureKind =
  ## Which signature file `path` is, as an open session or the file list knows it; `sgNone` when
  ## it is neither (a file opened alone and not listed is told by its open).
  for s in state.sessions:
    if s.path == path: return s.signature.kind
  let e = state.files.find(path)
  if e >= 0: result = state.files.entries[e].kind.sweepKindOf

func surveyInEffect*(state: AppState): bool =
  ## Whether a survey is imported: a file joined with one, a survey file on the
  ## map, one kept in the project open, or an import under way (Clear survey
  ## has something to take away).
  if state.survey.joins.len > 0 or state.survey.joining.job != NoJob or
      state.survey.joining.loads.len > 0 or state.survey.joining.waits or
      state.project.doc.hasSurvey or state.project.doc.hasImport:
    return true
  for i in 0 ..< state.survey.layers.layers.len: # by index: `for l in` copies every layer
    if state.survey.layers.layers[i].origin == loSurveyFile: return true

func indexCache*(state: AppState): lent string {.inline.} =
  ## The folder of parseSEG's index caches; "" for none.
  state.indexCache

proc chooseShown*(state: var AppState) =
  ## Marks the file the main panel shows as chosen again (an open for it
  ## failed or was cancelled).
  let i = state.shownFile(state.findPanel(MainPanel))
  state.choose(if i >= 0: state.sessions[i].diskPath else: "")

proc closeIfUnused*(state: var AppState; id: SessionId) =
  ## Closes open file `id` when no panel shows it and no analysis window
  ## uses it. A derived view is closed before its origin.
  if id == NoSession: return
  if state.panels.anyIt(it.layers.anyIt(it.shows(id))): return
  if state.plotsUse(id) or state.spectraUse(id): return
  let i = state.findSession(id)
  if i >= 0:
    if state.sessions[i].gathered: # (temporary: nothing to save)
      let name = state.sessions[i].name
      state.log.add(sevInfo, "receiver gather", "The " & name[0].toLowerAscii & name[1 .. ^1] &
        " was closed.")
    state.closeSession(i, quiet = true)

proc showReplacing*(state: var AppState; k: int; file: SessionId; gather: int) =
  ## Shows `gather` of `file` in `panels[k]`, in place of what it showed,
  ## and closes the file it showed when no other panel shows it and no
  ## analysis window uses it (a pilot it correlates against): stepping
  ## through a folder keeps one file open, not every file seen. A derived
  ## view of the same file on disk does not close that file; leaving it
  ## closes the derived view first, then the file on disk.
  let shown = state.shownFile(k)
  let old = if shown >= 0: state.sessions[shown].id else: NoSession
  let oldDisk = if shown >= 0: state.sessions[shown].diskPath else: ""
  let oldDerived = shown >= 0 and state.sessions[shown].derived
  state.show(state.panels[k].id, file, gather)
  if old == NoSession or old == file: return
  let ni = state.findSession(file)
  let newDisk = if ni >= 0: state.sessions[ni].diskPath else: ""
  if newDisk.len > 0 and newDisk == oldDisk:
    if oldDerived: state.closeIfUnused(old)
    return
  if oldDerived:
    state.closeIfUnused(old)
    var origin = NoSession
    for s in state.sessions:
      if not s.derived and s.diskPath == oldDisk: origin = s.id
    state.closeIfUnused(origin)
  else:
    var derived = NoSession
    for s in state.sessions:
      if s.derived and s.diskPath == oldDisk: derived = s.id
    if derived != NoSession: state.closeIfUnused(derived)
    state.closeIfUnused(old)

proc showTrace*(state: var AppState; k: int; i: int; trace: int; record = -1) =
  ## Shows the gather of open file `sessions[i]` that holds `trace` (of
  ## SEG-D record `record`) in `panels[k]`, and selects the trace.
  let s = state.sessions[i]
  let trace = fileTrace(s, record, trace)
  let g = gatherOf(s, trace)
  if g < 0:
    state.log.add(sevWarning, s.name, s.name & " has no trace " & $trace & ".")
  else:
    if state.shownFile(k) != i: state.showReplacing(k, s.id, g)
    elif state.panels[k].layers[0].source.gather != g: state.show(state.panels[k].id, s.id, g)
    state.selection.select([s.base + trace], smReplace)

proc unlink(state: var AppState; path: string) =
  ## `path` no longer shares its edits with the other paths of its file
  ## (it changed on disk, or holds another file now): it keeps a copy of
  ## them, and the others keep theirs.
  let key = state.keyOf(path)
  inc state.editsMoved
  var others: seq[string]
  for p, k in state.editKey:
    if k == key and p != path: others.add p
  if key != path:
    state.editKey.del path
    if key in state.edits: state.edits[path] = state.edits[key]
  elif others.len > 0: # it was the key: the others move to one of theirs
    let next = others[0]
    state.editKey.del next
    if path in state.edits: state.edits[next] = state.edits[path]
    for p in others[1 .. ^1]: state.editKey[p] = next

proc askCorrelateAgain*(state: var AppState; path: string)
  ## A mark in force for the file at `path` changed: the correlated view of it on show, or
  ## the one being made, if any, is asked for again, as a change of the reference is.

proc editsChanged*(state: var AppState; path: string; step = EditStep(kind: skChange)) =
  ## The panels that show the file at `path` follow its edits: its polarity
  ## reversed or not as a whole, and their view's tiles made again when
  ## `step` changed a trace of the gather they show (any step when it is
  ## `skChange` with no traces: what is remembered came). A step that moved an auxiliary
  ## mark (or any step of that kind, as what is remembered came) asks for the correlated
  ## view again, which is a no-op when the marks it is made with are the same.
  template e: untyped = state.editsAt(path)
  let any = step.kind == skChange and step.traces.len == 0
  for j in 0 ..< state.panels.len:
    let (i, traces) = state.shownTraces(j)
    if i >= 0 and state.keyOf(state.sessions[i].path) == state.keyOf(path):
      template layer: untyped = state.panels[j].layers[0]
      let relevel = any or step.touches(teKilled) or step.filterOn.len > 0 or
        step.filterOff.len > 0 or step.shiftOn.len > 0 or step.shiftOff.len > 0
      if layer.reversed != e.allReversed:
        layer.reversed = e.allReversed
        state.resample(j, relevel = relevel)
      elif any or step.changedIn(traces):
        state.resample(j, relevel = relevel)
  if any or step.auxOn.len > 0 or step.auxOff.len > 0: state.askCorrelateAgain(path)

proc detach*(state: var AppState; i: int; since: Time) =
  ## `remembered[i]`'s file is not the content its edits were made on any more (rewritten, or
  ## another file under its name since `since`): its edits leave it before anything is shown or
  ## written. Those of a remembered content are parked (given back, with their history, if the
  ## file is confirmed as that content again: `confirm`) and said; edits of no content (kept for
  ## the session only) are set aside as "Clear all edits" does (Ctrl+Z brings them back). Its
  ## other paths, which did not change, keep theirs.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  if state.keyOf(r.path) notin state.edits: return
  if r.content != NoContent and state.recordsOn:
    var shared = false
    for j in 0 ..< state.remembered.len:
      if j != i and state.remembered[j].content == r.content and
          state.keyOf(state.remembered[j].path) == state.keyOf(r.path):
        shared = true
    state.unlink(r.path)
    var e: FileEdits
    if state.edits.pop(state.keyOf(r.path), e):
      let words = keptWords(e.kept)
      let had = not e.kept.isEmpty
      if not shared: state.parked[int64(r.content)] = move e
      if had:
        state.log.add(sevWarning, name, name & " was rewritten (other content since " &
          since.local.format("yyyy-MM-dd HH:mm:ss") & "): the edits made on its earlier " &
          "content (" & words & ") are not applied to it; they stay remembered for that " &
          "content.")
    state.editsChanged(r.path)
  else:
    state.unlink(r.path) # its other paths, a copy, did not change
    if state.edits[state.keyOf(r.path)].clearAll(kind = skSetAside):
      state.log.add(sevWarning, name, name & " changed on disk after its traces were " &
        "edited, so its kills, polarity reversals and trace filters are set aside: by trace " &
        "number they may not fit the traces it holds now. Edit > Undo (Ctrl+Z) brings them " &
        "back.")
      state.editsChanged(r.path)

proc lostRecords*(state: var AppState; i: int; why: string) =
  ## What is remembered of `remembered[i]`'s file cannot be read: its edits are for this
  ## session only, and that is said once.
  state.remembered[i].state = rsSession
  if not state.recordsSaid:
    state.recordsSaid = true
    state.log.add(sevWarning, "file memory", "What is remembered about files cannot be read " &
      "now (" & why & "): edits are kept for this session only.")

proc askLookup*(state: var AppState; i: int) =
  ## Asks the store thread for the lookup of `remembered[i]`'s stamp (its job's ask did not
  ## get an answer in time); asked again after `lookupWait` (`followLookups`).
  template r: untyped = state.remembered[i]
  r.state = rsLookingUp
  r.lookupAt = getMonoTime()
  r.lookup = state.records.send(lookupRequest(state.storeFor(r.path),
    @[LookupItem(path: r.path, stamp: stampOf(r.identity, r.modified))]))
  if r.lookup == NoRequest: state.lostRecords(i, "the store thread has stopped")

proc checkAgain*(state: var AppState; i: int) =
  ## The check of `remembered[i]`'s file goes on when it stopped: a hash that could not be
  ## taken is taken again, a lookup with no answer is asked again (the file opened again, or
  ## shown again: `ckShowFile`).
  template r: untyped = state.remembered[i]
  if r.state == rsChecking and r.hashJob == NoJob: state.hashFile(i)
  elif r.state == rsLookingUp and r.lookup != NoRequest: state.askLookup(i)

proc identify*(state: var AppState; s: Session) =
  ## Finds what is remembered about the file `s` opened (`RecordState`): its stamp read and
  ## looked up on a job (`identifyWork`), its edits refused until that is decided. A file
  ## identified before in this run and the same since (its size and time) is known already
  ## (one whose check could not read it is checked again). One that changed loses the edits
  ## made on it first (`detach`). A derived view is not a file on disk: its origin was
  ## identified when it was opened. With no records database at all, nothing is read or looked
  ## up: the file's edits are kept for the session at once (`rsSession`). When the records
  ## database cannot be reached, the stamp is still read before its edits are kept for the
  ## session (`lookUp = false`).
  if s.derived: return
  var i = state.rememberedAt(s.path)
  if i >= 0 and state.remembered[i].size == s.size and
      state.remembered[i].openModified == s.modified:
    template r: untyped = state.remembered[i]
    r.opened = getTime()
    if r.state in {rsNew, rsConfirmed} and state.recordsOn and r.job == NoJob:
      # the same size and time: its first and last bytes may still be others (a rewrite that
      # kept both), so they are read again, its edits waiting for a moment (`takeIdentified`)
      r.verifying = true
      r.job = state.jobs.submit(JobSpec(title: "Look up what is remembered about " & s.name,
        lane: jlInteractive), identifyWork(s.path, state.recordsAccess, state.inbox.poster,
        lookUp = false)) # (the stamp alone: no wait for the records database)
      state.memoryWork.add r.job
    else: state.checkAgain(i)
    return
  if i < 0:
    state.remembered.add Remembered(path: s.path)
    i = state.remembered.high
  else:
    state.detach(i, s.modified)
    for j in [state.remembered[i].job, state.remembered[i].hashJob]:
      if j != NoJob: discard state.jobs.cancel(j)
  state.remembered.replaceAt i, Remembered(path: s.path, size: s.size,
    openModified: s.modified, modified: s.modified, opened: getTime(),
    identity: FileIdentity(size: s.size), state: rsReading)
  template r: untyped = state.remembered[i]
  if state.records.isNone:
    # no records database at all: nothing to remember, so the edits are the session's now
    r.state = rsSession
    return
  if not state.recordsOn:
    # the stamp alone, so a later gather can tell a rewrite from the content the edits were
    # made on; edits wait until it is read (`rsReading`)
    r.job = state.jobs.submit(JobSpec(title: "Read the stamp of " & s.name,
      lane: jlInteractive), identifyWork(s.path, RecordsAccess(), state.inbox.poster,
      lookUp = false))
    state.memoryWork.add r.job
    return
  r.job = state.jobs.submit(JobSpec(title: "Look up what is remembered about " & s.name,
    lane: jlInteractive), identifyWork(s.path, state.recordsAccess, state.inbox.poster))
  state.memoryWork.add r.job

proc notify*(state: var AppState; severity: Severity; text: string)
  ## A brief notice for the frontend to show: a background job ended.

proc sayCorrelate*(state: var AppState; text: string; failure = false) =
  ## Shows `text` on the status line, and logs it once until the reason changes.
  let text = ended(text)
  state.correlateNote = text
  if text.len == 0 or text == state.correlateSaid: return
  state.correlateSaid = text
  state.log.add(if failure: sevWarning else: sevInfo, "correlate", text)

proc showRawOf*(state: var AppState; path: string) =
  ## Shows the raw session of `path` in the Seismic window, keeping its gather.
  let path = diskOf(path)
  let k = state.findPanel(MainPanel)
  if k < 0: return
  let i = state.originIndex(path)
  if i < 0 or state.shownFile(k) == i: return
  var gather = 0
  if state.panels[k].layers.len > 0: gather = state.panels[k].layers[0].source.gather
  state.showReplacing(k, state.sessions[i].id, gather)

proc dropHold*(state: var AppState) =
  ## Cancels the correlation running and keeps its hold until the job ends.
  if state.correlate.isNil: return
  if state.correlate.job != NoJob: discard state.jobs.cancel(state.correlate.job)
  state.correlateRetired.add state.correlate
  state.correlate = nil

type
  RefPlan* = object ## Reference, marks and load request, or the reason correlation cannot start.
    why: string
    refId: string
    load: CorrelateLoad
    marked: seq[AuxMark]
    notes: seq[string]

proc planReferenceOf*(state: AppState; i: int): RefPlan =
  ## The chosen reference as a correlation takes it, or why it cannot. Reads no file.
  let s = state.sessions[i]
  let picked = markedAuxiliaries(s.filePtr, s.gathers, s.records,
    state.editsAt(s.path).auxMarks, state.projectAuxMarks)
  result.marked = picked.marked
  result.notes = picked.notes
  result.load.pilotTrace = -1
  if state.chosenRef.len == 0:
    result.why = NoReferenceChosen
    return
  if not state.refsLoaded:
    result.why = "The reference archive has not been read"
    return
  let e = state.refs.findId(state.chosenRef)
  if e < 0:
    result.why = referenceGone(state.chosenRef)
    return
  let entry = state.refs.entries[e]
  result.refId = entry.id
  if entry.missing or entry.blocked:
    result.why = referenceGone(entry.name)
    return
  if entry.isPilot:
    let k = state.findPanel(MainPanel)
    var gather = 0
    if k >= 0 and state.panels[k].layers.len > 0:
      gather = state.panels[k].layers[0].source.gather
    let rule = entry.pilotRuleOf
    let edits = state.editsAt(s.path)
    let picked = s.pilotOfRecord(gather, rule, edits,
      state.traceRules)
    if picked.trace < 0:
      result.why = if picked.problem.len > 0: picked.problem else: "this record has no recorded reference and no aux reference"
      return
    result.load = CorrelateLoad(pilotTrace: picked.trace, pilot: rule,
      flip: state.reversedOwnOrRule(s, picked.trace), shiftMs: edits.shiftOf(picked.trace),
      record: picked.record)
    return
  let dt = markedDtMs(s.filePtr, result.marked)
  let refMs = if entry.intervalUs > 0 and entry.intervalUs < Inf: entry.intervalUs / 1000.0
              else: NaN
  if refMs > 0 and dt > 0 and not sameInterval(refMs, dt):
    result.why = intervalRefusal(refMs, dt)
    return
  if entry.file.len == 0 or state.refsHome.len == 0:
    result.why = referenceGone(entry.name)
    return
  result.load = CorrelateLoad(refPath: state.refsHome / entry.file, pilotTrace: -1)

proc planReference(state: AppState; i: int): RefPlan =
  ## `planReferenceOf`, its `refId` also naming the marks, so a change of a mark is a new
  ## correlation.
  result = state.planReferenceOf(i)
  result.refId.add marksKey(result.marked)

proc startCorrelate*(state: var AppState; originIndex: int; keepView: bool) =
  ## Correlates open raw session `originIndex` with the chosen reference.
  ## `keepView`: leave a derived view of that file shown until the new one is ready.
  if not state.correlateOn: return
  if originIndex notin 0 ..< state.sessions.len: return
  let s = state.sessions[originIndex]
  if s.derived: return
  var already = false
  try:
    already = alreadyCorrelated(s.filePtr)
  except SegTruncatedError as e:
    if not keepView or not state.derivedShown(s.diskPath): state.showRawOf(s.diskPath)
    state.sayCorrelate(s.name & ": " & readProblem(e), failure = true)
    return
  if already:
    state.showRawOf(s.diskPath)
    state.sayCorrelate(s.name & " is already correlated (its header says so): shown as it is")
    return
  let plan = state.planReference(originIndex)
  if plan.why.len > 0:
    # A view made with other marks, and no new one can be made: left as a failed
    # correlation is (raw, off). The same marks keep the view (the archive may still be loading).
    let viewStale = state.derivedShown(s.diskPath) and
      not madeWith(state.correlateRef, plan.marked)
    let jobStale = not state.correlate.isNil and state.correlate.origin == s.diskPath and
      not madeWith(state.correlate.refId, plan.marked)
    if viewStale or jobStale:
      state.correlateOn = false
      state.dropHold()
      state.showRawOf(s.diskPath)
    elif not keepView or not state.derivedShown(s.diskPath):
      state.showRawOf(s.diskPath)
    state.sayCorrelate(plan.why)
    return
  if not state.correlate.isNil and state.correlate.origin == s.diskPath and
      state.correlate.refId == plan.refId:
    return
  if state.correlateRef == plan.refId:
    var derived = -1
    for j, x in state.sessions:
      if x.derived and x.diskPath == s.diskPath: derived = j
    if derived >= 0:
      let k = state.findPanel(MainPanel)
      if k >= 0 and not (keepView and state.shownFile(k) == derived):
        var gather = 0
        if state.panels[k].layers.len > 0: gather = state.panels[k].layers[0].source.gather
        state.showReplacing(k, state.sessions[derived].id, gather)
      state.correlateNote = ""
      return
  state.dropHold()
  inc state.correlateGen
  let hold = CorrelateHold(origin: s.diskPath, refId: plan.refId, gen: state.correlateGen,
    job: NoJob)
  var ask = CorrelateAsk(file: s.filePtr, path: s.diskPath, marked: plan.marked,
    markNotes: plan.notes)
  let load = plan.load
  let slot = addr hold.result
  let job = state.jobs.submit(JobSpec(title: "Correlate " & s.diskPath.extractFilename,
    lane: jlBackground, reads: @[s.diskPath], auto: true),
    correlateOrView(ask, load, state.correlateLimit, slot))
  hold.job = job
  state.correlate = hold
  state.correlateNote = ""

proc openHeld*(state: var AppState; path: string) =
  ## Opens `path` again without showing it, then correlates it. The derived view stays
  ## until the new one is ready. An origin already open is correlated at once.
  let i = state.originIndex(path)
  if i >= 0:
    state.startCorrelate(i, keepView = true)
    return
  for o in state.opening.mitems:
    if o.path == path and not o.unwanted:
      o.hold = true
      o.panel = NoPanel
      return
  let job = state.jobs.submit(JobSpec(title: "Open " & path.extractFilename,
    lane: jlInteractive, reads: @[path]), openFileWork(path, state.inbox.poster,
    indexCacheFile(state.indexCache, path), choice = state.openChoiceOf(path),
    pair = state.pairArgOf(path)))
  state.opening.add Pending(job: job, path: path, panel: NoPanel, hold: true,
    by: state.openedBy.getOrDefault(path), surveyOpen: state.surveyOpen())

proc followLeap*(state: var AppState)
  ## The next open file has its times read again, once no import, station-move
  ## job or other leap job holds a file.

proc warnStatedCrs*(state: var AppState; s: Session) =
  ## One warning per file and run when none of the systems the file's headers state (a code
  ## each) is the project's: its coordinates are used as they are. Decided from what the
  ## open job read (`Session.crs`); nothing is read or transformed here.
  state.crs.warnStatedCrs(s, state.project.dir, state.project.doc.crs, state.log)

proc adoptDerived*(state: var AppState; s: sink Session) =
  ## Shows a session already bound with `asDerived` in the main panel. The
  ## file on disk stays open. Not identified, not added to the recent files,
  ## and not watched under its own path. A derived view of that file already
  ## open is closed once this one is shown.
  if s.isNil or not s.derived: return
  let origin = s.diskPath
  var previous = NoSession
  for x in state.sessions:
    if x.derived and x.diskPath == origin: previous = x.id
  var gather = 0
  let k = state.findPanel(MainPanel)
  if k >= 0 and state.panels[k].layers.len > 0:
    let shown = state.shownFile(k)
    if shown >= 0 and state.sessions[shown].diskPath == origin:
      gather = state.panels[k].layers[0].source.gather
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  gather = if s.gathers.len == 0: -1 else: clamp(gather, 0, s.gathers.high)
  state.sessions.add s
  state.watchOpen()
  if k >= 0: state.showReplacing(k, id, gather)
  state.choose(origin)
  if previous != NoSession: state.closeIfUnused(previous)

proc noteSessionFiles*(state: AppState; looks: var seq[SourceLook]) =
  ## A source whose session edits were made on other content than the gather read is named with
  ## the files that changed on disk (`noteSessionChange`).
  for look in looks.mitems:
    let r = state.rememberedAt(look.path)
    if r >= 0 and state.remembered[r].state == rsSession and state.remembered[r].stamped:
      look.noteSessionChange(state.remembered[r].identity, not state.editsAt(look.path).isEmpty)

proc mirrorGather*(state: var AppState; i: int) =
  ## The edits receiver gather `sessions[i]` shows: each trace's file's, by the gather's
  ## numbers (`gathersources`), those the file opened in this run shows when it holds what the
  ## gather read, else those remembered of it; as no step of the gather's own.
  let s = state.sessions[i]
  let byFile = s.tracesBySource
  var lists = EditLists()
  for f, look in state.gatherSources.sourcesOf(s.path):
    if f < byFile.len:
      if state.showsOpen(look): lists.addSourceEdits(s, byFile[f], state.editsAt(look.path).shown)
      elif look.standing == ssRemembered: lists.addSourceEdits(s, byFile[f], look.lists)
  lists.settle()
  template e: untyped = state.edits.mgetOrPut(state.keyOf(s.path), FileEdits())
  let was = e.revision
  e.mirror(lists)
  if e.revision != was: state.editsChanged(s.path)

func gatherWords*(state: AppState; i: int): string =
  ## What receiver gather `sessions[i]` shows of its files' edits, in words (`words`).
  let s = state.sessions[i]
  var opened: seq[bool] = @[]
  for look in state.gatherSources.sourcesOf(s.path): opened.add state.showsOpen(look)
  state.gatherSources.words(s.path, opened, state.killedInTraces(i, 0 ..< s.len).len)

proc notify*(state: var AppState; severity: Severity; text: string) =
  state.notices.add Notice(severity: severity, text: text, serial: state.nextNotice)
  inc state.nextNotice
  if state.notices.len > MaxNotices: state.notices.delete(0)

proc pauseLeapReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## leap-second re-read that needs it to itself; their tiles stay drawn.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.leapPaused:
        state.leapPaused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc followLeap*(state: var AppState) =
  if state.leapJob != NoJob or state.movesJob != NoJob or state.importing: return
  while state.leapQueue.len > 0:
    let id = state.leapQueue[0]
    state.leapQueue.delete(0)
    let i = state.findSession(id)
    if i >= 0:
      let s = state.sessions[i]
      if not s.isSignature and not s.gathered:
        state.pauseLeapReaders(s.path)
        state.leapSession = id
        state.leapName = s.name
        state.leapDone = false
        state.leapChanged = false
        state.leapJob = state.jobs.submit(JobSpec(title: "Read times again for " & s.name,
          lane: jlInteractive, exclusive: @[s.path]), leapRereadWork(s.filePtr, s.path, s.id,
          state.jobs.holdRelease, state.inbox.poster))
        return

proc preparedAsWanted*(state: AppState; path: string): bool =
  ## Whether the file prepared was decoded as `path` opens now: a signature file with the
  ## options and the pair that its open would give it (the list's choice may have changed, or a
  ## `.dat` have been found, since).
  let s = state.prepared.session
  if not s.isSignature: return true
  s.signature.choice == chosenSignature(state.openChoiceOf(path).signature, s.signature.kind) and
    s.signature.pair == state.pairArgOf(path).path

proc askCorrelateAgain*(state: var AppState; path: string) =
  let oi = state.originIndex(path)
  if oi >= 0 and state.correlateOn and (state.derivedShown(state.sessions[oi].diskPath) or
      (not state.correlate.isNil and state.correlate.origin == state.sessions[oi].diskPath)):
    state.startCorrelate(oi, keepView = true)

proc watchRecording*(state: var AppState; wanted: bool) =
  ## Keeps a job reading the shown file as a recording (`describeRecording`)
  ## while `wanted` (the cut dialog is open) or while the Files panel does not know the
  ## file's kind (it was too large to be opened for it, `ksNotKnown`, or is multiplexed,
  ## `ksMultiplexed`; the facts give the
  ## row its kind): started once its keys are read
  ## and again when the shown file or its keys change, cancelled when no longer
  ## wanted or the file changes. Call it every frame; it does nothing when
  ## nothing changed.
  let shown = state.shownFile(state.findPanel(MainPanel))
  let row = if shown >= 0: state.files.find(state.sessions[shown].path) else: -1
  let rowAsks = row >= 0 and state.files.entries[row].kindState in {ksNotKnown, ksMultiplexed}
  let usable = (wanted or rowAsks) and shown >= 0 and not state.sessions[shown].derived and
    not state.sessions[shown].isSignature and state.sessions[shown].filePtr[].hasKeys
  let key = if usable: (int(state.sessions[shown].id), state.sessions[shown].keysRevision,
                state.vendor.gen)
            else: (-1, 0, 0)
  if state.recJob != NoJob and (not usable or key != state.recKey):
    discard state.jobs.cancel(state.recJob)
    state.recJob = NoJob
    state.recSink = nil
  if not usable:
    state.recHave = false
    state.recKey = key
  elif state.recJob == NoJob and (key != state.recKey or not state.recHave):
    let s = state.sessions[shown]
    let dtMs = seismicDtMs(s.filePtr)
    state.recKey = key
    state.recPath = s.path
    state.recHave = false
    if dtMs.isNaN or dtMs <= 0:
      # the answer for this key: not asked again, so no trace is walked every frame
      state.recFacts = RecordingFacts()
      state.recWhy = NoSampleIntervalWords
      state.recHave = true
    else:
      state.recSink = RecordingSink()
      state.recJob = state.jobs.submit(JobSpec(title: "Read " & s.name & " as a recording",
        lane: jlBackground, reads: @[s.diskPath]),
        recordingFactsWork(s.filePtr, s.diskPath, dtMs, currentVendors(), addr state.recSink[]))
      state.holdRef(state.recJob, state.recSink)
