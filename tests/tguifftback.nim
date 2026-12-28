## Without restoring the project's FFT windows, the first frame lacks FFT 2.

import std/[assertions, options, os]
import imguin/cimgui
import viewSEG/core/[geometry, screens, state]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures]

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    let path = fx.manyTracesSegy(48, 256)
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    proc opts(hook: FrameHook; reset = false): RunOptions =
      RunOptions(persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), assetDirs: some(@[assets]),
        userThemeDir: some(fx.dir / "no-user-themes"), windowSize: (1400, 900),
        onFrame: hook, resetWindows: reset, maxFrames: 500)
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
          f.apply Command(kind: ckSpectrum, spectrumTraces: @[0])
          f.apply Command(kind: ckSpectrum, spectrumTraces: @[11, 12, 13])
          f.apply Command(kind: ckSpectrumDisplay, spectrum: 2, frozen: true)
          inc stage
      of 2:
        if f.windowPlace("fft-2").shown:
          let main = f.mainWindowRect.pos
          let pos = vec2(main.x + 215, main.y + 180)
          igSetWindowPos_Str("###fft-2", ImVec2_c(x: pos.x, y: pos.y), 0)
          igSetWindowSize_Str("###fft-2", ImVec2_c(x: 650, y: 480), 0)
          inc stage
      of 3:
        let w = f.windowPlace("fft-2")
        doAssert w.shown and not w.apart and w.rect.inside(f.mainWindowRect)
        original = Rect(pos: vec2(w.rect.pos.x - f.mainWindowRect.pos.x,
          w.rect.pos.y - f.mainWindowRect.pos.y), size: w.rect.size)
        doAssert original.size == vec2(650, 480)
        inc stage
        f.stop()
      else: discard
    doAssert run(opts(arrange)) == 0 and stage == 4, "the FFT was not placed"

    var cameBack = false
    proc reopen(f: FrameInfo) =
      let w = f.windowPlace("fft-2")
      doAssert f.windowPlace("fft-1").shown and w.shown, "FFT 2 is absent on the first frame"
      doAssert not w.apart and w.rect.inside(f.mainWindowRect)
      doAssert abs(w.rect.pos.x - f.mainWindowRect.pos.x - original.pos.x) <= 1
      doAssert abs(w.rect.pos.y - f.mainWindowRect.pos.y - original.pos.y) <= 1
      doAssert w.rect.size == original.size
      doAssert f.core.sessions.len == 0
      cameBack = true
      f.stop()
    doAssert run(opts(reopen)) == 0 and cameBack

    var didReset = false
    proc reset(f: FrameInfo) =
      doAssert f.core.spectra.len == 1, "reset restored the FFT windows"
      didReset = true
      f.stop()
    doAssert run(opts(reset, true)) == 0 and didReset

when isMainModule: main()
