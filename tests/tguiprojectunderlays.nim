## The Project window's Underlays list, in the running frontend, headless: it lists what the
## project KEEPS, not every underlay on the map.
##
## - a writable project: after two adds the window lists both.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Underlays section drawn without its collapsing header, "the Underlays rows
## are drawn before the header is opened" failed.

import std/[math, monotimes, options, os]
import viewSEG/core/[geometry, state]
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
        discard f.savePng(getTempDir() / "tguiprojectunderlays-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc saveTiff(path: string; x, y, scale: float64; w = 16) =
  var p = picture(w, w, 8, 3, 2)
  p.rowsPerStrip = 4
  var row = 0
  while row < w:
    p.content.add newSeq[byte](min(4, w - row) * w * 3)
    row += 4
  p.extra.add doubleTag(33550, [scale, scale, 0.0], false)
  p.extra.add doubleTag(33922, [0.0, 0.0, 0.0, x, y, 0.0], false)
  var s = ""
  for b in build(TiffSpec(pictures: @[p])).data: s.add char(b)
  writeFile(path, s)

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let job = fx.dir / "jobs" / "job"
    let maps = fx.dir / "maps"
    createDir(fx.dir / "field")
    createDir(maps)
    let (more, other) = (maps / "more.tif", maps / "other.tif")
    saveTiff(more, 1200, 2200, 1.0)
    saveTiff(other, 1300, 2300, 1.0)

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shown(f: FrameInfo; i: int): bool = f.markOf("project.underlay." & $i).size.x > 0
    proc add(file: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        f.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: file)

    # the start's project (the default) opens first: a project made meanwhile is refused
    step("the program is up", noop, proc (f: FrameInfo): bool =
      f.markOf("menu.Project").size.x > 0 and f.core.inProject)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    step("the writable project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job and not f.core.project.readOnly)
    proc menuOpen(f: FrameInfo) = f.click(f.markOf("menu.Project").centre)
    step("Project > Project...", menuOpen, proc (f: FrameInfo): bool =
      let it = f.markOf("menu.Project...")
      if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
      f.projectWindows.shown)
    proc addTwo(f: FrameInfo) =
      add(more)(f)
      add(other)(f)
    var looks = 0
    step("two underlays are added", addTwo, proc (f: FrameInfo): bool =
      f.core.underlays.len == 2 and f.markOf("project.underlays.header").size.x > 0)
    step("the Underlays header is opened", noop, proc (f: FrameInfo): bool =
      # the section folds like QC limits: its rows are not drawn until the header is opened
      inc looks
      if looks == 1:
        doAssert not f.shown(0), "the Underlays rows are drawn before the header is opened"
      if not f.shown(0) and looks mod 6 == 1:
        f.click(f.markOf("project.underlays.header").centre)
      f.shown(0) and f.shown(1))

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
  echo "tguiprojectunderlays: done"

when isMainModule:
  main()
