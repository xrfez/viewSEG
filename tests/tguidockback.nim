## Without the outside title-bar button, the detached Spectrogram has no return control.
## With the viewport check removed, Reset leaves a return control on docked Records.
## With NoDocking allowed, File memory gets a return control. With the destination
## check removed, Files stays outside after its former dock disappears.
## Without the remembered destinations or group collection, the Spectrogram misses
## its Map dock. Without the tree check, returning Files moves separate Records.
## Without size restoration, the undocked Spectrogram loses its floating size.

import std/[assertions, options, os]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures]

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

when isMainModule:
  main()
