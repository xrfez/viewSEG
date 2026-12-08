## The Files window's sort in the running frontend, headless.
##
## The layout is the default project's, open at the start (`layout.nif` below is its own).
##
## A saved order whose column the table does not show (Trigger, in a listing
## of seismic files) sorts that frame by name and leaves the book: after the
## table has drawn, the book is still Trigger downwards and `layout.nif`
## still holds it. A click on the Name header, at the point a row's top-left
## plus (12, -12), toggles descending, posts the window command, and the
## order is still descending after a restart.
##
## With the book's column missing, a click on a header that is shown (Name)
## is the user's: the book becomes name (descending on the next click), the
## rows follow, and ImGui's first spec is still not taken for a click. A
## listing that has the column again shows the book's order (Folder, once the
## subfolders are included).
##
## Typing in the filter box changes the book and the rows (and is kept, also across a
## restart); with the user doing nothing, no setting is posted.
##
## Hiding the window (the table is not begun) with ImGui's memory-compact timer
## at 0, then showing it again, does not write a sort: book none stays none and
## `layout.nif` gains no order; a kept Trigger sort, whose column the listing
## does not show, stays Trigger. A header click after that compaction is still
## posted.
##
## Seen to fail: with the filter box's edit not posting the command, "typing did not reach
## the book"; with the buffer not taken from the book, "the saved filter did not survive a
## restart"; with a click dropped while the column is missing (the early
## return before the spec's dirty flag), "a click with the book's column
## missing did not sort downwards: trigger down"; with the book not pushed
## into the table once its column returns, "the returned column's order was
## not shown"; with a missing column posting a default window command,
## "a missing column changed the book to name"; with the Name header's click
## not posting that command, "a Name header click did not sort downwards: name";
## with a dirtied sort spec taken for a click, "book none became name" and
## "compaction replaced a kept sort with name down"; with the header press not
## seen, "a click with the book's column missing did not sort downwards: trigger down".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, layouts, state]
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[defaultproj, fixtures, waiting]

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc main*() =
  withFixtures fx:
    let shots = fx.dir / "line"
    createDir(shots)
    copyFile(fx.surveySegy(), shots / "shot.sgy")
    let cache = fx.dir / "cache"
    let themes = fx.dir / "no-user-themes"

    block missingColumn:
      let config = fx.dir / "trigger"
      discard makeDefaultProject(config) # its layout is the run's
      # the book's column is not in a seismic listing
      var seeded = WindowBook()
      seeded.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscTrigger,
        descending: true))))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var failed = ""
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = "stopped before the table left the Trigger sort"
          f.stop()
          return
        case stage
        of 0:
          if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0:
            stage = 1
            wait = 0
        of 1:
          if wait > 4:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column != fscTrigger or not order.descending:
              failed = "a missing column changed the book to " & $order.column &
                (if order.descending: " down" else: "")
            else:
              f.flush()
            f.stop()
        else: discard
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[shots], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      let text = squeezed(readFile(defaultLayoutIn(config)))
      doAssert "(ordertriggerdown)" in text, text

    block clickWhileMissing:
      let config = fx.dir / "missing click"
      discard makeDefaultProject(config) # its layout is the run's
      let pair = fx.dir / "pair"
      createDir(pair)
      copyFile(fx.surveySegy(), pair / "shot.sgy")
      copyFile(fx.surveySegy(), pair / "zeta.sgy")
      var seeded = WindowBook()
      seeded.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscTrigger,
        descending: true))))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var at = vec2(0, 0)
      var failed = ""
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = "stopped before the click sorted the rows, stage " & $stage
          f.stop()
          return
        case stage
        of 0:
          if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0 and
              f.markOf("files.row zeta.sgy").size.x > 0:
            let row = f.markOf("files.row shot.sgy")
            at = vec2(row.pos.x + 12, row.pos.y - 12)
            f.moveMouse(at)
            stage = 1
            wait = 0
        of 1:
          # nothing posted by itself, the rows by name
          if wait > 4:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column != fscTrigger or not order.descending:
              failed = "a missing column changed the book to " & $order.column
              f.stop()
            else:
              stage = 2
              wait = 0
        of 2, 3:
          if wait == 3: f.pressMouse(at, true)
          if wait == 5: f.pressMouse(at, false)
          if wait > 8:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column == fscName and order.descending:
              stage = 4
              wait = 0
            elif stage == 2:
              stage = 3
              wait = 0
              since = getMonoTime()
            else:
              failed = "a click with the book's column missing did not sort downwards: " &
                $order.column & (if order.descending: " down" else: "")
              f.stop()
        of 4:
          if wait > 3:
            if f.markOf("files.row zeta.sgy").pos.y >= f.markOf("files.row shot.sgy").pos.y:
              failed = "the rows did not follow the descending name"
            f.stop()
        else: discard
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[pair], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed

    block columnReturns:
      let config = fx.dir / "returns"
      discard makeDefaultProject(config) # its layout is the run's
      let top = fx.dir / "returning"
      createDir(top / "sub")
      copyFile(fx.surveySegy(), top / "shot.sgy")
      copyFile(fx.surveySegy(), top / "sub" / "zeta.sgy")
      var seeded = WindowBook()
      seeded.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscFolder,
        descending: true))))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var failed = ""
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = "stopped before the Folder column returned, stage " & $stage
          f.stop()
          return
        case stage
        of 0:
          if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0:
            stage = 1
            wait = 0
        of 1:
          if wait > 4:
            f.apply Command(kind: ckSubfolders, subfolders: true)
            stage = 2
            wait = 0
        of 2:
          if f.core.fileList.recursive and not f.core.fileList.scanning and
              f.markOf("files.row zeta.sgy").size.x > 0 and wait > 4:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column != fscFolder or not order.descending:
              failed = "the book changed to " & $order.column
            elif f.markOf("files.row zeta.sgy").pos.y >= f.markOf("files.row shot.sgy").pos.y:
              failed = "the returned column's order was not shown"
            f.stop()
        else: discard
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[top], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed

    block nameHeader:
      let config = fx.dir / "click"
      discard makeDefaultProject(config) # its layout is the run's
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var at = vec2(0, 0)
      var failed = ""
      var row = vec2(-1, -1) # where the row's mark was, and for how many frames
      var heldFor = 0
      var before = none(FilesOrder) # the book's order when the header was clicked
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        let order = f.core.windows.files.order.get(FilesOrder())
        if overdue(f.index, 3000, since):
          failed = "stopped before the Name header sorted downwards, stage " & $stage &
            ", the order " & $order.column & (if order.descending: " down" else: "") &
            ", the header at " & $at
          f.stop()
          return
        case stage
        of 0:
          # the listing read and the layout still: the row stays where its mark says
          let mark = f.markOf("files.row shot.sgy")
          if mark.pos.x == row.x and mark.pos.y == row.y: inc heldFor
          else: (row, heldFor) = (mark.pos, 0)
          if not f.core.fileList.scanning and mark.size.x > 0 and heldFor >= 3:
            at = vec2(row.x + 12, row.y - 12)
            f.moveMouse(at)
            stage = 1
            wait = 0
            since = getMonoTime()
        of 1, 2:
          # one click, then its effect: the order changes
          if wait == 3:
            before = f.core.windows.files.order
            f.pressMouse(at, true)
          if wait == 5: f.pressMouse(at, false)
          if wait > 5 and f.core.windows.files.order != before:
            if order.column == fscName and order.descending:
              f.flush()
              stage = 3
            elif stage == 1:
              stage = 2
              wait = 0
              since = getMonoTime()
            else:
              failed = "a Name header click did not sort downwards: " & $order.column &
                (if order.descending: " down" else: "")
              f.stop()
        of 3: f.stop()
        else: discard
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[shots], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      let saved = squeezed(readFile(defaultLayoutIn(config)))
      doAssert "(ordernamedown)" in saved, saved

      var again = ""
      proc onRestart(f: FrameInfo) =
        inc wait
        if overdue(f.index, 3000, since):
          again = "the restart did not show the saved sort"
          f.stop()
          return
        if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0 and
            wait > 4:
          let order = f.core.windows.files.order.get(FilesOrder())
          if order.column != fscName or not order.descending:
            again = "the saved sort did not survive a restart: " & $order.column &
              (if order.descending: " down" else: "")
          f.stop()
      wait = 0
      since = getMonoTime()
      let code2 = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[shots], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onRestart))
      doAssert code2 == 0, "restart exit code " & $code2
      doAssert again.len == 0, again
    block typedFilter:
      let config = fx.dir / "typed"
      discard makeDefaultProject(config) # its layout is the run's
      let pair = fx.dir / "typed pair"
      createDir(pair)
      copyFile(fx.surveySegy(), pair / "shot.sgy")
      copyFile(fx.surveySegy(), pair / "zeta.sgy")
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var at = vec2(0, 0)
      var failed = ""
      var rev = 0
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = "stopped before the typed filter reached the book, stage " & $stage
          f.stop()
          return
        case stage
        of 0:
          if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0 and
              f.markOf("files.row zeta.sgy").size.x > 0:
            rev = f.core.windowsRevision
            let box = f.markOf("files.filter")
            at = vec2(box.pos.x + box.size.x / 2, box.pos.y + box.size.y / 2)
            f.moveMouse(at)
            stage = 1
            wait = 0
        of 1:
          # the user did nothing: nothing was posted
          if wait > 6:
            if f.core.windowsRevision != rev or f.core.windows.files.filter.len > 0 or
                f.core.keptWindows != WindowBook():
              failed = "the window posted a setting on its own"
              f.stop()
            else:
              stage = 2
              wait = 0
        of 2:
          if wait == 3: f.pressMouse(at, true)
          if wait == 5: f.pressMouse(at, false)
          if wait == 7: f.typeText("zet")
          if wait > 14:
            if f.core.windows.files.filter != "zet":
              failed = "typing did not reach the book: \"" & f.core.windows.files.filter & "\""
            elif f.markOf("files.row zeta.sgy").size.x == 0 or
                f.markOf("files.row shot.sgy").size.x > 0:
              failed = "the rows did not follow the typed filter"
            elif f.core.keptWindows.files.filter != "zet":
              failed = "the typed filter was not kept"
            else:
              f.flush()
              stage = 3
            if failed.len > 0: f.stop()
        of 3: f.stop()
        else: discard
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[pair], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert "(filter\"zet\")" in squeezed(readFile(defaultLayoutIn(config)))

      var again = ""
      proc onRestart(f: FrameInfo) =
        inc wait
        if overdue(f.index, 3000, since):
          again = "the restart did not show the saved filter"
          f.stop()
          return
        if not f.core.fileList.scanning and f.markOf("files.row zeta.sgy").size.x > 0 and
            wait > 4:
          if f.markOf("files.row shot.sgy").size.x > 0 or f.core.windows.files.filter != "zet":
            again = "the saved filter did not survive a restart"
          f.stop()
      wait = 0
      since = getMonoTime()
      let code2 = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[pair], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onRestart))
      doAssert code2 == 0, "restart exit code " & $code2
      doAssert again.len == 0, again
    echo "tguifilessort: a missing column left the book; a Name click and a typed filter survived a restart"

    block compaction:
      let config = fx.dir / "compact"
      discard makeDefaultProject(config) # its layout is the run's
      var stage = 0
      var wait = 0
      var since = getMonoTime()
      var failed = ""
      var at: Vec2
      var shown = false
      var clicks = 0
      var noneLayout = ""
      proc clickAt(f: FrameInfo; p: Vec2) =
        f.moveMouse(p)
        f.pressMouse(p, true)
        f.pressMouse(p, false)
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        template next(n: int) =
          stage = n
          wait = 0
          shown = false
        if overdue(f.index, 4000, since):
          failed = "stopped at stage " & $stage &
            (if failed.len > 0: " after " & failed else: "")
          f.stop()
          return
        case stage
        of 0:
          if not f.core.fileList.scanning and f.markOf("files.row shot.sgy").size.x > 0 and
              wait > 4:
            if f.core.windows.files.order.isSome:
              failed = "a sort was chosen before any click"
              f.stop()
            else: next 1
        of 1, 6: # close the Files tab: the table is not begun
          if wait == 2:
            at = f.tabCloseAt("files")
            if at.x <= 0:
              failed = "no Files tab to close at stage " & $stage
              f.stop()
              return
            f.moveMouse(at)
          if wait == 4: f.pressMouse(at, true)
          if wait == 6: f.pressMouse(at, false)
          if wait > 10 and awFiles in f.hiddenWindows: next(stage + 1)
        of 2, 7:
          igGetIO_Nil().ConfigMemoryCompactTimer = 0
          if wait > 3: next(stage + 1)
        of 3, 8: # show the window again
          let item = f.markOf("menu.window.files")
          if not shown:
            if item.size.x > 0:
              clickAt(f, item.centre)
              shown = true
            elif wait == 1 or wait mod 12 == 0:
              clickAt(f, f.markOf("menu.View").centre)
          elif wait > 24 and awFiles in f.hiddenWindows:
            shown = false
            wait = 0
          elif awFiles notin f.hiddenWindows and
              f.markOf("files.row shot.sgy").size.x > 0:
            igGetIO_Nil().ConfigMemoryCompactTimer = 60
            let order = f.core.windows.files.order
            if stage == 3:
              if order.isSome:
                failed.add "book none became " & $order.get.column &
                  (if order.get.descending: " down" else: "") & "; "
              f.flush()
              let layoutPath = defaultLayoutIn(config)
              noneLayout = if fileExists(layoutPath): squeezed(readFile(layoutPath)) else: ""
              if "(order" in noneLayout: failed.add "layout gained an order; "
              next 4
            else:
              if order.isNone or order.get.column != fscTrigger or not order.get.descending:
                let got = if order.isNone: "none" else: $order.get.column &
                  (if order.get.descending: " down" else: "")
                failed.add "compaction replaced a kept sort with " & got & "; "
              f.stop()
        of 4:
          if wait == 1:
            let row = f.markOf("files.row shot.sgy")
            at = vec2(row.pos.x + 12, row.pos.y - 12)
            f.moveMouse(at)
          if wait == 3: f.pressMouse(at, true)
          if wait == 5: f.pressMouse(at, false)
          if wait > 10:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column == fscName and order.descending:
              f.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
                order: some(FilesOrder(column: fscTrigger, descending: true))))
              next 5
            elif clicks == 0:
              clicks = 1
              wait = 0
            else:
              failed.add "a header click after compaction was not posted: " &
                $order.column & (if order.descending: " down" else: "") & "; "
              f.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
                order: some(FilesOrder(column: fscTrigger, descending: true))))
              next 5
        of 5:
          if wait > 4:
            let order = f.core.windows.files.order.get(FilesOrder())
            if order.column != fscTrigger or not order.descending:
              failed.add "the kept sort was already " & $order.column &
                (if order.descending: " down" else: "") & " before compaction; "
            next 6
        else: f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[shots], windowSize: (1600, 1000), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0, "run() exit code " & $code
      doAssert failed.len == 0, failed
      doAssert "(order" notin noneLayout, noneLayout
      echo "tguifilessort: compaction does not write a sort; a click after it does"

when isMainModule: main()
