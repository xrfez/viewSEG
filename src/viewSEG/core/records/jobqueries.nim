## Replace and delete for the job tables (`schema.nim`), through an open `Database`.
##
## Each exported proc is one transaction (`BEGIN IMMEDIATE`, then `COMMIT`; an exception
## rolls it back). Do not call one from inside a transaction. The UI does not call these:
## the caller holds the connection. They write only `job_source`, `job_source_text`,
## `job_receiver`, `preplot_receiver` and `preplot_source`. They do not touch a file,
## another table, or `meta.changeSeq` (the content change sequence).
##
## `valid` and `statusKnown` are stored as given. A missing or non-finite real of a
## shot-log row is stored NULL (NaN is not stored). A receiver station's line and
## point must both be finite, and so must a template station's: a non-finite value
## is refused and nothing is written.
##
## A shot-log replace keeps the id of a row whose `rowN` remains, and does not write
## `loaded_receivers`, the fault columns, the error columns, `content_id` or
## `template_receivers` of that row. A new row gets those NULL. A receiver replace
## keeps a station that remains and writes only `template_sources` on it.
## `replaceSurvey` does that replace and sets `template_receivers` in the same
## transaction. A non-finite line or point in either list is refused and nothing
## is written.

import std/options
import ../store/db

type
  JobSourceText* = object
    ## One user-defined shot-log column, in header order (`n` is the index here).
    name*: string
    value*: string

  JobSourceRow* = object
    ## One shot-log row to store under a `log_key`. `valid` is taken as given.
    rowN*: int64
    sourceLine*, shotPoint*: Option[float64]
    pointIndex*: Option[int64]
    timeUtcUs*: Option[int64]
    valid*: range[0..1]
    statusText*: string
    statusKnown*: range[0..1]
    sequence*, fileNumber*: Option[int64]
    sailLine*, sourceDepth*, waterDepth*: Option[float64]
    x*, y*, z*, uphole*: Option[float64]
    sourceType*: string
    sourceId*: string
    texts*: seq[JobSourceText]

  JobReceiverRow* = object
    ## One receiver station. `templateSources` is none when no template is loaded,
    ## `some(0)` when a template is loaded and this station is not in it.
    line*: float64
    point*: float64
    templateSources*: Option[int64]

  TemplateReceivers* = object
    ## The template's receiver total for one source station (line and point).
    line*: float64
    point*: float64
    receivers*: int64

func finite(x: float64): bool {.inline.} =
  x == x and abs(x) != Inf

proc needFinite(what: string; v: float64) =
  if not finite(v):
    raise newException(StoreError, what & " is not finite")

proc bindReal(st: Statement; i: int; v: Option[float64]) =
  if v.isSome and finite(v.get): st.bindFloat(i, v.get)
  else: st.bindNull(i)

proc bindOptInt(st: Statement; i: int; v: Option[int64]) =
  if v.isSome: st.bindInt(i, v.get) else: st.bindNull(i)

proc once(st: Statement) =
  discard st.step()
  st.reset()

template alone(db: Database; what: static string; body: untyped) =
  doAssert not db.inTransaction, what & ": already in a transaction"
  db.transaction:
    body

proc bindSource(st: Statement; row: JobSourceRow) =
  st.bindInt(1, row.rowN)
  st.bindReal(2, row.sourceLine)
  st.bindReal(3, row.shotPoint)
  st.bindOptInt(4, row.pointIndex)
  st.bindOptInt(5, row.timeUtcUs)
  st.bindInt(6, int64(row.valid))
  st.bindText(7, row.statusText)
  st.bindInt(8, int64(row.statusKnown))
  st.bindOptInt(9, row.sequence)
  st.bindOptInt(10, row.fileNumber)
  st.bindReal(11, row.sailLine)
  st.bindReal(12, row.sourceDepth)
  st.bindReal(13, row.waterDepth)
  st.bindReal(14, row.x)
  st.bindReal(15, row.y)
  st.bindReal(16, row.z)
  st.bindReal(17, row.uphole)
  st.bindText(18, row.sourceType)
  st.bindText(19, row.sourceId)

const
  SourceTempSql = """
CREATE TEMP TABLE job_src_in(
  row_n INTEGER PRIMARY KEY,
  source_line REAL, shot_point REAL,
  point_index INTEGER, time_utc_us INTEGER,
  valid INTEGER NOT NULL, status_text TEXT NOT NULL, status_known INTEGER NOT NULL,
  sequence INTEGER, file_number INTEGER,
  sail_line REAL, source_depth REAL, water_depth REAL,
  x REAL, y REAL, z REAL, uphole REAL,
  source_type TEXT NOT NULL, source_id TEXT NOT NULL)"""
  TextTempSql = """
CREATE TEMP TABLE job_txt_in(
  row_n INTEGER NOT NULL, n INTEGER NOT NULL,
  name TEXT NOT NULL, value TEXT NOT NULL,
  PRIMARY KEY(row_n, n))"""
  InsertSourceSql = """
INSERT INTO job_src_in(row_n, source_line, shot_point, point_index, time_utc_us,
  valid, status_text, status_known, sequence, file_number, sail_line, source_depth,
  water_depth, x, y, z, uphole, source_type, source_id)
VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16,
  ?17, ?18, ?19)"""
  InsertTextSql =
    "INSERT INTO job_txt_in(row_n, n, name, value) VALUES(?1, ?2, ?3, ?4)"
  # `WHERE true` keeps SQLite from reading the upsert's `ON` as a join.
  UpsertSourceSql = """
INSERT INTO job_source(log_key, row_n, source_line, shot_point, point_index,
  time_utc_us, valid, status_text, status_known, sequence, file_number,
  sail_line, source_depth, water_depth, x, y, z, uphole, source_type, source_id)
SELECT ?1, row_n, source_line, shot_point, point_index, time_utc_us, valid,
  status_text, status_known, sequence, file_number, sail_line, source_depth,
  water_depth, x, y, z, uphole, source_type, source_id
FROM job_src_in
WHERE true
ON CONFLICT(log_key, row_n) DO UPDATE SET
  source_line = excluded.source_line,
  shot_point = excluded.shot_point,
  point_index = excluded.point_index,
  time_utc_us = excluded.time_utc_us,
  valid = excluded.valid,
  status_text = excluded.status_text,
  status_known = excluded.status_known,
  sequence = excluded.sequence,
  file_number = excluded.file_number,
  sail_line = excluded.sail_line,
  source_depth = excluded.source_depth,
  water_depth = excluded.water_depth,
  x = excluded.x, y = excluded.y, z = excluded.z, uphole = excluded.uphole,
  source_type = excluded.source_type,
  source_id = excluded.source_id"""
  DeleteGoneSourceSql = """
DELETE FROM job_source
WHERE log_key = ?1
  AND NOT EXISTS (SELECT 1 FROM job_src_in i WHERE i.row_n = job_source.row_n)"""
  DeleteTextsSql = """
DELETE FROM job_source_text
WHERE source_id IN (SELECT id FROM job_source WHERE log_key = ?1)"""
  InsertTextsSql = """
INSERT INTO job_source_text(source_id, n, name, value)
SELECT s.id, t.n, t.name, t.value
FROM job_txt_in t
JOIN job_source s ON s.log_key = ?1 AND s.row_n = t.row_n"""
  ReceiverTempSql = """
CREATE TEMP TABLE job_rcv_in(
  line REAL NOT NULL, point REAL NOT NULL, template_sources INTEGER,
  PRIMARY KEY(line, point))"""
  InsertReceiverSql = """
INSERT INTO job_rcv_in(line, point, template_sources) VALUES(?1, ?2, ?3)
ON CONFLICT(line, point) DO UPDATE SET
  template_sources = excluded.template_sources"""
  # same `WHERE true` as `UpsertSourceSql`
  UpsertReceiverSql = """
INSERT INTO job_receiver(line, point, template_sources)
SELECT line, point, template_sources FROM job_rcv_in
WHERE true
ON CONFLICT(line, point) DO UPDATE SET
  template_sources = excluded.template_sources"""
  # a same-survey fill with no O keeps a count already stored
  KeepReceiverSql = """
INSERT INTO job_receiver(line, point, template_sources)
SELECT line, point, template_sources FROM job_rcv_in
WHERE true
ON CONFLICT(line, point) DO UPDATE SET
  template_sources = COALESCE(excluded.template_sources, job_receiver.template_sources)"""
  DeleteGoneReceiverSql = """
DELETE FROM job_receiver
WHERE NOT EXISTS (
  SELECT 1 FROM job_rcv_in i
  WHERE i.line = job_receiver.line AND i.point = job_receiver.point)"""
  TemplateTempSql = """
CREATE TEMP TABLE job_tpl_in(
  line REAL NOT NULL, point REAL NOT NULL, receivers INTEGER NOT NULL,
  PRIMARY KEY(line, point))"""
  InsertTemplateSql = """
INSERT INTO job_tpl_in(line, point, receivers) VALUES(?1, ?2, ?3)
ON CONFLICT(line, point) DO UPDATE SET receivers = excluded.receivers"""
  ApplyTemplateSql = """
UPDATE job_source SET template_receivers = COALESCE((
  SELECT receivers FROM job_tpl_in i
  WHERE i.line = job_source.source_line AND i.point = job_source.shot_point), 0)"""
  ClearTemplateSql = "UPDATE job_source SET template_receivers = NULL"
  DeleteLogSql = "DELETE FROM job_source WHERE log_key = ?1"
  ClearReceiversSql = "DELETE FROM job_receiver"

proc replaceShotLog*(db: Database; logKey: string; rows: openArray[JobSourceRow]) =
  ## Replaces the rows of one shot log. A `rowN` that is gone is deleted, and its
  ## texts with it. A `rowN` that remains is updated in place (identity, valid,
  ## status, the shot-log columns and the texts). A new `rowN` is inserted. A
  ## repeated `rowN` in `rows` is refused and nothing is written. A missing or
  ## non-finite real is stored NULL.
  db.alone "replaceShotLog":
    db.exec SourceTempSql
    db.exec TextTempSql
    let ins = db.prepare(InsertSourceSql)
    let text = db.prepare(InsertTextSql)
    for row in rows:
      ins.bindSource(row)
      ins.once()
      for n, col in row.texts:
        text.bindInt(1, row.rowN)
        text.bindInt(2, int64(n))
        text.bindText(3, col.name)
        text.bindText(4, col.value)
        text.once()
    let up = db.prepare(UpsertSourceSql)
    up.bindText(1, logKey)
    up.once()
    let gone = db.prepare(DeleteGoneSourceSql)
    gone.bindText(1, logKey)
    gone.once()
    let dropText = db.prepare(DeleteTextsSql)
    dropText.bindText(1, logKey)
    dropText.once()
    let addText = db.prepare(InsertTextsSql)
    addText.bindText(1, logKey)
    addText.once()
    db.exec "DROP TABLE job_src_in"
    db.exec "DROP TABLE job_txt_in"

proc deleteShotLog*(db: Database; logKey: string) =
  ## Deletes every row of one shot log, and its texts. Another `log_key` stays.
  ## A key that is not there is not a failure.
  db.alone "deleteShotLog":
    let st = db.prepare(DeleteLogSql)
    st.bindText(1, logKey)
    st.once()

proc writeReceivers(db: Database; rows: openArray[JobReceiverRow]; keep: bool) =
  ## Caller holds the transaction. Finite already checked. A station that remains
  ## is kept and only `template_sources` is written. With `keep`, a NULL in the
  ## rows leaves a count already stored.
  db.exec ReceiverTempSql
  let ins = db.prepare(InsertReceiverSql)
  for row in rows:
    ins.bindFloat(1, row.line)
    ins.bindFloat(2, row.point)
    ins.bindOptInt(3, row.templateSources)
    ins.once()
  db.exec if keep: KeepReceiverSql else: UpsertReceiverSql
  db.exec DeleteGoneReceiverSql
  db.exec "DROP TABLE job_rcv_in"

proc writeTemplate(db: Database; totals: openArray[TemplateReceivers]; hasTemplate: bool) =
  ## Caller holds the transaction. Finite already checked. Does not write any other
  ## source column.
  if not hasTemplate:
    db.exec ClearTemplateSql
  else:
    db.exec TemplateTempSql
    let ins = db.prepare(InsertTemplateSql)
    for total in totals:
      ins.bindFloat(1, total.line)
      ins.bindFloat(2, total.point)
      ins.bindInt(3, total.receivers)
      ins.once()
    db.exec ApplyTemplateSql
    db.exec "DROP TABLE job_tpl_in"

proc replaceReceivers*(db: Database; rows: openArray[JobReceiverRow]) =
  ## Replaces the receiver stations. A station is the line and point: one that
  ## remains is kept and only `template_sources` is written; one that is gone is
  ## deleted; a new one is inserted with the other columns NULL. A station given
  ## again keeps the last `templateSources`. A non-finite line or point is refused
  ## and nothing is written. An empty `rows` deletes every station.
  for row in rows:
    needFinite("replaceReceivers: line", row.line)
    needFinite("replaceReceivers: point", row.point)
  db.alone "replaceReceivers":
    db.writeReceivers(rows, keep = false)

proc setTemplateReceivers*(db: Database; totals: openArray[TemplateReceivers];
    hasTemplate: bool) =
  ## Sets `template_receivers` on every source row. With `hasTemplate` false, every
  ## row becomes NULL (`totals` is ignored). With it true, a source whose line and
  ## point are in `totals` gets that count, and every other source, including one
  ## with a missing line or point, gets 0. A station given again keeps the last
  ## count. A non-finite line or point is refused and nothing is written.
  if hasTemplate:
    for total in totals:
      needFinite("setTemplateReceivers: line", total.line)
      needFinite("setTemplateReceivers: point", total.point)
  db.alone "setTemplateReceivers":
    db.writeTemplate(totals, hasTemplate)

type
  PreplotKind* = enum
    ## The station file which supplies the planned positions.
    ppReceiver, ppSource

  PreplotStation* = object
    ## A station's identity and placed survey coordinates.
    line*: float64              ## Survey line number in the station key.
    point*: float64             ## Point number on that line.
    easting*: Option[float64]   ## Placed easting, when available.
    northing*: Option[float64]  ## Placed northing, when available.
    elevation*: Option[float64] ## Station elevation, when available.
    ordinal*: int               ## One-based station record in the input file, or 0 if unknown.

  SurveyPreplot* = object of RootObj
    ## Only a supplied kind is replaced. An empty supplied kind clears its table.
    supplied*: set[PreplotKind]                        ## Kinds supplied by the import, including empty files.
    stations*: array[PreplotKind, seq[PreplotStation]] ## Placed stations in input order.
    csvReceiversSupplied*: bool                        ## An explicit receiver CSV was supplied, even if empty.
    csvReceivers*: seq[JobReceiverRow]                 ## Receiver membership supplied by CSV tables.

func hasReceiverStations*(preplot: SurveyPreplot): bool =
  ## Whether the fill replaces receiver membership. A CSV with a kind column
  ## supplies it when it has receiver rows.
  ppReceiver in preplot.supplied or preplot.csvReceiversSupplied or preplot.csvReceivers.len > 0

const PreplotTables = [ppReceiver: "preplot_receiver", ppSource: "preplot_source"]

proc writePreplot(db: Database; kind: PreplotKind; stations: openArray[PreplotStation]) =
  let table = PreplotTables[kind]
  db.exec "DELETE FROM " & table
  let ins = db.prepare("INSERT INTO " & table &
    "(line,point,easting,northing,elevation) VALUES(?,?,?,?,?) ON CONFLICT(line,point) DO NOTHING")
  for row in stations:
    needFinite("preplot line", row.line)
    needFinite("preplot point", row.point)
    if row.easting.isSome: needFinite("preplot easting", row.easting.get)
    if row.northing.isSome: needFinite("preplot northing", row.northing.get)
    if row.elevation.isSome: needFinite("preplot elevation", row.elevation.get)
    ins.bindFloat(1, row.line)
    ins.bindFloat(2, row.point)
    ins.bindReal(3, row.easting)
    ins.bindReal(4, row.northing)
    ins.bindReal(5, row.elevation)
    ins.once()

proc replaceSurvey*(db: Database; rows: openArray[JobReceiverRow];
    totals: openArray[TemplateReceivers]; hasTemplate: bool; keep = false;
    preplot = none(SurveyPreplot); hasReceiverTemplate = false) =
  ## Replaces the receiver stations and sets `template_receivers` in one transaction.
  ## Replaces each supplied preplot in the same transaction, keeping the first
  ## position per station. Every supplied number must be finite. When the import
  ## supplies neither R nor CSV receiver membership, only counts on existing receivers can change.
  ## The receiver replace is `replaceReceivers`; the totals are `setTemplateReceivers`.
  ## In a partial fill, `hasReceiverTemplate` resets all existing receiver counts
  ## to zero before setting those supplied in `rows`. With no O counts, `keep`
  ## preserves stored counts, and a partial fill with `keep` false clears them.
  ## A non-finite line or point in either list is refused
  ## and nothing is written. Does not write `loaded_*`, a fault, error, component or
  ## `content_id` column.
  for row in rows:
    needFinite("replaceSurvey: line", row.line)
    needFinite("replaceSurvey: point", row.point)
  if hasTemplate:
    for total in totals:
      needFinite("replaceSurvey: template line", total.line)
      needFinite("replaceSurvey: template point", total.point)
  db.alone "replaceSurvey":
    if preplot.isSome:
      for kind in preplot.get.supplied:
        db.writePreplot(kind, preplot.get.stations[kind])
    if preplot.isNone or preplot.get.hasReceiverStations:
      db.writeReceivers(rows, keep)
    elif hasReceiverTemplate or rows.len > 0:
      if hasReceiverTemplate or not keep:
        db.exec "UPDATE job_receiver SET template_sources=0"
      let update = db.prepare("UPDATE job_receiver SET template_sources=?3 " &
        "WHERE line=?1 AND point=?2")
      for row in rows:
        if row.templateSources.isSome or (not keep and not hasReceiverTemplate):
          update.bindFloat(1, row.line)
          update.bindFloat(2, row.point)
          update.bindOptInt(3, row.templateSources)
          update.once()
    elif not keep:
      db.exec "UPDATE job_receiver SET template_sources=NULL WHERE template_sources IS NOT NULL"
    db.writeTemplate(totals, hasTemplate)

proc clearSurveyRows*(db: Database) =
  ## Empties both preplots and the receiver results. Shot rows stay and their
  ## template receiver counts become NULL.
  db.alone "clearSurveyRows":
    for table in PreplotTables: db.exec "DELETE FROM " & table
    db.exec ClearReceiversSql
    db.exec ClearTemplateSql
