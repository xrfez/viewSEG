## Hand picking takes no pick the user did not mean, in a window with the real mouse and keys:
## the click that brings the window forward, a press released off the plot and one released
## after a record change keep nothing, and the tool leaves with the overlay or its picks.
## Delete on a selection over two records acts on the record shown. The Pick button stands on
## the line of the first-break button, as high as it, and the status bar gives the trace first.
## B with a read-only database says why in the status bar, until B, Esc or a database that can
## be written. "Remove my pick" acts where a trace it lists has a pick of the user's.
##
## Seen to fail: with the focus not asked at the press, "a focusing click kept a pick"; with the
## release taken anywhere, "a pick dragged off the plot was kept"; with the press kept both by
## the view's jump and by the source's check, "a press on another record asked for a pick"; with
## the tool left on, "the tool outlived the overlay", "the tool outlived the picks" and "the tool
## outlived the store"; with the traces of both records taken, "the menu counts another record's
## traces"; with the button as high as a text button, "the Pick button is not on the icons'
## line"; with the tool's words first, "the tool's words hide the trace's". With B silent, "B
## says why did not happen"; with Esc or B leaving the words, "Esc takes the words away" and "B
## takes the words away did not happen"; with the words kept for a later refusal, "the words came
## back unasked". With the row enabled for any trace, or an agent's mark taken for the
## user's, "the row acts on a trace with no pick"; with the next trace's mark taken, "the row acts
## on a trace with no mark".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## Appending the refusal to the comparison hid the read-only reason beside a hand pick.

import std/[assertions, importutils, math, monotimes, options, os, strutils]
import imguin/cimgui
from parseSEG import TraceKeys
import viewSEG/core/[geometry, seismicdocs, state, viewport]
from viewSEG/core/readout import rfTrace
from viewSEG/core/records/pickstore import psUser, pvCannotJudge
from viewSEG/core/records/storethread import stop
from viewSEG/core/records/storeprotocol import StoreState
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
    # The menu's row, with the tool off: one trace with no pick, then a selection with one.
    proc menuOn(position: int) =
      step("the menu on trace " & $position, proc (f: FrameInfo) =
        let to = f.at(position, 500)
        f.moveMouse(to)
        f.pressMouse(to, true, 3)
        f.pressMouse(to, false, 3), proc (f: FrameInfo): bool =
        wait > 6 and f.markOf("plot.menu.remove hand pick").size.x > 0)
      step("the row on trace " & $position, proc (f: FrameInfo) =
        f.clickAt(f.markOf("plot.menu.remove hand pick").centre), proc (f: FrameInfo): bool =
        wait > 6 and f.core.pickWritesOut.len == 0)
    proc tap(name: string; key: ImGuiKey; done: proc (f: FrameInfo): bool) =
      step(name, proc (f: FrameInfo) =
        for down in [true, false]: ImGuiIO_AddKeyEvent(igGetIO_Nil(), key, down), done)
    proc refusedOn(position: int; words: string) =
      menuOn(position)
      step("the menu stays", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
        doAssert f.markOf("plot.menu.remove hand pick").size.x > 0, words
        true)
      tap("the menu closes", ImGui_Key_Escape, proc (f: FrameInfo): bool =
        wait > 3 and f.markOf("plot.menu.remove hand pick").size.x == 0)
    proc select(traces: varargs[int]) =
      let wanted = @traces
      step("a selection", proc (f: FrameInfo) =
        var ids: seq[int]
        for trace in wanted: ids.add f.core.sessions[0].base + trace
        f.apply(Command(kind: ckSelect, mode: smReplace, traces: ids)),
        proc (f: FrameInfo): bool = f.core.selection.selected.len == wanted.len)
    tap("Esc leaves the tool", ImGui_Key_Escape,
      proc (f: FrameInfo): bool = wait > 3 and ToolWords notin f.pick.breaks)
    step("a pick on trace 4 of record 2", proc (f: FrameInfo) =
      f.apply(Command(kind: ckHandPick, pickPanel: MainPanel, handPicks: @[
        HandPick(trace: f.core.sessions[0].base + Half + 4, fileMs: some(700.0))])),
      proc (f: FrameInfo): bool = f.ready and f.picks == @[(5, 600.0), (Half + 4, 700.0)])
    step("an agent's mark on trace 9 of record 2", proc (f: FrameInfo) =
      f.apply(Command(kind: ckPickVerdict, origin: coAgent, panel: MainPanel, reason: "unclear",
        trace: f.core.sessions[0].base + Half + 9, verdict: pvCannotJudge)),
      proc (f: FrameInfo): bool =
        f.ready and f.core.shownPickRows(f.core.findPanel(MainPanel)).len == 3)
    refusedOn(9, "the row acts on a trace with no pick")
    refusedOn(2, "the row acts on a trace with no mark") # the next mark is the user's
    select(5, Half + 2, Half + 3) # trace 5 of record 1 has one
    refusedOn(2, "the row acts on a selection with no pick here")
    select(Half + 3, Half + 4)
    menuOn(3)
    step("the selection's pick is removed", proc (f: FrameInfo) = discard,
      settled(@[(5, 600.0)], "the row did not remove a selected trace's pick"))
    # B where no pick can be kept says why, and the words go with B, Esc and the reason.
    const Why = "database is read-only"
    proc access(name: string; to: StoreState; done: proc (f: FrameInfo): bool) =
      step(name, proc (f: FrameInfo) =
        privateAccess(FrameInfo)
        privateAccess(AppState)
        f.ui.core.recordsState = to, done)
    proc whySaid(f: FrameInfo): bool =
      Why in f.pick.breaks and f.markOf("status.firstbreak").size.x > 0
    proc whyGone(f: FrameInfo): bool = wait > 3 and Why notin f.pick.breaks
    access("the database is read-only", ssReadOnly, whyGone)
    for (name, key) in [("B", ImGui_Key_B), ("Esc", ImGui_Key_Escape)]:
      tap("B says why", ImGui_Key_B, proc (f: FrameInfo): bool =
        wait > 3 and f.whySaid and ToolWords notin f.pick.breaks)
      tap(name & " takes the words away", key, whyGone)
    tap("B says why", ImGui_Key_B, proc (f: FrameInfo): bool = wait > 3 and f.whySaid)
    access("the database can be written", ssReady, whyGone)
    access("the database is read-only again", ssReadOnly, proc (f: FrameInfo): bool =
      result = wait > 3
      if result: doAssert f.whyGone, "the words came back unasked")
    access("the database can be written again", ssReady, whyGone)
    step("the earlier record has the hand pick", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGather, panel: MainPanel, gather: 0)),
      proc (f: FrameInfo): bool = wait > 6 and f.ready and
        f.markOf("plot.first break hand dot 5").size.x > 0)
    access("the hand pick's database is read-only", ssReadOnly, whyGone)
    proc atWidth(width: int; showHand: bool) =
      step("the status bar at " & $width, proc (f: FrameInfo) =
        if showHand:
          var settings = f.core.settings
          settings.readout = @[rfTrace]
          f.apply(Command(kind: ckSettings, settings: settings))
        f.resizeWindow(width, 900),
        proc (f: FrameInfo): bool = wait > 8 and f.ready and f.windowSize == (width, 900))
      step("fit the resized plot", proc (f: FrameInfo) =
        igSetWindowFocus_Str("###plot")
        let v = f.panel.view
        f.showView(f.panel.layout.fitAll(v.columns, v.rows)),
        proc (f: FrameInfo): bool = wait > 8 and f.ready and
          f.markOf("plot.first break hand dot 5").size.x > 0)
      step("hover on the hand pick", proc (f: FrameInfo) =
        f.moveMouse(f.markOf("plot.first break hand dot 5").centre),
        proc (f: FrameInfo): bool = wait > 4 and f.ready and f.pick.handBreak.len > 0)
      tap("B gives the hand pick refusal", ImGui_Key_B, proc (f: FrameInfo): bool =
        result = wait > 4 and f.whySaid
        if result:
          let labels = f.markNames("status.firstbreak.label:")
          let why = f.core.handPickWhy(f.core.findPanel(MainPanel))
          doAssert labels.len == 1 and why in labels[0],
            "the read-only reason was clipped at " & $width & ": " & $labels
          doAssert (f.pick.handBreak in labels[0]) == showHand,
            "the hand time's status at " & $width & ": " & $labels)
      tap("Esc takes the reason away", ImGui_Key_Escape, whyGone)
    atWidth(1000, showHand = false)
    atWidth(1920, showHand = true)
    access("the hand pick's database is writable", ssReady, whyGone)
    toolOn()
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
