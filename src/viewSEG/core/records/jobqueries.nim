## Writes to the job tables (`schema.nim`), through an open `Database`.
##
## Each exported proc is one transaction (`BEGIN IMMEDIATE`, then `COMMIT`; an exception
## rolls it back). Do not call one from inside a transaction. The UI does not call these:
## the caller holds the connection. They write only the job tables (`job_source`,
## `shot_column`, `job_source_text`, `job_receiver`, `job_meta`) and the survey tables. They
## do not touch a source file or `meta.changeSeq` (the content change sequence).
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

import std/[algorithm, hashes, options, sequtils, sets, tables, times]
from parseSEG import initSurveyGeometry, mapLine, resolveLine
import ../store/db
import ../shotsort
import ./[jobcountrelation, jobcountstatus, surveyparts, surveypoints]
from ./queries import nsOf

export jobcountrelation, jobcountstatus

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
    sorts*: seq[CellSort]
      ## one per cell when the writer stored a key; empty, or shorter than `cells`,
      ## means those cells have no key and are read again with the map in force

  ShotInput* {.acyclic.} = object of RootObj
    ## A staged shot-log file: the typed fields and the columns of cells it supplies,
    ## and its rows in file order. A field or column it does not supply keeps its
    ## stored value on a time it holds again. A job given its address reads it and
    ## does not change it; the submitter keeps that ref until the work is back
    ## (`holdRef`).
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

  ShotValidity* = enum
    ## A shot time's state on either side of a merge.
    svAbsent = "absent" ## not in the table
    svVoid = "void"     ## in the table, not valid
    svValid = "valid"   ## in the table, valid

  ValidityChange* = object
    ## One time whose validity a merge changed: a status change, an insert or a removal.
    timeUtcUs*: int64
    before*, after*: ShotValidity

  ShotMerge* = object
    ## What `mergeShotLog` did. When `committed` is false nothing was written: the
    ## answer no longer fits the input or the table, and `plan` is the question to
    ## ask again; or, with `needCalls`, the answer fits and the merge needs these
    ## measured shots' calls (`callsFor`) to move their counts.
    committed*: bool
    needCalls*: seq[ShotFlip]
    plan*: ShotMergePlan
    added*, removed*, total*: int ## new shots, shots removed, shots in the table after
    revision*: int64 ## the shot table's revision after the commit
    changes*: seq[ValidityChange] ## ascending by time
    duplicates*: seq[ShotDuplicate]
    unreadable*: int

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

proc bindCellSort(st: Statement; i: int; key: CellSort) =
  ## Binds `key` at `i` as `sort_class`, `sort_num`, `sort_exact`. Unknown is NULL.
  if not key.known:
    st.bindNull(i)
    st.bindNull(i + 1)
    st.bindNull(i + 2)
  else:
    let kind = if key.missing: 0 elif key.number: 1 else: 2
    st.bindInt(i, int64(kind))
    if key.number: st.bindFloat(i + 1, key.value) else: st.bindNull(i + 1)
    if key.exact.len > 0: st.bindText(i + 2, key.exact) else: st.bindNull(i + 2)

proc readCellSort(st: Statement; classCol, numCol, exactCol: int): CellSort =
  ## The key in columns `classCol`, `numCol` and `exactCol`; unknown when the class
  ## is NULL.
  if st.columnIsNull(classCol): return
  result.known = true
  let kind = st.columnInt(classCol)
  if kind == 0: result.missing = true
  elif kind == 1:
    result.number = true
    if not st.columnIsNull(numCol): result.value = st.columnFloat(numCol)
    if not st.columnIsNull(exactCol): result.exact = st.columnText(exactCol)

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
  sort_class INTEGER, sort_num REAL, sort_exact TEXT,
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
INSERT INTO job_source_text(source_id, column_id, value, sort_class, sort_num, sort_exact)
SELECT s.id, c.column_id, t.value, t.sort_class, t.sort_num, t.sort_exact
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
    if row.sorts.len > 0 and row.sorts.len != row.cells.len:
      return "row " & $row.inputRow & " has " & $row.sorts.len & " sort keys for " &
        $row.cells.len & " cells"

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
    for c, cell in row.cells:
      h = h !& hash(cell)
      if c < row.sorts.len and row.sorts[c].known:
        let s = row.sorts[c]
        h = h !& hash(s.missing) !& hash(s.number) !& hash(s.value) !& hash(s.exact)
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

func validity(valid: bool): ShotValidity {.inline.} =
  if valid: svValid else: svVoid

proc changesOf(input: ShotInput; s: Staging; stored: seq[StoredShot];
    remove: bool): seq[ValidityChange] =
  ## Each time whose validity the merge changes. A time the file does not supply a
  ## status for keeps its validity; a new one without a status is valid.
  let status = sfStatus in input.fields
  var held = initHashSet[int64]()
  for shot in stored:
    held.incl shot.time
    let i = s.at.getOrDefault(shot.time, -1)
    if i < 0:
      if remove:
        result.add ValidityChange(timeUtcUs: shot.time, before: validity(shot.valid),
          after: svAbsent)
    elif status and (input.rows[i].valid == 1) != shot.valid:
      result.add ValidityChange(timeUtcUs: shot.time, before: validity(shot.valid),
        after: validity(input.rows[i].valid == 1))
  for t, i in s.at:
    if t notin held:
      result.add ValidityChange(timeUtcUs: t, before: svAbsent,
        after: validity(not status or input.rows[i].valid == 1))
  result.sort(proc (a, b: ValidityChange): int = cmp(a.timeUtcUs, b.timeUtcUs))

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
  let cell = db.prepare("INSERT INTO shot_cell_in(time_utc_us, col, value, " &
    "sort_class, sort_num, sort_exact) VALUES(?1, ?2, ?3, ?4, ?5, ?6)")
  for i in s.kept:
    let row = input.rows[i]
    ins.bindShot(row, input.fields)
    ins.once()
    for c, value in row.cells:
      if value.len > 0:
        cell.bindInt(1, row.timeUtcUs.get)
        cell.bindInt(2, int64(c))
        cell.bindText(3, value)
        let key = if c < row.sorts.len: row.sorts[c] else: CellSort()
        cell.bindCellSort(4, key)
        cell.once()
  if remove: db.exec RemoveMissingSql
  db.exec upsertSql(input.fields)
  db.exec DropCellsSql
  db.exec InsertCellsSql
  db.exec BumpRevisionSql
  db.exec "DROP TABLE shot_in"
  db.exec "DROP TABLE shot_col_in"
  db.exec "DROP TABLE shot_cell_in"

func movesOf(changes: openArray[ValidityChange]): seq[StatusMove] =
  for c in changes:
    result.add StatusMove(time: c.timeUtcUs, wasValid: c.before == svValid,
      isValid: c.after == svValid)

proc mergeShotLog*(db: Database; input: ShotInput; answer: ShotAnswer;
    calls = ShotCallSet()): ShotMerge =
  ## Merges `input` into the shot table in one transaction, as `answer` says. A time
  ## already stored keeps its id and its results; the supplied fields and cells are
  ## written (a supplied blank clears), the others keep their values. A new time is
  ## inserted with its results NULL; one without a supplied status is valid. With
  ## `answer.remove`, the stored times the file lacks are deleted with their cells
  ## and results; otherwise they stay. `changes` lists, from the same transaction,
  ## each time whose validity the commit changed: a supplied status that differs, an
  ## insert, a removal. A new shot never takes a removed one's results: it is a new row.
  ## A measured shot whose validity the merge changes is moved on the R rows and the
  ## fold in the same transaction (`applyFlips`), with its calls from `calls`; when
  ## `calls` lacks one, nothing is written and `needCalls` names them.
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
      let changes = changesOf(input, s, stored, removing)
      let flips = db.flipsOf(movesOf(changes))
      let lacking = missingCalls(flips, calls)
      if lacking.len > 0:
        result = ShotMerge(plan: plan, needCalls: lacking, duplicates: s.duplicates,
          unreadable: s.unreadable)
      else:
        result = ShotMerge(committed: true, plan: plan, added: plan.added,
          removed: if removing: plan.missing.len else: 0, changes: changes,
          duplicates: s.duplicates, unreadable: s.unreadable)
        db.applyFlips(flips, calls)
        db.writeShots(input, s, removing)
        result.total = plan.stored - result.removed + plan.added
        result.revision = db.shotRevision

proc clearShotTable*(db: Database) =
  ## Empties the shot table: every shot with its cells and results, and the column
  ## catalogue. Moves the shot table's revision. No shot counts any more, so the R
  ## rows, the fold and the files those counts came from drop what the shots gave
  ## them (`dropShotCredit`).
  db.alone "clearShotTable":
    db.dropShotCredit()
    db.exec "DELETE FROM job_source"
    db.exec "DELETE FROM shot_column"
    db.exec BumpRevisionSql

type
  StoredShotTable* = object
    ## The whole shot table at one revision, read in one transaction
    ## (`readShotTable`): one row per shot, ascending by time. Each row's `cells` hold
    ## one value per catalogued column ("" when the shot has none); `inputRow` is 0.
    ## A row's typed fields are as stored: a field no file supplied is none, "" or 1.
    revision*: int64
    columns*: seq[ShotColumn] ## the catalogue, by id
    columnIds*: seq[int64] ## `shot_column.id` of each of `columns`
    ids*: seq[int64] ## `job_source.id` of each of `rows`: a shot's stable id
    rows*: seq[ShotRow]

const
  ReadShotsSql = """
SELECT id, time_utc_us, source_line, shot_point, point_index, valid, status_text,
  sequence, file_number, sail_line, source_depth, water_depth, x, y, z, uphole,
  source_type, source_id
FROM job_source ORDER BY time_utc_us"""
  ReadColumnsSql = "SELECT id, role, name FROM shot_column ORDER BY id"
  ReadCellsSql = "SELECT source_id, column_id, value, sort_class, sort_num, sort_exact " &
    "FROM job_source_text ORDER BY source_id, column_id"

proc optReal(st: Statement; i: int): Option[float64] {.inline.} =
  if st.columnIsNull(i): none(float64) else: some(st.columnFloat(i))

proc optInt(st: Statement; i: int): Option[int64] {.inline.} =
  if st.columnIsNull(i): none(int64) else: some(st.columnInt(i))

proc optText(st: Statement; i: int): string {.inline.} =
  if st.columnIsNull(i): "" else: st.columnText(i)

proc readShotTable*(db: Database): StoredShotTable =
  ## The shot table, its column catalogue and every cell, read in one transaction so
  ## that all three are of one revision. Rows are ascending by time.
  db.alone "readShotTable":
    result.revision = db.shotRevision
    var colAt = initTable[int64, int]()
    let cols = db.prepare(ReadColumnsSql)
    while cols.step():
      colAt[cols.columnInt(0)] = result.columns.len
      result.columnIds.add cols.columnInt(0)
      result.columns.add ShotColumn(role: cols.optText(1), name: cols.optText(2))
    var rowAt = initTable[int64, int]()
    let st = db.prepare(ReadShotsSql)
    while st.step():
      let id = st.columnInt(0)
      rowAt[id] = result.rows.len
      result.ids.add id
      result.rows.add ShotRow(timeUtcUs: some(st.columnInt(1)),
        sourceLine: st.optReal(2), shotPoint: st.optReal(3), pointIndex: st.optInt(4),
        valid: (if st.columnInt(5) == 1: 1 else: 0), statusText: st.optText(6),
        sequence: st.optInt(7), fileNumber: st.optInt(8), sailLine: st.optReal(9),
        sourceDepth: st.optReal(10), waterDepth: st.optReal(11), x: st.optReal(12),
        y: st.optReal(13), z: st.optReal(14), uphole: st.optReal(15),
        sourceType: st.optText(16), sourceId: st.optText(17),
        cells: newSeq[string](result.columns.len),
        sorts: newSeq[CellSort](result.columns.len))
    # cells come by (source_id, column_id), the key's order: a shot's cells are one
    # run, so its row is looked up once per shot, not once per cell
    let cells = db.prepare(ReadCellsSql)
    var (id, r) = (int64(-1), -1)
    while cells.step():
      let at = cells.columnInt(0)
      if at != id:
        id = at
        r = rowAt.getOrDefault(at, -1)
      let c = colAt.getOrDefault(cells.columnInt(1), -1)
      if r >= 0 and c >= 0:
        result.rows[r].cells[c] = cells.columnText(2)
        result.rows[r].sorts[c] = cells.readCellSort(3, 4, 5)

type
  ShotEdit* = object
    ## One cell of one shot, as an edit writes it (`editShotCell`): the cell's text
    ## and, for a system column, the typed field it carries, read from that text. The
    ## time is not a field: an edit cannot move a shot to another time.
    shot*: int64 ## `job_source.id`
    column*: ShotColumn ## catalogued if it is not yet
    value*: string ## the cell; "" clears it
    fields*: set[ShotField] ## at most one: the field `value` carries; none for a user column
    typed*: ShotRow ## that field's value, as an import gives it
    sort*: CellSort ## how `value` sorts, from the map that wrote it; unknown parses again

  ShotEdited* = object
    ## What `editShotCell` did. When `done` is false nothing was written: the shot is
    ## no longer in the table, or (`needCalls`) its status change needs the shot's
    ## calls (`callsFor`) to move its counts.
    done*: bool
    needCalls*: seq[ShotFlip]
    columnId*: int64 ## the column's `shot_column.id`
    revision*: int64 ## the shot table's revision after the edit

const
  ShotExistsSql = "SELECT 1 FROM job_source WHERE id = ?1"
  DropCellSql = "DELETE FROM job_source_text WHERE source_id = ?1 AND column_id = ?2"
  PutCellSql = """
INSERT INTO job_source_text(source_id, column_id, value, sort_class, sort_num, sort_exact)
VALUES(?1, ?2, ?3, ?4, ?5, ?6)
ON CONFLICT(source_id, column_id) DO UPDATE SET
  value = excluded.value, sort_class = excluded.sort_class,
  sort_num = excluded.sort_num, sort_exact = excluded.sort_exact"""

func shotEditProblem*(edit: ShotEdit): string =
  ## Why `edit` cannot be written, in words; "" when it can: a column with both or
  ## neither of a role and a name, or more than one field.
  if (edit.column.role.len == 0) == (edit.column.name.len == 0):
    "a shot column needs a role or a name, not both"
  elif edit.fields.len > 1:
    "an edit writes one cell and at most one field"
  else:
    ""

proc editShotCell*(db: Database; edit: ShotEdit; calls = ShotCallSet()): ShotEdited =
  ## Writes one cell of one shot and the typed field it carries together, in one
  ## transaction, and moves the shot table's revision. A blank `value` removes the
  ## cell; a field the edit carries is written as `typed` holds it (none is NULL),
  ## with its validity for a status. The shot keeps its id, time and results. When
  ## the shot is gone nothing is written and `done` is false. A status edit that
  ## changes a measured shot's validity moves it on the R rows and the fold in the
  ## same transaction (`applyFlips`), with its calls from `calls`; when `calls` lacks
  ## them nothing is written and `needCalls` names the shot. An edit with a
  ## `shotEditProblem` raises `StoreError` and writes nothing.
  let why = shotEditProblem(edit)
  if why.len > 0: raise newException(StoreError, why)
  db.alone "editShotCell":
    let exists = db.prepare(ShotExistsSql)
    exists.bindInt(1, edit.shot)
    let found = exists.step()
    exists.reset() # an open read would keep the temporary table below from going
    var flips: seq[ShotFlip] = @[]
    if found and sfStatus in edit.fields:
      let was = db.prepare("SELECT time_utc_us, valid FROM job_source WHERE id = ?1")
      was.bindInt(1, edit.shot)
      doAssert was.step()
      let move = StatusMove(time: was.columnInt(0), wasValid: was.columnInt(1) == 1,
        isValid: edit.typed.valid == 1)
      was.reset()
      flips = db.flipsOf([move])
    let lacking = missingCalls(flips, calls)
    if lacking.len > 0:
      result = ShotEdited(needCalls: lacking)
    elif found:
      db.applyFlips(flips, calls)
      let add = db.prepare(AddColumnSql)
      add.bindOptText(1, edit.column.role)
      add.bindOptText(2, edit.column.name)
      add.once()
      let find = db.prepare(ColumnIdSql)
      find.bindOptText(1, edit.column.role)
      find.bindOptText(2, edit.column.name)
      doAssert find.step(), "a shot column was not catalogued"
      result = ShotEdited(done: true, columnId: find.columnInt(0))
      find.reset()
      let cell = db.prepare(if edit.value.len == 0: DropCellSql else: PutCellSql)
      cell.bindInt(1, edit.shot)
      cell.bindInt(2, result.columnId)
      if edit.value.len > 0:
        cell.bindText(3, edit.value)
        cell.bindCellSort(4, edit.sort)
      cell.once()
      if edit.fields.len > 0:
        var sets: seq[string] = @[]
        for f in edit.fields:
          for name in FieldColumns[f]: sets.add name & " = excluded." & name
        # the shot's row again through the upsert, so one binder writes every field
        db.exec ShotTempSql
        let ins = db.prepare(InsertShotSql)
        var row = edit.typed
        let time = db.prepare("SELECT time_utc_us FROM job_source WHERE id = ?1")
        time.bindInt(1, edit.shot)
        doAssert time.step()
        row.timeUtcUs = some(time.columnInt(0))
        time.reset()
        ins.bindShot(row, edit.fields)
        ins.once()
        db.exec upsertSql(edit.fields)
        db.exec "DROP TABLE shot_in"
      db.exec BumpRevisionSql
      result.revision = db.shotRevision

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
    ## A station's placed coordinates for the job tables and its backing record.
    line*: float64               ## Survey line number in the station key.
    point*: float64              ## Point number on that line.
    easting*: Option[float64]    ## Placed easting, when available.
    northing*: Option[float64]   ## Placed northing, when available.
    elevation*: Option[float64]  ## Station elevation, when available.
    ordinal*: int                ## One-based station record in the input file, or 0 if unknown.
    record*: Option[SurveyPoint] ## The SPS record supplied by the reader, when available.
    fileName*: string            ## The supplying survey file's name, when available.

  SurveyPreplot* = object of RootObj
    ## A supplied kind contributes points to merge and may replace derived membership.
    supplied*: set[PreplotKind]
      ## Kinds supplied by the import, including empty files.
    stations*: array[PreplotKind, seq[PreplotStation]] ## Input records in file order per kind.
    csvReceiversSupplied*: bool
      ## An explicit receiver CSV was supplied, even if empty.
    csvReceivers*: seq[JobReceiverRow]
      ## Receiver membership supplied by CSV tables.

func hasReceiverStations*(preplot: SurveyPreplot): bool =
  ## Whether the fill replaces receiver membership. A CSV with a kind column
  ## supplies it when it has receiver rows.
  ppReceiver in preplot.supplied or preplot.csvReceiversSupplied or preplot.csvReceivers.len > 0

func surveyPoint*(row: PreplotStation): SurveyPoint =
  ## Returns the supplied SPS record or the numeric station from a caller with
  ## derived positions alone.
  if row.record.isSome: result = row.record.get
  else:
    result = SurveyPoint(line: some(row.line), point: some(row.point), n: row.ordinal,
      easting: row.easting, northing: row.northing, elevation: row.elevation)

proc writePreplot(db: Database; data: SurveyPreplot) =
  var files = initOrderedTable[string, array[PreplotKind, seq[SurveyPoint]]]()
  for kind in data.supplied:
    for row in data.stations[kind]:
      files.mgetOrPut(row.fileName, default(array[PreplotKind, seq[SurveyPoint]]))[kind]
        .add row.surveyPoint
  let addFile = db.prepare("INSERT INTO survey_file(state,kind,contents,name,path,imported_at," &
    "choices) VALUES(1,'sps',?,?,'',?,'')")
  let importedAt = nsOf(getTime())
  for name, points in files.pairs:
    var contents = ""
    if points[ppReceiver].len > 0: contents.add 'R'
    if points[ppSource].len > 0: contents.add 'S'
    addFile.bindText(1, contents)
    addFile.bindText(2, name)
    addFile.bindInt(3, importedAt)
    addFile.once()
    let file = db.lastInsertRowId
    discard db.mergeSurveyPoints(spReceiver, file, points[ppReceiver])
    discard db.mergeSurveyPoints(spSource, file, points[ppSource])

type
  IncomingSurvey* = object                            ## Parsed records and staged packed parts of one file.
    id*: int64                                        ## The corresponding unpublished file row.
    draft*: SurveyFileDraft                           ## Metadata completed at publication.
    points*: array[SurveyPointKind, seq[SurveyPoint]] ## As-read station records.

  SurveyCommit* = object               ## Changes published with the derived job rows.
    files*: seq[IncomingSurvey]        ## Incoming files in selection order.
    replace*: set[SurveyPartKind]      ## Packed domains replaced by these files.
    lineNames*: seq[(string, float64)] ## Resolves held receiver line names for job results.
    trailingDigits*: bool              ## Resolve an unmapped line by its trailing digits.
    overwrite*: bool                   ## Replace the entire held survey.

  SurveyCommitReport* = object                              ## Outcome of publishing the held records.
    added*, updated*, retained*, repeated*, conflicts*: int ## Point record totals.
    omitted*: int                                           ## Retained stations from the same originals.
    examples*: seq[string]                                  ## Example conflicts by file and kind.
    removed*: seq[string]                                   ## Files that no longer supply records.

proc publishSurvey(db: Database; commit: SurveyCommit): SurveyCommitReport =
  db.exec "DROP TABLE IF EXISTS temp.survey_suppliers"
  db.exec """
    CREATE TEMP TABLE survey_suppliers AS
    SELECT file FROM preplot_receiver UNION SELECT file FROM preplot_source
    UNION SELECT file FROM survey_part JOIN survey_file ON id=file WHERE state=1
    """
  if commit.overwrite:
    db.clearSurveyPoints()
    db.exec "DELETE FROM survey_part WHERE file IN (SELECT id FROM survey_file WHERE state=1)"
    db.exec "DELETE FROM survey_file WHERE state=1 AND id NOT IN (SELECT file FROM survey_suppliers)"
  for kind in commit.replace:
    db.clearSurveyParts(kind)
  var supplied: seq[int64] = @[]
  for file in commit.files:
    db.finishSurveyDraft(file.id, file.draft)
    if 'O' in file.draft.contents: db.clearSurveyParts(spO)
    for kind, points in file.points:
      if points.len > 0:
        var report = SurveyPointMerge()
        db.mergeSurveyPoints(kind, file.id, points, report)
        result.added += report.added
        result.updated += report.updated
        result.repeated += report.repeated
        result.conflicts += report.conflicts
        if report.example.len > 0: result.examples.add file.draft.name & " " & report.example
    if file.draft.format == sfP1:
      # Supersede an earlier read of this P1 original when it no longer supplies source rows.
      let earlier = db.prepare("""
        DELETE FROM survey_file WHERE state=1 AND kind='p1' AND path=?
        AND id NOT IN (SELECT file FROM preplot_source)
        """)
      earlier.bindText(1, file.draft.path)
      discard earlier.step()
    # A new read of the same header-only original supersedes its earlier description.
    let same = db.prepare("""
      DELETE FROM survey_file WHERE state=1 AND path=? AND id NOT IN
      (SELECT file FROM survey_suppliers)
      AND id NOT IN (SELECT file FROM preplot_receiver UNION SELECT file FROM preplot_source
        UNION SELECT file FROM survey_part)
      """)
    same.bindText(1, file.draft.path)
    discard same.step()
    db.holdSurveyFile(file.id)
    if file.draft.format == sfP1 or file.points.anyIt(it.len > 0) or
        file.draft.contents.anyIt(it in {'X', 'O'}):
      supplied.add file.id
  let mark = db.prepare("INSERT INTO survey_suppliers VALUES (?)")
  for id in supplied:
    mark.bindInt(1, id)
    mark.once()
  db.exec """
    CREATE TEMP TABLE survey_active AS
    SELECT file,kind,sum(records) AS records FROM (
      SELECT file,'R' AS kind,count(*) AS records FROM preplot_receiver GROUP BY file
      UNION ALL SELECT file,'S',count(*) FROM preplot_source GROUP BY file
      UNION ALL SELECT file,CASE survey_part.kind WHEN 'x' THEN 'X' WHEN 'o' THEN 'O' ELSE 'S' END,0
        FROM survey_part JOIN survey_file ON id=file WHERE state=1 GROUP BY file,2
    ) GROUP BY file,kind
    """
  db.exec "CREATE INDEX temp.survey_active_file ON survey_active(file)"
  let gone = db.prepare("""
    DELETE FROM survey_file WHERE id IN (SELECT file FROM survey_suppliers)
    AND id NOT IN (SELECT file FROM survey_active) RETURNING name
    """)
  while gone.step(): result.removed.add gone.columnText(0)
  db.exec """
    UPDATE survey_file SET contents=(SELECT group_concat(kind,'') FROM survey_active WHERE file=id)
    WHERE id IN (SELECT file FROM survey_suppliers)
    """
  let held = db.prepare("SELECT coalesce(sum(records),0) FROM survey_active")
  discard held.step()
  result.retained = int(held.columnInt(0))
  held.reset()
  let incomingCount = db.prepare("SELECT coalesce(sum(records),0) FROM survey_active WHERE file=?")
  for id in supplied:
    incomingCount.bindInt(1, id)
    discard incomingCount.step()
    result.retained -= int(incomingCount.columnInt(0))
    incomingCount.reset()
  # A merge changes a named station's supplier on all its records. Older suppliers
  # with the same path still own the omitted stations, each counted once across codes.
  let omitted = db.prepare("""
    WITH earlier AS (SELECT id FROM survey_file WHERE state=1 AND path=? AND id<?)
    SELECT count(*) FROM (
      SELECT 1 FROM preplot_receiver WHERE file IN (SELECT id FROM earlier)
        GROUP BY line_key,point_key,idx
      UNION ALL
      SELECT 1 FROM preplot_source WHERE file IN (SELECT id FROM earlier)
        GROUP BY line_key,point_key,idx
    )
    """)
  for file in commit.files:
    omitted.bindText(1, file.draft.path)
    omitted.bindInt(2, file.id)
    discard omitted.step()
    result.omitted += int(omitted.columnInt(0))
    omitted.reset()
  db.exec "DROP TABLE temp.survey_active"
  db.exec "DROP TABLE temp.survey_suppliers"

proc heldReceiverRows(db: Database; commit: SurveyCommit; rows: openArray[JobReceiverRow];
    hasReceiverTemplate: bool): seq[JobReceiverRow] =
  var naming = initSurveyGeometry()
  naming.trailingDigits = commit.trailingDigits
  for (name, line) in commit.lineNames: naming.mapLine(name, line)
  var counts = initTable[(float64, float64), Option[int64]]()
  for row in rows: counts[(row.line, row.point)] = row.templateSources
  let absent = if hasReceiverTemplate: some(0'i64) else: none(int64)
  var seen = initHashSet[(float64, float64)]()
  let stations = db.prepare("SELECT DISTINCT line_name,line,point FROM preplot_receiver " &
    "WHERE point IS NOT NULL")
  while stations.step():
    let rawLine = if stations.columnIsNull(1): NaN else: stations.columnFloat(1)
    let line = naming.resolveLine(stations.columnText(0), rawLine)
    if line.isSome:
      let key = (line.get, stations.columnFloat(2))
      if not seen.containsOrIncl(key):
        result.add JobReceiverRow(line: key[0], point: key[1],
          templateSources: counts.getOrDefault(key, absent))

proc writeSurveyResults(db: Database; rows: openArray[JobReceiverRow];
    totals: openArray[TemplateReceivers]; hasTemplate, keep, replaceReceivers,
    hasReceiverTemplate: bool) =
  if replaceReceivers:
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

proc commitSurvey*(db: Database; commit: SurveyCommit; rows: openArray[JobReceiverRow];
    totals: openArray[TemplateReceivers]; hasTemplate, hasReceiverTemplate, keep: bool;
    relations: RelationChange): SurveyCommitReport =
  ## Publishes points, parts and job rows atomically. Receiver membership is
  ## built from the merged points while the same transaction still owns them.
  db.alone "commitSurvey":
    result = db.publishSurvey(commit)
    db.chargeRelations(relations)
    let replace = commit.overwrite or commit.files.anyIt('R' in it.draft.contents)
    let members = if replace: db.heldReceiverRows(commit, rows, hasReceiverTemplate) else: @rows
    db.writeSurveyResults(members, totals, hasTemplate, keep, replace, hasReceiverTemplate)

proc replaceSurvey*(db: Database; rows: openArray[JobReceiverRow];
    totals: openArray[TemplateReceivers]; hasTemplate: bool; keep = false;
    preplot = none(SurveyPreplot); hasReceiverTemplate = false;
    relations = RelationChange(); parts = SurveyPartCommit()) =
  ## Replaces the receiver stations and sets `template_receivers` in one transaction.
  ## In the same transaction, an accepted relation change (`relations`) charges the
  ## stored counts' errors before the new totals are written (`chargeRelations`).
  ## Replaces the specified packed kinds and publishes incoming files in that transaction.
  ## Merges each supplied file's points in the same transaction, keeping the first
  ## record of each station, index and code in that file. Every supplied number must
  ## be finite. Without R or CSV receiver membership, the import can change counts
  ## on existing receivers.
  ## The receiver replace is `replaceReceivers`; the totals are `setTemplateReceivers`.
  ## In a partial fill, `hasReceiverTemplate` resets all existing receiver counts
  ## to zero before setting those supplied in `rows`. With no O counts, `keep`
  ## preserves stored counts, and a partial fill with `keep` false clears them.
  ## A non-finite line or point in either list is refused
  ## and nothing is written. Does not write `loaded_*`, a fault, component or
  ## `content_id` column, nor an error but those `chargeRelations` charges.
  for row in rows:
    needFinite("replaceSurvey: line", row.line)
    needFinite("replaceSurvey: point", row.point)
  if hasTemplate:
    for total in totals:
      needFinite("replaceSurvey: template line", total.line)
      needFinite("replaceSurvey: template point", total.point)
  db.alone "replaceSurvey":
    db.chargeRelations(relations)
    if preplot.isSome: db.writePreplot(preplot.get)
    db.writeSurveyResults(rows, totals, hasTemplate, keep,
      preplot.isNone or preplot.get.hasReceiverStations, hasReceiverTemplate)
    for kind in parts.replace:
      db.clearSurveyParts(kind)
    for file in parts.files:
      db.holdSurveyFile(file)

proc clearSurveyRows*(db: Database) =
  ## Empties held points, survey files and receiver results. Shot rows stay and
  ## their template receiver counts become NULL.
  db.alone "clearSurveyRows":
    db.clearSurveyPoints()
    db.exec "DELETE FROM survey_file"
    db.exec ClearReceiversSql
    db.exec ClearTemplateSql
