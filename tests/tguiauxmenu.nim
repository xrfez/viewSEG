## The plot's right-click menu marks an auxiliary trace for correlation, headless, on a
## synthetic record of three auxiliary traces and no seismic one.
##
## The Correlate button's refusal says what to do. Right-clicking the middle trace opens
## "Correlate auxiliary trace 2" with the line "Not marked: ..."; "In this file" marks the
## position (it is then in the file's edits) and the record is correlated; Shift... takes
## 500 through its popover (a value past the limit is refused in the core's words). With a
## project open, "In the project (every file)" marks the position there too; "In this file"
## unticked then writes an explicit "no" for the file. Undo takes the marks back one by one.
## A new project does not take over the marks made in the default project: the file, closed
## by the change and shown again, shows no mark and the plot is not correlated until the
## position is marked again with the new project open.
## The new project has its own empty reference archive, so the sweep is stored and chosen
## there before that second pass.
## The edits row shows the effective file or project mark on the middle trace and
## names the source on hover. A file opt-out clears the badge until it is undone.
## `VIEWSEG_SCREENSHOTS=<dir>` saves auxmenu-open.png and auxmenu-correlated.png there.
##
## Seen to fail: with the group drawn for seismic traces only, "no group on the auxiliary
## trace"; with "In this file" sending "forget" in place of "no" over a project mark, the
## file entry was missing; with the shift popover sending the project command for a file
## mark, the file kept 0. With the test expecting the no-project mark to survive a new
## project, "timed out in stage 13" (the mark is rightly gone, by the project's own records).
## With the plot left correlated after a new project dropped the mark, "the plot is still
## correlated after the new project: (true, false, true, 2)" (when the file stayed open).
##
## With the correlation badges omitted from the edits row, the file badge and tooltip
## did not appear.
## With badge-only traces left out of right-click picking, clicking the correlation bar
## opened the adjacent trace's edit menu. With the Correlate entry's tooltip drawn over its open
## submenu, "a tooltip was drawn over the open Correlate auxiliary trace submenu".
##
## Needs a display: run under the tester, which gives each file its own.

import std/[math, monotimes, options, os, strutils]
import parseSEG
import processSEG
import viewSEG/core/[edits, geometry, state]
import viewSEG/ui/imgui/[app, auxmarkmenu]
import utils/[fixtures, waiting]

const
  DtMs = 2.0
  Record = 600
  SweepLen = 100
  Unmarked = "Not marked: this trace is cut to the listen time, not correlated"
  Hint = "Right-click an auxiliary trace and mark it for correlation."

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc writeAux(path: string; sweep: openArray[float32]; traces = 3) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1,
    measurementSystem: 1, text: @["C01 auxiliary menu test"]))
  for i in 0 ..< traces:
    var buf = newSeq[float32](Record)
    for j in 0 ..< sweep.len: buf[j + 10 * (i mod 3)] = sweep[j]
    var k = initTraceKeys()
    k.traceCode = if i == 0: 5'i16 else: 6'i16
    k.status = tsAuxiliary
    k.record = 7.0
    k.ensemble = 10.0 + float64(i)
    k.channel = float64(i + 1)
    k.intervalUs = DtMs * 1000.0
    k.t0Ms = 0.0
    k.time = 1_700_000_000.0
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "the file did not close"

proc adjacentMarks() =
  withFixtures fx:
    let path = fx.dir / "dense.sgy"
    writeAux(path, [1'f32], 320)
    var stage = 0
    var clicked = 0
    var finished = false
    proc onFrame(f: FrameInfo) =
      let plot = f.markOf("plot.data")
      let k = f.core.findPanel(MainPanel)
      if stage == 0 and plot.size.x > 0 and k >= 0 and f.core.sessions.len > 0 and
          not f.core.editsChecking(path):
        var v = f.core.panels[k].view
        v.traces = Span(lo: 0, hi: plot.size.x / 2.7)
        f.showView(v)
        f.apply Command(kind: ckEdit, panel: MainPanel, edited: @[f.core.sessions[0].base + 5],
          edit: teKilled, on: true)
        f.apply Command(kind: ckFileAuxMark, auxFile: path, auxPosition: 7, auxMarked: amMarked)
        stage = 1
      elif stage == 1:
        let correlation = f.markOf("plot.header.aux 7 CF")
        let kill = f.markOf("plot.header.edit 6")
        if correlation.size.x > 0 and correlation.size.x < 3 and kill.size.x > 0:
          let point = correlation.centre
          if f.markNames("plot.header.edit tip ") ==
              @["plot.header.edit tip Marked for correlation in this file"]:
            doAssert abs(point.x - (kill.pos.x + kill.size.x / 2)) <= 4,
              "the marks are too far apart to test the nearby kill"
            f.pressMouse(point, true, 3)
            f.pressMouse(point, false, 3)
            clicked = f.index
            stage = 2
          else:
            f.moveMouse(point)
      elif stage == 2 and f.index > clicked + 2:
        doAssert f.markOf("plot.editmenu").size.x == 0,
          "clicking the correlation bar opened the adjacent trace's edit menu"
        if f.markOf("plot.header menu").size.x > 0:
          finished = true
          f.stop()
      if f.index > 500: f.stop()
    let code = run(RunOptions(openPaths: @[path], windowSize: (730, 720), theme: forceDark,
      configDir: some(fx.dir / "config"), userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0 and finished, "the adjacent badges did not open the header menu"

proc main*() =
  withFixtures fx:
    let folder = fx.dir / "data"
    let config = fx.dir / "config"
    createDir(folder)
    createDir(config)
    let sweep = linearSweep(8.0, 80.0, float64(SweepLen) * DtMs, DtMs).sweepSamples(float32)
    let path = folder / "aux-only.sgy"
    writeAux(path, sweep)
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var pos = 0 # the auxiliary position the menu showed
    var shotOpen, shotDone, fileBadgeSeen, auxTip = false
    var again = false # the marking stages run a second time, with the project open
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    template mainPanel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]
    proc click(f: FrameInfo; q: Vec2; button = 1) =
      f.moveMouse(q)
      f.pressMouse(q, true, button)
      f.pressMouse(q, false, button)
    proc entry(f: FrameInfo): tuple[has: bool; entry: AuxMarkEntry] =
      for e in f.core.editsAt(path).auxMarks:
        if e.position == pos: return (true, e)
      (false, AuxMarkEntry(position: pos))
    proc has(f: FrameInfo; prefix: string): bool =
      f.markNames(prefix).len > 0
    proc said(f: FrameInfo; part: string): bool =
      for e in f.core.log:
        if part in e.text: return true
    proc seen(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0
    proc plotMark(f: FrameInfo; label, source: string): bool =
      let mark = "plot.header.aux " & $pos & " " & label
      let area = f.markOf(mark)
      if area.size.x > 0:
        doAssert f.markNames("plot.header.aux ") == @[mark],
          "the plot marked the wrong auxiliary traces"
        if area.size.x >= 8: # letters, not a bar
          let drawn = f.markNames("plot.header.auxtext " & $pos & " ")
          doAssert drawn.len == 1 and label in drawn[0],
            "the badge letters " & label & " were not drawn: " & $drawn
        f.moveMouse(area.centre)
        return f.markNames("plot.header.edit tip ") ==
          @["plot.header.edit tip Marked for correlation in " & source]

    proc onFrame(f: FrameInfo) =
      inc wait
      template next() = (stage, wait, since) = (stage + 1, 0, getMonoTime())
      template menuClick(mark: string) =
        # the menu closes after a click on an item; a click every few frames until it has
        if wait mod 6 == 3: f.click(f.markOf(mark).centre)
      let plot = f.markOf("plot.data")
      case stage
      of 0: # open, store a sweep, choose it, ask to correlate
        if wait == 1 and shots.len > 0: f.keepInMainWindow
        if wait > 10 and f.mainPanel.laidOut and plot.size.x > 0 and f.core.referencesLoaded and
            f.core.sessions.len > 0 and not f.core.editsChecking(f.core.sessions[0].path):
          f.apply Command(kind: ckStoreReference, refStore: StoredReference(
            name: "sweep", trace: f.core.sessions[0].base, fromMs: 0,
            toMs: float64(SweepLen - 1) * DtMs))
          next()
      of 1:
        if f.core.references.entries.len == 1:
          f.apply Command(kind: ckSelectReference, refId: f.core.references.entries[0].id)
          f.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
          next()
      of 2: # refused, with what to do
        if f.said("no auxiliary trace is marked for correlation"): next()
        elif wait > 300: failed = "no refusal said"
      of 3: # right-click the middle trace
        if f.has("plot.menu.aux "): next()
        elif wait mod 10 == 2: f.click(plot.centre, 3)
        if f.has("plot.menu.aux "):
          pos = parseInt(f.markNames("plot.menu.aux ")[0].split(' ')[^1])
          let hover = f.core.selection.hover
          let local = hover - f.core.sessions[0].base
          if hover < 0 or pos != local + 1:
            failed = "the menu says trace " & $pos & " over trace " & $(local + 1)
      of 4: # open the group
        if f.seen("plot.menu.aux.file"):
          # the pointer rests on the entry: its tooltip is not drawn over the open submenu
          auxTip = auxTip or f.has("plot.menu.aux.tip")
          if not f.has("plot.menu.aux.state " & Unmarked):
            failed = "the line says " & $f.markNames("plot.menu.aux.state")
          if shots.len > 0 and not shotOpen and wait > 8:
            createDir(shots)
            discard f.savePng(shots / "auxmenu-open.png")
            shotOpen = true
          if (shots.len == 0 or shotOpen) and wait > 90:
            if shots.len > 0: discard f.savePng(shots / "tip-aux.png")
            next()
        elif wait mod 6 == 3: f.click(f.markOf("plot.menu.aux").centre)
      of 5: # mark it in this file
        if f.entry.has: next()
        else: menuClick("plot.menu.aux.file")
      of 6:
        if not (f.entry.entry.marked and f.entry.entry.ms == 0.0):
          failed = "the file's mark is " & $f.entry
        elif not fileBadgeSeen:
          fileBadgeSeen = f.plotMark("CF", "this file")
          if wait > 300: failed = "the file badge and tooltip did not appear"
        elif not f.core.correlateOn:
          # the refusal turned the button off: press it again, as a user would
          f.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
        elif f.mainPanel.laidOut and f.core.sessions.len > 1 and f.core.correlateOn:
          # correlated: the derived view is shown
          var derived = false
          for s in f.core.sessions:
            if s.derived: derived = true
          if derived and not f.core.correlating and f.seen("plot.header.aux " & $pos & " CF"):
            next()
          elif wait > 600: failed = "the correlated view did not show the file badge"
        elif wait > 600: failed = "the marked file was not correlated"
      of 7: # the shift: open the popover, refuse a huge value, take 500
        if f.seen("plot.auxshift field"): next()
        elif f.seen("plot.menu.aux.shift"): menuClick("plot.menu.aux.shift")
        elif f.has("plot.menu.aux "):
          if wait mod 6 == 3: f.click(f.markOf("plot.menu.aux").centre)
        elif wait mod 10 == 2: f.click(plot.centre, 3)
      of 8:
        let box = f.markOf("plot.auxshift field")
        if not f.typing:
          if wait mod 8 == 3: f.click(box.centre)
        elif f.has("plot.auxshift typed 700000"):
          if not f.has("plot.auxshift refused a shift of 700000"):
            failed = "a shift of 700000 ms was not refused: " & $f.markNames("plot.auxshift")
          else:
            f.pressKey(skEnter, true) # Enter on a refused value sends nothing
            f.pressKey(skEnter, false)
            next()
        elif wait mod 8 == 5: f.typeText("700000")
        if wait > 300: failed = "the popover did not take the keyboard"
      of 9: # click the field again (it selects its text), then type 500 over it
        if f.entry.entry.ms != 0.0: failed = "a refused shift was kept: " & $f.entry
        elif f.has("plot.auxshift typed 500"): next()
        elif not f.typing:
          if wait mod 8 == 3: f.click(f.markOf("plot.auxshift field").centre)
        elif f.has("plot.auxshift typed 700000") and wait mod 6 == 1: f.typeText("500")
      of 10:
        if wait mod 6 == 1:
          f.pressKey(skEnter, true)
          f.pressKey(skEnter, false)
        if f.entry.has and f.entry.entry.ms == 500.0:
          if shots.len > 0 and not shotDone:
            if wait mod 20 == 0: # the corrected view needs a moment
              createDir(shots)
              discard f.savePng(shots / "auxmenu-correlated.png")
              shotDone = true
          elif again: (stage, wait, since) = (12, 0, getMonoTime())
          else: next()
        elif wait > 300: failed = "the shift is " & $f.entry
      of 11: # a new project: the marks made with no project are not carried into it
        # the start's project (the default) is being opened: a project made meanwhile is refused
        if wait == 1 and not f.core.inProject: wait = 0
        if wait == 1:
          f.apply Command(kind: ckNewProject, projectPath: fx.dir / "job",
            dataFolders: @[folder])
        if f.core.project.dir == fx.dir / "job":
          (stage, wait, since) = (18, 0, getMonoTime())
        elif wait > 600: failed = "the project did not open"
      of 12:
        if f.has("plot.menu.aux "):
          if f.seen("plot.menu.aux.project"): next()
          elif f.seen("plot.menu.aux.file"): discard
          elif wait mod 6 == 3: f.click(f.markOf("plot.menu.aux").centre)
        elif wait mod 10 == 2: f.click(plot.centre, 3)
      of 13:
        var inProject = false
        for e in f.core.projectAuxMarks:
          if e.position == pos and e.marked and e.ms == 500.0: inProject = true
        if inProject: next()
        else: menuClick("plot.menu.aux.project")
      of 14: # untick in the file: the project marks it, so the file writes "no"
        if f.has("plot.menu.aux "):
          if f.seen("plot.menu.aux.file"):
            let e = f.entry
            if e.has and not e.entry.marked:
              if not f.has("plot.header.aux "): next()
              elif wait > 300: failed = "the file opt-out left a correlation badge"
            else: menuClick("plot.menu.aux.file")
          elif wait mod 6 == 3: f.click(f.markOf("plot.menu.aux").centre)
        elif wait mod 10 == 2: f.click(plot.centre, 3)
      of 15: # Undo takes the "no" back, then the shift, then the first mark
        f.apply Command(kind: ckUndoEdit, panel: MainPanel)
        next()
      of 16:
        if not (f.entry.has and f.entry.entry.marked and f.entry.entry.ms == 500.0):
          failed = "undo of the no left " & $f.entry
        else:
          f.apply Command(kind: ckUndoEdit, panel: MainPanel)
          f.apply Command(kind: ckUndoEdit, panel: MainPanel)
          next()
      of 17:
        if f.entry.has: failed = "undo did not take the first mark back: " & $f.entry
        elif f.plotMark("CP", "the project"):
          f.apply Command(kind: ckAuxWindow, onScreen: true)
          (stage, wait, since) = (21, 0, getMonoTime())
        elif wait > 300: failed = "the project badge and tooltip did not appear"
      of 18: # the change closed the file (D368); shown again, it shows what the project holds
        # for it: no mark, not correlated
        if wait == 1: f.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        var derived = false
        for s in f.core.sessions:
          if s.derived: derived = true
        if f.core.sessions.len == 0 or not f.mainPanel.laidOut or
            f.core.editsChecking(f.core.sessions[0].path):
          if overdue(wait, 600, since): failed = "the file was not shown again in the project"
        elif f.entry.has: failed = "the new project carried the file's mark: " & $f.entry
        elif derived or f.core.correlating: # (the button may stay on: the file is a new one)
          if wait > 300:
            failed = "the plot is still correlated after the new project: " &
              $(derived, f.core.correlating, f.core.correlateOn, f.core.sessions.len)
        elif wait > 30:
          again = true # mark again, with the project open (stages 3 to 10)
          (stage, wait, since) = (19, 0, getMonoTime())
      of 19: # a new project has its own archive: store the sweep there, as with no project
        if f.core.referencesLoaded and f.core.sessions.len > 0:
          var base = -1
          for s in f.core.sessions:
            if not s.derived: base = s.base
          if base >= 0:
            f.apply Command(kind: ckStoreReference, refStore: StoredReference(
              name: "sweep", trace: base, fromMs: 0,
              toMs: float64(SweepLen - 1) * DtMs))
            next()
        elif wait > 300: failed = "the project's reference archive was not read"
      of 20:
        if f.core.references.entries.len == 1:
          f.apply Command(kind: ckSelectReference, refId: f.core.references.entries[0].id)
          (stage, wait, since) = (3, 0, getMonoTime())
        elif wait > 300: failed = "the sweep was not stored in the project"
      of 21: # the separate Aux window keeps its existing header
        let aux = f.core.auxIndex
        if aux >= 0 and f.core.tiles(aux).len > 0 and f.seen("aux.data"):
          doAssert not f.has("aux.header.aux "), "a Seismic badge appeared in the Aux window"
          f.stop()
        elif wait > 300: failed = "the Aux window did not draw"
      else:
        f.stop()
      if failed.len > 0 or overdue(f.index, 6000, since):
        if failed.len == 0: failed = "timed out in stage " & $stage
        f.stop()
    let code = run(RunOptions(openPaths: @[path], windowSize: (1400, 900),
      theme: forceDark, persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert not auxTip, "a tooltip was drawn over the open Correlate auxiliary trace submenu"
    doAssert withAuxHint("the file has no seismic traces and no auxiliary trace is marked " &
      "for correlation.").endsWith(Hint), "the status line gives no hint"
    doAssert withAuxHint("another note") == "another note"
  adjacentMarks()
  echo "tguiauxmenu: ok"

when isMainModule:
  main()
