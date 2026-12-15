## A monitor that goes brings a window left outside every remaining screen
## back onto the main window's, as a layout load does. A monitor added does
## not move it.
##
## The map is dragged out (not arranged: arranging arms the place check),
## the check window is left to expire, then the map is set off every screen.
## A display-added event leaves it there. A display-removed event brings it
## back.
##
## Seen to fail: with no note of a display removed, "the map stayed off
## every screen". Checking during a read moved Map too early. Checking
## the old windows on the frame a layout arrived reported Map even though
## it was docked again. The old message blamed a layout on removal alone.
##
## Needs a display: it runs the frontend.

import std/[assertions, options, os, strutils]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, layouts, screens, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import screensNow
import utils/[faultyfs, fixtures, waiting]

proc queueDisplay(kind: SDL_EventType) =
  var event: SDL_Event
  event.display = struct_SDL_DisplayEvent(type_field: kind, displayID: 1)
  let queued = SDL_PushEvent(addr event)
  doAssert queued, "could not queue a display event"

proc rootOf(id: string): ptr ImGuiWindow =
  let w = igFindWindowByName(("###" & id).cstring)
  doAssert w != nil, id & " has no window"
  if w.DockIsActive and w.RootWindowDockTree != nil: w.RootWindowDockTree else: w

proc park(id: string; at: Vec2) =
  ## Puts the undocked window at `at`, in the desktop's coordinates.
  igSetWindowPos_WindowPtr(rootOf(id), ImVec2_c(x: at.x, y: at.y), ImGui_Cond_Always.cint)

proc onSome(r: Rect): bool =
  let (list, _) = screensNow()
  for s in list:
    if r.inside(s): return true

proc offEvery(r: Rect): bool =
  let (list, _) = screensNow()
  list.len > 0 and not r.reachable(list)

type Load = enum ldNone, ldMissing, ldSaved

proc mentionedMap(f: FrameInfo): bool =
  result = false
  for entry in f.core.log:
    if entry.severity == sevWarning and "off every screen" in entry.text and "Map" in entry.text:
      doAssert "The layout put" notin entry.text, "display removal blamed a layout"
      result = true

proc checkRemoval(load: Load) =
  withFixtures fx:
    let path = fx.dir / "window.nif"
    var loads = 0
    var arrived = -1
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    var start = vec2(0, 0)
    let finish = vec2(930, 250)
    var addedLeft = false
    var brought = false
    proc onFrame(f: FrameInfo) =
      case f.index
      of 1: f.moveMainWindow(80, 80)
      of 8:
        if load == ldSaved:
          writeFile(path, layoutDocument(Layout(name: "Docked", imgui: f.layoutText)))
        doAssert f.windowPlace("map").docked, "Map did not start docked"
        let closeAt = f.tabCloseAt("map")
        start = vec2(closeAt.x - 20, closeAt.y)
        f.moveMouse(start)
      of 12: f.pressMouse(start, true)
      of 18: f.moveMouse(vec2(start.x, start.y + 55))
      of 24: f.moveMouse(finish)
      of 30: f.pressMouse(finish, false)
      of 40:
        doAssert f.windowPlace("map").apart, "Map was not detached"
      of 50:
        let (list, _) = screensNow()
        doAssert list.len > 0, "no screen to leave"
        let far = vec2(list[0].pos.x + list[0].size.x + 2000, list[0].pos.y + 40)
        park("map", far)
      of 54:
        let r = f.windowPlace("map").rect
        doAssert offEvery(r), "the map was not parked off every screen: " & $r
        queueDisplay(SDL_EVENT_DISPLAY_ADDED)
      of 66:
        let r = f.windowPlace("map").rect
        doAssert offEvery(r), "a display added moved the map: " & $r
        addedLeft = true
        if load != ldNone:
          loads = f.core.layoutLoads
          install()
          fault(path, fkHang, {foStat})
          if load == ldMissing:
            f.apply Command(kind: ckImportLayout, docPath: path)
          else:
            f.apply Command(kind: ckLoadLayout, docPath: path)
          doAssert waitUntil(hung() == 1), "the layout read did not start"
        queueDisplay(SDL_EVENT_DISPLAY_REMOVED)
      of 78:
        if load != ldNone:
          doAssert offEvery(f.windowPlace("map").rect), "Map moved during the layout read"
          release(path)
      else: discard
      if f.index >= 78:
        if load == ldSaved:
          if f.core.layoutLoads > loads and arrived < 0: arrived = f.index
          if arrived >= 0 and f.index >= arrived + 12:
            doAssert f.windowPlace("map").docked, "the saved layout did not dock Map"
            doAssert not f.mentionedMap, "moved Map before applying the loaded layout"
            brought = true
        elif f.mentionedMap:
          doAssert onSome(f.windowPlace("map").rect), "the map stayed off every screen"
          brought = true
        if brought: f.stop()
    let opts = RunOptions(windowSize: (800, 600), persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 300,
      onFailure: proc (f: StartupFailure) = discard)
    let code = run(opts)
    doAssert code == 0 and addedLeft and brought,
      "the display-removed check did not run: " & $code & " " & $addedLeft & " " & $brought

proc main*() =
  ## Checks display removal with no layout read, a failed import and a successful load.
  for load in [ldMissing, ldSaved, ldNone]:
    checkRemoval(load)

when isMainModule:
  main()
