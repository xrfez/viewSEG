## Station moves and trace rules in the project's records database (`schema`).
##
## One write replaces both lists, in one transaction: the child notch rows, then
## the rules, then the moves, then the rows of the lists given. `n` is 0 ..
## len-1 in the order `add` and `put` keep. A read rebuilds the lists through
## those, and raises when a row was stored twice, `n` is not that dense order,
## an ordinal or an index is not one the program stores, or a row count is past
## the cap. It does not cap a row the database holds within the cap.
##
## Ordinals are the enum order, stored as INTEGER. Reordering an enum changes a
## database; the numbers are:
##   RuleKind: reversed 0, killed 1, excluded 2, filter 3
##   FilterPlace: after 0, instead 1
##   DcRemoval: none 0, mean 1, mean and trend 2
##   PassBand: none 0, low-cut 1, high-cut 2, band-pass 3
## A notch's `on` is `on_notch` (it defaults to on). `raw` and `aux` are the
## filter's. Time is a REAL of POSIX seconds. `has_from` and `has_elev` are 0
## or 1; `from_s` and `elev` are NULL when the flag is 0, because NULL cannot
## mean "absent" and a number at once. A rule that is not a filter stores the
## bounded defaults of an own filter and no notches. An `always` rule stores
## `from_s` 0.

import std/[math, options, tables]
import parseSEG
import ../filesystem
import ../store/db
import ../[processing, stationindex, stationmoves, tracerules]
import ./schema

const
  ReadPastCap = high(int)
    ## `add` and `put` take this so a stored row within the cap is not dropped
  MoveCols = "n, line, point, idx, has_from, from_s, x, y, has_elev, elev, note"
  RuleCols = "n, line, point, idx, component, kind, on_rule, always, from_s, " &
    "place, dc, band, f1, f2, f3, f4, raw, aux"
  NotchCols = "rule_n, n, hz, width_hz, harmonics, on_notch"

func finite(x: float64): bool {.inline.} =
  classify(x) in {fcNormal, fcSubnormal, fcZero, fcNegZero}

proc fail(text: string) {.noinline.} =
  raise newException(ValueError, text)

proc countOf(db: Database; sql: string): int =
  let st = db.prepare(sql)
  doAssert st.step(), sql
  let n = st.columnInt(0)
  if n < 0 or n > int.high.int64:
    fail "too many rows"
  n.int

proc flag(st: Statement; col: int; what: string): bool =
  if st.columnIsNull(col):
    fail what & " is missing"
  let v = st.columnInt(col)
  if v notin 0'i64 .. 1'i64:
    fail what & " is not 0 or 1"
  v == 1

proc asEnum[T: enum](v: int64; what: string): T =
  if v < int64(ord(T.low)) or v > int64(ord(T.high)):
    fail what & " is not a known value"
  T(int(v))

proc indexOf(v: int64): int16 =
  if v < int64(int16.low) or v > int64(int16.high):
    fail "a station index is out of range"
  int16(v)

proc bindFlag(st: Statement; i: int; on: bool) =
  st.bindInt(i, if on: 1'i64 else: 0'i64)

proc checkMove(move: StationMove) =
  if not finite(move.station.line) or not finite(move.station.point) or
      not finite(move.x) or not finite(move.y):
    fail "a station move is not a number"
  if move.fromTime.isSome and not keptTime(move.fromTime.get):
    fail "a station move's time is not kept"
  if move.elev.isSome and not finite(move.elev.get):
    fail "a station move's elevation is not a number"

proc checkRule(rule: TraceRule) =
  if not finite(rule.station.line) or not finite(rule.station.point):
    fail "a trace rule is not a number"
  if rule.component notin 0 .. 255:
    fail "a trace rule's component is out of range"
  if not rule.always and not keptTime(rule.fromTime):
    fail "a trace rule's time is not kept"
  if rule.kind == rkFilter:
    let spec = rule.filter.spec
    for hz in [spec.f1, spec.f2, spec.f3, spec.f4]:
      if not finite(hz):
        fail "a trace rule's filter is not a number"
    if spec.notches.len > MaxNotches:
      fail "a trace rule has too many notches"

proc writeLists*(db: Database; moves: StationMoves; rules: TraceRules) =
  ## Replaces both lists with `moves` and `rules`, one transaction. Raises when
  ## a list is past its cap or a value cannot be stored as written (a NaN is
  ## not bound: SQLite would store it as NULL).
  doAssert not db.inTransaction, "writeLists: already in a transaction"
  if moves.len > MaxStationMoves:
    fail "too many station moves"
  var filters = 0
  for i in 0 ..< rules.len:
    if rules[i].kind == rkFilter:
      inc filters
  if rules.len > MaxTraceRules:
    fail "too many trace rules"
  if filters > MaxFilterRules:
    fail "too many filter rules"
  for move in moves:
    checkMove(move)
  for i in 0 ..< rules.len:
    checkRule(rules[i])
  db.transaction:
    db.exec "DELETE FROM trace_rule_notch"
    db.exec "DELETE FROM trace_rule"
    db.exec "DELETE FROM station_move"
    let moveSt = db.prepare("INSERT INTO station_move(" & MoveCols &
      ") VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)")
    for i, move in moves.pairs:
      moveSt.reset()
      moveSt.clearBindings()
      moveSt.bindInt(1, i)
      moveSt.bindFloat(2, move.station.line)
      moveSt.bindFloat(3, move.station.point)
      moveSt.bindInt(4, move.station.index.int64)
      let hasFrom = move.fromTime.isSome
      bindFlag(moveSt, 5, hasFrom)
      if hasFrom: moveSt.bindFloat(6, move.fromTime.get) else: moveSt.bindNull(6)
      moveSt.bindFloat(7, move.x)
      moveSt.bindFloat(8, move.y)
      let hasElev = move.elev.isSome
      bindFlag(moveSt, 9, hasElev)
      if hasElev: moveSt.bindFloat(10, move.elev.get) else: moveSt.bindNull(10)
      moveSt.bindText(11, move.note)
      discard moveSt.step()
    let ruleSt = db.prepare("INSERT INTO trace_rule(" & RuleCols &
      ") VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18)")
    let notchSt = db.prepare("INSERT INTO trace_rule_notch(" & NotchCols &
      ") VALUES(?1,?2,?3,?4,?5,?6)")
    for i in 0 ..< rules.len:
      let rule = rules[i]
      let filt = if rule.kind == rkFilter: bounded(rule.filter) else: bounded(OwnFilter())
      ruleSt.reset()
      ruleSt.clearBindings()
      ruleSt.bindInt(1, i)
      ruleSt.bindFloat(2, rule.station.line)
      ruleSt.bindFloat(3, rule.station.point)
      ruleSt.bindInt(4, rule.station.index.int64)
      ruleSt.bindInt(5, rule.component)
      ruleSt.bindInt(6, ord(rule.kind))
      bindFlag(ruleSt, 7, rule.on)
      bindFlag(ruleSt, 8, rule.always)
      ruleSt.bindFloat(9, if rule.always: 0.0 else: rule.fromTime)
      ruleSt.bindInt(10, ord(filt.place))
      ruleSt.bindInt(11, ord(filt.spec.dc))
      ruleSt.bindInt(12, ord(filt.spec.band))
      ruleSt.bindFloat(13, filt.spec.f1)
      ruleSt.bindFloat(14, filt.spec.f2)
      ruleSt.bindFloat(15, filt.spec.f3)
      ruleSt.bindFloat(16, filt.spec.f4)
      bindFlag(ruleSt, 17, filt.spec.raw)
      bindFlag(ruleSt, 18, filt.spec.aux)
      discard ruleSt.step()
      if rule.kind == rkFilter:
        for n, notch in filt.spec.notches.pairs:
          notchSt.reset()
          notchSt.clearBindings()
          notchSt.bindInt(1, i)
          notchSt.bindInt(2, n)
          notchSt.bindFloat(3, notch.hz)
          notchSt.bindFloat(4, notch.widthHz)
          notchSt.bindInt(5, notch.harmonics)
          bindFlag(notchSt, 6, notch.on)
          discard notchSt.step()

proc readNotches(db: Database): Table[int, seq[NotchFilter]] =
  let rows = db.countOf("SELECT count(*) FROM trace_rule_notch")
  let st = db.prepare("SELECT " & NotchCols & " FROM trace_rule_notch ORDER BY rule_n, n")
  var seen = 0
  while st.step():
    inc seen
    let ruleN = st.columnInt(0)
    if ruleN < 0 or ruleN > int.high.int64:
      fail "a notch names no trace rule"
    let n = st.columnInt(1)
    if n != result.getOrDefault(ruleN.int).len:
      fail "a trace rule's notches are not stored in order"
    if result.getOrDefault(ruleN.int).len >= MaxNotches:
      fail "a trace rule has too many notches"
    let hz = st.columnFloat(2)
    let width = st.columnFloat(3)
    if not finite(hz) or not finite(width):
      fail "a notch is not a number"
    if hz < MinNotchHz or hz > MaxFilterHz or width < MinNotchWidthHz or width > MaxNotchWidthHz:
      fail "a notch is out of range"
    let harmonics = st.columnInt(4)
    if harmonics < 1 or harmonics > MaxHarmonics:
      fail "a notch's harmonics are out of range"
    result.mgetOrPut(ruleN.int, @[]).add NotchFilter(on: st.flag(5, "a notch's on"),
      hz: hz, widthHz: width, harmonics: harmonics.int)
  if seen != rows:
    fail "a notch was stored twice"

proc takeNotches(byRule: var Table[int, seq[NotchFilter]]; n: int; kind: RuleKind): seq[NotchFilter] =
  if n notin byRule:
    return
  result = byRule[n]
  byRule.del n
  if kind != rkFilter and result.len > 0:
    fail "a trace rule that is not a filter stores a notch"

proc readMoves(db: Database): StationMoves =
  let rows = db.countOf("SELECT count(*) FROM station_move")
  if rows > MaxStationMoves:
    fail "too many station moves"
  let st = db.prepare("SELECT " & MoveCols & " FROM station_move ORDER BY n")
  var seen = 0
  while st.step():
    if st.columnInt(0) != seen:
      fail "station moves are not stored in order"
    inc seen
    var move = StationMove(station: StationKey(line: st.columnFloat(1), point: st.columnFloat(2),
      index: indexOf(st.columnInt(3))), x: st.columnFloat(6), y: st.columnFloat(7),
      note: st.columnText(10))
    if st.flag(4, "a station move's time flag"):
      if st.columnIsNull(5):
        fail "a station move names a time it does not store"
      move.fromTime = some(st.columnFloat(5))
    elif not st.columnIsNull(5):
      fail "a station move stores a time it does not name"
    if st.flag(8, "a station move's elevation flag"):
      if st.columnIsNull(9):
        fail "a station move names an elevation it does not store"
      move.elev = some(st.columnFloat(9))
    elif not st.columnIsNull(9):
      fail "a station move stores an elevation it does not name"
    checkMove(move)
    result.add(move, ReadPastCap)
  if seen != rows or result.len != rows:
    fail "a station move was stored twice"

proc readRules(db: Database): TraceRules =
  let rows = db.countOf("SELECT count(*) FROM trace_rule")
  if rows > MaxTraceRules:
    fail "too many trace rules"
  let filters = db.countOf("SELECT count(*) FROM trace_rule WHERE kind = " & $ord(rkFilter))
  if filters > MaxFilterRules:
    fail "too many filter rules"
  var notches = db.readNotches()
  let st = db.prepare("SELECT " & RuleCols & " FROM trace_rule ORDER BY n")
  var seen = 0
  while st.step():
    if st.columnInt(0) != seen:
      fail "trace rules are not stored in order"
    let n = seen
    inc seen
    let kind = asEnum[RuleKind](st.columnInt(5), "a trace rule's kind")
    var rule = TraceRule(station: StationKey(line: st.columnFloat(1), point: st.columnFloat(2),
      index: indexOf(st.columnInt(3))), component: int(st.columnInt(4)), kind: kind,
      on: st.flag(6, "a trace rule's on"), always: st.flag(7, "a trace rule's always"),
      fromTime: st.columnFloat(8))
    if rule.component notin 0 .. 255:
      fail "a trace rule's component is out of range"
    rule.filter.place = asEnum[FilterPlace](st.columnInt(9), "a filter's place")
    rule.filter.spec.dc = asEnum[DcRemoval](st.columnInt(10), "a filter's DC removal")
    rule.filter.spec.band = asEnum[PassBand](st.columnInt(11), "a filter's pass band")
    rule.filter.spec.f1 = st.columnFloat(12)
    rule.filter.spec.f2 = st.columnFloat(13)
    rule.filter.spec.f3 = st.columnFloat(14)
    rule.filter.spec.f4 = st.columnFloat(15)
    rule.filter.spec.raw = st.flag(16, "a filter's raw")
    rule.filter.spec.aux = st.flag(17, "a filter's aux")
    rule.filter.spec.notches = takeNotches(notches, n, kind)
    checkRule(rule)
    if not result.put(rule, ReadPastCap, ReadPastCap):
      fail "a trace rule was not kept"
  if notches.len > 0:
    fail "a notch names no trace rule"
  if seen != rows or result.len != rows:
    fail "a trace rule was stored twice"

proc readLists*(db: Database): tuple[moves: StationMoves; rules: TraceRules] =
  ## Both lists. Raises `ValueError` when a row cannot be a move or a rule as
  ## stored (a bad ordinal, a gap in `n`, a dropped duplicate, an index or a
  ## component out of range).
  result.moves = db.readMoves()
  result.rules = db.readRules()

proc readListsAt*(path: string): tuple[moves: StationMoves; rules: TraceRules] =
  ## `readLists` of the file at `path`, opened read-only and closed. A missing
  ## file, or an empty path, is two empty lists. A file that is not a records
  ## database, or whose lists are not whole, raises.
  if path.len == 0 or not fs.fileExists(path):
    return
  var database = db.open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    result = database.readLists()
  finally:
    database.close()
