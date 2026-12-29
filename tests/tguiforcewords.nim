## The Vibrator window's limits table and the Vibrator QC table as drawn, on made `.dat` files
## whose ground force is opposite to the reference, at 100 and at 200 %.
##
## - at the window's default size and at 680 by 590 (times the scale) no cell of the limits table
##   runs into the next one or is shortened, and the last column's head fits: of a `.dat`, of a
##   `.vib` in its raw unit and of a converter's SEG-Y judged on a made ground force;
## - at 540 logical pixels (460 at 200 %) each limits table moves sideways to show its last
##   column;
## - the two tables draw each force under the same name, with what it is a percent of (the folder's
##   table at 100 % only: at 200 % its docked window has no room for it).
##
## `VIEWSEG_SCREENSHOTS` names a folder for PNG files of them.
##
## Seen to fail: with a column kept at its first width, "... is drawn on two lines" once a 100 %
## force is set; with a column's width capped at 320 pixels whatever the font's size, at 200 %
## the name itself runs into the next cell; with the measured column not kept to the room left,
## or not narrowed with the window, "dat in a small window, ...: at 0.5 s is shortened"; with its
## cells not wrapped, "... runs into the next cell".
## With no horizontal scrolling, "... limits table did not scroll sideways".
##
## Needs a display: run under the tester, which gives each file its own.

import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[analysis, geometry, jobs, reportrun, settings, state, vibdocs, vibjudge]
import viewSEG/core/units
import parseSSDAT
import viewSEG/view/theme
import viewSEG/ui/imgui/[app, fittext, plotwindows]
import support/viewmenu
import utils/[fixtures, gfsynth, sigfiles, vibsynth, waiting]

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

const Samples = 6000

proc sessionOf(st: AppState; path: string): int =
  result = -1
  for i, s in st.sessions:
    if s.path == path: result = i

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc sweep(dir, name: string; number: int; gain: float64): string =
  ## A `.dat` whose ground force is opposite to its reference, at `gain` of it.
  var s = SynthDat(samples: Samples, vibrator: 11, fileNumber: number)
  for channel in [dcReference, dcMass, dcBaseplate]:
    s.data[channel] = newSeq[int32](Samples)
    let size = if channel == dcReference: 6000.0 else: -3000.0 * gain
    for i in 0 ..< Samples:
      let t = float64(i) / 1000
      s.data[channel][i] = int32(size * sin(2 * PI * (8 * t + 12 * t * t)))
  datFile(dir, name, s)

proc drawn(doubled: bool) =
  withFixtures fx:
    let sweeps = fx.dir / "sweeps"
    let path = sweep(sweeps, "opposite.dat", 7001, 1.0)
    discard sweep(sweeps, "low.dat", 7002, 0.8)
    let vib = vibFile(sweeps, "other.vib")
    let c = converterOf()
    let sgy = fx.dir / "converted" / "converted.sgy"
    createDir(sgy.parentDir)
    writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step] = @[]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    proc shoot(f: FrameInfo; name: string) =
      if shots.len > 0:
        doAssert f.savePng(shots / ("forcewords-" & name & (if doubled: "-200" else: "-100") &
          ".png"))
    proc change(f: FrameInfo; edit: proc (p: var AnalysisParams)) =
      var p = f.core.plots[0].params
      edit(p)
      f.apply(Command(kind: ckPlotDisplay, plot: f.core.plots[0].id, plotParams: p,
        origin: coWindow))
    proc measured(f: FrameInfo): bool =
      result = false
      if f.core.plots.len == 1:
        result = not f.core.plots[0].waiting and f.core.jobs.active.len == 0
    proc cellsFit(f: FrameInfo; what: string) =
      ## No cell of the limits table runs into the next or is shortened.
      let textHeight = f.markOf("new plot 1.qc cell 0.1").size.y
      let w = f.core.plots[0]
      let table = w.result.qc.tableOf(forceLimitOf(w.judgedForceAxis, f.core.settings.units))
      for i, row in table[1 .. ^1]:
        for k, cell in row:
          let at = f.markOf("new plot 1.qc cell " & $i & "." & $k)
          if k == row.high and cell.len > 0:
            # (the last column wraps: every glyph is drawn, on as many lines as it takes)
            doAssert at.size.x * at.size.y >= textWidth(cell) * textHeight, what & ", " &
              row[1] & ": " & cell & " is shortened"
          elif k == 2 and cell.len > 0:
            # (the measured force wraps too)
            doAssert at.size.x * at.size.y >= textWidth(cell) * textHeight, what & ", " &
              row[1] & ": " & cell & " is shortened"
          elif cell.len > 0:
            doAssert at.size.x >= textWidth(cell) - 1, what & ", " & row[1] & ": " & cell &
              " is shortened"
          if k < row.high:
            let next = f.markOf("new plot 1.qc cell " & $i & "." & $(k + 1))
            doAssert at.pos.x + at.size.x < next.pos.x, what & ", " & row[1] & ": " & cell &
              " runs into the next cell"
      let bounds = f.markOf("new plot 1.qc table")
      let lastAt = f.markOf("new plot 1.qc cell 0.4").pos.x
      doAssert bounds.pos.x + bounds.size.x - lastAt >= textWidth(table[0][4]),
        what & ": the last column's head is cut"

    step("a project", proc (f: FrameInfo) =
      f.keepInMainWindow()
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")),
      proc (f: FrameInfo): bool = f.core.inProject)
    if doubled:
      step("200 %", proc (f: FrameInfo) =
        var settings = f.core.settings
        settings.uiSize = ui200
        f.apply(Command(kind: ckSettings, settings: settings)),
        proc (f: FrameInfo): bool = f.scale == 2)
    step("the file shown", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: path)),
      proc (f: FrameInfo): bool =
        f.core.sessions.len > 0 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("the vibrator window", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
        plotTraces: @[f.core.sessions[0].base], plotParams: AnalysisParams())),
      proc (f: FrameInfo): bool = f.measured and f.core.plots[0].result.qc.rows.len == 6)
    step("drawn with no 100 % force", noop, after(20))
    step("its cells fit", noop, proc (f: FrameInfo): bool =
      f.shoot("window-no100")
      f.cellsFit("with no 100 % force")
      true)
    step("a target", proc (f: FrameInfo) =
      f.change(proc (p: var AnalysisParams) =
        p.targetPct = 70), measured)
    step("a 100 % force", proc (f: FrameInfo) =
      let force = f.core.plots[0].result.qc.stats.avgForce / 0.698
      f.change(proc (p: var AnalysisParams) =
        (p.forceHundredPct, p.forceHundredUnit, p.forceHundredHow) = (force, "counts", hhSweep)),
      proc (f: FrameInfo): bool =
        f.measured and not f.core.plots[0].result.qc.hundredPct.isNaN)
    step("drawn with both", noop, after(20))
    step("every cell of the limits table fits", noop, proc (f: FrameInfo): bool =
      let w = f.core.plots[0]
      let row = w.result.qc.tableOf(forceLimitOf(w.judgedForceAxis, f.core.settings.units))[5]
      doAssert row[2].startsWith("99.7 % (") and row[2].endsWith(" counts, 69.8 % of 100 %)"),
        row[2]
      f.shoot("dat")
      f.cellsFit("with a 100 % force")
      let at = f.markOf("new plot 1.qc cell 4.2")
      doAssert at.size.y < 2 * f.markOf("new plot 1.qc cell 0.1").size.y,
        row[2] & " is drawn on two lines"
      true)
    step("the 100 % force cleared", proc (f: FrameInfo) =
      f.change(proc (p: var AnalysisParams) = p.forceHundredPct = NaN),
      proc (f: FrameInfo): bool = f.measured and f.core.plots[0].result.qc.hundredPct.isNaN)
    step("drawn without it again", noop, after(20))
    step("the reason fits beside the widened column", noop, proc (f: FrameInfo): bool =
      f.cellsFit("with the 100 % force cleared")
      true)
    step("the 100 % force back", proc (f: FrameInfo) =
      let force = f.core.plots[0].result.qc.stats.avgForce / 0.698
      f.change(proc (p: var AnalysisParams) =
        (p.forceHundredPct, p.forceHundredUnit, p.forceHundredHow) = (force, "counts", hhSweep)),
      proc (f: FrameInfo): bool =
        f.measured and not f.core.plots[0].result.qc.hundredPct.isNaN)
    proc small(kind: string) =
      step(kind & " in a small window", proc (f: FrameInfo) =
        forcedVibratorSize = (680'f32 * f.scale, 590'f32 * f.scale), after(20))
      step(kind & " fits it", noop, proc (f: FrameInfo): bool =
        f.shoot(kind & "-small")
        f.cellsFit(kind & " in a small window")
        true)
      step(kind & " in a narrow window", proc (f: FrameInfo) =
        let width = if doubled: 460'f32 else: 540'f32
        forcedVibratorSize = (width * f.scale, 590'f32 * f.scale), after(20))
      var lastX = 0.0
      step(kind & " scrolls sideways", proc (f: FrameInfo) =
        lastX = f.markOf("new plot 1.qc cell 0.4").pos.x
        let at = f.markOf("new plot 1.qc cell 0.1").centre
        f.moveMouse(at)
        f.scrollWheel(at, 0, sideways = 4), after(20))
      step(kind & " shows the last column after scrolling", noop, proc (f: FrameInfo): bool =
        let last = f.markOf("new plot 1.qc cell 0.4")
        doAssert last.pos.x < lastX, kind & ": the limits table did not scroll sideways"
        let win = f.markOf("new plot 1")
        doAssert last.pos.x + last.size.x <= win.pos.x + win.size.x,
          kind & ": the last column is outside the window after scrolling"
        f.cellsFit(kind & " in a narrow window")
        true)
      step("the size back after " & kind, proc (f: FrameInfo) =
        forcedVibratorSize = (780'f32 * f.scale, 980'f32 * f.scale), after(5))
      step("the size free after " & kind, proc (f: FrameInfo) =
        forcedVibratorSize = (0'f32, 0'f32), after(2))
    proc other(kind, file: string; edit: proc (p: var AnalysisParams;
        w: AnalysisWindow) {.closure.}) =
      step("close before " & kind, proc (f: FrameInfo) =
        if f.core.plots.len > 0:
          f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
        proc (f: FrameInfo): bool = f.core.plots.len == 0)
      step(kind & " shown", proc (f: FrameInfo) =
        f.apply(Command(kind: ckShowFile, panel: MainPanel, path: file)),
        proc (f: FrameInfo): bool =
          let panel = f.core.findPanel(MainPanel)
          result = false
          if f.core.sessionOf(file) >= 0 and panel >= 0:
            result = f.core.panels[panel].laidOut)
      step(kind & " window", proc (f: FrameInfo) =
        f.apply(Command(kind: ckOpenPlot, plotView: avVibrator,
          plotTraces: @[f.core.sessions[f.core.sessionOf(file)].base],
          plotParams: AnalysisParams())),
        proc (f: FrameInfo): bool =
          result = false
          if f.measured:
            result = f.core.plots[0].result.qc.rows.len == 6)
      # (a window drawn under the docked ones would not be in its picture)
      step(kind & " in front", proc (f: FrameInfo) = f.bringAllWindows(), after(5))
      step(kind & " with its forces", proc (f: FrameInfo) =
        let w = f.core.plots[0]
        f.change(proc (p: var AnalysisParams) = edit(p, w)), after(30))
      step(kind & " fits", noop, proc (f: FrameInfo): bool =
        result = false
        if f.measured:
          if not f.core.plots[0].result.qc.hundredPct.isNaN:
            let table = f.markOf("new plot 1.qc table")
            let corner = vec2(table.pos.x + table.size.x, table.pos.y + table.size.y)
            doAssert f.workArea.contains(table.pos) and f.workArea.contains(corner),
              kind & ": the limits table is outside the main window"
            f.shoot(kind)
            f.cellsFit(kind)
            result = true)
      small(kind)
    small("dat")
    step("the Vibrator window closed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id)),
      proc (f: FrameInfo): bool = f.core.plots.len == 0)
    # (at 200 % the docked Vibrator QC window has no room for its table)
    if not doubled:
      step("the folder judged", proc (f: FrameInfo) =
        f.apply(Command(kind: ckRunVibratorQc, vibFolder: sweeps)),
        proc (f: FrameInfo): bool = f.core.folderRun(frVibrator).stage == rsDone)
      viewStep("the Vibrator QC window", "Grids", "menu.window.vibfolder",
        proc (f: FrameInfo): bool = f.markNames("vibfolder.header ").len > 0)
      var firstShot = false
      var pick = false
      step("the folder's table is drawn", noop, proc (f: FrameInfo): bool =
        if not pick:
          let row = f.markNames("vibfolder.row opposite.dat")
          if row.len == 0: return false
          let at = f.markOf(row[0])
          f.click(vec2(round(at.pos.x + 24), round(at.pos.y + at.size.y / 2)))
          pick = true
          return false
        if not firstShot and f.markNames("vibfolder.detail sentence ").len > 0:
          f.shoot("folder")
          firstShot = true
        if f.markOf("vibfolder.header " & qlPeakForce.measureName).size.x > 0 and
            f.markOf("vibfolder.header " & qlAvgForce.measureName).size.x > 0:
          f.shoot("folder-forces")
          return true
        if firstShot:
          let heads = f.markNames("vibfolder.header ")
          if heads.len > 0: f.scrollWheel(f.markOf(heads[0]).centre, 0, 4)
        false)

    other("vib", vib, proc (p: var AnalysisParams; w: AnalysisWindow) =
      (p.targetPct, p.forceHundredPct) = (70.0, w.result.qc.stats.avgForce / 0.698)
      (p.forceHundredUnit, p.forceHundredHow) = (unitOfLabel(w.judgedForceAxis), hhTyped))
    other("converter", sgy, proc (p: var AnalysisParams; w: AnalysisWindow) =
      p.roles.judge = joWeighted
      (p.reactionMassKg, p.baseplateMassKg, p.forceHundredWeighted) = (1200.0, 1500.0, 1000.0))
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
        elif overdue(wait, 900, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[path],
      windowSize: (if doubled: (3400, 2100) else: (1700, 1050)), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    forcedVibratorSize = (0'f32, 0'f32)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguiforcewords: ok at ", (if doubled: "200 %" else: "100 %")

proc main*() =
  for doubled in [false, true]:
    drawn(doubled)

when isMainModule:
  main()
