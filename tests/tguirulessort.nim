## The Trace rules window's sort in the running frontend, headless.
##
## A click on the Applies header reaches the book (Applies upwards), a second click
## turns it down, and the rows follow. Opening a project (the file shown again in it)
## does not write a rules sort into the project's layout: the table is put back on its
## default, and that push is not a click.
##
## A tick stays on its rule through a sort (it is kept by the rule's key, not by its row).
##
## Taking every rule away (the table is not begun) with ImGui's memory-compact timer at 0, then
## making rules again, does not write a sort: book none stays none and the layout (the default
## project's `layout.nif`) gains no rules order; a kept Applies sort stays Applies. A header click
## after that compaction is still posted.
##
## Seen to fail: with the press never posted, "a header click did not reach the book:
## (column: station, descending: false)"; with every spec taken for a click, "a sort was
## chosen before any click"; with the tick cleared by a sort, "a sort cleared the tick";
## with an unfocused header press left to change the sort, "an unfocused click on Applies
## changed the rows".
## Without the View click check, two polls each sent a press and release. With one flag
## shared across openings, the second run could not open Trace rules.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import support/viewmenu
import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import parseSEG
import viewSEG/core/[geometry, project, state, tracerules]
import viewSEG/core/app/defaultproject
import viewSEG/ui/imgui/app
import viewSEG/view/[ruleslist, theme]
import utils/[fixtures, waiting]

proc layoutIn(config: string): string =
  ## The window layout of a run whose settings folder is `config`: its default project's.
  config / DefaultProjectName / ProjectLayoutName

const Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"

type
  Step = object
    name: string
    act: proc (f: FrameInfo)        ## run once, when the step starts
    done: proc (f: FrameInfo): bool ## asked every frame after, `waited` frames in

var
  waited = 0 ## the frames since the step started
  at: Vec2

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc order(f: FrameInfo): RulesOrder =
  f.core.windows.rules.order.get(RulesOrder(column: rucStation))

proc ruleOf(f: FrameInfo; kind: RuleKind; always: bool): Command =
  let k = f.core.sessions[0].file.index.keys[0]
  Command(kind: ckTraceRule, ruleLine: k.rcvLine, rulePoint: k.rcvPoint,
    ruleIndex: int(k.rcvIndex), ruleComponent: int(k.component), ruleKind: kind,
    ruleOn: true, ruleAlways: always, ruleFrom: if always: 0.0 else: k.time)

proc makeTwo(f: FrameInfo) =
  f.apply f.ruleOf(rkReversed, true)
  f.apply f.ruleOf(rkKilled, false)

proc makeSplit(f: FrameInfo) =
  ## Line 1 from a time, line 2 for all records: Station puts 1/1 first, Applies puts 2/1 first.
  f.apply Command(kind: ckTraceRule, ruleLine: 1, rulePoint: 1, ruleComponent: 1,
    ruleKind: rkReversed, ruleOn: true, ruleAlways: false, ruleFrom: 1.0)
  f.apply Command(kind: ckTraceRule, ruleLine: 2, rulePoint: 1, ruleComponent: 1,
    ruleKind: rkKilled, ruleOn: true, ruleAlways: true)

proc forgetAll(f: FrameInfo) =
  for r in f.core.traceRules: f.apply forgetCommand(r)

proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool): Step =
  Step(name: name, act: act, done: done)

proc noop(f: FrameInfo) = discard

proc showLand(f: FrameInfo) =
  f.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)

proc clickHeader(f: FrameInfo; mark: string) =
  ## A press and release on `mark` over frames 1 to 5 of the step.
  if waited == 1:
    at = f.markOf(mark).centre
    f.moveMouse(at)
  if waited == 3: f.pressMouse(at, true)
  if waited == 5: f.pressMouse(at, false)

proc click(f: FrameInfo; mark: string) =
  let c = f.markOf(mark).centre
  f.moveMouse(c)
  f.pressMouse(c, true)
  f.pressMouse(c, false)

proc openWindow(): Step =
  var opening = ViewOpening()
  result = step("View > Grids > Trace rules opens the window", noop,
    proc (f: FrameInfo): bool =
    result = f.hasMark("rules")
    if not result and waited mod 8 == 3:
      let item = f.viewItem(opening, "Grids", "menu.window.rules")
      if item.size.x > 0: f.click("menu.window.rules"))

type ViewFrame = ref object
  presses: seq[bool]

func markOf(f: ViewFrame; name: string): Rect =
  result = if name == "menu.View": Rect(size: vec2(40, 20)) else: Rect()

proc moveMouse(f: ViewFrame; at: Vec2) = discard

proc pressMouse(f: ViewFrame; at: Vec2; down: bool) =
  f.presses.add down

proc fileShown(): Step =
  ## The file is shown, and the project the run is in has read its rules (an edit waits).
  step("the file is shown", noop, proc (f: FrameInfo): bool =
    f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data") and
      not f.core.listSync.opening)

proc play(dir: string; steps: seq[Step]): string =
  ## Runs `steps` in one program (its settings in `dir`); "" when all were done, else why not.
  createDir(dir / "config")
  var n = 0
  var started = false
  var failed = ""
  var since = getMonoTime()
  var o = RunOptions(openPaths: @[Land], windowSize: (1600, 1000), theme: forceDark,
    persist: true, configDir: some(dir / "config"), indexCacheDir: some(dir / "cache"),
    userThemeDir: some(dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
  o.onFrame = proc (f: FrameInfo) =
    if n >= steps.len or failed.len > 0:
      f.stop()
      return
    if f.index == 0: f.keepInMainWindow
    if not started:
      steps[n].act(f)
      started = true
      waited = 0
      since = getMonoTime()
    else:
      inc waited
      if steps[n].done(f):
        inc n
        started = false
      elif overdue(waited, 800, since):
        failed = steps[n].name & " did not happen"
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  if failed.len == 0 and n < steps.len: failed = "stopped at " & steps[n].name
  failed

proc main*() =
  block viewClicks:
    let f = ViewFrame()
    for n in 1..2:
      var opening = ViewOpening()
      discard f.viewItem(opening, "Grids", "menu.window.rules")
      discard f.viewItem(opening, "Grids", "menu.window.rules")
      doAssert f.presses.len == 2 * n, "expected one View press/release pair per opening"
      doAssert f.presses[^2] and not f.presses[^1], "View did not press then release"

  withFixtures fx:
    block click:
      # a real header click reaches the book; a second turns it down
      var failed = play(fx.dir / "click", @[
        fileShown(),
        step("two rules are made", makeTwo,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        openWindow(),
        step("the table is drawn, no sort chosen yet", noop, proc (f: FrameInfo): bool =
        if waited < 6 or not f.hasMark("rules.header Applies"): return false
        doAssert f.core.windows.rules.order.isNone, "a sort was chosen before any click"
        true),
        step("a click on Applies", noop, proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.order == RulesOrder(column: rucApplies),
          "a header click did not reach the book: " & $f.order
        true),
        step("a second click turns it down", noop, proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.order == RulesOrder(column: rucApplies, descending: true),
          "a second header click did not reach the book: " & $f.order
        f.flush()
        true)])
      doAssert failed.len == 0, failed
      let text = squeezed(readFile(layoutIn(fx.dir / "click" / "config")))
      doAssert "(rules(orderappliesdown))" in text, text
      echo "tguirulessort: a click reaches the book"

    block ticks:
      # a tick follows its rule through a sort: the reversal (all records) is ticked on top,
      # the sort turns it to the bottom, and Remove selected takes that one away
      var failed = play(fx.dir / "ticks", @[
        fileShown(),
        step("two rules are made", makeTwo,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        openWindow(),
        step("the first row is ticked", noop, proc (f: FrameInfo): bool =
        if waited < 8 or not f.hasMark("rules.tick 0"): return false
        if waited mod 6 == 3 and not f.hasMark("rules.selected 1"): f.click("rules.tick 0")
        f.hasMark("rules.selected 1")),
        step("a click on Applies", noop, proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        waited > 12 and f.order == RulesOrder(column: rucApplies)),
        step("a second click turns it down, the tick stays", noop, proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.order == RulesOrder(column: rucApplies, descending: true), $f.order
        doAssert f.hasMark("rules.selected 1"), "a sort cleared the tick"
        true),
        step("Remove selected takes the ticked rule, not the top row", noop,
          proc (f: FrameInfo): bool =
        if waited mod 6 == 3 and f.core.traceRules.len == 2: f.click("rules.removeSelected")
        if f.core.traceRules.len == 1:
          doAssert f.core.traceRules[0].kind == rkKilled,
            "Remove selected took the rule now on top, not the ticked one"
          return true
        false)])
      doAssert failed.len == 0, failed
      echo "tguirulessort: a tick follows its rule through a sort"

    block openProject:
      let field = fx.dir / "field"
      let job = fx.dir / "Job"
      createDir(field)
      proc newProject(f: FrameInfo) =
        f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      let failed = play(fx.dir / "openproj", @[
        fileShown(),
        step("two rules are made", makeTwo,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        openWindow(),
        step("a click on Applies", noop, proc (f: FrameInfo): bool =
        if not f.hasMark("rules.header Applies"): return false
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.order == RulesOrder(column: rucApplies),
          "a header click did not reach the book: " & $f.order
        true),
        # the start's project (the default) is being opened: a project made meanwhile is refused
        step("the default project is open", noop, proc (f: FrameInfo): bool = f.core.inProject),
        step("a project opens", newProject,
          proc (f: FrameInfo): bool =
        f.core.project.dir == job and f.core.projectOpening.len == 0 and
            not f.core.listSync.opening),
        # the change closed the file (D368): shown again in the project
        step("the file is shown in the project", showLand, proc (f: FrameInfo): bool =
        f.core.sessions.len > 0 and f.core.panels[f.core.findPanel(MainPanel)].laidOut),
        step("the project's rules are made", makeTwo,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        step("the table has drawn with the project's book", noop,
          proc (f: FrameInfo): bool =
        if waited < 10 or not f.hasMark("rules.header Applies"): return false
        doAssert f.core.windows.rules.order.isNone,
          "opening a project wrote a rules sort: " & $f.order
        f.flush()
        true)])
      doAssert failed.len == 0, failed
      let layout = job / ProjectLayoutName
      doAssert fileExists(layout), "the project wrote no layout"
      doAssert "(rules" notin squeezed(readFile(layout)),
        "the project's layout gained a rules sort: " & readFile(layout)
      echo "tguirulessort: opening a project does not keep the table's default as a sort"

    block compaction:
      var noneLayout = ""
      proc compacted(name: string; then: proc (f: FrameInfo)): seq[Step] =
        ## Every rule away (the table is not begun), the compact timer at 0, the rules back.
        @[step(name & ": no rules", forgetAll,
            proc (f: FrameInfo): bool =
          f.core.traceRules.len == 0 and not f.hasMark("rules.header Applies")),
          step(name & ": compacting", noop, proc (f: FrameInfo): bool =
          igGetIO_Nil().ConfigMemoryCompactTimer = 0
          waited > 3),
          step(name & ": rules back", makeTwo, proc (f: FrameInfo): bool =
          if waited > 6 and f.hasMark("rules.header Applies"):
            igGetIO_Nil().ConfigMemoryCompactTimer = 60
            then(f)
            return true)]
      var steps = @[fileShown(),
        step("two rules are made", makeTwo,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        openWindow(),
        step("the table is drawn", noop, proc (f: FrameInfo): bool =
        waited > 6 and f.hasMark("rules.header Applies"))]
      steps.add compacted("none", proc (f: FrameInfo) =
        doAssert f.core.windows.rules.order.isNone, "book none became " & $f.order.column
        f.flush()
        let path = layoutIn(fx.dir / "compact" / "config")
        noneLayout = if fileExists(path): squeezed(readFile(path)) else: "")
      steps.add step("a click on Applies after the compaction", noop,
        proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.order == RulesOrder(column: rucApplies),
          "a header click after compaction was not posted: " & $f.order
        true)
      steps.add compacted("kept", proc (f: FrameInfo) =
        doAssert f.order == RulesOrder(column: rucApplies),
          "compaction replaced a kept sort with " & $f.order.column)
      let failed = play(fx.dir / "compact", steps)
      doAssert failed.len == 0, failed
      doAssert "(rules" notin noneLayout, "layout gained a rules order: " & noneLayout
      echo "tguirulessort: compaction does not write a sort; a click after it does"

    block unfocused:
      let failed = play(fx.dir / "unfocused", @[
        fileShown(),
        step("two rules at different stations", makeSplit,
          proc (f: FrameInfo): bool = f.core.traceRules.len == 2),
        openWindow(),
        step("Station order, nothing saved", noop, proc (f: FrameInfo): bool =
        if waited < 6 or not f.hasMark("rules.row 0 1/1"): return false
        doAssert f.core.windows.rules.order.isNone, "a sort was saved before the click"
        doAssert not f.hasMark("rules.row 0 2/1")
        true),
        step("the window loses focus", noop, proc (f: FrameInfo): bool =
        if waited == 3:
          let away = vec2(1500, 800)
          f.moveMouse(away)
          f.pressMouse(away, true)
          f.pressMouse(away, false)
        waited > 8 and not f.hasMark("rules.focused")),
        step("an unfocused click on Applies only focuses", noop, proc (f: FrameInfo): bool =
        f.clickHeader("rules.header Applies")
        if waited <= 12: return false
        doAssert f.hasMark("rules.row 0 1/1"), "an unfocused click on Applies changed the rows"
        doAssert f.core.windows.rules.order.isNone,
          "an unfocused click on Applies saved a sort: " & $f.order
        f.flush()
        true)])
      doAssert failed.len == 0, failed
      let text = squeezed(readFile(layoutIn(fx.dir / "unfocused" / "config")))
      doAssert "(rules" notin text, "an unfocused click wrote a rules sort: " & text
      echo "tguirulessort: an unfocused header click only focuses"

when isMainModule:
  main()
