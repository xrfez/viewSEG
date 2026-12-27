## What file memory shows of the application state: the records database, the
## reference archive, treats, the folder copy, and a path made canonical,
## including whether it names a seismic file already open or listed. Also which
## gather a trace is in, the record a trace belongs to, the pilot a rule
## takes from a record, and the edits of the file at a path. And what a panel's gather
## leaves out and why: the trace rules in effect, the traces a panel shows, the effective
## edits kept for it, the killed traces and those the record's template does not list.
## Also whether a trace is killed or reversed by the file's own edit or by a rule, and whether
## the shown file's facts tell a row of Files its kind. And the edits of a trace, its file's
## and the project rules' (`traceEdits`), the own filters and time shifts a plot says it shows,
## and a copy of the edits for a worker (`editsSnapshot`).
## Writers stay in `core/state` and `core/flows/`.

import std/importutils
import std/[algorithm, hashes, math, options, os, sequtils, tables]
when defined(windows):
  import std/strutils
import parseSEG
import ../[command, edits, filelist, filememory, identity, jobs, pathlist, project,
  recordingkind, references, session, survey, treatas, watch]
import ../records/[storeprotocol, storethread]
import ../records/queries except JoinOutcome
import ../app/[comparestate, listsync, refindexask, vibchoices]
import ../appstate
import ../join
import ../app/[gathersources, pickstate]
from ../records/pickstore import PickMark
import ../records/travelnames
import ../app/shottable

import ../app/gatheredits

import ../app/shotcalls
import ../surveyjobs
import ../correlatejobs
from ../correlatejobs import pilotInSpan
from ../edits import FileEdits
from ../compare import CompareSlot
from ../editmarks import shiftNote
from ../panels import Panel
from ../processing import OwnFilter, changesSamples, ownShownWords
from ../spectra import SpectrumWindow
from ../references import PilotRule
import ../tracerules
from ../mapkinds import mfAuxiliary, mfUnlisted, fsDone
privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(Overlay)
privateAccess(Pending)
privateAccess(CorrelateHold)
privateAccess(Remembered)
privateAccess(Bound)
privateAccess(VendorState)

func recordsStatus*(state: AppState): tuple[state: StoreState; path, why: string] =
  ## Where the records database stands (`ssClosed`: nothing is remembered in this run), its
  ## file, and why it cannot be used when it cannot.
  (state.recordsState, state.recordsPath, state.recordsWhy)

func listSync*(state: AppState): lent ListSync {.inline.} =
  ## The station moves and trace rules with the records database (`opening`, `unkept`).
  state.lists

func recordsFile*(state: AppState): string =
  ## The records database's file; "" when nothing is remembered in this run.
  if state.records.isNone: "" else: state.recordsPath

func references*(state: AppState): lent ReferenceIndex {.inline.} =
  ## The reference archive in force, as last read.
  state.refs

func chosenReference*(state: AppState): string {.inline.} =
  ## The temporary reference or the project's choice. An empty id means none.
  state.project.vib.effectiveReference(state.project.doc.referenceId)

func correlateOn*(state: AppState): bool {.inline.} =
  ## Whether the Seismic window is set to show the correlated record.
  state.correlateOn

func correlateNote*(state: AppState): string {.inline.} =
  ## A sentence for the status line while correlating; "" for none. Not the hover.
  state.correlateNote

func profileNoted*(state: AppState): bool {.inline.} =
  ## Whether the status line should say the vibrator QC profile was stored.
  state.profileNoted

func openRefusal*(state: AppState): lent string {.inline.} =
  ## The status line's refusal from opening a project, or "" when there is none.
  state.openRefusal

func openRefusals*(state: AppState): int {.inline.} =
  ## How many times `openRefusal` was set: a window that closed the line shows it
  ## again when this grows, whether or not the words changed.
  state.openRefusals

func correlating*(state: AppState): bool {.inline.} =
  ## Whether a correlation is running.
  not state.correlate.isNil and state.correlate.job != NoJob

func referencesHome*(state: AppState): string {.inline.} =
  ## The folder of the archive in force; "" when none was set.
  state.refsHome

func referencesLoaded*(state: AppState): bool {.inline.} =
  ## Whether the archive in force has been read this run.
  state.refsLoaded

func indexAskSerial*(state: AppState): int {.inline.} =
  ## Bumps each time a window's store or generate meets an archive index that
  ## cannot be read or is damaged: the window asks whether to overwrite it.
  state.refIndexAsk.serial

func indexAsked*(state: AppState): lent Command {.inline.} =
  ## That store or generate.
  state.refIndexAsk.asked

func indexAskReason*(state: AppState): string {.inline.} =
  ## Why that archive's index cannot be read.
  state.refIndexAsk.reason

func pilotPreview*(state: AppState): lent PilotPreview {.inline.} =
  ## The pilot of the record on show that the Generate dialog asked for.
  state.pilotShown

func refViews*(state: AppState): lent seq[RefView] {.inline.} =
  ## The windows showing a reference.
  state.refViews

func referenceArchiveTitle*(state: AppState): string =
  ## Which archive the window shows: the project's name; with no project (tests only) `main`.
  if state.project.dir.len > 0: "project " & state.project.doc.name else: "main"

func keyOf*(state: AppState; path: string): string =
  ## The key of `edits` of the file at `path`: the file on disk (a derived
  ## session's origin), or that of another path of the same file opened this
  ## run (`linkSame`).
  let path = diskOf(path)
  state.editKey.getOrDefault(path, path)

func editKeyOf*(state: AppState; path: string): string =
  ## The key of `edits` for the file open under `path`: that of the file on disk or, for a
  ## derived session, of the file it was derived from. A receiver gather's is its own, which
  ## no file's is.
  state.keyOf(path)

func rememberedAt*(state: AppState; path: string): int =
  ## The index `remembered.find` gives for `diskOf(path)`.
  let path = diskOf(path)
  state.remembered.find(path)

func storeFor*(state: AppState; path: string): StoreId =
  ## The records database the records of the file at `path` go to: the one open now (a
  ## writable project's own, or the user's).
  state.recordsStore

func editsAt*(state: AppState; path: string): lent FileEdits =
  ## The edits of the file at `path`; none when it has none. Not a copy
  ## (`getOrDefault` copies the lists and the whole history).
  if state.keyOf(path) in state.edits:
    return state.edits[state.keyOf(path)]
  state.noEdits

func replaceCounts*(state: AppState; path: string; l: EditLists): tuple[given, takenOff: int] =
  ## What making the edits of open file `path` those of `l` does: how many
  ## edits it gives and how many it takes off (`FileEdits.setTo`).
  (l.minus(state.editsAt(path).shown).count,
    state.editsAt(path).shown.minus(l).count)

const ImportReplaces* = ## What Import's confirmation says is replaced, after the
                        ## copy's date and size (`importQuestion`).
  "This computer's edits, kills and marks, Treat as choices, shot table, job counts, " &
  "survey stations, the preplots, station moves and trace rules are replaced, including " &
  "writes still queued and the undo history. They are dropped with the old database, not " &
  "replayed onto the new one. Open files show the copy's records, with no restart. " &
  "The project folder is not changed."

proc folderCopyWhy*(state: AppState): string =
  ## Why Import is off, from the folder copy last looked at on the disk thread. "" when
  ## that copy is there. "checking" until the first answer; a folder that does not answer
  ##   stays "checking" or says so.
  if state.folderCopyState == "yes": return ""
  if state.folderCopyState == "no": return "The project folder has no records copy"
  if state.folderCopyState == "silent": return "the folder does not answer"
  "checking"

proc importQuestion*(state: AppState): string =
  ## What Import asks, with the folder copy's date and size and the local file's last
  ## change, from the look the disk thread posted. It does not stat either file.
  let copyBit = if state.folderCopyState == "yes":
      "from " & state.folderCopyAt & " (" & state.folderCopySize & ")"
    elif state.folderCopyState == "no": "not there"
    elif state.folderCopyState == "silent": "not answering"
    else: "still being checked"
  let localBit = if state.localAt.len > 0: state.localAt else: "checking"
  "Replace this computer's records with the project folder's copy?\n\nThe folder's copy is " &
    copyBit & ". This computer's records were last changed " & localBit &
    ".\n\n" & ImportReplaces

func recordsOn*(state: AppState): bool =
  ## Whether records are looked up and written in this run: the database is open, or opening
  ## (what is asked meanwhile waits for the open).
  not state.records.isNone and state.recordsState in {ssOpening, ssReady}

proc importRunning*(state: AppState): bool =
  ## Whether a records-database import is held, queued or still running.
  if state.importHold: return true
  if state.importJob == NoJob: return false
  if state.jobs.workingOn(state.importJob): return true
  for info in state.jobs.active:
    if info.id == state.importJob: return true

proc backupRunning*(state: AppState): bool =
  ## Whether a records-database backup is queued or still running.
  if state.backupJob == NoJob: return false
  if state.jobs.workingOn(state.backupJob): return true
  for info in state.jobs.active:
    if info.id == state.backupJob: return true

proc recordsAccess*(state: AppState): RecordsAccess =
  ## The way to the records database for a job; none when nothing is remembered in this run.
  if state.recordsOn: RecordsAccess(link: state.records.link, store: state.recordsStore)
  else: RecordsAccess()

func remembering*(state: AppState; path: string): tuple[state: RecordState;
    content: int64; identity: FileIdentity; looking: bool] =
  ## Where the file at `path` (opened this run) stands in what is remembered: its state, its
  ## content's id in the records database (0 for none), its identity as known, and whether a
  ## job of it is still under way. `rsSession` for a file not opened.
  result.state = rsSession
  let i = state.rememberedAt(path)
  if i >= 0:
    let r = state.remembered[i]
    result = (r.state, int64(r.content), r.identity, r.job != NoJob or r.hashJob != NoJob)

func treatInForce*(state: AppState; path: string): TreatAs =
  ## What jobs use as the file's forced treatment: what the commands set and what the file's
  ## hash confirmed, never what a listing found in a document not yet confirmed.
  state.treats.getOrDefault(path)

func forcedKinds*(state: AppState): Table[string, RecordingKind] =
  ## The kind the user set for each file, by canonical path: what a slice of a folder and the
  ## reports that tell shot gathers from receiver gathers treat the files as, over the kind
  ## told from the file; only what jobs use (`treatInForce`).
  for path, t in state.treats:
    if t.kind.isSome: result[path] = t.kind.get

func shownTreat*(state: AppState; path: string): TreatAs =
  ## What the file is shown as treated as: what is in force, and under it, for the parts none
  ## of it sets, what a listing found in a document not yet confirmed.
  result = state.treats.getOrDefault(path)
  let p = state.treatsPending.getOrDefault(path)
  if result.kind.isNone: result.kind = p.kind
  if result.grouping.isNone: result.grouping = p.grouping
  if result.subSort.isNone: result.subSort = p.subSort

func pendingParts*(state: AppState; path: string): set[TreatPart] =
  ## The parts of the choice shown for the file at `path` (canonical) that no job uses yet: a
  ## listing found them in a document that may be another content's (`treatsPending`).
  let p = state.treatsPending.getOrDefault(path)
  if p.kind.isSome: result.incl tpKind
  if p.grouping.isSome: result.incl tpGrouping
  if p.subSort.isSome: result.incl tpSubSort

func knownIdentity*(state: AppState; path: string): FileIdentity =
  ## The identity of the file at `path` as this run knows it: an open file's, with the hash of
  ## every byte only when one was taken.
  let i = state.rememberedAt(path)
  if i >= 0 and state.remembered[i].identity.fullKnown: state.remembered[i].identity
  else: FileIdentity()

proc boundPath*(state: AppState; c: ContentId): int =
  ## A file open this run that is bound to content `c` (`rsConfirmed`); -1 for none.
  result = -1
  for i in 0 ..< state.remembered.len:
    if result < 0 and state.remembered[i].state == rsConfirmed and
        state.remembered[i].content == c:
      result = i

func unwritten*(state: AppState): seq[string] =
  ## The names of the files whose kept edits are not known to be written (handed over and
  ## answered); an earlier content parked unwritten is named after the file it was seen as.
  for r in state.remembered:
    let key = state.keyOf(r.path)
    if key in state.edits and r.state in {rsNew, rsConfirmed}:
      let e = state.edits[key]
      let missing = if r.state == rsNew: not e.kept.isEmpty
        else: int64(r.content) in state.bound and
          not state.bound[int64(r.content)].unreadable and
          state.bound[int64(r.content)].savedRev != e.keptRevision
      if missing and r.path.extractFilename notin result:
        result.add r.path.extractFilename
  for c, e in state.parked:
    if c in state.bound and state.bound[c].savedRev != e.keptRevision and
        not state.bound[c].unreadable:
      result.add "an earlier content (" & keptWords(e.kept) & ")"

func recordsQuiet*(state: AppState): bool =
  ## Whether every kept edit of a file open this run (and of a content parked) was handed to
  ## the store thread and its write answered, and no other request to it waits for its
  ## answer (tests).
  state.recRequests.len == 0 and state.unwritten.len == 0

proc canonical*(path: string): string =
  ## `path` made absolute and normalized ("./a.sgy", "data/../a.sgy" and the
  ## full path name one file), without touching the disk: jobs compare files
  ## by these strings. As given, normalized, when there is no current
  ## directory to resolve it against.
  try:
    absolutePath(path).normalizedPath
  except OSError, ValueError:
    path.normalizedPath

proc treatOf*(state: AppState; path: string): TreatAs =
  ## What the user forced for the file at `path` (kind and order); nothing is forced for a
  ## file that has no choice.
  state.shownTreat(canonical(path))

proc treatPendingOf*(state: AppState; path: string): set[TreatPart] =
  ## The parts of what `treatOf` says that no job uses yet: a listing found them in a document
  ## that may be another content's, and the file's hash has not confirmed it.
  state.pendingParts(canonical(path))

func samePath*(a, b: string): bool =
  ## Whether two canonical paths (`canonical`) name one file: on Windows,
  ## where a drive's names are not case-sensitive, those that differ in case
  ## only do; elsewhere none do.
  when defined(windows): cmpIgnoreCase(a, b) == 0
  else: a == b

func openTells*(state: AppState; i: int): bool =
  ## Whether the shown file's facts (`recFacts`, read from its own header keys: `ownKeys`) are
  ## for row `i` of Files: the file as listed (its size and time as the session opened it),
  ## with the keys and vendor maps the facts were made with. Such a row takes its kind from
  ## them, whichever ends last, the read or a probe; a joined or moved file keeps the probe's
  ## answer.
  result = false
  if i >= 0 and state.recHave and state.recFacts.ready and state.recFacts.ownKeys and
      state.files.entries[i].path == state.recPath:
    let s = state.findSession(SessionId(state.recKey.session))
    template e: untyped = state.files.entries[i]
    result = s >= 0 and state.recKey.vendors == state.vendor.gen and
      state.sessions[s].keysRevision == state.recKey.revision and
      state.sessions[s].size >= 0 and state.sessions[s].size == e.size and
      state.sessions[s].modified == e.modified

proc seismicAt*(state: AppState; path: string): bool =
  ## Whether `path` names a seismic file the program has open, is opening or
  ## closing, or lists: what it writes of its own never goes over one
  ## (Working rules: a loaded file is never changed). On Windows `C:\Data\A.SGY`
  ## and `c:\data\a.sgy` are one file (`samePath`).
  let p = canonical(path)
  result = state.sessions.anyIt(samePath(it.path, p)) or
    state.opening.anyIt(samePath(it.path, p)) or
    state.closing.anyIt(samePath(it.path, p)) or state.files.find(p) >= 0 or
    state.survey.layers.findFile(p) >= 0
  when defined(windows):
    result = result or state.files.entries.anyIt(samePath(it.path, p)) or
      state.survey.layers.layers.anyIt(it.origin == loSurveyFile and samePath(it.path, p))

func editsChecking*(state: AppState; path: string): bool =
  ## Whether the edits of open file `path` wait for what is remembered of it to be decided
  ## (`rsReading`, `rsLookingUp`, `rsChecking`): edits are refused meanwhile, and no remembered
  ## edit is shown.
  let i = state.rememberedAt(path)
  i >= 0 and (state.remembered[i].state in {rsReading, rsLookingUp, rsChecking} or
    state.remembered[i].verifying)

proc checkingWords*(state: AppState; path: string): string =
  ## What the edits of open file `path` wait for, in words; "" when they wait for nothing.
  let i = state.rememberedAt(path)
  if i < 0: return ""
  let r = state.remembered[i]
  let name = r.path.extractFilename
  if r.verifying:
    return name & " is being checked: viewSEG is reading its first and last bytes again"
  case r.state
  of rsReading, rsLookingUp:
    result = name & " is being checked: viewSEG is reading its first and last bytes and " &
      "looking up what is remembered of it"
  of rsChecking:
    if r.hashWhy.len > 0:
      result = name & " cannot be checked: " & r.hashWhy & " (open it again to check again)"
    else:
      var done = ""
      if r.hashJob != NoJob:
        let info = state.jobs.info(r.hashJob)
        if info.isSome and info.get.progress.total > 0:
          done = " (" & $(info.get.progress.done * 100 div info.get.progress.total) & " %)"
      result = name & " is being checked" & done & ": its whole content is compared with " &
        "the files remembered of its size and first and last bytes"
  else: result = ""

proc editsWriteWait*(state: AppState; path: string): string =
  ## Why an edit of open file `path` waits for a write of its own; "" when none is in flight.
  let i = state.rememberedAt(path)
  if i < 0: return ""
  let r = state.remembered[i]
  let writing = r.making != NoRequest or (r.state == rsConfirmed and int64(r.content) in
    state.bound and state.bound[int64(r.content)].writing != NoRequest)
  if writing: r.path.extractFilename & " is being written: its edits are going to the " &
    "records database" else: ""

proc editsWaitWords*(state: AppState; path: string): string =
  ## What the edits of open file `path` wait for, a check or a write of its own; "" for neither.
  result = state.checkingWords(path)
  if result.len == 0: result = state.editsWriteWait(path)

func fileIdentifying*(state: AppState): bool =
  ## Whether a file open now is still being identified: its stamp read or looked up
  ## (`rsReading`, `rsLookingUp`). A compaction is refused meanwhile; not for a file checked
  ## by its hash (`rsChecking`, a hash stopped too), whose candidates it spares (`spared`).
  for s in state.sessions:
    if state.remembering(s.path).state in {rsReading, rsLookingUp}: return true

proc tableAccess*(state: AppState): RecordsAccess

func readAs*(l: SurveyLayer; lines: JoinOptions): bool =
  ## Whether survey file layer `l` was read with `lines`' line names and
  ## trailing digits.
  l.sameLineNames(lines.lineNaming, lines.trailingDigits)

func heldSurveyAt*(state: AppState; path: string): int =
  ## The latest held survey entry for original `path`; -1 when none matches.
  result = -1
  if path.len == 0 or not state.inProject: return
  template p: untyped = state.project
  for i in countdown(p.doc.survey.high, 0):
    template c: untyped = p.doc.survey[i]
    if c.matchesOriginal(p.dir, path) or
        (i < p.originals.len and p.originals[i].path == path):
      return i

proc surveyLoaded*(state: AppState; path: string): bool =
  ## Whether survey file `path` is loaded: it is a survey layer or an original held in
  ## the project database.
  if path.len == 0: return false
  if state.survey.layers.findFile(path) >= 0 or state.heldSurveyAt(path) >= 0: return true
  let asked = canonical(path)
  asked != path and (state.survey.layers.findFile(asked) >= 0 or state.heldSurveyAt(asked) >= 0)

func showsOpen*(state: AppState; look: SourceLook): bool =
  ## Whether a receiver gather shows, for `look`'s file, its edits in this run: it holds what the
  ## gather read (`gathersources.showsOpen`; `rsSession`: by the stamp read at open, until it is
  ## read whenever it has edits; not open: those a gather made on that content, `holds`).
  let r = state.rememberedAt(look.path)
  if r >= 0 and state.remembered[r].state != rsSession:
    return look.showsOpen(state.remembered[r].identity)
  if r >= 0 and state.remembered[r].stamped and
      not look.showsOpen(state.remembered[r].identity):
    return false
  state.keyOf(look.path) in state.edits and state.gatherEdits.holds(look)

func gatherEditsWait*(state: AppState; path: string): string =
  ## Why no edit can be made on receiver gather `path` now: an edit on a gather under way, or a
  ## source file of it open in this run being checked or written; "" when one can.
  if state.gatherSources.sourcesOf(path).len == 0: return ""
  result = state.gatherEdits.busy
  for r in 0 ..< state.remembered.len: # (the files open in this run: few, the sources many)
    let words = if result.len > 0: "" else: state.editsWaitWords(state.remembered[r].path)
    if words.len > 0 and state.gatherSources.sourcesOf(path).anyIt(
        it.path == state.remembered[r].path): result = words

proc shotTableAccess*(state: AppState): RecordsAccess

func recordsWanted*(state: AppState): string

proc shotTableAccess*(state: AppState): RecordsAccess =
  ## Gives access to the project's shot table when its own database is open.
  ## A project with no id field gets an id at open. With a malformed id the project
  ## opens without an id, so this accessor returns no database access.
  result = RecordsAccess()
  if not state.inProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if not access.isNone and access.store == state.recordsStore: result = access

proc tableAccess*(state: AppState): RecordsAccess =
  ## The project's own database, for its shot table; none when that is not the one open.
  if not state.inProject or not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath or state.recordsPath != wanted: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  state.recordsAccess

func shotTableState*(state: AppState): lent ShotTable {.inline.} =
  ## The shot table's view, load and edit history.
  state.shotTable

func pendingShotEdit*(state: AppState): tuple[job: JobId; calls: ShotCallSource] {.inline.} =
  ## The shot-table edit being written and the calls source its worker reads.
  state.shotTable.pendingEdit

func recordsWanted*(state: AppState): string =
  ## The records database of now. A project with an id, including one assigned at open,
  ## has its own database under the
  ## configuration folder (`<config>/records/projects/<id>-<folder hash>/records.vsdb`),
  ## created empty when needed. With no project or a malformed id, use the user's database.
  if state.recordsHome.len > 0 and state.project.dir.len > 0 and
      isProjectId(state.project.doc.id):
    let key = projectKey(state.project.doc.id, canonicalFolder(state.project.dir))
    result = localDir(state.recordsHome, key) / WorkingName
  else:
    result = state.userRecordsPath

proc nextRefView*(state: AppState): int =
  ## The next unused id for a reference view.
  result = 1
  var taken = true
  while taken:
    taken = false
    for w in state.refViews:
      if w.id == result:
        taken = true
        inc result

func gatherOf*(s: Session; trace: int): int =
  ## The index of the gather of `s` that holds trace `trace`; -1 for none.
  var (lo, hi) = (0, s.gathers.high)
  while lo <= hi:
    let mid = (lo + hi) div 2
    let g = s.gathers[mid].traces
    if trace < g.a: hi = mid - 1
    elif trace > g.b: lo = mid + 1
    else: return mid
  -1

func auxPositionOf*(state: AppState; id: int): int =
  ## The position, from 1, of survey-wide trace `id` among the auxiliary traces of its
  ## record in file order (the position an auxiliary mark names); 0 for a seismic trace
  ## or a trace that is in no record.
  let i = state.findTrace(id)
  if i < 0: return 0
  let s = state.sessions[i]
  let local = id - s.base
  let f = s.filePtr
  if f == nil or local notin 0 ..< f[].len or isSeismic(f[].index, local): return 0
  let g = s.gatherOf(local)
  if g < 0: return 0
  for t in max(s.gathers[g].traces.a, 0) .. local:
    if not isSeismic(f[].index, t): inc result

func recordText*(s: Session; trace: int): string =
  ## The record trace `trace` (in the file) is in, as the windows name it:
  ## "FFID 151", or "record 3" when its FFID is not known.
  let g = s.gatherOf(trace)
  if g < 0 or g >= s.records.len: ""
  elif abs(s.records[g].record) < 1e15: "FFID " & $int64(s.records[g].record)
  else: "record " & $(g + 1)

proc pilotOfRecord*(s: Session; g: int; rule: PilotRule; e: FileEdits;
    rules: TraceRules): tuple[trace: int;
    record, problem: string] =
  ## The trace of file `s` that `rule` takes from its gather `g` (the record):
  ## its index in the file and the record's name; else a `problem` saying what
  ## the record lacks, or that the trace is killed or marked dead (`e`: the
  ## file's edits; `rules`: the project's). Reads the keys already held, never the file.
  result.trace = -1
  if g notin 0 ..< s.gathers.len:
    result.problem = "There is no record on show."
    return
  let span = s.gathers[g].traces
  result.record = s.recordText(span.a)
  let picked = pilotInSpan(s.filePtr, span, result.record, rule, e, rules)
  result.trace = picked.trace
  result.problem = picked.problem

func traceRules*(state: AppState): TraceRules =
  ## The trace rules in effect: the session overlay when one is set, else
  ## the document. A copy: a conditional `lent` would borrow a temporary.
  if state.ruleOverlay.on: state.ruleOverlay.value
  else: state.project.doc.traceRules

func shownTraces*(state: AppState; panelIndex: int): (int, Slice[int]) =
  ## The index in `sessions` of the file `panels[panelIndex]` shows, and the
  ## traces of the gather it shows; -1 for none.
  result = (-1, 0 .. -1)
  let i = state.shownFile(panelIndex)
  if i >= 0:
    let g = state.panels[panelIndex].layers[0].source.gather
    if g in 0 ..< state.sessions[i].gathers.len:
      result = (i, state.sessions[i].gathers[g].traces)

func effectiveKey*(state: AppState; i: int; traces: Slice[int]): array[7, int] =
  ## What the kept effective edits are made from. `editsMoved` is in it: a path moved onto
  ## another path's edits (`link`) may stand at the same revision as the ones it had.
  let s = state.sessions[i]
  [int(s.id), traces.a, traces.b, s.keysRevision, state.rulesRevision,
    state.editsAt(s.path).revision, state.editsMoved]

func effectiveOnHand(state: AppState; k: int): bool =
  ## Whether what `effectiveFor` last made for `panels[k]` is still what that gather would
  ## give now.
  let (i, traces) = state.shownTraces(k)
  let id = int(state.panels[k].id)
  i >= 0 and id in state.effective and state.effective[id].valid and
    state.effective[id].key == state.effectiveKey(i, traces)

func cachedEffective*(state: AppState; k: int): lent EffectiveEdits =
  ## What `effectiveFor` last made for `panels[k]` when it is still what that gather would
  ## give now; else none. The screen asks this every frame and makes nothing.
  if state.effectiveOnHand(k):
    return state.effective[int(state.panels[k].id)].data
  state.noEffective

type ShownWordsKey* = object
  ## What the words said of a panel's traces are made from (`shownWordsKey`): two keys are
  ## equal while those words hold.
  shownGen: uint64
  traces, ruled: int
  made: array[7, int]

func shownWordsKey*(state: AppState; p: Panel): ShownWordsKey =
  ## What the words said of the traces `p` shows are made from (`ownLine`, `reverseLine`,
  ## `shiftLine`, `shownKinds`), for a window that keeps them: the traces in their order, how
  ## many the reader laid out, the rules' edits on hand and `effectiveKey`. Walks no trace.
  result.shownGen = p.shownGen
  result.traces = p.layout.traces
  let pk = state.findPanel(p.id)
  if pk >= 0:
    let (i, traces) = state.shownTraces(pk)
    if i >= 0:
      result.ruled = state.cachedEffective(pk).ruled.len
      result.made = state.effectiveKey(i, traces)

func templateTraces*(state: AppState; k: int): (bool, seq[int], int) =
  ## What the template of the record `panels[k]` shows says of its traces, when its check
  ## (`recordQc`) is of that record as it is now and found the traces' stations: whether it
  ## is known, the file's traces the template does not list (ascending), and how many seismic
  ## traces the record holds.
  let (i, traces) = state.shownTraces(k)
  if i < 0: return
  let s = state.sessions[i]
  let q = state.recordQc
  if q.job == NoJob and q.key.file == s.id and q.key.keys == s.keysRevision and
      q.key.gather == state.panels[k].layers[0].source.gather and q.onStations and
      q.hits[mfUnlisted].state == fsDone:
    result[0] = true
    for t in q.hits[mfUnlisted].traces: result[1].add t - s.base
    result[1].sort()
    result[2] = traces.len - (if q.hits[mfAuxiliary].state == fsDone: q.hits[mfAuxiliary].traces.len
      else: 0)

func killedInTraces*(state: AppState; i: int; traces: Slice[int]): seq[int] =
  ## The traces of `traces` (file indices of `sessions[i]`) killed by the file's own edit or
  ## by a project rule (`tracerules`), ascending: what everything that leaves killed traces
  ## out asks.
  let s = state.sessions[i]
  if s.filePtr == nil: state.editsAt(s.path).listIn(teKilled, traces)
  else: state.traceRules.killedIn(s.filePtr[], state.editsAt(s.path), traces)

func shownKilled*(state: AppState; k, i: int; traces: Slice[int]): seq[int] =
  ## `killedInTraces` of `traces` of `sessions[i]`, taken from the effective edits `panels[k]`
  ## keeps when it shows that gather and they are on hand (no walk of the keys every frame);
  ## else, or with no panel (`k` -1), made.
  if k >= 0 and state.traceRules.len > 0 and state.shownTraces(k) == (i, traces) and
      state.effectiveOnHand(k):
    return state.cachedEffective(k).killed
  state.killedInTraces(i, traces)

func hiddenOf*(state: AppState; k: int; path: string; traces: Slice[int]): seq[int] =
  ## The traces of `traces` (the gather `panels[k]` shows, of the file at `path`) its reader
  ## leaves out, ascending: the killed ones when they are hidden (a setting), and, with the
  ## filter's `templateOnly` and a template known for the record, those the template does
  ## not list.
  if state.settings.hideKilled:
    let i = state.shownTraces(k)[0]
    result = if i >= 0: state.shownKilled(k, i, traces)
             else: state.editsAt(path).listIn(teKilled, traces)
  if state.panels[k].layers.len > 0 and state.panels[k].layers[0].filter.templateOnly:
    let (known, unlisted, _) = state.templateTraces(k)
    if known:
      if result.len == 0: result = unlisted
      else:
        result.add unlisted
        result.sort()
        result = result.deduplicate(isSorted = true)

func traceKilled*(state: AppState; i, t: int): bool =
  ## Whether trace `t` of `sessions[i]` is killed by the file's own edit or by a rule.
  let s = state.sessions[i]
  state.editsAt(s.path).has(teKilled, t) or
    (s.filePtr != nil and state.traceRules.ruleHolds(s.filePtr[], t, rkKilled))

func reversedOwnOrRule*(state: AppState; s: Session; t: int): bool =
  ## Whether trace `t` of `s` is reversed by the file's own edit or by a project rule (not
  ## counting reverse-all): the pilot's own reversal a correlation applies.
  state.editsAt(s.path).has(teReversed, t) or
    (s.filePtr != nil and state.traceRules.ruleHolds(s.filePtr[], t, rkReversed))

func recordingFacts*(state: AppState): RecordingFacts {.inline.} =
  ## What the shown file is as a recording, once `watchRecording` has had it
  ## read; not `ready` before that.
  if state.recHave: state.recFacts.applied(state.treatInForce(state.recPath))
  else: RecordingFacts()

func ruleEditsOf*(state: AppState; i, t: int): set[TraceEdit] =
  ## The edits a project rule holds for trace `t` of `sessions[i]` (none for an auxiliary
  ## trace, a file that is not open, or no rules).
  if state.traceRules.len == 0 or i < 0: return
  let f = state.sessions[i].filePtr
  if f == nil or not f[].hasKeys or t notin 0 ..< f[].len or not isSeismic(f[].index, t): return
  let m = state.traceRules.markOf(f[].index.keys[t]) # (the index's keys, in memory)
  if rkReversed in m.kinds: result.incl teReversed
  if rkKilled in m.kinds: result.incl teKilled
  if rkExcluded in m.kinds: result.incl teExcluded

func traceFileEdits*(state: AppState; trace: int): set[TraceEdit] =
  ## The edits of survey-wide trace `trace` that its file's own list holds, rules left out:
  ## what a click on the trace's menu gives or takes away; none for a trace no open file has.
  let i = state.findTrace(trace)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    result = state.edits[state.keyOf(state.sessions[i].path)].editsOf(
      trace - state.sessions[i].base)

func traceEdits*(state: AppState; trace: int): set[TraceEdit] =
  ## The edits of survey-wide trace `trace` now, the file's own and the project's rules'
  ## (`ruleEditsOf`): what the picture shows; none for a trace no open file has.
  result = state.traceFileEdits(trace)
  let i = state.findTrace(trace)
  if i >= 0: result = result + state.ruleEditsOf(i, trace - state.sessions[i].base)

proc editsRevision*(state: AppState): int =
  ## Changes whenever what `editsAt` gives for any path may have changed: a file's edits shown
  ## (`FileEdits.revision`), or an entry moved to another path or dropped. The UI thread's.
  state.editsMoved + shownChangesHere()

type
  EditsSnapshot* = object
    ## A copy of the per-file edits, for a worker.
    byKey*: Table[string, FileEdits] ## the file edits keyed by the file's disk path (`keyOf`)
    alias*: Table[string, string]    ## maps an alternate opened path to its edits key

proc editsSnapshot*(state: AppState): EditsSnapshot =
  ## Copies the edits and their path aliases. The UI thread takes this
  ## before a job is submitted; the worker must not read `AppState`.
  result.byKey = state.edits
  result.alias = state.editKey

func ownAt*(state: AppState; path: string; trace: int): tuple[has: bool; filter: OwnFilter] =
  ## The own filter of file-index `trace` at `path`; none when the file has none.
  if state.keyOf(path) in state.edits:
    result = state.edits[state.keyOf(path)].ownOf(trace)

type StoredOwn = tuple[has: bool; filter: OwnFilter]

func mayPlaceOwn(rules: TraceRules; e: FileEdits; trace: int; hasOwn: bool): bool {.inline.} =
  trace >= 0 and (hasOwn or rules.len > 0 or e.has(teExcluded, trace))

proc placeOwn(rules: TraceRules; s: Session; e: FileEdits; trace: int;
    stored: StoredOwn): StoredOwn =
  result = stored
  let file = s.filePtr
  if file[].isOpen:
    result = rules.effectiveEdits(file[], e, trace..trace).ownFilterAt(trace)

proc shownOwnAt*(rules: TraceRules; s: Session; e: FileEdits; trace: int):
    tuple[has: bool; filter: OwnFilter] =
  ## Gives the own filter of file-index `trace` as the plot places it for session `s`.
  ## A file or project rule exclusion gives "instead", with an empty filter spec when
  ## the trace has no filter of its own. A rule can supply a missing filter. With the
  ## file closed, only the stored filter and its stored placement are returned.
  result = e.ownOf(trace)
  if mayPlaceOwn(rules, e, trace, result.has):
    result = placeOwn(rules, s, e, trace, result)

proc shownOwnAt*(state: AppState; path: string; trace: int):
    tuple[has: bool; filter: OwnFilter] =
  ## Gives the own filter for file-index `trace` at `path`, with the placement the plot
  ## uses. A file or project rule exclusion gives "instead", with an empty filter spec
  ## when the trace has no filter of its own. A rule can supply a missing filter. If
  ## the path has no open file, only the stored filter and its stored placement are returned.
  let e {.cursor.} = state.editsAt(path)
  let rules = state.traceRules
  result = e.ownOf(trace)
  if mayPlaceOwn(rules, e, trace, result.has):
    for s in state.sessions:
      if s.path == path:
        result = placeOwn(rules, s, e, trace, result)
        break

func shiftLine*(state: AppState; p: Panel): string =
  ## What the plot says of the time shifts of the traces it shows, in the
  ## place it names an own filter: "Trace 12: shifted +8 ms", or how many.
  ## "" when none is shifted.
  if p.layers.len == 0 or not p.laidOut or p.shown.len == 0: return ""
  let i = state.findSession(p.layers[0].source.file)
  if i < 0: return ""
  let e = state.editsAt(state.sessions[i].path)
  var ms = newSeq[float64](p.shown.len)
  for k, t in p.shown:
    ms[k] = e.shiftOf(t)
  shiftNote(p.shown[0], ms)

func traceIsSeismic*(state: AppState; id: int): bool =
  ## Whether survey-wide trace `id` is seismic data. An auxiliary trace, or
  ## one whose file is not open, is not.
  let i = state.findTrace(id)
  if i < 0: return false
  let s = state.sessions[i]
  let local = id - s.base
  let f = s.filePtr
  f != nil and local in 0 ..< f[].len and isSeismic(f[].index, local)

func seismicIds*(state: AppState; ids: openArray[int]): seq[int] =
  ## The seismic traces of `ids` (survey-wide). An auxiliary trace is left out.
  for id in ids:
    if state.traceIsSeismic(id): result.add id

func shownShift*(state: AppState; id: int): float64 =
  ## The time shift of survey-wide trace `id`, in milliseconds; 0 for none.
  let i = state.findTrace(id)
  if i < 0: return 0.0
  let s = state.sessions[i]
  state.editsAt(s.path).shiftOf(id - s.base)

func firstAux*(state: AppState; file: int): int =
  ## The file index of the first auxiliary trace of `sessions[file]`, or -1.
  if file < 0 or file > state.sessions.high: return -1
  let s = state.sessions[file]
  let f = s.filePtr
  if f == nil: return -1
  for t in 0 ..< f[].len:
    if not isSeismic(f[].index, t): return t
  -1

proc ownChangesSamples*(state: AppState; w: SpectrumWindow): bool =
  ## Whether a trace `w` shows has its own frequency filter or bypasses the plot's filters.
  for t in w.traces:
    let i = state.findTrace(t)
    if i >= 0:
      let s = state.sessions[i]
      let (has, f) = state.shownOwnAt(s.path, t - s.base)
      if has and f.changesSamples: return true
  false

func hasEditAt*(state: AppState; path: string; trace: int; edit: TraceEdit): bool =
  ## Whether file-index `trace` at `path` has edit `edit`.
  state.keyOf(path) in state.edits and state.edits[state.keyOf(path)].has(edit, trace)

func editsOf*(state: AppState; panelIndex: int): lent FileEdits =
  ## The edits of the file `panels[panelIndex]` shows; none when it shows
  ## none or the file has none. Not a copy: the screen asks every frame, so
  ## pass it on rather than keep it in a `let`, which copies.
  # Not an `if` expression: Nim 2.4.2 copies its branch into a temporary
  # and returns a view of that, freed on return.
  let i = state.shownFile(panelIndex)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    return state.edits[state.keyOf(state.sessions[i].path)]
  state.noEdits

func compareOnGather*(state: AppState; panelIndex: int): bool =
  ## Whether a trace of the gather the panel shows fed a filled slot.
  let (i, traces) = state.shownTraces(panelIndex)
  if i < 0: return false
  let path = state.sessions[i].path
  template hit(slot: CompareSlot): bool =
    slot.filled and slot.path == path and slot.trace >= 1 and (slot.trace - 1) in traces
  hit(state.compare.compareA) or hit(state.compare.compareB)

func keptEffectives*(state: AppState): int {.inline.} =
  ## How many panels' effective edits are kept (a test's hook).
  state.effective.len

proc ownLine*(state: AppState; p: Panel): string =
  ## What the plot says of the own filters of the traces it shows, in the
  ## place it names its filters: "Trace 12: own filter, band-pass 10-60 Hz",
  ## or "N traces have their own filter". "" when none change the samples.
  if p.layers.len == 0 or not p.laidOut or p.shown.len == 0: return ""
  let i = state.findSession(p.layers[0].source.file)
  if i < 0: return ""
  let pk = state.findPanel(p.id)
  if pk < 0: return ""
  let e = addr state.editsAt(state.sessions[i].path) # (no copy of the edits)
  let eff = addr state.cachedEffective(pk) # (a rule's, cached; no copy)
  var own = newSeq[OwnFilter](p.shown.len)
  for k, t in p.shown:
    var (has, f) = e[].ownOf(t)
    if eff[].ruled.len > 0 and eff[].markAt(t).isSome: (has, f) = eff[].ownFilterAt(t)
    if has: own[k] = f
  ownShownWords(p.shown[0], own)

func gatherEdited*(state: AppState; panelIndex: int): bool =
  ## Whether a trace of the gather `panels[panelIndex]` shows has an edit,
  ## shown or kept (an edit an agent hid for the session): then the display
  ## header has a row for them.
  let (i, traces) = state.shownTraces(panelIndex)
  i >= 0 and ((state.keyOf(state.sessions[i].path) in state.edits and
    (state.edits[state.keyOf(state.sessions[i].path)].anyIn(traces) or
    state.edits[state.keyOf(state.sessions[i].path)].anyKeptIn(traces))) or
    state.cachedEffective(panelIndex).ruled.len > 0) # (a project rule edits one)

func traceReversed*(state: AppState; s: Session; t: int): bool =
  ## Whether trace `t` of `s` is reversed as the plot shows it: `reversedOwnOrRule`
  ## against reverse-all (`effectivelyReversed`'s rule).
  state.reversedOwnOrRule(s, t) != state.editsAt(s.path).allReversed

func pickMarksStore*(state: AppState): StoreId =
  ## Identifies the project store eligible to lend cached pick marks.
  if state.recordsState in {ssReady, ssReadOnly} and state.project.dir.len > 0 and
      state.recordsPath != state.userRecordsPath and state.recordsPath == state.recordsWanted:
    result = state.recordsStore

type PickReadTarget* = object
  ## The cache key or reason why a panel has no pick marks to read.
  gather*: Session    ## The receiver gather, if the panel shows one.
  content*: ContentId ## The stored content of a regular file.
  whyNot*: string     ## Why no cache key is available, or empty when it is.

func pickReadTarget*(state: AppState; panel: int; store: StoreId): PickReadTarget =
  ## Resolves the shown panel to its cached pick marks without reading its store.
  if panel < 0:
    return PickReadTarget(whyNot: "there is no such panel")
  let i = state.shownFile(panel)
  if i < 0:
    return PickReadTarget(whyNot: "no record is shown")
  if not state.panels[panel].layers[0].display.firstBreaks:
    return PickReadTarget(whyNot: "the first-break overlay is off")
  let file = state.sessions[i]
  if file.derived and not file.gathered:
    return PickReadTarget(whyNot: "stored marks are read on a record as recorded")
  if store == NoStore:
    return PickReadTarget(whyNot: "the project's records database is not available")
  if file.gathered: return PickReadTarget(gather: file)
  let r = state.rememberedAt(file.path)
  if r < 0 or state.remembered[r].state != rsConfirmed or state.remembered[r].verifying:
    return PickReadTarget(whyNot: "the shown file has no confirmed content")
  result = PickReadTarget(content: state.remembered[r].content)

proc shownPickRows*(state: AppState; panel: int): lent seq[PickMark] =
  ## Borrow the shown record or gather's marks in trace order. Empty with the overlay
  ## off or until a read completes. The plot and strip share the same snapshot.
  let store = state.pickMarksStore()
  let target = state.pickReadTarget(panel, store)
  if not target.gather.isNil:
    result = state.verdicts.gatherRows(target.gather.id)
  else:
    result = state.verdicts.markRows(store, target.content)
