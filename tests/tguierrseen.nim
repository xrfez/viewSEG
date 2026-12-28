## An error is seen also when Messages is not in sight: in the running frontend, headless,
## with real pointer events. Messages closed, a PDF opened as File > Open answers it: the
## status bar shows the newest error and "+1" (the file's diagnostic and the sentence), and
## keeps it; a click brings Messages forward with the line drawn and takes it off. With the
## errors toggle off the line shows although Messages is in front; with Messages a tab behind
## Jobs, the click brings it forward and the errors back. An error Messages shows at once
## never reaches the bar; warnings and information do not. An error below the lines scrolled
## to is shown until it is scrolled into sight, or cleared; the click scrolls to it, and
## takes off the line of an error the log no longer keeps.
##
## Seen to fail: with the bar given no error line, "the bar does not show the error"; with
## every severity counted, the count of the log before the first frame is 3; with the newest
## line drawn not taken, "the newest line drawn did not do"; with any line drawn taken as an
## error's, "a hidden error is not in the bar"; with `catchUp` also before the bar, "an error
## in sight reached the bar"; with the click not opening Messages, "the click did not open
## Messages"; with the toggle left off, "errors stayed hidden"; with no scroll to the error,
## or Auto-scroll winning over it, "the click did not scroll to the newest error"; with Clear
## not counted, "Clear left the line"; with the click not marking all seen, "the click left
## the line of a dropped error".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves the bar's pictures there.
##
## Runs alone: it steps in frames (clicks and waits), and a loaded machine's
##   slow frames change what a click sees.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, log]
import viewSEG/core/state {.all.}
import viewSEG/ui/imgui/[app, shell, unseen, windows]
import utils/[fixtures, waiting]

const Said = " is not a SEG-Y, SEG-D or SEG-2 file, so it was not opened."

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc labelled(f: FrameInfo; prefix: string): string =
  for n in f.markNames(prefix): return n.substr(prefix.len)

proc drawnLine(f: FrameInfo; part: string): bool =
  result = false
  for n in f.markNames("messages.line "):
    if part in n:
      let r = f.markOf(n)
      let clip = f.markOf("messages.clip")
      if r.centre.y >= clip.pos.y and r.centre.y <= clip.pos.y + clip.size.y: return true

proc beforeTheFirstFrame() =
  ## What was logged before the first call is counted by it.
  var log = initMessageLog()
  log.add(sevError, "a", "first")
  log.add(sevWarning, "a", "a warning")
  log.add(sevFatal, "a", "second")
  var u: Unseen
  u.catchUp(log, -1)
  doAssert u.count == 2 and u.text == "second", $u.count & " " & u.text
  u.catchUp(log, 0) # an older error's line is in sight, not the newest
  doAssert u.count == 2, "an older line drawn counted as the newest"
  u.catchUp(log, 2)
  doAssert u.count == 0 and u.text == "", "the newest line drawn did not do"

proc main*() =
  beforeTheFirstFrame()
  withFixtures fx:
    var pdfs: seq[string]
    for name in ["one", "two", "three"]:
      pdfs.add fx.dir / name & ".pdf"
      writeFile(pdfs[^1], "%PDF-1.7\n" & "1 0 obj << >> endobj\n".repeat(400))
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var
      step = 0
      sub = 0 # the click reached within a menu path
      wait = 0
      at: Vec2
      since = getMonoTime()
      reached = 0
      flashed = false
    proc onFrame(f: FrameInfo) =
      inc wait
      proc click(mark: string): bool =
        if wait == 4:
          at = f.markOf(mark).centre
          doAssert f.markOf(mark).size.x > 0, mark & " is not drawn (step " & $step & ")"
          f.moveMouse(at)
        if wait == 6: f.pressMouse(at, true)
        if wait == 8: f.pressMouse(at, false)
        wait > 12
      proc next() =
        inc step
        reached = step
        wait = 0
        since = getMonoTime()
      proc open(path: string) =
        postShellEvent ShellEvent(kind: sePathsChosen, dialog: dkOpenFile, paths: @[path])
      proc said(name: string): bool =
        for m in f.messages:
          if name & Said in m.text: return true
        false
      proc post(severity: Severity; text: string) =
        f.core.mailbox.post Msg(kind: mkLog, entry: LogEntry(time: getTime(),
          severity: severity, source: "test", text: text))
      proc bar(): string = f.labelled("status.error.label:")
      proc pick(w: AppWindow): bool =
        ## View > Windows > `w`, clicked through.
        result = false
        case sub
        of 0:
          if click("menu.View"): (sub, wait) = (1, 0)
        of 1:
          if wait == 2: f.moveMouse(f.markOf("menu-submenu.Windows").centre)
          if wait > 8: (sub, wait) = (2, 0)
        else:
          if click("menu.window." & $w):
            sub = 0
            result = true
      proc wheel(way: float32) =
        ## Turns the wheel over the lines, a notch every few frames.
        let at = f.markOf("messages.lines").centre
        if wait == 1: f.moveMouse(at)
        elif wait mod 3 == 0 and wait < 60: f.scrollWheel(at, way)
      case step
      of 0:
        if wait > 5: next()
      of 1:
        if pick(awMessages): next()
      of 2:
        if wait == 1:
          doAssert awMessages in f.hiddenWindows, "Messages was not closed"
          doAssert bar() == "", "a line with no error: " & bar()
          open(pdfs[0])
        # (long after: it does not go by time)
        elif said("one.pdf") and wait > 90:
          doAssert "one.pdf" in bar(), "the bar does not show the error: " & bar()
          doAssert f.labelled("status.error.more:") == "+1", f.labelled("status.error.more:")
          if shots.len > 0: doAssert f.savePng(shots / "err-closed.png")
          next()
      of 3:
        if click("status.error"): next()
      of 4:
        if wait > 5:
          doAssert awMessages notin f.hiddenWindows, "the click did not open Messages"
          doAssert f.drawnLine("one.pdf" & Said), "the error's line is not in sight"
          doAssert bar() == "", "the line stayed after the click: " & bar()
          next()
      of 5: # the errors toggle off
        if click("messages.errors"): next()
      of 6:
        if wait == 1: open(pdfs[1])
        elif wait == 2: post(sevWarning, "A later warning") # in sight, and no error
        elif said("two.pdf") and wait > 20:
          doAssert "two.pdf" in bar(), "a hidden error is not in the bar: " & bar()
          next()
      of 7:
        if pick(awJobs): next()
      of 8:
        next()
      of 9:
        if wait > 5:
          doAssert f.markOf("messages").size.x == 0, "Messages is not behind Jobs"
          doAssert "two.pdf" in bar(), "the line went with Messages behind: " & bar()
          next()
      of 10:
        if click("status.error"): next()
      of 11:
        if wait > 5:
          doAssert f.markOf("messages").size.x > 0, "the click did not bring Messages forward"
          doAssert sevError notin f.core.settings.messages.hidden, "errors stayed hidden"
          doAssert f.drawnLine("two.pdf" & Said), "the error's line is not in sight"
          doAssert bar() == "", "the line stayed after the click: " & bar()
          next()
      of 12: # in sight: never in the bar
        if wait == 1: open(pdfs[2])
        else:
          if bar() != "": flashed = true
          if said("three.pdf") and wait > 20:
            doAssert not flashed, "an error in sight reached the bar"
            next()
      of 13:
        if pick(awMessages): next()
      of 14:
        next()
      of 15:
        if wait == 1:
          doAssert awMessages in f.hiddenWindows
          post(sevWarning, "A warning only")
          post(sevInfo, "Information only")
        elif wait > 20:
          doAssert bar() == "", "a warning or information is in the bar: " & bar()
          for i in 1 .. 30: post(sevInfo, "Filler " & $i)
          next()
      of 16:
        if pick(awMessages): next()
      of 17:
        next()
      of 18:
        if click("messages.autoscroll"): next()
      of 19: # scroll to the top, then an error far below
        wheel(1)
        if wait == 64: post(sevError, "Far below")
        if wait > 90:
          doAssert not f.drawnLine("Far below"), "the lines did not stay scrolled up"
          doAssert bar() == "Far below", "an error scrolled away is not in the bar: " & bar()
          next()
      of 20:
        wheel(-1)
        if wait > 70:
          doAssert f.drawnLine("Far below")
          doAssert bar() == "", "scrolled into sight, the line stayed: " & bar()
          next()
      of 21:
        wheel(1)
        if wait == 64: post(sevError, "Cleared unread")
        if wait > 90:
          doAssert bar() == "Cleared unread", bar()
          next()
      of 22:
        if click("messages.clear"): next()
      of 23:
        if wait > 5:
          doAssert bar() == "", "Clear left the line: " & bar()
          next()
      of 24:
        if click("messages.autoscroll"): next()
      of 25:
        if click("messages.errors"): next()
      of 26: # an error with many lines after it
        if wait == 1:
          post(sevError, "Buried")
          for i in 1 .. 30: post(sevInfo, "After " & $i)
        elif wait > 20:
          doAssert bar() == "Buried", bar()
          next()
      of 27:
        if click("status.error"): next()
      of 28:
        if wait > 10:
          doAssert f.drawnLine("Buried"), "the click did not scroll to the newest error"
          doAssert bar() == "", bar()
          next()
      of 29:
        if pick(awMessages): next()
      of 30:
        if wait == 1: post(sevError, "Dropped later")
        elif wait == 10:
          doAssert awMessages in f.hiddenWindows and bar() == "Dropped later", bar()
          for i in 1 .. DefaultLogCapacity: post(sevInfo, "Flood")
          next()
      of 31: # the error's line is no longer in the log
        if wait > 20 and f.core.log.count(sevError) == 0: next()
      of 32:
        if click("status.error"): next()
      of 33:
        if wait > 5:
          doAssert bar() == "", "the click left the line of a dropped error: " & bar()
          next()
          f.stop()
      else: discard
      if overdue(wait, 600, since): f.stop()

    let code = run(RunOptions(indexCacheDir: some(fx.dir / "cache" / "index"),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert reached == 34, "stopped at step " & $reached

when isMainModule: main()
