## Without the persistence check a temporary run probed the log folder.
## Start-up failures are shown and logged, never silent: each step of opening
## the main window (SDL video, the window, the OpenGL 3.3 context, the OpenGL
## functions, Dear ImGui's SDL3 and OpenGL 3 backends) is made to fail in turn.
## Each must return exit code 1, call the failure hook once (it stands in for
## the message box, which would wait for a click), name the step, and write the
## message to the log folder. A normal start follows, which shows that every
## failed start cleaned up after itself, and then a real failure (an unknown
## SDL video driver).
##
## Every step that fails for the graphics driver begins with what to do, and the
## crash log is finished before the message. Seen to fail: without `ssImguiGl`
## among the OpenGL steps its message began "viewSEG cannot start"; without
## `finishCrashLog` in `fail` the warning was marked told at the message.
##
## A warning the saved Messages filter hid was marked seen when the body began
## (seen to fail with the mark set at the window, not the row).
## Seen to fail: with the result of `ImGui_ImplSDL3_InitForOpenGL` discarded
## again, as it was, the `ssImguiSdl` case ran to the end and returned 0; with
## `fail` writing to stderr directly again, `noStderr` got "errno: 9 `Bad file
## descriptor`" from the write and the hook (the message box) was never called.
## With `claimInstance` returning `icStarted` without looking at the lock,
## `claimInstance(held) == icAlreadyRunning` failed: "held lock was not refused".
## With a flock failure that is not another copy holding the lock returned as
## not locked and `failure` empty, `lockNotHeldDoesNotRefuse` refused the start
## ("refused the start").
##
## A second start on a data folder whose lock is held says viewSEG is already
## running, exits 1, and does no window work. Another data folder starts. The
## suite does not start the program binary (there is none to run, and building
## it here is not how these tests run): `claimInstance` decides, and
## `instanceGate` is what the entry point calls before `run`. The hook stands
## in for the message box, which would wait for a click.
##
## A start with kept settings opens the default project, made in the settings folder, and the
## command line's file in it. Seen to fail: with the start browsing the command line's file
## and opening no project, "the start did not open the default project".
## Without the database question in the startup gate, a command-line file opened while the
## project still waited for an answer.
##
## When startup paths went through the ordinary file listing, the default project opened first.
## With a refused agent open returning before any job, the new copy had no project.
## On the old start path, the matrix found files and drops sent to default instead of
## the last project, mixed project/data paths losing the project, and an explicit missing
## default leaving startup without a project.
## With the old lock ignored, a positional project with no document reopened the saved project.
## With no folder write check, a writable old lock let startup open the unwritable project.
## When a failed document stat counted as absent, startup opened the saved project instead.
## With a folder-existence check before the document stat, a denied parent hid the access error.
## With the project path first and the warning after the readouts, the cause did not fit.
## With the unwrapped dialog text, a long project path made both reasons too wide.
## With no fatal handling after both projects failed, startup drew frames and returned 0.
## When automatic listings opened projects, startup switched away from the chosen project.
## With 5200 ms between frames and a deadline measured from before run, the first frame
## already ran out of time while the chosen project was open and Files was still scanning.
## With the status deadline still checked during hover, it could stop the tooltip wait
## on the frame that hover began.
##
## The new copy of a project change that cannot be started is said in the message box (the
## hook stands in for it), on stderr and in the session log, with the program and the
## system's reason; one that starts says nothing. Seen to fail: with the box left out of
## `startNewCopy`, as it was, "the message box was not shown".
##
## A crash file counts as told only when Messages has drawn the warning. A start that
## fails at the startup project does not mark it; the first start that draws Messages
## holds the warning; the start after that says nothing. A later session-log name does
## not hide it. Seen to fail on the base, which never asks the rule off Windows:
## `shown == 0 and body and held` Messages did not draw the warning.
##
## A computer without OpenGL 3.3 is told so: real starts, each in a forked child
## with the variables that take OpenGL away (Linux, Mesa), and the words for
## SDL's reasons. Seen to fail: without the shader step the child with GLSL 1.40
## died of a segmentation fault; with the window's hint not asking what SDL's
## reason names, the missing-library child got "The display did not accept a new
## window."; with the map started after the plot had failed, the reason named the
## map's shader. With the cache variables left out and Mesa's cache filled by an earlier
## start, the reason was "the density shader: error: vertex shader lacks `main'" (the link),
## not the vertex shader's compile.
##
## Needs a display for the steps after SDL video: run under
## `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, monotimes, options, os, strutils, times]
when defined(posix):
  import std/posix
when defined(linux):
  import utils/flockfail
import sdl3_nim
import utils/[faultyfs, waiting]
import viewSEG
import viewSEG/core/[filesystem, jobs, persist, projectnif, settingsnif, state]
from viewSEG/core/geometry import vec2
from viewSEG/core/log import sevWarning
from viewSEG/core/crashlogs import noteCrashDrawn
import viewSEG/core/app/[dbfind, defaultproject, relaunch]
import viewSEG/platform/paths
import viewSEG/ui/imgui/app {.all.}
import viewSEG/ui/imgui/startup

let tmp = getTempDir() / ("viewseg_tstartup_" & $getCurrentProcessId())
let logs = tmp / "logs"

proc start(simulate: set[StartupStep]; failures: var seq[StartupFailure]): int =
  ## Runs the frontend for two frames with `simulate` failing.
  var got: seq[StartupFailure]
  result = run(RunOptions(maxFrames: 2, logDir: some(logs),
    userThemeDir: some(tmp / "no-user-themes"),
    onFailure: proc (f: StartupFailure) = got.add f).simulating(simulate))
  failures = got

let record = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"

type StartObservation = object
  code: int
  project, refusal, failure, failureDialog, failureLog: string
  record, visibleOnFailure: bool
  frames, failures: int

proc pushStartDrop(paths: openArray[string]) =
  doAssert SDL_Init(SDL_INIT_EVENTS)
  var event: SDL_Event
  event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_BEGIN)
  doAssert SDL_PushEvent(addr event)
  for path in paths:
    event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_FILE, data: path.cstring)
    doAssert SDL_PushEvent(addr event)
  event.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_COMPLETE)
  doAssert SDL_PushEvent(addr event)

proc observedStart(config: string; cmd: CommandLine; expectFile = false): StartObservation =
  var seen = StartObservation()
  var started: MonoTime
  proc look(f: FrameInfo) =
    inc seen.frames
    if f.index == 0: started = getMonoTime()
    seen.project = f.core.project.dir
    seen.refusal = f.core.openRefusal
    for session in f.core.sessions:
      if session.path.extractFilename == record.extractFilename: seen.record = true
    if ((seen.project.len > 0 or seen.refusal.len > 0) and
        (not expectFile or seen.record) and f.core.projectOpening.len == 0) or
        overdue(f.index, 60, started):
      f.stop()
  proc failed(f: StartupFailure) =
    inc seen.failures
    seen.failure = f.reason
    seen.failureDialog = f.text
    seen.failureLog = f.logFile
    let window = SDL_GL_GetCurrentWindow()
    seen.visibleOnFailure = window != nil and
      (SDL_GetWindowFlags(window) and SDL_WINDOW_HIDDEN) == 0
  seen.code = run(RunOptions(persist: true, relaunch: true, configDir: some(config),
    logDir: some(tmp / "matrix-logs"), indexCacheDir: some(tmp / "matrix-index"),
    userThemeDir: some(tmp / "no-user-themes"), openPaths: cmd.files, project: cmd.project,
    projectBy: if cmd.projectByAgent: coAgent else: coWindow, agentLevel: cmd.agentLevel,
    onFrame: look, onFailure: failed))
  result = seen

when defined(linux):
  proc startWithout(name: string; env: openArray[(string, string)]; opts: RunOptions;
      step: StartupStep; says: string) =
    ## Starts the program in a forked child with `env` set, which the graphics
    ## libraries read once in a process: so this runs before anything here has
    ## started SDL or a thread. The start must fail at `step`, before a frame,
    ## with `says` and what to do about OpenGL in the message.
    let dir = tmp / name
    createDir(dir)
    let pid = fork()
    if pid == 0:
      var code = 9
      try:
        for (key, value) in env: putEnv(key, value)
        var frames = 0
        var got: seq[StartupFailure]
        var asked = opts
        asked.logDir = some(dir)
        asked.userThemeDir = some(dir / "themes")
        asked.agentSocket = dir / "agent.sock"
        asked.maxFrames = 2
        asked.onFrame = proc (f: FrameInfo) = inc frames
        asked.onFailure = proc (f: StartupFailure) = got.add f
        let exit = run(asked)
        if exit != 1 or got.len != 1: code = 1
        elif got[0].step != step: code = 2
        elif says notin got[0].reason: code = 3
        elif "viewSEG needs OpenGL 3.3" notin got[0].text or
            "docs/QUICKSTART.md" notin got[0].text: code = 4
        elif got[0].text notin readFile(dir / failureLogName): code = 5
        elif frames != 0 or fileExists(asked.agentSocket): code = 6
        else: code = 0
        if code != 0: stderr.writeLine name & ": " & $got
      except Exception:
        stderr.writeLine name & ": " & getCurrentExceptionMsg()
      exitnow(cint(code))
    var status: cint
    doAssert waitpid(pid, status, 0) == pid
    doAssert WIFEXITED(status), name & ": the start died, signal " & $WTERMSIG(status)
    doAssert WEXITSTATUS(status) == 0, name & ": " & $WEXITSTATUS(status) &
      " (1 exit, 2 step, 3 reason, 4 words, 5 log, 6 ran on)"
    echo "tstartup: ", name, ": told that OpenGL is wanting"

  proc withoutOpenGl() =
    # "the density vertex shader" and no more: Mesa's cache is off for the child, so the
    # driver compiles the density vertex shader and rejects it there. With the shader
    # in a cache from an earlier start, the compile passes and the link is refused instead,
    # and newer Mesa crashes in that link.
    let noShaders = {"MESA_GL_VERSION_OVERRIDE": "3.3FC", "MESA_GLSL_VERSION_OVERRIDE": "140",
      "MESA_SHADER_CACHE_DISABLE": "true", "MESA_GLSL_CACHE_DISABLE": "true"}
    for (name, opts) in {"shaders": RunOptions(),
        "shaders, a file": RunOptions(openPaths: @[record]),
        "shaders, agent control": RunOptions(agent: true),
        "shaders, kept settings": RunOptions(persist: true, openPaths: @[record],
          configDir: some(tmp / "gl-config"), indexCacheDir: some(tmp / "gl-index"))}:
      startWithout(name, noShaders, opts, ssDrawing, "the density vertex shader")
    startWithout("no OpenGL library", {"SDL_OPENGL_LIBRARY": "/nonexistent"}, RunOptions(),
      ssWindow, "/nonexistent")
    startWithout("no EGL library",
      {"SDL_VIDEO_FORCE_EGL": "1", "SDL_EGL_LIBRARY": "/nonexistent"}, RunOptions(),
      ssWindow, "EGL")
    startWithout("OpenGL 2.1", {"MESA_GL_VERSION_OVERRIDE": "2.1"}, RunOptions(),
      ssGlContext, "")

proc main*() =

  try:
    when defined(linux):
      withoutOpenGl()

      block lockNotHeldDoesNotRefuse:
        # before any window work: a forked child, so no thread is running yet
        let folder = tmp / "enolck"
        let pid = fork()
        if pid == 0:
          var code = 9
          try:
            flockFailsEnolck()
            if claimInstance(folder) != icStarted: code = 1
            else:
              var said = false
              let gate = instanceGate(caRun, folder,
                proc (text: string) = said = true)
              if gate != 0 or said: code = 2
              else: code = 0
          except CatchableError:
            code = 9
          exitnow(cint(code))
        var status: cint
        doAssert waitpid(pid, status, 0) == pid
        doAssert WIFEXITED(status) and WEXITSTATUS(status) == 0,
          "a lock the kernel cannot take refused the start (1 claim, 2 gate, 9 raised): " &
          $WEXITSTATUS(status)

    block eachStepFails:
      for step in StartupStep:
        removeDir(logs)
        var failures: seq[StartupFailure]
        let code = start({step}, failures)
        doAssert code == 1, $step & ": exit code " & $code
        doAssert failures.len == 1, $step & ": hook called " & $failures.len & " times"
        let f = failures[0]
        doAssert f.step == step, $f.step
        doAssert ("could not " & $step & ".") in f.text, f.text
        doAssert f.logFile == logs / failureLogName, f.logFile
        doAssert f.logFile in f.text, "the message names the log file: " & f.text
        let logged = readFile(f.logFile)
        doAssert f.text in logged, logged
        echo "tstartup: ", step, ": reported and logged"

    block messageWording:
      let t = failureText(ssGlContext, "GLX: no matching config", "/x/startup-failure.log")
      doAssert t.startsWith("viewSEG needs OpenGL 3.3. This computer's graphics driver, or a " &
        "remote session, does not offer it. Update the graphics driver or start viewSEG on " &
        "the computer itself.\n\n"), t
      doAssert "\n\nviewSEG cannot start: it could not create an OpenGL 3.3 core context." &
        "\n\nGLX: no matching config\n\n" in t, t
      doAssert t.endsWith("This message is saved in /x/startup-failure.log")
      doAssert "saved in" notin failureText(ssVideo, "", "") # no log file: not mentioned

    block driverStepsSayWhatToDo:
      for step in [ssGlContext, ssGlFunctions, ssImguiGl, ssDrawing]:
        var failures: seq[StartupFailure]
        discard start({step}, failures)
        doAssert failures.len == 1
        let text = failures[0].text
        doAssert text.startsWith("viewSEG needs OpenGL 3.3.") and
          "start viewSEG on the computer itself" in text, text

    block crashLogFinishedBeforeTheBox:
      # Only a Windows desktop start makes a crash file, so this asks the crash
      # log itself: once it is finished, a row drawn no longer marks the
      # earlier run's warning as told.
      let folder = tmp / "box-logs"
      createDir(folder)
      let crash = folder / "viewSEG-20200101-000000-9.crash"
      writeFile(crash, "Error: boom\n")
      var asked = 0
      discard run(RunOptions(persist: true, configDir: some(tmp / "box-config"),
        logDir: some(folder), userThemeDir: some(tmp / "no-user-themes"),
        onFailure: proc (f: StartupFailure) =
        inc asked
        noteCrashDrawn("An earlier run ended unexpectedly. " & crash & " — Error: boom")
      ).simulating({ssImguiGl}))
      doAssert asked == 1
      doAssert fileExists(crash), "the crash log was still open at the message"

    block windowWordsByReason:
      for reason in ["GLX is not supported", "Could not load EGL library",
          "Failed loading libGL.so.1: cannot open shared object file",
          "No matching GL pixel format available", "Failed loading opengl32.dll"]:
        let t = failureText(ssWindow, reason, "")
        doAssert "viewSEG needs OpenGL 3.3" in t and "new window" notin t, t
      let named = failureText(ssWindow, "Failed loading /opt/x.so", "", "/opt/x.so")
      doAssert "viewSEG needs OpenGL 3.3" in named, named
      for reason in ["", "BadAlloc (insufficient resources)"]:
        let t = failureText(ssWindow, reason, "")
        doAssert "The display did not accept a new window." in t and "OpenGL" notin t, t

    block unwritableLogFolder:
      # A log folder that cannot be made still reports the failure, without a file.
      writeFile(tmp / "a-file", "")
      var got: seq[StartupFailure]
      let code = run(RunOptions(logDir: some(tmp / "a-file" / "logs"),
        onFailure: proc (f: StartupFailure) = got.add f).simulating({ssWindow}))
      doAssert code == 1 and got.len == 1
      doAssert got[0].logFile == "" and "saved in" notin got[0].text, got[0].text

    block noStderr:
      # A program started from the desktop (on Windows, say) may have no usable
      # stderr, and Nim raises when a write fails: the failure must still reach
      # the message box (the hook here). Closing descriptor 2 makes writes fail
      # that way. SDL video is not started (simulated), so nothing else takes
      # descriptor 2 meanwhile.
      when defined(posix):
        let saved = dup(2)
        discard posix.close(2)
        var failures: seq[StartupFailure]
        var code = -1
        var raised = ""
        try:
          code = start({ssVideo}, failures)
        except IOError as e:
          raised = e.msg
        discard dup2(saved, 2)
        discard posix.close(saved)
        doAssert raised.len == 0, "a failed write to stderr stopped the report: " & raised
        doAssert code == 1 and failures.len == 1, $code & ", " & $failures.len

    block startsAfterwards:
      var failures: seq[StartupFailure]
      let code = start({}, failures)
      if code != 0:
        echo "FAIL tstartup: the window could not be opened: ", failures
      doAssert code == 0 and failures.len == 0

    block temporaryRun:
      var probed = false
      var context = currentContext()
      context.isWritableDir = proc (path: string): bool =
        probed = true
        result = false
      let code = run(RunOptions(maxFrames: 2, pathContext: some(context),
        assetDirs: some(currentContext().assetDirs), userThemeDir: some(tmp / "themes"),
        indexCacheDir: some(tmp / "index")))
      doAssert code == 0
      doAssert not probed, "temporary run probed the log folder"

    block startsInTheDefaultProject:
      # A start with kept settings and nothing to reopen makes the default project in the
      # settings folder and opens it; the command line's file opens in it.
      let config = tmp / "default-start"
      var started: MonoTime
      var project = ""
      var shown = false
      var why = ""
      proc look(f: FrameInfo) =
        if f.index == 0: started = getMonoTime()
        project = if f.core.inProject: f.core.project.dir else: ""
        shown = f.core.sessions.len > 0 and
          f.core.sessions[0].path.extractFilename == "shots.sgy"
        if (project.len > 0 and shown) or overdue(f.index, 60, started): f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        logDir: some(tmp / "default-logs"), indexCacheDir: some(tmp / "default-index"),
        userThemeDir: some(tmp / "no-user-themes"), openPaths: @[record], onFrame: look,
        onFailure: proc (f: StartupFailure) = why = f.text))
      doAssert code == 0, why
      doAssert project == absolutePath(config / DefaultProjectName).normalizedPath,
        "the start did not open the default project: " & project
      doAssert shown, "the command line's file was not opened in the default project"
      doAssert fileExists(config / DefaultProjectName / "project.nif")

    block startupWaitsForDatabaseAnswer:
      let config = tmp / "database-start"
      let old = tmp / "Database original"
      let moved = tmp / "Database moved"
      let field = tmp / "Database data"
      createDir(field)
      var st = initAppState()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckNewProject, projectPath: old, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady and
        st.jobs.active.len == 0), "the original project did not open"
      discard st.shutdown()
      moveDir(old, moved)
      st = initAppState()
      defer: discard st.shutdown()
      st.rememberFilesIn(config)
      st.keepDefaultProjectIn(config)
      st.openStartupProject(some(moved), coWindow, @[record])
      doAssert st.settle(st.dbFind.asking and st.jobs.active.len == 0),
        "startup did not reach the database question"
      doAssert st.sessions.len == 0, "a command-line file opened before the database answer"
      st.answerDbFind(yes = true)
      doAssert st.settle(not st.dbFind.waits(moved) and st.sessions.len == 1 and
        st.sessions[0].path == record), "the command-line file was not opened after the answer"

    block refusedStartProject:
      let config = tmp / "refused-start"
      let made = tmp / "Made"
      var old = initAppState()
      old.keepDefaultProjectIn(config)
      old.openDefaultProject()
      doAssert waitUntil((discard old.drainInbox(); old.inProject))
      old.relaunchOnProjectChange(true)
      old.useLiveAgentLevel(alWrite)
      old.apply Command(kind: ckNewProject, origin: coAgent, projectPath: made)
      old.useLiveAgentLevel(alChange) # the approved make has not been taken in yet
      doAssert waitUntil((discard old.drainInbox(); old.relaunchWanted))
      let args = relaunchArgs(CarriedOn(levelGiven: true, level: old.agentLevel),
        old.relaunchProject, old.relaunchBy)
      discard old.shutdown()
      let empty = tmp / "Empty"
      createDir(empty)
      let newer = tmp / "Newer"
      let busy = tmp / "Busy"
      let unwritable = tmp / "Cannot take lock"
      let doc = readFile(documentOf(made))
      for dir in [newer, busy, unwritable]:
        createDir(dir)
        writeFile(documentOf(dir), if dir == newer: doc.replace("(version 1)",
            "(version 2)") else: doc)
      createDir(unwritable / LockName)
      var held = fs.lockFile(busy / LockName, initDuration())
      doAssert held.locked, held.failure
      defer: fs.unlock(held)
      for (cmd, folder, reason) in [(parseCommandLine(args), made, "It needs keep"),
          (parseCommandLine(["--project=" & empty]), empty, "there is no project.nif"),
          (parseCommandLine([newer]), newer, "a newer viewSEG made it"),
          (parseCommandLine([busy]), busy, "has it open"),
          (parseCommandLine([unwritable]), unwritable, "lock file cannot be opened")]:
        var opened, refusal = ""
        var started: MonoTime
        proc look(f: FrameInfo) =
          if f.index == 0: started = getMonoTime()
          opened = f.core.project.dir
          refusal = f.core.openRefusal
          if opened.len > 0 or f.core.projectOpening.len == 0 or overdue(f.index, 60, started):
            f.stop()
        let code = run(RunOptions(persist: true, relaunch: true, configDir: some(config),
          logDir: some(tmp / "refused-logs"), indexCacheDir: some(tmp / "refused-index"),
          openPaths: cmd.files, project: cmd.project,
          projectBy: if cmd.projectByAgent: coAgent else: coWindow,
          agentLevel: cmd.agentLevel, onFrame: look))
        doAssert code == 0
        doAssert opened == canonical(config / DefaultProjectName),
          "a refused start did not open the default project: " & opened
        doAssert reason in refusal and folder in refusal, refusal

    block directStart:
      let target = tmp / "Start Project"
      createDir(target)
      writeFile(documentOf(target), projectDocument(ProjectDoc(name: "Start Project")))
      for dropped in [false, true]:
        let config = tmp / (if dropped: "drop-start" else: "folder-start")
        var opened = ""
        var started: MonoTime
        proc look(f: FrameInfo) =
          if f.index == 0: started = getMonoTime()
          opened = f.core.project.dir
          if opened.len > 0 or overdue(f.index, 60, started): f.stop()
        if dropped:
          doAssert SDL_Init(SDL_INIT_EVENTS)
          for kind in [SDL_EVENT_DROP_BEGIN, SDL_EVENT_DROP_FILE, SDL_EVENT_DROP_COMPLETE]:
            var event: SDL_Event
            event.drop = SDL_DropEvent(type_field: kind)
            if kind == SDL_EVENT_DROP_FILE: event.drop.data = target.cstring
            doAssert SDL_PushEvent(addr event)
        let args = if dropped: newSeq[string]() else: @[target]
        let cmd = parseCommandLine(args)
        let code = run(RunOptions(persist: true, relaunch: true, configDir: some(config),
          logDir: some(tmp / "direct-logs"), indexCacheDir: some(tmp / "direct-index"),
          openPaths: cmd.files, project: cmd.project, onFrame: look))
        doAssert code == 0
        doAssert opened == canonical(target), "first project opened: " & opened
        doAssert not dirExists(config / DefaultProjectName), "opened the default project first"

    block writableLockInReadOnlyFolder:
      let config = tmp / "read-only-start"
      let target = tmp / "Read-only project"
      createDir(target)
      writeFile(documentOf(target), projectDocument(ProjectDoc(name: "Read-only project")))
      writeFile(target / LockName, "")
      # Keep opens of the lock and document working. Creating a sibling of the
      # layout must fail even under an account that can bypass mode bits.
      install()
      fault(target / ProjectLayoutName & ".", fkFail, {foOpen})
      defer:
        setFsHook(nil)
        setIoHook(nil)
      let opened = observedStart(config, parseCommandLine([target, record]), expectFile = true)
      doAssert opened.code == 0 and opened.project == canonical(config / DefaultProjectName),
        $opened
      doAssert opened.record and target in opened.refusal and
        "project folder cannot be written" in opened.refusal, $opened
      doAssert not fileExists(target / OwnerName)

    block inaccessibleProjectDocument:
      let target = tmp / "Inaccessible project"
      let last = tmp / "Saved project"
      for folder in [target, last]:
        createDir(folder)
        writeFile(documentOf(folder), projectDocument(ProjectDoc(name: folder.extractFilename)))
      install()
      fault(documentOf(canonical(target)), fkFail, {foStat})
      defer:
        setFsHook(nil)
        setIoHook(nil)
      for dropped in [false, true]:
        let config = tmp / (if dropped: "unreadable-drop" else: "unreadable-argument")
        createDir(config)
        writeFile(config / SettingsFileName,
          settingsDocument(Settings(reopenProject: true, lastProject: last)))
        if dropped: pushStartDrop([target])
        let paths = if dropped: @[record] else: @[target, record]
        let opened = observedStart(config, parseCommandLine(paths), expectFile = true)
        doAssert opened.code == 0 and opened.project == canonical(config / DefaultProjectName),
          $opened
        doAssert opened.record and "project.nif cannot be read" in opened.refusal and
          target in opened.refusal, $opened

    when not defined(windows):
      block inaccessibleParentOfStartupProject:
        let config = tmp / "denied-traversal"
        let share = tmp / "Share"
        let target = share / "Survey"
        let last = tmp / "Saved before denied traversal"
        for folder in [target, last]:
          createDir(folder)
          writeFile(documentOf(folder), projectDocument(ProjectDoc(name: folder.extractFilename)))
        createDir(config)
        writeFile(config / SettingsFileName,
          settingsDocument(Settings(reopenProject: true, lastProject: last)))
        let permissions = getFilePermissions(share)
        setFilePermissions(share, permissions - {fpUserExec, fpGroupExec, fpOthersExec})
        defer: setFilePermissions(share, permissions)
        # An account with permission to bypass mode bits can still traverse Share.
        if not dirExists(target):
          let opened = observedStart(config, parseCommandLine([target, record]), expectFile = true)
          doAssert opened.code == 0 and opened.project == canonical(config / DefaultProjectName),
            "a startup folder behind a denied parent did not fall back to default: " & $opened
          doAssert opened.record and target in opened.refusal and
            osErrorMsg(OSErrorCode(EACCES)) in opened.refusal, $opened

    block chooseStartProject:
      let target = tmp / "Requested project"
      let last = tmp / "Last project"
      let oldLock = tmp / "Project with only an old lock"
      createDir(oldLock)
      writeFile(oldLock / LockName, "")
      for folder in [target, last]:
        createDir(folder)
        writeFile(documentOf(folder), projectDocument(ProjectDoc(name: folder.extractFilename)))
      var errors: seq[string] = @[]
      for (name, args, dropped, reopen, want, expectFile) in [
          ("plain-last", @[], @[], true, last, false),
          ("plain-default", @[], @[], false, "", false),
          ("arguments-in-last", @[record], @[], true, last, true),
          ("drop-in-last", @[], @[record], true, last, true),
          ("folder-and-file", @[target, record], @[], true, target, true),
          ("drop-folder-and-file", @[], @[record, target], true, target, true),
          ("document-and-file", @[record, documentOf(target)], @[], true, target, true),
          ("drop-document-and-file", @[], @[documentOf(target), record], true, target, true),
          ("argument-and-drop", @[record], @[target], true, target, true),
          ("explicit-and-file", @["--project=" & target, record], @[], true, target, true),
          ("old-lock-only", @[oldLock, record], @[], true, "", true),
          ("missing-explicit-default", @["--project=" & tmp / "missing-explicit-default" /
            DefaultProjectName, record], @[], true, "", true)]:
        let config = tmp / name
        createDir(config)
        let settings = Settings(reopenProject: reopen, lastProject: last)
        writeFile(config / SettingsFileName, settingsDocument(settings))
        let cmd = parseCommandLine(args)
        if dropped.len > 0: pushStartDrop(dropped)
        let wanted = if want.len > 0: want else: config / DefaultProjectName
        let opened = observedStart(config, cmd, expectFile)
        if opened.code != 0 or opened.project != canonical(wanted) or
            (expectFile and not opened.record) or
            (want.len > 0 and dirExists(config / DefaultProjectName)):
          errors.add name & ": " & $opened
        elif name == "old-lock-only" and
            (oldLock notin opened.refusal or "there is no project.nif" notin opened.refusal):
          errors.add name & ": missing document refusal: " & opened.refusal
      doAssert errors.len == 0, errors.join("\n")

    block startupListingsKeepTheProject:
      let data = tmp / "Data that also holds a project"
      let target = tmp / "Project with a data folder"
      createDir(data)
      createDir(target)
      writeFile(documentOf(data), projectDocument(ProjectDoc(name: "Other project")))
      writeFile(documentOf(target), projectDocument(ProjectDoc(name: "Requested project",
        data: @[ProjectPath(absolute: data)])))
      let shot = data / record.extractFilename
      copyFile(record, shot)
      let dataDir = canonical(data)
      let shotPath = canonical(shot)
      for asked in [true, false]:
        let explicit = asked
        let config = tmp / (if explicit: "listed-data" else: "listed-recent")
        createDir(config)
        writeFile(config / SettingsFileName, settingsDocument(Settings(recentFolders: @[data])))
        let expected = canonical(if explicit: target else: config / DefaultProjectName)
        var
          outcome = none(string)
          phaseFrame = 0
          phaseStart: MonoTime
          dropped = false
        proc look(f: FrameInfo) =
          if outcome.isSome: return # the shutdown frames can call this hook again
          if f.index == 0: phaseStart = getMonoTime()
          let opened = f.core.project.dir
          let opening = f.core.projectOpening
          let timedOut = overdue(f.index - phaseFrame, 60, phaseStart)
          var failure = ""
          if dropped:
            if opened == expected and not timedOut: return
            if opened != dataDir:
              failure = "dropping " & dataDir & " left " & opened & " open"
          elif opened != expected:
            failure = "startup opened " & opened & " instead of " & expected
          elif opening.len > 0:
            failure = "automatic listing in " & expected & " tried to open " & opening
          else:
            let files = f.core.fileList
            if files.scanning:
              if not timedOut: return
              failure = "Files did not finish listing " & dataDir & " in " & expected
            elif files.folder != dataDir or files.entries.len != 1 or
                files.entries[0].path != shotPath:
              failure = "Files did not list " & shotPath & " in " & expected &
                " (folder: " & files.folder & ", entries: " & $files.entries.len & ") " & files.error
            elif explicit:
              dropped = true
              phaseFrame = f.index
              phaseStart = getMonoTime()
              f.dropPaths([data])
              return
          outcome = some(failure)
          f.stop()
        let code = run(RunOptions(persist: true, configDir: some(config),
          project: if explicit: some(target) else: none(string), onFrame: look,
          logDir: some(tmp / "listing-logs"), indexCacheDir: some(tmp / "listing-index")))
        doAssert code == 0, "startup returned " & $code
        doAssert outcome.isSome, "startup ended before the listing and project could be checked"
        doAssert outcome.get.len == 0, outcome.get

    block fallbackReasonInStatus:
      let config = tmp / "fallback-status"
      let asked = tmp / (repeat("Long project folder ", 6) & "end")
      let cause = "there is no project.nif"
      let label = "status.refusal.label:"
      let tip = "status.refusal.tip:"
      var shown = false
      var hovering = false
      var statusStart: MonoTime
      var tooltipStart: MonoTime
      var hoverFrame = 0
      proc look(f: FrameInfo) =
        if f.index == 0: statusStart = getMonoTime()
        if f.core.sessions.len > 0:
          for name in f.markNames(label):
            let r = f.markOf(name)
            doAssert name[label.len .. ^1].toLowerAscii.startsWith(cause), name
            doAssert r.size.x > 0 and r.pos.x + r.size.x <= f.width.float32, $r
            doAssert asked notin name, name
            if not hovering:
              f.moveMouse(vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2))
              hovering = true
              tooltipStart = getMonoTime()
              hoverFrame = f.index
          for name in f.markNames(tip):
            shown = asked in name and cause in name.toLowerAscii
          if shown: f.stop()
        if (not hovering and overdue(f.index, 60, statusStart)) or
            (hovering and overdue(f.index - hoverFrame, 60, tooltipStart)):
          f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config), project: some(asked),
        openPaths: @[record], windowSize: (1280, 800), onFrame: look,
        logDir: some(tmp / "status-logs"), indexCacheDir: some(tmp / "status-index")))
      doAssert code == 0 and shown, "the fallback status did not show its cause and path"

    block noUsableDefault:
      let asked = tmp / ("Missing-project-" & repeat("W", 103))
      for explicit in [true, false]:
        let config = tmp / (if explicit: "both-missing" else: "default-blocked")
        createDir(config)
        let blocked = config / DefaultProjectName
        writeFile(blocked, "a file occupies the folder's path")
        let args = if explicit: @["--project=" & asked, record] else: @[record]
        let failed = observedStart(config, parseCommandLine(args))
        doAssert failed.code == 1 and failed.failures == 1, $failed
        doAssert failed.frames == 0 and not failed.visibleOnFailure and not failed.record, $failed
        doAssert blocked in failed.failure and "Cannot make the default project" in failed.failure,
          failed.failure
        if explicit:
          doAssert asked in failed.failure and "there is no project.nif" in failed.failure,
            failed.failure
          for line in failed.failureDialog.splitLines:
            doAssert line.len <= 64, "the startup dialog line is too wide: " & line
          let words = failed.failureDialog.splitWhitespace().join(" ")
          doAssert "there is no project.nif" in words and
            "Cannot make the default project" in words, failed.failureDialog
          let logged = readFile(failed.failureLog)
          doAssert asked in logged and blocked in logged, logged
      let config = tmp / "default-held"
      let dir = config / DefaultProjectName
      createDir(dir)
      writeFile(documentOf(dir), projectDocument(ProjectDoc(name: DefaultProjectName)))
      var held = fs.lockFile(dir / LockName, initDuration())
      doAssert held.locked, held.failure
      defer: fs.unlock(held)
      let failed = observedStart(config, parseCommandLine(@[]))
      doAssert failed.code == 1 and failed.failures == 1 and failed.frames == 0 and
        not failed.visibleOnFailure and dir in failed.failure and "has it open" in failed.failure,
        $failed

    block alreadyRunning:
      const Sentence = "viewSEG is already running."
      let held = tmp / "held"
      let other = tmp / "other"
      createDir(held)
      let ours = fs.lockFile(held / InstanceLockName, initDuration())
      doAssert ours.locked, "could not hold the lock: " & ours.failure
      doAssert claimInstance(held) == icAlreadyRunning, "held lock was not refused"
      var heard = ""
      var windowWork = false
      var code = 0
      when defined(posix):
        let errFile = tmp / "stderr.txt"
        let saved = dup(2)
        doAssert saved >= 0
        let fd = posix.open(errFile.cstring, O_WRONLY or O_CREAT or O_TRUNC, 0o600)
        doAssert fd >= 0 and dup2(fd, 2) == 2
        discard posix.close(fd)
        try:
          code = instanceGate(caRun, held, proc (text: string) = heard = text)
          if code == 0: windowWork = true
          flushFile(stderr)
        finally:
          discard dup2(saved, 2)
          discard posix.close(saved)
        let err = readFile(errFile)
        doAssert Sentence in err, err
      else:
        code = instanceGate(caRun, held, proc (text: string) = heard = text)
        if code == 0: windowWork = true
      doAssert code == 1 and not windowWork, "refused start did window work, exit " & $code
      doAssert heard == Sentence, heard
      doAssert heard.count('.') == 1 and '\n' notin heard, heard
      var said = false
      let fresh = tmp / "no-window-modes"
      for action in CommandAction:
        if action != caRun:
          let skipped = instanceGate(action, fresh, proc (text: string) = said = true)
          doAssert skipped == 0, $action
      doAssert not said and not dirExists(fresh)
      doAssert claimInstance("") == icStarted
      let asFile = tmp / "not-a-dir"
      writeFile(asFile, "x")
      doAssert claimInstance(asFile) == icStarted
      let bad = tmp / "lock-is-dir"
      createDir(bad / InstanceLockName)
      doAssert claimInstance(bad) == icStarted, "a lock that cannot be taken must not refuse"
      var otherSaid = ""
      let otherCode = instanceGate(caRun, other, proc (text: string) = otherSaid = text)
      doAssert otherCode == 0 and otherSaid.len == 0, otherSaid
      doAssert InstanceLockName == "instance.lock", InstanceLockName
      doAssert fileExists(other / InstanceLockName)
      doAssert not fileExists(other / ".lock")
      var opened = false
      var why = ""
      let started = run(RunOptions(maxFrames: 2, persist: true, configDir: some(other),
        logDir: some(tmp / "other-logs"), indexCacheDir: some(tmp / "other-index"),
        userThemeDir: some(tmp / "no-user-themes"),
        onFrame: proc (frame: FrameInfo) = opened = true,
        onFailure: proc (f: StartupFailure) = why = f.text))
      doAssert started == 0 and opened, why
      let savedConfig = getEnv("XDG_CONFIG_HOME")
      let savedHome = getEnv("HOME")
      putEnv("XDG_CONFIG_HOME", tmp / "xdg")
      putEnv("HOME", tmp / "home")
      var folder = ""
      var expected = ""
      try:
        folder = instanceDataFolder()
        expected = configDir()
      finally:
        if savedConfig.len == 0: delEnv("XDG_CONFIG_HOME")
        else: putEnv("XDG_CONFIG_HOME", savedConfig)
        if savedHome.len == 0: delEnv("HOME")
        else: putEnv("HOME", savedHome)
      doAssert folder == expected and folder.len > 0, folder
      doAssert ours.locked
      echo "tstartup: already running: refused; another folder started"

    block newCopyNotStarted:
      # the new copy of a project change: a program that cannot be started is said in the
      # box, on stderr and in the session log; one that starts says nothing
      createDir(tmp)
      let session = tmp / "session.log"
      let missing = tmp / "gone" / "viewSEG"
      var box = ""
      let code = startNewCopy(missing, ["--project=/p/Job"], "/p/Job", session,
        proc (text: string) = box = text)
      doAssert code == 1, $code
      doAssert box.len > 0, "the message box was not shown"
      doAssert box.startsWith("viewSEG could not be started again in the project /p/Job: " &
        "the program " & missing & " did not start ("), box
      doAssert box.endsWith(").") and "()" notin box, "the system's reason is missing: " & box
      doAssert '\n' notin box, box
      doAssert box in readFile(session), "the session log does not have it"
      let said = box
      box = ""
      when defined(posix):
        doAssert startNewCopy("/bin/sh", ["-c", "exit 0"], "", "",
          proc (text: string) = box = text) == 0
        doAssert box.len == 0, box
      doAssert notStartedWords("/x", "", "why") ==
        "viewSEG could not be started again in the default project: the program /x did " &
        "not start (why)."
      echo "tstartup: a new copy that cannot be started: ", said

    block crashToldWhenDrawn:
      let folder = tmp / "crash-told-logs"
      createDir(folder)
      let crash = folder / "viewSEG-20200101-000000-9.crash"
      writeFile(crash, "Error: unhandled exception: boom [ValueError]\n")
      writeFile(folder / "viewSEG-20990101-000000-9.log", "a later name\n")
      var frames = 0
      var failed = 0
      var early = RunOptions(persist: true, logDir: some(folder),
        configDir: some(tmp / "crash-told-config"),
        indexCacheDir: some(tmp / "crash-told-index"),
        userThemeDir: some(tmp / "no-user-themes"))
      early.onFrame = proc (f: FrameInfo) = inc frames
      early.onFailure = proc (f: StartupFailure) = inc failed
      let hidden = run(early.simulating({ssProject}))
      doAssert hidden == 1 and failed == 1 and frames == 0, "project failure drew a frame"
      doAssert fileExists(crash), "project failure removed the crash file"
      doAssert not fileExists(crash.changeFileExt(".seen.crash")),
        "project failure marked the crash seen"
      var body = false
      var held = false
      proc look(f: FrameInfo) =
        if f.markNames("messages").len > 0: body = true
        for e in f.core.log:
          if "earlier run" in e.text and crash in e.text: held = true
        if (body and held) or f.index >= 5: f.stop()
      let shown = run(RunOptions(persist: true, maxFrames: 8, logDir: some(folder),
        configDir: some(tmp / "crash-told-config2"),
        indexCacheDir: some(tmp / "crash-told-index2"),
        userThemeDir: some(tmp / "no-user-themes"), onFrame: look))
      doAssert shown == 0 and body and held, "Messages did not draw the warning"
      doAssert fileExists(crash.changeFileExt(".seen.crash")), "warning not marked seen"
      doAssert not fileExists(crash), "crash file kept after it was drawn"
      var again = false
      proc lookAgain(f: FrameInfo) =
        if f.markNames("messages").len > 0:
          for e in f.core.log:
            if "earlier run" in e.text or "without a message" in e.text: again = true
        if f.index >= 2: f.stop()
      let quiet = run(RunOptions(persist: true, maxFrames: 4, logDir: some(folder),
        configDir: some(tmp / "crash-told-config3"),
        indexCacheDir: some(tmp / "crash-told-index3"),
        userThemeDir: some(tmp / "no-user-themes"), onFrame: lookAgain))
      doAssert quiet == 0 and not again, "warning repeated after Messages drew it"
      var leftover = false
      for kind, path in walkDir(folder):
        if kind == pcFile and path.extractFilename.endsWith(".crash") and
            not path.extractFilename.endsWith(".seen.crash"):
          leftover = true
      doAssert not leftover, "this run left a crash file"
      block filteredOut:
        # The user's saved filter hides warnings: the body is drawn, the row is not.
        let hiddenLogs = tmp / "crash-hidden-logs"
        createDir(hiddenLogs)
        let held = hiddenLogs / "viewSEG-20200101-000000-9.crash"
        writeFile(held, "Error: unhandled exception: boom [ValueError]\n")
        let config = tmp / "crash-hidden-config"
        createDir(config)
        var shown = Settings()
        shown.messages.hidden = {sevWarning}
        writeFile(config / SettingsFileName, settingsDocument(shown))
        var body = false
        proc lookHidden(f: FrameInfo) =
          if f.markNames("messages").len > 0: body = true
          if f.index >= 4: f.stop()
        let code = run(RunOptions(persist: true, maxFrames: 6, logDir: some(hiddenLogs),
          configDir: some(config), indexCacheDir: some(tmp / "crash-hidden-index"),
          userThemeDir: some(tmp / "no-user-themes"), onFrame: lookHidden))
        doAssert code == 0 and body, "Messages was not drawn"
        doAssert fileExists(held), "a warning the filter hid was marked seen"
        doAssert not fileExists(held.changeFileExt(".seen.crash")), "hidden warning renamed"
      echo "tstartup: a crash is told when Messages draws it, and not before"

    block realFailure:
      # Last: SDL keeps its own copy of the environment once it has read it.
      putEnv("SDL_VIDEO_DRIVER", "no-such-driver")
      var failures: seq[StartupFailure]
      let code = start({}, failures)
      doAssert code == 1 and failures.len == 1, $code
      doAssert failures[0].step == ssVideo
      doAssert failures[0].reason.len > 0, "SDL gave a reason"
      echo "tstartup: unknown video driver: ", failures[0].reason
  finally:
    removeDir(tmp)

when isMainModule:
  main()
