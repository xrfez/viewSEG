## Pages of the stored job counts (`core/records/jobcountread`), read directly and
## through the store thread (`rqJobCountRead`).
##
## Before counts start the page is empty and says so. Receivers sorted by missing
## come with tied values in row-id order, and pages of one row read through the
## cursor give the same rows as one large page, none twice. The shot summary counts
## valid shots only, in every figure: rows, traces, faults and RMS, and the expected,
## loaded and missing counts of those with both measured. It gives the missing
## percentage of the summed opportunities and the RMS mean of the summed RMS over the
## summed count. An invalid shot has no missing count and is left out of the summary
## (it stays in the page). With no valid opportunity and no RMS count the
## percentage and the mean are NaN. A component group reads its own quality figures
## (an unmeasured group is none) and the row's missing figures. A cursor of an older
## revision reads nothing and says stale. The CSV of pages equals the CSV of one
## page. Counts past 32 bits are exact; a sum past 64 bits fails the read. A travel
## copy reads back the same page. Through the store thread the page is the same; the
## user's own database, a store that is not open and a bad component are refused.
##
## A station page groups valid shots at one source station (a reshot's RMS is the
## summed RMS over the summed count; an invalid shot is left out) and keeps one row
## per receiver, including a component the station has no part for. Pages of one
## station continue from the cursor. A cursor of another revision, and a read before
## counts start, give no rows. A component outside -1..3 is refused.
##
## Seen to fail: with the tie-break by row id left out of the order and the cursor
## (`orderSql`), `tiedSort` skipped the tied row (read 1, 2, 4). With the cursor's
## revision not compared, `stale` read a page ("a stale cursor was followed"). With
## `counts_started` not read, `empty` gave rows. With the shot's validity left out of
## the missing count, `summary` added the invalid shot (40 expected became 60). With
## the summary not filtered on validity, `validShotsOnly` added the void shot's traces
## (0 became 9). With `summaryOnly` still reading a page, the summary-only read gave
## rows (0 became 4). With
## the user's database not refused in `countReadTurn`, `storePath` read its (empty)
## counts. With the component not checked in `whyInvalid`, `storePath`'s bad component
## reached the thread and was answered with the thread's words, not refused at once.
## With the component not checked in `readJobCounts`, `component` raised nothing.
## With a zero count divided anyway, `pooledSnr` said "a zero count has a mean".
## With an unmeasured row's none unwrapped, it raised UnpackDefect. With a station's
## SNR not summed, it said "weights were averaged, not summed". With the summary's
## SNR read from every shot, it said "the summary counted an invalid or unmeasured
## shot" (-60 over 7). With "not measured" left out, the cell was "nan". With the
## CSV mean written raw, the blank field was "nan".
## Pooling nonpositive counts and their balances changed the measured source station's SNR.
## Leaving either SNR error out of rowOf lost its fractional value on the negative-mean shot.
## Using the signed mean changed the tab's 10.5 dB mean error.

import std/[math, options, os, strutils]
import viewSEG/core/inbox
import viewSEG/core/store/db
import viewSEG/core/records/[jobcountread, schema, storeprotocol, storethread]
import viewSEG/view/jobcountwords

const
  T1 = 1_700_000_000_000_001'i64
  T2 = 1_700_000_000_000_002'i64
  T3 = 1_700_000_000_000_003'i64
  T4 = 1_700_000_000_000_004'i64

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountread-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc seed(d: Database) =
  ## Four receivers (missing 3, 0, 3 and unmeasured) and four shots (valid missing 5,
  ## invalid, valid missing 0, valid unmeasured), with RMS on two shots and component
  ## figures on the first receiver.
  d.exec "INSERT INTO job_receiver(id, line, point, expected_sources, loaded_sources, " &
    "traces, fault_spiky, error_loaded) VALUES" &
    "(1, 10, 1, 10, 7, 5000000000, 1, 0.5), (2, 10, 2, 10, 10, 6000000000, 0, NULL), " &
    "(3, 10, 3, 10, 7, 0, 0, NULL), (4, 10, 4, NULL, NULL, NULL, NULL, NULL)"
  d.exec "INSERT INTO job_receiver_part(receiver_id, component, traces, fault_spiky, " &
    "rms_sum, rms_count) VALUES(1, 1, 4, 2, 8.0, 4)"
  d.exec "INSERT INTO job_source(id, time_utc_us, source_line, shot_point, valid, " &
    "status_text, status_known, source_type, source_id, expected_receivers, " &
    "loaded_receivers, rms_sum, rms_count) VALUES" &
    "(1, " & $T1 & ", 5, 1, 1, 'ok', 1, '', '', 20, 15, 10.0, 1), " &
    "(2, " & $T2 & ", 5, 2, 0, 'void, \"bad\"', 1, '', '', 20, 0, NULL, NULL), " &
    "(3, " & $T3 & ", 5, 3, 1, 'ok', 1, '', '', 20, 20, 2.0, 4), " &
    "(4, " & $T4 & ", NULL, NULL, 1, '', 0, '', '', NULL, NULL, NULL, NULL)"
  d.exec "UPDATE job_meta SET counts_started = 1, count_revision = 7, shot_revision = 3"

proc allPages(d: Database; ask: CountAsk): seq[CountRow] =
  ## Every row, read a page at a time through the cursor.
  var a = ask
  while true:
    let page = d.readJobCounts(a)
    doAssert page.state == cpPage, $page.state
    result.add page.rows
    if page.next.isNone: break
    a.after = page.next.get

proc csvOf(side: CountSide; rows: openArray[CountRow]): string =
  result = csvHeader(side) & "\n"
  for r in rows: result.add csvLine(side, r) & "\n"

proc ids(rows: openArray[CountRow]): seq[int64] =
  for r in rows: result.add r.id

proc main*() =
  let dir = tempFolder()
  try:
    var d = open(dir / "j.vsdb", RecordsAppId, Migrations)

    block empty:
      d.exec "INSERT INTO job_receiver(line, point, expected_sources, loaded_sources) " &
        "VALUES(1, 1, 5, 1)"
      let page = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll))
      doAssert page.state == cpEmpty and page.rows.len == 0, "no counts yet gave rows"
      d.exec "DELETE FROM job_receiver"

    d.seed()

    block tiedSort:
      let ask = CountAsk(side: cnReceivers, rows: crAll, sort: byMissing, limit: 1)
      let rows = d.allPages(ask)
      doAssert rows.ids == @[1'i64, 3, 2, 4], $rows.ids
      var big = ask
      big.limit = 100
      doAssert d.readJobCounts(big).rows.ids == rows.ids, "a row came twice"
      let missing = d.allPages(CountAsk(side: cnReceivers, rows: crMissing, limit: 1))
      doAssert missing.ids == @[1'i64, 3], "positive missing only, by station: " & $missing.ids
      doAssert missing[0].missing == some(3'i64) and missing[0].errorLoaded == some(0.5)
      doAssert rows[3].missing.isNone and rows[3].expected.isNone, "unmeasured became a number"
      let byTime = d.allPages(CountAsk(side: cnSources, rows: crAll, limit: 3))
      doAssert byTime.ids == @[1'i64, 2, 3, 4], $byTime.ids

    block summary:
      let page = d.readJobCounts(CountAsk(side: cnSources, rows: crAll))
      let s = page.summary.get
      doAssert s.rows == 3 and s.expected == 40 and s.loaded == 35 and s.missing == 5, $s
      doAssert abs(s.missingPercent - 12.5) < 1e-12, $s.missingPercent
      doAssert abs(rmsMean(s.rmsSum, s.rmsCount) - 2.4) < 1e-12, "a mean of means"
      doAssert page.rows[1].missing.isNone and not page.rows[1].valid, "an invalid shot missed"
      doAssert page.rows[3].line.isNaN and page.rows[3].missing.isNone
      doAssert page.revision == CountRevision(counts: 7, shots: 3), $page.revision
      var later = CountAsk(side: cnSources, rows: crAll, limit: 1)
      later.after = d.readJobCounts(later).next.get
      doAssert d.readJobCounts(later).summary.isNone, "a later page carried a summary"
      let only = d.readJobCounts(CountAsk(side: cnSources, rows: crAll, summaryOnly: true))
      doAssert only.state == cpPage and only.rows.len == 0 and only.next.isNone and
        only.summary.get.rows == 3, "a summary-only read gave rows: " & $only.rows.len

    block validShotsOnly:
      ## A void shot with traces, faults and RMS, beside a valid shot: the summary
      ## leaves the void shot out of every figure; the page still lists it.
      d.exec "UPDATE job_source SET traces = 9, unusable = 4, fault_spiky = 3, " &
        "rms_sum = 100.0, rms_count = 2 WHERE id = 2"
      let s = d.readJobCounts(CountAsk(side: cnSources, rows: crAll)).summary.get
      doAssert s.rows == 3, "the void shot was counted: " & $s.rows
      doAssert s.traces == 0 and s.unusable == 0 and s.faults[cfSpiky] == 0, $s
      doAssert s.rmsCount == 5 and abs(s.rmsSum - 12.0) < 1e-12, $s
      doAssert s.expected == 40 and s.loaded == 35 and s.missing == 5, $s
      let page = d.readJobCounts(CountAsk(side: cnSources, rows: crAll))
      doAssert page.rows.len == 4 and not page.rows[1].valid and
        page.rows[1].traces == some(9'i64), "the page dropped the void shot"
      d.exec "UPDATE job_source SET traces = NULL, unusable = NULL, fault_spiky = NULL, " &
        "rms_sum = NULL, rms_count = NULL WHERE id = 2"

    block zeroDenominator:
      d.exec "UPDATE job_source SET valid = 0"
      let s = d.readJobCounts(CountAsk(side: cnSources, rows: crAll)).summary.get
      doAssert s.expected == 0 and s.missingPercent.isNaN, $s
      let none = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, component: 3))
      doAssert rmsMean(none.summary.get.rmsSum, none.summary.get.rmsCount).isNaN
      doAssert none.rows[0].rmsMean.isNaN
      d.exec "UPDATE job_source SET valid = 1 WHERE id <> 2"

    block component:
      let one = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, component: 1))
      doAssert one.rows[0].traces == some(4'i64) and one.rows[0].faults[cfSpiky] == some(2'i64)
      doAssert one.rows[0].rmsMean == 2.0 and one.rows[0].missing == some(3'i64)
      doAssert one.rows[1].traces.isNone, "an unmeasured group read as a number"
      let zero = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, component: 0))
      doAssert zero.rows[0].traces.isNone and zero.rows[0].expected == some(10'i64)
      doAssertRaises ValueError:
        discard d.readJobCounts(CountAsk(component: 4))

    block stale:
      let first = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, limit: 2))
      d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
      var next = CountAsk(side: cnReceivers, rows: crAll, limit: 2)
      next.after = first.next.get
      let page = d.readJobCounts(next)
      doAssert page.state == cpStale and page.rows.len == 0, "a stale cursor was followed"
      doAssert page.revision.counts == 8
      doAssert d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll)).rows.len == 4

    block csvParity:
      for side in CountSide:
        let ask = CountAsk(side: side, rows: crAll, sort: byFaults, limit: 1)
        var big = ask
        big.limit = MaxCountPage
        let paged = csvOf(side, d.allPages(ask))
        doAssert paged == csvOf(side, d.readJobCounts(big).rows), paged
        let lines = paged.strip.splitLines
        doAssert lines.len == 5
      let shots = csvOf(cnSources, d.allPages(CountAsk(side: cnSources, rows: crAll)))
      doAssert "\"void, \"\"bad\"\"\"" in shots, shots

    block wide:
      let page = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll))
      doAssert page.rows[0].traces == some(5_000_000_000'i64)
      doAssert page.summary.get.traces == 11_000_000_000'i64, $page.summary.get.traces
      d.exec "UPDATE job_receiver SET traces = 9223372036854775000 WHERE id IN (1, 2)"
      doAssertRaises StoreError:
        discard d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll))
      d.exec "UPDATE job_receiver SET traces = 5000000000 WHERE id = 1"
      d.exec "UPDATE job_receiver SET traces = 6000000000 WHERE id = 2"

    block travelCopy:
      let copy = dir / "copy.vsdb"
      d.backupTo(copy)
      var c = open(copy, RecordsAppId, Migrations, dmReadOnly)
      for side in CountSide:
        let ask = CountAsk(side: side, rows: crAll, limit: 2)
        let here = d.readJobCounts(ask)
        let there = c.readJobCounts(ask)
        doAssert there.revision == here.revision and
          csvOf(side, there.rows) == csvOf(side, here.rows), "the copy reads another page"
      c.close()
    block stationAttrs:
      ## Two valid shots and one invalid at one source station: the mean is the summed
      ## RMS over the summed count, and the invalid shot is left out. A page of one
      ## receiver continues from the cursor. A cursor of another revision, and a read
      ## before counts start, give no rows. A component outside -1..3 is refused.
      d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
        "status_text, status_known, source_type, source_id, rms_sum, rms_count, " &
        "fault_spiky) VALUES" &
        "(9001, 9, 9, 1, '', 0, '', '', 10.0, 1, 3), " &
        "(9002, 9, 9, 1, '', 0, '', '', 2.0, 4, 1), " &
        "(9003, 9, 9, 0, '', 0, '', '', 100.0, 1, 50)"
      let shots = d.readStationAttrs(AttrAsk(side: cnSources))
      doAssert shots.state == cpPage, $shots.state
      var at99 = false
      for row in shots.rows:
        if row.line == 9 and row.point == 9:
          at99 = true
          doAssert row.shots == 2, "the invalid shot was counted: " & $row.shots
          doAssert row.rmsCount == some(5'i64) and abs(row.rmsSum.get - 12.0) < 1e-9,
            "mean would not be 2.4: " & $row.rmsSum & " / " & $row.rmsCount
          doAssert row.faults[cfSpiky] == some(4'i64), $row.faults[cfSpiky]
      doAssert at99, "station 9, 9 was left out"
      let grouped = d.readStationAttrs(AttrAsk(side: cnReceivers, component: 1))
      doAssert grouped.rows.len == 4, "a component read collapsed the stations: " &
        $grouped.rows.len
      doAssert grouped.rows[0].faults[cfSpiky] == some(2'i64)
      doAssert grouped.rows[1].faults[cfSpiky].isNone, "a missing component became a number"
      var ask = AttrAsk(side: cnReceivers, limit: 1)
      var n = 0
      var last = -1.0
      while true:
        let page = d.readStationAttrs(ask)
        doAssert page.state == cpPage and page.rows.len == 1, $page.state
        doAssert page.rows[0].point > last, "the cursor repeated a station"
        last = page.rows[0].point
        inc n
        if page.next.isNone: break
        ask.after = page.next.get
      doAssert n == 4, "a page of one receiver gave " & $n
      let first = d.readStationAttrs(AttrAsk(side: cnReceivers, limit: 1))
      d.exec "UPDATE job_meta SET count_revision = count_revision + 1"
      doAssert d.readStationAttrs(AttrAsk(side: cnReceivers, limit: 1,
        after: first.next.get)).state == cpStale, "a stale cursor was followed"
      d.exec "UPDATE job_meta SET counts_started = 0"
      doAssert d.readStationAttrs(AttrAsk(side: cnReceivers)).state == cpEmpty,
        "no counts yet gave stations"
      d.exec "UPDATE job_meta SET counts_started = 1"
      doAssertRaises ValueError:
        discard d.readStationAttrs(AttrAsk(component: 4))
      d.exec "DELETE FROM job_source WHERE time_utc_us IN (9001, 9002, 9003)"

    block pooledSnr:
      ## -80 dB and 0 dB, plus an unmeasured shot, at one source station: the mean
      ## is the summed dB over the two measured units (-40). An invalid shot's dB
      ## is left out. A second station weighs one unit of -80 dB and three of 0 dB
      ## as -20, not the mean of the two shot means. A zero count is not a mean.
      let quiet = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll)).summary.get
      doAssert quiet.snrSum == 0.0 and quiet.snrCount == 0 and
        snrMean(quiet.snrSum, quiet.snrCount).isNaN
      doAssert snrMean(-80.0, 0).isNaN, "a zero count has a mean"
      doAssert "Mean SNR: not measured" in qualityTotalsLine(cnReceivers, quiet),
        qualityTotalsLine(cnReceivers, quiet)
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = -80.0, snr_count = 1, error_snr_sum = 0.5, error_snr_count = 0.125 " &
        "WHERE id = 1"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = 100.0, snr_count = 1 WHERE id = 2"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = 0.0, snr_count = 1, error_snr_sum = 0, error_snr_count = 0 WHERE id = 3"
      d.exec "UPDATE job_source SET source_line = 8, shot_point = 8, " &
        "snr_sum = NULL, snr_count = NULL WHERE id = 4"
      d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
        "status_text, status_known, source_type, source_id, snr_sum, snr_count) VALUES" &
        "(9101, 7, 7, 1, '', 0, '', '', -80.0, 1), (9102, 7, 7, 1, '', 0, '', '', 0.0, 3)"
      let page = d.readJobCounts(CountAsk(side: cnSources, rows: crAll))
      let measured = page.rows[2]
      doAssert measured.id == 1 and measured.snrMean == -80.0
      doAssert measured.errorSnrSum == some(0.5), "negative-mean shot lost its 0.5 dB sum error"
      doAssert measured.errorSnrCount == some(0.125),
        "negative-mean shot lost its 0.125 measured-unit count error"
      let meanError = meanSnrErrorCell(measured)
      doAssert meanError == "10.5", "negative-mean shot expected 10.5 dB mean error, got " & meanError
      let s = page.summary.get
      doAssert s.snrCount == 6 and abs(s.snrSum - (-160.0)) < 1e-9,
        "the summary counted an invalid or unmeasured shot: " & $s.snrSum & " / " & $s.snrCount
      var sum = 0.0
      var n = 0'i64
      for r in d.allPages(CountAsk(side: cnSources, rows: crAll, limit: 1)):
        if r.valid and r.snrCount.isSome and r.snrCount.get > 0:
          sum += r.snrSum.get
          n += r.snrCount.get
      doAssert n == 6 and abs(sum / float64(n) - snrMean(s.snrSum, s.snrCount)) < 1e-12,
        "pages do not pool to the summary: " & $sum & " / " & $n
      var unmeasured = false
      let names = csvHeader(cnSources).split(',')
      doAssert names[^5..^1] == @["snrSum", "snrCount", "snrMean", "errorSnrSum",
        "errorSnrCount"], $names
      for r in page.rows:
        if r.id == 4:
          unmeasured = true
          doAssert r.snrMean.isNaN, "an unmeasured shot has a mean"
          doAssert meanSnrCell(r) == "not measured", meanSnrCell(r)
          let cells = csvLine(cnSources, r).split(',')
          doAssert cells[names.find("snrMean")] == "" and cells[names.find("snrSum")] == "",
            csvLine(cnSources, r)
      doAssert unmeasured, "the unmeasured shot was left out of the page"
      let stations = d.readStationAttrs(AttrAsk(side: cnSources))
      var at88, at77 = false
      for row in stations.rows:
        if row.line == 8 and row.point == 8:
          at88 = true
          doAssert row.shots == 3, "the invalid shot was counted: " & $row.shots
          doAssert row.snrCount == some(2'i64) and abs(row.snrSum.get - (-80.0)) < 1e-9,
            "pooling: -80 and 0 dB plus an unmeasured shot give -40 dB over two, got " &
            $row.snrSum & " / " & $row.snrCount
        elif row.line == 7 and row.point == 7:
          at77 = true
          doAssert row.snrCount == some(4'i64) and abs(row.snrSum.get - (-80.0)) < 1e-9,
            "weights were averaged, not summed: " & $row.snrSum & " / " & $row.snrCount
      doAssert at88 and at77, "a source station was left out"
      d.exec "UPDATE job_receiver SET snr_sum = 0, snr_count = 0 WHERE id = 3"
      d.exec "UPDATE job_receiver_part SET snr_sum = -6.0, snr_count = 2 " &
        "WHERE receiver_id = 1 AND component = 1"
      let none = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll))
      doAssert none.rows[2].snrMean.isNaN, "a zero count has a mean"
      let grouped = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll, component: 1))
      doAssert abs(grouped.rows[0].snrMean - (-3.0)) < 1e-12, "a component read the wrong SNR"
      doAssert grouped.rows[1].snrMean.isNaN, "an unmeasured group has a mean"
      d.exec "UPDATE job_source SET source_line = 5, shot_point = 1, snr_sum = NULL, " &
        "snr_count = NULL, error_snr_sum = NULL, error_snr_count = NULL WHERE id = 1"
      d.exec "UPDATE job_source SET source_line = 5, shot_point = 2, snr_sum = NULL, " &
        "snr_count = NULL WHERE id = 2"
      d.exec "UPDATE job_source SET source_line = 5, shot_point = 3, snr_sum = NULL, " &
        "snr_count = NULL, error_snr_sum = NULL, error_snr_count = NULL WHERE id = 3"
      d.exec "UPDATE job_source SET source_line = NULL, shot_point = NULL WHERE id = 4"
      d.exec "DELETE FROM job_source WHERE time_utc_us IN (9101, 9102)"
      d.exec "UPDATE job_receiver SET snr_sum = NULL, snr_count = NULL WHERE id = 3"

    block unmeasuredSourceBalances:
      d.exec """
INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, status_text, status_known,
  source_type, source_id, snr_sum, snr_count, error_snr_sum, error_snr_count) VALUES
  (9103, 6, 6, 1, '', 0, '', '', -8, 1, 1.5, 0.25),
  (9104, 6, 6, 1, '', 0, '', '', 1.25, -1, 2.5, 0.75),
  (9105, 6, 6, 1, '', 0, '', '', 13, 0, 7, 1.5);
INSERT INTO job_source_part(source_id, component, snr_sum, snr_count, error_snr_sum,
  error_snr_count)
  SELECT id, 1, snr_sum, snr_count, error_snr_sum, error_snr_count FROM job_source
  WHERE time_utc_us BETWEEN 9103 AND 9105;
"""
      for component in [-1, 1]:
        let stations = d.readStationAttrs(AttrAsk(side: cnSources, component: component))
        let station = stations.rows[^1]
        doAssert station.line == 6 and station.point == 6 and station.shots == 3
        doAssert station.snrSum == some(-8.0) and station.snrCount == some(1'i64) and
          station.errorSnrSum == some(1.5) and station.errorSnrCount == some(0.25),
          "unmeasured source balances changed the station SNR: " & $station
        let page = d.readJobCounts(CountAsk(side: cnSources, rows: crAll, component: component))
        let unmeasured = page.rows[1]
        doAssert unmeasured.snrSum == some(1.25) and unmeasured.snrCount == some(-1'i64)
        doAssert csvLine(cnSources, unmeasured).endsWith(",1.25,-1,,2.5,0.75"),
          "CSV lost an unmeasured shot's stored SNR balances: " & csvLine(cnSources, unmeasured)
        let s = page.summary.get
        doAssert s.snrSum == -8.0 and s.snrCount == 1,
          "unmeasured source balances changed the summary SNR: " & $s

    d.close()

    block storePath:
      var box = initInbox()
      let th = newStoreThread(box.poster())
      let project = th.openStore(dir / "j.vsdb", skProject)
      let user = th.openStore(dir / "user.vsdb", skUser)
      let ask = CountAsk(side: cnSources, rows: crMissing)
      let got = th.ask(jobCountReadRequest(project, ask), 10_000)
      doAssert got.kind == akOk, got.why
      doAssert got.countPage.rows.ids == @[1'i64] and got.countPage.summary.get.missing == 5
      let mine = th.ask(jobCountReadRequest(user, ask), 10_000)
      doAssert mine.kind == akUnavailable and "belong to a project" in mine.why, mine.why
      let gone = th.ask(jobCountReadRequest(StoreId(99), ask), 10_000)
      doAssert gone.kind == akUnavailable, $gone.kind
      var bad = ask
      bad.component = 7
      let refused = th.ask(jobCountReadRequest(project, bad), 10_000)
      doAssert refused.kind == akFailed and refused.why.startsWith("refused: "), refused.why
      let stations = th.ask(stationAttrRequest(project, AttrAsk(side: cnReceivers, limit: 1)),
        10_000)
      doAssert stations.kind == akOk and stations.stationPage.rows.len == 1, stations.why
      let badStation = th.ask(stationAttrRequest(project, AttrAsk(component: 9)), 10_000)
      doAssert badStation.kind == akFailed and badStation.why.startsWith("refused: "),
        badStation.why
      doAssert th.stop()

    echo "tjobcountread: ok"
  finally:
    removeDir(dir)

when isMainModule:
  main()
