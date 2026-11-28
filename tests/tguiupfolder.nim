## The Files window's "up one folder" button in the running frontend, headless, driven by real
## clicks: a folder listed, a click on the button lists its parent (the folder shown becomes
## the parent); at the top of the filesystem, and with files chosen one by one, the button
## is grey and a click does nothing. With `VIEWSEG_SCREENSHOTS=<dir>` the window is saved
## as toolbar-upfolder.png (the button enabled, in the inner folder).
##
## Seen to fail: with the button sending nothing, "the folder did not become its parent";
## with a button that lists the folder itself, "up did not happen".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc main*() =
  withFixtures fx:
    let outer = fx.dir / "line 7"
    let inner = outer / "shots"
    createDir(inner)
    copyFile(fx.surveySegy(), inner / "shot1.sgy")
    copyFile(fx.surveySegy(), outer / "shot0.sgy")
    let config = fx.dir / "config"
    createDir(config)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var o = RunOptions(openPaths: @[inner], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc folder(f: FrameInfo): string = f.core.fileList.folder
    proc listed(f: FrameInfo; dir: string): bool =
      f.folder == dir and not f.core.fileList.scanning and f.markOf("files.up").size.x > 0

    step("the inner folder", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      result = f.listed(inner)
      if result and shots.len > 0:
        doAssert f.savePng(shots / "toolbar-upfolder.png"), "cannot save the screenshot")
    step("up", proc (f: FrameInfo) = f.click(f.markOf("files.up").centre),
      proc (f: FrameInfo): bool =
      doAssert f.folder == inner or f.folder == outer, "the folder became " & f.folder
      f.listed(outer))
    step("the top of the drive", proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @["/"])), proc (f: FrameInfo): bool =
      f.listed("/"))
    step("up at the top", proc (f: FrameInfo) = f.click(f.markOf("files.up").centre),
      proc (f: FrameInfo): bool =
      doAssert f.folder == "/", "a click at the top of the drive moved the folder"
      wait > 20)
    step("chosen files", proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[inner / "shot1.sgy", outer / "shot0.sgy"])),
      proc (f: FrameInfo): bool =
      f.folder.len == 0 and f.core.fileList.entries.len == 2 and
        f.markOf("files.up").size.x > 0)
    step("up with chosen files", proc (f: FrameInfo) = f.click(f.markOf("files.up").centre),
      proc (f: FrameInfo): bool =
      doAssert f.folder.len == 0, "a click with chosen files listed " & f.folder
      wait > 20)

    var at = 0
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
          failed = steps[at].name & " did not happen; the folder is " & f.folder
          f.stop()
    o.onFrame = onFrame
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

when isMainModule:
  main()
