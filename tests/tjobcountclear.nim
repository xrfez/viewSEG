## Clear job counts (`clearJobCounts`), the same operation as a confirmed kind
## change. One transaction zeros every count, planned total, RMS, SNR, field error and
## fold, and empties the owned links and the reached state. The survey, the shot
## log, its text and validity, and the preplots stay. The generation advances, so
## a writer that read the old one is rejected, and the same bytes can be added
## again. A failure during the kind change leaves the kind and the counts.
##
## Seen to fail: without the generation check, "a writer from before Clear was
## counted". Without the transaction, "a failed kind change left the new kind".
## Without the SNR reset, a count survived Clear. Without SNR bindings the same
## bytes failed to restore their signed sum and weight on both sides.
## Without keeping the shot text, "the shot log's text was cleared".

import std/[assertions, os, strutils]
import viewSEG/core/store/db
import viewSEG/core/[components, qualityreport]
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobcountwrite, queries, schema]

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountclear-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc isNull(d: Database; sql: string): bool =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnIsNull(0)

proc text(d: Database; sql: string): string =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnText(0)

proc content(d: Database; n: int): ContentId =
  d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
    $n & ", " & $n & ", 1, 1, 0)"
  ContentId(d.lastInsertRowId)

proc shot(d: Database; time: int64) =
  d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
    "source_type, source_id) VALUES(" & $time & ", 1, 'live', 1, 'airgun', 's1')"

proc station(d: Database; line, point: float64) =
  d.exec "INSERT INTO job_receiver(line, point) VALUES(" & $line & ", " & $point & ")"

proc grid(d: Database): int64 =
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 0, 0, 0, " &
    "1, 1, 0, 0, 2, 4, 1)"
  d.lastInsertRowId

proc figures(expected, loaded, traces: int64): JobCountRow =
  result.expected = expected
  result.loaded = loaded
  result.all.traces = traces
  result.all.nonKilled = traces
  result.all.rmsSum = 10.0
  result.all.rmsCount = 2
  result.all.snrSum = -2.5
  result.all.snrCount = 1
  result.all.snrAbsSum = 2.5
  result.components[ckHydrophone] = result.all
  result.all.faults[qfClipped] = 1

proc fileOf(token: int64; content: ContentId; grid: int64; generation: int64): JobFileCommit =
  JobFileCommit(token: token, ordinal: 0, files: 1, kind: jgkShot,
    switches: defaultSwitches(jgkShot), content: content, grid: grid,
    generation: generation,
    owners: @[JobKeyedRow(shot: 1000, counts: figures(8, 5, 5))],
    destinations: @[JobKeyedRow(line: 3.0, point: 4.0, counts: figures(1, 1, 2), bin: 1)],
    bins: @[JobBinDelta(bin: 1, fold: 2)])

proc counted(d: Database): bool =
  for table in ["job_source", "job_receiver", "job_source_part", "job_receiver_part"]:
    doAssert d.scalar("SELECT count(*) FROM " & table & " WHERE snr_sum=-2.5 AND " &
      "snr_count=1 AND snr_abs_sum=2.5 AND error_snr_sum=0 AND error_snr_count=0") == 1,
      table & " lost SNR"
  result = not d.isNull("SELECT expected_receivers FROM job_source") and
    d.scalar("SELECT expected_receivers FROM job_source") == 8 and
    d.scalar("SELECT loaded_receivers FROM job_source") == 5 and
    d.scalar("SELECT traces FROM job_source") == 5 and
    d.scalar("SELECT fault_clipped FROM job_source") == 1 and
    d.scalar("SELECT rms_count FROM job_source") == 2 and
    d.scalar("SELECT owned FROM job_source") == 1 and
    d.scalar("SELECT fold FROM job_bin") == 2 and
    d.scalar("SELECT count(*) FROM job_owner_file") == 1

proc cleared(d: Database): bool =
  for table in ["job_source", "job_receiver"]:
    for col in ["snr_sum", "snr_count", "error_snr_sum", "error_snr_count", "snr_abs_sum"]:
      doAssert d.isNull("SELECT " & col & " FROM " & table), table & "." & col & " survived Clear"
  const Nulls = ["template_receivers", "expected_receivers", "loaded_receivers",
    "traces", "unusable", "non_killed", "comp_hydrophone", "comp_vertical",
    "comp_inline", "comp_crossline", "fault_clipped", "rms_sum", "rms_count",
    "content_id", "contribution_rev", "reset_rev", "error_expected", "error_traces",
    "error_rms_sum", "error_rms_count", "error_clipped"]
  for col in Nulls:
    if not d.isNull("SELECT " & col & " FROM job_source"):
      return false
  if d.scalar("SELECT owned FROM job_source") != 0: return false
  if d.scalar("SELECT mixed_append FROM job_source") != 0: return false
  const RNulls = ["template_sources", "expected_sources", "loaded_sources", "traces",
    "rms_sum", "rms_count", "content_id", "error_loaded", "error_traces"]
  for col in RNulls:
    if not d.isNull("SELECT " & col & " FROM job_receiver"):
      return false
  d.scalar("SELECT owned FROM job_receiver") == 0 and
    d.scalar("SELECT count(*) FROM job_owner_file") == 0 and
    d.scalar("SELECT count(*) FROM job_reached") == 0 and
    d.scalar("SELECT count(*) FROM job_applied") == 0 and
    d.scalar("SELECT count(*) FROM job_bin") == 0 and
    d.scalar("SELECT count(*) FROM job_source_part") == 0 and
    d.scalar("SELECT count(*) FROM job_receiver_part") == 0 and
    d.scalar("SELECT counts_started FROM job_meta") == 0 and
    d.isNull("SELECT selection_token FROM job_meta")

proc kept(d: Database): bool =
  d.scalar("SELECT valid FROM job_source") == 1 and
    d.text("SELECT status_text FROM job_source") == "live" and
    d.text("SELECT source_type FROM job_source") == "airgun" and
    d.text("SELECT value FROM job_source_text") == "kept" and
    d.scalar("SELECT count(*) FROM job_receiver") == 1 and
    d.scalar("SELECT count(*) FROM preplot_receiver") == 1 and
    d.scalar("SELECT count(*) FROM preplot_source") == 1 and
    d.scalar("SELECT count(*) FROM job_source") == 1

proc main*() =
  let dir = tempFolder()
  try:
    block clearKeepsAndRejects:
      let d = open(dir / "clear.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      d.exec "INSERT INTO shot_column(name) VALUES('note')"
      d.exec "INSERT INTO job_source_text(source_id, column_id, value) " &
        "VALUES(1, 1, 'kept')"
      d.exec "INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) " &
        "VALUES(1,'sps','RS','survey.sps','survey.sps',0,'')"
      d.exec "INSERT INTO preplot_receiver(line_key,point_key,idx,code,line,point,easting,file)" &
        " VALUES('1.5','2.5',1,'',1.5,2.5,9,1)"
      d.exec "INSERT INTO preplot_source(line_key,point_key,idx,code,line,point,file)" &
        " VALUES('4.0','5.0',1,'',4,5,1)"
      d.exec "UPDATE job_source SET template_receivers = 12"
      let ans = d.commitJobFile(fileOf(1, a, g, 0))
      doAssert ans.status == jfsApplied, $ans
      doAssert d.counted, "the file was not counted"
      d.exec "INSERT INTO job_source_part(source_id, component, traces) VALUES(1, 1, 3)"
      let cleared = d.clearJobCounts(JobCountClear())
      doAssert cleared.generation == 1 and cleared.revision == 2, $cleared.generation
      doAssert d.cleared, "a count, an error, a link or a bin survived Clear"
      doAssert d.kept, "the shot log, its text or a preplot was cleared"
      doAssert d.text("SELECT gather_kind FROM job_meta") == "shot",
        "Clear took the project's kind"
      let stale = d.commitJobFile(fileOf(2, a, g, 0))
      doAssert stale.status == jfsRejected and "cleared" in stale.why, $stale
      doAssert d.cleared, "a writer from before Clear was counted"
      let again = d.commitJobFile(fileOf(3, a, g, cleared.generation))
      doAssert again.status == jfsApplied, $again
      doAssert d.counted, "the same bytes could not be added after Clear"
      discard d

    block kindChangeRollsBack:
      let d = open(dir / "kind.vsdb", RecordsAppId, Migrations)
      let g = d.grid()
      let a = d.content(1)
      d.shot(1000)
      d.station(3.0, 4.0)
      let ans = d.commitJobFile(fileOf(1, a, g, 0))
      doAssert ans.status == jfsApplied, $ans
      var why = ""
      try:
        discard d.clearJobCounts(JobCountClear(setKind: true, kind: jgkReceiver,
          failAfter: 1))
      except StoreError as e:
        why = e.msg
      doAssert "kind change" in why, why
      doAssert d.text("SELECT gather_kind FROM job_meta") == "shot",
        "a failed kind change left the new kind"
      doAssert d.counted, "a failed kind change cleared the counts"
      doAssert d.scalar("SELECT generation FROM job_meta") == 0,
        "a failed kind change advanced the generation"
      discard d
  finally:
    removeDir(dir)
  echo "tjobcountclear: ok"

when isMainModule:
  main()
