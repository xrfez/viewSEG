## The Project window's QC limits section and the Settings line that points to it, in the
## running frontend, headless, driven by real clicks and typing:
##
## - with no project open the section is absent;
## - a project shows it collapsed; opened, it shows the program's amplitude, noise and
##   position values and says so (the marks `project.qc.<part> program`), and stores nothing;
## - 25 typed in the spike factor box is stored in the project (`ckQcLimits`), the section says
##   "this project's", and the project closed and opened again still has it;
## - a spike factor of -1 is refused: the section says why (`project.qc.refused`) and the
##   stored 25 stays;
## - Settings (Tools > Settings...) shows the line "The open project uses its own noise area"
##   only once the project stores its noise area;
## - a read-only project shows the section, says why, and its boxes take no typing;
## - "Use the program's" is beside a group this project keeps, absent for the program's, and a
##   click returns that group's label to "the program's". In a read-only project the button is
##   disabled and a click changes nothing.
##
## Screenshots go to the folder named by VIEWSEG_SCREENSHOTS when it is set.
##
## Seen to fail: with the section not drawn, "the section is there, collapsed" did not happen;
## with the boxes not disabled in a read-only project, "the box took the keyboard in a
## read-only project" failed. With no button beside a project's group, "the button is only
## beside a project's group" did not happen.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os]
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
    let held = fx.dir / "held"
    createDir(fx.dir / "field")

    # Another instance holds a project, so the window opens it read-only.
    var owner = initAppState()
    owner.rememberFilesIn(fx.dir / "owner-config")
    owner.apply Command(kind: ckNewProject, projectPath: held)
    doAssert waitUntil((discard owner.drainInbox(); owner.inProject))
    var heldAmp = AmplitudeParams()
    heldAmp.spikeFactor = 9
    owner.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: heldAmp)
    owner.flushFiles()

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
      step("Project > Project...", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
        proc (f: FrameInfo): bool =
        let it = f.markOf("menu.Project...")
        if it.size.x > 0 and not f.projectWindows.shown and wait mod 5 == 0: f.click(it.centre)
        f.projectWindows.shown and f.markOf("project.sensors").size.x > 0)

    step("the program is up", noop, proc (f: FrameInfo): bool = f.markOf("menu.Project").size.x > 0)
    openProjectWindow()
    step("no project: no section", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qclimits").size.x == 0, "the section with no project"
      wait > 10)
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
      doAssert f.markOf("project.qc.noise program").size.x > 0
      doAssert f.markOf("project.qc.tolerance program").size.x > 0
      doAssert not f.core.project.doc.qcLimits.stored
      true)
    show("project", "project.qc.spikeFactor", "1-program")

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
    step("the project is closed", closeJob, proc (f: FrameInfo): bool = not f.core.inProject)
    proc openJob(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: job)
    step("and opened again", openJob, proc (f: FrameInfo): bool =
      f.core.inProject and not f.core.project.readOnly and
        f.core.project.doc.qcLimits.hasAmplitude)
    step("25 is still there", noop, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.qcLimits.amplitude.spikeFactor == 25.0
      f.markOf("project.qc.amplitude project").size.x > 0)
    step("the button is only beside a project's group", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.useprogram.noise").size.x == 0, "a program's group"
      doAssert f.markOf("project.qc.useprogram.tolerance").size.x == 0, "a program's group"
      f.markOf("project.qc.useprogram.amplitude").size.x > 0 or
        f.reach("project", "project.qc.useprogram.amplitude"))
    clickIn("project", "project.qc.useprogram.amplitude", proc (f: FrameInfo): bool =
      not f.core.project.doc.qcLimits.hasAmplitude and
        f.markOf("project.qc.amplitude program").size.x > 0 and
        f.markOf("project.qc.useprogram.amplitude").size.x == 0)

    # Settings: the line is there once the project stores its own noise area.
    step("Tools", proc (f: FrameInfo) = f.click(f.markOf("menu.Tools").centre),
      proc (f: FrameInfo): bool = f.markOf("menu.Settings...").size.x > 0)
    step("Settings...", proc (f: FrameInfo) = f.click(f.markOf("menu.Settings...").centre),
      proc (f: FrameInfo): bool = f.markOf("settings.noise").size.x > 0)
    step("no line before the project stores noise", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("settings.noise project").size.x == 0
      wait > 6)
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

    # A read-only project.
    step("the project is closed again", closeJob, proc (f: FrameInfo): bool =
      not f.core.inProject)
    proc openHeld(f: FrameInfo) = f.apply Command(kind: ckOpenProject, projectPath: held)
    step("the read-only project is opened", openHeld, proc (f: FrameInfo): bool =
      f.core.inProject and f.core.project.readOnly and
        f.markOf("project.qclimits").size.x > 0)
    step("Settings is closed by its X", noop, proc (f: FrameInfo): bool =
      let w = f.markOf("settings")
      if w.size.x > 0 and wait mod 6 == 3:
        f.click(vec2(w.pos.x + w.size.x - 16, w.pos.y + 11))
      w.size.x == 0)
    clickIn("project", "project.qclimits", proc (f: FrameInfo): bool =
      f.markOf("project.qc.readonly").size.x > 0)
    step("the button is disabled", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("project.qc.amplitude project").size.x > 0
      doAssert f.markOf("project.qc.useprogram.noise").size.x == 0
      f.markOf("project.qc.useprogram.amplitude.disabled").size.x > 0 or
        f.reach("project", "project.qc.useprogram.amplitude"))
    step("a click on the disabled button changes nothing", noop, proc (f: FrameInfo): bool =
      if f.reach("project", "project.qc.useprogram.amplitude") and wait mod 6 == 3:
        f.click(f.markOf("project.qc.useprogram.amplitude").centre)
      doAssert f.core.project.doc.qcLimits.hasAmplitude
      doAssert f.core.project.doc.qcLimits.amplitude.spikeFactor == 9
      wait > 20)
    step("the box takes no typing", noop, proc (f: FrameInfo): bool =
      if f.reach("project", "project.qc.spikeFactor") and wait mod 6 == 3:
        f.click(f.markOf("project.qc.spikeFactor").centre)
      doAssert not f.typing, "the box took the keyboard in a read-only project"
      wait > 40)
    show("project", "project.qc.readonly", "4-read-only")
    proc sendAnyway(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: 5)
    step("a value sent anyway is not stored", sendAnyway, proc (f: FrameInfo): bool =
      doAssert f.core.project.doc.qcLimits.hasAmplitude
      doAssert f.core.project.doc.qcLimits.amplitude.spikeFactor == 9
      doAssert not f.core.project.doc.qcLimits.hasPositionTolerance
      wait > 6)

    let opts = RunOptions(windowSize: (1400, 900), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    runSteps(steps, opts)
    discard owner.shutdown()
  echo "tguiprojectlimits: done"

when isMainModule:
  main()
