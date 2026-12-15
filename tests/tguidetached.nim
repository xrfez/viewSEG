## Drag the Map tab outside the main window and check the native window's creation flags.
## Seen to fail with ConfigViewportsNoDecoration left at Dear ImGui's default:
## "detached Map viewport has NoDecoration".
## Under bare Xvfb the test checks the requested frame through the creation flags.

import std/[assertions, options, os]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/geometry
import viewSEG/ui/imgui/[app, frames]
import utils/fixtures

proc main*() =
  withFixtures fx:
    opened.setLen(0)
    var start = vec2(0, 0)
    let finish = vec2(930, 250)
    var checked = false
    proc onFrame(f: FrameInfo) =
      case f.index
      of 1: f.moveMainWindow(80, 80)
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
        let w = opened[0]
        doAssert (w.viewportFlags and ImGui_ViewportFlags_NoDecoration.cint) == 0,
          "detached Map viewport has NoDecoration"
        doAssert (w.sdlFlags and SDL_WINDOW_RESIZABLE) != 0, "detached Map is not resizable"
        doAssert (w.sdlFlags and SDL_WINDOW_BORDERLESS) == 0, "detached Map is borderless"
        checked = true
        f.stop()
      else: discard
    let code = run(RunOptions(windowSize: (800, 600), theme: forceDark,
      configDir: some(fx.dir / "config"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame, maxFrames: 80))
    doAssert code == 0 and checked, "detached Map window was not checked"

when isMainModule:
  main()
