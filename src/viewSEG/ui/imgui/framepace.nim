## How long the frame loop waits when nothing is changing.
##
## `frameWait` is the decision, and it uses no toolkit: given what is live and
## how long it has been quiet, how many milliseconds to wait before the next
## frame. `holdFrame` does that wait, and an input event ends it at once.
## Removing this module and the one call that uses it puts the old loop back.

import std/[monotimes, os, strutils, times]
import sdl3_nim
import imguin/cimgui

const
  IdleBeforeSlow* = 500 ## quiet for this long, in milliseconds, before drawing slows
  IdleFrameMs* = 200    ## about five frames a second
  WakeSliceMs* = 16     ## how often a wait looks for mail and an agent command

type
  PaceAsk* = object
    ## What `frameWait` is told. A flag set means that thing is live.
    settingOn*: bool ## the user has not switched idle drawing off
    driven*: bool    ## a test hook runs the frames
    asleep*: bool    ## minimized, hidden, or the start is still opening
    event*: bool     ## an input event is waiting
    job*: bool       ## a job is running, queued, or has ended and not been taken
    mail*: bool      ## the inbox holds something not yet taken
    agent*: bool     ## an agent command is waiting
    popup*: bool     ## a popup or a menu is open
    tooltip*: bool   ## a tooltip is counting down or showing
    drag*: bool      ## a drag, a press, or a window being moved
    textInput*: bool ## text is being typed (the caret blinks)
    animation*: bool ## a control is active, or something on screen is moving
    idleMs*: int     ## milliseconds since the last activity

  PaceClock* = object
    ## When the last activity was. Not started until idle drawing is on.
    last: MonoTime
    started: bool

  LivePace* = object
    ## What the toolkit says is live this moment.
    popup*, tooltip*, drag*, textInput*, animation*: bool

func frameWait*(ask: PaceAsk): int =
  ## How long to wait before the next frame, in milliseconds. 0 draws at once.
  if not ask.settingOn or ask.driven or ask.asleep: return 0
  if ask.event or ask.job or ask.mail or ask.agent or ask.popup or ask.tooltip or
      ask.drag or ask.textInput or ask.animation:
    return 0
  if ask.idleMs < IdleBeforeSlow: return 0
  IdleFrameMs

proc note*(clock: var PaceClock; now: MonoTime) =
  clock.last = now
  clock.started = true

proc quietMs*(clock: PaceClock; now: MonoTime): int =
  if not clock.started: return 0
  int((now - clock.last).inMilliseconds)

proc paceMs*(clock: var PaceClock; ask: PaceAsk; now: MonoTime): int =
  ## `frameWait` for `ask`, keeping `clock`. Activity, or idle drawing being
  ## off, starts the quiet time over.
  if not ask.settingOn or ask.driven or ask.asleep:
    clock.started = false
    return 0
  let busy = ask.event or ask.job or ask.mail or ask.agent or ask.popup or
    ask.tooltip or ask.drag or ask.textInput or ask.animation
  if busy or not clock.started: clock.note(now)
  var a = ask
  a.idleMs = clock.quietMs(now)
  frameWait(a)

proc userEvent(kind: uint32): bool =
  ## Something the user did, or a window change that should redraw at once.
  ## Exposed and the poll sentinel are not: a wait pumps those itself.
  kind == uint32(SDL_EVENT_QUIT) or
    kind in uint32(SDL_EVENT_KEY_DOWN) .. uint32(SDL_EVENT_MOUSE_WHEEL) or
    kind in uint32(SDL_EVENT_WINDOW_MOVED) .. uint32(SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED) or
    kind in uint32(SDL_EVENT_WINDOW_MINIMIZED) .. uint32(SDL_EVENT_WINDOW_CLOSE_REQUESTED) or
    kind == uint32(SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED) or
    kind in uint32(SDL_EVENT_DROP_FILE) .. uint32(SDL_EVENT_DROP_POSITION)

proc eventsWaiting*(): bool =
  ## A user event is in the queue, not yet taken.
  SDL_HasEvents(uint32(SDL_EVENT_QUIT), uint32(SDL_EVENT_QUIT)) or
    SDL_HasEvents(uint32(SDL_EVENT_KEY_DOWN), uint32(SDL_EVENT_MOUSE_WHEEL)) or
    SDL_HasEvents(uint32(SDL_EVENT_WINDOW_MOVED),
      uint32(SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED)) or
    SDL_HasEvents(uint32(SDL_EVENT_WINDOW_MINIMIZED),
      uint32(SDL_EVENT_WINDOW_CLOSE_REQUESTED)) or
    SDL_HasEvents(uint32(SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED),
      uint32(SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED)) or
    SDL_HasEvents(uint32(SDL_EVENT_DROP_FILE), uint32(SDL_EVENT_DROP_POSITION))

proc holdFrame*(ms: int; wake: proc (): bool) =
  ## Waits up to `ms` milliseconds. A user event ends the wait at once.
  ## `wake` is looked at every few milliseconds, so mail and an agent command
  ## are not held for the whole wait. Never a blind sleep. The event pointer
  ## must be real: a nil one returns at once.
  if ms <= 0: return
  let start = getMonoTime()
  while true:
    let gone = int((getMonoTime() - start).inMilliseconds)
    if gone >= ms: return
    if wake(): return
    var ev: SDL_Event
    let slice = min(ms - gone, WakeSliceMs)
    if not SDL_WaitEventTimeout(addr ev, cint(slice)): continue
    if not userEvent(ev.type_field): continue
    discard SDL_PushEvent(addr ev)
    return

proc frameSleepMs*(): int =
  ## `VIEWSEG_FRAME_SLEEP_MS`: a test slows each frame without loading the
  ## CPU. Unset, or not a number: 0.
  let v = getEnv("VIEWSEG_FRAME_SLEEP_MS")
  if v.len == 0: return 0
  try: parseInt(v)
  except ValueError: 0

proc livePace*(): LivePace =
  ## What is live in the toolkit, or nothing when it has no context yet.
  if igGetCurrentContext() == nil: return
  let ctx = igGetCurrentContext()
  let io = igGetIO_Nil()
  result.popup = igIsPopupOpen_Str(nil, ImGui_PopupFlags_AnyPopup.cint)
  let style = igGetStyle()
  let delay = max(style.HoverDelayShort, style.HoverDelayNormal)
  result.tooltip = delay > 0 and ctx.HoveredId != 0 and ctx.HoveredIdTimer > 0 and
    ctx.HoveredIdTimer < delay
  result.drag = igIsMouseDragging(0, -1'f32) or igGetDragDropPayload() != nil or
    ctx.MovingWindow != nil or igIsAnyMouseDown()
  result.textInput = io.WantTextInput
  result.animation = igIsAnyItemActive() or io.WantTextInput
