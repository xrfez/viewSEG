## Speed of the program's own TIFF picture reader: pictures decoded to RGBA pieces, the
## codecs alone, and the opening of a file with a very large block table.
##
##   nim c -d:release --path:src -r tools/underlaybench.nim [--quick] [--runs:N] [--size:N]
##     [--only:TEXT] [--huge]
##
## It writes its own synthetic pictures (smooth gradients plus noise, so the codecs do
## real work) into a temporary folder that it makes and removes, and reads them back
## through `openTiff` and `readPiece`, the file held in memory (the reads then cost a copy,
## as the page cache would). Each measurement is the best of `--runs` (default 3) runs,
## and prints one line:
##
##   <name> <value> <unit> best-of-<N>
##
## The names are stable (`level.<picture>.cacheoff`, `pan.<picture>.cacheon`,
## `codec.lzw`, `open.table.1000000`), so two runs can be compared with `diff` or `join`.
## `--quick` uses 1024 pixel pictures, one run and a smaller table (a few seconds);
## `--size:N` sets the side of the pictures (default 4096); `--only:TEXT` runs the
## measurements whose name has TEXT in it (`rgb-tile256-jpeg` is a JPEG picture made of
## one benchmark tile repeated); `--huge` adds 16384 pixel pictures (grey, one
## strip layout, two tile layouts; needs about 3 GB of memory). The build flags and the
## CPU target are printed first: compare runs of the same build only.

import std/[monotimes, os, strutils, times]
import nimDeflate
import ../src/viewSEG/core/[tiffcodecs, tiffpixels, tiffread]
import ../tests/utils/[deflatewrite, jpegtiff, lzwwrite, tiffwrite]

const
  CpuTarget {.strdefine: "cpuTarget".} = "default"
  BuildMode = when defined(danger): "danger" elif defined(release): "release" else: "debug"
  PieceSide = 512
  PanStep = 128

type
  Layout = enum
    lyStrip, lyTile256, lyTile512

  Codec = enum
    cdNone, cdLzw, cdDeflate, cdPackBits, cdLzwPredictor, cdDeflatePredictor

  Colour = enum
    clGrey, clRgb, clRgba, clPalette

  Case = object
    colour: Colour
    layout: Layout
    codec: Codec

  Settings = object
    runs, size, tableBlocks, codecBytes, panSteps: int
    only: string
    huge: bool

func name(c: Case): string =
  const colours = ["grey", "rgb", "rgba", "palette"]
  const layouts = ["strip", "tile256", "tile512"]
  const codecs = ["none", "lzw", "deflate", "packbits", "lzwpred", "deflatepred"]
  colours[ord c.colour] & "-" & layouts[ord c.layout] & "-" & codecs[ord c.codec]

func samples(colour: Colour): int =
  case colour
  of clGrey, clPalette: 1
  of clRgb: 3
  of clRgba: 4

# ------------------------------------------------------------------ content --

var rng = 0x2545F4914F6CDD1D'u64

proc noise(): int =
  rng = rng xor (rng shl 13)
  rng = rng xor (rng shr 7)
  rng = rng xor (rng shl 17)
  int(rng shr 61)

proc makeBase(width, height, spp: int): seq[byte] =
  ## A sawtooth gradient plus 3 bits of noise: smooth enough to compress, noisy enough
  ## that no block is a constant.
  result = newSeq[byte](width * height * spp)
  var at = 0
  for y in 0 ..< height:
    for x in 0 ..< width:
      for c in 0 ..< spp:
        result[at] = byte(((x + 2 * y) shr 4) + 40 * c + noise() and 255)
        inc at

proc cutBlock(base: seq[byte]; width, height, spp, x0, y0, w, h: int): seq[byte] =
  ## The rows `y0 ..< y0 + h` of `w` pixels from `x0`, zero where outside the picture.
  result = newSeq[byte](w * h * spp)
  for r in 0 ..< h:
    if y0 + r < height:
      let n = min(w, width - x0) * spp
      if n > 0:
        copyMem(addr result[r * w * spp], addr base[((y0 + r) * width + x0) * spp], n)

proc palette(): seq[int] =
  for c in 0 ..< 3:
    for i in 0 ..< 256: result.add ((i * (c + 2) * 257) and 0xFFFF)

proc makeFile(c: Case; base: seq[byte]; size: int): seq[byte] =
  let spp = samples c.colour
  let photo = case c.colour
    of clGrey: 1
    of clRgb, clRgba: 2
    of clPalette: 3
  var p =
    if c.layout == lyStrip:
      picture(size, size, 8, spp, photo)
    else:
      tiledPicture(size, size, (if c.layout == lyTile256: 256 else: 512), 8, spp, photo)
  if c.layout == lyStrip: p.rowsPerStrip = 64
  p.encode = true
  p.compression = case c.codec
    of cdNone: 1
    of cdLzw, cdLzwPredictor: 5
    of cdDeflate, cdDeflatePredictor: 8
    of cdPackBits: 32773
  if c.codec in {cdLzwPredictor, cdDeflatePredictor}: p.predictor = 2
  if c.colour == clPalette: p.colorMap = palette()
  if c.colour == clRgba: p.extraSamples = @[2]
  if c.layout == lyStrip:
    for s in 0 ..< (size + p.rowsPerStrip - 1) div p.rowsPerStrip:
      p.content.add cutBlock(base, size, size, spp, 0, s * p.rowsPerStrip, size,
        min(p.rowsPerStrip, size - s * p.rowsPerStrip))
  else:
    let t = p.tileWidth
    for ty in 0 ..< (size + t - 1) div t:
      for tx in 0 ..< (size + t - 1) div t:
        p.content.add cutBlock(base, size, size, spp, tx * t, ty * t, t, t)
  build(TiffSpec(pictures: @[p])).data

# ------------------------------------------------------------------ measuring --

proc seconds(a, b: MonoTime): float64 = float64((b - a).inNanoseconds) / 1e9

proc report(name: string; value: float64; unit: string; runs: int) =
  echo name, " ", formatFloat(value, ffDecimal, 2), " ", unit, " best-of-", runs
  flushFile stdout

proc wanted(s: Settings; name: string): bool = s.only.len == 0 or s.only in name

template best(runs: int; body: untyped): float64 =
  ## The shortest time in seconds of `runs` runs of `body`.
  var shortest = 1e30
  for _ in 0 ..< runs:
    let t0 = getMonoTime()
    body
    shortest = min(shortest, seconds(t0, getMonoTime()))
  shortest

proc fileSource(data: seq[byte]): TiffSource =
  ## Memory source that copies in one piece.
  let held = data
  TiffSource(size: int64(held.len),
    read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    if n <= 0 or off < 0 or off + n > held.len: return @[]
    result = newSeq[byte](n)
    copyMem(addr result[0], addr held[int(off)], n))

proc openData(data: seq[byte]; name: string): TiffFile =
  var why: TiffRefusal
  doAssert openTiff(fileSource data, name, result, why), "refused: " & why.text

proc cacheOn(bufs: var PieceBuffers; on: bool) =
  setCacheBudget(bufs, if on: DefaultCacheBytes else: 0)

proc wholeLevel(tf: var TiffFile; bufs: var PieceBuffers; buf: var seq[byte]): int =
  ## Decodes the whole of level 0 in pieces; the count of pieces.
  let img = tf.images[0]
  var y = 0
  while y < img.height:
    var x = 0
    while x < img.width:
      let r = readPiece(tf, 0, x, y, PieceSide, PieceSide, buf, bufs)
      doAssert r.ok and r.damaged == 0, r.note
      inc result
      x += PieceSide
    y += PieceSide

proc pan(tf: var TiffFile; bufs: var PieceBuffers; buf: var seq[byte]; steps: int): int =
  ## Pieces overlapping by three quarters, along a row and back along the next, the way
  ## a view is dragged; the count of pieces.
  let img = tf.images[0]
  let maxX = max(0, img.width - PieceSide)
  let maxY = max(0, img.height - PieceSide)
  var (x, y, dx) = (0, 0, PanStep)
  for _ in 0 ..< steps:
    let r = readPiece(tf, 0, x, y, PieceSide, PieceSide, buf, bufs)
    doAssert r.ok and r.damaged == 0, r.note
    inc result
    x += dx
    if x < 0 or x > maxX:
      dx = -dx
      x = clamp(x, 0, maxX)
      y = min(y + PanStep, maxY)

proc measurePicture(s: Settings; dir: string; c: Case; base: var seq[byte]; size: int) =
  let label = c.name & (if size != s.size: "-" & $size else: "")
  if not (s.wanted("level." & label) or s.wanted("pan." & label)): return
  if base.len == 0: base = makeBase(size, size, samples c.colour)
  let file = dir / (label & ".tif")
  writeFile(file, cast[string](makeFile(c, base, size)))
  let data = cast[seq[byte]](readFile(file))
  removeFile file
  var tf = openData(data, label & ".tif")
  var buf = newSeq[byte](PieceSide * PieceSide * 4)
  var bufs: PieceBuffers
  for on in [false, true]:
    let tag = if on: ".cacheon" else: ".cacheoff"
    if s.wanted("level." & label):
      var pieces = 0
      let t = best(s.runs):
        reset bufs
        cacheOn(bufs, on)
        pieces = wholeLevel(tf, bufs, buf)
      report "level." & label & tag, float64(size) * float64(size) / 1e6 / t, "Mpix/s", s.runs
    if s.wanted("pan." & label):
      var pieces = 0
      let t = best(s.runs):
        reset bufs
        cacheOn(bufs, on)
        pieces = pan(tf, bufs, buf, s.panSteps)
      report "pan." & label & tag,
        float64(pieces) * PieceSide * PieceSide / 1e6 / t, "Mpix/s", s.runs

proc measureJpeg(s: Settings) =
  ## A JPEG picture (YCbCr 4:2:0, tiles of 256) whose every tile is the one stream of the
  ## synthetic benchmark tile: how fast tiles decode, cache off and on.
  let label = "rgb-tile256-jpeg"
  if not (s.wanted("level." & label) or s.wanted("pan." & label)): return
  let c = jpegCase("b_ycc420")
  let size = max(256, s.size div 256 * 256)
  var p = tiledPicture(size, size, 256, 8, 3, 6)
  p.compression = 7
  p.extra.add jpegTablesTag(c.tables)
  for _ in 0 ..< (size div 256) * (size div 256):
    p.content.add c.blocks[0]
  var tf = openData(build(TiffSpec(pictures: @[p])).data, label & ".tif")
  var buf = newSeq[byte](PieceSide * PieceSide * 4)
  var bufs: PieceBuffers
  for on in [false, true]:
    let tag = if on: ".cacheon" else: ".cacheoff"
    if s.wanted("level." & label):
      let t = best(s.runs):
        reset bufs
        cacheOn(bufs, on)
        discard wholeLevel(tf, bufs, buf)
      report "level." & label & tag, float64(size) * float64(size) / 1e6 / t, "Mpix/s", s.runs
    if s.wanted("pan." & label):
      var pieces = 0
      let t = best(s.runs):
        reset bufs
        cacheOn(bufs, on)
        pieces = pan(tf, bufs, buf, s.panSteps)
      report "pan." & label & tag,
        float64(pieces) * PieceSide * PieceSide / 1e6 / t, "Mpix/s", s.runs

proc measureCodecs(s: Settings) =
  let n = s.codecBytes
  let width = 1024
  let raw = makeBase(width, n div width, 1)
  let raw3 = makeBase(width, n div (3 * width), 3)
  let raw4 = makeBase(width, n div (4 * width), 4)
  var dst = newSeq[byte](raw.len)
  # Decoding repeats until about 0.2 seconds are spent, so the clock's grain does not show.
  template rate(nameOf: string; outBytes: int; body: untyped) =
    if s.wanted(nameOf):
      var reps = 1
      var t = 0.0
      while true:
        t = best(s.runs):
          for _ in 0 ..< reps:
            body
        if t >= 0.2 or reps >= 1 shl 20: break
        reps *= (if t < 0.02: 8 else: 2)
      report nameOf, float64(outBytes) * float64(reps) / 1e6 / t, "MB/s", s.runs
  let z = zlibDynamic(raw)
  rate("codec.inflate", raw.len):
    doAssert inflateInto(z, dst).status in {isOk, isTrailing}
  let l = lzwEncode(raw)
  var written = 0
  rate("codec.lzw", raw.len):
    doAssert lzwDecode(l, dst, written) == coOk
  let pb = packBitsEncode(raw)
  rate("codec.packbits", raw.len):
    doAssert packBitsDecode(pb, dst, written) == coOk
  var b1 = raw
  rate("codec.predictor.1", raw.len):
    doAssert undoPredictor2(b1, width, 1) == coOk
  var b3 = raw3
  rate("codec.predictor.3", raw3.len):
    doAssert undoPredictor2(b3, width, 3) == coOk
  var b4 = raw4
  rate("codec.predictor.4", raw4.len):
    doAssert undoPredictor2(b4, width, 4) == coOk

proc measureTable(s: Settings) =
  ## A picture one pixel wide, a strip to the row: the block table is as long as the
  ## picture is high, the file small.
  let name = "open.table." & $s.tableBlocks
  if not s.wanted(name): return
  var p = picture(1, s.tableBlocks)
  p.rowsPerStrip = 1
  let data = build(TiffSpec(bigTiff: true, pictures: @[p])).data
  let src = fileSource data
  var tf: TiffFile
  var why: TiffRefusal
  let t = best(s.runs):
    doAssert openTiff(src, "table.tif", tf, why), why.text
  report name, t * 1000, "ms", s.runs
  var buf = newSeq[byte](4 * 1 * PieceSide)
  var bufs: PieceBuffers
  let first = best(s.runs):
    reset bufs
    doAssert readPiece(tf, 0, 0, s.tableBlocks div 2, 1, PieceSide, buf, bufs).ok
  report name & ".firstpiece", first * 1000, "ms", s.runs

# ----------------------------------------------------------------------- main --

proc cases(s: Settings): seq[Case] =
  for codec in Codec:
    result.add Case(colour: clGrey, layout: lyStrip, codec: codec)
  for codec in [cdNone, cdLzw, cdDeflate, cdLzwPredictor]:
    result.add Case(colour: clGrey, layout: lyTile256, codec: codec)
  for codec in [cdNone, cdLzw, cdDeflate, cdDeflatePredictor]:
    result.add Case(colour: clGrey, layout: lyTile512, codec: codec)
  result.add Case(colour: clRgb, layout: lyTile256, codec: cdDeflatePredictor)
  result.add Case(colour: clRgb, layout: lyStrip, codec: cdLzwPredictor)
  result.add Case(colour: clRgb, layout: lyTile512, codec: cdNone)
  result.add Case(colour: clRgba, layout: lyTile256, codec: cdDeflatePredictor)
  result.add Case(colour: clRgba, layout: lyStrip, codec: cdPackBits)
  result.add Case(colour: clPalette, layout: lyTile256, codec: cdLzw)
  result.add Case(colour: clPalette, layout: lyStrip, codec: cdDeflate)

proc main() =
  var s = Settings(runs: 3, size: 4096, tableBlocks: 1_000_000, codecBytes: 1 shl 20,
    panSteps: 64)
  var quick = false
  for i in 1 .. paramCount():
    let a = paramStr(i)
    if a == "--quick": quick = true
    elif a == "--huge": s.huge = true
    elif a.startsWith "--runs:": s.runs = parseInt a[7 .. ^1]
    elif a.startsWith "--size:": s.size = parseInt a[7 .. ^1]
    elif a.startsWith "--only:": s.only = a[7 .. ^1]
    else: quit "usage: underlaybench [--quick] [--runs:N] [--size:N] [--only:TEXT] [--huge]"
  if quick:
    (s.runs, s.size, s.tableBlocks, s.codecBytes, s.panSteps) = (1, 1024, 100_000, 1 shl 18, 16)
  echo "underlaybench: ", BuildMode, ", cpuTarget ", CpuTarget, ", pictures ", s.size,
      " px, pieces ", PieceSide, " px"
  let dir = getTempDir() / ("viewseg-underlaybench-" & $getCurrentProcessId())
  createDir dir
  try:
    # Each picture goes through a file in the temporary folder and is read back whole.
    let all = cases s
    for spp in [1, 3, 4]:
      var base: seq[byte]
      for c in all:
        if samples(c.colour) == spp:
          measurePicture(s, dir, c, base, s.size)
    if s.huge:
      var base: seq[byte]
      for c in [Case(colour: clGrey, layout: lyStrip, codec: cdDeflate),
          Case(colour: clGrey, layout: lyTile256, codec: cdLzw),
          Case(colour: clGrey, layout: lyTile512, codec: cdDeflatePredictor)]:
        measurePicture(s, dir, c, base, 16384)
    measureJpeg s
    measureCodecs s
    measureTable s
  finally:
    removeDir dir

main()
