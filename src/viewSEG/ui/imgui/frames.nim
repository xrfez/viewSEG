## The frames the OS draws around viewSEG's windows, in the theme's colours:
## `platform/chrome` on the main window and on every window Dear ImGui's
## SDL3 backend opens for a viewport. On Linux detached panels use borderless
## X11 utility windows so tiling desktops let them float.
## Focus queries ignore non-focusable windows, even if the OS activates them.
## The backend's `Platform_CreateWindow`
## is wrapped (`installFrames`), so each such window gets the look before it
## is first shown; `dressWindows` gives every open window a new look (a
## theme change, or the system's light/dark switch, after which SDL resets
## the title bar's mode itself). Frame theming applies on Windows. The count
## `dressed` says which windows were reached (tests).

from std/unicode import runes, isWhiteSpace, add
import sdl3_nim
import imguin/cimgui
import ../../core/geometry
import ../../platform/chrome
import ../../view/theme

{.compile: "framecontext.cpp".}
proc frameWindows(count: ptr cint; moving: ptr ptr ImGuiWindow): ptr UncheckedArray[ptr ImGuiWindow]
    {.cdecl, importc.}

func chromeRgb(c: Rgba): ChromeRgb = ChromeRgb(r: c.r, g: c.g, b: c.b)

func lookOf*(t: Theme): ChromeLook =
  ## The frame for theme `t`: dark when it is dark; the title bar in the
  ## colour of the menu bar just under it (`bar`), so the two read as one
  ## band; the title in the text colour; the border in the theme's. While
  ## another window is active, as Windows does with its own colours: the
  ## title in the secondary text colour (`text_dim`) and the border halfway
  ## to the bar.
  ChromeLook(dark: t.mode == tmDark, caption: chromeRgb(t.roles[rlBar]),
    captionText: chromeRgb(t.roles[rlText]), border: chromeRgb(t.roles[rlBorder]),
    inactiveText: chromeRgb(t.roles[rlTextDim]),
    inactiveBorder: chromeRgb(mix(t.roles[rlBorder], t.roles[rlBar], 0.5)))

const MaxOpened* = 256
  ## windows `opened` keeps: a long session makes menus and tooltips without end

type OpenedWindow* = object
  ## A viewport window as it was created (tests).
  viewportId*: ImGuiID ## ID for looking up the live viewport without keeping its pointer
  viewportFlags*: cint ## `ImGuiViewportFlags_*`
  sdlFlags*: uint64    ## `SDL_GetWindowFlags` once created
  parent*: bool        ## it has an SDL parent window
  x11UtilityHint*: bool
    ## SDL's X11 window type hint requested a utility window

const FullscreenStepFrames = 3

type
  FullscreenStep {.pure.} = enum
    Idle, RaisePanels, ActivateMain, RestorePointer
  FullscreenRaise = object
    wasFullscreen: bool
    framesLeft: int
    pointerBefore: Vec2
    wakeEvent: uint32

var fullscreenRaises: seq[SDL_WindowID] ## SDL raise requests in order (tests)
when defined(linux):
  var fullscreenRaise: FullscreenRaise

func fullscreenStep(s: var FullscreenRaise; fullscreen, buttonHeld: bool): FullscreenStep =
  result = Idle
  if not fullscreen:
    s.framesLeft = 0
    s.wasFullscreen = false
  elif not s.wasFullscreen:
    # A button held at the entry leaves it unseen: it is asked again until the release.
    if not buttonHeld:
      s.wasFullscreen = true
      result = RaisePanels
  elif s.framesLeft > 0:
    dec s.framesLeft
    case s.framesLeft
    of FullscreenStepFrames: result = ActivateMain
    of 0:
      if not buttonHeld: result = RestorePointer
    else: discard

func fullscreenPanel(mainDisplay, display: uint32; flags: uint64; transient: bool): bool =
  mainDisplay != 0 and display == mainDisplay and
    (flags and (SDL_WINDOW_HIDDEN or SDL_WINDOW_MINIMIZED)) == 0 and not transient

func fullscreenRaiseSupported(driver: cstring): bool =
  defined(linux) and driver == cstring("x11")

func shownFullscreen(flags: uint64): bool =
  (flags and (SDL_WINDOW_FULLSCREEN or SDL_WINDOW_HIDDEN)) == SDL_WINDOW_FULLSCREEN

const StartupLookMs = 150'u64
  ## how long after a window of the start's layout is made the one look at its screen is
  ## taken. Hyprland 0.57.2 reports where it put a new window 55 to 64 ms after the window
  ## is shown, and one move at 100, 150 and 250 ms held each time: this is more than twice
  ## the report's time, and the window is seen on the wrong screen for about 0.15 s.

type
  StartupPlacement = object
    ## A window the start's layout brought up outside, until the one look at its screen.
    handle: pointer  ## `PlatformHandle` of its viewport
    bounds: SDL_Rect ## where the layout has it
    madeAt: uint64   ## `StartupLook.clock`'s time at its creation, just before it is shown
  StartupLook = object
    ## The windows the start's layout brought up outside, and what the one look at each of
    ## them asks. The procs are the program's own unless a test replaces them.
    ofStart: bool ## the layout in force was loaded before the first frame
    placements: seq[StartupPlacement] ## the windows not yet looked at
    moves: int ## windows moved back since `installFrames` (tests)
    clock: proc (): uint64 {.cdecl.} ## milliseconds
    buttonHeld: proc (): bool {.nimcall.}
      ## whether a mouse button is down anywhere on the desktop
    display: proc (bounds: SDL_Rect): SDL_DisplayID {.nimcall.}
      ## the display `bounds` is on, 0 on none

func startupPlaced(driver: cstring; ofStart: bool; frame: cint; transient: bool): bool =
  ## Whether a window made now is one the start's layout placed, on a desktop where the look
  ## is taken. Dear ImGui makes those in the hidden draw or the first one shown.
  defined(linux) and driver == cstring("x11") and ofStart and frame <= 2 and not transient

proc mouseButtonHeld(): bool =
  # The desktop's answer: Dear ImGui misses a press outside viewSEG's windows.
  SDL_GetGlobalMouseState(nil, nil) != 0

proc displayOf(bounds: SDL_Rect): SDL_DisplayID =
  ## The display `bounds` is on, 0 when it is on none.
  result = 0
  let nearest = SDL_GetDisplayForRect(addr bounds)
  var display: SDL_Rect
  if SDL_GetDisplayBounds(nearest, addr display):
    # SDL names the nearest display for a rectangle that is on none.
    if SDL_HasRectIntersection(addr bounds, addr display):
      result = nearest

var startupLook = StartupLook(clock: SDL_GetTicks, buttonHeld: mouseButtonHeld,
  display: displayOf)

var
  look: ChromeLook
  haveLook = false
  version = UnknownVersion
  linuxDesktop = defined(linux)
  layoutFrames: int
  mainWindowId: SDL_WindowID
  backendCreate: proc (vp: ptr ImGuiViewport) {.cdecl.}
  backendFocus: proc (vp: ptr ImGuiViewport): bool {.cdecl.}
  backendSetTitle: proc (vp: ptr ImGuiViewport; title: cstring) {.cdecl.}
  dressed*: int              ## windows given a look since the start (tests)
  opened*: seq[OpenedWindow] ## the first `MaxOpened` windows the backend opened since a
                             ## test last cleared it (tests)
  mainFocusLost*: int        ## focus-lost events seen on the main window (tests)

proc hwndOf(window: ptr SDL_Window): pointer =
  ## The native handle of `window`; nil elsewhere than Windows.
  when defined(windows):
    SDL_GetPointerProperty(SDL_GetWindowProperties(window), SDL_PROP_WINDOW_WIN32_HWND_POINTER,
      nil)
  else:
    nil

proc windowOf(vp: ptr ImGuiViewport): ptr SDL_Window =
  ## The SDL window of a viewport: the backend keeps its id as the handle.
  if vp.isNil or vp.PlatformHandle.isNil: nil
  else: SDL_GetWindowFromID(SDL_WindowID(cast[uint](vp.PlatformHandle)))

func kindOf(vp: ptr ImGuiViewport): FrameKind =
  if (vp.Flags and ImGui_ViewportFlags_NoDecoration.cint) != 0: fkFrameless else: fkFramed

proc dress(window: ptr SDL_Window; kind: FrameKind; redraw: bool) =
  if window.isNil: return
  inc dressed
  let hwnd = hwndOf(window)
  let active = (SDL_GetWindowFlags(window) and SDL_WINDOW_INPUT_FOCUS) != 0
  discard applyChrome(hwnd, look, kind, version, redraw, active)
  if kind == fkFramed:
    discard setWindowIcons(hwnd)

proc noteOpened*(w: OpenedWindow) =
  ## Adds `w` to `opened` unless it already holds `MaxOpened` windows: only the tests
  ## read it, and the program makes a window for every menu and tooltip that spills out.
  if opened.len < MaxOpened: opened.add w

func isTransient(vp: ptr ImGuiViewport): bool =
  const noFocus = ImGui_ViewportFlags_NoFocusOnAppearing.cint or
    ImGui_ViewportFlags_NoFocusOnClick.cint
  (vp.Flags and noFocus) == noFocus

proc keepFocusOffPopups(vp: ptr ImGuiViewport; x11UtilityHint: bool) =
  ## A menu, popup or tooltip that spills out of its parent becomes a window of
  ## its own. Dear ImGui marks these `NoFocusOnAppearing` and `NoFocusOnClick`, but the
  ## SDL3 backend only honours the first, and only when it shows the window: the
  ## window manager may still activate it, and a compositor that dims inactive
  ## windows dims the one the pointer is working in. Such a window is made
  ## non-focusable so the parent can stay active. Dialogs and windows
  ## dragged out carry no such flag and take focus as before.
  let window = windowOf(vp)
  if window != nil:
    if isTransient(vp):
      discard SDL_SetWindowFocusable(window, false)
    noteOpened OpenedWindow(viewportId: vp.ID, viewportFlags: vp.Flags,
      sdlFlags: uint64(SDL_GetWindowFlags(window)), parent: SDL_GetWindowParent(window) != nil,
      x11UtilityHint: x11UtilityHint)

proc onCreateWindow(vp: ptr ImGuiViewport) {.cdecl.} =
  ## The backend's `Platform_CreateWindow`, then the look (the window is still
  ## hidden: the backend shows it later). A window the start's layout placed is remembered
  ## for `backOnOwnScreens`, unless a mouse button is held.
  var x11UtilityHint = false
  block:
    when defined(linux):
      const utilityType = "_NET_WM_WINDOW_TYPE_UTILITY"
      let utility = not isTransient(vp)
      if utility:
        discard SDL_SetHintWithPriority(SDL_HINT_X11_WINDOW_TYPE, utilityType, SDL_HINT_OVERRIDE)
      defer:
        if utility:
          discard SDL_ResetHint(SDL_HINT_X11_WINDOW_TYPE)
      x11UtilityHint = SDL_GetHint(SDL_HINT_X11_WINDOW_TYPE) == cstring(utilityType)
    backendCreate(vp)
  keepFocusOffPopups(vp, x11UtilityHint)
  if haveLook:
    dress(windowOf(vp), kindOf(vp), redraw = false)
  if startupPlaced(SDL_GetCurrentVideoDriver(), startupLook.ofStart, igGetFrameCount(),
      isTransient(vp)):
    # Asked last: the answer is the desktop's, and no menu or tooltip waits for it.
    if not startupLook.buttonHeld():
      startupLook.placements.add StartupPlacement(handle: vp.PlatformHandle,
        madeAt: startupLook.clock(), bounds: SDL_Rect(x: cint(vp.Pos.x), y: cint(vp.Pos.y),
          w: cint(vp.Size.x), h: cint(vp.Size.y)))

proc onGetWindowFocus(vp: ptr ImGuiViewport): bool {.cdecl.} =
  # On a display without a window manager even a non-focusable tip can get
  # keyboard focus. Following it on release clears the item pressed underneath.
  backendFocus(vp) and (SDL_GetWindowFlags(windowOf(vp)) and SDL_WINDOW_NOT_FOCUSABLE) == 0

func desktopTitle(title: string): string =
  ## Removes private-use glyphs and their following blanks from a UTF-8 title.
  ## Uses the app name if no text is left.
  result = newStringOfCap(title.len)
  var afterIcon = false
  for rune in title.runes:
    case rune.int
    of 0xE000..0xF8FF, 0xF0000..0xFFFFD, 0x100000..0x10FFFD:
      afterIcon = true
    else:
      if not afterIcon or not rune.isWhiteSpace:
        result.add rune
        afterIcon = false
  if result.len == 0:
    result = "viewSEG"

proc onSetWindowTitle(vp: ptr ImGuiViewport; title: cstring) {.cdecl.} =
  # Desktop fonts lack the icon glyphs that viewSEG draws in its own labels.
  let text = desktopTitle($title)
  backendSetTitle(vp, text.cstring)

proc keepViewportExpanded(vp: ptr ImGuiViewport) {.cdecl.} =
  let w = cast[ptr ImGuiViewportP](vp).Window
  if w != nil: # The main viewport has no owning ImGui window.
    # Begin selects the viewport before handling collapse. Once the platform
    # window shrinks, its resize event overwrites the window's full size.
    w.Flags = w.Flags or ImGui_WindowFlags_NoCollapse.cint
    if w.Collapsed:
      w.Collapsed = false
      # A drag can create the viewport late in Begin, after Size was set.
      w.Size = w.SizeFull
      igMarkIniSettingsDirty_WindowPtr(w)

proc installFrames*(mainWindow: ptr SDL_Window) =
  ## Wraps window creation, titles and focus queries for detached viewports.
  ## Detached windows stay expanded. Desktop titles use plain text, and only
  ## focusable windows can take Dear ImGui's platform focus. Call once, after
  ## `ImGui_ImplSDL3_InitForOpenGL` and before any viewport window is made:
  ## the backend's start opens none, and Dear ImGui reads this flag when a
  ## window's viewport is updated. Detached Linux panels are borderless X11 utility
  ## windows. On Windows and macOS detached panels get a system frame.
  igGetIO_Nil().ConfigViewportsNoDecoration = defined(linux)
  mainWindowId = SDL_GetWindowID(mainWindow)
  layoutFrames = 0
  startupLook.ofStart = false
  startupLook.placements.setLen(0)
  startupLook.moves = 0
  when defined(linux):
    fullscreenRaise = FullscreenRaise()
    if fullscreenRaiseSupported(SDL_GetCurrentVideoDriver()):
      fullscreenRaise.wakeEvent = SDL_RegisterEvents(1)
  version = windowsVersion()
  let pio = igGetPlatformIO_Nil()
  pio.Platform_OnChangedViewport = keepViewportExpanded
  if pio.Platform_CreateWindow != nil and pio.Platform_CreateWindow != onCreateWindow:
    backendCreate = pio.Platform_CreateWindow
    pio.Platform_CreateWindow = onCreateWindow
    backendFocus = pio.Platform_GetWindowFocus
    pio.Platform_GetWindowFocus = onGetWindowFocus
    backendSetTitle = pio.Platform_SetWindowTitle
    pio.Platform_SetWindowTitle = onSetWindowTitle

when defined(linux):
  proc requestFullscreenRaise(window: ptr SDL_Window) =
    if fullscreenRaises.len < MaxOpened:
      fullscreenRaises.add SDL_GetWindowID(window)
    discard SDL_RaiseWindow(window)

  proc raiseFullscreenPanels(main: ptr SDL_Window): bool =
    result = false
    let display = SDL_GetDisplayForWindow(main)
    let viewports = igGetPlatformIO_Nil().Viewports
    let vps = cast[ptr UncheckedArray[ptr ImGuiViewport]](viewports.Data)
    for i in 0..<viewports.Size:
      let vp = vps[i]
      let window = windowOf(vp)
      if window != nil and window != main:
        if fullscreenPanel(display, SDL_GetDisplayForWindow(window), SDL_GetWindowFlags(window),
            isTransient(vp)):
          requestFullscreenRaise(window)
          result = true

  proc keepFullscreenPanels(s: var FullscreenRaise; main: ptr SDL_Window) =
    # The saved layout's detached windows may still be opening in the hidden startup frame.
    let fullscreen = shownFullscreen(SDL_GetWindowFlags(main))
    var x, y: cfloat
    let buttonHeld = fullscreen and (not s.wasFullscreen or s.framesLeft > 0) and
      SDL_GetGlobalMouseState(addr x, addr y) != 0
    case fullscreenStep(s, fullscreen, buttonHeld)
    of Idle: discard
    of RaisePanels:
      if raiseFullscreenPanels(main):
        s.pointerBefore = vec2(x, y)
        # Give the desktop three frames to process each raise and any focus warp.
        s.framesLeft = 2 * FullscreenStepFrames
    of ActivateMain:
      requestFullscreenRaise(main)
    of RestorePointer:
      # Always: where a desktop puts the pointer with a raise cannot be told from here.
      discard SDL_WarpMouseGlobal(s.pointerBefore.x, s.pointerBefore.y)
    if s.framesLeft > 0:
      # A queued event keeps the frame loop awake for the remaining steps.
      var event = SDL_Event(type_field: s.wakeEvent)
      discard SDL_PushEvent(addr event)

proc windowsArranged*() =
  ## Let Dear ImGui merge windows at their saved positions on the first frame after a load.
  ## A layout loaded before the first frame is the start's, whose outside windows
  ## `keepDetachedViewports` looks at once; one loaded later ends that.
  layoutFrames = 1
  startupLook.ofStart = igGetFrameCount() == 0

proc backOnOwnScreens(s: var StartupLook) =
  ## Moves each window of the start's layout that the desktop put on another screen than the
  ## layout has it on back to its saved place, by Dear ImGui's own move, at the first call
  ## `StartupLookMs` after the window was made; no window is looked at twice. Dear ImGui
  ## follows the desktop before and after, so the two agree throughout. A layout loaded
  ## since the start, or a mouse button held at a call, ends it for every window.
  if not s.ofStart or s.buttonHeld():
    s.placements.setLen(0) # another layout or the user's hand has the windows now
  else:
    let now = s.clock()
    for i in countdown(s.placements.high, 0):
      let p = s.placements[i]
      if now - p.madeAt >= StartupLookMs:
        let vp = igFindViewportByPlatformHandle(p.handle)
        if vp == nil: # closed or docked since
          s.placements.del(i)
        # While a move event of the desktop's waits, Dear ImGui still has the old place: it
        # takes the new one in this frame, and the window is looked at in the next.
        elif not vp.PlatformRequestMove:
          let own = s.display(p.bounds)
          let stands = s.display(SDL_Rect(x: cint(vp.Pos.x), y: cint(vp.Pos.y),
            w: p.bounds.w, h: p.bounds.h))
          # A saved place on no screen is left to the layout's own off-screen check.
          if own != 0 and stands != own:
            inc s.moves
            igSetWindowPos_WindowPtr(cast[ptr ImGuiViewportP](vp).Window,
              ImVec2_c(x: cfloat(p.bounds.x), y: cfloat(p.bounds.y)), ImGui_Cond_Always.cint)
          s.placements.del(i)

proc pinOutsideWindows() =
  const noMerge = ImGui_ViewportFlags_NoAutoMerge.cint
  var count: cint
  var moving: ptr ImGuiWindow
  let windows = frameWindows(addr count, addr moving)
  let dragged = if moving != nil and igIsMouseDragging(ImGui_MouseButton_Left.cint, -1):
    moving.RootWindowDockTree
  else:
    nil
  for i in 0..<count:
    let w = windows[i]
    let root = w.RootWindowDockTree
    let vp = root.Viewport
    var flags = w.WindowClass.ViewportFlagsOverrideSet and not noMerge
    # A floating dock host takes its class from one of its tabs each frame.
    if layoutFrames == 0 and vp != nil:
      if vp.Window == root and root != dragged and not isTransient(addr vp.internal_ImGuiViewport):
        flags = flags or noMerge
    w.WindowClass.ViewportFlagsOverrideSet = flags
  layoutFrames = max(0, layoutFrames - 1)

proc keepDetachedViewports*() =
  ## On Linux, keeps outside windows separate until dragged back or rearranged.
  ## On other systems, Dear ImGui merges windows the main viewport fully covers.
  ## On Linux with X11, raises visible panels on the main window's display once on
  ## fullscreen entry, then returns focus to the main window and puts the pointer back
  ## where it was. A mouse button held at the entry delays all of it until the release.
  ## On Linux with X11, moves a window the start's layout brought up outside back to its
  ## saved place once, `StartupLookMs` after it was made, when the desktop put it on another
  ## screen; not after a mouse button was held or a layout was loaded.
  ## Call before Dear ImGui starts the frame and checks for viewport merges.
  when defined(linux):
    if fullscreenRaise.wakeEvent != 0:
      fullscreenRaise.keepFullscreenPanels(SDL_GetWindowFromID(mainWindowId))
  if startupLook.placements.len > 0: # no button is asked for once every window was looked at
    startupLook.backOnOwnScreens()
  if linuxDesktop:
    pinOutsideWindows()

proc dressWindows*(l: ChromeLook) =
  ## Gives the main window and every open viewport window the look `l`, and
  ## each window opened from now on. Main thread, between frames.
  look = l
  haveLook = true
  let main = SDL_GetWindowFromID(mainWindowId)
  dress(main, fkFramed, redraw = true)
  let pio = igGetPlatformIO_Nil()
  let mainVp = igGetMainViewport()
  if pio.Viewports.Data != nil:
    let vps = cast[ptr UncheckedArray[ptr ImGuiViewport]](pio.Viewports.Data)
    for i in 0 ..< pio.Viewports.Size.int:
      let vp = vps[i]
      if vp != mainVp:
        let w = windowOf(vp)
        if w != nil and w != main:
          dress(w, kindOf(vp), redraw = true)

proc followFocus*(windowId: uint32; active: bool) =
  ## A framed window became active or inactive (`SDL_EVENT_WINDOW_FOCUS_GAINED`
  ## and `..._LOST`): its title and border as Windows would show them.
  if not active and SDL_WindowID(windowId) == mainWindowId: inc mainFocusLost
  if not haveLook: return
  let window = SDL_GetWindowFromID(SDL_WindowID(windowId))
  if window.isNil: return
  var kind = fkFrameless
  if SDL_WindowID(windowId) == mainWindowId:
    kind = fkFramed
  else:
    let vp = igFindViewportByPlatformHandle(cast[pointer](uint(windowId)))
    if vp != nil: kind = kindOf(vp)
  if kind == fkFramed:
    inc dressed
    discard applyChrome(hwndOf(window), look, kind, version, active = active)

proc refreshIcons*() =
  ## The main window's icons again at its screen's size (after a DPI change).
  discard setWindowIcons(hwndOf(SDL_GetWindowFromID(mainWindowId)))

func framesNote*(v: WindowsVersion): string =
  ## What the frames can do on Windows `v`, for the log.
  if v.build == 0: "Window frames: Windows version unknown; every attribute is tried"
  elif v.build >= Windows11Build: "Window frames: Windows 11 (build " & $v.build &
    "): title bar in the theme's colours, rounded corners"
  elif v.build >= DarkModeBuild: "Window frames: Windows 10 (build " & $v.build &
    "): dark or light title bar as the theme; no caption colours before Windows 11"
  else: "Window frames: Windows build " & $v.build & " has no dark title bar"

proc windowsVersionNow*(): WindowsVersion =
  ## The version `installFrames` found (`UnknownVersion` elsewhere).
  version
