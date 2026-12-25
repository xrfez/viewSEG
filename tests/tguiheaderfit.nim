## Every value of a header table is in sight when the table is first shown.
##
## A value ends at its column's right edge. The SEG-D sample format's words ("8058 (32-bit
## IEEE float, ...") are wider than the Headers window beside the description: a column as
## wide as they are puts every short value out of view, where no click reaches it. The
## column takes the room there is, also when the pane is made wider, and one the user widens
## stays as wide.
##
## Seen to fail: with `fitValues` not called, or the fit Dear ImGui still has to do left in
## place, "a short value is drawn outside the Headers window"; with the padding or the
## border's room left out, "a widened column was fitted again" (its border lies under the
## scrollbar), as with the column fitted on every frame; with a cut column left as it was,
## "a cut column did not follow the pane".

import std/[assertions, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[fixtures, waiting]

const
  Table = "headers.general"
  Value = Table & " gh1.additionalGhBlocks 0"
  Grip = Table & " resize first value"

func centre(r: Rect): Vec2 =
  vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

func right(r: Rect): float32 = r.pos.x + r.size.x

proc columnWidth(f: FrameInfo): float32 =
  ## The value column's, from the start of the value it cuts (a drag also scrolls the table).
  f.markOf(Grip).centre.x - f.markOf(Table & " gh1.formatCode 0").pos.x

proc drag(f: FrameInfo; wait: int; a, b: Vec2) =
  ## Drags from `a` to `b` over the first frames of a step.
  case wait
  of 1: f.moveMouse(a)
  of 4: f.pressMouse(a, true)
  of 7: f.moveMouse(vec2((a.x + b.x) / 2, b.y))
  of 10: f.moveMouse(b)
  of 13: f.pressMouse(b, false)
  else: discard

proc main*() =
  withFixtures fx:
    let file = fx.twoSetSegd()
    var stage, wait = 0
    var problem = ""
    var grip: Vec2
    var pane: Rect
    var width: float32
    var since = getMonoTime()
    proc next(to: int) = (stage, wait, since) = (to, 0, getMonoTime())

    let code = run(RunOptions(persist: false, logDir: some(fx.dir / "logs"), openPaths: @[file],
      windowSize: (1600, 1000), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: proc (f: FrameInfo) =
        if f.index == 0: f.keepInMainWindow
        inc wait
        case stage
        of 0:
          if f.markOf(Value).size.x > 0: next 1
          elif f.markOf("headers.tab file").size.x > 0 and not f.inputWaiting and wait mod 20 == 0:
            let at = f.markOf("headers.tab file").centre
            f.moveMouse(at)
            f.pressMouse(at, true)
            f.pressMouse(at, false)
        of 1:
          if wait == 2: # (the first frame has no widths yet)
            let window = f.windowPlace("headers").rect
            var values = 0
            for name in f.markNames(Table & " gh"):
              # (a value wider than its column is cut there: its rectangle is the text's)
              if name.endsWith(" 0") and f.markOf(name).size.x < 100:
                inc values
                if f.markOf(name).right > window.right:
                  problem = "a short value is drawn outside the Headers window: " & name & " " &
                    $f.markOf(name) & " window " & $window
            if values < 3: problem = "too few short values are drawn: " & $values
            grip = f.markOf(Grip).centre
            pane = f.windowPlace("headers").rect
            width = f.columnWidth
            next 2
        of 2: # the user drags the pane's left edge: the cut column gets the room
          let edge = vec2(pane.pos.x - 2, pane.pos.y + pane.size.y / 2)
          f.drag(wait, edge, vec2(edge.x - 80, edge.y))
          if wait > 20 and not f.inputWaiting:
            let wider = f.windowPlace("headers").rect.size.x - pane.size.x
            if wider < 40: problem = "the pane was not made wider: " & $wider
            elif f.columnWidth < width + 20:
              problem = "a cut column did not follow the pane: " & $f.columnWidth & " was " & $width
            width = f.columnWidth
            next 3
        of 3: # and then the column's own edge
          f.drag(wait, grip, vec2(grip.x + 60, grip.y))
          if wait > 30 and not f.inputWaiting:
            if f.columnWidth < width + 20:
              problem = "a widened column was fitted again: " & $f.columnWidth & " was " & $width
            next 4
        else: discard
        if problem.len == 0 and overdue(wait, 400, since): problem = "stopped at " & $stage
        if stage == 4 or problem.len > 0: f.stop()))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
  echo "tguiheaderfit: every value in sight, a resized column kept"

when isMainModule: main()
