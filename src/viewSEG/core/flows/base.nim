## The writers every flow shares, below the flows of one area: the disk and closer threads
## started when first needed, a write handed to the records store, the log line of a refused
## command, the settings in effect and those kept, an edit made on what is in effect and on
## what a save writes, a path of the file list that could not be shown, and the pins that
## keep what a job was given alive; and the edits a remembered file may have that nothing
## proves are its own, said in the log and listed once (`offer`). They change the state only
## through `var AppState` or the survey's pins; no routine here starts a job or reads a file.
##
## `change` and `commitKept` are templates: they expand in the module that calls them, which
## needs `privateAccess(AppState)` of its own.

import std/[importutils, monotimes, options, os, sets, tables, times]
from parseSEG/survey/join import SurveyGeometry
import ../[agentlevels, appstate, closer, command, diskio, edits, filelist, filememory, identity,
  inbox, jobs, log, pathlist, persist, session, settings, settingsnif]
import ../records/[storeprotocol, storethread]
from ../records/queries import ContentId, ContentRow, apartKey, okApart, readLists, recordKey,
  timeOfNs, toEditLists
import ../app/[jobcountsstate, surveystate]
from ../reads/files import editsAt, seismicAt, storeFor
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
