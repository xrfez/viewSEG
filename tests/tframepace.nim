## The idle-drawing decision (`ui/imgui/framepace`): how long to wait before
## the next frame.
##
## Quiet for half a second waits about a fifth of a second (five frames a
## second). Any of the things that should bring the full rate back waits
## nothing. The setting off, a test hook driving the frames, and a minimized
## window wait nothing. The clock starts the quiet time over on activity,
## and does not start it while idle drawing is off.
##
## Seen to fail: with the idle wait forced to 0, "idle did not slow"; with
## activity ignored, "event did not bring the full rate back".
## With the refresh period forced to 0, the fastest outside screen did not
## set the period. Removing SDL_DelayPrecise ended the wait before its deadline.
## With any rate above 0 taken, "a rate of 0.5 was used". With the interval
## remembered whether or not SDL took it, "a refused interval 0 was not tried
## again". With the deadline dropped at once, "no vsync and no deadline".
##
## Taking and requeuing the first event reversed keys and drops and lost the
## theme and window changes. A timed-out slice also left a poll boundary
## ahead of the next event, delaying it a frame. Without restarting on
## delivery or after a long draw, the next frame waited again. Ignoring
## the command just applied failed "command still needs drawing".
##
## Moving the off switch below the probes left SDL's invalid window error.
## Without framepace the app used to fail to compile at the UI state import.
## Ignoring the deadline probed a zero wait. Calling an absent probe crashed
## the ordinary wait. Removing holdPace's wakeWhenWaiting call failed "off still
## signalled SDL" (idle drawing off must not push wake events).
## Needs a display: the module sits with the window code.

import std/[assertions, importutils, monotimes, options, times]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/state
import viewSEG/remote/control
import viewSEG/ui/imgui/framepace {.all.}
import viewSEG/ui/imgui/shell

proc ask(idleMs: int; on = true): PaceAsk =
  PaceAsk(settingOn: on, idleMs: idleMs)

proc busy(name: string): PaceAsk =
  result = PaceAsk(settingOn: true, idleMs: IdleBeforeSlow)
  case name
  of "event": result.event = true
  of "job": result.job = true
  of "mail": result.mail = true
  of "agent": result.agent = true
  of "popup": result.popup = true
  of "tooltip": result.tooltip = true
  of "drag": result.drag = true
  of "text": result.textInput = true
  of "animation": result.animation = true
  else: doAssert false, name

proc checkQueue() =
  doAssert SDL_Init(SDL_INIT_EVENTS)
  defer: SDL_Quit_proc()
  var failures: seq[string] = @[]
  proc check(name: string; kinds: seq[SDL_EventType]) =
    var probes = 0
    var clock: PaceClock
    clock.holdFrame(IdleFrameMs, proc (): bool =
      inc probes
      if probes == 2: # a timeout has already pumped the queue
        for kind in kinds:
          var event = SDL_Event(type_field: kind.uint32)
          doAssert SDL_PushEvent(addr event)
      result = probes > 2)
    var event: SDL_Event
    var got, expected: seq[uint32] = @[]
    for kind in kinds: expected.add kind.uint32
    while SDL_PollEvent(addr event):
      got.add event.type_field
    if probes != 2 or got != expected:
      failures.add name & " got " & $got & " after " & $probes & " probes"
    while SDL_PollEvent(addr event): discard
  check("key", @[SDL_EVENT_KEY_DOWN, SDL_EVENT_KEY_UP])
  check("drop", @[SDL_EVENT_DROP_FILE, SDL_EVENT_DROP_COMPLETE])
  check("theme", @[SDL_EVENT_SYSTEM_THEME_CHANGED])
  check("expose", @[SDL_EVENT_WINDOW_EXPOSED])
  check("move", @[SDL_EVENT_WINDOW_MOVED])
  doAssert failures.len == 0, $failures

proc main*() =
  block refreshPeriod:
    doAssert refreshPeriodNs([], some(144'f32)) == 0, "main alone should use vsync"
    doAssert refreshPeriodNs([60'f32, 144'f32], some(120'f32)) == 6_944_445,
      "fastest outside screen did not set the period"
    doAssert refreshPeriodNs([60'f32], some(120'f32)) == 8_333_334,
      "faster main screen did not set the period"
    doAssert refreshPeriodNs([50'f32], none(float32)) == 20_000_000,
      "concealed main screen contributed to the period"
    doAssert refreshPeriodNs([0'f32], none(float32)) == 16_666_667,
      "unknown refresh did not use 60 Hz"
    doAssert refreshPeriodNs([50'f32], some(0'f32)) == 16_666_667,
      "unknown main refresh did not use 60 Hz"

    for hz in [-60'f32, 0.5, 19.9, 1000.5, Inf, NaN]:
      doAssert refreshPeriodNs([hz], none(float32)) == 16_666_667, "a rate of " & $hz & " was used"
    doAssert refreshPeriodNs([20'f32], none(float32)) == 50_000_000, "20 Hz was not used"
    doAssert refreshPeriodNs([1000'f32], none(float32)) == 1_000_000, "1000 Hz was not used"

  block refreshDeadline:
    doAssert refreshWaitNs(20, 25, 16, false) == 11, "refresh wait did not count frame work"
    doAssert refreshWaitNs(20, 55, 16, false) == 0, "a late frame still waited"
    doAssert refreshWaitNs(55, 60, 16, false) == 11, "a late frame shortened the next period"
    doAssert refreshWaitNs(20, 25, 16, true) == 0, "a driven frame still waited"

  block unrealizedViewport:
    let context = igCreateContext(nil)
    defer: igDestroyContext(context)
    let platform = igGetPlatformIO_Nil()
    let previous = platform.Viewports
    var pending: ImGuiViewport
    var viewports = [igGetMainViewport(), addr pending]
    platform.Viewports.Data = addr viewports[0]
    platform.Viewports.Size = viewports.len.cint
    defer: platform.Viewports = previous
    discard SDL_ClearError()
    var clock: RefreshClock
    doAssert not clock.followWindows(nil), "a viewport without a window disabled vsync"
    doAssert SDL_GetError().len == 0, "main-only pacing queried SDL for a display"
    doAssert displayHz(nil) == 0, "a missing display mode did not report an unknown rate"

  block refusedInterval:
    when defined(linux):
      # Xvfb's GLX has no swap control. EGL reports the interval SDL sets.
      doAssert SDL_SetHint(SDL_HINT_VIDEO_FORCE_EGL, "1")
      defer: discard SDL_ResetHint(SDL_HINT_VIDEO_FORCE_EGL)
    doAssert SDL_Init(SDL_INIT_VIDEO), $SDL_GetError()
    defer: SDL_Quit_proc()
    let window = SDL_CreateWindow("main", 64, 64, SDL_WINDOW_OPENGL)
    let outside = SDL_CreateWindow("outside", 64, 64, SDL_WindowFlags(0))
    doAssert window != nil and outside != nil, $SDL_GetError()
    defer:
      SDL_DestroyWindow(outside)
      SDL_DestroyWindow(window)
    let gl = SDL_GL_CreateContext(window)
    doAssert gl != nil, $SDL_GetError()
    defer: discard SDL_GL_DestroyContext(gl)
    let context = igCreateContext(nil)
    defer: igDestroyContext(context)
    let platform = igGetPlatformIO_Nil()
    let previous = platform.Viewports
    var other = ImGuiViewport(PlatformHandle: cast[pointer](SDL_GetWindowID(outside).uint))
    var viewports = [igGetMainViewport(), addr other]
    platform.Viewports.Data = addr viewports[0]
    defer: platform.Viewports = previous

    privateAccess(RefreshClock)
    var clock: RefreshClock
    proc follow(windows: int; current: bool): bool =
      # SDL refuses an interval while no context is current.
      doAssert SDL_GL_MakeCurrent(window, if current: gl else: nil), $SDL_GetError()
      platform.Viewports.Size = windows.cint
      result = clock.followWindows(window)
    proc interval(): cint =
      doAssert SDL_GL_GetSwapInterval(addr result), $SDL_GetError()

    doAssert SDL_GL_SetSwapInterval(1), $SDL_GetError()
    doAssert follow(2, current = false) and clock.period > 0
    doAssert follow(2, current = true)
    doAssert interval() == 0, "a refused interval 0 was not tried again"
    doAssert not follow(1, current = false), "no outside window, yet one was shown"
    doAssert not clock.outsideShown, "the clock kept an outside window"
    doAssert clock.period > 0, "no vsync and no deadline"
    doAssert not follow(1, current = true)
    doAssert interval() == 1, "a refused interval 1 was not tried again"
    doAssert clock.period == 0, "vsync and a deadline"

  block preciseWait:
    privateAccess(RefreshClock)
    let started = SDL_GetTicksNS()
    var clock = RefreshClock(started: started, period: 10_000_000)
    clock.holdRefresh(false)
    doAssert clock.started >= started + clock.period, "the software wait ended before deadline"

  checkQueue()
  block quietWaits:
    doAssert frameWait(ask(IdleBeforeSlow - 1)) == 0, "still inside the half second"
    doAssert frameWait(ask(IdleBeforeSlow)) == IdleFrameMs, "idle did not slow"
    doAssert frameWait(ask(10_000)) == IdleFrameMs

  block activityDrawsAtOnce:
    for name in ["event", "job", "mail", "agent", "popup", "tooltip", "drag", "text",
        "animation"]:
      doAssert frameWait(busy(name)) == 0, name & " did not bring the full rate back"

  block offIsFullRate:
    doAssert frameWait(ask(10_000, on = false)) == 0, "off still waited"
    doAssert frameWait(PaceAsk(settingOn: true, driven: true, idleMs: 10_000)) == 0
    doAssert frameWait(PaceAsk(settingOn: true, asleep: true, idleMs: 10_000)) == 0

  block theClock:
    var clock: PaceClock
    let t0 = getMonoTime()
    let quiet = PaceAsk(settingOn: true)
    doAssert clock.paceMs(quiet, t0) == 0, "the first quiet moment waited"
    doAssert clock.paceMs(quiet, t0 + initDuration(milliseconds = IdleBeforeSlow - 1)) == 0
    doAssert clock.paceMs(quiet, t0 + initDuration(milliseconds = IdleBeforeSlow)) == IdleFrameMs
    doAssert clock.paceMs(busy("job"), t0 + initDuration(milliseconds = 5_000)) == 0
    doAssert clock.paceMs(quiet, t0 + initDuration(milliseconds = 5_000)) == 0,
      "a job did not start the quiet time over"
    var off: PaceClock
    discard off.paceMs(PaceAsk(settingOn: false), t0)
    doAssert off.paceMs(quiet, t0 + initDuration(milliseconds = 10_000)) == 0,
      "turning it on did not start the quiet time over"

  block expired:
    var clock: PaceClock
    var checked = false
    clock.holdFrame(0, proc (): bool =
      checked = true
      result = true)
    doAssert not checked, "probed a zero wait"

  block ordinaryWait:
    doAssert SDL_Init(SDL_INIT_EVENTS)
    defer: SDL_Quit_proc()
    var core = initAppState()
    defer: core.shutdown()
    var agent: AgentControl
    var clock: PaceClock
    discard clock.paceMs(ask(0), getMonoTime() - initDuration(seconds = 1))
    clock.holdPace(core, agent, nil, false)
    doAssert clock.paceMs(ask(0), getMonoTime()) == IdleFrameMs, "timeout counted as activity"

  block disabledSkipsProbes:
    var core = initAppState()
    defer: core.shutdown()
    core.apply Command(kind: ckIdleDraw, idleDraw: false)
    var agent: AgentControl
    var clock: PaceClock
    let now = getMonoTime()
    discard clock.paceMs(ask(0), now)
    discard SDL_ClearError()
    clock.holdPace(core, agent, nil, false)
    doAssert SDL_GetError().len == 0, "off probed the window"
    doAssert clock.paceMs(ask(0), now + initDuration(seconds = 2)) == 0, "off kept idle time"

  block afterDelivery:
    let quiet = ask(0)
    let before = getMonoTime() - initDuration(seconds = 2)
    var clock: PaceClock
    discard clock.paceMs(quiet, before)
    let start = getMonoTime()
    var checks = 0
    clock.holdFrame(IdleFrameMs, proc (): bool =
      inc checks
      result = true)
    doAssert checks == 1
    doAssert clock.quietMs(start) <= 0, "idle at delivery"
    doAssert clock.paceMs(quiet, getMonoTime()) == 0, "waited again after delivery"

  block lateMail:
    var clock: PaceClock
    let before = getMonoTime()
    discard clock.paceMs(ask(0), before)
    clock.delivered()
    clock.delivered(false)
    doAssert clock.paceMs(ask(0), before + initDuration(seconds = 1)) == 0, "late mail"

  block appliedAfterDrawing:
    privateAccess(AgentControl)
    var control: AgentControl
    doAssert not control.callsWaiting
    control.frame = 1
    control.commandFrame = control.frame
    doAssert control.callsWaiting, "command still needs drawing"
    inc control.frame
    doAssert not control.callsWaiting, "command already drawn"

  block afterDrawing:
    let before = getMonoTime()
    for name in ["agent", "mail", "job", "event"]:
      var clock: PaceClock
      discard clock.paceMs(busy(name), before)
      let drawn = before + initDuration(seconds = 1)
      doAssert clock.paceMs(ask(0), drawn) == 0, "waited after drawing " & name
      doAssert clock.paceMs(ask(0), drawn + initDuration(milliseconds = IdleBeforeSlow)) ==
        IdleFrameMs, "stayed awake after " & name

  block shellWakeFollowsSetting:
    doAssert SDL_Init(SDL_INIT_EVENTS)
    defer: SDL_Quit_proc()
    var core = initAppState()
    defer: core.shutdown()
    var agent: AgentControl
    var clock: PaceClock
    proc signalled(): bool =
      result = eventsWaiting()
      var event: SDL_Event
      while SDL_PollEvent(addr event): discard
    core.apply Command(kind: ckIdleDraw, idleDraw: false)
    clock.holdPace(core, agent, nil, false)
    postShellEvent(ShellEvent(kind: seCancelled, dialog: dkOpenFile))
    doAssert not signalled(), "off still signalled SDL"
    doAssert pollShellEvents().len == 1, "off lost the shell event"
    core.apply Command(kind: ckIdleDraw, idleDraw: true)
    clock.holdPace(core, agent, nil, false)
    postShellEvent(ShellEvent(kind: seCancelled, dialog: dkOpenFile))
    doAssert signalled(), "on did not signal SDL"
    doAssert pollShellEvents().len == 1, "on lost the shell event"

  echo "tframepace: ok"

when isMainModule:
  main()
