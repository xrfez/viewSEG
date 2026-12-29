## The accessors a window reads the application state through: panels, sessions,
## the project, the shot table and the survey geometry, which gather a trace is
## in, whether a plot keeps the record's template, and the length and offset
## units a survey layer, a break and a station move are shown in. Which
## first-break result a record panel shows, whether that panel's drive is slow,
## the break view those picks are shown as, and the picks as that panel's overlay
## shows them, are read here too, with what a panel, the file list or the Headers window
## waits for that its drive does not answer (`Waiting`), a panel's window title and its
## tiles. Writers stay in `core/state`.

import std/[algorithm, importutils, math, options, sequtils, sets, setutils, strutils, tables, times]
from std/os import extractFilename
import parseSEG
from processSEG/qc/amplitude import AmplitudeParams
from ../shotfollow import ShotQuery
import ../[compare, coordreport, filelist, firstbreaks, inspector, jobs, join,
  log, mapstate, panels, pathlist, project, qclimits, recordqc, selection, session, settings,
  shotfollowtarget, shotlayout, shotlog, shots, spectra, spectrumreader, spread, stationmoves,
  survey, tracerules, watch]
from ../filesystem import fs, now
from ../inbox import UnreadCause
from ../reader import silentFor
from ../tiles import Tile
import ../app/[cmpgathers, comparestate, jobcountsstate, lasttraces, reportruns, shotimport,
  shottable, surveygrids,
  surveystate]
from ../shotselect import ShotRows, rowsAtPoint
import ../appstate

import ../breakmodel
import ../geometryqc
import ../noisearea
import ../filekinds
import ../surveyunit
privateAccess(AppState)
privateAccess(BreakView)
privateAccess(ProjectState)
privateAccess(Pending)
privateAccess(Reopen)
privateAccess(ShotLogWork)

type

  WaitKind* = enum
    ## What does not answer (`waiting`, `listingWait`).
    wkNone = "none"             ## nothing waits
    wkOpening = "opening"       ## the open of the file a panel is to show
    wkReading = "reading"       ## a panel's read of the file it shows
    wkUnreadable = "unreadable" ## the file a panel shows cannot be read now (its drive went away)
    wkListing = "listing"       ## the listing of the folder
    wkWatching = "watching"     ## a look at the folder listed
    wkHeaders = "headers"
      ## the Headers window's read of a file's headers or samples

  Waiting* = object
    ## What the plot, Files window or Headers window waits for when a drive
    ## stops answering.
    kind*: WaitKind ## `wkNone` when nothing waits
    path*: string ## the file or the folder
    silent*: Duration ## how long it has not answered (on `fs.now`)
    job*: JobId = NoJob ## the job Cancel stops (an open, a listing); `NoJob` for none
    why*: string ## wkUnreadable: why, in plain words
    cause*: UnreadCause ## wkUnreadable: a drive that fails, a file cut short, or a stop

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

func lastTracesHere*(state: AppState; k: int): Found =
  ## Where the record `panels[k]` shows has the traces selected last, those the plot shows
  ## in its order, then those it does not show, and which of them the record lacks, as
  ## worked out by `followLast`. Both are empty while a trace the plot shows is selected
  ## or a job has exclusive access to the file's keys.
  state.lastTraces.found(k)

func lastTracesAsked*(state: AppState): int {.inline.} =
  ## Bumped whenever an answer of `lastTracesHere` may have changed.
  state.lastTraces.asked

func lastTracesKept*(state: AppState): int {.inline.} =
  ## How many traces selected last are looked for in the record shown; 0 after Esc.
  state.lastTraces.len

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
  if state.project.dir.len > 0 and state.project.surveyHeld and
      state.project.survey != srFailed and not state.project.geometry.isNil:
    cast[ptr SurveyGeometry](state.project.geometry)
  else: nil

func projectSurveyLoading*(state: AppState): bool =
  ## Whether matching must wait for the project's survey to be restored.
  state.survey.askingHeld or state.project.survey == srLoading or
    (state.project.surveyHeld and state.project.survey != srFailed and state.project.geometry.isNil)

func surveyWait*(state: AppState; gather: string): string =
  ## Why the survey is not ready for a `gather` ("receiver gather", "CMP gather") to be asked
  ## for: it loads, is restored, or is being imported or updated. "" when it is ready.
  result = ""
  if state.project.survey == srKeeping and not state.project.geometry.isNil:
    # a first import, a new project made with the map's survey, or "Update survey" on one
    # already loaded while an import is in progress
    result = "the survey is being imported into the project: ask for the " & gather &
      " again when it is done"
  elif state.projectSurveyLoading or (state.survey.importing and not state.survey.joining.auto) or
      state.project.survey == srKeeping or
      state.survey.loading.anyIt(it.session == NoSession):
    result = "the survey is still loading: ask for the " & gather & " again when it is on the map"

func gatherRuns*(state: AppState): bool =
  ## Whether a receiver or a CMP gather is being collected: one gather job runs at a time.
  state.gatherJob != NoJob or state.cmpGathers.pending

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

func shotGridKeys*(state: AppState): seq[string] =
  ## The column names the Shot log grid uses for its layout.
  if state.shotTableListed: state.shotTableView[].catalogueKeys
  else: @[]

func shotSpsWhy*(state: AppState; hasDestination: bool): string =
  ## Why the SPS export command cannot start, or "" when it can.
  if state.spsJob != NoJob: SpsRunning
  elif not state.shotTableListed: EmptyShotTable
  elif not state.shotTableView[].hasShotPoint: NoSpsRows
  elif not hasDestination: "no file name was given"
  else: ""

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
  ## The results in `firstBreaks` for the record and component selection of `panels[k]`.
  ## Gives the newest of its own guide (`exact`) and the newest done one of another
  ## (`other`), with -1 for a missing result.
  result = (-1, -1)
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return
  let src = state.panels[k].layers[0].source
  if src.kind != lsRecord: return
  let guide = state.panelGuide(k)
  let pick = state.panels[k].layers[0].display.breakPickOn
  let off = state.panels[k].layers[0].filter.components
  for i in countdown(state.breaks.high, 0):
    template b: untyped = state.breaks[i]
    if b.key.file == src.file and b.key.gather == src.gather and b.key.pick == pick and
        b.key.off.toSet == off:
      if b.key.guide == guide:
        if result.exact < 0: result.exact = i
      elif b.state == bkDone and result.other < 0: result.other = i

func surveyMatchable*(state: AppState): bool =
  ## Whether a file can still be matched to the project's survey. Station
  ## moves do not wait for a survey that failed to be restored.
  state.projectSurveyLoading or not state.projectSurvey.isNil

func wantsTemplate*(state: AppState): bool =
  ## Whether a plot leaves out the traces the record's template does not list.
  state.panels.anyIt(it.layers.len > 0 and it.layers[0].filter.templateOnly)

func fileHasAuxiliary*(state: AppState; file: SessionId): bool =
  ## Whether `file` holds an auxiliary trace, from the record list's counts.
  let i = state.findSession(file)
  if i >= 0:
    for r in state.sessions[i].records:
      if r.aux > 0: return true
  false

func auxEmptyText*(state: AppState; k: int): string =
  ## What the Aux window says in place of the plot when that record's auxiliary
  ## traces are not drawn. "" when this is not the Aux window, the layout is not
  ## known, or traces are drawn.
  ## The Aux window keeps only auxiliary traces, and the only other traces it
  ## leaves out are the killed ones when they are hidden. An empty layout of a
  ## record that has auxiliary traces, with killed traces hidden, is every
  ## auxiliary trace killed and hidden. A record with none says it has none.
  result = ""
  if k < 0 or k >= state.panels.len: return
  template p: untyped = state.panels[k]
  if p.role != prAux or not p.laidOut or p.layers.len == 0 or p.layout.traces > 0:
    return
  result = "This record has no auxiliary traces."
  if p.layers[0].source.kind != lsRecord: return
  let i = state.findSession(p.layers[0].source.file)
  let g = p.layers[0].source.gather
  if i >= 0 and g in 0 ..< state.sessions[i].records.len and
      state.sessions[i].records[g].aux > 0 and state.settings.hideKilled:
    result = "Every auxiliary trace of this record is killed and hidden."

func gatherKind*(state: AppState; layer: Layer): GatherKind =
  ## The kind of the gather `layer` shows; unknown for none.
  result = gkUnknown
  if layer.source.kind == lsRecord:
    let i = state.findSession(layer.source.file)
    if i >= 0 and layer.source.gather in 0 ..< state.sessions[i].gathers.len:
      result = state.sessions[i].gathers[layer.source.gather].kind


func fileTrace*(s: Session; record, trace: int): int =
  ## The index in the file of trace `trace` of SEG-D record `record` (as
  ## parseSEG's diagnostics count them); `trace` itself for a record below
  ## 1 (SEG-Y, the first record) and when the record is not found.
  result = trace
  if record > 0:
    template e: untyped = s.file.index.entries
    var (lo, hi) = (0, e.len) # the first entry of the record: records are in file order
    while lo < hi:
      let mid = (lo + hi) div 2
      if int(e[mid].record) < record: lo = mid + 1 else: hi = mid
    if lo < e.len and int(e[lo].record) == record: result = lo + trace


func shotRowsChosen*(state: AppState): lent ShotRows {.inline.} =
  ## The rows chosen in the shot table, from the map or the grid; `log` is -1 for none.
  state.shotRows

func shotIndexOf*(state: AppState; log: int): typeof(state.follow.indexOf(0)) {.inline.} =
  ## The lookup of loaded shot log `log` (by time, station and file number), or nil while it is
  ## not built.
  state.follow.indexOf(log)

func hoveredShotRows*(state: AppState; log: int): seq[int] =
  ## The rows of loaded shot log `log` at the map points under the pointer, each once.
  for p in state.selection.hoverPoints:
    let i = state.survey.layers.find(p.layer)
    if i >= 0 and state.survey.layers.layers[i].origin == loShotLog and
        state.survey.layers.layers[i].shotLog == log:
      for row in state.survey.layers.layers[i].rowsAtPoint(p.point, state.follow.indexOf(log)):
        if row notin result: result.add row

func shotTraceKey*(state: AppState; i: int): tuple[session, keys, log, revision: int] =
  ## What a map of the traces of `sessions[i]` against the shot table is for.
  (int(state.sessions[i].id), state.sessions[i].keysRevision, ShotTableLogId,
    int(state.shotTable.revision))

func shownGather*(state: AppState; k: int): tuple[file, gather: int] =
  ## The file (its session id) and the gather panel `k` shows; (-1, -1) for none.
  let i = state.shownFile(k)
  if i < 0: (-1, -1) else: (int(state.sessions[i].id), state.panels[k].layers[0].source.gather)


func joinedRelations*(state: AppState; session: SessionId): int =
  ## The index in `joins` of open file `session`'s join when its survey has
  ## relation records (what its records are then checked against); -1 when not.
  let j = state.joinedOf(session)
  if j >= 0 and state.survey.joins[j].survey.relations > 0: j else: -1


func fileOffsetUnit(state: AppState; k: int): SurveyUnit =
  ## The unit the file names for the offsets of the record panel `panels[k]`: the import's
  ## when the file is joined, else its header's measurement system; not given when it names
  ## none.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return suNotGiven
  let src = state.panels[k].layers[0].source
  if src.kind != lsRecord: return suNotGiven
  let i = state.findSession(src.file)
  if i < 0: return suNotGiven
  let joined = state.joinedOf(src.file)
  if joined >= 0 and state.survey.joins[joined].units.file != suNotGiven:
    state.survey.joins[joined].units.file
  else: offsetUnitOf(state.sessions[i].crs)


func layerUnit*(l: SurveyLayer): SurveyUnit =
  ## Unit of the mapped positions from the target or source system, then the file's grid unit.
  if l.placed.placedUnit != suNotGiven: l.placed.placedUnit
  elif l.gridUnit.known: unitOf(l.gridUnit)
  else: suNotGiven


func lengthUnitKnown(u: SurveyUnit): bool {.inline.} = u in {suMetres, suFeet, suUsFeet}


func positionUnit(state: AppState; allowed: set[SurveyUnit]): SurveyUnit =
  for j in state.survey.joins:
    if j.units.survey in allowed: return j.units.survey
  for l in state.survey.layers.layers:
    if l.origin == loSurveyFile and l.layerUnit in allowed: return l.layerUnit
  result = suNotGiven


func surveyPositionUnit*(state: AppState; s: Session = nil): SurveyUnit =
  ## First known unit of a join, then of the survey layers, including angles.
  ## A receiver gather keeps the unit it was made with when its source file closes.
  if s.gathered: s.gatherPositionUnit
  else: state.positionUnit({suMetres..suDms})


func unitsInForce*(state: AppState): JoinUnits =
  ## The import's unit choices for all recordings, with the survey's unit after placement.
  if state.inProject:
    result = state.project.doc.units
  else:
    result = state.survey.mapUnits
  for layer in state.survey.layers.layers:
    if layer.origin == loSurveyFile and layer.placed.placedUnit != suNotGiven:
      result.survey = layer.placed.placedUnit
      result.surveyFromHeaders = false
      break
  if result.survey == suNotGiven:
    result.survey = state.surveyPositionUnit
    result.surveyFromHeaders = true

func cmpUnit*(state: AppState): SurveyUnit =
  ## The project's coordinate unit for CMP offsets.
  result = if state.project.doc.crs.isSome: unitOfWord(state.project.doc.crs.get.unit)
           else: suNotGiven
  if result == suNotGiven: result = state.surveyPositionUnit

func cmpGatherWait*(state: AppState): string =
  ## Why an in-progress gather or survey load prevents a CMP request.
  if state.gatherRuns: GatherRunning else: state.surveyWait("CMP gather")

func cmpSurvey(state: AppState): CmpGatherSurvey =
  result.unit = state.cmpUnit
  result.refusal = state.cmpGatherWait
  if result.refusal.len == 0:
    result.refusal = cmpSurveyRefusal(state.inProject, state.survey.layers, result.unit)
    template doc: untyped = state.project.doc
    result.grid = state.cmpGathers.gridFor(state.survey.layers, doc.foldAlong, doc.foldAcross)

func survey*(state: AppState; view: typedesc[CmpGatherSurvey]): CmpGatherSurvey {.inline.} =
  ## Reads the CMP dialog's survey availability, offset unit and any grid already laid for it.
  state.cmpSurvey

func surveyLengthUnit*(state: AppState): SurveyUnit {.inline.} =
  ## First known length unit of a join, then of the survey layers, or `suNotGiven`.
  state.positionUnit({suMetres, suFeet, suUsFeet})


func breakOffsetUnit*(state: AppState; k: int; shown: FirstBreaks): SurveyUnit =
  ## The unit of the offsets the first-break model of the record panel `panels[k]` shows
  ## was fitted on, as a label (nothing is converted): the survey's when the offsets are the
  ## distance between its positions, else the file's (the import's when the
  ## file is joined, else its header's measurement system, as an analysis reads them); when
  ## the file names none, the project's survey's, if it names a length. With positions in
  ## angles and no usable offsets, the finished result has no length label.
  result = state.fileOffsetUnit(k)
  if result == suNotGiven: result = state.surveyLengthUnit
  if shown.state == bkDone and shown.withOffset == 0 and
      state.surveyPositionUnit in {suDegrees, suArcSeconds, suDms}:
    result = suNotGiven
  elif shown.fromPositions > 0:
    let src = state.panels[k].layers[0].source
    let joined = if src.kind == lsRecord: state.joinedOf(src.file) else: -1
    if joined >= 0 and state.survey.joins[joined].units.survey.lengthUnitKnown:
      result = state.survey.joins[joined].units.survey


func breakUnitFromSurvey*(state: AppState; k: int): bool =
  ## Whether `breakOffsetUnit` is the project's survey's because the file names none.
  state.fileOffsetUnit(k) == suNotGiven and state.surveyLengthUnit != suNotGiven


func stationMoveUnit*(state: AppState): SurveyUnit =
  ## The unit the station moves are written in: the project's survey's when it is a length;
  ## not given otherwise.
  state.surveyLengthUnit


func moveDistanceWords*(state: AppState; d: float64): string =
  ## A distance `d` in survey units, in metres when the unit is a length ("41.8 m"), else
  ## in the survey's own units.
  let m = state.stationMoveUnit.metresPerUnit
  if m == m: formatFloat(d * m, ffDecimal, 1) & " m"
  else: formatFloat(d, ffDecimal, 1) & " units"


func headerMoveOffered*(state: AppState; d: float64): bool =
  ## Whether a header position `d` survey units from the one in force is offered as a station
  ## move: any move above zero, of any size. A position equal to the one in force has nothing
  ## to record.
  let m = state.stationMoveUnit.metresPerUnit
  d == d and d * (if m == m: m else: 1.0) > 0


func headerUnitsProblem*(state: AppState; trace: int): string =
  ## Why the position the header of survey-wide trace `trace` gives cannot be taken as a
  ## station move: the file's positions are in another length unit than the survey's. "" when
  ## they agree, are not both known, or no join was made.
  let i = state.findTrace(trace)
  if i < 0: return ""
  let j = state.joinedOf(state.sessions[i].id)
  if j < 0: return ""
  let (file, survey) = (state.survey.joins[j].units.file, state.survey.joins[j].units.survey)
  if file.lengthUnitKnown and survey.lengthUnitKnown and file != survey:
    "the file's positions are in " & $file & " and the survey's in " & $survey &
      ": type the position instead"
  else: ""

func breaksIndex*(state: AppState; k: int): int =
  ## The index in `firstBreaks` of the result the record panel `panels[k]` shows; -1 when it
  ## has none (neither the overlay nor the scope "each trace, around the first break" asked
  ## for one, or no record is shown). That of its own guide when it is
  ## done. While that is being made, or when it failed, a done result of another guide
  ## for the same component selection can stand in (`FirstBreaks.guided`).
  let (exact, other) = state.guidedIndex(k)
  if exact >= 0 and (state.breaks[exact].state == bkDone or other < 0): exact
  else: other

func slowDrive*(state: AppState; panel: PanelId): bool =
  ## Whether `panel`'s reads wait long for the drive (`SlowPer64`): it then
  ## reads further ahead, in larger reads.
  for s in state.speeds:
    if s.panel == panel: return s.ms >= SlowPer64
  false

func viewOfPanel*(state: AppState; k: int): tuple[bi: int; view: BreakView] =
  ## What `shownBreaks` shows for record panel `panels[k]`, without its lists: the result
  ## `bi`, the model, and whether the picks are the model's own.
  let exact = state.guidedIndex(k).exact
  let bi = state.breaksIndex(k)
  result.bi = bi
  if bi < 0: return
  let b = state.breaks[bi]
  result.view = BreakView(key: b.key, revision: b.revision,
    model: state.panels[k].layers[0].display.breakModel, guided: gdOwn)
  if bi != exact:
    result.view.guided = if exact >= 0 and state.breaks[exact].state == bkFailed: gdFailed
                         else: gdMaking
    if result.view.guided == gdFailed: result.view.why = state.breaks[exact].why

func sameView*(a, b: BreakView): bool =
  ## Whether `a` and `b` name the same first-break result.
  a.key == b.key and a.revision == b.revision and a.model == b.model and a.guided == b.guided and
    a.why == b.why

func madeView*(state: AppState; bi: int; v: BreakView): FirstBreaks =
  ## The result `bi` as view `v` says: with its model applied (`withModel`) and the note on
  ## whose picks they are. A CMP gather is identified from the record's session.
  result = state.breaks[bi].withModel(v.model)
  result.cmpGather = state.sessions.anyIt(it.id == v.key.file and it.isCmpGather)
  result.guided = v.guided
  if v.guided != gdOwn:
    result.guidedBy = state.breaks[bi].key.guide
    result.guideWhy = v.why

func shownBreaks*(state: AppState; k: int): FirstBreaks =
  ## The first-break result of record panel `panels[k]` as its overlay shows it: with the
  ## model it was given, when the panel's display gives one (`withModel`); an empty
  ## result (`bkComputing`) when it has none. While the picks guided by the panel's model are
  ## being made, or when they could not be, another guide's picks for the same component
  ## selection can stand in and `guided` says so. Made once for each result and model
  ## (`breakViews`), not on every frame.
  let (bi, v) = state.viewOfPanel(k)
  if bi < 0: return FirstBreaks()
  for c in state.breakViews:
    if c.sameView(v): return c.shown
  state.madeView(bi, v)

func shownBreaksKept*(state: AppState; k: int): bool =
  ## Whether what `shownBreaks` gives record panel `panels[k]` is kept made (`breakViews`), so
  ## that drawing it on every frame does not apply the rule again.
  let (bi, v) = state.viewOfPanel(k)
  if bi < 0: return false
  for c in state.breakViews:
    if c.sameView(v): return true

func breakOffsetUnit*(state: AppState; k: int): SurveyUnit =
  ## `breakOffsetUnit` of the result the panel shows now.
  state.breakOffsetUnit(k, state.shownBreaks(k))

type
  SurveyStatus* = enum
    ## What the project's survey did for a trace, when its file is matched.
    ssUnmatched = "none"
      ## no match covers it, or the survey changed some of its keys (the
      ## "From the survey" rows show those)
    ssAgrees = "agrees" ## its stations are in the survey and its headers already agree
    ssAux = "auxiliary" ## an auxiliary trace: the survey leaves it alone
    ssNotIn = "notInSurvey" ## its source or receiver is not in the survey

func surveyStatus*(j: Joined; d: TraceDetail): SurveyStatus =
  ## What the join `j` of a trace's file did for `d`: `ssUnmatched` when it
  ## changed some of its keys (the survey rows show them) or when no match
  ## covers it.
  if j.plan.traces == 0 or d.joined != {}: return ssUnmatched
  if not d.keys.isSeismic: return ssAux
  if j.plan.unmatched.binarySearch(d.trace) >= 0: ssNotIn else: ssAgrees

proc surveyStatuses*(st: AppState; traces: openArray[TraceDetail]): seq[SurveyStatus] =
  ## `surveyStatus` of each trace, by the join of its file.
  result = newSeq[SurveyStatus](traces.len)
  for k, d in traces:
    let i = st.findTrace(d.id)
    if i >= 0 and d.problem.len == 0:
      let j = st.joinedOf(st.sessions[i].id)
      if j >= 0: result[k] = surveyStatus(st.survey.joins[j], d)


func tiles*(state: AppState; panelIndex: int): lent seq[Tile] {.inline.} =
  ## The tiles kept for `panels[panelIndex]`, oldest first: draw them in
  ## that order. Each has its own `id`, never reused.
  state.tiles[panelIndex]

func sorting*(state: AppState; panelIndex: int): bool =
  ## Whether `panels[panelIndex]`'s traces were given a new order since it
  ## was shown and no tile in that order has come yet: the plot still shows
  ## the old order.
  template p: untyped = state.panels[panelIndex]
  template t: untyped = state.tiles[panelIndex]
  p.orderGen > p.sourceGen and (t.len == 0 or t[t.high].request.gen < p.orderGen)



func windowTitle*(state: AppState; id: PanelId): string =
  ## The title of panel `id`'s window: what it shows, numbered from the
  ## second of a kind on ("Seismic", "Seismic 2", "Aux"; `panels`).
  let k = state.findPanel(id)
  if k < 0: "Seismic" else: windowTitle(state.panels, k)

proc watchLook*(state: AppState): Duration {.inline.} =
  ## How long the folder's watch took for its last look (it runs on its own
  ## thread); zero before the first.
  state.watch.lookTime

func otherComing*(state: AppState; panel: PanelId; path: string): bool =
  ## Whether a file other than `path` is being opened to be shown in `panel`.
  state.opening.anyIt(it.panel == panel and it.path != path and not it.unwanted)

func reopening*(state: AppState; panel: PanelId): tuple[path: string; waiting: bool] =
  ## The file `panel` lets go of because another program changed it, and
  ## shows again: `waiting` until the file stops changing (and, when it
  ## could not be opened, until it changes again), not while it opens.
  ## While another file is being opened for the panel, that one, not waiting.
  ## ("", false) for none.
  for r in state.reopens:
    if r.panel == panel and not state.otherComing(panel, r.path):
      return (r.path, not state.opening.anyIt(it.path == r.path and not it.unwanted))
  let k = state.findPanel(panel)
  if k >= 0 and state.shownFile(k) < 0 and state.panels[k].layers.len > 0 and
      state.panels[k].layers[0].source.kind == lsRecord:
    for o in state.opening:
      if not o.unwanted and o.panel == panel:
        return (o.path, false)
  ("", false)

func brokenOnDisk*(state: AppState; path: string): bool {.inline.} =
  ## Whether `path`, which changed on disk while it was open, could not be
  ## opened again as it is now: it is tried again once it has changed.
  dmBroken in state.onDiskSaid.getOrDefault(path)

proc waiting*(state: AppState; panelIndex: int; now = fs.now()): Waiting =
  ## What `panels[panelIndex]` waits for that its drive does not answer: the
  ## open of the file it is to show, or its read, once either has been
  ## silent `StallAfter`; or why its file cannot be read now. None
  ## otherwise. Each frame: a few locks taken briefly.
  template p: untyped = state.panels[panelIndex]
  result = Waiting(job: NoJob)
  for o in state.opening:
    if not o.unwanted and (o.panel == p.id or (o.panel == NoPanel and p.id == MainPanel)):
      let info = state.jobs.info(o.job)
      if info.isSome:
        let silent = info.get.notAnsweringFor(now)
        if silent > initDuration():
          return Waiting(kind: wkOpening, path: o.path, silent: silent, job: o.job)
  let i = state.shownFile(panelIndex)
  if i < 0: return
  let silent = state.readers[panelIndex].silentFor(now)
  if silent >= StallAfter:
    return Waiting(kind: wkReading, path: state.sessions[i].path, silent: silent, job: NoJob)
  for u in state.unread:
    if u.panel == p.id:
      return Waiting(kind: wkUnreadable, path: state.sessions[i].path, job: NoJob, why: u.why,
        cause: u.cause)

func words*(w: Waiting): string =
  ## The wait message for the plot, Files window or Headers window. Returns
  ## an empty string when nothing waits.
  let name = w.path.extractFilename
  let silent = "not answering for " & $max(1, w.silent.inSeconds) & " s"
  case w.kind
  of wkNone: ""
  of wkOpening: "Opening " & name & ": " & silent & " (its drive may be slow, or gone)."
  of wkReading: "Reading " & name & ": " & silent & " (its drive may be slow, or gone). " &
    "The plot shows what was read before."
  of wkUnreadable: w.why
  of wkListing: "Listing " & name & ": " & silent & " (its drive may be slow, or gone)."
  of wkWatching: name & ": " & silent & "; the list is as it was read last."
  of wkHeaders: "Reading " & name & " for the Headers window: " & silent & " (its drive may " &
    "be slow, or gone). The window shows what was read before; another file can be looked at " &
    "meanwhile."

proc headersWait*(state: AppState; now = fs.now()): Waiting =
  ## What the Headers window waits for that its drive does not answer: its
  ## reader's read of a file, once silent `StallAfter`. None otherwise.
  result = Waiting(job: NoJob)
  if not state.inspector.isNil:
    let silent = state.inspector.silentFor(now)
    if silent >= StallAfter:
      result = Waiting(kind: wkHeaders, path: state.inspector.readingPath, silent: silent,
        job: NoJob)

proc listingWait*(state: AppState; now = fs.now()): Waiting =
  ## What the file list waits for that its drive does not answer: the
  ## listing of the folder, or a look at it once listed. None otherwise.
  result = Waiting(job: NoJob)
  let title = if state.files.folder.len > 0: state.files.folder else: state.files.title
  if state.files.job != NoJob:
    let info = state.jobs.info(state.files.job)
    if info.isSome:
      let silent = info.get.notAnsweringFor(now)
      if silent > initDuration():
        return Waiting(kind: wkListing, path: title, silent: silent, job: state.files.job)
  let look = state.watch.lookingFor(now)
  if look >= StallAfter:
    result = Waiting(kind: wkWatching, path: title, silent: look, job: NoJob)
