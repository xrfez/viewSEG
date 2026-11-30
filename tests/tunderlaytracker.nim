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

import std/[atomics, monotimes, os, sets, tables, tempfiles, times]
import viewSEG/core/[threads, underlayjobs, underlayreader, underlaytracker]
import viewSEG/core/underlaytiles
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
  ## A picture's facts; of a file that is not there (a test that never reads), a made-up
  ## size and time.
  result = UnderlayInfo(path: path, name: extractFilename(path), ok: true, width: w, height: h)
  if fileExists(path):
    let fi = getFileInfo(path)
    result.size = fi.size
    result.modified = fi.lastWriteTime
  else:
    result.size = 1000
  var a = w
  var b = h
  for i in 0 ..< levels:
    result.levels.add underlayjobs.LevelSize(width: a, height: b)
    a = (a + 1) div 2
    b = (b + 1) div 2

proc threadCount(): int =
  when defined(linux):
    for _ in walkDir("/proc/self/task"): inc result
  else:
    0

func viewAt(cx, cy, mpp: float64; sw = 3840.0; sh = 2160.0): Bounds =
  ## A screen of `sw` x `sh` pixels centred on (`cx`, `cy`) at `mpp` map units a pixel.
  Bounds(west: cx - sw * mpp / 2, east: cx + sw * mpp / 2, south: cy - sh * mpp / 2,
    north: cy + sh * mpp / 2)

func pieces(n: int): int64 =
  ## The bytes of `n` full pieces.
  int64(n) * pieceBytes(512, 512)

func bigPreview(): UnderlayPreview =
  UnderlayPreview(ok: true, width: 8, height: 6, factor: 4096, sourceWidth: 32768,
    sourceHeight: 24576, coveredWidth: 32768, coveredHeight: 24576,
    rgba: newSeq[byte](8 * 6 * 4))

proc pyramid(w, h, n: int): seq[underlaytiles.LevelSize] =
  var a = w
  var b = h
  for i in 0 ..< n:
    result.add underlaytiles.LevelSize(width: a, height: b)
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

proc quiet(t: var UnderlayTracker; f: var Fake; v: Bounds; mpp: float64; now: MonoTime) =
  ## Frames until the reader has made no read and holds nothing new for ten looks in a row
  ## (the counted reads, not a fixed time): a piece read again by mistake shows in them.
  let stopAt = getMonoTime() + initDuration(seconds = 10)
  var stable = 0
  var last = -1
  while stable < 10 and getMonoTime() < stopAt:
    t.step(f, v, mpp, now)
    let seen = calls(foRead) * 1000 + t.waiting
    if seen == last: inc stable
    else:
      stable = 0
      last = seen
    sleep 4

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
  t.quiet(f, v, mpp, now)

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
    doAssert t.listSent(1).len == 8, "the pieces that left the view are not in the list's tail"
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

  block ring_pan_reads_nothing_twice:
    # pans of 4096 x 3072 under a 1600 x 900 view with the ring, at several heights: no piece
    # is uploaded twice (the ring is whole, so a piece never leaves the list while resident)
    let path = save("rp.tif", 4096, 3072, 1)
    let levels = pyramid(4096, 3072, 1)
    var found: seq[WantedPiece] = @[]
    var scratch = WantedScratch()
    for south in [300.0, 520.0, 700.0, 900.0, 1130.0]:
      var t = newUnderlayTracker()
      var f = Fake()
      t.setPicture(1, infoOf(path, 4096, 3072, 1), northUp(3072))
      var x = 800.0
      while x < 3300.0:
        let v = view(x - 800, south, x + 800, south + 900)
        t.settle(f, v, 1.0, t0)
        discard wanted(found, scratch, northUp(3072), MeshIndex(), levels, 0, v, 100000, true)
        doAssert t.wantedKeys(1).len == found.len, "the ring was cut: " & $t.wantedKeys(1).len &
          " of " & $found.len
        x += 131.0
      f.onceEach
      doAssert f.count(ukPiece) > 20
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
    t.quiet(f, a, 1.0, t0)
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
    # inside the retry time no list is made, however many frames come (no waiting: the
    # tracker's own count of lists)
    let lists = t.wantsMade
    for i in 0 ..< 40:
      t.step(f, v, 1.0, t0 + initDuration(seconds = 1))
    doAssert t.wantsMade == lists, "a damaged piece was asked for inside the time"
    # past it, one list names the four damaged pieces; their retries are damaged again at
    # the new time, which starts the wait afresh
    let later = t0 + DamagedRetryEvery + initDuration(seconds = 1)
    t.step(f, v, 1.0, later)
    doAssert t.wantsMade == lists + 1
    until(f.count(ukPiece) == first + 4 or (t.step(f, v, 1.0, later); false))
    doAssert f.count(ukPiece) == first + 4, "retries: " & $(f.count(ukPiece) - first)
    for i in 0 ..< 40:
      t.step(f, v, 1.0, later + initDuration(seconds = 1))
    doAssert t.wantsMade == lists + 1, "retried again inside the time"
    # the drive answers: the next retry gives whole pieces, and then no more
    release(path)
    let again = later + DamagedRetryEvery + initDuration(seconds = 1)
    t.step(f, v, 1.0, again)
    doAssert t.wantsMade == lists + 2
    until(f.count(ukPiece) == first + 8 or (t.step(f, v, 1.0, again); false))
    for i in 0 ..< 40:
      t.step(f, v, 1.0, again + DamagedRetryEvery * 3)
    doAssert t.wantsMade == lists + 2, "a whole piece was asked for again"
    doAssert f.count(ukPiece) == first + 8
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
    t.gpuBudget = 6 * 512 * 512 * 4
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
    t.gpuBudget = 2 * 512 * 512 * 4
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
    t.gpuBudget = 6 * 512 * 512 * 4
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    let wide = view(0, 0, 3072, 2048)
    t.settle(f, wide, 2.0, t0)
    doAssert t.residentCount(1) == 6 and t.level(1) == 1
    # zoomed in: the four fine pieces are read, but taken one at a time. While some are
    # missing the coarse pieces stay, though the budget is full; when the last is in, the
    # coarse ones that do not fit go
    let fine = view(522, 522, 1526, 1526)
    t.update(fine, 1.0, t0)
    doAssert t.level(1) == 0 and t.wantedKeys(1).len == 4
    until(t.waiting == 4)
    var cmds: seq[UnderlayCommand] = @[]
    for k in 1 .. 4:
      cmds.setLen 0
      t.poll(t0, cmds, maxPieces = 1)
      f.apply(t, cmds)
      if k < 4:
        doAssert t.residentCount(1) == 6 + k and f.count(ukDropPiece) == 0,
          "a coarse piece went before the fine ones came"
    doAssert f.count(ukDropPiece) == 4 and t.residentCount(1) == 6
    for k in t.wantedKeys(1):
      doAssert t.isResident(1, k) and k.level == 0
    doAssert t.gpuBytes <= t.gpuBudget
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
    holdBuilds.store(true)
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    t.setPreview(1, UnderlayPreview(ok: true, width: 4, height: 2, factor: 768,
      sourceWidth: 3072, sourceHeight: 2048, coveredWidth: 3072, coveredHeight: 2048,
      rgba: newSeq[byte](4 * 2 * 4)))
    let a = view(522, 522, 1526, 1526)
    # the index is held back: the preview is drawn, nothing is asked for, and the picture
    # has no level yet (it is not placed)
    for i in 0 ..< 20:
      t.step(f, a, 2.0, t0)
    doAssert not t.isReady(1) and f.count(ukPreview) == 1 and f.count(ukPiece) == 0
    doAssert t.wantsMade == 0 and t.level(1) == 0 and t.wantedKeys(1).len == 0
    holdBuilds.store(false)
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

  block builds_one_at_a_time_newest_wins:
    let path = save("one.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    let base = threadCount()
    holdBuilds.store(true)
    var shifted = warped(3072, 2048)
    for x in shifted.mesh.x.mitems:
      x += 5000.0
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    t.setPicture(1, infoOf(path, 3072, 2048), shifted)
    t.setPicture(1, infoOf(path, 3072, 2048), shifted)
    when defined(linux):
      doAssert threadCount() == base + 1, "more than one build runs for a picture"
    holdBuilds.store(false)
    let a = view(5522, 522, 6526, 1526)
    t.settle(f, a, 1.0, t0)
    for c in f.log:
      if c.kind == ukPiece:
        doAssert c.mesh.x[0] > 4000.0, "the result of the replaced placement was used"
    doAssert t.close()

  block removed_picture_build_never_matches:
    # a slow build, the picture removed and given again with the same id and another mesh: the
    # new build ends first, then the old one, whose index must not replace the new picture's
    let path = save("rb.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    let base = threadCount()
    holdBuilds.store(true)
    let first = buildTickets.load() + 1
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    t.removePicture(1)
    var shifted = warped(3072, 2048)
    for x in shifted.mesh.x.mitems:
      x += 5000.0
    t.setPicture(1, infoOf(path, 3072, 2048), shifted)
    let a = view(5522, 522, 6526, 1526)
    onlyBuild.store(first + 1)
    holdBuilds.store(false)
    t.settle(f, a, 1.0, t0)
    doAssert t.isReady(1) and t.residentCount(1) >= 4
    onlyBuild.store(0) # the old build may end now
    for i in 0 ..< 400:
      t.step(f, a, 1.0, t0)
      if threadCount() == base + 1: break # the reader's thread is the one left
      sleep Step
    when defined(linux):
      doAssert threadCount() == base + 1, "the old build did not end"
    t.step(f, a, 1.0, t0)
    doAssert t.wantedKeys(1).len >= 4, "the removed picture's index replaced the new one"
    for c in f.log:
      if c.kind == ukPiece:
        doAssert c.mesh.x[0] > 4000.0
    doAssert t.close()

  block close_with_a_build_running:
    let path = save("cb.tif", 3072, 2048)
    var t = newUnderlayTracker()
    holdBuilds.store(true)
    t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
    doAssert t.close()
    doAssert sweepBuilds() == 1, "the running build was not handed on"
    # a closed tracker is dead: nothing is started
    let base = threadCount()
    t.setPicture(2, infoOf(path, 3072, 2048), warped(3072, 2048))
    doAssert sweepBuilds() == 1 and not t.isReady(2)
    when defined(linux):
      doAssert threadCount() == base, "a closed tracker started a build"
    holdBuilds.store(false)
    until(sweepBuilds() == 0)

  block tracker_dropped_without_close:
    let path = save("dr.tif", 3072, 2048)
    holdBuilds.store(true)
    block gone:
      var t = newUnderlayTracker()
      var f = Fake()
      t.setPicture(1, infoOf(path, 3072, 2048), warped(3072, 2048))
      t.setPicture(2, infoOf(path, 3072, 2048), northUp(2048))
      t.step(f, view(522, 522, 1526, 1526), 1.0, t0)
    doAssert sweepBuilds() == 1, "a build leaked with the tracker"
    holdBuilds.store(false)
    until(sweepBuilds() == 0)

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

  block slot_leak_and_refusal:
    # a picture reopened while hidden, then removed, must leave no slot in the reader: after
    # eight of them a ninth is still read
    let path = save("sl.tif", 1024, 1024, 1)
    let info = infoOf(path, 1024, 1024, 1)
    let place = northUp(1024)
    let onScreen = view(10, 10, 1000, 1000)
    let offScreen = view(1.0e6, 1.0e6, 1.0e6 + 900, 1.0e6 + 900)
    var t = newUnderlayTracker()
    var f = Fake()
    for id in 1 .. 8:
      t.setPicture(id, info, place)
      t.update(onScreen, 1.0, t0)
      doAssert t.isServed(id)
      t.setShown(id, false, t0)
      var reopened = info
      reopened.modified = info.modified + initDuration(seconds = 1)
      t.setPicture(id, reopened, place)
      t.update(offScreen, 1.0, t0)
      t.removePicture(id)
      t.step(f, offScreen, 1.0, t0)
    t.setPicture(9, info, place)
    t.settle(f, onScreen, 1.0, t0, id = 9)
    doAssert t.residentCount(9) > 0 and f.messages(mkRefused) == 0
    doAssert t.close()
    # the same with pictures only shown and removed
    var v = newUnderlayTracker()
    var h = Fake()
    for id in 1 .. 8:
      v.setPicture(id, info, place)
      v.update(onScreen, 1.0, t0)
      doAssert v.isServed(id)
      v.removePicture(id)
    v.setPicture(9, info, place)
    v.settle(h, onScreen, 1.0, t0, id = 9)
    doAssert v.residentCount(9) > 0
    doAssert v.close()
    # nine pictures at once: the ninth is refused, said once, and read when room is made
    var u = newUnderlayTracker()
    var g = Fake()
    for id in 1 .. 9:
      u.setPicture(id, info, place, rank = id)
    for i in 0 ..< 20:
      u.step(g, onScreen, 1.0, t0)
    doAssert g.messages(mkRefused) == 1 and not u.isServed(9)
    u.removePicture(1)
    u.settle(g, onScreen, 1.0, t0, id = 9)
    doAssert g.messages(mkRefused) == 1 and u.residentCount(9) > 0
    doAssert u.close()

  block reopened_picture_gets_no_old_pieces:
    let path = save("ro.tif", 3072, 2048)
    let info = infoOf(path, 3072, 2048)
    var t = newUnderlayTracker(queueBytes = 4 shl 20)
    t.ring = false
    var f = Fake()
    t.setPicture(1, info, northUp(2048))
    t.update(view(0, 0, 3072, 2048), 1.0, t0)
    until(t.waiting >= 4)
    var other = info
    other.modified = info.modified + initDuration(seconds = 1)
    t.setPicture(1, other, northUp(2048))
    var cmds: seq[UnderlayCommand] = @[]
    t.poll(t0, cmds)
    for c in cmds:
      doAssert c.kind != ukPiece, "a piece of the old file was given under the new identity"
    doAssert t.waiting == 0
    doAssert t.close()

  block unreadable_then_given_again:
    let path = save("un.tif", 3072, 2048)
    let info = infoOf(path, 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    var f = Fake()
    t.setPicture(1, info, northUp(2048))
    moveFile(path, path & ".away")
    let a = view(522, 522, 1526, 1526)
    until(t.isBlocked(1) or (t.step(f, a, 1.0, t0); false))
    doAssert f.messages(mkUnreadable) == 1
    let lists = t.wantsMade
    for i in 0 ..< 30:
      t.step(f, a, 1.0, t0)
    doAssert f.messages(mkUnreadable) == 1 and t.wantsMade == lists
    # the file is back, the same path, size and time: giving the picture again is the retry
    moveFile(path & ".away", path)
    doAssert infoOf(path, 3072, 2048).modified == info.modified
    t.setPicture(1, info, northUp(2048))
    doAssert not t.isBlocked(1)
    t.settle(f, a, 1.0, t0)
    doAssert t.residentCount(1) == 4 and f.messages(mkUnreadable) == 1
    doAssert t.close()

  block previews_lost_late_and_failed:
    let path = save("pv.tif", 3072, 2048)
    var t = newUnderlayTracker()
    var f = Fake()
    let a = view(522, 522, 1526, 1526)
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    t.setPicture(2, infoOf(path, 3072, 2048), northUp(2048))
    let small = UnderlayPreview(ok: true, width: 4, height: 2, factor: 768,
      sourceWidth: 3072, sourceHeight: 2048, coveredWidth: 3072, coveredHeight: 2048,
      rgba: newSeq[byte](4 * 2 * 4))
    t.setPreview(1, small)
    t.step(f, a, 1.0, t0)
    doAssert f.count(ukPreview, 1) == 1
    # the GPU lost it: said, no longer assumed drawn (an origin change gives no mesh for it),
    # and given again with setPreview
    t.markPreviewLost(1)
    t.setOrigin(MapPoint(x: 5, y: 5))
    t.step(f, a, 1.0, t0)
    doAssert f.messages(mkPreviewLost) == 1 and f.count(ukPreviewMesh) == 0
    t.setPreview(1, small)
    t.step(f, a, 1.0, t0)
    doAssert f.count(ukPreview, 1) == 2
    # a copy that failed is said, and the picture goes on
    t.setPreview(2, UnderlayPreview(ok: false, problem: "the small copy failed"))
    t.step(f, a, 1.0, t0)
    doAssert f.messages(mkPreview) == 1 and f.count(ukPreview, 2) == 0
    # a changed file: said once, and a good copy that arrives after it is not drawn
    t.setPreview(2, UnderlayPreview(changed: true, problem: "the file changed"))
    t.setPreview(2, small)
    t.step(f, a, 1.0, t0)
    doAssert f.messages(mkChanged) == 1 and t.isBlocked(2) and f.count(ukPreview, 2) == 0
    doAssert t.close()

  block zoom_sweep_keeps_pieces_and_a_level:
    # one picture on a 4K view: from 1 to 8 map units a pixel, never back to the preview, and
    # the level never finer than before
    var t = newUnderlayTracker()
    var f = Fake()
    t.setPicture(1, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576))
    t.setPreview(1, bigPreview())
    var cmds: seq[UnderlayCommand] = @[]
    t.poll(t0, cmds)
    f.apply(t, cmds)
    doAssert f.count(ukPreview) == 1
    var mpp = 1.0
    var last = 0
    var most = 0
    while mpp < 8.0:
      t.update(viewAt(16000, 12000, mpp), mpp, t0)
      doAssert t.wantedKeys(1).len > 0, "nothing wanted at " & $mpp
      doAssert t.level(1) >= last, "the level went finer at " & $mpp
      last = t.level(1)
      most = max(most, t.wantedKeys(1).len)
      mpp *= 1.01
    doAssert last == 3 and most <= MaxWantedPieces
    discard t.close(getMonoTime() + initDuration(milliseconds = 50))

  block max_wanted_covers_a_4k_view:
    # the view's pieces are all asked for at every point of a zoom sweep and five offsets
    let levels = pyramid(32768, 24576, 7)
    var t = newUnderlayTracker()
    t.setPicture(1, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576))
    var found: seq[WantedPiece] = @[]
    var scratch = WantedScratch()
    var worstView = 0
    var worstAll = 0
    var mpp = 0.5
    while mpp < 70.0:
      for off in [0.0, 100.0, 255.0, 300.0, 511.0]:
        let v = viewAt(16000 + off * mpp, 12000 + off * 0.7 * mpp, mpp)
        t.update(v, mpp, t0)
        let nView = wanted(found, scratch, northUp(24576), MeshIndex(), levels, t.level(1), v,
          100000, true)
        worstView = max(worstView, nView)
        worstAll = max(worstAll, found.len)
        var asked = initHashSet[(int, int, int)]()
        for k in t.wantedKeys(1):
          asked.incl (k.level, k.col, k.row)
        for w in found:
          if not w.ring:
            doAssert (w.key.level, w.key.col, w.key.row) in asked,
              "a piece in the view was not asked for at " & $mpp
      mpp *= 1.02
    doAssert worstView <= MaxWantedPieces and worstAll <= MaxWantedPieces,
      $worstView & " in view, " & $worstAll & " with the ring"
    doAssert worstView >= 130 and worstAll >= 180, "the sweep no longer finds the worst case"
    discard t.close(getMonoTime() + initDuration(milliseconds = 50))

  block share_by_need:
    # pictures with nothing in view take no share: picture 1 is asked for and drawn as if it
    # were alone
    let mpps = [1.0, 1.9, 3.0, 6.0]
    var alone: seq[(int, int)] = @[]
    for n in [1, 2, 5]:
      var t = newUnderlayTracker()
      t.gpuBudget = pieces(300)
      for id in 1 .. n:
        let place = Placement(kind: pkDirect, affine: Affine(a: 1, c: 1.0e8 * float64(id - 1),
          e: -1, f: 24576))
        t.setPicture(id, infoOf(dir / "none.tif", 32768, 24576, 7), place, rank = id)
      for m in 0 ..< mpps.len:
        t.update(viewAt(16000, 12000, mpps[m]), mpps[m], t0)
        if n == 1:
          alone.add (t.level(1), t.wantedKeys(1).len)
        else:
          doAssert (t.level(1), t.wantedKeys(1).len) == alone[m],
            "picture 1 is not drawn as if alone with " & $n & " pictures"
        for id in 2 .. n:
          doAssert t.wantedKeys(id).len == 0
      discard t.close(getMonoTime() + initDuration(milliseconds = 50))

  block rank_decides_who_steps_coarser:
    # two pictures on the same view with room for one at its level: the lower one steps
    # coarser, and the other way round when the ranks swap; five pictures stay in budget
    let wide = viewAt(16000, 12000, 1.0)
    var t = newUnderlayTracker()
    t.gpuBudget = pieces(60)
    t.ring = false
    t.setPicture(1, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576), rank = 0)
    t.setPicture(2, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576), rank = 1)
    t.update(wide, 1.0, t0)
    doAssert t.level(1) == 0 and t.level(2) >= 1, $(t.level(1), t.level(2))
    doAssert t.wantedKeys(1).len > 0 and t.wantedKeys(2).len > 0
    doAssert t.wantedKeys(1).len + t.wantedKeys(2).len <= 60
    t.setPicture(1, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576), rank = 2)
    t.update(wide, 1.0, t0)
    doAssert t.level(2) == 0 and t.level(1) >= 1, $(t.level(1), t.level(2))
    discard t.close(getMonoTime() + initDuration(milliseconds = 50))
    var u = newUnderlayTracker()
    u.gpuBudget = pieces(100)
    for id in 1 .. 5:
      u.setPicture(id, infoOf(dir / "none.tif", 32768, 24576, 7), northUp(24576), rank = id)
    u.update(wide, 1.0, t0)
    var total = 0
    for id in 1 .. 5:
      doAssert u.wantedKeys(id).len > 0
      if id > 1:
        doAssert u.level(id) >= u.level(id - 1)
      total += u.wantedKeys(id).len
    doAssert total <= 100 and u.level(5) > u.level(1), $total
    discard u.close(getMonoTime() + initDuration(milliseconds = 50))

  block never_nothing_when_nothing_fits:
    # one level only, a budget of ten pieces for a view of fifty: the nearest ten, with or
    # without a preview drawn
    var t = newUnderlayTracker()
    t.ring = false
    t.gpuBudget = pieces(10)
    t.setPicture(1, infoOf(dir / "none.tif", 32768, 24576, 1), northUp(24576))
    t.update(viewAt(16000, 12000, 1.0), 1.0, t0)
    doAssert t.wantedKeys(1).len == 10
    t.setPreview(1, bigPreview())
    var cmds: seq[UnderlayCommand] = @[]
    t.poll(t0, cmds)
    t.update(viewAt(16000, 12000, 1.0), 1.0, t0)
    doAssert t.wantedKeys(1).len == 10
    discard t.close(getMonoTime() + initDuration(milliseconds = 50))

  block stall_is_said_and_taken_back:
    let path = save("sa.tif", 3072, 2048)
    let other = save("sb.tif", 3072, 2048)
    var t = newUnderlayTracker()
    t.ring = false
    t.stallAfter = initDuration(milliseconds = 30)
    var f = Fake()
    let a = view(522, 522, 1526, 1526)
    t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
    fault(path, fkHang, {foOpen})
    until(f.messages(mkStalled) == 1 or (t.step(f, a, 1.0, t0); false))
    doAssert f.messages(mkAnswers) == 0
    release(path)
    t.settle(f, a, 1.0, t0)
    doAssert f.messages(mkStalled) == 1 and f.messages(mkAnswers) == 1
    # a picture removed while its read is stuck: taken back at once
    t.setPicture(2, infoOf(other, 3072, 2048), northUp(2048))
    fault(other, fkHang, {foOpen})
    until(f.messages(mkStalled) == 2 or (t.step(f, a, 1.0, t0); false))
    t.removePicture(2)
    t.step(f, a, 1.0, t0)
    doAssert f.messages(mkAnswers) == 2
    for i in 0 ..< 5:
      t.step(f, a, 1.0, t0)
    doAssert f.messages(mkStalled) == 2, "said again for a removed picture"
    release(other)
    doAssert t.close()

  block dropped_with_a_stuck_read_is_quick:
    let path = save("dq.tif", 3072, 2048)
    var began = getMonoTime()
    block gone:
      var t = newUnderlayTracker()
      var f = Fake()
      t.setPicture(1, infoOf(path, 3072, 2048), northUp(2048))
      fault(path, fkHang, {foOpen})
      t.step(f, view(522, 522, 1526, 1526), 1.0, t0)
      until(hung() == 1)
      began = getMonoTime()
    let took = getMonoTime() - began
    doAssert took < initDuration(milliseconds = 600), "the destructor waited " &
      $took.inMilliseconds & " ms"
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
