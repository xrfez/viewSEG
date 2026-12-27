## The store request that writes the job tables (`rqJob`, `core/records/storeprotocol`,
## applied in `storethread`). `ask` of a two-row shot-log plan writes nothing and
## says two are new; `ask` of the merge with its answer stores both rows and says
## what it did. A malformed shot input is refused before it is sent.
## A read-only slot answers with the store's read-only words and writes nothing. A
## request aimed at a store id that is not the open one writes nothing and says so,
## and is not applied to another store that is open. The user's own database is
## refused the same way. A compaction (`rqCompact`) of a read-only slot is refused with
## the same words. A stop after the request was handed leaves all of the rows; a stop
## before it was handed leaves none.
##
## Seen to fail: with the request answered and not applied, `planThenMerge` read
## back 0 rows ("the merge was not stored"). With the plan's result not put in the
## answer, `planThenMerge` read 0 new ("the plan was not answered"). With the compaction
## not asking `whyNot` for a write, "a read-only slot was compacted".

import std/[atomics, monotimes, options, os, strutils, times]
import viewSEG/core/inbox
import viewSEG/core/store/db
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobcountwrite, jobqueries,
  queries, schema, storeprotocol, storethread]
import utils/waiting

const Now = 1_763_200_961_123_456_789'i64

type Mail = object
  box: Inbox
  all: seq[Msg]

proc tempFolder(): string =
  result = getTempDir() / ("tjobrequest-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc pump(m: var Mail) =
  var got: seq[Msg]
  m.box.drainInto(got)
  for x in got.mitems:
    m.all.add move x

proc isAnswer(x: Msg): bool =
  x.kind in {mkRecordsLookedUp, mkRecordsWritten, mkRecordsPage, mkRecordsPlan, mkRecordsDone}

proc indexOf(m: var Mail; pred: proc (x: Msg): bool): int =
  let deadline = getMonoTime() + initDuration(seconds = 30)
  result = -1
  while result < 0 and getMonoTime() < deadline:
    m.pump()
    for i in 0..<m.all.len:
      if pred(m.all[i]):
        return i
    sleep 2

proc answerTo(m: var Mail; id: RequestId): Answer =
  let at = m.indexOf(proc (x: Msg): bool = x.isAnswer and x.recAnswer.request == id)
  doAssert at >= 0, "no answer to request " & $id
  m.all[at].recAnswer

proc stateOf(m: var Mail; store: StoreId; states: set[StoreState]): StoreStatus =
  let at = m.indexOf(proc (x: Msg): bool =
    x.kind == mkRecordsState and x.recStatus.store == store and x.recStatus.state in states)
  doAssert at >= 0, "the state of store " & $store & " never became one asked for"
  m.all[at].recStatus

type Rig = object
  mail: Mail
  th: StoreThread

proc newRig(): Rig =
  result.mail.box = initInbox()
  result.th = newStoreThread(result.mail.box.poster())

proc opened(r: var Rig; path: string; kind = skProject; mode = dmReadWrite): StoreId =
  result = r.th.openStore(path, kind, mode)
  discard r.mail.stateOf(result, {ssReady, ssReadOnly, ssUnavailable})

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc countOf(path, table: string): int64 =
  var d = open(path, RecordsAppId, Migrations, dmReadOnly)
  result = d.scalar("SELECT count(*) FROM " & table)
  d.close()

proc figures(expected, loaded, traces: int64): JobCountRow =
  result.expected = expected
  result.loaded = loaded
  result.all.traces = traces

proc intOf(path, sql: string): int64 =
  var d = open(path, RecordsAppId, Migrations, dmReadOnly)
  result = d.scalar(sql)
  d.close()

proc twoShots(): ShotInput =
  ShotInput(fields: {sfStatus, sfSourceLine, sfShotPoint}, rows: @[
    ShotRow(inputRow: 1, timeUtcUs: some(1'i64), valid: 1, statusText: "1",
      sourceLine: some(10.0), shotPoint: some(20.0)),
    ShotRow(inputRow: 2, timeUtcUs: some(2'i64), valid: 0, statusText: "0",
      sourceLine: some(11.0), shotPoint: some(21.0))])

proc mergeOf(store: StoreId): Request =
  ## The merge of `twoShots` into an empty table, answered as its plan would be.
  jobRequest(store, mergeShotsPayload(twoShots(),
    ShotAnswer(digest: digestOf(twoShots()), revision: 0)))

proc contentAt(i: int): WriteOp =
  contentOp(1000 + i, uint64(i + 1), none(uint64), 0, Now)

proc armPause() =
  pauseHits.store(0)
  pauseRelease.store(0)
  pauseGate = true

proc releasePause() =
  pauseRelease.store(1_000_000)
  pauseGate = false

proc main*() =
  let dir = tempFolder()
  try:
    block planThenMerge:
      var r = newRig()
      let path = dir / "replace.vsdb"
      let st = r.opened(path)
      doAssert r.mail.stateOf(st, {ssReady}).state == ssReady
      doAssert countOf(path, "job_source") == 0
      let plan = r.th.ask(jobRequest(st, planShotsPayload(twoShots())), 30_000)
      doAssert plan.kind == akOk, plan.why
      doAssert plan.shotPlan.added == 2, "the plan was not answered"
      doAssert countOf(path, "job_source") == 0, "the plan wrote"
      let ans = r.th.ask(jobRequest(st, mergeShotsPayload(twoShots(),
        answerShotPlan(plan.shotPlan, remove = false))), 30_000)
      doAssert ans.kind == akOk, ans.why
      doAssert ans.shotMerge.committed and ans.shotMerge.total == 2, $ans.shotMerge
      doAssert ans.shotMerge.changes.len == 2
      doAssert countOf(path, "job_source") == 2, "the merge was not stored"
      doAssert r.th.stop()

    block readOnlySlot:
      var r = newRig()
      let path = dir / "ro.vsdb"
      let rw = r.opened(path)
      doAssert r.th.ask(fenceRequest(rw), 30_000).kind == akOk
      let ro = r.opened(path, mode = dmReadOnly)
      doAssert r.mail.stateOf(ro, {ssReadOnly}).state == ssReadOnly
      let ans = r.th.ask(mergeOf(ro), 30_000)
      doAssert ans.kind == akUnavailable and ans.why == "the database is open read-only",
        ans.why
      doAssert countOf(path, "job_source") == 0, "a read-only slot wrote"
      # a compaction is a write: refused the same way, nothing removed
      let compacted = r.th.ask(compactRequest(ro, @[], 0, @[]), 30_000)
      doAssert compacted.kind == akUnavailable and
        compacted.why == "the database is open read-only", "a read-only slot was compacted"
      doAssert r.th.stop()

    block notTheOpenStore:
      var r = newRig()
      let path = dir / "open.vsdb"
      let other = dir / "other.vsdb"
      let st = r.opened(path)
      let kept = r.opened(other)
      let aimed = StoreId(1000)
      doAssert aimed != st and aimed != kept
      let ans = r.th.ask(mergeOf(aimed), 30_000)
      doAssert ans.kind == akUnavailable and ans.why == "there is no such database", ans.why
      doAssert countOf(path, "job_source") == 0
      doAssert countOf(other, "job_source") == 0, "the request was redirected"
      let closeId = r.th.closeStore(st)
      doAssert r.mail.answerTo(closeId).kind == akOk
      let late = r.th.ask(mergeOf(st), 30_000)
      doAssert late.kind == akUnavailable and
        late.why == "the database is closing, so this write is not kept", late.why
      doAssert countOf(other, "job_source") == 0, "a closed store's request wrote the open one"
      doAssert countOf(path, "job_source") == 0
      doAssert r.th.stop()

    block usersOwnDatabase:
      var r = newRig()
      let path = dir / "user.vsdb"
      let st = r.opened(path, kind = skUser)
      doAssert r.mail.stateOf(st, {ssReady}).kind == skUser
      let ans = r.th.ask(mergeOf(st), 30_000)
      doAssert ans.kind == akUnavailable and
        ans.why == "the user's own database does not hold job rows", ans.why
      doAssert countOf(path, "job_source") == 0, "the user's database was written"
      doAssert r.th.stop()

    block stopAfterHanded:
      # the request is queued while a bulk chunk is in hand, then stop: all rows
      var r = newRig()
      let path = dir / "stop-after.vsdb"
      let st = r.opened(path)
      armPause()
      let bulk = r.th.send(bulkWriteRequest(st, @[@[contentAt(1), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      let id = r.th.send(mergeOf(st))
      doAssert id != NoRequest, "the request was not handed"
      doAssert r.th.stop(getMonoTime() + initDuration(seconds = 20))
      releasePause()
      let ans = r.mail.answerTo(id)
      doAssert ans.kind == akOk, ans.why
      doAssert countOf(path, "job_source") == 2, "a stop after the hand left a partial log"
      discard bulk

    block stopBeforeHanded:
      var r = newRig()
      let path = dir / "stop-before.vsdb"
      let st = r.opened(path)
      doAssert r.th.stop()
      let ans = r.th.ask(mergeOf(st), 5_000)
      doAssert ans.kind == akUnavailable, ans.why
      doAssert countOf(path, "job_source") == 0, "a request after the stop was stored"

    block payloadRefused:
      var r = newRig()
      let path = dir / "bad.vsdb"
      let st = r.opened(path)
      let bad = Request(store: st, kind: rqJob, job: JobPayload(op: joReplaceReceivers,
        receivers: @[JobReceiverRow(line: Inf, point: 1.0)]))
      doAssert "not finite" in bad.whyInvalid
      let ans = r.th.ask(bad, 30_000)
      doAssert ans.kind == akFailed and "not finite" in ans.why, ans.why
      doAssert countOf(path, "job_receiver") == 0
      var twice = twoShots()
      twice.columns = @[ShotColumn(name: "Note"), ShotColumn(name: "Note")]
      for row in twice.rows.mitems: row.cells = @["a", "b"]
      let doubled = jobRequest(st, mergeShotsPayload(twice, ShotAnswer()))
      doAssert "given twice" in doubled.whyInvalid, doubled.whyInvalid
      let plan = r.th.ask(jobRequest(st, planShotsPayload(twice)), 30_000)
      doAssert plan.kind == akFailed and "given twice" in plan.why, plan.why
      let none = Request(kind: rqJob, job: clearSurveyPayload())
      doAssert none.whyInvalid == "a job write names no store"
      doAssert r.th.stop()

    block otherOperations:
      var r = newRig()
      let path = dir / "ops.vsdb"
      let st = r.opened(path)
      let stations = r.th.ask(jobRequest(st, replaceReceiversPayload(
        @[JobReceiverRow(line: 1.0, point: 2.0, templateSources: some(3'i64))])), 30_000)
      doAssert stations.kind == akOk, stations.why
      doAssert countOf(path, "job_receiver") == 1
      doAssert r.th.ask(mergeOf(st), 30_000).kind == akOk
      let totals = r.th.ask(jobRequest(st, templateReceiversPayload(
        @[TemplateReceivers(line: 10.0, point: 20.0, receivers: 4)], true)), 30_000)
      doAssert totals.kind == akOk, totals.why
      doAssert intOf(path,
        "SELECT template_receivers FROM job_source WHERE time_utc_us = 1") == 4
      let cleared = r.th.ask(jobRequest(st, clearSurveyPayload()), 30_000)
      doAssert cleared.kind == akOk, cleared.why
      doAssert countOf(path, "job_receiver") == 0, "clear survey left receiver rows"
      doAssert countOf(path, "job_source") == 2, "clear survey removed the shot log"
      let gone = r.th.ask(jobRequest(st, clearShotsPayload()), 30_000)
      doAssert gone.kind == akOk, gone.why
      doAssert countOf(path, "job_source") == 0
      doAssert r.th.stop()

    block commitOneFile:
      var d = open(dir / "commit.vsdb", RecordsAppId, Migrations)
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(1, 1, 1, 1, 0)"
      let a = ContentId(d.lastInsertRowId)
      d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
        "source_type, source_id) VALUES(1000, 1, '', 0, '', '')"
      d.exec "INSERT INTO job_receiver(line, point) VALUES(3, 4)"
      d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
        "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 0, 0, 0, " &
        "1, 1, 0, 0, 2, 4, 1)"
      let g = d.lastInsertRowId
      d.close()
      var counts = JobCountRow(expected: 4, loaded: 2)
      counts.all.traces = 2
      var file = JobFileCommit(token: 9, ordinal: 0, files: 1, kind: jgkShot,
        switches: defaultSwitches(jgkShot), content: a, grid: g,
        owners: @[JobKeyedRow(shot: 1000, counts: counts)],
        destinations: @[JobKeyedRow(line: 3.0, point: 4.0, counts: counts, bin: 1)],
        bins: @[JobBinDelta(bin: 1, fold: 2)])
      var r = newRig()
      let st = r.opened(dir / "commit.vsdb")
      let ans = r.th.ask(jobRequest(st, commitFilePayload(file)), 30_000)
      doAssert ans.kind == akOk and ans.jobFile.status == jfsApplied, ans.why
      doAssert intOf(dir / "commit.vsdb",
        "SELECT loaded_receivers FROM job_source") == 2, "the commit was not stored"
      doAssert intOf(dir / "commit.vsdb", "SELECT fold FROM job_bin") == 2
      file.failAfter = 1
      file.token = 10
      let failed = r.th.ask(jobRequest(st, commitFilePayload(file)), 30_000)
      doAssert failed.kind == akFailed and "owner side" in failed.why, failed.why
      doAssert intOf(dir / "commit.vsdb",
        "SELECT count(*) FROM job_owner_file WHERE content_id = " & $int64(a)) == 1,
        "a failed commit left a second link"
      file.failAfter = 0
      file.token = 9
      let again = r.th.ask(jobRequest(st, commitFilePayload(file)), 30_000)
      doAssert again.kind == akOk and again.jobFile.again, again.why
      doAssert intOf(dir / "commit.vsdb",
        "SELECT loaded_receivers FROM job_source") == 2, "a retried file was counted twice"
      doAssert r.th.stop()
      var r2 = newRig()
      let st2 = r2.opened(dir / "commit.vsdb")
      var next = file
      next.token = 11
      next.ordinal = 0
      next.files = 1
      next.content = a
      next.freshFold = true
      let resumed = r2.th.ask(jobRequest(st2, commitFilePayload(next)), 30_000)
      doAssert resumed.kind == akOk and resumed.jobFile.status == jfsApplied, resumed.why
      doAssert intOf(dir / "commit.vsdb", "SELECT fold FROM job_bin") == 2,
        "a resumed selection recounted a committed file"
      doAssert r2.th.stop()

    block removeOneFile:
      var d = open(dir / "remove.vsdb", RecordsAppId, Migrations)
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(1, 1, 1, 1, 0)"
      let a = ContentId(d.lastInsertRowId)
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(2, 2, 1, 1, 0)"
      let b = ContentId(d.lastInsertRowId)
      d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
        "source_type, source_id) VALUES(1000, 1, '', 0, '', '')"
      d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
        "source_type, source_id) VALUES(2000, 1, '', 0, '', '')"
      d.close()
      var prep = open(dir / "remove.vsdb", RecordsAppId, Migrations)
      doAssert prep.commitJobFile(JobFileCommit(token: 3, ordinal: 0, files: 1,
        kind: jgkShot, switches: defaultSwitches(jgkShot), content: a,
        owners: @[JobKeyedRow(shot: 1000, counts: figures(4, 2, 2))])).status == jfsApplied
      doAssert prep.commitJobFile(JobFileCommit(token: 4, ordinal: 0, files: 1,
        kind: jgkShot, switches: defaultSwitches(jgkShot), content: b,
        owners: @[JobKeyedRow(shot: 2000, counts: figures(5, 1, 1))])).status == jfsApplied
      prep.close()
      var r = newRig()
      let st = r.opened(dir / "remove.vsdb")
      var one = JobRemoveFile(content: a, readable: true,
        owners: @[JobKeyedRow(shot: 1000, counts: figures(4, 2, 2))])
      let gone = r.th.ask(jobRequest(st, removeFilesPayload(JobFileRemove(files: @[one]))),
        30_000)
      doAssert gone.kind == akOk and gone.jobFiles.len == 1 and
        gone.jobFiles[0].status == jfsApplied, gone.why
      doAssert intOf(dir / "remove.vsdb",
        "SELECT loaded_receivers FROM job_source WHERE time_utc_us = 1000") == 0
      doAssert intOf(dir / "remove.vsdb",
        "SELECT loaded_receivers FROM job_source WHERE time_utc_us = 2000") == 1,
        "the store thread's remove changed the file that stayed"
      one.content = b
      one.path = "/moved/b.sgy"
      one.owners = @[JobKeyedRow(shot: 2000, counts: figures(5, 1, 1))]
      let moved = r.th.ask(jobRequest(st, removeFilesPayload(JobFileRemove(files: @[one]))),
        30_000)
      doAssert moved.kind == akOk and moved.jobFiles[0].status == jfsApplied, moved.why
      doAssert r.th.stop()

    block commitRefused:
      var r = newRig()
      let path = dir / "commit-bad.vsdb"
      let st = r.opened(path)
      var bad = JobFileCommit(token: 0, ordinal: 0, files: 1, kind: jgkShot,
        content: ContentId(1))
      let req = jobRequest(st, commitFilePayload(bad))
      doAssert "no token" in req.whyInvalid, req.whyInvalid
      let ans = r.th.ask(req, 30_000)
      doAssert ans.kind == akFailed and "no token" in ans.why, ans.why
      doAssert countOf(path, "job_owner_file") == 0
      doAssert r.th.stop()
  finally:
    releasePause()
    removeDir(dir)
  echo "tjobrequest: ok"

when isMainModule:
  main()
