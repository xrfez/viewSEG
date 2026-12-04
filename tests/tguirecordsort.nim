## The Records window's sort in the running frontend, headless.
##
## A click on the Aux header reaches the book (Aux upwards) and the rows follow. When the file shown
## has no auxiliary traces the Aux column is gone: the table's own spec that follows is not the
## user's click, so the book (and the layout, the default project's `layout.nif`) keeps Aux upwards,
## and the sort comes back in force when a file with auxiliary traces is shown again. A click on a
## header that is shown, with the book's column missing, is the user's and replaces it.
##
## Sorting, then opening a project (the file, closed by the change, shown again in it), does not
## write a Records order into the project's layout: the table is put back on its default, and that
## push is not a click. Switching is covered in `trecordsort` (no window): each project shows its
## own order, or none.
##
## Closing the file (the table is not begun) with ImGui's memory-compact timer
## at 0, then showing the file again, does not write a sort: book none stays
## none and `layout.nif` gains no Records order; a kept Aux sort, with the Aux
## column not shown, stays Aux. A header click after that compaction is still
## posted.
##
## Seen to fail: with the chosen column's missing treated as nothing chosen (the
## table's spec posted as a click), "a missing column changed the book to place";
## with the header press not seen, "a header click did not reach the book:
## (column: place, descending: false)"; with the push back to the default read
## back as a click, the project's layout gained `(records`; with a dirtied sort
## spec taken for a click, "book none became place" and "compaction replaced a
## kept sort with place".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, project, state]
import viewSEG/core/app/defaultproject
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[fixtures, waiting]

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc layoutIn(config: string): string =
  ## The window layout of a run whose settings folder is `config`: its default project's.
  config / DefaultProjectName / ProjectLayoutName

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    let withAux = fx.spectrumAuxSegy()
    let without = fx.patchySegy()
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    proc order(f: FrameInfo): RecordsOrder =
      f.core.windows.records.order.get(RecordsOrder(column: rscPlace))
    var at: Vec2
    proc click(f: FrameInfo; mark: string) =
      ## A click on `mark`, over frames `wait` 1 to 5.
      if wait == 1:
        at = f.markOf(mark).centre
        f.moveMouse(at)
      if wait == 3: f.pressMouse(at, true)
      if wait == 5: f.pressMouse(at, false)
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.keepInMainWindow
      template next(n: int) =
        stage = n
        wait = 0
      if overdue(f.index, 3000, since):
        failed = "stopped at stage " & $stage
        f.stop()
        return
      case stage
      of 0:
        if wait > 5 and f.markOf("records.header Aux").size.x > 0:
          doAssert f.core.windows.records.order.isNone, "a sort was chosen before any click"
          next 1
      of 1: # a real header click reaches the book
        f.click("records.header Aux")
        if wait > 10:
          if f.order != RecordsOrder(column: rscAux):
            failed = "a header click did not reach the book: " & $f.order
            f.stop()
          else:
            next 2
      of 2: # a file without the column
        if wait == 1: f.apply Command(kind: ckShowFile, panel: MainPanel, path: without)
        if wait > 40:
          if f.markOf("records.header Aux").size.x > 0:
            failed = "the Aux column is still shown"
            f.stop()
          elif f.order != RecordsOrder(column: rscAux):
            failed = "a missing column changed the book to " & $f.order.column
            f.stop()
          else:
            f.flush()
            next 3
      of 3: # and back
        if wait == 1: f.apply Command(kind: ckShowFile, panel: MainPanel, path: withAux)
        if wait > 40:
          if f.order != RecordsOrder(column: rscAux):
            failed = "the sort did not come back: " & $f.order
          f.stop()
      else: f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config),
      openPaths: @[withAux], windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache"),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    let text = squeezed(readFile(layoutIn(config)))
    doAssert "(records(orderaux))" in text, text
    echo "tguirecordsort: a click reaches the book; a missing column leaves it"

    block openProject:
      let config = fx.dir / "openproj"
      createDir(config)
      let field = fx.dir / "field"
      let job = fx.dir / "Job"
      createDir(field)
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var failed = ""
      var at: Vec2
      var reshown = false
      proc click(f: FrameInfo; mark: string) =
        if wait == 1:
          at = f.markOf(mark).centre
          f.moveMouse(at)
        if wait == 3: f.pressMouse(at, true)
        if wait == 5: f.pressMouse(at, false)
      proc hook(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        template next(n: int) =
          stage = n
          wait = 0
        if overdue(f.index, 3000, since):
          failed = "stopped at stage " & $stage
          f.stop()
          return
        case stage
        of 0:
          if wait > 5 and f.markOf("records.header Aux").size.x > 0:
            next 1
        of 1:
          f.click("records.header Aux")
          if wait > 10:
            if f.order != RecordsOrder(column: rscAux):
              failed = "a header click did not reach the book: " & $f.order
              f.stop()
            else:
              next 2
        of 2:
          # the start's project (the default) is being opened: a project made meanwhile is refused
          if wait == 1 and not f.core.inProject: wait = 0
          if wait == 1:
            f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
          # the change closes the file (D368): it is shown again in the new project
          if not reshown and f.core.project.dir == job and f.core.projectOpening.len == 0:
            f.apply Command(kind: ckShowFile, panel: MainPanel, path: withAux)
            reshown = true
          if f.core.project.dir == job and f.markOf("records.header Aux").size.x > 0:
            next 3
        of 3:
          # the table has drawn with the project's book; the push's next frame has passed
          if wait > 6:
            if f.core.windows.records.order.isSome:
              failed = "opening a project wrote a Records sort: " & $f.order.column
            f.flush()
            f.stop()
        else: f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[withAux], windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache2"),
        theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"), onFrame: hook))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      let layout = job / ProjectLayoutName
      doAssert fileExists(layout), "the project wrote no layout"
      let text = squeezed(readFile(layout))
      doAssert "(records" notin text, "the project's layout gained a Records sort: " & text
      echo "tguirecordsort: opening a project does not keep the table's default as a sort"

    block compaction:
      let config = fx.dir / "compact"
      createDir(config)
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var failed = ""
      var at: Vec2
      var noneLayout = ""
      proc bookOrder(f: FrameInfo): RecordsOrder =
        f.core.windows.records.order.get(RecordsOrder(column: rscPlace))
      proc clickHeader(f: FrameInfo; mark: string) =
        if wait == 1:
          at = f.markOf(mark).centre
          f.moveMouse(at)
        if wait == 3: f.pressMouse(at, true)
        if wait == 5: f.pressMouse(at, false)
      proc hook(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        template next(n: int) =
          stage = n
          wait = 0
        if overdue(f.index, 4000, since):
          failed = "stopped at stage " & $stage &
            (if failed.len > 0: " after " & failed else: "")
          f.stop()
          return
        case stage
        of 0:
          if wait > 5 and f.markOf("records.header Aux").size.x > 0:
            if f.core.windows.records.order.isSome:
              failed = "a sort was chosen before any click"
              f.stop()
            else: next 1
        of 1: # the file is closed: the table is not begun
          if wait == 1 and f.core.sessions.len > 0:
            f.apply Command(kind: ckClose, file: f.core.sessions[0].id)
          if wait > 3 and f.core.sessions.len == 0 and
              f.markOf("records.header #").size.x == 0:
            next 2
        of 2:
          igGetIO_Nil().ConfigMemoryCompactTimer = 0
          if wait > 3: next 3
        of 3:
          if wait == 1:
            f.apply Command(kind: ckShowFile, panel: MainPanel, path: withAux)
          if wait > 5 and f.markOf("records.header Aux").size.x > 0:
            igGetIO_Nil().ConfigMemoryCompactTimer = 60
            if f.core.windows.records.order.isSome:
              failed.add "book none became " & $f.bookOrder.column & "; "
            f.flush()
            let layoutPath = layoutIn(config)
            noneLayout = if fileExists(layoutPath): squeezed(readFile(layoutPath)) else: ""
            if "(records" in noneLayout: failed.add "layout gained a Records order; "
            next 4
        of 4:
          f.clickHeader("records.header Aux")
          if wait > 12:
            if f.bookOrder.column != rscAux:
              failed.add "a header click after compaction was not posted: " &
                $f.bookOrder.column & "; "
            next 5
        of 5:
          if wait == 1:
            f.apply Command(kind: ckShowFile, panel: MainPanel, path: without)
          if f.markOf("records.header #").size.x > 0 and
              f.markOf("records.header Aux").size.x == 0 and wait > 4:
            if f.bookOrder.column != rscAux:
              failed.add "the kept sort was already " & $f.bookOrder.column &
                " before compaction; "
            next 6
        of 6:
          if wait == 1 and f.core.sessions.len > 0:
            f.apply Command(kind: ckClose, file: f.core.sessions[0].id)
          if wait > 3 and f.core.sessions.len == 0: next 7
        of 7:
          igGetIO_Nil().ConfigMemoryCompactTimer = 0
          if wait > 3: next 8
        of 8:
          if wait == 1:
            f.apply Command(kind: ckShowFile, panel: MainPanel, path: without)
          if wait > 5 and f.markOf("records.header #").size.x > 0 and
              f.markOf("records.header Aux").size.x == 0:
            igGetIO_Nil().ConfigMemoryCompactTimer = 60
            if f.bookOrder.column != rscAux:
              failed.add "compaction replaced a kept sort with " & $f.bookOrder.column & "; "
            f.stop()
        else: f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[withAux], windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache3"),
        theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"), onFrame: hook))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert "(records" notin noneLayout, noneLayout
      echo "tguirecordsort: compaction does not write a sort; a click after it does"

when isMainModule:
  main()
