## What one frame of the main window draws: the menu, the toolbar, each docked
## window that is shown, a floating window, a modal, the Aux window and the
## status line. The frame loop calls `drawUi` and `mark`, and reads `stopAsked`
## when Ctrl+C was pressed in the console.

import std/[atomics, math, options, os, sequtils, strutils]
import imguin/cimgui
import ../../core/[agentask, filesystem, log, state, watchdog]
from ../../core/editmarks import shiftWords
import ../../remote/control
import ../../view/[editwait, jobstatus, vibfolderwords]
import aboutbox, auxmarkmenu, chrome, clearjobcounts, clearshotlog, clearsurvey, cmpgatherui,
  comparewindow, cutgatherdialog, dbfinddialog, dropzone, filelist, headerswindow, icons,
  importdb,
  jobswindow, joindialog, layoutflow, leapdialog, leavedialog, lookstate, mapwindow,
  memorywindow, menus, messages, missingwindow, notices, outputwindow, plotwindows,
  projectdbswindow, projectwindow, qualitywindow, recordlist, references, reopendialog,
  ruleswindow, settingswindow, shell, shortcutswindow, shotimportmap, shotlogwindow,
  spectrumwindow, style, tracepanel, trayflow, unseen, vibfolderwindow, windows
import quitflow, uistate, uievents

var stopAsked*: Atomic[bool] ## Ctrl+C was pressed in the console (`RunOptions.tray`)

proc drawQuestion(ui: var Ui) =
  ## The question of a quit or a project change held for writing work.
  let asking = ui.quit.asking or ui.core.leaveAsking
  case drawLeaveAsk(asking, (if asking: ui.core.writingWork else: @[]), ui.marks)
  of lcNone: discard
  of lcGoOn:
    if ui.quit.asking: ui.endRun(ui.quit.reason)
    else: ui.core.answerLeave(true)
    ui.quit.dismiss()
  of lcStay:
    stopAsked.store(false) # a later Ctrl+C asks again
    ui.quit.dismiss()
    ui.core.answerLeave(false)

# ------------------------------------------------------------------- frame --

template mark*(ui: var Ui; part: string; idle = false) =
  ## Starts the part of the frame named `part` for the watchdog; `idle` when
  ## the thread waits in it.
  when FrameWatchdogOn:
    ui.dog.phase(part, waiting = idle)


func shownSignatureFile(st: AppState): int =
  ## The session of the vibrator signature file the Seismic window shows; -1 for none.
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0 and st.sessions[i].isSignature: i else: -1

func signatureWord(st: AppState): string =
  ## "dat" or "vib" for a signature file shown; "" for any other.
  let i = st.shownSignatureFile
  if i < 0: "" elif st.sessions[i].signature.kind == sgDat: "dat" else: "vib"

func pairNameOf(st: AppState): string =
  ## The other file of the sweep shown, by name; "" when unknown.
  let i = st.shownSignatureFile
  if i >= 0: st.partnerOf(st.sessions[i].path).extractFilename else: ""

const auxId = "aux" ## the Aux window's ImGui ID: "###aux"

proc showAsked(ui: var Ui; asked: PanelOutput) =
  ## Brings forward the window a plot window asked for.
  if asked.showTraceEdits: ui.windows.bringForward(awHeaders)
  if asked.showSensors: ui.project.openSensors()

proc drawAux(ui: var Ui) =
  ## The Aux window: its open state is kept in step with the core's (`ckAuxWindow`: what the
  ## View > Windows tick, or an agent, changed), then its plot is drawn, with its marks named
  ## "aux.<what>" and its pointer reading and commands taken as the Seismic window's.
  let open = ui.core.auxOpen
  if open != ui.auxSeen:
    ui.auxSeen = open # the core changed it (an agent): the window follows
    if open: ui.windows.bringForward(awAux) else: ui.windows.hide(awAux)
  elif ui.windows.shows(awAux) != open:
    ui.core.apply Command(kind: ckAuxWindow, onScreen: ui.windows.shows(awAux))
    ui.auxSeen = ui.core.auxOpen
  let k = ui.core.auxIndex
  if not ui.windows.shows(awAux) or k < 0: return
  ui.windows.beforeDrawing(awAux)
  let before = ui.marks.len
  var aux = ui.auxTrace.drawTracePanel(auxId, ui.core, ui.core.panels[k].id, ui.look.theme,
    ui.look.fonts, ui.marks)
  for i in before ..< ui.marks.len:
    if ui.marks[i][0].startsWith("plot."): ui.marks[i][0] = "aux." & ui.marks[i][0].substr(5)
  if aux.pick.found or aux.pick.inside:
    ui.pick = aux.pick
    if ui.pick.found and ui.pick.trace >= 0:
      let shown = ui.core.shownFile(ui.core.findPanel(MainPanel))
      if shown >= 0:
        let (has, f) = ui.core.shownOwnAt(ui.core.sessions[shown].path, ui.pick.trace)
        if has: ui.pick.filterNote = filterWords(f)
        let ms = ui.core.shownShift(ui.core.sessions[shown].base + ui.pick.trace)
        if ms != 0.0: ui.pick.shiftNote = shiftWords(ms)
        ui.pick.ruleNote = ui.core.traceRuleWords(ui.core.sessions[shown].base +
          ui.pick.trace).join("; ")
  for n in aux.notes:
    ui.say(n, mlWarning)
  for c in aux.commands.mitems:
    ui.core.apply move c
  ui.showAsked(aux)

proc handOver(ui: var Ui; files: FileListOutput) =
  ## Passes on what is neither a command nor a setting: the survey files a user opened and
  ## the Files row they chose, offered to Import survey, and what the Files window's
  ## coordinate-system chooser wants.
  var paths = ui.core.takeSurveyOffers()
  if files.surveyPath.len > 0: paths.add files.surveyPath
  ui.join.offer(paths)
  if files.needCatalog: ui.core.needCrsCatalog()
  if files.crsCode.len > 0: ui.core.chooseWaitingCrs(files.crsCode)

proc drawMessages(ui: var Ui; actions: var set[MenuAction]) =
  ## The Messages window when it is shown (brought forward for a new ask), and
  ## what it has in sight taken off the status bar's unseen errors.
  var errorSeen = -1
  let asks = ui.core.openAsks
  if asks.len == 0: ui.askSeen = ""
  elif asks[^1].id != ui.askSeen:
    # a new ask: Messages comes forward, but does not take the keyboard from a text box
    ui.askSeen = asks[^1].id
    if igGetIO_Nil().WantTextInput: ui.windows.reveal(awMessages)
    else: ui.windows.bringForward(awMessages)
  if ui.windows.shows(awMessages):
    ui.windows.beforeDrawing(awMessages)
    let log = ui.logView.draw(ui.core.log, messagesTitle, ui.look.theme, ui.core.settings.messages,
      asks, ui.marks)
    errorSeen = log.errorSeen
    if log.changed:
      var s = ui.core.settings
      s.messages = log.view
      ui.core.apply Command(kind: ckSettings, settings: s)
    if log.askChoice != aaNone:
      let said = ui.core.answer(log.askId, log.askChoice)
      if said.len > 0: ui.say(said, mlWarning)
    if log.exportLog: actions.incl maExportLog
    if log.showPath.len > 0:
      ui.core.apply Command(kind: ckShowTrace, panel: MainPanel, path: log.showPath,
        traceIndex: log.showTrace, recordIndex: log.showRecord)
  ui.unseen.catchUp(ui.core.log, errorSeen)

proc showErrors(ui: var Ui) =
  ## The status bar's error line was clicked: Messages in front at the newest
  ## error, the errors shown, and the line gone.
  ui.windows.bringForward(awMessages)
  ui.logView.showNewestError()
  ui.unseen.seeAll()
  if sevError in ui.core.settings.messages.hidden:
    var s = ui.core.settings
    s.messages.hidden.excl sevError
    ui.core.apply Command(kind: ckSettings, settings: s)

proc drawUi*(ui: var Ui): set[MenuAction] =
  ## Draws one frame of the main window and returns the menu actions the
  ## frame loop applies between frames: the menu, the toolbar, each docked
  ## window that is shown, a floating window, a modal, the Aux window and
  ## the status line.
  ui.marks.setLen 0
  if not ui.windows.shows(awRules): ui.rules.hidden()
  let shownAt = ui.core.shownFile(ui.core.findPanel(MainPanel))
  template e: untyped = ui.core.editsOf(ui.core.findPanel(MainPanel))
  let gather = shownAt >= 0 and ui.core.sessions[shownAt].gathered # (its steps are its files')
  let outputWhy = ui.core.outputProblem
  let activeJobs = ui.core.jobs.active
  var menuInput = MenuInput(jobsRunning: activeJobs.len,
    undo: (if gather: ui.core.gatherSteps(ui.core.sessions[shownAt].path).undo else: e.undoText),
    redo: (if gather: ui.core.gatherSteps(ui.core.sessions[shownAt].path).redo else: e.redoText),
    edited: not e.isEmpty, editedName: (if shownAt >= 0: ui.core.sessions[shownAt].name
    else: ""),
    editsWait: (if shownAt >= 0: ui.core.editsWaitTip(ui.core.sessions[shownAt].path) else: ""),
    gatherEditsWhy: (if gather: GatherReadOnly else: ""),
        memoryShown: ui.memory.shown, themes: ui.look.themes, theme: ui.look.selected,
    follows: DefaultThemeNames[resolveTheme(ui.look.choice, ui.look.system)],
    recent: ui.core.settings.recentFiles, recentFolders: ui.core.settings.recentFolders,
    canClose: shownAt >= 0, canReopen: shownAt >= 0 and not gather, layouts: ui.core.layouts,
    signature: signatureWord(ui.core), pairName: pairNameOf(ui.core),
    keepsLayouts: ui.layout.keepsLayouts, followLatest: ui.core.settings.files.followLatest,
    agentOn: ui.agent.running, agentSocket: ui.agentSocket,
    prepareNext: ui.core.settings.files.prepareNext,
    shown: {AppWindow.low .. AppWindow.high} - ui.windows.hidden,
    seismicName: ui.core.windowTitle(MainPanel), joinShown: ui.join.shown,
    surveyImported: ui.core.surveyInEffect,
    clearJobsWhy: clearRefusal(ui.core.jobCounts.writing, ui.core.inProject),
    trayIcon: ui.core.settings.tray.icon, trayMinimize: ui.core.settings.tray.minimize,
    trayProblem: ui.tray.problem, trayAvailable: trayShown(),
    canPlot: ui.core.plotsCanOpen(MainPanel), plotTraces: ui.core.selectedIn(shownAt),
        recentProjects: ui.core.settings.recentProjects,
    projectName: (if ui.core.inProject: ui.core.project.doc.name else: ""),
    vendorMaps: ui.core.vendorLoad.maps.mapIt(it.name),
    vendorChoice: ui.core.vendorChoice.choiceWords,
    projectShown: ui.project.shown, projectDbsShown: ui.projectDbs.shown,
    archiveShown: ui.refs.shown, idleDraw: ui.core.settings.idleDraw,
    compareShown: ui.core.compareOpen, firstBreaksOn: ui.core.breaksOn(MainPanel),
    templateOnlyOn: ui.core.templateView(ui.core.findPanel(MainPanel)).on,
    templateAvailable: ui.core.templateView(ui.core.findPanel(MainPanel)).available,
    outputReady: outputWhy.len == 0, outputWhy: outputWhy,
    cutWhy: ui.core.cutMenuProblem(), shotLogsLoaded: ui.core.shotTableListed,
        shotTableSession: ui.core.shotTableState.session, shotLogFocused: ui.shotLog.takesUndo,
    rulesFocused: ui.rules.focused,
    backupBusy: ui.core.backupRunning,
    importBusy: ui.core.importRunning,
    folderCopyWhy: ui.core.folderCopyWhy)
  let menu = drawMainMenu(menuInput, ui.marks)
  if menu.toggleIdleDraw: ui.toggleIdleDraw()
  if menu.projectMenu: ui.core.refreshFolderCopy()
  if menu.newPlot:
    ui.core.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: menu.newPlotView)
  if menu.openProject.len > 0:
    ui.core.apply Command(kind: ckOpenProject, projectPath: menu.openProject)
  if menu.vendorMap.len > 0:
    ui.core.apply Command(kind: ckVendorMap, vendorMap: menu.vendorMap)
  if menu.backupDatabase:
    ui.core.apply Command(kind: ckBackupDatabase)
  if menu.importDatabase:
    ui.importDb.ask(ui.core.importQuestion())
  if menu.projectDatabases:
    if ui.projectDbs.shown: ui.projectDbs.shown = false else: ui.projectDbs.open()
  if menu.toggleAgent: ui.toggleAgent()
  if menu.toggleTrayIcon or menu.toggleTrayMinimize:
    var s = ui.core.settings
    if menu.toggleTrayIcon: s.tray.icon = not s.tray.icon
    if menu.toggleTrayMinimize: s.tray.minimize = not s.tray.minimize
    ui.core.apply Command(kind: ckSettings, settings: s)
  if menu.loadLayout.len > 0:
    ui.core.apply Command(kind: ckLoadLayout, docPath: menu.loadLayout)
  result = menu.actions
  ui.look.followMenu(ui.core, menu)
  if menu.openRecent.len > 0:
    ui.core.apply Command(kind: ckShowFile, panel: MainPanel, path: menu.openRecent,
      listFolder: true)
  if menu.browseRecent.len > 0:
    ui.core.apply Command(kind: ckBrowse, paths: @[menu.browseRecent], showFirst: true)
  if menu.clearRecent:
    var s = ui.core.settings
    s.recentFiles.setLen 0
    s.recentFolders.setLen 0
    ui.core.apply Command(kind: ckSettings, settings: s)
  let p = ui.core.project
  let bar = drawToolbar(ui.look.theme, ui.marks, menuInput, ProjectBar(
    open: ui.core.inProject, name: p.doc.name, path: p.dir,
    dataFolders: p.doc.data.len, surveyFiles: p.doc.survey.len))
  for w in menu.pickedWindows + bar.pickedWindows: ui.windows.picked(w)
  if menu.toggleJoin or bar.toggleJoin:
    if ui.join.shown: ui.join.close(ui.core) else: ui.join.open()
  result.incl bar.actions
  if bar.openProject.len > 0:
    ui.core.apply Command(kind: ckOpenProject, projectPath: bar.openProject)
  if bar.vendorMap.len > 0:
    ui.core.apply Command(kind: ckVendorMap, vendorMap: bar.vendorMap)
  if bar.backupDatabase:
    ui.core.apply Command(kind: ckBackupDatabase)
  if bar.importDatabase:
    ui.importDb.ask(ui.core.importQuestion())
  if bar.projectPopup: ui.core.refreshFolderCopy()
  if bar.fft:
    ui.core.apply Command(kind: ckSpectrum, spectrumOf: MainPanel,
      spectrumShow: ui.core.settings.spectrum.window)
  if bar.plot:
    ui.core.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: bar.plotView)
  let job = jobStatus(activeJobs, getMonoTime(), fs.now(), ui.statusJob)
  ui.statusJob = job.job
  # In a receiver gather, the file the trace under the pointer was read from.
  var fromFile = ""
  let hovered = ui.core.selection.hover
  let hoveredIn = if hovered >= 0: ui.core.findTrace(hovered) else: -1
  if hoveredIn >= 0 and ui.core.sessions[hoveredIn].gathered:
    template ses: untyped = ui.core.sessions[hoveredIn]
    let source = ses.gatherSource(hovered - ses.base)
    if source.len > 0: fromFile = "Source file: " & source.extractFilename
  # The readout is last frame's pick: the bar is drawn before the plot.
  let status = drawStatusBar(ui.look.fonts, ui.look.theme,
    ChromeInfo(themeName: ui.look.theme.name, scale: ui.look.scale, agent: AgentSign(
      on: ui.agent.running, clients: ui.agent.clients, names: ui.agent.clientNames,
      socket: ui.agent.path, lastCall: ui.agent.lastCall, level: ui.core.agentLevel,
      asks: ui.core.openAsks.len,
      lingering: ui.agent.clients == 0 and ui.agent.lingers(getMonoTime()))), job,
    ui.core.settings.readout, ui.pick, ui.marks, ui.mapCursor,
    if ui.core.hoverNote.len > 0: ui.core.hoverNote
    elif fromFile.len > 0: fromFile
    else: withAuxHint(ui.core.correlateNote),
    if ui.core.profileNoted: ProfileStored else: "", ui.core.settings.amplitudeIn,
    if ui.core.openRefusals != ui.refusalClosed: ui.core.openRefusal else: "",
    ErrorLine(text: ui.unseen.text, more: max(0, ui.unseen.count - 1)), ui.unseen.fieldsWidth)
  ui.unseen.fieldsWidth = status.fieldsWidth
  if status.showErrors: ui.showErrors()
  if status.closeRefusal: ui.refusalClosed = ui.core.openRefusals
  if status.choseAmplitude:
    ui.core.apply Command(kind: ckSettings,
      settings: ui.core.settings.withAmplitudeIn(status.amplitude))
  if status.cancel != NoJob:
    ui.core.apply Command(kind: ckCancelJob, job: status.cancel)
  if status.showJobs: ui.windows.bringForward(awJobs)
  if status.openAgent: ui.settingsWin.openAtAgent()
  if status.chose:
    var s = ui.core.settings
    s.readout = status.fields
    ui.core.apply Command(kind: ckSettings, settings: s)
  ui.layout.drawDockSpace(ui.windows, ui.look.theme)
  # Each window is drawn when it is shown (the View menu), after it is
  # brought forward or placed as asked (`beforeDrawing`).
  ui.windows.beforeDrawing(awSeismic) # always shown
  var plot = ui.trace.drawTracePanel(plotId, ui.core, MainPanel, ui.look.theme, ui.look.fonts,
    ui.marks, ui.windows.dockspace)
  result.incl plot.actions
  ui.pick = plot.pick
  if ui.pick.found and ui.pick.trace >= 0:
    let shown = ui.core.shownFile(ui.core.findPanel(MainPanel))
    if shown >= 0:
      let (has, f) = ui.core.shownOwnAt(ui.core.sessions[shown].path, ui.pick.trace)
      if has: ui.pick.filterNote = filterWords(f)
      let ms = ui.core.shownShift(ui.core.sessions[shown].base + ui.pick.trace)
      if ms != 0.0: ui.pick.shiftNote = shiftWords(ms)
      ui.pick.ruleNote = ui.core.traceRuleWords(ui.core.sessions[shown].base +
        ui.pick.trace).join("; ")
  for n in plot.notes:
    ui.say(n, mlWarning)
  for c in plot.commands.mitems:
    ui.core.apply move c
  ui.showAsked(plot)
  ui.drawAux()
  # Once, whichever panel the pick came from (the Aux window's replaces the plot's).
  ui.pick.convertRaw(ui.core.sensors, ui.core.settings.amplitudeIn,
    ui.core.settings.units == usImperial)
  var files = FileListOutput()
  if ui.windows.shows(awFiles):
    ui.windows.beforeDrawing(awFiles)
    files = ui.files.drawFileList(filesTitle, ui.core, ui.look.theme, ui.marks)
  result.incl files.actions
  ui.handOver(files)
  if menu.togglePrepare:
    var s = ui.core.settings
    s.files.prepareNext = not s.files.prepareNext
    ui.core.apply Command(kind: ckSettings, settings: s)
  if files.toggleSignatures:
    var s = ui.core.settings
    s.files.listSignatureFiles = not s.files.listSignatureFiles
    ui.core.apply Command(kind: ckSettings, settings: s)
  if plot.stepFile != 0:
    # Page Down after a signature file's last record, Page Up before its first: the Files
    # window's next or previous file, in its order and filters
    let next = ui.files.steppedFile(ui.core, plot.stepFile)
    if next.len > 0:
      ui.core.apply Command(kind: ckShowFile, panel: MainPanel, path: next)
  if files.toggleFollow or menu.toggleFollow:
    var s = ui.core.settings
    s.files.followLatest = not s.files.followLatest
    ui.core.apply Command(kind: ckSettings, settings: s)
  for c in files.commands.mitems:
    ui.core.apply move c
  if ui.windows.shows(awRecords):
    ui.windows.beforeDrawing(awRecords)
    var records = ui.records.drawRecordList(recordsTitle, ui.core, MainPanel, ui.look.theme,
      ui.marks)
    for c in records.commands.mitems:
      ui.core.apply move c
  if ui.windows.shows(awMissing):
    ui.windows.beforeDrawing(awMissing)
    var missing = ui.missing.drawMissing(missingTitle, ui.core, ui.marks)
    for c in missing.commands.mitems: ui.core.apply move c
    if missing.exportAsked:
      ui.ask(if missing.exportPdf: dkExportMissingPdf else: dkExportMissing, missing.exportPath)
    if missing.askFolder: ui.ask(dkMissingFolder, missing.askAt, explicit = true)
    if missing.close: ui.windows.hide(awMissing)
  else:
    ui.missing.closed(ui.core)
  if ui.windows.shows(awQuality):
    ui.windows.beforeDrawing(awQuality)
    var quality = ui.quality.drawQuality(qualityTitle, ui.core, ui.marks)
    for c in quality.commands.mitems:
      ui.core.apply move c
    if quality.exportAsked: ui.ask(dkExportQuality, quality.exportPath)
    if quality.askFolder: ui.ask(dkQualityFolder, quality.askAt, explicit = true)
  else:
    ui.quality.closed(ui.core)
  if ui.windows.shows(awVibFolder):
    ui.windows.beforeDrawing(awVibFolder)
    var folderQc = ui.vibfolder.drawVibFolder(vibfolderTitle, ui.core, ui.marks)
    for c in folderQc.commands.mitems:
      ui.core.apply move c
    if folderQc.exportAsked: ui.ask(dkExportVibFolder, folderQc.exportPath)
    if folderQc.askFolder: ui.ask(dkVibFolder, folderQc.askAt, explicit = true)
    if folderQc.askFiles: ui.ask(dkVibFiles, folderQc.askAt)
    if folderQc.closed: ui.windows.hide(awVibFolder)
  if ui.windows.shows(awOutput):
    ui.windows.beforeDrawing(awOutput)
    var written = ui.output.drawOutput(outputTitle, ui.core, ui.look.fonts, ui.look.theme, ui.marks)
    for c in written.commands.mitems:
      ui.core.apply move c
    if written.askSource: ui.ask(dkOutputSource, written.askAt, explicit = true)
    if written.askDest: ui.ask(dkOutputDest, written.askAt, explicit = true)
    if written.askText: ui.ask(dkOutputText, written.askAt)
    if written.askLog: ui.ask(dkOutputLog, written.askAt)
  if ui.windows.shows(awHeaders):
    ui.windows.beforeDrawing(awHeaders)
    # The pick is this frame's: the plot is drawn first.
    var headers = ui.headers.drawHeaders(headersTitle, ui.core,
      (if ui.pick.inside: ui.pick.at.tMs else: NaN), ui.pick.inside, ui.look.fonts, ui.look.theme,
      ui.marks)
    for c in headers.commands.mitems:
      ui.core.apply move c
    if headers.reopen: ui.openReopen()
    if headers.openPair: ui.core.apply Command(kind: ckOpenPair, panel: MainPanel)
  ui.mapCursor = ""
  if ui.windows.shows(awMap):
    # A layout saved before the map came names no map: it joins the Headers
    # window's place (`beforeDrawing`, as any window a layout does not know).
    ui.windows.beforeDrawing(awMap)
    var map = ui.map.drawMap(mapId, ui.core, ui.look.theme, ui.marks)
    ui.mapCursor = map.cursor
    if map.needCatalog: ui.core.needCrsCatalog()
    if map.addUnderlay: ui.ask(dkAddUnderlay)
    if map.findUnderlay.len > 0:
      ui.findUnderlay = map.findUnderlay
      ui.ask(dkFindUnderlay)
    for c in map.commands.mitems:
      ui.core.apply move c
  # The live spectrum panel (it works only while on screen) and the FFT windows.
  if ui.windows.shows(awSpectrum): ui.windows.beforeDrawing(awSpectrum)
  var spectra = SpectraOutput()
  ui.spectra.drawLive(ui.core, ui.windows.shows(awSpectrum), ui.look.theme, ui.marks, spectra)
  ui.windows.closeClicked() # the title bars' close buttons, as the View menu's unticking
  ui.spectra.drawFfts(ui.core, ui.look.theme, ui.look.scale, ui.marks, spectra)
  var plotWins = PlotWindowsOutput()
  ui.plotWins.drawPlotWindows(ui.core, ui.look.theme, ui.look.scale, ui.marks, plotWins)
  for n in plotWins.notes: ui.say(n, mlWarning)
  for c in plotWins.commands.mitems:
    ui.core.apply move c
  if plotWins.openReferences:
    ui.refs.open()
    ui.core.apply Command(kind: ckListReferences)
  if spectra.bringForward: ui.windows.bringForward(awSpectrum)
  for c in spectra.commands.mitems:
    ui.core.apply move c
  var join = ui.join.drawJoin(joinTitle, ui.core, ui.look.theme, ui.marks, ui.look.fonts)
  if join.stopImport: discard ui.core.jobs.cancel(ui.core.joinUnderWay.job)
  for c in join.commands.mitems:
    ui.core.apply move c
  if ui.windows.shows(awShotLog):
    ui.windows.beforeDrawing(awShotLog)
    var shotLog = ui.shotLog.drawShotLog(shotLogTitle, ui.core, ui.look.theme, ui.marks)
    for c in shotLog.mitems:
      ui.core.apply move c
    let spsAsk = ui.shotLog.spsAsked()
    if spsAsk.ask: ui.ask(dkExportShotSps, spsAsk.at)
  else:
    ui.shotLog.hidden()
  if ui.windows.shows(awRules):
    ui.windows.beforeDrawing(awRules)
    var ruled = ui.rules.drawRules(rulesTitle, ui.core, ui.marks)
    for c in ruled.mitems:
      ui.core.apply move c
  var memory = ui.memory.drawMemory(memoryTitle, ui.core, ui.look.theme, ui.marks)
  for c in memory.commands.mitems:
    ui.core.apply move c
  var projectDbs = ui.projectDbs.drawProjectDbs(projectDbsTitle, ui.core, ui.marks)
  if projectDbs.list: ui.core.listProjectDbs()
  if projectDbs.deleteKey.len > 0: ui.core.deleteProjectDb(projectDbs.deleteKey)
  let refsTitle = IconReference & "  Reference archive (" & referenceArchiveTitle(ui.core) &
    ")###refs"
  var refs = ui.refs.drawReferences(refsTitle, ui.core, ui.look.theme, ui.marks)
  for c in refs.commands.mitems:
    ui.core.apply move c
  for c in ui.refs.drawRefViews(ui.core, ui.look.theme, ui.look.scale, ui.marks):
    ui.core.apply c
  for c in ui.compare.drawCompare(ui.core, ui.look.theme, ui.look.scale, ui.marks):
    ui.core.apply c
  var project = ui.project.drawProjectWindows(projectTitle, newProjectTitle, ui.core, ui.look.theme,
    ui.marks)
  for c in project.commands.mitems:
    ui.core.apply move c
  if project.needCatalog: ui.core.needCrsCatalog()
  case project.ask
  of paNone: discard
  of paPlace: ui.ask(dkProjectPlace, project.askAt, explicit = true)
  of paData: ui.ask(dkProjectData, project.askAt)
  of paLocate: ui.ask(dkLocateFolder, project.askAt)
  if join.clearSurvey: ui.clearSurvey.ask(joinTitle)
  if project.clearSurvey: ui.clearSurvey.ask(projectTitle)
  if project.readJob: ui.core.refreshJobLook()
  if project.clearJobs: ui.clearJobCounts.ask(ui.core, origin = projectTitle)
  if project.jobKind.len > 0:
    ui.clearJobCounts.ask(ui.core, project.jobKind, projectTitle)
  for c in ui.clearShotLog.drawClearShotLog(ui.core.shotTableState.session, ui.marks):
    ui.core.apply c
  for c in drawShotQuestion(ui.core.shotImportQuestion, ui.marks):
    ui.core.apply c
  for c in drawImportMap(ui.importMap, ui.core.shotImportMapping, ui.look.theme, ui.marks):
    ui.core.apply c
  for c in ui.importDb.drawImportDb(ui.marks):
    ui.core.apply c
  ui.core.takeAnswer(ui.dbFind.drawDbFind(ui.core, ui.marks))
  for c in ui.clearJobCounts.drawClearJobCounts(ui.core, ui.marks):
    ui.core.apply c
  for c in ui.clearSurvey.drawClearSurvey(ui.marks):
    ui.core.apply c
  let cmpRequest = ui.cmpGather.draw(ui.core, ui.map, ui.marks)
  if cmpRequest.isSome: ui.core.apply cmpRequest.get
  ui.drawQuestion()
  if join.addFiles:
    let i = ui.core.shownFile(ui.core.findPanel(MainPanel))
    let folder = if i >= 0: ui.core.sessions[i].path.parentDir & DirSep else: ""
    ui.ask(dkJoinFiles, folder)
  var reopen = ui.reopen.drawReopen(ui.look.theme, ui.marks)
  for c in reopen.mitems:
    ui.core.apply move c
  ui.about.drawAbout(ui.look.theme, ui.marks)
  for c in ui.leap.drawLeap(ui.core, ui.look.theme, ui.marks):
    ui.core.apply c
  ui.core.watchRecording(ui.cut.shown)
  ui.core.watchVendorFields()
  var cut = ui.cut.drawCut(ui.core, ui.look.theme, ui.marks)
  for c in cut.commands.mitems:
    ui.core.apply move c
  if cut.askFolder: ui.ask(dkCutDest, cut.askAt, explicit = true)
  if cut.askSourceFolder: ui.ask(dkCutSourceFolder, cut.askSourceAt, explicit = true)
  if cut.askFile: ui.askOpenFile()
  if ui.windows.shortcutsOpen and not ui.shortcuts.shown:
    ui.shortcuts.shown = true
  ui.shortcuts.drawShortcuts(ui.look.theme, ui.marks)
  var settingsCmds = ui.settingsWin.drawSettingsWindow(ui.core, ui.look.theme, ui.marks)
  for c in settingsCmds.mitems:
    ui.core.apply move c
  if ui.shortcuts.shown != ui.windows.shortcutsOpen:
    ui.windows.shortcutsOpen = ui.shortcuts.shown
    igMarkIniSettingsDirty_Nil()
  ui.layout.drawSaveLayout(ui.core, ui.marks, ui.look.theme)
  ui.drops.drawDropHint(ui.look.theme)
  if ui.windows.shows(awJobs):
    ui.windows.beforeDrawing(awJobs)
    var jobs = drawJobs(jobsTitle, ui.core, ui.look.theme, ui.marks)
    for c in jobs.commands.mitems:
      ui.core.apply move c
  ui.drawMessages(result)
  ui.notices.drawNotices(ui.core, ui.look.theme, ui.marks, ui.windows)
  when defined(imguiDemo):
    igShowDemoWindow(nil)
    ImPlot_ShowDemoWindow(nil)
