## Record navigation in the running frontend, headless, with real pointer
## and key events: the Records window lists the file's records and marks the
## one shown; a click on a row shows that record; with the window focused,
## Tab steps no record and puts the keyboard's focus on the record shown,
## Up, Home and End step through them, the focus going along; in the plot
## window, Page Up / Page
## Down, Home and End do, and so do the strip's arrows; Ctrl + G opens "Go
## to record", where a place or an FFID typed and Enter shows that record.
## A file of 100 000 records: End shows the last record and scrolls the list
## to it, and turning the wheel over the list costs a frame no more than a
## short list does (only the rows in view are drawn). A file with a record
## short of five traces and one with two dead traces: the Traces, Dead and
## Missing columns are shown, the short record's missing count in the
## warning colour (and a whole record's not), a click on Missing's header
## puts the short record first, and Up steps in the order shown.
##
## Seen to fail: with the missing count drawn in the text colour, "the
## short record's missing count is not in the warning colour"; with the
## keys stepping in the file's order (`placeOf` left out), "Up did not
## step in the order shown"; with the keyboard's focus left on the row it was on
## (`ListFocus.stepped` not called), "the focus stayed on the record
## before"; with the record list's rows all drawn (no clipper), every
## frame with 100 000 records took about 184 ms (5 ms with it), "the list
## lags"; with Page Down not handled in the plot, "stopped before page
## down"; with the "Go to record" popup reading the FFID box as a place,
## "stopped before goto ffid"; with the named Seismic read giving the Go to boxes while the
## popup is shut, "the closed popup's place". With an empty Place defaulting to the
## current record in the read, "the open popup's cleared Place must read empty" failed.
## With 40 ms sleeps in the popup stages and the fixed-frame input sequence, the
## run failed with "the open popup must read the typed Place".
##
## Without clearing the popup state before the window is drawn, the hidden plot's Place
## still reads the popup text. With the FFID typed on a fixed frame, before the box had
## the keyboard, the run stopped before goto ffid.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves records-*.png there.
##
## Runs alone: it bounds the frame times while the list scrolls.

import std/[algorithm, assertions, math, monotimes, options, os, strutils, times]
import imguin/cimgui
import viewSEG/core/[geometry, seismicdocs, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  PressPhase = enum
    aim, downQueued, upQueued, released
  Press = object
    phase: PressPhase
    at: Vec2

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc pressRelease(f: FrameInfo; live: Rect; press: var Press): bool =
  # Aim at the drawn target and let ImGui see each half of the click.
  let mouse = igGetMousePos()
  let origin = igGetMainViewport().Pos
  let scale = igGetIO_Nil().DisplayFramebufferScale
  let pointer = vec2((mouse.x - origin.x) * scale.x, (mouse.y - origin.y) * scale.y)
  let down = igIsMouseDown_Nil(ImGui_MouseButton_Left.cint)
  case press.phase
  of aim:
    if live.size.x > 0:
      press.at = live.centre
      if live.contains(pointer):
        f.pressMouse(press.at, true)
        press.phase = downQueued
      else:
        f.moveMouse(press.at)
  of downQueued:
    if down:
      f.pressMouse(press.at, false)
      press.phase = upQueued
  of upQueued:
    if not down: press.phase = released
  of released: discard
  result = press.phase == released

proc tap(f: FrameInfo; key: SimKey) =
  f.pressKey(key, true)
  f.pressKey(key, false)

proc openGoto(f: FrameInfo; press: var Press; shortcutSent: var bool): bool =
  if not shortcutSent:
    if f.pressRelease(f.markOf("plot.data"), press):
      f.pressKey(skCtrl, true, {smCtrl})
      f.pressKey(skG, true, {smCtrl})
      shortcutSent = true
  elif f.markOf("goto.position").size.x > 0:
    f.pressKey(skG, false, {smCtrl})
    f.pressKey(skCtrl, false)
    result = true

proc gatherShown(f: FrameInfo): int =
  let p = f.core.panels[f.core.findPanel(MainPanel)]
  if p.layers.len > 0: p.layers[0].source.gather else: -1

proc laidOut(f: FrameInfo): bool =
  let p = f.core.panels[f.core.findPanel(MainPanel)]
  p.laidOut and p.layout.traces > 0

proc placeValue(f: FrameInfo): string =
  for row in f.frontend.seismicOptions():
    if row.id == seismicWords(soPlace).id: return row.value
  doAssert false, "the Seismic read is missing Place"

proc ffidValue(f: FrameInfo): string =
  for row in f.frontend.seismicOptions():
    if row.id == seismicWords(soFfid).id: return row.value
  ""

proc clearPlace(f: FrameInfo; sent: var bool): bool =
  if f.markOf("goto.position").size.x > 0 and f.typing:
    if not sent:
      f.tap(skBackspace) # Place starts selected.
      sent = true
    else:
      result = f.placeValue == ""

proc main*() =

  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  if shots.len > 0: createDir(shots)

  withFixtures fx:
    var
      stage = 0
      wait = 0 # frames since the stage began, at `since`
      since = getMonoTime()
      at: Vec2
      reached: seq[string]
      plotPress, recordPress, ffidPress: Press
      shortcutSent, backspaceSent, placeTyped, placeSubmitted: bool
      recordClicked, ffidTyped, ffidSubmitted: bool
    proc key(f: FrameInfo; k: SimKey; mods: set[SimMod] = {}) =
      case wait
      of 1:
        if smCtrl in mods: f.pressKey(skCtrl, true, {smCtrl})
      of 2: f.pressKey(k, true, mods)
      of 3: f.pressKey(k, false, mods)
      of 4:
        if smCtrl in mods: f.pressKey(skCtrl, false)
      else: discard
    proc click(f: FrameInfo; mark: string; focusing = false) =
      ## A click on `mark`; with `focusing`, two: the first only brings an
      ## unfocused window forward.
      if wait == 1:
        at = f.markOf(mark).centre
        f.moveMouse(at)
      if wait == 3: f.pressMouse(at, true)
      if wait == 5: f.pressMouse(at, false)
      if focusing and wait == 8: f.pressMouse(at, true)
      if focusing and wait == 10: f.pressMouse(at, false)
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      proc next(name: string) =
        reached.add name
        inc stage
        (wait, since) = (0, getMonoTime())
      template reach(name: string; gather: int) =
        if wait > 6 and f.gatherShown == gather and f.laidOut: next name
      case stage
      of 0:
        if f.laidOut and f.markOf("records.row 2").size.x > 0 and
            f.markOf("records.current").size.x > 0:
          next "listed"
      of 1:
        f.click("records.row 2", focusing = true)
        if wait == 7: doAssert f.gatherShown != 2, "a focusing click showed record 3"
        reach("click", 2)
      of 2: # Tab steps no record (the list is the window's one stop of Tab); Up
        # does, and the keyboard's focus goes along to the record shown
        if wait == 2: f.pressKey(skTab, true)
        if wait == 3: f.pressKey(skTab, false)
        if wait == 9:
          doAssert f.gatherShown == 2, "Tab showed record " & $(f.gatherShown + 1)
          doAssert f.markOf("records.focused") == f.markOf("records.current"),
            "Tab did not put the focus on the record shown: " & $f.markOf("records.focused")
        if wait == 10: f.pressKey(skUp, true)
        if wait == 11: f.pressKey(skUp, false)
        if wait > 18 and f.gatherShown == 1 and f.laidOut:
          doAssert f.markOf("records.focused") == f.markOf("records.current"),
            "the focus stayed on the record before: " & $f.markOf("records.focused")
          next "up"
      of 3:
        f.key(skHome)
        reach("home", 0)
      of 4:
        f.key(skEnd)
        reach("end", 2)
      of 5: # into the plot
        f.click("plot.data")
        if wait > 6: next "plot"
      of 6:
        f.key(skPageUp)
        reach("page up", 1)
      of 7:
        f.key(skPageDown)
        reach("page down", 2)
      of 8:
        f.key(skHome)
        reach("plot home", 0)
      of 9:
        f.key(skEnd)
        reach("plot end", 2)
      of 10:
        f.click("plot.previous record")
        reach("previous", 1)
      of 11:
        f.click("plot.next record")
        reach("next", 2)
      of 12:
        if f.openGoto(plotPress, shortcutSent): next "goto open"
      of 13:
        if placeSubmitted:
          if f.markOf("goto").size.x == 0 and f.gatherShown == 0 and f.laidOut:
            next "goto place"
        elif placeTyped:
          if f.markOf("goto.position").size.x > 0 and f.typing and f.placeValue == "1":
            f.tap(skEnter)
            placeSubmitted = true
        elif f.clearPlace(backspaceSent):
          f.typeText("1")
          placeTyped = true
      of 14:
        if f.pressRelease(f.markOf("plot.record"), recordPress):
          if f.markOf("goto.ffid").size.x > 0:
            next "goto ffid open"
          elif not recordClicked:
            # A click in an unfocused window can just bring it forward.
            recordClicked = true
            recordPress = Press()
      of 15:
        let want = $(FirstRecord + 1)
        let field = f.markOf("goto.ffid")
        if ffidSubmitted:
          if f.markOf("goto").size.x == 0 and f.gatherShown == 1 and f.laidOut:
            if shots.len > 0: discard f.savePng(shots / "records-survey.png")
            next "goto ffid"
        elif ffidTyped:
          if field.size.x > 0 and f.typing and f.ffidValue == want:
            f.tap(skEnter)
            ffidSubmitted = true
        elif f.core.sessions.len > 0 and
            findRecord(f.core.sessions[0].records, float64(FirstRecord + 1)) >= 0 and f.laidOut:
          if f.pressRelease(field, ffidPress) and field.size.x > 0 and f.typing:
            f.typeText(want)
            ffidTyped = true
      of 16: # the popup is shut: the named read gives the place of the record shown
        var record, place, ffid = "(missing)"
        for row in f.frontend.seismicOptions():
          if row.id == seismicWords(soRecord).id: record = row.value
          if row.id == seismicWords(soPlace).id: place = row.value
          if row.id == seismicWords(soFfid).id: ffid = row.value
        doAssert place == record.split(' ')[0] and ffid == "",
          "the closed popup's place \"" & place & "\" and FFID \"" & ffid &
            "\" are not the record's \"" & record & "\""
        next "goto closed"
      else: f.stop()
      if overdue(wait, 3000, since):
        if stage == 13 and not placeSubmitted:
          doAssert placeTyped, "the open popup's cleared Place must read empty"
          doAssert false, "the open popup must read the typed Place"
        f.stop() # The checks below say which step was missed.

    let code = run(RunOptions(openPaths: @[fx.surveySegy()],
      windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    const order = ["listed", "click", "up", "home", "end", "plot", "page up", "page down",
      "plot home", "plot end", "previous", "next", "goto open", "goto place", "goto ffid open",
      "goto ffid", "goto closed"]
    for i, s in order:
      doAssert reached.len > i, "stopped before " & s & ": reached " & $reached

    # A popup draft belongs to a drawn plot. Hide the plot while Place is empty.
    (stage, wait, since) = (0, 0, getMonoTime())
    plotPress = Press()
    shortcutSent = false
    backspaceSent = false
    var hiddenChecked = false
    proc onHidden(f: FrameInfo) =
      inc wait
      template nextStage() = (stage, wait, since) = (stage + 1, 0, getMonoTime())
      case stage
      of 0:
        if f.laidOut and f.markOf("plot.data").size.x > 0: nextStage()
      of 1:
        if f.openGoto(plotPress, shortcutSent): nextStage()
      of 2:
        if f.clearPlace(backspaceSent):
          f.apply Command(kind: ckFilter, panel: MainPanel,
            filter: TraceFilter(seismic: false, auxiliary: true))
          nextStage()
      of 3:
        if f.markOf("plot.data").size.x == 0:
          doAssert f.gatherShown == 0 and f.placeValue == "1",
            "the hidden plot's Place still reads the popup text"
          hiddenChecked = true
          f.stop()
      else: discard
      if overdue(wait, 3000, since): f.stop()
    let hiddenCode = run(RunOptions(openPaths: @[fx.surveySegy()],
      windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onHidden))
    doAssert hiddenCode == 0 and hiddenChecked, "stopped before hiding the plot at stage " & $stage

    # 100 000 records: End, then the wheel over the list.
    let many = fx.manyRecordsSegy()
    (stage, wait, since) = (0, 0, getMonoTime())
    var
      idle, scrolling: seq[float64] # frame times, ms
      last = getMonoTime()
      lastShown = false
    proc onMany(f: FrameInfo) =
      inc wait
      let now = getMonoTime()
      let ms = (now - last).inMicroseconds.float64 / 1000
      last = now
      if f.index == 0: f.moveMouse(vec2(4, 4))
      template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
      case stage
      of 0:
        if f.laidOut and f.markOf("records.row 2").size.x > 0:
          next 1
      of 1:
        f.click("records.row 2", focusing = true)
        if wait > 12 and f.gatherShown == 2:
          next 2
      of 2:
        f.key(skEnd)
        if wait > 10 and f.gatherShown == ManyRecords - 1 and f.laidOut:
          lastShown = f.markOf("records.current").size.x > 0
          at = f.markOf("records.table").centre
          f.moveMouse(at)
          next 3
      of 3: # idle frames, then the wheel, a notch a frame
        if wait in 5 .. 64: idle.add ms
        if wait >= 66 and wait < 126:
          if wait > 66: scrolling.add ms
          f.scrollWheel(at, (if wait < 96: 3 else: -3))
        if wait == 126:
          if shots.len > 0: discard f.savePng(shots / "records-many.png")
          f.stop()
      else: f.stop()
      if overdue(wait, 3000, since): f.stop()
    let code2 = run(RunOptions(openPaths: @[many], windowSize: (1600, 1000),
      indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onMany))
    doAssert code2 == 0
    doAssert lastShown, "End did not scroll the list to the last record"
    doAssert scrolling.len >= 50 and idle.len >= 50, $scrolling.len & " " & $idle.len
    let medIdle = idle.sorted[idle.len div 2]
    let medScroll = scrolling.sorted[scrolling.len div 2]
    let worst = scrolling.max
    echo "tguirecords: ", reached.len, " steps; 100000 records: frames idle ",
      formatFloat(medIdle, ffDecimal, 1), " ms, scrolling median ",
      formatFloat(medScroll, ffDecimal, 1), " ms, slowest ", formatFloat(worst, ffDecimal, 1),
      " ms"
    doAssert medScroll < 50 and medScroll < medIdle * 3 + 10,
      "the list lags: median " & $medScroll & " ms a frame while scrolling, " & $medIdle & " idle"

    # A short record and one with dead traces: the columns, the warning colour,
    # a sort by what is missing, and the keys in the order shown.
    (stage, wait, since) = (0, 0, getMonoTime())
    var sortedShort = false
    var keyedInOrder = false
    var warned, calm = false
    proc warm(f: FrameInfo; mark: string): bool =
      ## Whether the cell `mark` holds text in the theme's warning colour: in
      ## Everforest it is near the text colour in brightness, but much warmer
      ## (red well over blue), so the warmest pixel tells them apart.
      let r = f.markOf(mark)
      let w = f.theme.roles[rlWarning]
      var warmest = -255
      for y in int(r.pos.y) ..< int(r.pos.y + r.size.y):
        for x in int(r.pos.x) ..< int(r.pos.x + r.size.x):
          let c = f.readPixel(x, y)
          warmest = max(warmest, int(c.r) - int(c.b))
      warmest > (int(w.r) - int(w.b)) * 6 div 10
    proc onPatchy(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
      case stage
      of 0:
        if f.laidOut and f.markOf("records.missing 2").size.x > 0 and wait > 5:
          let rows = f.core.sessions[0].records
          doAssert rows[PatchyShort].missing == 5 and rows[1].dead == PatchyDead.len
          doAssert f.markOf("records.header Missing").size.x > 0 and
            f.markOf("records.header Dead").size.x > 0 and
            f.markOf("records.header Traces").size.x > 0, "a column is not shown"
          warned = f.warm("records.missing " & $PatchyShort)
          calm = not f.warm("records.missing 0")
          next 1
      of 1: # sort by Missing: the short record first
        f.click("records.header Missing")
        if wait > 10:
          sortedShort = f.markOf("records.row " & $PatchyShort).pos.y <
            f.markOf("records.row 0").pos.y
          next 2
      of 2: # focus the list on the record shown (the first), then Up: the one
        # before it in that order (in file numbers 3, 1, 2: record 3, where the
        # file's order has none before record 1)
        f.click("records.row 0", focusing = true)
        if wait == 14: f.pressKey(skUp, true)
        if wait == 15: f.pressKey(skUp, false)
        if wait > 24:
          keyedInOrder = f.gatherShown == PatchyShort
          if shots.len > 0: discard f.savePng(shots / "records-missing.png")
          f.stop()
      else: f.stop()
      if overdue(wait, 2000, since): f.stop()
    let code3 = run(RunOptions(openPaths: @[fx.patchySegy()],
      windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onPatchy))
    doAssert code3 == 0
    doAssert warned, "the short record's missing count is not in the warning colour"
    doAssert calm, "a whole record's missing count is in the warning colour"
    doAssert sortedShort, "the sort by Missing did not put the short record first"
    doAssert keyedInOrder, "Up did not step in the order shown"
    echo "tguirecords: the columns, the warning colour, the sort and the keys in its order"

when isMainModule:
  main()
