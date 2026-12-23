## The map's "Pre-plot fold" layer in the running frontend, headless, with real
## clicks, on `samples/land` (a rotated survey: its receiver lines run along an
## azimuth, so its bins are quads):
##
## - With the S and R files alone the layer's line in the Layers popover is
##   dim: a click on it does not turn it on, and no fold is counted.
## - With the X file loaded the tick turns it on; the job runs ("computing"),
##   then the line names the highest fold.
## - The bins are drawn: at the centre of a bin of known fold the pixel has
##   the Viridis colour of that fold (so the grid is not mirrored, offset or
##   rotated the wrong way: neighbouring bins differ), and the centre of a bin
##   of no fold has the background's.
## - The legend (0 to the highest fold) is in a corner; the hover readout names
##   the bin under the pointer ("fold N (inline I, crossline X)").
## - "Actual fold" counts the shot files of the Files window's folder (one file for each
##   shot of the survey, positions in their headers): ticking it unticks the other layers,
##   the bins have the Viridis colour of the recorded fold, the legend is titled "Actual
##   fold", and the hover says "recorded N (planned M)". With one shot file taken out of the
##   folder, "Fold difference" draws the diverging colours (short bins red, as planned a light
##   grey), the legend stands clear of the scale bar, the
##   legend is titled "Fold difference (planned − recorded)", and the hover says "N short of
##   the plan"; ticking the pre-plot fold unticks it.
## - Edges typed in the popover ("0, 1000, 2000") and one class picked: the legend is titled
##   "Pre-plot fold, offsets 1000-2000 <unit>", the hover gives the bin's count in the class and
##   its fold in all; edges that do not ascend are refused and the last good ones stay; a
##   number of sectors typed and one sector picked: the legend names it and the offset class
##   is back to All. `map-fold-offset.png` and `map-fold-azimuth.png` show the popover rows.
## - Bin sizes typed in the popover are saved with the project, and a restart brings
##   the layer back with them. A negative size is refused.
##
## Leaving the along box's buffer alone after the project size changed showed a stale size.
## Seen to fail: with the bins' inline axis mirrored in the shader (`vAxis` negated),
## "the colour at the centre of the bins" found 8 of 64 bins right; with the hover
## bin looked up on the unrotated grid, "the hover names the bin" found another bin's fold.
##
## Seen to fail (the layers): with a tick leaving the other fold layers on, "Actual fold
## ticked did not happen"; with the legend left in the corner of a narrow window, "the legend
## covers the scale bar".
##
## Seen to fail (the small window, 1024x768): with the legend title not wrapped, "the legend
## leaves the map at (1024, 768)"; with the sampling not leaving out the bins under the source
## and receiver marks, "the difference's colours at (1024, 768): 25 of 64 right".
## With a fixed 150 px bar, the five-digit difference labels overprint at 100 %
## with a 30 px theme font. Removing the minimum made the standard bar narrower than 150 px.
##
## Seen to fail: with a press held 500 ms and frames of 30 ms, "a click on the dim tick"
## counted seven frames from queueing, so the click landed after the X file and turned the
## layer on; "refused entered" accepted the old edges while Enter was still queued, and the
## popover did not close.
##
## Seen to fail: with the popover opened by a click sent again every 8 frames from queueing,
## a press held 500 ms (30 ms frames: presses 6, 8, 10; 60 ms: 1, 6, 12, 17) left a second
## click queued that shut the popover again. Every click is now one observed press (`Press`),
## never sent again; checked with presses 1 to 21 held 500 ms at 30 and at 60 ms frames (the
## small-texture Fit is press 21).
##
## Seen to fail: with the layers press dropped on "the popover without X", that step failed
## ("the popover without X: release seen false, effect false"), not a later "popover closed".
##
## Seen to fail: with the Fit button's maFit request removed, both Fit presses were seen
## but left the map cropped.
##
## Seen to fail: without the offsets error row, submitting ", 5" left the gap above the
## class picker unchanged.
##
## Seen to fail: without the platform focus filter, the In metres tip and the
## wrapped fold tip each opened a window on mouse-down. Dear ImGui followed
## keyboard focus to it on release, clearing the pressed item (release seen
## true, effect false). Hiding tips while held also fails the fold check for
## a new tip window. Keeping the initial aim across a resize from 1400 to
## 1500 pixels wide missed the row altogether. At 1280 by 800 without room for
## the scrollbar, finishing the count as Fold difference was pressed moved the
## popover into its own window and lost that click even with focus filtered.
##
## The second In metres press rests on the control first. Without moving
## the window to the right edge of the test display, its tip spilled outside.
##
## With a fixed 350 ms job delay and 100 ms frames, Fold difference failed
## because the count finished before the press.
##
## Seen to fail: with zoomBeforeFit added by steps.add, so step() never named
## it, that step ran under the previous name ("the ruler turns on").
##
## With the survey import omitted, the restart had no held survey to count and
## "the setting came back" did not happen.
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.
## With a GPU limit of 4 (`maxTextureSize`) the layer is counted for it, draws, and says why
## the bins are not single. `VIEWSEG_SCREENSHOTS=<dir>` saves map-fold-*.png there.

import std/[assertions, math, monotimes, options, os, sequtils, strformat, strutils, tables]
import parseSEG
import viewSEG/core/[colourmaps, foldgrid, foldjobs, geometry, state]
import viewSEG/ui/imgui/app
from viewSEG/ui/imgui/explainmenu import TipWidth
from viewSEG/ui/imgui/siminput import frameSleepMs
import viewSEG/view/maplayers
import imguin/cimgui
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool
  # aim: moving to the target; downQueued, upQueued: that half is sent; released: seen.
  PressPhase = enum
    aim, downQueued, upQueued, released
  Press = object
    phase: PressPhase
    at: Vec2
  Typed = object
    press: Press
    sent: bool

const Land = "samples/land/land"
const MarkerReach = 6.0 ## pixels from a source or receiver mark that cover a bin's centre
const ZoomBeforeFitName = "zoom crops the map before Fit"

var wait = 0 ## frames since the step began
var since = getMonoTime() ## when the step began
var pressMiss = "" ## set when a press step misses its release or its effect
var running = "" ## the name of the step whose `done` is being asked

proc screen(f: FrameInfo; x, y: float64): Vec2 =
  f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y))

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc tick(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.y / 2), round(r.pos.y + r.size.y / 2))

proc pointerFb(): Vec2 =
  let m = igGetMousePos()
  let s = igGetIO_Nil().DisplayFramebufferScale
  let o = igGetMainViewport().Pos
  vec2((m.x - o.x) * s.x, (m.y - o.y) * s.y)

proc mouseDown(): bool = igIsMouseDown_Nil(ImGui_MouseButton_Left.cint)

proc pressDid(step: string; released, effect: bool): bool =
  ## True when the release was seen and the step's effect happened. A miss waits,
  ## then fails under `step` (release and effect both named), not at a later step.
  result = released and effect
  if not result and overdue(wait, 600, since):
    pressMiss = step & ": release seen " & $released & ", effect " & $effect

proc tipWin(): ptr ImGuiWindow =
  # The tooltip drawn this frame, or nil.
  for i in 0 .. 3:
    let w = igFindWindowByName(("##Tooltip_0" & $i).cstring)
    if w != nil and w.Active and (w.Flags and ImGui_WindowFlags_Tooltip.cint) != 0:
      return w

proc expectNewTip(step: string) =
  # onFrame runs just before the backend creates the viewport's window.
  let w = tipWin()
  doAssert w != nil and w.ViewportOwned and
    not w.Viewport.internal_ImGuiViewport.PlatformWindowCreated,
    step & " needs its own tip window on press"

proc tipLimit(): float32 =
  igGetFontSize() * TipWidth + 2 * igGetStyle().WindowPadding.x + 4

proc checkTipWidth(step: string) =
  # Even a wrapped tip can cross the main window's edge.
  let w = tipWin()
  if w != nil:
    doAssert w.Size.x <= tipLimit(), step & " tip too wide (" & $w.Size.x & ")"

proc tipShown(): bool =
  ## A tip is up, in the main window, and wrapped.
  let w = tipWin()
  w != nil and not w.ViewportOwned and w.Size.x <= tipLimit()

proc pressRelease(f: FrameInfo; live: Rect; p: var Press): bool =
  ## True once the release has been seen. Presses only when this frame's pointer
  ## is inside `live`, and releases only once that press has been seen.
  if p.phase == aim:
    if live.size.x > 0 and live.contains(pointerFb()):
      f.pressMouse(p.at, true)
      p.phase = downQueued
    elif live.size.x > 0:
      f.moveMouse(p.at)
  elif p.phase == downQueued and mouseDown():
    f.pressMouse(p.at, false)
    p.phase = upQueued
  elif p.phase == upQueued and not mouseDown():
    p.phase = released
  result = p.phase == released

proc zoomBeforeFit(): Step =
  var beforeZoom = 0.0
  result = Step(name: ZoomBeforeFitName, act: proc (f: FrameInfo) =
    beforeZoom = f.mapWindow.mapShown.perPixel
    let at = f.mapWindow.mapPlot.centre
    f.moveMouse(at)
    f.scrollWheel(at, 4), done: proc (f: FrameInfo): bool =
    doAssert running == ZoomBeforeFitName, "zoomBeforeFit is running as \"" & running & "\""
    let shown = f.mapWindow.mapShown
    shown.perPixel < beforeZoom and not shown.showsAll(f.core.map.limits))

proc fitSeen(f: FrameInfo; press: var Press): bool =
  let live = f.markOf("map.fit")
  if press.phase == aim and live.size.x > 0: press.at = live.centre
  let released = f.pressRelease(live, press)
  let fitted = f.mapWindow.mapShown.showsAll(f.core.map.limits)
  pressDid("Fit shows the whole map", released, fitted and f.mapWindow.foldBlocksDrawn > 0)

proc typeWhenFocused(f: FrameInfo; mark, text: string; t: var Typed): bool =
  ## True once `text` is queued, only after `mark` has the keyboard and the
  ## click that gave it focus has been seen.
  let live = f.markOf(mark)
  if t.press.phase == aim and live.size.x > 0: t.press.at = live.centre
  if not t.sent and f.pressRelease(live, t.press) and f.typing:
    f.typeText(text)
    t.sent = true
  result = t.sent

proc offsetPickerGap(f: FrameInfo): float64 =
  let field = f.markOf("map.fold offsets")
  let picker = f.markOf("map.fold offsets pick")
  doAssert field.size.x > 0 and picker.size.x > 0, "the offsets field and class picker are visible"
  picker.pos.y - (field.pos.y + field.size.y)

func near(a, b: Rgba; by = 6): bool =
  abs(int(a.r) - int(b.r)) <= by and abs(int(a.g) - int(b.g)) <= by and
    abs(int(a.b) - int(b.b)) <= by

func binCentre(r: FoldResult; bin: int): (float64, float64) =
  let (i, j) = (float64(bin div r.crosslines), float64(bin mod r.crosslines))
  let (s, c) = (sin(degToRad(r.azimuthDeg)), cos(degToRad(r.azimuthDeg)))
  (r.x0 + j * r.binAlong * s + i * r.binAcross * c, r.y0 + j * r.binAlong * c - i * r.binAcross * s)

proc rotated(src, dest: string; degrees: float64) =
  ## `src`, an SPS S or R file, with its coordinates turned `degrees` about the
  ## middle of `samples/land` (easting in columns 47 to 55, northing in 56 to 65):
  ## the receiver lines then run at an azimuth that is not a quarter turn.
  let (cx, cy) = (2_001_000.0, 500_000.0)
  let (s, c) = (sin(degToRad(degrees)), cos(degToRad(degrees)))
  var text = ""
  for line in readFile(src).splitLines:
    var l = line
    if l.len >= 65 and l[0] in {'S', 'R'}:
      let x = parseFloat(l[46 .. 54].strip)
      let y = parseFloat(l[55 .. 64].strip)
      let (dx, dy) = (x - cx, y - cy)
      let (nx, ny) = (cx + dx * c - dy * s, cy + dx * s + dy * c)
      l = l[0 .. 45] & &"{nx:>9.1f}" & &"{ny:>10.1f}" & l[65 .. ^1]
    text.add l & "\n"
  writeFile(dest, text)

type Spot = tuple[x, y: float64]

proc spots(path: string; role: char): Table[(int, int), Spot] =
  ## The stations of an SPS S or R file, by line and point (columns as `rotated` reads them).
  for line in lines(path):
    if line.len >= 65 and line[0] == role:
      result[(int(parseFloat(line[1 .. 10].strip)), int(parseFloat(line[11 .. 20].strip)))] =
        (parseFloat(line[46 .. 54].strip), parseFloat(line[55 .. 64].strip))

proc shotFile(path: string; shot: int; sources, receivers: Table[(int, int), Spot]) =
  ## Shot `shot` (1 to 6) of the sample: a trace for each of its 96 receivers, the stations
  ## and positions in the headers.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 2))
  var ch = 0
  for line in [1001, 1002]:
    for point in 101 .. 148:
      inc ch
      var k = initTraceKeys()
      k.record = float64(shot)
      k.channel = float64(ch)
      (k.srcLine, k.srcPoint, k.srcIndex) = (2001.0, float64(100 + shot), 1'i16)
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (float64(line), float64(point), 1'i16)
      let (s, r) = (sources[(2001, 100 + shot)], receivers[(line, point)])
      (k.srcX, k.srcY, k.rcvX, k.rcvY) = (s.x, s.y, r.x, r.y)
      (k.intervalUs, k.status) = (2000.0, tsLive)
      w.writeTrace(k, @[0'f32, 0, 0, 0])
  doAssert w.close().len == 0, "shot file was not written: " & path

func unpack(c: uint32): Rgba =
  Rgba(r: uint8(c and 255), g: uint8((c shr 8) and 255), b: uint8((c shr 16) and 255),
    a: uint8(c shr 24))

proc probe(f: FrameInfo; r: FoldResult; bins: seq[int];
    want: proc (bin: int): Rgba; marked: seq[Vec2] = @[]): tuple[tried, right: int] =
  ## How many of a sample of `bins` that are on the screen have the colour `want(bin)` at
  ## their centre. A bin within `MarkerReach` pixels of a point of `marked` (screen points
  ## where a source or receiver mark is drawn over the bins) is left out: in a small map
  ## the marks cover the bins' centres.
  let plot = f.mapWindow.mapPlot
  let stride = max(1, bins.len div 60)
  var k = 0
  while k < bins.len:
    let (x, y) = binCentre(r, bins[k])
    let p = f.screen(x, y)
    if p.x > plot.pos.x + 4 and p.x < plot.pos.x + plot.size.x - 4 and
        p.y > plot.pos.y + 4 and p.y < plot.pos.y + plot.size.y - 4 and
        not marked.anyIt(abs(it.x - p.x) < MarkerReach and abs(it.y - p.y) < MarkerReach):
      inc result.tried
      if near(f.readPixel(int(round(p.x)), int(round(p.y))), want(bins[k]), 8): inc result.right
    k += stride

proc runStages(fx: Fixtures; config: string; paths: seq[string]; list: seq[Step];
    size = (1400, 900); texture = 0) =
  let steps = list
  var at = 0
  var started = false
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if f.index == 0: f.moveMouse(vec2(4, 4))
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      (wait, since, pressMiss) = (0, getMonoTime(), "")
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif pressMiss.len > 0 or overdue(wait, 600, since):
        failed = if pressMiss.len > 0: pressMiss else: steps[at].name & " did not happen"
        f.stop()
  let code = run(RunOptions(openPaths: paths, windowSize: size, theme: forceDark,
    userThemeDir: some(fx.dir / "themes"), indexCacheDir: some(fx.dir / "cache"),
    persist: true, maxTextureSize: texture, configDir: some(config), logDir: some(fx.dir / "logs"),
        onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc main*() =
  withFixtures fx:
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    let config = fx.dir / "config"
    let themes = fx.dir / "themes"
    createDir(themes)
    writeFile(themes / "large-text.toml", "mode = \"dark\"\n[fonts]\nsize = 30\n")
    let (sFile, rFile, xFile) = (fx.dir / "land.s", fx.dir / "land.r", absolutePath(Land & ".x"))
    rotated(Land & ".s", sFile, 30)
    rotated(Land & ".r", rFile, 30)
    var ink: MapInk
    let (sources, receivers) = (spots(sFile, 'S'), spots(rFile, 'R'))
    for shot in 1 .. 6: shotFile(fx.dir / ("shot" & $shot & ".sgy"), shot, sources, receivers)

    block firstRun:
      var steps: seq[Step]
      proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
        steps.add Step(name: name, act: act, done: proc (f: FrameInfo): bool =
          running = name
          done(f))
      proc noop(f: FrameInfo) = discard
      var tap = Press()
      proc startTap(f: FrameInfo) = tap = Press()
      proc tapSeen(f: FrameInfo; mark: string; tick = false): bool =
        # Aim from the current row until two consecutive frames agree. Once down
        # is queued, keep its point through release even if the popup changes.
        let row = f.markOf(mark)
        let target = if tick: row.tick else: row.centre
        if tap.phase == aim and tap.at != target:
          tap.at = target
          f.moveMouse(target)
          return false
        result = f.pressRelease(row, tap)
      proc shot(f: FrameInfo; name: string) =
        if shots.len > 0:
          createDir(shots)
          discard f.savePng(shots / name)
      proc desktop(f: FrameInfo; name: string) =
        ## The whole display, where an open popover (a window of its own) shows.
        if shots.len > 0:
          createDir(shots)
          discard execShellCmd("scrot -o " & quoteShell(shots / name))
      var layers = Press()
      proc openLayers(f: FrameInfo) = layers = Press(at: f.markOf("map.layers").centre)
      proc popoverOpen(f: FrameInfo; mark: string): bool =
        ## One observed press on the layers button, and `mark` open; nothing is sent again.
        let released = f.pressRelease(f.markOf("map.layers"), layers)
        pressDid(running, released, f.markOf(mark).size.x > 0)
      proc closePopover(f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false)

      step("loaded", noop, proc (f: FrameInfo): bool =
        result = f.core.survey.layers.len == 2 and f.mapWindow.mapImagesDrawn > 0 and
          f.mapWindow.mapShown.isSet and f.core.jobs.active.len == 0
        if result: ink = mapInk(f.theme, pcPaper))

      step("the popover without X", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold"))
      var dim = Press()
      step("a click on the dim tick", proc (f: FrameInfo) =
        doAssert f.core.survey.foldReason == NoRelations
        dim = Press(at: f.markOf("map.fold").tick)
        f.moveMouse(dim.at), proc (f: FrameInfo): bool =
        let row = f.markOf("map.fold")
        if dim.phase == aim and row.size.x > 0: dim.at = row.tick
        if f.pressRelease(row, dim):
          doAssert not f.core.settings.map.foldLayer, "the dim tick was turned on"
          doAssert f.mapWindow.foldStatus == fmOff and f.mapWindow.foldResult.isNil
          result = true)
      step("the X file loaded", proc (f: FrameInfo) =
        f.moveMouse(vec2(4, 4))
        f.apply(Command(kind: ckLoadSurvey, paths: @[xFile])), proc (f: FrameInfo): bool =
        f.core.survey.layers.len == 3 and f.core.jobs.active.len == 0 and
          f.core.survey.foldReason == "")
      var tooltipFlags: ImGuiHoveredFlags
      step("the tick turns it on", proc (f: FrameInfo) =
        # Press the label so even the wrapped tip crosses the right edge.
        # First hover measures the tip, then mouse-down opens its window.
        tooltipFlags = igGetStyle().HoverFlagsForTooltipMouse
        igGetStyle().HoverFlagsForTooltipMouse = ImGui_HoveredFlags_DelayNone.cint
        f.startTap(),
        proc (f: FrameInfo): bool =
        checkTipWidth("the tick turns it on")
        if tap.phase == downQueued and mouseDown():
          expectNewTip("the tick turns it on")
        let released = f.tapSeen("map.fold")
        let on = f.core.settings.map.foldLayer and
          f.mapWindow.foldStatus in {fmComputing, fmReady}
        pressDid("the tick turns it on", released, on))
      step("counted", proc (f: FrameInfo) =
        igGetStyle().HoverFlagsForTooltipMouse = tooltipFlags, proc (f: FrameInfo): bool =
        result = f.mapWindow.foldStatus == fmReady and "max fold" in f.mapWindow.foldLayerLine
        if result:
          let r = f.mapWindow.foldResult
          doAssert ("max fold " & $r.maxFold) in f.mapWindow.foldLayerLine
          doAssert abs(sin(2 * degToRad(r.azimuthDeg))) > 0.5, "the grid is not turned: " &
            $r.azimuthDeg)
      step("popover closed", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      step("the popover again", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold totals"))
      step("the fold tip wraps", proc (f: FrameInfo) =
        f.moveMouse(f.markOf("map.fold").tick), proc (f: FrameInfo): bool =
        let row = f.markOf("map.fold")
        if row.size.x > 0: f.moveMouse(row.tick)
        tipShown())
      step("the template tip wraps", proc (f: FrameInfo) =
        # Longest tip of a control in mapstrip.nim (the geometry sentence is longer
        # and is not a control). Rest on it: the tip is shown, wrapped, not its own window.
        f.moveMouse(f.markOf("map.template").tick), proc (f: FrameInfo): bool =
        let row = f.markOf("map.template")
        if row.size.x > 0: f.moveMouse(row.tick)
        tipShown())
      step("the template box ticked", startTap, proc (f: FrameInfo): bool =
        checkTipWidth("the template box ticked")
        let released = f.tapSeen("map.template", true)
        pressDid("the template box ticked", released, f.core.settings.map.templateBox))
      step("the popover seen", noop, proc (f: FrameInfo): bool =
        result = wait > 6
        if result: f.shot("map-fold-popover.png"))
      step("closed again", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      step("the ruler turns on", proc (f: FrameInfo) =
        # Arriving at once: the tip opens on the press, and the click still lands.
        igGetStyle().HoverFlagsForTooltipMouse = ImGui_HoveredFlags_DelayNone.cint
        f.startTap(), proc (f: FrameInfo): bool =
        checkTipWidth("the ruler turns on")
        let released = f.tapSeen("map.ruler button")
        result = pressDid("the ruler turns on", released, f.mapWindow.rulerOn)
        if result: igGetStyle().HoverFlagsForTooltipMouse = tooltipFlags)
      let zoom = zoomBeforeFit()
      step(zoom.name, zoom.act, zoom.done)
      var fitPress = Press()
      step("fitted", proc (f: FrameInfo) =
        let live = f.markOf("map.fit")
        fitPress = Press(at: live.centre)
        f.moveMouse(fitPress.at), proc (f: FrameInfo): bool =
        f.fitSeen(fitPress))

      step("the bins are drawn where the grid puts them", noop, proc (f: FrameInfo): bool =
        result = wait > 4 and f.markOf("map.fold legend").size.x > 0
        if result:
          f.shot("map-fold-layer.png")
          let r = f.mapWindow.foldResult[]
          var right, tried = 0
          let stride = max(1, r.counts.len div 60)
          var k = 0
          while k < r.counts.len:
            if r.counts[k] > 0:
              let (x, y) = binCentre(r, k)
              let p = f.screen(x, y)
              let plot = f.mapWindow.mapPlot
              if p.x > plot.pos.x + 4 and p.x < plot.pos.x + plot.size.x - 4 and
                  p.y > plot.pos.y + 4 and p.y < plot.pos.y + plot.size.y - 4:
                inc tried
                let want = legendColour(float64(r.counts[k]) / float64(r.maxFold))
                if near(f.readPixel(int(round(p.x)), int(round(p.y))), want, 8): inc right
            k += stride
          doAssert tried >= 20, "too few bins on the screen to probe: " & $tried
          doAssert right * 10 >= tried * 6, # (stations are drawn over some bin centres)
            "the colour at the centre of the bins: " & $right & " of " & $tried & " right"
          # a bin of no fold, inside the grid, is the background's
          var empty = -1
          for q in 0 ..< r.counts.len:
            if r.counts[q] == 0 and empty < 0:
              let (x, y) = binCentre(r, q)
              let p = f.screen(x, y)
              let plot = f.mapWindow.mapPlot
              if p.x > plot.pos.x + 4 and p.x < plot.pos.x + plot.size.x - 4 and
                  p.y > plot.pos.y + 4 and p.y < plot.pos.y + plot.size.y - 4: empty = q
          if empty >= 0:
            let (x, y) = binCentre(r, empty)
            let p = f.screen(x, y)
            doAssert near(f.readPixel(int(round(p.x)), int(round(p.y))), ink.background, 4),
              "a bin of no fold was drawn")

      var hoverBin = 0
      proc hoverAct(f: FrameInfo) =
        let r = f.mapWindow.foldResult[]
        for q in 0 ..< r.counts.len:
          if r.counts[q] == r.maxFold:
            hoverBin = q
            break
        let (x, y) = binCentre(r, hoverBin)
        f.moveMouse(f.screen(x, y))
      proc hoverDone(f: FrameInfo): bool =
        let want = f.mapWindow.foldResult[].foldText(hoverBin)
        result = want in f.mapWindow.pointTexts
        if wait > 20 and not result:
          doAssert false, "the hover names the bin: wanted " & want & ", got " &
            $f.mapWindow.pointTexts
        if result: f.shot("map-fold-hover.png")
      step("hover", hoverAct, hoverDone)

      # ---- the recorded fold and the difference
      proc hovered(f: FrameInfo; want: string): bool =
        for t in f.mapWindow.pointTexts:
          if want in t: return true
      proc seismicListed(f: FrameInfo): int =
        for e in f.core.fileList.entries:
          if e.kind in {fkSegy, fkSegd, fkSeg2}: inc result
      proc browse(f: FrameInfo) = f.apply Command(kind: ckBrowse, paths: @[fx.dir])
      step("the shot files listed", browse, proc (f: FrameInfo): bool =
        f.seismicListed == 6 and not f.core.fileList.scanning)
      step("the popover for the layers", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold actual"))
      proc actualCounted(f: FrameInfo): bool =
        checkTipWidth("Actual fold ticked")
        let released = f.tapSeen("map.fold actual", true)
        let m = f.core.settings.map
        let counted = m.foldActual and not m.foldLayer and not m.foldDifference and
          f.mapWindow.foldStatus == fmReady and f.mapWindow.foldResult.kind == fkActual
        result = pressDid("Actual fold ticked", released, counted)
        if result:
          doAssert "max fold" in f.mapWindow.foldLayerLine(fkActual),
            f.mapWindow.foldLayerLine(fkActual)
          let r = f.mapWindow.foldResult
          doAssert r.files == 6 and r.traces == 576 and r.binned == 576 and r.unplaced == 0,
            "the shots were not all counted: " & $(r.files, r.traces, r.binned, r.unplaced)
      step("Actual fold ticked", startTap, actualCounted)
      step("the popover closed", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      proc actualDrawn(f: FrameInfo): bool =
        result = wait > 6 and f.markOf("map.fold legend").size.x > 0 and
          f.mapWindow.foldLegendTitle == "Actual fold" and f.mapWindow.foldBlocksDrawn > 0
        if result:
          f.shot("map-fold-actual.png")
          let r = f.mapWindow.foldResult[]
          var bins: seq[int] = @[]
          for k in 0 ..< r.counts.len:
            if r.counts[k] > 0: bins.add k
          let (tried, right) = f.probe(r, bins, proc (k: int): Rgba =
            legendColour(float64(r.counts[k]) / float64(r.maxFold)))
          doAssert tried >= 20, "too few bins on the screen to probe: " & $tried
          doAssert right * 10 >= tried * 6, "the recorded fold's colours: " & $right & " of " &
            $tried & " right"
      step("the recorded fold is drawn", noop, actualDrawn)
      var actualBin = 0
      proc hoverActual(f: FrameInfo) =
        let r = f.mapWindow.foldResult[]
        for q in 0 ..< r.counts.len:
          if r.counts[q] == r.maxFold:
            actualBin = q
            break
        let (x, y) = binCentre(r, actualBin)
        f.moveMouse(f.screen(x, y))
      proc actualHovered(f: FrameInfo): bool =
        let r = f.mapWindow.foldResult[]
        let want = "recorded " & $r.counts[actualBin] & " (planned " & $r.planned[actualBin] & ")"
        result = f.hovered(want)
        if wait > 20 and not result:
          doAssert false, "the hover says what was recorded: wanted " & want & ", got " &
            $f.mapWindow.pointTexts
      step("hover on the recorded fold", hoverActual, actualHovered)
      proc takeOut(f: FrameInfo) =
        removeFile fx.dir / "shot3.sgy"
        f.browse
      step("a shot file taken out", takeOut, proc (f: FrameInfo): bool =
        f.seismicListed == 5 and not f.core.fileList.scanning)
      step("the popover for the difference", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold difference"))
      proc differenceCounted(f: FrameInfo): bool =
        checkTipWidth("Fold difference ticked")
        let released = f.tapSeen("map.fold difference", true)
        let m = f.core.settings.map
        let counted = m.foldDifference and not m.foldLayer and not m.foldActual and
          f.mapWindow.foldStatus == fmReady and f.mapWindow.foldResult.kind == fkDifference and
          f.mapWindow.foldResult.files == 5
        result = pressDid("Fold difference ticked", released, counted)
        if result:
          let line = f.mapWindow.foldLayerLine(fkDifference)
          doAssert line == "Fold difference: largest " & $f.mapWindow.foldResult.maxFold, line
      step("Fold difference ticked", startTap, differenceCounted)
      step("the popover closed again", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      proc differenceDrawn(f: FrameInfo): bool =
        result = wait > 6 and f.markOf("map.fold legend").size.x > 0 and
          f.mapWindow.foldLegendTitle == "Fold difference (planned − recorded)" and
          f.mapWindow.foldBlocksDrawn > 0
        if result:
          f.shot("map-fold-difference.png")
          let r = f.mapWindow.foldResult[]
          doAssert r.maxFold > 0, "the missing shot left no difference"
          var bins: seq[int] = @[]
          for k in 0 ..< r.counts.len:
            if r.counts[k] != 0 or r.planned[k] != 0: bins.add k
          let (tried, right) = f.probe(r, bins, proc (k: int): Rgba =
            unpack(diffColour(r.counts[k], r.maxFold)))
          doAssert tried >= 20, "too few bins on the screen to probe: " & $tried
          doAssert right * 10 >= tried * 6, "the difference's colours: " & $right & " of " &
            $tried & " right"
          # the legend does not cover the scale bar's words
          let (legend, scale) = (f.markOf("map.fold legend"), f.markOf("map.scale bar"))
          doAssert scale.size.x > 0
          doAssert legend.pos.x >= scale.pos.x + scale.size.x or
            legend.pos.y + legend.size.y <= scale.pos.y, "the legend covers the scale bar: " &
            $legend & " " & $scale
      step("the difference is drawn", noop, differenceDrawn)
      proc checkDifferenceLabels(f: FrameInfo; at: string) =
        let (low, mid, high) = (f.markOf("map.fold low"), f.markOf("map.fold mid"),
          f.markOf("map.fold high"))
        let pixelScale = igGetIO_Nil().DisplayFramebufferScale.x
        doAssert low.size.x > 0 and mid.size.x > 0 and high.size.x > 0
        doAssert mid.pos.x - (low.pos.x + low.size.x) >= 8 * pixelScale and
          high.pos.x - (mid.pos.x + mid.size.x) >= 8 * pixelScale,
          "the fold difference labels overprint " & at
        doAssert high.pos.x + high.size.x - low.pos.x >= 150 * pixelScale,
          "the fold bar is narrower than 150 px"
      var originalMaxFold: int32
      step("a large fold difference at 100 %", proc (f: FrameInfo) =
        let fold = f.mapWindow.foldResult
        originalMaxFold = fold.maxFold
        fold.maxFold = 67890
        f.apply(Command(kind: ckTheme, theme: "large-text")), proc (f: FrameInfo): bool =
        let high = f.markOf("map.fold high")
        let pixelScale = igGetIO_Nil().DisplayFramebufferScale.y
        result = f.theme.metrics.fontSize == 30 and abs(high.size.y / pixelScale - 30) <= 1
        if result:
          f.checkDifferenceLabels("at 100 % with a 30 px theme font")
          f.mapWindow.foldResult.maxFold = originalMaxFold
          f.apply Command(kind: ckTheme, theme: ""))
      step("the difference legend at 100 %", noop, proc (f: FrameInfo): bool =
        result = wait > 4 and f.theme.metrics.fontSize != 30
        if result:
          f.checkDifferenceLabels("at 100 %"))
      step("the difference legend at 200 %", proc (f: FrameInfo) =
        igGetStyle().FontScaleMain = 2, proc (f: FrameInfo): bool =
        let low = f.markOf("map.fold low")
        result = wait > 4 and abs(low.size.y / igGetIO_Nil().DisplayFramebufferScale.y -
          f.theme.metrics.fontSize * 2) <= 1
        if result:
          f.checkDifferenceLabels("at 200 %")
          igGetStyle().FontScaleMain = 1)
      step("the difference legend back at 100 %", noop, proc (f: FrameInfo): bool =
        let low = f.markOf("map.fold low")
        wait > 6 and abs(low.size.y / igGetIO_Nil().DisplayFramebufferScale.y -
          f.theme.metrics.fontSize) <= 1)
      var diffBin = 0
      proc hoverDifference(f: FrameInfo) =
        let r = f.mapWindow.foldResult[]
        for q in 0 ..< r.counts.len:
          if r.counts[q] == r.maxFold:
            diffBin = q
            break
        let (x, y) = binCentre(r, diffBin)
        f.moveMouse(f.screen(x, y))
      proc differenceHovered(f: FrameInfo): bool =
        let r = f.mapWindow.foldResult[]
        let want = $r.counts[diffBin] & " short of the plan"
        result = f.hovered(want)
        if wait > 20 and not result:
          doAssert false, "the hover says how short: wanted " & want & ", got " &
            $f.mapWindow.pointTexts
      step("hover on the difference", hoverDifference, differenceHovered)
      step("the popover once more", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold"))
      step("Pre-plot fold ticked again", startTap, proc (f: FrameInfo): bool =
        checkTipWidth("Pre-plot fold ticked again")
        let released = f.tapSeen("map.fold", true)
        let m = f.core.settings.map
        let back = m.foldLayer and not m.foldActual and not m.foldDifference and
          f.mapWindow.foldStatus == fmReady and f.mapWindow.foldResult.kind == fkPreplot and
          f.mapWindow.foldLegendTitle == "Pre-plot fold"
        pressDid("Pre-plot fold ticked again", released, back))
      step("the popover closed last", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)

      # ---- one offset class, one azimuth sector
      proc unitOf(f: FrameInfo): string = unitsOf(f.core)
      proc enter(f: FrameInfo) =
        f.pressKey(skEnter, true)
        f.pressKey(skEnter, false)
      var box = Typed()
      step("the popover for the restriction", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold offsets"))
      step("edges typed", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold offsets").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold offsets", "0, 1000, 2000", box))
      step("edges entered", enter, proc (f: FrameInfo): bool =
        f.core.settings.map.foldOffsets == "0, 1000, 2000")
      step("the choice of class", startTap, proc (f: FrameInfo): bool =
        let released = f.tapSeen("map.fold offsets pick")
        pressDid("the choice of class", released,
          f.markOf("map.fold offsets pick 2").size.x > 0))
      step("the second class picked", startTap, proc (f: FrameInfo): bool =
        let released = f.tapSeen("map.fold offsets pick 2")
        let r = f.mapWindow.foldResult
        let picked = f.core.settings.map.foldOffsetClass == 2 and
          f.mapWindow.foldStatus == fmReady and not r.isNil and r.split.pick == 1 and
          f.mapWindow.foldLegendTitle == "Pre-plot fold, offsets 1000–2000 " & f.unitOf
        pressDid("the second class picked", released, picked))
      step("the popover seen with a class", noop, proc (f: FrameInfo): bool =
        result = wait > 6
        if result:
          doAssert f.markOf("map.fold offsets").size.x > 0, "the popover is open"
          let line = f.mapWindow.foldLayerLine
          doAssert line == "Pre-plot fold: max fold " & $f.mapWindow.foldResult.maxFold, line
          f.desktop("map-fold-offset.png"))
      step("edges refused", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold offsets").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold offsets", ", 5", box))
      var refused = false
      var beforeError = 0.0
      step("refused entered", proc (f: FrameInfo) =
        doAssert f.typing, "the offset field does not have the keyboard"
        beforeError = f.offsetPickerGap()
        f.enter()
        refused = true, proc (f: FrameInfo): bool =
        result = refused and not f.typing
        if result:
          doAssert f.core.settings.map.foldOffsets == "0, 1000, 2000", "the last good edges stay"
          let gap = f.offsetPickerGap()
          doAssert gap > beforeError,
            &"the offsets error should increase the gap ({beforeError} -> {gap})"
          f.desktop("map-fold-offset-refused.png")
          f.pressKey(skEscape, true)
          f.pressKey(skEscape, false))
      step("the popover closed for the class", noop, proc (f: FrameInfo): bool =
        f.markOf("map.fold").size.x == 0)
      var classBin = 0
      proc hoverClass(f: FrameInfo) =
        let r = f.mapWindow.foldResult[]
        for q in 0 ..< r.counts.len:
          if r.counts[q] == r.maxFold:
            classBin = q
            break
        let (x, y) = binCentre(r, classBin)
        f.moveMouse(f.screen(x, y))
      proc classHovered(f: FrameInfo): bool =
        let r = f.mapWindow.foldResult[]
        let want = r.foldText(classBin, f.unitOf)
        result = f.hovered(want) and "in offsets 1000–2000 " & f.unitOf in want and
          $r.totals[classBin] & " in all" in want
        if wait > 20 and not result:
          doAssert false, "the hover names the class: wanted " & want & ", got " &
            $f.mapWindow.pointTexts
      step("hover on the class", hoverClass, classHovered)
      step("the popover for the sectors", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold sectors"))
      step("sectors typed", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold sectors").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold sectors", "8", box))
      step("sectors entered", enter, proc (f: FrameInfo): bool =
        f.core.settings.map.foldSectors == 8 and
        f.markOf("map.fold sectors pick").size.x > 0)
      step("the choice of sector", startTap, proc (f: FrameInfo): bool =
        let released = f.tapSeen("map.fold sectors pick")
        pressDid("the choice of sector", released,
          f.markOf("map.fold sectors pick 2").size.x > 0))
      step("the second sector picked", startTap, proc (f: FrameInfo): bool =
        let released = f.tapSeen("map.fold sectors pick 2")
        let r = f.mapWindow.foldResult
        let m = f.core.settings.map
        let picked = m.foldSector == 2 and m.foldOffsetClass == 0 and
          f.mapWindow.foldStatus == fmReady and not r.isNil and r.split.kind == spAzimuth and
          r.split.pick == 1 and f.mapWindow.foldLegendTitle == "Pre-plot fold, azimuth 45–90°"
        pressDid("the second sector picked", released, picked))
      step("the popover seen with a sector", noop, proc (f: FrameInfo): bool =
        result = wait > 6
        if result: f.desktop("map-fold-azimuth.png"))
      step("the popover closed for the sector", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      proc takeOff(f: FrameInfo) =
        var s = f.core.settings
        (s.map.foldOffsets, s.map.foldOffsetClass, s.map.foldSectors, s.map.foldSector) =
          ("", 0, 0, 0)
        f.apply Command(kind: ckSettings, settings: s)
      step("the restriction taken off", takeOff, proc (f: FrameInfo): bool =
        let r = f.mapWindow.foldResult
        f.mapWindow.foldStatus == fmReady and not r.isNil and r.split.kind == spNone and
          f.mapWindow.foldLegendTitle == "Pre-plot fold")

      step("the popover for bin sizes", openLayers, proc (f: FrameInfo): bool =
        f.popoverOpen("map.fold along"))
      step("invalid along size typed", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold along").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold along", "-1", box))
      step("invalid along size refused", enter, proc (f: FrameInfo): bool =
        wait > 4 and f.core.project.doc.foldAlong == 0)
      step("along size typed", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold along").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold along", "40", box))
      step("along size entered", enter, proc (f: FrameInfo): bool =
        f.core.project.doc.foldAlong == 40 and f.core.project.doc.foldAcross == 0)
      proc resizeAlong(f: FrameInfo; size: float64) =
        f.apply Command(kind: ckMapOptions,
          mapOptions: MapOptionEdit(fold: FoldEdit(along: some(size))))
      step("another along size from the project", proc (f: FrameInfo) = f.resizeAlong(50),
        proc (f: FrameInfo): bool = f.core.project.doc.foldAlong == 50)
      step("the refreshed along box focused", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold along").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.pressRelease(f.markOf("map.fold along"), box.press) and f.typing)
      step("the cursor moved to the end", proc (f: FrameInfo) =
        f.pressKey(skEnd, true)
        f.pressKey(skEnd, false), proc (f: FrameInfo): bool = wait > 2)
      step("the refreshed along box edited", proc (f: FrameInfo) = f.typeText("5"),
        proc (f: FrameInfo): bool = wait > 2)
      step("the refreshed along size entered", enter, proc (f: FrameInfo): bool =
        result = wait > 6 and not f.typing
        if result:
          doAssert abs(f.core.project.doc.foldAlong - 50.05) < 1e-6,
            "the along box showed a stale project size: " & $f.core.project.doc.foldAlong)
      step("along size set back to 40", proc (f: FrameInfo) = f.resizeAlong(40),
        proc (f: FrameInfo): bool = f.core.project.doc.foldAlong == 40)
      step("across size typed", proc (f: FrameInfo) =
        box = Typed(press: Press(at: f.markOf("map.fold across").centre))
        f.moveMouse(box.press.at), proc (f: FrameInfo): bool =
        f.typeWhenFocused("map.fold across", "40", box))
      step("across size entered", enter, proc (f: FrameInfo): bool =
        let r = f.mapWindow.foldResult
        f.core.project.doc.foldAcross == 40 and f.mapWindow.foldStatus == fmReady and
          not r.isNil and abs(r.binAlong - 40) < 1e-6 and abs(r.binAcross - 40) < 1e-6)
      step("the bin size popover closed", closePopover, proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)

      proc importSurvey(f: FrameInfo) =
        f.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: sFile, kind: jkSps), JoinFile(path: rFile, kind: jkSps),
          JoinFile(path: xFile, kind: jkSps)])
      step("the project holds the survey", importSurvey, proc (f: FrameInfo): bool =
        f.core.project.survey == srLoaded and f.core.project.surveyHeld)

      runStages(fx, config, @[sFile, rFile], steps)

    block restart:
      var steps: seq[Step]
      var layers = Press()
      var tap = Press()
      steps.add Step(name: "the setting came back", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        let m = f.core.settings.map
        doAssert m.foldLayer and f.core.project.doc.foldAlong == 40 and
          f.core.project.doc.foldAcross == 40, "the project's sizes did not survive the restart"
        let r = f.mapWindow.foldResult
        result = f.core.project.surveyHeld and f.mapWindow.foldStatus == fmReady and not r.isNil
        if result: doAssert abs(r.binAlong - 40) < 1e-6)
      steps.add Step(name: "the popover at 1920", act: proc (f: FrameInfo) =
        layers = Press(at: f.markOf("map.layers").centre),
        done: proc (f: FrameInfo): bool =
        let released = f.pressRelease(f.markOf("map.layers"), layers)
        pressDid("the popover at 1920", released, f.markOf("map.fold").size.x > 0))
      steps.add Step(name: "the tick at 1920", act: proc (f: FrameInfo) =
        igGetStyle().HoverFlagsForTooltipMouse = ImGui_HoveredFlags_DelayNone.cint
        tap = Press(), done: proc (f: FrameInfo): bool =
        checkTipWidth("the tick at 1920")
        let row = f.markOf("map.fold")
        if tap.phase == aim and row.size.x > 0 and tap.at != row.tick:
          tap.at = row.tick
          f.moveMouse(row.tick)
          return false
        if tap.phase == downQueued and mouseDown():
          doAssert tipShown(), "the wrapped fold tip should be inside on press"
        let released = f.pressRelease(row, tap)
        pressDid("the tick at 1920", released, not f.core.settings.map.foldLayer))
      steps.add Step(name: "the fold tip wraps at 1920", act: proc (f: FrameInfo) =
        f.moveMouse(f.markOf("map.fold").tick), done: proc (f: FrameInfo): bool =
        let row = f.markOf("map.fold")
        if row.size.x > 0: f.moveMouse(row.tick)
        tipShown())
      steps.add Step(name: "fold on again", act: proc (f: FrameInfo) =
        var s = f.core.settings
        s.map.foldLayer = true
        f.apply(Command(kind: ckSettings, settings: s)), done: proc (f: FrameInfo): bool =
        f.core.settings.map.foldLayer and f.mapWindow.foldStatus == fmReady)
      runStages(fx, config, @[], steps, size = (1920, 1080))

    block smallTexture:
      # a GPU taking only small textures: the layer is counted for its limit, draws blocks no
      # wider than it, and says why the bins are not single
      var steps: seq[Step]
      proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
        steps.add Step(name: name, act: act, done: proc (f: FrameInfo): bool =
          running = name
          done(f))
      steps.add Step(name: "counted for the limit", act: proc (f: FrameInfo) = discard,
        done: proc (f: FrameInfo): bool =
        let r = f.mapWindow.foldResult
        result = f.mapWindow.foldStatus == fmReady and not r.isNil and r.maxCells == 4
        if result:
          for l in r.levels: doAssert l.factor == 0 or (l.cols <= 4 and l.rows <= 4))
      let zoom = zoomBeforeFit()
      step(zoom.name, zoom.act, zoom.done)
      var fitSmall = Press()
      steps.add Step(name: "fitted", act: proc (f: FrameInfo) =
        let p = f.markOf("map.fit")
        fitSmall = Press(at: p.centre)
        f.moveMouse(fitSmall.at), done: proc (f: FrameInfo): bool =
        result = f.fitSeen(fitSmall)
        if result:
          doAssert "graphics card" in f.mapWindow.foldResult[].totalsText("m")
          if shots.len > 0:
            createDir(shots)
            discard f.savePng(shots / "foldcells.png"))
      runStages(fx, config, @[], steps, texture = 4)

    for size in [(1280, 800), (1920, 1080)]:
      let inside = size[0] == 1920
      var steps: seq[Step] = @[]
      var gear, metres: Press
      steps.add Step(name: "survey units", act: proc (f: FrameInfo) =
        # At the right edge of the display, the desktop bounds keep the tip inside.
        if inside: f.moveMainWindow(1920 - f.width, 0),
        done: proc (f: FrameInfo): bool =
        f.core.survey.layers.len == 2 and f.mapWindow.mapImagesDrawn > 0 and
          f.core.settings.map.lengths == dlSurvey)
      steps.add Step(name: "Map gear", act: proc (f: FrameInfo) =
        gear = Press(at: f.markOf("map.more").centre),
        done: proc (f: FrameInfo): bool =
        let seen = f.pressRelease(f.markOf("map.more"), gear)
        pressDid("Map gear", seen, f.markOf("map.more.metres").size.x > 0))
      steps.add Step(name: "In metres", act: proc (f: FrameInfo) =
        igGetStyle().HoverFlagsForTooltipMouse = ImGui_HoveredFlags_DelayNone.cint
        metres = Press(at: f.markOf("map.more.metres").centre)
        if inside: f.moveMouse(metres.at),
        done: proc (f: FrameInfo): bool =
        if metres.phase == downQueued and mouseDown():
          if inside:
            doAssert tipShown(), "In metres needs its tip inside on press"
          else:
            expectNewTip("In metres")
        let seen = f.pressRelease(f.markOf("map.more.metres"), metres)
        pressDid("In metres", seen, f.core.settings.map.lengths == dlMetres))
      runStages(fx, fx.dir / ("units-" & $inside), @[sFile, rFile], steps, size = size)

    for (winSize, winTag) in [((1280, 800), "narrow"), ((1024, 768), "small")]:
      let (size, tag) = (winSize, winTag)
      # The small main window: the difference legend's long title must wrap inside the map and
      # the colours still be read off the bins (below). Allow time to aim and press even with slow frames. The release waits
      # for the count so the scrollbar appears while the button is down.
      # The small window runs with a shot file missing, so the difference has colours to read.
      if tag == "narrow": shotFile(fx.dir / "shot3.sgy", 3, sources, receivers)
      else: removeFile fx.dir / "shot3.sgy"
      let shotCount = if tag == "narrow": 6 else: 5
      putEnv("VIEWSEG_JOB_DELAY_MS", $(350 + 40 * frameSleepMs()))
      var steps: seq[Step]
      proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
        steps.add Step(name: name, act: act, done: done)
      var layers = Press()
      var tap = Press()
      proc noop(f: FrameInfo) = discard
      proc shot(f: FrameInfo; name: string) =
        if shots.len > 0:
          createDir(shots)
          discard f.savePng(shots / name)
      proc browse(f: FrameInfo) = f.apply Command(kind: ckBrowse, paths: @[fx.dir])
      proc listed(f: FrameInfo): int =
        for e in f.core.fileList.entries:
          if e.kind in {fkSegy, fkSegd, fkSeg2}: inc result
      step("loaded", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
        f.core.survey.layers.len == 3 and f.mapWindow.mapImagesDrawn > 0 and
          f.mapWindow.mapShown.isSet and f.core.jobs.active.len == 0)
      step("the shot files listed", browse, proc (f: FrameInfo): bool =
        f.listed == shotCount and not f.core.fileList.scanning)
      step("the popover", proc (f: FrameInfo) =
        layers = Press(at: f.markOf("map.layers").centre), proc (f: FrameInfo): bool =
        let released = f.pressRelease(f.markOf("map.layers"), layers)
        pressDid("the popover", released, f.markOf("map.fold actual").size.x > 0))
      step("Actual fold ticked", proc (f: FrameInfo) = (tap = Press()),
        proc (f: FrameInfo): bool =
        let row = f.markOf("map.fold actual")
        if tap.phase == aim and row.size.x > 0 and tap.at != row.tick:
          tap.at = row.tick
          f.moveMouse(row.tick)
          return false
        let released = f.pressRelease(row, tap)
        # The count is still running: the next press is held until it finishes.
        pressDid("Actual fold ticked", released, f.core.settings.map.foldActual and
          f.mapWindow.foldStatus != fmReady))
      step("Fold difference ticked", proc (f: FrameInfo) = (tap = Press()),
        proc (f: FrameInfo): bool =
        # Held until the count finishes, so the totals and their scrollbar appear
        # during the press. Without the allowance the popover becomes its own window
        # and the release misses.
        let row = f.markOf("map.fold difference")
        if tap.phase == aim:
          if row.size.x > 0 and tap.at != row.tick:
            tap.at = row.tick
            f.moveMouse(row.tick)
          elif row.size.x > 0 and row.contains(pointerFb()):
            if f.mapWindow.foldStatus == fmReady:
              pressMiss = "Fold difference ticked: the count finished before the press"
              return false
            f.pressMouse(tap.at, true)
            tap.phase = downQueued
          return false
        if tap.phase == downQueued:
          if mouseDown() and f.mapWindow.foldStatus != fmReady: return false
          if mouseDown():
            f.pressMouse(tap.at, false)
            tap.phase = upQueued
          return false
        if tap.phase == upQueued and not mouseDown(): tap.phase = released
        let m = f.core.settings.map
        pressDid("Fold difference ticked", tap.phase == released, m.foldDifference and
          not m.foldActual and f.mapWindow.foldStatus == fmReady))
      step("the popover closed", proc (f: FrameInfo) =
        f.pressKey(skEscape, true)
        f.pressKey(skEscape, false), proc (f: FrameInfo): bool =
        wait > 4 and f.markOf("map.fold").size.x == 0)
      proc legendInside(f: FrameInfo): bool =
        result = wait > 6 and f.markOf("map.fold legend").size.x > 0 and
          f.mapWindow.foldLegendTitle == "Fold difference (planned − recorded)" and
          f.mapWindow.foldBlocksDrawn > 0
        if result:
          f.shot("map-fold-difference-" & tag & ".png")
          let (legend, plot) = (f.markOf("map.fold legend"), f.mapWindow.mapPlot)
          doAssert legend.pos.x >= plot.pos.x and legend.pos.y >= plot.pos.y and
            legend.pos.x + legend.size.x <= plot.pos.x + plot.size.x and
            legend.pos.y + legend.size.y <= plot.pos.y + plot.size.y,
            "the legend leaves the map at " & $size & ": " & $legend & " in " & $plot
          if tag == "narrow": return true # no shot is missing: no colours to read
          let r = f.mapWindow.foldResult[]
          var bins: seq[int] = @[]
          for k in 0 ..< r.counts.len:
            if r.counts[k] != 0 or r.planned[k] != 0: bins.add k
          var marked: seq[Vec2] = @[]
          for spot in sources.values: marked.add f.screen(spot.x, spot.y)
          for spot in receivers.values: marked.add f.screen(spot.x, spot.y)
          let (tried, right) = f.probe(r, bins, proc (k: int): Rgba =
            unpack(diffColour(r.counts[k], r.maxFold)), marked)
          doAssert tried >= 12, "too few bins on the screen to probe at " & $size & ": " & $tried
          doAssert right * 10 >= tried * 6, "the difference's colours at " & $size & ": " &
            $right & " of " & $tried & " right"
      step("the legend inside the map", noop, legendInside)
      runStages(fx, fx.dir / ("config-" & tag), @[sFile, rFile, xFile], steps, size = size)

when isMainModule:
  main()
