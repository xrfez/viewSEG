## The Output window's write choices reach the window book from a click: the Keep folders
## tick and the SEG-D choice, headless, in the running frontend. The Processing tick is a
## click too and does not.
##
## Seen to fail: with the tick's click not posting its patch, "the Keep folders click
## reaches the book" never happened.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state, windowbook]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo): bool
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc clickWhen(f: FrameInfo; name: string): bool =
  let r = f.markOf(name)
  if r.size.x <= 0: return false
  f.click(r.centre)
  true

proc reveal(f: FrameInfo; name: string): bool =
  let r = f.markOf(name)
  let pane = f.markOf("output.pane.right")
  if r.size.x > 0 and pane.size.y > 0 and r.pos.y >= pane.pos.y + 2 and
      r.pos.y + r.size.y <= pane.pos.y + pane.size.y - 2: return true
  if pane.size.y > 0: f.scrollWheel(pane.centre, if r.pos.y > pane.pos.y: -2 else: 2)
  false

proc main*() =
  var wait = 0
  var since = getMonoTime()
  withFixtures fx:
    let field = fx.dir / "data"
    for d in [field, fx.dir / "config", fx.dir / "logs", fx.dir / "cache"]:
      createDir(d)
    copyFile(fx.surveySegy(), field / "shots.sgy")
    # a file whose name holds the longest filter the book keeps, FilterBytes characters
    let stem = repeat('q', FilterBytes)
    copyFile(fx.surveySegy(), field / (stem & ".sgy"))
    let hook = proc (kind: DialogKind; location: string): seq[string] = @[]
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo): bool; done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)

    proc browse(f: FrameInfo): bool =
      f.apply Command(kind: ckBrowse, paths: @[field], showFirst: true)
      true
    proc listed(f: FrameInfo): bool =
      not f.core.fileList.scanning and f.core.fileList.folder.len > 0
    step("the folder is listed", browse, listed)

    var opened = false
    proc openOutput(f: FrameInfo): bool =
      if opened: return true
      let it = f.markOf("menu.Output...")
      if it.size.x == 0 or f.markOf("menu.Output.disabled").size.x > 0:
        discard clickWhen(f, "menu.File")
        return false
      f.click(it.centre)
      opened = true
      true
    proc outputUp(f: FrameInfo): bool =
      if f.markOf("output.format SEG-Y.on").size.x == 0: return false
      doAssert f.core.windows.output == OutputWindow(), "the book did not start untouched"
      true
    step("Output is open, untouched", openOutput, outputUp)

    proc mirror(f: FrameInfo): bool =
      if not reveal(f, "output.mirror"): return false
      clickWhen(f, "output.mirror")
    proc mirrored(f: FrameInfo): bool = not f.core.windows.output.mirror
    step("the Keep folders click reaches the book", mirror, mirrored)

    proc segd(f: FrameInfo): bool = clickWhen(f, "output.format SEG-D")
    proc segdChosen(f: FrameInfo): bool =
      f.core.windows.output.format == okSegd and
        f.markOf("output.format SEG-D.on").size.x > 0
    step("the SEG-D click reaches the book", segd, segdChosen)

    proc processing(f: FrameInfo): bool =
      if not reveal(f, "output.processing.tick"): return false
      clickWhen(f, "output.processing.tick")
    proc processingOn(f: FrameInfo): bool =
      if f.markOf("output.processing on").size.x == 0: return false
      doAssert not f.core.windows.output.mirror and f.core.windows.output.format == okSegd
      true
    step("the Processing tick stays out of the book", processing, processingOn)

    # the book's filter is FilterBytes long: the window must use all of it, so the
    # file named with the same characters (and only it) stays listed
    proc longFilter(f: FrameInfo): bool =
      f.apply Command(kind: ckWindows, window: widOutput,
        windowPatch: WindowPatch(output: OutputPatch(filter: some(stem))))
      true
    proc longShown(f: FrameInfo): bool =
      let name = "output.file " & stem & ".sgy "
      f.core.windows.output.filter == stem and
        (f.markOf(name & "on").size.x > 0 or f.markOf(name & "off").size.x > 0) and
        f.markOf("output.file shots.sgy on").size.x == 0 and
        f.markOf("output.file shots.sgy off").size.x == 0
    step("a filter of FilterBytes bytes is used whole", longFilter, longShown)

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
        elif overdue(wait, 800, since):
          failed = steps[at].name & " did not happen"
          f.stop()
        else:
          inc wait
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
    echo "tguioutputbook: ", steps.len, " steps"

when isMainModule:
  main()
