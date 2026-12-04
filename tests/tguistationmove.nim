## A receiver station that clearly moved, headless, driven by real clicks: the Seismic window's
## right-click menu offers "Move this station > To the position in this trace's headers" with
## its distance from the survey's position (the file's own header position, read from disk
## after a survey join replaced the keys); the click keeps the move, the Project window lists
## it, and its Remove button takes it away, the keys going back to the survey's position.
## "Move this station" is one row that is both a button and a submenu: a click on its label
## opens the dialog, hovering or clicking its arrow opens the submenu (the header position,
## a typed one, Remove), and it is ticked while the station has a move.
## `VIEWSEG_SCREENSHOTS=<dir>` saves stamove-menu.png and stamove-project.png there, and
## tracemenu-move-open.png (the row with its submenu open) and tracemenu-map-zoom.png.
##
## Seen to fail: with the Project window's Remove button sending nothing, "Remove took the
## move away" did not happen; with the row's click doing nothing, "a click on the label opens
## the dialog" did not happen; with the tick never drawn, "the row is ticked" did not happen; with the command's
## zoomMap ignored, "Select its receiver on the map zooms the map to it" did not happen.
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, mapview, spatial, state, stationmoves]
import viewSEG/ui/imgui/app
import utils/[farsurvey, fixtures, waiting]

const SurveyWords = "50.0 m from the survey's position"

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

func near(a, b: float64): bool =
  abs(a - b) <= 0.01

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let survey = fx.surveyFarther()
    let record = fx.surveySegy()
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let opts = RunOptions(openPaths: @[record], windowSize: (1600, 1000),
        theme: forceDark,
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir /
          "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir /
          "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var hovered = -1 # the survey-wide trace the menu was opened on
    var header: tuple[x, y: float64] # its own header position
    proc step(name: string; act: proc (f: FrameInfo); done: proc (
        f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    template keysAt(f: FrameInfo; t: int): untyped = f.core.sessions[
        0].file.index.keys[t]
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        doAssert f.savePng(shots / name), name & " was not written"

    step("the file is shown", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data"))
    var serial = 0
    proc importSurvey(f: FrameInfo) =
      serial = f.core.joinReport.serial
      f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id,
          joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r,
            kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)], joinOptions: JoinOptions(
            coordinates: hcReplace),
        joinUnits: JoinUnits(survey: suMetres))
    step("the survey replaces the header positions", importSurvey, proc (
        f: FrameInfo): bool =
      f.core.joinReport.serial > serial and f.core.joinUnderWay.job == NoJob)
    proc reachItem(f: FrameInfo; item: string): bool =
      ## Opens the plot menu, hovers the row so its submenu opens; true once `item` shows.
      if not f.hasMark("plot.menu.stamove"):
        if wait mod 12 == 2: f.click(f.markOf("plot.data").centre, 3)
      elif not f.hasMark(item):
        if wait mod 4 == 1: f.moveMouse(f.markOf("plot.menu.stamove").centre)
      else: return true
    proc pressItem(f: FrameInfo; item: string) =
      if f.reachItem(item) and wait mod 6 == 3: f.click(f.markOf(item).centre)
    step("the menu offered the header position", noop, proc (
        f: FrameInfo): bool =
      if f.reachItem("plot.menu.stamove.header"):
        for n in f.markNames("plot.menu.stamove.header.item "):
          if SurveyWords in n:
            hovered = f.core.selection.hover
            return true
      false)
    step("the menu's picture", noop, proc (f: FrameInfo): bool =
      if wait < 6: return false
      f.shot "stamove-menu.png"
      doAssert f.hasMark("plot.menu.stamove.dialog") and f.hasMark("plot.menu.stamove.remove")
      doAssert not f.hasMark("plot.menu.stamove.tick"), "ticked before any move"
      let own = f.core.ownPositionOf(hovered)
      doAssert own.isSome, "the header position was not read"
      header = (own.get.x, own.get.y)
      let local = hovered - f.core.sessions[0].base
      doAssert near(f.keysAt(local).rcvX, header.x + 50.0),
        "the survey's position is not 50 m east of the header's"
      true)
    step("a click keeps the move", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 1: return true
      f.pressItem("plot.menu.stamove.header")
      false)
    step("the keys follow the move", noop, proc (f: FrameInfo): bool =
      let m = f.core.project.doc.stationMoves[0]
      near(m.x, header.x) and near(m.y, header.y) and
        near(f.keysAt(hovered - f.core.sessions[0].base).rcvX, header.x))
    proc cancelDialog(name: string) =
      step(name, noop, proc (f: FrameInfo): bool =
        if not f.hasMark("stamove.station"): return true
        if wait mod 6 == 3: f.click(f.markOf("stamove.cancel").centre)
        false)
    step("the row is ticked", noop, proc (f: FrameInfo): bool =
      let open = f.reachItem("plot.menu.stamove.header")
      if open and wait > 8 and f.hasMark("plot.menu.stamove.tick"):
        f.shot "tracemenu-move-open.png"
        return true
      false)
    step("a click on the label opens the dialog", noop, proc (
        f: FrameInfo): bool =
      if f.hasMark("stamove.station"): return true
      let r = f.markOf("plot.menu.stamove")
      if r.size.x > 0 and wait mod 6 == 3: f.click(vec2(r.pos.x + r.size.x *
          0.2, r.pos.y + r.size.y / 2))
      false)
    cancelDialog("the dialog is cancelled")
    step("the choice to type opens the dialog", noop, proc (
        f: FrameInfo): bool =
      if f.hasMark("stamove.station"): return true
      f.pressItem("plot.menu.stamove.dialog")
      false)
    cancelDialog("the dialog is cancelled again")
    step("the choice Remove takes the move away", noop, proc (
        f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 0: return true
      f.pressItem("plot.menu.stamove.remove")
      false)
    step("the row is not ticked", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("plot.menu.stamove"):
        if wait mod 12 == 2: f.click(f.markOf("plot.data").centre, 3)
        return false
      wait > 8 and not f.hasMark("plot.menu.stamove.tick"))
    step("the arrow opens the submenu", noop, proc (f: FrameInfo): bool =
      if f.hasMark("plot.menu.stamove.header"): return true
      let r = f.markOf("plot.menu.stamove")
      if r.size.x > 0 and wait mod 6 == 3: f.click(vec2(r.pos.x + r.size.x - 6,
          r.pos.y + r.size.y / 2))
      false)
    step("the arrow keys move through the row", noop, proc (f: FrameInfo): bool =
      const keys = [skDown, skRight, skLeft, skUp, skRight, skLeft]
      if wait mod 2 == 0 and wait div 2 < keys.len:
        f.pressKey(keys[wait div 2], true)
        f.pressKey(keys[wait div 2], false)
      wait > 16)
    step("the header move is made again", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 1: return true
      f.pressItem("plot.menu.stamove.header")
      false)
    var wide = 0.0 # the map's scale before "Select its receiver on the map"
    step("the map shows the whole survey", noop, proc (f: FrameInfo): bool =
      wide = f.core.map.view.perPixel
      wide > 0)
    step("Select its receiver on the map zooms the map to it", noop,
        proc (f: FrameInfo): bool =
      let v = f.core.map.view
      if f.core.selection.points.len > 0 and v.perPixel < wide / 2 and wait > 8:
        let p = f.core.selection.points[0]
        let layer = f.core.survey.layers[f.core.survey.find(p.layer)]
        let at = layer.points[p.role].index
        let shown = v.visible
        doAssert shown.contains(at.x(p.point), at.y(p.point)),
          "the station is not in the map's view"
        f.shot "tracemenu-map-zoom.png"
        return true
      f.pressItem("plot.menu.station")
      false)
    step("Project > Project...", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
      let it = f.markOf("menu.Project...")
      if it.size.x > 0 and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown and f.hasMark("project.move.0"))
    step("the Project window lists the move", noop, proc (f: FrameInfo): bool =
      if wait < 6: return false
      f.shot "stamove-project.png"
      f.hasMark("project.moves") and f.hasMark("project.move.remove.0"))
    proc reach(f: FrameInfo; mark: string): bool =
      ## Brings `mark` into view in the Project window by the wheel (the project's survey is
      ## listed above the moves); true when it is.
      let w = f.markOf("project")
      let c = f.markOf(mark).centre
      if c.y > w.pos.y + w.size.y - 8 or c.y < w.pos.y + 40:
        if wait mod 4 == 1:
          f.moveMouse(w.centre)
          f.scrollWheel(w.centre, if c.y > w.pos.y + w.size.y - 8: -3 else: 3)
        return false
      true
    step("Remove took the move away", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 0 and not f.hasMark("project.move.0"):
        return near(f.keysAt(hovered - f.core.sessions[0].base).rcvX, header.x + 50.0)
      if f.reach("project.move.remove.0") and wait mod 6 == 3:
        f.click(f.markOf("project.move.remove.0").centre)
      false)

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
        wait = 0
        since = getMonoTime()
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen"
          for e in f.core.log: echo "  log: ", e.text
          discard f.savePng(getTempDir() / "tguistationmove-failed.png")
          f.stop()
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
