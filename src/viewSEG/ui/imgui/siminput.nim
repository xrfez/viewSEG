## Test input for the main window: the keys, pointer moves, button presses,
## wheel turns, typed text and dropped files a GUI test leaves during a frame,
## handed to SDL at the start of a later one. `SimInput` keeps its fields to
## itself; `ui/imgui/app` holds one, its `FrameInfo` procs (`moveMouse`,
## `pressMouse`, `scrollWheel`, `pressKey`, `typeText`, `dropPaths`) queue
## through these routines with the main window, and its frame loop calls
## `deliverInput`. The user's own input never passes here.

import std/[monotimes, os, sequtils, strutils, times]
import sdl3_nim
import imguin/cimgui
import ../../core/geometry

type
  SimKey* = enum
    ## Keys a test can press (`pressKey`).
    skEquals, skMinus, skKeypadPlus, skKeypadMinus, skLeft, skRight, skUp, skDown,
    skBackspace, skZero, skEscape, skEnter, skCtrl, skShift, skAlt, skTab, skHome, skEnd,
    skPageUp, skPageDown, skW, skG, skR, skK, skZ, skLeftBracket, skRightBracket, skM, skY, skP, skF,
    skF1, skE, skQ, skF2, skSpace

  SimMod* = enum
    ## Modifier keys held with a pressed key (`pressKey`).
    smCtrl, smShift, smAlt

  QueuedInput = object
    ## A test event waiting for a frame. `owned` is an index into `SimInput.typed`
    ## when the event's text points there; -1 otherwise. The pointer is filled
    ## in at delivery, so a later `typed.add` cannot dangle it.
    ev: SDL_Event
    owned: int

  SimInput* = object
    ## Test input waiting for a frame, and the text its events point at.
    typed: seq[string] ## text events pushed by `typeText`, kept until the end
    pendingInput: seq[QueuedInput]
      ## test input left this frame (`moveMouse`, `pressMouse`, `scrollWheel`,
      ## `pressKey`, `typeText`, `dropPaths`). Delivered through one button
      ## change a frame, so a press and a release left together are each seen,
      ## and a key released after the click is not seen before it
    pressHeld: bool ## a test press waits for the window under the pointer (`deliverInput`)
    pressHeldSince: MonoTime

const PressHoldLimit = initDuration(milliseconds = 500)
  ## The longest a test press waits for the window under the pointer.

func holds(v: ptr ImGuiViewport; p: ImVec2_c): bool =
  p.x >= v.Pos.x and p.y >= v.Pos.y and p.x < v.Pos.x + v.Size.x and p.y < v.Pos.y + v.Size.y

proc viewportUnder(p: ImVec2_c): ptr ImGuiViewport =
  ## The viewport that takes input at `p` (desktop coordinates): the last made of those that
  ## hold it, as a popup's own window lies over the one it opened from; the main one otherwise.
  result = igGetMainViewport()
  let all = igGetPlatformIO_Nil().Viewports
  for i in 0 ..< all.Size.int:
    let v = cast[ptr UncheckedArray[ptr ImGuiViewport]](all.Data)[i]
    if (v.Flags and ImGui_ViewportFlags_NoInputs.cint) == 0 and v.holds(p): result = v

proc pointerSettled(ev: SDL_Event): bool =
  ## The window Dear ImGui takes for the one under the pointer is the one under the press
  ## `ev`. With viewports the SDL backend learns that window from the system's enter event,
  ## which a warped pointer gets a frame or more after a test's own events: a press sent before
  ## it lands in the window the pointer left, outside every item there, and closes the open
  ## popups (a submenu in a window of its own, say). A real pointer enters a window before it
  ## can press in it.
  let io = igGetIO_Nil()
  if (io.ConfigFlags and ImGui_ConfigFlags_ViewportsEnable.cint) == 0 or
      (io.BackendFlags and ImGui_BackendFlags_HasMouseHoveredViewport.cint) == 0:
    return true
  let main = igGetMainViewport()
  let reported = igFindViewportByID(io.MouseHoveredViewport)
  if reported != nil and (reported.Flags and ImGui_ViewportFlags_NoInputs.cint) != 0:
    return true # ignored by Dear ImGui, which then finds the window itself
  reported == viewportUnder(ImVec2_c(x: main.Pos.x + ev.button.x, y: main.Pos.y + ev.button.y))

proc frameSleepMs*(): int =
  ## `VIEWSEG_FRAME_SLEEP_MS`: a test slows each frame without loading the
  ## CPU. Unset, or not a number: 0.
  let v = getEnv("VIEWSEG_FRAME_SLEEP_MS")
  if v.len == 0: return 0
  try: parseInt(v)
  except ValueError: 0

proc deliverInput*(sim: var SimInput) =
  ## Hands the window the input a test queued, through one button change.
  ## A press and a release left in the same frame are each seen by a frame:
  ## together, the release cancels the press and the click is lost. Nothing
  ## after that button is handed over this frame, so a key released after the
  ## click is still held when the click is taken. A press waits (at most
  ## `PressHoldLimit`) until the window under the pointer is known (`pointerSettled`).
  ## Call it once a frame, before SDL's events are polled; a queued press reads
  ## Dear ImGui's viewports, so its context must be current.
  var n = 0
  var sent = false
  while n < sim.pendingInput.len:
    if sent: break
    if sim.pendingInput[n].ev.type_field == SDL_EVENT_MOUSE_BUTTON_DOWN.uint32 and
        not pointerSettled(sim.pendingInput[n].ev):
      let now = getMonoTime()
      if not sim.pressHeld:
        sim.pressHeld = true
        sim.pressHeldSince = now
      if now - sim.pressHeldSince < PressHoldLimit: break
    var ev = sim.pendingInput[n].ev
    let owned = sim.pendingInput[n].owned
    if owned >= 0:
      let s = sim.typed[owned].cstring
      if ev.type_field == SDL_EVENT_TEXT_INPUT.uint32: ev.text.text = s
      elif ev.type_field == SDL_EVENT_DROP_FILE.uint32: ev.drop.data = s
    discard SDL_PushEvent(addr ev)
    let kind = ev.type_field
    inc n
    if kind == SDL_EVENT_MOUSE_BUTTON_DOWN.uint32: sim.pressHeld = false
    if kind == SDL_EVENT_MOUSE_BUTTON_DOWN.uint32 or
        kind == SDL_EVENT_MOUSE_BUTTON_UP.uint32:
      sent = true
  if n > 0: sim.pendingInput.delete(0 ..< n)

func waiting*(sim: SimInput): bool {.inline.} =
  ## Whether queued input still waits for a frame (`deliverInput`).
  sim.pendingInput.len > 0

proc moveMouse*(sim: var SimInput; w: ptr SDL_Window; at: Vec2) =
  ## Moves the mouse pointer to `at` (framebuffer pixels from `w`'s top-left
  ## corner) now, which gives `w` the mouse focus, and queues the motion the
  ## UI sees from the next frame.
  let density = SDL_GetWindowPixelDensity(w)
  let (x, y) = (at.x / density, at.y / density)
  SDL_WarpMouseInWindow(w, x, y) # gives the window the mouse focus
  var ev: SDL_Event
  ev.motion = SDL_MouseMotionEvent(type_field: SDL_EVENT_MOUSE_MOTION,
    windowID: SDL_GetWindowID(w), x: x, y: y)
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)

proc pressMouse*(sim: var SimInput; w: ptr SDL_Window; at: Vec2; down: bool; button = 1) =
  ## Queues a press (`down`) or release of a mouse button (1 left, 2 middle,
  ## 3 right) at `at` (framebuffer pixels from `w`'s top-left corner). A press
  ## and a release left in one frame are delivered on two frames (`deliverInput`).
  let density = SDL_GetWindowPixelDensity(w)
  let (x, y) = (at.x / density, at.y / density)
  var ev: SDL_Event
  ev.button = SDL_MouseButtonEvent(type_field: (if down: SDL_EVENT_MOUSE_BUTTON_DOWN
    else: SDL_EVENT_MOUSE_BUTTON_UP), windowID: SDL_GetWindowID(w), button: uint8(button),
    down: down, clicks: 1, x: x, y: y)
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)

proc scrollWheel*(sim: var SimInput; w: ptr SDL_Window; at: Vec2; notches: float32;
    sideways = 0'f32) =
  ## Queues a turn of the mouse wheel by `notches` (up is positive) and
  ## sideways (right is positive) with the pointer at `at` (framebuffer pixels
  ## from `w`'s top-left corner). The event carries no modifiers: the frame
  ## that handles it reads those the last `pressKey` event left with the toolkit.
  let density = SDL_GetWindowPixelDensity(w)
  var ev: SDL_Event
  ev.wheel = SDL_MouseWheelEvent(type_field: SDL_EVENT_MOUSE_WHEEL, windowID: SDL_GetWindowID(w),
    x: sideways, y: notches, direction: SDL_MOUSEWHEEL_NORMAL, mouse_x: at.x / density,
    mouse_y: at.y / density, integer_x: int32(sideways), integer_y: int32(notches))
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)

proc pressKey*(sim: var SimInput; w: ptr SDL_Window; key: SimKey; down: bool;
    mods: set[SimMod] = {}) =
  ## Queues a press (`down`) or release of `key` in `w` with `mods` held, as
  ## the keyboard would. Queued with the pointer, so a key released after a
  ## click is still held when the click is taken.
  const scancodes: array[SimKey, SDL_Scancode] = [SDL_SCANCODE_EQUALS, SDL_SCANCODE_MINUS,
    SDL_SCANCODE_KP_PLUS, SDL_SCANCODE_KP_MINUS, SDL_SCANCODE_LEFT, SDL_SCANCODE_RIGHT,
    SDL_SCANCODE_UP, SDL_SCANCODE_DOWN, SDL_SCANCODE_BACKSPACE, SDL_SCANCODE_0,
    SDL_SCANCODE_ESCAPE, SDL_SCANCODE_RETURN, SDL_SCANCODE_LCTRL, SDL_SCANCODE_LSHIFT,
    SDL_SCANCODE_LALT, SDL_SCANCODE_TAB, SDL_SCANCODE_HOME, SDL_SCANCODE_END,
    SDL_SCANCODE_PAGEUP, SDL_SCANCODE_PAGEDOWN, SDL_SCANCODE_W, SDL_SCANCODE_G, SDL_SCANCODE_R,
    SDL_SCANCODE_K, SDL_SCANCODE_Z, SDL_SCANCODE_LEFTBRACKET, SDL_SCANCODE_RIGHTBRACKET,
    SDL_SCANCODE_M, SDL_SCANCODE_Y, SDL_SCANCODE_P, SDL_SCANCODE_F, SDL_SCANCODE_F1,
    SDL_SCANCODE_E, SDL_SCANCODE_Q, SDL_SCANCODE_F2, SDL_SCANCODE_SPACE]
  var m = 0'u16
  if smCtrl in mods: m = m or uint16(SDL_KMOD_LCTRL)
  if smShift in mods: m = m or uint16(SDL_KMOD_LSHIFT)
  if smAlt in mods: m = m or uint16(SDL_KMOD_LALT)
  var ev: SDL_Event
  ev.key = SDL_KeyboardEvent(type_field: (if down: SDL_EVENT_KEY_DOWN else: SDL_EVENT_KEY_UP),
    windowID: SDL_GetWindowID(w), scancode: scancodes[key],
    key: SDL_GetKeyFromScancode(scancodes[key], SDL_Keymod(m), true), mod_field: SDL_Keymod(m),
    down: down)
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)

proc typeText*(sim: var SimInput; w: ptr SDL_Window; text: string) =
  ## Queues `text` as text input to `w`, for the item that has the keyboard.
  ## The text is kept until `sim` goes, for the event points at it.
  sim.typed.add text # the event points at it, filled in at delivery
  var ev: SDL_Event
  ev.text = SDL_TextInputEvent(type_field: SDL_EVENT_TEXT_INPUT, windowID: SDL_GetWindowID(w))
  sim.pendingInput.add QueuedInput(ev: ev, owned: sim.typed.high)

proc dropPaths*(sim: var SimInput; w: ptr SDL_Window; paths: openArray[string];
    at = vec2(-1, -1)) =
  ## Queues a drop of `paths` (files or folders) on `w`, as a file manager
  ## would, with the pointer at `at` (framebuffer pixels from `w`'s top-left
  ## corner; the default is nowhere on the window): a begin, one event a path
  ## and a complete. The paths are kept until `sim` goes, for the events point
  ## at them.
  let density = SDL_GetWindowPixelDensity(w)
  let (x, y) = (at.x / density, at.y / density)
  var ev: SDL_Event
  ev.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_BEGIN, windowID: SDL_GetWindowID(w))
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)
  for p in paths:
    sim.typed.add p # the event points at it, filled in at delivery
    ev.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_FILE, windowID: SDL_GetWindowID(w),
      x: x, y: y)
    sim.pendingInput.add QueuedInput(ev: ev, owned: sim.typed.high)
  ev.drop = SDL_DropEvent(type_field: SDL_EVENT_DROP_COMPLETE, windowID: SDL_GetWindowID(w))
  sim.pendingInput.add QueuedInput(ev: ev, owned: -1)
