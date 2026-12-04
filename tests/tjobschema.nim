## The job tables of the records database (`core/records/schema`): a new file
## holds `job_source`, `job_source_text` and `job_receiver`, and `user_version`
## is 3. A valid row can be inserted in each. The check on `valid` refuses 2.
## The unique keys refuse a duplicate. Deleting a `job_source` row removes its
## `job_source_text` rows.
##
## Seen to fail: with no second migration step, a new database has no
## `job_source` (`SELECT count(*) FROM sqlite_schema WHERE name = 'job_source'`
## is 0) and `user_version` is 1. Without the third step the preplot tables are absent.
## Removing each finite-coordinate check allowed that coordinate's NaN to commit.

import std/[options, os, strutils]
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema]

const
  SourceCols = [
    "id", "log_key", "row_n", "source_line", "shot_point", "point_index",
    "time_utc_us", "valid", "status_text", "status_known", "sequence",
    "file_number", "sail_line", "source_depth", "water_depth", "x", "y", "z",
    "uphole", "source_type", "source_id", "template_receivers", "loaded_receivers",
    "content_id", "fault_header_dead", "fault_all_zero", "fault_constant",
    "fault_clipped", "fault_spiky", "fault_dc_offset", "fault_non_finite",
    "error_template", "error_loaded", "error_header_dead", "error_all_zero",
    "error_constant", "error_clipped", "error_spiky", "error_dc_offset",
    "error_non_finite"]
  TextCols = ["source_id", "n", "name", "value"]
  ReceiverCols = [
    "id", "line", "point", "template_sources", "loaded_sources",
    "comp_hydrophone", "comp_vertical", "comp_inline", "comp_crossline",
    "fault_header_dead", "fault_all_zero", "fault_constant", "fault_clipped",
    "fault_spiky", "fault_dc_offset", "fault_non_finite", "error_template",
    "error_loaded", "error_header_dead", "error_all_zero", "error_constant",
    "error_clipped", "error_spiky", "error_dc_offset", "error_non_finite",
    "error_hydrophone", "error_vertical", "error_inline", "error_crossline",
    "content_id"]

proc tempFolder(): string =
  result = getTempDir() / ("tjobschema-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc columns(d: Database; table: string): seq[string] =
  let st = d.prepare("SELECT name FROM pragma_table_info('" & table & "') ORDER BY cid")
  while st.step():
    result.add st.columnText(0)

proc refused(d: Database; sql: string): bool =
  try:
    d.exec sql
  except StoreError as e:
    result = e.code == StoreConstraint

proc main*() =
  let dir = tempFolder()
  try:
    let d = open(dir / "new.vsdb", RecordsAppId, Migrations)
    block present:
      doAssert d.scalar(
        "SELECT count(*) FROM sqlite_schema WHERE name = 'job_source'") == 1,
        "job_source is absent"
      doAssert d.scalar(
        "SELECT count(*) FROM sqlite_schema WHERE name = 'job_source_text'") == 1,
        "job_source_text is absent"
      doAssert d.scalar(
        "SELECT count(*) FROM sqlite_schema WHERE name = 'job_receiver'") == 1,
        "job_receiver is absent"
      for table in ["preplot_receiver", "preplot_source"]:
        doAssert d.scalar("SELECT count(*) FROM pragma_table_list WHERE name = '" &
          table & "' AND wr = 1 AND strict = 1") == 1, table
        doAssert d.columns(table) == @["line", "point", "easting", "northing", "elevation"]
        d.exec "INSERT INTO " & table & "(line,point) VALUES(1.5,2.5)"
        doAssert d.refused("INSERT INTO " & table & "(line,point) VALUES(1.5,2.5)")
      doAssert d.scalar("PRAGMA user_version") == 3
      doAssert d.columns("job_source") == @SourceCols, $d.columns("job_source")
      doAssert d.columns("job_source_text") == @TextCols
      doAssert d.columns("job_receiver") == @ReceiverCols, $d.columns("job_receiver")
      doAssert d.scalar("SELECT count(*) FROM sqlite_schema WHERE name = " &
        "'job_source_station'") == 1, "the station index is absent"
      doAssert d.scalar("SELECT count(*) FROM sqlite_schema WHERE name IN " &
        "('job_segment', 'job_fold')") == 0

    block preplot:
      var data = SurveyPreplot(supplied: {ppReceiver, ppSource})
      let receiver = PreplotStation(line: 1.25, point: 9, easting: some(105.25))
      data.stations[ppReceiver] = @[receiver]
      data.stations[ppSource] = @[PreplotStation(line: 7, point: 8)]
      d.replaceSurvey([], [], false, preplot = some(data))
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver WHERE line=1.25 AND point=9 " &
        "AND easting=105.25 AND northing IS NULL AND elevation IS NULL") == 1
      data.stations[ppReceiver].setLen(0)
      for bad in [NaN, Inf, -Inf]:
        for (column, station) in [
            ("easting", PreplotStation(line: 7, point: 8, easting: some(bad))),
            ("northing", PreplotStation(line: 7, point: 8, northing: some(bad))),
            ("elevation", PreplotStation(line: 7, point: 8, elevation: some(bad)))]:
          data.stations[ppSource][0] = station
          var why = ""
          try:
            d.replaceSurvey([], [], false, preplot = some(data))
          except StoreError as e:
            why = e.msg
          doAssert column in why, "nonfinite " & column & " was accepted"
          doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 1
          doAssert d.scalar("SELECT count(*) FROM preplot_source WHERE " & column & " IS NULL") == 1
      data = SurveyPreplot(supplied: {ppSource})
      d.replaceSurvey([], [], false, preplot = some(data))
      doAssert d.scalar("SELECT count(*) FROM preplot_source") == 0
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 1
      d.clearSurveyRows()
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 0

    block rows:
      d.exec "INSERT INTO job_source(log_key, row_n, valid, status_text, " &
        "status_known, source_type, source_id) VALUES('log-a', 1, 1, '1', 1, '', '')"
      let source = d.lastInsertRowId
      doAssert source > 0
      d.exec "INSERT INTO job_source_text(source_id, n, name, value) VALUES(" &
        $source & ", 0, 'Column 1', 'kept')"
      d.exec "INSERT INTO job_receiver(line, point) VALUES(10.0, 20.0)"
      doAssert d.scalar("SELECT count(*) FROM job_source") == 1
      doAssert d.scalar("SELECT count(*) FROM job_source_text") == 1
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 1

    block checks:
      doAssert d.refused("INSERT INTO job_source(log_key, row_n, valid, status_text, " &
        "status_known, source_type, source_id) VALUES('log-a', 2, 2, '', 1, '', '')"),
        "valid: 2 was accepted"
      doAssert d.scalar("SELECT count(*) FROM job_source") == 1, "valid: the refused row stayed"

    block unique:
      doAssert d.refused("INSERT INTO job_source(log_key, row_n, valid, status_text, " &
        "status_known, source_type, source_id) VALUES('log-a', 1, 0, '0', 1, '', '')"),
        "unique: a duplicate shot-log row was accepted"
      let source = d.scalar("SELECT id FROM job_source")
      doAssert d.refused("INSERT INTO job_source_text(source_id, n, name, value) VALUES(" &
        $source & ", 0, 'Column 1', 'other')"),
        "unique: a duplicate text column was accepted"
      doAssert d.refused("INSERT INTO job_receiver(line, point) VALUES(10.0, 20.0)"),
        "unique: a duplicate receiver station was accepted"
      d.exec "INSERT INTO job_source(log_key, row_n, valid, status_text, " &
        "status_known, source_type, source_id) VALUES('log-b', 1, 1, '', 0, '', '')"
      d.exec "INSERT INTO job_receiver(line, point) VALUES(10.0, 21.0)"
      doAssert d.scalar("SELECT count(*) FROM job_source") == 2
      doAssert d.scalar("SELECT count(*) FROM job_receiver") == 2

    block cascade:
      let source = d.scalar("SELECT id FROM job_source WHERE log_key = 'log-a'")
      let other = d.scalar("SELECT id FROM job_source WHERE log_key = 'log-b'")
      d.exec "INSERT INTO job_source_text(source_id, n, name, value) VALUES(" &
        $other & ", 0, 'Column 1', 'stays')"
      d.exec "DELETE FROM job_source WHERE id = " & $source
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $source) == 0, "cascade: the deleted row's texts stayed"
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $other) == 1, "cascade: another row's texts were removed"
  finally:
    removeDir(dir)
  echo "tjobschema: ok"

when isMainModule:
  main()
