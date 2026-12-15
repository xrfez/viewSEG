## Field scanning of a shot log's text: where each field of a line starts and
## stops (a quoted field may hold the delimiter and doubled quotes), the
## delimiter's character, and a field's text with its quotes removed. Plain
## functions on a text slice; `core/shotlog` parses, edits and guesses with them.

import shotmodel

func fitsOffset*(v: int): bool {.inline.} =
  ## Whether `v` is a text offset a field bound can hold (`0 .. high(int32)`).
  v >= 0 and v <= high(int32)

func delimChar*(d: Delimiter): char =
  ## The character that separates fields for `d` (a space for `dlSpaces`).
  case d
  of dlComma: ','
  of dlTab: '\t'
  of dlSemicolon: ';'
  of dlSpaces: ' '

func closeQuote(text: string; open, stop: int): int =
  ## Index just after the quote that closes the one at `open`, or `stop`.
  result = open + 1
  while result < stop:
    if text[result] == '"':
      if result + 1 < stop and text[result + 1] == '"':
        result += 2
      else:
        inc result
        return
    else:
      inc result

proc scanFields*(text: string; start, stop: int; d: Delimiter; starts,
    stops: var seq[int32]) =
  ## Field bounds in `text[start ..< stop]`, quotes included. A run of
  ## spaces is one delimiter; a comma, tab or semicolon is one each, so an
  ## empty field is kept.
  if start >= stop: return
  if d == dlSpaces:
    var i = start
    while i < stop and text[i] == ' ': inc i
    while i < stop:
      let fs = i
      if text[i] == '"':
        i = closeQuote(text, i, stop)
      else:
        while i < stop and text[i] != ' ': inc i
      if not fitsOffset(fs) or not fitsOffset(i): return
      starts.add int32(fs)
      stops.add int32(i)
      while i < stop and text[i] == ' ': inc i
  else:
    let ch = delimChar(d)
    var i = start
    while true:
      let fs = i
      if i < stop and text[i] == '"':
        i = closeQuote(text, i, stop)
      else:
        while i < stop and text[i] != ch: inc i
      if not fitsOffset(fs) or not fitsOffset(i): return
      starts.add int32(fs)
      stops.add int32(i)
      if i < stop and text[i] == ch: inc i
      else: break

proc unquoteRange*(text: string; a, b: int): string =
  ## The text of `text[a ..< b]`; a field in quotes loses them and its doubled
  ## quotes become one. Empty when the range is empty.
  if b - a >= 2 and text[a] == '"' and text[b - 1] == '"':
    result = newStringOfCap(b - a - 2)
    var i = a + 1
    let last = b - 1
    while i < last:
      if text[i] == '"' and i + 1 < last and text[i + 1] == '"':
        result.add '"'
        i += 2
      else:
        result.add text[i]
        inc i
  elif b > a:
    result = text.substr(a, b - 1)
