## Writes to the job tables (`schema.nim`), through an open `Database`.
##
## Each exported proc is one transaction (`BEGIN IMMEDIATE`, then `COMMIT`; an exception
## rolls it back). Do not call one from inside a transaction. The UI does not call these:
## the caller holds the connection. They write only the job tables (`job_source`,
## `shot_column`, `job_source_text`, `job_receiver`, `job_meta`) and the preplots. They
## do not touch a file, another table, or `meta.changeSeq` (the content change sequence).
##
## The shot table holds one row per shot time. A shot-log file is merged into it in two
## steps: `planShotMerge` reads what the file would change and which stored times it
## lacks, and writes nothing; `mergeShotLog` then commits it with the answer to the
## question Keep or Remove (`answerShotPlan`). The answer is bound to the file and to the
## table's revision, and is checked again inside the commit's transaction. A merge keeps
## a shot's id and every result column of a time the file holds again, and never writes a
## result column. A missing or non-finite real of a shot is stored NULL (NaN is not
## stored).
##
## A receiver station's line and point must both be finite, and so must a template
## station's: a non-finite value is refused and nothing is written. A receiver replace
## keeps a station that remains and writes only `template_sources` on it.
## `replaceSurvey` does that replace and sets `template_receivers` in the same
## transaction.

import std/[hashes, options, sets, tables]
import ../store/db

type
  ShotField* = enum
    ## A typed field of `job_source` that a shot-log file can supply. `sfStatus` is
    ## the status text with its validity.
    sfSourceLine, sfShotPoint, sfPointIndex, sfStatus, sfSequence, sfFileNumber,
    sfSailLine, sfSourceDepth, sfWaterDepth, sfX, sfY, sfZ, sfUphole, sfSourceType,
    sfSourceId

  ShotColumn* = object
    ## A column of cells in the catalogue (`shot_column`): a system column by its
    ## mapped `role`, or a user defined one by its resolved unique `name`. Exactly
    ## one of the two is not empty.
    role*: string
    name*: string

  ShotRow* = object
    ## One row of a shot-log file. Only the fields in `ShotInput.fields` are written.
    ## `valid` and `statusText` are `sfStatus`; `valid` is taken as given.
    inputRow*: int ## the row in the file, for the diagnostics
    timeUtcUs*: Option[int64]
      ## the key: signed UTC microseconds since 1970; none when the time could not
      ## be read (the row is skipped and counted)
    sourceLine*, shotPoint*: Option[float64]
    pointIndex*: Option[int64]
    valid*: range[0..1]
    statusText*: string
    sequence*, fileNumber*: Option[int64]
    sailLine*, sourceDepth*, waterDepth*: Option[float64]
    x*, y*, z*, uphole*: Option[float64]
    sourceType*: string
    sourceId*: string
    cells*: seq[string] ## one per `ShotInput.columns`, in order; "" clears the cell

  ShotInput* = object
    ## A staged shot-log file: the typed fields and the columns of cells it supplies,
    ## and its rows in file order. A field or column it does not supply keeps its
    ## stored value on a time it holds again.
    fields*: set[ShotField]
    columns*: seq[ShotColumn]
    rows*: seq[ShotRow]

  ShotDuplicate* = object
    ## A time the file holds twice: the first row is kept, `row` is left out.
    timeUtcUs*: int64
    firstRow*: int ## `inputRow` of the row kept
    row*: int      ## `inputRow` of the row left out

  ShotMergePlan* = object
    ## What a merge of one file would do to the table, read before anything is
    ## written. `missing` is what the question Keep or Remove is about.
    digest*: Hash ## of the input the plan was made for
    revision*: int64 ## the shot table's revision it was read at
    stored*: int ## shots in the table
    added*: int ## times of the file the table does not hold
    missing*: seq[int64] ## stored times the file does not hold, ascending
    duplicates*: seq[ShotDuplicate]
    unreadable*: int ## rows skipped because their time could not be read

  ShotAnswer* = object
    ## The answer to a plan's question, bound to its input and revision
    ## (`answerShotPlan`).
    remove*: bool ## Remove the missing times with their results; false keeps them
    digest*: Hash
    revision*: int64
    missing*: seq[int64] ## the missing times the question named

  ShotMerge* = object
    ## What `mergeShotLog` did. When `committed` is false nothing was written: the
    ## answer no longer fits the input or the table, and `plan` is the question to
    ## ask again.
    committed*: bool
    plan*: ShotMergePlan
    added*, removed*, total*: int ## new shots, shots removed, shots in the table after
    revision*: int64 ## the shot table's revision after the commit
    duplicates*: seq[ShotDuplicate]
    unreadable*: int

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

proc bindOptText(st: Statement; i: int; v: string) =
  if v.len > 0: st.bindText(i, v) else: st.bindNull(i)

proc once(st: Statement) =
  discard st.step()
  st.reset()

template alone(db: Database; what: static string; body: untyped) =
  doAssert not db.inTransaction, what & ": already in a transaction"
  db.transaction:
    body

# ------------------------------------------------------------- shot table ---

const
  FieldColumns: array[ShotField, seq[string]] = [
    sfSourceLine: @["source_line"], sfShotPoint: @["shot_point"],
    sfPointIndex: @["point_index"], sfStatus: @["valid", "status_text", "status_known"],
    sfSequence: @["sequence"], sfFileNumber: @["file_number"], sfSailLine: @["sail_line"],
    sfSourceDepth: @["source_depth"], sfWaterDepth: @["water_depth"], sfX: @["x"],
    sfY: @["y"], sfZ: @["z"], sfUphole: @["uphole"], sfSourceType: @["source_type"],
    sfSourceId: @["source_id"]]
    ## the `job_source` columns each field writes
  ShotTempSql = """
CREATE TEMP TABLE shot_in(
  time_utc_us INTEGER PRIMARY KEY,
  source_line REAL, shot_point REAL, point_index INTEGER,
  valid INTEGER NOT NULL, status_text TEXT NOT NULL, status_known INTEGER NOT NULL,
  sequence INTEGER, file_number INTEGER,
  sail_line REAL, source_depth REAL, water_depth REAL,
  x REAL, y REAL, z REAL, uphole REAL,
  source_type TEXT NOT NULL, source_id TEXT NOT NULL)"""
  ShotColumnTempSql = """
CREATE TEMP TABLE shot_col_in(col INTEGER PRIMARY KEY, column_id INTEGER NOT NULL)"""
  ShotCellTempSql = """
CREATE TEMP TABLE shot_cell_in(
  time_utc_us INTEGER NOT NULL, col INTEGER NOT NULL, value TEXT NOT NULL,
  PRIMARY KEY(time_utc_us, col))"""
  InsertShotSql = """
INSERT INTO shot_in(time_utc_us, source_line, shot_point, point_index, valid,
  status_text, status_known, sequence, file_number, sail_line, source_depth,
  water_depth, x, y, z, uphole, source_type, source_id)
VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18)"""
  # `WHERE true` keeps SQLite from reading the upsert's `ON` as a join.
  UpsertShotSql = """
INSERT INTO job_source(time_utc_us, source_line, shot_point, point_index, valid,
  status_text, status_known, sequence, file_number, sail_line, source_depth,
  water_depth, x, y, z, uphole, source_type, source_id)
SELECT time_utc_us, source_line, shot_point, point_index, valid, status_text,
  status_known, sequence, file_number, sail_line, source_depth, water_depth,
  x, y, z, uphole, source_type, source_id
FROM shot_in
WHERE true
ON CONFLICT(time_utc_us) DO """
  RemoveMissingSql = """
DELETE FROM job_source
WHERE NOT EXISTS (SELECT 1 FROM shot_in i WHERE i.time_utc_us = job_source.time_utc_us)"""
  DropCellsSql = """
DELETE FROM job_source_text
WHERE column_id IN (SELECT column_id FROM shot_col_in)
  AND source_id IN (
    SELECT s.id FROM job_source s JOIN shot_in i ON i.time_utc_us = s.time_utc_us)"""
  InsertCellsSql = """
INSERT INTO job_source_text(source_id, column_id, value)
SELECT s.id, c.column_id, t.value
FROM shot_cell_in t
JOIN shot_col_in c ON c.col = t.col
JOIN job_source s ON s.time_utc_us = t.time_utc_us"""
  AddColumnSql = "INSERT INTO shot_column(role, name) VALUES(?1, ?2) ON CONFLICT DO NOTHING"
  ColumnIdSql = "SELECT id FROM shot_column WHERE role IS ?1 AND name IS ?2"
  StoredShotsSql = "SELECT time_utc_us, valid FROM job_source ORDER BY time_utc_us"
  ShotRevisionSql = "SELECT shot_revision FROM job_meta WHERE id = 1"
  BumpRevisionSql = "UPDATE job_meta SET shot_revision = shot_revision + 1 WHERE id = 1"
  ClearTemplateSql = "UPDATE job_source SET template_receivers = NULL"
  ClearReceiversSql = "DELETE FROM job_receiver"

type
  Staging = object
    ## The rows a merge writes: the first row of each readable time.
    kept: seq[int]        ## indices into `ShotInput.rows`, in file order
    at: Table[int64, int] ## time to its index in `kept`'s rows
    duplicates: seq[ShotDuplicate]
    unreadable: int

  StoredShot = object
    time: int64
    valid: bool

func shotInputProblem*(input: ShotInput): string =
  ## Why `input` cannot be merged, in words; "" when it can: a column with both or
  ## neither of a role and a name, a column given twice, or a row whose cells do not
  ## match the columns.
  var seen = initHashSet[(string, string)]()
  for col in input.columns:
    if (col.role.len == 0) == (col.name.len == 0):
      return "a shot column needs a role or a name, not both"
    if seen.containsOrIncl((col.role, col.name)):
      return "the shot column " & col.role & col.name & " is given twice"
  for row in input.rows:
    if row.cells.len != input.columns.len:
      return "row " & $row.inputRow & " has " & $row.cells.len & " cells for " &
        $input.columns.len & " columns"

proc stage(input: ShotInput): Staging =
  ## Drops unreadable times and repeated ones (the first is kept). An input with a
  ## `shotInputProblem` raises `StoreError`.
  let why = shotInputProblem(input)
  if why.len > 0: raise newException(StoreError, why)
  result = Staging(at: initTable[int64, int]())
  for i, row in input.rows:
    if row.timeUtcUs.isNone:
      inc result.unreadable
    else:
      let t = row.timeUtcUs.get
      let first = result.at.getOrDefault(t, -1)
      if first >= 0:
        result.duplicates.add ShotDuplicate(timeUtcUs: t, firstRow: input.rows[first].inputRow,
          row: row.inputRow)
      else:
        result.at[t] = i
        result.kept.add i

func digestOf*(input: ShotInput): Hash =
  ## A hash of everything `mergeShotLog` reads from `input`: an answer made for one
  ## input does not fit another.
  var h: Hash = 0
  for f in input.fields: h = h !& ord(f)
  h = h !& input.columns.len
  for col in input.columns: h = h !& hash(col.role) !& hash(col.name)
  for row in input.rows:
    h = h !& row.inputRow !& hash(row.timeUtcUs) !& hash(row.sourceLine) !&
      hash(row.shotPoint) !& hash(row.pointIndex) !& row.valid !& hash(row.statusText) !&
      hash(row.sequence) !& hash(row.fileNumber) !& hash(row.sailLine) !&
      hash(row.sourceDepth) !& hash(row.waterDepth) !& hash(row.x) !& hash(row.y) !&
      hash(row.z) !& hash(row.uphole) !& hash(row.sourceType) !& hash(row.sourceId)
    for cell in row.cells: h = h !& hash(cell)
  !$h

proc shotRevision(db: Database): int64 =
  let st = db.prepare(ShotRevisionSql)
  doAssert st.step(), "job_meta has no row"
  st.columnInt(0)

proc storedShots(db: Database): seq[StoredShot] =
  let st = db.prepare(StoredShotsSql)
  while st.step():
    result.add StoredShot(time: st.columnInt(0), valid: st.columnInt(1) == 1)

proc planOf(input: ShotInput; s: Staging; stored: seq[StoredShot];
    revision: int64): ShotMergePlan =
  result = ShotMergePlan(digest: digestOf(input), revision: revision, stored: stored.len,
    duplicates: s.duplicates, unreadable: s.unreadable)
  var held = initHashSet[int64]()
  for shot in stored:
    held.incl shot.time
    if shot.time notin s.at: result.missing.add shot.time
  for t in s.at.keys:
    if t notin held: inc result.added

proc planShotMerge*(db: Database; input: ShotInput): ShotMergePlan =
  ## What merging `input` would do, read in one transaction; nothing is written. The
  ## first row of a repeated time is kept and the others are listed; a row whose
  ## time is none is skipped and counted. An input with a `shotInputProblem` raises
  ## `StoreError`.
  let s = stage(input)
  db.alone "planShotMerge":
    result = planOf(input, s, db.storedShots, db.shotRevision)

func answerShotPlan*(plan: ShotMergePlan; remove: bool): ShotAnswer =
  ## The answer Keep (`remove` false) or Remove to `plan`'s question, bound to the
  ## input and revision the plan was read for.
  ShotAnswer(remove: remove, digest: plan.digest, revision: plan.revision,
    missing: plan.missing)

proc bindShot(st: Statement; row: ShotRow; fields: set[ShotField]) =
  ## A field the input does not supply gets what a new row starts with.
  template putReal(f: ShotField; i: int; v: Option[float64]) =
    if f in fields: st.bindReal(i, v) else: st.bindNull(i)
  template putInt(f: ShotField; i: int; v: Option[int64]) =
    if f in fields: st.bindOptInt(i, v) else: st.bindNull(i)
  st.bindInt(1, row.timeUtcUs.get)
  putReal(sfSourceLine, 2, row.sourceLine)
  putReal(sfShotPoint, 3, row.shotPoint)
  putInt(sfPointIndex, 4, row.pointIndex)
  let status = sfStatus in fields
  st.bindInt(5, if status: int64(row.valid) else: 1)
  st.bindText(6, if status: row.statusText else: "")
  st.bindInt(7, if status: 1 else: 0)
  putInt(sfSequence, 8, row.sequence)
  putInt(sfFileNumber, 9, row.fileNumber)
  putReal(sfSailLine, 10, row.sailLine)
  putReal(sfSourceDepth, 11, row.sourceDepth)
  putReal(sfWaterDepth, 12, row.waterDepth)
  putReal(sfX, 13, row.x)
  putReal(sfY, 14, row.y)
  putReal(sfZ, 15, row.z)
  putReal(sfUphole, 16, row.uphole)
  st.bindText(17, if sfSourceType in fields: row.sourceType else: "")
  st.bindText(18, if sfSourceId in fields: row.sourceId else: "")

func upsertSql(fields: set[ShotField]): string =
  ## The upsert that writes only the supplied fields of a time already stored.
  if fields.len == 0: return UpsertShotSql & "NOTHING"
  result = UpsertShotSql & "UPDATE SET "
  var first = true
  for f in fields:
    for name in FieldColumns[f]:
      if not first: result.add ", "
      first = false
      result.add name & " = excluded." & name

proc writeShots(db: Database; input: ShotInput; s: Staging; remove: bool) =
  ## Caller holds the transaction and has checked the answer.
  db.exec ShotTempSql
  db.exec ShotColumnTempSql
  db.exec ShotCellTempSql
  let add = db.prepare(AddColumnSql)
  let find = db.prepare(ColumnIdSql)
  let col = db.prepare("INSERT INTO shot_col_in(col, column_id) VALUES(?1, ?2)")
  for c, column in input.columns:
    add.bindOptText(1, column.role)
    add.bindOptText(2, column.name)
    add.once()
    find.bindOptText(1, column.role)
    find.bindOptText(2, column.name)
    doAssert find.step(), "a shot column was not catalogued"
    let id = find.columnInt(0)
    find.reset()
    col.bindInt(1, int64(c))
    col.bindInt(2, id)
    col.once()
  let ins = db.prepare(InsertShotSql)
  let cell = db.prepare("INSERT INTO shot_cell_in(time_utc_us, col, value) VALUES(?1, ?2, ?3)")
  for i in s.kept:
    let row = input.rows[i]
    ins.bindShot(row, input.fields)
    ins.once()
    for c, value in row.cells:
      if value.len > 0:
        cell.bindInt(1, row.timeUtcUs.get)
        cell.bindInt(2, int64(c))
        cell.bindText(3, value)
        cell.once()
  if remove: db.exec RemoveMissingSql
  db.exec upsertSql(input.fields)
  db.exec DropCellsSql
  db.exec InsertCellsSql
  db.exec BumpRevisionSql
  db.exec "DROP TABLE shot_in"
  db.exec "DROP TABLE shot_col_in"
  db.exec "DROP TABLE shot_cell_in"

proc mergeShotLog*(db: Database; input: ShotInput; answer: ShotAnswer): ShotMerge =
  ## Merges `input` into the shot table in one transaction, as `answer` says. A time
  ## already stored keeps its id and its results; the supplied fields and cells are
  ## written (a supplied blank clears), the others keep their values. A new time is
  ## inserted with its results NULL; one without a supplied status is valid. With
  ## `answer.remove`, the stored times the file lacks are deleted with their cells
  ## and results; otherwise they stay.
  ##
  ## The answer must be for this input (`digestOf`), and the table must still lack
  ## the times the answer named: when the revision moved, the missing times are read
  ## again. When either fails nothing is written, `committed` is false and `plan` is
  ## the question for the table as it is. Duplicates and unreadable times are as in
  ## `planShotMerge`; a malformed input raises `StoreError` and writes nothing.
  let s = stage(input)
  db.alone "mergeShotLog":
    let stored = db.storedShots
    let revision = db.shotRevision
    let plan = planOf(input, s, stored, revision)
    let fits = plan.digest == answer.digest and
      (revision == answer.revision or plan.missing == answer.missing)
    if not fits:
      result = ShotMerge(plan: plan, duplicates: s.duplicates, unreadable: s.unreadable)
    else:
      let removing = answer.remove and plan.missing.len > 0
      result = ShotMerge(committed: true, plan: plan, added: plan.added,
        removed: if removing: plan.missing.len else: 0,
        duplicates: s.duplicates, unreadable: s.unreadable)
      db.writeShots(input, s, removing)
      result.total = plan.stored - result.removed + plan.added
      result.revision = db.shotRevision

proc clearShotTable*(db: Database) =
  ## Empties the shot table: every shot with its cells and results, and the column
  ## catalogue. Moves the shot table's revision.
  db.alone "clearShotTable":
    db.exec "DELETE FROM job_source"
    db.exec "DELETE FROM shot_column"
    db.exec BumpRevisionSql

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
  DeleteLogSql = "DELETE FROM job_source WHERE log_key = ?1"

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

proc replaceShotLog*(db: Database; logKey: string; rows: openArray[JobSourceRow]) =
  ## Replaces the rows of one shot log. A `rowN` that is gone is deleted, and its
  ## texts with it. A `rowN` that remains is updated in place (identity, valid,
  ## status, the shot-log columns and the texts). A new `rowN` is inserted. A
  ## repeated `rowN` in `rows` is refused and nothing is written. A missing or
  ## non-finite real is stored NULL. The shot table is keyed by time now: this upsert by
  ## row number fails on it.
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

# --------------------------------------------------------- receivers ---

const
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
