## What file memory shows of the application state: the records database, the
## reference archive, treats and the folder copy. Writers stay in `core/state`.

import std/importutils
import std/[algorithm, hashes, math, monotimes, options, os, sequtils, sets, strutils, tables,
  times]
from std/unicode import runeSubStr, cmpRunesIgnoreCase
import parseSEG
from processSEG/core/types import sameInterval
from processSEG/core/workspace import Workspace, initWorkspace
from processSEG/qc/amplitude import AmplitudeParams
from processSEG/pipeline import Pipeline, items, initPipeline
from ../cutfile import readProblem
from ../processing import changesSamples, ownShownWords, reverseShownWords
from ../editmarks import shiftNote
from ../shotfollow import ShotQuery, ShotMatch
import ../pathlist, ../signatures, ../sweeppairs, ../nif
import ../agentlevels, ../analysis, ../analysisreader, ../breaknorm, ../closer, ../compare,
    ../comparejobs, ../components,
  ../correlatejobs,
  ../coordreport, ../crsdef, ../crsrows,
  ../correlateread, ../cutgather, ../cutgatherjobs, ../diskio,
  ../edits, ../filejobs,
  ../filelist, ../filememory, ../filesystem, ../firstbreakjobs, ../firstbreaks, ../identity,
      ../inbox, ../inspector, ../jobs, ../join, ../joinedsurvey, ../layouts, ../leapfile, ../log,
  ../mapstate, ../memoryjobs, ../panels, ../persist, ../pick, ../project, ../projectjobs,
      ../projectnif, ../qclimits,
    ../receivergather,
    ../outputbinary, ../outputnames, ../outputtext, ../reader,
  ../recordingkind, ../recordqc, ../referencejobs, ../references, ../selection, ../session,
      ../settings, ../shotfollowtarget, ../shotlayout, ../shotlog, ../shotsort,
  ../ofile, ../jobsurvey, ../shotlogjobs, ../shotlogstore, ../shotlogsps, ../shotselect,
      ../shotselectjobs, ../shotspsjobs,
  ../shots, ../spectra,
  ../spectrumreader, ../spread, ../stationindex, ../stationmoves, ../stationzoom, ../survey,
      ../surveycrs, ../surveyjobs, ../threads,
      ../tiles, ../traceids, ../tracerules,
      ../vendorfieldjobs,
  ../traceorder, ../treatas, ../underlays, ../underlaystate, ../underlaywork, ../vendorfieldlist,
      ../vendorjobs,
  ../vendormaps, ../vibjudge, ../vibprofile, ../watch, ../windowbook, ../zoom
import ../records/[jobcountread, jobqueries, schema, storeprotocol, storethread, travelnames]
import ../records/storeprotocol
import ../records/queries except JoinOutcome
from ../writeest import sizeWords
import ../command
import ../app/agentoptions
import ../app/browsedrop
import ../app/comparestate
import ../app/leaveask
import ../app/jobcountsstate
import ../app/reportruns
import ../app/shotcalls
import ../app/shottable
import ../app/defaultproject
import ../app/messagefile
import ../app/crsstate
import ../app/jobcountpoll
import ../app/jobcounttabs
import ../app/mapcounts
import ../app/mapfold
import ../app/[gathersources, gatheredits]
import ../app/[joinreports, listsync, projectdbs, recordspage, surveycount, surveygrids,
  surveywork]
import ../app/refindexask
import ../app/relaunch
import ../app/shotimport
import ../app/surveystate
import ../appstate

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(VendorState)
privateAccess(Pending)
privateAccess(Reopen)
privateAccess(CorrelateHold)
privateAccess(AutoOPlan)
privateAccess(Asked)
privateAccess(LiveKey)
privateAccess(Remembered)
privateAccess(Bound)
privateAccess(RecWrite)
privateAccess(BreakView)
privateAccess(AroundCache)
privateAccess(BreakFilterFind)
privateAccess(ShotLogWork)
privateAccess(DerivedReceivers)
privateAccess(DerivedEntry)
privateAccess(SaveTrack)
privateAccess(Overlay)
privateAccess(CatalogHold)
privateAccess(KeptStep)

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

func mainReferences*(state: AppState): lent ReferenceIndex {.inline.} =
  ## The program's own reference archive, listed beside a project's.
  state.mainRefs

func chosenReference*(state: AppState): string {.inline.} =
  ## The reference the plots use; "" is none.
  state.chosenRef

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
  ## The status line's sentence when a project was not opened; "" otherwise.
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
  ## Which archive the window shows: the project's name, or the main one.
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

proc syncMapCounts*(state: AppState; by: ColourBy; side, component: int) =
  ## If a station-count copy exists, keeps it in step with Colour by, or notes it closed
  ## when records are off or are the user's. Does not make the copy.
  if state.mapCounts.isNil: return
  if not state.recordsOn or state.recordsPath == state.userRecordsPath:
    state.mapCounts.noteClosed()
  else:
    state.mapCounts.follow(state.records, state.recordsStore, by, side, component)

proc followMapCounts*(state: AppState; by: ColourBy; side, component: int) =
  ## Keeps an existing station copy in step with Colour by. A user database is not read.
  syncMapCounts(state, by, side, component)

proc syncMapFold*(state: AppState; on: bool) =
  ## If a stored-fold copy exists, keeps it in step, or notes it closed when records are
  ## off or are the user's. Does not make the copy.
  if state.mapFold.isNil: return
  if not state.recordsOn or state.recordsPath == state.userRecordsPath:
    state.mapFold.noteClosed()
  else:
    state.mapFold.follow(state.records, state.recordsStore, on)

proc followMapFold*(state: AppState; on: bool) =
  ## Keeps an existing stored-fold copy in step. A user database is not read.
  syncMapFold(state, on)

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

func showTreat*(state: AppState; e: var FileEntry) =
  ## Writes onto `e` the treat shown for its path and the parts of that choice no job uses yet.
  e.treat = state.shownTreat(e.path)
  e.treatPending = state.pendingParts(e.path)

func knownIdentity*(state: AppState; path: string): FileIdentity =
  ## The identity of the file at `path` as this run knows it: an open file's, with the hash of
  ## every byte only when one was taken.
  let i = state.rememberedAt(path)
  if i >= 0 and state.remembered[i].identity.fullKnown: state.remembered[i].identity
  else: FileIdentity()

proc readOnlyProject*(state: AppState): bool =
  ## A project is open and another program has it: nothing is written into
  ## its store (what is remembered is kept in memory for the session).
  state.project.dir.len > 0 and state.project.readOnly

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
