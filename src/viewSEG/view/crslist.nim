## The chooser's search over the list of coordinate systems. **Pure:** no
## coordinate library, no window; it works on `CrsRow` values and gives the
## indices of the rows to show.
##
## A query is words (letters and digits; anything else separates them). Each
## word must be the beginning of a word of the row's name, area of use or code
## ("texas south central", "nad83 utm 14n", "ftus"), case ignored. A number, or
## "EPSG:" and a number, finds the code. Ranking: the exact code first, then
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

func isWordChar(c: char): bool {.inline.} =
  c in {'a'..'z', 'A'..'Z', '0'..'9'}

func lower(c: char): char {.inline.} =
  if c in {'A'..'Z'}: char(ord(c) + 32) else: c

func queryWords(query: string): seq[string] =
  ## The query's words in lower case.
  var w = ""
  for c in query:
    if isWordChar(c): w.add lower(c)
    elif w.len > 0:
      result.add w
      w = ""
  if w.len > 0: result.add w

func startsAt(text: string; at: int; word: string): bool {.inline.} =
  ## Whether `text` from `at` begins with `word` (lower case), ignoring case.
  if at + word.len > text.len: return false
  for k in 0 ..< word.len:
    if lower(text[at + k]) != word[k]: return false
  true

func hasWordPrefix(text, word: string): bool =
  ## Whether a word of `text` begins with `word`.
  var i = 0
  while i < text.len:
    if isWordChar(text[i]):
      if startsAt(text, i, word): return true
      while i < text.len and isWordChar(text[i]): inc i
    else: inc i

func startsWithWords(text: string; words: seq[string]): bool =
  ## Whether the words of `text`, from its first, begin with `words` in order.
  var i = 0
  var k = 0
  while k < words.len:
    while i < text.len and not isWordChar(text[i]): inc i
    if i >= text.len or not startsAt(text, i, words[k]): return false
    while i < text.len and isWordChar(text[i]): inc i
    inc k
  true

func codeWanted(words: seq[string]): int =
  ## The number a query names as a code ("2278", "epsg:2278"); -1 when it is not one.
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
        hasWordPrefix(r.code, w)):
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
