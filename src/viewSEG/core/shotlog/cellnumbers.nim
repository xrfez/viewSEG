## Guarded number reading for the cells of a shot log: whole numbers, floats and
## seconds as exact microseconds that refuse overflow instead of wrapping, the
## missing-value (sentinel) words of a column map, and GPS to UTC microseconds.
## Plain functions on text slices; the log, its rows and its time inference build
## on them in `core/shotlog`.

import std/[math, strutils]
from ../numbertext import parseFloatGuarded
import parseSEG
import shotmodel

const
  UsPerSec* = 1_000_000'i64
    ## microseconds in a second


func toPosixSeconds*(utcUs: int64): float64 {.inline.} =
  ## POSIX seconds of UTC microseconds since 1970, the unit of
  ## `TraceKeys.time`. The integer microseconds stay exact; this float is
  ## the seconds.
  float64(utcUs) / float64(UsPerSec)

func mulUs*(v: int64): tuple[ok: bool; us: int64] =
  ## `v` whole seconds as microseconds, or not ok when `v * UsPerSec` does not fit.
  const lim = high(int64) div UsPerSec
  const limLo = low(int64) div UsPerSec
  if v > lim or v < limLo: return
  (true, v * UsPerSec)

func add64*(a, b: int64): tuple[ok: bool; v: int64] =
  ## `a + b`, or not ok when the sum does not fit in an `int64`.
  if b > 0 and a > high(int64) - b: return
  if b < 0 and a < low(int64) - b: return
  (true, a + b)

func accDigit[T: int | int64](v: var T; digit: int): bool =
  ## False when the next digit would overflow `T`. `v` stays unchanged then.
  if digit notin 0 .. 9: return false
  if v > (high(T) - T(digit)) div 10: return false
  v = v * 10 + T(digit)
  true

proc gpsMicrosToUtcMicros*(gpsUs: int64): int64 {.raises: [].} =
  ## UTC microseconds since 1970 of `gpsUs` microseconds since the GPS
  ## epoch (1980-01-06). parseSEG exports `gpsMinusUtc` (GPS minus UTC,
  ## whole seconds) and `GpsEpochUnix`; the leap table itself is not
  ## exported, so the integer instant is `gpsUs` plus the epoch minus that
  ## offset. The float form `timestampToUnix` is the check, not the value.
  ## When that instant does not fit in an int64, the result is `low(int64)`,
  ## which is not a time in 1900..2200.
  var leap = 0
  try:
    leap = gpsMinusUtc(gpsUs)
  except CatchableError:
    let unix = timestampToUnix(gpsUs)
    let raw = round(float64(gpsUs) / 1e6 + float64(GpsEpochUnix) - unix)
    if raw != raw or raw < float64(low(int)) or raw > float64(high(int)):
      return low(int64)
    leap = int(raw)
  let epochUs = mulUs(GpsEpochUnix)
  let leapUs = mulUs(int64(leap))
  if not epochUs.ok or not leapUs.ok: return low(int64)
  let shifted = add64(gpsUs, epochUs.us)
  if not shifted.ok: return low(int64)
  let utc = add64(shifted.v, -leapUs.us)
  if not utc.ok: return low(int64)
  utc.v


const White = {' ', '\t', '\v', '\r', '\n', '\f'}

func trimSpan(s: openArray[char]): tuple[a, b: int] {.inline.} =
  result.a = 0
  result.b = s.len
  while result.a < result.b and s[result.a] in White: inc result.a
  while result.b > result.a and s[result.b - 1] in White: dec result.b

func copySpan(s: openArray[char]; a, b: int): string =
  result = newString(b - a)
  for i in a ..< b: result[i - a] = s[i]

func sameText(s: openArray[char]; a, b: int; lower: string): bool =
  if b - a != lower.len: return false
  for i in 0 ..< lower.len:
    if s[a + i].toLowerAscii != lower[i]: return false
  true

func dotDecimal(s: string; decimalComma: bool): string =
  ## `s`, with a comma written as a dot when `decimalComma`.
  if not decimalComma or ',' notin s: return s
  result = newString(s.len)
  for i, c in s:
    result[i] = if c == ',': '.' else: c

func parseSimple(s: openArray[char]; a, b: int; decimalComma: bool): tuple[ok: bool;
    value: float64] =
  var i = a
  if i >= b: return
  var neg = false
  if s[i] == '+': inc i
  elif s[i] == '-':
    neg = true
    inc i
  if i >= b or s[i] notin Digits: return
  var v = 0.0
  while i < b and s[i] in Digits:
    v = v * 10 + float64(ord(s[i]) - ord('0'))
    inc i
  let dec = if decimalComma: ',' else: '.'
  if i < b and s[i] == dec:
    inc i
    if i >= b: return
    var scale = 0.1
    while i < b and s[i] in Digits:
      v += float64(ord(s[i]) - ord('0')) * scale
      scale *= 0.1
      inc i
  if i != b: return
  if neg: v = -v
  (true, v)

func parseNum*(s: openArray[char]; decimalComma = false): tuple[ok: bool; value: float64] =
  ## The number in `s` (blanks around it allowed; a comma is the decimal mark when
  ## `decimalComma`), or not ok when `s` is blank or not wholly a number.
  let span = trimSpan(s)
  if span.a >= span.b: return (false, NaN)
  let simple = parseSimple(s, span.a, span.b, decimalComma)
  if simple.ok: return simple
  var n = 0.0
  if not decimalComma:
    let c = parseFloatGuarded(s.toOpenArray(span.a, span.b - 1), n)
    if c == span.b - span.a and c > 0: (true, n) else: (false, NaN)
  else:
    var comma = false
    for i in span.a ..< span.b:
      if s[i] == ',':
        comma = true
        break
    if not comma:
      let c = parseFloatGuarded(s.toOpenArray(span.a, span.b - 1), n)
      if c == span.b - span.a and c > 0: (true, n) else: (false, NaN)
    elif span.b - span.a <= 128:
      var buf: array[128, char]
      var k = 0
      for i in span.a ..< span.b:
        buf[k] = if s[i] == ',': '.' else: s[i]
        inc k
      let c = parseFloatGuarded(toOpenArray(buf, 0, k - 1), n)
      if c == k and c > 0: (true, n) else: (false, NaN)
    else:
      let t = dotDecimal(copySpan(s, span.a, span.b), true)
      let c = parseFloatGuarded(t, n)
      if c == t.len and c > 0: (true, n) else: (false, NaN)

func isMissing*(cell: openArray[char]; sentText: openArray[string];
    sentVal: openArray[float64]; decimalComma: bool): bool =
  ## Whether `cell` is blank, a number equal to one of `sentVal`, or text equal to one
  ## of `sentText` (lower case, as `sentinelLists` gives them).
  let span = trimSpan(cell)
  if span.a >= span.b: return true
  let num = parseNum(cell, decimalComma)
  if num.ok:
    for v in sentVal:
      if num.value == v: return true
  for u in sentText:
    if sameText(cell, span.a, span.b, u): return true
  false

proc parseWhole*(s: openArray[char]; decimalComma = false): tuple[ok: bool; value: int64] =
  ## The whole number in `s` (blanks and a sign allowed; a fraction of zeros only is
  ## dropped), or not ok when `s` is blank, has a nonzero fraction or any other
  ## character, or lies outside `-high(int64) .. high(int64)` (`low(int64)` itself is not ok:
  ## the magnitude is gathered first).
  let span = trimSpan(s)
  var i = span.a
  let n = span.b
  if i >= n: return
  var neg = false
  if s[i] == '+': inc i
  elif s[i] == '-':
    neg = true
    inc i
  if i >= n or s[i] notin Digits: return
  var v = 0'i64
  while i < n and s[i] in Digits:
    if not accDigit(v, ord(s[i]) - ord('0')): return
    inc i
  let dec = if decimalComma: ',' else: '.'
  if i < n and s[i] == dec:
    inc i
    if i >= n: return
    while i < n and s[i] == '0': inc i
  if i != n: return
  if neg: v = -v
  (true, v)

proc parseSecondsUs*(s: openArray[char]; decimalComma = false): tuple[ok: bool; us: int64] =
  ## Microseconds from a seconds field, digits only, so a fraction is not
  ## rounded through `float64`. At most six fraction digits, then half-up.
  let span = trimSpan(s)
  if span.a >= span.b: return
  var i = span.a
  var neg = false
  if s[i] == '+': inc i
  elif s[i] == '-':
    neg = true
    inc i
  if i >= span.b or s[i] notin Digits: return
  var whole = 0'i64
  while i < span.b and s[i] in Digits:
    if not accDigit(whole, ord(s[i]) - ord('0')): return
    inc i
  var frac = 0'i64
  var digits = 0
  let dec = if decimalComma: ',' else: '.'
  if i < span.b and s[i] == dec:
    inc i
    if i >= span.b: return
    while i < span.b and s[i] in Digits and digits < 6:
      frac = frac * 10 + int64(ord(s[i]) - ord('0'))
      inc digits
      inc i
    var roundUp = false
    if i < span.b and s[i] in Digits:
      roundUp = ord(s[i]) - ord('0') >= 5
      while i < span.b and s[i] in Digits: inc i
    var scale = 1'i64
    for _ in digits ..< 6: scale *= 10
    frac *= scale
    if roundUp:
      inc frac
      if frac >= UsPerSec:
        frac -= UsPerSec
        if whole == high(int64): return
        inc whole
  if i != span.b: return
  let scaled = mulUs(whole)
  if not scaled.ok: return
  let summed = add64(scaled.us, frac)
  if not summed.ok: return
  var us = summed.v
  if neg: us = -us
  (true, us)


proc shotted*(chars: openArray[char]): string =
  ## `chars` without the blanks around it, as a string.
  let sp = trimSpan(chars)
  copySpan(chars, sp.a, sp.b)

proc sentinelLists*(map: ShotLogMap): tuple[text: seq[string]; val: seq[float64]] =
  ## The missing-value words in lower case, and those that are numbers.
  for s in map.sentinels:
    let u = s.strip
    if u.len > 0:
      result.text.add u.toLowerAscii
      var n = 0.0
      if parseFloatGuarded(u, n) == u.len:
        result.val.add n
      elif map.decimalComma:
        let d = dotDecimal(u, true)
        if parseFloatGuarded(d, n) == d.len and d.len > 0:
          result.val.add n
