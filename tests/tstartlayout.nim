## What the start arranges, headless: the project's arrangement and nothing per user.
##
## - A settings folder holds a per-user `layout.nif` naming a window `Stale`, and the default
##   project has no layout of its own: the first frame shown and every one after it is default
##   docking, never the stale arrangement, and the project's own file, written at exit, does not
##   carry it either; the per-user file is left as it was. The panels in sight are docked,
##   inside the main window and larger than a tab, and the first frame shown already has the
##   places the later frames have.
## - That settled arrangement with the Files window floated, written into the project: the first
##   frame shown has Files floating at its saved size and every panel at the places of the later
##   frames, not default docking nor an empty dock that fills in a frame later.
## - `--reset-windows` over a project whose layout floats one panel: default docking on the first
##   frame shown, that float not used.
##
## Seen to fail: with the start reading `<config>/layout.nif` again, "the per-user arrangement
## was used"; with the window shown before a draw has applied the docking, "plot is not docked
## on the first shown frame" (the first swap is an empty dock); with the start project's
## arrangement not arranged (layoutflow's `arrange` of the start's layout turned off), "the
## saved layout's floated Files window is docked on the first shown frame".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## Set `VIEWSEG_SCREENSHOTS` to write the first shown frame of the default docking and of the
## saved layout under `.agents/evidence/holder3b2b/`.

import std/[assertions, options, os, strutils]
import viewSEG/core/[geometry, layouts, screens, state]
from viewSEG/core/project import ProjectLayoutName
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures]

const
  Stale = "[Window][Stale]\nPos=11,22\nSize=300,200\nCollapsed=0\n\n"
  ids = ["plot", "files", "records", "map", "headers", "jobs", "Messages"]
  sight = ["plot", "files", "records", "map", "headers", "Messages"]

func near(a, b: Rect): bool =
  abs(a.pos.x - b.pos.x) <= 1 and abs(a.pos.y - b.pos.y) <= 1 and
    abs(a.size.x - b.size.x) <= 1 and abs(a.size.y - b.size.y) <= 1

func rel(f: FrameInfo; id: string): Rect =
  ## `id`'s place, from the main window's top-left corner.
  let w = f.windowPlace(id).rect
  let m = f.mainWindowRect
  Rect(pos: vec2(w.pos.x - m.pos.x, w.pos.y - m.pos.y), size: w.size)

proc shot(f: FrameInfo; name: string) =
  if not existsEnv("VIEWSEG_SCREENSHOTS") or f.index != 0: return
  let dir = currentSourcePath().parentDir.parentDir / ".agents" / "evidence" / "holder3b2b"
  createDir(dir)
  doAssert f.savePng(dir / name), "the screenshot was not written: " & name

proc docked(f: FrameInfo; what: string; floating = "") =
  ## The panels a start shows are docked, in the main window, and those in sight have a size;
  ## but `floating`, which is only shown.
  for id in ids:
    let w = f.windowPlace(id)
    doAssert w.shown, id & " is not shown " & what
    if id != floating:
      doAssert w.docked and not w.apart, id & " is not docked " & what & ": " & $w
      doAssert w.rect.inside(f.mainWindowRect), id & " is outside the main window " & what
  for id in sight:
    let w = f.windowPlace(id)
    doAssert w.inSight, id & " is not in sight " & what
    doAssert w.rect.size.x > 40 and w.rect.size.y > 40, id & " has no size " & what & ": " & $w.rect

proc places(f: FrameInfo): seq[Rect] =
  for id in ids: result.add f.rel(id)

proc main*() =
  ## Three starts: default docking (a stale per-user file ignored), a saved project layout,
  ## and `--reset-windows` over a layout that floats one panel. Each checks the first frame shown.

  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    let old = config / "layout.nif" # an older version's per-user file
    writeFile(old, layoutDocument(Layout(imgui: Stale)))
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    proc options(hook: FrameHook; reset = false): RunOptions =
      RunOptions(theme: forceDark, persist: true, configDir: some(config),
        logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
        userThemeDir: some(fx.dir / "no-user-themes"), assetDirs: some(@[assets]),
        windowSize: (1400, 900), resetWindows: reset, onFrame: hook)

    var
      first, later: seq[Rect]
      plain = ""
    proc grab(f: FrameInfo) =
      f.shot("default-docking.png")
      if f.index == 0:
        f.docked("on the first shown frame")
        doAssert "Stale" notin f.layoutText, "the per-user arrangement was used"
        first = f.places
      elif f.index == 5:
        f.docked("on a later frame")
        later = f.places
        plain = f.layoutText
        f.stop()

    doAssert run(options(grab)) == 0
    doAssert first.len == ids.len and later.len == ids.len, "the run ended early"
    for i, id in ids:
      doAssert first[i].near(later[i]), id & " moved after the first shown frame: " &
        $first[i] & " then " & $later[i]
    doAssert "[Docking]" in plain, "no default docking: " & plain
    var problems: seq[string] = @[]
    let kept = readLayout(readFile(defaultLayoutIn(config)), ProjectLayoutName, problems).imgui
    doAssert "Stale" notin kept, "the project kept the per-user arrangement: " & kept
    doAssert readFile(old) == layoutDocument(Layout(imgui: Stale)),
      "the older per-user file was written over"

    # The arrangement the first run settled on with the Files window floated, as the project
    # would have saved it: not default docking, so the first frame shown tells them apart.
    proc blocks(text: string): seq[string] =
      var cur = ""
      for line in text.splitLines:
        if line.startsWith("[") and cur.len > 0:
          result.add cur
          cur = ""
        if line.len > 0: cur.add line & "\n"
      if cur.len > 0: result.add cur
    var floated = ""
    for b in plain.blocks:
      if not b.startsWith("[Window][files]"): floated.add b & "\n"
    floated.add "[Window][files]\nPos=40,40\nSize=280,180\nCollapsed=0\n\n"
    writeFile(defaultLayoutIn(config), layoutDocument(Layout(imgui: floated)))
    var saved0, saved5: seq[Rect]
    proc saved(f: FrameInfo) =
      f.shot("saved-layout.png")
      if f.index == 0:
        f.docked("with the saved layout, on the first shown frame", floating = "files")
        let files = f.windowPlace("files")
        doAssert not files.docked, "the saved layout's floated Files window is docked " &
          "on the first shown frame: " & $files
        doAssert abs(files.rect.size.x - 280) <= 1 and abs(files.rect.size.y - 180) <= 1,
          "the floated Files window is not at its saved size on the first shown frame: " &
          $files.rect
        doAssert "Stale" notin f.layoutText, "the per-user one was used"
        saved0 = f.places
      elif f.index == 5:
        saved5 = f.places
        f.stop()
    doAssert run(options(saved)) == 0
    doAssert saved0.len == ids.len and saved5.len == ids.len, "the saved run ended early"
    for i, id in ids:
      doAssert saved0[i].near(saved5[i]), id &
        " is not in place on the first shown frame of the saved layout: " &
        $saved0[i] & " then " & $saved5[i]

    # --reset-windows over that floated panel: not where the first frame puts it.
    var reset = false
    proc overReset(f: FrameInfo) =
      if f.index == 0:
        f.docked("after --reset-windows, on the first shown frame")
        let files = f.windowPlace("files")
        doAssert files.docked and not files.apart, "the floated Files window was used"
        doAssert files.rect.size.x > 40 and files.rect.size.y > 40
        reset = true
        f.stop()
    doAssert run(options(overReset, reset = true)) == 0
    doAssert reset, "the reset run ended before the first frame"
    echo "tstartlayout: ok"

when isMainModule:
  main()
