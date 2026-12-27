## Paces drawing to the display refresh and slows drawing when idle.
##
## Outside viewports switch the main window from vsync to a frame deadline.
## Window > Draw less often when idle controls the longer, interruptible wait.

import std/[math, monotimes, options, times]
import sdl3_nim
import imguin/cimgui
import ../../core/state
import ../../remote/control
import shell

const
  IdleBeforeSlow* = 500 ## quiet for this long, in milliseconds, before drawing slows
  IdleFrameMs* = 200    ## about five frames a second
  WakeSliceMs* = 16     ## how often a wait looks for mail and an agent command

type
  PaceAsk* = object  ## Activity and quiet time for the toolkit-free decision.
    settingOn*: bool ## the user has not switched idle drawing off
    driven*: bool    ## a test hook runs the frames
    asleep*: bool    ## minimized, hidden, or the start is still opening
    event*: bool     ## an SDL event is waiting
    job*: bool       ## a job is running, queued, or has ended and not been taken
    mail*: bool      ## the inbox holds something not yet taken
    agent*: bool     ## an agent command is waiting
    popup*: bool     ## a popup or a menu is open
    tooltip*: bool   ## a tooltip is counting down or showing
    drag*: bool      ## a drag, a press, or a window being moved
    textInput*: bool ## text is being typed (the caret blinks)
    animation*: bool ## a control is active, or something on screen is moving
    idleMs*: int     ## milliseconds since the last activity

  PaceClock* = object ## Quiet interval for one run of the frame loop.
    last: MonoTime
    started: bool
    redraw: bool      # restart the quiet interval once the change has been drawn

  RefreshClock* = object ## Refresh period and most recent frame start for one run.
    period, started: uint64
    outsideHz: seq[float32]
    vsyncOff: bool       # the interval SDL last took is 0; a run starts at 1

const Concealed = SDL_WINDOW_HIDDEN or SDL_WINDOW_MINIMIZED

func knownRefresh(hz: float32): float32 =
  if hz in 20'f32..1000'f32: hz else: 60'f32

func refreshPeriodNs*(outsideHz: openArray[float32]; mainHz: Option[float32]): uint64 =
  ## Returns the period of the fastest shown window's display, rounded up to
  ## nanoseconds. A rate outside 20 to 1000 Hz counts as 60 Hz. An absent main
  ## window contributes no rate. With no outside windows, returns 0 to use the
  ## main window's vsync.
  if outsideHz.len > 0:
    var fastest = mainHz.map(knownRefresh).get(0'f32)
    for hz in outsideHz:
      fastest = max(fastest, knownRefresh(hz))
    result = uint64(ceil(1_000_000_000'f64 / fastest.float64))

func refreshWaitNs*(started, now, period: uint64; driven: bool): uint64 =
  ## Returns the time left in the period, in nanoseconds, from the previous
  ## actual frame start, or zero for a driven frame. `now` is at or after
  ## `started` on the same clock.
  let elapsed = now - started
  if not driven and elapsed < period:
    result = period - elapsed

func outsideShown*(clock: RefreshClock): bool {.inline.} =
  ## Whether the last viewport scan found a shown window besides the main one.
  clock.outsideHz.len > 0

proc displayHz(window: ptr SDL_Window): float32 =
  let mode = SDL_GetCurrentDisplayMode(SDL_GetDisplayForWindow(window))
  if mode != nil:
    result = mode.refresh_rate

proc followWindows*(clock: var RefreshClock; window: ptr SDL_Window): bool =
  ## Updates the swap interval on a change and returns whether an outside
  ## viewport is shown. An interval SDL refuses is tried again at the next call;
  ## until vsync is back, the last deadline stays. The main window's GL context
  ## must be current.
  clock.outsideHz.setLen(0)
  let viewports = igGetPlatformIO_Nil().Viewports
  let vps = cast[ptr UncheckedArray[ptr ImGuiViewport]](viewports.Data)
  for i in 1..<viewports.Size.int: # Dear ImGui puts the main viewport first.
    let handle = vps[i].PlatformHandle # SDL3 stores the SDL window ID here.
    if handle != nil:
      let other = SDL_GetWindowFromID(SDL_WindowID(cast[uint](handle)))
      if (SDL_GetWindowFlags(other) and Concealed) == 0:
        clock.outsideHz.add displayHz(other)
  var mainHz = none(float32)
  if clock.outsideShown and (SDL_GetWindowFlags(window) and
      (Concealed or SDL_WINDOW_OCCLUDED)) == 0:
    mainHz = some(displayHz(window))
  result = clock.outsideShown
  if result != clock.vsyncOff and SDL_GL_SetSwapInterval(cint(not result)):
    clock.vsyncOff = result
  if result or not clock.vsyncOff:
    clock.period = refreshPeriodNs(clock.outsideHz, mainHz)

proc holdRefresh*(clock: var RefreshClock; driven: bool) =
  ## Caps the frame rate while outside windows are shown, and after them until
  ## vsync is back. Driven tests bypass the delay. Each new start sets the next
  ## deadline, including a late start.
  let now = SDL_GetTicksNS()
  let left = refreshWaitNs(clock.started, now, clock.period, driven)
  if left > 0:
    SDL_DelayPrecise(left)
    clock.started = SDL_GetTicksNS()
  else:
    clock.started = now

func frameWait*(ask: PaceAsk): int =
  ## How long to wait before the next frame, in milliseconds. 0 draws at once.
  if not ask.settingOn or ask.driven or ask.asleep: return 0
  if ask.event or ask.job or ask.mail or ask.agent or ask.popup or ask.tooltip or
      ask.drag or ask.textInput or ask.animation:
    return 0
  if ask.idleMs < IdleBeforeSlow: return 0
  IdleFrameMs

proc note(clock: var PaceClock; now: MonoTime) =
  clock.last = now
  clock.started = true

proc quietMs(clock: PaceClock; now: MonoTime): int =
  if not clock.started: return 0
  int((now - clock.last).inMilliseconds)

proc paceMs*(clock: var PaceClock; ask: PaceAsk; now: MonoTime): int =
  ## `frameWait` for `ask`, keeping `clock`. Activity, or idle drawing being
  ## off, starts the quiet time over.
  if not ask.settingOn or ask.driven or ask.asleep:
    clock = PaceClock()
    return 0
  let busy = ask.event or ask.job or ask.mail or ask.agent or ask.popup or
    ask.tooltip or ask.drag or ask.textInput or ask.animation
  if busy or clock.redraw or not clock.started: clock.note(now)
  clock.redraw = busy
  var a = ask
  a.idleMs = clock.quietMs(now)
  frameWait(a)

proc eventsWaiting(): bool {.inline.} =
  SDL_HasEvents(SDL_EVENT_FIRST.uint32, SDL_EVENT_LAST.uint32)

proc delivered*(clock: var PaceClock; changed = true) {.inline.} =
  ## Includes work that arrived between the last wake check and the frame's
  ## poll or inbox drain. Start counting quiet time after this frame.
  clock.redraw = clock.redraw or changed

proc holdFrame(clock: var PaceClock; ms: int; wake: proc (): bool) =
  # Waits up to `ms` milliseconds without taking an event. Checks for other
  # work between short waits. Only the frame loop consumes events.
  let start = getMonoTime()
  var left = ms
  while left > 0:
    if wake() or SDL_WaitEventTimeout(nil, cint(min(left, WakeSliceMs))):
      clock.note(getMonoTime())
      clock.delivered()
      break
    left = ms - int((getMonoTime() - start).inMilliseconds)
  # A timed-out slice can leave SDL's end-of-poll marker ahead of a new
  # event. Finish that poll cycle without taking the event.
  discard SDL_PollEvent(nil)

proc readLive(ask: var PaceAsk) =
  if igGetCurrentContext() == nil: return
  let ctx = igGetCurrentContext()
  let io = igGetIO_Nil()
  ask.popup = igIsPopupOpen_Str(nil, ImGui_PopupFlags_AnyPopup.cint)
  let style = igGetStyle()
  let delay = max(style.HoverDelayShort, style.HoverDelayNormal)
  ask.tooltip = delay > 0 and ctx.HoveredId != 0 and ctx.HoveredIdTimer > 0 and
    ctx.HoveredIdTimer < delay
  ask.drag = igIsMouseDragging(0, -1'f32) or igGetDragDropPayload() != nil or
    ctx.MovingWindow != nil or igIsAnyMouseDown()
  ask.textInput = io.WantTextInput
  ask.animation = igIsAnyItemActive() or io.WantTextInput

# The GUI test installs this on the UI thread only for the duration of its
# run. It can post work after the initial probes, inside a real idle wait.
var onIdleProbe {.threadvar.}: proc (core: var AppState; agent: AgentControl;
  window: ptr SDL_Window) {.closure.}

proc holdPace*(clock: var PaceClock; core: var AppState; agent: var AgentControl;
    window: ptr SDL_Window; driven: bool; outside = false) =
  ## Waits before the next frame when nothing is changing, unless `driven`
  ## (a test hook runs the frames). If the main window is minimized or hidden,
  ## wait only when there is an `outside` window on show. Off skips all window
  ## and queue probes.
  wakeWhenWaiting(core.settings.idleDraw and not driven)
  if not core.settings.idleDraw or driven:
    clock = PaceClock()
    return
  let flags = SDL_GetWindowFlags(window)
  let asleep = not outside and (flags and Concealed) != 0
  var ask = PaceAsk(settingOn: true, asleep: asleep,
    event: eventsWaiting(), job: core.jobBusy, mail: core.mailWaiting,
    agent: agent.callsWaiting)
  ask.readLive()
  let ms = clock.paceMs(ask, getMonoTime())
  if ms <= 0: return
  let state = addr core
  let control = addr agent
  clock.holdFrame(ms, proc (): bool =
    if onIdleProbe != nil: onIdleProbe(state[], control[], window)
    result = state[].mailWaiting or control[].callsWaiting or state[].jobBusy)
