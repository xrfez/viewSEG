## Without Files selection the View tick left the toolbar button dark.
## Ignoring a click on the lit icon left Files ticked.
## The View and Window menus in the running frontend, headless, driven by real clicks
## on the menu bar (SDL mouse events), with the settings and layouts in a
## folder of the test's own:
##
## - a scrambled layout (the Files window dragged out past the screen's
##   right edge, the map out of the main window beside it, Jobs floating
##   inside the main window, Records and Messages hidden, and the Headers
##   window left on a screen that is not there) is arranged as loading a
##   layout does: the window off every screen is brought onto the main
##   window's screen at once, with a warning that names it; the others stay
##   as the layout says;
## - Window > Reset the windows: every window shown, docked in the main
##   window's dockspace, none outside the main window; Aux, Missing traces,
##   Trace quality, Vibrator QC and Output stay closed until asked;
## - each window's entry: a click on one in sight hides it, on one hidden
##   shows it in front, on one behind another tab brings it forward; the
##   Seismic window is never hidden; the layout text says which are hidden;
## - Window > Bring all windows onto this screen, with the main window
##   hanging off the screen's left edge and two windows outside it: the
##   main window and every window outside it lie wholly on the screen;
## - the shortcut, Ctrl+Shift+R, resets the windows as the menu does;
## - a second run starts with the window hidden at the first run's exit
##   hidden, and its entry shows it.
##
## Under Xvfb there is one screen and no window manager: what this covers
## of monitors is a window outside the main window (a window of the
## desktop's of its own), one past an edge and one at a place no screen has.
## A second monitor, one unplugged while the program runs, a window manager
## moving windows and per-monitor scales are not covered (the rules are
## tested on made-up screens in `tscreens`).
##
## - a window's title-bar close button (`askClose`, what the button raises) hides it as
##   unticking it in the View menu does, and its entry brings it back.
##
## Seen to fail: with `closeClicked` not called, "close files by its button did not happen"; with `resetWindows` not showing the hidden windows, the
## reset never showed Records ("Reset the windows did not happen"); with the Files window's entry
## only bringing it forward (never hiding), "files is still drawn"; with the
## settings handler not writing its section, "the layout does not say that
## files is hidden"; with `bringWindows` not moving the windows outside the
## main window, "files is not on the screen"; with the check after a layout
## is arranged left out, "headers is not on the screen"; with the item click
## waiting a frame after an off-screen title (the clamped pointer then rests
## on the next menu and takes the open one), the main window stayed at -300.
##
## - Window > Save layout as...: a typed name kept on Enter, the same name replaced
##   (one kept), an empty and a bad name refused with the dialog open. Seen to fail with
##   drawSaveLayout's ckSaveLayout line disabled ("layouts" holds no "Mine"), with the
##   `why.len == 0` guard of Save removed ("Enter with no name closed the dialog"), and
##   with the "replaced" mark removed ("the same name says it is replaced did not happen").
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import support/viewmenu
import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, screens, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/windows import AppWindow, askClose, awFiles, awRecords, awMap, awHeaders, awJobs,
  awMessages, awSpectrum, awOutput, awShotLog, awRules
import viewSEG/view/theme
import privatefiles
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

const ids = ["plot", "files", "records", "map", "headers", "jobs", "Messages"]

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

func blocks(text: string): seq[string] =
  ## Dear ImGui's layout text, a section at a time.
  var cur = ""
  for line in text.splitLines:
    if line.startsWith("[") and cur.len > 0:
      result.add cur
      cur = ""
    if line.len > 0: cur.add line & "\n"
  if cur.len > 0: result.add cur

func rearranged(text: string; floating: openArray[(string, Rect)]; hidden: string): string =
  ## `text` with each window of `floating` undocked, at its rectangle (given
  ## from the main window's top-left corner, as Dear ImGui keeps a window
  ## the main window holds), and `hidden` the windows hidden.
  for b in text.blocks:
    var kept = not b.startsWith("[viewSEG][Windows]")
    for (id, _) in floating:
      if b.startsWith("[Window][" & id & "]"): kept = false
    if kept: result.add b & "\n"
  for (id, r) in floating:
    result.add "[Window][" & id & "]\nPos=" & $int(r.pos.x) & "," & $int(r.pos.y) & "\nSize=" &
      $int(r.size.x) & "," & $int(r.size.y) & "\nCollapsed=0\n\n"
  result.add "[viewSEG][Windows]\nHidden=" & hidden & "\n\n"

var wait = 0 ## frames since the step began, at `since`
var since = getMonoTime()

proc drive(steps: seq[Step]; opts: RunOptions) =
  var at = 0
  var started = false
  var failed = ""
  var o = opts
  o.onFrame = proc (f: FrameInfo) =
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      (wait, since) = (0, getMonoTime())
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 300, since):
        failed = steps[at].name & " did not happen"
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

# With `VIEWSEG_SCREENSHOTS=<dir>` and the example files present (they are
# local only), the menus are saved open over the private land record: Project
# (menus-project.png), Tools (menus-tools.png) and Window (menus-window.png);
# docs/images/ holds the committed ones.

proc menuShots(dir: string) =
  let record = privateFile("landSegd")
  let shots = [("menu.Project", "", "menus-project.png"),
    ("menu.Tools", "", "menus-tools.png"), ("menu.Window", "", "menus-window.png")]
  var stage = 0
  var wait = 0 # frames since the stage began, at `since`
  var since = getMonoTime()
  var saved: seq[string]
  proc onFrame(f: FrameInfo) =
    inc wait
    template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
    let k = f.core.findPanel(MainPanel)
    if stage == 0:
      if f.core.panels[k].laidOut and f.core.tiles(k).len > 0 and wait > 30:
        next 1
    elif stage <= shots.len:
      let (top, sub, file) = shots[stage - 1]
      if wait == 2: f.click(f.markOf(top).centre)
      if wait == 8 and sub.len > 0: f.click(f.markOf(sub).centre)
      if wait == 20:
        if f.savePng(dir / file): saved.add file
        f.click(f.markOf("statusbar").centre) # closes the menu
      if wait == 30: next(stage + 1)
    else: f.stop()
    if overdue(wait, 3000, since): f.stop()
  let tmp = getTempDir() / ("viewseg-menushots-" & $getCurrentProcessId())
  # Kept settings, so that the presets are listed and a layout can be saved.
  let code = run(RunOptions(openPaths: @[record], windowSize: (1600, 1000),
    theme: forceDark, indexCacheDir: some(tmp), userThemeDir: some(tmp / "no-user-themes"),
    persist: true, configDir: some(tmp / "config"), logDir: some(tmp / "logs"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]), onFrame: onFrame))
  removeDir(tmp)
  doAssert code == 0 and saved.len == shots.len, "screenshots saved: " & $saved
  echo "tguiwindows: saved ", saved.join(", "), " in ", dir

proc saveLayoutShot(dir: string) =
  ## Window > Save layout as...: the open menu, then the dialog, each saved after
  ## its marks have been drawn for a few frames (Dear ImGui draws a menu or an
  ## auto-sized popup from the frame after it opens).
  var stage = 0
  var wait = 0
  var drawn = 0 # frames the stage's marks have been seen
  var since = getMonoTime()
  var saved: seq[string]
  proc onFrame(f: FrameInfo) =
    inc wait
    template next(n: int) = (stage, wait, drawn, since) = (n, 0, 0, getMonoTime())
    if stage == 0:
      if wait > 8 and f.markOf("menu.Window").size.x > 0:
        f.click(f.markOf("menu.Window").centre)
        next 1
    elif stage == 1:
      let item = f.markOf("menu.Save layout as...")
      if item.size.x > 0 and f.markOf("menu.Reset the windows").size.x > 0: inc drawn
      if drawn >= 5:
        if f.savePng(dir / "save-layout-menu.png"): saved.add "save-layout-menu.png"
        f.click(item.centre)
        next 2
    elif stage == 2:
      if f.markOf("save layout").size.x > 0 and f.markOf("save layout.name").size.x > 0 and
          f.markOf("save layout.save").size.x > 0: inc drawn
      if drawn >= 5:
        if f.savePng(dir / "save-layout.png"): saved.add "save-layout.png"
        f.stop()
    if overdue(wait, 400, since): f.stop()
  withFixtures fx:
    let tmp = fx.dir / "shot"
    let code = run(RunOptions(openPaths: @[fx.surveySegy()], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(tmp / "config"),
      logDir: some(tmp / "logs"), indexCacheDir: some(tmp / "cache"),
      userThemeDir: some(tmp / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      onFrame: onFrame))
    doAssert code == 0 and saved.len == 2, "save layout shots: " & $saved
  echo "tguiwindows: saved ", saved.join(", "), " in ", dir

proc saveLayoutDialog() =
  ## Window > Save layout as...: the dialog is drawn, a name typed and Enter keeps
  ## it, the same name again says it is replaced and keeps one, an empty and a bad
  ## name are refused with the dialog still open (a bad one says why).
  withFixtures fx:
    let tmp = fx.dir / "dialog"
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc open(f: FrameInfo): bool = f.markOf("save layout.name").size.x > 0
    proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
    proc kept(f: FrameInfo; name: string): int =
      for e in f.core.layouts:
        if not e.preset and e.name == name: inc result
    proc press(f: FrameInfo; key: SimKey) =
      f.pressKey(key, true)
      f.pressKey(key, false)
    proc openDialog(name: string) =
      var clicked = false
      step(name & ": Window", proc (f: FrameInfo) =
        clicked = false
        f.click(f.markOf("menu.Window").centre), proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Save layout as...")
        if it.size.x > 0 and not clicked:
          f.click(it.centre)
          clicked = true
        result = clicked)
      step(name & ": drawn", noop, proc (f: FrameInfo): bool =
        result = wait > 4 and f.has("save layout") and f.open and f.has("save layout.save"))
    var before = 0
    step("the file is shown", noop, proc (f: FrameInfo): bool =
      result = wait > 8 and f.has("menu.Window")
      if result: before = f.core.layouts.len)
    openDialog("first save")
    step("a name is typed", proc (f: FrameInfo) =
      doAssert not f.has("save layout.problem") and not f.has("save layout.replaced"),
        "a fresh dialog warns already"
      f.typeText("Mine"), proc (f: FrameInfo): bool =
      result = wait > 3
      if result: doAssert not f.has("save layout.problem") and not f.has("save layout.replaced"),
        "the new name \"Mine\" is warned about")
    step("Enter keeps it", proc (f: FrameInfo) = f.press(skEnter), proc (f: FrameInfo): bool =
      result = wait > 3 and not f.has("save layout")
      if result:
        doAssert f.kept("Mine") == 1, "layouts: " & $f.core.layouts
        doAssert f.core.layouts.len == before + 1, "layouts: " & $f.core.layouts)
    openDialog("second save")
    step("the same name says it is replaced", noop, proc (f: FrameInfo): bool =
      result = wait > 3 and f.has("save layout.replaced")
      if result: doAssert not f.has("save layout.problem"))
    step("Enter replaces it", proc (f: FrameInfo) = f.press(skEnter), proc (f: FrameInfo): bool =
      result = wait > 3 and not f.has("save layout")
      if result:
        doAssert f.kept("Mine") == 1, "layouts: " & $f.core.layouts
        doAssert f.core.layouts.len == before + 1, "layouts: " & $f.core.layouts)
    openDialog("empty name")
    proc erase(f: FrameInfo) =
      for i in 0 ..< 4: f.press(skBackspace)
    step("the name is erased", erase, proc (f: FrameInfo): bool =
      wait > 3 and not f.has("save layout.replaced"))
    step("Enter is refused", proc (f: FrameInfo) = f.press(skEnter), proc (f: FrameInfo): bool =
      wait > 3)
    step("an empty name keeps nothing", noop, proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        doAssert f.open, "Enter with no name closed the dialog"
        doAssert f.core.layouts.len == before + 1, "layouts: " & $f.core.layouts)
    step("a bad name is typed", proc (f: FrameInfo) =
      f.click(f.markOf("save layout.name").centre) # Enter left the field
      f.typeText("a/b"),
      proc (f: FrameInfo): bool =
      result = wait > 3 and f.has("save layout.problem"))
    step("Enter refuses a bad name", proc (f: FrameInfo) = f.press(skEnter),
      proc (f: FrameInfo): bool =
      result = wait > 3
      if result:
        doAssert f.open and f.has("save layout.problem"), "the dialog closed on a bad name"
        doAssert f.core.layouts.len == before + 1, "layouts: " & $f.core.layouts
        doAssert f.kept("a/b") == 0, "a bad name was kept")
    step("Escape closes it", proc (f: FrameInfo) = f.press(skEscape),
      proc (f: FrameInfo): bool = wait > 3 and not f.has("save layout"))
    drive(steps, RunOptions(openPaths: @[fx.surveySegy()], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(tmp / "config"),
      logDir: some(tmp / "logs"), indexCacheDir: some(tmp / "cache"),
      userThemeDir: some(tmp / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))
  echo "tguiwindows: the Save layout dialog"

proc main*() =

  withFixtures fx:
    let path = fx.surveySegy()
    let config = fx.dir / "config"
    createDir(config)
    let opts = RunOptions(openPaths: @[path], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    var screen: Rect
    var main: Rect

    proc menu(name, bar, item: string; then: proc (f: FrameInfo): bool) =
      ## Click the menu title, then `item` while
      ## that item is still drawn. The title can lie off the left of the screen
      ## (the main window hangs there): the pointer warp is clamped to the
      ## screen's edge, which can rest on the next title and take the open
      ## menu, so the pointer is parked past the last title at once.
      var clicked = false
      step(name & ": " & bar, proc (f: FrameInfo) =
        clicked = false
        let title = f.markOf(bar)
        f.click(title.centre)
        let last = f.markOf("menu.Help")
        f.moveMouse(vec2(last.pos.x + last.size.x + 40, title.centre.y)),
        proc (f: FrameInfo): bool =
        let it = f.markOf(item)
        if it.size.x > 0 and not clicked:
          f.click(it.centre)
          clicked = true
        result = clicked)
      step(name, noop, then)

    proc onScreen(f: FrameInfo; id: string) =
      let p = f.windowPlace(id)
      doAssert p.rect.inside(screen), id & " is not on the screen: " & $p.rect & " (the screen " &
        $screen & ")"

    proc allDocked(f: FrameInfo; what: string) =
      let m = f.mainWindowRect
      for id in ids:
        let p = f.windowPlace(id)
        doAssert p.shown, id & " is not shown " & what
        doAssert p.docked, id & " is not docked " & what
        doAssert not p.apart, id & " is outside the main window " & what
        doAssert p.rect.inside(m), id & " is not inside the main window " & what & ": " &
          $p.rect & " in " & $m
      doAssert f.hiddenWindows == {awAux, awMissing, awQuality, awVibFolder, awOutput,
          awShotLog, awRules}, "hidden " & what & ": " & $f.hiddenWindows

    step("the file is shown", noop, proc (f: FrameInfo): bool =
      let p = f.core.panels[f.core.findPanel(MainPanel)]
      result = p.laidOut and f.markOf("plot.data").size.x > 0 and f.layoutText.len > 0
      if result:
        doAssert f.screens.len == 1, "screens: " & $f.screens
        screen = f.screens[0]
        main = f.mainWindowRect
        f.allDocked("at the start"))
    # ------------------------------------------------- scrambled, then reset --
    step("scrambled", proc (f: FrameInfo) =
      let m = main.pos
      func at(x, y, w, h: float32): Rect = Rect(pos: vec2(x - m.x, y - m.y), size: vec2(w, h))
      # Files past the screen's right edge, the map over the main window's
      # right edge, Jobs floating inside it, Headers on no screen.
      f.arrangeWindows(f.layoutText.rearranged([
        ("files", at(screen.pos.x + screen.size.x - 150, 300, 400, 300)),
        ("map", at(main.pos.x + main.size.x - 100, 500, 300, 360)),
        ("jobs", at(m.x + 300, m.y + 300, 320, 220)),
        ("headers", at(5000, 4000, 400, 300))], "records,Messages")),
      proc (f: FrameInfo): bool =
      result = wait > 10 and f.windowPlace("files").apart and f.windowPlace("map").apart
      if result:
        for id in ["files", "map", "jobs", "headers"]:
          doAssert not f.windowPlace(id).docked, id & " is docked"
        doAssert not f.windowPlace("jobs").apart, "jobs is outside the main window"
        doAssert not f.windowPlace("files").rect.inside(screen), "files is wholly on the screen"
        f.onScreen("map")
        f.onScreen("headers") # brought back at once
        var said = false
        for e in f.core.log:
          if e.severity == sevWarning and "Headers" in e.text and "off every screen" in e.text:
            said = true
        doAssert said, "nothing says that the Headers window was off every screen"
        for id in ["records", "Messages"]:
          doAssert not f.windowPlace(id).shown, id & " is drawn"
        doAssert f.hiddenWindows == {awRecords, awMessages, awAux, awMissing, awQuality,
            awVibFolder, awOutput, awShotLog, awRules},
          $f.hiddenWindows)
    menu("Reset the windows", "menu.Window", "menu.Reset the windows", proc (f: FrameInfo): bool =
      result = wait > 10 and f.windowPlace("records").shown
      if result: f.allDocked("after the reset"))
    # ------------------------------------------------------ each window --
    viewStep("Files, in sight: hidden", "Windows", "menu.window.files", proc (f: FrameInfo): bool =
      result = wait > 4
      if result:
        doAssert not f.windowPlace("files").shown, "files is still drawn"
        doAssert awFiles in f.hiddenWindows
        doAssert "Hidden=files" in f.layoutText, "the layout does not say that files is hidden")
    viewStep("Files, hidden: shown", "Windows", "menu.window.files", proc (f: FrameInfo): bool =
      result = wait > 4 and f.windowPlace("files").inSight
      if result: doAssert f.windowPlace("files").docked, "files came back undocked")
    proc filesLit(f: FrameInfo): bool =
      let r = f.markOf("tool.Files")
      doAssert r.size.x > 0, "no Files icon"
      let edge = f.readPixel(int(r.pos.x + 2), int(r.centre.y))
      let roles = f.theme.roles
      let selection = roles[rlSelection]
      let fill = mix(roles[rlBar], selection, (selection.a div 2).float64 / 255)
      result = distance(edge, fill) <= 2

    step("the Files tick lights the icon", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
      doAssert f.filesLit, "Files icon is dark"
      result = true)
    step("the lit Files icon unticks View", proc (f: FrameInfo) =
      f.click(f.markOf("tool.Files").centre), proc (f: FrameInfo): bool =
      result = wait > 4
      if result:
        doAssert awFiles in f.hiddenWindows, "Files still ticked"
        doAssert not f.windowPlace("files").shown
        f.moveMouse(f.markOf("statusbar").centre))
    step("hidden Files is dark", noop, proc (f: FrameInfo): bool =
      doAssert not f.filesLit, "Files still lit"
      result = true)
    viewStep("show Files again", "Windows", "menu.window.files", proc (f: FrameInfo): bool =
      wait > 4 and f.windowPlace("files").inSight)
    step("Jobs is behind Messages", noop, proc (f: FrameInfo): bool =
      f.windowPlace("Messages").inSight and not f.windowPlace("jobs").inSight)
    viewStep("Jobs, behind a tab: brought forward", "Windows", "menu.window.jobs", proc (
        f: FrameInfo): bool =
      result = wait > 4 and f.windowPlace("jobs").inSight
      if result: doAssert not f.windowPlace("Messages").inSight and awJobs notin f.hiddenWindows)
    viewStep("the Seismic window: never hidden", "Windows", "menu.window.plot", proc (
        f: FrameInfo): bool =
      result = wait > 4
      if result: doAssert f.windowPlace("plot").inSight and
        f.hiddenWindows == {awAux, awMissing, awQuality, awVibFolder, awOutput, awShotLog,
          awRules})
    # ------------------------------------------- the title bars' close buttons --
    # A close button's click is `askClose` (the helper `beginClosable` calls when Dear
    # ImGui reports the window closed): clicking the tab's button itself is not driven here.
    proc closing(id: string; w: AppWindow) =
      step("close " & id & " by its button", proc (f: FrameInfo) = askClose(w),
        proc (f: FrameInfo): bool =
        result = wait > 4 and not f.windowPlace(id).shown
        if result:
          doAssert w in f.hiddenWindows, id & " is not unticked in the menu"
          doAssert ("Hidden=" in f.layoutText) and ($w in f.layoutText.split("Hidden=")[1].
            splitLines[0].split(',')), "the layout does not say that " & id & " is hidden")
    proc closedAndBack(id: string; w: AppWindow) =
      closing(id, w)
      viewStep(id & " closed: brought back by the menu", "Windows", "menu.window." & $w,
        proc (f: FrameInfo): bool =
        result = wait > 4 and f.windowPlace(id).shown
        if result:
          doAssert w notin f.hiddenWindows
          doAssert f.windowPlace(id).docked, id & " came back undocked")
    closedAndBack("files", awFiles)
    closedAndBack("records", awRecords)
    closedAndBack("map", awMap)
    closedAndBack("headers", awHeaders)
    closedAndBack("jobs", awJobs)
    closedAndBack("Messages", awMessages)
    closedAndBack("spectrum", awSpectrum)
    menu("Output: opened", "menu.File", "menu.Output...", proc (f: FrameInfo): bool =
      wait > 4 and f.windowPlace("output").shown)
    closing("output", awOutput)
    viewStep("Shot log: opened from the menu", "Grids", "menu.window.shotlog", proc (
        f: FrameInfo): bool =
      result = wait > 4 and f.windowPlace("shotlog").shown
      if result: doAssert f.windowPlace("shotlog").docked, "the Shot log opened undocked")
    closing("shotlog", awShotLog)
    step("the windows are as before", noop, proc (f: FrameInfo): bool =
      result = wait > 4
      if result: f.allDocked("after the close buttons"))
    if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
      # the pointer over the Files tab, which shows its close button
      step("hover the Files tab", proc (f: FrameInfo) =
        let r = f.windowPlace("files").rect
        f.moveMouse(vec2(r.pos.x + 40, r.pos.y - 10)), proc (f: FrameInfo): bool =
        result = wait > 10
        if result:
          createDir(getEnv("VIEWSEG_SCREENSHOTS"))
          doAssert f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "window-close-button.png"))
    # ---------------------------------------------- onto this screen --
    step("the main window off the left edge, two windows outside it", proc (f: FrameInfo) =
      f.moveMainWindow(int(screen.pos.x) - 300, int(screen.pos.y) + 80)
      let m = vec2(screen.pos.x - 300, screen.pos.y + 80)
      func at(x, y, w, h: float32): Rect = Rect(pos: vec2(x - m.x, y - m.y), size: vec2(w, h))
      f.arrangeWindows(f.layoutText.rearranged([
        ("files", at(screen.pos.x + screen.size.x - 150, 200, 400, 300)),
        ("map", at(screen.pos.x + screen.size.x - 500, 650, 420, 600))], "")),
      proc (f: FrameInfo): bool =
      result = wait > 10 and f.mainWindowRect.pos.x < screen.pos.x and
        f.windowPlace("files").apart and f.windowPlace("map").apart
      if result:
        doAssert not f.windowPlace("files").rect.inside(screen)
        doAssert not f.windowPlace("map").rect.inside(screen))
    menu("Bring all windows onto this screen", "menu.Window",
      "menu.Bring all windows onto this screen",
      proc (f: FrameInfo): bool =
      result = wait > 10
      if result:
        doAssert f.mainWindowRect.inside(screen), "the main window is not on the screen: " &
          $f.mainWindowRect
        f.onScreen("files")
        f.onScreen("map"))
    # ---------------------------------------------- the shortcut --
    step("Ctrl+Shift+R", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("plot.data").centre)
      f.pressKey(skCtrl, true, {smCtrl})
      f.pressKey(skShift, true, {smCtrl, smShift}), proc (f: FrameInfo): bool =
      if wait == 3:
        f.pressKey(skR, true, {smCtrl, smShift})
        f.pressKey(skR, false, {smCtrl, smShift})
      if wait == 5:
        f.pressKey(skShift, false, {smCtrl})
        f.pressKey(skCtrl, false)
      result = wait > 15 and f.windowPlace("files").docked
      if result:
        f.allDocked("after Ctrl+Shift+R")
        doAssert not f.core.panels[f.core.findPanel(MainPanel)].layers[0].reversed,
          "the shortcut reversed the polarity too")
    viewStep("Hide Jobs for the next run", "Windows", "menu.window.jobs", proc (
        f: FrameInfo): bool =
      wait > 4 and awJobs in f.hiddenWindows)
    step("wait for the layout to be noted", noop, proc (f: FrameInfo): bool = wait > 90)
    drive(steps, opts)

    # ------------------------------------------------------ the next run --
    var next: seq[Step]
    steps = @[]
    step("Jobs starts hidden", noop, proc (f: FrameInfo): bool =
      result = wait > 5
      if result:
        doAssert f.hiddenWindows == {awJobs, awAux, awMissing, awQuality, awVibFolder, awOutput,
          awShotLog, awRules},
          "hidden at start: " &
          $f.hiddenWindows
        doAssert not f.windowPlace("jobs").shown)
    viewStep("Jobs shown", "Windows", "menu.window.jobs", proc (f: FrameInfo): bool =
      wait > 4 and f.windowPlace("jobs").inSight and
        f.hiddenWindows == {awAux, awMissing, awQuality, awVibFolder, awOutput, awShotLog,
          awRules})
    next = steps
    drive(next, opts)
    echo "tguiwindows: ", next.len, " steps in the second run"

  saveLayoutDialog()
  if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
    createDir(getEnv("VIEWSEG_SCREENSHOTS"))
    saveLayoutShot(getEnv("VIEWSEG_SCREENSHOTS"))
  if getEnv("VIEWSEG_SCREENSHOTS").len > 0 and privateFile("landSegd").len > 0:
    menuShots(getEnv("VIEWSEG_SCREENSHOTS"))

when isMainModule:
  main()
