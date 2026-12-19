## What a project window reads of the open project and of how this run was
## started: the records page, relaunch, grid folders, output catalogs, own
## position, and whether the project can be written. Slice and shot-log SPS export
## status, and status of the recording facts and vendor field reads, are here too.

import std/importutils
import ../appstate
from ../app/shottable import view
from ../panels import MainPanel
import ../app/[plotchoices, recordspage]
import std/sequtils

import std/tables

import ../command
import ../records/queries
import ../edits
import ../jobs
import ../project
import ../processing
import std/options
from ../app/surveystate import askingHeld
from ../app/dbfind import waits
from ../records/travelnames import isProjectId
import ../outputbinary
import ../outputnames
import ../outputtext
import ../stationmoves
import ../shotlog
import ../survey
import ../vendormaps
import parseSEG
import std/strutils
import std/os
import ../app/leaveask
import ../app/defaultproject
import ../filelist
import ../session
import ../pathlist
import ../app/relaunch
from ../displaypresets import DisplayPreset
from ../breakmodel import BreakModel
privateAccess(AppState)
privateAccess(VendorState)
privateAccess(Remembered)
privateAccess(ProjectState)
privateAccess(CatalogHold)
privateAccess(Overlay)


func memoryList*(state: AppState): lent MemoryList {.inline.} =
  ## What the File memory window lists (`ckFileMemory` reads it again).
  state.memoryList


func spared*(state: AppState): seq[ContentId] =
  ## What a compaction spares now (`spareIds`): what files are bound to and park, and what
  ## this run remembers of each file, as ids. Wiring only: the spare list is `recordspage`'s.
  var open: seq[OpenContent] = @[]
  for r in state.remembered:
    open.add OpenContent(content: int64(r.content), candidates: r.candidates.mapIt(int64(it.id)))
  spareIds(toSeq(state.bound.keys), toSeq(state.parked.keys), open)


proc readRow*(row: EditsRow; problems: var seq[string]): EditLists =
  ## The edit lists memory row `row` names; problems in reading it are added to `problems`.
  var outside = 0
  row.toEditLists(problems, high(int), outside)


proc surveyNotice*(state: AppState): string =
  ## After the database check, offer Import again for a missing survey or for
  ## missing SEG P1 originals alongside a held survey, when the project lists originals.
  ## An older document may have no import date. The notice waits for the survey check and
  ## any pending database move. A malformed project id also leaves the notice empty.
  result = ""
  if isProjectId(state.project.doc.id) and
      not state.survey.askingHeld and state.project.survey != srLoading and
      not state.dbFind.waits(state.project.dir):
    result = state.project.doc.missingSurveyWords

func contentsListed*(state: AppState; path: string): set[SurveyContent] =
  ## The records the file list identifies for survey file `path`. Uses the domain
  ## determined by the scan for relations. Empty for an unlisted or mixed survey file.
  let e = state.files.find(path)
  if e < 0: return {}
  contentsOf(state.files.entries[e].kind)


func settingsGridFolder*(state: AppState): string {.inline.} =
  ## The settings grid path supplied by the frontend, or "" before it is supplied.
  if state.gridDirs.len > 0: state.gridDirs[0] else: ""


proc lastFolderText*(p: ProjectState; folder: string): string =
  ## `folder` as the project keeps its last folder: "N|rest", under the found data folder
  ## N; "" when it lies under none. Keeps the stored spelling when it names the same folder.
  for i, f in p.folders:
    if f.state == psFound and f.path.len > 0:
      if folder == f.path: return $i & "|"
      if folder.startsWith(f.path & DirSep):
        let text = $i & "|" & folder.substr(f.path.len + 1)
        return if text.sameFolder(p.doc.lastFolder): p.doc.lastFolder else: text


proc lastFolderStart*(p: ProjectState; first: string): string =
  ## The folder a project opens listing: its last one when it lies under a data folder that
  ## was found, else `first`, the first data folder found. Uses either separator in the
  ## stored suffix.
  result = first
  let at = p.doc.lastFolder.find('|')
  if at > 0:
    try:
      let i = parseInt(p.doc.lastFolder[0 ..< at])
      if i in 0 ..< p.folders.len and p.folders[i].state == psFound:
        let rest = p.doc.lastFolder.substr(at + 1).localProjectPath
        result = if rest.len == 0: p.folders[i].path else: p.folders[i].path / rest
    except ValueError:
      discard


proc lastFolderAfterRemove*(text: string; at: int): string =
  ## `text` ("N|rest") once data folder `at` is off the list: "" when it pointed into that
  ## folder (forgotten, so the next open lists the first data folder), the index one lower
  ## when it pointed past that folder, else `text`.
  result = text
  let bar = text.find('|')
  if bar > 0:
    try:
      let i = parseInt(text[0 ..< bar])
      if i == at: result = ""
      elif i > at: result = $(i - 1) & text[bar .. ^1]
    except ValueError:
      discard


proc headerTooLong*(log: ShotLog): bool =
  ## Whether any header name is longer than a shot log's name. `columnName`
  ## has already trimmed the ends.
  if log == nil: return false
  for col in 0 ..< log.width:
    if log.columnName(col).len > MaxShotLogName: return true
  false


proc headerNamesOf*(log: ShotLog; map: ShotLogMap): seq[string] =
  ## Header names of `log`, as `columnName` returns them. Empty when `map`
  ## has no header. A name longer than a shot log's name is not stored: the
  ## caller does not remember that file.
  result = @[]
  if log == nil or not map.hasHeader: return
  let n = min(log.width, MaxShotLogColumns)
  for col in 0 ..< n:
    result.add log.columnName(col)


proc writingWork*(state: AppState): seq[string] =
  ## The ordered writing work that waits or runs, by its job's title. A project
  ## change or a quit asks before stopping it.
  writingWork(state.jobs.list)


proc leaveRefusal*(state: AppState; cmd: Command): string =
  ## Why the project change `cmd` (Close, Open or New, an agent's) is refused
  ## while ordered writing work runs, before the user is asked to approve it;
  ## "" when it is not refused or not a project change.
  if cmd.kind in {ckNewProject, ckOpenProject, ckCloseProject} and state.project.dir.len > 0:
    let work = state.writingWork
    if state.leaveAsk.refused(cmd, work): result = refusalWords(work)


func vendorLoad*(state: AppState): lent VendorLoad {.inline.} =
  ## The vendor maps loaded, what they apply to and what went wrong.
  state.vendor.load


func vendorChoice*(state: AppState): VendorChoice {.inline.} =
  ## The project's rule for the vendor maps; automatic outside a project.
  state.vendor.choice


proc preparedCurrent*(state: AppState): bool =
  ## Whether the file prepared is as the folder's watch saw it last: steady,
  ## with the size and time it was opened with.
  let s = state.prepared.session
  let e = state.files.find(s.path)
  e >= 0 and state.files.entries[e].status == fsSteady and
    state.files.entries[e].size == s.size and state.files.entries[e].modified == s.modified


func defaultProjectDir*(state: AppState): string {.inline.} =
  ## The default project's folder; "" when this run has none.
  state.projectGap.dir


func relaunchPreparation*(state: AppState): JobId =
  ## The job checking or making the next project before a restart, or `NoJob`.
  if state.relaunch.on and state.inProject: state.project.job else: NoJob


func checkedOpen*(state: AppState; job: JobId): string =
  ## The inspected destination ready to be included in this Open's reply, or "".
  state.relaunch.checkedOpen(job)


func relaunchWanted*(state: AppState): bool {.inline.} =
  ## Whether a new start of the program is asked for: the frontend quits and starts it
  ## again in `relaunchProject`, unless the user asked it to quit by then.
  state.relaunch.wanted


func relaunchProject*(state: AppState): string {.inline.} =
  ## The project folder the new start opens; "" for the default project.
  state.relaunch.dir


func relaunchBy*(state: AppState): CommandOrigin {.inline.} =
  ## Who asked for the new start: it opens `relaunchProject` as theirs.
  state.relaunch.by


func namePatternCap*(): string =
  ## Why one more name pattern cannot be kept.
  "at most " & $MaxOutputPatterns & " name patterns are kept; delete one first"


func noNamePattern*(name: string): string =
  ## Why a label that names nothing cannot be deleted or chosen.
  "no name pattern is named \"" & name & "\""


proc patternHoldOf(doc: ProjectDoc): CatalogHold[OutputPattern] =
  result.items = doc.outputPatterns
  result.itemLater = doc.outputPatternLater
  result.restLater = doc.outputPatternsLater
  result.chosen = doc.outputPattern
  result.has = doc.hasOutputPatterns


proc textHoldOf(doc: ProjectDoc): CatalogHold[OutputText] =
  result.items = doc.outputTexts
  result.itemLater = doc.outputTextLater
  result.restLater = doc.outputTextsLater
  result.chosen = doc.outputText
  result.has = doc.hasOutputTexts


proc binaryHoldOf(doc: ProjectDoc): CatalogHold[OutputBinary] =
  result.items = doc.outputBinaries
  result.itemLater = doc.outputBinaryLater
  result.restLater = doc.outputBinariesLater
  result.chosen = doc.outputBinary
  result.has = doc.hasOutputBinaries


proc catalogHold*(doc: ProjectDoc; kind: typedesc[OutputPattern]): CatalogHold[OutputPattern] =
  ## The pattern catalog `doc` holds.
  patternHoldOf(doc)


proc catalogHold*(doc: ProjectDoc; kind: typedesc[OutputText]): CatalogHold[OutputText] =
  ## The text catalog `doc` holds.
  textHoldOf(doc)


proc catalogHold*(doc: ProjectDoc; kind: typedesc[OutputBinary]): CatalogHold[OutputBinary] =
  ## The binary catalog `doc` holds.
  binaryHoldOf(doc)


func livePresets*(state: AppState): lent seq[DisplayPreset] {.inline.} =
  ## Borrows the temporary list when present, otherwise the project's stored presets.
  if state.project.choices.presetOverride.isSome:
    result = state.project.choices.presetOverride.get
  else: result = state.project.doc.displayPresets


func liveProcessing*(state: AppState): Processing {.inline.} =
  ## Returns the filters a fresh Seismic layer or an explicit New project takes.
  state.project.choices.effectiveProcessing(state.project.doc.processing)


func liveBreakModel*(state: AppState): BreakModel {.inline.} =
  ## Returns the first-break model a fresh Seismic layer takes.
  state.project.choices.effectiveBreakModel(state.project.doc.breakModel)


proc livePatterns*(state: AppState): CatalogHold[OutputPattern] =
  ## The pattern catalog in force: the overlay when it is on, else the project's.
  if state.patternOverlay.on: state.patternOverlay.value
  else: patternHoldOf(state.project.doc)


proc liveTexts*(state: AppState): CatalogHold[OutputText] =
  ## The text catalog in force: the overlay when it is on, else the project's.
  if state.textOverlay.on: state.textOverlay.value
  else: textHoldOf(state.project.doc)


proc liveBinaries*(state: AppState): CatalogHold[OutputBinary] =
  ## The binary catalog in force: the overlay when it is on, else the project's.
  if state.binaryOverlay.on: state.binaryOverlay.value
  else: binaryHoldOf(state.project.doc)


func outputTextCap*(): string =
  ## Why one more text header template cannot be kept.
  "at most " & $MaxOutputTexts & " text header templates are kept; delete one first"


func noOutputText*(name: string): string =
  ## Why a name that names no template cannot be deleted or chosen.
  "no text header template is named \"" & name & "\""


proc ownPositionState*(state: AppState; trace: int): tuple[kind: OwnPositionKind; why: string] =
  ## What is known of the receiver position the header of survey-wide trace `trace` gives,
  ## read from the file on disk by `ckOwnPosition`.
  result = (kind: opReading, why: "")
  let i = state.findTrace(trace)
  if i < 0: return
  let local = trace - state.sessions[i].base
  for o in state.ownPositions:
    if o.session == state.sessions[i].id and o.index == local:
      if o.why.len > 0: return (kind: opNotRead, why: o.why)
      let k = o.keys
      return (kind: if k.rcvX == k.rcvX and k.rcvY == k.rcvY and (k.rcvX != 0 or k.rcvY != 0):
        opGiven else: opNone, why: "")


proc ownPositionOf*(state: AppState; trace: int): Option[tuple[x, y, z: float64]] =
  ## The receiver position the header of survey-wide trace `trace` gives, read from the file
  ## on disk by `ckOwnPosition`; none until it is read, when the header gives none (NaN or
  ## (0, 0)) and when it was not read (`ownPositionState`).
  result = none(tuple[x, y, z: float64])
  if state.ownPositionState(trace).kind != opGiven: return
  let i = state.findTrace(trace)
  let local = trace - state.sessions[i].base
  for o in state.ownPositions:
    if o.session == state.sessions[i].id and o.index == local:
      return some((x: o.keys.rcvX, y: o.keys.rcvY, z: o.keys.rcvZ))


func ownPositionReads*(state: AppState): int {.inline.} =
  ## How many reads of a trace's own header position were started (`askOwnPosition`).
  state.ownReadCount


func outputBinaryCap*(): string =
  ## Why one more binary header set cannot be kept.
  "at most " & $MaxOutputBinaries & " binary header sets are kept; delete one first"


func noOutputBinary*(name: string): string =
  ## Why a name that names no set cannot be deleted or chosen.
  "no binary header set is named \"" & name & "\""



const
  CutNeedFile* = "Show a seismic file first: it is the recording that is sliced."
  CutNeedLog* = "Load a shot log first (Project > Import shot log): its times are where " &
    "the recording is sliced."
  CutNeedBoth* = "Show a seismic file and load a shot log first."
  CutRunning* = "A slice is already running."
  CutDerived* = "The window shows a correlated view: show the file itself to slice it."
  CutSignature* = "A signature file is not a recording that can be sliced."
  CutGathered* = "The window shows a receiver gather, made in memory: show a file to slice it."

func shotTableListed(state: AppState): bool =
  # Slicing needs a nonempty shot table.
  let table = state.shotTable.view
  table != nil and table.view.rows.len > 0

func cutMenuProblem*(state: AppState): string =
  ## Why Project > Slice by shot log cannot be opened, in a sentence; "" when it can. The
  ## window needs a shot log, not a file: the file is chosen in the window.
  if not state.shotTableListed: CutNeedLog
  elif state.cutJob != NoJob: CutRunning
  else: ""

func cutProblem*(state: AppState): string =
  ## Why Project > Slice by shot log cannot start, in a sentence; "" when it can.
  let shown = state.shownFile(state.findPanel(MainPanel))
  let haveFile = shown >= 0
  let haveLog = state.shotTableListed
  if not haveFile and not haveLog: CutNeedBoth
  elif not haveFile: CutNeedFile
  elif not haveLog: CutNeedLog
  elif state.sessions[shown].gathered: CutGathered
  elif state.sessions[shown].derived: CutDerived
  elif state.sessions[shown].isSignature: CutSignature
  elif state.cutJob != NoJob: CutRunning
  else: ""

func spsRunning*(state: AppState): bool {.inline.} =
  ## Whether an SPS export of a shot log is under way.
  state.spsJob != NoJob

func spsOutcome*(state: AppState): string {.inline.} =
  ## The last SPS export's outcome in a few sentences; "" before any.
  state.spsOutcome

func spsOutcomeRevision*(state: AppState): int64 {.inline.} =
  ## The shot table's revision the last export (or one under way) wrote; -1 before any.
  state.spsRevision

func spsWritten*(state: AppState): string {.inline.} =
  ## The file the last SPS export wrote; "" when it wrote none.
  state.spsPath

func recordingWhy*(state: AppState): string {.inline.} =
  ## Why the shown file has no ready facts once the job has ended: no live trace
  ## with a start time, or what failed; "" while it is read or when they are ready.
  if state.recHave: state.recWhy else: ""

func vendorFieldsBusy*(state: AppState): bool {.inline.} =
  ## The vendor fields of a shown file are being listed.
  state.vfJob != NoJob

func recordingBusy*(state: AppState): bool {.inline.} =
  ## The shown file is being read as a recording.
  state.recJob != NoJob

func cutRunning*(state: AppState): bool {.inline.} =
  ## Whether a slice by shot log is under way.
  state.cutJob != NoJob

func cutOutcome*(state: AppState): string {.inline.} =
  ## The last slice's outcome in a sentence; "" before any.
  state.cutOutcome

func cutWritten*(state: AppState): string {.inline.} =
  ## The file the last slice wrote; "" when it wrote none.
  state.cutPath
