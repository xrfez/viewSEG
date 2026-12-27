## What the frontend does with an event: a menu action, a shell event (a file dialog's answer,
## the system theme, the tray's menu), a quit, agent control or idle drawing turned on or off.
## An event routine takes the frontend's `Ui` and turns the event into a command, a dialog or a
## change in one of its window states.

import std/[math, os]
import sdl3_nim
import imguin/[cimgui, impl_sdl3, impl_opengl]
import ../../core/[geometry, state]
import ../../platform/paths
import ../../remote/control
import aboutbox, agentshot, clearjobcounts, clearshotlog, clearsurvey, cmpgatherui, cutgatherdialog,
  joindialog, leapdialog, mapunderlays, memorywindow, menus, messages, missingwindow, outputwindow,
  projectdbswindow, projectwindow, qualitywindow, references, reopendialog, settingswindow, shell,
  shortcutswindow, shotlogwindow, vibfolderwindow, windows
import layoutflow, lookstate, quitflow, trayflow
import uistate

proc toggleAgent*(ui: var Ui) =
  ## Turns agent control on or off, as Tools > Agent control does. The
  ## default socket is found only now: finding it tries the program's folder.
  if ui.agent.running:
    ui.agent.stop(ui.core)
  else:
    # The default socket is found off this thread: finding it writes a probe
    # in the program's folder, which may be on a drive that does not answer.
    # (`currentContext` was made at start, on this thread; it is only read there.)
    discard ui.agent.start(ui.core, ui.agentSocket, ui.version, encodePng,
      find = proc (): string {.nimcall, gcsafe.} =
      {.cast(gcsafe).}: agentSocket())
    if ui.agent.running: ui.agentSocket = ui.agent.path

proc toggleIdleDraw*(ui: var Ui) =
  ## Window > Draw less often when idle was clicked: flips the saved setting, which
  ## applies at once.
  var s = ui.core.settings
  s.idleDraw = not s.idleDraw
  ui.core.apply Command(kind: ckSettings, settings: s)

proc say*(ui: var Ui; text: string; level = mlInfo) =
  ## Puts one of the frontend's own messages in the log.
  ui.core.report(severityOf(level), "", text)

proc ask*(ui: Ui; kind: DialogKind; location = ""; explicit = false) =
  ## Shows the file dialog `kind`; its answer comes as a shell event (from
  ## `RunOptions.dialogs` when a test gives one). It starts at `location` when
  ## `explicit` (a folder or file the user is editing) and its folder exists, else where
  ## this picker was last used, else at `location`. If the check times out,
  ## the dialog opens at the explicit location or the system default.
  let at = ui.core.settings.pickerPlaces.startAt(kind.pickerName, location, explicit,
    kind.isSaveDialog)
  if ui.dialogs == nil:
    showDialog(kind, SDL_GetWindowID(ui.window), at)
  else:
    let paths = ui.dialogs(kind, at)
    postShellEvent(if paths.len > 0: ShellEvent(kind: sePathsChosen, dialog: kind,
      paths: paths) else: ShellEvent(kind: seCancelled, dialog: kind))

proc askOpenFile*(ui: Ui) =
  ## File > Open file: the dialog, in the folder listed last.
  let recent = ui.core.settings.recentFolders
  ui.ask(dkOpenFile, if recent.len > 0: recent[0] & DirSep else: "")

proc showMain(ui: var Ui) =
  ui.tray.showMain(ui.window)

proc endRun*(ui: var Ui; why: QuitWhy) =
  ## Ends the run for `why`: one session-log line with a bounded wait for
  ## the writer. A second call changes nothing. A stop a test asks for does not
  ## come here, and neither does a run ended from outside.
  ui.quit.finish(ui.core, why)
  ui.running = false

proc requestQuit*(ui: var Ui; why: QuitWhy) =
  ## A quit the user asked for (window close, Quit, Ctrl+Q, the tray's Quit,
  ## Ctrl+C): at once, unless work they ordered is still writing; then the
  ## window comes forward and asks first. A quit from outside (SDL_EVENT_QUIT:
  ## SIGTERM, the system's) does not come here: it ends the run.
  if ui.core.writingWork.len == 0:
    ui.endRun(why)
  else:
    ui.quit.ask(why)
    ui.showMain()

proc onShellEvent*(ui: var Ui; ev: ShellEvent) =
  ## Handles what the shell reported: the paths a file dialog chose (opened, imported or
  ## remembered by the dialog's kind), a cancel, `seDialogFailed` (clears findUnderlay when
  ## that dialog was finding an underlay, and logs the dialog's error), the system's theme
  ## changing, and the tray's menu (show the main window, open a file, quit).
  case ev.kind
  of sePathsChosen:
    let where = if ev.dialog.isFolderDialog: ev.paths[0] else: ev.paths[0].parentDir
    ui.core.apply Command(kind: ckRememberPlace, placeName: ev.dialog.pickerName,
      placePath: where)
    case ev.dialog
    of dkOpenFile, dkOpenFiles:
      # One file: shown at once, its folder listed beside it; several: listed
      # together, the first shown.
      if ev.paths.len == 1:
        ui.core.apply Command(kind: ckShowFile, panel: MainPanel, path: ev.paths[0],
          listFolder: true)
      else:
        ui.core.apply Command(kind: ckBrowse, paths: ev.paths, showFirst: true)
    of dkOpenFolder:
      ui.core.apply Command(kind: ckBrowse, paths: ev.paths, showFirst: true)
    of dkOpenProject:
      ui.core.apply Command(kind: ckOpenProject, projectPath: ev.paths[0])
    of dkProjectPlace: ui.project.place = ev.paths[0]
    of dkProjectData:
      if ui.project.making: ui.project.addData(ev.paths[0])
      else: ui.core.apply Command(kind: ckProjectFolder, folderAction: faAdd,
        folderPath: ev.paths[0])
    of dkLocateFolder:
      ui.core.apply Command(kind: ckProjectFolder, folderAction: faLocate,
        folderPath: ev.paths[0], folderWas: ui.project.locating)
    of dkExportSettings:
      # Not every desktop adds the extension the filter names.
      let path = if ev.paths[0].splitFile.ext.len == 0: ev.paths[0] & ".nif" else: ev.paths[0]
      ui.core.apply Command(kind: ckExportSettings, docPath: path)
    of dkImportSettings:
      ui.core.apply Command(kind: ckImportSettings, docPath: ev.paths[0])
    of dkExportLayout:
      let path = if ev.paths[0].splitFile.ext.len == 0: ev.paths[0] & ".nif" else: ev.paths[0]
      # The arrangement on screen now, which Dear ImGui may not have said yet.
      ui.core.apply Command(kind: ckLayout, arrangement: $igSaveIniSettingsToMemory(nil))
      ui.core.apply Command(kind: ckExportLayout, docPath: path)
    of dkImportLayout:
      ui.core.apply Command(kind: ckImportLayout, docPath: ev.paths[0])
    of dkExportLog:
      let path = if ev.paths[0].splitFile.ext.len == 0: ev.paths[0] & ".log" else: ev.paths[0]
      ui.core.apply Command(kind: ckExportLog, docPath: path)
    of dkImportEdits:
      ui.core.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: ev.paths[0])
    of dkExportEdits:
      let chosen = ev.paths[0]
      let path = if chosen.splitFile.ext.len == 0: chosen & ".csv" else: chosen
      ui.core.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: path)
    of dkJoinFiles:
      ui.join.addFiles(ev.paths)
    of dkExportMissing, dkExportMissingPdf:
      ui.missing.startExport(ui.core, ev.paths[0])
    of dkExportQuality:
      ui.quality.startExport(ui.core, ev.paths[0])
    of dkExportVibFolder:
      ui.vibfolder.startExport(ui.core, ev.paths[0])
    of dkOutputSource: ui.output.setSource(ev.paths[0])
    of dkOutputDest: ui.output.setDest(ev.paths[0])
    of dkOutputText: ui.output.setTextFile(ev.paths[0])
    of dkOutputLog: ui.output.setLogFile(ev.paths[0])
    of dkCutDest: ui.cut.setFolder(ev.paths[0])
    of dkCutSourceFolder: ui.cut.setSourceFolder(ev.paths[0])
    of dkMissingFolder: ui.missing.setFolder(ev.paths[0])
    of dkQualityFolder: ui.quality.setFolder(ev.paths[0])
    of dkVibFolder: ui.vibfolder.setFolder(ev.paths[0])
    of dkVibFiles: ui.vibfolder.setFiles(ev.paths)
    of dkAddUnderlay:
      for p in ev.paths: ui.core.apply addUnderlayCommand(p)
    of dkFindUnderlay:
      if ui.findUnderlay.len > 0 and ev.paths.len > 0:
        ui.core.apply findUnderlayCommand(ui.findUnderlay, ev.paths[0])
      ui.findUnderlay = ""
    of dkExportShotSps: ui.shotLog.setSpsDest(ev.paths[0])
    of dkShotLog:
      ui.core.apply Command(kind: ckImportShotLog, logPath: ev.paths[0], logShowMap: true)
      ui.windows.bringForward(awShotLog)
  of seCancelled, seDialogFailed:
    if ev.dialog == dkFindUnderlay: ui.findUnderlay = ""
    if ev.dialog in {dkExportMissing, dkExportMissingPdf}: ui.missing.dropExport()
    if ev.kind == seDialogFailed:
      const hint = when defined(linux):
          " (Linux needs xdg-desktop-portal with a GTK or KDE backend, or zenity.)"
        else: ""
      ui.say($ev.dialog & ": the dialog could not be shown: " & ev.error & hint, mlError)
  of seThemeChanged:
    ui.say("System theme: " & $ev.theme)
    ui.look.systemChanged(ui.core, ev.theme)
  of seTray:
    case ev.action
    of taShow:
      ui.showMain()
    of taOpenFile:
      ui.showMain()
      ui.askOpenFile()
    of taQuit:
      ui.requestQuit(qwTray)

proc resetWindows(ui: var Ui) =
  ## Window > Reset the windows: the default layout next frame (the windows
  ## docked as at a first start; one closed until asked stays closed), floating
  ## windows brought in, and "Import survey" at its first place. The main window
  ## is brought onto a screen when it is off every one.
  ui.windows.showAll()
  ui.layout.clearDone()
  ui.join.placeAgain()
  ui.memory.placeAgain()
  ui.projectDbs.placeAgain()
  ui.refs.placeAgain()
  discard ui.layout.placeMain(ui.window, wholly = false)
  # Into the work area as it is now: Dear ImGui carries the main viewport's windows
  # along when the main window arrives at its new place.
  let vp = igGetMainViewport()
  discard bringAllInto(Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
    size: vec2(vp.WorkSize.x, vp.WorkSize.y)))
  ui.say("The windows are back as at a first start.")

proc projectsHome(): string =
  ## Where New project makes a project by default: a folder the user sees
  ## and can copy from.
  when defined(windows): getHomeDir() / "Documents" / "viewSEG projects"
  else: getHomeDir() / "viewSEG projects"

proc followTitle*(ui: var Ui) =
  ## The main window's title names the project open.
  let title = if ui.core.inProject: "viewSEG - " & ui.core.project.doc.name else: "viewSEG"
  if title != ui.titled:
    ui.titled = title
    discard SDL_SetWindowTitle(ui.window, title.cstring)

proc openReopen*(ui: var Ui) =
  ## "Reopen with options" for the file the Seismic window shows.
  let i = ui.core.shownFile(ui.core.findPanel(MainPanel))
  if i < 0: ui.say("Reopen with options: no file is shown.", mlWarning)
  elif ui.core.sessions[i].gathered: ui.say("Reopen with options: " & GatherNoReopen, mlWarning)
  else:
    let s = ui.core.sessions[i]
    ui.reopen.open(s.path, ui.core.reopenChoiceOf(s.path), s.facts.opened, s.signature.kind,
      s.facts.twosMantissas)

proc askTraceEdits(ui: var Ui; action: MenuAction) =
  let i = ui.core.shownFile(ui.core.findPanel(MainPanel))
  if i < 0:
    ui.say("No file is shown in Seismic.", mlWarning)
  else:
    let path = ui.core.sessions[i].path
    if action == maImportEdits:
      ui.ask(dkImportEdits, path.parentDir & DirSep)
    else:
      ui.ask(dkExportEdits, path.parentDir / (path.splitFile.name & "-edits.csv"))

proc onActions*(ui: var Ui; actions: set[MenuAction]) =
  ## Carries out the menu actions chosen this frame in order.
  let recent = ui.core.settings.recentFolders
  let folder = if recent.len > 0: recent[0] & DirSep else: ""
  for a in actions:
    case a
    of maOpenFile: ui.askOpenFile()
    of maOpenFiles: ui.ask(dkOpenFiles, folder)
    of maOpenFolder: ui.ask(dkOpenFolder, folder)
    of maClose:
      let i = ui.core.shownFile(ui.core.findPanel(MainPanel))
      if i >= 0: ui.core.apply Command(kind: ckClose, file: ui.core.sessions[i].id)
    of maImportSurvey: ui.join.open()
    of maImportShotLog: ui.ask(dkShotLog, folder)
    of maClearSurvey: ui.clearSurvey.ask()
    of maClearJobCounts: ui.clearJobCounts.ask(ui.core)
    of maClearShotLog: ui.clearShotLog.ask()
    of maCmpGather: ui.cmpGather.ask()
    of maReopen: ui.openReopen()
    of maOpenVib, maOpenDat: ui.core.apply Command(kind: ckOpenPair, panel: MainPanel)
    of maReloadVendors: ui.core.apply Command(kind: ckReloadVendors)
    of maLeapSeconds: ui.leap.open()
    of maCutGather: ui.cut.open(ui.core.settings.cutGather.recordMs,
      ui.core.settings.cutGather.correlated)
    of maAbout: ui.about.open()
    of maShortcuts:
      ui.shortcuts.open()
      ui.windows.shortcutsOpen = true
      igMarkIniSettingsDirty_Nil()
    of maUndo: ui.core.apply Command(kind: ckUndoEdit, panel: MainPanel)
    of maRedo: ui.core.apply Command(kind: ckRedoEdit, panel: MainPanel)
    of maSelectAll: ui.core.apply Command(kind: ckSelect, all: true, mode: smReplace)
    of maImportEdits, maExportEdits: ui.askTraceEdits(a)
    of maClearEdits: ui.core.apply Command(kind: ckClearEdits, panel: MainPanel)
    of maFileMemory:
      if ui.memory.shown: ui.memory.shown = false else: ui.memory.open()
    of maGenerateReference:
      ui.refs.openGenerate(ui.core.shownIntervalMs)
    of maReferenceArchive:
      if ui.refs.shown: ui.refs.shown = false
      else:
        ui.refs.open()
        ui.core.apply Command(kind: ckListReferences)
    of maFirstBreaks:
      let pk = ui.core.findPanel(MainPanel)
      if pk >= 0 and ui.core.panels[pk].layers.len > 0:
        var d = ui.core.panels[pk].layers[0].display
        d.firstBreaks = not d.firstBreaks
        ui.core.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    of maTemplateOnly:
      let pk = ui.core.findPanel(MainPanel)
      if pk >= 0 and ui.core.panels[pk].layers.len > 0:
        var f = ui.core.panels[pk].layers[0].filter
        f.templateOnly = not f.templateOnly
        ui.core.apply Command(kind: ckFilter, panel: MainPanel, filter: f)
    of maCompare:
      ui.core.apply Command(kind: ckCompareWindow, compareOpen: not ui.core.compareOpen)
    of maMissingTraces:
      ui.windows.bringForward(awMissing)
    of maTraceQuality:
      ui.windows.bringForward(awQuality)
    of maVibFolder:
      ui.windows.bringForward(awVibFolder)
    of maOutput:
      ui.output.open(ui.core)
      ui.windows.bringForward(awOutput)
    of maNewProject:
      ui.project.startNew(projectsHome(), ui.core.fileList.folder)
    of maOpenProject:
      let last = ui.core.settings.recentProjects
      ui.ask(dkOpenProject, if last.len > 0: last[0].parentDir & DirSep else: projectsHome())
    of maProject:
      if ui.project.shown: ui.project.shown = false else: ui.project.open()
    of maCloseProject: ui.core.apply Command(kind: ckCloseProject)
    of maQuit: ui.requestQuit(qwMenu)
    of maToggleTheme: ui.look.toggleTheme(ui.core)
    of maExportSettings:
      let dir = ui.core.settingsFile.parentDir
      ui.ask(dkExportSettings,
        (if dir.len > 0: dir / "viewSEG-settings.nif" else: "viewSEG-settings.nif"))
    of maImportSettings: ui.ask(dkImportSettings)
    of maSettings: ui.settingsWin.open()
    of maResetSettings: ui.core.apply Command(kind: ckResetSettings)
    of maSaveLayout: ui.layout.askSave()
    of maResetWindows: ui.resetWindows()
    of maBringWindows: ui.layout.bringWindows(ui.window, ui.core)
    of maExportLayout:
      let dir = ui.core.settingsFile.parentDir
      ui.ask(dkExportLayout,
        (if dir.len > 0: dir / "viewSEG-layout.nif" else: "viewSEG-layout.nif"))
    of maImportLayout: ui.ask(dkImportLayout)
    of maShowFiles: ui.windows.bringForward(awFiles)
    of maShowRecords: ui.windows.bringForward(awRecords)
    of maShowMap: ui.windows.bringForward(awMap)
    of maShowHeaders: ui.windows.bringForward(awHeaders)
    of maShowJobs: ui.windows.bringForward(awJobs)
    of maShowMessages: ui.windows.bringForward(awMessages)
    of maExportLog:
      let dir = ui.core.settingsFile.parentDir
      ui.ask(dkExportLog, (if dir.len > 0: dir / "viewSEG-messages.log"
        else: "viewSEG-messages.log"))

proc echoNewLog*(ui: var Ui) =
  ## Echoes what was logged since the last call to stdout when it is a
  ## terminal (the session log file has everything anyway).
  if not ui.echoing:
    ui.echoed = ui.core.log.nextSerial
    return
  for e in ui.core.log.since(ui.echoed):
    try:
      stdout.writeLine (if e.severity == sevInfo: "" else: $levelOf(e.severity) & ": "), line(e)
    except IOError:
      discard # no usable stdout (a desktop start on Windows): the window has it all
  if ui.core.log.nextSerial != ui.echoed:
    try:
      stdout.flushFile()
    except IOError:
      discard
  ui.echoed = ui.core.log.nextSerial
