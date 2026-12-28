## The project open cycle: opening or making a project, the default opened when
## none is, a failure that falls back to it, and the question asked before leaving
## while ordered writing work runs. This flow closes a project and hands over its edits.
## It also saves settings, the window layout and the project document, and offers a
## folder copy. It sets where the default project lives, chooses the startup
## project and adopts the result of a completed open.

import std/[importutils, monotimes, options, os, sequtils, strutils, tables, times]
import ../[agentlevels, appstate, command, inbox, jobs, log, project, projectjobs, session,
  survey, threads, vibprofile]
import ../app/[browsedrop, cmpgathers, comparestate, crsstate, dbfind, jobcountsstate, lifecycle,
  listsync,
  namedfiles, newprojectattempt, plotbook,
  shotimport, shottable,
  surveycount, surveydoor, surveydraft, surveystate, vibchoices]
from ../join import JoinUnits
from ../panels import NoPanel
from ../reads/files import canonical, shownTraces
from ../reads/survey import addFolderRefusal, originIndex, vendorFolders
from ../reads/project import lastFolderAfterRemove, lastFolderStart, leaveRefusal, livePresets,
  liveProcessing, writingWork
from ../reads/settings import arrangement, keptWindows, mapFileToken, needsKeepWords, settingsFile
from ../diskio import replace, statCopies
from ../mapstate import MapLayerKey, MapLayerKind, MarksKey, setScale
from ../records/travelnames import FolderCopyName, isProjectId
from ../writeest import sizeWords
from ../projectnif import projectDocumentChecked
from ../settingsnif import MaxRecent, settingsDocument
from ../settings import addRecent
from ../stationmoves import StationMoves, len
from ../tracerules import TraceRules, len
from ../sensors import SensorTable, len
from ../filesystem import FileLock
from ../references import ReferenceIndex, referencesFolder
from ../referencejobs import listWork
from ../vendorjobs import vendorWork
from ../vendormaps import VendorChoice
from ../shotfollowtarget import dropAll
from ../shotselect import ShotTraceMap
from ../layouts import Layout, layoutDocument
from ../windowbook import MapBookKind, MapBookRole, WindowBook, mapAt, scaleOf
import base
from files import askCorrelateAgain, marksKeyOf, startListing, surveyWorkRuns
from geometry import dropUnderlays, loadProjectUnderlays, queueOpenMoves
from panelviews import resample
from plots import clearProjectPlots, followPlots, plots, releaseFollowed, restoreProjectPlots
from records import DropOldJoins, adoptRecords, dropShotTableView, followMoves, forgetFileMemory,
  writeLists
from survey as flowSurvey import adoptMapFile, askHeldSurvey, drainProjectMoves, lookAgain,
  projectChanged, resetDerived, reviewOriginals, takeRestored

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(VendorState)
privateAccess(SaveTrack)
privateAccess(ShotLogWork)
privateAccess(Pending)
privateAccess(Overlay)

proc openDefault*(state: var AppState; by: CommandOrigin)

proc openFailed*(state: var AppState; sentence: string; tryDefault: bool; refused = false) =
  ## Logs `sentence` as why a project was not opened. While none is open and a
  ## default is configured, or when `refused`, keeps that sentence as the status
  ## line; with `tryDefault` then, opens the default project.
  state.log.add(sevError, "project", sentence)
  let disposition = openFailure(state.inProject, state.projectGap.dir.len > 0,
    tryDefault, refused)
  case disposition
  of fdLog: discard
  of fdKeep, fdFallback:
    state.openRefusal = sentence
    inc state.openRefusals
    if disposition == fdFallback: state.openDefault(coWindow)

proc reportProjectOpenProblems*(state: var AppState; problems: openArray[string];
    retiredCsv: string): bool =
  ## Logs open problems and, once, the warning for retired CSV survey entries.
  ## Returns true when entries were retired and the document needs a save.
  state.logProblems("project", problems)
  result = retiredCsv.len > 0
  if result: state.log.add(sevWarning, "project", retiredCsv)

proc askBeforeLeaving*(state: var AppState; on: bool) =
  ## With `on`, a window's Close, Open or New asked while `writingWork` names
  ## something is held (`leaveAsking`) until `answerLeave`.
  state.leaveAsk.turn(on)

proc holdsLeave*(state: var AppState; cmd: Command): bool =
  ## Whether the project change `cmd` must not go on now; an agent's is refused
  ## here, in words.
  let work = state.writingWork
  case state.leaveAsk.consider(cmd, work)
  of lrGo: false
  of lrAsk: true
  of lrRefuse:
    state.ignore(cmd, refusalWords(work))
    true

proc openProject*(state: var AppState; dir: string; by: CommandOrigin; make = false;
    np = NewProject(); useSurvey = false; orMake = false; leaving = none(Command)) =
  ## Schedules Open or New for `dir`. When Open would restart the program, the
  ## job checks the folder first. Otherwise it opens the project and also makes
  ## it with `make`, or with `orMake` if the document is missing. `leaving` is the
  ## command that leaves the open project: it may be held or refused first.
  template p: untyped = state.project
  let attempt = if leaving.isSome: leaving.get.newProjectAttempt else: 0
  let disposition = projectOpenRequest(by, state.agentLevel, busy = p.job != NoJob,
    sameDir = p.dir == dir, make = make, inProject = p.dir.len > 0, restarts = state.relaunch.on)
  case disposition
  of odBusy:
    let reason = "The project " & p.jobDir.untitled & " is being " &
      "opened; " & dir.untitled & " is not " & (if make: "made" else: "opened") &
      ": ask again once " & p.jobDir.untitled & " is open."
    state.log.add(sevWarning, "project", reason)
    state.newProjectAttempt.finish(attempt, reason)
    return
  of odAlreadyOpen:
    state.log.add(sevInfo, "project", "The project " & p.doc.name & " is open already.")
    return
  of odDenied:
    let reason = needsKeepWords(state.agentLevel)
    case openFailure(state.inProject, state.projectGap.dir.len > 0,
        tryDefault = true, refused = false)
    of fdFallback:
      state.openFailed("Cannot open the project " & dir & ": " & reason & ".", true)
    of fdLog, fdKeep:
      state.ignore(Command(kind: ckOpenProject, origin: by), reason)
    return
  of odInspect, odOpen, odMakeForRelaunch: discard
  if leaving.isSome and p.dir.len > 0 and state.holdsLeave(leaving.get): return
  let work =
    if disposition == odInspect:
      state.openRefusal = ""
      inspectProjectWork(dir, state.inbox.poster)
    else: openProjectWork(dir, state.inbox.poster, make, np, addr state.disk, orMake,
      state.recordsHome)
  p.job = state.jobs.submit(JobSpec(title: (if make: "Make the project " else:
    "Open the project ") & dir.untitled, lane: jlInteractive, showWaitingRemove: not make), work)
  state.newProjectAttempt.follow(attempt, p.job)
  (p.jobDir, p.jobBy, p.useSurvey) = (dir, by, useSurvey)
  if disposition == odMakeForRelaunch: state.relaunch.makeFor(p.job, state.log)

const DefaultProjectOptions = NewProject(name: DefaultProjectName)

proc openDefault*(state: var AppState; by: CommandOrigin) =
  ## Opens or creates the default project and answers requests waiting for it.
  let dir = state.projectGap.dir
  if dir.len > 0 and state.project.dir != dir:
    state.openProject(dir, by, orMake = true, np = DefaultProjectOptions)
  if state.project.job == NoJob or state.project.jobDir != dir: state.projectGap.answered()

proc newProject*(state: var AppState; cmd: Command) =
  ## Makes a project with the window arrangement in effect and the first entry for each
  ## data folder. Takes the filters in effect and, when requested, the presets. Opens the
  ## project or requests a restart after creation. Answers a numbered window submission
  ## with the creation outcome.
  let attempt = cmd.newProjectAttempt
  state.newProjectAttempt.begin(attempt)
  if cmd.projectPath.len == 0:
    let reason = "no folder was named for the project"
    state.ignore(cmd, reason)
    state.newProjectAttempt.finish(attempt, reason)
    return
  let dir = canonical(cmd.projectPath)
  let name = if not cmd.projectName.isEmptyOrWhitespace: cmd.projectName.strip else: dir.untitled
  let why = projectNameProblem(name)
  if why.len > 0:
    let reason = "the project's name cannot be \"" & name & "\": " & why
    state.ignore(cmd, reason)
    state.newProjectAttempt.finish(attempt, reason)
    return
  var data: seq[string] = @[]
  for d in cmd.dataFolders:
    if d.len > 0:
      let path = canonical(d)
      if not data.anyIt(it.sameFolder(path)): data.add(path)
  if data.len == 0 and state.files.folder.len > 0: data.add state.files.folder
  for d in data:
    if dir.isInside(d):
      let reason = "A project cannot be made inside its data folder " &
        d & ": data folders are never written to. Choose another place."
      state.log.add(sevWarning, "project", reason)
      state.newProjectAttempt.finish(attempt, reason)
      return
  let np = NewProject(name: name, data: data, arrangement: state.arrangement,
    presets: (if cmd.takePresets: state.livePresets else: @[]),
    processing: state.liveProcessing)
  state.openProject(dir, cmd.origin, make = true, np = np, useSurvey = cmd.useSurvey,
    leaving = some(cmd))

proc keepDefaultProjectIn*(state: var AppState; dir: string) =
  ## From now on the project open when no other is, is the folder `default`
  ## (`DefaultProjectName`) in the settings folder `dir`; with "" this run has none.
  state.projectGap.keepIn(if dir.len == 0: "" else: canonical(dir))

proc openStartupProject*(state: var AppState; project: Option[string]; by: CommandOrigin;
    paths: seq[string]; resetWindows = false) =
  ## Opens the startup project and then browses the supplied data.
  ## With `resetWindows`, drops the startup project's saved plot windows.
  assertUiThread()
  state.plotBook.skipStartupPlots(resetWindows)
  var request = StartRequest(project: project, by: by, reopenLast: state.settings.reopenProject,
    lastProject: state.settings.lastProject, defaultProject: state.projectGap.dir)
  if project.isSome and project.get.len > 0:
    request.project = some(projectDirOf(canonical(project.get)))
  if request.lastProject.len > 0: request.lastProject = canonical(request.lastProject)
  if state.settings.recentFolders.len > 0: request.recentFolder = state.settings.recentFolders[0]
  var named: seq[string] = @[]
  for path in paths: named.add canonical(path)
  state.project.jobDir = if request.project.isSome and request.project.get.len > 0:
    request.project.get else: request.defaultProject
  let denied = if state.agentLevel < alKeep: needsKeepWords(state.agentLevel) else: ""
  state.project.jobBy = by
  state.project.job = state.jobs.submit(JobSpec(title: "Open the startup project",
    lane: jlInteractive, cancellable: false), startProjectWork(request, named,
    state.projectGap, DefaultProjectOptions, denied, state.inbox.poster,
    state.recordsHome))

# ------------------------------------------------------ saves and the folder copy --

const SaveRetry* = initDuration(seconds = 10)
  ## how long after a failed save of a document the next try waits, at the soonest

proc clearMapLayerChoices*(state: var AppState) =
  ## The size and tick of every map layer the book can name, gone. A project open
  ## replaces the book, and those of the one before must not carry across. A tick the
  ## book does not keep (the highlight, a file the project does not hold) lasts the
  ## session. Not a layout save.
  let dir = state.project.dir
  var hidden: seq[MapLayerKey] = @[]
  var dropped = false
  for key in state.map.hidden:
    if mapFileToken(dir, key.path).len == 0: hidden.add key
    else: dropped = true
  if hidden.len != state.map.hidden.len: state.map.hidden = hidden
  var kept = initTable[MapLayerKey, float32]()
  for key, scale in state.map.scales:
    # the marks name no file, and their size is the project's all the same
    if key.kind != mlMarks and mapFileToken(dir, key.path).len == 0: kept[key] = scale
    else: dropped = true
  if kept.len != state.map.scales.len: state.map.scales = kept
  if dropped: inc state.map.revision

proc adoptLoadedMap*(state: var AppState; resetMissing = false) =
  ## By index: a survey layer is large, and only its origin and path are read.
  ## With `resetMissing`, a loaded layer the book can name but has no entry for is
  ## shown at scale 1. The marks' size follows the book with them, in a project.
  let n = state.survey.layers.layers.len
  for i in 0 ..< n:
    state.adoptMapFile(state.survey.layers.layers[i].origin, state.survey.layers.layers[i].path,
      resetMissing)
  if state.project.dir.len > 0:
    let at = state.windows.mapAt("", mbrSource, mbkMarks)
    if at >= 0: state.map.setScale(MarksKey, state.windows.mapLayers[at].scaleOf)
    elif resetMissing: state.map.setScale(MarksKey, 1)

proc takeWindows*(state: var AppState; book: WindowBook) =
  ## Makes `book` the window book in effect and the one a save writes,
  ## without marking a save. A start and a project open use it. Map layer sizes and
  ## ticks the book keeps follow it, and do not carry across from the one it replaces.
  ## A tick the book does not keep lasts the session.
  assertUiThread()
  if state.windows != book or state.keptWindows != book:
    state.windows = book
    state.keptWindows = book
    inc state.windowsRev
  state.clearMapLayerChoices()
  state.adoptLoadedMap()

proc handing(state: var AppState; doc: SavedDoc; name: string): int =
  ## Notes that a save of `doc` goes to the disk thread, whose outcome comes (`takeSaved`);
  ## the number of this handing, which the outcome carries back.
  inc state.saves[doc].serial
  state.saves[doc].inFlight = true
  state.saves[doc].name = name
  state.saves[doc].serial

proc forgetSaves*(state: var AppState) =
  ## The project's document and the window layout are another file now (a project opened
  ## or left): the outcome of a save of the old one is no longer news.
  for doc in [sdLayout, sdProject]:
    inc state.saves[doc].serial
    state.saves[doc].inFlight = false
    state.saves[doc].failed = false
    state.saves[doc].warned = false

proc saveSettings*(state: var AppState; first = false) =
  ## Hands the settings to the disk thread; `first`: before what waits there.
  let file = state.settingsFile
  if file.len > 0:
    state.disk.replace(file, settingsDocument(state.kept), "the settings", first = first,
      report = sdSettings, revision = state.keptRev,
      serial = state.handing(sdSettings, "the settings"))
  state.savedRev = state.keptRev

proc keepPlots(state: var AppState) =
  ## Marks the project layout for saving when its plot descriptions changed.
  if state.inProject:
    if state.plotBook.update(state.spectra, state.plots(), state.compare.keptCompare, state.log):
      inc state.layoutRev
      state.layoutAt = getMonoTime()

proc followPlotWindows*(state: var AppState; followed: seq[SessionId]) =
  ## Updates the plot windows and keeps their project descriptions after they follow.
  state.followPlots()
  state.releaseFollowed(followed)
  state.keepPlots()

proc saveArrangement*(state: var AppState; first = false) =
  ## Hands the window layout to the disk thread; `first`: before what waits
  ## there. It is the open project's (in its folder); with no project open,
  ## nothing is saved. A window setting or an open plot window is kept even when
  ## the toolkit has yet to hand over the arrangement. A file already known to exist
  ## is rewritten even when the book is back at the defaults, so a layer returned
  ## to untouched does not stay in the file. That is remembered from the load and
  ## from a write handed here, never looked up on this thread.
  let book = state.keptWindows
  let plots = state.plotBook.book
  if state.project.dir.len > 0 and (state.arrangement.len > 0 or book != WindowBook() or
      plots.len > 0 or state.layoutOnDisk):
    let doc = layoutDocument(Layout(imgui: state.arrangement, windows: book, plots: plots))
    state.diskIo.replace(state.project.dir / ProjectLayoutName, doc,
      "the project's window layout", first = first, report = sdLayout,
      revision = state.layoutRev,
      serial = state.handing(sdLayout, "the project's window layout"))
    state.layoutOnDisk = true
  state.layoutSaved = state.layoutRev

proc saveProject*(state: var AppState; first = false; again = false) =
  ## Hands the project's document to the disk thread, when it changed (or `again`: its
  ## last save has not reported yet); `first`: before what waits there.
  template p: untyped = state.project
  if p.dir.len > 0 and (p.docRev != p.savedRev or again):
    let (text, why) = projectDocumentChecked(p.doc)
    if why.len > 0:
      if p.refusedRev != p.docRev: state.log.add(sevError, "project", why)
      p.refusedRev = p.docRev
      return # stays marked as needing a save
    state.diskIo.replace(documentOf(p.dir), text, "the project " & p.doc.name, first = first,
      report = sdProject, revision = p.docRev,
      serial = state.handing(sdProject, "the project " & p.doc.name))
  p.savedRev = p.docRev

proc takeSaved*(state: var AppState; m: Msg) =
  ## The disk thread wrote a saved document, or could not (it has said why, once). A failure
  ## makes the document need a save again, tried after `SaveRetry` (`persist`) and at the
  ## quit; a success after a failure says so.
  assertUiThread()
  let doc = m.outcomeDoc
  template t: untyped = state.saves[doc]
  if m.outcomeSerial != t.serial: return # of an older save: the newer one will report
  t.inFlight = false
  if m.outcomeOk:
    if t.warned:
      state.log.add(sevInfo, "files", "Saved " & t.name & " after an earlier failure.")
    t.warned = false
    t.failed = false
  else:
    t.warned = true
    case doc
    of sdSettings:
      if state.savedRev == m.outcomeRev: state.savedRev = m.outcomeRev - 1
    of sdLayout:
      if state.layoutSaved == m.outcomeRev: state.layoutSaved = m.outcomeRev - 1
    of sdProject:
      if state.project.savedRev == m.outcomeRev: state.project.savedRev = m.outcomeRev - 1
    of sdNone: discard
    t.failed = true
    t.failedRev = m.outcomeRev
    t.retryAt = (if state.persistAt == MonoTime(): getMonoTime() else: state.persistAt) +
      SaveRetry

proc askFolderCopy*(state: var AppState) =
  ## Asks the disk thread whether the project folder holds a records copy, and the local
  ## file's date. A look already waiting for this folder is replaced.
  if state.project.dir.len == 0:
    state.folderCopyState = ""
    state.folderCopyPending = false
    return
  inc state.folderCopySerial
  state.folderCopyPending = true
  if state.folderCopyState.len == 0: state.folderCopyState = "checking"
  state.diskIo.statCopies(state.project.dir / FolderCopyName, state.recordsPath,
    state.folderCopySerial)

proc refreshFolderCopy*(state: var AppState) =
  ## Asks again when the Project menu or the confirmation is about to show the copy, unless
  ## a look is already on its way.
  if state.folderCopyPending: return
  state.askFolderCopy()

proc takeFolderCopy*(state: var AppState; text: string) =
  ## The disk thread's look at the folder copy and the local file. An older look is dropped,
  ## and so is any look once no project is open.
  if state.project.dir.len == 0: return
  let p = text.split('\t')
  if p.len < 7: return
  var serial = 0
  try: serial = parseInt(p[0])
  except ValueError: return
  if serial != state.folderCopySerial: return
  state.folderCopyPending = false
  proc words(status, size, unix: string): tuple[at, size: string] =
    if status != "yes":
      let at = if status == "silent": "does not answer" else: "not there"
      return (at, "")
    var n = 0'i64
    var sz = 0'i64
    try:
      n = parseBiggestInt(unix)
      sz = parseBiggestInt(size)
    except ValueError:
      return ("not there", "")
    let c = fromUnix(n).local
    (intToStr(c.year, 4) & "-" & intToStr(ord(c.month), 2) & "-" &
      intToStr(c.monthday, 2) & " " & intToStr(c.hour, 2) & ":" & intToStr(c.minute, 2),
      sizeWords(sz))
  let copy = words(p[1], p[2], p[3])
  let local = words(p[4], p[5], p[6])
  state.folderCopyState = if p[1] == "yes": "yes" elif p[1] == "silent": "silent" else: "no"
  state.folderCopyAt = copy.at
  state.folderCopySize = copy.size
  state.localAt = local.at

proc stopShotTraces*(state: var AppState) =
  ## Clears the shot-to-trace map and cancels its job.
  if state.stJob != NoJob: discard state.jobs.cancel(state.stJob)
  state.stJob = NoJob
  state.stSink = nil
  state.stHave = false
  state.stMap = ShotTraceMap()
  state.stWant = -1
  state.stRemoved.setLen 0

proc dropShotLayers(state: var AppState) =
  # Takes every shot log's layer off the map.
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.layers.len:
    if state.survey.layers.layers[i].origin == loShotLog: ids.add state.survey.layers.layers[i].id
  for id in ids: discard state.survey.layers.remove(id)

proc dropShotLogs*(state: var AppState) =
  ## Cancels shot-log reads, removes their map layers and drops a table held for this run.
  state.shotImport.drop(state.jobs)
  for w in state.shotWork:
    if w.job != NoJob: discard state.jobs.cancel(w.job)
  state.shotWork.setLen 0
  state.follow.dropAll()
  state.stopShotTraces()
  state.dropShotLayers()
  if state.shotTable.session: state.dropShotTableView()
  inc state.shotLogsRev

proc cancelShotStores(state: var AppState) =
  # Stops every shot-log store or drop still listed, before the project is forgotten.
  # One already past its cancel check still asks the store captured at submit.
  for id in state.shotStoreJobs: discard state.jobs.cancel(id)
  state.shotStoreJobs.setLen(0)

proc cancelSessionWork(state: var AppState) =
  state.cmpGathers.cancel(state.jobs)
  if state.gatherJob != NoJob: discard state.jobs.cancel(state.gatherJob)
  state.gatherJob = NoJob # (its late answer opens nothing: `takeGathered`)
  if state.survey.joining.job != NoJob:
    discard state.jobs.cancel(state.survey.joining.job, force = true)
  if state.movesJob != NoJob: discard state.jobs.cancel(state.movesJob)
  if state.leapJob != NoJob: discard state.jobs.cancel(state.leapJob)
  if state.cutJob != NoJob: discard state.jobs.cancel(state.cutJob)
  if state.spsJob != NoJob: discard state.jobs.cancel(state.spsJob)
  if state.recJob != NoJob: discard state.jobs.cancel(state.recJob)
  state.recJob = NoJob
  state.stopShotTraces()
  state.recHave = false
  state.recWhy = ""
  if state.vfJob != NoJob: discard state.jobs.cancel(state.vfJob)
  state.vfJob = NoJob
  state.vfLists.setLen 0
  state.moveQueue.setLen 0
  state.leapQueue.setLen 0
  state.moveBases.setLen 0
  for x in state.survey.loading:
    if x.session == NoSession:
      discard state.jobs.cancel(x.job, force = true)
      state.survey.droppedLoads.add x.job

proc closeSessionFiles(state: var AppState) =
  for o in state.opening.mitems: o.unwanted = true
  state.reopens.setLen 0 # a file cut short is not shown again in the next project
  state.watchOpen()
  while state.sessions.len > 0: state.closeSession(state.sessions.high, quiet = true)

proc clearSessionMap(state: var AppState) =
  state.dropUnderlays()
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.layers.len:
    if state.survey.layers.layers[i].origin == loSurveyFile:
      ids.add state.survey.layers.layers[i].id
  for id in ids: discard state.survey.layers.remove(id)
  state.followMap()
  state.survey.surveyCount.forget()

proc forgetSurveyDraft*(state: var AppState) =
  ## Forgets the edits made in Import survey and the files still waiting for it.
  state.surveyDraft.forget()
  state.surveyDoor.forget()

proc clearSession(state: var AppState) =
  state.namedFiles.cancel(state.jobs)
  state.browseDrop.cancel(state.jobs)
  state.showFound = NoPanel
  state.dropShotLogs()
  state.cancelSessionWork()
  state.closeSessionFiles()
  state.forgetSurveyDraft()
  state.clearSessionMap()

proc releaseLock(state: var AppState) =
  # Lets the project's lock go, on a job (a close on a share may wait).
  if state.project.lock.locked:
    discard state.jobs.submit(JobSpec(title: "Let the project go", lane: jlInteractive,
      cancellable: false), unlockWork(stageRelease(state.project.dir, state.project.lock)))
    state.project.lock = FileLock()

proc dropHeld*(state: var AppState; follow = true) =
  ## Restores the document's reference, roles and other values held for this run.
  ## With `follow`, refreshes files affected by dropped trace rules or station moves.
  state.project.vib.dropOverrides()
  state.shotTable.dropRunLayout()
  let moves = state.moveOverlay.on
  let rules = state.ruleOverlay.on
  state.moveOverlay.on = false
  reset state.ruleOverlay
  state.subfolderOverlay.on = false
  state.patternOverlay.on = false
  state.textOverlay.on = false
  state.binaryOverlay.on = false
  state.auxOverlay.on = false
  state.sensorOverlay.on = false
  state.vibProfileOverlay.on = false
  state.vibWeightsOverlay.on = false
  state.keptUndo.setLen 0
  state.keptRedo.setLen 0
  if not follow:
    inc state.project.stationMovesRevision, ord(moves)
    return
  if rules:
    inc state.rulesRevision
    for j in 0 ..< state.panels.len:
      if state.shownTraces(j)[0] >= 0: state.resample(j, relevel = true)
  if moves: state.followMoves(false)

proc loadReferences*(state: var AppState; folder: string) =
  ## Reads the archive in `folder`, off this thread.
  if folder.len == 0: return
  discard state.jobs.submit(JobSpec(title: "Read the reference archive", lane: jlInteractive),
    listWork(folder, state.inbox.poster))

proc useArchive(state: var AppState; folder: string) =
  state.refsHome = folder
  state.refs = ReferenceIndex()
  state.refsLoaded = false
  inc state.refsRev
  state.loadReferences(state.refsHome)

proc resetProjectWindows(state: var AppState) =
  state.clearProjectPlots()
  state.compare.dropCompare()
  state.plotBook = PlotBookState()
  if state.windows != WindowBook() or state.keptWindows != WindowBook():
    state.windows = WindowBook()
    state.keptWindows = WindowBook()
    inc state.windowsRev
  state.layoutSaved = state.layoutRev
  state.layoutOnDisk = false
  # the project's sizes do not linger after it closes. Not a layout save.
  state.clearMapLayerChoices()
  state.adoptLoadedMap()

proc forgetFolderCopy(state: var AppState) =
  inc state.folderCopySerial # a look still on its way for the closed project is dropped
  state.folderCopyState = ""
  state.folderCopyPending = false
  state.folderCopyAt = ""
  state.folderCopySize = ""
  state.localAt = ""

proc leaveProject(state: var AppState; dropOldJoins: DropOldJoins) =
  # Hand pending edits to the old store before releasing the project lock.
  template p: untyped = state.project
  state.cancelShotStores()
  state.saveProject()
  state.keepPlots()
  if state.layoutSaved != state.layoutRev: state.saveArrangement()
  state.crs.voidCrsAsks()
  state.jobCounts.leavePreview(state.jobs)
  state.clearSession()
  state.forgetFileMemory(dropOldJoins)
  state.resetDerived()
  state.profileNoteAt = MonoTime()
  state.profileNoteBase = VibQcProfile()
  for job in [p.surveyJob, p.lookJob, p.originalsJob]:
    if job != NoJob: discard state.jobs.cancel(job, force = true)
  state.survey.dropHeldAsk() # a leave does not wait for its answer
  state.dbFind.drop()
  state.releaseLock()
  state.useArchive(if state.recordsHome.len > 0: referencesFolder(state.recordsHome) else: "")
  state.resetProjectWindows()
  let (job, jobDir, jobBy) = (p.job, p.jobDir, p.jobBy)
  state.project = ProjectState(job: job, jobDir: jobDir, jobBy: jobBy, surveyJob: NoJob,
    lookJob: NoJob, originalsJob: NoJob, revision: p.revision + 1,
    stationMovesRevision: p.stationMovesRevision + 1)
  state.dropHeld(follow = false)
  state.forgetSaves()
  inc state.rulesRevision # (none now)
  state.importReopenOnClose = false
  state.forgetFolderCopy()

type SessionCarry = object
  moves: StationMoves
  rules: TraceRules
  sensors: SensorTable
  droppedMoves, droppedRules: int

proc handOverSession(state: var AppState; d: SwitchDisposition;
    dropOldJoins: DropOldJoins): SessionCarry =
  template doc: untyped = state.project.doc
  result = SessionCarry()
  case d
  of swStay: discard
  of swLeave, swReplaceOpen, swReplaceNew: state.leaveProject(dropOldJoins)
  of swUserRecords:
    state.leaveProject(dropOldJoins)
    state.adoptRecords(dropOldJoins)
  of swFirstOpen:
    state.saveProject()
    state.clearSession()
    state.forgetFileMemory(dropOldJoins)
    result = SessionCarry(droppedMoves: doc.stationMoves.len, droppedRules: doc.traceRules.len)
  of swFirstNew:
    state.forgetSurveyDraft()
    # Pending edits go to the user's database. Only the lists and sensors follow the files.
    state.forgetFileMemory(dropOldJoins)
    result = SessionCarry(moves: doc.stationMoves, rules: doc.traceRules, sensors: doc.sensors)

proc reloadVendorMaps*(state: var AppState; loud = false; prepare = "") =
  ## Reads vendor maps on the peeks lane so a stalled folder cannot hold up project opening.
  ## Repeated results are quiet unless requested (`loud`).
  state.vendor.loud = loud
  inc state.vendor.asked
  state.vendor.job = state.jobs.submit(JobSpec(title: "Read the vendor header maps",
    lane: jlPeeks),
    vendorWork(state.vendorFolders, state.vendor.asked, state.inbox.poster, prepare))

func projectCloseDisposition(state: AppState): CloseDisposition =
  closeDisposition(state.inProject, state.projectGap.isDefault(state.project.dir),
    state.surveyWorkRuns, state.relaunch.on)

proc projectCloseRefusal*(state: AppState): string =
  ## Why an agent's Close project would be refused while work writes, or empty when
  ## Close can go ahead or the default project would stay open.
  if state.projectCloseDisposition.leaves:
    result = state.leaveRefusal(Command(kind: ckCloseProject, origin: coAgent))

proc closeProject*(state: var AppState; cmd: Command; dropOldJoins: DropOldJoins) =
  ## `ckCloseProject`: leaves the open project for the default one, here or by a
  ## new start of the program, or once survey work ends (`closeDisposition`). The
  ## default project stays open. A close that leaves may be held for the user's
  ## answer, or refused for an agent, first (`holdsLeave`).
  let d = state.projectCloseDisposition
  if d.leaves and state.holdsLeave(cmd): return
  case d
  of ccNotOpen: state.ignore(cmd, "no project is open")
  of ccDefault:
    state.log.add(sevInfo, "project", "The default project stays open: it is the one " &
      "open when no other is.")
  of ccDefer:
    state.survey.surveyLeave.deferClose(cmd)
    state.log.add(sevInfo, "project", "Closes once survey work ends") # D531
  of ccRestart: # a new start opens the default project (D344, D368)
    if state.relaunch.request("", cmd.origin, state.log):
      state.change(cmd.origin, s): s.lastProject = ""
  of ccHere:
    let name = state.project.doc.name
    let action = switchDisposition(state.inProject, created = false, restoreUser = true,
      switchRecords = true)
    discard state.handOverSession(action, dropOldJoins)
    state.change(cmd.origin, s): s.lastProject = ""
    state.log.add(sevInfo, "project", "Closed the project " & name & ".")
    state.vendor.choice = VendorChoice()
    state.reloadVendorMaps()
    state.openDefault(cmd.origin)

proc projectFolder*(state: var AppState; cmd: Command) =
  ## `ckProjectFolder`: a data folder added, removed or re-pointed.
  template p: untyped = state.project
  if p.dir.len == 0:
    state.ignore(cmd, "no project is open")
    return
  if state.refuseBelowKeep(cmd): return
  let path = if cmd.folderPath.len > 0: canonical(cmd.folderPath) else: ""
  case cmd.folderAction
  of faAdd:
    let why = state.addFolderRefusal(path)
    if why.len > 0:
      state.ignore(cmd, why)
      return
    p.doc.data.add placeOf(p.dir, path)
    state.log.add(sevInfo, "project", path & " is a data folder of the project " & p.doc.name &
      " now.")
  of faRemove:
    let at = p.doc.findDataFolder(p.folders, cmd.folderPath, path)
    if at < 0:
      state.ignore(cmd, (if path.len == 0: "no folder was named" else:
        path & " is not a data folder of the project"))
      return
    let was = p.doc.dataFolderPlace(p.folders, at)
    p.doc.data.delete(at)
    if at < p.folders.len: p.folders.delete(at)
    p.doc.lastFolder = lastFolderAfterRemove(p.doc.lastFolder, at)
    state.log.add(sevInfo, "project", was & " is no longer a data folder of the project " &
      p.doc.name & " (nothing in it was changed).")
  of faLocate:
    let at = p.doc.locateFolder(cmd.folderWas)
    if at < 0 or path.len == 0:
      state.ignore(cmd, "the project has no data folder " & cmd.folderWas)
      return
    if p.dir.isInside(path) or path.isInside(p.dir):
      state.ignore(cmd, "a project's data folder cannot hold the project, nor be inside it")
      return
    let moved = p.doc.relocateDataFolder(p.folders, at, p.dir, path)
    state.log.add(sevInfo, "project", p.doc.data[at].displayName & " is at " & path & " now" &
      (if moved > 0: "; " & $moved & " more data " & (if moved == 1: "folder that was" else:
        "folders that were") & " beside it " & (if moved == 1: "is" else: "are") &
        " looked for beside it there" else: "") & ".")
  state.projectChanged()
  state.lookAgain()

proc relaunchOnProjectChange*(state: var AppState; on: bool) {.inline.} =
  ## With `on`, Project > Open, New and Close, asked with a project open, ask for a new
  ## start of the program in the chosen project (`relaunchWanted`) instead of changing it
  ## here. Open checks the folder on a job before asking. Off, the project changes here.
  state.relaunch.turn(on)

proc replyBeforeOpen*(state: var AppState; job: JobId) {.inline.} =
  ## Makes this Open inspection await its socket reply before requesting a restart.
  state.relaunch.replyBeforeOpen(job)

proc finishOpenReply*(state: var AppState; job: JobId; answered: bool) {.inline.} =
  ## Completes the checked Open after the server accepts or drops its reply.
  state.relaunch.finishOpenReply(job, answered, state.log)

proc cancelOpenCheck*(state: var AppState) =
  ## Cancels the socket Open still waiting for its project check in `commandAnswer`.
  let job = state.project.job
  discard state.jobs.cancel(job)
  state.project.job = NoJob
  state.finishOpenReply(job, false)

proc releaseOpenLock(state: var AppState; dir: string; lock: FileLock) =
  discard state.jobs.submit(JobSpec(title: "Let the project go", lane: jlInteractive,
    cancellable: false), unlockWork(stageRelease(dir, lock)))

proc bindProject(state: var AppState; news: var ProjectNews; by: CommandOrigin;
    dropOldJoins: DropOldJoins) =
  template p: untyped = state.project
  let dir = news.dir
  p = ProjectState(dir: dir, doc: move news.doc, lock: news.lock, owner: news.owner,
    folders: move news.folders, by: by,
    surveyJob: NoJob,
    lookJob: NoJob, originalsJob: NoJob, job: NoJob, revision: p.revision + 1,
    stationMovesRevision: p.stationMovesRevision + 1)
  p.doc.store = StoreInfo()
  state.dropHeld()
  state.crs.voidCrsAsks()
  state.jobCounts.leavePreview(state.jobs)
  state.forgetSaves()
  inc state.rulesRevision # (the project's rules are another list now)
  state.dbFind.offer(dir, move news.found, state.recordsHome, state.recordsPath)
  state.adoptRecords(dropOldJoins)

proc applyCarry(state: var AppState; carry: SessionCarry) =
  template p: untyped = state.project
  if carry.moves.len > 0:
    p.doc.stationMoves = carry.moves # (the open files already follow them)
    inc p.stationMovesRevision
    state.projectChanged()
  if carry.rules.len > 0:
    p.doc.traceRules = carry.rules
    state.projectChanged()
  if carry.moves.len > 0 or carry.rules.len > 0: state.writeLists(BothLists)
  if carry.sensors.len > 0:
    p.doc.sensors = carry.sensors
    state.projectChanged()
  inc p.revision

proc takeProjectLayout(state: var AppState; news: var ProjectNews; d: SwitchDisposition) =
  if news.layoutFound:
    if news.layout.len > 0:
      state.loaded = Layout(imgui: news.layout, windows: news.windows)
      inc state.loads
      state.arrangement = news.layout
    state.takeWindows(news.windows)
    state.layoutSaved = state.layoutRev
  elif state.arrangement.len > 0:
    state.takeWindows(WindowBook())
    inc state.layoutRev # the windows as they are, the project's own from now on
    state.layoutAt = getMonoTime()
  else:
    state.takeWindows(WindowBook())
  state.layoutOnDisk = news.layoutFound
  if d != swFirstNew:
    state.restoreProjectPlots(move news.plots, news.startup.isSome)

proc reportProject(state: var AppState; news: ProjectNews; carry: SessionCarry) =
  template p: untyped = state.project
  let dir = news.dir
  if state.reportProjectOpenProblems(news.problems, news.retiredCsv): state.projectChanged()
  if p.doc.hasVibProfile and p.doc.vibProfile.hundredConflict.len > 0:
    state.log.add(sevWarning, "project", p.doc.vibProfile.hundredConflict)
  state.vendor.choice = p.doc.vendorChoice
  state.reloadVendorMaps()
  state.log.add(sevInfo, "project", (if news.created: "Made the project " else:
    "Opened the project ") & p.doc.name & " (" & dir & ")" &
    ".")
  state.askFolderCopy()
  state.log.sayCarried(carry.moves.len, carry.rules.len, carry.droppedMoves, carry.droppedRules,
    p.doc.fileMoves, p.doc.fileRules,
    not isProjectId(p.doc.id))

proc checkProjectFolders(state: var AppState): string =
  # Warns about moved data folders; returns the first folder found, or ''.
  template p: untyped = state.project
  var missing: seq[string] = @[]
  result = ""
  for i, f in p.folders:
    if f.state == psFound and result.len == 0: result = f.path
    elif f.state == psMissing and i < p.doc.data.len: missing.add p.doc.data[i].displayName
  if missing.len > 0:
    state.log.add(sevWarning, "project", "The data " & (if missing.len == 1: "folder " &
      missing[0] & " is" else: "folders " & missing.join(", ") & " are") & " not where the " &
      "project last found " & (if missing.len == 1: "it" else: "them") & ": Locate... in the " &
      "Project window says where " & (if missing.len == 1: "it is" else: "they are") & " now.")

proc restoreProjectSurvey(state: var AppState; first: string; by: CommandOrigin) =
  if first.len > 0:
    # the folder the Files panel listed last in this project, else its first data folder
    # (the scan finds out whether the last one is still there)
    let start = state.project.lastFolderStart(first)
    state.lastFolderTried = (start, if start != first: first else: "")
    state.startListing(@[start], start, "", by)
  if state.recordsPath != state.userRecordsPath: state.askHeldSurvey()

proc adoptProject(state: var AppState; news: var ProjectNews; by: CommandOrigin;
    d: range[swFirstOpen..swReplaceNew]; isDefault: bool; dropOldJoins: DropOldJoins) =
  let dir = news.dir
  var wasMarks: seq[(string, string)] = @[]
  for j, s in state.sessions:
    if not s.derived:
      wasMarks.add (s.diskPath, state.marksKeyOf(j))
  let carry = state.handOverSession(d, dropOldJoins)
  state.survey.setMapUnits(JoinUnits())
  state.bindProject(news, by, dropOldJoins)
  state.applyCarry(carry)
  state.useArchive(referencesFolder(dir))
  if not isDefault: # what is opened when nothing else is remembered
    state.change(by, s):
      s.recentProjects.addRecent(dir, MaxRecent)
      s.lastProject = dir
  state.takeProjectLayout(news, d)
  state.reportProject(news, carry)
  let first = state.checkProjectFolders()
  case d
  of swFirstOpen, swReplaceOpen: state.restoreProjectSurvey(first, by)
  of swFirstNew:
    state.queueOpenMoves()
    state.dropShotLogs()
  of swReplaceNew: state.queueOpenMoves()
  # The project's edits are in place. An open file whose marks are not those its
  # correlated view was made with is asked for again, as a mark changed by hand.
  for (path, was) in wasMarks:
    let oi = state.originIndex(path)
    if oi >= 0 and state.marksKeyOf(oi) != was:
      state.askCorrelateAgain(path)
  state.loadProjectUnderlays()

proc takeOpened*(state: var AppState; m: sink Msg; dropOldJoins: DropOldJoins) =
  ## A project opened (or made) by its job: the session becomes its own. One that
  ## cannot be written is not adopted: the previous project stays, as when the
  ## document is missing, and the log and the status line say why. Startup has already
  ## handled any fallback on its job.
  ## `dropOldJoins` supplies the join cleanup for project leave and records handover.
  template p: untyped = state.project
  template news: untyped = m.news
  case openArrival(current = m.job == p.job, locked = news.lock.locked,
      failed = news.failure.len > 0, refused = news.refusal.len > 0,
      surveyBusy = state.surveyWorkRuns)
  of oaIgnore: return
  of oaUnlock:
    state.releaseOpenLock(news.dir, news.lock)
    return
  of oaDefer:
    state.survey.surveyLeave.deferOpen(move m)
    return
  of oaSettle: discard
  p.job = NoJob
  let made = state.relaunch.tookMade(m.job) # opened by the new start, not here
  let by = p.jobBy
  let dir = news.dir
  let isDefault = state.projectGap.isDefault(dir)
  state.projectGap.answered()
  if not isDefault: state.openRefusal = "" # the default opened instead keeps saying why
  let sentence = refusedOpen(news.doc.name, dir, news.lock, news.doc.version, news.owner)
  let outcome = openOutcome(news.failure, news.refusal, sentence, news.lock.locked, made)
  case outcome
  of ooFailed:
    let reason = state.projectGap.failureWords(dir, news.failure, news.created)
    state.newProjectAttempt.finish(m.job, reason)
    state.openFailed(reason, not isDefault)
    return
  of ooRefused:
    state.newProjectAttempt.finish(m.job, news.refusal)
    state.openFailed(news.refusal, not isDefault, refused = true)
    return
  of ooRefuse, ooUnlockAndRefuse:
    if outcome == ooUnlockAndRefuse: state.releaseOpenLock(dir, news.lock)
    state.newProjectAttempt.finish(m.job, sentence)
    state.openFailed(sentence, not isDefault, refused = true)
    return
  of ooRelaunch:
    state.newProjectAttempt.finish(m.job, "")
    state.releaseOpenLock(dir, news.lock)
    state.relaunch.made(dir, news.doc.name, by, state.log)
    return
  of ooAdopt:
    state.newProjectAttempt.finish(m.job, "")
  let action = switchDisposition(state.inProject, news.created, restoreUser = false,
    switchRecords = false)
  state.adoptProject(news, by, action, isDefault, dropOldJoins)

proc takeProject*(state: var AppState; m: sink Msg; dropOldJoins: DropOldJoins) =
  ## Takes a project job's reply. Survey restore goes to the survey flow.
  ## `dropOldJoins` supplies the join cleanup for opening or restoring.
  case m.news.kind
  of pnInspected:
    case inspectionReply(current = m.job == state.project.job, problem = m.news.openProblem)
    of idIgnore: discard
    of idRefused:
      state.project.job = NoJob
      state.openFailed(m.news.openProblem, false, refused = true)
    of idReady:
      state.project.job = NoJob
      state.openRefusal = ""
      state.relaunch.inspected(m.job, m.news.dir, state.project.jobBy, state.log)
  of pnOpened:
    let disposition = startupReply(current = m.job == state.project.job,
      startup = m.news.startup.isSome, failed = m.news.failure.len > 0, hasDir = m.news.dir.len > 0)
    case disposition
    of soOrdinary: discard
    of soFailed:
      state.openFailed(m.news.failure, false, refused = true)
      state.project.job = NoJob
      state.projectGap.abandonOpen()
      return
    of soEmpty, soOpened:
      let start = m.news.startup.get
      if not start.useOrigin: state.project.jobBy = coWindow
      if start.refusal.len > 0: state.openFailed(start.refusal, false)
      state.projectGap.browseFirst(start.files, start.quiet)
      if disposition == soEmpty:
        state.project.job = NoJob
        state.projectGap.answered()
        return
    state.takeOpened(move m, dropOldJoins)
  of pnSurvey: state.takeRestored(move m, dropOldJoins)
  of pnLooked:
    template p: untyped = state.project
    if m.job == p.lookJob and m.news.dir == p.dir:
      p.lookJob = NoJob
      p.folders = move m.news.folders
      inc p.revision
  of pnOriginals:
    template p: untyped = state.project
    if m.job == p.originalsJob and m.news.dir == p.dir:
      p.originalsJob = NoJob
      p.originals = move m.news.originals
      # An original whose time moved but whose hash still matches: the new
      # time is recorded, so that no later open reads it whole again.
      for i, o in p.originals:
        if i < p.doc.survey.len:
          if o.confirmed and p.doc.survey[i].modified != o.modified:
            p.doc.survey[i].modified = o.modified
            state.projectChanged()
          elif o.readChanged and p.doc.survey[i].changedModified != o.modified:
            # found changed by reading it whole: not read again until it moves
            p.doc.survey[i].changedModified = o.modified
            state.projectChanged()
      inc p.revision
      state.reviewOriginals()

proc endProjectWork*(state: var AppState; job: JobInfo): bool =
  ## Handles an ended project job whose reply did not clear it, and returns true
  ## if the job belongs to the project. Keeps a deferred open pending. An open
  ## that ended without a reply is answered as one refused.
  template p: untyped = state.project
  result = true
  if job.id == p.job:
    let reason = case openJobEnd(state.survey.surveyLeave.hasOpen, job.state)
      of oeDeferred: return
      of oeFailed: job.error
      of oeCancelled: "the open was cancelled"
    p.job = NoJob
    discard state.relaunch.tookMade(job.id)
    state.projectGap.answered()
    let sentence = state.projectGap.failureWords(p.jobDir, reason)
    state.newProjectAttempt.finish(job.id, sentence)
    state.openFailed(sentence, not state.projectGap.isDefault(p.jobDir))
  elif job.id == p.surveyJob:
    p.surveyJob = NoJob
    if job.state in {jsFailed, jsCancelled}:
      p.survey = if not p.geometry.isNil: srLoaded
                 elif job.state == jsFailed: srFailed
                 else: srNone
      p.surveyNote = job.error
      inc p.revision
      if job.state == jsFailed:
        state.log.add(sevError, "project", "The project's survey: " & job.error & ".")
      else: state.log.add(sevInfo, "project", job.spec.title & " was cancelled.")
      state.drainProjectMoves()
  elif job.id == p.lookJob: p.lookJob = NoJob
  elif job.id == p.originalsJob:
    p.originalsJob = NoJob
    if job.state == jsFailed:
      state.log.add(sevWarning, "project", "The survey's original files could not be looked " &
        "at: " & job.error & ".")
  else: result = false
