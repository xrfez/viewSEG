## Project > Program settings, the Agent section, in the running frontend: four radios
## with the saved level selected, a click on "Change" sets the live level and
## the kept one, and the status line's chip follows (it shows only while agent
## control is on). A click on the chip scrolls Settings to the section. With
## VIEWSEG_SCREENSHOTS set, saves the two pictures.
##
## Seen to fail: with the chip's click not scrolling, the Agent radios stayed below the
## window's edge and "change chosen" never happened; with the radios issuing no `ckAgentLevel`, "change chosen"
## found the level still keep; with the chip's level not passed to the status
## bar, "the chip follows" found the chip as wide as for keep.
##
## Needs a display: run under the tester, which gives each file its own.

import std/[math, options, os]
import viewSEG/core/[agentlevels, geometry, state]
import viewSEG/ui/imgui/app
import utils/fixtures

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc main*() =

  withFixtures fx:
    var steps: seq[Step] = @[]
    var pointAt: Vec2
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc click(mark: string) =
      step("to " & mark, proc (f: FrameInfo) =
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        pointAt = r.centre
        f.moveMouse(pointAt), proc (f: FrameInfo): bool = true)
      step("click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true)
        f.pressMouse(pointAt, false), proc (f: FrameInfo): bool = true)
    proc shot(name: string) =
      proc save(f: FrameInfo) =
        let shots = getEnv("VIEWSEG_SCREENSHOTS")
        if shots.len > 0:
          createDir(shots)
          doAssert f.savePng(shots / name), "cannot save the screenshot"
      proc always(f: FrameInfo): bool = true
      step("picture " & name, save, always)

    step("the window", noop, proc (f: FrameInfo): bool =
      f.markOf("menu.Tools").size.x > 0)
    step("agent control on", proc (f: FrameInfo) = f.setAgentControl(true),
      proc (f: FrameInfo): bool = f.markOf("status.agent level").size.x > 0)
    click("menu.Project")
    click("menu.Program settings...")
    click("status.agent level") # scrolls the open window to the Agent section
    var keepWidth = 0.0'f32
    step("the chip for keep", proc (f: FrameInfo) = keepWidth = f.markOf(
        "status.agent level").size.x,
      proc (f: FrameInfo): bool = keepWidth > 0)
    step("four radios, keep selected", noop, proc (f: FrameInfo): bool =
      result = f.markOf("settings.agent write").size.x > 0
      if result:
        for level in AgentLevel:
          doAssert f.markOf("settings.agent " & agentLevelWord(level)).size.x > 0
        doAssert f.core.agentLevel == alKeep and f.core.settings.agent.level == alKeep)
    shot("agent-section.png")
    click("settings.agent change")
    step("change chosen", noop, proc (f: FrameInfo): bool =
      f.core.agentLevel == alChange and f.core.settings.agent.level == alChange)
    step("the chip follows", noop, proc (f: FrameInfo): bool =
      f.markOf("status.agent level").size.x > keepWidth)
    shot("status-chip.png")

    var at = 0
    var started = false
    var wait = 0
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        wait = 0
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif wait > 800:
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1400, 900), agentSocket: fx.socketPath(),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguiagentsettings: ok"

when isMainModule:
  main()
