## Starting the program: the steps that can fail, the message a failed step shows
## (`failureText`, saved in `<logs>/startup-failure.log`) and the claim on the data
## folder that refuses a second copy (`claimInstance`), and the start of a new copy
## of the program (`startNewCopy`). Nothing here needs the frontend's state; the only
## window that may be passed in is the main one, to size a message box (`wrapStartupDialog`).
## `ui/imgui/app` reports a failure with these.

import std/[options, sequtils, strutils, syncio, times, os, wordwrap]
import sdl3_nim
from dpi import displayContentScale
import ../../core/[crashlogs, filesystem]
from ../../core/log import LogEntry, fileLine, sevError
from ../../core/app/relaunch import notStartedWords
from ../../core/persist import Note, sessionLogPath
from ../../platform/newcopy import startCopy
from ../../platform/crashfile import redirectCrash
from ../../platform/paths import PathContext, currentContext, logDir

const
  failureLogName* = "startup-failure.log" ## in the log folder; the last failure only

type
  StartupStep* = enum
    ## The steps of starting the program, in order.
    ssVideo = "start SDL's video subsystem"
    ssWindow = "create the main window"
    ssGlContext = "create an OpenGL 3.3 core context"
    ssGlFunctions = "load the OpenGL functions"
    ssImguiSdl = "start Dear ImGui's SDL3 backend"
    ssImguiGl = "start Dear ImGui's OpenGL 3 backend"
    ssDrawing = "prepare its OpenGL drawing"
    ssProject = "open a startup project"

  StartupFailure* = object
    ## Why the program could not start.
    step*: StartupStep
    reason*: string  ## the project or library error; "" when there was no detail
    text*: string    ## the whole message shown to the user
    logFile*: string ## the unwrapped message's log file; "" if logging failed

  FailureHook* = proc (failure: StartupFailure) {.closure.}

const OpenGlHint =
  "viewSEG needs OpenGL 3.3. This computer's graphics driver, or a remote session, " &
  "does not offer it. Update the graphics driver or start viewSEG on the computer " &
  "itself.\n\n" &
  "On Windows without a graphics card, docs/QUICKSTART.md says how to add a software " &
  "OpenGL: see \"No graphics card, or an old driver (Windows)\"."

func namesOpenGl(reason, glLibrary: string): bool =
  # Whether SDL's `reason` names OpenGL: GL, GLX, EGL, or the library it was to
  # load (`glLibrary` when the user chose one, which need not have GL in its name).
  "GL" in reason or "opengl" in reason.toLowerAscii or
    (glLibrary.len > 0 and glLibrary in reason)

func hint(step: StartupStep; reason, glLibrary: string): string =
  # The advice a failed step adds to its message; "" when there is none.
  case step
  of ssVideo:
    "No display was found, or SDL has no video driver for it."
  of ssWindow:
    if namesOpenGl(reason, glLibrary): OpenGlHint
    else: "The display did not accept a new window."
  of ssGlContext, ssGlFunctions, ssImguiGl, ssDrawing:
    OpenGlHint
  of ssImguiSdl:
    "The graphics driver did not accept the display code."
  of ssProject:
    ""

func failureText*(step: StartupStep; reason, logFile: string; glLibrary = ""): string =
  ## The message a start-up failure shows: what failed, the library's words,
  ## a hint, and where the details are kept. A failure for want of OpenGL 3.3
  ## begins with what the user can do, then says what failed. `glLibrary` is the
  ## OpenGL library SDL was told to load, "" for the system's: a window that
  ## failed with a `reason` naming it, GL, GLX or EGL is such a failure.
  let failed = "viewSEG cannot start: it could not " & $step & "."
  let advice = hint(step, reason, glLibrary)
  let parts = if advice == OpenGlHint: [advice, failed, reason]
    else: [failed, reason, advice]
  result = parts.filterIt(it.len > 0).join("\n\n")
  if logFile.len > 0:
    result.add "\n\nThis message is saved in " & logFile

proc writeFailureLog*(dir, text: string): string =
  ## Writes `text`, dated, to `dir/startup-failure.log`; the file's path, or ""
  ## when it cannot be written.
  result = dir / failureLogName
  try:
    createDir(dir)
    writeFile(result, now().format("yyyy-MM-dd HH:mm:ss") & "\n" & text & "\n")
  except OSError, IOError:
    result = ""

type SessionStart* = object
  ## What a window run learns before its window opens.
  log*: string      ## this run's session log; "" for a temporary run
  notes*: seq[Note] ## to say in Messages: the previous run's crash, once

proc startSession*(persist: bool; logDir: Option[string]; ctx: Option[PathContext]):
    SessionStart =
  ## For a persistent run, the session log's path in `logDir`, else in the log
  ## folder of `ctx` (the running program's by default). Also notes the previous
  ## run's crash (`startCrashLog`) and, on Windows without stderr, opens a file
  ## for Nim's fatal diagnostics and a fault's line. Only `finishCrashLog`, after a normal return,
  ## removes this run's crash file and renames a warning the Messages list has shown.
  ## A temporary run gets neither and does not look at the log folder.
  result = SessionStart()
  if persist:
    let dir = if logDir.isSome: logDir.get else: ctx.get(currentContext()).logDir
    result.log = sessionLogPath(dir)
    result.notes = startCrashLog(result.log, redirectCrash)

const InstanceLockName* = "instance.lock"
  ## The file in the user's data folder (`configDir`) a window start locks.
  ## Not `.lock`: that name is a project's lock.

const AlreadyRunningText* = "viewSEG is already running."
  ## The one sentence a second start on the same data folder says.

type
  InstanceClaim* = enum
    icStarted        ## this copy may open the window
    icAlreadyRunning ## another copy holds the data folder's lock

var heldInstanceLocks: seq[FileLock] = @[]

proc claimInstance*(folder: string): InstanceClaim {.raises: [].} =
  ## Takes the lock `lockFile` already uses, waiting not at all, on
  ## `folder / InstanceLockName`, and holds it until this process ends.
  ## `icAlreadyRunning` only when another copy holds that lock (`failure`
  ## empty). An empty folder, or a lock that could not be taken for another
  ## reason, is `icStarted`: the start goes on.
  if folder.len == 0: return icStarted
  try:
    fs.createDir(folder)
  except OSError, IOError:
    return icStarted
  let lock = fs.lockFile(folder / InstanceLockName, initDuration())
  if lock.locked:
    heldInstanceLocks.add lock
    return icStarted
  if lock.failure.len == 0: return icAlreadyRunning
  icStarted

proc releaseInstance*() {.raises: [].} =
  ## Lets go the data folder's lock `claimInstance` took, at the end of a quit
  ## after which this copy starts its new copy (a project change): the new
  ## copy takes it.
  for l in heldInstanceLocks.mitems: fs.unlock(l)
  heldInstanceLocks.setLen 0

proc sayAlreadyRunning*(instead: proc (text: string) {.closure, raises: [].} = nil): int
    {.raises: [].} =
  ## Says `AlreadyRunningText` on stderr and in the same message box a start
  ## that cannot open a window uses. `instead` stands in for the box. Returns
  ## the exit code, 1. A failed write or a missing box does not raise.
  writeDiagnostic(AlreadyRunningText)
  if instead != nil:
    instead(AlreadyRunningText)
  elif not SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "viewSEG cannot start",
      AlreadyRunningText.cstring, nil):
    writeDiagnostic("no message box either: " & $SDL_GetError())
  1

proc wrapStartupDialog*(text: string; window: ptr SDL_Window): string =
  ## `text` with its lines wrapped to the width of the display `window` is on (the
  ## primary one when it has none), for a message box that has no wrapping of its own.
  var display = SDL_GetDisplayForWindow(window)
  if display == 0: display = SDL_GetPrimaryDisplay()
  var bounds: SDL_Rect
  let columns = if SDL_GetDisplayUsableBounds(display, addr bounds):
      # Leave room for the native dialog's margins and wide glyphs.
      let scale = max(1'f32, displayContentScale(display))
      clamp(int(bounds.w.float32 / scale / 24), 8, 64)
    else: 60
  result = text.splitLines().mapIt(it.wrapWords(columns)).join("\n")

proc startNewCopy*(exe: string; args: openArray[string]; project, logFile: string;
    instead: proc (text: string) {.closure, raises: [].} = nil): int {.raises: [].} =
  ## Starts the new copy of a project change, the program `exe` with `args`, which opens
  ## the project folder `project` ("" for the default project); 0. When it cannot be
  ## started, says why on stderr if open, in the session log `logFile` ("" for none) and
  ## in a message box (`instead` stands in for the box), and returns 1.
  let why = startCopy(exe, args)
  if why.len == 0: return 0
  let text = notStartedWords(exe, project, why)
  writeDiagnostic(text)
  if logFile.len > 0:
    try:
      var f: syncio.File
      if fs.open(f, logFile, fmAppend):
        try: f.write fileLine(LogEntry(time: getTime(), severity: sevError, source: "project",
          text: text))
        finally: fs.closeChecked(f, logFile)
    except IOError, OSError:
      discard # standard error and the box have it
  if instead != nil:
    instead(text)
  elif not SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "viewSEG did not start again",
      text.cstring, nil):
    writeDiagnostic("no message box either: " & $SDL_GetError())
  1
