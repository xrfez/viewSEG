## A private compositor supplies desktop scale to the X11 GUI.
## With an unknown scale taken for SDL's 100 %, a layout saved at 200 % is halved at a slow start.
## Without desktop scale updates, "status bar scale stayed at 100 %, expected 200 %".
## Requiring a logical size from a late hotplug also loses the startup scale.
## The compositor is as strict as libwayland-server: with a gap in the object numbers it
## refuses the start, "status bar scale stayed at 100 %, expected 200 %". The same when the
## socket is closed after the start's 100 ms: the runs that answer after 130 ms and 2 s.
## With a waiting resize kept through a picked size (`pickSize` leaving `desktop.windows`),
## "a picked size resized the windows".
## Without the native resize, the main window keeps its original pixels at 200 %.
## Without the pre-change sample a desktop resize is scaled a second time. Without the
## viewport DPI handoff ImGui shrinks an FFT the desktop moved. Dropping the original
## rectangle lets fitting change an FFT's place after the scale goes back to 100 %.
## A panel first floated during settling needs a native snapshot at the old scale.
## Without fitting inside windows during the scale change, the floating Map detaches.
## Without refitting after the bars rescale, Map keeps its temporary rectangle.
## Refitting a panel the user moved in the meantime undoes that move.
## Replacing the saved pixels with the fitted rectangle changes Map and Seismic on return.
## Keeping the old drag grip lets Map detach. Without fitting during auto-sizing, About detaches.
## The Xvfb run also catches an unfitted FFT, a resize with a held button, and a stranded Map.
##
## Seen to fail in the short runs, each with one thing taken out:
## - the first scale treated as a change: a main window saved at 900 x 500 is 1800 x 1000 after
##   an answer in 300 ms, Files outside it 840 x 720, and Map inside it 760 x 520; never
##   taken: a new main window stays 1280 x 800 at 125 %;
## - a layout's windows converted by SDL's number before the desktop answers: Files is 210 x 180;
##   not converted where the desktop answered in time: Files keeps 420 x 360 at 150 %; while
##   nothing is known, a mark of the saved scale lost, or SDL's 100 % written: "the layout was
##   kept with"; a picked size or Xft.dpi not taken for known: the same;
## - a place compared with a request that was never made: moved to 0,0 it goes to 320,120; a
##   request remembered after the window left it: put back on 0,0 it goes to 100,50;
## - a change that came and went under a held button taken as the new start: 960 x 540;
## - no tolerance of a point: Files stays at 799,299 after 160 %;
## - no steps, no room made for them, or the style's old scale: panels brought in stand on one
##   spot, off the screen, or 40 pixels apart; stacking all windows also moves two that the
##   user had put on one spot.

import std/assertions
when defined(linux):
  import std/[atomics, importutils, math, monotimes, net, options, os, osproc, posix, strtabs,
    strutils, times]
  import imguin/cimgui
  import sdl3_nim
  import viewSEG/core/[geometry, layouts, screens, settings, settingsnif, state]
  import viewSEG/ui/imgui/[app, startup]
  import viewSEG/ui/imgui/dpi {.all.}
  import utils/[fixtures, waylandwire]

  type Desk = object
    listener: SocketHandle
    initial, lateMs: int
    lateOutput, silent: bool
    unanswered: int # the percent shown while `silent`; 0 for 100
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
          if desk.silent:
            discard client.recv(1 shl 16, 30_000) # until the program closes its end
            return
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
    privateAccess(WindowSample)
    privateAccess(Tracked)
    proc standing(place: Rect; corner: Vec2; scale: float32): WindowSample =
      WindowSample(scale: scale, size: tracked(place.size, scale),
        place: tracked(vec2(place.pos.x - corner.x, place.pos.y - corner.y), scale))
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
      doAssert example.before.standing(corner, example.fromScale).pixelsAt(corner,
        example.toScale) == example.expected, "wrong pixels around the corner"

    let origin = vec2(0, 0)
    let before = base.standing(origin, 1)
    proc action(current: Rect; scale: float32 = 2; flags: SDL_WindowFlags = 0;
        held = false): ResizeAction =
      before.resizeAction(current, scale, flags, held)
    doAssert action(base) == ResizeAction.Resize, "a window nobody touched kept its old pixels"
    for current in [rect(-2550, 130, 2512, 1392), rect(-2461, 220, 1000, 600)]:
      doAssert action(current) == ResizeAction.Keep, "desktop geometry was scaled again"
    for flags in [SDL_WINDOW_MAXIMIZED, SDL_WINDOW_FULLSCREEN]:
      doAssert action(base, flags = flags) == ResizeAction.Keep,
        "a maximized or fullscreen window was asked to resize"
    for flags in [SDL_WINDOW_MINIMIZED, SDL_WINDOW_HIDDEN]:
      doAssert action(base, flags = flags) == ResizeAction.Wait,
        "a minimized or hidden window was asked to resize"
    doAssert action(base, held = true) == ResizeAction.Wait,
      "a window was asked to resize with a button held"
    doAssert action(base, scale = 1) == ResizeAction.Keep,
      "the same accepted scale asked a second time"

    # A request can still be on its way, or be answered in whole points, at the next change.
    var asked = base.standing(origin, 1.6)
    asked.place.asked = some(vec2(480, 0))
    asked.size.asked = some(vec2(640, 480))
    for (current, expected) in [(rect(480, 0, 640, 480), ResizeAction.Resize),
        (rect(478, 2, 642, 478), ResizeAction.Resize),
        (Rect(pos: vec2(480, 0), size: base.size), ResizeAction.Resize),
        (rect(477, 0, 640, 480), ResizeAction.Keep), (rect(480, 3, 640, 480), ResizeAction.Keep),
        (rect(480, 0, 643, 480), ResizeAction.Keep), (rect(480, 0, 640, 477), ResizeAction.Keep)]:
      doAssert asked.resizeAction(current, 1, 0, false) == expected,
        "a window asked to 480,0, 640 x 480 at 160 % and seen at " & $current & " did not " &
        $expected

    # Only an untouched size without a known scale takes the first one.
    var early = WindowSample(fromPoints: true)
    doAssert early.awaitsScale(base.size, known = false), "a new window did not wait for a scale"
    doAssert not early.awaitsScale(base.size, known = true), "a known scale was awaited again"
    early = base.standing(origin, 1)
    early.display = 1
    early.fromPoints = true
    doAssert early.awaitsScale(base.size, known = false), "an untouched window did not wait"
    doAssert not early.awaitsScale(vec2(900, 600), known = false),
      "the user's size before the first scale was scaled"

  proc checkCascadeRule() =
    ## The room a screen has left bounds the steps; from its top left corner they go inwards.
    privateAccess(ResizeRequest)
    let work = rect(100, 30, 1920, 1050)
    type Example = object
      size, spot: Vec2
      expected: seq[Vec2]
    for example in [
        Example(size: vec2(600, 400), spot: vec2(100, 30),
          expected: @[vec2(100, 30), vec2(150, 80), vec2(200, 130)]),
        Example(size: vec2(1900, 400), spot: vec2(120, 680),
          expected: @[vec2(100, 580), vec2(100, 630), vec2(120, 680)]),
        Example(size: vec2(1920, 1050), spot: vec2(100, 30),
          expected: @[vec2(100, 30), vec2(100, 30), vec2(100, 30)])]:
      var stack: seq[ResizeRequest]
      for _ in example.expected:
        stack.add ResizeRequest(work: work, target: Rect(pos: example.spot, size: example.size))
      stack.cascade(50)
      for i, r in stack:
        doAssert r.target == Rect(pos: example.expected[i], size: example.size),
          "window " & $i & " brought onto " & $example.spot & " stands at " & $r.target.pos

    let spot = rect(520, 280, 600, 400)
    let elsewhere = rect(520, 281, 600, 400)
    var requests: seq[ResizeRequest]
    for (target, broughtIn) in [(spot, false), (spot, true), (elsewhere, true), (spot, false),
        (spot, true)]:
      requests.add ResizeRequest(target: target, broughtIn: broughtIn)
    var sizes: seq[int]
    for stack in stacked(requests): sizes.add stack.len
    doAssert sizes == @[1, 2, 1, 1], "windows were stacked as " & $sizes

  template serveDesk(fx: untyped; settings: Desk) =
    ## Until the end of the caller's block a compositor listens where the program looks for
    ## the desktop's.
    let path = fx.socketPath("wayland")
    putEnv("WAYLAND_DISPLAY", path)
    defer:
      delEnv("WAYLAND_DISPLAY")
      removeFile(path)
    let listener = newSocket(net.AF_UNIX, net.SOCK_STREAM, net.IPPROTO_IP)
    defer: listener.close()
    listener.bindUnix(path)
    listener.listen()
    connected.store(false)
    peer.store(-1)
    var desk = settings
    desk.listener = listener.getFd()
    var server: Thread[Desk]
    createThread(server, compositor, desk)
    defer:
      joinThread(server)
      closePeer()

  proc desktopRun(initial: int; live: bool; outputScale = 0; lateOutput = false;
      lateMs = 0) =
    withFixtures fx:
      serveDesk(fx, Desk(initial: if outputScale > 0: outputScale else: initial, lateMs: lateMs,
        lateOutput: lateOutput))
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
                  let wanted = Rect(pos: vec2(round(messagesPixels.pos.x * ratio),
                    round(messagesPixels.pos.y * ratio)), size: vec2(round(messagesPixels.size.x *
                    ratio), round(messagesPixels.size.y * ratio))).fitOnto(f.screens[0])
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

  type
    Expected = (string, Rect) # "main" or a panel's id, and its pixels
    Step = object
      what: string
      percent: int
      act: proc (f: FrameInfo)
      check: proc (f: FrameInfo; first: bool)
      expected: seq[Expected]

  proc windowNamed(f: FrameInfo; id: string): ptr SDL_Window =
    if id == "main": windowFor(igGetMainViewport()) else: f.outsideWindow(id)

  proc place(f: FrameInfo; id: string; to: Rect) =
    ## As the user would by the window's title bar and edges.
    let window = f.windowNamed(id)
    doAssert SDL_SetWindowSize(window, cint(to.size.x), cint(to.size.y))
    doAssert SDL_SetWindowPosition(window, cint(to.pos.x), cint(to.pos.y))

  proc float(f: FrameInfo; id: string; to: Rect) =
    let win = igFindWindowByName(("###" & id).cstring)
    doAssert win != nil and win.Active, id & " is absent from the layout"
    if win.DockIsActive: igDockContextProcessUndockWindow(igGetCurrentContext(), win, true)
    win.moveOutside(to.pos.x, to.pos.y)
    igSetWindowSize_WindowPtr(win, ImVec2_c(x: to.size.x, y: to.size.y), ImGui_Cond_Always.cint)

  proc wholePoints(r: Rect; scale: float): Rect =
    ## What Hyprland makes of a request at 160 %: 480 becomes 479, and 96 becomes 95.
    proc side(v: float32): int = int(ceil((ceil(v / scale) - 1) * scale))
    rect(side(r.pos.x), side(r.pos.y), side(r.size.x), side(r.size.y))

  proc sceneRun(fx: var Fixtures; settings: Desk; opts: RunOptions; steps: seq[Step];
      startFrames = 40) =
    ## Runs `steps` one after another. Each says a scale, acts, and has the pixels its windows
    ## must come to stand at. A percent of 160 rounds what the program asks for to whole points.
    serveDesk(fx, settings)
    var
      at = -1
      ready = 0
      since = getMonoTime()
      said = settings.initial
      problem = "the desktop's scale did not arrive"
      done = false

    proc shown(): int =
      if not settings.silent: said
      elif settings.unanswered > 0: settings.unanswered
      else: 100

    proc enter(f: FrameInfo) =
      inc at
      ready = 0
      since = getMonoTime()
      if at == steps.len:
        done = true
        f.stop()
      else:
        if steps[at].percent != said:
          said = steps[at].percent
          sayScale(said)
        if steps[at].act != nil: steps[at].act(f)

    proc onFrame(f: FrameInfo) =
      if at < 0:
        if f.index >= startFrames and (settings.silent or peer.load() >= 0): f.enter()
      elif not done:
        if int(f.scale * 100 + 0.5) == shown():
          inc ready
          if steps[at].check != nil: steps[at].check(f, ready == 1)
          if said == 160 and ready == 6: # the requests have arrived
            for (id, _) in steps[at].expected:
              f.place(id, f.windowNamed(id).pixels.wholePoints(1.6))
        problem = ""
        if ready < 12: problem = "the status bar stayed at " & $f.scale
        else:
          for (id, expected) in steps[at].expected:
            if id != "main" and not f.windowPlace(id).apart:
              problem = id & " is not outside the main window"
            elif f.windowNamed(id).pixels != expected:
              problem = id & " has pixels " & $f.windowNamed(id).pixels & ", expected " &
                $expected
        if problem.len == 0: f.enter()
        elif (getMonoTime() - since).inMilliseconds > 1500:
          problem = steps[at].what & ": " & problem
          f.stop()
      sleep(2)

    var options = opts
    options.onFrame = onFrame
    options.maxFrames = 8000
    doAssert run(options) == 0, "could not run with the private compositor"
    doAssert done, problem

  proc plainOptions(fx: Fixtures; config: string): RunOptions =
    RunOptions(configDir: some(fx.dir / config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"))

  proc keptScales(opts: RunOptions): seq[string] =
    ## What the project's layout says of the scales of Files and Map at quit.
    result = @[]
    var problems: seq[string] = @[]
    for path in walkDirRec(opts.configDir.get):
      if path.extractFilename == ProjectLayoutName:
        for line in readLayout(readFile(path), ProjectLayoutName, problems).imgui.splitLines:
          if line.startsWith("Scale=") and (line.endsWith(",files") or line.endsWith(",map")):
            result.add line

  proc checkUnanswered(shown: int; size: UiSize; expected: seq[string]) =
    ## Without an answer a layout is kept with a scale only where the program knows one.
    withFixtures fx:
      var opts = fx.plainOptions("unanswered")
      opts.persist = true
      createDir(opts.configDir.get)
      writeFile(opts.configDir.get / SettingsFileName, settingsDocument(Settings(uiSize: size,
        window: WindowPlacement(x: 100, y: 100, width: 900, height: 500))))
      let files = rect(1300, 300, 300, 260)
      fx.sceneRun(Desk(initial: 200, silent: true, unanswered: shown), opts, @[
        Step(what: "Files outside", percent: 200, expected: @[("files", files)],
          act: proc (f: FrameInfo) = f.float("files", files))])
      doAssert opts.keptScales == expected, "at " & $shown & " % without an answer, " & $size &
        ", the layout was kept with " & $opts.keptScales

  proc checkStarts() =
    ## The first scale of a screen, by how fast the desktop answers and what was saved.
    withFixtures fx:
      let main = rect(300, 200, 900, 500)
      let files = rect(1300, 300, 420, 360)
      let mapAt = rect(500, 300, 380, 260)
      var saved = fx.plainOptions("saved")
      saved.persist = true
      proc placeMain(f: FrameInfo) = f.place("main", main)
      proc arrange(f: FrameInfo) =
        f.float("files", files)
        f.float("map", mapAt)
      proc checkMap(at: Rect): proc (f: FrameInfo) =
        result = proc (f: FrameInfo) =
          let map = f.windowPlace("map")
          doAssert not map.apart and map.rect == at,
            "the floating Map inside the main window has pixels " & $map.rect
      let there = @[("main", main), ("files", files)]
      fx.sceneRun(Desk(initial: 200), saved, @[
        # Panels inside move with the main window, so they are taken out after it.
        Step(what: "main", percent: 200, act: placeMain, expected: @[("main", main)]),
        Step(what: "arranged", percent: 200, act: arrange, expected: there),
        Step(what: "arranged, Map", percent: 200, act: checkMap(mapAt), expected: there)])
      proc fromSaved(fx: Fixtures; config: string): RunOptions =
        result = fx.plainOptions(config)
        result.persist = true
        copyDir(saved.configDir.get, result.configDir.get)
      let never = fx.fromSaved("never")
      let moved = rect(560, 340, 380, 260)
      # No scale ever: the saved pixels stand, and still count as those of 200 %.
      fx.sceneRun(Desk(initial: 200, silent: true), never, @[
        Step(what: "saved pixels, no answer", percent: 200, expected: there),
        Step(what: "Map, no answer", percent: 200, act: checkMap(mapAt), expected: there),
        Step(what: "Map moved by the user", percent: 200, expected: there,
          act: proc (f: FrameInfo) = f.float("map", moved)),
        Step(what: "Map where the user left it", percent: 200, act: checkMap(moved),
          expected: there)])
      let scales = never.keptScales
      doAssert "Scale=2.0,files" in scales and "Scale=2.0,map" in scales,
        "without an answer the layout was kept with " & $scales
      for lateMs in [0, 300, 2000]:
        var steps = @[
          Step(what: "saved pixels, an answer after " & $lateMs & " ms", percent: 200,
            expected: there),
          Step(what: "Map", percent: 200, act: checkMap(mapAt), expected: there)]
        if lateMs == 2000:
          steps.add Step(what: "the pixels kept at 200 %, then 100 %", percent: 100,
            expected: @[("main", rect(150, 100, 450, 250))])
        let startup = fx.fromSaved("answer-" & $lateMs)
        fx.sceneRun(Desk(initial: 200, lateMs: lateMs), startup, steps)
      # The desktop has another scale than the layout: the windows are brought to it where
      # it is known when the layout is read. An answer after that changes nothing: the first
      # scale of a screen is no change, and what stands on the screen is what is kept.
      let at150 = @[("main", main), ("files", rect(1300, 300, 315, 270))]
      for lateMs in [0, 300]:
        let startup = fx.fromSaved("other-" & $lateMs)
        let (windows, map) = if lateMs == 0: (at150, rect(450, 275, 285, 195))
                             else: (there, mapAt)
        fx.sceneRun(Desk(initial: 150, lateMs: lateMs), startup, @[
          Step(what: "150 % after " & $lateMs & " ms", percent: 150, expected: windows),
          Step(what: "Map at 150 %", percent: 150, act: checkMap(map), expected: windows)])
        let scales = startup.keptScales
        doAssert "Scale=1.5,files" in scales and "Scale=1.5,map" in scales,
          "after " & $lateMs & " ms the layout was kept with " & $scales

  proc checkDefaultStart(lateMs: int; saved = WindowPlacement()) =
    ## A main window that was never saved, or whose `saved` place is gone, takes the first
    ## scale, once.
    withFixtures fx:
      proc sized(what: string; size: Vec2): proc (f: FrameInfo) =
        result = proc (f: FrameInfo) =
          let actual = f.windowNamed("main").pixels.size
          doAssert actual == size, what & " after " & $lateMs & " ms is " & $actual &
            ", expected " & $size
      var fresh = fx.plainOptions("fresh")
      fresh.persist = true
      var settings = Settings()
      settings.window = saved
      createDir(fresh.configDir.get)
      writeFile(fresh.configDir.get / SettingsFileName, settingsDocument(settings))
      fx.sceneRun(Desk(initial: 125, lateMs: lateMs), fresh, @[
        Step(what: "the first scale", percent: 125),
        Step(what: "still 125 %", percent: 125, act: sized("the default size", vec2(1600, 1000))),
        Step(what: "a change", percent: 100),
        Step(what: "still 100 %", percent: 100,
          act: sized("the default size at 100 %", vec2(1280, 800)))])

  proc step(steps: var seq[Step]; what: string; percent: int; expected: seq[Expected];
      act: proc (f: FrameInfo) = nil) =
    steps.add Step(what: what, percent: percent, act: act, expected: expected)

  proc user(steps: var seq[Step]; what: string; percent: int; expected: seq[Expected]) =
    ## The user puts the windows of `expected` there.
    steps.step(what, percent, expected, proc (f: FrameInfo) =
      for (id, r) in expected:
        if id == "main" or f.windowPlace(id).apart: f.place(id, r)
        else: f.float(id, r))

  proc changesRun(steps: seq[Step]) =
    withFixtures fx:
      var opts = fx.plainOptions("changes")
      opts.windowSize = (800, 480)
      fx.sceneRun(Desk(initial: 100), opts, steps)

  proc checkInside() =
    let main = rect(0, 0, 1000, 700)
    let map = rect(200, 200, 320, 240)
    let plot = rect(83, 101, 601, 369)
    let edge = rect(750, 450, 250, 220)
    let outside = rect(1060, 150, 260, 200)
    let moved = rect(270, 170, 575, 390)
    let dragged = rect(500, 350, 320, 240)
    let grip = vec2(765, 360)
    proc inside(expected: seq[Expected]): proc (f: FrameInfo; first: bool) =
      result = proc (f: FrameInfo; first: bool) =
        for (id, r) in expected:
          let panel = f.windowPlace(id)
          doAssert panel.shown and not panel.docked and not panel.apart,
            id & " left the main window at " & $f.scale
          let wanted = r.fitOnto(f.workArea())
          doAssert panel.rect == wanted, id & " at " & $f.scale & " has " & $panel.rect &
            ", expected " & $wanted

    let staysMoved = inside(@[("map", moved)])
    proc moveMapAtScale(f: FrameInfo; first: bool) =
      if first:
        f.float("map", moved)
        f.float("files", rect(1030, 200, 250, 220))
      else:
        staysMoved(f, first)
        doAssert f.windowPlace("files").apart, "Files was moved back inside during the refit"

    proc arrange(f: FrameInfo) =
      f.float("map", map)
      f.float("plot", plot)
      f.float("files", edge)

    proc hold(f: FrameInfo) =
      doAssert SDL_WarpMouseGlobal(1500, 900)
      windowFor(igGetMainViewport()).holdButton(true)

    proc pointAtMap(f: FrameInfo) =
      let native = windowFor(igGetMainViewport())
      native.holdButton(false)
      doAssert SDL_RaiseWindow(native)
      f.float("map", dragged)
      f.moveMouse(grip)

    proc pressMap(f: FrameInfo) =
      windowFor(igGetMainViewport()).holdButton(true)
      ImGuiIO_AddMouseButtonEvent(igGetIO_Nil(), ImGui_MouseButton_Left.cint, true)

    proc dragMap(f: FrameInfo) =
      doAssert igIsMouseDown_Nil(ImGui_MouseButton_Left.cint), "the drag button was released"
      let window = igFindWindowByName("###map")
      igStartMouseMovingWindow(window)
      doAssert igGetActiveID() == window.MoveId, "Map could not start moving"

    proc releaseMap(f: FrameInfo) =
      windowFor(igGetMainViewport()).holdButton(false)
      ImGuiIO_AddMouseButtonEvent(igGetIO_Nil(), ImGui_MouseButton_Left.cint, false)

    proc mapIsDragging(f: FrameInfo; first: bool) =
      doAssert igGetActiveID() == igFindWindowByName("###map").MoveId,
        "the scale changed without an active drag"
      doAssert not f.windowPlace("map").apart, "Map detached during the drag"

    withFixtures fx:
      var opts = fx.plainOptions("inside")
      opts.windowSize = (1000, 700)
      let original = inside(@[("map", map), ("plot", plot), ("files", edge)])
      fx.sceneRun(Desk(initial: 100), opts, @[
        Step(what: "place the main window", percent: 100, expected: @[("main", main)],
          act: proc (f: FrameInfo) = f.place("main", main)),
        Step(what: "float Map, Files and Seismic", percent: 100, act: arrange),
        Step(what: "detach Headers", percent: 100, expected: @[("headers", outside)],
          act: proc (f: FrameInfo) = f.float("headers", outside)),
        Step(what: "check the original inside rectangles", percent: 100, act: hold,
          check: original),
        Step(what: "fit at 200 %", percent: 200, expected: @[("headers", outside)],
          check: inside(@[
          ("map", rect(400, 400, 640, 480)), ("plot", rect(166, 202, 1202, 738)),
          ("files", rect(1500, 900, 500, 440))])),
        Step(what: "restore at 100 %", percent: 100, check: original),
        Step(what: "fit at 125 %", percent: 125, check: inside(@[
          ("map", rect(250, 250, 400, 300)), ("plot", rect(104, 126, 751, 461)),
          ("files", rect(938, 563, 313, 275))])),
        Step(what: "restore after 125 %", percent: 100, check: original),
        Step(what: "fit at 160 %", percent: 160, check: inside(@[
          ("map", rect(320, 320, 512, 384)), ("plot", rect(133, 162, 962, 590)),
          ("files", rect(1200, 720, 400, 352))])),
        Step(what: "restore after fractional scales", percent: 100, check: original),
        Step(what: "move and resize Map at 200 %", percent: 200,
          check: moveMapAtScale),
        Step(what: "restore with Map's new place and size", percent: 100,
          check: inside(@[("map", rect(135, 85, 288, 195)), ("plot", plot)])),
        Step(what: "put the pointer on Map's title bar", percent: 100, act: pointAtMap),
        Step(what: "press Map", percent: 100, act: pressMap),
        Step(what: "fit Map during a drag", percent: 200, act: dragMap, check: mapIsDragging),
        Step(what: "release Map", percent: 100, act: releaseMap,
          check: inside(@[("map", dragged)])),
        Step(what: "fit with the native main window enlarged", percent: 200,
          expected: @[("main", rect(0, 0, 1920, 1080))],
          check: inside(@[("map", rect(1000, 700, 640, 480))])),
        Step(what: "restore with the native main window", percent: 100,
          expected: @[("main", main)], check: inside(@[("map", dragged)]))])

  proc checkInsideFullscreen(openbox: string) =
    withFixtures fx:
      let ready = fx.dir / "wm-ready"
      var env = newStringTable()
      for k, v in envPairs(): env[k] = v
      env["XDG_CACHE_HOME"] = fx.dir / "wm-cache"
      env["XDG_CONFIG_HOME"] = fx.dir / "wm-config"
      env["XDG_DATA_HOME"] = fx.dir / "wm-data"
      env["XDG_STATE_HOME"] = fx.dir / "wm-state"
      let wm = startProcess(openbox, args = ["--sm-disable", "--startup",
        "touch " & quoteShell(ready)], env = env, options = {poParentStreams})
      defer:
        wm.terminate()
        discard wm.waitForExit()
        wm.close()
      let deadline = getMonoTime() + initDuration(seconds = 5)
      while not fileExists(ready) and getMonoTime() < deadline: sleep(5)
      doAssert fileExists(ready), "openbox did not start"

      var opts = fx.plainOptions("inside-fullscreen")
      opts.windowSize = (1000, 700)
      let full = rect(0, 0, 1920, 1080)
      var about: Rect
      proc fullscreen(f: FrameInfo) =
        doAssert SDL_SetWindowFullscreen(windowFor(igGetMainViewport()), true)
      proc maximize(f: FrameInfo) =
        let native = windowFor(igGetMainViewport())
        doAssert SDL_SetWindowFullscreen(native, false)
        doAssert SDL_MaximizeWindow(native)
      proc placeAbout(f: FrameInfo) =
        let dialog = f.windowPlace("about")
        doAssert f.modalOpen() and not dialog.apart, "About did not open inside"
        about = Rect(pos: vec2(1900 - dialog.rect.size.x, 160), size: dialog.rect.size)
        doAssert f.moveFloatingWindow("About viewSEG", about.pos.x, about.pos.y)
      proc dialogInside(f: FrameInfo; first: bool) =
        let dialog = f.windowPlace("about")
        let vp = igGetMainViewport()
        let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
          size: vec2(vp.WorkSize.x, vp.WorkSize.y))
        doAssert f.modalOpen() and not dialog.apart,
          "About detached at " & $f.scale & " (first " & $first & ") with " & $dialog.rect &
          " in " & $work & ", from " & $about
        doAssert dialog.rect == dialog.rect.fitOnto(work),
          "About did not fit the work area (first " & $first & "): " & $dialog.rect &
          " in " & $work
        if f.scale == 1 and first:
          doAssert dialog.rect == about, "About did not return to its original geometry"
      proc dialogMaximized(f: FrameInfo; first: bool) =
        let flags = SDL_GetWindowFlags(windowFor(igGetMainViewport()))
        doAssert (flags and SDL_WINDOW_MAXIMIZED) != 0, "the main window was not maximized"
        dialogInside(f, first)
      proc moveAboutOutside(f: FrameInfo) =
        doAssert f.moveFloatingWindow("About viewSEG", 1840, 180)
      proc dialogOutside(f: FrameInfo; first: bool) =
        doAssert f.windowPlace("about").apart, "About could not be moved outside at one scale"
      fx.sceneRun(Desk(initial: 100), opts, @[
        Step(what: "enter fullscreen", percent: 100, expected: @[("main", full)], act: fullscreen),
        Step(what: "open Help", percent: 100,
          act: proc (f: FrameInfo) = f.clickMenu("menu.Help")),
        Step(what: "open About", percent: 100,
          act: proc (f: FrameInfo) = f.clickMenu("menu.About viewSEG")),
        Step(what: "place About near the right edge", percent: 100, act: placeAbout),
        Step(what: "fit About at 200 %", percent: 200, expected: @[("main", full)],
          check: dialogInside),
        Step(what: "restore About at 100 %", percent: 100, expected: @[("main", full)],
          check: dialogInside),
        Step(what: "leave fullscreen into maximized", percent: 100, act: maximize),
        Step(what: "fit About while maximized", percent: 200, check: dialogMaximized),
        Step(what: "move About outside at 200 %", percent: 200, act: moveAboutOutside,
          check: dialogOutside)])

  proc checkUserMoves() =
    ## What the user does to a window between two changes counts, also a move to 0,0 and one
    ## back onto the place the program had asked for.
    var steps: seq[Step]
    steps.user("at 300,200", 100, @[("main", rect(300, 200, 800, 480))])
    steps.user("moved to 0,0", 100, @[("main", rect(0, 0, 800, 480))])
    steps.step("moved to 0,0, then 200 %", 200, @[("main", rect(0, 0, 1600, 960))])
    steps.step("moved to 0,0, back at 100 %", 100, @[("main", rect(0, 0, 800, 480))])
    steps.user("before the user's own size", 100, @[("main", rect(100, 50, 800, 480))])
    steps.step("twice the size", 200, @[("main", rect(200, 100, 1600, 960))])
    steps.user("moved and resized", 200, @[("main", rect(160, 80, 1200, 720))])
    steps.step("the user's size at 100 %", 100, @[("main", rect(80, 40, 600, 360))])
    let fitted = @[("main", rect(0, 0, 1920, 1080))]
    steps.user("a large main window", 100, @[("main", rect(60, 40, 1500, 900))])
    steps.step("fitted", 200, fitted)
    steps.user("moved off the place asked for", 200, @[("main", rect(200, 100, 1920, 1080))])
    steps.user("moved back onto it", 200, fitted)
    steps.step("the user's 0,0 at 100 %", 100, @[("main", rect(0, 0, 1500, 900))])
    changesRun(steps)

  proc checkWaiting() =
    ## A change that comes and goes while a button is held changes nothing.
    let large = @[("main", rect(60, 40, 1500, 900))]
    let fitted = @[("main", rect(0, 0, 1920, 1080))]
    var steps: seq[Step]
    steps.user("a large main window", 100, large)
    steps.step("fitted at 200 %", 200, fitted)
    steps.step("100 % with the button held", 100, fitted, proc (f: FrameInfo) =
      doAssert SDL_WarpMouseGlobal(20, 1060)
      f.windowNamed("main").holdButton(true))
    steps.step("200 % again with the button held", 200, fitted)
    steps.step("the button let go", 200, fitted, proc (f: FrameInfo) =
      doAssert SDL_GetGlobalMouseState(nil, nil) != 0, "Xvfb missed the held button"
      f.windowNamed("main").holdButton(false))
    steps.step("back after a change that came and went", 100, large)
    changesRun(steps)

  proc checkWholePoints() =
    ## The desktop rounds what was asked for, and the windows still come back exactly.
    let points = @[("main", rect(60, 60, 800, 480)), ("files", rect(1300, 300, 400, 300))]
    var steps: seq[Step]
    steps.user("main at 100 %", 100, points[0..0]) # the panels inside move with it
    steps.user("at 100 %", 100, points)
    for _ in 1..2:
      steps.step("rounded by the desktop at 160 %", 160, @[("main", rect(95, 95, 1279, 767)),
        ("files", rect(1279, 479, 639, 479))])
      steps.step("back from 160 %", 100, points)
    changesRun(steps)

  proc checkStack() =
    ## Panels brought in onto one spot stand a title bar (25 points) apart.
    let two = @[("files", rect(1100, 600, 700, 400)), ("map", rect(1130, 630, 700, 400))]
    let three = two & @[("headers", rect(1160, 660, 700, 400))]
    var steps: seq[Step]
    steps.user("two panels", 100, two)
    steps.step("two panels brought in", 200, @[("files", rect(470, 230, 1400, 800)),
      ("map", rect(520, 280, 1400, 800))])
    steps.step("two panels back", 100, two)
    steps.user("three panels", 100, three)
    steps.step("three panels brought in", 200, @[("files", rect(420, 180, 1400, 800)),
      ("map", rect(470, 230, 1400, 800)), ("headers", rect(520, 280, 1400, 800))])
    steps.step("three panels back", 100, three)
    let same = @[("files", rect(900, 100, 400, 300)), ("map", rect(900, 100, 400, 300))]
    steps.user("two on one spot by the user", 100, same)
    steps.step("left on one spot", 125, @[("files", rect(1125, 125, 500, 375)),
      ("map", rect(1125, 125, 500, 375))])
    changesRun(steps)

  proc pickedSizeRun() =
    ## A size picked while a change of the desktop's scale waits for a held button: that
    ## wait ends with it, and later changes of the desktop's scale resize nothing either.
    withFixtures fx:
      serveDesk(fx, Desk(initial: 100))
      var
        at = 0
        since = getMonoTime()
        main, outside: ptr SDL_Window
        mainBefore, outsideBefore: Rect
      proc next() =
        inc at
        since = getMonoTime()
      proc onFrame(f: FrameInfo) =
        let elapsed = (getMonoTime() - since).inMilliseconds
        doAssert elapsed < 5000, "the picked size stuck at step " & $at & ", scale " & $f.scale
        case at
        of 0:
          if f.index > 10:
            igDockBuilderDockWindow("###Messages", 0)
            next()
        of 1:
          if elapsed > 100:
            moveOutside(igFindWindowByName("###Messages"), 1000, 100)
            next()
        of 2:
          if elapsed > 300 and f.windowPlace("Messages").apart:
            main = windowFor(igGetMainViewport())
            outside = f.outsideWindow("Messages")
            (mainBefore, outsideBefore) = (main.pixels, outside.pixels)
            f.moveMouse(vec2(400, 300))
            main.holdButton(true)
            sayScale(200)
            next()
        of 3:
          if f.scale == 2 and elapsed > 600:
            f.apply(Command(kind: ckUiSize, uiSize: ui150))
            next()
        of 4:
          if f.scale == 1.5 and elapsed > 300:
            main.holdButton(false)
            next()
        of 5, 6, 7:
          if elapsed > 700:
            doAssert f.scale == 1.5, "a picked size followed the desktop to " & $f.scale
            doAssert main.pixels == mainBefore and outside.pixels == outsideBefore,
              "at step " & $at & " a picked size resized the windows: " & $main.pixels &
              " and " & $outside.pixels & ", were " & $mainBefore & " and " & $outsideBefore
            if at < 7: sayScale(if at == 5: 100 else: 200)
            next()
        else: f.stop()
      let code = run(RunOptions(windowSize: (800, 600), theme: forceDark, onFrame: onFrame,
        logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
        userThemeDir: some(fx.dir / "no-user-themes"),
        assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))
      doAssert code == 0 and at == 8, "the picked size run stopped at step " & $at

proc main*() =
  when defined(linux):
    checkResizeRule()
    checkCascadeRule()
    putEnv("SDL_VIDEO_DRIVER", "x11")
    delEnv("SDL_VIDEO_X11_SCALING_FACTOR")
    putEnv("GDK_SCALE", "1")
    checkInside()
    let openbox = findExe("openbox")
    if openbox.len > 0: checkInsideFullscreen(openbox)
    checkStarts()
    checkUnanswered(100, uiAutomatic, @[])
    checkUnanswered(150, ui150, @["Scale=1.5,files"])
    for lateMs in [300, 2000]: checkDefaultStart(lateMs)
    checkDefaultStart(300, WindowPlacement(x: 6000, y: 4000, width: 900, height: 500))
    checkUserMoves()
    checkWaiting()
    checkWholePoints()
    checkStack()
    desktopRun(200, false, lateOutput = true)
    pickedSizeRun()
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
      checkUnanswered(150, uiAutomatic, @["Scale=1.5,files"]) # SDL's own number holds
    putEnv("SDL_VIDEO_X11_SCALING_FACTOR", "1.25")
    doAssert SDL_SetEnvironmentVariable(SDL_GetEnvironment(), "SDL_VIDEO_X11_SCALING_FACTOR",
      "1.25", true)
    desktopRun(125, false, outputScale = 200)

when isMainModule:
  main()
