## Import's look at the project folder's records copy does not run on the window's
## thread. A stat that does not answer leaves the frames coming, and that copy is
## not looked at on the window's thread.
##
## Needs a display: run under the tester, which gives each file its own.
## Runs alone: it bounds the time between frames while the stat hangs (0.5 s).
## Seen to fail first: `fs.fileExists` in `folderCopyWhy` filled `uiCalls`.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures, waiting]

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc main*() =
  install()
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let job = fx.dir / "Job"
    var
      stage = 0
      waited = 0
      hanging = false
      lastFrame = MonoTime()
      worstGap = initDuration()
      reached: seq[string]
    let start = getMonoTime()
    proc onFrame(f: FrameInfo) =
      inc waited
      let now = getMonoTime()
      if hanging and lastFrame != MonoTime(): worstGap = max(worstGap, now - lastFrame)
      lastFrame = now
      case stage
      of 0:
        if waited == 1:
          f.apply Command(kind: ckNewProject, projectPath: job, projectName: "Job",
            dataFolders: @[field])
        if f.core.inProject and f.core.projectOpening.len == 0:
          reached.add "open"
          stage = 1
          waited = 0
      of 1:
        if waited == 2:
          fault(job / "records.vsdb", fkHang, {foStat})
          hanging = true
        if waited == 4:
          let r = f.markOf("menu.Project")
          if r.size.x > 0:
            let at = r.centre
            f.moveMouse(at)
            f.pressMouse(at, true)
            f.pressMouse(at, false)
        if waited > 8 and f.markOf("menu.Recent projects").size.x > 0:
          reached.add "menu"
          stage = 2
          waited = 0
      of 2:
        if waited > 8 and "frames" notin reached:
          reached.add "frames"
          f.stop()
      else: discard
      if overdue(f.index, 2000, start) and stage < 2:
        f.stop()
    let code = run(RunOptions(windowSize: (1200, 800),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-themes"), onFrame: onFrame))
    releaseAll()
    doAssert code == 0, "run() exit code " & $code
    doAssert reached == @["open", "menu", "frames"], $reached
    doAssert worstGap < initDuration(milliseconds = 500), "a frame took " & $worstGap
    for call in uiCalls():
      doAssert "records.vsdb" notin call, "the UI thread looked at the folder copy:\n" &
        uiCalls().join("\n")
    echo "tguiimport: the longest time between frames while the stat hung: ",
      worstGap.inMilliseconds, " ms"

when isMainModule:
  main()
