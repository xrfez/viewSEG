## The TIFF codecs (`core/tiffcodecs`): LZW round trips at many sizes, the
## code width changing at 511, 1023 and 2047 entries, a table reset at 4094
## and a full table that is not reset, the KwKwK case, a code beyond the table,
## a stream with no ClearCode first, the old form refused, truncation at every
## byte, output too long and too short; PackBits literals, repeats, the -128
## no-op, a run past the input or the output; predictor 2 on 1 to 5 samples and
## a row one pixel wide.
##
## A differential test holds each decoder to the copy of its first form in
## `utils/tiffcodecsref`: the same outcome, the same count and every byte of
## the output buffer, those past the count included, on valid streams, damaged
## ones and random ones (`TIFFCODECS_DIFF` sets the count of inputs per decoder;
## the default runs in a few seconds).
##
## Seen to fail: with the early change taken out of `lzwDecode` (width
## raised at 512 entries, not 511), the round trips of 256 bytes up gave
## "coTooLong" or wrong bytes; with the PackBits repeat count `1 - n`
## written `2 - n`, "packbits runs" failed; with the predictor loop
## starting at `r + samples + 1`, "predictor 2" failed. The differential test failed with the
## PackBits literal copy one byte short at the end of the buffer, with the LZW copy of a short
## string writing all eight bytes instead of the string's own, and with the last byte of a
## KwKwK string taken from the wrong place.

import std/[assertions, monotimes, os, parseutils, times]
import utils/lzwwrite
from utils/tiffcodecsref import nil
import ../src/viewSEG/core/tiffcodecs

proc pattern(n: int, seed: uint32 = 1): seq[byte] =
  ## Bytes with repeats and noise, the same for the same arguments.
  var s = seed
  result = newSeq[byte](n)
  for i in 0 ..< n:
    s = s * 1664525'u32 + 1013904223'u32
    result[i] = if (s shr 28) < 9: byte(i div 7) else: byte(s shr 16)

proc noise(n: int, seed: uint32 = 7): seq[byte] =
  var s = seed
  result = newSeq[byte](n)
  for i in 0 ..< n:
    s = s * 1664525'u32 + 1013904223'u32
    result[i] = byte(s shr 16)

proc lzwBack(src: openArray[byte], n: int, written: var int): (CodecOutcome, seq[byte]) =
  var dst = newSeq[byte](n)
  let o = lzwDecode(src, dst, written)
  (o, dst)

type Rng = object
  s: uint64

proc next(r: var Rng): uint64 =
  r.s = r.s xor (r.s shl 13)
  r.s = r.s xor (r.s shr 7)
  r.s = r.s xor (r.s shl 17)
  r.s

proc below(r: var Rng, n: int): int =
  int(r.next() mod uint64(n))

proc randomData(r: var Rng): seq[byte] =
  ## Data of one of a few kinds, 0 to a few thousand bytes (now and then 20000).
  let n = if r.below(40) == 0: r.below(20000) else: r.below(3000)
  result = newSeq[byte](n)
  case r.below(4)
  of 0:
    for i in 0 ..< n:
      result[i] = byte(r.next() shr 20)
  of 1:
    var v = byte(r.next() shr 20)
    for i in 0 ..< n:
      if r.below(12) == 0:
        v = byte(r.next() shr 20)
      result[i] = v
  of 2:
    let period = 1 + r.below(40)
    for i in 0 ..< n:
      result[i] = if i >= period and r.below(30) != 0: result[i - period]
        else: byte(r.next() shr 20)
  else:
    for i in 0 ..< n:
      result[i] = byte(i div (1 + r.below(5)))

proc damage(r: var Rng, src: var seq[byte]) =
  case r.below(6)
  of 0, 1:
    discard
  of 2:
    if src.len > 0:
      src.setLen r.below(src.len + 1)
  of 3:
    for _ in 0 .. r.below(3):
      if src.len > 0:
        src[r.below(src.len)] = byte(r.next() shr 24)
  of 4:
    # a stretch of the stream replaced by noise
    if src.len > 0:
      let a = r.below(src.len)
      for i in a ..< min(src.len, a + 1 + r.below(8)):
        src[i] = byte(r.next() shr 24)
  else:
    if src.len > 0 and r.below(2) == 0:
      src.delete r.below(src.len)
    else:
      src.insert byte(r.next() shr 24), r.below(src.len + 1)

proc dstSize(r: var Rng, truth: int): int =
  case r.below(5)
  of 0: truth
  of 1: truth
  of 2: r.below(truth + 1)
  of 3: truth + 1 + r.below(40)
  else: r.below(2 * truth + 2)

proc randomCodes(r: var Rng): seq[int] =
  ## LZW codes that stay near what the table allows, the code that names the
  ## entry being made (KwKwK) and a few that are beyond it.
  result.add 256
  var next = 258
  var fresh = true
  for _ in 0 ..< r.below(6000):
    var code: int
    case r.below(100)
    of 0 .. 54: code = r.below(256)
    of 55 .. 79: code = if next > 258: 258 + r.below(next - 258) else: r.below(256)
    of 80 .. 93: code = next
    of 94: code = 256
    of 95: code = 257
    of 96: code = next + 1 + r.below(3)
    else: code = r.below(4096)
    result.add code
    if code == 256:
      next = 258
      fresh = true
    elif code != 257:
      if not fresh and next < 4096:
        inc next
      fresh = false
  if r.below(2) == 0:
    result.add 257

proc diffDecoder(name: string, count: int, isLzw: bool) =
  var r = Rng(s: 0x9E3779B97F4A7C15'u64 + (if isLzw: 1'u64 else: 2'u64))
  var tally: array[CodecOutcome, int]
  for it in 0 ..< count:
    var src: seq[byte]
    var truth: int
    if isLzw and r.below(4) == 0:
      src = lzwPack(randomCodes(r))
      truth = r.below(12000)
    elif isLzw:
      let data = randomData(r)
      src = lzwEncode(data, [4094, 4094, 300, 511, 1000, 4000][r.below(6)])
      truth = data.len
      damage(r, src)
    elif r.below(4) == 0:
      src = newSeq[byte](r.below(400))
      for i in 0 ..< src.len:
        src[i] = if r.below(3) == 0: byte(r.next() shr 24)
          elif r.below(2) == 0: byte(r.below(8)) else: byte(256 - r.below(8))
      truth = r.below(1000)
    else:
      let data = randomData(r)
      src = packBitsEncode(data)
      truth = data.len
      damage(r, src)
    let n = dstSize(r, truth)
    var da = newSeq[byte](n)
    var fillByte = byte(0x5A + it)
    for i in 0 ..< n:
      da[i] = fillByte
      fillByte = fillByte * 5 + 3
    var db = da
    var wa = r.below(100) - 3
    var wb = wa + 7
    let oa = if isLzw: ord tiffcodecsref.lzwDecode(src, da,
        wa) else: ord tiffcodecsref.packBitsDecode(src, da, wa)
    let ob = if isLzw: ord lzwDecode(src, db, wb) else: ord packBitsDecode(src, db, wb)
    doAssert oa == ob and wa == wb and da == db,
      name & " input " & $it & ": outcome " & $oa & "/" & $ob & ", written " & $wa & "/" &
      $wb & ", output equal " & $(da == db) & ", stream " & $src.len & " bytes, dst " & $n
    inc tally[CodecOutcome(oa)]
  echo "ttiffcodecs: ", name, " outcomes ", tally

proc diffPredictor(count: int) =
  var r = Rng(s: 0x1234567887654321'u64)
  for it in 0 ..< count:
    let samples = 1 + r.below(18)
    let width = r.below(70)
    var rows = r.below(4)
    var buf = newSeq[byte](width * samples * rows)
    if r.below(8) == 0 and buf.len > 0:
      buf.setLen buf.len - 1 - r.below(min(buf.len, 3))
    for i in 0 ..< buf.len:
      buf[i] = byte(r.next() shr 24)
    var a = buf
    var b = buf
    let oa = ord tiffcodecsref.undoPredictor2(a, width, samples)
    let ob = ord undoPredictor2(b, width, samples)
    doAssert oa == ob and a == b, "predictor input " & $it

proc differential() =
  var count = 4000
  var text = getEnv("TIFFCODECS_DIFF")
  if text.len > 0:
    discard parseInt(text, count)
  diffDecoder("lzw", count, true)
  diffDecoder("packbits", count, false)
  diffPredictor(count)
  echo "ttiffcodecs: ", count, " inputs per decoder equal to the reference"

proc main*() =
  block lzw_round_trips:
    for n in [1, 2, 3, 10, 100, 255, 256, 257, 509, 510, 511, 512, 513, 600, 1000, 1023,
        1024, 2047, 2048, 4000, 4093, 4094, 4095, 4096, 5000, 20000, 100000]:
      for kind in 0 .. 2:
        let data = case kind
          of 0: pattern(n)
          of 1: noise(n)
          else: newSeq[byte](n)
        var w = -1
        let (o, got) = lzwBack(lzwEncode(data), n, w)
        doAssert o == coOk, "n " & $n & " kind " & $kind & ": " & $o
        doAssert w == n and got == data, "n " & $n & " kind " & $kind

  block lzw_empty:
    var w = -1
    var dst: seq[byte]
    doAssert lzwDecode(lzwPack([256, 257]), dst, w) == coOk and w == 0
    doAssert lzwDecode(newSeq[byte](), dst, w) == coOk
    var one = newSeq[byte](1)
    doAssert lzwDecode(newSeq[byte](), one, w) == coTooShort and w == 0

  block lzw_width_steps:
    # Distinct pairs make one table entry per code: the stream is built from
    # codes alone, so the widths must change exactly after entries 510, 1022
    # and 2046 are in the table (one code before 511, 1023, 2047).
    var data: seq[byte]
    for i in 0 ..< 3000:
      data.add byte(i * 7 + i div 256)
      data.add byte(i div 3)
    for clearAt in [4094, 0, 700, 1500]:
      var w = 0
      let (o, got) = lzwBack(lzwPack(lzwCodes(data, clearAt)), data.len, w)
      doAssert o == coOk and got == data, "clearAt " & $clearAt

  block lzw_reset_at_4094:
    let data = noise(40000)
    let codes = lzwCodes(data)
    var clears = 0
    for c in codes:
      if c == 256: inc clears
    doAssert clears >= 3, "the table was reset"
    var w = 0
    let (o, got) = lzwBack(lzwPack(codes), data.len, w)
    doAssert o == coOk and got == data

  block lzw_full_table_no_reset:
    let data = noise(60000)
    let codes = lzwCodes(data, 0)
    var w = 0
    let (o, got) = lzwBack(lzwPack(codes), data.len, w)
    doAssert o == coOk and got == data

  block lzw_kwkwk:
    # "aaaaaa": codes 'a', 258 ("aa"), 259 ("aaa"), each the entry being built
    let data = @[byte 97, 97, 97, 97, 97, 97]
    let codes = lzwCodes(data)
    doAssert 259 in codes or 258 in codes, "the encoder meets the case"
    var w = 0
    let (o, got) = lzwBack(lzwPack([256, 97, 258, 259, 257]), 1 + 2 + 3, w)
    doAssert o == coOk and got == data, $o
    let (o2, got2) = lzwBack(lzwEncode(data), data.len, w)
    doAssert o2 == coOk and got2 == data

  block lzw_code_beyond_table:
    var w = 0
    var dst = newSeq[byte](100)
    doAssert lzwDecode(lzwPack([256, 97, 300, 257]), dst, w) == coMalformed
    doAssert w == 1
    # the very next code, not yet in the table, with nothing before it
    doAssert lzwDecode(lzwPack([256, 258, 257]), dst, w) == coMalformed and w == 0
    # a code that is the table's next entry right after a Clear
    doAssert lzwDecode(lzwPack([256, 97, 256, 258, 257]), dst, w) == coMalformed
    # one past the next entry
    doAssert lzwDecode(lzwPack([256, 97, 98, 260, 257]), dst, w) == coMalformed
    # a code over a full table that is not the string being built
    doAssert lzwDecode(lzwPack([256, 4095, 257]), dst, w) == coMalformed

  block lzw_no_clear_first:
    var w = 0
    var dst = newSeq[byte](10)
    doAssert lzwDecode(lzwPack([97, 98, 257]), dst, w) == coMalformed and w == 0
    doAssert lzwDecode(lzwPack([257]), dst, w) == coMalformed

  block lzw_old_form_refused:
    # LSB-first codes: 256 in 9 bits is the bytes 00 01
    var w = 5
    var dst = newSeq[byte](4)
    doAssert lzwDecode([byte 0x00, 0x01, 0x61, 0x00], dst, w) == coOldLzw and w == 0
    doAssert lzwDecode([byte 0x00, 0x03], dst, w) == coOldLzw
    # not old: a ClearCode written MSB first begins 0x80
    doAssert lzwDecode(lzwEncode([byte 1, 2, 3, 4]), dst, w) == coOk

  block lzw_truncation_every_byte:
    let data = pattern(300)
    let full = lzwEncode(data)
    for cut in 0 ..< full.len:
      var w = -1
      var dst = newSeq[byte](data.len)
      let o = lzwDecode(full[0 ..< cut], dst, w)
      doAssert o == coTooShort or o == coOk, "cut " & $cut & ": " & $o
      doAssert w >= 0 and w <= data.len
      doAssert dst[0 ..< w] == data[0 ..< w], "cut " & $cut
      if o == coTooShort: doAssert w < data.len
    # a stream that has everything but its EndOfInformation is complete
    let noEnd = lzwPack(lzwCodes(data, 4094, false))
    var w = 0
    let (o, got) = lzwBack(noEnd, data.len, w)
    doAssert o == coOk and got == data

  block lzw_too_long_and_short:
    let data = pattern(1000)
    let s = lzwEncode(data)
    var w = 0
    for n in [0, 1, 500, 999]:
      var dst = newSeq[byte](n)
      doAssert lzwDecode(s, dst, w) == coTooLong, $n
      doAssert w == n and dst == data[0 ..< n]
    var big = newSeq[byte](1001)
    doAssert lzwDecode(s, big, w) == coTooShort and w == 1000
    var huge = newSeq[byte](100000)
    doAssert lzwDecode(s, huge, w) == coTooShort and w == 1000
    # a bomb: many long strings into a small buffer stops at the buffer
    let zeros = newSeq[byte](1_000_000)
    var small = newSeq[byte](1000)
    doAssert lzwDecode(lzwEncode(zeros), small, w) == coTooLong and w == 1000
    # after a full buffer only EndOfInformation or the end may follow
    var exact = newSeq[byte](3)
    doAssert lzwDecode(lzwPack([256, 1, 2, 3, 257]), exact, w) == coOk
    doAssert lzwDecode(lzwPack([256, 1, 2, 3]), exact, w) == coOk
    doAssert lzwDecode(lzwPack([256, 1, 2, 3, 4, 257]), exact, w) == coTooLong and w == 3
    doAssert lzwDecode(lzwPack([256, 1, 2, 3, 256, 257]), exact, w) == coOk
    doAssert lzwDecode(lzwPack([256, 1, 2, 257, 9, 9]), exact, w) == coTooShort and w == 2

  block lzw_never_a_defect:
    # any bytes at all give an outcome
    var dst = newSeq[byte](5000)
    var w = 0
    for seed in 1'u32 .. 300'u32:
      var s = noise(int(seed) * 3, seed)
      if seed mod 2 == 0 and s.len > 0:
        s[0] = 0x80
      discard lzwDecode(s, dst, w)
      doAssert w >= 0 and w <= dst.len

  block packbits_runs:
    var w = 0
    var dst = newSeq[byte](10)
    # literal of 3, repeat of 4, no-op, literal of 1, repeat of 2
    let s = [byte 2, 1, 2, 3, 0xFD, 9, 0x80, 0, 7, 0xFF, 5]
    doAssert packBitsDecode(s, dst, w) == coOk and w == 10
    doAssert dst == @[byte 1, 2, 3, 9, 9, 9, 9, 7, 5, 5], $dst
    # the longest literal and repeat
    var lit = @[byte 127]
    for i in 0 .. 127: lit.add byte(i)
    lit.add [byte 0x81, 42]
    var d2 = newSeq[byte](128 + 128)
    doAssert packBitsDecode(lit, d2, w) == coOk
    doAssert d2[127] == 127 and d2[128] == 42 and d2[255] == 42
    # -128 alone and nothing
    var none: seq[byte]
    doAssert packBitsDecode([byte 0x80, 0x80], none, w) == coOk and w == 0
    doAssert packBitsDecode(newSeq[byte](), none, w) == coOk
    var one = newSeq[byte](1)
    doAssert packBitsDecode(newSeq[byte](), one, w) == coTooShort

  block packbits_round_trips:
    for n in [1, 2, 3, 127, 128, 129, 300, 5000, 100000]:
      for kind in 0 .. 2:
        let data = case kind
          of 0: pattern(n)
          of 1: noise(n)
          else: newSeq[byte](n)
        var dst = newSeq[byte](n)
        var w = 0
        doAssert packBitsDecode(packBitsEncode(data), dst, w) == coOk, $n
        doAssert dst == data

  block packbits_past_input_or_output:
    var w = 0
    var dst = newSeq[byte](20)
    # a literal of 5 with 3 bytes left
    doAssert packBitsDecode([byte 4, 1, 2, 3], dst, w) == coMalformed and w == 0
    doAssert packBitsDecode([byte 3, 1, 2, 3], dst, w) == coMalformed and w == 0
    # a repeat with no byte to repeat
    doAssert packBitsDecode([byte 0, 1, 0xFE], dst, w) == coMalformed and w == 1
    # a run past the output
    var small = newSeq[byte](5)
    doAssert packBitsDecode([byte 0xF0, 3], small, w) == coTooLong and w == 5
    doAssert small == @[byte 3, 3, 3, 3, 3]
    doAssert packBitsDecode([byte 0xFB, 3], small, w) == coTooLong and w == 5
    doAssert packBitsDecode([byte 1, 1, 2, 0xFE, 3], small, w) == coOk
    doAssert packBitsDecode([byte 4, 1, 2, 3, 4, 5, 0, 9], small, w) == coTooLong and w == 5
    doAssert packBitsDecode([byte 3, 1, 2, 3, 4], small, w) == coTooShort and w == 4
    # a bomb: 1 MB of repeats into 10 bytes
    var bomb: seq[byte]
    for i in 0 ..< 8000:
      bomb.add [byte 0x81, 0]
    var ten = newSeq[byte](10)
    doAssert packBitsDecode(bomb, ten, w) == coTooLong and w == 10

  block predictor_2:
    for samples in 1 .. 5:
      for width in [1, 2, 3, 17]:
        let rows = 3
        let orig = noise(rows * width * samples, uint32(samples * 31 + width))
        var diff = orig
        for r in 0 ..< rows:
          let base = r * width * samples
          for i in countdown(width * samples - 1, samples):
            diff[base + i] = orig[base + i] - orig[base + i - samples]
        doAssert undoPredictor2(diff, width, samples) == coOk
        doAssert diff == orig, "samples " & $samples & " width " & $width
    # by hand: RGB, 3 pixels, the differences 10 20 30 | 1 1 1 | 255 0 1
    var px = @[byte 10, 20, 30, 1, 1, 1, 255, 0, 1]
    doAssert undoPredictor2(px, 3, 3) == coOk
    doAssert px == @[byte 10, 20, 30, 11, 21, 31, 10, 21, 32]
    # a width of 1 changes nothing
    var col = @[byte 5, 6, 7, 8]
    doAssert undoPredictor2(col, 1, 1) == coOk and col == @[byte 5, 6, 7, 8]
    # rows are independent: the second starts afresh
    var rows2 = @[byte 1, 1, 1, 1, 1, 1]
    doAssert undoPredictor2(rows2, 3, 1) == coOk and rows2 == @[byte 1, 2, 3, 1, 2, 3]
    var empty: seq[byte]
    doAssert undoPredictor2(empty, 4, 2) == coOk

  block predictor_refusals:
    var b = @[byte 1, 2, 3, 4, 5]
    doAssert undoPredictor2(b, 2, 2) == coMalformed
    doAssert undoPredictor2(b, 5, 0) == coMalformed
    doAssert undoPredictor2(b, 1, 17) == coMalformed
    doAssert undoPredictor2(b, 0, 1) == coMalformed
    doAssert undoPredictor2(b, high(int), 4) == coMalformed
    doAssert b == @[byte 1, 2, 3, 4, 5], "a refusal leaves the bytes alone"

  block differential_test:
    differential()

  block lzw_speed_note:
    # not an assertion of speed, only that a large block decodes in one go
    let data = pattern(4_000_000)
    let s = lzwEncode(data)
    var dst = newSeq[byte](data.len)
    var w = 0
    let t0 = getMonoTime()
    doAssert lzwDecode(s, dst, w) == coOk and dst == data
    let ms = (getMonoTime() - t0).inMilliseconds
    echo "ttiffcodecs: 4 MB of LZW (", s.len, " bytes) decoded in ", ms, " ms (this build)"

when isMainModule:
  main()
  echo "ttiffcodecs: ok"
