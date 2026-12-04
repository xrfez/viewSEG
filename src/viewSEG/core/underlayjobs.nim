## The work behind a picture under the map: what to learn about a picture file when it is
## added or opened (`openUnderlay`), a small copy of the whole picture for zooming out
## (`previewUnderlay`), and where it lies in the map's coordinate system
## (`placeUnderlay`).
##
## The procs here are plain: a path and a `CancelCheck` in, a plain value out. A job wraps
## one (its `JobContext.cancelled` is the check) and posts the value. They run on a job
## thread, never on the UI thread, and none of them raises: a file that is missing,
## unreadable, cut short, changed while it was read, refused or hostile is answered with a
## sentence in the result (`problem`), the sentence the Layers row shows.
##
## - **Open.** Reads the file's structure (`openTiff`), its tags that place it (the model
##   transformation, or the pixel scale and tiepoint) and name its system (the GeoKeys),
##   and the sidecars beside it: a world file (the first of `.tfw`, `.tifw`, `.wld`, then
##   in capitals, when it exists: it places a picture that has no tags and is checked
##   against the tags of one that has) and a `.prj` (only when the GeoKeys state no
##   system). It never reads a pixel. The file's size and modification time are its
##   identity: they are read before the structure and again after it, and a difference
##   is a refusal ("changed while it was being read").
## - **Preview.** One small RGBA picture of the whole file, made from its coarsest level:
##   every piece of that level is read once, streaming, and averaged in boxes of whole
##   pixels so the longer side is at most `PreviewSide`. The preview covers
##   `coveredWidth` x `coveredHeight` source pixels (the picture's own size rounded up to
##   whole boxes: the last box is partial), so a drawer must map it to the picture with
##   `sourceWidth` / `coveredWidth`, never stretch it over the picture's own size.
##   A picture with no overviews is read at full size this way.
##   - **Each block once, in file order.** The preview is a streaming box accumulator, not
##     a walk over pieces: the blocks of the level are read one after another (strips from
##     the top, tiles row of tiles by row of tiles, left to right), each exactly once, and
##     its rows are added, as premultiplied RGBA, into sums for the output rows they fall in.
##     An output row is written when the last block that touches it is done. An uncompressed
##     block is read in bands of at most `BandBytes` of whole rows, and a compressed one is
##     read and decoded once; no block is cached. Nothing about a picture's width refuses it
##     (a level of more than `MaxPreviewPixels` pixels is, as the walk is too long).
##     The picture can still be shown through its pieces.
##   - **Work follows content.** A block that is sparse, or unreadable (outside the file, or
##     an uncompressed one shorter than it should be), costs a look at the block table and
##     nothing else: it stays transparent and is counted in `damaged` when it is unreadable.
##   - **A block that fails partway contributes nothing**, as `readPiece` shows it: a tile
##     is added up on the side and merged only when it is whole; a strip, whose rows are
##     passed on as they are read, is taken back (the rows it wrote are cleared and the
##     box it shares with the strip before is put back as it was). It is counted in
##     `damaged`.
##   - **Memory.** At most: the result (`MaxPreviewBytes`, 16 MiB); the rows being
##     converted, at most `BandBytes` (8 MiB) of RGBA and never fewer than one row (4 MiB at
##     a million pixels); one block: stored bytes and decoded bytes, each up to
##     `MaxBlockBytes` (64 MiB; 128 MiB for JPEG) for a compressed level, or a band of at most 8 MiB for an
##     uncompressed one; and the sums, 16 bytes for each output pixel of the output rows
##     a piece of work touches. For a picture stored in blocks as wide as itself (strips, or
##     tiles as wide as the picture) a finished output row is written as soon as the rows
##     of its boxes are read, so the sums hold `chunkRows div factor + 2` rows, at most
##     8 MiB of source RGBA's worth of rows: some MiB. For a picture in tiles side by side
##     they hold the output rows of one row of tiles, `(min(tileHeight, height) div factor
##     + 2) * outputWidth * 16` bytes, and the tile in hand adds `(tileHeight div factor
##     + 2) * (tileWidth div factor + 2) * 16`: each at most 64 MiB, a few hundred KiB for
##     tiles of 512 at a factor of 30. So about 270 MiB for the worst compressed level, a
##     few tens for an ordinary one, whatever the file claims.
##   - **The file that was opened.** Before and after reading, the file's size and time must
##     be the opened ones, and its structure (the number of levels, their sizes, the colour
##     kind) must match what `openUnderlay` saw; else `changed` is set. The blind spot: a
##     file replaced by one of the same size, time and structure with other pixels is
##     not noticed.
## - **Placement.** `placePicture` for an opened picture: direct, a mesh, refused or
##   cancelled.
##
## The file is only ever opened to read, through `fs`, and never written or deleted.

import std/[math, options, os, strutils, times]
import coords, crsdef, filesystem, geotiff, tiffpixels, tiffread, underlayplace, worldfile
export geotiff.PositionSource, geotiff.RasterType, geotiff.CrsSource, crsdef, underlayplace,
  tiffread.Photometric, tiffread.AlphaKind

const
  PreviewSide* = 2048
    ## The longest side of a preview, in pixels.
  PreviewNeededSide* = 4096
    ## A picture with no overviews whose longer side is above this gets a preview.
  MaxPreviewBytes* = PreviewSide * PreviewSide * 4
    ## The most a preview holds.
  MaxPreviewPixels* = 1'i64 shl 32
    ## A level with more pixels than this is not read whole for a preview.
  MaxDegreePixel = 0.1
    ## A picture whose pixels are smaller than this, inside the world's longitudes and
    ## latitudes, looks like degrees.

type
  LevelSize* = object
    width*, height*: int

  UnderlayInfo* = object
    ## What the map and the Layers list need to know about one picture file after it was
    ## opened. When `ok` is false, `problem` is the sentence to show (or, with `cancelled`,
    ## the open was stopped and nothing else is true); the identity and the size are still
    ## given when they were learnt.
    path*: string
    name*: string ## the file's own name, as the sentences call it
    ok*: bool
    cancelled*: bool
    problem*: string ## the refusal sentence; "" when `ok`
    size*: int64 ## the identity, with `modified`
    modified*: Time
    width*, height*: int ## the full picture
    levels*: seq[LevelSize] ## the full picture first, then its usable overviews
    tiled*: bool
    photometric*: Photometric
    bits*: int
    alpha*: AlphaKind
    affine*: Affine ## pixel (the corner of the top-left one) to the file's coordinates
    positionFrom*: PositionSource
    rasterType*: RasterType
    crs*: Option[SourceCrs] ## the file's system; none when it states none
    crsFrom*: CrsSource
    said*: string ## the citation kept for the words when no system is stated
    worldFile*: string ## the world file that was found beside it ("" for none)
    prjFile*: string ## the `.prj` found beside it ("" for none)
    needsPreview*: bool ## no overviews and a long side above `PreviewNeededSide`
    notes*: seq[string] ## what the design asks to show, a sentence each

  UnderlayPreview* = object
    ## The small copy of a picture. `rgba` is `width * height * 4` bytes of premultiplied
    ## RGBA8, rows from the top, when `ok`.
    ok*: bool
    cancelled*: bool
    changed*: bool ## the file is not the one that was opened (see `problem`)
    problem*: string
    level*: int ## the level it was made from
    width*, height*: int
    factor*: int ## source pixels across one preview pixel
    sourceWidth*, sourceHeight*: int ## the level's own size, in its pixels
    coveredWidth*, coveredHeight*: int
      ## `width * factor` and `height * factor`: the source pixels the preview covers, the
      ## last box partial. A pixel at (`x`, `y`) of the preview lies over the source pixels
      ## `x * factor ..< (x + 1) * factor`; the picture's right edge is at `sourceWidth /
      ## coveredWidth` of the preview's width, its bottom at `sourceHeight / coveredHeight`.
    rgba*: seq[byte]
    damaged*: int ## pieces that could not be read wholly (transparent there)
    note*: string ## the first such piece, in words

  Progress* = proc (done, total: int64) {.gcsafe, raises: [].}
    ## Told how many pieces are read of how many; nil for nobody.

func sameIdentity*(info: UnderlayInfo; size: int64; modified: Time): bool =
  ## Whether a file of `size` bytes, last written at `modified`, is the one `info` read.
  info.size == size and info.modified == modified

func sameIdentity*(a, b: UnderlayInfo): bool =
  a.sameIdentity(b.size, b.modified)

# ------------------------------------------------------------------- reading --

template stopped(cancelled: CancelCheck): bool =
  cancelled != nil and cancelled()

proc nameOf(path: string): string =
  result = path.extractFilename
  if result.len == 0: result = path

proc whyText(e: ref CatchableError): string =
  if e.msg.len > 0: e.msg else: "the drive did not say why"

type Stat = object
  size: int64
  modified: Time
  problem: string

proc statOf(path, name: string): Stat =
  ## The file's size and time, or why not.
  try:
    let info = fs.getFileInfo(path)
    if info.kind in {pcDir, pcLinkToDir}:
      result.problem = name & " is a folder, not an underlay file."
    elif not fs.isRegularFile(path):
      # a pipe or a device would hold the job at its first read
      result.problem = name & " is not an ordinary file."
    else:
      result.size = info.size
      result.modified = info.lastWriteTime
  except OSError as e:
    if not fs.fileExists(path) and not fs.dirExists(path):
      result.problem = name & " is not found."
    else:
      result.problem = name & " cannot be looked at: " & e.whyText & "."
  except CatchableError as e:
    result.problem = name & " cannot be looked at: " & e.whyText & "."

proc fileSource(f: File; path: string; size: int64): TiffSource =
  ## The bytes of an open file, for `openTiff` and `readPiece`: a short or failed read
  ## gives an empty seq, which they answer with a sentence.
  TiffSource(size: size, read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    if n > 0:
      var b = newSeq[byte](n)
      try:
        f.setFilePos(off)
        if fs.readBuffer(f, path, addr b[0], n) == n:
          result = move b
      except CatchableError:
        discard)

proc readSidecar(path: string; limit: int; text: var string): string =
  ## The text of a small file beside the picture, or why it was not read ("" when it was).
  try:
    let size = fs.getFileSize(path)
    if size > limit:
      return "is larger than " & $limit & " bytes"
    var f: File
    if not fs.open(f, path):
      return "cannot be opened"
    try:
      var b = newString(int(size))
      if size > 0 and fs.readBuffer(f, path, addr b[0], int(size)) != int(size):
        return "was cut short while it was read"
      text = move b
    finally:
      close(f)
  except CatchableError as e:
    result = "cannot be read: " & e.whyText

proc sidecar(path: string; exts: openArray[string]): string =
  ## The first file beside `path` named as it with one of `exts` instead of its extension.
  let stem = path[0 ..< path.len - path.splitFile.ext.len]
  for x in exts:
    if fs.isRegularFile(stem & x):
      return stem & x

proc haveTag(img: TiffImage; tag: int): bool =
  img.tags.findTag(tag) >= 0

proc doublesOf(tf: TiffFile; tag, maxCount: int; vals: var seq[float64]): string =
  if tf.images[0].haveTag(tag):
    var why = TiffRefusal()
    if not readTagDoubles(tf, 0, tag, vals, why, maxCount):
      result = why.text

proc geoTagsOf(tf: TiffFile; tags: var GeoTags): string =
  ## Reads the tags that place and name the picture; the sentence of the first that cannot
  ## be read, "" when all that are there were.
  result = doublesOf(tf, 34264, 16, tags.matrix)
  if result.len == 0: result = doublesOf(tf, 33550, 3, tags.scale)
  if result.len == 0: result = doublesOf(tf, 33922, MaxTiepointValues, tags.tiepoints)
  if result.len == 0: result = doublesOf(tf, 34736, MaxGeoDoubles, tags.keyDoubles)
  var why = TiffRefusal()
  if result.len == 0 and tf.images[0].haveTag(34735):
    var dir: seq[uint64] = @[]
    if not readTagUints(tf, 0, 34735, dir, why, 4 + 4 * MaxGeoKeys):
      result = why.text
    else:
      for v in dir:
        if v > 0xFFFF'u64:
          return tf.name & " cannot be read: its GeoKey directory holds a number that is " &
            "not a short."
        tags.keyDirectory.add uint16(v)
  if result.len == 0 and tf.images[0].haveTag(34737):
    if not readTagText(tf, 0, 34737, tags.keyAscii, why, MaxGeoAscii):
      result = why.text

func reasonOf(msg: string): string =
  ## The reason in the coordinate library's message "cannot read CRS '<definition>':
  ## <reason>": the text after the last "': ", its first line, cut at a bracket (where a
  ## definition would start) and at 200 characters. "" when the message has no reason of
  ## that form: the definition is never quoted.
  let at = msg.rfind("': ")
  if at >= 0:
    result = msg[at + 3 .. ^1].splitLines()[0]
    let cut = result.find('[')
    if cut >= 0: result = result[0 ..< cut]
    result = result.strip(chars = {' ', ':', ',', '"', '.'})
    if result.len > 200: result = result[0 ..< 200]

func withoutDefinition(msg: string): string =
  ## `msg` with the definition the library quotes ("cannot read CRS '<definition>': ...")
  ## left out, and cut at 400 characters.
  const Marker = "cannot read CRS '"
  let a = msg.find(Marker)
  if a >= 0:
    let reason = reasonOf(msg)
    result = msg[0 ..< a] & "cannot read CRS" & (if reason.len > 0: ": " & reason else: "")
  else:
    result = msg
  if result.len > 400: result = result[0 ..< 400]

when HaveCoords:
  proc systemProblem(def: CrsDef): string =
    ## Why the coordinate library will not take the system `def` ("" when it will): the
    ## library's reason, never the definition.
    try:
      discard crsFacts(def)
    except CatchableError as e:
      let reason = reasonOf(e.msg)
      result = (if reason.len > 0: reason else: "the coordinate library cannot read it") & "."

proc fillImage(info: var UnderlayInfo; tf: TiffFile) =
  let img = tf.images[0]
  info.width = img.width
  info.height = img.height
  info.tiled = img.tiled
  info.photometric = img.photometric
  info.bits = img.bitsPerSample
  info.alpha = img.alpha
  for pic in tf.images:
    info.levels.add LevelSize(width: pic.width, height: pic.height)
  info.needsPreview = info.levels.len == 1 and max(img.width, img.height) > PreviewNeededSide
  info.notes.add tf.notes

proc refused(info: var UnderlayInfo; why: string) =
  info.ok = false
  info.problem = why

proc openChecked(info: var UnderlayInfo; cancelled: CancelCheck) =
  ## The work of `openUnderlay`; may raise only what `openUnderlay` catches.
  let name = info.name
  let st = statOf(info.path, name)
  if st.problem.len > 0:
    info.refused st.problem
    return
  info.size = st.size
  info.modified = st.modified
  if cancelled.stopped:
    info.cancelled = true
    return
  var f: File
  if not fs.open(f, info.path):
    info.refused name & " cannot be opened."
    return
  try:
    var tf = TiffFile()
    var why = TiffRefusal()
    if not openTiff(fileSource(f, info.path, st.size), name, tf, why):
      info.refused why.text
      return
    info.fillImage tf
    if cancelled.stopped:
      info.cancelled = true
      return
    var tags = GeoTags()
    let tagProblem = geoTagsOf(tf, tags)
    if tagProblem.len > 0:
      info.refused tagProblem
      return
    if cancelled.stopped:
      info.cancelled = true
      return
    # The sidecars, small files beside the picture.
    var worldText = none(string)
    var sideNotes: seq[string] = @[]
    info.worldFile = sidecar(info.path, WorldFileExtensions)
    if info.worldFile.len > 0:
      var text = ""
      let bad = readSidecar(info.worldFile, MaxWorldFileBytes, text)
      if bad.len == 0: worldText = some(text)
      else:
        sideNotes.add "The world file " & info.worldFile.nameOf & " " & bad &
          ": it is not used."
    var geo = georeference(name, info.width, info.height, tags, worldText)
    if geo.ok and geo.facts.crs.isNone:
      info.prjFile = sidecar(info.path, PrjExtensions)
      if info.prjFile.len > 0:
        var text = ""
        let bad = readSidecar(info.prjFile, MaxWktBytes, text)
        if bad.len == 0:
          geo = georeference(name, info.width, info.height, tags, worldText, some(text))
        else:
          sideNotes.add "The file " & info.prjFile.nameOf & " " & bad & ": it is not used."
    if not geo.ok:
      info.notes.add sideNotes
      info.refused geo.problem
      return
    when HaveCoords:
      if geo.facts.crs.isSome and geo.facts.crsFrom in {csPrj, csCitation}:
        let bad = systemProblem(geo.facts.crs.get.def)
        if bad.len > 0:
          # the library will not read it: the picture states no system
          sideNotes.add name & "'s coordinate system (" &
            (if geo.facts.crsFrom == csPrj: info.prjFile.nameOf else: "its citation") &
            ") is not used: " & bad
          geo.facts.crs = none(SourceCrs)
          geo.facts.crsFrom = csNone
    info.affine = geo.facts.affine
    info.positionFrom = geo.facts.positionFrom
    info.rasterType = geo.facts.rasterType
    info.crs = geo.facts.crs
    info.crsFrom = geo.facts.crsFrom
    info.said = geo.facts.said
    info.notes.add geo.facts.notes
    info.notes.add sideNotes
  finally:
    close(f)
  if cancelled.stopped:
    info.cancelled = true
    return
  let after = statOf(info.path, name)
  if after.problem.len > 0 or after.size != st.size or after.modified != st.modified:
    info.refused name & " changed while it was being read: open it again."
    return
  info.ok = true

proc openUnderlay*(path: string; cancelled: CancelCheck = nil): UnderlayInfo {.raises: [].} =
  ## What the picture file at `path` is: its size and levels, where it lies and in which
  ## system it says so, and what the user should be told. Reads the structure and the tags
  ## only, never a pixel. Never raises: `problem` says why a file cannot be used, and
  ## `cancelled` is set when `cancelled` said stop (nothing else is then true).
  result = UnderlayInfo(path: path, name: path.nameOf)
  try:
    result.openChecked(cancelled)
  except CatchableError as e:
    result.refused result.name & " cannot be read: " & e.whyText & "."
  if result.cancelled:
    result.ok = false
    result.problem = ""

# ------------------------------------------------------------------- preview --

proc previewFailed(why: string; changed = false): UnderlayPreview =
  UnderlayPreview(problem: why, changed: changed)

func sameStructure(info: UnderlayInfo; tf: TiffFile): bool =
  ## Whether the file's pictures are those `info` was made from.
  let pics = tf.images
  if pics.len != info.levels.len: return false
  for i, pic in pics:
    if pic.width != info.levels[i].width or pic.height != info.levels[i].height:
      return false
  pics[0].photometric == info.photometric and pics[0].bitsPerSample == info.bits and
    pics[0].alpha == info.alpha

proc emitRow(o: var seq[byte]; src: openArray[uint32]; at, orow, outW, factor, w, h: int) =
  ## Writes output row `orow` from the sums at `src[at ...]` (`outW` pixels of four).
  let ny = min((orow + 1) * factor, h) - orow * factor
  for ocol in 0 ..< outW:
    let n = uint32((min((ocol + 1) * factor, w) - ocol * factor) * ny)
    for c in 0 ..< 4:
      o[(orow * outW + ocol) * 4 + c] = byte((src[at + ocol * 4 + c] + n div 2) div n)

proc flushRows(sums: var seq[uint32]; winTop, hi: var int; upTo, outW, factor, w, h: int;
    o: var seq[byte]) =
  ## Writes the output rows `winTop ..< upTo` (those the sums hold) to `o` and moves the
  ## rows from `upTo` on, which are not done, to the top of the sums.
  let rowLen = outW * 4
  for orow in winTop ..< min(upTo, hi):
    emitRow(o, sums, (orow - winTop) * rowLen, orow, outW, factor, w, h)
  if upTo > winTop:
    let shift = upTo - winTop
    let keep = max(hi - upTo, 0)
    for i in 0 ..< keep * rowLen: sums[i] = sums[shift * rowLen + i]
    let used = max(hi - winTop, 0) * rowLen
    for i in keep * rowLen ..< used: sums[i] = 0
    winTop = upTo
    hi = max(hi, upTo)

proc addRows(dst: var seq[uint32]; rows: openArray[byte]; n, cols, ox, y0, factor, rowTop,
    rowLen, colLeft: int) =
  ## Adds `n` rows of `cols` RGBA pixels, whose first pixel is source pixel (`ox`, `y0`),
  ## into the sums `dst` of boxes of `factor`: `dst` holds output rows from `rowTop`, each
  ## `rowLen` numbers, from output column `colLeft`.
  for k in 0 ..< n:
    let at = ((y0 + k) div factor - rowTop) * rowLen
    var oc = ox div factor
    var rem = ox mod factor
    var s = k * cols * 4
    for x in 0 ..< cols:
      let d = at + (oc - colLeft) * 4
      dst[d] += uint32(rows[s])
      dst[d + 1] += uint32(rows[s + 1])
      dst[d + 2] += uint32(rows[s + 2])
      dst[d + 3] += uint32(rows[s + 3])
      s += 4
      inc rem
      if rem == factor:
        rem = 0
        inc oc

proc previewFromSource(info: UnderlayInfo; src: TiffSource; cancelled: CancelCheck;
    progress: Progress): UnderlayPreview =
  ## The preview of the picture in `src`, which must be the one `info` describes.
  let name = info.name
  var tf = TiffFile()
  var why = TiffRefusal()
  if not openTiff(src, name, tf, why):
    return previewFailed(why.text)
  if not info.sameStructure(tf):
    return previewFailed(name & " has changed since it was opened: its small copy was " &
      "not made.", changed = true)
  let level = tf.images.len - 1
  let img = tf.images[level]
  let w = img.width
  let h = img.height
  if int64(w) * int64(h) > MaxPreviewPixels:
    return previewFailed(name & " is too large for a small copy (" & $w & " x " & $h &
      " pixels and no smaller overview inside it): it is drawn from its pieces.")
  let factor = (max(w, h) + PreviewSide - 1) div PreviewSide
  let outW = (w + factor - 1) div factor
  let outH = (h + factor - 1) div factor
  result = UnderlayPreview(level: level, width: outW, height: outH, factor: factor,
    sourceWidth: w, sourceHeight: h, coveredWidth: outW * factor,
    coveredHeight: outH * factor)
  result.rgba = newSeq[byte](outW * outH * 4)
  let single = img.blocksAcross == 1
  let rowBytes = int(blockRowBytes(img))
  # Rows converted at a time: as many as 8 MiB of RGBA (and, uncompressed, of stored bytes)
  # allow, never fewer than one.
  let cols0 = min(img.blockWidth, w)
  var maxChunk = max(1, min(min(img.blockHeight, h), BandBytes div (cols0 * 4)))
  if img.compression == 1: maxChunk = max(1, min(maxChunk, BandBytes div max(rowBytes, 1)))
  # The sums: for blocks as wide as the picture the output rows of the rows in hand (the
  # finished ones are written at once); else those of one row of blocks. One more row holds
  # a box that two reads share.
  let sumRows = (if single: maxChunk else: min(img.blockHeight, h)) div factor + 2
  var sums = newSeq[uint32](sumRows * outW * 4)
  var winTop = 0 # the output row the sums start at
  var hi = 0 # one past the last output row that holds anything
  var bufs = PieceBuffers()
  bufs.setCacheBudget(0)
  var rows: seq[byte] = @[]
  var blk: seq[uint32] = @[] # the tile in hand, added up on the side (tiles side by side)
  var carry = newSeq[uint32](if single: outW * 4 else: 0)
  let total = img.blockCount
  var blockRow = -1
  for index in 0 ..< total:
    if cancelled.stopped:
      return UnderlayPreview(cancelled: true)
    let ox = (index mod img.blocksAcross) * img.blockWidth
    let oy = (index div img.blocksAcross) * img.blockHeight
    if index div img.blocksAcross != blockRow:
      blockRow = index div img.blocksAcross
      if oy div factor > winTop:
        flushRows(sums, winTop, hi, oy div factor, outW, factor, w, h, result.rgba)
    var loc = BlockLocation()
    var refused = TiffRefusal()
    var bad = ""
    if not blockLocation(tf, level, index, loc, refused):
      bad = "block " & $index & ": " & refused.reason
    elif loc.sparse:
      discard
    elif img.compression == 1 and loc.count < decodedBytes(img, index):
      bad = "block " & $index & ": the data is shorter than it should be"
    else:
      let cols = min(img.blockWidth, w - ox)
      let avail = min(blockRows(img, index), h - oy)
      let top = oy div factor
      let left = ox div factor
      let footRows = (oy + avail - 1) div factor - top + 1
      let footCols = (ox + cols - 1) div factor - left + 1
      let chunk = max(1, min(maxChunk, avail))
      if rows.len < chunk * cols * 4: rows.setLen(chunk * cols * 4)
      # What the strip shares with the one before, to put back if this one fails partway.
      let savedHi = hi
      let haveCarry = single and hi > winTop
      if haveCarry:
        for i in 0 ..< outW * 4: carry[i] = sums[i]
      if not single:
        if blk.len < footRows * footCols * 4: blk.setLen(footRows * footCols * 4)
        for i in 0 ..< footRows * footCols * 4: blk[i] = 0
      var r = 0
      while r < avail:
        if cancelled.stopped:
          return UnderlayPreview(cancelled: true)
        let n = min(chunk, avail - r)
        let got = readRows(tf, level, index, r, r + n, rows, bufs)
        if not got.ok:
          return previewFailed(name & " cannot be read: " & got.note & ".")
        if got.damaged > 0:
          bad = got.note
          if single and r > 0:
            # nothing of this strip is kept: what was written is cleared, and the box it
            # shared with the strip before is put back as it was
            let rowLen = outW * 4
            for orow in top ..< winTop:
              for i in orow * rowLen ..< (orow + 1) * rowLen: result.rgba[i] = 0
            for i in 0 ..< max(hi - winTop, 0) * rowLen: sums[i] = 0
            if winTop > top:
              if haveCarry: emitRow(result.rgba, carry, 0, top, outW, factor, w, h)
              hi = max(savedHi, winTop)
            elif haveCarry:
              for i in 0 ..< rowLen: sums[i] = carry[i]
              hi = savedHi
            else:
              hi = winTop
          r = avail
        else:
          if single:
            addRows(sums, rows, n, cols, ox, oy + r, factor, winTop, outW * 4, 0)
            hi = max(hi, (oy + r + n - 1) div factor + 1)
            if (oy + r + n) div factor > winTop:
              flushRows(sums, winTop, hi, (oy + r + n) div factor, outW, factor, w, h,
                result.rgba)
          else:
            addRows(blk, rows, n, cols, ox, oy + r, factor, top, footCols * 4, left)
          r += n
      if bad.len == 0 and not single:
        for rr in 0 ..< footRows:
          let at = (top + rr - winTop) * outW * 4 + left * 4
          for cc in 0 ..< footCols * 4: sums[at + cc] += blk[rr * footCols * 4 + cc]
        hi = max(hi, top + footRows)
    if bad.len > 0:
      inc result.damaged
      if result.note.len == 0: result.note = bad
    if progress != nil: progress(int64(index + 1), int64(total))
  flushRows(sums, winTop, hi, outH, outW, factor, w, h, result.rgba)
  result.ok = true

proc makePreview(info: UnderlayInfo; cancelled: CancelCheck; progress: Progress):
    UnderlayPreview =
  let name = info.name
  if not info.ok:
    return previewFailed(if info.problem.len > 0: info.problem
      else: name & " was not opened.")
  let st = statOf(info.path, name)
  if st.problem.len > 0:
    return previewFailed(st.problem)
  if not info.sameIdentity(st.size, st.modified):
    return previewFailed(name & " has changed since it was opened: its small copy was " &
      "not made.", changed = true)
  var f: File
  if not fs.open(f, info.path):
    return previewFailed(name & " cannot be opened.")
  try:
    result = previewFromSource(info, fileSource(f, info.path, st.size), cancelled, progress)
  finally:
    close(f)
  if not result.cancelled:
    let after = statOf(info.path, name)
    if after.problem.len > 0 or not info.sameIdentity(after.size, after.modified):
      result = previewFailed(name & " changed while its small copy was being made.",
        changed = true)

proc previewUnderlay*(info: UnderlayInfo; cancelled: CancelCheck = nil;
    progress: Progress = nil): UnderlayPreview {.raises: [].} =
  ## A small copy of the whole picture `info` describes, from its coarsest level, at most
  ## `PreviewSide` pixels on the longer side (see the module comment for what it covers,
  ## what it costs and when it is refused). The file must still be the one that was
  ## opened (`sameIdentity`, and the same pictures); when it is not, `changed` is set. Asks
  ## `cancelled` before each piece and tells `progress` after each. Never raises.
  try:
    result = makePreview(info, cancelled, progress)
  except CatchableError as e:
    result = previewFailed(info.name & " cannot be read: " & e.whyText & ".")

proc previewOfSource*(info: UnderlayInfo; src: TiffSource; cancelled: CancelCheck = nil;
    progress: Progress = nil): UnderlayPreview {.raises: [].} =
  ## `previewUnderlay` over bytes the caller holds (a test's counting source or memory):
  ## no file is looked at, so there is no identity to check.
  try:
    result = previewFromSource(info, src, cancelled, progress)
  except CatchableError as e:
    result = previewFailed(info.name & " cannot be read: " & e.whyText & ".")

# ----------------------------------------------------------------- placement --

func looksLikeDegrees(info: UnderlayInfo): bool =
  ## Every corner lies inside the longitudes and latitudes and the pixels are small.
  let t = info.affine
  let w = float64(info.width)
  let h = float64(info.height)
  for p in [t.apply(0.0, 0.0), t.apply(w, 0.0), t.apply(0.0, h), t.apply(w, h)]:
    if abs(p.x) > 360.0 or abs(p.y) > 90.0:
      return false
  sqrt(abs(t.determinant)) < MaxDegreePixel

proc mapIsProjected(map: CrsDef): bool =
  ## Whether the library says the map's system is not geographic; false when it cannot say.
  when HaveCoords:
    try:
      result = not crsFacts(map).geographic
    except CatchableError:
      result = false
  else:
    result = false

proc placeUnderlay*(info: UnderlayInfo; map: CrsDef; chosen = none(CrsDef);
    cancelled: CancelCheck = nil; lim = DefaultLimits; gridFolders: openArray[string] = []): Placement =
  ## Where the opened picture `info` lies in the map's system `map` (an empty `CrsDef` for
  ## a map with none): `pkDirect`, `pkMesh`, `pkRefused` (with the sentence) or
  ## `pkCancelled`. `chosen` is the system the user chose for the picture, which is used in
  ## place of the file's. A picture that names no system is taken to be in the map's
  ## (`report.assumed`), unless its numbers look like degrees and the map is projected: then
  ## it is refused until the user chooses one. A transform searches `gridFolders` in order.
  ## For a job thread.
  if info.cancelled:
    return Placement(kind: pkCancelled)
  if not info.ok:
    return Placement(kind: pkRefused, problem: info.problem)
  var src = CrsDef()
  if chosen.isSome: src = chosen.get
  elif info.crs.isSome: src = info.crs.get.def
  elif map.code.len + map.wkt.len > 0 and info.looksLikeDegrees and map.mapIsProjected:
    return Placement(kind: pkRefused, problem: info.name & "'s coordinates look like " &
      "degrees but name no datum: choose its system.")
  try:
    result = placePicture(info.name, info.width, info.height, info.affine, src, map,
      lim, cancelled, gridFolders)
  except CatchableError as e:
    result = Placement(kind: pkRefused, problem: info.name &
      " cannot be placed in the map's system: " & withoutDefinition(e.whyText))
  if result.kind == pkRefused:
    result.problem = withoutDefinition(result.problem)
