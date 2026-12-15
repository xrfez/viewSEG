## Header names of a shot log: the role a header name stands for (by an alias
## table), whether a name says GPS, UTC, feet or one part of a split time, a
## unique name for a user defined column, and the names a header's fields
## make for the data columns. Plain functions on name text; `core/shotlog`
## reads a header and guesses a map with them.

import std/strutils
import shotmodel
import timeguess

proc fitHeaderNames*(fields: seq[string]; width: int; spaces: bool): seq[string] {.raises: [], gcsafe.}
  ## The names of `width` data columns from the header's `fields`. Equal
  ## counts, or more columns than names, or more names than columns in a file
  ## cut at a character: the leading names, and "Column N" for the rest. In a
  ## file cut at spaces a name may hold spaces: the fields are fitted into
  ## `width` names (`alignHeader`), and when that cannot be done every name
  ## is "Column N", never a piece of another name.

const Aliases = [
  ("sequence", crSequence), ("seq", crSequence), ("shotsequence", crSequence),
  ("sequencenumber", crSequence), ("seqno", crSequence),
  ("filenumber", crFileNumber), ("fileno", crFileNumber), ("ffid", crFileNumber),
  ("fieldfile", crFileNumber), ("fieldfilenumber", crFileNumber),
  ("file", crFileNumber),
  ("status", crStatus), ("shotstatus", crStatus),
  ("sailline", crSailLine), ("saillinenumber", crSailLine), ("sail", crSailLine),
  ("sourceline", crSourceLine), ("srcline", crSourceLine),
  ("sourcelinenumber", crSourceLine),
  ("shotpoint", crShotPoint), ("sourcepoint", crShotPoint),
  ("srcpoint", crShotPoint), ("sp", crShotPoint), ("shot", crShotPoint),
  ("point", crShotPoint),
  ("pointindex", crPointIndex), ("shotindex", crPointIndex),
  ("srcindex", crPointIndex), ("index", crPointIndex), ("idx", crPointIndex),
  ("gpsmicroseconds", crGpsMicros), ("gpstimemicroseconds", crGpsMicros),
  ("timebreakmicroseconds", crGpsMicros), ("timebreakus", crGpsMicros),
  ("gpsus", crGpsMicros), ("gpstime", crGpsMicros), ("timebreak", crGpsMicros),
  ("tb", crGpsMicros), ("gpstb", crGpsMicros),
  ("utcmicroseconds", crTime), ("utcus", crTime), ("unixtimeus", crTime),
  ("utcseconds", crTime), ("epochseconds", crTime), ("unixtime", crTime),
  ("utcs", crTime), ("posix", crTime),
  ("datetimeutc", crTime), ("datetimetext", crTime),
  ("datetime", crTime), ("timestamp", crTime), ("shottime", crTime),
  ("date", crTime), ("time", crTime), ("timeutc", crTime),
  ("sourcedepth", crSourceDepth), ("gundepth", crSourceDepth),
  ("srcdepth", crSourceDepth), ("depth", crSourceDepth),
  ("waterdepth", crWaterDepth), ("seafloor", crWaterDepth), ("wd", crWaterDepth),
  ("easting", crX), ("longitude", crX), ("lon", crX), ("east", crX), ("x", crX),
  ("northing", crY), ("latitude", crY), ("lat", crY), ("north", crY), ("y", crY),
  ("elevation", crZ), ("elev", crZ), ("height", crZ), ("z", crZ),
  ("sourcetype", crSourceType), ("srctype", crSourceType), ("type", crSourceType),
  ("sourceids", crSourceId), ("sourceid", crSourceId), ("srcid", crSourceId),
  ("gunid", crSourceId), ("id", crSourceId),
  ("uphole", crUphole), ("upholetime", crUphole), ("tuh", crUphole)]

const ExplicitEpoch = ["utc", "unix", "epoch", "posix"]
  ## words of a header name that say its numbers are on the UTC clock, not GPS

const SplitNames = ["year", "yr", "dayofyear", "julianday", "julian", "jday", "doy",
  "month", "mon", "dayofmonth", "dom", "day", "hour", "hr", "hh", "minute", "min",
  "microsecond", "microseconds", "usec", "second", "sec", "ss"]
  ## header names of one part of a time that is spread over several columns

func nameKey*(s: string): string =
  ## `s` compared as a name: lower case ASCII letters and digits, and every
  ## byte that is not ASCII as it is, so "Source Line", "source_line" and
  ## "SourceLine" are one name and two names in another script are not.
  ## Empty when `s` has only spaces and punctuation.
  for c in s:
    if c in Letters + Digits: result.add c.toLowerAscii
    elif c >= '\x80': result.add c

func isSystemName*(name: string): bool =
  ## Whether `name` is one of the choices of the Columns dialog (Ignore, a
  ## system column, or User defined), compared by `nameKey`.
  let k = nameKey(name)
  for r in ColumnRole:
    if nameKey($r) == k: return true

func nameFault*(name: string): string =
  ## Why `name` cannot be a user defined column's name; "" when it can.
  ## A system name is refused whatever its spaces, case and punctuation.
  if name.isEmptyOrWhitespace:
    "A user defined column needs a name."
  elif nameKey(name).len == 0:
    "A user defined column's name needs a letter or a digit."
  elif isSystemName(name):
    "\"" & name.strip & "\" is one of the system's column names. Give this column " &
      "another name."
  else: ""

func isSystemRole*(role: ColumnRole): bool {.inline.} =
  ## A column the system refers to by role.
  role in {crTime .. crUphole}

func roleUnique*(role: ColumnRole): bool {.inline.} =
  ## A meaning that belongs to one column only: every system column,
  ## Time (UTC) too.
  role in {crTime .. crUphole}

func normHeader(s: string): string =
  ## Letters only, lower case, with a leading number prefix such as `07_`
  ## and a parenthetical unit dropped.
  var i = 0
  var j = 0
  while j < s.len and s[j] in Digits: inc j
  if j > 0 and j < s.len and s[j] in {'_', '-', ' ', '.'}:
    i = j + 1
  result = newStringOfCap(s.len - i)
  var k = i
  while k < s.len:
    let c = s[k]
    if c == '(':
      let close = s.find(')', k)
      if close >= 0: k = close + 1
      else: inc k
    elif c in Letters:
      result.add c.toLowerAscii
      inc k
    else:
      inc k

func roleOfName*(raw: string): ColumnRole =
  ## The role a header name stands for (`crText` when it has none). Letters
  ## only, lower case: a leading number prefix is dropped, and a unit in
  ## parentheses is dropped ("Depth (ft)" is `crSourceDepth`). Brackets are
  ## not, so `Depth [ft]` keeps "ft" and is `crText`.
  let n = normHeader(raw)
  if n.len == 0: return crText
  for a in Aliases:
    if a[0] == n: return a[1]
  crText

func isSplitName*(raw: string): bool =
  ## Whether `raw` names one part of a time spread over several columns:
  ## year, day of year, month, day, hour, minute, second or microsecond.
  let n = normHeader(raw)
  n in SplitNames

func saysUtc(raw: string): bool =
  ## Whether the header name has "utc", "unix", "epoch" or "posix" in it,
  ## parentheses included ("Time (UTC)").
  let k = nameKey(raw)
  for w in ExplicitEpoch:
    if w in k: return true
  false

func gpsHeader*(raw: string): bool =
  ## Whether the header name says GPS time: a GPSTB name ("GPS TB", "Time
  ## break") or a name with "gps" in it, unless it also says UTC ("GPS UTC
  ## time" is UTC from a GPS receiver).
  (roleOfName(raw) == crGpsMicros or "gps" in nameKey(raw)) and not saysUtc(raw)

func utcHeader*(raw: string): bool =
  ## Whether the header name says its numbers are UTC: "utc", "unix", "epoch"
  ## or "posix" in it, and no "gps".
  "gps" notin nameKey(raw) and saysUtc(raw)

func knownHeader(raw: string): bool =
  roleOfName(raw) != crText or isSplitName(raw)

func hasLetter(s: string): bool =
  for c in s:
    if c in Letters: return true
  false

func mentionsFeet*(name: string): bool =
  ## Whether the lower-case name says feet: a literal substring "feet",
  ## "(ft)", "_ft" or " ft", or the suffix "ft". `Depth [ft]` is false.
  ## "Depth ftUS" matches (" ft").
  let n = name.toLowerAscii
  "feet" in n or "(ft)" in n or "_ft" in n or " ft" in n or n.endsWith("ft")

proc nameLike*(s: string): bool =
  ## A header cell: a letter, and not a date-time such as an ISO instant.
  hasLetter(s) and detectTimePattern([s]).len == 0

func uniqueName*(base: string; used: var seq[string]; col: int): string =
  ## `base` as a user defined column's name: "Column N" when empty, " (file)"
  ## added to a system name, and a number added to a name another column has.
  ## The name's key is then added to `used`.
  var stem = base.strip
  if nameKey(stem).len == 0: stem = "Column " & $(col + 1)
  if isSystemName(stem): stem.add " (file)"
  result = stem
  var k = 1
  while nameKey(result) in used:
    inc k
    result = stem & " " & $k
  used.add nameKey(result)

proc alignHeader(fields: seq[string]; width: int): tuple[ok: bool; names: seq[string]] =
  ## `fields` cut into `width` consecutive groups, each joined by a space,
  ## that are as many known names as possible; a group of several fields must
  ## be a known name. For a header whose names hold spaces in a file cut at
  ## spaces: "Sail line" is one name, not two.
  const MaxGroup = 4
  let n = fields.len
  if width <= 0 or n < width or n > MaxGroup * width: return
  var best = newSeq[seq[int]](n + 1)
  var pick = newSeq[seq[int]](n + 1)
  for i in 0 .. n:
    best[i] = newSeq[int](width + 1)
    pick[i] = newSeq[int](width + 1)
    for j in 0 .. width: best[i][j] = -1
  best[0][0] = 0
  for i in 1 .. n:
    for j in 1 .. min(i, width):
      for k in 1 .. min(MaxGroup, i):
        if best[i - k][j - 1] >= 0:
          let group = fields[i - k ..< i].join(" ")
          let known = knownHeader(group)
          if k == 1 or known:
            let score = best[i - k][j - 1] + (if known: 1 else: 0)
            if score > best[i][j]:
              best[i][j] = score
              pick[i][j] = k
  if best[n][width] < 0: return
  var i = n
  var j = width
  var rev: seq[string] = @[]
  while j > 0:
    let k = pick[i][j]
    rev.add fields[i - k ..< i].join(" ")
    i -= k
    dec j
  result.ok = true
  for g in countdown(rev.high, 0): result.names.add rev[g]

proc fitHeaderNames*(fields: seq[string]; width: int; spaces: bool): seq[string] {.raises: [], gcsafe.} =
  result = newSeq[string](max(width, 0))
  for c in 0 ..< result.len: result[c] = "Column " & $(c + 1)
  if not spaces or fields.len <= width:
    for c in 0 ..< min(result.len, fields.len): result[c] = fields[c]
  else:
    let fit = alignHeader(fields, width)
    if fit.ok: result = fit.names
