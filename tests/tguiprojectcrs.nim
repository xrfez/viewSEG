## The Project window's coordinate-system section and its chooser, in the running
## frontend, headless, driven by real clicks:
##
## - a project with no system shows "Not set" and Choose...; the section is there in the
##   default project too, after Close;
## - Choose... opens the chooser, which asks for the list of systems (read on a job) and
##   shows it; typing "texas south central" narrows it to rows; the first row is picked and
##   OK (or a double-click on the row) sets the project's system through `ckProjectCrs`
##   (the section then names it); the chooser holds no system of its own;
## - the chooser draws the grids line (`crs.grids`), the folders and their file counts;
## - Clear takes the system away (the section says "Not set" again);
##
## - a survey file whose headers state a system gets a row in the chooser (`crs.head.0`); the
##   system is not set before Use, and Use sets it through `ckProjectCrs`.
##
## Without the coordinate library (-d:noCoords) the steps up to "the list is asked for and read"
## run and the rest is left out: they wait for a list that no build without the library reads.
## With that cut removed, a -d:noCoords build failed with "the list is asked for and read did not
## happen".
##
## Screenshots go to the folder named by VIEWSEG_SCREENSHOTS when it is set.
##
## Seen to fail: with the section's Clear sending nothing, "Clear takes the system away" did
## not happen; with the chooser's OK sending the code of the first
## row instead of the picked one, "the picked system is the project's" failed.
## With the proposal row's Use sending nothing, "Use sets the project's system" failed.
## Without the proposal row's tooltip, "the Use tooltip matches the named read" did not happen.
## With the search tooltip left off, "the search tooltip is the table's explain" did not happen.
## With the chooser counting and creating grids on the UI thread, faultyfs reported both.
## Skipping the refresh on reopen left the old count. Skipping it on a project switch
## indexed past the new rows. Leaving the mkdir button enabled queued a second request.
## Polling the folder job inside the popup lost the launch on close. Replacing the
## request on reopen cancelled the pending launch. Keeping the old project request
## launched its folder after the user switched projects.
## Dropping a mkdir refusal when the chooser closed left no reason in Messages.
## Double-clicking a row closed the chooser without clearing its visible-frame marker,
## so a later mkdir refusal disappeared from Messages.
## Long program paths above the open button hid it in the grid list's scroll area.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Coordinate system section drawn without its collapsing header, "the Coordinate system rows
## are drawn before the header is opened" failed.
## Without the placeholder, "crs.cancel moved in empty" failed when the table appeared.

import std/[assertions, importutils, math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[coords, crsdocs, crsrows, geometry, inbox, jobs, state]
from viewSEG/core/app/crsstate import catalogJob
import viewSEG/platform/paths
import viewSEG/ui/imgui/[app, projectwindow]
from viewSEG/ui/imgui/outputwindow import fileUrl
import viewSEG/view/theme
import utils/[crstips, faultyfs, fixtures, folderlaunch, waiting]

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

proc gridRefusals(st: AppState; reason: string): int =
  for e in st.log:
    if e.source == "grid folders" and reason in e.text:
      inc result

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

var catalogGate: Gate

proc holdCatalog(ctx: JobContext) {.gcsafe.} =
  discard ctx.progress(1, 2)
  catalogGate.waitAt(ctx)

proc catalogReply(f: FrameInfo; problem = "") =
  privateAccess(AppState)
  f.core.inbox.poster.post Msg(kind: mkCrsCatalog, job: f.core.crs.catalogJob,
    catalogProblem: problem)

proc checkChooser() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    let job = fx.dir / "jobs" / "job"
    let grids = job / "grids"
    let refusal = osErrorMsg(OSErrorCode(5)).splitLines[0]
    createDir(fx.dir / "field")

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
      step("Project > Project settings...", menuOpen, proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Project settings...")
        if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
        f.projectWindows.shown and then(f))

    proc heldCreate(folder: string) =
      var writes = 0
      step("stall creation of the grids folder", proc (f: FrameInfo) =
        writes = calls(foWrite, folder)
        fault(folder, fkHang, {foWrite}), proc (f: FrameInfo): bool = true)
      press("crs.grids.open", proc (f: FrameInfo): bool = calls(foWrite, folder) > writes)
      press("crs.cancel", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x == 0)
    proc finishedCreate(f: FrameInfo): bool =
      for job in f.core.jobs.active:
        if job.spec.title == "Make the project grids folder": return false
      true
    when canCaptureFolderLaunches:
      proc finishCreate(folder: string; expected: seq[string]; message: string) =
        step("the held grids folder job finishes", proc (f: FrameInfo) = release(folder),
          finishedCreate)
        step(message, noop, proc (f: FrameInfo): bool =
          doAssert folderLaunches == expected, message & ": " & $folderLaunches
          true)

    # the start's project (the default) opens first: a project made meanwhile is refused
    step("the program is up", noop, proc (f: FrameInfo): bool =
      f.markOf("menu.Project").size.x > 0 and f.core.inProject)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    step("a project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job)
    openWindow(proc (f: FrameInfo): bool = f.markOf("project.crs").size.x > 0)
    var looks = 0
    step("the Coordinate system header is opened", noop, proc (f: FrameInfo): bool =
      # the section folds like QC limits: its rows are not drawn until the header is opened
      inc looks
      let rows = f.markOf("project.crs.change").size.x > 0
      if looks == 1:
        doAssert not rows, "the Coordinate system rows are drawn before the header is opened"
      let head = f.markOf("project.crs")
      if not rows and looks mod 6 == 1: f.click(head.centre)
      rows)
    step("the section says Not set", noop, proc (f: FrameInfo): bool =
      doAssert f.core.mapCrs.isNone
      doAssert f.markOf("project.crs.clear").size.x == 0, "Clear with no system"
      shot("1-none", f)
      true)
    const buttons = ["crs.cancel", "crs.grids.open", "crs.ok", "crs.projected",
      "crs.geographic", "crs.deprecated"]
    var positions: array[buttons.len, Rect]
    proc checkButtons(f: FrameInfo; name: string) =
      shot(name, f)
      for i, mark in buttons:
        let rect = f.markOf(mark)
        doAssert rect == positions[i], mark & " moved in " & name & " from " &
          $positions[i] & " to " & $rect

    step("watch the grids folder", proc (f: FrameInfo) =
      catalogGate.close()
      discard f.core.jobs.submit(JobSpec(title: "Hold catalog", lane: jlInteractive), holdCatalog)
      faultyfs.install()
      fault(grids, fkHang, {foStat}), proc (f: FrameInfo): bool = true)
    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    # ImGui measures the popup hidden before centring it. This is its first visible frame.
    step("remember the buttons while loading", proc (f: FrameInfo) =
      doAssert f.core.crsCatalog.status == catLoading
      for i, mark in buttons:
        positions[i] = f.markOf(mark)
        doAssert positions[i].size.x > 0, mark & " is missing"
      shot("loading", f), proc (f: FrameInfo): bool = true)
    step("the search tooltip is the table's explain", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("crs.query").centre), proc (f: FrameInfo): bool =
      let text = crsDocs(f.core)[crsQuery].explain
      f.markOf("crs.query.tip:" & text).size.x > 0)
    step("the count waits for the drive", noop, proc (f: FrameInfo): bool =
      if hung() == 0: return false
      doAssert f.markOf("crs.grids.counting").size.x > 0, "show counting while the drive waits"
      release(grids)
      true)
    # Supply both replies while the real job is queued, then let it fill the list.
    step("the library is unavailable", proc (f: FrameInfo) =
      f.catalogReply("coordinate library unavailable"), proc (f: FrameInfo): bool =
      result = f.core.crsCatalog.status == catUnavailable
      if result: checkButtons(f, "unavailable"))
    step("the catalog is empty", proc (f: FrameInfo) =
      f.catalogReply(), proc (f: FrameInfo): bool =
      result = f.core.crsCatalog.status == catReady and f.core.crsCatalog.rows.len == 0
      if result: checkButtons(f, "empty"))
    step("the list is asked for and read", proc (f: FrameInfo) =
      catalogGate.open(), proc (f: FrameInfo): bool =
      result = f.markOf("crs.row.first").size.x > 0 and f.markOf("crs.grids").size.x > 0 and
        f.markOf("crs.grids.counting").size.x == 0
      if result: checkButtons(f, "listed"))
    step("the search finds nothing", proc (f: FrameInfo) =
      f.typeText("zzzznomatch"), proc (f: FrameInfo): bool =
      result = f.markOf("crs.row.first").size.x == 0
      if result: checkButtons(f, "no-match"))
    press("crs.cancel", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x == 0)
    press("project.crs.change", proc (f: FrameInfo): bool =
      f.markOf("crs.row.first").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
    step("the drive holds mkdir", proc (f: FrameInfo) = fault(grids, fkHang, {foWrite}),
      proc (f: FrameInfo): bool = true)
    press("crs.grids.open", proc (f: FrameInfo): bool = calls(foWrite, grids) > 0)
    step("another click while mkdir waits", proc (f: FrameInfo) =
      f.click(f.markOf("crs.grids.open").centre), proc (f: FrameInfo): bool =
      for job in f.core.jobs.active:
        if job.spec.title == "Make the project grids folder":
          doAssert not job.cancelRequested, "one mkdir request while the button is pending"
      fault(grids, fkFail, {foWrite})
      true)
    step("the chooser gives the refused mkdir reason", noop, proc (f: FrameInfo): bool =
      f.markOf("crs.grids.problem").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
    step("the chooser uses no file system calls on the UI thread", noop, proc (f: FrameInfo): bool =
      doAssert calls(foWrite, grids) == 1, "one mkdir request while the button is pending"
      doAssert f.core.gridRefusals("") == 0, "an open chooser shows the refusal itself"
      for call in uiCalls():
        doAssert not call.endsWith("/grids") and not call.endsWith("\\grids"),
          "called on the UI thread: " & call
      true)
    heldCreate(grids)
    step("mkdir is refused with the Project chooser closed", proc (f: FrameInfo) =
      fault(grids, fkFail, {foWrite}), finishedCreate)
    step("Messages keeps the closed Project chooser's refusal", noop, proc (f: FrameInfo): bool =
      doAssert f.core.gridRefusals(refusal) == 1 and f.core.gridRefusals("") == 1,
        "Messages must show the closed Project chooser's mkdir refusal exactly once"
      when canCaptureFolderLaunches: doAssert folderLaunches.len == 0
      true)
    press("project.crs.change", proc (f: FrameInfo): bool =
      f.markOf("crs.grids.open").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
    var doubleClickGrids: string
    var doubleClickWrites = 0
    step("stall creation before double-clicking a row", proc (f: FrameInfo) =
      doubleClickGrids = f.core.gridFolders[0]
      doubleClickWrites = calls(foWrite, doubleClickGrids)
      fault(doubleClickGrids, fkHang, {foWrite}), proc (f: FrameInfo): bool = true)
    press("crs.grids.open", proc (f: FrameInfo): bool =
      calls(foWrite, doubleClickGrids) > doubleClickWrites)
    step("double-click a row while mkdir waits", noop, proc (f: FrameInfo): bool =
      if wait mod 8 == 3 or wait mod 8 == 4: f.click(f.markOf("crs.row.first").centre)
      if igIsMouseDoubleClicked_Nil(0):
        fault(doubleClickGrids, fkFail, {foWrite})
        doAssert waitUntil(finishedCreate(f)), "the held mkdir refusal should finish"
        true
      else:
        false)
    step("Messages keeps the double-clicked chooser's refusal", noop,
      proc (f: FrameInfo): bool =
      if wait < 3: return false
      doAssert f.core.mapCrs.isSome and f.markOf("crs.query").size.x == 0,
        "the double-click should close the chooser"
      doAssert f.core.gridRefusals(refusal) == 2,
        "Messages must show the double-clicked chooser's mkdir refusal exactly once: " &
          $f.core.gridRefusals(refusal)
      true)
    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    when canCaptureFolderLaunches:
      heldCreate(grids)
      finishCreate(grids, @[fileUrl(grids)], "the closed project chooser opens the folder")
      press("project.crs.change", proc (f: FrameInfo): bool =
        f.markOf("crs.grids.open").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
      heldCreate(grids)
      press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
      finishCreate(grids, @[fileUrl(grids), fileUrl(grids)],
        "reopening the chooser keeps its pending folder launch")
    step("focus the search after making the folder", proc (f: FrameInfo) =
      f.click(f.markOf("crs.query").centre), proc (f: FrameInfo): bool = true)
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
    var statsBeforeReopen = 0
    step("remember how often the folder was read", proc (f: FrameInfo) =
      statsBeforeReopen = calls(foStat, grids), proc (f: FrameInfo): bool = true)
    press("project.crs.change", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x > 0)
    step("the proposal row is drawn", noop, proc (f: FrameInfo): bool =
      doAssert f.core.mapCrs.isNone, "the system was set before Use"
      if f.markOf("crs.head.0").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0:
        doAssert calls(foStat, grids) > statsBeforeReopen, "reopening asks for fresh grid counts"
        shot("5-proposal", f)
        true
      else: false)
    var useTip = ""
    step("the Use tooltip matches the named read", proc (f: FrameInfo) =
      useTip = f.crsTipMark("crs.use", "crs.head.0")
      f.moveMouse(f.markOf("crs.head.0").centre), proc (f: FrameInfo): bool =
      f.markOf(useTip).size.x > 0)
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
    press("project.crs.change", proc (f: FrameInfo): bool =
      f.markOf("crs.grids").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
    proc closeJob(f: FrameInfo) =
      fault(f.core.defaultProjectDir / "grids", fkHang, {foStat})
      f.apply Command(kind: ckCloseProject)
    step("the project changes while the chooser is open", closeJob, proc (f: FrameInfo): bool =
      if f.core.project.dir != f.core.defaultProjectDir: return false
      doAssert f.markOf("crs.grids.counting").size.x > 0, "switching projects refreshes the counts"
      release(f.core.defaultProjectDir / "grids")
      true)
    press("crs.cancel", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x == 0)
    step("in the default project the section is there", noop, proc (f: FrameInfo): bool =
      f.markOf("project.crs.change").size.x > 0)
    when canCaptureFolderLaunches:
      press("project.crs.change", proc (f: FrameInfo): bool =
        f.markOf("crs.grids.open").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
      var defaultGrids: string
      step("stall the default project's folder creation", proc (f: FrameInfo) =
        defaultGrids = f.core.gridFolders[0]
        fault(defaultGrids, fkHang, {foWrite}), proc (f: FrameInfo): bool = true)
      press("crs.grids.open", proc (f: FrameInfo): bool = calls(foWrite, defaultGrids) > 0)
      press("crs.cancel", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x == 0)
      proc reopenJob(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: job)
      step("switch projects while the closed chooser waits", reopenJob,
        proc (f: FrameInfo): bool = f.core.project.dir == job)
      step("the default project's folder job finishes", proc (f: FrameInfo) = release(defaultGrids),
        proc (f: FrameInfo): bool =
        for job in f.core.jobs.active:
          if job.spec.title == "Make the project grids folder": return false
        true)
      step("the old project's folder stays closed", noop, proc (f: FrameInfo): bool =
        doAssert folderLaunches == @[fileUrl(grids), fileUrl(grids)],
          "a reply for the previous project is dropped: " & $folderLaunches
        true)

    var departedGrids: string
    var departedWrites = 0
    press("project.crs.change", proc (f: FrameInfo): bool =
      f.markOf("crs.grids.open").size.x > 0 and f.markOf("crs.grids.counting").size.x == 0)
    step("stall creation for the project about to close", proc (f: FrameInfo) =
      departedGrids = f.core.gridFolders[0]
      departedWrites = calls(foWrite, departedGrids)
      fault(departedGrids, fkHang, {foWrite}), proc (f: FrameInfo): bool = true)
    press("crs.grids.open", proc (f: FrameInfo): bool = calls(foWrite, departedGrids) > departedWrites)
    press("crs.cancel", proc (f: FrameInfo): bool = f.markOf("crs.query").size.x == 0)
    proc leaveBeforeRefusal(f: FrameInfo) =
      if f.core.project.dir == job: f.apply Command(kind: ckCloseProject)
      else: f.apply Command(kind: ckOpenProject, projectPath: job)
    step("leave the project before the refusal", leaveBeforeRefusal,
      proc (f: FrameInfo): bool = f.core.inProject and f.core.gridFolders[0] != departedGrids)
    step("mkdir is refused for the project left behind", proc (f: FrameInfo) =
      fault(departedGrids, fkFail, {foWrite}), finishedCreate)
    step("Messages has no refusal for the old project", noop, proc (f: FrameInfo): bool =
      doAssert f.core.gridRefusals(refusal) == 2,
        "a refusal for the previous project must be dropped"
      true)

    when not HaveCoords:
      # Without the library no list comes: the steps up to the one that asks for it need none.
      var cut = 0
      while steps[cut].name != "the list is asked for and read":
        inc cut
      steps.setLen cut

    var pathContext = currentContext()
    pathContext.appDir = fx.dir / repeat("program-", 20) / "bin"
    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), pathContext: some(pathContext), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    try:
      when canCaptureFolderLaunches:
        folderLaunches.setLen 0
        captureFolderLaunches = true
      runSteps(steps, opts)
    finally:
      when canCaptureFolderLaunches: captureFolderLaunches = false
      catalogGate.open()
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
  echo "tguiprojectcrs: done"

proc main*() =
  ## Checks the coordinate-system section and its chooser. Without the coordinate library only
  ## the steps before the list are run.
  checkChooser()

when isMainModule:
  main()
