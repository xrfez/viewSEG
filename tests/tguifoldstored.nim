## The map draws a stored fold, not a count of the files.
##
## A project store is seeded before launch, in a gap of the spread: the map will
## not pan outside the survey, and the discs must not cover the bins. Ticking
## Stored fold draws those bins (actual, then the difference), the hover names
## the shortfall and the bin's error, and changing the bin size or the listed
## folder leaves the pixels and the copy's generation alone. A clear of the shot table
## through the program's own store thread reads the copy again (broken once: only
## another connection's commit was reported, and stage 11 never saw a new generation).
##
## Needs a display.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[foldgrid, foldjobs, geometry, state]
import viewSEG/core/app/mapfold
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
        if abs(int(p.r) - int(want.r)) <= 8 and abs(int(p.g) - int(want.g)) <= 8 and
            abs(int(p.b) - int(want.b)) <= 8:
          return true

proc says(f: FrameInfo; text: string): bool =
  for line in f.mapWindow.pointTexts:
    if text in line: return true

proc seed(path: string) =
  var d = open(path, RecordsAppId, Migrations)
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('local', " &
    "500480, 6000100, 0, 25, 25, 10, 20, 4, 4, 1)"
  let g = d.lastInsertRowId
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold, planned, error_fold) VALUES(" &
    $g & ", 10, 20, 4, 1, 0.25), (" & $g & ", 11, 21, 1, 4, 1.5)"
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 4, shot_revision = 1, " &
    "grid_id = " & $g & ", shown_grid_id = " & $g
  d.close()

proc main*() =
  pollEveryMs = 20
  withFixtures fx:
    let config = fx.dir / "config"
    let proj = makeDefaultProject(config)
    let records = defaultRecordsIn(config)
    seed(records)
    let sps = fx.mapSps()
    let other = fx.dir / "other-folder"
    createDir(other)
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var gen = 0
    let (xMore, yMore) = (500_480.0, 6_000_100.0)
    let (xShort, yShort) = (500_505.0, 6_000_125.0)
    proc zoom(f: FrameInfo) =
      var v = f.mapWindow.mapShown
      v.centre = mapPoint((xMore + xShort) / 2, (yMore + yShort) / 2)
      v.perPixel = 0.5
      f.showMapView(v)
    proc esc(f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    proc onFrame(f: FrameInfo) =
      if failed.len > 0:
        f.stop()
        return
      f.keepInMainWindow()
      inc wait
      if overdue(wait, 800, since):
        discard f.savePng(".scratch/fold-stored-fail.png")
        failed = "stage " & $stage & " did not happen (status \"" & f.core.mapFold.status &
          "\", gen " & $f.core.mapFold.generation & ", stored " & $f.markOf("map.fold stored") &
          ", layers " & $f.markOf("map.layers") & ", said " & $f.mapWindow.pointTexts & ")"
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
          next()
      of 1:
        if f.markOf("map.fold stored").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 2:
        if f.core.mapFold.finished:
          f.esc()
          next()
        elif wait == 1: f.click(f.markOf("map.fold stored").centre)
      of 3:
        if wait == 1: f.zoom()
        elif wait > 8 and f.nearColour(xMore, yMore, legendColour(1.0)) and
            f.nearColour(xShort, yShort, legendColour(0.25)):
          gen = f.core.mapFold.generation
          next()
      of 4:
        let at = f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(xShort, yShort))
        f.moveMouse(at)
        if f.says("recorded 1") and f.says("error 1.5") and f.says("inline 11"):
          next()
      of 5:
        if f.markOf("map.fold difference").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 6:
        if wait == 1: f.click(f.markOf("map.fold difference").centre)
        if wait > 4 and f.mapWindow.foldLegendTitle.len > 0 and
            "difference" in f.mapWindow.foldLegendTitle:
          f.esc()
          next()
      of 7:
        if wait == 1: f.zoom()
        elif wait > 6 and f.nearColour(xShort, yShort, ShortInk) and
            f.nearColour(xMore, yMore, MoreInk):
          next()
      of 8:
        let at = f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(xShort, yShort))
        f.moveMouse(at)
        if f.says("3 short of the plan") and f.says("error 1.5") and f.says("inline 11"):
          next()
      of 9:
        if f.markOf("map.fold along").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 10:
        if wait == 1:
          f.click(f.markOf("map.fold along").centre)
          f.typeText("80")
          f.pressKey(skEnter, true)
          f.pressKey(skEnter, false)
          f.apply Command(kind: ckBrowse, paths: @[other], quiet: true)
        elif wait == 8:
          f.click(f.markOf("map.layers").centre)
        elif wait > 16 and f.markOf("map.fold stored").size.x == 0 and
            f.core.mapFold.generation == gen and
            f.nearColour(xShort, yShort, ShortInk) and f.nearColour(xMore, yMore, MoreInk):
          # a write of the program's own, through its store thread: the copy is read again
          let access = f.core.recordsAccess
          doAssert access.link.send(jobRequest(access.store, clearShotsPayload())) != NoRequest
          next()
      of 11:
        if wait > 2 and f.core.mapFold.finished and f.core.mapFold.generation != gen:
          next()
          f.stop()
      else:
        f.stop()
    let code = run(RunOptions(openPaths: @[sps.s, sps.r], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), project: some(proj), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert stage == 12, "stopped at stage " & $stage

when isMainModule:
  main()
