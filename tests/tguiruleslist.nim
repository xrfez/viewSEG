## The Trace rules window, headless, driven by real clicks: Project > Trace rules... opens it,
## it lists the project's two rules (a reversal for all records, a kill from a record on)
## with the count above, a click on Remove takes the row's rule away (the same command the
## trace menu's "Remove this rule" sends), the list follows a rule made elsewhere (a
## command) without reopening, and with none it says so. Ticks and the group buttons: a first
## click on an unfocused window only focuses it, Remove selected is one history step, and one
## Undo rules above the emptied table restores every rule; Set off clears the ticks.
##
## The window marks a failed write of the trace rules, empty or not, while another
## connection holds the records database's write lock, and not a failed write of the
## station moves alone; a project whose file has no id is marked as keeping its rules for
## this session only, empty or not. Uses `samples/land/shots.sgy`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves rules-1.png (two rules), rules-2.png (none) and
## rules-moves.png (one station move).
##
## The window lists the project's station moves under the rules, with a Remove per row that
## takes the move away; it says none when there is none, marks a failed write of the moves
## (not of the rules) and, for a project with no id, that they hold for this session only.
##
## Seen to fail: with Remove sending nothing, "Remove did not take the rule away"; with the
## window keyed on the rule count alone, "the list did not follow a rule made elsewhere"; with
## the empty line not drawn, "the empty list is not said". With the window reading the failure
## of either list, "a failed moves write marked the rules"; with the not-kept line left out of
## the filled or the empty list, "the filled list marks the failed write" or "the empty list
## marks the failed write" did not happen; with the notice always "", "the empty list of an
## id-less project says session only" did not happen.
##
## The ticks: with the focus gate left off a tick, "the first click on an unfocused window
## ticked"; with Remove selected sending one command per ticked row, "Remove selected is one
## group edit" timed out. With the description left off the rule step, "Undo names the
## agent's change" failed. With the hide reset left out, "a hidden window kept its tick".
## With the history buttons left enabled at a count of 0, "a zero-count Undo rules was not
## ignored".
##
## The moves: with the moves table's Remove sending nothing, "Remove takes the move away did
## not happen"; with the moves' not-kept mark left out, "the failed moves write is not said";
## with their session-only mark left out, "the moves of an id-less project say session only
## did not happen".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, state, stationmoves, tracerules]
import viewSEG/core/app/listsync
import viewSEG/core/records/storethread
import viewSEG/core/store/db
import viewSEG/ui/imgui/app
import utils/[fixtures, listprojects, waiting]

const Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"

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
    let idless = fx.dir / "idless"
    makeIdless(idless, fx.dir / "maker")
    storeBusyMs = 300 # (a locked database answers soon)
    defer: storeBusyMs = 30_000
    var other: Database
    let opts = RunOptions(openPaths: @[Land], windowSize: (1600, 1000), theme: forceDark,
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    template keysAt(f: FrameInfo; t: int): untyped = f.core.sessions[0].file.index.keys[t]
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        doAssert f.savePng(shots / name), name & " was not written"
    proc ruleOf(f: FrameInfo; kind: RuleKind; always: bool): Command =
      let k = f.keysAt(0)
      Command(kind: ckTraceRule, ruleLine: k.rcvLine, rulePoint: k.rcvPoint,
        ruleIndex: int(k.rcvIndex), ruleComponent: int(k.component), ruleKind: kind,
        ruleOn: true, ruleAlways: always, ruleFrom: if always: 0.0 else: k.time)

    step("the file is shown", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data") and
        not f.core.listSync.opening) # (the run's project has read its rules: an edit waits)
    proc makeTwo(f: FrameInfo) =
      f.apply f.ruleOf(rkReversed, true)
      f.apply f.ruleOf(rkKilled, false)
    proc makeOne(f: FrameInfo) =
      f.apply f.ruleOf(rkExcluded, true)
    step("two rules are made", makeTwo,
      proc (f: FrameInfo): bool = f.core.project.doc.traceRules.len == 2)
    proc openWindow() =
      step("Project > Trace rules... opens the window", noop, proc (f: FrameInfo): bool =
        if f.hasMark("rules"): return true
        if f.hasMark("menu.Trace rules..."):
          if wait mod 8 == 3: f.click(f.markOf("menu.Trace rules...").centre)
        elif wait mod 8 == 3: f.click(f.markOf("menu.Project").centre)
        false)
    openWindow()
    step("it lists both rules", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.count 2") or wait < 8: return false
      doAssert f.hasMark("rules.remove 0") and f.hasMark("rules.remove 1")
      doAssert not f.hasMark("rules.remove 2") and not f.hasMark("rules.empty")
      f.shot "rules-1.png"
      true)
    step("Remove takes the first row's rule away", noop, proc (f: FrameInfo): bool =
      let rules = f.core.project.doc.traceRules
      if rules.len == 1:
        doAssert rules[0].kind == rkKilled and not rules[0].always,
          "Remove took the wrong rule away"
        return true
      if wait mod 6 == 3: f.click(f.markOf("rules.remove 0").centre)
      false)
    step("the list says one rule", noop, proc (f: FrameInfo): bool =
      f.hasMark("rules.count 1") and not f.hasMark("rules.remove 1"))
    step("a rule made elsewhere shows", makeOne,
      proc (f: FrameInfo): bool = f.hasMark("rules.count 2"))
    step("Remove takes the rest away", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 0: return true
      if wait mod 6 == 3: f.click(f.markOf("rules.remove 0").centre)
      false)
    step("the empty list is said", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.empty") or wait < 8: return false
      doAssert not f.hasMark("rules.remove 0")
      f.shot "rules-2.png"
      doAssert not f.hasMark("rules.unkept") and not f.hasMark("rules.session")
      true)

    # The ticks and the group buttons. One var holds the history depth before a group edit.
    var depth = 0
    proc makeThree(f: FrameInfo) =
      makeTwo(f)
      makeOne(f)
    step("three rules are made for the ticks", makeThree,
      proc (f: FrameInfo): bool = f.hasMark("rules.count 3") and f.hasMark("rules.selected 0"))
    step("a first click on an unfocused window only focuses it", noop,
      proc (f: FrameInfo): bool =
      if wait == 3:
        f.click(vec2(1500, 800)) # (the focus leaves the rules: a click in the main window)
      if wait == 7: f.moveMouse(f.markOf("rules.tick 0").centre)
      if wait == 8: f.click(f.markOf("rules.tick 0").centre)
      if wait == 11:
        doAssert f.hasMark("rules.selected 0"), "the first click on an unfocused window ticked"
      if wait == 13: f.moveMouse(f.markOf("rules.tick 0").centre)
      if wait == 14: f.click(f.markOf("rules.tick 0").centre)
      wait > 16 and f.hasMark("rules.selected 1"))
    step("ticks on the other rows", noop, proc (f: FrameInfo): bool =
      if wait == 3: f.click(f.markOf("rules.tick 1").centre)
      if wait == 7: f.click(f.markOf("rules.tick 2").centre)
      if wait > 10 and f.hasMark("rules.selected 3"):
        f.shot "rules-ticks.png"
        return true
      false)
    step("Remove selected is one group edit", noop, proc (f: FrameInfo): bool =
      if wait == 3: depth = f.core.rulesUndoable
      if wait == 5: f.click(f.markOf("rules.removeSelected").centre)
      if f.core.traceRules.len == 0 and wait > 7:
        doAssert f.core.rulesUndoable == depth + 1, "Remove selected made " &
          $(f.core.rulesUndoable - depth) & " history steps, not one"
        return f.hasMark("rules.empty") and f.hasMark("rules.selected 0")
      false)
    step("one Undo rules above the empty table restores every row", noop,
      proc (f: FrameInfo): bool =
      if wait == 3:
        doAssert f.hasMark("rules.undo " & $f.core.rulesUndoable), "the Undo count is not shown"
        f.click(f.markOf("rules.undo " & $f.core.rulesUndoable).centre)
      if wait > 7 and f.core.traceRules.len == 3:
        doAssert f.hasMark("rules.redo 1"), "the Redo count is not shown"
        return f.hasMark("rules.count 3")
      false)
    step("Set off switches the ticked rule off, and the ticks go", noop,
      proc (f: FrameInfo): bool =
      if wait == 3: f.click(f.markOf("rules.tick 0").centre)
      if wait == 7: f.click(f.markOf("rules.setOff").centre)
      if wait > 9:
        var off = 0
        for r in f.core.traceRules:
          if not r.on: inc off
        if off == 1:
          return f.hasMark("rules.selected 0") # (the revision changed)
      false)
    step("the rules are cleared for the moves below", noop, proc (f: FrameInfo): bool =
      if f.core.traceRules.len == 0: return f.hasMark("rules.empty")
      if wait mod 6 == 3: f.click(f.markOf("rules.remove 0").centre)
      false)

    step("no move is said under the rules", noop, proc (f: FrameInfo): bool =
      f.hasMark("rules.moves") and f.hasMark("rules.moves.empty") and
        not f.hasMark("rules.moves.remove 0"))
    proc makeMove(f: FrameInfo) =
      f.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveX: 50, moveY: 2,
        moveNote: "a note")
    step("a move is made and listed under the rules", makeMove, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.moves.count 1") or wait < 8: return false
      doAssert f.hasMark("rules.move 0 5/1") and f.hasMark("rules.moves.remove 0")
      doAssert not f.hasMark("rules.moves.empty")
      f.shot "rules-moves.png"
      true)
    step("Remove takes the move away", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.stationMoves.len == 0: return f.hasMark("rules.moves.empty")
      if wait mod 6 == 3: f.click(f.markOf("rules.moves.remove 0").centre)
      false)

    proc failMove(f: FrameInfo) =
      other = lockWrites(f.core.recordsFile)
      f.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveX: 50, moveY: 2)
    step("a moves write fails", failMove, proc (f: FrameInfo): bool =
      if f.core.listSync.unkept(lpMoves).len == 0 or wait < 8: return false
      doAssert f.hasMark("rules.empty")
      doAssert not f.hasMark("rules.unkept"), "a failed moves write marked the rules"
      doAssert f.hasMark("rules.moves.unkept"), "the failed moves write is not said"
      true)
    step("the filled list marks the failed write", makeOne, proc (f: FrameInfo): bool =
      f.hasMark("rules.count 1") and f.hasMark("rules.unkept"))
    step("the empty list marks the failed write", noop, proc (f: FrameInfo): bool =
      if f.core.project.doc.traceRules.len == 0:
        return f.hasMark("rules.empty") and f.hasMark("rules.unkept")
      if wait mod 6 == 3: f.click(f.markOf("rules.remove 0").centre)
      false)

    proc openIdless(f: FrameInfo) =
      unlockWrites(other)
      f.apply Command(kind: ckOpenProject, projectPath: idless)
    step("the id-less project is open", openIdless, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == idless and not f.core.listSync.opening)
    openWindow()
    var sinceLog = 0
    step("a zero-count Undo and Redo are ignored", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.undo 0") or not f.hasMark("rules.redo 0"): return false
      if wait == 4:
        sinceLog = f.core.log.nextSerial
        f.click(f.markOf("rules.empty").centre)
      if wait == 8: f.click(f.markOf("rules.undo 0").centre)
      if wait == 12: f.click(f.markOf("rules.redo 0").centre)
      if wait <= 16: return false
      for e in f.core.log.since(sinceLog):
        doAssert "no trace-rule edit to undo" notin e.text, "a zero-count Undo rules was not ignored"
        doAssert "no trace-rule edit to redo" notin e.text, "a zero-count Redo rules was not ignored"
      f.core.rulesUndoable == 0 and f.core.rulesRedoable == 0)
    step("the empty list of an id-less project says session only", noop,
      proc (f: FrameInfo): bool = f.hasMark("rules.empty") and f.hasMark("rules.session"))
    step("the moves of an id-less project say session only", noop,
      proc (f: FrameInfo): bool = f.hasMark("rules.moves.session"))
    proc makeFixed(f: FrameInfo) =
      f.apply Command(kind: ckTraceRule, ruleLine: 5, rulePoint: 1, ruleComponent: 2,
        ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
    step("the filled list of an id-less project says session only", makeFixed,
      proc (f: FrameInfo): bool = f.hasMark("rules.count 1") and f.hasMark("rules.session"))
    proc makeGroup(f: FrameInfo) =
      f.apply Command(kind: ckTraceRule, ruleLine: 6, rulePoint: 1, ruleComponent: 2,
        ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
      f.apply Command(kind: ckTraceRule, ruleLine: 7, rulePoint: 1, ruleComponent: 2,
        ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
    step("three rules are listed for the named undo", makeGroup, proc (f: FrameInfo): bool =
      f.hasMark("rules.count 3") and f.hasMark("rules.selected 0"))
    step("the three rules are ticked", noop, proc (f: FrameInfo): bool =
      if wait mod 6 == 3 and not f.hasMark("rules.selected 3"):
        let n = if f.hasMark("rules.selected 0"): 0
                elif f.hasMark("rules.selected 1"): 1 else: 2
        f.click(f.markOf("rules.tick " & $n).centre)
      wait > 8 and f.hasMark("rules.selected 3"))
    step("Remove selected is what Undo names", noop, proc (f: FrameInfo): bool =
      if f.core.traceRules.len == 0 and wait > 7:
        return f.hasMark("rules.undo.said Remove 3 rules") and
          f.hasMark("rules.undo.label Undo rules: Remove 3 rules (" &
            $f.core.rulesUndoable & ")")
      if wait mod 6 == 3 and f.hasMark("rules.removeSelected"):
        f.click(f.markOf("rules.removeSelected").centre)
      false)
    proc agentKill(f: FrameInfo) =
      f.apply Command(kind: ckTraceRule, origin: coAgent, ruleLine: 9, rulePoint: 1,
        ruleComponent: 2, ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
    step("Undo names the agent's change", agentKill, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.undo.said agent: kill 9/1"): return false
      let named = "Undo rules: agent: kill 9/1 (" & $f.core.rulesUndoable & ")"
      doAssert f.hasMark("rules.undo.label " & named), "Undo names the agent's change"
      f.shot "rules-undo.png"
      true)
    step("a rule is ticked before the window hides", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.tick 0"): return false
      if wait mod 6 == 3 and not f.hasMark("rules.selected 1"):
        f.click(f.markOf("rules.tick 0").centre)
      f.hasMark("rules.selected 1"))
    var hid = false
    step("View hides the ticked window", noop, proc (f: FrameInfo): bool =
      if awRules in f.hiddenWindows and not f.hasMark("rules"): return true
      let item = f.markOf("menu.window.rules")
      if item.size.x > 0 and not hid:
        f.click(item.centre)
        hid = true
      elif wait mod 8 == 1 and f.hasMark("menu.View"):
        f.click(f.markOf("menu.View").centre)
      false)
    openWindow()
    step("a hidden window comes back with no tick", noop, proc (f: FrameInfo): bool =
      if not f.hasMark("rules.tick 0") or wait < 6: return false
      doAssert f.hasMark("rules.selected 0"), "a hidden window kept its tick"
      doAssert awRules notin f.hiddenWindows
      true)
    step("the first click after a hide only focuses", noop, proc (f: FrameInfo): bool =
      if wait == 3: f.click(vec2(200, 400))
      if wait == 8: f.click(f.markOf("rules.tick 0").centre)
      if wait == 12:
        doAssert f.hasMark("rules.selected 0"), "the first click after a hide ticked"
      if wait == 16: f.click(f.markOf("rules.tick 0").centre)
      wait > 20 and f.hasMark("rules.selected 1"))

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
          discard f.savePng(getTempDir() / "tguiruleslist-failed.png")
          f.stop()
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
