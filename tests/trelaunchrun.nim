## A project change as a new start, with the whole program: the program runs headless with
## agent control on a socket of its own and settings, data and logs in folders of its own.
## `open project` on a second project is answered (it says the program starts again) before
## the connection ends; the program it was asked of ends, and a new copy answers on the same
## socket with the second project open; `close project` there starts a third copy, in the
## default project. The new copy's command line is read back as the program reads it: agent
## control at the same socket and level, the project (as the agent's when an agent asked), no
## file. After each change the saved last project and recent projects remain the user's.
## With Close clearing the user's saved last project, the last-project comparison failed.
##
## A quit asked in the frame a project change is ready quits: no new start. For that the
## frontend runs in this process; Project > New (or Open) is asked, and the main window is
## closed (or SDL asked to quit) so that the frame that takes in the job's answer is the one
## that takes in the close. `FrameInfo.stop`, which stands for the other quits (the menu's,
## the tray's, Ctrl+C), is given in the frame that found the new start asked for. The session
## log shows that it was asked for; without a quit the same change does start again. A new
## start here only ends with a code of its own, and the test waits for its children.
##
## A fullscreen main window: Project > New asked with the window fullscreen and with it not,
## and the command line the new start is given read as the program reads it. Then starts as
## that new start: fullscreen on the screen named, or on the primary one when no screen has
## that corner, with the saved size and place left as they were; and a plain start is not
## fullscreen. Fullscreen is granted by a window manager, and Xvfb has none: openbox is
## started on the test's display, and this part is skipped when it is not installed. There is
## one screen: the choice between screens is tested on made-up ones in `trelaunch`.
## Before starting openbox, a plain start requests the saved place. Then the test moves the window
## to where openbox sometimes centres it. The place saved at stop must match that actual position.
## Asking for (280, 50) instead of (100, 50) failed with "a plain start asked for some((280, 50))".
## Suppressing the move failed with "the test window did not move". Saving the original coordinates
## or changing the saved width failed with "the place kept is not the window's" or
## "the saved size changed".
## With the new start given no fullscreen, "a fullscreen window was not passed on"; with it
## given fullscreen always, "an ordinary window was passed on as fullscreen"; with the start
## not asking SDL for fullscreen, "the start is not fullscreen"; with the program not passing
## `--fullscreen` on to the window, "--fullscreen did not fill the screen".
## With the fullscreen-start placement guard removed, a desktop move before confirmation
## fails with "fullscreen startup saved the desktop's move". Leaving fullscreen lets the
## window save its place again. A window maximized after fullscreen keeps its windowed bounds.
## A fullscreen start the desktop never grants, three seconds, then a move and a quit, saves
## the new place. With that timeout missing, the old place stays: "a refused fullscreen start
## did not save the move". A quit after half a second, still not fullscreen, keeps the saved
## place; that check passed before the timeout too. Without the two-second check, "a quit
## before the refusal saved the move". ENTER, or a fullscreen flag, keeps the saved place
## past two seconds: "ENTER did not keep the saved place", "ENTER from the loop did not keep
## the saved place", "fullscreen flags did not keep the saved place". Hidden or minimized
## time does not count: "hidden time ended the hold", "minimized time ended the hold".
##
## Each change is timed, from the call to the new copy's first answer, and printed.
## `VIEWSEG_RELAUNCH_RUNS=<n>` makes n rounds of open and close (one by default).
##
## Separate binary: it runs itself again as the program (`runProgram`), and the program starts
## itself again.
## Needs a display: it runs the frontend.
## Not on Windows: agent control's socket and the reading of other processes are POSIX.
##
## Seen to fail: with the instance lock held to the end of the process, "no new copy
## answered" (the new copy said viewSEG is already running); with the new copy started
## without agent control, "no new copy answered"; with the answer's sentence not begun by
## `startsAgainWords` (the one sentence changed there, the answer's still built on its own),
## the `restarting` check; with the new copy opening `--project` as the
## window's, "an agent's open project was saved". The answer sent before the server stops is
## tests/tagentserver.nim's.
## With every wanted new start made after the frame loop, quit or not, "closing the window as
## New finished started the program again".
## Replying before the folder inspection says "The project open was stopped" for a missing folder.
## With both sockets under TMPDIR, a 90-byte TMPDIR and a seven-digit PID made
## the initial launch fail with "the program did not answer".

import std/[assertions, base64, json, monotimes, options, os, osproc, posix, strtabs, strutils, times]
import viewSEG
import viewSEG/core/[agentlevels, geometry, persist, screens, settings, settingsnif, state]
import viewSEG/core/app/[defaultproject, relaunch]
import viewSEG/ui/imgui/app
import viewSEG/ui/imgui/layoutflow
import sdl3_nim
import utils/[agentclient, defaultproj, fixtures, waiting]

const
  AsProgram = "VIEWSEG_TEST_AS_PROGRAM"  ## set: this binary is the program
  AnswerWithin = 60                      ## seconds for a copy of the program to answer
  AsNewCopy = "VIEWSEG_TEST_AS_NEW_COPY" ## set: this binary is a new start, and only ends
  NewCopyCode = 7
  JobTime = 500                          ## ms for a job to hand its answer over once its work is seen done

when defined(sdlStaticLinked):
  {.passL: "-Wl,--wrap=SDL_SetWindowPosition".}
  {.passL: "-Wl,--wrap=SDL_SetWindowFullscreen".}
  {.passL: "-Wl,--wrap=SDL_GetWindowFlags".}
  {.passL: "-Wl,--wrap=SDL_GetWindowPosition".}

  var
    captureStartupPosition: bool
    startupPosition: Option[(int, int)]
    holdFullscreenRequest, fullscreenRequested: bool
    extraWindowFlags: SDL_WindowFlags
    fullscreenFlagCalls: int
    reportedPosition: Option[(int, int)]

  proc realSetWindowPosition(window: ptr SDL_Window; x, y: cint): bool {.
    importc: "__real_SDL_SetWindowPosition", cdecl.}

  proc recordWindowPosition(window: ptr SDL_Window; x, y: cint): bool {.
    exportc: "__wrap_SDL_SetWindowPosition", cdecl.} =
    if captureStartupPosition:
      startupPosition = some((x.int, y.int))
      captureStartupPosition = false
    result = realSetWindowPosition(window, x, y)

  proc realSetWindowFullscreen(window: ptr SDL_Window; fullscreen: bool): bool {.
    importc: "__real_SDL_SetWindowFullscreen", cdecl.}

  proc deferWindowFullscreen(window: ptr SDL_Window; fullscreen: bool): bool {.
    exportc: "__wrap_SDL_SetWindowFullscreen", cdecl.} =
    if holdFullscreenRequest and fullscreen:
      fullscreenRequested = true
      result = true
    else:
      result = realSetWindowFullscreen(window, fullscreen)

  proc realGetWindowFlags(window: ptr SDL_Window): SDL_WindowFlags {.
    importc: "__real_SDL_GetWindowFlags", cdecl.}

  proc wrapGetWindowFlags(window: ptr SDL_Window): SDL_WindowFlags {.
    exportc: "__wrap_SDL_GetWindowFlags", cdecl.} =
    result = realGetWindowFlags(window) or extraWindowFlags
    if fullscreenFlagCalls > 0:
      result = result or SDL_WINDOW_FULLSCREEN
      dec fullscreenFlagCalls

  proc realGetWindowPosition(window: ptr SDL_Window; x, y: ptr cint): bool {.
    importc: "__real_SDL_GetWindowPosition", cdecl.}

  proc wrapGetWindowPosition(window: ptr SDL_Window; x, y: ptr cint): bool {.
    exportc: "__wrap_SDL_GetWindowPosition", cdecl.} =
    if reportedPosition.isSome:
      if x != nil: x[] = reportedPosition.get[0].cint
      if y != nil: y[] = reportedPosition.get[1].cint
      result = true
    else:
      result = realGetWindowPosition(window, x, y)

proc programEnv(root: string): StringTableRef =
  ## The program's environment: this one's, but for its folders, Wayland and the marker.
  result = newStringTable()
  for k, v in envPairs():
    if k notin ["HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME",
        "XDG_STATE_HOME", "XDG_RUNTIME_DIR", "WAYLAND_DISPLAY"]:
      result[k] = v
  result["HOME"] = root / "home"
  for (k, d) in [("XDG_CONFIG_HOME", "config"), ("XDG_DATA_HOME", "data"),
      ("XDG_CACHE_HOME", "cache"), ("XDG_STATE_HOME", "state")]:
    result[k] = root / "home" / d
  result["XDG_RUNTIME_DIR"] = root / "run"
  result[AsProgram] = "1"

proc pidsOf(root: string): seq[int] =
  ## The copies of the program under test: the processes whose home is in `root`.
  for kind, path in walkDir("/proc"):
    let name = path.extractFilename
    if kind == pcDir and name.len > 0 and name.allCharsInSet(Digits):
      try:
        if ("HOME=" & root / "home") in readFile(path / "environ").split('\0'):
          result.add parseInt(name)
      except IOError, OSError, ValueError:
        discard # gone meanwhile, or another user's

proc alive(pid: int): bool =
  ## Whether the process `pid` runs (not ended, nor ended and not yet waited for).
  try:
    result = posix.kill(Pid(pid), 0) == 0 and ") Z " notin readFile("/proc/" & $pid & "/stat")
  except IOError:
    result = false

proc projectOf(socket: string): JsonNode =
  ## The `project` part of `state` from the copy listening on `socket`, once a project is
  ## open there; nil when nothing answers.
  var c = connectAgent(socket)
  if c.fd < 0: return nil
  defer: c.close()
  if c.initialize() == nil: return nil
  let r = c.call("state", %*{"parts": ["project"]}, initDuration(seconds = 10))
  if r.failed: return nil
  let p = parseJson(r.text){"project"}
  if p != nil and p{"open"}.getBool: p else: nil

proc change(socket: string; command: JsonNode; was: int; wanted, asked: string): Duration =
  ## Asks the copy `was` for a project change to `asked` ("" for the default project), sees
  ## it answered, `was` end and a new copy answer on `socket` with the project `wanted` open;
  ## the time from the call to that answer.
  var c = connectAgent(socket)
  doAssert c.fd >= 0 and c.initialize() != nil, "the program does not answer"
  let began = getMonoTime()
  let r = c.call("command", command)
  doAssert not r.failed, $command & " was not answered: " & $r
  let done = parseJson(r.text)
  doAssert done{"restarting"}.getStr.startsWith(startsAgainWords(asked) & ": "), $done
  doAssert c.readLine(initDuration(seconds = 10)) == "", "the connection did not end"
  c.close()
  var p: JsonNode = nil
  doAssert waitUntil((p = projectOf(socket); p != nil), initDuration(seconds = AnswerWithin)),
    "no new copy answered"
  result = getMonoTime() - began
  doAssert p{"path"}.getStr == wanted, p{"path"}.getStr & " is open, not " & wanted
  doAssert waitUntil(not alive(was), initDuration(seconds = 10)), "the old copy did not end"

type Quit = enum
  quitNone, quitCloseWindow, quitSdl, quitStop

proc newCopies(): int =
  ## Waits for every child of this process: how many of them were new starts.
  result = 0
  var status: cint = 0
  while waitpid(Pid(-1), status, 0) > 0:
    if WIFEXITED(status) and WEXITSTATUS(status) == NewCopyCode: inc result

proc pushQuit(quit: Quit) =
  var ev: SDL_Event
  if quit == quitSdl:
    ev.type_field = SDL_EVENT_QUIT.uint32
  else:
    var count: cint = 0
    let windows = SDL_GetWindows(addr count)
    doAssert count == 1, "windows: " & $count
    ev.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_CLOSE_REQUESTED,
      windowID: SDL_GetWindowID(cast[ptr UncheckedArray[ptr SDL_Window]](windows)[0]))
    SDL_free(windows)
  doAssert SDL_PushEvent(addr ev)

proc quitAsReady(dir, home, target: string; kind: CommandKind; quit: Quit): int =
  ## Runs the program in the project `home`, asks for `kind` on `target` and quits as
  ## `quit` says; how many new starts followed.
  let logs = dir / "logs"
  createDir(logs)
  var asked = false
  var since: MonoTime
  proc onFrame(f: FrameInfo) =
    if not asked:
      if f.core.project.dir.len > 0 and f.core.jobs.active.len == 0:
        asked = true
        since = getMonoTime()
        if kind == ckNewProject: f.apply Command(kind: ckNewProject, projectPath: target)
        else: f.apply Command(kind: ckOpenProject, projectPath: target)
        if quit in {quitCloseWindow, quitSdl}:
          # the next frame takes in the close, then the answer waiting by then
          if kind == ckNewProject:
            doAssert waitUntil(fileExists(target / "project.nif")), "the project was not made"
          sleep JobTime
          pushQuit(quit)
    elif f.core.relaunchWanted and quit == quitStop:
      f.stop()
    elif overdue(f.index, 600, since):
      f.stop()
  let code = run(RunOptions(persist: true, relaunch: true, project: some(home),
    configDir: some(dir / "config"), logDir: some(logs), indexCacheDir: some(dir / "index"),
    userThemeDir: some(dir / "themes"), windowSize: (1280, 800),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]), onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  result = newCopies()
  var log = ""
  for file in walkDirRec(logs): log.add readFile(file)
  doAssert startsAgainWords(target) in log,
    $kind & " with " & $quit & ": the new start was never asked for:\n" & log

proc mainWindow(): ptr SDL_Window =
  var count: cint = 0
  let windows = SDL_GetWindows(addr count)
  doAssert count >= 1, "no window"
  result = cast[ptr UncheckedArray[ptr SDL_Window]](windows)[0]
  SDL_free(windows)

proc isFullscreen(): bool =
  (SDL_GetWindowFlags(mainWindow()) and SDL_WINDOW_FULLSCREEN) != 0

proc shotSize(socket: string): (int, int) =
  ## The size of the main window's picture from the program on `socket`; (0, 0) before it
  ## answers with a project open.
  result = (0, 0)
  if projectOf(socket) == nil: return
  var c = connectAgent(socket)
  if c.fd < 0: return
  defer: c.close()
  if c.initialize() == nil: return
  let r = c.call("screenshot", %*{"window": "window", "maxSize": 4096})
  if r.failed: return
  let png = decode(r["content"][0]["data"].getStr)
  proc number(at: int): int =
    for i in at ..< at + 4: result = result * 256 + png[i].ord
  result = (number(16), number(20)) # the PNG header's width and height

proc fullscreenProgram(root, socket: string) =
  ## The whole program, started as the new copy of a fullscreen window, fills the screen.
  let program = startProcess(getAppFilename(), args = ["--mcp=" & socket,
    "--mcp-level=look", "--fullscreen=0,0"], env = programEnv(root), options = {poParentStreams})
  defer:
    discard posix.kill(Pid(program.processID), SIGINT)
    discard program.waitForExit(20_000)
    program.close()
  var size = (0, 0)
  doAssert waitUntil((size = shotSize(socket); size == (1920, 1080)),
    initDuration(seconds = AnswerWithin)), "--fullscreen did not fill the screen: " & $size

proc holdDecisions() =
  ## The hold's own checks, on a window this test makes. Hidden and minimized
  ## time does not count. ENTER, or a fullscreen flag, keeps the saved place.
  ## Two seconds shown, with neither, saves a move.
  doAssert SDL_Init(SDL_INIT_VIDEO), $SDL_GetError()
  let window = SDL_CreateWindow("hold", 400, 300, 0)
  doAssert window != nil, $SDL_GetError()
  proc releaseHold() =
    SDL_DestroyWindow(window)
    SDL_Quit_proc()
  defer: releaseHold()
  var core = initAppState()
  defer: discard core.shutdown()
  let saved = WindowPlacement(x: 100, y: 50, width: 400, height: 300)
  proc reset() =
    var s = core.settings
    s.window = saved
    core.apply Command(kind: ckSettings, settings: s)
  proc place(lay: LayoutFlow; at: (int, int)) =
    when defined(sdlStaticLinked):
      reportedPosition = some(at)
      defer: reportedPosition = none((int, int))
    lay.notePlacement(window, core)
  doAssert SDL_SetWindowPosition(window, cint(saved.x), cint(saved.y))
  doAssert SDL_SetWindowSize(window, cint(saved.width), cint(saved.height))

  block shown_briefly_keeps:
    reset()
    var lay: LayoutFlow
    lay.noteStartPlacement(false, true)
    doAssert SDL_ShowWindow(window)
    let shown = getMonoTime()
    lay.noteShown(window, shown)
    lay.noteShown(window, shown + initDuration(milliseconds = 400))
    place(lay, (470, 160))
    doAssert core.settings.window == saved,
      "a quit before the refusal saved the move: " & $core.settings.window

  block hidden_time_does_not_count:
    reset()
    var lay: LayoutFlow
    lay.noteStartPlacement(false, true)
    doAssert SDL_HideWindow(window)
    let hidden = getMonoTime()
    lay.noteShown(window, hidden)
    lay.noteShown(window, hidden + initDuration(milliseconds = 3_000))
    doAssert SDL_ShowWindow(window)
    doAssert SDL_SetWindowPosition(window, 420, 180)
    let shown = hidden + initDuration(milliseconds = 3_000)
    lay.noteShown(window, shown)
    lay.noteShown(window, shown + initDuration(milliseconds = 400))
    place(lay, (420, 180))
    doAssert core.settings.window == saved, "hidden time ended the hold: " & $core.settings.window

  block shown_two_seconds_saves:
    reset()
    var lay: LayoutFlow
    lay.noteStartPlacement(false, true)
    doAssert SDL_ShowWindow(window)
    let shown = getMonoTime()
    lay.noteShown(window, shown)
    lay.noteShown(window, shown + initDuration(milliseconds = 2_000))
    place(lay, (420, 180))
    doAssert core.settings.window.x == 420 and core.settings.window.y == 180,
      "a refusal did not save the window: " & $core.settings.window

  block enter_keeps_the_place:
    reset()
    var lay: LayoutFlow
    lay.noteStartPlacement(false, true)
    lay.noteFullscreenEntered()
    doAssert SDL_ShowWindow(window)
    let shown = getMonoTime()
    lay.noteShown(window, shown)
    doAssert SDL_SetWindowPosition(window, 510, 220)
    lay.noteShown(window, shown + initDuration(milliseconds = 3_000))
    place(lay, (510, 220))
    doAssert core.settings.window == saved,
      "ENTER did not keep the saved place: " & $core.settings.window

  when defined(sdlStaticLinked):
    block minimized_time_does_not_count:
      reset()
      extraWindowFlags = SDL_WINDOW_MINIMIZED
      defer: extraWindowFlags = 0
      var lay: LayoutFlow
      lay.noteStartPlacement(false, true)
      let hidden = getMonoTime()
      lay.noteShown(window, hidden)
      lay.noteShown(window, hidden + initDuration(milliseconds = 3_000))
      extraWindowFlags = 0
      doAssert SDL_SetWindowPosition(window, 330, 90)
      let shown = hidden + initDuration(milliseconds = 3_000)
      lay.noteShown(window, shown)
      lay.noteShown(window, shown + initDuration(milliseconds = 400))
      place(lay, (330, 90))
      doAssert core.settings.window == saved,
        "minimized time ended the hold: " & $core.settings.window

    block fullscreen_flag_keeps_the_place:
      reset()
      var lay: LayoutFlow
      lay.noteStartPlacement(false, true)
      let shown = getMonoTime()
      lay.noteShown(window, shown)
      fullscreenFlagCalls = 1 # the refusal check sees fullscreen; the save does not
      doAssert SDL_SetWindowPosition(window, 280, 70)
      lay.noteShown(window, shown + initDuration(milliseconds = 3_000))
      place(lay, (280, 70))
      doAssert core.settings.window == saved,
        "fullscreen flags did not keep the saved place: " & $core.settings.window

proc windowStarts(root, dir, socket: string) =
  # A plain start and a fullscreen main window across a project change.
  let config = dir / "config"
  let saved = WindowPlacement(x: 100, y: 50, width: 1200, height: 800)
  proc writeSettings(config: string) =
    writeFile(config / SettingsFileName, settingsDocument(Settings(window: saved)))
  proc options(runDir: string; hook: FrameHook; fullscreen = none((int, int))): RunOptions =
    RunOptions(persist: true, relaunch: true, configDir: some(runDir / "config"),
      logDir: some(runDir / "logs"), indexCacheDir: some(runDir / "cache"),
      userThemeDir: some(runDir / "themes"), fullscreen: fullscreen, onFrame: hook,
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))

  proc argsAfterNew(full: bool): CommandLine =
    ## What a new start is given after Project > New.
    writeSettings(config)
    let target = dir / ("Other" & $full)
    var step = 0
    var since: MonoTime
    proc hook(f: FrameInfo) =
      if f.index == 0: since = getMonoTime()
      if step == 0 and f.core.project.dir.len > 0 and f.core.jobs.active.len == 0:
        if full: doAssert SDL_SetWindowFullscreen(mainWindow(), true)
        step = 1
      elif step == 1 and isFullscreen() == full:
        f.apply Command(kind: ckNewProject, projectPath: target)
        step = 2
      doAssert not overdue(f.index, 3000, since), "no new start was asked for"
    let file = dir / ("args" & $full)
    putEnv(AsNewCopy, file)
    doAssert run(options(dir, hook)) == 0
    delEnv(AsNewCopy)
    doAssert waitUntil(fileExists(file)), "no new start"
    parseCommandLine(readFile(file).splitLines)

  proc start(runDir: string; fullscreen: Option[(int, int)]) =
    # A start as the new start of a project change (some) or a plain one (none).
    const desktopX = 360
    const desktopY = 147
    let configDir = runDir / "config"
    writeSettings(configDir)
    when defined(sdlStaticLinked):
      startupPosition = none((int, int))
      captureStartupPosition = fullscreen.isNone
      defer: captureStartupPosition = false
    var since: MonoTime
    var checked = false
    var seen = Rect()
    proc hook(f: FrameInfo) =
      if f.index == 0:
        since = getMonoTime()
        if fullscreen.isNone:
          when defined(sdlStaticLinked):
            captureStartupPosition = false
            let asked = startupPosition
          else:
            # Without the linker wrapper, observe the first position on bare Xvfb.
            let pos = f.mainWindowRect.pos
            let asked = some((pos.x.int, pos.y.int))
          doAssert asked == some((saved.x, saved.y)),
            "a plain start asked for " & $asked & ", expected " & $(saved.x, saved.y)
          f.moveMainWindow(desktopX, desktopY)
      if f.index >= 30 and f.core.project.dir.len > 0:
        let m = f.mainWindowRect
        seen = m
        if fullscreen.isSome:
          doAssert isFullscreen() and m.size == f.screens[0].size,
            "the start is not fullscreen: " & $m
        else:
          doAssert not isFullscreen() and m.size == vec2(1200, 800),
            "a plain start is not at the saved size: " & $m
        checked = true
        f.stop()
      doAssert not overdue(f.index, 3000, since), "the project did not open"
    doAssert run(options(runDir, hook, fullscreen)) == 0
    doAssert checked, "the run ended before the window was checked"
    let kept = loadSettings(configDir / SettingsFileName).settings.window
    if fullscreen.isSome:
      doAssert kept == saved, "the saved size and place changed: " & $kept
    else:
      doAssert seen.pos == vec2(desktopX, desktopY), "the test window did not move: " & $seen
      doAssert kept.width == saved.width and kept.height == saved.height and
        not kept.maximized, "the saved size changed: " & $kept
      doAssert vec2(float32(kept.x), float32(kept.y)) == seen.pos,
        "the place kept is not the window's: " & $kept & " against " & $seen

  when defined(sdlStaticLinked):
    type StopAt {.pure.} = enum
      BeforeConfirmation, DuringConfirmation, AfterLeaving, AfterMaximizing

    proc placeThroughFullscreen(corner: (int, int); stopAt: StopAt) =
      # Hold the startup request while the desktop reports a windowed move.
      let startsFullscreen = stopAt != AfterMaximizing
      let fullscreen = if startsFullscreen: some(corner) else: none((int, int))
      let centred = WindowPlacement(x: 360, y: 147, width: saved.width, height: saved.height)
      let restored = WindowPlacement(x: 180, y: 95, width: saved.width, height: saved.height)
      var maximized = restored
      maximized.maximized = true
      let expected = case stopAt
        of BeforeConfirmation, DuringConfirmation: saved
        of AfterLeaving: restored
        of AfterMaximizing: maximized
      writeSettings(config)
      var stopped = false
      proc finish(f: FrameInfo) =
        stopped = true
        f.stop()
      proc hook(f: FrameInfo) =
        let window = mainWindow()
        case f.index
        of 0:
          doAssert fullscreenRequested == startsFullscreen and not isFullscreen(),
            "the fullscreen request was not held at startup"
          f.moveMainWindow(centred.x, centred.y)
          doAssert SDL_SyncWindow(window), "the desktop move did not finish"
          if stopAt == BeforeConfirmation: f.finish()
        of 1:
          doAssert f.mainWindowRect.pos == vec2(centred.x.float32, centred.y.float32) and
            not isFullscreen(), "the desktop move did not arrive before fullscreen"
        of 2:
          if startsFullscreen:
            doAssert f.core.settings.window == saved,
              "fullscreen startup saved the desktop's move: " & $f.core.settings.window
          else:
            doAssert f.core.settings.window == centred, "ordinary startup lost the move"
          holdFullscreenRequest = false
          doAssert SDL_SetWindowFullscreen(window, true)
          doAssert SDL_SyncWindow(window), "the fullscreen request did not finish"
          doAssert isFullscreen(), "fullscreen did not arrive"
          # The next frame would poll the confirmation event.
          if stopAt == DuringConfirmation: f.finish()
        of 3:
          doAssert SDL_SetWindowFullscreen(window, false)
          doAssert SDL_SyncWindow(window), "the fullscreen exit did not finish"
          doAssert not isFullscreen(), "fullscreen did not end"
        of 4:
          f.moveMainWindow(restored.x, restored.y)
          doAssert SDL_SyncWindow(window), "the windowed move did not finish"
        of 6:
          doAssert f.core.settings.window == restored, "leaving fullscreen did not resume saving"
          if stopAt == AfterLeaving:
            f.finish()
          else:
            doAssert SDL_MaximizeWindow(window)
            doAssert SDL_SyncWindow(window), "maximizing did not finish"
        of 8:
          doAssert f.core.settings.window == maximized, "maximizing lost the windowed bounds"
          f.finish()
        else: discard
      fullscreenRequested = false
      holdFullscreenRequest = startsFullscreen
      defer: holdFullscreenRequest = false
      doAssert run(options(dir, hook, fullscreen)) == 0
      doAssert stopped, "the run ended before its placement was checked"
      let kept = loadSettings(config / SettingsFileName).settings.window
      doAssert kept == expected, $stopAt & " saved the wrong windowed placement: " & $kept

  holdDecisions()

  proc refusedFullscreen(waitMs: int; moved: WindowPlacement; expectMove: bool) =
    writeSettings(config)
    var stopped = false
    var since: MonoTime
    proc atMoved(): bool =
      var x, y: cint
      result = SDL_GetWindowPosition(mainWindow(), addr x, addr y) and
        x.int == moved.x and y.int == moved.y
    proc hook(f: FrameInfo) =
      if f.index == 0:
        doAssert not isFullscreen(), "a refused start was fullscreen"
        since = getMonoTime()
        sleep waitMs
        f.moveMainWindow(moved.x, moved.y)
        discard SDL_SyncWindow(mainWindow())
      if atMoved():
        if not expectMove:
          doAssert getMonoTime() - since < initDuration(milliseconds = 1_800),
            "the early move arrived after the refusal window"
        stopped = true
        f.stop()
      doAssert f.index < 120, "a refused move did not arrive"
    doAssert run(options(dir, hook, some((0, 0)))) == 0, "refused fullscreen run failed"
    doAssert stopped, "the refused fullscreen run ended early"
    let kept = loadSettings(config / SettingsFileName).settings.window
    if expectMove:
      doAssert kept.x == moved.x and kept.y == moved.y and not kept.maximized,
        "a refused fullscreen start did not save the move: " & $kept
    else:
      doAssert kept == saved, "a quit before the refusal saved the move: " & $kept

  proc enterFromTheLoop() =
    writeSettings(config)
    let moved = WindowPlacement(x: 510, y: 220, width: saved.width, height: saved.height)
    var stopped = false
    proc atMoved(): bool =
      var x, y: cint
      result = SDL_GetWindowPosition(mainWindow(), addr x, addr y) and
        x.int == moved.x and y.int == moved.y
    proc hook(f: FrameInfo) =
      if f.index == 0:
        var ev: SDL_Event
        ev.window = struct_SDL_WindowEvent(type_field: SDL_EVENT_WINDOW_ENTER_FULLSCREEN,
          windowID: SDL_GetWindowID(mainWindow()))
        doAssert SDL_PushEvent(addr ev), "ENTER was not queued"
        doAssert not isFullscreen()
      elif f.index == 1:
        f.moveMainWindow(moved.x, moved.y)
        discard SDL_SyncWindow(mainWindow())
        sleep 2_500
      if f.index >= 1 and atMoved():
        stopped = true
        f.stop()
      doAssert f.index < 120, "the ENTER move did not arrive"
    doAssert run(options(dir, hook, some((0, 0)))) == 0, "ENTER run failed"
    doAssert stopped, "the ENTER run ended early"
    let kept = loadSettings(config / SettingsFileName).settings.window
    doAssert kept == saved, "ENTER from the loop did not keep the saved place: " & $kept

  let plain = root / "plain"
  discard makeDefaultProject(plain / "config")
  start(plain, none((int, int)))
  createDir(dir)
  discard makeDefaultProject(config)
  refusedFullscreen(3_000, WindowPlacement(x: 420, y: 180, width: saved.width,
    height: saved.height), true)
  refusedFullscreen(500, WindowPlacement(x: 470, y: 160, width: saved.width,
    height: saved.height), false)
  enterFromTheLoop()

  let openbox = findExe("openbox")
  if openbox.len == 0:
    echo "trelaunchrun: fullscreen skipped, no openbox to grant it"
    return
  createDir(dir)
  let ready = dir / "wm-ready"
  var env = newStringTable()
  for k, v in envPairs(): env[k] = v
  env["XDG_CACHE_HOME"] = dir / "wm-cache" # openbox writes its log there
  let wm = startProcess(openbox, args = ["--sm-disable", "--startup",
    "touch " & quoteShell(ready)], env = env, options = {poParentStreams})
  defer:
    wm.terminate()
    discard wm.waitForExit()
    wm.close()
  doAssert waitUntil(fileExists(ready)), "openbox did not start"

  discard makeDefaultProject(config)
  let was = argsAfterNew(full = true)
  doAssert was.action == caRun and was.fullscreen == some((0, 0)),
    "a fullscreen window was not passed on: " & $was
  let ordinary = argsAfterNew(full = false)
  doAssert ordinary.action == caRun and ordinary.fullscreen.isNone,
    "an ordinary window was passed on as fullscreen: " & $ordinary

  when defined(sdlStaticLinked):
    for stopAt in [DuringConfirmation, BeforeConfirmation, AfterLeaving, AfterMaximizing]:
      placeThroughFullscreen(was.fullscreen.get, stopAt)
  proc staysWhileFullscreen(corner: (int, int)) =
    writeSettings(config)
    var stopped = false
    proc hook(f: FrameInfo) =
      doAssert f.index < 200, "fullscreen was not granted"
      if isFullscreen() or f.index >= 30:
        doAssert isFullscreen(), "fullscreen was not granted at once"
        sleep 2_500
        doAssert isFullscreen(), "fullscreen ended during the wait"
        stopped = true
        f.stop()
    doAssert run(options(dir, hook, some(corner))) == 0
    doAssert stopped, "the fullscreen wait ended early"
    let kept = loadSettings(config / SettingsFileName).settings.window
    doAssert kept == saved, "fullscreen past two seconds saved a new place: " & $kept
  staysWhileFullscreen(was.fullscreen.get)
  start(dir, was.fullscreen)
  start(dir, some((-5000, 0))) # a screen that is gone
  fullscreenProgram(root, socket)

proc main*() =
  let asNewCopy = getEnv(AsNewCopy)
  if asNewCopy == "1": quit NewCopyCode
  if asNewCopy.len > 0: # a path: the arguments given are written there
    writeFile(asNewCopy & ".part", commandLineParams().join("\n"))
    moveFile(asNewCopy & ".part", asNewCopy)
    quit 0
  if getEnv(AsProgram) == "1":
    runProgram(commandLineParams())
  block commandLine:
    # what the program reads from the new copy's command line
    let c = parseCommandLine(relaunchArgs(CarriedOn(agent: true, socket: "/s/a.sock",
      level: alChange), "/p/Job"))
    doAssert c.action == caRun and c.agent and c.socket == "/s/a.sock" and
      c.agentLevel == some(alChange) and c.project == some("/p/Job") and c.files.len == 0, $c
    let d = parseCommandLine(relaunchArgs(CarriedOn(), ""))
    doAssert not d.agent and d.agentLevel.isNone and d.project == some(""), $d
    doAssert not c.projectByAgent and not d.projectByAgent
    let e = parseCommandLine(relaunchArgs(CarriedOn(agent: true, socket: "/s/a.sock",
      level: alKeep), "/p/Job", coAgent))
    doAssert e.project == some("/p/Job") and e.projectByAgent, $e
  var fx = newFixtures()
  defer: fx.remove()
  let root = fx.dir
  for d in ["config", "data", "cache", "state"]: createDir(root / "home" / d)
  createDir(root / "run")
  setFilePermissions(root / "run", {fpUserRead, fpUserWrite, fpUserExec})
  let socket = fx.socketPath("a.sock")
  let output = root / "output.log"
  let second = canonical(root / "Second")
  let config = root / "home" / "config" / "viewSEG"
  let home = canonical(config / DefaultProjectName)
  let user = canonical(root / "User Project")
  let settings = config / SettingsFileName
  let kept = Settings(lastProject: user, recentProjects: @[user])
  proc checkSaved() =
    doAssert fileExists(settings), "the settings file is missing"
    let saved = loadSettings(settings)
    doAssert saved.settings.lastProject == kept.lastProject, "the user's last project changed"
    doAssert saved.settings.recentProjects == kept.recentProjects,
      "the user's recent projects changed"
  try:
    for dir in [user, second]:
      var holder = initAppState()
      holder.rememberFilesIn(root / "holder")
      holder.apply Command(kind: ckNewProject, projectPath: dir)
      doAssert waitUntil((discard holder.drainInbox(); holder.inProject and
        holder.jobs.active.len == 0))
      discard holder.shutdown()
    block quitWins: # before the program is started: its children are only new starts
      putEnv(AsNewCopy, "1")
      defer: delEnv(AsNewCopy)
      var n = 0
      proc round(kind: CommandKind; quit: Quit): int =
        inc n
        let dir = canonical(root) / ("quit" & $n)
        let target = if kind == ckNewProject: dir / "Fresh" else: dir / "Other"
        createDir(dir)
        if kind == ckOpenProject: copyDir(user, target)
        quitAsReady(dir, user, target, kind, quit)

      doAssert round(ckNewProject, quitNone) == 1, "New alone did not start the program again"
      doAssert round(ckNewProject, quitCloseWindow) == 0,
        "closing the window as New finished started the program again"
      doAssert round(ckNewProject, quitSdl) == 0,
        "an SDL quit as New finished started the program again"
      doAssert round(ckNewProject, quitStop) == 0,
        "a quit in the frame New finished started the program again"
      doAssert round(ckOpenProject, quitCloseWindow) == 0,
        "closing the window as Open finished started the program again"
    createDir(config)
    writeFile(settings, settingsDocument(kept))
    let first = startProcess("/bin/sh", args = @["-c", "exec \"$0\" \"$@\" > " &
      quoteShell(output) & " 2>&1", getAppFilename(), "--mcp=" & socket, "--mcp-level=keep"],
      env = programEnv(root), options = {poUsePath})
    var p: JsonNode = nil
    doAssert waitUntil((p = projectOf(socket); p != nil), initDuration(seconds = AnswerWithin)),
      "the program did not answer"
    doAssert p{"path"}.getStr == user, p{"path"}.getStr
    block refusedOpen:
      var client = connectAgent(socket)
      defer: client.close()
      doAssert client.initialize() != nil
      let refused = client.call("command", %*{"kind": "open project",
        "projectPath": root / "missing"})
      doAssert refused.failed and "there is no project.nif" in refused.text, $refused
      let stillOpen = client.call("state", %*{"parts": ["project"]})
      doAssert not stillOpen.failed and parseJson(stillOpen.text){"project"}{"path"}.getStr ==
        user, "a refused Open lost the connection or project"
    var was = first.processID
    let runs = max(1, parseInt(getEnv("VIEWSEG_RELAUNCH_RUNS", "1")))
    for run in 1 .. runs:
      let opened = change(socket, %*{"kind": "open project", "projectPath": second}, was,
        second, second)
      checkSaved()
      doAssert not first.running
      let copies = pidsOf(root)
      doAssert copies.len == 1, "copies: " & $copies
      was = copies[0]
      let closed = change(socket, %*{"kind": "close project"}, was, home, "")
      checkSaved()
      was = pidsOf(root)[0]
      echo "trelaunchrun: run ", run, ": open project answered again after ",
        opened.inMilliseconds, " ms, close project after ", closed.inMilliseconds, " ms"
    first.close()
    discard posix.kill(Pid(was), SIGINT)
    doAssert waitUntil(not alive(was), initDuration(seconds = 20)), "the last copy did not end"
    let text = readFile(output)
    doAssert "already running" notin text, text
    checkSaved()
    windowStarts(root, canonical(root) / "full", fx.socketPath("b.sock"))
  finally:
    for pid in pidsOf(root): discard posix.kill(Pid(pid), SIGKILL)
  echo "trelaunchrun: ok"

when isMainModule:
  main()
