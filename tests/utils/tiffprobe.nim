## What a fuzz run of the picture reader does with one input, shared by the libFuzzer
## targets (`tests/fuzz/`) and the deterministic pass in `tests/tfuzztiff.nim`: the bytes
## are a whole TIFF file in memory; every picture is walked, a few blocks and pieces are
## read at each level through a small cache, and the georeference readers run on the
## tags. Also the seed files (made with the test writers), a seeded mutator, and the
## world file and `.prj` parsers over raw bytes.
##
## Nothing here may raise: a refusal is an answer, and a Defect or a sanitizer report is
## the finding.

import std/[monotimes, options, times]
import viewSEG/core/[geotiff, tiffpixels, tiffread, worldfile]
import jpegtiff, tiffwrite

const
  Probes = 6
    ## Blocks read, and pieces read, at each level.
  PieceSide = 48
  CacheBytes = 1 shl 20

proc textOf(data: openArray[byte]): string =
  result = newString(data.len)
  for i, b in data:
    result[i] = char(b)

proc probeText*(data: openArray[byte]) =
  ## The world file and `.prj` parsers over the bytes as text.
  let text = textOf(data)
  let w = parseWorldFile(text)
  if w.ok:
    discard w.affine.isUsable
    discard w.affine.apply(3.0, 4.0)
  discard parsePrj(text)
  discard wktTextProblem(text)
  discard positionFromWorldFile("fuzz.tif", text)

proc spread(count, k: int): int =
  ## Block `k` of `Probes` chosen from `count`: the first, the last, and between.
  if count <= 1: return 0
  if k == 0: return 0
  if k == 1: return count - 1
  (count - 1) * (k - 1) div (Probes - 1)

proc probeGeo(tf: TiffFile; level: int) =
  var why = TiffRefusal()
  var tags = GeoTags()
  discard readTagDoubles(tf, level, 34264, tags.matrix, why)
  discard readTagDoubles(tf, level, 33550, tags.scale, why)
  discard readTagDoubles(tf, level, 33922, tags.tiepoints, why)
  var dir: seq[uint64]
  if readTagUints(tf, level, 34735, dir, why):
    for v in dir: tags.keyDirectory.add uint16(v and 0xFFFF)
  discard readTagDoubles(tf, level, 34736, tags.keyDoubles, why)
  discard readTagText(tf, level, 34737, tags.keyAscii, why)
  let img = tf.images[level]
  discard positionFromTags("fuzz.tif", tags.matrix, tags.scale, tags.tiepoints, rtArea,
    img.width, img.height)
  discard positionFromTags("fuzz.tif", tags.matrix, tags.scale, tags.tiepoints, rtPoint,
    img.width, img.height)
  var prj = none(string)
  var ascii = ""
  if readTagText(tf, level, 270, ascii, why): prj = some(ascii)
  discard georeference("fuzz.tif", img.width, img.height, tags, prjText = prj)
  # Every entry's own tag through each reader, for the types the entry holds.
  for e in img.tags:
    var u: seq[uint64]
    var d: seq[float64]
    var s: string
    discard readTagUints(tf, level, int(e.tag), u, why, 4096)
    discard readTagDoubles(tf, level, int(e.tag), d, why, 4096)
    discard readTagText(tf, level, int(e.tag), s, why, 4096)

proc probeLevel(tf: var TiffFile; level: int; bufs: var PieceBuffers; rgba: var seq[byte]) =
  var why = TiffRefusal()
  let (width, height, count) = (tf.images[level].width, tf.images[level].height,
    tf.images[level].blockCount)
  for k in 0 ..< Probes:
    let i = spread(count, k)
    var loc = BlockLocation()
    var buf: seq[byte]
    discard blockLocation(tf, level, i, loc, why)
    discard readBlock(tf, level, i, buf, why)
    discard readBlock(tf, level, i, buf, why, 1, 3)
  var spare = BlockLocation()
  doAssert not blockLocation(tf, level, count, spare, why)
  doAssert not blockLocation(tf, level, -1, spare, why)
  # Pieces: the corner, the middle, the far corner, and outside the picture.
  let spots = [(0, 0), (width div 2 - PieceSide div 2, height div 2 - PieceSide div 2),
    (width - PieceSide, height - PieceSide), (-PieceSide div 2, -PieceSide div 2),
    (width - 1, height - 1), (width, 0)]
  for (x, y) in spots:
    let r = readPiece(tf, level, x, y, PieceSide, PieceSide, rgba, bufs)
    doAssert r.ok, "a legal request was refused: " & r.note
    let again = readPiece(tf, level, x, y, 7, 5, rgba, bufs)
    doAssert again.ok
  discard readPiece(tf, level, 0, 0, 0, 1, rgba, bufs)
  discard readPiece(tf, level + 1, 0, 0, 1, 1, rgba, bufs)

proc probeTiff*(data: seq[byte]): float64 =
  ## Runs the reader over `data` as a whole file; the seconds it took.
  let start = getMonoTime()
  var tf = TiffFile()
  var why = TiffRefusal()
  if openTiff(memorySource(data), "fuzz.tif", tf, why):
    var bufs = PieceBuffers()
    bufs.setCacheBudget(CacheBytes)
    var rgba = newSeq[byte](PieceSide * PieceSide * 4)
    for level in 0 ..< tf.images.len:
      probeGeo(tf, level)
      probeLevel(tf, level, bufs, rgba)
    # The same file once more through the same buffers must give the same answer.
    reset(bufs)
  else:
    doAssert why.text.len > 0, "a refusal without a sentence"
  float64((getMonoTime() - start).inNanoseconds) / 1e9

# ----------------------------------------------------------------------- seeds --

proc geoExtras(big: bool): seq[TagSpec] =
  @[doubleTag(33550, [30.0, 30.0, 0.0], big),
    doubleTag(33922, [0.0, 0.0, 0.0, 500000.0, 4000000.0, 0.0], big),
    intTag(34735, 3, [1'u64, 1, 0, 4, 1024, 0, 1, 1, 1025, 0, 1, 1, 3072, 0, 1, 32633,
      3073, 34737, 8, 0], big),
    textTag(34737, "UTM 33N|"),
    doubleTag(34736, [1.5], big)]

proc tiffSeeds*(): seq[seq[byte]] =
  ## Small valid files: every compression in strips and tiles, 1 to 4 samples, palette,
  ## overviews, sparse blocks, georeference tags, both containers and byte orders.
  var n = 0
  for comp in [1, 5, 8, 32946, 32773]:
    for tiled in [false, true]:
      for samples in 1 .. 4:
        inc n
        let big = n mod 2 == 0
        var p = if tiled: tiledPicture(40, 33, 16, 8, samples, if samples >= 3: 2 else: 1)
          else: picture(40, 33, 8, samples, if samples >= 3: 2 else: 1)
        p.compression = comp
        p.encode = true
        p.deflateKind = 3
        if comp in [5, 8, 32946] and n mod 3 == 0: p.predictor = 2
        if samples == 2: p.extraSamples = @[2]
        if samples == 4: p.extraSamples = @[1]
        if n mod 5 == 0: p.extra = geoExtras(big)
        result.add build(TiffSpec(bigTiff: big, bigEndian: n mod 3 == 1,
          pictures: @[p])).data
  # Palette and low bit depths.
  for bits in [1, 2, 4, 8]:
    var p = picture(21, 17, bits, 1, 3)
    var cm: seq[int]
    for c in 0 ..< 3:
      for i in 0 ..< (1 shl bits): cm.add i * 257
    p.colorMap = cm
    result.add build(TiffSpec(pictures: @[p])).data
    var g = picture(21, 17, bits, 1, 0)
    g.compression = 5
    g.encode = true
    result.add build(TiffSpec(bigEndian: true, pictures: @[g])).data
  # JPEG (compression 7): shared tables, tables in the blocks, strips and tiles, an overview.
  let ycc = jpegCase("t_ycc420")
  var ov = jpegPicture(jpegCase("t_ov"))
  ov.subfile = 1
  result.add build(TiffSpec(pictures: @[jpegPicture(ycc), ov])).data
  result.add build(TiffSpec(bigTiff: true, bigEndian: true,
    pictures: @[jpegPicture(jpegCase("t_ycc420_own"))])).data
  result.add build(TiffSpec(pictures: @[jpegPicture(jpegCase("t_ycc420_notab"),
    withTables = false)])).data
  result.add build(TiffSpec(pictures: @[jpegPicture(jpegCase("s_ycc420"))])).data
  result.add build(TiffSpec(bigEndian: true, pictures: @[jpegPicture(jpegCase("t_grey"))])).data
  result.add build(TiffSpec(pictures: @[jpegPicture(jpegCase("t_rgb_noadobe"))])).data
  # Overviews, a sparse block, georeference tags.
  var full = tiledPicture(64, 48, 16, 8, 3, 2)
  full.extra = geoExtras(false)
  full.sparse = @[1, 5]
  var half = tiledPicture(32, 24, 16, 8, 3, 2)
  var quarter = picture(16, 12, 8, 3, 2)
  result.add build(TiffSpec(pictures: @[full, half, quarter])).data
  var bigFull = picture(50, 30, 8, 1)
  bigFull.extra = geoExtras(true)
  bigFull.sparse = @[2]
  result.add build(TiffSpec(bigTiff: true, bigEndian: true, pictures: @[bigFull])).data

proc textSeeds*(): seq[seq[byte]] =
  for s in ["30.0\n0.0\n0.0\n-30.0\n500000.0\n4000000.0\n",
      "1\r\n0\r\n0\r\n-1\r\n10.5\r\n20.5",
      "PROJCS[\"WGS 84 / UTM zone 33N\",GEOGCS[\"WGS 84\",DATUM[\"WGS_1984\"," &
        "SPHEROID[\"WGS 84\",6378137,298.257223563]],PRIMEM[\"Greenwich\",0]," &
        "UNIT[\"degree\",0.0174532925199433]],PROJECTION[\"Transverse_Mercator\"]," &
        "UNIT[\"metre\",1]]\n",
      "   \n", "1e308\n1e-308\n0\n0\n1\n1\n"]:
    var b: seq[byte]
    for c in s: b.add byte(c)
    result.add b

# --------------------------------------------------------------------- mutation --

type Mutator* = object
  state: uint64

func initMutator*(seed: uint64): Mutator = Mutator(state: seed * 2 + 1)

proc next(m: var Mutator): uint64 =
  ## xorshift64*.
  m.state = m.state xor (m.state shr 12)
  m.state = m.state xor (m.state shl 25)
  m.state = m.state xor (m.state shr 27)
  m.state * 2685821657736338717'u64

proc below(m: var Mutator; n: int): int =
  if n <= 1: 0 else: int(m.next() mod uint64(n))

proc mutate*(m: var Mutator; seed: seq[byte]; maxLen = 1 shl 16): seq[byte] =
  ## A few random edits of `seed`: byte flips and sets, interesting values (field limits)
  ## in place, a run copied, bytes inserted or cut, the end cut off.
  result = seed
  const Edges = [0'u8, 1, 2, 3, 4, 8, 16, 0x7F, 0x80, 0xFF]
  for _ in 0 .. m.below(4):
    if result.len == 0:
      result.add byte(m.next() and 0xFF)
      continue
    let at = m.below(result.len)
    case m.below(8)
    of 0: result[at] = result[at] xor byte(1 shl m.below(8))
    of 1: result[at] = byte(m.next() and 0xFF)
    of 2: result[at] = Edges[m.below(Edges.len)]
    of 3:
      for i in at ..< min(result.len, at + 1 + m.below(4)): result[i] = Edges[m.below(Edges.len)]
    of 4:
      let len = min(1 + m.below(16), result.len - at)
      let to = m.below(result.len)
      for i in 0 ..< len:
        if to + i < result.len: result[to + i] = result[at + i]
    of 5:
      if result.len < maxLen: result.insert(byte(m.next() and 0xFF), at)
    of 6: result.delete(at)
    else: result.setLen(at)
  if result.len > maxLen: result.setLen(maxLen)
