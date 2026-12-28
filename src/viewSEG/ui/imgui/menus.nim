## The main menu bar and its keyboard shortcuts. Each item is reachable both
## ways, and its shortcut is shown in the menu and in the toolbar's tooltips.
## Drawing returns what the user asked for; the caller acts on it.
##
## The bar, left to right: File, Project, Edit, View, Process, Tools, Window, Help.
## Titles that do not fit keep their order under ».
## Process opens the CMP gather dialog.
## File opens, follows and closes files, and opens Output and Slice by shot log.
## Project holds the job's folder, Project settings, its vendor map and database,
## survey and shot-log controls, reference generation and Program settings.
## Edit undoes, redoes and clears the trace edits of the file shown in Seismic.
## The undo and redo keys go to a focused text field, Trace rules or editable Shot log
## when one takes them. Edit also imports and exports the file's trace edits (open a
## source file when showing a receiver gather) and opens File memory.
## View groups windows, grids and analysis plots, compares two traces and
## controls template filtering and the first-break overlay.
## Tools holds the vendor maps, the messages'
## export and Agent control. Window puts the windows right, manages layouts, changes the
## theme and idle drawing, and controls the tray. Help lists the keyboard shortcuts (F1)
## and says what viewSEG is (About: its version and its libraries').

import std/[options, os]
import imguin/cimgui
from explainmenu import TipWidth
from dpi import automaticPercent, pickedSize
from ../../core/settings import UiSize, UiSizePercents
import ../../core/[analysis, layouts]
import ../../core/shortcuts as shortcutTable
import ../../view/[missingwords, outputwords, qualitywords, shotlogwords, vibfolderwords,
  theme]
from ../../core/app/relaunch import CloseProjectHelp
from ../../core/seismicdocs import NeedsRelationFile, SeismicOption, seismicWords, soBreak,
  soTemplate
from ../../core/filesdocs import FollowHelp, FollowWords
from ../../core/headersdocs import ReopenTip
from ../../view/cutwords import CutMenuTip
export FollowHelp, FollowWords, ReopenTip
import clearjobcounts, clearsurvey, icons, marks, plotviews, thememenu, windows

type
  BarMenu = enum
    barFile = "File", barProject = "Project", barEdit = "Edit", barView = "View",
    barProcess = "Process", barTools = "Tools", barWindow = "Window", barHelp = "Help"

  MenuAction* = enum
    ## What a menu item, shortcut or button asks for. Its string value supplies the label
    ## and the "menu." interaction mark.
    maOpenFile = "Open file...", maOpenFiles = "Open files...",
    maOpenFolder = shortcutTable.OpenFolderWords, maClose = "Close",
    maReopen = "Reopen with options...",
    maOpenVib = "Open the .vib of this sweep", maOpenDat = "Open the .dat of this sweep",
    maReloadVendors = "Reload vendor maps",
    maLeapSeconds = "Leap seconds...",
    maImportSurvey = "Import survey...", maImportShotLog = "Import shot log...",
    maCutGather = "Slice by shot log...", maClearShotLog = "Clear shot log...",
    maClearSurvey = "Clear survey", maClearJobCounts = "Clear job counts...",
    maImportSettings = "Import settings...",
    maImportLayout = "Import layout...",
    maExportLog = "Export messages...", maExportSettings = "Export settings...",
    maExportLayout = "Export layout...",
    maImportEdits = "Import trace edits...", maExportEdits = "Export trace edits...",
    maFileMemory = "File memory...",
    maNewProject = "New project...", maOpenProject = "Open project...",
    maProject = "Project settings...", maCloseProject = "Close project",
    maSettings = "Program settings...",
    maResetSettings = "Reset the settings",
    maQuit = "Quit",
    maUndo = "Undo", maRedo = "Redo", maSelectAll = "Select all traces",
        maClearEdits = "Clear all edits for this file",
    maToggleTheme = "Light / dark",
    maResetWindows = "Reset the windows",
    maBringWindows = "Bring all windows onto this screen",
    maSaveLayout = "Save layout as...",
    maShowFiles = "Files", maShowRecords = "Records", maShowMap = "Map",
    maShowHeaders = "Headers", maShowJobs = "Jobs", maShowMessages = "Messages",
    maShortcuts = "Keyboard shortcuts", maAbout = "About viewSEG",
    maGenerateReference = "Generate a reference...",
    maReferenceArchive = "Reference archive...",
    maCompare = "Compare two traces",
    maFirstBreaks = seismicWords(soBreak).label,
    maTemplateOnly = seismicWords(soTemplate).label,
    maMissingTraces = "Missing traces...",
    maTraceQuality = "Trace quality",
    maVibFolder = "Vibrator QC of a folder",
    maOutput = "Output...", maCmpGather = "CMP gather..."

  MenuInput* = object
    ## What the menus show besides their fixed items.
    themes*: seq[ThemeFile]      ## listed under Window > Theme
    theme*: string               ## the one checked; "" for following the system
    follows*: string             ## the theme file "Follow system" uses now
    recent*: seq[string]         ## File > Open recent, newest first
    recentFolders*: seq[string]  ## the folders there, newest first
    canClose*: bool              ## a file is shown, so File > Close closes it
    canReopen*: bool             ## the shown file is on disk (a receiver gather is not)
    signature*: string           ## the shown file is a vibrator signature file: "dat" or "vib"
    pairName*: string            ## its other file's name when known; "" when not
    layouts*: seq[SavedLayout]   ## Window: the presets, and the user's under Layouts > Load
    keepsLayouts*: bool          ## layouts can be saved by name (the program keeps its settings)
    followLatest*: bool          ## File > Follow the latest file is checked
    agentOn*: bool               ## Tools > Agent control is checked
    agentSocket*: string         ## where agents connect; "" while not known yet
    prepareNext*: bool           ## File > Prepare the next file is checked
    jobsRunning*: int            ## running and queued jobs on the toolbar
    shown*: set[AppWindow]       ## the windows ticked under View
    seismicName*: string         ## what the Seismic window is called now (`windowTitle`)
    joinShown*: bool             ## the "Import survey" window is open
    surveyImported*: bool        ## a survey is in effect (Project > Survey > Clear survey)
    clearJobsWhy*: string        ## why Project > Clear job counts is off; "": it is on
    undo*, redo*: string
      ## Edit > Undo and Redo: the step each makes, in words ("trace 21
      ## killed"); "" when there is none
    edited*: bool ## the file shown has edits (Edit > Clear all edits)
    editedName*: string ## its name; "" when no file is shown
    editsWait*: string
      ## why the file shown cannot be edited yet (`editsWaitTip`); "" when it can: the Edit
      ## menu's edit items and their keys are off meanwhile
    gatherEditsWhy*: string ## the import refusal on a receiver gather, or "" on a file
    memoryShown*: bool ## the File memory window is open
    trayIcon*: bool ## Window > Icon in the tray is checked
    trayMinimize*: bool ## Window > Minimize to the tray is checked
    trayProblem*: string ## why the tray icon cannot be shown; "" when it can
    trayAvailable*: bool ## the icon is in a tray that is seen (minimizing to it can work)
    canPlot*: bool
      ## the Seismic window shows a file: the plots (FFT, New plot) can be opened, with
      ## or without a trace selected
    plotTraces*: int
      ## View > Analysis: the selected traces of the file shown; 0: none
      ## (its views are then offered on the trace under the pointer, from
      ## the plot's menu)
    recentProjects*: seq[string] ## Project > Recent projects, newest first
    projectName*: string ## the project open; "" for none
    projectShown*: bool ## the Project window is open
    projectDbsShown*: bool ## the Project databases window is open
    vendorMaps*: seq[string] ## Project > Vendor map: the maps loaded, by name
    vendorChoice*: string ## the project's rule: "automatic", "none" or a map's name
    archiveShown*: bool ## the Reference archive window is open
    compareShown*: bool ## the compare window is open
    firstBreaksOn*: bool ## the Seismic window's first-break overlay is on
    templateOnlyOn*: bool ## the Seismic window shows only the traces its record's template lists
    idleDraw*: bool ## Window > Draw less often when idle is checked
    templateAvailable*: bool ## a relation file is there for that (the item is enabled)
    outputReady*: bool ## File > Output... can run
    outputWhy*: string ## why it cannot; "" when it can
    cutWhy*: string
      ## why File > Slice by shot log cannot open (no log is loaded, or a slice is under
      ## way); "" when it can: the file is chosen in the window
    shotLogsLoaded*: bool ## the shot table has shots for Clear shot log to take away
    shotTableSession*: bool
      ## the table Clear shot log would take is for this run only (its database not open):
      ## the tip says the stored shot log is not changed
    shotLogFocused*: bool
      ## the Shot log window takes Ctrl+Z and Ctrl+Y for its cell edits
    rulesFocused*: bool ## Trace rules takes the undo and redo shortcuts
    backupBusy*: bool = false ## a records-database backup is already running
    importBusy*: bool = false ## a records-database import is already running
    folderCopyWhy*: string = ""
      ## why Import is off, from the folder copy last looked at; "" when that copy is there

  MenuResult* = object
    actions*: set[MenuAction]
    pickedTheme*: bool        ## a theme was chosen under Window > Theme
    theme*: string            ## its file name, or "" for "Follow system"
    pickedSize*: Option[UiSize]
      ## a size was chosen under Window > Size
    themeMenu*: ThemeMenu     ## the submenu this frame: open, the entry the pointer rests on
    openRecent*: string       ## a recent file to open; "" for none
    browseRecent*: string     ## a recent folder to list; "" for none
    clearRecent*: bool        ## "Clear the list" under File > Open recent
    loadLayout*: string       ## a layout file to load; "" for none
    toggleFollow*: bool       ## File > Follow the latest file was clicked
    toggleAgent*: bool        ## Tools > Agent control was clicked
    togglePrepare*: bool      ## File > Prepare the next file was clicked
    pickedWindows*: set[AppWindow]
      ## their ticks under View were clicked (`picked`)
    toggleJoin*: bool         ## the Imported Survey tick in Grids was clicked
    toggleTrayIcon*: bool     ## Window > Icon in the tray was clicked
    toggleTrayMinimize*: bool ## Window > Minimize to the tray was clicked
    toggleIdleDraw*: bool     ## Window > Draw less often when idle was clicked
    newPlot*: bool            ## a plot in View > Analysis was clicked: `newPlotView`
    newPlotView*: AnalysisView
    openProject*: string      ## a recent project to open; "" for none
    vendorMap*: string        ## Project > Vendor map: the rule chosen ("automatic", "none" or a name); "" for none
    backupDatabase*: bool     ## Project > Database > Backup was clicked
    importDatabase*: bool     ## Project > Database > Import was clicked
    projectDatabases*: bool   ## Project > Database > Project databases... was clicked
    projectMenu*: bool        ## the Project menu is open this frame

const
  shortcuts: array[MenuAction, ImGuiKeyChord] = [
    maOpenFile: ImGui_Mod_Ctrl.cint or ImGui_Key_O.cint,
    maOpenFiles: ImGui_Mod_Ctrl.cint or ImGui_Mod_Shift.cint or ImGui_Key_O.cint,
    maOpenFolder: ImGui_Mod_Ctrl.cint or ImGui_Mod_Alt.cint or ImGui_Key_O.cint,
    maClose: ImGui_Mod_Ctrl.cint or ImGui_Key_W.cint,
    maReopen: 0, maOpenVib: 0, maOpenDat: 0, maReloadVendors: 0, maLeapSeconds: 0,
    maImportSurvey: 0, maImportShotLog: 0, maCutGather: 0, maClearShotLog: 0, maClearSurvey: 0,
    maClearJobCounts: 0,
    maImportSettings: 0,
    maImportLayout: 0,
    maExportLog: 0, maExportSettings: 0, maExportLayout: 0,
    maImportEdits: 0, maExportEdits: 0,
    maFileMemory: 0, maNewProject: 0, maOpenProject: 0, maProject: 0, maCloseProject: 0,
    maSettings: 0, maResetSettings: 0,
    maQuit: ImGui_Mod_Ctrl.cint or ImGui_Key_Q.cint,
    maUndo: ImGui_Mod_Ctrl.cint or ImGui_Key_Z.cint,
    maRedo: ImGui_Mod_Ctrl.cint or ImGui_Mod_Shift.cint or ImGui_Key_Z.cint,
    maSelectAll: ImGui_Mod_Ctrl.cint or ImGui_Key_A.cint,
    maClearEdits: 0,
    maToggleTheme: 0,
    maResetWindows: ImGui_Mod_Ctrl.cint or ImGui_Mod_Shift.cint or ImGui_Key_R.cint,
    maBringWindows: 0, maSaveLayout: 0,
    maShowFiles: 0, maShowRecords: 0, maShowMap: 0, maShowHeaders: 0, maShowJobs: 0,
    maShowMessages: 0,
    maShortcuts: ImGui_Key_F1.cint, maAbout: 0, maGenerateReference: 0,
    maReferenceArchive: 0, maCompare: 0, maFirstBreaks: 0, maTemplateOnly: 0,
    maMissingTraces: 0, maTraceQuality: 0, maVibFolder: 0, maOutput: 0, maCmpGather: 0]
    ## ImGui shows Ctrl as Cmd on macOS and matches it there; 0 = none.
  menuIcons: array[MenuAction, string] = [maOpenFile: IconOpenFile,
    maOpenFiles: IconOpenFiles, maOpenFolder: IconOpenFolder, maClose: IconClose,
    maReopen: IconRefresh, maOpenVib: IconStep, maOpenDat: IconStep,
    maReloadVendors: IconRefresh, maLeapSeconds: IconInfo,
    maImportSurvey: IconSurvey, maImportShotLog: IconTable, maCutGather: IconExport,
    maClearShotLog: IconTrash,
    maClearSurvey: IconTrash,
    maClearJobCounts: IconTrash,
    maImportSettings: IconSliders,
    maImportLayout: IconLayout,
    maExportLog: IconExport, maExportSettings: IconSliders,
    maExportLayout: IconLayout, maImportEdits: IconWriting, maExportEdits: IconWriting,
    maFileMemory: IconMemory,
    maNewProject: IconProject, maOpenProject: IconProject, maProject: IconProject,
    maCloseProject: IconClose, maSettings: IconSettings,
    maResetSettings: IconReset, maQuit: IconQuit, maUndo: IconUndo, maRedo: IconRedo,
    maSelectAll: IconList,
    maClearEdits: IconClearAll, maToggleTheme: IconTheme,
    maResetWindows: IconHome, maBringWindows: IconFit, maSaveLayout: IconSave,
    maShowFiles: IconList, maShowRecords: IconRecords, maShowMap: IconMap,
    maShowHeaders: IconTable, maShowJobs: IconTasks, maShowMessages: IconLog,
    maShortcuts: IconList, maAbout: IconInfo, maGenerateReference: IconVibrator,
    maReferenceArchive: IconReference, maCompare: IconCompare, maFirstBreaks: IconTarget,
    maTemplateOnly: IconTable, maMissingTraces: IconTable, maTraceQuality: IconTable,
    maVibFolder: IconTable, maOutput: IconExport, maCmpGather: IconPlot]
  windowIcons*: array[AppWindow, string] = [awSeismic: IconPlot, awFiles: IconList,
    awRecords: IconRecords, awMap: IconMap, awHeaders: IconTable, awJobs: IconTasks,
    awMessages: IconLog, awSpectrum: IconPulse, awAux: IconLayers, awMissing: IconWarning,
    awQuality: IconQuality, awVibFolder: IconVibQc, awOutput: IconExport,
    awShotLog: IconShift, awRules: IconFilter]
    ## The glyph of every AppWindow.

func menuIcon*(a: MenuAction): string =
  ## The glyph `a` is drawn with, in its menu and wherever that action is.
  menuIcons[a]

proc shortcutName*(a: MenuAction): string =
  ## The shortcut of `a` as shown to the user ("Ctrl+O"), or "".
  if shortcuts[a] == 0: "" else: $igGetKeyChordName(shortcuts[a])

proc redoShortcut*(): string =
  ## Both of Redo's bindings, named as the others are (Ctrl is Cmd on macOS).
  shortcutName(maRedo) & ", " &
    $igGetKeyChordName(ImGui_Mod_Ctrl.cint or ImGui_Key_Y.cint)

proc namedRows*(): seq[shortcutTable.ShortcutRow] =
  ## The shortcut list, menu rows named as this platform names them
  ## (`shortcutName`; Redo keeps both bindings).
  result = shortcutTable.shortcutRows()
  for r in result.mitems:
    if r.menu.len == 0: continue
    for a in MenuAction:
      if $a == r.menu:
        if a == maRedo: r.keys = redoShortcut()
        elif shortcuts[a] != 0: r.keys = shortcutName(a)

func menuLabel*(a: MenuAction): string =
  ## The action name used by buttons and tooltips. Some View rows use shorter labels.
  $a

proc label(a: MenuAction): string =
  menuIcons[a] & "  " & menuLabel(a)

var marked: ptr Marks ## the frame's marks while the menu is drawn (`drawMainMenu`)

# Record the text passed to ImGui, including the icon where there is one.
# The separate menu.* marks identify controls for clicks.
proc markedItem(text: string; shortcut: cstring; selected, enabled: bool;
    prefix = "menu-label."): bool =
  result = igMenuItem_Bool(text.cstring, shortcut, selected, enabled)
  marked[].mark(prefix & text)

proc markedMenu(text: string; enabled: bool): bool =
  result = igBeginMenu(text.cstring, enabled)
  marked[].mark("menu-label." & text)
  marked[].mark("menu-submenu." & text)

proc markedHeading(title: string) =
  igSeparatorText(title.cstring)
  marked[].mark("menu-label." & title)

proc beginBarMenu(title: string; prefix = "menu-title."): bool =
  result = igBeginMenu(title.cstring, true)
  marked[].mark("menu." & title)
  marked[].mark(prefix & title)

proc item(a: MenuAction; res: var MenuResult; enabled = true; prefix = "menu-label.") =
  if markedItem(label(a), shortcutName(a).cstring, false, enabled, prefix):
    res.actions.incl a
  if marked != nil: marked[].mark("menu." & $a)

proc tip(text: string; mark = ""; submenuOpen = false) =
  # An item's tooltip would be drawn over the submenu it has opened: none while it is open.
  if not submenuOpen and igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    if marked != nil and mark.len > 0: marked[].mark(mark & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc drawRecent(recent, folders: openArray[string]; res: var MenuResult) =
  ## File > Open recent: the files, then the folders, newest first.
  let open = markedMenu(IconHistory & "  Open recent", true)
  if marked != nil: marked[].mark("menu.Open recent")
  if open:
    if recent.len == 0 and folders.len == 0:
      igTextDisabled("Nothing opened yet")
    if recent.len > 0: igSeparatorText("Files")
    for i, path in recent:
      igPushID_Int(cint(i))
      if markedItem(IconOpenFile & "  " & path.extractFilename, nil, false, true, "menu-entry."):
        res.openRecent = path
      tip(path & "\nShown with its folder in the file list")
      igPopID()
    if folders.len > 0: igSeparatorText("Folders")
    for i, path in folders:
      igPushID_Int(cint(1000 + i))
      let name = if path.extractFilename.len > 0: path.extractFilename else: path
      if markedItem(IconFolder & "  " & name, nil, false, true, "menu-entry."):
        res.browseRecent = path
      tip(path & "\nIts seismic files in the file list")
      igPopID()
    if recent.len > 0 or folders.len > 0:
      igSeparator()
      if markedItem("Clear the list", nil, false, true, "menu-child."):
        res.clearRecent = true
    igEndMenu()

proc drawRecentProjects*(projects: openArray[string]; chosen: var string;
    marks: ptr Marks; prefix: string; idBase = 0) =
  ## The recent-projects list: each row the project's icon and its folder's
  ## name, or "No project opened yet". `prefix` marks the rows (`prefix` &
  ## the index, `prefix` & "none" when there is none).
  if projects.len == 0:
    igTextDisabled("No project opened yet")
    if marks != nil: marks[].mark(prefix & "none")
  for i, path in projects:
    igPushID_Int(cint(idBase + i))
    let name = path.extractFilename
    let text = IconProject & "  " & (if name.len > 0: name else: path)
    if igMenuItem_Bool(text.cstring, nil, false, true):
      chosen = path
    if marks != nil:
      marks[].mark(prefix & $i)
      marks[].mark("menu-entry." & text)
    tip(path)
    igPopID()

proc drawProjects(input: MenuInput; res: var MenuResult) =
  ## Draws the shared Project menu, with survey controls available in the default project.
  item(maNewProject, res)
  tip("A folder of its own for this job: its files' edits, its survey (imported once, " &
    "never again), its filters, presets and windows; copy the folder to hand it over")
  item(maOpenProject, res)
  tip("Open a project's folder (the folder that holds its project.nif)")
  let open = markedMenu(IconHistory & "  Recent projects", true)
  if marked != nil: marked[].mark("menu.Recent projects")
  if open:
    drawRecentProjects(input.recentProjects, res.openProject, marked, "menu.project.", 2000)
    igEndMenu()
  igSeparator()
  if markedItem(label(maProject), nil, input.projectShown, true):
    res.actions.incl maProject
  if marked != nil: marked[].mark("menu." & $maProject)
  let projectTip = if input.projectName.len > 0:
    "The project " & input.projectName & ": its data folders and its survey."
  else:
    "No project is open."
  tip(projectTip & " For choices that apply across projects, open Program settings.",
    "menu." & $maProject)
  igBeginDisabled(input.projectName.len == 0)
  let vendor = markedMenu("Vendor map", true)
  if vendor:
    if marked != nil: marked[].mark("menu.project.vendor")
    var rules = @[("Automatic", "automatic")]
    for name in input.vendorMaps: rules.add (name, name)
    rules.add ("None", "none")
    for (words, name) in rules:
      if markedItem(words, nil, input.vendorChoice == name, true, "menu-entry."):
        res.vendorMap = name
      if marked != nil: marked[].mark("menu.project.vendor " & name)
    igEndMenu()
  igEndDisabled()
  tip(if input.projectName.len > 0: "Which vendor header map decodes this project's files: " &
        "Automatic (every map loaded is offered; the most specific one that matches a file " &
        "decodes it), one map by name (only that one, and only for the files it matches), or " &
        "None" else: "A vendor map is chosen for a project: outside one, every map loaded is " &
        "offered (Automatic)", "menu.Vendor map", submenuOpen = vendor)
  let noProject = input.projectName.len == 0
  let databases = markedMenu("Database", true)
  if marked != nil: marked[].mark("menu.Database")
  if databases:
    if marked != nil: marked[].mark("menu.project.database")
    let backupOff = noProject or input.backupBusy or
      input.importBusy
    igBeginDisabled(backupOff)
    if markedItem("Backup", nil, false, true, "menu-child."):
      res.backupDatabase = true
    igEndDisabled()
    if marked != nil: marked[].mark("menu.project.database.backup")
    tip(if noProject: "No project is open"
      elif input.backupBusy: "A backup is already running"
      elif input.importBusy: "An import is already running"
      else: "Copy the open project's records database into the project folder as records.vsdb")
    let importOff = backupOff or input.folderCopyWhy.len > 0
    igBeginDisabled(importOff)
    if markedItem("Import", nil, false, true, "menu-child."):
      res.importDatabase = true
    igEndDisabled()
    if marked != nil: marked[].mark("menu.project.database.import")
    tip(if noProject: "No project is open"
      elif input.backupBusy: "A backup is already running"
      elif input.importBusy: "An import is already running"
      elif input.folderCopyWhy.len > 0: input.folderCopyWhy
      else: "Replace this computer's records database with the project folder's copy")
    igSeparator()
    if markedItem("Project databases...", nil, input.projectDbsShown, true, "menu-child."):
      res.projectDatabases = true
    if marked != nil: marked[].mark("menu.Project databases...")
    tip("This computer's project databases: name, folder, when last opened, size and " &
      "whether the project folder is still there. Deleting one does not touch the folder")
    igEndMenu()
  tip("Back up or import the records database, or list this computer's project databases",
    "menu.Database", submenuOpen = databases)
  igSeparator()
  let survey = markedMenu("Survey", true)
  marked[].mark("menu.Survey")
  if survey:
    item(maImportSurvey, res, prefix = "menu-child.")
    tip("A survey's files (SPS or SEG P1) matched to an open file's " &
      "traces, so they have their sources' and receivers' coordinates; in memory only, the " &
      "file is not changed")
    igBeginDisabled(not input.surveyImported)
    item(maClearSurvey, res, prefix = "menu-child.")
    igEndDisabled()
    tip(if input.surveyImported: ClearSurveyHelp else: NoSurveyHelp)
    igEndMenu()
  let shotLog = markedMenu("Shot log", true)
  marked[].mark("menu.Shot log")
  if shotLog:
    item(maImportShotLog, res, prefix = "menu-child.")
    tip(ImportTip)
    igBeginDisabled(not input.shotLogsLoaded)
    item(maClearShotLog, res, prefix = "menu-child.")
    igEndDisabled()
    tip(if input.shotLogsLoaded: clearShotLogHelp(input.shotTableSession) else: NoShotLogHelp)
    igEndMenu()
  igSeparator()
  item(maGenerateReference, res)
  tip("Make a sweep and keep it as a reference")
  igBeginDisabled(input.clearJobsWhy.len > 0)
  item(maClearJobCounts, res)
  igEndDisabled()
  tip(if input.clearJobsWhy.len > 0: input.clearJobsWhy else: ClearJobCountsHelp)
  igSeparator()
  igBeginDisabled(input.projectName.len == 0)
  item(maCloseProject, res)
  igEndDisabled()
  tip(CloseProjectHelp, "menu." & $maCloseProject)
  igSeparator()
  item(maSettings, res)
  tip("The program's settings: Units (metric or imperial, for a plot's masses, forces and " &
    "velocities) and the rest. For choices saved with the job, such as QC limits, open " &
    "Project settings.", "menu." & $maSettings)
  item(maImportSettings, res)
  tip("Take in the program's settings from a file exported before (here or on another " &
    "computer); those it does not hold stay as they are. The project's own choices are " &
    "not in it")
  item(maExportSettings, res)
  tip("Write the program's settings to a file of your choice, to keep or to take to " &
    "another computer. The project's own choices, such as its QC limits, stay with the " &
    "project and are not written")
  item(maResetSettings, res)
  tip("The program's settings back to their defaults (the recent files and the window's " &
    "place stay); the settings before are kept in a copy. The project is not changed")

proc drawProjectItems*(input: MenuInput; marks: var Marks): MenuResult =
  ## The Project menu's items, for that menu and for the toolbar's project
  ## button. The caller has a menu or a popup open.
  let saved = marked
  marked = addr marks
  drawProjects(input, result)
  marked = saved

proc drawLayouts(input: MenuInput; res: var MenuResult) =
  ## Window's layouts: the presets, the user's own under Load, then saving,
  ## exporting and importing one.
  markedHeading("Layouts")
  var mine = false
  for i, e in input.layouts:
    if e.preset:
      igPushID_Int(cint(i))
      if markedItem(IconLayout & "  " & e.name, nil, false, true):
        res.loadLayout = e.path
      if marked != nil: marked[].mark("menu.layout." & e.name)
      tip("Arrange the windows as this layout, which comes with viewSEG, does")
      igPopID()
    else: mine = true
  let load = markedMenu(IconLayout & "  Load", mine)
  if marked != nil: marked[].mark("menu.Load")
  if load:
    for i, e in input.layouts:
      if not e.preset:
        igPushID_Int(cint(i))
        if markedItem(e.name, nil, false, true, "menu-entry."):
          res.loadLayout = e.path
        tip("Arrange the windows as this layout does.\n" & e.path)
        igPopID()
    igEndMenu()
  tip(if mine: "Arrange the windows as a layout you saved does"
      else: "The layouts you save are listed here", "menu.Load", submenuOpen = load)
  igBeginDisabled(not input.keepsLayouts)
  item(maSaveLayout, res)
  tip("Keep the windows as they are now under a name, to load again")
  igEndDisabled()
  item(maImportLayout, res)
  tip("Arrange the windows as a layout file says, and keep it among your layouts " &
    "(Window > Load)")
  item(maExportLayout, res)
  tip("Write the windows' arrangement to a file of your choice")

proc drawEditMenu(input: MenuInput; res: var MenuResult) =
  ## Edit: the trace edits of the file the Seismic window shows.
  let on = input.editedName.len > 0
  let undo = if input.undo.len > 0: "Undo " & input.undo else: "Undo"
  if markedItem(menuIcons[maUndo] & "  " & undo, shortcutName(maUndo).cstring,
      false, input.undo.len > 0 and input.editsWait.len == 0):
    res.actions.incl maUndo
  if marked != nil: marked[].mark("menu." & $maUndo)
  tip(if input.editsWait.len > 0: input.editsWait
      elif input.undo.len > 0: "Take back the last change to the edits of " &
        input.editedName & ": " & input.undo
      elif on: "Nothing to undo in this session for " & input.editedName
      else: "No file is shown")
  let redo = if input.redo.len > 0: "Redo " & input.redo else: "Redo"
  if markedItem(menuIcons[maRedo] & "  " & redo,
      redoShortcut().cstring, false, input.redo.len > 0 and input.editsWait.len == 0):
    res.actions.incl maRedo
  if marked != nil: marked[].mark("menu." & $maRedo)
  tip(if input.editsWait.len > 0: input.editsWait
      elif input.redo.len > 0: "Make the change undone last again: " & input.redo
      else: "Nothing undone to make again")
  igSeparator()
  if markedItem(menuIcons[maSelectAll] & "  " & $maSelectAll,
      shortcutName(maSelectAll).cstring, false, input.canClose):
    res.actions.incl maSelectAll
  if marked != nil: marked[].mark("menu." & $maSelectAll)
  tip("Select every trace the Seismic window shows (as its Seismic / Aux switches and the " &
    "hidden killed traces leave them)")
  igSeparator()
  let ready = input.editsWait.len == 0 and input.gatherEditsWhy.len == 0
  item(maImportEdits, res, ready)
  tip(if input.gatherEditsWhy.len > 0: input.gatherEditsWhy
      elif ready: "Apply trace edits from a CSV or NIF list to the file shown. Edit > Undo takes " &
        "the import back in one step."
      else: input.editsWait, "menu." & $maImportEdits)
  item(maExportEdits, res, ready)
  tip(if input.gatherEditsWhy.len > 0:
        "A receiver gather is made in memory: show a source file to export its edits."
      elif ready: "Write the file's trace edits as a CSV table or a NIF document. " &
        "Edit > Import trace edits opens either format."
      else: input.editsWait, "menu." & $maExportEdits)
  if markedItem(label(maClearEdits), nil, false,
      input.edited and input.editsWait.len == 0):
    res.actions.incl maClearEdits
  if marked != nil: marked[].mark("menu." & $maClearEdits)
  tip(if input.editsWait.len > 0: input.editsWait
      elif input.edited: "Take away every kill, polarity reversal and trace filter of " &
          input.editedName &
        ", so its traces are shown as the file holds them (Undo brings them back). The " &
        "file itself is never changed"
      else: "No edits to clear")
  igSeparator()
  if markedItem(label(maFileMemory), nil, input.memoryShown, true):
    res.actions.incl maFileMemory
  if marked != nil: marked[].mark("menu." & $maFileMemory)
  tip("What viewSEG remembers about the files you opened (their kills and polarity " &
    "reversals, kept beside them, never in them): see it, and remove what is no " &
    "longer wanted")

proc windowTick(w: AppWindow; input: MenuInput; res: var MenuResult) =
  let name = if w == awSeismic and input.seismicName.len > 0: input.seismicName
             else: WindowNames[w]
  if markedItem(windowIcons[w] & "  " & name, nil, w in input.shown, true, "menu-child."):
    res.pickedWindows.incl w
  marked[].mark("menu.window." & $w)
  case w
  of awMissing: tip(MenuTip)
  of awQuality: tip(QualityTip)
  of awVibFolder: tip(FolderTip)
  else:
    tip((if w in AlwaysShown: "Always shown: a click brings it forward"
      else: "Ticked while shown. A click shows it in front when it is hidden or behind " &
        "another tab, and hides it when it is in sight") &
        (if w == awShotLog: ". " & WindowTip else: ""))

proc drawWindowTicks(input: MenuInput; res: var MenuResult) =
  if markedMenu("Windows", true):
    for w in awSeismic..awAux:
      windowTick(w, input, res)
    igEndMenu()
  if markedMenu("Grids", true):
    windowTick(awShotLog, input, res)
    if markedItem(IconSurvey & "  Imported Survey", nil, input.joinShown, true, "menu-child."):
      res.toggleJoin = true
    marked[].mark("menu.window.join")
    tip("Ticked while open: a click opens it in front, or closes it")
    windowTick(awRules, input, res)
    if markedItem(menuIcon(maReferenceArchive) & "  Reference archive", nil, input.archiveShown,
        true, "menu-child."):
      res.actions.incl maReferenceArchive
    marked[].mark("menu." & $maReferenceArchive)
    tip("The stored references, and which one the plots use")
    for w in [awMissing, awQuality, awVibFolder]:
      windowTick(w, input, res)
    igEndMenu()

proc drawSizes(res: var MenuResult) =
  ## Window > Size: Automatic with the desktop's size beside it, then the fixed sizes.
  let open = markedMenu(IconSliders & "  Size", true)
  marked[].mark("menu.Size")
  tip("How large text and icons are, on every screen. The windows keep their places " &
    "and sizes", submenuOpen = open)
  if open:
    let held = pickedSize()
    for size, percent in UiSizePercents:
      let text = if size == uiAutomatic: "Automatic (" & $automaticPercent() & " %)"
                 else: $percent & " %"
      if igMenuItem_Bool((text & "###size" & $percent).cstring, nil, size == held, true):
        res.pickedSize = some(size)
      marked[].mark("menu.size." & $percent)
      marked[].mark("menu-label." & text)
    igEndMenu()

proc drawWindowMenu(input: MenuInput; res: var MenuResult; marks: var Marks) =
  ## Draws window placement, layouts, appearance and tray controls.
  item(maResetWindows, res)
  tip("The windows as at a first start, docked in the main window (windows closed until " &
    "asked stay closed). The main window is brought onto a screen when it is off every " &
    "one. When the menus cannot be reached, start viewSEG with --reset-windows")
  item(maBringWindows, res)
  tip("The windows dragged out of the main window, wherever they are (on another screen, " &
    "on one that is gone, or past a screen's edge), and the main window itself, brought " &
    "wholly onto the screen the main window is on")
  drawLayouts(input, res)
  igSeparator()
  drawSizes(res)
  let themeLabel = IconTheme & "  Theme"
  res.themeMenu = drawThemeMenu(input.themes, input.theme, input.follows,
    themeLabel, marks)
  marks.mark("menu-label." & themeLabel)
  (res.pickedTheme, res.theme) = (res.themeMenu.picked, res.themeMenu.theme)
  item(maToggleTheme, res)
  tip("Switch to the other mode's default theme")
  if markedItem("Draw less often when idle", nil, input.idleDraw, true):
    res.toggleIdleDraw = true
  marks.mark("menu.Draw less often when idle")
  tip("When nothing changes for about half a second, the windows are drawn a few " &
    "times a second instead of every refresh. Off: drawn every refresh, as before")
  igSeparator()
  if markedItem(IconTray & "  Icon in the tray", nil, input.trayIcon, true):
    res.toggleTrayIcon = true
  if marked != nil: marked[].mark("menu.tray.icon")
  tip(if input.trayProblem.len > 0 and input.trayIcon:
        "The tray icon cannot be shown here: " & input.trayProblem
      else: "viewSEG's icon in the system tray, with a menu: Show viewSEG, Open file..., Quit")
  if markedItem(IconMinimize & "  Minimize to the tray", nil,
      input.trayMinimize and input.trayAvailable, input.trayAvailable):
    res.toggleTrayMinimize = true
  if marked != nil: marked[].mark("menu.tray.minimize")
  tip(if input.trayAvailable: "On: minimizing the main window hides it, and its windows, " &
        "in the tray instead of the taskbar; the tray icon's Show viewSEG brings it back"
      elif input.trayIcon and input.trayProblem.len > 0: "Not here: " & input.trayProblem
      elif input.trayIcon: "Needs the icon in a tray that is seen"
      else: "Needs the icon in the tray")

proc drawToolsMenu(input: MenuInput; res: var MenuResult) =
  ## Tools: the vendor maps, the leap seconds, the messages, the agent.
  item(maReloadVendors, res)
  tip("Read the vendor header maps (*.nif) again from their folders: the project's, your " &
    "settings folder, beside the program: a map dropped in while viewSEG runs is used " &
    "without a restart, and the files open show the new decode (Messages says what was " &
    "loaded)")
  item(maLeapSeconds, res)
  tip("GPS minus UTC leap seconds: the table the open files' times are read with, and a " &
    "leap second to add. Kept in leapseconds.nif beside the settings")
  igSeparator()
  item(maExportLog, res)
  tip("Write every message of this session to a text file of your choice")
  igSeparator()
  if markedItem(IconAgent & "  Agent control", nil, input.agentOn, true):
    res.toggleAgent = true
  if marked != nil: marked[].mark("menu.Agent control")
  tip("On: an AI agent (an MCP client) can operate viewSEG while you watch, through " &
    (if input.agentSocket.len > 0: input.agentSocket else: "a socket next to the " &
    "program (viewSEG --paths says where)") &
    ". For this run only. See the Agent control guide (docs/agent-control.md).")

proc drawAnalysisMenu(input: MenuInput; res: var MenuResult) =
  let open = markedMenu("Analysis", true)
  tip(if input.plotTraces > 0: "A window of the " & $input.plotTraces & " selected traces: " &
        "a spectrogram, their envelope and instantaneous frequency, a " &
        "cross-correlation against the project's reference. The plot follows Seismic unless frozen"
      elif input.canPlot: "A window of the selected traces: it opens now and shows them " &
        "once you click a trace in the Seismic window"
      else: "Open a file to plot traces, or open Compare two traces.", submenuOpen = open)
  if open:
    for e in PlotEntries:
      if not e.fft:
        if markedItem(e.icon & "  " & e.name, nil, false, input.canPlot, "menu-child."):
          (res.newPlot, res.newPlotView) = (true, e.view)
        tip(if input.canPlot: e.sentence else: OpenFileFirst)
        marked[].mark("menu.newplot." & $e.view)
    igSeparator()
    if markedItem(label(maCompare), nil, input.compareShown, true, "menu-child."):
      res.actions.incl maCompare
    marked[].mark("menu." & $maCompare)
    tip("Overlay two traces, from one file or from two, for QC")
    igEndMenu()

proc drawFileMenu(input: MenuInput; res: var MenuResult; marks: var Marks) =
  ## Draws the open, navigation and output controls before Quit.
  for a in maOpenFile .. maOpenFolder:
    item(a, res)
  drawRecent(input.recent, input.recentFolders, res)
  igSeparator()
  igBeginDisabled(not input.canClose)
  item(maClose, res)
  igEndDisabled()
  tip("Close the file the plot window shows. It is free to replace once Messages says Closed.")
  igBeginDisabled(not (input.canClose and input.canReopen))
  item(maReopen, res)
  igEndDisabled()
  tip(ReopenTip)
  if input.signature.len > 0:
    let action = if input.signature == "dat": maOpenVib else: maOpenDat
    let label = $action & (if input.pairName.len > 0: " (" & input.pairName & ")" else: "")
    if markedItem(menuIcons[action] & "  " & label, nil, false, true):
      res.actions.incl action
    marks.mark("menu." & $action)
    tip("Show the other file of this sweep in the Seismic window: the .dat's .vib, the " &
      ".vib's .dat. It is looked for when the list does not know it.")
  igSeparator()
  if markedItem(IconFollow & "  " & FollowWords, nil,
      input.followLatest, true):
    res.toggleFollow = true
  marks.mark("menu." & FollowWords)
  tip(FollowHelp)
  if markedItem(IconStep & "  Prepare the next file", nil,
      input.prepareNext, true):
    res.togglePrepare = true
  marks.mark("menu.Prepare the next file")
  tip("While a file is shown, open the next file of the list in the background " &
    "(its index and its first view), so that the next step does not wait for a slow " &
    "or network drive")
  igBeginDisabled(not input.outputReady)
  item(maOutput, res)
  igEndDisabled()
  tip(if input.outputReady: OutputTip else: input.outputWhy, "menu.Output...")
  if not input.outputReady and marked != nil:
    marked[].mark("menu.Output.disabled")
  igBeginDisabled(input.cutWhy.len > 0)
  item(maCutGather, res)
  igEndDisabled()
  tip(if input.cutWhy.len > 0: input.cutWhy else: CutMenuTip)
  # A Tape submenu goes here, before Quit.
  igSeparator()
  item(maQuit, res)

const MoreMenus = "»"

proc visibleMenus(): int =
  let spacing = igGetStyle().ItemSpacing.x
  let clip = ImDrawList_GetClipRectMax(igGetWindowDrawList())
  # A horizontal BeginMenu advances by the label and twice ItemSpacing.x.
  # Its hit box ends half a spacing before the next title.
  let room = clip.x - igGetCursorScreenPos().x + float32(int(spacing) - int(spacing / 2))
  var ends: array[BarMenu, float32]
  var width = 0'f32
  for menu in BarMenu:
    width += igCalcTextSize(($menu).cstring, nil, true, -1).x + 2 * spacing
    ends[menu] = width
  result = ends.len
  if width > room:
    let titlesRoom = room - igCalcTextSize(MoreMenus.cstring, nil, true, -1).x - 2 * spacing
    result = 0
    for menu in BarMenu:
      if ends[menu] > titlesRoom:
        break
      inc result

proc drawMenu(menu: BarMenu; input: MenuInput; res: var MenuResult; marks: var Marks) =
  case menu
  of barFile:
    drawFileMenu(input, res, marks)
  of barProject:
    res.projectMenu = true
    drawProjects(input, res)
  of barEdit:
    drawEditMenu(input, res)
  of barView:
    drawWindowTicks(input, res)
    drawAnalysisMenu(input, res)
    igSeparator()
    igBeginDisabled(not input.templateAvailable)
    if markedItem(menuIcon(maTemplateOnly) & "  Template only", nil, input.templateOnlyOn, true):
      res.actions.incl maTemplateOnly
    igEndDisabled()
    marks.mark("menu." & $maTemplateOnly)
    tip(if input.templateAvailable:
      "The Seismic window shows only the seismic traces the shot's template lists " &
        "(the relation file): the others are left out of the plot, the traces beside " &
        "them close up. Also a button on the window's strip."
    else: NeedsRelationFile)
    if markedItem(label(maFirstBreaks), nil, input.firstBreaksOn, true):
      res.actions.incl maFirstBreaks
    marked[].mark("menu." & $maFirstBreaks)
    tip("Draw, over each trace of the Seismic window, a bar where a refraction model fitted to " &
      "the picks expects the first break and another where it was picked. The model needs " &
      "source-receiver offsets: a survey, or coordinates in the file. Also a button on the " &
      "window's strip.")
  of barProcess:
    item(maCmpGather, res)
  of barTools:
    drawToolsMenu(input, res)
  of barWindow:
    drawWindowMenu(input, res, marks)
  of barHelp:
    item(maShortcuts, res)
    tip("Every key and mouse gesture, and what it does (F1)")
    item(maAbout, res)
    tip("viewSEG's version, and those of the libraries it is built on")

proc drawMainMenu*(input: MenuInput; marks: var Marks): MenuResult =
  ## The menu bar over the main window, plus the shortcuts, which work whether
  ## or not a menu is open. Its menus are marked "menu.File", "menu.Project",
  ## "menu.Edit", "menu.View", "menu.Process", "menu.Tools", "menu.Window" and "menu.Help",
  ## including when they open as submenus under "menu.»".
  ## Action marks start with "menu.", window entries with "menu.window.",
  ## and layout presets with "menu.layout.". The text passed to ImGui is marked
  ## with "menu-title." for bar titles, "menu-overflow." for titles under »,
  ## "menu-label." for rows, "menu-child." for fixed submenu choices and
  ## "menu-entry." for names from the current lists.
  result = MenuResult()
  marked = addr marks
  let typing = igGetIO_Nil().WantTextInput # a text field keeps its own Ctrl+Z
  let fileHistoryKeys = not (typing or input.shotLogFocused or input.rulesFocused)
  let waits = input.editsWait.len > 0 # the file's edits wait: their keys do nothing
  for a in MenuAction:
    if shortcuts[a] != 0 and not (typing and a == maSelectAll) and
        (fileHistoryKeys or a notin {maUndo, maRedo}) and
        not (waits and a in {maUndo, maRedo, maClearEdits}) and
        igShortcut_Nil(shortcuts[a], ImGui_InputFlags_RouteGlobal.cint):
      result.actions.incl a
  if fileHistoryKeys and not waits and igShortcut_Nil(
      ImGui_Mod_Ctrl.cint or ImGui_Key_Y.cint,
      ImGui_InputFlags_RouteGlobal.cint):
    result.actions.incl maRedo
  igPushStyleVar_Float(ImGui_StyleVar_WindowBorderSize.cint, 0) # one block with the toolbar
  let open = igBeginMainMenuBar()
  igPopStyleVar(1)
  if open:
    let visible = visibleMenus()
    let count = ord(high(BarMenu)) + 1
    for i in 0..<visible:
      let menu = BarMenu(i)
      if beginBarMenu($menu):
        drawMenu(menu, input, result, marks)
        igEndMenu()
    if visible < count:
      if beginBarMenu(MoreMenus):
        # Close a submenu that moved to the bar, leaving » open and focused.
        for i in 0..<visible:
          let title = $BarMenu(i)
          if igIsPopupOpen_Str(title.cstring, 0):
            igClosePopupToLevel(1, true)
        for i in visible..<count:
          let menu = BarMenu(i)
          if beginBarMenu($menu, "menu-overflow."):
            drawMenu(menu, input, result, marks)
            igEndMenu()
        igEndMenu()
    igEndMainMenuBar()
  marked = nil
