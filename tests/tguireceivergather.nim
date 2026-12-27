## Show this receiver across the listed files, in the running frontend, headless, with real
## clicks: three shot files of one folder, each with a trace of one receiver; a right click on
## a trace of the first shows the menu with "Show this receiver across the listed files"
## (enabled, with its tooltip), a click collects the gather. The shown session holds one trace
## per listed shot, the trace the first shot's file kills among them, shown killed and marked K
## in the row of edits; the Headers window's Trace table has the Source file column, and Kill
## (or Restore) from the trace menu is made in the trace's file, said in Messages. On a gather
## the same menu item is dim.
##
## Seen to fail: with the clicks at a share of the plot's width instead of the view's traces,
## "the gather's edit was not made in its file" (the gather's three traces stand in the middle).
##
## Seen to fail: with the menu item not drawn, "the item is not in the trace menu"; with the
## Source file column left out, "the Source file column is not drawn"; with the refusal of
## `editTraces` put back (every gather edit refused), "the gather's edit was not made in its
## file"; with the killed
## trace left out of the gather (as before it was kept), "the gather has 2 traces, not 3". With
## the header-position choice on a gather still saying the header is being read, "the header tip
## still says it is being read". With the trace-edit transfer items enabled on the
## gather, "a trace edits picker opened on the gather". With Export's tip still saying
## the file on disk is not open, "the gather transfer tooltip did not say why".
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves rcvgather-menu.png and rcvgather-shown.png there.

import std/[monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, viewpixel, waiting]

const
  Shots = 3
  ItemMark = "plot.menu.gather"
  TransferItems = ["menu.Import trace edits...", "menu.Export trace edits..."]

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc shotFile(path: string; record: int64) =
  ## A record of 30 channels of the map fixture's survey: its X file places them.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 30:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record)
    k.time = 1_700_000_000.0 + float64(record * 60)
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](32)
    for i in 0 ..< buf.len: buf[i] = float32(int(record) * 10 + ch) * float32(i mod 7 - 3)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc main*() =
  withFixtures fx:
    # three shot records in one folder; the survey's S, R and X files, joined, give their
    # traces the receiver stations
    let dir = fx.dir / "shots"
    createDir(dir)
    var names: seq[string] = @[]
    for record in 1 .. Shots:
      shotFile(dir / ("shot" & $record & ".sgy"), record)
      names.add "shot" & $record & ".sgy"
    let (sps, _) = (fx.mapSps, 0)
    let xps = fx.mapXps
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var at: Vec2
    var problem = ""
    var killedBefore = 0
    var transferIndex = 0
    var transferTip = false
    var picked = false
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        discard f.savePng(shots / name)
    proc rightClick(f: FrameInfo; p: Vec2) =
      if wait == 3: f.pressMouse(p, true, button = 3)
      if wait == 5: f.pressMouse(p, false, button = 3)
    proc leftClick(f: FrameInfo; p: Vec2) =
      if wait == 2: f.moveMouse(p)
      if wait == 4: f.pressMouse(p, true)
      if wait == 6: f.pressMouse(p, false)
    proc onFrame(f: FrameInfo) =
      inc wait
      template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
      if f.index == 0: f.moveMouse(vec2(4, 4))
      let k = f.core.findPanel(MainPanel)
      case stage
      of 0:
        if f.core.panels[k].laidOut and f.core.tiles(k).len > 0 and wait > 5:
          f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: @[
            JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
            JoinFile(path: xps, kind: jkSps)])
          next 10
      of 10:
        if f.core.joinReport.serial > 0 and not f.core.importing and wait > 20:
          next 11
      of 11:
        # every trace of the first shot is killed in its file (so is the one at the receiver
        # clicked below), once its file is no longer being checked (an edit waits meanwhile:
        # asked again)
        let shot1 = f.core.sessions[0]
        if f.core.editsAt(shot1.path).has(teKilled, 29):
          f.apply Command(kind: ckBrowse, paths: @[dir])
          next 1
        elif wait mod 10 == 0:
          var all: seq[int] = @[]
          for t in 0 ..< shot1.len: all.add shot1.base + t
          f.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: all, on: true)
      of 1:
        if not f.core.fileList.scanning and f.core.fileList.folder == dir and wait > 5:
          # the shot's 30 traces: position 9 is a chosen inner trace (the click used to hit 8)
          at = f.tracePixel(9, 0.3)
          f.moveMouse(at)
          next 2
      of 2:
        f.rightClick(at)
        if wait > 8 and f.markOf(ItemMark).size.x > 0:
          doAssert f.markOf(ItemMark).size.x > 0, "the item is not in the trace menu"
          f.moveMouse(f.markOf(ItemMark).centre)
          next 3
      of 3:
        if wait > 6:
          f.shot("rcvgather-menu.png")
          next 4
      of 4:
        f.leftClick(f.markOf(ItemMark).centre)
        if wait > 8 and f.core.sessions.len == 1 and f.core.sessions[0].gathered and
            f.core.jobs.active.len == 0:
          let s = f.core.sessions[0]
          if s.len != Shots:
            problem = "the gather has " & $s.len & " traces, not " & $Shots
          for i in 0 ..< s.len:
            if s.gatherSource(i).extractFilename notin names:
              problem = "trace " & $i & " names no listed file: " & s.gatherSource(i)
          f.moveMouse(vec2(4, 4))
          next 5
      of 5:
        # open the trace table
        f.leftClick(f.markOf("headers.tab table").centre)
        if wait > 12 and f.markOf("table.row 0").size.x > 0:
          if f.markOf("table.header source file").size.x == 0:
            problem = "the Source file column is not drawn"
          if f.markOf("table.source 0").size.x == 0:
            problem = "the Source file column has no cell"
          next 6
      of 6:
        if wait == 3:
          # a trace of the gather, to look at its source in the status bar
          f.moveMouse(f.tracePixel(0, 0.5))
        if wait > 10:
          if f.markOf("plot.gather title").size.x == 0:
            problem = "the gather's title line is not drawn"
          # the first shot's trace (the gather's first, the earliest) is killed in its file:
          # it shows the kill, marked K over it
          if f.markOf("plot.header.edit 1").size.x == 0:
            problem = "the killed trace has no mark in the row of edits"
          if f.core.editsAt(f.core.sessions[0].path).shown.lists[teKilled] != @[0]:
            problem = "the gather does not show the kill"
          f.shot("rcvgather-shown.png")
          at = f.tracePixel(0, 0.3)
          f.moveMouse(at)
          next 7
      of 7:
        f.rightClick(at)
        if wait > 8 and f.markOf("plot.menu.kill").size.x > 0:
          killedBefore = f.core.log.len
          f.moveMouse(f.markOf("plot.menu.kill").centre)
          next 8
      of 8:
        f.leftClick(f.markOf("plot.menu.kill").centre)
        if wait > 10:
          var said = false
          for e in f.core.log:
            if "Edited on the receiver gather" in e.text: said = true
          if not said: problem = "the gather's edit was not made in its file"
          else:
            f.moveMouse(vec2(4, 4))
            next 20
      of 20:
        # the menu closed on the click: the pointer is in the corner, so put it back on the
        # trace and open the menu again
        if wait == 1: f.moveMouse(at)
        f.rightClick(at)
        if wait > 8 and f.markOf("plot.menu.kill").size.x > 0:
          if f.markOf("plot.menu.stamove").size.x == 0:
            problem = "the station move row is not in the gather's trace menu"
          else: next 21
      of 21:
        let row = f.markOf("plot.menu.stamove")
        if row.size.x == 0: next 20
        elif f.markOf("plot.menu.stamove.header").size.x == 0:
          if wait == 1 or wait mod 12 == 1: f.moveMouse(row.centre)
        else: next 22
      of 22:
        let item = f.markOf("plot.menu.stamove.header")
        if item.size.x == 0: next 21
        else:
          if wait == 1: f.moveMouse(item.centre)
          var tip = ""
          for n in f.markNames("plot.menu.stamove.header.tip:"): tip = n
          if tip.len > 0:
            if "not offered on a receiver gather" notin tip.toLowerAscii:
              problem = "the header tip says " & tip
            elif "still being read" in tip:
              problem = "the header tip still says it is being read"
            else:
              f.moveMouse(vec2(4, 4))
              next 23
      of 23:
        f.leftClick(vec2(4, 4))
        if wait > 8 and f.markOf("plot.menu.kill").size.x == 0: next 24
      of 24:
        f.leftClick(f.markOf("menu.Edit").centre)
        if wait > 7 and f.markOf(TransferItems[transferIndex]).size.x > 0: next 25
      of 25:
        let item = TransferItems[transferIndex]
        let expected = if transferIndex == 0: "a receiver gather takes no list of edits"
                       else: "A receiver gather is made in memory: show a source file to " &
                         "export its edits."
        if wait == 1: f.moveMouse(f.markOf(item).centre)
        for tip in f.markNames(item & ".tip:"):
          if expected in tip: transferTip = true
        if transferTip or wait > 60: next 26
      of 26:
        f.leftClick(f.markOf(TransferItems[transferIndex]).centre)
        if wait > 10:
          if picked: problem = "a trace edits picker opened on the gather"
          elif not transferTip: problem = "the gather transfer tooltip did not say why"
          else:
            inc transferIndex
            transferTip = false
            next (if transferIndex == TransferItems.len: 27 else: 25)
      of 27: f.stop()
      else: f.stop()
      if overdue(wait, 600, since) and problem.len == 0:
        problem = "stopped at stage " & $stage
        f.shot("rcvgather-debug.png")
      if problem.len > 0: f.stop()
    let code = run(RunOptions(openPaths: @[dir / names[0]], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame,
      dialogs: proc (kind: DialogKind; location: string): seq[string] =
      picked = true
      result = @[]))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
    doAssert stage == 27, "stopped at stage " & $stage
    echo "tguireceivergather: done"

when isMainModule:
  main()
