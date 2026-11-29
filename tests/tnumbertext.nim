## The guarded float reader (`core/numbertext`): ordinary text reads exactly as the standard
## library reads it, an exponent that the library would wrap or misread is a failure.
##
## Seen to fail: with the exponent guard taken out of `parseFloatGuarded`, the wrap cases
## ("1e9223372036854775808", "1e18446744073709551616" and the negative forms) read as 1.0
## and 0.0, and `wrapIsRefused` names them.

import std/[math, parseutils, random, strutils]
import viewSEG/core/numbertext

proc stdRead(s: string, start = 0): (int, float) =
  var v = 0.0
  let n = parseutils.parseFloat(s, v, start)
  (n, v)

proc same(a, b: float): bool =
  (a != a and b != b) or a == b

proc main*() =

  block wrapIsRefused:
    for s in ["1e9223372036854775808", "1e18446744073709551616", "1e-9223372036854775808",
        "1e-18446744073709551616", "-1e9223372036854775808", "-2.5E-18446744073709551616",
        "1e+9223372036854775808", "1e99999999999999999999", "0.5e00009223372036854775808"]:
      var v = 7.0
      doAssert parseFloatGuarded(s, v) == 0, s
      doAssertRaises ValueError:
        discard toFloatGuarded(s)

  block exponentBoundary:
    var v = 0.0
    doAssert parseFloatGuarded("1e999", v) == 5 and v == Inf
    doAssert parseFloatGuarded("1e-999", v) == 6 and v == 0.0
    doAssert parseFloatGuarded("1e+999", v) == 6
    doAssert parseFloatGuarded("1e1000", v) == 0
    doAssert parseFloatGuarded("1e-1000", v) == 0
    # leading zeros do not count as digits, up to 8 characters in all
    doAssert parseFloatGuarded("1e00000005", v) == 10 and v == 1e5
    doAssert parseFloatGuarded("1e-00000005", v) == 11 and v == 1e-5
    doAssert parseFloatGuarded("1e000", v) == 5 and v == 1.0
    doAssert parseFloatGuarded("1e000000000", v) == 0
    doAssert parseFloatGuarded("1e0001000", v) == 0

  block longMantissaIsRefused:
    var v = 0.0
    for s in ["1." & "0".repeat(495), "1." & "0".repeat(600), "1." & "0".repeat(1000),
        "1" & "0".repeat(600) & "e-500", "-" & "1".repeat(MaxMantissaChars + 1),
        "0." & "0".repeat(MaxMantissaChars - 1), "1" & "0".repeat(MaxMantissaChars) & "e-481"]:
      doAssert parseFloatGuarded(s, v) == 0, $s.len
      doAssertRaises ValueError:
        discard toFloatGuarded(s)
    # MaxMantissaChars characters are read and agree with std
    let cap = MaxMantissaChars
    for s in ["1." & "0".repeat(cap - 2), "-" & "1".repeat(cap) & "e-470", "7".repeat(cap),
        "0." & "0".repeat(cap - 3) & "5", "-0." & "0".repeat(cap - 2)]:
      doAssert s.len >= cap
      doAssert stdRead(s) == (block:
        let n = parseFloatGuarded(s, v)
        (n, v)), $s.len
      doAssert parseFloatGuarded(s, v) > 0
    # the first length the library misreads is 495 of sign and digits; the cap is under it
    doAssert cap + 1 < 494

  block mantissaLengthsAgainstTheValue:
    # Every mantissa length from 380 to the cap reads as the number it spells: the expected
    # value is read from a short form of the same number.
    for n in 380 .. MaxMantissaChars:
      for sign in ["", "-", "+"]:
        for ex in [false, true]:
          let neg = if sign == "-": "-" else: ""
          let a = n div 2
          let b = n - 2 - a
          # (text, short text of the same value); n characters of mantissa each
          let cases = [
            # integer form: 1 and zeros
            (sign & "1" & "0".repeat(n - 1) & (if ex: "e-" & $(n - 1) else: ""),
              neg & (if ex: "1" else: "1e" & $(n - 1))),
            # fraction form: 0. zeros and a final 1, 10^-(n - 2)
            (sign & "0." & "0".repeat(n - 3) & "1" & (if ex: "e" & $(n - 2) else: ""),
              neg & (if ex: "1" else: "1e-" & $(n - 2))),
            # mixed: 5, zeros, a point and zeros, 5 * 10^a
            (sign & "5" & "0".repeat(a) & "." & "0".repeat(b) & (if ex: "e-" & $a else: ""),
              neg & (if ex: "5" else: "5e" & $a)),
            # a long fraction with a leading digit: 1.000...
            (sign & "1." & "0".repeat(n - 2) & (if ex: "e+7" else: ""),
              neg & (if ex: "1e7" else: "1"))]
          for (text, short) in cases:
            doAssert text.len - sign.len >= n
            var v = 0.0
            var w = 0.0
            doAssert parseFloatGuarded(text, v) == text.len, text.substr(0, 12) & $n
            doAssert parseFloatGuarded(short, w) == short.len
            doAssert same(v, w), text.substr(0, 12) & " " & $n & ": " & $v & " not " & $w

  block longMantissa:
    let digits = "1234567890".repeat(30)
    for s in [digits, digits & ".5", "0." & digits, digits & "e5", digits & ".25e-3",
        "-" & digits & "e+10"]:
      doAssert stdRead(s) == (block:
        var v = 0.0
        let n = parseFloatGuarded(s, v)
        (n, v)), s
    var v = 0.0
    doAssert parseFloatGuarded(digits & "e9223372036854775808", v) == 0

  block sameAsStdOnOrdinaryInputs:
    for s in ["", " ", "0", "-0", "+1", "1.", ".5", "-.5", "1.5", "1e5", "1E5", "1e+5", "1e-5",
        "1.5e3x", "12abc", "abc", "e5", "1e", "1e+", "1e-", "1 ", " 1", "1,5", "1_000", "1__0",
        "inf", "-inf", "+Inf", "INFINITY", "nan", "NaN", "-nan", "infx", "nanx", "0x10",
        "1.2.3", "--1", "1e5.5", "1e5e5", "9" & "9".repeat(40), "0.000000000000000000001",
        "1e308", "1e309", "-1e309", "1e-320", "1e-400", "123456789012345678901234567890",
        "4.9e-324", "1.7976931348623157e308", "2.5\n", "2.5\r\n", "\t3"]:
      let want = stdRead(s)
      var v = 0.0
      let n = parseFloatGuarded(s, v)
      doAssert n == want[0], s & ": consumed " & $n & " not " & $want[0]
      if n > 0:
        doAssert same(v, want[1]), s
      let (n2, w2) = stdRead("xx" & s, 2)
      var v2 = 0.0
      doAssert parseFloatGuarded("xx" & s, v2, 2) == n2, s
      if n2 > 0:
        doAssert same(v2, w2), s
      var ok = want[0] == s.len and want[0] > 0
      var r = 0.0
      try:
        r = toFloatGuarded(s)
      except ValueError:
        ok = not ok
      doAssert ok, s
      if want[0] == s.len and want[0] > 0:
        doAssert same(r, want[1]), s

  block signAtTheEndOfAView:
    # std reads the byte after a view that ends in an exponent sign; here it is 0
    var v = 0.0
    let buf = "8e-5 8e+5 8e5"
    doAssert parseFloatGuarded(buf.toOpenArray(0, 2), v) == 0
    doAssert parseFloatGuarded(buf.toOpenArray(5, 7), v) == 0
    doAssert parseFloatGuarded(buf.toOpenArray(0, 3), v) == 4 and v == 8e-5
    # a bare trailing `e` is read by std without looking past the view: the 8 only
    doAssert parseFloatGuarded(buf.toOpenArray(10, 11), v) == 1 and v == 8.0
    doAssert parseFloatGuarded("8e-", v) == 0
    doAssert parseFloatGuarded("8e", v) == 1

  block openArraysAndStarts:
    let buf = "ab 12.5e2 cd"
    var v = 0.0
    doAssert parseFloatGuarded(buf.toOpenArray(3, 8), v) == 6 and v == 1250.0
    doAssert parseFloatGuarded(buf, v, 3) == 6 and v == 1250.0
    doAssert parseFloatGuarded(buf, v, buf.len) == 0
    doAssert parseFloatGuarded(buf, v, buf.len + 1) == 0
    doAssert parseFloatGuarded(buf, v, -1) == 0
    doAssert parseFloatGuarded(buf.toOpenArray(0, -1), v) == 0
    doAssertRaises ValueError:
      discard toFloatGuarded("")

  block randomWellFormed:
    var rng = initRand(20261129)
    for i in 0 ..< 20000:
      var s = ""
      if rng.rand(1) == 0:
        s.add "-"
      elif rng.rand(3) == 0:
        s.add "+"
      let whole = rng.rand(0 .. 12)
      for j in 0 ..< whole:
        s.add char(ord('0') + rng.rand(9))
      if rng.rand(1) == 0:
        s.add '.'
        for j in 0 ..< rng.rand(0 .. 12):
          s.add char(ord('0') + rng.rand(9))
      if rng.rand(2) == 0:
        s.add (if rng.rand(1) == 0: 'e' else: 'E')
        case rng.rand(2)
        of 0: s.add '-'
        of 1: s.add '+'
        else: discard
        for j in 0 ..< rng.rand(0 .. 3):
          s.add char(ord('0') + rng.rand(9))
      if rng.rand(5) == 0:
        s.add "xyz"
      let want = stdRead(s)
      var v = 0.0
      let n = parseFloatGuarded(s, v)
      doAssert n == want[0], s
      if n > 0:
        doAssert same(v, want[1]), s

when isMainModule:
  main()
