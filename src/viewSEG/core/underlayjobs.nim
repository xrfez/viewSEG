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
##   pixels so the longer side is at most `PreviewSide`. Memory is the one piece in hand
##   and the result (at most 16 MiB), whatever the file claims. A picture with no
##   overviews is read at full size this way; a file that is not the one that was opened
##   (its identity differs) is not read.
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
      result.problem = name & " is a folder, not a picture file."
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
    if fs.fileExists(stem & x):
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
      info.refused geo.problem
      return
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

proc boxFilter(piece: openArray[byte]; pw, ph, x0, y0, factor: int; outW, outH: int;
    o: var seq[byte]) =
  ## Averages the piece `pw` x `ph`, whose top left is source pixel (`x0`, `y0`), in boxes of
  ## `factor` x `factor` into `o` (`outW` x `outH`). The piece starts on a box edge, and
  ## a box cut by the piece's far edge is the picture's edge: it is averaged as it is.
  for oy in y0 div factor ..< min(outH, (y0 + ph + factor - 1) div factor):
    for ox in x0 div factor ..< min(outW, (x0 + pw + factor - 1) div factor):
      let bx0 = ox * factor - x0
      let by0 = oy * factor - y0
      let bx1 = min(bx0 + factor, pw)
      let by1 = min(by0 + factor, ph)
      let n = (bx1 - bx0) * (by1 - by0)
      for c in 0 ..< 4:
        var sum = 0
        for y in by0 ..< by1:
          for x in bx0 ..< bx1:
            sum += int(piece[4 * (y * pw + x) + c])
        o[4 * (oy * outW + ox) + c] = byte((sum + n div 2) div n)

proc makePreview(info: UnderlayInfo; cancelled: CancelCheck; progress: Progress):
    UnderlayPreview =
  let name = info.name
  let st = statOf(info.path, name)
  if st.problem.len > 0:
    return previewFailed(st.problem)
  if not info.sameIdentity(st.size, st.modified):
    return previewFailed(name & " has changed since it was opened: its small copy was " &
      "not made.", changed = true)
  if not info.ok:
    return previewFailed(if info.problem.len > 0: info.problem
      else: name & " was not opened.")
  var f: File
  if not fs.open(f, info.path):
    return previewFailed(name & " cannot be opened.")
  try:
    var tf = TiffFile()
    var why = TiffRefusal()
    if not openTiff(fileSource(f, info.path, st.size), name, tf, why):
      return previewFailed(why.text)
    let level = tf.images.len - 1
    let w = tf.images[level].width
    let h = tf.images[level].height
    let factor = (max(w, h) + PreviewSide - 1) div PreviewSide
    let outW = (w + factor - 1) div factor
    let outH = (h + factor - 1) div factor
    # Pieces are whole boxes, as large as one piece may be.
    let side = (MaxPieceSide div factor) * factor
    result = UnderlayPreview(level: level, width: outW, height: outH, factor: factor)
    result.rgba = newSeq[byte](outW * outH * 4)
    var bufs = PieceBuffers()
    bufs.setCacheBudget(0)
    var piece = newSeq[byte](side * side * 4)
    let across = (w + side - 1) div side
    let total = int64(across) * int64((h + side - 1) div side)
    var done = 0'i64
    var y0 = 0
    while y0 < h:
      var x0 = 0
      while x0 < w:
        if cancelled.stopped:
          return UnderlayPreview(cancelled: true)
        let pw = min(side, w - x0)
        let ph = min(side, h - y0)
        let got = readPiece(tf, level, x0, y0, pw, ph, piece, bufs)
        if not got.ok:
          return previewFailed(name & " cannot be read: " & got.note & ".")
        if got.damaged > 0:
          result.damaged += got.damaged
          if result.note.len == 0: result.note = got.note
        boxFilter(piece, pw, ph, x0, y0, factor, outW, outH, result.rgba)
        inc done
        if progress != nil: progress(done, total)
        x0 += side
      y0 += side
  finally:
    close(f)
  let after = statOf(info.path, name)
  if after.problem.len > 0 or not info.sameIdentity(after.size, after.modified):
    return previewFailed(name & " changed while its small copy was being made.",
      changed = true)
  result.ok = true

proc previewUnderlay*(info: UnderlayInfo; cancelled: CancelCheck = nil;
    progress: Progress = nil): UnderlayPreview {.raises: [].} =
  ## A small copy of the whole picture `info` describes, from its coarsest level, at most
  ## `PreviewSide` pixels on the longer side. The file must still be the one that was
  ## opened (`sameIdentity`); when it is not, `changed` is set and nothing is read. Reads
  ## the pieces of the level one after another, asking `cancelled` before each; `progress`
  ## is told after each. Never raises.
  try:
    result = makePreview(info, cancelled, progress)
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
    cancelled: CancelCheck = nil; lim = DefaultLimits): Placement =
  ## Where the opened picture `info` lies in the map's system `map` (an empty `CrsDef` for
  ## a map with none): `pkDirect`, `pkMesh`, `pkRefused` (with the sentence) or
  ## `pkCancelled`. `chosen` is the system the user chose for the picture, which is used in
  ## place of the file's. A picture that names no system is taken to be in the map's
  ## (`report.assumed`), unless its numbers look like degrees and the map is projected: then
  ## it is refused until the user chooses one. For a job thread.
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
      lim, cancelled)
  except CatchableError as e:
    result = Placement(kind: pkRefused,
      problem: info.name & " cannot be placed in the map's system: " & e.whyText)
