## Replace and delete of the job tables (`core/records/jobqueries`).
##
## A shot log replaced twice holds its rows once, a `valid` of 0 stays 0, another
## log is untouched, and `loaded_receivers` seeded on an existing row is not
## written. A row dropped from the log is gone with its texts. Deleting one key
## leaves the other. Receiver stations replaced twice are stored once, and a
## seeded `loaded_sources` stays. Template totals are set, then cleared to NULL.
## A non-finite source line or point is stored NULL. A non-finite receiver line
## or point is refused, and the rows already there stay.
##
## Seen to fail: with the shot-log upsert's conflict update removed, the second
## replace of the same log raised "UNIQUE constraint failed: job_source.log_key,
## job_source.row_n" instead of leaving 2 rows.
## An unconditional zero before a partial survey fill overwrote a stored receiver count.
## Skipping a partial fill with no O rows left the previous survey's counts behind.
## Keeping counts during a revised O fill left 6 on a receiver it no longer called.

import std/[options, os]
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema]

proc tempFolder(): string =
  result = getTempDir() / ("tjobrows-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc textAt(d: Database; sql: string): string =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnText(0)

proc isNull(d: Database; sql: string): bool =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnIsNull(0)

proc floatAt(d: Database; sql: string): float64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnFloat(0)

proc row(n: int64; valid: range[0..1]; line, point: float64; text: string): JobSourceRow =
  JobSourceRow(rowN: n, valid: valid, statusKnown: 1, statusText: $valid,
    sourceLine: some(line), shotPoint: some(point), pointIndex: some(n),
    timeUtcUs: some(1_700_000_000_000_000'i64 + n), sequence: some(n + 10),
    fileNumber: some(100 + n), sailLine: some(line + 1), sourceDepth: some(6.0),
    waterDepth: some(12.5), x: some(line * 10), y: some(point * 10), z: some(1.5),
    uphole: some(0.25), sourceType: "airgun", sourceId: "s" & $n,
    texts: @[JobSourceText(name: "Column 1", value: text),
      JobSourceText(name: "Extra", value: "e" & $n)])

proc main*() =
  let dir = tempFolder()
  try:
    let d = open(dir / "j.vsdb", RecordsAppId, Migrations)
    d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
      "VALUES(1, 2, 3, 4, 0)"
    let content = d.scalar("SELECT id FROM content")

    block shotLog:
      d.replaceShotLog("log-a", [row(1, 1, 10.0, 20.0, "first"),
        row(2, 0, 11.0, 21.0, "voided")])
      d.replaceShotLog("log-b", [row(1, 1, 30.0, 40.0, "other")])
      doAssert d.scalar("SELECT count(*) FROM job_source") == 3
      doAssert d.scalar("SELECT valid FROM job_source WHERE log_key = 'log-a' " &
        "AND row_n = 2") == 0, "valid 0 was not stored"
      let kept = d.scalar("SELECT id FROM job_source WHERE log_key = 'log-a' AND row_n = 1")
      let other = d.scalar("SELECT id FROM job_source WHERE log_key = 'log-b' AND row_n = 1")
      d.exec "UPDATE job_source SET loaded_receivers = 42, fault_spiky = 7, " &
        "error_template = 0.5, template_receivers = 11, content_id = " & $content &
        " WHERE id = " & $kept
      d.exec "UPDATE job_source SET loaded_receivers = 8 WHERE id = " & $other
      d.replaceShotLog("log-a", [
        row(1, 0, 10.5, 20.5, "kept"),
        row(3, 1, 12.0, 22.0, "new")])
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-a'") == 2,
        "a second replace doubled the log"
      doAssert d.scalar("SELECT count(*) FROM job_source") == 3, "the other log was touched"
      doAssert d.scalar("SELECT id FROM job_source WHERE log_key = 'log-a' AND row_n = 1") ==
        kept, "a remaining row got a new id"
      doAssert d.scalar("SELECT valid FROM job_source WHERE id = " & $kept) == 0
      doAssert d.textAt("SELECT status_text FROM job_source WHERE id = " & $kept) == "0"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE id = " & $kept) == 42,
        "loaded_receivers was written"
      doAssert d.scalar("SELECT fault_spiky FROM job_source WHERE id = " & $kept) == 7
      doAssert d.floatAt("SELECT error_template FROM job_source WHERE id = " & $kept) == 0.5
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE id = " & $kept) == 11,
        "template_receivers was written by a log replace"
      doAssert d.scalar("SELECT content_id FROM job_source WHERE id = " & $kept) == content
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE id = " & $kept) == 10.5
      doAssert d.scalar("SELECT sequence FROM job_source WHERE id = " & $kept) == 11
      doAssert d.textAt("SELECT source_id FROM job_source WHERE id = " & $kept) == "s1"
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-a' " &
        "AND row_n = 2") == 0, "a dropped row stayed"
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $kept) == 2
      doAssert d.textAt("SELECT value FROM job_source_text WHERE source_id = " & $kept &
        " AND n = 0") == "kept"
      doAssert d.scalar("SELECT count(*) FROM job_source_text t JOIN job_source s " &
        "ON s.id = t.source_id WHERE s.log_key = 'log-a' AND s.row_n = 2") == 0,
        "a dropped row's texts stayed"
      let fresh = d.scalar("SELECT id FROM job_source WHERE log_key = 'log-a' AND row_n = 3")
      doAssert d.isNull("SELECT loaded_receivers FROM job_source WHERE id = " & $fresh)
      doAssert d.isNull("SELECT fault_spiky FROM job_source WHERE id = " & $fresh)
      doAssert d.isNull("SELECT content_id FROM job_source WHERE id = " & $fresh)
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE id = " & $fresh)
      doAssert d.scalar("SELECT id FROM job_source WHERE log_key = 'log-b'") == other
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE id = " & $other) == 8
      doAssert d.textAt("SELECT value FROM job_source_text WHERE source_id = " & $other &
        " AND n = 0") == "other"
      var shorter = row(1, 0, 10.5, 20.5, "kept")
      shorter.texts = @[JobSourceText(name: "Column 1", value: "kept")]
      d.replaceShotLog("log-a", [shorter, row(3, 1, 12.0, 22.0, "new")])
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $kept) == 1, "a dropped text column stayed"

    block nonFiniteSource:
      d.replaceShotLog("log-nan", [JobSourceRow(rowN: 1, valid: 1, statusKnown: 0,
        sourceLine: some(NaN), shotPoint: some(Inf), x: some(NaN),
        sourceType: "", sourceId: "")])
      doAssert d.isNull("SELECT source_line FROM job_source WHERE log_key = 'log-nan'"),
        "NaN line was stored"
      doAssert d.isNull("SELECT shot_point FROM job_source WHERE log_key = 'log-nan'"),
        "non-finite point was stored"
      doAssert d.isNull("SELECT x FROM job_source WHERE log_key = 'log-nan'")
      d.replaceShotLog("log-nan", [JobSourceRow(rowN: 1, valid: 1, statusKnown: 0,
        sourceLine: none(float64), shotPoint: some(3.0))])
      doAssert d.isNull("SELECT source_line FROM job_source WHERE log_key = 'log-nan'")
      doAssert d.floatAt("SELECT shot_point FROM job_source WHERE log_key = 'log-nan'") == 3.0

    block duplicateRow:
      let before = d.scalar("SELECT count(*) FROM job_source")
      doAssertRaises StoreError:
        d.replaceShotLog("log-a", [row(1, 1, 1.0, 1.0, "a"), row(1, 0, 2.0, 2.0, "b")])
      doAssert d.scalar("SELECT count(*) FROM job_source") == before,
        "a refused replace changed the table"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE log_key = 'log-a' " &
        "AND row_n = 1") == 42

    block deleteKey:
      d.deleteShotLog("log-a")
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-a'") == 0
      doAssert d.scalar("SELECT count(*) FROM job_source_text t JOIN job_source s " &
        "ON s.id = t.source_id WHERE s.log_key = 'log-a'") == 0
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-b'") == 1,
        "deleting one key removed the other"
      doAssert d.textAt("SELECT value FROM job_source_text t JOIN job_source s " &
        "ON s.id = t.source_id WHERE s.log_key = 'log-b' AND t.n = 0") == "other"
      d.deleteShotLog("log-missing")
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-b'") == 1
      d.replaceShotLog("log-b", [])
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-b'") == 0
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE log_key = 'log-nan'") == 1

    block receivers:
      d.replaceReceivers([
        JobReceiverRow(line: 1.0, point: 2.0, templateSources: some(4'i64)),
        JobReceiverRow(line: 5.0, point: 6.0, templateSources: some(0'i64))])
      d.replaceReceivers([
        JobReceiverRow(line: 1.0, point: 2.0, templateSources: some(4'i64)),
        JobReceiverRow(line: 5.0, point: 6.0, templateSources: some(0'i64))])
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 2,
        "a second receiver replace doubled the stations"
      let station = d.scalar("SELECT id FROM job_receiver WHERE line = 1.0 AND point = 2.0")
      d.exec "UPDATE job_receiver SET loaded_sources = 9, fault_all_zero = 2, " &
        "comp_vertical = 1, content_id = " & $content & " WHERE id = " & $station
      d.replaceReceivers([
        JobReceiverRow(line: 1.0, point: 2.0, templateSources: some(5'i64)),
        JobReceiverRow(line: 7.0, point: 8.0, templateSources: none(int64)),
        JobReceiverRow(line: 7.0, point: 8.0, templateSources: some(3'i64))])
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 2
      doAssert d.scalar("SELECT id FROM job_receiver WHERE line = 1.0 AND point = 2.0") ==
        station, "a remaining station got a new id"
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE id = " & $station) == 9,
        "loaded_sources was written"
      doAssert d.scalar("SELECT fault_all_zero FROM job_receiver WHERE id = " & $station) == 2
      doAssert d.scalar("SELECT comp_vertical FROM job_receiver WHERE id = " & $station) == 1
      doAssert d.scalar("SELECT content_id FROM job_receiver WHERE id = " & $station) == content
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE id = " & $station) == 5
      doAssert d.scalar("SELECT count(*) FROM job_receiver WHERE line = 5.0") == 0,
        "a dropped station stayed"
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE line = 7.0") == 3,
        "a repeated station did not keep the last total"
      doAssert d.isNull("SELECT loaded_sources FROM job_receiver WHERE line = 7.0")
      let n = d.scalar("SELECT count(*) FROM job_receiver")
      doAssertRaises StoreError:
        d.replaceReceivers([JobReceiverRow(line: NaN, point: 2.0)])
      doAssertRaises StoreError:
        d.replaceReceivers([JobReceiverRow(line: 1.0, point: Inf)])
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == n,
        "a refused receiver replace changed the table"
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE id = " & $station) == 9

    block totals:
      d.replaceShotLog("log-b", [row(1, 1, 10.5, 20.5, "back"),
        row(2, 1, 1.0, 2.0, "src")])
      d.replaceShotLog("log-c", [JobSourceRow(rowN: 1, valid: 0, statusKnown: 1,
        statusText: "0")])
      d.setTemplateReceivers([
        TemplateReceivers(line: 10.5, point: 20.5, receivers: 15),
        TemplateReceivers(line: 10.5, point: 20.5, receivers: 16)], true)
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 16
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 2") == 0, "a station absent from the template was not 0"
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-c'") == 0,
        "a source with no line was not 0"
      d.setTemplateReceivers([TemplateReceivers(line: NaN, point: 1.0, receivers: 1)], false)
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1"), "no template left a total"
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE log_key = 'log-c'")
      doAssertRaises StoreError:
        d.setTemplateReceivers([TemplateReceivers(line: NaN, point: 1.0, receivers: 4)], true)
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1"), "a refused template write stored a total"
      d.setTemplateReceivers([TemplateReceivers(line: 10.5, point: 20.5, receivers: 9)], true)
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 9
      d.setTemplateReceivers([], true)
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 0, "a loaded empty template was not 0"

    block replaceSurvey:
      let station = d.scalar("SELECT id FROM job_receiver WHERE line = 1.0 AND point = 2.0")
      d.exec "UPDATE job_receiver SET loaded_sources = 9 WHERE id = " & $station
      d.exec "UPDATE job_source SET loaded_receivers = 4, template_receivers = 1 " &
        "WHERE log_key = 'log-b' AND row_n = 1"
      d.replaceSurvey([
        JobReceiverRow(line: 1.0, point: 2.0, templateSources: some(6'i64)),
        JobReceiverRow(line: 3.0, point: 4.0, templateSources: none(int64))],
        [TemplateReceivers(line: 10.5, point: 20.5, receivers: 96)], true)
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 2,
        "a survey replace did not store both stations"
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE line = 1.0") == 6
      doAssert d.scalar("SELECT loaded_sources FROM job_receiver WHERE id = " & $station) == 9,
        "a survey replace wrote loaded_sources"
      doAssert d.isNull("SELECT template_sources FROM job_receiver WHERE line = 3.0"),
        "no O record was stored as a count"
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 96, "a survey replace did not set the template total"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 4, "a survey replace wrote loaded_receivers"
      let receivers = d.scalar("SELECT count(*) FROM job_receiver")
      doAssertRaises StoreError:
        d.replaceSurvey([JobReceiverRow(line: NaN, point: 1.0)],
          [TemplateReceivers(line: 10.5, point: 20.5, receivers: 1)], true)
      doAssertRaises StoreError:
        d.replaceSurvey([JobReceiverRow(line: 1.0, point: 2.0,
          templateSources: some(1'i64))],
          [TemplateReceivers(line: Inf, point: 1.0, receivers: 1)], true)
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == receivers,
        "a refused survey replace wrote a receiver"
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1") == 96, "a refused survey replace wrote a template total"
      d.replaceSurvey([JobReceiverRow(line: 8.0, point: 9.0, templateSources: some(0'i64))],
        [], false)
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 1
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1"), "no X record left a template total"

    block partialReceiverCounts:
      let sOnly = some(SurveyPreplot(supplied: {ppSource}))
      d.replaceReceivers([
        JobReceiverRow(line: 1, point: 2, templateSources: some(6'i64)),
        JobReceiverRow(line: 3, point: 4, templateSources: some(8'i64)),
        JobReceiverRow(line: 5, point: 6, templateSources: some(9'i64))])
      d.replaceSurvey([
        JobReceiverRow(line: 1, point: 2),
        JobReceiverRow(line: 3, point: 4, templateSources: some(7'i64))],
        [], false, keep = true, preplot = sOnly)
      let kept = d.scalar("SELECT template_sources FROM job_receiver WHERE line = 1")
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE line = 3") == 7
      let unmentioned = d.scalar("SELECT template_sources FROM job_receiver WHERE line = 5")
      d.replaceSurvey([], [], false, preplot = sOnly)
      let cleared = d.scalar("SELECT count(*) FROM job_receiver WHERE template_sources IS NULL")
      doAssert kept == 6 and unmentioned == 9 and cleared == 3,
        "receiver counts: kept " & $kept & ", unmentioned " & $unmentioned &
        ", cleared " & $cleared

    block revisedReceiverTemplate:
      d.replaceReceivers([
        JobReceiverRow(line: 1, point: 2, templateSources: some(6'i64)),
        JobReceiverRow(line: 3, point: 4, templateSources: some(8'i64))])
      d.replaceSurvey([JobReceiverRow(line: 3, point: 4, templateSources: some(2'i64))],
        [], true, keep = true, preplot = some(SurveyPreplot()), hasReceiverTemplate = true)
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE line = 1") == 0,
        "the revised receiver template omitted this receiver"
      doAssert d.scalar("SELECT template_sources FROM job_receiver WHERE line = 3") == 2

    block clearSurvey:
      d.setTemplateReceivers([TemplateReceivers(line: 10.5, point: 20.5, receivers: 9)], true)
      let sources = d.scalar("SELECT count(*) FROM job_source")
      d.clearSurveyRows()
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 0, "receiver rows stayed"
      doAssert d.isNull("SELECT template_receivers FROM job_source WHERE log_key = 'log-b' " &
        "AND row_n = 1"), "clear survey left a template total"
      doAssert d.scalar("SELECT count(*) FROM job_source") == sources,
        "clear survey removed shot-log rows"
      doAssert d.scalar("SELECT valid FROM job_source WHERE log_key = 'log-c'") == 0
      doAssert d.textAt("SELECT value FROM job_source_text t JOIN job_source s " &
        "ON s.id = t.source_id WHERE s.log_key = 'log-b' AND s.row_n = 1 AND t.n = 0") ==
        "back"

    block others:
      doAssert d.scalar("SELECT count(*) FROM content") == 1, "a content row was deleted"
      doAssert d.scalar("SELECT count(*) FROM edits") == 0
      doAssert d.scalar("SELECT count(*) FROM sighting") == 0
      doAssert d.scalar("SELECT int FROM meta WHERE key = 'changeSeq'") == 0,
        "a job write bumped changeSeq"
      d.clearSurveyRows()
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 0

    echo "tjobrows: ok"
  finally:
    removeDir(dir)

when isMainModule:
  main()
