## The Shot log window over the shot table when the table's rows are not the log's:
## a log with a repeated time, so the table has one row fewer. The top line counts
## the table's rows and one problem more for the row left out. A problem mark,
## Problems only and a Problems entry's button name the shot with that problem, not
## the file's row of the same number; the row left out is listed by its file row and the
## row it repeats, and its button shows nothing. A column sort orders the table's rows by
## their own cells.
##
## A cell shows the text as stored ("1000.0", every decimal of "29.123456789"); an edit
## and its undo bring the exact text back.
##
## A merge that inserts shots before an open cell leaves the editor open on its own
## shot, and the text typed is written there.
##
## Seen to fail: with `gridRowOf` giving the log's own row number, "the problem
## mark is not on the shot with the bad X"; with the sort reading the log's cells,
## "the sort did not follow the table's cells"; with the dropped rows left out of
## the summary and the list, "the top line did not count the table". With the
## file's text not stored, "the file's text is not shown". With the left-out rows
## not listed, "the Problems tab" did not happen. With the
## rows not followed by time, or the row's widgets keyed by its number, "the editor
## did not follow its shot". After a reopen, the window shows the table's
## shots and columns; an edit by time and its undo change that table. Seen to fail as
## "the table's own grid did not happen" or "an edit after a reopen did not land".
## Close starts the default project's open, and an open asked before it ends is
## refused: seen to fail as "open it again: 0 <the default project's folder>" with
## the open asked in the same frame as the close.
##
## After a reopen the table's grid is the one grid: a header click sorts the
## table's rows and the project keeps the sort; a layout set from outside the window
## (as the agent's `shot log layout` does) is shown at once; the filter lists the
## matching shots; a click on a row chooses the table's shot on the map; after the
## project is closed and opened again the sort and the hidden column are still there.
## Seen to fail: with the table's grid drawn without the log grid's header (the earlier
## table grid), "sort the table by X did not happen"; with the window not taking a
## layout changed outside it, "the layout set from outside is not shown"; with the row
## click not posting the choice, "choose a table row did not happen"; with the table's
## layout not read back from the project, "the layout after opening again did not
## happen".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.
import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, shotlog, state]
import viewSEG/ui/imgui/app
import utils/menunav
import utils/[fixtures, records, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

const Base = 1_709_251_200_000_000'i64 ## 2024-03-01 00:00:00 UTC

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

func at(seconds: int): int64 = Base + int64(seconds) * 1_000_000

proc has(f: FrameInfo; mark: string): bool =
  ## Whether the frame has exactly the mark `mark`.
  mark in f.markNames(mark)

proc applyShownMap(f: FrameInfo) =
  ## A menu import stops on its column map before any write: it is applied as shown,
  ## and the shots the file lacks are kept.
  let offer = f.core.shotImportMapping
  if offer.open:
    f.apply Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review,
      logMap: offer.map)
  let asked = f.core.shotImportQuestion.asked
  if asked > 0:
    f.apply Command(kind: ckAnswerShotImport, shotAsked: asked, shotAnswer: siaKeep)

proc main*() =
  withFixtures fx:
    for name in ["cache", "logs", "config"]: createDir(fx.dir / name)
    let path = fx.dir / "table-shotlog.csv"
    # row 1 repeats row 0's time, so row 2 (a bad X) is the table's row 1
    writeFile(path, "shot point,X,Y,UTC microseconds\n" &
      "1000.0,29.123456789,1," & $at(10) & "\n" &
      "1001,5,1," & $at(10) & "\n" &
      "1002,abc,1," & $at(30) & "\n" &
      "1003,7,1," & $at(40) & "\n" &
      "999,8,1," & $at(50) & "\n")

    var steps: seq[Step]
    var why = ""
    var tries = 0
    var nextPath = path
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc summary(f: FrameInfo): string =
      for n in f.markNames("shotlog.summary "): return n
    proc rowY(f: FrameInfo; row: int): float32 = f.markOf("shotlog.row " & $row).pos.y
    proc cellOf(f: FrameInfo; col: int): string =
      let prefix = "shotlog.cell 0 " & $col & " "
      for n in f.markNames(prefix): return n[prefix.len .. ^1]

    step("the bar", proc (f: FrameInfo) =
      f.resizeWindow(1920, 1080)
      f.keepInMainWindow(),
      proc (f: FrameInfo): bool = f.markOf("menu.Project").size.x > 0)
    step("Project", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool =
      result = f.markOf("menu.Import shot log...").size.x > 0
      if not result: discard f.hoverMenu("Shot log"))
    step("import", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Import shot log...").centre),
      proc (f: FrameInfo): bool =
        f.applyShownMap()
        let v = f.core.shotTableView
        v != nil and v.view.rows.len == 4 and f.markOf("shotlog.grid").size.x > 0)
    step("room", proc (f: FrameInfo) =
      f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
        "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n"),
      proc (f: FrameInfo): bool =
        f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
          f.markOf("shotlog.exportsps").size.x > 0)
    step("the file's text is not shown", noop, proc (f: FrameInfo): bool =
      why = $f.markNames("shotlog.cell 0 ")
      f.cellOf(0) == "1000.0" and f.cellOf(1) == "29.123456789")
    step("an edit", proc (f: FrameInfo) =
      f.apply(Command(kind: ckEditShotCell, logRow: 0, logCol: 0,
        logCell: "2000")),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.cell 0 ")
        f.cellOf(0) == "2000")
    step("undo did not bring the exact text back", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUndoShotEdit)),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.cell 0 ")
        f.cellOf(0) == "1000.0")
    step("the top line did not count the table", noop, proc (f: FrameInfo): bool =
      why = f.summary
      "4 rows" in why and "2 problems" in why)
    step("the problem mark is not on the shot with the bad X", noop,
      proc (f: FrameInfo): bool =
      why = $f.markNames("shotlog.fault ")
      f.markNames("shotlog.fault ") == @["shotlog.fault 1"])
    step("Problems only", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.problemsbox").centre),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.row ") & $f.markNames("shotlog.listed ")
        f.has("shotlog.listed 1") and f.markNames("shotlog.row ") == @["shotlog.row 1"])
    step("every row again", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.problemsbox").centre),
      proc (f: FrameInfo): bool = f.has("shotlog.listed 4"))
    step("the Problems tab", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.tab Problems").centre),
      proc (f: FrameInfo): bool =
        if f.markNames("shotlog.problem ").len == 0:
          f.click(f.markOf("shotlog.tab Problems").centre)
        why = $f.markNames("shotlog.problemat ") & $f.markNames("shotlog.leftout ")
        f.has("shotlog.problemat 1 1") and f.has("shotlog.leftout 2 1"))
    step("the row left out shows nothing", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.leftout 2 1").centre),
      proc (f: FrameInfo): bool = f.markOf("shotlog.leftout 2 1").size.x > 0 and
        f.markOf("shotlog.grid").size.x == 0)
    step("Show this row", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.problem 1").centre),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.at ")
        f.markNames("shotlog.at ") == @["shotlog.at 1"])
    var sortBefore: seq[string] = @[] # the sort mark when the header was clicked
    step("the sort did not follow the table's cells", proc (f: FrameInfo) =
      sortBefore = f.markNames("shotlog.sort ")
      tries = 0
      f.click(f.markOf("shotlog.header SourcePoint").centre),
      proc (f: FrameInfo): bool =
        # clicked once; again only when no sort began (a click again would reverse one)
        if f.markNames("shotlog.sort ") == sortBefore and
            f.markNames("shotlog.sorting").len == 0 and f.markNames("shotlog.built ").len > 0:
          inc tries
          if tries mod 12 == 0: f.click(f.markOf("shotlog.header SourcePoint").centre)
        why = $f.markNames("shotlog.sort ") & " " & $[f.rowY(0), f.rowY(1), f.rowY(2),
          f.rowY(3)]
        f.has("shotlog.sort SourcePoint") and f.markNames("shotlog.sorting").len == 0 and
          f.rowY(3) < f.rowY(0) and f.rowY(0) < f.rowY(1) and f.rowY(1) < f.rowY(2))

    let hook = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkShotLog: @[nextPath] else: @[]
    var current = 0
    var wait = 0
    var since = getMonoTime()
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if current >= steps.len:
        f.stop()
      elif not started:
        steps[current].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 3 and steps[current].done(f):
          inc current
          started = false
        elif overdue(wait, 1000, since):
          failed = steps[current].name & ": " & why
          f.stop()
    var opts = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook)
    opts.onFrame = onFrame
    let code = run(opts)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert current == steps.len, "stopped at " & steps[min(current, steps.high)].name
    echo "tguishottable: ", steps.len, " steps"

    # ---- a merge under an open cell ----
    createDir(fx.dir / "config-merge")
    let other = fx.dir / "other-shotlog.csv"
    writeFile(other, "shot point,UTC microseconds,early\n" &
      "1," & $at(100) & "," & $at(1) & "\n" & "2," & $at(101) & "," & $at(2) & "\n")
    let shown = fx.dir / "open-shotlog.csv"
    writeFile(shown, "shot point,UTC microseconds\n" &
      "100," & $at(20) & "\n" & "101," & $at(30) & "\n")
    steps.setLen 0
    var typed = false
    var cell = vec2(0, 0)
    proc rows(f: FrameInfo): int =
      let v = f.core.shotTableView
      if v == nil: 0 else: v.view.rows.len
    proc pointAt(f: FrameInfo; time: int64): float64 =
      let v = f.core.shotTableView
      let row = if v == nil: -1 else: v.view.rowOfTime(time)
      if row < 0: NaN else: v.view.rows[row].shotPoint
    step("the other log", proc (f: FrameInfo) =
      f.resizeWindow(1920, 1080)
      f.keepInMainWindow()
      f.apply(Command(kind: ckImportShotLog, logPath: other)),
      proc (f: FrameInfo): bool = f.rows == 2)
    step("its Project menu", proc (f: FrameInfo) =
      nextPath = shown
      f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool =
        result = f.markOf("menu.Import shot log...").size.x > 0
        if not result: discard f.hoverMenu("Shot log"))
    step("the log on show", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Import shot log...").centre),
      proc (f: FrameInfo): bool =
        f.applyShownMap()
        why = f.summary
        f.rows == 4 and "Shot table" in why and f.markOf("shotlog.grid").size.x > 0)
    step("room again", proc (f: FrameInfo) =
      f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
        "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n"),
      proc (f: FrameInfo): bool =
        f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
          f.markOf("shotlog.allowbox").size.x > 0)
    step("Allow editing", noop, proc (f: FrameInfo): bool =
      inc tries
      if f.markNames("shotlog.allowon").len == 0 and tries mod 8 == 0:
        f.click(f.markOf("shotlog.allowbox").centre)
      f.markNames("shotlog.allowon").len > 0)
    step("open the first cell", proc (f: FrameInfo) =
      tries = 0
      # the table lists its own column (early) before the mapped SourcePoint
      let point = f.core.shotTableMap.roles.find(crShotPoint)
      doAssert point >= 0, "no SourcePoint column in the table"
      cell = f.markOf("shotlog.cell 0 " & $point & " 100").centre
      f.moveMouse(cell),
      proc (f: FrameInfo): bool =
        inc tries
        if f.markOf("shotlog.editbox").size.x == 0:
          case tries mod 16
          of 2, 4: f.pressMouse(cell, true)
          of 3, 5: f.pressMouse(cell, false)
          else: discard
        f.markOf("shotlog.editbox").size.x > 0 and f.typing)
    step("shots come in before it", proc (f: FrameInfo) =
      # the other log imported again, timed by its early column: two earlier shots
      var map = initShotLogMap()
      map.hasHeader = true
      map.dateTimePattern = EpochMicros
      map.roles = @[crShotPoint, crText, crTime]
      f.apply(Command(kind: ckImportShotLog, logPath: other, logMap: map, logMapped: true)),
      proc (f: FrameInfo): bool =
        f.applyShownMap()
        why = $f.rows
        f.rows == 6)
    step("the editor did not follow its shot", noop, proc (f: FrameInfo): bool =
      # the import merges into the table and moves the rows; the editor stays on its shot
      doAssert f.pointAt(at(1)) != 4242.0, "the editor wrote another shot"
      if not typed and f.markOf("shotlog.editbox").size.x == 0:
        return f.pointAt(at(20)) == 100.0 and f.pointAt(at(1)) == 1.0
      if not typed and f.typing and f.has("shotlog.edittext 100"):
        f.typeText("4242")
        typed = true
      if typed and f.has("shotlog.edittext 4242"):
        inc tries
        if tries mod 8 == 0: f.pressKey(skEnter, true)
        if tries mod 8 == 1: f.pressKey(skEnter, false)
      why = $f.markNames("shotlog.edittext ") & " at 20: " & $f.pointAt(at(20)) &
        ", at 1: " & $f.pointAt(at(1))
      doAssert f.pointAt(at(1)) != 4242.0, "the editor did not follow its shot: " & why
      f.pointAt(at(20)) == 4242.0)

    (current, wait, started, failed) = (0, 0, false, "")
    opts.configDir = some(fx.dir / "config-merge")
    let again = run(opts)
    doAssert again == 0, "run() exit code " & $again
    doAssert failed.len == 0, failed
    doAssert current == steps.len, "stopped at " & steps[min(current, steps.high)].name
    echo "tguishottable: ", steps.len, " steps with a merge under an open cell"

    # the table's grid, once the project is closed and opened again
    createDir(fx.dir / "config-reopen")
    let job = fx.dir / "reopen-job"
    let againPath = fx.dir / "reopen-shotlog.csv"
    writeFile(againPath, "shot point,X,Y,UTC microseconds\n" &
      "1000.0,29.123456789,1," & $at(10) & "\n" &
      "1001,5,2," & $at(20) & "\n")
    nextPath = againPath
    steps.setLen 0
    proc xCol(f: FrameInfo): int =
      let v = f.core.shotTableView
      if v == nil: return -1
      for i, c in v.columns:
        if roleOf(c) == crX: return i
      -1
    proc shownX(f: FrameInfo): string =
      let v = f.core.shotTableView
      if v == nil or f.xCol < 0: ""
      else: v[].shownCell(0, crX, "")
    step("the bar again", proc (f: FrameInfo) =
      f.resizeWindow(1920, 1080)
      f.keepInMainWindow(),
      proc (f: FrameInfo): bool = f.markOf("menu.Project").size.x > 0)
    step("a project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: job, projectName: "reopen")),
      proc (f: FrameInfo): bool =
        f.core.project.dir == job and f.core.projectOpening.len == 0 and
          f.core.recordsReady)
    step("Project again", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool =
      result = f.markOf("menu.Import shot log...").size.x > 0
      if not result: discard f.hoverMenu("Shot log"))
    step("import the table", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Import shot log...").centre),
      proc (f: FrameInfo): bool =
        f.applyShownMap()
        let v = f.core.shotTableView
        v != nil and v.view.rows.len == 2)
    # close opens the default project; an open asked before that open ends is refused
    step("close the project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseProject)),
      proc (f: FrameInfo): bool =
        f.core.project.dir == f.core.defaultProjectDir and f.core.projectOpening.len == 0 and
          not f.core.shotTableListed)
    step("open it again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenProject, projectPath: job)),
      proc (f: FrameInfo): bool =
        let v = f.core.shotTableView
        why = $f.core.shotTableListed & " " & $f.core.project.dir
        f.core.project.dir == job and f.core.shotTableListed and v != nil and
          v.view.rows.len == 2)
    step("Shot log", proc (f: FrameInfo) =
      if f.markOf("shotlog").size.x == 0: f.click(f.markOf("menu.View").centre),
      proc (f: FrameInfo): bool =
        if f.markOf("shotlog").size.x == 0 and f.markOf("menu.window.shotlog").size.x > 0:
          f.click(f.markOf("menu.window.shotlog").centre)
        elif f.markOf("shotlog").size.x == 0 and wait mod 10 == 0:
          f.click(f.markOf("menu.View").centre)
        f.markOf("shotlog").size.x > 0)
    step("room for the table", proc (f: FrameInfo) =
      f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
        "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n"),
      proc (f: FrameInfo): bool =
        f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
          f.has("shotlog.catalogue"))
    step("the table's own grid", noop, proc (f: FrameInfo): bool =
      why = $f.markNames("shotlog.header ") & " " & $f.markNames("shotlog.cell 0 ") &
        " " & $f.markNames("shotlog.col ")
      f.core.shotTableListed and f.xCol >= 0 and f.has("shotlog.col " & $f.xCol & " X") and
        f.has("shotlog.header X") and f.cellOf(f.xCol) == "29.123456789" and
        f.shownX == "29.123456789" and f.markOf("shotlog.grid").size.x > 0)
    step("an edit after a reopen did not land", proc (f: FrameInfo) =
      let v = f.core.shotTableView
      f.apply(Command(kind: ckEditShotCell, logCol: f.xCol,
        logTime: v.view.rows[0].timeUtcUs, logCell: "40")),
      proc (f: FrameInfo): bool =
        why = f.cellOf(f.xCol) & " / " & f.shownX
        f.core.shotTableListed and f.cellOf(f.xCol) == "40" and f.shownX == "40")
    step("undo after a reopen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUndoShotEdit)),
      proc (f: FrameInfo): bool =
        why = f.cellOf(f.xCol) & " / " & f.shownX
        f.cellOf(f.xCol) == "29.123456789" and f.shownX == "29.123456789")
    # row 0 has X 29.12..., row 1 has 5: sorted by X, row 1 comes first
    step("sort the table by X", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.header X").centre),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.sort ") & " " & $f.core.project.doc.shotLayout
        f.has("shotlog.sort X") and
          f.core.project.doc.shotLayout.sort == @[(name: "X", descending: false)] and
          f.rowY(1) > 0 and f.rowY(1) < f.rowY(0))
    step("the layout set from outside is not shown", proc (f: FrameInfo) =
      var l = f.core.shotLayout
      for c in l.columns.mitems:
        if c.name == "Y": c.hidden = true
      f.apply(Command(kind: ckShotLayout, slogLayout: l)),
      proc (f: FrameInfo): bool =
        why = $f.markNames("shotlog.header ")
        f.has("shotlog.header X") and not f.has("shotlog.header Y") and
          f.has("shotlog.sort X"))
    step("filter the table", proc (f: FrameInfo) = f.click(f.markOf("shotlog.filter").centre),
      proc (f: FrameInfo): bool =
      why = $f.markNames("shotlog.filtered ")
      if wait == 5: f.typeText("29.1")
      f.has("shotlog.filtered 1") and f.has("shotlog.listed 1"))
    step("choose a table row", proc (f: FrameInfo) =
      f.click(f.markOf("shotlog.row 0").centre),
      proc (f: FrameInfo): bool =
        why = $f.core.shotRowsChosen.rows & " " & $f.core.shotRowsChosen.log
        f.core.shotRowsChosen.log == ShotTableLogId and f.core.shotRowsChosen.rows == @[0] and
          f.markNames("shotlog.chosen ").len > 0)
    step("close the project again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseProject)),
      proc (f: FrameInfo): bool =
        f.core.project.dir == f.core.defaultProjectDir and f.core.projectOpening.len == 0)
    step("the layout after opening again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenProject, projectPath: job)),
      proc (f: FrameInfo): bool =
        let v = f.core.shotTableView
        why = $f.markNames("shotlog.header ") & " " & $f.markNames("shotlog.sort ")
        f.core.project.dir == job and v != nil and v.view.rows.len == 2 and
          f.has("shotlog.catalogue") and f.has("shotlog.sort X") and
          f.has("shotlog.header X") and not f.has("shotlog.header Y"))

    (current, wait, started, failed) = (0, 0, false, "")
    opts.configDir = some(fx.dir / "config-reopen")
    let reopened = run(opts)
    doAssert reopened == 0, "run() exit code " & $reopened
    doAssert failed.len == 0, failed
    doAssert current == steps.len, "stopped at " & steps[min(current, steps.high)].name
    echo "tguishottable: ", steps.len, " steps after a reopen"

when isMainModule:
  main()
