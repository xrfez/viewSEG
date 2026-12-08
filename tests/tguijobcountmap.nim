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
## Needs a display.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/core/app/mapcounts
import viewSEG/core/store/db
import viewSEG/core/records/[schema, storeprotocol, storethread]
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

proc main*() =
  pollEveryMs = 20
  withFixtures fx:
    let config = fx.dir / "config"
    let proj = makeDefaultProject(config)
    let records = defaultRecordsIn(config)
    seed(records)
    let sps = fx.mapSps()
    var stage = 0
    var seenGen = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    let (x101, y101) = mapRcv(0, 0)
    let (x102, y102) = mapRcv(0, 1)
    let (x103, y103) = mapRcv(0, 2)
    let (sx, sy) = mapSrc(0, 0)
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
          next()
          f.stop()
      else:
        f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config), project: some(proj),
      openPaths: @[sps.s, sps.r], windowSize: (1600, 1000), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0 and failed.len == 0, failed & " (exit " & $code & ", stage " & $stage & ")"
    doAssert stage == 26, "stopped at stage " & $stage
    echo "tguijobcountmap: ok"

when isMainModule:
  main()
