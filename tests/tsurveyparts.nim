## Packed X, O and P1 records retain their data and order. Incoming files
## become visible only after publication. The bounds, hash, paging and cleanup
## checks were removed individually and the corresponding assertions failed.
## Publishing parts outside the import transaction left changes after a rejected flip.
## Removing the sweep at open left the abandoned file and its packed parts.
## With the hash over the payload alone, a part whose kind or count was changed was
## paged back ("survey part hash does not match" expected).
## Removing a queued survey write from the close check let the close overtake it.
## A clear is a bulk request that removes one part a turn: left out of `isBulk`, "clear by
## file left a part"; with the clear in hand, or a queued clear, left out of the close check,
## "close overtook a queued survey write"; with a drop removing every part, "a drop by file
## removed other than its first part".
import std/[assertions, atomics, options, os, strutils, tempfiles]
import parseSEG
import viewSEG/core/inbox
import viewSEG/core/records/[jobqueries, schema, storeprotocol, storethread, surveyparts]
import viewSEG/core/store/db
import utils/waiting

proc rows(db: Database; sql: string): int64 =
  let s = db.prepare(sql)
  doAssert s.step()
  s.columnInt(0)

proc draft(name: string): SurveyFileDraft =
  SurveyFileDraft(format: sfSps, name: name, path: name, contents: "XO",
    size: some(1200'i64), modified: some(45'i64), quick: some(42'u64), full: some(high(uint64)),
    headers: @[SpsHeader(code: "H01", description: "Name", data: "Synthetic"),
      SpsHeader(code: "H02", description: "Notes", data: "Two headers")])

proc relation(): SpsRelation =
  SpsRelation(recordType: 'X', fieldTape: "tape\0A", fieldRecord: 24, recordIncrement: 2,
    instrumentCode: '1', srcLineName: "A", srcPointName: "104", srcLine: 90, srcPoint: 104,
    srcIndex: 3, fromChannel: 10, toChannel: 13, channelIncrement: 1, rcvLineName: "B",
    fromReceiverName: "208", toReceiverName: "211", rcvLine: 91, fromReceiver: 208,
    toReceiver: 211, rcvIndex: 2)

proc expectError(body: proc (); expected: string) =
  var why = ""
  try:
    body()
  except StoreError as e:
    why = e.msg
  doAssert expected in why, "expected " & expected & "; got " & why

proc checkPackedParts(path: string) =
  let db = open(path, RecordsAppId, Migrations)
  block headers:
    db.exec """
      CREATE TRIGGER reject_header BEFORE INSERT ON survey_header WHEN NEW.code='broken'
      BEGIN SELECT RAISE(ABORT,'header refused'); END
      """
    var bad = draft("rejected.x")
    bad.headers.add SpsHeader(code: "broken")
    expectError(proc () = discard db.beginSurveyFile(bad), "header refused")
    doAssert db.rows("SELECT count(*) FROM survey_file") == 0 and
      db.rows("SELECT count(*) FROM survey_header") == 0, "a failed header left part of a file"
  let x = packRelations([relation()], rdSource)
  let o = packRelations([relation()], rdReceiver)
  let xFile = db.beginSurveyFile(draft("first.x"))
  db.stageSurveyPart(xFile, 2, o)
  db.stageSurveyPart(xFile, 0, x)
  doAssert db.surveyPartPage(xFile).isNone, "incoming part was visible"
  doAssert db.rows("SELECT count(*) FROM survey_header WHERE data IN ('Synthetic','Two headers')") ==
    2, "survey headers did not arrive with the file"
  doAssert db.rows("SELECT count(*) FROM survey_file WHERE size=1200 AND modified=45 " &
    "AND quick=42 AND full=-1") == 1, "survey provenance changed"

  db.transaction:
    db.holdSurveyFile(xFile)
  block page:
    let first = db.surveyPartPage(xFile).get
    doAssert first.n == 0 and first.part == x, "the first packed part changed"
    let second = db.surveyPartPage(xFile, first.n).get
    doAssert second.n == 2 and second.part == o, "the next part was skipped or repeated"
    doAssert db.surveyPartPage(xFile, second.n).isNone, "the last part was repeated"
    var c = initBlockCursor(first.part.data)
    doAssert c.readRelations(first.part.records.uint32) == @[relation()],
      "a field of the packed relation changed"

  let incoming = db.beginSurveyFile(draft("incoming.x"))
  let p1 = db.beginSurveyFile(SurveyFileDraft(format: sfP1, name: "test.p1", contents: "S"))
  let point = P1Record(lineName: "LINE-X", pointName: "15", point: 15, easting: 110,
    northing: 222, depthOrElevation: 33, longitude: 4.125, latitude: -68.25)
  let logical = PLogicalFile(records: @[point])
  db.stageSurveyPart(p1, 0, packP1Angles(logical))
  db.stageSurveyPart(p1, 1, packP1(logical))
  db.stageSurveyPart(p1, 2, packRelations([], rdSource))
  db.transaction:
    db.holdSurveyFile(p1)
  block p1Parts:
    let page = db.surveyPartPage(p1).get
    var c = initBlockCursor(page.part.data)
    var angles: seq[P1Angle] = @[]
    c.readP1Angles(page.part.records.uint32, angles)
    doAssert page.part.kind == spP1Angles and angles == @[P1Angle(lon: 4.125, lat: -68.25)]
    let next = db.surveyPartPage(p1, page.n).get
    c = initBlockCursor(next.part.data)
    let stored = c.readP1Block()
    doAssert next.part.kind == spP1 and next.part.records == 1 and
      stored.records[0].lineName == point.lineName and stored.records[0].point == point.point and
      stored.records[0].easting == point.easting and stored.records[0].northing ==
          point.northing and
      stored.records[0].depthOrElevation == point.depthOrElevation
    let empty = db.surveyPartPage(p1, next.n).get
    doAssert empty.part.records == 0 and empty.part.data == ""

  block staging:
    let limit = newSeq[SpsRelation](PartRecords)
    let full = packRelations(limit, rdSource)
    db.stageSurveyPart(incoming, 1, full)
    expectError(proc () = db.stageSurveyPart(incoming, 2, SurveyPart(records: PartRecords + 1)),
      "the limit is " & $PartRecords)
    expectError(proc () = db.stageSurveyPart(xFile, 1, x), "no longer incoming")
    expectError(proc () = db.stageSurveyPart(-1, 0, x), "no longer incoming")
    expectError(proc () = db.holdSurveyFile(xFile), "no longer incoming")
    expectError(proc () = db.holdSurveyFile(-1), "no longer incoming")

  block damage:
    var cut = initBlockCursor(x.data[0 ..< 4])
    var why = ""
    try:
      discard cut.readRelations(1)
    except DamagedPartError as e:
      why = e.msg
    doAssert why == "survey part is damaged", "a cut payload was not refused as a part: " & why
    let rewrite = db.prepare("UPDATE survey_part SET data=? WHERE file=? AND n=0")
    var damaged = x.data
    damaged[0] = 'O'
    rewrite.bindBlob(1, damaged.toOpenArrayByte(0, damaged.high))
    rewrite.bindInt(2, xFile)
    discard rewrite.step()
    expectError(proc () = discard db.surveyPartPage(xFile),
      "first.x, part 0: survey part hash does not match")
    rewrite.reset()
    rewrite.bindBlob(1, x.data.toOpenArrayByte(0, x.data.high))
    discard rewrite.step()
    for change in ["kind='o'", "records=0"]:
      db.exec "UPDATE survey_part SET " & change & " WHERE file=" & $xFile & " AND n=0"
      expectError(proc () = discard db.surveyPartPage(xFile),
        "first.x, part 0: survey part hash does not match")
      db.exec "UPDATE survey_part SET kind='x',records=1 WHERE file=" & $xFile & " AND n=0"
    doAssert db.surveyPartPage(xFile).get.part == x, "the restored part was refused"
    db.exec "UPDATE survey_part SET records=-1 WHERE n=0 AND kind='x'"
    expectError(proc () = discard db.surveyPartPage(xFile),
      "first.x, part 0: invalid survey record count")
    db.exec "UPDATE survey_part SET kind='unknown',records=1 WHERE n=0 AND kind='x'"
    expectError(proc () = discard db.surveyPartPage(xFile),
      "first.x, part 0: unknown survey part kind")
    db.exec "UPDATE survey_part SET kind='x' WHERE n=0 AND kind='unknown'"

  block clear:
    db.clearSurveyParts(spX)
    let rest = db.surveyPartPage(xFile)
    doAssert rest.isSome and rest.get.part == o, "clear by kind removed another kind"
    doAssert db.rows("SELECT count(*) FROM survey_part WHERE kind='x'") == 1,
      "clear by kind removed an incoming part or kept a held part"
    db.clearSurveyParts(xFile)
    doAssert db.surveyPartPage(xFile).isNone, "clear by file kept a part"
    doAssert db.surveyPartPage(p1).isSome, "clear by file removed a different file"

  block sweep:
    db.sweepSurveyParts()
    doAssert db.rows("SELECT count(*) FROM survey_file WHERE state=0") == 0,
      "sweep left an incoming file"
    doAssert db.surveyPartPage(p1).isSome, "sweep removed a held file"
    doAssert db.rows("SELECT count(*) FROM survey_part") == 2, "sweep left an incoming part"
    doAssert db.rows("SELECT count(*) FROM survey_header") == 2, "sweep left an incoming header"

  block dropOne:
    let file = db.beginSurveyFile(draft("drop.x"))
    for n in 0..2: db.stageSurveyPart(file, n, x)
    db.holdSurveyFile(file)
    doAssert db.dropSurveyPart(file), "a drop by file found no part"
    let rest = db.surveyPartPage(file)
    doAssert rest.isSome and rest.get.n == 1, "a drop by file removed other than its first part"
    doAssert db.dropSurveyPart(spX) and
      db.rows("SELECT count(*) FROM survey_part WHERE file=" & $file) == 1,
      "a drop by kind removed other than one part"
    doAssert db.dropSurveyPart(file) and not db.dropSurveyPart(file) and
      not db.dropSurveyPart(spX), "a drop found a part that is not there"
    doAssert db.rows("SELECT count(*) FROM survey_part") == 2, "a drop removed another file's part"


const AskMs = 10_000

proc snapshot(db: Database; sql: string): seq[seq[string]] =
  let st = db.prepare(sql)
  while st.step():
    var row: seq[string] = @[]
    for i in 0..<st.columnCount:
      row.add st.columnText(i)
    result.add row

proc surveySnapshot(db: Database): array[5, seq[seq[string]]] =
  result = [
    db.snapshot("SELECT * FROM survey_file ORDER BY id"),
    db.snapshot("SELECT file,n,kind,records,hash,hex(data) FROM survey_part ORDER BY file,n"),
    db.snapshot("SELECT * FROM preplot_receiver ORDER BY line_key,point_key,idx,code"),
    db.snapshot("SELECT * FROM job_receiver ORDER BY id"),
    db.snapshot("SELECT * FROM job_source ORDER BY id")]

proc askOk(th: StoreThread; req: sink Request): Answer =
  result = th.ask(req, AskMs)
  doAssert result.kind == akOk, result.why

proc checkStoreRequests(path: string) =
  for kind in [rqBeginSurveyFile, rqStageSurveyPart, rqSurveyPartPage]:
    doAssert kind.isBulk, $kind & " was queued as interactive"
  let x = packRelations([relation()], rdSource)
  var old, abandoned: int64
  block prepare:
    let db = open(path, RecordsAppId, Migrations)
    old = db.beginSurveyFile(draft("held.x"))
    db.stageSurveyPart(old, 0, x)
    db.stageSurveyPart(old, 1, x)
    db.transaction:
      db.holdSurveyFile(old)
    let damage = db.prepare("""
      UPDATE survey_part SET data=zeroblob(length(data)) WHERE file=? AND n=1
      """)
    damage.bindInt(1, old)
    discard damage.step()
    abandoned = db.beginSurveyFile(draft("abandoned.x"))
    db.stageSurveyPart(abandoned, 0, x)
    db.exec """
      INSERT INTO job_source(time_utc_us,source_line,shot_point,valid,status_text,status_known,
        source_type,source_id) VALUES(1,1,2,1,'',1,'','')
      """
    db.exec """
      CREATE TRIGGER fail_survey_flip BEFORE UPDATE OF state ON survey_file
      WHEN NEW.state=1 AND NEW.name='bad.x'
      BEGIN
        SELECT CASE WHEN (SELECT count(*) FROM preplot_receiver WHERE easting=200) = 0
          THEN RAISE(ABORT,'flip started before point upsert') END;
        SELECT CASE WHEN (SELECT count(*) FROM job_receiver WHERE template_sources=15) = 0
          THEN RAISE(ABORT,'flip started before receiver totals') END;
        SELECT CASE WHEN (SELECT count(*) FROM job_source WHERE template_receivers=16) = 0
          THEN RAISE(ABORT,'flip started before source totals') END;
        SELECT RAISE(ABORT,'test blocked the survey flip');
      END
      """

  let inbox = initInbox()
  pauseHits.store(0)
  pauseRelease.store(0)
  pauseGate = true
  defer: pauseGate = false
  let th = newStoreThread(inbox.poster())
  defer: doAssert th.stop()
  let readonly = th.openStore(path, skProject, dmReadOnly)
  doAssert th.askOk(surveyPartPageRequest(readonly, old)).surveyPart.isSome
  let refused = th.ask(stageSurveyPartRequest(readonly, abandoned, 1, x), AskMs)
  doAssert refused.kind == akUnavailable and "read-only" in refused.why,
    "a staged write was accepted on a read-only store"
  let checkReadonly = open(path, RecordsAppId, Migrations, dmReadOnly)
  doAssert checkReadonly.rows("SELECT count(*) FROM survey_file WHERE state=0") == 1,
    "a read-only open swept incoming files"
  discard th.askOk(closeRequest(readonly))

  let user = th.openStore(path & ".user", skUser)
  let noSurvey = th.ask(beginSurveyFileRequest(user, draft("user.x")), AskMs)
  doAssert noSurvey.kind == akUnavailable and "own database" in noSurvey.why,
    "the user's store took a survey file"
  let missing = th.ask(surveyPartPageRequest(StoreId(-1), old), AskMs)
  doAssert missing.kind == akUnavailable, "a request for a missing store was accepted"
  let project = th.openStore(path, skProject)
  doAssert th.askOk(surveyPartPageRequest(project, old)).surveyPart.get.part == x,
    "open sweep removed a held part"
  let inspect = open(path, RecordsAppId, Migrations, dmReadOnly)
  doAssert inspect.rows("SELECT count(*) FROM survey_file WHERE state=0") == 0,
    "open did not sweep incoming survey files"
  doAssert inspect.rows("SELECT count(*) FROM survey_header") == 2,
    "open did not sweep the incoming headers"
  doAssert inspect.rows("SELECT count(*) FROM survey_part") == 2,
    "open did not sweep the incoming part"
  let damaged = th.ask(surveyPartPageRequest(project, old, 0), AskMs)
  doAssert damaged.kind == akFailed and "held.x, part 1: survey part hash does not match" in
    damaged.why, "the page did not identify the damaged part"

  proc stageFile(name: string): int64 =
    let start = beginSurveyFileRequest(project, draft(name))
    result = th.askOk(start).surveyFile
    let req = stageSurveyPartRequest(project, result, 0, x)
    discard th.askOk(req)
    let page = surveyPartPageRequest(project, result)
    doAssert th.askOk(page).surveyPart.isNone, "the thread published the staged part early"

  proc replace(easting: float64; count: int64; parts = SurveyPartCommit()): Answer =
    let point = PreplotStation(line: 1, point: 2, fileName: "points.r",
      easting: some(easting), northing: some(300.0))
    var preplot = SurveyPreplot(supplied: {ppReceiver})
    preplot.stations[ppReceiver] = @[point]
    let payload = replaceSurveyPayload(
      @[JobReceiverRow(line: 1, point: 2, templateSources: some(count))],
      @[TemplateReceivers(line: 1, point: 2, receivers: count + 1)], true, preplot = some(preplot),
          surveyParts = parts)
    result = th.ask(jobRequest(project, payload), AskMs)

  let first = replace(100, 4)
  doAssert first.kind == akOk, first.why
  let incoming = stageFile("new.x")
  let bad = stageFile("bad.x")
  let before = inspect.surveySnapshot()
  let failure = replace(200, 15, SurveyPartCommit(files: @[incoming, bad], replace: {spX}))
  doAssert failure.kind == akFailed and "test blocked the survey flip" in failure.why, failure.why
  doAssert inspect.surveySnapshot() == before, "a failed flip changed the parts, points or derived rows"
  doAssert th.askOk(surveyPartPageRequest(project, old)).surveyPart.isSome,
    "a failed flip lost the held part"
  doAssert th.askOk(surveyPartPageRequest(project, incoming)).surveyPart.isNone,
    "a failed flip published an incoming part"

  let committed = replace(200, 15, SurveyPartCommit(files: @[incoming], replace: {spX}))
  doAssert committed.kind == akOk, committed.why
  doAssert th.askOk(surveyPartPageRequest(project, old)).surveyPart.isNone,
    "publication kept the old relation set"
  doAssert th.askOk(surveyPartPageRequest(project, incoming)).surveyPart.get.part == x
  doAssert inspect.rows("SELECT count(*) FROM preplot_receiver WHERE easting=200") == 1
  doAssert inspect.rows("SELECT count(*) FROM job_receiver WHERE template_sources=15") == 1
  doAssert inspect.rows("SELECT count(*) FROM job_source WHERE template_receivers=16") == 1
  doAssert th.askOk(surveyPartPageRequest(project, incoming, 0)).surveyPart.isNone
  discard th.askOk(clearSurveyPartsRequest(project, incoming))
  doAssert th.askOk(surveyPartPageRequest(project, incoming)).surveyPart.isNone,
    "clear by file left a part"
  let second = stageFile("second.x")
  doAssert replace(200, 15, SurveyPartCommit(files: @[second])).kind == akOk
  discard th.askOk(clearSurveyPartsRequest(project, spX))
  doAssert th.askOk(surveyPartPageRequest(project, second)).surveyPart.isNone,
    "clear by kind left a held part"
  doAssert inspect.rows("SELECT count(*) FROM survey_part") == 1,
    "clearing held parts removed an incoming part"

  proc closeWhileQueued(store: StoreId; write: sink Request) =
    pauseHits.store(0)
    pauseRelease.store(0)
    discard th.send(bulkWriteRequest(store, @[@[pauseOp(1)]]))
    doAssert waitUntil(pauseHits.load == 1), "the bulk queue did not pause"
    let queued = th.send(write)
    let fence = th.send(fenceRequest(store))
    let closed = th.closeStore(store)
    pauseRelease.store(1)

    let requests = [fence, queued, closed]
    var order = [-1, -1, -1]
    var answers: array[3, Answer]
    var sequence = 0
    proc received(): bool =
      var messages: seq[Msg] = @[]
      inbox.drainInto(messages)
      for msg in messages:
        if msg.kind == mkRecordsDone:
          for i, req in requests:
            if msg.recAnswer.request == req:
              order[i] = sequence
              answers[i] = msg.recAnswer
              inc sequence
      result = -1 notin order
    doAssert waitUntil(received()), "the store did not answer the queued survey requests"
    doAssert order[0] < order[1], "an interactive request waited for queued survey parts"
    doAssert order[1] < order[2], "close overtook a queued survey write"
    for answer in answers:
      doAssert answer.kind == akOk, answer.why

  closeWhileQueued(project, stageSurveyPartRequest(project, bad, 1, x))
  let another = th.openStore(path & ".queued", skProject)
  discard th.askOk(fenceRequest(another))
  closeWhileQueued(another, beginSurveyFileRequest(another, draft("queued.x")))
  let clearing = th.openStore(path & ".clear", skProject)
  let cleared = th.askOk(beginSurveyFileRequest(clearing, draft("cleared.x"))).surveyFile
  for n in 0..1: discard th.askOk(stageSurveyPartRequest(clearing, cleared, n, x))
  closeWhileQueued(clearing, clearSurveyPartsRequest(clearing, cleared))
  doAssert open(path & ".clear", RecordsAppId, Migrations).rows(
    "SELECT count(*) FROM survey_part") == 0, "a clear behind a close left a part"

proc main*() =
  let dir = createTempDir("tsurveyparts-", "")
  defer: removeDir(dir)
  checkPackedParts(dir / RecordsFile)
  checkStoreRequests(dir / "thread.vsdb")

when isMainModule:
  main()
