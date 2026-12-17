## What the start arranges, headless: the project's arrangement and nothing per user.
##
## - A settings folder holds a per-user `layout.nif` naming a window `Stale`, and the default
##   project has no layout of its own: the first frame drawn and every one after it is default
##   docking, never the stale arrangement, and the project's own file, written at exit, does not
##   carry it either.
## - A project with a layout naming a window `Marked`: the first frame drawn, not a later
##   one, already has that arrangement (the start shows the window after arranging it).
## - `--reset-windows` over the same project: default docking, the project's `Marked` not used.
##
## Seen to fail: with the start reading `<config>/layout.nif` again, "the per-user arrangement
## was used" (the stale one in the first frame); with the arrangement made only after the first
## frame's swap (the `followLayouts` before `SDL_ShowWindow` removed), "the project's arrangement
## is not in the first frame drawn".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[assertions, options, os, strutils]
import viewSEG/core/[layouts, state]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures]

const Stale = "[Window][Stale]\nPos=11,22\nSize=300,200\nCollapsed=0\n\n"
const Marked = "[Window][Marked]\nPos=33,44\nSize=310,210\nCollapsed=0\n\n"

proc main*() =

  withFixtures fx:
    let config = fx.dir / "config"
    discard makeDefaultProject(config)
    writeFile(config / LayoutFileName, layoutDocument(Layout(imgui: Stale)))
    let assets = currentSourcePath().parentDir.parentDir / "assets"
    proc options(hook: FrameHook; reset = false): RunOptions =
      RunOptions(theme: forceDark, persist: true, configDir: some(config),
        logDir: some(fx.dir / "logs"), indexCacheDir: some(fx.dir / "cache"),
        userThemeDir: some(fx.dir / "no-user-themes"), assetDirs: some(@[assets]),
        resetWindows: reset, onFrame: hook)
    var seen: seq[string] = @[] # the arrangement of frames 0 and 5
    proc grab(f: FrameInfo) =
      if f.index in [0, 5]: seen.add f.layoutText
      if f.index == 5: f.stop()

    # No layout in the project: default docking, not the per-user arrangement.
    doAssert run(options(grab)) == 0
    doAssert seen.len == 2, "the run ended early"
    for text in seen:
      doAssert "Stale" notin text, "the per-user arrangement was used: " & text
    doAssert "[Docking]" in seen[1], "no default docking: " & seen[1]
    var problems: seq[string] = @[]
    let kept = readLayout(readFile(defaultLayoutIn(config)), LayoutFileName, problems).imgui
    doAssert "Stale" notin kept, "the project kept the per-user arrangement: " & kept

    # A project with a layout: its arrangement from the first frame drawn.
    writeFile(defaultLayoutIn(config), layoutDocument(Layout(imgui: Marked)))
    seen = @[]
    doAssert run(options(grab)) == 0
    doAssert "Marked" in seen[0], "the project's arrangement is not in the first frame drawn"
    doAssert "Stale" notin seen[0] and "Stale" notin seen[1], "the per-user one was used"

    # --reset-windows: default docking, the project's arrangement left alone.
    seen = @[]
    doAssert run(options(grab, reset = true)) == 0
    doAssert "Marked" notin seen[0], "Marked was used in spite of --reset-windows"
    echo "tstartlayout: ok"

when isMainModule:
  main()
