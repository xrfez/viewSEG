## The Vibrator signature window on a synthetic file with the vibrator codes shows who
## is who in one line and the two buttons (Swap mass and baseplate, Roles from the
## codes), and a damaged file is refused with one line in the Messages window and
## nothing shown.
##
## With B's combo removed, its box is missing. With Swap in the table, its position fails.
## Without the click handlers, B stays as recorded or Swap leaves the rows unchanged.
## Clearing M's polarity on choosing no trace failed the trace combo check.
## `VIBFRIENDLY_SHOT=<folder>` saves the roles, reversed, automatic and damaged views there.
##
## Needs a display: run under the tester.

import std/[assertions, options, os, strutils]
import viewSEG/core/[analysis, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, vibfiles]

proc shotDir(): string = getEnv("VIBFRIENDLY_SHOT")

proc runOne(path, dir: string; onFrame: proc (f: FrameInfo)) =
  let code = run(RunOptions(openPaths: @[path], windowSize: (1500, 1000), theme: forceDark,
    userThemeDir: some(dir / "no-user-themes"), indexCacheDir: some(dir / "cache"),
    onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code

proc main*() =
  withFixtures fx:
    block roles:
      var frames = 0
      var opened = false
      var done = false
      const Clicks = ["roles", "polarity B", "polarity B reversed", "polarity M",
        "polarity M automatic", "polarity B", "polarity M", "polarity M as recorded",
        "swap", "roles from codes", "role M", "role M none"]
      var step = 0
      proc onFrame(f: FrameInfo) =
        if f.index == 0: f.moveMouse(vec2(4, 4))
        inc frames
        if f.index > 1500:
          f.stop()
        elif not opened:
          let k = f.core.findPanel(MainPanel)
          if f.core.shownFile(k) >= 0 and f.core.panels[k].laidOut and frames > 20:
            opened = true
            frames = 0
            let base = f.core.sessions[f.core.shownFile(k)].base
            f.apply(Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base]))
        elif f.core.plots.len == 1:
          let w = f.core.plots[0]
          if not w.waiting and frames >= (if step == 0: 40 else: 6):
            let r = w.params.roles
            case step
            of 0:
              doAssert r.source == rsCodes
            of 1:
              let plate = f.markOf("new plot 1.polarity B")
              let swap = f.markOf("new plot 1.swap")
              doAssert f.markOf("new plot 1.polarity M").size.x > 0, "no mass polarity"
              doAssert plate.size.x > 0, "no baseplate polarity in the Roles table"
              doAssert swap.size.x > 0 and swap.pos.x < plate.pos.x and
                swap.pos.y >= plate.pos.y + plate.size.y,
                "the swap is not on a line of its own under the table"
              if shotDir().len > 0: discard f.savePng(shotDir() / "vibfriendly-roles.png")
            of 2:
              doAssert f.markOf("new plot 1.polarity B automatic").size.x == 0,
                "B offered its own Automatic"
            of 3, 8:
              doAssert r.massPolarity == poAsRecorded and r.baseplatePolarity == poReversed,
                "B alone should be reversed"
              if step == 3 and shotDir().len > 0:
                discard f.savePng(shotDir() / "vibfriendly-reversed.png")
            of 5:
              doAssert r.massPolarity == poAutomatic and r.baseplatePolarity == poReversed,
                "Automatic lost B's choice"
              if shotDir().len > 0: discard f.savePng(shotDir() / "vibfriendly-automatic.png")
            of 6:
              doAssert f.markOf("new plot 1.polarity B reversed").size.x == 0,
                "B opened under Automatic"
            of 9:
              doAssert r.mass == 2 and r.baseplate == 1 and r.massPolarity == poReversed and
                r.baseplatePolarity == poAsRecorded, "Swap did not exchange the rows"
            of 10:
              doAssert r.source == rsCodes and r.mass == 1 and r.baseplate == 2 and
                r.massPolarity == poReversed and r.baseplatePolarity == poAsRecorded,
                "Roles from the codes must leave polarity on the row"
            of Clicks.len:
              doAssert r.mass == -1 and r.massPolarity == poReversed and
                r.baseplatePolarity == poAsRecorded, "the trace combo moved the reversal"
              done = true
              f.stop()
            else: discard
            if not done:
              let target = f.markOf("new plot 1." & Clicks[step])
              doAssert target.size.x > 0, "missing " & Clicks[step]
              let at = vec2(target.pos.x + target.size.x / 2, target.pos.y + target.size.y / 2)
              f.moveMouse(at)
              f.pressMouse(at, true, 1)
              f.pressMouse(at, false, 1)
              inc step
              frames = 0
      runOne(fx.vibFourSegy(), fx.dir, onFrame)
      doAssert done, "the window did not come"
    block damaged:
      var frames = 0
      var done = false
      proc onFrame(f: FrameInfo) =
        if f.index == 0: f.moveMouse(vec2(4, 4))
        inc frames
        var said = false
        for e in f.core.log:
          if "looks damaged" in e.text: said = true
        if said and frames > 40:
          doAssert f.core.sessions.len == 0, "the damaged file was opened"
          if shotDir().len > 0: discard f.savePng(shotDir() / "vibfriendly-damaged.png")
          done = true
          f.stop()
        elif frames > 1500: f.stop()
      runOne(fx.damagedSegy(), fx.dir, onFrame)
      doAssert done, "the damaged file was not refused"
  echo "tguivibfriendly: ok"

when isMainModule:
  main()
