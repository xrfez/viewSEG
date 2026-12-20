## The map's Colour by, on a small spread (`mapSps`) whose project store holds station
## figures: faults colour the receivers, a component changes which station is highest,
## a source station's mean RMS is the summed RMS over the summed count, and another
## connection's commit recolours the tooltip, the colours staying every frame until the
## new read is in (broken once: the copy was dropped when the read began, and stage 19
## found the source unmeasured). Hiding the Preplot leaves no disc, and the
## same sources loaded again at other places after the copy are drawn there, coloured
## (broken once: the discs were made again only when the copy's generation moved, so
## stage 20 still found the hidden source's disc). A clear of the shot table through the
## program's own store thread recolours the source as no data (broken once: only another
## connection's commit was reported, and stage 24 never saw the no-data colour).
##
## Mean SNR tests signed endpoints, a constant range, and unmeasured stations on both
## sides. Before adding the picker, stage 27 could not find Mean SNR. Initialising
## the high endpoint to zero or keeping endpoints on a stale page broke the range check.
## Allowing unmeasured rows into the scale or tooltip, or colouring them as measured,
## broke the zero-count checks. Removing the empty-range and constant-value checks
## broke the corresponding range, legend and disc assertions.
## At 125 %, four-decimal labels overprinted on the Mean SNR bar. Removing either
## singular count check restored the plural wording in the corresponding tip.
## With a fixed bar width, the endpoint labels overlap at 200 %. With signed zero
## left in the formatter, a lowest mean of -0.04 dB labels the end "-0". With the row
## under the labels a fixed 14 px below the bar, "not measured" starts inside the labels
## at 125, 175 and 200 %.
## With the bar sized by UI scale alone, the wide endpoints overlap at 100 % with a
## 30 px theme font. At that size, removing the 110 px minimum narrowed the RMS bar,
## aligning the missing swatch to the end of the bar overlapped "not measured", and
## using a fixed 2 px gap failed the title spacing check.
##
## Needs a display.

import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, inbox, state]
import viewSEG/core/app/mapcounts
import viewSEG/core/store/db
import viewSEG/core/records/[jobcountread, schema, storeprotocol, storethread]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures, waiting]

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; p: Vec2) =
  f.moveMouse(p)
  f.pressMouse(p, true)
  f.pressMouse(p, false)

proc nearColour(f: FrameInfo; x, y: float64; want: Rgba): bool =
  let at = f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y))
  let (cx, cy) = (int(at.x), int(at.y))
  for dy in -3 .. 3:
    for dx in -3 .. 3:
      let (px, py) = (cx + dx, cy + dy)
      if px in 0 ..< f.width and py in 0 ..< f.height:
        let p = f.readPixel(px, py)
        if abs(int(p.r) - int(want.r)) <= 2 and abs(int(p.g) - int(want.g)) <= 2 and
            abs(int(p.b) - int(want.b)) <= 2:
          return true

proc says(f: FrameInfo; text: string): bool =
  if f.markOf(text).size.x > 0: return true
  for line in f.mapWindow.pointTexts:
    if text in line: return true

proc seed(path: string) =
  var d = open(path, RecordsAppId, Migrations)
  d.exec "INSERT INTO job_receiver(line, point, fault_spiky, error_spiky) VALUES" &
    "(100, 101, 8, 0.5), (100, 102, 2, NULL), (100, 103, NULL, NULL)"
  d.exec "INSERT INTO job_receiver_part(receiver_id, component, fault_spiky) " &
    "SELECT id, 1, 1 FROM job_receiver WHERE line = 100 AND point = 101"
  d.exec "INSERT INTO job_receiver_part(receiver_id, component, fault_spiky) " &
    "SELECT id, 1, 4 FROM job_receiver WHERE line = 100 AND point = 102"
  d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
    "status_text, status_known, source_type, source_id, rms_sum, rms_count) VALUES" &
    "(9101, 1, 1001, 1, '', 0, '', '', 10.0, 1), " &
    "(9102, 1, 1001, 1, '', 0, '', '', 2.0, 4), " &
    "(9103, 1, 1001, 0, '', 0, '', '', 100.0, 1)"
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 3, shot_revision = 1"
  d.close()

proc seedSnr(path: string) =
  var d = open(path, RecordsAppId, Migrations)
  d.exec "UPDATE job_receiver SET snr_sum = CASE point WHEN 101 THEN -8.0 " &
    "WHEN 102 THEN -2.0 ELSE 18.0 END, snr_count = CASE point WHEN 103 THEN 0 ELSE 1 END " &
    "WHERE line = 100 AND point IN (101, 102, 103)"
  d.exec "INSERT INTO job_receiver_part(receiver_id, component, snr_sum, snr_count) " &
    "SELECT id, 1, -2, 1 FROM job_receiver WHERE line = 100 AND point = 102"
  d.exec "UPDATE job_receiver SET rms_sum = 2.5, rms_count = 1 WHERE line = 100 AND point = 102"
  d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
    "status_text, status_known, source_type, source_id, snr_sum, snr_count) VALUES" &
    "(9201, 1, 1001, 1, '', 0, '', '', -8.0, 1), " &
    "(9202, 1, 1001, 1, '', 0, '', '', -4.0, 2), " &
    "(9203, 1, 1001, 1, '', 0, '', '', 18.0, 0), " &
    "(9204, 1, 1002, 1, '', 0, '', '', 18.0, 0)"
  d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
  d.close()

proc checkSnrPages(path: string) =
  var d = open(path, RecordsAppId, Migrations)
  defer: d.close()
  d.exec "INSERT INTO job_receiver(line, point, snr_sum, snr_count) VALUES" &
    "(1, 1, -18, 1), (1, 2, -6, 1), (1, 3, -90, 0), (1, 4, 0, 1)"
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 1"
  let box = initInbox()
  let thread = newStoreThread(box.poster())
  defer: doAssert thread.stop()
  let store = thread.openStore(path, skProject)
  let copy = MapCounts()
  doAssert copy.snrRange.isNone, "the empty SNR copy published a range"

  proc nextPage(): CountState =
    copy.follow(thread, store, cbSnr, 0, -1)
    var messages: seq[Msg] = @[]
    var reply = none(CountState)
    proc takePage(): bool =
      box.drainInto(messages)
      for m in messages:
        if m.kind == mkRecordsPage and copy.take(m.recAnswer):
          doAssert m.recAnswer.kind == akOk, m.recAnswer.why
          reply = some(m.recAnswer.stationPage.state)
      reply.isSome
    doAssert waitUntil(takePage()), "station page did not arrive"
    result = reply.get

  doAssert nextPage() == cpPage
  let original = copy.snrRange
  doAssert original.isSome and original.get.low == -18 and original.get.high == 0,
    "zero-count residue or measured zero changed the range"
  doAssert copy.inkAt(1, 3) == ColourNone, "zero-count receiver got a value"
  doAssert copy.inkAt(1, 4) == ColourHigh, "measured zero lost its colour"
  let gen = copy.generation
  d.exec "WITH RECURSIVE points(p) AS (VALUES(5) UNION ALL SELECT p + 1 FROM points WHERE p < " &
    $(MaxStationPage + 1) & ") INSERT INTO job_receiver(line, point) SELECT 1, p FROM points"
  d.exec "UPDATE job_receiver SET snr_sum = -50 WHERE point = 1"
  d.exec "UPDATE job_meta SET count_revision = 2"
  copy.noteChanged(store)
  doAssert nextPage() == cpPage and not copy.finished
  doAssert copy.snrRange == original and copy.generation == gen,
    "a partial SNR page changed the published range"

  d.exec "UPDATE job_receiver SET snr_sum = -4 WHERE point = 1"
  d.exec "UPDATE job_receiver SET snr_sum = -2 WHERE point = 4"
  d.exec "UPDATE job_receiver SET snr_sum = -1, snr_count = 1 WHERE point = " &
    $(MaxStationPage + 1)
  d.exec "UPDATE job_meta SET count_revision = 3"
  doAssert nextPage() == cpStale
  doAssert copy.snrRange == original and copy.generation == gen,
    "a stale SNR page changed the published range"
  doAssert nextPage() == cpPage and not copy.finished
  doAssert nextPage() == cpPage and copy.finished
  let refreshed = copy.snrRange
  doAssert refreshed.isSome and refreshed.get.low == -6 and refreshed.get.high == -1,
    "the refreshed SNR range retained stale endpoints or clipped negative values"
  doAssert copy.inkAt(1, 2) == ColourLow, "SNR minimum did not use blue"
  let last = float64(MaxStationPage + 1)
  doAssert copy.inkAt(1, last) == ColourHigh, "SNR maximum did not use yellow"

proc main*() =
  pollEveryMs = 20
  withFixtures fx:
    checkSnrPages(fx.dir / "snr-pages.vsdb")
    let config = fx.dir / "config"
    let proj = makeDefaultProject(config)
    let themes = fx.dir / "themes"
    createDir(themes)
    writeFile(themes / "large-text.toml", "mode = \"dark\"\n[fonts]\nsize = 30\n")
    let records = defaultRecordsIn(config)
    seed(records)
    let sps = fx.mapSps()
    var stage = 0
    var seenGen = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var singleSnrTip = ""
    const LegendScales = [2'f32, 1.75'f32, 1.25'f32]
    var legendScale = 0
    let (x101, y101) = mapRcv(0, 0)
    let (x102, y102) = mapRcv(0, 1)
    let (x103, y103) = mapRcv(0, 2)
    let (sx, sy) = mapSrc(0, 0)
    let (sx2, sy2) = mapSrc(0, 1)
    let midpoint = attrColour(0.5, 1, true)
    const North = 30.0
    let moved = fx.mapSpsNorth(North)
    var surveyAt = 0
    proc zoom(f: FrameInfo; x, y: float64) =
      var v = f.mapWindow.mapShown
      v.centre = mapPoint(x, y)
      v.perPixel = 0.5
      f.showMapView(v)
    proc esc(f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    proc colourLive(f: FrameInfo): bool =
      f.markOf("map.colour legend").size.x > 0 or f.markOf("map.colour status").size.x > 0 or
        f.core.mapCounts.finished
    proc onFrame(f: FrameInfo) =
      if failed.len > 0:
        f.stop()
        return
      f.keepInMainWindow()
      inc wait
      if overdue(wait, 600, since):
        discard f.savePng(".scratch/colour-fail.png")
        failed = "stage " & $stage & " did not happen (status \"" & f.core.mapCounts.status &
          "\", gen " & $f.core.mapCounts.generation & ", layers " & $f.markOf("map.layers") &
          ", by " & $f.markOf("map.colour by") & ", faults " & $f.markOf("map.colour by faults") &
          ", legend " & $f.markOf("map.colour legend") & ", said " & $f.mapWindow.pointTexts & ")"
        f.stop()
        return
      template next() =
        inc stage
        (wait, since) = (0, getMonoTime())
      proc due(): bool = wait == 1 or wait mod 12 == 0
      case stage
      of 0:
        if f.core.survey.layers.len >= 2 and f.mapWindow.mapImagesDrawn > 0 and
            f.mapWindow.mapShown.isSet and f.markOf("map.layers").size.x > 0:
          f.zoom((x101 + x103) / 2, y101)
          next()
      of 1:
        if f.markOf("map.colour by").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 2:
        if f.markOf("map.colour by faults").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour by").centre)
      of 3:
        if f.colourLive:
          f.esc()
          next()
        elif due(): f.click(f.markOf("map.colour by faults").centre)
      of 4:
        if wait > 4 and f.core.mapCounts.finished and f.nearColour(x101, y101, ColourHigh) and
            f.nearColour(x103, y103, ColourNone):
          next()
      of 5:
        let at = f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x101, y101))
        f.moveMouse(at)
        if f.says("faults 8 (error 0.5)"): next()
      of 6:
        if f.markOf("map.colour component").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 7:
        if f.markOf("map.colour component 1").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour component").centre)
      of 8:
        if wait == 1: seenGen = f.core.mapCounts.generation
        if f.markOf("map.colour component 1").size.x > 0:
          if due(): f.click(f.markOf("map.colour component 1").centre)
        elif wait > 4 and f.core.mapCounts.finished and
            f.core.mapCounts.generation != seenGen:
          f.esc()
          next()
      of 9:
        if wait > 3 and f.core.mapCounts.finished and f.nearColour(x102, y102, ColourHigh) and
            not f.nearColour(x101, y101, ColourHigh):
          next()
      of 10:
        if f.markOf("map.colour side").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 11:
        if f.markOf("map.colour side sources").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour side").centre)
      of 12:
        if due() and f.markOf("map.colour side sources").size.x > 0:
          f.click(f.markOf("map.colour side sources").centre)
        if f.markOf("map.colour side sources").size.x == 0 and wait > 4: next()
      of 13:
        if f.markOf("map.colour component all").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour component").centre)
      of 14:
        if wait == 1: seenGen = f.core.mapCounts.generation
        if f.markOf("map.colour component all").size.x > 0:
          if due(): f.click(f.markOf("map.colour component all").centre)
        elif wait > 4 and f.core.mapCounts.generation != seenGen: next()
      of 15:
        if f.markOf("map.colour by mean").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour by").centre)
      of 16:
        if due() and f.markOf("map.colour by mean").size.x > 0:
          f.click(f.markOf("map.colour by mean").centre)
          f.zoom(sx, sy)
        if f.markOf("map.colour by mean").size.x == 0 and wait > 4:
          f.esc()
          next()
      of 17:
        if f.mapWindow.mapShown.perPixel < 1 and f.core.mapCounts.finished and
            f.nearColour(sx, sy, ColourHigh):
          next()
      of 18:
        f.moveMouse(f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(sx, sy)))
        if f.says("mean RMS 2.4 (5 samples)"):
          var d = open(records, RecordsAppId, Migrations)
          d.exec "UPDATE job_source SET rms_sum = 20.0 WHERE time_utc_us = 9101"
          d.close()
          next()
      of 19:
        # read again: the colours stay every frame until the new read is in
        if not f.core.mapCounts.stationAt(1, 1001).measured:
          failed = "stage 19: the colours went blank while they were read again"
        f.moveMouse(f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(sx, sy)))
        if f.says("mean RMS 4.4 (5 samples)"):
          var s = f.core.settings
          s.map.hiddenGroups.incl mgPreplot
          f.apply Command(kind: ckSettings, settings: s)
          f.moveMouse(vec2(5, 5)) # (the hover's ring would cover the disc)
          next()
      of 20:
        # the Preplot hidden: no disc stays where the source was
        if wait > 6 and mgPreplot in f.core.settings.map.hiddenGroups and
            not f.nearColour(sx, sy, ColourHigh):
          var s = f.core.settings
          s.map.hiddenGroups.excl mgPreplot
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 21:
        if wait > 4 and f.nearColour(sx, sy, ColourHigh):
          surveyAt = f.core.survey.revision
          f.apply Command(kind: ckLoadSurvey, paths: @[moved])
          next()
      of 22:
        # the same stations loaded at other places after the copy: drawn there, coloured
        if f.core.survey.revision != surveyAt and wait > 4:
          f.zoom(sx, sy + North)
          next()
      of 23:
        if wait > 4 and f.nearColour(sx, sy + North, ColourHigh) and
            not f.nearColour(sx, sy, ColourHigh):
          # a write of the program's own, through its store thread, not another connection
          let access = f.core.recordsAccess
          doAssert access.link.send(jobRequest(access.store, clearShotsPayload())) != NoRequest
          next()
      of 24:
        if wait > 4 and f.nearColour(sx, sy + North, ColourNone):
          f.moveMouse(f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot,
            mapPoint(sx, sy + North)))
          next()
      of 25:
        if f.says("no stored count"):
          seedSnr(records)
          next()
      of 26:
        if f.markOf("map.colour by").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 27:
        if f.markOf("map.colour by snr").size.x > 0: next()
        elif due(): f.click(f.markOf("map.colour by").centre)
      of 28:
        if f.markOf("map.colour by snr").size.x > 0:
          if due(): f.click(f.markOf("map.colour by snr").centre)
        elif $f.core.settings.map.colourBy == "mean SNR":
          f.esc()
          f.zoom(sx, sy + North)
          f.moveMouse(vec2(5, 5))
          next()
      of 29:
        if f.core.mapCounts.finished and f.markOf("map.colour legend mean snr (db) -4").size.x > 0:
          doAssert f.nearColour(sx, sy + North, midpoint), "constant SNR did not use midpoint"
          doAssert f.nearColour(sx2, sy2 + North, ColourNone), "unmeasured source got a value"
          next()
      of 30:
        f.moveMouse(f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(sx, sy + North)))
        if f.says("Mean SNR -4 dB (3 measured units)"):
          var s = f.core.settings
          s.map.colourComponent = 1
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 31:
        if f.core.mapCounts.finished and
            f.markOf("map.colour legend mean snr (db) not measured").size.x > 0:
          doAssert f.says("Mean SNR not measured"), "unmeasured source tooltip gave a value"
          var s = f.core.settings
          s.map.colourSide = 0
          s.map.colourComponent = -1
          f.apply Command(kind: ckSettings, settings: s)
          f.zoom((x101 + x103) / 2, y101)
          f.moveMouse(vec2(5, 5))
          next()
      of 32:
        if f.core.mapCounts.finished and
            f.markOf("map.colour legend mean snr (db) -8 .. -2").size.x > 0:
          doAssert f.nearColour(x101, y101, ColourLow), "negative SNR minimum was clipped"
          doAssert f.nearColour(x102, y102, ColourHigh), "negative SNR maximum was clipped"
          doAssert f.nearColour(x103, y103, ColourNone), "zero-count receiver got a value"
          var s = f.core.settings
          s.map.colourComponent = 1
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 33:
        if f.core.mapCounts.finished and f.markOf("map.colour legend mean snr (db) -2").size.x > 0:
          doAssert f.nearColour(x102, y102, midpoint), "receiver component did not use its range"
          singleSnrTip = f.core.mapCounts.tipAt(100, 102)
          var d = open(records, RecordsAppId, Migrations)
          d.exec "UPDATE job_receiver SET snr_sum = CASE point WHEN 101 THEN -37 ELSE 56 END, " &
            "snr_count = 3 WHERE line = 100 AND point IN (101, 102)"
          d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
          d.close()
          var s = f.core.settings
          s.map.colourComponent = -1
          f.apply Command(kind: ckSettings, settings: s)
          igGetStyle().FontScaleMain = LegendScales[legendScale]
          next()
      of 34:
        const prefix = "map.colour legend mean snr (db) "
        let labels = f.markNames(prefix)
        if f.core.mapCounts.readyFor(cbSnr, 0, -1) and labels.len == 1:
          doAssert labels[0] == prefix & "-12.3 .. 18.7",
            "Mean SNR legend should round to one decimal"
          let low = f.markOf("map.colour low")
          let high = f.markOf("map.colour high")
          let pct = int(100 * LegendScales[legendScale])
          let pixelScale = igGetIO_Nil().DisplayFramebufferScale.y
          doAssert abs(low.size.y / pixelScale -
            f.theme.metrics.fontSize * LegendScales[legendScale]) <= 1,
            "Mean SNR legend did not draw at " & $pct & " %"
          doAssert high.size.x > 0 and low.pos.x + low.size.x < high.pos.x,
            "Mean SNR legend endpoints overprint at " & $pct & " %"
          let missingRow = f.markOf("map.colour missing")
          doAssert missingRow.size.x > 0 and low.pos.y + low.size.y <= missingRow.pos.y,
            "Mean SNR labels overlap the not measured row at " & $pct & " %"
          inc legendScale
          if legendScale < LegendScales.len:
            igGetStyle().FontScaleMain = LegendScales[legendScale]
          else:
            igGetStyle().FontScaleMain = 1
            doAssert singleSnrTip == "Mean SNR -2 dB (1 measured unit)",
              "SNR tip needs singular unit"
            var d = open(records, RecordsAppId, Migrations)
            d.exec "UPDATE job_receiver SET snr_sum = -0.04, snr_count = 1 " &
              "WHERE line = 100 AND point = 101"
            d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
            d.close()
            next()
      of 35:
        const prefix = "map.colour legend mean snr (db) "
        let range = f.core.mapCounts.snrRange
        let labels = f.markNames(prefix)
        if f.core.mapCounts.readyFor(cbSnr, 0, -1) and range.isSome and range.get.low == -0.04 and
            labels.len == 1:
          doAssert labels[0] == prefix & "0 .. 18.7", "Mean SNR legend displayed negative zero"
          doAssert f.core.mapCounts.tipAt(100, 101) == "Mean SNR -0.04 dB (1 measured unit)",
            "SNR tooltip lost precision"
          var d = open(records, RecordsAppId, Migrations)
          d.exec "UPDATE job_receiver SET snr_sum = CASE point WHEN 101 THEN -12345 " &
            "ELSE 67890 END, snr_count = 1 WHERE line = 100 AND point IN (101, 102)"
          d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
          d.close()
          f.apply Command(kind: ckTheme, theme: "large-text")
          next()
      of 36:
        let range = f.core.mapCounts.snrRange
        let low = f.markOf("map.colour low")
        let pixels = igGetIO_Nil().DisplayFramebufferScale
        if range.isSome and range.get.low == -12345 and f.theme.metrics.fontSize == 30 and
            abs(low.size.y / pixels.y - 30) <= 1:
          doAssert f.markOf("map.colour legend mean snr (db) -12345 .. 67890").size.x > 0
          let high = f.markOf("map.colour high")
          doAssert high.pos.x - (low.pos.x + low.size.x) >= 8 * pixels.x,
            "wide Mean SNR endpoints overlap at 100 % with a 30 px theme font"
          let missing = f.markOf("map.colour missing")
          let swatch = f.markOf("map.colour missing swatch")
          doAssert missing.pos.y >= low.pos.y + low.size.y,
            "wide Mean SNR labels overlap the not measured row"
          doAssert swatch.size.x > 0 and missing.pos.x + missing.size.x < swatch.pos.x,
            "Mean SNR not measured text overlaps its swatch"
          let legend = f.markOf("map.colour legend")
          # The padding, bar and endpoint inset take 6, 10 and 1 px respectively.
          let titleGap = (low.pos.y - legend.pos.y - low.size.y) / pixels.y - 17
          doAssert abs(titleGap - low.size.y / pixels.y / 8) <= 0.25,
            "Mean SNR title gap did not follow the measured title height"
          var s = f.core.settings
          s.map.colourBy = cbRms
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 37, 38:
        let by = if stage == 37: cbRms else: cbFaults
        if f.core.mapCounts.readyFor(by, 0, -1):
          let (low, high) = (f.markOf("map.colour low"), f.markOf("map.colour high"))
          let missing = f.markOf("map.colour missing")
          let pixels = igGetIO_Nil().DisplayFramebufferScale
          doAssert low.size.x > 0 and high.size.x > 0 and
            abs((high.pos.x + high.size.x - low.pos.x) / pixels.x - 110) <= 0.25,
            "the " & $by & " bar is narrower than 110 px"
          doAssert missing.size.x > 0 and missing.pos.y >= low.pos.y + low.size.y,
            "the " & $by & " labels overlap the no data row"
          if by == cbRms:
            doAssert f.core.mapCounts.tipAt(100, 102) == "mean RMS 2.5 (1 sample)",
              "RMS tip needs singular sample"
            var s = f.core.settings
            s.map.colourBy = cbFaults
            f.apply Command(kind: ckSettings, settings: s)
          else:
            f.stop()
          next()
      else:
        f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config), project: some(proj),
      openPaths: @[sps.s, sps.r], windowSize: (1600, 1000), theme: forceDark,
      userThemeDir: some(themes), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0 and failed.len == 0, failed & " (exit " & $code & ", stage " & $stage & ")"
    doAssert stage == 39, "stopped at stage " & $stage
    echo "tguijobcountmap: ok"

when isMainModule:
  main()
