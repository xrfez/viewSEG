## Colours from the blocks of a TIFF picture: one rectangle of a picture (at one level) of
## at most 512 x 512 pixels turned into RGBA8, ready for a texture.
##
## `readPiece` finds the blocks (strips or tiles) the rectangle touches, reads each one
## once through the `TiffFile`'s own source, decodes it (no compression, LZW, deflate,
## PackBits, with the horizontal predictor; JPEG) and converts the pixels it needs.
## Deflate blocks are decoded by nimDeflate. The result is premultiplied RGBA8, four bytes a
## pixel, rows from the top. Transparent pixels are four zero bytes.
##
## Colours: grey of 1, 2, 4 or 8 bits (either sense of zero), palette of 1, 2, 4 or 8 bits
## (the colour map's 16-bit values taken by their high byte), RGB of 8 bits. Extra samples
## are skipped but for one alpha sample. An alpha that is stored premultiplied
## (`akAssociated`) is kept (a colour above its alpha is cut to it); one that is not
## (`akUnassociated`) is multiplied in with rounding. Pixels equal to `GDAL_NODATA` (a whole
## number below 2^bits; in every colour sample for RGB) are transparent.
##
## Transparent too: the part of the rectangle outside the picture, a sparse block (no
## data stored), and a block that cannot be read or decoded (damaged, cut short, the wrong
## size). A damaged block is not an error: the rest of the piece is right, and the result
## names the first such block once. A rectangle that spans several blocks reads each once.
## An uncompressed block is damaged as a whole when fewer bytes are stored than its size
## (so a pixel never shows in one piece and not in another); a whole block is not read,
## only the rows needed, in bands of at most `BandBytes` when the piece holds the block's
## whole width, and otherwise (a pixel that begins on a byte) only the bytes of the piece's
## own pixels from each row, so a picture kept in one huge strip is read a piece at a time
## and the pieces side by side read each stored byte about once.
##
## JPEG (compression 7): a block is an abbreviated JPEG stream, decoded against the
## picture's `JPEGTables` (parsed once for each picture of a file and kept; a block that
## carries tables of its own uses them) by `nimJPEGio` straight to RGBA8, so the
## conversion below needs no second pass over the samples. Baseline, extended sequential
## and progressive streams decode.
##
## The colour rule, for a stream of three components: an Adobe segment decides (transform 0
## is RGB, taken as stored; any other transform is YCbCr, converted); without one, a JFIF
## segment means YCbCr, converted; a stream with neither follows the picture's photometric
## (2 RGB as stored, 6 YCbCr converted); component ids are never looked at. The reason: the
## markers of a stream say what its writer put in it, so every file whose markers tell the
## truth shows right, and every file that real writers make (their markers and photometric
## agree, or there are no markers) is read as the common TIFF library reads it. That
## library ignores markers and takes the photometric alone; where an Adobe or JFIF segment
## contradicts the photometric we follow the segment and differ from it, on purpose.
##
## The block's JPEG frame must be the block's size (a tile's sides; a strip's width by its
## rows). One exception: the last strip, which holds fewer rows than the others, may carry
## a frame as tall as a whole strip (`RowsPerStrip`, as some writers make it); its top rows
## are the block. Any other size, or a stream that is not the picture's kind of JPEG, makes
## the block damaged, whatever the frame claims; the decoder is given the block's own size
## as its limit, so a small block that claims a huge frame costs nothing. A cut or damaged
## stream gives the part that decoded (the rest transparent) and the block counts as
## damaged with a note; such a block is not kept in the cache. The decoder's guesses behind
## a bad code in a sequential stream are not shown, nor the pixels that take in their colour;
## with restart markers, where good parts after it cannot be told from guesses, such a block
## is transparent whole. A damaged progressive block may show wrong detail. A progressive stream whose
## script ends early (whole scans, then the end of image) shows its coarser picture whole,
## with a note and no damage, not kept. The horizontal predictor tag is ignored for JPEG.
##
## The most a JPEG block may decode to is `MaxJpegBlockBytes` (128 MiB: 32 megapixels in
## one strip, as cameras and scanners write); other codecs keep `MaxBlockBytes` (64 MiB).
## The memory of reading one JPEG block of N pixels: its decoded RGBA, 4 N bytes; the
## decoder's planes, up to 3 N bytes (4:4:4, padded to whole MCUs; 1.5 N for 4:2:0), and
## for a progressive block the coefficient store as well, twice the planes (up to 6 N);
## and the stored bytes. For a 6000 x 4000 picture in one strip: 96 MB decoded plus 36 MB
## of planes (4:2:0) for a baseline block (140 MB of resident memory measured), and 72 MB
## more for a progressive one (210 MB measured). `PieceBuffers` keeps its decoded buffer
## and the decoder's planes for as long as it lives, outside the cache budget; a last
## strip with a whole-strip frame also keeps a scratch of that frame.
##
## `readRows` is the other way in, for a reader that walks a whole level block by block (a
## small copy of a picture): the rows of one block, with no limit on their width, a
## compressed block decoded once and held while its rows are asked for.
##
## The held block is shared: of the blocks that the cache does not keep (a block over the
## budget, any block with the cache off, a damaged or noted one) the last one decoded stays
## in `PieceBuffers` with what was wrong with it, keyed by picture and block, by `readPiece`
## and `readRows` alike. The 64 pieces of one 4096 x 4096 tile that does not fit the cache
## decode it once, and so do the rows of it asked for between them; a call for another block
## lets it go (and a call for it again decodes it again). `reset` and a changed fingerprint
## clear it.
##
## The predictor (tag 317 = 2) is undone for LZW and deflate only, as common readers do.
##
## `PieceBuffers` keeps the decoded compressed blocks last used, so the pieces of a wide
## strip or a large tile decode it once. Lookup, insertion and eviction take the same time
## whatever the number kept (a hash table and a list in order of use). The budget is 32 MiB
## unless set; each block counts its decoded bytes plus `EntryOverhead` (its slot, table
## entry and buffer header), and the least recently used go first, after a new block has
## decoded well (a damaged block is not kept and pushes nothing out). Blocks decoding to
## less than `MinCachedBytes` are not kept: decoding them again costs about what finding
## them does.
##
## One `PieceBuffers` serves one file. A caller that reopens a changed file must call
## `reset`. The buffers also note a fingerprint of the file (name, size in bytes, number
## of pictures, size, block size, compression, samples, where block 0 lies, and for a
## picture of at most `PageEntries` blocks where the last one lies, and for a JPEG picture
## the byte count and place of its `JPEGTables`, taken from the directory with no read) and
## empty themselves when a call brings another, but that is a safety net only: two files
## that agree on all of it are not told apart (two JPEG files that differ only in the
## content of their tables, not in their size or place, keep the first one's tables).
##
## Nothing raises and nothing here opens a file or holds global state: the module is for
## a reader thread, with one `PieceBuffers` for each thread (it keeps the compressed and
## the decoded bytes of the block in hand, reused from call to call). The largest buffer
## is a decoded compressed block: at most `maxDecodedBytes` (checked at open).

import std/tables
from numbertext import parseFloatGuarded
import nimDeflate, nimJPEGio
import tiffcodecs, tiffread

{.push raises: [].}

const
  MaxPieceSide* = 512
    ## The longest side of a piece, in pixels.
  BandBytes* = 8 shl 20
    ## Bytes of an uncompressed block read at one time (at least one row).
  DefaultCacheBytes* = 32 shl 20
    ## The default budget of decoded blocks a `PieceBuffers` keeps.
  EntryOverhead* = 128
    ## Bytes counted against the budget for each block kept, besides its data.
  MinCachedBytes* = 1024
    ## A block that decodes to less is not kept.

type
  Slot = object
    level, index: int
    prev, next: int
      ## Neighbours in order of use (1-based; 0 none). A free slot's `next` is the next free.
    data: seq[byte]

  Shape = object
    ## What a file shows of itself without a read: see `matchFingerprint`.
    images, width, height, blockW, blockH, compression, samples: int
    size, offset, count, lastOffset, lastCount: int64
    tabCount, tabOffset: int64
      ## The `JPEGTables` tag's byte count and place in the file (from its directory entry,
      ## no read), -1 when there is none.

  JpegLevel = object
    ## The tables of one picture's JPEG blocks.
    loaded: bool
    tables: JpegTables
    problem: string
      ## "" or why the `JPEGTables` tag is not used (blocks that need it are damaged).

  BlockState = enum
    ## What a decoded block shows. `bsWhole` with a reason: nothing (the block is damaged);
    ## `bsPartial`: the part that decoded, the rest transparent, the block damaged;
    ## `bsCoarse`: the whole picture, a note and no damage (a progressive JPEG whose script
    ## ends before its last refinement).
    bsWhole
    bsPartial
    bsCoarse

  PieceBuffers* = object
    ## The reusable bytes of `readPiece`: keep one for each thread and pass it every call.
    stored: seq[byte]
    decoded: seq[byte]
    slots: seq[Slot]
    where: Table[int, int]
    newest, oldest, free: int
    cacheUsed: int
    limit: int
      ## 0: the default budget; below 0: no cache; else the budget in bytes.
    work: int
    seenName: string
    seen: Shape
    haveSeen: bool
    held: bool
      ## `decoded` holds the block `heldLevel`, `heldIndex`, the last one decoded that the
      ## cache did not keep (a block over the budget, or any block with the cache off, or
      ## one that was damaged or noted): `readPiece` and `readRows` both reuse it. `heldWhy`
      ## is what was wrong with it, "" when it decoded; `heldState` says what it shows.
    heldLevel, heldIndex: int
    heldWhy: string
    heldState: BlockState
    scratch: seq[byte]
      ## A last strip whose JPEG frame is a whole strip tall decodes here first.
    jpeg: JpegDecoder
      ## The decoder of JPEG blocks: it keeps its planes from block to block.
    jtabs: seq[JpegLevel]
      ## The `JPEGTables` of each picture of the file, read on the first JPEG block of it.

  PieceResult* = object
    ok*: bool
      ## False when the request is not one: no such level, a side not in 1 to
      ## `MaxPieceSide`, or an output buffer that is too small. The buffer is then
      ## untouched and `note` says which.
    damaged*: int
      ## Blocks of the piece that are transparent because they could not be read.
    note*: string
      ## Empty, or one phrase for the first block that could not be read, such as
      ## "block 7: the data is shorter than it should be".

  JpegKind = enum
    jkNone
    jkGrey
    jkRgb
    jkYCbCr

  Plan = object
    width, height, blockW, blockH, across: int
    spp, bits: int
    rgb: bool
    alpha: AlphaKind
    compression, predictor: int
    jpegKind: JpegKind
    tiled: bool
    hasNoData: bool
    noData: int
    tab: array[256, array[4, byte]]
      ## The colour of each sample value of a grey or palette picture; a no-data value is
      ## all zero.

# ------------------------------------------------------------------- planning --

func noDataValue(text: string): int =
  ## The no-data value of an 8-bit picture, or -1 when the text is not a whole number
  ## from 0 to 255.
  result = -1
  var f = 0.0
  if text.len > 0 and parseFloatGuarded(text, f, 0) == text.len and f >= 0.0 and f <= 255.0 and
      f == float(int(f)):
    result = int(f)

proc makePlan(img: TiffImage): Plan =
  result = Plan(width: img.width, height: img.height, blockW: img.blockWidth,
    blockH: img.blockHeight, across: img.blocksAcross, spp: img.samplesPerPixel,
    bits: img.bitsPerSample, rgb: img.photometric == pmRgb, alpha: img.alpha,
    compression: img.compression, predictor: img.predictor, tiled: img.tiled)
  if img.compression == 7:
    # A JPEG block decodes to RGBA8 with alpha 255, or 0 where the stream was cut.
    result.jpegKind =
      case img.photometric
      of pmRgb: jkRgb
      of pmYCbCr: jkYCbCr
      else: jkGrey
    result.spp = 4
    result.bits = 8
    result.rgb = true
    result.alpha = akAssociated
  var nd = noDataValue(img.noData)
  if nd >= 1 shl img.bitsPerSample: nd = -1
  result.hasNoData = nd >= 0
  result.noData = nd
  if not result.rgb:
    let n = 1 shl img.bitsPerSample
    for v in 0 ..< n:
      var c: array[4, byte] = [0'u8, 0, 0, 255]
      if img.photometric == pmPalette:
        if img.colorMap.len >= 3 * n:
          c[0] = byte(img.colorMap[v] shr 8)
          c[1] = byte(img.colorMap[n + v] shr 8)
          c[2] = byte(img.colorMap[2 * n + v] shr 8)
        else:
          c[3] = 0
      else:
        let g = (v * 255 + (n - 1) div 2) div (n - 1)
        let level = byte(if img.photometric == pmWhiteIsZero: 255 - g else: g)
        c = [level, level, level, 255'u8]
      if v == nd: c = [0'u8, 0, 0, 0]
      result.tab[v] = c

# -------------------------------------------------------------------- kernels --

func div255(t: int): int {.inline.} =
  ## `t / 255` rounded, for `t` from 0 to 65025.
  let u = t + 128
  (u + (u shr 8)) shr 8

func sampleAt(buf: openArray[byte]; rowAt, bitPos, bits: int): int {.inline.} =
  ## The sample whose first bit is `bitPos` of the row at `rowAt`; a sample of 1, 2 or 4
  ## bits never straddles a byte.
  let b = int(buf[rowAt + (bitPos shr 3)])
  if bits == 8: b
  else: (b shr (8 - bits - (bitPos and 7))) and ((1 shl bits) - 1)

func alphaOf(v, bits: int): int {.inline.} =
  if bits == 8: v else: (v * 255) div ((1 shl bits) - 1)

func apply(c: array[4, byte]; a: int; kind: AlphaKind; o: var openArray[byte];
    at: int) {.inline.} =
  ## Writes colour `c` with alpha `a` as a premultiplied pixel.
  if c[3] == 0 or a == 0:
    o[at] = 0
    o[at + 1] = 0
    o[at + 2] = 0
    o[at + 3] = 0
  else:
    for k in 0 .. 2:
      let v = int(c[k])
      o[at + k] =
        if kind == akAssociated: byte(min(v, a))
        else: byte(div255(v * a))
    o[at + 3] = byte(a)

proc convertRow(p: Plan; buf: openArray[byte]; rowAt, px0, count: int;
    o: var openArray[byte]; at: int) =
  ## `count` pixels of the row at `rowAt`, from pixel `px0` of the block, to `o` at `at`.
  ## The caller's rows lie inside `buf`; a row that does not is left transparent.
  let lastBit = int64(px0 + count) * int64(p.spp) * int64(p.bits)
  if count < 1 or px0 < 0 or at < 0 or rowAt < 0 or
      int64(rowAt) + (lastBit + 7) div 8 > int64(buf.len) or
      int64(at) + 4 * int64(count) > int64(o.len):
    return
  {.push boundChecks: off, overflowChecks: off.}
  if p.rgb:
    let stride = p.spp
    let nd = p.noData
    for i in 0 ..< count:
      let s = rowAt + (px0 + i) * stride
      let r = int(buf[s])
      let g = int(buf[s + 1])
      let b = int(buf[s + 2])
      let d = at + 4 * i
      if p.hasNoData and r == nd and g == nd and b == nd:
        o[d] = 0
        o[d + 1] = 0
        o[d + 2] = 0
        o[d + 3] = 0
      elif p.alpha == akNone:
        o[d] = byte(r)
        o[d + 1] = byte(g)
        o[d + 2] = byte(b)
        o[d + 3] = 255
      else:
        let a = int(buf[s + 3])
        apply([byte(r), byte(g), byte(b), 255'u8], a, p.alpha, o, d)
  elif p.alpha == akNone:
    if p.bits == 8 and p.spp == 1:
      for i in 0 ..< count:
        let c = p.tab[int(buf[rowAt + px0 + i])]
        let d = at + 4 * i
        o[d] = c[0]
        o[d + 1] = c[1]
        o[d + 2] = c[2]
        o[d + 3] = c[3]
    else:
      for i in 0 ..< count:
        let c = p.tab[sampleAt(buf, rowAt, (px0 + i) * p.spp * p.bits, p.bits)]
        let d = at + 4 * i
        o[d] = c[0]
        o[d + 1] = c[1]
        o[d + 2] = c[2]
        o[d + 3] = c[3]
  else:
    for i in 0 ..< count:
      let bit = (px0 + i) * p.spp * p.bits
      let c = p.tab[sampleAt(buf, rowAt, bit, p.bits)]
      let a = alphaOf(sampleAt(buf, rowAt, bit + p.bits, p.bits), p.bits)
      apply(c, a, p.alpha, o, at + 4 * i)
  {.pop.}

# ---------------------------------------------------------------------- blocks --

proc decodeStored(p: Plan; name: string; stored: openArray[byte];
    dst: var openArray[byte]): string =
  ## Decodes a compressed block into `dst`, which has the decoded size. "" when it is
  ## whole; otherwise a phrase for what is wrong.
  var written = 0
  var outcome = coOk
  case p.compression
  of 8, 32946:
    let r = inflateInto(stored, dst)
    if r.status != isOk and r.status != isTrailing:
      return "the data cannot be read (" & describe(r.status) & ")"
  of 5:
    outcome = lzwDecode(stored, dst, written)
  of 32773:
    outcome = packBitsDecode(stored, dst, written)
  else:
    return "its compression is not read"
  case outcome
  of coOk, coTooLong: discard
  of coTooShort: return "the data is shorter than it should be"
  of coMalformed: return "the data cannot be read"
  of coOldLzw: return oldLzwRefusal(name).reason
  if p.predictor == 2 and p.compression != 32773 and undoPredictor2(dst, p.blockW, p.spp) != coOk:
    return "its predictor cannot be undone"
  ""

proc jpegTables(bufs: var PieceBuffers; tf: TiffFile; level: int): int =
  ## The index in `bufs.jtabs` of picture `level`'s tables, read from its `JPEGTables`
  ## tag the first time. No tag is not a fault (every block may carry its own tables);
  ## a tag that is unreadable or not a tables stream leaves `problem` set and the tables
  ## empty.
  if bufs.jtabs.len != tf.images.len:
    bufs.jtabs.setLen(tf.images.len)
  result = level
  if not bufs.jtabs[level].loaded:
    bufs.jtabs[level] = JpegLevel(loaded: true)
    if tf.images[level].tags.findTag(TagJpegTables) >= 0:
      var bytes: seq[byte] = @[]
      var why = TiffRefusal()
      if not readTagBytes(tf, level, TagJpegTables, bytes, why):
        bufs.jtabs[level].problem = "its JPEG tables cannot be read (" & why.reason & ")"
      else:
        let st = readJpegTables(bytes, bufs.jtabs[level].tables)
        if st != jsOk:
          bufs.jtabs[level].tables = JpegTables()
          bufs.jtabs[level].problem = "its JPEG tables are not valid (" & describe(st) & ")"

proc clearGuesses(pixels: var openArray[byte]; r: JpegResult) =
  ## Makes transparent what a damaged sequential block only guesses at: `pixels` is the
  ## frame's RGBA8, and the MCUs behind a bad code are decoded all the same, as opaque as
  ## good ones. The good ones are the first `r.mcus`. Where a colour is halved, the pixel
  ## column left of a guess and the row above it take in the guess's colour, so they are
  ## cleared too. With restart markers good MCUs may follow guesses and cannot be told
  ## apart, so the whole frame is cleared.
  if r.status == jsDamaged and not r.info.progressive and r.mcus < r.mcusTotal:
    let w = r.info.width
    let h = r.info.height
    let n = r.info.components
    let hMax = max(r.info.hSamp.toOpenArray(0, n - 1))
    let vMax = max(r.info.vSamp.toOpenArray(0, n - 1))
    let mcuW = 8 * int(hMax)
    let mcuH = 8 * int(vMax)
    var reachX, reachY = 0 # how far the upsampling filter takes in a neighbour
    for i in 0 ..< n:
      if 2 * r.info.hSamp[i] == hMax: reachX = 1
      if 2 * r.info.vSamp[i] == vMax: reachY = 1
    let across = (w + mcuW - 1) div mcuW
    let good = if r.info.restartInterval > 0: 0 else: r.mcus
    for y in 0 ..< h:
      let row = min(y + reachY, h - 1) div mcuH
      var first =
        if row < good div across: w
        elif row == good div across: min(w, good mod across * mcuW)
        else: 0
      if first < w:
        first = max(0, first - reachX)
        zeroMem(addr pixels[4 * (y * w + first)], 4 * (w - first))

proc decodeJpegBlock(p: Plan; stored: openArray[byte]; dst: var openArray[byte];
    scratch: var seq[byte]; dec: var JpegDecoder; lev: JpegLevel;
    state: var BlockState): string =
  ## Decodes a JPEG block into `dst`, the block's `blockW` x rows of RGBA8. "" when it is
  ## whole; otherwise a phrase, with `state` saying whether `dst` holds a picture all the
  ## same. The frame is the block's size; a last strip may also be a whole strip tall
  ## (`RowsPerStrip` rows, as some writers make it), of which the top rows are the block.
  let w = p.blockW
  let h = dst.len div (4 * w)
  if h < 1 or dst.len != 4 * w * h:
    return "its size is not allowed"
  let tallH = if not p.tiled and h < p.blockH: p.blockH else: h
  # The headers first: a frame of another size is damaged, and nothing is allocated for it.
  var peekOpts = JpegOptions(output: joRgba, maxWidth: w, maxHeight: tallH,
    maxSamples: 4 * w * tallH)
  let pk = peekJpeg(stored, peekOpts)
  if pk.info.width > 0 and (pk.info.width != w or
      (pk.info.height != h and pk.info.height != tallH)):
    return "its JPEG picture is " & $pk.info.width & " x " & $pk.info.height &
      " pixels, not the block's " & $w & " x " & $h
  if pk.status != jsOk:
    return describe(pk.status)
  let wanted = if p.jpegKind == jkGrey: 1 else: 3
  if pk.info.components != wanted:
    return "its JPEG picture has " & $pk.info.components & " colour component" &
      (if pk.info.components == 1: "" else: "s") & ", not " & $wanted
  var opts = peekOpts
  case p.jpegKind
  of jkGrey: opts.colour = jcGrey
  of jkNone: discard
  of jkRgb, jkYCbCr:
    # The stream's own markers decide when they speak: an Adobe segment (transform 0 is
    # RGB, any other YCbCr), else a JFIF segment (YCbCr). Only a stream with neither
    # follows the picture's photometric. Component ids are never looked at.
    opts.colour =
      if pk.info.adobe: (if pk.info.adobeTransform == 0: jcRgb else: jcYCbCr)
      elif pk.info.jfif: jcYCbCr
      elif p.jpegKind == jkRgb: jcRgb
      else: jcYCbCr
  var r: JpegResult
  let tall = pk.info.height != h
  if tall:
    let need = 4 * w * pk.info.height
    if scratch.len < need: scratch.setLen(need)
    opts.maxSamples = need
    r = decodeJpeg(dec, stored, lev.tables, scratch.toOpenArray(0, need - 1), opts)
    clearGuesses(scratch.toOpenArray(0, need - 1), r)
    if r.written == need:
      copyMem(addr dst[0], addr scratch[0], dst.len)
  else:
    r = decodeJpeg(dec, stored, lev.tables, dst, opts)
    clearGuesses(dst, r)
  if r.status == jsOk:
    if r.info.incomplete:
      state = bsCoarse
      return "its progressive JPEG stops before its finest detail, so it is shown coarser"
    return ""
  if r.written == (if tall: 4 * w * pk.info.height else: dst.len): state = bsPartial
  if r.status == jsMissingTable and lev.problem.len > 0:
    result = lev.problem
  elif r.status == jsMissingTable:
    result = "its JPEG tables are missing (no JPEGTables tag, and none in the block)"
  else:
    result = describe(r.status)

proc reset*(bufs: var PieceBuffers) =
  ## Forgets the decoded blocks kept, for use with another file.
  bufs.slots.setLen(0)
  bufs.where.clear()
  bufs.newest = 0
  bufs.oldest = 0
  bufs.free = 0
  bufs.cacheUsed = 0
  bufs.haveSeen = false
  bufs.held = false
  bufs.jtabs.setLen(0)

func budget(bufs: PieceBuffers): int =
  if bufs.limit == 0: DefaultCacheBytes else: max(bufs.limit, 0)

func cacheWork*(bufs: PieceBuffers): int =
  ## Slots looked at, linked or dropped so far: a test counts it to see that the cost of
  ## a block does not grow with the number kept.
  bufs.work

func key(level, index: int): int {.inline.} = (level shl 32) or index

proc unlink(bufs: var PieceBuffers; id: int) =
  inc bufs.work
  let (pv, nx) = (bufs.slots[id - 1].prev, bufs.slots[id - 1].next)
  if pv != 0: bufs.slots[pv - 1].next = nx else: bufs.newest = nx
  if nx != 0: bufs.slots[nx - 1].prev = pv else: bufs.oldest = pv

proc pushNewest(bufs: var PieceBuffers; id: int) =
  inc bufs.work
  bufs.slots[id - 1].prev = 0
  bufs.slots[id - 1].next = bufs.newest
  if bufs.newest != 0: bufs.slots[bufs.newest - 1].prev = id else: bufs.oldest = id
  bufs.newest = id

proc dropOldest(bufs: var PieceBuffers) =
  let id = bufs.oldest
  unlink(bufs, id)
  bufs.where.del(key(bufs.slots[id - 1].level, bufs.slots[id - 1].index))
  bufs.cacheUsed -= bufs.slots[id - 1].data.len + EntryOverhead
  bufs.slots[id - 1].data = @[]
  bufs.slots[id - 1].next = bufs.free
  bufs.free = id

proc evictTo(bufs: var PieceBuffers; room: int) =
  ## Drops least recently used blocks until `room` more bytes fit the budget.
  while bufs.oldest != 0 and bufs.cacheUsed + room > bufs.budget():
    dropOldest(bufs)

proc setCacheBudget*(bufs: var PieceBuffers; bytes: int) =
  ## Sets the bytes of decoded blocks kept (0: none); blocks over it are dropped now.
  bufs.limit = if bytes <= 0: -1 else: bytes
  evictTo(bufs, 0)

proc lookup(bufs: var PieceBuffers; level, index: int): int =
  ## The slot holding the block, made the newest; 0 when it is not kept.
  result = bufs.where.getOrDefault(key(level, index), 0)
  inc bufs.work
  if result != 0 and result != bufs.newest:
    unlink(bufs, result)
    pushNewest(bufs, result)

proc keep(bufs: var PieceBuffers; level, index: int; data: var seq[byte]) =
  ## Keeps a block that decoded well, making room first.
  evictTo(bufs, data.len + EntryOverhead)
  var id = bufs.free
  if id != 0:
    bufs.free = bufs.slots[id - 1].next
  else:
    bufs.slots.add Slot()
    id = bufs.slots.len
  bufs.slots[id - 1].level = level
  bufs.slots[id - 1].index = index
  bufs.cacheUsed += data.len + EntryOverhead
  bufs.slots[id - 1].data = move data
  bufs.where[key(level, index)] = id
  pushNewest(bufs, id)

proc matchFingerprint(bufs: var PieceBuffers; tf: var TiffFile) =
  ## Empties the cache when `tf` is not the file it was used with: a safety net, not a
  ## proof (see `PieceBuffers`). It copies nothing when the file is the same.
  var now = Shape(images: tf.images.len, size: tf.fileSize)
  now.width = tf.images[0].width
  now.height = tf.images[0].height
  now.blockW = tf.images[0].blockWidth
  now.blockH = tf.images[0].blockHeight
  now.compression = tf.images[0].compression
  now.samples = tf.images[0].samplesPerPixel
  let total = tf.images[0].blockCount
  var loc = BlockLocation()
  var why = TiffRefusal()
  now.offset = -1
  now.count = -1
  if blockLocation(tf, 0, 0, loc, why):
    now.offset = loc.offset
    now.count = loc.count
  # The last block lies in the first block's page of the table only for a small
  # picture; for a large one reading it would cost a page, so it is left out.
  now.lastOffset = -1
  now.lastCount = -1
  if total <= PageEntries and blockLocation(tf, 0, total - 1, loc, why):
    now.lastOffset = loc.offset
    now.lastCount = loc.count
  # The tables of a JPEG picture: their size and place, from the directory in memory.
  now.tabCount = -1
  now.tabOffset = -1
  let tabAt = tf.images[0].tags.findTag(TagJpegTables)
  if tf.images[0].compression == 7 and tabAt >= 0:
    now.tabCount = int64(min(tf.images[0].tags[tabAt].count, uint64(high(int64))))
    now.tabOffset = tf.images[0].tags[tabAt].valueOff
  if not bufs.haveSeen or bufs.seen != now or bufs.seenName != tf.name:
    reset(bufs)
    bufs.seen = now
    bufs.seenName = tf.name
    bufs.haveSeen = true

proc decodeCompressed(bufs: var PieceBuffers; tf: TiffFile; level: int; p: Plan;
    dst: var openArray[byte]; state: var BlockState): string =
  ## Decodes the block held in `bufs.stored` into `dst` (the decoded size), whatever its
  ## compression; see `decodeStored` and `decodeJpegBlock`.
  state = bsWhole
  if p.compression == 7:
    let li = jpegTables(bufs, tf, level)
    result = decodeJpegBlock(p, bufs.stored, dst, bufs.scratch, bufs.jpeg, bufs.jtabs[li],
      state)
  else:
    result = decodeStored(p, tf.name, bufs.stored, dst)

func clearRect(o: var openArray[byte]; w, x0, y0, x1, y1: int) =
  ## Makes the pixels `x0 ..< x1`, `y0 ..< y1` of a piece `w` wide transparent.
  for y in y0 ..< y1:
    let a = 4 * (y * w + x0)
    let b = 4 * (y * w + x1)
    for i in a ..< b:
      o[i] = 0

proc readPiece*(tf: var TiffFile; level, x0, y0, w, h: int; rgba: var openArray[byte];
    bufs: var PieceBuffers): PieceResult =
  ## Fills `rgba` (at least `w * h * 4` bytes) with the rectangle of `w` x `h` pixels
  ## whose top left is pixel (`x0`, `y0`) of picture `level` (0 the full picture, then
  ## the overviews), as premultiplied RGBA8. The rectangle may reach outside the picture
  ## (transparent there). See the module comment for what is transparent and how a
  ## damaged block shows. Never raises.
  result = PieceResult()
  if level < 0 or level >= tf.images.len:
    result.note = "there is no picture " & $level
    return
  if w < 1 or h < 1 or w > MaxPieceSide or h > MaxPieceSide:
    result.note = "a piece is 1 to " & $MaxPieceSide & " pixels on a side"
    return
  if rgba.len < w * h * 4:
    result.note = "the buffer is smaller than the piece"
    return
  result.ok = true
  zeroMem(addr rgba[0], w * h * 4)
  matchFingerprint(bufs, tf)
  let p = makePlan(tf.images[level])
  if x0 >= p.width or y0 >= p.height or x0 <= -w or y0 <= -h: return
  let
    cx0 = max(x0, 0)
    cy0 = max(y0, 0)
    cx1 = min(x0 + w, p.width)
    cy1 = min(y0 + h, p.height)
    bx0 = cx0 div p.blockW
    bx1 = (cx1 - 1) div p.blockW
    by0 = cy0 div p.blockH
    by1 = (cy1 - 1) div p.blockH
    rowBytes = int(blockRowBytes(tf.images[level]))
  for by in by0 .. by1:
    for bx in bx0 .. bx1:
      let
        index = by * p.across + bx
        ox = bx * p.blockW
        oy = by * p.blockH
        ix0 = max(cx0, ox)
        ix1 = min(cx1, ox + p.blockW)
        iy0 = max(cy0, oy)
        iy1 = min(cy1, oy + p.blockH)
        # Where the block's pixels go in the piece.
        px = ix0 - x0
        py = iy0 - y0
      var
        why = ""
        loc = BlockLocation()
        refused = TiffRefusal()
        state = bsWhole
      if not blockLocation(tf, level, index, loc, refused):
        why = refused.reason
      elif not loc.sparse:
        if p.compression == 1:
          if loc.count < decodedBytes(tf.images[level], index):
            why = "the data is shorter than it should be"
          # Only the rows needed. A piece that holds the block's whole width reads them a
          # band at a time; a narrower one reads from each row just the bytes of its own
          # pixels (when they begin and end on a byte), so the pieces of a wide strip or
          # tile together read each stored byte once.
          let bpp = p.spp * p.bits
          let whole = ix0 == ox and ix1 == min(ox + p.blockW, p.width)
          let ranged = not whole and (bpp mod 8 == 0 or 8 mod bpp == 0)
          if ranged:
            let first = ((ix0 - ox) * bpp) div 8
            let span = ((ix1 - ox) * bpp + 7) div 8 - first
            let local = (ix0 - ox) - first * 8 div bpp
            var r = iy0 - oy
            while r < iy1 - oy and why.len == 0:
              if not readBlock(tf, level, index, bufs.stored, refused,
                  int64(r) * rowBytes + first, int64(span)):
                why = refused.reason
              elif bufs.stored.len != span:
                why = "the data could not be read"
              else:
                convertRow(p, bufs.stored, 0, local, ix1 - ix0, rgba,
                  4 * ((py + r - (iy0 - oy)) * w + px))
              inc r
          else:
            let band = max(1, min(iy1 - iy0, BandBytes div max(rowBytes, 1)))
            var r = iy0 - oy
            let rEnd = iy1 - oy
            while r < rEnd and why.len == 0:
              let n = min(band, rEnd - r)
              if not readBlock(tf, level, index, bufs.stored, refused, int64(r) * rowBytes,
                  int64(n) * rowBytes):
                why = refused.reason
              elif bufs.stored.len != n * rowBytes:
                why = "the data could not be read"
              else:
                for k in 0 ..< n:
                  convertRow(p, bufs.stored, k * rowBytes, ix0 - ox, ix1 - ix0, rgba,
                    4 * ((py + r - (iy0 - oy) + k) * w + px))
              r += n
        else:
          template convertFrom(data: untyped) =
            for r in iy0 - oy ..< iy1 - oy:
              convertRow(p, data, r * rowBytes, ix0 - ox, ix1 - ix0, rgba,
                4 * ((py + r - (iy0 - oy)) * w + px))
          let size = decodedBytes(tf.images[level], index)
          let useCache = size >= MinCachedBytes and size + EntryOverhead <= bufs.budget()
          let hit = if useCache: lookup(bufs, level, index) else: 0
          if hit != 0:
            convertFrom(bufs.slots[hit - 1].data)
          elif size < 1 or size > maxDecodedBytes(p.compression):
            why = "its size is not allowed"
          elif not useCache and bufs.held and bufs.heldLevel == level and
              bufs.heldIndex == index:
            # The block decoded last and not kept: its pieces side by side decode it once.
            why = bufs.heldWhy
            state = bufs.heldState
            if why.len == 0 or state != bsWhole: convertFrom(bufs.decoded)
          elif not readBlock(tf, level, index, bufs.stored, refused):
            why = refused.reason
          elif useCache:
            var fresh = newSeqUninit[byte](int(size))
            why = decodeCompressed(bufs, tf, level, p, fresh, state)
            if why.len == 0:
              convertFrom(fresh)
              keep(bufs, level, index, fresh)
            elif state != bsWhole:
              convertFrom(fresh)
          else:
            if bufs.decoded.len < int(size): bufs.decoded.setLen(int(size))
            bufs.held = false
            why = decodeCompressed(bufs, tf, level, p,
              toOpenArray(bufs.decoded, 0, int(size) - 1), state)
            bufs.held = true
            bufs.heldLevel = level
            bufs.heldIndex = index
            bufs.heldWhy = why
            bufs.heldState = state
            if why.len == 0 or state != bsWhole: convertFrom(bufs.decoded)
      if why.len > 0:
        if state == bsWhole:
          clearRect(rgba, w, px, py, px + (ix1 - ix0), py + (iy1 - iy0))
        if state != bsCoarse: inc result.damaged
        if result.note.len == 0:
          result.note = "block " & $index & ": " & why

proc readRows*(tf: var TiffFile; level, index, r0, r1: int; rgba: var openArray[byte];
    bufs: var PieceBuffers): PieceResult =
  ## Fills `rgba` with rows `r0 ..< r1` of block `index` (a strip or a tile) of picture
  ## `level`, as premultiplied RGBA8, all the block's columns that lie inside the picture
  ## (`min(blockWidth, width - left)`, so `rgba` needs `(r1 - r0) * columns * 4` bytes), with
  ## no limit of 512 pixels: for a reader that walks a whole level block by block.
  ##
  ## A compressed block is read and decoded on the first call for it and held in `bufs`
  ## while its rows are asked for, call after call (a call for another block, or `reset`,
  ## lets it go), so the block is read and decoded once whatever the rows asked for at a
  ## time. An uncompressed block reads just the rows asked for, in one call.
  ##
  ## The same rules as `readPiece`: a sparse block gives transparent rows; a block that
  ## cannot be read or decoded gives transparent rows and `damaged` 1, and `note` says why.
  ## `ok` is false, with the buffer untouched, when the request is not one. Never raises.
  result = PieceResult()
  if level < 0 or level >= tf.images.len:
    result.note = "there is no picture " & $level
    return
  let img = tf.images[level]
  if index < 0 or index >= img.blockCount:
    result.note = "there is no block " & $index
    return
  let
    across = max(img.blocksAcross, 1)
    ox = (index mod across) * img.blockWidth
    oy = (index div across) * img.blockHeight
    cols = min(img.blockWidth, img.width - ox)
    avail = min(blockRows(img, index), img.height - oy)
  if r0 < 0 or r1 <= r0 or r1 > avail or cols < 1:
    result.note = "rows " & $r0 & " to " & $r1 & " are not in block " & $index
    return
  if int64(rgba.len) < int64(r1 - r0) * int64(cols) * 4:
    result.note = "the buffer is smaller than the rows"
    return
  result.ok = true
  zeroMem(addr rgba[0], (r1 - r0) * cols * 4)
  matchFingerprint(bufs, tf)
  let p = makePlan(img)
  let rowBytes = int(blockRowBytes(img))
  var
    why = ""
    loc = BlockLocation()
    refused = TiffRefusal()
    state = bsWhole
  if not blockLocation(tf, level, index, loc, refused):
    why = refused.reason
  elif loc.sparse:
    discard
  elif p.compression == 1:
    let n = r1 - r0
    if loc.count < decodedBytes(img, index):
      why = "the data is shorter than it should be"
    elif not readBlock(tf, level, index, bufs.stored, refused, int64(r0) * rowBytes,
        int64(n) * rowBytes):
      why = refused.reason
    elif bufs.stored.len != n * rowBytes:
      why = "the data could not be read"
    else:
      for k in 0 ..< n:
        convertRow(p, bufs.stored, k * rowBytes, 0, cols, rgba, 4 * k * cols)
  else:
    if not (bufs.held and bufs.heldLevel == level and bufs.heldIndex == index):
      bufs.held = true
      bufs.heldLevel = level
      bufs.heldIndex = index
      bufs.heldWhy = ""
      bufs.heldState = bsWhole
      let size = decodedBytes(img, index)
      if size < 1 or size > maxDecodedBytes(p.compression):
        bufs.heldWhy = "its size is not allowed"
      elif not readBlock(tf, level, index, bufs.stored, refused):
        bufs.heldWhy = refused.reason
      else:
        if bufs.decoded.len < int(size): bufs.decoded.setLen(int(size))
        bufs.heldWhy = decodeCompressed(bufs, tf, level, p,
          toOpenArray(bufs.decoded, 0, int(size) - 1), bufs.heldState)
    why = bufs.heldWhy
    state = bufs.heldState
    if why.len == 0 or state != bsWhole:
      for k in 0 ..< r1 - r0:
        convertRow(p, bufs.decoded, (r0 + k) * rowBytes, 0, cols, rgba, 4 * k * cols)
  if why.len > 0:
    if state == bsWhole: zeroMem(addr rgba[0], (r1 - r0) * cols * 4)
    if state != bsCoarse: result.damaged = 1
    result.note = "block " & $index & ": " & why

{.pop.}
