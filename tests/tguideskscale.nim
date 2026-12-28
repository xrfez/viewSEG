## A private compositor supplies desktop scale to the X11 GUI.
## Without desktop scale updates, "status bar scale stayed at 100 %, expected 200 %".
## Requiring a logical size from a late hotplug also loses the startup scale.
## The compositor is as strict as libwayland-server: with a gap in the object numbers it
## refuses the start, "status bar scale stayed at 100 %, expected 200 %". The same when the
## socket is closed after the start's 100 ms: the runs that answer after 130 ms and 2 s.
## Without the native resize, the main window keeps its original pixels at 200 %.
## Without the pre-change sample a desktop resize is scaled a second time. Without the
## viewport DPI handoff ImGui shrinks an FFT the desktop moved. Dropping the original
## rectangle lets fitting change an FFT's place after the scale goes back to 100 %.
## A panel first floated during settling needs a native snapshot at the old scale.
## The Xvfb run also catches an unfitted FFT, a resize with a held button, and a stranded Map.

import std/assertions
when defined(linux):
  import std/[atomics, importutils, monotimes, net, options, os, osproc, posix, strutils, times]
  import imguin/cimgui
  import sdl3_nim
  import viewSEG/core/[geometry, screens, state]
  import viewSEG/ui/imgui/[app, startup]
  import viewSEG/ui/imgui/dpi {.all.}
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

  proc outsideWindow(f: FrameInfo; id: string): ptr SDL_Window =
    doAssert f.windowPlace(id).apart, id & " is inside the main window"
    let win = igFindWindowByName(("###" & id).cstring)
    doAssert win != nil
    result = windowFor(addr win.Viewport.internal_ImGuiViewport)
    doAssert result != nil, id & " has no SDL window"

  proc pixels(window: ptr SDL_Window): Rect =
    var x, y, w, h: cint
    doAssert SDL_GetWindowPosition(window, addr x, addr y)
    doAssert SDL_GetWindowSize(window, addr w, addr h)
    result = rect(x.int, y.int, w.int, h.int)

  type XDisplay = ptr object

  proc XTestFakeButtonEvent(display: XDisplay; button: cuint; down: cint;
      delay: culong): cint {.cdecl, importc, dynlib: "libXtst.so.6".}

  proc holdButton(window: ptr SDL_Window; down: bool) =
    let display = SDL_GetPointerProperty(SDL_GetWindowProperties(window),
      SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nil)
    doAssert display != nil
    doAssert XTestFakeButtonEvent(cast[XDisplay](display), 1, cint(down), 0) != 0

  proc clickMenu(f: FrameInfo; label: string) =
    let item = f.markOf(label)
    doAssert item.size.x > 0, label & " is not visible"
    let at = vec2(item.pos.x + item.size.x / 2, item.pos.y + item.size.y / 2)
    f.moveMouse(at)
    f.pressMouse(at, true)
    f.pressMouse(at, false)

  proc floatPanels(ids: openArray[string]; place: Rect) =
    let group = igDockBuilderAddNode(0, 0)
    igDockBuilderSetNodePos(group, ImVec2_c(x: place.pos.x, y: place.pos.y))
    igDockBuilderSetNodeSize(group, ImVec2_c(x: place.size.x, y: place.size.y))
    for id in ids:
      igDockBuilderDockWindow(id.cstring, group)
    igDockBuilderFinish(group)

  proc moveOutside(win: ptr ImGuiWindow; x, y: float32) =
    doAssert win != nil, "the window to detach is absent"
    igSetWindowPos_WindowPtr(win, ImVec2_c(x: x, y: y), ImGui_Cond_Always.cint)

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

  proc checkResizeRule() =
    privateAccess(ScaleResize)
    type Example = object
      fromScale, toScale: float32
      before, expected: Rect
    let corner = vec2(-2560, 120)
    let base = rect(-2460, 220, 1000, 600)
    let twice = rect(-2360, 320, 2000, 1200)
    let fractional = rect(-2400, 280, 1600, 960)
    for example in [Example(fromScale: 1, toScale: 2, before: base, expected: twice),
        Example(fromScale: 2, toScale: 1, before: twice, expected: base),
        Example(fromScale: 1, toScale: 1.6, before: base, expected: fractional),
        Example(fromScale: 1.6, toScale: 1, before: fractional, expected: base),
        Example(fromScale: 1, toScale: 2, before: rect(-2460, 220, 720, 600),
          expected: rect(-2360, 320, 1440, 1200))]:
      let plan = resizeForScale(example.fromScale, example.toScale, corner,
        example.before, example.before, 0, false)
      doAssert plan.action == ResizeAction.Resize and plan.pixels == example.expected,
        "wrong pixels around the corner"
    let tiled = rect(-2550, 130, 2512, 1392)
    let moved = rect(-2461, 220, 1000, 600)
    for current in [tiled, moved]:
      doAssert resizeForScale(1, 2, corner, base, current, 0, false).action == ResizeAction.Keep,
        "desktop geometry was scaled again"
    for flags in [SDL_WINDOW_MAXIMIZED, SDL_WINDOW_FULLSCREEN]:
      doAssert resizeForScale(1, 2, corner, base, base, flags, false).action == ResizeAction.Keep,
        "a maximized or fullscreen window was asked to resize"
    for flags in [SDL_WINDOW_MINIMIZED, SDL_WINDOW_HIDDEN]:
      doAssert resizeForScale(1, 2, corner, base, base, flags, false).action == ResizeAction.Wait,
        "a minimized or hidden window was asked to resize"
    doAssert resizeForScale(1, 2, corner, base, base, 0, true).action == ResizeAction.Wait,
      "a window was asked to resize with a button held"
    doAssert resizeForScale(2, 2, corner, twice, twice, 0, false).action == ResizeAction.Keep,
      "the same accepted scale asked a second time"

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

      let steps = if live: @[200, 100, 200, 100, 160, 100, 160, 100, 200, 100] else: @[]
      let mainPixels = [rect(80, 80, 1600, 960), rect(40, 40, 800, 480),
        rect(40, 40, 900, 500), rect(35, 30, 500, 300), rect(56, 48, 800, 480),
        rect(35, 30, 500, 300), rect(56, 48, 800, 480), rect(35, 30, 500, 300),
        rect(70, 60, 1000, 600), rect(35, 30, 500, 300)]
      let lateMain = rect(70, 60, 1000, 600)
      var
        at = -1
        detached = false
        checked = false
        restored = false
        released = false
        resizedLate = false
        since = getMonoTime()
        initialSize: Vec2
        panelPixels, groupPixels, aboutPixels, messagesPixels: Rect
        needed = initial
        settled = 0
        error: string

      proc onFrame(f: FrameInfo) =
        let percent = int(f.scale * 100 + 0.5)
        if live:
          case f.index
          of 8:
            let map = igFindWindowByName("###map")
            doAssert map != nil and map.Active, "Map is absent from the layout"
            igDockContextProcessUndockWindow(igGetCurrentContext(), map, true)
            map.moveOutside(1060, 140)
            igSetWindowSize_WindowPtr(map, ImVec2_c(x: 360, y: 240), ImGui_Cond_Always.cint)
            floatPanels(["###files", "###records"], rect(970, 510, 400, 220))
          of 12:
            let files = igFindWindowByName("###files")
            doAssert files != nil and files.DockIsActive, "Files are absent from the dock group"
            files.RootWindowDockTree.moveOutside(970, 510)
          of 14: f.clickMenu("menu.Help")
          of 20: f.clickMenu("menu.About viewSEG")
          of 32: doAssert f.moveFloatingWindow("About viewSEG", 940, 100), "could not detach About"
          else: discard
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
        elif percent != needed and at == 6 and messagesPixels.size.x == 0:
          let messages = igFindWindowByName("###Messages")
          if f.windowPlace("Messages").apart:
            let vp = addr messages.Viewport.internal_ImGuiViewport
            if vp.PlatformHandle != nil: messagesPixels = windowFor(vp).pixels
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
              let height = if live: 480 else: min(680 * initial div 100, 972)
              doAssert SDL_SetWindowSize(windowFor(igGetMainViewport()),
                min(800 * initial div 100, 1728).cint, height.cint)
              f.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
              detached = true
          elif not fft.apart and at == -1:
            initialSize = if live: vec2(720, 600)
                          else: vec2(float32(52 * initial div 10), float32(48 * initial div 10))
            let win = igFindWindowByName("###fft-1")
            igSetWindowSize_WindowPtr(win, ImVec2_c(x: initialSize.x, y: initialSize.y),
              ImGui_Cond_Always.cint)
            doAssert f.moveFloatingWindow("FFT", 860, 60), "could not detach FFT"
          elif fft.apart and (not live or at >= 0 or peer.load() >= 0):
            # The compositor hands its socket over before the first change is sent.
            inc settled
            let awaitingRelease = at == 4 and released and SDL_GetGlobalMouseState(nil, nil) != 0
            if awaitingRelease: settled = 0
            elif settled >= 4 and (not live or f.index > 40):
              let main = windowFor(igGetMainViewport())
              let ratio = needed.float32 / initial.float32
              let size = vec2(initialSize.x * ratio, initialSize.y * ratio)
              let place = Rect(pos: vec2(860 * ratio, 60 * ratio), size: size)
              if live:
                let expected = if at == steps.high or at == steps.len: rect(410, 0, 1440, 1080)
                               elif at == 4 and not released: rect(860, 60, 720, 600)
                               else: place.fitOnto(f.screens[0])
                doAssert fft.rect == expected,
                  "FFT at step " & $at & " has pixels " & $fft.rect & ", expected " & $expected
                if at < 0:
                  panelPixels = f.outsideWindow("map").pixels
                  groupPixels = f.outsideWindow("files").pixels
                  aboutPixels = f.outsideWindow("about").pixels
                elif at == 0 or (at == 1 and restored):
                  doAssert f.outsideWindow("files") == f.outsideWindow("records"),
                    "the scale change split the floating dock group"
                  let screen = f.screens[0]
                  for (id, original) in [("map", panelPixels), ("files", groupPixels)]:
                    let wanted = Rect(pos: vec2(original.pos.x * ratio, original.pos.y * ratio),
                      size: vec2(original.size.x * ratio, original.size.y * ratio)).fitOnto(screen)
                    doAssert f.outsideWindow(id).pixels == wanted,
                      id & " did not get its pixels at step " & $at
                  let expectedAbout = Rect(pos: vec2(aboutPixels.pos.x * ratio,
                    aboutPixels.pos.y * ratio), size: vec2(aboutPixels.size.x * ratio,
                    aboutPixels.size.y * ratio)).fitOnto(screen)
                  let actual = f.outsideWindow("about").pixels
                  doAssert actual.pos == expectedAbout.pos,
                    "the detached About box at step " & $at & " has pixels " & $actual &
                    ", expected position " & $expectedAbout.pos
                elif at in [6, 7]:
                  doAssert messagesPixels.size.x > 0, "Messages did not detach while settling"
                  let wanted = scaledPixels(messagesPixels, vec2(0, 0), ratio, ratio)
                    .fitOnto(f.screens[0])
                  let actual = f.outsideWindow("Messages").pixels
                  doAssert actual == wanted,
                    "Messages did not get its pixels after detaching while the scale settled: " &
                    $actual & ", expected " & $wanted
              else:
                doAssert fft.rect.size == size,
                  "FFT at " & $needed & " % has size " & $fft.rect.size & ", expected " & $size
              if live and at in 0..steps.high:
                let expected = if (at == 1 and not restored) or (at == 4 and not released):
                    mainPixels[at - 1]
                  elif at == 2 and resizedLate:
                    lateMain
                  else:
                    mainPixels[at]
                doAssert f.mainWindowRect() == expected,
                  "main window at step " & $at & " has pixels " & $f.mainWindowRect() &
                  ", expected " & $expected
              if live and at == 1 and not restored:
                doAssert f.mainWindowHidden(), "main window was shown before the scale changed"
                doAssert SDL_ShowWindow(main)
                restored = true
                settled = 0
              elif live and at == 2 and not resizedLate:
                doAssert SDL_SetWindowSize(main, cint(lateMain.size.x), cint(lateMain.size.y))
                f.moveMainWindow(int(lateMain.pos.x), int(lateMain.pos.y))
                doAssert SDL_SetWindowPosition(f.outsideWindow("map"), 2100, 100)
                resizedLate = true
                settled = 0
              elif live and at == 4 and not released:
                doAssert SDL_GetGlobalMouseState(nil, nil) != 0, "Xvfb missed the held button"
                main.holdButton(false)
                released = true
                settled = 0
              elif at == steps.len:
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
                if live and at == 2:
                  doAssert f.outsideWindow("map").pixels.reachable(f.screens),
                    "the off-screen check left Map stranded after the scale changed"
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
                    doAssert SDL_HideWindow(main)
                  elif at == 2:
                    doAssert SDL_SetWindowSize(main, 900, 500)
                  elif at == 4:
                    doAssert SDL_WarpMouseGlobal(20, 1060)
                    main.holdButton(true)
                  elif at == 6:
                    let messages = igFindWindowByName("###Messages")
                    doAssert messages != nil and messages.Active, "Messages is absent from the layout"
                    igDockContextProcessUndockWindow(igGetCurrentContext(), messages, true)
                    messages.moveOutside(1170, 210)
                    igSetWindowSize_WindowPtr(messages, ImVec2_c(x: 300, y: 160),
                      ImGui_Cond_Always.cint)
                  elif at == steps.high:
                    let win = igFindWindowByName("###fft-1")
                    let fftWindow = windowFor(addr win.Viewport.internal_ImGuiViewport)
                    doAssert SDL_SetWindowPosition(fftWindow, 410, 0)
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
    checkResizeRule()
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
