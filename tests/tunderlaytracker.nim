## The piece tracker (`core/underlaytracker`) over a real reader thread, on synthetic
## pictures the test writes into a folder it makes and removes. A fake GPU layer applies the
## commands (it checks that nothing is dropped that is not held and that every mesh is a
## grid), and the time the tracker is given is the test's own:
##
## - pan and zoom sequences (out, in, back) upload each piece exactly once;
## - an unchanged list makes no `want`; a view that moves makes one a frame;
## - a piece the caller lost is asked for once, in one `want`;
## - a damaged piece is shown, and asked for again at most once in `retryEvery`;
## - a changed file drops every piece and the preview, says so once, and asks for nothing
##   more until it is given again with its new identity;
## - an origin change gives every resident mesh and the preview's again, and the reader
##   reads no pixel (the file's reads are counted);
## - the budget: the pieces over it go, never a wanted one, the coarse ones last while the
##   fine ones have not arrived, and an evicted piece comes back when wanted again;
## - a picture hidden for a minute gives up the reader and its pieces, and is read again;
## - a mesh placement waits for its index (built on a thread) and has its meshes made;
## - a stuck read: "the drive does not answer" once, and `close` returns within its
##   deadline; the queue holds at most its bound.
##
## Seen to fail, each with its rule broken: the list sent on every frame (no_want_when_
## unchanged); the tail of the list left out (pan_and_zoom_once_each); a lost piece not
## named in `again` (lost_piece_asked_once); the retry time ignored (damaged_retry_limited);
## the pieces kept when the file changed (changed_file); the meshes not given again at an
## origin change (origin_change); the wanted flag ignored in the eviction (budget_eviction);
## the coarse pieces not held while the fine ones come (coarse_under_fine); an evicted
## piece not named in `again` (evicted_piece_is_asked_for_at_once); the hidden drop left out
## (hidden_pictures).

import std/[monotimes, os, sets, strutils, tables, tempfiles, times]
import viewSEG/core/[threads, underlayjobs, underlayreader, underlaytracker]
from viewSEG/core/underlaytiles import PieceKey, PieceMesh, PieceSide
import utils/[faultyfs, tiffwrite]

const Step = 5 ## ms between looks

var dir = ""

type
  Cell = tuple[picture, level, col, row: int]

  Fake = object
    ## What the GPU layer would hold, and everything it was told.
    held: HashSet[Cell]
    log: seq[UnderlayCommand]
    strictWanted: bool ## a drop must not name a wanted piece (the tracker is checked)

func `==`(a, b: PieceKey): bool =
  a.level == b.level and a.col == b.col and a.row == b.row

func key(level, col, row: int): PieceKey =
  PieceKey(level: level, col: col, row: row)

func cellOf(c: UnderlayCommand): Cell =
  (c.picture, c.key.level, c.key.col, c.key.row)

proc save(name: string; w, h: int; levels = 2): string =
  ## A tiled RGB picture and `levels - 1` overviews of half the size each.
  result = dir / name
  var pics: seq[PictureSpec] = @[]
  var a = w
  var b = h
  for i in 0 ..< levels:
    pics.add tiledPicture(a, b, 256, 8, 3, 2)
    a = (a + 1) div 2
    b = (b + 1) div 2
  writeFile(result, cast[string](TiffSpec(pictures: pics).build.data))

proc infoOf(path: string; w, h: int; levels = 2): UnderlayInfo =
  let fi = getFileInfo(path)
  result = UnderlayInfo(path: path, name: extractFilename(path), ok: true, size: fi.size,
    modified: fi.lastWriteTime, width: w, height: h)
  var a = w
  var b = h
  for i in 0 ..< levels:
    result.levels.add underlayjobs.LevelSize(width: a, height: b)
    a = (a + 1) div 2
    b = (b + 1) div 2

func northUp(h: int): Placement =
  ## One map unit a pixel, the picture's top edge at y = `h`.
  Placement(kind: pkDirect, affine: Affine(a: 1, e: -1, f: float64(h)))

func view(w, s, e, n: float64): Bounds =
  Bounds(west: w, south: s, east: e, north: n)

proc warped(w, h: int): Placement =
  ## A mesh placement of 9 x 9 nodes over a `w` x `h` picture, a little bent.
  var m = Mesh(cols: 9, rows: 9, stepX: float64(w) / 8.0, stepY: float64(h) / 8.0)
  for r in 0 ..< 9:
    for c in 0 ..< 9:
      let x = float64(c) * m.stepX
      let y = float64(r) * m.stepY
      m.x.add x + 0.0002 * y
      m.y.add float64(h) - y + 0.0002 * x
  Placement(kind: pkMesh, mesh: m, pixelSize: 1.0)

proc apply(f: var Fake; t: UnderlayTracker; cmds: seq[UnderlayCommand]) =
  for c in cmds:
    f.log.add c
    case c.kind
    of ukPiece:
      doAssert c.mesh.cols >= 2 and c.mesh.rows >= 2 and
        c.mesh.x.len == c.mesh.cols * c.mesh.rows, "a piece without a grid"
      doAssert c.rgba.len == c.width * c.height * 4 and c.width in 1 .. PieceSide
      f.held.incl c.cellOf
    of ukPieceMesh:
      doAssert c.cellOf in f.held, "a mesh for a piece not held"
      doAssert c.mesh.cols >= 2 and c.rgba.len == 0
    of ukDropPiece:
      doAssert c.cellOf in f.held, "a drop of a piece not held"
      if f.strictWanted:
        doAssert c.key notin t.wantedKeys(c.picture), "a wanted piece was dropped"
      f.held.excl c.cellOf
    else:
      discard

func count(f: Fake; kind: CommandKind; picture = -1): int =
  for c in f.log:
    if c.kind == kind and (picture < 0 or c.picture == picture):
      inc result

func uploads(f: Fake; picture: int; k: PieceKey): int =
  for c in f.log:
    if c.kind == ukPiece and c.picture == picture and c.key == k:
      inc result

func messages(f: Fake; kind: MessageKind): int =
  for c in f.log:
    if c.kind == ukMessage and c.message == kind:
      inc result

proc step(t: var UnderlayTracker; f: var Fake; v: Bounds; mpp: float64; now: MonoTime) =
  var cmds: seq[UnderlayCommand] = @[]
  t.update(v, mpp, now)
  t.poll(now, cmds)
  f.apply(t, cmds)

proc arrived(t: UnderlayTracker; id: int): bool =
  let want = t.wantedKeys(id)
  result = want.len > 0
  for k in want:
    result = result and t.isResident(id, k)

proc driveFor(t: var UnderlayTracker; f: var Fake; v: Bounds; mpp: float64; now: MonoTime;
    ms: int) =
  ## Frames for `ms` milliseconds.
  let stopAt = getMonoTime() + initDuration(milliseconds = ms)
  while getMonoTime() < stopAt:
    t.step(f, v, mpp, now)
    sleep 3

proc settle(t: var UnderlayTracker; f: var Fake; v: Bounds; mpp: float64; now: MonoTime;
    id = 1; ms = 15_000) =
  ## Frames until every wanted piece of picture `id` is held, then a few more.
  let stopAt = getMonoTime() + initDuration(milliseconds = ms)
  var done = 0
  while done < 4 and getMonoTime() < stopAt:
    t.step(f, v, mpp, now)
    if t.arrived(id): inc done
    else:
      done = 0
      sleep Step
  doAssert done >= 4, "the wanted pieces did not arrive: " & $t.wantedKeys(id).len
  # a little longer: a piece read again by mistake would arrive in these frames
  t.driveFor(f, v, mpp, now, 60)

template until(cond: untyped; ms = 10_000) =
  let stopAt = getMonoTime() + initDuration(milliseconds = ms)
  while not cond and getMonoTime() < stopAt: sleep Step
  doAssert cond, "timed out: " & astToStr(cond)

proc onceEach(f: Fake) =
  var seen = initCountTable[Cell]()
  for c in f.log:
    if c.kind == ukPiece:
      seen.inc c.cellOf
  for cell, n in seen.pairs:
    doAssert n == 1, "a piece uploaded " & $n & " times: " & $cell

proc main*() =
  markUiThread()
  install()
  dir = createTempDir("underlaytracker", "")
  let t0 = getMonoTime()

  block pan_and_zoom_once_each:
    let path = save("pz.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    # four pieces of level 0, then panned right and back, zoomed out to level 1, in again
    let a = view(522, 522, 1526, 1526)
    t.settle(f, a, 1.0, t0)
    doAssert t.residentCount(1) == 4 and t.level(1) == 0
    let b = view(1546, 522, 2550, 1526)
    t.settle(f, b, 1.0, t0)
    doAssert t.residentCount(1) == 8
    t.settle(f, a, 1.0, t0)
    t.settle(f, b, 1.0, t0)
    doAssert f.count(ukPiece) == 8, "panning back read pieces again"
    let wide = view(0, 0, 3072, 2048)
    t.settle(f, wide, 2.0, t0)
    doAssert t.level(1) == 1 and t.wantedKeys(1).len == 6
    doAssert f.count(ukPiece) == 14
    t.settle(f, a, 1.0, t0)
    t.settle(f, wide, 2.0, t0)
    doAssert f.count(ukPiece) == 14, "zooming back read pieces again"
    f.onceEach
    doAssert t.residentCount(1) == 14
    doAssert t.close()

  block ring_is_asked_after_the_view:
    let path = save("ring.tif", 3072, 2048)
    var t = newUnderlayTracker()
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    t.settle(f, view(522, 522, 1526, 1526), 1.0, t0)
    doAssert t.residentCount(1) > 4, "the ring was not asked for"
    t.settle(f, view(1046, 522, 2050, 1526), 1.0, t0)
    f.onceEach
    doAssert t.close()

  block no_want_when_unchanged:
    let path = save("nw.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let a = view(522, 522, 1526, 1526)
    t.settle(f, a, 1.0, t0)
    let wants = t.wantsMade
    for i in 0 ..< 30:
      t.step(f, a, 1.0, t0)
    doAssert t.wantsMade == wants, "a want with the same list"
    # the view moves a piece: one list; the same view again: none
    let b = view(1546, 522, 2550, 1526)
    t.settle(f, b, 1.0, t0)
    let after = t.wantsMade
    doAssert after > wants
    for i in 0 ..< 30:
      t.step(f, b, 1.0, t0)
    doAssert t.wantsMade == after
    doAssert t.close()

  block lost_piece_asked_once:
    let path = save("lost.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let a = view(522, 522, 1526, 1526)
    t.settle(f, a, 1.0, t0)
    let wants = t.wantsMade
    let lost = t.wantedKeys(1)[1]
    t.markLost(1, lost)
    doAssert not t.isResident(1, lost)
    t.settle(f, a, 1.0, t0)
    doAssert f.uploads(1, lost) == 2, "the lost piece came " & $f.uploads(1, lost) & " times"
    doAssert t.wantsMade == wants + 1, "named in more than one list"
    for i in 0 ..< 30:
      t.step(f, a, 1.0, t0)
    doAssert t.wantsMade == wants + 1
    sleep 100
    for i in 0 ..< 5:
      t.step(f, a, 1.0, t0)
    doAssert f.uploads(1, lost) == 2
    doAssert f.count(ukPiece) == 5
    doAssert t.close()

  block damaged_retry_limited:
    let path = save("dm.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    # one piece whole (the file is open), then pieces read while the drive fails
    t.settle(f, view(10, 1700, 400, 2040), 1.0, t0)
    doAssert f.count(ukPiece) == 1
    fault(path, fkFail, {foRead})
    let v = view(1546, 522, 2550, 1526)
    let wasMs = t.retryEvery
    doAssert wasMs == DamagedRetryEvery
    t.settle(f, v, 1.0, t0)
    let first = f.count(ukPiece)
    doAssert first == 5
    # inside the retry time nothing is asked for again, however many frames come
    t.driveFor(f, v, 1.0, t0 + initDuration(seconds = 1), 300)
    doAssert f.count(ukPiece) == first, "a damaged piece was asked for inside the time"
    # past it, once for each damaged piece, though the frames go on
    let later = t0 + DamagedRetryEvery + initDuration(seconds = 1)
    t.driveFor(f, v, 1.0, later, 400)
    doAssert f.count(ukPiece) == first + 4, "retries: " & $(f.count(ukPiece) - first)
    # the drive answers: the next retry gives whole pieces, and then no more
    release(path)
    let again = later + DamagedRetryEvery + initDuration(seconds = 1)
    t.driveFor(f, v, 1.0, again, 400)
    doAssert f.count(ukPiece) == first + 8
    t.driveFor(f, v, 1.0, again + DamagedRetryEvery * 3, 400)
    doAssert f.count(ukPiece) == first + 8, "a whole piece was asked for again"
    doAssert t.close()

  block changed_file:
    let path = save("ch.tif", 3072, 2048)
    var t = newUnderlayTracker(recheck = initDuration())
    t.ring = false
    var f = Fake()
    let old = infoOf(path, 3072, 2048)
    t.setPicture(1, old, northUp(2048))
    t.settle(f, view(522, 522, 1526, 1526), 1.0, t0)
    t.setPreview(1, UnderlayPreview(ok: true, width: 4, height: 2, factor: 768,
      sourceWidth: 3072, sourceHeight: 2048, coveredWidth: 3072, coveredHeight: 2048,
      rgba: newSeq[byte](4 * 2 * 4)))
    t.step(f, view(522, 522, 1526, 1526), 1.0, t0)
    doAssert f.count(ukPreview) == 1
    let held = t.residentCount(1)
    doAssert held == 4
    discard save("ch.tif", 3072, 2048 + 64)
    let v = view(1546, 522, 2550, 1526)
    var guard = 0
    while not t.isBlocked(1) and guard < 3000:
      t.step(f, v, 1.0, t0)
      sleep Step
      inc guard
    doAssert t.isBlocked(1), "the change was not noticed"
    doAssert t.residentCount(1) == 0, "pieces of the changed file were kept"
    doAssert f.held.len == 0
    doAssert f.count(ukDropPreview) == 1
    doAssert f.messages(mkChanged) == 1
    let wants = t.wantsMade
    for i in 0 ..< 30:
      t.step(f, v, 1.0, t0)
    sleep 100
    t.step(f, v, 1.0, t0)
    doAssert t.wantsMade == wants and f.messages(mkChanged) == 1 and f.held.len == 0
    # given again with its new identity: read again, from nothing
    let fresh = infoOf(path, 3072, 2048 + 64)
    t.setPicture(1, fresh, northUp(2048 + 64))
    doAssert not t.isBlocked(1)
    t.settle(f, view(522, 586, 1526, 1590), 1.0, t0)
    doAssert t.residentCount(1) == 4
    doAssert t.close()

  block origin_change:
    let path = save("or.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    t.setPreview(1, UnderlayPreview(ok: true, width: 4, height: 2, factor: 800,
      sourceWidth: 3072, sourceHeight: 2048, coveredWidth: 3200, coveredHeight: 2048,
      rgba: newSeq[byte](4 * 2 * 4)))
    let a = view(522, 522, 1526, 1526)
    t.settle(f, a, 1.0, t0)
    var pv: UnderlayCommand
    for c in f.log:
      if c.kind == ukPreview: pv = c
    doAssert pv.kind == ukPreview and pv.mesh.cols == 2 and pv.coveredWidth == 3200 and
      pv.sourceWidth == 3072 and pv.mesh.u == @[0'f32, 1] and pv.mesh.v == @[0'f32, 1],
      "the preview command"
    let reads = calls(foRead, path)
    let pieces = f.count(ukPiece)
    t.setOrigin(MapPoint(x: 1000, y: 2000))
    for i in 0 ..< 5:
      t.step(f, a, 1.0, t0)
    sleep 100
    t.step(f, a, 1.0, t0)
    doAssert f.count(ukPieceMesh) == 4, "meshes: " & $f.count(ukPieceMesh)
    doAssert f.count(ukPreviewMesh) == 1
    doAssert f.count(ukPiece) == pieces and calls(foRead, path) == reads,
      "pixels were read again"
    for c in f.log:
      if c.kind in {ukPieceMesh, ukPreviewMesh}:
        doAssert c.origin.x == 1000 and c.origin.y == 2000
    # the same origin again: nothing
    t.setOrigin(MapPoint(x: 1000, y: 2000))
    t.step(f, a, 1.0, t0)
    doAssert f.count(ukPieceMesh) == 4
    doAssert t.close()

  block budget_eviction:
    let path = save("bg.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake(strictWanted: true)
    t.gpuBudget = 6 * 512 * 512 * 4 * 4 div 3
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    # a walk along a row of the picture: six pieces fit, the rest go, oldest first
    for x in 0 ..< 6:
      let v = view(float64(x) * 512 + 20, 522, float64(x) * 512 + 400, 1000)
      t.settle(f, v, 1.0, t0)
      doAssert t.gpuBytes <= t.gpuBudget
      for k in t.wantedKeys(1):
        doAssert t.isResident(1, k), "a wanted piece was dropped"
    doAssert f.count(ukDropPiece) == 0
    for x in 0 ..< 6:
      let v = view(float64(x) * 512 + 20, 1100, float64(x) * 512 + 400, 1500)
      t.settle(f, v, 1.0, t0)
      doAssert t.gpuBytes <= t.gpuBudget
    doAssert f.count(ukDropPiece) == 6
    # back to a piece that was let go: it is read again (it was named in `again`)
    let first = view(20, 522, 400, 1000)
    doAssert not t.isResident(1, key(0, 0, 2))
    t.settle(f, first, 1.0, t0)
    doAssert t.isResident(1, key(0, 0, 2))
    doAssert f.uploads(1, key(0, 0, 2)) == 2
    doAssert t.gpuBytes <= t.gpuBudget
    doAssert t.close()

  block evicted_piece_is_asked_for_at_once:
    # the piece goes in the poll that takes a new one; the very next frame wants it back,
    # while the list the reader holds still has it: it must be named in `again`
    let path = save("ev.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake(strictWanted: true)
    t.gpuBudget = 2 * 512 * 512 * 4 * 4 div 3
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let a = view(20, 522, 400, 1000)
    let b = view(532, 522, 912, 1000)
    let c = view(1044, 522, 1424, 1000)
    t.settle(f, a, 1.0, t0)
    t.settle(f, b, 1.0, t0)
    var guard = 0
    while f.count(ukDropPiece) == 0 and guard < 3000:
      t.step(f, c, 1.0, t0)
      sleep Step
      inc guard
    doAssert f.count(ukDropPiece) == 1 and not t.isResident(1, key(0, 0, 2))
    t.settle(f, a, 1.0, t0, ms = 5000)
    doAssert f.uploads(1, key(0, 0, 2)) == 2
    doAssert t.close()

  block coarse_under_fine:
    let path = save("cf.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let wide = view(0, 0, 3072, 2048)
    t.settle(f, wide, 2.0, t0)
    doAssert t.residentCount(1) == 6 and t.level(1) == 1
    # zoomed in with the drive held: the coarse pieces stay, though the budget is short
    t.gpuBudget = 3 * 512 * 512 * 4 * 4 div 3
    fault(path, fkHang, {foRead})
    let fine = view(522, 522, 1526, 1526)
    for i in 0 ..< 10:
      t.step(f, fine, 1.0, t0)
      sleep Step
    doAssert t.level(1) == 0
    doAssert t.residentCount(1) == 6 and f.count(ukDropPiece) == 0,
      "a coarse piece went before the fine ones came"
    # the fine pieces arrive: now the coarse ones go, within the budget
    t.gpuBudget = 5 * 512 * 512 * 4 * 4 div 3
    release(path)
    t.settle(f, fine, 1.0, t0)
    for i in 0 ..< 10:
      t.step(f, fine, 1.0, t0)
    var fineHeld = 0
    for k in t.wantedKeys(1):
      if t.isResident(1, k) and k.level == 0: inc fineHeld
    doAssert fineHeld == 4
    doAssert t.gpuBytes <= t.gpuBudget and t.residentCount(1) == 5, $t.residentCount(1)
    doAssert t.close()

  block hidden_pictures:
    let path = save("hd.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let a = view(522, 522, 1526, 1526)
    t.settle(f, a, 1.0, t0)
    t.setShown(1, false, t0)
    t.step(f, a, 1.0, t0 + initDuration(seconds = 1))
    doAssert t.wantedKeys(1).len == 0 and t.isServed(1) and t.residentCount(1) == 4
    # shown again within the minute: nothing is read again
    t.setShown(1, true, t0 + initDuration(seconds = 30))
    t.settle(f, a, 1.0, t0 + initDuration(seconds = 30))
    doAssert f.count(ukPiece) == 4, "pieces were read again after a short hide"
    # hidden for a minute: the reader side and the pieces go
    t.setShown(1, false, t0 + initDuration(seconds = 40))
    t.step(f, a, 1.0, t0 + initDuration(seconds = 99))
    doAssert t.isServed(1) and t.residentCount(1) == 4
    t.step(f, a, 1.0, t0 + initDuration(seconds = 101))
    t.step(f, a, 1.0, t0 + initDuration(seconds = 102))
    doAssert not t.isServed(1) and t.residentCount(1) == 0 and f.held.len == 0
    # shown once more: everything is read again
    t.setShown(1, true, t0 + initDuration(seconds = 200))
    t.settle(f, a, 1.0, t0 + initDuration(seconds = 200))
    doAssert f.count(ukPiece) == 8 and t.residentCount(1) == 4
    t.setShown(1, false, t0 + initDuration(seconds = 300))
    t.hiddenAfter = initDuration(seconds = 2)
    t.step(f, a, 1.0, t0 + initDuration(seconds = 303))
    doAssert not t.isServed(1), "the hide time is settable"
    t.removePicture(1)
    var cmds: seq[UnderlayCommand] = @[]
    t.poll(t0, cmds)
    doAssert cmds.len > 0 and cmds[^1].kind == ukRemovePicture
    doAssert t.close()

  block mesh_placement_waits_for_its_index:
    let path = save("mesh.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    let a = view(522, 522, 1526, 1526)
    t.step(f, a, 1.0, t0)
    if not t.isReady(1):
      doAssert t.wantsMade == 0, "pieces were asked for before the index was ready"
    t.settle(f, a, 1.0, t0)
    doAssert t.isReady(1) and t.residentCount(1) >= 4
    doAssert t.stray(1) >= 0.0
    for c in f.log:
      if c.kind == ukPiece:
        doAssert c.mesh.cols >= 2 and c.mesh.x.len == c.mesh.cols * c.mesh.rows
    # the placement again (the map's system changed): the meshes again, nothing re-read
    let reads = calls(foRead, path)
    let n = t.residentCount(1)
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    t.settle(f, a, 1.0, t0)
    doAssert f.count(ukPieceMesh) == n and f.count(ukPiece) == n
    doAssert calls(foRead, path) == reads
    doAssert t.close()

  block stuck_read_and_close:
    let path = save("stuck.tif", 3072, 2048)
    block held:
      var t = newUnderlayTracker()
      t.ring = false
      t.stallAfter = initDuration(milliseconds = 30)
      var f = Fake()
      t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
      fault(path, fkHang, {foOpen})
      let a = view(522, 522, 1526, 1526)
      t.step(f, a, 1.0, t0)
      until(hung() == 1)
      sleep 80
      t.step(f, a, 1.0, t0)
      doAssert f.messages(mkStalled) == 1
      sleep 50
      t.step(f, a, 1.0, t0)
      doAssert f.messages(mkStalled) == 1, "said more than once"
      let began = getMonoTime()
      let ended = t.close(began + initDuration(milliseconds = 150))
      let took = getMonoTime() - began
      doAssert not ended and took < initDuration(milliseconds = 600),
        "close took " & $took.inMilliseconds & " ms"
    # the drive answers; the tracker is gone, so the abandoned reader is swept
    release(path)
    var left = 1
    for i in 0 ..< 400:
      left = sweepStragglers()
      if left == 0: break
      sleep Step
    doAssert left == 0

  block queue_bound:
    let path = save("qb.tif", 3072, 2048)
    var t = newUnderlayTracker(queueBytes = 4 shl 20)
    t.ring = false
    var f = Fake()
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let all = view(0, 0, 3072, 2048)
    var cmds: seq[UnderlayCommand] = @[]
    t.update(all, 1.0, t0)
    until(t.waiting >= 4)
    sleep 150
    let reads = calls(foRead, path)
    sleep 150
    doAssert t.waiting <= 4 and calls(foRead, path) == reads,
      "the reader went on with a full queue"
    # polling takes a few at a time (limits), and the rest follow
    t.poll(t0, cmds, maxPieces = 2)
    var pieces = 0
    for c in cmds:
      if c.kind == ukPiece: inc pieces
    doAssert pieces == 2
    f.apply(t, cmds)
    t.settle(f, all, 1.0, t0)
    doAssert f.count(ukPiece) == 24
    f.onceEach
    doAssert t.close()

  discard sweepBuilds()
  removeDir(dir)

when isMainModule:
  main()
