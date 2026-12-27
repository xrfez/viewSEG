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

import std/[assertions, options, os]
when defined(linux):
  import std/[osproc, strutils]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/geometry
import viewSEG/ui/imgui/[app, frames, shell]
from viewSEG/ui/imgui/windows import awMap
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

proc main*() =
  withFixtures fx:
    opened.setLen(0)
    var start = vec2(0, 0)
    let finish = vec2(930, 250)
    let expected = Rect(pos: vec2(1080, 200), size: vec2(440, 330))
    var mapId: SDL_WindowID
    var title: Vec2
    var beforeDress, beforeRender: int
    var quitFrame = -1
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

    var checkedClose = false
    opened.setLen(0)
    opts.onFrame = proc (f: FrameInfo) =
      case f.index
      of 8:
        let map = f.windowPlace("map")
        doAssert map.shown and map.apart and map.rect == expected,
          "the saved layout did not restore the detached Map at " & $expected & ": " & $map.rect
        doAssert opened.len == 1, "expected one restored window, got " & $opened.len
        mapId = mapWindowId()
        checkMapFrame(opened[0], SDL_GetWindowFromID(mapId))
        var event: SDL_Event
        event.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
          windowID: mapId)
        doAssert SDL_PushEvent(addr event), "could not send an OS close event to the Map"
      of 14:
        doAssert awMap in f.hiddenWindows and not f.windowPlace("map").shown,
          "the Map's OS close event did not hide it"
        doAssert SDL_GetWindowFromID(mapId) == nil, "the closed Map still has an SDL window"
        checkedClose = true
        f.stop()
      else: discard
    doAssert run(opts) == 0 and checkedClose, "the detached Map's close was not checked"

when isMainModule:
  main()
