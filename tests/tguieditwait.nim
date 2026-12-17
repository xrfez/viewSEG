## The edit controls while a newly shown file is still being checked, in the running frontend,
## headless, driven by real clicks and keys: the check is held by the job hook (`utils/steps`),
## so it runs for as long as the steps need. Meanwhile Undo and Redo on the toolbar and in the
## Edit menu, the plot menu's Kill, and the keys Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z and K are off: the
## toolbar button's tooltip says why, a click or key sends no command, and no "its edits wait"
## warning reaches Messages. Once the check ends the same Kill (plot menu) works and Undo, on
## the toolbar, takes it back, with no click needed to bring the controls back. With
## `VIEWSEG_SCREENSHOTS=<dir>` the toolbar with its tooltip (editwait-toolbar.png) and the Edit
## menu open (editwait-menu.png) are saved while the check runs.
##
## Seen to fail: with the shortcut loop of `drawMainMenu` not skipping the edit keys while the
## file waits, "a command that was ignored was sent: 2".
## With either trace edits menu item enabled during the check, "a trace edits picker opened".
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[edits, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, steps, waiting]

const Phase = "reading its first and last bytes"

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

proc chord(f: FrameInfo; key: SimKey; mods: set[SimMod] = {}) =
  ## `key` pressed and released with `mods` held, the modifiers first.
  const modKeys: array[SimMod, SimKey] = [skCtrl, skShift, skAlt]
  for m in mods: f.pressKey(modKeys[m], true, mods)
  f.pressKey(key, true, mods)
  f.pressKey(key, false, mods)
  for m in mods: f.pressKey(modKeys[m], false)

proc hasMark(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0

proc ignored(f: FrameInfo): int =
  ## How many commands the program refused because the file's edits wait.
  for e in f.core.log:
    if "its edits wait" in e.text: inc result

proc main*() =
  installSteps()
  withFixtures fx:
    let path = fx.surveySegy()
    for dir in ["cache", "config", "logs"]: createDir(fx.dir / dir)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var under = -1
    var tipFrames = 0
    var picked: seq[DialogKind]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc editsReady(f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      result = i >= 0 and not f.core.editsChecking(f.core.sessions[i].path)
    proc edits(f: FrameInfo): FileEdits = f.core.editsOf(f.core.findPanel(MainPanel))
    proc openPlotMenu(f: FrameInfo): bool =
      if f.hasMark("plot.menu.kill"): return true
      if wait mod 12 == 2: f.click(f.markOf("plot.data").centre, 3)
      false
    proc closeMenus(f: FrameInfo): bool =
      if wait mod 6 == 0:
        f.moveMouse(vec2(2, 2))
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
      not f.hasMark("plot.menu.kill") and not f.hasMark("menu.Undo")

    step("the check runs", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.hasMark("plot.data") and
        inStep(Phase).len >= 1 and not f.editsReady)
    step("the toolbar says why", proc (f: FrameInfo) = f.moveMouse(f.markOf("tool.Undo").centre),
      proc (f: FrameInfo): bool =
      if wait mod 4 == 1: f.moveMouse(f.markOf("tool.Undo").centre)
      let tips = f.markNames("tool.Undo tip")
      if tips.len > 0:
        doAssert "Its edits can be changed when that is done." in tips[0] and
          "is being checked" in tips[0], "the toolbar does not say why: " & $tips
        inc tipFrames
      result = tipFrames > 4 # the tooltip stays up: the picture shows it
      if result and shots.len > 0: doAssert f.savePng(shots / "editwait-toolbar.png"))
    step("toolbar clicks", proc (f: FrameInfo) =
      f.click(f.markOf("tool.Undo").centre)
      f.click(f.markOf("tool.Redo").centre), proc (f: FrameInfo): bool = wait > 4)
    step("keys", proc (f: FrameInfo) =
      f.moveMouse(vec2(2, 2))
      f.chord(skZ, {smCtrl})
      f.chord(skZ, {smCtrl, smShift})
      f.chord(skY, {smCtrl}), proc (f: FrameInfo): bool = wait > 4)
    proc editItem(item: string) =
      ## The Edit menu opened and `item` clicked, with the file's edits waiting.
      step("the Edit menu opens for " & item, proc (f: FrameInfo) =
        f.click(f.markOf("menu.Edit").centre), proc (f: FrameInfo): bool =
        result = f.hasMark(item) and wait > 4
        if result and shots.len > 0 and item == "menu.Undo":
          doAssert f.savePng(shots / "editwait-menu.png"))
      step(item & " is clicked", proc (f: FrameInfo) = f.click(f.markOf(item).centre), closeMenus)
    for item in ["menu.Undo", "menu.Redo", "menu.Import trace edits...",
        "menu.Export trace edits...", "menu.Clear all edits for this file"]:
      editItem(item)
    step("the plot menu opens", noop, proc (f: FrameInfo): bool =
      if not openPlotMenu(f): return false
      under = f.core.selection.hover
      under >= 0)
    step("the plot menu's Kill", proc (f: FrameInfo) = f.click(f.markOf("plot.menu.kill").centre),
      proc (f: FrameInfo): bool = wait > 4)
    step("the plot menu closes", noop, closeMenus)
    step("the key K", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("plot.data").centre), proc (f: FrameInfo): bool =
      if wait == 6: f.chord(skK)
      wait > 12)
    step("nothing was sent, nothing ignored", noop, proc (f: FrameInfo): bool =
      doAssert f.ignored == 0, "a command that was ignored was sent: " & $f.ignored
      doAssert f.edits.isEmpty and f.edits.undoText.len == 0, "an edit was made while it waits"
      true)
    step("the check ends", proc (f: FrameInfo) = releaseStep(Phase), editsReady)
    step("the plot menu opens again", noop, proc (f: FrameInfo): bool =
      if not openPlotMenu(f): return false
      under = f.core.selection.hover
      under >= 0)
    step("Kill works", proc (f: FrameInfo) = f.click(f.markOf("plot.menu.kill").centre),
      proc (f: FrameInfo): bool = teKilled in f.core.traceFileEdits(under))
    step("the plot menu closes again", noop, closeMenus)
    step("Undo works", proc (f: FrameInfo) = f.click(f.markOf("tool.Undo").centre),
      proc (f: FrameInfo): bool = f.edits.undoText.len == 0 and f.edits.redoText.len > 0)
    step("no warning came", noop, proc (f: FrameInfo): bool =
      doAssert f.ignored == 0, "a command that was ignored was sent: " & $f.ignored
      true)

    var at = 0
    var started = false
    var failed = ""
    var o = RunOptions(openPaths: @[path], windowSize: (1400, 900), theme: forceDark,
      persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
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
        elif overdue(wait, 300, since):
          failed = steps[at].name & " did not happen"
          for e in f.core.log: echo "  log: ", e.text
          f.stop()
    o.dialogs = proc (kind: DialogKind; location: string): seq[string] =
      picked.add(kind)
      result = @[]
    holdStep(Phase)
    let code = run(o)
    releaseStep(Phase)
    doAssert picked.len == 0, "a trace edits picker opened while the file was checked: " & $picked
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
