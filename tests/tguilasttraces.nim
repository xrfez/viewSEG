## The traces selected last in the running frontend, headless, on `samples/land/shots.sgy`
## and a copy of it: in the other file the plot marks the trace the windows are on with an
## outlined marker (the mark "plot.last markers"), not the filled one of a selection, and Esc
## there, where nothing is selected at all, clears it. `HANDTEST_SHOTS=<dir>` saves
## last-<theme>-selected.png (the record the trace was selected in) and last-<theme>.png
## (the other file).
##
## Seen to fail: with the outlined markers not drawn, "no light marker in the other file";
## with Esc offered only while a trace is selected, "Esc left the light marker".
## Without the same check for remembered traces on the map, Esc there left them too.
## Without skipping the position lookup when none are kept, "an empty selection rebuilt the
## tile key".
##
## Needs a display: run under the tester, which gives each file its own.

import std/[assertions, importutils, monotimes, options, os]
import viewSEG/core/[geometry, panels, state, tiles]
import viewSEG/ui/imgui/app
import viewSEG/ui/imgui/tracepanel {.all.}
import utils/[fixtures, waiting]

const sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"

proc scene(fx: Fixtures; theme: ThemeChoice; name: string) =
  let shots = getEnv("HANDTEST_SHOTS")
  let other = fx.dir / ("other-" & name & ".sgy")
  copyFile(sample, other)
  var wait = 0
  var since = getMonoTime()
  var stage = 0
  var failed = ""
  proc onFrame(f: FrameInfo) =
    inc wait
    let k = f.core.findPanel(MainPanel)
    if k >= 0 and f.core.panels[k].laidOut and f.core.panels[k].shown.len > 0 and wait > 12:
      case stage
      of 0:
        f.apply Command(kind: ckSelect, mode: smReplace,
          traces: @[f.core.sessions[0].base + f.core.panels[k].shown[5]])
        stage = 1
        wait = 0
      of 1:
        if f.markOf("plot.selection markers").size.x <= 0: failed = "no marker over the selection"
        if f.markOf("plot.last markers").size.x > 0:
          failed = "a light marker in the record of the selection"
        if shots.len > 0:
          createDir(shots)
          discard f.savePng(shots / ("last-" & name & "-selected.png"))
        f.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
        stage = 2
        wait = 0
      of 2:
        if f.core.sessions.len != 1 or f.core.sessions[0].path != other: return
        if f.core.selection.selectedCount != 0: failed = "the file left kept its selection"
        if f.markOf("plot.last marker 1").size.x <= 0:
          failed = "no light marker in the other file"
        if f.markOf("plot.selection markers").size.x > 0:
          failed = "the other file shows a selection"
        if shots.len > 0: discard f.savePng(shots / ("last-" & name & ".png"))
        # Esc with only the outline left, over each of the two windows.
        let data = f.markOf(if name == "map": "map.data" else: "plot.data")
        if data.size.x <= 0: failed = "no area for Esc"
        let point = vec2(data.pos.x + data.size.x / 2, data.pos.y + data.size.y / 4)
        f.moveMouse(point)
        if name == "map":
          f.pressMouse(point, true)
          f.pressMouse(point, false)
        stage = 3
        wait = 0
      of 3:
        if f.core.lastTracesKept == 0: failed = "focus cleared the trace"
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)
        stage = 4
        wait = 0
      of 4:
        if f.core.lastTracesKept != 0: failed = "Esc left the traces selected last"
        elif f.markOf("plot.last markers").size.x > 0: failed = "Esc left the light marker"
        stage = 5
      else: f.stop()
      if failed.len > 0: f.stop()
    if overdue(wait, 600, since):
      failed = "nothing drawn at stage " & $stage
      f.stop()
  let code = run(RunOptions(openPaths: @[sample], windowSize: (1500, 900), theme: theme,
    userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
    persist: true, configDir: some(fx.dir / ("config-" & name)),
    logDir: some(fx.dir / "logs"), onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, name & ": " & failed
  doAssert stage == 5, name & ": stopped at stage " & $stage

proc main*() =
  ## Check the markers and Esc in both themes.
  block no_traces_remembered:
    privateAccess(TracePanelUi)
    let st = AppState()
    let key = (1, @[1'u64])
    var panel = TracePanelUi(lastKey: key, lastAt: @[3])
    doAssert panel.lastPositions([Tile(id: 2)], st, 0).len == 0, "an old marker stayed"
    doAssert panel.lastKey == key, "an empty selection rebuilt the tile key"
  doAssert fileExists(sample), sample
  withFixtures fx:
    scene(fx, forceDark, "dark")
    scene(fx, forceLight, "light")
    scene(fx, forceLight, "map")
  echo "tguilasttraces: ok"

when isMainModule: main()
