## A first-break bar is drawn centred on its time, headless: ImGui's `AddLine` draws a line half a
## pixel late along both axes, so the overlay moves each bar half a pixel back along the time
## axis. The model's bars are drawn in pure green (no picks, no weak marks), the frame is read
## back, and the centre of a bar's drawn pixels (the weight of a pixel is how green it is, a line's
## coverage) is compared with the time's pixel the bar's mark names (`plot.first break model N`,
## its geometry's own mapping): within 0.1 px, at two zooms with time running down, and with
## time running across.
##
## Seen to fail: with the half pixel not taken off (`onTime` leaving the point as it is), "bar 5 at
## the first zoom: drawn centre 0.5 px past its time".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os]
import viewSEG/core/[geometry, orientation, panels, state]
import viewSEG/ui/imgui/app
import utils/[breakfiles, fixtures, waiting]

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

const Green = Rgba(r: 0, g: 200, b: 0, a: 255)

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc display(f: FrameInfo): DisplaySettings = f.panel.layers[0].display

proc drawnCentre(f: FrameInfo; mark: Rect; time: ScreenAxis): float64 =
  ## The centre, along the time axis, of the green pixels around `mark`'s centre, in pixel
  ## coordinates (a pixel's centre is its index plus a half).
  let pixels = f.readFrame()
  let (cx, cy) = (int(mark.pos.x + mark.size.x / 2), int(mark.pos.y + mark.size.y / 2))
  var (sum, weighted) = (0.0, 0.0)
  for d in -6 .. 6:
    let (x, y) = if time == saY: (cx, cy + d) else: (cx + d, cy)
    let c = pixels[y * f.width + x]
    let w = max(0.0, float64(c.g) - float64(max(c.r, c.b))) / 255
    sum += w
    weighted += w * (float64(if time == saY: y else: x) + 0.5)
  doAssert sum > 0.5, "no green pixels around the mark at " & $cx & ", " & $cy
  weighted / sum

proc main*() =
  withFixtures fx:
    let file = fx.shotSegy("bars.sgy", gHeaderOffset)
    var steps: seq[Step]
    var checked = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc settled(f: FrameInfo): bool =
      f.panel.laidOut and f.core.tiles(f.core.findPanel(MainPanel)).len > 0 and
        f.core.jobs.active.len == 0 and f.markOf("plot.first break key").size.x > 0 and
        f.markOf("plot.first break model 12").size.x > 0
    proc measure(name: string) =
      step("measure " & name, noop, proc (f: FrameInfo): bool =
        let time = f.display.turn.along[axTime]
        var n = 0
        for p in 0 ..< f.panel.layout.traces:
          let m = f.markOf("plot.first break model " & $p)
          let plot = f.markOf("plot.data")
          let want = if time == saY: m.pos.y + m.size.y / 2 else: m.pos.x + m.size.x / 2
          let (lo, hi) = if time == saY: (plot.pos.y, plot.pos.y + plot.size.y)
                         else: (plot.pos.x, plot.pos.x + plot.size.x)
          if m.size.x > 0 and n < 3 and want > lo + 10 and want < hi - 10: # (not clipped)
            let got = f.drawnCentre(m, time)
            doAssert abs(got - want) <= 0.1, "bar " & $p & " " & name & ": drawn centre " &
              $(got - want) & " px past its time"
            inc n
        inc checked
        n >= 2)
    proc shapeIt(f: FrameInfo) =
      var d = f.display
      d.firstBreaks = true
      d.breakShowPicks = false
      d.breakModelColour = Green
      f.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    step("the record", noop, proc (f: FrameInfo): bool =
      f.panel.layers.len > 0 and f.panel.laidOut and
        f.core.tiles(f.core.findPanel(MainPanel)).len > 0)
    step("the bars", shapeIt, settled)
    measure("at the first zoom")
    proc zoomIn(f: FrameInfo) =
      let v = f.panel.view
      f.showView(Viewport(traces: Span(lo: 5, hi: 35), timeMs: Span(lo: 200, hi: 700),
        columns: v.columns, rows: v.rows))
    step("zoom", zoomIn, proc (f: FrameInfo): bool = settled(f) and f.panel.view.timeMs.hi < 800)
    var still = 0
    step("still", noop, proc (f: FrameInfo): bool =
      inc still
      still >= 15)
    measure("at the second zoom")
    proc across(f: FrameInfo) =
      var d = f.display
      d.orientation = orTimeAcross
      f.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    step("time across", across, proc (f: FrameInfo): bool =
      settled(f) and f.display.orientation == orTimeAcross)
    step("still again", noop, proc (f: FrameInfo): bool =
      dec still
      still <= 0)
    measure("with time across")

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
        if wait >= 4 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: forceLight,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len and checked == 3, "stopped at " & steps[min(at, steps.high)].name
  echo "tguibreakbar: ok"

when isMainModule:
  main()
