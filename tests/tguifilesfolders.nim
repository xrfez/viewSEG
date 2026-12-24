## The Files window's folder rows and data folder star, headless, with real clicks and keys.
## The folders are rows above the files and the footer counts files only; a double-click lists
## one, a single click does not, Enter on the row does; Tab reaches the first folder when no
## file of the list is shown; Home stays among the files; the up button goes back. The star
## adds the folder listed to the project (filled then, kept in project.nif, listed in the
## Project window), a click on the filled star removes it again; it is off, with the reason, for the project's own folder and for chosen
## files, and a click there adds nothing.
##
## Seen to fail: with the folder rows not drawn, "files.subfolder day2 is not shown"; with a
## single click listing the folder, "a double-click lists the folder did not happen"; with
## no Tab stop on the first folder, "Tab, then Enter, lists the folder did not happen"; with
## Enter ignored, "Enter lists the folder did not happen"; with the star's button not
## disabled, "a refused star sent the add"; with a filled star sending the add instead of the removal, "a filled star
## removes it did not happen"; with a filled star dimmed, "the star is grey"; with no reason for
## chosen files, "chosen files did not happen"; with rows for two folders listed at once,
## "folder rows of two folders". Sending another browse on Refresh probed the chosen
## files again.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves filesfolders.png there.

import std/[assertions, math, monotimes, options, os, sequtils, strutils]
import viewSEG/core/[geometry, project, state]
import viewSEG/view/[filetable, theme]
import viewSEG/ui/imgui/app
import utils/[fixtures, vibfiles, waiting]

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0

proc at(f: FrameInfo; mark: string): Vec2 =
  doAssert f.has(mark), mark & " is not shown"
  f.markOf(mark).centre

proc click(f: FrameInfo; p: Vec2) =
  f.moveMouse(p)
  f.pressMouse(p, true)
  f.pressMouse(p, false)

proc press(f: FrameInfo; key: SimKey) =
  f.pressKey(key, true)
  f.pressKey(key, false)

proc listed(f: FrameInfo; folder: string): bool =
  f.core.fileList.folder == folder and not f.core.fileList.scanning

proc main*() =
  withFixtures fx:
    let top = fx.dir / "survey day"
    let day2 = top / "day2"
    createDir(day2 / "inner")
    createDir(top / "day10")
    copyFile(fx.vibPlainSegy(), top / "a.sgy")
    copyFile(fx.vibPlainSegy(), day2 / "b.sgy")
    let only = fx.dir / "only"
    createDir(only / "line1")
    createDir(fx.dir / "field")
    let job = fx.dir / "Job"
    const holds = "a project's data folder cannot hold the project, nor be inside it"
    const chosenFiles = "The list holds chosen files, not a folder"
    const AlreadyWords = " is a data folder of the project already"
    var steps: seq[Step]
    var step0 = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc browse(paths: seq[string]): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) = f.apply Command(kind: ckBrowse, paths: paths)
    proc newJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    proc doubleClickDay2(f: FrameInfo) =
      let p = f.at("files.subfolder day2")
      f.moveMouse(p)
      for down in [true, false, true, false]: f.pressMouse(p, down)

    step("a project", newJob, proc (f: FrameInfo): bool =
      f.core.project.dir == job and f.core.projectOpening.len == 0 and not f.core.fileList.scanning)
    step("list the folder", browse(@[top]), proc (f: FrameInfo): bool =
      result = f.listed(top) and f.has("files.row a.sgy")
      if result:
        let (two, ten, file) = (f.at("files.subfolder day2"), f.at("files.subfolder day10"),
          f.at("files.row a.sgy"))
        doAssert two.y < ten.y and ten.y < file.y, "the folders lead, in natural order"
        let words = "files.footer.text " & fileCountWords(1, 0, 0, true)
        doAssert f.has(words), "the footer counts files only"
        if shots.len > 0: doAssert f.savePng(shots / "filesfolders.png"))
    step("a double-click lists the folder", doubleClickDay2,
      proc (f: FrameInfo): bool = f.listed(day2) and f.has("files.row b.sgy"))
    step("show its file", proc (f: FrameInfo) = f.click(f.at("files.row b.sgy")),
      proc (f: FrameInfo): bool = f.core.fileList.chosen == day2 / "b.sgy")
    step("Home stays among the files", proc (f: FrameInfo) = f.press(skHome),
      proc (f: FrameInfo): bool =
      result = wait >= 8
      if result: doAssert f.core.fileList.chosen == day2 / "b.sgy" and f.listed(day2))
    step("a single click", proc (f: FrameInfo) = f.click(f.at("files.subfolder inner")),
      proc (f: FrameInfo): bool =
      result = wait >= 30
      if result: doAssert f.listed(day2), "a single click lists no folder")
    step("Enter lists the folder", proc (f: FrameInfo) = f.press(skEnter),
      proc (f: FrameInfo): bool = f.listed(day2 / "inner"))
    step("the up button", proc (f: FrameInfo) = f.click(f.at("files.up")),
      proc (f: FrameInfo): bool = f.listed(day2))

    step("a folder of folders", browse(@[only]), proc (f: FrameInfo): bool =
      f.listed(only) and f.has("files.subfolder line1"))
    step("focus the control before the list", proc (f: FrameInfo) =
      f.click(f.at("files.follow")), proc (f: FrameInfo): bool = wait >= 8)
    step("Tab shows the focus on it", proc (f: FrameInfo) = f.press(skTab),
      proc (f: FrameInfo): bool = wait >= 8)
    step("Tab to Include subfolders", proc (f: FrameInfo) = f.press(skTab),
      proc (f: FrameInfo): bool =
      result = wait >= 8
      if result:
        doAssert f.markOf("files.focused") == f.markOf("files.subfolders"),
          "Tab from Follow the latest file did not reach Include subfolders")
    step("Tab into the list", proc (f: FrameInfo) = f.press(skTab),
      proc (f: FrameInfo): bool = wait >= 8)
    step("Tab, then Enter, lists the folder", proc (f: FrameInfo) = f.press(skEnter),
      proc (f: FrameInfo): bool = f.listed(only / "line1"))

    step("the star", browse(@[top]), proc (f: FrameInfo): bool =
      result = f.listed(top) and f.has("files.star")
      if result:
        doAssert not f.has("files.star filled")
        doAssert f.at("files.star").x < f.at("files.open folder").x)
    step("a click adds it", proc (f: FrameInfo) = f.click(f.at("files.star")),
      proc (f: FrameInfo): bool =
      f.has("files.star filled") and f.core.project.doc.data.mapIt(it.absolute) ==
        @[fx.dir / "field", top])
    step("project.nif keeps it", noop, proc (f: FrameInfo): bool =
      "survey day" in readFile(job / "project.nif"))
    step("a filled star removes it", proc (f: FrameInfo) = f.click(f.at("files.star")),
      proc (f: FrameInfo): bool =
      result = not f.has("files.star filled")
      if result:
        doAssert f.core.project.doc.data.mapIt(it.absolute) == @[fx.dir / "field"],
          "a filled star left the folder in the project"
        doAssert not f.has("files.star off " & top & AlreadyWords), "the star is grey")
    step("project.nif no longer keeps it", noop, proc (f: FrameInfo): bool =
      "survey day" notin readFile(job / "project.nif"))
    step("the project's folder", browse(@[job]), proc (f: FrameInfo): bool =
      f.listed(job) and f.has("files.star off " & holds))
    step("a refused star adds nothing", proc (f: FrameInfo) = f.click(f.at("files.star")),
      proc (f: FrameInfo): bool =
      result = wait >= 8
      if result:
        doAssert f.core.project.doc.data.len == 1, "a refused star added a folder"
        doAssert not f.core.log.anyIt(holds in it.text), "a refused star sent the add")
    step("chosen files", browse(@[top / "a.sgy", day2 / "b.sgy"]), proc (f: FrameInfo): bool =
      f.core.fileList.entries.len == 2 and f.has("files.star off " & chosenFiles))
    var generation: uint64
    var probes: int
    step("refresh chosen files", proc (f: FrameInfo) =
      generation = f.core.fileList.gen
      probes = f.core.jobs.list.countIt(it.spec.title == "Check for survey files")
      f.click(f.at("files.refresh")),
      proc (f: FrameInfo): bool =
      result = f.core.fileList.gen > generation and not f.core.fileList.scanning
      if result:
        doAssert f.core.fileList.entries.len == 2, "Refresh lost the chosen files"
        doAssert f.core.jobs.list.countIt(it.spec.title == "Check for survey files") == probes,
          "Refresh probed the chosen files again")
    step("two folders at once", browse(@[top, only]), proc (f: FrameInfo): bool =
      result = f.core.fileList.folder == "" and not f.core.fileList.scanning and
        f.core.fileList.entries.len == 1 and f.has("files.row a.sgy")
      if result:
        doAssert f.core.fileList.subfolders.len > 0
        doAssert not f.has("files.subfolder day2"), "folder rows of two folders")
    step("the Project window lists the one left", noop, proc (f: FrameInfo): bool =
      if f.projectWindows.shown and f.has("project.folder.0"):
        doAssert not f.has("project.folder.1"), "the removed folder is still listed"
        return true
      if f.has("menu.Project settings..."):
        if wait mod 8 == 3: f.click(f.at("menu.Project settings..."))
      elif wait mod 8 == 3: f.click(f.at("menu.Project"))
      false)

    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if step0 >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[step0].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 3 and steps[step0].done(f):
          inc step0
          started = false
        elif overdue(wait, 600, since):
          failed = steps[step0].name & " did not happen"
          for e in f.core.log: echo "  log: ", e.text
          echo "  listed ", f.core.fileList.folder, " chosen ", f.core.fileList.chosen,
            " project ", f.core.project.dir
          f.stop()
    let code = run(RunOptions(windowSize: (1400, 900), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert step0 == steps.len, "stopped at " & steps[min(step0, steps.high)].name
    echo "tguifilesfolders: ", steps.len, " steps"

when isMainModule:
  main()
