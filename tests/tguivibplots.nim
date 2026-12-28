## The vibrator signature window on samples/vib/vib_signature.sgd, with the
## sample's first trace stored as the reference and chosen, in the running
## frontend, read from the window's own picture:
##
## - the upper sweep-time ticks match the bottom plot's while there is room for them;
## - with the signal table open, all three unit-bearing titles fit in a tall window.
##   At shorter sizes each data area keeps its height down to the scrolling minimum;
## - each plot draws its curves (pixels in the curves' colours) and its y axis's
##   tick labels (text pixels left of the area), also after the masses are typed one
##   digit at a time, the unit is switched and the window scrolled;
## - the masses row reads `reaction [..] baseplate [..] [kg|lb]` in that order,
##   the active unit drawn selected (its button's colour differs from the other's and
##   follows a click), no stray unit word after the first box;
## - the note under the row is wrapped inside the window, the Ref role offers the
##   project reference first.
##
## `VIBFIX_SHOT=<file.png>` saves the frame once the plots are drawn.
## `VIEWSEG_SCREENSHOTS` names a directory for pictures at each window height.
##
## Seen to fail: always showing the upper ticks shrank the plots and scrolled too
## soon. Counting only the data area for the bottom title lost the unit of Distortion.
## Without the scroll threshold the plots did not scroll at 816. Without the flag
## hiding upper tick labels the plots lost 20 pixels at 956.
## With the plots' y limits set to the first point's value only (a
## test of the pixel check), "... 0 curve pixels"; with the unit switch drawn as before,
## after the baseplate box, "the unit switch is not after the baseplate".
##
## Needs a display: run under the tester, which gives each file its own.

import std/[assertions, math, monotimes, options, os, strutils, times]
import viewSEG/core/[analysis, geometry, state, references, units]
import viewSEG/view/[analysisview, curveplot, theme]
import viewSEG/ui/imgui/app
import viewSEG/ui/imgui/[fittext, plotwindows]
import utils/[curvepixels, fixtures, waiting]

const sample = currentSourcePath().parentDir.parentDir / "samples" / "vib" /
  "vib_signature.sgd"

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc main*() =
  withFixtures fx:
    doAssert fileExists(sample), "no sample " & sample
    var steps: seq[Step] = @[]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    var refId = ""
    var frames = 0
    var drawn: set[0 .. 4] = {}
    var xTickInk: array[5, int]
    var xTickCols: array[5, seq[bool]]
    var heights: array[5, float32]
    var titleFull: array[5, bool]
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    proc shoot(f: FrameInfo; name: string) =
      if shots.len > 0: doAssert f.savePng(shots / ("vibplots-" & name & ".png"))
    proc after(n: int): proc (f: FrameInfo): bool =
      var seen = 0
      result = proc (f: FrameInfo): bool =
        inc seen
        seen >= n
    proc checkPlots(f: FrameInfo) =
      ## The plots whole in view: curve pixels and tick labels in the picture.
      let plots = f.core.plots[0].result.curvePlots(f.theme, f.core.settings.units)
      let win = f.markOf("new plot 1")
      let top = f.markOf("new plot 1.summary")
      for i, p in plots:
        let r = f.markOf("new plot 1.plot " & $i & ".data")
        if r.size.x == 0: continue
        let child = f.markOf("new plot 1.plots scroll") # the plots' own region, when they scroll
        if r.pos.y < top.pos.y + top.size.y or r.pos.y + r.size.y > win.pos.y + win.size.y - 30 or
            (child.size.y > 0 and
              (r.pos.y < child.pos.y or r.pos.y + r.size.y > child.pos.y + child.size.y)):
          continue # partly scrolled out of view
        let what = p.yLabel & " (plot " & $(i + 1) & ")"
        var ink = 0
        let missing = f.missingCurves(r, p)
        for y in int(r.pos.y) ..< int(r.pos.y + r.size.y):
          for x in max(0, int(r.pos.x) - 70) ..< int(r.pos.x) - 1:
            if distance(f.readPixel(x, y), f.theme.roles[rlText]) <= 90: inc ink
        # (the legend is outside the area: its swatches no longer count as curve pixels)
        doAssert missing.len == 0, what & ": curves not drawn: " & $missing
        doAssert ink > 12, what & ": " & $ink & " pixels of y tick labels"
        heights[i] = r.size.y
        # Compare columns with the bottom row. Without tick labels the next
        # legend can put text in the same strip.
        let bottom = int(r.pos.y + r.size.y)
        var ticks = 0
        var cols: seq[bool] = @[]
        for x in int(r.pos.x + r.size.x * 0.04) ..< int(r.pos.x + r.size.x * 0.24):
          var inked = false
          for y in bottom + 4 ..< bottom + 14:
            if distance(f.readPixel(x, y), f.theme.roles[rlText]) <= 90:
              inc ticks
              inked = true
          cols.add inked
        xTickInk[i] = ticks
        xTickCols[i] = cols
        # the y title keeps its unit: its drawn length is the whole label's
        titleFull[i] = f.markOf("new plot 1.plot " & $i & ".ylabel").size.y >=
          textWidth(p.yLabel) - 1
        drawn.incl i
    proc checkXTicks(last: int; upper: bool) =
      doAssert xTickInk[last] > 12, "missing bottom sweep-time tick labels"
      for i in 0..<last:
        doAssert (xTickCols[i] == xTickCols[last]) == upper,
          "plot " & $(i + 1) & ": expected matching sweep-time tick labels = " & $upper
    proc scrollTo(notches: float32) =
      step("scroll " & $notches, proc (f: FrameInfo) =
        # The wheel over a plot zooms its axes. Scroll in the margin instead.
        let child = f.markOf("new plot 1.plots scroll")
        let at = vec2(child.pos.x + 2, child.pos.y + child.size.y / 2)
        f.moveMouse(at)
        f.scrollWheel(at, notches), after(8))
    step("the file shown", noop, proc (f: FrameInfo): bool =
      f.core.sessions.len > 0 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("a reference stored", proc (f: FrameInfo) =
      f.apply(Command(kind: ckStoreReference, refStore: StoredReference(name: "pilot",
        trace: f.core.sessions[0].base, fromMs: 0, toMs: -1))),
      proc (f: FrameInfo): bool =
        for e in f.core.references.entries:
          if e.name == "pilot": refId = e.id
        refId.len > 0)
    step("chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == refId)
    step("a vibrator signature", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[b, b + 1, b + 2, b + 3], plotParams: AnalysisParams(harmonics: 5))),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len == 0 and f.core.plots[0].result.plots.len == 4 and
          f.markOf("new plot 1.plot 2.data").size.x > 0)
    step("settle the four plots", proc (f: FrameInfo) =
      f.moveMouse(vec2(1500, 80)), after(20))
    step("all four default plots seen", noop, proc (f: FrameInfo): bool =
      shoot(f, "default")
      checkPlots(f)
      doAssert drawn == {0..3}, "default plots checked: " & $drawn
      checkXTicks(3, true)
      true)
    step("room for the tall stack", proc (f: FrameInfo) =
      f.keepInMainWindow()
      f.resizeWindow(1600, 1160), after(10))
    step("details shown", proc (f: FrameInfo) =
      var params = f.core.plots[0].params
      params.details = true
      # At short heights this fixture's nearly flat pink trace can lie between pixel rows.
      # Measure the legacy pixel colours on the Absolute axis.
      params.phaseShow = psAbsolute
      f.apply(Command(kind: ckPlotDisplay, plot: 1, plotParams: params)),
      proc (f: FrameInfo): bool =
        f.core.plots[0].params.details and not f.core.plots[0].waiting)
    proc measureAt(h: int; expected: float32; upper, scrolls: bool) =
      step("window height " & $h, proc (f: FrameInfo) =
        forcedVibratorSize = (1400'f32, float32(h))
        drawn = {}, after(25))
      step("stack at " & $h, noop, proc (f: FrameInfo): bool =
        shoot(f, $h)
        doAssert f.markOf("new plot 1.table").size.x > 0, "signal table missing"
        doAssert (f.markOf("new plot 1.plots scroll").size.y > 0) == scrolls,
          "unexpected scrolling at " & $h
        checkPlots(f)
        true)
      if scrolls: scrollTo(-3)
      step("all four plots at " & $h, noop, proc (f: FrameInfo): bool =
        if scrolls:
          shoot(f, "bottom-" & $h)
          checkPlots(f)
        doAssert drawn == {0..3}, "plots checked at " & $h & ": " & $drawn
        for i in 0..3:
          doAssert abs(heights[i] - expected) < 0.1,
            "plot " & $(i + 1) & " at " & $h & ": data height " & $heights[i] &
            ", expected " & $expected
        checkXTicks(3, upper)
        if h == 1050:
          let plots = f.core.plots[0].result.curvePlots(f.theme, f.core.settings.units)
          for i, p in plots:
            if p.yLabel.endsWith("°)") or p.yLabel.endsWith("Hz)") or p.yLabel.endsWith("%)"):
              doAssert titleFull[i], "plot " & $(i + 1) & ": the y title lost its unit: " & p.yLabel
        true)
      if scrolls: scrollTo(3)
    # At 100 % scale the upper tick rows fit down to 957. Below that, compare
    # every plot with its measured height when only the bottom axis was labelled.
    measureAt(1050, 88.75, true, false)
    measureAt(957, 65.5, true, false)
    measureAt(956, 80.25, false, false)
    measureAt(920, 71.25, false, false)
    measureAt(840, 51.25, false, false)
    measureAt(820, 46.25, false, false)
    measureAt(817, 45.5, false, false)
    measureAt(816, 45.5, false, true)
    measureAt(800, 45.5, false, true)
    measureAt(740, 45.5, false, true)
    step("back to the default size", proc (f: FrameInfo) =
      forcedVibratorSize = (780'f32, 878'f32)
      drawn = {}, after(20))
    # the masses typed a digit at a time, results arriving behind the keystrokes
    var digits = 0
    step("the masses typed", noop, proc (f: FrameInfo): bool =
      const rs = [3.0, 36, 360, 3600, 3600, 3600, 3600, 3600]
      const bs = [NaN, NaN, NaN, NaN, 1, 18, 180, 1800]
      if digits < rs.len:
        var params = f.core.plots[0].params
        params.reactionMassKg = rs[digits]
        params.baseplateMassKg = bs[digits]
        f.apply(Command(kind: ckPlotDisplay, plot: 1, plotParams: params))
        inc digits
        return false
      f.core.plots[0].params.baseplateMassKg == 1800 and not f.core.plots[0].waiting and
        f.core.plots[0].result.plots.len == 5 and
        f.markOf("new plot 1.plot 2.data").size.x > 0)
    step("settle", noop, after(20))
    step("the top plots drawn", noop, proc (f: FrameInfo): bool =
      checkPlots(f)
      true)
    scrollTo(-3)
    step("the bottom plots drawn", noop, proc (f: FrameInfo): bool =
      shoot(f, "five")
      let dir = getEnv("VIBFIX_SHOT")
      if dir.len > 0: discard f.savePng(dir)
      checkPlots(f)
      true)
    step("all five seen", noop, proc (f: FrameInfo): bool =
      doAssert drawn == {0 .. 4}, "plots checked: " & $drawn
      checkXTicks(4, false)
      true)
    scrollTo(3)
    # the roles' table is a popover until the Roles button is clicked
    step("the roles opened", proc (f: FrameInfo) =
      let c = f.markOf("new plot 1.roles").centre
      f.moveMouse(c)
      f.pressMouse(c, true)
      f.pressMouse(c, false),
      proc (f: FrameInfo): bool = f.markOf("new plot 1.role Ref").size.x > 0)
    step("the Ref role offers the project reference", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("new plot 1.role Ref").size.x > f.markOf("new plot 1.role GF").size.x,
        "the Ref role is not wide enough for the project reference's name"
      true)
    step("the roles closed", proc (f: FrameInfo) =
      let c = f.markOf("new plot 1.verdict").centre
      f.moveMouse(c)
      f.pressMouse(c, true)
      f.pressMouse(c, false),
      proc (f: FrameInfo): bool = f.markOf("new plot 1.role Ref").size.x == 0)
    # the masses are in the settings wheel
    step("the wheel opened", proc (f: FrameInfo) =
      let c = f.markOf("new plot 1.wheel").centre
      f.moveMouse(c)
      f.pressMouse(c, true)
      f.pressMouse(c, false),
      proc (f: FrameInfo): bool = f.markOf("new plot 1.reaction mass").size.x > 0)
    # the masses row, its order, its switch
    step("the masses row", noop, proc (f: FrameInfo): bool =
      let (a, b) = (f.markOf("new plot 1.reaction mass"), f.markOf("new plot 1.baseplate mass"))
      let (kg, lb) = (f.markOf("new plot 1.unit kg"), f.markOf("new plot 1.unit lb"))
      doAssert a.size.x > 0 and b.size.x > 0 and kg.size.x > 0 and lb.size.x > 0
      doAssert a.pos.x < b.pos.x and b.pos.x + b.size.x <= kg.pos.x + 1 and
        kg.pos.x < lb.pos.x, "the unit switch is not after the baseplate: " & $[a, b, kg, lb]
      doAssert abs(a.pos.y - lb.pos.y) < 8 and abs(a.pos.y - b.pos.y) < 8,
        "the row is not one line: " & $[a, b, kg, lb]
      # the active unit (metric) is the selected one: its button's colour is not lb's
      let on = f.readPixel(int(kg.pos.x) + 4, int(kg.centre.y))
      let off = f.readPixel(int(lb.pos.x) + 4, int(lb.centre.y))
      doAssert distance(on, off) > 20, "kg is not drawn selected: " & $on & " " & $off
      # the note is wrapped inside the window
      let win = f.markOf("new plot 1")
      let note = f.markOf("new plot 1.summary")
      doAssert note.pos.x + note.size.x <= win.pos.x + win.size.x + 1,
        "the note runs past the window: " & $note & " in " & $win
      true)
    step("lb clicked", proc (f: FrameInfo) =
      let c = f.markOf("new plot 1.unit lb").centre
      f.moveMouse(c)
      f.pressMouse(c, true)
      f.pressMouse(c, false),
      proc (f: FrameInfo): bool = f.core.settings.units == usImperial)
    step("lb is selected, nothing stored", proc (f: FrameInfo) =
      f.moveMouse(vec2(f.markOf("new plot 1").pos.x + 300, f.markOf("new plot 1").pos.y + 20)),
      proc (f: FrameInfo): bool =
      let kg = f.markOf("new plot 1.unit kg")
      let lb = f.markOf("new plot 1.unit lb")
      doAssert f.core.plots[0].params.reactionMassKg == 3600 and
        f.core.plots[0].params.baseplateMassKg == 1800, "the switch changed the masses"
      f.index > 0 and distance(f.readPixel(int(lb.pos.x) + 4, int(lb.centre.y)),
        f.readPixel(int(kg.pos.x) + 4, int(kg.centre.y))) > 20)
    step("the wheel closed", proc (f: FrameInfo) =
      let c = f.markOf("new plot 1.verdict").centre
      f.moveMouse(c)
      f.pressMouse(c, true)
      f.pressMouse(c, false),
      proc (f: FrameInfo): bool = f.markOf("new plot 1.reaction mass").size.x == 0)
    step("settle in lb", noop, after(20))
    step("the plots in lb", noop, proc (f: FrameInfo): bool =
      drawn = {}
      checkPlots(f)
      doAssert drawn.card >= 2, "plots checked in lb: " & $drawn
      true)
    step("window back", proc (f: FrameInfo) =
      forcedVibratorSize = (0'f32, 0'f32), after(2))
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
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[sample], windowSize: (1600, 1050),
      theme: forceDark, persist: true, configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguivibplots: ok"

when isMainModule:
  main()
