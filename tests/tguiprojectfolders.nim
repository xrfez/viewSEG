## The Project window's Data folders section: each folder's row, a missing folder's too, has a
## Remove button that takes it off the project's list (no confirmation, nothing on disk
## touched), in the running frontend, headless, with real clicks.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Remove button sending nothing, "Remove on the listed folder did not
## happen"; with it sending the add instead of the removal, the same; with the missing
## folder's row drawn without the button, "the missing folder's Remove is not shown" failed.

import std/[math, monotimes, options, os]
import viewSEG/core/[command, geometry, project, state]
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[fixtures, tiffwrite, waiting]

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

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let job = fx.dir / "jobs" / "job"
    let (kept, gone) = (fx.dir / "field", fx.dir / "gone")
    createDir(kept)
    createDir(gone)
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
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[kept, gone])
    step("the project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job and f.core.project.doc.data.len == 2)
    proc menuOpen(f: FrameInfo) = f.click(f.markOf("menu.Project").centre)
    step("Project > Project...", menuOpen, proc (f: FrameInfo): bool =
      let it = f.markOf("menu.Project...")
      if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown and f.has("project.folder.remove.1"))
    proc closeAndGo(f: FrameInfo) =
      f.apply Command(kind: ckCloseProject)
      removeDir(gone)
    step("a folder is gone, the project closed", closeAndGo, proc (f: FrameInfo): bool =
      f.core.project.dir != job)
    proc reopen(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: job)
    step("the project is opened again", reopen, proc (f: FrameInfo): bool =
      f.core.project.dir == job and f.core.project.folders.len == 2 and
        f.core.project.folders[1].state == psMissing and f.has("project.locate.1"))
    step("the missing folder has its Remove", noop, proc (f: FrameInfo): bool =
      doAssert f.has("project.folder.remove.1"), "the missing folder's Remove is not shown"
      true)
    press("Remove on the listed folder", "project.folder.remove.0", proc (f: FrameInfo): bool =
      f.core.project.doc.data.len == 1)
    step("the folder is off the list only", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.data[0].absolute == gone, "the wrong folder was removed"
      doAssert fileExists(kept / "keep.txt"), "the folder's files were touched"
      true)
    press("Remove on the missing folder", "project.folder.remove.0", proc (f: FrameInfo): bool =
      f.core.project.doc.data.len == 0)

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
  echo "tguiprojectfolders: done"

when isMainModule:
  main()
