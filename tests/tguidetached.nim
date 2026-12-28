## Drag the Map tab outside the main window and check the native window's creation flags.
## On Linux the Map needs a borderless X11 utility window so tiling desktops let it float.
## Seen to fail with decorations enabled: "detached Map has an SDL border".
## Without setting the hint the X server reported NORMAL. Without resetting it
## the utility hint remained set after the Map was opened.
## On Windows the Map needs the system frame. Seen to fail with ConfigViewportsNoDecoration
## left at Dear ImGui's default: "detached Map viewport has NoDecoration".
## Click the Map's own title bar and switch windows with Ctrl+Tab. With no
## window manager, showing a window again supplies the platform focus
## change a system title click would produce, without an ImGui mouse event.
## Seen to fail with platform focus following disabled, when Map gained
## keyboard focus but Dear ImGui stayed in the main window.
## SDL move and resize events update the Map geometry and the saved layout restores it.
## Theme changes redress the open windows. The backend's minimized report suppresses
## viewport rendering until restored. SDL close events hide the Map or quit the application.
## Pinning on every system kept a covered FFT outside on Windows and macOS.
## Without pinning on Linux, a growing main window took in the FFT, the reopened Map,
## Headers after a tab change and a dock group restored from a layout.
## Keeping the pin while loading a layout left its inside Map outside.
## With automatic merging enabled, enlarging the main window took in the detached FFT.
## Keeping the moving window pinned blocked a title drag. Unpinning on a
## click took the FFT in without a drag. Pinning just the group host allowed
## its tabs to undo the protection, and resizing took the whole group in.
## Bring all left an already-covered FFT outside without an explicit return.
## Reset restored the dock layout but left the detached FFT outside.
## With Reset fitting the windows into the main window's rectangle at its new place,
## the FFT above its top came in under the menu bar: "Reset left fft-3 outside the main
## window's work area".
## Gathering before an oversized main window arrived left the FFT on the remaining
## screen outside the main window's work area.
## Checking only the position gathered too soon when only the size had to change.
## Excluding all popups from gathering left About outside the main window after Reset.
## Moving oversized windows again after Bring all undid a drag of the FFT out of a
## short main window. A dialog too tall or wide must start at the corresponding edge
## of the work area, with its title bar on the screen. Shifting About ten pixels
## right when too wide failed the left edge check.
## Without the pointer's return, "pointer did not return from a place away from every
## window's center".
## With a held button skipping the entry as before, "an entry under a held button was
## taken as seen".
## Without the pin, the desktop's own move over the main window took the FFT in on Linux.
## With the fullscreen hook disabled, the restored Map had no raise request at startup.
## With each fullscreen decision removed, the assertions for that decision fail.
## Forwarding the raw title kept the Map's icon or padding.
## Without skipping blanks after an icon, Map kept its padding.
## Without the fallback, an all-icon title became empty.
## Without the title callback, SDL reports the Map's icon in the desktop title.
## A window the start's layout brings up outside is looked at once, 150 ms after it is made,
## on X11 alone, and moved back when the desktop put it on another screen than its saved
## place. These starts have a clock, a mouse button and two screens of their own (Xvfb's one,
## split at x = 960), and a move of the Map's native window stands in for the desktop's
## placing; one start has the program's own clock and button. No case names a frame: each
## waits for what it needs. With the look switched off, "after the look: the window is at
## (x: 300.0, y: 300.0)". Each guard switched off alone, and what failed:
## - the X11 driver: "Wayland was asked to move a window"
## - only the start's layout, when the window is made: "a window of a later layout is
##   remembered"
## - only the first two frames: "a window opened after the start is remembered"
## - no menu or tooltip: "a menu or a tooltip is remembered"
## - no button held when the window is made: "a window made under a held button is remembered"
## - a layout is the start's before the first frame alone, and a later one ends the look
##   (each): "a layout loaded before the look: the window is at (x: 1080.0, y: 200.0)"
## - a held button ends the look: "a held button did not end the look"
## - not before 150 ms: "moved before its time"
## - the window may be gone: the program crashed (SIGSEGV) after the Map was closed
## - a waiting move event delays the look: "a move event in the look's frame: the window is
##   at (x: 300.0, y: 300.0)"
## - not to a place on no screen: "moved to a place on no screen"
## - only from another screen: "moved though it stands on its own screen"
## - once: "the window is looked at again"
## - no look once nothing is left: "the desktop is asked for its buttons after the look"
## Without the reset when the frames are installed, "moved after a layout was loaded".

import std/[assertions, importutils, options, os, strutils]
when defined(linux):
  import std/osproc
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, screens, state]
when defined(linux):
  from viewSEG/core/layouts import Layout, layoutDocument
  from viewSEG/core/settings import Settings, WindowPlacement
  from viewSEG/core/settingsnif import settingsDocument
  from utils/defaultproj import defaultLayoutIn, makeDefaultProject
import viewSEG/ui/imgui/[app, shell]
import viewSEG/ui/imgui/frames {.all.}
from viewSEG/ui/imgui/icons import IconMap, IconPulse
from viewSEG/ui/imgui/windows import awMap
from support/viewmenu import viewReady
import utils/fixtures

var
  minimized: bool
  renders: int
  renderWindow: proc (vp: ptr ImGuiViewport; data: pointer) {.cdecl.}

proc reportMinimized(vp: ptr ImGuiViewport): bool {.cdecl.} =
  vp != igGetMainViewport() and minimized

proc countRender(vp: ptr ImGuiViewport; data: pointer) {.cdecl.} =
  inc renders
  renderWindow(vp, data)

proc mapViewport(): ptr ImGuiViewport =
  let window = igFindWindowByName("###map")
  doAssert window != nil and window.Viewport != nil, "Map has no viewport"
  result = addr window.Viewport.internal_ImGuiViewport

proc mapWindowId(): SDL_WindowID =
  SDL_WindowID(cast[uint](mapViewport().PlatformHandle))

proc checkMapFrame(w: OpenedWindow; window: ptr SDL_Window) =
  when defined(linux):
    doAssert (w.sdlFlags and SDL_WINDOW_BORDERLESS) != 0, "detached Map has an SDL border"
    doAssert (w.viewportFlags and ImGui_ViewportFlags_NoDecoration.cint) != 0,
      "detached Map viewport lacks NoDecoration"
    let xid = SDL_GetNumberProperty(SDL_GetWindowProperties(window),
      SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0)
    let xprop = findExe("xprop")
    if xid != 0 and xprop.len > 0:
      let (property, code) = execCmdEx(quoteShell(xprop) & " -id " & $xid &
        " _NET_WM_WINDOW_TYPE")
      doAssert code == 0 and "_NET_WM_WINDOW_TYPE_UTILITY" in property,
        "detached Map is not an X11 utility window: " & property
    else:
      doAssert w.x11UtilityHint, "detached Map was created without the X11 utility hint"
    doAssert SDL_GetHint(SDL_HINT_X11_WINDOW_TYPE) != cstring("_NET_WM_WINDOW_TYPE_UTILITY"),
      "the Map's X11 utility hint leaked past window creation"
  else:
    doAssert (w.viewportFlags and ImGui_ViewportFlags_NoDecoration.cint) == 0,
      "detached Map viewport has NoDecoration"
    doAssert (w.sdlFlags and SDL_WINDOW_RESIZABLE) != 0, "detached Map is not resizable"
    doAssert (w.sdlFlags and SDL_WINDOW_BORDERLESS) == 0, "detached Map is borderless"

proc reportFullscreen(id: SDL_WindowID; fullscreen: bool) =
  when defined(linux):
    # Xvfb leaves the window manager's answer to SDL_SetWindowFullscreen up to the test.
    let xid = SDL_GetNumberProperty(SDL_GetWindowProperties(SDL_GetWindowFromID(id)),
      SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0)
    let state = if fullscreen: "_NET_WM_STATE_FULLSCREEN" else: "_NET_WM_STATE_SKIP_PAGER"
    let (output, code) = execCmdEx(quoteShell(findExe("xprop")) & " -id " & $xid &
      " -f _NET_WM_STATE 32a -set _NET_WM_STATE " & state)
    doAssert code == 0, "could not report fullscreen through X11: " & output

proc mousePosition(): Vec2 =
  var x, y: cfloat
  discard SDL_GetGlobalMouseState(addr x, addr y)
  result = vec2(x, y)

proc checkFullscreenDecisions() =
  block driver:
    doAssert fullscreenRaiseSupported("x11") == defined(linux), "wrong platform for X11 raises"
    doAssert not fullscreenRaiseSupported("wayland"), "Wayland would raise panels"
  block startup:
    doAssert shownFullscreen(SDL_WINDOW_FULLSCREEN), "visible fullscreen was missed"
    doAssert not shownFullscreen(SDL_WINDOW_FULLSCREEN or SDL_WINDOW_HIDDEN),
      "hidden startup frame counted as fullscreen"
    doAssert not shownFullscreen(0), "windowed frame counted as fullscreen"
  block panels:
    doAssert fullscreenPanel(1, 1, 0, false), "same-screen panel excluded"
    doAssert not fullscreenPanel(1, 2, 0, false), "another screen's panel included"
    doAssert not fullscreenPanel(0, 0, 0, false), "unknown screen's panel included"
    doAssert not fullscreenPanel(1, 1, SDL_WINDOW_HIDDEN, false), "hidden panel included"
    doAssert not fullscreenPanel(1, 1, SDL_WINDOW_MINIMIZED, false), "minimized panel included"
    doAssert not fullscreenPanel(1, 1, 0, true), "transient panel included"
    var count = 0
    for display in [1'u32, 2, 1]:
      if fullscreenPanel(1, display, 0, false):
        inc count
    doAssert count == 2, "both same-screen panels should be included"
  block frames:
    type Step = FullscreenStep
    privateAccess(FullscreenRaise)
    var s: FullscreenRaise
    doAssert fullscreenStep(s, false, false) == Step.Idle, "raised without fullscreen"
    doAssert fullscreenStep(s, true, false) == Step.RaisePanels, "missed fullscreen entry"
    doAssert fullscreenStep(s, true, false) == Step.Idle and s.framesLeft == 0,
      "continued the sequence with no panels"
    doAssert fullscreenStep(s, false, false) == Step.Idle
    doAssert fullscreenStep(s, true, true) == Step.Idle, "raised while a button was held"
    doAssert fullscreenStep(s, true, true) == Step.Idle and not s.wasFullscreen,
      "an entry under a held button was taken as seen"
    doAssert fullscreenStep(s, true, false) == Step.RaisePanels,
      "the entry was not raised when the button was let go"
    doAssert fullscreenStep(s, false, false) == Step.Idle
    doAssert fullscreenStep(s, true, false) == Step.RaisePanels, "missed fullscreen re-entry"
    s.framesLeft = 6
    for expected in [Step.Idle, Step.Idle, Step.ActivateMain,
        Step.Idle, Step.Idle, Step.RestorePointer, Step.Idle]:
      doAssert fullscreenStep(s, true, false) == expected, "wrong fullscreen step timing"
    s.framesLeft = 4
    doAssert fullscreenStep(s, false, false) == Step.Idle and s.framesLeft == 0,
      "left fullscreen with work pending"
    doAssert fullscreenStep(s, true, false) == Step.RaisePanels
    s.framesLeft = 2 * FullscreenStepFrames
    for expected in [Step.Idle, Step.Idle, Step.ActivateMain, Step.Idle, Step.Idle, Step.Idle]:
      doAssert fullscreenStep(s, true, true) == expected,
        "a button pressed during the steps did not skip just the pointer's return"
    doAssert s.framesLeft == 0 and s.wasFullscreen, "a button pressed during the steps kept them"

proc clickMenu(f: FrameInfo; name: string) =
  let item = f.markOf(name)
  doAssert item.size.x > 0, name & " is not visible"
  let at = vec2(item.pos.x + item.size.x / 2, item.pos.y + item.size.y / 2)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc checkMap() =
  withFixtures fx:
    opened.setLen(0)
    var start = vec2(0, 0)
    let finish = vec2(930, 250)
    let expected = Rect(pos: vec2(1080, 200), size: vec2(440, 330))
    var mapId: SDL_WindowID
    var title: Vec2
    var beforeDress, beforeRender: int
    var quitFrame = -1
    var x11 = false
    proc mapFocused(): bool {.inline, nimcall.} =
      igIsInNavFocusRoute(igFindWindowByName("###map").ID)
    proc windowOf(vp: ptr ImGuiViewport): ptr SDL_Window {.inline, nimcall.} =
      SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))
    proc showAgain(vp: ptr ImGuiViewport) {.nimcall.} =
      let window = windowOf(vp)
      doAssert SDL_HideWindow(window)
      doAssert SDL_ShowWindow(window)
      doAssert SDL_RaiseWindow(window)
      doAssert SDL_SyncWindow(window)
    proc onFrame(f: FrameInfo) =
      if f.markOf("saving").size.x == 0: quitFrame = f.index
      case f.index
      of 1:
        x11 = linuxDesktop and defined(linux) and
          SDL_GetCurrentVideoDriver() == cstring("x11") and findExe("xprop").len > 0
        f.moveMainWindow(80, 80)
        postShellEvent(ShellEvent(kind: seThemeChanged, theme: stDark))
      of 8:
        doAssert f.windowPlace("map").docked, "Map did not start docked"
        let closeAt = f.tabCloseAt("map")
        start = vec2(closeAt.x - 20, closeAt.y)
        f.moveMouse(start)
      of 12: f.pressMouse(start, true)
      of 18: f.moveMouse(vec2(start.x, start.y + 55))
      of 24: f.moveMouse(finish)
      of 30: f.pressMouse(finish, false)
      of 40:
        doAssert f.windowPlace("map").apart, "Map was not detached by dragging its tab"
        doAssert opened.len == 1, "expected one detached window, got " & $opened.len
        mapId = mapWindowId()
        let window = SDL_GetWindowFromID(mapId)
        doAssert window != nil, "detached Map has no SDL window"
        doAssert $SDL_GetWindowTitle(window) == "Map", "detached Map has an icon in its SDL title"
        doAssert $igFindWindowByName("###map").Name == IconMap & "  Map###map",
          "detaching Map changed its ImGui label"
        checkMapFrame(opened[0], window)
        doAssert SDL_SetWindowPosition(window, cint(expected.pos.x), cint(expected.pos.y))
        doAssert SDL_SetWindowSize(window, cint(expected.size.x), cint(expected.size.y))
        doAssert SDL_SyncWindow(window)
      of 48:
        doAssert f.windowPlace("map").rect == expected,
          "the detached Map did not follow the SDL move and resize"
        beforeDress = dressed
        postShellEvent(ShellEvent(kind: seThemeChanged, theme: stLight))
      of 52:
        doAssert f.theme.mode == tmLight and dressed >= beforeDress + 2,
          "the system theme change did not redress both windows"
        beforeDress = dressed
        f.chooseTheme("everforest-dark")
      of 56:
        doAssert f.theme.mode == tmDark and dressed >= beforeDress + 2,
          "choosing the dark theme did not redress both windows"
        let platform = igGetPlatformIO_Nil()
        platform.Platform_GetWindowMinimized = reportMinimized
        renderWindow = platform.Platform_RenderWindow
        platform.Platform_RenderWindow = countRender
      of 58:
        doAssert renders > 0, "the visible Map was not rendered"
        minimized = true
      of 59:
        beforeRender = renders
      of 63:
        doAssert (mapViewport().Flags and ImGui_ViewportFlags_IsMinimized.cint) != 0,
          "Dear ImGui did not update the viewport's minimized flag"
        doAssert renders == beforeRender, "a minimized Map viewport was rendered"
        minimized = false
      of 68:
        doAssert (mapViewport().Flags and ImGui_ViewportFlags_IsMinimized.cint) == 0 and
          renders > beforeRender, "the restored Map did not resume rendering"
        # Put navigation in Files before clicking Map's own title.
        igSetWindowFocus_Str("###files")
      of 72:
        doAssert not mapFocused(), "Map still has focus before the title click"
        let origin = igGetMainViewport().Pos
        title = vec2(expected.pos.x + 100 - origin.x, expected.pos.y +
          igFindWindowByName("###map").TitleBarHeight / 2 - origin.y)
        f.moveMouse(title)
      of 76: f.pressMouse(title, true)
      of 78: f.pressMouse(title, false)
      of 82:
        doAssert mapFocused(), "clicking the detached title did not focus Map"
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skTab, true, {smCtrl})
      of 84, 94:
        f.pressKey(skTab, false, {smCtrl})
        f.pressKey(skCtrl, false)
      of 92:
        doAssert not mapFocused(), "Ctrl+Tab did not switch away from Map"
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skTab, true, {smCtrl})
      of 98:
        doAssert mapFocused(), "Ctrl+Tab did not switch back to Map"
        showAgain(igGetMainViewport())
      of 102:
        doAssert not mapFocused(), "keyboard focus did not return to the main window"
        doAssert SDL_GetKeyboardFocus() == windowOf(igGetMainViewport())
        showAgain(mapViewport())
      of 106:
        doAssert SDL_GetKeyboardFocus() == SDL_GetWindowFromID(mapId),
          "the detached Map did not receive keyboard focus"
        doAssert (mapViewport().Flags and ImGui_ViewportFlags_IsFocused.cint) != 0,
          "Dear ImGui missed platform focus on Map"
        doAssert mapFocused(), "keyboard focus did not move navigation to Map"
        f.sayClosed()
      else: discard
    var opts = RunOptions(windowSize: (800, 600), persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 120)
    doAssert run(opts) == 0 and quitFrame == 107,
      "closing the main window did not quit after its last frame: " & $quitFrame
    doAssert SDL_GetWindowFromID(mapId) == nil, "the detached Map survived main window close"

    var checkedClose, checkedLoad, asked: bool
    let mapReady = viewReady("Windows", "menu.window.map")
    var savedInside, savedOutside: string
    opened.setLen(0)
    fullscreenRaises.setLen(0)
    if x11:
      opts.fullscreen = some((0, 0))
      opts.keepPace = true
    var mainId: SDL_WindowID
    let pointerBefore = vec2(30, 40)
    let pointerAway = vec2(60, 70)
    const noFocus = ImGui_ViewportFlags_NoFocusOnAppearing.cint or
      ImGui_ViewportFlags_NoFocusOnClick.cint
    proc checkWake(wanted: bool) =
      when defined(linux):
        privateAccess(FullscreenRaise)
        doAssert SDL_HasEvent(fullscreenRaise.wakeEvent) == wanted, "wrong fullscreen wake"
    opts.maxFrames = 180
    opts.onFrame = proc (f: FrameInfo) =
      case f.index
      of 0:
        if x11:
          mainId = SDL_GetWindowID(SDL_GL_GetCurrentWindow())
          doAssert SDL_WarpMouseGlobal(pointerBefore.x, pointerBefore.y)
          reportFullscreen(mainId, true)
      of 1:
        if x11:
          mapId = mapWindowId()
          doAssert fullscreenRaises == @[mapId], "startup did not raise just the restored Map"
          checkWake(true)
      of 4:
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId], "fullscreen did not reactivate main"
          checkWake(true)
          doAssert SDL_WarpMouseGlobal(pointerAway.x, pointerAway.y)
      of 7:
        if x11:
          checkWake(false)
          doAssert mousePosition() == pointerBefore,
            "pointer did not return from a place away from every window's center"
      of 8:
        let map = f.windowPlace("map")
        doAssert map.shown and map.apart and map.rect == expected,
          "the saved layout did not restore the detached Map at " & $expected & ": " & $map.rect
        doAssert opened.len == 1, "expected one restored window, got " & $opened.len
        mapId = mapWindowId()
        checkMapFrame(opened[0], SDL_GetWindowFromID(mapId))
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId], "fullscreen requests repeated"
          reportFullscreen(mainId, false)
      of 9, 20, 31:
        if x11:
          doAssert not shownFullscreen(SDL_GetWindowFlags(SDL_GetWindowFromID(mainId))),
            "X11 did not report leaving fullscreen"
      of 12:
        if x11:
          doAssert SDL_WarpMouseGlobal(pointerBefore.x, pointerBefore.y)
          reportFullscreen(mainId, true)
      of 13:
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId, mapId],
            "re-entry did not raise the Map on its first fullscreen frame"
      of 16:
        if x11:
          let vp = mapViewport()
          doAssert SDL_WarpMouseGlobal(vp.Pos.x + vp.Size.x / 2, vp.Pos.y + vp.Size.y / 2)
      of 19:
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId, mapId, mainId],
            "fullscreen re-entry did not raise the Map once"
          doAssert mousePosition() == pointerBefore,
            "pointer did not return from the raised Map's center"
          reportFullscreen(mainId, false)
      of 23:
        if x11:
          doAssert SDL_HideWindow(SDL_GetWindowFromID(mapId))
          reportFullscreen(mainId, true)
      of 24:
        if x11:
          doAssert shownFullscreen(SDL_GetWindowFlags(SDL_GetWindowFromID(mainId))),
            "X11 did not report fullscreen with a hidden panel"
          checkWake(false)
      of 30:
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId, mapId, mainId],
            "hidden Map triggered fullscreen raises"
          doAssert SDL_ShowWindow(SDL_GetWindowFromID(mapId))
          reportFullscreen(mainId, false)
      of 34:
        if x11:
          doAssert mapWindowId() == mapId, "Map was not detached before testing transient flags"
          let vp = mapViewport()
          vp.Flags = vp.Flags or noFocus
          reportFullscreen(mainId, true)
      of 35:
        if x11:
          doAssert shownFullscreen(SDL_GetWindowFlags(SDL_GetWindowFromID(mainId))),
            "X11 did not report fullscreen with a transient panel"
          let vp = mapViewport()
          vp.Flags = vp.Flags and not noFocus
      of 41:
        if x11:
          doAssert fullscreenRaises == @[mapId, mainId, mapId, mainId],
            "transient Map triggered fullscreen raises"
          reportFullscreen(mainId, false)
      of 46:
        if x11:
          # The temporary transient flags let ImGui merge the Map into the main viewport.
          doAssert f.moveFloatingWindow("Map", expected.pos.x, expected.pos.y), "no floating Map"
      of 54:
        mapId = mapWindowId()
        doAssert f.windowPlace("map").apart, "Map was not detached before testing its OS close"
        var event: SDL_Event
        event.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
          windowID: mapId)
        doAssert SDL_PushEvent(addr event), "could not send an OS close event to the Map"
      of 60:
        doAssert awMap in f.hiddenWindows and not f.windowPlace("map").shown,
          "the Map's OS close event did not hide it"
        doAssert SDL_GetWindowFromID(mapId) == nil, "the closed Map still has an SDL window"
        checkedClose = true
        f.moveMainWindow(80, 80)
        f.resizeWindow(800, 600)
      of 61..82:
        if not asked and mapReady(f):
          f.clickMenu("menu.window.map")
          asked = true
      of 88:
        doAssert f.windowPlace("map").shown and f.windowPlace("map").apart,
          "the Map did not open again outside"
        savedOutside = f.layoutText()
        f.resizeWindow(1500, 900)
      of 98:
        let map = f.windowPlace("map")
        doAssert map.rect.inside(f.mainWindowRect), "the main window did not cover the reopened Map"
        doAssert map.apart == linuxDesktop, "wrong viewport for the reopened Map"
        let origin = f.mainWindowRect.pos
        let bar = igFindWindowByName("###map").TitleBarHeight
        title = vec2(map.rect.pos.x - origin.x + 100, map.rect.pos.y - origin.y + bar / 2)
        f.moveMouse(title)
      of 102: f.pressMouse(title, true)
      of 106: f.moveMouse(vec2(420, 170))
      of 112: f.pressMouse(vec2(420, 170), false)
      of 122:
        let map = f.windowPlace("map")
        doAssert map.shown and not map.apart and not map.docked, "dragging Map back failed"
        savedInside = f.layoutText()
        f.resizeWindow(800, 600)
      of 132: f.arrangeWindows(savedOutside)
      of 142:
        doAssert f.windowPlace("map").apart, "the layout did not put the Map outside"
        f.resizeWindow(1500, 900)
      of 152:
        let map = f.windowPlace("map")
        doAssert map.rect.inside(f.mainWindowRect), "the main window did not cover the loaded Map"
        doAssert map.apart == linuxDesktop, "wrong viewport for the loaded Map"
        f.arrangeWindows(savedInside)
      of 162:
        doAssert f.windowPlace("map").shown and not f.windowPlace("map").apart,
          "a layout with the Map inside left it outside"
        checkedLoad = true
        f.stop()
      else: discard
    doAssert run(opts) == 0 and checkedClose, "the detached Map's close was not checked"
    doAssert checkedLoad, "the loaded layout's Map was not checked"

proc floatTogether(ids: openArray[string]; pos, size: Vec2) =
  ## Undocks the windows `ids` into one floating dock group.
  let node = igDockBuilderAddNode(0, 0)
  igDockBuilderSetNodePos(node, ImVec2_c(x: pos.x, y: pos.y))
  igDockBuilderSetNodeSize(node, ImVec2_c(x: size.x, y: size.y))
  for id in ids: igDockBuilderDockWindow(("###" & id).cstring, node)
  igDockBuilderFinish(node)

proc withFft(size: (int, int); step: proc (f: FrameInfo; at: int)) =
  ## Pass the frame count since the FFT request to `step`, which stops the run.
  withFixtures fx:
    var started = -1
    proc onFrame(f: FrameInfo) =
      if f.index == 1:
        f.moveMainWindow(80, 80)
      if started >= 0:
        step(f, f.index - started)
      elif f.markOf("plot.data").size.x > 0:
        f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
        started = f.index
    let opts = RunOptions(windowSize: size, openPaths: @[fx.spectrumSegy()],
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 600)
    doAssert run(opts) == 0

proc keepFftOutside() =
  const outside = vec2(950, 175)
  let finish = vec2(390, 135)
  var checked = false
  var title: Vec2
  var fftId: SDL_WindowID
  withFft((800, 760), proc (f: FrameInfo; at: int) =
    case at
    of 4:
      doAssert not f.windowPlace("fft-1").apart, "the FFT did not start inside"
      doAssert f.moveFloatingWindow("FFT", outside.x, outside.y), "no FFT window"
    of 12:
      let fft = f.windowPlace("fft-1")
      doAssert fft.shown and fft.apart, "the FFT did not get its own window"
      let win = igFindWindowByName("###fft-1")
      fftId = SDL_WindowID(cast[uint](win.Viewport.internal_ImGuiViewport.PlatformHandle))
      let window = SDL_GetWindowFromID(fftId)
      doAssert window != nil, "the FFT has no SDL window"
      doAssert ($SDL_GetWindowTitle(window)).startsWith("FFT: "), "FFT has a wrong SDL title"
      f.resizeWindow(1700, 900)
    of 24:
      let fft = f.windowPlace("fft-1")
      doAssert fft.rect.inside(f.mainWindowRect), "the resized main window did not cover the FFT"
      doAssert fft.apart == linuxDesktop, "wrong viewport for the detached FFT after resizing"
      doAssert (SDL_GetWindowFromID(fftId) != nil) == linuxDesktop,
        "wrong SDL window for the detached FFT after resizing"
      let origin = f.mainWindowRect.pos
      let bar = igFindWindowByName("###fft-1").TitleBarHeight
      title = vec2(fft.rect.pos.x - origin.x + 100, fft.rect.pos.y - origin.y + bar / 2)
      f.moveMouse(title)
    of 28: f.pressMouse(title, true)
    of 34: f.pressMouse(title, false)
    of 40:
      doAssert f.windowPlace("fft-1").apart == linuxDesktop, "a title click moved the FFT"
      # Grab a different spot so ImGui sees a new click instead of a double-click.
      title = vec2(title.x + 30, title.y)
      f.moveMouse(title)
    of 44: f.pressMouse(title, true)
    of 48: f.moveMouse(finish)
    of 54: f.pressMouse(finish, false)
    of 64:
      let fft = f.windowPlace("fft-1")
      doAssert fft.shown and not fft.apart and not fft.docked,
        "dragging the FFT back did not put it inside the main window"
      doAssert SDL_GetWindowFromID(fftId) == nil, "the released FFT kept its SDL window"
      f.resizeWindow(800, 900)
    of 70:
      doAssert f.moveFloatingWindow("FFT", outside.x, outside.y), "no FFT window"
    of 78:
      doAssert f.windowPlace("fft-1").apart, "the FFT was not detached again"
      f.moveMainWindow(900, 80)
    of 86:
      let fft = f.windowPlace("fft-1")
      doAssert fft.rect.inside(f.mainWindowRect), "the moved main window did not cover the FFT"
      doAssert fft.apart == linuxDesktop, "wrong FFT viewport after moving the main window"
      f.clickMenu("menu.Window")
    of 92: f.clickMenu("menu.Bring all windows onto this screen")
    of 100:
      let fft = f.windowPlace("fft-1")
      doAssert fft.shown and not fft.apart and fft.rect.inside(f.mainWindowRect),
        "Bring all windows left the FFT in a separate window"
      f.moveMainWindow(80, 80)
    of 108:
      doAssert f.moveFloatingWindow("FFT", outside.x, outside.y), "no FFT window"
    of 116:
      doAssert f.windowPlace("fft-1").apart, "the FFT was not detached before reset"
      f.clickMenu("menu.Window")
    of 122: f.clickMenu("menu.Reset the windows")
    of 130:
      let fft = f.windowPlace("fft-1")
      doAssert fft.shown and not fft.apart and fft.rect.inside(f.mainWindowRect),
        "Reset the windows left the FFT in a separate window"
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "the detached FFT was not checked"

proc growOverFft() =
  const place = vec2(800, 250)
  var checked = false
  withFft((1500, 900), proc (f: FrameInfo; at: int) =
    let fft = f.windowPlace("fft-1")
    case at
    of 4: doAssert f.moveFloatingWindow("FFT", place.x, place.y), "no FFT window"
    of 12:
      doAssert not fft.apart and fft.rect.pos == place, "the FFT is not inside at its place"
      f.resizeWindow(800, 600)
    of 22:
      doAssert fft.apart, "the smaller main window still holds the FFT"
      f.resizeWindow(1500, 900)
    of 32:
      doAssert fft.rect.inside(f.mainWindowRect), "the main window did not cover the FFT"
      doAssert fft.apart == linuxDesktop, "wrong viewport for the FFT after regrowing"
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "the FFT under a growing main window was not checked"

proc moveOverMainWindow() =
  var checked = false
  withFft((1500, 900), proc (f: FrameInfo; at: int) =
    let fft = f.windowPlace("fft-1")
    case at
    of 4: doAssert f.moveFloatingWindow("FFT", 1600, 250), "no FFT window"
    of 12:
      doAssert fft.apart, "the FFT did not get its own window"
      let vp = addr igFindWindowByName("###fft-1").Viewport.internal_ImGuiViewport
      let window = SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))
      doAssert SDL_SetWindowPosition(window, 800, 250) and SDL_SyncWindow(window)
    of 22:
      doAssert fft.rect.pos == vec2(800, 250) and fft.rect.inside(f.mainWindowRect),
        "the desktop's move did not put the FFT over the main window"
      doAssert fft.apart == linuxDesktop, "wrong viewport for the FFT after the desktop's move"
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "the FFT moved by the desktop was not checked"

proc resetOffScreen() =
  ## Positions are relative to the main window, which starts off every screen.
  const places = [vec2(150, 120), vec2(2700, 100), vec2(200, -60), vec2(3520, 140)]
  const mainAt = vec2(-3000, 80)
  var checked = false
  withFft((1400, 900), proc (f: FrameInfo; at: int) =
    case at
    of 1:
      f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[1])
      f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[2])
      f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[3])
    of 6:
      f.resizeWindow(2600, 1100)
      f.moveMainWindow(mainAt.x.int, mainAt.y.int)
    of 14:
      doAssert f.mainWindowRect.pos == mainAt, "the main window did not leave the screens"
      for i, place in places:
        let win = igFindWindowByName(cstring("###fft-" & $(i + 1)))
        doAssert win != nil, "no FFT window " & $(i + 1)
        igSetWindowPos_WindowPtr(win, ImVec2_c(x: mainAt.x + place.x, y: mainAt.y + place.y),
          ImGui_Cond_Always.cint)
    of 22:
      doAssert not f.windowPlace("fft-1").apart,
        "the first FFT is not inside: " & $f.windowPlace("fft-1").rect
      doAssert f.windowPlace("fft-2").apart, "the second FFT is not outside"
      let above = f.windowPlace("fft-3")
      doAssert above.apart and above.rect.pos.y < mainAt.y, "the third FFT is not above the top"
      let onScreen = f.windowPlace("fft-4")
      doAssert onScreen.apart and onScreen.rect.inside(f.screens[0]),
        "the fourth FFT is not on the remaining screen"
      f.pressKey(skCtrl, true, {smCtrl})
      f.pressKey(skShift, true, {smCtrl, smShift})
    of 25:
      f.pressKey(skR, true, {smCtrl, smShift})
      f.pressKey(skR, false, {smCtrl, smShift})
    of 27:
      f.pressKey(skShift, false, {smCtrl})
      f.pressKey(skCtrl, false)
    of 34:
      doAssert f.mainWindowRect.inside(f.screens[0]), "Reset left the main window off the screen"
      let vp = igGetMainViewport()
      let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
        size: vec2(vp.WorkSize.x, vp.WorkSize.y))
      for id in ["fft-4", "fft-1", "fft-2", "fft-3"]:
        let fft = f.windowPlace(id)
        doAssert fft.shown and not fft.apart and fft.rect.inside(work),
          "Reset left " & id & " outside the main window's work area: " & $fft.rect & " in " &
          $work
      for entry in f.core.log:
        doAssert not entry.text.startsWith("Brought onto this screen:"),
          "Reset also logged Bring all"
      # This time only the size has to change. Keep the origin at the screen's.
      f.resizeWindow(2600, 1100)
    of 42:
      doAssert f.mainWindowRect.pos == f.screens[0].pos, "the main window moved"
      doAssert f.mainWindowRect.size.x > f.screens[0].size.x, "the main window is not too wide"
      doAssert f.moveFloatingWindow("FFT", 1600, 200), "no FFT window"
    of 48:
      let fft = f.windowPlace("fft-1")
      doAssert fft.rect.inside(f.mainWindowRect) and not fft.rect.inside(f.screens[0]),
        "the FFT did not extend past the screen: " & $fft.rect
      f.bringAllWindows()
    of 56:
      let fft = f.windowPlace("fft-1")
      doAssert not fft.apart and fft.rect.inside(f.mainWindowRect),
        "Bring all gathered before the resize: " & $fft.rect
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "Reset with the main window off the screen was not checked"

proc resetAbout() =
  withFixtures fx:
    var checked = false
    proc onFrame(f: FrameInfo) =
      case f.index
      of 1:
        f.moveMainWindow(80, 80)
        let style = igGetStyle()
        style.HoverStationaryDelay = 0
        style.HoverDelayShort = 0
        style.HoverDelayNormal = 0
      of 4: f.clickMenu("menu.Help")
      of 8:
        let item = f.markOf("menu.About viewSEG")
        f.moveMouse(vec2(item.pos.x + item.size.x / 2, item.pos.y + item.size.y / 2))
      of 12:
        for name in ["###Menu_00", "##Tooltip_00"]:
          let win = igFindWindowByName(name.cstring)
          doAssert win != nil, "no window for " & name
          doAssert win.Active, "window is not shown for " & name
          let pos = win.Pos
          igSetWindowPos_WindowPtr(win, ImVec2_c(x: 1500, y: 180), ImGui_Cond_Always.cint)
          f.bringAllWindows()
          doAssert win.Pos.x == 1500 and win.Pos.y == 180, "Bring all moved " & name
          igSetWindowPos_WindowPtr(win, pos, ImGui_Cond_Always.cint)
        f.clickMenu("menu.About viewSEG")
      of 18:
        let about = f.windowPlace("about")
        doAssert about.shown and not about.apart, "About did not open inside"
        doAssert f.moveFloatingWindow("About viewSEG", 1320, 180), "no About window"
      of 24:
        doAssert f.windowPlace("about").apart, "About did not detach"
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skShift, true, {smCtrl, smShift})
      of 27:
        f.pressKey(skR, true, {smCtrl, smShift})
        f.pressKey(skR, false, {smCtrl, smShift})
      of 30:
        f.pressKey(skShift, false, {smCtrl})
        f.pressKey(skCtrl, false)
      of 34:
        let vp = igGetMainViewport()
        let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
          size: vec2(vp.WorkSize.x, vp.WorkSize.y))
        let about = f.windowPlace("about")
        doAssert about.shown and not about.apart and about.rect.inside(work),
          "Reset left About outside the main window's work area: " & $about.rect
        checked = true
        f.stop()
      else: discard
    let opts = RunOptions(windowSize: (1100, 800), configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 50)
    doAssert run(opts) == 0 and checked, "the detached About box was not checked"

proc dragAfterBringAll() =
  const drop = vec2(1130, 190)
  var title, finish: Vec2
  var checked = false
  withFft((800, 450), proc (f: FrameInfo; at: int) =
    let fft = f.windowPlace("fft-1")
    case at
    of 4: doAssert f.moveFloatingWindow("FFT", 1050, 250), "no FFT window"
    of 12:
      doAssert fft.apart, "the FFT did not detach"
      f.bringAllWindows()
    of 13:
      doAssert not fft.apart, "Bring all left the FFT outside"
      let origin = f.mainWindowRect.pos
      title = vec2(fft.rect.pos.x - origin.x + 100, fft.rect.pos.y - origin.y + 10)
      finish = vec2(drop.x - origin.x + 100, drop.y - origin.y + 10)
      f.moveMouse(title)
    of 14: f.pressMouse(title, true)
    of 15: f.moveMouse(finish)
    of 18: f.pressMouse(finish, false)
    of 26:
      doAssert fft.apart and fft.rect.pos == drop, "the FFT moved after the drop: " & $fft.rect
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "the drag after Bring all was not checked"

proc oversizedDialog(menu, item, id: string; width, height: int; apart: bool) =
  ## The dialog `id` cannot be as small as the work area of a main window of `width` by
  ## `height`. `apart`: that window cannot hold it either, so it stays a window of its own.
  ## A floating group of panels starts larger than the work area too, but can be made smaller.
  withFixtures fx:
    var checked = 0
    proc workArea(): Rect =
      let vp = igGetMainViewport()
      Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y), size: vec2(vp.WorkSize.x, vp.WorkSize.y))
    proc panels(): Rect =
      let host = igFindWindowByName("###files").RootWindowDockTree
      Rect(pos: vec2(host.Pos.x, host.Pos.y), size: vec2(host.Size.x, host.Size.y))
    proc inReach(f: FrameInfo; command: string) =
      let work = workArea()
      let win = igFindWindowByName(cstring("###" & id))
      let place = f.windowPlace(id)
      let where = command & " put " & id & " at " & $place.rect & ", the work area is " & $work
      doAssert place.shown, id & " is not shown"
      doAssert place.rect.size.x > work.size.x or place.rect.size.y > work.size.y, where
      doAssert place.apart == apart, where
      doAssert place.rect.pos in work, where
      if place.rect.size.x > work.size.x: doAssert place.rect.pos.x == work.pos.x, where
      if place.rect.size.y > work.size.y: doAssert place.rect.pos.y == work.pos.y, where
      let bar = Rect(pos: place.rect.pos, size: vec2(place.rect.size.x, win.TitleBarHeight))
      doAssert bar.size.y > 0 and bar.inside(f.screens[0]), where
      inc checked
    proc onFrame(f: FrameInfo) =
      case f.index
      of 1:
        f.resizeWindow(width, height)
        f.moveMainWindow(80, 20)
      of 5: f.clickMenu("menu." & menu)
      of 9: f.clickMenu("menu." & item)
      of 15:
        doAssert f.moveFloatingWindow(item.strip(chars = {'.'}), 1200, 100), "no " & id
        floatTogether(["map", "files"], vec2(1200, 100), vec2(700, 1000))
      of 20:
        doAssert f.windowPlace(id).apart and f.windowPlace("files").apart,
          id & " or the panels did not detach"
        doAssert panels().size.y > workArea().size.y, "the panels are not too high"
        f.bringAllWindows()
      of 32:
        f.inReach("Bring all")
        let (group, work) = (panels(), workArea())
        doAssert not f.windowPlace("files").apart and group.inside(work),
          "Bring all left the panels outside the work area: " & $group
        doAssert group.size.x == work.size.x or group.pos.x > work.pos.x,
          "Bring all moved the panels further than needed: " & $group
        doAssert f.moveFloatingWindow(item.strip(chars = {'.'}), 1200, 100), "no " & id
        f.moveMainWindow(-3000, 20)
      of 38:
        doAssert f.mainWindowRect.pos.x == -3000, "the main window did not leave the screen"
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skShift, true, {smCtrl, smShift})
      of 41:
        f.pressKey(skR, true, {smCtrl, smShift})
        f.pressKey(skR, false, {smCtrl, smShift})
      of 44:
        f.pressKey(skShift, false, {smCtrl})
        f.pressKey(skCtrl, false)
      of 58:
        f.inReach("Reset")
        f.stop()
      else: discard
    let opts = RunOptions(windowSize: (1100, 900), configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 70)
    doAssert run(opts) == 0 and checked == 2, "the too large " & id & " was not checked"

proc drawNewPartOutside() =
  var checked = false
  withFft((1500, 900), proc (f: FrameInfo; at: int) =
    let headers = f.windowPlace("headers")
    case at
    of 4: floatTogether(["headers"], vec2(800, 250), vec2(600, 500))
    of 12:
      doAssert not headers.apart and not headers.docked, "Headers does not float inside"
      f.resizeWindow(800, 600)
    of 22:
      doAssert headers.apart, "the smaller main window still holds Headers"
      f.clickMenu("headers.tab file")
    of 32: f.resizeWindow(1500, 900)
    of 42:
      doAssert headers.rect.inside(f.mainWindowRect), "the main window did not cover Headers"
      doAssert headers.apart == linuxDesktop, "wrong viewport for Headers after a tab change"
      checked = true
      f.stop()
    else: discard)
  doAssert checked, "Headers outside was not checked"

proc keepDockGroupOutside() =
  withFixtures fx:
    var title, target: Vec2
    var groupId: SDL_WindowID
    var nextTitle = ""
    let outside = vec2(1000, 240)
    var saved = ""
    var checked = false
    proc onFrame(f: FrameInfo) =
      case f.index
      of 1: f.moveMainWindow(80, 80)
      of 8:
        floatTogether(["map", "files"], vec2(345, 175), vec2(350, 320))
      of 16, 50:
        let map = igFindWindowByName("###map")
        let files = igFindWindowByName("###files")
        doAssert map.DockNode != nil and map.DockNode == files.DockNode and map.DockIsActive,
          "Map and Files are not in the same dock group"
        let bar = map.DockNode.TabBar.BarRect
        let origin = f.mainWindowRect.pos
        title = vec2(bar.Max.x - origin.x - 8, (bar.Min.y + bar.Max.y) / 2 - origin.y)
        f.moveMouse(title)
        if f.index == 50:
          let place = f.windowPlace("map")
          doAssert place.rect.inside(f.mainWindowRect),
            "the resized main window did not cover the dock group"
          doAssert place.apart == linuxDesktop and f.windowPlace("files").apart == linuxDesktop,
            "wrong viewport for the detached dock group after resizing"
          let payload = map.RootWindowDockTree
          var dropAt: ImVec2_c
          doAssert igDockContextCalcDropPosForDocking(igFindWindowByName("###plot"), nil,
            payload, payload.DockNodeAsHost, ImGuiDir_None, false, addr dropAt),
            "no dock target for the floating group"
          target = vec2(dropAt.x - origin.x, dropAt.y - origin.y)
      of 20, 54: f.pressMouse(title, true)
      of 26: f.moveMouse(outside)
      of 32: f.pressMouse(outside, false)
      of 42:
        doAssert f.windowPlace("map").apart and f.windowPlace("files").apart,
          "dragging the dock group's title did not detach both tabs"
        groupId = mapWindowId()
        let window = SDL_GetWindowFromID(groupId)
        let currentTitle = $SDL_GetWindowTitle(window)
        doAssert currentTitle in ["Map", "Files"], "detached group has a wrong SDL title"
        nextTitle = if currentTitle == "Map": "Files" else: "Map"
        igSetWindowFocus_Str(if nextTitle == "Map": "###map" else: "###files")
      of 46:
        doAssert $SDL_GetWindowTitle(SDL_GetWindowFromID(groupId)) == nextTitle,
          "detached group's SDL title did not follow the selected tab"
        saved = f.layoutText()
        f.resizeWindow(1600, 850)
      of 60: f.moveMouse(target)
      of 68: f.pressMouse(target, false)
      of 78:
        let dock = igFindWindowByName("###plot").DockNode
        for id in ["map", "files"]:
          let place = f.windowPlace(id)
          doAssert place.docked and not place.apart and
              igFindWindowByName(("###" & id).cstring).DockNode == dock,
            "dropping the group on the Seismic dock target did not dock " & id
        f.resizeWindow(800, 600)
      of 84: f.arrangeWindows(saved)
      of 96:
        doAssert f.windowPlace("map").apart and f.windowPlace("files").apart,
          "the loaded layout did not put the dock group outside"
        f.resizeWindow(1600, 850)
      of 108:
        doAssert f.windowPlace("map").rect.inside(f.mainWindowRect),
          "the main window did not cover the loaded layout's dock group"
        for id in ["map", "files"]:
          doAssert f.windowPlace(id).apart == linuxDesktop,
            "wrong viewport for the loaded layout's dock group"
        f.bringAllWindows()
      of 112:
        let vp = igGetMainViewport()
        let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
          size: vec2(vp.WorkSize.x, vp.WorkSize.y))
        for id in ["map", "files"]:
          let place = f.windowPlace(id)
          doAssert not place.apart and not place.docked and place.rect.inside(work),
            "Bring all left part of the dock group outside the work area: " & id
        doAssert igFindWindowByName("###map").DockNode == igFindWindowByName("###files").DockNode,
          "Bring all split the floating dock group"
        checked = true
        f.stop()
      else: discard
    let opts = RunOptions(windowSize: (800, 600), configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame, maxFrames: 120)
    doAssert run(opts) == 0 and checked, "the detached dock group was not checked"

proc checkDesktopTitle() =
  block leadingIcon:
    doAssert desktopTitle(IconMap & "  Map") == "Map", "Map title kept its icon or padding"
  block innerIcon:
    doAssert desktopTitle("Survey " & IconPulse & "  FFT") == "Survey FFT",
      "title kept its inner icon or padding"
  block plainTitle:
    doAssert desktopTitle("  Seismic  plot ") == "  Seismic  plot ", "plain spacing changed"
  block multilingualTitle:
    const title = "地図 · Καταγραφή · 𐐀"
    doAssert desktopTitle(IconMap & "  " & title) == title, "title lost Unicode text"
  block supplementaryIcons:
    doAssert desktopTitle("\u{F0001}\u{100001}  Plot") == "Plot",
      "title kept supplementary private-use glyphs"
  block allIcons:
    doAssert desktopTitle(IconMap & "  " & IconPulse & "\t") == "viewSEG",
      "all-icon title lost the viewSEG fallback"

proc checkStartupPlaced() =
  doAssert startupPlaced("x11", true, 1, false) == defined(linux),
    "a window of the start's layout is not remembered on X11, or is on another system"
  doAssert not startupPlaced("wayland", true, 1, false), "Wayland was asked to move a window"
  doAssert not startupPlaced("x11", false, 1, false), "a window of a later layout is remembered"
  doAssert not startupPlaced("x11", true, 3, false),
    "a window opened after the start is remembered"
  doAssert not startupPlaced("x11", true, 1, true), "a menu or a tooltip is remembered"

when defined(linux):
  privateAccess(StartupLook)
  privateAccess(StartupPlacement)

  const
    StartFrames = 300 ## the frames a start may take; a case stops its run when it is through
    QuietFrames = 6   ## the frames after which a move that has not come is taken as not coming

  const
    mapSize = vec2(440, 330)
    saved = vec2(1080, 200)   ## where the start's layout has the Map: the second screen
    desktops = vec2(300, 300) ## where the desktop puts it: the first screen, over the main window
    another = vec2(300, 700)  ## a place on the first screen that the main window leaves free

  var
    testMs: uint64 ## what `testClock` says
    testHeld: bool ## what `testButtonHeld` says
    heldAsked: int ## how often `testButtonHeld` was asked since the start

  proc testClock(): uint64 {.cdecl.} = testMs

  proc testButtonHeld(): bool {.nimcall.} =
    inc heldAsked
    result = testHeld

  proc heldUntilMade(): bool {.nimcall.} =
    ## A button that is let go as soon as a window of the start's layout is made.
    startupLook.placements.len == 0

  proc halves(bounds: SDL_Rect): SDL_DisplayID {.nimcall.} =
    ## Two screens side by side out of Xvfb's one: left of x = 960 and right of it. The main
    ## window (80,80, 800x600) is on the first.
    if bounds.x + bounds.w div 2 < 960: SDL_DisplayID(1) else: SDL_DisplayID(2)

  proc nativePlace(): Vec2 =
    let window = SDL_GetWindowFromID(mapWindowId())
    doAssert SDL_SyncWindow(window)
    var x, y: cint
    doAssert SDL_GetWindowPosition(window, addr x, addr y)
    result = vec2(x.float32, y.float32)

  proc imguiPlace(): Vec2 =
    let pos = mapViewport().Pos
    result = vec2(pos.x, pos.y)

  proc desktopMoves(to = desktops) =
    ## Moves the Map's window behind Dear ImGui's back, as a desktop that places a new window
    ## does. Dear ImGui gets the move event in the next frame.
    doAssert SDL_SetWindowPosition(SDL_GetWindowFromID(mapWindowId()), cint(to.x), cint(to.y))
    doAssert nativePlace() == to, "the stand-in for the desktop did not move the Map"

  proc bothAt(place: Vec2; what: string) =
    doAssert nativePlace() == place, what & ": the window is at " & $nativePlace()
    doAssert imguiPlace() == place, what & ": Dear ImGui has it at " & $imguiPlace()

  proc made(f: FrameInfo): bool =
    ## Whether the Map has its window outside the main one.
    result = false
    if f.windowPlace("map").apart:
      result = mapViewport().PlatformWindowCreated

  proc arrives(f: FrameInfo; place: Vec2; what: string): bool =
    ## Whether the Map's window and Dear ImGui both have `place`. They must in the last frame
    ## a start may take.
    result = nativePlace() == place and imguiPlace() == place
    if not result and f.index == StartFrames - 1:
      bothAt(place, what)

  proc quiet(frames: var int): bool =
    ## True once `QuietFrames` calls have passed since `frames` was 0.
    inc frames
    result = frames > QuietFrames

  proc startLayout(fx: Fixtures; group: bool; at: Vec2; onX11: var bool): string =
    ## The layout text of a run with the Map, or a dock group of it and Files, outside at `at`.
    var text = ""
    var x11 = false
    var stage, frames = 0
    proc onFrame(f: FrameInfo) =
      case stage
      of 0:
        x11 = SDL_GetCurrentVideoDriver() == cstring("x11")
        f.moveMainWindow(80, 80)
        inc stage
      of 1:
        if f.mainWindowRect.pos == vec2(80, 80) and f.windowPlace("map").docked:
          floatTogether(if group: @["map", "files"] else: @["map"], at, mapSize)
          inc stage
      of 2:
        if not f.windowPlace("map").docked:
          # A window alone in its group keeps its own place, inside the main window.
          if not group: doAssert f.moveFloatingWindow("Map", at.x, at.y), "no floating Map"
          inc stage
      of 3:
        # The dock group's own place follows its window's some frames later.
        if f.windowPlace("map").apart and imguiPlace() == at and quiet(frames):
          text = f.layoutText()
          inc stage
          f.stop()
      else: discard
    discard run(RunOptions(windowSize: (800, 600), configDir: some(fx.dir / "make"),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), maxFrames: StartFrames, onFrame: onFrame))
    doAssert text.len > 0, "the Map did not get outside at " & $at
    onX11 = x11
    result = text

  proc startWith(fx: Fixtures; layout: string; step: proc (f: FrameInfo): bool;
      pace = false) =
    ## Starts the program with `layout` as its project's, the clock at 0 and no button held,
    ## and calls `step` in every frame until it returns true, which ends the run.
    let config = fx.dir / "start"
    if not dirExists(config):
      discard makeDefaultProject(config)
    let settings = Settings(window: WindowPlacement(x: 80, y: 80, width: 800, height: 600))
    writeFile(config / SettingsFileName, settingsDocument(settings))
    writeFile(defaultLayoutIn(config), layoutDocument(Layout(imgui: layout)))
    testMs = 0
    testHeld = false
    heldAsked = 0
    var through = false
    proc onFrame(f: FrameInfo) =
      if not through:
        through = step(f)
        if through: f.stop()
    let opts = RunOptions(windowSize: (0, 0), persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), maxFrames: StartFrames, keepPace: pace,
      onFrame: onFrame)
    doAssert run(opts) == 0 and through, "the start did not get through its steps"

  proc checkMovedBack(fx: Fixtures; layout: string; group: bool) =
    ## Saved on the second screen and put on the first by the desktop: moved back, once,
    ## when its time has come.
    var stage, frames, asked = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          doAssert startupLook.placements.len == 1,
            "the window of the start's layout is not remembered"
          bothAt(saved, "at the start")
          desktopMoves()
          inc stage
      of 1:
        if f.arrives(desktops, "before the look"):
          doAssert f.windowPlace("map").apart, "the main window took in the Map it covers"
          testMs = StartupLookMs - 1
          inc stage
      of 2:
        if quiet(frames):
          doAssert startupLook.moves == 0, "moved before its time"
          bothAt(desktops, "before the look")
          testMs = StartupLookMs
          inc stage
      of 3:
        if f.arrives(saved, "after the look"):
          doAssert startupLook.moves == 1, "moved " & $startupLook.moves & " times"
          doAssert startupLook.placements.len == 0, "the window is looked at again"
          asked = heldAsked
          frames = 0
          inc stage
      else:
        if quiet(frames):
          bothAt(saved, "some frames after the look")
          doAssert startupLook.moves == 1, "moved again after the one look"
          doAssert heldAsked == asked, "the desktop is asked for its buttons after the look"
          doAssert f.windowPlace("map").apart, "the Map is not outside any more"
          if group:
            doAssert f.windowPlace("files").apart and igFindWindowByName("###map").DockNode ==
              igFindWindowByName("###files").DockNode, "the dock group fell apart"
          result = true)

  proc checkOwnScreen(fx: Fixtures; layout: string) =
    ## Saved on the main window's screen and put elsewhere on it: left where the desktop has it.
    var stage, frames = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          desktopMoves()
          inc stage
      of 1:
        if f.arrives(desktops, "before the look"):
          testMs = StartupLookMs
          inc stage
      else:
        if startupLook.placements.len == 0 and quiet(frames):
          doAssert startupLook.moves == 0, "moved though it stands on its own screen"
          bothAt(desktops, "the desktop's place on the window's own screen")
          result = true)

  proc checkButton(fx: Fixtures; layout: string) =
    ## A mouse button held before the look: the window stays where the desktop put it.
    var stage, frames = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          desktopMoves()
          inc stage
      of 1:
        if f.arrives(desktops, "before the button"):
          testHeld = true
          inc stage
      of 2:
        doAssert startupLook.placements.len == 0, "a held button did not end the look"
        testHeld = false
        testMs = StartupLookMs
        inc stage
      else:
        if quiet(frames):
          doAssert startupLook.moves == 0, "moved back after a button was held"
          bothAt(desktops, "after a held button")
          result = true)

  proc checkMadeUnderButton(fx: Fixtures; layout: string) =
    ## A button held while the window is made and let go at once: not remembered.
    startupLook.buttonHeld = heldUntilMade
    defer: startupLook.buttonHeld = testButtonHeld
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = f.made
      if result:
        doAssert startupLook.placements.len == 0,
          "a window made under a held button is remembered")

  proc checkLayoutLoaded(fx: Fixtures; layout, other: string) =
    ## A layout loaded in the frame the look is due in: its place stands.
    var stage, frames = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          desktopMoves()
          inc stage
      of 1:
        if f.arrives(desktops, "before the layout"):
          f.arrangeWindows(other)
          testMs = StartupLookMs
          inc stage
      else:
        if f.arrives(another, "a layout loaded before the look") and quiet(frames):
          doAssert startupLook.moves == 0, "moved after a layout was loaded"
          doAssert startupLook.placements.len == 0, "a later layout's window is looked at"
          bothAt(another, "some frames after a layout was loaded")
          result = true)

  proc checkRefused(fx: Fixtures; layout: string) =
    ## A desktop that puts the window back after the move: left there.
    var stage, frames = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          desktopMoves()
          inc stage
      of 1:
        if f.arrives(desktops, "before the look"):
          testMs = StartupLookMs
          inc stage
      of 2:
        if f.arrives(saved, "after the look"):
          desktopMoves()
          inc stage
      else:
        if f.arrives(desktops, "a desktop that refuses") and quiet(frames):
          doAssert startupLook.moves == 1, "moved again after the one look"
          bothAt(desktops, "some frames after a desktop refused")
          result = true)

  proc checkMoveEvent(fx: Fixtures; layout: string) =
    ## The desktop's move event comes in the frame the look is due in.
    var stage = 0
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          desktopMoves()
          testMs = StartupLookMs
          inc stage
      else:
        if f.arrives(saved, "a move event in the look's frame"):
          doAssert startupLook.moves == 1, "moved " & $startupLook.moves & " times"
          result = true)

  proc checkClosed(fx: Fixtures; layout: string) =
    ## The Map closed before the look: nothing is left to look at.
    var stage = 0
    var handle: pointer = nil
    fx.startWith(layout, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          handle = mapViewport().PlatformHandle
          var event: SDL_Event
          event.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
            windowID: mapWindowId())
          doAssert SDL_PushEvent(addr event), "could not send an OS close event to the Map"
          inc stage
      of 1:
        if igFindViewportByPlatformHandle(handle) == nil:
          doAssert startupLook.placements.len == 1, "a closed window is forgotten before its time"
          testMs = StartupLookMs
          inc stage
      else:
        doAssert startupLook.placements.len == 0, "a closed window is still remembered"
        doAssert startupLook.moves == 0, "a closed window was moved"
        result = true)

  proc checkOffScreen(fx: Fixtures; layout: string) =
    ## A saved place on no screen, with the program's own displays: the layout's own check
    ## brings the window onto a screen before it is made, and the look leaves it there. A
    ## window remembered at a place on no screen, as one made before that check would be,
    ## is not moved there either.
    let lost = layout.replace("1080,200", "5000,200")
    doAssert "5000,200" in lost, "the layout does not hold the Map's place as text"
    startupLook.display = displayOf
    defer: startupLook.display = halves
    var stage, frames = 0
    fx.startWith(lost, proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made and imguiPlace().x < 1920:
          testMs = StartupLookMs
          inc stage
      else:
        if startupLook.placements.len == 0 and quiet(frames):
          doAssert startupLook.moves == 0, "moved a window the off-screen check had brought back"
          doAssert imguiPlace().x < 1920 and nativePlace() == imguiPlace(),
            "the window is not where the off-screen check put it"
          let size = mapViewport().Size
          let noScreen = SDL_Rect(x: 5000, y: 200, w: cint(size.x), h: cint(size.y))
          doAssert displayOf(noScreen) == 0, "a place on no screen has a display"
          doAssert displayOf(SDL_Rect(x: 1080, y: 200, w: noScreen.w, h: noScreen.h)) != 0,
            "a place on the screen has no display"
          var look = StartupLook(ofStart: true, clock: testClock, buttonHeld: testButtonHeld,
            display: displayOf, placements: @[StartupPlacement(
              handle: mapViewport().PlatformHandle, bounds: noScreen)])
          look.backOnOwnScreens()
          doAssert look.moves == 0 and look.placements.len == 0, "moved to a place on no screen"
          result = true)

  proc checkOwnSeams(fx: Fixtures; layout: string) =
    ## The program's own clock and button, at its own frame pace. Dear ImGui has the desktop's
    ## place before the look however slow the machine is: the move event comes first. Then a
    ## real button, pressed with xdotool where no window is (the pointer starts at the
    ## screen's centre); SDL has the desktop's answer once it has read its events.
    startupLook.clock = SDL_GetTicks
    startupLook.buttonHeld = mouseButtonHeld
    defer:
      startupLook.clock = testClock
      startupLook.buttonHeld = testButtonHeld
    let xdotool = findExe("xdotool")
    var stage = 0
    var madeAt: uint64
    fx.startWith(layout, pace = true, step = proc (f: FrameInfo): bool =
      result = false
      case stage
      of 0:
        if f.made:
          # Nothing to see on a machine that took longer than the look's time to get here.
          result = startupLook.placements.len == 0
          if not result:
            madeAt = startupLook.placements[0].madeAt
            desktopMoves()
            inc stage
      of 1:
        if f.arrives(saved, "the program's own clock and button"):
          doAssert startupLook.moves == 1, "moved " & $startupLook.moves & " times"
          doAssert SDL_GetTicks() - madeAt >= StartupLookMs, "moved back before its time"
          doAssert not mouseButtonHeld(), "a button is held though none was pressed"
          result = xdotool.len == 0
          if not result:
            doAssert execCmd(quoteShell(xdotool) & " mousedown 1") == 0
            inc stage
      of 2:
        if mouseButtonHeld():
          doAssert execCmd(quoteShell(xdotool) & " mouseup 1") == 0
          inc stage
        else:
          doAssert f.index < StartFrames - 1, "a button held outside viewSEG's windows was missed"
      else:
        result = not mouseButtonHeld()
        doAssert result or f.index < StartFrames - 1, "a button let go is still held")

  proc checkStartupLook() =
    startupLook.clock = testClock
    startupLook.buttonHeld = testButtonHeld
    startupLook.display = halves
    defer:
      startupLook.clock = SDL_GetTicks
      startupLook.buttonHeld = mouseButtonHeld
      startupLook.display = displayOf
    withFixtures fx:
      var onX11 = false
      let map = fx.startLayout(false, saved, onX11)
      if onX11:
        let mapOther = fx.startLayout(false, another, onX11)
        fx.checkMovedBack(map, false)
        fx.checkLayoutLoaded(map, mapOther)
        fx.checkOwnScreen(mapOther)
        fx.checkButton(map)
        fx.checkMadeUnderButton(map)
        fx.checkRefused(map)
        fx.checkMoveEvent(map)
        fx.checkOffScreen(map)
        fx.checkOwnSeams(map)
        fx.checkClosed(map)
        let group = fx.startLayout(true, saved, onX11)
        fx.checkMovedBack(group, true)
        fx.checkLayoutLoaded(group, fx.startLayout(true, another, onX11))
      else:
        echo "tguidetached: not on X11, the start's outside windows were not checked"

proc main*() =
  checkDesktopTitle()
  checkFullscreenDecisions()
  checkStartupPlaced()
  let native = linuxDesktop
  defer: linuxDesktop = native
  doAssert native == defined(linux), "wrong default for detached windows"
  for pin in [false, true]:
    linuxDesktop = pin
    growOverFft()
    moveOverMainWindow()
    resetOffScreen()
    resetAbout()
    dragAfterBringAll()
    # too high for the main window; for its work area only; too wide only
    oversizedDialog("Project", "Generate a reference...", "generate-reference", 1100, 900, true)
    oversizedDialog("Project", "Generate a reference...", "generate-reference", 1100, 1040, false)
    oversizedDialog("Help", "About viewSEG", "about", 600, 1000, true)
    drawNewPartOutside()
    checkMap()
    keepFftOutside()
    keepDockGroupOutside()
  when defined(linux):
    checkStartupLook()

when isMainModule:
  main()
