## The plot's right-click menu offers a project rule on the rows Reverse polarity, Kill,
## Exclude from plot filters and the trace's own filter, headless, driven by real clicks: the
## row is a button and a submenu; "From this record on" in the submenu sends `ckTraceRule`
## from the trace's time for its receiver's component, the row is then ticked and its submenu
## says so and offers "Remove this rule", which takes the rule away. The filter row's rule is
## disabled while the trace has no filter of its own.
## The file is a SEG-D Rev 3 record whose traces time their first sample, 6 ms before the shot:
## the rule, and a station moved in the typed dialog with "From this trace's time on", start
## at the shot (`shotTime`), not at the keys' time.
## `VIEWSEG_SCREENSHOTS=<dir>` saves ruleui-1.png (a rule in force) and ruleui-2.png (none).
## "All records" sends an `always` rule (no start): the row and its choice are ticked, "From
## this record on" is not, and no "Remove this rule" is offered (no rule starts here); a second
## click takes it away. allrecords.png shows it.
##
## Last, a continuous record, whose traces' times are their own starts: the status bar, the
## submenu and the dialog say "start" and "trace".
##
## Seen to fail: with `ruleRow` taking no trace for one with its own start, "the trace's own
## start is not offered from this trace on"; with the pick's `ownStart` not set, "the trace's
## start is captioned shot"; with the dialog's `ownStart` not set, "the dialog does not say
## from this trace on"; with the submenu's click sending nothing, "the rule was not kept"; with
## `ruleRow` not ticking a held rule, "the row is not ticked by the rule"; with the "All
## records" click sending a dated rule, "the all-records rule was not kept"; with the choice
## not ticked, "All records is not ticked"; with its second click sending nothing, "the
## all-records rule was not taken away"; with the menu's rule sent from the keys' time, "not
## from this trace's shot"; with the dialog holding the keys' time, "the move is not from the
## shot"; with `starts` compared with the keys' time, "its submenu offers Remove this rule did
## not happen".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os]
import parseSEG
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import viewSEG/core/[geometry, recordtime, session, state, stationmoves, tracerules]
import viewSEG/ui/imgui/app
import utils/[fixtures, shotclocks, waiting]

proc writeRecord(path: string) =
  ## One record of 24 receivers whose first samples are 6 ms before the shot, which is at
  ## midnight.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 200))
  for i in 0 ..< 24:
    var k = initTraceKeys()
    (k.record, k.channel, k.status, k.component) = (1.0, float64(i + 1), tsLive, 1'u8)
    k.sensorType = 1
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 1.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(i + 1), 1'i16)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (100.0, 100.0, 200.0 + 10 * float64(i), 100.0)
    (k.t0Ms, k.intervalUs) = (-6.0, 2000.0)
    var x = newSeq[float32](200)
    for j, v in x.mpairs: v = float32(sin(float64(i + j) / 5))
    w.writeStamped(k, MidnightUs, x)
  doAssert w.close().len == 0

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let record = fx.dir / "record.sgd"
    writeRecord(record)
    let opts = RunOptions(openPaths: @[record], windowSize: (1600, 1000), theme: forceDark,
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var hovered = -1 # the survey-wide trace the menu was opened on
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    template keysAt(f: FrameInfo; t: int): untyped = f.core.sessions[0].file.index.keys[t]
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        doAssert f.savePng(shots / name), name & " was not written"

    step("the file is shown", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data"))
    proc openMenu(f: FrameInfo): bool =
      if f.hasMark("plot.menu.reverse"): return true
      if wait mod 12 == 2: f.click(f.markOf("plot.data").centre, 3)
      false
    proc openSub(f: FrameInfo; row, item: string): bool =
      ## Hovers the row until its submenu shows `item`.
      if f.hasMark(item): return true
      if f.hasMark(row) and wait mod 8 == 3: f.moveMouse(f.markOf(row).centre)
      false
    step("the menu opens", noop, proc (f: FrameInfo): bool =
      if not openMenu(f): return false
      hovered = f.core.selection.hover
      hovered >= 0)
    step("the menu has no rule yet", noop, proc (f: FrameInfo): bool =
      doAssert not f.hasMark("plot.menu.reverse.tick"), "ticked with no rule"
      for row in ["plot.menu.kill", "plot.menu.exclude", "plot.menu.filter"]:
        doAssert f.hasMark(row), row & " is missing"
      true)
    step("the submenu shows the choice", noop, proc (f: FrameInfo): bool =
      if not openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule") or wait < 14:
        return false
      doAssert not f.hasMark("plot.menu.reverse.rule.remove"), "a rule to remove with none"
      doAssert f.hasMark("plot.menu.reverse.rule.item:From this record on"),
        "a shot's trace is not offered from its record on"
      doAssert f.hasMark("status.shot time.caption:shot"), "a shot's trace is not captioned shot"
      f.shot "ruleui-2.png"
      true)
    step("the filter's choice is there while the trace has no filter", noop,
      proc (f: FrameInfo): bool =
      if not openSub(f, "plot.menu.filter", "plot.menu.filter.rule"): return false
      doAssert f.core.project.doc.traceRules.len == 0
      true)
    step("the menu reopens", noop, proc (f: FrameInfo): bool =
      if openMenu(f): return f.hasMark("plot.menu.reverse")
      false)
    step("From this record on keeps a rule", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 1: return true
      if openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule") and wait mod 6 == 3:
        f.click(f.markOf("plot.menu.reverse.rule").centre)
      false)
    step("the rule is the trace's", noop, proc (f: FrameInfo): bool =
      let r = f.core.project.doc.traceRules[0]
      let k = f.keysAt(hovered - f.core.sessions[0].base)
      doAssert r.kind == rkReversed and r.on, "the rule is not a reversal"
      doAssert k.shotTime != k.time, "the file does not time its first samples"
      doAssert r.fromTime == k.shotTime, "not from this trace's shot"
      doAssert r.component == int(k.component), "not this trace's"
      doAssert r.station.line == k.rcvLine and r.station.point == k.rcvPoint
      true)
    step("the row is ticked by the rule", noop, proc (f: FrameInfo): bool =
      if not openMenu(f):
        return false
      if wait < 6: return false
      doAssert f.hasMark("plot.menu.reverse.tick"), "the row is not ticked by the rule"
      doAssert not f.hasMark("plot.menu.kill.tick")
      true)
    step("its submenu offers Remove this rule", noop, proc (f: FrameInfo): bool =
      if not openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule.remove") or wait < 14:
        return false
      f.shot "ruleui-1.png"
      true)
    step("Remove took the rule away", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 0: return true
      if wait mod 6 == 3: f.click(f.markOf("plot.menu.reverse.rule.remove").centre)
      false)

    step("the menu reopens for All records", noop, proc (f: FrameInfo): bool =
      if openMenu(f): return f.hasMark("plot.menu.reverse")
      false)
    step("All records keeps an always rule", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 1: return true
      if openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule.all") and wait mod 6 == 3:
        f.click(f.markOf("plot.menu.reverse.rule.all").centre)
      false)
    step("the all-records rule is the receiver's", noop, proc (f: FrameInfo): bool =
      let r = f.core.project.doc.traceRules[0]
      let k = f.keysAt(hovered - f.core.sessions[0].base)
      doAssert r.always and r.kind == rkReversed and r.on, "the all-records rule was not kept"
      doAssert r.component == int(k.component) and r.station.line == k.rcvLine and
        r.station.point == k.rcvPoint, "not this receiver's"
      true)
    step("both rows are ticked as designed", noop, proc (f: FrameInfo): bool =
      if not openMenu(f) or wait < 6: return false
      doAssert f.hasMark("plot.menu.reverse.tick"), "the row is not ticked by the rule"
      true)
    step("the submenu ticks All records only", noop, proc (f: FrameInfo): bool =
      if not openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule.all") or wait < 14:
        return false
      doAssert f.hasMark("plot.menu.reverse.rule.all.tick"), "All records is not ticked"
      doAssert not f.hasMark("plot.menu.reverse.rule.tick"), "From this record on is ticked"
      doAssert not f.hasMark("plot.menu.reverse.rule.remove"), "a rule starts here"
      f.shot "allrecords.png"
      true)
    step("All records again takes it away", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 0: return true
      if wait mod 6 == 3: f.click(f.markOf("plot.menu.reverse.rule.all").centre)
      false)

    proc undoRules(f: FrameInfo) =
      f.apply Command(kind: ckTraceRulesAction, rulesAction: traUndo,
        rulesRevision: f.core.rulesRevision)
    proc redoRules(f: FrameInfo) =
      f.apply Command(kind: ckTraceRulesAction, rulesAction: traRedo,
        rulesRevision: f.core.rulesRevision)
    step("Undo rules restores the All records rule", undoRules, proc (f: FrameInfo): bool =
      f.core.traceRules.len == 1 and f.core.traceRules[0].always)
    step("Redo rules removes the All records rule again", redoRules, proc (f: FrameInfo): bool =
      f.core.traceRules.len == 0)

    step("the typed position's dialog opens", noop, proc (f: FrameInfo): bool =
      if f.hasMark("stamove.from"): return true
      if openMenu(f) and openSub(f, "plot.menu.stamove", "plot.menu.stamove.dialog") and
          wait mod 6 == 3:
        f.click(f.markOf("plot.menu.stamove.dialog").centre)
      false)
    step("the dialog of a shot's trace says its time", noop, proc (f: FrameInfo): bool =
      doAssert f.hasMark("stamove.from.item:From this trace's time on"), "not the trace's time"
      true)
    step("the move holds from this trace's time on",
      proc (f: FrameInfo) = f.click(f.markOf("stamove.from").centre), proc (f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 1: return true
      if f.hasMark("stamove.move") and wait mod 12 == 8:
        f.click(f.markOf("stamove.move").centre)
      false)
    step("the move starts at the shot", noop, proc (f: FrameInfo): bool =
      let m = f.core.project.doc.stationMoves[0]
      let k = f.keysAt(hovered - f.core.sessions[0].base)
      doAssert m.fromTime == some(k.shotTime), "the move is not from the shot: " & $m.fromTime
      true)

    # A continuous record, read with its map: each trace's time is its own start.
    let continuous = fx.dir / "continuous.sgd"
    writeClockRecording(continuous, [clockStart(0), clockStart(1), clockStart(2)])
    proc openContinuous(f: FrameInfo) =
      publishVendors(clockRegistry(fx.dir / "maps"))
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: continuous)
    step("a continuous record is shown", openContinuous, proc (f: FrameInfo): bool =
      let at = f.core.shownFile(f.core.findPanel(MainPanel))
      at >= 0 and f.core.sessions[at].path == continuous and f.hasMark("plot.data") and
        wait > 20)
    step("its menu opens", noop, proc (f: FrameInfo): bool = openMenu(f))
    step("its words name the trace", noop, proc (f: FrameInfo): bool =
      if not openSub(f, "plot.menu.reverse", "plot.menu.reverse.rule") or wait < 14:
        return false
      doAssert f.hasMark("plot.menu.reverse.rule.item:From this trace on"),
        "the trace's own start is not offered from this trace on"
      doAssert f.hasMark("status.shot time.caption:start"), "the trace's start is captioned shot"
      f.shot "ownstart-menu.png"
      true)
    step("its typed position's dialog opens", noop, proc (f: FrameInfo): bool =
      if f.hasMark("stamove.from"): return true
      if openMenu(f) and openSub(f, "plot.menu.stamove", "plot.menu.stamove.dialog") and
          wait mod 6 == 3:
        f.click(f.markOf("plot.menu.stamove.dialog").centre)
      false)
    step("the dialog names the trace", noop, proc (f: FrameInfo): bool =
      doAssert f.hasMark("stamove.from.item:From this trace on"),
        "the dialog does not say from this trace on"
      true)

    var at = 0
    var started = false
    var failed = ""
    var o = opts
    o.onFrame = proc (f: FrameInfo) =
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
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen"
          for e in f.core.log: echo "  log: ", e.text
          discard f.savePng(getTempDir() / "tguitracerulemenu-failed.png")
          f.stop()
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
