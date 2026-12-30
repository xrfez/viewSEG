## Over 4096 traces on 1337 columns, rounding the press to a trace wrote to 1231 while
## hover named 1232 and Delete removed the prior pick on 1232. Wait for the drawn row
## after fitting the density plot. Wiggles stop at one trace per column.
## A hand pick, the program's bars and the readout agree on the time, in a window with the real
## mouse and keys: a record whose first trace starts 50 ms after the others and is filtered out.
##
## Seen to fail: with the bars at the picker's own time origin, "the program's bar is not at its
## pick"; with the hand pick's words put after the program's or in their place,
## "a hand pick took the program's words".
## Counting only strong program picks in the strip refused the weak pick beside a hand pick.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
from parseSEG import TraceKeys
from viewSEG/core/layouts import readLayout
import viewSEG/core/[geometry, orientation, readout, state, viewport]
from viewSEG/core/records/pickstore import psUser
import viewSEG/remote/[strips, tools]
import viewSEG/ui/imgui/app
import utils/[breakfiles, defaultproj, fixtures, waiting]

const
  ToolWords = "Pick: click, Delete, Esc"
  Many = 4096
  Near = 105 ## the position picked zoomed in

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc at(f: FrameInfo; position: int; ms: float64): Vec2 =
  let p = f.panel.view.screenAt(f.markOf("plot.data"), DataPoint(x: float64(position), tMs: ms),
    f.panel.layers[0].display.turn)
  vec2(round(p.x), round(p.y))

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc picks(f: FrameInfo): seq[(int, float64)] =
  ## The user's picks of the file: the trace and the file time in ms.
  for mark in f.core.shownPickRows(f.core.findPanel(MainPanel)):
    if mark.source == psUser: result.add (int(mark.trace), mark.pickMs.get)

proc main*() =
  withFixtures fx:
    let path = fx.customShot("one.sgy", Many, proc (i: int; k: var TraceKeys): float64 =
      if i == 0: k.t0Ms = 50
      k.traceCode = if i == 0: 12 else: 13
      arrivalMs(k.offset))
    let earlier = fx.earlierShot()
    let config = fx.dir / "config"
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    var steps: seq[Step] = @[]
    var at, wait, shown = 0
    var started = false
    var since = getMonoTime()
    var failed = ""
    var faults: seq[string] = @[]
    proc ready(f: FrameInfo): bool =
      f.panel.laidOut and f.panel.shown.len == shown and f.core.jobs.active.len == 0 and
        f.core.pickWritesOut.len == 0 and not f.inputWaiting
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc clickAt(f: FrameInfo; to: Vec2) =
      f.moveMouse(to)
      f.pressMouse(to, true)
      f.pressMouse(to, false)
    proc breaks(f: FrameInfo): FirstBreaks = f.core.shownBreaks(f.core.findPanel(MainPanel))

    shown = Many
    step("the file is shown", proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
      proc (f: FrameInfo): bool = wait > 10 and f.ready and f.markOf("plot.hand pick").size.x > 0)
    step("wide plot", proc (f: FrameInfo) =
      var problems: seq[string] = @[]
      let wide = "Wide plot.nif"
      let layout = readLayout(readFile(assets / "layouts" / wide), wide, problems)
      doAssert problems.len == 0, $problems
      f.arrangeWindows(layout.imgui)
      f.apply(Command(kind: ckUiSize, uiSize: ui100)),
      proc (f: FrameInfo): bool = wait > 8 and f.ready)
    proc wideRecord(mode: DisplayMode) =
      var pixel: Vec2
      var trace: int
      step($mode & " mode", proc (f: FrameInfo) =
        var d = f.panel.layers[0].display
        d.mode = mode
        (d.firstBreaks, d.breakShowPicks) = (true, true)
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d)),
        proc (f: FrameInfo): bool =
          wait > 4 and f.ready and f.panel.layers[0].display.mode == mode)
      step($mode & " fit", proc (f: FrameInfo) =
        let v = f.panel.view
        f.showView(f.panel.layout.fitAll(v.columns, v.rows)),
        proc (f: FrameInfo): bool =
          let v = f.panel.view
          let visible = if mode == dmDensity: Many else: v.columns
          wait > 6 and f.ready and v.traces.width >= float64(visible) - 1)
      step($mode & " hover", proc (f: FrameInfo) =
        let v = f.panel.view
        pixel = f.markOf("plot.data").centre
        if mode == dmDensity:
          doAssert v.columns in 1200 .. 1450, $v.columns
          let stride = strideFor(Many, v.columns)
          doAssert stride > 1
          pixel = f.at(1231, 400)
        f.moveMouse(pixel),
        proc (f: FrameInfo): bool =
          result = wait > 3 and f.ready and f.pick.found
          if result:
            trace = f.pick.trace
            # The drawn column and a rounded position can coincide at some window sizes.
            if mode == dmDensity and trace == round(f.pick.at.x).int:
              pixel.x += 1
              f.moveMouse(pixel)
              result = false
            else:
              doAssert f.pick.text(rfTrace) == $(trace + 1)
              doAssert f.core.selection.hover == f.core.sessions[0].base + trace)
      step($mode & " B", proc (f: FrameInfo) =
        for down in [true, false]: ImGuiIO_AddKeyEvent(igGetIO_Nil(), ImGui_Key_B, down),
        proc (f: FrameInfo): bool = f.ready and f.breaks.state == bkDone and
          ToolWords in f.pick.breaks)
      step($mode & " prior pick", proc (f: FrameInfo) =
        f.apply(Command(kind: ckHandPick, pickPanel: MainPanel,
          handPicks: @[HandPick(trace: f.core.sessions[0].base + trace, fileMs: some(777.0))])),
        proc (f: FrameInfo): bool = f.ready and f.picks == @[(trace, 777.0)])
      step($mode & " click", proc (f: FrameInfo) =
        f.clickAt(pixel),
        proc (f: FrameInfo): bool =
          result = wait > 5 and f.ready and f.picks != @[(trace, 777.0)]
          if result:
            doAssert f.pick.trace == trace
            if f.picks != @[(trace, f.pick.at.tMs + f.pick.laterMs)]:
              faults.add $mode & " hover " & $trace & " click " & $f.picks)
      step($mode & " Delete", proc (f: FrameInfo) =
        for down in [true, false]: ImGuiIO_AddKeyEvent(igGetIO_Nil(), ImGui_Key_Delete, down),
        proc (f: FrameInfo): bool =
          result = wait > 8 and f.ready
          if result:
            doAssert f.pick.trace == trace
            if f.picks.len > 0: faults.add $mode & " Delete left " & $f.picks
            doAssert faults.len == 0, $faults)
      step($mode & " Esc", proc (f: FrameInfo) =
        for down in [true, false]: f.pressKey(skEscape, down),
        proc (f: FrameInfo): bool = f.ready and ToolWords notin f.pick.breaks)
      step($mode & " selection", proc (f: FrameInfo) = f.clickAt(pixel),
        proc (f: FrameInfo): bool = wait > 3 and f.ready and
          f.core.sessions[0].base + trace in f.core.selection.selected)
    wideRecord(dmWiggle)
    wideRecord(dmDensity)
    step("without the first trace", proc (f: FrameInfo) =
      var filter = f.panel.layers[0].filter
      filter.components = {12'u8}
      shown = Many - 1
      f.apply(Command(kind: ckFilter, panel: MainPanel, filter: filter)),
      proc (f: FrameInfo): bool = wait > 6 and f.ready)
    step("the Pick button", proc (f: FrameInfo) = f.clickAt(f.markOf("plot.hand pick").centre),
      proc (f: FrameInfo): bool = wait > 3 and f.ready and f.breaks.state == bkDone)
    step("time across and reversed", proc (f: FrameInfo) =
      var d = f.panel.layers[0].display
      d.orientation = orTimeAcross
      f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
      f.apply(Command(kind: ckReverseAll, panel: MainPanel, reverse: true)),
      proc (f: FrameInfo): bool = wait > 6 and f.ready and f.panel.layers[0].reversed and
        f.panel.layers[0].display.orientation == orTimeAcross and f.breaks.state == bkDone)
    step("zoomed in", proc (f: FrameInfo) =
      var view = f.panel.view
      view.traces = Span(lo: float64(Near) - 10.5, hi: float64(Near) + 9.5)
      f.showView(view),
      proc (f: FrameInfo): bool = wait > 10 and f.ready and
        f.markOf("plot.first break pick " & $Near).size.x > 0)
    var time: float64
    step("the program's bar", proc (f: FrameInfo) =
      f.moveMouse(f.at(Near, 700)),
      proc (f: FrameInfo): bool =
        result = wait > 3 and f.ready and ToolWords in f.pick.breaks
        if result:
          let trace = f.panel.shown[Near]
          doAssert f.pick.trace == trace
          time = f.pick.at.tMs + f.pick.laterMs
          doAssert f.panel.layout.t0Ms == 0 and f.breaks.originMs == 50,
            "the plot and the picker start at one time: the record tests nothing"
          let bar = f.markOf("plot.first break pick " & $Near)
          let want = f.at(Near, f.breaks.pickOf(trace))
          if abs(bar.centre.x - want.x) > 2:
            faults.add "the program's bar is not at its pick: " & $bar.centre.x & " for " &
              $want.x)
    let dotName = "plot.first break hand dot " & $Near
    step("a pick", proc (f: FrameInfo) =
      f.clickAt(f.at(Near, 700)),
      proc (f: FrameInfo): bool =
        let dot = f.markOf(dotName)
        result = wait > 6 and f.ready and f.picks.len > 0 and dot.size.x > 0
        if result:
          let trace = f.panel.shown[Near]
          doAssert f.picks == @[(trace, time)], $f.picks & $faults
          doAssert abs(dot.centre.x - f.at(Near, 700).x) < 2, "the pick is not where it was put")
    # The key gains the count of hand picks, which can move the traces on screen.
    step("the readout at the dot", proc (f: FrameInfo) =
      f.moveMouse(f.markOf(dotName).centre),
      proc (f: FrameInfo): bool =
        let trace = f.panel.shown[Near]
        result = wait > 3 and f.ready and f.pick.found and f.pick.trace == trace
        if result:
          let program = f.breaks.readoutText(trace, f.core.editsOf(f.core.findPanel(MainPanel)))
          doAssert program.len > 0
          let both = "by hand " & formatFloat(time, ffDecimal, 1) & " ms; " & program
          if not f.pick.breaks.startsWith(both):
            faults.add "a hand pick took the program's words: " & f.pick.breaks)

    step("a record with an earlier onset", proc (f: FrameInfo) =
      var filter = f.panel.layers[0].filter
      filter.components = {}
      f.apply(Command(kind: ckFilter, panel: MainPanel, filter: filter))
      shown = 3
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: earlier)),
      proc (f: FrameInfo): bool = wait > 6 and f.ready)
    step("fit the three traces", proc (f: FrameInfo) =
      let v = f.panel.view
      f.showView(f.panel.layout.fitAll(v.columns, v.rows)),
      proc (f: FrameInfo): bool = wait > 6 and f.ready and f.breaks.state == bkDone)
    const warning = "cannot judge: earlier onset at 418.0 ms"
    step("the earlier onset", proc (f: FrameInfo) = f.moveMouse(f.at(0, 400)),
      proc (f: FrameInfo): bool = f.ready and f.pick.found and f.pick.trace == 0 and
        warning in f.pick.breaks and ToolWords in f.pick.breaks)
    step("the earlier onset beside a hand pick", proc (f: FrameInfo) =
      f.clickAt(f.at(0, 400)),
      proc (f: FrameInfo): bool =
        result = wait > 6 and f.ready and f.picks.len == 1 and "by hand" in f.pick.breaks
        if result:
          doAssert warning in f.pick.breaks, "a hand pick hid the warning: " & f.pick.breaks)
    step("a strip of the weak program pick beside the hand pick", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      doAssert not f.panel.layers[0].display.breakShowWeak and f.breaks.faintOf(0)
      doAssert f.markOf("plot.first break pick 0").size.x > 0,
        "the plot did not draw the weak program pick beside the hand pick"
      let id = $f.core.sessions[f.core.shownFile(f.core.findPanel(MainPanel))].base
      var picture: Picture
      let answer = f.core.stripShot(f.frontend,
        "{\"strip\":{\"traces\":[" & id & "," & id & "]}}", picture)
      doAssert answer.len == 0 and picture.shot.width > 0,
        "the strip refused the weak pick beside a hand pick: " & answer
      true)

    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
      elif not started:
        steps[at].act(f)
        started = true
        wait = 0
        since = getMonoTime()
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen: " & $f.picks & " \"" & f.pick.breaks & "\""
          f.stop()

    doAssert run(RunOptions(openPaths: @[path], windowSize: (1920, 1080), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "themes"), indexCacheDir: some(fx.dir / "cache"),
      assetDirs: some(@[assets]), project: some(makeDefaultProject(config)), onFrame: onFrame)) == 0
    doAssert failed.len == 0, failed & " " & $faults
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert faults.len == 0, $faults

when isMainModule:
  main()
