## Packed X, O and P1 records retain their data and order. Incoming files
## become visible only after publication. The bounds, hash, paging and cleanup
## checks were removed individually and the corresponding assertions failed.
import std/[assertions, options, os, strutils, tempfiles]
import parseSEG
import viewSEG/core/records/[schema, surveyparts]
import viewSEG/core/store/db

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

proc main*() =
  let dir = createTempDir("tsurveyparts-", "")
  defer: removeDir(dir)
  let db = open(dir / RecordsFile, RecordsAppId, Migrations)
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

when isMainModule:
  main()
