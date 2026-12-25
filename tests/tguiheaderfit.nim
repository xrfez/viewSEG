## Every value of a new header table is in sight, and a width set stays.
##
## A value ends at its column's right edge. The SEG-D sample format's words ("8058 (32-bit
## IEEE float, ...") are wider than the Headers window beside the description: a column as
## wide as they are puts every short value out of view, where no click reaches it. A new
## table's value column takes the room there is, in a narrow pane too. After that nothing
## narrows or widens it: not the pane's width, not a start. "Size all columns to fit" in the
## header's menu fits it to its longest value, past the room.
##
## Seen to fail: with the column cut again at each change of the pane's width, "the column
## changed with the pane" (and, that check left out, "the saved width was not kept"); with the
## cut column left to Dear ImGui's fit, "a short value is drawn outside the Headers window";
## with `AutoFitQueue` or `CannotSkipItemsQueue` not asked, "the menu's fit was capped"; with
## a floor of 8 em, in the narrowest pane "a short value is drawn outside".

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

func shortOutside(f: FrameInfo): string =
  ## What is wrong with the short values' places; empty when all are in sight.
  let window = f.windowPlace("headers").rect
  var values = 0
  result = ""
  for name in f.markNames(Table & " gh"):
    # (a value wider than its column is cut there: its rectangle is the text's)
    if name.endsWith(" 0") and f.markOf(name).size.x < 100:
      inc values
      if f.markOf(name).right > window.right:
        result = "a short value is drawn outside the Headers window: " & name & " " &
          $f.markOf(name) & " window " & $window
  if values < 3: result = "too few short values are drawn: " & $values

proc openFileTab(f: FrameInfo; wait: int) =
  if f.markOf("headers.tab file").size.x > 0 and not f.inputWaiting and wait mod 20 == 0:
    let at = f.markOf("headers.tab file").centre
    f.moveMouse(at)
    f.pressMouse(at, true)
    f.pressMouse(at, false)

proc narrowRun(fx: auto; file: string; paneWidth: float32) =
  ## A new table in a pane made `paneWidth` wide before it is first shown; then the
  ## header menu's "Size all columns to fit".
  var stage, wait = 0
  var problem = ""
  var width: float32
  var grip: Vec2
  var pane: Rect
  var since = getMonoTime()
  proc next(to: int) = (stage, wait, since) = (to, 0, getMonoTime())

  let code = run(RunOptions(persist: false, logDir: some(fx.dir / "logs"), openPaths: @[file],
    windowSize: (1600, 1000), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
    indexCacheDir: some(fx.dir / "cache"), onFrame: proc (f: FrameInfo) =
    if f.index == 0: f.keepInMainWindow
    inc wait
    case stage
    of 0:
      if f.markOf("headers.tab file").size.x > 0 and wait > 10:
        pane = f.windowPlace("headers").rect
        next 1
    of 1:
      let edge = vec2(pane.pos.x - 2, pane.pos.y + pane.size.y / 2)
      f.drag(wait, edge, vec2(edge.x + pane.size.x - paneWidth, edge.y))
      if wait > 20 and not f.inputWaiting:
        let got = f.windowPlace("headers").rect.size.x
        if abs(got - paneWidth) > 8: problem = "the pane was not made narrow: " & $got
        next 2
    of 2:
      if f.markOf(Value).size.x > 0: next 3
      else: f.openFileTab(wait)
    of 3:
      if wait == 10:
        problem = f.shortOutside
        width = f.columnWidth
        grip = f.markOf(Grip).centre
        next 4
    of 4: # the header's own menu, and its second line
      let header = vec2(grip.x - 20, grip.y)
      let line = vec2(header.x + 40, header.y + 39)
      case wait
      of 1: f.moveMouse(header)
      of 4: f.pressMouse(header, true, 3)
      of 6: f.pressMouse(header, false, 3)
      of 12: f.moveMouse(line)
      of 15: f.pressMouse(line, true)
      of 17: f.pressMouse(line, false)
      else: discard
      if wait == 30:
        if f.columnWidth < width + 100:
          problem = "the menu's fit was capped: " & $f.columnWidth & " was " & $width
        next 5
    else: discard
    if problem.len == 0 and overdue(wait, 400, since): problem = "stopped at " & $stage
    if stage == 5 or problem.len > 0: f.stop()))
  doAssert code == 0, "run() exit code " & $code
  doAssert problem.len == 0, "pane " & $paneWidth & ": " & problem

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "config")
    let file = fx.twoSetSegd()
    var stage, wait = 0
    var problem = ""
    var grip: Vec2
    var pane: Rect
    var width: float32
    var since = getMonoTime()
    proc next(to: int) = (stage, wait, since) = (to, 0, getMonoTime())
    let options = RunOptions(persist: true, configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), openPaths: @[file], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"))

    proc resizePane(f: FrameInfo; by: float32; to: int) =
      ## Drags the pane's left edge `by` pixels to the left; the column must not change.
      let edge = vec2(pane.pos.x - 2, pane.pos.y + pane.size.y / 2)
      f.drag(wait, edge, vec2(edge.x - by, edge.y))
      if wait > 20 and not f.inputWaiting:
        let got = f.windowPlace("headers").rect
        if abs(got.size.x - pane.size.x) < 40:
          problem = "the pane's width was not changed: " & $got.size.x
        elif abs(f.columnWidth - width) > 1:
          problem = "the column changed with the pane: " & $f.columnWidth & " was " & $width
        pane = got
        next to

    var first = options
    first.onFrame = proc (f: FrameInfo) =
      if f.index == 0: f.keepInMainWindow
      inc wait
      case stage
      of 0:
        if f.markOf(Value).size.x > 0: next 1
        else: f.openFileTab(wait)
      of 1:
        if wait == 10: # (the new table's columns are fitted by then)
          problem = f.shortOutside
          grip = f.markOf(Grip).centre
          pane = f.windowPlace("headers").rect
          width = f.columnWidth
          next 2
      of 2: f.resizePane(80, 3)
      of 3: # the column's own edge, past the room the pane has once narrow again
        if wait == 1: grip = f.markOf(Grip).centre
        f.drag(wait, grip, vec2(grip.x + 60, grip.y))
        if wait > 30 and not f.inputWaiting:
          if f.columnWidth < width + 40:
            problem = "the column was not widened by hand: " & $f.columnWidth & " was " & $width
          width = f.columnWidth
          next 4
      of 4: f.resizePane(-80, 5)
      else: discard
      if problem.len == 0 and overdue(wait, 400, since): problem = "stopped at " & $stage
      if stage == 5 or problem.len > 0: f.stop()
    var code = run(first)
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem

    (stage, wait, since) = (0, 0, getMonoTime())
    var second = options
    second.onFrame = proc (f: FrameInfo) =
      inc wait
      case stage
      of 0:
        if f.markOf(Value).size.x > 0: next 1
        else: f.openFileTab(wait)
      of 1:
        if wait == 10:
          if abs(f.columnWidth - width) > 1:
            problem = "the saved width was not kept: " & $f.columnWidth & " was " & $width
          next 2
      else: discard
      if problem.len == 0 and overdue(wait, 400, since): problem = "stopped at " & $stage
      if stage == 2 or problem.len > 0: f.stop()
    code = run(second)
    doAssert code == 0, "second run() exit code " & $code
    doAssert problem.len == 0, problem

    narrowRun(fx, file, 320)
    narrowRun(fx, file, 250)
  echo "tguiheaderfit: a new table's values in sight, a set width kept"

when isMainModule: main()
