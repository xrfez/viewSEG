## An accepted relation change on the stored job counts (D438). Replacing the calls A,B of
## a counted shot by B,C moves only the errors: every count, expectation, RMS, SNR and fold
## keeps its value. The survey worker finds what each station lost (identical content
## loses nothing). The same survey again, and an older one arriving late, charge
## nothing; a delayed O is charged once; the first relations of a side are taken
## without a charge; only the side the project counts by is charged; without the old
## plans every counted row is charged for its plan total.
##
## Seen to fail: without charging a bin, "a lost call left the fold certain"; without the
## first-identity check, "the first relations of a side were charged"; without the counted-side
## check, "an X change was charged in a receiver-gather job"; without the accepted-identity
## check, "the same relations charged again"; without the measured-row filter, a store error
## on an unmeasured row.
## Charging the signed SNR sum lost the error from cancelling measurements.

import std/[math, options, os, tables]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/jobs
import viewSEG/core/jobsurvey
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema]

proc tempFolder(): string =
  result = getTempDir() / ("tjobcounttemplatechange-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc num(d: Database; sql: string): float64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  result = if st.columnIsNull(0): NaN else: st.columnFloat(0)

proc dump(d: Database; sql: string): string =
  let st = d.prepare(sql)
  while st.step():
    for i in 0 ..< st.columnCount:
      result.add (if st.columnIsNull(i): "-" else: $st.columnFloat(i)) & " "
    result.add "\n"

const Figures = "loaded_receivers, traces, unusable, non_killed, comp_vertical, " &
  "fault_clipped, rms_sum, rms_count"

proc values(d: Database): string =
  ## Every stored count, expectation, RMS and fold: what a relation change keeps.
  d.dump("SELECT expected_receivers, " & Figures & " FROM job_source ORDER BY time_utc_us") &
    d.dump("SELECT expected_sources, loaded_sources, traces, rms_sum, rms_count " &
    "FROM job_receiver ORDER BY point") & d.dump("SELECT fold FROM job_bin")

proc errors(d: Database): string =
  d.dump("SELECT error_expected, error_loaded, error_clipped, error_rms_sum " &
    "FROM job_source ORDER BY time_utc_us") &
    d.dump("SELECT error_expected, error_loaded, error_traces FROM job_receiver " &
    "ORDER BY point") & d.dump("SELECT count_revision FROM job_meta")

func xCalls(points: varargs[float64]): ref SurveyGeometry =
  ## Source 10/1 calling receivers 1/p, one X record per call.
  result = new SurveyGeometry
  result[] = initSurveyGeometry()
  var relations: seq[SpsRelation] = @[]
  for i, p in points:
    relations.add SpsRelation(recordType: 'X', fieldRecord: int64(i + 1),
      recordIncrement: 1, srcLine: 10, srcPoint: 1, srcIndex: 1, fromChannel: 1,
      toChannel: 1, channelIncrement: 1, rcvLine: 1, fromReceiver: p, toReceiver: p,
      rcvIndex: 1)
  result[].addSps(SpsFile(relations: relations))

func oCalls(points: varargs[float64]): ref SurveyGeometry =
  ## Receiver 1/1 calling sources 10/p.
  result = new SurveyGeometry
  result[] = initSurveyGeometry()
  var relations: seq[SpsRelation] = @[]
  for i, p in points:
    relations.add SpsRelation(recordType: 'O', fieldRecord: int64(i + 1),
      recordIncrement: 1, srcLine: 1, srcPoint: 1, srcIndex: 1, fromChannel: 1,
      toChannel: 1, channelIncrement: 1, rcvLine: 10, fromReceiver: p, toReceiver: p,
      rcvIndex: 1)
  result[].addSps(SpsFile(relations: relations), rdReceiver)

proc counted(path, kind: string): Database =
  ## One counted shot at 10/1 (time 1000) that called receivers 1/1 and 1/2, both seen;
  ## receiver 1/1 counted twice; one bin of fold.
  result = open(path, RecordsAppId, Migrations)
  let input = ShotInput(fields: {sfStatus, sfSourceLine, sfShotPoint}, rows: @[ShotRow(
    inputRow: 1, timeUtcUs: some(1000'i64), sourceLine: some(10.0), shotPoint: some(1.0),
    statusText: "1", valid: 1)])
  doAssert result.mergeShotLog(input, answerShotPlan(result.planShotMerge(input),
    false)).committed
  result.replaceReceivers(@[JobReceiverRow(line: 1, point: 1), JobReceiverRow(line: 1,
    point: 2), JobReceiverRow(line: 1, point: 3)])
  result.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, " &
    "bin_across, first_inline, first_crossline, inlines, crosslines, made_at) " &
    "VALUES('t', 0, 0, 0, 1, 1, 0, 0, 1, 4, 1)"
  let g = result.lastInsertRowId
  result.exec "UPDATE job_meta SET gather_kind = '" & kind & "', counts_started = 1, " &
    "grid_id = " & $g
  result.exec """
UPDATE job_source SET template_receivers = 2, expected_receivers = 2, loaded_receivers = 2,
  traces = 2, unusable = 0, non_killed = 2, comp_vertical = 2, fault_clipped = 2,
  rms_sum = 4.0, rms_count = 2;
UPDATE job_receiver SET template_sources = 2, expected_sources = 2, loaded_sources = 2,
  traces = 2, rms_sum = 3.0, rms_count = 2 WHERE point = 1;
UPDATE job_receiver SET template_sources = 1, expected_sources = 1, loaded_sources = 1,
  traces = 1, rms_sum = 1.0, rms_count = 1 WHERE point = 2;
UPDATE job_receiver SET template_sources = 1 WHERE point = 3;
"""
  result.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold) VALUES(" & $g &
    ", 0, 0, 2)"

proc accept(d: Database; change: RelationChange) =
  ## The survey fill's write with `change`; the plan totals as the new survey has them.
  d.replaceSurvey(@[JobReceiverRow(line: 1, point: 1), JobReceiverRow(line: 1, point: 2),
    JobReceiverRow(line: 1, point: 3)], @[TemplateReceivers(line: 10, point: 1,
    receivers: 2)], true, keep = true, relations = change)

proc main*() =
  let dir = tempFolder()
  try:
    let (ab, bc, abAgain) = (xCalls(1.0, 2.0), xCalls(2.0, 3.0), xCalls(1.0, 2.0))
    let swap = relationChangeOf(addr ab[], addr bc[], JobContext())

    block worker:
      # A swap of A,B for B,C loses one call at the shot and one at A; identical content
      # loses nothing and has the same identity.
      doAssert swap.x.compared and swap.x.identity.len > 0 and
        swap.x.identity != identityOf(addr ab[], rdSource)
      doAssert swap.x.sources.len == 1 and swap.x.sources[0].point == 1 and
        swap.x.sources[0].removed == 1, "the shot's lost call was not found"
      doAssert swap.x.receivers.len == 1 and swap.x.receivers[0].point == 1 and
        swap.x.receivers[0].removed == 1, "the receiver that lost the call was not found"
      doAssert swap.o.identity.len == 0, "an absent O side was given an identity"
      let same = relationChangeOf(addr ab[], addr abAgain[], JobContext())
      doAssert same.x.identity == identityOf(addr ab[], rdSource) and
        same.x.sources.len == 0 and same.x.receivers.len == 0,
        "identical content lost calls"
      doAssert not relationChangeOf(nil, addr bc[], JobContext()).x.compared

    block onlyErrors:
      var d = counted(dir / "swap.vsdb", "shot")
      d.accept(relationChangeOf(nil, addr ab[], JobContext()))
      let first = d.errors
      doAssert d.num("SELECT error_expected FROM job_source").isNaN,
        "the first relations of a side were charged"
      let values = d.values
      d.accept(swap)
      doAssert d.values == values, "a relation change moved a stored value"
      doAssert d.num("SELECT error_expected FROM job_source") == 1 and
        d.num("SELECT error_loaded FROM job_source") == 1 and
        d.num("SELECT error_clipped FROM job_source") == 1 and
        d.num("SELECT error_rms_sum FROM job_source") == 2,
        "the shot's errors were not charged for its lost call"
      doAssert d.num("SELECT error_expected FROM job_receiver WHERE point = 1") == 1 and
        d.num("SELECT error_loaded FROM job_receiver WHERE point = 1") == 1,
        "the receiver that lost the call was not charged"
      doAssert d.num("SELECT error_expected FROM job_receiver WHERE point = 2").isNaN,
        "a receiver still called was charged"
      doAssert d.errors != first
      let charged = d.errors
      d.accept(swap)
      doAssert d.errors == charged, "the same relations charged again"
      d.accept(relationChangeOf(addr bc[], addr ab[], JobContext()))
      doAssert d.errors == charged, "older relations arriving again charged"
      doAssert d.values == values
      d.close()

    block snrCancellationChargesRelations:
      for (positive, negative) in [(1.0, -1.0), (10.0, -10.0), (20.0, -20.0), (10.0, -9.5)]:
        var d = counted(dir / ("snr-template-" & $positive & "-" & $negative & ".vsdb"), "shot")
        let sum = positive + negative
        let magnitude = positive - negative
        let counts = "snr_sum = " & $sum & ", snr_count = 2, snr_abs_sum = " & $magnitude
        d.exec "UPDATE job_source SET " & counts
        d.exec "UPDATE job_receiver SET " & counts & " WHERE point = 1"
        d.accept(relationChangeOf(nil, addr ab[], JobContext()))
        d.accept(swap)
        for (table, where) in [("job_source", ""), ("job_receiver", " WHERE point = 1")]:
          doAssert d.num("SELECT error_snr_sum FROM " & table & where) == magnitude / 2,
            "template change lost the SNR magnitude charge"
          doAssert d.num("SELECT error_snr_count FROM " & table & where) == 1
          doAssert d.num("SELECT snr_sum FROM " & table & where) == sum and
            d.num("SELECT snr_count FROM " & table & where) == 2 and
            d.num("SELECT snr_abs_sum FROM " & table & where) == magnitude
        d.close()

    block delayedO:
      # In a receiver-gather job the O side counts: a delayed O is charged once, the X
      # side not at all.
      var d = counted(dir / "o.vsdb", "receiver")
      let (o1, o2) = (oCalls(1.0, 2.0), oCalls(2.0, 3.0))
      d.accept(relationChangeOf(nil, addr ab[], JobContext()))
      d.accept(relationChangeOf(nil, addr o1[], JobContext()))
      d.accept(relationChangeOf(addr ab[], addr bc[], JobContext()))
      doAssert d.num("SELECT error_expected FROM job_source").isNaN,
        "an X change was charged in a receiver-gather job"
      let before = d.errors
      let delayed = relationChangeOf(addr o1[], addr o2[], JobContext())
      d.accept(delayed)
      doAssert d.num("SELECT error_expected FROM job_receiver WHERE point = 1") == 1 and
        d.num("SELECT error_loaded FROM job_receiver WHERE point = 1") == 1,
        "the delayed O was not charged"
      let once = d.errors
      doAssert once != before
      d.accept(delayed)
      d.accept(relationChangeOf(addr o2[], addr o1[], JobContext()))
      doAssert d.errors == once, "the delayed O or an older O charged again"
      d.close()

    block notInMemory:
      # Reopened with other relations and no old plans: every counted row is charged
      # for its plan total; the same relations after that charge nothing.
      var d = counted(dir / "reopen.vsdb", "shot")
      d.accept(relationChangeOf(nil, addr ab[], JobContext()))
      let values = d.values
      d.close()
      d = open(dir / "reopen.vsdb", RecordsAppId, Migrations)
      d.accept(relationChangeOf(nil, addr ab[], JobContext()))
      doAssert d.num("SELECT error_expected FROM job_source").isNaN,
        "the same survey restored was charged"
      d.accept(relationChangeOf(nil, addr bc[], JobContext()))
      doAssert d.num("SELECT error_expected FROM job_source") == 2 and
        d.num("SELECT error_expected FROM job_receiver WHERE point = 2") == 1,
        "without the old plans a counted row was not charged for its plan total"
      doAssert d.num("SELECT error_expected FROM job_receiver WHERE point = 3").isNaN,
        "a row never counted was charged"
      doAssert d.values == values
      d.close()

    block foldError:
      # A lost call in the occupied bin and a gained call in a new one charge error_fold.
      # The fold stays. A gained station is not charged on its row. A new fold-0 row is
      # stored, so the fold dump changes; the occupied bin's fold does not.
      var sources = initTable[(float64, float64), Coordinates]()
      var receivers = initTable[(float64, float64), Coordinates]()
      sources[(10.0, 1.0)] = Coordinates(x: 0.2, y: 0.2)
      receivers[(1.0, 1.0)] = Coordinates(x: 0.2, y: 0.2)
      receivers[(1.0, 3.0)] = Coordinates(x: 0.2, y: 2.2)
      let grid = gridBinning(0, 0, 0, crosslineSpacing = 1.0, inlineSpacing = 1.0,
        inlines = 1, crosslines = 4, firstInline = 0, firstCrossline = 0)
      let placed = relationChangeOf(addr ab[], addr bc[], JobContext(), grid, sources,
        receivers)
      doAssert placed.x.receivers.len == 1 and placed.x.receivers[0].point == 1,
        "a gained call was charged to a receiver"
      doAssert placed.x.foldBins.len == 2, "a lost or gained call had no bin"
      var d = counted(dir / "fold.vsdb", "shot")
      d.accept(relationChangeOf(nil, addr ab[], JobContext()))
      d.accept(placed)
      doAssert d.num("SELECT fold FROM job_bin WHERE inline = 0 AND crossline = 0") == 2,
        "a relation change moved a stored fold"
      doAssert d.num("SELECT error_fold FROM job_bin WHERE inline = 0 AND crossline = 0") == 1,
        "a lost call left the fold certain"
      doAssert d.num("SELECT fold FROM job_bin WHERE inline = 0 AND crossline = 1") == 0
      doAssert d.num("SELECT error_fold FROM job_bin WHERE inline = 0 AND crossline = 1") == 1,
        "a gained call left the fold certain"
      doAssert d.num("SELECT error_expected FROM job_receiver WHERE point = 3").isNaN,
        "a receiver that only gained a call was charged"
      d.close()
  finally:
    removeDir(dir)

when isMainModule:
  main()
