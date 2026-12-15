## What the window frontend keeps between frames: `Ui`, one field for each window's own
## state and for each shared part, and the titles and IDs the windows are drawn under.
## The fields are public: in the program only the modules that wire the frame together
## import this one (`app`, `uievents`, `uicontent`; tests/tlayers.nim checks; the test
## tuiparts imports it too), and each part keeps its own fields private.

import sdl3_nim
import ../../core/[state, watchdog]
import ../../remote/control
import aboutbox, chrome, clearjobcounts, clearshotlog, clearsurvey, dropzone, filelist,
  headerswindow, icons, importdb, joindialog, layoutflow, leapdialog, lookstate, mapwindow,
  memorywindow, messages, missingwindow, notices, outputwindow, plotwindows, projectdbswindow,
  projectwindow, qualitywindow, recordlist, references, reopendialog, ruleswindow,
  settingswindow, shell, shortcutswindow, shotimportmap, shotlogwindow, siminput,
  spectrumwindow, tracepanel, trayflow, vibfolderwindow, windows, comparewindow, cutgatherdialog

const
  glslVersion* = "#version 330"
    ## the GLSL version the OpenGL renderer is started with
  plotId* = "plot" ## the main plot window's ImGui ID: "###plot"
  mapId* = "map"   ## the map window's ImGui ID: "###map"
  headersTitle* = IconTable & "  Headers###headers"
    ## the Headers window's title
  messagesTitle* = IconLog & "  Messages###Messages"
    ## the Messages window's title
  filesTitle* = IconList & "  Files###files"
    ## the Files window's title
  jobsTitle* = IconTasks & "  Jobs###jobs"
    ## the Jobs window's title
  recordsTitle* = IconRecords & "  Records###records"
    ## the Records window's title
  missingTitle* = IconTable & "  Missing traces###missing"
    ## the Missing traces window's title
  qualityTitle* = IconTable & "  Trace quality###quality"
    ## the Trace quality window's title
  vibfolderTitle* = IconTable & "  Vibrator QC###vibfolder"
    ## the Vibrator QC window's title
  outputTitle* = IconLog & "  Output###output"
    ## the Output window's title
  joinTitle* = IconSurvey & "  Import survey###join"
    ## the Import survey window's title
  shotLogTitle* = IconTable & "  Shot log###shotlog"
    ## the Shot log window's title
  rulesTitle* = IconTable & "  Trace rules###rules"
    ## the Trace rules window's title
  memoryTitle* = IconMemory & "  File memory###memory"
    ## the File memory window's title
  projectDbsTitle* = IconRecords & "  Project databases###projectdbs"
    ## the Project databases window's title
  projectTitle* = IconProject & "  Project###project"
    ## the Project window's title
  newProjectTitle* = IconProject & "  New project###newproject"
    ## the New project window's title

type
  QuitWhy* = enum
    ## Why a run is ending on purpose. A stop a test asks for, and a run ended
    ## from outside, are not one of these.
    qwSystem = "by the system"
    qwWindow = "by the main window"
    qwTray = "from the tray"
    qwMenu = "from File > Quit"
    qwProject = "for a project change"
    qwAgent = "by an agent"

  QuitNote* = object
    ## How this run is ending, once a quit is asked, and whether the session
    ## log already says so.
    why*: QuitWhy ## which quit was asked
    noted*: bool ## the session log already says so

  Ui* = object
    ## The frontend's own state between frames.
    window*: ptr SDL_Window           ## the program's main SDL window
    core*: AppState                   ## the application state
    trace*: TracePanelUi              ## the main panel's plot window
    auxTrace*: TracePanelUi           ## the Aux window's plot (its own panel)
    auxSeen*: bool                    ## whether the core had the Aux window open last frame
    map*: MapUi                       ## the map window
    headers*: HeadersUi               ## the Headers window
    mapCursor*: string                ## the pointer's coordinates over the map last frame
    findUnderlay*: string             ## the underlay **Find...** is choosing a file for
    files*: FileListUi                ## the file list's window
    records*: RecordListUi            ## the record list's window
    missing*: MissingUi               ## the Missing traces window
    quality*: QualityUi               ## the Trace quality window
    vibfolder*: VibFolderUi           ## the Vibrator QC window
    output*: OutputUi                 ## the Output window
    join*: JoinUi                     ## the "Import survey" window
    shotLog*: ShotLogUi               ## the "Shot log" window
    importMap*: ImportMapUi           ## a menu import's column map, before it is written
    rules*: RulesUi                   ## the "Trace rules" window
    clearSurvey*: ClearSurveyUi       ## Clear survey's confirmation
    clearJobCounts*: ClearJobCountsUi ## Clear job counts' confirmation
    quitAsking*: bool                 ## a quit waits for the answer: work is still writing
    quit*: QuitNote                   ## why, once the ask is answered, and that the log says so
    clearShotLog*: ClearShotLogUi     ## Clear shot log's confirmation
    importDb*: ImportDbUi             ## Import's confirmation
    memory*: MemoryUi                 ## the "File memory" window
    projectDbs*: ProjectDbsUi         ## the "Project databases" window
    refs*: ReferencesUi               ## the Reference archive window and Generate
    project*: ProjectUi               ## the "Project" and "New project" windows
    titled*: string                   ## the main window's title, as set last
    reopen*: ReopenUi                 ## the "Reopen with options" dialog
    about*: AboutUi                   ## Help > About viewSEG
    shortcuts*: ShortcutsUi           ## Help > Keyboard shortcuts
    settingsWin*: SettingsUi          ## Project > Settings
    leap*: LeapUi                     ## Tools > Leap seconds
    cut*: CutUi                       ## Project > Slice by shot log
    spectra*: SpectraUi               ## the spectrum windows: the live panel, the FFT windows
    compare*: CompareUi               ## the compare window: two traces, A and B
    plotWins*: PlotWindowsUi          ## the analysis windows (New plot)
    drops*: DropZone                  ## files dropped on the window, kept by `dropzone`
    windows*: WindowsUi               ## which windows are shown (the Window menu)
    notices*: Notices                 ## the notices of ended jobs on screen, kept by `notices`
    pick*: Pick                       ## under the mouse in the plot last frame: the readout
    logView*: LogView                 ## the Messages window's view of the log
    askSeen*: string                  ## the newest ask the Messages window was shown for
    echoed*: int                      ## the core log's entries echoed to stdout so far
    echoing*: bool                    ## stdout is a terminal
    dog*: FrameWatchdog               ## times each frame's parts (debug builds)
    slow*: SlowFrameDigest            ## slow frames gathered for the log
    marks*: Marks                     ## the named places this frame drew, for tests and agents
    look*: Look
      ## the theme drawn with, its fonts and the display scale, kept by
      ## `lookstate` (View > Theme, a preview, the system's mode)
    layout*: LayoutFlow
      ## the docking layout, Save layout and whether the main window moved,
      ## kept by `layoutflow`
    running*: bool ## the frame loop goes on while this is true
    agent*: AgentControl ## agent control: off until turned on
    statusJob*: JobId = NoJob ## the job the status bar showed last frame (it keeps showing it)
    refusalClosed*: int ## `openRefusals` when the user closed the warning line
    agentSocket*: string ## where it listens; "" until first needed
    version*: string ## the program's version, for agents
    dialogs*: DialogHook ## `RunOptions.dialogs`
    tray*: TrayFlow
      ## the tray icon and the main window hidden in it, kept by `trayflow`
    sim*: SimInput ## test input waiting for a frame (`moveMouse`, `typeText` and the others)

  DialogHook* = proc (kind: DialogKind; location: string): seq[string] {.closure.}
    ## Stands for the system's file dialogs (tests): given the dialog asked
    ## for and where it starts, the paths chosen; none for a cancel.

