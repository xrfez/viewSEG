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
## Seen to fail: with `scaled` ignoring the scale, "2.0 drew 14 pixels,
## automatic 14"; with the right click not handled the step "a right click
## puts the size back" never happened.

## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves map-size-*.png there.

import std/[math, monotimes, options, os, tables]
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

proc main*() =
  runMain()

when isMainModule:
  main()
