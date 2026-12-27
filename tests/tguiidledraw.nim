## Runs alone: counts idle frames over two seconds.
## Each stimulus enters a separate idle wait after one empty slice. No
## further slice may precede its first visible response. The shortcut and
## the remote command take effect after rendering, so the next draw shows
## them. A held job makes the progress bar observable even on a slow frame.
##
## Ignoring the wake check slept past the worker note. Counting frames during
## platform window creation failed with 74 frames in the detached case.
## Removing the swap update left the detached interval at 1. Treating hidden
## outside windows as shown left it at 0. Suspending drawing with outside
## windows still shown slept past the worker note with the main window hidden.
## Removing the GL context restore left a frame hook in an outside context.
## Serving agents as awake while the main window was hidden gave them a blank
## picture ("a picture of the hidden main window"). Without the loop's refresh
## wait, "drew past the screen's rate: 141 frames", with 61 in its place.
##
## Not covered: the refresh wait of the frames drawn while the quit saves. The
## disk wait asks for one about every 16 ms, so 60 Hz looks the same without it.

import std/[assertions, json, monotimes, options, os, strutils, times]
import imguin/[cimgui, glad/gl]
import sdl3_nim
import viewSEG/core/[geometry, inbox, jobs, log]
import viewSEG/core/state {.all.}
import viewSEG/remote/control
import viewSEG/ui/imgui/[app, shell, siminput]
import viewSEG/ui/imgui/framepace {.all.}
import utils/[fixtures, waiting]
when not defined(windows):
  import utils/agentclient

var finish: Gate

when defined(linux):
  var createViewport: typeof(igGetPlatformIO_Nil().Platform_CreateWindow)

  proc createWithMainInterval(vp: ptr ImGuiViewport) {.cdecl.} =
    # EGL reports the last set interval, including the new viewport's zero.
    # Retain the main interval here so the query observes its context's value.
    let (window, context) = (SDL_GL_GetCurrentWindow(), SDL_GL_GetCurrentContext())
    var interval: cint
    doAssert SDL_GL_GetSwapInterval(addr interval)
    createViewport(vp)
    doAssert SDL_GL_MakeCurrent(window, context)
    doAssert SDL_GL_SetSwapInterval(interval)

proc pacingJob(ctx: JobContext) {.gcsafe.} =
  discard ctx.progress(1, 2)
  finish.waitAt(ctx)

proc blocks(text: string): seq[string] =
  var cur = ""
  for line in text.splitLines:
    if line.startsWith("[") and cur.len > 0:
      result.add cur
      cur = ""
    if line.len > 0: cur.add line & "\n"
  if cur.len > 0: result.add cur

proc rearranged(text: string; floating: openArray[(string, Rect)]): string =
  for b in text.blocks:
    var kept = true
    for (id, _) in floating:
      if b.startsWith("[Window][" & id & "]"): kept = false
    if kept: result.add b & "\n"
  for (id, r) in floating:
    result.add "[Window][" & id & "]\nPos=" & $int(r.pos.x) & "," & $int(r.pos.y) &
      "\nSize=" & $int(r.size.x) & "," & $int(r.size.y) & "\nCollapsed=0\n\n"

const Detached = ["files", "map", "jobs", "Messages"]

proc detach(f: FrameInfo) =
  let x = f.mainWindowRect.size.x + 25
  var floating: seq[(string, Rect)] = @[]
  for i, id in Detached:
    floating.add (id, Rect(pos: vec2(x, 12'f32 + 231 * i.float32), size: vec2(290, 212)))
  f.arrangeWindows(rearranged(f.layoutText(), floating))

proc lineShown(f: FrameInfo; text: string): bool =
  for name in f.markNames("messages.line "):
    if text in name: return true
  result = false

type Step = enum
  sMain, sApart, sHideApart, sShowApart, sNote, sAfterNote, sShot, sJob, sEnd, sTray, sDialog,
  sSystem, sWatch, sCommand, sNord, sKey, sList, sOff, sBack, sDone

proc toolCall(name: string; arguments: JsonNode): string =
  $ %*{"jsonrpc": "2.0", "id": 2, "method": "tools/call",
    "params": {"name": name, "arguments": arguments}} & "\n"

proc checkInterval(expected: cint; where: string) =
  var interval: cint
  doAssert SDL_GL_GetSwapInterval(addr interval), $SDL_GetError()
  doAssert interval == expected, where & " swap interval was " & $interval

proc outsideWindow(id: string): ptr SDL_Window =
  let vp = cast[ptr ImGuiViewport](igFindWindowByName(("###" & id).cstring).Viewport)
  SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))

proc main*() =
  when defined(linux):
    # Xvfb's GLX has no swap control. EGL reports the interval SDL sets.
    doAssert SDL_SetHint(SDL_HINT_VIDEO_FORCE_EGL, "1")
    defer: discard SDL_ResetHint(SDL_HINT_VIDEO_FORCE_EGL)
  withFixtures fx:
    let folder = fx.dir / "records"
    createDir(folder)
    copyFile(fx.surveySegy(), folder / "one.sgy")
    let fresh = fx.twoSetSegd()
    let socket = fx.socketPath("s")
    var
      step = sMain
      since = getMonoTime()
      firstIdle = none(MonoTime)
      probes, frames, dialogs: int
      injected = false
      job: JobId
      light: bool
      mainLayout: string
      mainWindow: ptr SDL_Window
      mainContext: SDL_GLContext
      renderOutside: typeof(igGetPlatformIO_Nil().Renderer_RenderWindow) = nil
    finish.close()
    defer: finish.open()

    when not defined(windows):
      var client = AgentClient(fd: -1)
      defer: client.close()

    proc advance() =
      step = succ(step)
      since = getMonoTime()
      injected = false
      firstIdle = none(MonoTime)
      frames = 0

    proc idle(core: var AppState; agent: AgentControl; window: ptr SDL_Window) =
      inc probes
      doAssert not injected, "slept past " & $step
      doAssert step notin {sAfterNote, sEnd, sList, sNord, sOff}, "wait before " & $step
      if probes != 2 or step in {sMain, sApart}: return
      injected = true
      case step
      of sNote: core.mailbox.post(inbox.Msg(job: NoJob, kind: mkLog, entry: LogEntry(time: getTime(),
        severity: sevInfo, source: "note", text: "idle worker note")))
      of sShot:
        when not defined(windows):
          doAssert agent.running, "no listener at " & socket
          client = connectAgent(socket)
          doAssert client.fd >= 0 and client.initialize() != nil
          doAssert client.sendRaw(toolCall("screenshot", %*{"window": "window"})) and
            waitUntil(agent.callsWaiting)
      of sJob:
        job = core.jobs.submit(JobSpec(title: "Idle progress", lane: jlBackground), pacingJob)
        doAssert waitUntil(core.jobs.info(job).get.progress.done == 1), "no job progress"
      of sTray: postShellEvent ShellEvent(kind: seTray, action: taOpenFile)
      of sDialog:
        postShellEvent ShellEvent(kind: seDialogFailed, dialog: dkOpenFile, error: "idle answer")
      of sSystem:
        postShellEvent ShellEvent(kind: seThemeChanged, theme: (if light: stDark else: stLight))
      of sWatch:
        copyFile(fresh, folder / "new.sgd")
        doAssert waitUntil(core.mailWaiting), "watch did not post"
      of sCommand:
        when not defined(windows):
          doAssert client.sendRaw(toolCall("command", %*{"kind": "theme", "theme": "nord"})) and
            waitUntil(agent.callsWaiting)
      of sKey:
        var sim: SimInput
        sim.pressKey(window, skF1, true)
        sim.pressKey(window, skF1, false)
        sim.deliverInput()
      else: doAssert false, $step

    proc onFrame(f: FrameInfo) =
      let now = getMonoTime()
      doAssert now - since < Patience, "no response for " & $step
      if f.index == 0:
        (mainWindow, mainContext) = (SDL_GL_GetCurrentWindow(), SDL_GL_GetCurrentContext())
      doAssert SDL_GL_GetCurrentWindow() == mainWindow and
        SDL_GL_GetCurrentContext() == mainContext, "frame hook lost the main GL context"
      let waited = probes >= 2
      probes = 0
      case step
      of sMain, sApart:
        if step == sMain and f.index == 0:
          checkInterval(1, "first frame")
          doAssert SDL_GL_SetSwapInterval(0)
        elif step == sMain and f.index == 1:
          checkInterval(0, "unchanged viewport set")
          doAssert SDL_GL_SetSwapInterval(1)
        if step == sApart and firstIdle.isNone:
          for id in Detached:
            let place = f.windowPlace(id)
            if not place.apart or not place.inSight: return
          # The platform creates and shows the windows after the hook.
          inc frames
          if frames <= 3: return
        if waited and firstIdle.isNone:
          firstIdle = some(now)
          frames = 0
        elif firstIdle.isSome:
          inc frames
          if now - firstIdle.get >= initDuration(seconds = 2):
            doAssert frames in 1..18, $step & " idle frames " & $frames
            if step == sMain:
              checkInterval(1, "main window alone")
              mainLayout = f.layoutText()
              when defined(linux):
                let platform = igGetPlatformIO_Nil()
                createViewport = platform.Platform_CreateWindow
                platform.Platform_CreateWindow = createWithMainInterval
              f.detach()
            else:
              for id in Detached:
                let place = f.windowPlace(id)
                doAssert place.apart and place.inSight, id & " not detached"
              checkInterval(0, "detached windows")
              for id in Detached:
                doAssert SDL_HideWindow(outsideWindow(id))
            advance()
      of sHideApart:
        checkInterval(1, "hidden outside windows")
        for id in Detached:
          doAssert SDL_ShowWindow(outsideWindow(id))
        advance()
      of sShowApart:
        checkInterval(0, "shown outside windows")
        for id in Detached:
          doAssert SDL_SetWindowParent(outsideWindow(id), nil)
        doAssert SDL_HideWindow(SDL_GL_GetCurrentWindow())
        advance()
      of sAfterNote:
        doAssert f.lineShown("idle worker note")
        advance()
      of sShot:
        when defined(windows):
          let answered = true # no local socket server
        else:
          let answered = injected
          if answered:
            let answer = client.readLine()
            doAssert "the window is minimized" in answer,
              "a picture of the hidden main window: " & answer[0..<min(answer.len, 200)]
        if answered:
          doAssert SDL_ShowWindow(SDL_GL_GetCurrentWindow())
          advance()
      of sJob:
        if injected:
          doAssert f.core.jobs.info(job).get.progress.done == 1
          doAssert f.markOf("status.progress").size.x > 0, "progress missing on first draw"
          finish.open()
          doAssert waitUntil(f.core.jobs.info(job).get.state == jsDone)
          advance()
      of sEnd:
        doAssert f.markOf("status.progress").size.x == 0, "finished job still drawn"
        advance()
      of sNord:
        doAssert f.theme.name == "Nord", "first draw after command used " & f.theme.name
        advance()
      of sList:
        doAssert f.markOf("shortcuts").size.x > 0, "first draw after F1 missed shortcuts"
        f.apply Command(kind: ckIdleDraw, idleDraw: false)
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
        # A software renderer on a busy machine paints fewer frames than the screen
        # shows, limit or no limit: leave the pixels out for sOff.
        glEnable(GL_RASTERIZER_DISCARD) # the main window's context
        swap(renderOutside, igGetPlatformIO_Nil().Renderer_RenderWindow)
        advance()
      of sOff:
        inc frames
        let took = now - since
        if frames >= 3 and took >= initDuration(seconds = 1):
          # Half as many again as the fastest shown screen: a loaded machine only draws fewer.
          var fastest = knownRefresh(displayHz(mainWindow))
          for id in Detached:
            let w = outsideWindow(id)
            if (SDL_GetWindowFlags(w) and SDL_WINDOW_HIDDEN) == 0:
              fastest = max(fastest, knownRefresh(displayHz(w)))
          let most = 1.5 * fastest * took.inMilliseconds.float32 / 1000
          echo "tguiidledraw: detached and never idle, ", frames, " frames in ", took, ", at most ",
            most
          doAssert frames.float32 <= most, "drew past the screen's rate: " & $frames &
            " frames in " & $took & ", at most " & $most
          doAssert not f.core.settings.idleDraw
          checkInterval(0, "detached windows with idle drawing off")
          glDisable(GL_RASTERIZER_DISCARD)
          swap(renderOutside, igGetPlatformIO_Nil().Renderer_RenderWindow)
          f.arrangeWindows(mainLayout)
          advance()
      of sBack:
        for id in Detached:
          if f.windowPlace(id).apart: return
        inc frames
        if frames >= 2:
          checkInterval(1, "main window after redocking")
          advance()
          f.stop()
      else:
        if injected:
          case step
          of sNote: doAssert f.lineShown("idle worker note"), "note missing on first draw"
          of sTray: doAssert dialogs == 1, "tray did not ask for a file"
          of sDialog:
            doAssert f.lineShown("idle answer"), "dialog missing on first draw"
            light = f.theme.mode == tmLight
          of sSystem: doAssert (f.theme.mode == tmLight) != light, "system theme missed"
          of sWatch: doAssert f.markOf("files.mark new.sgd").size.x > 0, "new file missing"
          of sCommand: doAssert f.core.settings.theme == "nord", "command not applied"
          of sKey: discard # the menu action runs after this frame
          else: doAssert false, $step
          advance()
          when defined(windows):
            if step == sCommand: step = sKey # no local socket server

    onIdleProbe = idle
    defer: onIdleProbe = nil
    var opts = RunOptions(openPaths: @[folder], windowSize: (1200, 900), onFrame: onFrame,
      keepPace: true, agentSocket: socket, indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "themes"))
    when not defined(windows):
      opts.agent = true
      opts.agentLevel = some(alChange)
    opts.dialogs = proc (kind: DialogKind; location: string): seq[string] =
      doAssert kind == dkOpenFile
      inc dialogs
      result = @[]
    doAssert run(opts) == 0
    doAssert step == sDone, "stopped at " & $step

when isMainModule:
  main()
