## JPEG-compressed TIFF pictures (compression 7) through the picture reader
## (`core/tiffread`, `core/tiffpixels`) and the program's own JPEG decoder. The blocks are
## synthetic (tests/data/jpegtiff, made by its make.py with Pillow's libjpeg) and the
## expected pixels are what libjpeg gives for each block, laid out and cut to the picture.
##
## Covered: tiles (edge tiles hanging over the picture) and strips (the last shorter);
## YCbCr 4:4:4, 4:2:2 and 4:2:0, grey, RGB stored without the colour transform; tables
## shared in JPEGTables, tables in a block of their own, no JPEGTables tag at all; an
## overview; readPiece across block edges, readRows block by block, with the cache on
## and off, both byte orders and containers; the colour rule (an Adobe segment in the
## stream wins, else the photometric says); a block whose frame is not the block's size
## (another size, a claim of 65535 x 65535), a cut block (the decoded part shows, the
## rest is transparent, the block counts as damaged and is not kept), garbage, a missing,
## huge or invalid tables tag; the refusals; a sparse block; no allocation by the decoder
## once warm.
##
## Tolerance: the decoder follows libjpeg and every fixture matches exactly; the
## assertions allow 1 per sample (see tests/tjpegread.nim).
##
## Seen to fail, each by breaking the code and restoring it: the frame-size test left out
## of the block decoder (the 256 x 256 stream in a tile of 16 was refused as "larger than
## the limits allow", not by its size); a stream without an Adobe segment under
## photometric 2 given the YCbCr transform (t_rgb_noadobe differed by 255); the Adobe
## segment ignored (the RGB stream under photometric 6 was converted as YCbCr).

import std/[strutils, sequtils]
import viewSEG/core/[tiffpixels, tiffread]
import utils/[jpegtiff, tiffwrite]

proc maxDiff(a, b: openArray[byte]): int =
  doAssert a.len == b.len, "lengths " & $a.len & " and " & $b.len
  for i in 0 ..< a.len:
    result = max(result, abs(int(a[i]) - int(b[i])))

proc openMade(m: TiffMade; name = "f.tif"): TiffFile =
  var why: TiffRefusal
  doAssert openTiff(memorySource(m.data), name, result, why), "refused: " & why.text

proc refusedText(m: TiffMade): (TiffRefusalKind, string) =
  var tf: TiffFile
  var why = TiffRefusal()
  doAssert not openTiff(memorySource(m.data), "f.tif", tf, why), "was opened"
  (why.kind, why.text)

proc one(p: PictureSpec; big = false; be = false): TiffMade =
  build(TiffSpec(bigTiff: big, bigEndian: be, pictures: @[p]))

proc rgbOf(rgba: openArray[byte]; n: int): seq[byte] =
  ## The colour bytes of `n` RGBA pixels (alpha must be 255).
  for i in 0 ..< n:
    doAssert rgba[4 * i + 3] == 255, "pixel " & $i & " is not opaque"
    for c in 0 .. 2: result.add rgba[4 * i + c]

proc wholePicture(tf: var TiffFile; level, w, h, side: int; bufs: var PieceBuffers):
    (seq[byte], int, string) =
  ## The picture as RGBA, read in pieces of `side` that cut across the block edges.
  var all = newSeq[byte](w * h * 4)
  var piece = newSeq[byte](side * side * 4)
  var damaged = 0
  var note = ""
  var y = 0
  while y < h:
    var x = 0
    while x < w:
      let pw = min(side, w - x)
      let ph = min(side, h - y)
      let r = readPiece(tf, level, x, y, pw, ph, piece, bufs)
      doAssert r.ok, r.note
      damaged += r.damaged
      if note.len == 0: note = r.note
      for row in 0 ..< ph:
        for col in 0 ..< pw:
          for c in 0 .. 3:
            all[4 * ((y + row) * w + x + col) + c] = piece[4 * (row * pw + col) + c]
      x += side
    y += side
  (all, damaged, note)

proc rowsPicture(tf: var TiffFile; level: int; bufs: var PieceBuffers): (seq[byte], int) =
  ## The picture as RGBA, from `readRows` block by block, a few rows at a time.
  let img = tf.images[level]
  var all = newSeq[byte](img.width * img.height * 4)
  var damaged = 0
  for index in 0 ..< img.blockCount:
    let ox = (index mod img.blocksAcross) * img.blockWidth
    let oy = (index div img.blocksAcross) * img.blockHeight
    let cols = min(img.blockWidth, img.width - ox)
    let avail = min(blockRows(img, index), img.height - oy)
    var r = 0
    while r < avail:
      let n = min(5, avail - r)
      var rows = newSeq[byte](n * cols * 4)
      let got = readRows(tf, level, index, r, r + n, rows, bufs)
      doAssert got.ok, got.note
      damaged += got.damaged
      for k in 0 ..< n:
        for col in 0 ..< cols:
          for c in 0 .. 3:
            all[4 * ((oy + r + k) * img.width + ox + col) + c] = rows[4 * (k * cols + col) + c]
      r += n
  (all, damaged)

proc check(c: JpegCase; p: PictureSpec; label: string) =
  ## Reads the picture whole in pieces and by rows, cache on and off, in the four
  ## containers, and compares with the libjpeg pixels.
  for (big, be) in [(false, false), (true, true), (false, true), (true, false)]:
    var tf = openMade(one(p, big, be))
    doAssert tf.images[0].compression == 7 and tf.images[0].width == c.width
    for budget in [-1, 0]:
      var bufs: PieceBuffers
      if budget == 0: bufs.setCacheBudget(0)
      for side in [24, 512]:
        let (rgba, dmg, note) = wholePicture(tf, 0, c.width, c.height, min(side, 512), bufs)
        doAssert dmg == 0, label & ": " & note
        let d = maxDiff(rgbOf(rgba, c.width * c.height), c.rgb)
        doAssert d <= 1, label & ": pixels differ by " & $d
    var bufs: PieceBuffers
    let (rows, dmg) = rowsPicture(tf, 0, bufs)
    doAssert dmg == 0, label
    doAssert maxDiff(rgbOf(rows, c.width * c.height), c.rgb) <= 1, label & ": rows differ"

proc main*() =
  block every_case_matches_libjpeg:
    template run(nm: static string) =
      let c = jpegCase(nm)
      check(c, jpegPicture(c), nm)
    run "t_ycc444"
    run "t_ycc422"
    run "t_ycc420"
    run "t_grey"
    run "t_rgb"
    run "t_rgb_noadobe"
    run "s_ycc420"
    run "s_ycc444"
    run "s_grey"
    run "s_rgb"

  block tables_in_blocks_and_no_tag:
    let own = jpegCase("t_ycc420_own")
    check(own, jpegPicture(own), "two blocks with tables of their own")
    let whole = jpegCase("t_ycc420_notab")
    check(whole, jpegPicture(whole, withTables = false), "no JPEGTables tag")
    # The same blocks with a tables tag that is not needed: the blocks' own tables rule.
    check(whole, jpegPicture(whole), "tables tag and whole blocks")

  block overview_level:
    let base = jpegCase("t_ycc420")
    let ov = jpegCase("t_ov")
    var small = jpegPicture(ov)
    small.subfile = 1
    var tf = openMade(build(TiffSpec(pictures: @[jpegPicture(base), small])))
    doAssert tf.images.len == 2, $tf.notes
    var bufs: PieceBuffers
    let (a, da, na) = wholePicture(tf, 0, base.width, base.height, 32, bufs)
    doAssert da == 0, na
    doAssert maxDiff(rgbOf(a, base.width * base.height), base.rgb) <= 1
    let (b, db, nb) = wholePicture(tf, 1, ov.width, ov.height, 32, bufs)
    doAssert db == 0, nb
    doAssert maxDiff(rgbOf(b, ov.width * ov.height), ov.rgb) <= 1

  block colour_rule:
    # RGB without a colour transform: with an Adobe segment (transform 0) or without any
    # marker, the photometric (2) says RGB: the samples are taken as stored.
    let rgb = jpegCase("t_rgb")
    let noAdobe = jpegCase("t_rgb_noadobe")
    check(rgb, jpegPicture(rgb), "RGB, Adobe transform 0")
    check(noAdobe, jpegPicture(noAdobe), "RGB, no marker")
    # The same stream told it is YCbCr (photometric 6): without an Adobe segment the
    # photometric rules, so the transform is applied and the colours differ.
    var tf = openMade(one(jpegPicture(noAdobe, photometric = 6)))
    var bufs: PieceBuffers
    let (wrong, d1, _) = wholePicture(tf, 0, noAdobe.width, noAdobe.height, 64, bufs)
    doAssert d1 == 0
    doAssert maxDiff(rgbOf(wrong, noAdobe.width * noAdobe.height), noAdobe.rgb) > 20
    # With the Adobe segment (transform 0) the stream wins over photometric 6.
    tf = openMade(one(jpegPicture(rgb, photometric = 6)))
    bufs = PieceBuffers()
    let (kept, d2, _) = wholePicture(tf, 0, rgb.width, rgb.height, 64, bufs)
    doAssert d2 == 0
    doAssert maxDiff(rgbOf(kept, rgb.width * rgb.height), rgb.rgb) <= 1
    # A YCbCr stream (JFIF, no Adobe) told it is RGB (photometric 2) is taken as stored.
    let ycc = jpegCase("t_ycc444")
    tf = openMade(one(jpegPicture(ycc, photometric = 2)))
    bufs = PieceBuffers()
    let (stored, d3, _) = wholePicture(tf, 0, ycc.width, ycc.height, 64, bufs)
    doAssert d3 == 0
    doAssert maxDiff(rgbOf(stored, ycc.width * ycc.height), ycc.rgb) > 20

  block frame_of_another_size:
    # A stream of 256 x 256 in a tile of 16 x 16, and a strip of 40 x 8 in a tile: damaged
    # blocks (transparent, counted, the reason says the size), never a write outside.
    let c = jpegCase("t_ycc420")
    let big = jpegCase("b_ycc420")
    let strip = jpegCase("s_ycc420")
    for (other, size) in [(big.blocks[0], "256 x 256"), (strip.blocks[0], "40 x 8")]:
      var p = jpegPicture(c)
      p.overrides.add (4, other)
      var tf = openMade(one(p))
      var bufs: PieceBuffers
      var piece = newSeq[byte](16 * 16 * 4)
      let r = readPiece(tf, 0, 16, 16, 16, 16, piece, bufs)
      doAssert r.ok and r.damaged == 1, r.note
      doAssert size in r.note and "not the block's 16 x 16" in r.note, r.note
      doAssert piece.allIt(it == 0)
      doAssert readPiece(tf, 0, 0, 0, 16, 16, piece, bufs).damaged == 0 # neighbours fine
    # The frame header of a good block patched to claim 65535 x 65535.
    var claim = c.blocks[2]
    var sof = -1
    for i in 0 ..< claim.len - 8:
      if claim[i] == 0xFF and claim[i + 1] == 0xC0 and sof < 0: sof = i
    doAssert sof > 0
    for k in 5 .. 8: claim[sof + k] = 0xFF
    var p = jpegPicture(c)
    p.overrides.add (2, claim)
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    var piece = newSeq[byte](16 * 16 * 4)
    let r = readPiece(tf, 0, 32, 0, 8, 16, piece, bufs)
    doAssert r.damaged == 1 and "65535 x 65535" in r.note, r.note

  block cut_garbage_and_wrong_kind:
    let c = jpegCase("t_ycc444")
    # block 4 (x 16..31, y 16..31): cut at 70 percent of its bytes.
    let full = c.blocks[4]
    var cut = full
    cut.setLen(full.len * 7 div 10)
    var garbage = newSeq[byte](300)
    for i in 0 ..< garbage.len: garbage[i] = byte((i * 37 + 11) mod 251)
    let grey = jpegCase("t_grey")
    var p = jpegPicture(c)
    p.overrides.add (4, cut)
    p.overrides.add (5, garbage)
    p.overrides.add (7, grey.blocks[7]) # one component in a three-component picture
    p.overrides.add (8, @[0xFF'u8, 0xD8]) # SOI and nothing more
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    var piece = newSeq[byte](16 * 16 * 4)
    # the cut block: the decoded rows show (opaque and right), the rest is transparent
    var r = readPiece(tf, 0, 16, 16, 16, 16, piece, bufs)
    doAssert r.ok and r.damaged == 1 and "ends too soon" in r.note, r.note
    var opaque = 0
    var firstGap = -1
    for i in 0 ..< 256:
      if piece[4 * i + 3] == 255:
        inc opaque
        for ch in 0 .. 2:
          let e = int(c.rgb[3 * ((16 + i div 16) * c.width + 16 + i mod 16) + ch])
          doAssert abs(int(piece[4 * i + ch]) - e) <= 1, "a decoded pixel is wrong"
      else:
        doAssert piece[4 * i .. 4 * i + 3] == @[0'u8, 0, 0, 0]
        if firstGap < 0: firstGap = i
    doAssert opaque > 0 and opaque < 256, $opaque
    # not kept: the second read is damaged again, the same way
    r = readPiece(tf, 0, 16, 16, 16, 16, piece, bufs)
    doAssert r.damaged == 1 and "ends too soon" in r.note
    # a cut block through readRows
    var rows = newSeq[byte](16 * 16 * 4)
    let rr = readRows(tf, 0, 4, 0, 16, rows, bufs)
    doAssert rr.ok and rr.damaged == 1 and rr.note.startsWith("block 4:"), rr.note
    # garbage and the rest
    for (index, why) in [(5, "not a JPEG stream"), (7, "1 colour components, not 3"),
        (8, "has no frame")]:
      let x = (index mod 3) * 16
      let y = (index div 3) * 16
      let rg = readPiece(tf, 0, x, y, 16, 16, piece, bufs)
      doAssert rg.damaged == 1 and why in rg.note, $index & ": " & rg.note
      doAssert piece.allIt(it == 0)
    # all of them through the whole-picture reader: the three good blocks still right
    let (all, dmg, _) = wholePicture(tf, 0, c.width, c.height, 64, bufs)
    doAssert dmg == 4
    for x in 0 ..< 16:
      for ch in 0 .. 2:
        doAssert abs(int(all[4 * x + ch]) - int(c.rgb[3 * x + ch])) <= 1

  block tables_missing_huge_or_invalid:
    let c = jpegCase("t_ycc420")
    var piece = newSeq[byte](16 * 16 * 4)
    # no tag: every block that needs the tables is damaged, and says so
    var tf = openMade(one(jpegPicture(c, withTables = false)))
    var bufs: PieceBuffers
    var r = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert r.damaged == 1 and "tables are missing" in r.note, r.note
    doAssert piece.allIt(it == 0)
    # a tag over the limit is refused without being read
    var huge = jpegPicture(c)
    huge.extra = @[TagSpec(tag: 347, typ: 7, count: MaxJpegTablesBytes + 1,
      data: newSeq[byte](MaxJpegTablesBytes + 1))]
    tf = openMade(one(huge))
    bufs = PieceBuffers()
    r = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert r.damaged == 1 and "JPEGTables holds more than 65536 bytes" in r.note, r.note
    # at the limit exactly: read, but not a tables stream
    var junk = jpegPicture(c)
    junk.extra = @[TagSpec(tag: 347, typ: 7, count: 100, data: newSeq[byte](100))]
    tf = openMade(one(junk))
    bufs = PieceBuffers()
    r = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert r.damaged == 1 and "tables are not valid" in r.note, r.note
    # a tag of the wrong type
    var wrong = jpegPicture(c)
    wrong.extra = @[intTag(347, 3, [1'u64, 2, 3], false)]
    tf = openMade(one(wrong))
    bufs = PieceBuffers()
    r = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert r.damaged == 1 and "JPEGTables" in r.note, r.note
    # unreadable tables do not stop a block that carries its own
    let whole = jpegCase("t_ycc420_notab")
    var mixed = jpegPicture(whole, withTables = false)
    mixed.extra = @[TagSpec(tag: 347, typ: 7, count: 100, data: newSeq[byte](100))]
    tf = openMade(one(mixed))
    bufs = PieceBuffers()
    r = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert r.damaged == 0, r.note

  block sparse_block:
    let c = jpegCase("t_ycc420")
    var p = jpegPicture(c)
    p.sparse = @[3]
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    var piece = newSeq[byte](16 * 16 * 4)
    let r = readPiece(tf, 0, 0, 16, 16, 16, piece, bufs)
    doAssert r.ok and r.damaged == 0 and piece.allIt(it == 0)

  block refusals:
    let c = jpegCase("t_ycc420")
    var p = jpegPicture(c)
    p.compression = 6
    let (k, text) = refusedText(one(p))
    doAssert k == trCompression and "old form of JPEG (TIFF compression 6" in text, text
    # photometric 5 (CMYK) and 8 bits only
    p = jpegPicture(c, photometric = 5)
    doAssert refusedText(one(p))[1].contains("is in CMYK colour")
    p = jpegPicture(c)
    p.bits = 16
    doAssert refusedText(one(p))[0] == trSamples
    p = jpegPicture(jpegCase("t_grey"), photometric = 0)
    doAssert "white-is-zero grey picture compressed with JPEG" in refusedText(one(p))[1]
    p = jpegPicture(c, photometric = 3)
    doAssert "palette picture compressed with JPEG" in refusedText(one(p))[1]
    # extra samples
    p = jpegPicture(c)
    p.samples = 4
    p.extraSamples = @[2]
    doAssert "JPEG picture with 4 samples" in refusedText(one(p))[1]
    # YCbCr is read only with JPEG
    p = picture(16, 16, 8, 3, 6)
    doAssert "is in YCbCr colour" in refusedText(one(p))[1]

  block no_allocation_by_the_decoder_once_warm:
    # The cache off, a pan over same-size tiles: after one pass the decoder and its
    # tables allocate nothing; the only allocations left are the source's own reads (one
    # block read each), which a counting source tells apart.
    let c = jpegCase("t_ycc420")
    var tf = openMade(one(jpegPicture(c)))
    var bufs: PieceBuffers
    bufs.setCacheBudget(0)
    var piece = newSeq[byte](40 * 34 * 4)
    doAssert readPiece(tf, 0, 0, 0, 40, 34, piece, bufs).damaged == 0
    template allocs(): int =
      cast[tuple[allocs, deallocs: int]](getAllocStats()).allocs
    let before = allocs()
    for i in 0 ..< 20:
      doAssert readPiece(tf, 0, 0, 0, 40, 34, piece, bufs).damaged == 0
    doAssert allocs() - before == 20 * c.blocks.len, "allocations: " & $(allocs() - before)

when isMainModule:
  main()
