## The size control on the right of each row of the map's Layers list, in
## the running frontend, headless, with real clicks and keys: `mapSps`'s S
## and R files (the Preplot).
##
## - Every survey layer's row has the control, right-aligned (the rows' right
##   edges agree whatever the name's length); the highlight's row has none.
## - Ctrl+click opens it for typing: "2" Enter sets the layer's scale to 2
##   and the layer's discs are drawn twice as wide (four times the pixels).
##   The other layer is left alone.
## - A command that sets only the scale keeps the layer's tick as the command
##   gives it; 3 is drawn larger still (screenshots).
## - A right click on the control puts the scale back to 1 (the automatic
##   size): no entry is kept and the discs are as at first.
##
## The filters' marks have one such box over the filters: dragged, typed and set back,
## kept in the project (with none open nothing is posted), at most x3; at x2 the dead mark
## is 52 pixels at 100 %, of which its square's outline covers about 40 across (the outline
## and halo keep their widths), and the pointer finds it 20 pixels from its centre.
##
## Seen to fail: with `markStyle` not using the chosen size, "at x2 ... pixels across";
## with the pointer's reach not using it, "20 pixels from its centre, at x2 did not happen";
## with `postLayerBook` wanting a file of the marks too, "the drag was not kept with the
## project"; with the box going to a layer's largest size, "the box went to x..."; with
## `postLayerBook` posting with no project open, "a drag with no project posted a
## window setting". A click 25 pixels under the dead station, past the pick radius: with
## the pointer's look at the marks' nearest one left out, "a click on the mark's edge
## selects its station did not happen". A click on the mark of a station whose layers are
## hidden, a source 8 pixels from it: with the mark taking whatever is near, "picked beside
## the mark". With the pick radius four times as large, "a click outside the mark selected".
##
## Seen to fail: with `scaled` ignoring the scale, "2.0 drew 14 pixels,
## automatic 14"; with the right click not handled the step "a right click
## puts the size back" never happened.

## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves map-size-*.png there.

import std/[math, monotimes, options, os, sequtils, strutils, tables]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import viewSEG/view/maplayers
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func same(a, b: Rgba): bool = a.r == b.r and a.g == b.g and a.b == b.b

proc screen(f: FrameInfo; x, y: float64): Vec2 =
  ## Where survey point (`x`, `y`) is drawn now, framebuffer pixels.
  f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y))

proc around(f: FrameInfo; at: Vec2; c: Rgba; reach: int): int =
  ## The pixels of colour `c` within `reach` pixels of `at`.
  for dy in -reach .. reach:
    for dx in -reach .. reach:
      if same(f.readPixel(int(floor(at.x)) + dx, int(floor(at.y)) + dy), c): inc result

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc runMain() =
  withFixtures fx:
    let sps = fx.mapSps()
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0 # frames since the step began
    var since = getMonoTime()
    var failed = ""
    var ink: MapInk
    var first = 0 # the source pixels at the automatic size
    var phase, phaseAt = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc shot(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        discard f.savePng(shots / name)
    proc click(f: FrameInfo; p: Vec2; button = 1) =
      f.moveMouse(p)
      f.pressMouse(p, true, button)
      f.pressMouse(p, false, button)
    let (px, py) = mapSrc(1, 6)
    proc preplot(f: FrameInfo): int = f.around(f.screen(px, py), ink.roles[prSource], 14)
    proc sourceKey(f: FrameInfo): MapLayerKey =
      for l in mapLayers(f.core, ink):
        if l.key.kind == mlSurveyFile and l.role == prSource: return l.key
    proc scaleOf(f: FrameInfo; role: PointRole): float32 =
      for l in mapLayers(f.core, ink):
        if l.key.kind == mlSurveyFile and l.role == role: return l.scale
    proc setScale(f: FrameInfo; scale: float32) =
      f.apply Command(kind: ckMapLayer, mapLayer: f.sourceKey, shown: true, mapScale: scale)
    proc closePopover(f: FrameInfo) =
      f.moveMouse(vec2(4, 4)) # off the map: no hover information over its points
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    proc closed(f: FrameInfo): bool = wait > 4 and f.markOf("map.group preplot").size.x == 0

    step("loaded", noop, proc (f: FrameInfo): bool =
      result = f.core.survey.layers.len == 2 and f.mapWindow.mapImagesDrawn > 0 and
        f.mapWindow.mapShown.isSet and wait > 8
      if result:
        ink = mapInk(f.theme, pcPaper)
        first = f.preplot
        doAssert first > 0, "no Preplot source drawn"
        doAssert f.core.map.scales.len == 0)

    step("the Layers popover has a size control on each row", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      result = wait > 3 and f.markOf("map.group preplot").size.x > 0
      if result:
        let s = f.markOf("map.layer size map.s sources")
        let r = f.markOf("map.layer size map.r receivers")
        doAssert s.size.x > 0 and r.size.x > 0, "a row has no size control"
        doAssert abs((s.pos.x + s.size.x) - (r.pos.x + r.size.x)) < 2, "not right-aligned"
        doAssert s.pos.x > f.markOf("map.layer map.s sources").pos.x + 30, "not at the right"
        doAssert f.markOf("map.layer size highlight").size.x == 0, "the highlight has one"
        f.shot("map-size-popover.png"))

    step("typed 2 into the sources' control", noop, proc (f: FrameInfo): bool =
      let r = f.markOf("map.layer size map.s sources")
      case phase
      of 0:
        f.pressKey(skCtrl, true, {smCtrl})
        f.click(r.centre)
        f.pressKey(skCtrl, false)
        (phase, phaseAt) = (1, wait)
      of 1:
        if f.typing:
          f.typeText("2")
          (phase, phaseAt) = (2, wait)
        elif wait - phaseAt > 40: phase = 0 # the click was not taken: again
      of 2:
        if wait - phaseAt >= 2:
          f.pressKey(skEnter, true)
          f.pressKey(skEnter, false)
          phase = 3
      else:
        result = f.scaleOf(prSource) == 2
        if result:
          doAssert f.scaleOf(prReceiver) == 1, "the other layer changed"
          doAssert f.core.map.scales.len == 1
          phase = 0)

    step("the discs are twice as wide", closePopover, proc (f: FrameInfo): bool =
      result = f.closed
      if result:
        let now = f.preplot
        doAssert now >= 3 * first, "2.0 drew " & $now & " pixels, automatic " & $first)

    step("3 on the sources, tick kept", proc (f: FrameInfo) =
      f.setScale(3), proc (f: FrameInfo): bool =
      result = f.scaleOf(prSource) == 3 and wait > 6
      if result:
        doAssert f.preplot >= 6 * first, "3.0 drew " & $f.preplot & " pixels"
        f.shot("map-size-x3.png"))

    step("a scale out of range is not taken", proc (f: FrameInfo) =
      f.setScale(9), proc (f: FrameInfo): bool =
      result = wait > 3
      if result: doAssert f.scaleOf(prSource) == 3)

    step("the popover again", proc (f: FrameInfo) =
      f.click(f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
      wait > 3 and f.markOf("map.layer size map.s sources").size.x > 0)

    step("a right click puts the size back", noop, proc (f: FrameInfo): bool =
      if phase == 0:
        f.click(f.markOf("map.layer size map.s sources").centre, 3)
        phase = 1
      else:
        result = f.scaleOf(prSource) == 1
        if result: doAssert f.core.map.scales.len == 0)

    step("the discs are as at first", closePopover, proc (f: FrameInfo): bool =
      result = f.closed
      if result:
        doAssert f.preplot == first, $f.preplot & " pixels, first " & $first
        f.shot("map-size-x1.png"))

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
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[sps.s, sps.r],
      windowSize: (1400, 900), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc across(f: FrameInfo; at: Vec2; c: Rgba): int =
  ## How far apart, in pixels, the leftmost and rightmost pixels of colour `c` round
  ## `at` are: a mark's width.
  var (lo, hi) = (int.high, int.low)
  for dy in -40 .. 40:
    for dx in -40 .. 40:
      if same(f.readPixel(int(round(at.x)) + dx, int(round(at.y)) + dy), c):
        (lo, hi) = (min(lo, dx), max(hi, dx))
  if hi >= lo: hi - lo + 1 else: 0

const NoisyAt = (1, 5)
  ## The noisy receiver (line, point along it): 12.5 m east of source (0, 4).

proc runMarks() =
  ## The filters' marks, sized by the box over the filters.
  withFixtures fx:
    let sps = fx.mapSps()
    let shot = fx.mapShotSegd(0, 2, {mdDead}, loud = [NoisyAt])
    let field = fx.dir / "marks-field"
    createDir(field)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var ink: MapInk
    var plain = 0 # the dead mark's width at the automatic size
    var phase = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc click(f: FrameInfo; p: Vec2; button = 1) =
      f.moveMouse(p)
      f.pressMouse(p, true, button)
      f.pressMouse(p, false, button)
    proc escape(f: FrameInfo) =
      f.moveMouse(vec2(4, 4))
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    proc station(f: FrameInfo): Vec2 =
      let (x, y) = mapRcv(MapDefectAt[mdDead].line, MapDefectAt[mdDead].k)
      let p = f.screen(x, y)
      vec2(round(p.x), round(p.y))
    proc stationPoints(f: FrameInfo): seq[PointRef] =
      let (x, y) = mapRcv(MapDefectAt[mdDead].line, MapDefectAt[mdDead].k)
      f.core.pointsAt(mapPoint(x, y), 1.0)
    proc beside(f: FrameInfo): Vec2 =
      ## 20 pixels right of the dead station's centre.
      let p = f.station
      vec2(p.x + 20, p.y)
    proc below(f: FrameInfo): Vec2 =
      ## 25 pixels under it, off its line: farther than the pick radius from every station.
      let p = f.station
      vec2(p.x, p.y + 25)
    proc onNoisy(f: FrameInfo): Vec2 =
      let (x, y) = mapRcv(NoisyAt[0], NoisyAt[1])
      let p = f.screen(x, y)
      vec2(round(p.x), round(p.y))
    proc besideNoisy(f: FrameInfo): Vec2 =
      ## On the noisy station's mark at x3, farther than the pick radius from every
      ## receiver (those of its line are 15 pixels apart) and from the sources.
      let p = f.onNoisy
      vec2(p.x + 15, p.y + 24)
    proc scaleSources(f: FrameInfo; scale: float32) =
      for l in f.core.survey.layers:
        if l.points[prSource].len > 0:
          f.apply Command(kind: ckMapLayer, mapLayer: l.keyOf(prSource), shown: true,
            mapScale: scale)
    proc showReceivers(f: FrameInfo; shown: bool) =
      for l in f.core.survey.layers:
        if l.points[prReceiver].len > 0:
          f.apply Command(kind: ckMapLayer, mapLayer: l.keyOf(prReceiver), shown: shown)
    proc markWidth(f: FrameInfo): int =
      f.across(f.station, filterInk(f.theme, mfDead, ink.background))
    proc saysDead(f: FrameInfo): bool =
      for t in f.mapWindow.pointTexts:
        if t.startsWith("Marked here: ") and "dead" in t: return true
    proc size(f: FrameInfo): float32 = f.core.map.scaleOf(MarksKey)
    proc kept(f: FrameInfo): float32 =
      result = 1
      for e in f.core.windows.mapLayers:
        if e.kind == mbkMarks: result = e.scaleOf
    proc openBox(f: FrameInfo) = f.click(f.markOf("map.layers").centre)
    proc boxShown(f: FrameInfo): bool =
      wait > 3 and f.markOf("map.layer size marks").size.x > 0
    proc snap(f: FrameInfo; name: string) =
      if shots.len > 0:
        createDir(shots)
        discard f.savePng(shots / name)

    step("a project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckNewProject, projectPath: fx.dir / "MarksJob",
        dataFolders: @[field])), proc (f: FrameInfo): bool =
      f.core.inProject and f.core.jobs.active.len == 0)
    step("the survey and the shot", proc (f: FrameInfo) =
      f.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
      f.apply(Command(kind: ckOpen, paths: @[shot])), proc (f: FrameInfo): bool =
      result = f.core.survey.layers.len == 4 and f.core.sessions.len == 1 and
        f.mapWindow.mapShown.isSet and wait > 8 and f.core.jobs.active.len == 0
      if result: ink = mapInk(f.theme, pcPaper))
    step("the dead filter", proc (f: FrameInfo) =
      var s = f.core.settings
      s.map.filters = {mfDead}
      f.apply(Command(kind: ckSettings, settings: s)), proc (f: FrameInfo): bool =
      result = f.core.recordQc.job == NoJob and f.core.filterHits[mfDead].count == 1 and wait > 8
      if result:
        plain = f.markWidth
        doAssert plain in 17 .. 19, "the mark is " & $plain & " pixels across"
        f.snap("marks-x1.png"))
    step("20 pixels from its centre, at x1", proc (f: FrameInfo) =
      f.moveMouse(f.beside), proc (f: FrameInfo): bool =
      result = wait > 6
      if result: doAssert not f.saysDead, "found outside a 26 pixel mark")
    # (the first click in the window only brings it forward: clicked until one selects)
    step("a click on the station selects it", noop, proc (f: FrameInfo): bool =
      result = f.core.selection.points.len > 0
      if not result and wait mod 10 == 3: f.click(f.station))
    step("the selection cleared", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelectPoints, pointMode: smReplace)),
      proc (f: FrameInfo): bool =
      wait > 10 and f.core.selection.points.len == 0)
    step("a click under it, at x1", proc (f: FrameInfo) =
      f.click(f.below), proc (f: FrameInfo): bool =
      result = wait > 6
      if result:
        doAssert f.core.selection.points.len == 0, "a click outside the mark selected")
    step("at x3", proc (f: FrameInfo) =
      f.apply(Command(kind: ckMapLayer, mapLayer: MarksKey, shown: true, mapScale: 3)),
      proc (f: FrameInfo): bool =
      wait > 8)
    step("a click on the mark's edge selects its station", proc (f: FrameInfo) =
      f.click(f.below), proc (f: FrameInfo): bool =
      result = wait > 6 and f.core.selection.points.len > 0
      if result:
        doAssert toSeq(f.core.selection.points) == f.stationPoints,
          "selected " & $toSeq(f.core.selection.points))
    step("a right click there gives the menu that station", proc (f: FrameInfo) =
      f.escape()
      f.apply(Command(kind: ckSelectPoints, pointMode: smReplace))
      f.click(f.below, 3), proc (f: FrameInfo): bool =
      result = wait > 6 and f.mapWindow.mapMenuTitle.len > 0
      if result:
        doAssert f.mapWindow.mapMenuTitle == f.core.pointInfo(f.stationPoints[0],
          f.core.unitsOf).title, "the menu is of " & f.mapWindow.mapMenuTitle)
    step("the noisy filter, the receivers hidden", proc (f: FrameInfo) =
      f.escape()
      f.apply(Command(kind: ckSelectPoints, pointMode: smReplace))
      f.showReceivers(false)
      f.scaleSources(4) # (the pick radius grows with them)
      var s = f.core.settings
      s.map.filters = {mfNoisy}
      f.apply(Command(kind: ckSettings, settings: s)), proc (f: FrameInfo): bool =
      f.core.recordQc.job == NoJob and f.core.filterHits[mfNoisy].count == 1 and wait > 8)
    step("a source is within the pick radius of the mark's centre", proc (f: FrameInfo) =
      f.moveMouse(f.onNoisy), proc (f: FrameInfo): bool =
      wait > 4 and "Source, line 1, point 1005" in f.mapWindow.pointTexts)
    step("a click on its mark picks no neighbour", proc (f: FrameInfo) =
      f.click(f.besideNoisy), proc (f: FrameInfo): bool =
      result = wait > 6
      if result:
        f.snap("marks-hidden.png")
        doAssert f.core.selection.points.len == 0,
          "picked beside the mark: " & $toSeq(f.core.selection.points)
        doAssert f.mapWindow.pointTexts == @["Marks here", "Marked here: 1 noisy"],
          "the hover says " & $f.mapWindow.pointTexts)
    step("the receivers shown, the click selects its station", proc (f: FrameInfo) =
      f.showReceivers(true)
      f.click(f.besideNoisy), proc (f: FrameInfo): bool =
      result = wait > 6 and f.core.selection.points.len > 0
      if result:
        let (x, y) = mapRcv(NoisyAt[0], NoisyAt[1])
        doAssert toSeq(f.core.selection.points) == f.core.pointsAt(mapPoint(x, y), 1.0),
          "selected " & $toSeq(f.core.selection.points))
    step("back to x1", proc (f: FrameInfo) =
      f.escape()
      f.scaleSources(1)
      var s = f.core.settings
      s.map.filters = {mfDead}
      f.apply(Command(kind: ckSettings, settings: s))
      f.apply(Command(kind: ckMapLayer, mapLayer: MarksKey, shown: true, mapScale: 1)),
      proc (f: FrameInfo): bool =
      wait > 8 and f.size == 1)
    step("the box over the filters", openBox, proc (f: FrameInfo): bool =
      result = f.boxShown
      if result:
        doAssert f.markOf("map.layer size marks").pos.y < f.markOf("map.filter " & $mfDead).pos.y
        f.snap("marks-box.png"))
    step("dragged larger", noop, proc (f: FrameInfo): bool =
      let p = f.markOf("map.layer size marks").centre
      case phase
      of 0:
        f.moveMouse(p)
        f.pressMouse(p, true)
        phase = 1
      of 1:
        f.moveMouse(vec2(p.x + 50, p.y))
        phase = 2
      of 2:
        f.pressMouse(vec2(p.x + 50, p.y), false)
        phase = 3
      else:
        result = wait > 6 and f.size > 1
        if result:
          doAssert f.kept == f.size, "the drag was not kept with the project"
          phase = 0)
    step("typed 3.1", noop, proc (f: FrameInfo): bool =
      case phase
      of 0:
        f.pressKey(skCtrl, true, {smCtrl})
        f.click(f.markOf("map.layer size marks").centre)
        f.pressKey(skCtrl, false)
        phase = 1
      of 1:
        if f.typing:
          f.typeText("3.1")
          phase = 2
      of 2:
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false)
        phase = 3
      else:
        result = wait > 8 and not f.typing
        if result:
          doAssert f.size == 3 and f.kept == 3, "3.1 typed gave x" & $f.size
          phase = 0)
    step("a right click puts it back", noop, proc (f: FrameInfo): bool =
      if phase == 0:
        f.click(f.markOf("map.layer size marks").centre, 3)
        phase = 1
      else:
        result = f.size == 1 and f.kept == 1
        if result: phase = 0)
    step("typed 2", noop, proc (f: FrameInfo): bool =
      case phase
      of 0:
        f.pressKey(skCtrl, true, {smCtrl})
        f.click(f.markOf("map.layer size marks").centre)
        f.pressKey(skCtrl, false)
        phase = 1
      of 1:
        if f.typing:
          f.typeText("2")
          phase = 2
      of 2:
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false)
        phase = 3
      else:
        result = f.size == 2
        if result:
          doAssert f.kept == 2, "the typed size was not kept with the project"
          phase = 0)
    step("drawn twice as large", escape, proc (f: FrameInfo): bool =
      result = wait > 6 and f.markOf("map.layer size marks").size.x == 0
      if result:
        let now = f.markWidth
        doAssert now in 38 .. 41, "at x2 " & $now & " pixels across, at x1 " & $plain
        f.snap("marks-x2.png"))
    step("20 pixels from its centre, at x2", proc (f: FrameInfo) =
      f.moveMouse(f.beside), proc (f: FrameInfo): bool =
      wait > 4 and f.saysDead)
    step("the point menu there says it too", proc (f: FrameInfo) =
      f.click(f.beside, 3), proc (f: FrameInfo): bool =
      wait > 6 and f.markOf("map.explain").size.x > 0 and f.saysDead)
    step("half size", proc (f: FrameInfo) =
      f.escape()
      f.apply(Command(kind: ckMapLayer, mapLayer: MarksKey, shown: true, mapScale: 0.5)),
      proc (f: FrameInfo): bool =
      result = wait > 8
      if result:
        doAssert f.markWidth in 6 .. 9, "at x0.5 " & $f.markWidth & " pixels across"
        f.snap("marks-x05.png"))
    step("the project closed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseProject)), proc (f: FrameInfo): bool =
      not f.core.inProject and f.core.jobs.active.len == 0)
    step("a survey with no project", proc (f: FrameInfo) =
      f.apply(Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])), proc (f: FrameInfo): bool =
      f.core.survey.layers.len == 2 and f.mapWindow.mapShown.isSet and wait > 8 and
        f.core.jobs.active.len == 0)
    step("the box, with no project", openBox, boxShown)
    step("dragged past its largest, with no project", noop, proc (f: FrameInfo): bool =
      let p = f.markOf("map.layer size marks").centre
      case phase
      of 0:
        f.moveMouse(p)
        f.pressMouse(p, true)
        phase = 1
      of 1:
        f.moveMouse(vec2(p.x + 200, p.y))
        phase = 2
      of 2:
        f.pressMouse(vec2(p.x + 200, p.y), false)
        phase = 3
      else:
        result = wait > 8
        if result:
          doAssert f.size == 3, "the box went to x" & $f.size & ", not to the marks' x3"
          doAssert f.core.windows.mapLayers.len == 0,
            "a drag with no project posted a window setting"
          phase = 0)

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
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(windowSize: (1400, 1100), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  runMain()
  runMarks()

when isMainModule:
  main()
