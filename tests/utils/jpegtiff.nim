## The JPEG-compressed TIFF fixtures of `tests/data/jpegtiff` (made by its make.py) as
## pictures for `tiffwrite`: each case has the blocks as a TIFF stores them (abbreviated
## streams, or whole ones), the JPEGTables stream, and the pixels libjpeg gives for
## them. The files are read at compile time, so a test needs no working directory.

import std/[os, strutils]
import tiffwrite

type
  JpegCase* = object
    name*: string
    width*, height*: int
    tiled*: bool
    blockW*, blockH*: int
    photometric*, samples*: int
    blocks*: seq[seq[byte]]
    tables*: seq[byte]
    rgb*: seq[byte]
      ## 3 bytes a pixel, rows from the top, the picture's size.

const
  Dir = currentSourcePath().parentDir / ".." / "data" / "jpegtiff"
  Index = staticRead(Dir / "index.txt")

func bytesOf(s: string): seq[byte] =
  result = newSeq[byte](s.len)
  for i, c in s: result[i] = byte(c)

proc splitBlocks(s: string): seq[seq[byte]] =
  var at = 0
  while at + 4 <= s.len:
    var n = 0
    for i in 0 ..< 4: n = (n shl 8) or ord(s[at + i])
    at += 4
    result.add bytesOf(s[at ..< at + n])
    at += n

proc make(line, blocks, tables, rgb: string): JpegCase =
  let f = line.split(' ')
  JpegCase(name: f[0], width: parseInt(f[1]), height: parseInt(f[2]), tiled: f[3] == "1",
    blockW: parseInt(f[4]), blockH: parseInt(f[5]), photometric: parseInt(f[6]),
    samples: parseInt(f[7]), blocks: splitBlocks(blocks), tables: bytesOf(tables),
    rgb: bytesOf(rgb))

const Names* = ["t_ycc444", "t_ycc422", "t_ycc420", "t_grey", "t_rgb", "t_rgb_noadobe",
  "t_ycc420_own", "t_ycc420_notab", "t_ov", "s_ycc420", "s_ycc444", "s_grey", "s_rgb",
  "t_prog", "s_prog", "s_fulllast", "s_fulllast_252", "b_ycc420"]

proc indexLine(nm: string): string =
  for l in Index.splitLines:
    if l.startsWith(nm & " "): return l
  doAssert false, "no case " & nm

template jpegCase*(nm: static string): JpegCase =
  ## The case `nm` (one of `Names`); its files are read at compile time.
  const blocksFile = staticRead(Dir / nm & ".blocks")
  const tablesFile = staticRead(Dir / nm & ".tables")
  const rgbFile = staticRead(Dir / nm & ".rgb")
  make(indexLine(nm), blocksFile, tablesFile, rgbFile)

proc jpegTablesTag*(tables: seq[byte]): TagSpec =
  ## The JPEGTables tag (347, UNDEFINED) holding `tables`.
  TagSpec(tag: 347, typ: 7, count: tables.len, data: tables)

proc jpegPicture*(c: JpegCase; withTables = true; photometric = -1): PictureSpec =
  ## The picture of case `c` with its blocks as stored. `photometric` overrides the
  ## TIFF's colour model (to test the colour rule); `withTables` false leaves the tag out.
  let photo = if photometric >= 0: photometric else: c.photometric
  result = if c.tiled: tiledPicture(c.width, c.height, c.blockW, 8, c.samples, photo)
    else: picture(c.width, c.height, 8, c.samples, photo)
  if not c.tiled: result.rowsPerStrip = c.blockH
  result.compression = 7
  result.content = c.blocks
  if withTables: result.extra.add jpegTablesTag(c.tables)
