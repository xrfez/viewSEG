## The Seismic window's filters, headless, with real clicks and keys, on a
## SEG-D record with a time break and a pilot beside its 24 seismic traces:
## the strip has the filters' button and its Raw toggle is off and does
## nothing (nor does `P`) while there is no filter; the drop-down opens on a
## click and stays open while it is set: Band-pass gives the default
## corners and the plot is filtered (a tile whose reader filtered every
## trace of its request); typing a number into the f1 box and
## pressing Enter sends exactly that corner (the plot filtered again from
## the samples at hand: no read), Tab takes it and goes on to the f2 box, a
## number out of order is refused with a line and leaves the corner; "+ 60 Hz" adds a notch
## at 60 Hz with two harmonics; a notch width narrower than 1/T of the record is taken
## with a warning in the same line (a wider one clears it); the Aux box filters the auxiliary traces
## too; `P` shows the traces raw (the strip says so) and processed again,
## and the project keeps the filters for a new plot.
##
## Seen to fail: with the f1 box taking nothing (`hertz` returning false),
## "f1 typed did not happen"; with `filterKeys` not called, "P did not show the traces raw";
## with the width box giving no warning, "a narrow notch warned of" never happened.
## Saving the whole plot on Raw persisted the agent's low-cut.
## Replacing processing on the Raw command left Raw off and cleared the filters.
## Saving the whole plot on a band edit persisted the agent's notch.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves filters-popup.png there.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[agentlevels, geometry, projectnif, state]
import viewSEG/ui/imgui/[app, plotfilters]
import utils/[fixtures, waiting, tilefixtures]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]
template processing(f: FrameInfo): Processing = f.panel.layers[0].processing

proc answered(f: FrameInfo): bool =
  template tiles: untyped = f.core.tiles(f.core.findPanel(MainPanel))
  f.panel.laidOut and tiles.len > 0 and tiles[tiles.high].request == f.panel.pending and
    f.panel.pending.gen == f.panel.requestGen

proc lastTile(f: FrameInfo): lent Tile =
  f.core.tiles(f.core.findPanel(MainPanel)).lastTile

proc main*() =

  withFixtures fx:
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0 # frames since the step began, at `since`
    var since = getMonoTime()
    var failed = ""
    var pointAt: Vec2
    var dragged: seq[float64] # f2 as each new tile came while the button was held
    var lastId = 0'u64
    var shots = getEnv("VIEWSEG_SCREENSHOTS")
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
    proc key(k: SimKey) =
      step("key " & $k, proc (f: FrameInfo) =
        f.pressKey(k, true)
        f.pressKey(k, false), after(3))

    step("the record", noop, proc (f: FrameInfo): bool =
      result = f.answered and f.panel.layout.traces == 24
      if result:
        doAssert f.markOf("plot.filters").size.x > 0 and f.markOf("plot.filters raw").size.x > 0,
          "no filters in the strip"
        doAssert not f.processing.hasFilters and f.lastTile.filtered == 0)
    # P with no filter: nothing (the plot has the focus once clicked)
    click("plot.data")
    key(skP)
    step("P with no filter", noop, proc (f: FrameInfo): bool =
      doAssert not f.processing.raw, "P turned raw on with no filter"
      true)
    step("temporary low-cut", proc (f: FrameInfo) =
      f.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      f.apply(Command(kind: ckProcessing, panel: MainPanel, origin: coAgent,
        processing: Processing(band: pbLowCut, f1: 2, f2: 6))),
      proc (f: FrameInfo): bool = f.processing.band == pbLowCut and f.answered)
    click("plot.filters raw")
    step("Raw is local", noop, proc (f: FrameInfo): bool =
      result = f.answered
      if result:
        doAssert f.processing.raw, "Raw did not toggle the panel"
        doAssert f.core.project.doc.processing == Processing(),
          "Raw stored the agent's low-cut")
    click("plot.data")
    key(skP)
    step("P is local", noop, proc (f: FrameInfo): bool =
      result = not f.processing.raw and f.answered
      if result:
        doAssert f.core.project.doc.processing == Processing(),
          "P stored the agent's low-cut")
    step("temporary notch", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, origin: coAgent,
        processing: Processing(notches: @[NotchFilter(hz: 33)]))),
      proc (f: FrameInfo): bool = f.processing.notches.len == 1 and f.answered)
    click("plot.filters")
    step("the drop-down", noop, proc (f: FrameInfo): bool =
      f.markOf("plot.filters band band-pass").size.x > 0)
    click("plot.filters band band-pass")
    step("band-pass", noop, proc (f: FrameInfo): bool =
      result = f.processing.band == pbBandPass and f.answered and f.lastTile.filtered > 0
      if result:
        doAssert f.lastTile.filtered == f.lastTile.request.count
        doAssert f.markOf("plot.filters f2").size.x > 0, "the drop-down closed"
        doAssert f.core.project.doc.processing.notches.len == 0,
          "band edit stored the agent's notch"
        lastId = f.lastTile.id)
    step("remove temporary notch", proc (f: FrameInfo) =
      var pr = f.processing
      pr.notches = @[]
      f.apply(Command(kind: ckProcessing, panel: MainPanel, origin: coAgent, processing: pr)),
      proc (f: FrameInfo): bool = f.processing.notches.len == 0 and f.answered)
    click("plot.filters dc mean")
    step("DC removal", noop, proc (f: FrameInfo): bool =
      f.processing.dc == dcMean and f.answered)
    # type into the low-cut's start box: exactly what was typed is the corner
    proc typeBox(mark, text: string; enter: bool) =
      click(mark)
      step("type " & text, proc (f: FrameInfo) =
        doAssert f.typing, mark & " does not take the keys"
        f.pressKey(skCtrl, true, {smCtrl})
        f.typeText("a")
        f.pressKey(skCtrl, false)
        f.typeText(text)
        if enter:
          f.pressKey(skEnter, true)
          f.pressKey(skEnter, false)
        else:
          f.pressKey(skTab, true)
          f.pressKey(skTab, false), after(4))
    typeBox("plot.filters f1", "3.123456", true)
    step("f1 typed", noop, proc (f: FrameInfo): bool =
      result = f.processing.f1 == 3.123456 and f.answered
      if result: doAssert f.lastTile.cached and f.lastTile.chunks == 0, "a typed corner read the file")
    # Tab takes f1's number and goes to the next box (f2), where the typing goes on
    typeBox("plot.filters f1", "4.5", false)
    step("Tab to f2", noop, proc (f: FrameInfo): bool =
      result = f.processing.f1 == 4.5 and f.typing
      if result:
        f.typeText("9.25")
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false))
    step("f2 typed", noop, proc (f: FrameInfo): bool =
      result = f.processing.f2 == 9.25 and f.answered
      if result: lastId = f.lastTile.id)
    # an impossible number is refused with a line, and the corner stays
    typeBox("plot.filters f1", "50", true)
    step("f1 refused", noop, proc (f: FrameInfo): bool =
      result = f.markOf("plot.filters refused").size.x > 0
      if result: doAssert f.processing.f1 == 4.5, "an impossible f1 was taken: " & $f.processing.f1)
    typeBox("plot.filters f1", "5", true)
    step("a good number takes the line away", noop, proc (f: FrameInfo): bool =
      result = f.processing.f1 == 5.0 and f.markOf("plot.filters refused").size.x == 0)
    click("plot.filters notch add 60")
    step("a notch", noop, proc (f: FrameInfo): bool =
      result = f.processing.notches.len == 1 and f.answered
      if result:
        doAssert f.processing.notches[0].hz == 60 and f.processing.notches[0].harmonics == 3
        doAssert "notch 60 Hz x3" in label(f.processing), label(f.processing)
        if shots.len > 0:
          doAssert f.savePng(shots / "filters-popup.png"))
    # a notch narrower than 1/T of the record is taken, with a warning in the refusals' line
    typeBox("plot.filters notch 0 width", "0.1", true)
    step("a narrow notch warned of", noop, proc (f: FrameInfo): bool =
      result = f.processing.notches.len == 1 and f.processing.notches[0].widthHz == 0.1 and
        f.markOf("plot.filters refused").size.x > 0)
    typeBox("plot.filters notch 0 width", "2", true)
    step("a wide notch has no warning", noop, proc (f: FrameInfo): bool =
      result = f.processing.notches[0].widthHz == 2.0 and
        f.markOf("plot.filters refused").size.x == 0)
    click("plot.filters aux")
    step("aux", noop, proc (f: FrameInfo): bool =
      result = f.processing.aux and f.answered)
    key(skEscape)
    click("plot.data")
    key(skP)
    step("raw", noop, proc (f: FrameInfo): bool =
      result = f.answered
      if result:
        doAssert f.processing.raw, "P did not show the traces raw"
        doAssert f.lastTile.filtered == 0 and f.lastTile.cached)
    key(skP)
    step("processed", noop, proc (f: FrameInfo): bool =
      result = f.answered and not f.processing.raw and f.lastTile.filtered > 0)
    var want: Processing
    step("kept", noop, proc (f: FrameInfo): bool =
      want = f.processing
      want.raw = false
      true)

    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let config = fx.dir / "config"
    let code = run(RunOptions(persist: true, configDir: some(config), logDir: some(config / "logs"),
      openPaths: @[fx.twoSetSegd()],
      windowSize: (1400, 900), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    var problems: seq[string]
    let back = readProject(readFile(config / "default" / "project.nif"), "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.processing == want, "the project stored " & $back.processing
    echo "tguiprocessing: ", steps.len, " steps"

when isMainModule:
  main()
