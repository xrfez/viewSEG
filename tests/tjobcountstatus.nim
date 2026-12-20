## A shot's status change on the stored job counts. A measured shot turned void (by a
## status edit, an import's merge, or removed by one) comes off the receiver rows and
## the fold it was counted on, in the same transaction as the write; turned valid again
## it goes back on. A full shot moves exactly, a partial one moves its plan and keeps
## the rest in the errors and the bins' balance, a killed shot moves no fold, a shot
## never measured moves nothing. A void and then a restore give the same counts. A write
## without the calls it needs writes nothing and names the shots. A failure part way
## leaves nothing. Clearing the shot table drops the shots' credit. A new shot at a
## removed one's time starts with no results. Reopening changes nothing.
##
## The worker places a call with the survey join it is given, at the shot's stored index: a
## reshoot listed as index 2 comes off its own bins, and a survey file loaded after the
## join was made changes nothing (the worker has no way to the survey but that join; this
## one was not seen to fail). A bin row is found by the grid's first line numbers. A
## bin that holds less than a void takes stays at zero, the stored fold can still be read,
## and the restore gives back what the void took.
##
## Seen to fail: without moving part rows, "a one-call void left the component fault";
## without the worker placing the calls (`placeCalls` skipped), "a void did not take the
## fold off"; with the index left out of the key the join places (`binOf`), "the call of
## shot 2 at receiver 1.0 is in bin 1, not its midpoint's 2"; with it not read from the
## shot's row (`flipsOf`), "the store did not name the shot's stored index"; with
## the grid's first lines left out of a bin's row (`moveBins`), "a void on a grid that
## starts at line 3 moved another row"; without the floor, "a void took a bin below zero";
## without the deficit kept in the balance, "a bin at the floor did not keep the deficit";
## without the restore leaving it off, "the restore did not give back what the void took";
## without asking for calls, a merge or an edit "a flip without its calls";
## without the measured check, "removing a never-measured shot asked for calls"; without the
## credit check, "a repeated void moved the counts again"; without the station check, "calls
## found at another station were taken"; without the never-credited skip, "a receiver never
## credited gave a shot back"; without the clamp, "a count went below zero or lost its
## deficit"; without the grid check, "calls on another grid moved the fold"; without
## Clear dropping the SNR columns (`ResetReceiverCreditSql`), "Clear left the
## receivers' SNR totals".
## Omitting the ownership reset left a receiver marked as a mixed append after Clear.
## Leaving SNR out of the status moves kept a voided shot's signed total and weight.
## Applying the count floor to the signed sum lost negative dB on restore.
## Subtracting the full magnitude after a receiver overwrite left −7 dB on the receiver
## and its component. Omitting the deficit from either error lost 7 dB.
## Using signed sums to charge partial moves lost the SNR error on cancellation.
## Checking only the signed sum and counts for emptiness lost a part's remaining exposure.
## Using only the signed sum and weight to detect credit left exposure behind on a void.
## Updating a sum on a magnitude-only move wrote zero to an unmeasured signed sum.
## Charging an unmeasured receiver wrote a zero error where the field should stay NULL.
## Reading a NULL magnitude as a value kept an empty part. Writing it as a value raised
## an UnpackDefect.
## Including zero-count balances in the SNR summary made the mean +5 dB after the void.

import std/[assertions, atomics, math, options, os, times]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[filekinds, inbox, jobs, joinedsurvey, survey]
import viewSEG/core/store/db
import viewSEG/core/records/[foldread, jobcountread, jobqueries, schema, storeprotocol, storethread]
import viewSEG/core/app/shotcalls
from viewSEG/core/app/shottable import ShotEditSink, editShotSpec, editShotWork
import utils/waiting

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountstatus-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc num(d: Database; sql: string): float64 =
  ## The one value `sql` reads; NaN for NULL.
  let st = d.prepare(sql)
  doAssert st.step(), sql
  result = if st.columnIsNull(0): NaN else: st.columnFloat(0)

proc rcv(d: Database; point: int; column: string): float64 =
  d.num("SELECT " & column & " FROM job_receiver WHERE line = 1 AND point = " & $point)

proc partAt(d: Database; point, component: int; column: string): float64 =
  ## The part figure, or NaN when the row or the figure is not stored.
  let st = d.prepare("SELECT p." & column & " FROM job_receiver_part p " &
    "JOIN job_receiver r ON r.id = p.receiver_id WHERE r.line = 1 AND r.point = " &
    $point & " AND p.component = " & $component)
  result = if not st.step() or st.columnIsNull(0): NaN else: st.columnFloat(0)

proc bin(d: Database; crossline: int; column = "fold"): float64 =
  let st = d.prepare("SELECT " & column & " FROM job_bin WHERE crossline = " & $crossline)
  result = if st.step(): st.columnFloat(0) else: 0.0

proc revision(d: Database): float64 =
  d.num("SELECT count_revision FROM job_meta WHERE id = 1")

const
  Counts = "expected_sources, loaded_sources, traces, unusable, non_killed, " &
    "comp_hydrophone, comp_vertical, comp_inline, comp_crossline, fault_clipped, " &
    "rms_sum, rms_count"

proc dump(d: Database; sql: string): string =
  let st = d.prepare(sql)
  while st.step():
    for i in 0 ..< st.columnCount:
      result.add (if st.columnIsNull(i): "-" else: $st.columnFloat(i)) & " "
    result.add "\n"

proc counts(d: Database): string =
  ## Every receiver's counts and every bin's fold: what a void and a restore keep.
  d.dump("SELECT " & Counts & " FROM job_receiver ORDER BY point") &
    d.dump("SELECT crossline, fold FROM job_bin WHERE fold != 0 ORDER BY crossline")

proc everything(d: Database): string =
  ## The counts with their errors, the bins' errors and balances, and the revision.
  d.dump("SELECT * FROM job_receiver ORDER BY point") &
    d.dump("SELECT crossline, fold, error_fold, balance FROM job_bin ORDER BY crossline") &
    d.dump("SELECT count_revision FROM job_meta")

proc logOf(shots: openArray[(int64, int, string)]): ShotInput =
  ## Shots at source line 10, by time, point and status.
  result = ShotInput(fields: {sfStatus, sfSourceLine, sfShotPoint})
  for i, (time, point, status) in shots:
    result.rows.add ShotRow(inputRow: i + 1, timeUtcUs: some(time),
      sourceLine: some(10.0), shotPoint: some(point.float64), statusText: status,
      valid: (if status == "0": 0 else: 1))

func withStatus(shots: openArray[(int64, int, string)]; time: int64; status: string):
    seq[(int64, int, string)] =
  for (t, point, was) in shots:
    result.add (t, point, if t == time: status else: was)

proc merge(d: Database; input: ShotInput; remove: bool; calls = ShotCallSet()): ShotMerge =
  let plan = d.planShotMerge(input)
  d.mergeShotLog(input, answerShotPlan(plan, remove), calls)

proc idOf(d: Database; time: int64): int64 =
  int64(d.num("SELECT id FROM job_source WHERE time_utc_us = " & $time))

proc statusEdit(d: Database; time: int64; text: string): ShotEdit =
  ShotEdit(shot: d.idOf(time), column: ShotColumn(role: "status"), value: text,
    fields: {sfStatus}, typed: ShotRow(statusText: text, valid: (if text == "0": 0 else: 1)))

proc setStatus(d: Database; time: int64; text: string; calls = ShotCallSet()): ShotEdited =
  d.editShotCell(d.statusEdit(time, text), calls)

func call(point, bin: int): CalledStation =
  CalledStation(line: 1, point: point.float64, bin: bin)

proc callsOf(grid: int64): ShotCallSet =
  ## Shot at 10/p calls receivers 1/p and 1/p+1 (10/4: 1/1 and 1/4); receiver 1/p
  ## sits in bin p-1.
  ShotCallSet(grid: grid, shots: @[
    ShotCalls(time: 1000, line: 10, point: 1, viaX: @[call(1, 0), call(2, 1)]),
    ShotCalls(time: 2000, line: 10, point: 2, viaX: @[call(2, 1), call(3, 2)]),
    ShotCalls(time: 3000, line: 10, point: 3, viaX: @[call(3, 2), call(4, 3)]),
    ShotCalls(time: 4000, line: 10, point: 4, viaX: @[call(1, 0), call(4, 3)])])

const AllValid = [(1000'i64, 1, "1"), (2000'i64, 2, "1"), (3000'i64, 3, "1"),
  (4000'i64, 4, "1")]

proc seeded(path: string; firstInline = 0; firstCrossline = 0): (Database, int64) =
  ## A shot-gather job whose four shots are valid: 1000 full (two calls present, one
  ## vertical trace each), 2000 partial (one of two present), 3000 killed (both present,
  ## every trace killed), 4000 never measured; the receivers and bins hold what they gave.
  ## The grid's first bin is inline `firstInline`, crossline `firstCrossline`.
  var d = open(path, RecordsAppId, Migrations)
  doAssert d.merge(logOf(AllValid), remove = false).committed
  d.replaceReceivers(@[JobReceiverRow(line: 1, point: 1), JobReceiverRow(line: 1, point: 2),
    JobReceiverRow(line: 1, point: 3), JobReceiverRow(line: 1, point: 4)])
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 0, 0, 0, " &
    "1, 1, " & $firstInline & ", " & $firstCrossline & ", 1, 4, 1)"
  let g = d.lastInsertRowId
  d.exec "UPDATE job_meta SET gather_kind = 'shot', counts_started = 1, grid_id = " & $g
  d.exec """
UPDATE job_source SET expected_receivers = 2, loaded_receivers = 2, traces = 2,
  unusable = 0, non_killed = 2, comp_vertical = 2, fault_clipped = 1, rms_sum = 4.0,
  rms_count = 2 WHERE time_utc_us = 1000;
UPDATE job_source SET expected_receivers = 2, loaded_receivers = 1, traces = 1,
  unusable = 0, non_killed = 1, comp_vertical = 1, fault_clipped = 0, rms_sum = 1.0,
  rms_count = 1 WHERE time_utc_us = 2000;
UPDATE job_source SET expected_receivers = 2, loaded_receivers = 2, traces = 2,
  unusable = 0, non_killed = 0, comp_vertical = 0, fault_clipped = 0, rms_sum = 0,
  rms_count = 0 WHERE time_utc_us = 3000;
UPDATE job_receiver SET expected_sources = 1, loaded_sources = 1, traces = 1,
  non_killed = 1, comp_vertical = 1, fault_clipped = 1, rms_sum = 2.0, rms_count = 1
  WHERE point = 1;
UPDATE job_receiver SET expected_sources = 2, loaded_sources = 2, traces = 2,
  non_killed = 2, comp_vertical = 2, fault_clipped = 0, rms_sum = 3.0, rms_count = 2
  WHERE point = 2;
UPDATE job_receiver SET expected_sources = 2, loaded_sources = 1, traces = 1,
  non_killed = 0, comp_vertical = 0, fault_clipped = 0, rms_sum = 0, rms_count = 0
  WHERE point = 3;
UPDATE job_receiver SET expected_sources = 1, loaded_sources = 1, traces = 1,
  non_killed = 0, comp_vertical = 0, fault_clipped = 0, rms_sum = 0, rms_count = 0
  WHERE point = 4;
INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(1, 1, 1, 1, 0);
INSERT INTO job_owner_file(side, owner_id, content_id, contribution_rev)
  SELECT 1, id, (SELECT max(id) FROM content), 1 FROM job_receiver WHERE point = 1;
"""
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold) VALUES(" & $g & ", " &
    $firstInline & ", " & $firstCrossline & ", 1)"
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold) VALUES(" & $g & ", " &
    $firstInline & ", " & $(firstCrossline + 1) & ", 2)"
  (d, g)

proc stationsFile(name: string; id: int; source: (float64, float64, float64, float64);
    receiverTwoY = 1.0): SurveyLayer =
  ## A survey file of shot station 10/1, index 1 at `source`'s first position and index 2
  ## (a reshoot) at its second, and receivers 1/1 at (0.2, 0.2) and 1/2 at (0.2,
  ## `receiverTwoY`). (A point at 0, 0 is not a placed one.)
  var b = initSurveyFileBuilder(name, fkSps, id, fromUnix(0))
  b.addPoint(prSource, 10, 1, 1, source[0], source[1], 0)
  b.addPoint(prSource, 10, 1, 2, source[2], source[3], 0)
  b.addPoint(prReceiver, 1, 1, 1, 0.2, 0.2, 0)
  b.addPoint(prReceiver, 1, 2, 1, 0.2, receiverTwoY, 0)
  b.finish()

proc joinOf(survey: Survey; x: ref SurveyGeometry): JoinedSurvey =
  ## The join as the app makes it at a press: the survey files' stations, copied.
  var (_, stations) = surveyStations(survey)
  newJoinedSurvey(x, move stations)

proc runEdit(path: string; edit: ShotEdit; src: ShotCallSource;
    meanwhile: proc () = nil): ShotEditSink =
  ## Writes `edit` through a store thread and the edit's own job. `meanwhile` runs on this
  ## thread after the job is queued and before it starts (a job ahead of it holds the lane).
  var box = initInbox()
  let th = newStoreThread(box.poster())
  let store = th.openStore(path, skProject, dmReadWrite)
  result = ShotEditSink()
  let jobs = initJobs()
  var go: Atomic[bool]
  let gate = addr go
  let ahead = jobs.submit(JobSpec(title: "ahead", lane: jlInteractive),
    proc (ctx: JobContext) {.gcsafe.} =
    while not gate[].load: sleep 1)
  let id = jobs.submit(editShotSpec(), editShotWork(RecordsAccess(link: th.link,
    store: store), edit, addr result[], src.reader))
  if meanwhile != nil: meanwhile()
  go.store true
  doAssert waitUntil(jobs.info(ahead).get.state in {jsDone, jsFailed, jsCancelled}) and
    waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the edit job did not end"
  jobs.stop()
  doAssert th.stop()

proc main*() =
  let dir = tempFolder()
  try:
    block callsFound:
      # The worker's calls: the union of the X records at the shot's station, the
      # receivers whose O records call it, each with the bin of its midpoint.
      let x = new SurveyGeometry
      x[] = initSurveyGeometry()
      x[].addSps(SpsFile(relations: @[
        SpsRelation(recordType: 'X', fieldRecord: 1, recordIncrement: 1, srcLine: 10,
          srcPoint: 1, srcIndex: 1, fromChannel: 1, toChannel: 2, channelIncrement: 1,
          rcvLine: 1, fromReceiver: 1, toReceiver: 2, rcvIndex: 1),
        SpsRelation(recordType: 'X', fieldRecord: 2, recordIncrement: 1, srcLine: 10,
          srcPoint: 1, srcIndex: 2, fromChannel: 1, toChannel: 2, channelIncrement: 1,
          rcvLine: 1, fromReceiver: 2, toReceiver: 3, rcvIndex: 1)]))
      let o = new SurveyGeometry
      o[] = initSurveyGeometry()
      o[].addSps(SpsFile(relations: @[SpsRelation(recordType: 'O', fieldRecord: 5,
        recordIncrement: 1, srcLine: 1, srcPoint: 7, srcIndex: 1, fromChannel: 1,
        toChannel: 2, channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 2,
        rcvIndex: 1)]), rdReceiver)
      let grid = gridBinning(x0 = 0, y0 = 0, azimuthDeg = 90, crosslineSpacing = 1,
        inlineSpacing = 1, inlines = 4, crosslines = 4)
      let flips = [ShotFlip(time: 5, line: 10, point: 1, index: 1),
        ShotFlip(time: 6, line: NaN, point: NaN), ShotFlip(time: 7, line: 10, point: 1, index: 2)]
      var found = callsFor(addr x[], addr o[], flips)
      doAssert found.grid == 0 and found.shots.len == 3
      var points: seq[float64] = @[]
      for c in found.shots[0].viaX:
        points.add c.point
        doAssert c.bin < 0, "a call has a bin before it is placed"
      doAssert points == @[1.0, 2.0, 3.0], "the X calls are not the union at the station: " &
        $points
      doAssert found.shots[0].viaO.len == 1 and found.shots[0].viaO[0].point == 7,
        "the O calls of the shot's station were not found"
      doAssert found.shots[1].viaX.len == 0 and found.shots[1].viaO.len == 0
      doAssert callsFor(nil, nil, [ShotFlip(time: 5, line: 10, point: 1)]).shots[0].viaX.len == 0
      # placed by the survey join: index 1 at x = 0.2, the reshoot (index 2) at x = 2.2;
      # receiver 1/p at x = 2p; receiver 1/3 and the O call's 1/7 are not in the survey
      var survey = Survey()
      var b = initSurveyFileBuilder("stations.sps", fkSps, 1, fromUnix(0))
      b.addPoint(prSource, 10, 1, 1, 0.2, 0.1, 0)
      b.addPoint(prSource, 10, 1, 2, 2.2, 0.1, 0)
      for p in 1 .. 2: b.addPoint(prReceiver, 1, p.float64, 1, 2.0 * p.float64, 0.1, 0)
      discard survey.add(b.finish())
      let (_, stations) = surveyStations(survey)
      let geometry = geometryOf(addr x[], stations)
      found.placeCalls(flips, 7, grid, geometry)
      doAssert found.grid == 7
      for (shot, sourceX) in [(0, 0.2), (2, 2.2)]:
        for c in found.shots[shot].viaX:
          let want = if c.point > 2: -1 else: grid.binAt(sourceX * 0.5 + c.point, 0.1)
          doAssert c.bin == want, "the call of shot " & $shot & " at receiver " & $c.point &
            " is in bin " & $c.bin & ", not its midpoint's " & $want
      doAssert found.shots[0].viaX[0].bin != found.shots[2].viaX[0].bin,
        "a reshoot was placed at the first-listed index"
      doAssert found.shots[0].viaO[0].bin < 0, "a call the survey does not place has a bin"

    block editUndoRedo:
      # A full shot voided by an edit comes off exactly; the undo puts it back.
      var (d, g) = seeded(dir / "edit.vsdb")
      let calls = callsOf(g)
      let before = d.counts
      let full = d.everything
      let asked = d.setStatus(1000, "0")
      doAssert not asked.done and asked.needCalls.len == 1 and
        asked.needCalls[0].time == 1000 and asked.needCalls[0].point == 1,
        "an edit of a measured shot did not ask for its calls"
      doAssert d.everything == full and d.num("SELECT valid FROM job_source " &
        "WHERE time_utc_us = 1000") == 1, "an edit without calls wrote"
      var elsewhere = calls
      elsewhere.shots[0].point = 9
      doAssert d.setStatus(1000, "0", elsewhere).needCalls.len == 1,
        "calls found at another station were taken"
      let rev = d.revision
      doAssert d.setStatus(1000, "0", calls).done
      doAssert d.revision > rev, "a status change did not move the count revision"
      doAssert d.rcv(1, "expected_sources") == 0 and d.rcv(2, "expected_sources") == 1
      doAssert d.rcv(1, "loaded_sources") == 0 and d.rcv(2, "loaded_sources") == 1,
        "a full shot's presence did not come off"
      doAssert d.rcv(1, "traces") == 0 and d.rcv(2, "comp_vertical") == 1,
        "a full shot's traces did not come off exactly"
      doAssert d.rcv(1, "fault_clipped") == 1 and d.rcv(1, "error_clipped") == 1,
        "an unattributable fault did not stay with its error"
      doAssert d.bin(0) == 0 and d.bin(1) == 1 and d.bin(0, "error_fold") == 0,
        "a full shot's template fold did not come off exactly"
      doAssert d.rcv(3, "expected_sources") == 2, "a receiver the shot does not call moved"
      doAssert d.setStatus(1000, "0", calls).done
      doAssert d.rcv(2, "expected_sources") == 1, "a repeated void moved the counts again"
      doAssert d.setStatus(1000, "1", calls).done # the undo
      doAssert d.counts == before, "a void and a restore did not give the same counts"
      doAssert d.rcv(1, "error_clipped") == 2, "a restore erased an estimate's error"
      doAssert d.setStatus(1000, "0", calls).done # the redo
      doAssert d.rcv(2, "expected_sources") == 1 and d.bin(1) == 1
      var otherGrid = calls
      otherGrid.grid = g + 1
      doAssert d.setStatus(1000, "1", otherGrid).done
      doAssert d.bin(0) == 0 and d.rcv(1, "expected_sources") == 1,
        "calls on another grid moved the fold"
      d.close()

    block partialAndKilled:
      # A partial shot moves its plan and keeps the rest in the errors and the bins'
      # balance; a killed shot moves no fold; a void and a restore by import give the
      # same numbers.
      var (d, g) = seeded(dir / "partial.vsdb")
      let calls = callsOf(g)
      let before = d.counts
      let voided = AllValid.withStatus(2000, "0")
      let asked = d.merge(logOf(voided), remove = false)
      doAssert not asked.committed and asked.needCalls.len == 1 and
        asked.needCalls[0].time == 2000, "a merge did not ask for the calls of the shot it voids"
      doAssert d.num("SELECT valid FROM job_source WHERE time_utc_us = 2000") == 1,
        "a merge without calls wrote"
      doAssert d.merge(logOf(voided), remove = false, calls).committed
      doAssert d.rcv(2, "expected_sources") == 1 and d.rcv(3, "expected_sources") == 1
      doAssert d.rcv(2, "loaded_sources") == 1 and d.rcv(2, "error_loaded").isNaN,
        "a receiver that saw every shot did not give the partial shot back exactly"
      doAssert d.rcv(3, "loaded_sources") == 1 and d.rcv(3, "error_loaded") == 0.5,
        "a partial shot's presence at a partial receiver is not an estimate"
      doAssert d.bin(1) == 1, "a partial shot's plan did not come off"
      doAssert d.bin(1, "balance") == 0.5 and d.bin(1, "error_fold") == 0.5,
        "a partial shot's unknown share is not in the bin's balance and error"
      # bin 2 held nothing of the shot (it was loaded at one of its two calls): the floor
      doAssert d.bin(2) == 0, "a void took a bin below zero: " & $d.bin(2)
      doAssert d.bin(2, "balance") == 1.5 and d.bin(2, "error_fold") == 1.5,
        "a bin at the floor did not keep the deficit: balance " & $d.bin(2, "balance") &
        ", error " & $d.bin(2, "error_fold")
      let page = d.readFoldTiles(FoldTileAsk(countedGrid: true, limit: 16))
      doAssert page.grid.id == g and page.rows.len == 3,
        "the stored fold was not read after the void: " & $page.rows.len & " bins"
      doAssert d.merge(logOf(AllValid), remove = false, calls).committed
      doAssert d.bin(2) == 0 and d.bin(1) == 2,
        "the restore did not give back what the void took: bin 1 " & $d.bin(1) & ", bin 2 " &
        $d.bin(2)
      doAssert d.counts == before, "a partial void and restore did not give the same counts"
      doAssert d.bin(1, "balance") == 0 and d.bin(2, "error_fold") == 0 and
        d.bin(2, "balance") == 0, "the restore did not take the balance back"
      d.exec "UPDATE job_receiver SET expected_sources = NULL, loaded_sources = NULL, " &
        "traces = NULL WHERE point = 4"
      d.exec "UPDATE job_receiver SET expected_sources = 0 WHERE point = 3"
      let killed = d.setStatus(3000, "0", calls)
      doAssert killed.done
      doAssert d.rcv(3, "loaded_sources") == 0, "a killed shot's presence did not come off"
      doAssert d.rcv(4, "expected_sources").isNaN and d.rcv(4, "error_expected").isNaN,
        "a receiver never credited gave a shot back"
      doAssert d.rcv(3, "expected_sources") == 0 and d.rcv(3, "error_expected") == 1,
        "a count went below zero or lost its deficit"
      doAssert d.bin(2) == 0 and d.bin(3) == 0, "a killed shot moved the fold"
      d.close()

    block removeAndNever:
      # A never-measured shot needs no calls; a removed measured shot comes off; a new
      # shot at a removed one's time starts with no results.
      var (d, g) = seeded(dir / "remove.vsdb")
      let calls = callsOf(g)
      let dropNever = d.merge(logOf(AllValid[0 .. 2]), remove = true)
      doAssert dropNever.committed and dropNever.removed == 1,
        "removing a never-measured shot asked for calls"
      doAssert d.rcv(4, "expected_sources") == 1 and d.rcv(1, "expected_sources") == 1,
        "removing a never-measured shot moved the counts"
      doAssert d.merge(logOf(AllValid), remove = false).committed
      doAssert d.num("SELECT expected_receivers FROM job_source WHERE time_utc_us = 4000").
        isNaN, "a shot back at a removed time inherited results"
      let asked = d.merge(logOf(AllValid[1 .. 3]), remove = true)
      doAssert not asked.committed and asked.needCalls.len == 1 and
        asked.needCalls[0].time == 1000, "removing a measured shot did not ask for its calls"
      doAssert d.merge(logOf(AllValid[1 .. 3]), remove = true, calls).committed
      doAssert d.rcv(1, "expected_sources") == 0 and d.bin(0) == 0,
        "a removed measured shot did not come off"
      doAssert d.merge(logOf(AllValid), remove = false).committed
      doAssert d.num("SELECT loaded_receivers FROM job_source WHERE time_utc_us = 1000").
        isNaN and d.rcv(1, "expected_sources") == 0,
        "a new shot at a removed shot's time took its results"
      d.close()

    block interrupted:
      # A failure after the receivers leaves the status, the counts and the bins as
      # they were.
      var (d, g) = seeded(dir / "fail.vsdb")
      var calls = callsOf(g)
      calls.failAfter = 1
      let before = d.everything
      doAssertRaises(StoreError): discard d.setStatus(1000, "0", calls)
      doAssert d.everything == before and d.num("SELECT valid FROM job_source " &
        "WHERE time_utc_us = 1000") == 1, "an interrupted status change left a part"
      let voided = AllValid.withStatus(1000, "0")
      doAssertRaises(StoreError): discard d.merge(logOf(voided), remove = false, calls)
      doAssert d.everything == before, "an interrupted merge left a part"
      d.close()

    block clearAndReopen:
      # Reopening changes nothing and a change after it moves as before; Clear drops
      # every shot's credit and the files a receiver row lists, and keeps the plans.
      let path = dir / "clear.vsdb"
      var (d, g) = seeded(path)
      d.exec "UPDATE job_receiver SET template_sources = 3, owned = 1, mixed_append = 1, " &
        "content_id = (SELECT id FROM content), contribution_rev = 2, reset_rev = 1"
      d.exec "UPDATE job_receiver SET snr_sum = -4.5, snr_count = 3, snr_abs_sum = 4.5, " &
        "error_snr_sum = 0.5, " &
        "error_snr_count = 0.25 WHERE point = 1"
      let before = d.everything
      d.close()
      d = open(path, RecordsAppId, Migrations)
      doAssert d.everything == before, "reopening changed the counts"
      doAssert d.setStatus(1000, "0", callsOf(g)).done
      doAssert d.rcv(1, "expected_sources") == 0
      let rev = d.revision
      d.clearShotTable()
      doAssert d.revision > rev, "Clear did not move the count revision"
      doAssert d.num("SELECT count(*) FROM job_receiver WHERE expected_sources IS NOT NULL " &
        "OR loaded_sources IS NOT NULL OR traces IS NOT NULL OR error_clipped IS NOT NULL") == 0,
        "Clear left the receivers' shot counts"
      doAssert d.num("SELECT count(*) FROM job_receiver WHERE snr_sum IS NOT NULL OR " &
        "snr_count IS NOT NULL OR snr_abs_sum IS NOT NULL OR error_snr_sum IS NOT NULL OR " &
        "error_snr_count IS NOT NULL") == 0, "Clear left the receivers' SNR totals"
      doAssert d.num("SELECT count(*) FROM job_bin") == 0, "Clear left the fold"
      doAssert d.num("SELECT count(*) FROM job_owner_file WHERE side = 1") == 0,
        "Clear kept the files a receiver row lists"
      doAssert d.num("SELECT count(*) FROM job_receiver WHERE owned != 0 OR mixed_append != 0 " &
        "OR content_id IS NOT NULL OR contribution_rev IS NOT NULL OR reset_rev IS NOT NULL") == 0,
        "Clear kept receiver ownership after dropping the links"
      doAssert d.rcv(1, "template_sources") == 3, "Clear dropped the plan"
      d.close()

    block signedSnrMoves:
      for dbValue in [-2.5, 0.0, 2.5]:
        var (d, _) = seeded(dir / ("signed-snr-" & $dbValue & ".vsdb"))
        let magnitude = abs(dbValue)
        let estimated = if dbValue > 0: magnitude + 1 else: magnitude
        d.exec "UPDATE job_source SET expected_receivers = 1, loaded_receivers = 1, snr_sum = " &
          $dbValue & ", snr_count = 1, snr_abs_sum = " & $magnitude & " WHERE time_utc_us = 1000"
        d.exec "UPDATE job_receiver SET snr_sum = " & $dbValue & ", snr_count = 1, snr_abs_sum = " &
          $magnitude & " WHERE point = 1"
        d.exec "INSERT INTO job_source_part(source_id, component, snr_sum, snr_count, " &
          "snr_abs_sum) VALUES(" & $d.idOf(1000) & ", 1, " & $dbValue & ", 1, " &
          $magnitude & ")"
        d.exec "INSERT INTO job_receiver_part(receiver_id, component, snr_sum, snr_count, " &
          "snr_abs_sum) SELECT id, 1, snr_sum, snr_count, " & $estimated &
          " FROM job_receiver WHERE point = 1"
        let calls = ShotCallSet(shots: @[
          ShotCalls(time: 1000, line: 10, point: 1, viaX: @[call(1, 0)])])
        doAssert d.setStatus(1000, "0", calls).done
        doAssert d.rcv(1, "snr_sum") == 0 and d.rcv(1, "snr_count") == 0,
          "void left the shot's signed SNR on its receiver"
        doAssert d.rcv(1, "snr_abs_sum") == 0, "void left the shot's SNR magnitude"
        if estimated > magnitude:
          doAssert d.partAt(1, 1, "snr_abs_sum") == 1.0, "void lost the remaining magnitude"
        else:
          doAssert d.partAt(1, 1, "snr_count").isNaN, "void left the shot's SNR part"
        doAssert d.setStatus(1000, "1", calls).done
        doAssert d.rcv(1, "snr_sum") == dbValue and d.rcv(1, "snr_count") == 1,
          "restore lost the receiver's signed SNR"
        doAssert d.partAt(1, 1, "snr_sum") == dbValue and d.partAt(1, 1, "snr_count") == 1,
          "restore lost the component's signed SNR"
        doAssert d.rcv(1, "snr_abs_sum") == magnitude and
          d.partAt(1, 1, "snr_abs_sum") == estimated, "restore lost the SNR magnitude"
        d.close()

    block voidAfterReceiverOverwrite:
      var (d, _) = seeded(dir / "snr-overwrite.vsdb")
      # Shot 1000 gave its only receiver −10 dB. Overwrite left just one +3 dB unit.
      d.exec """
UPDATE job_source SET expected_receivers = 1, loaded_receivers = 1,
  snr_sum = -10, snr_count = 1, snr_abs_sum = 10 WHERE time_utc_us = 1000;
UPDATE job_receiver SET snr_sum = 3, snr_count = 1, snr_abs_sum = 3 WHERE point = 1;
UPDATE job_receiver SET snr_sum = -8, snr_count = 1, snr_abs_sum = 8 WHERE point = 2;
INSERT INTO job_source_part(source_id, component, snr_sum, snr_count, snr_abs_sum)
  SELECT id, 1, snr_sum, snr_count, snr_abs_sum FROM job_source WHERE time_utc_us = 1000;
INSERT INTO job_receiver_part(receiver_id, component, snr_sum, snr_count, snr_abs_sum,
  error_snr_sum)
  SELECT id, 1, snr_sum, snr_count, snr_abs_sum, 0.5 FROM job_receiver WHERE point = 1;
INSERT INTO job_receiver_part(receiver_id, component, snr_sum, snr_count, snr_abs_sum)
  SELECT id, 1, snr_sum, snr_count, snr_abs_sum FROM job_receiver WHERE point = 2;
"""
      let calls = ShotCallSet(shots: @[
        ShotCalls(time: 1000, line: 10, point: 1, viaX: @[call(1, 0)])])
      doAssert d.setStatus(1000, "0", calls).done
      let magnitude = d.rcv(1, "snr_abs_sum")
      doAssert magnitude == 0, "void left receiver magnitude " & $magnitude
      doAssert d.rcv(1, "error_snr_sum") == 7, "void lost receiver deficit"
      doAssert d.rcv(1, "snr_sum") == 13 and d.rcv(1, "snr_count") == 0
      let part = d.partAt(1, 1, "snr_abs_sum")
      doAssert part == 0, "void left component magnitude " & $part
      doAssert d.partAt(1, 1, "error_snr_sum") == 7.5, "void lost component deficit"
      doAssert d.partAt(1, 1, "snr_sum") == 13 and d.partAt(1, 1, "snr_count") == 0
      for component in [-1, 1]:
        let page = d.readJobCounts(CountAsk(side: cnReceivers, rows: crAll,
          component: component))
        let row = page.rows[0]
        doAssert row.snrSum == some(13.0) and row.snrCount == some(0'i64) and row.snrMean.isNaN
        doAssert row.errorSnrSum == some(if component == -1: 7.0 else: 7.5)
        let s = page.summary.get
        let mean = snrMean(s.snrSum, s.snrCount)
        doAssert mean == -8.0, "receiver summary after void: expected -8 dB, got " & $mean

    block magnitudeOnlySnrMoves:
      var (d, _) = seeded(dir / "snr-magnitude-only.vsdb")
      d.exec "UPDATE job_source SET expected_receivers = 1, loaded_receivers = 1, " &
        "snr_abs_sum = 2.5 WHERE time_utc_us = 1000"
      d.exec "UPDATE job_receiver SET snr_abs_sum = 2.5 WHERE point = 1"
      d.exec "INSERT INTO job_source_part(source_id, component, snr_abs_sum) VALUES(" &
        $d.idOf(1000) & ", 1, 2.5)"
      d.exec "INSERT INTO job_receiver_part(receiver_id, component, snr_abs_sum) " &
        "SELECT id, 1, 2.5 FROM job_receiver WHERE point = 1"
      let calls = ShotCallSet(shots: @[
        ShotCalls(time: 1000, line: 10, point: 1, viaX: @[call(1, 0)])])
      doAssert d.setStatus(1000, "0", calls).done
      doAssert d.rcv(1, "snr_abs_sum") == 0, "void left a magnitude-only receiver balance"
      doAssert d.partAt(1, 1, "snr_abs_sum").isNaN, "void left a magnitude-only part balance"
      doAssert d.setStatus(1000, "1", calls).done
      doAssert d.rcv(1, "snr_abs_sum") == 2.5 and d.partAt(1, 1, "snr_abs_sum") == 2.5,
        "restore lost a magnitude-only balance"
      doAssert d.rcv(1, "snr_sum").isNaN and d.partAt(1, 1, "snr_sum").isNaN,
        "restore wrote an unmeasured signed sum"
      d.close()

    block snrCancellationChargesStatus:
      for level in [1.0, 10.0, 20.0]:
        var (d, g) = seeded(dir / ("snr-partial-" & $level & ".vsdb"))
        d.exec "UPDATE job_source SET expected_receivers = 3, snr_sum = 0, " &
          "snr_count = 2, snr_abs_sum = " &
          $(2 * level) & " WHERE time_utc_us = 1000"
        d.exec "UPDATE job_receiver SET expected_sources = 2, snr_sum = 0, snr_count = 2, " &
          "snr_abs_sum = " & $(2 * level) & " WHERE point IN (1, 2)"
        d.exec "INSERT INTO job_source_part(source_id, component, snr_sum, snr_count, " &
          "snr_abs_sum) SELECT id, 1, snr_sum, snr_count, snr_abs_sum FROM job_source " &
          "WHERE time_utc_us = 1000"
        d.exec "INSERT INTO job_receiver_part(receiver_id, component, snr_sum, snr_count, " &
          "snr_abs_sum) SELECT id, 1, snr_sum, snr_count, snr_abs_sum FROM job_receiver " &
          "WHERE point IN (1, 2)"
        d.exec "INSERT INTO job_receiver_part(receiver_id, component, fault_clipped) " &
          "SELECT id, 1, 1 FROM job_receiver WHERE point = 3"
        var calls = callsOf(g)
        calls.shots[0].viaX.add call(3, 2)
        for (status, charge) in [("0", level), ("1", 2 * level)]:
          doAssert d.setStatus(1000, status, calls).done
          for point in 1..2:
            doAssert d.rcv(point, "error_snr_sum") == charge,
              "status lost the SNR magnitude charge"
            doAssert d.partAt(point, 1, "error_snr_sum") == charge,
              "status lost the component SNR magnitude charge"
            doAssert d.rcv(point, "snr_sum") == 0 and d.rcv(point, "snr_count") == 2 and
              d.rcv(point, "snr_abs_sum") == 2 * level
          doAssert d.rcv(3, "error_snr_sum").isNaN, "status wrote an unmeasured receiver error"
          doAssert d.partAt(3, 1, "error_snr_sum").isNaN,
            "status wrote an unmeasured part error"
        d.close()

    block partMoves:
      # A one-call shot moves its component fault whole; a two-call shot charges it.
      var (d, g) = seeded(dir / "part.vsdb")
      d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
        "status_text, status_known, source_type, source_id, expected_receivers) " &
        "VALUES(5000, 10, 9, 1, '1', 1, '', '', 1)"
      let sid = d.lastInsertRowId
      d.exec "INSERT INTO job_source_part(source_id, component, fault_clipped) VALUES(" &
        $sid & ", 1, 5)"
      let rid = int64(d.num("SELECT id FROM job_receiver WHERE point = 1"))
      d.exec "INSERT INTO job_receiver_part(receiver_id, component, fault_clipped) " &
        "VALUES(" & $rid & ", 1, 5)"
      let one = ShotCallSet(grid: g, shots: @[
        ShotCalls(time: 5000, line: 10, point: 9, viaX: @[call(1, 0)])])
      doAssert d.setStatus(5000, "0", one).done
      doAssert d.partAt(1, 1, "fault_clipped").isNaN,
        "a one-call void left the component fault"
      doAssert d.num("SELECT fault_clipped FROM job_source_part WHERE source_id = " &
        $sid) == 5, "a flip changed the source part"
      doAssert d.setStatus(5000, "1", one).done
      doAssert d.partAt(1, 1, "fault_clipped") == 5,
        "a restore did not put the component fault back"
      let src = int64(d.num("SELECT id FROM job_source WHERE time_utc_us = 1000"))
      d.exec "INSERT INTO job_source_part(source_id, component, fault_clipped) VALUES(" &
        $src & ", 1, 5)"
      doAssert d.setStatus(1000, "0", callsOf(g)).done
      doAssert d.partAt(1, 1, "fault_clipped") == 5 and
        d.partAt(1, 1, "error_clipped") == 5,
        "a two-call fault was moved instead of charged"
      # A receiver row the add never credited (NULL, as the survey fill leaves it) has
      # nothing of a shot to give back: the void takes none, the restore gives none.
      # Seen to fail: with `moveParts` no longer skipping such a row on a restore, "a
      # restore gave a receiver never counted a part"; with `moveReceiver` crediting it,
      # "a restore credited a receiver never counted".
      doAssert d.num("SELECT count(*) FROM job_receiver WHERE point = 2") == 1
      d.exec "UPDATE job_receiver SET expected_sources = NULL, loaded_sources = NULL " &
        "WHERE point = 2"
      d.exec "INSERT INTO job_source(time_utc_us, source_line, shot_point, valid, " &
        "status_text, status_known, source_type, source_id, expected_receivers) " &
        "VALUES(6000, 10, 9, 1, '1', 1, '', '', 1)"
      let nid = d.lastInsertRowId
      d.exec "INSERT INTO job_source_part(source_id, component, fault_clipped) VALUES(" &
        $nid & ", 1, 5)"
      let null = ShotCallSet(grid: g, shots: @[
        ShotCalls(time: 6000, line: 10, point: 9, viaX: @[call(2, 0)])])
      doAssert d.setStatus(6000, "0", null).done
      doAssert d.setStatus(6000, "1", null).done
      doAssert d.num("SELECT count(*) FROM job_receiver WHERE point = 2 AND " &
        "expected_sources IS NULL") == 1, "a restore credited a receiver never counted"
      doAssert d.partAt(2, 1, "fault_clipped").isNaN,
        "a restore gave a receiver never counted a part"
      d.close()

    block firstLines:
      # A bin's row is keyed by the grid's line numbers, as the add writes it.
      var (d, g) = seeded(dir / "lines.vsdb", firstInline = 3, firstCrossline = 7)
      doAssert d.setStatus(1000, "0", callsOf(g)).done
      doAssert d.num("SELECT count(*) FROM job_bin") == 2 and
        d.num("SELECT fold FROM job_bin WHERE inline = 3 AND crossline = 7") == 0 and
        d.num("SELECT fold FROM job_bin WHERE inline = 3 AND crossline = 8") == 1,
        "a void on a grid that starts at line 3 moved another row: " &
        d.dump("SELECT inline, crossline, fold FROM job_bin ORDER BY inline, crossline")
      d.close()

    block editJob:
      # The edit's job asks, finds the shot's calls on its worker, places them with the
      # survey join it was given, and asks again.
      let x = new SurveyGeometry
      x[] = initSurveyGeometry()
      x[].addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 1,
        recordIncrement: 1, srcLine: 10, srcPoint: 1, srcIndex: 1, fromChannel: 1,
        toChannel: 2, channelIncrement: 1, rcvLine: 1, fromReceiver: 1, toReceiver: 2,
        rcvIndex: 1)]))
      # the shot at (0.2, 0.2): its midpoints are in bins 0 and 1 (receiver 1/2 at y = 2)
      var survey = Survey()
      discard survey.add(stationsFile("stations.sps", 1, (0.2, 0.2, 0.2, 9.0), 2.0))
      let path = dir / "job.vsdb"
      var (d, _) = seeded(path)
      let edit = d.statusEdit(1000, "0")
      let restore = d.statusEdit(1000, "1")
      doAssert d.setStatus(1000, "0").needCalls[0].index == 0,
        "a shot without an index was not asked at index 0"
      d.close()
      let sink = runEdit(path, edit, ShotCallSource(x: x, join: joinOf(survey, x)))
      doAssert sink.asked and sink.edited.done, "the edit job did not write: " & sink.why
      d = open(path, RecordsAppId, Migrations)
      doAssert d.rcv(1, "expected_sources") == 0 and d.rcv(2, "expected_sources") == 1,
        "the edit job did not move the shot with the calls it found"
      doAssert d.bin(0) == 0 and d.bin(1) == 1, "a void did not take the fold off"
      d.close()
      let back = runEdit(path, restore, ShotCallSource(x: x, join: joinOf(survey, x)))
      doAssert back.asked and back.edited.done, "the restore job did not write: " & back.why
      d = open(path, RecordsAppId, Migrations)
      doAssert d.rcv(1, "expected_sources") == 1 and d.bin(0) == 1 and d.bin(1) == 2,
        "a restore through the edit job did not put the fold back"
      d.close()
      # The same worker with no join moves the receivers and places no bin.
      var (bare, _) = seeded(dir / "job-bare.vsdb")
      let bareEdit = bare.statusEdit(1000, "0")
      bare.close()
      doAssert runEdit(dir / "job-bare.vsdb", bareEdit, ShotCallSource(x: x)).edited.done
      bare = open(dir / "job-bare.vsdb", RecordsAppId, Migrations)
      doAssert bare.rcv(1, "expected_sources") == 0 and bare.bin(0) == 1,
        "calls with no station position moved the fold"
      bare.close()

    block reshootAndHeldJoin:
      # A reshoot (index 2 in the shot table) at another position than index 1 comes off
      # its own bins: index 1 is listed first, 4 bins away. The join is the one made at
      # the press: a survey file loaded while the job waits places nothing.
      let x = new SurveyGeometry
      x[] = initSurveyGeometry()
      x[].addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 1,
        recordIncrement: 1, srcLine: 10, srcPoint: 1, srcIndex: 1, fromChannel: 1,
        toChannel: 2, channelIncrement: 1, rcvLine: 1, fromReceiver: 1, toReceiver: 2,
        rcvIndex: 1)]))
      var survey = Survey()
      discard survey.add(stationsFile("stations.sps", 1, (0.2, 4.2, 0.2, 0.2), 2.0))
      let path = dir / "reshoot.vsdb"
      var (d, _) = seeded(path)
      d.exec "UPDATE job_source SET point_index = 2 WHERE time_utc_us = 1000"
      let edit = d.statusEdit(1000, "0")
      doAssert d.setStatus(1000, "0").needCalls[0].index == 2,
        "the store did not name the shot's stored index"
      d.close()
      let src = ShotCallSource(x: x, join: joinOf(survey, x))
      let pressed = surveySignature(survey)
      let sink = runEdit(path, edit, src, proc () =
        # a file loaded after the press takes the first one's place: the reshoot elsewhere
        discard survey.add(stationsFile("later.sps", 2, (0.2, 4.2, 0.2, 6.2), 8.0)))
      doAssert sink.asked and sink.edited.done, "the edit job did not write: " & sink.why
      doAssert surveySignature(survey) != pressed, "the survey did not change under the job"
      d = open(path, RecordsAppId, Migrations)
      doAssert d.rcv(1, "expected_sources") == 0
      doAssert d.num("SELECT count(*) FROM job_bin WHERE crossline > 1 AND (fold != 0 OR " &
        "balance != 0)") == 0, "a reshoot did not come off its own bins: " &
        d.dump("SELECT crossline, fold, balance FROM job_bin ORDER BY crossline")
      doAssert d.bin(0) == 0 and d.bin(1) == 1,
        "a survey file added during the job moved the bins, or the reshoot kept its fold: " &
        d.dump("SELECT crossline, fold, balance FROM job_bin ORDER BY crossline")
      d.close()
  finally:
    removeDir(dir)

when isMainModule:
  main()
