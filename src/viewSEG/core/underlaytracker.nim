## The piece between the map and the picture reader (`core/underlayreader`): each frame it
## is told the view, works out which pieces of each shown picture are wanted, asks the
## reader for them, takes what the reader has read, and hands the caller plain commands
## for the GPU layer, which this module never imports (`gpu/mapunderlay` takes them one to
## one: see `CommandKind`). Owned by the UI like `FoldTracker`, polled each frame; it keeps
## no `ref` shared with a thread and never reads a file or waits.
##
## **Each frame the caller does**
## - `update(view, mapPerPixel, now)`: the level, the wanted pieces, and a `want` to the
##   reader when the list changed (or pieces are to be asked for again);
## - `poll(now, commands)`: takes at most `PiecesPerPoll` replies (`BytesPerPoll` bytes) and
##   appends the commands to `commands`, in the order to run them;
## - runs the commands on the GPU layer; a command it could not run is told back with
##   `markLost` (a piece) so that the piece is asked for again.
## Time is a parameter (`now`), so a test is deterministic; nothing here sleeps.
##
## **What the tracker keeps of a picture.** Its file identity, levels and placement
## (`setPicture`), the index of a mesh placement, the resident set (the pieces the caller
## holds on the GPU, after the commands it was given), the last list sent, the keys to name
## in `again`, and a preview (`setPreview`). The caller says which pictures are shown and
## their order (`setShown`, `setPicture`'s `rank`).
##
## **The list sent to the reader** is the wanted pieces, nearest the view's centre first,
## then (the tail) the pieces of the last list that are still resident but no longer wanted.
## The tail is what keeps the reader from reading again a piece that left the view and came
## back: the reader forgets a key that was not in the previous list. The wanted list is
## asked for only when it differs from the last one, or when pieces were lost.
##
## **The reader's contract**, as the tracker keeps it: every `rkPiece` is kept, whatever its
## generation; a lost piece (one evicted, or one the caller says it lost) is named in
## `again` once, in the next `want` after losing it; a damaged piece counts as sent, is
## shown, and is asked for again (at most once in `DamagedRetryEvery`) while it is wanted;
## width 0 is nothing there and counts as sent; on `rkChanged` every piece of the picture is
## dropped, with the preview, and said; after the reader side is dropped (a picture hidden
## for `HiddenDropAfter`) or another file is given, everything is read again.
##
## **Where it waits.** The reader's outbox holds at most `QueueBytes` (64 MiB) of decoded
## pieces and waits when it is full, so what is not taken is not read: the farthest pieces
## of a list are the last read. The tracker itself holds only what one `poll` takes.
##
## **The GPU budget** (`gpuBudget`, `TrackerGpuBytes` by default, for all the pictures): after
## new pieces the pieces that are not wanted go, furthest in level from the one drawn first,
## then the least recently wanted (`chooseDrops`). A wanted piece is never dropped; while a
## picture's wanted pieces in the view have not all arrived, its coarser pieces count as
## wanted too, so there is no hole while zooming in. The number of pieces asked for of a
## picture is kept to what the budget holds, shared by the shown pictures.
##
## **Origin.** Vertices go to the GPU relative to an origin (`setOrigin`). When it changes,
## every resident piece's mesh and the preview's are given again (`ukPieceMesh`,
## `ukPreviewMesh`); no pixel is read again.
##
## **Mesh index.** A mesh placement needs `buildMeshIndex`, which can take long for a
## warped picture. It runs on a thread of its own, one for each build, that the tracker
## polls (a flag it sets last); the pieces of the picture are asked for when it is ready,
## and the preview is drawn meanwhile. A build of a placement since replaced is thrown away
## when it ends. This is simpler than a pool or the job system, which would need the
## caller's lanes and a cancel the build cannot honour, and it needs nothing outside `core`.
## The thread hands over only plain data (a mesh and its index), as the reader does.
##
## **Hidden pictures** ask for nothing (their wanted list is empty, their resident pieces
## stay in the list's tail); after `hiddenAfter` the reader side is dropped and the pieces
## are given up. **Close.** `close` stops the reader with a short deadline, leaves a read
## that is stuck to `sweepStragglers`, and never waits for an index build (a build still
## running is swept later, by `sweepBuilds`). There is no `=destroy` that waits: close the
## tracker before it goes.
##
## **Preview.** Its mesh is the whole picture as one grid with u and v from 0 to 1 over the
## picture's edges (2 x 2 points for a direct placement, 33 x 33 for a mesh). The caller
## gives `UnderlayCommand.sourceWidth` and the other three sizes to the GPU layer, which maps
## the texture over the covered extent so nothing past the preview's source is shown; the
## mesh is therefore not scaled again here.

import std/[atomics, hashes, locks, math, monotimes, sets, tables, times]
import ./[underlayplace, underlayreader, underlaytiles, worldfile]
from ./mapview import MapPoint
from ./underlayjobs import UnderlayInfo, UnderlayPreview

export MapPoint, PictureFile, PieceKey, PieceMesh

const
  TrackerGpuBytes* = 256'i64 shl 20
    ## The default GPU budget of one tracker: the textures of all its pictures' pieces
    ## (with mipmaps), the previews not counted.
  QueueBytes* = 64 shl 20
    ## The decoded bytes that wait for the tracker, at most (the reader's outbox).
  PiecesPerPoll* = 8
    ## The most pieces `poll` takes by default: a pan never stalls a frame.
  BytesPerPoll* = 8 shl 20
    ## `poll` takes no more pieces once it has this many bytes (by default).
  DamagedRetryEvery* = initDuration(seconds = 5)
    ## A damaged piece is asked for again at most this often.
  HiddenDropAfter* = initDuration(minutes = 1)
    ## A picture hidden this long gives up its reader side and its pieces.
  ReadStallAfter* = initDuration(seconds = 3)
    ## A read that has lasted this long says "the drive does not answer".
  TrackerStopWait* = initDuration(milliseconds = 200)
    ## How long `close` waits for the reader by default.
  PreviewLines = 33
    ## Lines a side of the preview's grid for a mesh placement.

type
  CommandKind* = enum
    ukPiece         ## `UnderlayGpu.setPiece(picture, key, width, height, rgba, mesh, origin)`
    ukPieceMesh     ## `setMesh(picture, key, mesh, origin)`: the pixels stay
    ukDropPiece     ## `dropPiece(picture, key)`
    ukPreview
      ## `setPreview(picture, width, height, rgba, sourceWidth, sourceHeight, coveredWidth,
      ## coveredHeight, mesh, origin)`
    ukPreviewMesh ## `setPreviewMesh(picture, mesh, origin)`
    ukDropPreview ## `dropPreview(picture)`
    ukRemovePicture ## `removePicture(picture)`
    ukMessage ## a sentence for the layer's row: `message` and `text`

  MessageKind* = enum
    mkChanged    ## the file is not the one that was opened
    mkUnreadable ## the file cannot be read
    mkStalled    ## "the drive does not answer": a read has lasted `stallAfter`
    mkPreview    ## the small copy could not be made

  UnderlayCommand* = object
    ## One thing to do to the GPU layer; `kind` says which fields are set. Every command
    ## has `picture`. `ukPiece`, `ukPieceMesh`, `ukDropPiece`: `key`. `ukPiece`,
    ## `ukPreview`: `width`, `height`, `rgba` (premultiplied RGBA8, rows from the top).
    ## `ukPreview`: `sourceWidth`, `sourceHeight`, `coveredWidth`, `coveredHeight`. The
    ## three that make vertices (`ukPiece`, `ukPieceMesh`, `ukPreview`, `ukPreviewMesh`):
    ## `mesh` and `origin`. `ukMessage`: `message` and `text`.
    kind*: CommandKind
    picture*: int
    key*: PieceKey
    width*, height*: int
    rgba*: seq[byte]
    sourceWidth*, sourceHeight*, coveredWidth*, coveredHeight*: int
    mesh*: PieceMesh
    origin*: MapPoint
    message*: MessageKind
    text*: string

  Resident = object
    bytes: int64
    stray: float64
    lastUsed: int64

  Pic = object
    id, rank: int
    file: PictureFile
    levels: seq[LevelSize]
    placement: Placement
    placeSerial: int
    idx: MeshIndex
    idxReady: bool
    meshDirty: bool              ## the resident meshes are to be given again (origin or placement)
    listDirty: bool              ## send the list even when it is the same
    shown: bool
    hiddenSince: MonoTime
    served: bool                 ## the reader has a slot for it (it was asked and not dropped)
    blocked: bool                ## changed or unreadable: nothing is asked until it is given again
    level: int                   ## the level drawn, as of the last `update`
    wantedSet: HashSet[PieceKey] ## the pieces wanted now
    inView: seq[PieceKey]        ## of them, those in the view (not the ring)
    lastList: seq[PieceKey]
    lastSet: HashSet[PieceKey]
    gen: int
    again: seq[PieceKey]
    resident: Table[PieceKey, Resident]
    empty: HashSet[PieceKey]     ## keys the reader said hold nothing
    damagedAt: Table[PieceKey, MonoTime]
    preview: UnderlayPreview
    havePreview, previewSent: bool
    previewBytes: int64

  BuildTask = object
    placement: Placement
    idx: MeshIndex
    done: Atomic[bool]
    thread: Thread[ptr BuildTask]

  Build = object
    task: ptr BuildTask
    picture, serial: int

  UnderlayTracker* = object
    ## Move-only (it owns the reader). Make one with `newUnderlayTracker`; `close` it.
    gpuBudget*: int64 = TrackerGpuBytes
    hiddenAfter*: Duration = HiddenDropAfter
    retryEvery*: Duration = DamagedRetryEvery
    stallAfter*: Duration = ReadStallAfter
    ring*: bool = true
      ## Also ask for the pieces just outside the view, after those in it.
    reader: UnderlayReader
    pics: seq[Pic]
    builds: seq[Build]
    origin: MapPoint
    frame: int64
    pending: seq[UnderlayCommand]
    scratch: WantedScratch
    found: seq[WantedPiece]
    replies: seq[PieceReply]
    stalledSent: int
    wants: int
    closed: bool

# ------------------------------------------------------------------ helpers ---

func `==`(a, b: PieceKey): bool =
  a.level == b.level and a.col == b.col and a.row == b.row

func hash(k: PieceKey): Hash =
  hash((k.level, k.col, k.row))

func sameIdentity(a, b: PictureFile): bool =
  a.path == b.path and a.size == b.size and a.modified == b.modified

func find(pics: openArray[Pic]; id: int): int =
  result = -1
  for i in 0 ..< pics.len:
    if pics[i].id == id:
      return i

func pieceBytes(width, height: int): int64 =
  ## The texture of a piece with its mipmaps.
  let b = int64(width) * int64(height) * 4
  b + b div 3

func residentBytes(p: Pic): int64 =
  for r in p.resident.values:
    result += r.bytes

func drawn(p: Placement): bool =
  p.kind in {pkDirect, pkMesh}

proc addUnique(keys: var seq[PieceKey]; key: PieceKey) =
  if key notin keys:
    keys.add key

proc message(picture: int; kind: MessageKind; text: string): UnderlayCommand =
  UnderlayCommand(kind: ukMessage, picture: picture, message: kind, text: text)

proc wholeMesh(p: Placement; width, height: int): PieceMesh =
  ## The whole picture as one grid, u and v from 0 to 1; no vertices (`cols` 0) for a
  ## placement that is not drawn or a position that is not a number.
  result = PieceMesh()
  if p.drawn and width > 0 and height > 0:
    let n = if p.kind == pkMesh: PreviewLines else: 2
    for i in 0 ..< n:
      let f = float32(i / (n - 1))
      result.u.add f
      result.v.add f
    var finite = true
    for j in 0 ..< n:
      for i in 0 ..< n:
        let col = float64(width) * float64(i) / float64(n - 1)
        let row = float64(height) * float64(j) / float64(n - 1)
        let pos = if p.kind == pkDirect: p.affine.apply(col, row) else: p.mesh.meshAt(col, row)
        finite = finite and pos.x.classify notin {fcNan, fcInf, fcNegInf} and
          pos.y.classify notin {fcNan, fcInf, fcNegInf}
        result.x.add pos.x
        result.y.add pos.y
    if finite:
      result.cols = n
      result.rows = n
    else:
      result = PieceMesh()

# ------------------------------------------------------------- the index build ---

var
  buildLock: Lock
  strayBuilds: seq[ptr BuildTask] = @[]
    ## Builds still running when their tracker was closed.
initLock buildLock

proc buildMain(t: ptr BuildTask) {.thread, nimcall.} =
  try:
    t.idx = buildMeshIndex(t.placement)
  except CatchableError:
    t.idx = MeshIndex()
  t.done.store(true, moRelease)

proc release(t: ptr BuildTask) =
  ## Joins a finished build's thread and frees it.
  joinThread(t.thread)
  `=destroy`(t[])
  freeShared(t)

proc sweepBuilds*(): int {.discardable.} =
  ## Frees the builds left behind by closed trackers that have ended; how many still run.
  withLock buildLock:
    var kept: seq[ptr BuildTask] = @[]
    for t in strayBuilds:
      if t.done.load(moAcquire):
        release t
      else:
        kept.add t
    strayBuilds = kept
    result = strayBuilds.len

proc startBuild(t: var UnderlayTracker; picture, serial: int; p: Placement) =
  let task = createShared(BuildTask)
  task.placement = Placement(kind: pkMesh, mesh: p.mesh, pixelSize: p.pixelSize,
    affine: p.affine, step: p.step)
  createThread(task.thread, buildMain, task)
  t.builds.add Build(task: task, picture: picture, serial: serial)

# ------------------------------------------------------------------- the API ---

proc newUnderlayTracker*(queueBytes = QueueBytes; recheck = IdentityEvery): UnderlayTracker =
  ## A tracker with its reader (a thread only when the first list is asked for). At most
  ## `queueBytes` of decoded pieces wait for it; `recheck` is the reader's.
  discard sweepBuilds()
  UnderlayTracker(reader: newUnderlayReader(bound = max(1, queueBytes div PieceBytes),
    recheck = recheck), stalledSent: -1)

proc setOrigin*(t: var UnderlayTracker; origin: MapPoint) =
  ## The origin the vertices of the commands are relative to. A different one makes the next
  ## `poll` give every resident piece's mesh and the preview's again.
  if origin.x != t.origin.x or origin.y != t.origin.y:
    t.origin = origin
    for p in t.pics.mitems:
      p.meshDirty = true

proc dropResident(p: var Pic; cmds: var seq[UnderlayCommand]) =
  ## Gives up every piece of `p` on the GPU.
  for key in p.resident.keys:
    cmds.add UnderlayCommand(kind: ukDropPiece, picture: p.id, key: key)
  p.resident.clear()
  p.empty.clear()
  p.damagedAt.clear()

proc dropPreview(p: var Pic; cmds: var seq[UnderlayCommand]) =
  if p.previewSent:
    cmds.add UnderlayCommand(kind: ukDropPreview, picture: p.id)
  p.previewSent = false
  p.havePreview = false
  p.preview = UnderlayPreview()
  p.previewBytes = 0

proc forget(p: var Pic) =
  ## Nothing is known of what the reader holds for `p`.
  p.served = false
  p.lastList.setLen 0
  p.lastSet.clear()
  p.again.setLen 0
  p.wantedSet.clear()
  p.inView.setLen 0

proc setPicture*(t: var UnderlayTracker; id: int; info: UnderlayInfo;
    placement: Placement; rank = 0) =
  ## Gives (or replaces) a picture: where its file is and how it was identified, its levels
  ## (`info`) and where it lies (`placement`); `rank` orders the pictures (0 is read first).
  ## Call it when a picture was opened or placed again, not every frame. Another file
  ## identity than before is a reopened picture: everything of it is given up and read
  ## again, and a changed or unreadable state ends. The same identity with a new placement
  ## keeps the pixels and gives the meshes again. A picture is shown until `setShown` says
  ## it is not.
  var i = t.pics.find(id)
  if i < 0:
    t.pics.add Pic(id: id, shown: true)
    i = t.pics.high
  template p: untyped = t.pics[i]
  let file = PictureFile(path: info.path, size: info.size, modified: info.modified)
  if p.file.path.len > 0 and not p.file.sameIdentity(file):
    p.dropResident(t.pending)
    p.dropPreview(t.pending)
    p.forget()
    p.blocked = false
  p.file = file
  p.rank = rank
  p.levels.setLen 0
  for l in info.levels:
    p.levels.add LevelSize(width: l.width, height: l.height)
  if p.levels.len == 0 and info.width > 0 and info.height > 0:
    p.levels.add LevelSize(width: info.width, height: info.height)
  p.placement = if info.ok: placement else: Placement(kind: pkRefused)
  inc p.placeSerial
  p.idx = MeshIndex()
  p.idxReady = p.placement.kind != pkMesh
  p.meshDirty = true
  p.listDirty = true
  if p.placement.kind == pkMesh:
    t.startBuild(id, p.placeSerial, p.placement)

proc setShown*(t: var UnderlayTracker; id: int; shown: bool; now: MonoTime) =
  ## Shows or hides a picture. A hidden one asks for nothing, and gives up its reader side
  ## after `hiddenAfter`.
  let i = t.pics.find(id)
  if i >= 0 and t.pics[i].shown != shown:
    t.pics[i].shown = shown
    t.pics[i].hiddenSince = now
    t.pics[i].listDirty = true

proc removePicture*(t: var UnderlayTracker; id: int) =
  ## Forgets a picture: its reader side goes, and `ukRemovePicture` is given.
  let i = t.pics.find(id)
  if i >= 0:
    if t.pics[i].served:
      t.reader.drop(id)
    t.pics.delete i
    t.pending.add UnderlayCommand(kind: ukRemovePicture, picture: id)

proc blockChanged(p: var Pic; text: string; cmds: var seq[UnderlayCommand]) =
  ## The file is not the one that was opened: every piece and the preview go, once.
  if not p.blocked:
    p.dropResident(cmds)
    p.dropPreview(cmds)
    p.lastList.setLen 0
    p.lastSet.clear()
    p.again.setLen 0
    p.blocked = true
    cmds.add message(p.id, mkChanged, text)

proc setPreview*(t: var UnderlayTracker; id: int; preview: sink UnderlayPreview) =
  ## Gives the small copy (`underlayPreviewWork`'s result). It is drawn from the next
  ## `poll`. A failure is said (`mkPreview`), a changed file as for the pieces.
  let i = t.pics.find(id)
  if i >= 0 and not preview.cancelled:
    template p: untyped = t.pics[i]
    if preview.changed:
      p.blockChanged(preview.problem, t.pending)
    elif not preview.ok:
      t.pending.add message(id, mkPreview, preview.problem)
    elif preview.width > 0 and preview.height > 0 and
        preview.rgba.len == preview.width * preview.height * 4:
      p.previewBytes = int64(preview.rgba.len)
      p.preview = preview
      p.havePreview = true
      p.previewSent = false
    else:
      t.pending.add message(id, mkPreview, "the small copy has the wrong size")

proc markLost*(t: var UnderlayTracker; id: int; key: PieceKey) =
  ## The caller does not hold the piece (the GPU layer refused it, or lost it): it is
  ## forgotten here and named in `again` once in the next list.
  let i = t.pics.find(id)
  if i >= 0 and key in t.pics[i].resident:
    t.pics[i].resident.del key
    t.pics[i].again.addUnique key

# -------------------------------------------------------------------- update ---

proc sendList(t: var UnderlayTracker; i: int) =
  ## The wanted pieces of picture `i`, then the tail, to the reader when that is news.
  template p: untyped = t.pics[i]
  var keys: seq[PieceKey] = @[]
  if p.shown and not p.blocked:
    for w in t.found:
      keys.add w.key
  for k in p.lastList:
    if k in p.resident and k notin p.wantedSet:
      keys.add k
  if (p.served or keys.len > 0) and (p.listDirty or p.again.len > 0 or keys != p.lastList):
    if t.reader.want(p.id, p.file, p.rank, p.gen + 1, keys, p.again):
      inc p.gen
      inc t.wants
      p.lastList = keys
      p.lastSet.clear()
      for k in keys:
        p.lastSet.incl k
      p.again.setLen 0
      p.listDirty = false
      p.served = true

proc updatePicture(t: var UnderlayTracker; i: int; view: Bounds; mapPerPixel: float64;
    now: MonoTime; budgetPieces, shownCount: int) =
  template p: untyped = t.pics[i]
  t.found.setLen 0
  p.wantedSet.clear()
  p.inView.setLen 0
  if p.blocked:
    return
  if not p.shown:
    if p.served and now - p.hiddenSince >= t.hiddenAfter:
      t.reader.drop(p.id)
      p.dropResident(t.pending)
      p.forget()
    else:
      t.sendList(i)
    return
  if p.idxReady and p.placement.drawn and p.levels.len > 0:
    p.level = levelFor(p.levels, localPixelSize(p.placement), mapPerPixel)
    let maxCount = clamp(budgetPieces div max(shownCount, 1), 1, MaxWantedPieces)
    let inView = wanted(t.found, t.scratch, p.placement, p.idx, p.levels, p.level, view,
      maxCount, t.ring)
    if inView > maxCount and p.previewSent:
      t.found.setLen 0 # too many pieces for the budget: the preview is drawn
    for w in t.found:
      p.wantedSet.incl w.key
      if not w.ring:
        p.inView.add w.key
      if w.key in p.resident:
        p.resident[w.key].lastUsed = t.frame
    var due: seq[PieceKey] = @[]
    for key, at in p.damagedAt.pairs:
      if key in p.wantedSet and now - at >= t.retryEvery:
        due.add key
    for key in due:
      p.damagedAt.del key
      p.again.addUnique key
    t.sendList(i)

proc update*(t: var UnderlayTracker; view: Bounds; mapPerPixel: float64; now: MonoTime) =
  ## One frame: the pieces of each shown picture the view needs (`view` is the map
  ## rectangle in the placements' coordinates, `mapPerPixel` the map units across a screen
  ## pixel), and the list to the reader when it changed. The reader is never waited for.
  if not t.closed:
    inc t.frame
    var shown = 0
    for p in t.pics:
      if p.shown and not p.blocked:
        inc shown
    let perPiece = pieceBytes(PieceSide, PieceSide)
    let budgetPieces = int(clamp(t.gpuBudget div perPiece, 1'i64, 1'i64 shl 20))
    for i in 0 ..< t.pics.len:
      t.updatePicture(i, view, mapPerPixel, now, budgetPieces, shown)

# ---------------------------------------------------------------------- poll ---

proc pieceCommand(p: var Pic; r: sink PieceReply; origin: MapPoint; frame: int64;
    now: MonoTime; cmds: var seq[UnderlayCommand]) =
  ## A piece the reader read: to the GPU, or into `empty`, or to be asked for again.
  let key = r.key
  if r.width <= 0 or r.height <= 0 or r.rgba.len != r.width * r.height * 4:
    p.empty.incl key
    p.resident.del key
  elif not p.idxReady:
    p.again.addUnique key # the placement is being made again: no vertices now
  else:
    var mesh = PieceMesh()
    if pieceVertices(mesh, p.placement, p.idx, p.levels, key):
      p.empty.excl key
      p.resident[key] = Resident(bytes: pieceBytes(r.width, r.height), stray: mesh.stray,
        lastUsed: frame)
      if r.damaged > 0:
        p.damagedAt[key] = now
      else:
        p.damagedAt.del key
      cmds.add UnderlayCommand(kind: ukPiece, picture: p.id, key: key, width: r.width,
        height: r.height, rgba: move r.rgba, mesh: move mesh, origin: origin)
    else:
      p.empty.incl key # a piece that is not drawn

proc reissueMeshes(p: var Pic; origin: MapPoint; cmds: var seq[UnderlayCommand]) =
  ## Every resident piece's vertices and the preview's, again.
  for key in p.resident.keys:
    var mesh = PieceMesh()
    if pieceVertices(mesh, p.placement, p.idx, p.levels, key):
      p.resident[key].stray = mesh.stray
      cmds.add UnderlayCommand(kind: ukPieceMesh, picture: p.id, key: key, mesh: move mesh,
        origin: origin)
  if p.previewSent:
    let mesh = wholeMesh(p.placement, p.levels[0].width, p.levels[0].height)
    if mesh.cols >= 2:
      cmds.add UnderlayCommand(kind: ukPreviewMesh, picture: p.id, mesh: mesh, origin: origin)

proc sendPreview(p: var Pic; origin: MapPoint; cmds: var seq[UnderlayCommand]) =
  let mesh = if p.levels.len > 0: wholeMesh(p.placement, p.levels[0].width,
    p.levels[0].height) else: PieceMesh()
  if mesh.cols >= 2:
    cmds.add UnderlayCommand(kind: ukPreview, picture: p.id, width: p.preview.width,
      height: p.preview.height, rgba: move p.preview.rgba, sourceWidth: p.preview.sourceWidth,
      sourceHeight: p.preview.sourceHeight, coveredWidth: p.preview.coveredWidth,
      coveredHeight: p.preview.coveredHeight, mesh: mesh, origin: origin)
    p.previewSent = true
    if p.preview.note.len > 0:
      cmds.add message(p.id, mkPreview, p.preview.note)

proc complete(p: Pic): bool =
  ## Every piece in the view has arrived (or is nothing).
  result = true
  for k in p.inView:
    if k notin p.resident and k notin p.empty:
      return false

proc evict(t: var UnderlayTracker; cmds: var seq[UnderlayCommand]) =
  ## Gives up pieces over the budget, the ones not wanted first.
  var total = 0'i64
  for p in t.pics:
    total += p.residentBytes
  if total > t.gpuBudget:
    var kept: seq[KeptPiece] = @[]
    var owners: seq[tuple[pic: int; key: PieceKey]] = @[]
    for i in 0 ..< t.pics.len:
      let whole = t.pics[i].complete
      for key, r in t.pics[i].resident.pairs:
        let protect = t.pics[i].shown and
          (key in t.pics[i].wantedSet or (not whole and key.level > t.pics[i].level))
        kept.add KeptPiece(id: owners.len, levelGap: abs(key.level - t.pics[i].level),
          bytes: r.bytes, lastUsed: r.lastUsed, wanted: protect)
        owners.add (i, key)
    var drops: seq[KeptPiece] = @[]
    chooseDrops(kept, t.gpuBudget, drops)
    for d in drops:
      let (i, key) = owners[d.id]
      t.pics[i].resident.del key
      t.pics[i].again.addUnique key
      cmds.add UnderlayCommand(kind: ukDropPiece, picture: t.pics[i].id, key: key)

proc poll*(t: var UnderlayTracker; now: MonoTime; commands: var seq[UnderlayCommand];
    maxPieces = PiecesPerPoll; maxBytes = BytesPerPoll) =
  ## Takes the replies (at most `maxPieces` pieces, stopping at `maxBytes`) and appends the
  ## commands for the GPU layer to `commands`, in the order to run them.
  if t.closed:
    return
  for c in t.pending.mitems:
    commands.add move(c)
  t.pending.setLen 0
  # finished index builds
  var running: seq[Build] = @[]
  for b in t.builds:
    if b.task.done.load(moAcquire):
      let i = t.pics.find(b.picture)
      if i >= 0 and t.pics[i].placeSerial == b.serial:
        t.pics[i].idx = move b.task.idx
        t.pics[i].idxReady = true
        t.pics[i].meshDirty = true
        t.pics[i].listDirty = true
      release b.task
    else:
      running.add b
  t.builds = running
  # the meshes of the pieces held, when the origin or the placement changed
  for p in t.pics.mitems:
    if p.meshDirty and p.idxReady:
      p.reissueMeshes(t.origin, commands)
      p.meshDirty = false
  # the previews
  for p in t.pics.mitems:
    if p.havePreview and not p.previewSent:
      p.sendPreview(t.origin, commands)
  # the replies
  t.replies.setLen 0
  var pieces = 0
  var bytes = 0
  while pieces < maxPieces and bytes < maxBytes and t.reader.take(t.replies, 1) > 0:
    if t.replies[^1].kind == rkPiece:
      inc pieces
      bytes += t.replies[^1].rgba.len
  for r in t.replies.mitems:
    let i = t.pics.find(r.picture)
    if i >= 0:
      case r.kind
      of rkPiece:
        if not t.pics[i].blocked:
          t.pics[i].pieceCommand(move r, t.origin, t.frame, now, commands)
      of rkChanged:
        t.pics[i].blockChanged(r.note, commands)
      of rkUnreadable:
        if not t.pics[i].blocked:
          t.pics[i].blocked = true
          commands.add message(r.picture, mkUnreadable, r.note)
  t.replies.setLen 0
  let stuck = t.reader.stalled(t.stallAfter)
  if stuck >= 0 and stuck != t.stalledSent:
    commands.add message(stuck, mkStalled, "the drive does not answer")
  t.stalledSent = stuck
  t.evict(commands)

# --------------------------------------------------------------------- query ---

proc isResident*(t: UnderlayTracker; id: int; key: PieceKey): bool =
  ## Whether the caller holds the piece, after the commands given so far.
  let i = t.pics.find(id)
  i >= 0 and key in t.pics[i].resident

proc residentCount*(t: UnderlayTracker; id: int): int =
  ## The pieces of the picture the caller holds.
  let i = t.pics.find(id)
  if i >= 0:
    result = t.pics[i].resident.len

proc gpuBytes*(t: UnderlayTracker): int64 =
  ## The bytes the resident pieces take on the GPU, all pictures.
  for p in t.pics:
    result += p.residentBytes

proc stray*(t: UnderlayTracker; id: int): float64 =
  ## The sum of `PieceMesh.stray` over the picture's resident pieces: how far the drawn
  ## surface may lie from the mesh, for the layer's row. 0 for none.
  let i = t.pics.find(id)
  if i >= 0:
    for r in t.pics[i].resident.values:
      result += r.stray

proc level*(t: UnderlayTracker; id: int): int =
  ## The level drawn at the last `update`.
  let i = t.pics.find(id)
  if i >= 0:
    result = t.pics[i].level

proc wantedKeys*(t: UnderlayTracker; id: int): seq[PieceKey] =
  ## The pieces wanted at the last `update` (in the view and the ring), nearest first.
  let i = t.pics.find(id)
  if i >= 0:
    for k in t.pics[i].lastList:
      if k in t.pics[i].wantedSet:
        result.add k

proc isReady*(t: UnderlayTracker; id: int): bool =
  ## Whether the picture's index is built (always, but for a mesh placement still being
  ## made), so its pieces are asked for.
  let i = t.pics.find(id)
  i >= 0 and t.pics[i].idxReady

proc isServed*(t: UnderlayTracker; id: int): bool =
  ## Whether the reader holds a slot for the picture.
  let i = t.pics.find(id)
  i >= 0 and t.pics[i].served

proc isBlocked*(t: UnderlayTracker; id: int): bool =
  ## Whether the picture changed or cannot be read, so nothing is asked of it.
  let i = t.pics.find(id)
  i >= 0 and t.pics[i].blocked

proc wantsMade*(t: UnderlayTracker): int =
  ## How many lists were given to the reader.
  t.wants

proc waiting*(t: UnderlayTracker): int =
  ## The decoded pieces that wait in the reader for `poll`.
  t.reader.waiting

proc reader*(t: UnderlayTracker): lent UnderlayReader =
  ## The reader, for a test that counts or stops reads.
  t.reader

proc close*(t: var UnderlayTracker; deadline = getMonoTime() + TrackerStopWait): bool
    {.discardable.} =
  ## Stops the reader, waiting until `deadline`: true when it ended; false when a read is
  ## stuck, which is left to end on its own (`sweepStragglers`). A build still running is
  ## left too (`sweepBuilds`). The tracker then does nothing.
  t.closed = true
  result = t.reader.stop(deadline)
  for b in t.builds:
    if b.task.done.load(moAcquire):
      release b.task
    else:
      withLock buildLock:
        strayBuilds.add b.task
  t.builds.setLen 0
  discard sweepStragglers()
  discard sweepBuilds()
