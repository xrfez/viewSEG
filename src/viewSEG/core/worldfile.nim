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
  ## All six numbers are finite and the pixels have an area.
  let det = t.determinant
  for x in [t.a, t.b, t.c, t.d, t.e, t.f]:
    if not x.finiteNumber:
      return false
  det.finiteNumber and det != 0.0

func parseNumber(s: string, value: var float64): bool =
  ## A plain decimal number: digits, a sign, a point and an exponent only (no comma, no
  ## underscore, no "nan" or "inf"). False when it is anything else or does not fit.
  if s.len == 0 or s.len > 64:
    return false
  var digits = false
  for ch in s:
    case ch
    of '0' .. '9':
      digits = true
    of '+', '-', '.', 'e', 'E':
      discard
    else:
      return false
  digits and parseFloat(s, value) == s.len and value.finiteNumber

func parseWorldFile*(text: string): WorldFileOutcome =
  ## The transform a world file states. Its six lines are A D B E C F: the pixel width, the
  ## two rotation terms, the (usually negative) pixel height, and the map position of the
  ## CENTRE of the top-left pixel, which is moved here to its corner. Blank lines before the
  ## first and after the last number are allowed; a blank line between them, a seventh
  ## line, a line that is not a plain number (a decimal comma too), NaN, infinity and a
  ## transform with no pixel area are refused.
  result = WorldFileOutcome()
  if text.len > MaxWorldFileBytes:
    result.problem = "its world file is " & $text.len & " bytes; at most " &
      $MaxWorldFileBytes & " are read"
    return
  var lines = text.splitLines
  for i in 0 ..< lines.len:
    lines[i] = lines[i].strip
  var first = 0
  var last = lines.high
  while first <= last and lines[first].len == 0:
    inc first
  while last >= first and lines[last].len == 0:
    dec last
  let count = last - first + 1
  if count != 6:
    result.problem = "its world file has " & $max(count, 0) &
      " lines of numbers instead of 6"
    return
  var v: array[6, float64]
  for i in 0 ..< 6:
    let line = lines[first + i]
    if line.len == 0:
      result.problem = "its world file has a blank line between its numbers"
      return
    if not parseNumber(line, v[i]):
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

func parsePrj*(text: string): PrjOutcome =
  ## The WKT of a `.prj` file, if it can be kept in a project (`wktProblem`). Whether the
  ## coordinate library understands it is for the library to say.
  result = PrjOutcome()
  let wkt = text.strip
  if wkt.len == 0:
    result.problem = "its .prj file is empty"
    return
  for ch in wkt:
    if ch == '\0':
      result.problem = "its .prj file holds a zero byte, so it is not text"
      return
  let why = wktProblem(wkt)
  if why.len > 0:
    result.problem = "its .prj file cannot be kept: " & why
    return
  result.ok = true
  result.wkt = wkt
