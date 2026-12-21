## The Project window's QC limits section and the Settings line that points to it, in the
## running frontend, headless, driven by real clicks and typing:
##
## - a project shows it collapsed; opened, it shows the program's amplitude, noise and
##   position values and says so (the marks `project.qc.<part> program`), and stores nothing;
## - 25 typed in the spike factor box is stored in the project (`ckQcLimits`), the section says
##   "this project's", and the project closed and opened again still has it;
## - a spike factor of -1 is refused: the section says why (`project.qc.refused`) and the
##   stored 25 stays;
## - typing 1e999 into Minimum SNR is refused under the section and keeps the previous limit;
## - Settings and Project name the stored noise fields, and changing a program value
##   still changes an inherited field;
## - "Use the program's" is beside a group this project keeps, absent for the program's, and a
##   click returns that group's label to "the program's".
##
## Screenshots go to the folder named by VIEWSEG_SCREENSHOTS when it is set.
##
## Seen to fail: without the sentence, "the section does not say the stored counts stay".
## With the section not drawn, "the section is there, collapsed" did not happen.
## With the old 28-font-height default, the Project window did not reach 85% of the work area.
## With the 85% cap removed, the Project window exceeded 85% of the work area.
## With no button beside a project's group, "the button is only
## beside a project's group" did not happen.
## Sending all effective noise fields failed "station count edit submitted the inherited time".
## Using the group flag for Settings failed "Settings claimed the radius".
## Using the group flag for Project failed "Project omitted the template override".
## Listing every field failed "Settings claimed the radius". Dropping the empty-mask
## fallback failed "Project omitted the program source".
## With no minimum SNR control, "the minimum SNR box is offered" did not happen.
## Hiding the refusal failed "minimum SNR refusal must be shown below the field".
## Showing Clear with an unset minimum SNR failed the initial check that Clear is hidden.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, noisearea, qclimits, state]
import viewSEG/ui/imgui/[app, projectwindow]
import viewSEG/view/theme
import utils/[fixtures, waiting]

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
        discard f.savePng(getTempDir() / "tguiprojectlimits-failed.png")
        f.stop()
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    if shots.len > 0: createDir(shots)
    let job = fx.dir / "jobs" / "job"
    createDir(fx.dir / "field")

    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shot(name: string; f: FrameInfo) =
      if shots.len > 0: discard f.savePng(shots / (name & ".png"))
    proc reach(f: FrameInfo; window, mark: string): bool =
      ## Brings `mark` into view in `window` by the wheel; true when it is.
      let w = f.markOf(window)
      let r = f.markOf(mark)
      if w.size.x <= 0 or r.size.x <= 0: return false
      let c = r.centre
      if c.y > w.pos.y + w.size.y - 8 or c.y < w.pos.y + 40:
        if wait mod 4 == 1:
          f.moveMouse(w.centre)
          f.scrollWheel(w.centre, if c.y > w.pos.y + w.size.y - 8: -3 else: 3)
        return false
      true
    proc clickIn(window, mark: string; then: proc (f: FrameInfo): bool) =
      step("click " & mark, noop, proc (f: FrameInfo): bool =
        result = then(f) # (a section left open stays open: no click then)
        if not result and f.reach(window, mark) and wait mod 6 == 3:
          f.click(f.markOf(mark).centre))
    proc show(window, mark: string; name: string) =
      step("bring " & mark & " into view", noop, proc (f: FrameInfo): bool =
        if f.reach(window, mark):
          f.moveMouse(vec2(4, 4)) # no tooltip over the picture
          if wait > 6:
            shot(name, f)
            return true)
    proc typeIn(mark, text: string) =
      step("focus " & mark, noop, proc (f: FrameInfo): bool =
        if not f.typing and f.reach("project", mark) and wait mod 6 == 3:
          f.click(f.markOf(mark).centre)
        f.typing)
      step("type " & text, proc (f: FrameInfo) = f.typeText(text),
        proc (f: FrameInfo): bool = wait > 3)
      step("Enter", proc (f: FrameInfo) = f.pressKey(skEnter, true),
        proc (f: FrameInfo): bool =
        f.pressKey(skEnter, false)
        true)
    proc openProjectWindow() =
      step("Project > Project settings...", proc (f: FrameInfo) = f.click(f.markOf(
          "menu.Project").centre),
        proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Project settings...")
        if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
        f.projectWindows.shown and f.markOf("project.sensors").size.x > 0)

    step("the program is up", noop, proc (f: FrameInfo): bool = f.markOf("menu.Project").size.x > 0)
    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", noop, proc (f: FrameInfo): bool = f.core.inProject)
    openProjectWindow()
    step("the first Project window uses the work-area cap", noop, proc (f: FrameInfo): bool =
      let height = f.markOf("project").size.y
      let capped = f.workArea().size.y * 0.85
      doAssert abs(height - capped) <= 2,
        "first Project window height: " & $height & " px, expected 85% of the work area (" &
          $capped & " px)"
      true)
    proc makeJob(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
    step("a project is made", makeJob, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.dir == job)
    step("the section is there, collapsed", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.amplitude program").size.x == 0, "open at first"
      f.markOf("project.qclimits").size.x > 0 or f.reach("project", "project.qclimits"))
    clickIn("project", "project.qclimits", proc (f: FrameInfo): bool =
      f.markOf("project.qc.amplitude program").size.x > 0)
    step("the program's values are shown and nothing is stored", noop,
      proc (f: FrameInfo): bool =
      doAssert f.markNames("project.qc.noise source ") ==
        @["project.qc.noise source Noise settings come from the program."],
        "Project omitted the program source"
      doAssert f.markOf("project.qc.tolerance program").size.x > 0
      doAssert f.markNames("project.qc.counts:") == @["project.qc.counts:Changing a limit " &
        "leaves stored job counts and earlier reports as they were."],
        "the section does not say the stored counts stay"
      doAssert not f.core.project.doc.qcLimits.stored
      true)
    show("project", "project.qc.spikeFactor", "1-program")

    step("the minimum SNR box is offered", noop, proc (f: FrameInfo): bool =
      f.markOf("project.qc.minSnrDb").size.x > 0 or f.reach("project", "project.qc.minSnrDb"))
    step("the minimum SNR starts unset", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.qcLimits.minSnrDb.isNone
      doAssert f.markOf("project.qc.clearSnr").size.x == 0
      true)
    typeIn("project.qc.minSnrDb", "0")
    step("zero is stored as minimum SNR", noop, proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.minSnrDb == some(0.0))

    typeIn("project.qc.minSnrDb", "1e999")
    step("the infinite minimum SNR is refused and zero stays", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.qcLimits.minSnrDb == some(0.0), "the previous minimum SNR stays"
      if wait < 2: return false
      let refusal = f.markOf("project.qc.refused")
      doAssert refusal.size.x > 0 and refusal.pos.y > f.markOf("project.qc.minSnrDb").pos.y,
        "minimum SNR refusal must be shown below the field"
      true)

    typeIn("project.qc.spikeFactor", "25")
    step("25 is stored", noop, proc (f: FrameInfo): bool =
      let l = f.core.project.doc.qcLimits
      l.hasAmplitude and l.amplitude.spikeFactor == 25.0)
    step("the section says this project's", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.amplitude program").size.x == 0
      doAssert f.core.project.doc.qcLimits.amplitude.outlierZ == 3.5, "the others keep"
      f.markOf("project.qc.amplitude project").size.x > 0)
    show("project", "project.qc.spikeFactor", "2-project")

    typeIn("project.qc.spikeFactor", "-1")
    step("the refusal is said", noop, proc (f: FrameInfo): bool =
      f.markOf("project.qc.refused").size.x > 0)
    step("and 25 stays", noop, proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.amplitude.spikeFactor == 25.0)
    show("project", "project.qc.refused", "3-refused")

    proc closeJob(f: FrameInfo) = f.apply Command(kind: ckCloseProject)
    step("the project is closed", closeJob, proc (f: FrameInfo): bool =
      f.core.project.dir == f.core.defaultProjectDir)
    proc openJob(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: job)
    step("and opened again", openJob, proc (f: FrameInfo): bool =
      f.core.inProject and
        f.core.project.doc.qcLimits.hasAmplitude)
    step("25 is still there", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.qcLimits.amplitude.spikeFactor == 25.0
      doAssert f.core.project.doc.qcLimits.minSnrDb == some(0.0), "minimum SNR was not saved"
      f.markOf("project.qc.amplitude project").size.x > 0)
    clickIn("project", "project.qc.clearSnr", proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.minSnrDb.isNone)
    step("the button is only beside a project's group", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.useprogram.noise").size.x == 0, "a program's group"
      doAssert f.markOf("project.qc.useprogram.tolerance").size.x == 0, "a program's group"
      f.markOf("project.qc.useprogram.amplitude").size.x > 0 or
        f.reach("project", "project.qc.useprogram.amplitude"))
    clickIn("project", "project.qc.useprogram.amplitude", proc (f: FrameInfo): bool =
      not f.core.project.doc.qcLimits.hasAmplitude and
        f.markOf("project.qc.amplitude program").size.x > 0 and
        f.markOf("project.qc.useprogram.amplitude").size.x == 0)

    proc keepShortTime(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, origin: coAgent,
        noiseOptions: NoiseOptions(choice: nocAuto, edgeMs: 0.0001))
    step("keep a short global noise time", keepShortTime, proc (f: FrameInfo): bool =
      f.core.noiseInEffect.choice == ncAuto and f.core.noiseInEffect.edgeMs == 0.0001)
    clickIn("project", "project.qc.noise choice steps", proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.refused").size.x == 0,
        "station count edit submitted the inherited time"
      let limits = f.core.project.doc.qcLimits
      if limits.hasNoise:
        doAssert limits.noiseSet == {NoiseKept.Area}, "station count edit kept unedited fields"
        doAssert f.core.noiseInEffect.choice == ncSteps and f.core.noiseInEffect.edgeMs == 0.0001
      limits.hasNoise)
    step("close the project after the station count edit", closeJob,
      proc (f: FrameInfo): bool = f.core.project.dir == f.core.defaultProjectDir)
    step("reopen the project with just its noise choice", openJob, proc (f: FrameInfo): bool =
      result = f.core.project.dir == job and f.core.inProject
      if result:
        doAssert f.core.project.doc.qcLimits.noiseSet == {NoiseKept.Area}
        doAssert f.core.noiseInEffect.choice == ncSteps and f.core.noiseInEffect.edgeMs == 0.0001)
    clickIn("project", "project.qc.useprogram.noise", proc (f: FrameInfo): bool =
      not f.core.project.doc.qcLimits.hasNoise)
    proc restoreGlobalTime(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, origin: coAgent,
        noiseOptions: NoiseOptions(edgeMs: NoiseSettings().edgeMs))
    step("restore the global noise time", restoreGlobalTime, proc (f: FrameInfo): bool =
      f.core.noiseInEffect.edgeMs == NoiseSettings().edgeMs)

    # Settings: the line is there once the project stores its own noise area.
    step("Project", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool = f.markOf("menu.Program settings...").size.x > 0)
    step("Program settings...", proc (f: FrameInfo) = f.click(f.markOf(
        "menu.Program settings...").centre),
      proc (f: FrameInfo): bool = f.markOf("settings.noise").size.x > 0)
    step("no line before the project stores noise", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("settings.noise project").size.x == 0
      wait > 6)
    proc keepTemplateOnly(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, noiseOptions: NoiseOptions(choice: nocRadius))
      f.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoiseFields: {NoiseKept.TemplateOnly})
    step("keep only the template checkbox in the project", keepTemplateOnly,
      proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.noiseSet == {NoiseKept.TemplateOnly} and
        f.core.noiseInEffect.choice == ncRadius)
    step("Settings names only the stored checkbox", noop, proc (f: FrameInfo): bool =
      let lines = f.markNames("settings.noise source ")
      doAssert lines.len == 1 and
        "Project noise overrides: template restriction." in lines[0], "Settings claimed the radius"
      true)
    step("Project names only the stored checkbox", noop, proc (f: FrameInfo): bool =
      let lines = f.markNames("project.qc.noise source ")
      doAssert lines.len == 1 and
        "Project noise overrides: template restriction." in lines[0],
        "Project omitted the template override"
      true)
    proc changeRadius(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, noiseOptions: NoiseOptions(radius: 650))
    step("change the inherited radius", changeRadius,
      proc (f: FrameInfo): bool =
      f.core.noiseInEffect.radius == 650 and
        f.core.project.doc.qcLimits.noiseSet == {NoiseKept.TemplateOnly})
    proc restoreChoice(f: FrameInfo) =
      f.apply Command(kind: ckNoiseOptions, noiseOptions: NoiseOptions(choice: nocAuto))
    step("restore the program's choice", restoreChoice,
      proc (f: FrameInfo): bool = f.core.noiseInEffect.choice == ncAuto)
    proc storeNoise(f: FrameInfo) =
      var n = f.core.settings.noise
      n.choice = ncRadius
      n.radius = 750
      f.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: n)
    step("the project stores a noise area", storeNoise, proc (f: FrameInfo): bool =
      f.core.project.doc.qcLimits.hasNoise)
    step("the Settings line is there", noop, proc (f: FrameInfo): bool =
      doAssert f.core.settings.noise.choice != ncRadius, "Settings keeps the program's value"
      f.markOf("settings.noise project").size.x > 0 or f.reach("settings", "settings.noise"))
    show("settings", "settings.noise project", "5-settings")

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
  echo "tguiprojectlimits: done"

when isMainModule:
  main()
