## Without restoring analysis plots, their windows are absent on the first project frame.
## Without naming newplot-N in everyWindow, the restored f-k cannot be brought back on-screen.

import std/[assertions, options, os]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, screens, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import screensNow
import utils/[defaultproj, fixtures]

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    let path = fx.manyTracesSegy(48, 512)
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    let spectrum = AnalysisParams(windowMs: 256)
    let fk = AnalysisParams(fkFromMs: 50, fkToMs: 150)
    proc opts(hook: FrameHook): RunOptions =
      RunOptions(persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), assetDirs: some(@[assets]),
        userThemeDir: some(fx.dir / "no-user-themes"), windowSize: (1400, 900),
        onFrame: hook, maxFrames: 500)
    var stage = 0
    var original: Rect
    proc arrange(f: FrameInfo) =
      case stage
      of 0:
        if f.core.inProject:
          f.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
          inc stage
      of 1:
        if f.core.panel(MainPanel).laidOut and f.core.sessions.len == 1:
          f.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0],
            plotParams: spectrum)
          f.apply Command(kind: ckOpenPlot, plotView: avFk, plotTraces: @[0, 1, 2, 3],
            plotParams: fk)
          f.apply Command(kind: ckPlotDisplay, plot: 2, plotParams: fk, plotFrozen: true)
          inc stage
      of 2:
        if f.windowPlace("newplot-2").shown:
          let main = f.mainWindowRect.pos
          igSetWindowPos_Str("###newplot-2", ImVec2_c(x: main.x + 225, y: main.y + 190), 0)
          igSetWindowSize_Str("###newplot-2", ImVec2_c(x: 630, y: 460), 0)
          inc stage
      of 3:
        let w = f.windowPlace("newplot-2")
        doAssert w.shown and w.rect.inside(f.mainWindowRect)
        original = Rect(pos: vec2(w.rect.pos.x - f.mainWindowRect.pos.x,
          w.rect.pos.y - f.mainWindowRect.pos.y), size: w.rect.size)
        doAssert original.size == vec2(630, 460)
        inc stage
        f.stop()
      else: discard
    doAssert run(opts(arrange)) == 0 and stage == 4, "the frozen f-k was not placed"

    var restored = false
    proc reopen(f: FrameInfo) =
      let w = f.windowPlace("newplot-2")
      case f.index
      of 1:
        doAssert f.windowPlace("newplot-1").shown and w.shown,
          "the spectrogram and frozen f-k are absent on the first frame"
        doAssert w.rect.inside(f.mainWindowRect)
        doAssert abs(w.rect.pos.x - f.mainWindowRect.pos.x - original.pos.x) <= 1
        doAssert abs(w.rect.pos.y - f.mainWindowRect.pos.y - original.pos.y) <= 1
        doAssert w.rect.size == original.size
        doAssert f.core.sessions.len == 0 and f.core.plots[0].params.windowMs == 256 and
          f.core.plots[1].frozen and f.core.plots[1].params.fkFromMs == 50
      of 40:
        let (screens, _) = screensNow()
        doAssert screens.len > 0
        let r = screens[0]
        doAssert f.moveFloatingWindow("f-k", r.pos.x + r.size.x + 2000, r.pos.y + 40),
          "no restored f-k window"
      of 50:
        let (screens, _) = screensNow()
        doAssert not w.rect.reachable(screens), "the test did not move the f-k away"
        var event: SDL_Event
        event.display = struct_SDL_DisplayEvent(type_field: SDL_EVENT_DISPLAY_REMOVED, displayID: 1)
        doAssert SDL_PushEvent(addr event)
      of 75:
        let (screens, _) = screensNow()
        doAssert w.rect.reachable(screens), "the restored f-k stayed off-screen"
        restored = true
        f.stop()
      else: discard
    doAssert run(opts(reopen)) == 0 and restored

when isMainModule: main()
