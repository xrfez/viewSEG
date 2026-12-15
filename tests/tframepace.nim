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
##
## Taking and requeuing the first event reversed keys and drops and lost the
## theme and window changes. A timed-out slice also left a poll boundary
## ahead of the next event, delaying it a frame.
##
## Needs a display: the module sits with the window code.

import std/[assertions, monotimes, times]
import sdl3_nim
import viewSEG/ui/imgui/framepace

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
    holdFrame(IdleFrameMs, proc (): bool =
      inc probes
      if probes == 2: # a timeout has already pumped the queue
        for kind in kinds:
          var event = SDL_Event(type_field: kind.uint32)
          doAssert SDL_PushEvent(addr event)
      result = false)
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

  echo "tframepace: ok"

when isMainModule:
  main()
