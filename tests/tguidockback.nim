## Without the outside title-bar button, the detached Spectrogram has no return control.
## With the viewport check removed, Reset leaves a return control on docked Records.
## With NoDocking allowed, File memory gets a return control. With the destination
## check removed, Files stays outside after its former dock disappears.
## Without the remembered destinations or group collection, the Spectrogram misses
## its Map dock. Without the tree check, returning Files moves separate Records.
## Without size restoration, the undocked Spectrogram loses its floating size.
## Without the tray's way of showing the main window, or its look at SDL's hidden flag,
## a click with the main window hidden leaves it so ("hidden put-back stopped at 2"); without
## its restore, a minimised one stays minimised ("stopped at minimised, stage 3"); without its
## raise, a covered one stays covered ("the main window's state is wrong: covered").
## With the group's button one and a half font sizes further right, it covers the X or leaves the
## bar. Without the size kept at the click, Files loses its floating size after the group's return.
## With any double click taken for the button's, one on the bar puts Files back. With the click
## left out, a window the restart should have found returned is outside.
## With the check for room removed, a window as narrow as its font has a button, and so has a
## group's bar of 132 pixels at scale 2, where the X leaves none ("drawn true on a bar of 132").
## With the drag from the button not handed to the window's or the group's move, neither moves
## ("a drag from the button did not move files").

import std/[assertions, monotimes, options, os, osproc, strtabs, strutils, times]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures, waiting]

proc window(id: string): ptr ImGuiWindow =
  igFindWindowByName(("###" & id).cstring)

proc floatWindow(id: string; x, y, w, h: cfloat) =
  igDockBuilderDockWindow(("###" & id).cstring, 0)
  igSetWindowPos_Str(("###" & id).cstring, ImVec2_c(x: x, y: y), 0)
  igSetWindowSize_Str(("###" & id).cstring, ImVec2_c(x: w, y: h), 0)

proc floatGroup(ids: array[2, string]; split: bool) =
  let root = igDockBuilderAddNode(0, 0)
  igDockBuilderSetNodePos(root, ImVec2_c(x: 1110, y: 140))
  igDockBuilderSetNodeSize(root, ImVec2_c(x: 650, y: 450))
  var first = root
  var second = root
  if split:
    discard igDockBuilderSplitNode(root, ImGuiDir_Left, 0.5, addr first, addr second)
  igDockBuilderDockWindow(("###" & ids[0]).cstring, first)
  igDockBuilderDockWindow(("###" & ids[1]).cstring, second)
  igDockBuilderFinish(root)

proc screenshot(f: FrameInfo; id, label: string) =
  let dir = getEnv("VIEWSEG_SCREENSHOTS")
  if dir.len > 0:
    let vp = addr window(id).Viewport.internal_ImGuiViewport
    let native = SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))
    let prevWindow = SDL_GL_GetCurrentWindow()
    let prevContext = SDL_GL_GetCurrentContext()
    let platform = igGetPlatformIO_Nil()
    platform.Platform_RenderWindow(vp, nil)
    defer: doAssert SDL_GL_MakeCurrent(prevWindow, prevContext), $SDL_GetError()
    platform.Renderer_RenderWindow(vp, nil)
    var width, height: cint
    doAssert SDL_GetWindowSizeInPixels(native, addr width, addr height), $SDL_GetError()
    let capture = FrameInfo(width: width.int, height: height.int)
    let path = dir / ("dockback-" & label & "-" & $f.theme.mode & "-" & $f.scale & ".png")
    doAssert capture.savePng(path), path

proc backAt(f: FrameInfo; id: string): Vec2 =
  let button = f.markOf("dockback." & id)
  doAssert button.size.x > 0, id & " has no return control"
  vec2(button.pos.x + button.size.x * 0.5, button.pos.y + button.size.y * 0.5)

proc clickBack(f: FrameInfo; id: string) =
  let at = f.backAt(id)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc click(f: FrameInfo; mark: string) =
  let r = f.markOf(mark)
  doAssert r.size.x > 0, mark & " was not drawn"
  let at = vec2(r.pos.x + r.size.x * 0.5, r.pos.y + r.size.y * 0.5)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc checkPanelRestart() =
  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    const panels = ["map", "headers", "Messages", "jobs", "records", "aux", "spectrum"]
    var opts = RunOptions(persist: true, windowSize: (1000, 800), configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), maxFrames: 330)
    var saved = false
    opts.onFrame = proc (f: FrameInfo) =
      case f.index
      of 1:
        f.moveMainWindow(30, 40)
        f.resizeWindow(1000, 800)
        f.apply Command(kind: ckAuxWindow, onScreen: true)
        f.apply Command(kind: ckSpectrumPanel, onScreen: true)
      of 20:
        for id in panels: doAssert f.windowPlace(id).docked, id & " did not start docked"
        for i, id in panels:
          floatWindow(id, 1080 + (i mod 3).cfloat * 265, 100 + (i div 3).cfloat * 295, 245, 250)
      of 38:
        for id in panels: doAssert f.windowPlace(id).apart, id & " did not detach"
        saved = true
        f.stop()
      else: discard
    doAssert run(opts) == 0 and saved, "the outside panels were not saved"

    var next, arrivedAt: int
    opts.onFrame = proc (f: FrameInfo) =
      if next == panels.len: return
      let id = panels[next]
      let elapsed = f.index - arrivedAt
      if elapsed == 4 and next > 0 and not f.windowPlace(id).apart:
        doAssert f.windowPlace(id).shown, id & " was hidden after a restart"
        floatWindow(id, 1080, 100, 245, 250)
      if elapsed == 16:
        doAssert f.windowPlace(id).apart, id & " was not outside after a restart: " &
          $f.windowPlace(id)
        f.clickBack(id)
      elif elapsed == 32:
        doAssert f.windowPlace(id).docked and f.windowPlace(id).inSight, id & " did not return"
        if id == "jobs":
          doAssert window(id).DockId == window("Messages").DockId, "Jobs missed the Messages tabs"
        inc next
        arrivedAt = f.index
        if next == panels.len: f.stop()
    doAssert run(opts) == 0 and next == panels.len, "the restarted panels did not all return"

proc mainSdl(): ptr SDL_Window =
  let vp = igGetMainViewport()
  SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))

proc markPoint(p: ImVec2_c): Vec2 =
  let s = igGetIO_Nil().DisplayFramebufferScale
  let o = igGetMainViewport().Pos
  vec2((p.x - o.x) * s.x, (p.y - o.y) * s.y)

proc closeRect(id: string): Rect =
  # Between frames igGetFontSize is the unscaled one: the bar's height tells the drawn size.
  let w = window(id)
  let style = igGetStyle()
  let bar = ImGuiWindow_TitleBarRect(w)
  let size = bar.Max.y - bar.Min.y - 2 * style.FramePadding.y
  var origin = ImVec2_c(x: 0, y: 0)
  if w.DockIsActive and w.DockNode != nil and w.DockNode.HasCloseButton:
    let node = w.DockNode
    let right = node.Pos.x + node.Size.x - style.WindowBorderSize - style.FramePadding.x
    origin = ImVec2_c(x: right - size, y: node.Pos.y + style.FramePadding.y)
  else:
    origin = ImVec2_c(x: bar.Max.x - style.FramePadding.x - size,
      y: bar.Min.y + style.FramePadding.y)
  let a = markPoint(origin)
  let b = markPoint(ImVec2_c(x: origin.x + size, y: origin.y + size))
  Rect(pos: a, size: vec2(b.x - a.x, b.y - a.y))

proc overlaps(a, b: Rect): bool =
  a.pos.x < b.pos.x + b.size.x and b.pos.x < a.pos.x + a.size.x and
    a.pos.y < b.pos.y + b.size.y and b.pos.y < a.pos.y + a.size.y

proc assertBesideX(f: FrameInfo; id: string; drawn: bool) =
  let button = f.markOf("dockback." & id)
  let close = closeRect(id)
  doAssert (button.size.x > 0) == drawn, id & "'s return control: drawn " &
    $(button.size.x > 0) & " on a bar of " & $window(id).DockNode.Size.x
  if drawn:
    doAssert not overlaps(button, close), id & " return control covers the X"
    let bar = window(id).DockNode.TabBar.BarRect # ends before the X and the dock's menu arrow
    doAssert button.pos.x >= markPoint(bar.Min).x and
      button.pos.x + button.size.x <= markPoint(bar.Max).x, id & " return control leaves the bar"

proc floatSizedGroup(ids: array[2, string]; width, height: cfloat) =
  let root = igDockBuilderAddNode(0, 0)
  igDockBuilderSetNodePos(root, ImVec2_c(x: 1110, y: 140))
  igDockBuilderSetNodeSize(root, ImVec2_c(x: width, y: height))
  igDockBuilderDockWindow(("###" & ids[0]).cstring, root)
  igDockBuilderDockWindow(("###" & ids[1]).cstring, root)
  igDockBuilderFinish(root)

proc titleAt(f: FrameInfo; id: string): Vec2 =
  let place = f.windowPlace(id)
  let origin = f.mainWindowRect.pos
  let s = igGetIO_Nil().DisplayFramebufferScale
  vec2((place.rect.pos.x + 16 - origin.x) * s.x,
    (place.rect.pos.y + igGetFontSize() * 0.5 - origin.y) * s.y)

proc endRun(data: pointer; id: SDL_TimerID; interval: uint32): uint32 {.cdecl.} =
  var ev: SDL_Event
  ev.type_field = SDL_EVENT_QUIT.uint32
  discard SDL_PushEvent(addr ev)
  result = 0 # once

proc startDeadline(): SDL_TimerID =
  ## Ends the run after `Patience`: a main window left out of sight with nothing outside it
  ## draws no frame, so no count of frames would end the test.
  result = SDL_AddTimer(Patience.inMilliseconds.uint32, endRun, nil)
  doAssert result != SDL_TimerID(0), $SDL_GetError()

proc checkHidden() =
  ## A hidden main window is shown by a click; a double click on the bar puts nothing back;
  ## a returned group keeps its floating sizes; a bar too short for both has no button.
  withFixtures fx:
    var stage, at = 0
    var deadline: SDL_TimerID
    var fullA, fullB = ImVec2_c(x: 0, y: 0)
    proc onFrame(f: FrameInfo) =
      case stage
      of 0:
        if f.core.panel(MainPanel).laidOut:
          f.moveMainWindow(30, 40)
          f.resizeWindow(1000, 800)
          f.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0],
            plotParams: AnalysisParams(windowMs: 256))
          inc stage
      of 1:
        if f.windowPlace("newplot-1").shown:
          floatWindow("files", 1110, 140, 240, 320)
          at = f.index
          inc stage
      of 2:
        if f.index == at + 8:
          doAssert f.windowPlace("files").apart, "Files did not detach before hide"
          doAssert SDL_HideWindow(mainSdl()), $SDL_GetError()
        elif f.index == at + 12:
          doAssert f.mainWindowHidden(), "the main window was not hidden"
          f.clickBack("files")
          deadline = startDeadline()
        elif f.index == at + 36:
          discard SDL_RemoveTimer(deadline)
          doAssert not f.mainWindowHidden(), "put back left the main window hidden"
          let files = f.windowPlace("files")
          doAssert files.docked and files.inSight,
            "Files stayed out of sight in a hidden main window"
          floatWindow("files", 1110, 140, 240, 320)
          at = f.index
          inc stage
      of 3:
        if f.index == at + 8:
          doAssert f.windowPlace("files").apart, "Files did not detach for the double click"
          let bar = titleAt(f, "files")
          f.moveMouse(bar)
          f.pressMouse(bar, true)
          f.pressMouse(bar, false)
          f.pressMouse(bar, true)
          f.pressMouse(bar, false)
          at = f.index
          inc stage
      of 4:
        if f.index == at + 16:
          let now = f.windowPlace("files")
          doAssert now.apart and now.inSight and not now.docked,
            "a double click on the bar put Files back or hid it"
          if window("files").Collapsed:
            igSetWindowCollapsed_WindowPtr(window("files"), false, ImGui_Cond_Always.cint)
          floatSizedGroup(["files", "records"], 420, 300)
          at = f.index
          inc stage
      of 5:
        if f.index == at + 8:
          doAssert f.windowPlace("files").apart and f.windowPlace("records").apart,
            "the group did not detach"
          doAssert window("files").DockNode == window("records").DockNode,
            "the group did not share a dock"
          fullA = window("files").SizeFull
          fullB = window("records").SizeFull
          let visible = if f.windowPlace("files").inSight: "files" else: "records"
          f.moveMouse(f.backAt(visible))
        elif f.index == at + 12:
          let visible = if f.windowPlace("files").inSight: "files" else: "records"
          f.clickBack(visible)
        elif f.index == at + 42:
          doAssert f.windowPlace("files").docked and f.windowPlace("records").docked,
            "the group did not return"
          igDockContextProcessUndockWindow(igGetCurrentContext(), window("files"), true)
          igDockContextProcessUndockWindow(igGetCurrentContext(), window("records"), true)
          igSetWindowPos_Str("###files", ImVec2_c(x: 1110, y: 140), 0)
          igSetWindowPos_Str("###records", ImVec2_c(x: 1360, y: 140), 0)
          at = f.index
          inc stage
      of 6:
        if f.index == at + 12:
          let a = f.windowPlace("files")
          let b = f.windowPlace("records")
          doAssert a.apart and b.apart, "undocking the group left a window inside"
          doAssert abs(a.rect.size.x - fullA.x) < 2 and abs(a.rect.size.y - fullA.y) < 2,
            "Files lost its floating size after the group's return"
          doAssert abs(b.rect.size.x - fullB.x) < 2 and abs(b.rect.size.y - fullB.y) < 2,
            "Records lost its floating size after the group's return"
          floatWindow("records", 1110, 140, igGetFontSize(), 180)
          at = f.index
          inc stage
      of 7:
        if f.index == at + 8:
          doAssert f.windowPlace("records").apart, "the narrow window did not detach"
          doAssert f.markOf("dockback.records").size.x == 0,
            "a bar with no room for both still drew the return control"
          inc stage
          f.stop()
      else: discard
    let opts = RunOptions(windowSize: (1000, 800), openPaths: @[fx.spectrumSegy()],
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 520)
    doAssert run(opts) == 0 and stage == 8, "hidden put-back stopped at " & $stage

proc pointAt(f: FrameInfo; id: string) =
  ## Puts the real pointer on the return control of `id`, at scale 1.
  let mark = f.backAt(id)
  let main = igGetMainViewport().Pos
  doAssert execCmd("xdotool mousemove " & $(main.x + mark.x).int & " " &
    $(main.y + mark.y).int) == 0

proc checkDrags() =
  ## A drag that begins on the button moves the window, or the group, and puts nothing back.
  ## The real pointer: a simulated drag also meets the events its own pointer moves cause.
  if getEnv("SDL_VIDEO_DRIVER") notin ["", "x11"] or findExe("xdotool").len == 0:
    echo "tguidockback: drags from the button skipped, no xdotool on X11"
  else:
    withFixtures fx:
      const groups = [@["files"], @["files", "records"]]
      var stage, at, next: int
      var since: MonoTime
      var origin = Rect()
      var held = ""
      proc step() =
        inc stage
        since = getMonoTime()
      proc onFrame(f: FrameInfo) =
        let down = igGetIO_Nil().MouseDown[0]
        let ids = groups[min(next, groups.high)]
        case stage
        of 0:
          if f.core.panel(MainPanel).laidOut and f.windowPlace("records").docked:
            f.moveMainWindow(30, 40)
            f.resizeWindow(1000, 800)
            at = f.index
            step()
        of 1:
          if f.index == at + 12:
            if ids.len == 1: floatWindow(ids[0], 1110, 140, 240, 320)
            else: floatSizedGroup([ids[0], ids[1]], 420, 300)
          elif f.index == at + 24:
            for id in ids:
              doAssert f.windowPlace(id).apart, id & " did not detach for the drag"
              if f.windowPlace(id).inSight: held = id
            origin = f.windowPlace(held).rect
            f.pointAt(held)
          elif f.index == at + 32:
            doAssert execCmd("xdotool mousedown 1") == 0
            at = f.index
            step()
        of 2:
          doAssert not overdue(f.index - at, 60, since), "the press did not arrive"
          if down:
            # Past the drag threshold, and still on the button at the release. One jump out of
            # the window loses the release: SDL captures the pointer once a drag has begun.
            doAssert execCmd("xdotool mousemove_relative 8 0") == 0
            at = f.index
            step()
        of 3:
          doAssert not overdue(f.index - at, 60, since),
            "a drag from the button did not move " & held
          if f.windowPlace(held).rect.pos != origin.pos:
            doAssert execCmd("xdotool mouseup 1") == 0
            at = f.index
            step()
        of 4:
          doAssert not overdue(f.index - at, 60, since), "the release did not arrive"
          if not down:
            at = f.index
            step()
        of 5:
          if f.index == at + 12: # a return would have docked it by now
            for id in ids:
              doAssert f.windowPlace(id).apart and not f.windowPlace(id).docked,
                "a drag from the button put " & id & " back"
            doAssert ids.len == 1 or window(ids[0]).DockNode == window(ids[1]).DockNode,
              "a drag from the button split the group"
            at = f.index
            inc next
            if next < groups.len: stage = 1
            else: f.stop()
        else: discard
      let opts = RunOptions(windowSize: (1000, 800), openPaths: @[fx.spectrumSegy()],
        configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        onFrame: onFrame)
      doAssert run(opts) == 0 and next == groups.len, "the drags stopped at " & $stage

proc stackedAbove(a, b: ptr SDL_Window): bool =
  ## Whether the window manager has `a` in front of `b`.
  proc xid(w: ptr SDL_Window): string =
    "0x" & toHex(SDL_GetNumberProperty(SDL_GetWindowProperties(w),
      SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0)).strip(trailing = false, chars = {'0'}).toLowerAscii
  let (list, code) = execCmdEx("xprop -root _NET_CLIENT_LIST_STACKING") # the front one is last
  doAssert code == 0, list
  let order = list.split({' ', ',', '\n'})
  doAssert xid(a) in order and xid(b) in order, "a window is not in the stack: " & list
  order.find(xid(a)) > order.find(xid(b))

proc checkManaged() =
  ## A minimised, a covered and a full-screen main window, which take a window manager. The
  ## clicks are the real pointer's: `pressMouse` goes through the main window, and a minimised
  ## one takes none.
  if getEnv("SDL_VIDEO_DRIVER") notin ["", "x11"] or findExe("openbox").len == 0 or
      findExe("xprop").len == 0 or findExe("xdotool").len == 0:
    echo "tguidockback: minimised, covered and full screen skipped, no openbox, xprop or " &
      "xdotool on X11"
  else:
    withFixtures fx:
      let ready = fx.dir / "wm-ready"
      var env = newStringTable()
      for k, v in envPairs(): env[k] = v
      env["XDG_CACHE_HOME"] = fx.dir / "wm-cache" # openbox writes its log there
      let wm = startProcess(findExe("openbox"), args = ["--sm-disable", "--startup",
        "touch " & quoteShell(ready)], env = env, options = {poParentStreams})
      defer:
        wm.terminate()
        discard wm.waitForExit()
        wm.close()
      doAssert waitUntil(fileExists(ready)), "openbox did not start"

      const cases = ["minimised", "covered", "full screen"]
      var stage, at, next: int
      var deadline: SDL_TimerID
      var cover: ptr SDL_Window = nil
      proc concealed(): bool =
        let flags = SDL_GetWindowFlags(mainSdl())
        case cases[next]
        of "minimised": (flags and SDL_WINDOW_MINIMIZED) != 0
        of "covered": stackedAbove(cover, mainSdl())
        else: (flags and SDL_WINDOW_FULLSCREEN) != 0
      proc onFrame(f: FrameInfo) =
        case stage
        of 0:
          if f.core.panel(MainPanel).laidOut and f.windowPlace("files").docked:
            f.moveMainWindow(30, 40)
            f.resizeWindow(1000, 800)
            at = f.index
            inc stage
        of 1:
          if f.index == at + 12:
            floatWindow("files", 1110, 140, 240, 320)
          elif f.index == at + 24:
            doAssert f.windowPlace("files").apart, "Files did not detach: " & cases[next]
            case cases[next]
            of "minimised": doAssert SDL_MinimizeWindow(mainSdl()), $SDL_GetError()
            of "covered":
              cover = SDL_CreateWindow("cover", 900, 600, 0)
              doAssert cover != nil, $SDL_GetError()
              doAssert SDL_SetWindowPosition(cover, 60, 80), $SDL_GetError() # beside Files
              doAssert SDL_RaiseWindow(cover), $SDL_GetError()
            else: doAssert SDL_SetWindowFullscreen(mainSdl(), true), $SDL_GetError()
            at = f.index
            inc stage
        of 2:
          if f.index >= at + 12 and concealed():
            f.pointAt("files")
            at = f.index
            inc stage
          else:
            doAssert f.index < at + 200, "the main window did not become " & cases[next]
        of 3:
          if f.index == at + 8:
            doAssert execCmd("xdotool click 1") == 0
            deadline = startDeadline()
          elif f.index == at + 60:
            discard SDL_RemoveTimer(deadline)
            let files = f.windowPlace("files")
            doAssert files.docked and files.inSight, "Files is out of sight: " & cases[next]
            doAssert concealed() == (cases[next] == "full screen"),
              "after the click the main window's state is wrong: " & cases[next]
            if cover != nil:
              SDL_DestroyWindow(cover)
              cover = nil
            doAssert execCmd("xdotool mousemove 5 5") == 0 # so the next move is one
            at = f.index
            inc next
            if next < cases.len: stage = 1
            else: f.stop()
        else: discard
      let opts = RunOptions(windowSize: (1000, 800), openPaths: @[fx.spectrumSegy()],
        configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        onFrame: onFrame, maxFrames: 1200)
      doAssert run(opts) == 0 and next == cases.len, "the managed main window stopped at " &
        (if next < cases.len: cases[next] else: "the end") & ", stage " & $stage

proc checkRestartAfterReturn() =
  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    var opts = RunOptions(persist: true, windowSize: (1000, 800), configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), maxFrames: 240)
    var stage = 0
    var saved = false
    opts.onFrame = proc (f: FrameInfo) =
      if stage == 0 and f.index == 1:
        f.moveMainWindow(30, 40)
        f.resizeWindow(1000, 800)
      elif stage == 0 and f.index >= 24 and f.windowPlace("files").docked:
        floatWindow("files", 1110, 140, 240, 280)
        inc stage
      elif stage == 1 and f.index >= 40 and f.windowPlace("files").apart:
        igGetIO_Nil().IniSavingRate = 0
        f.moveMouse(f.backAt("files"))
        inc stage
      elif stage == 2:
        f.clickBack("files")
        inc stage
      elif stage == 3 and f.windowPlace("files").docked and f.windowPlace("files").inSight:
        inc stage
      elif stage == 4:
        saved = true
        f.stop()
    doAssert run(opts) == 0 and saved, "the returned window was not saved, stage " & $stage
    var kept = false
    opts.onFrame = proc (f: FrameInfo) =
      if f.windowPlace("files").shown:
        let files = f.windowPlace("files")
        doAssert files.docked and files.inSight and not files.apart,
          "a returned window was outside after a restart"
        kept = true
        f.stop()
    doAssert run(opts) == 0 and kept, "the restart did not keep the returned window"

proc checkBarClearance(scale: int; room: array[3, bool]) =
  ## `room`: which of the bars of 132, 180 and 300 pixels hold the button beside the X.
  const widths = [132'f32, 180, 300]
  if scale == 2 and getEnv("SDL_VIDEO_DRIVER") notin ["", "x11"]:
    echo "tguidockback: scale 2 skipped (SDL_VIDEO_DRIVER=", getEnv("SDL_VIDEO_DRIVER"), ")"
  else:
    if scale == 2: putEnv("SDL_VIDEO_X11_SCALING_FACTOR", "2")
    withFixtures fx:
      var stage, at, widthAt, seenLoads = 0
      var clickPhase = false
      proc groupReady(): bool =
        let files = window("files")
        let records = window("records")
        result = files != nil and records != nil and files.DockIsActive and
          records.DockIsActive and files.DockNode == records.DockNode and
          files.DockNode != nil and
          (not files.Hidden or not records.Hidden)
      proc detached(f: FrameInfo): bool =
        f.windowPlace("files").apart and f.windowPlace("records").apart and
          (f.windowPlace("files").inSight or f.windowPlace("records").inSight)
      proc onFrame(f: FrameInfo) =
        case stage
        of 0:
          let ready = f.core.projectOpening.len == 0 and
            f.windowPlace("files").inSight and f.windowPlace("records").inSight
          if not ready or f.core.layoutLoads != seenLoads:
            seenLoads = f.core.layoutLoads
            at = f.index
          elif f.index >= at + 16:
            if scale == 2: doAssert f.scale == 2, "scale " & $f.scale
            f.moveMainWindow(30, 40)
            f.resizeWindow(1000, 800)
            at = f.index
            inc stage
        of 1:
          if f.index >= at + 12 and f.windowPlace("files").inSight and
              f.windowPlace("records").inSight:
            floatWindow("files", 1110, 140, 240, 280)
            floatWindow("records", 1400, 140, 240, 280)
            at = f.index
            inc stage
          elif f.index == at + 40:
            doAssert false, "the panels left sight after the main window moved"
        of 2:
          if f.index >= at + 8 and detached(f):
            floatSizedGroup(["files", "records"], widths[widthAt], 180)
            at = f.index
            inc stage
          elif f.index == at + 30:
            let files = f.windowPlace("files")
            let records = f.windowPlace("records")
            doAssert false, "the panels did not detach, files apart " & $files.apart &
              " sight " & $files.inSight & " records apart " & $records.apart &
              " sight " & $records.inSight
        of 3:
          if f.index >= at + 8 and groupReady():
            let visible = if not window("files").Hidden: "files" else: "records"
            assertBesideX(f, visible, room[widthAt])
            if clickPhase:
              let close = closeRect(visible)
              let hit = vec2(close.pos.x + close.size.x * 0.5,
                close.pos.y + close.size.y * 0.5)
              f.moveMouse(hit)
              f.pressMouse(hit, true)
              f.pressMouse(hit, false)
              at = f.index
              inc stage
            else:
              inc widthAt
              if widthAt == widths.len: # once more on the shortest bar, for the X
                clickPhase = true
                widthAt = 0
              stage = 2
              at = f.index
          elif f.index == at + 30:
            let files = window("files")
            let records = window("records")
            doAssert false, "the group did not form, files dock " &
              $(files != nil and files.DockIsActive) & " hidden " &
              $(files == nil or files.Hidden) & " records dock " &
              $(records != nil and records.DockIsActive) & " hidden " &
              $(records == nil or records.Hidden)
        of 4:
          if f.index == at + 12:
            doAssert not f.windowPlace("files").shown and not f.windowPlace("records").shown,
              "a click on X did not close the group"
            inc stage
            f.stop()
        else: discard
      let opts = RunOptions(windowSize: (1000, 800), openPaths: @[fx.spectrumSegy()],
        configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        onFrame: onFrame, maxFrames: 360)
      doAssert run(opts) == 0 and stage == 5, "bar clearance at scale " & $scale &
        " stopped at " & $stage
    if scale == 2: delEnv("SDL_VIDEO_X11_SCALING_FACTOR")

proc main*() =
  withFixtures fx:
    var stage, at: int
    var plotDock, mapDock, filesDock: ImGuiID
    var floatSize: Vec2
    var selected = ""
    proc onFrame(f: FrameInfo) =
      case stage
      of 0:
        if f.core.panel(MainPanel).laidOut:
          f.moveMainWindow(30, 40)
          f.resizeWindow(1000, 800)
          f.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0],
            plotParams: AnalysisParams(windowMs: 256))
          inc stage
      of 1:
        if f.windowPlace("newplot-1").shown:
          plotDock = window("plot").DockId
          doAssert plotDock != 0
          igDockBuilderDockWindow("###newplot-1", plotDock)
          inc stage
      of 2:
        if f.windowPlace("newplot-1").docked:
          doAssert f.markOf("dockback.newplot-1").size.x == 0, "a main-window tab has a return control"
          floatWindow("newplot-1", 1110, 140, 530, 400)
          at = f.index
          inc stage
      of 3:
        if f.index == at + 10:
          doAssert f.windowPlace("newplot-1").apart, "the Spectrogram did not detach"
          floatSize = f.windowPlace("newplot-1").rect.size
          f.screenshot("newplot-1", "single")
          f.clickBack("newplot-1")
          inc stage
      of 4:
        if f.index == at + 30:
          doAssert f.windowPlace("newplot-1").docked, "the Spectrogram stayed outside"
          doAssert window("newplot-1").DockId == plotDock, "the Spectrogram missed its former dock"
          doAssert f.windowPlace("newplot-1").inSight, "the returned Spectrogram is behind a tab"
          igDockContextProcessUndockWindow(igGetCurrentContext(), window("newplot-1"), true)
          igSetWindowPos_Str("###newplot-1", ImVec2_c(x: 1110, y: 140), 0)
          at = f.index
          inc stage
      of 5:
        if f.index == at + 10:
          doAssert f.windowPlace("newplot-1").rect.size == floatSize, "the floating size was lost"
          mapDock = window("map").DockId
          igDockBuilderDockWindow("###newplot-1", mapDock)
          f.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[0])
          inc stage
      of 6:
        if f.windowPlace("newplot-2").shown:
          doAssert window("newplot-2").DockId == 0, "the new plot already has a dock"
          floatWindow("newplot-2", 1110, 140, 480, 350)
          at = f.index
          inc stage
      of 7:
        if f.index == at + 10:
          doAssert f.windowPlace("newplot-2").apart
          f.clickBack("newplot-2")
          inc stage
      of 8:
        if f.index == at + 30:
          doAssert window("newplot-2").DockId == plotDock, "the new plot missed the Seismic tabs"
          doAssert window("newplot-1").DockId == mapDock, "the Spectrogram did not join Map"
          floatGroup(["newplot-1", "newplot-2"], split = false)
          at = f.index
          inc stage
      of 9:
        if f.index == at + 7:
          doAssert f.windowPlace("newplot-1").apart and f.windowPlace("newplot-2").apart
          doAssert window("newplot-1").DockNode == window("newplot-2").DockNode
          selected = if f.windowPlace("newplot-1").inSight: "newplot-1" else: "newplot-2"
          f.moveMouse(f.backAt(selected))
        elif f.index == at + 10:
          f.screenshot(selected, "tabs")
          f.clickBack(selected)
          inc stage
      of 10:
        if f.index == at + 30:
          doAssert window("newplot-1").DockId == mapDock,
            "the group lost the Spectrogram's dock, now " & $window("newplot-1").DockId &
              " instead of " & $mapDock
          doAssert window("newplot-2").DockId == plotDock, "the group left a tab outside"
          doAssert f.windowPlace("newplot-1").inSight and f.windowPlace("newplot-2").inSight,
            "a returned group member is behind another tab"
          floatGroup(["newplot-1", "newplot-2"], split = true)
          at = f.index
          inc stage
      of 11:
        if f.index == at + 7:
          doAssert f.windowPlace("newplot-1").apart and f.windowPlace("newplot-2").apart
          doAssert window("newplot-1").DockNode != window("newplot-2").DockNode
          f.moveMouse(f.backAt("newplot-2"))
        elif f.index == at + 10:
          f.screenshot("newplot-1", "split")
          f.clickBack("newplot-2")
          inc stage
      of 12:
        if f.index == at + 30:
          doAssert window("newplot-1").DockId == mapDock, "the split group left a pane outside"
          doAssert window("newplot-2").DockId == plotDock, "the split group missed the Seismic tabs"
          filesDock = window("files").DockId
          floatWindow("files", 1110, 140, 132, 410)
          floatWindow("records", 1370, 140, 310, 390)
          at = f.index
          inc stage
      of 13:
        if f.index == at + 10:
          let files = f.windowPlace("files")
          doAssert files.apart and f.windowPlace("records").apart
          doAssert igDockBuilderGetNode(filesDock) == nil, "the old Files dock survived"
          let button = f.markOf("dockback.files")
          let margin = files.rect.pos.x - f.mainWindowRect.pos.x
          doAssert button.pos.x > margin and button.pos.x + button.size.x <
            margin + files.rect.size.x - button.size.x, "the narrow title has no room for both buttons"
          f.screenshot("files", "narrow")
          f.clickBack("files")
          inc stage
      of 14:
        if f.index == at + 30:
          let files = f.windowPlace("files")
          doAssert files.docked and files.inSight, "Files stayed outside after its dock was removed"
          doAssert files.rect.pos.x < f.windowPlace("plot").rect.pos.x, "Files did not return left"
          doAssert f.windowPlace("records").apart, "returning Files moved the separate Records window"
          f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
          f.apply Command(kind: ckCompareWindow, compareOpen: true)
          f.pressKey(skF1, true)
          f.pressKey(skF1, false)
          inc stage
      of 15:
        if f.windowPlace("fft-1").shown and f.windowPlace("compare").shown and
            f.windowPlace("shortcuts").shown:
          let group = igDockBuilderAddNode(0, 0)
          igDockBuilderSetNodePos(group, ImVec2_c(x: 1110, y: 170))
          igDockBuilderSetNodeSize(group, ImVec2_c(x: 530, y: 430))
          for id in ["fft-1", "compare", "shortcuts"]:
            igDockBuilderDockWindow(("###" & id).cstring, group)
          igDockBuilderFinish(group)
          at = f.index
          inc stage
      of 16:
        if f.index == at + 7:
          var choice = ""
          for id in ["fft-1", "compare", "shortcuts"]:
            doAssert f.windowPlace(id).apart, id & " did not detach"
            if f.windowPlace(id).inSight: choice = id
          selected = choice
          f.moveMouse(f.backAt(selected))
        elif f.index == at + 10:
          f.clickBack(selected)
          inc stage
      of 17:
        if f.index == at + 30:
          for id in ["fft-1", "compare", "shortcuts"]:
            doAssert f.windowPlace(id).docked, id & " stayed outside"
            doAssert window(id).DockId == window("plot").DockId, id & " missed the Seismic tabs"
          doAssert f.windowPlace(selected).inSight, "the clicked tab did not come forward"
          f.click("menu.Edit")
          at = f.index
          inc stage
      of 18:
        if f.index == at + 6:
          f.click("menu.File memory...")
          inc stage
      of 19:
        if f.windowPlace("memory").shown:
          igSetWindowPos_Str("###memory", ImVec2_c(x: 1110, y: 150), 0)
          at = f.index
          inc stage
      of 20:
        if f.index == at + 10:
          doAssert f.windowPlace("memory").apart, "File memory did not detach"
          doAssert f.markOf("dockback.memory").size.x == 0, "a NoDocking window can return"
          floatWindow("newplot-1", 1110, 610, 540, 300)
          at = f.index
          inc stage
      of 21:
        if f.index == at + 10:
          doAssert f.windowPlace("newplot-1").apart, "the layout has no detached Spectrogram"
          f.arrangeWindows(f.layoutText())
          at = f.index
          inc stage
      of 22:
        if f.index == at + 10:
          doAssert f.windowPlace("newplot-1").apart, "loading the layout did not detach the plot"
          f.clickBack("newplot-1")
          inc stage
      of 23:
        if f.index == at + 30:
          doAssert f.windowPlace("newplot-1").docked and f.windowPlace("newplot-1").inSight
          doAssert window("newplot-1").DockId == window("plot").DockId,
            "a loaded layout reused a former layout's return dock"
          f.click("menu.Window")
          at = f.index
          inc stage
      of 24:
        if f.index == at + 6:
          f.click("menu.Reset the windows")
        elif f.index == at + 22:
          doAssert f.markOf("dockback.records").size.x == 0, "Reset left a return control"
          doAssert f.windowPlace("files").docked and f.windowPlace("records").docked,
            "Reset did not rebuild the panel docks"
          inc stage
          f.stop()
      else: discard
    let opts = RunOptions(windowSize: (1000, 800), openPaths: @[fx.spectrumSegy()],
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      onFrame: onFrame, maxFrames: 420)
    doAssert run(opts) == 0 and stage == 25, "the docking returns stopped at " & $stage
  checkPanelRestart()
  checkHidden()
  checkDrags()
  checkManaged()
  checkRestartAfterReturn()
  checkBarClearance(1, [true, true, true])
  checkBarClearance(2, [false, true, true])

when isMainModule:
  main()
