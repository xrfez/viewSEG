## The Trace rules window, headless, driven by real clicks: Project > Trace rules... opens it,
## it lists the project's two rules (a reversal for all records, a kill from a record on)
## with the count above, a click on Remove takes the row's rule away (the same command the
## trace menu's "Remove this rule" sends), the list follows a rule made elsewhere (a
## command) without reopening, and with none it says so. There is no undo for a trace rule,
## so none is tested. Uses `samples/land/shots.sgy`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves rules-1.png (two rules) and rules-2.png (none).
##
## Seen to fail: with Remove sending nothing, "Remove did not take the rule away"; with the
## window keyed on the rule count alone, "the list did not follow a rule made elsewhere"; with
## the empty line not drawn, "the empty list is not said".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os]
import parseSEG
import viewSEG/core/[geometry, state, tracerules]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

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
    step("Project > Trace rules... opens the window", noop, proc (f: FrameInfo): bool =
      if f.hasMark("rules"): return true
      if f.hasMark("menu.Trace rules..."):
        if wait mod 8 == 3: f.click(f.markOf("menu.Trace rules...").centre)
      elif wait mod 8 == 3: f.click(f.markOf("menu.Project").centre)
      false)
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
          discard f.savePng(getTempDir() / "tguiruleslist-failed.png")
          f.stop()
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
