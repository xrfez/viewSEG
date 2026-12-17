## The map draws a stored fold, not a count of the files.
##
## The survey (`mapSps` with its X file) gives the map's pre-plot fold; the test writes
## a stored grid of that very grid through a second connection, two bins recorded:
## one 3 short of the plan, one 2 more. Ticking Stored fold with the pre-plot ticked
## draws the survey's pre-plot. The recorded fold names the bin and its error; the
## difference is the survey's pre-plot fold less the stored fold ("3 short of the
## plan", "2 more than planned"). Another bin size lays another pre-plot grid: the
## difference is not drawn, a line says why, and the copy is not read again; the
## natural bin brings it back. Another connection's commit reads the copy again, and
## the map and the copy stay drawn every frame until the new read is in (broken once:
## the copy was dropped when the read began, and stage 7 found it gone). A clear of the
## shot table through the program's own store thread reads the copy again (broken
## once: only another connection's commit was reported, and stage 8 never saw a new
## generation). Clear drops the recorded bins. Last, Colour by is set to faults, sources,
## vertical in the Layers list. Then the program is started again on the same settings,
## with no file listed: Stored fold is still ticked and Colour by as left, and both read the
## store with nothing clicked (broken once: the settings file's tick was not read back; and
## once: Colour by's choices were never sent as settings). The reopened grid has no bins:
## Clear dropped them.
##
## With startup dispatch ahead of the held-survey check, the named SPS files were refused
## and stage 0 never got a map.
##
## Needs a display.

import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[foldjobs, geometry, state]
import viewSEG/core/app/[mapcounts, mapfold]
import viewSEG/core/store/db
import viewSEG/core/records/[schema, storeprotocol, storethread]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures, waiting]

proc centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc click(f: FrameInfo; p: Vec2) =
  f.moveMouse(p)
  f.pressMouse(p, true)
  f.pressMouse(p, false)

proc pick(f: FrameInfo; box, item: string; wait: int) =
  ## One step towards choosing `item` of the Layers list's `box`, opening what is shut.
  if wait mod 12 != 1: return
  for name in [item, box, "map.layers"]:
    if f.markOf(name).size.x > 0:
      f.click(f.markOf(name).centre)
      return

proc says(f: FrameInfo; text: string): bool =
  for line in f.mapWindow.pointTexts:
    if text in line: return true

proc binCentre(r: FoldResult; bin: int): (float64, float64) =
  ## Where bin `bin` of `r` is: its centre, as `binAt` places it.
  let (i, j) = (float64(bin div r.crosslines), float64(bin mod r.crosslines))
  let (ux, uy) = (sin(degToRad(r.azimuthDeg)), cos(degToRad(r.azimuthDeg)))
  (r.x0 + j * r.binAlong * ux + i * r.binAcross * uy,
    r.y0 + j * r.binAlong * uy - i * r.binAcross * ux)

proc seed(path: string; r: FoldResult; bins: openArray[(int, int64, float64)]): int64 =
  ## Writes `r`'s grid as the shown stored grid, with `bins` (bin, fold, error) occupied.
  var d = open(path, RecordsAppId, Migrations)
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('local', " &
    $r.x0 & ", " & $r.y0 & ", " & $r.azimuthDeg & ", " & $r.binAlong & ", " & $r.binAcross &
    ", " & $r.firstInline & ", " & $r.firstCrossline & ", " & $r.inlines & ", " &
    $r.crosslines & ", 1)"
  result = d.lastInsertRowId
  for (bin, fold, error) in bins:
    let (i, j) = (bin div r.crosslines, bin mod r.crosslines)
    d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold, error_fold) VALUES(" &
      $result & ", " & $(int64(r.firstInline) + i) & ", " & $(int64(r.firstCrossline) + j) &
      ", " & $fold & ", " & $error & ")"
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 4, shot_revision = 1, " &
    "grid_id = " & $result & ", shown_grid_id = " & $result
  d.close()

proc main*() =
  pollEveryMs = 20
  withFixtures fx:
    let config = fx.dir / "config"
    let proj = makeDefaultProject(config)
    let records = defaultRecordsIn(config)
    let sps = fx.mapSps()
    let xps = fx.mapXps()
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    var gen = 0
    var grid = 0'i64
    var plan: ref FoldResult = nil
    var (binShort, binMore) = (-1, -1)
    var (pShort, pMore) = (0'i32, 0'i32)
    proc at(bin: int): (float64, float64) = plan[].binCentre(bin)
    proc zoom(f: FrameInfo; bin: int) =
      var v = f.mapWindow.mapShown
      let (x, y) = at(bin)
      v.centre = mapPoint(x, y)
      v.perPixel = 0.5
      f.showMapView(v)
    proc hover(f: FrameInfo; bin: int) =
      let (x, y) = at(bin)
      f.moveMouse(f.mapWindow.mapShown.screenAt(f.mapWindow.mapPlot, mapPoint(x, y)))
    proc esc(f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false)
    proc layer(f: FrameInfo; kind: FoldKind) =
      var s = f.core.settings
      s.map.foldLayer = kind == fkPreplot
      s.map.foldActual = kind == fkActual
      s.map.foldDifference = kind == fkDifference
      f.apply Command(kind: ckSettings, settings: s)
    proc onFrame(f: FrameInfo) =
      if failed.len > 0:
        f.stop()
        return
      f.keepInMainWindow()
      inc wait
      if overdue(wait, 800, since):
        discard f.savePng(".scratch/fold-stored-fail.png")
        failed = "stage " & $stage & " did not happen (status \"" & f.core.mapFold.status &
          "\", note \"" & f.mapWindow.storedNote & "\", gen " & $f.core.mapFold.generation &
          ", legend \"" & f.mapWindow.foldLegendTitle & "\", said " & $f.mapWindow.pointTexts &
          ")"
        f.stop()
        return
      template next() =
        inc stage
        (wait, since) = (0, getMonoTime())
      proc due(): bool = wait == 1 or wait mod 12 == 0
      case stage
      of 0:
        if f.core.survey.findFile(sps.s) >= 0 and f.core.survey.findFile(sps.r) >= 0 and
            f.core.survey.findFile(xps) >= 0 and f.mapWindow.mapImagesDrawn > 0 and
            f.mapWindow.mapShown.isSet and f.markOf("map.layers").size.x > 0:
          f.layer(fkPreplot)
          next()
      of 1:
        let r = f.mapWindow.foldResult
        if f.mapWindow.foldStatus == fmReady and not r.isNil and r.kind == fkPreplot:
          plan = r
          for b in 0 ..< r.counts.len:
            if r.counts[b] >= 3 and (binShort < 0 or r.counts[b] > r.counts[binShort]):
              binShort = b
          for b in 0 ..< r.counts.len:
            if r.counts[b] > 0 and b != binShort and binMore < 0 and
                abs(b div r.crosslines - binShort div r.crosslines) > 2:
              binMore = b
          doAssert binShort >= 0 and binMore >= 0, "the pre-plot fold has too few bins"
          (pShort, pMore) = (r.counts[binShort], r.counts[binMore])
          grid = seed(records, r[], [(binShort, int64(pShort) - 3, 1.5),
            (binMore, int64(pMore) + 2, 0.0)])
          next()
      of 2:
        if f.markOf("map.fold stored").size.x > 0: next()
        elif due(): f.click(f.markOf("map.layers").centre)
      of 3:
        if f.core.mapFold.finished:
          f.esc()
          next()
        elif wait == 1: f.click(f.markOf("map.fold stored").centre)
      of 4:
        # the stored pre-plot is the survey's own layer
        if "pre-plot" in f.mapWindow.foldLegendTitle.toLowerAscii and
            f.core.mapFold.gridOf.id == grid:
          f.layer(fkActual)
          f.zoom(binShort)
          next()
      of 5:
        f.hover(binShort)
        if wait > 4 and f.says("recorded " & $(pShort - 3) & " at") and f.says("error 1.5"):
          f.layer(fkDifference)
          next()
      of 6:
        f.hover(binShort)
        if wait > 4 and f.says("3 short of the plan") and f.says("error 1.5") and
            "difference" in f.mapWindow.foldLegendTitle:
          f.zoom(binMore)
          next()
      of 7:
        f.hover(binMore)
        if wait > 4 and f.says("2 more than planned"):
          gen = f.core.mapFold.generation
          var s = f.core.settings
          s.map.foldAlong = plan.binAlong * 2
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 8:
        # another pre-plot grid: no difference, a line says why, the copy stays as read
        if wait > 4 and "not the grid of the pre-plot fold" in f.mapWindow.storedNote and
            f.mapWindow.foldLegendTitle.len == 0 and f.core.mapFold.generation == gen:
          var s = f.core.settings
          s.map.foldAlong = 0
          f.apply Command(kind: ckSettings, settings: s)
          next()
      of 9:
        if wait > 4 and "difference" in f.mapWindow.foldLegendTitle and
            f.mapWindow.storedNote.startsWith("Stored fold,"):
          gen = f.core.mapFold.generation
          var d = open(records, RecordsAppId, Migrations)
          d.exec "UPDATE job_bin SET fold = fold + 2 WHERE inline = " &
            $(int64(plan.firstInline) + binShort div plan.crosslines) & " AND crossline = " &
            $(int64(plan.firstCrossline) + binShort mod plan.crosslines)
          d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
          d.close()
          f.zoom(binShort)
          next()
      of 10:
        # read again: the copy and the map stay every frame until the new read is in
        if f.core.mapFold.tiles.isNil or f.mapWindow.foldLegendTitle.len == 0:
          failed = "stage 10: the stored fold went blank while it was read again"
        f.hover(binShort)
        if f.core.mapFold.generation != gen and f.says("1 short of the plan"):
          # a write of the program's own, through its store thread: the copy is read again
          gen = f.core.mapFold.generation
          let access = f.core.recordsAccess
          doAssert access.link.send(jobRequest(access.store, clearShotsPayload())) != NoRequest
          next()
      of 11:
        if wait > 2 and f.core.mapFold.finished and f.core.mapFold.generation != gen:
          next()
      of 12:
        if f.core.settings.map.colourBy == cbFaults: next()
        else: f.pick("map.colour by", "map.colour by faults", wait)
      of 13:
        if f.core.settings.map.colourSide == 1: next()
        else: f.pick("map.colour side", "map.colour side sources", wait)
      of 14:
        if f.core.settings.map.colourComponent == 1:
          next()
          f.stop()
        else: f.pick("map.colour component", "map.colour component 1", wait)
      else:
        f.stop()
    let code = run(RunOptions(openPaths: @[sps.s, sps.r, xps], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), persist: true, configDir: some(config),
      logDir: some(fx.dir / "logs"), project: some(proj), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert stage == 15, "stopped at stage " & $stage

    # Started again, with no file listed: both come back, and read the store unasked.
    stage = 0
    (wait, since) = (0, getMonoTime())
    proc reopened(f: FrameInfo) =
      if failed.len > 0:
        f.stop()
        return
      f.keepInMainWindow()
      inc wait
      let m = f.core.settings.map
      if overdue(wait, 800, since):
        discard f.savePng(".scratch/fold-stored-reopen-fail.png")
        failed = "reopened: stored " & $m.foldStored & ", colour by " & $m.colourBy &
          ", side " & $m.colourSide & ", component " & $m.colourComponent & ", status \"" &
          f.core.mapFold.status & "\", gen " & $f.core.mapFold.generation
        f.stop()
        return
      if m.foldStored and f.core.mapFold.finished and f.core.mapFold.hasGrid and
          f.core.mapCounts.readyFor(cbFaults, 1, 1):
        doAssert f.core.mapFold.gridOf.id == grid, "the reopened project read another grid"
        doAssert f.core.mapFold.tiles[].len == 0, "the reopened project read " &
          $f.core.mapFold.tiles[].len & " bins Clear dropped"
        doAssert f.core.sessions.len == 0, "a seismic file was open"
        stage = 1
        f.stop()
    let again = run(RunOptions(windowSize: (1600, 1000), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      project: some(proj), onFrame: reopened))
    doAssert again == 0, "the reopen's run() exit code " & $again
    doAssert failed.len == 0, failed
    doAssert stage == 1, "the reopen stopped at stage " & $stage

when isMainModule:
  main()
