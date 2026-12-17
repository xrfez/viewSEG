## Stores the held SPS receiver and source records on the records connection.
## A file replaces all codes of each station it names. The caller owns the
## transaction so the file, points and derived data can be committed together.

import std/[assertions, math, options, strutils]
import ../store/db

type
  SurveyPointKind* = enum ## The kind of held SPS record.
    spReceiver, spSource

  SurveyPoint* = object
    ## A parsed SPS point before coordinate placement or line mapping.
    lineName*, pointName*: string  ## The names as read.
    line*, point*: Option[float64] ## Numeric fields when read as numbers.
    idx*: int = 1                  ## The point index, defaulting to 1 for a blank field.
    code*: string                  ## The SPS point code.
    n*: int                        ## The record's order in its file.
    easting*, northing*, elevation*: Option[float64]
      ## The coordinates in the supplying file, before placement.

  SurveyPointKey* = object ## A held record's key within its kind, also used to resume a page.
    line*, point*: string  ## Canonical numeric text or the trimmed name.
    idx*: int              ## Point index.
    code*: string          ## Point code.

  HeldSurveyPoint* = object ## A point and its provenance in the records database.
    key*: SurveyPointKey    ## Primary key within its kind.
    point*: SurveyPoint     ## The record as read from the file.
    file*: int64            ## ID of the supplying survey file.

const
  PointTables = [spReceiver: "preplot_receiver", spSource: "preplot_source"]
  StageColumns = "line_key,point_key,idx,code,n,line_name,point_name,line,point," &
    "easting,northing,elevation"
  PointColumns = StageColumns & ",file"
  Replaced = "n=excluded.n,line_name=excluded.line_name,point_name=excluded.point_name," &
    "line=excluded.line,point=excluded.point,easting=excluded.easting," &
    "northing=excluded.northing,elevation=excluded.elevation,file=excluded.file"

func keyText(name: string; number: Option[float64]): string =
  if number.isNone: result = name.strip
  else: result = $(number.get + 0.0)

func surveyPointKey*(point: SurveyPoint): SurveyPointKey =
  ## Uses the reader's numeric values when present and the trimmed names otherwise.
  SurveyPointKey(line: keyText(point.lineName, point.line),
    point: keyText(point.pointName, point.point), idx: point.idx, code: point.code)

proc bindKey(st: Statement; key: SurveyPointKey) =
  st.bindText(1, key.line)
  st.bindText(2, key.point)
  st.bindInt(3, key.idx)
  st.bindText(4, key.code)

proc bindReal(st: Statement; i: int; v: Option[float64]; field: string) =
  if v.isSome:
    let number = v.get
    if number != number or abs(number) == Inf:
      raise newException(StoreError, "preplot " & field & " is not finite")
    st.bindFloat(i, number)
  else:
    st.bindNull(i)

proc readReal(st: Statement; i: int): Option[float64] =
  if st.columnIsNull(i): none(float64) else: some(st.columnFloat(i))

func numberText(v: Option[float64]): string =
  ## A held coordinate as Messages writes a number: blank for none, no fraction when whole.
  if v.isNone: ""
  elif v.get == trunc(v.get) and abs(v.get) < 1e15: $int64(v.get)
  else: $v.get

proc positionText(st: Statement; first: int): string =
  ## The easting, northing and elevation in columns `first` onwards, with their names.
  "(easting: " & st.readReal(first).numberText & ", northing: " &
    st.readReal(first + 1).numberText & ", elevation: " & st.readReal(first + 2).numberText & ")"

type SurveyPointMerge* = object                ## Record totals for one point kind in an import.
  added*, updated*, repeated*, conflicts*: int ## Distinct keys added or updated and repeats.
  example*: string                             ## One conflicting repeat, if the file had one.

proc mergeSurveyPoints*(db: Database; kind: SurveyPointKind; file: int64;
    points: openArray[SurveyPoint]; report: var SurveyPointMerge) =
  ## Merges one file and records the outcome in `report`. The file's records are staged; one statement writes them over
  ## the held records of the same keys, and one removes the held codes the file
  ## does not supply for the stations it names. Of a repeated key the first in the
  ## file is kept, identical repeats too. The caller must hold a transaction and
  ## give each file a fresh ID.
  doAssert db.inTransaction, "mergeSurveyPoints requires a transaction"
  let table = PointTables[kind]
  db.exec "DROP TABLE IF EXISTS temp.survey_stage"
  db.exec "CREATE TEMP TABLE survey_stage(" & StageColumns & ")"
  let stage = db.prepare("INSERT INTO temp.survey_stage VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
  for point in points:
    stage.bindKey(surveyPointKey(point))
    stage.bindInt(5, point.n)
    stage.bindText(6, point.lineName)
    stage.bindText(7, point.pointName)
    stage.bindReal(8, point.line, "line")
    stage.bindReal(9, point.point, "point")
    stage.bindReal(10, point.easting, "easting")
    stage.bindReal(11, point.northing, "northing")
    stage.bindReal(12, point.elevation, "elevation")
    discard stage.step()
    stage.reset()
  let prior = db.prepare("SELECT count(*) FROM " & table &
    " WHERE (line_key,point_key,idx,code) IN " &
    "(SELECT line_key,point_key,idx,code FROM temp.survey_stage)")
  discard prior.step()
  report.updated = int(prior.columnInt(0))
  prior.reset()
  # The staging order is the file's order: a later record of a key finds the
  # file's own first record and changes nothing.
  let write = db.prepare("INSERT INTO " & table & "(" & PointColumns & ") SELECT " &
    StageColumns & ",?1 FROM temp.survey_stage WHERE true ORDER BY rowid" &
    " ON CONFLICT(line_key,point_key,idx,code) DO UPDATE SET " & Replaced &
    " WHERE file<>excluded.file")
  write.bindInt(1, file)
  discard write.step()
  let written = db.changes
  # The codes of a named station that the file does not supply. The unary plus
  # scans the table instead of seeking each staged station, so when the file
  # replaced every held record no row passes `file<>?1` and the list is never built.
  let stale = db.prepare("DELETE FROM " & table & " WHERE file<>?1 AND" &
    " (+line_key,point_key,idx) IN (SELECT line_key,point_key,idx FROM temp.survey_stage)")
  stale.bindInt(1, file)
  discard stale.step()
  report.added = written - report.updated
  report.repeated = points.len - written
  if report.repeated > 0:
    let conflicts = db.prepare("SELECT s.line_name,s.point_name,s.n,t.n," &
      "s.easting,s.northing,s.elevation,t.easting,t.northing,t.elevation" &
      " FROM temp.survey_stage s JOIN " & table &
      " t USING(line_key,point_key,idx,code) WHERE s.easting IS NOT t.easting OR" &
      " s.northing IS NOT t.northing OR s.elevation IS NOT t.elevation")
    while conflicts.step():
      inc report.conflicts
      if report.example.len == 0:
        report.example = "station " & conflicts.columnText(0) & "/" & conflicts.columnText(1) &
          " has conflicting positions in station rows " & $conflicts.columnInt(3) & " and " &
          $conflicts.columnInt(2) & ", kept " & conflicts.positionText(7) & ", skipped " &
          conflicts.positionText(4)
  db.exec "DROP TABLE temp.survey_stage"

proc mergeSurveyPoints*(db: Database; kind: SurveyPointKind; file: int64;
    points: openArray[SurveyPoint]): int =
  ## Merges one file and returns the number of conflicting repeats.
  var report = SurveyPointMerge()
  db.mergeSurveyPoints(kind, file, points, report)
  result = report.conflicts

proc heldPoint(st: Statement): HeldSurveyPoint =
  ## The row `st` stands on, read as `PointColumns` lists them.
  let key = SurveyPointKey(line: st.columnText(0), point: st.columnText(1),
    idx: int(st.columnInt(2)), code: st.columnText(3))
  let point = SurveyPoint(idx: key.idx, code: key.code, n: int(st.columnInt(4)),
    lineName: st.columnText(5), pointName: st.columnText(6), line: st.readReal(7),
    point: st.readReal(8), easting: st.readReal(9), northing: st.readReal(10),
    elevation: st.readReal(11))
  HeldSurveyPoint(key: key, point: point, file: st.columnInt(12))

proc surveyPointPage*(db: Database; kind: SurveyPointKind; limit: Positive;
    after = none(SurveyPointKey)): seq[HeldSurveyPoint] =
  ## Reads up to `limit` points in primary-key order, strictly after `after` if given.
  let where = if after.isSome: " WHERE (line_key,point_key,idx,code) > (?1,?2,?3,?4)" else: ""
  let st = db.prepare("SELECT " & PointColumns & " FROM " & PointTables[kind] & where &
    " ORDER BY line_key,point_key,idx,code LIMIT ?5")
  if after.isSome: st.bindKey(after.get)
  st.bindInt(5, limit)
  result = @[]
  while st.step(): result.add st.heldPoint()

proc filePointPage*(db: Database; kind: SurveyPointKind; file: int64; limit: Positive;
    after = -1'i64): seq[HeldSurveyPoint] =
  ## Reads up to `limit` points that held file `file` supplies, in the file's order (`n`),
  ## after its record `after` (-1: from the first).
  let st = db.prepare("SELECT " & PointColumns & " FROM " & PointTables[kind] &
    " WHERE file=?1 AND n>?2 ORDER BY n LIMIT ?3")
  st.bindInt(1, file)
  st.bindInt(2, after)
  st.bindInt(3, limit)
  result = @[]
  while st.step(): result.add st.heldPoint()

proc clearSurveyPoints*(db: Database) =
  ## Clears both kinds in the caller's transaction.
  doAssert db.inTransaction, "clearSurveyPoints requires a transaction"
  for table in PointTables:
    db.exec "DELETE FROM " & table
