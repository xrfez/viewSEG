## The open job, the preview job and the placement of a picture under the map
## (`core/underlayjobs`), on pictures the test writes into a folder it makes and removes
## (no private data):
##
## - each source of a picture's position and their order: the matrix before the scale and
##   tiepoint before a world file beside it (`.tfw` before `.tifw` before `.wld`, then in
##   capitals), a pixel that is a point, and the note when the tags and a world file disagree;
## - the system: from the GeoKeys, from a `.prj` only when the keys state none (a `.prj` beside
##   a picture whose keys state one is not even looked at), none stated;
## - each refusal as its sentence: no position, JPEG, geocentric, not a TIFF, missing, a
##   folder, empty, cut short, an absurd size, a file that changes while it is read;
## - the open reads the structure only (a picture of 400 strips takes a handful of reads),
##   and no job writes, replaces or removes the file;
## - the preview: the coarsest level's exact colours, boxes of whole pixels averaged exactly
##   with the picture's edge kept, bounded in size, progress, a file that is not the one
##   that was opened (a different size, or only a different time) is not read;
## - cancel at every check of the open and of the preview;
## - a drive that fails at the stat, the open and the read gives a sentence;
## - the placement: direct, no system on either side, taken to be in the map's, degrees
##   that name no datum refused, a mesh, a refused or a cancelled opening carried.
##
## Also: no file descriptor is left open by any block (Linux); the sidecar notes (a world file
## too large) are carried, also by a refusal; a pipe named as the picture or as a sidecar does
## not hold the open; the preview reads each stored byte about once and decodes each compressed
## block once (a counting source: uncompressed and deflate strips, one strip, tiles), refuses
## a level of over 2^32 pixels or with block rows too wide to hold, and answers a claim of
## sparse, short or absurd size at once; a preview is `changed` when the pictures differ
## though the size and time are the same, or when the file grows during it; it says which
## source pixels it covers; a `.prj` the library refuses states no system and the note never
## quotes the definition (a build with a coordinate library).
##
## Seen to fail, each with its rule broken: the world file's extensions reversed
## (world_file_order); the `.prj` read although the keys state a system (system_from_keys_and_prj);
## the second stat left out of the open (changed_while_read); the preview taken from level 0
## (coarsest_level); the box average's rounding removed (box_average); the identity check left
## out of the preview (replaced_file); the check between pieces left out (cancel_in_preview);
## the degrees guard taken out (placement); a failed stat taken for no problem (refusals);
## the preview's and the open's file never closed (the descriptor count); the sidecar notes
## dropped (sidecar_notes); the preview's second stat removed (file_grows_during_the_preview);
## the structure check removed; the pipe check removed; sparse pieces read all the same; the
## pixel limit removed; the block cache switched off (each_block_read_and_decoded_once); the
## library's refusal of a `.prj` ignored (system_from_keys_and_prj).

import std/[atomics, monotimes, options, os, posix, strutils, tempfiles, times]
import viewSEG/core/[coords, crsdef, geotiff, tiffread, underlayjobs, underlayplace]
import utils/[faultyfs, tiffwrite]

const
  Utm14 = [uint64 1, 1, 0, 3, 1024, 0, 1, 1, 1025, 0, 1, 1, 3072, 0, 1, 32614]
    ## a GeoKey directory: projected, pixel is area, EPSG:32614

var dir = ""
  ## the folder the test makes, and removes at its end

proc newFolder(): string =
  result = createTempDir("underlayjobs", "")

func rgb(r, g, b: int): array[3, int] = [r, g, b]

proc rgbPicture(w, h, rows: int; colour: proc (x, y: int): array[3, int]): PictureSpec =
  ## An RGB picture in strips of `rows` rows whose pixel (x, y) has `colour(x, y)`.
  result = picture(w, h, 8, 3, 2)
  result.rowsPerStrip = rows
  var y = 0
  while y < h:
    var data: seq[byte] = @[]
    for r in y ..< min(y + rows, h):
      for x in 0 ..< w:
        for v in colour(x, r): data.add byte(v)
    result.content.add data
    y += rows

proc flat(w, h: int; c = rgb(10, 20, 30)): PictureSpec =
  rgbPicture(w, h, 4, proc (x, y: int): array[3, int] = c)

proc placed(p: PictureSpec; sx = 1.0; sy = 1.0; tx = 1000.0; ty = 2000.0): PictureSpec =
  ## Adds the pixel scale and one tiepoint (pixel 0, 0 at tx, ty).
  result = p
  result.extra.add doubleTag(33550, [sx, sy, 0.0], false)
  result.extra.add doubleTag(33922, [0.0, 0.0, 0.0, tx, ty, 0.0], false)

proc keyed(p: PictureSpec; keys: openArray[uint64] = Utm14): PictureSpec =
  result = p
  result.extra.add intTag(34735, 3, keys, false)

proc writeBytes(path: string; data: seq[byte]) =
  var s = newString(data.len)
  for i, b in data: s[i] = char(b)
  writeFile(path, s)

proc save(dir, name: string; spec: TiffSpec): string =
  result = dir / name
  writeBytes(result, build(spec).data)

proc save(dir, name: string; p: PictureSpec): string =
  save(dir, name, TiffSpec(pictures: @[p]))

proc near(a, b: float64): bool = abs(a - b) < 1e-9

proc onWorker(body: proc () {.nimcall.}) =
  var th: Thread[proc () {.nimcall.}]
  createThread(th, proc (b: proc () {.nimcall.}) {.thread.} =
    {.cast(gcsafe).}:
      b(), body)
  joinThread(th)

proc cancelAfter(n: int; seen: var int): CancelCheck =
  ## A check that says stop from its `n`th ask on (0 from the first); `seen` counts asks.
  let counter = addr seen
  result = proc (): bool {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      result = counter[] >= n
      inc counter[]

proc pixelOf(pv: UnderlayPreview; x, y: int): array[4, int] =
  for c in 0 ..< 4: result[c] = int(pv.rgba[4 * (y * pv.width + x) + c])

proc fdCount(): int =
  ## Open file descriptors of this process (Linux); -1 elsewhere.
  when defined(linux):
    for _ in walkDir("/proc/self/fd"): inc result
  else:
    result = -1

type Counter = ref object
  reads: seq[(int64, int)]

proc counted(src: TiffSource; c: Counter): TiffSource =
  let inner = src.read
  TiffSource(size: src.size, read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    {.cast(gcsafe).}:
      c.reads.add (off, n)
    inner(off, n))

var
  baseFds = 0
  libraryWkt = ""
  fifoDone: Atomic[bool]
  fifoPath = ""
  fifoInfo: UnderlayInfo

template noLeak(label: string) =
  doAssert fdCount() == baseFds, "a file was left open by " & label

proc main*() =
  faultyfs.install()
  dir = newFolder()
  baseFds = fdCount()

  block position_from_scale_and_tiepoint:
    let path = dir.save("a.tif", flat(8, 6).placed(0.5, 0.5, 100.0, 200.0).keyed)
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    doAssert info.name == "a.tif" and info.width == 8 and info.height == 6
    doAssert info.levels.len == 1 and info.levels[0].width == 8
    doAssert info.positionFrom == psScaleTiepoint
    doAssert info.affine.a == 0.5 and info.affine.e == -0.5
    doAssert info.affine.c == 100.0 and info.affine.f == 200.0
    doAssert info.size == int64(getFileSize(path))
    doAssert info.photometric == pmRgb and info.bits == 8 and not info.needsPreview
    doAssert info.crs.isSome and info.crs.get.def.code == "EPSG:32614"
    doAssert info.crs.get.origin == coHeader and info.crsFrom == csCode
  noLeak "position_from_scale_and_tiepoint"

  block matrix_first:
    var p = flat(8, 6).placed(2.0, 2.0, 40.0, 90.0) # agrees with the matrix
    let m = [2.0, 0, 0, 40, 0, -2, 0, 90, 0, 0, 0, 0, 0, 0, 0, 1]
    p.extra.add doubleTag(34264, m, false)
    let info = openUnderlay(dir.save("m.tif", p))
    doAssert info.ok, info.problem
    doAssert info.positionFrom == psMatrix
    doAssert info.affine.a == 2.0 and info.affine.c == 40.0 and info.affine.f == 90.0
  noLeak "matrix_first"

  block pixel_is_point:
    var keys = Utm14
    keys[11] = 2 # raster type: pixel is point
    let pic = flat(8, 6).placed(1.0, 1.0, 100.0, 200.0).keyed(keys)
    let info = openUnderlay(dir.save("pt.tif", pic))
    doAssert info.ok, info.problem
    doAssert info.rasterType == rtPoint
    doAssert near(info.affine.c, 99.5) and near(info.affine.f, 200.5)
  noLeak "pixel_is_point"

  block world_file_alone:
    let path = dir.save("w.tif", flat(8, 6))
    writeFile(dir / "w.tfw", "2\n0\n0\n-2\n101\n199\n")
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    doAssert info.positionFrom == psWorldFile and info.worldFile == dir / "w.tfw"
    # C, F are the centre of the first pixel: the corner is half a pixel up and left
    doAssert near(info.affine.c, 100.0) and near(info.affine.f, 200.0)
    doAssert info.crs.isNone and info.crsFrom == csNone
  noLeak "world_file_alone"

  block world_file_order:
    let path = dir.save("o.tif", flat(8, 6))
    writeFile(dir / "o.wld", "1\n0\n0\n-1\n3\n3\n")
    writeFile(dir / "o.tifw", "1\n0\n0\n-1\n2\n2\n")
    doAssert openUnderlay(path).worldFile == dir / "o.tifw"
    writeFile(dir / "o.tfw", "1\n0\n0\n-1\n1\n1\n")
    let info = openUnderlay(path)
    doAssert info.worldFile == dir / "o.tfw" and near(info.affine.c, 0.5)
    removeFile(dir / "o.tfw")
    removeFile(dir / "o.tifw")
    doAssert openUnderlay(path).worldFile == dir / "o.wld"
    removeFile(dir / "o.wld")
    writeFile(dir / "o.WLD", "1\n0\n0\n-1\n3\n3\n")
    when defined(linux):
      doAssert openUnderlay(path).worldFile == dir / "o.WLD"
  noLeak "world_file_order"

  block tags_win_over_a_world_file:
    let path = dir.save("d.tif", flat(8, 6).placed(1.0, 1.0, 100.0, 200.0))
    writeFile(dir / "d.tfw", "1\n0\n0\n-1\n500\n500\n")
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    doAssert info.positionFrom == psScaleTiepoint and info.affine.c == 100.0
    var said = false
    for n in info.notes:
      if "world file" in n and "tags are used" in n: said = true
    doAssert said, $info.notes
  noLeak "tags_win_over_a_world_file"

  block system_from_keys_and_prj:
    var wkt = "PROJCS[\"Test\",GEOGCS[\"G\"]]"
    when HaveCoords:
      # a system the library reads
      onWorker(proc () {.nimcall.} = libraryWkt = crsWkt(CrsDef(code: "EPSG:32614")))
      wkt = libraryWkt
    # a `.prj` beside a picture whose keys state a system is not looked at
    let keyed = dir.save("k.tif", flat(8, 6).placed.keyed)
    writeFile(dir / "k.prj", wkt)
    let a = openUnderlay(keyed)
    doAssert a.crsFrom == csCode and a.prjFile == "", "prj only when needed"
    # with no keys it is the system
    let bare = dir.save("n.tif", flat(8, 6).placed)
    writeFile(dir / "n.prj", wkt)
    let b = openUnderlay(bare)
    doAssert b.ok, b.problem
    doAssert b.crsFrom == csPrj and b.prjFile == dir / "n.prj"
    doAssert b.crs.get.def.custom and b.crs.get.def.wkt == wkt
    when HaveCoords:
      # a `.prj` the library refuses: the system is not stated, the note says why in the
      # library's words and never quotes the definition
      let nonsense = "PROJCS[\"nonsense_marker\",GEOGCS[\"x\"]]"
      let odd = dir.save("odd.tif", flat(8, 6).placed)
      writeFile(dir / "odd.prj", nonsense)
      let o = openUnderlay(odd)
      doAssert o.ok and o.crs.isNone and o.crsFrom == csNone, "a refused prj states no system"
      var said = false
      for n in o.notes:
        if "odd.prj" in n and "not used" in n: said = true
        doAssert "nonsense_marker" notin n and "GEOGCS" notin n, n
        doAssert n.len < 400, n
      doAssert said, $o.notes
    # none stated
    let none = dir.save("s.tif", flat(8, 6).placed)
    let c = openUnderlay(none)
    doAssert c.ok and c.crs.isNone and c.crsFrom == csNone and c.prjFile == ""
    # an empty `.prj` is a note, not a refusal
    writeFile(dir / "s.prj", "")
    let d = openUnderlay(none)
    doAssert d.ok and d.crs.isNone and d.notes.len > 0
  noLeak "system_from_keys_and_prj"

  block overviews_and_preview_need:
    let full = flat(64, 48)
    var small = flat(32, 24)
    small.subfile = 1
    let info = openUnderlay(dir.save("ov.tif", TiffSpec(pictures: @[full.placed, small])))
    doAssert info.ok, info.problem
    doAssert info.levels.len == 2 and info.levels[1].width == 32 and info.levels[1].height == 24
    doAssert not info.needsPreview
    let big = openUnderlay(dir.save("big.tif", flat(4100, 8).placed))
    doAssert big.ok and big.needsPreview
  noLeak "overviews_and_preview_need"

  block refusals:
    doAssert openUnderlay(dir.save("np.tif", flat(8, 6))).problem ==
      noPlace("np.tif")
    var jpeg = flat(8, 6).placed
    jpeg.compression = 7
    let j = openUnderlay(dir.save("j.tif", jpeg))
    doAssert not j.ok and "JPEG" in j.problem and "j.tif" in j.problem, j.problem
    doAssert j.size > 0, "the identity is given for a refused file"
    var geocentric = Utm14
    geocentric[7] = 3
    let g = openUnderlay(dir.save("gc.tif", flat(8, 6).placed.keyed(geocentric)))
    doAssert not g.ok and g.problem.len > 0 and "gc.tif" in g.problem, g.problem
    writeFile(dir / "text.tif", "this is not a picture at all")
    let t = openUnderlay(dir / "text.tif")
    doAssert not t.ok and "is not a TIFF file" in t.problem, t.problem
    let missing = openUnderlay(dir / "nothing.tif")
    doAssert not missing.ok and missing.problem == "nothing.tif is not found."
    doAssert openUnderlay(dir).problem.endsWith("is a folder, not a picture file.")
    writeFile(dir / "empty.tif", "")
    let e = openUnderlay(dir / "empty.tif")
    doAssert not e.ok and e.problem.len > 0 and "empty.tif" in e.problem, e.problem
  noLeak "refusals"

  block truncated:
    let data = build(TiffSpec(pictures: @[flat(8, 6).placed.keyed])).data
    for cut in [3, 10, data.len div 2, data.len - 1]:
      writeBytes(dir / "cut.tif", data[0 ..< cut])
      let info = openUnderlay(dir / "cut.tif")
      doAssert not info.ok and not info.cancelled and info.problem.len > 0, $cut
      doAssert "cut.tif" in info.problem, info.problem
  noLeak "truncated"

  block an_absurd_size:
    var m = build(TiffSpec(pictures: @[flat(8, 6).placed]))
    m.setEntryValue(0, 256, 2_000_000_000)
    writeBytes(dir / "huge.tif", m.data)
    let info = openUnderlay(dir / "huge.tif")
    doAssert not info.ok and info.problem.len > 0, "a claim of 2 billion pixels is refused"
    m.setEntryValue(0, 256, 1_000_000)
    writeBytes(dir / "wide.tif", m.data)
    # a strip that claims a million columns is not read whole: the preview is bounded and the
    # pieces that the file does not hold are transparent and counted
    let wide = openUnderlay(dir / "wide.tif")
    doAssert wide.ok, wide.problem
    let pv = previewUnderlay(wide)
    doAssert pv.ok and pv.rgba.len <= MaxPreviewBytes and pv.damaged > 0 and pv.note.len > 0
    doAssert pv.width <= PreviewSide and pv.height <= PreviewSide
  noLeak "an_absurd_size"

  block reads_the_structure_only:
    # 400 strips of 4 rows: 1600 rows, a block table of 400 entries, never read in full
    let path = dir.save("rows.tif", flat(16, 1600).placed.keyed)
    resetCounts()
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    let reads = calls(foRead, path)
    doAssert reads > 0 and reads < 40, "reads: " & $reads
    doAssert calls(foWrite, path) == 0
  noLeak "reads_the_structure_only"

  block never_written:
    let path = dir.save("ro.tif", flat(2050, 6, rgb(1, 2, 3)).placed)
    let before = readFile(path)
    let t0 = getLastModificationTime(path)
    resetCounts()
    let info = openUnderlay(path)
    discard previewUnderlay(info)
    doAssert readFile(path) == before and getLastModificationTime(path) == t0
    doAssert calls(foWrite) == 0
  noLeak "never_written"

  block changed_while_read:
    # the second look at the file's size finds another file
    let path = dir.save("ch.tif", flat(8, 6).placed)
    var stats {.global.} = 0
    var target {.global.} = ""
    stats = 0
    target = path
    setFsHook(proc (op: FsOp; p: string) {.nimcall, gcsafe, raises: [OSError].} =
      {.cast(gcsafe).}:
        if op == foStat and p == target:
          inc stats
          if stats == 3:
            try: writeFile(p, readFile(p) & "more")
            except IOError: discard)
    let info = openUnderlay(path)
    setFsHook(nil)
    faultyfs.install()
    doAssert not info.ok and "changed while it was being read" in info.problem, info.problem
  noLeak "changed_while_read"

  block coarsest_level:
    var full = flat(64, 48, rgb(11, 11, 11))
    var small = flat(32, 24, rgb(77, 88, 99))
    small.subfile = 1
    let info = openUnderlay(dir.save("lv.tif", TiffSpec(pictures: @[full.placed, small])))
    let pv = previewUnderlay(info)
    doAssert pv.ok, pv.problem
    doAssert pv.level == 1 and pv.width == 32 and pv.height == 24 and pv.factor == 1
    doAssert pv.rgba.len == 32 * 24 * 4
    doAssert pv.pixelOf(0, 0) == [77, 88, 99, 255] and pv.pixelOf(31, 23) == [77, 88, 99, 255]
  noLeak "coarsest_level"

  block box_average:
    # 2050 wide: boxes of 2 x 2; columns alternate (0, 0, 0) and (101, 201, 51), so the
    # averages end in a half
    let p = rgbPicture(2050, 7, 2, proc (x, y: int): array[3, int] =
      if x mod 2 == 0: rgb(0, 0, 0) else: rgb(101, 201, 51))
    let info = openUnderlay(dir.save("box.tif", p.placed))
    doAssert info.ok and info.needsPreview == false
    let pv = previewUnderlay(info)
    doAssert pv.ok, pv.problem
    doAssert pv.factor == 2 and pv.width == 1025 and pv.height == 4
    doAssert pv.rgba.len <= MaxPreviewBytes
    doAssert pv.pixelOf(0, 0) == [51, 101, 26, 255], $pv.pixelOf(0, 0)
    doAssert pv.pixelOf(1024, 3) == [51, 101, 26, 255]
    doAssert pv.pixelOf(1000, 1) == [51, 101, 26, 255]
  noLeak "box_average"

  block box_edge_kept:
    # an odd side: the last column is a box of one pixel, the last row too
    let p = rgbPicture(2051, 3, 3, proc (x, y: int): array[3, int] =
      if x == 2050: rgb(9, 9, 9) elif y == 2: rgb(200, 0, 0) else: rgb(100, 0, 0))
    let pv = previewUnderlay(openUnderlay(dir.save("edge.tif", p.placed)))
    doAssert pv.ok and pv.factor == 2 and pv.width == 1026 and pv.height == 2
    doAssert pv.pixelOf(1025, 0) == [9, 9, 9, 255]
    doAssert pv.pixelOf(0, 0) == [100, 0, 0, 255]
    doAssert pv.pixelOf(0, 1) == [200, 0, 0, 255]
  noLeak "box_edge_kept"

  block preview_progress:
    let p = flat(2050, 7)
    let info = openUnderlay(dir.save("prog.tif", p.placed))
    var log {.global.}: seq[(int64, int64)]
    log = @[]
    let pv = previewUnderlay(info, nil, proc (done, total: int64) {.gcsafe, raises: [].} =
      {.cast(gcsafe).}:
        log.add (done, total))
    doAssert pv.ok, pv.problem
    doAssert log.len == 5 and log[^1] == (5'i64, 5'i64) and log[0] == (1'i64, 5'i64), $log
  noLeak "preview_progress"

  block replaced_file:
    let path = dir.save("rep.tif", flat(2050, 6).placed)
    let info = openUnderlay(path)
    doAssert info.ok
    resetCounts()
    # another size
    writeBytes(path, build(TiffSpec(pictures: @[flat(2050, 8).placed])).data)
    var pv = previewUnderlay(info)
    doAssert not pv.ok and pv.changed and "has changed since it was opened" in pv.problem
    doAssert calls(foRead, path) == 0, "a file that is not the one opened is not read"
    # the same bytes written back with another time
    writeBytes(path, build(TiffSpec(pictures: @[flat(2050, 6).placed])).data)
    setLastModificationTime(path, info.modified + initDuration(seconds = 30))
    pv = previewUnderlay(info)
    doAssert not pv.ok and pv.changed, "a file with another time is not the one opened"
    let now = openUnderlay(path)
    doAssert not info.sameIdentity(now) and now.sameIdentity(now)
  noLeak "replaced_file"

  block cancel_in_open:
    let path = dir.save("co.tif", flat(8, 6).placed.keyed)
    writeFile(dir / "co.tfw", "1\n0\n0\n-1\n2\n2\n")
    var total = 0
    var free = cancelAfter(high(int), total)
    doAssert openUnderlay(path, free).ok
    doAssert total >= 4, "the open asks between its phases: " & $total
    for k in 0 ..< total:
      var seen = 0
      resetCounts()
      let info = openUnderlay(path, cancelAfter(k, seen))
      doAssert info.cancelled and not info.ok and info.problem == "", "cancel at " & $k
    var none = 0
    resetCounts()
    doAssert openUnderlay(path, cancelAfter(0, none)).cancelled
    doAssert calls(foOpen, path) == 0 and calls(foRead, path) == 0,
      "stopped before the first, nothing was read"
    removeFile(dir / "co.tfw")
  noLeak "cancel_in_open"

  block cancel_in_preview:
    let info = openUnderlay(dir.save("cp.tif", flat(2050, 7).placed))
    var total = 0
    doAssert previewUnderlay(info, cancelAfter(high(int), total)).ok
    doAssert total == 5, "one ask before each piece: " & $total
    for k in 0 ..< total:
      var seen = 0
      let pv = previewUnderlay(info, cancelAfter(k, seen))
      doAssert pv.cancelled and not pv.ok and pv.rgba.len == 0, "cancel at " & $k
  noLeak "cancel_in_preview"

  block drive_fails:
    let path = dir.save("fail.tif", flat(8, 6).placed.keyed)
    let good = openUnderlay(path)
    doAssert good.ok
    for op in [foStat, foOpen, foRead]:
      fault(dir, fkFail, {op})
      let info = openUnderlay(path)
      doAssert not info.ok and not info.cancelled and info.problem.len > 0, $op
      doAssert "fail.tif" in info.problem, info.problem
      let pv = previewUnderlay(good)
      doAssert not pv.ok and pv.problem.len > 0, $op
      fault(dir, fkNone)
    doAssert openUnderlay(path).ok
  noLeak "drive_fails"

  block placement:
    proc body() {.nimcall.} =
      let utm = CrsDef(code: "EPSG:32614")
      let info = openUnderlay(dir / "a.tif")
      doAssert info.ok
      # the same system: the picture's own affine
      var pl = placeUnderlay(info, utm)
      doAssert pl.kind == pkDirect and pl.affine == info.affine
      doAssert pl.bounds.west == 100.0 and pl.bounds.north == 200.0
      # a map with no system: drawn as given
      pl = placeUnderlay(info, CrsDef())
      doAssert pl.kind == pkDirect and pl.report.noTarget
      # a picture with no system is taken to be in the map's
      let free = openUnderlay(dir / "s.tif")
      pl = placeUnderlay(free, utm)
      doAssert pl.kind == pkDirect and pl.report.assumed
      # the system the user chose is used in place of none
      pl = placeUnderlay(free, utm, some(CrsDef(code: "EPSG:32614")))
      doAssert pl.kind == pkDirect and not pl.report.assumed
      # a refused or a cancelled opening is carried
      pl = placeUnderlay(openUnderlay(dir / "nothing.tif"), utm)
      doAssert pl.kind == pkRefused and pl.problem == "nothing.tif is not found."
      var seen = 0
      pl = placeUnderlay(openUnderlay(dir / "a.tif", cancelAfter(0, seen)), utm)
      doAssert pl.kind == pkCancelled
      when HaveCoords:
        # another system: a mesh
        pl = placeUnderlay(info, CrsDef(code: "EPSG:32615"))
        doAssert pl.kind == pkMesh and pl.withinBound and pl.mesh.cols >= 2
        # the map stops it
        seen = 0
        pl = placeUnderlay(info, CrsDef(code: "EPSG:32615"), cancelled = cancelAfter(0, seen))
        doAssert pl.kind == pkCancelled
        # degrees that name no datum, in a projected map
        let degPicture = flat(100, 100).placed(0.001, 0.001, -97.0, 30.0)
        let deg = openUnderlay(dir.save("deg.tif", degPicture))
        doAssert deg.ok and deg.crs.isNone
        pl = placeUnderlay(deg, utm)
        doAssert pl.kind == pkRefused and "look like degrees" in pl.problem,
          "degrees: " & pl.problem
        # but in a geographic map they are taken to be in it
        pl = placeUnderlay(deg, CrsDef(code: "EPSG:4326"))
        doAssert pl.kind == pkDirect and pl.report.assumed
        # and the user's choice lifts the refusal
        pl = placeUnderlay(deg, utm, some(CrsDef(code: "EPSG:4326")))
        doAssert pl.kind == pkMesh or pl.kind == pkRefused and "look like" notin pl.problem
    onWorker(body)
  noLeak "placement"

  block sidecar_notes:
    # a world file that is too large is a note, beside tags that place the picture
    let path = dir.save("big.tif", flat(8, 6).placed)
    writeFile(dir / "big.tfw", repeat("1\n", 3000))
    let info = openUnderlay(path)
    doAssert info.ok and info.positionFrom == psScaleTiepoint
    var said = false
    for n in info.notes:
      if "world file" in n and "larger than" in n and "not used" in n: said = true
    doAssert said, $info.notes
    # and it travels with the refusal when nothing else places the picture
    let bare = dir.save("bare.tif", flat(8, 6))
    writeFile(dir / "bare.tfw", repeat("1\n", 3000))
    let r = openUnderlay(bare)
    doAssert not r.ok and r.problem == noPlace("bare.tif"), r.problem
    said = false
    for n in r.notes:
      if "world file" in n and "larger than" in n: said = true
    doAssert said, "the refusal carries the sidecar's note: " & $r.notes
  noLeak "sidecar_notes"

  block not_an_ordinary_file:
    when defined(linux):
      # a pipe holds a reader until a writer comes: the open must not wait for it
      removeFile(dir / "pipe.tif")
      doAssert mkfifo(cstring(dir / "pipe.tif"), 0o600) == 0
      fifoPath = dir / "pipe.tif"
      fifoDone.store(false)
      var th: Thread[void]
      createThread(th, proc () {.thread.} =
        {.cast(gcsafe).}:
          fifoInfo = openUnderlay(fifoPath)
          fifoDone.store(true))
      let t0 = getMonoTime()
      while not fifoDone.load and (getMonoTime() - t0).inSeconds < 10: sleep 20
      doAssert fifoDone.load, "the open of a pipe did not return"
      joinThread(th)
      doAssert not fifoInfo.ok and "is not an ordinary file" in fifoInfo.problem,
        fifoInfo.problem
      # a pipe named as a sidecar is not looked at
      let path = dir.save("sc.tif", flat(8, 6).placed)
      doAssert mkfifo(cstring(dir / "sc.tfw"), 0o600) == 0
      doAssert mkfifo(cstring(dir / "sc.prj"), 0o600) == 0
      fifoPath = path
      fifoDone.store(false)
      var th2: Thread[void]
      createThread(th2, proc () {.thread.} =
        {.cast(gcsafe).}:
          fifoInfo = openUnderlay(fifoPath)
          fifoDone.store(true))
      let t1 = getMonoTime()
      while not fifoDone.load and (getMonoTime() - t1).inSeconds < 10: sleep 20
      doAssert fifoDone.load, "the open beside a pipe did not return"
      joinThread(th2)
      doAssert fifoInfo.ok and fifoInfo.worldFile == "" and fifoInfo.prjFile == "",
        fifoInfo.problem
  noLeak "not_an_ordinary_file"

  block structure_changed_with_the_same_size_and_time:
    # 3000 x 8 replaced by 6000 x 4: as many bytes, the time put back
    let path = dir / "bl.tif"
    let t = fromUnix(1_700_000_000)
    proc flatRows(w, h: int; v: byte): PictureSpec =
      result = picture(w, h, 8, 3, 2).placed
      result.rowsPerStrip = h
      result.content = @[newSeq[byte](3 * w * h)]
      for i in 0 ..< result.content[0].len: result.content[0][i] = v
    writeBytes(path, build(TiffSpec(pictures: @[flatRows(3000, 8, 10)])).data)
    setLastModificationTime(path, t)
    let info = openUnderlay(path)
    doAssert info.ok
    writeBytes(path, build(TiffSpec(pictures: @[flatRows(6000, 4, 99)])).data)
    setLastModificationTime(path, t)
    doAssert getFileSize(path) == info.size and getLastModificationTime(path) == info.modified
    var pv = previewUnderlay(info)
    doAssert not pv.ok and pv.changed, "another picture of the same size and time"
    # the blind spot: the same pictures with other pixels cannot be told by their identity
    writeBytes(path, build(TiffSpec(pictures: @[flatRows(3000, 8, 200)])).data)
    setLastModificationTime(path, t)
    pv = previewUnderlay(info)
    doAssert pv.ok and not pv.changed
  noLeak "structure_changed_with_the_same_size_and_time"

  block file_grows_during_the_preview:
    let path = dir.save("grow.tif", flat(2050, 6).placed)
    let info = openUnderlay(path)
    doAssert info.ok
    var stats {.global.} = 0
    var target {.global.} = ""
    stats = 0
    target = path
    setFsHook(proc (op: FsOp; p: string) {.nimcall, gcsafe, raises: [OSError].} =
      {.cast(gcsafe).}:
        if op == foStat and p == target:
          inc stats
          # the preview stats the file twice (the kind and the size), reads, and stats again
          if stats == 3:
            try: writeFile(p, readFile(p) & "more")
            except IOError: discard)
    let pv = previewUnderlay(info)
    setFsHook(nil)
    faultyfs.install()
    doAssert not pv.ok and pv.changed and "changed while its small copy" in pv.problem,
      pv.problem
  noLeak "file_grows_during_the_preview"

  block each_block_read_and_decoded_once:
    # 2600 x 1100 RGB, a preview in boxes of 2: pieces of 512, five columns and three bands
    proc run(name: string; p: PictureSpec; wantReads: bool) =
      var q = p.placed
      let m = build(TiffSpec(pictures: @[q]))
      let c = Counter()
      var info = UnderlayInfo(ok: true, name: name, width: q.width, height: q.height,
        levels: @[LevelSize(width: q.width, height: q.height)], photometric: pmRgb, bits: 8)
      let pv = previewOfSource(info, counted(memorySource(m.data), c))
      doAssert pv.ok, name & ": " & pv.problem
      doAssert pv.width == (q.width + 1) div 2
      let first = m.blockAt[0][0]
      let last = m.blockAt[0][^1] + m.blockLen[0][^1]
      var bytes = 0
      var perBlock = newSeq[int](m.blockAt[0].len)
      for (off, n) in c.reads:
        if off >= int64(first) and off < int64(last):
          bytes += n
          for i, at in m.blockAt[0]:
            if off == int64(at): inc perBlock[i]
      var stored = 0
      for n in m.blockLen[0]: stored += n
      doAssert bytes * 10 <= stored * 11, name & ": " & $bytes & " bytes read of " & $stored
      doAssert bytes >= stored div 2, name & ": the picture was read"
      if wantReads:
        for i, n in perBlock:
          doAssert n == 1, name & ": block " & $i & " read " & $n & " times"
    var a = picture(2600, 1100, 8, 3, 2)
    a.rowsPerStrip = 1100
    run("uncompressed, one strip", a, false)
    var b = picture(2600, 1100, 8, 3, 2)
    b.rowsPerStrip = 16
    run("uncompressed, strips of 16 rows", b, false)
    var d = picture(2600, 1100, 8, 3, 2)
    d.rowsPerStrip = 16
    d.compression = 8
    d.encode = true
    d.deflateKind = 2
    run("deflate, strips of 16 rows", d, true)
    var e = picture(2600, 1100, 8, 3, 2)
    e.rowsPerStrip = 1100
    e.compression = 8
    e.encode = true
    e.deflateKind = 2
    run("deflate, one strip", e, true)
    var f = tiledPicture(2600, 1100, 256, 8, 3, 2)
    f.compression = 8
    f.encode = true
    f.deflateKind = 2
    run("deflate, tiles of 256", f, true)
    var g = tiledPicture(2600, 1100, 256, 8, 3, 2)
    run("uncompressed, tiles of 256", g, false)
  noLeak "each_block_read_and_decoded_once"

  block absurd_claims_answer_at_once:
    proc claim(name: string; p: PictureSpec): (UnderlayPreview, float) =
      let path = dir.save(name, p.placed)
      let info = openUnderlay(path)
      doAssert info.ok, info.problem
      let t0 = getMonoTime()
      result[0] = previewUnderlay(info)
      result[1] = float(inMilliseconds(getMonoTime() - t0)) / 1000.0
    # 2^31 pixels, every tile sparse: a look at the blocks and nothing else
    var sparse = tiledPicture(1048576, 2048, 4096, 8, 1, 1)
    for i in 0 ..< 256 * 1: sparse.sparse.add i
    var (pv, secs) = claim("sparse.tif", sparse)
    doAssert pv.ok and pv.damaged == 0 and secs < 1.0, $secs & " " & pv.problem
    doAssert pv.sourceWidth == 1048576 and pv.coveredWidth == pv.width * pv.factor
    doAssert pv.pixelOf(10, 2) == [0, 0, 0, 0]
    # more than 2^32 pixels is not read for a small copy
    var huge = tiledPicture(1048576, 8192, 4096, 8, 1, 1)
    for i in 0 ..< 256 * 2: huge.sparse.add i
    (pv, secs) = claim("huge.tif", huge)
    doAssert not pv.ok and "too large for a small copy" in pv.problem and secs < 1.0, pv.problem
    # 2^32 pixels in one strip of which 3 bytes are stored: every piece is short
    var shorts = picture(1048576, 4096, 8, 1, 1)
    shorts.rowsPerStrip = 4096
    shorts.overrides = @[(0, @[1'u8, 2, 3])]
    (pv, secs) = claim("short.tif", shorts)
    doAssert pv.ok and pv.damaged > 0 and "shorter" in pv.note and secs < 1.0,
      $secs & " " & pv.problem
    # compressed rows a million pixels wide cannot be held a band at a time
    var wide = picture(1048576, 1000, 8, 3, 2)
    wide.rowsPerStrip = 1
    wide.compression = 8
    for i in 0 ..< 1000: wide.sparse.add i
    (pv, secs) = claim("wide.tif", wide)
    doAssert not pv.ok and "too wide" in pv.problem and secs < 1.0, pv.problem
  noLeak "absurd_claims_answer_at_once"

  block preview_covers_whole_boxes:
    let pv = previewUnderlay(openUnderlay(dir.save("cover.tif", flat(2051, 3).placed)))
    doAssert pv.ok and pv.factor == 2 and pv.width == 1026 and pv.height == 2
    doAssert pv.sourceWidth == 2051 and pv.sourceHeight == 3
    doAssert pv.coveredWidth == 2052 and pv.coveredHeight == 4
  noLeak "preview_covers_whole_boxes"

  removeDir(dir)
  echo "tunderlayjobs: ok"

when isMainModule:
  main()
