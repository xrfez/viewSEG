## Projects in the running frontend, headless, driven by real clicks on the
## menus and the project's windows, the system's folder dialogs answered by
## the test (`RunOptions.dialogs`), with the settings in a folder of the
## test's own:
##
## - Project > New project...: its window, the place chosen with Choose...,
##   the data folder the file list lists given, Make the project: the
##   project is made and open, the title names it; the window offers no survey to take
##   along (the new start does not take it); `VIEWSEG_SCREENSHOTS=<dir>` saves the window
##   there as new-project.png;
## - the survey imported (as the Import survey window does) is kept in it;
## - the record shown before is closed by the change and opened again in it;
## - Project > Close project lands in the default project, then Project > Recent projects:
##   it opens again, its survey on the map without the import;
## - a survey original that changed: Project > Open project... opens it, the
##   Project window comes forward with Update from the original, and its
##   click copies the original in again;
## - the program started again opens the project that was open at the quit;
## - the Project window marks a failed write of the station moves, the list filled or
##   emptied, while another connection holds the records database's write lock, and not a
##   failed write of the trace rules alone; a project whose file has no id is marked as
##   keeping its moves for this session only, empty or not.
##
## Seen to fail: with the project entries still under File, "Project > New
## project..." did not happen. With the Project window not brought forward
## when the project offers an update, "the Project window offers the update"
## did not happen (twice of two). With the "Use the survey loaded now" tick drawn for a loaded survey, "the
## New project window offers the survey loaded now".
## With Open restarting before the check, the refused menu or toolbar choice ends the run.
## With the empty or the filled moves list reading the failure of either list, "a failed rules
## write marked the moves"; with the mark left out of the filled or the empty list, "the filled moves list
## marks the failed write" or "the emptied moves list marks the failed write" did not happen;
## with the notice always "", "the empty moves of an id-less project say session only" did
## not happen.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Survey section drawn without its collapsing header, "the Survey rows
## are drawn before the header is opened" failed.

import std/[math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, persist, settingsnif, state, tracerules]
import viewSEG/core/app/listsync
import viewSEG/core/records/storethread
import viewSEG/core/store/db
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[fixtures, listprojects, waiting]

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

proc surveyLayers(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: inc result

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
      elif overdue(wait, 600, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        echo "  project: ", f.core.project.dir, " making ", f.projectWindows.making,
          " title ", f.windowTitle, " place ", f.projectWindows.place, " data ",
          f.projectWindows.data, " make ", f.markOf("newproject.make")
        discard f.savePng(getTempDir() / "tguiproject-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc listMarks(fx: Fixtures) =
  ## The Station moves marks of the Project window, in a run of its own.
  let idless = fx.dir / "idless"
  makeIdless(idless, fx.dir / "maker")
  createDir(fx.dir / "marks-config")
  storeBusyMs = 300 # (a locked database answers soon)
  defer: storeBusyMs = 30_000
  var other: Database
  var steps: seq[Step]
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc noop(f: FrameInfo) = discard
  proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
  proc openWindow() =
    step("Project > Project... shows the window", noop, proc (f: FrameInfo): bool =
      if f.projectWindows.shown and f.has("project.moves"): return true
      if f.has("menu.Project..."):
        if wait mod 8 == 3: f.click(f.markOf("menu.Project...").centre)
      elif wait mod 8 == 3: f.click(f.markOf("menu.Project").centre)
      false)
  proc move(forget: bool): proc (f: FrameInfo) =
    result = proc (f: FrameInfo) =
      f.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveX: 50, moveY: 2,
        moveForget: forget)

  step("the lists are read", noop, proc (f: FrameInfo): bool =
    f.core.inProject and not f.core.listSync.opening)
  openWindow()
  proc failRule(line: float64): proc (f: FrameInfo) =
    result = proc (f: FrameInfo) =
      other = lockWrites(f.core.recordsFile)
      f.apply Command(kind: ckTraceRule, ruleLine: line, rulePoint: 1, ruleComponent: 2,
        ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
  proc rulesFailed(filled: bool): proc (f: FrameInfo): bool =
    result = proc (f: FrameInfo): bool =
      if f.core.listSync.unkept(lpRules).len == 0 or wait < 8: return false
      doAssert f.has("project.moves") and f.has("project.move.remove.0") == filled
      doAssert not f.has("project.moves.unkept"), "a failed rules write marked the moves"
      true
  step("a rules write fails, no move yet", failRule(5), rulesFailed(false))
  proc keepMove(f: FrameInfo) =
    unlockWrites(other)
    move(false)(f)
  step("a move is kept", keepMove, proc (f: FrameInfo): bool =
    f.core.listSync.unkept(lpRules).len == 0 and f.has("project.move.remove.0"))
  step("a rules write fails beside a move", failRule(6), rulesFailed(true))
  step("the emptied moves list marks the failed write", move(true), proc (f: FrameInfo): bool =
    not f.has("project.move.remove.0") and f.has("project.moves.unkept"))
  step("the filled moves list marks the failed write", move(false), proc (f: FrameInfo): bool =
    f.has("project.move.remove.0") and f.has("project.moves.unkept"))
  proc openIdless(f: FrameInfo) =
    unlockWrites(other)
    f.apply Command(kind: ckOpenProject, projectPath: idless)
  step("the id-less project is open", openIdless, proc (f: FrameInfo): bool =
    f.core.inProject and f.core.project.dir == idless and not f.core.listSync.opening)
  openWindow()
  step("the empty moves of an id-less project say session only", noop,
    proc (f: FrameInfo): bool =
    not f.has("project.move.remove.0") and f.has("project.moves.session"))
  step("the filled moves of an id-less project say session only", move(false),
    proc (f: FrameInfo): bool =
    f.has("project.move.remove.0") and f.has("project.moves.session"))
  runSteps(steps, RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
    configDir: some(fx.dir / "marks-config"), logDir: some(fx.dir / "marks-logs"),
    indexCacheDir: some(fx.dir / "marks-cache"),
    userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc main*() =

  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let record = field / "stations-only.sgd"
    moveFile(fx.stationsSegd(), record)
    let survey = fx.surveySps()
    let config = fx.dir / "config"
    let places = fx.dir / "projects"
    createDir(config)
    var asked: seq[DialogKind]
    var answer: seq[string]
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      asked.add kind
      answer
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc menu(sub, item: string; chosen: seq[string]; then: proc (f: FrameInfo): bool) =
      step("Project > " & (if sub.len > 0: sub & " > " else: "") & item, proc (f: FrameInfo) =
        asked.setLen 0
        answer = chosen
        f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
        let it = f.markOf("menu." & item)
        if it.size.x > 0 and wait mod 5 == 0: f.click(it.centre)
        elif sub.len > 0 and f.markOf("menu." & sub).size.x > 0:
          f.moveMouse(f.markOf("menu." & sub).centre) # resting on it opens the submenu
        then(f))
    proc press(mark: string; chosen: seq[string]; then: proc (f: FrameInfo): bool) =
      step("click " & mark, proc (f: FrameInfo) =
        answer = chosen, proc (f: FrameInfo): bool =
        let r = f.markOf(mark)
        if r.size.x > 0 and wait mod 6 == 3: f.click(r.centre)
        then(f))
    let dir = places / "field"
    let opts = RunOptions(openPaths: @[record], windowSize: (1400, 900), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]), dialogs: hook)

    step("the file is shown", noop, proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.core.fileList.folder == field)
    proc loadSurvey(f: FrameInfo) =
      f.apply Command(kind: ckLoadSurvey, paths: @[survey.s])
    step("the survey is on the map before New project", loadSurvey,
      proc (f: FrameInfo): bool = f.core.surveyLayers > 0)
    menu("", "New project...", @[], proc (f: FrameInfo): bool = f.projectWindows.making)
    press("newproject.place", @[places], proc (f: FrameInfo): bool =
      f.projectWindows.place == places)
    step("its data folder is the folder listed", noop, proc (f: FrameInfo): bool =
      f.projectWindows.data == @[field])
    step("the New project window offers no survey to take along", noop,
      proc (f: FrameInfo): bool =
      result = f.markOf("newproject.presets").size.x > 0
      if result:
        doAssert f.markOf("newproject.survey").size.x == 0,
          "the New project window offers the survey loaded now"
        if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
          createDir(getEnv("VIEWSEG_SCREENSHOTS"))
          discard f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "new-project.png"))
    press("newproject.make", @[], proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == dir and f.windowTitle == "viewSEG - field")
    # A project change closes the files open (D368): the record is opened again in it.
    proc showRecord(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
    step("the record is opened in the project", showRecord,
      proc (f: FrameInfo): bool = f.core.sessions.len > 0)
    proc importSurvey(f: FrameInfo) =
      f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
    step("the survey imported is kept in the project", importSurvey, proc (f: FrameInfo): bool =
      f.core.project.survey == srLoaded and f.core.project.doc.hasStore)
    proc inDefault(f: FrameInfo): bool = f.core.project.dir == f.core.defaultProjectDir
    menu("", "Close project", @[], proc (f: FrameInfo): bool =
      f.inDefault and f.windowTitle == "viewSEG - default")
    menu("Recent projects", "project.0", @[], proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.survey == srLoaded and f.core.surveyLayers == 4)
    proc grow() =
      ## an original grows meanwhile: one more source
      var sf = readSps(survey.s)
      var p = sf.points[^1]
      p.point += 1
      p.pointName = ""
      p.easting += 50
      sf.points.add p
      sf.order.setLen 0
      sleep 20
      doAssert writeSps(sf, survey.s).len == 0
    proc closedAndGrown(f: FrameInfo): bool =
      result = f.inDefault
      if result: grow()
    menu("", "Close project", @[], closedAndGrown)
    menu("", "Open project...", @[dir], proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.offer)
    step("the Project window offers the update", noop, proc (f: FrameInfo): bool =
      f.projectWindows.shown and f.markOf("project.update").size.x > 0)
    var surveyLooks = 0
    step("the Survey header is opened", noop, proc (f: FrameInfo): bool =
      # the section folds like QC limits: its rows are not drawn until the header is opened
      inc surveyLooks
      let rows = f.markOf("project.survey").size.x > 0
      if surveyLooks == 1:
        doAssert not rows, "the Survey rows are drawn before the header is opened"
      let head = f.markOf("project.survey.header")
      if not rows and head.size.x > 0 and surveyLooks mod 6 == 1: f.click(head.centre)
      rows)
    press("project.update", @[], proc (f: FrameInfo): bool =
      f.core.project.survey == srLoaded and f.core.project.originals.len == 4 and
        f.core.project.originals[0].state == osAsCopied and f.core.project.doc.store.sources ==
        Shots + 1)
    runSteps(steps, opts)
    doAssert asked == @[dkOpenProject], $asked

    # Started again: the project open at the quit is opened again.
    var again: seq[Step]
    again.add Step(name: "the project open at the quit is opened again", act: noop,
      done: proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == dir and f.core.project.survey == srLoaded and
        f.core.surveyLayers == 4)
    var o2 = opts
    o2.openPaths = @[]
    runSteps(again, o2)

    let refusedConfig = fx.dir / "refused-config"
    createDir(refusedConfig)
    let recent = @[fx.dir / "Missing from menu", fx.dir / "Missing from toolbar"]
    writeFile(refusedConfig / SettingsFileName, settingsDocument(Settings(recentProjects: recent)))
    steps.setLen 0
    step("the project window is ready", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool = f.core.project.dir == dir)
    proc openRefused(fromMark, target: string; recent: bool) =
      proc showMenu(f: FrameInfo) =
        answer = @[target]
        f.click(f.markOf(fromMark).centre)
      proc refused(f: FrameInfo): bool =
        doAssert not f.core.relaunchWanted, "a refused choice requested a restart"
        doAssert f.core.project.dir == dir, "a refused choice left the project"
        if target in f.core.openRefusal: return "there is no project.nif" in f.core.openRefusal
        let item = if recent:
            "menu.project." & $f.core.settings.recentProjects.find(target)
          else: "menu.Open project..."
        if f.markOf(item).size.x > 0 and wait mod 5 == 0:
          f.click(f.markOf(item).centre)
        elif f.markOf("menu.Open project...").size.x == 0 and wait mod 6 == 3:
          f.click(f.markOf(fromMark).centre)
        elif recent and f.markOf(item).size.x == 0:
          let submenu = f.markOf("menu.Recent projects")
          if submenu.size.x > 0: f.moveMouse(submenu.centre)
        result = false
      step("refused Open from " & fromMark & " for " & target.extractFilename, showMenu, refused)
    for (fromMark, name, target) in [("menu.Project", "Empty from menu", recent[0]),
        ("tool.project", "Empty from toolbar", recent[1])]:
      let empty = fx.dir / name
      createDir(empty)
      openRefused(fromMark, empty, false)
      openRefused(fromMark, target, true)
    o2.configDir = some(refusedConfig)
    o2.project = some(dir)
    o2.relaunch = true
    runSteps(steps, o2)
  echo "tguiproject: done"

  withFixtures marksFx:
    listMarks(marksFx)

when isMainModule:
  main()
