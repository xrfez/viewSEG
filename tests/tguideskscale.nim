## A private compositor supplies desktop scale to the X11 GUI.
## Without desktop scale updates, "status bar scale stayed at 100 %, expected 200 %".
## Requiring a logical size from a late hotplug also loses the startup scale.
## The compositor is as strict as libwayland-server: with a gap in the object numbers it
## refuses the start, "status bar scale stayed at 100 %, expected 200 %". The same when the
## socket is closed after the start's 100 ms: the runs that answer after 130 ms and 2 s.

import std/assertions
when defined(linux):
  import std/[atomics, monotimes, net, options, os, osproc, posix, strutils, times]
  import imguin/cimgui
  import sdl3_nim
  import viewSEG/core/[geometry, state]
  import viewSEG/ui/imgui/[app, dpi, startup]
  import utils/[fixtures, waylandwire]

  type Desk = object
    listener: SocketHandle
    initial, lateMs: int
    lateOutput: bool
  var peer, output: Atomic[int]
  var connected: Atomic[bool]
  var scaledStarts = 0 # starts whose first frame already had the desktop's scale

  proc windowFor(vp: ptr ImGuiViewport): ptr SDL_Window =
    SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))

  proc change(id: uint32; percent: int): string =
    event(id, 1, words((1920 * 100 div percent).uint32, (1080 * 100 div percent).uint32)) &
      event(id, 2)

  proc compositor(desk: Desk) {.thread.} =
    var ready = TPollfd(fd: desk.listener.cint, events: POLLIN)
    if poll(addr ready, 1, 2000) == 1:
      let fd = posix.accept(desk.listener, nil, nil)
      if fd != SocketHandle(-1):
        connected.store(true)
        let client = newSocket(fd, net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP, buffered = false)
        var strict = initStrictCompositor()
        var outputId, logicalId: uint32
        var handedOff = false
        defer:
          if not handedOff:
            client.close()
        try:
          sleep(desk.lateMs)
          while true:
            # The program can be busy starting up between two answers.
            let header = client.recv(8, 10_000)
            if header.len != 8: break
            let size = (header.word(4) shr 16).int
            doAssert size in 8..256, "invalid client request length"
            let body = client.recv(size - 8, 10_000)
            doAssert body.len == size - 8, "short client request"
            let refusal = strict.refusal(header & body)
            if refusal.len > 0:
              client.send(event(1, 0, words(header.word(0), 1) & wireString(refusal)))
              break
            case header.word(0)
            of 1:
              if (header.word(4) and 0xffff) == 1:
                client.send(strict.offer(10, "wl_output", 4) &
                  strict.offer(11, "zxdg_output_manager_v1", 3))
              else:
                let late = if desk.lateOutput and logicalId != 0: strict.offer(12, "wl_output", 4)
                           else: ""
                client.send(late & event(body.word(0), 0, words(0)) & event(1, 1, body))
                if logicalId != 0:
                  output.store(logicalId.int)
                  handedOff = true
                  peer.store(fd.int)
                  break
            of 2:
              if body.word(0) == 10:
                outputId = body.word(body.len - 4)
                let geometry = words(cast[uint32](-1038'i32), cast[uint32](-1440'i32), 0, 0, 0) &
                  wireString("virtual") & wireString("screen") & words(0)
                client.send(event(outputId, 0, geometry) &
                  event(outputId, 1, words(1, 1920, 1080, 60000)) &
                  event(outputId, 4, wireString("screen")) & event(outputId, 2))
            else:
              # Binding the manager at v2 keeps xdg_output.done available.
              doAssert body.word(4) == outputId
              logicalId = body.word(0)
              client.send(event(logicalId, 3, wireString("screen")) &
                change(logicalId, desk.initial))
        except CatchableError as err:
          echo err.msg

  proc sayScale(percent: int) =
    let wire = change(output.load().uint32, percent)
    doAssert posix.send(SocketHandle(peer.load()), cstring(wire), wire.len, MSG_NOSIGNAL) ==
      wire.len, "could not send desktop scale"

  proc closePeer() =
    let fd = peer.exchange(-1)
    if fd >= 0: discard posix.close(SocketHandle(fd))

  proc desktopRun(initial: int; live: bool; outputScale = 0; lateOutput = false;
      lateMs = 0) =
    withFixtures fx:
      let path = fx.socketPath("wayland")
      putEnv("WAYLAND_DISPLAY", path)
      defer: delEnv("WAYLAND_DISPLAY")
      let listener = newSocket(net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP)
      defer: listener.close()
      listener.bindUnix(path)
      listener.listen()
      connected.store(false)
      peer.store(-1)
      var server: Thread[Desk]
      createThread(server, compositor, Desk(listener: listener.getFd(),
        initial: if outputScale > 0: outputScale else: initial, lateMs: lateMs,
        lateOutput: lateOutput))
      defer:
        joinThread(server)
        closePeer()

      let steps = if live: @[200, 100, 200, 100, 160, 100, 200] else: @[]
      var
        at = -1
        detached = false
        checked = false
        since = getMonoTime()
        initialSize: Vec2
        needed = initial
        settled = 0
        error: string

      proc onFrame(f: FrameInfo) =
        let percent = int(f.scale * 100 + 0.5)
        if f.index == 0:
          # An answer that misses the start's 100 ms leaves SDL's scale in the first frame.
          let sdl = SDL_GetDisplayContentScale(SDL_GetPrimaryDisplay())
          let sdlPercent = int(sdl * 100 + 0.5)
          doAssert percent in [initial, sdlPercent],
            "first status bar scale was " & $percent & " %"
          if percent != sdlPercent: inc scaledStarts
          let monitors = igGetPlatformIO_Nil().Monitors
          doAssert monitors.Size == 1 and monitors.Data[].DpiScale == f.scale,
            "the ImGui monitor had the wrong scale before detaching a window"
          var w, h: cint
          doAssert SDL_GetWindowSize(windowFor(igGetMainViewport()), addr w, addr h)
          doAssert w == min(800 * percent div 100, 1728) and h == min(680 * percent div 100, 972),
            "the first main window used the wrong scale"
          if existsEnv("SDL_VIDEO_X11_SCALING_FACTOR"):
            doAssert not connected.load(), "the SDL scale override still opened Wayland"
          f.moveMainWindow(40, 40)
          since = getMonoTime()
        let elapsed = (getMonoTime() - since).inMilliseconds
        let patience = if at < 0: lateMs else: 0
        if percent != needed and elapsed > 1600 + patience:
          error = "status bar scale stayed at " & $percent & " %, expected " & $needed & " %"
          f.stop()
        elif elapsed > 3000 + patience:
          error = "the FFT did not settle at " & $needed & " %"
          f.stop()
        elif percent == needed:
          doAssert f.markOf("status.theme").size.x > 0, "status bar scale was not drawn"
          doAssert monitorOf(igGetMainViewport()).displayScale == f.scale,
            "physical scales did not follow the desktop scale"
          let message = wrapStartupDialog(repeat("line ", 30), windowFor(igGetMainViewport()))
          let columns = min(1920 * 100 div (24 * needed), 64)
          doAssert message.splitLines()[0].len == ((columns + 1) div 5) * 5 - 1,
            "message box wrapping used the wrong scale"
          let fft = f.windowPlace("fft-1")
          if not fft.shown:
            if f.markOf("plot.data").size.x > 0 and not detached:
              # After a late answer the main window has the size of SDL's scale and can cover
              # the place the FFT is moved to.
              doAssert SDL_SetWindowSize(windowFor(igGetMainViewport()),
                min(800 * initial div 100, 1728).cint, min(680 * initial div 100, 972).cint)
              f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
              detached = true
          elif not fft.apart and at == -1:
            initialSize = vec2(float32(52 * initial div 10), float32(48 * initial div 10))
            let win = igFindWindowByName("###fft-1")
            igSetWindowSize_WindowPtr(win, ImVec2_c(x: initialSize.x, y: initialSize.y),
              ImGui_Cond_Always.cint)
            doAssert f.moveFloatingWindow("FFT", 860, 60), "could not detach FFT"
          elif fft.apart and (not live or at >= 0 or peer.load() >= 0):
            # The compositor hands its socket over before the first change is sent.
            inc settled
            if settled >= 4:
              let ratio = needed.float32 / initial.float32
              let expected = vec2(initialSize.x * ratio, initialSize.y * ratio)
              doAssert fft.rect.size == expected,
                "FFT at " & $needed & " % has size " & $fft.rect.size & ", expected " & $expected
              if at == 1:
                doAssert f.mainWindowHidden(), "main window was shown before the scale changed"
                doAssert SDL_ShowWindow(windowFor(igGetMainViewport()))
              if at == steps.len:
                if not live or elapsed > 450:
                  var ends: seq[string]
                  var changes: int
                  for note in f.messages:
                    if "Desktop scale" in note.text: ends.add note.text
                    if "Display scale: " in note.text: inc changes
                  doAssert ends.len == live.int, "the connection's end was logged as " & $ends
                  if live:
                    doAssert changes == steps.len, "the scale changes were not logged once each"
                  checked = true
                  f.stop()
              else:
                inc at
                settled = 0
                since = getMonoTime()
                if at < steps.len:
                  needed = steps[at]
                  if at == 1:
                    let win = igFindWindowByName("###fft-1")
                    let fftWindow = windowFor(addr win.Viewport.internal_ImGuiViewport)
                    doAssert SDL_SetWindowParent(fftWindow, nil)
                    f.sayMinimized()
                    doAssert SDL_HideWindow(windowFor(igGetMainViewport()))
                  sayScale(needed)
                elif live:
                  closePeer()
        sleep(2)

      let opts = RunOptions(windowSize: (800, 680), openPaths: @[fx.spectrumSegy()],
        configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
        indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
        onFrame: onFrame, maxFrames: 1800 + lateMs)
      doAssert run(opts) == 0, "could not run with the private compositor"
      doAssert error.len == 0, error
      doAssert checked, "desktop scale sequence did not finish"

proc main*() =
  when defined(linux):
    putEnv("SDL_VIDEO_DRIVER", "x11")
    delEnv("SDL_VIDEO_X11_SCALING_FACTOR")
    putEnv("GDK_SCALE", "1")
    desktopRun(200, false, lateOutput = true)
    desktopRun(100, true)
    desktopRun(200, false)
    desktopRun(200, false, lateMs = 130)
    desktopRun(200, false, lateMs = 2000)
    putEnv("GDK_SCALE", "2")
    doAssert SDL_SetEnvironmentVariable(SDL_GetEnvironment(), "GDK_SCALE", "2", true)
    for scale in [100, 150, 160]:
      desktopRun(scale, false)
    # One slow answer is chance; every quick start missing its first frame is not.
    doAssert scaledStarts > 0, "no start took the desktop scale before its first frame"
    let xprop = findExe("xprop")
    if xprop.len > 0:
      let (output, code) = execCmdEx(quoteShell(xprop) &
        " -root -f RESOURCE_MANAGER 8s -set RESOURCE_MANAGER " & quoteShell("Xft.dpi:\t144\n"))
      doAssert code == 0, "could not set Xft.dpi: " & output
      desktopRun(150, false, outputScale = 200)
    putEnv("SDL_VIDEO_X11_SCALING_FACTOR", "1.25")
    doAssert SDL_SetEnvironmentVariable(SDL_GetEnvironment(), "SDL_VIDEO_X11_SCALING_FACTOR",
      "1.25", true)
    desktopRun(125, false, outputScale = 200)

when isMainModule:
  main()
