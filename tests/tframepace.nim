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
## Needs a display: the module sits with the window code.

import std/[monotimes, times]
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

proc main*() =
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
