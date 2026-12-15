## The values a shot log is described by: the delimiter, column roles, clock
## and length unit, the column map (`ShotLogMap`), a typed `Shot`, the problems a
## log can raise (`ShotProblem`), and the text of a typed field. Plain data and
## its formatting; the parsing and the `ShotLog` itself live in `core/shotlog`,
## which re-exports every name here.

import std/[math, options, strutils]

const
  ProblemCap* = 100
    ## problems kept, with row and column; `count` still grows past this
  DefaultSentinels* = [
    "-999.9", "-999.99", "-999.999", "-999", "-9999", "-9999.0", "-99999"]
    ## values `initShotLogMap` treats as missing, besides a blank cell

type
  Delimiter* = enum
    dlComma = "comma"
    dlTab = "tab"
    dlSemicolon = "semicolon"
    dlSpaces = "spaces"

  ColumnRole* = enum
    ## What a column of a shot log means. `$` and `label` are the words the
    ## Columns dialog shows. Every role from `crTime` to `crUphole` is a
    ## system column that code refers to by role (one column each); `crText`
    ## is a user defined column, which has a name of its own
    ## (`ShotLogMap.names`).
    crIgnored = "Ignore"
    crTime = "Time (UTC)"
    crGpsMicros = "GPSTB"
    crSequence = "SEQ"
    crFileNumber = "FFID"
    crStatus = "Status"
    crSailLine = "SailLine"
    crSourceLine = "SourceLine"
    crShotPoint = "SourcePoint"
    crPointIndex = "Index"
    crSourceDepth = "Depth"
    crWaterDepth = "Water Depth"
    crX = "X"
    crY = "Y"
    crZ = "Z"
    crSourceType = "SourceType"
    crSourceId = "SourceID"
    crUphole = "Uphole"
    crText = "User defined"

  TimeClock* = enum
    ## The clock of the split fields and of the date-time text.
    tcUtc = "UTC"
    tcGps = "GPS"

  LengthUnit* = enum
    ## The unit note for depth and XY. Stored, not converted.
    luMetres = "metres"
    luFeet = "feet"

  ProblemKind* = enum
    pkShortRow = "short row"
    pkLongRow = "long row"
    pkBadNumber = "bad number"
    pkTimeDisagree = "time disagreement"
    pkTimeBackward = "time going backwards"
    pkDuplicateShot = "duplicate shot"
    pkDuplicateFile = "duplicate file number"
    pkTooLong = "too long"
    pkNoTime = "no time"

  TimeSplit* = enum
    ## Whether a log's time was found spread over several columns, which are
    ## not read: `tsFound` by `guessMap`, `tsOld` in a project saved when
    ## they were.
    tsNone = ""
    tsFound = "found"
    tsOld = "old"

  ShotProblem* = object
    ## One fault in a log or in the typed view of it.
    kind*: ProblemKind
    row*: int     ## data row, 0-based; -1 when it is not a row
    col*: int     ## column, 0-based; -1 when it is not a column
    text*: string ## what is wrong, naming the values

  ProblemList* = object
    ## The first `ProblemCap` faults, and how many there were in all.
    items*: seq[ShotProblem]
    count*: int

  ShotLogMap* = object
    ## How to read a shot log. Every field can be set without `guessMap`.
    delimiter*: Delimiter
    skipLines*: int         ## physical lines before the header (or the first row)
    hasHeader*: bool
    roles*: seq[ColumnRole] ## one per column; a missing entry is `crText`
    names*: seq[string]
      ## one per column, read only where the role is `crText` (user defined):
      ## its name. Empty: the header's name, or "Column N".
    clock*: TimeClock ## a time written as a calendar date; the epoch forms are UTC
    timeSplit*: TimeSplit
      ## the log's time is spread over several columns, which are not read
    dateTimePattern*: string
      ## How the cell of the one `crTime` column reads as a time: `yyyy` (four
      ## digits), `yy` (two), `ddd` (day of year), `mo` (month), `dd` (day of
      ## month), `hh`, `mi` (minute), `ss`, `f` (the digits of a fraction of a
      ## second, after a `.` or a `,`), `u` (whole microseconds) and any other
      ## character as written, as in `yyyy-mo-dd hh:mi:ss.ffffff`; a trailing
      ## `Z` is accepted; or `epoch seconds` or `epoch microseconds`. `mm` is
      ## not a token. Empty: the form is detected from the sampled rows, and
      ## when it cannot be decided no time is read from the column.
    sentinels*: seq[string] ## cell text that means missing, besides a blank
    decimalComma*: bool
      ## When set, a comma in a numeric cell is the decimal point. Default
      ## false. `guessMap` sets it only when the delimiter is not a comma and
      ## number columns use `digits,digits` rather than `digits.digits`.
    lengthUnit*: LengthUnit

  Shot* = object
    ## Typed values of one row. An integer is `none` when missing or a
    ## sentinel; a float is NaN. `timeUtcUs` is the one instant, UTC
    ## microseconds since 1970: GPSTB's when GPSTB is chosen (`none` where its
    ## cell does not read), else Time (UTC)'s.
    ## A column mapped to Ignore is not here at all.
    sequence*: Option[int64]
    fileNumber*: Option[int64]
    status*: string
    sailLine*: float64
    sourceLine*: float64
    shotPoint*: float64
    pointIndex*: Option[int64]
    timeUtcUs*: Option[int64]
    sourceDepth*: float64
    waterDepth*: float64
    x*: float64
    y*: float64
    z*: float64
    sourceType*: string
    sourceId*: string
    uphole*: float64 ## the uphole time in ms; NaN when absent
    texts*: seq[string] ## user defined columns, in column order

  DroppedRow* = object
    ## A data row the shot table does not take: it has no time, or an earlier
    ## row has the same time.
    row*: int32 ## the data row, 0-based
    first*: int32 ## the earlier row with its time; -1 when it has none

  VerbatimCell* = object
    ## A cell of a system column whose text is not `fieldText` of the row's
    ## typed field ("1000.0", "007", a sentinel, a text that does not read).
    row*: int32 ## the data row, 0-based
    role*: ColumnRole
    text*: string

  ShotView* = object
    ## `shots`: one entry per data row, and every fault of the log and of
    ## the typed reading.
    rows*: seq[Shot]
    problems*: ProblemList
    byTime*: seq[int32]
      ## the rows the shot table takes (the first row of each time), ascending
      ## by time
    dropped*: seq[DroppedRow] ## every other row, ascending by row
    verbatim*: seq[VerbatimCell]
      ## the cells whose text the typed fields do not give back, ascending by row


const FieldRoles* = {low(ColumnRole) .. high(ColumnRole)} -
  {crIgnored, crTime, crGpsMicros, crText}
  ## the system columns a `Shot` holds as a typed field of its own

func numberText*(x: float64): string =
  ## A typed number as text: no decimals when it is whole, at most six otherwise;
  ## "" when it is missing (NaN or infinite).
  if x != x or abs(x) == Inf: return ""
  if x == trunc(x) and abs(x) <= 9.0e15: return $int64(x)
  result = formatFloat(x, ffDecimal, 6)
  while result.len > 1 and result[^1] == '0': result.setLen(result.len - 1)
  if result.len > 0 and result[^1] == '.': result.setLen(result.len - 1)

func fieldText*(shot: Shot; role: ColumnRole): string =
  ## The typed field of `role` (one of `FieldRoles`) as text; "" when it is
  ## missing, and for any other role.
  template whole(v: Option[int64]): string =
    if v.isSome: $v.get else: ""
  case role
  of crSequence: whole(shot.sequence)
  of crFileNumber: whole(shot.fileNumber)
  of crStatus: shot.status
  of crSailLine: numberText(shot.sailLine)
  of crSourceLine: numberText(shot.sourceLine)
  of crShotPoint: numberText(shot.shotPoint)
  of crPointIndex: whole(shot.pointIndex)
  of crSourceDepth: numberText(shot.sourceDepth)
  of crWaterDepth: numberText(shot.waterDepth)
  of crX: numberText(shot.x)
  of crY: numberText(shot.y)
  of crZ: numberText(shot.z)
  of crSourceType: shot.sourceType
  of crSourceId: shot.sourceId
  of crUphole: numberText(shot.uphole)
  of crText, crIgnored, crTime, crGpsMicros: ""

func label*(role: ColumnRole): string {.inline.} =
  ## The plain words a later column map shows for `role`.
  $role

func initShotLogMap*(): ShotLogMap =
  ## A comma log with a header, UTC times, metres, and `DefaultSentinels`.
  result = ShotLogMap(delimiter: dlComma, hasHeader: true, clock: tcUtc,
    lengthUnit: luMetres)
  result.sentinels = @DefaultSentinels
