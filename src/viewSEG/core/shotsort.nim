## The order the Shot log grid lists its rows in when it is sorted by one or more columns.
## The sort is a list of the log's row numbers: it never changes the log or a row's
## number, so a selection, an edit or a Problems entry keeps pointing at the log's own
## row. It is stable (rows that tie keep their file order, whichever way a key sorts),
## and a row with no value in a key's column comes last, whichever way the key sorts.
## Time (UTC) and GPSTB sort by instant. Every other column sorts cell by cell, whatever
## its role: a cell that reads as a number sorts by its value, a cell that does not sorts
## after all the numbers (ascending) as text without regard to case, and an empty cell
## comes last, whichever way the key sorts. Descending reverses the numbers and the text,
## and puts the text before the numbers.
##
## A cell reads as a number when, without its leading and trailing spaces, it is an
## optional sign and then a digit or a point and the rest that float64 parsing takes whole
## (with a decimal comma, the comma as the point): `12`, `+5`, `-0`, `007`, `.5`, `9.50`,
## `1e3`, `1E-2`. A point alone (`.`, `-.`, `.e5`) holds no digit and is text, as is a cell
## with an underscore (`1_000`). It does not widen to dates, hex (`0x10`) or a unit (`5 m`). `inf`, `+inf`,
## `-inf` and `infinity` (any case) are numbers: above every finite number and below it. `nan` (any case) is a missing number: it sorts as an
## empty cell, last. `-0` and `0` are equal.
##
## The order of the numbers is one order for the whole column: a whole number (sign and
## digits only) sorts by its exact value, however long, and any other number by its
## float64 value, so two such cells that differ only beyond float64's precision, or a
## decimal above 1.8e308, sort by that rounded value. So `9007199254740993` is greater than `9007199254740992`
## and than `9007199254740992.5`, which float64 cannot tell apart from it, and a number
## too large for float64 (`1e400`) is above every whole number, however long, and `inf`
## ties with it (`-inf` with `-1e400`). Numbers
## of equal value tie, then the next key decides, then the file order, so the sort is
## stable and the order is total (transitive and antisymmetric).
##
## A cell of the shot table that was written with a stored key sorts by that key, the
## number format of the import or edit that wrote it, not by the map passed to the sort.
## A cell with no key is read with that map, as a loaded log's cells are.
##
## A `SortBuild` reads the keys' cells a batch of rows at a time, so a long log never
## holds a frame; the last batch sorts. It is kept by its caller, which makes a new one
## when the log, its revision or the sort changes.

import std/[algorithm, options, strutils]
from numbertext import parseFloatGuarded
import shotlog

type
  RowKind* = enum
    rkNumber, rkInstant, rkText

  RowKey* = object
    col*: int
    kind*: RowKind
    descending*: bool

  CellClass = enum
    ccNumber, ccText, ccEmpty

  CellSort* = object
    ## How a stored cell sorts, fixed by the import or edit that wrote it. `known`
    ## false: no key was stored, so the text is read with the map in force. `missing`
    ## true: a blank, a sentinel or nan, which sorts last. `number` true: `value` is
    ## the float and `exact` the digit string when an exact compare is needed.
    ## Otherwise the cell sorts as text.
    known*: bool
    missing*: bool
    number*: bool
    value*: float64
    exact*: string

  SortBuild* = ref object
    ## A sort under way.
    rows: int
    keys: seq[RowKey]
    at: int
    classes: seq[seq[CellClass]] ## per number or text key: what each cell reads as
    nums: seq[seq[float64]]      ## per such key: a number cell's value as float64
    exact: seq[seq[string]]      ## per such key, once a whole number needs it: its `exactInt`
    texts: seq[seq[string]]      ## per such key, once a cell is text
    times: seq[seq[int64]]
    haveTime: seq[seq[bool]]
    order*: seq[int32]           ## the sorted rows, once `done`
    done*: bool

const ExactFrom = 9007199254740992.0 ## 2^53: float64 holds a whole number below it exactly

func rowKindOf*(map: ShotLogMap; col: int): RowKind =
  ## How column `col` sorts, by its role: numbers by value, the time columns by instant.
  let role = if col < map.roles.len: map.roles[col] else: crText
  case role
  of crSequence, crFileNumber, crSailLine, crSourceLine, crShotPoint, crPointIndex,
      crSourceDepth, crWaterDepth, crX, crY, crZ, crUphole: rkNumber
  of crGpsMicros: rkInstant
  of crTime:
    var gps = false
    for r in map.roles:
      if r == crGpsMicros: gps = true
    # the row's one instant is GPSTB's when the log has that column
    if gps: rkText else: rkInstant
  else: rkText

proc newSortBuild*(rows: int; keys: openArray[RowKey]): SortBuild =
  ## A sort of `rows` rows by `keys`, the first key first. No keys: the file order.
  result = SortBuild(rows: rows, keys: @keys)
  let k = keys.len
  result.classes = newSeq[seq[CellClass]](k)
  result.nums = newSeq[seq[float64]](k)
  result.exact = newSeq[seq[string]](k)
  result.texts = newSeq[seq[string]](k)
  result.times = newSeq[seq[int64]](k)
  result.haveTime = newSeq[seq[bool]](k)
  for i, key in keys:
    case key.kind
    of rkNumber, rkText:
      result.classes[i] = newSeq[CellClass](rows)
      result.nums[i] = newSeq[float64](rows)
    of rkInstant:
      result.times[i] = newSeq[int64](rows)
      result.haveTime[i] = newSeq[bool](rows)
  if k == 0:
    result.order = newSeq[int32](rows)
    for r in 0 ..< rows: result.order[r] = int32(r)
    result.done = true

func isWhole(t: string): bool =
  ## Whether `t` (already stripped) is an optional sign and then digits only.
  var i = 0
  if t.len > 0 and t[0] in {'+', '-'}: inc i
  if i >= t.len: return false
  for j in i ..< t.len:
    if t[j] notin {'0' .. '9'}: return false
  true

proc readNumber(t: string; decimalComma: bool; v: var float64): bool =
  ## Whether `t` (already stripped, not empty) reads as a number, and its value in `v`.
  ## "inf" and "infinity" (any case, with or without a sign) are the infinities; "nan" is
  ## not a number here. Otherwise the text must start (after a sign) with a digit or a
  ## point, its mantissa (before any e) must hold a digit, so "." is text, and it holds no `_`,
  ## which float64 parsing takes as a digit separator.
  var i = 0
  if t[0] in {'+', '-'}: inc i
  if i < t.len and t[i] in {'i', 'I'}:
    let word = t.substr(i)
    if cmpIgnoreCase(word, "inf") == 0 or cmpIgnoreCase(word, "infinity") == 0:
      v = if t[0] == '-': -Inf else: Inf
      result = true
  elif i < t.len and (t[i] in {'0' .. '9', '.'} or (decimalComma and t[i] == ',')):
    var digit = false
    var j = i
    while j < t.len and t[j] notin {'e', 'E'}:
      if t[j] in {'0' .. '9'}: digit = true
      inc j
    if digit and '_' notin t:
      if decimalComma and ',' in t:
        let u = t.replace(',', '.')
        result = parseFloatGuarded(u, v) == u.len
      else:
        result = parseFloatGuarded(t, v) == t.len

func exactInt(t: string): string =
  ## A whole number `t` (already stripped, see `isWhole`) as its sign and its digits
  ## without leading zeros, so numbers of any length compare exactly.
  var i = 0
  var neg = false
  if t[0] in {'+', '-'}:
    neg = t[0] == '-'
    inc i
  while i < t.len - 1 and t[i] == '0': inc i
  if t[i] == '0': return "0"
  (if neg: "-" else: "") & t.substr(i)

func exactOfFloat(f: float64): string =
  ## The exact value of a finite float64 of 2^53 or more, as an `exactInt` string.
  var digits = formatFloat(f, ffDecimal, 0) # "1400000000000000000." (a point ends it)
  digits.removeSuffix('.')
  exactInt(digits)

func cmpExact(a, b: string): int =
  ## Order of two `exactInt` strings: by sign, then digit count, then the digits.
  let na = a[0] == '-'
  let nb = b[0] == '-'
  if na != nb: return if na: -1 else: 1
  let da = if na: a.len - 1 else: a.len
  let db = if nb: b.len - 1 else: b.len
  var c = cmp(da, db)
  if c == 0: c = cmp(a, b)
  if na: -c else: c

func isMissing(text: string; sentinels: openArray[string]): bool =
  if text.isEmptyOrWhitespace: return true
  for s in sentinels:
    if text == s: return true

proc cellSortKey*(text: string; decimalComma: bool; sentinels: openArray[string]): CellSort =
  ## How `text` sorts with `decimalComma` and `sentinels`: the key an import or an
  ## edit stores beside the cell, so a later map does not read it again.
  result.known = true
  if isMissing(text, sentinels):
    result.missing = true
    return
  let t = text.strip
  var v = 0.0
  if readNumber(t, decimalComma, v):
    result.number = true
    result.value = v
    if abs(v) >= ExactFrom:
      if isWhole(t): result.exact = exactInt(t)
      elif abs(v) != Inf: result.exact = exactOfFloat(v)
  elif cmpIgnoreCase(t, "nan") == 0:
    result.missing = true

proc applySort(b: SortBuild; i, r: int; text: string; key: CellSort) =
  ## Classifies row `r` of key `i` from a stored `key`. `text` is what a text cell
  ## compares by; a number compares by `key.value` and `key.exact`.
  if key.missing:
    b.classes[i][r] = ccEmpty
  elif key.number:
    b.classes[i][r] = ccNumber
    b.nums[i][r] = key.value
    if key.exact.len > 0:
      if b.exact[i].len == 0: b.exact[i] = newSeq[string](b.rows)
      b.exact[i][r] = key.exact
  else:
    b.classes[i][r] = ccText
    if b.texts[i].len == 0: b.texts[i] = newSeq[string](b.rows)
    b.texts[i][r] = text

proc cmpExactValues(b: SortBuild; i: int; x, y: int32): int =
  ## The order of two number cells of key `i` whose float64 values are equal, by exact
  ## value: from 2^53 up a whole number is its digits, any other cell its float64 value.
  ## (Rounding to float64 never reverses the order of two values, so a float64 that
  ## differs decides.)
  let fx = b.nums[i][x]
  if abs(fx) >= ExactFrom:
    let ex = b.exact[i][x]
    let ey = b.exact[i][y]
    if ex.len == 0 and ey.len == 0: result = 0
    elif abs(fx) == Inf:
      # beyond float64: a whole number is below +inf and above -inf, whatever its length
      if ex.len > 0 and ey.len > 0: result = cmpExact(ex, ey)
      elif ex.len > 0: result = if fx > 0: -1 else: 1
      elif ey.len > 0: result = if fx > 0: 1 else: -1
    else:
      result = cmpExact(ex, ey) # a finite cell of 2^53 or more has its exact string

proc cmpRows*(b: SortBuild; x, y: int32): int =
  ## How rows `x` and `y` compare in a finished sort: by the keys in turn, then the file
  ## order, so only a row ties with itself.
  for i, key in b.keys:
    var c = 0
    var missingX, missingY = false
    case key.kind
    of rkNumber, rkText:
      let cx = b.classes[i][x]
      let cy = b.classes[i][y]
      missingX = cx == ccEmpty
      missingY = cy == ccEmpty
      if not missingX and not missingY:
        if cx != cy: c = cmp(cx, cy) # numbers, then text
        elif cx == ccNumber:
          c = cmp(b.nums[i][x], b.nums[i][y])
          if c == 0 and b.exact[i].len > 0: c = cmpExactValues(b, i, x, y)
        else: c = cmpIgnoreCase(b.texts[i][x], b.texts[i][y])
    of rkInstant:
      missingX = not b.haveTime[i][x]
      missingY = not b.haveTime[i][y]
      if not missingX and not missingY: c = cmp(b.times[i][x], b.times[i][y])
    if missingX or missingY:
      if missingX and missingY: continue
      return if missingX: 1 else: -1 # empty cells last, in both directions
    if c != 0: return if key.descending: -c else: c
  cmp(x, y) # a tie keeps the file order

proc finish(b: SortBuild) =
  b.order = newSeq[int32](b.rows)
  for r in 0 ..< b.rows: b.order[r] = int32(r)
  b.order.sort(proc (x, y: int32): int = cmpRows(b, x, y))
  b.done = true

proc readCell(b: SortBuild; i, r: int; text: string; map: ShotLogMap) =
  ## Classifies cell `text` of row `r` for key `i` as `map` reads it.
  b.applySort(i, r, text, cellSortKey(text, map.decimalComma, map.sentinels))

proc advanceFrom*[S](b: SortBuild; source: S; map: ShotLogMap; batch: int):
    bool {.discardable.} =
  ## Reads the cells of the next `batch` rows of `source`, which gives
  ## `sortCell(source, row, col)`, `sortTime(source, row)` and `sortKey(source, row,
  ## col)`; true once the sort is done. A known key sorts the cell; otherwise the
  ## cell is read as `map` says. The last batch sorts.
  mixin sortCell, sortTime, sortKey
  if b.done: return true
  let stop = min(b.rows, b.at + max(1, batch))
  for r in b.at ..< stop:
    for i, key in b.keys:
      case key.kind
      of rkNumber, rkText:
        let text = source.sortCell(r, key.col)
        let prepared = source.sortKey(r, key.col)
        if prepared.known: b.applySort(i, r, text, prepared)
        else: b.readCell(i, r, text, map)
      of rkInstant:
        let us = source.sortTime(r)
        if us.isSome:
          b.times[i][r] = us.get
          b.haveTime[i][r] = true
  b.at = stop
  if b.at >= b.rows: b.finish()
  b.done

type LogRows = object
  log: ShotLog
  view: ptr ShotView

proc sortCell(s: LogRows; row, col: int): string = s.log.cell(row, col)

proc sortKey(s: LogRows; row, col: int): CellSort =
  ## A loaded log stores no key: its cells are read with the log's map.
  if row < 0 or col < 0 or s.log == nil: return

proc sortTime(s: LogRows; row: int): Option[int64] =
  if row < s.view.rows.len: s.view.rows[row].timeUtcUs else: none(int64)

proc advance*(b: SortBuild; log: ShotLog; view: ShotView; map: ShotLogMap; batch: int):
    bool {.discardable.} =
  ## `advanceFrom` the rows of a loaded log: `log`'s cells and `view`'s times.
  b.advanceFrom(LogRows(log: log, view: addr view), map, batch)

func progress*(b: SortBuild): int =
  ## Rows read so far.
  b.at
