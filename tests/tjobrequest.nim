## The store request that writes the job tables (`rqJob`, `core/records/storeprotocol`,
## applied in `storethread`). `ask` of a two-row shot-log replace stores both rows.
## A read-only slot answers with the store's read-only words and writes nothing. A
## request aimed at a store id that is not the open one writes nothing and says so,
## and is not applied to another store that is open. The user's own database is
## refused the same way. A stop after the request was handed leaves all of the rows;
## a stop before it was handed leaves none.
##
## Seen to fail: with the request answered and not applied, `replaceTwoRows` read
## back 0 rows ("the replace was not stored").

import std/[atomics, monotimes, options, os, strutils, times]
import viewSEG/core/inbox
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema, storeprotocol, storethread]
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
  for x in got:
    m.all.add x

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

proc intOf(path, sql: string): int64 =
  var d = open(path, RecordsAppId, Migrations, dmReadOnly)
  result = d.scalar(sql)
  d.close()

proc twoRows(): seq[JobSourceRow] =
  @[JobSourceRow(rowN: 1, valid: 1, statusKnown: 1, statusText: "1",
      sourceLine: some(10.0), shotPoint: some(20.0)),
    JobSourceRow(rowN: 2, valid: 0, statusKnown: 1, statusText: "0",
      sourceLine: some(11.0), shotPoint: some(21.0))]

proc replaceOf(store: StoreId): Request =
  jobRequest(store, replaceLogPayload("log-a", twoRows()))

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
    block replaceTwoRows:
      var r = newRig()
      let path = dir / "replace.vsdb"
      let st = r.opened(path)
      doAssert r.mail.stateOf(st, {ssReady}).state == ssReady
      doAssert countOf(path, "job_source") == 0
      let ans = r.th.ask(replaceOf(st), 30_000)
      doAssert ans.kind == akOk, ans.why
      doAssert countOf(path, "job_source") == 2, "the replace was not stored"
      doAssert r.th.stop()

    block readOnlySlot:
      var r = newRig()
      let path = dir / "ro.vsdb"
      let rw = r.opened(path)
      doAssert r.th.ask(fenceRequest(rw), 30_000).kind == akOk
      let ro = r.opened(path, mode = dmReadOnly)
      doAssert r.mail.stateOf(ro, {ssReadOnly}).state == ssReadOnly
      let ans = r.th.ask(replaceOf(ro), 30_000)
      doAssert ans.kind == akUnavailable and ans.why == "the database is open read-only",
        ans.why
      doAssert countOf(path, "job_source") == 0, "a read-only slot wrote"
      doAssert r.th.stop()

    block notTheOpenStore:
      var r = newRig()
      let path = dir / "open.vsdb"
      let other = dir / "other.vsdb"
      let st = r.opened(path)
      let kept = r.opened(other)
      let aimed = StoreId(1000)
      doAssert aimed != st and aimed != kept
      let ans = r.th.ask(replaceOf(aimed), 30_000)
      doAssert ans.kind == akUnavailable and ans.why == "there is no such database", ans.why
      doAssert countOf(path, "job_source") == 0
      doAssert countOf(other, "job_source") == 0, "the request was redirected"
      let closeId = r.th.closeStore(st)
      doAssert r.mail.answerTo(closeId).kind == akOk
      let late = r.th.ask(replaceOf(st), 30_000)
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
      let ans = r.th.ask(replaceOf(st), 30_000)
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
      let id = r.th.send(replaceOf(st))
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
      let ans = r.th.ask(replaceOf(st), 5_000)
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
      doAssert r.th.ask(replaceOf(st), 30_000).kind == akOk
      let totals = r.th.ask(jobRequest(st, templateReceiversPayload(
        @[TemplateReceivers(line: 10.0, point: 20.0, receivers: 4)], true)), 30_000)
      doAssert totals.kind == akOk, totals.why
      doAssert intOf(path,
        "SELECT template_receivers FROM job_source WHERE row_n = 1") == 4
      let cleared = r.th.ask(jobRequest(st, clearSurveyPayload()), 30_000)
      doAssert cleared.kind == akOk, cleared.why
      doAssert countOf(path, "job_receiver") == 0, "clear survey left receiver rows"
      doAssert countOf(path, "job_source") == 2, "clear survey removed the shot log"
      let gone = r.th.ask(jobRequest(st, deleteLogPayload("log-a")), 30_000)
      doAssert gone.kind == akOk, gone.why
      doAssert countOf(path, "job_source") == 0
      doAssert r.th.stop()
  finally:
    releasePause()
    removeDir(dir)
  echo "tjobrequest: ok"

when isMainModule:
  main()
