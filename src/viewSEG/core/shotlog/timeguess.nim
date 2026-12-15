## Time forms inferred from the sampled cells of a shot log's time column: the
## date-time pattern the cells share (`detectTimePattern`), and whether plain
## numbers read as GPS or Unix seconds or microseconds. Plain functions on
## cell text; `core/shotlog` uses them to guess a map and to decide a time's form.

import std/strutils
import cellnumbers

const
  EpochSeconds* = "epoch seconds"
    ## a `dateTimePattern` for a column of seconds since 1970, a fraction allowed
  EpochMicros* = "epoch microseconds"
    ## a `dateTimePattern` for a column of whole microseconds since 1970
  SampleRows* = 64 ## rows whose cells decide a time's form

func plainNumber(t: string): bool =
  ## Digits, and a fraction after a dot.
  var i = 0
  while i < t.len and t[i] in Digits: inc i
  if i == 0: return false
  if i == t.len: return true
  if t[i] != '.': return false
  inc i
  let at = i
  while i < t.len and t[i] in Digits: inc i
  i == t.len and i > at

type Shape = object
  pattern: string ## "" when the cell has no form this proposes; no fraction, no Z
  fraction: bool  ## a fraction of the second follows
  zulu: bool      ## a `Z` ends the cell
  doy: bool       ## the date is a year and a day of year
  second: string  ## the digits of that day
  month: int      ## the month, of a year, a month and a day

proc shapeOf(t: string): Shape =
  ## The form of one date-time cell: a four-digit year first, then yyyy-mo-dd
  ## (`-`, `/` or `.`) or a day of year, an hour, a minute and a second with
  ## `:`, a fraction after `.` or `,`, and a `Z`. Anything else (a leading
  ## one or two digit run, a zone offset, a stray run of digits) has none.
  var runs: seq[tuple[a, b: int]] = @[]
  var i = 0
  while i < t.len:
    if t[i] in Digits:
      let a = i
      while i < t.len and t[i] in Digits: inc i
      runs.add (a, i)
    else:
      inc i
  if runs.len < 5 or runs[0].a != 0 or runs[0].b != 4: return
  proc width(k: int): int = runs[k].b - runs[k].a
  proc sep(k: int): string = t.substr(runs[k].b, runs[k + 1].a - 1)
  let rest = t.substr(runs[^1].b)
  if rest notin ["", "Z", "z"]: return
  let fraction = if runs.len >= 6 and sep(runs.len - 2) in [".", ","]: 1 else: 0
  let core = runs.len - fraction
  var pat = "yyyy"
  var timeAt = 0
  if core == 6:
    let s = sep(0)
    if width(1) notin 1 .. 2 or width(2) notin 1 .. 2 or s != sep(1) or
        s notin ["-", "/", "."]:
      return
    pat.add s & "mo" & s & "dd"
    for k in runs[1].a ..< runs[1].b: result.month = result.month * 10 + (ord(t[k]) - ord('0'))
    timeAt = 3
  elif core == 5:
    let s = sep(0)
    if width(1) notin 1 .. 3 or s notin ["-", "/", ".", " "]: return
    pat.add s & "ddd"
    result.doy = true
    result.second = t.substr(runs[1].a, runs[1].b - 1)
    timeAt = 2
  else:
    return
  let glue = sep(timeAt - 1)
  if glue notin [" ", "T", "t"]: return
  pat.add glue & "hh:mi:ss"
  for k in timeAt .. timeAt + 2:
    if width(k) notin 1 .. 2: return
  if sep(timeAt) != ":" or sep(timeAt + 1) != ":": return
  result.fraction = fraction == 1
  result.zulu = rest.len > 0
  result.pattern = pat

proc detectWith*(cells: openArray[string]; epochLike: bool): string =
  ## The form the non-blank cells share, as `detectTimePattern`. A cell blank
  ## after `strip` is skipped; none left is "". With `epochLike`, when every
  ## remaining cell is a plain number, whole microseconds in
  ## 946684800000000..4102444800000000 are epoch microseconds, else a whole
  ## part in 946684800..4102444800 is epoch seconds (both inclusive).
  ## 915148800 is below that and is refused. Without `epochLike`, plain
  ## numbers are "".
  var vals: seq[string] = @[]
  for c in cells:
    let t = c.strip
    if t.len > 0: vals.add t
  if vals.len == 0: return ""
  var numbers = 0
  for t in vals:
    if plainNumber(t): inc numbers
  if numbers > 0:
    if numbers != vals.len: return ""
    var micros = epochLike
    var seconds = epochLike
    for t in vals:
      let whole = parseWhole(t)
      micros = micros and whole.ok and whole.value in 946_684_800_000_000'i64 ..
        4_102_444_800_000_000'i64
      let dot = t.find('.')
      let head = if dot < 0: t else: t.substr(0, dot - 1)
      let secs = parseWhole(head)
      seconds = seconds and secs.ok and secs.value in 946_684_800'i64 .. 4_102_444_800'i64
    if micros: return EpochMicros
    if seconds: return EpochSeconds
    return ""
  let first = shapeOf(vals[0])
  if first.pattern.len == 0: return ""
  var threeWide = true
  var over12 = false
  var fraction = false
  var zulu = true
  for t in vals:
    let shape = shapeOf(t)
    if shape.pattern != first.pattern: return ""
    fraction = fraction or shape.fraction
    zulu = zulu and shape.zulu
    if shape.month > 12: return "" # it may be the day: the order cannot be told
    if shape.doy:
      if shape.second.len != 3: threeWide = false
      var day = 0
      for ch in shape.second: day = day * 10 + (ord(ch) - ord('0'))
      if day > 12: over12 = true
  if first.doy and not (threeWide or over12): return ""
  # the fraction is optional in `matchTime`, and a trailing Z is accepted
  var pattern = first.pattern
  if fraction: pattern.add ".ffffff"
  if zulu: pattern.add "Z"
  # a row of this form whose value is not a time is a problem on that row
  pattern

proc detectTimePattern*(cells: openArray[string]): string =
  ## The pattern of the form of the non-blank cells of one column, or ""
  ## when the cells do not decide one. The form is decided from the cells'
  ## shapes: a cell of that form whose value is not a time (30 February, hour 25)
  ## is a problem on its row in `shots`, not a reason to refuse the
  ## form. Plain numbers are never proposed: seconds or microseconds may be
  ## on the GPS clock or since 1970, and the number cannot tell (`timePattern`
  ## proposes them under a header that says UTC). Proposed: a date and a
  ## time, as `shapeOf` says, when every cell has the same form, a fraction
  ## of the second and a trailing `Z` aside (a fraction on some rows makes it
  ## optional on all), and, for a year and a day of year, a day above 12 is
  ## there or every day has three digits. Not proposed: a leading one or two
  ## digit run (dd/mo/yy, mo/dd/yy, yy/mo/dd), a four-digit year in the third
  ## place (dd/mo/yyyy or mo/dd/yyyy), a month above 12 in any cell (it may
  ## be the day), a zone offset, and forms that differ between cells; the
  ## pattern is then typed.
  detectWith(cells, false)

func gpsPlausible*(cells: openArray[string]): bool =
  ## Whether every non-blank cell is a whole number of GPS microseconds in
  ## 600000000000000..3300000000000000 inclusive, and there is one. A cell
  ## blank after `strip` does not count. 3300000000000000 is accepted. A
  ## column of GPS seconds is not.
  var n = 0
  for c in cells:
    let t = c.strip
    if t.len > 0:
      inc n
      let whole = parseWhole(t)
      if not (whole.ok and whole.value in 600_000_000_000_000'i64 ..
          3_300_000_000_000_000'i64):
        return false
  n > 0

func secondsLike*(cells: openArray[string]): bool =
  ## Every non-empty cell is a plain number whose whole part reads as seconds
  ## in about 1999..2100 on the GPS clock or since 1970, and there is one.
  var n = 0
  for c in cells:
    let t = c.strip
    if t.len > 0:
      inc n
      if not plainNumber(t): return false
      let dot = t.find('.')
      let whole = parseWhole(if dot < 0: t else: t.substr(0, dot - 1))
      if not (whole.ok and whole.value in 600_000_000'i64 .. 4_102_444_800'i64):
        return false
  n > 0

func microsLike*(cells: openArray[string]): bool =
  ## Every non-empty cell is a whole number that reads as microseconds in
  ## about 1999..2100 on the GPS clock or since 1970, and there is one: the
  ## number cannot tell which.
  var n = 0
  for c in cells:
    let t = c.strip
    if t.len > 0:
      inc n
      let whole = parseWhole(t)
      if not (whole.ok and whole.value in 600_000_000_000_000'i64 ..
          4_102_444_800_000_000'i64):
        return false
  n > 0

proc timeLike*(cells: openArray[string]): bool =
  ## Every non-empty cell has at least three runs of digits, as a date or a
  ## time has, and there is one.
  var n = 0
  for c in cells:
    let t = c.strip
    if t.len > 0:
      inc n
      var runs = 0
      var i = 0
      while i < t.len:
        if t[i] in Digits:
          inc runs
          while i < t.len and t[i] in Digits: inc i
        else:
          inc i
      if runs < 3: return false
  n > 0

func allPlainNumbers*(cells: openArray[string]): bool =
  ## Every cell is digits with an optional fraction, and there is one.
  for c in cells:
    if not plainNumber(c.strip): return false
  cells.len > 0
