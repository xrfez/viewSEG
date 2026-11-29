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
## Seen to fail, each with its rule broken: the world file's extensions reversed
## (world_file_order); the `.prj` read although the keys state a system (system_from_keys_and_prj);
## the second stat left out of the open (changed_while_read); the preview taken from level 0
## (coarsest_level); the box average's rounding removed (box_average); the identity check left
## out of the preview (replaced_file); the check between pieces left out (cancel_in_preview);
## the degrees guard taken out (placement); a failed stat taken for no problem (refusals).

import std/[options, os, strutils, tempfiles, times]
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

proc main*() =
  faultyfs.install()
  dir = newFolder()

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

  block matrix_first:
    var p = flat(8, 6).placed(2.0, 2.0, 40.0, 90.0) # agrees with the matrix
    let m = [2.0, 0, 0, 40, 0, -2, 0, 90, 0, 0, 0, 0, 0, 0, 0, 1]
    p.extra.add doubleTag(34264, m, false)
    let info = openUnderlay(dir.save("m.tif", p))
    doAssert info.ok, info.problem
    doAssert info.positionFrom == psMatrix
    doAssert info.affine.a == 2.0 and info.affine.c == 40.0 and info.affine.f == 90.0

  block pixel_is_point:
    var keys = Utm14
    keys[11] = 2 # raster type: pixel is point
    let pic = flat(8, 6).placed(1.0, 1.0, 100.0, 200.0).keyed(keys)
    let info = openUnderlay(dir.save("pt.tif", pic))
    doAssert info.ok, info.problem
    doAssert info.rasterType == rtPoint
    doAssert near(info.affine.c, 99.5) and near(info.affine.f, 200.5)

  block world_file_alone:
    let path = dir.save("w.tif", flat(8, 6))
    writeFile(dir / "w.tfw", "2\n0\n0\n-2\n101\n199\n")
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    doAssert info.positionFrom == psWorldFile and info.worldFile == dir / "w.tfw"
    # C, F are the centre of the first pixel: the corner is half a pixel up and left
    doAssert near(info.affine.c, 100.0) and near(info.affine.f, 200.0)
    doAssert info.crs.isNone and info.crsFrom == csNone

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

  block system_from_keys_and_prj:
    let wkt = "PROJCS[\"Test\",GEOGCS[\"G\"]]"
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
    # none stated
    let none = dir.save("s.tif", flat(8, 6).placed)
    let c = openUnderlay(none)
    doAssert c.ok and c.crs.isNone and c.crsFrom == csNone and c.prjFile == ""
    # an empty `.prj` is a note, not a refusal
    writeFile(dir / "s.prj", "")
    let d = openUnderlay(none)
    doAssert d.ok and d.crs.isNone and d.notes.len > 0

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

  block truncated:
    let data = build(TiffSpec(pictures: @[flat(8, 6).placed.keyed])).data
    for cut in [3, 10, data.len div 2, data.len - 1]:
      writeBytes(dir / "cut.tif", data[0 ..< cut])
      let info = openUnderlay(dir / "cut.tif")
      doAssert not info.ok and not info.cancelled and info.problem.len > 0, $cut
      doAssert "cut.tif" in info.problem, info.problem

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

  block reads_the_structure_only:
    # 400 strips of 4 rows: 1600 rows, a block table of 400 entries, never read in full
    let path = dir.save("rows.tif", flat(16, 1600).placed.keyed)
    resetCounts()
    let info = openUnderlay(path)
    doAssert info.ok, info.problem
    let reads = calls(foRead, path)
    doAssert reads > 0 and reads < 40, "reads: " & $reads
    doAssert calls(foWrite, path) == 0

  block never_written:
    let path = dir.save("ro.tif", flat(2050, 6, rgb(1, 2, 3)).placed)
    let before = readFile(path)
    let t0 = getLastModificationTime(path)
    resetCounts()
    let info = openUnderlay(path)
    discard previewUnderlay(info)
    doAssert readFile(path) == before and getLastModificationTime(path) == t0
    doAssert calls(foWrite) == 0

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
          if stats == 2:
            try: writeFile(p, readFile(p) & "more")
            except IOError: discard)
    let info = openUnderlay(path)
    setFsHook(nil)
    faultyfs.install()
    doAssert not info.ok and "changed while it was being read" in info.problem, info.problem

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

  block box_edge_kept:
    # an odd side: the last column is a box of one pixel, the last row too
    let p = rgbPicture(2051, 3, 3, proc (x, y: int): array[3, int] =
      if x == 2050: rgb(9, 9, 9) elif y == 2: rgb(200, 0, 0) else: rgb(100, 0, 0))
    let pv = previewUnderlay(openUnderlay(dir.save("edge.tif", p.placed)))
    doAssert pv.ok and pv.factor == 2 and pv.width == 1026 and pv.height == 2
    doAssert pv.pixelOf(1025, 0) == [9, 9, 9, 255]
    doAssert pv.pixelOf(0, 0) == [100, 0, 0, 255]
    doAssert pv.pixelOf(0, 1) == [200, 0, 0, 255]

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

  block cancel_in_preview:
    let info = openUnderlay(dir.save("cp.tif", flat(2050, 7).placed))
    var total = 0
    doAssert previewUnderlay(info, cancelAfter(high(int), total)).ok
    doAssert total == 5, "one ask before each piece: " & $total
    for k in 0 ..< total:
      var seen = 0
      let pv = previewUnderlay(info, cancelAfter(k, seen))
      doAssert pv.cancelled and not pv.ok and pv.rgba.len == 0, "cancel at " & $k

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

  removeDir(dir)
  echo "tunderlayjobs: ok"

when isMainModule:
  main()
