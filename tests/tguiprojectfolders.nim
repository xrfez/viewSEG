## The Project window's Data folders section: each folder's row, a missing folder's too, has a
## Remove button that takes it off the project's list (no confirmation, nothing on disk
## touched), in the running frontend, headless, with real clicks. A row's buttons come before
## its path, so a long path runs on to the right and cannot push them out of the window: the
## data folders here have paths of 120 characters and more, and every button of every row
## lies inside the window.
##
## Removing a data folder keeps the remembered last folder with its folder. The project keeps
## that folder as "N|rest". When it pointed into the removed folder it is forgotten, so the
## next open lists the first data folder, as when none is remembered. When it pointed past
## the removed folder its index drops by one. Nothing on disk is touched. The star and Remove
## both send `ckProjectFolder` `faRemove`; this sends that command, quits and reopens.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Remove button sending nothing, "Remove on the listed folder did not
## happen"; with it sending the add instead of the removal, the same; with the missing
## folder's row drawn without the button, "the missing folder's Remove is not shown" failed;
## with the index left as it was, listing A/day, removing A, quitting and reopening listed
## B/day. With a row's path drawn before its buttons, "the button project.folder.remove.0
## is outside the window".

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[command, geometry, project, settings, state]
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[fixtures, tiffwrite, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func inside(r, w: Rect): bool =
  ## Whether `r` was drawn and lies wholly in `w`.
  r.size.x > 0 and r.pos.x >= w.pos.x and r.pos.y >= w.pos.y and
    r.pos.x + r.size.x <= w.pos.x + w.size.x and r.pos.y + r.size.y <= w.pos.y + w.size.y

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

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
        discard f.savePng(getTempDir() / "tguiprojectfolders-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc lastFolderFollows(root: string; names: seq[string]; listAt, removeAt, expectAt: int;
    expectDay: bool) =
  ## Data folders `names`, each holding day/. Lists `names[listAt]/day`, removes
  ## `names[removeAt]`, quits and reopens: Files lists `names[expectAt]`, or its day/.
  let config = root / "cfg-" & $listAt & "-" & $removeAt
  createDir(config)
  var folders: seq[string] = @[]
  for n in names:
    createDir(root / n / "day")
    folders.add canonical(root / n)
  let proj = root / "job-" & $listAt & "-" & $removeAt
  let listed = folders[listAt] / "day"
  let expect = if expectDay: folders[expectAt] / "day" else: folders[expectAt]
  block listedIt:
    var st = initAppState()
    st.keepSettingsIn(config, loadSettings(config / "settings.nif"))
    st.apply Command(kind: ckNewProject, projectPath: proj, projectName: "Job",
      dataFolders: folders)
    doAssert st.settle(st.inProject and st.project.folders.len == names.len and
      st.project.folders[0].state == psFound), "the data folders were not found"
    st.apply Command(kind: ckBrowse, paths: @[listed])
    doAssert st.settle(st.fileList.folder == listed and not st.fileList.scanning and
      st.project.doc.lastFolder == $listAt & "|day"),
      "remembered " & st.project.doc.lastFolder & " listed " & st.fileList.folder
    st.apply Command(kind: ckProjectFolder, folderAction: faRemove,
      folderPath: folders[removeAt])
    doAssert st.settle(st.project.doc.data.len == names.len - 1)
    doAssert dirExists(folders[removeAt] / "day"), "the folder's files were touched"
    discard st.shutdown()
  block reopened:
    var st = initAppState()
    st.keepSettingsIn(config, loadSettings(config / "settings.nif"))
    st.apply Command(kind: ckOpenProject, projectPath: proj)
    doAssert st.settle(st.inProject and not st.fileList.scanning), "the project did not reopen"
    doAssert st.fileList.folder == expect,
      "the reopen lists " & st.fileList.folder & ", not " & expect
    discard st.shutdown()

proc main*() =
  withFixtures fx:
    # pointed into the removed folder: forgotten, so the first data folder, not its day/
    lastFolderFollows(fx.dir, @["alpha", "beta"], 0, 0, 1, false)
    # pointed past the removed folder: the index follows, so the same day/ is listed
    lastFolderFollows(fx.dir, @["alpha", "beta", "gamma"], 1, 0, 1, true)
    # pointed before the removed folder: the index stays
    lastFolderFollows(fx.dir, @["alpha", "beta"], 0, 1, 0, true)
    let config = fx.dir / "config"
    createDir(config)
    let job = fx.dir / "jobs" / "job"
    # paths no window is wide enough for, whatever the temporary folder is called, and a
    # short one
    let far = fx.dir / "a-survey-with-a-long-name".repeat(4) / "acquisition-of-the-north-block"
    let (kept, gone, near) = (far / "field", far / "gone", fx.dir / "near")
    doAssert kept.len >= 120 and gone.len >= 120
    for d in [kept, gone, near]: createDir(d)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    writeFile(kept / "keep.txt", "not touched")

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
    proc press(name, mark: string; then: proc (f: FrameInfo): bool) =
      ## Clicks `mark` again every few frames until `then` holds.
      step(name, noop, proc (f: FrameInfo): bool =
        let r = f.markOf(mark)
        if r.size.x > 0 and not then(f) and wait mod 6 == 3: f.click(r.centre)
        then(f))

    step("the program is up", noop, proc (f: FrameInfo): bool =
      f.markOf("menu.Project").size.x > 0 and f.core.inProject)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[kept, gone, near])
    step("the project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job and f.core.project.doc.data.len == 3)
    proc menuOpen(f: FrameInfo) = f.click(f.markOf("menu.Project").centre)
    step("Project > Project settings...", menuOpen, proc (f: FrameInfo): bool =
      let it = f.markOf("menu.Project settings...")
      if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown and f.has("project.folder.remove.1"))
    proc closeAndGo(f: FrameInfo) =
      f.apply Command(kind: ckCloseProject)
      removeDir(gone)
    step("a folder is gone, the project closed", closeAndGo, proc (f: FrameInfo): bool =
      f.core.project.dir != job)
    proc reopen(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: job)
    step("the project is opened again", reopen, proc (f: FrameInfo): bool =
      f.core.project.dir == job and f.core.project.folders.len == 3 and
        f.core.project.folders[1].state == psMissing and
        f.core.project.folders[2].state == psFound and f.has("project.locate.1"))
    step("the missing folder has its Remove", noop, proc (f: FrameInfo): bool =
      doAssert f.has("project.folder.remove.1"), "the missing folder's Remove is not shown"
      true)
    step("every row's buttons are inside the window", noop, proc (f: FrameInfo): bool =
      let window = f.markOf("project")
      for mark in ["project.folder.remove.0", "project.folder.list.0", "project.folder.remove.1",
          "project.locate.1", "project.folder.remove.2", "project.folder.list.2"]:
        doAssert f.markOf(mark).inside(window), "the button " & mark &
          " is outside the window: " & $f.markOf(mark) & " in " & $window
      if shots.len > 0:
        doAssert f.savePng(shots / "tguiprojectfolders-rows.png"), "the rows' picture"
      true)
    press("Remove on the listed folder", "project.folder.remove.0", proc (f: FrameInfo): bool =
      f.core.project.doc.data.len == 2)
    step("the folder is off the list only", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.data[0].absolute == gone, "the wrong folder was removed"
      doAssert fileExists(kept / "keep.txt"), "the folder's files were touched"
      true)
    press("Remove on the missing folder", "project.folder.remove.0", proc (f: FrameInfo): bool =
      f.core.project.doc.data.len == 1)
    step("the short folder is the one left", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.data[0].absolute == near, "the wrong folder was removed"
      true)

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
  echo "tguiprojectfolders: done"

when isMainModule:
  main()
