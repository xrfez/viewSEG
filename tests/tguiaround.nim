## The gain drop-down's scope "Each trace, around the first break", headless, with real clicks:
## on a synthetic shot (a weak onset, then a burst 20 times stronger; `utils/aroundfiles`) with
## Normalized each trace shown, the user opens the gain drop-down and picks the scope; the gain
## label then reads "normalized, around first break (-20/+40 ms)" and the panel's state says
## the windows are on (60 traces, 1 scaled on the whole trace: the last has no neighbour), with
## the first-break overlay still off. The window's two numbers are typed into their boxes
## (10 and 45 ms), then put back to the defaults (20 and 40 ms) for the pictures and the display holds them.
##
## With `VIEWSEG_SCREENSHOTS=<dir>` it saves fbnorm-each.png (each trace) and fbnorm-window.png
## (the scope; the same view) of the shot, and fbnorm-popover.png (the drop-down open).
##
## Seen to fail: with the scope's radio not sending the display (`plot.gain around`), "the scope
## was not picked"; with the label not saying the window, "the label".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[breakmodel, gainlabel, geometry, panels, state]
import viewSEG/ui/imgui/app
import utils/[aroundfiles, fixtures, waiting]

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc display(f: FrameInfo): DisplaySettings = f.panel.layers[0].display

proc answered(f: FrameInfo): bool =
  template tiles: untyped = f.core.tiles(f.core.findPanel(MainPanel))
  f.panel.laidOut and tiles.len > 0 and tiles[tiles.high].request == f.panel.pending and
    f.panel.pending.gen == f.panel.requestGen

proc main*() =
  withFixtures fx:
    let file = fx.aroundShot("around.sgy")
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    var steps: seq[Step]
    var pointAt: Vec2
    var saved: seq[string]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    proc click(mark: string) =
      step("to " & mark, proc (f: FrameInfo) =
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        pointAt = r.centre
        f.moveMouse(pointAt), after(2))
      step("click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true)
        f.pressMouse(pointAt, false), after(3))
    proc typeInto(mark, text: string) =
      click(mark)
      step("type " & text & " into " & mark, proc (f: FrameInfo) =
        doAssert f.typing, mark & " does not take the keys"
        f.pressKey(skCtrl, true, {smCtrl})
        f.typeText("a")
        f.pressKey(skCtrl, false)
        f.typeText(text), after(2))
      step("enter " & text, proc (f: FrameInfo) =
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false), after(3))
    proc shoot(name: string) =
      proc save(f: FrameInfo) =
        if shots.len > 0 and f.savePng(shots / name): saved.add name
      step("picture " & name, save, after(4))

    step("shown", noop, proc (f: FrameInfo): bool = f.answered)
    proc eachTrace(f: FrameInfo) =
      var d = f.display
      d.gain = dgNormalized
      d.normStat = normMax
      d.normAround = false
      d.gainDb = 0
      d.breakModel = BreakModel(source: bmGiven, v1: 2500, interceptMs: 20)
      f.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    step("each trace, to the peak", eachTrace, proc (f: FrameInfo): bool =
      f.answered and f.display.gain == dgNormalized and not f.display.normAround)
    shoot("fbnorm-each.png")
    click("plot.gain")
    click("plot.gain around")
    step("the scope was picked", noop, proc (f: FrameInfo): bool =
      result = f.display.normAround and f.panel.around.mode == amOn and f.answered and
        f.panel.around.traces == Traces
      if result:
        let d = f.display
        doAssert d.normScope == perTrace and d.normBeforeMs == 20 and d.normAfterMs == 40
        doAssert not d.firstBreaks, "the overlay is not asked for"
        doAssert f.panel.around.whole == 1 and f.panel.around.interpolated == 3,
          "the count: " & $f.panel.around
        let label = gainBarLabel(d, f.panel.kind, f.panel.around)
        doAssert label == "Gain: normalized, around first break (-20/+40 ms)", "the label: " &
          label
        doAssert f.markOf("plot.gain around before").size.x > 0 and
          f.markOf("plot.gain around after").size.x > 0, "the window's boxes are not shown")
    typeInto("plot.gain around before", "10")
    typeInto("plot.gain around after", "45")
    step("the window", noop, proc (f: FrameInfo): bool =
      result = f.display.normBeforeMs == 10 and f.display.normAfterMs == 45 and f.answered
      if result:
        let label = gainBarLabel(f.display, f.panel.kind, f.panel.around)
        doAssert label == "Gain: normalized, around first break (-10/+45 ms)", "the label: " &
          label)
    shoot("fbnorm-popover.png")
    proc closeDropDown(f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    step("close the drop-down", closeDropDown, after(4))
    proc windowAgain(f: FrameInfo) =
      var d = f.display
      d.normBeforeMs = DefaultAroundBeforeMs
      d.normAfterMs = DefaultAroundAfterMs
      f.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    step("the same view, at the defaults", windowAgain, proc (f: FrameInfo): bool =
      f.answered and f.display.normAfterMs == 40 and f.display.normBeforeMs == 20)
    shoot("fbnorm-window.png")

    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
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
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 300, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[file], windowSize: (1800, 900), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert shots.len == 0 or saved.len == 3, "screenshots saved: " & $saved
  echo "tguiaround: ok"

when isMainModule:
  main()
