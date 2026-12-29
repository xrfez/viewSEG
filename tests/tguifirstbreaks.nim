## The first-break overlay in the running frontend, headless, driven by real
## clicks: the Seismic window's strip has its button ("plot.First-break
## overlay") and the View menu its ticked item ("menu.First-break
## overlay"), off at first; each turns the overlay on and off, and it is the
## same setting. With it on, the plot draws a bar across each trace at the
## time the model expects the first break and another at the pick, marked
## "plot.first break model N" and "plot.first break pick N" (N the position),
## where the position is where the traces are drawn: each bar centred on its
## trace's column and at the pixel row of its time, as the view's own mapping
## (`screenAt`) gives them, the planted mis-positioned trace's pick below its
## model by about its delay, with a link between the two, and no link on a
## trace that agrees. Hovering the planted trace says model, pick and the
## difference in the status bar; a file with no offsets draws the picks alone and says in
## the plot's key that the model needs a survey or coordinates. The overlay
## is the window's: the next run of the program, in the same settings
## folder, starts with it on. While a sort is on its way (its drive hangs) the picture is still
## the old order's: neither the overlay's marks nor the noise area's band is drawn over it, and
## both come back with the picture in the new order.
##
## With `VIEWSEG_SCREENSHOTS=<dir>` the window is saved with the overlay on,
## wiggle and density, zoomed on the planted trace, and with the button's
## tooltip, in both themes (firstbreaks-*.png).
##
## Seen to fail: with the bars' trace taken as the position instead of the trace the
## plot's order puts there, "position 0 model bar at 225.0, its time at 392.55" (the
## sorted step); with the menu's action not toggling, "the menu did not turn the
## overlay off"; with the pick bar drawn at the model's time, "position 20 pick bar at
## 296.0, its time at 310.77". Without the key's marked rectangle, the count mark is
## absent after a verdict.
## Without the stale suffix, "the key does not say marked 1, stale after a kill".
## With room for the suffix kept while hand picking is off, "the key keeps room for words it does
## not say".
## With zero as the note slot's minimum, "the key does not say why there is no model".
## Without named line-mode stored marks, "the kept verdict is missing in line mode".
## With the key counting the whole file, "the second record's key counts the first record's mark".
## Without the stored-mark readout, hovering the marked trace loses its verdict and reason.
## Without the completion check, recomputing picks shows a verdict with a false stale reason.
## Without the file-time label, a shifted pick and its override read as times on the same scale.
## Ignoring the pick visibility switch adds the mark to the readout with picks hidden.
## Ignoring the trace match adds the next trace's mark to the unmarked trace's readout.
## Ignoring the end of the mark rows raises an IndexDefect when there are no marks.
## Omitting the onset output or its readout reason failed "no earlier onset in the trace readout".
## Without `not sorting` on the first breaks in tracepanel.nim, "first-break marks of the new order
## over the old picture"; without it on the noise area, "a noise band of the new order over the
## old picture".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, importutils, math, monotimes, options, os, strutils]
from parseSEG import TraceKeys
import viewSEG/core/[geometry, noisearea, orientation, state, viewport]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/fittext import textWidth
import viewSEG/core/[command, session]
from viewSEG/core/app/pickstate import basisOf
import viewSEG/core/records/pickstore
import viewSEG/view/[breakbars, maplayers]
import utils/[breakfiles, defaultproj, faultyfs, fixtures, waiting]

var waited = 0 ## frames since the step's action

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc ready(f: FrameInfo): bool =
  f.panel.laidOut and f.core.tiles(f.core.findPanel(MainPanel)).len > 0 and
    f.core.jobs.active.len == 0 and f.markOf("plot.data").size.x > 0

proc shown(f: FrameInfo): bool =
  ## The overlay's result is in and drawn.
  let i = f.core.breaksIndex(f.core.findPanel(MainPanel))
  i >= 0 and f.core.firstBreaks[i].state == bkDone and f.markOf("plot.first break key").size.x > 0

proc barsOnTheTraces(f: FrameInfo; planted: int) =
  ## Every bar of the frame is on its trace's column and at its time (the
  ## view's own mapping), the planted trace (at position `planted`, where the
  ## plot's order puts it) is the one with a link.
  let plot = f.markOf("plot.data")
  let view = f.panel.view
  let ppm = plot.size.y / float32(view.timeMs.hi - view.timeMs.lo)
  let layout = f.panel.layout
  let want = f.core.firstBreaks[f.core.breaksIndex(f.core.findPanel(MainPanel))]
  var checked = 0
  for p in 0 ..< layout.traces:
    let (mm, pm) = (f.markOf("plot.first break model " & $p),
      f.markOf("plot.first break pick " & $p))
    if mm.size.x > 0 and pm.size.x > 0:
      let trace = f.panel.shown[p]
      let (tm, tp) = (want.modelOf(trace), want.pickOf(trace))
      let (sm, sp) = (view.screenAt(plot, DataPoint(x: float64(p), tMs: tm)),
        view.screenAt(plot, DataPoint(x: float64(p), tMs: tp)))
      doAssert abs(mm.centre.x - sm.x) <= 1.5 and abs(pm.centre.x - sp.x) <= 1.5,
        "position " & $p & " bars are not on its column"
      doAssert abs(mm.centre.y - sm.y) <= 2.5, "position " & $p & " model bar at " &
        $mm.centre.y & ", its time at " & $sm.y
      doAssert abs(pm.centre.y - sp.y) <= 2.5, "position " & $p & " pick bar at " &
        $pm.centre.y & ", its time at " & $sp.y
      let linked = f.markOf("plot.first break link " & $p).size.y > 0
      doAssert linked == (trace == PlantedTrace), "position " & $p & " (trace " & $trace &
        "): link " & $linked & ", difference " & $(tp - tm)
      inc checked
  doAssert checked >= Traces - 4, "bars on " & $checked & " traces"
  let (mm, pm) = (f.markOf("plot.first break model " & $planted),
    f.markOf("plot.first break pick " & $planted))
  doAssert f.panel.shown[planted] == PlantedTrace, "the planted trace is not at " & $planted
  doAssert pm.centre.y - mm.centre.y >= 0.5 * PlantedMs * ppm,
    "the planted pick is not below its model: " & $(pm.centre.y - mm.centre.y)

proc runSteps(name: string; opts: RunOptions; steps: seq[Step]) =
  var at = 0
  var started = false
  var wait = 0
  var since = getMonoTime()
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      (wait, since) = (0, getMonoTime())
    else:
      inc wait
      waited = wait
      if wait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 400, since):
        failed = name & ": " & steps[at].name & " did not happen"
        f.stop()
  var o = opts
  o.onFrame = onFrame
  let code = run(o)
  doAssert code == 0, name & ": run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, name & ": stopped at " & steps[min(at, steps.high)].name

proc session(fx: Fixtures; name: string; choice: ThemeChoice; file: string;
    wantOn: bool; assertions: bool) =
  ## One run of the program on `file`: with `wantOn` the overlay is on from
  ## the start (the setting kept by the run before), else it is turned on
  ## and off by the button and the menu; `assertions` also checks the geometry.
  let config = fx.dir / ("config-" & name)
  createDir(config)
  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  let opts = RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: choice,
    persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
    indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
  var steps: seq[Step]
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc noop(f: FrameInfo) = discard
  proc shoot(f: FrameInfo; what: string) =
    if shots.len > 0:
      createDir(shots)
      doAssert f.savePng(shots / ("firstbreaks-" & what & ".png")), "cannot save " & what
  proc setDisplay(f: FrameInfo; mode: DisplayMode) =
    var d = f.panel.layers[0].display
    d.mode = mode
    f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))

  if wantOn:
    step("on from the start", noop, proc (f: FrameInfo): bool =
      result = f.ready and f.core.breaksOn(MainPanel) and f.shown
      if result: doAssert f.markOf("plot.first break model 3").size.x > 0, "no bars")
  else:
    step("off at first", noop, proc (f: FrameInfo): bool =
      result = f.ready
      if result:
        doAssert f.markOf("plot.First-break overlay").size.x > 0, "no button on the strip"
        doAssert not f.core.breaksOn(MainPanel), "on by default"
        doAssert f.markOf("plot.first break key").size.x == 0 and
          f.markNames("plot.first break").len == 0, "bars drawn while off"
        doAssert f.core.firstBreaks.len == 0, "work done while off")
    step("the button turns it on", proc (f: FrameInfo) =
      f.click(f.markOf("plot.First-break overlay").centre), proc (f: FrameInfo): bool =
      f.core.breaksOn(MainPanel) and f.shown)
  if assertions:
    step("the bars are on the traces", noop, proc (f: FrameInfo): bool =
      f.barsOnTheTraces(PlantedTrace)
      # the key is in the strip, never over the traces
      let (key, data) = (f.markOf("plot.first break key"), f.markOf("plot.data"))
      doAssert key.size.x > 0 and (key.pos.y + key.size.y <= data.pos.y or
        key.pos.x + key.size.x <= data.pos.x or key.pos.x >= data.pos.x + data.size.x or
        key.pos.y >= data.pos.y + data.size.y), "the key is over the plot: " & $key & " " & $data
      true)
    proc filter(f: FrameInfo; on: set[MapFilter]) =
      var settings = f.core.settings
      settings.map.filters = on
      settings.noise.choice = if on == {}: ncAuto else: ncRadius
      f.apply(Command(kind: ckSettings, settings: settings))
    step("the noise area's band", proc (f: FrameInfo) = f.filter({mfNoisy}),
      proc (f: FrameInfo): bool = f.markOf("plot.noise area 1").size.x > 0)
    step("a sort on its way", proc (f: FrameInfo) =
      fault(file, fkHang, {foMapped})
      f.apply(Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfChannel, descending: true)])), proc (f: FrameInfo): bool =
      result = f.panel.shown[0] == Traces - 1 and f.markOf("plot.sorting").size.x > 0
      if result:
        doAssert f.core.tiles(f.core.findPanel(MainPanel)).len > 0, "the old picture is gone"
        let breaks = f.markNames("plot.first break model ").len +
          f.markNames("plot.first break pick ").len + f.markNames("plot.first break link ").len
        let bands = f.markNames("plot.noise area").len
        faultyfs.release(file) # before a failure: a hung read keeps the program from ending
        doAssert breaks == 0, "first-break marks of the new order over the old picture"
        doAssert bands == 0, "a noise band of the new order over the old picture")
    step("sorted: the other way round", noop, proc (f: FrameInfo): bool =
      result = f.panel.shown.len == Traces and f.panel.shown[0] == Traces - 1 and f.shown and
        f.markOf("plot.first break pick " & $(Traces - 1 - PlantedTrace)).size.x > 0 and
        not f.core.sorting(f.core.findPanel(MainPanel))
      if result:
        f.barsOnTheTraces(Traces - 1 - PlantedTrace)
        doAssert f.markOf("plot.noise area 1").size.x > 0, "the noise band did not come back")
    step("back to the file's order", proc (f: FrameInfo) =
      f.filter({})
      f.apply(Command(kind: ckSort, panel: MainPanel, order: @[])), proc (f: FrameInfo): bool =
      f.panel.shown.len == Traces and f.panel.shown[0] == 0 and
        not f.core.sorting(f.core.findPanel(MainPanel)))
    step("hover the planted trace", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("plot.first break pick " & $PlantedTrace).centre),
      proc (f: FrameInfo): bool =
      result = f.markOf("status.firstbreak").size.x > 0
      if result:
        let say = f.pick.breaks
        doAssert "model" in say and "pick" in say and "+" in say and " ms" in say, say)
  step("a shot of it", proc (f: FrameInfo) = f.moveMouse(vec2(2, 2)),
    proc (f: FrameInfo): bool =
    f.shoot(name & "-wiggle")
    true)
  if shots.len > 0:
    step("density", proc (f: FrameInfo) = f.setDisplay(dmDensity), proc (f: FrameInfo): bool =
      result = f.panel.layers[0].display.mode == dmDensity and f.shown and f.ready
      if result: f.shoot(name & "-density"))
    step("wiggle over density", proc (f: FrameInfo) = f.setDisplay(dmWiggleDensity),
      proc (f: FrameInfo): bool =
      result = f.panel.layers[0].display.mode == dmWiggleDensity and f.shown and f.ready
      if result: f.shoot(name & "-wiggle-over-density"))
    step("wiggle", proc (f: FrameInfo) = f.setDisplay(dmWiggle), proc (f: FrameInfo): bool =
      f.panel.layers[0].display.mode == dmWiggle and f.shown and f.ready)
    step("zoomed on the planted trace", proc (f: FrameInfo) =
      let i = f.core.breaksIndex(f.core.findPanel(MainPanel))
      let tm = f.core.firstBreaks[i].modelOf(PlantedTrace)
      var v = f.panel.view
      v.traces = Span(lo: float64(PlantedTrace) - 3.5, hi: float64(PlantedTrace) + 3.5)
      v.timeMs = Span(lo: tm - 60, hi: tm + 200)
      f.showView(v),
      proc (f: FrameInfo): bool =
      result = f.panel.view.traces.hi - f.panel.view.traces.lo < 10 and f.ready and f.shown
      if result: f.shoot(name & "-zoomed"))
    step("the button's tooltip", proc (f: FrameInfo) =
      f.keepInMainWindow()
      f.moveMouse(f.markOf("plot.First-break overlay").centre), proc (f: FrameInfo): bool =
      result = waited > 60
      if result: f.shoot(name & "-tooltip"))
  if not wantOn:
    step("the menu turns it off", proc (f: FrameInfo) =
      f.click(f.markOf("menu.View").centre), proc (f: FrameInfo): bool =
      f.markOf("menu.First-break overlay").size.x > 0)
    step("the menu item", proc (f: FrameInfo) =
      f.click(f.markOf("menu.First-break overlay").centre), proc (f: FrameInfo): bool =
      result = not f.core.breaksOn(MainPanel)
      doAssert waited < 200 or result, "the menu did not turn the overlay off"
      if result: doAssert f.markOf("plot.first break key").size.x == 0, "still drawn")
    step("the menu turns it on", proc (f: FrameInfo) =
      f.click(f.markOf("menu.View").centre), proc (f: FrameInfo): bool =
      f.markOf("menu.First-break overlay").size.x > 0)
    step("the menu item again", proc (f: FrameInfo) =
      f.click(f.markOf("menu.First-break overlay").centre), proc (f: FrameInfo): bool =
      doAssert waited < 200 or f.core.breaksOn(MainPanel),
        "the menu did not turn the overlay on"
      f.core.breaksOn(MainPanel) and f.shown)
  runSteps(name, opts, steps)

proc main*() =
  faultyfs.install()
  withFixtures fx:
    let file = fx.shotSegy("gui.sgy", gHeaderOffset)
    session(fx, "dark", forceDark, file, wantOn = false, assertions = true)
    # the setting is the window's: the next run starts with it on
    session(fx, "dark", forceDark, file, wantOn = true, assertions = true)
    session(fx, "light", forceLight, file, wantOn = false, assertions = false)

  block noOffsetsPicksAloneAndWhy:
    withFixtures fx:
      let file = fx.earlierShot()
      var steps: seq[Step]
      let config = fx.dir / "config-none"
      createDir(config)
      let opts = RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: forceDark,
        persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
      steps.add Step(name: "on", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        if not f.ready: return false
        if not f.core.breaksOn(MainPanel):
          var d = f.panel.layers[0].display
          d.firstBreaks = true
          f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
          return false
        result = f.shown and f.markOf("plot.first break pick 1").size.x > 0
        if result:
          doAssert f.markOf("plot.first break model 1").size.x == 0, "a model without offsets"
          doAssert f.markOf("plot.first break pick 0").size.x == 0, "a weak pick drawn by default"
          doAssert f.markOf("plot.first break note").size.x > 0,
            "the key does not say why there is no model")
      steps.add Step(name: "show weak picks", act: proc (f: FrameInfo) =
        var d = f.panel.layers[0].display
        d.breakShowWeak = true
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d)),
        done: proc (f: FrameInfo): bool =
        f.markOf("plot.first break pick 0").size.x > 0)
      steps.add Step(name: "read the weak pick", act: proc (f: FrameInfo) =
        f.moveMouse(f.markOf("plot.first break pick 0").centre),
        done: proc (f: FrameInfo): bool =
        result = f.pick.found and f.pick.trace == 0 and
          f.markOf("status.firstbreak").size.x > 0
        if result:
          doAssert "cannot judge: earlier onset at 418.0 ms" in f.pick.breaks,
            "no earlier onset in the trace readout: " & f.pick.breaks)
      runSteps("no offsets", opts, steps)

  block storedMarksOnThePlot:
    ## A stored verdict (the agent's `pick verdict`) is drawn on the trace's pick, named
    ## "plot.first break kept N"; not with the overlay off.
    withFixtures fx:
      const WideTraces = 600
      const CurrentSuffix = "; agent: good, a clear break, override 412.0 ms file time"
      const PlotMenu = "plot.menu.kill"
      let file = fx.customShot("marks.sgy", WideTraces + Traces,
          proc (i: int; k: var TraceKeys): float64 =
        if i >= WideTraces:
          k.record = 2
          k.channel = float64(i - WideTraces + 1)
        arrivalMs(k.offset))
      let config = fx.dir / "config-marks"
      let proj = makeDefaultProject(config)
      let opts = RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: forceDark,
        persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
        project: some(proj))
      var steps: seq[Step]
      var currentBasis = 0'u64
      var storedKeyWidth = 0'f32
      proc toggle(f: FrameInfo; on: bool) =
        var d = f.panel.layers[0].display
        d.firstBreaks = on
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
      proc tracePoint(f: FrameInfo; trace: int): Vec2 =
        f.panel.view.screenAt(f.markOf("plot.data"), DataPoint(x: float64(trace), tMs: 200))
      proc readoutIs(f: FrameInfo; trace: int; suffix: string): bool =
        result = f.pick.found and f.pick.trace == trace and f.markOf("status.firstbreak").size.x > 0
        if result:
          let k = f.core.findPanel(MainPanel)
          let base = f.core.shownBreaks(k).readoutText(trace, f.core.editsOf(k))
          doAssert f.pick.breaks == base & suffix, "wrong stored-mark readout: " & f.pick.breaks
      steps.add Step(name: "overlay on", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        if not f.ready: return false
        if not f.core.breaksOn(MainPanel):
          f.toggle(true)
          return false
        result = f.shown
        if result:
          let width = f.markOf("plot.data").size.x
          doAssert width / float32(f.panel.view.traces.hi - f.panel.view.traces.lo) < LineBelow,
            "the stored-mark record is not in line mode"
          doAssert f.markNames("plot.first break kept").len == 0, "a mark with none stored"
          doAssert f.markOf("plot.first break key marked").size.x == 0)
      steps.add Step(name: "a verdict is kept and drawn", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        let k = f.core.findPanel(MainPanel)
        if waited mod 15 == 1 and f.core.pickWritesOut.len == 0 and
            f.core.shownPickRows(k).len == 0:
          f.apply(Command(kind: ckPickVerdict, origin: coAgent, panel: MainPanel,
            trace: f.core.sessions[f.core.shownFile(k)].base + 1, verdict: pvGood,
            pickMs: some(412.0), reason: "a clear break"))
        result = f.core.shownPickRows(k).len == 1 and
          f.markOf("plot.first break key marked").size.x > 0
        if result:
          doAssert f.markOf("plot.first break kept 1").size.x > 0,
            "the kept verdict is missing in line mode"
          doAssert f.markOf("plot.first break key marked 1").size.x > 0,
            "the key does not say marked 1 for a current verdict"
          currentBasis = f.core.shownPickRows(k)[0].basis)
      steps.add Step(name: "hover an unmarked trace", act: proc (f: FrameInfo) =
        f.moveMouse(f.tracePoint(0)),
        done: proc (f: FrameInfo): bool = f.readoutIs(0, ""))
      # Hold the computing state for several frames so the test cannot race the picker.
      privateAccess(FrameInfo)
      privateAccess(AppState)
      var finished: FirstBreaks
      steps.add Step(name: "hover while picks are recomputed", act: proc (f: FrameInfo) =
        let i = f.core.breaksIndex(f.core.findPanel(MainPanel))
        finished = f.core.firstBreaks[i]
        f.ui.core.breaks[i] = FirstBreaks(key: finished.key, state: bkComputing)
        f.ui.core.breakViews.setLen(0)
        f.moveMouse(f.tracePoint(1)),
        done: proc (f: FrameInfo): bool =
        result = f.pick.found and f.pick.trace == 1
        if result:
          let k = f.core.findPanel(MainPanel)
          doAssert f.core.breaksIndex(k) >= 0 and f.core.shownBreaks(k).state == bkComputing
          doAssert f.pick.breaks.len == 0, "mark during recomputation: " & f.pick.breaks
          f.ui.core.breaks[f.core.breaksIndex(k)] = finished
          f.ui.core.breakViews.setLen(0))
      steps.add Step(name: "hover the shifted marked trace", act: proc (f: FrameInfo) =
        let k = f.core.findPanel(MainPanel)
        let base = f.core.sessions[f.core.shownFile(k)].base
        f.apply(Command(kind: ckTimeShift, panel: MainPanel, edited: @[base + 1],
          on: true, ms: 100.0))
        f.moveMouse(f.tracePoint(1)),
        done: proc (f: FrameInfo): bool =
        result = f.readoutIs(1, CurrentSuffix)
        if result:
          let shifted = formatFloat(finished.pickOf(1) + 100.0, ffDecimal, 1)
          doAssert "pick " & shifted & " ms" in f.pick.breaks,
            "the pick did not shift")
      steps.add Step(name: "open the marked trace's menu", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        if waited == 3: f.pressMouse(f.tracePoint(1), true, button = 3)
        if waited == 5: f.pressMouse(f.tracePoint(1), false, button = 3)
        result = waited > 6 and f.markOf(PlotMenu).size.x > 0)
      steps.add Step(name: "read the held verdict over the menu", act: proc (f: FrameInfo) =
        f.moveMouse(f.markOf(PlotMenu).centre),
        done: proc (f: FrameInfo): bool =
        f.markOf(PlotMenu).size.x > 0 and f.readoutIs(1, CurrentSuffix))
      steps.add Step(name: "close the trace menu", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        let outside = f.tracePoint(WideTraces div 2)
        if waited == 3: f.pressMouse(outside, true)
        if waited == 5: f.pressMouse(outside, false)
        result = waited > 6 and f.markOf(PlotMenu).size.x == 0)
      steps.add Step(name: "a kill makes the verdict stale", act: proc (f: FrameInfo) =
        storedKeyWidth = f.markOf("plot.first break key marked").size.x
        let k = f.core.findPanel(MainPanel)
        let base = f.core.sessions[f.core.shownFile(k)].base
        f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 2],
          on: true)), done: proc (f: FrameInfo): bool =
        let k = f.core.findPanel(MainPanel)
        result = f.shown and basisOf(f.core.shownBreaks(k)) != currentBasis
        if result:
          doAssert f.markOf("plot.first break key marked 1, stale").size.x > 0,
            "the key does not say marked 1, stale after a kill"
          let grown = f.markOf("plot.first break key marked").size.x - storedKeyWidth
          doAssert abs(grown - textWidth(", stale")) <= 1,
            "the key keeps room for words it does not say: " & $grown
          doAssert f.markOf("plot.first break kept 1").size.x > 0,
            "the stale verdict is missing in line mode")
      steps.add Step(name: "read the stale verdict", act: proc (f: FrameInfo) =
        f.moveMouse(f.tracePoint(1)),
        done: proc (f: FrameInfo): bool =
        f.readoutIs(1, CurrentSuffix & ", judged with other pick settings"))
      steps.add Step(name: "picks hidden", act: proc (f: FrameInfo) =
        f.click(f.markOf("plot.first break key pick").centre), done: proc (f: FrameInfo): bool =
        result = not f.panel.layers[0].display.breakShowPicks
        if result:
          doAssert f.markOf("plot.first break key marked").size.x == 0
          doAssert f.markOf("plot.first break kept 1").size.x == 0)
      steps.add Step(name: "hover with picks hidden", act: proc (f: FrameInfo) =
        f.moveMouse(f.tracePoint(1)),
        done: proc (f: FrameInfo): bool = f.readoutIs(1, ""))
      steps.add Step(name: "picks shown", act: proc (f: FrameInfo) =
        f.click(f.markOf("plot.first break key pick").centre), done: proc (f: FrameInfo): bool =
        f.panel.layers[0].display.breakShowPicks and
          f.markOf("plot.first break key marked 1, stale").size.x > 0)
      steps.add Step(name: "the second record has no verdict", act: proc (f: FrameInfo) =
        f.apply(Command(kind: ckGather, panel: MainPanel, gather: 1)),
        done: proc (f: FrameInfo): bool =
        let k = f.core.findPanel(MainPanel)
        result = f.panel.layers[0].source.gather == 1 and f.ready and f.shown and
          f.core.shownPickRows(k).len == 1
        if result:
          doAssert f.markOf("plot.first break key marked").size.x == 0,
            "the second record's key counts the first record's mark")
      steps.add Step(name: "overlay off", act: proc (f: FrameInfo) = f.toggle(false),
        done: proc (f: FrameInfo): bool =
        result = not f.core.breaksOn(MainPanel) and f.ready
        if result: doAssert f.markNames("plot.first break").len == 0,
          "bars or marks drawn with the overlay off")
      runSteps("stored marks", opts, steps)

  echo "tguifirstbreaks: ok"

when isMainModule:
  main()
