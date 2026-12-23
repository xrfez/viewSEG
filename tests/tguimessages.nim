## The Messages window in the running frontend, headless, with real pointer
## events: the errors toggle hides the error lines and shows them again, and
## is kept in the settings; the Auto-scroll toggle too; clicking a line that
## names a trace shows that trace's gather in the plot, the trace selected;
## Clear empties the window, and a new message shows; Export (the save
## dialog's answer) writes every message to a text file.
##
## The toggles are drawn on their own colour while on: Auto-scroll's face differs once it is
## off, and equals the Warnings toggle's, which is on.
##
## A warning that names no trace is posted with the planted lines, and again
## between stages, as a slow frame does. The click finds the planted row, and
## the counts follow those lines, not whichever row came last.
##
## Seen to fail: with the toggles drawn but `update` ignoring `hidden`, "the
## errors toggle hid nothing"; with the line's click not passed on
## (`showPath` left empty), "the click on the message did not show trace
## 30"; with the click on `messages.last` after that warning, the same
## message; with Clear not moving `cleared`, "Clear left lines"; with a warning
## logged the frame after Clear's release, "Clear left lines" too; with the row aimed
## at before its centre is in the list (24 warnings either side of it, not kept in
## the test), "the click on the message did not show trace 30".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves messages.png and uismall-messages.png there.
##
## Runs alone: it steps in frames (clicks and waits), and a loaded machine's
##   slow frames change what a click sees.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, log]
import viewSEG/core/state {.all.}
import viewSEG/view/theme
import viewSEG/ui/imgui/[app, shell]
import utils/[fixtures, waiting]

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc faceOf(f: FrameInfo; mark: string): Rgba =
  ## The colour of a button's face, just inside its left edge, where no text is.
  let r = f.markOf(mark)
  f.readFrame[int(r.pos.y + r.size.y / 2) * f.width + int(r.pos.x) + 2]

func apart(a, b: Rgba): int = abs(int(a.r) - int(b.r)) + abs(int(a.g) - int(b.g)) +
  abs(int(a.b) - int(b.b))

proc inkOf(f: FrameInfo; mark: string): Rgba =
  ## The colour of a button's text: the pixel inside it farthest from its face.
  let r = f.markOf(mark)
  let px = f.readFrame
  let face = px[int(r.pos.y + r.size.y / 2) * f.width + int(r.pos.x) + 2]
  for y in int(r.pos.y) ..< int(r.pos.y + r.size.y):
    for x in int(r.pos.x) ..< int(r.pos.x + r.size.x):
      if apart(px[y * f.width + x], face) > apart(result, face): result = px[y * f.width + x]

func has(lines: seq[Message]; part: string): bool =
  for m in lines:
    if part in m.text: return true
  false

const strayText = "Slow frame, nowhere to go"

func shownSince(f: FrameInfo; since: int): int =
  ## Lines that entered the log at `since` or after and that the toggles show.
  result = 0
  let hidden = f.core.settings.messages.hidden
  let lines = f.messages
  for i in since ..< lines.len:
    if severityOf(lines[i].level) notin hidden: inc result

func within(r, clip: Rect): bool =
  ## Whether the centre of `r` lies inside `clip`.
  let c = r.centre
  c.x >= clip.pos.x and c.x <= clip.pos.x + clip.size.x and
    c.y >= clip.pos.y and c.y <= clip.pos.y + clip.size.y

func lineMark(f: FrameInfo; part: string): string =
  ## The drawn row whose text contains `part`, or "" when that row is not drawn.
  result = ""
  for n in f.markNames("messages.line "):
    if part in n and f.markOf(n).size.y > 0: return n

func drawnCount(f: FrameInfo; part: string): int =
  ## Drawn rows whose text contains `part`.
  result = 0
  for n in f.markNames("messages.line "):
    if part in n and f.markOf(n).size.y > 0: inc result

proc main*() =

  withFixtures fx:
    let survey = fx.surveySegy()
    let exported = fx.dir / "out" / "messages.log"
    createDir(exported.parentDir)
    var
      stage = 0
      wait = 0 # frames since the stage began, at `since`
      since = getMonoTime()
      at: Vec2
      reached: seq[string]
      before, hiddenErrors, shownAgain = -1
      logAtBefore, logAtClear = 0
      aimed = false
      kept, scrollOff, jumped, cleared, newShown, wrote = false
      lines: seq[Message]
      stuck = ""
      onFace, offFace, warningsOn, onInk, offInk: Rgba
      roles: array[Role, Rgba]
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      proc click(f: FrameInfo; mark: string): bool =
        if wait == 1:
          at = f.markOf(mark).centre
          f.moveMouse(at)
        if wait == 3: f.pressMouse(at, true)
        if wait == 5: f.pressMouse(at, false)
        wait > 7
      proc next(name: string) =
        reached.add name
        inc stage
        wait = 0
        since = getMonoTime()
      proc postStray() =
        f.core.mailbox.post Msg(kind: mkLog, entry: LogEntry(time: getTime(),
          severity: sevWarning, source: "test", text: strayText))
      proc listAt(): Vec2 =
        let box = f.markOf("messages.lines")
        if box.size.y > 0: box.centre else: f.markOf("messages").centre
      let k = f.core.findPanel(MainPanel)
      case stage
      of 0:
        if f.core.shownFile(k) >= 0 and f.core.panels[k].laidOut:
          let post = f.core.mailbox
          post.post Msg(kind: mkLog, entry: LogEntry(time: getTime(), severity: sevError,
            source: "test", text: "Planted error, nothing to show"))
          post.post Msg(kind: mkLog, entry: LogEntry(time: getTime(), severity: sevWarning,
            source: "test", text: "Planted warning about trace 30",
            loc: Location(file: survey, trace: 30)))
          # a warning with nowhere to go, as a slow frame logs after the planted line
          post.post Msg(kind: mkLog, entry: LogEntry(time: getTime(), severity: sevWarning,
            source: "test", text: "Slow frame, nowhere to go"))
          next "file shown"
      of 1:
        if f.messages.has("Planted warning") and f.messages.has(strayText) and wait > 3:
          before = f.shownMessages
          logAtBefore = f.messages.len
          next "posted"
          postStray()
      of 2:
        if wait == 1:
          # (the pointer is away from the buttons: no hover colour)
          onFace = f.faceOf("messages.autoscroll")
          warningsOn = f.faceOf("messages.warnings")
          onInk = f.inkOf("messages.autoscroll")
        if f.click("messages.errors"):
          hiddenErrors = f.shownMessages - f.shownSince(logAtBefore)
          kept = f.core.settings.messages.hidden == {sevError}
          next "hide errors"
          postStray()
      of 3:
        if f.click("messages.errors"):
          shownAgain = f.shownMessages - f.shownSince(logAtBefore)
          next "show errors"
          postStray()
      of 4:
        if f.click("messages.autoscroll"):
          scrollOff = not f.core.settings.messages.autoScroll
          next "auto-scroll"
      of 5:
        if wait == 1: f.moveMouse(vec2(4, 4))
        if wait == 6:
          offFace = f.faceOf("messages.autoscroll")
          offInk = f.inkOf("messages.autoscroll")
          roles = f.theme.roles
          if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
            createDir(getEnv("VIEWSEG_SCREENSHOTS"))
            discard f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "uismall-messages.png")
          next "toggle faces"
      of 6:
        let mark = lineMark(f, "Planted warning about trace 30")
        if not aimed:
          # one notch at a time, and aim only once the row's centre is in the list
          if mark.len > 0 and f.markOf(mark).within(f.markOf("messages.clip")):
            aimed = true
            wait = 0
          elif wait == 1: f.moveMouse(listAt())
          elif wait mod 5 == 0: f.scrollWheel(listAt(), 1)
        elif f.click(mark):
          # the gather is read by a job: waited for, not given a number of frames
          let i = f.core.shownFile(k)
          var sel: seq[int]
          for t in f.core.selection.selected: sel.add t
          let there = i >= 0 and f.core.panels[k].layers[0].source.gather == 1 and
            sel == @[f.core.sessions[i].base + 30]
          if wait > 12 and (there or overdue(wait, 400, since)):
            jumped = there
            if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
              createDir(getEnv("VIEWSEG_SCREENSHOTS"))
              discard f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / "messages.png")
            next "jump"
      of 7:
        if wait == 6:
          # the frame after the button's release: Clear has run or not, and lines
          # logged from here on are the ones after it
          cleared = f.shownMessages == 0
          logAtClear = f.messages.len
          postStray()
        if f.click("messages.clear"):
          f.core.mailbox.post Msg(kind: mkLog, entry: LogEntry(time: getTime(),
            severity: sevInfo, source: "test", text: "After the clear"))
          postStray()
          next "clear"
      of 8:
        if wait > 3 and f.messages.has("After the clear"):
          newShown = drawnCount(f, "After the clear") == 1 and
            drawnCount(f, "Planted ") == 0 and
            f.shownMessages <= f.shownSince(logAtClear)
          postShellEvent ShellEvent(kind: sePathsChosen, dialog: dkExportLog, paths: @[exported])
          next "new line"
      of 9:
        if fileExists(exported) and "After the clear" in readFile(exported) and
            f.messages.has("Messages exported to " & exported):
          wrote = "Planted warning about trace 30" in readFile(exported)
          lines = f.messages
          next "export"
          f.stop()
      else: discard
      if stage <= 9 and overdue(wait, 3000, since):
        stuck = "nothing came at stage " & $stage & ", after " & $reached
        lines = f.messages
        f.stop()

    let code = run(RunOptions(openPaths: @[survey], windowSize: (1600, 1000),
      indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert stuck.len == 0, stuck
    doAssert before > 2, "too few lines to start with: " & $before
    doAssert hiddenErrors == before - 1, "the errors toggle hid nothing: " & $hiddenErrors &
      " of " & $before
    doAssert kept, "the toggle is not in the settings"
    doAssert shownAgain == before
    doAssert scrollOff, "Auto-scroll did not switch off"
    doAssert onFace == warningsOn, "two toggles that are on are drawn differently"
    doAssert offFace != onFace, "the Auto-scroll toggle looks the same off as on"
    doAssert apart(onInk, roles[rlAccent]) < 90, "an on toggle's text is not in the accent colour"
    doAssert apart(offInk, roles[rlTextDim]) < 90, "an off toggle's text is not dimmed"
    doAssert jumped, "the click on the message did not show trace 30"
    doAssert cleared, "Clear left lines"
    doAssert newShown, "a message after Clear is not shown"
    doAssert wrote, "the export did not write the messages: " & $reached
    doAssert lines.has("Messages exported to " & exported)
    echo "tguimessages: ", reached.join(", ")

when isMainModule:
  main()
