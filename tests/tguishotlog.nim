## Runs alone: the 100,000-row scroll check measures UI-thread CPU time.
## The Shot log window in the running frontend, headless. Project > Shot log >
## Import shot log... reads the sample. The top line, row 0's time, a cell and a role line
## match; Allow editing starts off, so a double-click opens no box and Ctrl+Z
## does not undo a planted cell edit; ticked, a cell can be edited, escaped, and
## undone and redone; the shot table, once it has rows, is the grid, the follow
## and the map layer (each run keeps its own project database); a filter and
## Problems only narrow the rows; another log clears the tick and keeps the filter (the
## grid stays on the one table); Clear shot log leaves the window up, saying no shot log
## is loaded.
## A generated log of 100 000 rows is then scrolled within a UI-thread CPU budget.
## With 15 ms of CPU work added to each scrolling frame, "the shot log lags".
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
## With the CMP dialog setting its window layout while closed, the
## 100,000-row import failed with "the 100000-row log was not shown".
## With editing left on (no tick), "a double-click opened a box while editing
## was off". With Ctrl+Z still taken while the tick was off, "Ctrl+Z undid a
## shot edit while editing was off". With Allow editing kept through a new import, "import
## a bad row did not happen" (the tick stayed on).
## With follow applied while the tick was off, "a hover moved the grid while
## follow was off: edge 196 line Trace under the pointer: row 181, by time on 0".
## With the jump not scrolling, "the matched row was not shown: edge 30 line
## [Trace under the pointer: row 181, by time]". With a miss scrolling to row 0,
## "a miss did not leave the grid: edge 30 held 195 line [No row at this time]".
## With two rows scrolling to row 0, "two rows did not leave the grid: edge 30
## held 195 line [2 rows at this time]". With the table required to hold every
## file row, "the follow log was not shown": a repeated time is one shot.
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
## The time is the shot's key: the table holds it as the row's time, not as a column, so the
## grid has no GPSTB or Time (UTC) column of its own; with editing allowed, a double-click
## and F2 on the leading Time (UTC) cell open no box and the time stays. Seen to fail:
## with the double-click opening the editor, "a double-click opened a box on the time
## cell"; with F2 opening it, "F2 opened a box on the time cell".
##
## The table lists its own columns before the mapped ones: the test lays SEQ, FFID,
## SourceLine and SourcePoint out first (as a user drags them) to edit them in sight.
## A different Filter tooltip fails the comparison with the named Shot log options.
## With either grid tooltip restored, hovering row 0 finds that cell's tooltip.
import std/[algorithm, assertions, json, math, monotimes, options, os, strutils, times]
import parseSEG
import viewSEG/core/[geometry, optiondocs, recordtime, shotlayout, shotlog, state]
import utils/records
import viewSEG/ui/imgui/app
from viewSEG/remote/tools import stateReport
from viewSEG/view/shotlogwords import NoLog
import utils/menunav
import utils/[cputime, fixtures, waiting]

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

proc shotCell(st: AppState; row, col: int): string =
  ## Row `row` of the shot table in its column `col` as the grid shows it, with the shot's
  ## time: "" when there is no such cell.
  let v = st.shotTableView
  if v == nil or col < 0 or col >= v.columns.len or row < 0 or row >= v.view.rows.len:
    return ""
  v[].shownCell(row, roleOf(v.columns[col]), v.columns[col].name) & " at " &
    $v.view.rows[row].timeUtcUs

proc edgeRow(f: FrameInfo): int =
  result = -1
  for n in f.markNames("shotlog.edge "):
    return parseInt(n["shotlog.edge ".len .. ^1])

proc cellAt(f: FrameInfo; col: int): Rect =
  ## Where row 0's cell of column `col` was drawn.
  for n in f.markNames("shotlog.cell 0 " & $col & " "):
    return f.markOf(n)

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
    # Two shots join the sample's six. The repeated time is listed in Problems.
    writeFile(bad, "shot point,X,Y,gpstb,stamp\n" &
      "1,10,20,1456362000000000,1772326800000000\n" &
      "2,not-a-number,21,1456362001000000,1772326810000000\n" &
      "3,12,22,1456362001000000,1772326810000000\n")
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
    let editShot = root / ".scratch" / "shotlog-edit.png"
    let allowShot = root / ".scratch" / "shotlog-allow.png"
    createDir(gridShot.parentDir)

    block sampleLog:
      var nextPath = sample
      var asked: seq[DialogKind]
      let spsFile = fx.dir / "shots.sps"
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        asked.add kind
        case kind
        of dkShotLog: @[nextPath]
        of dkExportShotSps: @[spsFile]
        else: @[]
      var steps: seq[Step]
      var wait = 0
      var since = getMonoTime()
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
        proc (f: FrameInfo): bool =
        result = f.markOf("menu.Import shot log...").size.x > 0
        if not result: discard f.hoverMenu("Shot log"))
      # the summary ends with where the log is kept: the open project, the default one
      step("import the sample", proc (f: FrameInfo) =
        f.click(f.markOf("menu.Import shot log...").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
            return false
          let line = f.summaryLine
          if "Shot table" in line and "6 rows" in line:
            doAssert f.markNames("shotlog.time 0 2026-03-01 00:00:00.000000").len > 0,
              "row 0 time was " & $f.markNames("shotlog.time 0 ")
          # the table's own columns come first, the mapped ones after them: SourcePoint
          # is checked in the catalogue here and in the grid once laid out first below
          let point = f.core.shotTableMap.roles.find(crShotPoint)
          let pointText = f.core.shotCell(0, point)
          result = "Shot table" in line and "6 rows" in line and "20 columns" in line and
            line.endsWith("default") and point >= 0 and
            f.windowPlace("shotlog").inSight and pointText.startsWith("101 at ") and
            f.markNames("shotlog.time 0 2026-03-01 00:00:00.000000").len > 0
          if result:
            doAssert asked == @[dkShotLog], "asked for " & $asked
            doAssert f.windowPlace("shotlog").docked, "the Shot log is not docked"
            doAssert f.savePng(dockedShot), "the docked screenshot was not written"
            doAssert f.savePng(gridShot), "the grid screenshot was not written"
        , 2000)
      step("room for the controls", proc (f: FrameInfo) =
        # the pane under the plot is low: the window is floated to reach its controls
        f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
          "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n")
        # the mapped columns first, as a user drags them: the grid shows them in sight
        var l = f.core.shotLayout
        for key in ["SEQ", "FFID", "SourceLine", "SourcePoint"]:
          l.columns.add ShotColumnLayout(name: key)
        f.apply(Command(kind: ckShotLayout, slogLayout: l)),
        proc (f: FrameInfo): bool =
          pointCol = roleCol(f, "SourcePoint")
          why = $f.markNames("shotlog.role ")
          f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
            f.markOf("shotlog.exportsps").size.x > 0 and pointCol >= 0 and
            ("shotlog.cell 0 " & $pointCol & " 101") in f.markNames("shotlog.cell 0 "))

      proc hoverOption(id, mark: string; field = "explain") =
        var expected = ""
        let prefix = "shot-log." & id & ".tip:"
        step("the Shot log " & id & " tooltip matches the named read", proc (f: FrameInfo) =
          let answer = f.core.stateReport(f.frontend, """{"parts":["shotLogOptions"]}""")
          let reply = parseJson(parseJson(answer)["content"][0]["text"].getStr)
          for row in reply["shotLogOptions"]["options"]:
            if row["id"].getStr == "shot-log." & id: expected = row[field].getStr
          doAssert expected.len > 0, id & " has no " & field
          let names = f.markNames("shotlog." & mark)
          doAssert names.len > 0, id & " is not drawn"
          let box = f.markOf(names[0])
          f.moveMouse(vec2(box.pos.x + 8, box.centre.y)),
          proc (f: FrameInfo): bool =
            let shown = f.markNames(prefix)
            why = "expected " & expected & ", drew " & $shown
            prefix & expected in shown)

      var gridTips: set[ShotLogOption]
      proc hoverCell(mark: string; option: ShotLogOption) =
        let prefix = "shot-log." & $option & ".tip:"
        step("row 0 has no " & $option & " tooltip", proc (f: FrameInfo) =
          let cells = f.markNames("shotlog." & mark)
          doAssert cells.len > 0, mark & " is not drawn"
          f.moveMouse(f.markOf(cells[0]).centre),
          proc (f: FrameInfo): bool =
            if f.markNames(prefix).len > 0: gridTips.incl option
            (getMonoTime() - since).inMilliseconds >= 750)

      hoverCell("time 0 ", slSelectRow)
      hoverCell("cell 0 ", slEditCell)
      step("neither cell showed a tooltip", noop, proc (f: FrameInfo): bool =
        doAssert gridTips == {}, "Grid cell tooltips appeared: " & $gridTips
        true)
      hoverOption("filter", "filter")
      hoverOption("problems-only", "problemsbox")
      hoverOption("only-selected", "onlybox")
      hoverOption("allow-editing", "allowbox")
      hoverOption("follow-plot", "followbox")
      hoverOption("follow-pointer", "pointerbox")
      hoverOption("export-sps", "exportsps")
      hoverOption("problems", "tab Problems")
      hoverOption("sort", "sortheader")
      step("open the column menu", proc (f: FrameInfo) =
        let at = f.markOf("shotlog.sortheader").centre
        f.moveMouse(at)
        f.pressMouse(at, true, 3)
        f.pressMouse(at, false, 3),
        proc (f: FrameInfo): bool = f.markOf("shotlog.menu.hide").size.x > 0)
      hoverOption("hide-column", "menu.hide")
      hoverOption("clear-sort", "menu.clearsort", "whyNot")
      hoverOption("reset-columns", "menu.reset")
      hoverOption("show-columns", "menu.col ")
      step("close the column menu", proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false),
        proc (f: FrameInfo): bool = f.markOf("shotlog.menu.hide").size.x == 0)
      step("show the edit history buttons", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.allowbox").centre),
        proc (f: FrameInfo): bool = f.markOf("shotlog.undo").size.x > 0)
      hoverOption("undo", "undo", "whyNot")
      hoverOption("redo", "redo", "whyNot")
      step("turn editing off again", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.allowbox").centre),
        proc (f: FrameInfo): bool = f.markOf("shotlog.undo").size.x == 0)
      step("show the SPS options", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.exportsps").centre),
        proc (f: FrameInfo): bool = f.markOf("shotlog.sps.run").size.x > 0)
      hoverOption("sps.revision", "sps.revision")
      hoverOption("sps.line", "sps.line")
      hoverOption("sps.index", "sps.index")
      hoverOption("sps.code", "sps.code")
      hoverOption("sps.time", "sps.time")
      hoverOption("sps.choose", "sps.choose")
      step("choose the SPS destination", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.sps.choose").centre),
        proc (f: FrameInfo): bool = f.markOf("shotlog.sps.file " & spsFile).size.x > 0 and
          f.markNames("shotlog.sps.why ").len == 0)
      hoverOption("sps.run", "sps.run")
      hoverOption("sps.close", "sps.close")
      step("close the SPS options", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.sps.close").centre),
        proc (f: FrameInfo): bool = f.markOf("shotlog.sps.run").size.x == 0)

      var pointAt = vec2(0, 0)
      var fileCol = -1
      var fileAt = vec2(0, 0)
      var planted = 0.0
      step("double-click edits nothing", proc (f: FrameInfo) =
        pointAt = f.markOf("shotlog.cell 0 " & $pointCol & " 101").centre
        f.moveMouse(pointAt),
        proc (f: FrameInfo): bool =
          f.doubleClick(pointAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "a double-click opened a box while editing was off"
          if wait < 12: return false
          f.markOf("shotlog.allowbox").size.x > 0 and
            f.markNames("shotlog.allowon").len == 0 and
            f.markOf("shotlog.undo").size.x == 0 and
            ("shotlog.cell 0 " & $pointCol & " 101") in f.markNames("shotlog.cell 0 "))
      proc tablePoint(f: FrameInfo; row: int): float64 =
        let v = f.core.shotTableView
        if v == nil or row < 0 or row >= v.view.rows.len: NaN else: v.view.rows[row].shotPoint
      step("the shot table loads", noop, proc (f: FrameInfo): bool =
        let v = f.core.shotTableView
        if v == nil or v.view.rows.len != 6 or v.layer == nil: return false
        let on = f.core.shotTableOnMap
        result = on.layers == 1 and on.points == v.layer[].points[prSource].len and
          on.points > 0 and f.core.shotTableFollow
      , 2000)
      step("plant a cell edit", proc (f: FrameInfo) =
        planted = tablePoint(f, 1)
        let cmd = Command(kind: ckEditShotCell, logRow: 1,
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
        pointAt = f.markOf("shotlog.cell 0 " & $pointCol & " 101").centre
        f.moveMouse(pointAt),
        proc (f: FrameInfo): bool =
          f.doubleClick(pointAt, wait)
          f.markOf("shotlog.editbox").size.x > 0 and f.typing)
      var typed = false
      step("type and Enter", proc (f: FrameInfo) =
        typed = false,
        proc (f: FrameInfo): bool =
          if not typed and f.typing and
              f.markNames("shotlog.edittext 101").len > 0:
            f.typeText("4242")
            typed = true
          if typed and f.markNames("shotlog.edittext 4242").len > 0:
            if wait mod 8 == 0: f.pressKey(skEnter, true)
            if wait mod 8 == 1: f.pressKey(skEnter, false)
          why = $f.markNames("shotlog.edittext ")
          if wait < 8: return false
          let cell = "shotlog.cell 0 " & $pointCol & " 4242"
          cell in f.markNames("shotlog.cell 0 ") and
            tablePoint(f, 0) == 4242.0
      , 2000)
      step("open another cell", proc (f: FrameInfo) =
        fileCol = roleCol(f, "FFID")
        fileAt = f.markOf("shotlog.cell 0 " & $fileCol & " 1").centre
        f.moveMouse(fileAt),
        proc (f: FrameInfo): bool =
          if fileCol < 0: return false
          f.doubleClick(fileAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0 and
              tablePoint(f, 0) == 4242.0 and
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
              f.markNames("shotlog.edittext 1").len > 0:
            f.typeText("9999")
            escaped = true
          if f.markNames("shotlog.edittext 9999").len > 0:
            if wait mod 8 == 0: f.pressKey(skEscape, true)
            if wait mod 8 == 1: f.pressKey(skEscape, false)
          if wait < 8: return false
          ("shotlog.cell 0 " & $fileCol & " 1") in f.markNames("shotlog.cell 0 ") and
            f.markOf("shotlog.editbox").size.x == 0)
      step("Ctrl+Z restores", proc (f: FrameInfo) =
        f.pressKey(skCtrl, true, {smCtrl})
        f.pressKey(skZ, true, {smCtrl}),
        proc (f: FrameInfo): bool =
          if wait == 4:
            f.pressKey(skZ, false, {smCtrl})
            f.pressKey(skCtrl, false)
          if wait < 6: return false
          ("shotlog.cell 0 " & $pointCol & " 101") in f.markNames("shotlog.cell 0 ") and
            tablePoint(f, 0) == 101.0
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
      var timeAt = vec2(0, 0)
      var timeText = ""
      # the table keeps a shot's time as its key, not as a column (`FieldRoles`): the
      # grid's only time is its leading Time (UTC) column, which opens no box
      step("double-click the time cell", proc (f: FrameInfo) =
        doAssert roleCol(f, "GPSTB") < 0 and roleCol(f, "Time (UTC)") < 0,
          "a time column among the table's columns"
        for n in f.markNames("shotlog.time 0 "):
          timeText = n
          timeAt = f.markOf(n).centre
        f.moveMouse(timeAt),
        proc (f: FrameInfo): bool =
          doAssert timeText.len > 0, "no time cell"
          f.doubleClick(timeAt, wait)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "a double-click opened a box on the time cell"
          wait > 12 and f.markNames("shotlog.allowon").len > 0 and
            timeText in f.markNames("shotlog.time 0 "))
      step("F2 on the time cell", proc (f: FrameInfo) =
        f.pressKey(skF2, true),
        proc (f: FrameInfo): bool =
          if wait == 3: f.pressKey(skF2, false)
          if f.markOf("shotlog.editbox").size.x > 0:
            doAssert false, "F2 opened a box on the time cell"
          wait > 12 and timeText in f.markNames("shotlog.time 0 "))
      step("open a cell again", proc (f: FrameInfo) = f.moveMouse(pointAt),
        proc (f: FrameInfo): bool =
        f.doubleClick(pointAt, wait)
        f.markOf("shotlog.editbox").size.x > 0 and f.typing)
      step("editing off and on ends that edit", proc (f: FrameInfo) =
        f.click(f.markOf("shotlog.allowbox").centre),
        proc (f: FrameInfo): bool =
          if wait mod 16 == 8 and f.markNames("shotlog.allowon").len == 0:
            f.click(f.markOf("shotlog.allowbox").centre)
          wait > 12 and f.markNames("shotlog.allowon").len > 0 and
            f.markOf("shotlog.editbox").size.x == 0)

      step("the filter", proc (f: FrameInfo) =
        filterAt = f.markOf("shotlog.filter").centre
        f.moveMouse(filterAt), proc (f: FrameInfo): bool =
        let box = f.markOf("shotlog.filter")
        if box.size.x > 0: filterAt = box.centre
        let begun = f.markNames("shotlog.filtered ").len > 0 or
          f.markNames("shotlog.filtering").len > 0
        if not begun and wait == 8: f.pressMouse(filterAt, true)
        if not begun and wait == 10: f.pressMouse(filterAt, false)
        if not begun and wait == 14: f.typeText("499780")
        if not begun and wait == 40: f.pressMouse(filterAt, true)
        if not begun and wait == 42: f.pressMouse(filterAt, false)
        if not begun and wait == 46: f.typeText("499780")
        why = "filter " & $box.size & " " & $f.markNames("shotlog.filtered ")
        if wait < 20: return false
        "shotlog.filtered 1" in f.markNames("shotlog.filtered ")
      , 2000)
      step("Project again", proc (f: FrameInfo) =
        nextPath = bad
        f.click(f.markOf("menu.Project").centre),
        proc (f: FrameInfo): bool =
          result = f.markOf("menu.Import shot log...").size.x > 0
          if not result: discard f.hoverMenu("Shot log"))
      step("import a bad row", proc (f: FrameInfo) =
        f.click(f.markOf("menu.Import shot log...").centre),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog.import").size.x > 0 or
              f.markOf("shotlog.question").size.x > 0:
            f.finishImport(wait)
            return false
          let line = f.summaryLine
          "Shot table" in line and "8 rows" in line and "2 problems" in line and
            line.endsWith("default") and f.markNames("shotlog.allowon").len == 0 and
            f.markOf("shotlog.allowbox").size.x > 0
        , 2000)
      # the grid stays on the one table through an import, and so does its filter: it
      # is emptied by hand before Problems only
      step("the filter emptied", proc (f: FrameInfo) =
        doAssert "shotlog.filtered 1" in f.markNames("shotlog.filtered "),
          "the import dropped the filter: " & $f.markNames("shotlog.filtered ")
        f.click(f.markOf("shotlog.filter").centre),
        proc (f: FrameInfo): bool =
          if wait == 6: f.pressKey(skEnd, true)
          if wait == 7: f.pressKey(skEnd, false)
          if wait in 8 .. 23: f.pressKey(skBackspace, wait mod 2 == 0)
          wait > 30 and f.markNames("shotlog.filtered ").len == 0 and
            "shotlog.listed 8" in f.markNames("shotlog.listed "))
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
          f.markNames("shotlog.problem ").len > 0 and f.markNames("shotlog.leftout ").len > 0)
      hoverOption("problem-row", "problem ")
      hoverOption("left-out", "leftout ")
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

      step("the log cleared", proc (f: FrameInfo) = f.apply(Command(kind: ckClearShotLog)),
        proc (f: FrameInfo): bool =
        # the table is emptied; the window stays up and says no shot log is loaded
        not f.core.shotTableListed and f.markOf("shotlog").size.x > 0 and
          f.summaryLine.startsWith(NoLog) and
          f.summaryLine.endsWith("default"))

      var openOptions = ""
      const shotOptions = """{"parts":["shotLogOptions"]}"""
      step("the same options read with the Shot log closed", proc (f: FrameInfo) =
        openOptions = f.core.stateReport(f.frontend, shotOptions)
        var layout = f.layoutText
        for line in layout.splitLines():
          if line.startsWith("Hidden="):
            layout = layout.replace(line, line & ",shotlog")
            break
        f.arrangeWindows(layout),
        proc (f: FrameInfo): bool =
          if f.markOf("shotlog").size.x > 0: return false
          doAssert f.core.stateReport(f.frontend, shotOptions) == openOptions,
            "closing the Shot log changed the read"
          true)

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
      var importFrames = 0
      var wait = 0
      var since = getMonoTime()
      var last = getMonoTime()
      var lastCpu = threadCpuTime()
      var idle, scrolling: seq[float64]
      var idleCpu, scrollingCpu: seq[float64]
      var reached = false
      let hook = proc (kind: DialogKind; location: string): seq[string] =
        if kind == dkShotLog: @[big] else: @[]
      proc onFrame(f: FrameInfo) =
        let now = getMonoTime()
        let cpuNow = threadCpuTime()
        let ms = float64((now - last).inMicroseconds) / 1000
        let cpuMs = float64((cpuNow - lastCpu).inNanoseconds) / 1_000_000
        last = now
        lastCpu = cpuNow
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
          if f.chooseProjectItem("Shot log", "Import shot log...", importFrames):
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
          if wait > 5:
            idle.add ms
            idleCpu.add cpuMs
          if wait == 40: next 4
        of 4:
          if wait > 1:
            scrolling.add ms
            scrollingCpu.add cpuMs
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
      let (ci, cs) = (cpuPerFrame(idleCpu), cpuPerFrame(scrollingCpu))
      echo "tguishotlog: 100000 rows: idle median ", formatFloat(mi, ffDecimal, 1),
        " ms; scrolling median ", formatFloat(ms, ffDecimal, 1), " ms (slowest ",
        formatFloat(scrolling.max, ffDecimal, 1), ") elapsed; CPU ms/frame idle ",
        formatFloat(ci, ffDecimal, 3), ", scrolling ", formatFloat(cs, ffDecimal, 3)
      # Twice the measured peak of 3.7 ms; over idle 3 ms, ten times the measured 0.28 ms, as a
      # busy machine slows the two series unevenly. 15 ms of added work a frame is caught.
      let idleSlack = CpuClockTickMs / float64(idleCpu.len)
      let scrollSlack = CpuClockTickMs / float64(scrollingCpu.len)
      let budget = min(7.5, ci + 3.0 + idleSlack) + scrollSlack
      doAssert cs < budget,
        "the shot log lags: " & $cs & " CPU ms a frame, idle " & $ci & ", limit " & $budget

    block followPlot:
      let followShot = root / ".scratch" / "shotlog-follow.png"
      var matched = -1
      var twoRow = -1
      var want = ""
      var stage = 0
      var importFrames = 0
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
          if f.chooseProjectItem("Shot log", "Import shot log...", importFrames):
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
          if "Shot table" in line and "219 rows" in line and "3 problems" in line and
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
      var importFrames = 0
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
              f.core.recordsReady and f.core.recordsFile != userDb and wait > 2:
            next 2
          doAssert not overdue(wait, 4000, since), "the project records were not ready"
        of 2:
          if f.markOf("menu.Project").size.x > 0 and wait > 2:
            f.click(f.markOf("menu.Project").centre)
            next 3
          doAssert not overdue(wait, 400, since), "Project was not shown"
        of 3:
          if f.chooseProjectItem("Shot log", "Import shot log...", importFrames):
            next 4
          doAssert not overdue(wait, 400, since), "Import shot log was not shown"
        of 4:
          why = f.summaryLine
          if f.markOf("shotlog.import").size.x > 0 and f.markOf("shotlog.apply").size.x > 0 and
              f.markOf("shotlog.rolecombo 1").size.x > 0:
            doAssert not f.core.shotTableListed, "the log was loaded before the map was accepted"
            next 5
          doAssert not f.core.shotTableListed, "the log was loaded before the map was accepted"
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
          if f.core.shotTableListed and f.core.jobs.active.len == 0 and
              f.markOf("shotlog.import").size.x == 0 and
              why.startsWith("Shot table · 2 rows") and why.endsWith("mapjob"):
            doAssert f.core.shotTableView.view.rows[0].timeUtcUs.isSome, "the corrected row has no time"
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
