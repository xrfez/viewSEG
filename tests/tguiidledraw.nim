## Idle drawing in the running frontend.
##
## With the setting on, two idle seconds draw a few frames, not one a
## refresh. A key, a posted message and a job's progress are each drawn
## within one frame interval of happening, not after an idle wait. The same
## holds with four windows dragged out of the main window. The setting off
## draws every refresh.
##
## Other gui tests drive frames with a hook, which turns this wait off, so
## they run as before. This one sets `keepPace` so the real wait runs.
##
## Runs alone: the counts are of time.
## Needs a display: run under the tester, which starts Xvfb. Do not wrap the
## tester in xvfb-run.
##
## Seen to fail: with the wait forced to 0, "never slowed"; with a slow frame
## counted while the pacing job was still running, "floated idle frames" was
## far above 20.

import std/[monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, jobs, state]
import viewSEG/ui/imgui/app
import utils/fixtures

proc pacingJob(ctx: JobContext) {.gcsafe.} =
  for i in 1..40:
    if ctx.cancelled: return
    discard ctx.progress(int64(i), 40)
    sleep(25)

proc blocks(text: string): seq[string] =
  var cur = ""
  for line in text.splitLines:
    if line.startsWith("[") and cur.len > 0:
      result.add cur
      cur = ""
    if line.len > 0: cur.add line & "\n"
  if cur.len > 0: result.add cur

proc rearranged(text: string; floating: openArray[(string, Rect)]): string =
  for b in text.blocks:
    var kept = true
    for (id, _) in floating:
      if b.startsWith("[Window][" & id & "]"): kept = false
    if kept: result.add b & "\n"
  for (id, r) in floating:
    result.add "[Window][" & id & "]\nPos=" & $int(r.pos.x) & "," & $int(r.pos.y) &
      "\nSize=" & $int(r.size.x) & "," & $int(r.size.y) & "\nCollapsed=0\n\n"

proc main*() =
  var phase = 0
  var seen = false
  var started = getMonoTime()
  var mark = getMonoTime()
  var frames = 0
  var keyMs, noteMs, jobMs = -1
  var noteSeen, jobSeen = false
  var floatFrames = 0
  var offFrames = 0
  var failed = ""
  var floated = false
  var floatWait = getMonoTime()

  proc elapsed(): int = int((getMonoTime() - mark).inMilliseconds)

  proc onFrame(f: FrameInfo) =
    if failed.len > 0:
      f.stop()
      return
    case phase
    of 0:
      if not seen:
        seen = true
        started = getMonoTime()
        mark = started
        return
      let gap = elapsed()
      mark = getMonoTime()
      if (getMonoTime() - started).inMilliseconds > 4000:
        failed = "never slowed"
        f.stop()
        return
      if (getMonoTime() - started).inMilliseconds >= 1200 and gap > 80:
        phase = 1
        frames = 0
        mark = getMonoTime()
      else:
        mark = getMonoTime()
    of 1:
      inc frames
      if elapsed() >= 2000:
        if frames < 4 or frames > 30: failed = "idle frames " & $frames & " in 2 s"
        f.pressKey(skEscape, true)
        mark = getMonoTime()
        phase = 2
    of 2:
      keyMs = elapsed()
      f.pressKey(skEscape, false)
      f.postNote("pace note")
      mark = getMonoTime()
      phase = 3
    of 3:
      noteMs = elapsed()
      for m in f.messages:
        if "pace note" in m.text: noteSeen = true
      f.runJob(pacingJob)
      mark = getMonoTime()
      phase = 4
    of 4:
      if jobMs < 0: jobMs = elapsed()
      if f.markOf("status.job").size.x > 0: jobSeen = true
      if jobSeen or elapsed() > 500:
        let main = f.mainWindowRect()
        let x = main.pos.x + main.size.x + 40'f32
        f.arrangeWindows(rearranged(f.layoutText(), [
          ("files", Rect(pos: vec2(x, 80'f32), size: vec2(360'f32, 280'f32))),
          ("map", Rect(pos: vec2(x + 40'f32, 200'f32), size: vec2(320'f32, 280'f32))),
          ("jobs", Rect(pos: vec2(x + 80'f32, 320'f32), size: vec2(300'f32, 240'f32))),
          ("Messages", Rect(pos: vec2(x + 120'f32, 440'f32), size: vec2(360'f32, 240'f32)))]))
        floated = true
        floatWait = getMonoTime()
        mark = floatWait
        phase = 5
    of 5:
      let gap = elapsed()
      mark = getMonoTime()
      let jobGone = f.markOf("status.job").size.x == 0
      if jobGone and gap > 80:
        phase = 6
        floatFrames = 0
        mark = getMonoTime()
      elif int((getMonoTime() - floatWait).inMilliseconds) > 6000:
        failed = "floated windows never slowed"
        f.stop()
    of 6:
      inc floatFrames
      if elapsed() >= 1000:
        if floatFrames > 20: failed = "floated idle frames " & $floatFrames & " in 1 s"
        f.apply Command(kind: ckIdleDraw, idleDraw: false)
        mark = getMonoTime()
        offFrames = 0
        phase = 7
    of 7:
      inc offFrames
      if elapsed() >= 500:
        if offFrames < 8: failed = "setting off drew " & $offFrames & " frames in 0.5 s"
        f.stop()
        phase = 8
    else:
      f.stop()

  withFixtures fx:
    let tmp = fx.dir / "cache"
    createDir(tmp)
    let code = run(RunOptions(openPaths: @[fx.surveySegy()], windowSize: (1400, 900),
      keepPace: true, onFrame: onFrame, indexCacheDir: some(tmp),
      userThemeDir: some(tmp / "themes")))
    doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert keyMs >= 0 and keyMs < 180, "key drawn after " & $keyMs & " ms"
  doAssert noteMs >= 0 and noteMs < 180, "note drawn after " & $noteMs & " ms"
  doAssert noteSeen, "the posted note was not drawn"
  doAssert jobMs >= 0 and jobMs < 180, "job drawn after " & $jobMs & " ms"
  doAssert jobSeen, "the job's progress was not drawn"
  doAssert floated
  echo "tguiidledraw: idle ok, key ", keyMs, " ms, note ", noteMs, " ms, job ", jobMs, " ms"

when isMainModule:
  main()
