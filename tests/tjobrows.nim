## Writes to the job tables (`core/records/jobqueries`).
##
## A shot-log file merges into the shot table by time. A time already stored keeps
## its id, its 17 loaded receivers and its other results, whatever row it is on in
## the file; the supplied fields and cells are written, a supplied blank clears a
## cell, and a column the file omits keeps its value (also with the columns
## reordered). A new time is inserted with its results NULL. Keep leaves a time the
## file lacks; Remove deletes it with its cells. The counts are exact. The plan
## writes nothing. An answer for another input, or for a table that lacks other
## times since, commits nothing and gives the new question; one whose revision moved
## while the missing times stayed the same commits. The first of two rows with one
## time is kept and the other reported; a row without a time is skipped and counted.
## A malformed input is refused. Clear empties the shot table and its catalogue.
## Receiver stations replaced twice are stored once, and a seeded `loaded_sources`
## stays. Template totals are set, then cleared to NULL. A non-finite source line or
## point is stored NULL. A non-finite receiver line or point is refused, and the rows
## already there stay.
##
## Seen to fail: with every field written on a stored time (the upsert's SET list
## taken from all fields, not the supplied ones), `omittedKept` read the omitted
## sequence back NULL ("an omitted field was written"). With the answer's input
## digest not compared, `otherInput` committed ("an answer for another input
## committed"). With the missing times not read again when the revision moved,
## `staleMissing` committed and removed a time the question never named. With
## the remove left out, `remove` still held 4 shots instead of 2.
## An unconditional zero before a partial survey fill overwrote a stored receiver count.
## Skipping a partial fill with no O rows left the previous survey's counts behind.
## Keeping counts during a revised O fill left 6 on a receiver it no longer called.

import std/[options, os, strutils]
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

const
  B1 = 2_001_000_000'i64
  B2 = 2_002_000_000'i64
  C1 = 3_001_000_000'i64
  T10 = 1_700_000_000_000_010'i64
  T20 = 1_700_000_000_000_020'i64
  T30 = 1_700_000_000_000_030'i64

proc shot(t: int64; valid: range[0..1]; line, point: float64; cells: seq[string];
    inputRow = 0): ShotRow =
  ShotRow(inputRow: inputRow, timeUtcUs: some(t), valid: valid, statusText: $valid,
    sourceLine: some(line), shotPoint: some(point), pointIndex: some(1'i64),
    sequence: some(t mod 1000), fileNumber: some(100'i64), sailLine: some(line + 1),
    sourceDepth: some(6.0), waterDepth: some(12.5), x: some(line * 10),
    y: some(point * 10), z: some(1.5), uphole: some(0.25), sourceType: "airgun",
    sourceId: "s" & $(t mod 1000), cells: cells)

const AllFields = {ShotField.low .. ShotField.high}

proc input(fields: set[ShotField]; columns: seq[string]; rows: seq[ShotRow]): ShotInput =
  result = ShotInput(fields: fields, rows: rows)
  for c in columns:
    result.columns.add(if c.startsWith("role:"): ShotColumn(role: c[5 .. ^1])
      else: ShotColumn(name: c))

proc merge(d: Database; inp: ShotInput; remove = false): ShotMerge =
  result = d.mergeShotLog(inp, answerShotPlan(d.planShotMerge(inp), remove))
  doAssert result.committed, "a fresh answer did not commit"

proc cellOf(d: Database; t: int64; column: string): string =
  ## The cell of time `t` in the user defined `column`, or "<none>".
  let st = d.prepare("SELECT value FROM job_source_text x JOIN job_source s ON " &
    "s.id = x.source_id JOIN shot_column c ON c.id = x.column_id " &
    "WHERE s.time_utc_us = ?1 AND c.name = ?2")
  st.bindInt(1, t)
  st.bindText(2, column)
  result = if st.step(): st.columnText(0) else: "<none>"

proc templateOf(d: Database; t: int64): int64 =
  ## `template_receivers` of time `t`, or -1 when it is NULL.
  if d.isNull("SELECT template_receivers FROM job_source WHERE time_utc_us = " & $t): -1
  else: d.scalar("SELECT template_receivers FROM job_source WHERE time_utc_us = " & $t)

proc idOf(d: Database; t: int64): int64 =
  d.scalar("SELECT id FROM job_source WHERE time_utc_us = " & $t)

proc main*() =
  let dir = tempFolder()
  try:
    let d = open(dir / "j.vsdb", RecordsAppId, Migrations)
    d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
      "VALUES(1, 2, 3, 4, 0)"
    let content = d.scalar("SELECT id FROM content")

    block keep:
      let first = d.merge(input(AllFields, @["Note", "Crew"], @[
        shot(T10, 1, 10.0, 20.0, @["n10", "c10"], 1),
        shot(T20, 0, 11.0, 21.0, @["n20", "c20"], 2)]))
      doAssert first.added == 2 and first.total == 2 and first.removed == 0, $first
      let kept = d.idOf(T20)
      d.exec "UPDATE job_source SET loaded_receivers = 17, fault_spiky = 7, " &
        "error_loaded = 0.5, template_receivers = 11, owned = 1, content_id = " & $content &
        " WHERE id = " & $kept
      # rows reordered, the columns too; Crew omitted, Note blank on 20, a new time 30
      let inp = input(AllFields - {sfSequence}, @["Extra", "Note"], @[
        shot(T30, 1, 12.0, 22.0, @["e30", "n30"], 1),
        shot(T20, 1, 11.5, 21.5, @["e20", ""], 2)])
      let plan = d.planShotMerge(inp)
      doAssert plan.added == 1 and plan.stored == 2 and plan.missing == @[T10], $plan
      doAssert d.scalar("SELECT count(*) FROM job_source") == 2, "the plan wrote"
      let done = d.mergeShotLog(inp, answerShotPlan(plan, remove = false))
      doAssert done.committed
      doAssert done.added == 1 and done.total == 3 and done.removed == 0, $done
      doAssert d.idOf(T20) == kept, "a stored time got a new id"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE id = " & $kept) == 17,
        "the merge wrote loaded_receivers"
      doAssert d.scalar("SELECT fault_spiky FROM job_source WHERE id = " & $kept) == 7
      doAssert d.floatAt("SELECT error_loaded FROM job_source WHERE id = " & $kept) == 0.5
      doAssert d.scalar("SELECT template_receivers FROM job_source WHERE id = " & $kept) == 11
      doAssert d.scalar("SELECT owned FROM job_source WHERE id = " & $kept) == 1
      doAssert d.scalar("SELECT content_id FROM job_source WHERE id = " & $kept) == content
      doAssert d.scalar("SELECT valid FROM job_source WHERE id = " & $kept) == 1
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE id = " & $kept) == 11.5
      doAssert d.cellOf(T20, "Crew") == "c20", "an omitted column lost its cell"
      doAssert d.cellOf(T20, "Note") == "<none>", "a supplied blank did not clear"
      doAssert d.cellOf(T20, "Extra") == "e20"
      doAssert d.cellOf(T10, "Note") == "n10", "a kept time lost its cell"
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE time_utc_us = " & $T10) == 1,
        "Keep removed a time"
      let fresh = d.idOf(T30)
      doAssert fresh > kept
      for col in ["loaded_receivers", "fault_spiky", "content_id", "template_receivers",
          "error_loaded"]:
        doAssert d.isNull("SELECT " & col & " FROM job_source WHERE id = " & $fresh), col
      doAssert d.isNull("SELECT sequence FROM job_source WHERE id = " & $fresh),
        "an omitted field of a new time was not NULL"
      doAssert d.scalar("SELECT count(*) FROM shot_column WHERE name IN " &
        "('Note', 'Crew', 'Extra')") == 3

    block omittedKept:
      d.exec "UPDATE job_source SET sequence = 77 WHERE time_utc_us = " & $T20
      discard d.merge(input({sfSourceLine}, @[], @[shot(T20, 0, 9.0, 9.0, @[])]))
      doAssert not d.isNull("SELECT sequence FROM job_source WHERE time_utc_us = " & $T20) and
        d.scalar("SELECT sequence FROM job_source WHERE time_utc_us = " & $T20) == 77,
        "an omitted field was written"
      doAssert d.scalar("SELECT valid FROM job_source WHERE time_utc_us = " & $T20) == 1,
        "an omitted status was written"
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE time_utc_us = " & $T20) == 9
      discard d.merge(input({}, @[], @[shot(T20, 0, 8.0, 8.0, @[])]))
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE time_utc_us = " & $T20) == 9

    block otherInput:
      let a = input({sfSourceLine}, @[], @[shot(T20, 1, 1.0, 1.0, @[])])
      let b = input({sfSourceLine}, @[], @[shot(T20, 1, 2.0, 1.0, @[])])
      let r = d.mergeShotLog(b, answerShotPlan(d.planShotMerge(a), remove = true))
      doAssert not r.committed, "an answer for another input committed"
      doAssert r.plan.digest == digestOf(b) and r.plan.missing == @[T10, T30]
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE time_utc_us = " & $T20) == 9
      doAssert d.scalar("SELECT count(*) FROM job_source") == 3

    block staleMissing:
      let inp = input({}, @[], @[shot(T10, 1, 0, 0, @[]), shot(T20, 1, 0, 0, @[])])
      let asked = d.planShotMerge(inp)
      doAssert asked.missing == @[T30]
      # another file brings 40 meanwhile: the table now lacks 30 and 40 from `inp`
      discard d.merge(input({}, @[], @[shot(T30 + 10, 1, 0, 0, @[])]))
      let r = d.mergeShotLog(inp, answerShotPlan(asked, remove = true))
      doAssert not r.committed, "a stale answer committed"
      doAssert r.plan.missing == @[T30, T30 + 10], $r.plan.missing
      doAssert d.scalar("SELECT count(*) FROM job_source") == 4, "a stale answer removed"
      # the revision moves again, the missing times stay: the answer still fits
      let again = d.planShotMerge(inp)
      discard d.merge(input({sfX}, @[], @[shot(T30, 1, 0, 0, @[])]))
      let ok = d.mergeShotLog(inp, answerShotPlan(again, remove = false))
      doAssert ok.committed, "a moved revision with the same missing times was refused"
      doAssert ok.revision > again.revision

    block remove:
      let inp = input({sfStatus}, @[], @[shot(T20, 1, 0, 0, @[]), shot(T10, 1, 0, 0, @[])])
      let r = d.merge(inp, remove = true)
      doAssert r.added == 0 and r.removed == 2 and r.total == 2, $r
      doAssert d.scalar("SELECT count(*) FROM job_source") == 2
      doAssert d.scalar("SELECT count(*) FROM job_source WHERE time_utc_us = " & $T30) == 0
      doAssert d.scalar("SELECT count(*) FROM job_source_text t WHERE NOT EXISTS " &
        "(SELECT 1 FROM job_source s WHERE s.id = t.source_id)") == 0

    block duplicatesAndUnreadable:
      var blank = shot(T10, 0, 0, 0, @["x"], 4)
      blank.timeUtcUs = none(int64)
      let r = d.merge(input({sfSourceLine}, @["Note"], @[
        shot(T20, 1, 5.0, 5.0, @["first"], 2), shot(T20, 1, 6.0, 6.0, @["second"], 3),
        blank, shot(T10, 1, 1.0, 1.0, @[""], 5), shot(T20, 1, 7.0, 7.0, @["third"], 6)]))
      doAssert r.unreadable == 1, $r.unreadable
      doAssert r.duplicates == @[ShotDuplicate(timeUtcUs: T20, firstRow: 2, row: 3),
        ShotDuplicate(timeUtcUs: T20, firstRow: 2, row: 6)], $r.duplicates
      doAssert r.total == 2 and r.added == 0
      doAssert d.floatAt("SELECT source_line FROM job_source WHERE time_utc_us = " & $T20) == 5,
        "the first duplicate was not kept"
      doAssert d.cellOf(T20, "Note") == "first"

    block nonFiniteSource:
      var odd = shot(T10, 1, NaN, Inf, @[])
      odd.x = some(NaN)
      discard d.merge(input({sfSourceLine, sfShotPoint, sfX}, @[], @[odd]))
      doAssert d.isNull("SELECT source_line FROM job_source WHERE time_utc_us = " & $T10),
        "NaN line was stored"
      doAssert d.isNull("SELECT shot_point FROM job_source WHERE time_utc_us = " & $T10),
        "non-finite point was stored"
      doAssert d.isNull("SELECT x FROM job_source WHERE time_utc_us = " & $T10)

    block malformed:
      let before = d.scalar("SELECT shot_revision FROM job_meta")
      for bad in [input({}, @["Note", "Note"], @[shot(T10, 1, 0, 0, @["a", "b"])]),
          input({}, @["Note"], @[shot(T10, 1, 0, 0, @[])]),
          ShotInput(columns: @[ShotColumn(role: "x", name: "X")])]:
        doAssert shotInputProblem(bad).len > 0
        doAssertRaises StoreError:
          discard d.planShotMerge(bad)
        doAssertRaises StoreError:
          discard d.mergeShotLog(bad, ShotAnswer())
      doAssert d.scalar("SELECT shot_revision FROM job_meta") == before, "a refused input wrote"

    block catalogue:
      discard d.merge(input({}, @["role:status", "Note"], @[shot(T10, 1, 0, 0, @["ok", "n"])]))
      doAssert d.scalar("SELECT count(*) FROM shot_column WHERE role = 'status'") == 1
      discard d.merge(input({}, @["role:status"], @[shot(T10, 1, 0, 0, @["void"])]))
      doAssert d.scalar("SELECT count(*) FROM shot_column WHERE role = 'status'") == 1,
        "a role was catalogued twice"
      doAssert d.textAt("SELECT value FROM job_source_text x JOIN shot_column c ON " &
        "c.id = x.column_id WHERE c.role = 'status'") == "void"
      doAssert d.cellOf(T10, "Note") == "n"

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
      discard d.merge(input(AllFields, @["Note"], @[shot(B1, 1, 10.5, 20.5, @["back"]),
        shot(B2, 1, 1.0, 2.0, @["src"])]))
      var c = shot(C1, 0, 0, 0, @[])
      c.sourceLine = none(float64)
      c.shotPoint = none(float64)
      discard d.merge(input({sfStatus, sfSourceLine, sfShotPoint}, @[], @[c]))
      d.setTemplateReceivers([
        TemplateReceivers(line: 10.5, point: 20.5, receivers: 15),
        TemplateReceivers(line: 10.5, point: 20.5, receivers: 16)], true)
      doAssert d.templateOf(B1) == 16
      doAssert d.templateOf(B2) == 0, "a station absent from the template was not 0"
      doAssert d.templateOf(C1) == 0,
        "a source with no line was not 0"
      d.setTemplateReceivers([TemplateReceivers(line: NaN, point: 1.0, receivers: 1)], false)
      doAssert d.templateOf(B1) < 0, "no template left a total"
      doAssert d.templateOf(C1) < 0
      doAssertRaises StoreError:
        d.setTemplateReceivers([TemplateReceivers(line: NaN, point: 1.0, receivers: 4)], true)
      doAssert d.templateOf(B1) < 0, "a refused template write stored a total"
      d.setTemplateReceivers([TemplateReceivers(line: 10.5, point: 20.5, receivers: 9)], true)
      doAssert d.templateOf(B1) == 9
      d.setTemplateReceivers([], true)
      doAssert d.templateOf(B1) == 0, "a loaded empty template was not 0"

    block replaceSurvey:
      let station = d.scalar("SELECT id FROM job_receiver WHERE line = 1.0 AND point = 2.0")
      d.exec "UPDATE job_receiver SET loaded_sources = 9 WHERE id = " & $station
      d.exec "UPDATE job_source SET loaded_receivers = 4, template_receivers = 1 " &
        "WHERE time_utc_us = " & $B1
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
      doAssert d.templateOf(B1) == 96, "a survey replace did not set the template total"
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE time_utc_us = " &
        $B1) == 4, "a survey replace wrote loaded_receivers"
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
      doAssert d.templateOf(B1) == 96, "a refused survey replace wrote a template total"
      d.replaceSurvey([JobReceiverRow(line: 8.0, point: 9.0, templateSources: some(0'i64))],
        [], false)
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 1
      doAssert d.templateOf(B1) < 0, "no X record left a template total"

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
      doAssert d.templateOf(B1) < 0, "clear survey left a template total"
      doAssert d.scalar("SELECT count(*) FROM job_source") == sources,
        "clear survey removed shot-log rows"
      doAssert d.scalar("SELECT valid FROM job_source WHERE time_utc_us = " & $C1) == 0
      doAssert d.cellOf(B1, "Note") == "back"

    block clearShots:
      let before = d.scalar("SELECT shot_revision FROM job_meta")
      d.clearShotTable()
      doAssert d.scalar("SELECT count(*) FROM job_source") == 0
      doAssert d.scalar("SELECT count(*) FROM job_source_text") == 0
      doAssert d.scalar("SELECT count(*) FROM shot_column") == 0
      doAssert d.scalar("SELECT shot_revision FROM job_meta") == before + 1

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
