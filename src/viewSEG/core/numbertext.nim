## The one reader that turns text into a float. The standard library's `parseFloat` adds up
## the exponent digits with no overflow check (fixed upstream only on devel): "1e9223372036854775808"
## and "1e18446744073709551616" read as 1.0, and their negative forms as 1.0 instead of 0.0.
## Every place in viewSEG that reads a float from text calls this module instead, so such a
## text is refused rather than read as another number.
##
## Apart from that, a number reads exactly as it does in `std/parseutils`: the same accepted
## forms (including "inf" and "nan"), the same consumed length, no allocation.

import std/parseutils

const
  MaxExponentDigits* = 3
    ## Most digits an exponent may have after its leading zeros: "1e1000" is refused, not
    ## read as infinity.
  MaxExponentChars* = 8
    ## Most characters an exponent may have, leading zeros included, without its sign.
  MaxMantissaChars* = 480
    ## Most characters (digits, point, underscore) a mantissa may have after its sign. The
    ## library's slow path copies at most 494 characters, the sign and the digits (not the
    ## point or an underscore), into a buffer and drops the rest without adjusting the
    ## exponent: 495 of sign and digits is the first length misread. 480 keeps a margin and
    ## holds every whole number of 480 digits.
  Mantissa = block:
    var table: array[char, bool]
    for c in {'0' .. '9', '.', '_'}:
      table[c] = true
    table

func numberFits(s: openArray[char], start: int): bool =
  ## False when the number at `start` has a mantissa of more than `MaxMantissaChars`
  ## characters, an exponent of more than `MaxExponentChars` characters or
  ## `MaxExponentDigits` digits after its leading zeros, or an exponent sign with nothing
  ## after it in `s` (the library would read the byte past a view). Only these are looked
  ## at; the library decides whether the rest is a number. One walk, no allocation.
  let n = s.len
  var i = start
  if i < n and (s[i] == '+' or s[i] == '-'):
    inc i
  let mantissa = i
  while i < n and Mantissa[s[i]]:
    inc i
  result = i - mantissa <= MaxMantissaChars
  if result and i < n and (s[i] == 'e' or s[i] == 'E'):
    inc i
    if i < n and (s[i] == '+' or s[i] == '-'):
      inc i
      result = i < n
    let first = i
    while i < n and s[i] == '0':
      inc i
    let digits = i
    while i < n and (s[i] in {'0' .. '9', '_'}):
      inc i
    result = result and i - digits <= MaxExponentDigits and i - first <= MaxExponentChars

func parseFloatGuarded*(s: openArray[char], value: var float, start = 0): int =
  ## Reads a float at `start` like `parseutils.parseFloat`: the number of characters
  ## consumed, and 0 when there is no number. A number whose exponent has more than
  ## `MaxExponentDigits` significant digits, or more than `MaxExponentChars` characters, is
  ## a failure (0), not infinity or zero, because the library's reading of it is not
  ## trustworthy. So is a mantissa of more than `MaxMantissaChars` characters, which the
  ## library cuts short ("1" and 600 zeros, then "e-500", reads as 1e-7, not 1.0). `value` is not written by the guard; the library may write it when the
  ## text is not a number.
  if start < 0 or start > s.len or not numberFits(s, start):
    result = 0
  else:
    result = parseutils.parseFloat(s.toOpenArray(start, s.high), value)

func toFloatGuarded*(s: string): float =
  ## Reads the whole of `s` as a float like `strutils.parseFloat` ("inf" and "nan" too).
  ## Raises `ValueError` when `s` is not wholly a number, and for a number that
  ## `parseFloatGuarded` refuses.
  result = 0.0
  let n = parseFloatGuarded(s, result)
  if n != s.len or n == 0:
    raise newException(ValueError, "invalid float: " & s)
