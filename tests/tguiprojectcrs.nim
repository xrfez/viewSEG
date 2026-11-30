## The Project window's coordinate-system section and its chooser, in the running
## frontend, headless, driven by real clicks:
##
## - a project with no system shows "Not set" and Choose...; the section is there with no
##   project open too (for this run);
## - Choose... opens the chooser, which asks for the list of systems (read on a job) and
##   shows it; typing "texas south central" narrows it to rows; the first row is picked and
##   OK (or a double-click on the row) sets the project's system through `ckProjectCrs`
##   (the section then names it); the chooser holds no system of its own;
## - the chooser draws the grids line (`crs.grids`), the folders and their file counts;
## - Clear takes the system away (the section says "Not set" again);
## - a read-only project shows the section dimmed (the buttons' tooltip says why), its buttons
##   do nothing when clicked, and a system sent anyway is refused in words and not set.
##
## - a survey file whose headers state a system gets a row in the chooser (`crs.head.0`); the
##   system is not set before Use, and Use sets it through `ckProjectCrs`.
##
## Screenshots go to the folder named by VIEWSEG_SCREENSHOTS when it is set.
##
## Seen to fail: with the section's Clear sending nothing, "Clear takes the system away" did
## not happen; with the buttons not disabled for a read-only project, "the chooser stayed
## shut in a read-only project" failed; with the chooser's OK sending the code of the first
## row instead of the picked one, "the picked system is the project's" failed.
## With the proposal row's Use sending nothing, "Use sets the project's system" failed.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[crsrows, geometry, state]
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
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

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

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
        discard f.savePng(getTempDir() / "tguiprojectcrs-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    let job = fx.dir / "jobs" / "job"
    let held = fx.dir / "held"
    createDir(fx.dir / "field")

    # Another instance holds a project with a system, so the window opens it read-only.
    var owner = initAppState()
    owner.rememberFilesIn(fx.dir / "owner-config")
    owner.apply Command(kind: ckNewProject, projectPath: held)
    doAssert waitUntil((discard owner.drainInbox(); owner.inProject))
    owner.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
    doAssert waitUntil((discard owner.drainInbox(); owner.mapCrs.isSome))
    owner.flushFiles()

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shot(name: string; f: FrameInfo) =
      if shots.len > 0: discard f.savePng(shots / (name & ".png"))
    proc press(mark: string; then: proc (f: FrameInfo): bool) =
      step("click " & mark, noop, proc (f: FrameInfo): bool =
        let r = f.markOf(mark)
        if r.size.x > 0 and wait mod 6 == 3: f.click(r.centre)
        then(f))
    proc openWindow(then: proc (f: FrameInfo): bool) =
      proc menuOpen(f: FrameInfo) = f.click(f.markOf("menu.Project").centre)
      step("Project > Project...", menuOpen, proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Project...")
        if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
        f.projectWindows.shown and then(f))

    step("the program is up", noop, proc (f: FrameInfo): bool = f.markOf("menu.Project").size.x > 0)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    step("a project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job)
    openWindow(proc (f: FrameInfo): bool = f.markOf("project.crs.change").size.x > 0)
    step("the section says Not set", noop, proc (f: FrameInfo): bool =
      doAssert f.core.mapCrs.isNone
      doAssert f.markOf("project.crs.clear").size.x == 0, "Clear with no system"
      shot("1-none", f)
      true)
    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    step("the list is asked for and read", noop, proc (f: FrameInfo): bool =
      f.core.crsCatalog.status == catReady and f.markOf("crs.grids").size.x > 0 and
        wait > 3) # the grids line is drawn
    proc typeQuery(f: FrameInfo) = f.typeText("texas south central")
    step("type a search", typeQuery, proc (f: FrameInfo): bool =
      f.markOf("crs.row.first").size.x > 0)
    var firstCode = ""
    step("the first row is picked", noop, proc (f: FrameInfo): bool =
      let r = f.markOf("crs.row.first")
      if wait == 3: f.click(r.centre) # once: a second click soon after would be a double-click
      f.markOf("crs.ok").size.x > 0 and wait > 10)
    step("OK is clicked", noop, proc (f: FrameInfo): bool =
      if wait == 3: shot("3-chooser", f)
      if wait mod 6 == 3 and f.markOf("crs.ok").size.x > 0: f.click(f.markOf("crs.ok").centre)
      let c = f.core.mapCrs
      if c.isSome: firstCode = c.get.code
      c.isSome and f.markOf("crs.query").size.x == 0)
    step("the picked system is the project's", noop, proc (f: FrameInfo): bool =
      let c = f.core.mapCrs.get
      doAssert "Texas South Central" in c.name and c.code.startsWith("EPSG:"), c.name
      doAssert f.core.project.doc.crs.get.code == firstCode
      f.markOf("project.crs.clear").size.x > 0 and wait > 5)
    step("the section names it", noop, proc (f: FrameInfo): bool =
      shot("2-set", f)
      true)
    press("project.crs.clear", proc (f: FrameInfo): bool = f.core.mapCrs.isNone)
    step("Clear takes the system away", noop, proc (f: FrameInfo): bool =
      f.core.project.doc.crs.isNone and f.markOf("project.crs.clear").size.x == 0)

    # A survey file whose headers state a system: the chooser proposes it, and Use sets it.
    let landSps = currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.s"
    proc loadLand(f: FrameInfo) = f.apply Command(kind: ckLoadSurvey, paths: @[landSps])
    step("a survey file is loaded", loadLand, proc (f: FrameInfo): bool =
      f.core.survey.findFile(canonical(landSps)) >= 0)
    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    step("the proposal row is drawn", noop, proc (f: FrameInfo): bool =
      doAssert f.core.mapCrs.isNone, "the system was set before Use"
      if f.markOf("crs.head.0").size.x > 0 and wait > 5:
        shot("5-proposal", f)
        true
      else: false)
    step("Use sets the project's system", noop, proc (f: FrameInfo): bool =
      if wait mod 6 == 3 and f.markOf("crs.head.0").size.x > 0:
        f.click(f.markOf("crs.head.0").centre)
      let c = f.core.mapCrs
      c.isSome and c.get.code == "EPSG:2278" and f.markOf("crs.query").size.x == 0)
    press("project.crs.clear", proc (f: FrameInfo): bool = f.core.mapCrs.isNone)

    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    proc typeAgain(f: FrameInfo) = f.typeText("texas south central")
    step("type the search again", typeAgain, proc (f: FrameInfo): bool =
      f.markOf("crs.row.first").size.x > 0)
    step("a double-click on a row accepts it", noop, proc (f: FrameInfo): bool =
      if wait mod 8 == 3 or wait mod 8 == 4: f.click(f.markOf("crs.row.first").centre)
      let c = f.core.mapCrs
      c.isSome and "Texas South Central" in c.get.name and f.markOf("crs.query").size.x == 0)
    press("project.crs.clear", proc (f: FrameInfo): bool = f.core.mapCrs.isNone)
    proc closeJob(f: FrameInfo) = f.apply Command(kind: ckCloseProject)
    step("the project is closed", closeJob, proc (f: FrameInfo): bool = not f.core.inProject)
    step("with no project open the section is there", noop, proc (f: FrameInfo): bool =
      f.markOf("project.crs.change").size.x > 0)
    proc openHeld(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: held)
    step("the read-only project is opened", openHeld, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.readOnly and f.core.mapCrs.isSome and
        f.markOf("project.crs.change").size.x > 0)
    step("the change button is clicked and nothing opens", noop, proc (f: FrameInfo): bool =
      if wait mod 6 == 3: f.click(f.markOf("project.crs.change").centre)
      doAssert f.markOf("crs.query").size.x == 0, "the chooser opened in a read-only project"
      wait > 30)
    proc clearHeld(f: FrameInfo) =
      shot("4-read-only", f)
      f.apply Command(kind: ckProjectCrs, crsCode: "")
    step("a clear is refused in words", clearHeld, proc (f: FrameInfo): bool =
      f.core.said("is read-only") and f.core.mapCrs.get.code == "EPSG:32140")

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
    discard owner.shutdown()
  echo "tguiprojectcrs: done"

when isMainModule:
  main()
