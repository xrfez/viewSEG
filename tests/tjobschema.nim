## The job tables of the records database (`core/records/schema`): a new file
## holds the shot table keyed by time (`job_source`, `shot_column`,
## `job_source_text`), `job_receiver`, the per-component parts, the fold grid and
## its bins, `job_meta` and the survey tables, and `user_version` is 5. The checks on
## `valid`, a component and `job_meta` refuse what is outside them. The unique keys
## refuse a duplicate time, role, name or station. Deleting a shot removes its
## cells and parts; deleting a catalogued column removes its cells; deleting a grid
## removes its bins. Four components, fractional errors, a count above 32 bits, a
## negative time and NULL against zero read back as written. `schemaGaps` names a
## table and a column of the current steps a database lacks. Deleting an owner row
## deletes its file links.
## Without the SNR columns in step 5 the job tables lack nullable sums, counts and errors.
##
## Seen to fail: with no second migration step, a new database has no
## `job_source` (`SELECT count(*) FROM sqlite_schema WHERE name = 'job_source'`
## is 0) and `user_version` is 1. Without the third step the preplot tables are absent.
## Removing each finite-coordinate check allowed that coordinate's NaN to commit.
## Without the fourth step `job_source_part` is absent ("job_source_part is absent or
## not strict"). With `time_utc_us` nullable (`NOT NULL` dropped) "a shot with no time
## was accepted". Without the two selection columns `job_meta` lacks them. With the
## 0/1 check on `selection_complete` removed a flag of 2 committed; without `NOT NULL`
## on `selection_files` or on `selection_complete` a NULL committed. Without
## `job_owner_file` "job_owner_file is absent or not strict". Without the column
## check of `schemaGaps`, "a missing column was not named". Without the trigger on
## `job_source`, "a cleared shot table left its shots' file links"; without the one on
## `job_receiver`, "a removed receiver left its file links".
## Without the survey schema step, "survey_file is absent or not strict with the
## expected row storage".
## Dropping the P1 reference checks lost current parts or hit a foreign key constraint.
## Without the legacy-part check a header-only file was deleted, and without the
## kind filter on the final deletion current parts were lost.
## Omitting snr_abs_sum from step 5 left the job tables without their SNR magnitude.

import std/[assertions, options, os, strutils]
import viewSEG/core/store/db
import viewSEG/core/records/[jobqueries, schema]

const
  Faults = ["fault_header_dead", "fault_all_zero", "fault_constant", "fault_clipped",
    "fault_spiky", "fault_dc_offset", "fault_non_finite"]
  FaultErrors = ["error_header_dead", "error_all_zero", "error_constant",
    "error_clipped", "error_spiky", "error_dc_offset", "error_non_finite"]
  SnrCols = @["snr_sum", "snr_count", "error_snr_sum", "error_snr_count", "snr_abs_sum"]
  SourceCols = @[
    "id", "time_utc_us", "source_line", "shot_point", "point_index",
    "valid", "status_text", "status_known", "sequence",
    "file_number", "sail_line", "source_depth", "water_depth", "x", "y", "z",
    "uphole", "source_type", "source_id", "template_receivers", "expected_receivers",
    "loaded_receivers", "traces", "unusable", "non_killed", "comp_hydrophone",
    "comp_vertical", "comp_inline", "comp_crossline"] & @Faults & @["rms_sum", "rms_count",
    "content_id", "owned", "mixed_append", "contribution_rev", "reset_rev",
    "error_template", "error_expected", "error_loaded", "error_traces", "error_unusable",
    "error_non_killed", "error_hydrophone", "error_vertical", "error_inline",
    "error_crossline"] &
    @FaultErrors & @["error_rms_sum", "error_rms_count"] & SnrCols
  TextCols = ["source_id", "column_id", "value", "sort_class", "sort_num", "sort_exact"]
  ColumnCols = ["id", "role", "name"]
  ReceiverCols = @[
    "id", "line", "point", "template_sources", "loaded_sources",
    "comp_hydrophone", "comp_vertical", "comp_inline", "comp_crossline"] & @Faults &
    @["error_template",
    "error_loaded"] & @FaultErrors & @[
    "error_hydrophone", "error_vertical", "error_inline", "error_crossline",
    "content_id", "expected_sources", "traces", "unusable", "rms_sum", "rms_count",
    "owned", "mixed_append", "contribution_rev", "reset_rev", "error_expected",
    "error_traces", "error_unusable", "error_rms_sum", "error_rms_count", "non_killed",
    "error_non_killed"] & SnrCols
  PartCols = @["traces", "unusable"] & @Faults & @["rms_sum", "rms_count",
    "error_traces", "error_unusable"] & @FaultErrors & @["error_rms_sum",
    "error_rms_count"] & SnrCols
  GridCols = ["id", "projection", "x0", "y0", "azimuth_deg", "bin_along", "bin_across",
    "first_inline", "first_crossline", "inlines", "crosslines", "made_at"]
  BinCols = ["grid_id", "inline", "crossline", "fold", "error_fold", "balance"]
  MetaCols = ["id", "gather_kind", "counts_started", "count_revision", "shot_revision",
    "x_identity", "o_identity", "selection_token", "selection_file", "selection_files",
    "selection_complete", "grid_id", "shown_grid_id", "generation"]
  Big = 5_000_000_123'i64 ## above 32 bits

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

proc floatAt(d: Database; sql: string): float64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnFloat(0)

proc isNull(d: Database; sql: string): bool =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnIsNull(0)

proc shot(d: Database; time: int64): int64 =
  d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
    "source_type, source_id) VALUES(" & $time & ", 1, '', 0, '', '')"
  d.lastInsertRowId

proc main*() =
  let dir = tempFolder()
  try:
    let d = open(dir / "new.vsdb", RecordsAppId, Migrations)
    block heldSurvey:
      for (table, withoutRowid) in [("survey_file", 0), ("survey_header", 1),
          ("survey_part", 1), ("preplot_receiver", 1), ("preplot_source", 1)]:
        doAssert d.scalar("SELECT count(*) FROM pragma_table_list WHERE name = '" &
          table & "' AND strict = 1 AND wr = " & $withoutRowid) == 1,
          table & " is absent or not strict with the expected row storage"
      doAssert d.columns("survey_file") == @["id", "state", "kind", "contents", "made_from",
        "name", "path", "size", "modified", "quick", "full", "imported_at", "revision", "domain",
        "choices", "crs", "head", "told_kind"]
      doAssert d.columns("survey_header") == @["file", "n", "code", "description", "data"]
      doAssert d.columns("survey_part") == @["file", "n", "kind", "records", "hash", "data"]
      d.exec "INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) " &
        "VALUES(1,'sps','RS','a.sps','a.sps',0,'')"
      let file = $d.lastInsertRowId
      for table in ["preplot_receiver", "preplot_source"]:
        doAssert d.columns(table) == @["line_key", "point_key", "idx", "code", "n", "line_name",
          "point_name", "line", "point", "easting", "northing", "elevation", "file"]
        let insert = "INSERT INTO " & table & "(line_key,point_key,idx,code,n,file) VALUES"
        doAssert d.refused(insert & "('A','B',1,'G1',1,-1)"), table & " accepted a missing file"
        d.exec insert & "('A','B',1,'G1',1," & file & "),('A','B',1,'G2',2," & file &
          "),('A','B',2,'G1',3," & file & ")"
        doAssert d.refused(insert & "('A','B',1,'G1',4," & file & ")"),
          table & " accepted a duplicate point key"
        d.exec "DELETE FROM " & table
      d.exec "INSERT INTO survey_header(file,n,data) VALUES(" & file & ",1,'H00')"
      d.exec "INSERT INTO survey_part(file,n,hash,data) VALUES(" & file & ",1,0,X'01')"
      d.exec "DELETE FROM survey_file WHERE id=" & file
      doAssert d.scalar("SELECT count(*) FROM survey_header") == 0, "a deleted file kept its header"
      doAssert d.scalar("SELECT count(*) FROM survey_part") == 0, "a deleted file kept its part"
    block oldP1Parts:
      d.exec """
        INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) VALUES
          (1,'p1','R','receiver.p1','receiver.p1',0,''),
          (1,'p1','S','source.p1','source.p1',0,''),
          (1,'p1','S','details.p1','details.p1',0,''),
          (1,'p1','S','untyped.p1','untyped.p1',0,''),
          (1,'p1','S','legacy.p1','legacy.p1',0,''),
          (1,'sps','','headers.sps','headers.sps',0,'');
        INSERT INTO survey_header(file,n,data) SELECT id,1,'header' FROM survey_file;
        INSERT INTO survey_part(file,n,kind,hash,data)
          SELECT id,1,'p1',0,X'' FROM survey_file WHERE kind='p1' UNION ALL
          SELECT id,2,'p1info',0,X'01' FROM survey_file WHERE name='details.p1' UNION ALL
          SELECT id,2,NULL,0,X'02' FROM survey_file WHERE name='untyped.p1';
        INSERT INTO preplot_receiver(line_key,point_key,idx,code,file)
          SELECT '1','2',1,'',id FROM survey_file WHERE name='receiver.p1';
        INSERT INTO preplot_source(line_key,point_key,idx,code,file)
          SELECT '1','3',1,'',id FROM survey_file WHERE name='source.p1';
        """
      d.transaction:
        d.exec DropOldP1Parts
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 1, "lost receiver row"
      doAssert d.scalar("SELECT count(*) FROM preplot_source") == 1, "lost source row"
      doAssert d.scalar("SELECT count(*) FROM survey_part WHERE kind IN ('p1','p1angles')") == 0,
        "obsolete P1 parts remained"
      doAssert d.scalar("SELECT count(*) FROM survey_part WHERE kind='p1info' AND data=X'01'") == 1,
        "lost current P1 part"
      doAssert d.scalar("SELECT count(*) FROM survey_part WHERE kind IS NULL AND data=X'02'") == 1,
        "lost untyped part"
      doAssert d.scalar("SELECT count(*) FROM survey_file WHERE name='legacy.p1'") == 0,
        "obsolete P1 supplier remained"
      doAssert d.scalar("SELECT count(*) FROM survey_file WHERE name='headers.sps'") == 1,
        "lost an unrelated survey file"
      doAssert d.scalar("SELECT count(*) FROM survey_header") == 5, "lost a retained file's header"
      d.clearSurveyRows()
    block present:
      for table in ["job_source", "job_source_text", "shot_column", "job_receiver",
          "job_source_part", "job_receiver_part", "job_grid", "job_bin", "job_meta",
          "job_owner_file", "job_reached", "job_applied", "station_move", "trace_rule",
          "trace_rule_notch"]:
        doAssert d.scalar("SELECT count(*) FROM pragma_table_list WHERE name = '" &
          table & "' AND strict = 1") == 1, table & " is absent or not strict"
      doAssert d.scalar("PRAGMA user_version") == 5
      for table in ["job_source", "job_receiver", "job_source_part", "job_receiver_part"]:
        doAssert d.scalar("SELECT count(*) FROM pragma_table_info('" & table &
          "') WHERE [notnull]=0 AND dflt_value IS NULL AND ((name='snr_count' AND " &
          "type='INTEGER') OR (name IN ('snr_sum','error_snr_sum','error_snr_count'," &
          "'snr_abs_sum') AND type='REAL'))") == 5, table & " lacks nullable SNR figures"
      doAssert d.columns("job_source") == SourceCols, $d.columns("job_source")
      doAssert d.columns("job_source_text") == @TextCols
      doAssert d.columns("shot_column") == @ColumnCols
      doAssert d.columns("job_receiver") == ReceiverCols, $d.columns("job_receiver")
      doAssert d.columns("job_source_part") == @["source_id", "component"] & PartCols
      doAssert d.columns("job_receiver_part") == @["receiver_id", "component"] & PartCols
      doAssert d.columns("job_grid") == @GridCols
      doAssert d.columns("job_bin") == @BinCols
      doAssert d.columns("job_meta") == @MetaCols
      doAssert d.scalar("SELECT count(*) FROM sqlite_schema WHERE name = " &
        "'job_source_station'") == 1, "the station index is absent"
      doAssert d.scalar("SELECT count(*) FROM job_meta") == 1
      doAssert d.scalar("SELECT shot_revision + count_revision + counts_started " &
        "FROM job_meta") == 0
      doAssert d.isNull("SELECT gather_kind FROM job_meta")
      doAssert d.scalar("SELECT selection_files + selection_complete FROM job_meta") == 0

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
      doAssert d.scalar("SELECT count(*) FROM preplot_source") == 1
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 1
      d.clearSurveyRows()
      doAssert d.scalar("SELECT count(*) FROM preplot_receiver") == 0

    block shots:
      doAssert d.refused("INSERT INTO job_source(valid, status_text, status_known, " &
        "source_type, source_id) VALUES(1, '', 0, '', '')"), "a shot with no time was accepted"
      let a = d.shot(-1_000_000)
      doAssert a > 0
      doAssert d.scalar("SELECT time_utc_us FROM job_source WHERE id = " & $a) == -1_000_000,
        "a negative time did not read back"
      doAssert d.refused("INSERT INTO job_source(time_utc_us, valid, status_text, " &
        "status_known, source_type, source_id) VALUES(-1000000, 1, '', 0, '', '')"),
        "unique: a duplicate time was accepted"
      doAssert d.refused("INSERT INTO job_source(time_utc_us, valid, status_text, " &
        "status_known, source_type, source_id) VALUES(7, 2, '', 1, '', '')"),
        "valid: 2 was accepted"
      discard d.shot(1)
      doAssert d.scalar("SELECT count(*) FROM job_source") == 2

    block catalogue:
      d.exec "INSERT INTO shot_column(role) VALUES('status')"
      d.exec "INSERT INTO shot_column(name) VALUES('Note')"
      doAssert d.refused("INSERT INTO shot_column(role) VALUES('status')"),
        "unique: a role was catalogued twice"
      doAssert d.refused("INSERT INTO shot_column(name) VALUES('Note')"),
        "unique: a name was catalogued twice"
      doAssert d.refused("INSERT INTO shot_column(role, name) VALUES('x', 'X')"),
        "a column with a role and a name was accepted"
      doAssert d.refused("INSERT INTO shot_column(role, name) VALUES(NULL, NULL)"),
        "a column with neither was accepted"
      d.exec "INSERT INTO shot_column(role) VALUES('Note')" # a role and a name do not clash
      let source = d.scalar("SELECT id FROM job_source WHERE time_utc_us = 1")
      let note = d.scalar("SELECT id FROM shot_column WHERE name = 'Note'")
      d.exec "INSERT INTO job_source_text(source_id, column_id, value) VALUES(" &
        $source & ", " & $note & ", 'kept')"
      doAssert d.refused("INSERT INTO job_source_text(source_id, column_id, value) VALUES(" &
        $source & ", " & $note & ", 'other')"), "unique: a cell was stored twice"

    block roundTrip:
      let source = d.scalar("SELECT id FROM job_source WHERE time_utc_us = 1")
      d.exec "UPDATE job_source SET loaded_receivers = " & $Big & ", traces = 0, " &
        "rms_sum = 1234.5, rms_count = 3, error_loaded = 0.125, error_rms_sum = 2.5e-3, " &
        "error_rms_count = 0.75, owned = 1 WHERE id = " & $source
      doAssert d.scalar("SELECT loaded_receivers FROM job_source WHERE id = " & $source) == Big
      doAssert d.floatAt("SELECT error_loaded FROM job_source WHERE id = " & $source) == 0.125
      doAssert d.floatAt("SELECT error_rms_sum FROM job_source WHERE id = " & $source) ==
        2.5e-3
      doAssert d.floatAt("SELECT error_rms_count FROM job_source WHERE id = " & $source) ==
        0.75
      doAssert d.scalar("SELECT traces FROM job_source WHERE id = " & $source) == 0
      doAssert not d.isNull("SELECT traces FROM job_source WHERE id = " & $source),
        "a measured zero read back NULL"
      doAssert d.isNull("SELECT unusable FROM job_source WHERE id = " & $source),
        "an unmeasured count read back as a value"
      doAssert d.scalar("SELECT owned FROM job_source WHERE id = " & $source) == 1
      doAssert d.scalar("SELECT owned FROM job_source WHERE time_utc_us = -1000000") == 0
      doAssert d.refused("UPDATE job_source SET owned = 2 WHERE id = " & $source)
      d.exec "INSERT INTO job_receiver(line, point) VALUES(10.0, 20.0)"
      let receiver = d.lastInsertRowId
      for c in 0 .. 3:
        for (table, owner, id) in [("job_source_part", "source_id", source),
            ("job_receiver_part", "receiver_id", receiver)]:
          d.exec "INSERT INTO " & table & "(" & owner & ", component, traces, fault_spiky, " &
            "rms_sum, rms_count, error_spiky, error_rms_sum) VALUES(" & $id & ", " & $c &
            ", " & $(Big + c) & ", " & $(if c == 2: "NULL" else: $c) & ", " & $(c.float + 0.5) &
            ", " & $(c + 1) & ", " & $(c.float / 8) & ", 0.0625)"
      for c in 0 .. 3:
        for (table, owner, id) in [("job_source_part", "source_id", source),
            ("job_receiver_part", "receiver_id", receiver)]:
          let at = " FROM " & table & " WHERE " & owner & " = " & $id & " AND component = " &
            $c
          doAssert d.scalar("SELECT traces" & at) == Big + c, table & " traces " & $c
          doAssert d.floatAt("SELECT rms_sum" & at) == c.float + 0.5
          doAssert d.scalar("SELECT rms_count" & at) == c + 1
          doAssert d.floatAt("SELECT error_spiky" & at) == c.float / 8
          doAssert d.floatAt("SELECT error_rms_sum" & at) == 0.0625
          if c == 2: doAssert d.isNull("SELECT fault_spiky" & at), "NULL read back as zero"
          else: doAssert d.scalar("SELECT fault_spiky" & at) == c
        doAssert d.refused("INSERT INTO job_source_part(source_id, component) VALUES(" &
          $source & ", 4)"), "a fifth component was accepted"
      doAssert d.refused("INSERT INTO job_source_part(source_id, component) VALUES(" &
        $source & ", 0)"), "unique: a component was stored twice"
      d.exec "UPDATE job_receiver SET expected_sources = " & $Big & ", error_expected = 0.5 " &
        "WHERE id = " & $receiver
      doAssert d.scalar("SELECT expected_sources FROM job_receiver") == Big
      doAssert d.floatAt("SELECT error_expected FROM job_receiver") == 0.5
      doAssert d.refused("INSERT INTO job_receiver(line, point) VALUES(10.0, 20.0)"),
        "unique: a duplicate receiver station was accepted"

    block fold:
      d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
        "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('EPSG:32631', " &
        "500000.5, 6000000.25, 32.5, 12.5, 25, 1000, 2000, 400, 300, 1)"
      let grid = d.lastInsertRowId
      doAssert d.refused("INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, " &
        "bin_across, first_inline, first_crossline, inlines, crosslines, made_at) VALUES(" &
        "'', 0, 0, 0, 0, 25, 0, 0, 1, 1, 1)"), "a zero bin width was accepted"
      d.exec "INSERT INTO job_bin(grid_id, inline, crossline, fold, error_fold, balance) " &
        "VALUES(" & $grid & ", 3, 4, " & $Big & ", 0.5, -0.25)"
      d.exec "INSERT INTO job_bin(grid_id, inline, crossline) VALUES(" & $grid & ", 3, 5)"
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 4") == Big
      doAssert d.floatAt("SELECT balance FROM job_bin WHERE crossline = 4") == -0.25
      doAssert d.scalar("SELECT fold FROM job_bin WHERE crossline = 5") == 0
      d.exec "UPDATE job_meta SET grid_id = " & $grid & ", shown_grid_id = " & $grid &
        ", gather_kind = 'shot', counts_started = 1, count_revision = " & $Big
      doAssert d.scalar("SELECT count_revision FROM job_meta") == Big
      d.exec "UPDATE job_meta SET selection_files = " & $Big & ", selection_complete = 1"
      doAssert d.scalar("SELECT selection_files FROM job_meta") == Big
      doAssert d.scalar("SELECT selection_complete FROM job_meta") == 1
      doAssert d.refused("UPDATE job_meta SET selection_complete = 2"),
        "a completed flag of 2 was accepted"
      doAssert d.refused("UPDATE job_meta SET selection_files = NULL"),
        "a NULL file count was accepted"
      doAssert d.refused("UPDATE job_meta SET selection_complete = NULL"),
        "a NULL completed flag was accepted"
      doAssert d.refused("UPDATE job_meta SET gather_kind = 'folder'")
      doAssert d.refused("INSERT INTO job_meta(id) VALUES(2)"), "a second meta row was accepted"
      d.exec "DELETE FROM job_grid WHERE id = " & $grid
      doAssert d.scalar("SELECT count(*) FROM job_bin") == 0, "a grid's bins stayed"
      doAssert d.isNull("SELECT grid_id FROM job_meta")

    block cascade:
      let source = d.scalar("SELECT id FROM job_source WHERE time_utc_us = 1")
      let other = d.scalar("SELECT id FROM job_source WHERE time_utc_us = -1000000")
      let note = d.scalar("SELECT id FROM shot_column WHERE name = 'Note'")
      let status = d.scalar("SELECT id FROM shot_column WHERE role = 'status'")
      d.exec "INSERT INTO job_source_text(source_id, column_id, value) VALUES(" &
        $other & ", " & $note & ", 'stays')"
      d.exec "INSERT INTO job_source_text(source_id, column_id, value) VALUES(" &
        $other & ", " & $status & ", 'ok')"
      d.exec "DELETE FROM job_source WHERE id = " & $source
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $source) == 0, "cascade: the deleted shot's cells stayed"
      doAssert d.scalar("SELECT count(*) FROM job_source_part WHERE source_id = " &
        $source) == 0, "cascade: the deleted shot's parts stayed"
      doAssert d.scalar("SELECT count(*) FROM job_source_text WHERE source_id = " &
        $other) == 2, "cascade: another shot's cells were removed"
      d.exec "DELETE FROM shot_column WHERE id = " & $note
      doAssert d.scalar("SELECT count(*) FROM job_source_text") == 1,
        "cascade: a removed column's cells stayed"
      d.exec "DELETE FROM job_receiver"
      doAssert d.scalar("SELECT count(*) FROM job_receiver_part") == 0

    block ownerFiles:
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(1, 1, 1, 1, 0)"
      let a = d.lastInsertRowId
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(2, 2, 1, 1, 0)"
      let b = d.lastInsertRowId
      d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
        "VALUES(3, 3, 1, 1, 0)"
      let c = d.lastInsertRowId
      let shot = d.shot(9)
      d.exec "INSERT INTO job_receiver(line, point) VALUES(4.5, 6.5)"
      let station = d.lastInsertRowId
      d.exec "INSERT INTO job_owner_file(side, owner_id, content_id) VALUES(0, " &
        $shot & ", " & $a & ")"
      d.exec "INSERT INTO job_owner_file(side, owner_id, content_id) VALUES(0, " &
        $shot & ", " & $b & ")"
      d.exec "INSERT INTO job_owner_file(side, owner_id, content_id) VALUES(1, " &
        $station & ", " & $c & ")"
      doAssert d.refused("INSERT INTO job_owner_file(side, owner_id, content_id) VALUES(0, " &
        $shot & ", " & $a & ")"), "a file listed twice for one owner was accepted"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE side = 0 AND owner_id = " &
        $shot) == 2, "an owner did not list its files"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE side = 0 AND owner_id = " &
        $shot & " AND content_id = " & $c) == 0, "an owner listed another owner's file"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE side = 1 AND owner_id = " &
        $station & " AND content_id = " & $c) == 1
      d.exec "DELETE FROM content WHERE id = " & $b
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " & $b) == 0,
        "a removed content left its owner link"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE content_id = " & $a) == 1,
        "removing one content dropped another owner's file"
      d.clearShotTable()
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE side = 0") == 0,
        "a cleared shot table left its shots' file links"
      doAssert d.scalar("SELECT count(*) FROM job_owner_file WHERE side = 1") == 0,
        "Clear kept a receiver's file link"
      d.exec "INSERT INTO job_owner_file(side, owner_id, content_id) VALUES(1, " &
        $station & ", " & $c & ")"
      d.exec "DELETE FROM job_receiver WHERE id = " & $station
      doAssert d.scalar("SELECT count(*) FROM job_owner_file") == 0,
        "a removed receiver left its file links"

    block lacking:
      # what the current steps define and a database lacks, by name
      let path = dir / "gaps.vsdb"
      var g = open(path, RecordsAppId, Migrations)
      doAssert g.schemaGaps(Migrations).len == 0, $g.schemaGaps(Migrations)
      g.exec "ALTER TABLE job_receiver DROP COLUMN reset_rev"
      g.exec "DROP TABLE job_reached"
      let gaps = g.schemaGaps(Migrations)
      doAssert "job_reached" in gaps, "a missing table was not named: " & $gaps
      doAssert "job_receiver.reset_rev" in gaps, "a missing column was not named: " & $gaps
      doAssert gaps.len == 2, $gaps
      g.close()
  finally:
    removeDir(dir)
  echo "tjobschema: ok"

when isMainModule:
  main()
