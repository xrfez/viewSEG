## Open a file from the list or a shot, show it in a panel and reopen it when its
## contents or options change. Reopening the same traces can keep the selection.
## A matching trace count can restore the survey join. Plot positions need matching traces.
##
## Identify opened files before applying remembered edits, mirror edits into
## receiver and CMP gathers, and queue time reads after a leap-second change. The file on
## disk stays open while its correlated view is shown. The recording job reads
## the file on a worker and keeps its result pinned until the job ends.

import std/[algorithm, importutils, math, monotimes, options, os, sequtils, sets, strutils, tables,
  times]
import parseSEG
from processSEG/core/types import sameInterval
import ../[analysisreader, appstate, command, correlatejobs, correlateread, diskio, edits,
  filejobs, filelist, filememory, identity, inbox, jobs, leapfile, log, mapstate, memoryjobs,
  panels, pathlist, project, reader, recordingkind, references, selection, session, settings,
  shots, signatures, spectra, spectrumreader, stationmoves, sweeppairs, survey, surveyjobs,
  vendormaps, watch]
import ../app/[browsedrop, crsstate, gathersources, namedfiles, surveydoor, surveystate]
import ../app/reopenchoices
import ../records/[queries, storeprotocol, storethread]
from ../cutfile import readProblem
from ../settingsnif import MaxRecent
from ../reads/files import canonical, chosenReference, editsAt, gatherOf, importRunning, keyOf,
  killedInTraces, pilotOfRecord, recordsAccess, recordsOn, rememberedAt, reversedOwnOrRule,
  shownTraces, showsOpen, storeFor, traceRules
from ../reads/helpers import plural
from ../reads/panels import fileTrace, findSpectrum, joinedOf, otherComing, surveyMatchable
from ../reads/project import preparedCurrent
from ../reads/settings import keeps, leapFilePath
from ../reads/spectra import spectraUse
from ../reads/survey import chosenSignature, derivedShown, ended, importing, includesSubfolders,
  listedSurvey, madeWith,
  marksKey, originIndex, projectAuxMarks, stationMoves
import base
from panelviews import resample
from fftwindows import askAgain
from plots import askReopenedPlot, attachRestoredPlots, findPlot, plotsUse
from survey as flowSurvey import checkRecords, loaded, loadSurvey, readPositions, startJoin

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(VendorState)
privateAccess(Pending)
privateAccess(SurveyOpen)
privateAccess(Reopen)
privateAccess(CorrelateHold)
privateAccess(Remembered)

const
  MaxNotices* = 20 ## notices kept

type
  Carry = object
    ## What a file that is opened again keeps, taken from the open file when
    ## the new one takes its place: its selection, geometry join and analysis windows.
    sameTraces: bool
    oldBase, count: int ## the old file's first survey-wide id, and its traces
    selected: seq[int] ## the selected traces, as survey-wide ids
    joined: bool
    join: Joined
    plots, spectra: seq[int] ## the ids of the windows of its traces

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

const
  SurveyBusyWords = "Survey work is running: try again when it ends"
  SurveyCheckWords = "The project's survey is being checked: try again in a moment"

func surveyWorkRuns*(state: AppState): bool =
  ## Whether survey work a project close, a project open or the quit waits for is in
  ## progress, including an admitted file open: `surveyBusy` without the open project's
  ## question to its records database (`askingHeld`). A leave does not wait for that answer:
  ## leaving the project inside the program drops the question (`dropHeldAsk`), and the quit
  ## reads no more mail.
  state.importing or state.survey.loading.anyIt(it.session == NoSession) or
    state.opening.anyIt(it.surveyOpen.admission == saAdmitted) or
    state.project.surveyJob != NoJob or state.survey.surveyDbJobs.len > 0

func surveyBusy*(state: AppState): bool =
  ## Whether survey work (`surveyWorkRuns`) or the open project's question to its records
  ## database (`askingHeld`) is still in progress: new survey work waits for both.
  state.surveyWorkRuns or state.survey.askingHeld

func surveyRefusal*(state: AppState): SurveyRefusal =
  ## The reason a survey request must wait, as it stands when the caller asks.
  if state.surveyWorkRuns or state.importRunning: result = srfWorking
  elif state.survey.askingHeld: result = srfChecking
  else: result = srfNone

func surveyWorkRefusal*(state: AppState; busyAtOpen = srfNone): string =
  ## The reason a survey request must wait, captured at file open or checked now.
  ## Empty when the request can go ahead.
  let reason = if busyAtOpen == srfNone: state.surveyRefusal else: busyAtOpen
  case reason
  of srfNone: ""
  of srfWorking: SurveyBusyWords
  of srfChecking: SurveyCheckWords

proc refuseSurveyWork*(state: var AppState; busyAtOpen = srfNone): bool =
  ## Logs a refusal captured when the file was named, or the current reason.
  ## Returns whether the request was refused.
  let why = state.surveyWorkRefusal(busyAtOpen)
  result = why.len > 0
  if result: state.log.add(sevWarning, "commands", why)

proc surveyOpen*(state: AppState): ref SurveyOpen =
  ## Captures the survey refusal when a file is named, before its kind is known.
  new result
  result.refusal = state.surveyRefusal

proc admitSurveyOpen*(state: var AppState; opening: ref SurveyOpen): bool =
  ## Admits or refuses the survey files of one Open request together.
  case opening.admission
  of saAdmitted: result = true
  of saRefused: discard
  of saPending:
    result = not state.refuseSurveyWork(opening.refusal)
    opening.admission = if result: saAdmitted else: saRefused

func sigIndex*(k: SignatureKind): int {.inline.} = (if k == sgVib: 1 else: 0)
  ## Index of the shared open options for this signature kind (one for .vib, zero otherwise).

func storedReopenChoice*(state: AppState; path: string): ReopenChoice =
  ## The remembered choice for canonical `path`, including options hidden in the dialog.
  ## Falls back to listing-wide options for a signature file, or the defaults.
  if path in state.openChoices:
    result = state.openChoices[path]
  else:
    var choice = OpenChoice()
    let e = state.files.find(path)
    if e >= 0:
      if state.files.entries[e].kind in SignatureFileKinds:
        choice.signature = state.sigChoices[sigIndex(state.files.entries[e].kind.sweepKindOf)]
    result = initReopenChoice(choice)

func reopenChoiceOf*(state: AppState; path: string): OpenChoice {.inline.} =
  ## Returns the choice to display and edit for canonical `path`.
  state.storedReopenChoice(path).remembered

func openChoiceOf*(state: AppState; path: string): OpenChoice {.inline.} =
  ## Returns the choice to apply when opening canonical `path` this run.
  state.storedReopenChoice(path).applied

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
      state.project.surveyHeld:
    return true
  for i in 0 ..< state.survey.layers.layers.len: # by index: `for l in` copies every layer
    if state.survey.layers.layers[i].origin == loSurveyFile: return true

func indexCache*(state: AppState): lent string {.inline.} = ## Index cache folder, or "" for none.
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
      if state.sessions[i].isCmpGather:
        state.log.add(sevInfo, "CMP gather", "The " & name & " was closed.")
      else:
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
    state.keepSelected()

proc showListedShot*(state: var AppState; cmd: Command): bool
  ## `ckShowPoints` on a survey source no open file's trace was recorded at:
  ## the main panel shows the record a listed file holds of its shot (opened
  ## first, as the user's click asked): the latest (the first listed), or
  ## the one of file `cmd.shotPath`; false when no listed file has one.

proc mark(state: var AppState; path: string; short, seen: bool) =
  ## Marks the file list's entry of `path`: with `short`, as ending before
  ## its last trace (when the watch finds it steady); with `seen`, as not new.
  let i = state.files.find(path)
  if i >= 0:
    template e: untyped = state.files.entries[i]
    let was = (e.status, e.isNew)
    if short and e.status == fsSteady: e.status = fsShort
    if seen: e.isNew = false
    if (e.status, e.isNew) != was: state.files.changedAt(i)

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
  ## Queue a notice for the frontend, dropping the oldest above `MaxNotices`.

proc reopen*(state: var AppState; i: int; now: bool)
  ## Releases the changed file `sessions[i]` and reports a dropped selection.
  ## Seismic reopens it now or, with `now` false, once it stops changing. Returning
  ## panels keep their display, view and component filter. Aux follows Seismic.
  ## For a derived view, the origin is opened again.

proc reopenRaw(state: var AppState; i: int; now, saySelection: bool)

proc showAgain*(state: var AppState; path: string)
  ## Shows `path` in every panel that waits for it, at the gather it showed: at
  ## once when it is open, which ends their waits, else once an open job opened
  ## it (`adoptOpened`); an open that fails leaves them waiting. For a held
  ## derived view, opens its origin again for correlation. A panel in which another
  ## file is being opened keeps waiting: `path` never takes the place of a file asked
  ## for since, and comes back only if that open shows nothing (`resumeReturns`).

proc showPath*(state: var AppState; k: int; path: string; gather = 0; follow = false;
    by: CommandOrigin; asked = OpenChoice(); forced = false)
  ## Shows the file at `path` (canonical) in `panels[k]`, in place of the
  ## one it shows, as `by` asked: at once when it is open, else once an open
  ## job opened it (at `gather`; with `follow`, only if it is whole). With
  ## `forced`, that open uses `asked` rather than the choice already in
  ## force. Choosing another file withdraws this panel's earlier request. A
  ## file the panel waits for after a change on disk comes at the gather it was on.
  ## An open no panel still waits for is cancelled and dropped if it arrives.
  ## A derived session's key is the file on disk: it is never opened or
  ## watched as a path.
  ## A survey file named by the window goes to Import survey.

proc openingFor(state: AppState; path: string): int =
  result = -1
  for i, o in state.opening:
    if o.path == path and not o.unwanted:
      let info = state.jobs.info(o.job)
      if info.isNone or info.get.state != jsCancelled: result = i

proc showReturning*(state: var AppState; path: string; panel: PanelId; gather: int;
    by: CommandOrigin) =
  ## Shows `path` again in `panel`, if it is still there, at `gather`, the
  ## gather it showed before the file changed on disk. The open it waits for
  ## (one already asked for included) is a return: a file opened meanwhile
  ## without a panel of its own takes its place (`supersedeReturn`).
  let k = state.findPanel(panel)
  if k >= 0:
    state.showPath(k, path, gather, by = by)
    if state.originIndex(path) < 0:
      let o = state.openingFor(path)
      if o >= 0:
        state.opening[o].gather = gather
        state.opening[o].returns = true

func selectedIn(state: AppState; s: Session): seq[int] =
  ## The survey-wide ids of the selected traces in `s`.
  result = @[]
  for t in state.selection.selected:
    if t in s: result.add t
  result.sort()

func changedUnread*(state: AppState; path: string): bool =
  ## Whether `path` was gone or being changed since it was read: what
  ## its size and time say of it is not enough.
  dmUnread in state.onDiskSaid.getOrDefault(path)

proc carryOf(state: AppState; was, s: Session): Carry =
  ## What the reopened file `s` can keep from the previous session `was`.
  result = Carry(oldBase: was.base, count: was.len, selected: state.selectedIn(was),
    sameTraces: s.sameOpenVersion(was) and not state.changedUnread(s.path))
  if result.sameTraces: s.noteTraceOrigin(was.traceOrigin)
  let j = state.joinedOf(was.id)
  if j >= 0: (result.joined, result.join) = (true, state.survey.joins[j])
  for w in state.plots:
    if w.traces.len > 0 and w.traces[0] in was: result.plots.add w.id
  for w in state.spectra:
    if w.id != LiveSpectrum and w.traces.len > 0 and w.traces[0] in was: result.spectra.add w.id

proc switchOff(state: var AppState; k: int; components: set[uint8]) =
  ## Restores the components switched off before this panel changed files.
  if components != {}:
    state.panels[k].layers[0].filter.components = components
    state.newSource(k)

proc carryOver(state: var AppState; c: Carry; i: int) =
  ## Transfers the selection and plot positions when the traces match, and the
  ## survey join when the counts match. Following windows choose again after an
  ## unconfirmed reopen. Frozen windows keep their pictures.
  let s = state.sessions[i]
  var kept, dropped: seq[string]
  let windows = c.plots.len + c.spectra.len
  let wordsOf = if windows == 1: "1 plot window" else: $windows & " plot windows"
  if c.selected.len > 0 or c.joined or windows > 0:
    if c.count == s.len:
      let shift = s.base - c.oldBase
      let old = c.oldBase..<c.oldBase + c.count
      if c.sameTraces:
        if c.selected.len > 0:
          var ids = newSeq[int](c.selected.len)
          for k, t in c.selected: ids[k] = t + shift
          state.selection.select(ids, smAdd)
          kept.add "the selection"
        for id in c.plots:
          let w = state.findPlot(id)
          if w >= 0:
            # A window can also hold traces from another file.
            for t in state.plots[w].traces.mitems:
              if t in old: t += shift
            for t in state.plots[w].result.pick.traces.mitems:
              if t in old: t += shift
            inc state.plots[w].revision
            if not state.plots[w].frozen: state.askReopenedPlot(w)
        for id in c.spectra:
          let w = state.findSpectrum(id)
          if w >= 0:
            for t in state.spectra[w].traces.mitems:
              if t in old: t += shift
            inc state.spectra[w].revision
            discard state.askAgain(w)
        if windows > 0: kept.add wordsOf
      elif c.selected.len > 0:
        dropped.add "the selection"
      if c.joined:
        if state.importing:
          dropped.add "the survey join (an import is under way)"
        else:
          state.startJoin(i, Command(kind: ckJoin, joinFile: s.id, joinFiles: c.join.files,
            joinOptions: c.join.options, joinUnits: c.join.units, origin: coWindow),
            carried = true)
          kept.add "matching the survey again"
    else:
      if c.selected.len > 0: dropped.add "the selection"
      if c.joined: dropped.add "the survey join"
  if (kept.len > 0 and not s.derived) or dropped.len > 0:
    var text = s.name & " opened again:"
    if kept.len > 0: text &= " kept " & kept.join(", ")
    if dropped.len > 0:
      text &= (if kept.len > 0: ";" else: "") & " dropped " & dropped.join(", ")
      if c.count != s.len:
        text &= " (it has " & plural(s.len, "trace") & ", it had " & plural(c.count, "trace") & ")"
      elif c.selected.len > 0 and not c.sameTraces:
        text &= " (could not confirm the same traces)"
    state.log.add(sevInfo, s.name, text & ".")

proc openAsItWas*(state: var AppState; o: Pending) =
  ## The file was let go of to be shown again, and the reopen did not take:
  ## open it with the choice in force, so it is not left closed.
  let panel = if o.panel == NoPanel: MainPanel else: o.panel
  state.showReturning(o.path, panel, o.gather, o.by)

proc reopenFailed(state: var AppState; o: Pending; s: Session; why: string) =
  ## A reopen with options whose file did not open with traces: the file is
  ## as it was, the choice too (it is written only once a reopen is taken
  ## in), and the log says so once. One the watch already let go of is
  ## opened again as it was.
  var problems, errors = 0
  var first = ""
  for d in s.file.log:
    if d.severity in {sevError, sevFatal}:
      inc errors
      if first.len == 0: first = d.msg
    if d.severity >= sevWarning: inc problems
  let name = o.path.extractFilename
  let text = "Reopening " & name & " with " & choiceText(o.tried.applied) & " failed: " & why &
    (if first.len > 0: " (" & first & (if problems > 1: "; and " & $(problems - 1) &
      " more problems" else: "") & ")" else: "") &
    (if o.revived: ". It is opened again as it was." else: ". It stays as it was.")
  state.log.add(sevError, name, text)
  state.notify(sevError, text)
  if o.revived:
    for p in state.opening.mitems:
      if p.job == o.job: p.unwanted = true
    state.openAsItWas(o)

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
  if state.chosenReference.len == 0:
    result.why = NoReferenceChosen
    return
  if not state.refsLoaded:
    result.why = "The reference archive has not been read"
    return
  let e = state.refs.findId(state.chosenReference)
  if e < 0:
    result.why = referenceGone(state.chosenReference)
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

proc marksKeyOf*(state: AppState; i: int): string {.inline.} =
  ## The correlation marks of open file `i`, encoded as the key compared on project changes.
  marksKey(state.planReferenceOf(i).marked)

proc planReference(state: AppState; i: int): RefPlan =
  ## `planReferenceOf`, its `refId` also naming the marks, so a change of a mark is a new
  ## correlation.
  result = state.planReferenceOf(i)
  result.refId.add marksKey(result.marked)

proc outdatedShown*(state: AppState; path: string): bool =
  ## Whether the Seismic window shows a correlated view older than the open raw file at
  ## `path`: it was made from what that file held before it was read again.
  if state.derivedShown(path):
    let raw = state.originIndex(path)
    if raw >= 0:
      let shown = state.shownFile(state.findPanel(MainPanel))
      result = int(state.sessions[shown].id) < int(state.sessions[raw].id)

proc startCorrelate*(state: var AppState; originIndex: int; keepView: bool) =
  ## Correlates open raw session `originIndex` with the chosen reference.
  ## `keepView`: leave a derived view of that file shown until the new one is ready. An
  ## outdated one (`outdatedShown`) is not left when there will be no new one.
  if not state.correlateOn: return
  if originIndex notin 0 ..< state.sessions.len: return
  let s = state.sessions[originIndex]
  if s.derived: return
  var already = false
  try:
    already = alreadyCorrelated(s.filePtr)
  except SegTruncatedError as e:
    if not keepView or not state.derivedShown(s.diskPath) or state.outdatedShown(s.diskPath):
      state.showRawOf(s.diskPath)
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
    elif not keepView or not state.derivedShown(s.diskPath) or
        (state.refsLoaded and state.outdatedShown(s.diskPath)):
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
  let hold = CorrelateHold(origin: s.diskPath, traceOrigin: s.traceOrigin, refId: plan.refId,
    gen: state.correlateGen, job: NoJob)
  let ask = CorrelateAsk(file: s.filePtr, path: s.diskPath, marked: plan.marked,
    markNotes: plan.notes, unknownStarts: s.unknownIndicesPtr, ownStarts: s.ownIndicesPtr)
  let load = plan.load
  let slot = addr hold.result
  let job = state.jobs.submit(JobSpec(title: "Correlate " & s.diskPath.extractFilename,
    lane: jlBackground, reads: @[s.diskPath], auto: true),
    correlateOrView(ask, load, state.correlateLimit, slot))
  hold.job = job
  state.correlate = hold
  state.correlateNote = ""

proc openHeld(state: var AppState; path: string) =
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
    pair = state.pairArgOf(path), renewIndex = state.changedUnread(path)))
  state.opening.add Pending(job: job, path: path, panel: NoPanel, hold: true,
    by: state.openedBy.getOrDefault(path), surveyOpen: state.surveyOpen())

proc followLeap*(state: var AppState)
  ## The next open file has its times read again, once no import, station-move
  ## job or other leap job holds a file.

proc warnStatedCrs(state: var AppState; s: Session) =
  ## One warning per file and run when none of the systems the file's headers state (a code
  ## each) is the project's: its coordinates are used as they are. Decided from what the
  ## open job read (`Session.crs`); nothing is read or transformed here.
  state.crs.warnStatedCrs(s, state.project.dir, state.project.doc.crs, state.log)

proc supersedeOpen(state: var AppState; panel: PanelId; path: string) =
  # `path` asked for in `panel` withdraws the panel's open of another file. What the panel
  # waits for stays until a file is shown there (`supersedeReturn`): a return that gives way
  # is carried out if nothing comes of `path` (`resumeReturns`).
  for o in state.opening.mitems:
    if o.panel == panel and o.path != path and not o.unwanted:
      dropOpen(state.jobs, o)
      for r in state.reopens.mitems:
        if r.path == o.path and r.panel == panel: r.behind = true

proc sayUnknownStarts*(state: var AppState; s: Session) =
  ## Reports how many traces in the opened file or gather are drawn from zero for lack
  ## of a known start time.
  let unknown = s.unknownStartCount
  if unknown > 0:
    state.log.add(sevInfo, s.name, s.name & ": the start time of " & $unknown & " of " &
      plural(s.len, "trace") & " is not known; they are drawn from 0.")

proc sayOpened(state: var AppState; s: Session) =
  state.log.add(s.file.log, s.name)
  state.log.add(sevInfo, "open", "Opened " & s.name & ": " & plural(s.len, "trace") &
    " in " & plural(s.gathers.len, "gather") &
    (if s.file.fromCache: " (index from the cache)." else: "."))
  state.sayUnknownStarts(s)
  state.warnStatedCrs(s)

proc saysBroken(state: var AppState; path: string; returns: bool): bool =
  ## Whether Messages says that `path` cannot be opened. Of an open that shows
  ## a changed file again (`returns`), once until the file is open: it is
  ## tried again each time the file has changed.
  result = not (returns and dmBroken in state.onDiskSaid.getOrDefault(path))
  if returns: state.onDiskSaid.mgetOrPut(path, {}).incl dmBroken

func outdated(o: Pending; s: Session): bool =
  ## Whether a look during open `o` found its file gone or other than `s`, which the
  ## open made: `s` may hold what was there before, also when the file is now as
  ## `s` has it. A look that finds a change from just before the open is no such look.
  o.looks.anyIt(it != (s.size, s.modified))

proc noteRead(state: var AppState; s: Session; job: JobId) =
  ## `s` was read by open `job`: what was seen of its file's changes is taken in,
  ## but for those seen during that open. A correlated copy of what was read
  ## earlier is not taken for one of this.
  let path = s.diskPath
  state.onDiskSaid.del path
  if state.opening.anyIt(it.job == job and it.outdated(s)): state.onDiskSaid[path] = {dmUnread}
  if state.sessions.anyIt(it.derived and it.diskPath == path): state.correlateRef = ""

proc sayVendorChange*(state: var AppState; only: Session = nil) =
  ## Names open SEG-D files, or just `only` when its open finished late.
  let files = state.sessions.filterIt(it.openKind == okFile and it.file.kind == skSegd)
  var names: seq[string] = @[]
  for s in files:
    if only.isNil or s == only:
      var name = s.name
      if files.countIt(it.name == name) > 1:
        name = s.path.parentDir.lastPathPart / name
        if files.countIt(it.path.endsWith(DirSep & name)) > 1: name = s.path
      names.add name
  if names.len > 0:
    state.log.add(sevInfo, "vendor maps", "The vendor maps changed. Opened before that: " &
      names.join(", ") & ". File > Reopen with options... reads each with the new maps.")

proc registerOpened(state: var AppState; s: sink Session) =
  state.sessions.add s
  state.attachRestoredPlots(state.sessions.high)
  if s.vendorRead != vendorChange(): state.sayVendorChange(s)

proc adoptOpened*(state: var AppState; s: sink Session; job: JobId) =
  ## Take an opened or prepared file into the session. Show the requested gather,
  ## or keep the original open for correlation. Discard an unwanted result, a failed
  ## replacement or an incomplete record opened by "Follow the latest". Preserve the
  ## previous view when a reopen with options fails.
  var panel = MainPanel
  var replacing = false # `ckShowFile`: in place of the file the panel shows
  var gather = 0
  var follow = false
  var by = coWindow
  var holdOpen = false # opened so a correlation can run again: not shown raw
  var returns = false # shows a changed file again
  var reopened = -1 # `opening[reopened]`: a reopen with options
  for j, p in state.opening:
    if p.job == job:
      if p.unwanted: # another file was chosen meanwhile
        state.release(s)
        return
      if p.panel != NoPanel: (panel, replacing) = (p.panel, true)
      (gather, follow, by, holdOpen, returns) = (p.gather, p.follow, p.by, p.hold,
        p.returns or p.hold)
      if p.reopened: reopened = j
  var carry = Carry()
  var swap = false
  if reopened >= 0:
    let o = state.opening[reopened]
    let bad = if s.file.kind == skUnknown: "it is not read as a SEG-Y, SEG-D or SEG-2 file"
              elif s.len == 0: "read so it has no traces"
              else: ""
    if bad.len > 0:
      state.reopenFailed(o, s, bad)
      state.release(s) # nothing else has it
      if panel == MainPanel: state.chooseShown()
      return
    var old = -1
    for j, x in state.sessions:
      if x.path == s.path: old = j
    if o.replacesOpen and old < 0 and not o.revived:
      # Closed before this open arrived, and nothing asked to show it again:
      # the close stands. Not swapped, so the job's end says nothing of an
      # open that was not taken in.
      state.release(s)
      if panel == MainPanel: state.chooseShown()
      return
    # Opened: takes the open file's place, which lets go of its panels. The
    # file's shots are read again. The choice is in force only now.
    state.opening[reopened].swapped = true
    if o.tried.remembered.isDefault: state.openChoices.del o.path
    else: state.openChoices[o.path] = o.tried
    let applied = o.tried.applied
    state.log.add(sevInfo, s.name, s.name & " is opened again" & (if applied.isDefault:
      " with the defaults." else: ": " & choiceText(applied) & "."))
    state.shots.forget(state.survey.layers, @[s.path])
    state.shots.listedRev = -1
    if old >= 0:
      swap = true
      carry = state.carryOf(state.sessions[old], s)
      state.reopenRaw(old, now = false, saySelection = false)
      for r in state.reopens: # the Seismic window's record; held, its copy stays shown
        if r.path == s.path:
          (panel, replacing, gather, holdOpen) = (r.panel, true, r.gather, r.held)
          break
  if follow and s.file.kind != skUnknown and filejobs.endsEarly(s.file):
    # Not shown early: it ends before its last trace. Shown when it changes and is whole.
    state.mark(s.path, short = true, seen = false)
    state.log.add(sevInfo, s.name, s.name & " is not shown yet: it ends before its last " &
      "trace, so it is still being written (or was cut short). It is shown once it has " &
      "changed and is whole; click it in Files to see it as it is.")
    if panel == MainPanel: state.chooseShown()
    state.release(s) # nothing else has it
    return
  if s.file.kind == skUnknown:
    if state.saysBroken(s.path, returns):
      state.log.add(s.file.log, s.name)
      state.log.add(sevError, s.name, s.name & " is not a SEG-Y, SEG-D or SEG-2 file, " &
        "so it was not opened.")
    if panel == MainPanel:
      state.failed(s.path)
      state.chooseShown()
    state.release(s) # nothing else has it
    return
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  if s.isSignature:
    state.log.add(sevInfo, "open", signatureOpened(s.name, s.signature, s.len))
    for w in s.signature.warnings: state.log.add(sevWarning, s.name, w)
    for w in s.signature.notes: state.log.add(sevInfo, s.name, w)
  else:
    state.sayOpened(s)
  if s.zeroKept > 0:
    state.log.add(sevInfo, s.name, plural(s.zeroKept, "trace") & " with field record number " &
      "0 " & (if s.zeroKept == 1: "was" else: "were") & " kept with the record before " &
      (if s.zeroKept == 1: "it" else: "them") & ".")
  gather = if s.gathers.len == 0: -1 else: clamp(gather, 0, s.gathers.high)
  if not s.derived:
    state.change(by, st):
      st.recentFiles.addRecent(s.path, MaxRecent)
      st.recentFolders.addRecent(s.path.parentDir, MaxRecent)
    state.openedBy[s.path] = by
  state.identify(s)
  let path = s.diskPath
  let short = filejobs.endsEarly(s.file)
  state.noteRead(s, job)
  state.registerOpened(s)
  if not state.sessions[^1].isSignature and
      state.sessions[^1].leapRead != state.leapGen:
    let id = state.sessions[^1].id
    if id notin state.leapQueue: state.leapQueue.add id
    state.followLeap()
  if state.surveyMatchable:
    state.project.queue.add id # matched to the project's survey (`followProject`)
  elif not s.isSignature and not s.noSeismic and state.stationMoves.len > 0:
    state.enqueueMoves(id)
  if not state.sessions[^1].isSignature: # (a signature file has no place on the map)
    state.readPositions(state.sessions[^1])
  if state.survey.checkLayer >= 0: state.checkRecords(state.sessions[^1], retry = true)
  state.watchOpen(again = path)
  let k = state.findPanel(panel)
  if holdOpen and state.correlateOn:
    state.startCorrelate(state.sessions.high, keepView = true)
  elif holdOpen:
    # The toggle was turned off before this open finished: show the raw file.
    state.show(MainPanel, id, gather)
    state.choose(path)
    state.mark(path, short, seen = true)
  elif replacing and k >= 0: state.showReplacing(k, id, gather)
  else: state.show(MainPanel, id, gather)
  if not holdOpen and panel == MainPanel and state.correlateOn and
      not state.sessions[^1].isSignature:
    state.startCorrelate(state.sessions.high, keepView = false)
  if panel == MainPanel:
    state.choose(path)
    state.mark(path, short, seen = true)
  if state.jump.path == path and k >= 0: # a message's trace, asked for before the file opened
    state.showTrace(k, state.sessions.high, state.jump.trace, state.jump.record)
    state.jump = ("", -1, -1)
  state.showAgain(path) # every other panel that waits for it, too
  if swap: state.carryOver(carry, state.sessions.high)

proc closeDerivedOf(state: var AppState; path: string) =
  ## The held reopen of `path` failed or was cancelled: the correlated picture
  ## has no raw session under it, so it is closed. The Seismic window keeps its
  ## display and view for when the file can be opened.
  var i = -1
  for j, s in state.sessions:
    if s.derived and s.diskPath == path: i = j
  if i < 0: return
  state.closeSession(i, quiet = true, keepLayers = true)
  let name = path.extractFilename
  state.log.add(sevWarning, name, name & ": the correlated view was closed because " &
    "the file changed.")

proc endOpening*(state: var AppState; i: int; how: JobState; error = "") =
  ## Says how open job `opening[i]` ended, and forgets it. An open no longer
  ## wanted ends quietly. A held reopen (no panel) that fails or is cancelled
  ## closes the derived view and shows the same failure a shown file would.
  let o = state.opening[i]
  let p = o.path
  let name = p.extractFilename
  state.opening.delete(i)
  defer: state.loaded(o.job, NoSurveyLayer) # an import may also be waiting for this file
  if o.unwanted or o.swapped: return
  case how
  of jsFailed:
    # (a signature file's refusal is a sentence of its own, naming the file)
    let said = if error.startsWith(name & " "): error else: "Cannot open " & p & ": " & error
    if o.reopened and o.revived:
      state.log.add(sevError, name, said & ". It is opened again as it was.")
      state.openAsItWas(o)
    elif state.saysBroken(p, o.returns or o.hold):
      state.log.add(sevError, name, said)
  of jsCancelled:
    state.reopens.keepItIf(it.path != p) # the user's word: not opened again by itself
    state.log.add(sevInfo, name, "Opening " & name & " was cancelled.")
  else: discard # done: `adoptOpened` took the file
  if how in {jsFailed, jsCancelled} and (o.panel == MainPanel or o.hold):
    if o.hold: state.closeDerivedOf(p)
    if how == jsFailed: state.failed(p)
    state.chooseShown()

proc showHeldBack*(state: var AppState; path: string) =
  ## Panels that could not show `path` while a job had it to itself (the close
  ## of the open it replaced, still queued when the new one was shown) are
  ## shown now that the job has ended.
  var again: seq[int]
  var kept: seq[PanelId]
  for id in state.heldBack:
    let k = state.findPanel(id)
    if k < 0: continue
    var mine = false
    if state.panels[k].layers.len > 0:
      let src = state.panels[k].layers[0].source
      if src.kind == lsRecord:
        let i = state.findSession(src.file)
        if i >= 0 and state.sessions[i].path == path: mine = true
    if mine: again.add k
    else: kept.add id
  state.heldBack = kept
  for k in again: state.newSource(k)

proc adoptDerived*(state: var AppState; s: sink Session) =
  ## Shows a session already bound with `asDerived` in the main panel.
  ## A displayed copy of the same file hands over its component filter and, when
  ## both copies use the same raw traces, its selection.
  if s.isNil or not s.derived: return
  let origin = s.diskPath
  var previous = NoSession
  for x in state.sessions:
    if x.derived and x.diskPath == origin: previous = x.id
  var gather = 0
  var carry = Carry()
  var components: set[uint8]
  let k = state.findPanel(MainPanel)
  if k >= 0:
    let shown = state.shownFile(k)
    if shown >= 0:
      let old = state.sessions[shown]
      if old.diskPath == origin:
        gather = state.panels[k].layers[0].source.gather
        if old.derived:
          carry = Carry(oldBase: old.base, count: old.len, selected: state.selectedIn(old),
            sameTraces: s.traceOrigin == old.traceOrigin)
          # A frozen window can keep the old session open after the handoff.
          if carry.selected.len > 0: state.selection.select(carry.selected, smRemove)
          components = state.panels[k].layers[0].filter.components
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  gather = if s.gathers.len == 0: -1 else: clamp(gather, 0, s.gathers.high)
  state.sessions.add s
  state.watchOpen()
  if k >= 0:
    state.showReplacing(k, id, gather)
    state.switchOff(k, components)
  state.choose(origin)
  state.carryOver(carry, state.sessions.high)
  state.closeIfUnused(previous)

proc discardHold(state: var AppState; hold: CorrelateHold) =
  ## Lets go of a result that will not be shown. The file is closed on the closer's thread.
  if hold.isNil: return
  if not hold.result.opened.isNil:
    var opened = hold.result.opened
    hold.result.opened = nil
    state.release(opened)

proc stopCorrelate(state: var AppState) =
  ## Turns correlation off: the raw record is shown and the derived view is closed.
  state.correlateOn = false
  state.correlateNote = ""
  state.dropHold()
  let k = state.findPanel(MainPanel)
  if k < 0: return
  let i = state.shownFile(k)
  if i < 0 or not state.sessions[i].derived: return
  let id = state.sessions[i].id
  state.showRawOf(state.sessions[i].diskPath)
  state.closeIfUnused(id)

proc notePicks(state: var AppState; origin: string) =
  ## Once, that first-break picks of this file are not drawn on the correlated record.
  if state.picksSaid: return
  var ids: seq[SessionId] = @[]
  for s in state.sessions:
    if s.diskPath == origin: ids.add s.id
  for b in state.breaks:
    if b.key.file in ids and b.picked > 0:
      state.picksSaid = true
      state.sayCorrelate(
        "First-break picks were made on the raw record and are not drawn on the correlated record")
      return

proc takeCorrelate*(state: var AppState; job: JobInfo): bool =
  ## A correlation job ended. True when `job` was one: a stale or cancelled result is
  ## dropped, a failure turns the toggle off, and a result is shown. A cancelled one that was
  ## to replace an outdated view (`outdatedShown`) counts as a failure.
  var hold: CorrelateHold = nil
  var current = false
  if not state.correlate.isNil and state.correlate.job == job.id:
    hold = state.correlate
    state.correlate = nil
    current = true
  else:
    var kept: seq[CorrelateHold] = @[]
    for h in state.correlateRetired:
      if h.job == job.id: hold = h
      else: kept.add h
    if not hold.isNil: state.correlateRetired = kept
  if hold.isNil: return false
  result = true
  let cancelled = job.state == jsCancelled or hold.result.cancelled
  let stale = not current or not state.correlateOn or hold.gen != state.correlateGen or
    (cancelled and not state.outdatedShown(hold.origin))
  if stale:
    state.discardHold(hold)
    return
  if cancelled or job.state != jsDone or not hold.result.ok or
      (hold.result.opened.isNil and not hold.result.onDemand):
    let why = if cancelled: "the correlation was cancelled"
              elif hold.result.failure.len > 0: hold.result.failure
              elif job.error.len > 0: job.error
              else: "the correlation failed"
    state.correlateOn = false
    state.sayCorrelate(why, failure = true)
    state.showRawOf(hold.origin)
    state.discardHold(hold)
    return
  var opened = hold.result.opened
  hold.result.opened = nil
  if hold.result.onDemand:
    let raw = state.originIndex(hold.origin)
    if raw < 0:
      state.discardHold(hold)
      return
    if state.jobs.exclusivePending(state.sessions[raw].path):
      # A job started since writes the keys the view would read (station moves, a join) and
      # does not know of the view: it is made again, which waits for that job.
      state.discardHold(hold)
      state.startCorrelate(raw, keepView = true)
      return
    state.sayCorrelate("Correlated on demand: the correlated copy would be " &
      formatSize(hold.result.estimate, includeSpace = true) &
      ", more than fits in memory at once")
    opened = asCorrelatedView(state.sessions[raw], hold.result.view)
  else:
    opened.asDerived()
  state.correlateRef = hold.refId
  for line in hold.result.lines:
    state.log.add(sevInfo, "correlate", ended(line))
  opened.noteTraceOrigin(hold.traceOrigin)
  state.adoptDerived(opened)
  state.notePicks(hold.origin)
  state.discardHold(hold)

proc setCorrelate*(state: var AppState; cmd: Command) =
  ## Shows the correlated record of the file the Seismic window shows, or the raw one.
  if not cmd.correlate:
    if state.correlateOn: state.stopCorrelate()
    return
  state.correlateOn = true
  let k = state.findPanel(MainPanel)
  if k < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  let shown = state.shownFile(k)
  if shown < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  let path = state.sessions[shown].diskPath
  let oi = state.originIndex(path)
  if oi < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  state.startCorrelate(oi, keepView = state.derivedShown(path))

proc noteSessionFiles*(state: AppState; looks: var seq[SourceLook]) =
  ## A source whose session edits were made on other content than the gather read is named with
  ## the files that changed on disk (`noteSessionChange`).
  for look in looks.mitems:
    let r = state.rememberedAt(look.path)
    if r >= 0 and state.remembered[r].state == rsSession and state.remembered[r].stamped:
      look.noteSessionChange(state.remembered[r].identity, not state.editsAt(look.path).isEmpty)

proc mirrorGather*(state: var AppState; i: int) =
  ## The edits gather `sessions[i]` shows: each trace's file's, by the gather's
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
  ## What gather `sessions[i]` shows of its files' edits, in words (`words`).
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

proc takeLeap*(state: var AppState; m: Msg) =
  ## Records the running leap-second re-read's result (a stale job or session is ignored);
  ## `finishLeap` publishes the revision.
  if m.job != state.leapJob or m.leapSession != state.leapSession: return
  state.leapDone = true
  state.leapChanged = m.leapChanged
  state.leapRevision = m.leapRevision

proc resumeLeapReaders(state: var AppState) =
  ## The panels the leap-second re-read paused show their file again.
  for id in state.leapPaused:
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
        p.samplesGen = p.requestGen
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(p.gatherSource(s))
      else:
        state.newSource(k)
  state.leapPaused.setLen 0

proc queueLeapReads(state: var AppState) =
  ## Every open file that is not a signature waits to have its times read again.
  for s in state.sessions:
    if not s.isSignature and not s.gathered and s.id notin state.leapQueue:
      state.leapQueue.add s.id

proc adoptLeap*(state: var AppState; table: LeapTable; said: string; save = true) =
  ## Makes `table` the one in use, writes it when `save` and a settings folder
  ## is kept, says `said`, and reads open files' times again. A file that was
  ## read and refused is adopted with `save` false: the file is left as it is.
  useLeapTable(table)
  inc state.leapGen
  publishLeapGen(state.leapGen)
  let path = state.leapFilePath()
  if save and path.len == 0:
    state.log.add(sevWarning, "leap seconds",
      "There is no settings folder, so the leap-second table was not saved.")
  elif save:
    state.diskIo.replace(path, leapTableNif(table), "the leap-second table",
      failNote = "The table is used for this run only.")
  if said.len > 0: state.log.add(sevInfo, "leap seconds", said)
  state.queueLeapReads()
  state.followLeap()

proc reloadLeaps*(state: var AppState) =
  ## Reads the leap-second file again, off this thread. A missing settings
  ## folder is said and changes nothing.
  let path = state.leapFilePath()
  if path.len == 0:
    state.log.add(sevWarning, "leap seconds",
      "There is no settings folder, so there is no leap-second file to read.")
    return
  state.diskIo.read(path, rpLeapFile, 1 shl 20)

proc finishLeap*(state: var AppState; job: JobInfo) =
  ## The leap-second re-read ended: the panels it paused show their file again,
  ## and a file whose keys changed publishes the new revision. A failure or a
  ## cancel is said. A file gone meanwhile is left.
  state.resumeLeapReaders()
  let session = state.leapSession
  let changed = state.leapChanged
  let revision = state.leapRevision
  let done = state.leapDone
  state.leapJob = NoJob
  state.leapDone = false
  state.leapChanged = false
  if job.state == jsDone and done:
    let i = state.findSession(session)
    if i >= 0 and changed:
      state.sessions[i].setKeysRevision(revision)
  elif job.state == jsFailed:
    state.log.add(sevError, "leap seconds", "Times were not read again: " & job.error & ".")
  elif job.state == jsCancelled:
    state.log.add(sevWarning, "leap seconds", "Times of " & state.leapName &
      " were not read again; they use the earlier leap-second table until it is reopened.")

proc preparedAsWanted(state: AppState; path: string): bool =
  ## Whether `path` was prepared with current maps and, for a signature file, with the
  ## options and the pair that its open would give it (the list's choice may have changed, or a
  ## `.dat` have been found, since).
  let s = state.prepared.session
  if s.vendorRead != vendorChange(): return false
  if not s.isSignature: return true
  s.signature.choice == chosenSignature(state.openChoiceOf(path).signature, s.signature.kind) and
    s.signature.pair == state.pairArgOf(path).path

proc showSurvey*(state: var AppState; path: string; by: CommandOrigin) =
  ## Offers a listed survey file to Import survey or admits an agent's direct load.
  if opensWindow(by): state.surveyDoor.offer(path)
  elif not state.refuseSurveyWork(): state.loadSurvey(path)

proc takeNamedSurvey*(state: var AppState; m: Msg) =
  ## Offers one selection together or checks admission once for all its direct loads.
  var refusal: SurveyRefusal
  if state.namedFiles.take(m.job, refusal):
    if m.toWindow:
      state.surveyDoor.offer(m.namedPaths)
    elif not state.refuseSurveyWork(refusal):
      for path in m.namedPaths: state.loadSurvey(path, quiet = true)

proc takeSurveyProbe*(state: var AppState; opening: Pending) =
  ## Routes a wanted survey probe to Import survey or the direct-load admission gate.
  # A show request has a panel. Direct Open requests have none.
  if opening.panel != NoPanel and opensWindow(opening.by):
    state.surveyDoor.offer(opening.path)
  elif state.admitSurveyOpen(opening.surveyOpen): state.loadSurvey(opening.path)

proc showPath*(state: var AppState; k: int; path: string; gather = 0; follow = false;
    by: CommandOrigin; asked = OpenChoice(); forced = false) =
  let path = diskOf(path)
  if not forced and state.listedSurvey(path):
    state.showSurvey(path, by)
    return
  let panel = state.panels[k].id
  var gather = gather
  for r in state.reopens:
    if r.path == path and r.panel == panel: gather = r.gather # the record it was on
  state.supersedeOpen(panel, path)
  if panel == MainPanel: state.choose(path)
  if panel == MainPanel and state.correlateOn and state.derivedShown(path):
    let oi = state.originIndex(path)
    if oi >= 0: state.startCorrelate(oi, keepView = true)
    else: state.openHeld(path)
    return
  var i = -1
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: i = j
  if i >= 0:
    if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, gather)
    if panel == MainPanel and state.correlateOn:
      state.startCorrelate(i, keepView = false)
  else:
    let o = state.openingFor(path)
    if o >= 0:
      template pending: untyped = state.opening[o]
      pending.panel = panel
      if pending.reopened: pending.revived = true
      if not follow: pending.follow = false # the user's own choice: shown as it is
      if keeps(by): pending.by = by # the user asked for it too
    elif not forced and not state.prepared.session.isNil and state.prepared.session.path == path and
        state.preparedCurrent() and state.openChoices.getOrDefault(path).applied.isDefault and
        state.preparedAsWanted(path):
      # Opened already, in the background, and not changed since: shown at once.
      let job = state.prepared.job
      var s = move state.prepared.session
      state.prepared = (NoJob, nil)
      state.opening.add Pending(job: job, path: path, panel: panel, gather: gather,
        follow: follow, by: by, surveyOpen: state.surveyOpen())
      state.adoptOpened(s, job)
      state.opening.keepItIf(it.job != job)
    else:
      if not state.prepared.session.isNil and state.prepared.session.path == path:
        state.release(move state.prepared.session) # changed since it was prepared
        state.prepared = (NoJob, nil)
      let job = state.jobs.submit(JobSpec(title: "Open " & path.extractFilename,
        lane: jlInteractive, reads: @[path]), openFileWork(path, state.inbox.poster,
        indexCacheFile(state.indexCache, path), whole = follow,
        choice = if forced: asked else: state.openChoiceOf(path), pair = state.pairArgOf(path),
        renewIndex = state.changedUnread(path)))
      state.opening.add Pending(job: job, path: path, panel: panel, gather: gather,
        follow: follow, by: by, surveyOpen: state.surveyOpen())

proc showListedShot*(state: var AppState; cmd: Command): bool =
  let k = state.findPanel(MainPanel)
  for p in cmd.points:
    let places = state.shots.shotsAt(p)
    if places.len > 0 and k >= 0:
      var chosen = 0
      if cmd.shotPath.len > 0:
        let wanted = canonical(cmd.shotPath)
        for j in countdown(places.high, 0):
          if places[j].path == wanted: chosen = j
      let (path, gather, _) = places[chosen]
      var i = -1
      for j, s in state.sessions:
        if s.path == path: i = j
      if i >= 0:
        let g = clamp(gather, 0, max(0, state.sessions[i].gathers.high))
        if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, g)
        else: state.show(MainPanel, state.sessions[i].id, g)
      else:
        state.jump = ("", -1, -1)
        state.showPath(k, path, gather, by = cmd.origin)
      return true
  false

proc showAgain*(state: var AppState; path: string) =
  let open = state.originIndex(path) >= 0
  var returning: seq[Reopen] = @[]
  var waits: seq[Reopen] = @[]
  for r in state.reopens.mitems:
    if r.path == path:
      r.behind = state.otherComing(r.panel, path)
      if not r.behind: returning.add r
    if r.path != path or r.behind or not open: waits.add r
  state.reopens = waits
  let by = state.openedBy.getOrDefault(path)
  for r in returning:
    if not r.held:
      state.showReturning(path, r.panel, r.gather, by)
      if open: state.switchOff(state.findPanel(r.panel), r.components)
  if returning.anyIt(it.held): state.openHeld(path)

proc resumeReturns*(state: var AppState) =
  ## Carries out the returns that gave way to another file's open (`showAgain`), once
  ## nothing else is to come in their panel: that open failed or was cancelled, and the
  ## panel is not left empty.
  var paths: seq[string] = @[]
  for r in state.reopens:
    if r.behind and r.path notin paths and not state.otherComing(r.panel, r.path):
      paths.add r.path
  for path in paths: state.showAgain(path)

proc waitAgain(state: var AppState; path: string) =
  ## `path`, which a panel waits for, changes again: an open of it under way
  ## may fail on what was there before, after the watch's last word on the file,
  ## so it is dropped, and what it was to show waits too. A reopen with options
  ## runs on, as its choice is the user's; one that fails opens the file again
  ## as it was, and `adoptOpened` has the file looked at again after it.
  state.onDiskSaid.mgetOrPut(path, {}).incl dmUnread
  for r in state.reopens.mitems:
    if r.path == path: r.behind = false # it comes back when the watch calls it steady
  for o in state.opening.mitems:
    if o.path == path and not o.unwanted and not o.reopened:
      dropOpen(state.jobs, o)
      let panel = if o.panel == NoPanel: MainPanel else: o.panel
      if not state.reopens.anyIt(it.path == path and it.panel == panel):
        state.reopens.add Reopen(path: path, panel: panel, gather: o.gather, held: o.hold)

proc reopenRaw(state: var AppState; i: int; now, saySelection: bool) =
  let s = state.sessions[i]
  let path = s.diskPath
  let held = state.correlateOn and state.derivedShown(path)
  for p in state.panels:
    if p.role != prAux and p.layers.len > 0:
      let layer = p.layers[0]
      if layer.shows(s.id):
        state.reopens.add Reopen(path: path, panel: p.id, gather: layer.source.gather,
          components: layer.filter.components)
  if held:
    let k = state.findPanel(MainPanel)
    let gather = state.panels[k].layers[0].source.gather
    state.reopens.add Reopen(path: path, panel: MainPanel, gather: gather, held: true)
  let selected = state.selection.selectedCount
  let name = s.name
  state.closeSession(i, quiet = true, keepLayers = true)
  if saySelection and state.selection.selectedCount < selected:
    state.log.add(sevInfo, name, name & ": dropped the selection while reopening the file.")
  if now: state.showAgain(path)

proc reopen*(state: var AppState; i: int; now: bool) =
  let s = state.sessions[i]
  let raw = if s.derived: state.originIndex(s.diskPath) else: i
  if raw >= 0: state.reopenRaw(raw, now, saySelection = true)

proc dropPrepared(state: var AppState; path: string) =
  ## `path`, prepared unseen or being prepared, changed or went: what was read
  ## of it is let go of, and it is prepared again once it is steady.
  if not state.prepared.session.isNil and state.prepared.session.path == path:
    state.release(move state.prepared.session)
    state.prepared = (NoJob, nil)
  if state.preparing.job != NoJob and state.preparing.path == path:
    discard state.jobs.cancel(state.preparing.job)
    state.preparing.path = "" # not taken if it still comes

proc onDisk*(state: var AppState; w: WatchedFile) =
  ## What the watch saw of a file that is open, or that a panel waits for:
  ## a file another program changed is opened again once it stops changing,
  ## and one it cut short is let go of at once, so nothing reads past its new
  ## end (which would end the program); a file removed or renamed stays shown
  ## as it was read, and one that is back is opened again whatever its size
  ## and time. A cached survey head is checked again when its file settles.
  if w.changing or not w.exists: state.dropPrepared(w.path)
  for o in state.opening.mitems:
    if o.path == w.path: o.looks.add ((if w.exists: w.size else: -1), w.modified)
  if not w.changing:
    state.crs.refreshSurveyHead(w.path, (if w.exists: w.size else: -1), w.modified,
      state.jobs, state.inbox)
  let name = w.path.extractFilename
  let i = state.originIndex(w.path)
  if i >= 0:
    let s = state.sessions[i]
    var marks = state.onDiskSaid.getOrDefault(w.path)
    if not w.exists:
      if dmGone notin marks:
        state.log.add(sevWarning, name, name & " was removed or renamed while it was open: " &
          "it stays shown as it was read.")
      state.onDiskSaid[w.path] = {dmGone, dmUnread}
    else:
      let differs = w.size != s.size or w.modified != s.modified
      if w.changing and differs: marks.incl dmUnread
      let unread = dmUnread in marks
      let said = dmChanging in marks
      if w.changing and unread: marks.incl dmChanging
      marks.excl dmGone
      if marks != {}: state.onDiskSaid[w.path] = marks
      if w.size < s.size:
        state.log.add(sevWarning, name, name & " was cut short by another program while it " &
          "was open (" & $s.size & " bytes, now " & $w.size & "), so it is no longer read: " &
          "reading past its new end would stop viewSEG. It is shown again once it stops " &
          "changing.")
        state.reopen(i, now = not w.changing)
      elif not w.changing and differs:
        state.log.add(sevInfo, name, name & " changed on disk (" & $s.size & " bytes, now " &
          $w.size & "): it is shown again as it is now.")
        state.reopen(i, now = true)
      elif not w.changing and unread:
        state.log.add(sevInfo, name, name & " was put back or written again on disk, with the " &
          "size and time it had: it is shown again as it is now.")
        state.reopen(i, now = true)
      elif w.changing and unread and not said:
        state.log.add(sevInfo, name, name & " is being changed by another program: it is " &
          "shown again once it stops changing.")
  elif state.reopens.anyIt(it.path == w.path):
    if w.exists: state.onDiskSaid.mgetOrPut(w.path, {}).excl dmGone
    else: state.onDiskSaid.mgetOrPut(w.path, {}).incl dmGone
    if not w.exists or (w.changing and not w.first): state.waitAgain(w.path)
    elif not w.changing: state.showAgain(w.path)

proc reopenWith*(state: var AppState; path: string; requested: ReopenChoice; by: CommandOrigin) =
  ## Opens canonical `path` with the applicable options in `requested`.
  ## Later opens take those options too. The Seismic window keeps its
  ## display, view and record when it already shows the file. The new open
  ## runs first in the background. It replaces the old file only when it has
  ## opened with traces (`adoptOpened`). The selection and plot positions need
  ## the same traces. The geometry join needs the same trace count. If it fails,
  ## the file and its choice stay as they were. The choice is written only once
  ## the new open is taken in. A superseded or cancelled reopen leaves the
  ## choice in force. An open of the file under way is no longer wanted.
  let name = path.extractFilename
  let choice = requested.applied
  for o in state.opening.mitems:
    if o.path == path and not o.unwanted: dropOpen(state.jobs, o)
  if not state.prepared.session.isNil and state.prepared.session.path == path:
    state.release(move state.prepared.session) # opened with the options before
    state.prepared = (NoJob, nil)
  var i = -1
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: i = j
  if i < 0:
    let k = state.findPanel(MainPanel)
    if k >= 0:
      state.showPath(k, path, by = by, asked = choice, forced = true)
      if state.opening.len > 0 and state.opening[^1].path == path:
        template o: untyped = state.opening[^1]
        (o.reopened, o.tried) = (true, requested)
    return
  let id = state.sessions[i].id
  var panel = NoPanel
  var gather = 0
  for p in state.panels:
    if panel == NoPanel and p.layers.len > 0 and p.layers[0].shows(id):
      (panel, gather) = (p.id, p.layers[0].source.gather)
  if keeps(by): state.openedBy[path] = by
  let job = state.jobs.submit(JobSpec(title: "Open " & name, lane: jlInteractive,
    reads: @[path]), openFileWork(path, state.inbox.poster, indexCacheFile(state.indexCache, path),
    whole = false, choice = choice, pair = state.pairArgOf(path),
    renewIndex = state.changedUnread(path)))
  state.opening.add Pending(job: job, path: path, panel: if panel == NoPanel: MainPanel
    else: panel, gather: gather, by: by, reopened: true, tried: requested, replacesOpen: true,
    surveyOpen: state.surveyOpen())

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

proc startListing*(state: var AppState; paths: seq[string]; title, folder: string;
    by: CommandOrigin) =
  ## Lists the files `paths` (canonical) name in the file list, in place of
  ## what it listed, as `by` asked: a scan on the background lane
  ## (`scanWork`). The file chosen stays chosen. A pending drop check is superseded.
  state.browseDrop.cancel(state.jobs)
  if state.files.job != NoJob:
    discard state.jobs.cancel(state.files.job)
    state.oldScans.add state.files.job # it ends quietly
  if state.kindJob != NoJob:
    discard state.jobs.cancel(state.kindJob)
    state.oldScans.add state.kindJob
    state.kindJob = NoJob
  state.watch.unwatch() # until the scan is done
  state.listedBy = by
  if folder != state.files.folder:
    state.sigChoices = [SignatureChoice(), SignatureChoice()] # (for this listing only)
    state.pairAnswers.clear()
  let gen = state.files.gen + 1
  let recursive = state.includesSubfolders
  let jobTitle = "List the files in " & (if folder.len > 0: folder.extractFilename else: title)
  state.files = FileList(title: title, folder: folder, asked: paths, scanning: true, gen: gen,
    recursive: recursive, chosen: state.files.chosen, revision: state.files.revision + 1)
  state.files.job = state.jobs.submit(JobSpec(title: jobTitle, lane: jlBackground),
    scanWork(gen, paths, state.inbox.poster, recursive))
