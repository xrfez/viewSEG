## Without SNR bindings the measured totals and their errors were NULL. Ignoring
## SNR in the part emptiness check dropped the only balance or charge. Keeping
## NULL after a subtraction hid the new signed SNR sum or count.
## Committing one file's job counts (`commitJobFile`). One transaction writes the
## owner links, the opposite rows, the field errors, the reached keys, the fold
## bins and the revision together. A failure after the owner side leaves nothing.
## The same step sent again does not count twice. A selection continues at the next
## file not yet committed, and a rebuild adds a known file's bins once. A file an
## owner skips credits nothing on the other side, row by row and bin by bin. The
## reached keys last only through their selection.
##
## Seen to fail: without Clear forgetting owner links, "the same receiver file added
## after Clear did not count"; without Clear dropping the SNR columns, "the same
## shot file added after Clear doubled its receiver's SNR"; with the commit answered and
## not applied, "rows, errors, reaches and bins disagree". Without the transaction,
## "a failure after the owner side left rows". With destination rows credited whatever their
## owner decided, "the same shot file added again credited its receiver"; with bins added the same way,
## "a shot that skipped its file added its bins". With the first replaced shot's
## share taken for every destination, "a re-exported two-shot file took one shot's
## share off for both". Without the old bins under an overwrite of the other side,
## "an overwrite of the other side left a replaced shot's bins". Without the prune at
## a selection's end, "a finished selection kept its reaches"; without it at a new
## token, "a new selection kept an earlier selection's reaches". Without the kind
## check, "a receiver gather was counted in a shot project"; without the revision
## check, "a file read against an older shot table was counted". Without the
## aggregate non-killed column, "a re-exported unclassified shot doubled its fold".
## Without a fault, an RMS balance or an error in the part-row skip, "a fault-only
## component part was skipped", "an RMS balance part was skipped" or "an error-only
## component part was skipped". Without leaving an unmeasured expectation NULL,
## "a part add measured an unmeasured expectation". Without reading that NULL back,
## "a reread part add measured an unmeasured expectation". Without rebinding an
## unmeasured part fault, "a rewritten part measured an unmeasured fault". Without the
## error_non_killed column in writeRow, "unclassified source errors.all.nonKilled": the
## round trip compares every figure and error of rows from finishJobCountRows. Without
## the charge's NULL rule for a receiver, "a charged removal measured an unmeasured
## expectation". Without the unchanged-trace check of a subtract, "a subtract left a
## changed trace count unmeasured". With comp_hydrophone and comp_inline swapped in
## readRow's SQL, "unclassified source counts hydrophone.nonKilled": the round trip gives
## every stored figure and error of its rows a value of its own.
## Keeping the mixed-append mark through Clear left a removed file's RMS on its receiver.
## Restricting the void check to replacements let a first Overwrite erase a receiver.
## Checking only single calls let a replacement debit a void two-call shot a second time.
## Debiting every replacement took a void shot's RMS off a receiver that held none of it.
## Reaching receivers on a void shot's first add reset another shot's SNR on overwrite.
## Omitting the magnitude from replacement shares, subtraction or part storage lost SNR
## exposure. Charging the signed sum missed the error from cancelling measurements.
## Without the magnitude floor a replacement or removal stored a negative absolute
## sum and lost the deficit from the SNR error.

import std/[assertions, options, os, sets, strutils, tables]
import parseSEG
import processSEG/qc/amplitude
import viewSEG/core/store/db
import viewSEG/core/[components, qualityreport]
from viewSEG/core/relationcheck import JobShotCalls
from viewSEG/core/shotfollow import queryOfKeys
from viewSEG/core/shotlog import Shot, ShotView
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobqueries, queries, schema]
# The module is included, not imported, to reach its private row reader and writer
# (readRow, writeRow); its public API is not widened for it.
include viewSEG/core/records/jobcountwrite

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

proc seen(expected, loaded, traces: int64): JobCountRow =
  ## `figures` with every trace in one named component, as the stored row keeps them.
  result = figures(expected, loaded, traces)
  result.components[ComponentKind.ckVertical].traces = traces
  result.components[ComponentKind.ckVertical].nonKilled = traces

proc fileOf(token: int64; ordinal, files: int; content: ContentId; grid: int64;
    owners, destinations: seq[JobKeyedRow]; bins: seq[JobBinDelta];
    switches = defaultSwitches(jgkShot); fresh = false; failAfter = 0): JobFileCommit =
  JobFileCommit(token: token, ordinal: ordinal, files: files, kind: jgkShot,
    switches: switches, content: content, freshFold: fresh, grid: grid,
    owners: owners, destinations: destinations, bins: bins, failAfter: failAfter)

proc recvOf(token: int64; ordinal, files: int; content: ContentId; line, point: float64;
    adding: seq[ContentId]; counts: JobCountRow; destinations: seq[JobKeyedRow]): JobFileCommit =
  JobFileCommit(token: token, ordinal: ordinal, files: files, kind: jgkReceiver,
    switches: defaultSwitches(jgkReceiver), content: content,
    adding: @[JobOwnerAdd(line: line, point: point, files: adding)],
    owners: @[JobKeyedRow(line: line, point: point, counts: counts)],
    destinations: destinations)

proc loadedAt(d: Database; line: float64): int64 =
  d.scalar("SELECT loaded_sources FROM job_receiver WHERE line = " & $line)

proc loadedOf(d: Database; time: int64): int64 =
  d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = " & $time)

proc plainRows(dir: string): tuple[source: JobCountRow; calls: seq[JobCountRow]] =
  ## One shot, four SEG-Y trace-id-1 calls: unclassified, tallied only in `all`.
  const Time = 1000'i64
  let log = ShotView(rows: @[Shot(timeUtcUs: some(Time), sourceLine: 5.0, shotPoint: 1.0,
    fileNumber: some(1'i64))])
  var roster: seq[StationKey] = @[]
  var called = JobShotCalls(record: 7)
  for i in 1..4:
    roster.add stationKey(20.0, float64(i), 0)
    called.receivers.incl((20.0, float64(i)))
  let plan = initJobCountPlan(log, roster, false)
  let shot = queryOfKeys(some(Time), true, 1.0, 5.0, 1.0, 0)
  var traces: seq[JobTraceObservation] = @[]
  for i in 1..4:
    traces.add JobTraceObservation(keys: TraceKeys(srcLine: 5.0, srcPoint: 1.0,
      rcvLine: 20.0, rcvPoint: float64(i), status: tsLive, traceCode: 1, component: 1),
      flags: {afClipped}, rms: some(2.0))
  var b = initJobCountBuild("plain.sgy", dir)
  b.addShotGather(plan, shot, called, traces)
  let rows = b.finishJobCountRows(plan)
  doAssert Time in rows.sources, "the unclassified gather did not join its shot"
  result.source = rows.sources[Time]
  for i in 1..4:
    let key = stationKey(20.0, float64(i), 0)
    doAssert key in rows.receivers, "a called receiver has no row"
    result.calls.add rows.receivers[key]

proc verticalRow(dir: string): tuple[source, call: JobCountRow] =
  ## One vertical trace with a clip and an RMS, so a part row is written.
  const Time = 2000'i64
  let log = ShotView(rows: @[Shot(timeUtcUs: some(Time), sourceLine: 5.0, shotPoint: 1.0,
    fileNumber: some(2'i64))])
  let key = stationKey(20.0, 1.0, 0)
  let plan = initJobCountPlan(log, [key], false)
  let shot = queryOfKeys(some(Time), true, 2.0, 5.0, 1.0, 0)
  var called = JobShotCalls(record: 8)
  called.receivers.incl((20.0, 1.0))
  let trace = JobTraceObservation(keys: TraceKeys(srcLine: 5.0, srcPoint: 1.0,
    rcvLine: 20.0, rcvPoint: 1.0, status: tsLive, sensorType: 2, component: 2),
    flags: {afClipped}, rms: some(3.0))
  var b = initJobCountBuild("vertical.sgy", dir)
  b.addShotGather(plan, shot, called, [trace])
  let rows = b.finishJobCountRows(plan)
  doAssert Time in rows.sources, "the vertical gather did not join its shot"
  result = (rows.sources[Time], rows.receivers[key])

proc faultRows(dir: string): tuple[source: JobCountRow; calls: seq[JobCountRow]] =
  ## One shot with a trace in every fault category and in an RMS balance: header-dead,
  ## all-zero, constant, clipped, spiky, DC offset and non-finite. A vertical and an
  ## unclassified trace, and a killed one that is counted but not non-killed.
  const Time = 3000'i64
  let log = ShotView(rows: @[Shot(timeUtcUs: some(Time), sourceLine: 5.0, shotPoint: 1.0,
    fileNumber: some(3'i64))])
  var roster: seq[StationKey] = @[]
  var called = JobShotCalls(record: 9)
  let vertical = TraceKeys(srcLine: 5.0, srcPoint: 1.0, rcvLine: 20.0, rcvPoint: 1.0,
    status: tsLive, sensorType: 2, component: 2)
  var dead = vertical
  dead.status = tsDead
  var unclassified = vertical
  unclassified.sensorType = 0
  unclassified.component = 1
  var traces = @[
    JobTraceObservation(keys: vertical, flags: {afConstant, afSpiky}, rms: some(2.0)),
    JobTraceObservation(keys: vertical, flags: {afClipped, afDcOffset, afNonFinite},
      rms: some(3.0)),
    JobTraceObservation(keys: dead, rms: none(float64)),
    JobTraceObservation(keys: vertical, flags: {afDead}, rms: some(1.0)),
    JobTraceObservation(keys: unclassified, flags: {afClipped}, rms: some(2.0)),
    JobTraceObservation(keys: vertical, flags: {afSpiky}, rms: some(0.5), killed: true)]
  # Traces with one key are copies of one trace, so each takes its own receiver.
  for i in 0 ..< traces.len:
    traces[i].keys.rcvPoint = float64(i + 1)
    roster.add stationKey(20.0, float64(i + 1), 0)
    called.receivers.incl((20.0, float64(i + 1)))
  let plan = initJobCountPlan(log, roster, false)
  let shot = queryOfKeys(some(Time), true, 3.0, 5.0, 1.0, 0)
  var b = initJobCountBuild("faults.sgy", dir)
  b.addShotGather(plan, shot, called, traces)
  let rows = b.finishJobCountRows(plan)
  doAssert Time in rows.sources, "the fault gather did not join its shot"
  result.source = rows.sources[Time]
  for i in 0 ..< traces.len:
    let key = stationKey(20.0, float64(i + 1), 0)
    doAssert key in rows.receivers, "a called receiver has no row"
    result.calls.add rows.receivers[key]

proc partAddRemoved(d: Database; a, b: ContentId; switches: JobSwitches): JobFileResult =
  ## File `a` counts shot 1000 and receiver 1; file `b` adds receiver 2's part, which
  ## leaves its expectation unmeasured. Then `b` is removed.
  var owner = JobCountRow(expected: 2, loaded: 1)
  owner.all.traces = 1
  owner.all.nonKilled = 1
  var first = JobCountRow(expected: 0, loaded: 1)
  first.all.traces = 1
  var part = JobCountRow(expected: 4, loaded: 1)
  part.all.traces = 3
  let firstKey = JobKeyedRow(line: 1.0, point: 1.0, counts: first)
  let partKey = JobKeyedRow(line: 2.0, point: 2.0, counts: part)
  doAssert d.commitJobFile(fileOf(1, 0, 2, a, 0, @[JobKeyedRow(shot: 1000, counts: owner)],
    @[firstKey], @[], switches)).status == jfsApplied
  doAssert d.commitJobFile(fileOf(1, 1, 2, b, 0, @[JobKeyedRow(shot: 1000, counts: owner)],
    @[firstKey, partKey], @[], switches)).status == jfsApplied
  doAssert d.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
    "a part add measured an unmeasured expectation"
  doAssert d.isNull("SELECT error_expected FROM job_receiver WHERE line = 2"),
    "a part add measured an unmeasured expectation error"
  let gone = d.removeJobFiles(JobFileRemove(grid: 0, files: @[JobRemoveFile(content: b,
    readable: true, owners: @[JobKeyedRow(shot: 1000, counts: owner)],
    destinations: @[firstKey, partKey])]))
  doAssert gone.len == 1, $gone
  result = gone[0]

proc storedOf(counts: JobCountRow): JobStoredRow =
  ## The row a commit stores: the figures, each error charged from its figure.
  result = cleanRow(counts)
  charge(result, counts)

proc checkCounts[T: JobTraceCounts | JobTraceErrors](got, want: T; where: string) =
  ## Every field of a trace count or error, compared one by one.
  doAssert got.traces == want.traces, where & ".traces"
  doAssert got.unusable == want.unusable, where & ".unusable"
  doAssert got.nonKilled == want.nonKilled, where & ".nonKilled"
  doAssert got.rmsSum == want.rmsSum, where & ".rmsSum"
  doAssert got.rmsCount == want.rmsCount, where & ".rmsCount"
  doAssert got.snrSum == want.snrSum, where & ".snrSum"
  doAssert got.snrCount == want.snrCount, where & ".snrCount"
  when T is JobTraceCounts:
    doAssert got.snrAbsSum == want.snrAbsSum, where & ".snrAbsSum"
  for f in Faults:
    doAssert got.faults[f] == want.faults[f], where & ".faults " & $f

proc checkSide[T: JobCountRow | JobRowErrors](got, want: T; where: string) =
  doAssert got.expected == want.expected, where & ".expected"
  doAssert got.loaded == want.loaded, where & ".loaded"
  checkCounts(got.all, want.all, where & ".all")
  for kind in CompKinds:
    checkCounts(got.components[kind], want.components[kind], where & " " & $kind)

proc take(n: var int64): int64 =
  ## The next value of a counter: each figure of a round-trip row gets its own.
  result = n
  inc n

proc distinctCounts(c: var JobTraceCounts; n: var int64) =
  c.traces = take(n)
  c.unusable = take(n)
  c.nonKilled = take(n)
  for f in Faults:
    c.faults[f] = take(n)
  c.rmsSum = float64(take(n))
  c.rmsCount = take(n)
  c.snrSum = -float64(take(n)) - 0.25
  c.snrCount = 5_000_000_000'i64 + take(n)

proc distinctErrors(e: var JobTraceErrors; n: var int64) =
  e.traces = float64(take(n))
  e.unusable = float64(take(n))
  e.nonKilled = float64(take(n))
  for f in Faults:
    e.faults[f] = float64(take(n))
  e.rmsSum = float64(take(n))
  e.rmsCount = float64(take(n))
  e.snrSum = float64(take(n)) + 0.125
  e.snrCount = float64(take(n)) + 0.375

proc distinctStored(row: var JobStoredRow) =
  ## Gives every figure and error the row stores its own value, so a swap of two stored
  ## columns changes the row that reads back.
  var n = 1'i64
  row.counts.expected = take(n)
  row.counts.loaded = take(n)
  distinctCounts(row.counts.all, n)
  for kind in CompKinds:
    distinctCounts(row.counts.components[kind], n)
  row.errors.expected = float64(take(n))
  row.errors.loaded = float64(take(n))
  distinctErrors(row.errors.all, n)
  for kind in CompKinds:
    distinctErrors(row.errors.components[kind], n)

proc roundTripRow(d: Database; side, id: int64; stored: JobStoredRow; where: string) =
  ## Writes a row whole, every figure and error distinct, then reads it back and compares
  ## it with the row written.
  var row = stored
  row.distinctStored()
  writeRow(d, side, id, row, RowNulls())
  let back = d.readRow(side, id)
  checkSide(back.row.counts, row.counts, where & " counts")
  checkSide(back.row.errors, row.errors, where & " errors")

proc main*() =
  let dir = tempFolder()
  try:
    block snrReplacement:
      let d = open(dir / "snr.vsdb", RecordsAppId, Migrations)
      d.shot(1000)
      d.station(1, 1)
      let a = d.content(1)
      let b = d.content(2)
      var row = JobCountRow(expected: 1, loaded: 1)
      row.all = JobTraceCounts(traces: 1, nonKilled: 1, snrSum: -2.5, snrCount: 1, snrAbsSum: 2.5)
      row.components[ComponentKind.ckVertical] = row.all
      var file = fileOf(1, 0, 1, a, 0, @[JobKeyedRow(shot: 1000, counts: row)],
        @[JobKeyedRow(line: 1, point: 1, counts: row)], @[])
      const Tables = ["job_source", "job_receiver", "job_source_part", "job_receiver_part"]
      for table in ["job_source", "job_receiver"]:
        doAssert d.scalar("SELECT count(*) FROM " & table & " WHERE snr_sum IS NULL AND " &
          "snr_count IS NULL AND error_snr_sum IS NULL AND error_snr_count IS NULL " &
          "AND snr_abs_sum IS NULL") == 1
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.commitJobFile(file).again
      file.token = 2
      doAssert d.commitJobFile(file).status == jfsApplied
      file.token = 3
      file.content = b
      row.all.snrSum = 0
      row.all.snrAbsSum = 0
      row.components[ComponentKind.ckVertical] = row.all
      file.owners[0].counts = row
      file.destinations[0].counts = row
      file.failAfter = 1
      doAssertRaises(StoreError):
        discard d.commitJobFile(file)
      for table in Tables:
        doAssert d.scalar("SELECT count(*) FROM " & table &
          " WHERE snr_sum=-2.5 AND snr_count=1 AND snr_abs_sum=2.5 " &
          "AND error_snr_sum=0 AND error_snr_count=0") == 1,
          table & " lost or doubled SNR"
      file.failAfter = 0
      doAssert d.commitJobFile(file).status == jfsApplied
      for table in Tables:
        doAssert d.scalar("SELECT count(*) FROM " & table &
          " WHERE snr_sum=0 AND snr_count=1 AND snr_abs_sum=0 " &
          "AND error_snr_sum=0 AND error_snr_count=0") == 1,
          table & " lost measured zero"
      file.token = 4
      file.content = a
      row.all.snrCount = 0
      row.components[ComponentKind.ckVertical] = row.all
      file.owners[0].counts = row
      file.destinations[0].counts = row
      doAssert d.commitJobFile(file).status == jfsApplied
      for table in Tables:
        doAssert d.scalar("SELECT count(*) FROM " & table &
          " WHERE snr_sum=0 AND snr_count=0 AND snr_abs_sum=0 " &
          "AND error_snr_sum=0 AND error_snr_count=0") == 1,
          table & " lost counted zero"

    block snrReplacementChargesMagnitude:
      for level in [1.0, 10.0, 20.0]:
        let d = open(dir / ("snr-replace-" & $level & ".vsdb"), RecordsAppId, Migrations)
        d.shot(1000)
        d.station(1, 1)
        d.station(1, 2)
        var total = JobCountRow(expected: 2, loaded: 2,
          all: JobTraceCounts(traces: 2, nonKilled: 2, snrCount: 2, snrAbsSum: 2 * level))
        total.components[ComponentKind.ckVertical] = total.all
        var destinations: seq[JobKeyedRow] = @[]
        for (point, dbValue) in [(1.0, level), (2.0, -level)]:
          var row = JobCountRow(expected: 1, loaded: 1,
            all: JobTraceCounts(traces: 1, nonKilled: 1, snrSum: dbValue, snrCount: 1,
              snrAbsSum: level))
          row.components[ComponentKind.ckVertical] = row.all
          destinations.add JobKeyedRow(line: 1, point: point, counts: row)
        var file = fileOf(1, 0, 1, d.content(1), 0, @[JobKeyedRow(shot: 1000, counts: total)],
          destinations, @[])
        doAssert d.commitJobFile(file).status == jfsApplied
        file.content = d.content(2)
        file.token = 2
        file.owners[0].counts = JobCountRow(expected: 2, loaded: 2)
        for row in file.destinations.mitems:
          row.counts = JobCountRow(expected: 1, loaded: 1)
        doAssert d.commitJobFile(file).status == jfsApplied
        for table in ["job_receiver", "job_receiver_part"]:
          doAssert d.scalar("SELECT count(*) FROM " & table &
            " WHERE snr_count=0 AND snr_abs_sum=0 AND error_snr_sum=" & $level) == 2,
            table & " lost the cancelling file's magnitude share or charge"

    block snrOnlyParts:
      let d = open(dir / "snrparts.vsdb", RecordsAppId, Migrations)
      d.shot(1000)
      var stored = JobStoredRow()
      stored.counts.components[ckHydrophone].snrSum = -0.5
      stored.counts.components[ComponentKind.ckVertical].snrCount = 1
      stored.errors.components[ckInline].snrSum = 0.25
      stored.errors.components[ckCrossline].snrCount = 0.125
      d.writeRow(0, 1, stored, RowNulls())
      doAssert d.scalar("SELECT count(*) FROM job_source_part") == 4, "lost SNR-only part"
      doAssert d.readRow(0, 1).row == stored
      stored.counts.components[ComponentKind.ckVertical] = JobTraceCounts(snrAbsSum: 0.75)
      d.writeRow(0, 1, stored, RowNulls())
      doAssert d.readRow(0, 1).row == stored, "lost magnitude-only part"

    block unmeasuredLeft:
      # A part add writes the figures it measured and leaves an unmeasured expectation NULL.
      let d = open(dir / "null.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      let c = d.content(3)
      d.shot(1000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      let switches = JobSwitches(sources: jswAppend, receivers: jswAppend)
      var owner = JobCountRow(expected: 2, loaded: 1)
      owner.all.traces = 1
      owner.all.nonKilled = 1
      var first = JobCountRow(expected: 0, loaded: 1)
      first.all.traces = 1
      var part = JobCountRow(expected: 4, loaded: 1)
      part.all.traces = 3
      doAssert d.commitJobFile(fileOf(1, 0, 3, a, 0,
        @[JobKeyedRow(shot: 1000, counts: owner)],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: first)], @[], switches)).status ==
        jfsApplied
      doAssert not d.isNull("SELECT expected_sources FROM job_receiver WHERE line = 1"),
        "a measured zero expectation was left unmeasured"
      doAssert d.scalar("SELECT expected_sources FROM job_receiver WHERE line = 1") == 0
      doAssert d.commitJobFile(fileOf(1, 1, 3, b, 0,
        @[JobKeyedRow(shot: 1000, counts: owner)],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: first),
          JobKeyedRow(line: 2.0, point: 2.0, counts: part)], @[], switches)).status ==
        jfsApplied
      doAssert d.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
        "a part add measured an unmeasured expectation"
      doAssert not d.isNull("SELECT traces FROM job_receiver WHERE line = 2"),
        "a part add left a measured trace unmeasured"
      doAssert d.scalar("SELECT traces FROM job_receiver WHERE line = 2") == 3
      doAssert not d.isNull("SELECT fault_clipped FROM job_receiver WHERE line = 2"),
        "a part add left a measured zero unmeasured"
      doAssert d.scalar("SELECT fault_clipped FROM job_receiver WHERE line = 2") == 0
      doAssert d.isNull("SELECT error_expected FROM job_receiver WHERE line = 2"),
        "a part add measured an unmeasured expectation error"
      doAssert not d.isNull("SELECT error_loaded FROM job_receiver WHERE line = 2"),
        "a part add left a measured error unmeasured"
      doAssert d.scalar("SELECT expected_sources FROM job_receiver WHERE line = 1") == 0,
        "a part add turned a measured zero expectation into NULL"
      part.all.traces = 1
      doAssert d.commitJobFile(fileOf(1, 2, 3, c, 0,
        @[JobKeyedRow(shot: 1000, counts: owner)],
        @[JobKeyedRow(line: 2.0, point: 2.0, counts: part)], @[], switches)).status ==
        jfsApplied
      doAssert d.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
        "a reread part add measured an unmeasured expectation"
      doAssert d.scalar("SELECT traces FROM job_receiver WHERE line = 2") == 4
      discard d

    block unmeasuredRemoved:
      # Removing the file that added the part leaves its unmeasured expectation and error
      # NULL. A file appended to a counted shot is removed on the charge path; a file
      # that replaced nothing on the subtract path.
      let d = open(dir / "removed.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      let charged = partAddRemoved(d, a, b, JobSwitches(sources: jswAppend,
        receivers: jswAppend))
      doAssert charged.status == jfsApplied, $charged
      doAssert d.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
        "a charged removal measured an unmeasured expectation"
      doAssert d.isNull("SELECT error_expected FROM job_receiver WHERE line = 2"),
        "a charged removal measured an unmeasured expectation error"
      discard d

      # The subtract rule on a fresh, unmeasured receiver row: a subtract of traces alone
      # measures traces and leaves the expectation and its error NULL.
      let e = open(dir / "subtracted.vsdb", RecordsAppId, Migrations)
      e.station(2.0, 2.0)
      let id = e.scalar("SELECT id FROM job_receiver WHERE line = 2")
      let stored = e.readRow(1, id)
      var gone = JobCountRow()
      gone.all.traces = 3
      let after = subtractOf(stored.row, gone)
      e.writeRow(1, id, after, unchangedNulls(stored.missing, stored.row, after))
      doAssert e.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
        "a subtract that changed no expectation measured it"
      doAssert e.isNull("SELECT error_expected FROM job_receiver WHERE line = 2"),
        "a subtract that changed no expectation measured its error"
      doAssert not e.isNull("SELECT traces FROM job_receiver WHERE line = 2"),
        "a subtract left a changed trace count unmeasured"
      doAssert e.scalar("SELECT traces FROM job_receiver WHERE line = 2") == -3
      let shrunk = subtractOf(stored.row, JobCountRow(expected: 2))
      e.writeRow(1, id, shrunk, unchangedNulls(stored.missing, stored.row, shrunk))
      doAssert e.scalar("SELECT expected_sources FROM job_receiver WHERE line = 2") == -2,
        "a subtract that changed an expectation left it unmeasured"
      doAssert e.isNull("SELECT error_expected FROM job_receiver WHERE line = 2"),
        "a subtract measured an error it did not change"
      var chargedRow = stored.row
      charge(chargedRow, JobCountRow(expected: 2))
      e.writeRow(1, id, chargedRow, unchangedNulls(stored.missing, stored.row, chargedRow))
      doAssert e.flt("SELECT error_expected FROM job_receiver WHERE line = 2") == 2.0,
        "a charge left its changed error unmeasured"
      doAssert e.isNull("SELECT expected_sources FROM job_receiver WHERE line = 2"),
        "a charge measured an expectation it did not change"
      discard e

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
        d.scalar("SELECT count(*) FROM job_reached") == 0 and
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
        d.scalar("SELECT count(*) FROM job_reached") == 0 and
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

    block clearCountsAgain:
      # Clear drops the links, so the same receiver file added again counts.
      let d = open(dir / "clear-again.vsdb", RecordsAppId, Migrations)
      let x = d.content(1)
      d.station(8.0, 9.0)
      d.shot(1000)
      doAssert d.commitJobFile(recvOf(1, 0, 1, x, 8.0, 9.0, @[x], figures(2, 1, 1),
        @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))])).status == jfsApplied
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 2
      d.clearShotTable()
      doAssert d.isNull("SELECT expected_sources FROM job_receiver")
      doAssert d.scalar("SELECT count(*) FROM job_owner_file") == 0,
        "Clear kept an owner file link"
      var again = recvOf(2, 0, 1, x, 8.0, 9.0, @[x], figures(2, 1, 1), @[])
      again.shotRevision = d.scalar("SELECT shot_revision FROM job_meta WHERE id = 1")
      doAssert d.commitJobFile(again).status == jfsApplied
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 2,
        "the same receiver file added after Clear did not count"
      discard d

    block mixedAfterClear:
      var d = open(dir / "mixed-clear.vsdb", RecordsAppId, Migrations)
      let x = d.content(1)
      let y = d.content(2)
      d.station(8, 9)
      let id = d.lastInsertRowId
      let log = ShotInput(rows: @[ShotRow(inputRow: 1, timeUtcUs: some(1000'i64), valid: 1)])
      var counts = JobCountRow(expected: 1, loaded: 1,
        all: JobTraceCounts(traces: 1, nonKilled: 1, rmsSum: 6, rmsCount: 1,
          snrSum: -2.5, snrCount: 1, snrAbsSum: 2.5))
      counts.components[ComponentKind.ckVertical] = counts.all
      var file = recvOf(1, 0, 1, x, 8, 9, @[x], counts, @[JobKeyedRow(shot: 1000, counts: counts)])
      file.switches.receivers = jswAppend
      let first = d.mergeShotLog(log, answerShotPlan(d.planShotMerge(log), false))
      doAssert first.committed
      file.shotRevision = first.revision
      doAssert d.commitJobFile(file).status == jfsApplied
      let original = d.readRow(1, id)
      doAssert original.row.counts == counts
      var second = file
      second.token = 2
      second.content = y
      second.adding[0].files = @[y]
      doAssert d.commitJobFile(second).status == jfsApplied
      doAssert d.scalar("SELECT mixed_append FROM job_receiver") == 1
      d.clearShotTable()
      let imported = d.mergeShotLog(log, answerShotPlan(d.planShotMerge(log), false))
      doAssert imported.committed
      file.shotRevision = imported.revision
      file.token = 3
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == original
      let removed = d.removeJobFiles(JobFileRemove(files: @[JobRemoveFile(content: x,
        readable: true, path: "x", owners: file.owners, destinations: file.destinations)]))
      doAssert removed[0].status == jfsApplied
      doAssert d.readRow(1, id).row == JobStoredRow(), "Remove after Clear left receiver counts"
      file.token = 4
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == original, "re-adding after Clear changed the first add's figures"
      d.close()

    block overwriteVoid:
      var d = open(dir / "overwrite-void.vsdb", RecordsAppId, Migrations)
      d.shot(1000)
      d.shot(2000)
      d.exec "UPDATE job_source SET valid = 0 WHERE time_utc_us = 2000"
      d.station(3, 4)
      let id = d.lastInsertRowId
      let counts = figures(1, 1, 1, 2, 1)
      let seed = fileOf(1, 0, 1, d.content(1), 0, @[JobKeyedRow(shot: 1000, counts: counts)],
        @[JobKeyedRow(line: 3, point: 4, counts: counts)], @[])
      doAssert d.commitJobFile(seed).status == jfsApplied
      let before = d.readRow(1, id)
      doAssert before.row.counts.all.rmsSum == 2
      let switches = JobSwitches(sources: jswOverwrite, receivers: jswOverwrite)
      var file = fileOf(2, 0, 1, d.content(2), 0, @[JobKeyedRow(shot: 2000, counts: counts)],
        @[JobKeyedRow(line: 3, point: 4)], @[], switches)
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == before, "a void shot's first Overwrite erased its receiver"
      file.token = 3
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == before, "a repeated void file reset its receiver"
      file.token = 4
      file.content = d.content(3)
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == before, "replacing a void file reset its receiver"
      file.token = 5
      file.content = d.content(4)
      file.switches.sources = jswAppend
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.readRow(1, id) == before, "appending a void file reset its receiver"
      doAssert d.isNull("SELECT reset_rev FROM job_receiver")
      d.close()

    block replaceVoid:
      for initiallyVoid in [false, true]:
        var d = open(dir / ("void-" & $initiallyVoid & ".vsdb"), RecordsAppId, Migrations)
        let g = d.grid()
        let a = d.content(1)
        let b = d.content(2)
        d.shot(1000)
        let shotId = d.lastInsertRowId
        d.exec "UPDATE job_source SET source_line = 10, shot_point = 1"
        d.station(3, 4)
        let id = d.lastInsertRowId
        let edit = ShotEdit(shot: shotId, column: ShotColumn(role: "status"), value: "0",
          fields: {sfStatus}, typed: ShotRow(statusText: "0", valid: 0))
        if initiallyVoid:
          doAssert d.editShotCell(edit).done
        var counts = JobCountRow(expected: 1, loaded: 1,
          all: JobTraceCounts(traces: 1, nonKilled: 1, rmsSum: 6, rmsCount: 1))
        counts.components[ComponentKind.ckVertical] = counts.all
        var file = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: counts)],
          @[JobKeyedRow(line: 3, point: 4)], @[])
        if not initiallyVoid:
          file.destinations[0].counts = counts
        file.shotRevision = d.scalar("SELECT shot_revision FROM job_meta")
        doAssert d.commitJobFile(file).status == jfsApplied
        if not initiallyVoid:
          doAssert d.readRow(1, id).row.counts == counts
          let calls = ShotCallSet(shots: @[ShotCalls(time: 1000, line: 10, point: 1,
            viaX: @[CalledStation(line: 3, point: 4)])])
          doAssert d.editShotCell(edit, calls).done
        let before = d.readRow(1, id)
        doAssert before.row.counts == JobCountRow()
        file.token = 2
        file.content = b
        file.shotRevision = d.scalar("SELECT shot_revision FROM job_meta")
        file.destinations[0].counts = JobCountRow()
        doAssert d.commitJobFile(file).status == jfsApplied
        doAssert d.scalar("SELECT content_id FROM job_source") == int64(b)
        doAssert d.readRow(1, id) == before, "replacing a void shot changed its receiver"
        doAssert d.scalar("SELECT count(*) FROM job_bin") == 0
        d.close()

      block twoCalls:
        # Different components at the two stations leave the split unknown.
        const Kinds = [ComponentKind.ckVertical, ckInline]
        proc pairFile(token, time: int64; content: ContentId; rms: float64): JobFileCommit =
          var owner = figures(2, 2, 2, 2 * rms, 2)
          owner.all.faults[qfClipped] = 2
          var rows: seq[JobKeyedRow] = @[]
          for i, kind in Kinds:
            var counts = figures(1, 1, 1, rms, 1)
            counts.components[kind] = counts.all
            owner.components[kind] = counts.all
            rows.add JobKeyedRow(line: 3, point: float64(4 + i), counts: counts)
          result = fileOf(token, 0, 1, content, 0, @[JobKeyedRow(shot: time, counts: owner)],
            rows, @[])

        var d = open(dir / "void-pair.vsdb", RecordsAppId, Migrations)
        d.shot(1000)
        d.shot(2000)
        let shotId = d.lastInsertRowId
        d.exec "UPDATE job_source SET source_line = 10, shot_point = 1 WHERE time_utc_us = 2000"
        d.station(3, 4)
        let first = d.lastInsertRowId
        d.station(3, 5)
        let ids = [first, d.lastInsertRowId]
        let calls = ShotCallSet(shots: @[ShotCalls(time: 2000, line: 10, point: 1,
          viaX: @[CalledStation(line: 3, point: 4), CalledStation(line: 3, point: 5)])])
        let seed = pairFile(1, 1000, d.content(1), 2)
        let a = pairFile(2, 2000, d.content(2), 6)
        doAssert d.commitJobFile(seed).status == jfsApplied
        doAssert d.commitJobFile(a).status == jfsApplied
        let voidShot = ShotEdit(shot: shotId, column: ShotColumn(role: "status"), value: "0",
          fields: {sfStatus}, typed: ShotRow(statusText: "0", valid: 0))
        doAssert d.editShotCell(voidShot, calls).done
        let before = [d.readRow(1, ids[0]), d.readRow(1, ids[1])]
        for i, kind in Kinds:
          let row = before[i].row
          doAssert row.counts.expected == 1 and row.counts.loaded == 1
          doAssert row.counts.all.traces == 2 and row.errors.all.traces == 1
          doAssert row.counts.all.faults[qfClipped] == 2 and row.errors.all.faults[qfClipped] == 1
          doAssert row.counts.all.rmsSum == 8 and row.errors.all.rmsSum == 4
          doAssert row.counts.components[kind].rmsSum == 8
          doAssert row.errors.components[kind].rmsSum == 4
        var b = pairFile(3, 2000, d.content(3), 10)
        b.shotRevision = d.scalar("SELECT shot_revision FROM job_meta")
        for row in b.destinations.mitems:
          row.counts = JobCountRow()
        doAssert d.commitJobFile(b).status == jfsApplied
        doAssert d.readRow(0, shotId).row.counts.all.rmsSum == 20
        for i, id in ids:
          doAssert d.readRow(1, id) == before[i], "replacement debited a void two-call shot"
        let restore = ShotEdit(shot: shotId, column: ShotColumn(role: "status"), value: "1",
          fields: {sfStatus}, typed: ShotRow(statusText: "1", valid: 1))
        doAssert d.editShotCell(restore, calls).done
        for id in ids:
          let row = d.readRow(1, id).row
          doAssert row.counts.expected == 2 and row.counts.loaded == 2
          doAssert row.counts.all.rmsSum == 8 and row.errors.all.rmsSum == 8

    block addAndReplaceVoid:
      for receivers in [jswAppend, jswOverwrite]:
        var d = open(dir / ("void-add-" & $receivers & ".vsdb"), RecordsAppId, Migrations)
        d.shot(1000)
        d.shot(2000)
        d.exec "UPDATE job_source SET valid = 0 WHERE time_utc_us = 2000"
        d.station(3, 4)
        let id = d.lastInsertRowId
        var credited = JobCountRow(expected: 1, loaded: 1,
          all: JobTraceCounts(traces: 1, snrSum: -2.5, snrCount: 1, snrAbsSum: 2.5))
        credited.components[ComponentKind.ckVertical] = credited.all
        var switches = defaultSwitches(jgkShot)
        switches.receivers = receivers
        let valid = fileOf(1, 0, 1, d.content(1), 0, @[JobKeyedRow(shot: 1000, counts: credited)],
          @[JobKeyedRow(line: 3, point: 4, counts: credited)], @[], switches)
        doAssert d.commitJobFile(valid).status == jfsApplied
        let before = d.readRow(1, id)
        let reset = d.scalar("SELECT coalesce(reset_rev, 0) FROM job_receiver")
        for token in 2'i64..3'i64:
          let added = fileOf(token, 0, 1, d.content(int(token)), 0,
            @[JobKeyedRow(shot: 2000, counts: credited)], @[JobKeyedRow(line: 3, point: 4)],
            @[], switches)
          doAssert d.commitJobFile(added).status == jfsApplied
          doAssert d.readRow(1, id) == before and
            d.scalar("SELECT coalesce(reset_rev, 0) FROM job_receiver") == reset,
            "a void shot's file changed another shot's receiver credit"
        d.close()

    block clearShotSnrAgain:
      # A shot file appends to its receiver; Clear drops that receiver's SNR with
      # its other figures, so the same file added again, after the shot log is
      # imported again, gives the first totals.
      let d = open(dir / "clear-snr.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      var measured = figures(1, 1, 1)
      measured.all.snrSum = -4.5
      measured.all.snrCount = 3
      measured.all.snrAbsSum = 4.5
      let one = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: measured, bin: 1)], @[])
      doAssert d.commitJobFile(one).status == jfsApplied
      doAssert d.flt("SELECT snr_sum FROM job_receiver") == -4.5
      d.clearShotTable()
      d.shot(1000)
      var again = one
      again.token = 2
      again.shotRevision = d.scalar("SELECT shot_revision FROM job_meta WHERE id = 1")
      doAssert d.commitJobFile(again).status == jfsApplied
      doAssert d.flt("SELECT snr_sum FROM job_receiver") == -4.5 and
        d.scalar("SELECT snr_count FROM job_receiver") == 3 and
        d.flt("SELECT snr_abs_sum FROM job_receiver") == 4.5,
        "the same shot file added after Clear doubled its receiver's SNR"
      discard d

    block skippedCreditsNothing:
      # A file decide skips credits no row on the other side and no bin.
      let d = open(dir / "skip.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      let one = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 1, 1), bin: 1)],
        @[JobBinDelta(bin: 1, fold: 1)])
      doAssert d.commitJobFile(one).status == jfsApplied
      var again = one
      again.token = 2
      doAssert d.commitJobFile(again).status == jfsApplied
      doAssert d.loadedAt(3.0) == 1, "the same shot file added again credited its receiver"
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == 1
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 1
      discard d

    block grownReceiverSet:
      # Day 1 adds X; a later add of {X, B} reads only B. Adding {X, B} again adds nothing.
      let d = open(dir / "days.vsdb", RecordsAppId, Migrations)
      let x = d.content(1)
      let b = d.content(2)
      d.station(8.0, 9.0)
      d.shot(1000)
      d.shot(2000)
      let first = @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))]
      let second = @[JobKeyedRow(shot: 2000, counts: figures(1, 1, 1))]
      doAssert d.commitJobFile(recvOf(1, 0, 1, x, 8.0, 9.0, @[x], figures(2, 1, 1),
        first)).status == jfsApplied
      for token in 2'i64 .. 3:
        doAssert d.commitJobFile(recvOf(token, 0, 2, x, 8.0, 9.0, @[x, b], figures(2, 1, 1),
          first)).status == jfsApplied
        doAssert d.commitJobFile(recvOf(token, 1, 2, b, 8.0, 9.0, @[x, b], figures(2, 1, 1),
          second)).status == jfsApplied
        doAssert d.loadedOf(1000) == 1 and d.loadedOf(2000) == 1,
          "a receiver file already counted credited its shots again"
        doAssert d.scalar("SELECT loaded_sources FROM job_receiver") == 2
      discard d

    block ownersDecideApart:
      # A two-shot file: each destination row and bin follows the shot that calls it.
      let d = open(dir / "two.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      var both = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: seen(1, 1, 1)),
        JobKeyedRow(shot: 2000, counts: seen(1, 1, 1))],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: seen(1, 1, 1), bin: 1, owner: 0),
        JobKeyedRow(line: 2.0, point: 2.0, counts: seen(1, 1, 1), bin: 2, owner: 1)],
        @[JobBinDelta(bin: 1, fold: 1, owner: 0), JobBinDelta(bin: 2, fold: 1, owner: 1)])
      var unnamed = both
      unnamed.destinations[1].owner = -1
      doAssert d.commitJobFile(unnamed).status == jfsRejected,
        "a destination of a two-owner file named no owner"
      doAssert d.commitJobFile(both).status == jfsApplied
      doAssert d.commitJobFile(fileOf(2, 0, 1, b, g,
        @[JobKeyedRow(shot: 2000, counts: seen(1, 1, 1))],
        @[JobKeyedRow(line: 2.0, point: 2.0, counts: seen(1, 1, 1), bin: 2)],
        @[JobBinDelta(bin: 2, fold: 1)])).status == jfsApplied
      both.token = 3
      doAssert d.commitJobFile(both).status == jfsApplied
      doAssert d.loadedAt(1.0) == 1, "a shot that skipped its file credited its receiver"
      doAssert d.loadedAt(2.0) == 1
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 1,
        "a shot that skipped its file added its bins"
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 2") == 1,
        "a replaced shot's bins were not taken off"
      discard d

    block reexportedTwoShots:
      # Other bytes for a two-shot file replace each shot, and each shot's old share
      # comes off the receiver and bin that shot calls, exactly.
      let d = open(dir / "reexport.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let a2 = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      # Shot 2000 calls its receiver and sees nothing there.
      var file = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: seen(1, 1, 1)),
        JobKeyedRow(shot: 2000, counts: seen(1, 0, 0))],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: seen(1, 1, 1), bin: 1, owner: 0),
        JobKeyedRow(line: 2.0, point: 2.0, counts: seen(1, 0, 0), bin: 2, owner: 1)],
        @[JobBinDelta(bin: 1, fold: 1, owner: 0)])
      doAssert d.commitJobFile(file).status == jfsApplied
      file.token = 2
      file.content = a2
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.loadedAt(1.0) == 1 and d.loadedAt(2.0) == 0,
        "a re-exported two-shot file took one shot's share off for both"
      doAssert d.scalar("SELECT sum(expected_sources) FROM job_receiver") == 2
      doAssert d.flt("SELECT sum(error_loaded) FROM job_receiver") == 0.0
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 1
      doAssert d.scalar("SELECT count(*) FROM job_bin WHERE crossline = 2") == 0
      discard d

    block oppositeOverwrite:
      # Other bytes for a shot under R overwrite: the receiver is reset, and the old
      # file's bins come off the fold.
      let d = open(dir / "opposite.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let a2 = d.content(2)
      d.shot(1000)
      d.station(1.0, 1.0)
      let switches = JobSwitches(sources: jswOverwrite, receivers: jswOverwrite)
      var file = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: seen(1, 1, 1))],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: seen(1, 1, 1), bin: 1)],
        @[JobBinDelta(bin: 1, fold: 1)], switches)
      doAssert d.commitJobFile(file).status == jfsApplied
      file.token = 2
      file.content = a2
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.loadedAt(1.0) == 1
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 1") == 1,
        "an overwrite of the other side left a replaced shot's bins"
      doAssert d.flt("SELECT error_fold FROM job_bin WHERE crossline = 1") == 0.0
      discard d

    block reachesLastTheSelection:
      # A selection's reached keys go when it ends or a new selection starts.
      let d = open(dir / "reach.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.shot(2000)
      d.station(3.0, 4.0)
      let first = fileOf(1, 0, 2, a, 0, @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))],
        @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 1, 1))], @[])
      doAssert d.commitJobFile(first).status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_reached WHERE token = 1") == 2
      var newer = first
      newer.token = 2
      newer.content = b
      newer.owners = @[JobKeyedRow(shot: 2000, counts: figures(1, 1, 1))]
      doAssert d.commitJobFile(newer).status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_reached WHERE token = 1") == 0,
        "a new selection kept an earlier selection's reaches"
      doAssert d.scalar("SELECT count(*) FROM job_reached WHERE token = 2") == 2
      var last = newer
      last.ordinal = 1
      last.content = a
      last.owners = @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))]
      doAssert d.commitJobFile(last).status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_reached") == 0,
        "a finished selection kept its reaches"
      discard d

    block unclassifiedReplace:
      # SEG-Y trace id 1 is ckOther. One shot, four calls, counted then re-exported.
      let d = open(dir / "plain.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let a2 = d.content(2)
      let built = plainRows(dir)
      doAssert built.source.all.nonKilled == 4 and built.source.expected == 4 and
        built.source.components[ComponentKind.ckVertical].nonKilled == 0,
        "trace id 1 was classified: " & $built.source.all.nonKilled
      d.shot(1000)
      for i in 1..4:
        d.station(20.0, float64(i))
      var dests: seq[JobKeyedRow] = @[]
      for i, call in built.calls:
        dests.add JobKeyedRow(line: 20.0, point: float64(i + 1), counts: call, bin: 1)
      let bins = @[JobBinDelta(bin: 1, fold: built.source.all.nonKilled)]
      var file = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 1000, counts: built.source)],
        dests, bins)
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT non_killed FROM job_source") == 4
      doAssert not d.isNull("SELECT error_non_killed FROM job_source"),
        "a measured zero error was left unmeasured"
      doAssert d.scalar("SELECT non_killed FROM job_receiver WHERE point = 1") == 1
      doAssert d.scalar("SELECT fault_clipped FROM job_source") == built.source.all.faults[qfClipped]
      doAssert d.flt("SELECT rms_sum FROM job_source") == built.source.all.rmsSum
      d.exec "UPDATE job_source SET error_non_killed = 0.25"
      file.token = 2
      file.content = a2
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT fold FROM job_bin WHERE inline = 0 AND crossline = 1") == 4,
        "a re-exported unclassified shot doubled its fold"
      doAssert d.scalar("SELECT non_killed FROM job_receiver WHERE point = 1") == 1,
        "a re-exported unclassified shot doubled a receiver's non-killed count"
      doAssert d.flt("SELECT error_non_killed FROM job_receiver WHERE point = 1") == 1.0625,
        "a replaced owner's non-killed error was not read back"
      doAssert d.scalar("SELECT traces FROM job_receiver WHERE point = 1") == 1
      doAssert d.scalar("SELECT fault_clipped FROM job_receiver WHERE point = 1") == 1
      doAssert d.flt("SELECT rms_sum FROM job_receiver WHERE point = 1") == 2.0
      discard d

    block componentRoundTrip:
      # A named component's part figures, written from finishJobCountRows, survive a replace.
      let d = open(dir / "vertical.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      let a2 = d.content(2)
      let built = verticalRow(dir)
      doAssert built.source.components[ComponentKind.ckVertical].traces == 1
      doAssert built.source.components[ComponentKind.ckVertical].nonKilled == 1
      d.shot(2000)
      d.station(20.0, 1.0)
      let dest = @[JobKeyedRow(line: 20.0, point: 1.0, counts: built.call, bin: 1)]
      let bins = @[JobBinDelta(bin: 1, fold: built.source.all.nonKilled)]
      var file = fileOf(1, 0, 1, a, g, @[JobKeyedRow(shot: 2000, counts: built.source)],
        dest, bins)
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT comp_vertical FROM job_source") == 1
      doAssert d.scalar("SELECT traces FROM job_source_part WHERE component = 1") == 1
      doAssert d.scalar("SELECT fault_clipped FROM job_source_part WHERE component = 1") == 1
      doAssert d.flt("SELECT rms_sum FROM job_source_part WHERE component = 1") == 3.0
      doAssert d.scalar("SELECT rms_count FROM job_source_part WHERE component = 1") == 1
      file.token = 2
      file.content = a2
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT comp_vertical FROM job_receiver") == 1,
        "a re-exported component doubled its non-killed count"
      doAssert d.scalar("SELECT traces FROM job_receiver_part WHERE component = 1") == 1,
        "a re-exported component doubled its part"
      doAssert d.scalar("SELECT fault_clipped FROM job_receiver_part WHERE component = 1") == 1
      doAssert d.flt("SELECT rms_sum FROM job_receiver_part WHERE component = 1") == 3.0
      doAssert d.scalar("SELECT fold FROM job_bin WHERE inline = 0 AND crossline = 1") == 1
      discard d

    block roundTrip:
      # Rows from finishJobCountRows, stored by writeRow and read back by readRow, equal
      # the rows written in every figure and error the replace restores.
      let d = open(dir / "roundtrip.vsdb", RecordsAppId, Migrations)
      d.shot(1000)
      d.shot(3000)
      for i in 1..6:
        d.station(20.0, float64(i))
      let plain = plainRows(dir)
      d.roundTripRow(0, d.scalar("SELECT id FROM job_source WHERE time_utc_us = 1000"),
        storedOf(plain.source), "unclassified source")
      for i, call in plain.calls:
        d.roundTripRow(1, d.scalar("SELECT id FROM job_receiver WHERE point = " & $(i + 1)),
          storedOf(call), "unclassified receiver " & $(i + 1))
      let faults = faultRows(dir)
      for f in Faults:
        doAssert faults.source.all.faults[f] >= 1, "no fault of its category: " & $f
      doAssert faults.source.all.rmsCount >= 1 and faults.source.all.nonKilled <
        faults.source.all.traces, "the fault gather has no RMS or no killed trace"
      d.roundTripRow(0, d.scalar("SELECT id FROM job_source WHERE time_utc_us = 3000"),
        storedOf(faults.source), "fault source")
      for i, call in faults.calls:
        d.roundTripRow(1, d.scalar("SELECT id FROM job_receiver WHERE point = " & $(i + 1)),
          storedOf(call), "fault receiver " & $(i + 1))
      discard d

    block partKept:
      # A part row stays when a fault, an RMS balance or an error is its only figure.
      let d = open(dir / "part.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let a2 = d.content(2)
      d.shot(1000)
      d.station(1.0, 1.0)
      d.station(2.0, 2.0)
      var owner = JobCountRow(expected: 2)
      owner.components[ComponentKind.ckHydrophone].unusable = 1
      owner.components[ComponentKind.ckVertical].faults[qfClipped] = 1
      owner.components[ComponentKind.ckInline].rmsSum = 1.5
      let empty = JobCountRow(expected: 1)
      var file = fileOf(1, 0, 1, a, 0, @[JobKeyedRow(shot: 1000, counts: owner)],
        @[JobKeyedRow(line: 1.0, point: 1.0, counts: empty),
          JobKeyedRow(line: 2.0, point: 2.0, counts: empty)], @[])
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_source_part WHERE component = 1") == 1,
        "a fault-only component part was skipped"
      doAssert d.scalar("SELECT fault_clipped FROM job_source_part WHERE component = 1") == 1
      doAssert d.scalar("SELECT count(*) FROM job_source_part WHERE component = 2") == 1,
        "an RMS balance part was skipped"
      doAssert d.flt("SELECT rms_sum FROM job_source_part WHERE component = 2") == 1.5
      doAssert d.scalar("SELECT count(*) FROM job_source_part WHERE component = 3") == 0,
        "an empty component part was stored"
      file.token = 2
      file.content = a2
      file.owners[0].counts = JobCountRow()
      doAssert d.commitJobFile(file).status == jfsApplied
      doAssert d.scalar("SELECT count(*) FROM job_receiver_part WHERE receiver_id = " &
        "(SELECT id FROM job_receiver WHERE line = 1) AND component = 1") == 1,
        "an error-only component part was skipped"
      doAssert d.flt("SELECT error_clipped FROM job_receiver_part WHERE component = 1 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 0.5
      doAssert d.scalar("SELECT fault_clipped FROM job_receiver_part WHERE component = 1 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 0
      doAssert d.scalar("SELECT count(*) FROM job_receiver_part WHERE component = 0 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 1,
        "an error-only unusable part was skipped"
      doAssert d.flt("SELECT error_unusable FROM job_receiver_part WHERE component = 0 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 0.5
      doAssert d.scalar("SELECT count(*) FROM job_receiver_part WHERE component = 2 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 1,
        "an error-only RMS part was skipped"
      doAssert d.flt("SELECT error_rms_sum FROM job_receiver_part WHERE component = 2 " &
        "AND receiver_id = (SELECT id FROM job_receiver WHERE line = 1)") == 0.75
      discard d

    block partNullKept:
      let d = open(dir / "partnull.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      let switches = JobSwitches(sources: jswAppend, receivers: jswAppend)
      var owner = JobCountRow(expected: 1, loaded: 1)
      owner.all.traces = 1
      owner.components[ComponentKind.ckVertical].traces = 1
      owner.components[ComponentKind.ckVertical].faults[qfClipped] = 1
      doAssert d.commitJobFile(fileOf(1, 0, 2, a, 0,
        @[JobKeyedRow(shot: 1000, counts: owner)], @[], @[], switches)).status == jfsApplied
      doAssert d.commitJobFile(fileOf(1, 1, 2, b, 0,
        @[JobKeyedRow(shot: 1000, counts: owner)], @[], @[], switches)).status == jfsApplied
      doAssert d.scalar("SELECT mixed_append FROM job_source") == 1
      d.exec "UPDATE job_source_part SET fault_clipped = NULL WHERE component = 1"
      for table in ["job_source", "job_source_part"]:
        d.exec "UPDATE " & table & " SET snr_sum=NULL, snr_count=NULL, " &
          "error_snr_sum=NULL, error_snr_count=NULL, snr_abs_sum=NULL"
      let gone = d.removeJobFiles(JobFileRemove(files: @[JobRemoveFile(content: b,
        readable: true, path: "b.sgy", owners: @[JobKeyedRow(shot: 1000, counts: owner)])]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      doAssert d.isNull("SELECT fault_clipped FROM job_source_part WHERE component = 1"),
        "a rewritten part measured an unmeasured fault"
      for table in ["job_source", "job_source_part"]:
        for col in ["snr_sum", "snr_count", "error_snr_sum", "error_snr_count", "snr_abs_sum"]:
          doAssert d.isNull("SELECT " & col & " FROM " & table), table & "." & col & " changed"
      doAssert d.scalar("SELECT traces FROM job_source_part WHERE component = 1") == 2
      discard d

    block subtractMeasured:
      let d = open(dir / "subnull.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      d.shot(1000)
      doAssert d.commitJobFile(fileOf(1, 0, 1, a, 0,
        @[JobKeyedRow(shot: 1000, counts: figures(2, 1, 1))], @[], @[])).status == jfsApplied
      d.exec "UPDATE job_source SET expected_receivers=NULL, snr_sum=NULL, snr_count=NULL, " &
        "snr_abs_sum=NULL"
      var counts = figures(2, 1, 1)
      counts.all.snrSum = -1.25
      counts.all.snrCount = 1
      counts.all.snrAbsSum = 1.25
      counts.components[ComponentKind.ckVertical] = counts.all
      let gone = d.removeJobFiles(JobFileRemove(files: @[JobRemoveFile(content: a,
        readable: true, path: "a.sgy",
        owners: @[JobKeyedRow(shot: 1000, counts: counts)])]))
      doAssert gone[0].status == jfsApplied, $gone[0]
      for table in ["job_source", "job_source_part"]:
        doAssert d.flt("SELECT snr_sum FROM " & table) == 1.25, "subtracted SNR sum stayed NULL"
        doAssert d.scalar("SELECT snr_count FROM " & table) == -1, "subtracted count stayed NULL"
        doAssert d.flt("SELECT snr_abs_sum FROM " & table) == 0,
          table & " removal left negative magnitude"
        doAssert d.flt("SELECT error_snr_sum FROM " & table) == 1.25,
          table & " removal lost the SNR deficit"
      doAssert d.isNull("SELECT error_snr_count FROM job_source_part")
      doAssert not d.isNull("SELECT expected_receivers FROM job_source"),
        "a subtracted row left a measured figure unmeasured"
      discard d

    block replacementAfterReceiverOverwrite:
      let d = open(dir / "snr-debit.vsdb", RecordsAppId, Migrations)
      d.shot(1000)
      d.station(1, 1)
      var row = JobCountRow(expected: 1, loaded: 1,
        all: JobTraceCounts(traces: 1, nonKilled: 1, snrSum: -10, snrCount: 1, snrAbsSum: 10))
      row.components[ComponentKind.ckVertical] = row.all
      var file = fileOf(1, 0, 1, d.content(1), 0, @[JobKeyedRow(shot: 1000, counts: row)],
        @[JobKeyedRow(line: 1, point: 1, counts: row)], @[])
      doAssert d.commitJobFile(file).status == jfsApplied
      for table in ["job_receiver", "job_receiver_part"]:
        d.exec "UPDATE " & table & " SET snr_sum=3, snr_abs_sum=3, error_snr_sum=0.5"
      file.content = d.content(2)
      file.token = 2
      file.owners[0].counts = JobCountRow(expected: 1, loaded: 1)
      file.destinations[0].counts = file.owners[0].counts
      doAssert d.commitJobFile(file).status == jfsApplied
      for table in ["job_receiver", "job_receiver_part"]:
        doAssert d.flt("SELECT snr_abs_sum FROM " & table) == 0,
          table & " replacement left negative magnitude"
        doAssert d.flt("SELECT error_snr_sum FROM " & table) == 7.5
        doAssert d.flt("SELECT snr_sum FROM " & table) == 13

    block inputsChecked:
      # The project's gather kind and the shot table's revision at commit.
      let d = open(dir / "inputs.vsdb", RecordsAppId, Migrations)
      let a = d.content(1)
      let b = d.content(2)
      d.shot(1000)
      d.station(8.0, 9.0)
      doAssert d.commitJobFile(fileOf(1, 0, 1, a, 0,
        @[JobKeyedRow(shot: 1000, counts: figures(1, 1, 1))], @[], @[])).status == jfsApplied
      let other = d.commitJobFile(recvOf(2, 0, 1, b, 8.0, 9.0, @[b], figures(1, 1, 1), @[]))
      doAssert other.status == jfsRejected and other.why.find("shot gathers") >= 0,
        "a receiver gather was counted in a shot project: " & $other
      d.exec "UPDATE job_meta SET shot_revision = 5"
      var stale = fileOf(3, 0, 1, b, 0, @[JobKeyedRow(shot: 1000, counts: figures(1, 2, 2))],
        @[], @[])
      let late = d.commitJobFile(stale)
      doAssert late.status == jfsRejected and late.why.find("shot table changed") >= 0,
        "a file read against an older shot table was counted: " & $late
      doAssert d.loadedOf(1000) == 1
      stale.shotRevision = 5
      doAssert d.commitJobFile(stale).status == jfsApplied
      doAssert d.loadedOf(1000) == 2
      discard d
  finally:
    removeDir(dir)
  echo "tjobcountwrite: ok"

when isMainModule:
  main()
