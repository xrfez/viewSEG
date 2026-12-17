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
## A held file's page in key order put a.r's record 4 before its record 2.
## The conflict example printed Nim's text of the positions ("some(40.0)", "none(float64)")
## and the station's keys, not the line and point as read.

## Importing through the survey command used to strip point codes in survey.bin,
## omit header-only files, hide held sources, and leave X provenance behind.
## Allowing a second X file accepts the import and leaves its file rows.
## Two .x names were refused before the worker ran, so its report never arrived.
## A generic .sps name makes the worker detect the second set of X records.
import std/[assertions, options, os, sequtils, strutils, tempfiles]
import parseSEG
import viewSEG/core/state {.all.}
from utils/fixtures import withFixtures, surveySps, Fixtures
from utils/records import readDb, recordsReady
from utils/waiting import settle
import viewSEG/core/records/[schema, surveypoints]
import viewSEG/core/store/db

proc point(line, point, easting: float64; n: int; lineName = "1001";
    code = ""; idx = 1; pointName = ""): SurveyPoint =
  SurveyPoint(line: some(line), point: some(point), easting: some(easting),
    n: n, lineName: lineName, pointName: pointName, code: code, idx: idx)

proc addFile(db: Database; name: string): int64 =
  let ins = db.prepare("INSERT INTO survey_file(state,kind,contents,name,path," &
    "imported_at,choices) VALUES(1,'sps','RS',?,?,0,'')")
  ins.bindText(1, name)
  ins.bindText(2, name)
  discard ins.step()
  result = db.lastInsertRowId

proc testImport() =
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "project"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    proc importFiles(paths: varargs[string]) =
      var files: seq[JoinFile] = @[]
      for path in paths: files.add JoinFile(path: path, kind: jkSps)
      let serial = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFiles: files)
      doAssert st.settle(st.joinReport.serial > serial and not st.importing and
        st.jobs.active.len == 0)
      doAssert st.joinReport.outcome != joFailed, st.joinReport.words.join(" ")
    proc count(sql: string): int64 =
      var found: int64
      readDb(st.recordsFile, proc (db: Database) =
        let q = db.prepare(sql)
        doAssert q.step()
        found = q.columnInt(0))
      result = found
    let headers = @[SpsHeader(code: "00", data: "SPS 2.1;")]
    let a = fx.dir / "a.r"
    let b = fx.dir / "header.r"
    let s = fx.dir / "a.s"
    let more = fx.dir / "b.s"
    let survey = fx.surveySps()
    var first = initSpsPoint()
    (first.kind, first.line, first.point, first.index) = (pkReceiver, 1001.0, 101.0, 1)
    (first.easting, first.northing, first.code) = (500_000.0, 2_000_000.0, "G1")
    var second = first
    second.code = "G2"
    second.easting += 25
    doAssert writeSps(SpsFile(headers: headers, points: @[first, second]), a).len == 0
    doAssert writeSps(SpsFile(headers: headers), b).len == 0
    var failures: seq[string] = @[]
    template check(condition: untyped; message: string) =
      if not (condition): failures.add message
    let logStart = st.log.len
    importFiles(a)
    check(count("SELECT count(*) FROM preplot_receiver WHERE code IN ('G1','G2')") == 2,
      "the two receiver codes did not reach the held table")
    check(st.log.since(logStart).toSeq.allIt("conflicting positions" notin it.text),
      "different point codes were reported as conflicting positions")
    importFiles(b)
    check(count("SELECT count(*) FROM survey_file WHERE state=1 AND name='header.r'") == 1,
      "the header-only receiver file has no held row")
    var source = first
    source.kind = pkSource
    doAssert writeSps(SpsFile(headers: headers, points: @[source]), s).len == 0
    source.point += 1
    doAssert writeSps(SpsFile(headers: headers, points: @[source]), more).len == 0
    importFiles(s)
    removeFile(s)
    importFiles(more)
    check(count("SELECT count(*) FROM preplot_source") == 2 and
      st.projectSurvey()[].sourceCount == 2, "the map and held sources disagree")
    importFiles(survey.x)
    var duplicate = first
    duplicate.easting += 1
    let conflict = fx.dir / "conflict.r"
    doAssert writeSps(SpsFile(headers: headers, points: @[first, duplicate]), conflict).len == 0
    let beforeConflict = st.log.len
    importFiles(conflict)
    check(count("SELECT count(*) FROM preplot_receiver WHERE code='G1' AND easting=500000") == 1,
      "a conflicting repeat replaced the first record")
    check(st.log.since(beforeConflict).toSeq.countIt(it.severity == sevWarning and
      "easting" in it.text and "northing" in it.text and "elevation" in it.text) == 1,
      "the merge did not report one warning naming the position fields")
    # Put both codes back before checking the reopened map.
    importFiles(a)
    let replacement = fx.dir / "replacement.sps"
    writeFile(replacement, readFile(survey.x))
    let serial = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFiles: @[
      JoinFile(path: survey.x, kind: jkSps), JoinFile(path: replacement, kind: jkSps)])
    doAssert st.settle(st.joinReport.serial > serial and not st.importing and st.jobs.active.len == 0)
    check(st.joinReport.outcome == joFailed and "Name one relation file" in
      st.joinReport.words.join(" "), "a second X file was accepted")
    check(count("SELECT count(*) FROM survey_file WHERE state=0 OR name='replacement.sps'") == 0,
      "the refused import left staged or held files")
    proc rejectFlip(enable: bool) =
      var db = open(st.recordsFile, RecordsAppId, Migrations)
      defer: db.close()
      if enable:
        db.exec "CREATE TRIGGER refuse_held BEFORE UPDATE OF state ON survey_file " &
          "WHEN NEW.state=1 AND NEW.name='replacement.sps' " &
          "BEGIN SELECT raise(ABORT,'refused survey flip'); END"
      else:
        db.exec "DROP TRIGGER refuse_held"
    rejectFlip(true)
    let beforeFlip = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: replacement, kind: jkSps)])
    doAssert st.settle(st.joinReport.serial > beforeFlip and st.jobs.active.len == 0)
    check(st.joinReport.outcome == joFailed and "refused survey flip" in
      st.joinReport.words.join(" "), "a refused flip did not fail the import")
    check(count("SELECT count(*) FROM survey_file WHERE state=0 OR name='replacement.sps'") == 0 and
      count("SELECT count(*) FROM survey_file WHERE state=1 AND name='survey.x'") == 1,
      "a refused flip changed held provenance or left staging behind")
    rejectFlip(false)
    importFiles(replacement)
    check(count("SELECT count(*) FROM survey_file WHERE state=1 AND name='survey.x'") == 0 and
      count("SELECT count(*) FROM survey_file WHERE state=1 AND name='replacement.sps'") == 1,
      "the held relation file was not replaced whole")
    discard st.shutdown()
    st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: project)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    doAssert st.projectSurvey() != nil, st.project.surveyNote
    for code in ["G1", "G2"]:
      check(st.survey.layers.anyIt(code in it.pointCodes),
        "receiver code " & code & " is missing from the reopened map")
    check(st.projectSurvey()[].sourceCount == 2, "reopen lost the held sources")
    discard st.shutdown()
    doAssert failures.len == 0, failures.join("\n")

proc main*() =
  testImport()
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

  var merged = SurveyPointMerge()
  db.transaction:
    b = db.addFile("b.r")
    db.mergeSurveyPoints(spReceiver, b, [point(1001, 2001, 40, 1, code = "G2"),
      point(1001, 2003, 60, 2, lineName = "1001.0"),
      point(1001, 2001, 50.25, 3, code = "G2", lineName = "1001.00", pointName = "2001.0"),
      point(1001, 2001, 40, 4, code = "G2")], merged)
  let conflicts = merged.conflicts
  doAssert merged.example == "station 1001.00/2001.0 has conflicting positions in station " &
    "rows 1 and 3, kept (easting: 40, northing: , elevation: ), skipped (easting: 50.25, " &
    "northing: , elevation: )", merged.example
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
  # a.r keeps 1001/2002 (its record 2) and 1001/2001 index 2 (its record 4): its page is in
  # its own order, not the key order (record 4 first), and a page starts after the record named
  doAssert db.filePointPage(spReceiver, a, 10).mapIt(it.point.n) == @[2, 4],
    "a held file's page is not in the file's order"
  doAssert db.filePointPage(spReceiver, a, 10, after = 2).mapIt(it.point.n) == @[4]
  doAssert db.filePointPage(spReceiver, b, 1).mapIt(it.point.n) == @[1]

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
