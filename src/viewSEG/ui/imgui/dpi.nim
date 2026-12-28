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

import std/math
import sdl3_nim
import imguin/cimgui
when defined(linux):
  import std/[monotimes, os, strutils, tables, times]
  import ../../core/[geometry, screens]
  from ../../core/numbertext import parseFloatGuarded
  import ../../platform/waylandscreens

  type
    ScaleSample = object
      accepted, pending: float32
      since: MonoTime

    ScreenScale = object
      id: SDL_DisplayID
      name: string
      sample: ScaleSample
      changed: bool

    WindowSample = object
      display: SDL_DisplayID
      pixels, requested, reference: Rect
      scale, positionScale, sizeScale: float32
      waiting: bool

    ResizeAction {.pure.} = enum
      Keep, Wait, Resize

    ScaleResize = object
      action: ResizeAction
      pixels: Rect

    DesktopScale = object
      enabled: bool
      gdk: float32
      source: WaylandScreens
      screens: seq[ScreenScale]
      displays: seq[int] # the order used by the ImGui SDL backend
      windows, nextWindows: Table[SDL_WindowID, WindowSample]

  var desktop: DesktopScale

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
      let before = effectiveScale(screen.sample, sdl, desktop.gdk)
      screen.sample = scaleSample(screen.sample, pixels, points, now, initial)
      screen.changed = effectiveScale(screen.sample, sdl, desktop.gdk) != before

  proc screenFor(display: SDL_DisplayID): ScreenScale =
    result = ScreenScale()
    for index in desktop.displays:
      let screen = desktop.screens[index]
      if screen.id == display:
        return screen

  proc desktopScale(display: SDL_DisplayID; sdl: float32): float32 =
    effectiveScale(screenFor(display).sample, sdl, desktop.gdk)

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

proc displayContentScale*(display: SDL_DisplayID): float32 =
  ## The effective content scale for a display, falling back to SDL.
  result = SDL_GetDisplayContentScale(display)
  when defined(linux):
    if desktop.enabled:
      result = desktopScale(display, result)

proc windowDisplayScale(window: ptr SDL_Window): float32 =
  result = SDL_GetWindowDisplayScale(window)
  when defined(linux):
    if desktop.enabled:
      result = desktopScale(SDL_GetDisplayForWindow(window), result)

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

when defined(linux):
  func scaledPixels(r: Rect; corner: Vec2; positionRatio, sizeRatio: float32): Rect =
    Rect(
      pos: vec2(corner.x + round((r.pos.x - corner.x) * positionRatio),
        corner.y + round((r.pos.y - corner.y) * positionRatio)),
      size: vec2(max(1'f32, round(r.size.x * sizeRatio)), max(1'f32, round(r.size.y * sizeRatio)))
    )

  func resizeForScale(oldScale, newScale: float32; corner: Vec2; before, current: Rect;
      flags: SDL_WindowFlags; buttonHeld: bool): ScaleResize =
    result = ScaleResize(action: Keep)
    if oldScale != newScale and before == current and
        (flags and (SDL_WINDOW_MAXIMIZED or SDL_WINDOW_FULLSCREEN)) == 0:
      if (flags and (SDL_WINDOW_HIDDEN or SDL_WINDOW_MINIMIZED)) != 0 or buttonHeld:
        result.action = Wait
      else:
        let ratio = newScale / oldScale
        result = ScaleResize(action: Resize, pixels: scaledPixels(before, corner, ratio, ratio))

  proc useNativePixels(vp: ptr ImGuiViewport) =
    # Read back SDL geometry this frame, even if its events arrive next frame.
    vp.PlatformRequestMove = true
    vp.PlatformRequestResize = true

  proc followWindow(window: ptr SDL_Window; vp: ptr ImGuiViewport; before: WindowSample;
      display: SDL_DisplayID; changed: var bool): WindowSample =
    var x, y, w, h: cint
    discard SDL_GetWindowPosition(window, addr x, addr y)
    discard SDL_GetWindowSize(window, addr w, addr h)
    let pixels = rect(x.int, y.int, w.int, h.int)
    let scale = windowScale(window)
    result = WindowSample(display: display, pixels: pixels, scale: scale,
      reference: pixels, positionScale: scale, sizeScale: scale)
    let detached = SDL_GetWindowID(window) != mainWindowId
    let screen = screenFor(display)
    let previous = if before.display == display: screen else: screenFor(before.display)
    if detached and (screen.changed or previous.changed):
      # ImGui normally scales an owned viewport's window itself. For this frame its rectangle
      # comes from SDL, including any change the desktop has already made.
      vp.DpiScale = scale
    if screen.sample.pending > 0 or previous.sample.pending > 0:
      # Keep the screen and geometry from before the first sample throughout settling.
      if before.display != 0: result = before
    elif before.display == display:
      if screen.changed or (before.waiting and
          acceptsRatio(SDL_GetDisplayContentScale(display), desktop.gdk)):
        let flags = SDL_GetWindowFlags(window)
        var bounds: SDL_Rect
        if SDL_GetDisplayBounds(display, addr bounds):
          let corner = vec2(bounds.x.float32, bounds.y.float32)
          let buttonHeld = SDL_GetGlobalMouseState(nil, nil) != 0
          let plan = resizeForScale(before.scale, scale, corner, before.pixels, pixels, flags,
            buttonHeld)
          case plan.action
          of Keep: discard
          of Wait:
            result = before
            result.waiting = true
            if detached and not igIsMouseDragging(ImGui_MouseButton_Left.cint, 0):
              # Content at the new scale can already have a larger minimum size.
              useNativePixels(vp)
          of Resize:
            # Keep the original points even if the request has to be rounded or fitted.
            result.reference = before.reference
            result.positionScale = before.positionScale
            result.sizeScale = before.sizeScale
            var target = plan.pixels
            if before.reference != before.pixels or before.positionScale != before.scale or
                before.sizeScale != before.scale:
              target = scaledPixels(before.reference, corner, scale / before.positionScale,
                scale / before.sizeScale)
            var work: SDL_Rect
            if not SDL_GetDisplayUsableBounds(display, addr work): work = bounds
            target = target.fitOnto(rect(work.x.int, work.y.int, work.w.int, work.h.int))
            result.requested = target
            if target != pixels:
              discard SDL_SetWindowSize(window, cint(target.size.x), cint(target.size.y))
              discard SDL_SetWindowPosition(window, cint(target.pos.x), cint(target.pos.y))
              useNativePixels(vp)
              changed = true
      elif scale == before.scale:
        # SDL can report size and position separately. An auto-sized dialog can change its
        # size as its content reflows while keeping the position we asked for.
        if pixels.pos == before.pixels.pos or pixels.pos == before.requested.pos:
          result.reference.pos = before.reference.pos
          result.positionScale = before.positionScale
          result.requested.pos = before.requested.pos
        if pixels.size == before.pixels.size or pixels.size == before.requested.size:
          result.reference.size = before.reference.size
          result.sizeScale = before.sizeScale
          result.requested.size = before.requested.size

proc resizeDesktopWindows*(): bool =
  ## Samples native window rectangles and applies an accepted Xwayland output scale once.
  ## Returns true when a screen changed scale or the program requested new geometry.
  ## Call after SDL events and before the ImGui frame, even when the main window is hidden.
  result = false
  when defined(linux):
    if desktop.enabled:
      for index in desktop.displays:
        result = result or desktop.screens[index].changed
      let viewports = igGetPlatformIO_Nil().Viewports
      let data = cast[ptr UncheckedArray[ptr ImGuiViewport]](viewports.Data)
      desktop.nextWindows.clear()
      const transient = ImGui_ViewportFlags_NoFocusOnAppearing.cint or
        ImGui_ViewportFlags_NoFocusOnClick.cint
      for i in 0..<viewports.Size:
        let vp = data[i]
        if vp.PlatformHandle != nil and (vp.Flags and transient) != transient:
          let window = windowOf(vp)
          if window != nil:
            let id = SDL_GetWindowID(window)
            let display = SDL_GetDisplayForWindow(window)
            let before = desktop.windows.getOrDefault(id)
            desktop.nextWindows[id] = followWindow(window, vp, before, display, result)
      swap(desktop.windows, desktop.nextWindows)

proc monitorOf*(vp: ptr ImGuiViewport): MonitorInfo =
  ## The monitor viewport `vp` is on (the one holding most of it); a
  ## monitor named "display" at scale 1 when SDL cannot say.
  result = MonitorInfo(name: "display", displayScale: 1)
  let window = windowOf(vp)
  if window.isNil: return
  let scale = windowDisplayScale(window)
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

proc installDpiScaling*(mainWindow: ptr SDL_Window) =
  ## Turns on ImGui's per-viewport DPI handling, with the scale from
  ## `windowScale`. Call after `ImGui_ImplSDL3_InitForOpenGL`.
  mainWindowId = SDL_GetWindowID(mainWindow)
  let io = igGetIO_Nil()
  io.ConfigDpiScaleFonts = true
  io.ConfigDpiScaleViewports = true
  igGetPlatformIO_Nil().Platform_GetWindowDpiScale = viewportScale

proc updateMonitorScales*() =
  ## Supplies DPI for viewports that do not have SDL windows yet. Call after
  ## the SDL backend refreshes its monitor list and before `igNewFrame`.
  when defined(linux):
    if desktop.enabled:
      let monitors = igGetPlatformIO_Nil().Monitors
      let data = cast[ptr UncheckedArray[ImGuiPlatformMonitor]](monitors.Data)
      for i in 0..<monitors.Size:
        # SDL stores the display's index in PlatformHandle, even when it skips a monitor.
        let index = cast[int](data[i].PlatformHandle)
        if index in 0..<desktop.displays.len:
          let screen = desktop.screens[desktop.displays[index]]
          let sdl = SDL_GetDisplayContentScale(screen.id)
          let scale = effectiveScale(screen.sample, sdl, desktop.gdk)
          data[i].DpiScale = if scale == sdl: sdl else: uiScale(scale, 1)
