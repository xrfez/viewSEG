## The chooser's search over the list of coordinate systems. **Pure:** no
## coordinate library, no window; it works on `CrsRow` values and gives the
## indices of the rows to show.
##
## A query is words (letters and digits; anything else separates them, and so
## does the place where letters meet digits, in the query and in the rows: "nad 83"
## finds "NAD83"). Each word must be the beginning of a word of the row's name,
## area of use, code or unit ("texas south central", "nad83 utm 14n", "ftus",
## "metres"), case ignored; common Latin accents count as their plain letters
## ("reunion" finds "Réunion"). A number, "EPSG:" and a number, or "epsg2278"
## finds the code. Ranking: the exact code first, then
## rows whose name starts with the words in order, then the others; within a
## rank by the code's number. At most `MaxCrsMatches` come back.

import ../core/crsrows

const
  MaxCrsMatches* = 200 ## how many rows a search gives at most
  NumberBits = 28
  IndexBits = 24

type CrsFilters* = object
  ## Which kinds of system a search may give.
  projected*: bool = true
  geographic*: bool
  deprecated*: bool ## deprecated systems too

type CharClass = enum
  ccOther ## separates words
  ccLetter
  ccDigit

func foldedAccent(second: char): char =
  ## The ASCII letter for the Latin accent whose UTF-8 form is 0xC3 and `second`
  ## (à, é, ñ, Ü, ... and their capitals); '\0' for any other.
  case ord(second) + 0x40 # the code point, U+00C0 to U+00FF
  of 0xC0..0xC5, 0xE0..0xE5: 'a'
  of 0xC7, 0xE7: 'c'
  of 0xC8..0xCB, 0xE8..0xEB: 'e'
  of 0xCC..0xCF, 0xEC..0xEF: 'i'
  of 0xD1, 0xF1: 'n'
  of 0xD2..0xD6, 0xF2..0xF6: 'o'
  of 0xD9..0xDC, 0xF9..0xFC: 'u'
  of 0xDD, 0xFD, 0xFF: 'y'
  else: '\0'

func next(text: string; i: int; c: var char; n: var int) {.inline.} =
  ## The character at `i` as matching sees it, and how many bytes it takes: case
  ## folded, a common Latin accent folded to ASCII, any other byte of 128 and
  ## above as it is.
  c = text[i]
  n = 1
  if c in {'A'..'Z'}: c = char(ord(c) + 32)
  elif c == '\xC3' and i + 1 < text.len:
    let f = foldedAccent(text[i + 1])
    if f != '\0':
      c = f
      n = 2

func classOf(c: char): CharClass {.inline.} =
  if c in {'0'..'9'}: ccDigit
  elif c in {'a'..'z'} or ord(c) >= 128: ccLetter
  else: ccOther

func queryWords(query: string): seq[string] =
  ## The query's words, folded: split at anything that is no letter or digit and
  ## where letters meet digits.
  var w = ""
  var prev = ccOther
  var i = 0
  while i < query.len:
    var c = ' '
    var n = 1
    next(query, i, c, n)
    let cl = classOf(c)
    if cl != prev and w.len > 0:
      result.add w
      w = ""
    if cl != ccOther: w.add c
    prev = cl
    i += n
  if w.len > 0: result.add w

func startsAt(text: string; at: int; word: string): bool {.inline.} =
  ## Whether `text` from `at` begins with `word` (folded).
  var j = at
  for k in 0 ..< word.len:
    if j >= text.len: return false
    var c = ' '
    var n = 1
    next(text, j, c, n)
    if c != word[k]: return false
    j += n
  true

func hasWordPrefix(text, word: string): bool =
  ## Whether a word of `text` begins with `word`.
  var i = 0
  var prev = ccOther
  while i < text.len:
    var c = ' '
    var n = 1
    next(text, i, c, n)
    let cl = classOf(c)
    if cl != ccOther and cl != prev and startsAt(text, i, word): return true
    prev = cl
    i += n

func startsWithWords(text: string; words: seq[string]): bool =
  ## Whether the words of `text`, from its first, begin with `words` in order.
  var i = 0
  var k = 0
  while k < words.len:
    var c = ' '
    var n = 1
    while i < text.len:
      next(text, i, c, n)
      if classOf(c) != ccOther: break
      i += n
    if i >= text.len or not startsAt(text, i, words[k]): return false
    let cl = classOf(c)
    while i < text.len:
      next(text, i, c, n)
      if classOf(c) != cl: break
      i += n
    inc k
  true

func unitWord(unit: CatalogUnit; word: string): bool =
  ## Whether `word` names the unit in a way its library name does not: "metres",
  ## "ftus", "usft", "ft", "feet", "intl". ("foot", "survey", "us" and "metre" are
  ## beginnings of the library's own names.)
  case unit
  of cuMetres: word in ["meter", "meters", "metres"]
  of cuFtUs: word in ["ftus", "usft", "ft", "feet"]
  of cuFt: word in ["ft", "feet", "intl", "international"]
  of cuOther: false

func codeWanted(words: seq[string]): int =
  ## The number a query names as a code ("2278", "epsg:2278", "epsg2278"); -1 when
  ## it is not one.
  result = -1
  let last = words.len - 1
  if last in 0 .. 1 and (last == 0 or words[0] == "epsg") and words[last].len in 1 .. 9:
    var n = 0
    for c in words[last]:
      if c notin {'0'..'9'}: return -1
      n = n * 10 + ord(c) - ord('0')
    result = n

func key(rank, number, index: int): int {.inline.} =
  (rank shl (NumberBits + IndexBits)) or (min(number, (1 shl NumberBits) - 1) shl IndexBits) or
    index

func allows(r: CrsRow; f: CrsFilters): bool {.inline.} =
  (f.deprecated or not r.deprecated) and
    (if r.kind == rkProjected: f.projected else: f.geographic)

func rankOf(r: CrsRow; words: seq[string]; wanted: int): int =
  ## 0 for the code asked for, 1 for a name that starts with the words, 2 for any
  ## other row that has every word; -1 for a row that does not.
  if wanted >= 0 and r.number == wanted: return 0
  result = 2
  for w in words:
    if not (hasWordPrefix(r.name, w) or hasWordPrefix(r.areaName, w) or
        hasWordPrefix(r.code, w) or hasWordPrefix(r.unitName, w) or r.unit.unitWord(w)):
      return -1
  if words.len > 0 and startsWithWords(r.name, words): result = 1

func searchCrs*(rows: openArray[CrsRow]; query: string; filters = CrsFilters()): seq[int] =
  ## The indices into `rows` of the best `MaxCrsMatches` systems for `query`
  ## that the filters allow, best first. An empty query gives the first by code
  ## number. Nothing is allocated per row.
  let words = queryWords(query)
  let wanted = codeWanted(words)
  var best: seq[int] = newSeqOfCap[int](MaxCrsMatches + 1)       # keys, sorted
  if rows.len < (1 shl IndexBits):
    for i in 0 ..< rows.len:
      let rank = if rows[i].allows(filters): rankOf(rows[i], words, wanted) else: -1
      if rank >= 0:
        let k = key(rank, rows[i].number, i)
        if best.len < MaxCrsMatches or k < best[^1]:
          var at = best.len
          best.add k
          while at > 0 and best[at - 1] > k:
            best[at] = best[at - 1]
            dec at
          best[at] = k
          if best.len > MaxCrsMatches: best.setLen MaxCrsMatches
  result = newSeq[int](best.len)
  for j, k in best:
    result[j] = k and ((1 shl IndexBits) - 1)
