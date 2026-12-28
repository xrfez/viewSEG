## Creating the main window and filling a screen: where the window opens (the
## size asked for, the saved place, the primary screen) and what was corrected.
## `ui/imgui/app` calls these before it has any state.

import sdl3_nim
import ../../core/[geometry, log, screens, settings]
import dpi, windows

const
  defaultSize = (1280, 800) ## the first window size at 100 %

type
  MainPlace* = object
    ## Where the main window was opened, and what was corrected.
    window: ptr SDL_Window
    moved, fromPoints: bool
    note: string
    severity: Severity

func window*(place: MainPlace): ptr SDL_Window {.inline.} =
  ## The window SDL made, or nil when it made none.
  place.window

func moved*(place: MainPlace): bool {.inline.} =
  ## Not where the settings say: to be saved as it is now.
  place.moved

func fromPoints*(place: MainPlace): bool {.inline.} =
  ## Not opened with the pixels of a saved place: its size was reckoned from points.
  place.fromPoints

func note*(place: MainPlace): lent string {.inline.} =
  ## What was corrected, for the log; "" for nothing.
  place.note

func severity*(place: MainPlace): Severity {.inline.} =
  ## The level of `note` for the log: a warning when the saved place or size
  ## could not be kept.
  place.severity

proc screenCorner*(window: ptr SDL_Window): (int, int) =
  ## The top-left corner of the screen `window` is on.
  var b: SDL_Rect
  discard SDL_GetDisplayBounds(SDL_GetDisplayForWindow(window), addr b)
  (b.x.int, b.y.int)

proc fillScreen*(window: ptr SDL_Window; corner: (int, int)) =
  ## Makes `window` fullscreen on the screen with its top-left corner at `corner`, or on
  ## the primary screen when none is there. A window on another screen is moved first.
  var count: cint
  let displays = SDL_GetDisplays(addr count)
  if displays != nil:
    let ids = cast[ptr UncheckedArray[SDL_DisplayID]](displays)
    var screens: seq[Rect] = @[]
    var primary = 0
    for i in 0 ..< count.int:
      var b: SDL_Rect
      discard SDL_GetDisplayBounds(ids[i], addr b)
      if ids[i] == SDL_GetPrimaryDisplay(): primary = i
      screens.add rect(b.x.int, b.y.int, b.w.int, b.h.int)
    let i = screenCornered(vec2(float32(corner[0]), float32(corner[1])), screens, primary)
    var w, h: cint
    if i < screens.len and ids[i] != SDL_GetDisplayForWindow(window) and
        SDL_GetWindowSize(window, addr w, addr h):
      let at = vec2(float32(w), float32(h)).centredOn(screens[i])
      discard SDL_SetWindowPosition(window, cint(at.pos.x), cint(at.pos.y))
    SDL_free(displays)
  discard SDL_SetWindowFullscreen(window, true)

proc createMainWindow*(size: (int, int); placed: WindowPlacement; reset, hidden: bool): MainPlace =
  ## The main window: `size` (pixels at 100 %) when given; else where and as
  ## large as it was (`placed`) when a screen still holds its top edge (made
  ## to fit the screen it is on when no screen is that large); else, and
  ## with `reset` (`--reset-windows`), at the default size in the middle of
  ## the primary screen; at the default size where the desktop puts it when
  ## it was never saved, maximized when the primary screen is too small for
  ## it (`startsMaximized`).
  let flags = SDL_WINDOW_OPENGL or SDL_WINDOW_RESIZABLE or SDL_WINDOW_HIGH_PIXEL_DENSITY or
    (if hidden: SDL_WINDOW_HIDDEN else: 0)
  result = MainPlace(severity: sevInfo, fromPoints: true)
  let (screens, primary) = screensNow()
  let home = if primary >= 0: screens[primary] elif screens.len > 0: screens[0] else: Rect()
  let wanted = if size[0] > 0 and size[1] > 0: size else: defaultSize
  let (w, h) = scaledWindowSize(wanted, primaryDisplayScale(), (int(home.size.x),
    int(home.size.y)))
  var at = Rect()
  if size[0] <= 0 and (reset or placed.width > 0):
    let saved = rect(placed.x, placed.y, placed.width, placed.height)
    let (r, how) = if reset: (Rect(), spOffScreen) else: mainWindowAtStart(saved, screens)
    at = r
    result.fromPoints = r.size.x <= 0
    if reset:
      result.note = "Started with --reset-windows: the windows are as at a first start " &
        "(every window shown and docked), and the main window is on the primary screen at " &
        "its default size; the other settings are as they were."
    elif how == spOffScreen:
      result.note = "The main window's saved place (" & $placed.x & ", " & $placed.y & ", " &
        $placed.width & " × " & $placed.height & ") is off every screen (on a monitor " &
        "that is not there now?): it opens on the primary screen at its default size."
      result.severity = sevWarning
    elif how == spShrunk:
      result.note = "The main window's saved size (" & $placed.width & " × " &
        $placed.height & ") is larger than any screen: it opens at " & $int(r.size.x) &
        " × " & $int(r.size.y) & " on the screen it was on."
      result.severity = sevWarning
    if at.size.x <= 0 and home.size.x > 0:
      at = vec2(float32(w), float32(h)).centredOn(home)
    result.moved = how != spKept or reset
  if at.size.x > 0:
    # Hidden until it is in place, so it does not jump.
    result.window = SDL_CreateWindow("viewSEG", cint(at.size.x), cint(at.size.y),
      flags or SDL_WINDOW_HIDDEN)
    if result.window != nil:
      discard SDL_SetWindowPosition(result.window, cint(at.pos.x), cint(at.pos.y))
      if placed.maximized and not result.moved: discard SDL_MaximizeWindow(result.window)
      if not hidden: discard SDL_ShowWindow(result.window)
  elif size[0] <= 0 and startsMaximized(wanted, primaryDisplayScale(),
      (int(home.size.x), int(home.size.y))):
    # A small screen (or a large scale): the whole of it, as Windows
    # programs open there; restored, the window is `w` x `h`.
    result.window = SDL_CreateWindow("viewSEG", w.cint, h.cint, flags or SDL_WINDOW_MAXIMIZED)
  else:
    result.window = SDL_CreateWindow("viewSEG", w.cint, h.cint, flags)
