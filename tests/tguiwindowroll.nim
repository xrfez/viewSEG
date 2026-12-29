## Without NoCollapse, a detached title double click changed the desktop size.
## Without restoring the expanded size, a rolled-up drag did not open at full size.
## Before the viewport policy, a saved collapsed window opened outside at title-bar height.
## Without checking for a viewport owner, starting the first frame accessed nil.

import std/[assertions, options, os]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/geometry
import viewSEG/ui/imgui/app
import utils/fixtures

const
  WindowId = "map"
  WindowName = "###map"
  FullSize = vec2(350, 320)

proc nativeSize(vp: ptr ImGuiViewport): Vec2 =
  let native = SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))
  var width, height: cint
  doAssert SDL_GetWindowSize(native, addr width, addr height), $SDL_GetError()
  result = vec2(width.float32, height.float32)

proc doubleClick(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  for _ in 0..<2:
    f.pressMouse(at, true)
    f.pressMouse(at, false)

proc titlePoint(panel, main: Rect; height: float32): Vec2 =
  vec2(panel.pos.x - main.pos.x + 140, panel.pos.y - main.pos.y + height / 2)

proc checkRoll(scale: float32) =
  withFixtures fx:
    var stage, at, doubleClicks: int
    var dragChecked, dragFullSize: bool
    var failures: seq[string]
    var title: Vec2
    var nativeBefore: Vec2
    var legacyLayout: string
    proc onFrame(f: FrameInfo) =
      let w = igFindWindowByName(WindowName)
      let panel = f.windowPlace(WindowId)
      let main = f.mainWindowRect
      case stage
      of 0:
        if panel.docked:
          doAssert f.scale == scale
          # Input is stepped by frames, including when software rendering is slow.
          let io = igGetIO_Nil()
          io.MouseDoubleClickTime = 5
          io.MouseSingleClickDelay = 6
          f.moveMainWindow(30, 30)
          f.resizeWindow(780, 640)
          at = f.index
          inc stage
      of 1:
        if f.index == at + 8:
          let work = igGetMainViewport().WorkPos
          igDockContextProcessUndockWindow(igGetCurrentContext(), w, true)
          igSetWindowPos_WindowPtr(w, ImVec2_c(x: work.x + 140, y: work.y + 50), 0)
          igSetWindowSize_WindowPtr(w, ImVec2_c(x: FullSize.x, y: FullSize.y), 0)
          igFocusWindow(w, 0)
        elif f.index == at + 16:
          doAssert panel.inSight and not panel.docked and not panel.apart and
            panel.rect.size == FullSize, "the layout did not float Map inside: " & $panel
          title = titlePoint(panel.rect, main, w.TitleBarHeight)
          f.doubleClick(title)
          at = f.index
          inc stage
      of 2:
        if f.index == at + 8:
          doAssert w.Collapsed and panel.rect.size.y == w.TitleBarHeight,
            "a floating window inside the main window did not collapse at " & $scale
          # Start the normal title-bar drag before taking the rolled-up window outside.
          f.pressMouse(title, true)
          at = f.index
          inc stage
      of 3:
        if panel.apart and not dragChecked:
          dragChecked = true
          dragFullSize = not w.Collapsed and panel.rect.size == FullSize
        if f.index == at + 3:
          f.moveMouse(vec2(title.x + 850, title.y))
        elif f.index == at + 7:
          f.pressMouse(vec2(title.x + 850, title.y), false)
          doAssert dragChecked, "the rolled-up drag did not leave the main window"
          at = f.index
          inc stage
      of 4:
        if f.index == at + 10:
          let vp = addr w.Viewport.internal_ImGuiViewport
          doAssert panel.apart and vp.PlatformHandle != nil, "the drag did not detach Map"
          if not dragFullSize or w.Collapsed or nativeSize(vp) != FullSize:
            failures.add "a rolled-up drag did not open at full size"
            # Start the click checks at full size even when the drag failed.
            if w.Collapsed:
              igSetWindowCollapsed_WindowPtr(w, false, ImGui_Cond_Always.cint)
            igSetWindowSize_WindowPtr(w, ImVec2_c(x: FullSize.x, y: FullSize.y), 0)
        elif f.index == at + 20:
          let vp = addr w.Viewport.internal_ImGuiViewport
          nativeBefore = nativeSize(vp)
          doAssert not w.Collapsed and nativeBefore == FullSize,
            "the detached Map was not at its full size before clicking"
          w.Collapsed = true
          legacyLayout = f.layoutText()
          w.Collapsed = false
          title = titlePoint(panel.rect, main, w.TitleBarHeight)
          f.doubleClick(title)
          at = f.index
          inc stage
      of 5, 6:
        if igGetIO_Nil().MouseClickedCount[0] == 2:
          inc doubleClicks
        if f.index == at + 8:
          doAssert doubleClicks == 1, "the detached title double click did not arrive"
          doubleClicks = 0
          let vp = addr w.Viewport.internal_ImGuiViewport
          if w.Collapsed or nativeSize(vp) != nativeBefore:
            failures.add "a detached title double click changed the desktop size from " &
              $nativeBefore & " to " & $nativeSize(vp) & ", SizeFull=" & $w.SizeFull.y
          if stage == 5:
            f.doubleClick(vec2(title.x + 60, title.y))
          else:
            f.arrangeWindows(legacyLayout)
          at = f.index
          inc stage
      of 7:
        if f.index == at + 10:
          let vp = addr w.Viewport.internal_ImGuiViewport
          doAssert panel.apart and vp.PlatformHandle != nil, "the layout did not detach Map"
          if w.Collapsed or panel.rect.size != FullSize or nativeSize(vp) != FullSize:
            failures.add "an outside window saved collapsed did not open at full size"
          inc stage
          f.stop()
      else: discard

    let opts = RunOptions(windowSize: (780, 640), configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), maxFrames: 240, onFrame: onFrame)
    doAssert run(opts) == 0 and stage == 8, "the window check stopped at " & $stage
    doAssert failures.len == 0, $failures

proc main*() =
  checkRoll(1)
  when defined(linux):
    if getEnv("SDL_VIDEO_DRIVER") in ["", "x11"]:
      putEnv("SDL_VIDEO_X11_SCALING_FACTOR", "2")
      defer: delEnv("SDL_VIDEO_X11_SCALING_FACTOR")
      checkRoll(2)

when isMainModule: main()
