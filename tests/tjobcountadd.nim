## Add and clear job counts through the worker and the store (`jobcountcommit`,
## `jobcountsstate`, `ckAddJobCounts`, `ckClearJobCounts`). A refused selection is
## not asked. A cancel before the ask sends nothing. A cancel after a file was
## sent keeps that file. A raised ask does not mark that file applied. A timeout
## after the ask was handed counts as applied. An unconfirmed overwrite and an
## agent's own confirmation start nothing. A confirmed add or clear is ordered
## writing, so leaving asks, and an import, a shot log, a survey update and a
## join are refused while it runs. A clear that lands drops the staged selection.
##
## The map's copy of the stored fold holds the preview's bins on its pre-plot grid. The
## capture reads the generation and shot revision (a project past 0 takes the add); a clear
## between the capture and the commit refuses the file; job tables it cannot read stage nothing.
## An add after a landed add captures its own preview; two copies of a remembered file are
## one content, the second found by its hash (`findContent`).
##
## Seen to fail: with `surveyFoldGrid` returning none, "no survey fold grid". With
## `specOf` storing first inline and crossline 0, "stored first inline 0.0, crossline 0.0
## is not the survey grid's 1.0, 1.0"; with `putBins` writing the cell index, the fold
## read's "a stored bin is outside the grid (inline)". With the capture's generation and
## shot revision 0, "the window add did not land" ("the shot table changed since the file
## was read"); without its `held.read` check, "a capture that could not read the job tables
## was not refused". With the landed add's selection kept staged, "the add after a landed
## add committed that selection again"; with `findContent` making a content without its
## lookup and hash, "a copy of a remembered file was made another content". Without
## `beginAdd`'s busy check, "an add during a capture was not refused"; without
## `ensureGrid` reusing the stored grid, "the later commit's bins are not on the stored grid".
## Without the agent's add ask, "an agent confirmed the add itself".
## Without the agent's clear ask, "an agent confirmed the clear itself".
## Without the cancel check before each ask (`runAdd`), "a cancel after the ask
## asked the next file", and the held add "sent a file" after its cancel. The test
## holds the add in its phases through the job hook (`utils/steps`). Without
## `askApplied` treating a timeout as applied, "a timed-out ask was not applied".
## Without the per-file catch, the ask's "disk" error is not caught. With
## `userWrite` off the commit, "the add is not named". Without the import, shot
## log, survey or join guard, that command "was not refused".

import std/[atomics, math, options, os, strutils, tables]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[agentask, filejobs, foldjobs, jobs, qualityjobs, shotfollowtarget, shotlog,
  state]
import viewSEG/core/app/[foldcopy, jobcountcommit, jobcountsstate, mapfold]
from viewSEG/core/records/jobcountrows import JobCountRow
import viewSEG/core/records/[foldread, jobcountread, jobcountswitches, jobcountwrite,
  queries, schema, storeprotocol, storethread]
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

proc writeShot(path: string; time: float64) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: time))
  for p in 1 .. 4:
    var k = initTraceKeys()
    k.record = 7
    k.channel = float64(p)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(p), 1'i16)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    var data = newSeq[float32](40)
    for i in 0 ..< 40: data[i] = float32(sin(float64(i + p) * 0.7))
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "file was not written: " & path

type TimeAsk = object
  path: string
  outp: ptr int64

proc readTime(ask: TimeAsk) {.thread.} =
  let s = openSession(ask.path)
  ask.outp[] = queryOfTrace(s.file, 0, s.file.index.keys[0]).timeUs.get

proc shotTime(path: string): int64 =
  ## Off this thread: a door that follows another runs after the UI thread is marked.
  var got = 0'i64
  var th: Thread[TimeAsk]
  createThread(th, readTime, TimeAsk(path: path, outp: addr got))
  joinThread(th)
  got

proc writeSurvey(dir: string): seq[string] =
  ## S, R and X for source 1/99 and receivers 10/1 .. 10/4, so the preview's gathers match.
  let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
  proc point(kind: SpsPointKind; line, pt, x, y: float64): SpsPoint =
    SpsPoint(kind: kind, line: line, point: pt, index: 1, code: "G1", easting: x,
      northing: y, dayOfYear: -1, hour: -1, minute: -1, second: -1)
  var s, r = SpsFile(headers: @[header])
  s.points.add point(pkSource, 1, 99, 500, 0)
  for p in 1 .. 4:
    r.points.add point(pkReceiver, 10, float64(p), float64(p) * 25, 100)
  var x = SpsFile(headers: @[header])
  x.relations.add SpsRelation(fieldRecord: 7, recordIncrement: 1, instrumentCode: '1',
    srcLine: 1, srcPoint: 99, srcIndex: 1, fromChannel: 1, toChannel: 4,
    channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 4, rcvIndex: 1)
  result = @[dir / "door.s", dir / "door.r", dir / "door.x"]
  doAssert writeSps(s, result[0]).len == 0
  doAssert writeSps(r, result[1]).len == 0
  doAssert writeSps(x, result[2]).len == 0

proc seedShot(path: string; time: int64) =
  ## A shot row, written as a shot log import leaves it: the store only writes traces onto
  ## a row that is already there.
  let db = open(path, RecordsAppId, Migrations)
  let st = db.prepare("INSERT INTO job_source(time_utc_us, source_line, shot_point, " &
    "point_index, valid, status_text, status_known, source_type, source_id) " &
    "VALUES(?1, 1, 99, 1, 1, '', 0, '', '')")
  st.bindInt(1, time)
  doAssert st.step() == false

proc advanceMeta(path: string; generation, shots: int64) =
  ## Advances the job tables' generation and shot table revision, as another program's
  ## clear and shot log import would.
  let db = open(path, RecordsAppId, Migrations)
  db.exec "UPDATE job_meta SET generation = generation + " & $generation &
    ", shot_revision = shot_revision + " & $shots & " WHERE id = 1"

proc storedSums(path: string): tuple[traces, bins: int64] =
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let traces = db.prepare("SELECT COALESCE(SUM(traces), 0) FROM job_source")
  doAssert traces.step()
  result.traces = traces.columnInt(0)
  let bins = db.prepare("SELECT COALESCE(SUM(fold), 0) FROM job_bin")
  doAssert bins.step()
  result.bins = bins.columnInt(0)

proc storedGrid(path: string): tuple[rows, id, bins: int64; inlines, crosslines: int] =
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let n = db.prepare("SELECT COUNT(*) FROM job_grid")
  doAssert n.step()
  result.rows = n.columnInt(0)
  let meta = db.prepare("SELECT grid_id FROM job_meta WHERE id = 1")
  doAssert meta.step()
  if not meta.columnIsNull(0): result.id = meta.columnInt(0)
  if result.id > 0:
    let b = db.prepare("SELECT COALESCE(SUM(fold), 0) FROM job_bin WHERE grid_id = ?1")
    b.bindInt(1, result.id)
    doAssert b.step()
    result.bins = b.columnInt(0)
    let g = db.prepare("SELECT inlines, crosslines FROM job_grid WHERE id = ?1")
    g.bindInt(1, result.id)
    doAssert g.step()
    result.inlines = int(g.columnInt(0))
    result.crosslines = int(g.columnInt(1))

proc foldFinds(path: string; gridId: int64): bool =
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let page = db.readFoldTiles(FoldTileAsk())
  page.state == cpPage and page.grid.id == gridId and page.rows.len > 0

proc mapReads(st: var AppState; grid: Binning; want: Table[int, int64]; name: string) =
  ## The map's copy of the stored fold (`app/mapfold`) holds the preview's bins, at the
  ## survey grid's places, on a grid equal to the map's own pre-plot fold grid.
  doAssert st.settled((st.followMapFold(true); st.mapFold.finished)),
    name & " map did not read the stored fold: " & st.mapFold.failed
  doAssert st.mapFold.hasGrid, name & " map found no stored grid"
  let g = st.mapFold.gridOf
  let c0 = grid.location(0)
  doAssert g.firstInline == c0.inline and g.firstCrossline == c0.crossline,
    name & " stored first inline " & $g.firstInline & ", crossline " & $g.firstCrossline &
    " is not the survey grid's " & $c0.inline & ", " & $c0.crossline
  var got = initTable[int, int64]()
  for t in st.mapFold.tiles[]: got[t.inline * g.crosslines + t.crossline] = int64(t.fold)
  doAssert got == want, name & " map read " & $got & " not the preview's " & $want
  let plan = FoldSink()
  discard st.jobs.submit(foldSpec(), foldWork(foldInputs(st.survey, 50, 50), plan))
  doAssert st.settled(st.jobs.active.len == 0 and plan.result.ok), "no pre-plot fold"
  doAssert g.sameGrid(plan.result), name & " stored grid is not the map's pre-plot grid"
  st.followMapFold(false)

proc door(agent: bool) =
  ## A ready preview, not a staged plan, is captured and committed. Two projects, so the
  ## first door's staged overwrite does not make the second skip the capture.
  let name = if agent: "agent" else: "window"
  let dir = tempFolder("tjobcountadd-door-" & name)
  createDir(dir / "scratch")
  createDir(dir / "data")
  let shot = dir / "data" / "shot.sgd"
  writeShot(shot, 1_700_000_000.0)
  let logged = shotTime(shot)
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let survey = writeSurvey(dir / "data")
    st.apply Command(kind: ckLoadSurvey, paths: survey)
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
      "the survey did not load"
    var sized = st.settings
    sized.map.foldAlong = 50
    sized.map.foldAcross = 50
    st.apply Command(kind: ckSettings, settings: sized)
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let log = ShotView(rows: @[shotlog.Shot(timeUtcUs: some(logged), sourceLine: 1,
      shotPoint: 99)])
    var roster: seq[StationKey] = @[]
    for p in 1 .. 4: roster.add stationKey(10, float64(p), 0)
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = newJobCountInputs(log, false, roster, x, o, some(grid.get), dir / "scratch")
    let sink = st.requestJobCountPreview(jcQuality, inputs, "door", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    doAssert sink != nil and sink.result.jobCounted and sink.result.jobCountsWhy.len == 0,
      sink.result.jobCountsWhy
    let wantTraces = sink.result.jobCounts.traces
    var wantBins = 0'i64
    for _, fold in sink.result.jobCounts.fold.bins: wantBins += fold
    doAssert wantTraces > 0, "the preview counted no traces: " & $sink.result.jobCounts.issues
    seedShot(st.recordsFile, logged)
    # the capture must read these on the worker, or the store refuses the rows
    advanceMeta(st.recordsFile, generation = 3, shots = 2)
    if agent:
      st.apply Command(kind: ckAddJobCounts, origin: coAgent)
      doAssert st.settled(not st.jobCounts.writing and st.jobCounts.needsConfirm),
        "the agent add did not stage the overwrite"
      st.askPass = 1
      st.apply Command(kind: ckAddJobCounts, origin: coAgent)
    else:
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true,
        jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the " & name & " add did not land: " & st.jobCounts.commitRun.why & " " &
        $st.jobCounts.commitRun.outcomes
    let got = storedSums(st.recordsFile)
    doAssert got.traces == wantTraces, name & " stored traces " & $got.traces &
      " preview " & $wantTraces
    doAssert got.bins == wantBins, name & " stored fold " & $got.bins & " preview " & $wantBins
    let stored = storedGrid(st.recordsFile)
    doAssert stored.rows == 1, name & " stored " & $stored.rows & " grids"
    doAssert stored.id > 0, name & " stored no grid id"
    doAssert stored.inlines == grid.get.inlines and stored.crosslines == grid.get.crosslines,
      name & " stored " & $stored.inlines & "x" & $stored.crosslines & " not the survey grid " &
      $grid.get.inlines & "x" & $grid.get.crosslines
    doAssert foldFinds(st.recordsFile, stored.id), name & " stored fold was not found"
    st.mapReads(grid.get, sink.result.jobCounts.fold.bins, name)
    if not agent:
      let records = st.recordsFile
      let gridId = stored.id
      discard st.shutdown()
      st = initAppState()
      st.rememberFilesIn(dir / "cfg")
      st.keepDefaultProjectIn(dir / "cfg")
      st.apply Command(kind: ckOpenProject, projectPath: dir / "job")
      doAssert st.settled(st.inProject and st.recordsFile == records and
        st.recordsStatus.state == ssReady and st.jobs.active.len == 0),
        "the project did not reopen on the stored grid"
      st.apply Command(kind: ckLoadSurvey, paths: survey)
      doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
        "the survey did not reload"
      var resized = st.settings
      resized.map.foldAlong = 50
      resized.map.foldAcross = 50
      st.apply Command(kind: ckSettings, settings: resized)
      let later = dir / "data" / "later.sgd"
      writeShot(later, 1_700_000_100.0)
      let laterTime = shotTime(later)
      seedShot(records, laterTime)
      let again = st.jobFoldGrid
      doAssert again.isSome, "the later preview has no survey grid"
      let (lx, lo) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
      let laterInputs = newJobCountInputs(ShotView(rows: @[shotlog.Shot(timeUtcUs: some(laterTime),
        sourceLine: 1, shotPoint: 99)]), false, roster, lx, lo, some(again.get),
        dir / "scratch")
      let laterSink = st.requestJobCountPreview(jcQuality, laterInputs, "later", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the later preview did not finish"
      doAssert laterSink != nil and laterSink.result.jobCounts.traces > 0,
        "the later preview counted no traces"
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(st.jobCounts.commitRun.applied),
        "the later add did not land: " & st.jobCounts.commitRun.why
      let kept = storedGrid(records)
      doAssert kept.rows == 1 and kept.id == gridId, "a later commit stored another grid"
      var laterBins = 0'i64
      for _, fold in laterSink.result.jobCounts.fold.bins: laterBins += fold
      doAssert kept.bins == stored.bins + laterBins, "the later commit's bins are not on the " &
        "stored grid: " & $kept.bins & " not " & $stored.bins & " + " & $laterBins
      doAssert foldFinds(records, kept.id), "the later fold was not found"
      # two copies of `later` after that add landed: the add captures them, not the landed
      # selection again, and the second copy is found by its hash as the first's content
      let twins = @[dir / "data" / "twin.sgd", dir / "data" / "twin2.sgd"]
      for t in twins: copyFile(later, t)
      discard st.requestJobCountPreview(jcQuality, laterInputs, "twins", twins)
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the copies' preview did not finish"
      # held while it hashes the first copy: another add is refused, not a second capture
      holdStep("reading every byte")
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(inStep("reading every byte").len == 1), "the capture did not hash"
      let busy = st.log.nextSerial
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      let refused = st.said(busy, "job counts are being committed")
      releaseStep("reading every byte")
      doAssert refused, "an add during a capture was not refused"
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.outcomes.len > 0 and
        st.jobCounts.commitRun.outcomes[0].path != later),
        "the add after a landed add committed that selection again: " &
        $st.jobCounts.commitRun.outcomes
      doAssert st.jobCounts.commitRun.outcomes.len == 2, $st.jobCounts.commitRun.outcomes
      block:
        let db = open(records, RecordsAppId, Migrations, dmReadOnly)
        var ids: seq[int64] = @[]
        for t in twins:
          let seen = db.prepare("SELECT content_id FROM sighting WHERE path = ?1")
          seen.bindText(1, t)
          doAssert seen.step(), t & " was not seen"
          ids.add seen.columnInt(0)
        doAssert ids[0] == ids[1], "a copy of a remembered file was made another content " &
          "(" & $ids & "), not found by its hash"
      st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.applied and st.jobCounts.commitRun.generation > 0),
        "the clear did not land"
      let left = storedGrid(records)
      doAssert left.rows == 1 and left.id == gridId, "the clear removed the fold grid"
      # the clear dropped the staged selection: a new preview's add captures again, and
      # another program's clear landing between that capture and the commit is refused
      discard st.requestJobCountPreview(jcQuality, laterInputs, "stale", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the preview after the clear did not finish"
      holdStep(CommitPhase)
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(inStep(CommitPhase).len == 1), "the stale add was not held"
      advanceMeta(records, generation = 1, shots = 0)
      releaseStep(CommitPhase)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0),
        "the stale add did not end"
      let stale = st.jobCounts.commitRun
      doAssert not stale.applied and stale.outcomes.len == 1 and
        "cleared since the file was read" in stale.outcomes[0].why,
        "a stale generation was not refused: " & $stale.outcomes
      # job tables the capture cannot read (a counted grid with no row): it stages nothing
      st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.applied), "the second clear did not land"
      discard st.requestJobCountPreview(jcQuality, laterInputs, "unread", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the preview after the second clear did not finish"
      block:
        let db = open(records, RecordsAppId, Migrations)
        db.exec "PRAGMA foreign_keys = OFF"
        db.exec "UPDATE job_meta SET grid_id = grid_id + 1000 WHERE id = 1"
      let unread = st.log.nextSerial
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0),
        "the unread add did not end"
      doAssert st.said(unread, "the job tables could not be read"),
        "a capture that could not read the job tables was not refused"
  finally:
    discard st.shutdown()
    removeDir(dir)

proc doors() =
  door(agent = false)
  door(agent = true)

proc main*() =
  installSteps()
  policy()
  workerHold()
  storeReplay()
  doors()
  windowed()
  echo "tjobcountadd: ok"

when isMainModule:
  main()
