## Map guessing for a shot log: `guessMap` samples the raw rows of a text and
## proposes the delimiter, the lines to skip, whether a header is there, a role
## per column, the units and the decimal convention. It only reads the text it
## is given; `core/shotlog` re-exports it and applies the map.

import std/strutils
import shotmodel
import cellnumbers
import fieldscan
import headers
import timeguess

proc countDelim(text: string; a, b: int; ch: char): int =
  var i = a
  var inQuote = false
  while i < b:
    if text[i] == '"':
      if inQuote and i + 1 < b and text[i + 1] == '"': i += 2
      else:
        inQuote = not inQuote
        inc i
    else:
      if not inQuote and text[i] == ch: inc result
      inc i

func firstChar(text: string; a, b: int): char =
  var i = a
  while i < b and text[i] == ' ': inc i
  if i < b: text[i] else: '\0'

type NumShape = enum
  nsBlank, nsInt, nsDot, nsComma, nsOther

func numShape(s: string): NumShape =
  ## `digits`, `digits.digits` or `digits,digits`, with an optional sign.
  let t = s.strip
  if t.len == 0: return nsBlank
  var i = 0
  if t[0] in {'+', '-'}: inc i
  if i >= t.len or t[i] notin Digits: return nsOther
  while i < t.len and t[i] in Digits: inc i
  if i == t.len: return nsInt
  let sep = t[i]
  if sep notin {'.', ','}: return nsOther
  inc i
  if i >= t.len or t[i] notin Digits: return nsOther
  while i < t.len and t[i] in Digits: inc i
  if i != t.len: nsOther elif sep == '.': nsDot else: nsComma

proc fieldText(text: string; a, b: int): string =
  unquoteRange(text, a, b)

proc lineDelimiter(text: string; a, b: int): Delimiter =
  ## The delimiter of one line, from counts outside quotes: a tab only when
  ## the tab count is positive and at least the comma count and the semicolon
  ## count (so `X`, a tab, `Y,Z,W` is a comma), else a semicolon when it beats
  ## commas, else a comma if any, else runs of spaces.
  let tabs = countDelim(text, a, b, '\t')
  let semis = countDelim(text, a, b, ';')
  let commas = countDelim(text, a, b, ',')
  if tabs > 0 and tabs >= commas and tabs >= semis: dlTab
  elif semis > commas and semis > 0: dlSemicolon
  elif commas > 0: dlComma
  else: dlSpaces

proc cellsFit(role: ColumnRole; cells: openArray[string]): bool =
  ## Whether most non-empty cells read as `role`: whole numbers for SEQ, FFID,
  ## Index and GPSTB, numbers for the number columns. Text columns fit.
  var n, bad = 0
  for c in cells:
    if not c.isEmptyOrWhitespace:
      inc n
      case role
      of crSequence, crFileNumber, crPointIndex, crGpsMicros:
        if not parseWhole(c, true).ok: inc bad
      of crSailLine, crSourceLine, crShotPoint, crSourceDepth, crWaterDepth, crX, crY,
          crZ, crUphole:
        if numShape(c) == nsOther and not parseNum(c).ok: inc bad
      else: discard
  bad * 2 <= n

proc guessMap*(text: string): ShotLogMap {.raises: [].} =
  ## A starting map: delimiter, lines to skip, whether a header is there,
  ## and a role per column. The delimiter is scored over the header line, when
  ## one is found, and up to twelve data rows: candidates run tab, semicolon,
  ## comma, spaces, each scoring the most of those lines that share one field
  ## count of at least two, a later one replacing an earlier only on a higher
  ## score, and every score of zero leaving the header line's own delimiter or
  ## spaces, so a header `X`, a tab, `Y` over a data row `1,2` keeps tab, the
  ## header's two fields tying the row's two. Header names are matched ignoring case,
  ## spaces, underscores and a leading number prefix such as `07_`. When the
  ## header has more names than the rows have columns (names with spaces, in
  ## a file cut at spaces), the names are grouped to fit, and a header that
  ## cannot be fitted names nothing. A name that is not known, and every
  ## column when there is no header, is judged from the first data rows: an
  ## ISO date-time is Time (UTC). Whole microseconds are GPSTB only under a
  ## header that says GPS, and Time (UTC) (`epoch microseconds`) only under
  ## one that says UTC, Unix, epoch or posix; under any other header, or none,
  ## the number cannot tell GPS from Unix, so the column is user defined and
  ## `timeNote` and `shots` ask which it is. A role whose cells do not read
  ## as that role is not assigned, a system column found twice is kept once,
  ## and the other columns are user defined, named by their header. Of the
  ## columns that read as a time, the first whose form the sampled rows
  ## decide is Time (UTC), its pattern `dateTimePattern` (with none decided,
  ## the only one, with no pattern, unless GPSTB is there); the others are
  ## user defined. The clock stays UTC and the length unit stays metres
  ## unless a header says feet.
  result = initShotLogMap()
  if text.len > high(int32): return
  var phys = 0
  var keptPhys: seq[int] = @[]
  var keptStart: seq[int] = @[]
  var keptStop: seq[int] = @[]
  var i = 0
  let n = text.len
  while i < n and keptPhys.len < 80:
    let start = i
    var j = i
    while j < n and text[j] != '\n' and text[j] != '\r': inc j
    let stop = j
    if j < n and text[j] == '\r':
      inc j
      if j < n and text[j] == '\n': inc j
    elif j < n and text[j] == '\n':
      inc j
    if stop > start and firstChar(text, start, stop) != '#':
      keptPhys.add phys
      keptStart.add start
      keptStop.add stop
    inc phys
    i = j
  var headerAt = -1
  var headerDelim = dlSpaces
  for k in 0 ..< keptStart.len:
    let d = lineDelimiter(text, keptStart[k], keptStop[k])
    var starts: seq[int32] = @[]
    var stops: seq[int32] = @[]
    scanFields(text, keptStart[k], keptStop[k], d, starts, stops)
    var names = 0
    for c in 0 ..< starts.len:
      if nameLike(fieldText(text, starts[c].int, stops[c].int)): inc names
    if names >= 2:
      headerAt = k
      headerDelim = d
      break
  let dataFrom = if headerAt >= 0: headerAt + 1 else: 0
  var judged: seq[int] = @[]
  if headerAt >= 0: judged.add headerAt
  for k in dataFrom ..< min(keptStart.len, dataFrom + 12): judged.add k
  result.delimiter = if headerAt >= 0: headerDelim else: dlSpaces
  var bestScore = 0
  for d in [dlTab, dlSemicolon, dlComma, dlSpaces]:
    var perLine: seq[int] = @[]
    for k in judged:
      var starts: seq[int32] = @[]
      var stops: seq[int32] = @[]
      scanFields(text, keptStart[k], keptStop[k], d, starts, stops)
      perLine.add starts.len
    var score = 0
    for c in perLine:
      if c >= 2:
        var same = 0
        for e in perLine:
          if e == c: inc same
        score = max(score, same)
    if score > bestScore:
      bestScore = score
      result.delimiter = d
  var samples: seq[seq[string]] = @[]
  var counts: seq[int] = @[]
  var taken = 0
  for k in dataFrom ..< keptStart.len:
    if taken < SampleRows:
      var starts: seq[int32] = @[]
      var stops: seq[int32] = @[]
      scanFields(text, keptStart[k], keptStop[k], result.delimiter, starts, stops)
      if starts.len > samples.len: samples.setLen starts.len
      for c in 0 ..< starts.len:
        samples[c].add fieldText(text, starts[c].int, stops[c].int)
      counts.add starts.len
      inc taken
  var width = 0
  var mostSeen = 0
  for c in counts:
    var same = 0
    for d in counts:
      if d == c: inc same
    if same > mostSeen:
      mostSeen = same
      width = c
  var headerNames: seq[string] = @[]
  if headerAt >= 0:
    result.hasHeader = true
    result.skipLines = keptPhys[headerAt]
    var hStart: seq[int32] = @[]
    var hStop: seq[int32] = @[]
    scanFields(text, keptStart[headerAt], keptStop[headerAt], result.delimiter,
      hStart, hStop)
    var fieldsOf: seq[string] = @[]
    for c in 0 ..< hStart.len:
      fieldsOf.add fieldText(text, hStart[c].int, hStop[c].int).strip
    if width == 0: width = fieldsOf.len
    headerNames = fitHeaderNames(fieldsOf, width, result.delimiter == dlSpaces)
  else:
    result.hasHeader = false
    result.skipLines = if keptPhys.len > 0: keptPhys[0] else: 0
  if samples.len < width: samples.setLen width
  result.roles = newSeq[ColumnRole](width)
  result.names = newSeq[string](width)
  var seenRoles: set[ColumnRole] = {}
  var timeCols: seq[int] = @[] ## columns that read as Time (UTC)
  var decided: seq[int] = @[] ## those whose cells decide a pattern
  var patterns = newSeq[string](width)
  var splitNamed = 0
  for c in 0 ..< width:
    var role = crText
    let name = if c < headerNames.len: headerNames[c] else: ""
    let cells = samples[c]
    var split = false
    if name.len > 0:
      role = roleOfName(name)
      split = role == crText and isSplitName(name)
      if mentionsFeet(name): result.lengthUnit = luFeet
    if split:
      inc splitNamed
    else:
      let utcName = name.len > 0 and utcHeader(name)
      var skipTime = false ## the header says GPS over cells that are not GPSTB
      if role in {crText, crTime, crGpsMicros} and name.len > 0 and gpsHeader(name):
        role = if gpsPlausible(cells): crGpsMicros else: crText
        skipTime = role == crText
      elif role in {crText, crTime} and not utcName and microsLike(cells):
        role = crText # GPS or Unix microseconds: the user is asked (`timeAsk`)
        skipTime = true
      if role == crText and not skipTime and detectWith(cells, utcName).len > 0:
        role = crTime
      if role == crTime:
        patterns[c] = detectWith(cells, utcName)
        if patterns[c].len > 0: decided.add c
        elif not timeLike(cells): role = crText
        if role == crTime: timeCols.add c
      elif role != crText and not cellsFit(role, cells): role = crText
    if role == crTime:
      result.roles[c] = crTime
    else:
      if roleUnique(role) and role in seenRoles: role = crText
      if roleUnique(role): seenRoles.incl role
      result.roles[c] = role
  if result.delimiter != dlComma:
    var commaDec, dotDec = false
    for col in samples:
      var numeric = false
      var other = false
      var colComma, colDot = false
      for cell in col:
        let shape = numShape(cell)
        if shape == nsOther:
          other = true
          break
        elif shape == nsComma:
          numeric = true
          colComma = true
        elif shape == nsDot:
          numeric = true
          colDot = true
        elif shape == nsInt:
          numeric = true
      if numeric and not other:
        if colComma: commaDec = true
        if colDot: dotDec = true
    if commaDec and not dotDec:
      result.decimalComma = true
  var keep = -1
  if decided.len > 0: keep = decided[0]
  elif timeCols.len == 1: keep = timeCols[0]
  elif timeCols.len > 1: result.timeSplit = tsFound
  if keep >= 0 and patterns[keep].len == 0 and crGpsMicros in seenRoles:
    keep = -1 # GPSTB is the time: an undecided form is user defined (`timeNote`)
  for c in timeCols:
    if c != keep: result.roles[c] = crText
  if keep >= 0: result.dateTimePattern = patterns[keep]
  if splitNamed >= 3: result.timeSplit = tsFound
  var used: seq[string] = @[]
  for c in 0 ..< width:
    if result.roles[c] == crText:
      if c < headerNames.len and headerNames[c].len > 0:
        result.names[c] = uniqueName(headerNames[c], used, c)
