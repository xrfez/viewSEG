## The Shot log window in the running frontend, headless: Project > Import shot
## log... reads the sample; the top line, row 0's time, a cell and a role line
## match; Allow editing starts off, so a double-click opens no box and Ctrl+Z
## does not undo a planted cell edit; ticked, a cell can be edited, escaped, and
## undone and redone; the shot table, once it has rows, is the grid, the follow
## and the map layer (each run keeps its own project database); Columns changes a role and
## flags a duplicated X; a filter and
## Problems only narrow the rows; another log clears the tick; removing the log
## leaves the window up, showing the shot table.
## A generated log of 100 000 rows is then scrolled, and those frames stay
## under the budget the other GUI tests use.
## Follow the plot starts unticked: a hover (the command the plot sends for the
## trace under the pointer) does not move the grid. Ticked, the grid scrolls to
## the row whose time is that trace's and the status line names it; a hover
## with no match leaves the scroll and says so. A repeated time is one shot
## (the first row kept), so that hover names that one row; the top line counts
## the table's 219 rows of the log's 220, and the row left out among its three
## problems.
## Allow editing stays off.
##
## Seen to fail: with the row 0 time left unmarked, "row 0 time was @[]".
## With editing left on (no tick), "a double-click opened a box while editing
## was off". With Ctrl+Z still taken while the tick was off, "Ctrl+Z undid a
## shot edit while editing was off".
## With follow applied while the tick was off, "a hover moved the grid while
## follow was off: edge 196 line Trace under the pointer: row 181, by time on 0".
## With the jump not scrolling, "the matched row was not shown: edge 30 line
## [Trace under the pointer: row 181, by time]". With a miss scrolling to row 0,
## "a miss did not leave the grid: edge 30 held 195 line [No row at this time]".
## With two rows scrolling to row 0, "two rows did not leave the grid: edge 30
## held 195 line [2 rows at this time]". With the table required to hold every
## file row, "the follow log was not shown": a repeated time is one shot.
##
## On a loaded log, Columns... has the Time pattern helps: choosing Time (UTC) for a column
## of Unix microseconds fills in `epoch microseconds`, and an item of the pick-list fills
## the box. Seen to fail: with the role choice not filling the pattern, "Time (UTC) on the
## loaded log did not happen"; with the pick-list's item not filling the box, "Unix seconds
## on the loaded log did not happen".
##
## An ignored column is not searched by the filter, and a name too long for the
## name box is cut between characters. Seen to fail: with the filter reading every
## column, "an ignored column is not filtered did not happen"; with the box cut
## anywhere, "the name box holds half a character".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.
##
## The follow tick takes an agent's shot log options, off and on. With the command applying
## nothing, "the window kept the tick the agent took off".
##
## A new project's import shows the column map before the log is loaded. A time the guess
## misses is chosen as GPSTB and then imported. With the log loaded before Apply,
## "the log was loaded before the map was accepted".
##
## The GPSTB cell is the shot's key: with editing allowed, a double-click and F2 open no
## box and Messages says why; Tab from the column before it passes it over (the box moves
## to a column right of the window's edge, so only the time box's absence is seen). Seen to fail:
## with the double-click opening the editor, "a double-click opened a box on the time
## cell"; with F2 opening it, "F2 opened a box on the time cell"; with Tab not passing
## over the time column, "Tab opened the time cell".
import std/[algorithm, math, monotimes, options, os, strutils, times, unicode]
import parseSEG
import viewSEG/core/[geometry, recordtime, shotlog, state]
import utils/records
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    limit: int
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

func median(xs: seq[float64]): float64 =
  var s = xs
  s.sort()
  if s.len == 0: NaN else: s[s.len div 2]

proc roleCol(f: FrameInfo; label: string): int =
  ## The column whose role line is `label`, or -1.
  result = -1
  const prefix = "shotlog.role "
  for n in f.markNames(prefix):
    let rest = n[prefix.len .. ^1]
    let sp = rest.find(' ')
    if sp > 0 and rest[sp + 1 .. ^1] == label:
      return parseInt(rest[0 ..< sp])

proc edgeRow(f: FrameInfo): int =
  result = -1
  for n in f.markNames("shotlog.edge "):
    return parseInt(n["shotlog.edge ".len .. ^1])

proc cellAt(f: FrameInfo; col: int): Rect =
  ## Where row 0's cell of column `col` was drawn.
  for n in f.markNames("shotlog.cell 0 " & $col & " "):
    return f.markOf(n)

proc refusals(f: FrameInfo): int =
  ## How many times Messages said a time cell cannot be edited.
  for e in f.core.log:
    if ShotTimeIsKey in e.text: inc result

proc summaryLine(f: FrameInfo): string =
  for n in f.markNames("shotlog.summary "):
    return n["shotlog.summary ".len .. ^1]

proc finishImport(f: FrameInfo; n: int) =
  ## A menu import stops on the column map, then may ask about shots the file
  ## lacks. Apply, then Keep, so the log still loads.
  if f.markOf("shotlog.import").size.x > 0:
    let apply = f.markOf("shotlog.apply")
    if apply.size.x > 0 and n mod 8 == 0: f.click(apply.centre)
  elif f.markOf("shotlog.question").size.x > 0:
    let keep = f.markOf("shotlog.question.keep")
    if keep.size.x > 0 and n mod 8 == 0: f.click(keep.centre)

proc followLineOf(f: FrameInfo): string =
  const prefix = "shotlog.followline "
  for n in f.markNames(prefix):
    return n[prefix.len .. ^1]

proc writeFollowSegd(path: string) =
  ## Three records, one trace each, a hundred seconds apart.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4))
  var samples = newSeq[float32](4)
  const times = [1_700_000_000.0, 1_700_000_100.0, 1_700_000_200.0]
  for i, t in times:
    var k = initTraceKeys()
    k.record = float64(i + 1)
    k.channel = 1
    k.intervalUs = 2000
    k.t0Ms = 0
    k.time = t
    k.status = tsLive
    w.writeTrace(k, samples)
  doAssert w.close().len == 0, "the follow SEG-D was not written"

proc recordTimes(path: string): array[3, int64] =
  ## The UTC microseconds the file actually stores, leap seconds included.
  var f = openSeismic(path)
  doAssert f.len == 3, "the follow SEG-D has " & $f.len & " traces"
  for i in 0 .. 2:
    let t = f.timeZeroOfRecord(i)
    doAssert t.isSome, "trace " & $i & " has no time"
    result[i] = t.get
  f.close()

proc writeFollowLog(path: string; times: array[3, int64]; rows, k: int) =
  ## Row `k` matches trace 2; rows 8 and 9 match trace 1; trace 0 matches none.
  var f = open(path, fmWrite)
  f.writeLine("shot point,UTC microseconds")
  for i in 0 ..< rows:
    var us = times[0] - 86_400_000_000 + int64(i)
    if i == 8 or i == 9: us = times[1]
    elif i == k: us = times[2]
    f.writeLine($(10_000 + i) & "," & $us)
  f.close()

proc writeBig(path: string; n: int) =
  var f = open(path, fmWrite)
  f.writeLine("shot point,X,Y,gpstb")
  for i in 1 .. n:
    f.writeLine($i & "," & $i & ".5," & $(i + 1) & "," & $(1_300_000_001_000_000'i64 + i))
  f.close()

proc runOpts(fx: Fixtures; hook: DialogHook; config = "config"): RunOptions =
  RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
    configDir: some(fx.dir / config), logDir: some(fx.dir / "logs"),
    indexCacheDir: some(fx.dir / "cache"),
    userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
    dialogs: hook)

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "logs")
    for name in ["config", "config-big", "config-follow"]:
      createDir(fx.dir / name)
    let root = currentSourcePath().parentDir.parentDir
    let sample = root / "samples" / "land" / "shotlog.csv"
    let bad = fx.dir / "bad-shotlog.csv"
    let big = fx.dir / "big-shotlog.csv"
    # times after the sample's, so the two rows join the table after its 200
    writeFile(bad, "shot point,X,Y,gpstb,stamp\n" &
      "1,10,20,1393290000000000,1709251200000000\n" &
      "2,not-a-number,21,1393290001000000,1709251210000000\n")
    writeBig(big, 100_000)
    let segd = fx.dir / "follow.sgd"
    let followLog = fx.dir / "follow-shotlog.csv"
    const followRows = 220
    const followRow = 180
    writeFollowSegd(segd)
    let times = recordTimes(segd)
    writeFollowLog(followLog, times, followRows, followRow)
    let gridShot = root / ".scratch" / "shotlog-grid.png"
    let dockedShot = root / ".scratch" / "shotlog-docked.png"
    let columnsShot = root / ".scratch" / "shotlog-columns.png"
    let choicesShot = root / ".scratch" / "shotlog-choices.png"
    let nameShot = root / ".scratch" / "shotlog-name.png"
    let editShot = root / ".scratch" / "shotlog-edit.png"
    let allowShot = root / ".scratch" / "shotlog-allow.png"
    createDir(gridShot.parentDir)

    block sampleLog:
      var nextPath = sample
      var asked: seq[DialogKind]
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        asked.add kind
        if kind == dkShotLog: @[nextPath] else: @[]
      var steps: seq[Step]
      var wait = 0
      var since = getMonoTime()
      var yCol = -1
      var seqCol = -1
      var pointCol = -1
      var filterAt = vec2(0, 0)
      var why = ""
      var problemRow = ""
      proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool;
          limit = 400) =
        steps.add Step(name: name, limit: limit, act: act, done: done)
      proc noop(f: FrameInfo) = discard
      proc doubleClick(f: FrameInfo; at: Vec2; n: int) =
        if n == 2: f.moveMouse(at)
        if n == 3: f.pressMouse(at, true)
        if n == 4: f.pressMouse(at, false)
        if n == 5: f.pressMouse(at, true)
        if n == 6: f.pressMouse(at, false)

      step("the bar", proc (f: FrameInfo) =
        f.resizeWindow(1920, 1080)
        f.keepInMainWindow(),
        proc (f: FrameInfo): bool =
          f.markOf("menu.Project").size.x > 0 and f.windowSize == (1920, 1080))
      step("Project", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
        proc (f: FrameInfo): bool = f.markOf("menu.Import shot log...").size.x > 0)
      # the summary ends with where the log is kept: the open project, the default one
      step("import the sample", proc (f: FrameInfo) =
        f.click(f.markOf("menu.Import shot log...").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
            return false
          let line = f.summaryLine
          let point = roleCol(f, "SourcePoint")
          if "shotlog.csv" in line and "200 rows" in line:
            doAssert f.markNames("shotlog.time 0 2024-03-01 00:00:00.000000").len > 0,
              "row 0 time was " & $f.markNames("shotlog.time 0 ")
          result = "shotlog.csv" in line and "200 rows" in line and "22 columns" in line and
            line.endsWith("default") and point >= 0 and
            f.windowPlace("shotlog").inSight and
            ("shotlog.cell 0 " & $point & " 1000") in f.markNames("shotlog.cell 0 ") and
            f.markNames("shotlog.time 0 2024-03-01 00:00:00.000000").len > 0
          if result:
            pointCol = point
            doAssert asked == @[dkShotLog], "asked for " & $asked
            doAssert f.windowPlace("shotlog").docked, "the Shot log is not docked"
            doAssert f.savePng(dockedShot), "the docked screenshot was not written"
            doAssert f.savePng(gridShot), "the grid screenshot was not written"
        , 2000)
      step("room for the controls", proc (f: FrameInfo) =
        # the pane under the plot is low: the window is floated to reach its controls
        f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
          "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n"),
        proc (f: FrameInfo): bool =
          f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
            f.markOf("shotlog.columns").size.x > 0)

      var pointAt = vec2(0, 0)
      var fileCol = -1
      var fileAt = vec2(0, 0)
      var planted = 0.0
      step("double-click edits nothing", proc (f: FrameInfo) =
        pointAt = f.markOf("shotlog.cell 0 " & $pointCol & " 1000").centre
        f.moveMouse(pointAt),
        proc (f: FrameInfo): bool =
          f.doubleClick(pointAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "a double-click opened a box while editing was off"
          if wait < 12: return false
          f.markOf("shotlog.allowbox").size.x > 0 and
            f.markNames("shotlog.allowon").len == 0 and
            f.markOf("shotlog.undo").size.x == 0 and
            ("shotlog.cell 0 " & $pointCol & " 1000") in f.markNames("shotlog.cell 0 "))
      proc tablePoint(f: FrameInfo; row: int): float64 =
        let v = f.core.shotTableView
        if v == nil or row < 0 or row >= v.view.rows.len: NaN else: v.view.rows[row].shotPoint
      step("the shot table loads", noop, proc (f: FrameInfo): bool =
        let v = f.core.shotTableView
        if v == nil or v.view.rows.len != 200 or v.layer == nil: return false
        let on = f.core.shotTableOnMap
        result = on.layers == 1 and on.points == v.layer[].points[prSource].len and
          on.points > 0 and f.core.shotTableFollow
      , 2000)
      step("plant a cell edit", proc (f: FrameInfo) =
        planted = tablePoint(f, 1)
        let cmd = Command(kind: ckEditShotCell, logIndex: 0, logRow: 1,
          logCol: pointCol, logCell: "7777")
        f.apply(cmd),
        proc (f: FrameInfo): bool =
          tablePoint(f, 1) == 7777.0
      , 2000)
      step("Ctrl+Z leaves the edit", proc (f: FrameInfo) =
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skZ, true, {smCtrl}),
        proc (f: FrameInfo): bool =
          if wait == 4:
            f.pressKey(skZ, false, {smCtrl})
            f.pressKey(skCtrl, false)
          if tablePoint(f, 1) != 7777.0:
            doAssert false, "Ctrl+Z undid a shot edit while editing was off"
          if wait < 10: return false
          result = tablePoint(f, 1) == 7777.0 and planted != 7777.0)
      step("Allow editing", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.allowbox").centre),
        proc (f: FrameInfo): bool =
          if f.markNames("shotlog.allowon").len == 0 and wait mod 8 == 0:
            f.click(f.markOf("shotlog.allowbox").centre)
          f.markNames("shotlog.allowon").len > 0 and f.markOf("shotlog.undo").size.x > 0)
      step("edit a cell", proc (f: FrameInfo) =
        pointAt = f.markOf("shotlog.cell 0 " & $pointCol & " 1000").centre
        f.moveMouse(pointAt),
        proc (f: FrameInfo): bool =
          f.doubleClick(pointAt, wait)
          f.markOf("shotlog.editbox").size.x > 0 and f.typing)
      var typed = false
      step("type and Enter", proc (f: FrameInfo) =
        typed = false,
        proc (f: FrameInfo): bool =
          if not typed and f.typing and
              f.markNames("shotlog.edittext 1000").len > 0:
            f.typeText("4242")
            typed = true
          if typed and f.markNames("shotlog.edittext 4242").len > 0:
            if wait mod 8 == 0: f.pressKey(skEnter, true)
            if wait mod 8 == 1: f.pressKey(skEnter, false)
          why = $f.markNames("shotlog.edittext ")
          if wait < 8: return false
          let cell = "shotlog.cell 0 " & $pointCol & " 4242"
          cell in f.markNames("shotlog.cell 0 ") and
            tablePoint(f, 0) == 4242.0 and
            f.markNames("shotlog.edited 0 " & $pointCol).len > 0
      , 2000)
      step("open another cell", proc (f: FrameInfo) =
        fileCol = roleCol(f, "FFID")
        fileAt = f.markOf("shotlog.cell 0 " & $fileCol & " 5000").centre
        f.moveMouse(fileAt),
        proc (f: FrameInfo): bool =
          if fileCol < 0: return false
          f.doubleClick(fileAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0 and
              f.markNames("shotlog.edited 0 " & $pointCol).len > 0 and
              f.markNames("shotlog.allowon").len > 0:
            doAssert f.savePng(editShot), "the edit screenshot was not written"
            doAssert f.savePng(allowShot), "the allow-editing screenshot was not written"
            return true
          false)
      var escaped = false
      step("Escape leaves it", proc (f: FrameInfo) =
        escaped = false,
        proc (f: FrameInfo): bool =
          if not escaped and f.typing and
              f.markNames("shotlog.edittext 5000").len > 0:
            f.typeText("9999")
            escaped = true
          if f.markNames("shotlog.edittext 9999").len > 0:
            if wait mod 8 == 0: f.pressKey(skEscape, true)
            if wait mod 8 == 1: f.pressKey(skEscape, false)
          if wait < 8: return false
          ("shotlog.cell 0 " & $fileCol & " 5000") in f.markNames("shotlog.cell 0 ") and
            f.markOf("shotlog.editbox").size.x == 0)
      step("Ctrl+Z restores", proc (f: FrameInfo) =
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skZ, true, {smCtrl}),
        proc (f: FrameInfo): bool =
          if wait == 4:
            f.pressKey(skZ, false, {smCtrl})
            f.pressKey(skCtrl, false)
          if wait < 6: return false
          ("shotlog.cell 0 " & $pointCol & " 1000") in f.markNames("shotlog.cell 0 ") and
            tablePoint(f, 0) == 1000.0
      , 2000)
      step("Ctrl+Y puts the edit back", proc (f: FrameInfo) =
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skY, true, {smCtrl}),
        proc (f: FrameInfo): bool =
          if wait == 4:
            f.pressKey(skY, false, {smCtrl})
            f.pressKey(skCtrl, false)
          if wait < 6: return false
          ("shotlog.cell 0 " & $pointCol & " 4242") in f.markNames("shotlog.cell 0 ") and
            tablePoint(f, 0) == 4242.0
      , 2000)
      var timeCol = -1
      var timeAt = vec2(0, 0)
      var timeText = ""
      var said = 0
      step("double-click the time cell", proc (f: FrameInfo) =
        timeCol = roleCol(f, "GPSTB")
        timeAt = f.cellAt(timeCol).centre
        timeText = f.core.shotCell(0, 0, timeCol)
        said = f.refusals
        f.moveMouse(timeAt),
        proc (f: FrameInfo): bool =
          doAssert timeCol >= 0 and timeText.len > 0, "no GPSTB column"
          f.doubleClick(timeAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "a double-click opened a box on the time cell"
          wait > 12 and f.refusals > said and f.core.shotCell(0, 0, timeCol) == timeText)
      step("F2 on the time cell", proc (f: FrameInfo) =
        said = f.refusals
        f.pressKey(skF2, true),
        proc (f: FrameInfo): bool =
          if wait == 3: f.pressKey(skF2, false)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "F2 opened a box on the time cell"
          wait > 12 and f.refusals > said)
      var indexAt = vec2(0, 0)
      var indexText = ""
      var tabbed = -1
      step("Tab passes over the time cell", proc (f: FrameInfo) =
        indexAt = f.cellAt(timeCol - 1).centre
        indexText = f.core.shotCell(0, 0, timeCol - 1)
        said = f.refusals
        tabbed = -1
        f.moveMouse(indexAt),
        proc (f: FrameInfo): bool =
          if tabbed < 0:
            f.doubleClick(indexAt, wait)
            if wait > 8 and f.typing and
                ("shotlog.edittext " & indexText) in f.markNames("shotlog.edittext "):
              f.pressKey(skTab, true)
              tabbed = wait
            return false
          if wait == tabbed + 1: f.pressKey(skTab, false)
          let open = f.markNames("shotlog.edittext ")
          why = $tabbed & " " & $open
          if ("shotlog.edittext " & timeText) in open:
            doAssert false, "Tab opened the time cell"
          # the next column is right of the window's edge: its box is not drawn
          wait > tabbed + 12 and ("shotlog.edittext " & indexText) notin open and
            f.refusals == said)
      step("editing off and on ends that edit", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.allowbox").centre),
        proc (f: FrameInfo): bool =
          if wait mod 16 == 8 and f.markNames("shotlog.allowon").len == 0:
            f.click(f.markOf("shotlog.allowbox").centre)
          wait > 12 and f.markNames("shotlog.allowon").len > 0 and
            f.markOf("shotlog.editbox").size.x == 0)

      step("Columns...", proc (f: FrameInfo) = f.click(f.markOf("shotlog.columns").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.guess").size.x == 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.columns").centre)
        yCol = roleCol(f, "Y")
        pointCol = roleCol(f, "SourcePoint")
        yCol >= 0 and pointCol >= 0 and f.markOf("shotlog.guess").size.x > 0 and wait > 12)
      step("shot point becomes X", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.rolecombo " & $pointCol).centre),
        proc (f: FrameInfo): bool =
          let item = f.markOf("shotlog.roleitem " & $pointCol & " X")
          if item.size.x > 0 and wait == 4: f.click(item.centre)
          if f.markNames("shotlog.duplicate X").len > 0:
            doAssert f.savePng(columnsShot), "the columns screenshot was not written"
            return true
          false)
      step("Cancel", proc (f: FrameInfo) = f.click(f.markOf("shotlog.cancel").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.cancel").size.x > 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.cancel").centre)
        f.markOf("shotlog.grid").size.x > 0 and roleCol(f, "SourcePoint") == pointCol)

      step("Columns again", proc (f: FrameInfo) = f.click(f.markOf("shotlog.columns").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.guess").size.x == 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.columns").centre)
        seqCol = roleCol(f, "SEQ")
        seqCol >= 0 and f.markOf("shotlog.rolecombo " & $seqCol).size.x > 0 and wait > 12)
      step("sequence becomes ignored", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.rolecombo " & $seqCol).centre),
        proc (f: FrameInfo): bool =
          let item = f.markOf("shotlog.roleitem " & $seqCol & " Ignore")
          if item.size.x > 0 and wait == 4:
            # the choices, in the order and the spelling the dialog promises
            const choices = ["Ignore", "Time (UTC)", "GPSTB", "SEQ", "FFID", "Status",
              "SailLine", "SourceLine", "SourcePoint", "Index", "Depth", "Water Depth",
              "X", "Y", "Z", "SourceType", "SourceID", "Uphole", "User defined"]
            let listed = f.markNames("shotlog.roleitem " & $seqCol & " ")
            doAssert listed.len == choices.len, $listed
            var lastY = -1.0'f32
            for choice in choices:
              let at = f.markOf("shotlog.roleitem " & $seqCol & " " & choice)
              doAssert at.size.x > 0 and at.pos.y > lastY, "choice out of order: " & choice
              lastY = at.pos.y
            doAssert f.savePng(choicesShot), "the choices screenshot was not written"
            f.click(item.centre)
          f.markNames("shotlog.role " & $seqCol & " Ignore").len > 0)
      step("Apply", noop, proc (f: FrameInfo): bool =
        if f.markOf("shotlog.apply").size.x > 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.apply").centre)
        # an ignored column is not in the grid at all, nor in the table behind it
        f.markOf("shotlog.grid").size.x > 0 and
          f.core.shotLogMap(0).roles[seqCol] == crIgnored and
          f.markNames("shotlog.role " & $seqCol & " ").len == 0 and
          f.core.shotView(0).rows[0].sequence.isNone
      , 2000)
      var nameCol = -1
      step("Columns for a name", proc (f: FrameInfo) = f.click(f.markOf("shotlog.columns").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.guess").size.x == 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.columns").centre)
        for n in f.markNames("shotlog.name "):
          if nameCol < 0: nameCol = parseInt(n["shotlog.name ".len .. ^1])
        nameCol >= 0 and f.markOf("shotlog.name " & $nameCol).size.x > 0 and wait > 12)
      step("a system name is refused", proc (f: FrameInfo) =
        let at = f.markOf("shotlog.name " & $nameCol).centre
        f.moveMouse(at),
        proc (f: FrameInfo): bool =
          let at = f.markOf("shotlog.name " & $nameCol).centre
          if wait == 3: f.pressMouse(at, true)
          if wait == 5: f.pressMouse(at, false)
          # the box holds the header's name: clear it, then type
          if wait == 7: f.pressKey(skEnd, true)
          if wait == 8: f.pressKey(skEnd, false)
          if wait in 10 .. 50 and wait mod 2 == 0: f.pressKey(skBackspace, true)
          if wait in 11 .. 51 and wait mod 2 == 1: f.pressKey(skBackspace, false)
          if wait == 60: f.typeText("source_line")
          if wait > 70 and f.markNames("shotlog.nameproblem " & $nameCol).len > 0:
            doAssert f.savePng(nameShot), "the name screenshot was not written"
            return true
          false
      , 2000)
      step("Cancel the name", proc (f: FrameInfo) = f.click(f.markOf("shotlog.cancel").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.cancel").size.x > 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.cancel").centre)
        f.markOf("shotlog.grid").size.x > 0 and f.markOf("shotlog.guess").size.x == 0)

      proc roleAt(f: FrameInfo; role: ColumnRole): int =
        result = -1
        for c, r in f.core.shotLogMap(0).roles:
          if r == role: return c
      step("a long name", proc (f: FrameInfo) =
        var m = f.core.shotLogMap(0)
        m.names[nameCol] = repeat("é", 40) # 80 bytes: more than the box holds
        f.apply(Command(kind: ckRemapShotLog, logIndex: 0, logMap: m)),
        proc (f: FrameInfo): bool =
          f.core.shotLogMap(0).names[nameCol].len == 80)
      step("Columns for the long name", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.columns").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.guess").size.x == 0 and wait mod 8 == 0:
            f.click(f.markOf("shotlog.columns").centre)
          for n in f.markNames("shotlog.nametext " & $nameCol & " "):
            # the box keeps whole characters: a name cut mid-character is not text
            let shown = n["shotlog.nametext ".len + ($nameCol).len + 1 .. ^1]
            doAssert validateUtf8(shown) == -1, "the name box holds half a character"
            doAssert shown.len in 40 .. 63 and shown.startsWith("éé"), shown
            return true
          false)
      step("Cancel the long name", proc (f: FrameInfo) = f.click(f.markOf("shotlog.cancel").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.cancel").size.x > 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.cancel").centre)
        f.markOf("shotlog.grid").size.x > 0 and f.markOf("shotlog.guess").size.x == 0)
      step("the filter", proc (f: FrameInfo) =
        filterAt = f.markOf("shotlog.filter").centre
        f.moveMouse(filterAt), proc (f: FrameInfo): bool =
        let box = f.markOf("shotlog.filter")
        if box.size.x > 0: filterAt = box.centre
        let begun = f.markNames("shotlog.filtered ").len > 0 or
          f.markNames("shotlog.filtering").len > 0
        if not begun and wait == 8: f.pressMouse(filterAt, true)
        if not begun and wait == 10: f.pressMouse(filterAt, false)
        if not begun and wait == 14: f.typeText("5000")
        if not begun and wait == 40: f.pressMouse(filterAt, true)
        if not begun and wait == 42: f.pressMouse(filterAt, false)
        if not begun and wait == 46: f.typeText("5000")
        why = "filter " & $box.size & " " & $f.markNames("shotlog.filtered ")
        if wait < 20: return false
        "shotlog.filtered 1" in f.markNames("shotlog.filtered ")
      , 2000)
      step("an ignored column is not filtered", proc (f: FrameInfo) =
        var m = f.core.shotLogMap(0)
        m.roles[roleAt(f, crFileNumber)] = crIgnored
        f.apply(Command(kind: ckRemapShotLog, logIndex: 0, logMap: m)),
        proc (f: FrameInfo): bool =
          # 5000 is the first file number, which is no longer shown: no row has it
          wait > 20 and "shotlog.filtered 0" in f.markNames("shotlog.filtered ")
      , 2000)

      step("Project again", proc (f: FrameInfo) =
        nextPath = bad
        f.click(f.markOf("menu.Project").centre),
        proc (f: FrameInfo): bool = f.markOf("menu.Import shot log...").size.x > 0)
      step("import a bad row", proc (f: FrameInfo) =
        f.click(f.markOf("menu.Import shot log...").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
            return false
          let line = f.summaryLine
          "bad-shotlog.csv" in line and "202 rows" in line and "1 problems" in line and
            line.endsWith("default") and f.markNames("shotlog.allowon").len == 0 and
            f.markOf("shotlog.allowbox").size.x > 0
        , 2000)
      step("Problems only", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.problemsbox").centre),
        proc (f: FrameInfo): bool =
          if f.markNames("shotlog.problemsonly").len == 0 and wait mod 8 == 0:
            f.click(f.markOf("shotlog.problemsbox").centre)
          f.markNames("shotlog.problemsonly").len > 0 and
            "shotlog.listed 1" in f.markNames("shotlog.listed "))
      step("Problems", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.tab Problems").centre),
        proc (f: FrameInfo): bool =
          if f.markNames("shotlog.problem ").len == 0 and wait mod 8 == 0:
            let tab = f.markOf("shotlog.tab Problems")
            why = "tab " & $tab & " empty " & $f.markNames("shotlog.noproblems").len
            f.click(tab.centre)
          f.markNames("shotlog.problem ").len > 0)
      proc clickProblem(f: FrameInfo) =
        let n = f.markNames("shotlog.problem ")
        if n.len == 0: return
        let at = "shotlog.problemat " & n[0]["shotlog.problem ".len .. ^1] & " "
        for m in f.markNames(at): problemRow = m[at.len .. ^1]
        f.click(f.markOf(n[0]).centre)
      step("a problem shows its row", clickProblem, proc (f: FrameInfo): bool =
        if problemRow.len == 0: return false
        if f.markNames("shotlog.at " & problemRow).len == 0 and
            f.markNames("shotlog.problem ").len > 0 and wait mod 8 == 0:
          clickProblem(f)
        why = "at " & problemRow & " grid " & $f.markOf("shotlog.grid").size.x
        f.markOf("shotlog.grid").size.x > 0 and
          f.markNames("shotlog.at " & problemRow).len > 0)

      const StampCol = 4 # the bad log's column of Unix microseconds
      proc patternText(f: FrameInfo): string =
        for n in f.markNames("shotlog.patterntext "):
          return n["shotlog.patterntext ".len .. ^1]
        "(none)"
      step("Columns for the pattern", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.columns").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.guess").size.x == 0 and wait mod 8 == 0:
            f.click(f.markOf("shotlog.columns").centre)
          why = f.patternText & " " & $f.markNames("shotlog.role " & $StampCol & " ")
          wait > 12 and f.patternText == "" and
            f.markNames("shotlog.role " & $StampCol & " User defined").len > 0 and
            f.markOf("shotlog.rolecombo " & $StampCol).size.x > 0)
      step("Time (UTC) on the loaded log", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.rolecombo " & $StampCol).centre),
        proc (f: FrameInfo): bool =
          let item = f.markOf("shotlog.roleitem " & $StampCol & " Time (UTC)")
          if item.size.x > 0 and wait == 4: f.click(item.centre)
          why = f.patternText
          f.patternText == "epoch microseconds")
      step("Unix seconds on the loaded log", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.presets").centre),
        proc (f: FrameInfo): bool =
          let item = f.markOf("shotlog.presetitem Unix seconds")
          if item.size.x == 0 and f.patternText != "epoch seconds" and wait mod 10 == 0:
            f.click(f.markOf("shotlog.presets").centre)
          if item.size.x > 0 and wait mod 10 == 3: f.click(item.centre)
          why = f.patternText
          f.patternText == "epoch seconds")
      step("Cancel the pattern", proc (f: FrameInfo) = f.click(f.markOf("shotlog.cancel").centre),
        proc (f: FrameInfo): bool =
        if f.markOf("shotlog.cancel").size.x > 0 and wait mod 8 == 0:
          f.click(f.markOf("shotlog.cancel").centre)
        f.markOf("shotlog.grid").size.x > 0 and f.markOf("shotlog.guess").size.x == 0)

      proc removeLogs(f: FrameInfo) =
        while f.core.shotLogCount > 0:
          f.apply Command(kind: ckRemoveShotLog, logIndex: 0)
      step("the log removed", removeLogs, proc (f: FrameInfo): bool =
        # the loaded log goes; the table stays, so the window shows it
        f.core.shotLogCount == 0 and f.markOf("shotlog").size.x > 0 and
          f.markNames("shotlog.catalogue").len > 0 and
          f.summaryLine.startsWith("Shot table") and f.summaryLine.endsWith("default"))

      var at = 0
      var started = false
      var failed = ""
      proc onFrame(f: FrameInfo) =
        if f.index == 0: f.keepInMainWindow()
        if at >= steps.len or failed.len > 0:
          f.stop()
          return
        if not started:
          steps[at].act(f)
          started = true
          (wait, since) = (0, getMonoTime())
        else:
          inc wait
          if wait >= 3 and steps[at].done(f):
            inc at
            started = false
          elif overdue(wait, steps[at].limit, since):
            failed = steps[at].name & " did not happen: " & f.summaryLine & " " & why
            f.stop()
      var opts = runOpts(fx, hook)
      opts.onFrame = onFrame
      let code = run(opts)
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
      echo "tguishotlog: ", steps.len, " steps"

    block hundredThousand:
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var last = getMonoTime()
      var idle, scrolling: seq[float64]
      var reached = false
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        if kind == dkShotLog: @[big] else: @[]
      proc onFrame(f: FrameInfo) =
        let now = getMonoTime()
        let ms = float64((now - last).inMicroseconds) / 1000
        last = now
        inc wait
        template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
        if f.index == 0: f.keepInMainWindow()
        case stage
        of 0:
          if f.markOf("menu.Project").size.x > 0 and wait > 3:
            f.click(f.markOf("menu.Project").centre)
            next 1
          doAssert not overdue(wait, 400, since), "the bar was not shown"
        of 1:
          if f.markOf("menu.Import shot log...").size.x > 0:
            f.click(f.markOf("menu.Import shot log...").centre)
            next 2
          doAssert not overdue(wait, 400, since), "Import shot log was not shown"
        of 2:
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
          let line = f.summaryLine
          if "100000 rows" in line and f.markOf("shotlog.grid").size.x > 0:
            f.moveMouse(f.markOf("shotlog.grid").centre)
            next 3
          doAssert not overdue(wait, 2000, since), "the 100000-row log was not shown: " & line
        of 3:
          if wait > 5: idle.add ms
          if wait == 40: next 4
        of 4:
          if wait > 1: scrolling.add ms
          let grid = f.markOf("shotlog.grid")
          f.scrollWheel(grid.centre, -4000)
          if edgeRow(f) == 99_999: reached = true
          if wait == 80:
            doAssert reached, "the table did not scroll to the last row: edge " & $edgeRow(f)
            f.stop()
        else: discard
      var opts = runOpts(fx, hook, "config-big")
      opts.onFrame = onFrame
      let code = run(opts)
      doAssert code == 0, "run() exit code " & $code
      doAssert stage == 4, "stopped at stage " & $stage
      let (mi, ms) = (median(idle), median(scrolling))
      echo "tguishotlog: 100000 rows: idle median ", formatFloat(mi, ffDecimal, 1),
        " ms; scrolling median ", formatFloat(ms, ffDecimal, 1), " ms (slowest ",
        formatFloat(scrolling.max, ffDecimal, 1), ")"
      doAssert ms < 33 and ms < mi + 15, "the shot log lags: " & $ms & " ms a frame, idle " & $mi

    block followPlot:
      let followShot = root / ".scratch" / "shotlog-follow.png"
      var matched = -1
      var twoRow = -1
      var want = ""
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var oneId, twoId, noneId = -1
      var matchedEdge = -1
      var lastEdge = -2
      var same = 0
      var why = ""
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        if kind == dkShotLog: @[followLog] else: @[]
      proc onFrame(f: FrameInfo) =
        inc wait
        template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
        if f.index == 0: f.keepInMainWindow()
        case stage
        of 0:
          if f.markOf("menu.Project").size.x > 0 and f.core.sessions.len > 0 and
              f.core.sessions[0].len == 3 and f.markOf("plot.data").size.x > 0 and wait > 3:
            let base = f.core.sessions[0].base
            noneId = base
            twoId = base + 1
            oneId = base + 2
            f.moveMouse(f.markOf("plot.data").centre)
            next 1
          doAssert not overdue(wait, 2000, since), "the follow file was not shown"
        of 1:
          if wait == 2: f.moveMouse(vec2(4, 4))
          if wait == 6:
            f.apply(Command(kind: ckHover, trace: oneId))
            next 2
        of 2:
          if f.markOf("menu.Project").size.x > 0 and wait > 2:
            f.click(f.markOf("menu.Project").centre)
            next 3
          doAssert not overdue(wait, 400, since), "Project was not shown"
        of 3:
          if f.markOf("menu.Import shot log...").size.x > 0:
            f.click(f.markOf("menu.Import shot log...").centre)
            next 4
          doAssert not overdue(wait, 400, since), "Import shot log was not shown"
        of 4:
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
          let line = f.summaryLine
          let v = f.core.shotTableView
          if v != nil and v.view.rows.len > 0:
            matched = -1
            twoRow = -1
            for i, s in v.view.rows:
              if s.timeUtcUs.isNone: continue
              if s.timeUtcUs.get == times[2]: matched = i
              elif s.timeUtcUs.get == times[1]: twoRow = i
          if "follow-shotlog.csv" in line and "219 rows" in line and "3 problems" in line and
              matched >= 0 and twoRow >= 0 and f.core.shotTableFollow and
              f.markOf("shotlog.grid").size.x > 0 and f.markOf("shotlog.followbox").size.x > 0:
            want = "Trace under the pointer: row " & $(matched + 1) & ", by time"
            f.apply(Command(kind: ckHover, trace: oneId))
            next 5
          doAssert not overdue(wait, 2000, since),
            "the follow log was not shown: " & line & " table " &
            $(if v == nil: -1 else: v.view.rows.len) & " matched " & $matched &
            " two " & $twoRow & " follow " & $f.core.shotTableFollow
        of 5:
          let edge = edgeRow(f)
          why = "edge " & $edge & " line " & followLineOf(f) & " on " &
            $f.markNames("shotlog.followon").len
          if edge >= 0 and edge < matched and followLineOf(f).len == 0 and
              f.markNames("shotlog.followon").len == 0 and
              f.markNames("shotlog.at " & $matched).len == 0 and
              f.markNames("shotlog.allowon").len == 0 and wait > 4:
            f.click(f.markOf("shotlog.followbox").centre)
            next 6
          doAssert not overdue(wait, 400, since),
            "a hover moved the grid while follow was off: " & why
        of 6:
          if f.markNames("shotlog.followon").len == 0 and wait mod 8 == 0:
            f.click(f.markOf("shotlog.followbox").centre)
          let edge = edgeRow(f)
          if edge == lastEdge: inc same else: same = 0
          lastEdge = edge
          why = "edge " & $edge & " line [" & followLineOf(f) & "]"
          if edge >= matched and same >= 3 and followLineOf(f) == want and
              f.markNames("shotlog.at " & $matched).len > 0 and
              f.markNames("shotlog.allowon").len == 0 and wait > 2:
            matchedEdge = edge
            doAssert f.savePng(followShot), "the follow screenshot was not written"
            f.apply(Command(kind: ckHover, trace: noneId))
            next 7
          doAssert not overdue(wait, 800, since), "the matched row was not shown: " & why
        of 7:
          let edge = edgeRow(f)
          why = "edge " & $edge & " held " & $matchedEdge & " line [" & followLineOf(f) & "]"
          if followLineOf(f) == "No row at this time" and edge == matchedEdge and
              f.markNames("shotlog.allowon").len == 0 and wait > 2:
            f.apply(Command(kind: ckHover, trace: twoId))
            next 8
          doAssert not overdue(wait, 400, since), "a miss did not leave the grid: " & why
        of 8:
          let edge = edgeRow(f)
          let twoWant = "Trace under the pointer: row " & $(twoRow + 1) & ", by time"
          if edge == lastEdge: inc same else: same = 0
          lastEdge = edge
          why = "edge " & $edge & " line [" & followLineOf(f) & "] want [" & twoWant & "]"
          if followLineOf(f) == twoWant and same >= 3 and
              f.markNames("shotlog.at " & $twoRow).len > 0 and
              f.markNames("shotlog.allowon").len == 0 and wait > 2:
            f.apply(Command(kind: ckShotLogOptions, origin: coAgent,
              shotLogOptions: ShotLogView(followPlot: false)))
            next 9
          doAssert not overdue(wait, 800, since), "the merged time did not scroll: " & why
        of 9:
          if f.markNames("shotlog.followon").len == 0 and wait > 4:
            doAssert not f.core.settings.shotLog.followPlot
            f.apply(Command(kind: ckShotLogOptions, origin: coAgent,
              shotLogOptions: ShotLogView(followPlot: true)))
            next 10
          doAssert not overdue(wait, 400, since), "the window kept the tick the agent took off"
        of 10:
          if f.markNames("shotlog.followon").len > 0 and wait > 4:
            doAssert f.core.settings.shotLog.followPlot
            f.stop()
          doAssert not overdue(wait, 400, since), "the window did not show the agent's tick"
        else: discard
      var opts = runOpts(fx, hook, "config-follow")
      opts.openPaths = @[segd]
      opts.onFrame = onFrame
      let code = run(opts)
      doAssert code == 0, "run() exit code " & $code
      doAssert stage == 10, "stopped at stage " & $stage & " " & why
      echo "tguishotlog: follow row ", matched + 1

    block mapBeforeWrite:
      let missed = fx.dir / "missed-time.csv"
      writeFile(missed, "note,ticks\na,1300000001000000\nb,1300000002000000\n")
      let job = fx.dir / "mapjob"
      let data = fx.dir / "mapdata"
      createDir(data)
      let userDb = recordsFileIn(fx.dir / "config")
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var why = ""
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        if kind == dkShotLog: @[missed] else: @[]
      proc onFrame(f: FrameInfo) =
        inc wait
        template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
        if f.index == 0:
          f.resizeWindow(1920, 1080)
          f.keepInMainWindow()
        case stage
        of 0:
          if f.markOf("menu.Project").size.x > 0 and f.core.inProject and
              f.core.projectOpening.len == 0:
            f.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[data]))
            next 1
          doAssert not overdue(wait, 2000, since), "the window was not shown"
        of 1:
          if f.core.project.dir == job and f.core.projectOpening.len == 0 and
              not f.core.project.readOnly and f.core.recordsReady and
              f.core.recordsFile != userDb and wait > 2:
            next 2
          doAssert not overdue(wait, 4000, since), "the project records were not ready"
        of 2:
          if f.markOf("menu.Project").size.x > 0 and wait > 2:
            f.click(f.markOf("menu.Project").centre)
            next 3
          doAssert not overdue(wait, 400, since), "Project was not shown"
        of 3:
          if f.markOf("menu.Import shot log...").size.x > 0:
            f.click(f.markOf("menu.Import shot log...").centre)
            next 4
          doAssert not overdue(wait, 400, since), "Import shot log was not shown"
        of 4:
          why = f.summaryLine
          if f.markOf("shotlog.import").size.x > 0 and f.markOf("shotlog.apply").size.x > 0 and
              f.markOf("shotlog.rolecombo 1").size.x > 0:
            doAssert f.core.shotLogCount == 0, "the log was loaded before the map was accepted"
            next 5
          doAssert f.core.shotLogCount == 0, "the log was loaded before the map was accepted"
          doAssert not overdue(wait, 2000, since), "the column map was not shown: " & why
        of 5:
          let combo = f.markOf("shotlog.rolecombo 1")
          if combo.size.x > 0 and wait == 8: f.moveMouse(combo.centre)
          if combo.size.x > 0 and wait == 14: f.pressMouse(combo.centre, true)
          if combo.size.x > 0 and wait == 16: f.pressMouse(combo.centre, false)
          if f.markOf("shotlog.roleitem 1 GPSTB").size.x > 0: next 6
          doAssert not overdue(wait, 400, since), "the ticks role was not shown"
        of 6:
          let item = f.markOf("shotlog.roleitem 1 GPSTB")
          if item.size.x > 0 and wait > 2:
            f.click(item.centre)
            next 7
          doAssert not overdue(wait, 400, since), "GPSTB was not offered"
        of 7:
          if f.markOf("shotlog.role 1 GPSTB").size.x > 0 and
              f.markOf("shotlog.apply").size.x > 0:
            f.click(f.markOf("shotlog.apply").centre)
            next 8
          doAssert not overdue(wait, 400, since), "Apply was not shown after the role"
        of 8:
          why = f.summaryLine
          if f.core.shotLogCount == 1 and f.core.jobs.active.len == 0 and
              f.markOf("shotlog.import").size.x == 0 and "missed-time" in why:
            doAssert f.core.shotView(0).rows[0].timeUtcUs.isSome, "the corrected row has no time"
            f.stop()
          doAssert not overdue(wait, 4000, since), "the corrected log was not imported: " & why
        else: discard
      var opts = runOpts(fx, hook)
      opts.onFrame = onFrame
      let code = run(opts)
      doAssert code == 0, "run() exit code " & $code
      doAssert stage == 8, "stopped at stage " & $stage & " " & why
      echo "tguishotlog: map before write"

when isMainModule:
  main()
