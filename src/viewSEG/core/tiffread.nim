## The structure of a TIFF file: the header, the chain of image directories, the tags
## viewSEG uses, the picture's layout in strips or tiles, the reduced-resolution
## pictures (overviews), and the table of where each block lies in the file.
##
## Nothing here decodes a pixel. A block's stored bytes are read with `readBlock`;
## turning them into colours is another module's work.
##
## The file is hostile input. Every offset and count is checked against the file size
## before it is used (as `len > size - off`, never `off + len > size`), every limit below
## is checked before anything is allocated, and nothing here raises: a file that is
## refused, damaged or cut short is answered with a `TiffRefusal` whose `text` is the
## sentence the user sees.
##
## The module opens no file. It reads through a `TiffSource`: a file size and a
## procedure that returns `n` bytes at an offset. `memorySource` serves bytes in memory
## (tests); a source over the file-system seam is made by the caller.
##
## Read: classic TIFF and BigTIFF, either byte order; strips and tiles with the colours
## interleaved; compression 1, 5, 8, 32946, 32773 and 7 (named only: no codec here); grey,
## palette and RGB pictures of 8 bits a sample (1, 2 or 4 for grey and palette), with one
## alpha sample; overviews named by `NewSubfileType` bit 0.
##
## Compression 7 is the JPEG of TIFF Technical Note 2: every block is a JPEG stream of its
## own, its tables possibly shared in the `JPEGTables` tag (`readTagBytes`). It is read for
## 8-bit grey (photometric 1), RGB (2) and YCbCr (6) pictures of one or three samples
## and no extra sample; each block decodes to RGBA8 (`blockRowBytes`, at most
## `MaxJpegBlockBytes`). Old-style JPEG (compression 6), CMYK, white-is-zero and palette pictures with JPEG are refused.
##
## The block tables (`StripOffsets`, `TileOffsets` and their byte counts) are read a page
## at a time (`PageEntries` entries, at most `MaxPages` pages kept for each of the two
## tables of a picture: about 1 MiB), so a
## table of sixteen million entries is never read whole.

import std/[algorithm, strutils]

const
  MaxIfds* = 64
    ## Image directories in one file; more are refused.
  MaxEntries* = 1024
    ## Entries in one image directory.
  MaxSide* = 1_048_576
    ## The longest width or height of a picture, in pixels.
  MinTileSide* = 16
  MaxTileSide* = 4096
    ## A tile side is a multiple of 16 between these.
  MaxBlocks* = 16_777_216
    ## Strips or tiles in one picture.
  PageEntries* = 4096
    ## Block table entries read at one time.
  MaxPages* = 16
    ## Pages kept for each of a picture's two block tables (offsets, byte counts).
  MaxBlockBytes* = 64'i64 shl 20
    ## A compressed block's stored size, and any block's decoded size, at most.
    ## An uncompressed block is exempt (its rows are read as needed), but one call of
    ## `readBlock` returns at most this.
  MaxTagValues* = 65_536
    ## Values in a tag other than the block tables (`readTagUints`, `readTagDoubles`).
  MaxTextBytes* = 64 * 1024
    ## Bytes of a text tag (`readTagText`).
  MaxJpegBlockBytes* = 128'i64 shl 20
    ## A JPEG block's decoded size (RGBA8, four bytes a pixel), at most: a single strip of
    ## 32 megapixels, as cameras and scanners write. Other codecs keep `MaxBlockBytes`.
  MaxJpegTablesBytes* = 64 * 1024
    ## Bytes of the `JPEGTables` tag (`TagJpegTables`): a tables stream holds at most four
    ## quantisation and eight Huffman tables, about 2 KB; a segment is at most 64 KB.
  MaxSamples = 16
    ## Samples per pixel, colour and extra.

type
  TiffRefusalKind* = enum
    ## What a refusal is about, for a test or a caller that treats kinds apart.
    trNotTiff
    trCompression
    trPlanar
    trSamples
    trPhotometric
    trOrientation
    trFillOrder
    trEmpty
    trPredictor
    trOldLzw
    trBlockSize
    trLimit
      ## A limit broken, or a file that is damaged or cut short.

  TiffRefusal* = object
    ## Why a file, or one of its pictures, is not read.
    kind*: TiffRefusalKind
    text*: string
      ## The sentence shown in the Layers row and in Messages.
    offset*: int64
      ## Where in the file the cause lies; 0 when it has no place.
    reason*: string
      ## The cause in a few words, for a note about one picture of the file.

  TiffSource* = object
    ## The bytes of a file. `read(off, n)` returns exactly `n` bytes at `off`, or fewer
    ## (an empty seq) when the read fails. It is only called with `off >= 0`, `n >= 0` and
    ## the range inside `size`.
    size*: int64
    read*: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].}

  Photometric* = enum
    pmWhiteIsZero
    pmBlackIsZero
    pmRgb
    pmPalette
    pmYCbCr
      ## TIFF photometric 6, read only with JPEG compression (the JPEG stream is converted).

  AlphaKind* = enum
    akNone
    akAssociated
      ## Premultiplied (`ExtraSamples` 1).
    akUnassociated

  TiffEntry* = object
    ## One tag of an image directory. The value lies in the file at `valueOff`, whether it
    ## sits in the entry or elsewhere; `typ` is the TIFF field type, `count` its values.
    tag*: uint16
    typ*: uint16
    count*: uint64
    valueOff*: int64

  Page = object
    which: int
    index: int
    stamp: int
    vals: seq[uint64]

  TiffImage* = object
    ## One image directory as viewSEG uses it.
    width*, height*: int
    tiled*: bool
    blockWidth*, blockHeight*: int
      ## A tile's sides, or the picture's width and the rows of a strip (cut to the height).
    blocksAcross*, blocksDown*: int
    blockTotal: int
    compression*: int
    predictor*: int
    photometric*: Photometric
    samplesPerPixel*, bitsPerSample*: int
    alpha*: AlphaKind
      ## When not `akNone`, the alpha sample follows the colour samples.
    colorMap*: seq[uint16]
      ## Palette pictures: 3 * 2^bits values, red first, then green, then blue.
    noData*: string
      ## `GDAL_NODATA`'s text; empty when the tag is absent.
    subfileType*: uint32
    tagList: seq[TiffEntry]
    bigEndian: bool
    bigTiff: bool
    offsetsAt, countsAt: int
    pages: seq[Page]
    clock: int

  TiffFile* = object
    ## The pictures of a file: `images[0]` is the full picture, the others are its usable
    ## overviews, the largest first.
    src: TiffSource
    name*: string
    bigEndian*: bool
    bigTiff*: bool
    pics: seq[TiffImage]
    notes*: seq[string]
      ## What was skipped, one sentence each (an overview that cannot be read).

  BlockLocation* = object
    ## Where a block's stored bytes lie; checked to lie inside the file.
    offset*: int64
    count*: int64
    sparse*: bool
      ## Offset 0 and count 0: the block holds no data and is empty, not damaged.

  RefusedError = object of CatchableError
    refusal: TiffRefusal

const
  TagNewSubfileType = 254
  TagWidth = 256
  TagHeight = 257
  TagBits = 258
  TagCompression = 259
  TagPhotometric = 262
  TagFillOrder = 266
  TagStripOffsets = 273
  TagOrientation = 274
  TagSamples = 277
  TagRowsPerStrip = 278
  TagStripCounts = 279
  TagPlanar = 284
  TagPredictor = 317
  TagColorMap = 320
  TagTileWidth = 322
  TagTileLength = 323
  TagTileOffsets = 324
  TagTileCounts = 325
  TagExtraSamples = 338
  TagSampleFormat = 339
  TagJpegTables* = 347
  TagGdalNoData = 42113

func images*(tf: TiffFile): lent seq[TiffImage] {.inline.} =
  ## The pictures: `images[0]` is the full picture, the rest its usable overviews.
  tf.pics

func fileSize*(tf: TiffFile): int64 {.inline.} =
  ## The size in bytes of the file the source reads.
  tf.src.size

func blockCount*(img: TiffImage): int {.inline.} =
  ## Blocks (strips or tiles) in the picture.
  img.blockTotal

func tags*(img: TiffImage): lent seq[TiffEntry] {.inline.} =
  ## The entries of the picture's directory.
  img.tagList

# ------------------------------------------------------------------ refusals --

proc refusal*(kind: TiffRefusalKind; text: string; offset = 0'i64;
    reason = ""): TiffRefusal =
  TiffRefusal(kind: kind, text: text, offset: offset,
    reason: if reason.len > 0: reason else: text)

proc limitRefusal(name, rule: string; offset: int64): TiffRefusal =
  let place = if offset > 0: " (byte " & $offset & ")" else: ""
  refusal(trLimit, name & " cannot be read: " & rule & place & ".", max(offset, 0), rule)

proc refuse(r: TiffRefusal) {.noinline, noreturn.} =
  var e = newException(RefusedError, r.text)
  e.refusal = r
  raise e

proc refuseLimit(name, rule: string; offset: int64) {.noinline, noreturn.} =
  refuse limitRefusal(name, rule, offset)

proc oldLzwRefusal*(name: string): TiffRefusal =
  ## The refusal for LZW data in the old form (before TIFF 6), which the block's own
  ## first bytes show; the module that decodes calls it.
  refusal(trOldLzw, name & " uses the old form of LZW compression (before TIFF 6), " &
    "which viewSEG does not read.")

func compressionName(n: int): string =
  case n
  of 2: "CCITT modified Huffman"
  of 3: "CCITT Group 3"
  of 4: "CCITT Group 4"
  of 6, 7: "JPEG"
  of 34712: "JPEG 2000"
  of 34887: "LERC"
  of 34925: "LZMA"
  of 50000: "ZSTD"
  of 50001: "WebP"
  else: "an unknown method"

func photometricName(n: int): string =
  case n
  of 4: "transparency-mask"
  of 5: "CMYK"
  of 6: "YCbCr"
  of 8, 9, 10: "CIE Lab"
  else: ""

func megabytes(bytes: int64): int64 =
  (bytes + (1'i64 shl 20) - 1) shr 20

func hexOf(b: openArray[byte]): string =
  for i, x in b:
    if i > 0: result.add ' '
    result.add toHex(int(x), 2)

# ------------------------------------------------------------------- sources --

proc memorySource*(data: seq[byte]): TiffSource =
  ## A source over bytes in memory.
  let held = data
  TiffSource(size: int64(held.len),
    read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    if n <= 0 or off < 0 or off >= int64(held.len) or int64(n) > int64(held.len) - off:
      return @[]
    result = newSeq[byte](n)
    for i in 0 ..< n:
      result[i] = held[int(off) + i])

proc fetch(tf: TiffFile; off: int64; n: int): seq[byte] =
  ## `n` bytes at `off`; a range outside the file, or a failed read, is refused.
  if off < 0 or n < 0 or off > tf.src.size or int64(n) > tf.src.size - off:
    refuseLimit(tf.name, "data lies past the end of the file", off)
  if n == 0: return @[]
  result = tf.src.read(off, n)
  if result.len != n:
    refuseLimit(tf.name, "the file could not be read", off)

func getUint(b: openArray[byte]; at, size: int; big: bool): uint64 =
  ## `size` bytes at `at` in the file's byte order; the caller keeps `at + size <= b.len`.
  for i in 0 ..< size:
    let x = uint64(b[if big: at + i else: at + size - 1 - i])
    result = (result shl 8) or x

func typeSize(typ: uint16): int =
  case typ
  of 1, 2, 6, 7: 1
  of 3, 8: 2
  of 4, 9, 11, 13: 4
  of 5, 10, 12, 16, 17, 18: 8
  else: 0

func isUintType(typ: uint16): bool =
  typ == 1 or typ == 3 or typ == 4 or typ == 16

# ---------------------------------------------------------------- directories --

func isUsedTag(tag: int): bool =
  ## Tags this module reads itself. Any other tag is carried without its value being
  ## checked until someone asks for it (`readTagUints` and the others).
  tag in [TagNewSubfileType, TagWidth, TagHeight, TagBits, TagCompression, TagPhotometric,
    TagFillOrder, TagStripOffsets, TagOrientation, TagSamples, TagRowsPerStrip,
    TagStripCounts, TagPlanar, TagPredictor, TagColorMap, TagTileWidth, TagTileLength,
    TagTileOffsets, TagTileCounts, TagExtraSamples, TagSampleFormat, TagGdalNoData]

proc readDirectory(tf: TiffFile; off: int64; entries: var seq[TiffEntry]): uint64 =
  ## The entries of the directory at `off`, and the offset of the next directory (0: none;
  ## not checked).
  let countSize = if tf.bigTiff: 8 else: 2
  let entrySize = if tf.bigTiff: 20 else: 12
  let nextSize = if tf.bigTiff: 8 else: 4
  let headerSize = if tf.bigTiff: 16'i64 else: 8'i64
  if off < headerSize or off > tf.src.size - int64(countSize):
    refuseLimit(tf.name, "an image directory starts outside the file", off)
  let cb = fetch(tf, off, countSize)
  let n = getUint(cb, 0, countSize, tf.bigEndian)
  if n > uint64(MaxEntries):
    refuseLimit(tf.name, "an image directory has more than " & $MaxEntries & " entries", off)
  let body = int(n) * entrySize + nextSize
  let b = fetch(tf, off + int64(countSize), body)
  entries.setLen(0)
  for i in 0 ..< int(n):
    let at = i * entrySize
    let pos = off + int64(countSize) + int64(at)
    var e = TiffEntry(tag: uint16(getUint(b, at, 2, tf.bigEndian)),
      typ: uint16(getUint(b, at + 2, 2, tf.bigEndian)))
    let cs = if tf.bigTiff: 8 else: 4
    e.count = getUint(b, at + 4, cs, tf.bigEndian)
    let valueField = pos + 4 + int64(cs)
    let sz = typeSize(e.typ)
    let strict = isUsedTag(int(e.tag))
    if sz == 0:
      e.valueOff = valueField
    elif e.count > uint64(high(int64)) div uint64(sz):
      # No file holds this many values; a tag we do not use is not our concern.
      if strict:
        refuseLimit(tf.name, "tag " & $e.tag & " claims more values than any file holds", pos)
      e.valueOff = -1
    else:
      let bytes = int64(e.count) * int64(sz)
      if bytes <= int64(cs):
        e.valueOff = valueField
      else:
        let at2 = getUint(b, at + 4 + cs, cs, tf.bigEndian)
        if at2 > uint64(tf.src.size) or bytes > tf.src.size - int64(at2):
          if strict:
            refuseLimit(tf.name, "the value of tag " & $e.tag & " lies outside the file", pos)
          e.valueOff = -1
        else:
          e.valueOff = int64(at2)
    var twice = false
    for prior in entries:
      if prior.tag == e.tag: twice = true
    if twice:
      if strict:
        refuseLimit(tf.name, "tag " & $e.tag & " appears twice in an image directory", pos)
    else:
      entries.add e
  result = getUint(b, int(n) * entrySize, nextSize, tf.bigEndian)

func findTag*(entries: openArray[TiffEntry]; tag: int): int =
  ## The index of `tag`, or -1.
  for i, e in entries:
    if int(e.tag) == tag: return i
  -1

func placeOf(entries: openArray[TiffEntry]; tag: int): int64 =
  ## Where the value of `tag` lies, for a refusal; 0 when the tag is absent.
  let k = entries.findTag(tag)
  if k < 0: 0'i64 else: max(entries[k].valueOff, 0'i64)

func tagName(tag: int): string =
  case tag
  of TagJpegTables: "JPEGTables"
  of TagWidth: "ImageWidth"
  of TagHeight: "ImageLength"
  of TagPhotometric: "PhotometricInterpretation"
  of TagStripOffsets: "StripOffsets"
  of TagStripCounts: "StripByteCounts"
  of TagTileWidth: "TileWidth"
  of TagTileLength: "TileLength"
  of TagTileOffsets: "TileOffsets"
  of TagTileCounts: "TileByteCounts"
  of TagColorMap: "ColorMap"
  of TagBits: "BitsPerSample"
  of TagExtraSamples: "ExtraSamples"
  of TagSampleFormat: "SampleFormat"
  else: "tag " & $tag

proc readValues(tf: TiffFile; e: TiffEntry; first, n: int): seq[uint64] =
  ## `n` integer values of `e` from value `first`; `e` has an integer type.
  let sz = typeSize(e.typ)
  if n > high(int) div sz:
    refuseLimit(tf.name, "a tag holds more values than any file does", max(e.valueOff, 0))
  let b = fetch(tf, e.valueOff + int64(first) * int64(sz), n * sz)
  result = newSeq[uint64](n)
  for i in 0 ..< n:
    result[i] = getUint(b, i * sz, sz, tf.bigEndian)

proc listOf(tf: TiffFile; entries: openArray[TiffEntry]; tag, maxCount: int): seq[uint64] =
  ## The integer values of `tag`; empty when it is absent.
  let k = entries.findTag(tag)
  if k < 0: return @[]
  let e = entries[k]
  if not isUintType(e.typ):
    refuseLimit(tf.name, tagName(tag) & " has a type that is not a whole number", e.valueOff)
  if e.count > uint64(maxCount):
    refuseLimit(tf.name, tagName(tag) & " holds more than " & $maxCount & " values", e.valueOff)
  result = readValues(tf, e, 0, int(e.count))

proc scalarOr(tf: TiffFile; entries: openArray[TiffEntry]; tag: int;
    default: int64): uint64 =
  ## A one-value tag; `default` when absent, which is refused when negative.
  let k = entries.findTag(tag)
  if k < 0:
    if default < 0: refuseLimit(tf.name, tagName(tag) & " is missing", 0)
    return uint64(default)
  let e = entries[k]
  if e.count != 1 or not isUintType(e.typ):
    refuseLimit(tf.name, tagName(tag) & " is not a single whole number", e.valueOff)
  readValues(tf, e, 0, 1)[0]

# ------------------------------------------------------------------- layout --

func maxDecodedBytes*(compression: int): int64 =
  ## The most a block of this compression may decode to: `MaxJpegBlockBytes` for JPEG
  ## (compression 7), else `MaxBlockBytes`.
  if compression == 7: MaxJpegBlockBytes else: MaxBlockBytes

proc blockRowBytes*(img: TiffImage): int64 =
  ## The bytes of one decoded row of a block (rows are padded to whole bytes). A JPEG
  ## block (compression 7) decodes to RGBA8: four bytes a pixel whatever its samples.
  if img.compression == 7: return int64(img.blockWidth) * 4
  let bits = int64(img.blockWidth) * int64(img.samplesPerPixel) * int64(img.bitsPerSample)
  (bits + 7) div 8

proc blockRows*(img: TiffImage; index: int): int =
  ## The rows block `index` decodes to; a tile always has the tile's height, the last
  ## strip the rows that remain. 0 for an index outside the picture.
  if index < 0 or index >= img.blockTotal: return 0
  if img.tiled: return img.blockHeight
  let top = int64(index) * int64(img.blockHeight)
  int(min(int64(img.blockHeight), int64(img.height) - top))

proc decodedBytes*(img: TiffImage; index: int): int64 =
  ## The size block `index` decodes to; 0 for an index outside the picture.
  blockRowBytes(img) * int64(blockRows(img, index))

proc checkLayout(tf: TiffFile; entries: seq[TiffEntry]; img: var TiffImage) =
  ## Fills `img` from `entries`; refuses what step 1 does not read.
  let name = tf.name
  var e: int
  # Compression.
  img.compression = int(min(scalarOr(tf, entries, TagCompression, 1), 1_000_000'u64))
  case img.compression
  of 1, 5, 7, 8, 32946, 32773: discard
  of 6:
    refuse refusal(trCompression, name & " is compressed with the old form of JPEG (TIFF " &
      "compression 6, before TIFF 6), which viewSEG does not read. Save it with deflate, " &
      "LZW, JPEG (compression 7) or no compression.",
      reason = "it is compressed with the old form of JPEG")
  else:
    refuse refusal(trCompression, name & " is compressed with " &
      compressionName(img.compression) & " (TIFF compression " & $img.compression &
      "), which viewSEG does not read yet. Save it with deflate, LZW or no compression.",
      reason = "it is compressed with " & compressionName(img.compression) &
      " (TIFF compression " & $img.compression & ")")
  # Planar.
  let planar = scalarOr(tf, entries, TagPlanar, 1)
  if planar == 2:
    refuse refusal(trPlanar, name & " stores each colour in a plane of its own (planar " &
      "configuration 2), which viewSEG does not read yet. Save it with the colours " &
      "interleaved.", reason = "its colours are in planes (planar configuration 2)")
  elif planar != 1:
    refuseLimit(name, "planar configuration " & $planar & " is not defined",
      placeOf(entries, TagPlanar))
  # Samples.
  let spp = scalarOr(tf, entries, TagSamples, 1)
  if spp < 1 or spp > uint64(MaxSamples):
    refuseLimit(name, "samples per pixel is not between 1 and " & $MaxSamples,
      placeOf(entries, TagSamples))
  img.samplesPerPixel = int(spp)
  for f in listOf(tf, entries, TagSampleFormat, MaxSamples):
    if f == 3:
      refuse refusal(trSamples, name & " holds numbers, not colours (floating-point " &
        "samples): an elevation model is not shown as a picture yet.",
        reason = "it holds floating-point numbers, not colours")
    elif f != 1:
      refuse refusal(trSamples, name & " holds signed or untyped numbers, not colours: " &
        "viewSEG shows pictures of unsigned samples.",
        reason = "it holds signed or untyped numbers, not colours")
  let bitsList = listOf(tf, entries, TagBits, MaxSamples)
  var bits = 1'u64
  if bitsList.len > 0:
    bits = bitsList[0]
    for b in bitsList:
      if b != bits:
        refuse refusal(trSamples, name & " holds samples of different sizes; viewSEG " &
          "shows pictures of 8 bits a sample (or 1, 2 or 4 for grey and palette).",
          reason = "its samples differ in size")
    if bitsList.len != img.samplesPerPixel and bitsList.len != 1:
      refuseLimit(name, "BitsPerSample does not hold one value for each sample",
        placeOf(entries, TagBits))
  # Photometric.
  let photo = scalarOr(tf, entries, TagPhotometric, -1)
  let jpeg = img.compression == 7
  if photo > 3 and not (jpeg and photo == 6):
    let pn = if photo < 1000: photometricName(int(photo)) else: ""
    if pn.len > 0:
      refuse refusal(trPhotometric, name & " is in " & pn & " colour, which viewSEG " &
        "does not show yet.", reason = "it is in " & pn & " colour")
    refuse refusal(trPhotometric, name & " is in colour model " & $photo &
      ", which viewSEG does not show yet.", reason = "it is in colour model " & $photo)
  img.photometric = if photo == 6: pmYCbCr else: Photometric(int(photo))
  if jpeg and img.photometric in [pmWhiteIsZero, pmPalette]:
    let what = if img.photometric == pmPalette: "a palette" else: "a white-is-zero grey"
    refuse refusal(trPhotometric, name & " is " & what & " picture compressed with JPEG, " &
      "which viewSEG does not read.", reason = "it is " & what & " picture compressed with JPEG")
  let bitsOk =
    if img.photometric in [pmRgb, pmYCbCr] or jpeg: bits == 8
    else: bits in [1'u64, 2, 4, 8]
  if not bitsOk:
    refuse refusal(trSamples, name & " holds " & $bits & "-bit samples; viewSEG shows " &
      "pictures of 8 bits a sample (or 1, 2 or 4 for grey and palette).",
      reason = "it holds " & $bits & "-bit samples")
  img.bitsPerSample = int(bits)
  let colours = if img.photometric in [pmRgb, pmYCbCr]: 3 else: 1
  if jpeg and img.samplesPerPixel != colours:
    refuse refusal(trSamples, name & " is a JPEG picture with " & $img.samplesPerPixel &
      " samples a pixel; viewSEG reads JPEG pictures of " & $colours &
      (if colours == 1: " sample" else: " samples") & " (no extra sample).",
      reason = "its JPEG blocks hold extra samples")
  if img.samplesPerPixel < colours:
    refuseLimit(name, "an RGB picture needs 3 samples a pixel",
      placeOf(entries, TagSamples))
  let extras = listOf(tf, entries, TagExtraSamples, MaxSamples)
  if extras.len > 0 and extras.len != img.samplesPerPixel - colours:
    refuseLimit(name, "ExtraSamples does not match the samples per pixel",
      placeOf(entries, TagExtraSamples))
  img.alpha = akNone
  if extras.len > 0 and img.photometric != pmPalette:
    if extras[0] == 1: img.alpha = akAssociated
    elif extras[0] == 2: img.alpha = akUnassociated
  if img.photometric == pmPalette:
    e = entries.findTag(TagColorMap)
    let want = 3 * (1 shl img.bitsPerSample)
    if e < 0 or entries[e].count != uint64(want) or entries[e].typ != 3:
      refuseLimit(name, "a palette picture needs a ColorMap of exactly " & $want &
        " values", if e < 0: 0'i64 else: entries[e].valueOff)
    img.colorMap = newSeq[uint16](want)
    for i, v in listOf(tf, entries, TagColorMap, want):
      img.colorMap[i] = uint16(v)
  # Orientation, fill order, predictor.
  let orient = scalarOr(tf, entries, TagOrientation, 1)
  if orient != 1:
    if orient in 2'u64 .. 8'u64:
      let how = if orient in [3'u64, 6, 8]: "rotated" else: "mirrored"
      refuse refusal(trOrientation, name & " is stored " & how & " (TIFF orientation " &
        $orient & "), which viewSEG does not read yet.",
        reason = "it is stored " & how & " (TIFF orientation " & $orient & ")")
    refuseLimit(name, "orientation " & $orient & " is not defined",
      placeOf(entries, TagOrientation))
  let fill = scalarOr(tf, entries, TagFillOrder, 1)
  if fill != 1:
    refuse refusal(trFillOrder, name & " stores the bits of a byte in reverse order (TIFF " &
      "fill order " & $fill & "), which viewSEG does not read.",
      reason = "it stores bits in reverse order (TIFF fill order " & $fill & ")")
  img.predictor = int(min(scalarOr(tf, entries, TagPredictor, 1), 1_000_000'u64))
  if img.predictor == 3:
    refuse refusal(trPredictor, name & " uses the floating-point predictor, which " &
      "viewSEG does not read.", reason = "it uses the floating-point predictor")
  elif img.predictor != 1 and img.predictor != 2:
    refuseLimit(name, "predictor " & $img.predictor & " is not defined",
      placeOf(entries, TagPredictor))
  elif img.predictor == 2 and img.bitsPerSample != 8:
    refuse refusal(trPredictor, name & " uses the horizontal predictor on " &
      $img.bitsPerSample & "-bit samples, which viewSEG does not read.",
      reason = "it uses the horizontal predictor on " & $img.bitsPerSample & "-bit samples")
  # GDAL_NODATA.
  e = entries.findTag(TagGdalNoData)
  if e >= 0 and entries[e].typ == 2:
    if entries[e].count > uint64(MaxTextBytes):
      refuseLimit(name, "GDAL_NODATA holds more than " & $MaxTextBytes & " bytes",
        entries[e].valueOff)
    for c in fetch(tf, entries[e].valueOff, int(entries[e].count)):
      if c == 0: break
      img.noData.add char(c)
    img.noData = img.noData.strip

proc checkBlocks(tf: TiffFile; entries: seq[TiffEntry]; img: var TiffImage) =
  ## The size, the block grid and the block tables.
  let name = tf.name
  let w = scalarOr(tf, entries, TagWidth, -1)
  let h = scalarOr(tf, entries, TagHeight, -1)
  if w < 1 or w > uint64(MaxSide):
    refuseLimit(name, "the width " & $w & " is not between 1 and " & $MaxSide,
      placeOf(entries, TagWidth))
  if h < 1 or h > uint64(MaxSide):
    refuseLimit(name, "the height " & $h & " is not between 1 and " & $MaxSide,
      placeOf(entries, TagHeight))
  img.width = int(w)
  img.height = int(h)
  img.tiled = entries.findTag(TagTileWidth) >= 0 or entries.findTag(TagTileLength) >= 0
  var offsetsTag, countsTag: int
  if img.tiled:
    let tw = scalarOr(tf, entries, TagTileWidth, -1)
    let tl = scalarOr(tf, entries, TagTileLength, -1)
    for (side, tag) in [(tw, TagTileWidth), (tl, TagTileLength)]:
      if side < uint64(MinTileSide) or side > uint64(MaxTileSide) or side mod 16 != 0:
        refuseLimit(name, "a tile side of " & $side & " is not a multiple of 16 between " &
          $MinTileSide & " and " & $MaxTileSide, placeOf(entries, tag))
    img.blockWidth = int(tw)
    img.blockHeight = int(tl)
    img.blocksAcross = (img.width + img.blockWidth - 1) div img.blockWidth
    img.blocksDown = (img.height + img.blockHeight - 1) div img.blockHeight
    offsetsTag = TagTileOffsets
    countsTag = TagTileCounts
  else:
    let rps = scalarOr(tf, entries, TagRowsPerStrip, int64(img.height))
    if rps < 1:
      refuseLimit(name, "RowsPerStrip is 0", placeOf(entries, TagRowsPerStrip))
    img.blockWidth = img.width
    img.blockHeight = int(min(rps, uint64(img.height)))
    img.blocksAcross = 1
    img.blocksDown = (img.height + img.blockHeight - 1) div img.blockHeight
    offsetsTag = TagStripOffsets
    countsTag = TagStripCounts
  let total = int64(img.blocksAcross) * int64(img.blocksDown)
  if total > MaxBlocks:
    refuseLimit(name, "the picture has " & $total & " blocks, more than " & $MaxBlocks,
      placeOf(entries, TagWidth))
  img.blockTotal = int(total)
  img.offsetsAt = entries.findTag(offsetsTag)
  img.countsAt = entries.findTag(countsTag)
  for (k, tag) in [(img.offsetsAt, offsetsTag), (img.countsAt, countsTag)]:
    # Without byte counts an uncompressed picture's are its sizes (`locate`).
    if k < 0 and tag == countsTag and img.compression == 1: continue
    if k < 0: refuseLimit(name, tagName(tag) & " is missing", 0)
    let t = entries[k]
    if t.typ != 3 and t.typ != 4 and t.typ != 16:
      refuseLimit(name, tagName(tag) & " has a type that is not a whole number", t.valueOff)
    if t.count != uint64(total):
      refuseLimit(name, tagName(tag) & " holds " & $t.count & " entries; the picture's " &
        "size gives " & $total, t.valueOff)
  # A compressed block decodes to at most `maxDecodedBytes`; the first block is the largest.
  let cap = maxDecodedBytes(img.compression)
  if img.compression != 1 and decodedBytes(img, 0) > cap:
    refuse refusal(trBlockSize, name & " cannot be read: one piece of it decodes to " &
      $megabytes(decodedBytes(img, 0)) & " MB; viewSEG reads pictures in pieces of at most " &
      $megabytes(cap) & " MB. Save it tiled (or in smaller strips).",
      reason = "its pieces are over " & $megabytes(cap) & " MB when decoded")

proc parseImage(tf: TiffFile; entries: seq[TiffEntry]): TiffImage =
  result = TiffImage(tagList: entries, bigEndian: tf.bigEndian, bigTiff: tf.bigTiff)
  result.subfileType = uint32(scalarOr(tf, entries, TagNewSubfileType, 0) and 0xFFFF_FFFF'u64)
  checkLayout(tf, entries, result)
  checkBlocks(tf, entries, result)

# ----------------------------------------------------------------- opening --

proc sameKind(a, b: TiffImage): bool =
  a.samplesPerPixel == b.samplesPerPixel and a.bitsPerSample == b.bitsPerSample and
    a.photometric == b.photometric and a.alpha == b.alpha

proc openTiffRaises(src: TiffSource; name: string; tf: var TiffFile) =
  tf = TiffFile(src: src, name: name)
  if src.size == 0: refuse refusal(trEmpty, name & " is empty.")
  let head = if src.size < 16: int(src.size) else: 16
  let b = if head > 0: src.read(0, head) else: @[]
  if b.len != head:
    refuseLimit(name, "the file could not be read", 0)
  let four = b[0 ..< min(4, b.len)]
  if b.len < 4 or not ((b[0] == 0x49 and b[1] == 0x49) or (b[0] == 0x4D and b[1] == 0x4D)):
    refuse refusal(trNotTiff, name & " is not a TIFF file (it starts with " &
      hexOf(four) & ").")
  tf.bigEndian = b[0] == 0x4D
  let version = getUint(b, 2, 2, tf.bigEndian)
  if version == 43: tf.bigTiff = true
  elif version != 42:
    refuse refusal(trNotTiff, name & " is not a TIFF file (it starts with " &
      hexOf(four) & ").")
  var first: uint64
  if tf.bigTiff:
    if b.len < 16: refuseLimit(name, "the header is cut short", int64(b.len))
    if getUint(b, 4, 2, tf.bigEndian) != 8 or getUint(b, 6, 2, tf.bigEndian) != 0:
      refuseLimit(name, "the BigTIFF header does not give 8-byte offsets", 4)
    first = getUint(b, 8, 8, tf.bigEndian)
  else:
    if b.len < 8: refuseLimit(name, "the header is cut short", int64(b.len))
    first = getUint(b, 4, 4, tf.bigEndian)
  if first == 0: refuseLimit(name, "the file holds no image directory", 0)
  # The chain.
  var seen: seq[int64]
  var next = first
  var all: seq[seq[TiffEntry]]
  while next != 0:
    # Only a fault inside the first directory refuses the file. The list of directories
    # being damaged after it (a bad next pointer, a loop, a directory that is not one, more
    # than `MaxIfds`) ends the chain there, with one note: the pictures read still open.
    let off = int64(min(next, uint64(high(int64))))
    var damaged = false
    var entries: seq[TiffEntry] = @[]
    if all.len == 0:
      if next > uint64(src.size):
        refuseLimit(name, "an image directory lies outside the file", off)
      next = readDirectory(tf, off, entries)
      seen.add off
      all.add entries
    elif off in seen or seen.len >= MaxIfds or next > uint64(src.size):
      damaged = true
    else:
      seen.add off
      try:
        next = readDirectory(tf, off, entries)
        all.add entries
      except RefusedError:
        damaged = true
    if damaged:
      tf.notes.add name & ": the list of pictures in the file is damaged after picture " &
        $all.len & "; its smaller copies after that are not used."
      break
  # The main picture: its refusal is the file's.
  tf.pics.add parseImage(tf, all[0])
  var others: seq[TiffImage] = @[]
  for k in 1 ..< all.len:
    try:
      let sf = scalarOr(tf, all[k], TagNewSubfileType, 0)
      if (sf and 1) == 0 or (sf and 4) != 0: continue
      let img = parseImage(tf, all[k])
      let size = $img.width & " x " & $img.height
      if not sameKind(img, tf.pics[0]):
        tf.notes.add "An overview of " & name & " (" & size &
          ") is not used: its samples differ from the full picture's."
      elif img.width > tf.pics[0].width or img.height > tf.pics[0].height or
          (img.width == tf.pics[0].width and img.height == tf.pics[0].height):
        tf.notes.add "A picture of " & name & " (" & size &
          ") is not used: it is not smaller than the full picture."
      else:
        others.add img
    except RefusedError as e:
      tf.notes.add "An overview of " & name & " is not used: " & e.refusal.reason & "."
  others.sort(proc (a, b: TiffImage): int =
    cmp(int64(b.width) * int64(b.height), int64(a.width) * int64(a.height)))
  tf.pics.add others

proc openTiff*(src: TiffSource; name: string; tf: var TiffFile;
    why: var TiffRefusal): bool {.raises: [].} =
  ## Reads the structure of the file `name` (shown in the sentences) from `src`. True with
  ## `tf` filled; false with `why` the sentence to show. Never raises.
  try:
    openTiffRaises(src, name, tf)
    result = true
  except RefusedError as e:
    why = e.refusal
    tf = TiffFile(src: src, name: name)
    result = false

# -------------------------------------------------------------- block tables --

proc pageOf(tf: TiffFile; img: var TiffImage; which, page: int): int =
  ## The index in `img.pages` of page `page` of table `which` (0 offsets, 1 counts),
  ## read when it is not held; the least recently used page makes room.
  inc img.clock
  for i in 0 ..< img.pages.len:
    if img.pages[i].which == which and img.pages[i].index == page:
      img.pages[i].stamp = img.clock
      return i
  let e = img.tagList[if which == 0: img.offsetsAt else: img.countsAt]
  let first = page * PageEntries
  let n = int(min(uint64(PageEntries), e.count - uint64(first)))
  let p = Page(which: which, index: page, stamp: img.clock,
    vals: readValues(tf, e, first, n))
  # Each table keeps `MaxPages` pages of its own; the least recently used makes room.
  var held, oldest = 0
  var oldestStamp = high(int)
  for i in 0 ..< img.pages.len:
    if img.pages[i].which == which:
      inc held
      if img.pages[i].stamp < oldestStamp:
        oldestStamp = img.pages[i].stamp
        oldest = i
  if held < MaxPages:
    img.pages.add p
    return img.pages.len - 1
  img.pages[oldest] = p
  oldest

proc tableValue(tf: TiffFile; img: var TiffImage; which, index: int): uint64 =
  let p = pageOf(tf, img, which, index div PageEntries)
  img.pages[p].vals[index mod PageEntries]

proc locate(tf: var TiffFile; level, index: int): BlockLocation =
  if level < 0 or level >= tf.pics.len or index < 0 or
      index >= tf.pics[level].blockTotal:
    refuseLimit(tf.name, "there is no block " & $index & " in picture " & $level, 0)
  let off = tableValue(tf, tf.pics[level], 0, index)
  # Without a table of byte counts (uncompressed pictures only) a block's count is its size.
  let cnt =
    if tf.pics[level].countsAt < 0: uint64(decodedBytes(tf.pics[level], index))
    else: tableValue(tf, tf.pics[level], 1, index)
  let size = tf.src.size
  if off > uint64(size) or cnt > uint64(size) - off:
    refuseLimit(tf.name, "block " & $index & " lies outside the file",
      int64(min(off, uint64(high(int64)))))
  result = BlockLocation(offset: int64(off), count: int64(cnt), sparse: off == 0 and cnt == 0)
  if tf.pics[level].compression != 1 and result.count > MaxBlockBytes:
    refuse refusal(trBlockSize, tf.name & " keeps " & $megabytes(result.count) &
      " MB in one compressed piece; viewSEG reads pictures in pieces of at most 64 MB. " &
      "Save it tiled (or in strips).", result.offset)

proc blockLocation*(tf: var TiffFile; level, index: int; loc: var BlockLocation;
    why: var TiffRefusal): bool {.raises: [].} =
  ## Where block `index` of picture `level` (0 the full picture) is stored. Reads the
  ## page of each table that holds the block, when it is not already held. A block
  ## outside the file, or a compressed one over `MaxBlockBytes`, is refused.
  try:
    loc = locate(tf, level, index)
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false

proc readBlock*(tf: var TiffFile; level, index: int; buf: var seq[byte];
    why: var TiffRefusal; first = 0'i64; count = -1'i64): bool {.raises: [].} =
  ## The stored bytes `first ..< first + count` of a block (`count` < 0: to its end),
  ## for an uncompressed strip the rows that are needed; a call returns at most
  ## `MaxBlockBytes`. A sparse block (`BlockLocation.sparse`) gives an empty `buf`.
  try:
    let loc = locate(tf, level, index)
    if first < 0 or first > loc.count or (count >= 0 and count > loc.count - first):
      refuseLimit(tf.name, "bytes of block " & $index & " were asked for past its end",
        loc.offset)
    let n = if count < 0: loc.count - first else: count
    if n > MaxBlockBytes:
      refuse refusal(trBlockSize, tf.name & " keeps " & $megabytes(n) &
        " MB in one piece; viewSEG reads pictures in pieces of at most 64 MB. Save it " &
        "tiled (or in strips).", loc.offset)
    buf = fetch(tf, loc.offset + first, int(n))
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false

# ---------------------------------------------------------------- other tags --

proc entryFor(tf: TiffFile; level, tag: int): TiffEntry =
  if level < 0 or level >= tf.pics.len:
    refuseLimit(tf.name, "there is no picture " & $level, 0)
  let k = tf.pics[level].tagList.findTag(tag)
  if k < 0: refuseLimit(tf.name, tagName(tag) & " is missing", 0)
  result = tf.pics[level].tagList[k]
  if result.valueOff < 0:
    refuseLimit(tf.name, "the value of " & tagName(tag) & " lies outside the file", 0)

proc readTagUints*(tf: TiffFile; level, tag: int; vals: var seq[uint64];
    why: var TiffRefusal; maxCount: Natural = MaxTagValues): bool {.raises: [].} =
  ## The whole-number values of a tag of picture `level`, at most `maxCount` of them.
  try:
    let e = entryFor(tf, level, tag)
    if not isUintType(e.typ):
      refuseLimit(tf.name, tagName(tag) & " has a type that is not a whole number", e.valueOff)
    if e.count > uint64(maxCount):
      refuseLimit(tf.name, tagName(tag) & " holds more than " & $maxCount & " values",
        e.valueOff)
    vals = readValues(tf, e, 0, int(e.count))
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false

proc readTagDoubles*(tf: TiffFile; level, tag: int; vals: var seq[float64];
    why: var TiffRefusal; maxCount: Natural = MaxTagValues): bool {.raises: [].} =
  ## The DOUBLE values of a tag, at most `maxCount`; each must be finite.
  try:
    let e = entryFor(tf, level, tag)
    if e.typ != 12:
      refuseLimit(tf.name, tagName(tag) & " does not hold decimal numbers", e.valueOff)
    if e.count > uint64(maxCount):
      refuseLimit(tf.name, tagName(tag) & " holds more than " & $maxCount & " values",
        e.valueOff)
    let n = int(e.count)
    if n > high(int) div 8:
      refuseLimit(tf.name, tagName(tag) & " holds more values than any file does", 0)
    let b = fetch(tf, e.valueOff, n * 8)
    vals = newSeq[float64](n)
    for i in 0 ..< n:
      let v = cast[float64](getUint(b, i * 8, 8, tf.bigEndian))
      if v != v or v - v != 0.0:
        refuseLimit(tf.name, tagName(tag) & " holds a number that is not finite",
          e.valueOff + int64(i) * 8)
      vals[i] = v
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false

proc readTagText*(tf: TiffFile; level, tag: int; text: var string;
    why: var TiffRefusal; maxBytes: Natural = MaxTextBytes): bool {.raises: [].} =
  ## An ASCII tag, cut at its first NUL, of at most `maxBytes` bytes.
  try:
    let e = entryFor(tf, level, tag)
    if e.typ != 2 and e.typ != 1 and e.typ != 7:
      refuseLimit(tf.name, tagName(tag) & " is not text", e.valueOff)
    if e.count > uint64(maxBytes):
      refuseLimit(tf.name, tagName(tag) & " holds more than " & $maxBytes & " bytes",
        e.valueOff)
    text = ""
    for c in fetch(tf, e.valueOff, int(e.count)):
      if c == 0: break
      text.add char(c)
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false

proc readTagBytes*(tf: TiffFile; level, tag: int; bytes: var seq[byte];
    why: var TiffRefusal; maxBytes: Natural = MaxJpegTablesBytes): bool {.raises: [].} =
  ## The raw bytes of a tag of type BYTE or UNDEFINED (such as `TagJpegTables`), at most
  ## `maxBytes` of them, NULs included. A tag over the limit is refused before any read.
  try:
    let e = entryFor(tf, level, tag)
    if e.typ != 7 and e.typ != 1:
      refuseLimit(tf.name, tagName(tag) & " is not a run of bytes", e.valueOff)
    if e.count > uint64(maxBytes):
      refuseLimit(tf.name, tagName(tag) & " holds more than " & $maxBytes & " bytes",
        e.valueOff)
    bytes = fetch(tf, e.valueOff, int(e.count))
    result = true
  except RefusedError as e:
    why = e.refusal
    result = false
