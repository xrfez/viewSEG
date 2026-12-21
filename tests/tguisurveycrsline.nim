## The Files window's line for survey files that need a coordinate system, in the running
## frontend, headless, driven by real clicks, in a project with a system (EPSG:32040) and
## survey files of latitude and longitude written here that name no datum (SEG P1 sources,
## SPS receivers in degrees):
##
## - a direct load of such a file is refused, and the line under the folder
##   names it, with "Choose system...": nothing opens by itself; a second refused file is
##   named in the same line;
## - the button opens the chooser (its own popup, crs.surveyfiles) on the geographic systems,
##   with no Projected checkbox and no projected header row (the project's chooser keeps
##   both), saying which files the one system is for; Cancel closes it and changes nothing: the
##   line stays, nothing loads;
## - opened again, a search for 4267 finds NAD27 without changing the filters; OK places both
##   files from that one system, and the line goes;
## - with Project > Project settings... open, the button opens this chooser, not the project's, and
##   the project's system stays; while the project's chooser is open, a refused load draws
##   nothing into it and opens nothing: the file is named in the line once it closes.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail: with `drawSurveyCrsLine` not called by the Files window, the first load did
## not bring the line. With the survey files' chooser drawing the Projected checkbox, "it
## offers projected systems"; with its header rows not filtered, "it offers a header's
## projected system".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[coords, geometry, state]
import viewSEG/ui/imgui/[app, surveycrsline]
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc said(st: AppState; words: string): int =
  for e in st.log:
    if words in e.text: inc result

var wait = 0
var since = getMonoTime()

proc runSteps(steps: seq[Step]; opts: RunOptions) =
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
      elif overdue(wait, 900, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        discard f.savePng(getTempDir() / "tguisurveycrsline-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when HaveCoords:
  proc writeAngles(path: string) =
    ## A SEG P1 file of latitude and longitude only, whose headers name no datum.
    var lf = PLogicalFile(format: pfP1, header: @["H SEG P1 test"])
    for i, a in [(-99.0, 28.0), (-96.0, 28.5)]:
      var r = initP1Record()
      (r.lineName, r.pointName, r.point) = ("1", $(i + 1), float(i + 1))
      (r.longitude, r.latitude) = a
      lf.records.add r
    let log = writeP1(P1File(files: @[lf]), path)
    doAssert log.len == 0, $log

  proc writeGrid(path: string) =
    ## A SEG P1 file of grid coordinates whose headers state a projected system.
    var lf = PLogicalFile(format: pfP1, header: @[
      "HC,1,0,0,Reference Systems Summary,1,1,4,0",
      "HC,1,4,0,CRS Number/EPSG Code/Type/Name,1,32040,1,projected," &
        "NAD27 / Texas South Central"])
    var r = initP1Record()
    (r.lineName, r.pointName, r.point) = ("1", "1", 1.0)
    (r.longitude, r.latitude) = (-99.0, 28.0)
    (r.easting, r.northing) = (2_000_000.0, 600_000.0)
    lf.records.add r
    let log = writeP1(P1File(files: @[lf]), path)
    doAssert log.len == 0, $log

  proc writeDegrees(path: string) =
    ## An SPS R file whose headers give its coordinates in degrees and name no datum.
    var text = "H00 SPS format version num.     SPS 2.1;\n" &
      "H20 Description of grid units   degrees;\n"
    for i, a in [(-99.0, 28.0), (-96.0, 28.5)]:
      let station = "R   1001.00" & align(formatFloat(float(101 + i), ffDecimal, 2), 10) &
        "  1G1"
      text.add alignLeft(station, 46) & align(formatFloat(a[0], ffDecimal, 1), 9) &
        align(formatFloat(a[1], ffDecimal, 1), 10) & " 820.0\n"
    writeFile(path, text)

  proc placedFrom(st: AppState; path, code: string): bool =
    let i = st.survey.findFile(path)
    i >= 0 and st.survey.layers[i].placed.source.id == code and
      st.survey.layers[i].placed.target.id == "EPSG:32040"

  proc main*() =
    withFixtures fx:
      let config = fx.dir / "config"
      createDir(config)
      let field = fx.dir / "field"
      createDir(field)
      let a = field / "a.p1"
      let b = field / "b.r"
      let c = field / "c.p1"
      writeAngles(a)
      writeDegrees(b)
      writeAngles(c)
      let grid = field / "grid.p1"
      writeGrid(grid)
      let job = fx.dir / "jobs" / "job"

      var steps: seq[Step]
      proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
        steps.add Step(name: name, act: act, done: done)
      proc noop(f: FrameInfo) = discard
      proc press(mark: string; then: proc (f: FrameInfo): bool) =
        step("click " & mark, noop, proc (f: FrameInfo): bool =
          let r = f.markOf(mark)
          if r.size.x > 0 and wait mod 6 == 3: f.click(r.centre)
          then(f))
      proc names(f: FrameInfo; files: seq[string]): bool =
        f.markOf("files.crs " & waitingWords(files)).size.x > 0
      proc chooserOpen(f: FrameInfo): bool = f.markOf("crs.query").size.x > 0

      step("the program is up", noop, proc (f: FrameInfo): bool =
        f.markOf("menu.Project").size.x > 0 and f.core.inProject)
      proc makeJob(f: FrameInfo) =
        f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      step("a project is made", makeJob, proc (f: FrameInfo): bool =
        f.core.inProject and f.core.project.dir == job)
      proc setSystem(f: FrameInfo) =
        f.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32040")
      step("the project's system is set", setSystem, proc (f: FrameInfo): bool =
        f.core.mapCrs.isSome)
      proc loadGrid(f: FrameInfo) = f.apply Command(kind: ckLoadSurvey, paths: @[grid])
      step("a file in a projected system is loaded", loadGrid, proc (f: FrameInfo): bool =
        f.core.survey.findFile(grid) >= 0)
      proc browse(f: FrameInfo) = f.apply Command(kind: ckBrowse, paths: @[field])
      step("Files lists the folder", browse, proc (f: FrameInfo): bool =
        f.markOf("files.row a.p1").size.x > 0)
      proc loadA(f: FrameInfo) = f.apply Command(kind: ckLoadSurvey, paths: @[a])
      step("the first direct load is refused", loadA, proc (f: FrameInfo): bool = f.names(@[a]))
      step("the line names the file; nothing opens by itself", noop, proc (f: FrameInfo): bool =
        doAssert f.core.survey.findFile(a) < 0
        doAssert f.core.said("a.p1 gives latitude and longitude, and its headers name no " &
          "datum") == 1
        doAssert not f.chooserOpen, "a chooser opened by itself"
        doAssert f.markOf("files.crs.choose").size.x > 0, "no Choose system... button"
        wait > 30)
      proc loadB(f: FrameInfo) = f.apply Command(kind: ckLoadSurvey, paths: @[b])
      step("a second refused file joins the line", loadB, proc (f: FrameInfo): bool =
        doAssert not f.chooserOpen, "a chooser opened by itself"
        f.names(@[a, b]))

      press("files.crs.choose", proc (f: FrameInfo): bool = f.chooserOpen)
      step("the button opens the survey files' chooser", noop, proc (f: FrameInfo): bool =
        doAssert f.markOf("crs.surveyfiles").size.x > 0, "the window mark is not crs.surveyfiles"
        doAssert f.markOf("crs.chooser").size.x == 0, "the project's chooser opened"
        doAssert f.markOf("crs.heading The one system for a.p1 and b.r: their headers name " &
          "no datum.").size.x > 0, "the chooser does not say what the system is for"
        doAssert f.markOf("crs.geographic").size.x > 0
        doAssert f.markOf("crs.projected").size.x == 0, "it offers projected systems"
        # once the list is read, which gives a header row its button
        if f.markOf("crs.row.first").size.x == 0 or wait <= 10: return false
        doAssert f.markOf("crs.head.0").size.x == 0, "it offers a header's projected system"
        true)
      press("crs.cancel", proc (f: FrameInfo): bool = not f.chooserOpen)
      step("Cancel changes nothing", noop, proc (f: FrameInfo): bool =
        doAssert f.core.survey.findFile(a) < 0 and f.core.survey.findFile(b) < 0
        doAssert f.core.waitingForCrs == @[a, b], $f.core.waitingForCrs
        doAssert not f.chooserOpen, "the chooser opened again"
        f.names(@[a, b]) and wait > 30)
      press("files.crs.choose", proc (f: FrameInfo): bool = f.chooserOpen)
      proc focusQuery(f: FrameInfo) = f.click(f.markOf("crs.query").centre)
      step("focus the search", focusQuery, proc (f: FrameInfo): bool = true)
      proc typeQuery(f: FrameInfo) = f.typeText("4267")
      step("type a search", typeQuery, proc (f: FrameInfo): bool =
        f.markOf("crs.row.first").size.x > 0)
      step("the first row is picked", noop, proc (f: FrameInfo): bool =
        if wait == 3: f.click(f.markOf("crs.row.first").centre) # once: not a double-click
        f.markOf("crs.ok").size.x > 0 and wait > 10)
      press("crs.ok", proc (f: FrameInfo): bool = not f.chooserOpen)
      step("OK places both from the one system, and the line goes", noop,
        proc (f: FrameInfo): bool =
        f.core.placedFrom(a, "EPSG:4267") and f.core.placedFrom(b, "EPSG:4267") and
          f.core.waitingForCrs.len == 0 and f.markOf("files.crs.choose").size.x == 0)

      # Another window open when the user clicks: Project > Project settings...
      proc menuOpen(f: FrameInfo) = f.click(f.markOf("menu.Project").centre)
      step("Project > Project settings...", menuOpen, proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Project settings...")
        if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
        f.projectWindows.shown and f.markOf("project.crs").size.x > 0)
      step("the Coordinate system header is opened", noop, proc (f: FrameInfo): bool =
        if f.markOf("project.crs.change").size.x == 0 and wait mod 6 == 3:
          f.click(f.markOf("project.crs").centre)
        f.markOf("project.crs.change").size.x > 0)
      var refused = 0
      proc loadC(f: FrameInfo) =
        refused = f.core.said("Cannot load")
        f.apply Command(kind: ckLoadSurvey, paths: @[c])
      step("c.p1 is refused", loadC, proc (f: FrameInfo): bool = f.names(@[c]))
      press("files.crs.choose", proc (f: FrameInfo): bool = f.chooserOpen)
      step("the click opens this chooser, not the project's", noop, proc (f: FrameInfo): bool =
        doAssert f.markOf("crs.surveyfiles").size.x > 0
        doAssert f.markOf("crs.chooser").size.x == 0, "the project's chooser opened"
        true)
      press("crs.cancel", proc (f: FrameInfo): bool = not f.chooserOpen)
      step("the project's system stays", noop, proc (f: FrameInfo): bool =
        doAssert f.core.mapCrs.get.code == "EPSG:32040"
        f.names(@[c]) and wait > 10)

      # The project's chooser open while a load is refused: nothing is drawn into it
      let d = field / "d.p1"
      writeAngles(d)
      # (a.p1 took its place on the map)
      step("the projected file is loaded again", loadGrid, proc (f: FrameInfo): bool =
        f.core.survey.findFile(grid) >= 0)
      press("project.crs.change", proc (f: FrameInfo): bool =
        f.chooserOpen and f.markOf("crs.chooser").size.x > 0)
      proc loadD(f: FrameInfo) =
        refused = f.core.said("Cannot load")
        f.apply Command(kind: ckLoadSurvey, paths: @[d])
      step("a load is refused while that chooser is open", loadD, proc (f: FrameInfo): bool =
        f.core.said("Cannot load") > refused and wait > 20)
      step("nothing is drawn into it, nothing opens", noop, proc (f: FrameInfo): bool =
        doAssert f.markOf("crs.surveyfiles").size.x == 0, "a chooser opened by itself"
        doAssert f.markOf("crs.chooser").size.x > 0, "the project's chooser closed"
        doAssert f.markOf("crs.projected").size.x > 0, "the project's chooser lost Projected"
        doAssert f.markOf("crs.head.0").size.x > 0, "the project's chooser lost the header row"
        doAssert f.markOf("crs.heading The one system for c.p1 and d.p1: their headers " &
          "name no datum.").size.x == 0, "drawn into the project's chooser"
        doAssert f.core.waitingForCrs == @[c, d], $f.core.waitingForCrs
        true)
      press("crs.cancel", proc (f: FrameInfo): bool = not f.chooserOpen)
      step("the line names both; nothing opens", noop, proc (f: FrameInfo): bool =
        doAssert not f.chooserOpen, "a chooser opened by itself"
        f.names(@[c, d]) and wait > 30)

      let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
        configDir: some(config), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
      runSteps(steps, opts)
    echo "tguisurveycrsline: done"
else:
  proc main*() = discard

when isMainModule:
  main()
