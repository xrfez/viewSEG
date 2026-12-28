## Hiding the None mark only on an empty archive fails the second project check.
## The Reference archive window as a selectable list, headless, on samples/ only: a click on
## a row selects that one row, the buttons above the table act on it and do nothing with no
## row selected, a double click views, the mark in the first column is the reference in use,
## the arrow keys move the selection, and one project archive table fills the window.
## Five references are made in the default project, then three in a second project.
## Screenshots go under .scratch.
##
## Seen to fail: with the rows' selectable drawn without the selection, "a click did not
## select the second row"; with the table's height fixed (as it was), "the table did not grow
## with the window". With the Main header and Copy to project still present, the checks
## for "the Main archive header is visible" and "Copy to project is visible" fail.
## With the second project's sweep generation skipped, "three sweeps are stored
## in the second project did not happen".
## With the archive always placed 40 pixels in, Reset and opening it again after
## Bring all left a full-size archive outside the work area.
## Reading the size without a window on first open caused a nil access.
## Without the first height limit the archive lost its lower margin in a short window.
## Without selecting the main viewport a detached archive reopened in its own window.
## Without the fit at open (refarchive.nim, `fitNextWindowIntoMain`) the detached archive
## reopened from the toolbar stayed at 1220,180, 1250 by 850, outside the main window; without
## its `fitOnOpen` condition the archive snapped back every frame and the move outside did not
## happen. With the archive's own place at every open (the code before), a reopen at 480,380
## went to 120,187.
## Without raising the kept size to the new font minimum before fitting it, reopening a
## 600 by 400 archive at 480,380 leaves it beyond the right edge after the font grows.

import support/viewmenu
import std/[algorithm, assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, references, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

const root = currentSourcePath().parentDir.parentDir
const shots = root / ".scratch"

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; q: Vec2; button = 1) =
  f.moveMouse(q)
  f.pressMouse(q, true, button)
  f.pressMouse(q, false, button)

proc main*() =
  withFixtures fx:
    let path = root / "samples" / "land" / "shots.sgy"
    doAssert fileExists(path), path
    let config = fx.dir / "config"
    createDir(config)
    let themes = fx.dir / "themes"
    createDir(themes)
    writeFile(themes / "large-text.toml", "mode = \"dark\"\n[fonts]\nsize = 30\n")
    createDir(shots)
    let chirps = [("Chirp B", 8.0, 40.0), ("Chirp A", 10.0, 80.0), ("Chirp D", 6.0, 60.0),
      ("Chirp C", 12.0, 90.0)]
    let pilot = PilotRule(name: "Chirp E pilot", aux: false, trace: 1, startMs: 0, spanMs: 200)
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var before: Rect ## a table's rectangle before the window was given more height
    var windowBefore: Rect

    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc noop(f: FrameInfo) = discard

    proc clickMark(f: FrameInfo; mark: string): bool =
      let r = f.markOf(mark)
      if r.size.x > 0 and wait mod 6 == 3:
        f.click(r.centre)
        true
      else: false

    proc tap(f: FrameInfo; mark: string) =
      ## One click on `mark`, once per step, as a person's: the pointer arrives first.
      let q = f.markOf(mark).centre
      case wait
      of 2: f.moveMouse(q)
      of 4: f.pressMouse(q, true)
      of 5: f.pressMouse(q, false)
      else: discard

    proc byName(f: FrameInfo; n: int): ReferenceEntry =
      ## The nth entry in the table's order (by name).
      var es = f.core.references.entries
      es.sort(proc (a, b: ReferenceEntry): int = cmp(a.name.toLowerAscii, b.name.toLowerAscii))
      es[n]

    proc selectedAt(f: FrameInfo; row: int): bool =
      let names = f.markNames("references.selected")
      names.len == 1 and abs(f.markOf("references.selected").pos.y -
        f.markOf("references.row." & $row).pos.y) < 1

    step("the file opens", noop, proc (f: FrameInfo): bool =
      f.core.referencesLoaded and f.markOf("plot.data").size.x > 0)

    step("five references are stored", proc (f: FrameInfo) =
      for (n, f1, f2) in chirps:
        f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(name: n,
          law: rlLinear, f1Hz: f1, f2Hz: f2, durationMs: 200, dtMs: 2, amplitude: 1)))
      f.apply(Command(kind: ckPilotReference, refFromRecord: pilot)), proc (f: FrameInfo): bool =
      f.core.references.entries.len == 5)

    step("a short main window", proc (f: FrameInfo) =
      f.resizeWindow(1600, 510), proc (f: FrameInfo): bool = wait > 5)
    viewStep("Reference archive", "Grids", "menu.Reference archive...", proc (f: FrameInfo): bool =
      f.markOf("references.row.4").size.x > 0 and wait > 6)
    step("the archive fits at first open", proc (f: FrameInfo) =
      let archive = f.windowPlace("refs")
      doAssert not archive.apart and archive.rect.size.y <= igGetMainViewport().WorkSize.y - 80,
        "the first archive is too tall: " & $archive.rect
      f.resizeWindow(1600, 1000), proc (f: FrameInfo): bool = wait > 5)

    step("no row is selected, and the buttons do nothing", noop, proc (f: FrameInfo): bool =
      doAssert f.markNames("references.selected").len == 0, "a row was selected at the start"
      for a in ["use", "view", "rename", "delete", "compareA", "compareB"]:
        doAssert f.markOf("references.act." & a).size.x > 0, "no button " & a
      if wait == 3:
        for a in ["use", "view", "delete", "rename"]:
          f.click(f.markOf("references.act." & a).centre)
      if wait > 14:
        doAssert f.markOf("references.confirm").size.x == 0, "Delete asked with no row selected"
        doAssert f.markOf("references.rename").size.x == 0, "Rename started with no row selected"
        doAssert f.core.chosenReference.len == 0 and f.core.refViews.len == 0,
          "a button acted with no row selected"
        result = true)

    step("a click selects that row, and one row at a time", noop, proc (f: FrameInfo): bool =
      # one click only: two within a double-click time would view the row
      f.tap("references.row.1")
      f.selectedAt(1) and wait > 8)

    step("another row's click moves the selection", noop, proc (f: FrameInfo): bool =
      f.tap("references.row.2")
      result = f.selectedAt(2) and wait > 8
      if result:
        doAssert f.core.refViews.len == 0, "a single click viewed a row"
        # the highlight is the whole row: as tall as the row's cells, as wide as the table,
        # and the Use mark and the text are centred in it
        let band = f.markOf("references.selected")
        let table = f.markOf("references.table")
        for column in ["length", "date"]:
          let cell = f.markOf("references." & column & " column.2")
          doAssert abs(band.pos.y - cell.pos.y) <= 1 and abs(band.size.y - cell.size.y) <= 1,
            "the highlight is not the row: " & $band & " against " & $cell
        doAssert band.pos.x <= table.pos.x + 2 and
          band.pos.x + band.size.x >= table.pos.x + table.size.x - f.scale * 20,
          "the highlight does not span the table: " & $band & " in " & $table
        let mark = f.markOf("references.use.2")
        doAssert mark.size.x > 0 and abs(mark.size.x - mark.size.y) <= 1 and
          abs(mark.pos.y + mark.size.y / 2 - (band.pos.y + band.size.y / 2)) <= 1,
          "the Use mark is not centred in the row: " & $mark & " in " & $band
        let text = f.markOf("references.length.2")
        doAssert abs(text.pos.y + text.size.y / 2 - (band.pos.y + band.size.y / 2)) <= 1,
          "the text is not centred in the row")

    step("Use puts the selected row in use", noop, proc (f: FrameInfo): bool =
      if f.core.chosenReference.len == 0: discard f.clickMark("references.act.use")
      doAssert f.core.chosenReference.len == 0 or f.core.chosenReference == f.byName(2).id,
        "Use chose another row than the selected one"
      f.core.chosenReference.len > 0)

    step("the mark of another row chooses it, None chooses none", noop,
        proc (f: FrameInfo): bool =
      if f.core.chosenReference == f.byName(2).id: discard f.clickMark("references.use.0")
      result = f.core.chosenReference == f.byName(0).id
      if result: doAssert f.selectedAt(2), "the mark moved the selection"
      )

    step("None", noop, proc (f: FrameInfo): bool =
      if f.core.chosenReference.len > 0: discard f.clickMark("references.none")
      f.core.chosenReference.len == 0)

    step("the Down key moves the selection", proc (f: FrameInfo) =
      f.pressKey(skDown, true), proc (f: FrameInfo): bool =
      if wait == 2: f.pressKey(skDown, false)
      result = wait > 4 and f.selectedAt(3))

    step("a double click views the row", noop, proc (f: FrameInfo): bool =
      if f.core.refViews.len == 0:
        let q = f.markOf("references.row.0").centre
        case wait mod 12
        of 2: f.moveMouse(q)
        of 4: f.pressMouse(q, true)
        of 5: f.pressMouse(q, false)
        of 6: f.pressMouse(q, true)
        of 7: f.pressMouse(q, false)
        else: discard
      else:
        result = f.core.refViews[0].name == f.byName(0).name
        if result: f.apply Command(kind: ckCloseRefView, refWindow: f.core.refViews[0].id))

    step("Rename edits the name in the row", noop, proc (f: FrameInfo): bool =
      if f.markOf("references.rename").size.x == 0: discard f.clickMark("references.act.rename")
      f.markOf("references.rename").size.x > 0)

    step("Escape leaves the name as it was", proc (f: FrameInfo) =
      f.pressKey(skEscape, true), proc (f: FrameInfo): bool =
      if wait == 2: f.pressKey(skEscape, false)
      result = wait > 4 and f.markOf("references.rename").size.x == 0)

    step("the selection is shown, and the use mark of the chosen row", noop,
        proc (f: FrameInfo): bool =
      f.apply Command(kind: ckSelectReference, refId: f.byName(4).id)
      result = wait > 4
      if result:
        discard f.savePng(shots / "reference-archive-list.png"))

    step("the window grows, and the table with it", proc (f: FrameInfo) =
      before = f.markOf("references.table")
      windowBefore = f.markOf("references")
      igSetWindowSize_Str(f.windowName("refs").cstring, ImVec2_c(x: windowBefore.size.x,
        y: windowBefore.size.y + 120), ImGui_Cond_Always.cint), proc (f: FrameInfo): bool =
      result = wait > 6 and f.markOf("references").size.y > windowBefore.size.y + 100
      if result:
        let grown = f.markOf("references.table").size.y - before.size.y
        doAssert abs(grown - 120) <= 2, "the table did not grow with the window: " & $grown)

    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", noop, proc (f: FrameInfo): bool = f.core.inProject)
    step("the second project opens", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "job", dataFolders: @[])),
        proc (f: FrameInfo): bool =
      f.core.project.dir == fx.dir / "job" and f.core.referencesLoaded)

    step("the empty archive still offers None", noop, proc (f: FrameInfo): bool =
      f.markOf("references.none").size.x > 0 and f.markOf("references.row.0").size.x == 0)

    proc storeProjectSweeps(f: FrameInfo) =
      for i in 0..2:
        let (n, f1, f2) = chirps[i]
        f.apply(Command(kind: ckGenerateReference, refGenerate: GeneratedReference(name: n,
          law: rlLinear, f1Hz: f1, f2Hz: f2, durationMs: 200, dtMs: 2, amplitude: 1)))
    step("three sweeps are stored in the second project", storeProjectSweeps,
      proc (f: FrameInfo): bool = f.core.references.entries.len == 3)

    step("only the project archive is visible", noop, proc (f: FrameInfo): bool =
      result = f.markOf("references.row.2").size.x > 0 and wait > 4
      if result:
        doAssert f.markOf("references.act.copy").size.x == 0,
          "Copy to project is visible"
        doAssert f.markOf("references.main.header").size.x == 0,
          "the Main archive header is visible"
        doAssert f.markOf("references.row.3").size.x == 0, "the table has an extra reference")

    step("the project's table grows with the window", proc (f: FrameInfo) =
      before = f.markOf("references.table")
      windowBefore = f.markOf("references")
      igSetWindowSize_Str(f.windowName("refs").cstring, ImVec2_c(x: windowBefore.size.x,
        y: windowBefore.size.y + 80), ImGui_Cond_Always.cint), proc (f: FrameInfo): bool =
      result = wait > 6 and f.markOf("references").size.y > windowBefore.size.y + 60
      if result:
        let grown = f.markOf("references.table").size.y - before.size.y
        doAssert abs(grown - 80) <= 2, "the project's table did not grow: " & $grown)

    proc outside(f: FrameInfo) =
      igSetWindowSize_Str(f.windowName("refs").cstring, ImVec2_c(x: 1250, y: 850),
        ImGui_Cond_Always.cint)
      doAssert f.moveFloatingWindow("Reference archive", 1220, 180), "no archive"

    proc checkArchive(f: FrameInfo; action: string) =
      let vp = igGetMainViewport()
      let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
        size: vec2(vp.WorkSize.x, vp.WorkSize.y))
      let archive = f.windowPlace("refs")
      doAssert archive.shown, action & " closed the archive"
      doAssert not archive.apart and archive.rect == work,
        action & " left the archive at " & $archive.rect & " in " & $work

    proc detached(f: FrameInfo): bool =
      let archive = f.windowPlace("refs")
      result = wait > 6 and archive.apart and archive.rect.size == vec2(1250, 850)

    step("make the main window smaller than the archive", proc (f: FrameInfo) =
      f.resizeWindow(1100, 900)
      f.moveMainWindow(80, 80), proc (f: FrameInfo): bool = wait > 5)
    step("put the large archive outside", outside, detached)
    step("Reset the windows", proc (f: FrameInfo) =
      f.pressKey(skCtrl, true, {smCtrl})
      f.pressKey(skShift, true, {smCtrl, smShift}), proc (f: FrameInfo): bool =
        case wait
        of 4:
          f.pressKey(skR, true, {smCtrl, smShift})
          f.pressKey(skR, false, {smCtrl, smShift})
        of 7:
          f.pressKey(skShift, false, {smCtrl})
          f.pressKey(skCtrl, false)
        else: discard
        wait > 14)
    step("put the archive outside again", proc (f: FrameInfo) =
      f.checkArchive("Reset")
      f.outside(), detached)
    step("Bring all windows", proc (f: FrameInfo) =
      f.bringAllWindows(), proc (f: FrameInfo): bool =
        result = wait > 6
        if result: f.checkArchive("Bring all"))
    viewStep("close the archive", "Grids", "menu.Reference archive...",
      proc (f: FrameInfo): bool = wait > 4 and not f.windowPlace("refs").shown)
    viewStep("reopen archive", "Grids", "menu.Reference archive...", proc (f: FrameInfo): bool =
      result = wait > 8
      if result: f.checkArchive("View > Grids > Reference archive"))
    step("put the archive outside without gathering", outside, detached)
    step("close the detached archive", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      wait > 6 and not f.windowPlace("refs").shown)
    step("reopen the detached archive", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      result = wait > 8
      if result: f.checkArchive("Reference archive on the toolbar"))
    step("move the archive inside the main window", proc (f: FrameInfo) =
      igSetWindowSize_Str(f.windowName("refs").cstring, ImVec2_c(x: 600, y: 400),
        ImGui_Cond_Always.cint)
      discard f.moveFloatingWindow("Reference archive", 480, 380), proc (f: FrameInfo): bool =
      wait > 6 and f.windowPlace("refs").rect == Rect(pos: vec2(480, 380),
        size: vec2(600, 400)))
    step("close the archive inside the main window", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      wait > 6 and not f.windowPlace("refs").shown)
    step("reopen the archive where it was left", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      result = wait > 8
      if result: doAssert f.windowPlace("refs").rect == Rect(pos: vec2(480, 380),
        size: vec2(600, 400)), "the archive reopened at " & $f.windowPlace("refs").rect)
    step("close the archive where it was left", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      wait > 6 and not f.windowPlace("refs").shown)
    step("change font while the archive is closed", proc (f: FrameInfo) =
      f.resizeWindow(1100, 900)
      f.apply(Command(kind: ckTheme, theme: "large-text")), proc (f: FrameInfo): bool =
      wait > 4 and f.theme.metrics.fontSize == 30)
    viewStep("reopen the archive at its larger minimum inside the work area", "Grids",
      "menu.Reference archive...", proc (f: FrameInfo): bool =
      result = wait > 8 and f.windowPlace("refs").shown
      if result:
        let vp = igGetMainViewport()
        let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
          size: vec2(vp.WorkSize.x, vp.WorkSize.y))
        let archive = f.windowPlace("refs").rect
        doAssert archive.size.x >= 900 and archive.size.y >= 480 and
          archive.pos.x + archive.size.x <= work.pos.x + work.size.x and
          archive.pos.y + archive.size.y <= work.pos.y + work.size.y,
          "the enlarged archive is outside the work area: " & $archive
        f.apply Command(kind: ckTheme, theme: "")
      )
    step("leave a large archive for the next start", proc (f: FrameInfo) =
      f.resizeWindow(1600, 1000)
      igSetWindowSize_Str(f.windowName("refs").cstring, ImVec2_c(x: 1250, y: 850),
        ImGui_Cond_Always.cint), proc (f: FrameInfo): bool =
      wait > 8 and f.windowPlace("refs").rect.size == vec2(1250, 850))

    proc onFrame(f: FrameInfo) =
      inc wait
      if at >= steps.len: f.stop()
      elif not started:
        steps[at].act(f)
        started = true
        since = getMonoTime()
      elif steps[at].done(f):
        inc at
        started = false
        wait = 0
      elif overdue(wait, 400, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        discard f.savePng(shots / "archive-failed.png")
        f.stop()

    proc runSteps() =
      at = 0
      started = false
      wait = 0
      let code = run(RunOptions(openPaths: @[path], windowSize: (1600, 1000), theme: forceDark,
        persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(themes),
        onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

    runSteps()
    let firstRun = steps.len
    # A second start on the same settings: the layout holds the archive's size, and no
    # window has been drawn for it yet.
    steps.setLen 0
    step("the file opens again", noop, proc (f: FrameInfo): bool =
      f.core.referencesLoaded and f.markOf("plot.data").size.x > 0)
    step("a main window smaller than the kept archive", proc (f: FrameInfo) =
      f.resizeWindow(1100, 900)
      f.moveMainWindow(80, 80), proc (f: FrameInfo): bool = wait > 5)
    step("the archive's first open after a start", noop, proc (f: FrameInfo): bool =
      f.tap("tool.Reference archive")
      result = wait > 8
      if result: f.checkArchive("The first open after a start"))
    runSteps()
    echo "tguiarchive: ", firstRun + steps.len, " steps"

when isMainModule:
  main()
