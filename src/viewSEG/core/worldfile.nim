## The small sidecar files that place a picture: a world file (six numbers) and a `.prj`
## (a coordinate system as WKT). Pure: the caller reads the file and gives its text; nothing
## here touches a file or a coordinate library, and no input raises.
##
## `Affine` is the pixel-to-map transform every placing source is turned into.

import std/[parseutils, strutils]
import crsdef

const
  MaxWorldFileBytes* = 4096         ## the longest world file read
  WorldFileExtensions* = [".tfw", ".tifw", ".wld", ".TFW", ".TIFW", ".WLD"]
    ## the world files looked for beside a picture, in this order
  PrjExtensions* = [".prj", ".PRJ"] ## the `.prj` files looked for, in this order

type
  Affine* = object
    ## A pixel-to-map transform, from the corner of the picture's top-left pixel:
    ## `x = a*col + b*row + c`, `y = d*col + e*row + f`.
    a*, b*, c*, d*, e*, f*: float64

  WorldFileOutcome* = object
    ## `ok` with `affine`, or not `ok` with `problem` saying why in a sentence.
    ok*: bool
    affine*: Affine
    problem*: string
    notes*: seq[string] ## what was skipped or ignored, in a sentence each

  PrjOutcome* = object
    ok*: bool
    wkt*: string ## the text with its outer blanks cut off
    problem*: string

func finiteNumber*(x: float64): bool =
  ## False for NaN and both infinities.
  x - x == 0.0 # NaN and the infinities give NaN

func apply*(t: Affine, col, row: float64): tuple[x, y: float64] =
  ## The map position of the picture position (`col`, `row`).
  (t.a * col + t.b * row + t.c, t.d * col + t.e * row + t.f)

func determinant*(t: Affine): float64 =
  ## The area of one pixel, signed: 0 for a transform that flattens the picture.
  t.a * t.e - t.b * t.d

func isUsable*(t: Affine): bool =
  ## All six numbers are finite, the pixels have an area, and the inverse transform is
  ## finite too (a pixel of 1e-160 has an area of 0 or inf as far as the map is concerned).
  let det = t.determinant
  for x in [t.a, t.b, t.c, t.d, t.e, t.f]:
    if not x.finiteNumber:
      return false
  if not det.finiteNumber or det == 0.0:
    return false
  let inv = 1.0 / det
  for x in [inv, t.e * inv, t.b * inv, t.d * inv, t.a * inv, (t.b * t.f - t.e * t.c) * inv,
      (t.d * t.c - t.a * t.f) * inv]:
    if not x.finiteNumber:
      return false
  true

const
  MaxExponentChars = 8  ## Longest exponent text, without its sign.
  MaxExponentDigits = 3 ## Most digits of an exponent, after its leading zeros.

func parseNumber(s: string, value: var float64): bool =
  ## A plain decimal number: digits, a sign, a point and an exponent only (no comma, no
  ## underscore, no "nan" or "inf"). False when it is anything else or does not fit.
  if s.len == 0 or s.len > 64:
    return false
  var digits = false
  var inExp = false
  for ch in s:
    case ch
    of '0' .. '9':
      if not inExp:
        digits = true
    of 'e', 'E':
      inExp = true
    of '+', '-', '.':
      discard
    else:
      return false
  if not digits:
    return false
  # The standard library's `parseFloat` overflows its exponent (a signed overflow) once it
  # has 19 digits, and reads such a text as another finite number. No value this reader
  # accepts needs more than three significant exponent digits (a positive exponent past 999
  # reads as 0.0 for a mantissa that is a multiple of 2^64, before the library's infinity
  # case), so a longer exponent is refused before the call: at most 8 characters after the
  # `e`, and at most three of them after the sign and the leading zeros. Only digits before
  # the `e` count as the mantissa's.
  let e = s.find({'e', 'E'})
  if e >= 0:
    var at = e + 1
    if at < s.len and s[at] in {'+', '-'}:
      inc at
    if s.len - at > MaxExponentChars:
      return false
    while at < s.len and s[at] == '0':
      inc at
    if s.len - at > MaxExponentDigits:
      return false
  parseFloat(s, value) == s.len and value.finiteNumber

func parseWorldFile*(text: string): WorldFileOutcome =
  ## The transform a world file states. Its six lines are A D B E C F: the pixel width, the
  ## two rotation terms, the (usually negative) pixel height, and the map position of the
  ## CENTRE of the top-left pixel, which is moved here to its corner. A byte order mark and
  ## blank lines are skipped and lines after the sixth number are ignored; fewer than six
  ## numbers, a line that is not a plain number (a decimal comma too), NaN, infinity and a
  ## transform with no pixel area are refused.
  result = WorldFileOutcome()
  if text.len > MaxWorldFileBytes:
    result.problem = "its world file is " & $text.len & " bytes; at most " &
      $MaxWorldFileBytes & " are read"
    return
  # Blank lines anywhere and a leading byte order mark are skipped; lines after the sixth
  # number are not read. Both are said in a note.
  var lines: seq[string] = @[]
  var blankBetween = false
  var extra = false
  for raw in (if text.startsWith("\xEF\xBB\xBF"): text[3 .. ^1] else: text).splitLines:
    let line = raw.strip
    if line.len == 0:
      if lines.len in 1 .. 5:
        blankBetween = true
    elif lines.len < 6:
      lines.add line
    else:
      extra = true
      break
  if lines.len < 6:
    result.problem = "its world file has only " & $lines.len & " lines of numbers; 6 are needed"
    return
  var v: array[6, float64]
  for i in 0 ..< 6:
    if not parseNumber(lines[i], v[i]):
      result.problem = "line " & $(i + 1) & " of its world file is not a plain number"
      return
  # A D B E C F: the position is the centre of the top-left pixel.
  var t = Affine(a: v[0], d: v[1], b: v[2], e: v[3])
  t.c = v[4] - (t.a + t.b) / 2
  t.f = v[5] - (t.d + t.e) / 2
  if not t.isUsable:
    result.problem = "its world file gives the pixels no area"
    return
  result.ok = true
  result.affine = t
  if blankBetween:
    result.notes.add "its world file has blank lines between its numbers; they were skipped"
  if extra:
    result.notes.add "its world file has lines after the sixth number; they were ignored"

func wktTextProblem*(wkt: string): string =
  ## Why `wkt` cannot be taken from a picture's sidecar or tag: "" when it can. It is what
  ## `wktProblem` says, and a control character (below 0x20 but a tab, CR or LF; a zero
  ## byte too) is refused as well.
  result = wktProblem(wkt)
  if result.len > 0:
    return
  for ch in wkt:
    if ch < ' ' and ch notin {'\t', '\r', '\n'}:
      return "its definition holds a control character (code " & $ord(ch) & ")"

func parsePrj*(text: string): PrjOutcome =
  ## The WKT of a `.prj` file, if it can be kept in a project (`wktProblem`). Whether the
  ## coordinate library understands it is for the library to say.
  result = PrjOutcome()
  let wkt = text.strip
  if wkt.len == 0:
    result.problem = "its .prj file is empty"
    return
  let why = wktTextProblem(wkt)
  if why.len > 0:
    result.problem = "its .prj file cannot be kept: " & why
    return
  result.ok = true
  result.wkt = wkt
