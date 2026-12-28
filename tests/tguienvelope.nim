## The Envelope window draws a phase curve only with a usable reference. The Phase
## selector sets the display mode and Reset restores Followed.
##
## Seen to fail with the trace's own phase restored in the stack: the plot had three
## panes before a reference was chosen. Without the prompt, its mark was missing.
##
## The windows are kept inside the main one (`keepInMainWindow`): on a loaded machine a tooltip
## that reaches past the window edge becomes a window of its own in the very frame a click is
## sent, and Dear ImGui's SDL backend takes that window for the one under the pointer, so the
## click opens nothing (seen under `taskset -c 0` with busy loops: 14 of 20 runs failed, with
## no viewport but the main one 0 of 6).
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[analysis, geometry, references, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc main*() =
  withFixtures fx:
    var steps: seq[Step] = @[]
    var pointAt: Vec2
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
        f.moveMouse(pointAt), after(3))
      step("click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true)
        f.pressMouse(pointAt, false), after(3))

    step("the record", noop, proc (f: FrameInfo): bool =
      template tiles: untyped = f.core.tiles(f.core.findPanel(MainPanel))
      f.panel.laidOut and tiles.len > 0 and tiles[tiles.high].request == f.panel.pending and
        f.panel.pending.gen == f.panel.requestGen)
    step("an envelope without a reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[0])),
      proc (f: FrameInfo): bool =
        result = f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.markOf("new plot 1.plot 1.data").size.x > 0
        if result:
          let w = f.core.plots[0]
          doAssert w.params.phaseShow == psFollowed
          doAssert w.result.plots.len == 2, "the Envelope drew phase without a reference"
          doAssert w.result.plots[1].title == "Instantaneous frequency"
          let prompt = f.markOf("new plot 1.phase reference prompt")
          let amplitude = f.markOf("new plot 1.plot 0.data")
          let frequency = f.markOf("new plot 1.plot 1.data")
          doAssert prompt.size.x > 0 and prompt.pos.y > amplitude.pos.y and
            prompt.pos.y + prompt.size.y <= frequency.pos.y,
            "the phase prompt is missing or misplaced")
    click("new plot 1.phase show")
    step("Followed is first", noop, proc (f: FrameInfo): bool =
      let followed = f.markOf("new plot 1.phase show Followed")
      let absolute = f.markOf("new plot 1.phase show Absolute")
      let signed = f.markOf("new plot 1.phase show Signed")
      result = absolute.size.x > 0
      if result:
        doAssert followed.size.x > 0 and followed.pos.y < absolute.pos.y and
          signed.size.x > 0 and absolute.pos.y < signed.pos.y)
    click("new plot 1.phase show Absolute")
    step("Absolute is remembered", noop, proc (f: FrameInfo): bool =
      result = f.core.plots[0].params.phaseShow == psAbsolute and not f.core.plots[0].waiting
      if result: doAssert f.core.settings.plotOptions.envelope.phaseShow == psAbsolute)
    click("new plot 1.reset")
    step("Reset follows phase", noop, proc (f: FrameInfo): bool =
      result = f.core.plots[0].params.phaseShow == psFollowed and not f.core.plots[0].waiting
      if result: doAssert f.core.settings.plotOptions.envelope.phaseShow == psFollowed)
    var refId = ""
    step("store a reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckStoreReference, refStore: StoredReference(name: "reference",
        trace: f.core.sessions[0].base + 1, fromMs: 0, toMs: -1))),
      proc (f: FrameInfo): bool =
        for entry in f.core.references.entries:
          if entry.name == "reference": refId = entry.id
        refId.len > 0)
    step("compare against the reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool =
        result = not f.core.plots[0].waiting and f.markOf("new plot 1.plot 2.data").size.x > 0
        if result:
          doAssert f.core.plots[0].result.plots[1].title == "Phase against the reference"
          doAssert f.markOf("new plot 1.phase reference prompt").size.x == 0)
    step("clear the reference", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: "")),
      proc (f: FrameInfo): bool =
        result = not f.core.plots[0].waiting and f.markOf("new plot 1.plot 1.data").size.x > 0
        if result:
          doAssert f.core.plots[0].result.plots.len == 2
          doAssert f.markOf("new plot 1.phase reference prompt").size.x > 0)
    step("no id conflict", noop, proc (f: FrameInfo): bool =
      doAssert not f.idConflict
      true)

    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if f.index == 0: f.keepInMainWindow # (see the module doc)
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[fx.spectrumSegy()],
      windowSize: (1400, 900), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguienvelope: ok"

when isMainModule: main()
