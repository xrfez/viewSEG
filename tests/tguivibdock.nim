## The Vibrator signature window held at the sizes it is used at, on synthetic sweeps (no field
## data): floating at its default (780 x 980 points) and as a dock pane would hold it in a wide,
## short centre pane (1230 x 850), one 4-trace unit, a record that passes then one that fails,
## the project reference named with 40 characters:
##
## - in each size and for each record nothing scrolls (no scrollbar of the window, none of the
##   plots' own region) and the verdict, the limits table and the bottom of each of the four plots
##   are inside the window; the plots share what the rest leaves;
## - nothing above the limits table takes more than one line, whatever the length of the
##   reference's name (the note and the roles are tooltips and popovers, not lines);
## - the limits table's first column is the sign (so it can never be cut off on the right);
##
## `VIBQC2_DOCKED` and `VIBQC2_FLOAT` name PNG files the 1230 x 850 and the default views are
## saved to.
##
## Seen to fail: with the plots' least height at nine lines, the 1230 x 850 pane scrolled
## ("the plots scroll in a child of their own"); with the long reference name wrapped, the line
## above the table was two lines high.
##
## At 1280 and 1920 px, docked and floating legends have one row and one legend height of
## clearance. Clicking toggles the curve and its QC overlay. ImPlot's own refit keeps the room.
## Seen to fail with the plain-text phase legend: "vibrator plot has no built-in legend".
## Also seen to fail with side placement, a fixed ceiling, missing upper or lower margin,
## QC overlays as entries or left visible on a hidden curve, a refit without the padded bounds,
## and too little height for either the minimum plot area or the final axis labels.
##
## Needs a display: run under the tester, which gives each file its own.

import std/[math, monotimes, options, os, strutils, times]
import imguin/cimgui
import viewSEG/core/[analysis, geometry, state, references]
import viewSEG/view/[analysisview, curveplot, theme]
import viewSEG/ui/imgui/[app, plotwindows]
import utils/[fixtures, vibsynth, waiting]
import parseSEG

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool
  frames: int

proc recordRows(bad: bool): array[4, seq[float32]] =
  var gf = SynthSweep(amp: 1000, phaseDeg: 0.0, h2: 0.04, delayMs: 115)
  if bad:
    gf.amp = 780
    gf.burstAtS = 3.0
    gf.burstLenS = 1.0
    gf.burstPhaseDeg = 30
  let ref0 = gf.referenceOf
  var m = ref0
  (m.amp, m.phaseDeg) = (30.0, 10.0)
  var b = ref0
  (b.amp, b.phaseDeg) = (25.0, -170.0)
  [ref0.sweepRow, gf.sweepRow, m.sweepRow, b.sweepRow]

proc writeTwoRecords(path: string) =
  var w = openSeismicWriter(path, SegyOutputOptions(revision: SegyRevision(
      major: 1, minor: 0),
    traceSorting: 1, measurementSystem: 1, text: @[
        "C01 viewSEG test fixture: synthetic sweeps"]))
  for (record, bad) in [(1.0, false), (2.0, true)]:
    let rows = recordRows(bad)
    for n in 0 ..< 4:
      var k = initTraceKeys()
      (k.record, k.channel, k.t0Ms, k.intervalUs) = (record, float64(n + 1),
          0.0, 1000.0)
      k.traceCode = [21'i16, 20, 18, 19][n]
      k.status = tsAuxiliary
      w.writeTrace(k, rows[n])
  let log = w.close()
  doAssert log.len == 0, $log

func inside(r, win: Rect): bool =
  r.size.x > 0 and r.size.y > 0 and r.pos.x >= win.pos.x - 1 and r.pos.y >=
      win.pos.y - 1 and
    r.pos.x + r.size.x <= win.pos.x + win.size.x + 1 and
    r.pos.y + r.size.y <= win.pos.y + win.size.y + 1

proc plotAt(area: Rect): ptr ImPlotPlot =
  ## Find the ImPlot instance by its drawing area, including plots in a scrolling child.
  let buf = ImPlot_GetCurrentContext().Plots.Buf
  let plots = cast[ptr UncheckedArray[ImPlotPlot]](buf.Data)
  let origin = igGetMainViewport().Pos
  let scale = igGetIO_Nil().DisplayFramebufferScale
  for i in 0 ..< buf.Size:
    let r = plots[i].PlotRect
    if abs((r.Min.x - origin.x) * scale.x - area.pos.x) < 1 and
        abs((r.Min.y - origin.y) * scale.y - area.pos.y) < 1:
      return addr plots[i]

proc main*() =
  withFixtures fx:
    let path = fx.dir / "two-records.sgy"
    writeTwoRecords(path)
    var steps: seq[Step] = @[]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (
        f: FrameInfo): bool; frames = 2) =
      steps.add Step(name: name, act: act, done: done, frames: frames)
    proc noop(f: FrameInfo) = discard
    var refId = ""
    proc after(n: int): proc (f: FrameInfo): bool =
      var seen = 0
      result = proc (f: FrameInfo): bool =
        inc seen
        seen >= n
    proc checkLegend(d: Rect; p: CurvePlot): ptr ImPlotPlot =
      result = plotAt(d)
      doAssert result != nil, "vibrator plot unavailable"
      let items = addr result.Items
      let count = ImPlotItemGroup_GetLegendCount(items)
      doAssert count > 0 and (result.Flags and ImPlot_Flags_NoLegend.cint) == 0,
        "vibrator plot has no built-in legend"
      var expected = 0
      for c in p.curves:
        if not c.overlay and c.ys.len > 0: inc expected
      doAssert count == expected, "vibrator legend has entries for QC overlays"
      let row = items.Legend.Rect
      let legendHeight = row.Max.y - row.Min.y
      let oneRow = igGetTextLineHeight() + 2 * ImPlot_GetStyle().LegendInnerPadding.y
      doAssert legendHeight <= oneRow and row.Max.y <= result.PlotRect.Min.y, "vibrator legend is not one row above the plot"
      doAssert row.Min.x >= result.FrameRect.Min.x and row.Max.x <= result.FrameRect.Max.x,
        "vibrator legend is clipped horizontally"
      var high = -Inf
      for c in p.curves:
        for y in c.ys:
          if y.classify notin {fcNan, fcInf, fcNegInf}: high = max(high, y)
      let y = result.Axes[ImAxis_Y1.int].Range
      let clearance = (y.Max - high) / (y.Max - y.Min) *
        (result.PlotRect.Max.y - result.PlotRect.Min.y)
      doAssert clearance + 0.1 >= legendHeight, "vibrator y axis lacks a legend height of room"
    proc overlayOf(items: ptr ImPlotItemGroup; entry: cint): ptr ImPlotItem =
      let label = "##" & $ImPlotItemGroup_GetLegendLabel(items, entry) & " (past a limit)"
      ImPlotItemGroup_GetItem_ID_proc(items, igImHashStr(label.cstring, 0, items.ID))
    proc toggleLegend(index: int; visible: bool; overlay = false) =
      var entry = 0.cint
      var click = Vec2()
      let settled = after(4) # the overlay follows on the frame after the legend click
      step("point to vibrator legend entry", proc (f: FrameInfo) =
        let plot = plotAt(f.markOf("new plot 1.plot " & $index & ".data"))
        let items = addr plot.Items
        if overlay:
          while entry < ImPlotItemGroup_GetLegendCount(items) and
              overlayOf(items, entry) == nil: inc entry
          doAssert entry < ImPlotItemGroup_GetLegendCount(items), "QC overlay missing"
        let row = items.Legend.Rect
        let style = ImPlot_GetStyle()
        let line = igGetTextLineHeight()
        let origin = igGetMainViewport().Pos
        let scale = igGetIO_Nil().DisplayFramebufferScale
        var x = row.Min.x + style.LegendInnerPadding.x + line / 2
        for i in 0 ..< entry:
          let label = ImPlotItemGroup_GetLegendLabel(items, i)
          x += igCalcTextSize(label, nil, true, -1).x + line + style.LegendSpacing.x
        click = vec2(round((x - origin.x) * scale.x),
          round(((row.Min.y + row.Max.y) / 2 - origin.y) * scale.y))
        f.moveMouse(click), after(3))
      step("toggle vibrator legend entry", proc (f: FrameInfo) =
        f.pressMouse(click, true)
        f.pressMouse(click, false),
        proc (f: FrameInfo): bool =
          if not settled(f): return false
          let plot = plotAt(f.markOf("new plot 1.plot " & $index & ".data"))
          let items = addr plot.Items
          doAssert ImPlotItemGroup_GetLegendItem(items, entry).Show == visible,
            "clicking the vibrator legend did not toggle its curve " &
              $(index, overlay, visible)
          if overlay:
            let failed = overlayOf(items, entry)
            doAssert failed != nil and failed.Show == visible,
              "the QC overlay did not follow its curve's visibility"
          true)
    proc fits(f: FrameInfo; what: string) =
      ## The unit in view and nothing to scroll, as the marks say.
      let win = f.markOf("new plot 1")
      doAssert win.size.x > 0, what & ": no window"
      doAssert f.markOf("new plot 1.scrolls").size.x == 0, what & ": the window scrolls"
      doAssert f.markOf("new plot 1.plots scroll").size.x == 0,
        what & ": the plots scroll in a child of their own"
      for part in ["verdict", "qc table", "wheel", "roles"]:
        doAssert f.markOf("new plot 1." & part).inside(win), what & ": " & part &
          " is not in view: " & $f.markOf("new plot 1." & part) & " in " & $win
      let plots = f.core.plots[0].result.curvePlots(f.theme, f.core.settings.units)
      doAssert plots.len == 4, what & ": " & $plots.len & " plots"
      for i in 0 ..< plots.len:
        let d = f.markOf("new plot 1.plot " & $i & ".data")
        doAssert d.inside(win), what & ": plot " & $i & " is not in view: " & $d
        doAssert d.size.y >= 50, what & ": plot " & $i & " is only " & $d.size.y & " high"
        discard checkLegend(d, plots[i])
      # nothing above the table wraps: each of these lines is one line high
      for part in ["verdict", "identity", "findings", "warning"]:
        let r = f.markOf("new plot 1." & part)
        doAssert r.size.y <= 26, what & ": " & part & " is " & $r.size.y & " high (wrapped)"
      # a GF at 0 degrees is a visible line: the lowest pixel of its colour in the phase plot
      # is clear of the plot's bottom edge (the floor is a little under 0)
      let d0 = f.markOf("new plot 1.plot 0.data")
      var lowest = -1
      for y in int(d0.pos.y) + 1 ..< int(d0.pos.y + d0.size.y):
        for x in countup(int(d0.pos.x) + 4, int(d0.pos.x + d0.size.x) - 4, 2):
          for c in plots[0].curves:
            # (a line a pixel and a half wide may be shared by two rows: either is a hit)
            let px = f.readPixel(x, y)
            if distance(px, c.colour) <= 70 and
                distance(px, f.theme.roles[rlPlotBackground]) > 100:
              lowest = max(lowest, y)
      doAssert lowest >= 0, what & ": no GF pixel in the phase plot"
      doAssert float32(lowest) <= d0.pos.y + d0.size.y - 3, what &
        ": the 0 degree line is on the plot's bottom edge (" & $lowest & " in " & $d0 & ")"
      # the sign is the table's first column
      doAssert f.core.plots[0].result.qc.tableOf[0][0] == "Met"
    proc phase(label: string; size: (float32, float32); shot: string) =
      ## The window held at `size` (0: its own): a good record, a bad one, the good again.
      step(label & ": sized", proc (f: FrameInfo) =
        forcedVibratorSize = size, after(30))
      step(label & ": a good record", noop, proc (f: FrameInfo): bool =
        let r = f.core.plots[0].result
        result = not f.core.plots[0].waiting and r.qc.verdict == qvPass
        if result:
          let path = getEnv(shot)
          if path.len > 0: discard f.savePng(path)
          f.fits(label & " (good)")
          if size[0] > 0:
            let win = f.markOf("new plot 1")
            doAssert abs(win.size.x - size[0]) < 3 and abs(win.size.y - size[1]) < 3,
              label & ": the window is " & $win.size & ", not " & $size)
      step(label & ": the next record", proc (f: FrameInfo) =
        f.apply(Command(kind: ckGather, panel: MainPanel, gather: 1)),
        proc (f: FrameInfo): bool =
          result = not f.core.plots[0].waiting and f.core.plots[0].result.qc.verdict == qvFail
          if result: f.fits(label & " (bad)"))
      toggleLegend(0, false, overlay = true)
      toggleLegend(0, true, overlay = true)
      step(label & ": back to the first", proc (f: FrameInfo) =
        f.apply(Command(kind: ckGather, panel: MainPanel, gather: 0)),
        proc (f: FrameInfo): bool =
          not f.core.plots[0].waiting and f.core.plots[0].result.qc.verdict == qvPass)
    step("the file shown", noop, proc (f: FrameInfo): bool =
      f.core.sessions.len > 0 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("a reference with a long name stored", proc (f: FrameInfo) =
      f.apply(Command(kind: ckStoreReference, refStore: StoredReference(
        name: "Project reference of the north survey, July",
        trace: f.core.sessions[0].base, fromMs: 115, toMs: -1))),
      proc (f: FrameInfo): bool =
        for e in f.core.references.entries:
          if e.name.len == 43: refId = e.id
        refId.len > 0)
    step("chosen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectReference, refId: refId)),
      proc (f: FrameInfo): bool = f.core.chosenReference == refId)
    step("a vibrator signature", proc (f: FrameInfo) =
      let b = f.core.sessions[0].base
      f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[b, b + 1, b + 2, b + 3],
        plotParams: AnalysisParams(forceHundredPct: 1000, setupOpen: false, setupSet: true))),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 1 and not f.core.plots[0].waiting and
          f.core.plots[0].result.problem.len == 0 and f.core.plots[0].result.qc.rows.len == 6)
    step("settle", noop, after(25))
    phase("floating", (0'f32, 0'f32), "VIBQC2_FLOAT")
    phase("docked", (1230'f32, 850'f32), "VIBQC2_DOCKED")
    toggleLegend(1, false)
    toggleLegend(1, true)

    proc screen(width: int) =
      step("resize the desktop to " & $width, proc (f: FrameInfo) =
        f.resizeWindow(width, 1040), after(25))
      step("verify the desktop width", noop, proc (f: FrameInfo): bool = f.width == width)
    proc verifyWindow(docked: bool) =
      step("verify the vibrator legends", noop, proc (f: FrameInfo): bool =
        let w = f.core.plots[0]
        let window = igFindWindowByName(w.windowTitle.cstring)
        doAssert (window.DockId != 0) == docked, "unexpected vibrator window placement"
        let plots = w.result.curvePlots(f.theme, f.core.settings.units)
        var heights: seq[float32] = @[]
        for i, p in plots:
          let area = f.markOf(w.markName & ".plot " & $i & ".data")
          doAssert area.size.x > 0, "vibrator plot is missing"
          let plot = checkLegend(area, p)
          heights.add area.size.y
          if w.params.details and i == plots.high:
            doAssert ImPlotItemGroup_GetLegendCount(addr plot.Items) == 6,
              "distortion does not have six legend entries"
        doAssert max(heights) - min(heights) <= 1, "bottom axis took room from the curves"
        true)
    step("return to default floating size", proc (f: FrameInfo) =
      forcedVibratorSize = (0'f32, 0'f32)
      let window = igFindWindowByName(f.core.plots[0].windowTitle.cstring)
      igSetWindowSize_WindowPtr(window, ImVec2_c(x: 780, y: 980), ImGui_Cond_Always.cint),
      after(15))
    screen(1280)
    verifyWindow(false)
    screen(1920)
    verifyWindow(false)
    proc details(show: bool) =
      step("change vibrator details", proc (f: FrameInfo) =
        let w = f.core.plots[0]
        var p = w.params
        p.details = show
        p.harmonics = 6
        f.apply(Command(kind: ckPlotDisplay, plot: w.id, plotParams: p,
          plotFrozen: w.frozen)),
        proc (f: FrameInfo): bool =
          let w = f.core.plots[0]
          w.params.details == show and not w.waiting and
            (not show or w.result.plots[^1].curves.len > 5))
    details(true)
    verifyWindow(false)
    screen(1280)
    verifyWindow(false)
    step("keep data visible in a short pane", proc (f: FrameInfo) =
      forcedVibratorSize = (780'f32, 590'f32),
      proc (f: FrameInfo): bool =
        let area = f.markOf("new plot 1.plot 0.data")
        let plot = plotAt(area)
        doAssert plot != nil, "phase plot is missing in the short pane"
        let legend = plot.Items.Legend.Rect
        let dataHeight = plot.PlotRect.Max.y - plot.PlotRect.Min.y - (legend.Max.y - legend.Min.y)
        doAssert dataHeight + 1 >= 2 * igGetTextLineHeight(),
          "the short pane has less than two lines of room for data"
        true)
    details(false)
    step("dock the vibrator window", proc (f: FrameInfo) =
      forcedVibratorSize = (0'f32, 0'f32)
      let host = igFindWindowByName("##dockhost")
      let dock = ImGuiWindow_GetID_Str(host, "viewSEG.dockspace", nil)
      igDockBuilderRemoveNodeChildNodes(dock)
      let window = igFindWindowByName(f.core.plots[0].windowTitle.cstring)
      igSetWindowDock(window, dock, ImGui_Cond_Always.cint)
      igFocusWindow(window, 0), after(25))
    verifyWindow(true)
    screen(1920)
    verifyWindow(true)
    details(true)
    verifyWindow(true)
    screen(1280)
    verifyWindow(true)
    step("refit the docked phase plot with ImPlot", proc (f: FrameInfo) =
      ImPlot_SetNextAxisToFit(ImAxis_Y1.cint), proc (f: FrameInfo): bool =
      let area = f.markOf("new plot 1.plot 0.data")
      let plot = plotAt(area)
      doAssert plot != nil and plot.Axes[ImAxis_Y1.int].FitThisFrame,
        "ImPlot did not refit the docked phase axis"
      let p = f.core.plots[0].result.curvePlots(f.theme, f.core.settings.units)[0]
      discard checkLegend(area, p)
      true, frames = 1)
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
        if wait >= steps[at].frames and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[path], windowSize: (1900, 1068),
      theme: forceDark, persist: true, configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), userThemeDir: some(fx.dir /
          "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguivibdock: ok"

when isMainModule:
  main()
