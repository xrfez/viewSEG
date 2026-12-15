## Separate binary: it runs itself again and kills that child, and a project
## change starts it again.
##
## A run that ends on purpose writes one session-log line naming how, flushed
## before the loop ends. A run ended from outside leaves no such line.
##
## "Quit asked by the system" (SIGTERM, and Ctrl+C), "by the main window"
## (its close, with nothing writing and after the ask when something is),
## "from the tray", "from File > Quit", "for a project change", "by an agent".
## Closing the window, the menu, the tray and a signal still ask or not as
## they do today.
##
## Seen to fail: with a quit setting `running` and writing nothing, "the
## session log does not say" the line; with a killed child writing one,
## "a run ended from outside left a quit line".
##
## Needs a display: it runs the frontend.
## Not on Windows: the outside end kills a child.

import std/[atomics, monotimes, os, osproc, posix, strtabs, strutils]
import viewSEG/core/[geometry, jobs, outputbatch, state]
import viewSEG/ui/imgui/[app, shell, uicontent]
import utils/[fakewatcher, fixtures, waiting]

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

proc drive(dir: string; relaunch, tray: bool; steps: seq[Step]) =
  var at = 0
  var wait = 0
  var since = getMonoTime()
  var started = false
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if failed.len > 0: return
    if at >= steps.len:
      inc wait
      if wait > 5:
        failed = "the program did not quit"
        f.stop()
    elif not started:
      if f.index < 8 or not f.core.inProject: return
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

proc quitByClose(dir: string) =
  drive(dir, false, false, @[step("closing the window did not quit",
    proc (f: FrameInfo) = f.sayClosed(), never)])
  ended(dir, ByWindow)

proc quitByCloseAfterAsk(dir: string) =
  proc close(f: FrameInfo) =
    f.write(dir)
    f.sayClosed()
  proc goOn(f: FrameInfo) = f.click(f.markOf("leave.ask.goon").centre)
  drive(dir, false, false, @[
    step("closing the window did not ask", close, asking),
    step("go on did not quit", goOn, never)])
  ended(dir, ByWindow)

proc quitBySignal(dir: string; sig: cint; name: string; tray = false) =
  proc raiseIt(f: FrameInfo) = doAssert cRaise(sig) == 0
  drive(dir, false, tray, @[step(name, raiseIt, never)])
  ended(dir, BySystem)

proc quitFromMenu(dir: string) =
  proc openFile(f: FrameInfo) = f.click(f.markOf("menu.File").centre)
  proc fileOpen(f: FrameInfo): bool = f.markOf("menu.Quit").size.x > 0
  proc chooseQuit(f: FrameInfo) = f.click(f.markOf("menu.Quit").centre)
  drive(dir, false, false, @[
    step("File did not open", openFile, fileOpen),
    step("File > Quit did not quit", chooseQuit, never)])
  ended(dir, FromMenu)

proc quitForChange(dir: string) =
  proc act(f: FrameInfo) =
    f.apply Command(kind: ckNewProject, projectPath: dir / "Next")
  drive(dir, true, false, @[step("a project change did not quit", act, never)])
  ended(dir, ForChange)

proc quitByAgent(dir: string) =
  proc act(f: FrameInfo) =
    f.apply Command(kind: ckNewProject, origin: coAgent, projectPath: dir / "Agent")
  drive(dir, true, false, @[step("an agent's project change did not quit", act, never)])
  ended(dir, ByAgent)

proc quitFromTray(dir: string) =
  let bus = startBus(dir)
  defer: stopBus(bus)
  if bus.address.len == 0 or not startWatcher(bus.address, host = true):
    echo "tguiquitlog: no session bus of the test's own (dbus-daemon): no tray here"
    return
  defer: stopWatcher()
  putEnv("DBUS_SESSION_BUS_ADDRESS", bus.address)
  var saw = false
  proc act(f: FrameInfo) =
    if trayShown():
      saw = true
      clickTray(taQuit)
    else:
      f.stop()
  drive(dir, false, true, @[step("the tray's Quit did not quit", act, never)])
  if saw: ended(dir, FromTray)

proc endedOutside(dir: string) =
  ## Starts a child and kills it. The session log must not name a quit.
  let logs = dir / "logs"
  createDir(logs)
  createDir(dir / "config")
  var env = newStringTable(modeCaseSensitive)
  for k, v in envPairs(): env[k] = v
  env[AsChild] = "1"
  env[ChildLogs] = logs
  env.del(AsNewCopy)
  env["WAYLAND_DISPLAY"] = ""
  let child = startProcess(getAppFilename(), env = env, options = {poParentStreams})
  defer:
    if child.running: discard kill(Pid(child.processID), SIGKILL)
    discard child.waitForExit(5_000)
    child.close()
  doAssert waitUntil(sessionText(logs).len > 0), "the child wrote no session log"
  sleep 200
  discard kill(Pid(child.processID), SIGKILL)
  discard child.waitForExit(5_000)
  let text = sessionText(logs)
  doAssert "Quit asked" notin text, "a run ended from outside left a quit line:\n" & text

proc childRun() =
  let logs = getEnv(ChildLogs)
  discard run(RunOptions(persist: true, logDir: some(logs),
    configDir: some(logs.parentDir / "config"),
    indexCacheDir: some(logs.parentDir / "index"),
    userThemeDir: some(logs.parentDir / "themes"),
    windowSize: (800, 600),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))

proc main*() =
  if getEnv(AsChild) == "1":
    childRun()
    quit 0
  if getEnv(AsNewCopy) == "1": quit 0
  putEnv(AsNewCopy, "1")
  defer: delEnv(AsNewCopy)
  withFixtures fx:
    quitByClose(fx.dir / "close")
    quitByCloseAfterAsk(fx.dir / "asked")
    quitBySignal(fx.dir / "system", SigTerm, "a SIGTERM did not quit")
    quitFromMenu(fx.dir / "menu")
    quitForChange(fx.dir / "change")
    quitByAgent(fx.dir / "agent")
    quitFromTray(fx.dir / "tray")
    endedOutside(fx.dir / "outside")
    when not defined(addressSanitizer):
      quitBySignal(fx.dir / "ctrlc", SigInt, "a Ctrl+C did not quit", tray = true)

when isMainModule: main()
