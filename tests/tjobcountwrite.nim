## Committing one file's job counts (`commitJobFile`). One transaction writes the
## owner links, the opposite rows, the field errors, the reached keys, the fold
## bins and the revision together. A failure after the owner side leaves nothing.
## The same step sent again does not count twice. A selection continues at the next
## file not yet committed, and a rebuild adds a known file's bins once.
##
## Seen to fail: with the commit answered and not applied, "rows, errors, reaches
## and bins disagree". Without the transaction, "a failure after the owner side
## left rows".

import std/[options, os, strutils, tables]
import viewSEG/core/store/db
import viewSEG/core/[components, qualityreport]
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobcountwrite, queries, schema]

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountwrite-" & $getCurrentProcessId())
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

proc isNull(d: Database; sql: string): bool =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnIsNull(0)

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
  result.all.faults[qfClipped] = 1

proc fileOf(token: int64; ordinal, files: int; content: ContentId; grid: int64;
    owners, destinations: seq[JobKeyedRow]; bins: seq[JobBinDelta];
    switches = defaultSwitches(jgkShot); fresh = false; failAfter = 0): JobFileCommit =
  JobFileCommit(token: token, ordinal: ordinal, files: files, kind: jgkShot,
    switches: switches, content: content, freshFold: fresh, grid: grid,
    owners: owners, destinations: destinations, bins: bins, failAfter: failAfter)

proc main*() =
  let dir = tempFolder()
  try:
    block together:
      let d = open(dir / "one.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      let ans = d.commitJobFile(fileOf(1, 0, 1, a, g,
        @[JobKeyedRow(shot: 1000, counts: figures(8, 5, 5, 10.0, 2))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 1, 2, 4.0, 1), bin: 1)],
        @[JobBinDelta(bin: 1, fold: 2)]))
      doAssert ans.status == jfsApplied and ans.revision == 1 and not ans.again, $ans
      let rows = d.scalar("SELECT expected_receivers FROM job_source") == 8 and
        d.scalar("SELECT loaded_receivers FROM job_source") == 5 and
        d.scalar("SELECT traces FROM job_source") == 5 and
        d.flt("SELECT rms_sum FROM job_source") == 10.0 and
        d.scalar("SELECT rms_count FROM job_source") == 2 and
        d.flt("SELECT error_traces FROM job_source") == 0.0 and
        d.scalar("SELECT loaded_sources FROM job_receiver") == 1 and
        d.flt("SELECT error_loaded FROM job_receiver") == 0.0 and
        d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " & $int64(a)) == 1 and
        d.scalar("SELECT count(*) FROM job_reached WHERE token = 1") == 2 and
        d.scalar("SELECT fold FROM job_bin WHERE inline = 0 AND crossline = 1") == 2 and
        d.scalar("SELECT count_revision FROM job_meta") == 1
      doAssert rows, "rows, errors, reaches and bins disagree"
      discard d

    block failureRollsBack:
      let d = open(dir / "fail.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      var why = ""
      try:
        discard d.commitJobFile(fileOf(1, 0, 1, a, g,
          @[JobKeyedRow(shot: 1000, counts: figures(2, 1, 1))],
          @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 1, 1), bin: 1)],
          @[JobBinDelta(bin: 1, fold: 1)], failAfter = 1))
      except StoreError as e:
        why = e.msg
      doAssert why.find("owner side") >= 0, why
      doAssert d.scalar("SELECT count(*) FROM job_owner_file") == 0 and
        d.scalar("SELECT count(*) FROM job_bin") == 0 and
        d.scalar("SELECT count_revision FROM job_meta") == 0 and
        d.isNull("SELECT loaded_receivers FROM job_source"),
        "a failure after the owner side left rows"
      discard d

    block lostAck:
      let d = open(dir / "retry.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      d.shot(1000)
      let one = fileOf(7, 0, 1, a, 0, @[JobKeyedRow(shot: 1000, counts: figures(4, 3, 3))],
        @[], @[])
      doAssert d.commitJobFile(one).status == jfsApplied
      let again = d.commitJobFile(one)
      doAssert again.again and again.status == jfsApplied, $again
      doAssert d.scalar("SELECT loaded_receivers FROM job_source") == 3,
        "a retried file was counted twice"
      discard d

    block resume:
      let d = open(dir / "resume.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(3.0, 4.0)
      let switches = JobSwitches(sources: jswOverwrite, receivers: jswOverwrite)
      let first = fileOf(3, 0, 2, a, 0,
        @[JobKeyedRow(shot: 1000, counts: figures(2, 1, 1))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 3, 3))],
        @[], switches)
      doAssert d.commitJobFile(first).status == jfsApplied
      let second = fileOf(3, 1, 2, b, 0,
        @[JobKeyedRow(shot: 2000, counts: figures(2, 1, 1))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 4, 4))],
        @[], switches)
      doAssert d.commitJobFile(second).status == jfsApplied
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver") == 7,
        "a resumed selection reset a row the first file had reached"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 1000") == 1,
        "a resumed selection recounted a committed file"
      let skipped = fileOf(3, 3, 4, b, 0, @[], @[], @[])
      doAssert d.commitJobFile(skipped).status == jfsRejected
      discard d

    block mergedContent:
      let d = open(dir / "join.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      let bare = d.content(3)
      d.shot(1000)
      doAssert d.commitJobFile(fileOf(1, 0, 1, a, 0,
        @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))], @[], @[])).status == jfsApplied
      var problems: seq[string] = @[]
      var kept = 0'i64
      d.writing ch:
        let joined = d.joinContents(ch, a, b, 2, problems)
        doAssert joined.done, $problems
        kept = d.removeBare(ch, [])
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " &
        $int64(a)) == 0, "a merged content left the owner's file list on the dropped id"
      doAssert d.scalar("SELECT content_id FROM job_source") == int64(b)
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " &
        $int64(b)) == 1
      doAssert kept == 1 and d.scalar("SELECT count(*) FROM content WHERE id = " &
        $int64(bare)) == 0
      doAssert d.scalar("SELECT count(*) FROM content WHERE id = " & $int64(b)) == 1,
        "a counted file was dropped as bare"
      discard d

    block rebuildKnown:
      let d = open(dir / "fold.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      let one = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))],
        @[], @[JobBinDelta(bin: 1, fold: 4)])
      doAssert d.commitJobFile(one).status == jfsApplied
      var again = one
      again.token = 2
      again.freshFold = true
      again.adding = @[JobOwnerAdd(shot: 1000, files: @[a])]
      doAssert d.commitJobFile(again).status == jfsApplied
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 4,
        "a known file's bins were added twice in a rebuild"
      let retry = d.commitJobFile(again)
      doAssert retry.again
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 4
      discard d
  finally:
    removeDir(dir)
  echo "tjobcountwrite: ok"

when isMainModule:
  main()
