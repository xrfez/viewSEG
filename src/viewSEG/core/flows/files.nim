## File choices, replacement of a panel's file, correlation and recording watches.
## The file on disk stays open while a derived view of it is shown. The recording
## job reads the file on a worker and keeps its result pinned until the job ends.

import std/[importutils, math, os, sequtils, strutils, tables]
import parseSEG
from processSEG/core/types import sameInterval
import ../[appstate, correlatejobs, correlateread, edits, filelist, jobs, log, panels,
  recordingkind, references, selection, session, signatures, sweeppairs, vendormaps]
from ../cutfile import readProblem
from ../reads/files import editsAt, gatherOf, pilotOfRecord, reversedOwnOrRule, traceRules
from ../reads/panels import fileTrace
from ../reads/spectra import spectraUse
from ../reads/survey import derivedShown, ended, madeWith, marksKey, originIndex, projectAuxMarks
import base
from plots import plotsUse

privateAccess(AppState)
privateAccess(VendorState)
privateAccess(CorrelateHold)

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

func indexCache*(state: AppState): lent string {.inline.} =
  ## The folder of parseSEG's index caches; "" for none.
  state.indexCache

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

proc askCorrelateAgain*(state: var AppState; path: string)
  ## A mark in force for the file at `path` changed: the correlated view of it on show, or
  ## the one being made, if any, is asked for again, as a change of the reference is.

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
