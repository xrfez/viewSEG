## JPEG-compressed TIFF pictures (compression 7) through the picture reader
## (`core/tiffread`, `core/tiffpixels`) with nimJPEGio. The blocks are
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
## assertions allow 1 per sample.
##
## Seen to fail, each by breaking the code and restoring it: the frame-size test left out
## of the block decoder (the 256 x 256 stream in a tile of 16 was refused as "larger than
## the limits allow", not by its size); a stream without an Adobe segment under
## photometric 2 given the YCbCr transform (t_rgb_noadobe differed by 255); the Adobe
## segment ignored (the RGB stream under photometric 6 was converted as YCbCr).
##
## A bad code: the decoder's guesses behind it are transparent, and so is what takes in
## their colour. Seen to fail with `reachX` or `reachY` left at 0 (visible pixels differed),
## without `min(.., h - 1)` (good pixels of the last row hidden), without `max(0, ..)`
## (index out of bounds) and with a grey MCU taken as 8 x 8 (768 pixels shown, not 3072).
## Seen to fail by removing each `clearGuesses` call (the guesses showed, opaque), its test
## of `jsDamaged` (a cut stream with restart markers showed nothing), of `progressive` (a
## progressive stream with one bad interval showed nothing), of `mcus < mcusTotal` (a stream
## with a wrong restart marker and every MCU good showed nothing) and of the restart
## interval (guesses showed).

import std/[strutils, sequtils]
import nimJPEGio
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

const Damaged = "block 0: the image data is damaged"

proc encoded(
    side: int; restart = 0; progressive = false; subsampling = jss444
): seq[byte] =
  ## A YCbCr JPEG of a smooth gradient, `side` x `side`.
  var rgb = newSeq[byte](side * side * 3)
  for i in 0 ..< side * side:
    rgb[3 * i] = byte(i mod side * 7)
    rgb[3 * i + 1] = byte(i div side * 7)
    rgb[3 * i + 2] = byte((i mod side + i div side) * 3)
  result = @[]
  let st = encodeJpeg(
    rgb,
    side,
    side,
    result,
    JpegEncodeOptions(
      quality: 90,
      subsampling: subsampling,
      restartInterval: restart,
      progressive: progressive,
    ),
  )
  doAssert st == jsOk, $st

proc scanStart(stream: openArray[byte]): int =
  ## The first byte of the first scan's coded data.
  result = 0
  while not (stream[result] == 0xFF and stream[result + 1] == 0xDA):
    inc result
  result += 2 + int(stream[result + 2]) * 256 + int(stream[result + 3])

proc spoil(stream: var seq[byte]; at: int) =
  ## Writes sixteen 1 bytes (stuffed) over the coded data at `at`: no Huffman code is
  ## all ones, so what reads them meets a bad code.
  for i in 0 ..< 8:
    stream[at + 2 * i] = 0xFF
    stream[at + 2 * i + 1] = 0x00

proc markers(stream: openArray[byte]): seq[int] =
  ## Where the restart markers stand.
  result = @[]
  for i in scanStart(stream) ..< stream.len - 1:
    if stream[i] == 0xFF and stream[i + 1] in 0xD0'u8 .. 0xD7'u8:
      result.add i

proc tile(stream: seq[byte]; side: int): (PieceResult, seq[byte]) =
  ## `stream` read as the one tile of a YCbCr picture.
  var p = tiledPicture(side, side, side, 8, 3, 6)
  p.compression = 7
  p.content = @[stream]
  var tf = openMade(one(p))
  var bufs: PieceBuffers
  var rgba = newSeq[byte](side * side * 4)
  let r = readPiece(tf, 0, 0, 0, side, side, rgba, bufs)
  (r, rgba)

proc opaque(rgba: openArray[byte]): int =
  result = 0
  for i in 0 ..< rgba.len div 4:
    if rgba[4 * i + 3] == 255:
      inc result
    else:
      doAssert rgba[4 * i .. 4 * i + 3] == @[0'u8, 0, 0, 0]

proc greyEncoded(side: int; sampling: byte): seq[byte] =
  ## A grey JPEG whose frame header claims `sampling` (h in the high half, v in the low).
  ## The coded data of one component is the same for every sampling.
  var grey = newSeq[byte](side * side)
  for i in 0 ..< grey.len:
    grey[i] = byte((i mod side + i div side) * 2)
  result = @[]
  let st = encodeJpeg(grey, side, side, result,
    JpegEncodeOptions(quality: 90, layout: jlGrey))
  doAssert st == jsOk, $st
  var sof = 0
  while not (result[sof] == 0xFF and result[sof + 1] == 0xC0):
    inc sof
  result[sof + 11] = sampling

proc strip(stream: seq[byte]; w, h, samples: int): (PieceResult, seq[byte]) =
  ## `stream` read as the one strip of a grey or YCbCr picture.
  var p = picture(w, h, 8, samples, if samples == 1: 1 else: 6)
  p.rowsPerStrip = h
  p.compression = 7
  p.content = @[stream]
  var tf = openMade(one(p))
  var bufs: PieceBuffers
  var rgba = newSeq[byte](w * h * 4)
  let r = readPiece(tf, 0, 0, 0, w, h, rgba, bufs)
  (r, rgba)

proc sweep(w, h: int; sub: JpegSubsampling; reachX, reachY: int) =
  ## Bad codes all along the coded data: a pixel shows exactly when neither it nor a
  ## neighbour the upsampling takes in is in a guess, and then as the whole stream has it.
  var rgb = newSeq[byte](w * h * 3)
  for i in 0 ..< w * h:
    rgb[3 * i] = byte(i mod w * 3)
    rgb[3 * i + 1] = byte(i div w * 3)
    rgb[3 * i + 2] = byte((i mod w div 4 + i div w div 4) mod 2 * 250)
  var whole: seq[byte] = @[]
  doAssert encodeJpeg(rgb, w, h, whole,
    JpegEncodeOptions(quality: 90, subsampling: sub)) == jsOk
  let (wr, want) = strip(whole, w, h, 3)
  doAssert wr.damaged == 0, wr.note
  let mcuW = if sub == jss444: 8 else: 16
  let mcuH = if sub == jss420: 16 else: 8
  let across = (w + mcuW - 1) div mcuW
  var dec: JpegDecoder
  var res = newSeq[byte](w * h * 3)
  var damaged = 0
  for at in countup(scanStart(whole), whole.len - 20, 7):
    var bad = whole
    spoil(bad, at)
    let d = decodeJpeg(dec, bad, res, JpegOptions())
    if d.status == jsDamaged and d.mcus < d.mcusTotal:
      inc damaged
      let (_, got) = strip(bad, w, h, 3)
      for y in 0 ..< h:
        for x in 0 ..< w:
          # the last neighbour in raster order is the first to be a guess
          let n = min(y + reachY, h - 1) div mcuH * across + min(x + reachX, w - 1) div mcuW
          let i = 4 * (y * w + x)
          let label = $sub & " " & $w & " x " & $h & ", bad code at " & $at &
            ", pixel " & $x & "," & $y
          doAssert (got[i + 3] == 255) == (n < d.mcus), label
          if n < d.mcus:
            doAssert maxDiff(got[i .. i + 3], want[i .. i + 3]) <= 1, label
  doAssert damaged > 10, $damaged

proc main*() =
  block a_bad_code_shows_only_the_mcus_before_it:
    # 4:4:4 in 8 x 8 MCUs and 4:2:0 in 16 x 16: the MCUs before the bad code as the whole
    # stream gives them, everything from it on transparent, the words of a damaged block.
    for (side, sub, mcu) in [(32, jss444, 8), (64, jss420, 16)]:
      let whole = encoded(side, subsampling = sub)
      let (wr, want) = tile(whole, side)
      doAssert wr.damaged == 0 and opaque(want) == side * side, wr.note
      var bad = whole
      spoil(bad, scanStart(bad) + (bad.len - scanStart(bad)) div 2)
      let (r, got) = tile(bad, side)
      doAssert r.damaged == 1 and r.note == Damaged, r.note
      var res = newSeq[byte](side * side * 3)
      var dec: JpegDecoder
      let good = decodeJpeg(dec, bad, res, JpegOptions()).mcus
      doAssert good > 0 and good < 16, $good
      # 4:2:0 also hides the column left of a guess and the row above one
      let reach = if sub == jss420: 1 else: 0
      for i in 0 ..< side * side:
        let x = min(i mod side + reach, side - 1)
        let y = min(i div side + reach, side - 1)
        let n = y div mcu * (side div mcu) + x div mcu
        doAssert (got[4 * i + 3] == 255) == (n < good), "pixel " & $i
        if n < good:
          doAssert got[4 * i .. 4 * i + 3] == want[4 * i .. 4 * i + 3], "pixel " & $i

  block a_guess_colour_reaches_no_visible_pixel:
    sweep(64, 64, jss420, 1, 1)
    sweep(61, 48, jss420, 1, 1)
    sweep(61, 48, jss422, 1, 0)
    sweep(61, 48, jss444, 0, 0)

  block grey_mcus_follow_the_frames_sampling:
    # a bad code at three quarters of 64 x 64: 12 of 16 MCUs of 16 x 16 are 3072 pixels
    for sampling in [0x11'u8, 0x22, 0x21, 0x12]:
      var bad = greyEncoded(64, sampling)
      spoil(bad, scanStart(bad) + (bad.len - scanStart(bad)) * 3 div 4)
      let (r, got) = strip(bad, 64, 64, 1)
      doAssert r.damaged == 1 and r.note == Damaged, r.note
      doAssert opaque(got) == 3072, $sampling & ": " & $opaque(got)

  block a_bad_code_in_a_tall_last_strip:
    let c = jpegCase("s_fulllast")
    var p = jpegPicture(c)
    let last = c.blocks.high
    var bad = c.blocks[last]
    spoil(bad, scanStart(bad) + 8)
    p.overrides.add (last, bad)
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    let top = last * c.blockH
    var rgba = newSeq[byte](c.width * (c.height - top) * 4)
    let r = readPiece(tf, 0, 0, top, c.width, c.height - top, rgba, bufs)
    doAssert r.damaged == 1 and "damaged" in r.note, r.note
    doAssert opaque(rgba) < c.width * (c.height - top) div 2, $opaque(rgba)

  block restart_markers:
    let whole = encoded(32, restart = 1)
    let marks = markers(whole)
    doAssert marks.len == 15, $marks.len
    # a bad code: good MCUs follow guesses, so nothing of the block is shown
    var bad = whole
    spoil(bad, marks[6] + 2)
    var (r, got) = tile(bad, 32)
    doAssert r.damaged == 1 and r.note == Damaged, r.note
    doAssert opaque(got) == 0, $opaque(got)
    # cut short: nothing is guessed, the decoded part shows
    var cut = whole
    cut.setLen(marks[9])
    (r, got) = tile(cut, 32)
    doAssert r.damaged == 1 and "ends too soon" in r.note, r.note
    doAssert opaque(got) > 0 and opaque(got) < 32 * 32, $opaque(got)
    # a marker with the wrong number and every MCU good: shown whole, marked damaged
    var renumbered = whole
    renumbered[marks[6] + 1] = 0xD1
    (r, got) = tile(renumbered, 32)
    doAssert r.damaged == 1 and r.note == Damaged, r.note
    doAssert opaque(got) == 32 * 32, $opaque(got)

  block progressive_bad_code_guesses_nothing:
    var bad = encoded(32, restart = 1, progressive = true)
    spoil(bad, markers(bad)[6] + 2)
    let (r, got) = tile(bad, 32)
    doAssert r.damaged == 1 and r.note == Damaged, r.note
    doAssert opaque(got) > 0, $opaque(got)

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

  block progressive_blocks:
    # Progressive tiles and strips (whole blocks: the tables are defined between the scans)
    # decode exactly as libjpeg does.
    let tiles = jpegCase("t_prog")
    check(tiles, jpegPicture(tiles, withTables = false), "progressive tiles")
    let strips = jpegCase("s_prog")
    check(strips, jpegPicture(strips, withTables = false), "progressive strips")
    # A script that ends early (only its first two scans, then the end of image) is shown
    # whole but coarse: a note, no damage, and not kept in the cache.
    var cut = tiles.blocks[4]
    var scans: seq[int] = @[]
    for i in 0 ..< cut.len - 1:
      if cut[i] == 0xFF and cut[i + 1] == 0xDA: scans.add i
    doAssert scans.len > 3, $scans.len
    cut.setLen(scans[2])
    cut.add [0xFF'u8, 0xD9]
    var p = jpegPicture(tiles, withTables = false)
    p.overrides.add (4, cut)
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    var piece = newSeq[byte](16 * 16 * 4)
    for round in 0 .. 1:
      let r = readPiece(tf, 0, 16, 16, 16, 16, piece, bufs)
      doAssert r.ok and r.damaged == 0 and r.note.startsWith("block 4: ") and
        "progressive" in r.note, r.note
      doAssert rgbOf(piece, 256).len == 768, "all opaque"
    let rr = readRows(tf, 0, 4, 0, 16, piece, bufs)
    doAssert rr.damaged == 0 and "progressive" in rr.note, rr.note
    # the other blocks of the picture are whole and silent
    let ok = readPiece(tf, 0, 0, 0, 16, 16, piece, bufs)
    doAssert ok.damaged == 0 and ok.note.len == 0

  block last_strip_with_a_whole_strip_frame:
    # A last strip of fewer rows whose stream holds a frame of the whole RowsPerStrip is read
    # (its top rows are the block); a frame of another height is damaged.
    let small = jpegCase("s_fulllast")
    check(small, jpegPicture(small), "s_fulllast")
    let wide = jpegCase("s_fulllast_252")
    check(wide, jpegPicture(wide), "s_fulllast_252")
    let c = jpegCase("s_ycc420") # strips of 8, the last of 3 rows with a frame of 3
    let tall = jpegCase("s_fulllast")
    var p = jpegPicture(c)
    p.overrides.add (4, tall.blocks[4]) # a frame of 8 where 3 rows are
    var tf = openMade(one(p))
    var bufs: PieceBuffers
    var piece = newSeq[byte](40 * 3 * 4)
    doAssert readPiece(tf, 0, 0, 32, 40, 3, piece, bufs).damaged == 0
    # a frame smaller than the block, in a strip that is not the last, and a taller one
    p = jpegPicture(c)
    p.overrides.add (1, c.blocks[4]) # 3 rows where 8 are
    p.overrides.add (2, jpegCase("s_ycc444").blocks[0]) # 16 rows where 8 are
    p.overrides.add (3, tall.blocks[4]) # 8 rows: right
    tf = openMade(one(p))
    bufs = PieceBuffers()
    var strip = newSeq[byte](40 * 8 * 4)
    var r = readPiece(tf, 0, 0, 8, 40, 8, strip, bufs)
    doAssert r.damaged == 1 and "40 x 3 pixels, not the block's 40 x 8" in r.note, r.note
    r = readPiece(tf, 0, 0, 16, 40, 8, strip, bufs)
    doAssert r.damaged == 1 and "40 x 16 pixels" in r.note, r.note

  block fingerprint_tells_files_that_differ_in_tables_size_apart:
    # The tables' byte count and place in the file are part of the fingerprint (from the
    # directory, no read). Two files of the same size and layout whose tables tag count differs (
    # by two bytes, the end marker cut off, and a quantisation value changed) are
    # told apart and the second shows its own pixels.
    let c = jpegCase("t_ycc420")
    var altered = c
    altered.tables[7] = altered.tables[7] + 40 # the first quantisation value
    var fa = openMade(one(jpegPicture(c)))
    var mb = one(jpegPicture(altered))
    mb.setEntryCount(0, 347, uint64(altered.tables.len - 2))
    var fb = openMade(mb)
    var bufs: PieceBuffers
    var pa = newSeq[byte](16 * 16 * 4)
    var pb = newSeq[byte](16 * 16 * 4)
    doAssert readPiece(fa, 0, 0, 0, 16, 16, pa, bufs).damaged == 0
    doAssert readPiece(fb, 0, 0, 0, 16, 16, pb, bufs).damaged == 0
    var fresh: PieceBuffers
    var want = newSeq[byte](16 * 16 * 4)
    doAssert readPiece(fb, 0, 0, 0, 16, 16, want, fresh).damaged == 0
    doAssert pa != pb and pb == want, "the first file's tables were used for the second"
    # What the fingerprint does not see: tables of the same size and place that differ only
    # in a value. The first file's stay in use until the caller's `reset`, the real guard.
    var same = c
    same.tables[7] = same.tables[7] + 40
    var fc = openMade(one(jpegPicture(same)))
    doAssert readPiece(fa, 0, 0, 0, 16, 16, pa, bufs).damaged == 0
    var pc = newSeq[byte](16 * 16 * 4)
    doAssert readPiece(fc, 0, 0, 0, 16, 16, pc, bufs).damaged == 0
    doAssert pc == pa, "not told apart without a reset"
    reset bufs
    doAssert readPiece(fc, 0, 0, 0, 16, 16, pc, bufs).damaged == 0
    doAssert pc != pa, "after a reset the second file's tables are read"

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
    # The colour rule: an Adobe segment decides (transform 0 RGB as stored, else YCbCr
    # converted); without one a JFIF segment means YCbCr; with neither the photometric
    # decides. RGB without a colour transform: with an Adobe segment (transform 0) or without any
    # marker, the photometric (2) says RGB: the samples are taken as stored.
    let rgb = jpegCase("t_rgb")
    let noAdobe = jpegCase("t_rgb_noadobe")
    check(rgb, jpegPicture(rgb), "RGB, Adobe transform 0")
    check(noAdobe, jpegPicture(noAdobe), "RGB, no marker")
    # The same stream told it is YCbCr (photometric 6): with no Adobe and no JFIF segment the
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
    # A YCbCr stream with a JFIF segment and no Adobe segment, told it is RGB
    # (photometric 2): the JFIF segment says YCbCr, so it is converted all the same.
    let ycc = jpegCase("t_ycc444")
    check(ycc, jpegPicture(ycc, photometric = 2), "JFIF YCbCr under photometric 2")
    # An Adobe segment beats a JFIF segment: RGB data (Adobe transform 0) with a JFIF
    # segment added stays RGB under photometric 6; a JFIF stream with an Adobe segment of
    # transform 1 is YCbCr under photometric 2.
    const Jfif = [0xFF'u8, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]
    const AdobeYcc = [0xFF'u8, 0xEE, 0, 14, 0x41, 0x64, 0x6F, 0x62, 0x65, 0, 100, 0, 0, 0, 0, 1]
    var marked = jpegPicture(rgb, photometric = 6)
    for b in marked.content.mitems: b = @[b[0], b[1]] & @Jfif & b[2 .. ^1]
    check(rgb, marked, "Adobe RGB and JFIF under photometric 6")
    marked = jpegPicture(ycc, photometric = 2)
    for b in marked.content.mitems: b = @[b[0], b[1]] & @AdobeYcc & b[2 .. ^1]
    check(ycc, marked, "Adobe YCbCr and JFIF under photometric 2")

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
    for (index, why) in [(5, "not a JPEG stream"), (7, "1 colour component, not 3"),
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
