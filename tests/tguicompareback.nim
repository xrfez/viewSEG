## The compare window, outside the main window at the quit, is there again at the next
## start; when its screen is gone, it is brought onto a screen that is there.
##
## Without restoring it, the window is absent on the first frame. Without naming
## `compare` in everyWindow, it stays off every screen.
## Without the empty picture's saved bounds, the From box opens with 0.0.
## With a numeric format for an unset bound, its box opens with nan.
## Without the empty text read as "not set", "the emptied To box kept 175.0".

import std/[assertions, math, options, os, strutils]
import viewSEG/core/[geometry, layouts, project, screens, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import screensNow
import imguin/cimgui
import utils/[defaultproj, fixtures]

proc click(f: FrameInfo; mark: string) =
  let r = f.markOf(mark)
  doAssert r.size.x > 0, mark & " is missing"
  let at = vec2(r.pos.x + 12, r.pos.y + r.size.y / 2)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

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
          f.apply Command(kind: ckCompareDisplay, compareShow: CompareOptions(difference: true,
            fromMs: 20.04, toMs: 200.04, shiftMs: 8.04))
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

    const boxes = ["compare.from", "compare.to", "compare.shiftMs"]
    const labels = ["From ms##compare.from", "To ms##compare.to", "ms##compare.shift"]
    const shown = ["20.0", "200.0", "8.0", "", ""]
    var checked, inputStep, revision, emptying, waited: int
    var restored, edited: bool
    proc reopen(f: FrameInfo) =
      let w = f.windowPlace("compare")
      if f.index == 1:
        doAssert w.shown, "Compare is absent on the first frame"
      if not restored and f.index >= 20 and f.core.comparePicture.note.len > 0:
        doAssert w.shown and w.apart and f.core.compareOptions.difference
        doAssert w.rect == original, $w.rect & " was " & $original
        restored = true
        revision = f.core.compareRevision
      if restored and checked < shown.len and not f.inputWaiting:
        let box = if checked < boxes.len: checked else: checked - boxes.len
        let win = igFindWindowByName("###compare")
        doAssert win != nil
        let id = win.ImGuiWindow_GetID_Str(labels[box].cstring, nil)
        let input = igGetInputTextState(id)
        case inputStep
        of 0:
          if checked < boxes.len or f.core.compareRevision > revision:
            f.click(boxes[box])
            inc inputStep
        of 1:
          if igGetActiveID() == id:
            doAssert input != nil
            let actual = $input.TextA.Data
            doAssert actual == shown[checked], boxes[box] & " showed " & actual
            let o = f.core.compareOptions
            if checked < boxes.len:
              doAssert o.fromMs == 20.04 and o.toMs == 200.04 and o.shiftMs == 8.04
            else:
              doAssert o.fromMs.isNaN and o.toMs.isNaN and o.shiftMs == 8.04
            if checked == shown.high:
              f.typeText("175")
            f.pressKey(skEnter, true)
            f.pressKey(skEnter, false)
            inc inputStep
        else:
          if igGetActiveID() != id:
            let o = f.core.compareOptions
            if checked < boxes.len:
              doAssert o.fromMs == 20.04 and o.toMs == 200.04 and o.shiftMs == 8.04,
                "Enter changed a saved time"
              doAssert f.core.compareRevision == revision, "Enter requested a new picture"
            elif checked < shown.high:
              doAssert o.fromMs.isNaN and o.toMs.isNaN, "Enter changed an empty bound"
            inc checked
            inputStep = 0
            if checked == boxes.len:
              f.click("compare.whole")
      # The To box, emptied, is not set again: blank, and the other times stay.
      if checked == shown.len and not f.inputWaiting:
        let o = f.core.compareOptions
        let toBox = igFindWindowByName("###compare").ImGuiWindow_GetID_Str(labels[1].cstring, nil)
        case emptying
        of 0:
          if f.core.comparePicture.usedToMs == 175:
            doAssert o.toMs == 175 and o.fromMs.isNaN and o.shiftMs == 8.04
            f.click(boxes[1])
            inc emptying
        of 1:
          if igGetActiveID() == toBox:
            f.pressKey(skBackspace, true)
            f.pressKey(skBackspace, false)
            inc emptying
        else:
          inc waited
          doAssert waited < 60, "the emptied To box kept " & $o.toMs
          if f.core.comparePicture.usedToMs.isNaN:
            doAssert o.toMs.isNaN and o.fromMs.isNaN and o.shiftMs == 8.04
            doAssert $igGetInputTextState(toBox).TextA.Data == ""
            edited = true
            f.stop()
    doAssert run(opts(reopen)) == 0 and edited, "Compare input step " & $checked &
      " / " & $inputStep & " / " & $emptying & " did not finish"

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
