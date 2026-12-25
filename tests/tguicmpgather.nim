## Opens CMP gather from Process, enters a survey bin and collects it through the frontend.
## Without Process the menu never appears.
## With the dialog readiness, Files revision or whole-number checks removed, refused
## requests were enabled, the Files list stayed stale, or a fractional bin was accepted.
## With the range line not drawn, or drawn with no words, "the grid range is missing".
## With Enter taken while the component list is open, "Enter in the open component list sent
## the gather". With signature files counted, "missing dialog refusal: no seismic file ...".
## With the cached grid basis check removed, a range from the old bin sizes remained.
## Without `when HaveCoords` on the geographic project, a build with -d:noCoords timed out
## naming the coordinate system.
## VIEWSEG_SCREENSHOTS saves the menu and both sizes of the dialog.

import std/[assertions, math, monotimes, options, os, sequtils, strutils]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[coords, crsdef, foldjobs, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, sigfiles, steps, waiting]

const
  Dialog = "cmp.gather"
  Item = "menu.CMP gather..."
  NoSurvey = "Open a project with a survey to gather a CMP bin."
  Loading = "the survey is still loading: ask for the CMP gather again when it is on the map."
  NoRelations = "Import the survey (relations) to lay the bins."
  Angular = "CMP gathers need a project coordinate system in length units."
  Gathering = "gathering the survey"

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; mark: string) =
  let p = f.markOf(mark).centre
  f.moveMouse(p)
  f.pressMouse(p, true)
  f.pressMouse(p, false)

proc key(f: FrameInfo; key: SimKey; mods: set[SimMod] = {}) =
  f.pressKey(key, true, mods)
  f.pressKey(key, false, mods)

func has(f: FrameInfo; mark: string): bool =
  f.markOf(mark).size.x > 0

func fits(item, window: Rect): bool =
  item.size.x > 0 and item.size.y > 0 and item.pos.x >= window.pos.x and
    item.pos.y >= window.pos.y and item.pos.x + item.size.x <= window.pos.x + window.size.x and
    item.pos.y + item.size.y <= window.pos.y + window.size.y

proc shot(path: string; code: int16) =
  var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  var keys = initTraceKeys()
  (keys.record, keys.channel, keys.intervalUs, keys.status) = (1.0, 1.0, 2000.0, tsLive)
  keys.traceCode = code
  writer.writeTrace(keys, @[1'f32, -1, 2, 0])
  doAssert writer.close().len == 0, path

proc main*() =
  withFixtures fx:
    let shots = fx.dir / "shots"
    createDir(shots)
    shot(shots / "vertical.sgy", 12)
    shot(shots / "inline.sgy", 14)
    let (s, r) = fx.mapSps()
    let x = fx.mapXps()
    let project = fx.dir / "Field"
    let empty = fx.dir / "empty"
    createDir(empty)
    copyFile(s, empty / "listed.s")
    discard datFile(empty, "signature.dat") # a signature file is nothing to gather from
    let evidence = getEnv("VIEWSEG_SCREENSHOTS")
    installSteps()
    defer: setJobHook(nil)
    defer:
      releaseStep("reading the survey file")
      releaseStep(Gathering)

    proc screenshot(f: FrameInfo; name: string) =
      if evidence.len > 0:
        createDir(evidence)
        doAssert f.savePng(evidence / (name & ".png")), "cannot save " & name

    type Step = object
      name: string
      act: proc(f: FrameInfo)
      done: proc(f: FrameInfo): bool
    var steps: seq[Step] = @[]
    proc step(name: string; act: proc(f: FrameInfo); done: proc(f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc openDialog(picture = false) =
      step("Process menu", proc(f: FrameInfo) =
        doAssert f.has("menu.Process"), "Process menu never appears"
        f.click("menu.Process"), proc(f: FrameInfo): bool = f.has(Item))
      step("CMP gather dialog", proc(f: FrameInfo) =
        if picture: f.screenshot("process-menu")
        f.click(Item), proc(f: FrameInfo): bool = f.has(Dialog))

    proc closeDialog() =
      step("Escape closes CMP gather", proc(f: FrameInfo) = f.key(skEscape),
        proc(f: FrameInfo): bool = not f.has(Dialog))

    var failed = ""
    proc fail(why: string) =
      # Let the held jobs go and end the frame loop: an exception raised in a frame would
      # tear the program down under a gather that is still held.
      failed = why
      releaseStep("reading the survey file")
      releaseStep(Gathering)

    proc refused(words: string) =
      step(words, proc(f: FrameInfo) =
        if not f.has(Dialog & ".reason." & words):
          fail("missing dialog refusal: " & words)
        elif f.has(Dialog & ".ready"):
          fail("Gather is enabled: " & words)
        else:
          f.click(Dialog & ".submit")
          f.key(skEnter), proc(f: FrameInfo): bool =
        doAssert f.has(Dialog), "refused submission closed the dialog: " & words
        true)

    step("initial frame", proc(f: FrameInfo) =
      f.keepInMainWindow()
      f.resizeWindow(1920, 1080), proc(f: FrameInfo): bool =
      f.has("menu.File") and not f.core.inProject and f.width == 1920 and f.height == 1080)
    openDialog()
    refused(NoSurvey)
    closeDialog()
    step("project with no survey", proc(f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: project, dataFolders: @[shots])),
        proc(f: FrameInfo): bool = f.core.inProject and f.core.projectOpening.len == 0)
    openDialog()
    refused(NoSurvey)
    step("survey loading", proc(f: FrameInfo) =
      holdStep("reading the survey file")
      f.apply(Command(kind: ckLoadSurvey, paths: @[s, r])),
        proc(f: FrameInfo): bool = inStep("reading the survey file").len > 0)
    refused(Loading)
    step("survey loaded without relations", proc(f: FrameInfo) =
      releaseStep("reading the survey file"), proc(f: FrameInfo): bool =
      f.core.survey.layers.countIt(it.origin == loSurveyFile) == 2 and
        not f.core.importing and f.core.jobs.active.len == 0)
    refused(NoRelations)
    step("survey with relations and no fold map", proc(f: FrameInfo) =
      f.apply(Command(kind: ckLoadSurvey, paths: @[x])), proc(f: FrameInfo): bool =
      f.core.survey.layers.countIt(it.origin == loSurveyFile) == 3 and
        f.core.jobs.active.len == 0)
    step("Files list with only a survey file", proc(f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[empty])), proc(f: FrameInfo): bool =
      f.core.fileList.folder == empty and not f.core.fileList.scanning)
    refused(GatherNoFiles & ".")
    step("listed shots", proc(f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[shots])), proc(f: FrameInfo): bool =
      f.core.fileList.folder == shots and f.has(Dialog & ".ready"))
    var il, xl, outside, gridWords: string

    proc rangeShown(f: FrameInfo; words: string) =
      ## The range line is drawn under the description and says `words`.
      let (above, line) = (f.markOf(Dialog & ".description"), f.markOf(Dialog & ".range." & words))
      doAssert(line.size.x > 0 and line.pos.y >= above.pos.y + above.size.y,
        "the grid range is missing: " & words)

    proc typeIn(field: string; value: proc(): string) =
      step("focus " & field, proc(f: FrameInfo) = f.click(Dialog & "." & field),
        proc(f: FrameInfo): bool = f.typing)
      step("move to end of " & field, proc(f: FrameInfo) = f.key(skEnd),
        proc(f: FrameInfo): bool = true)
      step("select " & field, proc(f: FrameInfo) = f.key(skHome, {smShift}),
        proc(f: FrameInfo): bool = true)
      step("type " & field, proc(f: FrameInfo) = f.typeText(value()), proc(f: FrameInfo): bool =
        f.has(Dialog & "." & field & "." & value()))

    step("calculate expected survey bin", proc(f: FrameInfo) =
      doAssert not f.has(Dialog & ".range"), "a grid is shown before it is known"
      let grid = surveyFoldGrid(f.core.survey, NaN, NaN).get
      let (sx, sy) = mapSrc(0, 0)
      let (rx, ry) = mapRcv(0, 0)
      let bin = grid.location(grid.binAt((sx + rx) / 2, (sy + ry) / 2))
      (il, xl, outside) = ($int(bin.inline), $int(bin.crossline), $(grid.inlines + 1))
      gridWords = "Survey grid: inline 1 to " & $grid.inlines & ", crossline 1 to " &
        $grid.crosslines & ".",
      proc(f: FrameInfo): bool = true)
    typeIn("inline", proc(): string = "1.5")
    refused("Enter whole numbers for inline and crossline.")
    typeIn("inline", proc(): string = outside)
    typeIn("crossline", proc(): string = xl)
    step("out of range goes to the job", proc(f: FrameInfo) = f.key(skEnter),
      proc(f: FrameInfo): bool =
      f.messages.anyIt(it.text.startsWith("Choose a bin in the survey grid")))
    openDialog(true)
    step("range and remembered bin", proc(f: FrameInfo) =
      f.rangeShown(gridWords)
      doAssert(f.has(Dialog & ".inline." & outside) and f.has(Dialog & ".crossline." & xl),
        "the dialog forgot the entered bin"), proc(f: FrameInfo): bool = true)
    typeIn("inline", proc(): string = il)
    step("dialog at 1920 × 1080", proc(f: FrameInfo) =
      f.screenshot("cmp-dialog-1920x1080"), proc(f: FrameInfo): bool = true)
    step("narrow main window", proc(f: FrameInfo) = f.resizeWindow(440, 340),
      proc(f: FrameInfo): bool = f.width == 440 and f.height == 340)
    step("dialog and buttons fit", proc(f: FrameInfo) =
      let box = f.markOf(Dialog)
      let screen = Rect(pos: vec2(0, 0), size: vec2(float32(f.width), float32(f.height)))
      doAssert box.fits(screen), "the compact dialog extends past the main window"
      for mark in [".inline", ".crossline", ".component", ".range", ".submit", ".cancel"]:
        doAssert f.markOf(Dialog & mark).fits(box), mark & " extends past the compact dialog"
      f.screenshot("cmp-dialog-small"), proc(f: FrameInfo): bool = true)
    step("restore main window", proc(f: FrameInfo) = f.resizeWindow(1920, 1080),
      proc(f: FrameInfo): bool = f.width == 1920 and f.height == 1080)
    step("submit all components by Enter", proc(f: FrameInfo) =
      holdStep(Gathering)
      f.key(skEnter), proc(f: FrameInfo): bool = inStep(Gathering).len == 1)
    openDialog()
    refused(GatherRunning & ".")
    step("all components shown", proc(f: FrameInfo) = releaseStep(Gathering),
      proc(f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      i >= 0 and f.core.sessions[i].name.startsWith("CMP gather ") and
        f.core.sessions[i].len == 2)
    step("open components", proc(f: FrameInfo) = f.click(Dialog & ".component"),
      proc(f: FrameInfo): bool = f.has(Dialog & ".component.Vertical"))
    step("Enter in the open list", proc(f: FrameInfo) = f.key(skEnter),
      proc(f: FrameInfo): bool =
      doAssert f.has(Dialog), "Enter in the open component list sent the gather"
      true)
    step("open the components again", proc(f: FrameInfo) =
      if not f.has(Dialog & ".component.Vertical"): f.click(Dialog & ".component"),
        proc(f: FrameInfo): bool = f.has(Dialog & ".component.Vertical"))
    step("choose vertical", proc(f: FrameInfo) = f.click(Dialog & ".component.Vertical"),
      proc(f: FrameInfo): bool = f.has(Dialog & ".selected.Vertical"))
    step("submit one component by click", proc(f: FrameInfo) = f.click(Dialog & ".submit"),
      proc(f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      i >= 0 and f.core.sessions[i].name.startsWith("CMP gather ") and
        f.core.sessions[i].len == 1 and f.core.sessions[i].file.traceKeys(0).traceCode == 12)

    step("change bin sizes", proc(f: FrameInfo) =
      f.apply(Command(kind: ckMapOptions, mapOptions: MapOptionEdit(
        fold: FoldEdit(along: some(40.0), across: some(30.0))))), proc(f: FrameInfo): bool =
      f.core.project.doc.foldAlong == 40 and f.core.project.doc.foldAcross == 30)
    openDialog()
    step("old grid range is gone", proc(f: FrameInfo) =
      doAssert(not f.has(Dialog & ".range"), "a range from the old bin sizes is still shown"),
        proc(f: FrameInfo): bool = true)
    closeDialog()
    step("draw the map on the new grid", proc(f: FrameInfo) =
      var settings = f.core.settings
      settings.map.foldLayer = true
      f.apply(Command(kind: ckSettings, settings: settings)), proc(f: FrameInfo): bool =
      f.mapWindow.foldStatus == fmReady and f.mapWindow.foldBlocksDrawn > 0)
    openDialog()
    step("range from the fold map", proc(f: FrameInfo) =
      let fold = f.mapWindow.foldResult
      f.rangeShown("Survey grid: inline 1 to " & $fold.inlines & ", crossline 1 to " &
        $fold.crosslines & "."),
        proc(f: FrameInfo): bool = true)
    step("Cancel closes CMP gather", proc(f: FrameInfo) = f.click(Dialog & ".cancel"),
      proc(f: FrameInfo): bool = not f.has(Dialog))

    when HaveCoords:
      step("open a geographic project", proc(f: FrameInfo) =
        f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "Geographic",
          dataFolders: @[shots])), proc(f: FrameInfo): bool =
        f.core.project.dir == fx.dir / "Geographic" and f.core.projectOpening.len == 0)
      step("name the coordinate system", proc(f: FrameInfo) =
        f.apply(Command(kind: ckProjectCrs, crsCode: "EPSG:4326")), proc(f: FrameInfo): bool =
        f.core.project.doc.crs.isSome and f.core.project.doc.crs.get.unit == "degrees")
      step("name the survey coordinate system", proc(f: FrameInfo) =
        for path in [s, r, x]:
          f.apply(Command(kind: ckChooseCrs,
            crsChoice: CrsChoice(path: path, code: "EPSG:32614", byHand: true))),
        proc(f: FrameInfo): bool = f.core.jobs.active.len == 0)
      step("place the survey in the geographic project", proc(f: FrameInfo) =
        f.apply(Command(kind: ckLoadSurvey, paths: @[s, r, x])), proc(f: FrameInfo): bool =
        f.core.survey.layers.countIt(it.origin == loSurveyFile) == 3 and
          f.core.jobs.active.len == 0 and not f.core.importing)
      openDialog()
      refused(Angular)
      closeDialog()

    var at, wait = 0
    var started = false
    var since = getMonoTime()
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
      elif not started:
        steps[at].act(f)
        (started, wait, since) = (true, 0, getMonoTime())
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          fail(steps[at].name & "\n" & f.markNames(Dialog).join(", "))
          f.stop()

    let opts = RunOptions(windowSize: (1920, 1080), theme: forceDark,
      configDir: some(fx.dir / "config"), indexCacheDir: some(fx.dir / "cache"),
      logDir: some(fx.dir / "logs"), onFrame: onFrame,
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    doAssert run(opts) == 0
    doAssert at == steps.len, "CMP gather did not reach " & failed

when isMainModule:
  main()
