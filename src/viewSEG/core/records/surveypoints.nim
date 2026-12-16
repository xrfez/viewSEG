## Stores the held SPS receiver and source records on the records connection.
## A file replaces all codes of each station it names. The caller owns the
## transaction so the file, points and derived data can be committed together.

import std/[assertions, options, strutils]
import ../store/db

type
  SurveyPointKind* = enum ## The kind of held SPS record.
    spReceiver, spSource

  SurveyPoint* = object ## A parsed SPS point before coordinate placement or line mapping.
    lineName*, pointName*: string                    ## The names as read.
    line*, point*: Option[float64]                   ## Numeric fields when read as numbers.
    idx*: int = 1                                    ## The point index, defaulting to 1 for a blank field.
    code*: string                                    ## The SPS point code.
    n*: int                                          ## The record's order in its file.
    easting*, northing*, elevation*: Option[float64] ## The coordinates as read.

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
  PointColumns = "line_key,point_key,idx,code,n,line_name,point_name,line,point," &
    "easting,northing,elevation,file"

func keyText(name: string; number: Option[float64]): string =
  if number.isNone: result = name.strip
  else: result = $(number.get + 0.0)

func surveyPointKey*(point: SurveyPoint): SurveyPointKey =
  ## Uses the reader's numeric values when present and the trimmed names otherwise.
  SurveyPointKey(line: keyText(point.lineName, point.line),
    point: keyText(point.pointName, point.point), idx: point.idx, code: point.code)

proc bindStation(st: Statement; key: SurveyPointKey) =
  st.bindText(1, key.line)
  st.bindText(2, key.point)
  st.bindInt(3, key.idx)

proc bindKey(st: Statement; key: SurveyPointKey) =
  st.bindStation(key)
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

proc mergeSurveyPoints*(db: Database; kind: SurveyPointKind; file: int64;
    points: openArray[SurveyPoint]): int =
  ## Merges one file in input order and returns the number of repeated keys
  ## with different coordinates. Identical repeats keep the first record too.
  ## The caller must hold a transaction and give each import a fresh file ID.
  doAssert db.inTransaction, "mergeSurveyPoints requires a transaction"
  let table = PointTables[kind]
  let remove = db.prepare("DELETE FROM " & table &
    " WHERE line_key=?1 AND point_key=?2 AND idx=?3 AND file<>?4")
  let insert = db.prepare("INSERT INTO " & table & "(" & PointColumns & ")" &
    " VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(line_key,point_key,idx,code) DO NOTHING")
  let held = db.prepare("SELECT easting,northing,elevation FROM " & table &
    " WHERE line_key=?1 AND point_key=?2 AND idx=?3 AND code=?4")
  result = 0
  for point in points:
    let key = surveyPointKey(point)
    # The first record of the station removes the old file's entire set of codes.
    # Later records of that station only see this file's rows.
    remove.bindStation(key)
    remove.bindInt(4, file)
    discard remove.step()
    remove.reset()
    insert.bindKey(key)
    insert.bindInt(5, point.n)
    insert.bindText(6, point.lineName)
    insert.bindText(7, point.pointName)
    insert.bindReal(8, point.line, "line")
    insert.bindReal(9, point.point, "point")
    insert.bindReal(10, point.easting, "easting")
    insert.bindReal(11, point.northing, "northing")
    insert.bindReal(12, point.elevation, "elevation")
    insert.bindInt(13, file)
    discard insert.step()
    insert.reset()
    if db.changes == 0:
      held.bindKey(key)
      discard held.step()
      if held.readReal(0) != point.easting or held.readReal(1) != point.northing or
          held.readReal(2) != point.elevation:
        inc result
      held.reset()

proc surveyPointPage*(db: Database; kind: SurveyPointKind; limit: Positive;
    after = none(SurveyPointKey)): seq[HeldSurveyPoint] =
  ## Reads up to `limit` points in primary-key order, strictly after `after` if given.
  let where = if after.isSome: " WHERE (line_key,point_key,idx,code) > (?1,?2,?3,?4)" else: ""
  let st = db.prepare("SELECT " & PointColumns & " FROM " & PointTables[kind] & where &
    " ORDER BY line_key,point_key,idx,code LIMIT ?5")
  if after.isSome: st.bindKey(after.get)
  st.bindInt(5, limit)
  result = @[]
  while st.step():
    let key = SurveyPointKey(line: st.columnText(0), point: st.columnText(1),
      idx: int(st.columnInt(2)), code: st.columnText(3))
    let point = SurveyPoint(idx: key.idx, code: key.code, n: int(st.columnInt(4)),
      lineName: st.columnText(5), pointName: st.columnText(6), line: st.readReal(7),
      point: st.readReal(8), easting: st.readReal(9), northing: st.readReal(10),
      elevation: st.readReal(11))
    result.add HeldSurveyPoint(key: key, point: point, file: st.columnInt(12))

proc clearSurveyPoints*(db: Database) =
  ## Clears both kinds in the caller's transaction.
  doAssert db.inTransaction, "clearSurveyPoints requires a transaction"
  for table in PointTables:
    db.exec "DELETE FROM " & table
