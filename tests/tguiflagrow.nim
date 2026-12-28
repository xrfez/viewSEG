## The Seismic row draws the map's completed flags at their trace columns. It follows sorting,
## zoom, the display header and the filter controls. A new order must not move a mark onto a
## trace the picture still draws in the old order. The row selects its trace on a click.
## The file keeps its flag row when zoom or the next record has no visible marks.
## Seen to fail with row drawing disabled, with the flag selection command removed, and with
## the shared filter menu omitted. Seen to fail while marks followed Panel.shown during a
## held sort: the dead mark sat on the new order's column. The old padding gave the plot
## no dedicated flag row.
## VIEWSEG_SCREENSHOTS saves the dark, light, dense, offset-sorted and 200% views.

import std/[algorithm, assertions, math, monotimes, options, os, sets]
import parseSEG
import viewSEG/core/[geometry, join, state]
from viewSEG/core/receivergather import sfSegy
from viewSEG/core/session import gatherSource, gathered, len
import viewSEG/ui/imgui/[app, tracepanel]
import viewSEG/view/[maplayers, theme]
import utils/[faultyfs, fixtures, tilefixtures, waiting]

const Dead = 3
const Weak = 17

proc shot(dir: string; n: int; second = false): string =
  let suffix = if second: "-second" else: ""
  result = dir / ("flags-" & $n & suffix & ".sgy")
  var writer = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1))
  for record in 1..(if second: 1 else: 2):
    for trace in 0..<n:
      var k = initTraceKeys()
      let shot = record - 1 + 2 * ord(second)
      k.record = float64(FirstRecord + shot)
      k.channel = float64(trace + 1)
      k.status = tsLive
      k.offset = float64(n - trace) * 20
      k.intervalUs = 2000
      k.rcvLine = float64(1 + trace div 12)
      k.srcPoint = FirstSrcPoint + float64(shot)
      k.rcvPoint = float64(trace + 1)
      if not second and record == 1 and (trace == Dead or (n > 24 and trace mod 7 == 0)):
        k.status = tsDead
      let gain = if record == 1 and trace == Weak: 0.01'f32 else: 1'f32
      var samples: array[128, float32]
      for i in 0..<samples.len:
        samples[i] = gain * float32(sin(float64(i) * 0.31))
      writer.writeTrace(k, samples)
  doAssert writer.close().len == 0

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; at: Vec2) =
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc save(f: FrameInfo; name: string) =
  let dir = getEnv("VIEWSEG_SCREENSHOTS")
  if dir.len > 0:
    doAssert f.savePng(dir / ("flags-" & name & ".png"))

proc runCase(dir, path: string; n: int; light: bool; survey: SpsPaths; scale = 1) =
  let label = if scale == 2: "scale-2" elif light: "light" elif n == 24: "dark" else: "dense"
  var step, frames, sortWait: int
  var since = getMonoTime()
  var before, withRow: Rect
  var deadAt, clickAt, shownClick: Vec2
  var held = false
  proc next() =
    inc step
    frames = 0
    since = getMonoTime()
  proc onFrame(f: FrameInfo) =
    inc frames
    let k = f.core.findPanel(MainPanel)
    let data = f.markOf("plot.data")
    let row = f.markOf("plot.flags")
    if overdue(frames, 360, since):
      if held: faultyfs.release(path)
      f.save("timeout-" & $step)
      f.stop()
    elif k >= 0 and data.size.x > 0 and frames > 3:
      template panel: untyped = f.core.panels[k]
      template q: untyped = f.core.recordQc
      let base = f.core.sessions[f.core.shownFile(k)].base
      proc atPos(pos: int): Vec2 =
        let span = f.tracePanel.drawnView.traces
        vec2(floor(data.pos.x + float32((float64(pos) - span.lo) / span.width) * data.size.x),
          row.centre.y)
      proc atTrace(trace: int): Vec2 =
        let pos = panel.shown.find(trace)
        doAssert pos >= 0, "flagged trace missing from display order"
        atPos(pos)
      proc drawnAt(trace: int): int =
        result = -1
        template tiles: untyped = f.core.tiles(k)
        var i = tiles.high
        while i >= 0:
          let stride = tiles[i].request.stride
          let first = tiles[i].request.first
          let count = tiles[i].request.count
          let levelOnly = tiles[i].levelOnly
          let ntraces = tiles[i].traces.len
          if not levelOnly and stride > 0:
            var j = 0
            while j < min(count, ntraces):
              if tiles[i].traces[j] == trace: return first + j * stride
              inc j
          dec i
      proc check(trace: int; flag: MapFilter) =
        let at = atTrace(trace)
        let expected = filterInk(f.theme, flag, f.theme.roles[rlWindow])
        let actual = f.readPixel(int(at.x), int(at.y))
        doAssert distance(actual, expected) < 8, $flag & " mark is missing at its trace column"
      case step
      of 0:
        if panel.shown.len == n:
          var settings = f.core.settings
          settings.map.filters = {}
          f.apply Command(kind: ckSettings, settings: settings)
          f.apply Command(kind: ckHeader, panel: MainPanel, header:
            HeaderChoice(auto: false, fields: @[HeaderRef(field: hfChannel)]))
          if n > 24:
            var display = panel.layers[0].display
            display.mode = dmDensity
            f.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
          next()
      of 1:
        doAssert row.size.x == 0, "disabled map filters left a flag row"
        before = data
        if n > 24:
          var view = f.tracePanel.drawnView
          view.traces = Span(lo: -0.5, hi: float64(n) - 0.5)
          f.showView(view)
        var settings = f.core.settings
        settings.map.filters = {mfDead, mfWeak}
        f.apply Command(kind: ckSettings, settings: settings)
        next()
      of 2:
        let header = f.markOf("plot.header.channel")
        if q.job == NoJob and q.hits[mfDead].state == fsDone and q.hits[mfWeak].state == fsDone and
            header.size.x > 0:
          doAssert base + Dead in q.hits[mfDead].traces, "fixture lacks the dead finding"
          doAssert base + Weak in q.hits[mfWeak].traces, "fixture lacks the weak finding"
          doAssert data.pos.y - before.pos.y == float32(11 * scale),
            "the flag row needs its own space with air above and below"
          doAssert row.size.y == float32(9 * scale), "the flag row must be nine scaled pixels"
          let gap = data.pos.y - row.pos.y - row.size.y
          doAssert abs(gap - float32(scale)) < 0.01,
            "the flag row needs air before the traces, got " & $gap & " in " & $data & " / " & $row
          doAssert f.scale == float32(scale), "the window has the wrong display scale"
          withRow = data
          doAssert header.pos.y + header.size.y <= row.pos.y,
            "the flag row must follow the display header: " & $header & " / " & $row
          if n > 24:
            doAssert f.tracePanel.drawnView.traces.width >= float64(n),
              "the dense plot must include all its traces"
          check(Dead, mfDead)
          check(Weak, mfWeak)
          let dead = atTrace(Dead)
          let colour = filterInk(f.theme, mfDead, f.theme.roles[rlWindow])
          if n == 24:
            let side = int(dead.x) + 2 * scale
            doAssert distance(f.readPixel(side, int(row.pos.y) + scale), colour) < 24,
              "the triangle needs a wide base"
            doAssert distance(f.readPixel(side, int(row.pos.y + row.size.y) - 2), colour) > 35,
              "the triangle must narrow towards its tip"
          else:
            doAssert distance(f.readPixel(int(dead.x), int(row.pos.y + row.size.y) - 1),
              colour) < 8, "a dense flag bar needs the full row height"
          f.save(label)
          if light or scale == 2:
            step = 16
          elif n > 24:
            f.moveMouse(vec2(atTrace(Weak).x, row.pos.y + 1))
            step = 17
          else:
            deadAt = atTrace(Dead)
            deadAt.x += 7
            deadAt.y = row.pos.y + row.size.y - 1
            f.moveMouse(deadAt)
            next()
      of 3:
        if f.markOf("plot.flags tip trace 4: dead in the headers").size.x > 0:
          f.click(deadAt)
          next()
      of 4:
        # The first click can give Seismic the focus.
        if frames == 4 and base + Dead notin f.core.selection.selected:
          f.click(deadAt)
        if frames >= 8:
          doAssert base + Dead in f.core.selection.selected, "clicking the flag selected no trace"
          fault(path, fkHang, {foMapped})
          held = true
          f.apply Command(kind: ckSort, panel: MainPanel, order:
            @[SortKey(field: hfRcvLine, descending: true), SortKey(field: hfOffset)])
          next()
      of 5:
        if held:
          template tiles: untyped = f.core.tiles(k)
          let window = panel.shown.len == n and panel.shown[0] == n - 1 and f.core.sorting(k) and
            tiles.len > 0 and tiles.lastTile.request.gen < panel.orderGen
          if window and sortWait == 0:
            let shownPos = panel.shown.find(Dead)
            let drawnPos = drawnAt(Dead)
            if shownPos < 0 or drawnPos < 0 or shownPos == drawnPos:
              faultyfs.release(path)
              held = false
              doAssert false, "the held sort did not leave the old picture beside the new order"
            let colour = filterInk(f.theme, mfDead, f.theme.roles[rlWindow])
            shownClick = atPos(shownPos)
            if distance(f.readPixel(int(shownClick.x), int(shownClick.y)), colour) < 8:
              faultyfs.release(path)
              held = false
              doAssert false, "the flag followed the new order while the old picture remains"
            f.apply Command(kind: ckClearSelection)
            sortWait = 1
          elif sortWait == 1 and base + Dead notin f.core.selection.selected:
            f.moveMouse(shownClick)
            f.click(shownClick)
            sortWait = 2
          elif sortWait >= 2:
            inc sortWait
            if sortWait >= 10:
              if base + Dead in f.core.selection.selected:
                faultyfs.release(path)
                held = false
                doAssert false, "a click on the new column selected an undrawn trace"
              faultyfs.release(path)
              held = false
        elif panel.shown[0] == n - 1 and not f.core.sorting(k):
          check(Dead, mfDead)
          check(Weak, mfWeak)
          f.moveMouse(vec2(4, 4))
          f.save("sorted")
          var view = f.tracePanel.drawnView
          view.traces = Span(lo: -0.5, hi: 11.5)
          f.showView(view)
          next()
      of 6:
        if f.tracePanel.drawnView.traces.hi < 15:
          check(Weak, mfWeak)
          clickAt = f.markOf("plot.filters").centre
          f.moveMouse(clickAt)
          next()
      of 7:
        if frames == 4: f.click(clickAt)
        if frames >= 8:
          let filter = f.markOf("plot.flags filter")
          doAssert filter.size.x > 0, "the filters popover lacks Flags of this record"
          clickAt = filter.centre
          f.moveMouse(clickAt)
          next()
      of 8:
        if frames == 4: f.click(clickAt)
        if frames >= 8:
          let weak = f.markOf("map.filter weak")
          doAssert weak.size.x > 0, "the flag menu did not open the shared filters"
          clickAt = weak.centre
          f.moveMouse(clickAt)
          next()
      of 9:
        if frames == 4: f.click(clickAt)
        if frames >= 8:
          doAssert mfWeak notin f.core.settings.map.filters, "the shared weak filter stayed on"
          doAssert row.size.y == 9, "an offscreen finding still reserves the file's row"
          f.click(data.centre)
          next()
      of 10:
        if frames == 4: f.moveMouse(row.centre)
        if frames >= 8:
          doAssert f.markNames("plot.flags tip").len == 0, "an empty flag row has no tooltip"
          f.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
          next()
      of 11:
        if q.key.gather == 1 and q.hits[mfDead].state == fsDone:
          doAssert q.hits[mfDead].traces.len == 0, "the next record must have no dead trace"
          doAssert row.size.y == 9, "a record without findings lost the file's row"
          doAssert data == withRow, "the next record's plot moved"
          next()
      of 12:
        f.apply Command(kind: ckBrowse, paths: @[dir])
        next()
      of 13:
        if not f.core.fileList.scanning and f.core.fileList.folder == dir:
          f.apply Command(kind: ckJoin, joinFile: f.core.sessions[f.core.shownFile(k)].id,
            joinFiles: @[JoinFile(path: survey.s, kind: jkSps),
              JoinFile(path: survey.r, kind: jkSps), JoinFile(path: survey.x, kind: jkSps)])
          next()
      of 14:
        if f.core.joinReport.serial > 0 and not f.core.importing:
          f.apply Command(kind: ckReceiverGather, gatherLine: RcvLine,
            gatherPoint: FirstRcvPoint + float64(Dead), gatherComponent: 0, gatherFamily: sfSegy)
          next()
      of 15:
        let session = f.core.sessions[f.core.shownFile(k)]
        if session.gathered and q.key.file == session.id and q.hits[mfDead].state == fsDone:
          doAssert session.gatherSource(0) != session.gatherSource(session.len - 1),
            "the receiver gather did not use both files"
          doAssert q.hits[mfDead].traces.len == 1, "the gathered dead trace was not checked"
          let trace = q.hits[mfDead].traces[0] - base
          doAssert row.size.x > 0, "the receiver gather has no flag row"
          check(trace, mfDead)
          var display = panel.layers[0].display
          display.orientation = orTimeAcross
          f.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
          step = 18
      of 16:
        f.stop()
      of 17:
        if f.markOf("plot.flags tip trace 18: weak").size.x > 0:
          step = 16
      of 18:
        if panel.layers[0].display.orientation == orTimeAcross and row.size.x == 9:
          let trace = q.hits[mfDead].traces[0] - base
          let pos = panel.shown.find(trace)
          let span = f.tracePanel.drawnView.traces
          let y = int(floor(data.pos.y + float32((float64(pos) - span.lo) / span.width) *
            data.size.y))
          let expected = filterInk(f.theme, mfDead, f.theme.roles[rlWindow])
          doAssert distance(f.readPixel(int(row.centre.x), y), expected) < 8,
            "the turned flag must point along its trace"
          step = 16
      else:
        discard
  let code = run(RunOptions(openPaths: @[path], windowSize: (1280, 800),
    theme: (if light: forceLight else: forceDark), userThemeDir: some(dir / "no-themes"),
    indexCacheDir: some(dir / "cache"), onFrame: onFrame))
  doAssert code == 0
  doAssert step == 16, "the flag row test stopped at step " & $step & " (" & label & ")"

proc main*() =
  faultyfs.install()
  withFixtures fx:
    let small = shot(fx.dir, 24)
    discard shot(fx.dir, 24, second = true)
    let survey = fx.surveySps()
    runCase(fx.dir, small, 24, false, survey)
    runCase(fx.dir, small, 24, true, survey)
    runCase(fx.dir, shot(fx.dir, 1000), 1000, false, survey)
    when defined(linux):
      if getEnv("SDL_VIDEO_DRIVER") in ["", "x11"]:
        let saved = getEnv("SDL_VIDEO_X11_SCALING_FACTOR")
        putEnv("SDL_VIDEO_X11_SCALING_FACTOR", "2")
        try:
          runCase(fx.dir, small, 24, false, survey, scale = 2)
        finally:
          if saved.len == 0: delEnv("SDL_VIDEO_X11_SCALING_FACTOR")
          else: putEnv("SDL_VIDEO_X11_SCALING_FACTOR", saved)

when isMainModule: main()
