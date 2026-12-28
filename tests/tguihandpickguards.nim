## Hand picking takes no pick the user did not mean, in a window with the real mouse and keys:
## the click that brings the window forward, a press released off the plot and one released
## after a record change keep nothing, and the tool leaves with the overlay or its picks.
## Delete on a selection over two records acts on the record shown. The Pick button stands on
## the line of the first-break button, as high as it, and the status bar gives the trace first.
##
## Seen to fail: with the focus not asked at the press, "a focusing click kept a pick"; with the
## release taken anywhere, "a pick dragged off the plot was kept"; with the press kept both by
## the view's jump and by the source's check, "a press on another record asked for a pick"; with
## the tool left on, "the tool outlived the overlay", "the tool outlived the picks" and "the tool
## outlived the store"; with the traces of both records taken, "the menu counts another record's
## traces"; with the button as high as a text button, "the Pick button is not on the icons'
## line"; with the tool's words first, "the tool's words hide the trace's".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, importutils, math, monotimes, options, os, strutils]
import imguin/cimgui
from parseSEG import TraceKeys
import viewSEG/core/[geometry, seismicdocs, state, viewport]
from viewSEG/core/records/pickstore import psUser
from viewSEG/core/records/storethread import stop
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/tracemenus import removeHandPicks
import utils/[breakfiles, defaultproj, fixtures, waiting]

const
  ToolWords = "Pick: click, Delete, Esc"
  Half = Traces div 2 ## the traces of each of the two records

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc at(f: FrameInfo; position: int; ms: float64): Vec2 =
  let p = f.panel.view.screenAt(f.markOf("plot.data"), DataPoint(x: float64(position), tMs: ms),
    f.panel.layers[0].display.turn)
  vec2(round(p.x), round(p.y))

proc picks(f: FrameInfo): seq[(int, float64)] =
  ## The user's picks of the file: the trace and the time in whole tens of ms.
  for mark in f.core.shownPickRows(f.core.findPanel(MainPanel)):
    if mark.source == psUser: result.add (int(mark.trace), round(mark.pickMs.get / 10) * 10)

proc ready(f: FrameInfo): bool =
  f.panel.laidOut and f.panel.shown.len == Half and f.core.jobs.active.len == 0 and
    f.core.pickWritesOut.len == 0 and not f.inputWaiting

proc main*() =
  withFixtures fx:
    let path = fx.customShot("two.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
      k.record = if i < Half: 1 else: 2
      arrivalMs(k.offset))
    let config = fx.dir / "config"
    var steps: seq[Step]
    var at, wait, said = 0
    var started = false
    var since = getMonoTime()
    var failed = ""
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc settled(want: seq[(int, float64)]; words: string): proc (f: FrameInfo): bool =
      ## Done when the plot is at rest some frames later. The picks must then be `want`.
      result = proc (f: FrameInfo): bool =
        result = wait > 6 and f.ready
        if result: doAssert f.picks == want, words & ": " & $f.picks
    proc clickAt(f: FrameInfo; to: Vec2) =
      f.moveMouse(to)
      f.pressMouse(to, true)
      f.pressMouse(to, false)
    proc overlay(f: FrameInfo; breaks, picks: bool) =
      var d = f.panel.layers[0].display
      (d.firstBreaks, d.breakShowPicks) = (breaks, picks)
      f.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    proc toolOn() =
      step("the Pick button", proc (f: FrameInfo) = f.clickAt(f.markOf("plot.hand pick").centre),
        proc (f: FrameInfo): bool = wait > 3 and f.ready)
      step("the tool is on", proc (f: FrameInfo) = f.moveMouse(f.at(5, 600)),
        proc (f: FrameInfo): bool = f.ready and ToolWords in f.pick.breaks and
          f.pick.breaks != ToolWords and
          f.core.shownBreaks(f.core.findPanel(MainPanel)).state == bkDone)

    step("the file is shown", proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
      proc (f: FrameInfo): bool = wait > 10 and f.ready and f.markOf("plot.hand pick").size.x > 0)
    toolOn()
    step("the button and the words", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      let icon = f.markOf("plot." & seismicWords(soBreak).label)
      let word = f.markOf("plot.hand pick")
      doAssert word.pos.y == icon.pos.y and word.size.y == icon.size.y,
        "the Pick button is not on the icons' line: " & $word & " beside " & $icon
      doAssert f.pick.breaks.endsWith(ToolWords), "the tool's words hide the trace's"
      true)
    # The Files window has the focus: the click in the plot only brings that window forward.
    step("to the Files window", proc (f: FrameInfo) = f.clickAt(f.markOf("files.footer").centre),
      proc (f: FrameInfo): bool = wait > 3)
    step("a focusing click", proc (f: FrameInfo) = f.clickAt(f.at(5, 600)),
      settled(@[], "a focusing click kept a pick"))
    step("the next click", proc (f: FrameInfo) = f.clickAt(f.at(5, 600)),
      proc (f: FrameInfo): bool = f.ready and f.picks == @[(5, 600.0)])
    # A press dragged off the plot is dropped, and the pick the trace had stays.
    proc dragOff(trace: int) =
      step("a press on trace " & $trace, proc (f: FrameInfo) =
        f.moveMouse(f.at(trace, 900))
        f.pressMouse(f.at(trace, 900), true), proc (f: FrameInfo): bool = wait > 3)
      step("its release off the plot", proc (f: FrameInfo) =
        let plot = f.markOf("plot.data")
        let off = vec2(f.at(trace, 900).x, plot.pos.y + plot.size.y + 25)
        f.moveMouse(off)
        f.pressMouse(off, false), settled(@[(5, 600.0)], "a pick dragged off the plot was kept"))
    dragOff(5)
    dragOff(8)
    proc unsaid(words: string) =
      step("no message", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
        for i in said ..< f.core.log.len:
          doAssert "hand pick" notin f.core.log[i].text, words & ": " & f.core.log[i].text
        true)
    step("a press before the record changes", proc (f: FrameInfo) =
      said = f.core.log.len
      f.moveMouse(f.at(9, 700))
      f.pressMouse(f.at(9, 700), true), proc (f: FrameInfo): bool = wait > 3)
    step("record 2", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGather, panel: MainPanel, gather: 1)), proc (f: FrameInfo): bool =
        wait > 6 and f.ready and f.panel.shown[0] == Half)
    step("the release on record 2", proc (f: FrameInfo) = f.pressMouse(f.at(9, 700), false),
      settled(@[(5, 600.0)], "a record change kept the pick"))
    unsaid("a press on another record asked for a pick")
    # Delete on a selection over both records removes the picks of the record shown.
    step("a pick on record 2", proc (f: FrameInfo) = f.clickAt(f.at(3, 800)),
      proc (f: FrameInfo): bool = f.ready and f.picks == @[(5, 600.0), (Half + 3, 800.0)])
    step("a selection over both records", proc (f: FrameInfo) =
      let base = f.core.sessions[0].base
      f.apply(Command(kind: ckSelect, mode: smReplace,
        traces: @[base + 5, base + Half + 3, base + Half + 4])), proc (f: FrameInfo): bool =
        f.ready and f.core.selection.selected.len == 3 and f.pick.trace == Half + 3)
    step("Delete", proc (f: FrameInfo) =
      let k = f.core.findPanel(MainPanel)
      let base = f.core.sessions[0].base
      doAssert f.core.removeHandPicks(k, base + Half + 3).handPicks.len == 2,
        "the menu counts another record's traces"
      doAssert f.core.removeHandPicks(k, base + Half + 5).handPicks.len == 1,
        "a trace outside the selection takes the selection"
      doAssert f.core.removeHandPicks(k, base + 5).handPicks.len == 0,
        "a trace of another record can be removed"
      said = f.core.log.len
      for down in [true, false]:
        ImGuiIO_AddKeyEvent(igGetIO_Nil(), ImGui_Key_Delete, down),
      settled(@[(5, 600.0)], "Delete left the wrong picks"))
    unsaid("a removal said something")
    proc without(breaks, shown: bool; words: string) =
      step("without " & words, proc (f: FrameInfo) = f.overlay(breaks, shown),
        proc (f: FrameInfo): bool = wait > 3 and f.ready)
      step("a click without " & words, proc (f: FrameInfo) = f.clickAt(f.at(7, 900)),
        proc (f: FrameInfo): bool =
        result = wait > 6 and f.ready
        if result:
          doAssert ToolWords notin f.pick.breaks and
            f.core.selection.selected.len == 1, "the tool outlived " & words)
      step("the overlay is back", proc (f: FrameInfo) = f.overlay(true, true),
        settled(@[(5, 600.0)], "the tool outlived " & words))
      toolOn()
    without(false, true, "the overlay")
    without(true, false, "the picks")
    step("the records thread stops", proc (f: FrameInfo) =
      privateAccess(AppState)
      f.core.records.stop(), proc (f: FrameInfo): bool =
      result = wait > 6
      if result: doAssert ToolWords notin f.pick.breaks, "the tool outlived the store")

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

    doAssert run(RunOptions(openPaths: @[path], windowSize: (1600, 1000), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "themes"), indexCacheDir: some(fx.dir / "cache"),
      project: some(makeDefaultProject(config)), onFrame: onFrame)) == 0
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
