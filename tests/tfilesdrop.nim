## The Files window's two drop-downs (controller, vibrator) are kept in the window book, so
## in `layout.nif` and in a project.
##
## Core: a choice made by a window command is kept, saved and read back; "all" is not written;
## a layout written before these settings has no such nodes and leaves "all"; a node that is
## not one number of 0 or more is said once and "all" stands; a patch of one drop-down leaves
## the other, the filter and the order alone, also when an agent gives it in part; an agent
## below level keep changes the live book and writes nothing, at keep it is written; a project
## keeps its own choice and the user's comes back on close.
##
## Window (headless; the layout is the default project's, open at the start): a saved vibrator
## choice narrows the listing of a signature folder after a
## restart; a click on "All vibrators" in the open drop-down posts the command, shows every file
## and is kept; a saved controller no file of the folder has hides the signature files without
## a crash, and the drop-down still shows (it names the number, "All" is one click away).
##
## Seen to fail: before the change the choices lived only in the window's own object, so no
## book field existed to restore (the test did not build against it); with the writer leaving
## out `(controller ...)`, "the controller did not round-trip"; with the "All vibrators" item
## posting no command, "the click on All did not reach the book". With the drop-downs drawn
## only when the listing had a signature file and the tick was on, a seismic-only folder
## failed "the controller drop-down was not drawn" (and the same for the vibrator). With the
## sentence leaving the filter unnamed, the words were "12 seismic files, 0 shown". With the
## sentence naming only the controller and saying to choose All, a name filter that also hid
## rows was left out: the words were "12 seismic files, 0 shown: only controller 4711 (choose
## All controllers to show the rest)". With the tick clause before the filters, the words were
## "11 signature files hidden (tick off), 0 shown: controller 4711". With the window waiting
## on the layout file again only for frames, the saved layout could still hold the choice.
##
## A folder of seismic files only, with a layout holding a controller or a vibrator: the
## sentence names it, and that drop-down is on screen so a click on All reaches the book and
## the rows come back. The program does not clear the choice. A name filter and a controller
## both in force are both named in the footer.

import std/[json, monotimes, options, os, strutils, tables]
import viewSEG/core/[filelist, geometry, layouts, project, sigtypes, state, windowbook]
import viewSEG/remote/tools
import viewSEG/ui/imgui/app
import viewSEG/view/filetable
import utils/[defaultproj, fixtures, sigfiles, waiting]
import parseSSDAT
import parseSSVIB

func squeezed(s: string): string =
  for c in s:
    if c notin {' ', '\n', '\r', '\t'}: result.add c

proc start(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepLayoutsIn(dir, [])

proc choose(st: var AppState; patch: WindowPatch; origin = coWindow) =
  st.apply Command(kind: ckWindows, origin: origin, window: widFiles, windowPatch: patch)

proc coreBlocks(tmp: string) =
  block roundTrip:
    var l = Layout(name: "D", imgui: "[Window][x]\n")
    l.windows.apply(widFiles, WindowPatch(controller: some(4321'i64), vibrator: some(12),
      filter: some("a")))
    var problems: seq[string]
    let back = readLayout(layoutDocument(l), "x.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back == l, "the controller did not round-trip"
    doAssert back.windows.files.controller == some(4321'i64) and back.windows.files.vibrator ==
        some(12)
    doAssert "(filter\"a\")(controller4321)(vibrator12)" in squeezed(layoutDocument(l))
    # all is the default and is not written
    l.windows.apply(widFiles, WindowPatch(controller: some(-1'i64), vibrator: some(-7)))
    doAssert l.windows.files.controller.isNone and l.windows.files.vibrator.isNone
    doAssert "(controller" notin squeezed(layoutDocument(l)) and
      "(vibrator" notin squeezed(layoutDocument(l)), "all was written"
    doAssert WindowBook() == Layout().windows

  block oldLayout:
    let old = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (order size) (filter \"a\"))))"
    var problems: seq[string]
    let back = readLayout(old, "old.nif", problems)
    doAssert problems.len == 0, "a layout without the choices was said: " & $problems
    doAssert back.windows.files.controller.isNone and back.windows.files.vibrator.isNone,
      "a layout without the choices did not leave all"
    var none: seq[string]
    doAssert readLayout("(.nif27)\n(layout (version 1) (imgui \"x\"))", "n.nif",
      none).windows == WindowBook()

  block badNodes:
    let bad = "(.nif27)\n(.vendor \"viewSEG\")\n(layout (version 1) (imgui \"x\")\n" &
      "(windows (files (controller -3) (vibrator \"x\") (controller 5) (vibrator 2 3))))"
    var problems: seq[string]
    let back = readLayout(bad, "bad.nif", problems)
    doAssert back.windows.files.controller.isNone and back.windows.files.vibrator.isNone,
      "a bad choice was taken: " & $back.windows.files
    doAssert problems.len >= 3 and "(controller)" in problems[0] and "(vibrator)" in problems[1],
      $problems
    doAssert "already set" in problems[2], $problems

  block patches:
    var b = WindowBook()
    b.apply(widFiles, WindowPatch(order: some(FilesOrder(column: fscSize)),
      filter: some("zz")))
    b.apply(widFiles, WindowPatch(controller: some(7'i64)))
    doAssert b.files.vibrator.isNone and b.files.filter == "zz" and
      b.files.order == some(FilesOrder(column: fscSize)), "a controller patch changed more"
    b.apply(widFiles, WindowPatch(vibrator: some(3)))
    doAssert b.files.controller == some(7'i64) and b.files.vibrator == some(3), "a vibrator patch changed more"
    b.apply(widFiles, WindowPatch(filter: some("")))
    doAssert b.files.controller == some(7'i64) and b.files.vibrator == some(3), "a filter patch changed them"
    let given = b.given(widFiles, WindowPatch(vibrator: some(0)))
    doAssert given.vibrator == some(3) and given.controller.isNone,
      "the prefill is not the book's own value"

  block levels:
    let cfg = tmp / "levels"
    var st = start(cfg)
    let rev = st.windowsRevision
    st.choose(WindowPatch(controller: some(-1'i64), vibrator: some(-1)))
    doAssert st.windowsRevision == rev, "an unchanged choice bumped the revision"
    st.agentLevel = alChange
    st.choose(WindowPatch(vibrator: some(12)), coAgent)
    doAssert st.windows.files.vibrator == some(12)
    doAssert st.keptWindows == WindowBook(), "change wrote what a save keeps"
    st.choose(WindowPatch(controller: some(4321'i64)))
    doAssert st.keptWindows.files.controller == some(4321'i64), "the window's choice was not kept"
    st.flushFiles()
    let saved = squeezed(readFile(cfg / LayoutFileName))
    doAssert "(controller4321)" in saved and "(vibrator" notin saved, saved
    st.agentLevel = alKeep
    st.choose(WindowPatch(vibrator: some(13)), coAgent)
    st.flushFiles()
    doAssert "(vibrator13)" in squeezed(readFile(cfg / LayoutFileName)),
      "keep did not write the choice"
    st.shutdown()
    # the saved choice comes back on the next start
    let loaded = loadLayoutFile(cfg / LayoutFileName)
    doAssert loaded.found and loaded.notes.len == 0, $loaded.notes
    var again = initAppState()
    again.takeWindows(loaded.layout.windows)
    doAssert again.windows.files.controller == some(4321'i64) and
      again.windows.files.vibrator == some(13),
      "the saved choices were not restored"
    again.shutdown()

  block agentPartial:
    let cfg = tmp / "partial"
    var st = start(cfg)
    st.agentLevel = alKeep
    let fe = Frontend()
    proc agent(st: var AppState; patch: JsonNode) =
      var applied = false
      let command = %*{"kind": "window settings", "window": "files", "windowPatch": patch}
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied, $command & ": " & answer
    st.choose(WindowPatch(controller: some(4321'i64), filter: some("abc")))
    agent(st, %*{"vibrator": 12})
    doAssert st.windows.files.controller == some(4321'i64) and st.windows.files.filter == "abc" and
      st.windows.files.vibrator == some(12), "a vibrator alone changed more: " & $st.windows.files
    agent(st, %*{"controller": -1})
    doAssert st.windows.files.controller.isNone and st.windows.files.vibrator == some(12)
    doAssert st.keptWindows == st.windows
    st.shutdown()

  block project:
    let cfg = tmp / "user"
    let field = tmp / "field"
    let job = tmp / "Job"
    createDir(field)
    var st = start(cfg)
    st.choose(WindowPatch(vibrator: some(11)))
    st.flushFiles()
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert settle(st, st.inProject), "the project did not open"
    doAssert st.windows.files.vibrator.isNone, "the user's choice was shown in the project"
    st.choose(WindowPatch(controller: some(99'i64)))
    st.flushFiles()
    doAssert "(controller99)" in squeezed(readFile(job / ProjectLayoutName))
    st.apply Command(kind: ckCloseProject)
    doAssert settle(st, not st.inProject), "the project did not close"
    doAssert st.windows.files.vibrator == some(11) and st.windows.files.controller.isNone,
      "the user's choice did not come back"
    st.shutdown()
    var again = start(cfg)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert settle(again, again.inProject), "the project did not reopen"
    doAssert again.windows.files.controller == some(99'i64) and again.windows.files.vibrator.isNone,
      "the project's choice did not come back"
    again.shutdown()

func centre(r: Rect): Vec2 =
  vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0

proc windowBlocks(tmp: string) =
  withFixtures fx:
    let dir = fx.dir / "4321" / "20010203"
    var dats, vibs: seq[string] = @[]
    for k in 0 ..< 5:
      let t = k * 10
      dats.add datFile(dir, "0042_200102030405" & intToStr(t, 2) & ".dat", SynthDat(serial: 4321,
        samples: 600, fileNumber: 7001 + k, vibrator: 11 + k mod 3, trigger: DatTime(year: 2001,
        month: 2, day: 3, hour: 4, minute: 5, second: t, nanosecond: 500_000_000)))
      vibs.add vibFile(dir, intToStr(100 + k, 4) & ".VIB", SynthVib(start: VibTime(year: 2001,
        month: 2, day: 3, hour: 4, minute: 5, second: t)))
    let cache = fx.dir / "cache"
    let themes = fx.dir / "no-user-themes"
    let rowOf = proc (p: string): string = "files.row " & p.extractFilename

    block vibratorChosen:
      # the vibrator 12 sweeps are dats[1] and dats[4] (and their .vib)
      let config = fx.dir / "vib"
      discard makeDefaultProject(config) # its layout is the run's
      var seeded = WindowBook()
      seeded.apply(widFiles, WindowPatch(vibrator: some(12)))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      var
        stage = 0
        wait = 0
        since = getMonoTime()
        at: Vec2
        failed = ""
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = "stopped at stage " & $stage
          f.stop()
          return
        proc click(mark: string) =
          # point first, click (press and release in one frame) a few frames later
          if wait == 1:
            at = f.markOf(mark).centre
            f.moveMouse(at)
          if wait == 5:
            f.pressMouse(at, true)
            f.pressMouse(at, false)
        case stage
        of 0: # the saved choice narrows the listing
          if not f.core.fileList.scanning and f.core.fileList.entries.len == 10 and
              f.has(rowOf(dats[1])) and wait > 10:
            if f.core.windows.files.vibrator != some(12):
              failed = "the saved vibrator was not restored"
            elif f.has(rowOf(dats[0])) or f.has(rowOf(vibs[2])) or not f.has(rowOf(vibs[4])):
              failed = "the listing did not follow the saved vibrator"
            if failed.len > 0: f.stop()
            else:
              inc stage
              wait = 0
        of 1: # open the drop-down
          click("files.vibrator")
          if wait > 8 and f.has("files.vibrator all"):
            inc stage
            wait = 0
        of 2: # and choose All
          click("files.vibrator all")
          if wait > 8:
            if wait > 60 and f.core.windows.files.vibrator.isSome:
              failed = "the click on All did not reach the book"
              f.stop()
            elif f.core.windows.files.vibrator.isNone and f.has(rowOf(dats[0])):
              f.flush()
              inc stage
              wait = 0
        of 3: # the layout is in its file before the program stops
          if "(vibrator" notin squeezed(readFile(defaultLayoutIn(config))):
            inc stage
            f.stop()
        else:
          f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[dats[1]], windowSize: (1500, 900), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0 and failed.len == 0, failed & " (exit code " & $code & ")"
      doAssert stage == 4, "stopped at stage " & $stage
      doAssert "(vibrator" notin squeezed(readFile(defaultLayoutIn(config))),
        "All was not kept"

    block controllerAbsent:
      # a controller no file of the folder has: no crash, the signature files are hidden, the
      # drop-down is still there to choose All
      let config = fx.dir / "ctl"
      discard makeDefaultProject(config) # its layout is the run's
      var seeded = WindowBook()
      seeded.apply(widFiles, WindowPatch(controller: some(9999'i64)))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      var
        wait = 0
        since = getMonoTime()
        failed = "the listing did not settle"
      proc onFrame(f: FrameInfo) =
        inc wait
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          f.stop()
          return
        if not f.core.fileList.scanning and f.core.fileList.entries.len == 10 and wait > 20:
          if f.core.windows.files.controller != some(9999'i64):
            failed = "the saved controller was not restored"
          elif f.has(rowOf(dats[1])) or f.has(rowOf(vibs[1])):
            failed = "a file passed a controller the folder does not have"
          elif not f.has("files.controller"):
            failed = "the drop-down went with the choice"
          else:
            failed = ""
          f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[dats[1]], windowSize: (1500, 900), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0 and failed.len == 0, failed & " (exit code " & $code & ")"

func wrapLines(s: string; width: int): int =
  ## How many lines `s` takes when wrapped on spaces at `width` characters, as the footer does.
  var col = 0
  result = 1
  for w in s.split(' '):
    if col == 0: col = w.len
    elif col + 1 + w.len <= width: col += 1 + w.len
    else:
      inc result
      col = w.len

proc sentenceBlocks() =
  ## The footer sentence, with no window: every combination of the three filters, the tick's
  ## own words kept, a long name cut to 20 characters, and the worst case fitting the reserved
  ## lines.
  proc shown(hiding: HidingFilters; name = "shot-a"; shownN = 0; seismic = 12; sigs = 0;
      surveys = 0; listed = true; ctl = 4711'i64; vib = 3): string =
    filtersShownWords(seismic, sigs, surveys, shownN, listed, name, hiding, ctl, vib)

  let none = shown(HidingFilters(), shownN = 12)
  doAssert none == "12 seismic files, 12 shown"
  doAssert ':' notin none
  doAssert "only" notin none and "choose" notin none

  doAssert shown(HidingFilters(name: true), shownN = 3) ==
    "12 seismic files, 3 shown: name \"shot-a\""
  doAssert shown(HidingFilters(controller: true)) ==
    "12 seismic files, 0 shown: controller 4711"
  doAssert shown(HidingFilters(vibrator: true), ctl = -1) ==
    "12 seismic files, 0 shown: vibrator 3"
  doAssert shown(HidingFilters(name: true, controller: true)) ==
    "12 seismic files, 0 shown: name \"shot-a\", controller 4711"
  doAssert shown(HidingFilters(name: true, vibrator: true), ctl = -1) ==
    "12 seismic files, 0 shown: name \"shot-a\", vibrator 3"
  doAssert shown(HidingFilters(controller: true, vibrator: true)) ==
    "12 seismic files, 0 shown: controller 4711, vibrator 3"
  doAssert shown(HidingFilters(name: true, controller: true, vibrator: true)) ==
    "12 seismic files, 0 shown: name \"shot-a\", controller 4711, vibrator 3"

  let singular = shown(HidingFilters(name: true), seismic = 1, sigs = 1, surveys = 1)
  doAssert singular ==
    "1 seismic file, 1 signature file, 1 survey file, 0 shown: name \"shot-a\""
  let tick = shown(HidingFilters(controller: true), seismic = 0, sigs = 11, listed = false,
    name = "")
  doAssert tick == "0 seismic files, 0 shown: controller 4711, 11 signature files hidden (tick off)"
  let tickLast = shown(HidingFilters(name: true, controller: true, vibrator: true), seismic = 3,
    sigs = 2, listed = false)
  doAssert tickLast.endsWith(
    "name \"shot-a\", controller 4711, vibrator 3, 2 signature files hidden (tick off)")
  doAssert tickLast.find("name") < tickLast.find("tick off")
  doAssert "signature files off" notin tick and "choose" notin tick and "only" notin tick

  let long = 'b'.repeat(21)
  doAssert shown(HidingFilters(name: true), name = 'b'.repeat(20)).endsWith(
    "name \"" & 'b'.repeat(20) & "\"")
  doAssert shown(HidingFilters(name: true), name = long).endsWith(
    "name \"" & 'b'.repeat(17) & "...\"")
  let umlaut = "ä".repeat(11)
  doAssert "name \"" & umlaut & "\"" in shown(HidingFilters(name: true), name = umlaut,
    seismic = 1)

  let five = shown(HidingFilters(name: true, controller: true, vibrator: true),
    seismic = 99999, ctl = 99999, vib = 99999)
  doAssert wrapLines(five, 29) <= 3
  let worst = shown(HidingFilters(name: true, controller: true, vibrator: true),
    name = 'a'.repeat(40), seismic = 99999, ctl = 99999, vib = 99999)
  doAssert worst.endsWith("name \"" & 'a'.repeat(17) & "...\", controller 99999, vibrator 99999")
  doAssert wrapLines(worst, 29) == 4
  doAssert wrapLines(worst, 29) <= FooterFilterLines

proc hidingBlocks() =
  ## A filter is named when it, on its own, hides a row. One that matches every row is not,
  ## even while it is in force; the tick hiding a signature file is not a controller hide.
  var list = FileList()
  list.entries = @[
    FileEntry(name: "shot-a.sgy", kind: fkSegy),
    FileEntry(name: "shot-b.sgy", kind: fkSegy),
    FileEntry(name: "other.sgy", kind: fkSegy),
  ]
  let open = filtersHiding(list, "", SweepFilter())
  doAssert not open.name and not open.controller and not open.vibrator
  let nameOnly = filtersHiding(list, "shot-a", SweepFilter())
  doAssert nameOnly.name and not nameOnly.controller and not nameOnly.vibrator
  let both = filtersHiding(list, "shot-a", SweepFilter(controller: 4711))
  doAssert both.name and both.controller and not both.vibrator
  let matchesAll = filtersHiding(list, "sgy", SweepFilter(controller: 4711))
  doAssert not matchesAll.name and matchesAll.controller
  let matchesNone = filtersHiding(list, "zzz", SweepFilter(controller: 4711, vibrator: 3))
  doAssert matchesNone.name and matchesNone.controller and matchesNone.vibrator
  var sigs = FileList()
  sigs.entries = @[FileEntry(name: "a.dat", kind: fkDat,
    sweep: SweepInfo(controller: 4711, serialFrom: sfFile, vibrator: 3))]
  let tickOnly = filtersHiding(sigs, "", SweepFilter(hide: true, controller: 4711))
  doAssert not tickOnly.controller and not tickOnly.name

proc seismicOnly() =
  ## A folder of seismic files only. A stored choice stays, its drop-down is drawn, and All
  ## brings the rows back. Progress is the book and the rows, not a count of frames.
  withFixtures fx:
    let src = fx.oneTraceSegy()
    let folder = fx.dir / "seismic-only"
    createDir(folder)
    var shots: seq[string] = @[]
    for name in ["shot-a.sgy", "shot-b.sgy", "shot-c.sgy"]:
      let p = folder / name
      copyFile(src, p)
      shots.add p
    let cache = fx.dir / "seis-cache"
    let themes = fx.dir / "no-user-themes-seis"
    let rowOf = proc (p: string): string = "files.row " & p.extractFilename

    proc runChoice(controller: bool) =
      let which = if controller: "controller" else: "vibrator"
      let node = if controller: "(controller" else: "(vibrator"
      let config = fx.dir / ("seis-" & which)
      discard makeDefaultProject(config) # its layout is the run's
      var seeded = WindowBook()
      if controller: seeded.apply(widFiles, WindowPatch(controller: some(4711'i64)))
      else: seeded.apply(widFiles, WindowPatch(vibrator: some(12)))
      writeFile(defaultLayoutIn(config), layoutDocument(Layout(
        imgui: "[Window][Files]\n", windows: seeded)))
      let combo = "files." & which
      let allItem = combo & " all"
      let other = "files." & (if controller: "vibrator" else: "controller")
      var
        stage = 0
        aimed = false
        since = getMonoTime()
        at: Vec2
        failed = ""
      proc held(f: FrameInfo): bool =
        if controller: f.core.windows.files.controller == some(4711'i64)
        else: f.core.windows.files.vibrator == some(12)
      proc cleared(f: FrameInfo): bool =
        if controller: f.core.windows.files.controller.isNone
        else: f.core.windows.files.vibrator.isNone
      proc onFrame(f: FrameInfo) =
        if f.index == 0: f.keepInMainWindow
        if overdue(f.index, 3000, since):
          failed = which & " stopped at stage " & $stage
          f.stop()
          return
        case stage
        of 0:
          if f.core.fileList.scanning or f.core.fileList.entries.len != shots.len: return
          if not held(f):
            failed = "the saved " & which & " was not restored"
          elif not f.has(combo):
            failed = "the " & which & " drop-down was not drawn"
          elif f.has(other):
            failed = "the other drop-down was drawn with no choice and no signature file"
          elif f.has(rowOf(shots[0])) or f.has(rowOf(shots[1])):
            failed = "a seismic file passed the saved " & which
          if failed.len > 0: f.stop()
          else:
            stage = 1
            aimed = false
        of 1: # open the drop-down; a click is retried until All is on screen
          if f.has(allItem):
            stage = 2
            aimed = false
          elif f.markOf(combo).size.x <= 0:
            failed = "the " & which & " drop-down went away"
            f.stop()
          elif not aimed:
            at = f.markOf(combo).centre
            f.moveMouse(at)
            aimed = true
          else:
            f.pressMouse(at, true)
            f.pressMouse(at, false)
            aimed = false
        of 2: # choose All; progress is the book, then the rows
          if cleared(f):
            stage = 3
          elif not f.has(allItem):
            stage = 1
            aimed = false
          elif not aimed:
            at = f.markOf(allItem).centre
            f.moveMouse(at)
            aimed = true
          else:
            f.pressMouse(at, true)
            f.pressMouse(at, false)
            aimed = false
        of 3:
          if cleared(f) and f.has(rowOf(shots[0])) and f.has(rowOf(shots[1])) and
              f.has(rowOf(shots[2])):
            f.flush()
            stage = 4
        of 4: # the layout is in its file before the program stops
          if node notin squeezed(readFile(defaultLayoutIn(config))):
            stage = 5
            f.stop()
        else: f.stop()
      let code = run(RunOptions(persist: true, configDir: some(config),
        openPaths: @[shots[0]], windowSize: (1500, 900), indexCacheDir: some(cache),
        theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
      doAssert code == 0 and failed.len == 0, failed & " (exit code " & $code & ")"
      doAssert stage == 5, which & " stopped at stage " & $stage
      doAssert node notin squeezed(readFile(defaultLayoutIn(config))),
        "All " & which & "s was not kept"

    runChoice(true)
    runChoice(false)

proc footerNamesBoth() =
  ## A name filter and a controller both hide rows: the footer names both, and does not say
  ## that choosing All shows the rest. Read back from the text mark, not only the pure func.
  withFixtures fx:
    let src = fx.oneTraceSegy()
    let folder = fx.dir / "footer-both"
    createDir(folder)
    var shots: seq[string] = @[]
    for name in ["shot-a.sgy", "shot-b.sgy", "shot-c.sgy"]:
      let p = folder / name
      copyFile(src, p)
      shots.add p
    let cache = fx.dir / "footer-cache"
    let themes = fx.dir / "no-user-themes-footer"
    let config = fx.dir / "footer-cfg"
    discard makeDefaultProject(config) # its layout is the run's
    var seeded = WindowBook()
    seeded.apply(widFiles, WindowPatch(filter: some("shot-a"), controller: some(4711'i64)))
    writeFile(defaultLayoutIn(config), layoutDocument(Layout(
      imgui: "[Window][Files]\n", windows: seeded)))
    let want = "3 seismic files, 0 shown: name \"shot-a\", controller 4711"
    var
      since = getMonoTime()
      failed = "the listing did not settle"
    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.keepInMainWindow
      if overdue(f.index, 3000, since):
        f.stop()
        return
      if f.core.fileList.scanning or f.core.fileList.entries.len != shots.len: return
      if f.core.windows.files.filter != "shot-a":
        failed = "the saved filter was not restored"
      elif f.core.windows.files.controller != some(4711'i64):
        failed = "the saved controller was not restored"
      else:
        let names = f.markNames("files.footer.text ")
        if names.len == 0: failed = "the footer text was not marked"
        elif names[0] != "files.footer.text " & want:
          failed = "the footer said " & names[0]
        elif "choose" in names[0] or "only " in names[0]:
          failed = "the footer still explains what to do"
        else: failed = ""
      f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config),
      openPaths: @[shots[0]], windowSize: (1500, 900), indexCacheDir: some(cache),
      theme: forceDark, userThemeDir: some(themes), onFrame: onFrame))
    doAssert code == 0 and failed.len == 0, failed & " (exit code " & $code & ")"

proc main*() =
  let tmp = getTempDir() / ("viewseg_tfilesdrop_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)
  sentenceBlocks()
  hidingBlocks()
  coreBlocks(tmp)
  windowBlocks(tmp)
  seismicOnly()
  footerNamesBoth()
  removeDir(tmp)
  echo "tfilesdrop: the controller and vibrator choices are kept in the layout"

when isMainModule: main()
