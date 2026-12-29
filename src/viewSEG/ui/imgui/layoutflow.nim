## The docking layout between frames: the first arrangement, a layout loaded or
## saved, the "Save layout" popup, and bringing windows back onto a screen when
## a layout or the main window leaves them off every one. `LayoutFlow` keeps
## its fields to itself; `ui/imgui/app` holds one and calls these routines with
## the main window, the window list, the theme and the application state
## (`core`), which keeps the layouts and the log.

import std/[monotimes, options, strutils, times]
import sdl3_nim
import imguin/cimgui
import ../../core/[geometry, screens, state]
from dpi import knownScale, knownScaleAt
from frames import windowsArranged
from layoutscale import scaledLayout
from spectrumwindow import SpectrumWindowTitle
import dockback, icons, marks, messages, placement, style, trayflow, windows

type
  Gather = object
    target: Rect
    mainMoved: bool ## the main window was asked to move to `target`
    frames: int     ## checks left for the main window to arrive at `target`
    announce: bool

  FullscreenHold = object
    waiting: bool     ## a fullscreen start still holds the saved place
    entered: bool     ## ENTER_FULLSCREEN was seen; a refusal does not apply
    shown: bool       ## the window is in a shown spell
    shownAt: MonoTime ## when this shown spell began

  LayoutFlow* = object
    ## The docking layout, Save layout, and window placement between frames.
    gather: Gather
    checkPlaces: int
      ## frames left to bring back windows off every screen
    offScreen: seq[string]                     ## the windows brought back meanwhile
    arrangeNext: Option[string]
      ## a layout text to arrange the windows by (tests)
    layoutLoads: int                           ## the core's `layoutLoads` last followed
    startReset: bool
      ## --reset-windows: the start's project does not arrange the windows
    layoutName: array[MaxLayoutName + 1, char] ## the name typed in "Save layout"
    askLayoutName: bool                        ## open the "Save layout" popup this frame
    keepsLayouts: bool                         ## this run saves named layouts
    placed: bool                               ## the main window moved or changed size this frame
    fullscreen: FullscreenHold
      ## a fullscreen start's hold on the saved place
    layoutDone: bool                           ## the docking layout has been built
    dockBack: DockBack

const
  CheckFrames = 8 ## frames after a layout arrives or a display goes away to find lost windows
  GatherFrames = 4
    ## Give the desktop a few frames to report the main window's new place.
  FullscreenRefusal = initDuration(milliseconds = 2_000)
    ## A desktop can move the window before it grants fullscreen, while the
    ## flags are still empty. Shown this long without a break, still not
    ## fullscreen, and no ENTER: it refused.
  plotId = "plot" ## the main plot window's ImGui ID: "###plot"
  mapId = "map" ## the map window's ImGui ID: "###map"
  headersTitle = IconTable & "  Headers###headers"
  messagesTitle = IconLog & "  Messages###Messages"
  filesTitle = IconList & "  Files###files"
  jobsTitle = IconTasks & "  Jobs###jobs"
  recordsTitle = IconRecords & "  Records###records"

func keepsLayouts*(lay: LayoutFlow): bool {.inline.} =
  ## Whether named layouts are kept (a run that saves settings).
  lay.keepsLayouts

func placed*(lay: LayoutFlow): bool {.inline.} =
  ## Whether the main window moved or changed size this frame.
  lay.placed

proc noteStartPlacement*(lay: var LayoutFlow; moved, fullscreen: bool) =
  ## Records a startup move and whether the start requested fullscreen.
  ## A fullscreen request holds the saved place until leave or a refusal.
  lay.placed = moved
  lay.fullscreen.waiting = fullscreen

proc notePlaced*(lay: var LayoutFlow; moved: bool; leftFullscreen = false) =
  ## Records whether the main window moved or changed size this frame: when it
  ## did, its place is saved after the frame; false once that is done.
  ## A fullscreen exit also resumes saving the windowed placement after a fullscreen start.
  lay.placed = moved
  lay.fullscreen.waiting = lay.fullscreen.waiting and not leftFullscreen

proc noteFullscreenEntered*(lay: var LayoutFlow) =
  ## Records ENTER_FULLSCREEN. After this, a refusal does not end the hold.
  lay.fullscreen.entered = true

proc noteShown*(lay: var LayoutFlow; window: ptr SDL_Window; now: MonoTime) =
  ## Advances a fullscreen start's hold from the frame clock `now`. The hold
  ## ends when the window has been shown for `FullscreenRefusal` without a
  ## break and is not fullscreen, unless ENTER was seen. Hiding or minimizing
  ## it starts that time again, however long it was shown before.
  if lay.fullscreen.waiting and not lay.fullscreen.entered:
    let flags = SDL_GetWindowFlags(window)
    if (flags and (SDL_WINDOW_HIDDEN or SDL_WINDOW_MINIMIZED)) != 0:
      # Time shown before a break is not added up: one rule to follow, and a
      # window hidden in its first two seconds is rare.
      lay.fullscreen.shown = false
    elif not lay.fullscreen.shown:
      lay.fullscreen.shown = true
      lay.fullscreen.shownAt = now
    elif now - lay.fullscreen.shownAt >= FullscreenRefusal and
        (flags and SDL_WINDOW_FULLSCREEN) == 0:
      lay.fullscreen.waiting = false

proc clearDone*(lay: var LayoutFlow) =
  ## The default docking layout is built next frame, as at a first start.
  lay.layoutDone = false
  lay.dockBack = DockBack()

proc queueArrange*(lay: var LayoutFlow; text: string) =
  ## Arranges the windows as Dear ImGui's layout `text` says, after this frame.
  lay.arrangeNext = some(text)

proc askSave*(lay: var LayoutFlow) =
  ## Opens the "Save layout" popup this frame.
  lay.askLayoutName = true

proc keep*(lay: var LayoutFlow) =
  ## Named layouts are kept: this run saves settings.
  lay.keepsLayouts = true

proc noteStartReset*(lay: var LayoutFlow; on: bool) =
  ## `--reset-windows` (`on`): the project opened at the start does not
  ## arrange the windows.
  lay.startReset = on

func everyWindow(core: AppState): seq[string] =
  ## The ImGui IDs of the windows that can be outside the main window: the
  ## docked ones, the "Import survey" window, Compare and the FFT and analysis windows.
  for w in AppWindow: result.add $w
  result.add "join"
  result.add "memory"
  result.add "shortcuts"
  result.add "settings"
  result.add "compare"
  for w in core.spectra:
    if w.id != LiveSpectrum: result.add "fft-" & $w.id
  for w in core.plots: result.add "newplot-" & $w.id

proc mainRect(window: ptr SDL_Window): Rect =
  ## Where the main window is, in the desktop's coordinates.
  var x, y, w, h: cint
  discard SDL_GetWindowPosition(window, addr x, addr y)
  discard SDL_GetWindowSize(window, addr w, addr h)
  rect(x.int, y.int, w.int, h.int)

proc placeMain(lay: var LayoutFlow; window: ptr SDL_Window): Rect =
  ## Requests a place wholly on the main window's screen, or on the primary if stranded.
  ## Returns the requested rectangle. The desktop may apply it after this call.
  ## A maximized or full-screen window is the desktop's to place.
  result = mainRect(window)
  let (screens, primary) = screensNow()
  let flags = SDL_GetWindowFlags(window)
  if screens.len > 0 and (flags and (SDL_WINDOW_MAXIMIZED or SDL_WINDOW_FULLSCREEN)) == 0:
    let was = result
    if not result.reachable(screens):
      result = result.size.centredOn(screens[max(primary, 0)])
    else:
      result = result.fitOnto(screens[result.homeScreen(screens, primary)])
    if result != was:
      if result.size != was.size:
        discard SDL_SetWindowSize(window, cint(result.size.x), cint(result.size.y))
      discard SDL_SetWindowPosition(window, cint(result.pos.x), cint(result.pos.y))
      lay.placed = true

proc workArea(): Rect =
  ## The main window's work area, in Dear ImGui's coordinates.
  let vp = igGetMainViewport()
  Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y), size: vec2(vp.WorkSize.x, vp.WorkSize.y))

proc gatherWhenPlaced(lay: var LayoutFlow; core: var AppState; expired: bool) =
  let vp = igGetMainViewport()
  let target = lay.gather.target
  let desktopCoords = (igGetIO_Nil().ConfigFlags and ImGui_ConfigFlags_ViewportsEnable.cint) != 0
  let atTarget = vec2(vp.Size.x, vp.Size.y) == target.size and
    (not desktopCoords or vec2(vp.Pos.x, vp.Pos.y) == target.pos)
  # ImGui translates windows in its main viewport when it sees the move.
  if atTarget or expired:
    var moved = if lay.gather.mainMoved: @["the main window"] else: @[]
    moved.add bringAllInto(workArea())
    lay.gather.frames = 0
    if lay.gather.announce:
      core.report(severityOf(mlInfo), "",
        if moved.len > 0: "Brought onto this screen: " & moved.join(", ") & "."
        else: "Every window is on this screen already.")

proc bringWindows*(lay: var LayoutFlow; window: ptr SDL_Window; core: var AppState;
    announce = true) =
  ## Places the main window on its screen, then brings floating windows into its work area.
  ## Uses the reported viewport when the move arrives, or the current work area after a few
  ## frames. A window too large to fit has its top left corner inside the work area, its
  ## title bar in reach. A layout loaded meanwhile ends the wait (`arrange`). `announce` names what
  ## was brought in the log, the main window too when it was asked to move.
  let was = mainRect(window)
  let target = lay.placeMain(window)
  lay.gather = Gather(target: target, mainMoved: target != was, frames: GatherFrames,
    announce: announce)
  lay.gatherWhenPlaced(core, expired = false)

proc noteScreenChange*(lay: var LayoutFlow) =
  ## After a monitor disappears or changes scale, look for windows left off every
  ## screen for the same few frames as after a layout load. Keep names already collected
  ## so the log names each window once.
  lay.checkPlaces = CheckFrames

proc offScreenCheck*(lay: var LayoutFlow; window: ptr SDL_Window; core: var AppState) =
  ## Finishes gathering after the main viewport updates. After a layout or display change,
  ## also brings stranded windows back as their positions arrive and logs their names.
  ## Keeps the full off-screen check until outstanding layouts have been applied or failed.
  if lay.gather.frames > 0:
    dec lay.gather.frames
    lay.gatherWhenPlaced(core, expired = lay.gather.frames == 0)
  if lay.checkPlaces > 0 and not core.layoutPending(lay.layoutLoads):
    dec lay.checkPlaces
    let (screens, primary) = screensNow()
    if screens.len > 0:
      for name in bringOnto(screens[mainRect(window).homeScreen(screens, primary)], true,
          screens, everyWindow(core)):
        if name notin lay.offScreen: lay.offScreen.add name
    if lay.checkPlaces == 0 and lay.offScreen.len > 0:
      core.report(sevWarning, "layouts", "Brought windows that were off every screen " &
        "back to the main window's screen: " & lay.offScreen.join(", ") & ".")
      lay.offScreen.setLen 0

proc buildLayout(lay: var LayoutFlow; dockId: ImGuiID; size: ImVec2_c) =
  ## The first layout: the file list at the left over the record list, the
  ## plot beside them with the messages (and the jobs) under it, the map on
  ## the right over the header table.
  igDockBuilderRemoveNode(dockId)
  discard igDockBuilderAddNode(dockId, ImGui_DockNodeFlags_DockSpace.cint)
  igDockBuilderSetNodeSize(dockId, size)
  var side, files, records, rest, left, right, top, bottom, map, table: ImGuiID
  discard igDockBuilderSplitNode(dockId, ImGuiDir_Left, 0.22, addr side, addr rest)
  discard igDockBuilderSplitNode(side, ImGui_Dir_Down, 0.4, addr records, addr files)
  discard igDockBuilderSplitNode(rest, ImGuiDir_Right, 0.34, addr right, addr left)
  discard igDockBuilderSplitNode(left, ImGui_Dir_Down, 0.3, addr bottom, addr top)
  discard igDockBuilderSplitNode(right, ImGui_Dir_Down, 0.35, addr table, addr map)
  igDockBuilderDockWindow(filesTitle, files)
  igDockBuilderDockWindow(recordsTitle, records)
  igDockBuilderDockWindow("###" & plotId, top)
  igDockBuilderDockWindow(SpectrumWindowTitle, map) # a tab behind the map
  igDockBuilderDockWindow("###" & mapId, map)
  igDockBuilderDockWindow(headersTitle, table)
  igDockBuilderDockWindow(jobsTitle, bottom)
  igDockBuilderDockWindow(messagesTitle, bottom) # the tab shown
  igDockBuilderFinish(dockId)
  lay.layoutDone = true
  igMarkIniSettingsDirty_Nil() # saved as the arrangement a moment later

proc defaultDock(key: string; space: ImGuiID): ImGuiID =
  ## Uses the panel's default split, rebuilding it if the neighbouring panel also left.
  proc dockOf(w: AppWindow): ImGuiID =
    result = 0
    let win = igFindWindowByName(("###" & $w).cstring)
    if win != nil:
      if igDockBuilderGetNode(win.DockId).mainLeaf(space): result = win.DockId
  proc split(base: ImGuiID; dir: ImGuiDir; proportion: cfloat): ImGuiID =
    var id: ImGuiID
    discard igDockBuilderSplitNode(base, dir, proportion, addr id, nil)
    result = id

  let plot = dockOf(awSeismic)
  let plots = if plot != 0: plot else: igDockBuilderGetCentralNode(space).ID
  let files = dockOf(awFiles)
  let records = dockOf(awRecords)
  let map = dockOf(awMap)
  let spectrum = dockOf(awSpectrum)
  let mapTabs = if map != 0: map else: spectrum
  let headers = dockOf(awHeaders)
  let jobs = dockOf(awJobs)
  let messages = dockOf(awMessages)
  case key
  of $awFiles:
    result = if records != 0: split(records, ImGuiDir_Up, 0.6)
      else: split(space, ImGuiDir_Left, 0.22)
  of $awRecords:
    result = if files != 0: split(files, ImGuiDir_Down, 0.4)
      else: split(space, ImGuiDir_Left, 0.22)
  of $awMap, $awSpectrum:
    result = if mapTabs != 0: mapTabs
      elif headers != 0: split(headers, ImGuiDir_Up, 0.65)
      else: split(space, ImGuiDir_Right, 0.34)
  of $awHeaders:
    result = if mapTabs != 0: split(mapTabs, ImGuiDir_Down, 0.35)
      else: split(space, ImGuiDir_Right, 0.34)
  of $awJobs:
    result = if messages != 0: messages else: split(plots, ImGuiDir_Down, 0.3)
  of $awMessages:
    result = if jobs != 0: jobs else: split(plots, ImGuiDir_Down, 0.3)
  of $awAux:
    result = split(plots, ImGuiDir_Right, 0.3)
  else:
    result = plots

proc drawReturnButtons*(lay: var LayoutFlow; wins: WindowsUi; marks: var Marks) =
  ## Adds a return button to each detached title or tab bar.
  lay.dockBack.draw(wins.dockspace, marks)

proc drawDockSpace*(lay: var LayoutFlow; wins: var WindowsUi; theme: Theme;
    tray: var TrayFlow) =
  ## The dockspace over the rest of the main window, on the backdrop colour,
  ## with a gap around and between the panels (the splitters). A window put
  ## back shows and raises the main window the way the tray does.
  let vp = igGetMainViewport()
  let backdrop = vec4(theme.roles[rlBackdrop])
  let gap = igGetStyle().DockingSeparatorSize
  igSetNextWindowPos(vp.WorkPos, 0, ImVec2_c(x: 0, y: 0))
  igSetNextWindowSize(vp.WorkSize, 0)
  igSetNextWindowViewport(vp.ID)
  igPushStyleVar_Vec2(ImGui_StyleVar_WindowPadding.cint, ImVec2_c(x: gap, y: gap))
  igPushStyleVar_Float(ImGui_StyleVar_WindowBorderSize.cint, 0)
  igPushStyleColor_Vec4(ImGui_Col_WindowBg.cint, backdrop)
  const hostFlags = ImGui_WindowFlags_NoDecoration.cint or ImGui_WindowFlags_NoDocking.cint or
    ImGui_WindowFlags_NoBringToFrontOnFocus.cint or ImGui_WindowFlags_NoNavFocus.cint or
    ImGui_WindowFlags_NoSavedSettings.cint or ImGui_WindowFlags_NoMove.cint
  discard igBegin("##dockhost", nil, hostFlags)
  igPopStyleColor(1)
  igPopStyleVar(2)
  let dockId = igGetID_Str("viewSEG.dockspace")
  wins.dockspace = dockId
  if not lay.layoutDone:
    lay.buildLayout(dockId, igGetContentRegionAvail())
  if lay.dockBack.restore(dockId, defaultDock):
    let window = SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))
    tray.showMain(window)
  igPushStyleColor_Vec4(ImGui_Col_Border.cint, backdrop) # ImGui draws splitters in it
  discard igDockSpace(dockId, ImVec2_c(x: 0, y: 0), 0, nil)
  igPopStyleColor(1)
  igEnd()

proc drawSaveLayout*(lay: var LayoutFlow; core: var AppState; marks: var Marks;
    theme: Theme) =
  ## The "Save layout" popup: a name, then Save.
  const id = "Save layout##savelayout"
  if lay.askLayoutName:
    igOpenPopup_Str(id, 0)
    lay.askLayoutName = false
  centreModal(id)
  if beginModal(id, ImGui_WindowFlags_AlwaysAutoResize.cint).shown:
    marks.markWindow("save layout")
    igTextUnformatted("A name for the arrangement on screen:", nil)
    if igIsWindowAppearing(): igSetKeyboardFocusHere(0)
    igSetNextItemWidth(igGetFontSize() * 18)
    let entered = igInputText("##name", cast[cstring](addr lay.layoutName[0]),
      csize_t(lay.layoutName.len), ImGui_InputTextFlags_EnterReturnsTrue.cint, nil, nil)
    marks.mark("save layout.name")
    let name = $cast[cstring](addr lay.layoutName[0])
    let why = layoutNameProblem(name)
    if why.len > 0 and name.len > 0:
      igTextColored(vec4(theme.roles[rlWarning]), "%s", why.cstring)
      marks.mark("save layout.problem")
    var taken = false
    for e in core.layouts:
      if not e.preset and e.name.toLowerAscii == name.strip.toLowerAscii: taken = true
    if taken:
      igTextDisabled("A layout of this name is replaced.")
      marks.mark("save layout.replaced")
    igBeginDisabled(why.len > 0)
    if (igButton("Save", ImVec2_c(x: 0, y: 0)) or entered) and why.len == 0:
      core.apply Command(kind: ckLayout, arrangement: $igSaveIniSettingsToMemory(nil))
      core.apply Command(kind: ckSaveLayout, layoutName: name)
      igCloseCurrentPopup()
    igEndDisabled()
    marks.mark("save layout.save")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)):
      igCloseCurrentPopup()
    marks.mark("save layout.cancel")
    endModal()

proc placement(window: ptr SDL_Window; core: AppState): WindowPlacement =
  ## Where the main window is now: its place and size, kept from before
  ## while it is maximized or full screen.
  let flags = SDL_GetWindowFlags(window)
  result = core.settings.window
  result.maximized = (flags and SDL_WINDOW_MAXIMIZED) != 0
  if (flags and (SDL_WINDOW_MAXIMIZED or SDL_WINDOW_FULLSCREEN or SDL_WINDOW_MINIMIZED)) == 0:
    var x, y, w, h: cint
    if SDL_GetWindowPosition(window, addr x, addr y) and
        SDL_GetWindowSize(window, addr w, addr h) and w > 0 and h > 0:
      (result.x, result.y, result.width, result.height) = (x.int, y.int, w.int, h.int)

proc notePlacement*(lay: LayoutFlow; window: ptr SDL_Window; core: var AppState) =
  ## Saves changes to the main window's placement. A fullscreen start keeps
  ## the saved windowed bounds until the window leaves fullscreen, or until
  ## it has been shown for two seconds without a break and is not fullscreen
  ## (`noteShown`).
  if not lay.fullscreen.waiting:
    let p = placement(window, core)
    if p != core.settings.window:
      var s = core.settings
      s.window = p
      core.apply Command(kind: ckSettings, settings: s)

proc noteLayout*(core: var AppState; wins: var WindowsUi) =
  ## Tells `core` how the windows are arranged: at once when a window was shown, hidden or
  ## docked, so that a project made right after has that window too; otherwise when Dear
  ## ImGui says the arrangement changed (`IniSavingRate` after a change: the next frame).
  let io = igGetIO_Nil()
  let shownOrHidden = wins.takeChange()
  if shownOrHidden or io.WantSaveIniSettings:
    io.WantSaveIniSettings = false
    core.apply Command(kind: ckLayout, arrangement: $igSaveIniSettingsToMemory(nil))

proc scaledNow(text: string): string =
  ## The layout `text` at the scales the screens have now, as far as they are known.
  let main = igGetMainViewport()
  var work = Rect(pos: vec2(main.WorkPos.x - main.Pos.x, main.WorkPos.y - main.Pos.y),
    size: vec2(main.WorkSize.x, main.WorkSize.y))
  if work.size.x <= 0 or work.size.y <= 0:
    # At a start no frame has been drawn yet, so Dear ImGui has no work area: the whole
    # main window stands in for it.
    var w, h: cint
    let window = SDL_GetWindowFromID(SDL_WindowID(cast[uint](main.PlatformHandle)))
    if SDL_GetWindowSize(window, addr w, addr h):
      work = Rect(size: vec2(w.float32, h.float32))
  scaledLayout(text, knownScale(main), work, knownScaleAt)

proc arrange*(lay: var LayoutFlow; wins: var WindowsUi; text: string) =
  ## Arranges the windows as Dear ImGui's layout `text` says (which are
  ## hidden too: `windows`); between frames. An undocked window saved with its scale
  ## is brought to its screen's scale of now, when the desktop has told it by then, and
  ## one inside the main window is fitted into it. Text without the dockspace's
  ## arrangement leaves the default one to be built; a window it does not
  ## name is docked beside its neighbours, and after the next frame a
  ## window it puts off every screen is brought onto the main window's. A
  ## gather that still waits (`bringWindows`) is dropped: the layout came later.
  lay.dockBack = DockBack()
  igClearIniSettings()
  let scaled = scaledNow(text)
  igLoadIniSettingsFromMemory(scaled.cstring, csize_t(scaled.len))
  windowsArranged()
  lay.layoutDone = "[Docking]" in text and "DockSpace" in text
  wins.arranged(text, lay.layoutDone)
  lay.gather = Gather()
  lay.checkPlaces = CheckFrames

proc followLayouts*(lay: var LayoutFlow; wins: var WindowsUi; core: var AppState) =
  ## A layout `core` loaded (Window > a preset, Load, Import layout, a project)
  ## is shown; with --reset-windows, not the one of the project opened at the start.
  if core.layoutLoads != lay.layoutLoads:
    lay.layoutLoads = core.layoutLoads
    if not lay.startReset: lay.arrange(wins, core.loadedLayout.imgui)
  if lay.startReset and core.projectOpening.len == 0: lay.startReset = false
  if lay.arrangeNext.isSome:
    lay.arrange(wins, lay.arrangeNext.get)
    lay.arrangeNext = none(string)
