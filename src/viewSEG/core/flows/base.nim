## The writers every flow shares, below the flows of one area: the disk and closer threads
## started when first needed, a write handed to the records store, the log line of a refused
## command, the settings in effect and those kept, an edit made on what is in effect and on
## what a save writes, a path of the file list that could not be shown, and the pins that
## keep what a job was given alive; and the edits a remembered file may have that nothing
## proves are its own, said in the log and listed once (`offer`). And a record shown: a
## panel pointed at a gather of an open file (`show`), its reader told what to read now
## (`newSource`; the reader, a thread, started when first needed by `reader`), the Aux
## window's panel following the Seismic window's record (`followAux`), and whether a panel
## waits for the template check before it is read (`templatePending`). And three writers the
## survey's join shares with the code above it: the map's limits following what is drawn
## (`followMap`), an open file queued to take the project's station moves (`enqueueMoves`),
## and the receiver fields a station move replaced, remembered for an open file
## (`putMoveBases`). They change the state only through `var AppState` or the survey's pins;
## no routine here starts a job or reads a file.
##
## `change` and `commitKept` are templates: they expand in the module that calls them, which
## needs `privateAccess(AppState)` of its own.

import std/[importutils, monotimes, options, os, sequtils, sets, tables, times]
from parseSEG/survey/join import SurveyGeometry
import ../[agentlevels, appstate, closer, command, diskio, edits, filelist, filememory, identity,
  inbox, jobs, log, mapstate, panels, pathlist, persist, reader, selection, session, settings,
  settingsnif]
from ../stationmoves import ReceiverBase
from ../vibjudge import RecordedRefWords
import ../records/[storeprotocol, storethread]
from ../records/queries import ContentId, ContentRow, apartKey, okApart, readLists, recordKey,
  timeOfNs, toEditLists
import ../app/[jobcountsstate, surveystate]
from ../reads/files import editsAt, hiddenOf, seismicAt, storeFor, templateTraces
from ../reads/panels import auxIndex, fileHasAuxiliary
from ../reads/survey import shownUnderlayBounds, templateAvailable
from ../reads/settings import keeps, needsKeepWords, stores

privateAccess(AppState)
privateAccess(RecWrite)
privateAccess(Remembered)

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

proc release*(state: var AppState; s: sink Session) =
  ## Lets go of `s`, which nothing reads any more: its file is closed on the
  ## closer's thread, never on this one (a share may hold a close).
  if s.isNil: return
  if state.closer.isNil: state.closer = newCloser()
  state.closer.drop(s)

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
  ## Logs, as a warning, that `cmd` was ignored and `why` (words without a full stop). It
  ## applies nothing and stops nothing: the caller returns.
  state.log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")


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
  ## agent level in force, no project is open, or the project is read-only).
  if outcome.agentEntry: AgentEntryWords
  elif not stores(origin, knKeep, state.agentLevel): "for this run only"
  elif not state.inProject: "for this run only (no project is open)"
  elif state.project.readOnly: "for this run only (the project is read-only)"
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
  ## Remembers a window edit so undo can put both copies back.
  state.keptRedo.setLen 0
  state.keptUndo.add step
  if state.keptUndo.len > KeptUndoCap: state.keptUndo.delete 0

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

proc busyJobCounts*(state: var AppState; cmd: Command): bool =
  ## True when a job-count commit is running: `cmd` is ignored and not applied.
  if not state.jobCounts.writing: return false
  state.ignore(cmd, "job counts are being committed")
  true

proc sayEarlier(state: var AppState; path: string; c: FileRecord) =
  ## An earlier output of `path`'s name, whose edits are not this file's:
  ## listed with the file, and said once.
  let name = path.extractFilename
  var list = state.earlier.getOrDefault(path)
  var known = false
  for x in list:
    if x.doc == c.doc: known = true
  if not known:
    list.add c
    state.earlier[path] = list
  if c.doc notin state.earlierSaid and not c.edits.isEmpty:
    state.earlierSaid.incl c.doc
    state.log.add(sevWarning, name, name & " is not the file your edits were made on " &
      "(output again since " & (if c.opened != Time(): c.opened.local.format(
      "yyyy-MM-dd HH:mm") else: "it was last opened") & ": other contents): its " &
      keptWords(c.edits) & " are not applied. They are kept as an earlier output of " & name &
      ", to look at, apply or forget (Project > Project...).")

proc sayUnconfirmed(state: var AppState; i: int; c: FileRecord) =
  ## Edits that may be `remembered[i]`'s file's but that nothing proves were made on its
  ## content (set apart, or of a content of its size and ends that no hash tells from it):
  ## nothing of them is applied. They are listed with the earlier outputs, to apply or to
  ## forget, and said once. Edits that are the file's own already are not offered again.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  if c.edits == state.editsAt(r.path).kept: return
  var list = state.earlier.getOrDefault(r.path)
  for x in list:
    if x.doc == c.doc: return
  list.add c
  state.earlier[r.path] = list
  state.log.add(sevWarning, name, name & ": the edits made on " &
    (if c.opened != Time(): c.opened.local.format("yyyy-MM-dd HH:mm") else: "an earlier day") &
    " (" & keptWords(c.edits) & ") are not confirmed as made on this file's content: " &
    "they are kept apart (Project window: Apply or Forget).")

proc sayEarlierNew(state: var AppState; path: string; c: FileRecord; own: EditLists) =
  ## `sayEarlier`, unless the edits of `c` are on the file already (`own`:
  ## applied with "Apply them to this file", or the same made again): those
  ## are no earlier output's to say.
  if c.edits.isEmpty or not c.edits.minus(own).isEmpty: state.sayEarlier(path, c)

proc offer*(state: var AppState; i: int; unconfirmed: seq[ContentRow] = @[]) =
  ## Says and lists, once what is remembered of `remembered[i]`'s file is decided, the edits
  ## that may be its own but that nothing proves are: other contents with edits seen at its
  ## path (earlier outputs of its name), edit sets set apart there, and the contents of its
  ## size and ends that no hash tells (`unconfirmed`). None is applied but by the user
  ## (Project window: Apply or Forget, `earlierOf`).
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
        traces: int(o.traces), unconfirmed: o.kind == okApart,
        identity: FileIdentity(size: o.size, quick: o.quick.get(0)))
  for c in unconfirmed:
    if c.edits.isSome:
      var problems: seq[string] = @[]
      var outside = 0
      let l = c.edits.get.toEditLists(problems, high(int), outside)
      if not l.isEmpty:
        list.add FileRecord(doc: recordKey(c.id), path: r.path, edits: l,
          opened: timeOfNs(c.edits.get.changedAt), traces: int(c.traces), unconfirmed: true,
          identity: FileIdentity(size: c.size, quick: c.quick))
  r.offers.setLen 0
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

proc newSource*(state: var AppState; k: int) =
  ## Forgets what `panels[k]` knew about its traces: its layer 0 now shows
  ## something else, or nothing. Tells its reader.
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
      elif state.jobs.hold(s.path):
        src = ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id, path: s.path,
          size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order, hidden: p.hidden, traceNames: s.traceNames)
        state.heldBack.keepItIf(it != p.id)
      elif s.path == state.survey.joining.path and state.survey.joining.step == jpJoining:
        busy = true # shown once the join is done
        if p.id notin state.survey.joining.paused: state.survey.joining.paused.add p.id
      else:
        busy = true
        if p.id notin state.heldBack: state.heldBack.add p.id
        state.log.add(sevWarning, s.name, s.name & " is busy (a job needs it to itself), " &
          "so it is not shown.")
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

proc show*(state: var AppState; panel: PanelId; file: SessionId; gather: int) =
  ## Points layer 0 of `panel` at `gather` of `file`. A later record of the
  ## same file keeps the filter, including which components are off. Another
  ## file, or a new plot, takes the Seismic / Aux choice a new plot starts
  ## with (a file with no auxiliary traces shows its seismic traces, and that
  ## does not change the choice) and starts its component buttons all on. A
  ## new plot also takes the display, order and filters chosen last.
  let k = state.findPanel(panel)
  if k < 0: return
  if state.panels[k].layers.len == 0: # a new plot: as the user last had one
    var layer = recordLayer(file, gather)
    layer.display = state.settings.plot.display
    layer.processing = state.settings.plot.processing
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
