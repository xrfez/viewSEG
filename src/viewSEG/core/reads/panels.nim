## The accessors a window reads the application state through: panels, sessions,
## the project, the shot table and the survey geometry. Writers stay in `core/state`.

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

# --------------------------------------------------------------- reading --

func log*(state: AppState): lent MessageLog {.inline.} =
  ## The message log.
  state.log

func selection*(state: AppState): lent Selection {.inline.} =
  ## The trace under the cursor, the selected traces, the gather on show.
  state.selection

func jobCounts*(state: AppState): lent JobCountsState {.inline.} =
  ## The job counts' shared preview and its readers.
  state.jobCounts

func folderRun*(state: AppState; report: FolderReport): lent FolderRun {.inline.} =
  ## The latest run of a folder report (`core/reportrun`).
  state.reportRuns.run(report)

func compareA*(state: AppState): lent CompareSlot {.inline.} =
  ## Compare slot A. Its copy does not follow the plot or the file.
  state.compare.compareA

func compareB*(state: AppState): lent CompareSlot {.inline.} =
  ## Compare slot B.
  state.compare.compareB

func compareOptions*(state: AppState): lent CompareOptions {.inline.} =
  ## How the compare window aligns B and what it draws.
  state.compare.compareOptions

func comparePicture*(state: AppState): lent ComparePicture {.inline.} =
  ## The curves and the table of the two slots, as last worked out.
  state.compare.comparePicture

func compareOpen*(state: AppState): bool {.inline.} =
  ## Whether the compare window is open.
  state.compare.compareOpen

func compareRevision*(state: AppState): int {.inline.} =
  ## Bumps when a new picture arrives. The one on screen stays until then.
  state.compare.compareRevision

func compareChip*(state: AppState; which: CompareWhich): string =
  ## The chip of slot `which`: file, trace, time window, and B's alignment.
  let align = if which == cwB: state.compare.comparePicture.alignNote else: ""
  chipText(if which == cwB: state.compare.compareB else: state.compare.compareA, which, align)

func compareLetters*(state: AppState; path: string; trace: int): string =
  ## "A", "B" or "AB" when a filled slot was fed by file-index `trace`
  ## (from 0) of `path`; "" otherwise.
  if path.len == 0: return ""
  if state.compare.compareA.filled and state.compare.compareA.path == path and
      state.compare.compareA.trace == trace + 1:
    result.add "A"
  if state.compare.compareB.filled and state.compare.compareB.path == path and
      state.compare.compareB.trace == trace + 1:
    result.add "B"

func compareBadge*(state: AppState; path: string): string =
  ## "A", "B" or "AB" when a filled slot was fed by the file at `path`.
  if path.len == 0: return ""
  if state.compare.compareA.filled and state.compare.compareA.path == path: result.add "A"
  if state.compare.compareB.filled and state.compare.compareB.path == path: result.add "B"

func compareWaiting*(state: AppState): bool {.inline.} =
  ## Whether a slot is still being copied.
  state.compare.compareA.waiting or state.compare.compareB.waiting

func spectra*(state: AppState): lent seq[SpectrumWindow] {.inline.} =
  ## The spectrum windows: the live panel first (id 0), then the FFT
  ## windows in the order opened.
  state.spectra

func findSpectrum*(state: AppState; id: int): int =
  ## The index in `spectra` of window `id`; -1 when there is none.
  for i, w in state.spectra:
    if w.id == id: return i
  -1

proc spectrumSamplesHeld*(state: AppState): int =
  ## The samples of traces the spectrum reader keeps at hand (none once no
  ## spectrum window needs them).
  state.spectrumReader.held

func spectraWaiting*(state: AppState): bool =
  ## Whether a spectrum window waits for its spectrum.
  for w in state.spectra:
    if w.waiting: return true
  false

func cachedTraceColumns*(state: AppState): int =
  ## Whole columns the trace table still holds, plus its order and catalogue.
  if state.inspector.isNil: 0 else: state.inspector.cachedColumns

func inspection*(state: AppState): lent Inspection {.inline.} =
  ## What the Headers window shows of the files' bytes: the traces its Trace
  ## tab is about, and the newest answer of its reader.
  state.inspect

func hoverNote*(state: AppState): lent string {.inline.} =
  ## Why the hover lights nothing up in the other view, in plain words, for
  ## the status bar: a trace with no place on the map, a point no trace of
  ## the open files was recorded at, a point whose traces are in other
  ## records. "" when the hover lights up what it should, or there is none.
  state.hoverNote

func tilesTaken*(state: AppState): int {.inline.} =
  ## How many tiles the panels have taken in since the start: each is a read
  ## (for tests: a hover reads nothing).
  int(state.nextTile) - 1

func panels*(state: AppState): lent seq[Panel] {.inline.} =
  ## The trace panels, `MainPanel` first.
  state.panels

func auxOpen*(state: AppState): bool {.inline.} =
  ## Whether the Aux window is open (`ckAuxWindow`).
  state.auxOpen

func auxIndex*(state: AppState): int =
  ## The index in `panels` of the Aux window's panel; -1 while it was never opened.
  result = -1
  for i, p in state.panels:
    if p.role == prAux: return i

func sessions*(state: AppState): lent seq[Session] {.inline.} =
  ## The open files, in the order they were opened.
  state.sessions

func jobs*(state: AppState): lent Jobs {.inline.} =
  ## The jobs, for the Jobs window and the status bar (`list`, `info`).
  state.jobs

func fileList*(state: AppState): lent FileList {.inline.} =
  ## The file list: the files of the folder (or the files) listed last, and
  ## the one the main panel shows.
  state.files

func survey*(state: AppState): lent Survey {.inline.} =
  ## The survey: the survey files loaded and the open files' positions.
  state.survey.layers

func map*(state: AppState): lent MapState {.inline.} =
  ## The map's view, the views before it and its hidden layers.
  state.map

func surveyLoading*(state: AppState; path: string): bool =
  ## Whether survey file `path` (canonical) is being loaded, or opened by a
  ## job that may find it one.
  state.survey.loading.anyIt(it.session == NoSession and it.path == path) or
    state.opening.anyIt(it.path == path and not it.unwanted)

func notices*(state: AppState): lent seq[Notice] {.inline.} =
  ## The newest notices, oldest first: what background jobs had to say
  ## when they ended. Each has its own `serial`.
  state.notices

func project*(state: AppState): lent ProjectState {.inline.} =
  ## The project open; `dir` "" for none.
  state.project

func surveyMissingGrids*(state: AppState): lent seq[MissingGrid] {.inline.} =
  ## The grids reported missing when the project's kept survey files were placed or joined.
  ## An import's list takes effect when the project copy succeeds.
  state.project.surveyGrids.missing

func projectSurvey*(state: AppState): ptr SurveyGeometry =
  ## The project's survey as its joins read it, or nil when the project has
  ## none that can be matched (no project, none made yet, or it failed to be
  ## restored). The state keeps it alive; a job that reads it must end first
  ## when the project closes.
  if state.project.dir.len > 0 and state.project.doc.hasSurvey and
      state.project.survey != srFailed and not state.project.geometry.isNil:
    cast[ptr SurveyGeometry](state.project.geometry)
  else: nil

func projectSurveyLoading*(state: AppState): bool =
  ## Whether the project has a survey that is not ready to be joined yet.
  state.project.dir.len > 0 and state.project.doc.hasSurvey and
    state.project.survey != srFailed and state.project.geometry.isNil

func projectTableOnly*(state: AppState): bool =
  ## Whether the project's survey is CSV tables only, which a file joins with
  ## the table alone (`applyGeometry`), as the session decides it.
  state.project.doc.survey.len > 0 and state.project.doc.survey.allIt(it.kind == jkCsv)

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

proc holdShotCalls*(state: AppState; job: JobId; calls: ShotCallSource) =
  ## Keeps what a shot-table write's worker reads by address (`calls`) until `job`'s work
  ## is back. The write drops its own copy when the job is listed ended, which an
  ## abandoned job is while its worker still reads (`holdGeometry`, `holdRef`).
  state.holdGeometry(job, calls.x)
  state.holdGeometry(job, calls.o)
  state.holdRef(job, calls.join)

proc keepJoin*(state: AppState; joined: RootRef) =
  ## Keeps `joined` (what the trace quality scans join, made from the survey as it is now) for
  ## the next scan, which is given it again (`keptJoin`); let go of when the survey changes.
  state.survey.keepJoin(joined)

func surveyFilesAre*(s: Survey; ids: openArray[int]): bool =
  ## Whether the survey files' layers of `s` are those of `ids`, in order.
  var k = 0
  for i in 0 ..< s.layers.len:
    if s.layers[i].origin == loSurveyFile:
      if k >= ids.len or int(s.layers[i].id) != ids[k]: return false
      inc k
  k == ids.len

func keptJoin*(state: AppState): RootRef {.inline.} =
  ## What `keepJoin` kept; nil for none.
  state.survey.batchSurvey.joined

proc holdSurvey*(state: AppState; job: JobId) =
  ## Keeps the project's survey (the one `projectSurvey` gave when `job` was
  ## submitted, in the same frame) alive until `job` has ended, whatever the
  ## project does meanwhile: a close, a clear, an update or a new import
  ## frees the state's own copy. Released when the job is seen finished or
  ## cancelled, and, for one abandoned, when its work is back.
  state.holdGeometry(job, state.project.geometry)

func amplitudeInEffect*(state: AppState): AmplitudeParams =
  ## The amplitude limits a reader uses: the project's when one is open and that
  ## part was set, else the library's.
  amplitudeOf(state.inProject, state.project.doc.qcLimits)

func noiseInEffect*(state: AppState): NoiseSettings =
  ## The noise exclusion a reader uses: the project's when one is open and that
  ## part was set, else the settings as they are now.
  noiseOf(state.inProject, state.project.doc.qcLimits, state.settings.noise)

func positionToleranceSetting*(state: AppState): float64 =
  ## The position-tolerance setting a reader uses: the project's when one is open
  ## and that part was set, else the settings'. 0 is the filter's built-in default.
  toleranceOf(state.inProject, state.project.doc.qcLimits, state.settings.map.positionTolerance)

proc databaseBackupLine*(state: AppState): string =
  ## The Project window's one quiet line about the folder's records copy: its date and
  ## time (the file's last change, in local time) or "none". "" with no project. It reads
  ## the look the disk thread posted and does not stat the file.
  if not state.inProject: return ""
  result = "Database backup: " & (case state.folderCopyState
    of "yes": state.folderCopyAt
    of "no": "none"
    of "silent": "not answering"
    else: "checking")

func projectDir*(state: AppState): string {.inline.} =
  ## The open project's folder, or "" when none is open.
  state.project.dir

func shotImportQuestion*(state: AppState): ShotQuestion {.inline.} =
  ## The open question of a shot-log import (Remove, Keep or Cancel); `asked` 0 for none.
  state.shotImport.question

func shotImportMapping*(state: AppState): MapOffer {.inline.} =
  ## The column map open for a menu import, before any plan or write. `open` false for none.
  state.shotImport.mapping

func shotTableListed*(state: AppState): bool =
  ## Whether the shot table has shots: what the grid, the map, slicing, follow and the
  ## reports read, and the one place a cell edit is written.
  let table = state.shotTable.view
  table != nil and table.view.rows.len > 0

func shotLogsRevision*(state: AppState): int {.inline.} =
  ## Bumps when the shot table's view changes or goes.
  state.shotLogsRev

proc sameDisk*(s: Session; path: string): bool {.inline.} =
  ## Whether `s` is the file at `path`. Does not build a new path string.
  if s.origin.len > 0: s.origin == path else: s.path == path

proc followStamp*(state: AppState): tuple[hover, hoverSession, hoverKeys, chosenSession,
    chosenKeys, filesRev, sessions: int] {.raises: [].} =
  ## The hover, the chosen file and the revisions a shot follow compares, so a change of
  ## any of them is seen.
  result.hover = state.selection.hover
  result.hoverSession = -1
  result.chosenSession = -1
  if result.hover >= 0:
    let i = state.findTrace(result.hover)
    if i >= 0:
      result.hoverSession = int(state.sessions[i].id)
      result.hoverKeys = state.sessions[i].keysRevision
  if state.files.chosen.len > 0:
    for i in 0 ..< state.sessions.len:
      let hit = sameDisk(state.sessions[i], state.files.chosen)
      if hit:
        result.chosenSession = int(state.sessions[i].id)
        result.chosenKeys = state.sessions[i].keysRevision
        break
  result.filesRev = state.fileList.revision
  result.sessions = state.sessions.len

proc pointerQuery*(state: AppState; trace: int; q: var ShotQuery): bool =
  ## Trace `trace`, when it is a trace of an open seismic file.
  if trace < 0: return false
  let i = state.findTrace(trace)
  if i < 0: return false
  let s = state.sessions[i]
  if s.isSignature: return false
  q = traceQuery(s.file, trace - s.base)
  true

proc signatureQueryOf*(state: AppState; q: var ShotQuery): bool =
  ## The selected signature, from the open session when it has one, else the list.
  let chosen = state.files.chosen
  if chosen.len == 0: return false
  for s in state.sessions:
    if s.isSignature and sameDisk(s, chosen):
      let facts = s.signature
      q = signatureQuery(facts.info, facts.pairTriggerNs, facts.pairFileNumber)
      return true
  let at = state.files.find(chosen)
  if at < 0: return false
  let e = state.files.entries[at]
  if e.kind notin SignatureFileKinds: return false
  if e.sweep.triggerNs == 0 and e.sweep.problem.len > 0: return false
  var pairNs = 0'i64
  var pairFile = -1'i64
  if e.kind == fkVib:
    let partner = state.files.pairs.getOrDefault(chosen)
    let p = if partner.len == 0: -1 else: state.files.find(partner)
    if p >= 0:
      pairNs = state.files.entries[p].sweep.triggerNs
      pairFile = state.files.entries[p].sweep.fileNumber
  q = signatureQuery(e.sweep, pairNs, pairFile)
  true

proc fileQueryOf*(state: AppState; q: var ShotQuery): bool =
  ## The selected file's first trace, when that file is open and not a signature.
  let chosen = state.files.chosen
  if chosen.len == 0: return false
  for s in state.sessions:
    if not s.isSignature and s.len > 0 and sameDisk(s, chosen):
      q = traceQuery(s.file, 0)
      return true
  false

proc seismicTrace*(state: AppState; trace: int): bool =
  ## Whether `trace` is a trace of an open seismic file.
  if trace < 0: return false
  let i = state.findTrace(trace)
  if i < 0: return false
  not state.sessions[i].isSignature

func shotTableView*(state: AppState): ref ShotTableView {.inline.} =
  ## The project's shot table as last read (one revision); nil before it is read.
  state.shotTable.view

func shotTableFollow*(state: AppState): bool {.inline.} =
  ## Whether follow keeps the shot table's index (the list the plot is matched to).
  state.follow.indexOf(ShotTableLogId) != nil

func shotTableOnMap*(state: AppState): tuple[layers, points: int] =
  ## Shot-log layers on the map, and the points of the table's own layer (0 when it
  ## is not there). One list means `layers` is 1 and `points` is that layer's.
  state.survey.shotTableOnMap

func shotLayout*(state: AppState): ShotLayout =
  ## How the shot table's grid is laid out: as the project keeps it, or as set for this run.
  state.shotTable.gridLayout(if state.inProject: state.project.doc.shotLayout
    else: ShotLayout())

func shotLogReading*(state: AppState): bool =
  ## An import is being read and has not reached the shot table yet.
  for w in state.shotWork:
    if w.job != NoJob: return true
  false

proc tableMap*(state: AppState): ShotLogMap =
  ## The shot-log column map last saved in the open project, or `initShotLogMap()` when
  ## none is open or none was saved.
  if state.inProject and state.project.doc.lastShotMap.isSome:
    state.project.doc.lastShotMap.get.map
  else: initShotLogMap()

proc shotTableMap*(state: AppState): ShotLogMap =
  ## How the shot table's grid reads its columns: column `k` is catalogue column `k`
  ## (`catalogueMap`); an empty map before the table is read.
  let table = state.shotTable.view
  if table == nil: initShotLogMap() else: table[].catalogueMap(state.tableMap)

proc shotSortStep*(state: AppState; sort: SortBuild; batch: int): bool =
  ## Reads `batch` more rows of the shot table into `sort`, by its own columns
  ## (`shotTableMap`); true once it is done, or when there is no table.
  if state.shotTable.view == nil: return true
  sort.advanceTableSort(state.shotTable.view, state.shotTableMap, batch)

func projectOpening*(state: AppState): string =
  ## The project folder being checked, opened or made. "" for none.
  if state.project.job != NoJob: state.project.jobDir else: ""

func joins*(state: AppState): lent seq[Joined] {.inline.} =
  ## The open files joined with survey files, and how.
  joins(state.survey)

func joinedOf*(state: AppState; session: SessionId): int =
  ## The index in `joins` of open file `session`'s join; -1 when it is not
  ## joined.
  for i in 0 ..< state.survey.joins.len:
    if state.survey.joins[i].session == session: return i
  -1

func geometryUnitsOf*(state: AppState; i: int): GeometryUnits =
  ## Whether the offsets and the coordinates of open file `sessions[i]` are lengths of one
  ## unit, so its geometry can be checked (`core/geometryqc`): the units its join confirmed
  ## (the survey's when the join replaced the coordinates and the offsets with them),
  ## else those its headers give (as an analysis reads them). The offsets keep their own
  ## unit, the header's measurement system, unless the join replaced them.
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  if joined >= 0 and state.survey.joins[joined].units.file != suNotGiven:
    template units: untyped = state.survey.joins[joined].units
    if state.survey.joins[joined].plan.replace:
      let u = if units.survey in {suMetres, suFeet, suUsFeet}: units.survey else: units.file
      geometryUnits(u, u)
    else: geometryUnits(units.file, offsetUnitOf(s.crs))
  else: geometryUnits(headerUnitOf(s.crs), offsetUnitOf(s.crs))

func offsetUnitInForce*(state: AppState; i: int): SurveyUnit =
  ## The unit of the offsets of open file `sessions[i]` as its keys hold them: the file's own
  ## (its header's measurement system), or the survey's (else the import's) when the join
  ## replaced the offsets with ones from the survey's positions.
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  if joined >= 0 and state.survey.joins[joined].units.file != suNotGiven and
      state.survey.joins[joined].plan.replace:
    template units: untyped = state.survey.joins[joined].units
    result = if units.survey in {suMetres, suFeet, suUsFeet}: units.survey else: units.file
  else: result = offsetUnitOf(s.crs)

func stationsOf*(state: AppState; i: int): ref SurveyGeometry =
  ## The stations open file `sessions[i]` is joined with: its join's, else the project's
  ## survey; nil when none.
  let joined = state.joinedOf(state.sessions[i].id)
  if joined >= 0 and not state.survey.joins[joined].geometry.isNil:
    state.survey.joins[joined].geometry
  elif joined >= 0 or state.project.dir.len > 0: state.project.geometry
  else: nil

func ownHeadersAt*(state: AppState; session: SessionId; traces: Slice[int]): int =
  ## Where the own header positions of record `traces` of open file `session` are kept in
  ## `ownHeaders`, read with the vendor maps in force; -1 when nowhere.
  result = -1
  for k, e in state.ownHeaders:
    if e.session == session and e.traces == traces and e.own.vendors == state.vendor.gen:
      return k

func bytesOf*(own: OwnHeaders): int =
  ## The bytes `own`'s rows occupy.
  own.rows.len * sizeof(OwnHeader)

func spreads*(state: AppState): lent Spreads {.inline.} =
  ## The relation records made for the map's planned spreads, and what was
  ## made in words (`core/spread`).
  state.spreads

func shots*(state: AppState): lent ShotIndex {.inline.} =
  ## The shots of the folder listed: each listed file's records, matched to
  ## the survey files' sources (`core/shots`).
  state.shots

func recordQc*(state: AppState): lent RecordQc {.inline.} =
  ## What the map's filters found in the record shown, as its job read it
  ## (`core/recordqc`); `filterHits` gives every filter.
  state.recordQc

func firstBreaks*(state: AppState): lent seq[FirstBreaks] {.inline.} =
  ## The first-break overlay's results (`core/firstbreaks`), oldest first.
  state.breaks

func breaksOn*(state: AppState; id: PanelId): bool =
  ## Whether panel `id` has the first-break overlay on.
  for p in state.panels:
    if p.id == id: return p.layers.len > 0 and p.layers[0].display.firstBreaks

func panelGuide*(state: AppState; k: int): BreakModel =
  ## The model the picks of record panel `panels[k]`'s overlay are to be guided by: its given
  ## model, or `BreakModel()` (the record's fit).
  let m = state.panels[k].layers[0].display.breakModel.bounded
  if m.given: m else: BreakModel()

func guidedIndex*(state: AppState; k: int): tuple[exact, other: int] =
  ## The results in `firstBreaks` of the record panel `panels[k]` shows: the newest of its own
  ## guide (`exact`) and the newest done one of another (`other`); -1 for none.
  result = (-1, -1)
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return
  let src = state.panels[k].layers[0].source
  if src.kind != lsRecord: return
  let guide = state.panelGuide(k)
  let pick = state.panels[k].layers[0].display.breakPickOn
  for i in countdown(state.breaks.high, 0):
    template b: untyped = state.breaks[i]
    if b.key.file == src.file and b.key.gather == src.gather and b.key.pick == pick:
      if b.key.guide == guide:
        if result.exact < 0: result.exact = i
      elif b.state == bkDone and result.other < 0: result.other = i
