## The Shot log grid sorted by several columns and rearranged, in the running frontend, headless. A
## click on a header sorts by it; Shift-click adds a further key, and a second Shift-click turns
## that key round; each header says its place and direction and the rows come in the sort's order,
## ties in file order, while the selection, a click and the marks still name the log's own rows. The
## sort is made once, not every frame. A header dragged onto another takes its place. Closed (into
## the default project) and opened again, the project brings back its shot table and no log (the
## table is the log's only home), and the window shows the table's own grid. The layout (order,
## sort) is kept with the project: the log imported again shows it. So is where a window was
## resized to right before the close. The header's menu clears
## the sort and resets the columns, which brings back the table's order (its own columns, line
## and x, before the mapped SourcePoint). GPSTB is the shot's time, the table's key: it is the
## leading Time (UTC) column, not a column of its own.
##
## A menu import in a project stops on the column map before the log is loaded, and a log
## with neither GPSTB nor Time (UTC) is not imported. This log has a GPSTB column, and the
## import step clicks Apply, then Keep if the table asks. Seen to fail: without that click,
## "import the log did not happen: shotlog.summary No shot log is loaded".
##
## Seen to fail: with the second key replacing the first, `shiftAddsAKey` saw rows in
## the order of the last key alone; with ties listed in the reverse of the file order,
## `twoKeys` listed row 5 before row 1; with the sort built every frame,
## `builtOnce` saw the stamp move; with the dragged header dropped where it was,
## `dragMoves` found the order unchanged; with the settings' layout not taken by an import,
## "import it again" found the file's order back; with Dear ImGui telling a change a second
## late (`IniSavingRate = 1`), "open it again" found the window where a new project puts it,
## not where it was resized to just before the close.
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, shotlayout, state]
import viewSEG/ui/imgui/app
import utils/menunav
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

proc answerImport(f: FrameInfo; n: int) =
  ## A menu import stops on the column map, then may ask about shots the file lacks.
  if f.markOf("shotlog.import").size.x > 0:
    let apply = f.markOf("shotlog.apply")
    if apply.size.x > 0 and n mod 8 == 0: f.click(apply.centre)
  elif f.markOf("shotlog.question.keep").size.x > 0 and n mod 8 == 0:
    f.click(f.markOf("shotlog.question.keep").centre)

proc drawnRows(f: FrameInfo): seq[int] =
  for n in f.markNames("shotlog.row "):
    result.add parseInt(n["shotlog.row ".len .. ^1])

proc headerNames(f: FrameInfo): seq[string] =
  for n in f.markNames("shotlog.header "):
    result.add n["shotlog.header ".len .. ^1]

proc stampOf(f: FrameInfo): string =
  for n in f.markNames("shotlog.built "): return n

proc sortLine(f: FrameInfo): string =
  for n in f.markNames("shotlog.sort "): return n["shotlog.sort ".len .. ^1]

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    let root = currentSourcePath().parentDir.parentDir
    let log = fx.dir / "sortlog.csv"
    # two rows tie on line 2 and point 5 (rows 0 and 4), two on line 1 and point 9
    # gpstb is the shot's time: without it a project import is refused and the log never loads
    writeFile(log, "line,point,x,gpstb\n" &
      "2,5,a,1300000001000000\n1,9,b,1300000002000000\n2,3,c,1300000003000000\n" &
      "1,7,d,1300000004000000\n2,5,e,1300000005000000\n1,9,f,1300000006000000\n" &
      "3,1,g,1300000007000000\n2,8,h,1300000008000000\n")
    let project = fx.dir / "project"
    let shots = root / ".scratch" / "slogtable-shots"
    let sortedShot = shots / "sorted-two-columns.png"
    let movedShot = shots / "rearranged.png"
    createDir(shots)
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    var why = ""
    var stamp = ""
    var stampFrames = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool;
        limit = 600) =
      steps.add Step(name: name, limit: limit, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shiftClick(f: FrameInfo; name: string) =
      let at = f.markOf("shotlog.header " & name).centre
      f.moveMouse(at)
      f.pressKey(skShift, true, {smShift})
      f.pressMouse(at, true)
      f.pressMouse(at, false)
      f.pressKey(skShift, false)

    step("the bar", proc (f: FrameInfo) =
      f.resizeWindow(1920, 1080)
      f.keepInMainWindow(),
      proc (f: FrameInfo): bool =
        f.markOf("menu.Project").size.x > 0 and f.windowSize == (1920, 1080))
    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", noop, proc (f: FrameInfo): bool = f.core.inProject)
    step("a project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: project)),
      proc (f: FrameInfo): bool = f.core.project.dir == project)
    step("Project", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool =
      result = f.markOf("menu.Import shot log...").size.x > 0
      if not result: discard f.hoverMenu("Shot log"))
    step("import the log", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Import shot log...").centre),
      proc (f: FrameInfo): bool =
        f.answerImport(wait)
        why = f.markNames("shotlog.summary ").join("|")
        "Shot table" in why and "8 rows" in why
      , 2000)
    step("room", proc (f: FrameInfo) =
      f.arrangeWindows(f.layoutText & "[Window][###shotlog]\nPos=20,80\nSize=1500,850\n" &
        "Collapsed=0\n\n[viewSEG][Windows]\nHidden=aux,missing,quality,vibfolder,output\n\n"),
      proc (f: FrameInfo): bool =
        why = $f.windowPlace("shotlog") & " " & $f.markNames("shotlog.header ") & " " &
          $f.markOf("shotlog.header SourcePoint")
        f.windowPlace("shotlog").inSight and not f.windowPlace("shotlog").docked and
          f.markOf("shotlog.header SourcePoint").size.x > 0 and
          f.markNames("shotlog.header ").len == 5)
    step("the file's order", noop, proc (f: FrameInfo): bool =
      why = $f.drawnRows
      f.drawnRows == @[0, 1, 2, 3, 4, 5, 6, 7] and f.sortLine == "")
    step("click line", proc (f: FrameInfo) = f.click(f.markOf("shotlog.header line").centre),
      proc (f: FrameInfo): bool =
      why = $f.drawnRows
      f.markNames("shotlog.headersort line 1 up").len > 0 and
        f.drawnRows == @[1, 3, 5, 0, 2, 4, 7, 6])
    step("Shift-click point", proc (f: FrameInfo) = f.shiftClick("SourcePoint"),
      proc (f: FrameInfo): bool =
      why = $f.drawnRows & " " & $f.markNames("shotlog.headersort ")
      # line first, then point; ties (rows 1 and 5, rows 0 and 4) in file order
      result = f.markNames("shotlog.headersort line 1 up").len > 0 and
        f.markNames("shotlog.headersort SourcePoint 2 up").len > 0 and
        f.drawnRows == @[3, 1, 5, 2, 0, 4, 7, 6] and f.sortLine == "line, SourcePoint"
      if result:
        doAssert f.savePng(sortedShot), "the sorted screenshot was not written")
    step("Shift-click point again", proc (f: FrameInfo) = f.shiftClick("SourcePoint"),
      proc (f: FrameInfo): bool =
      why = $f.drawnRows
      f.markNames("shotlog.headersort SourcePoint 2 down").len > 0 and
        f.drawnRows == @[1, 5, 3, 7, 0, 4, 2, 6])
    step("built once", proc (f: FrameInfo) =
      stamp = f.stampOf
      stampFrames = 0,
      proc (f: FrameInfo): bool =
        if f.stampOf != stamp: why = "the sort was built again: " & stamp & " then " & f.stampOf
        doAssert f.stampOf == stamp, why
        inc stampFrames
        stamp.len > 0 and stampFrames > 30)
    step("a click keeps the log's row", proc (f: FrameInfo) =
      f.click(f.markOf(f.markNames("shotlog.time 0 ")[0]).centre),
      proc (f: FrameInfo): bool =
        let m = f.markNames("shotlog.time 0 ")
        if m.len > 0 and f.markNames("shotlog.at 0").len == 0 and wait mod 8 == 0:
          f.click(f.markOf(m[0]).centre)
        f.markNames("shotlog.at 0").len > 0 and f.core.shotRowsChosen.rows == @[0])
    step("drag x onto line", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("shotlog.header x (file)").centre),
      proc (f: FrameInfo): bool =
        let a = f.markOf("shotlog.header x (file)").centre
        let b = f.markOf("shotlog.header line").centre
        if wait == 3: f.pressMouse(a, true)
        if wait in 5 .. 12: f.moveMouse(vec2(a.x + (b.x - a.x) * float32(wait - 4) / 8, a.y))
        if wait == 16: f.pressMouse(b, false)
        why = $f.headerNames & " " & $f.core.shotLayout.columns & " " &
          $f.markNames("shotlog.headersort ")
        wait > 18 and f.headerNames == @["Time (UTC)", "status", "x (file)", "line",
            "SourcePoint"] and
          f.core.shotLayout.columns.len == 3 and f.core.shotLayout.columns[0].name == "x (file)" and
          f.markNames("shotlog.headersort SourcePoint 2 down").len > 0
      , 600)
    step("the sort kept through the move", noop, proc (f: FrameInfo): bool =
      why = $f.drawnRows
      f.drawnRows == @[1, 5, 3, 7, 0, 4, 2, 6] and f.sortLine == "line, SourcePoint -")
    step("a shot", noop, proc (f: FrameInfo): bool =
      doAssert f.savePng(movedShot), "the rearranged screenshot was not written"
      true)
    # Dear ImGui's save of the earlier changes is let through, so that only the resize below
    # is still to be told when the project closes
    step("the windows at rest", noop, proc (f: FrameInfo): bool =
      getMonoTime() - since > initDuration(milliseconds = 1500))
    var resized: Rect
    step("resize the window", proc (f: FrameInfo) =
      let r = f.windowPlace("shotlog").rect
      f.moveMouse(vec2(r.pos.x + r.size.x - 3, r.pos.y + r.size.y - 3)),
      proc (f: FrameInfo): bool =
        let r = f.windowPlace("shotlog").rect
        let corner = vec2(r.pos.x + r.size.x - 3, r.pos.y + r.size.y - 3)
        if wait == 3: f.pressMouse(corner, true)
        if wait == 5: f.moveMouse(vec2(corner.x - 100, corner.y - 50))
        if wait == 7: f.pressMouse(vec2(corner.x, corner.y), false)
        why = $r
        resized = r
        wait > 8 and r.size.x < 1450 and r.size.y < 830)
    step("close the project", proc (f: FrameInfo) = f.apply(Command(kind: ckCloseProject)),
      proc (f: FrameInfo): bool =
      f.core.project.dir == f.core.defaultProjectDir and not f.core.shotTableListed, 2000)
    # the shot table is the log's only home: the project brings back its table, no log
    step("open it again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenProject, projectPath: project)),
      proc (f: FrameInfo): bool =
        why = f.markNames("shotlog.summary ").join("|") & " " & $f.windowPlace("shotlog")
        f.core.project.dir == project and f.core.shotTableListed and
          f.windowPlace("shotlog").rect == resized and
          f.markNames("shotlog.catalogue").len > 0 and
          f.markNames("shotlog.summary Shot table").len > 0 and
          "8 rows" in f.markNames("shotlog.summary ").join("|"), 3000)
    step("Project once more", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool =
      result = f.markOf("menu.Import shot log...").size.x > 0
      if not result: discard f.hoverMenu("Shot log"))
    step("import it again", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Import shot log...").centre),
      proc (f: FrameInfo): bool =
        f.answerImport(wait)
        why = $f.headerNames & " " & f.sortLine & " " & $f.drawnRows
        f.core.shotTableListed and
          f.headerNames == @["Time (UTC)", "status", "x (file)", "line", "SourcePoint"] and
          f.sortLine == "line, SourcePoint -" and f.drawnRows == @[1, 5, 3, 7, 0, 4, 2, 6], 3000)
    step("the header menu", proc (f: FrameInfo) =
      let at = f.markOf("shotlog.header line").centre
      f.moveMouse(at)
      f.pressMouse(at, true, 3)
      f.pressMouse(at, false, 3),
      proc (f: FrameInfo): bool =
        if f.markOf("shotlog.menu.clearsort").size.x == 0 and wait mod 10 == 0:
          let at = f.markOf("shotlog.header line").centre
          f.moveMouse(at)
          f.pressMouse(at, true, 3)
          f.pressMouse(at, false, 3)
        f.markOf("shotlog.menu.clearsort").size.x > 0 and f.markOf("shotlog.menu.reset").size.x > 0)
    step("Clear sort", proc (f: FrameInfo) = f.click(f.markOf("shotlog.menu.clearsort").centre),
      proc (f: FrameInfo): bool =
      why = f.sortLine & " " & $f.drawnRows
      f.sortLine == "" and f.drawnRows == @[0, 1, 2, 3, 4, 5, 6, 7] and
        f.headerNames == @["Time (UTC)", "status", "x (file)", "line", "SourcePoint"])
    step("the header menu again", proc (f: FrameInfo) =
      let at = f.markOf("shotlog.header line").centre
      f.moveMouse(at)
      f.pressMouse(at, true, 3)
      f.pressMouse(at, false, 3),
      proc (f: FrameInfo): bool =
        if f.markOf("shotlog.menu.reset").size.x == 0 and wait mod 10 == 0:
          let at = f.markOf("shotlog.header line").centre
          f.moveMouse(at)
          f.pressMouse(at, true, 3)
          f.pressMouse(at, false, 3)
        f.markOf("shotlog.menu.reset").size.x > 0)
    step("Reset columns", proc (f: FrameInfo) = f.click(f.markOf("shotlog.menu.reset").centre),
      proc (f: FrameInfo): bool =
      why = $f.headerNames
      f.headerNames == @["Time (UTC)", "status", "line", "x (file)", "SourcePoint"] and
        f.core.shotLayout.sort.len == 0)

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
          failed = steps[at].name & " did not happen: " & why
          f.stop()
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkShotLog: @[log] else: @[]
    let opts = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[root / "assets"]), dialogs: hook, onFrame: onFrame)
    let code = run(opts)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguishotsort: ", steps.len, " steps"

when isMainModule:
  main()
