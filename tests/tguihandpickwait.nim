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
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, atomics, math, monotimes, options, os, strutils]
from parseSEG import TraceKeys
import imguin/cimgui
import viewSEG/core/[jobs, geometry, mapkinds, state]
from viewSEG/core/records/pickstore import psUser
import viewSEG/ui/imgui/app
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
  doAssert "by hand" in f.pick.breaks,
    "his pick left the readout while the picks " & what & ": \"" & f.pick.breaks & "\""

proc detach(f: FrameInfo) =
  ## Moves the Seismic window right of the main one, into a window of its own.
  let w = igFindWindowByName("###plot")
  if w.DockIsActive: igDockContextProcessUndockWindow(igGetCurrentContext(), w, true)
  let main = f.mainWindowRect
  igSetWindowPos_WindowPtr(w, ImVec2_c(x: main.pos.x + main.size.x + 20, y: 60),
    ImGui_Cond_Always.cint)
  igSetWindowSize_WindowPtr(w, ImVec2_c(x: 900, y: 900), ImGui_Cond_Always.cint)

var go: Atomic[bool] ## lets the job that keeps the background lane busy end

proc drive(maker: Maker; detached: bool) =
  go.store(false)
  withFixtures fx:
    let path = fx.customShot("two.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
      k.record = if i < Half: 1 else: 2
      arrivalMs(k.offset))
    let config = fx.dir / "config"
    var steps: seq[Step]
    var at, wait = 0
    var started = false
    var since = getMonoTime()
    var failed = ""
    let waits = if maker == mkCheck: "are the record's check's to make" else: "wait"
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc clickAt(f: FrameInfo; to: Vec2) =
      f.moveMouse(to)
      f.pressMouse(to, true)
      f.pressMouse(to, false)

    step("the file is shown", proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
      proc (f: FrameInfo): bool =
      wait > 10 and f.ready and f.core.jobs.active.len == 0 and
        f.markOf("plot.hand pick").size.x > 0)
    if detached:
      step("the Seismic window is detached", proc (f: FrameInfo) = f.detach(),
        proc (f: FrameInfo): bool = wait > 10 and f.ready and f.windowPlace("plot").apart)
    if maker == mkCheck:
      step("the noisy traces are asked for", proc (f: FrameInfo) =
        var s = f.core.settings
        s.map.filters = {mfNoisy}
        f.apply(Command(kind: ckSettings, settings: s)),
        proc (f: FrameInfo): bool = wait > 10 and f.ready and f.core.jobs.active.len == 0)
    step("the Pick button", proc (f: FrameInfo) = f.clickAt(f.markOf("plot.hand pick").centre),
      proc (f: FrameInfo): bool = wait > 3 and f.ready and f.breaks == bkDone and
        f.core.jobs.active.len == 0)
    step("a pick on finished picks", proc (f: FrameInfo) = f.clickAt(f.at(5, 600)),
      proc (f: FrameInfo): bool =
      result = wait > 6 and f.ready and f.picks == @[(5, 600.0)] and f.breaks == bkDone and
        f.markOf("plot.first break hand dot 5").size.x > 0
      if result: f.shown([5], bkDone, "are made"))
    step("the lane is taken, then a trace is killed", proc (f: FrameInfo) =
      discard f.core.jobs.submit(JobSpec(title: "long", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} =
        while not go.load and ctx.progress(1, 2): sleep(5))
      f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[f.core.sessions[0].base + 20], on: true)),
      proc (f: FrameInfo): bool =
        result = wait > 30 and f.ready
        if result:
          doAssert (f.core.breaksIndex(f.core.findPanel(MainPanel)) < 0) == (maker == mkCheck),
            "the picks are not the " & $maker & "'s to make"
          f.shown([5], bkComputing, waits))
    step("a click while the picks wait", proc (f: FrameInfo) = f.clickAt(f.at(8, 700)),
      proc (f: FrameInfo): bool =
      result = wait > 30 and f.ready and f.picks == @[(5, 600.0), (8, 700.0)]
      if result: f.shown([5, 8], bkComputing, waits))
    if maker == mkCheck:
      step("the check is stopped, the picker is asked", proc (f: FrameInfo) =
        for job in f.core.jobs.active:
          if "Check the record" in job.spec.title:
            f.apply(Command(kind: ckCancelJob, job: job.id)),
        proc (f: FrameInfo): bool =
          result = wait > 10 and f.ready and f.core.breaksIndex(f.core.findPanel(MainPanel)) >= 0
          if result: f.shown([5, 8], bkComputing, "wait"))
    step("the picker's job is stopped", proc (f: FrameInfo) =
      for job in f.core.jobs.active:
        if "first breaks" in job.spec.title: f.apply(Command(kind: ckCancelJob, job: job.id)),
      proc (f: FrameInfo): bool =
        result = wait > 10 and f.ready and f.breaks == bkFailed
        if result: f.shown([5, 8], bkFailed, "were stopped"))
    step("the lane is free", proc (f: FrameInfo) = go.store(true),
      proc (f: FrameInfo): bool = wait > 6 and f.ready and f.core.jobs.active.len == 0)

    # A step starts once the plot has stood still: the strip above it wraps anew when the
    # overlay's key changes, and a click aimed before that lands at another time.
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

    let width = if detached: 900 else: 1600
    doAssert run(RunOptions(openPaths: @[path], windowSize: (width, 1000), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      userThemeDir: some(fx.dir / "themes"), indexCacheDir: some(fx.dir / "cache"),
      project: some(makeDefaultProject(config)), onFrame: onFrame)) == 0
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  drive(mkPicker, detached = false)
  drive(mkCheck, detached = false)
  drive(mkPicker, detached = true)

when isMainModule:
  main()
