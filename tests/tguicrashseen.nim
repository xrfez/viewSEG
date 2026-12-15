## The crash warning is marked seen only when its row is visible inside the Messages
## list, in the running frontend.
##
## Saved settings hide info and warnings, 400 errors are posted, the list is at the
## end, then warnings are shown: the warning is the first row, the clipper submits
## it to measure its height, and it is scrolled out of the list. A normal return
## leaves the file `.crash`. Scrolling that row into the list, then returning,
## renames it `.seen.crash`. A row that overlaps the list at all counts: the
## toolkit's own test (`igIsItemVisible`) is any overlap of the row just submitted,
## a sliver of one or two pixels too. Messages closed leaves the file. A filter that hides
## warnings is covered by `tstartup`.
##
## Seen to fail: with `noteCrashDrawn` called for every submitted row, including the
## clipper's height measure of row 0, "off-screen warning was marked seen".
##
## Runs alone: it fills the Messages window, where a debug build also warns of a
## frame over its 50-ms budget.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, layouts, log, persist, settings, settingsnif]
import viewSEG/core/state {.all.}
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/waiting

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

func overlaps(a, b: Rect): bool =
  a.size.x > 0 and a.size.y > 0 and b.size.x > 0 and b.size.y > 0 and
    a.pos.x < b.pos.x + b.size.x and a.pos.x + a.size.x > b.pos.x and
    a.pos.y < b.pos.y + b.size.y and a.pos.y + a.size.y > b.pos.y

proc listRect(f: FrameInfo): Rect =
  ## The lines child, in the same units as the line marks.
  f.markOf("messages.lines")

proc clipRect(f: FrameInfo): Rect =
  ## The clip `igIsItemVisible` tested while the list was drawn.
  f.markOf("messages.clip")

proc crashMark(f: FrameInfo): Rect =
  for n in f.markNames("messages.line "):
    if "earlier run" in n: return f.markOf(n)

proc topLine(f: FrameInfo): Rect =
  for n in f.markNames("messages.line "):
    let r = f.markOf(n)
    if r.size.y > 0 and (result.size.y == 0 or r.pos.y < result.pos.y):
      result = r

type Aim = enum
  amOff, amIn, amPart, amClosed

proc plant(folder, config: string; hideWarnings, closed: bool) =
  createDir(folder)
  createDir(config)
  writeFile(folder / "viewSEG-20200101-000000-9.crash",
    "Error: unhandled exception: boom [ValueError]\n")
  var s = Settings()
  if hideWarnings: s.messages.hidden = {sevInfo, sevWarning}
  writeFile(config / SettingsFileName, settingsDocument(s))
  if closed:
    writeFile(config / LayoutFileName, layoutDocument(Layout(
      imgui: "[viewSEG][Windows]\nHidden=Messages\n\n")))

proc runCase(folder, config: string; aim: Aim): string =
  ## "" when the run did what `aim` asks; else why it stopped.
  var
    stage = 0
    wait = 0
    since = getMonoTime()
    at: Vec2
    stuck = ""
    note = ""
    frames = 0
  proc onFrame(f: FrameInfo) =
    inc wait
    frames = f.index
    if f.index == 0: f.moveMouse(vec2(4, 4))
    proc click(mark: string): bool =
      if f.markOf(mark).size.x <= 0: return false
      if wait == 1:
        at = f.markOf(mark).centre
        f.moveMouse(at)
      if wait == 3: f.pressMouse(at, true)
      if wait == 5: f.pressMouse(at, false)
      wait > 7
    proc next() =
      inc stage
      wait = 0
      since = getMonoTime()
    let line = f.crashMark
    let list = f.listRect
    if aim == amClosed:
      if f.index > 8:
        if f.windowPlace("Messages").shown or f.markOf("messages").size.y > 0:
          stuck = "Messages was drawn while closed"
        else:
          var held = false
          for e in f.core.log:
            if "earlier run" in e.text: held = true
          if not held: stuck = "the crash warning was not in the log"
        f.stop()
    else:
      case stage
      of 0:
        if f.markOf("messages").size.y > 0 and f.index > 5:
          for i in 1 .. 400:
            f.core.mailbox.post Msg(kind: mkLog, entry: LogEntry(time: getTime(),
              severity: sevError, source: "test", text: "Planted error " & $i))
          next()
      of 1:
        if f.messageScroll > 200 and f.shownMessages >= 400 and wait > 8: next()
      of 2:
        if click("messages.warnings"): next()
      of 3:
        let top = f.topLine
        if line.size.y > 0 and list.size.y > 0 and not overlaps(line, list) and
            abs(top.pos.y - line.pos.y) < 1 and f.messageScroll > 200 and wait > 4:
          if aim == amOff: f.stop()
          else: next()
      of 4:
        let clip = f.clipRect
        let at = if list.size.y > 0: list.centre else: f.markOf("messages").centre
        note = "st4 line " & $line.pos.y & "+" & $line.size.y & " clip " &
          $clip.pos.y & "+" & $clip.size.y & " scroll " & $f.messageScroll
        if at.x > 0 and wait == 1: f.moveMouse(at)
        # Scroll 0 leaves the row a few pixels above the clip (padding). That
        # still overlaps, so it counts as in view. A partial row sticks out more.
        let seenH = line.pos.y + line.size.y - max(line.pos.y, clip.pos.y)
        let readable = overlaps(line, clip) and line.size.y > 0 and
          seenH > line.size.y * 0.6
        let partial = overlaps(line, clip) and line.size.y > 0 and
          line.pos.y < clip.pos.y - line.size.y * 0.4 and seenH > 4
        if at.x > 0 and wait > 2 and wait mod 2 == 0:
          var notches = 0'f32
          if aim == amIn:
            if not readable and f.messageScroll > 1: notches = 80
          elif line.size.y > 0 and clip.size.y > 0:
            if line.pos.y + line.size.y < clip.pos.y + 4: notches = 20
            elif not partial:
              let gap = line.pos.y - (clip.pos.y - line.size.y * 0.45)
              notches = if gap > line.size.y: -2 else: -0.15
          if notches != 0: f.scrollWheel(at, notches)
        if aim == amIn and readable: f.stop()
        elif aim == amPart and partial: f.stop()
      else: discard
    if stage < 4:
      note = "st" & $stage & " line " & $line.pos.y & "+" & $line.size.y &
        " list " & $list.pos.y & "+" & $list.size.y & " idx " & $f.index
    if stuck.len == 0 and overdue(wait, 800, since):
      stuck = "nothing came at stage " & $stage & " aim " & $aim & " " & note
      f.stop()
  let code = run(RunOptions(persist: true, maxFrames: 2000, windowSize: (1600, 1000),
    theme: forceDark, logDir: some(folder), configDir: some(config),
    indexCacheDir: some(config & "-index"), userThemeDir: some(config & "-themes"),
    onFrame: onFrame))
  if code != 0: result = "run() exit code " & $code & " " & note
  elif stuck.len > 0: result = stuck
  elif aim in {amOff, amIn, amPart} and frames >= 1990:
    result = "ran out of frames " & note

proc main*() =
  let tmp = getTempDir() / ("viewseg_tguicrashseen_" & $getCurrentProcessId())
  let crash = tmp / "off" / "viewSEG-20200101-000000-9.crash"
  let seen = crash.changeFileExt(".seen.crash")
  try:
    plant(tmp / "off", tmp / "off-config", hideWarnings = true, closed = false)
    let off = runCase(tmp / "off", tmp / "off-config", amOff)
    doAssert off.len == 0, off
    doAssert fileExists(crash), "off-screen warning was marked seen"
    doAssert not fileExists(seen), "off-screen warning renamed"
    plant(tmp / "in", tmp / "in-config", hideWarnings = true, closed = false)
    let into = runCase(tmp / "in", tmp / "in-config", amIn)
    doAssert into.len == 0, into
    let seenIn = tmp / "in" / "viewSEG-20200101-000000-9.seen.crash"
    let crashIn = tmp / "in" / "viewSEG-20200101-000000-9.crash"
    doAssert fileExists(seenIn), "warning in view was not marked seen"
    doAssert not fileExists(crashIn), "crash file kept after it was in view"
    let partCrash = tmp / "part" / "viewSEG-20200101-000000-9.crash"
    plant(tmp / "part", tmp / "part-config", hideWarnings = true, closed = false)
    let part = runCase(tmp / "part", tmp / "part-config", amPart)
    doAssert part.len == 0, part
    doAssert fileExists(partCrash.changeFileExt(".seen.crash")),
      "a partly visible warning was not marked seen"
    doAssert not fileExists(partCrash), "partly visible warning left the crash file"
    let closedCrash = tmp / "closed" / "viewSEG-20200101-000000-9.crash"
    plant(tmp / "closed", tmp / "closed-config", hideWarnings = false, closed = true)
    let shut = runCase(tmp / "closed", tmp / "closed-config", amClosed)
    doAssert shut.len == 0, shut
    doAssert fileExists(closedCrash), "a closed Messages window marked the warning seen"
    doAssert not fileExists(closedCrash.changeFileExt(".seen.crash")),
      "a closed Messages window renamed the crash file"
    echo "tguicrashseen: off-screen stays .crash; in view and a partial row become .seen.crash"
  finally:
    removeDir(tmp)

when isMainModule:
  main()
