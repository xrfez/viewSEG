## A click on the label of the plot menu's rows Reverse polarity and Kill does the per-file
## edit, headless, driven by real pointer moves and clicks: the rows are a button and a submenu
## at once, so the click must work with the submenu still closed (a click at once) and with it
## open (the pointer rested on the row until the submenu showed). The click also closes the
## menu. Uses `samples/land/shots.sgy`.
##
## Seen to fail: with `splitMenu` ignoring a click while its submenu is open (`not begun`
## added to its `click`), "open plot.menu.kill true click did the edit did not happen"; with
## the first click sent while the file is still being checked, the edit is ignored once ("its
## edits wait") and the same step times out.
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os]
import parseSEG
import viewSEG/core/[edits, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

const Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"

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

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let opts = RunOptions(openPaths: @[Land], windowSize: (1600, 1000),
        theme: forceDark,
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir /
          "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir /
          "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var under = -1 # the survey-wide trace the menu was opened on
    proc step(name: string; act: proc (f: FrameInfo); done: proc (
        f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc has(f: FrameInfo; e: TraceEdit): bool =
      under >= 0 and e in f.core.traceFileEdits(under)
    proc editsReady(f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      result = i >= 0 and not f.core.editsChecking(f.core.sessions[i].path)
    var across = 0.2 # where on the row's width the click lands
    proc labelPoint(f: FrameInfo; row: string): Vec2 =
      let r = f.markOf(row)
      vec2(r.pos.x + r.size.x * across, r.pos.y + r.size.y / 2)
    proc openMenu(f: FrameInfo): bool =
      if f.hasMark("plot.menu.reverse"): return true
      if wait mod 12 == 2: f.click(f.markOf("plot.data").centre, 3)
      false

    step("the file is shown", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data") and
        f.editsReady)

    proc oneClick(row, item: string; edit: TraceEdit; slow, turn: bool) =
      ## Opens the menu, rests on `row` until `item` shows when `slow`, clicks the row's
      ## label and sees `edit` become `turn` and the menu close.
      let how = (if slow: "open " else: "fast ") & row & " " & $turn
      step(how & " menu opens", noop, proc (f: FrameInfo): bool =
        if not openMenu(f): return false
        under = f.core.selection.hover
        under >= 0)
      if slow:
        step(how & " submenu opens", noop, proc (f: FrameInfo): bool =
          if f.hasMark(item) and wait > 12: return true
          if f.hasMark(row) and wait mod 4 == 1: f.moveMouse(f.markOf(row).centre)
          false)
      step(how & " click did the edit", noop, proc (f: FrameInfo): bool =
        if f.has(edit) == turn: return true
        if wait mod 8 == 3: f.click(f.labelPoint(row))
        false)
      step(how & " click closed the menu", noop, proc (f: FrameInfo): bool =
        wait > 6 and not f.hasMark(row))
    proc cases(row, item: string; edit: TraceEdit) =
      ## Open and fast clicks on `row`, each taking `edit` on and then off again.
      for slow in [true, false]:
        for turn in [true, false]:
          oneClick(row, item, edit, slow, turn)
    for x in [0.2, 0.5, 0.8]:
      let at = x
      step("click at " & $at, proc (f: FrameInfo) = across = at,
        proc (f: FrameInfo): bool = true)
      cases("plot.menu.kill", "plot.menu.kill.rule.all", teKilled)
    # The arrow's own box opens the submenu and does not act.
    step("arrow menu opens", proc (f: FrameInfo) = across = 0.99, proc (f: FrameInfo): bool =
      if not openMenu(f): return false
      under = f.core.selection.hover
      under >= 0)
    step("arrow click opens the submenu, no edit", noop, proc (f: FrameInfo): bool =
      if f.hasMark("plot.menu.kill.rule.all"):
        doAssert not f.has(teKilled), "a click on the arrow did the edit"
        return true
      if wait mod 8 == 3: f.click(f.labelPoint("plot.menu.kill"))
      false)
    step("arrow menu closes", noop, proc (f: FrameInfo): bool =
      if wait mod 6 == 0:
        f.moveMouse(vec2(2, 2))
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
      not f.hasMark("plot.menu.kill"))
    step("label again", proc (f: FrameInfo) = across = 0.2, proc (f: FrameInfo): bool = true)
    cases("plot.menu.reverse", "plot.menu.reverse.rule.all", teReversed)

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
        elif overdue(wait, 200, since):
          failed = steps[at].name & " did not happen"
          for e in f.core.log: echo "  log: ", e.text
          discard f.savePng(getTempDir() / "tguimenuclick-failed.png")
          f.stop()
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
