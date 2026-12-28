## Scale selection uses longer sides and a stable ratio per connector.
## Without the precedence, matching and settling checks, the table below fails.

import std/assertions
when defined(linux):
  import std/[importutils, math, monotimes, times]
  import viewSEG/platform/waylandscreens {.all.}
  import viewSEG/ui/imgui/dpi {.all.}

  proc check() =
    privateAccess(LogicalOutput)
    block optIn:
      doAssert followsDesktop("x11", "wayland-0", false), "Xwayland did not use desktop scale"
      doAssert not followsDesktop("x11", "", false), "plain X11 used desktop scale"
      doAssert not followsDesktop("x11", "wayland-0", true), "explicit SDL override was ignored"
      for driver in ["wayland", "windows", "cocoa"]:
        doAssert not followsDesktop(driver, "wayland-0", false), driver & " used desktop scale"

    let start = getMonoTime()
    block sources:
      let twice = scaleSample(ScaleSample(), 2560, 1280, start, initial = true)
      let once = scaleSample(ScaleSample(), 1280, 1280, start, initial = true)
      doAssert effectiveScale(twice, 1, 0) == 2, "SDL 1 hid desktop scale 2"
      doAssert effectiveScale(twice, 1.25, 1) == 1.25, "Xft scale was overridden"
      doAssert effectiveScale(once, 2, 2) == 1, "GDK scale stuck at login value"
      doAssert effectiveScale(once, 1, 0) == 1, "desktop-scaled X11 was scaled again"
      doAssert effectiveScale(ScaleSample(), 2, 2) == 2, "missing output changed SDL's scale"

    block rounded:
      for pixels in [1280, 1366, 1440, 1600, 1920, 2048, 2560, 3440, 3840]:
        for expected in [1'f32, 1.25'f32, 1.5'f32, 1.6'f32, 2'f32]:
          let points = pixels.float / expected.float
          for n in [floor(points), round(points), ceil(points)]:
            let sample = scaleSample(ScaleSample(), pixels, int(n), start, initial = true)
            doAssert effectiveScale(sample, 1, 0) == expected, "ratio was not rounded to 1/120"

    block matching:
      let a = LogicalOutput(name: "DP-1", size: (1600, 900))
      let b = LogicalOutput(name: "DP-2", size: (720, 1280))
      doAssert logicalSide(connector("DP-1 27\""), 2, [b, a]) == 1600,
        "the screen did not match its connector name"
      doAssert logicalSide("DP-2", 2, [a, b]) == 1280, "portrait screen used its shorter side"
      doAssert logicalSide("screen", 1, [a]) == 1600, "the only pair did not match"
      doAssert logicalSide("screen", 2, [a]) == 0, "guessed between two X11 screens"
      doAssert logicalSide("screen", 1, [a, b]) == 0, "guessed between two Wayland outputs"
      doAssert logicalSide("", 2, [LogicalOutput(size: (1280, 720))]) == 0,
        "matched two missing connector names"

    block twoScreens:
      let a = LogicalOutput(name: "DP-1", size: (1600, 900))
      let b = LogicalOutput(name: "DP-2", size: (720, 1280))
      let left = scaleSample(ScaleSample(), 2560, logicalSide("DP-1", 2, [b, a]),
        start, initial = true)
      let right = scaleSample(ScaleSample(), 1920, logicalSide("DP-2", 2, [b, a]),
        start, initial = true)
      doAssert effectiveScale(left, 1, 0) == 1.6'f32 and effectiveScale(right, 1, 0) == 1.5'f32,
        "two screens did not keep distinct scales"
      let gone = scaleSample(right, 1920, logicalSide("DP-2", 2, [a]), start)
      let back = scaleSample(gone, 1920, logicalSide("DP-2", 2, [a, b]), start)
      doAssert effectiveScale(gone, 1, 0) == 1.5 and effectiveScale(back, 1, 0) == 1.5,
        "turning the second screen off and on changed its scale"

    block settling:
      let twice = scaleSample(ScaleSample(), 2560, 1280, start, initial = true)
      let spurious = scaleSample(twice, 2560, 640, start)
      doAssert effectiveScale(spurious, 1, 0) == 2, "transient ratio applied immediately"
      let vanish = scaleSample(spurious, 2560, 0, start + initDuration(milliseconds = 100))
      doAssert effectiveScale(vanish, 1, 0) == 2, "missing output forgot its accepted scale"
      let reappear = scaleSample(vanish, 2560, 640, start + initDuration(milliseconds = 300))
      doAssert effectiveScale(reappear, 1, 0) == 2, "missing time counted toward stability"
      let once = scaleSample(reappear, 2560, 2560, start + initDuration(milliseconds = 400))
      let early = scaleSample(once, 2560, 2560, start + initDuration(milliseconds = 649))
      doAssert effectiveScale(early, 1, 0) == 2, "a scale was accepted before 250 ms"
      let ready = scaleSample(early, 2560, 2560, start + initDuration(milliseconds = 650))
      doAssert effectiveScale(ready, 1, 0) == 1, "a stable scale was not accepted at 250 ms"
      let back = scaleSample(ready, 2560, 1280, start + initDuration(milliseconds = 651))
      let restored = scaleSample(back, 2560, 1280, start + initDuration(milliseconds = 901))
      doAssert effectiveScale(restored, 1, 0) == 2, "the original scale did not come back"

proc main*() =
  when defined(linux):
    check()

when isMainModule:
  main()
