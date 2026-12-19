## Removing a file group (`removeJobFiles`). Only owners the child table attributes
## are debited. One part of a split receiver comes off exactly, on its shots too. A
## moved copy is taken off; changed bytes and an unreadable file are not. A
## destination reset after the file was counted, and a mixed append, are charged as
## error.
##
## Seen to fail: with every owner debited, "a file debited an owner it is not
## attributed to". With each shot debited a part's `expected` too, "removing one
## part of a split receiver took the called pairs off its shots". With every
## destination debited, "a remove debited the calls of a shot another file replaced
## since". Without the revision moved, "a remove did not move the count revision".
## Without SNR subtraction the removed part stayed. Without charging its magnitude
## a mixed append left the SNR error at zero.

import std/[assertions, os]
import viewSEG/core/store/db
import viewSEG/core/components
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobcountwrite, queries, schema]

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountremove-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc flt(d: Database; sql: string): float64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnFloat(0)

proc content(d: Database; n: int): ContentId =
  d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
    $n & ", " & $n & ", 1, 1, 0)"
  ContentId(d.lastInsertRowId)

proc shot(d: Database; time: int64) =
  d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
    "source_type, source_id) VALUES(" & $time & ", 1, '', 0, '', '')"

proc station(d: Database; line, point: float64) =
  d.exec "INSERT INTO job_receiver(line, point) VALUES(" & $line & ", " & $point & ")"

proc grid(d: Database): int64 =
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 0, 0, 0, " &
    "1, 1, 0, 0, 2, 4, 1)"
  d.lastInsertRowId

proc figures(expected, loaded, traces: int64; rms = 0.0; weight = 0'i64): JobCountRow =
  result.expected = expected
  result.loaded = loaded
  result.all.traces = traces
  result.all.nonKilled = traces
  result.all.rmsSum = rms
  result.all.rmsCount = weight

func measured(expected: int64; db: float64): JobCountRow =
  result = JobCountRow(expected: expected, loaded: 1)
  result.all = JobTraceCounts(traces: 1, nonKilled: 1, snrSum: db, snrCount: 1, snrAbsSum: abs(db))
  result.components[ckVertical] = result.all

proc seen(expected, loaded, traces: int64): JobCountRow =
  ## `figures` with every trace in one named component, as the stored row keeps them.
  result = figures(expected, loaded, traces)
  result.components[ckVertical].traces = traces
  result.components[ckVertical].nonKilled = traces

proc shotFile(token: int64; ordinal, files: int; content: ContentId; time: int64;
    counts: JobCountRow; grid = 0'i64; bins: seq[JobBinDelta] = @[];
    switches = defaultSwitches(jgkShot)): JobFileCommit =
  JobFileCommit(token: token, ordinal: ordinal, files: files, kind: jgkShot,
    switches: switches, content: content, grid: grid,
    owners: @[JobKeyedRow(shot: time, counts: counts)], bins: bins)

proc recvFile(token: int64; ordinal, files: int; content: ContentId; line, point: float64;
    counts: JobCountRow; adding: seq[ContentId] = @[]): JobFileCommit =
  var file = JobFileCommit(token: token, ordinal: ordinal, files: files, kind: jgkReceiver,
    switches: defaultSwitches(jgkReceiver), content: content,
    owners: @[JobKeyedRow(line: line, point: point, counts: counts)])
  if adding.len > 0:
    file.adding = @[JobOwnerAdd(line: line, point: point, files: adding)]
  file

proc take(content: ContentId; owners: seq[JobKeyedRow]; path = ""; readable = true;
    destinations: seq[JobKeyedRow] = @[]; bins: seq[JobBinDelta] = @[]): JobRemoveFile =
  JobRemoveFile(content: content, readable: readable, path: path, owners: owners,
    destinations: destinations, bins: bins)

proc main*() =
  let dir = tempFolder()
  try:
    block disjointShots:
      let d = open(dir / "shots.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      doAssert d.commitJobFile(shotFile(1, 0, 2, a, 1000, figures(4, 2, 6, 12.0, 3), g,
        @[JobBinDelta(bin: 1, fold: 3)])).status == jfsApplied
      doAssert d.commitJobFile(shotFile(1, 1, 2, b, 2000, figures(5, 1, 2, 4.0, 1), g,
        @[JobBinDelta(bin: 2, fold: 1)])).status == jfsApplied
      var moved = take(a, @[JobKeyedRow(shot: 1000, counts: figures(4, 2, 6, 12.0, 3))])
      moved.path = "/moved/a.sgy"
      moved.bins = @[JobBinDelta(bin: 1, fold: 3)]
      let gone = d.removeJobFiles(JobFileRemove(grid: g, files: @[moved]))
      doAssert gone.len == 1 and gone[0].status == jfsApplied, $gone[0]
      doAssert gone[0].revision == 3 and d.scalar("SELECT count_revision FROM job_meta") == 3,
        "a remove did not move the count revision"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 1000") == 0
      doAssert d.scalar("SELECT traces FROM job_source WHERE time_utc_us = 1000") == 0
      doAssert d.flt("SELECT rms_sum FROM job_source WHERE time_utc_us = 1000") == 0.0
      doAssert d.scalar("SELECT rms_count FROM job_source WHERE time_utc_us = 1000") == 0
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 2000") == 1,
        "removing one file changed the other"
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 0
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 2") == 1
      var repeatA = take(a, @[JobKeyedRow(shot: 1000, counts: figures(4, 2, 6, 12.0, 3))])
      repeatA.bins = @[JobBinDelta(bin: 1, fold: 3)]
      let again = d.removeJobFiles(JobFileRemove(grid: g, files: @[repeatA]))
      doAssert again[0].status == jfsUnknown, $again[0]
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 2000") == 1,
        "repeating a remove changed the file that stayed"
      doAssert d.scalar("SELECT count_revision FROM job_meta") == 3
      discard d

    block disjointReceivers:
      let d = open(dir / "recv.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.station(1.0, 2.0)
      d.station(3.0, 4.0)
      doAssert d.commitJobFile(recvFile(1, 0, 2, a, 1.0, 2.0, figures(6, 2, 2, 8.0, 2),
        @[a])).status == jfsApplied
      doAssert d.commitJobFile(recvFile(1, 1, 2, b, 3.0, 4.0, figures(7, 3, 3, 3.0, 1),
        @[b])).status == jfsApplied
      var moved = take(a, @[JobKeyedRow(line: 1.0, point: 2.0,
        counts: figures(6, 2, 2, 8.0, 2))])
      moved.path = "/other/place.sgy"
      let gone = d.removeJobFiles(JobFileRemove(files: @[moved]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 1") == 0
      doAssert d.flt("SELECT rms_sum FROM job_receiver WHERE line = 1") == 0.0
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 3") == 3,
        "removing one receiver file changed the other"
      let repeatA = take(a, @[JobKeyedRow(line: 1.0, point: 2.0, counts: figures(6, 2, 2))])
      let again = d.removeJobFiles(JobFileRemove(files: @[repeatA]))
      doAssert again[0].status == jfsUnknown
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 3") == 3
      discard d

    block splitReceiver:
      let d = open(dir / "split.vsdb", RecordsAppId, Migrations)
      let x = d.content(1)
      let b = d.content(2)
      d.station(8.0, 9.0)
      doAssert d.commitJobFile(recvFile(1, 0, 2, x, 8.0, 9.0, figures(10, 4, 4),
        @[x, b])).status == jfsApplied
      doAssert d.commitJobFile(recvFile(1, 1, 2, b, 8.0, 9.0, figures(10, 6, 6),
        @[x, b])).status == jfsApplied
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 10
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver") == 10
      let part = take(b, @[JobKeyedRow(line: 8.0, point: 9.0, counts: figures(10, 6, 6))])
      let gone = d.removeJobFiles(JobFileRemove(files: @[part]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 10,
        "removing one part of a split receiver cleared the other part"
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver") == 4
      doAssert d.scalar("SELECT traces FROM job_receiver") == 4
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " &
        $int64(x)) == 1
      discard d

    block splitReceiverShots:
      # Each part of a split receiver calls both shots; the called pairs stay with
      # the receiver while one part is left.
      let d = open(dir / "splitshots.vsdb", RecordsAppId, Migrations)
      let x = d.content(1)
      let b = d.content(2)
      d.station(8.0, 9.0)
      d.shot(1000)
      d.shot(2000)
      var first = recvFile(1, 0, 2, x, 8.0, 9.0, measured(2, 0), @[x, b])
      first.destinations = @[JobKeyedRow(shot: 1000, counts: measured(1, 0)),
        JobKeyedRow(shot: 2000, counts: figures(1, 0, 0))]
      var second = recvFile(1, 1, 2, b, 8.0, 9.0, measured(2, -2.5), @[x, b])
      second.destinations = @[JobKeyedRow(shot: 1000, counts: figures(1, 0, 0)),
        JobKeyedRow(shot: 2000, counts: measured(1, -2.5))]
      doAssert d.commitJobFile(first).status == jfsApplied
      doAssert d.commitJobFile(second).status == jfsApplied
      doAssert d.scalar("SELECT sum(expected_receivers) FROM job_source") == 2
      doAssert d.scalar("SELECT sum(loaded_receivers) FROM job_source") == 2
      const Tables = ["job_receiver", "job_receiver_part", "job_source", "job_source_part"]
      for table in Tables:
        doAssert d.flt("SELECT sum(snr_sum) FROM " & table) == -2.5
        doAssert d.scalar("SELECT sum(snr_count) FROM " & table) == 2
      let partB = take(b, second.owners, destinations = second.destinations)
      doAssert d.removeJobFiles(JobFileRemove(files: @[partB]))[0].status == jfsApplied
      doAssert d.scalar("SELECT sum(expected_receivers) FROM job_source") == 2,
        "removing one part of a split receiver took the called pairs off its shots"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 1000") == 1
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 2000") == 0
      for table in Tables:
        doAssert d.flt("SELECT sum(snr_sum) FROM " & table) == 0 and
          d.scalar("SELECT sum(snr_count) FROM " & table) == 1 and
          d.flt("SELECT sum(snr_abs_sum) FROM " & table) == 0, table & " kept removed SNR"
      let partX = take(x, first.owners, destinations = first.destinations)
      doAssert d.removeJobFiles(JobFileRemove(files: @[partX]))[0].status == jfsApplied
      doAssert d.scalar("SELECT sum(expected_receivers) FROM job_source") == 0,
        "removing the last part left the called pairs"
      doAssert d.scalar("SELECT sum(loaded_receivers) FROM job_source") == 0
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 0
      discard d

    block ownerReplacedSince:
      # A two-shot file whose second shot another file replaced since: removing it
      # takes off only the first shot's calls and bins.
      let d = open(dir / "since.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      var two = shotFile(1, 0, 1, a, 1000, seen(1, 1, 1), g,
        @[JobBinDelta(bin: 1, fold: 1, owner: 0), JobBinDelta(bin: 2, fold: 1, owner: 1)])
      two.owners.add JobKeyedRow(shot: 2000, counts: seen(1, 1, 1))
      two.destinations = @[
        JobKeyedRow(line: 1.0, point: 1.0, counts: seen(1, 1, 1), bin: 1, owner: 0),
        JobKeyedRow(line: 2.0, point: 2.0, counts: seen(1, 1, 1), bin: 2, owner: 1)]
      doAssert d.commitJobFile(two).status == jfsApplied
      var other = shotFile(2, 0, 1, b, 2000, seen(1, 1, 1), g,
        @[JobBinDelta(bin: 2, fold: 1)])
      other.destinations = @[JobKeyedRow(line: 2.0, point: 2.0, counts: seen(1, 1, 1),
        bin: 2)]
      doAssert d.commitJobFile(other).status == jfsApplied
      let gone = d.removeJobFiles(JobFileRemove(grid: g, files: @[take(a, two.owners,
        destinations = two.destinations, bins = two.bins)]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 1") == 0
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 2") == 1,
        "a remove debited the calls of a shot another file replaced since"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 2000") == 1
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 0
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 2") == 1,
        "a remove took off the bins of a shot another file replaced since"
      discard d

    block notAttributed:
      let d = open(dir / "attr.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      d.shot(1000)
      d.shot(2000)
      doAssert d.commitJobFile(shotFile(1, 0, 1, a, 1000, figures(2, 2, 2))).status == jfsApplied
      let extra = take(a, @[
        JobKeyedRow(shot: 1000, counts: figures(2, 2, 2)),
        JobKeyedRow(shot: 2000, counts: figures(9, 9, 9))])
      let gone = d.removeJobFiles(JobFileRemove(files: @[extra]))
      doAssert gone[0].status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE time_utc_us = 2000 AND " &
        "loaded_receivers IS NULL") == 1, "a file debited an owner it is not attributed to"
      discard d

    block changedAndUnreadable:
      let d = open(dir / "bytes.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let other = d.content(2)
      d.shot(1000)
      doAssert d.commitJobFile(shotFile(1, 0, 1, a, 1000, figures(3, 3, 3))).status == jfsApplied
      let changedFile = take(other, @[JobKeyedRow(shot: 1000, counts: figures(3, 3, 3))])
      let changed = d.removeJobFiles(JobFileRemove(files: @[changedFile]))
      doAssert changed[0].status == jfsUnknown, $changed[0]
      doAssert d.scalar("SELECT loaded_receivers FROM job_source") == 3,
        "changed bytes were debited"
      var unreadFile = take(a, @[JobKeyedRow(shot: 1000, counts: figures(3, 3, 3))])
      unreadFile.readable = false
      let unread = d.removeJobFiles(JobFileRemove(files: @[unreadFile]))
      doAssert unread[0].status == jfsUnreadable, $unread[0]
      doAssert d.scalar("SELECT loaded_receivers FROM job_source") == 3,
        "an unreadable file was debited"
      discard d

    block partialOverwrite:
      let d = open(dir / "over.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      let switches = JobSwitches(sources: jswOverwrite, receivers: jswOverwrite)
      var first = shotFile(1, 0, 1, a, 1000, figures(2, 1, 1), switches = switches)
      first.destinations = @[
        JobKeyedRow(line: 1.0, point: 1.0, counts: figures(1, 5, 5)),
        JobKeyedRow(line: 2.0, point: 2.0, counts: figures(1, 6, 6))]
      doAssert d.commitJobFile(first).status == jfsApplied
      var second = shotFile(2, 0, 1, b, 2000, figures(1, 1, 1), switches = switches)
      second.destinations = @[JobKeyedRow(line: 1.0, point: 1.0, counts: figures(1, 9, 9))]
      doAssert d.commitJobFile(second).status == jfsApplied
      var over = take(a, @[JobKeyedRow(shot: 1000, counts: figures(2, 1, 1))])
      over.destinations = @[
        JobKeyedRow(line: 1.0, point: 1.0, counts: figures(1, 5, 5)),
        JobKeyedRow(line: 2.0, point: 2.0, counts: figures(1, 6, 6))]
      let gone = d.removeJobFiles(JobFileRemove(files: @[over]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 1") == 9,
        "a reset row was debited after an overwrite"
      doAssert d.flt("SELECT error_loaded FROM job_receiver WHERE line = 1") == 5.0
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = 2") == 0
      discard d

    block mixedAppend:
      let d = open(dir / "mixed.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      let switches = JobSwitches(sources: jswAppend, receivers: jswAppend)
      doAssert d.commitJobFile(shotFile(1, 0, 2, a, 1000, figures(2, 3, 3),
        switches = switches)).status == jfsApplied
      var counts = figures(2, 4, 4)
      counts.all.snrSum = -3.25
      counts.all.snrCount = 2
      counts.all.snrAbsSum = 40.75
      counts.components[ckVertical] = counts.all
      doAssert d.commitJobFile(shotFile(1, 1, 2, b, 1000, counts,
        switches = switches)).status == jfsApplied
      doAssert d.scalar("SELECT mixed_append FROM job_source") == 1
      doAssert d.scalar("SELECT loaded_receivers FROM job_source") == 7
      let mixed = take(b, @[JobKeyedRow(shot: 1000, counts: counts)])
      let gone = d.removeJobFiles(JobFileRemove(files: @[mixed]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.scalar("SELECT loaded_receivers FROM job_source") == 7,
        "a mixed append was taken off exactly"
      doAssert d.flt("SELECT error_loaded FROM job_source") == 4.0
      for table in ["job_source", "job_source_part"]:
        doAssert d.scalar("SELECT count(*) FROM " & table & " WHERE snr_sum=-3.25 AND " &
          "snr_count=2 AND snr_abs_sum=40.75 AND error_snr_sum=40.75 AND error_snr_count=2") == 1,
          table & " lost the mixed SNR charge"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " &
        $int64(b)) == 0
      discard d
  finally:
    removeDir(dir)
  echo "tjobcountremove: ok"

when isMainModule:
  main()
