## A project change as a new start of the program, without a window (core/app/relaunch):
##
## - with it on and a project open, Open records the request for a new start in the project
##   asked for once a job checks its folder, and leaves the session project in place;
##   opening the project that is open asks for nothing;
## - New makes the project's folder on its job, does not open it, lets its lock go, and then
##   asks for the new start in it; a make that fails says why and asks for nothing;
## - Close asks for a new start in the default project (and it is no longer the project
##   reopened at the next start); Close in the default asks for nothing;
## - an agent below keep is refused as before, and asks for nothing; an agent's Open and New
##   ask for the new start as the agent's (`relaunchBy`);
## - the quit lets go a project's lock noted for release whose job has not run;
## - with it off (the state of a test without the window) Open still changes the project
##   inside the program;
## - the new copy's command line: agent control on at the same socket and level when it is on
##   now, the level alone when the run was given one, never a file; the project, or the
##   default project with nothing after `--project=`; `--project-by-agent` after it when an
##   agent asked.
##
## Seen to fail: with `openProject` and the close arm not looking at the request, "Open did
## not ask for a new start"; with the request made before the make job, "New asked before the
## project was made"; with `tookMade` left out of `takeOpened`, "New did not ask for a new
## start once made"; with the made project's lock kept, "the made project's lock is still
## held"; with `relaunchArgs` passing the level only with agent control on, "--mcp-level given
## at the start was not passed on"; with `relaunchArgs` leaving out who asked, "an agent's
## project was not passed on as the agent's"; with `letGoStaged` left out of `shutdown`, "a
## lock noted for release is still held after the quit".
##
## Restoring the old Close text in the menu and Project window fails both tooltip checks.
## Looking for LF alone left CR in a Windows system error's first line.
## Needs a display for the two Close tooltips.
## With `relaunchArgs` leaving out fullscreen, "fullscreen was not passed on"; with
## `screenCornered` ignoring the corner, "not the screen it was on"; with it giving screen 0
## for a gone one, "a gone screen: not the primary".

import std/[monotimes, options, os, sequtils, strutils, times]
import viewSEG/core/[agentlevels, filesystem, geometry, jobs, project, projectjobs, screens, state]
import viewSEG/core/app/[defaultproject, relaunch]
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures, waiting]

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  ## A run whose settings folder is `config`, in its default project, as a window start
  ## leaves it, with project changes as new starts.
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0),
    "the default project was not opened"
  result.relaunchOnProjectChange(true)

proc said(st: AppState; part: string): int =
  ## How many messages of the log hold `part`.
  for e in st.log:
    if part in e.text: inc result

proc finish(st: var AppState) =
  discard st.settled(st.jobs.active.len == 0)
  discard st.shutdown()

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; r: Rect) =
  f.moveMouse(r.centre)
  f.pressMouse(r.centre, true)
  f.pressMouse(r.centre, false)

proc checkCloseTooltips(config, project: string) =
  const Expected = "Restart in the default project. If it is already open, nothing changes."
  let deadline = getMonoTime() + initDuration(seconds = 15)
  var stage = 0
  var wrong: seq[string] = @[]
  proc sawTip(f: FrameInfo; mark: string): bool =
    let prefix = mark & ".tip:"
    let shown = f.markNames(prefix)
    if shown.len == 0: return false
    let text = shown[0][prefix.len .. ^1]
    if text != Expected: wrong.add mark & " showed " & text
    true
  proc look(f: FrameInfo) =
    f.keepInMainWindow()
    case stage
    of 0:
      let item = f.markOf("menu.Project")
      if f.core.inProject and item.size.x > 0 and f.index > 2:
        f.click(item)
        inc stage
    of 1:
      let item = f.markOf("menu.Close project")
      if f.sawTip("menu.Close project"): inc stage
      elif item.size.x > 0: f.moveMouse(item.centre)
    of 2:
      let item = f.markOf("menu.Project settings...")
      if item.size.x > 0:
        f.click(item)
        inc stage
    of 3:
      let window = f.markOf("project")
      let item = f.markOf("project.close")
      if f.sawTip("project.close"): inc stage
      elif item.size.x > 0 and item.pos.y + item.size.y < window.pos.y + window.size.y:
        f.moveMouse(item.centre)
      elif window.size.x > 0 and f.index mod 6 == 0:
        f.moveMouse(window.centre)
        f.scrollWheel(window.centre, -4)
    else: discard
    if stage == 4 or getMonoTime() > deadline: f.stop()
  let code = run(RunOptions(persist: true, project: some(project), configDir: some(config),
    logDir: some(config / "logs"), indexCacheDir: some(config / "index"),
    userThemeDir: some(config / "themes"), windowSize: (1400, 900), onFrame: look))
  doAssert code == 0 and stage == 4, "did not see both Close tooltips, stopped at " & $stage
  doAssert wrong.len == 0, wrong.join("\n")

proc main*() =
  install()
  withFixtures fx:
    let config = fx.dir / "config"
    let home = canonical(config / DefaultProjectName)
    let job = canonical(fx.dir / "Job")
    block made:
      var holder = initAppState()
      holder.rememberFilesIn(fx.dir / "config0")
      holder.apply Command(kind: ckNewProject, projectPath: job)
      doAssert holder.settled(holder.inProject and holder.jobs.active.len == 0)
      holder.finish()
    block openAsks:
      var st = start(config)
      let revision = st.project.revision
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert not st.relaunchWanted, "Open asked before the folder was checked"
      doAssert st.settled(st.relaunchWanted and st.jobs.active.len == 0),
        "Open did not ask for a new start"
      doAssert st.relaunchProject == job, st.relaunchProject
      doAssert st.jobs.active.len == 0, "Open switched inside the program: " &
        $st.jobs.active.mapIt(it.spec.title)
      doAssert st.settled(st.jobs.active.len == 0)
      doAssert st.project.dir == home and st.project.revision == revision,
        "Open switched inside the program"
      doAssert st.said("viewSEG starts again in the project " & job) == 1
      doAssert st.said(startsAgainWords(job) & ": the window closes") == 1
      doAssert st.relaunchBy == coWindow
      # a second change asked for meanwhile does not replace the first
      st.apply Command(kind: ckCloseProject)
      doAssert st.relaunchProject == job, st.relaunchProject
      st.finish()
    block openTheOpenOneAsksNothing:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: home)
      doAssert not st.relaunchWanted
      doAssert st.said("is open already") == 1
      st.finish()
    block agentBelowKeepAsksNothing:
      var st = start(config)
      st.useLiveAgentLevel(alChange)
      st.apply Command(kind: ckOpenProject, projectPath: job, origin: coAgent)
      doAssert not st.relaunchWanted, "an agent below keep asked for a new start"
      st.finish()
    block agentAsksAsTheAgent:
      var st = start(config)
      st.useLiveAgentLevel(alKeep)
      st.apply Command(kind: ckOpenProject, projectPath: job, origin: coAgent)
      doAssert st.settled(st.relaunchWanted and st.jobs.active.len == 0)
      doAssert st.relaunchBy == coAgent, "not asked as the agent's"
      st.finish()
      var made = start(config)
      made.useLiveAgentLevel(alKeep)
      made.apply Command(kind: ckNewProject, projectPath: canonical(fx.dir / "ByAgent"),
        origin: coAgent)
      doAssert made.settled(made.relaunchWanted and made.jobs.active.len == 0)
      doAssert made.relaunchBy == coAgent, "New was not asked as the agent's"
      made.finish()
    block newMakesThenAsks:
      let fresh = canonical(fx.dir / "Fresh")
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: fresh)
      doAssert not st.relaunchWanted, "New asked before the project was made"
      doAssert st.settled(st.relaunchWanted and st.jobs.active.len == 0),
        "New did not ask for a new start once made"
      doAssert st.relaunchProject == fresh, st.relaunchProject
      doAssert fileExists(fresh / ProjectFileName), "the project was not made"
      doAssert st.project.dir == home, "the made project was opened here: " & st.project.dir
      doAssert st.said("Made the project Fresh") == 1
      var next = initAppState() # the new start, which takes the made project's lock
      next.rememberFilesIn(fx.dir / "config1")
      next.apply Command(kind: ckOpenProject, projectPath: fresh)
      doAssert next.settled(next.jobs.active.len == 0)
      doAssert next.project.dir == fresh and next.openRefusal.len == 0,
        "the made project's lock is still held: " & next.openRefusal
      next.finish()
      st.finish()
    block failedMakeAsksNothing:
      let broken = canonical(fx.dir / "Broken")
      var st = start(config)
      fault(broken, fkFail, {foWrite})
      st.apply Command(kind: ckNewProject, projectPath: broken)
      doAssert st.settled(st.jobs.active.len == 0)
      fault(broken, fkNone)
      doAssert not st.relaunchWanted, "a failed make asked for a new start"
      doAssert st.said("Cannot make the project " & broken) == 1, $st.log.mapIt(it.text)
      doAssert st.project.dir == home
      st.finish()
    block closeAsksForTheDefault:
      var st = start(config)
      st.relaunchOnProjectChange(false)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settled(st.project.dir == job and st.jobs.active.len == 0),
        "with it off, Open did not change the project inside the program"
      doAssert not st.relaunchWanted
      doAssert st.settings.lastProject == job
      st.relaunchOnProjectChange(true)
      st.apply Command(kind: ckCloseProject)
      doAssert st.relaunchWanted, "Close did not ask for the default"
      doAssert st.relaunchProject == "", st.relaunchProject
      doAssert st.project.dir == job, "Close left the project inside the program"
      doAssert st.settings.lastProject == "", "the closed project is still the one reopened"
      doAssert st.said("viewSEG starts again in the default project") == 1
      doAssert startsAgainWords("") == "viewSEG starts again in the default project"
      st.finish()
    block quitLetsGoStagedLocks:
      # a project's lock noted for release, whose job has not run: the quit lets it go, so
      # the new start finds it free
      let path = fx.dir / "staged.lock"
      let held = fs.lockFile(path, initDuration())
      doAssert held.locked, held.failure
      discard stageRelease(fx.dir / "Staged", held)
      var st = initAppState()
      discard st.shutdown()
      var again = fs.lockFile(path, initDuration())
      doAssert again.locked, "a lock noted for release is still held after the quit"
      fs.unlock(again)
    block closeInTheDefaultAsksNothing:
      var st = start(config)
      st.apply Command(kind: ckCloseProject)
      doAssert not st.relaunchWanted
      doAssert st.said("The default project stays open") == 1
      st.finish()
    block closeTooltips:
      setFsHook(nil)
      setIoHook(nil)
      checkCloseTooltips(fx.dir / "tooltip-config", job)

  block firstLineOfTheSystemReason:
    for ending in ["\r\n", "\r", "\n"]:
      doAssert notStartedWords("viewSEG", "", "Access denied" & ending & "another line") ==
        notStartedWords("viewSEG", "", "Access denied")

  block newCommandLine:
    const sock = "/run/x/agent.sock"
    doAssert relaunchArgs(CarriedOn(), "/p/Job") == @["--project=/p/Job"]
    doAssert relaunchArgs(CarriedOn(), "") == @["--project="]
    for level in AgentLevel:
      doAssert relaunchArgs(CarriedOn(agent: true, socket: sock, level: level), "/p/Job") ==
        @["--mcp=" & sock, "--mcp-level=" & agentLevelWord(level), "--project=/p/Job"]
    doAssert relaunchArgs(CarriedOn(level: alLook, levelGiven: true), "") ==
      @["--mcp-level=look", "--project="], "--mcp-level given at the start was not passed on"
    doAssert relaunchArgs(CarriedOn(agent: true, socket: sock, level: alKeep), "/p/Job",
      coAgent) == @["--mcp=" & sock, "--mcp-level=keep", "--project=/p/Job",
      "--project-by-agent"], "an agent's project was not passed on as the agent's"
    doAssert relaunchArgs(CarriedOn(), "/p/Job", coWindow) == @["--project=/p/Job"]
    doAssert relaunchArgs(CarriedOn(fullscreen: some((-1920, 0))), "/p/Job") ==
      @["--project=/p/Job", "--fullscreen=-1920,0"], "fullscreen was not passed on"

  block screenOfTheNewStart:
    let screens = [rect(0, 0, 1920, 1080), rect(1920, 0, 2560, 1440)]
    doAssert screenCornered(vec2(1920, 0), screens, 0) == 1, "not the screen it was on"
    doAssert screenCornered(vec2(-1920, 0), screens, 1) == 1, "a gone screen: not the primary"
  echo "trelaunch: ok"

when isMainModule:
  main()
