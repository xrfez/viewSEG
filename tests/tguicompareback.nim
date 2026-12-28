## The compare window, outside the main window at the quit, is there again at the next
## start; when its screen is gone, it is brought onto a screen that is there.
##
## Without restoring it, the window is absent on the first frame. Without naming
## `compare` in everyWindow, it stays off every screen.

import std/[assertions, options, os, strutils]
import viewSEG/core/[geometry, layouts, project, screens, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import screensNow
import imguin/cimgui
import utils/[defaultproj, fixtures]

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let layout = makeDefaultProject(config) / ProjectLayoutName
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    proc opts(hook: FrameHook): RunOptions =
      RunOptions(persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), assetDirs: some(@[assets]),
        userThemeDir: some(fx.dir / "no-user-themes"), windowSize: (1000, 800),
        onFrame: hook, maxFrames: 500)
    var stage = 0
    var original: Rect
    proc arrange(f: FrameInfo) =
      case stage
      of 0:
        if f.core.inProject:
          f.apply Command(kind: ckCompareWindow, compareOpen: true)
          f.apply Command(kind: ckCompareDisplay, compareShow: CompareOptions(difference: true))
          inc stage
      of 1:
        if f.windowPlace("compare").shown:
          let main = f.mainWindowRect.pos
          igSetWindowPos_Str("###compare", ImVec2_c(x: main.x + 1100, y: main.y + 60), 0)
          igSetWindowSize_Str("###compare", ImVec2_c(x: 520, y: 640), 0)
          inc stage
      else:
        inc stage
        if stage == 12:
          let w = f.windowPlace("compare")
          doAssert w.shown and w.apart, "Compare did not leave the main window"
          original = w.rect
          f.stop()
    doAssert run(opts(arrange)) == 0 and stage == 12, "Compare was not placed"

    var restored = false
    proc reopen(f: FrameInfo) =
      let w = f.windowPlace("compare")
      if f.index == 1:
        doAssert w.shown, "Compare is absent on the first frame"
      elif f.index == 20:
        doAssert w.shown and w.apart and f.core.compareOptions.difference
        doAssert w.rect == original, $w.rect & " was " & $original
        restored = true
        f.stop()
    doAssert run(opts(reopen)) == 0 and restored

    # Its screen is gone at the next start: the kept place is off every screen.
    var moved = 0
    const Entry = "\\5BWindow\\5D\\5Bcompare\\5D\nViewportPos="
    var text = readFile(layout)
    let at = text.find(Entry)
    doAssert at >= 0, text
    let value = at + Entry.len
    text[value ..< text.find('\n', value)] = "9000,60"
    writeFile(layout, text)

    var back = false
    proc stranded(f: FrameInfo) =
      if f.index == 40:
        let w = f.windowPlace("compare")
        let (screens, _) = screensNow()
        doAssert screens.len > 0 and w.shown
        doAssert w.rect.reachable(screens), "Compare stayed off every screen: " & $w.rect
        back = true
        f.stop()
    doAssert run(opts(stranded)) == 0 and back

when isMainModule: main()
