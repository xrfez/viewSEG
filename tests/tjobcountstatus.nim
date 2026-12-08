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
## Seen to fail: without moving part rows, "a one-call void left the component fault";
## without the worker filling the stored grid, "a void did not take the fold off";
## without asking for calls, a merge or an edit "a flip without its calls";
## without the measured check, "removing a never-measured shot asked for calls"; without the
## credit check, "a repeated void moved the counts again"; without the station check, "calls
## found at another station were taken"; without the never-credited skip, "a receiver never
## credited gave a shot back"; without the clamp, "a count went below zero or lost its
## deficit"; without the grid check, "calls on another grid moved the fold".

import std/[math, options, os, tables, times]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[filekinds, inbox, jobs, stationmoves, survey]
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema, storeprotocol, storethread]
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

proc seeded(path: string): (Database, int64) =
  ## A shot-gather job whose four shots are valid: 1000 full (two calls present, one
  ## vertical trace each), 2000 partial (one of two present), 3000 killed (both present,
  ## every trace killed), 4000 never measured; the receivers and bins hold what they gave.
  var d = open(path, RecordsAppId, Migrations)
  doAssert d.merge(logOf(AllValid), remove = false).committed
  d.replaceReceivers(@[JobReceiverRow(line: 1, point: 1), JobReceiverRow(line: 1, point: 2),
    JobReceiverRow(line: 1, point: 3), JobReceiverRow(line: 1, point: 4)])
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 0, 0, 0, " &
    "1, 1, 0, 0, 1, 4, 1)"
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
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold) VALUES(" & $g & ", 0, 0, 1)"
  d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold) VALUES(" & $g & ", 0, 1, 2)"
  (d, g)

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
      let grid = gridBinning(x0 = 0.5, y0 = 0.5, azimuthDeg = 90, crosslineSpacing = 1,
        inlineSpacing = 1, inlines = 4, crosslines = 4)
      var src = ShotCallSource(x: x, o: o, grid: 7, binning: grid)
      src.sources[(10.0, 1.0)] = Coordinates(x: 0, y: 0)
      for p in 1 .. 3: src.receivers[(1.0, p.float64)] = Coordinates(x: 2.0 * p.float64, y: 0)
      let found = src.reader.callsFor([ShotFlip(time: 5, line: 10, point: 1),
        ShotFlip(time: 6, line: NaN, point: NaN)])
      doAssert found.grid == 7 and found.shots.len == 2
      var points: seq[float64] = @[]
      for c in found.shots[0].viaX:
        points.add c.point
        let r = src.receivers[(1.0, c.point)]
        doAssert c.bin == grid.binAt(r.x * 0.5, r.y * 0.5), "a call's bin is not its midpoint's"
      doAssert points == @[1.0, 2.0, 3.0], "the X calls are not the union at the station: " &
        $points
      doAssert found.shots[0].viaO.len == 1 and found.shots[0].viaO[0].point == 7,
        "the O calls of the shot's station were not found"
      doAssert found.shots[1].viaX.len == 0 and found.shots[1].viaO.len == 0
      doAssert ShotCallSource().reader.callsFor([ShotFlip(time: 5, line: 10, point: 1)]).
        shots[0].viaX.len == 0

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
      doAssert d.bin(1) == 1 and d.bin(2) == -1, "a partial shot's plan did not come off"
      doAssert d.bin(1, "balance") == 0.5 and d.bin(2, "error_fold") == 0.5,
        "a partial shot's unknown share is not in the bins' balance and error"
      doAssert d.merge(logOf(AllValid), remove = false, calls).committed
      doAssert d.counts == before, "a partial void and restore did not give the same counts"
      doAssert d.bin(1, "balance") == 0 and d.bin(2, "error_fold") == 0,
        "the restore did not take the balance back"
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
      # every shot's credit and keeps the plans and the files a receiver row lists.
      let path = dir / "clear.vsdb"
      var (d, g) = seeded(path)
      d.exec "UPDATE job_receiver SET template_sources = 3"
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
      doAssert d.num("SELECT count(*) FROM job_bin") == 0, "Clear left the fold"
      doAssert d.num("SELECT count(*) FROM job_owner_file WHERE side = 1") == 1,
        "Clear dropped the files a receiver row lists"
      doAssert d.rcv(1, "template_sources") == 3, "Clear dropped the plan"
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
      d.close()

    block editJob:
      # The edit's job asks, finds the shot's calls on its worker, and asks again.
      let path = dir / "job.vsdb"
      var (d, _) = seeded(path)
      let edit = d.statusEdit(1000, "0")
      let restore = d.statusEdit(1000, "1")
      d.close()
      var box = initInbox()
      let th = newStoreThread(box.poster())
      let store = th.openStore(path, skProject, dmReadWrite)
      let x = new SurveyGeometry
      x[] = initSurveyGeometry()
      x[].addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 1,
        recordIncrement: 1, srcLine: 10, srcPoint: 1, srcIndex: 1, fromChannel: 1,
        toChannel: 2, channelIncrement: 1, rcvLine: 1, fromReceiver: 1, toReceiver: 2,
        rcvIndex: 1)]))
      var survey = Survey()
      var b = initSurveyFileBuilder("stations.sps", fkSps, 1, fromUnix(0))
      b.addPoint(prSource, 10, 1, 1, 0.2, 0.2, 0)
      b.addPoint(prReceiver, 1, 1, 1, 0.2, 0.2, 0)
      b.addPoint(prReceiver, 1, 2, 1, 0.2, 9.0, 0)
      discard survey.add(b.finish())
      var moves = StationMoves()
      moves.add StationMove(station: stationKey(1.0, 2.0, 0), x: 0.2, y: 1.8)
      let sink = ShotEditSink()
      let jobs = initJobs()
      let id = jobs.submit(editShotSpec(), editShotWork(RecordsAccess(link: th.link,
        store: store), edit, sink, ShotCallSource(x: x).reader, addr survey, moves))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
        "the edit job did not end"
      jobs.stop()
      doAssert th.stop()
      doAssert sink.asked and sink.edited.done, "the edit job did not write: " & sink.why
      d = open(path, RecordsAppId, Migrations)
      doAssert d.rcv(1, "expected_sources") == 0 and d.rcv(2, "expected_sources") == 1,
        "the edit job did not move the shot with the calls it found"
      doAssert d.bin(0) == 0 and d.bin(1) == 1, "a void did not take the fold off"
      d.close()
      var boxBack = initInbox()
      let thBack = newStoreThread(boxBack.poster())
      let storeBack = thBack.openStore(path, skProject, dmReadWrite)
      let back = ShotEditSink()
      let jobsBack = initJobs()
      let rid = jobsBack.submit(editShotSpec(), editShotWork(RecordsAccess(link: thBack.link,
        store: storeBack), restore, back, ShotCallSource(x: x).reader, addr survey, moves))
      doAssert waitUntil(jobsBack.info(rid).get.state in {jsDone, jsFailed, jsCancelled}),
        "the restore job did not end"
      jobsBack.stop()
      doAssert thBack.stop()
      doAssert back.asked and back.edited.done, "the restore job did not write: " & back.why
      d = open(path, RecordsAppId, Migrations)
      doAssert d.rcv(1, "expected_sources") == 1 and d.bin(0) == 1 and d.bin(1) == 2,
        "a restore through the edit job did not put the fold back"
      d.close()
      # The same worker with no positions attaches the grid and places no bin.
      var (bare, _) = seeded(dir / "job-bare.vsdb")
      let bareEdit = bare.statusEdit(1000, "0")
      bare.close()
      var box2 = initInbox()
      let th2 = newStoreThread(box2.poster())
      let store2 = th2.openStore(dir / "job-bare.vsdb", skProject, dmReadWrite)
      let sink2 = ShotEditSink()
      let jobs2 = initJobs()
      let id2 = jobs2.submit(editShotSpec(), editShotWork(RecordsAccess(link: th2.link,
        store: store2), bareEdit, sink2, ShotCallSource(x: x).reader))
      doAssert waitUntil(jobs2.info(id2).get.state in {jsDone, jsFailed, jsCancelled})
      jobs2.stop()
      doAssert th2.stop()
      bare = open(dir / "job-bare.vsdb", RecordsAppId, Migrations)
      doAssert bare.rcv(1, "expected_sources") == 0 and bare.bin(0) == 1,
        "calls with no station position moved the fold"
      bare.close()
      # A grid the write already named is kept, so the stored grid does not retarget it.
      var (named, _) = seeded(dir / "job-named.vsdb")
      let namedEdit = named.statusEdit(1000, "0")
      named.close()
      var box3 = initInbox()
      let th3 = newStoreThread(box3.poster())
      let store3 = th3.openStore(dir / "job-named.vsdb", skProject, dmReadWrite)
      var held = ShotCallSource(x: x, grid: 99)
      held.sources[(10.0, 1.0)] = Coordinates(x: 0.2, y: 0.2)
      held.receivers[(1.0, 1.0)] = Coordinates(x: 0.2, y: 0.2)
      held.receivers[(1.0, 2.0)] = Coordinates(x: 0.2, y: 1.8)
      let sink3 = ShotEditSink()
      let jobs3 = initJobs()
      let id3 = jobs3.submit(editShotSpec(), editShotWork(RecordsAccess(link: th3.link,
        store: store3), namedEdit, sink3, held.reader, addr survey))
      doAssert waitUntil(jobs3.info(id3).get.state in {jsDone, jsFailed, jsCancelled})
      jobs3.stop()
      doAssert th3.stop()
      named = open(dir / "job-named.vsdb", RecordsAppId, Migrations)
      doAssert named.rcv(1, "expected_sources") == 0 and named.bin(0) == 1,
        "a grid the write named was replaced by the stored grid"
      named.close()
  finally:
    removeDir(dir)

when isMainModule:
  main()
