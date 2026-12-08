## Stored fold bins (`readFoldTiles`, `app/mapfold`).
##
## A page is the shown grid, or the counted grid when none is shown. Pages of one
## bin continue from the cursor and do not repeat. A cursor of another revision is
## stale, as is one of another grid. A later page reads its own bins only, with the
## first page's scale. Before counts start the page is empty. A negative count, a bin outside
## the grid, and a grid of more than four million bins fail the read. Counts past
## 32 bits share one scale. Reopening the file
## reads the same bins. A fold read that names no store is refused. The copy the
## map draws is made on a job, places a bin where `binAt` looks, stays while the next
## layer is made; the difference waits for the pre-plot fold, is that less the stored
## fold on the same grid, and is not drawn on another grid or a scaled one.
##
## Seen to fail: with the negative check left out, the negative read raised nothing
## (`expected raising 'StoreError'`). With `counts_started` not read, `empty` failed
## `state == cpEmpty` ("no counts yet gave bins"). With the cursor's revision not
## compared, `stale` failed `state == cpStale` ("a stale cursor was followed"). With
## the cell cap left out, the 3000×2000 read raised nothing. With `grid_id` read
## instead of `shown_grid_id`, `shown` failed `first.grid.id == shown` ("shown gave
## the counted grid"). With a raw `int32` cast, `scale` raised `RangeDefect`
## (5000000000 notin int32). With the outside-grid check left out, that read raised
## nothing. With no store check, `noStore` answered "the store thread has stopped",
## not a refusal. With every page checking the whole grid again, `laterPages` raised
## "a stored fold count is negative" on its second page; with the scale's bound left
## out, its third page raised `RangeDefect`; with the cursor's grid not compared, "a
## cursor of another grid was followed".

import std/[math, options, os, strutils]
import viewSEG/core/inbox
import viewSEG/core/store/db
import viewSEG/core/app/mapfold
import viewSEG/core/app/foldcopy
import viewSEG/core/[foldgrid, foldjobs, jobs]
import utils/waiting
import viewSEG/core/records/[foldread, jobcountread, schema, storeprotocol, storethread]

proc tempFolder(): string =
  result = getTempDir() / ("tfoldread-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc addGrid(d: Database; x0, y0, az, along, across, firstI, firstX: float64;
    ni, nc: int): int64 =
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('local', " &
    $x0 & ", " & $y0 & ", " & $az & ", " & $along & ", " & $across & ", " &
    $firstI & ", " & $firstX & ", " & $ni & ", " & $nc & ", 1)"
  d.lastInsertRowId

proc addBin(d: Database; grid, inline, crossline, fold: int64; error: float64) =
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold, error_fold) VALUES(" &
    $grid & ", " & $inline & ", " & $crossline & ", " & $fold & ", " & $error & ")"

proc start(d: Database; counted, shown: int64; rev = 2'i64) =
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = " & $rev &
    ", shot_revision = 1, grid_id = " & $counted & ", shown_grid_id = " & $shown

proc pump(box: var Inbox; c: var MapFold; th: StoreThread; store: StoreId): bool =
  var msgs: seq[Msg] = @[]
  for _ in 0 ..< 200:
    box.drainInto(msgs)
    for m in msgs.mitems:
      if m.kind == mkRecordsPage: discard c.take(m.recAnswer)
    msgs.setLen 0
    c.follow(th, store, true)
    if c.finished or c.failed.len > 0: return true
    sleep(20)
  false

proc main*() =
  let dir = tempFolder()
  try:
    block pages:
      var d = open(dir / "fold.vsdb", RecordsAppId, Migrations)
      let counted = d.addGrid(0, 0, 0, 10, 10, 1, 1, 2, 2)
      d.addBin(counted, 1, 1, 9, 0)
      let shown = d.addGrid(1000, 2000, 0, 10, 20, 10, 20, 3, 3)
      d.addBin(shown, 10, 20, 1, 0.25)
      d.addBin(shown, 11, 21, 4, 1.5)
      d.start(counted, shown)
      let first = d.readFoldTiles(FoldTileAsk(limit: 1))
      doAssert first.state == cpPage and first.rows.len == 1, "a page of one bin gave " &
        $first.rows.len
      doAssert first.grid.id == shown, "shown gave the counted grid"
      doAssert first.rows[0].fold == 1 and first.rows[0].inline == 0 and
        first.rows[0].crossline == 0, "the first bin was not survey 10, 20"
      doAssert first.next.isSome, "a full page had no cursor"
      let second = d.readFoldTiles(FoldTileAsk(limit: 1, after: first.next.get))
      doAssert second.state == cpPage and second.rows.len == 1 and second.next.isNone,
        "the second page was not the last bin"
      doAssert second.rows[0].fold == 4 and second.rows[0].inline == 1 and
        second.rows[0].crossline == 1, "the second bin was not survey 11, 21"
      d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
      doAssert d.readFoldTiles(FoldTileAsk(limit: 1, after: first.next.get)).state == cpStale,
        "a stale cursor was followed"
      d.exec "UPDATE job_meta SET counts_started = 0"
      doAssert d.readFoldTiles(FoldTileAsk()).state == cpEmpty, "no counts yet gave bins"
      d.exec "UPDATE job_meta SET counts_started = 1, shown_grid_id = NULL"
      let countedPage = d.readFoldTiles(FoldTileAsk())
      doAssert countedPage.grid.id == counted and countedPage.rows.len == 1 and
        countedPage.rows[0].fold == 9, "with no shown grid the counted grid was not read"
      d.close()
      d = open(dir / "fold.vsdb", RecordsAppId, Migrations)
      d.exec "UPDATE job_meta SET shown_grid_id = " & $shown
      let again = d.readFoldTiles(FoldTileAsk())
      doAssert again.rows.len == 2 and again.rows[0].fold == 1 and again.rows[1].fold == 4,
        "reopening did not read the same bins"
      d.close()

    block laterPages:
      # A later page reads only its own bins, with the first page's scale: a count
      # changed past it at the same revision is met on its own page, not before.
      var d = open(dir / "later.vsdb", RecordsAppId, Migrations)
      let g = d.addGrid(0, 0, 0, 5, 5, 0, 0, 2, 3)
      for i in 0 .. 1:
        for j in 0 .. 2: d.addBin(g, i, j, 1 + i * 3 + j, 0)
      d.start(g, g, 1)
      let one = d.readFoldTiles(FoldTileAsk(limit: 2))
      doAssert one.rows.len == 2 and one.next.isSome and one.next.get.scale == 1
      d.exec "UPDATE job_bin SET fold = -1 WHERE inline = 1 AND crossline = 2"
      let two = d.readFoldTiles(FoldTileAsk(limit: 2, after: one.next.get))
      doAssert two.state == cpPage and two.rows.len == 2 and two.rows[1].fold == 4,
        "a later page checked the whole grid again"
      doAssertRaises StoreError:
        discard d.readFoldTiles(FoldTileAsk(limit: 2, after: two.next.get))
      d.exec "UPDATE job_bin SET fold = 5000000000 WHERE inline = 1 AND crossline = 2"
      let three = d.readFoldTiles(FoldTileAsk(limit: 2, after: two.next.get))
      doAssert three.state == cpStale and three.rows.len == 0,
        "a count past the first page's scale was not read again"
      var other = one.next.get
      other.grid = g + 1
      doAssert d.readFoldTiles(FoldTileAsk(limit: 2, after: other)).state == cpStale,
        "a cursor of another grid was followed"
      d.close()

    block bad:
      var d = open(dir / "bad.vsdb", RecordsAppId, Migrations)
      let g = d.addGrid(0, 0, 0, 5, 5, 0, 0, 2, 2)
      d.addBin(g, 0, 0, -1, 0)
      d.start(g, g, 1)
      doAssertRaises StoreError:
        discard d.readFoldTiles(FoldTileAsk())
      d.exec "DELETE FROM job_bin"
      d.addBin(g, 9, 0, 1, 0)
      doAssertRaises StoreError:
        discard d.readFoldTiles(FoldTileAsk())
      let huge = d.addGrid(0, 0, 0, 5, 5, 0, 0, 3000, 2000)
      d.exec "UPDATE job_meta SET shown_grid_id = " & $huge
      doAssertRaises StoreError:
        discard d.readFoldTiles(FoldTileAsk())
      d.close()

    block scale:
      var d = open(dir / "scale.vsdb", RecordsAppId, Migrations)
      let g = d.addGrid(0, 0, 0, 5, 5, 0, 0, 1, 1)
      d.addBin(g, 0, 0, 5_000_000_000, 0)
      d.start(g, g, 1)
      let page = d.readFoldTiles(FoldTileAsk())
      doAssert page.grid.scale > 1, "a count past 32 bits was not scaled"
      doAssert page.rows[0].fold == int32(5_000_000_000'i64 div page.grid.scale)
      var plan = new FoldResult
      plan[] = FoldResult(ok: true, kind: fkPreplot, binAlong: 5, binAcross: 5, inlines: 1,
        crosslines: 1, counts: @[1'i32])
      doAssert "divided by" in differenceWhy(page.grid, plan, ""),
        "a scaled grid was given a difference with an unscaled pre-plot fold"
      d.close()

    block noStore:
      let gone = StoreThread().ask(foldTileRequest(NoStore, FoldTileAsk()), 1_000)
      doAssert gone.kind == akFailed and gone.why.startsWith("refused: "), gone.why

    block drawn:
      var d = open(dir / "draw.vsdb", RecordsAppId, Migrations)
      let g = d.addGrid(1000, 2000, 0, 10, 20, 10, 20, 3, 3)
      d.addBin(g, 11, 21, 4, 1.5)
      d.start(g, g, 3)
      d.close()
      var box = initInbox()
      let th = newStoreThread(box.poster())
      let project = th.openStore(dir / "draw.vsdb", skProject)
      var c = MapFold()
      doAssert pump(box, c, th, project), "the stored fold was not read"
      doAssert c.finished, c.failed
      let jobs = initJobs()
      var v = StoredFold()
      v.follow(jobs, c, true, fkActual, 0)
      doAssert v.running != NoJob and v.shown.isNil, "the map was made on the caller's thread"
      doAssert waitUntil((v.follow(jobs, c, true, fkActual, 0); not v.shown.isNil)),
        "the stored map was not made: " & v.failed
      let actual = v.shown
      doAssert actual.ok and actual.kind == fkActual
      let (i, j) = (1.0, 1.0)
      let (x, y) = (actual.x0 + j * actual.binAlong * sin(degToRad(actual.azimuthDeg)) +
        i * actual.binAcross * cos(degToRad(actual.azimuthDeg)),
        actual.y0 + j * actual.binAlong * cos(degToRad(actual.azimuthDeg)) -
        i * actual.binAcross * sin(degToRad(actual.azimuthDeg)))
      let bin = actual[].binAt(x, y)
      doAssert bin == 1 * 3 + 1, "binAt does not find the stored bin " & $bin
      doAssert actual.counts[bin] == 4 and actual.planned.len == 0
      doAssert actual[].foldText(bin) == "recorded 4 at inline 11, crossline 21"
      doAssert v.errorText(bin) == " (error 1.5)" and v.errorText(0) == ""
      doAssert actual.levels.len > 0 and actual.levels[0].factor == 1
      # the planned fold is the survey's pre-plot fold, on the same grid
      var plan = new FoldResult
      plan[] = FoldResult(ok: true, kind: fkPreplot, x0: 1000, y0: 2000, binAlong: 10,
        binAcross: 20, firstInline: 10, firstCrossline: 20, inlines: 3, crosslines: 3,
        counts: newSeq[int32](9))
      plan.counts[bin] = 1
      plan.counts[0] = 2
      v.follow(jobs, c, true, fkDifference, 0, nil, 0, "")
      doAssert v.running == NoJob and v.shown == actual and v.why == "",
        "the difference did not wait for the pre-plot fold"
      v.follow(jobs, c, true, fkDifference, 0, plan, 1, "")
      doAssert v.running != NoJob and v.shown == actual,
        "the map drawn did not stay while the next was made"
      doAssert waitUntil((v.follow(jobs, c, true, fkDifference, 0, plan, 1, "");
        v.shown.kind == fkDifference))
      let diff = v.shown
      doAssert diff.counts[bin] == -3, "difference was not planned less recorded"
      doAssert diff.counts[0] == 2, "a bin with no stored fold was not short of its plan"
      doAssert "short of the plan" notin diff[].foldText(bin)
      doAssert "more than planned" in diff[].foldText(bin)
      var other = new FoldResult
      other[] = plan[]
      other.binAlong = 12.5
      v.follow(jobs, c, true, fkDifference, 0, other, 2, "")
      doAssert v.shown.isNil and "not the grid of the pre-plot fold" in v.why,
        "a difference was drawn on another grid: " & v.why
      v.follow(jobs, c, true, fkDifference, 0, nil, 3, "The survey has no relation records.")
      doAssert v.shown.isNil and "no relation records" in v.why
      v.follow(jobs, c, false, fkDifference, 0)
      doAssert v.shown.isNil, "turned off, the stored map stayed"
      doAssert jobs.stop()
      doAssert th.stop()

    echo "tfoldread: ok"
  finally:
    removeDir(dir)

when isMainModule:
  main()
