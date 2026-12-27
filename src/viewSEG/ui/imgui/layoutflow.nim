## The docking layout between frames: the first arrangement, a layout loaded or
## saved, the "Save layout" popup, and bringing windows back onto a screen when
## a layout or the main window leaves them off every one. `LayoutFlow` keeps
## its fields to itself; `ui/imgui/app` holds one and calls these routines with
## the main window, the window list, the theme and the application state
## (`core`), which keeps the layouts and the log.

import std/[options, strutils]
import sdl3_nim
import imguin/cimgui
import ../../core/[geometry, screens, state]
from frames import windowsArranged
from spectrumwindow import SpectrumWindowTitle
import icons, marks, messages, placement, style, windows

type
  LayoutFlow* = object
    ## The docking layout, Save layout, and whether the main window moved.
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
    layoutDone: bool                           ## the docking layout has been built

const
  CheckFrames = 8 ## frames after a layout's arrival to look for windows off screen
  plotId = "plot" ## the main plot window's ImGui ID: "###plot"
  mapId = "map"   ## the map window's ImGui ID: "###map"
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

proc notePlaced*(lay: var LayoutFlow; moved: bool) =
  ## Records whether the main window moved or changed size this frame: when it
  ## did, its place is saved after the frame; false once that is done.
  lay.placed = moved

proc clearDone*(lay: var LayoutFlow) =
  ## The default docking layout is built next frame, as at a first start.
  lay.layoutDone = false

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
  ## docked ones, the "Import survey" window and the FFT windows.
  for w in AppWindow: result.add $w
  result.add "join"
  result.add "memory"
  result.add "shortcuts"
  result.add "settings"
  for w in core.spectra:
    if w.id != LiveSpectrum: result.add "fft-" & $w.id

proc mainRect(window: ptr SDL_Window): Rect =
  ## Where the main window is, in the desktop's coordinates.
  var x, y, w, h: cint
  discard SDL_GetWindowPosition(window, addr x, addr y)
  discard SDL_GetWindowSize(window, addr w, addr h)
  rect(x.int, y.int, w.int, h.int)

proc placeMain*(lay: var LayoutFlow; window: ptr SDL_Window; wholly: bool): Rect =
  ## Brings the main window onto a screen: onto the primary one, at its
  ## size, when it is off every screen; with `wholly`, also wholly onto the
  ## one it is on when it hangs over an edge. Returns where it is then.
  ## A maximized or full-screen window is the desktop's to place.
  result = mainRect(window)
  let (screens, primary) = screensNow()
  let flags = SDL_GetWindowFlags(window)
  if screens.len > 0 and (flags and (SDL_WINDOW_MAXIMIZED or SDL_WINDOW_FULLSCREEN)) == 0:
    let was = result
    if not result.reachable(screens):
      result = result.size.centredOn(screens[max(primary, 0)])
    elif wholly:
      result = result.fitOnto(screens[result.homeScreen(screens, primary)])
    if result != was:
      if result.size != was.size:
        discard SDL_SetWindowSize(window, cint(result.size.x), cint(result.size.y))
      discard SDL_SetWindowPosition(window, cint(result.pos.x), cint(result.pos.y))
      lay.placed = true

proc bringWindows*(lay: var LayoutFlow; window: ptr SDL_Window; core: var AppState) =
  ## Window > Bring all windows onto this screen: the main window wholly on
  ## its screen, and every window outside it moved there.
  let main = lay.placeMain(window, wholly = true)
  let (screens, primary) = screensNow()
  if screens.len == 0:
    core.report(severityOf(mlWarning), "",
      "The screens are not known: no window was moved.")
  else:
    # every floating window, from Dear ImGui's registry: into the main window's work area
    # (the part of its work area that is on the screen: the main window may have been
    # moved only a moment ago)
    let vp = igGetMainViewport()
    let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
      size: vec2(vp.WorkSize.x, vp.WorkSize.y))
    let home = screens[main.homeScreen(screens, primary)]
    let (x0, y0) = (max(work.pos.x, home.pos.x), max(work.pos.y, home.pos.y))
    let (x1, y1) = (min(work.pos.x + work.size.x, home.pos.x + home.size.x),
      min(work.pos.y + work.size.y, home.pos.y + home.size.y))
    let moved = bringAllInto(Rect(pos: vec2(x0, y0),
      size: vec2(max(x1 - x0, 1), max(y1 - y0, 1))))
    core.report(severityOf(mlInfo), "",
      if moved.len > 0: "Brought onto this screen: " & moved.join(", ") & "."
      else: "Every window is on this screen already.")

proc noteDisplayGone*(lay: var LayoutFlow) =
  ## A monitor went: look again, for the same few frames as after a layout
  ## load, for a window left off every remaining screen. Names already
  ## brought back stay, so a second note does not say them twice.
  lay.checkPlaces = CheckFrames

proc offScreenCheck*(lay: var LayoutFlow; window: ptr SDL_Window; core: var AppState) =
  ## After a layout change or display removal, bring stranded windows back
  ## for a few frames as their positions arrive, then log their names. Keep
  ## the full check until outstanding layouts have been applied or failed.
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

proc drawDockSpace*(lay: var LayoutFlow; wins: var WindowsUi; theme: Theme) =
  ## The dockspace over the rest of the main window, on the backdrop colour,
  ## with a gap around and between the panels (the splitters).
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
  if igBeginPopupModal(id, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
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
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      igCloseCurrentPopup()
    igEndPopup()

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

proc notePlacement*(window: ptr SDL_Window; core: var AppState) =
  ## Puts where the main window is now in the settings, if it moved.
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

proc arrange*(lay: var LayoutFlow; wins: var WindowsUi; text: string) =
  ## Arranges the windows as Dear ImGui's layout `text` says (which are
  ## hidden too: `windows`); between frames. Text without the dockspace's
  ## arrangement leaves the default one to be built; a window it does not
  ## name is docked beside its neighbours, and after the next frame a
  ## window it puts off every screen is brought onto the main window's.
  igClearIniSettings()
  igLoadIniSettingsFromMemory(text.cstring, csize_t(text.len))
  windowsArranged()
  lay.layoutDone = "[Docking]" in text and "DockSpace" in text
  wins.arranged(text, lay.layoutDone)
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
