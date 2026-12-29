## The Dear ImGui frontend: imguin (Dear ImGui with docking and multi-viewports,
## plus ImPlot) on SDL3 and OpenGL 3. Only `ui/imgui/` may import imguin, ImPlot
## or SDL (docs/architecture.md).
##
## The window holds a menu bar, an icon toolbar, a dockspace with the file
## list (`filelist`), the record list (`recordlist`), the trace panel
## (`tracepanel`), the map (`mapwindow`), the Headers window (`headerswindow`), the Jobs
## window (`jobswindow`), the Messages window, the Missing traces window
## (`missingwindow`), the Trace quality window (`qualitywindow`) and the Vibrator
## QC window (`vibfolderwindow`), and a status bar with the
## running job's progress and its Cancel button, and the readout of what
## lies under the mouse in the plot (or its coordinates on the map); files
## and folders dropped on the window are opened (`dropzone`), the notices of ended jobs
## are shown over the status bar (`notices`);
## `-d:imguiDemo` adds the Dear ImGui demo window. The look comes from a theme file
## (`view/theme`, `style`, `fonts`), kept in `lookstate`; the docking layout,
## Save layout and bringing windows back onto a screen are in `layoutflow`;
## the shell services (dialogs, system theme, icon, tray) are in `shell`, DPI
## handling in `dpi`, the chrome in `chrome`, the frames the OS draws around
## the windows in `frames`. What one frame draws is `uicontent`. What a menu
## action, a shell event, a quit and the agent-control switch do is `uievents`.
## What the frontend keeps between frames is `uistate`.
##
## With `RunOptions.tray` the program's icon is in the system tray while the
## settings say so (`Settings.tray.icon`, Window > Icon in the tray), with a
## menu: Show viewSEG, Open file..., Quit. With `Settings.tray.minimize` too,
## minimizing the main window hides it (and the windows dragged out of it,
## its SDL children) in the tray; Show viewSEG brings it back as it was (`trayflow`).
##
## The application state (`core/state`) lives here, on the UI thread: each
## frame drains its inbox, and the Messages window shows its log, where the
## frontend's own messages go too; with `RunOptions.persist` the log is also
## written to this run's session log file (`core/state.logTo`) and to its messages file in
## the project's Logs folder (`core/state.logToProject`). File > Open file and the files named on the
## command line (`RunOptions.openPaths`) are opened by `core`'s open job, with
## parseSEG's index cache in `RunOptions.indexCacheDir`. Debug builds time
## every frame (`core/watchdog`) and log the frames whose work is over budget,
## with what the frame was doing, at most once a second.
##
## A start-up step that fails (SDL, the window, OpenGL 3.3, either ImGui
## backend, or opening a usable project) is reported in a message box, on stderr if open and in
## `<logs>/startup-failure.log`, and `run` returns 1. A second start on the
## same data folder is said the same way, in one sentence (`claimInstance`),
## and `run` is not called. In release builds a failed Dear ImGui check is
## logged instead of aborting (`asserts`).

import std/[atomics, math, options, os, strutils, terminal, times]
import asserts # before imguin: Nim keys its cache of imguin's C++ objects on the
               # C flags in force when imguin is compiled, and this adds one
import sdl3_nim
import imguin/[cimgui, impl_sdl3, impl_opengl]
import imguin/glad/gl
import ../../core/[agentask, crashlogs, explain, geometry, leapfile, pickstrip,
  watchdog, writeest]
import ../../core/state except stopAsked
from parseSEG import index
from ../../core/vibfolderqc import FolderRow
import ../../core/app/relaunch
from ../../core/app/pickstate import basisOf
import ../../platform/[diskspace, paths, trayguard]
import ../../remote/control
import curveplot as curveplotui
from leapdialog import draftProblem
import ../../view/[breakbars, breakpaint, plotink]
import agentshot, chrome, dpi, filelist, frames, genpreview, headerswindow, joindialog,
  cutgatherdialog, mapwindow, messages, vibfolderwindow, plotwindows, projectwindow,
  references, reopendialog, shell, spectrumwindow, style, tracepanel, windows
import dropzone, framepace, layoutflow, lookstate, mainwindow, quitflow, siminput, startup, trayflow
import uistate, uievents, uicontent

# What an importer of app named before, by name: `export startup` would pass the
# module on too, and `startup.writeFailureLog` would reach a name that was private.
export failureLogName, StartupStep, StartupFailure, FailureHook, failureText,
  InstanceLockName, AlreadyRunningText, InstanceClaim, claimInstance, releaseInstance,
  sayAlreadyRunning
export SimKey, SimMod, DialogHook
export ThemeChoice, theme, messages, ImguiCheck, tracepanel, mapwindow, AppWindow, DialogKind,
  SpectraUi, readoutOf

type
  FrameInfo* = object
    ## What a frame hook sees. The hook runs after the main window is drawn and
    ## before its buffers swap, with its GL context current.
    index*: int ## 0 for the first frame
    width*, height*: int ## framebuffer size in pixels
    theme*: Theme ## the theme the frame was drawn with
    scale*: float32 ## the main window's UI scale (1 = 100 %)
    ui: ptr Ui

  FrameHook* = proc (frame: FrameInfo) {.closure.}

  RunOptions* = object
    maxFrames*: int            ## stop after this many frames; 0 runs until the window closes
    onFrame*: FrameHook        ## called once per frame, nil for none
    quitDiskLimit*: Duration
      ## how long the quit waits for the disk to write the settings and the
      ## rest; zero for `DiskQuitLimit`. A test of a slow disk sets it high:
      ## a busy machine's `fsync` takes seconds, and the quit gives up on it.
    allowToolkitErrors*: bool
      ## a run with `onFrame` (a test) fails on a Dear ImGui check that fails (a Pop...()
      ## too many times, an unbalanced Begin/End or ID stack): a debug build aborts at it,
      ## a release build raises `AssertionDefect` at the end of `run`; true for a test
      ## that causes one on purpose
    theme*: ThemeChoice
      ## `followSystem` (the default) also honours the VIEWSEG_THEME
      ## environment variable.
    themeName*: string
      ## a theme file to use: a name from the theme folders or a path; "" for
      ## the choice above
    assetDirs*: Option[seq[string]]
      ## where `fonts/` and `themes/` are looked up; default `paths.assetDirs()`
    userThemeDir*: Option[string]
      ## the user's own themes, searched first; default `<config>/themes`
    logDir*: Option[string]
      ## where a start-up failure is written; default `paths.logDir()`
    onFailure*: FailureHook
      ## called when start-up fails; nil shows a message box
    openPaths*: seq[string]
      ## command-line paths to open; a project folder or document supplies the startup project
    indexCacheDir*: Option[string]
      ## where parseSEG's index caches go; default `<cache>/index`
    persist*: bool
      ## read the settings from `configDir` at start and save them there as
      ## they change, and write this run's session log in `logDir` and its
      ## messages file in the project's Logs folder (the program does; tests choose)
    configDir*: Option[string]
      ## where the settings are kept; default `paths.configDir()`
    pathContext*: Option[PathContext]
      ## path rules for frontend startup; defaults to the process's `paths.currentContext()`
    vendorFolders*: Option[seq[VendorFolder]]
      ## where vendor header maps are loaded from (besides the project's), in
      ## order of preference; default: `<configDir>/vendormaps`, the program's
      ## and `PARSESEG_VENDOR_PATH`'s folders. Only with `persist`.
    prepareVendorFolder*: string
      ## program folder to prepare on the vendor worker, if given
    version*: string
      ## the program's version, logged first ("" for none)
    windowSize*: (int, int)
      ## the main window's size in pixels at 100 %; (0, 0) for the default
    maxTextureSize*: int
      ## the largest texture side the plot uses; 0 for the GPU's limit
      ## (tests set a small one, so that tiles are cut into blocks)
    agent*: bool
      ## start with agent control on (`--mcp`); Tools > Agent control turns it
      ## on and off in any case
    agentSocket*: string
      ## the socket agent control listens on; "" for `paths.agentSocket()`
    agentLevel*: Option[AgentLevel]
      ## the level for this run (`--mcp-level`); none uses the settings. It
      ## does not change what a save writes
    dialogs*: DialogHook
      ## answers the file dialogs in place of the system's; nil shows them
    resetWindows*: bool
      ## start with the windows as at a first start (`--reset-windows`): the
      ## saved layout is not used, and the main window opens on the primary
      ## screen at its default size; every other setting is as saved
    tray*: bool
      ## the program's icon may be in the system tray (`Settings.tray`); the
      ## program sets it, tests choose (a tray loads GTK on Linux)
    project*: Option[string]
      ## the project folder to open at the start (`--project`), in place of the one open at
      ## the last quit; "" for the default project; none for the usual start
    projectBy*: CommandOrigin
      ## who asked for `project`: an agent's (`--project-by-agent`, when the program starts
      ## again in a project an agent asked for) is opened for the session only
    fullscreen*: Option[(int, int)]
      ## the main window opens fullscreen on the screen with this top-left corner, or on
      ## the primary screen when none is there (`--fullscreen`); none for an ordinary start
    relaunch*: bool
      ## Project > Open, New and Close, with a project open, quit and start the program
      ## again in the chosen project (`core/app/relaunch`); the program sets it, tests
      ## choose (without it the project changes inside the window). A quit asked by the
      ## frame in which the new start is asked for wins: the program does not start again
    keepPace*: bool ## keep the real wait under a frame hook
    simulate: set[StartupStep] ## tests: these steps fail without being tried

proc readPixel*(frame: FrameInfo; x, y: int): Rgba =
  ## The colour at (`x`, `y`) of the frame being drawn, in framebuffer pixels
  ## from the top-left corner. Only valid inside a frame hook.
  if x notin 0 ..< frame.width or y notin 0 ..< frame.height:
    raise newException(ValueError, "pixel (" & $x & ", " & $y & ") is outside the " &
      $frame.width & "x" & $frame.height & " framebuffer")
  var px: array[4, uint8]
  glPixelStorei(GL_PACK_ALIGNMENT, 1)
  glReadPixels(x.GLint, GLint(frame.height - 1 - y), 1, 1, GL_RGBA, GL_UNSIGNED_BYTE,
    addr px)
  Rgba(r: px[0], g: px[1], b: px[2], a: px[3])

proc readFrame*(frame: FrameInfo): seq[Rgba] =
  ## The whole frame, row by row from the top, opaque. Only valid inside a
  ## frame hook.
  var raw = newSeq[uint8](frame.width * frame.height * 4)
  glPixelStorei(GL_PACK_ALIGNMENT, 1)
  glReadPixels(0, 0, frame.width.GLint, frame.height.GLint, GL_RGBA, GL_UNSIGNED_BYTE,
    addr raw[0])
  result = newSeq[Rgba](frame.width * frame.height)
  for y in 0 ..< frame.height:
    let src = (frame.height - 1 - y) * frame.width * 4         # GL rows start at the bottom
    for x in 0 ..< frame.width:
      let i = src + 4 * x
      result[y * frame.width + x] = Rgba(r: raw[i], g: raw[i + 1], b: raw[i + 2], a: 255)

proc savePng*(frame: FrameInfo; path: string): bool =
  ## Writes the frame being drawn to `path` as a PNG (SDL's own encoder).
  ## Only valid inside a frame hook. False, with SDL's error on stderr
  ## (`writeDiagnostic`), when it cannot be written.
  var pixels = frame.readFrame()
  let surface = SDL_CreateSurfaceFrom(frame.width.cint, frame.height.cint,
    SDL_PIXELFORMAT_RGBA32, addr pixels[0], cint(frame.width * 4))
  result = not surface.isNil and SDL_SavePNG(surface, path.cstring)
  if not surface.isNil:
    SDL_DestroySurface(surface)
  if not result:
    writeDiagnostic("cannot write " & path & ": " & $SDL_GetError())

proc markOf*(frame: FrameInfo; name: string): Rect =
  ## Where the named part (`"toolbar"`, `"statusbar"`, `"seismic"`,
  ## `"tool.Open file"`, `"tool.Open folder"` ...) was drawn in this frame, in
  ## framebuffer pixels; an empty rectangle when it was not.
  result = Rect()
  for (n, r) in frame.ui.marks:
    if n == name: result = r

proc modalOpen*(frame: FrameInfo): bool =
  ## A modal popup is open and visible (Dear ImGui dims the rest of the window behind it).
  ## For tests.
  not igGetTopMostAndVisiblePopupModal().isNil

proc workArea*(frame: FrameInfo): Rect =
  ## The main window's work area (under the menu bar), in the marks' units. For tests.
  let vp = igGetMainViewport()
  let k = igGetIO_Nil().DisplayFramebufferScale
  Rect(pos: vec2((vp.WorkPos.x - vp.Pos.x) * k.x, (vp.WorkPos.y - vp.Pos.y) * k.y),
    size: vec2(vp.WorkSize.x * k.x, vp.WorkSize.y * k.y))

proc keepInMainWindow*(frame: FrameInfo) =
  ## Dear ImGui draws every window inside the main one from now on (no window of its own
  ## for a dialog or popup), so a screenshot of the frame holds them. For tests.
  let io = igGetIO_Nil()
  io.ConfigFlags = io.ConfigFlags and not ImGui_ConfigFlags_ViewportsEnable.cint

proc markNames*(frame: FrameInfo; prefix: string): seq[string] =
  ## The names of the parts drawn in this frame that start with `prefix`
  ## (`markOf`), in the order drawn.
  for (n, r) in frame.ui.marks:
    if n.startsWith(prefix): result.add n

proc windowName*(frame: FrameInfo; id: string): string =
  ## The full name of the window whose ImGui ID is `id` (`"plot"`, `"files"`
  ## ...): its title, then `###` and the ID; "" when there is none.
  let w = igFindWindowByName(("###" & id).cstring)
  if w == nil: "" else: $w.Name

proc idConflict*(frame: FrameInfo): bool =
  ## Dear ImGui shows its "visible items with conflicting ID" tooltip this
  ## frame: two items under the pointer share an id (it finds that only for
  ## the item the pointer is on). For tests.
  let w = igFindWindowByName("##Tooltip_Error")
  w != nil and w.Active

proc chooseTheme*(frame: FrameInfo; name: string) =
  ## Picks theme file `name` ("" follows the system) as Window > Theme does;
  ## it applies after this frame.
  var s = frame.ui.core.settings
  s.theme = name
  frame.ui.core.apply Command(kind: ckSettings, settings: s)

proc showVibFolderTable*(frame: FrameInfo; rows: seq[FolderRow]) =
  ## Shows `rows` in the Vibrator QC results table, without a run. For tests.
  frame.ui.vibfolder.showRows(rows)

proc vibFolderViewBuilds*(frame: FrameInfo): int =
  ## How many times that window has built its shown rows. For tests.
  frame.ui.vibfolder.viewBuilds

proc messages*(frame: FrameInfo): seq[Message] =
  ## What the Messages window holds: the log's entries, oldest first, each
  ## as one line.
  for e in frame.ui.core.log:
    result.add Message(level: levelOf(e.severity), text: line(e))

proc shownMessages*(frame: FrameInfo): int =
  ## How many lines the Messages window shows (for tests).
  frame.ui.logView.shown

proc messageScroll*(frame: FrameInfo): float32 =
  ## How far the Messages window's lines are scrolled (for tests).
  frame.ui.logView.scrolled

proc layoutText*(frame: FrameInfo): string =
  ## How Dear ImGui would save the windows' arrangement now (for tests).
  $igSaveIniSettingsToMemory(nil)

proc resetLayout*(frame: FrameInfo) =
  ## Puts the windows back where they are at a first start, as Window >
  ## Reset the windows does; it takes effect next frame.
  frame.ui.layout.clearDone()
  frame.ui.windows.showAll()

proc arrangeWindows*(frame: FrameInfo; text: string) =
  ## Arranges the windows as Dear ImGui's layout `text` says, after this
  ## frame, as loading a layout does (for tests).
  frame.ui.layout.queueArrange(text)

type
  WindowPlace* = object
    ## Where one of the windows the main window docks is (`windowPlace`).
    shown*: bool   ## drawn this frame
    inSight*: bool ## drawn and not behind another tab
    docked*: bool  ## docked in the main window's dockspace
    apart*: bool   ## in a window of the desktop's own, outside the main window
    rect*: Rect    ## where, in the desktop's coordinates

proc windowPlace*(frame: FrameInfo; id: string): WindowPlace =
  ## Where the window whose ImGui ID is `id` (`"files"`, `"plot"` ...) is in
  ## this frame (for tests).
  result = WindowPlace()
  let w = igFindWindowByName(("###" & id).cstring)
  if w != nil:
    result.shown = w.Active
    result.inSight = w.Active and not w.Hidden
    result.rect = Rect(pos: vec2(w.Pos.x, w.Pos.y), size: vec2(w.Size.x, w.Size.y))
    result.apart = cast[pointer](w.Viewport) != cast[pointer](igGetMainViewport())
    var node = if w.DockIsActive: w.DockNode else: nil
    while node != nil and node.ParentNode != nil: node = node.ParentNode
    result.docked = node != nil and node.ID == frame.ui.windows.dockspace

proc tabCloseAt*(frame: FrameInfo; id: string): Vec2 =
  ## Where the close button of the tab of the docked window `id` is, in framebuffer
  ## pixels of the main window, as the marks give them (for tests); (0, 0) when the
  ## window has no tab bar.
  let w = igFindWindowByName(("###" & id).cstring)
  if w != nil and w.DockNode != nil and w.DockNode.TabBar != nil:
    let bar = w.DockNode.TabBar
    for i in 0 ..< bar.Tabs.Size:
      let tab = cast[ptr UncheckedArray[ImGuiTabItem]](bar.Tabs.Data)[i]
      if tab.ID == w.TabId:
        let style = igGetStyle()
        let right = bar.BarRect.Min.x + tab.Offset - bar.ScrollingAnim + tab.Width
        let at = ImVec2_c(x: right - style.FramePadding.x - igGetFontSize() * 0.5,
          y: (bar.BarRect.Min.y + bar.BarRect.Max.y) / 2)
        let sc = igGetIO_Nil().DisplayFramebufferScale
        let o = igGetMainViewport().Pos
        return vec2((at.x - o.x) * sc.x, (at.y - o.y) * sc.y)

proc mainWindowRect*(frame: FrameInfo): Rect =
  ## Where the main window is, in the desktop's coordinates (for tests).
  let vp = igGetMainViewport()
  Rect(pos: vec2(vp.Pos.x, vp.Pos.y), size: vec2(vp.Size.x, vp.Size.y))

proc hiddenWindows*(frame: FrameInfo): set[AppWindow] =
  ## The hidden dockable windows (for tests).
  frame.ui.windows.hidden

proc screens*(frame: FrameInfo): seq[Rect] =
  ## The screens' usable areas, in the desktop's coordinates (for tests).
  screensNow()[0]

proc moveMainWindow*(frame: FrameInfo; x, y: int) =
  ## Moves the main window to (`x`, `y`) in the desktop's coordinates, as
  ## the user would by its title bar (for tests).
  discard SDL_SetWindowPosition(frame.ui.window, cint(x), cint(y))

proc stop*(frame: FrameInfo) =
  ## Ends the run after this frame, without the question a quit by the user asks.
  frame.ui.running = false

proc sayClosed*(frame: FrameInfo) =
  ## Tells the frame loop the user closed the main window, as the desktop does.
  ## For tests.
  var ev: SDL_Event
  ev.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
    windowID: SDL_GetWindowID(frame.ui.window))
  discard SDL_PushEvent(addr ev)

proc sayMinimized*(frame: FrameInfo) =
  ## Tells the frame loop the main window was minimized, as the desktop does
  ## (an X server without a window manager minimizes nothing). For tests.
  var ev: SDL_Event
  ev.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_MINIMIZED,
    windowID: SDL_GetWindowID(frame.ui.window))
  discard SDL_PushEvent(addr ev)

proc inTray*(frame: FrameInfo): bool =
  ## The main window is hidden in the tray (Window > Minimize to the tray).
  frame.ui.tray.inTray

proc trayHides*(frame: FrameInfo): int =
  ## How many times the main window was hidden in the tray since the start.
  frame.ui.tray.hides

proc mainWindowHidden*(frame: FrameInfo): bool =
  ## SDL says the main window is hidden.
  (SDL_GetWindowFlags(frame.ui.window) and SDL_WINDOW_HIDDEN) != 0

proc trayProblem*(frame: FrameInfo): string =
  ## Why the tray icon could not be shown; "" when it could or was not asked.
  frame.ui.tray.problem

proc moveMouse*(frame: FrameInfo; at: Vec2) =
  ## Moves the mouse pointer to `at` (framebuffer pixels from the window's
  ## top-left corner), as the user would; the UI sees it from the next frame.
  ## For tests: press with `pressMouse` a frame or two later.
  frame.ui.sim.moveMouse(frame.ui.window, at)

proc pressMouse*(frame: FrameInfo; at: Vec2; down: bool; button = 1) =
  ## Presses (`down`) or releases a mouse button (1 left, 2 middle, 3 right)
  ## at `at`, where `moveMouse` put the pointer. For tests. A press and a
  ## release left in one frame are delivered on two frames (`deliverInput`).
  frame.ui.sim.pressMouse(frame.ui.window, at, down, button)

proc inputWaiting*(frame: FrameInfo): bool =
  ## Whether input a test queued has not been handed to the window yet. For tests.
  frame.ui.sim.waiting

proc scrollWheel*(frame: FrameInfo; at: Vec2; notches: float32; sideways = 0'f32) =
  ## Turns the mouse wheel by `notches` (up is positive) and sideways
  ## (right is positive) with the pointer at `at`. For tests; modifiers come
  ## from the last `pressKey`.
  frame.ui.sim.scrollWheel(frame.ui.window, at, notches, sideways)

proc pressKey*(frame: FrameInfo; key: SimKey; down: bool; mods: set[SimMod] = {}) =
  ## Presses (`down`) or releases `key` with `mods` held, as the keyboard
  ## would. For tests. Queued with the pointer, so a key released after a
  ## click is still held when the click is taken.
  frame.ui.sim.pressKey(frame.ui.window, key, down, mods)

proc resizeWindow*(frame: FrameInfo; width, height: int) =
  ## Gives the main window a new size in window coordinates, as the user
  ## would by its edge. For tests.
  discard SDL_SetWindowSize(frame.ui.window, cint(width), cint(height))

proc windowSize*(frame: FrameInfo): (int, int) =
  ## The main window's size in window coordinates (for tests).
  var w, h: cint
  discard SDL_GetWindowSize(frame.ui.window, addr w, addr h)
  (w.int, h.int)

proc typeText*(frame: FrameInfo; text: string) =
  ## Types `text` into the item that has the keyboard, as text input
  ## would. For tests.
  frame.ui.sim.typeText(frame.ui.window, text)

proc dropPaths*(frame: FrameInfo; paths: openArray[string]; at = vec2(-1, -1)) =
  ## Drops `paths` (files or folders) on the main window, as a file manager
  ## would, with the pointer at `at` (framebuffer pixels from the window's top-left
  ## corner, as `moveMouse` takes them; the default is nowhere on the window). For tests.
  frame.ui.sim.dropPaths(frame.ui.window, paths, at)

proc typing*(frame: FrameInfo): bool =
  ## Whether a text box has the keyboard (for tests).
  igGetIO_Nil().WantTextInput

proc pick*(frame: FrameInfo): Pick =
  ## What lies under the mouse in the plot, as this frame found it: what
  ## the status bar reads out next.
  frame.ui.pick

proc core*(frame: FrameInfo): lent AppState =
  ## The application state as this frame drew it.
  frame.ui.core

proc tracePanel*(frame: FrameInfo): lent TracePanelUi =
  ## The main plot window's state as this frame drew it: `drawnView`,
  ## `densityImage`.
  frame.ui.trace

proc auxTracePanel*(frame: FrameInfo): lent TracePanelUi =
  ## The Aux window's plot state as this frame drew it (`drawnView`, `plotShown`).
  frame.ui.auxTrace

proc joinWindow*(frame: FrameInfo): lent JoinUi =
  ## The "Import survey" window's state (`shown`).
  frame.ui.join

proc projectWindows*(frame: FrameInfo): lent ProjectUi =
  ## The "Project" and "New project" windows' state (`shown`, `making`).
  frame.ui.project

proc windowTitle*(frame: FrameInfo): string =
  ## The main window's title, as set last.
  frame.ui.titled

proc addJoinFiles*(frame: FrameInfo; paths: openArray[string]) =
  ## Adds `paths` to the survey files of the "Import survey" window, as its
  ## "Add files..." dialog does (tests cannot drive the system's dialog).
  frame.ui.join.addFiles(paths)

proc plotWindows*(frame: FrameInfo): lent PlotWindowsUi =
  ## The analysis windows' state (New plot), for tests.
  frame.ui.plotWins

proc spectraWindows*(frame: FrameInfo): lent SpectraUi =
  ## The spectrum windows' frontend state (tests: what each read under the pointer).
  frame.ui.spectra

proc reopenDialog*(frame: FrameInfo): lent ReopenUi =
  ## The "Reopen with options" dialog's state (`shown`).
  frame.ui.reopen

proc headersWindow*(frame: FrameInfo): lent HeadersUi =
  ## The Headers window's state as this frame drew it: `summaryPicked`.
  frame.ui.headers

proc mapWindow*(frame: FrameInfo): lent MapUi =
  ## The map window's state as this frame drew it: `mapShown`,
  ## `hoveredPoints`, `pointTexts`, `rulerText`, `scaleText`.
  frame.ui.map

proc mapCursor*(frame: FrameInfo): lent string =
  ## The coordinates the status bar shows for the pointer over the map;
  ## "" when it is not over the map (for tests).
  frame.ui.mapCursor

proc showView*(frame: FrameInfo; v: Viewport) =
  ## Pans and zooms the main plot to `v` next frame, as the user would.
  frame.ui.trace.show(v)

proc showMapView*(frame: FrameInfo; v: MapView) =
  ## Gives the map the centre and scale of `v` next frame, as a pan or zoom
  ## of the user's would.
  frame.ui.map.show(v)

proc apply*(frame: FrameInfo; cmd: Command) =
  ## Applies `cmd` as a control of the window would (for tests).
  frame.ui.core.apply cmd

proc flush*(frame: FrameInfo) =
  ## Saves the project and what is remembered now, without waiting for
  ## `SaveDelay` (for tests).
  frame.ui.core.flushFiles()

proc agentControl*(frame: FrameInfo): lent AgentControl =
  ## Agent control as this frame left it: `running`, `clients`, `path`.
  frame.ui.agent

proc askWrite*(frame: FrameInfo; cmd: Command): bool =
  ## An agent's write at level write, as the door treats it: parked and asked when no grant
  ## covers it (for tests). True when it was asked.
  frame.ui.core.agentLevel = alWrite
  frame.ui.core.considerWrite(cmd).door == wdAsked


proc setAgentControl*(frame: FrameInfo; on: bool) =
  ## Turns agent control on or off, as Tools > Agent control does.
  if on != frame.ui.agent.running: frame.ui[].toggleAgent()









proc moveFloatingWindow*(frame: FrameInfo; titlePart: string; x, y: float32): bool =
  ## Puts the floating window whose title holds `titlePart` at (`x`, `y`) on the desktop,
  ## as a layout from a file does. For tests.
  moveFloating(titlePart, x, y)

proc bringAllWindows*(frame: FrameInfo) =
  ## Window > Bring all windows onto this screen. For tests.
  frame.ui.layout.bringWindows(frame.ui.window, frame.ui.core)





proc fail(opts: RunOptions; step: StartupStep; reason: string; window: ptr SDL_Window = nil): int =
  ## Reports a failed start-up step everywhere the user may look; returns the
  ## exit code, 1. Finishes the crash log before the message box.
  let dir = if opts.logDir.isSome: opts.logDir.get
            else: currentContext().logDir
  var f = StartupFailure(step: step, reason: reason)
  let glLibrary = $SDL_GetHint(SDL_HINT_OPENGL_LIBRARY)
  f.logFile = writeFailureLog(dir, failureText(step, reason, dir / failureLogName, glLibrary))
  f.text = failureText(step, reason, f.logFile, glLibrary)
  # The box waits for the user, who may end the program or the session instead of
  # closing it: a crash file still open then stays behind, empty.
  finishCrashLog()
  writeDiagnostic(f.text.replace("\n\n", "\n  "))
  if window != nil and step == ssProject:
    f.text = wrapStartupDialog(f.text, window)
  if opts.onFailure != nil:
    opts.onFailure(f)
  elif not SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "viewSEG cannot start",
      f.text.cstring, nil):
    writeDiagnostic("no message box either: " & $SDL_GetError())
  1

proc sdlError(): string = $SDL_GetError()

proc shoot(ui: var Ui; target: string): Shot =
  ## The pixels of `target` (`ShotTargets`) as this frame drew it, for agent
  ## control: the plot's own image, or a part of the frame's back buffer.
  ## Read back only: agent control's thread scales and encodes them.
  var pixels: seq[Rgba]
  var w, h = 0
  if target in ["plot", "aux plot"]:
    # The image is the plot's last: not what the window shows when it shows
    # no plot now (every trace hidden, a gather being read, behind a tab).
    let aux = target == "aux plot"
    let window = if aux: "Aux" else: "Seismic"
    template tp: untyped = (if aux: ui.auxTrace else: ui.trace)
    if tp.plotShown: (pixels, w, h) = tp.plotImage
    if tp.plotShown and (w <= 1 or h <= 1):
      return Shot(error: "the " & window & " window leaves its plot no room (" & $w & " x " &
        $h & " pixels): make the window larger")
    if w <= 0 or h <= 0:
      let why = tp.instead
      return Shot(error: "the " & window & " window shows no picture of traces now" &
        (if why.len > 0: ": it says \"" & why & "\"" else: ""))
  else:
    var fw, fh: cint
    discard SDL_GetWindowSizeInPixels(ui.window, addr fw, addr fh)
    var r = Rect(pos: vec2(0, 0), size: vec2(fw.float32, fh.float32))
    if target != "window":
      var name = if target == "seismic": ui.core.windowTitle(MainPanel).toLowerAscii
                 else: target
      if target == "fft": # the FFT window opened last
        name = ""
        if ui.core.spectra.len > 1: name = "fft " & $ui.core.spectra[^1].id
      r = Rect()
      for (n, m) in ui.marks:
        if n == name: r = m
      if r.size.x < 1 or r.size.y < 1:
        return Shot(error: "the " & target & " window is not on screen (closed, behind " &
          "another tab, or in a window of its own)")
      if name.startsWith("new plot "):
        # a picture of the frame holds what is in front of the window, not it
        var id = 0
        try: id = parseInt(name["new plot ".len .. ^1])
        except ValueError: discard
        var all: seq[int] = @[]
        for w in ui.core.plots: all.add w.id
        let cover = ui.plotWins.coveredBy(id, r, all)
        if cover.len > 0:
          return Shot(error: name & " is covered by another window (" & cover & "): it " &
            "is being brought forward, ask again")
    let x0 = clamp(int(r.pos.x), 0, fw.int)
    let y0 = clamp(int(r.pos.y), 0, fh.int)
    w = clamp(int(r.pos.x + r.size.x), 0, fw.int) - x0
    h = clamp(int(r.pos.y + r.size.y), 0, fh.int) - y0
    if w <= 0 or h <= 0:
      return Shot(error: "the " & target & " window is outside the main window")
    pixels = readRegion(fh.int, x0, y0, w, h)
  Shot(pixels: move pixels, width: w, height: h)

proc shootStrip(ui: var Ui; panel: PanelId; ask: StripAsk; breaks: FirstBreaks;
    region: var PixelRect): Shot =
  ## The part `ask` covers of the plot image of `panel` (the Seismic window's, or the Aux
  ## window's: the one `plot` and `aux plot` take, pixels that are the data at the panel's
  ## view) with the first-break marks painted onto it (`view/breakpaint`), in plot time as the
  ## overlay draws them. `region` is where it lies in the image. Not a part of the window's
  ## frame, so another window over the plot, or the plot in a window of its own, changes nothing.
  ## The caller has the done `breaks` of an open file from the panel (`remote/strips`).
  let main = panel == MainPanel
  let k = ui.core.findPanel(panel)
  let aux = ui.core.auxIndex
  let window = if main: "Seismic" else: "Aux"
  if k < 0 or ui.core.panels[k].layers.len == 0 or (not main and (aux < 0 or aux != k)):
    return Shot(error: "no window shows panel " & $int(panel))
  template tp: untyped = (if main: ui.trace else: ui.auxTrace)
  if not tp.plotShown:
    return Shot(error: "the " & window & " window shows no picture of traces now")
  if ui.core.sorting(k): # the bars and `ask` go by the new order, the image is the old one's
    return Shot(error: "a sort is on its way and the plot still shows the old order: call " &
      "wait, then ask again")
  var (pixels, w, h) = tp.plotImage
  if w <= 1 or h <= 1 or pixels.len != w * h:
    return Shot(error: "the " & window & " window leaves its plot no room (" & $w & " x " & $h &
      " pixels): make the window larger")
  let layer = ui.core.panels[k].layers[0]
  let view = tp.drawnView
  if view.screenSize(layer.display.turn) != (w, h):
    return Shot(error: "the plot's image (" & $w & " x " & $h & " pixels) is not the size of " &
      "the view it was drawn for: ask again once the window has been drawn")
  let plot = Rect(pos: vec2(0, 0), size: vec2(float32(w), float32(h)))
  region = stripRect(view, layer.display.turn, plot, ask)
  if region.isEmpty:
    return Shot(error: "the strip lies outside what the plot shows now (positions " &
      $ask.firstPos & " to " & $ask.lastPos & ", " & $ask.loMs & " to " & $ask.hiMs &
      " ms): change its view (command view) to show it")
  let ink = plotInk(ui.look.theme, layer.display)
  # the overlay's scale (the font's, as `drawBreakMarks` takes it) in the image's pixels
  let scale = max(1'f32, igGetFontSize() / 15) * igGetIO_Nil().DisplayFramebufferScale.x
  let stored {.cursor.} = ui.core.shownPickRows(k)
  let basis = if stored.len == 0: 0'u64 else: basisOf(breaks)
  let g = breakGeometry(breaks, ui.core.panels[k].shown, ui.core.panels[k].layout, view,
    layer.display.turn, plot, layer.display.breakSize, scale, layer.display.breakShowWeak,
    ui.core.editsOf(k), ui.core.cachedEffective(k).killed, stored,
    ui.core.sessions[ui.core.shownFile(k)].file.index.keys, basis)
  pixels.paintMarks(w, h, g, layer.display.breakSize, scale, layer.display.breakShowPicks,
    layer.display.breakShowModel, ink.breakPick, ink.breakModel, ink.breakKept)
  var cut = newSeq[Rgba](region.w * region.h)
  for y in 0 ..< region.h:
    for x in 0 ..< region.w:
      cut[y * region.w + x] = pixels[(region.y + y) * w + region.x + x]
  Shot(pixels: cut, width: region.w, height: region.h)

proc screenshot*(frame: FrameInfo; target: string): Shot =
  ## What an agent's screenshot of `target` gets, as this frame drew it (tests).
  frame.ui[].shoot(target)

proc frontendOf(ui: ptr Ui; minimized: bool): Frontend =
  ## What agent control may ask of this frontend: the main window's
  ## pictures (none while minimized), the main plot's drawn view, views
  ## shown in the plot and the map as the user's pan or zoom would, and the
  ## windows' arrangement as the toolkit has it now (also while minimized).
  result.drawnView = proc (panel: PanelId; view: var Viewport): bool =
    result = panel == MainPanel
    if result: view = ui.trace.drawnView
    else:
      let a = ui.core.auxIndex
      result = a >= 0 and ui.core.panels[a].id == panel
      if result: view = ui.auxTrace.drawnView
  result.plotAxes = proc (id: string): PlotAxes =
    let (x, y) = curveplotui.axisLimitsOf(id)
    let (zx, zy) = curveplotui.axisZoomedOf(id)
    PlotAxes(xLo: x.lo, xHi: x.hi, yLo: y.lo, yHi: y.hi, xZoomed: zx, yZoomed: zy)
  result.showView = proc (panel: PanelId; view: Viewport): bool =
    result = panel == MainPanel
    if result: ui.trace.show(view)
    else:
      let a = ui.core.auxIndex
      result = a >= 0 and ui.core.panels[a].id == panel
      if result: ui.auxTrace.show(view)
  result.showMapView = proc (view: MapView): bool =
    ui.map.show(view)
    true
  result.leapProblem = proc (): string = ui.leap.draftProblem()
  result.reopenOptions = proc (): auto = ui.reopen.reopenOptions(ui.core)
  result.mapOptions = proc (): auto = ui.map.mapOptions(ui.core)
  result.seismicOptions = proc (): auto = ui.trace.seismicOptions(ui.core, ui.look.theme)
  result.arrangement = proc (): string = $igSaveIniSettingsToMemory(nil)
  if minimized:
    result.shoot = proc (target: string): Shot =
      Shot(error: "the window is minimized")
    result.shootStrip = proc (panel: PanelId; ask: StripAsk; breaks: FirstBreaks;
        region: var PixelRect): Shot =
      Shot(error: "the window is minimized")
  else:
    result.plotDrawn = proc (mark: string): bool = FrameInfo(ui: ui).markOf(mark).size.x > 0
    result.generateExplain = proc (): GenerateExplain = ui.refs.generateExplain
    result.shoot = proc (target: string): Shot = ui[].shoot(target)
    result.shootStrip = proc (panel: PanelId; ask: StripAsk; breaks: FirstBreaks;
        region: var PixelRect): Shot =
      ui[].shootStrip(panel, ask, breaks, region)

proc frontend*(frame: FrameInfo): Frontend =
  ## What agent control gets of this frontend, as this frame drew it (tests).
  frontendOf(frame.ui, false)

proc glProc(name: cstring): pointer {.cdecl, gcsafe, raises: [].} =
  ## The GL loader the GPU layer uses.
  cast[pointer](SDL_GL_GetProcAddress(name))

func simulating(opts: RunOptions; steps: set[StartupStep]): RunOptions =
  ## `opts` with `steps` failing without being tried (tests import this module
  ## with `{.all.}`).
  result = opts
  result.simulate = steps

const SavingShownAfter = initDuration(milliseconds = 150)
  ## a quit that waits this long for the disk says so in the window

proc drawViewports(refresh: var RefreshClock; window: ptr SDL_Window) =
  if (igGetIO_Nil().ConfigFlags and ImGui_ConfigFlags_ViewportsEnable.cint) != 0:
    let context = SDL_GL_GetCurrentContext()
    igUpdatePlatformWindows()
    igRenderPlatformWindowsDefault(nil, nil)
    # The viewport backend changes the current context. The interval is per context.
    discard SDL_GL_MakeCurrent(window, context)
  discard refresh.followWindows(window)

proc savingFrame(ui: var Ui; window: ptr SDL_Window; opts: RunOptions; frame: int;
    refresh: var RefreshClock; driven: bool) =
  ## A frame of the quit while the settings are still being written (a slow
  ## disk): the window's backdrop and what it waits for, nothing to act on;
  ## the events are taken, so the desktop does not take the window for one
  ## that hangs. The test hook sees it as frame `frame`.
  refresh.holdRefresh(driven)
  var event: SDL_Event
  while SDL_PollEvent(addr event):
    discard ImGui_ImplSDL3_ProcessEvent(addr event)
  ImGui_Impl_OpenGL3_NewFrame()
  ImGui_ImplSDL3_NewFrame()
  updateMonitorScales()
  igNewFrame()
  let vp = igGetMainViewport()
  igSetNextWindowPos(ImVec2_c(x: vp.Pos.x + vp.Size.x / 2, y: vp.Pos.y + vp.Size.y / 2),
    ImGui_Cond_Always.cint, ImVec2_c(x: 0.5, y: 0.5))
  const flags = ImGui_WindowFlags_NoDecoration.cint or ImGui_WindowFlags_NoMove.cint or
    ImGui_WindowFlags_NoSavedSettings.cint or ImGui_WindowFlags_NoInputs.cint or
    ImGui_WindowFlags_AlwaysAutoResize.cint or ImGui_WindowFlags_NoDocking.cint
  if igBegin("##saving", nil, flags):
    igTextUnformatted("Saving the settings and the window layout...", nil)
    ui.marks.markWindow("saving")
  igEnd()
  igRender()
  var w, h: cint
  discard SDL_GetWindowSizeInPixels(window, addr w, addr h)
  glViewport(0, 0, w, h)
  let bg = ui.look.theme.roles[rlBackdrop]
  glClearColor(bg.r.float32 / 255, bg.g.float32 / 255, bg.b.float32 / 255, 1)
  glClear(GL_COLOR_BUFFER_BIT)
  ImGui_Impl_OpenGL3_RenderDrawData(igGetDrawData())
  if opts.onFrame != nil:
    opts.onFrame(FrameInfo(index: frame, width: w.int, height: h.int, theme: ui.look.theme,
      scale: ui.look.scale, ui: addr ui))
  refresh.drawViewports(window)
  discard SDL_GL_SwapWindow(window)

proc defaultVendorFolders(ctx: PathContext; configDir: string): seq[VendorFolder] =
  ## The paths the vendor loader will check, in search order.
  for (dir, source) in ctx.vendorMapPaths(configDir):
    let origin = case source
      of vsUser: voUser
      of vsProgram: voProgram
      of vsEnvironment: voEnvironment
    result.add VendorFolder(dir: dir, origin: origin)

proc initUi(window: ptr SDL_Window; opts: RunOptions; loaded: LoadedSettings;
    configDir, session: string): Ui =
  ## The frontend's state: where its assets are, which theme, the fonts; the
  ## settings `loaded` (from `configDir`, saved there when `opts.persist`).
  let ctx = opts.pathContext.get(currentContext())
  let assets = if opts.assetDirs.isSome: opts.assetDirs.get else: ctx.assetDirs
  let userThemes = if opts.userThemeDir.isSome: opts.userThemeDir.get
                   else: ctx.configDir / "themes"
  let env = getEnv(ThemeEnvVar).strip
  var choice = opts.theme
  var selected = opts.themeName
  if choice == followSystem and selected.len == 0:
    choice = parseThemeChoice(env)
    if choice == followSystem and env.len > 0:
      selected = env # a theme name or path
  if choice == followSystem and selected.len == 0:
    selected = loaded.settings.theme # neither the caller nor the environment chose
  if selected.endsWith(ThemeExt) and not fileExists(selected):
    selected.setLen selected.len - ThemeExt.len
  let indexCache = if opts.indexCacheDir.isSome: opts.indexCacheDir.get
                   else: ctx.cacheDir / "index"
  result = Ui(window: window,
    look: initLook(choice, systemTheme(), selected, userThemes, assets, windowScale(window)),
    core: initAppState(indexCache = indexCache), pick: noPick(), dog: initFrameWatchdog(),
    slow: initSlowFrameDigest(), echoing: isatty(stdout), running: true,
    agentSocket: opts.agentSocket, dialogs: opts.dialogs, tray: initTrayFlow(opts.tray),
    version: if opts.version.len > 0: opts.version else: "unknown")
  if opts.version.len > 0:
    result.say("viewSEG " & opts.version)
  if opts.persist:
    result.core.logTo(session.parentDir, session)
    logChecksTo(session)
    result.say("Session log: " & result.core.logFile)
    result.core.logToProject()
    result.core.keepSettingsIn(configDir, loaded)
    result.core.rememberFilesIn(configDir)
    result.core.keepLayoutsIn(configDir, assets)
    result.core.keepDefaultProjectIn(configDir)
    let folders = if opts.vendorFolders.isSome: opts.vendorFolders.get
                  else: defaultVendorFolders(ctx, configDir)
    result.core.setVendorFolders(folders, prepare = opts.prepareVendorFolder)
    result.core.setGridFolders(ctx.gridSearchPaths(configDir / GridFolderName))
    result.layout.keep()
  if opts.agentLevel.isSome: result.core.useLiveAgentLevel(opts.agentLevel.get)
  result.look.markFollowed(result.core)
  var names: seq[string] = @[]
  for f in result.look.themes: names.add f.name
  result.core.offerThemes(names)
  if assets.len == 0:
    result.say("No assets folder found next to the program; using the built-in theme " &
      "and font.", mlWarning)

proc startAgain(ui: var Ui; carried: CarriedOn): int =
  ## After the quit of a project change: lets go the data folder's lock and
  ## starts the new copy of the program in the project asked for, with what
  ## `carried` holds (`startNewCopy`); 0, or 1 when it cannot be started.
  releaseInstance()
  let project = ui.core.relaunchProject
  startNewCopy(getAppFilename(), relaunchArgs(carried, project, ui.core.relaunchBy), project,
    ui.core.logFile)

type
  StartShow = object
    # The start project is requested once (`awaiting`), after any file drop (`dropping`).
    # The window stays hidden while the project opens (`opening`). A hidden draw applies its
    # arrangement (`warm`), so docking is in place on the first frame shown.
    awaiting, dropping, opening, warm: bool

func initStartShow(opts: RunOptions): StartShow =
  StartShow(awaiting: opts.persist or opts.project.isSome or opts.openPaths.len > 0,
    opening: opts.persist)

proc askProject(show: var StartShow; core: var AppState; opts: RunOptions; paths: seq[string]) =
  # Asks for the start project when no file drop is in progress.
  if show.awaiting and not show.dropping:
    core.openStartupProject(opts.project, opts.projectBy, paths, opts.resetWindows)
    show.awaiting = false

proc opened(show: var StartShow; ui: var Ui): bool =
  # Returns true when the start project's open failed. A successful open provides the
  # arrangement for the hidden draw.
  result = false
  if show.opening and not show.awaiting and ui.core.projectOpening.len == 0 and not show.warm:
    if ui.core.inProject:
      ui.layout.followLayouts(ui.windows, ui.core)
      show.warm = true
    else: result = true

proc reveal(show: var StartShow; window: ptr SDL_Window) =
  # Shows the window after the hidden draw and ends the start.
  discard SDL_ShowWindow(window)
  show.opening = false
  show.warm = false

type Drawing = object
  # The panels with their GPU objects, made before the frontend's state is.
  trace, auxTrace: TracePanelUi
  map: MapUi
  error: string # why the plot or the map cannot draw; "" when both can

proc startDrawing(maxTexture: int): Drawing =
  # Makes the renderers, with the GL context current. The map's is not tried
  # after the plot's has failed.
  result = Drawing(trace: TracePanelUi(), auxTrace: TracePanelUi(), map: MapUi())
  result.error = result.trace.startGpu(glProc, maxTexture)
  if result.error.len == 0:
    discard result.auxTrace.startGpu(glProc, maxTexture)
    result.error = result.map.startGpu(maxTexture)

type DisplayEvents = object
  displaysChanged, scaleChanged: bool

proc noteDisplayEvent(events: var DisplayEvents; kind: uint32; mainWindow: bool) =
  if kind in SDL_EVENT_DISPLAY_FIRST.uint32..SDL_EVENT_DISPLAY_LAST.uint32:
    events.displaysChanged = true
  elif mainWindow and kind == SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED.uint32:
    events.scaleChanged = true

proc followDisplayScale(ui: var Ui; window: ptr SDL_Window; events: DisplayEvents) =
  let scaleProblem = pollDesktopScale(events.displaysChanged)
  if scaleProblem.len > 0:
    ui.say("Desktop scale: " & scaleProblem & ". Using the last known scale or SDL's scale.",
      mlWarning)
  let sized = pickSize(ui.core.settings.uiSize)
  if sized or events.scaleChanged or desktopScaleEnabled():
    let scale = windowScale(window)
    if events.scaleChanged or scale != ui.look.scale:
      refreshIcons() # the title bar's and taskbar's icons at the new size
      if ui.look.rescale(scale):
        ui.say("Display scale: " & $int(round(scale * 100)) & " %")
  if resizeDesktopWindows(): ui.layout.noteScreenChange()

proc runWindow(opts: RunOptions; start: SessionStart): int =
  setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} =
    freeSpace(folder))
  template tried(step: StartupStep; call: untyped): bool =
    step notin opts.simulate and call
  when defined(linux):
    # ImGui's SDL3 backend creates viewport windows on X11 but not on Wayland,
    # so prefer X11 (Xwayland). SDL_VIDEO_DRIVER in the environment still wins.
    discard SDL_SetHint(SDL_HINT_VIDEO_DRIVER, "x11,wayland")
  setIconHints()
  # SDL_EVENT_QUIT is then only a quit from outside (SIGTERM at a logout, the
  # system's own Quit), never the echo of closing the main window, which asks.
  discard SDL_SetHint(SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE, "0")
  if not tried(ssVideo, SDL_Init(SDL_INIT_VIDEO)):
    return opts.fail(ssVideo, sdlError())
  defer: SDL_Quit_proc()

  discard SDL_GL_SetAttribute(SDL_GL_CONTEXT_FLAGS, 0)
  discard SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE.cint)
  discard SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3)
  discard SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3)
  discard SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1)
  # The settings come first: where the window opens is one of them.
  var loaded = LoadedSettings(saveable: true)
  var configDir = ""
  if opts.persist:
    let ctx = opts.pathContext.get(currentContext())
    configDir = if opts.configDir.isSome: opts.configDir.get else: ctx.configDir
    # A release that is not portable may carry site defaults in its config/.
    let site = if ctx.isPortable: "" else: ctx.appDir / "config" / SettingsFileName
    loaded = loadSettings(configDir / SettingsFileName, site)
  var leapNotes: seq[Note] = @[]
  if opts.persist and configDir.len > 0:
    leapNotes = installLeap(configDir)
  startDesktopScale()
  defer: stopDesktopScale()
  discard pickSize(loaded.settings.uiSize) # before the first window is sized
  let place = if ssWindow in opts.simulate: MainPlace()
              else: createMainWindow(opts.windowSize, loaded.settings.window, opts.resetWindows,
                hidden = opts.persist)
  let window = place.window
  if window.isNil:
    return opts.fail(ssWindow, sdlError())
  defer: SDL_DestroyWindow(window)
  if opts.fullscreen.isSome: window.fillScreen(opts.fullscreen.get)
  when not defined(windows) and not defined(macosx):
    if not setWindowIcon(SDL_GetWindowID(window)):
      writeDiagnostic("no window icon: " & $SDL_GetError())
  let glContext = if ssGlContext in opts.simulate: nil else: SDL_GL_CreateContext(window)
  if glContext.isNil:
    return opts.fail(ssGlContext, sdlError())
  defer: discard SDL_GL_DestroyContext(glContext)
  discard SDL_GL_MakeCurrent(window, glContext)
  discard SDL_GL_SetSwapInterval(1) # vsync
  if not tried(ssGlFunctions, gladLoadGL(SDL_GL_GetProcAddress)):
    return opts.fail(ssGlFunctions, sdlError())

  let imgui = igCreateContext(nil)
  defer: igDestroyContext(imgui)
  let implot = ImPlot_CreateContext()
  defer: ImPlot_DestroyContext(implot)
  # No double-click fit: a plot's first click already means something
  # (docs/plot-window.md); "fit all" is a control. Button 4 is never pressed.
  ImPlot_GetInputMap().Fit = 4
  let io = igGetIO_Nil()
  io.ConfigFlags = io.ConfigFlags or ImGui_ConfigFlags_NavEnableKeyboard.cint or
    ImGui_ConfigFlags_DockingEnable.cint or ImGui_ConfigFlags_ViewportsEnable.cint
  io.IniFilename = nil # viewSEG saves the layout in the project folder as NIF
  io.IniSavingRate = 0.001 # seconds; said next frame, so leaving a project keeps a move (not 0)
  when RoutedChecks:
    io.ConfigErrorRecoveryEnableTooltip = false # failed checks go to the log instead

  # Register shutdown only for backends that started.
  if not tried(ssImguiSdl, ImGui_ImplSDL3_InitForOpenGL(window, glContext)):
    return opts.fail(ssImguiSdl, "")
  defer: ImGui_ImplSDL3_Shutdown()
  if not tried(ssImguiGl, ImGui_Impl_opengl3_Init(glslVersion)):
    return opts.fail(ssImguiGl, "")
  defer: ImGui_Impl_OpenGL3_Shutdown()
  # Before the first frame: Dear ImGui crashes drawing where its shaders are rejected.
  if ssDrawing in opts.simulate: return opts.fail(ssDrawing, "")
  var drawing = startDrawing(opts.maxTextureSize)
  if drawing.error.len > 0: return opts.fail(ssDrawing, drawing.error)
  installDpiScaling(window, place.fromPoints)
  installFrames(window) # the OS frames of the viewport windows, in the theme's colours

  if ssProject in opts.simulate: return opts.fail(ssProject, "")
  var ui = initUi(window, opts, loaded, configDir, start.log)
  ui.trace = move drawing.trace
  ui.auxTrace = move drawing.auxTrace
  ui.map = move drawing.map
  for n in start.notes: ui.core.report(n.severity, "viewSEG", n.text)
  ui.layout.noteStartReset(opts.resetWindows)
  ui.windows.installHandler() # before a layout is read: it says which windows are hidden
  if place.note.len > 0: ui.core.report(place.severity, "window", place.note)
  for n in leapNotes: ui.core.report(n.severity, "leap seconds", n.text)
  ui.layout.noteStartPlacement(place.moved, opts.fullscreen.isSome)
  ui.look.setTheme(ui.core)
  when defined(windows):
    ui.say(framesNote(windowsVersionNow()))
  if opts.tray:
    # Ctrl+C in a console: a clean quit (settings saved, tray icon removed);
    # a second one ends the program at once. This takes SIGINT only: SIGTERM
    # stays SDL's (SDL_EVENT_QUIT), a quit that does not ask.
    setControlCHook(proc () {.noconv.} =
      if stopAsked.exchange(true):
        discard removeTrayIcons()
        quit(130))
  if opts.agent: ui.toggleAgent()
  ui.core.relaunchOnProjectChange(opts.relaunch)
  ui.core.askBeforeLeaving(true)
  let (awake, asleep) = (frontendOf(addr ui, false), frontendOf(addr ui, true))
  var
    show = initStartShow(opts)
    startupFailure = none(string)
    startPaths = opts.openPaths
    frame = 0
    event: SDL_Event
    startsAgain = false # the loop ended for a project change alone
  let frameSleep = frameSleepMs()
  var pace: PaceClock
  var refresh: RefreshClock
  let driven = (opts.onFrame != nil or opts.maxFrames > 0) and not opts.keepPace
  while ui.running:
    if frameSleep > 0: sleep frameSleep
    ui.sim.deliverInput()
    pace.holdPace(ui.core, ui.agent, window, driven or show.opening, refresh.outsideShown)
    when FrameWatchdogOn:
      ui.dog.beginFrame()
    ui.mark("refresh wait", idle = true)
    refresh.holdRefresh(driven or show.opening)
    ui.mark "events"
    var displayEvents: DisplayEvents
    while SDL_PollEvent(addr event):
      discard ImGui_ImplSDL3_ProcessEvent(addr event)
      pace.delivered()
      noteSdlEvent(event.type_field)
      let mainWindowEvent = event.window.windowID == SDL_GetWindowID(window)
      displayEvents.noteDisplayEvent(event.type_field, mainWindowEvent)
      if event.type_field == SDL_EVENT_DISPLAY_REMOVED.uint32: ui.layout.noteScreenChange()
      elif event.type_field == SDL_EVENT_QUIT.uint32:
        ui.endRun(qwSystem)
      elif event.type_field == SDL_EVENT_WINDOW_CLOSE_REQUESTED.uint32 and mainWindowEvent:
        ui.requestQuit(qwWindow)
      elif event.type_field in [SDL_EVENT_WINDOW_FOCUS_GAINED.uint32,
          SDL_EVENT_WINDOW_FOCUS_LOST.uint32]:
        followFocus(event.window.windowID.uint32,
          event.type_field == SDL_EVENT_WINDOW_FOCUS_GAINED.uint32)
      elif mainWindowEvent and event.type_field == SDL_EVENT_WINDOW_MINIMIZED.uint32:
        ui.tray.hideInTray(ui.window, ui.core)
      elif mainWindowEvent and event.type_field in [SDL_EVENT_WINDOW_MOVED.uint32,
          SDL_EVENT_WINDOW_RESIZED.uint32, SDL_EVENT_WINDOW_MAXIMIZED.uint32,
          SDL_EVENT_WINDOW_RESTORED.uint32, SDL_EVENT_WINDOW_LEAVE_FULLSCREEN.uint32]:
        ui.layout.notePlaced(true, event.type_field == SDL_EVENT_WINDOW_LEAVE_FULLSCREEN.uint32)
      elif mainWindowEvent and event.type_field == SDL_EVENT_WINDOW_ENTER_FULLSCREEN.uint32:
        ui.layout.noteFullscreenEntered()
      elif event.type_field == SDL_EVENT_DROP_BEGIN.uint32:
        show.dropping = show.awaiting
        ui.drops.beginDrop()
      elif event.type_field == SDL_EVENT_DROP_POSITION.uint32:
        ui.drops.dragOver(event.drop.windowID.uint32, vec2(event.drop.x, event.drop.y))
      elif event.type_field == SDL_EVENT_DROP_FILE.uint32:
        ui.drops.addPath(event.drop.data, event.drop.windowID.uint32,
          vec2(event.drop.x, event.drop.y))
      elif event.type_field == SDL_EVENT_DROP_COMPLETE.uint32:
        ui.drops.endDrop()
        show.dropping = false
        if show.awaiting:
          startPaths.add ui.drops.takePaths()
        else:
          ui.drops.openOnMap(ui.map, ui.core)
          ui.drops.open(ui.core)
    ui.followDisplayScale(window, displayEvents)
    show.askProject(ui.core, opts, startPaths)
    for ev in pollShellEvents():
      pace.delivered()
      ui.onShellEvent(ev)
    # ENTER in this poll is recorded before the refusal check. The clock is the
    # one the loop already uses, not a new wait.
    ui.layout.noteShown(window, getMonoTime())
    if stopAsked.load and not ui.quit.asking: ui.requestQuit(qwSystem)
    if frame > 0: ui.tray.followTray(ui.window, ui.core) # after the first picture: GTK's start takes a moment on Linux
    ui.mark "inbox"
    let received = ui.core.drainInbox()
    pace.delivered(received)
    ui.project.pollGridFolders(ui.core)
    ui.map.pollGridFolders(ui.core)
    ui.files.pollGridFolders(ui.core)
    if show.opened(ui): # one hidden draw applies its arrangement; shown after that draw
      startupFailure = some(ui.core.openRefusal)
      break
    let concealed = (SDL_GetWindowFlags(window) and
      (SDL_WINDOW_MINIMIZED or SDL_WINDOW_HIDDEN)) != 0
    if show.opening and not show.warm:
      ui.mark("opening the startup project", idle = true)
      SDL_Delay(10)
    elif concealed and not show.warm and not refresh.followWindows(window):
      ui.mark "agents"
      ui.agent.serve(ui.core, asleep)
      ui.mark("minimized", idle = true)
      SDL_Delay(10)
    else:
      ui.mark "draw"
      ImGui_Impl_OpenGL3_NewFrame()
      ImGui_ImplSDL3_NewFrame()
      updateMonitorScales()
      keepDetachedViewports()
      ui.windows.beginFrame(windowScale(window))
      # Restore live number edits for every box (off by default since Dear ImGui 1.92.9).
      igPushItemFlag(ImGui_ItemFlags_LiveEditOnInputScalar.cint, true)
      let actions = ui.drawUi()
      igPopItemFlag()
      ui.mark "render"
      igRender()
      for c in newImguiChecks(): ui.say(c.describe, mlError)

      var w, h: cint
      discard SDL_GetWindowSizeInPixels(window, addr w, addr h)
      glViewport(0, 0, w, h)
      let bg = ui.look.theme.roles[rlBackdrop]
      glClearColor(bg.r.float32 / 255, bg.g.float32 / 255, bg.b.float32 / 255, 1)
      glClear(GL_COLOR_BUFFER_BIT)
      ImGui_Impl_OpenGL3_RenderDrawData(igGetDrawData())
      ui.mark "agents" # what agents asked, answered from this frame (no picture of it if concealed)
      ui.agent.serve(ui.core, if concealed and not show.warm: asleep else: awake)
      let warming = show.warm
      if not warming and opts.onFrame != nil:
        ui.mark("test hook", idle = true) # not the program's own work
        opts.onFrame(FrameInfo(index: frame, width: w.int, height: h.int, theme: ui.look.theme,
          scale: ui.look.scale, ui: addr ui))
      ui.mark "viewports"
      refresh.drawViewports(window)
      if warming: # not a frame the user sees: no swap, frame 0 is the next one
        show.reveal(window)
      else:
        ui.mark("swap", idle = true) # waits for the display under vsync
        discard SDL_GL_SwapWindow(window)
      # Actions change fonts and styles, which ImGui allows only between frames.
      ui.mark "actions"
      ui.onActions(actions)
      if ui.layout.placed:
        ui.layout.notePlacement(ui.window, ui.core)
        ui.layout.notePlaced(false)
      ui.look.followSettings(ui.core)
      ui.followTitle()
      ui.layout.offScreenCheck(ui.window, ui.core)
      noteLayout(ui.core, ui.windows)
      ui.layout.followLayouts(ui.windows, ui.core)
      ui.look.followPreview(ui.core)
      ui.look.applyPicked(ui.core)
      if not warming:
        inc frame
        if opts.maxFrames > 0 and frame >= opts.maxFrames: ui.running = false
    when FrameWatchdogOn:
      let slow = ui.dog.endFrame()
      if slow.isSome:
        ui.slow.note slow.get
      let report = ui.slow.take()
      if report.isSome:
        ui.core.report(sevWarning, "frame", report.get)
    ui.echoNewLog()
    ui.core.persist()
    # A project change quits, then starts again. A quit asked by now wins.
    if ui.running and ui.core.relaunchWanted and not ui.quit.asking:
      startsAgain = true
      ui.endRun(if ui.core.relaunchBy == coAgent: qwAgent else: qwProject)
  stopGeneratePreview()
  hideTray() # the icon goes first: the rest of the quit can take a moment
  # What the new copy of a project change is given: agent control and fullscreen as now.
  let carried = CarriedOn(agent: ui.agent.running, socket: ui.agent.path,
    level: ui.core.agentLevel, levelGiven: opts.agentLevel.isSome,
    fullscreen: if (SDL_GetWindowFlags(window) and SDL_WINDOW_FULLSCREEN) != 0:
      some(window.screenCorner) else: none((int, int)))
  # The quit waits a fifth of a second for the agents' socket to go (its
  # folder may not answer), then the core's threads (`shutdown`).
  ui.agent.stop(ui.core, getMonoTime() + initDuration(milliseconds = 200))
  ui.map.stopGpu() # while the GL context is current
  ui.auxTrace.stopGpu()
  ui.trace.stopGpu()
  if not show.opening:
    ui.layout.notePlacement(ui.window, ui.core)
    ui.core.apply Command(kind: ckLayout, arrangement: $igSaveIniSettingsToMemory(nil))
  # Saves the settings and the layout. A disk slow to write them is waited
  # for (up to `DiskQuitLimit`); past a moment the window says so, and goes
  # on drawing (tried against hiding the window at once: then a slow save,
  # or one given up, was not seen at all). A failed frame is the last drawn;
  # the wait goes on. A hook raise in the frame loop still leaves `run`.
  let quitAt = getMonoTime()
  let diskLimit = if opts.quitDiskLimit > initDuration(): opts.quitDiskLimit else: DiskQuitLimit
  var messageStopped = false
  let ended = ui.core.shutdown(diskLimit = diskLimit, tick = proc () {.raises: [].} =
    if not messageStopped and not show.opening and getMonoTime() - quitAt >= SavingShownAfter:
      inc frame
      try: ui.savingFrame(window, opts, frame, refresh, driven)
      except Exception: messageStopped = true) # a frame that fails only stops the message
  if not ended: ui.map.keepForStragglers() # the fold's count may still be reading
  ui.cut.keepForStragglers(ui.core.jobs) # a folder slice left running reads its facts
  if startupFailure.isSome: return opts.fail(ssProject, startupFailure.get, window)
  when RoutedChecks:
    if opts.onFrame != nil and not opts.allowToolkitErrors and checkCount() > 0:
      raise newException(AssertionDefect, "Dear ImGui's checks failed:\n" & checkReport())
  if startsAgain:
    SDL_HideWindow(window)
    return ui.startAgain(carried)
  0

proc run*(opts = RunOptions()): int =
  ## Opens the main window and runs the event loop until the window closes, the
  ## user quits, or `opts.maxFrames` frames are drawn. Returns the process exit
  ## code: 1 when a `StartupStep` fails, after reporting it (`onFailure`).
  ## Free space of a write is read on the job, from the number this sets; the
  ## UI thread does not ask the drive. The session and crash files: `startSession`.
  result = runWindow(opts, startSession(opts.persist, opts.logDir, opts.pathContext))
  finishCrashLog() # a normal return only: never while an exception unwinds
