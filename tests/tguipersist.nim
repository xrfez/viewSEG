## What the user sets in the running program survives a restart, headless:
## a first run (with its settings in a folder of its own) opens a file,
## switches the plot to density with a real click, picks the light theme as
## Window > Theme does, makes the window larger, and drags the splitter
## between the plot and the Headers window with the mouse, then quits. The
## second run starts in the light theme at that size, with the windows
## where they were, lists the file on its start screen, and a real click
## there opens it as density. Then it saves the arrangement under a name,
## resets the layout (the Headers window goes back to its share of the
## width), and loads the saved one (it comes back). Both runs write their session
## log.
##
## Seen to fail: with `initUi` ignoring the settings' theme, the second run
## was dark; with `createMainWindow` ignoring the saved size, it was 1280 x
## 800; with the start screen not listing recent files, "no recent file";
## with `layout.nif` not applied at start, the Headers window came back 71
## pixels narrower; with `followLayouts` not arranging the windows, the
## loaded layout left them as the reset put them.
##
## With layout conversion bypassed, "the named layout did not scale to 200 %". Without the
## fit of a window that grows inside the main one, "left the main window".
## With every window written at the main viewport's scale, "two screens were kept as". Without
## the look at whose viewport a closed window still has, "kept at the scale of where it was
## before"; without the two nil checks the run crashes; with the scales of the layout before
## not dropped, "a closed window of a layout without scales".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, layouts, screens, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/[app, symbols]
from viewSEG/ui/imgui/windows import askClose, awFiles, awJobs
import imguin/cimgui
import utils/[defaultproj, fixtures, waiting]

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

func near(a, b: Rect): bool =
  abs(a.pos.x - b.pos.x) <= 1 and abs(a.pos.y - b.pos.y) <= 1 and
    abs(a.size.x - b.size.x) <= 1 and abs(a.size.y - b.size.y) <= 1

proc mode(f: FrameInfo): DisplayMode =
  let p = f.core.panels[f.core.findPanel(MainPanel)]
  if p.layers.len == 0: dmWiggle else: p.layers[0].display.mode

proc laidOut(f: FrameInfo): bool =
  let p = f.core.panels[f.core.findPanel(MainPanel)]
  p.layers.len > 0 and p.laidOut and f.markOf("plot.data").size.x > 0

proc scaledLayoutLoads() =
  withFixtures fx:
    let config = fx.dir / "scale-config"
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    let name = "Two floating windows"
    let path = layoutPath(config, name)
    let ids = ["files", "jobs"]
    let places = [Rect(pos: vec2(80, 150), size: vec2(310, 210)),
      Rect(pos: vec2(440, 170), size: vec2(320, 220))]
    var stage, frames: int
    var since = getMonoTime()
    proc next(n: int) =
      (stage, frames, since) = (n, 0, getMonoTime())
    proc matches(f: FrameInfo; scale: float32): bool =
      let corner = f.mainWindowRect.pos
      result = true
      for i, id in ids:
        let window = f.windowPlace(id)
        let r = places[i]
        let target = Rect(pos: vec2(corner.x + r.pos.x * scale, corner.y + r.pos.y * scale),
          size: vec2(r.size.x * scale, r.size.y * scale))
        result = result and window.inSight and not window.docked and near(window.rect, target)
    proc checkScale(f: FrameInfo) =
      inc frames
      case stage
      of 0:
        if frames == 5 and f.scale == 1:
          var kept = ""
          var replace = false
          for line in f.layoutText.splitLines(keepEol = true):
            if line.startsWith("["):
              replace = line.startsWith("[Window][files]") or
                line.startsWith("[Window][jobs]") or line.startsWith("[Window][map]")
            if not replace and not line.startsWith("Scale="):
              kept.add line
              if line.startsWith("[viewSEG][Windows]"):
                kept.add "Scale=1,files\nScale=1,jobs\nScale=1,map\n"
          for i, id in ids:
            let r = places[i]
            kept.add "[Window][" & id & "]\nPos=" & $int(r.pos.x) & "," & $int(r.pos.y) &
              "\nSize=" & $int(r.size.x) & "," & $int(r.size.y) & "\nCollapsed=0\n\n"
          # At 200 % Map would stand at 2200,1120: outside the main window of 1600 x 960.
          kept.add "[Window][map]\nPos=1100,560\nSize=300,200\nCollapsed=0\n\n"
          createDir(path.parentDir)
          writeFile(path, layoutDocument(Layout(name: name, imgui: kept)))
          f.apply Command(kind: ckLoadLayout, docPath: path)
          next(1)
      of 1:
        if f.matches(1):
          f.apply Command(kind: ckUiSize, uiSize: ui200)
          f.resetLayout()
          next(2)
      of 2:
        if f.scale == 2 and f.windowPlace("files").docked:
          f.apply Command(kind: ckLoadLayout, docPath: path)
          next(3)
      of 3:
        if f.matches(2):
          let map = f.windowPlace("map")
          let (corner, area) = (f.mainWindowRect.pos, f.workArea)
          let work = Rect(pos: vec2(corner.x + area.pos.x, corner.y + area.pos.y),
            size: area.size)
          doAssert not map.apart and map.rect.inside(work) and
            near(map.rect, Rect(pos: map.rect.pos, size: vec2(600, 400))),
            "Map, grown to 200 %, left the main window: " & $map.rect & " in " & $work
          f.apply Command(kind: ckUiSize, uiSize: ui100)
          f.resetLayout()
          next(4)
        doAssert not overdue(frames, 100, since), "the named layout did not scale to 200 %"
      of 4:
        if f.scale == 1 and f.windowPlace("files").docked:
          f.apply Command(kind: ckLoadLayout, docPath: path)
          next(5)
      of 5:
        if f.matches(1):
          next(6)
          f.stop()
      else: discard
      doAssert not overdue(frames, 100, since), "the named layout stopped at " & $stage
    discard makeDefaultProject(config)
    doAssert run(RunOptions(persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"), assetDirs: some(@[assets]),
      windowSize: (1600, 960), onFrame: checkScale)) == 0
    doAssert stage == 6, "the named layout sequence did not finish"

proc ownScales() =
  ## Each undocked window is kept with the scale of its own viewport. Xvfb has one screen at
  ## 100 %: until a layout is loaded, Dear ImGui is told 200 % for a window outside it.
  withFixtures fx:
    let config = fx.dir / "own-scale-config"
    let path = layoutPath(config, "Two screens")
    var stage, frames: int
    var since = getMonoTime()
    var outside = vec2(0, 0) # the size of Jobs
    var ownScale: proc (vp: ptr ImGuiViewport): cfloat {.cdecl.} = nil
    proc next(n: int) =
      (stage, frames, since) = (n, 0, getMonoTime())
    proc window(id: string): ptr ImGuiWindow = igFindWindowByName(("###" & id).cstring)
    proc scaleLines(f: FrameInfo; vp: ptr ImGuiViewport; scale: float32): seq[string] =
      ## The Scale lines of a layout written while `vp` has `scale`.
      let own = vp.DpiScale
      vp.DpiScale = scale
      for line in f.layoutText.splitLines:
        if line.startsWith("Scale="): result.add line
      vp.DpiScale = own
    proc load(f: FrameInfo; text: string) =
      createDir(path.parentDir)
      writeFile(path, layoutDocument(Layout(name: "Two screens", imgui: text)))
      f.apply Command(kind: ckLoadLayout, docPath: path)
    proc check(f: FrameInfo) =
      inc frames
      let corner = f.mainWindowRect.pos
      case stage
      of 0:
        if frames == 5:
          ownScale = igGetPlatformIO_Nil().Platform_GetWindowDpiScale
          igGetPlatformIO_Nil().Platform_GetWindowDpiScale =
            proc (vp: ptr ImGuiViewport): cfloat {.cdecl.} =
              if vp == igGetMainViewport(): 1 else: 2
          for (id, x) in [("files", 60'f32), ("jobs", 1000'f32)]:
            igDockContextProcessUndockWindow(igGetCurrentContext(), window(id), true)
            igSetWindowPos_WindowPtr(window(id), ImVec2_c(x: corner.x + x, y: corner.y + 80),
              ImGui_Cond_Always.cint)
            igSetWindowSize_WindowPtr(window(id), ImVec2_c(x: 320, y: 220),
              ImGui_Cond_Always.cint)
          next(1)
      of 1:
        let jobs = window("jobs").Viewport
        if frames > 5 and f.windowPlace("jobs").apart and not f.windowPlace("files").apart and
            jobs.internal_ImGuiViewport.DpiScale == 2:
          let lines = f.scaleLines(igGetMainViewport(), 1)
          doAssert "Scale=1.0,files" in lines and "Scale=2.0,jobs" in lines,
            "two screens were kept as " & $lines
          askClose(awJobs)
          next(2)
      of 2:
        if frames > 5 and window("jobs").Viewport == nil:
          let lines = f.scaleLines(igGetMainViewport(), 1)
          doAssert "Scale=2.0,jobs" in lines, "a closed window was kept as " & $lines
          outside = vec2(window("jobs").SizeFull.x, window("jobs").SizeFull.y)
          igGetPlatformIO_Nil().Platform_GetWindowDpiScale = ownScale
          f.load "[Window][newplot-9]\nPos=10,20\nSize=600,400\n\n" & f.layoutText.multiReplace(
            ("Hidden=jobs,", "Hidden="), ("Shortcuts=", "Scale=2.0,newplot-9\nShortcuts="))
          next(3)
      of 3:
        let jobs = f.windowPlace("jobs")
        if jobs.inSight and jobs.apart and near(jobs.rect,
            Rect(pos: jobs.rect.pos, size: vec2(outside.x / 2, outside.y / 2))):
          let lines = f.scaleLines(igGetMainViewport(), 1)
          doAssert "Scale=1.0,jobs" in lines, "a window brought to 100 % was kept as " & $lines
          # Its place of 5,10 is under the menu bar: the fit moves it down into the work area.
          let top = int(f.workArea.pos.y)
          doAssert "Scale=1.0,newplot-9" in lines and
            ("[Window][newplot-9]\nPos=5," & $top & "\nSize=300,200\n") in f.layoutText,
            "a window not opened since the load was kept as " & $lines & " below " & $top
          askClose(awFiles)
          next(4)
      of 4:
        if frames > 5: # Files, closed inside, gets the place of Jobs outside, and stays closed
          f.load f.layoutText.multiReplace(("[Window][files]", "[Window][jobs]"),
            ("[Window][jobs]", "[Window][files]"))
          next(5)
      of 5:
        if frames > 5:
          let lines = f.scaleLines(igGetMainViewport(), 2)
          doAssert "Scale=1.0,files" in lines,
            "a closed window was kept at the scale of where it was before: " & $lines
          var older = ""
          for line in f.layoutText.splitLines(keepEol = true):
            if not line.startsWith("Scale="): older.add line
          f.load older
          next(6)
      of 6:
        if frames > 5:
          let lines = f.scaleLines(igGetMainViewport(), 1)
          for line in lines:
            doAssert not line.endsWith(",files") and not line.endsWith(",newplot-9"),
              "a closed window of a layout without scales was kept as " & $lines
          next(7)
          f.stop()
      else: discard
      doAssert not overdue(frames, 100, since), "the windows' own scales stopped at " & $stage
    discard makeDefaultProject(config)
    doAssert run(RunOptions(persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      windowSize: (900, 600), onFrame: check)) == 0
    doAssert stage == 7, "the windows' own scales were not checked to the end"

proc main*() =
  scaledLayoutLoads()
  ownScales()

  withFixtures fx:
    let file = fx.surveySegy()
    let config = fx.dir / "config"
    let logs = fx.dir / "logs"
    let wanted = (1500, 900)
    const drag = 150'f32
    var arranged: (Rect, Rect) # the plot and the Headers window when the first run quit
    block firstRun:
      var stage = 0
      var wait = 0 # frames since the stage began, at `since`
      var since = getMonoTime()
      var at: Vec2
      var tableBefore: Rect
      proc onFrame(f: FrameInfo) =
        inc wait
        template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
        case stage
        of 0: # the file shown: click "density"
          if f.laidOut and wait > 3:
            doAssert f.mode == dmWiggle
            at = f.markOf("plot." & $syDensity).centre
            f.moveMouse(at)
            next 1
        of 1:
          if wait == 2: f.pressMouse(at, true)
          if wait == 3: f.pressMouse(at, false)
          if f.mode == dmDensity:
            f.chooseTheme("everforest-light")
            f.resizeWindow(wanted[0], wanted[1])
            next 2
          doAssert not overdue(wait, 60, since), "the click did not switch to density"
        of 2:
          if f.theme.mode == tmLight and f.windowSize == wanted and wait > 3:
            # The splitter: the gap between the plot window and the Headers window.
            let plot = f.markOf("seismic")
            tableBefore = f.markOf("headers")
            doAssert tableBefore.pos.x > plot.pos.x + plot.size.x, "the Headers window is not right"
            at = vec2(round((plot.pos.x + plot.size.x + tableBefore.pos.x) / 2),
              round(tableBefore.pos.y + tableBefore.size.y / 2))
            f.moveMouse(at)
            next 3
          doAssert not overdue(wait, 60, since), "no light theme, or no new size: " & $f.windowSize
        of 3: # drag it to the left, in steps, as a hand would
          if wait == 2: f.pressMouse(at, true)
          if wait in 3..8: f.moveMouse(vec2(at.x - drag * float32(wait - 2) / 6, at.y))
          if wait == 10: f.pressMouse(vec2(at.x - drag, at.y), false)
          if wait == 14:
            let table = f.markOf("headers")
            doAssert abs(table.size.x - (tableBefore.size.x + drag)) <= 2,
              "the drag did not widen the Headers window: " & $tableBefore & " -> " & $table
            arranged = (f.markOf("seismic"), table)
            f.stop()
            stage = 4
        else: discard
        doAssert stage > 0 or not overdue(wait, 400, since), "the file was not shown"
      doAssert run(RunOptions(persist: true, configDir: some(config),
        logDir: some(logs), openPaths: @[file], onFrame: onFrame)) == 0
      doAssert stage == 4, "the first run stopped at stage " & $stage
    let saved = readFile(config / SettingsFileName)
    doAssert "(theme \"everforest-light\")" in saved and "(mode density)" in saved, saved
    doAssert "(width 1500)" in saved and "(height 900)" in saved, saved
    # the arrangement is the open project's: the default project's
    doAssert fileExists(defaultLayoutIn(config)), "no layout saved"
    block secondRun:
      var stage = 0
      var wait = 0 # frames since the stage began, at `since`
      var since = getMonoTime()
      var at: Vec2
      var reset: Rect
      proc onFrame(f: FrameInfo) =
        inc wait
        template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
        case stage
        of 0:
          if wait == 3:
            doAssert f.theme.mode == tmLight, "the theme was not restored"
            doAssert f.windowSize == wanted, "the size was not restored: " & $f.windowSize
            doAssert near(f.markOf("seismic"), arranged[0]) and
              near(f.markOf("headers"), arranged[1]), "the windows are not where they were: " &
              $f.markOf("headers") & ", not " & $arranged[1]
            let recent = f.markOf("plot.recent 0")
            doAssert recent.size.x > 0, "no recent file on the start screen"
            at = recent.centre
            f.moveMouse(at)
          if wait == 5: f.pressMouse(at, true)
          if wait == 6:
            f.pressMouse(at, false)
            next 1
        of 1:
          if f.laidOut:
            doAssert f.core.sessions[0].path == file
            doAssert f.mode == dmDensity, "the plot did not start as density"
            # Save the arrangement under a name (as the "Save layout" popup does), then reset.
            f.apply Command(kind: ckLayout, arrangement: f.layoutText)
            f.apply Command(kind: ckSaveLayout, layoutName: "Mine")
            f.resetLayout()
            next 2
          doAssert not overdue(wait, 200, since), "the recent file did not open"
        of 2:
          if wait == 4:
            reset = f.markOf("headers")
            doAssert abs(reset.size.x - arranged[1].size.x) > 50,
              "the reset left the Headers window as it was: " & $reset
            doAssert f.core.layouts.len >= 1 and f.core.layouts[0].name == "Mine"
            f.apply Command(kind: ckLoadLayout, docPath: f.core.layouts[0].path)
            next 3
        of 3:
          if wait > 3 and near(f.markOf("headers"), arranged[1]):
            f.stop()
            stage = 4
          doAssert not overdue(wait, 100, since), "the loaded layout did not come back: " &
            $f.markOf("headers")
        else: discard
      doAssert run(RunOptions(persist: true, configDir: some(config),
        logDir: some(logs), onFrame: onFrame)) == 0
      doAssert stage == 4, "the second run stopped at stage " & $stage
    # Both runs are in this process, perhaps in one second: one log file or two.
    var logged = ""
    for kind, f in walkDir(logs):
      if f.extractFilename.startsWith(SessionLogPrefix): logged.add readFile(f)
    doAssert logged.count("Opened " & file.extractFilename) == 2, logged
    doAssert "Layout \"Mine\" loaded." in logged

when isMainModule:
  main()
