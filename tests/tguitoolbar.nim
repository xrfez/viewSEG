## The old toolbar ended with Reference archive and Jobs and failed the order check.
## Ignoring the Imported Survey button left its window closed.
## The toolbar under the menu bar in the running frontend, headless, driven
## by real clicks: its buttons are told by their marks ("tool." and the
## button's name), in the order they are drawn, so a button moved or left out
## fails here. Reopen with options opens its dialog, Undo and Redo take a
## trace edit back and make it again (they do nothing with nothing to undo),
## and Reference archive opens the archive window. With
## `VIEWSEG_SCREENSHOTS=<dir>` the window is saved in both themes
## (toolbar-dark.png, toolbar-light.png; toolbar-close.png shows the Close file button
## enabled). Close file closes the file shown and, with none shown, does nothing.
##
## Seen to fail: with the Redo button drawn before Undo, "the toolbar reads
## @[..., "Redo", "Undo", ...]"; with Undo sending nothing, "Undo did not
## take the edit back"; with Close file sending nothing, "Close file did not happen";
## with the kill sent while the file is still being checked, the edit is ignored
## once ("its edits wait") and "a trace killed did not happen"; with `selected`
## dropped on Imported Survey, "Imported Survey is dark"; with `selected` dropped
## on Reference archive, "Reference archive is dark".
## With accent ink restored on selection, the Files glyph and density symbol
## read closer to the accent than to the text colour while selected.
## Without the Compare button, the toolbar order check found no Compare entry.
## Sending the Compare action unconditionally failed with "Compare lit before opening".
## Dropping its selected state failed with "Compare is dark".
## Restoring the pulse icon on the window failed with "Compare title glyph".
## Compare toggles and keeps its glyph colour while lit, including with overflow.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, monotimes, options, os, strutils]
import viewSEG/core/[edits, geometry, state, wiggle]
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

const Buttons = ["Open file", "Open folder", "Reopen with options", "Close file", "Undo", "Redo", "FFT",
  "Spectrogram", "Envelope and instantaneous frequency", "Cross-correlation",
  "Vibrator signature", "f-k", "Node orientation", "Compare two traces",
  "Files", "Records", "Map", "Headers",
  "Spectrum", "Aux", "Messages", "Jobs", "Shot log", "Imported Survey", "Trace rules",
  "Reference archive", "Missing traces", "Trace quality", "Vibrator QC"]

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc toolLit(f: FrameInfo; mark: string): bool =
  ## Whether `mark`'s button is filled with the selection colour.
  let r = f.markOf(mark)
  doAssert r.size.x > 0, "no " & mark
  let edge = f.readPixel(int(r.pos.x + 2), int(r.centre.y))
  let roles = f.theme.roles
  let selection = roles[rlSelection]
  let fill = mix(roles[rlBar], selection, (selection.a div 2).float64 / 255)
  result = distance(edge, fill) <= 2

proc textInk(f: FrameInfo; mark: string): int =
  ## Positive when the closest pixel to text beats the closest pixel to accent.
  ## Thin antialiased glyphs need not contain any pixel of fully opaque ink.
  let r = f.markOf(mark)
  doAssert r.size.x > 0, "no " & mark
  var textDistance = 255
  var accentDistance = 255
  for y in int(r.pos.y)..<int(r.pos.y + r.size.y):
    for x in int(r.pos.x)..<int(r.pos.x + r.size.x):
      let pixel = f.readPixel(x, y)
      textDistance = min(textDistance, distance(pixel, f.theme.roles[rlText]))
      accentDistance = min(accentDistance, distance(pixel, f.theme.roles[rlAccent]))
  result = accentDistance - textDistance

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc run(fx: Fixtures; choice: ThemeChoice; file: string) =
  let path = fx.surveySegy()
  let config = fx.dir / ("config-" & file)
  createDir(config)
  let opts = RunOptions(openPaths: @[path], windowSize: (1400, 900),
    theme: choice, persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
    indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
    assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  var steps: seq[Step]
  var wait = 0
  var got: seq[string]
  var filesOn, filesOff, densityOn: int
  const compare = "tool.Compare two traces"
  var since = getMonoTime()
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc noop(f: FrameInfo) = discard
  proc edits(f: FrameInfo): FileEdits = f.core.editsOf(f.core.findPanel(MainPanel))
  proc editsReady(f: FrameInfo): bool =
    let i = f.core.shownFile(f.core.findPanel(MainPanel))
    result = i >= 0 and not f.core.editsChecking(f.core.sessions[i].path)
  proc buttons(f: FrameInfo): seq[string] =
    for n in f.markNames("tool."):
      let name = n["tool.".len .. ^1]
      if not name.startsWith("project"): result.add name

  step("the buttons", noop, proc (f: FrameInfo): bool =
    got = f.buttons
    result = f.core.panels[f.core.findPanel(MainPanel)].laidOut and f.core.sessions.len == 1 and
      got.len > 0
    if result:
      doAssert got == @Buttons, "the toolbar reads " & $got
      doAssert f.markNames("count.Jobs.").len == 1, "missing Jobs count"
      if shots.len > 0:
        doAssert f.savePng(shots / file), "cannot save " & file
        if file == "toolbar-dark.png": doAssert f.savePng(shots / "toolbar-close.png"))
  step("open Compare", proc (f: FrameInfo) =
    doAssert not toolLit(f, compare), "Compare lit before opening"
    doAssert f.textInk(compare) > 0, "Compare glyph uses a different colour when off"
    f.click(f.markOf(compare).centre), proc (f: FrameInfo): bool =
    f.markOf("compare").size.x > 0)
  step("Compare is selected", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert toolLit(f, compare), "Compare is dark"
    doAssert f.textInk(compare) > 0, "Compare glyph uses a different colour when on"
    doAssert f.windowName("compare") == "\u{EAE1}  Compare two traces###compare",
      "Compare title glyph"
    if shots.len > 0:
      let name = file.replace("toolbar-", "compare-")
      doAssert f.savePng(shots / name), "cannot save " & name
    result = true)
  step("close Compare", proc (f: FrameInfo) =
    f.click(f.markOf(compare).centre), proc (f: FrameInfo): bool =
    not f.core.compareOpen and f.markOf("compare").size.x == 0)
  step("Compare is dark again", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert not toolLit(f, compare), "Compare stayed lit"
    result = true)
  step("close Files", proc (f: FrameInfo) =
    const files = "tool.Files"
    filesOn = f.textInk(files)
    f.click(f.markOf(files).centre), proc (f: FrameInfo): bool =
    result = not f.windowPlace("files").shown)
  step("select density", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    filesOff = f.textInk("tool.Files")
    f.click(f.markOf("plot.Greyscale density").centre)
    result = true)
  step("density selected", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    result = f.core.panels[f.core.findPanel(MainPanel)].layers[0].display.mode == dmDensity
    if result:
      densityOn = f.textInk("plot.Greyscale density")
      f.click(f.markOf("plot.Wiggle").centre))
  step("selection keeps the foreground", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    result = f.core.panels[f.core.findPanel(MainPanel)].layers[0].display.mode == dmWiggle
    if result:
      let densityOff = f.textInk("plot.Greyscale density")
      doAssert filesOn > 0 and filesOff > 0 and densityOn > 0 and densityOff > 0,
        "text ink score, on/off: Files " & $filesOn & "/" & $filesOff &
        ", density " & $densityOn & "/" & $densityOff
      f.click(f.markOf("tool.Files").centre))
  step("Undo with nothing to undo", proc (f: FrameInfo) =
    doAssert f.edits.undoText.len == 0 and f.edits.redoText.len == 0
    f.click(f.markOf("tool.Undo").centre), proc (f: FrameInfo): bool =
    f.edits.undoText.len == 0 and f.edits.redoText.len == 0)
  step("the file checked", noop, editsReady)
  step("a trace killed", proc (f: FrameInfo) =
    doAssert f.editsReady, "killed a trace while its edits wait"
    f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[0], on: true)),
    proc (f: FrameInfo): bool = f.edits.undoText.len > 0 and wait > 4)
  step("Undo", proc (f: FrameInfo) = f.click(f.markOf("tool.Undo").centre),
    proc (f: FrameInfo): bool =
    doAssert f.edits.undoText.len == 0 or wait < 100, "Undo did not take the edit back"
    f.edits.undoText.len == 0 and f.edits.redoText.len > 0)
  step("Redo", proc (f: FrameInfo) = f.click(f.markOf("tool.Redo").centre),
    proc (f: FrameInfo): bool = f.edits.undoText.len > 0 and f.edits.redoText.len == 0)
  step("Reopen with options", proc (f: FrameInfo) =
    f.click(f.markOf("tool.Reopen with options").centre), proc (f: FrameInfo): bool =
    f.markOf("reopen").size.x > 0)
  step("Reopen closed", proc (f: FrameInfo) = f.pressKey(skEscape, true),
    proc (f: FrameInfo): bool =
    f.pressKey(skEscape, false)
    f.markOf("reopen").size.x == 0)
  step("Imported Survey is dark", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert not toolLit(f, "tool.Imported Survey"), "Imported Survey stayed lit"
    result = true)
  step("Imported Survey", proc (f: FrameInfo) =
    f.click(f.markOf("tool.Imported Survey").centre), proc (f: FrameInfo): bool =
    result = wait > 5
    if result: doAssert f.markOf("join").size.x > 0, "Imported Survey did not open")
  step("Imported Survey is selected", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert toolLit(f, "tool.Imported Survey"), "Imported Survey is dark"
    result = true)
  step("close Imported Survey", proc (f: FrameInfo) =
    f.click(f.markOf("tool.Imported Survey").centre), proc (f: FrameInfo): bool =
    result = wait > 5
    if result: doAssert f.markOf("join").size.x == 0, "Imported Survey stayed open")
  step("Imported Survey is dark again", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert not toolLit(f, "tool.Imported Survey"), "Imported Survey stayed lit"
    result = true)
  step("Reference archive", proc (f: FrameInfo) =
    f.click(f.markOf("tool.Reference archive").centre), proc (f: FrameInfo): bool =
    f.markOf("references").size.x > 0)
  step("Reference archive is selected", proc (f: FrameInfo) =
    f.moveMouse(f.markOf("statusbar").centre), proc (f: FrameInfo): bool =
    doAssert toolLit(f, "tool.Reference archive"), "Reference archive is dark"
    result = true)
  step("Close file", proc (f: FrameInfo) =
    doAssert f.core.sessions.len == 1
    f.click(f.markOf("tool.Close file").centre), proc (f: FrameInfo): bool =
    f.core.sessions.len == 0)
  step("Close file with none open", proc (f: FrameInfo) =
    f.click(f.markOf("tool.Close file").centre), proc (f: FrameInfo): bool =
    f.core.sessions.len == 0)
  step("narrow toolbar", proc (f: FrameInfo) = f.resizeWindow(780, 600),
    proc (f: FrameInfo): bool = f.markOf("tool.More windows").size.x > 0)
  step("open Compare from the narrow toolbar", proc (f: FrameInfo) =
    f.click(f.markOf(compare).centre), proc (f: FrameInfo): bool =
    f.markOf("compare").size.x > 0)

  var at = 0
  var started = false
  var failed = ""
  proc onFrame(f: FrameInfo) =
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
      elif overdue(wait, 300, since):
        failed = steps[at].name & " did not happen; the toolbar reads " & $got
        f.stop()
  var o = opts
  o.onFrame = onFrame
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  withFixtures fx:
    run(fx, forceDark, "toolbar-dark.png")
    run(fx, forceLight, "toolbar-light.png")

when isMainModule:
  main()
