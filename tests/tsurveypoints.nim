## Held SPS points merge a file's stations, keep the first conflicting record
## within that file, and page in primary-key order.
## Removing numeric normalization, trimming or the default index changed the keys.
## Dropping the transaction or finite-value checks accepted invalid calls.
## Skipping deletion left a stale code. Deleting the current file's rows lost G1.
## Updating on conflict lost the first record, and counting identical repeats
## raised the conflict count. Removing the page bound or strict cursor changed
## the page. Clearing receivers alone left the source. Without dropping a staging
## table left by a merge that raised, the next merge in that transaction failed.
## Removing stale codes of every file, this one's too, lost a.r's own points.

import std/[assertions, options, os, tempfiles]
import viewSEG/core/records/[schema, surveypoints]
import viewSEG/core/store/db

proc point(line, point, easting: float64; n: int; lineName = "1001";
    code = ""; idx = 1): SurveyPoint =
  SurveyPoint(line: some(line), point: some(point), easting: some(easting),
    n: n, lineName: lineName, code: code, idx: idx)

proc addFile(db: Database; name: string): int64 =
  let ins = db.prepare("INSERT INTO survey_file(state,kind,contents,name,path," &
    "imported_at,choices) VALUES(1,'sps','RS',?,?,0,'')")
  ins.bindText(1, name)
  ins.bindText(2, name)
  discard ins.step()
  result = db.lastInsertRowId

proc main*() =
  let dir = createTempDir("tsurveypoints-", "")
  defer: removeDir(dir)
  let db = open(dir / RecordsFile, RecordsAppId, Migrations)

  block keys:
    doAssert surveyPointKey(point(1001, 2001, 1, 1)) ==
      surveyPointKey(point(1001, 2001, 1, 1, lineName = "1001.0")), "numeric keys differ"
    doAssert surveyPointKey(SurveyPoint(lineName: "  North  ", pointName: " East ")).line ==
      "North", "named line was not trimmed"
    doAssert surveyPointKey(SurveyPoint(pointName: " East ")).point ==
      "East", "named point was not trimmed"
    doAssert surveyPointKey(SurveyPoint()).idx == 1, "a blank index was not 1"
    doAssert surveyPointKey(point(-0.0, 2001, 1, 1)) ==
      surveyPointKey(point(0.0, 2001, 1, 1)), "signed zeros have different keys"
    doAssert surveyPointKey(point(1.0, 2001, 1, 1)) !=
      surveyPointKey(point(1.0000000000000002, 2001, 1, 1)), "distinct numbers share a key"

  block transactions:
    doAssertRaises AssertionDefect:
      discard db.mergeSurveyPoints(spReceiver, 1, [])
    doAssertRaises AssertionDefect:
      db.clearSurveyPoints()

  block nonFinite:
    for row in [SurveyPoint(line: some(Inf)), SurveyPoint(point: some(NaN)),
        SurveyPoint(easting: some(NaN)), SurveyPoint(northing: some(Inf)),
        SurveyPoint(elevation: some(-Inf))]:
      doAssertRaises StoreError:
        db.transaction:
          let file = db.addFile("invalid.r")
          discard db.mergeSurveyPoints(spReceiver, file, [row])

  block failedMerge:
    db.transaction:
      let file = db.addFile("retry.r")
      doAssertRaises StoreError:
        discard db.mergeSurveyPoints(spReceiver, file,
          [point(1, 1, 1, 1), SurveyPoint(line: some(Inf))])
      doAssert db.mergeSurveyPoints(spReceiver, file, [point(1, 1, 1, 1)]) == 0,
        "a merge that raised blocked the next one in the same transaction"
      db.clearSurveyPoints()

  var a, b: int64
  db.transaction:
    a = db.addFile("a.r")
    doAssert db.mergeSurveyPoints(spReceiver, a, [point(1001, 2001, 10, 1, code = "G1"),
      point(1001, 2002, 20, 2), point(1001, 2001, 11, 3, code = "G2"),
      point(1001, 2001, 12, 4, idx = 2)]) == 0
    doAssert db.mergeSurveyPoints(spSource, a, [point(1001, 2001, 30, 1)]) == 0
  doAssert db.surveyPointPage(spReceiver, 10).len == 4, "a code or index in a.r was lost"

  var conflicts: int
  db.transaction:
    b = db.addFile("b.r")
    conflicts = db.mergeSurveyPoints(spReceiver, b, [point(1001, 2001, 40, 1, code = "G2"),
      point(1001, 2003, 60, 2, lineName = "1001.0"), point(1001, 2001, 50, 3, code = "G2"),
      point(1001, 2001, 40, 4, code = "G2")])
  let rows = db.surveyPointPage(spReceiver, 10)
  let first = point(1001, 2001, 40, 1, code = "G2")
  doAssert rows.len == 4, "merge lost a station or kept a stale code"
  doAssert rows[0].key == surveyPointKey(first), "a.r's stale G1 was kept"
  doAssert rows[0].point.easting == some(40.0) and rows[0].point.n == 1,
    "the first point in b.r was lost"
  doAssert conflicts == 1, "expected one conflicting repeat and one identical repeat"
  doAssert rows[0].file == b and rows[1].file == a and rows[1].key.idx == 2,
    "the station and its other index have the wrong provenance"
  doAssert rows[2].file == a and rows[2].point.easting == some(20.0),
    "the unnamed station did not stay"
  doAssert rows[3].file == b and rows[3].key.line == rows[0].key.line and
    rows[3].point.lineName == "1001.0", "1001.0 did not join 1001"
  doAssert db.surveyPointPage(spSource, 10).len == 1, "the source kind changed on receiver merge"

  let page = db.surveyPointPage(spReceiver, 2)
  doAssert page == rows[0..1] and
    db.surveyPointPage(spReceiver, 2, some(page[^1].key)) == rows[2..3],
    "page skipped or repeated a record"
  doAssert db.surveyPointPage(spReceiver, 2, some(rows[^1].key)).len == 0
  db.transaction:
    db.clearSurveyPoints()
  doAssert db.surveyPointPage(spReceiver, 1).len == 0, "clear left receivers"
  doAssert db.surveyPointPage(spSource, 1).len == 0, "clear left sources"

when isMainModule:
  main()
