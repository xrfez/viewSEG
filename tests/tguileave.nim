## A quit while work the user ordered is still writing, in the running frontend,
## headless, driven by real clicks: closing the window, Ctrl+Q, Ctrl+C and Project
## > New ask; Stay keeps the program, the project and the work; "Stop
## it and go on" quits. A quit asked while a New the user agreed to is still being
## made waits for its answer, and does not start the program again. With nothing
## writing, closing the window quits at once.
##
## Seen to fail, one at a time: with the window close setting `running` itself,
## "closing the window did not ask"; with Ctrl+Q doing so, "Ctrl+Q did not ask";
## with the window not turning `askBeforeLeaving` on, "New did not ask"; with the
## relaunch not waiting for a quit's question, "the program left while asking"; with
## Stay leaving Ctrl+C noted, "Stay did not keep the work".
##
## A SIGTERM (a logout, a service stop) quits without the question, also while
## the question is shown, as nobody may be there to answer; closing the window
## as the desktop does (WM_DELETE_WINDOW on X11, which SDL also turns into a quit
## event when it is the last window) still asks. Seen to fail: with SDL_EVENT_QUIT
## asking as a window close does, "a SIGTERM waited on the question"; without the
## SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE hint, "the run ended at: closing the window as
## the desktop does did not ask".
##
## Needs a display: it runs the frontend.

import std/[dynlib, monotimes, options, os]
import sdl3_nim
import viewSEG/core/[geometry, jobs, outputbatch, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

var
  SigInt {.importc: "SIGINT", header: "<signal.h>".}: cint
  SigTerm {.importc: "SIGTERM", header: "<signal.h>".}: cint
proc cRaise(sig: cint): cint {.importc: "raise", header: "<signal.h>".}

type
  XClientMessage = object
    ## Xlib's `XClientMessageEvent`, padded to the size of an `XEvent`.
    kind: cint
    serial: culong
    sendEvent: cint
    display: pointer
    window: culong
    messageType: culong
    format: cint
    data: array[5, clong]
    pad: array[12, clong]

proc closeAsDesktop() =
  ## Sends the main (first made) window WM_DELETE_WINDOW, as a window manager's
  ## close button does, so that SDL handles it as a real close.
  let x11 = loadLib("libX11.so.6")
  doAssert x11 != nil, "no libX11"
  let internAtom = cast[proc (d: pointer; name: cstring; onlyIfExists: cint): culong
    {.cdecl.}](x11.symAddr("XInternAtom"))
  let sendEvent = cast[proc (d: pointer; w: culong; propagate: cint; mask: clong;
    ev: ptr XClientMessage): cint {.cdecl.}](x11.symAddr("XSendEvent"))
  let flush = cast[proc (d: pointer): cint {.cdecl.}](x11.symAddr("XFlush"))
  var count: cint = 0
  let windows = cast[ptr UncheckedArray[ptr SDL_Window]](SDL_GetWindows(addr count))
  var main: ptr SDL_Window = nil
  for i in 0 ..< count:
    if main == nil or SDL_GetWindowID(windows[i]) < SDL_GetWindowID(main): main = windows[i]
  SDL_free(windows)
  let props = SDL_GetWindowProperties(main)
  let display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nil)
  let window = culong(SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0))
  doAssert display != nil and window != 0, "the main window is not an X11 window"
  var ev = XClientMessage(kind: 33, display: display, window: window, format: 32,
    messageType: internAtom(display, "WM_PROTOCOLS", 0))
  ev.data[0] = clong(internAtom(display, "WM_DELETE_WINDOW", 0))
  doAssert sendEvent(display, window, 0, 0, addr ev) != 0
  discard flush(display)

const AsNewCopy = "VIEWSEG_TEST_LEAVE_NEW_COPY" ## set: a new start, which only ends

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

type Step = object
  name: string
  act: proc (f: FrameInfo)
  done: proc (f: FrameInfo): bool

proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool): Step =
  Step(name: name, act: act, done: done)

proc drive(dir: string; relaunch: bool; steps: seq[Step]) =
  ## Runs the window through `steps`; the last one is to end the run.
  var at = 0
  var wait = 0
  var since = getMonoTime()
  var started = false
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if failed.len > 0 or f.core.projectOpening.len > 0 and not started: return
    if at >= steps.len:
      inc wait
      if wait > 5:
        failed = "the program did not quit"
        f.stop()
    elif not started:
      if f.index < 10 or not f.core.inProject: return
      steps[at].act(f)
      (started, wait, since) = (true, 0, getMonoTime())
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        (started, wait) = (false, 0)
      elif overdue(wait, 600, since):
        failed = steps[at].name
        f.stop()
  let code = run(RunOptions(persist: true, relaunch: relaunch, tray: true, configDir: some(dir /
      "config"),
    logDir: some(dir / "logs"), indexCacheDir: some(dir / "index"),
    userThemeDir: some(dir / "themes"), windowSize: (1280, 800),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]), onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  # (quitting by itself ends the run early: every step but the quit must be done)
  doAssert at >= steps.len - 1, "the run ended at: " & steps[at].name

proc main*() =
  if getEnv(AsNewCopy) == "1": quit 0
  putEnv(AsNewCopy, "1")
  defer: delEnv(AsNewCopy)
  withFixtures fx:
    var id = NoJob
    proc write(f: FrameInfo) =
      id = f.core.jobs.submit(outputBatchSpec(BatchAsk(destRoot: fx.dir / "out")),
        proc (ctx: JobContext) {.gcsafe.} =
        while true:
          ctx.checkCancelled()
          sleep 1)

    proc asking(f: FrameInfo): bool = f.markOf("leave.ask.stay").size.x > 0

    proc stayed(f: FrameInfo): bool =
      not f.asking and f.core.jobs.info(id).get.state in {jsQueued, jsRunning}

    proc press(mark: string): proc (f: FrameInfo) =
      result = proc (f: FrameInfo) =
        let at = f.markOf(mark).centre
        f.moveMouse(at)
        f.pressMouse(at, true)
        f.pressMouse(at, false)

    let stay = step("Stay did not keep the work", press("leave.ask.stay"), stayed)
    let goOn = step("go on did not quit", press("leave.ask.goon"),
      proc (f: FrameInfo): bool = false)
    let closed = proc (f: FrameInfo) = f.sayClosed()

    proc writeAndClose(f: FrameInfo) =
      f.write()
      f.sayClosed()

    proc ctrlQ(f: FrameInfo) =
      f.pressKey(skQ, true, {smCtrl})
      f.pressKey(skQ, false, {smCtrl})

    proc newProject(f: FrameInfo) =
      f.apply Command(kind: ckNewProject, projectPath: fx.dir / "Unmade")

    proc agreedNewThenClose(f: FrameInfo) =
      ## An agreed New, then the quit before the new project is made.
      f.write()
      f.apply Command(kind: ckNewProject, projectPath: fx.dir / "Made", stopsWork: true)
      f.sayClosed()

    proc ctrlC(f: FrameInfo) =
      doAssert cRaise(SigInt) == 0

    proc left(f: FrameInfo): bool =
      not f.asking and f.core.project.dir.extractFilename == "Gone"

    proc cancelAndClose(f: FrameInfo) =
      discard f.core.jobs.cancel(id)
      f.sayClosed()

    var waited = 0
    proc stillAsking(f: FrameInfo): bool =
      if f.core.relaunchWanted: inc waited
      waited > 5 and f.asking

    # The sanitizer build's -d:noSignalHandler (tests/config.nims) makes Nim's
    # `setControlCHook` do nothing, so the program cannot take Ctrl+C there
    let ctrlCSteps = when defined(addressSanitizer): newSeq[Step]() else: @[
      step("Ctrl+C did not ask", ctrlC, asking), stay,
      step("Ctrl+C did not ask a second time", ctrlC, asking), stay]

    drive(fx.dir / "a", false, @[
      step("closing the window did not ask", writeAndClose, asking), stay,
      step("Ctrl+Q did not ask", ctrlQ, asking), stay,
      step("New did not ask", newProject, asking), stay,
      ] & ctrlCSteps & @[
      step("closing the window did not ask again", closed, asking), goOn])
    doAssert not dirExists(fx.dir / "Unmade"), "Stay made the project"

    drive(fx.dir / "b", true, @[
      step("the program left while asking", agreedNewThenClose, stillAsking), goOn])

    proc newGone(f: FrameInfo) =
      f.write()
      f.apply Command(kind: ckNewProject, projectPath: fx.dir / "Gone")

    drive(fx.dir / "d", false, @[
      step("New did not ask before leaving", newGone, asking),
      step("go on did not open the project", press("leave.ask.goon"), left),
      step("a quit after the work was cancelled did not quit", cancelAndClose,
        proc (f: FrameInfo): bool = false)])

    proc sigterm(f: FrameInfo) =
      doAssert cRaise(SigTerm) == 0

    proc writeAndTerm(f: FrameInfo) =
      f.write()
      f.sigterm()

    proc writeAndCloseAsDesktop(f: FrameInfo) =
      f.write()
      closeAsDesktop()

    let never = proc (f: FrameInfo): bool = false
    drive(fx.dir / "e", false, @[
      step("closing the window as the desktop does did not ask", writeAndCloseAsDesktop,
        asking),
      step("a SIGTERM waited on the question", sigterm, never)])
    drive(fx.dir / "f", false, @[step("a SIGTERM asked", writeAndTerm, never)])

    drive(fx.dir / "c", false, @[
      step("closing the window with nothing writing did not quit", closed,
        proc (f: FrameInfo): bool = false)])

when isMainModule: main()
