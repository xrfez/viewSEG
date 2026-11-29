## Test-only writer of small TIFF files (classic and BigTIFF, either byte order,
## strips or tiles, overviews, uncompressed data) built in memory, with the positions of
## what it wrote so a test can corrupt a field.
##
## A picture's data is a pattern: byte `j` of block `i` is `(i * 7 + j) mod 251`, so a
## test can say what any block holds. The compression tag is only written (the bytes stay
## uncompressed), which is enough for the structure reader, unless `encode` is set: then
## the blocks are really compressed (LZW, deflate, PackBits, with predictor 2), and a
## picture may carry its own decoded block bytes (`content`), blocks that hold nothing
## (`sparse`) and stored bytes of the test's choosing (`overrides`). For compression 7
## (JPEG) the writer cannot encode: `content` holds the streams as stored (see
## `jpegtiff.nim`).

import std/algorithm
from deflatewrite import zlibDynamic, zlibFixed, zlibStored
from lzwwrite import lzwEncode, packBitsEncode

type
  TagSpec* = object
    ## A tag to add to a picture, or to put in place of the writer's own.
    tag*: int
    typ*: int
    count*: int
    data*: seq[byte]
      ## The values already in file order; see `shortTag` and the others.

  PictureSpec* = object
    width*, height*: int
    bits*: int
    samples*: int
    photometric*: int
    compression*: int
    tiled*: bool
    tileWidth*, tileHeight*: int
    rowsPerStrip*: int
    planar*: int
    subfile*: int
      ## `NewSubfileType`; -1 writes 1 for an overview and nothing for the full picture.
    colorMap*: seq[int]
    extraSamples*: seq[int]
    sampleFormat*: int
      ## 0 writes no tag.
    extra*: seq[TagSpec]
      ## Replaces a tag of the writer's with the same number.
    drop*: seq[int]
      ## Tags left out.
    predictor*: int
      ## Written as tag 317 when above 1; with `encode` the writer applies it.
    encode*: bool
      ## Compress each block as `compression` says (1, 5, 8, 32946, 32773).
    deflateKind*: int
      ## Deflate blocks: 0 dynamic, 1 fixed, 2 stored; block `i` uses `(kind + i) mod 3`
      ## when this is 3.
    content*: seq[seq[byte]]
      ## The decoded bytes of block `i`, when `i < content.len` and the entry is not empty
      ## (rows padded to whole bytes, a tile's rows all present); else the pattern.
    sparse*: seq[int]
      ## Blocks written with offset 0 and count 0.
    overrides*: seq[(int, seq[byte])]
      ## Block `i`'s stored bytes, written as given whatever the content.

  TiffSpec* = object
    bigTiff*: bool
    bigEndian*: bool
    pictures*: seq[PictureSpec]

  TiffMade* = object
    data*: seq[byte]
    bigTiff*, bigEndian*: bool
    ifdAt*: seq[int]
      ## The offset of each picture's directory.
    entryAt*: seq[seq[(int, int)]]
      ## For each picture the (tag, offset of its entry).
    nextAt*: seq[int]
      ## The offset of each directory's next-directory field.
    blockAt*: seq[seq[int]]
      ## For each picture the offset of each block's data.
    blockLen*: seq[seq[int]]

func picture*(width, height: int; bits = 8; samples = 1; photometric = 1): PictureSpec =
  ## A grey (or, with `photometric` 2 and 3 samples, RGB) picture in strips of 4 rows.
  PictureSpec(width: width, height: height, bits: bits, samples: samples,
    photometric: photometric, compression: 1, tileWidth: 16, tileHeight: 16,
    rowsPerStrip: 4, planar: 1, subfile: -1)

func tiledPicture*(width, height: int; tile = 16; bits = 8; samples = 1;
    photometric = 1): PictureSpec =
  result = picture(width, height, bits, samples, photometric)
  result.tiled = true
  result.tileWidth = tile
  result.tileHeight = tile

# ------------------------------------------------------------------ encoding --

proc putUint*(b: var seq[byte]; v: uint64; size: int; big: bool) =
  for i in 0 ..< size:
    let shift = 8 * (if big: size - 1 - i else: i)
    b.add byte((v shr shift) and 0xFF)

proc patchUint*(b: var seq[byte]; at: int; v: uint64; size: int; big: bool) =
  ## Writes `size` bytes of `v` at `at`, in place.
  for i in 0 ..< size:
    let shift = 8 * (if big: size - 1 - i else: i)
    b[at + i] = byte((v shr shift) and 0xFF)

proc intTag*(tag, typ: int; vals: openArray[uint64]; big: bool): TagSpec =
  ## A whole-number tag of field type `typ` (3 SHORT, 4 LONG, 16 LONG8, 1 BYTE).
  let sz = case typ
    of 1, 2, 6, 7: 1
    of 3, 8: 2
    of 4, 9: 4
    else: 8
  result = TagSpec(tag: tag, typ: typ, count: vals.len)
  for v in vals: putUint(result.data, v, sz, big)

proc textTag*(tag: int; text: string): TagSpec =
  ## An ASCII tag, NUL-terminated.
  result = TagSpec(tag: tag, typ: 2, count: text.len + 1)
  for c in text: result.data.add byte(c)
  result.data.add 0

proc doubleTag*(tag: int; vals: openArray[float64]; big: bool): TagSpec =
  result = TagSpec(tag: tag, typ: 12, count: vals.len)
  for v in vals: putUint(result.data, cast[uint64](v), 8, big)

# -------------------------------------------------------------------- writing --

proc blockGrid(p: PictureSpec): (int, int) =
  if p.tiled:
    ((p.width + p.tileWidth - 1) div p.tileWidth, (p.height + p.tileHeight - 1) div p.tileHeight)
  else:
    (1, (p.height + p.rowsPerStrip - 1) div p.rowsPerStrip)

func blockBytes*(p: PictureSpec; index: int): int =
  ## The size of a block's data as the writer lays it out.
  let across = if p.tiled: p.tileWidth else: p.width
  let rowBytes = (across * p.samples * p.bits + 7) div 8
  if p.tiled: rowBytes * p.tileHeight
  else:
    let top = index * p.rowsPerStrip
    rowBytes * min(p.rowsPerStrip, p.height - top)

func blockByte*(index, j: int): byte =
  ## Byte `j` of block `index`.
  byte((index * 7 + j) mod 251)

proc differenced(data: seq[byte]; width, samples: int): seq[byte] =
  ## Predictor 2 forward: each sample but the first pixel's minus the one before it.
  result = data
  let row = width * samples
  if row > 0:
    for r in 0 ..< data.len div row:
      for i in countdown(row - 1, samples):
        result[r * row + i] = data[r * row + i] - data[r * row + i - samples]

proc storedBytes(p: PictureSpec; index: int): seq[byte] =
  ## What the writer stores for block `index`.
  for (i, b) in p.overrides:
    if i == index: return b
  var raw: seq[byte]
  if index < p.content.len and p.content[index].len > 0:
    raw = p.content[index]
  else:
    for j in 0 ..< blockBytes(p, index): raw.add blockByte(index, j)
  if not p.encode or p.compression == 1: return raw
  if p.predictor == 2 and p.compression in [5, 8, 32946]:
    let across = if p.tiled: p.tileWidth else: p.width
    raw = differenced(raw, across, p.samples)
  case p.compression
  of 5: lzwEncode(raw)
  of 8, 32946:
    case (if p.deflateKind == 3: index mod 3 else: p.deflateKind)
    of 1: zlibFixed(raw)
    of 2: zlibStored(raw)
    else: zlibDynamic(raw)
  of 32773: packBitsEncode(raw)
  else: raw

proc build*(spec: TiffSpec): TiffMade =
  ## The bytes of the file and where its parts lie.
  let big = spec.bigEndian
  let bt = spec.bigTiff
  let cs = if bt: 8 else: 4
  result.bigTiff = bt
  result.bigEndian = big
  var d: seq[byte]
  d.add byte(if big: 'M'.ord else: 'I'.ord)
  d.add byte(if big: 'M'.ord else: 'I'.ord)
  putUint(d, if bt: 43 else: 42, 2, big)
  if bt:
    putUint(d, 8, 2, big)
    putUint(d, 0, 2, big)
    putUint(d, 0, 8, big)
  else:
    putUint(d, 0, 4, big)
  let firstAt = if bt: 8 else: 4
  for pi, p in spec.pictures:
    # Block data.
    let (across, down) = blockGrid(p)
    var offs, lens: seq[uint64]
    var blockAt, blockLen: seq[int]
    for i in 0 ..< across * down:
      if d.len mod 2 == 1: d.add 0
      let data = if i in p.sparse: @[] else: storedBytes(p, i)
      let n = data.len
      offs.add uint64(if i in p.sparse: 0 else: d.len)
      lens.add uint64(n)
      blockAt.add d.len
      blockLen.add n
      d.add data
    result.blockAt.add blockAt
    result.blockLen.add blockLen
    # The tags.
    var tags: seq[TagSpec]
    template add(t: TagSpec) = tags.add t
    let sub = if p.subfile >= 0: p.subfile elif pi > 0: 1 else: 0
    if sub != 0: add intTag(254, 4, [uint64(sub)], big)
    add intTag(256, 4, [uint64(p.width)], big)
    add intTag(257, 4, [uint64(p.height)], big)
    var bitsList: seq[uint64]
    for _ in 0 ..< p.samples: bitsList.add uint64(p.bits)
    add intTag(258, 3, bitsList, big)
    add intTag(259, 3, [uint64(p.compression)], big)
    add intTag(262, 3, [uint64(p.photometric)], big)
    add intTag(277, 3, [uint64(p.samples)], big)
    add intTag(284, 3, [uint64(p.planar)], big)
    let tableType = if bt: 16 else: 4
    if p.tiled:
      add intTag(322, 4, [uint64(p.tileWidth)], big)
      add intTag(323, 4, [uint64(p.tileHeight)], big)
      add intTag(324, tableType, offs, big)
      add intTag(325, tableType, lens, big)
    else:
      add intTag(278, 4, [uint64(p.rowsPerStrip)], big)
      add intTag(273, tableType, offs, big)
      add intTag(279, tableType, lens, big)
    if p.predictor > 1: add intTag(317, 3, [uint64(p.predictor)], big)
    if p.colorMap.len > 0:
      var cm: seq[uint64]
      for v in p.colorMap: cm.add uint64(v)
      add intTag(320, 3, cm, big)
    if p.extraSamples.len > 0:
      var ex: seq[uint64]
      for v in p.extraSamples: ex.add uint64(v)
      add intTag(338, 3, ex, big)
    if p.sampleFormat != 0:
      add intTag(339, 3, [uint64(p.sampleFormat)], big)
    for x in p.extra:
      var done = false
      for t in tags.mitems:
        if t.tag == x.tag:
          t = x
          done = true
      if not done: tags.add x
    var kept: seq[TagSpec]
    for t in tags:
      if t.tag notin p.drop: kept.add t
    kept.sort(proc (a, b: TagSpec): int = cmp(a.tag, b.tag))
    # Out-of-line values, then the directory.
    var valueAt: seq[int]
    for t in kept:
      if t.data.len > cs:
        if d.len mod 2 == 1: d.add 0
        valueAt.add d.len
        d.add t.data
      else:
        valueAt.add -1
    if d.len mod 2 == 1: d.add 0
    let ifd = d.len
    result.ifdAt.add ifd
    if pi == 0: patchUint(d, firstAt, uint64(ifd), cs, big)
    else: patchUint(d, result.nextAt[pi - 1], uint64(ifd), cs, big)
    putUint(d, uint64(kept.len), if bt: 8 else: 2, big)
    var entries: seq[(int, int)]
    for k, t in kept:
      entries.add (t.tag, d.len)
      putUint(d, uint64(t.tag), 2, big)
      putUint(d, uint64(t.typ), 2, big)
      putUint(d, uint64(t.count), cs, big)
      if valueAt[k] >= 0:
        putUint(d, uint64(valueAt[k]), cs, big)
      else:
        d.add t.data
        for _ in t.data.len ..< cs: d.add 0
    result.entryAt.add entries
    result.nextAt.add d.len
    putUint(d, 0, cs, big)
  result.data = d

proc entryOf*(m: TiffMade; picture, tag: int): int =
  ## The offset of the entry for `tag` in picture `picture`; -1 when there is none.
  for (t, at) in m.entryAt[picture]:
    if t == tag: return at
  -1

proc setEntryCount*(m: var TiffMade; picture, tag: int; count: uint64) =
  let at = m.entryOf(picture, tag)
  let cs = if m.bigTiff: 8 else: 4
  patchUint(m.data, at + 4, count, cs, m.bigEndian)

proc setEntryValue*(m: var TiffMade; picture, tag: int; value: uint64) =
  ## Overwrites the value field (or the offset of an out-of-line value) of an entry.
  let at = m.entryOf(picture, tag)
  let cs = if m.bigTiff: 8 else: 4
  patchUint(m.data, at + 4 + cs, value, cs, m.bigEndian)

proc setEntryType*(m: var TiffMade; picture, tag, typ: int) =
  patchUint(m.data, m.entryOf(picture, tag) + 2, uint64(typ), 2, m.bigEndian)

proc setNextIfd*(m: var TiffMade; picture: int; value: uint64) =
  let cs = if m.bigTiff: 8 else: 4
  patchUint(m.data, m.nextAt[picture], value, cs, m.bigEndian)

proc setFirstIfd*(m: var TiffMade; value: uint64) =
  let cs = if m.bigTiff: 8 else: 4
  patchUint(m.data, if m.bigTiff: 8 else: 4, value, cs, m.bigEndian)

proc setEntryTotal*(m: var TiffMade; picture: int; total: uint64) =
  ## Overwrites the entry count of a directory.
  let at = m.ifdAt[picture]
  patchUint(m.data, at, total, if m.bigTiff: 8 else: 2, m.bigEndian)

proc setEntryShort*(m: var TiffMade; picture, tag: int; value: uint64) =
  ## Overwrites an inline SHORT value (left-justified in the value field).
  patchUint(m.data, m.entryOf(picture, tag) + 4 + (if m.bigTiff: 8 else: 4), value, 2,
    m.bigEndian)

proc setEntryLong*(m: var TiffMade; picture, tag: int; value: uint64) =
  ## Overwrites an inline LONG value (left-justified in the value field).
  patchUint(m.data, m.entryOf(picture, tag) + 4 + (if m.bigTiff: 8 else: 4), value, 4,
    m.bigEndian)

proc valueOffset*(m: TiffMade; picture, tag: int): int =
  ## Where an out-of-line value lies, read from its entry.
  let cs = if m.bigTiff: 8 else: 4
  var v: uint64
  let at = m.entryOf(picture, tag) + 4 + cs
  for i in 0 ..< cs:
    let x = uint64(m.data[if m.bigEndian: at + i else: at + cs - 1 - i])
    v = (v shl 8) or x
  int(v)
