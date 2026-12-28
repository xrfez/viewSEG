## Closing New project on Create hid the refusal for a non-empty folder.
## Leaving draft controls active let a second click edit or resubmit a pending draft.
## Removing Escape handling left New project open while its job was running.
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
## - the Project window draws no station moves (the Trace rules window lists them), in a
##   project with an id and in one whose file has none.
##
## Seen to fail: with the frontend's arrangement report forced every frame and Make's own
## layout command removed, "Lagging" was in the new project's layout.nif. With the release
## check removed from the frame callback, "the lag was put in before Make's release" failed.
## Seen to fail: with the project entries still under File, "Project > New
## project..." did not happen. With the Project window not brought forward
## when the project offers an update, "the Project window offers the update"
## did not happen (twice of two). With the "Use the survey loaded now" tick drawn for a loaded survey, "the
## New project window offers the survey loaded now".
## With Open restarting before the check, the refused menu or toolbar choice ends the run.
## With the Project window drawing the "project.moves" mark again, "the Project window draws
## project.moves".
## With "kept on this computer" restored in the New project presets tooltip, the tooltip
## hover check reports the old wording.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
##
## Seen to fail: with the Survey section drawn without its collapsing header, "the Survey rows
## are drawn before the header is opened" failed. With the Survey rows counting the map's
## stations ("n sources, n receivers"), "the Survey rows count what the records database
## holds" failed.

## Without a mark the original listed as unimported was invisible to a pick.
## Without the notice the Project window did not offer Import again.
## Replacing any Forget count case changes the tooltip for that many marks. Without the
## Apply note or separate row wording, the pick marks read as edits that Apply copies.
## Using the raw unit as the combo preview loses the draft label.
## Without the confirmed row's marks wording, its pick marks read as edits in the same list.
import std/[assertions, json, math, monotimes, options, os, sequtils, strutils, times]
import imguin/cimgui
from viewSEG/core/project import ProjectFileName, documentOf
from viewSEG/core/projectdocs import sensorDocs, spUnit
from viewSEG/core/projectnif import projectDocument, readProject
import parseSEG
import viewSEG/core/[geometry, layouts, persist, settingsnif, state, stationmoves, tracerules]
from viewSEG/core/edits import EditLists, teKilled
from viewSEG/core/identity import quickIdentity
from viewSEG/core/filesystem import foList, setFsHook, setIoHook
import viewSEG/core/app/listsync
from viewSEG/core/records/pickstore import PickMark, psUser, writePicks
from viewSEG/core/records/schema import RecordsAppId, Migrations
import viewSEG/core/records/storethread
from viewSEG/core/records/travelnames import WorkingName, canonicalFolder, localDir, projectKey
import viewSEG/core/store/db
from viewSEG/remote/tools import Frontend, stateReport
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[faultyfs, fixtures, listprojects, records, waiting]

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

proc lagOnRelease(_: ptr ImGuiContext; hook: ptr ImGuiContextHook) {.cdecl.} =
  if igIsMouseReleased_Nil(ImGui_MouseButton_Left.cint):
    let f = cast[ptr FrameInfo](hook.UserData)[]
    f.apply Command(kind: ckLayout, arrangement: "[Window][Lagging]\nPos=1,2\n\n")
    doAssert "Lagging" in f.core.arrangement, "the lag was not put in"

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

proc idOf(dir: string): string =
  var problems: seq[string] = @[]
  readProject(readFile(documentOf(dir)), ProjectFileName, problems).id

proc earlierTooltips(fx: Fixtures) =
  const Traces = 4
  const Seen = 1_700_000_000'i64 * 1_000_000_000
  const ForgetText = "Remove what is remembered about the earlier output"
  const ForgetSuffixes = ["", ", including its pick mark", ", including its 2 pick marks"]
  const ApplyNote = "Its pick marks stay with the old content."
  let path = fx.manyTracesSegy(Traces)
  setLastModificationTime(path, fromUnix(1_700_000_100))
  var modified: Time
  let stamp = quickIdentity(path, modified)
  let config = fx.dir / "config"
  let project = fx.dir / "project"
  # A project with an id keeps its records in a database of its own: the one it is opened with
  # holds the earlier outputs (a project with no id is given a new, empty one at open).
  makeProject(project, fx.dir / "maker")
  let projectDb = localDir(config, projectKey(idOf(project), canonicalFolder(project))) /
    WorkingName
  createDir(projectDb.parentDir)
  var db = open(projectDb, RecordsAppId, Migrations)
  var edits = EditLists()
  edits.lists[teKilled] = @[1, 2]
  for count in 0..2:
    # The two-mark content has the same size and quick hash but no matching time or full hash.
    let size = stamp.size + (2 - count) * 4096
    var id: ContentId
    db.writing(ch):
      id = db.upsertContent(ch, size, stamp.quick, none(uint64), Traces, Seen)
      doAssert db.upsertSighting(ch, id, path, path.extractFilename, Seen, Seen)
      doAssert db.writeEdits(ch, id, 0, edits.toEditsRow(Seen)).outcome == ewWritten
    var picks: seq[PickMark] = @[]
    for trace in 0..<count:
      picks.add PickMark(trace: trace, source: psUser, pickMs: some(0.0), madeAt: Seen)
    db.writePicks(id, picks)
  db.close()

  var steps: seq[Step] = @[]
  var rows: array[3, int]
  steps.add Step(name: "the earlier outputs are shown", act: proc (f: FrameInfo) = discard,
    done: proc (f: FrameInfo): bool =
    let offers = f.core.earlierOf(path)
    if offers.len != rows.len or f.markOf("project.earlier.forget.2").size.x == 0:
      return false
    for i, offer in offers:
      rows[offer.marks] = i
      doAssert offer.unconfirmed == (offer.marks == 2)
    var forgetRows = 0
    let reply = parseJson(f.core.stateReport(Frontend(), """{"parts":["projectOptions"]}"""))
    doAssert not reply["isError"].getBool, $reply
    let named = parseJson(reply["content"][0]["text"].getStr)["projectOptions"]["options"]
    for row in named:
      if row["id"].getStr.startsWith("project.earlier.forget."):
        let count = offers[forgetRows].marks
        doAssert row["explain"].getStr == ForgetText & ForgetSuffixes[count] &
          " (said in Messages)", "the named read used the wrong earlier output: " & $row
        inc forgetRows
    doAssert forgetRows == offers.len, "the named read missed an earlier output"
    result = true)
  proc hover(button: string; count: int) =
    let name = "project.earlier." & button & "."
    steps.add Step(name: button & " tooltip for " & $count & " marks",
      act: proc (f: FrameInfo) = f.moveMouse(f.markOf(name & $rows[count]).centre),
      done: proc (f: FrameInfo): bool =
      let prefix = name & $rows[count] & ".tip:"
      for mark in f.markNames(prefix):
        let text = mark[prefix.len..^1]
        if button == "forget":
          doAssert text == ForgetText & ForgetSuffixes[count] & " (said in Messages)",
            "Forget tooltip for " & $count & " marks: " & text
        else:
          doAssert (ApplyNote in text) == (count > 0),
            "Apply tooltip for " & $count & " marks: " & text
        return true
      result = false)
  for count in 0..2:
    hover("forget", count)
  for count in 0..2:
    hover("apply", count)
  steps.add Step(name: "the unconfirmed edits and pick marks are worded separately",
    act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
    let row = f.markNames("project.earlier.text." & $rows[2] & " ")
    doAssert row.len == 1 and row[0].endsWith("on this content: 2 killed. 2 pick marks kept."),
      "unconfirmed earlier output: " & $row
    result = true)
  steps.add Step(name: "the confirmed pick marks are worded as the unconfirmed ones",
    act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
    let row = f.markNames("project.earlier.text." & $rows[1] & " ")
    doAssert row.len == 1 and row[0].contains("Edits: 2 killed. 1 pick mark kept."),
      "confirmed earlier output: " & $row
    result = true)
  runSteps(steps, RunOptions(project: some(project), openPaths: @[path],
    windowSize: (1400, 900), theme: forceDark,
    persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
    indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc listMarks(fx: Fixtures) =
  ## The Project window draws no station moves (they are listed in the Trace rules window),
  ## with a move in force and with the project's file having no id, in a run of its own.
  let idless = fx.dir / "idless"
  makeIdless(idless, fx.dir / "maker")
  createDir(fx.dir / "marks-config")
  var steps: seq[Step]
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc noop(f: FrameInfo) = discard
  proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
  proc move(f: FrameInfo) =
    f.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveX: 50, moveY: 2)
  proc noMoves(f: FrameInfo): bool =
    ## The window is drawn for a while, with a move in force, and shows none.
    if not (f.projectWindows.shown and f.has("project")) or wait < 8: return false
    doAssert f.core.project.doc.stationMoves.len == 1, "the move is not in force"
    for m in ["project.moves", "project.move.0", "project.move.remove.0",
        "project.moves.unkept", "project.moves.session"]:
      doAssert not f.has(m), "the Project window draws " & m
    true
  proc openWindow() =
    step("Project > Project settings... shows the window", noop, proc (f: FrameInfo): bool =
      if f.projectWindows.shown and f.has("project"): return true
      if f.has("menu.Project settings..."):
        if wait mod 8 == 3: f.click(f.markOf("menu.Project settings...").centre)
      elif wait mod 8 == 3: f.click(f.markOf("menu.Project").centre)
      false)

  step("the lists are read", noop, proc (f: FrameInfo): bool =
    f.core.inProject and not f.core.listSync.opening)
  step("a move is made", move, proc (f: FrameInfo): bool =
    f.core.project.doc.stationMoves.len == 1)
  openWindow()
  step("the Project window draws no moves", noop, noMoves)
  proc openIdless(f: FrameInfo) =
    f.apply Command(kind: ckOpenProject, projectPath: idless)
  step("the id-less project is open", openIdless, proc (f: FrameInfo): bool =
    f.core.inProject and f.core.project.dir == idless and not f.core.listSync.opening)
  openWindow()
  step("a move is made in the id-less project", move, proc (f: FrameInfo): bool =
    f.core.project.doc.stationMoves.len == 1)
  step("the id-less project's window draws no moves", noop, noMoves)
  runSteps(steps, RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
    configDir: some(fx.dir / "marks-config"), logDir: some(fx.dir / "marks-logs"),
    indexCacheDir: some(fx.dir / "marks-cache"),
    userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc sensorPreview(fx: Fixtures) =
  const
    UnitMark = "project.sensor.unit.2"
    PreviewMark = "project.sensor.unit.preview.2:"
    DraftUnit = "V/(in/s)"
  let path = fx.threeComponentSegd()
  let project = fx.dir / "project"
  makeProject(project, fx.dir / "maker")
  var steps: seq[Step] = @[]
  proc noop(f: FrameInfo) = discard
  steps.add Step(name: "the file is shown", act: noop,
    done: proc (f: FrameInfo): bool = f.core.inProject and f.core.sessions.len > 0)
  steps.add Step(name: "open the Project window", act: noop, done: proc (f: FrameInfo): bool =
    if f.markOf("project.sensors").size.x > 0: return true
    if wait mod 8 == 3:
      let item = f.markOf("menu.Project settings...")
      f.click(if item.size.x > 0: item.centre else: f.markOf("menu.Project").centre)
    result = false)
  steps.add Step(name: "show sensor units", act: noop, done: proc (f: FrameInfo): bool =
    if f.markOf(UnitMark).size.x > 0: return true
    if wait mod 8 == 3: f.click(f.markOf("project.sensors").centre)
    result = false)
  steps.add Step(name: "select another unit without a sensitivity", act: noop,
    done: proc (f: FrameInfo): bool =
    let choice = f.markOf("project.sensor.unit.choice.2:" & DraftUnit)
    if wait mod 8 == 3:
      f.click(if choice.size.x > 0: choice.centre else: f.markOf(UnitMark).centre)
    result = f.markNames(PreviewMark).len == 1 and
      f.markNames(PreviewMark)[0].startsWith(PreviewMark & DraftUnit))
  steps.add Step(name: "mark the unit as a draft", act: noop, done: proc (f: FrameInfo): bool =
    doAssert f.markNames(PreviewMark) == @[PreviewMark & DraftUnit & " (draft)"],
      "the selected unit was shown without a draft label"
    doAssert f.core.sensors.len == 0, "choosing a draft unit stored a sensor"
    result = true)
  proc saveUnit(f: FrameInfo) =
    f.apply Command(kind: ckSensor, sensorComponent: 2, sensorValue: 80, sensorUnit: DraftUnit)
  steps.add Step(name: "show a saved unit using the row label", act: saveUnit,
    done: proc (f: FrameInfo): bool =
    if f.core.project.doc.sensors.len == 0: return false
    let label = f.core.sensorDocs(2)[spUnit].label
    doAssert f.markNames(PreviewMark) == @[PreviewMark & label],
      "the saved unit preview ignored the row's label"
    result = true)
  runSteps(steps, RunOptions(project: some(project), openPaths: @[path], windowSize: (1400, 900),
      theme: forceDark,
    persist: true, configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
    indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc main*() =
  withFixtures sensorsFx:
    sensorPreview(sensorsFx)

  withFixtures outputsFx:
    earlierTooltips(outputsFx)

  withFixtures fx:
    let field = fx.dir / "land"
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
    let dir = places / "land"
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
        doAssert f.markNames("newproject.refusal:").len == 0, "a fresh draft showed a refusal"
        doAssert f.markOf("newproject.survey").size.x == 0,
          "the New project window offers the survey loaded now"
        if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
          createDir(getEnv("VIEWSEG_SCREENSHOTS"))
          discard f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "new-project.png"))
    step("the presets tooltip describes what New copies", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("newproject.presets").centre), proc (f: FrameInfo): bool =
      const Prefix = "newproject.presets.tip:"
      const Expected = Prefix & "Copy the display presets in effect into the new project"
      for mark in f.markNames(Prefix):
        doAssert mark == Expected, "Unexpected tooltip mark: " & mark
        return true
      result = false)
    let occupied = places / (when defined(windows): "LAND" else: "land")
    createDir(occupied)
    writeFile(occupied / "notes.txt", "keep")
    var refusalFrames = 0
    step("a refused Create keeps New project open", noop, proc (f: FrameInfo): bool =
      if f.core.log.toSeq.anyIt("is not empty: a project is made" in it.text):
        doAssert f.projectWindows.making, "New project closed on a refused Create"
        for mark in f.markNames("newproject.refusal:"):
          doAssert "is not empty: a project is made" in mark, mark
          doAssert f.projectWindows.place == places and f.projectWindows.data == @[field] and
            f.projectWindows.takePresets
          inc refusalFrames
          if refusalFrames >= 3:
            let screenshots = getEnv("VIEWSEG_SCREENSHOTS")
            if screenshots.len > 0: discard f.savePng(screenshots / "new-project-refusal.png")
            result = true
      else:
        let r = f.markOf("newproject.make")
        if r.size.x > 0 and wait mod 6 == 3: f.click(r.centre))

    proc refusals(f: FrameInfo): int =
      for line in f.core.log:
        if "is not empty: a project is made" in line.text: inc result

    proc dismissPending(how: string) =
      var before: int
      step("another Create waits for the job", proc (f: FrameInfo) =
        before = f.refusals()
        faultyfs.install()
        faultyfs.fault(occupied, fkHang, {foList})
        # On Windows the requested spelling differs from the occupied folder's.
        if occupied != dir: faultyfs.fault(dir, fkHang, {foList})
        f.click(f.markOf("newproject.make").centre), proc (f: FrameInfo): bool =
        doAssert f.projectWindows.making, "Create closed New project before the job answered"
        result = faultyfs.hung() > 0 and f.markNames("newproject.refusal:").len == 0)
      step("a pending draft cannot be edited or submitted", proc (f: FrameInfo) =
        f.click(f.markOf("newproject.name").centre), proc (f: FrameInfo): bool =
        doAssert not f.typing, "the name field took focus during creation"
        f.click(f.markOf("newproject.make").centre)
        result = true)
      if how == "Escape":
        step("Escape in the plot leaves New project open", proc (f: FrameInfo) =
          igSetWindowFocus_Str("###plot")
          f.pressKey(skEscape, true)
          f.pressKey(skEscape, false), proc (f: FrameInfo): bool =
          doAssert f.projectWindows.making, "Escape in the plot closed New project"
          igSetWindowFocus_Str("###newproject")
          result = true)
      step(how & " closes New project during creation", proc (f: FrameInfo) =
        case how
        of "Escape":
          f.pressKey(skEscape, true)
          f.pressKey(skEscape, false)
        of "Cancel":
          f.click(f.markOf("newproject.cancel").centre)
        else:
          let r = f.markOf("newproject")
          let halfBar = igFindWindowByName("###newproject").TitleBarHeight / 2
          f.click(vec2(r.pos.x + r.size.x - halfBar, r.pos.y + halfBar)),
          proc (f: FrameInfo): bool =
        doAssert f.core.log.toSeq.allIt("is not made: ask again once" notin it.text),
          "Create resubmitted while the job was running"
        if wait >= 12:
          doAssert not f.projectWindows.making, how & " left New project open"
        if not f.projectWindows.making:
          doAssert faultyfs.hung() > 0, "closing New project stopped the job"
          faultyfs.release(dir)
          if occupied != dir: faultyfs.release(occupied)
          setFsHook(nil)
          setIoHook(nil)
          result = true)
      step("the finished refusal appears in Messages", noop, proc (f: FrameInfo): bool =
        result = f.refusals() > before
        if result:
          doAssert not f.projectWindows.making and f.markNames("newproject.refusal:").len == 0)
      menu("", "New project...", @[], proc (f: FrameInfo): bool =
        result = f.projectWindows.making
        if result:
          doAssert f.markNames("newproject.refusal:").len == 0,
            "reopening New project showed an old refusal")
      press("newproject.place", @[places], proc (f: FrameInfo): bool =
        f.projectWindows.place == places)

    for dismissal in ["Escape", "Cancel", "X"]: dismissPending(dismissal)

    step("the folder is cleared for the next try", proc (f: FrameInfo) =
      removeFile(occupied / "notes.txt")
      removeDir(occupied), proc (f: FrameInfo): bool = true)
    # NewFramePost sees the release before Make is drawn. The previous frame's report has
    # already run, and this frame's report runs after Make applies its commands.
    var makeFrame: FrameInfo # the hook borrows this until the layout check starts
    var releaseHook: ImGuiID
    proc watchMake(f: FrameInfo) =
      makeFrame = f
      var hook = ImGuiContextHook(Type: ImGui_ContextHookType_NewFramePost,
        Callback: lagOnRelease, UserData: addr makeFrame)
      releaseHook = igAddContextHook(igGetCurrentContext(), addr hook)
    step("the core has no lag before clicking Make", watchMake, proc (f: FrameInfo): bool =
      doAssert "Lagging" notin f.core.arrangement, "the lag was put in before Make's release"
      result = true)
    step("click newproject.make with the core's arrangement out of date", noop,
      proc (f: FrameInfo): bool =
      let r = f.markOf("newproject.make")
      if r.size.x > 0 and wait mod 6 == 3: f.click(r.centre)
      result = f.core.inProject and f.core.project.dir == dir and
        f.windowTitle == "viewSEG - land"
      if result: doAssert not f.projectWindows.making, "the made project left New project open")
    proc stopWatchingMake(f: FrameInfo) =
      igRemoveContextHook(igGetCurrentContext(), releaseHook)
    proc layoutIsNow(f: FrameInfo): bool =
      var problems: seq[string] = @[]
      let text = readLayout(readFile(dir / "layout.nif"), "layout.nif", problems).imgui
      doAssert "Lagging" notin text and "[Docking]" in text, text
      result = true
    step("the new project's layout is the arrangement now", stopWatchingMake, layoutIsNow)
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
      f.core.project.survey == srLoaded and f.core.project.surveyHeld)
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
    step("the Survey rows count what the records database holds", noop,
      proc (f: FrameInfo): bool =
      let prefix = "project.survey:"
      for n in f.markNames(prefix):
        let held = heldRows(f.core.recordsFile)
        doAssert held.files > 0 and n[prefix.len .. ^1] == held.words,
          n & " against " & held.words
        return true
      result = false)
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
    let moved = places / "Moved"
    createDir(moved)
    let doc = ProjectDoc(id: "0123456789abcdef0123456789abcdef", name: "Moved", imported: fromUnix(
        1_704_067_200),
      unheld: @[SurveyEntry(kind: jkSps, original: placeOf(moved, survey.r))])
    writeFile(documentOf(moved), projectDocument(doc))
    steps.setLen 0
    step("the Project window offers Import again", noop, proc (f: FrameInfo): bool =
      f.markOf("project.survey.again").size.x > 0 and
        f.markOf("project.survey.notice").size.x > 0)
    step("the listed original can be picked", proc (f: FrameInfo) =
      if f.markOf("project.survey.unheld.0").size.x == 0:
        f.click(f.markOf("project.survey.header").centre), proc (f: FrameInfo): bool =
      doAssert f.markOf("project.survey.unheld.0").size.x > 0, "unmarked survey original"
      result = true)
    step("one click reads the original", proc (f: FrameInfo) =
      let shot = getEnv("VIEWSEG_SURVEY_NOTICE_PNG")
      if shot.len > 0: doAssert f.savePng(shot)
      f.click(f.markOf("project.survey.again").centre), proc (f: FrameInfo): bool =
      f.core.project.surveyHeld and f.core.project.survey == srLoaded and
        f.markOf("project.survey.again").size.x == 0)
    o2.project = some(moved)
    runSteps(steps, o2)
  echo "tguiproject: done"

  withFixtures marksFx:
    listMarks(marksFx)

when isMainModule:
  main()
