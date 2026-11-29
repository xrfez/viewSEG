## The inflate reader (`core/inflate`): streams made by the test writer
## (stored, fixed and dynamic blocks, patterned and random data, matches at
## distance 1 and 32768 and length 258, empty blocks, many blocks) decode to
## what was written; streams made by hand for each block type; and every
## refusal named by its status, none of them a crash and none writing past
## the buffer (a guard of bytes after the buffer is checked each time): a bad
## header or a dictionary, a block of type 3, a stored block whose check
## differs, over-subscribed and incomplete code sets (code lengths, literal
## and distance), a repeat with nothing to repeat or past the table, symbols
## 286 and 30, a distance before the start, input cut at every byte, a wrong
## Adler-32, output one byte too long and one too short, bytes after the
## checksum, a stream decoding to 100 MB into a 1 KB buffer (refused with no
## allocation), and many thousands of random and damaged streams.
##
## Seen to fail: with the over-subscription test in `build` taken out, the
## three sets of ones were taken ("over-subscribed code lengths: isOk");
## with the end of `inflateCodes` allowing a match past `dst.len`, "the bomb
## wrote past the buffer"; with the distance check `d > o` dropped, "distance
## before the start: ..." (and the fuzz run fell over an index).

import std/[sequtils, times]
import viewSEG/core/inflate
import utils/deflatewrite

const Guard = 64

proc decode(z: openArray[byte]; size: int; guardOk: var bool): (InflateResult, seq[byte]) =
  var mem = newSeq[byte](size + Guard)
  for i in size ..< mem.len:
    mem[i] = 0xA5
  var res: InflateResult
  if size > 0:
    res = inflateInto(z, mem.toOpenArray(0, size - 1))
  else:
    var empty: seq[byte]
    res = inflateInto(z, empty)
  for i in size ..< mem.len:
    if mem[i] != 0xA5:
      guardOk = false
  mem.setLen(size)
  result = (res, mem)

proc status(z: openArray[byte]; size: int): InflateStatus =
  var g = true
  let (r, _) = decode(z, size, g)
  doAssert g, "wrote past the buffer"
  doAssert r.written <= size
  result = r.status

type Lcg = object
  s: uint64

proc next(r: var Lcg): int =
  r.s = r.s * 6364136223846793005'u64 + 1442695040888963407'u64
  result = int(r.s shr 33)

proc randomBytes(n: int; seed: uint64; range = 256): seq[byte] =
  var r = Lcg(s: seed)
  result = newSeq[byte](n)
  for b in result.mitems:
    b = byte(r.next() mod range)

proc patterned(n: int): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = byte((i * 7 + i div 13) and 0x3F)

proc bytesOf(s: string): seq[byte] =
  for c in s:
    result.add c.byte

proc roundTrip(data: seq[byte]) =
  for kind in 0 .. 2:
    if kind > 0 or data.len < 200_000:
      let z =
        case kind
        of 0: zlibStored(data)
        of 1: zlibFixed(data)
        else: zlibDynamic(data)
      var g = true
      let (r, back) = decode(z, data.len, g)
      doAssert r.status == isOk, "kind " & $kind & " of " & $data.len & ": " & $r.status
      doAssert r.written == data.len and r.used == z.len
      doAssert g and back == data, "kind " & $kind & " of " & $data.len & " differs"

proc dynamicHeader(w: var BitWriter; litLens, distLens: openArray[int]; final = true) =
  ## A dynamic block header writing every length with a 4-bit code for 0..15.
  w.put(ord(final), 1)
  w.put(2, 2)
  w.put(litLens.len - 257, 5)
  w.put(distLens.len - 1, 5)
  w.put(19 - 4, 4)
  for k in 0 ..< 19:
    let sym = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15][k]
    w.put((if sym < 16: 4 else: 0), 3)
  for l in litLens:
    w.putCode(l, 4)
  for l in distLens:
    w.putCode(l, 4)

proc litLens(special: openArray[(int, int)]; n = 259): seq[int] =
  result = newSeq[int](n)
  for (s, l) in special:
    result[s] = l

proc main*() =
  block adler:
    doAssert adler32(bytesOf("Wikipedia")) == 0x11E60398'u32
    doAssert adler32(newSeq[byte](0)) == 1'u32
    # fixed vectors, not made by the code under test (the 5552 bound raised: these fail)
    doAssert adler32(repeat(0xFF'u8, 1 shl 20)) == 0x8E88EF11'u32
    doAssert adler32(repeat(0xFF'u8, 100_000)) == 0x149A302C'u32
  block round_trips:
    roundTrip(@[])
    roundTrip(@[42'u8])
    roundTrip(bytesOf("abcabcabcabcabcabc"))
    roundTrip(patterned(1000))
    roundTrip(patterned(70_000)) # over one stored block
    roundTrip(newSeq[byte](50_000)) # one long run: distance 1, length 258
    roundTrip(randomBytes(3000, 1))
    roundTrip(randomBytes(80_000, 2, 4))
    roundTrip(randomBytes(300_000, 3, 256))
    let mixed = patterned(40_000) & randomBytes(5000, 4) & patterned(40_000)
    roundTrip(mixed)
  block hand_made_stored:
    var w = BitWriter()
    w.putStored(bytesOf("abc"), true)
    let z = zlibWrap(w.finish(), bytesOf("abc"))
    var g = true
    let (r, b) = decode(z, 3, g)
    doAssert r.status == isOk and b == bytesOf("abc")
  block hand_made_fixed:
    # 'a', then a match of 258 at distance 1: 259 times 'a'
    var w = BitWriter()
    w.putFixed([Token(value: 97), Token(value: 258, dist: 1)], true)
    var want = newSeq[byte](259)
    for b in want.mitems:
      b = 97
    let z = zlibWrap(w.finish(), want)
    var g = true
    let (r, b) = decode(z, 259, g)
    doAssert r.status == isOk and b == want, $r.status
  block hand_made_dynamic:
    # literals 'a' (len 1) and end of block (len 1); one distance code of one bit unused
    var w = BitWriter()
    w.dynamicHeader(litLens({97: 1, 256: 1}, 257), [0])
    w.putCode(0, 1) # 'a' is the first of the two one-bit codes (symbol 97 < 256)
    w.putCode(0, 1)
    w.putCode(1, 1) # end of block
    let z = zlibWrap(w.finish(), bytesOf("aa"))
    var g = true
    let (r, b) = decode(z, 2, g)
    doAssert r.status == isOk and b == bytesOf("aa"), $r.status
  block distance_one_bit_code:
    # the one incomplete set allowed: a single distance code of length 1
    var w = BitWriter()
    let ll = litLens({97: 2, 256: 2, 257: 2, 258: 2})
    w.dynamicHeader(ll, [1])
    w.putCode(0, 2) # 'a'
    # 97 -> code 00, 256 -> 01, 257 -> 10 (length 3), 258 -> 11
    w.putCode(2, 2) # length 3
    w.putCode(0, 1) # distance symbol 0 (distance 1)
    w.putCode(1, 2) # end
    let z = zlibWrap(w.finish(), bytesOf("aaaa"))
    var g = true
    let (r, b) = decode(z, 4, g)
    doAssert r.status == isOk and b == bytesOf("aaaa"), $r.status
  block rfc_corners:
    # distance 32768, length 258 and 3, empty blocks, many blocks
    let far = randomBytes(32768, 9) & randomBytes(5, 9)
    var data = far
    for i in 0 ..< 300:
      data.add data[data.len - 32768]
    var w = BitWriter()
    w.putStored([], false)
    w.putFixed([], false) # a fixed block with only an end of block
    var toks: seq[Token]
    for b in far:
      toks.add Token(value: b.int)
    toks.add Token(value: 258, dist: 32768)
    toks.add Token(value: 42, dist: 32768)
    w.putDynamic(toks, true)
    var want = far
    for _ in 0 ..< 300:
      want.add want[want.len - 32768]
    let z = zlibWrap(w.finish(), want)
    var g = true
    let (r, b) = decode(z, want.len, g)
    doAssert r.status == isOk and b == want, $r.status
    var plain = BitWriter()
    var exp: seq[byte]
    for i in 0 ..< 2000:
      plain.putStored([byte(i and 255)], false)
      exp.add byte(i and 255)
      plain.putFixed([Token(value: i and 255)], i == 1999)
      exp.add byte(i and 255)
    let zm = zlibWrap(plain.finish(), exp)
    let (rm, bm) = decode(zm, exp.len, g)
    doAssert rm.status == isOk and bm == exp, $rm.status
  block header_refusals:
    let good = zlibFixed(bytesOf("hello hello hello"))
    doAssert status(good, 17) == isOk
    var bad = good
    bad[1] = 0x9D # checksum of the header fails
    doAssert status(bad, 17) == isBadHeader
    bad = good
    bad[0] = 0x79 # method 9
    bad[1] = byte(31 - ((0x79 shl 8) mod 31)) mod 31
    doAssert status(bad, 17) == isBadHeader
    bad = good
    bad[0] = 0x88 # window too large: CINFO 8
    bad[1] = byte((31 - ((0x88 shl 8) mod 31)) mod 31)
    doAssert status(bad, 17) == isBadHeader
    bad = good
    bad[0] = 0x78 # preset dictionary
    bad[1] = 0xBB
    doAssert status(bad, 17) == isBadHeader
    doAssert status(newSeq[byte](0), 17) == isTruncated
    doAssert status([0x78'u8], 17) == isTruncated
  block block_refusals:
    var w = BitWriter()
    w.put(1, 1)
    w.put(3, 2)
    w.put(0, 29)
    doAssert status(zlibWrap(w.finish(), []), 0) == isBadBlockType
    w = BitWriter()
    w.put(1, 1)
    w.put(0, 2)
    w.align()
    w.put(5, 16)
    w.put(5, 16) # not the complement
    doAssert status(zlibWrap(w.finish(), []), 5) == isBadStored
  block table_refusals:
    # a literal/length set is complete and over-subscribed or incomplete in turn
    proc dyn(ll, dl: openArray[int]): InflateStatus =
      var w = BitWriter()
      w.dynamicHeader(ll, dl)
      w.put(0, 64)
      status(zlibWrap(w.finish(), []), 0)
    doAssert dyn(litLens({0: 1, 1: 1, 256: 1}), [0]) == isBadTable,
      "over-subscribed code lengths"
    block lone_end_of_block:
      var w = BitWriter()
      w.dynamicHeader(litLens({256: 1}), [0])
      w.putCode(0, 1)
      doAssert status(zlibWrap(w.finish(), []), 0) == isOk, "a lone end of block"
      doAssert status(zlibWrap(w.finish(), []), 1) == isTooShort
    doAssert dyn(litLens({97: 1}), [0]) == isBadCode or
      dyn(litLens({97: 1}), [0]) == isBadTable, "a lone literal"
    doAssert dyn(litLens({0: 1, 256: 2}), [0]) == isBadTable, "incomplete literal set 2"
    doAssert dyn(litLens({97: 1, 256: 1}), [1, 1, 1]) == isBadTable, "over-subscribed distance"
    doAssert dyn(litLens({97: 1, 256: 1}), [2, 2]) == isBadTable, "incomplete distance set"
    doAssert dyn(litLens({97: 1, 98: 1}), [0]) == isBadTable, "no end of block code"
    # code length code over-subscribed / incomplete
    for lens in [[1, 1, 1, 1], [0, 0, 0, 1]]:
      var w = BitWriter()
      w.put(1, 1)
      w.put(2, 2)
      w.put(0, 5)
      w.put(0, 5)
      w.put(0, 4)
      for l in lens:
        w.put(l, 3)
      w.put(0, 64)
      doAssert status(zlibWrap(w.finish(), []), 0) == isBadTable, $lens
    # HLIT 287 and HDIST 31
    for (hlit, hdist) in [(30, 0), (0, 30)]:
      var w = BitWriter()
      w.put(1, 1)
      w.put(2, 2)
      w.put(hlit, 5)
      w.put(hdist, 5)
      w.put(0, 4)
      w.put(0, 64)
      doAssert status(zlibWrap(w.finish(), []), 0) == isBadTable
    # a repeat (16) with nothing before it, and repeats past the table
    proc repeats(first: int; count: int): InflateStatus =
      # code length code: 16 -> 1 bit (1), 0 -> 1 bit (0)
      var w = BitWriter()
      w.put(1, 1)
      w.put(2, 2)
      w.put(0, 5)
      w.put(0, 5)
      w.put(0, 4)
      w.put(1, 3)
      w.put(0, 3)
      w.put(0, 3)
      w.put(1, 3)
      if first == 0:
        w.putCode(0, 1)
      for _ in 0 ..< count:
        w.putCode(1, 1)
        w.put(3, 2) # six
      w.put(0, 64)
      status(zlibWrap(w.finish(), []), 0)
    doAssert repeats(1, 1) == isBadTable, "repeat with nothing before it"
    doAssert repeats(0, 60) == isBadTable, "repeats past the table"
  block code_refusals:
    # symbol 286 in a fixed block: 8-bit code 11000110
    var w = BitWriter()
    w.put(1, 1)
    w.put(1, 2)
    w.putCode(0xC6, 8)
    w.put(0, 32)
    doAssert status(zlibWrap(w.finish(), []), 1) == isBadCode
    # symbol 257 then distance code 30
    w = BitWriter()
    w.put(1, 1)
    w.put(1, 2)
    w.putCode(0x30 + ord('a'), 8)
    w.putCode(1, 7) # 257: length 3
    w.putCode(30, 5)
    w.put(0, 32)
    doAssert status(zlibWrap(w.finish(), []), 4) == isBadCode
    # a match when the distance set has no code
    w = BitWriter()
    w.dynamicHeader(litLens({97: 2, 256: 2, 257: 2, 258: 2}, 259), [0])
    w.putCode(0, 2)
    w.putCode(2, 2)
    w.put(0, 64)
    doAssert status(zlibWrap(w.finish(), []), 4) == isBadCode
    # the same stream ending right after the length: invalid, not "ends too soon"
    w = BitWriter()
    w.dynamicHeader(litLens({97: 2, 256: 2, 257: 2, 258: 2}, 259), [0])
    w.putCode(0, 2)
    w.putCode(2, 2)
    var four = newSeq[byte](4)
    doAssert inflateRawInto(w.finish(), four).status == isBadCode
  block distance_before_start:
    var w = BitWriter()
    w.putFixed([Token(value: 3, dist: 1)], true)
    doAssert status(zlibWrap(w.finish(), []), 3) == isBadDistance
    w = BitWriter()
    w.putFixed([Token(value: 97), Token(value: 3, dist: 2)], true)
    doAssert status(zlibWrap(w.finish(), []), 4) == isBadDistance
    w = BitWriter()
    w.putFixed([Token(value: 97), Token(value: 3, dist: 1)], true)
    doAssert status(zlibWrap(w.finish(), bytesOf("aaaa")), 4) == isOk
  block truncation_at_every_byte:
    let data = bytesOf("the quick brown fox jumps over the lazy dog, the lazy dog, the lazy dog")
    for z in [zlibStored(data), zlibFixed(data), zlibDynamic(data)]:
      doAssert status(z, data.len) == isOk
      for cut in 0 ..< z.len:
        let st = status(z.toOpenArray(0, cut - 1), data.len)
        doAssert st == isTruncated, "cut at " & $cut & " of " & $z.len & ": " & $st
  block checksum_length_and_trailing:
    let data = patterned(5000)
    for z in [zlibStored(data), zlibFixed(data), zlibDynamic(data)]:
      var bad = z
      bad[^1] = bad[^1] xor 1
      doAssert status(bad, data.len) == isBadAdler
      doAssert status(z, data.len - 1) == isTooLong
      doAssert status(z, data.len + 1) == isTooShort
      doAssert status(z & @[0'u8], data.len) == isTrailing
      doAssert status(z & @[0'u8], data.len + 1) == isTooShort
      var g = true
      let (r, b) = decode(z, data.len + 1, g)
      doAssert r.written == data.len and b[0 ..< data.len] == data
    block short_then_extra:
      let three = zlibStored(bytesOf("abc")) & @[0'u8]
      var g = true
      let (r, _) = decode(three, 10, g)
      doAssert r.status == isTooShort and r.written == 3, $r.status
    doAssert status(zlibStored([]), 0) == isOk
    doAssert status(zlibStored([]), 1) == isTooShort
  block many_empty_fixed_blocks:
    # 200,000 empty fixed blocks cost nothing: their tables are built once
    var w = BitWriter()
    for i in 0 ..< 200_001:
      w.putFixed([], i == 200_000)
    let z = zlibWrap(w.finish(), [])
    let t0 = cpuTime()
    doAssert status(z, 0) == isOk
    doAssert cpuTime() - t0 < 1.0, "empty fixed blocks are slow"
  block raw_stream:
    let data = patterned(3000)
    let raw = deflateDynamic(data) & @[1'u8, 2, 3]
    var out1 = newSeq[byte](data.len)
    let r = inflateRawInto(raw, out1)
    doAssert r.status == isOk and out1 == data and r.used == raw.len - 3
  block bomb:
    # 100 MB of zeros as a stream of about 1 MB, into a 1 KB buffer
    var toks = @[Token(value: 0)]
    for _ in 0 ..< 100_000_000 div 258 + 1:
      toks.add Token(value: 258, dist: 1)
    var w = BitWriter()
    w.putFixed(toks, true)
    let raw = w.finish()
    doAssert raw.len < 2_000_000
    var buf = newSeq[byte](1024 + Guard)
    for i in 1024 ..< buf.len:
      buf[i] = 0xA5
    let r = inflateRawInto(raw, buf.toOpenArray(0, 1023))
    doAssert r.status == isTooLong and r.written <= 1024, "the bomb: " & $r.status
    for i in 1024 ..< buf.len:
      doAssert buf[i] == 0xA5, "the bomb wrote past the buffer"
  block random_and_damaged_streams:
    var rng = Lcg(s: 77)
    var g = true
    let data = patterned(600) & randomBytes(200, 5)
    let seeds = [zlibStored(data), zlibFixed(data), zlibDynamic(data)]
    var seen: set[InflateStatus]
    for it in 0 ..< 6000:
      var z: seq[byte]
      if it mod 3 == 0:
        z = @[0x78'u8, 0x9C] & randomBytes(rng.next() mod 120, uint64(it), 256)
      else:
        z = seeds[it mod 3]
        for _ in 0 ..< 1 + rng.next() mod 3:
          z[rng.next() mod z.len] = byte(rng.next())
      let (r, _) = decode(z, data.len, g)
      seen.incl r.status
      doAssert g, "wrote past the buffer"
      doAssert r.written <= data.len and r.used <= z.len
    doAssert seen.card >= 4, $seen
  echo "tinflate: ok"

when isMainModule:
  main()
