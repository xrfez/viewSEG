## Number formatting for plot readouts, legends, tips and the Trace table.

import std/[math, strutils]

func valueText*(x: float64; digits = 3): string =
  ## `x` with `digits` significant digits at least, and none past the point
  ## it does not need ("12.5", "0.0123", "4000"); "-" for NaN.
  if x.isNaN: return "-"
  if x.classify == fcInf: return "inf"
  if x.classify == fcNegInf: return "-inf"
  let a = abs(x)
  let decimals = if a == 0 or a >= pow(10.0, float64(digits - 1)): 0
                 else: digits - 1 - int(floor(log10(a)))
  result = formatFloat(x, ffDecimal, min(decimals, 12))
  if '.' in result:
    result = result.strip(leading = false, chars = {'0'})
    if result.endsWith("."): result.setLen result.len - 1
  if result == "-0": result = "0"

func trimFloat*(value: float64; precision: range[0..32] = 4): string =
  ## Rounds to `precision` decimal places and trims trailing fractional zeros.
  ## Values that round to zero are written as "0".
  result = formatFloat(value, ffDecimal, precision)
  result.trimZeros()
  if result == "-0": result = "0"

func numberText*(v: float64): string =
  ## A header value: whole numbers without decimals, others with up to two;
  ## "" when unknown.
  if v.classify in {fcNan, fcInf, fcNegInf}: ""
  elif v == floor(v) and abs(v) < 1e15: $int64(v)
  else: trimFloat(v, 2)

func exactText*(x: float64): string =
  ## `x` in its shortest form: a whole number without a decimal point.
  if x.isNaN: "NaN"
  elif x == round(x) and abs(x) < 1e15: $int64(x)
  else: $x
