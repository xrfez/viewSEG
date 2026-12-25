## The helpers that drive the menus as a mouse does (`support/viewmenu`, `utils/menunav`).
##
## `viewItem` gives a submenu's item once it is drawn where it was at the poll before (a new
## popup is hidden and not yet placed in its first frame: a click there lands beside it and
## closes the menu), and clicks View again when nothing followed a click. `chooseProjectItem`
## adds no click while earlier input waits for the window: a second click on Project closes
## the menu the first one opened.
##
## Seen to fail: with the item given at its first poll, "the item was given before it was
## placed"; with View clicked once only, "View was not clicked again"; with the time left out
## of that, "View was clicked again at once"; with `chooseProjectItem` clicking while input
## waits, "the Project menu closed before its item was clicked"; with every second press on View
## swallowed by `viewItem`, "View took 2 clicks".

import support/viewmenu
import std/[assertions, monotimes, options, os, times]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[fixtures, menunav, waiting]

type FakeFrame = ref object
  item: Rect ## where the item is drawn; empty while it is not
  presses: int
  row: bool  ## the submenu's row is drawn

func markOf(f: FakeFrame; name: string): Rect =
  case name
  of "menu.View": result = Rect(size: vec2(40, 20))
  of "menu-submenu.Grids": result = if f.row: Rect(size: vec2(80, 20)) else: Rect()
  else: result = f.item

proc moveMouse(f: FakeFrame; at: Vec2) = discard

proc pressMouse(f: FakeFrame; at: Vec2; down: bool) =
  if down: inc f.presses

func centre(r: Rect): Vec2 =
  vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc main*() =
  block placed:
    let f = FakeFrame(row: true)
    var opening = ViewOpening()
    doAssert f.viewItem(opening, "Grids", "item").size.x == 0
    f.item = Rect(pos: vec2(300, 50), size: vec2(90, 20)) # its first frame, not yet placed
    doAssert f.viewItem(opening, "Grids", "item").size.x == 0,
      "the item was given before it was placed"
    f.item = Rect(pos: vec2(360, 50), size: vec2(160, 20))
    doAssert f.viewItem(opening, "Grids", "item").size.x == 0,
      "the item was given before it was placed"
    doAssert f.viewItem(opening, "Grids", "item") == f.item, "a placed item was not given"

  block lostClick:
    let f = FakeFrame()
    var opening = ViewOpening()
    let began = getMonoTime()
    for n in 1..100: discard f.viewItem(opening, "Grids", "item")
    if getMonoTime() - began < initDuration(milliseconds = 900):
      doAssert f.presses == 1, "View was clicked again at once"
    sleep 1100
    for n in 1..100: discard f.viewItem(opening, "Grids", "item")
    doAssert f.presses >= 2, "View was not clicked again"

  withFixtures fx:
    block oneClick: # in a window that answers, one click opens View
      var opening = ViewOpening()
      var done = false
      var since = getMonoTime()
      let code = run(RunOptions(persist: false, logDir: some(fx.dir / "logs"),
        windowSize: (1600, 1000), theme: forceDark,
        userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
        onFrame: proc (f: FrameInfo) =
        if f.index > 8:
          done = f.viewItem(opening, "Grids", "menu.window.rules").size.x > 0
        if done or overdue(f.index, 400, since): f.stop()))
      doAssert code == 0, "run() exit code " & $code
      doAssert done, "the View menu never opened"
      doAssert opening.clicks == 1, "View took " & $opening.clicks & " clicks"

    # Clicks on the status bar hold the queue for some frames, as a slow window does.
    var stage = 0
    var frames = 0
    var opened = false
    var problem = ""
    var since = getMonoTime()
    let code = run(RunOptions(persist: false, logDir: some(fx.dir / "logs"),
      windowSize: (1600, 1000), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: proc (f: FrameInfo) =
      case stage
      of 0:
        if f.markOf("menu.Project").size.x > 0 and f.index mod 8 == 0 and f.index > 8:
          let bar = f.markOf("statusbar")
          doAssert bar.size.x > 0
          for n in 1..5: f.click(bar.centre)
          f.click(f.markOf("menu.Project").centre)
          stage = 1
      of 1:
        let shown = f.markOf("menu.Survey").size.x > 0 or
          f.markOf("menu-submenu.Survey").size.x > 0
        if f.chooseProjectItem("Survey", "Import survey...", frames): stage = 2
        elif shown: opened = true
        elif opened: problem = "the Project menu closed before its item was clicked"
      else: discard
      if stage == 2 or problem.len > 0 or overdue(f.index, 400, since):
        if stage != 2 and problem.len == 0: problem = "the item was never clicked"
        f.stop()))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
  echo "tguimenuclicks: a placed item, a lost click, a waiting queue"

when isMainModule: main()
