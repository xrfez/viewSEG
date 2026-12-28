## The writers every flow shares, below the flows of one area: the disk and closer threads
## started when first needed, a write handed to the records store, the log line of a refused
## command, the settings in effect and those kept, an edit made on what is in effect and on
## what a save writes, a path of the file list that could not be shown, and the pins that
## keep what a job was given alive; and the edits a remembered file may have that nothing
## proves are its own, said once in the log and refreshed in the list (`offer`). And a record
## shown: a panel pointed at a gather of an open file (`show`), its reader told what to read now
## (`newSource`, by `gatherSource`; the reader, a thread, started when first needed by `reader`),
## the Aux window's panel following the Seismic window's record (`followAux`), and whether a panel
## waits for the template check before it is read (`templatePending`). And three writers the
## survey's join shares with the code above it: the map's limits following what is drawn
## (`followMap`), an open file queued to take the project's station moves (`enqueueMoves`),
## and the receiver fields a station move replaced, remembered for an open file
## (`putMoveBases`). And the close of an open file: `closeSession` takes it out of every view,
## asks the jobs that use it to cancel (a wanted reopen kept by `keepLayers` and a protected
## job are not stopped), and starts its close job (the close does not read the file);
## `dropMoveBases` forgets the receiver fields remembered for it; `choose` marks the file the
## main panel shows; `watchOpen` tells the folder's watch which files are open; `folderWatch`
## is that watch, started when first needed. They change the state only through `var AppState`
## or the survey's pins. No routine here reads a file. `closeSession` is the one that starts a
## job. And the shared list history: `pushKept` records a step and `walkKeptHistory` moves
## the newest matching step the other way, the caller restoring it.
##
## `change` and `commitKept` are templates: they expand in the module that calls them, which
## needs `privateAccess(AppState)` of its own.

import std/[algorithm, importutils, monotimes, options, os, sequtils, sets, strutils, tables,
  times]
from parseSEG import gkReceiver
from parseSEG/survey/join import SurveyGeometry
import ../[agentlevels, appstate, closer, command, diskio, edits, filelist, filememory, identity,
  inbox, jobs, log, mapstate, panels, pathlist, persist, reader, selection, session, settings,
  settingsnif, analysis, analysisreader, filejobs, inspector, references, spectrumreader,
  survey, watch]
from ../spectra import SpectrumWindow, WindowPick, label
from ../stationmoves import ReceiverBase
from ../vibjudge import RecordedRefWords
import ../records/[storeprotocol, storethread]
from ../records/queries import ContentId, ContentRow, apartKey, okApart, readLists, recordKey,
  timeOfNs, toEditLists
import ../app/[gatheredits, gathersources, jobcountsstate, lasttraces, surveystate]
from ../reads/project import liveBreakModel, liveProcessing
from ../reads/files import editsAt, hiddenOf, keyOf, seismicAt, storeFor, templateTraces
from ../reads/panels import auxIndex, fileHasAuxiliary, joinedOf
from ../reads/survey import joinedFor, keyHolder, moveBasesOf, shownUnderlayBounds,
  templateAvailable
from ../reads/settings import keeps, needsKeepWords, stores
from ../app/rulechanges import said

privateAccess(AppState)
privateAccess(KeptStep)
privateAccess(Pending)
privateAccess(ProjectState)
privateAccess(RecWrite)
privateAccess(Remembered)
privateAccess(Reopen)
privateAccess(Pending)
privateAccess(CorrelateHold)

type
  KeptFit* = enum
    ## What one application of an edit did to one copy.
    kfSame    ## the copy already was so
    kfApplied ## the copy changed
    kfAbsent  ## the entry the edit names is not in this copy

  EditKept* = object
    ## What applying an edit to the copy in effect, and again to the copy a
    ## save writes, did. The second is never a copy of the first.
    fit*: KeptFit
    stored*: bool
      ## the copy a save writes changed
    agentEntry*: bool
      ## that copy was not edited: the entry is only in effect

proc diskIo*(state: var AppState): lent DiskIo =
  ## The disk thread, started when first needed.
  if state.disk.isNil: state.disk = newDiskIo(state.inbox.poster)
  state.disk

proc release*(state: var AppState; s: sink Session; report = false) =
  ## Lets go of `s`, which nothing reads any more: its file is closed on the
  ## closer's thread, never on this one (a share may hold a close). With `report`,
  ## the closer's `mkClosed` message says when it has.
  if s.isNil: return
  if state.closer.isNil: state.closer = newCloser(state.inbox.poster)
  state.closer.drop(s, report)

const NoContent* = ContentId(0)
  ## no content: what a remembered file holds until its content is known, and what a write
  ## that is not about one content carries

proc sendRecords*(state: var AppState; ops: seq[WriteOp]; kind: RecWriteKind;
    content = NoContent; path = ""): RequestId =
  ## Hands writes to the store thread, for the database of `path`'s records; what they come to
  ## is taken in `takeRecords`.
  result = state.records.send(writeRequest(state.storeFor(path), ops))
  if result != NoRequest:
    state.recRequests[uint64(result)] = RecWrite(kind: kind, content: content, path: path)

proc holdGeometry*(state: AppState; job: JobId; geometry: ref SurveyGeometry) =
  ## Keeps `geometry` alive until `job` has ended, whatever the state does with its own
  ## `ref` meanwhile (a layer unloaded, a survey cleared): a job given its address reads it in
  ## place, and so shares no `ref` with this thread. Released when the job is seen
  ## finished or cancelled, and, for one abandoned, when its work is back (`Jobs.workingOn`);
  ## at the quit, kept to the end of the process. Nil holds nothing.
  state.survey.holdGeometry(job, geometry)

proc holdRef*(state: AppState; job: JobId; pin: RootRef) =
  ## Keeps `pin` alive until `job` has ended, as `holdGeometry` keeps a geometry: a job given
  ## its address (a window's sink, which the job fills, or its note) shares no `ref` with this
  ## thread, so the window may let go of its own meanwhile (a cancel, a new answer asked for).
  ## Released when the job is seen finished or cancelled, and, for one abandoned, when its
  ## work is back (`Jobs.workingOn`); at the quit, kept to the end of the process. Nil holds
  ## nothing.
  state.survey.holdRef(job, pin)

proc report*(state: var AppState; severity: Severity; source, text: string) =
  ## Adds a message to the log: for what the frontend itself has to say (a
  ## dialog that could not be shown, a slow frame).
  state.log.add(severity, source, text)

proc ignore*(state: var AppState; cmd: Command; why: string) =
  ## Logs, as a warning, that `cmd` was ignored and `why`. A reason that does not already
  ## end with a full stop gets one. It applies nothing and stops nothing: the caller returns.
  let text = if why.endsWith('.'): why else: why & "."
  state.log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & text)


proc refuseBelowKeep*(state: var AppState; cmd: Command): bool =
  ## True when an agent below keep is ignored. A window, and an agent at keep
  ## or write, proceeds. The command is not applied.
  if cmd.origin == coWindow or state.agentLevel >= alKeep: return false
  state.ignore(cmd, needsKeepWords(state.agentLevel))
  true

proc refuseLook*(state: var AppState; cmd: Command): bool =
  ## True when an agent at look is ignored. A window, and an agent at change
  ## or above, proceeds.
  if cmd.origin == coWindow or state.agentLevel >= alChange: return false
  state.ignore(cmd, needsKeepWords(state.agentLevel))
  true

proc logProblems*(state: var AppState; source: string; problems: openArray[string]) =
  ## Logs `problems` as warnings, the first `MaxProblemLines` one by one and
  ## a count of the rest (`addProblems`).
  var notes: seq[Note]
  notes.addProblems(problems)
  for (severity, text) in notes: state.log.add(severity, source, text)


proc refusedWrite*(state: var AppState; cmd: Command; path: string): bool =
  ## Says why `cmd` (an export) writes nothing to `path`, when it may not:
  ## no file named, or a seismic file named.
  result = true
  if path.len == 0: state.ignore(cmd, "no file was named")
  elif state.seismicAt(path):
    state.ignore(cmd, path & " is a seismic file viewSEG has open or lists, and " &
      "viewSEG never writes over one; choose another name")
  else: result = false

proc refusedExport*(state: var AppState; cmd: Command): bool =
  ## `refusedWrite` of the document `cmd` names.
  state.refusedWrite(cmd, cmd.docPath)


proc takeSettings*(state: var AppState; s: sink Settings) =
  ## Makes `s` the settings in effect, noting a change when it is one (as
  ## saved: a value that is not a number equals itself).
  ## Callers clear the first-break model from display defaults before installation.
  if settingsDocument(s) != settingsDocument(state.settings):
    state.settings = s
    state.jobs.setItemThreads(state.settings.itemThreads)
    inc state.settingsRev

proc keepSettings*(state: var AppState; s: sink Settings) =
  ## Makes `s` the settings kept for the next run, saved `SaveDelay` later.
  if settingsDocument(s) != settingsDocument(state.kept):
    state.kept = s
    inc state.keptRev
    state.changedAt = getMonoTime()


template commitKept*(state: var AppState; origin: CommandOrigin; need: KeepNeed;
    effect, saved: untyped) =
  ## Edits what is in effect (`effect`). Edits what a save writes (`saved`)
  ## only when `stores`. A keep or a write an agent may not store is marked,
  ## so the command's result can say it was not kept. A picture kept later
  ## uses the same two blocks.
  effect
  if stores(origin, need, state.agentLevel):
    saved
  elif origin != coWindow and need != knChange:
    state.notKept = true

const
  KeptUndoCap = 32
  AgentEntryWords* = "not kept, because the entry is the agent's for this session"
    ## said when an edit cannot apply to what a save writes

func keptWhere*(state: AppState; origin: CommandOrigin; outcome: EditKept): string =
  ## Where an edit that came to `outcome` is kept, for its log line: in the project, or
  ## for this run only, with why (the entry is an agent's, `origin` may not store at the
  ## agent level in force, or no project is open).
  if outcome.agentEntry: AgentEntryWords
  elif not stores(origin, knKeep, state.agentLevel): "for this run only"
  elif not state.inProject: "for this run only (no project is open)"
  else: "in the project"

proc applyEdit*[T](state: var AppState; origin: CommandOrigin; need: KeepNeed;
    live: var T; kept: var T; split: bool;
    edit: proc(value: var T): KeptFit): EditKept =
  ## Applies `edit` to `live`, and again to `kept` when `stores` and `split`.
  ## `kept` is never assigned from `live`. When `split` is false the two are
  ## the same storage and `edit` runs once. A later site passes its own `edit`.
  let storing = stores(origin, need, state.agentLevel)
  if not split:
    let fit = edit(live)
    if not storing and origin != coWindow and need != knChange:
      state.notKept = true
    return EditKept(fit: fit, stored: storing and fit == kfApplied, agentEntry: false)
  let onLive = edit(live)
  if not storing:
    if origin != coWindow and need != knChange:
      state.notKept = true
    return EditKept(fit: onLive, stored: false, agentEntry: false)
  let onKept = edit(kept)
  if onKept == kfAbsent:
    if origin != coWindow and need != knChange:
      state.notKept = true
    EditKept(fit: kfAbsent, stored: false, agentEntry: true)
  elif onKept == kfApplied:
    EditKept(fit: kfApplied, stored: true, agentEntry: false)
  else:
    EditKept(fit: onLive, stored: false, agentEntry: false)

proc editOverlay*[T](state: var AppState; origin: CommandOrigin; need: KeepNeed;
    overlay: var Overlay[T]; document: var T;
    edit: proc(value: var T): KeptFit): EditKept =
  ## The edit on an overlay beside `document`. Below keep, only the overlay
  ## changes. When the origin keeps, `edit` runs on the document too, and an
  ## entry that is not there is left unwritten.
  let storing = stores(origin, need, state.agentLevel)
  if not storing and not overlay.on:
    overlay = Overlay[T](on: true, value: document)
  if overlay.on:
    result = state.applyEdit(origin, need, overlay.value, document, true, edit)
    if storing and not result.agentEntry and overlay.value == document:
      overlay.on = false
  else:
    result = state.applyEdit(origin, need, document, document, false, edit)

proc pushKept*(state: var AppState; step: KeptStep) =
  ## Adds one step to the shared list history and discards the redo branch.
  state.keptRedo.setLen 0
  state.keptUndo.add step
  if state.keptUndo.len > KeptUndoCap: state.keptUndo.delete 0

func newestKeptStep(history: openArray[KeptStep]; rulesOnly: bool): int =
  for i in countdown(history.high, 0):
    if not rulesOnly or history[i].kind == kuRules:
      return i
  result = -1

proc walkKeptHistory*(state: var AppState; back, rulesOnly: bool;
    blocked: proc(state: AppState): string;
    restore: proc(state: var AppState; step: KeptStep; back: bool)): bool =
  ## Moves the newest step (`rulesOnly`: the newest rule step) from one side of the
  ## shared history to the other and asks `restore` to put that step back. `blocked`
  ## refuses a move or rule step (lists still opening, an import running). False when
  ## there is no such step or it is blocked. A rule step's short description is named
  ## after the sentence that says where it was put back.
  let at = if back: newestKeptStep(state.keptUndo, rulesOnly)
           else: newestKeptStep(state.keptRedo, rulesOnly)
  if at < 0: return false
  let kind = if back: state.keptUndo[at].kind else: state.keptRedo[at].kind
  if kind in {kuMoves, kuRules} and blocked(state).len > 0: return false
  let step =
    if back:
      let step = move state.keptUndo[at]
      state.keptUndo.delete(at)
      step
    else:
      let step = move state.keptRedo[at]
      state.keptRedo.delete(at)
      step
  restore(state, step, back)
  let action = if back: "Undone" else: "Done again"
  let where =
    if step.agentEntry:
      " in what is in effect only: the entry is the agent's for this session, and a save " &
        "does not write it."
    elif step.kind == kuRules and not step.touchedKept:
      " in what is in effect only, for this session."
    else:
      " in what is in effect and in what a save writes."
  let named =
    if step.kind == kuRules and step.ruleStep.said.len > 0: " (" & step.ruleStep.said & ")"
    else: ""
  state.log.add(sevInfo, "project", action & where & named)
  if back: state.keptRedo.add step
  else: state.keptUndo.add step
  result = true

template change*(state: var AppState; by: CommandOrigin; s, edit: untyped) =
  ## Applies `edit` to the settings in effect, and, when `keeps(by)`, to those
  ## kept for the next run the same way. Not every settings change:
  ## `takeSettings` installs a whole value (a project opened or left, a role
  ## list outside a project, an undone or redone role list, a reference chosen with no
  ## project). `edit` runs on each copy in turn, with the state as it was
  ## before, so it says what changes (a file put first among the recent ones,
  ## the fields a window changed: `carried` from `state.settings`), not what
  ## the settings become.
  if keeps(by):
    var s = state.kept
    edit
    state.keepSettings(s)
  block:
    var s = state.settings
    edit
    state.takeSettings(s)

proc failed*(state: var AppState; path: string) =
  ## Notes that `path` of the file list could not be shown.
  if path notin state.files.failed:
    state.files.failed.add path
    inc state.files.revision

func jobCountCommitRefusal*(state: AppState): string =
  ## Why a command that needs finished job-count writes must wait, or empty when idle.
  if state.jobCounts.writing: "job counts are being committed" else: ""

proc busyJobCounts*(state: var AppState; cmd: Command): bool =
  ## True when a job-count commit is running: `cmd` is ignored and not applied.
  let why = state.jobCountCommitRefusal
  result = why.len > 0
  if result: state.ignore(cmd, why)

proc rememberEarlier(offers: var seq[FileRecord]; c: FileRecord) =
  for offer in offers.mitems:
    if offer.doc == c.doc:
      offer = c
      return
  offers.add c

const EarlierOutputActions = "Apply copies only the edits. " &
  "Forget removes the edits and any pick marks."

proc sayEarlier(state: var AppState; path: string; c: FileRecord) =
  ## An earlier output of `path`'s name, whose edits are not this file's:
  ## listed with the file, and said once.
  let name = path.extractFilename
  state.earlier.mgetOrPut(path, @[]).rememberEarlier(c)
  if c.doc notin state.earlierSaid and not c.edits.isEmpty:
    state.earlierSaid.incl c.doc
    state.log.add(sevWarning, name, name & " is not the file your edits were made on " &
      "(output again since " & (if c.opened != Time(): c.opened.local.format(
      "yyyy-MM-dd HH:mm") else: "it was last opened") & ": other contents): its " &
      keptWords(c.edits, c.marks) & " are not applied. They are kept as an earlier output of " &
      name & " (Project > Project settings...). " & EarlierOutputActions)

proc sayUnconfirmed(state: var AppState; i: int; c: FileRecord) =
  ## Edits that may be `remembered[i]`'s file's but that nothing proves were made on its
  ## content (set apart, or of a content of its size and ends that no hash tells from it):
  ## nothing of them is applied. They are listed with the earlier outputs, to apply or to
  ## forget, and said once. Edits that are the file's own already are not offered again.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  if c.edits == state.editsAt(r.path).kept: return
  state.earlier.mgetOrPut(r.path, @[]).rememberEarlier(c)
  if not state.earlierSaid.containsOrIncl(c.doc):
    state.log.add(sevWarning, name, name & ": the edits made on " &
      (if c.opened != Time(): c.opened.local.format("yyyy-MM-dd HH:mm") else: "an earlier day") &
      " (" & keptWords(c.edits, c.marks) & ") are not confirmed as made on this file's content: " &
      "they are kept apart (Project > Project settings...). " & EarlierOutputActions)

proc sayEarlierNew(state: var AppState; path: string; c: FileRecord; own: EditLists) =
  ## `sayEarlier`, unless the edits of `c` are on the file already (`own`:
  ## applied with "Apply them to this file", or the same made again): those
  ## are no earlier output's to say.
  if c.edits.isEmpty or not c.edits.minus(own).isEmpty: state.sayEarlier(path, c)

proc offer*(state: var AppState; i: int; unconfirmed: seq[ContentRow] = @[]) =
  ## Lists edits that may belong to `remembered[i]`'s file once its identity is decided.
  ## These come from earlier outputs seen at its path, edit sets set apart there, or contents
  ## of its size and ends that no hash tells (`unconfirmed`). Each lookup replaces the path's
  ## list in `earlierOf`, with one warning per output. The user decides whether to apply the edits.
  template r: untyped = state.remembered[i]
  var list: seq[FileRecord] = @[]
  for o in r.offers:
    var problems: seq[string] = @[]
    var outside = 0
    let l = readLists(o.lists, problems, high(int), outside)
    if not l.isEmpty:
      list.add FileRecord(doc: (if o.kind == okApart: apartKey(o.apartId)
        else: recordKey(o.contentId)), name: o.name, path: r.path,
        opened: timeOfNs(o.madeAt), modified: timeOfNs(o.modified), edits: l,
        traces: int(o.traces), marks: o.marks, unconfirmed: o.kind == okApart,
        identity: FileIdentity(size: o.size, quick: o.quick.get(0)))
  for c in unconfirmed:
    if c.edits.isSome:
      var problems: seq[string] = @[]
      var outside = 0
      let l = c.edits.get.toEditLists(problems, high(int), outside)
      if not l.isEmpty:
        list.add FileRecord(doc: recordKey(c.id), path: r.path, edits: l,
          opened: timeOfNs(c.edits.get.changedAt), traces: int(c.traces), marks: c.marks,
          unconfirmed: true,
          identity: FileIdentity(size: c.size, quick: c.quick))
  r.offers.setLen 0
  state.earlier.del(r.path)
  for c in list:
    if c.unconfirmed: state.sayUnconfirmed(i, c)
    else: state.sayEarlierNew(r.path, c, state.editsAt(r.path).kept)

func templatePending*(state: AppState; k: int): bool =
  ## Whether `panels[k]` asks for the template's traces only, for the record the check
  ## (`recordQc`) is to look at, and the check has not answered yet: the plot is read once it
  ## has, with the traces the template lists. An answer that finds no template, a failed or a
  ## stopped check end the wait. Nothing is asked while the option is off.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return false
  template layer: untyped = state.panels[k].layers[0]
  if not layer.filter.templateOnly or layer.source.kind != lsRecord: return false
  let g = state.selection.activeGather
  if g.file != layer.source.file or g.gather != layer.source.gather: return false
  let i = state.findSession(g.file)
  if i < 0 or g.gather notin 0 ..< state.sessions[i].gathers.len: return false
  if state.templateTraces(k)[0] or not state.templateAvailable(k): return false
  let q = state.recordQc
  # (the answer of this record as it is now, found or not)
  let answered = q.job == NoJob and q.key.file == state.sessions[i].id and
    q.key.keys == state.sessions[i].keysRevision and q.key.gather == g.gather and
    q.hits[mfUnlisted].state != fsComputing
  not answered

proc reader*(state: var AppState; k: int): lent PanelReader =
  ## The reader of `panels[k]`, started when first needed.
  if state.readers[k].isNil:
    state.readers[k] = newPanelReader(state.panels[k].id, state.inbox.poster,
      state.jobs.holdRelease)
  state.readers[k]

proc warnIfBusy(state: var AppState; name: string; blockers: seq[JobId]) =
  # Closing jobs stay listed here until the UI takes their completion and retries the panel.
  let closes = state.closing.mapIt(it.job)
  if blockers.anyIt(it notin closes):
    state.log.add(sevWarning, name, name & " is busy (a job needs it to itself), " &
      "so it is not shown.")

func gatherSource*(p: Panel; s: Session): ReaderSource =
  ## What the reader of `p` is told to read: the gather of `s` that its first layer names,
  ## with the layer's filter and order, without the traces `p.hidden` lists. For a correlated
  ## view it carries the view, without which the reader reads the raw record. `s` is the file
  ## the layer names, held for the reader, and the gather is one of its own.
  ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id, path: s.path, size: s.size,
    traces: s.gathers[p.layers[0].source.gather].traces, filter: p.layers[0].filter,
    order: p.layers[0].order, hidden: p.hidden, traceNames: s.traceNames, view: s.correlatedView)

proc showLater(state: var AppState; panel: PanelId; name: string; blockers: seq[JobId]) =
  ## `blockers` keep `panel` from its file `name`: it is shown once the join or the station
  ## moves among them are done, else once the file is free after a close, with a warning when
  ## another job has it.
  if state.survey.joining.step == jpJoining and state.survey.joining.job in blockers:
    if panel notin state.survey.joining.paused: state.survey.joining.paused.add panel
  elif state.movesJob in blockers:
    if panel notin state.movesPaused: state.movesPaused.add panel
  else:
    if panel notin state.heldBack: state.heldBack.add panel
    state.warnIfBusy(name, blockers)

proc newSource*(state: var AppState; k: int) =
  ## Resets the panel's traces and tells its reader what to show. A panel waiting
  ## only for a previous open of the file to close waits without a warning.
  template p: untyped = state.panels[k]
  # The next gather or file is shown at the same scales (`carried`); a panel
  # that showed nothing yet, or shows nothing now, fits the new one.
  if p.layers.len == 0:
    p.carry = Viewport()
  elif p.laidOut and p.layout.traces > 0 and p.view.traces.width > 0:
    p.carry = p.view
    p.carryLayout = p.layout
  inc p.requestGen
  p.sourceGen = p.requestGen
  p.layout = PanelLayout()
  p.shown.setLen 0
  p.known = {}
  p.kind = gkUnknown
  p.pending = ReadRequest()
  p.level = Level()
  p.viewLevel = Level()
  p.relevel = true # the new record's
  p.levelSince = p.requestGen
  p.levelAsked = false
  p.basis = ReadRequest()
  p.back.setLen 0
  inc p.revision
  state.tiles[k].setLen 0
  state.unread.keepItIf(it.panel != p.id)
  # A reader stuck in a drive that does not answer would never take the new
  # source: it is left to end on its own, and a new one takes it.
  if not state.readers[k].isNil and state.readers[k].silentFor >= StallAfter:
    state.readers[k].abandon()
  var src = ReaderSource(gen: p.sourceGen)
  var busy = false
  p.templateWait = false
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = state.findSession(p.layers[0].source.file)
    let g = p.layers[0].source.gather
    if i >= 0 and g in 0 ..< state.sessions[i].gathers.len:
      let s = state.sessions[i]
      p.kind = s.gathers[g].kind
      p.hidden = state.hiddenOf(k, s.path, s.gathers[g].traces)
      if state.templatePending(k):
        # which traces the template lists is not known: read once it is, not twice
        p.templateWait = true
        busy = true
      else:
        let blockers = state.jobs.holdWithBlockers(s.path)
        if blockers.len == 0:
          src = p.gatherSource(s)
          state.heldBack.keepItIf(it != p.id)
        else:
          busy = true
          state.showLater(p.id, s.name, blockers)
  # Nothing to read (no file, or a file with no traces): the reader posts no
  # layout, so the empty one stands, and the panel says so instead of waiting.
  p.laidOut = src.file.isNil and not busy
  if not src.file.isNil or not state.readers[k].isNil:
    state.reader(k).show(src)

proc applyRememberedTraces(state: AppState; file: SessionId; filter: var TraceFilter) =
  ## The Seismic / Aux choice a plot of `file` shows. A file with auxiliary
  ## traces takes the choice a new plot starts with. A file with none shows
  ## its seismic traces; the remembered choice is not written here.
  if state.fileHasAuxiliary(file):
    filter.seismic = state.settings.plot.seismic
    filter.auxiliary = state.settings.plot.auxiliary
  else:
    filter.seismic = true
    filter.auxiliary = false
  filter.templateOnly = state.settings.plot.templateOnly

const SignatureOverlap = 0.45

const SignatureHeader = HeaderChoice(auto: false, fields: @[hfTraceId, hfTrace])
  ## a signature file's display header: the trace's name from its layout, then its number

proc followAux*(state: var AppState) =
  ## The Aux window's panel shows the auxiliary traces of the record the Seismic window
  ## shows, and nothing while the window is closed or the Seismic window shows no file. Called
  ## when the Seismic window's source changes and after every command: it starts no read
  ## while it already shows that record, and none while closed. It sets neither the
  ## selection's active record nor anything a record-level job keys on.
  let a = state.auxIndex
  if a < 0: return
  let m = state.findPanel(MainPanel)
  let on = state.auxOpen and m >= 0 and state.shownFile(m) >= 0
  if not on:
    if state.panels[a].layers.len > 0:
      state.panels[a].layers.setLen 0
      state.newSource(a)
    return
  let src = state.panels[m].layers[0].source
  let i = state.findSession(src.file)
  let reversed = state.editsAt(state.sessions[i].path).allReversed
  if state.panels[a].layers.len == 0:
    var layer = recordLayer(src.file, src.gather)
    layer.display = state.settings.aux.display
    layer.filter = auxFilter()
    layer.reversed = reversed
    state.panels[a].layers.add layer
    state.panels[a].header = state.settings.aux.header
    state.newSource(a)
  else:
    template layer: untyped = state.panels[a].layers[0]
    if layer.source.kind != lsRecord or layer.source.file != src.file or
        layer.source.gather != src.gather:
      if layer.source.kind != lsRecord or layer.source.file != src.file:
        layer.filter.components = {}
        state.panels[a].componentCodes.setLen 0
        state.panels[a].componentCounts.setLen 0
        state.panels[a].componentSensors.setLen 0
      layer.source = LayerSource(kind: lsRecord, file: src.file, gather: src.gather)
      layer.reversed = reversed
      state.newSource(a)

proc dropOpen*(jobs: Jobs; o: var Pending) =
  ## Marks an open unwanted so any late result is dropped, and cancels its job.
  o.unwanted = true
  discard jobs.cancel(o.job) # queued: never runs; running: asked to stop

proc supersedeReturn(state: var AppState; panel: PanelId; path: string) =
  # `path`, shown in `panel`, takes the place of another file waiting to come
  # back there. Opens the user asked for in that window keep their order: the
  # later one is shown last.
  state.reopens.keepItIf(it.panel != panel or it.path == path)
  for o in state.opening.mitems:
    if o.returns and o.panel == panel and o.path != path and not o.unwanted:
      dropOpen(state.jobs, o)

proc keepSelected*(state: var AppState) =
  ## The user or an agent has selected: what identifies the selected traces (none of them
  ## when more than `MaxKept` are selected) is kept for the windows that follow the plot
  ## into another record (`lasttraces`). Only a command that selects calls this, never a
  ## file that closes or comes back and never a record shown: the identities outlive their
  ## file, and nothing found in a record is written here. The keys are the index's, in
  ## memory. A file whose keys a job is writing gives none (they are half old, half new):
  ## such a trace is not looked for in the next record.
  # more than a window takes: none, for a part of them would be another choice of traces
  var traces = if state.selection.selectedCount > MaxKept: @[]
               else: toSeq(state.selection.selected)
  traces.sort()
  var ids = newSeqOfCap[TraceIdentity](traces.len)
  var span = 0 .. -1
  var source: Session = nil
  for t in traces:
    if t notin span:
      source = nil
      let at = state.findTrace(t)
      if at >= 0:
        let s = state.sessions[at]
        span = s.traceIds
        if not state.jobs.exclusivePending(s.path): source = s
    if not source.isNil:
      ids.addIdentity(source.filePtr[], t - source.base)
  state.lastTraces.keep(ids)

proc gatherOrder*(state: AppState; k, i: int): seq[int] =
  ## File indices of the gather `panels[k]` shows, in the order shown once
  ## the reader has said, else the gather's own order.
  result = @[]
  if state.panels[k].layers.len == 0: return
  let s = state.sessions[i]
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return
  if state.panels[k].shown.len > 0: result = state.panels[k].shown
  else:
    for t in s.gathers[g].traces: result.add t

proc selectedHere*(state: AppState; i: int; order: openArray[int]): seq[int] =
  ## Selected traces of the record `order` lists, in that order.
  result = @[]
  if not state.selection.anySelected: return
  let base = state.sessions[i].base
  for t in order:
    if base + t in state.selection.selected: result.add t

func lastIn(state: AppState; k, i: int): Found =
  ## Where the record panel `k` shows has the traces selected last: looked for in the whole
  ## record, and only when none of the traces the plot shows is selected (what a window
  ## that follows asks first). A panel with no record gives none found and none lacking.
  result = (traces: @[], missing: "")
  if i >= 0 and state.lastTraces.len > 0:
    let order = state.gatherOrder(k, i)
    if order.len > 0 and state.selectedHere(i, order).len == 0:
      let s = state.sessions[i]
      let receiver = if s.gathered: not s.isCmpGather else: state.panels[k].kind == gkReceiver
      result = state.lastTraces.findIn(s.filePtr[],
        s.gathers[state.panels[k].layers[0].source.gather].traces, order, receiver)

proc followLast*(state: var AppState) =
  ## After every change, before the windows follow: where each plot's record has the traces
  ## selected last is worked out again when the record, its order, the selection or the
  ## traces looked for changed, and not otherwise. The windows that follow, the plot's light
  ## marks and an agent's state read that answer (`lastTracesHere`). While a job writes
  ## the keys, stamp the empty answer as having no file so the search resumes afterwards.
  for k in 0..<state.panels.len:
    template p: untyped = state.panels[k]
    var i = state.shownFile(k)
    if i >= 0 and state.lastTraces.len > 0:
      if state.jobs.exclusivePending(state.sessions[i].path): i = -1
    let stamp = initRecordStamp(int(p.id), (if i >= 0: int(state.sessions[i].id) else: -1),
      (if p.layers.len > 0: p.layers[0].source.gather else: -1), p.shown.len,
      state.selection.selectedRevision, p.orderGen, p.sourceGen)
    if not state.lastTraces.answered(k, stamp):
      state.lastTraces.answer(k, stamp, state.lastIn(k, i))

proc show*(state: var AppState; panel: PanelId; file: SessionId; gather: int) =
  ## Points layer 0 of `panel` at `gather` of `file`. A later record of the
  ## same file keeps the filter, including which components are off. Another file
  ## or a new plot takes the remembered Seismic / Aux choice with all components on.
  ## A file without auxiliary traces shows its seismic traces and leaves the choice intact.
  ## A new plot takes the display, order, filters and first-break model in effect.
  ## Another file that waits to be shown again in `panel` no longer does.
  let k = state.findPanel(panel)
  if k < 0: return
  let at = state.findSession(file)
  if at >= 0: state.supersedeReturn(panel, state.sessions[at].diskPath)
  if state.panels[k].layers.len == 0: # a new plot: as the user last had one
    var layer = recordLayer(file, gather)
    layer.display = state.settings.plot.display
    layer.display.breakModel = state.liveBreakModel
    layer.processing = state.liveProcessing
    layer.order = state.settings.plot.order
    state.applyRememberedTraces(file, layer.filter)
    state.panels[k].layers.add layer
    state.panels[k].header = state.settings.plot.header
  else:
    # Another file: the component buttons start all on, and the Seismic / Aux
    # choice is the one remembered. A later record of this file keeps both.
    var otherFile = true
    if state.panels[k].layers[0].source.kind == lsRecord:
      otherFile = state.panels[k].layers[0].source.file != file
    if otherFile:
      state.panels[k].layers[0].filter.components = {}
      state.panels[k].componentCodes.setLen 0
      state.panels[k].componentCounts.setLen 0
      state.panels[k].componentSensors.setLen 0
      state.applyRememberedTraces(file, state.panels[k].layers[0].filter)
    state.panels[k].layers[0].source = LayerSource(kind: lsRecord, file: file, gather: gather)
  # Reversing every trace is an edit of the file: each file shows its own.
  let i = state.findSession(file)
  state.panels[k].layers[0].reversed = i >= 0 and
    state.editsAt(state.sessions[i].path).allReversed
  # A record whose traces are all auxiliary opens with Aux on, not as an empty panel.
  if i >= 0 and gather in 0 ..< state.sessions[i].records.len:
    let r = state.sessions[i].records[gather]
    if r.seismic == 0 and r.aux > 0 and not state.panels[k].layers[0].filter.auxiliary:
      state.panels[k].layers[0].filter.auxiliary = true
      let s = state.sessions[i]
      if state.auxOnNoted.len == 0: # once a session: the next file says the same
        state.auxOnNoted.add s.diskPath
        state.log.add(sevInfo, s.name, "Every trace of " & s.name & "'s record is " &
          (if s.isSignature: "a vibrator channel, including " & RecordedRefWords
            else: "an auxiliary trace") &
          ", so Aux is switched on: there are no seismic traces to show.")
  # A signature file's traces differ in scale by orders of magnitude (counts, forces, a
  # per-cycle value near 1e9): each is scaled on its own at first, and the display header names
  # the trace. A choice already made (any other gain; another header) wins; nothing but the
  # display changes, no sample.
  if i >= 0 and (state.panels[k].layers.len > 0):
    template layer: untyped = state.panels[k].layers[0]
    if state.sessions[i].isSignature:
      if layer.display.gain == dgAuto:
        layer.display.gain = dgNormalized
        state.panels[k].look = {lfGain}
        if layer.display.fills == {wfPositive}:
          layer.display.fills = {}
          state.panels[k].look.incl lfFills
        if layer.display.overlap == 1.0: # (bands that do not touch)
          layer.display.overlap = SignatureOverlap
          state.panels[k].look.incl lfOverlap
      if state.panels[k].header.auto: state.panels[k].header = SignatureHeader
    else:
      # (left a signature file: what its first look set goes back to the user's)
      if state.panels[k].header == SignatureHeader:
        state.panels[k].header = state.settings.plot.header
      let d = state.settings.plot.display
      if lfGain in state.panels[k].look and layer.display.gain == dgNormalized:
        layer.display.gain = d.gain
      if lfOverlap in state.panels[k].look and layer.display.overlap == SignatureOverlap:
        layer.display.overlap = d.overlap
      if lfFills in state.panels[k].look and layer.display.fills == {}:
        layer.display.fills = d.fills
      state.panels[k].look = {}
  state.selection.activeGather = GatherRef(file: file, gather: gather) # (before the read: it
  inc state.selection.revision # asks whether the record's template is known)
  state.newSource(k)
  if panel == MainPanel: state.followAux()

proc putMoveBases*(state: var AppState; id: SessionId; bases: seq[ReceiverBase]) =
  ## Remembers `bases` for open file `id`. Empty forgets them.
  var i = 0
  while i < state.moveBases.len:
    if state.moveBases[i].session == id:
      if bases.len == 0: state.moveBases.delete(i)
      else: state.moveBases[i].bases = bases
      return
    inc i
  if bases.len > 0: state.moveBases.add (session: id, bases: bases)

proc enqueueMoves*(state: var AppState; id: SessionId) =
  ## Has open file `id` take the project's station moves, once no join runs.
  if id notin state.moveQueue: state.moveQueue.add id

proc followMap*(state: var AppState) =
  ## The map's limits follow the survey and the underlays that are drawn.
  state.map.followed(state.survey.layers, state.shownUnderlayBounds)

proc folderWatch*(state: var AppState): lent FolderWatch =
  ## The folder's watch, started when first needed.
  if state.watch.isNil: state.watch = newFolderWatch(state.inbox.poster, state.watchEvery)
  state.watch

proc dropMoveBases*(state: var AppState; id: SessionId) =
  ## Forgets the receiver fields remembered for open file `id`.
  state.moveBases.keepItIf(it.session != id)

proc leaveMoves(state: var AppState; s: Session; took: bool) =
  ## `s` is out of `sessions`: what station moves replaced in it and its turn in the queue go.
  ## When it `took` the moves for its keys and an open file is left with them (a correlated
  ## view of it), that one takes them from here on: what they replaced, the result of the job
  ## under way, and a turn of its own when `s` still waited for one or that job may be
  ## cancelled.
  let next = if took: state.keyHolder(s) else: NoSession
  if next != NoSession:
    state.putMoveBases(next, state.moveBasesOf(s.id))
    let underWay = state.movesJob != NoJob and state.movesSession == s.id
    if underWay: state.movesSession = next
    # (a join still reading is cancelled with its file, and the moves wait for its end)
    let unread = state.survey.joining.session == s.id and state.survey.joining.step == jpReading
    if underWay or unread or s.id in state.moveQueue or s.id in state.project.queue:
      state.enqueueMoves(next)
  state.dropMoveBases(s.id)
  state.moveQueue.keepItIf(it != s.id)

proc leaveJoin(state: var AppState; s: Session) =
  ## `s` is out of `sessions`: when a join writes keys for it, an open file that reads the same
  ## keys takes its result.
  template j: untyped = state.survey.joining
  if j.step == jpJoining and s.id in [j.session, j.heir]: j.handOver(state.keyHolder(s))

func writesForOpenFile(state: AppState; job: JobId): bool =
  ## Whether `job` applies station moves, or is the step of a join, for an open file.
  ## Closing another file of those keys (a correlated view, or its raw file) leaves it running.
  (job == state.movesJob and state.findSession(state.movesSession) >= 0) or
    (job == state.survey.joining.job and state.findSession(state.joinedFor) >= 0)

proc choose*(state: var AppState; path: string) =
  ## Marks `path` as the file the main panel shows (or is opening).
  if state.files.chosen != path:
    state.files.chosen = path
    inc state.files.revision

proc watchOpen*(state: var AppState; again = "") =
  ## Tells the folder's watch which files are open now, or are to be shown
  ## again once they stop changing. File `again` is reported at the next look
  ## though it was among them: it may have changed while it was opened.
  var paths: seq[string]
  for s in state.sessions:
    let p = s.diskPath
    if not s.gathered and p notin paths: paths.add p # (a gather is no file in a folder)
  for r in state.reopens:
    if r.path notin paths: paths.add r.path
  if paths.len > 0 or not state.watch.isNil: state.folderWatch.watchOpen(paths, again)

func currentPick*(w: SpectrumWindow | AnalysisWindow): WindowPick =
  ## Keep the trace identity with the numbers, before another pick can replace it.
  result = WindowPick(file: w.file, path: w.path, record: w.record, traces: w.traces,
    first: w.first, missingSelection: w.missingSelection, label: w.label)
  when w is SpectrumWindow:
    result.chosen = w.chosen
    result.chosenCount = w.chosenCount

proc dropPick[W: SpectrumWindow | AnalysisWindow](w: var W; since: uint64) =
  ## The file closed before the reply. Discard the request and any reply already posted.
  w.since = since
  w.waiting = false
  when w is SpectrumWindow:
    template pick: untyped = w.spectrum.pick
  else:
    template pick: untyped = w.result.pick
  w.file = pick.file
  w.path = pick.path
  w.record = pick.record
  w.first = pick.first
  w.traces = pick.traces
  w.missingSelection = pick.missingSelection
  when w is SpectrumWindow:
    w.chosen = pick.chosen
    w.chosenCount = pick.chosenCount
  inc w.revision

proc closeSession*(state: var AppState; i: int; quiet = false; keepLayers = false) =
  ## Takes open file `i` out of every view and asks the jobs that use it to cancel.
  ## A move's job or a join that works for a file still open stays: another file of those keys
  ## (a correlated view, or its raw file) takes nothing of it away. Protected jobs and wanted
  ## reopens with `keepLayers` keep running. When the close
  ## job ends, the file goes to the closer thread. Each release removes one closing
  ## entry. The log says "Closed" after the last closing entry for the path is released
  ## if that close was explicit (`quiet` is false), no open or prepare job is in flight
  ## for the path, and no open or prepared session holds it. With `keepLayers`, panels
  ## keep their display, order and view for the reopened file. They show nothing
  ## meanwhile. FFT and analysis windows keep the last answer and the traces it names.
  let tookMoves = state.keyHolder(state.sessions[i]) == state.sessions[i].id
  var s = move state.sessions[i]
  state.sessions.delete(i)
  if s.gathered: # (its edits are its files', shown while it is open)
    state.gatherSources.drop(s.path)
    state.gatherEdits.drop(s.path)
    state.edits.del state.keyOf(s.path)
  state.leaveMoves(s, tookMoves)
  state.leaveJoin(s)
  state.leapQueue.keepItIf(it != s.id)
  for job in state.jobs.list:
    if job.state in {jsQueued, jsRunning} and not state.writesForOpenFile(job.id) and
        (s.path in job.spec.reads or s.path in job.spec.exclusive):
      # A file changing on disk is let go of to be shown again. The reopen
      # the user asked for is that showing: cancelling it and then attaching
      # to the cancelled open would leave the file closed.
      var kept = false
      if keepLayers:
        for o in state.opening:
          if o.job == job.id and o.reopened and not o.unwanted: kept = true
      if not kept:
        if not state.correlate.isNil and state.correlate.job == job.id:
          state.correlateRetired.add state.correlate
          state.correlate = nil
        discard state.jobs.cancel(job.id)
  state.selection.forget(s.id, s.traceIds)
  if not state.inspector.isNil: state.inspector.dropSession(int(s.id))
  # the pilots taken from this file's records: the dialog's preview, and the windows of
  # references (their reads were cancelled with the file's jobs; a late answer is dropped)
  if state.pilotShown.key.startsWith(s.path & "|"):
    inc state.pilotShown.gen
    state.pilotShown = PilotPreview(key: "none", problem: NoFilePilot, gen: state.pilotShown.gen)
  for w in state.refViews.mitems:
    if w.pilot.trace > 0 and w.pilotTrace >= 0 and w.pilotTrace in s:
      w = RefView(id: w.id, refId: w.refId, name: w.name, pilot: w.pilot, pilotTrace: -1,
        note: NoFilePilot, noFile: true, revision: w.revision + 1)
  # the analysis windows of the file: what is being worked out for them stops,
  # and a window waiting for it says why and waits for nothing
  for k in 0 ..< state.plots.len:
    template pw: untyped = state.plots[k]
    let ofFile = pw.traces.len > 0 and pw.traces[0] in s
    if ofFile:
      if not state.analysisReader.isNil: state.analysisReader.cancel(pw.id)
      if not pw.frozen and pw.pilotKey.len > 0:
        # taken against a pilot of this file's records: nothing of it is kept, and
        # the window says there is no file (a frozen one keeps what it showed)
        inc state.plotGen
        pw.asked = state.plotGen
        pw.result = AnalysisResult(view: pw.view, gen: state.plotGen, id: pw.id,
          problem: NoFilePilot)
        pw.pilotKey = ""
        pw.since = state.plotGen
        inc pw.revision
      if pw.waiting:
        pw.dropPick(state.plotGen + 1)
        if pw.result.gen == 0:
          pw.result.problem = "its file was closed"
  for k in 0 ..< state.spectra.len:
    template sw: untyped = state.spectra[k]
    if sw.traces.len > 0 and sw.traces[0] in s:
      if not state.spectrumReader.isNil: state.spectrumReader.cancel(sw.id)
      if sw.waiting:
        sw.dropPick(state.spectrumGen + 1)
        if sw.spectrum.raw.len == 0:
          sw.spectrum.problem = "its file was closed"
  let joined = state.joinedOf(s.id)
  if joined >= 0: state.survey.joins.delete(joined)
  let positions = state.survey.layers.findTraces(s.id)
  if positions >= 0: discard state.survey.layers.remove(state.survey.layers.layers[positions].id)
  for k in 0 ..< state.panels.len:
    if keepLayers:
      if state.panels[k].layers.anyIt(it.shows(s.id)): state.newSource(k)
    else:
      let before = state.panels[k].layers.len
      state.panels[k].layers.keepItIf(not it.shows(s.id))
      if state.panels[k].layers.len != before:
        state.newSource(k) # the reader lets go of the file, then the close may run
  # Not cancellable: the file must not be released while a job still reads it.
  let job = state.jobs.submit(JobSpec(title: "Close " & s.name, lane: jlInteractive,
    exclusive: @[s.path], cancellable: false), closeWork())
  if not keepLayers and state.files.chosen == s.diskPath and
      state.shownFile(state.findPanel(MainPanel)) < 0:
    state.choose("")
  # A derived view was never the file the user opened. Deleting by its key
  # would forget who opened the file on disk.
  if not keepLayers and not s.derived: state.openedBy.del s.path
  if not keepLayers and s.derived: # closed before its file came back: no longer waited for
    state.reopens.keepItIf(not it.held or it.path != s.diskPath)
  state.closing.add Pending(job: job, path: s.path, session: s, quiet: quiet)
  state.watchOpen()
