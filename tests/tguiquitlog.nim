## Separate binary: it runs itself again and kills that child, and a project
## change starts it again.
##
## A run that ends on purpose writes one session-log line naming how, flushed
## before the loop ends when the disk answers. A run ended from outside
## leaves no such line. A child kills itself in the first frame after a
## close, before persist or shutdown can write the line for it.
## Waiting for all writes held the close behind a two-second layout read.
## Skipping the wait lost the line behind a short read. Without the check
## for an accepted quit, two close events wrote the line twice.
##
## "Quit asked by the system" (SIGTERM, and Ctrl+C), "by the main window"
## (its close, with nothing writing and after the ask when something is),
## "from the tray", "from File > Quit", "for a project change", "by an agent".
## Closing the window, the menu, the tray and a signal still ask or not as
## they do today. Repeat each with the disk thread held in a layout read
## and on a share's first directory lookup until the saving frame.
##
## Seen to fail: with a quit setting `running` and writing nothing, "the
## session log does not say" the line; with a killed child writing one,
## "a run ended from outside left a quit line".
##
## A missing bus directory failed "the private tray bus did not start".
## Needs a display: it runs the frontend.
## Not on Windows: the outside end kills a child.

import std/[assertions, atomics, monotimes, os, osproc, posix, strtabs, strutils, tempfiles, times]
import viewSEG/core/[geometry, jobs, outputbatch, state]
import viewSEG/ui/imgui/[app, shell, uicontent]
import utils/[fakewatcher, faultyfs, fixtures, waiting]

const
  AsNewCopy = "VIEWSEG_TEST_QUITLOG_NEW" ## set: a new start, which only ends
  AsChild = "VIEWSEG_TEST_QUITLOG_CHILD" ## set: the run a parent kills
  ChildLogs = "VIEWSEG_TEST_QUITLOG_LOGS"
  BySystem = "Quit asked by the system"
  ByWindow = "Quit asked by the main window"
  FromTray = "Quit asked from the tray"
  FromMenu = "Quit asked from File > Quit"
  ForChange = "Quit asked for a project change"
  ByAgent = "Quit asked by an agent"

var
  SigInt {.importc: "SIGINT", header: "<signal.h>".}: cint
  SigTerm {.importc: "SIGTERM", header: "<signal.h>".}: cint
proc cRaise(sig: cint): cint {.importc: "raise", header: "<signal.h>".}

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool): Step =
  Step(name: name, act: act, done: done)

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc sessionText(dir: string): string =
  if not dirExists(dir): return
  for kind, path in walkDir(dir):
    if kind == pcFile and path.extractFilename.endsWith(".log"):
      result.add readFile(path)

type
  Stall = enum stNone, stRead, stShare
  Trial = object
    dir: string
    stall: Stall

proc holdWriter(f: FrameInfo; trial: Trial) =
  install()
  let folder = trial.dir / "share"
  let path = folder / "layout.nif"
  createDir(folder)
  writeFile(path, "")
  case trial.stall
  of stNone: return
  of stRead: fault(path, fkHang, {foRead})
  of stShare: fault(folder, fkHang, {foStat})
  f.apply Command(kind: ckLoadLayout, docPath: path)
  doAssert waitUntil(hung() == 1), "the disk thread did not reach " & $trial.stall

proc drive(trial: Trial; relaunch, tray: bool; steps: seq[Step]) =
  let dir = trial.dir
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  var at = 0
  var wait = 0
  var since = getMonoTime()
  var started = false
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if f.markOf("saving").size.x > 0:
      releaseAll()
      return
    if failed.len > 0: return
    if at >= steps.len:
      inc wait
      if wait > 5:
        failed = "the program did not quit"
        f.stop()
    elif not started:
      if f.index < 8 or not f.core.inProject: return
      if at == 0 and trial.stall != stNone: f.holdWriter(trial)
      steps[at].act(f)
      (started, wait, since) = (true, 0, getMonoTime())
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        (started, wait) = (false, 0)
      elif overdue(wait, 800, since):
        failed = steps[at].name
        f.stop()
  uicontent.stopAsked.store(false)
  let code = run(RunOptions(persist: true, relaunch: relaunch, tray: tray,
    onFailure: proc (f: StartupFailure) = discard,
    configDir: some(dir / "config"), logDir: some(dir / "logs"),
    indexCacheDir: some(dir / "index"), userThemeDir: some(dir / "themes"),
    windowSize: (1280, 800),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
    onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at >= steps.len - 1, "the run ended at: " & steps[at].name

proc ended(dir, line: string) =
  let text = sessionText(dir / "logs")
  doAssert line in text, "the session log does not say \"" & line & "\":\n" & text
  doAssert text.count(line) == 1, "the quit line was written more than once:\n" & text

proc asking(f: FrameInfo): bool = f.markOf("leave.ask.stay").size.x > 0

proc never(f: FrameInfo): bool = false

proc write(f: FrameInfo; dir: string) =
  discard f.core.jobs.submit(outputBatchSpec(BatchAsk(destRoot: dir / "out")),
    proc (ctx: JobContext) {.gcsafe.} =
    while true:
      ctx.checkCancelled()
      sleep 1)

proc quitByClose(trial: Trial) =
  proc closeTwice(f: FrameInfo) =
    f.sayClosed()
    f.sayClosed()
  drive(trial, false, false, @[step("closing the window did not quit", closeTwice, never)])
  ended(trial.dir, ByWindow)

proc quitByCloseAfterAsk(trial: Trial; stay: bool) =
  proc close(f: FrameInfo) =
    f.write(trial.dir)
    f.sayClosed()
  proc answer(f: FrameInfo) =
    f.click(f.markOf(if stay: "leave.ask.stay" else: "leave.ask.goon").centre)
  proc stayed(f: FrameInfo): bool = not f.asking
  proc finish(f: FrameInfo) = f.stop()
  var steps = @[step("closing the window did not ask", close, asking),
    step("the quit answer was ignored", answer, if stay: stayed else: never)]
  if stay: steps.add step("did not stay", finish, never)
  drive(trial, false, false, steps)
  if stay:
    doAssert "Quit asked" notin sessionText(trial.dir / "logs"), "Stay left a quit line"
  else:
    ended(trial.dir, ByWindow)

proc quitBySignal(trial: Trial; sig: cint; name: string; tray = false) =
  proc raiseIt(f: FrameInfo) = doAssert cRaise(sig) == 0
  drive(trial, false, tray, @[step(name, raiseIt, never)])
  ended(trial.dir, BySystem)

proc quitFromMenu(trial: Trial) =
  proc openFile(f: FrameInfo) = f.click(f.markOf("menu.File").centre)
  proc fileOpen(f: FrameInfo): bool = f.markOf("menu.Quit").size.x > 0
  proc chooseQuit(f: FrameInfo) = f.click(f.markOf("menu.Quit").centre)
  drive(trial, false, false, @[
    step("File did not open", openFile, fileOpen),
    step("File > Quit did not quit", chooseQuit, never)])
  ended(trial.dir, FromMenu)

proc quitForChange(trial: Trial) =
  proc act(f: FrameInfo) =
    f.apply Command(kind: ckNewProject, projectPath: trial.dir / "Next")
  drive(trial, true, false, @[step("a project change did not quit", act, never)])
  ended(trial.dir, ForChange)

proc quitByAgent(trial: Trial) =
  proc act(f: FrameInfo) =
    f.apply Command(kind: ckNewProject, origin: coAgent, projectPath: trial.dir / "Agent")
  drive(trial, true, false, @[step("an agent's project change did not quit", act, never)])
  ended(trial.dir, ByAgent)

proc trayTrial(trial: Trial) =
  var clicked = false
  proc waitForTray(f: FrameInfo) = discard
  proc ready(f: FrameInfo): bool = trayShown() or f.trayProblem.len > 0
  proc choose(f: FrameInfo) =
    if trayShown():
      clicked = true
      clickTray(taQuit)
    else:
      echo "tguiquitlog: skipped: no tray: ", f.trayProblem
      f.stop()
  drive(trial, false, true, @[
    step("the tray host did not answer", waitForTray, ready),
    step("the tray's Quit did not quit", choose, never)])
  if clicked:
    ended(trial.dir, FromTray)
    echo "tguiquitlog: clicked the tray's Quit (", trial.stall, ")"

proc quitFromTray(root: string) =
  if findExe("dbus-daemon").len == 0:
    echo "tguiquitlog: skipped: no tray (no dbus-daemon)"
    return
  # The socket path has to fit even when the test's own folder is deep.
  let dir = createTempDir("q", "")
  defer: removeDir(dir)
  let bus = startBus(dir)
  defer: stopBus(bus)
  doAssert bus.address.len > 0, "the private tray bus did not start"
  if not startWatcher(bus.address, host = true):
    echo "tguiquitlog: skipped: no tray (no watcher)"
    return
  defer: stopWatcher()
  putEnv("DBUS_SESSION_BUS_ADDRESS", bus.address)
  for stall in Stall:
    trayTrial(Trial(dir: root / $stall / "tray", stall: stall))

proc childEnd(dir, how: string) =
  let logs = dir / "logs"
  createDir(logs)
  createDir(dir / "config")
  var env = newStringTable(modeCaseSensitive)
  for k, v in envPairs(): env[k] = v
  env[AsChild] = how
  env[ChildLogs] = logs
  env.del(AsNewCopy)
  env["WAYLAND_DISPLAY"] = ""
  let child = startProcess(getAppFilename(), env = env, options = {poParentStreams})
  defer:
    if child.running: discard kill(Pid(child.processID), SIGKILL)
    discard child.waitForExit(5_000)
    child.close()
  if how == "outside":
    doAssert waitUntil(sessionText(logs).len > 0), "the child wrote no session log"
    discard kill(Pid(child.processID), SIGKILL)
  doAssert child.waitForExit(10_000) == 128 + SIGKILL, "child missed the close deadline"
  case how
  of "outside":
    doAssert "Quit asked" notin sessionText(logs), "a run ended from outside left a quit line"
  of "short": ended(dir, ByWindow)
  else: discard

proc childRun(how: string) =
  let logs = getEnv(ChildLogs)
  let path = logs.parentDir / "slow.nif"
  var closing = false
  var since: MonoTime
  proc onFrame(f: FrameInfo) =
    if closing:
      let took = (getMonoTime() - since).inMilliseconds
      # The 200 ms wait and one frame (including the previous swap).
      doAssert took < 350, "close waited for the layout read: " & $took & " ms"
      discard kill(getpid(), SIGKILL)
    elif how != "outside" and f.index >= 8 and f.core.inProject:
      install()
      writeFile(path, "")
      fault(path, fkDelay, {foRead},
        delay = initDuration(milliseconds = if how == "short": 100 else: 2_000))
      f.apply Command(kind: ckLoadLayout, docPath: path)
      doAssert waitUntil(calls(foRead, path) > 0), "layout read did not start"
      closing = true
      since = getMonoTime()
      f.sayClosed()
  discard run(RunOptions(persist: true, logDir: some(logs), onFrame: onFrame,
    configDir: some(logs.parentDir / "config"),
    indexCacheDir: some(logs.parentDir / "index"),
    userThemeDir: some(logs.parentDir / "themes"),
    windowSize: (800, 600),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc main*() =
  ## Checks accepted quits, Stay and forced termination in the session log.
  if existsEnv(AsChild):
    childRun(getEnv(AsChild))
    quit 0
  if getEnv(AsNewCopy) == "1": quit 0
  putEnv(AsNewCopy, "1")
  defer: delEnv(AsNewCopy)
  withFixtures fx:
    childEnd(fx.dir / "slow", "slow")
    childEnd(fx.dir / "short", "short")
    childEnd(fx.dir / "outside", "outside")
    quitFromTray(fx.dir)
    for stall in Stall:
      proc trial(name: string): Trial =
        Trial(dir: fx.dir / $stall / name, stall: stall)
      quitByClose(trial("close"))
      quitByCloseAfterAsk(trial("asked"), false)
      quitByCloseAfterAsk(trial("stay"), true)
      quitBySignal(trial("system"), SigTerm, "a SIGTERM did not quit")
      quitFromMenu(trial("menu"))
      quitForChange(trial("change"))
      quitByAgent(trial("agent"))
      when not defined(addressSanitizer):
        quitBySignal(trial("ctrlc"), SigInt, "a Ctrl+C did not quit", tray = true)

when isMainModule: main()
