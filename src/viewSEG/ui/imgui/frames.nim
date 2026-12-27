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
  ## hidden: the backend shows it later).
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

proc installFrames*(mainWindow: ptr SDL_Window) =
  ## Wraps window creation, titles and focus queries for detached viewports.
  ## Desktop titles use plain text, and only focusable windows can take
  ## Dear ImGui's platform focus. Call once, after
  ## `ImGui_ImplSDL3_InitForOpenGL` and before any viewport window is made:
  ## the backend's start opens none, and Dear ImGui reads this flag when a
  ## window's viewport is updated. Detached Linux panels are borderless X11 utility
  ## windows. On Windows and macOS detached panels get a system frame.
  igGetIO_Nil().ConfigViewportsNoDecoration = defined(linux)
  mainWindowId = SDL_GetWindowID(mainWindow)
  layoutFrames = 0
  when defined(linux):
    fullscreenRaise = FullscreenRaise()
    if fullscreenRaiseSupported(SDL_GetCurrentVideoDriver()):
      fullscreenRaise.wakeEvent = SDL_RegisterEvents(1)
  version = windowsVersion()
  let pio = igGetPlatformIO_Nil()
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
  layoutFrames = 1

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
  ## Call before Dear ImGui starts the frame and checks for viewport merges.
  when defined(linux):
    if fullscreenRaise.wakeEvent != 0:
      fullscreenRaise.keepFullscreenPanels(SDL_GetWindowFromID(mainWindowId))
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
