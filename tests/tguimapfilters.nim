## The map's filters in the running frontend, headless, with real clicks:
## `mapSps`'s S, R and X files and the SEG-D shot of source 1003 of line 1
## with every `MapDefect` planted.
##
## - In the Layers popover, under "Filters: the record shown", ticking
##   "dead in the headers", "noisy" and "missing from the template" marks
##   their points with a mark in each filter's colour (a square, a circle, a
##   triangle), and each line says its count once the record is read:
##   the receiver marked dead, the noisy one, and the two receivers the
##   template plans that the record lacks; a receiver further along the
##   dead one's line is not marked.
## - The point under the pointer says which filters mark it.
## - Select selects the filter's traces in the plot. Leaving its row out of the
##   named read lost the action despite the window drawing it.
##
## Seen to fail: with no style given for the filters' sets (so they are not
## drawn), "ringed" found no ring of the dead filter's colour at (1, 2).
##
## A step that does not happen says the filters ticked then, and where the last
## tick was clicked and where that tick is now.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves map-filters-*.png there.
## The Map option read follows the widget arguments in submission order. With the
## Colour by widget's text changed to "Wrong label", its row comparison failed.
## Seen to fail: with the empty map skipping the renderer, the Layers popover showed plain
## "Noisy" and "Killed" labels instead of "not checked".
## Always offering the low SNR checkbox failed "no minimum SNR must hide the filter toggle".
## Hiding the enabled filter after clearing its limit failed "Low SNR must remain untickable".

import std/[assertions, math, monotimes, options, os, sequtils, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import viewSEG/view/[maplayers, theme]
import utils/[fixtures, mapwords, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

proc screen(f: FrameInfo; x, y: float64): Vec2 =
  f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y))

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc tick(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.y / 2), round(r.pos.y + r.size.y / 2))

func same(a, b: Rgba): bool = a.r == b.r and a.g == b.g and a.b == b.b

proc ring(f: FrameInfo; at: Vec2; c: Rgba): int =
  ## The pixels of colour `c` between 3 and 9 pixels from `at`.
  for dy in -9 .. 9:
    for dx in -9 .. 9:
      let d = hypot(float(dx), float(dy))
      if d >= 3 and d <= 9 and same(f.readPixel(int(round(at.x)) + dx,
          int(round(at.y)) + dy), c): inc result

proc runMain() =
  withFixtures fx:
    let sps = fx.mapSps()
    let shotPath = fx.mapShotSegd(0, 2, {MapDefect.low .. MapDefect.high})
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0 # frames since the step began, at `since`
    var since = getMonoTime()
    var failed = ""
    var ink: MapInk
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        discard f.savePng(shots / name)
    proc click(f: FrameInfo; p: Vec2) =
      f.moveMouse(p)
      f.pressMouse(p, true)
      f.pressMouse(p, false)
    proc receiver(f: FrameInfo; d: tuple[line, k: int]): Vec2 =
      let (x, y) = mapRcv(d.line, d.k)
      let p = f.screen(x, y)
      vec2(round(p.x), round(p.y))
    var clicked = "" # the last tick clicked and where, said when a step does not happen
    var clickedOn = mfDead
    proc filterTick(f: MapFilter): proc (f: FrameInfo) =
      result = proc (fr: FrameInfo) =
        let p = fr.markOf("map.filter " & $f).tick
        (clicked, clickedOn) = ("clicked " & $f & " at " & $p, f)
        fr.click(p)
    proc ticked(f: MapFilter): proc (f: FrameInfo): bool =
      # (a proc of its own: a closure made in a loop would see the loop's last value)
      result = proc (fr: FrameInfo): bool = f in fr.core.settings.map.filters
    var lastTick = vec2(-1, -1)
    var heldFor = 0 # frames the tick has stayed at `lastTick`
    proc steady(f: MapFilter): proc (f: FrameInfo): bool =
      # no count running (its result adds a line above the list) and the tick where it
      # was for 3 frames: the click lands where the mark says
      result = proc (fr: FrameInfo): bool =
        let p = fr.markOf("map.filter " & $f).tick
        if p.x == lastTick.x and p.y == lastTick.y: inc heldFor
        else: (lastTick, heldFor) = (p, 0)
        fr.core.recordQc.job == NoJob and heldFor >= 3
    proc tickWhenSteady(f: MapFilter) =
      step("steady " & $f, noop, steady(f))
      step("ticked " & $f, filterTick(f), ticked(f))

    step("loaded", noop, proc (f: FrameInfo): bool =
      result = f.core.inProject and f.core.survey.layers.len == 4 and f.core.sessions.len == 1 and
        f.mapWindow.mapShown.isSet and wait > 8 and f.core.jobs.active.len == 0
      if result: ink = mapInk(f.theme, pcPaper))
    step("the Layers popover", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = wait > 3 and f.markOf("map.filter " & $mfDead).size.x > 0
      if result: f.shot("map-filters-opened.png"))
    step("low SNR explains why it is unavailable", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("map.filter low SNR unavailable").size.x > 0 and
        f.markOf("map.filter low SNR").size.x == 0, "no minimum SNR must hide the filter toggle"
      true)
    proc setSnr(f: FrameInfo) =
      f.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 3)
    proc clearSnr(f: FrameInfo) = f.apply Command(kind: ckQcLimits, qcClearSnr: true)
    step("low SNR is offered with a limit", setSnr, proc (f: FrameInfo): bool =
      f.markOf("map.filter low SNR").size.x > 0)
    tickWhenSteady(mfLowSnr)
    step("an enabled Low SNR can be unticked after clearing its limit", clearSnr,
      proc (f: FrameInfo): bool =
      let rows = f.frontend.mapOptions()
      let row = rows.mapRow("map.filter.low-snr")
      doAssert row.id.len > 0
      if row.available: return false
      doAssert row.value == "on" and "not checked" in row.label and "Minimum SNR" in row.whyNot
      doAssert f.markOf("map.filter low SNR").size.x > 0, "Low SNR must remain untickable"
      doAssertDrawnAreRows(mapDrawnWords(), rows, [row.id])
      true)
    step("Low SNR is off and unavailable", filterTick(mfLowSnr), proc (f: FrameInfo): bool =
      mfLowSnr notin f.core.settings.map.filters and
        f.markOf("map.filter low SNR unavailable").size.x > 0 and
        f.markOf("map.filter low SNR").size.x == 0)
    # (noisy last: its result puts a line of words above the list, moving every row below it)
    tickWhenSteady(mfDead)
    # (the list is longer than the popover now that the Underlays group stands in it: it scrolls)
    step("scrolled", proc (f: FrameInfo) =
      f.scrollWheel(f.markOf("map.filter " & $mfDead).centre, -8), proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("map.filter " & $mfMissing).tick.y < float32(f.windowSize[1]) - 60)
    for m in [mfMissing, mfNoisy]: tickWhenSteady(m)
    step("counted", noop, proc (f: FrameInfo): bool =
      result = f.core.recordQc.job == NoJob and f.core.recordQc.hits[mfDead].state == fsDone and
        wait > 4
      if result:
        let h = f.core.filterHits
        doAssert h[mfDead].count == 1 and h[mfNoisy].count == 1 and h[mfMissing].count == 2,
          $(h[mfDead].count, h[mfNoisy].count, h[mfMissing].count)
        doAssert filterLabel(mfDead, h[mfDead]) == "Dead in the headers  (1)"
        f.shot("map-filters-popover.png"))
    step("the drawn words are the rows' words", noop, proc (f: FrameInfo): bool =
      result = wait > 1
      if result:
        doAssertDrawnAreRows(mapDrawnWords(), f.frontend.mapOptions(),
          ["map.layers", "map.zoom.out", "map.zoom.in", "map.fit", "map.back", "map.ruler",
            "map.more", "map.colour.by", "map.group.preplot", "map.group.recorded",
            "map.group.underlays", "map.template", "map.fold.stored", "map.fold.preplot",
            "map.fold.actual", "map.fold.difference", "map.shots",
            "map.filter.dead-in-the-headers", "map.filter.dead-in-the-headers.select"]))
    step("ringed", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
      f.moveMouse(vec2(4, 4)), proc (f: FrameInfo): bool =
      result = wait > 4 and f.markOf("map.filter " & $mfDead).size.x == 0
      if result:
        for (m, d) in [(mfDead, MapDefectAt[mdDead]), (mfNoisy, MapDefectAt[mdNoisy]),
            (mfMissing, MapDefectAt[mdMissing]), (mfMissing, MapDefectAt[mdUnplaced])]:
          let c = filterInk(f.theme, m, ink.background)
          doAssert f.ring(f.receiver(d), c) >= 6, $m & " not ringed at " & $d & ": " &
            $f.ring(f.receiver(d), c)
        let c = filterInk(f.theme, mfDead, ink.background)
        doAssert f.ring(f.receiver((1, 12)), c) == 0, "a receiver along its line ringed"
        f.shot("map-filters-ringed.png"))
    step("the point under the pointer says so", proc (f: FrameInfo) =
      f.moveMouse(f.receiver(MapDefectAt[mdDead])), proc (f: FrameInfo): bool =
      result = wait > 4 and f.mapWindow.hoveredPoints.len > 0
      if result:
        doAssert "Marked: " & $mfDead in f.mapWindow.pointTexts, $f.mapWindow.pointTexts)
    step("the popover again", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = wait > 3 and f.markOf("map.filter select " & $mfDead).size.x > 0
      if result:
        let rows = f.frontend.mapOptions()
        let filter = "map.filter.dead-in-the-headers"
        let ids = rows.mapIt(it.id)
        let index = ids.find(filter)
        doAssert index >= 0 and index + 1 < ids.len and ids[index + 1] == filter & ".select",
          "Map options lost Select after the dead-trace filter"
        let action = rows[index + 1]
        doAssert action.label == "Select" and action.explain == "Select these 1 traces in the plot"
        doAssert action.available and action.change.startsWith("command \"select\"") and
          "replace" in action.change
        doAssert "map.filter.not-decodable.select" notin ids,
          "Map options offered Select with no traces")
    step("Select", proc (f: FrameInfo) =
      f.click(f.markOf("map.filter select " & $mfDead).centre), proc (f: FrameInfo): bool =
      result = f.core.selection.selected.len == 1 and wait > 2
      if result:
        for t in f.core.selection.selected:
          doAssert t in f.core.filterHits[mfDead].traces)

    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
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
        elif overdue(wait, 600, since):
          failed = steps[at].name & " did not happen (filters now " &
            $f.core.settings.map.filters
          if clicked.len > 0:
            failed.add "; " & clicked & ", its tick now at " &
              $f.markOf("map.filter " & $clickedOn).tick
          failed.add ")"
          f.stop()
    let code = run(RunOptions(openPaths: @[sps.s, sps.r, fx.mapXps, shotPath],
      windowSize: (1400, 1100), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      persist: true, configDir: some(fx.dir / "config"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

    let partial = fx.dir / "header-only.sgy"
    writeFile(partial, readFile(getCurrentDir() / "samples/land/shots.sgy")[0 ..< 10000])
    steps.setLen(0)
    at = 0
    started = false
    wait = 0
    since = getMonoTime()
    failed = ""
    step("header-only file", noop, proc (f: FrameInfo): bool =
      f.core.sessions.len == 1 and f.core.sessions[0].gathers.len == 0 and wait > 5)
    step("the empty map's Layers popover", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("map.filter " & $mfNoisy).size.x > 0)
    for m in [mfNoisy, mfKilled]:
      step("ticked " & $m, filterTick(m), ticked(m))
    step("both rows say not checked", noop, proc (f: FrameInfo): bool =
      let noisy = f.mapWindow.filterLine(mfNoisy)
      let killed = f.mapWindow.filterLine(mfKilled)
      result = noisy.endsWith("(not checked)") and killed.endsWith("(not checked)"))
    let headerCode = run(RunOptions(openPaths: @[partial], windowSize: (1400, 1100),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert headerCode == 0, "header-only run() exit code " & $headerCode
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =

  runMain()

when isMainModule:
  main()
