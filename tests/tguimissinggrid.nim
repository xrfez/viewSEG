## Imports with and without a seismic file open place two SPS files that need the same grids.
## The project coordinate-system chooser draws each grid and its URL once, including
## after reopening the project. Clearing the survey clears the warning.
##
## Seen to fail with the import reports disconnected from the chooser:
## the survey files each reported the grid, but the chooser drew no warning.
## Also seen to fail with the report lookup, deduplication, locked mode, and button
## guards removed individually.
## Without the Close tooltip in the locked chooser, "the Close tooltip differs from the
## named read" fails.
## Without the project grid search path, the new join still reported the installed grid.
## Using the map layer's report for the new join kept the grid in the chooser even
## after the join reported no missing grids.
## Expecting the old warning after a fresh import failed once the grid was installed.
## Reusing the earlier layer left the map without the installed grid's accuracy.
## Reading the lock anew each frame turned the open grid view into the CRS editor
## as soon as the survey was cleared.
## Refreshing the grid list on a geometry-only restore brought back the installed grid.
## Publishing or applying an empty geometry-only grid list hid the map import's warning.
## Taking every report from the join listed grids for a source file that was dropped.
## Publishing before the project copy finished let a failed replacement clear the grid list.
## Without the restore after a failed replacement, the saved survey was no longer loaded.
## Deleting the replacement before Import failed the fresh read before copying could begin.
## Leaving out previous reports lost the warning for a source kept by a receiver-only import.
## Requiring an import's grid list during Update survey raised an UnpackDefect.
## Using the older placement report brought back both warnings after a map-only re-import.
## Refreshing a discarded source file's report tried to index a missing map layer.
##
## Needs a display: the tester provides Xvfb on Linux.
## Not on Windows: nimProjStatic is built for Windows only with zig.

import std/[importutils, math, monotimes, options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[coords, crsdef, geometry, state, survey]
from viewSEG/platform/paths import assetDirs, currentContext
import viewSEG/ui/imgui/[app, projectwindow]
import utils/[crstips, fixtures, steps, waiting]

const
  GridName = "us_noaa_conus.tif"
  GridUrl = "https://cdn.proj.org/" & GridName
  Nadcon5 = "us_noaa_nadcon5_nad27_nad83_1986_conus.tif"
  Warning = "crs.grids.missing Missing for this project's survey: " & Nadcon5 &
    " (https://cdn.proj.org/" & Nadcon5 & "), " & GridName & " (" & GridUrl & ")"

proc click(f: FrameInfo; mark: string) =
  let r = f.markOf(mark)
  if r.size.x > 0:
    let at = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))
    case f.index mod 6
    of 0: f.moveMouse(at)
    of 1:
      f.pressMouse(at, true)
      f.pressMouse(at, false)
    else: discard

proc clickProject(f: FrameInfo; mark: string)

proc clickCrs(f: FrameInfo; mark: string) =
  ## Clicks `mark` in the Coordinate system section; the section is opened first (it is
  ## closed until its header is clicked, so the header is clicked in one 6-frame round of 36).
  if f.markOf(mark).size.x > 0: f.clickProject(mark)
  else:
    let window = f.markOf("project")
    let item = f.markOf("project.crs")
    let y = item.pos.y + item.size.y / 2
    if y >= window.pos.y + 25 and y < window.pos.y + window.size.y - 8:
      if f.index mod 36 < 6: f.click("project.crs")
    else: f.clickProject("project.crs")

proc clickProject(f: FrameInfo; mark: string) =
  let window = f.markOf("project")
  let item = f.markOf(mark)
  let y = item.pos.y + item.size.y / 2
  if y >= window.pos.y + 25 and y < window.pos.y + window.size.y - 8:
    f.click(mark)
  else:
    let at = vec2(window.pos.x + window.size.x / 4, window.pos.y + window.size.y / 2)
    case f.index mod 6
    of 0: f.moveMouse(at)
    of 1: f.scrollWheel(at, if y >= window.pos.y: -2 else: 2)
    else: discard

proc writeTexasPoint(path: string; kind: SpsPointKind) =
  let point = SpsPoint(kind: kind, line: 1, point: 1, index: 1, code: "G1",
    easting: 2_100_000, northing: 500_000)
  let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
  doAssert writeSps(SpsFile(headers: @[header], points: @[point]), path).len == 0

proc surveyIdle(st: AppState): bool =
  privateAccess(AppState)
  st.jobs.active.len == 0 and st.survey.surveyDbJobs.len == 0

proc checkImport(withSeismic: bool) =
  withFixtures fx:
    let field = fx.dir / "field"
    let project = fx.dir / "job"
    createDir(field)
    var files: seq[JoinFile]
    for (name, kind) in [("texas.s", pkSource), ("texas.r", pkReceiver)]:
      let path = field / name
      writeTexasPoint(path, kind)
      files.add JoinFile(path: path, kind: jkSps)

    let seismic = if withSeismic: fx.surveySegy() else: ""
    var step = 0
    var closeFrom = 0
    var openFrom = 0
    var closeTip = ""
    var closeTipSince: MonoTime
    var importSerial = 0
    let deadline = getMonoTime() + initDuration(seconds = 120)
    let assets = assetDirs()
    var paths = currentContext()
    paths.appDir = fx.dir / "bin"
    var opts = RunOptions(windowSize: (1280, 900), indexCacheDir: some(fx.dir),
      agentLevel: some(alKeep), persist: true, configDir: some(fx.dir / "config"),
      assetDirs: some(assets), logDir: some(fx.dir / "logs"), pathContext: some(paths))
    opts.onFrame = proc (f: FrameInfo) =
      if getMonoTime() > deadline:
        for e in f.core.log:
          if e.source != "frame": echo e.text
        doAssert false, "stalled in step " & $step
      case step
      of 0:
        f.apply Command(kind: ckNewProject, projectPath: project, dataFolders: @[field])
        inc step
      of 1:
        if f.core.project.dir == project:
          f.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2277")
          if withSeismic:
            f.apply Command(kind: ckShowFile, panel: MainPanel, path: seismic)
          for file in files:
            f.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file.path,
              code: "EPSG:32039", byHand: true))
          inc step
      of 2:
        var chosen = CrsDef()
        if (not withSeismic or f.core.sessions.len == 1) and f.core.mapCrs.isSome and
            f.core.crsChoices.chosenFor(files[0].path, chosen) and
            f.core.crsChoices.chosenFor(files[1].path, chosen):
          inc step
      of 3:
        if f.projectWindows.shown:
          doAssert f.markOf("project.crs.grids").size.x == 0,
            "the grids button should be hidden before import"
          inc step
        elif f.markOf("menu.Project settings...").size.x > 0: f.click("menu.Project settings...")
        else: f.click("menu.Project")
      of 4:
        if f.markOf("crs.query").size.x > 0:
          let session = if withSeismic: f.core.sessions[0].id else: NoSession
          f.apply Command(kind: ckJoin, joinFile: session, joinFiles: files)
          inc step
        else: f.clickCrs("project.crs.change")
      of 5:
        let outcomes = if withSeismic: {joJoined, joNothing} else: {joMapOnly}
        if f.core.joinReport.outcome in outcomes and f.core.project.survey == srLoaded:
          var reports = 0
          for e in f.core.log:
            if e.text.startsWith("Grid not found: " & GridName) and GridUrl in e.text:
              inc reports
          doAssert reports == 2, "expected a missing grid report for each survey file, got " &
            $reports & "\n" & f.core.log.toSeq.mapIt(it.text).join("\n")
          doAssert f.markOf(Warning).size.x > 0,
            "the project chooser did not draw the missing grids and their URLs once"
          inc step
      of 6:
        if f.core.project.survey == srLoaded:
          doAssert f.markOf("crs.query").size.x == 0, "the grid view should keep the CRS locked"
          if f.markOf("crs.chooser").size.x > 0:
            if closeFrom == 0: closeFrom = f.index
            doAssert f.index - closeFrom < 60,
              "the chooser did not wait for a new click before reopening"
            f.click("crs.grids.close")
          else:
            inc step
      of 7:
        doAssert f.markOf("project.crs.grids").size.x > 0, "the locked project needs a grids button"
        doAssert f.markOf("crs.chooser").size.x == 0, "the grids button must wait for a click"
        openFrom = f.index
        inc step
      of 8:
        if f.markOf("crs.chooser").size.x > 0:
          doAssert f.markOf(Warning).size.x > 0,
            "the locked project chooser did not show the missing grids"
          let r = f.markOf("crs.grids.close")
          f.moveMouse(vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2)))
          closeTip = f.crsTipMark("crs.grids.close", "crs.grids.close")
          closeTipSince = getMonoTime()
          inc step
        else:
          if f.index - openFrom >= 180:
            discard f.savePng(getTempDir() / "tguimissinggrid-failed.png")
            doAssert false, "could not open Datum grids from the locked project"
          f.clickProject("project.crs.grids")
      of 9:
        doAssert f.markOf("crs.chooser").size.x > 0,
          "the chooser should stay open until Close is clicked"
        doAssert not overdue(f.index - openFrom, 900, since = closeTipSince),
          "the Close tooltip differs from the named read"
        if f.markOf(closeTip).size.x > 0:
          step = if withSeismic: 16 else: 10
      of 10:
        if f.markOf("crs.chooser").size.x > 0: f.click("crs.grids.close")
        else:
          f.apply Command(kind: ckCloseProject)
          inc step
      of 11:
        if f.core.project.dir != project and f.core.jobs.active.len == 0:
          doAssert f.core.surveyMissingGrids.len == 0, "closing a project should forget its grids"
          if not withSeismic:
            var src = readSps(files[0].path)
            src.points[0].easting += 10
            doAssert writeSps(src, files[0].path).len == 0
          f.apply Command(kind: ckOpenProject, projectPath: project)
          inc step
      of 12:
        if f.core.project.survey == srLoaded:
          doAssert f.core.surveyMissingGrids.len == 2, "reopening should restore both missing grids"
          if f.projectWindows.shown: inc step
          elif f.markOf("menu.Project settings...").size.x > 0: f.click("menu.Project settings...")
          else: f.click("menu.Project")
      of 13:
        if f.markOf("crs.chooser").size.x > 0:
          doAssert f.markOf(Warning).size.x > 0,
            "the reopened project's chooser did not show the missing grids"
          if withSeismic and f.core.surveyIdle:
            f.apply Command(kind: ckClearSurvey, origin: coAgent)
            inc step
          elif not withSeismic and f.core.project.offer and f.core.surveyIdle:
            let grids = project / "grids"
            createDir(grids)
            copyFile("tests/data/grids" / GridName, grids / GridName)
            f.apply Command(kind: ckUpdateSurvey)
            step = 19
        else:
          f.clickProject("project.crs.grids")
      of 14:
        if not f.core.surveyInEffect:
          doAssert f.core.surveyMissingGrids.len == 0, "clearing the survey should forget its grids"
          doAssert f.markOf(Warning).size.x == 0, "the open chooser kept the old grid warning"
          doAssert f.markOf("project.crs.grids").size.x == 0,
            "a project without missing grids should hide the grids button"
          doAssert f.markOf("crs.grids.close").size.x > 0 and
            f.markOf("crs.query").size.x == 0 and f.markOf("crs.ok").size.x == 0 and
            f.markOf("crs.cancel").size.x == 0,
            "clearing the survey switched the open grid view to the CRS editor"
          inc step
      of 15:
        if f.markOf("crs.chooser").size.x > 0: f.click("crs.grids.close")
        else: step = 18
      of 16:
        if f.core.surveyIdle:
          let layer = f.core.survey.findFile(files[0].path)
          doAssert layer >= 0 and f.core.survey.layers[layer].placed.better.len > 0,
            "the original map layer should report missing grids before installation"
          let grids = project / "grids"
          createDir(grids)
          copyFile("tests/data/grids" / GridName, grids / GridName)
          importSerial = f.core.joinReport.serial
          f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: files)
          inc step
      of 17:
        if f.core.joinReport.serial > importSerial and not f.core.importing and
            f.core.project.survey == srLoaded and f.core.surveyIdle:
          doAssert f.core.joinReport.outcome in {joJoined, joNothing}
          doAssert GridName notin f.core.joinReport.words.join(" "),
            "the new join should use the installed grid"
          let layer = f.core.survey.findFile(files[0].path)
          doAssert layer >= 0, "the re-imported source layer is missing"
          let placed = f.core.survey.layers[layer].placed
          doAssert placed.source.id == "EPSG:32039" and placed.worstAccuracy == some(0.15) and
            placed.better.len == 0, "the map should use the chosen system and the installed grid"
          doAssert f.markOf("crs.chooser").size.x > 0, "the chooser should stay open during import"
          doAssert f.markNames("crs.grids.missing").len == 0,
            "the chooser still names the installed grid after the seismic import"
          f.apply Command(kind: ckClose, file: f.core.sessions[0].id)
          doAssert f.core.sessions.len == 0
          importSerial = f.core.joinReport.serial
          f.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files)
          step = 21
      of 21:
        if f.core.joinReport.serial > importSerial and not f.core.importing and
            f.core.project.survey == srLoaded:
          doAssert f.core.joinReport.outcome == joMapOnly
          doAssert f.core.surveyMissingGrids.len == 0 and
            f.markNames("crs.grids.missing").len == 0,
            "the map-only re-import brought back the old grid warnings"
          removeFile(project / "grids" / GridName)
          step = 10
      of 18:
        if f.markOf("crs.chooser").size.x > 0:
          doAssert f.markOf("crs.query").size.x > 0 and f.markOf("crs.cancel").size.x > 0,
            "opening Change after Close should show the CRS editor"
          step = 20
          f.stop()
        else: f.clickCrs("project.crs.change")
      of 19:
        if f.core.project.survey == srLoaded and f.core.surveyIdle:
          doAssert f.core.surveyMissingGrids.len == 0 and
            f.markNames("crs.grids.missing").len == 0,
            "Update survey should refresh the list using the installed grid"
          f.apply Command(kind: ckClearSurvey)
          step = 14
      else: discard
    doAssert run(opts) == 0
    doAssert step == 20

proc checkGeometryRestore() =
  withFixtures fx:
    let project = fx.dir / "job"
    let sources = fx.dir / "texas.s"
    let receivers = fx.dir / "texas.r"
    writeTexasPoint(sources, pkSource)
    writeTexasPoint(receivers, pkReceiver)
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    defer: st.shutdown()
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.project.dir == project)
    st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2277")
    for path in [sources, receivers]:
      st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path,
        code: "EPSG:32039", byHand: true))
    var chosen = CrsDef()
    doAssert st.settle(st.mapCrs.isSome and st.crsChoices.chosenFor(sources, chosen) and
      st.crsChoices.chosenFor(receivers, chosen)),
      "the project and both survey files should have a coordinate system"
    st.apply Command(kind: ckLoadSurvey, paths: @[sources, receivers])
    doAssert st.settle(st.survey.findFile(sources) >= 0 and st.survey.findFile(receivers) >= 0)
    doAssert st.survey.layers[st.survey.findFile(sources)].placed.better.len > 0,
      "the existing source layer should report missing grids"
    doAssert st.project.survey == srNone, "loading map layers should leave project geometry empty"
    let grids = project / "grids"
    createDir(grids)
    copyFile("tests/data/grids" / GridName, grids / GridName)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
    doAssert st.settle(st.sessions.len == 1)
    var files: seq[JoinFile]
    for path in [sources, receivers, fx.surveySps().x]:
      files.add JoinFile(path: path, kind: jkSps)
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
    doAssert st.settle(st.joinReport.serial > 0 and st.project.survey == srLoaded)
    doAssert st.joinReport.outcome in {joJoined, joNothing}
    doAssert st.project.restoreMs > 0, "keeping the join should restore the geometry from disk"
    doAssert GridName notin st.joinReport.words.join(" "), "the join should use the installed grid"
    doAssert st.surveyMissingGrids.len == 0,
      "the geometry restore brought back missing grids after the seismic import"

proc checkKeptFiles() =
  withFixtures fx:
    let project = fx.dir / "job"
    let discarded = fx.dir / "first" / "survey.s"
    let kept = fx.dir / "second" / "survey.s"
    for path in [discarded, kept]:
      createDir(path.parentDir)
      writeTexasPoint(path, pkSource)
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    defer: st.shutdown()
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.project.dir == project)
    st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2277")
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: discarded,
      code: "EPSG:32039", byHand: true))
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: kept,
      code: "EPSG:2277", byHand: true))
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
    var chosen = CrsDef()
    doAssert st.settle(st.sessions.len == 1 and st.mapCrs.isSome and
      st.crsChoices.chosenFor(discarded, chosen) and st.crsChoices.chosenFor(kept, chosen)),
      "the project and both survey files should have a coordinate system"
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
      joinFiles: @[JoinFile(path: discarded, kind: jkSps), JoinFile(path: kept, kind: jkSps)])
    doAssert st.settle(st.joinReport.serial > 0 and st.project.survey == srLoaded)
    doAssert st.joinReport.outcome in {joJoined, joNothing}
    var gridReported = false
    for entry in st.log:
      if entry.text.startsWith("Grid not found: " & GridName): gridReported = true
    doAssert not gridReported, "the discarded source contributed a grid report"
    doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].original.absolute == kept,
      "the project should keep the second source file"
    doAssert st.surveyMissingGrids.len == 0, "a discarded source file added missing grids"

proc checkFailedReplacement() =
  withFixtures fx:
    let project = fx.dir / "job"
    let original = fx.dir / "original.s"
    let replacement = fx.dir / "replacement.s"
    writeTexasPoint(original, pkSource)
    writeTexasPoint(replacement, pkSource)
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    defer: st.shutdown()
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.project.dir == project)
    st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2277")
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: original,
      code: "EPSG:32039", byHand: true))
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: replacement,
      code: "EPSG:2277", byHand: true))
    var chosen = CrsDef()
    doAssert st.settle(st.mapCrs.isSome and st.crsChoices.chosenFor(original, chosen) and
      st.crsChoices.chosenFor(replacement, chosen))
    st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: original, kind: jkSps)])
    doAssert st.settle(st.project.survey == srLoaded and st.surveyIdle)
    doAssert st.surveyMissingGrids.len == 2, "the original should need two grids"

    st.apply Command(kind: ckLoadSurvey, paths: @[replacement])
    doAssert st.settle(st.survey.findFile(replacement) >= 0 and st.surveyIdle)
    doAssert st.survey.layers[st.survey.findFile(replacement)].placed.better.len == 0
    let reading = "Reading " & replacement.extractFilename
    installSteps()
    holdStep(reading)
    try:
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: replacement, kind: jkSps)])
      doAssert st.settle(inStep(reading).len == 1), "the replacement read did not start"
      doAssert st.project.survey == srKeeping and st.surveyMissingGrids.len == 2,
        "the original's warnings should stay visible during the replacement read"
      removeFile(replacement)
    finally:
      releaseStep(reading)
    doAssert st.settle(st.surveyIdle)
    doAssert st.project.survey == srLoaded, "saved survey not loaded after failed replacement"
    doAssert st.survey.findFile(original) >= 0 and st.survey.findFile(replacement) >= 0,
      "failed replacement changed the map"
    doAssert st.joinReport.outcome == joFailed and st.project.surveyNote.len > 0
    doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].original.absolute ==
      original, "the failed import should leave the original in the project"
    doAssert st.surveyMissingGrids.len == 2, "the failed import cleared the held grid list"

    let receivers = fx.dir / "receivers.r"
    writeTexasPoint(receivers, pkReceiver)
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: receivers,
      code: "EPSG:2277", byHand: true))
    doAssert st.settle(st.crsChoices.chosenFor(receivers, chosen) and st.surveyIdle)
    st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: receivers, kind: jkSps)])
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 2)
    doAssert st.surveyMissingGrids.len == 2, "an import that kept the source lost its grid report"

proc main*() =
  ## Checks the project datum grid list through imports, grid installation, survey updates,
  ## reopening the project and clearing the survey.
  when HaveCoords:
    checkImport(false)
    checkImport(true)
    checkGeometryRestore()
    checkKeptFiles()
    checkFailedReplacement()
  else:
    echo "tguimissinggrid: coordinate library unavailable"

when isMainModule: main()
