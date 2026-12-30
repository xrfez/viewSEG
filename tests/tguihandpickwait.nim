## A hand pick is shown whatever the program's own picks are doing, in a window with the real
## mouse: while they wait behind another background job (a trace was just killed), a pick
## made before stays drawn and read out, and a click keeps one that is drawn and read out at
## once; the same when the picker's job is stopped and its picks could not be made. The same
## again with the Seismic window detached from the main one, and while the record's own check
## (the map's noisy traces are asked for) is to make the picks, so there is no result at all.
##
## Seen to fail: with the hand picks drawn only on finished picks, "his pick left the plot while
## the picks wait"; with the readout gated on them, "his pick left the readout while the
## picks wait"; the same two with "were stopped" for a stopped picker. With the overlay skipped
## where there is no result, "his pick left the plot while the picks are the record's check's to
## make"; with the readout skipped there, the same of the readout.
## With the slot kept while the tool is off, "with the tool off the key has a gap or cuts its
## words", and with that look left out, "with the tool off the plot is 381.0 px below the
## window's top, not 314.0". With no free room given to the words, "the key's words are cut
## beside free room"; with all the room the words need given to them, or with that room counted
## when the strip wraps, "the plot is not at one place at every width"; without the room for
## "stale" beside an agent's mark, "the first-break key changed width".
## Giving the picker note its text width moved the detached plot's hand dot by 34 px
## when picking finished. Leaving the held readout in place repeated the hand time in
## the trace menu while the record check was waiting.
## Sizing the gain control from the current picker's label moved the density plot's top
## at 780 pixels after choosing Pick, setting gain around the first break and killing a trace.
## Reserving that whole width for the other normalization scopes made their controls wider.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS` saves the dark status bar and picker states.

import std/[assertions, atomics, math, monotimes, options, os, strutils]
from parseSEG import TraceKeys
import imguin/cimgui
import viewSEG/core/[firstbreaks, jobs, geometry, mapkinds, state]
from viewSEG/core/records/pickstore import psUser, pvGood
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/fittext import textWidth
import viewSEG/ui/imgui/[marks, plotgain]
from viewSEG/view/theme import EverforestDark
import utils/[breakfiles, defaultproj, fixtures, waiting]

const Half = Traces div 2 ## the traces of each of the two records

type
  Maker = enum ## what is to make the program's picks once a trace is killed
    mkPicker = "picker", mkCheck = "record's check"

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

proc breaks(f: FrameInfo): BreakState = f.core.shownBreaks(f.core.findPanel(MainPanel)).state

proc ready(f: FrameInfo): bool =
  f.panel.laidOut and f.panel.shown.len == Half and f.core.pickWritesOut.len == 0 and
    not f.inputWaiting

proc shown(f: FrameInfo; traces: openArray[int]; state: BreakState; what: string) =
  ## His picks on `traces` are drawn, and the one under the pointer is read out, while the
  ## program's picks are in `state`.
  doAssert f.breaks == state, "the program's picks are " & $f.breaks & ", not " & $state
  for trace in traces:
    doAssert f.markOf("plot.first break hand dot " & $trace).size.x > 0,
      "his pick left the plot while the picks " & what & ": trace " & $trace
  doAssert f.pick.breaks.startsWith("by hand "),
    "his pick left the readout while the picks " & what & ": \"" & f.pick.breaks & "\""
  let hand = f.pick.breaks.split(" ms", maxsplit = 1)[0] & " ms"
  let labels = f.markNames("status.firstbreak.label:")
  doAssert labels.len == 1, "the first-break readout has no label"
  let label = f.markOf(labels[0])
  let theme = f.markOf("status.theme")
  doAssert labels[0].startsWith("status.firstbreak.label:" & hand) and
    label.size.x >= textWidth(hand) and label.pos.x + label.size.x <= theme.pos.x - 15,
    "his hand time was clipped while the picks " & what & ": " & labels[0] & " " & $label

proc placePlot(f: FrameInfo; detached: bool) =
  ## A fixed-size detached plot, or a plot as wide as the main window.
  let w = igFindWindowByName("###plot")
  if w.DockIsActive: igDockContextProcessUndockWindow(igGetCurrentContext(), w, true)
  let main = f.mainWindowRect
  if detached:
    igSetWindowPos_WindowPtr(w, ImVec2_c(x: main.pos.x + main.size.x + 20, y: 60),
      ImGui_Cond_Always.cint)
    igSetWindowSize_WindowPtr(w, ImVec2_c(x: 1000, y: 900), ImGui_Cond_Always.cint)
  else:
    f.keepInMainWindow()
    igSetWindowPos_WindowPtr(w, ImVec2_c(x: main.pos.x, y: main.pos.y + 80),
      ImGui_Cond_Always.cint)
    igSetWindowSize_WindowPtr(w, ImVec2_c(x: main.size.x, y: main.size.y - 130),
      ImGui_Cond_Always.cint)
    igSetWindowFocus_Str("###plot")

var go: Atomic[bool] ## lets the job that keeps the background lane busy end

const NoModel = FirstBreaks(state: bkDone).statusWords ## what the key says without offsets

const Widths = 21 ## how many widths of the plot's window are looked at

proc drive(maker: Maker; width = 1600; detached = false; doubled = false; offsets = true;
    top = 0'f32) =
  ## Without `offsets` the program has no model, and says so in words longer than the key's slot.
  ## `top`: how far below the window's top the plot was before the program had the tool
  ## (0: not looked at, where the tool's button itself takes a line more).
  go.store(false)
  withFixtures fx:
    let path = fx.customShot("two.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
      k.record = if i < Half: 1 else: 2
      result = arrivalMs(k.offset)
      if not offsets: k.offset = NaN)
    let config = fx.dir / "config"
    var steps: seq[Step]
    var at, wait = 0
    var started = false
    var since = getMonoTime()
    var failed = ""
    var beforePlot, beforeDot, beforeWheel: Rect
    var noHandStable, stoppedKeyStable = true
    var doneTops, waitingTops: seq[float32] = @[]
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let waits = if maker == mkCheck: "are the record's check's to make" else: "wait"
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc clickAt(f: FrameInfo; to: Vec2) =
      f.moveMouse(to)
      f.pressMouse(to, true)
      f.pressMouse(to, false)
    proc holdLane(f: FrameInfo) =
      go.store(false)
      discard f.core.jobs.submit(JobSpec(title: "Hold the background lane", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} =
        while not go.load and ctx.progress(1, 2): sleep(5))
    proc cancelPicker(f: FrameInfo) =
      for job in f.core.jobs.active:
        if "first breaks" in job.spec.title: f.apply(Command(kind: ckCancelJob, job: job.id))
    proc killTrace(f: FrameInfo; trace: int) =
      f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[f.core.sessions[0].base + trace], on: true))
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0 and maker == mkPicker and not detached and width in [900, 1600]:
        let file = "handpick-" & name & "-" & $width & "-" & $int(f.scale * 100) & ".png"
        doAssert f.savePng(shots / file), file
    proc samePlace(f: FrameInfo; state: string) =
      doAssert f.markOf("plot.first break hand dot 8") == beforeDot,
        "the hand dot moved when " & state & ": " & $beforeDot & " to " &
          $f.markOf("plot.first break hand dot 8")
      doAssert f.markOf("plot.data") == beforePlot,
        "the plot moved when " & state & ": " & $beforePlot & " to " & $f.markOf("plot.data")
    proc pressB() =
      ImGuiIO_AddKeyEvent(igGetIO_Nil(), ImGui_Key_B, true)
      ImGuiIO_AddKeyEvent(igGetIO_Nil(), ImGui_Key_B, false)
    proc sameKey(f: FrameInfo): bool =
      # (words longer than the slot widen the key where the strip has room)
      not offsets or f.markOf("plot.first break key settings") == beforeWheel

    proc swept(f: FrameInfo; tops: var seq[float32]): bool =
      ## Makes the plot's window narrower in steps of 44 px, from 1920 to 1040, and keeps the
      ## plot's top at each; true when the window has its width again. At 1172 px the key just
      ## fits its line without the longer words.
      let w = igFindWindowByName("###plot")
      let k = wait div 5
      if wait mod 5 == 4 and k < Widths: tops.add f.markOf("plot.data").pos.y
      if wait mod 5 == 0:
        igSetWindowSize_WindowPtr(w, ImVec2_c(x: float32(if k < Widths: 1920 - 44 * k else: 1920),
          y: w.Size.y), ImGui_Cond_Always.cint)
      # The pointer goes back to the pick on the plot that has its size again.
      if k == Widths: f.moveMouse(vec2(4, 4))
      elif wait == 5 * Widths + 5: f.moveMouse(f.at(5, 600))
      k == Widths + 3

    step("the file is shown", proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
      proc (f: FrameInfo): bool =
      wait > 10 and f.ready and f.core.jobs.active.len == 0 and
        f.markOf("plot.hand pick").size.x > 0)
    if doubled:
      step("the UI is at 200 %", proc (f: FrameInfo) =
        f.apply(Command(kind: ckUiSize, uiSize: ui200)),
        proc (f: FrameInfo): bool = wait > 10 and f.ready and f.scale == 2)
    if detached or width == 1920 or (doubled and width == 1600):
      step("the Seismic window is moved", proc (f: FrameInfo) = f.placePlot(detached),
        proc (f: FrameInfo): bool =
        wait > 10 and f.ready and
          (if detached: f.windowPlace("plot").apart else: not f.windowPlace("plot").docked))
    if width == 1920:
      step("the wide strip uses density", proc (f: FrameInfo) =
        var d = f.panel.layers[0].display
        d.mode = dmDensity
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d)),
        proc (f: FrameInfo): bool =
          wait > 10 and f.ready and f.panel.layers[0].display.mode == dmDensity)
    if maker == mkCheck:
      step("the noisy traces are asked for", proc (f: FrameInfo) =
        var s = f.core.settings
        s.map.filters = {mfNoisy}
        f.apply(Command(kind: ckSettings, settings: s)),
        proc (f: FrameInfo): bool = wait > 10 and f.ready and f.core.jobs.active.len == 0)
    step("the Pick button with no hand picks yet", proc (f: FrameInfo) =
      if maker == mkPicker: f.holdLane()
      if doubled:
        f.moveMouse(f.markOf("plot.data").centre)
      else:
        f.clickAt(f.markOf("plot.hand pick").centre),
      proc (f: FrameInfo): bool =
        if doubled and wait == 3: pressB()
        f.panel.layers[0].display.firstBreaks and
          f.core.breaksIndex(f.core.findPanel(MainPanel)) >= 0)
    step("the plot with the picker on and no hand picks", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      let state = if maker == mkPicker: bkComputing else: bkDone
      result = wait > 10 and f.ready and f.breaks == state
      if result:
        beforePlot = f.markOf("plot.data")
        beforeWheel = f.markOf("plot.first break key settings"))
    if maker == mkPicker:
      step("the picker stops with no hand picks", cancelPicker, proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkFailed
        if result: noHandStable = beforePlot == f.markOf("plot.data") and f.sameKey)
      step("a kill asks for new picks", proc (f: FrameInfo) = f.killTrace(22),
        proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkComputing
        if result:
          beforePlot = f.markOf("plot.data")
          beforeWheel = f.markOf("plot.first break key settings"))
    step("the program's picks finish with no hand picks", proc (f: FrameInfo) = go.store(true),
      proc (f: FrameInfo): bool =
      result = wait > 3 and f.ready and f.breaks == bkDone and f.core.jobs.active.len == 0
      if result:
        noHandStable = noHandStable and beforePlot == f.markOf("plot.data") and f.sameKey)
    step("the tool is off, with no hand picks", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("plot.data").centre),
      proc (f: FrameInfo): bool =
      if wait == 3: pressB()
      result = wait > 10 and f.ready
      if result:
        let key = f.markOf("plot.first break key")
        let wheel = f.markOf("plot.first break key settings")
        let note = if offsets: 0'f32 else: textWidth(NoModel)
        doAssert abs(wheel.pos.x - key.pos.x - key.size.x - note) < 0.01,
          "with the tool off the key has a gap or cuts its words: " & $key & " " & $wheel
        let below = f.markOf("plot.data").pos.y - f.windowPlace("plot").rect.pos.y
        doAssert top == 0 or below == top,
          "with the tool off the plot is " & $below & " px below the window's top, not " & $top)
    step("the tool is on again", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      if wait == 3: pressB()
      result = wait > 10 and f.ready
      if result:
        noHandStable = noHandStable and beforePlot == f.markOf("plot.data")
        if not offsets:
          doAssert f.markOf("plot.first break note").size.x >= textWidth(NoModel),
            "the key's words are cut beside free room")
    step("a pick on finished picks", proc (f: FrameInfo) = f.clickAt(f.at(5, 600)),
      proc (f: FrameInfo): bool =
      result = wait > 6 and f.ready and f.picks == @[(5, 600.0)] and f.breaks == bkDone and
        f.markOf("plot.first break hand dot 5").size.x > 0
      if result: f.shown([5], bkDone, "are made"))
    step("an agent's verdict, which a kill makes stale", proc (f: FrameInfo) =
      f.apply(Command(kind: ckPickVerdict, origin: coAgent, panel: MainPanel,
        trace: f.core.sessions[0].base + 3, verdict: pvGood, reason: "a clear break")),
      proc (f: FrameInfo): bool =
        wait > 6 and f.ready and f.core.shownPickRows(f.core.findPanel(MainPanel)).len == 2)
    let sweeps = width == 1920 and not offsets
    if sweeps:
      step("the plot at every width on finished picks", proc (f: FrameInfo) = discard,
        proc (f: FrameInfo): bool = f.swept(doneTops))
    step("the lane is taken, then a trace is killed", proc (f: FrameInfo) =
      f.holdLane()
      f.killTrace(20),
      proc (f: FrameInfo): bool =
        result = wait > 30 and f.ready
        if result:
          doAssert (f.core.breaksIndex(f.core.findPanel(MainPanel)) < 0) == (maker == mkCheck),
            "the picks are not the " & $maker & "'s to make"
          f.shown([5], bkComputing, waits))
    if sweeps:
      step("the plot at every width while the picks wait", proc (f: FrameInfo) = discard,
        proc (f: FrameInfo): bool =
        result = f.swept(waitingTops)
        if result:
          doAssert waitingTops.len == Widths and waitingTops == doneTops,
            "the plot is not at one place at every width: " & $waitingTops & " while the picks " &
              "wait, " & $doneTops & " when they are made")
    step("a click while the picks wait", proc (f: FrameInfo) = f.clickAt(f.at(8, 700)),
      proc (f: FrameInfo): bool =
      result = wait > 30 and f.ready and f.picks == @[(5, 600.0), (8, 700.0)]
      if result: f.shown([5, 8], bkComputing, waits))
    # With the tool on it was the plot without a pick by hand that had to stay in its place, from
    # here on it is the one with such picks and the tool off.
    step("the tool is left while the picks wait", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false),
      proc (f: FrameInfo): bool =
      result = wait > 10 and f.ready
      if result:
        f.shown([5, 8], bkComputing, waits)
        beforePlot = f.markOf("plot.data")
        beforeDot = f.markOf("plot.first break hand dot 8")
        beforeWheel = f.markOf("plot.first break key settings")
        let record = f.markOf("plot.previous record").centre
        let sort = f.markOf("plot.sort").centre
        let wrapped = sort.y - record.y > 8
        if width == 1920 and not doubled:
          doAssert not wrapped, "the wide strip wrapped: " & $(f.windowPlace("plot").rect,
            record, sort, f.markOf("plot.first break key settings"))
        elif detached:
          doAssert wrapped, "the narrow strip did not wrap"
        f.shot("waiting"))
    if maker == mkCheck:
      step("the trace menu holds just one hand time", proc (f: FrameInfo) =
        let point = beforeDot.centre
        f.pressMouse(point, true, 3)
        f.pressMouse(point, false, 3),
        proc (f: FrameInfo): bool =
          result = wait > 8 and f.markOf("plot.menu.remove hand pick").size.x > 0
          if result:
            doAssert f.pick.breaks.count("by hand ") == 1,
              "the trace menu repeated the hand time: " & f.pick.breaks)
      step("the trace menu closes", proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false),
        proc (f: FrameInfo): bool =
          wait > 4 and f.markOf("plot.menu.remove hand pick").size.x == 0)
      step("the check is stopped, the picker is asked", proc (f: FrameInfo) =
        for job in f.core.jobs.active:
          if "Check the record" in job.spec.title:
            f.apply(Command(kind: ckCancelJob, job: job.id)),
        proc (f: FrameInfo): bool =
          result = wait > 10 and f.ready and f.core.breaksIndex(f.core.findPanel(MainPanel)) >= 0
          if result: f.shown([5, 8], bkComputing, "wait"))
    step("the picker's job is stopped", cancelPicker,
      proc (f: FrameInfo): bool =
      result = wait > 10 and f.ready and f.breaks == bkFailed
      if result:
        f.shown([5, 8], bkFailed, "were stopped")
        f.samePlace("picking stopped")
        stoppedKeyStable = f.sameKey
        f.shot("failed"))
    step("the lane is free", proc (f: FrameInfo) = go.store(true),
      proc (f: FrameInfo): bool = wait > 6 and f.ready and f.core.jobs.active.len == 0)
    step("the picks of the edited record finish", proc (f: FrameInfo) = f.killTrace(19),
      proc (f: FrameInfo): bool =
      result = wait > 10 and f.ready and f.breaks == bkDone and f.core.jobs.active.len == 0
      if result:
        f.shown([5, 8], bkDone, "finish")
        f.samePlace("picking finished")
        doAssert noHandStable, "the plot or first-break key moved with no hand picks"
        doAssert stoppedKeyStable and f.sameKey, "the first-break key changed width"
        f.shot("done"))

    if width == 1920 and offsets:
      step("Pick on in density", proc (f: FrameInfo) = pressB(),
        proc (f: FrameInfo): bool = wait > 4 and f.ready and "Pick: click" in f.pick.breaks)
      step("gain around the first break", proc (f: FrameInfo) =
        var d = f.panel.layers[0].display
        (d.gain, d.normScope, d.normAround) = (dgNormalized, perTrace, true)
        (d.normBeforeMs, d.normAfterMs) = (8.0, 8.0)
        f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d)),
        proc (f: FrameInfo): bool = wait > 6 and f.ready and f.panel.around.effective == amOn)
      step("a killed trace at 780 pixels", proc (f: FrameInfo) =
        f.holdLane()
        f.killTrace(18)
        let w = igFindWindowByName("###plot")
        igSetWindowSize_WindowPtr(w, ImVec2_c(x: 780, y: w.Size.y), ImGui_Cond_Always.cint),
        proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkComputing and
          f.panel.around.effective == amWaiting
        if result: beforePlot = f.markOf("plot.data"))
      step("picks finish at 780 pixels", proc (f: FrameInfo) = go.store(true),
        proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkDone and f.panel.around.effective == amOn
        if result:
          let top = f.markOf("plot.data").pos.y
          doAssert top == beforePlot.pos.y,
            "gain around the first break moved the plot's top at 780 px: " &
              $beforePlot.pos.y & " to " & $top)
      step("Pick off with hand picks", proc (f: FrameInfo) =
        f.moveMouse(f.markOf("plot.first break hand dot 5").centre),
        proc (f: FrameInfo): bool =
        if wait == 3: pressB()
        wait > 6 and f.ready and f.pick.handBreak.len > 0 and "Pick: click" notin f.pick.breaks)
      step("a killed trace with Pick off", proc (f: FrameInfo) =
        f.holdLane()
        f.killTrace(17),
        proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.panel.around.effective == amWaiting
        if result: beforePlot = f.markOf("plot.data"))
      step("the picks are cancelled with Pick off", cancelPicker,
        proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkFailed and
          f.panel.around.effective == amNoModel
        if result:
          doAssert f.markOf("plot.data").pos.y == beforePlot.pos.y,
            "cancelling the picker moved the plot's top at 780 px")

    # A step starts after the plot has settled from opening, resizing or changing the layout.
    var plot = Rect()
    var still = 0
    proc onFrame(f: FrameInfo) =
      let now = f.markOf("plot.data")
      still = if now == plot: still + 1 else: 0
      plot = now
      if at >= steps.len or failed.len > 0:
        go.store(true)
        f.stop()
      elif not started and still >= 10:
        steps[at].act(f)
        started = true
        wait = 0
        since = getMonoTime()
      else:
        inc wait
        if started and wait >= 2 and steps[at].done(f):
          inc at
          started = false
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen: " & $f.picks & " " & $f.breaks & " \"" &
            f.pick.breaks & "\""
          f.stop()

    doAssert run(RunOptions(openPaths: @[path], windowSize: (width, 1000), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "themes"), indexCacheDir: some(fx.dir / "cache"),
      project: some(makeDefaultProject(config)), onFrame: onFrame)) == 0
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc checkGainWidths(scale: float32) =
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  let style = igGetStyle()
  style.FontSizeBase = 15 * scale
  ImGuiStyle_ScaleAllSizes(style, scale)
  var p = Panel(id: MainPanel, kind: gkShot, layers: @[Layer(display:
    DisplaySettings(gain: dgNormalized, normBeforeMs: 8, normAfterMs: 8))])
  var box: GainBox
  for width in [700'f32, 780, 900, 1280, 1600, 1920]:
    io.DisplaySize = ImVec2_c(x: width, y: 1000)
    var widths: array[3, float32]
    for i, (scope, around) in [(perPanel, true), (perTrace, false), (perTrace, true)]:
      (p.layers[0].display.normScope, p.layers[0].display.normAround) = (scope, around)
      for mode in AroundMode:
        p.around.mode = mode
        var marks: Marks = @[]
        var cmds: seq[Command] = @[]
        var notes: seq[string] = @[]
        igNewFrame()
        igSetNextWindowPos(ImVec2_c(), 0, ImVec2_c())
        igSetNextWindowSize(io.DisplaySize, 0)
        discard igBegin("Plot", nil, ImGui_WindowFlags_NoTitleBar.cint)
        let needed = drawGainControls(p, box, EverforestDark, marks, cmds, notes, width)
        igEnd()
        igRender()
        if mode == amOn: widths[i] = needed
        else:
          doAssert needed == widths[i], "the gain control changed width: " & $(width, scale, mode)
    doAssert widths[0] < widths[2] and widths[1] < widths[2],
      "the other normalization scopes took the width for gain around the first break"

proc main*() =
  drive(mkPicker, width = 900, detached = true, top = 105)
  drive(mkPicker)
  drive(mkCheck)
  drive(mkPicker, width = 900, doubled = true)
  drive(mkPicker, doubled = true)
  drive(mkPicker, width = 1920, top = 125)
  drive(mkPicker, width = 1920, doubled = true, top = 314)
  drive(mkPicker, width = 1920, offsets = false, top = 125)
  if getEnv("VIEWSEG_SCREENSHOTS").len > 0: drive(mkPicker, width = 900)
  for scale in [1'f32, 2]: checkGainWidths(scale)

when isMainModule:
  main()
