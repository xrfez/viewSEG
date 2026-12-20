## A map layer's size and tick reach the window book from the Layers popover, headless, in
## the running frontend with a project open. The SPS files are copied inside the project, so
## the book names them by a project-relative path. A drag of the size control across frames
## and a click of the tick are kept in `layout.nif`; closing and opening the project again
## leaves those bytes as they were, and the scale drawn is the one the book kept.
##
## Dear ImGui reports the windows' arrangement a second after a change, and closing the project
## saves it at once, so the comparisons of `layout.nif` leave the arrangement out and keep the
## windows book byte for byte.
##
## Seen to fail: without waiting for the reopened project's survey check
## (`surveyRefusal == srfNone`) the next step's load was refused under load and "the drawn
## scale matches the book did not happen" (2 of 8 runs);
## with the size control not posting its patch, "the drag reaches the book"
## never happened; with the tick not posted, "the tick reaches the book" never happened.
## With the layout file looked up on the window's thread, the UI thread called the file
## system (`stat` of `layout.nif`) after the drag, the tick, the reopen and the quit.
## A deliberate UI-thread `fs.fileExists` failed the call assertion in the aggregate runner.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[monotimes, options, os, strutils]
import viewSEG/core/[geometry, layouts, project, state, windowbook]
import viewSEG/ui/imgui/app
from viewSEG/core/flows/files import surveyRefusal
import viewSEG/view/maplayers
import utils/[faultyfs, fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo): bool
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2; button = 1) =
  f.moveMouse(at)
  f.pressMouse(at, true, button)
  f.pressMouse(at, false, button)

proc withoutArrangement(text: string): string =
  ## The layout file's text without its `(imgui "...")` arrangement, which Dear ImGui reports
  ## a second after a change and which is rightly saved whenever that lands; the windows
  ## book stays whole.
  var problems: seq[string]
  var l = readLayout(text, "layout.nif", problems)
  l.imgui = ""
  layoutDocument(l)

proc has(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0

proc main*() =
  install()
  var wait = 0
  var since = getMonoTime()
  withFixtures fx:
    for d in ["config", "logs", "cache", "field"]: createDir(fx.dir / d)
    let job = fx.dir / "Job"
    let layoutPath = job / ProjectLayoutName
    let sps = fx.mapSps()
    let src = job / "survey" / "map.s"
    let rcv = job / "survey" / "map.r"
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", proc (f: FrameInfo): bool = true,
      proc (f: FrameInfo): bool = f.core.inProject)
    proc newProject(f: FrameInfo): bool =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      true
    proc projectUp(f: FrameInfo): bool =
      f.core.project.dir == job and f.core.jobs.active.len == 0
    step("a project", newProject, projectUp)

    proc loadSurvey(f: FrameInfo): bool =
      createDir(src.parentDir)
      if not fileExists(src): copyFile(sps.s, src)
      if not fileExists(rcv): copyFile(sps.r, rcv)
      f.apply Command(kind: ckLoadSurvey, paths: @[src, rcv])
      true
    proc surveyUp(f: FrameInfo): bool =
      f.core.survey.layers.len == 2 and f.core.jobs.active.len == 0 and
        f.mapWindow.mapImagesDrawn > 0
    step("the survey, from files inside the project", loadSurvey, surveyUp)

    proc openLayers(f: FrameInfo): bool =
      f.click(f.markOf("map.layers").centre)
      true
    step("the Layers popover", openLayers, proc (f: FrameInfo): bool =
      wait > 3 and f.has("map.layer size map.s sources"))

    var phase = 0
    var kept = 1'f32
    proc drag(f: FrameInfo): bool =
      let r = f.markOf("map.layer size map.s sources")
      if r.size.x == 0: return false
      let at = r.centre
      case phase
      of 0:
        f.moveMouse(at)
      of 1:
        f.pressMouse(at, true)
      of 2:
        f.moveMouse(vec2(at.x + 40, at.y))
      of 3:
        f.moveMouse(vec2(at.x + 90, at.y))
      of 4:
        f.pressMouse(vec2(at.x + 90, at.y), false)
      else: discard
      inc phase
      phase > 5
    proc dragKept(f: FrameInfo): bool =
      if not drag(f): return false
      if f.core.windows.mapLayers.len == 0: return false
      kept = f.core.windows.mapLayers[0].scaleOf
      doAssert kept != 1, "the drag did not change the size"
      doAssert f.core.windows.mapLayers[0].file == "survey/map.s",
        f.core.windows.mapLayers[0].file
      doAssert f.core.keptWindows.mapLayers[0].scaleOf == kept, "the drag was not kept"
      true
    step("the drag reaches the book", proc (f: FrameInfo): bool = true, dragKept)

    proc tick(f: FrameInfo): bool =
      f.click(f.markOf("map.layer map.s sources").centre)
      true
    proc tickKept(f: FrameInfo): bool =
      f.core.windows.mapLayers.len == 1 and not f.core.windows.mapLayers[0].shown and
        f.core.windows.mapLayers[0].scaleOf == kept and
        not f.core.keptWindows.mapLayers[0].shown
    step("the tick reaches the book", tick, tickKept)

    var bytes = ""
    proc doFlush(f: FrameInfo): bool =
      f.flush()
      true
    proc flushed(f: FrameInfo): bool =
      if not fileExists(layoutPath): return false
      bytes = readFile(layoutPath)
      let text = bytes
      result = "(map" in text and "survey/map.s" in text and "off" in text
      if result:
        doAssert f.core.map.scaleOf(MapLayerKey(kind: mlSurveyFile, path: src,
          role: prSource)) == kept, "the drawn scale is not the book's"
    step("layout.nif keeps the size and the tick", doFlush, flushed)

    proc closeJob(f: FrameInfo): bool =
      f.apply Command(kind: ckCloseProject)
      true
    step("close the project", closeJob, proc (f: FrameInfo): bool =
      f.core.project.dir == f.core.defaultProjectDir and f.core.jobs.active.len == 0)

    proc openJob(f: FrameInfo): bool =
      f.apply Command(kind: ckOpenProject, projectPath: job)
      true
    proc reopened(f: FrameInfo): bool =
      # The survey check of the reopened project still runs after its jobs are idle; a load
      # asked of the program meanwhile is refused, not queued.
      if not (f.core.inProject and f.core.project.dir == job and f.core.jobs.active.len == 0 and
          f.core.surveyRefusal == srfNone):
        return false
      doAssert readFile(layoutPath).withoutArrangement == bytes.withoutArrangement,
        "opening the project again wrote layout.nif"
      f.core.windows.mapLayers.len == 1 and f.core.windows.mapLayers[0].scaleOf == kept and
        not f.core.windows.mapLayers[0].shown
    step("the project again, the bytes unchanged", openJob, reopened)

    proc loadAgain(f: FrameInfo): bool =
      f.apply Command(kind: ckLoadSurvey, paths: @[src, rcv])
      true
    proc drawn(f: FrameInfo): bool =
      if f.core.survey.layers.len != 2 or f.core.jobs.active.len != 0: return false
      let key = MapLayerKey(kind: mlSurveyFile, path: src, role: prSource)
      doAssert f.core.map.scaleOf(key) == f.core.windows.mapLayers[0].scaleOf,
        "the drawn scale is not the book's"
      doAssert not f.core.map.shown(key), "the tick did not come back"
      doAssert readFile(layoutPath).withoutArrangement == bytes.withoutArrangement,
        "loading the survey wrote layout.nif"
      true
    step("the drawn scale matches the book", loadAgain, drawn)

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0:
        f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        if steps[at].act(f):
          started = true
          wait = 0
          since = getMonoTime()
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert uiCalls().len == 0, "the UI thread called the file system:\n" &
      uiCalls().join("\n")
    echo "tguimapbook: ", steps.len, " steps"

when isMainModule:
  main()
