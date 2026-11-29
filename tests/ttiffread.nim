## The TIFF structure reader (`core/tiffread`) on files the test writes: both containers
## and byte orders, strips and tiles, overviews, the palette, alpha and `GDAL_NODATA`
## layouts, every refusal sentence, and the limits for a hostile file (offsets past the
## end, a directory loop, 65 directories, a huge entry count, counts that overflow when
## multiplied, a table larger than the file, zero sizes, a file cut at every byte), and
## the block tables read a page at a time (block 10 000 000 of a 16-million-block file
## costs one page of each table).
##
## Seen to fail: with `MaxPages` times nine pages kept, the first page was not read again;
## with `MaxIfds + 1` directories allowed, "65 directories" opened; with the tile-side
## multiple rule removed, a tile of 20 opened; with the multiplication guard on a tag's
## count removed, the overflow files raised `OverflowDefect`; with the value-outside-the-file
## check removed, a table past the end opened.

import std/[strutils]
import viewSEG/core/tiffread
import utils/tiffwrite

type Counter = ref object
  reads: seq[(int64, int)]

proc counted(src: TiffSource; c: Counter): TiffSource =
  let inner = src.read
  TiffSource(size: src.size, read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      c.reads.add (off, n)
    inner(off, n))

proc openOk(m: TiffMade): TiffFile =
  var tf: TiffFile
  var why: TiffRefusal
  doAssert openTiff(memorySource(m.data), "f.tif", tf, why), "refused: " & why.text
  tf

proc refused(m: TiffMade): TiffRefusal =
  var tf: TiffFile
  doAssert not openTiff(memorySource(m.data), "f.tif", tf, result), "opened"

proc mk(big, be: bool; pics: varargs[PictureSpec]): TiffMade =
  build(TiffSpec(bigTiff: big, bigEndian: be, pictures: @pics))

proc say(r: TiffRefusal; kind: TiffRefusalKind; bits: string) =
  doAssert r.kind == kind, "kind " & $r.kind & ": " & r.text
  doAssert bits in r.text, "expected `" & bits & "` in: " & r.text

proc blocksMatch(m: TiffMade; tf: var TiffFile; level, pic: int) =
  ## Every block's location and stored bytes are what the writer laid out.
  for i in 0 ..< tf.images[level].blockCount:
    var loc: BlockLocation
    var why: TiffRefusal
    doAssert tf.blockLocation(level, i, loc, why), why.text
    doAssert loc.offset == int64(m.blockAt[pic][i]) and loc.count == int64(m.blockLen[pic][i])
    var buf: seq[byte]
    doAssert tf.readBlock(level, i, buf, why), why.text
    doAssert buf.len == m.blockLen[pic][i]
    for j in 0 ..< buf.len:
      doAssert buf[j] == blockByte(i, j), "block " & $i & " byte " & $j

proc damagedAfter(tf: TiffFile; n: int) =
  ## The list of directories ended after picture `n`, said once.
  var said = 0
  for note in tf.notes:
    if ("damaged after picture " & $n & ";") in note:
      inc said
      doAssert note == "f.tif: the list of pictures in the file is damaged after picture " &
        $n & "; its smaller copies after that are not used.", note
  doAssert said == 1, $tf.notes

proc layouts() =
  for big in [false, true]:
    for be in [false, true]:
      let tag = (if big: "big" else: "classic") & (if be: " MM " else: " II ")
      # Strips, the last one short.
      var m = mk(big, be, picture(30, 18))
      var tf = openOk(m)
      doAssert tf.bigTiff == big and tf.bigEndian == be, tag
      doAssert tf.images.len == 1
      let a = tf.images[0]
      doAssert a.width == 30 and a.height == 18 and not a.tiled, tag
      doAssert a.blockWidth == 30 and a.blockHeight == 4 and a.blockCount == 5, tag
      doAssert a.blockRows(4) == 2 and a.decodedBytes(4) == 60 and a.blockRowBytes == 30
      doAssert a.photometric == pmBlackIsZero and a.bitsPerSample == 8 and a.alpha == akNone
      blocksMatch(m, tf, 0, 0)
      # Tiles at the edge: always whole tiles.
      m = mk(big, be, tiledPicture(40, 20, tile = 16))
      tf = openOk(m)
      let t = tf.images[0]
      doAssert t.tiled and t.blocksAcross == 3 and t.blocksDown == 2 and t.blockCount == 6, tag
      doAssert t.blockRows(5) == 16 and t.decodedBytes(5) == 256, tag
      blocksMatch(m, tf, 0, 0)
      # One strip: RowsPerStrip beyond the height is cut to it.
      var one = picture(8, 10)
      one.rowsPerStrip = 1000
      m = mk(big, be, one)
      tf = openOk(m)
      doAssert tf.images[0].blockHeight == 10 and tf.images[0].blockCount == 1, tag
      blocksMatch(m, tf, 0, 0)
      # Partial reads of a block.
      var buf: seq[byte]
      var why: TiffRefusal
      m = mk(big, be, picture(16, 8))
      tf = openOk(m)
      doAssert tf.readBlock(0, 1, buf, why, first = 5, count = 10), why.text
      doAssert buf.len == 10 and buf[0] == blockByte(1, 5) and buf[9] == blockByte(1, 14)
      doAssert not tf.readBlock(0, 1, buf, why, first = 60, count = 10)
      doAssert not tf.readBlock(0, 2, buf, why), "block 2 of 2"
      doAssert not tf.readBlock(1, 0, buf, why), "picture 1 of 1"

proc kinds() =
  # Palette at 4 bits.
  var p = picture(8, 8, bits = 4, photometric = 3)
  var cm: seq[int]
  for i in 0 ..< 48: cm.add i * 1000
  p.colorMap = cm
  var tf = openOk(mk(false, false, p))
  doAssert tf.images[0].photometric == pmPalette and tf.images[0].bitsPerSample == 4
  doAssert tf.images[0].colorMap.len == 48 and tf.images[0].colorMap[47] == 47000'u16
  doAssert tf.images[0].blockRowBytes == 4
  # Grey at 1, 2 and 4 bits; WhiteIsZero.
  for bits in [1, 2, 4, 8]:
    tf = openOk(mk(true, true, picture(9, 4, bits = bits, photometric = 0)))
    doAssert tf.images[0].bitsPerSample == bits and tf.images[0].photometric == pmWhiteIsZero
    doAssert tf.images[0].blockRowBytes == (9 * bits + 7) div 8
  # RGB, and RGBA with each kind of alpha; a further extra sample is skipped.
  tf = openOk(mk(false, false, picture(4, 4, samples = 3, photometric = 2)))
  doAssert tf.images[0].photometric == pmRgb and tf.images[0].alpha == akNone
  for (code, want) in [(1, akAssociated), (2, akUnassociated), (0, akNone)]:
    p = picture(4, 4, samples = 4, photometric = 2)
    p.extraSamples = @[code]
    tf = openOk(mk(false, true, p))
    doAssert tf.images[0].alpha == want and tf.images[0].samplesPerPixel == 4
  p = picture(4, 4, samples = 5, photometric = 2)
  p.extraSamples = @[2, 0]
  tf = openOk(mk(true, false, p))
  doAssert tf.images[0].alpha == akUnassociated and tf.images[0].samplesPerPixel == 5
  # Grey with alpha.
  p = picture(4, 4, samples = 2, photometric = 1)
  p.extraSamples = @[1]
  doAssert openOk(mk(false, false, p)).images[0].alpha == akAssociated
  # Compressions we read are accepted (the data is not decoded here).
  for c in [1, 5, 7, 8, 32946, 32773]:
    p = picture(8, 8)
    p.compression = c
    doAssert openOk(mk(false, false, p)).images[0].compression == c
  # Predictor 2 on 8 bits; orientation 1 and absent.
  p = picture(8, 8)
  p.extra = @[intTag(317, 3, [2'u64], false), intTag(274, 3, [1'u64], false)]
  tf = openOk(mk(false, false, p))
  doAssert tf.images[0].predictor == 2
  # GDAL_NODATA, trimmed.
  p = picture(8, 8)
  p.extra = @[textTag(42113, "255 ")]
  tf = openOk(mk(false, true, p))
  doAssert tf.images[0].noData == "255"
  var why: TiffRefusal
  var text: string
  doAssert tf.readTagText(0, 42113, text, why) and text == "255 "
  doAssert not tf.readTagText(0, 42113, text, why, maxBytes = 3)
  doAssert not tf.readTagText(0, 33550, text, why), "a tag that is absent"

proc overviews() =
  for big in [false, true]:
    var a = picture(64, 48)
    var b = tiledPicture(32, 24)
    var c = picture(16, 12)
    let m = mk(big, false, a, c, b)
    var tf = openOk(m)
    doAssert tf.images.len == 3 and tf.notes.len == 0
    doAssert tf.images[0].width == 64 and tf.images[1].width == 32 and tf.images[2].width == 16,
      "the largest first"
    doAssert tf.images[1].tiled
    blocksMatch(m, tf, 1, 2)
    blocksMatch(m, tf, 2, 1)
  # One that differs in kind, one we cannot read, one not smaller: left out, each with a note.
  var rgb = picture(16, 12, samples = 3, photometric = 2)
  var lz = picture(32, 24)
  lz.compression = 34925
  var same = picture(64, 48)
  var tf = openOk(mk(false, false, picture(64, 48), rgb, lz, same, picture(8, 6)))
  doAssert tf.images.len == 2 and tf.images[1].width == 8
  doAssert tf.notes.len == 3, $tf.notes
  doAssert "LZMA" in tf.notes[1] and "f.tif" in tf.notes[0]
  for n in tf.notes:
    doAssert n.count("f.tif") == 1 and "Save it" notin n, n
  # A mask (bit 2) and a later picture that is not a reduced one are ignored, silently.
  var mask = picture(32, 24)
  mask.subfile = 5
  var page = picture(32, 24)
  page.subfile = 0
  tf = openOk(mk(false, false, picture(64, 48), mask, page))
  doAssert tf.images.len == 1 and tf.notes.len == 0
  # The full picture refused: the file is.
  var lz2 = picture(64, 48)
  lz2.compression = 6
  discard refused(mk(false, false, lz2, picture(8, 6)))

proc refusals() =
  const rest = "which viewSEG does not read yet."
  var p = picture(8, 8)
  p.compression = 6
  refused(mk(false, false, p)).say(trCompression, "f.tif is compressed with the old form " &
    "of JPEG (TIFF compression 6, before TIFF 6), which viewSEG does not read. Save it " &
    "with deflate, LZW, JPEG (compression 7) or no compression.")
  for (c, name) in [(2, "CCITT modified Huffman"), (3, "CCITT Group 3"), (4, "CCITT Group 4"),
      (34925, "LZMA"), (50000, "ZSTD"), (50001, "WebP"), (34887, "LERC"),
      (34712, "JPEG 2000"), (12345, "an unknown method")]:
    p.compression = c
    refused(mk(true, true, p)).say(trCompression, "f.tif is compressed with " & name &
      " (TIFF compression " & $c & "), " & rest & " Save it with deflate, LZW or no " &
      "compression.")
  p = picture(8, 8, samples = 3, photometric = 2)
  p.planar = 2
  refused(mk(false, false, p)).say(trPlanar, "f.tif stores each colour in a plane of its " &
    "own (planar configuration 2), " & rest & " Save it with the colours interleaved.")
  for (bits, photo, spp) in [(16, 1, 1), (16, 2, 3), (32, 1, 1), (3, 1, 1), (4, 2, 3), (8, 2, 3)]:
    if bits == 8: continue
    p = picture(8, 8, bits = bits, samples = spp, photometric = photo)
    refused(mk(false, true, p)).say(trSamples, "f.tif holds " & $bits & "-bit samples; " &
      "viewSEG shows pictures of 8 bits a sample (or 1, 2 or 4 for grey and palette).")
  p = picture(8, 8, bits = 32)
  p.sampleFormat = 3
  refused(mk(false, false, p)).say(trSamples, "f.tif holds numbers, not colours " &
    "(floating-point samples): an elevation model is not shown as a picture yet.")
  p = picture(8, 8)
  p.sampleFormat = 2
  refused(mk(false, false, p)).say(trSamples, "signed or untyped")
  for (photo, name) in [(4, "transparency-mask colour"), (5, "CMYK colour"),
      (6, "YCbCr colour"), (8, "CIE Lab colour"), (11, "colour model 11")]:
    p = picture(8, 8, photometric = photo)
    refused(mk(false, false, p)).say(trPhotometric, "f.tif is in " & name &
      ", which viewSEG does not show yet.")
  for (o, how) in [(2, "mirrored"), (3, "rotated"), (4, "mirrored"), (5, "mirrored"),
      (6, "rotated"), (7, "mirrored"), (8, "rotated")]:
    p = picture(8, 8)
    p.extra = @[intTag(274, 3, [uint64(o)], false)]
    refused(mk(false, false, p)).say(trOrientation, "f.tif is stored " & how &
      " (TIFF orientation " & $o & "), " & rest)
  p = picture(8, 8)
  p.extra = @[intTag(317, 3, [3'u64], false)]
  refused(mk(false, false, p)).say(trPredictor, "f.tif uses the floating-point predictor, " &
    "which viewSEG does not read.")
  p = picture(8, 8, bits = 4)
  p.extra = @[intTag(317, 3, [2'u64], false)]
  refused(mk(false, false, p)).say(trPredictor, "horizontal predictor on 4-bit")
  p = picture(8, 8)
  p.extra = @[intTag(266, 3, [2'u64], false)]
  refused(mk(false, false, p)).say(trFillOrder, "fill order 2")
  doAssert oldLzwRefusal("f.tif").text == "f.tif uses the old form of LZW compression " &
    "(before TIFF 6), which viewSEG does not read."
  doAssert oldLzwRefusal("f.tif").kind == trOldLzw
  # Not a TIFF.
  var tf: TiffFile
  var why: TiffRefusal
  doAssert not openTiff(memorySource(@[byte 0x50, 0x4B, 3, 4, 9, 9, 9, 9, 9]), "z.zip", tf, why)
  doAssert why.kind == trNotTiff and why.text == "z.zip is not a TIFF file (it starts with " &
    "50 4B 03 04).", why.text
  doAssert not openTiff(memorySource(@[]), "e.tif", tf, why)
  doAssert why.kind == trEmpty and why.text == "e.tif is empty."
  doAssert not openTiff(memorySource(@[byte 0x49, 0x49, 0x2B, 0x01, 0, 0]), "v.tif", tf, why)
  doAssert why.kind == trNotTiff, "version 299"
  # Other layouts that are damaged: the rule and the byte.
  p = picture(8, 8, photometric = 3)
  var bad = refused(mk(false, false, p))
  bad.say(trLimit, "f.tif cannot be read: a palette picture needs a ColorMap of exactly 768")
  doAssert "(byte" notin bad.text and bad.text.endsWith("values."), "a refusal with no place"
  p = picture(8, 8, bits = 4, photometric = 3)
  p.colorMap = @[1, 2, 3]
  bad = refused(mk(false, false, p))
  bad.say(trLimit, "ColorMap of exactly 48 values")
  doAssert "(byte " in bad.text and bad.text.endsWith(")."), bad.text
  # The type of the ColorMap must be SHORT.
  var longs: seq[uint64]
  for i in 0 ..< 48: longs.add uint64(i)
  p = picture(8, 8, bits = 4, photometric = 3)
  p.extra = @[intTag(320, 4, longs, false)]
  refused(mk(false, false, p)).say(trLimit, "ColorMap of exactly 48 values")
  p = picture(8, 8)
  p.drop = @[262]
  refused(mk(false, false, p)).say(trLimit, "PhotometricInterpretation is missing")
  p = picture(8, 8)
  p.drop = @[273]
  refused(mk(false, false, p)).say(trLimit, "StripOffsets is missing")

proc blockSizes() =
  # A compressed piece over 64 MB is refused when asked for; an uncompressed strip is not, and
  # a partial read of it works. The file is virtual: 4 GB that is never in memory.
  var big = mk(true, false, tiledPicture(16, 16))
  big.setEntryValue(0, 324, 4096)
  big.setEntryValue(0, 325, 8192)
  big.setEntryCount(0, 324, 2)
  big.setEntryCount(0, 325, 2)
  big.setEntryLong(0, 256, 32)
  # block 0: 256 bytes, block 1: 80 MB, both inside a file of 200 MB.
  let total = 200'i64 shl 20
  let heads = big.data
  proc fill(off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    result = newSeq[byte](n)
    for i in 0 ..< n:
      let p = off + int64(i)
      if p < int64(heads.len): result[i] = heads[int(p)]
      elif p >= 4096 and p < 4104: result[i] = byte((1'i64 shl 20) shr (8 * (p - 4096)) and 255)
      elif p >= 4104 and p < 4112: result[i] = byte((2'i64 shl 20) shr (8 * (p - 4104)) and 255)
      elif p >= 8192 and p < 8200: result[i] = byte(256 shr (8 * (p - 8192)) and 255)
      elif p >= 8200 and p < 8208:
        result[i] = byte((80'i64 shl 20) shr (8 * (p - 8200)) and 255)
  let src = TiffSource(size: total, read: fill)
  var tf: TiffFile
  var why: TiffRefusal
  doAssert openTiff(src, "f.tif", tf, why), why.text
  var loc: BlockLocation
  doAssert tf.blockLocation(0, 0, loc, why) and loc.offset == 1 shl 20 and loc.count == 256
  doAssert tf.blockLocation(0, 1, loc, why), "uncompressed: exempt"
  doAssert loc.count == 80'i64 shl 20
  var buf: seq[byte]
  doAssert tf.readBlock(0, 1, buf, why, first = 1000, count = 64), why.text
  doAssert buf.len == 64
  doAssert not tf.readBlock(0, 1, buf, why), "80 MB in one call"
  why.say(trBlockSize, "f.tif keeps 80 MB in one piece; viewSEG reads pictures in pieces " &
    "of at most 64 MB. Save it tiled (or in strips).")
  # The same block with LZW: refused by the sentence of the design.
  big.setEntryShort(0, 259, 5)
  let heads2 = big.data
  proc fill2(off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    result = fill(off, n)
    for i in 0 ..< n:
      let p = off + int64(i)
      if p < int64(heads2.len): result[i] = heads2[int(p)]
  doAssert openTiff(TiffSource(size: total, read: fill2), "f.tif", tf, why), why.text
  doAssert tf.blockLocation(0, 0, loc, why)
  doAssert not tf.blockLocation(0, 1, loc, why)
  why.say(trBlockSize, "f.tif keeps 80 MB in one compressed piece; viewSEG reads pictures " &
    "in pieces of at most 64 MB. Save it tiled (or in strips).")

proc hostile() =
  for big in [false, true]:
    for be in [false, true]:
      let tag = (if big: "big " else: "classic ") & (if be: "MM" else: "II")
      let base = mk(big, be, picture(16, 40))
      # Directory offset past the end, and inside the header.
      for at in [uint64(base.data.len), uint64(base.data.len) + 5, uint64(0xFFFFFFFF),
          uint64(high(int64)) + 1'u64 * (if big: 1 else: 0)]:
        var m = base
        m.setFirstIfd at
        discard refused(m)
      var m = base
      m.setFirstIfd 3
      discard refused(m)
      m = base
      m.setFirstIfd 0
      discard refused(m)
      # The next directory past the end.
      m = base
      m.setNextIfd(0, uint64(m.data.len) + 1)
      damagedAfter(openOk(m), 1)
      # The next directory in the header, and in data that is not a directory.
      for at in [3'u64, 5, uint64(m.blockAt[0][0]) + 1, uint64(m.blockAt[0][1])]:
        m = base
        m.setNextIfd(0, at)
        let t = openOk(m)
        doAssert t.images.len == 1 and t.notes.len >= 1, "next pointer " & $at
      # A value (the offsets table) past the end.
      m = base
      m.setEntryValue(0, 273, uint64(m.data.len) - 2)
      discard refused(m)
      m.setEntryValue(0, 273, uint64(0xFFFFFFFF))
      discard refused(m)
      # A table larger than the file, and counts that overflow when multiplied.
      for cnt in [1000'u64, 1_000_000, 1'u64 shl 31, if big: 1'u64 shl 62 else: 1'u64 shl 30,
          0xFFFFFFFF'u64, if big: 0xFFFFFFFFFFFFFFFF'u64 else: 0xFFFFFFF0'u64]:
        m = base
        m.setEntryCount(0, 273, cnt)
        discard refused(m)
        m = base
        m.setEntryCount(0, 258, cnt)
        discard refused(m)
      # A directory that points to itself, and two that point to each other.
      m = base
      m.setNextIfd(0, uint64(m.ifdAt[0]))
      damagedAfter(openOk(m), 1)
      m = mk(big, be, picture(16, 40), picture(8, 20))
      m.setNextIfd(1, uint64(m.ifdAt[0]))
      damagedAfter(openOk(m), 2)
      # 64 directories open; with 65 the first 64 are kept, with a note.
      var pics: seq[PictureSpec]
      for i in 0 ..< 64: pics.add picture(16, 16)
      doAssert build(TiffSpec(bigTiff: big, bigEndian: be, pictures: pics)).openOk.images.len == 1
      pics.add picture(16, 16)
      damagedAfter(build(TiffSpec(bigTiff: big, bigEndian: be, pictures: pics)).openOk, 64)
      # An entry count too large for the file, and above the limit.
      for n in [1025'u64, 65535, if big: 0xFFFFFFFFFFFFFFFF'u64 else: 70000'u64]:
        m = base
        m.setEntryTotal(0, if big: n else: min(n, 65535'u64))
        discard refused(m)
      m = base
      m.setEntryTotal(0, 1024)
      discard refused(m)
      # The same tag twice.
      m = base
      patchUint(m.data, m.entryOf(0, 258), 259, 2, be)
      refused(m).say(trLimit, "appears twice")
      # Zero and huge sizes.
      for (t, v) in [(256, 0'u64), (257, 0'u64), (256, 2_000_000'u64), (257, 1_048_577'u64),
          (278, 0'u64), (277, 0'u64), (277, 99'u64), (284, 0'u64)]:
        m = base
        m.setEntryLong(0, t, v)
        m.setEntryShort(0, 277, if t == 277: v else: 1)
        discard refused(m)
      m = mk(big, be, tiledPicture(40, 40))
      for side in [0'u64, 8, 20, 4100, 4112, 65536]:
        for t in [322, 323]:
          var q = m
          q.setEntryLong(0, t, side)
          refused(q).say(trLimit, "a tile side of " & $side & " is not a multiple of 16 " &
            "between 16 and 4096")
      # The size does not give the table's count.
      m = base
      m.setEntryLong(0, 257, 80)
      refused(m).say(trLimit, "StripOffsets holds 10 entries; the picture's size gives 20")
      # More than 16 777 216 blocks, refused with no table read.
      m = mk(big, be, tiledPicture(16, 16))
      m.setEntryLong(0, 256, 65536)
      m.setEntryLong(0, 257, 65536 + 16)
      let c = Counter()
      var tf: TiffFile
      var why: TiffRefusal
      doAssert not openTiff(counted(memorySource(m.data), c), "f.tif", tf, why)
      why.say(trLimit, "more than 16777216")
      for (off, n) in c.reads: doAssert n < 1000, "a table was read: " & $n
      # An 8-byte count of ExtraSamples far above the samples.
      var p = picture(4, 4, samples = 4, photometric = 2)
      p.extraSamples = @[2]
      m = mk(big, be, p)
      m.setEntryCount(0, 338, 2)
      discard refused(m)
      # A block whose offset or count lies outside the file is refused when asked for, not
      # when the file is opened.
      m = base
      let table = m.valueOffset(0, 273)
      let w = if big: 8 else: 4
      patchUint(m.data, table + 3 * w, uint64(m.data.len), w, be)
      var tf2 = openOk(m)
      var loc: BlockLocation
      doAssert tf2.blockLocation(0, 2, loc, why)
      doAssert not tf2.blockLocation(0, 3, loc, why), tag
      why.say(trLimit, "block 3 lies outside the file")
      patchUint(m.data, table + 3 * w, 16, w, be)
      let counts = m.valueOffset(0, 279)
      patchUint(m.data, counts + 3 * w, uint64(m.data.len), w, be)
      tf2 = openOk(m)
      doAssert not tf2.blockLocation(0, 3, loc, why), "a count past the end"
      patchUint(m.data, counts + 3 * w, 0xFFFFFFFF'u64, w, be)
      tf2 = openOk(m)
      doAssert not tf2.blockLocation(0, 3, loc, why), "a count that overflows"
      doAssert not tf2.blockLocation(0, -1, loc, why)
      doAssert not tf2.blockLocation(0, 10, loc, why)
      var buf: seq[byte]
      doAssert not tf2.readBlock(0, 3, buf, why)

proc truncation() =
  ## The file cut at every byte, with its blocks asked for: no crash, and a sentence for
  ## every refusal.
  for big in [false, true]:
    for be in [false, true]:
      var a = picture(20, 9)
      var b = tiledPicture(16, 16)
      let m = mk(big, be, a, b)
      for cut in 0 .. m.data.len:
        var tf: TiffFile
        var why: TiffRefusal
        let part = m.data[0 ..< cut]
        if openTiff(memorySource(part), "t.tif", tf, why):
          for level in 0 ..< tf.images.len:
            for i in 0 ..< tf.images[level].blockCount:
              var buf: seq[byte]
              if not tf.readBlock(level, i, buf, why):
                doAssert why.text.len > 0
              else:
                doAssert buf.len > 0
          var vals: seq[uint64]
          discard tf.readTagUints(0, 273, vals, why)
        else:
          doAssert why.text.len > 0 and "t.tif" in why.text, "cut " & $cut
      # Every one-byte change in the directory area gives a result and no crash.
      for at in 0 ..< m.data.len:
        var q = m.data
        q[at] = q[at] xor 0xFF
        var tf: TiffFile
        var why: TiffRefusal
        if openTiff(memorySource(q), "t.tif", tf, why):
          for level in 0 ..< tf.images.len:
            for i in 0 ..< min(tf.images[level].blockCount, 40):
              var buf: seq[byte]
              discard tf.readBlock(level, i, buf, why)

proc tags() =
  var p = picture(8, 8)
  p.extra = @[intTag(33550, 12, [], false)]
  for be in [false, true]:
    p = picture(8, 8)
    p.extra = @[doubleTag(33550, [1.5, -2.25, 0.0], be), doubleTag(33922,
      [0.0, 0.0, 0.0, 10.0, 20.0, 0.0], be), intTag(34735, 3, [1'u64, 2, 3, 4], be),
      doubleTag(34736, [NaN], be), textTag(34737, "NAD83 / UTM 14N|")]
    let tf = openOk(mk(true, be, p))
    var why: TiffRefusal
    var d: seq[float64]
    doAssert tf.readTagDoubles(0, 33550, d, why) and d == @[1.5, -2.25, 0.0]
    doAssert tf.readTagDoubles(0, 33922, d, why) and d.len == 6 and d[4] == 20.0
    doAssert not tf.readTagDoubles(0, 33922, d, why, maxCount = 5)
    doAssert not tf.readTagDoubles(0, 34736, d, why), "NaN"
    why.say(trLimit, "not finite")
    doAssert not tf.readTagDoubles(0, 34735, d, why), "a SHORT tag is not decimal"
    var u: seq[uint64]
    doAssert tf.readTagUints(0, 34735, u, why) and u == @[1'u64, 2, 3, 4]
    doAssert not tf.readTagUints(0, 34735, u, why, maxCount = 3)
    doAssert not tf.readTagUints(0, 34737, u, why), "text is not numbers"
    var s: string
    doAssert tf.readTagText(0, 34737, s, why) and s == "NAD83 / UTM 14N|"
    doAssert not tf.readTagText(0, 34735, s, why), "numbers are not text"
    doAssert not tf.readTagDoubles(3, 33550, d, why), "no picture 3"

proc lazyTables() =
  ## A BigTIFF of 65536 x 65536 pixels in 16 x 16 tiles: 16 777 216 blocks, the tables of
  ## 128 MB each, in a file of 4 GB that is only a function. Block 10 000 000 costs one
  ## page of each table.
  const
    N = 16_777_216'i64
    T1 = 4096'i64
    T2 = T1 + N * 8
    D = T2 + N * 8
  let head = block:
    var m = mk(true, false, tiledPicture(16, 16))
    m.setEntryLong(0, 256, 65536)
    m.setEntryLong(0, 257, 65536)
    m.setEntryCount(0, 324, uint64(N))
    m.setEntryCount(0, 325, uint64(N))
    m.setEntryValue(0, 324, uint64(T1))
    m.setEntryValue(0, 325, uint64(T2))
    m.data
  let size = D + N * 256
  proc virtual(off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    result = newSeq[byte](n)
    var i = 0
    while i < n:
      let p = off + int64(i)
      if p < int64(head.len):
        result[i] = head[int(p)]
        inc i
      elif p >= T1 and p < D:
        # An entry of a table is 8 bytes, little-endian; the offsets then the counts.
        let inCounts = p >= T2
        let k = ((if inCounts: p - T2 else: p - T1) div 8)
        let v = if inCounts: 256'i64 else: D + k * 256
        let sh = int((p - (if inCounts: T2 else: T1)) mod 8) * 8
        result[i] = byte((v shr sh) and 255)
        inc i
      else:
        inc i
  let c = Counter()
  var tf: TiffFile
  var why: TiffRefusal
  doAssert openTiff(counted(TiffSource(size: size, read: virtual), c), "huge.tif", tf, why),
    why.text
  doAssert tf.images[0].blockCount == int(N)
  var opened = 0'i64
  for (off, n) in c.reads: opened += int64(n)
  doAssert opened < 4000, "the open read " & $opened & " bytes"
  c.reads.setLen 0
  var loc: BlockLocation
  doAssert tf.blockLocation(0, 10_000_000, loc, why), why.text
  doAssert loc.offset == D + 10_000_000'i64 * 256 and loc.count == 256
  doAssert c.reads.len == 2, "one page of each table: " & $c.reads
  for (off, n) in c.reads: doAssert n == PageEntries * 8
  doAssert tf.blockLocation(0, 10_000_001, loc, why) and c.reads.len == 2, "the same page"
  doAssert tf.blockLocation(0, 10_000_000 + PageEntries - 1, loc, why)
  doAssert c.reads.len == 4, "the next page"
  doAssert tf.blockLocation(0, int(N) - 1, loc, why) and loc.offset == D + (N - 1) * 256
  # The last page is short.
  doAssert c.reads[^1][1] == PageEntries * 8
  # At most 16 pages are kept: with 20 pages touched, the first was let go.
  c.reads.setLen 0
  for pg in 0 ..< 20:
    doAssert tf.blockLocation(0, pg * PageEntries, loc, why)
  let afterTwenty = c.reads.len
  doAssert afterTwenty == 40, $afterTwenty
  for pg in 4 ..< 20:
    doAssert tf.blockLocation(0, pg * PageEntries, loc, why)
  doAssert c.reads.len == afterTwenty, "16 pages of each table are kept"
  doAssert tf.blockLocation(0, 19 * PageEntries, loc, why) and c.reads.len == afterTwenty,
    "the last page is held"
  doAssert tf.blockLocation(0, 0, loc, why) and c.reads.len > afterTwenty, "the first is not"
  # The same table with one entry past the end of the file is refused when asked for.
  doAssert not tf.blockLocation(0, int(N), loc, why)

proc rgbWithoutSamples() =
  ## An RGB picture with one BitsPerSample value and no SamplesPerPixel tag: a refusal,
  ## once raised IndexDefect.
  for big in [false, true]:
    var p = picture(8, 8, photometric = 2)
    p.drop = @[277]
    refused(mk(big, false, p)).say(trLimit, "an RGB picture needs 3 samples a pixel")
    # In an overview the main picture opens and the overview is left out with a note.
    let tf = openOk(mk(big, true, picture(16, 16), p))
    doAssert tf.images.len == 1 and tf.notes.len == 1, $tf.notes
    doAssert "3 samples" in tf.notes[0], tf.notes[0]

proc laterDirectories() =
  ## A failure in a directory after the first never refuses the file.
  proc three(big, be: bool): TiffMade =
    mk(big, be, picture(64, 48), picture(32, 24), picture(16, 12))
  for big in [false, true]:
    for be in [false, true]:
      var m = three(big, be)
      m.setEntryValue(1, 273, uint64(m.data.len) + 9)
      var tf = openOk(m)
      doAssert tf.images.len == 1 and tf.notes.len == 1, "a value outside the file"
      doAssert "damaged after picture 1" in tf.notes[0], tf.notes[0]
      m = three(big, be)
      patchUint(m.data, m.entryOf(1, 258), 259, 2, be)
      tf = openOk(m)
      doAssert tf.images.len == 1 and tf.notes.len == 1, "a tag twice"
      m = three(big, be)
      m.setEntryTotal(1, if big: 0xFFFFFFFFFFFFFFFF'u64 else: 2000'u64)
      tf = openOk(m)
      doAssert tf.images.len == 1 and tf.notes.len == 1, "too many entries"
      m = three(big, be)
      m.setNextIfd(1, uint64(m.data.len) + 4)
      tf = openOk(m)
      doAssert tf.images.len == 2 and tf.notes.len == 1, "a next pointer past the end"
      m = three(big, be)
      m.setEntryCount(1, 254, 2)
      tf = openOk(m)
      doAssert tf.images.len == 2 and tf.images[1].width == 16 and tf.notes.len == 1,
        "NewSubfileType with two values: " & $tf.notes
      # A fault inside the first directory refuses the file.
      m = three(big, be)
      m.setEntryValue(0, 273, uint64(m.data.len) + 9)
      discard refused(m)

proc decodedCap() =
  ## A compressed strip of 100 000 x 1000 pixels is stored in a few bytes and decodes to
  ## 95 MB: refused when the file is opened. Uncompressed, it is read as it is.
  for big in [false, true]:
    var m = mk(big, false, picture(16, 4))
    m.setEntryLong(0, 256, 100_000)
    m.setEntryLong(0, 257, 1000)
    m.setEntryLong(0, 278, 1000)
    discard openOk(m)
    m.setEntryShort(0, 259, 5)
    refused(m).say(trBlockSize, "f.tif cannot be read: one piece of it decodes to 96 MB; " &
      "viewSEG reads pictures in pieces of at most 64 MB. Save it tiled (or in smaller " &
      "strips).")
    # JPEG blocks may decode to 128 MB: the same strip opens, a larger one does not
    m.setEntryShort(0, 259, 7)
    m.setEntryLong(0, 256, 30_000)
    discard openOk(m)
    m.setEntryLong(0, 256, 35_000)
    refused(m).say(trBlockSize, "one piece of it decodes to 134 MB; viewSEG reads pictures " &
      "in pieces of at most 128 MB.")

proc lenient() =
  for big in [false, true]:
    for be in [false, true]:
      # One BitsPerSample value for every sample.
      var p = picture(4, 4, samples = 3, photometric = 2)
      p.extra = @[intTag(258, 3, [8'u64], be)]
      let tf = openOk(mk(big, be, p))
      doAssert tf.images[0].bitsPerSample == 8 and tf.images[0].samplesPerPixel == 3
      # No byte counts: an uncompressed picture's are its sizes.
      for tiled in [false, true]:
        p = if tiled: tiledPicture(40, 20) else: picture(30, 18)
        p.drop = @[279, 325]
        let m = mk(big, be, p)
        var t = openOk(m)
        blocksMatch(m, t, 0, 0)
        var cut = m
        let last = t.images[0].blockCount - 1
        let w = if big: 8 else: 4
        patchUint(cut.data, cut.valueOffset(0, if tiled: 324 else: 273) + last * w,
          uint64(cut.data.len - 2), w, be)
        t = openOk(cut)
        var loc: BlockLocation
        var why: TiffRefusal
        doAssert not t.blockLocation(0, last, loc, why), "the last block is cut"
        p.compression = 5
        refused(mk(big, be, p)).say(trLimit, "is missing")
      # A tag we do not use: its value outside the file, a huge count, a twin.
      p = picture(8, 8)
      p.extra = @[intTag(700, 3, [1'u64, 2, 3, 4, 5, 6, 7, 8], be),
        intTag(701, 3, [1'u64, 2, 3, 4, 5, 6, 7, 8], be), intTag(702, 4, [1'u64], be)]
      var m = mk(big, be, p)
      m.setEntryValue(0, 700, 0xFFFFFFFF'u64)
      m.setEntryCount(0, 702, 1'u64 shl (if big: 62 else: 31))
      patchUint(m.data, m.entryOf(0, 701), 700, 2, be)
      let t = openOk(m)
      doAssert t.images[0].width == 8
      var vals: seq[uint64]
      var why: TiffRefusal
      doAssert not t.readTagUints(0, 700, vals, why), "asked for, the value is refused"
      doAssert why.kind == trLimit
      doAssert not t.readTagUints(0, 702, vals, why)

proc sparseBlocks() =
  for big in [false, true]:
    var m = mk(big, true, picture(16, 16))
    let w = if big: 8 else: 4
    patchUint(m.data, m.valueOffset(0, 273) + w, 0, w, true)
    patchUint(m.data, m.valueOffset(0, 279) + w, 0, w, true)
    var tf = openOk(m)
    var loc: BlockLocation
    var why: TiffRefusal
    doAssert tf.blockLocation(0, 1, loc, why) and loc.sparse and loc.offset == 0 and loc.count == 0
    doAssert tf.blockLocation(0, 0, loc, why) and not loc.sparse
    var buf: seq[byte] = @[1'u8]
    doAssert tf.readBlock(0, 1, buf, why) and buf.len == 0
    # Offset 0 with a count is data at the start of the file, not a sparse block.
    patchUint(m.data, m.valueOffset(0, 279) + w, 4, w, true)
    tf = openOk(m)
    doAssert tf.blockLocation(0, 1, loc, why) and not loc.sparse
    # A non-zero offset with count 0 is an empty block, not a sparse one.
    patchUint(m.data, m.valueOffset(0, 273) + w, 16, w, true)
    patchUint(m.data, m.valueOffset(0, 279) + w, 0, w, true)
    tf = openOk(m)
    doAssert tf.blockLocation(0, 1, loc, why) and not loc.sparse and loc.count == 0

proc hugeCounts() =
  ## A caller's huge `maxCount` for a tag we do not use, with a count of 2^61: refused, no
  ## overflow, whether the value lies outside the file or not.
  for be in [false, true]:
    var p = picture(8, 8)
    p.extra = @[intTag(702, 16, [1'u64], be), doubleTag(703, [1.0], be),
      textTag(704, "text"), intTag(705, 16, [1'u64], be)]
    var m = mk(true, be, p)
    for tag in [702, 703, 704, 705]:
      m.setEntryCount(0, tag, 1'u64 shl 61)
    let tf = openOk(m)
    var u: seq[uint64]
    var d: seq[float64]
    var text: string
    var why: TiffRefusal
    for (tag, name) in [(702, "u"), (705, "u")]:
      doAssert not tf.readTagUints(0, tag, u, why, maxCount = high(int)), name
      doAssert why.kind == trLimit
    doAssert not tf.readTagDoubles(0, 703, d, why, maxCount = high(int))
    doAssert why.kind == trLimit
    doAssert not tf.readTagText(0, 704, text, why, maxBytes = high(int))
    doAssert why.kind == trLimit
    # A count that fits no memory but lies in the file's range as a size: 2^58 DOUBLEs.
    m = mk(true, be, p)
    m.setEntryCount(0, 703, 1'u64 shl 58)
    let t2 = openOk(m)
    doAssert not t2.readTagDoubles(0, 703, d, why, maxCount = high(int))

proc badRanges() =
  var tf = openOk(mk(false, false, picture(16, 8)))
  var buf: seq[byte]
  var why: TiffRefusal
  for (first, count) in [(-1'i64, -1'i64), (-1, 4), (low(int64), 5), (high(int64), 1),
      (0, high(int64)), (5, high(int64)), (1, 64), (65, 0)]:
    doAssert not tf.readBlock(0, 0, buf, why, first = first, count = count),
      $first & " " & $count
    doAssert why.kind == trLimit

proc jpegLayout() =
  # Compression 7 opens for grey, RGB and YCbCr of 8 bits; a block decodes to RGBA8; the
  # JPEGTables tag is read as bytes, at most `MaxJpegTablesBytes`, NULs kept.
  for (photo, spp, kind) in [(1, 1, pmBlackIsZero), (2, 3, pmRgb), (6, 3, pmYCbCr)]:
    var p = tiledPicture(40, 33, 16, 8, spp, photo)
    p.compression = 7
    p.extra = @[TagSpec(tag: 347, typ: 7, count: 6, data: @[0xFF'u8, 0xD8, 0, 1, 0xFF, 0xD9])]
    let tf = openOk(mk(photo == 6, photo == 2, p))
    let img = tf.images[0]
    doAssert img.compression == 7 and img.photometric == kind
    doAssert img.blockRowBytes == 16 * 4 and img.decodedBytes(0) == 16 * 16 * 4
    var why: TiffRefusal
    var b: seq[byte]
    doAssert tf.readTagBytes(0, TagJpegTables, b, why) and b == @[0xFF'u8, 0xD8, 0, 1, 0xFF, 0xD9]
    doAssert not tf.readTagBytes(0, TagJpegTables, b, why, maxBytes = 5)
    why.say(trLimit, "JPEGTables holds more than 5 bytes")
    doAssert not tf.readTagBytes(0, 33550, b, why), "an absent tag"
  var p = picture(40, 33, 8, 3, 6)
  p.compression = 7
  p.rowsPerStrip = 8
  let tf = openOk(mk(false, false, p))
  doAssert tf.images[0].decodedBytes(4) == 40 * 4 * 1, "the last strip is one row"
  var why: TiffRefusal
  var b: seq[byte]
  doAssert not tf.readTagBytes(0, TagJpegTables, b, why), "no tag"
  # a tag of text type is not bytes
  p.extra = @[textTag(347, "abc")]
  doAssert not openOk(mk(false, false, p)).readTagBytes(0, TagJpegTables, b, why)

proc main*() =
  jpegLayout()
  rgbWithoutSamples()
  laterDirectories()
  decodedCap()
  lenient()
  sparseBlocks()
  hugeCounts()
  badRanges()
  layouts()
  kinds()
  overviews()
  refusals()
  blockSizes()
  hostile()
  truncation()
  tags()
  lazyTables()
  block file_size:
    let m = mk(false, false, picture(8, 8))
    doAssert openOk(m).fileSize == int64(m.data.len)
  echo "ttiffread: ok"

when isMainModule:
  main()
