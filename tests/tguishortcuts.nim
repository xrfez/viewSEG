## Help > Keyboard shortcuts in the running frontend, headless, driven by
## real key events: F1 opens the window with the filter focused, typing
## "zoom" leaves only rows about zoom, and Escape closes it. A picture of
## the open list is written to .scratch/shortcuts.png.
## Undo and Redo target the focused history, including when the file is absent or waiting.
## With the rule shortcuts missing, "Ctrl+Z without a file changed the wrong number of
## rules".
## Without the file shortcut's Rules exclusion, "Ctrl+Y with both histories changed the
## file's history". Without the direction counts, an empty rule history action was sent.
## Without the focus check, "Ctrl+Z with Trace rules visible and unfocused changed trace
## rules".
##
## Seen to fail: with F1 left out of the menu's action table, "F1 did not
## open the list"; with the filter not applied to the rows, "zoom left Open
## file in the list"; with Escape not closing the window, "Escape did not
## close the list".
##
## Needs a display: run under the test runner, or
## `xvfb-run -a -s "-screen 0 1920x1080x24"`.

import support/viewmenu
import std/[assertions, json, math, monotimes, options, os, strutils]
import viewSEG/core/[edits, geometry, shotlog, state, tracerules]
from viewSEG/remote/tools import stateReport
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]
from utils/steps import holdStep, inStep, installSteps, releaseStep

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

  FileHistory = object
    undoText, redoText: string
    revision: int

const repo = currentSourcePath().parentDir.parentDir

var wait = 0
var since = getMonoTime()

proc drive(steps: seq[Step]; opts: RunOptions) =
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
      (wait, since) = (0, getMonoTime())
    else:
      inc wait
      if wait >= 2 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 300, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        discard f.savePng(repo / ".scratch" / "shortcuts-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
var sequence: seq[Step]
proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
  sequence.add Step(name: name, act: act, done: done)
proc noop(f: FrameInfo) = discard

proc shortcutOptions(f: FrameInfo): JsonNode =
  let reply = parseJson(f.core.stateReport(f.frontend, """{"parts":["shortcutsOptions"]}"""))
  result = parseJson(reply["content"][0]["text"].getStr)["shortcutsOptions"]["options"]

proc shortcutList() =
  sequence.setLen 0

  let tmp = getTempDir() / ("viewseg-shortcuts-" & $getCurrentProcessId())
  createDir(tmp)
  createDir(repo / ".scratch")
  var before: JsonNode = nil

  step("the window is up", noop, proc (f: FrameInfo): bool =
    f.markOf("menu.Help").size.x > 0 and f.markOf("shortcuts").size.x == 0)
  step("F1 opens the list", proc (f: FrameInfo) =
    before = f.shortcutOptions()
    f.pressKey(skF1, true)
    f.pressKey(skF1, false), proc (f: FrameInfo): bool =
    let open = f.markOf("shortcuts").size.x > 40 and f.markOf("shortcuts.filter").size.x > 0 and
      f.markOf("shortcuts.row menu.maOpenFile").size.x > 0
    if open:
      doAssert f.shortcutOptions() == before, "opening the list changed its controls"
      discard f.savePng(repo / ".scratch" / "shortcuts.png")
    open)
  step("zoom filters the list", proc (f: FrameInfo) =
    f.typeText("zoom"), proc (f: FrameInfo): bool =
    f.markOf("shortcuts.row plot.zoomKeys").size.x > 0 and
      f.markOf("shortcuts.row menu.maOpenFile").size.x == 0)
  step("Escape closes the list", proc (f: FrameInfo) =
    doAssert f.shortcutOptions() == before, "typing a filter changed the named read"
    f.pressKey(skEscape, true)
    f.pressKey(skEscape, false), proc (f: FrameInfo): bool =
    result = f.markOf("shortcuts").size.x == 0
    if result:
      doAssert f.shortcutOptions() == before, "closing the list changed its controls")

  drive(sequence, RunOptions(theme: forceDark, windowSize: (1400, 900),
    assetDirs: some(@[repo / "assets"]), userThemeDir: some(tmp / "themes"),
    configDir: some(tmp), logDir: some(tmp / "logs"), indexCacheDir: some(tmp / "cache"),
    persist: false))
  removeDir(tmp)


func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; name: string; button = 1) =
  let r = f.markOf(name)
  doAssert r.size.x > 0, "missing " & name
  f.moveMouse(r.centre)
  f.pressMouse(r.centre, true, button)
  f.pressMouse(r.centre, false, button)

proc chord(f: FrameInfo; key: SimKey; mods: set[SimMod] = {}) =
  const modKeys: array[SimMod, SimKey] = [skCtrl, skShift, skAlt]
  for m in mods: f.pressKey(modKeys[m], true, mods)
  f.pressKey(key, true, mods)
  f.pressKey(key, false, mods)
  for m in mods: f.pressKey(modKeys[m], false)

func rule(point: int): Command =
  Command(kind: ckTraceRule, ruleLine: 1, rulePoint: float64(point), ruleComponent: 1,
    ruleKind: rkKilled, ruleOn: true, ruleAlways: true)

proc historyKeys() =
  const Phase = "reading its first and last bytes"
  sequence.setLen 0
  installSteps()
  withFixtures fx:
    let path = fx.dir / "shots.sgy"
    copyFile(repo / "samples" / "land" / "shots.sgy", path)
    for dir in ["cache", "config", "logs"]: createDir(fx.dir / dir)
    proc marked(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0
    proc fileHistory(f: FrameInfo): FileHistory =
      let e = f.core.editsOf(f.core.findPanel(MainPanel))
      result = FileHistory(undoText: e.undoText, redoText: e.redoText, revision: e.revision)
    proc menuClick(submenu, item: string) =
      step(submenu & " opens", noop, proc (f: FrameInfo): bool =
        f.viewItem(submenu, item).size.x > 0)
      step(item & " is clicked", proc (f: FrameInfo) = f.click(item),
        proc (f: FrameInfo): bool = not f.marked(item))
    proc openRules() =
      menuClick("Grids", "menu.window.rules")
      step("Trace rules has focus", noop,
        proc (f: FrameInfo): bool = f.marked("rules.focused"))

    proc ruleKey(name: string; key: SimKey; mods: set[SimMod]; delta, count: int) =
      var before: FileHistory
      var revision: int
      step(name, proc (f: FrameInfo) =
        doAssert f.marked("rules.focused"), name & " started without rules focus"
        before = f.fileHistory
        revision = f.core.rulesRevision
        f.chord(key, mods),
        proc (f: FrameInfo): bool =
          doAssert f.fileHistory == before, name & " changed the file's history"
          if wait < 8: return false
          doAssert f.core.rulesRevision == revision + delta and
            f.core.traceRules.len == count, name & " changed the wrong number of rules"
          for e in f.core.log:
            doAssert "no trace-rule edit to" notin e.text, name & " sent an empty history action"
          true)

    step("rule history without a file", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool = f.marked("menu.Project") and not f.core.listSync.opening)
    step("one rule without a file", proc (f: FrameInfo) = f.apply(rule(1)),
      proc (f: FrameInfo): bool = f.core.sessions.len == 0 and f.core.rulesUndoable == 1)
    openRules()
    ruleKey("Ctrl+Z without a file", skZ, {smCtrl}, 1, 0)
    ruleKey("Ctrl+Shift+Z without a file", skZ, {smCtrl, smShift}, 1, 1)
    menuClick("Grids", "menu.window.rules")
    proc showWaiting(f: FrameInfo) =
      holdStep(Phase)
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    step("a new file is waiting", showWaiting,
      proc (f: FrameInfo): bool =
      inStep(Phase).len > 0 and f.core.shownFile(f.core.findPanel(MainPanel)) >= 0 and
        f.core.editsChecking(path))
    openRules()
    ruleKey("Ctrl+Z while the file's history waits", skZ, {smCtrl}, 1, 0)
    ruleKey("Ctrl+Y while the file's history waits", skY, {smCtrl}, 1, 1)
    ruleKey("Ctrl+Z while the file still waits", skZ, {smCtrl}, 1, 0)
    step("the file finishes checking", proc (f: FrameInfo) = releaseStep(Phase),
      proc (f: FrameInfo): bool = not f.core.editsChecking(path))
    proc seedFileHistory(f: FrameInfo) =
      for trace in 0..1:
        f.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[trace], on: true)
      f.apply Command(kind: ckUndoEdit, panel: MainPanel)
    step("both file directions and rule redo are available", seedFileHistory,
      proc (f: FrameInfo): bool =
      f.fileHistory.undoText.len > 0 and f.fileHistory.redoText.len > 0 and
        f.core.rulesRedoable == 1)
    ruleKey("Ctrl+Y with both histories", skY, {smCtrl}, 1, 1)
    ruleKey("Ctrl+Y with empty rule redo", skY, {smCtrl}, 0, 1)
    ruleKey("Ctrl+Shift+Z with empty rule redo", skZ, {smCtrl, smShift}, 0, 1)
    ruleKey("Ctrl+Z with both histories", skZ, {smCtrl}, 1, 0)
    ruleKey("Ctrl+Z with empty rule undo", skZ, {smCtrl}, 0, 0)
    ruleKey("Ctrl+Shift+Z with both histories", skZ, {smCtrl, smShift}, 1, 1)

    step("open the shortcut filter", proc (f: FrameInfo) = f.chord(skF1),
      proc (f: FrameInfo): bool = f.typing and f.marked("shortcuts.filter"))
    step("type in the filter", proc (f: FrameInfo) = f.typeText("z"),
      proc (f: FrameInfo): bool = not f.marked("shortcuts.row menu.maOpenFile"))
    var beforeTyping: FileHistory
    var beforeTypingRules: int
    step("Ctrl+Z undoes text only", proc (f: FrameInfo) =
      beforeTyping = f.fileHistory
      beforeTypingRules = f.core.rulesRevision
      f.chord(skZ, {smCtrl}), proc (f: FrameInfo): bool =
        doAssert f.fileHistory == beforeTyping and f.core.rulesRevision == beforeTypingRules,
          "Ctrl+Z while typing changed a history"
        f.marked("shortcuts.row menu.maOpenFile"))
    step("Ctrl+Y while typing uses the text field", proc (f: FrameInfo) = f.chord(skY, {smCtrl}),
      proc (f: FrameInfo): bool =
      doAssert f.fileHistory == beforeTyping and f.core.rulesRevision == beforeTypingRules,
        "Ctrl+Y while typing changed a history"
      not f.marked("shortcuts.row menu.maOpenFile"))
    step("Ctrl+Shift+Z while typing leaves both histories alone", proc (f: FrameInfo) =
      f.chord(skZ, {smCtrl, smShift}), proc (f: FrameInfo): bool =
        doAssert f.fileHistory == beforeTyping and f.core.rulesRevision == beforeTypingRules,
          "Ctrl+Shift+Z while typing changed a history"
        wait >= 8)
    step("close the shortcut filter", proc (f: FrameInfo) = f.chord(skEscape),
      proc (f: FrameInfo): bool = not f.marked("shortcuts.filter"))
    proc fileUndo(name, item: string; key = false) =
      var revision, rulesRevision: int
      step(name, proc (f: FrameInfo) =
        revision = f.fileHistory.revision
        rulesRevision = f.core.rulesRevision
        if key: f.chord(skZ, {smCtrl})
        else: f.click(item),
        proc (f: FrameInfo): bool =
          doAssert f.core.rulesRevision == rulesRevision, name & " changed trace rules"
          if wait < 8: return false
          doAssert f.fileHistory.revision == revision + 1, name & " did not undo one file edit"
          true)
    step("focus Files with Trace rules still shown",
      proc (f: FrameInfo) = f.click("files"),
      proc (f: FrameInfo): bool = f.marked("rules") and not f.marked("rules.focused"))
    fileUndo("Ctrl+Z with Trace rules visible and unfocused", "", key = true)
    step("redo that file edit outside Trace rules", proc (f: FrameInfo) = f.chord(skY, {smCtrl}),
      proc (f: FrameInfo): bool = f.fileHistory.undoText.len > 0)
    menuClick("Grids", "menu.window.rules")
    step("Ctrl+Y with Trace rules hidden redoes the file edit", proc (f: FrameInfo) =
      doAssert awRules in f.hiddenWindows
      f.chord(skY, {smCtrl}), proc (f: FrameInfo): bool =
        doAssert f.core.rulesRevision == beforeTypingRules, "hidden rules took Ctrl+Y"
        f.fileHistory.redoText.len == 0)

    fileUndo("toolbar Undo", "tool.Undo")
    step("open Edit for Undo", proc (f: FrameInfo) = f.click("menu.Edit"),
      proc (f: FrameInfo): bool = f.marked("menu.Undo"))
    fileUndo("Edit menu Undo", "menu.Undo")
    menuClick("Windows", "menu.window.plot")
    step("the Seismic plot is visible", noop,
      proc (f: FrameInfo): bool = f.marked("plot.data"))
    step("redo a file edit before changing a rule from the plot",
      proc (f: FrameInfo) = f.chord(skZ, {smCtrl, smShift}),
      proc (f: FrameInfo): bool = f.fileHistory.undoText.len > 0)

    proc openPlotMenu(f: FrameInfo): bool =
      if f.marked("plot.menu.reverse"): return true
      if wait mod 8 == 3 and f.marked("plot.data"): f.click("plot.data", 3)
      result = false
    step("make the newest rule from the plot menu", noop, proc (f: FrameInfo): bool =
      if f.core.traceRules.len == 2: return not f.marked("plot.menu.reverse")
      if not openPlotMenu(f): return false
      if f.marked("plot.menu.reverse.rule.all"):
        if wait mod 6 == 3: f.click("plot.menu.reverse.rule.all")
      elif wait mod 8 == 3:
        f.moveMouse(f.markOf("plot.menu.reverse").centre)
      false)
    fileUndo("Ctrl+Z after a plot-menu rule edit", "", key = true)
    step("redo a file edit before testing the plot's Undo",
      proc (f: FrameInfo) = f.chord(skY, {smCtrl}),
      proc (f: FrameInfo): bool = f.fileHistory.undoText.len > 0)
    step("reopen the plot menu", noop, openPlotMenu)
    fileUndo("plot menu Undo", "plot.menu.undo")

    proc importShots(f: FrameInfo) =
      let sample = repo / "samples" / "land" / "shotlog.csv"
      f.apply Command(kind: ckImportShotLog, logPath: sample, logAnswer: some(siaKeep))
    step("import the Shot log", importShots, proc (f: FrameInfo): bool =
      let v = f.core.shotTableView
      v != nil and v.view.rows.len == 6)
    step("show the Shot log controls", proc (f: FrameInfo) =
      f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
        "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output,rules\n"),
      proc (f: FrameInfo): bool =
        f.marked("shotlog.allowbox"))
    step("allow Shot log editing", proc (f: FrameInfo) = f.click("shotlog.allowbox"),
      proc (f: FrameInfo): bool = f.markNames("shotlog.allowon").len > 0)
    proc plantShotEdit(f: FrameInfo) =
      let col = f.core.shotTableMap.roles.find(crShotPoint)
      doAssert col >= 0
      f.apply Command(kind: ckEditShotCell, logRow: 0, logCol: col, logCell: "4242")
    proc shotPoint(f: FrameInfo): float64 = f.core.shotTableView.view.rows[0].shotPoint
    step("plant a shot edit and repopulate file undo", proc (f: FrameInfo) =
      plantShotEdit(f)
      f.apply(Command(kind: ckRedoEdit, panel: MainPanel)),
        proc (f: FrameInfo): bool = f.shotPoint == 4242 and f.fileHistory.undoText.len > 0)
    var beforeShot: FileHistory
    var beforeShotRules: int
    proc shotKey(name: string; key: SimKey; mods: set[SimMod]; point: float64) =
      step(name, proc (f: FrameInfo) =
        beforeShot = f.fileHistory
        beforeShotRules = f.core.rulesRevision
        f.chord(key, mods),
        proc (f: FrameInfo): bool =
          doAssert f.fileHistory == beforeShot and f.core.rulesRevision == beforeShotRules,
            name & " changed another history"
          if wait < 8: return false
          doAssert f.shotPoint == point, name & " did not change the shot cell"
          true)
    shotKey("Shot log Ctrl+Z", skZ, {smCtrl}, 101)
    shotKey("Shot log Ctrl+Y", skY, {smCtrl}, 4242)
    shotKey("Shot log Ctrl+Z again", skZ, {smCtrl}, 101)
    shotKey("Shot log Ctrl+Shift+Z", skZ, {smCtrl, smShift}, 4242)

    drive(sequence, RunOptions(theme: forceDark, windowSize: (1600, 1000),
      assetDirs: some(@[repo / "assets"]), userThemeDir: some(fx.dir / "themes"),
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), persist: true))

proc main*() =
  shortcutList()
  historyKeys()

when isMainModule:
  main()
