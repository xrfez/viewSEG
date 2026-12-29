## The Slice dialog's choices reach the window book from a click, headless, in the running
## frontend with a project open: the Format and Alignment drop-downs. Opening the dialog on a
## project whose layout keeps choices shows them and does not change the window book in
## `layout.nif` (the arrangement beside it gains the dialog's place).
##
## A typed name holding a backslash shows the dialog's name problem on every platform and the
## book does not take it.
##
## Seen to fail: with the Alignment drop-down's click not posting its patch, "the Alignment
## click reaches the book" never happened; with the dialog's name check left at the
## platform's separator and `/`, "a typed name with a backslash is a problem" never happened.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, project, shotlog, state, windowbook]
import viewSEG/ui/imgui/app
import utils/[fixtures, layoutfile, waiting]

const
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  ItemName = "menu.Slice by shot log..."

type
  Step = object
    name: string
    act: proc (f: FrameInfo): bool
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc has(f: FrameInfo; name: string): bool = f.markOf(name).size.x > 0

proc main*() =
  var wait = 0
  var since = getMonoTime()
  withFixtures fx:
    for d in ["config", "logs", "cache", "field"]: createDir(fx.dir / d)
    let job = fx.dir / "Job"
    let layoutPath = job / ProjectLayoutName
    let logPath = fx.dir / "shots.csv"
    writeFile(logPath, "101," & $(BaseUs + 1_000_000'i64) & "\n102," &
      $(BaseUs + 2_000_000'i64) & "\n")
    var map = initShotLogMap()
    map.hasHeader = false
    map.roles = @[crFileNumber, crTime]
    map.dateTimePattern = EpochMicros
    let hook = proc (kind: DialogKind; location: string): seq[string] = @[]
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    # the start's project (the default) is being opened: a project made meanwhile is refused
    step("the default project is open", proc (f: FrameInfo): bool = true,
      proc (f: FrameInfo): bool = f.core.inProject)
    proc newProject(f: FrameInfo): bool =
      f.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      true
    proc projectUp(f: FrameInfo): bool =
      f.core.project.dir == job and f.core.jobs.active.len == 0
    step("a project", newProject, projectUp)
    proc addLog(f: FrameInfo): bool =
      f.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
      true
    proc logUp(f: FrameInfo): bool =
      f.core.shotTableListed and f.core.jobs.active.len == 0
    step("a log", addLog, logUp)

    # the project's layout already keeps a choice, as after an earlier session
    proc keep(f: FrameInfo): bool =
      f.apply Command(kind: ckWindows, window: widSlice,
        windowPatch: WindowPatch(slice: SlicePatch(startMs: some(-200.5), format: some(sfkSegy),
          order: some(sokStation))))
      true
    var before = ""
    proc kept(f: FrameInfo): bool =
      if not fileExists(layoutPath): return false
      before = readFile(layoutPath)
      "(slice" in before
    step("the choices are in layout.nif", keep, kept)

    proc openMenu(f: FrameInfo): bool =
      f.click(f.markOf("menu.File").centre)
      true
    step("File", openMenu, proc (f: FrameInfo): bool = f.has(ItemName))
    var clicked = false
    proc openItem(f: FrameInfo): bool =
      if not clicked and f.has(ItemName) and not f.has("cut"):
        clicked = true
        f.click(f.markOf(ItemName).centre)
      f.has("cut")
    step("the item opens the dialog", proc (f: FrameInfo): bool = true, openItem)
    proc shownKept(f: FrameInfo): bool =
      f.has("cut.format SEG-Y.on") and f.has("cut.startMs -200.5")
    step("the dialog shows the kept format and start", proc (f: FrameInfo): bool = true, shownKept)
    var frames = 0
    proc stillSame(f: FrameInfo): bool =
      inc frames
      if frames < 60: return false # the layout is saved after a pause: give it time
      doAssert withoutArrangement(readFile(layoutPath)) == withoutArrangement(before),
        "opening the dialog changed the window book"
      true
    step("opening the dialog left layout.nif as it was", proc (f: FrameInfo): bool = true,
      stillSame)

    proc openAlign(f: FrameInfo): bool =
      f.click(f.markOf("cut.align").centre)
      true
    step("the Alignment drop-down", openAlign, proc (f: FrameInfo): bool =
      f.has("cut.align Linear"))
    proc pickLinear(f: FrameInfo): bool =
      f.click(f.markOf("cut.align Linear").centre)
      true
    proc linearKept(f: FrameInfo): bool =
      doAssert f.core.windows.slice.format == sfkSegy, "the click changed another choice"
      f.core.windows.slice.align == sakLinear and f.core.keptWindows.slice.align == sakLinear
    step("the Alignment click reaches the book", pickLinear, linearKept)

    # a typed name holding a backslash (a Windows path) is a problem on every platform: the
    # dialog says so and the book keeps the name it had
    var typedAt = 0
    proc clickName(f: FrameInfo): bool =
      typedAt = 0
      doAssert not f.has("cut.nameWhy"), "the name problem showed before a name was typed"
      f.click(f.markOf("cut.name").centre)
      true
    proc backslashSeen(f: FrameInfo): bool =
      inc typedAt
      if typedAt == 4: f.typeText("D:\\shots\\gather.sgy")
      if f.has("cut.nameWhy"):
        doAssert '\\' notin f.core.windows.slice.name, "the book took a name with a backslash"
        doAssert f.has("cut.run"), "the dialog lost its Slice button"
        true
      else: false
    step("a typed name with a backslash is a problem", clickName, backslashSeen)

    var at = 0
    var started = false
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        if steps[at].act(f):
          started = true
          wait = 0
          since = getMonoTime()
      else:
        inc wait
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
          wait = 0
          since = getMonoTime()
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook, onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguislicebook: ", steps.len, " steps"

when isMainModule:
  main()
