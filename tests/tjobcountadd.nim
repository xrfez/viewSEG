## Add and clear job counts through the worker and the store (`jobcountcommit`,
## `jobcountsstate`, `ckAddJobCounts`, `ckClearJobCounts`). A refused selection is
## not asked. A cancel before the ask sends nothing. A cancel after a file was
## sent keeps that file. A raised ask does not mark that file applied. A timeout
## after the ask was handed counts as applied. An unconfirmed overwrite and an
## agent's own confirmation start nothing. A confirmed add or clear is ordered
## writing, so leaving asks, and an import, a shot log, a survey update and a
## join are refused while it runs. A clear that lands drops the staged selection.
##
## Seen to fail: without the agent's add ask, "an agent confirmed the add itself".
## Without the agent's clear ask, "an agent confirmed the clear itself".
## Without the cancel check before each ask (`runAdd`), "a cancel after the ask
## asked the next file", and the held add "sent a file" after its cancel. The test
## holds the add in its phases through the job hook (`utils/steps`). Without
## `askApplied` treating a timeout as applied, "a timed-out ask was not applied".
## Without the per-file catch, the ask's "disk" error is not caught. With
## `userWrite` off the commit, "the add is not named". Without the import, shot
## log, survey or join guard, that command "was not refused".

import std/[atomics, os, strutils]
import viewSEG/core/[agentask, jobs, state]
import viewSEG/core/app/[jobcountcommit, jobcountsstate]
from viewSEG/core/records/jobcountrows import JobCountRow
import viewSEG/core/records/[jobcountswitches, jobcountwrite, queries,
  schema, storeprotocol, storethread]
import viewSEG/core/store/db
import viewSEG/remote/tools
import utils/[steps, waiting]

type
  Count = ref object
    n: int
  Asked = ref object
    n: Atomic[bool]

proc tempFolder(name: string): string =
  result = getTempDir() / (name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc member(path: string; kind: JobGatherKind; ordinal: int; readable = true;
    generation: int64 = 0; shotRevision: int64 = 0;
    own = jswOverwrite): JobCountMember =
  var sw = defaultSwitches(kind)
  if kind == jgkReceiver: sw.receivers = own else: sw.sources = own
  JobCountMember(path: path, readable: readable,
    commit: JobFileCommit(kind: kind, ordinal: ordinal, files: 1, switches: sw,
      generation: generation, shotRevision: shotRevision))

proc planOf(kind: string; members: seq[JobCountMember]; mixed = false;
    changed = false): JobCountPlan =
  JobCountPlan(kind: kind, members: members, mixed: mixed, changed: changed,
    generation: 0, shotRevision: 0)

proc counting(c: Count; failAt = 0): FileAsk =
  result = proc (file: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
    inc c.n
    if failAt > 0 and c.n == failAt:
      raise newException(ValueError, "disk")
    (true, "")

proc stopping(c: Count; after: int): StopAsk =
  result = proc (): bool {.gcsafe.} = c.n >= after

proc neverStop(): bool {.gcsafe.} = false

proc policy() =
  let shot = member("a.sgy", jgkShot, 0)
  let recv = member("b.sgy", jgkReceiver, 0)
  doAssert needsConfirm(planOf("shot", @[shot]))
  doAssert not needsConfirm(planOf("shot", @[member("a.sgy", jgkShot, 0, own = jswAppend)]))
  doAssert not needsConfirm(planOf("shot", @[shot], mixed = true))
  doAssert refuse(planOf("shot", @[shot, recv], mixed = true)) ==
    "the selection mixes shot and receiver files"
  doAssert refuse(planOf("shot", @[shot], changed = true)) ==
    "the selection changed since it was prepared"
  doAssert refuse(planOf("neither", @[shot])) ==
    "the project counts neither shot nor receiver files"
  doAssert refuse(planOf("shot", @[])) == "no file is staged"
  var otherGen = shot
  otherGen.commit.generation = 4
  doAssert refuse(planOf("shot", @[otherGen])) == "a file was read at another generation"
  var otherRev = shot
  otherRev.commit.shotRevision = 3
  doAssert refuse(planOf("shot", @[otherRev])) ==
    "a file was keyed against another shot table"
  doAssert refuse(planOf("shot", @[recv])) == "a file is not a shot gather"
  doAssert refuse(planOf("receiver", @[shot])) == "a file is not a receiver gather"
  doAssert preparedClear(true, "line").why == "the gather kind is neither shot nor receiver"
  doAssert preparedClear(false, "").why.len == 0
  doAssert preparedClear(true, "receiver").clear.kind == jgkReceiver
  doAssert askApplied(akTimeout, false), "a timed-out ask was not applied"
  doAssert askApplied(akOk, true)
  doAssert not askApplied(akOk, false)
  doAssert not askApplied(akFailed, true)
  doAssert jobCountQuestion(true).len > 0
  doAssert "Survey stations" in jobCountQuestion(true)
  doAssert "already holds" in jobCountQuestion(false)

  var calls = Count()
  let unread = runAdd(planOf("shot", @[member("gone.sgy", jgkShot, 0, readable = false),
    shot]), counting(calls), neverStop)
  doAssert calls.n == 1, "an unreadable file was asked"
  doAssert unread.outcomes[0].why == "the file could not be read"
  doAssert unread.applied

  calls = Count()
  let early = runAdd(planOf("shot", @[shot]), counting(calls),
    proc (): bool {.gcsafe.} = true)
  doAssert calls.n == 0, "a cancel before the ask sent a file"
  doAssert early.why == "cancelled before the ask"
  doAssert not early.applied

  calls = Count()
  let two = @[shot, member("c.sgy", jgkShot, 1)]
  let mid = runAdd(planOf("shot", two), counting(calls), stopping(calls, 1))
  doAssert calls.n == 1, "a cancel after the ask asked the next file"
  doAssert mid.applied, "a cancel after the ask dropped the file"
  doAssert mid.why == "cancelled after a file was sent"

  calls = Count()
  let failed = runAdd(planOf("shot", two), counting(calls, failAt = 1), neverStop)
  doAssert not failed.outcomes[0].applied, "a failed file was marked applied"
  doAssert failed.outcomes[0].why == "disk"
  doAssert failed.outcomes[1].applied, "a later file was not asked"
  doAssert "disk" in outcome(failed, false)

  let cleared = runClear(JobCountClear(), proc (clear: JobCountClear): tuple[applied: bool;
      generation: int64; kind, why: string] {.gcsafe.} = (true, 2, "receiver", ""),
    neverStop)
  doAssert cleared.applied and cleared.generation == 2
  doAssert "receiver" in outcome(cleared, true)

proc workerHold() =
  ## The job hook holds the add after its first file's ask; a cancel then stops it
  ## before the second file (`runAdd`'s check before each ask).
  var jobs = initJobs()
  defer: discard jobs.stop()
  let flag = Asked()
  let asks = Count()
  let sink = CountSink()
  let ask = proc (file: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
    inc asks.n
    flag.n.store(true)
    (true, "")
  holdStep(FileSentPhase)
  let id = jobs.submit(JobSpec(title: AddJobCountsTitle, lane: jlBackground,
    userWrite: true, auto: true),
    addWork(planOf("shot", @[member("a.sgy", jgkShot, 0), member("b.sgy", jgkShot, 1)]),
      ask, sink))
  doAssert waitUntil(flag.n.load), "the ask was not handed"
  doAssert waitUntil(inStep(FileSentPhase).len == 1), "the add was not held after its ask"
  var named = false
  for info in jobs.list:
    if info.id == id and info.spec.userWrite and info.spec.title == AddJobCountsTitle:
      named = true
  doAssert named, "the add is not named"
  doAssert jobs.cancel(id)
  releaseStep(FileSentPhase)
  doAssert waitUntil(cameBack(id)), "the add did not come back"
  doAssert sink.run.applied, "a cancel after the ask dropped the file"
  doAssert asks.n == 1, "a cancel after the ask asked the next file"
  doAssert sink.run.why == "cancelled after a file was sent", sink.run.why

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc content(d: Database; n: int): ContentId =
  d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
    $n & ", " & $n & ", 1, 1, 0)"
  ContentId(d.lastInsertRowId)

proc figures(n: int64): JobCountRow =
  result.expected = n
  result.loaded = n
  result.all.traces = n
  result.all.nonKilled = n

proc fileOf(token: int64; content: ContentId; generation: int64): JobFileCommit =
  JobFileCommit(token: token, ordinal: 0, files: 1, kind: jgkShot,
    switches: defaultSwitches(jgkShot), content: content, generation: generation,
    owners: @[JobKeyedRow(shot: 1000, counts: figures(1))],
    destinations: @[JobKeyedRow(line: 1.0, point: 1.0, counts: figures(1))])

proc storeReplay() =
  let dir = tempFolder("tjobcountadd-store")
  let path = dir / "job.vsdb"
  var contentId: ContentId
  block seed:
    let d = open(path, RecordsAppId, Migrations)
    contentId = d.content(1)
    d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
      "source_type, source_id) VALUES(1000, 1, '', 0, '', '')"
    d.exec "INSERT INTO job_receiver(line, point) VALUES(1, 1)"
    discard d
  var box = initInbox()
  let th = newStoreThread(box.poster())
  let store = th.openStore(path, skProject, dmReadWrite)
  let access = RecordsAccess(link: th.link, store: store)
  let cleared = runClear(JobCountClear(), clearAsk(access), neverStop)
  doAssert cleared.applied, cleared.why
  doAssert cleared.generation == 1, "the clear did not advance the generation"
  let stale = runAdd(planOf("shot", @[JobCountMember(path: "old.sgy", readable: true,
    commit: fileOf(1, contentId, 0))]), fileAsk(access), neverStop)
  doAssert not stale.applied, "a generation from before the clear was counted"
  doAssert "cleared since" in stale.outcomes[0].why, stale.outcomes[0].why
  var freshPlan = planOf("shot", @[JobCountMember(path: "new.sgy", readable: true,
    commit: fileOf(2, contentId, 1))])
  freshPlan.generation = 1
  let fresh = runAdd(freshPlan, fileAsk(access), neverStop)
  doAssert fresh.applied, fresh.outcomes[0].why
  doAssert fresh.outcomes[0].why.len == 0
  discard th.stop()
  removeDir(dir)

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc said(st: AppState; fromSerial: int; bit: string): bool =
  for e in st.log.since(fromSerial):
    if bit in e.text: return true

proc start(config, job: string; data: seq[string]): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0)
  result.apply Command(kind: ckNewProject, projectPath: job, dataFolders: data)
  doAssert result.settled(result.project.dir == job and result.jobs.active.len == 0),
    "the project was not made"
  result.relaunchOnProjectChange(true)
  result.askBeforeLeaving(true)
  doAssert result.settled(result.recordsStatus.state == ssReady), "no records database"

proc windowed() =
  discard toolList()
  let dir = tempFolder("tjobcountadd-app")
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let door = st.considerAsk(Command(kind: ckClearJobCounts, origin: coAgent),
      jobCountQuestion(true))
    doAssert door.door == wdAsked, "the clear was not asked"
    doAssert st.openAsks.len == 1
    doAssert "Survey stations" in st.openAsks[0].words, st.openAsks[0].words
    let shot = member("a.sgy", jgkShot, 0)
    let before = st.log.nextSerial
    doAssert st.stageJobCounts(planOf("shot", @[shot])).len == 0
    st.apply Command(kind: ckAddJobCounts)
    doAssert not st.jobCounts.writing
    doAssert not st.said(before, "Ignored"), "an unconfirmed add was logged"
    let agentAt = st.log.nextSerial
    st.apply Command(kind: ckAddJobCounts, origin: coAgent, jobConfirmed: true)
    doAssert st.said(agentAt, "an add is asked first"), "an agent confirmed the add itself"
    doAssert not st.jobCounts.writing
    let clearAt = st.log.nextSerial
    st.apply Command(kind: ckClearJobCounts)
    doAssert not st.said(clearAt, "Ignored"), "an unconfirmed clear was logged"
    st.apply Command(kind: ckClearJobCounts, origin: coAgent, jobConfirmed: true)
    doAssert st.said(clearAt, "a clear is asked first"), "an agent confirmed the clear itself"
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true, jobSetKind: true,
      jobKind: "line")
    doAssert st.said(clearAt, "neither shot nor receiver")
    discard st.requestJobCounts(jcMissing, JobCountRequest(
      key: "preview",
      spec: JobSpec(title: "scan", lane: jlBackground),
      work: proc (ctx: JobContext) {.gcsafe.} = ctx.setPhase("scanning")))
    doAssert st.settled(st.jobCounts.previewStatus(jcMissing) == psReady),
      "the preview did not finish"
    doAssert st.stageJobCounts(planOf("shot", @[shot])).len == 0
    holdStep(CommitPhase)
    let runAt = st.log.nextSerial
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true)
    doAssert st.settled(st.jobCounts.writing), "the confirmed add did not start"
    doAssert st.jobCounts.previewStatus(jcMissing) == psNone, "the preview was not retired"
    var named = false
    for info in st.jobs.list:
      if info.spec.title == AddJobCountsTitle and info.spec.userWrite: named = true
    doAssert named, "the add is not named"
    st.apply Command(kind: ckImportDatabase, confirmed: true)
    doAssert st.said(runAt, "job counts are being committed"), "the import was not refused"
    let shotAt = st.log.nextSerial
    st.apply Command(kind: ckImportShotLog, logPath: dir / "no.log")
    doAssert st.said(shotAt, "job counts are being committed"), "the shot log was not refused"
    let surveyAt = st.log.nextSerial
    st.apply Command(kind: ckUpdateSurvey)
    doAssert st.said(surveyAt, "job counts are being committed"), "the survey update was not refused"
    let joinAt = st.log.nextSerial
    st.apply Command(kind: ckJoin)
    doAssert st.said(joinAt, "job counts are being committed"), "the join was not refused"
    doAssert st.jobCounts.writing
    st.apply Command(kind: ckCloseProject)
    doAssert st.settled(st.leaveAsking), "the add is not named"
    st.answerLeave(goOn = false)
    doAssert st.jobs.cancel(st.jobCounts.commitJob)
    releaseStep(CommitPhase)
    doAssert st.settled(not st.jobCounts.writing), "the add did not end"
    doAssert st.said(runAt, "cancelled before the ask"), "a cancel before the ask sent a file"
    doAssert st.stageJobCounts(planOf("shot", @[shot])).len == 0
    let clearRun = st.log.nextSerial
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true, jobSetKind: true,
      jobKind: "receiver")
    doAssert st.settled(st.jobCounts.commitRun.applied), "the clear did not land"
    doAssert st.said(clearRun, "receiver"), "the clear did not say the new kind"
    doAssert not st.jobCounts.needsConfirm, "an applied clear kept the selection"
  finally:
    discard st.shutdown()
    removeDir(dir)

proc main*() =
  installSteps()
  policy()
  workerHold()
  storeReplay()
  windowed()
  echo "tjobcountadd: ok"

when isMainModule:
  main()
