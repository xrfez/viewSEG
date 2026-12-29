## Per-monitor DPI with Dear ImGui 1.92's own mechanisms:
##
## - `Platform_GetWindowDpiScale` (installed here) gives ImGui each viewport's
##   UI scale, from the display scale and SDL's pixel density.
## - `io.ConfigDpiScaleFonts`: ImGui sets `style.FontScaleDpi` to the scale of
##   the viewport being drawn, and the 1.92 dynamic font atlas bakes glyphs at
##   that size, so text is sharp on every monitor.
## - `io.ConfigDpiScaleViewports`: ImGui resizes the windows inside a viewport
##   when its scale changes, e.g. when it is dragged to another monitor.
##   On a live Xwayland output scale change, SDL geometry is authoritative
##   for detached windows.
## - Style metrics (padding, spacing, scrollbar sizes) are global in ImGui: they
##   follow the main window's scale (`style.applyStyle`).
##
## A screen's scale is the desktop's, or the size picked under Window > Size
## (`pickSize`), which holds on every screen (`contentScale`).

import std/math
import sdl3_nim
import imguin/cimgui
from ../../core/settings import UiSize, UiSizePercents
when not defined(linux):
  from ../../core/geometry import Rect # all of it is imported below there
when defined(linux):
  import std/[monotimes, options, os, strutils, tables, times]
  import ../../core/[geometry, screens]
  from ../../core/numbertext import parseFloatGuarded
  import ../../platform/waylandscreens

  type
    ScaleSample = object
      accepted, pending: float32
      since: MonoTime
      changed, first: bool # in this pass; `first`: no scale was known before it

    ScreenScale = object
      id: SDL_DisplayID
      name: string
      sample: ScaleSample

    Tracked = object
      ## A window's place, from its screen's corner, or its size.
      pixels: Vec2        # where it was last seen
      points: Vec2        # what it goes back to at any scale
      asked: Option[Vec2] # the pixels asked for, until it is seen elsewhere

    WindowSample = object
      display: SDL_DisplayID
      scale: float32
      place, size: Tracked
      waiting: bool
      fromPoints: bool # sized in points before its screen's scale was known

    ResizeAction {.pure.} = enum
      Keep, Wait, Resize

    ResizeRequest = object
      window: ptr SDL_Window
      viewport: ptr ImGuiViewport
      corner: Vec2
      work, target: Rect
      scale: float32
      broughtIn: bool # its own place was not wholly on the screen

    DesktopScale = object
      enabled: bool
      gdk: float32
      source: WaylandScreens
      screens: seq[ScreenScale]
      displays: seq[int] # the order used by the ImGui SDL backend
      windows, nextWindows: Table[SDL_WindowID, WindowSample]

  var desktop: DesktopScale

var picked = uiAutomatic ## what Window > Size holds on every screen

when defined(linux):
  func followsDesktop(driver, waylandDisplay: string; override: bool): bool =
    driver == "x11" and waylandDisplay.len > 0 and not override

  func acceptsRatio(sdl, gdk: float32): bool {.inline.} =
    sdl == 1 or (gdk > 0 and sdl == gdk)

  func connector(name: string): string =
    let space = name.find(' ')
    if space >= 0: name.substr(0, space - 1) else: name

  func logicalSide(name: string; displayCount: int;
      outputs: openArray[LogicalOutput]): int =
    result = 0
    for output in outputs:
      if name.len > 0 and name == output.name:
        return max(output.size[0], output.size[1])
    if displayCount == 1 and outputs.len == 1:
      result = max(outputs[0].size[0], outputs[0].size[1])

  func scaleSample(previous: ScaleSample; pixels, points: int; now: MonoTime;
      initial = false): ScaleSample =
    result = previous
    let ratio = if pixels > 0 and points > 0:
        (round(120 * pixels.float64 / points.float64) / 120).float32
      else: 0'f32
    if ratio == 0 or ratio == previous.accepted:
      result.pending = 0
    elif initial:
      # The startup snapshot precedes the first frame and sets its baseline.
      result = ScaleSample(accepted: ratio)
    elif ratio != previous.pending:
      result.pending = ratio
      result.since = now
    elif (now - previous.since).inMilliseconds >= 250:
      # SDL and Wayland can report the two halves of a mode change at different times.
      result = ScaleSample(accepted: ratio)

  func effectiveScale(sample: ScaleSample; sdl, gdk: float32): float32 {.inline.} =
    if sample.accepted > 0 and acceptsRatio(sdl, gdk): sample.accepted else: sdl

  proc refreshDisplays() =
    var count: cint
    let ids = cast[ptr UncheckedArray[SDL_DisplayID]](SDL_GetDisplays(addr count))
    desktop.displays.setLen(0)
    if not ids.isNil:
      defer: SDL_free(ids)
      for i in 0..<count:
        let id = ids[i]
        let name = connector($SDL_GetDisplayName(id))
        var index = -1
        for j, screen in desktop.screens:
          if screen.name == name and j notin desktop.displays:
            if screen.id == id:
              index = j
              break
            elif name.len > 0:
              index = j
        if index < 0:
          index = desktop.screens.len
          desktop.screens.add ScreenScale(id: id, name: name)
        else:
          desktop.screens[index].id = id
        desktop.displays.add index
    for i, screen in desktop.screens.mpairs:
      if i notin desktop.displays:
        screen.sample.pending = 0

  proc sampleDisplays(initial = false) =
    let now = getMonoTime()
    for index in desktop.displays:
      let screen = addr desktop.screens[index]
      let sdl = SDL_GetDisplayContentScale(screen.id)
      var pixels, points: int
      if acceptsRatio(sdl, desktop.gdk):
        let mode = SDL_GetCurrentDisplayMode(screen.id)
        if not mode.isNil:
          pixels = max(mode.w, mode.h).int
          points = logicalSide(screen.name, desktop.displays.len, desktop.source.outputs)
      let known = screen.sample.accepted > 0
      let before = effectiveScale(screen.sample, sdl, desktop.gdk)
      screen.sample = scaleSample(screen.sample, pixels, points, now, initial)
      screen.sample.changed = effectiveScale(screen.sample, sdl, desktop.gdk) != before
      screen.sample.first = screen.sample.changed and not known

  proc sampleFor(display: SDL_DisplayID): ScaleSample =
    result = ScaleSample()
    for index in desktop.displays:
      if desktop.screens[index].id == display:
        return desktop.screens[index].sample

  proc desktopScale(display: SDL_DisplayID; sdl: float32): float32 =
    effectiveScale(sampleFor(display), sdl, desktop.gdk)

proc startDesktopScale*() =
  ## Takes the initial Xwayland scale snapshot before window creation. A compositor
  ## that answers after 100 ms is followed by `pollDesktopScale` instead.
  when defined(linux):
    let name = getEnv("WAYLAND_DISPLAY")
    desktop.enabled = followsDesktop($SDL_GetCurrentVideoDriver(), name,
      existsEnv("SDL_VIDEO_X11_SCALING_FACTOR"))
    if desktop.enabled:
      let gdk = getEnv("GDK_SCALE")
      var parsed: float
      if gdk.len > 0 and parseFloatGuarded(gdk, parsed) == gdk.len and parsed > 0:
        desktop.gdk = parsed.float32
      desktop.source.open(name, getEnv("XDG_RUNTIME_DIR"))
      refreshDisplays()
      sampleDisplays(initial = true)

proc stopDesktopScale*() =
  ## Releases the private compositor connection and its display scales.
  when defined(linux):
    desktop = DesktopScale()

proc pollDesktopScale*(displaysChanged: bool): string =
  ## Samples desktop scales once per pass and consumes any connection diagnostic.
  when defined(linux):
    if desktop.enabled:
      desktop.source.poll()
      if displaysChanged:
        refreshDisplays()
      sampleDisplays()
      result = desktop.source.takeProblem()

proc desktopScaleEnabled*(): bool {.inline.} =
  ## Whether display scale can change independently of SDL's window events.
  when defined(linux):
    result = desktop.enabled

proc desktopContentScale(display: SDL_DisplayID; sdl: float32): float32 =
  ## The desktop's own scale for `display`, where SDL says `sdl`.
  result = sdl
  when defined(linux):
    if desktop.enabled:
      result = desktopScale(display, sdl)

proc contentScale(display: SDL_DisplayID; sdl: float32): float32 =
  ## The scale `display`'s content is drawn at: the picked size, else the desktop's.
  if picked == uiAutomatic: desktopContentScale(display, sdl)
  else: UiSizePercents[picked].float32 / 100

proc displayContentScale*(display: SDL_DisplayID): float32 =
  ## The effective content scale for a display: the picked size, else the desktop's.
  contentScale(display, SDL_GetDisplayContentScale(display))

proc windowDisplayScale(window: ptr SDL_Window): float32 =
  contentScale(SDL_GetDisplayForWindow(window), SDL_GetWindowDisplayScale(window))

func uiScale*(displayScale, pixelDensity: float32): float32 =
  ## The scale of ImGui's units in a window: the display scale (what the user
  ## set, 2 = 200 %) divided by the pixel density (framebuffer pixels per window
  ## unit, which ImGui already applies through the framebuffer scale). So 1 on a
  ## Retina Mac or under Wayland fractional scaling, where the window is sized
  ## in points, and the display scale on Windows and X11, where it is sized in
  ## pixels. Unusable inputs give 1; the result is kept in 0.5 .. 4.
  if displayScale.isNaN or pixelDensity.isNaN or displayScale <= 0 or pixelDensity <= 0:
    result = 1
  else:
    result = clamp(displayScale / pixelDensity, 0.5'f32, 4'f32)

func scaledWindowSize*(base: (int, int); scale: float32; usable: (int, int)): (int, int) =
  ## The first window size: `base` at UI scale `scale`, no larger than 90 % of
  ## the usable display area `usable` (ignored when 0).
  result = (int(base[0].float32 * scale), int(base[1].float32 * scale))
  if usable[0] > 0 and usable[1] > 0:
    result = (min(result[0], usable[0] * 9 div 10), min(result[1], usable[1] * 9 div 10))

func startsMaximized*(base: (int, int); scale: float32; usable: (int, int)): bool =
  ## Whether a first window (never placed before) opens maximized: when
  ## `base` at UI scale `scale` is larger than 90 % of the usable display
  ## area `usable` (`scaledWindowSize` had to shrink it), as on a 1080p laptop
  ## at 150 % (1280 x 720 usable points) or a 1366 x 768 screen at 100 %.
  ## False when `usable` is not known (0).
  usable[0] > 0 and usable[1] > 0 and
    (int(base[0].float32 * scale) > usable[0] * 9 div 10 or
     int(base[1].float32 * scale) > usable[1] * 9 div 10)

proc windowScale*(window: ptr SDL_Window): float32 =
  ## The UI scale of `window`, accounting for the display and pixel density.
  uiScale(windowDisplayScale(window), SDL_GetWindowPixelDensity(window))

func firstWindowScale*(contentScale: float32; videoDriver: string): float32 =
  ## The UI scale of a window not made yet on a display of `contentScale`:
  ## that scale where windows are sized in pixels (Windows, X11), 1 where
  ## they are sized in points and the framebuffer takes the scale (Wayland,
  ## macOS: the pixel density is the content scale there).
  let pointBased = videoDriver in ["wayland", "cocoa"]
  uiScale(contentScale, if pointBased: contentScale else: 1)

proc primaryDisplayScale*(): float32 =
  ## The UI scale of the primary display, before any window exists
  ## (`firstWindowScale`).
  firstWindowScale(displayContentScale(SDL_GetPrimaryDisplay()),
    $SDL_GetCurrentVideoDriver())

var mainWindowId: SDL_WindowID

proc automaticPercent*(): int =
  ## The desktop's scale for the screen of the main window, in percent: what
  ## Window > Size > Automatic gives there.
  let window = SDL_GetWindowFromID(mainWindowId)
  int(round(100 * desktopContentScale(SDL_GetDisplayForWindow(window),
    SDL_GetWindowDisplayScale(window))))

proc pickedSize*(): UiSize {.inline.} =
  ## The size held on every screen (`pickSize`).
  picked

type
  MonitorInfo* = object
    ## The monitor a window is on, for physical scales (`core/scales`).
    name*: string            ## its name and size in pixels: what a calibration is kept under
    widthPx*, heightPx*: int ## its size in pixels
    displayScale*: float32   ## the system's display scale there (1 = 100 %)

proc windowOf(vp: ptr ImGuiViewport): ptr SDL_Window =
  ## The SDL window of a viewport. The SDL3 backend stores the SDL window id
  ## as the platform handle; without one (no multi-viewport support, e.g.
  ## Wayland) the viewport is the main window.
  let id = if vp.isNil or vp.PlatformHandle.isNil: mainWindowId
           else: SDL_WindowID(cast[uint](vp.PlatformHandle))
  SDL_GetWindowFromID(id)

proc viewportScale(vp: ptr ImGuiViewport): cfloat {.cdecl.} =
  ## ImGui's `Platform_GetWindowDpiScale`.
  let window = windowOf(vp)
  if window.isNil: 1 else: windowScale(window)

proc scaleKnown(display: SDL_DisplayID): bool =
  ## False while the desktop has still to tell `display`'s scale: SDL's own number stands in.
  result = true
  when defined(linux):
    if desktop.enabled and picked == uiAutomatic:
      result = sampleFor(display).accepted > 0 or
        not acceptsRatio(SDL_GetDisplayContentScale(display), desktop.gdk)

proc knownScale*(vp: ptr ImGuiViewport): float32 =
  ## The UI scale of the viewport's window; 0 until its screen's scale is known.
  if scaleKnown(SDL_GetDisplayForWindow(windowOf(vp))): viewportScale(vp) else: 0

proc knownScaleAt*(place: Rect): float32 =
  ## The UI scale of a window not made yet at `place` on the desktop; 0 until its screen's
  ## scale is known. A place on no screen counts to the nearest one.
  var bounds = SDL_Rect(x: cint(place.pos.x), y: cint(place.pos.y), w: cint(place.size.x),
    h: cint(place.size.y))
  let display = SDL_GetDisplayForRect(addr bounds)
  if scaleKnown(display):
    firstWindowScale(displayContentScale(display), $SDL_GetCurrentVideoDriver())
  else: 0

when defined(linux):
  func tracked(pixels: Vec2; scale: float32): Tracked =
    Tracked(pixels: pixels, points: vec2(pixels.x / scale, pixels.y / scale))

  func stands(t: Tracked; pixels: Vec2; scale: float32): bool =
    ## Whether nobody but the program has changed it, at the `scale` it was last seen at.
    result = pixels == t.pixels
    if not result and t.asked.isSome:
      # A desktop that works in whole points can report another pixel than it was asked for,
      # also after it has first reported the exact one.
      let asked = t.asked.get
      let point = ceil(scale)
      result = abs(pixels.x - asked.x) <= point and abs(pixels.y - asked.y) <= point

  func followed(t: Tracked; pixels: Vec2; scale: float32): Tracked =
    if t.stands(pixels, scale): Tracked(pixels: pixels, points: t.points, asked: t.asked)
    else: tracked(pixels, scale)

  func pixelsAt(sample: WindowSample; corner: Vec2; scale: float32): Rect =
    ## The window's own pixels at `scale` on a screen with its corner at `corner`.
    let (at, size) = (sample.place.points, sample.size.points)
    Rect(pos: vec2(corner.x + round(at.x * scale), corner.y + round(at.y * scale)),
      size: vec2(max(1'f32, round(size.x * scale)), max(1'f32, round(size.y * scale))))

  func awaitsScale(before: WindowSample; size: Vec2; known: bool): bool =
    ## Whether the window still has the size reckoned from points without its screen's scale;
    ## `known` when the screen has one by now.
    before.fromPoints and not known and
      (before.display == 0 or before.size.stands(size, before.scale))

  func resizeAction(before: WindowSample; pixels: Rect; scale: float32; flags: SDL_WindowFlags;
      buttonHeld: bool): ResizeAction =
    if scale == before.scale or not before.place.stands(pixels.pos, before.scale) or
        not before.size.stands(pixels.size, before.scale) or
        (flags and (SDL_WINDOW_MAXIMIZED or SDL_WINDOW_FULLSCREEN)) != 0:
      result = Keep
    elif (flags and (SDL_WINDOW_HIDDEN or SDL_WINDOW_MINIMIZED)) != 0 or buttonHeld:
      result = Wait
    else:
      result = Resize

  proc useNativePixels(vp: ptr ImGuiViewport) =
    # Read back SDL geometry this frame, even if its events arrive next frame.
    vp.PlatformRequestMove = true
    vp.PlatformRequestResize = true

  proc followWindow(window: ptr SDL_Window; vp: ptr ImGuiViewport; before: WindowSample;
      requests: var seq[ResizeRequest]): WindowSample =
    let display = SDL_GetDisplayForWindow(window)
    var bounds: SDL_Rect
    discard SDL_GetDisplayBounds(display, addr bounds)
    var x, y, w, h: cint
    discard SDL_GetWindowPosition(window, addr x, addr y)
    discard SDL_GetWindowSize(window, addr w, addr h)
    let pixels = rect(int(x - bounds.x), int(y - bounds.y), w.int, h.int)
    let scale = windowScale(window)
    let screen = sampleFor(display)
    let previous = if before.display == display: screen else: sampleFor(before.display)
    result = WindowSample(display: display, scale: scale, place: tracked(pixels.pos, scale),
      size: tracked(pixels.size, scale),
      fromPoints: before.awaitsScale(pixels.size, known = screen.accepted > 0))
    let detached = SDL_GetWindowID(window) != mainWindowId
    # The first scale a screen gets is no change: pixels from an earlier run are right for it.
    # An outside window has such pixels, or the user took it out: a new one opens inside.
    let keepsPixels = screen.first and not before.fromPoints
    if (detached or keepsPixels) and (screen.changed or previous.changed):
      # ImGui normally scales the windows of a viewport itself. For this frame an outside
      # window's rectangle comes from SDL, including any change the desktop has already made,
      # and what floats inside a main window that keeps its pixels keeps its own.
      vp.DpiScale = scale
    if screen.pending > 0 or previous.pending > 0:
      # Keep the screen and geometry from before the first sample throughout settling.
      if before.display != 0: result = before
    elif before.display == display:
      var action = Keep
      if (screen.changed and not keepsPixels) or (before.waiting and
          acceptsRatio(SDL_GetDisplayContentScale(display), desktop.gdk)):
        action = resizeAction(before, pixels, scale, SDL_GetWindowFlags(window),
          SDL_GetGlobalMouseState(nil, nil) != 0)
      case action
      of Keep:
        if scale == before.scale:
          # SDL can report size and position separately. An auto-sized dialog can change its
          # size as its content reflows while keeping the position we asked for.
          result.place = before.place.followed(pixels.pos, scale)
          result.size = before.size.followed(pixels.size, scale)
      of Wait:
        result = before
        result.waiting = true
        if detached and not igIsMouseDragging(ImGui_MouseButton_Left.cint, 0):
          # Content at the new scale can already have a larger minimum size.
          useNativePixels(vp)
      of Resize:
        # Keep the original points even if the request has to be rounded or fitted.
        result.place.points = before.place.points
        result.size.points = before.size.points
        var work: SDL_Rect
        if not SDL_GetDisplayUsableBounds(display, addr work): work = bounds
        let corner = vec2(bounds.x.float32, bounds.y.float32)
        let area = rect(work.x.int, work.y.int, work.w.int, work.h.int)
        let own = before.pixelsAt(corner, scale)
        let target = own.fitOnto(area)
        requests.add ResizeRequest(window: window, viewport: vp, scale: scale, corner: corner,
          work: area, target: target, broughtIn: target.pos != own.pos)

  func stacked(requests: openArray[ResizeRequest]): seq[seq[ResizeRequest]] =
    ## The windows brought in onto one spot together, every other one by itself.
    result = @[]
    for r in requests:
      var at = result.len
      if r.broughtIn:
        for i, stack in result:
          if stack[0].broughtIn and stack[0].target.pos == r.target.pos: at = i
      if at == result.len: result.add @[]
      result[at].add r

  func cascade(stack: var openArray[ResizeRequest]; step: float32) =
    ## Windows brought in onto one spot: each next one stands `step` further down and right.
    ## Where the screen ends before the last one, all of them go back up and left, as far as
    ## there is room.
    var over = vec2(0, 0)
    for i, r in stack:
      over.x = max(over.x, r.target.pos.x + r.target.size.x + i.float32 * step -
        r.work.pos.x - r.work.size.x)
      over.y = max(over.y, r.target.pos.y + r.target.size.y + i.float32 * step -
        r.work.pos.y - r.work.size.y)
    for i, r in stack.mpairs:
      r.target.pos.x = max(r.work.pos.x, r.target.pos.x + i.float32 * step - over.x)
      r.target.pos.y = max(r.work.pos.y, r.target.pos.y + i.float32 * step - over.y)

  proc send(r: ResizeRequest): bool =
    ## Asks the desktop for the window's new geometry, once. False when it stands there already.
    let sample = addr desktop.nextWindows[SDL_GetWindowID(r.window)]
    let place = vec2(r.target.pos.x - r.corner.x, r.target.pos.y - r.corner.y)
    result = place != sample.place.pixels or r.target.size != sample.size.pixels
    if result:
      sample.place.asked = some(place)
      sample.size.asked = some(r.target.size)
      discard SDL_SetWindowSize(r.window, cint(r.target.size.x), cint(r.target.size.y))
      discard SDL_SetWindowPosition(r.window, cint(r.target.pos.x), cint(r.target.pos.y))
      useNativePixels(r.viewport)

proc resizeDesktopWindows*(): bool =
  ## Samples native window rectangles and applies an accepted Xwayland output scale once.
  ## Returns true when a screen changed scale or the program requested new geometry.
  ## Call after SDL events, with the style at the main window's scale, and before the ImGui
  ## frame, even when the main window is hidden.
  result = false
  when defined(linux):
    if desktop.enabled:
      for index in desktop.displays:
        result = result or desktop.screens[index].sample.changed
      let viewports = igGetPlatformIO_Nil().Viewports
      let data = cast[ptr UncheckedArray[ptr ImGuiViewport]](viewports.Data)
      desktop.nextWindows.clear()
      var requests: seq[ResizeRequest] = @[]
      const transient = ImGui_ViewportFlags_NoFocusOnAppearing.cint or
        ImGui_ViewportFlags_NoFocusOnClick.cint
      for i in 0..<viewports.Size:
        let vp = data[i]
        if vp.PlatformHandle != nil and (vp.Flags and transient) != transient:
          let window = windowOf(vp)
          if window != nil:
            let id = SDL_GetWindowID(window)
            desktop.nextWindows[id] = followWindow(window, vp, desktop.windows.getOrDefault(id),
              requests)
      var stacks = stacked(requests)
      let style = igGetStyle()
      for stack in stacks.mitems:
        # The step is the height of ImGui's title bar at the windows' scale.
        stack.cascade(round(style.FontSizeBase * stack[0].scale) + 2 * style.FramePadding.y)
        for r in stack:
          if r.send: result = true
      swap(desktop.windows, desktop.nextWindows)

proc pickSize*(size: UiSize): bool =
  ## Holds `size` on every screen from the next frame; whether that is new. Windows
  ## keep their places and pixels: only what is in them changes. Call between frames,
  ## also before the first window.
  result = size != picked
  if result:
    picked = size
    if not igGetCurrentContext().isNil:
      # ImGui resizes the windows of a viewport whose scale it sees change.
      let viewports = igGetPlatformIO_Nil().Viewports
      let data = cast[ptr UncheckedArray[ptr ImGuiViewport]](viewports.Data)
      for i in 0..<viewports.Size:
        data[i].DpiScale = viewportScale(data[i])
    when defined(linux):
      # A resize still waiting for a change of the desktop's scale is not one of this size's.
      desktop.windows.clear()

proc monitorOf*(vp: ptr ImGuiViewport): MonitorInfo =
  ## The monitor viewport `vp` is on (the one holding most of it); a
  ## monitor named "display" at scale 1 when SDL cannot say.
  result = MonitorInfo(name: "display", displayScale: 1)
  let window = windowOf(vp)
  if window.isNil: return
  # Millimetres on the screen do not grow with a picked size: the desktop's own scale.
  let scale = desktopContentScale(SDL_GetDisplayForWindow(window),
    SDL_GetWindowDisplayScale(window))
  if scale > 0: result.displayScale = scale
  let display = SDL_GetDisplayForWindow(window)
  if display == 0: return
  let name = SDL_GetDisplayName(display)
  let mode = SDL_GetCurrentDisplayMode(display)
  if not mode.isNil:
    let density = if mode.pixel_density > 0: mode.pixel_density else: 1'f32
    result.widthPx = int(round(float32(mode.w) * density))
    result.heightPx = int(round(float32(mode.h) * density))
  result.name = (if name.isNil or name[0] == '\0': "display " & $display else: $name) &
    " " & $result.widthPx & "x" & $result.heightPx

proc installDpiScaling*(mainWindow: ptr SDL_Window; fromPoints: bool) =
  ## Turns on ImGui's per-viewport DPI handling, with the scale from
  ## `windowScale`. Call after `ImGui_ImplSDL3_InitForOpenGL`. A main window whose size was
  ## reckoned from points (`fromPoints`) also takes a scale the desktop tells only later;
  ## one with saved pixels keeps them.
  mainWindowId = SDL_GetWindowID(mainWindow)
  when defined(linux):
    desktop.windows[mainWindowId] = WindowSample(fromPoints: fromPoints)
  let io = igGetIO_Nil()
  io.ConfigDpiScaleFonts = true
  io.ConfigDpiScaleViewports = true
  igGetPlatformIO_Nil().Platform_GetWindowDpiScale = viewportScale

proc updateMonitorScales*() =
  ## Supplies DPI for viewports that do not have SDL windows yet. Call after
  ## the SDL backend refreshes its monitor list and before `igNewFrame`.
  var count: cint
  let ids = cast[ptr UncheckedArray[SDL_DisplayID]](SDL_GetDisplays(addr count))
  if not ids.isNil:
    defer: SDL_free(ids)
    let pointBased = $SDL_GetCurrentVideoDriver() in ["wayland", "cocoa"]
    let monitors = igGetPlatformIO_Nil().Monitors
    let data = cast[ptr UncheckedArray[ImGuiPlatformMonitor]](monitors.Data)
    for i in 0..<monitors.Size:
      # SDL stores the display's index in PlatformHandle, even when it skips a monitor.
      let index = cast[int](data[i].PlatformHandle)
      if index in 0..<count:
        let sdl = SDL_GetDisplayContentScale(ids[index])
        let scale = contentScale(ids[index], sdl)
        data[i].DpiScale = if scale == sdl: sdl
                           else: uiScale(scale, if pointBased: sdl else: 1)
