## The menu bar and the station submenu in the running frontend, headless.
## Compare the labels passed to the drawing calls with the tree in drawing order.
## Drawing "Load saved layout" with the same "menu.Load" mark failed at Window.
## Without submenu label marks, File lacked "Open recent".
## Removing Open recent from the fixed submenus left a drawn submenu undeclared.
## Removing the header position label mark failed at the station submenu.
## A click on Window > Draw less often when idle flips the setting, saves it and closes
## the menu; with the click's result dropped in `uicontent`, "idle clicked" failed.
## The new File tree with the old menu failed because Output was followed by Quit.
## With the previous View layout the bar still showed Analysis and Reports.
## Drawing a closed Windows, Grids or Analysis submenu failed at EndMenu.
## Enabling plots without a file let a Spectrogram click close the menu.
## Dropping the Compare action left its window closed.
## With either View click or submenu hover omitted the plot row never appeared.
## With either Survey or Shot log drawn while its submenu was closed, ImGui
## stopped with "Calling EndMenu() in wrong window!".
## Omitting either settings cross-reference failed at the corresponding tooltip.
##
## Always appending .csv failed with "an explicit NIF extension gained .csv".
## Without a save picker the suggested file name was missing. Without the no-file
## check, Export hit an invalid session index. Sending Import to the export
## picker left the listed kill unapplied.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, monotimes, options, os, strutils]
from std/algorithm import sorted
import support/[menutree, viewmenu]
import viewSEG/core/[analysis, edits, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

func label(name, prefix: string): string {.inline.} =
  # An icon, when present, is separated from the text by two spaces.
  name.substr(prefix.len).split("  ", 1)[^1]

proc labels(f: FrameInfo; prefix: string): seq[string] =
  result = @[]
  for name in f.markNames(prefix):
    result.add label(name, prefix)

proc main*() =
  withFixtures fx:
    let path = fx.surveySegy()
    let sps = fx.surveySps()
    let config = fx.dir / "config"
    let imported = fx.dir / "import.csv"
    let exported = fx.dir / "export"
    let exportedNif = fx.dir / "export.nif"
    var exports = 0
    writeFile(imported, "trace,edit\n2,kill\n")
    createDir(config)
    let opts = RunOptions(openPaths: @[path], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    var at = 0
    proc checkLabels(f: FrameInfo; prefix: string; expected: seq[string]): bool =
      let got = f.labels(prefix)
      result = got.len > 0
      if result:
        doAssert got == expected, steps[at].name & " shows " & $got & ", expected " & $expected

    var bar: seq[string] = @[]
    for (title, _) in Menus:
      bar.add title
    step("the bar", proc (f: FrameInfo) = f.keepInMainWindow(), proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.checkLabels("menu-title.", bar))

    proc closeMenu(name, prefix: string) =
      # Click the bottom edge, outside the menus, to close all levels at once.
      step(name & " closed", proc (f: FrameInfo) =
        f.click(vec2(10, float32(f.windowSize[1] - 5))),
        proc (f: FrameInfo): bool = f.markNames(prefix).len == 0)

    proc menuSteps(menu: string; items: seq[string]) =
      var declared: seq[string] = @[]
      for (parent, title, _) in Submenus:
        if parent == menu: declared.add title
      for (parent, title) in VariableSubmenus:
        if parent == menu: declared.add title
      step(menu, proc (f: FrameInfo) =
        f.click(f.markOf("menu." & menu).centre), proc (f: FrameInfo): bool =
        result = f.checkLabels("menu-label.", items)
        var drawn = f.labels("menu-submenu.")
        # Theme draws its own submenu outside markedMenu.
        for name in f.markNames("menu.Theme"):
          drawn.add label(name, "menu.")
        doAssert drawn.sorted == declared.sorted,
          menu & " submenus " & $drawn & ", declared " & $declared)

    proc submenuSteps(parent, title: string; items: seq[string]) =
      step(parent & " > " & title, proc (f: FrameInfo) =
        for name in f.markNames("menu-label."):
          if label(name, "menu-label.") == title:
            f.moveMouse(f.markOf(name).centre),
        proc (f: FrameInfo): bool = f.checkLabels("menu-child.", items))

    for (menu, items) in Menus:
      menuSteps(menu, items)
      for (parent, title, children) in Submenus:
        if parent == menu:
          submenuSteps(parent, title, children)
          closeMenu(menu, "menu-label.")
          menuSteps(menu, items)
      closeMenu(menu, "menu-label.")

    menuSteps("Project", Menus[1][1])
    proc settingsTip(item, other: string) =
      let mark = "menu." & item
      step(item & " tip", proc (f: FrameInfo) = f.moveMouse(f.markOf(mark).centre),
        proc (f: FrameInfo): bool =
        let tips = f.markNames(mark & ".tip:")
        result = tips.len > 0
        if result:
          doAssert other in tips[0], item & " tip does not name " & other)
    settingsTip("Project settings...", "Program settings")
    settingsTip("Program settings...", "Project settings")
    closeMenu("Project", "menu-label.")

    # SEG-Y supplies the coordinates. The survey supplies the receiver station IDs.
    step("receiver stations", proc (f: FrameInfo) =
      f.apply(Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: @[
        JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)], joinUnits: JoinUnits(survey: suMetres))),
      proc (f: FrameInfo): bool = f.core.joins.len == 1)
    step("station row", proc (f: FrameInfo) = f.click(f.markOf("plot.data").centre, 3),
      proc (f: FrameInfo): bool = f.markOf("plot.menu.stamove").size.x > 0)
    step("station submenu", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("plot.menu.stamove").centre), proc (f: FrameInfo): bool =
      f.markOf("plot.menu.stamove.header").size.x > 0 and f.checkLabels("station-label.", StationMenu))
    closeMenu("plot menu", "station-label.")

    proc transfer(title: string; done: proc (f: FrameInfo): bool) =
      let mark = "menu." & title
      step(title & " is ready", proc (f: FrameInfo) =
        f.click(f.markOf("menu.Edit").centre), proc (f: FrameInfo): bool =
        f.core.checkingWords(path).len == 0 and mark in f.markNames("menu."))
      step(title & " runs", proc (f: FrameInfo) = f.click(f.markOf(mark).centre), done)
    transfer("Import trace edits...", proc (f: FrameInfo): bool =
      f.core.editsOf(f.core.findPanel(MainPanel)).has(teKilled, 1))
    transfer("Export trace edits...", proc (f: FrameInfo): bool =
      fileExists(exported & ".csv"))
    transfer("Export trace edits...", proc (f: FrameInfo): bool =
      doAssert not fileExists(exportedNif & ".csv"), "an explicit NIF extension gained .csv"
      fileExists(exportedNif))
    const IdleItem = "Draw less often when idle"
    step("idle item", proc (f: FrameInfo) =
      doAssert f.core.settings.idleDraw, "idle drawing starts off"
      f.click(f.markOf("menu.Window").centre), proc (f: FrameInfo): bool =
      IdleItem in f.labels("menu-label."))
    step("idle clicked", proc (f: FrameInfo) =
      f.click(f.markOf("menu." & IdleItem).centre), proc (f: FrameInfo): bool =
      result = not f.core.settings.idleDraw and f.markNames("menu-label.").len == 0)
    step("the file closes", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClose, file: f.core.sessions[0].id)), proc (f: FrameInfo): bool =
      f.core.shownFile(f.core.findPanel(MainPanel)) < 0)
    transfer("Export trace edits...", proc (f: FrameInfo): bool =
      result = false
      for entry in f.core.log:
        if entry.text == "No file is shown in Seismic.": return true)

    let plot = "menu.newplot." & $avSpectrogram
    step("Spectrogram without a file", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      f.viewItem("Analysis", plot).size.x > 0)
    step("plots are disabled", proc (f: FrameInfo) =
      f.click(f.markOf(plot).centre), proc (f: FrameInfo): bool =
      doAssert f.markOf(plot).size.x > 0, "a disabled plot closed the menu"
      true)
    step("Compare two traces still opens", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Compare two traces").centre), proc (f: FrameInfo): bool =
      doAssert f.core.compareOpen, "Compare two traces did not open"
      true)

    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 300, since):
          failed = steps[at].name & " timed out, idleDraw " &
            $f.core.settings.idleDraw
          f.stop()
    var o = opts
    o.dialogs = proc (kind: DialogKind; location: string): seq[string] =
      case kind
      of dkImportEdits:
        doAssert location == path.parentDir & DirSep, "the import picker did not start by the file"
        result = @[imported]
      of dkExportEdits:
        inc exports
        let suggested = path.parentDir / (path.splitFile.name & "-edits.csv")
        doAssert location == suggested, "the export picker did not suggest " & suggested
        result = @[if exports == 1: exported else: exportedNif]
      else: doAssert false, "unexpected file dialog: " & $kind
    o.onFrame = onFrame
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert exports == 2, "a picker opened with no file shown"
    doAssert ",killed," & path.extractFilename in readFile(exported & ".csv")
    doAssert "(killed \"2\")" in readFile(exportedNif)
    let saved = readFile(config / SettingsFileName)
    doAssert "(idleDraw false" in saved, saved

when isMainModule:
  main()
