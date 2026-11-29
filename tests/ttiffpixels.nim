## The conversion of TIFF blocks to premultiplied RGBA8 pieces (`core/tiffpixels`) on
## pictures the test writes, every pixel known: each colour kind (grey of 1, 2, 4 and 8
## bits in both senses, palette of 1, 2, 4 and 8 bits, RGB, grey and RGB with an
## associated or unassociated alpha, an unnamed extra sample) in each compression (none,
## LZW, deflate 8 and 32946 in stored, fixed and dynamic blocks, PackBits, and predictor 2
## on the 8-bit kinds), in strips and in tiles, in both byte orders and both containers,
## read back exactly through pieces that cut across the block edges and past the picture's
## edge; no-data values; sparse and damaged blocks; the requests that are refused; each
## block read once; and the rows needed of a large uncompressed strip and no more.
##
## Seen to fail: with the tile crop removed (an edge tile's padding shown) the matrix
## failed; with the predictor not undone the 8-bit LZW and deflate kinds failed; with
## WhiteIsZero not inverted the grey kinds failed; with `isTrailing` refused the padded
## deflate block was transparent; with a damaged block not cleared a short stream showed
## stale colours; with the band size ignored the large strip read all its rows.

import std/[strutils, sequtils]
import viewSEG/core/[tiffpixels, tiffread]
import utils/tiffwrite

type
  Kind = object
    name: string
    photo, bits, spp: int
    extras: seq[int]

  Counter = ref object
    reads: seq[(int64, int)]

const
  W = 37
  H = 45

proc counted(src: TiffSource; c: Counter): TiffSource =
  let inner = src.read
  TiffSource(size: src.size, read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      c.reads.add (off, n)
    inner(off, n))

func colours(k: Kind): int = (if k.photo == 2: 3 else: 1)

func alphaKind(k: Kind): int =
  ## 0 none, 1 associated, 2 unassociated.
  if k.extras.len > 0 and k.photo != 3: k.extras[0] else: 0

func sample(k: Kind; x, y, i: int): int =
  ## Sample `i` of pixel (x, y). RGB pixels on every fifth diagonal are grey (all colour
  ## samples equal) so a no-data value can match.
  let m = 1 shl k.bits
  if k.photo == 2 and i < 3 and (x + y) mod 5 == 0:
    ((x + y) div 5 * 7 + x) mod 16
  else:
    (x * (5 + 8 * i) + y * (3 + 4 * i) + 29 * i + 3) mod m

func cmEntry(c, i: int): int = (i * 4099 + c * 17001 + 5) mod 65536

func expected(k: Kind; x, y: int; noData = -1): array[4, byte] =
  let maxv = (1 shl k.bits) - 1
  let unit = 255 div maxv
  var c: array[3, int]
  let cs = k.colours
  if k.photo == 2:
    for i in 0 .. 2: c[i] = sample(k, x, y, i)
  elif k.photo == 3:
    let v = sample(k, x, y, 0)
    for i in 0 .. 2: c[i] = cmEntry(i, v) shr 8
  else:
    let v = sample(k, x, y, 0)
    let g = if k.photo == 0: 255 - v * unit else: v * unit
    for i in 0 .. 2: c[i] = g
  if noData >= 0 and noData < 1 shl k.bits:
    var all = true
    for i in 0 ..< cs:
      if sample(k, x, y, i) != noData: all = false
    if all: return [0'u8, 0, 0, 0]
  var a = 255
  case k.alphaKind
  of 1, 2:
    a = sample(k, x, y, cs) * unit
    for i in 0 .. 2:
      c[i] = if k.alphaKind == 1: min(c[i], a) else: (2 * c[i] * a + 255) div 510
  else: discard
  [byte(c[0]), byte(c[1]), byte(c[2]), byte(a)]

proc packBlock(k: Kind; x0, y0, bw, rows: int): seq[byte] =
  ## The decoded bytes of a block whose top left pixel is (x0, y0): the pixels past the
  ## picture hold samples too, which the reader must not show.
  let rowBytes = (bw * k.spp * k.bits + 7) div 8
  result = newSeq[byte](rowBytes * rows)
  for r in 0 ..< rows:
    for i in 0 ..< bw:
      for s in 0 ..< k.spp:
        let v = sample(k, x0 + i, y0 + r, s)
        let pos = (i * k.spp + s) * k.bits
        result[r * rowBytes + pos div 8] = result[r * rowBytes + pos div 8] or
          byte(v shl (8 - k.bits - pos mod 8))

proc makePicture(k: Kind; w, h, comp, pred: int; tiled: bool; rps = 5; tile = 16): PictureSpec =
  result = if tiled: tiledPicture(w, h, tile, k.bits, k.spp, k.photo)
    else: picture(w, h, k.bits, k.spp, k.photo)
  result.rowsPerStrip = rps
  result.compression = comp
  result.encode = true
  result.predictor = pred
  result.deflateKind = 3
  result.extraSamples = k.extras
  if k.photo == 3:
    for c in 0 .. 2:
      for i in 0 ..< (1 shl k.bits): result.colorMap.add cmEntry(c, i)
  if tiled:
    for by in 0 ..< (h + tile - 1) div tile:
      for bx in 0 ..< (w + tile - 1) div tile:
        result.content.add packBlock(k, bx * tile, by * tile, tile, tile)
  else:
    for by in 0 ..< (h + rps - 1) div rps:
      result.content.add packBlock(k, 0, by * rps, w, min(rps, h - by * rps))

proc kinds(): seq[Kind] =
  for b in [1, 2, 4, 8]:
    result.add Kind(name: "grey WhiteIsZero " & $b, photo: 0, bits: b, spp: 1)
    result.add Kind(name: "grey BlackIsZero " & $b, photo: 1, bits: b, spp: 1)
    result.add Kind(name: "palette " & $b, photo: 3, bits: b, spp: 1)
  result.add Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
  result.add Kind(name: "rgba associated", photo: 2, bits: 8, spp: 4, extras: @[1])
  result.add Kind(name: "rgba unassociated", photo: 2, bits: 8, spp: 4, extras: @[2])
  result.add Kind(name: "rgb unnamed extra", photo: 2, bits: 8, spp: 4, extras: @[0])
  result.add Kind(name: "rgb two extras", photo: 2, bits: 8, spp: 5, extras: @[2, 0])
  result.add Kind(name: "grey8 associated", photo: 1, bits: 8, spp: 2, extras: @[1])
  result.add Kind(name: "grey8 unassociated", photo: 0, bits: 8, spp: 2, extras: @[2])
  result.add Kind(name: "grey4 associated", photo: 1, bits: 4, spp: 2, extras: @[1])
  result.add Kind(name: "grey2 unassociated", photo: 1, bits: 2, spp: 2, extras: @[2])
  result.add Kind(name: "grey1 unassociated", photo: 0, bits: 1, spp: 2, extras: @[2])

proc openMade(m: TiffMade; c: Counter = nil; name = "f.tif"): TiffFile =
  var why: TiffRefusal
  let src = if c == nil: memorySource(m.data) else: counted(memorySource(m.data), c)
  doAssert openTiff(src, name, result, why), "refused: " & why.text

proc mk(big, be: bool; pics: varargs[PictureSpec]): TiffMade =
  build(TiffSpec(bigTiff: big, bigEndian: be, pictures: @pics))

proc piece(tf: var TiffFile; level, x0, y0, w, h: int; bufs: var PieceBuffers;
    buf: var seq[byte]): PieceResult =
  buf = newSeq[byte](w * h * 4 + 3)
  for i in 0 ..< buf.len: buf[i] = 0xEE
  result = readPiece(tf, level, x0, y0, w, h, buf, bufs)
  doAssert result.ok, result.note

proc differs(buf: seq[byte]; w, h, x0, y0: int; want: proc (x, y: int): array[4, byte]
    {.closure.}): string =
  ## "" when every pixel of the piece is `want`, else the first difference.
  for y in 0 ..< h:
    for x in 0 ..< w:
      let e = want(x0 + x, y0 + y)
      for c in 0 .. 3:
        if buf[4 * (y * w + x) + c] != e[c]:
          return "pixel (" & $(x0 + x) & ", " & $(y0 + y) & ") channel " & $c & " is " &
            $buf[4 * (y * w + x) + c] & ", wanted " & $e[c]
  doAssert buf[w * h * 4] == 0xEE and buf[w * h * 4 + 2] == 0xEE, "wrote past the piece"

proc sweep(tf: var TiffFile; level, picW, picH: int; want: proc (x, y: int): array[4, byte]
    {.closure.}; pw = 20; ph = 13): string =
  ## Pieces of `pw` x `ph` from (-5, -3) on, covering the picture and its surround.
  var bufs: PieceBuffers
  var buf: seq[byte]
  var y0 = -3
  while y0 < picH + 2 and result.len == 0:
    var x0 = -5
    while x0 < picW + 2 and result.len == 0:
      let r = piece(tf, level, x0, y0, pw, ph, bufs, buf)
      if r.damaged != 0 or r.note.len != 0:
        result = "piece " & $x0 & "," & $y0 & ": " & r.note
      else:
        result = differs(buf, pw, ph, x0, y0, want)
        if result.len > 0: result = "piece " & $x0 & "," & $y0 & ": " & result
      x0 += pw
    y0 += ph

func wantFor(k: Kind; w, h: int; nd = -1): proc (x, y: int): array[4, byte] {.closure.} =
  result = proc (x, y: int): array[4, byte] =
    if x < 0 or y < 0 or x >= w or y >= h: [0'u8, 0, 0, 0] else: expected(k, x, y, nd)

proc noDataTag(text: string): TagSpec = textTag(42113, text)

proc damaged(k: Kind; comp: int; tiled: bool; damage: proc (p: var PictureSpec;
    good: seq[byte])): string =
  ## Block 4 is damaged as `damage` says; every piece of the picture is read. Returns ""
  ## when the damaged block is transparent, counted once in each piece that holds it, and
  ## every other pixel right.
  var p = makePicture(k, W, H, comp, 1, tiled)
  let good = block:
    var q = p
    q.overrides = @[]
    # What the writer stores for block 4 undamaged: build once and read it back.
    let m = mk(false, false, q)
    m.data[m.blockAt[0][4] ..< m.blockAt[0][4] + m.blockLen[0][4]]
  damage(p, good)
  var tf = openMade(mk(false, false, p))
  let w0 = wantFor(k, W, H)
  let want = proc (x, y: int): array[4, byte] =
    let (bx, by) = if tiled: (x div 16, y div 16) else: (0, y div 5)
    let idx = if tiled: by * 3 + bx else: by
    if x >= 0 and y >= 0 and x < W and y < H and idx == 4: [0'u8, 0, 0, 0] else: w0(x, y)
  var bufs: PieceBuffers
  var buf: seq[byte]
  var hits = 0
  var y0 = -3
  while y0 < H + 2:
    var x0 = -5
    while x0 < W + 2:
      let r = piece(tf, 0, x0, y0, 20, 13, bufs, buf)
      let bad = differs(buf, 20, 13, x0, y0, want)
      if bad.len > 0: return "piece " & $x0 & "," & $y0 & ": " & bad
      # Does the piece touch block 4?
      var touches = false
      for y in max(y0, 0) ..< min(y0 + 13, H):
        for x in max(x0, 0) ..< min(x0 + 20, W):
          if (if tiled: (y div 16) * 3 + x div 16 else: y div 5) == 4: touches = true
      if touches:
        inc hits
        if r.damaged != 1 or not r.note.startsWith("block 4: "):
          return "piece " & $x0 & "," & $y0 & " says " & $r.damaged & " '" & r.note & "'"
      elif r.damaged != 0 or r.note.len != 0:
        return "piece " & $x0 & "," & $y0 & " is clean but says '" & r.note & "'"
      x0 += 20
    y0 += 13
  if hits == 0: return "no piece touched the damaged block"

proc main*() =
  block every_kind_compression_layout_order:
    var count = 0
    var combo = 0
    for k in kinds():
      for (comp, pred) in [(1, 1), (5, 1), (8, 1), (32946, 1), (32773, 1), (5, 2), (8, 2),
          (32946, 2), (32773, 2)]:
        if pred == 2 and k.bits != 8: continue
        for tiled in [false, true]:
          for be in [false, true]:
            inc combo
            let big = (combo mod 4) >= 2
            let p = makePicture(k, W, H, comp, pred, tiled)
            var tf = openMade(mk(big, be, p))
            let bad = sweep(tf, 0, W, H, wantFor(k, W, H))
            doAssert bad.len == 0, k.name & " comp " & $comp & " predictor " & $pred &
              " tiled " & $tiled & " be " & $be & ": " & bad
            inc count
    doAssert count > 300

  block whole_picture_in_one_piece_and_one_pixel_pieces:
    let k = Kind(name: "rgba", photo: 2, bits: 8, spp: 4, extras: @[2])
    for tiled in [false, true]:
      var tf = openMade(mk(false, false, makePicture(k, W, H, 8, 2, tiled)))
      let bad = sweep(tf, 0, W, H, wantFor(k, W, H), 64, 64)
      doAssert bad.len == 0, bad
      let bad1 = sweep(tf, 0, W, H, wantFor(k, W, H), 1, 1)
      doAssert bad1.len == 0, bad1

  block outside_the_picture_is_transparent:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var tf = openMade(mk(false, false, makePicture(k, W, H, 1, 1, true)))
    var bufs: PieceBuffers
    var buf: seq[byte]
    for (x0, y0) in [(-100, -100), (W, 0), (0, H), (-20, 0), (0, -13), (high(int) - 3, 5),
        (low(int) + 3, 5), (5, high(int) - 3), (5, low(int) + 3)]:
      let r = piece(tf, 0, x0, y0, 20, 13, bufs, buf)
      doAssert r.damaged == 0 and r.note.len == 0
      var nonZero = 0
      for i in 0 ..< 20 * 13 * 4:
        if buf[i] != 0: inc nonZero
      let inside = x0 < W and y0 < H and x0 > -20 and y0 > -13
      doAssert (nonZero > 0) == inside, "piece " & $x0 & "," & $y0

  block refused_requests_leave_the_buffer_alone:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var tf = openMade(mk(false, false, makePicture(k, W, H, 1, 1, false)))
    var bufs: PieceBuffers
    var buf = newSeq[byte](20 * 13 * 4)
    for i in 0 ..< buf.len: buf[i] = 7
    for (level, w, h) in [(1, 20, 13), (-1, 20, 13), (0, 513, 4), (0, 4, 513), (0, 0, 4),
        (0, 4, 0), (0, 20, 14)]:
      let r = readPiece(tf, level, 0, 0, w, h, buf, bufs)
      doAssert not r.ok and r.note.len > 0
      for b in buf: doAssert b == 7
    doAssert readPiece(tf, 0, 0, 0, 20, 13, buf, bufs).ok
    var big = newSeq[byte](512 * 512 * 4)
    doAssert readPiece(tf, 0, 0, 0, 512, 512, big, bufs).ok

  block overview_levels:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    let full = makePicture(k, W, H, 8, 1, true)
    let small = makePicture(k, 19, 23, 5, 1, false)
    var tf = openMade(mk(true, true, full, small))
    doAssert tf.images.len == 2
    doAssert sweep(tf, 0, W, H, wantFor(k, W, H)).len == 0
    doAssert sweep(tf, 1, 19, 23, wantFor(k, 19, 23)).len == 0

  block no_data:
    for (text, nd) in [("7", 7), (" 7\n", 7), ("7.0", 7), ("0", 0), ("255", 255), ("nan", -1),
        ("-1", -1), ("256", -1), ("1.5", -1), ("seven", -1), ("", -1), ("1e1", 10), ("1", 1),
        ("2", 2), ("3", 3), ("9", 9), ("15", 15), ("16", 16)]:
      for k in [Kind(name: "grey", photo: 1, bits: 8, spp: 1),
          Kind(name: "grey wiz", photo: 0, bits: 8, spp: 1),
          Kind(name: "palette", photo: 3, bits: 8, spp: 1),
          Kind(name: "rgb", photo: 2, bits: 8, spp: 3),
          Kind(name: "rgba", photo: 2, bits: 8, spp: 4, extras: @[2]),
          Kind(name: "grey4", photo: 1, bits: 4, spp: 1),
          Kind(name: "grey4 wiz", photo: 0, bits: 4, spp: 1),
          Kind(name: "grey2", photo: 1, bits: 2, spp: 1),
          Kind(name: "grey1 wiz", photo: 0, bits: 1, spp: 1),
          Kind(name: "palette4", photo: 3, bits: 4, spp: 1),
          Kind(name: "palette2", photo: 3, bits: 2, spp: 1),
          Kind(name: "palette1", photo: 3, bits: 1, spp: 1),
          Kind(name: "grey2 alpha", photo: 1, bits: 2, spp: 2, extras: @[2])]:
        var p = makePicture(k, W, H, 8, 1, true)
        p.extra.add noDataTag(text)
        var tf = openMade(mk(false, false, p))
        let bad = sweep(tf, 0, W, H, wantFor(k, W, H, nd))
        doAssert bad.len == 0, k.name & " no-data '" & text & "': " & bad
    # The value does occur (the test would pass for nothing otherwise).
    let k = Kind(name: "grey", photo: 1, bits: 8, spp: 1)
    var seen = 0
    for y in 0 ..< H:
      for x in 0 ..< W:
        if sample(k, x, y, 0) == 7: inc seen
    doAssert seen > 2
    let kr = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    var seenRgb = 0
    for y in 0 ..< H:
      for x in 0 ..< W:
        if expected(kr, x, y, 7) == [0'u8, 0, 0, 0]: inc seenRgb
    doAssert seenRgb > 2

  block alpha_kinds_exhaustive:
    # Grey 8 bits with every colour (x) and every alpha (y): 65 536 pixels, each checked
    # against the rounded product.
    let side = 256
    var p = picture(side, side, 8, 2, 1)
    p.extraSamples = @[2]
    p.rowsPerStrip = 64
    p.compression = 8
    p.encode = true
    for by in 0 ..< 4:
      var c: seq[byte]
      for y in by * 64 ..< by * 64 + 64:
        for x in 0 ..< side:
          c.add byte(x)
          c.add byte(y)
      p.content.add c
    for kind in [2, 1]:
      p.extraSamples = @[kind]
      var tf = openMade(mk(false, false, p))
      var bufs: PieceBuffers
      var buf = newSeq[byte](side * side * 4)
      doAssert readPiece(tf, 0, 0, 0, side, side, buf, bufs).ok
      for y in 0 ..< side:
        for x in 0 ..< side:
          let o = 4 * (y * side + x)
          let c = if kind == 1: min(x, y) else: (2 * x * y + 255) div 510
          doAssert int(buf[o]) == c and buf[o + 1] == buf[o] and buf[o + 2] == buf[o] and
            int(buf[o + 3]) == y, "kind " & $kind & " colour " & $x & " alpha " & $y

  block sparse_blocks_are_transparent:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for tiledLoop in [false, true]:
      let tiled = tiledLoop
      for comp in [1, 8]:
        var p = makePicture(k, W, H, comp, 1, tiled)
        p.sparse = @[1, 4]
        let w0 = wantFor(k, W, H)
        let sparseOf = proc (x, y: int): array[4, byte] =
          let (bx, by) = if tiled: (x div 16, y div 16) else: (0, y div 5)
          let idx = if tiled: by * 3 + bx else: by
          if x >= 0 and y >= 0 and x < W and y < H and idx in [1, 4]: [0'u8, 0, 0, 0]
          else: w0(x, y)
        var tf = openMade(mk(false, true, p))
        let bad = sweep(tf, 0, W, H, sparseOf)
        doAssert bad.len == 0, "tiled " & $tiled & " comp " & $comp & ": " & bad

  block damaged_blocks_are_transparent_with_one_note:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for tiled in [false, true]:
      for comp in [1, 5, 8, 32946, 32773]:
        # Bytes no codec takes: no zlib header, no clear code, runs that end short.
        let compC = comp
        let junk = newSeq[byte](300).mapIt(0xFF'u8)
        if comp != 1:
          let bad = damaged(k, comp, tiled, proc (p: var PictureSpec; good: seq[byte]) =
            p.overrides = @[(4, junk)])
          doAssert bad.len == 0, "junk comp " & $comp & " tiled " & $tiled & ": " & bad
        # A stream cut short (an uncompressed block is only as short as the rows it is
        # asked for: see the next block).
        let cut = damaged(k, comp, tiled, proc (p: var PictureSpec; good: seq[byte]) =
          p.overrides = @[(4, good[0 ..< (if compC == 1: 0 else: good.len div 2)])])
        doAssert cut.len == 0, "short comp " & $comp & " tiled " & $tiled & ": " & cut
        # An empty block (offset set, count 0).
        let empty = damaged(k, comp, tiled, proc (p: var PictureSpec; good: seq[byte]) =
          p.overrides = @[(4, newSeq[byte](0))])
        doAssert empty.len == 0, "empty comp " & $comp & " tiled " & $tiled & ": " & empty
    # Deflate that decodes to more bytes than the block holds.
    for tiledLoop in [false, true]:
      let tiled = tiledLoop
      let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
      let bad = damaged(k, 8, tiled, proc (p: var PictureSpec; good: seq[byte]) =
        let size = if tiled: 16 * 16 else: 5 * W
        var longer = p.content[4]
        longer.add newSeq[byte](size div 2)
        var q = p
        q.content = @[]
        q.content.setLen(5)
        q.content[4] = longer
        q.rowsPerStrip = p.rowsPerStrip
        # Writer-side only: store the longer stream through the override of a copy.
        let m = mk(false, false, q)
        p.overrides = @[(4, m.data[m.blockAt[0][4] ..< m.blockAt[0][4] + m.blockLen[0][4]])])
      doAssert bad.len == 0, "long deflate tiled " & $tiled & ": " & bad

  block short_uncompressed_block_is_damaged_whatever_rows_are_asked:
    # A 16 x 16 tile of grey bytes stored one row short: every piece that touches it is
    # transparent there, with one note, the first rows as much as the last.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var p = makePicture(k, 16, 16, 1, 1, true)
    p.overrides = @[(0, p.content[0][0 ..< 15 * 16])]
    var tf = openMade(mk(false, false, p))
    var bufs: PieceBuffers
    var buf: seq[byte]
    for (y0, h) in [(0, 1), (0, 15), (15, 1), (10, 6), (0, 16)]:
      let r = piece(tf, 0, 0, y0, 16, h, bufs, buf)
      doAssert r.damaged == 1 and r.note.startsWith("block 0: "), r.note
      doAssert differs(buf, 16, h, 0, y0, proc (x, y: int): array[4, byte] =
        [0'u8, 0, 0, 0]).len == 0

  block old_lzw_and_wrong_codes:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var p = makePicture(k, W, H, 5, 1, true)
    # The old form starts with the bytes 00 01.
    p.overrides = @[(0, @[0'u8, 1, 2, 3, 4, 5, 6, 7])]
    var tf = openMade(mk(false, false, p))
    var bufs: PieceBuffers
    var buf: seq[byte]
    let r = piece(tf, 0, 0, 0, 16, 16, bufs, buf)
    doAssert r.damaged == 1 and "old form of LZW" in r.note, r.note
    for i in 0 ..< 16 * 16 * 4: doAssert buf[i] == 0

  block padded_blocks_are_accepted:
    # LZW and PackBits data longer than the block, and deflate with trailing bytes after the
    # checksum, still give the block.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    for comp in [5, 32773, 8]:
      var p = makePicture(k, W, H, comp, 1, true)
      var longer = p.content[0]
      if comp == 8:
        let m0 = mk(false, false, p)
        longer = m0.data[m0.blockAt[0][0] ..< m0.blockAt[0][0] + m0.blockLen[0][0]]
        longer.add [1'u8, 2, 3, 4]
      else:
        longer.add newSeq[byte](40)
        var q = p
        q.content[0] = longer
        let m0 = mk(false, false, q)
        longer = m0.data[m0.blockAt[0][0] ..< m0.blockAt[0][0] + m0.blockLen[0][0]]
      p.overrides = @[(0, longer)]
      var tf = openMade(mk(false, false, p))
      let bad = sweep(tf, 0, W, H, wantFor(k, W, H))
      doAssert bad.len == 0, "padded block, comp " & $comp & ": " & bad

  block each_block_is_read_once:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for comp in [1, 8]:
      for tiled in [false, true]:
        let m = mk(false, false, makePicture(k, W, H, comp, 1, tiled))
        let c = Counter()
        var tf = openMade(m, c)
        c.reads.setLen(0)
        var bufs: PieceBuffers
        var buf: seq[byte]
        # A piece over the whole picture touches every block.
        discard piece(tf, 0, 0, 0, W, H, bufs, buf)
        var perBlock = newSeq[int](m.blockAt[0].len)
        for (off, n) in c.reads:
          for i, at in m.blockAt[0]:
            if off >= int64(at) and off < int64(at + m.blockLen[0][i]):
              inc perBlock[i]
              doAssert off + n <= int64(at + m.blockLen[0][i]), "read past its block"
        for i, n in perBlock: doAssert n == 1, "block " & $i & " read " & $n & " times"

  block large_uncompressed_strip_reads_only_the_rows_needed:
    # One strip of 64 x 2000 grey bytes: a piece of 20 x 10 pixels reads, from each of 10
    # rows, the 20 bytes of its own.
    var p = picture(64, 2000, 8, 1, 1)
    p.rowsPerStrip = 2000
    let m = mk(true, false, p)
    let c = Counter()
    var tf = openMade(m, c)
    c.reads.setLen(0)
    var bufs: PieceBuffers
    var buf: seq[byte]
    doAssert piece(tf, 0, 10, 1000, 20, 10, bufs, buf).damaged == 0
    var dataBytes = 0
    var dataReads = 0
    let at = m.blockAt[0][0]
    for (off, n) in c.reads:
      if off >= int64(at) and off < int64(at + m.blockLen[0][0]):
        dataBytes += n
        inc dataReads
        doAssert off == int64(at + (999 + dataReads) * 64 + 10), "read from " & $off
    doAssert dataReads == 10 and dataBytes == 10 * 20, $dataReads & " reads of " & $dataBytes
    let w = proc (x, y: int): array[4, byte] =
      let v = byte((y * 64 + x) mod 251)
      [v, v, v, 255'u8]
    doAssert differs(buf, 20, 10, 10, 1000, w).len == 0
    # The last rows, and the first.
    doAssert piece(tf, 0, 0, 1990, 64, 30, bufs, buf).damaged == 0
    doAssert differs(buf, 64, 30, 0, 1990, proc (x, y: int): array[4, byte] =
      if y >= 2000: [0'u8, 0, 0, 0] else: w(x, y)).len == 0
    doAssert piece(tf, 0, 0, 0, 64, 1, bufs, buf).damaged == 0

  block wide_strip_reads_only_the_columns_of_the_piece:
    # Rows 70 000 pixels wide: a piece 512 wide reads from each row the 1536 bytes of its
    # own pixels, none above the band size, and comes out right.
    let wide = 70_000
    var p = picture(wide, 40, 8, 3, 2)
    p.rowsPerStrip = 40
    let m = mk(true, true, p)
    let c = Counter()
    var tf = openMade(m, c)
    c.reads.setLen(0)
    var bufs: PieceBuffers
    var buf = newSeq[byte](512 * 40 * 4)
    doAssert readPiece(tf, 0, 30_000, 0, 512, 40, buf, bufs).ok
    var total = 0
    let at = m.blockAt[0][0]
    for (off, n) in c.reads:
      if off >= int64(at) and off < int64(at + m.blockLen[0][0]):
        total += n
        doAssert n <= BandBytes
    doAssert total == 40 * 512 * 3, $total
    let rowBytes = wide * 3
    for (x, y) in [(0, 0), (511, 39), (100, 20)]:
      let j = y * rowBytes + (30_000 + x) * 3
      for ch in 0 .. 2:
        doAssert buf[4 * (y * 512 + x) + ch] == blockByte(0, j + ch)
      doAssert buf[4 * (y * 512 + x) + 3] == 255

  block band_that_fails_after_a_good_band_clears_the_block:
    # The strip of 40 rows is read in two bands; the source fails on the second read of
    # the block's data. The first band was converted; the whole block's part of the piece
    # must still end transparent.
    let wide = 70_000
    var p = picture(wide, 40, 8, 3, 2)
    p.rowsPerStrip = 40
    let m = mk(true, false, p)
    let at = int64(m.blockAt[0][0])
    var dataReads = 0
    let inner = memorySource(m.data)
    let flaky = TiffSource(size: inner.size,
      read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
      if off >= at and off < at + int64(m.blockLen[0][0]):
        {.cast(gcsafe).}:
          inc dataReads
          if dataReads == 2: return @[]
      inner.read(off, n))
    var tf: TiffFile
    var why: TiffRefusal
    doAssert openTiff(flaky, "f.tif", tf, why)
    var bufs: PieceBuffers
    var buf = newSeq[byte](512 * 40 * 4)
    for i in 0 ..< buf.len: buf[i] = 9
    let r = readPiece(tf, 0, 30_000, 0, 512, 40, buf, bufs)
    doAssert dataReads == 2
    doAssert r.ok and r.damaged == 1
    for b in buf: doAssert b == 0

  block predictor_is_undone_for_lzw_and_deflate_only:
    # PackBits and uncompressed blocks with tag 317 = 2: the stored bytes are the pixels.
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for comp in [1, 32773]:
      var tf = openMade(mk(false, false, makePicture(k, W, H, comp, 2, false)))
      doAssert sweep(tf, 0, W, H, wantFor(k, W, H)).len == 0

  block blocks_are_decoded_once_across_pieces:
    # 8192 x 512 grey in strips of 16 rows, 16 pieces of 512 x 512: each strip is read
    # once, not once a piece.
    var p = picture(8192, 512, 8, 1, 1)
    p.rowsPerStrip = 16
    p.compression = 8
    p.encode = true
    let m = mk(false, false, p)
    let c = Counter()
    var tf = openMade(m, c)
    c.reads.setLen(0)
    var bufs: PieceBuffers
    var buf = newSeq[byte](512 * 512 * 4)
    for i in 0 ..< 16:
      doAssert readPiece(tf, 0, i * 512, 0, 512, 512, buf, bufs).damaged == 0
      for (x, y) in [(0, 0), (511, 511), (100, 37)]:
        let v = byte(((y div 16) * 7 + (y mod 16) * 8192 + i * 512 + x) mod 251)
        doAssert buf[4 * (y * 512 + x)] == v
    var perBlock = newSeq[int](m.blockAt[0].len)
    for (off, n) in c.reads:
      for i, at in m.blockAt[0]:
        if off >= int64(at) and off < int64(at + m.blockLen[0][i]): inc perBlock[i]
    for i, n in perBlock: doAssert n == 1, "strip " & $i & " read " & $n & " times"
    # With the cache off every piece reads every strip again.
    bufs.setCacheBudget(0)
    c.reads.setLen(0)
    for i in 0 ..< 4:
      doAssert readPiece(tf, 0, i * 512, 0, 512, 512, buf, bufs).damaged == 0
    doAssert c.reads.len >= 4 * 32

  block a_big_tile_cut_into_pieces_is_decoded_once:
    var p = tiledPicture(2048, 2048, 2048, 8, 1, 1)
    p.compression = 8
    p.encode = true
    let m = mk(true, false, p)
    let c = Counter()
    var tf = openMade(m, c)
    c.reads.setLen(0)
    var bufs: PieceBuffers
    var buf = newSeq[byte](512 * 512 * 4)
    for i in 0 ..< 16:
      doAssert readPiece(tf, 0, (i mod 4) * 512, (i div 4) * 512, 512, 512, buf,
        bufs).damaged == 0
    var dataReads = 0
    for (off, n) in c.reads:
      if off >= int64(m.blockAt[0][0]) and off < int64(m.blockAt[0][0] + m.blockLen[0][0]):
        inc dataReads
    doAssert dataReads == 1, $dataReads

  block the_budget_evicts_least_recently_used:
    # Four 32 x 32 tiles (1024 bytes decoded each), a budget of two with their overhead.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    let m = mk(false, false, makePicture(k, 128, 32, 8, 1, true, tile = 32))
    let c = Counter()
    var tf = openMade(m, c)
    var bufs: PieceBuffers
    bufs.setCacheBudget(2 * (1024 + EntryOverhead))
    var buf: seq[byte]
    proc readsOf(t: int): int =
      for (off, n) in c.reads:
        if off >= int64(m.blockAt[0][t]) and off < int64(m.blockAt[0][t] + m.blockLen[0][t]):
          inc result
    let want = wantFor(k, 128, 32)
    proc touch(t: int) =
      let r = piece(tf, 0, 32 * t, 0, 32, 32, bufs, buf)
      doAssert r.damaged == 0 and differs(buf, 32, 32, 32 * t, 0, want).len == 0
    for t in [0, 1, 2]: touch t
    touch 2
    doAssert readsOf(2) == 1
    touch 1
    doAssert readsOf(1) == 1, "tile 1 should still be held"
    touch 0
    doAssert readsOf(0) == 2, "tile 0 should have been dropped"
    # A block larger than the budget (overhead counted) is not kept in the cache, but the
    # last one is held: asked for twice running it is decoded once, after another block once
    # more.
    bufs.setCacheBudget(1024 + EntryOverhead - 1)
    touch 3
    touch 3
    doAssert readsOf(3) == 1
    touch 2
    touch 3
    doAssert readsOf(3) == 2
    bufs.setCacheBudget(0)
    for t in [0, 1, 0]: touch t

  block a_block_over_the_budget_is_decoded_once_for_all_its_pieces_and_rows:
    # Tiles of 64 x 64 (4096 bytes decoded) with a budget of 1000: nothing is kept, the
    # last block decoded is held. 64 pieces of 8 x 8 of one tile cost one read of it, in
    # every codec, each equal to a fresh reader's; rows of the same tile between the pieces
    # reuse it too; another tile in between costs one more read of the first.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    for comp in [5, 8, 32773]:
      let m = mk(false, false, makePicture(k, 128, 128, comp, 1, true, tile = 64))
      let c = Counter()
      var tf = openMade(m, c)
      var bufs: PieceBuffers
      bufs.setCacheBudget(1000)
      proc readsOf(t: int): int =
        for (off, n) in c.reads:
          if off >= int64(m.blockAt[0][t]) and off < int64(m.blockAt[0][t] + m.blockLen[0][t]):
            inc result
      var fresh = openMade(m)
      var buf = newSeq[byte](8 * 8 * 4)
      var want = newSeq[byte](8 * 8 * 4)
      var rows = newSeq[byte](64 * 4)
      for i in 0 ..< 64:
        let (x, y) = ((i mod 8) * 8, (i div 8) * 8)
        doAssert readPiece(tf, 0, x, y, 8, 8, buf, bufs).damaged == 0
        var other: PieceBuffers
        doAssert readPiece(fresh, 0, x, y, 8, 8, want, other).damaged == 0
        doAssert buf == want, "comp " & $comp & " piece " & $i
        if i mod 16 == 5:
          doAssert readRows(tf, 0, 0, i div 8, i div 8 + 1, rows, bufs).damaged == 0
      doAssert readsOf(0) == 1, "comp " & $comp & ": " & $readsOf(0)
      doAssert readRows(tf, 0, 1, 0, 1, rows, bufs).damaged == 0
      doAssert readsOf(1) == 1
      doAssert readPiece(tf, 0, 0, 0, 8, 8, buf, bufs).damaged == 0
      doAssert readsOf(0) == 2
      # a changed file empties the held block
      reset bufs
      doAssert readPiece(tf, 0, 0, 0, 8, 8, buf, bufs).damaged == 0
      doAssert readsOf(0) == 3

  block small_blocks_are_not_kept:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    let m = mk(false, false, makePicture(k, 16, 16, 8, 1, true))
    let c = Counter()
    var tf = openMade(m, c)
    var bufs: PieceBuffers
    var buf: seq[byte]
    c.reads.setLen(0)
    # (not in the cache; only the block decoded last is held, so asked for running it is
    # read once)
    for i in 0 ..< 3: discard piece(tf, 0, 0, 0, 16, 16, bufs, buf)
    var n = 0
    for (off, len) in c.reads:
      if off >= int64(m.blockAt[0][0]) and off < int64(m.blockAt[0][0] + m.blockLen[0][0]):
        inc n
    doAssert n == 1

  block a_damaged_block_pushes_nothing_out:
    # Two good 32 x 32 tiles fill a budget of two; a third that is damaged leaves both.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var p = makePicture(k, 96, 32, 8, 1, true, tile = 32)
    p.overrides = @[(2, newSeq[byte](20).mapIt(0xFF'u8))]
    let m = mk(false, false, p)
    let c = Counter()
    var tf = openMade(m, c)
    var bufs: PieceBuffers
    bufs.setCacheBudget(2 * (1024 + EntryOverhead))
    var buf: seq[byte]
    for t in [0, 1, 2]: discard piece(tf, 0, 32 * t, 0, 32, 32, bufs, buf)
    c.reads.setLen(0)
    for t in [0, 1]:
      doAssert piece(tf, 0, 32 * t, 0, 32, 32, bufs, buf).damaged == 0
    for (off, n) in c.reads:
      doAssert off < int64(m.blockAt[0][0]) or off >= int64(m.blockAt[0][0] + 100000) or
        off >= int64(m.blockAt[0][2]), "a kept block was read again"

  block heavy_eviction_matches_the_uncached_result_in_bounded_work:
    # 2048 x 2048 in 4096 tiles of 32, a budget of about 100 blocks, random 37 x 29 pieces
    # (each touches at most four tiles): the pixels equal those read with no cache, and the
    # work done per piece does not grow with the blocks kept.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var p = tiledPicture(2048, 2048, 32, 8, 1, 1)
    p.compression = 8
    p.encode = true
    let m = mk(true, false, p)
    var tf = openMade(m)
    var small, none: PieceBuffers
    small.setCacheBudget(100 * (1024 + EntryOverhead))
    none.setCacheBudget(0)
    var a, b: seq[byte]
    var s = 777'u32
    proc next(n: int): int =
      s = s * 1664525'u32 + 1013904223'u32
      int(s shr 8) mod n
    for round in 0 ..< 600:
      let (x0, y0) = (next(2048 + 20) - 10, next(2048 + 20) - 10)
      discard piece(tf, 0, x0, y0, 37, 29, small, a)
      discard piece(tf, 0, x0, y0, 37, 29, none, b)
      doAssert a == b, "piece " & $x0 & "," & $y0
    doAssert small.cacheWork <= 600 * 4 * 8, $small.cacheWork
    # The same pieces with a budget for all 4096 blocks cost no more per piece.
    var big: PieceBuffers
    big.setCacheBudget(5000 * (1024 + EntryOverhead))
    s = 777'u32
    for round in 0 ..< 600:
      let (x0, y0) = (next(2048 + 20) - 10, next(2048 + 20) - 10)
      discard piece(tf, 0, x0, y0, 37, 29, big, a)
    doAssert big.cacheWork <= 600 * 4 * 8, $big.cacheWork

  block reset_makes_buffers_serve_another_file:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    let k2 = Kind(name: "g2", photo: 0, bits: 8, spp: 1)
    var a = openMade(mk(false, false, makePicture(k, 64, 64, 8, 1, true, tile = 32)))
    var b = openMade(mk(false, false, makePicture(k2, 64, 64, 8, 1, true, tile = 32)))
    var bufs: PieceBuffers
    var buf: seq[byte]
    discard piece(a, 0, 0, 0, 32, 32, bufs, buf)
    bufs.reset()
    discard piece(b, 0, 0, 0, 32, 32, bufs, buf)
    doAssert differs(buf, 32, 32, 0, 0, wantFor(k2, 64, 64)).len == 0

  block a_second_file_through_the_same_buffers_shows_its_own_blocks:
    # Two files of one layout whose first blocks are the same size and lie in the same
    # place; only the name and the colour differ ("red" then "blue").
    let red = Kind(name: "red", photo: 2, bits: 8, spp: 3)
    var pr = makePicture(red, 64, 64, 8, 1, true, tile = 32)
    var pb = pr
    pr.content[0] = newSeq[byte](32 * 32 * 3).mapIt(0'u8)
    pb.content[0] = newSeq[byte](32 * 32 * 3).mapIt(0'u8)
    for i in 0 ..< 32 * 32:
      pr.content[0][3 * i] = 250
      pb.content[0][3 * i + 2] = 250
    var fr = openMade(mk(false, false, pr), name = "red.tif")
    var fb = openMade(mk(false, false, pb), name = "blue.tif")
    var bufs: PieceBuffers
    var buf: seq[byte]
    discard piece(fr, 0, 0, 0, 32, 32, bufs, buf)
    doAssert buf[0] == 250 and buf[2] == 0
    discard piece(fb, 0, 0, 0, 32, 32, bufs, buf)
    doAssert buf[0] == 0 and buf[2] == 250, "the first file's block was shown"
    # And back.
    discard piece(fr, 0, 0, 0, 32, 32, bufs, buf)
    doAssert buf[0] == 250 and buf[2] == 0

  block a_file_of_another_size_is_not_served_the_first_ones_blocks:
    # Same name, same layout, same first block and the same place for every block; only
    # the size of the file (a text tag after the data) and the later blocks differ.
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var pa = makePicture(k, 64, 64, 8, 1, true, tile = 32)
    pa.deflateKind = 2 # stored: blocks of equal size whatever they hold
    var pb = pa
    for i in 1 .. 3:
      pa.content[i] = newSeq[byte](1024).mapIt(10'u8)
      pb.content[i] = newSeq[byte](1024).mapIt(200'u8)
    pb.extra.add textTag(270, "a longer file")
    let ma = mk(false, false, pa)
    let mb = mk(false, false, pb)
    doAssert ma.blockAt == mb.blockAt and ma.data.len != mb.data.len
    var fa = openMade(ma)
    var fb = openMade(mb)
    doAssert fa.fileSize == int64(ma.data.len)
    var bufs: PieceBuffers
    var buf: seq[byte]
    discard piece(fa, 0, 32, 0, 32, 32, bufs, buf)
    doAssert buf[0] == 10
    discard piece(fb, 0, 32, 0, 32, 32, bufs, buf)
    doAssert buf[0] == 200, "the first file's block was shown"

  block repeated_pieces_of_cached_blocks_allocate_nothing:
    let k = Kind(name: "g", photo: 1, bits: 8, spp: 1)
    var tf = openMade(mk(false, false, makePicture(k, 64, 64, 8, 1, true, tile = 32)))
    var bufs: PieceBuffers
    var buf = newSeq[byte](48 * 48 * 4)
    doAssert readPiece(tf, 0, 8, 8, 48, 48, buf, bufs).damaged == 0
    let before = getAllocStats()
    for i in 0 ..< 50:
      doAssert readPiece(tf, 0, 8, 8, 48, 48, buf, bufs).damaged == 0
    let after = getAllocStats()
    doAssert repr(after - before) == repr(default(AllocStats)), repr(after - before)

  block rows_of_every_block_are_the_pieces_pixels:
    # Every kind, compression and layout: the rows of each block, asked for a few at a time
    # in blocks taken in file order, are the picture's own colours.
    var count = 0
    for k in kinds():
      for (comp, pred) in [(1, 1), (5, 1), (8, 1), (32946, 1), (32773, 1), (5, 2), (8, 2),
          (32946, 2), (32773, 2)]:
        if pred == 2 and k.bits != 8: continue
        for tiled in [false, true]:
          var tf = openMade(mk(comp mod 2 == 0, comp mod 3 == 0,
            makePicture(k, W, H, comp, pred, tiled)))
          let want = wantFor(k, W, H)
          let img = tf.images[0]
          var bufs: PieceBuffers
          for index in 0 ..< img.blockCount:
            let ox = (index mod img.blocksAcross) * img.blockWidth
            let oy = (index div img.blocksAcross) * img.blockHeight
            let cols = min(img.blockWidth, W - ox)
            let avail = min(blockRows(img, index), H - oy)
            var r = 0
            while r < avail:
              let n = min(1 + (r + index) mod 4, avail - r)
              var buf = newSeq[byte](n * cols * 4)
              let res = readRows(tf, 0, index, r, r + n, buf, bufs)
              doAssert res.ok and res.damaged == 0, k.name & ": " & res.note
              for y in 0 ..< n:
                for x in 0 ..< cols:
                  let e = want(ox + x, oy + r + y)
                  for c in 0 .. 3:
                    doAssert buf[4 * (y * cols + x) + c] == e[c], k.name & " comp " & $comp &
                      " tiled " & $tiled & " block " & $index & " pixel " & $(ox + x) & "," &
                      $(oy + r + y)
              r += n
          inc count
    doAssert count > 150

  block rows_of_a_block_sparse_damaged_and_refused_requests:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for comp in [1, 8]:
      for tiled in [false, true]:
        var p = makePicture(k, W, H, comp, 1, tiled)
        p.sparse = @[2]
        p.overrides = @[(4, @[1'u8, 2, 3])]
        var tf = openMade(mk(false, false, p))
        let img = tf.images[0]
        var bufs: PieceBuffers
        let cols = min(img.blockWidth, W)
        var buf = newSeq[byte](2 * cols * 4)
        for i in 0 ..< buf.len: buf[i] = 0xEE
        var res = readRows(tf, 0, 2, 0, 2, buf, bufs)
        doAssert res.ok and res.damaged == 0, "a sparse block is transparent, not damaged"
        for i in 0 ..< 2 * min(img.blockWidth, W - (2 mod img.blocksAcross) * img.blockWidth) * 4:
          doAssert buf[i] == 0
        for i in 0 ..< buf.len: buf[i] = 0xEE
        res = readRows(tf, 0, 4, 0, 2, buf, bufs)
        doAssert res.ok and res.damaged == 1 and res.note.startsWith("block 4: "), res.note
        for i in 0 ..< 2 * min(img.blockWidth, W - (4 mod img.blocksAcross) * img.blockWidth) * 4:
          doAssert buf[i] == 0
        # the damage is said again for the next rows of the same block, from what is held
        res = readRows(tf, 0, 4, 2, 4, buf, bufs)
        doAssert res.ok and res.damaged == 1
        # requests that are not requests leave the buffer alone
        for i in 0 ..< buf.len: buf[i] = 0xEE
        doAssert not readRows(tf, 1, 0, 0, 1, buf, bufs).ok
        doAssert not readRows(tf, 0, img.blockCount, 0, 1, buf, bufs).ok
        doAssert not readRows(tf, 0, 0, 1, 1, buf, bufs).ok
        doAssert not readRows(tf, 0, 0, 0, 99, buf, bufs).ok
        var small = newSeq[byte](4)
        doAssert not readRows(tf, 0, 0, 0, 2, small, bufs).ok
        for i in 0 ..< buf.len: doAssert buf[i] == 0xEE

  block rows_of_a_compressed_block_decode_it_once_and_uncompressed_rows_read_only_themselves:
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    for comp in [8, 1]:
      let m = mk(false, false, makePicture(k, W, H, comp, 1, false))
      let c = Counter()
      var tf = openMade(m, c)
      c.reads.setLen(0)
      var bufs: PieceBuffers
      let img = tf.images[0]
      var buf = newSeq[byte](W * 4)
      var bytes = 0
      for index in 0 ..< img.blockCount:
        for r in 0 ..< min(blockRows(img, index), H - index * img.blockHeight):
          doAssert readRows(tf, 0, index, r, r + 1, buf, bufs).damaged == 0
      for (off, n) in c.reads:
        if off >= int64(m.blockAt[0][0]) and off < int64(m.blockAt[0][^1] + m.blockLen[0][^1]):
          bytes += n
      var stored = 0
      for n in m.blockLen[0]: stored += n
      if comp == 8:
        for i, at in m.blockAt[0]:
          var hits = 0
          for (off, n) in c.reads:
            if off == int64(at): inc hits
          doAssert hits == 1, "block " & $i & " read " & $hits & " times"
        doAssert bytes == stored
      else:
        doAssert bytes == H * W * 3, $bytes

  block a_piece_read_between_two_row_reads_does_not_leave_its_block_for_the_rows:
    # `readRows` holds the block it decoded in the buffers' decode buffer; `readPiece` with
    # no cache decodes into the same buffer and must let that go
    let k = Kind(name: "rgb", photo: 2, bits: 8, spp: 3)
    var tf = openMade(mk(false, false, makePicture(k, W, H, 8, 1, false)))
    let img = tf.images[0]
    let cols = W
    var fresh: PieceBuffers
    var want = newSeq[byte](2 * cols * 4)
    doAssert readRows(tf, 0, 0, 1, 3, want, fresh).damaged == 0
    var bufs: PieceBuffers
    bufs.setCacheBudget(0)
    var first = newSeq[byte](2 * cols * 4)
    doAssert readRows(tf, 0, 0, 0, 2, first, bufs).damaged == 0
    var buf: seq[byte]
    # a piece in block 3 (rows 15 to 19 of the picture, strips of 5 rows)
    doAssert piece(tf, 0, 0, 16, 10, 2, bufs, buf).damaged == 0
    var again = newSeq[byte](2 * cols * 4)
    doAssert readRows(tf, 0, 0, 1, 3, again, bufs).damaged == 0
    doAssert again == want, "the rows came from another block's decode"
    doAssert img.blockHeight == 5

  block piece_buffers_are_reused_across_calls_and_levels:
    let k = Kind(name: "pal", photo: 3, bits: 4, spp: 1)
    var tf = openMade(mk(false, false, makePicture(k, W, H, 8, 1, true)))
    var bufs: PieceBuffers
    var buf: seq[byte]
    for round in 0 .. 3:
      discard piece(tf, 0, 3 * round, 2 * round, 30, 30, bufs, buf)
      doAssert differs(buf, 30, 30, 3 * round, 2 * round, wantFor(k, W, H)).len == 0
  echo "ttiffpixels: ok"

  block pieces_of_a_wide_uncompressed_block_read_each_stored_byte_once:
    # A picture 700 wide cut into pieces of 100 columns (not on a block edge): the pieces
    # together read from the strips (or tiles) about the bytes the picture stores (a byte shared
    # by two pieces at a cut is read twice), for a
    # kind whose pixels begin on a byte (8 bits and more, and 1, 2 and 4 bits).
    for (bits, spp, photo) in [(8, 3, 2), (8, 1, 1), (4, 1, 1), (2, 1, 1), (1, 1, 0)]:
      for tiled in [false, true]:
        var p = if tiled: tiledPicture(700, 40, 256, bits, spp, photo)
          else: picture(700, 40, bits, spp, photo)
        p.rowsPerStrip = 8
        let m = mk(false, false, p)
        let c = Counter()
        var tf = openMade(m, c)
        c.reads.setLen(0)
        var bufs: PieceBuffers
        var buf: seq[byte]
        var x = 0
        while x < 700:
          for y in countup(0, 39, 20):
            doAssert piece(tf, 0, x, y, min(100, 700 - x), 20, bufs, buf).damaged == 0
          x += 100
        var read = 0
        for (off, n) in c.reads:
          if off >= int64(m.blockAt[0][0]) and off < int64(m.blockAt[0][^1] + m.blockLen[0][^1]):
            read += n
        var stored = 0
        for n in m.blockLen[0]: stored += n
        doAssert read * 10 <= stored * 11, "bits " & $bits & " tiled " & $tiled & ": " & $read &
          " bytes read of " & $stored
        doAssert read >= 40 * ((700 * spp * bits + 7) div 8), "every pixel was read: " & $read

when isMainModule:
  main()
