## The "Import survey" window's units in the running frontend, headless,
## driven by SDL events as the user's mouse sends them: an Import with no
## unit chosen sends the units the headers say, a unit chosen by hand is sent
## with the section collapsed, and warnings stay visible above Import.
##
## - Two files open: a SEG-D record whose headers say nothing of their
##   units, and a SEG-Y file whose binary header says feet, shown in the
##   plot. Project > Survey > Import survey...: the SEG-Y file's row reads feet. Add
##   files... (the test's dialog answers) with the survey's S, R and X
##   files, whose headers say "feet" and 0.3048006096 m a unit (H20, H201:
##   US survey feet, as the private land survey does): with nothing
##   typed, the survey's row reads US survey feet with "The SPS headers say
##   ..." under it, and the SEG-Y file's US survey feet with "The headers say
##   feet; taken as US survey feet, as the survey says";
## - metres chosen by hand for the survey: the box says so ("yours"), the
##   choice is the state's for those files, and the SEG-Y file's row keeps
##   its headers' feet (a conflict); "As the headers say" takes it back to US
##   survey feet;
## - the record chosen in the window's file box: its row reads US survey
##   feet, with "The headers do not say; taken as US survey feet, as the
##   survey says";
## - the section collapsed and a first Import with nothing chosen by hand
##   sends the headers' units (US survey feet for both); then US survey feet
##   confirmed by hand, the section collapsed and a second Import sends the
##   choice. The status bar
##   and the map label their coordinates "ftUS", and nothing says the units
##   disagree; the files imported, now on the map, are listed once (with
##   the loaded files, ticked), no longer also as added.
## - S in metres, R in feet, X and a six-line preview with both sections closed:
##   the disagreement and seismic unit conflict fit above Import, as does a
##   line-mapping problem after closing its section.
## - With a project and no seismic file, a file's own header warning and up to
##   four unreadable-header warnings fit above Import.
## - Reopening the window and adding a file again refresh its units. A loaded
##   row follows the header read by each import, including files outside the
##   watched folder and a change from metres back to feet.
## - After a rewrite, Files and Import survey agree on the type when the
##   file is added again. A loaded row without a cached header updates on
##   reopening or when watched. Messages reports each settled type change once
##   for loaded files only. The map keeps the loaded layer. An unknown row
##   explains its type in the tooltip and a click opens nothing.
##
## Seen to fail: with the survey's hand choice dropped on Import, the second
## Import's units were not the chosen ones; with the section's controls drawn
## unconditionally, the "start collapsed" checks found them open; with the
## unit warnings drawn only under the open header, "the disagreement is drawn"
## and "the file's unit conflict is still drawn" never came true.
## Drawing the conflict or header warnings in the scrolling child put them
## outside the footer. With line problems under their header, closing it hid
## them. A fixed footer left the disagreement outside it. Without an initial
## footer reservation, Import started outside the window. Without the cap, the
## fifth unreadable-header warning appeared.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves joinunits-*.png there.

import std/[assertions, math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/[app, joindialog]
import viewSEG/view/maplayers
import privatefiles
import utils/menunav
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

func bottomRight(r: Rect): Vec2 = vec2(r.pos.x + r.size.x, r.pos.y + r.size.y)

func aboveImport(f: FrameInfo; name: string): bool =
  let window = f.markOf("join")
  let button = f.markOf("join.run")
  let warning = f.markOf(name)
  let warningEnd = warning.bottomRight
  warning.size.x > 0 and warning.size.y > 0 and button.size.y > 0 and
    window.contains(warning.pos) and window.contains(warningEnd) and
    window.contains(button.bottomRight) and warningEnd.y <= button.pos.y

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

let shots = getEnv("VIEWSEG_SCREENSHOTS")

proc shot(f: FrameInfo; name: string) =
  if shots.len > 0:
    createDir(shots)
    discard f.savePng(shots / name)

proc drive(steps: seq[Step]; paths: seq[string]; dir: string; dialogs: DialogHook) =
  var at = 0
  var started = false
  var wait = 0
  var since = getMonoTime()
  var failed = ""
  var opened = false
  proc onFrame(f: FrameInfo) =
    if f.index == 0:
      f.keepInMainWindow()
      f.moveMouse(vec2(4, 4))
    let button = f.markOf("join.run")
    if not opened and button.size.y > 0:
      doAssert f.markOf("join").contains(button.bottomRight), "Import is outside the first frame"
      opened = true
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
        f.stop()
  let code = run(RunOptions(openPaths: paths, windowSize: (1400, 1000),
    theme: forceDark, userThemeDir: some(dir / "no-user-themes"),
    indexCacheDir: some(dir / "cache"), dialogs: dialogs, onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc unitsOnce() =
  withFixtures fx:
    let record = fx.stationsSegd()
    let segy = fx.surveySegy(measurementSystem = 2)
    let sps = fx.surveySpsIn("usft", "feet", "0.3048006096")
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[sps.s, sps.r, sps.x] else: @[]
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    let both = JoinUnits(survey: suUsFeet, file: suUsFeet, surveyFromHeaders: true,
      fileFromHeaders: true)
    step("the record shown", noop, proc (f: FrameInfo): bool =
      f.core.sessions.len == 1 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("the SEG-Y file open too", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpen, paths: @[segy])), proc (f: FrameInfo): bool =
      f.core.sessions.len == 2)
    var importFrames = 0
    step("Project > Survey > Import survey...", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
      discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
      f.markOf("join.add").size.x > 0)
    step("coordinates and units start collapsed", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("join.survey units").size.x == 0, "survey units start open"
      doAssert f.markOf("join.file units").size.x == 0, "file units start open"
      result = f.markOf("join.unit options").size.x > 0)
    step("open coordinates and units", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      f.markOf("join.coordinates").size.x > 0)
    step("the units before any survey file", noop, proc (f: FrameInfo): bool =
      result = f.markOf("join.file units").size.x > 0
      if result:
        # The plot shows the SEG-Y file, opened last: the window is about it.
        doAssert f.joinWindow.units == JoinUnits(file: suFeet,
          surveyFromHeaders: true, fileFromHeaders: true), "before: " & $f.joinWindow.units
        doAssert f.joinWindow.fileNote == "", f.joinWindow.fileNote
        f.shot("joinunits-1-empty.png"))
    var frames = 0
    step("Add files...", proc (f: FrameInfo) = f.click(f.markOf("join.add").centre),
      proc (f: FrameInfo): bool =
      inc frames
      frames > 8)
    step("the units read US survey feet", noop, proc (f: FrameInfo): bool =
      result = f.joinWindow.units == both and f.markOf("join.survey said").size.x > 0 and
        f.markOf("join.file note").size.x > 0
      if result:
        doAssert f.joinWindow.fileNote == "The headers say feet; taken as US survey feet, as " &
          "the survey says.", f.joinWindow.fileNote
        doAssert f.core.heads.len == 3, $f.core.heads.len
        for h in f.core.heads:
          doAssert h.done and h.head.unit == suUsFeet, $h
        doAssert f.markOf("join.survey disagree").size.x == 0
        doAssert f.markOf("join.file conflict").size.x == 0
        f.shot("joinunits-2-read.png"))
    step("the survey unit box is in view", proc (f: FrameInfo) = discard, proc (
        f: FrameInfo): bool =
      # the preview is above it: scroll the window down until it shows
      let (w, o) = (f.markOf("join"), f.markOf("join.survey units"))
      result = o.size.x > 0 and o.pos.y + o.size.y < w.pos.y + w.size.y - 40
      if not result: f.scrollWheel(f.markOf("join.add").centre, -3))
    proc pickIn(f: FrameInfo; combo, item: string): bool =
      ## Opens dropdown `combo` and clicks its `item`; true once it is shut.
      let at = f.markOf(combo & " " & item)
      if at.size.x > 0 and f.index mod 4 == 0: f.click(at.centre)
      elif at.size.x == 0 and f.index mod 8 == 0: f.click(f.markOf(combo).centre)
      at.size.x == 0
    step("metres chosen by hand for the survey", noop, proc (f: FrameInfo): bool =
      discard f.pickIn("join.survey units", $suMetres)
      result = f.joinWindow.units.survey == suMetres and f.markOf("join.survey yours").size.x > 0
      if result:
        doAssert not f.joinWindow.units.surveyFromHeaders
        var unit = suNotGiven
        doAssert f.core.unitChoices.chosenFor([sps.s, sps.r, sps.x], unit) and unit == suMetres
        # The record follows the survey, as nobody chose its unit.
        doAssert f.joinWindow.units.file == suFeet # (its headers' feet: metres conflicts)
        f.shot("joinunits-2b-yours.png"))
    step("collapsed: the file's unit conflict is visible above Import", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      result = f.markOf("join.survey units").size.x == 0 and
        f.aboveImport("join.file conflict")
      if result:
        f.shot("joinunits-2c-conflict-closed.png"))
    step("open it again", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      let combo = f.markOf("join.survey units")
      result = combo.size.y > 0 and combo.bottomRight.y < f.markOf("join.file conflict").pos.y
      if not result and f.index mod 8 == 0:
        f.scrollWheel(f.markOf("join.unit options").centre, -3))
    step("taken back: as the headers say", noop, proc (f: FrameInfo): bool =
      discard f.pickIn("join.survey units", "headers")
      result = f.joinWindow.units == both and f.markOf("join.survey yours").size.x == 0
      if result:
        doAssert f.core.unitChoices.surveys.len == 0, $f.core.unitChoices)
    step("the record chosen", proc (f: FrameInfo) =
      f.click(f.markOf("join.file").centre), proc (f: FrameInfo): bool =
      let item = f.markOf("join.file " & record.extractFilename)
      if item.size.x > 0 and f.index mod 4 == 0: f.click(item.centre)
      result = item.size.x == 0 and f.joinWindow.units == both and
        f.joinWindow.fileNote == "The headers do not say; taken as US survey feet, as the " &
          "survey says."
      if result:
        doAssert headerUnitOf(f.core.sessions[0].crs) == suNotGiven
        f.shot("joinunits-3-record.png"))
    let chosen = JoinUnits(survey: suUsFeet, file: suUsFeet, fileFromHeaders: true)
    step("collapse coordinates and units", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      f.markOf("join.survey units").size.x == 0 and f.joinWindow.units == both)
    var firstSerial = 0
    step("Import, nothing chosen by hand", proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > 0 and not f.core.importing and
        f.markOf("join.report").size.x > 0
      if result:
        firstSerial = f.core.joinReport.serial
        doAssert f.core.joinReport.outcome == joJoined, $f.core.joinReport.words
        let j = f.core.joinedOf(f.core.sessions[0].id)
        doAssert j >= 0 and f.core.joins[j].units == both, "the import's units from the " &
          "headers: " & (if j >= 0: $f.core.joins[j].units else: "no import")
        f.shot("joinunits-4-imported.png"))
    step("open coordinates and units again", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      f.markOf("join.survey units").size.x > 0)
    step("confirm US survey feet by hand", noop, proc (f: FrameInfo): bool =
      discard f.pickIn("join.survey units", $suUsFeet)
      result = f.joinWindow.units == chosen)
    step("collapse it again", proc (f: FrameInfo) =
      f.click(f.markOf("join.unit options").centre), proc (f: FrameInfo): bool =
      f.markOf("join.survey units").size.x == 0 and f.joinWindow.units == chosen)
    step("Import, chosen by hand", proc (f: FrameInfo) = f.click(f.markOf("join.run").centre),
      proc (f: FrameInfo): bool =
      result = f.core.joinReport.serial > firstSerial and not f.core.importing and
        f.markOf("join.report").size.x > 0
      if result:
        doAssert f.core.joinReport.outcome == joJoined, $f.core.joinReport.words
        let j = f.core.joinedOf(f.core.sessions[0].id)
        doAssert j >= 0 and f.core.joins[j].units == chosen, "the import's units: " &
          (if j >= 0: $f.core.joins[j].units else: "no import")
        doAssert f.core.unitsOf == "ftUS", "the map and the status bar say " & f.core.unitsOf
        doAssert f.core.unitsDisagree == "", f.core.unitsDisagree)
    step("the files imported listed once", noop, proc (f: FrameInfo): bool =
      for n in ["usft.s", "usft.r", "usft.x"]:
        doAssert f.markOf("join.survey " & n).size.x > 0, n & " is not listed as loaded"
        doAssert f.markOf("join.added " & n).size.x == 0, n & " is listed twice"
      true)
    drive(steps, @[record], fx.dir, answer)
    echo "tguijoinunits: ", steps.len, " steps, no unit typed"

proc warningsClosed() =
  ## Both unit warnings and a line-mapping problem fit above Import.
  withFixtures fx:
    let record = fx.surveySegy(measurementSystem = 2)
    let (s, x) = (fx.surveySpsIn("wm", "metres", "1"), fx.surveySpsIn("wf", "feet",
      "0.3048006096"))
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[s.s, x.r, s.x] else: @[]
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    var importFrames = 0
    step("Project > Survey > Import survey...", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
      discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
      f.markOf("join.add").size.x > 0 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("Add files...", proc (f: FrameInfo) = f.click(f.markOf("join.add").centre),
      proc (f: FrameInfo): bool =
      let preview = f.core.latestSurveyPreview
      preview.isSome and preview.get.lines.len == 6 and
        f.markOf("join.preview.box").size.y > 0 and
        f.markOf("join.survey disagree").size.y > 0)
    step("both unit warnings are visible with both headers closed", proc (f: FrameInfo) =
      discard, proc (f: FrameInfo): bool =
      doAssert f.markOf("join.survey units").size.y == 0, "Coordinates and units is open"
      doAssert f.markOf("join.line names").size.y == 0, "Line names and channels is open"
      doAssert f.aboveImport("join.survey disagree"), "survey disagreement is outside the footer"
      doAssert f.aboveImport("join.file conflict"), "seismic unit conflict is outside the footer"
      f.shot("joinunits-5-disagree-closed.png")
      true)
    step("scroll to Line names and channels", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      let header = f.markOf("join.line options")
      result = header.size.y > 0 and header.pos.y + header.size.y <
        f.markOf("join.file conflict").pos.y
      if not result: f.scrollWheel(f.markOf("join.add").centre, -3))
    step("open Line names and channels", proc (f: FrameInfo) =
      f.click(f.markOf("join.line options").centre), proc (f: FrameInfo): bool =
      let field = f.markOf("join.line names")
      result = field.size.y > 0 and field.pos.y + field.size.y <
        f.markOf("join.file conflict").pos.y
      if not result: f.scrollWheel(f.markOf("join.line options").centre, -3))
    step("focus the line names field", proc (f: FrameInfo) =
      f.click(f.markOf("join.line names").centre), proc (f: FrameInfo): bool = true)
    step("type an invalid line number", proc (f: FrameInfo) =
      f.typeText("West = abc"), proc (f: FrameInfo): bool =
      f.markOf("join.line problem").size.y > 0)
    step("the mapping warning is visible with both headers closed", proc (f: FrameInfo) =
      f.click(f.markOf("join.line options").centre), proc (f: FrameInfo): bool =
      result = f.markOf("join.line names").size.y == 0
      if result:
        doAssert f.markOf("join.survey units").size.y == 0, "Coordinates and units is open"
        doAssert f.aboveImport("join.line problem"), "line-mapping problem is outside the footer")
    drive(steps, @[record], fx.dir, answer)
    echo "tguijoinunits: unit and line-mapping warnings are visible above Import"

proc headerWarnings() =
  withFixtures fx:
    let survey = fx.surveySpsIn("conflicting", "metres", "0.3048")
    let project = fx.dir / "project"
    var missing: seq[string] = @[]
    for i in 1..5:
      missing.add fx.dir / ("missing" & $i & ".r")
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[survey.s] & missing else: @[]
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    step("make a project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: project)), proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == project)
    var importFrames = 0
    step("open Import survey in the project", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), proc (f: FrameInfo): bool =
      discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
      f.markOf("join.overwrite").size.y > 0 and f.markOf("join.none").size.y > 0)
    step("add files with conflicting or unreadable headers", proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), proc (f: FrameInfo): bool =
      result = f.markOf("join.survey warning").size.y > 0
      for path in missing:
        let i = f.core.surveyHead(path)
        result = result and i >= 0 and f.core.heads[i].done)
    step("the header warnings fit above Import", proc (f: FrameInfo) = discard,
      proc (f: FrameInfo): bool =
      doAssert f.aboveImport("join.survey warning"), "the survey header warning is hidden"
      doAssert f.markOf("join.unreadable missing5.r").size.y == 0,
        "the fifth unreadable-header warning appeared"
      for i in 0..<4:
        doAssert f.aboveImport("join.unreadable " & missing[i].extractFilename),
          "unreadable-header warning is hidden for " & missing[i].extractFilename
      true)
    drive(steps, @[], fx.dir, answer)

proc rewrittenKinds() =
  withFixtures fx:
    let sps = fx.surveySps()
    let dir = fx.dir / "listed"
    createDir(dir)
    let path = dir / "change.txt"
    copyFile(sps.x, path)
    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[path] else: @[]
    proc shows(f: FrameInfo; kind: FileKind): bool =
      let i = f.core.fileList.find(path)
      result = i >= 0 and f.core.fileList.entries[i].status == fsSteady and
        f.core.fileList.entries[i].size == getFileSize(path) and
        f.markOf("join.kind change.txt " & $kind).size.x > 0
      if result:
        doAssert f.core.fileList.entries.len == 1
        doAssert f.core.fileList.entries[i].kind == kind, "Files disagrees with Import"
    var steps: seq[Step] = @[]
    steps.add Step(name: "list X", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[dir])), done: proc (f: FrameInfo): bool =
      f.core.fileList.find(path) >= 0)
    var importFrames = 0
    steps.add Step(name: "open Import survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("menu.Project").centre), done: proc (f: FrameInfo): bool =
      discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
      f.markOf("join.add").size.x > 0)
    steps.add Step(name: "add X", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.shows(fkSpsRelation))
    steps.add Step(name: "show R in Files and Import", act: proc (f: FrameInfo) =
      rewriteFile(path, readFile(sps.r))
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.shows(fkSpsReceiver))
    steps.add Step(name: "show unknown in Files and Import", act: proc (f: FrameInfo) =
      rewriteFile(path, "unrecognised"), done: proc (f: FrameInfo): bool =
      f.shows(fkUnknown))
    proc reads(f: FrameInfo): int =
      result = 0
      for job in f.core.jobs.list:
        if job.spec.title == "Read the units of change.txt": inc result
    var before = 0
    steps.add Step(name: "remove the unknown file", act: proc (f: FrameInfo) =
      for entry in f.core.log:
        doAssert "change.txt now reads as" notin entry.text, "unloaded file warning"
      before = f.reads()
      removeWhenFree(path), done: proc (f: FrameInfo): bool =
      result = f.core.fileList.entries.len == 0 and f.core.heads.len == 1 and
        f.core.heads[0].problem.len > 0
      if result:
        doAssert f.reads() == before + 1, "expected one deletion check")
    drive(steps, @[], fx.dir, answer)

proc rewrittenUnits() =
  withFixtures fx:
    let path = fx.surveySpsIn("rewrite", "feet", "0.3048006096").s
    let watched = fx.dir / "watched.txt"
    let onMap = fx.dir / "on-map.txt"
    writeFile(watched, readFile(fx.surveySpsIn("watched", "metres", "1.0").s))
    writeFile(onMap, readFile(fx.surveySpsIn("on-map", "metres", "1.0").r))
    let original = readFile(path)
    let metres = original.replace("0.3048006096", "1.0000000000")
    proc rewrite(text: string) =
      let stamp = getLastModificationTime(path)
      rewriteFile(path, text)
      setLastModificationTime(path, stamp + initDuration(seconds = 4))

    let answer = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkJoinFiles: @[path] else: @[]
    var steps: seq[Step]
    var frames = 0
    proc openImport(): Step =
      var importFrames = 0
      Step(name: "open Import survey", act: proc (f: FrameInfo) =
        f.click(f.markOf("menu.Project").centre), done: proc (f: FrameInfo): bool =
        discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
        f.markOf("join.add").size.x > 0)
    proc shows(f: FrameInfo; unit: SurveyUnit; factor: string): bool =
      if f.joinWindow.units.survey == unit and f.markOf("join.preview.box").size.x > 0:
        let preview = f.core.latestSurveyPreview
        if preview.isSome:
          for line in preview.get.lines:
            if factor in line.text: return true
      result = false

    steps.add openImport()
    steps.add Step(name: "read the original units and preview", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.shows(suUsFeet, "0.3048006096"))
    steps.add Step(name: "Add the rewritten, still-listed file again", act: proc (f: FrameInfo) =
      rewrite(metres)
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      inc frames
      frames > 8)
    steps.add Step(name: "show the rewritten units after adding the same path", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool = f.shows(suMetres, "1.0000000000"))
    steps.add Step(name: "close Import survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      if f.markOf("join.add").size.x == 0:
        rewrite(metres)
        return true)
    steps.add openImport()
    steps.add Step(name: "show the rewritten units on reopening", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool =
      f.shows(suMetres, "1.0000000000"))
    steps.add Step(name: "leave the file out", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.leave rewrite.s").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.added rewrite.s").size.x == 0)
    steps.add Step(name: "show the rewritten units when the file is added again",
      act: proc (f: FrameInfo) =
      rewrite(original)
      f.click(f.markOf("join.add").centre),
      done: proc (f: FrameInfo): bool = f.shows(suUsFeet, "0.3048006096"))
    steps.add Step(name: "rewrite the listed file before Import", act: proc (f: FrameInfo) =
      rewrite(original)
      f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
      f.joinWindow.units.survey == suUsFeet)
    steps.add Step(name: "rewrite outside the watched folder", act: proc (f: FrameInfo) =
      rewrite(metres)
      f.moveMouse(vec2(4, 4)), done: proc (f: FrameInfo): bool = f.joinWindow.units.survey == suUsFeet)
    steps.add Step(name: "Import reads the rewritten file", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      f.core.joinReport.serial > 0 and not f.core.importing and
        f.markOf("join.report").size.x > 0)
    # the loaded row must show the metres of that import before the file goes back to feet
    steps.add Step(name: "the loaded row shows the metres Import read",
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      f.markOf("join.survey rewrite.s").size.x > 0 and
        f.joinWindow.units.survey == suMetres and f.core.joinReport.outcome == joMapOnly)
    # a second import, a new serial: its layer arrives after its read, and the file changes then
    var seenSerial = 0
    var rewroteAfter = false
    steps.add Step(name: "Import again after the rewrite", act: proc (f: FrameInfo) =
      seenSerial = f.core.joinReport.serial
      f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
      if f.core.joinReport.serial > seenSerial and not f.core.importing and not rewroteAfter:
        # the layer has just arrived: the file changes after Import's read
        rewroteAfter = true
        rewrite(original)
      rewroteAfter and f.markOf("join.report").size.x > 0)
    steps.add Step(name: "loaded row follows a rewrite after Import's read",
      act: proc (f: FrameInfo) = discard, done: proc (f: FrameInfo): bool =
      f.markOf("join.survey rewrite.s").size.x > 0 and
        f.joinWindow.units.survey == suUsFeet and f.core.joinReport.outcome == joMapOnly)
    steps.add Step(name: "reuse the units of a file already loaded on the map",
      act: proc (f: FrameInfo) = f.apply(Command(kind: ckLoadSurvey, paths: @[onMap])),
      done: proc (f: FrameInfo): bool =
      result = f.markOf("join.survey on-map.txt").size.x > 0
      if result:
        doAssert f.core.surveyHead(onMap) < 0, "a loaded file with known units reread its header")
    steps.add Step(name: "close before changing a loaded file", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.add").size.x == 0)
    steps.add Step(name: "replace the loaded R with X", act: proc (f: FrameInfo) =
      rewriteFile(onMap, readFile(fx.surveySps().x)), done: proc (f: FrameInfo): bool = true)
    steps.add openImport()
    steps.add Step(name: "show X on reopening the loaded R", act: proc (f: FrameInfo) =
      discard, done: proc (f: FrameInfo): bool =
      f.markOf("join.kind on-map.txt SPS X").size.x > 0)
    steps.add Step(name: "load S with known units", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckLoadSurvey, paths: @[watched])), done: proc (f: FrameInfo): bool =
      f.markOf("join.survey watched.txt").size.x > 0)
    steps.add Step(name: "watch the loaded S", act: proc (f: FrameInfo) =
      f.apply(Command(kind: ckBrowse, paths: @[fx.dir])), done: proc (f: FrameInfo): bool =
      f.core.fileList.find(watched) >= 0)
    proc checked(f: FrameInfo; kind: FileKind): bool =
      let i = f.core.fileList.find(watched)
      result = i >= 0 and f.core.fileList.entries[i].status == fsSteady and
        f.core.fileList.entries[i].kind == kind and
        f.markOf("join.kind watched.txt " & $kind).size.x > 0
      if result:
        let layer = f.core.survey.findFile(watched)
        doAssert layer >= 0 and f.core.survey.layers[layer].kind == fkSpsSource
        var count = 0
        for entry in f.core.log:
          if entry.text == "watched.txt now reads as " & $kind &
              "; the survey keeps what was loaded.":
            inc count
        doAssert count == 1, "expected one notice for " & $kind & ", got " & $count
    steps.add Step(name: "show R after rewriting the loaded S", act: proc (f: FrameInfo) =
      rewriteFile(watched, readFile(fx.surveySps().r)), done: proc (f: FrameInfo): bool =
      f.checked(fkSpsReceiver))
    steps.add Step(name: "show unknown for the loaded S", act: proc (f: FrameInfo) =
      rewriteFile(watched, "unrecognised"), done: proc (f: FrameInfo): bool =
      f.checked(fkUnknown))
    const row = "files.row watched.txt"
    steps.add Step(name: "close Import survey", act: proc (f: FrameInfo) =
      f.click(f.markOf("join.close").centre), done: proc (f: FrameInfo): bool =
      f.markOf("join.add").size.x == 0 and f.markOf(row).size.x > 0)
    steps.add Step(name: "explain the unknown row", act: proc (f: FrameInfo) =
      f.moveMouse(f.markOf(row).centre), done: proc (f: FrameInfo): bool =
      result = false
      for tip in f.markNames("files.tooltip " & watched):
        doAssert "neither a seismic nor a survey file" in tip, "missing unknown explanation"
        result = true)
    steps.add Step(name: "focus Files", act: proc (f: FrameInfo) =
      f.click(f.markOf(row).centre), done: proc (f: FrameInfo): bool = true)
    steps.add Step(name: "click the unknown row", act: proc (f: FrameInfo) =
      f.click(f.markOf(row).centre), done: proc (f: FrameInfo): bool =
      for job in f.core.jobs.list:
        doAssert job.spec.title != "Open watched.txt", "opened unknown as seismic"
      result = true)
    drive(steps, @[], fx.dir, answer)

# ------------------------------------------------ land survey: pictures --
# With `VIEWSEG_SCREENSHOTS=<dir>` and the private files present (local
# only): the land record, its S, R and X files (US survey feet)
# added in the window, the window before Import and after.

proc landSurvey(dir: string) =
  let survey = privateFiles("landSps", "landRps", "landXps")
  let record = privateFile("landSegd")
  let answer = proc (kind: DialogKind; location: string): seq[string] =
    if kind == dkJoinFiles: survey else: @[]
  var steps: seq[Step]
  steps.add Step(name: "the record", act: proc (f: FrameInfo) = discard,
    done: proc (f: FrameInfo): bool =
    f.core.sessions.len == 1 and f.core.panels[f.core.findPanel(MainPanel)].laidOut)
  var importFrames = 0
  steps.add Step(name: "Project > Survey > Import survey...", act: proc (f: FrameInfo) =
    f.click(f.markOf("menu.Project").centre), done: proc (f: FrameInfo): bool =
    discard f.chooseProjectItem("Survey", "Import survey...", importFrames)
    f.markOf("join.add").size.x > 0)
  steps.add Step(name: "open coordinates and units", act: proc (f: FrameInfo) =
    f.click(f.markOf("join.unit options").centre), done: proc (f: FrameInfo): bool =
    f.markOf("join.survey units").size.x > 0)
  var frames = 0
  steps.add Step(name: "Add files...", act: proc (f: FrameInfo) =
    f.click(f.markOf("join.add").centre), done: proc (f: FrameInfo): bool =
    inc frames
    frames > 8)
  steps.add Step(name: "the units read", act: proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
    done: proc (f: FrameInfo): bool =
    result = f.joinWindow.units == JoinUnits(survey: suUsFeet, file: suUsFeet,
      surveyFromHeaders: true, fileFromHeaders: true) and
      f.markOf("join.survey said").size.x > 0
    if result:
      echo "tguijoinunits: land survey: ", f.joinWindow.fileNote
      discard f.savePng(dir / "joinunits-land-1.png"))
  steps.add Step(name: "Import", act: proc (f: FrameInfo) =
    f.click(f.markOf("join.run").centre), done: proc (f: FrameInfo): bool =
    result = f.core.joinReport.serial > 0 and not f.core.importing and
      f.markOf("join.report").size.x > 0 and f.core.unitsOf == "ftUS"
    if result:
      f.moveMouse(vec2(4, 4))
      discard f.savePng(dir / "joinunits-land-2.png"))
  let tmp = getTempDir() / ("viewseg-joinunits-" & $getCurrentProcessId())
  drive(steps, @[record], tmp, answer)
  removeDir(tmp)
  echo "tguijoinunits: saved ", dir / "joinunits-land-1.png", " and -2.png"

proc main*() =

  warningsClosed()
  headerWarnings()
  rewrittenKinds()
  unitsOnce()
  rewrittenUnits()

  if shots.len > 0 and privateFile("landSegd").len > 0 and
      privateFiles("landSps", "landRps", "landXps").len == 3:
    createDir(shots)
    landSurvey(shots)

when isMainModule:
  main()
