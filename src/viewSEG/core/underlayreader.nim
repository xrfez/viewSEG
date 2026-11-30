## The thread that reads the pieces of the pictures under the map (512 x 512 pixels of
## RGBA each, `tiffpixels.readPiece`), so the UI thread never reads or decodes a block.
## One thread serves every picture (at most `MaxUnderlays`); it starts with the first
## `want` and ends with `stop`.
##
## **What crosses threads.** Requests are plain values (a picture's number and file
## identity, a generation, piece keys). A reply owns its bytes: the `seq[byte]` is made
## on the reader thread, MOVED into the outbox under the lock, and moved out by `take`.
## The open file, its `TiffFile` and its `PieceBuffers` never leave the reader thread
## (they are opened there, on the first piece asked of a picture, and closed there). The
## module shares no `ref`; one lock guards the slots and the outbox and is never held over
## a file call or a decode.
##
## **Wanted list: a latest-wins slot.** `want` gives a picture's list of keys in priority
## order, with a generation. It REPLACES the picture's list at once (one slot a picture,
## so panning cannot build a queue; the memory is the newest list). The reader always
## takes the first key of the highest-ranked picture (lowest `rank`, then lowest number)
## not yet delivered for the newest list. A piece being read when the list changes is
## finished and delivered if its key is in the new list and not delivered for it yet,
## under the new generation; else it is dropped.
##
## **When a piece is sent again.** A key is read once for a picture's service (its epoch).
## A new list keeps the keys as delivered when the previous list of the same epoch had
## them delivered, or their reply still waits in the outbox: the caller that takes and
## wants every frame is not sent what it already has. A key is read again after a `drop`,
## in a new epoch (the file given another path, size or time), when it was not delivered
## under the previous list (it left the list and came back), or when the caller names it
## in `again` (it has lost the piece). A key twice in one list is read once.
##
## **Replies and back-pressure.** `take` moves the waiting replies out. At most `bound`
## pieces (default `DefaultWaiting`, 64: 64 MiB of 1 MiB pieces) wait in the outbox: the
## reader does not start a piece while the bound is reached and goes on when `take`
## makes room, so a UI that does not take holds at most `bound` MiB. A piece in hand when
## the bound is reached is not read: the check is before the read, the reader being the
## only one that adds. Changed and unreadable replies are one short sentence, once per
## picture, and not counted.
##
## **A picture that changed or cannot be read.** The reader `stat`s the file when it first
## serves a picture, again before the first piece of a new list once `recheck` (default
## one second) has passed since the last look (a pan makes a list every frame), and again
## when a piece comes back damaged or a piece of the picture is empty. A look skipped for
## `recheck` is owed: it is made before the first piece served once `recheck` has passed,
## also within one list, and when the reader has nothing to do it waits for the time it
## is due and makes it, so a change is reported although no later `want` comes. A reader
## makes at most one look at the open and one more for each `recheck` it is working or
## waiting for a picture. A file replaced by one of the same size and time is not noticed;
## pieces delivered before the report may be of the new file, so on `rkChanged` the caller
## throws away every piece of that picture.
##
## **What the caller does.**
## - Keep every `rkPiece`, whatever its `gen`: a reply taken after a newer `want` carries
##   the older generation, and its key counts as sent. A caller that must discard one
##   names the key in `again` in its next `want`.
## - Name a lost piece in `again` once, in the next `want` after losing it, not in every
##   `want`.
## - A damaged piece counts as sent. A retry is `again`, and it reads all the blocks of the
##   piece again, so the caller limits its retries.
## - After `drop`, or a `want` for the picture with another path, size or time, every piece
##   is read again.
## - Width 0 means nothing there, and counts as sent.
## - On `rkChanged` throw away every piece of that picture, not only later ones. A size or modification time other than the
## one `want` gave (`PictureFile`) is one `rkChanged` reply; a file that is gone or cannot
## be opened or parsed is one `rkUnreadable` reply. Its handle is closed, and no more
## pieces are read for it until the caller drops it, or wants it with another path, size
## or time (a reopened picture).
##
## **Drop.** `drop` ends the picture's slot and removes its waiting replies, under the
## lock: from the moment it returns, `take` gives nothing for it, and a piece in hand is
## discarded when it comes back. The reader closes the handle at its next turn.
##
## **Stop.** `stop(deadline)` refuses new requests, wakes the reader and waits until the
## deadline. The reader ends between pieces, closing every handle. When a read is stuck
## (a drive that does not answer) the wait ends at the deadline and `stop` says false:
## the thread is left to end on its own, with its memory (the shared object is not freed,
## as `DiskIo` does), and closes its handles if the read ever returns. `stalled` says
## which picture the read in hand belongs to once it has run past a time, so the caller
## can say the drive does not answer. One stuck read holds every picture of this reader.
## An abandoned reader's waiting pieces and wanted lists are dropped at once (a read that
## returns later delivers nothing), and its object goes on a list of stragglers, which
## keeps it reachable; `sweepStragglers` (also called by `stop` and `newUnderlayReader`)
## joins and frees those whose thread has ended and whose handle is gone. Call it at the
## quit, after the handles are destroyed. `=destroy` calls `stop`, so it may wait the
## whole default deadline when a read is stuck: stop a reader with a short deadline
## before destroying it in a session.
##
## **Memory, worst case.** The decoded-block cache is 64 MiB in all (`ReaderCacheTotal`),
## shared evenly by the open pictures and re-split when one opens or closes. Pieces waiting
## in the outbox: at most `bound`, 64 MiB at the default. The piece in hand: 1 MiB. Each
## open picture also keeps one compressed and one decoded block buffer (usually under
## 1 MiB, at most `MaxBlockBytes` each) and its offset pages; eight pictures hold over
## 600 MiB only when their blocks are 64 MiB. A picture's list is 25 bytes a key.
##
## **Checked by a model.** `docs/models/underlayreader.nif`, a TLA-style model
## (tlanif) of the slot, the piece in hand, the bound, the epoch of a reopened picture, the
## sleep on the condition and stop with a read stuck, found no flaw; each guard (the epoch
## on delivery, the purge at drop, the bound, the signals of want, take and stop, the
## check-and-sleep in one lock region, closing at the end, keeping the memory of a stuck
## thread, the delivered flags kept only within an epoch) was shown load-bearing. It has an
## untimed wait and one picture with two keys; the order of keys, the identity checks and
## the rate limit are covered by tests.

import std/[hashes, locks, monotimes, os, sets, times]
import ./[filesystem, threads, timedwait, tiffpixels, tiffread, underlays, underlaytiles]

const
  DefaultWaiting* = 64
    ## Pieces that may wait undelivered: 64 MiB.
  PieceBytes* = MaxPieceSide * MaxPieceSide * 4
    ## The bytes of a whole piece.
  ReaderStopWait* = initDuration(milliseconds = 800)
    ## How long `stop` waits for the thread by default.
  ReaderCacheTotal* = 64 shl 20
    ## The decoded blocks kept in all, shared by the open pictures.
  IdentityEvery* = initDuration(seconds = 1)
    ## The least time between two looks at a picture's file for the identity.

type
  PictureFile* = object
    ## The file as the caller knows it: where it is and how it was identified when opened.
    path*: string
    size*: int64
    modified*: Time

  ReplyKind* = enum
    rkPiece      ## a piece, in `rgba`
    rkChanged    ## the file is not the one that was opened; `note` says so
    rkUnreadable ## the file cannot be read; `note` says why

  PieceReply* = object
    picture*: int
    gen*: int
      ## The generation of the list the piece was delivered for.
    kind*: ReplyKind
    key*: PieceKey
    width*, height*: int
      ## The piece's pixels (a piece at the edge is smaller than 512). 0 when the key lies
      ## outside the picture or names no picture: the reply is then an `rkPiece` with no
      ## bytes and a note, and the caller treats it as nothing there.
    rgba*: seq[byte]
      ## `width * height * 4` bytes, premultiplied; moved to the caller by `take`.
    damaged*: int
      ## Blocks of the piece that are transparent because they could not be read.
    note*: string
      ## The first damaged block in words, or, of a changed or unreadable picture, why.

  Slot = object
    id, epoch, rank, gen, ver, cursor: int
    file: PictureFile
    keys: seq[PieceKey]
    done: seq[bool]
    failed: bool

  Job = object
    id, epoch, ver, gen: int
    key: PieceKey
    file: PictureFile

  ReaderObj = object
    lock: Lock
    wake: Cond
    slots: seq[Slot]
    outbox: seq[PieceReply]
    pieces: int   ## the `rkPiece` replies in `outbox`
    bound: int
    recheck: Duration
    serial: int
    quit, started, ended, abandoned, orphan: bool
      ## `orphan`: the handle of an abandoned reader is gone
    reading: bool ## the reader is in the read of the piece of `readId`
    readId: int
    readSince: MonoTime
    thread: Thread[ptr ReaderObj]

  UnderlayReader* = object
    ## The piece reader. Move-only; destroying it stops the thread. A default
    ## `UnderlayReader` is none: requests given to it are refused.
    p: ptr ReaderObj

  OpenPic = object
    ## A picture on the reader thread.
    id, epoch, checked: int
    checkedAt: MonoTime
    owed: bool ## a look at the file was skipped (see `recheck`) and is still to be made
    file: PictureFile
    f: File
    path: string
    tf: TiffFile
    bufs: PieceBuffers

  Outcome = enum
    oOk, oChanged, oUnreadable

proc `=destroy`*(x: UnderlayReader)
proc `=wasMoved`*(x: var UnderlayReader) {.inline.} =
  x.p = nil
proc `=copy`*(dest: var UnderlayReader; src: UnderlayReader) {.error.}
proc `=dup`*(src: UnderlayReader): UnderlayReader {.error.}

# ------------------------------------------------------------------ helpers ---

func same(a, b: PictureFile): bool =
  a.path == b.path and a.size == b.size and a.modified == b.modified

func `==`(a, b: PieceKey): bool =
  a.level == b.level and a.col == b.col and a.row == b.row

func hash(k: PieceKey): Hash =
  hash((k.level, k.col, k.row))

func find(slots: openArray[Slot]; id: int): int =
  result = -1
  for i in 0 ..< slots.len:
    if slots[i].id == id:
      return i

func nextUndone(s: var Slot): int =
  ## The first key of `s` not yet delivered, or -1.
  while s.cursor < s.keys.len and s.done[s.cursor]:
    inc s.cursor
  result = if s.cursor < s.keys.len: s.cursor else: -1

proc purge(d: ptr ReaderObj; id: int) =
  ## Removes the waiting replies of picture `id` (the lock held).
  var kept: seq[PieceReply] = @[]
  for i in 0 ..< d.outbox.len:
    if d.outbox[i].picture == id:
      if d.outbox[i].kind == rkPiece: dec d.pieces
    else:
      kept.add move(d.outbox[i])
  d.outbox = move kept

proc nameOf(path: string): string =
  result = path.extractFilename
  if result.len == 0: result = path

proc pick(d: ptr ReaderObj; job: var Job): bool =
  ## The first undelivered key of the highest-ranked picture, unless the outbox is full
  ## (the lock held).
  if d.pieces >= d.bound:
    return false
  var best = -1
  for i in 0 ..< d.slots.len:
    if not d.slots[i].failed and d.slots[i].nextUndone >= 0:
      if best < 0 or d.slots[i].rank < d.slots[best].rank or
          (d.slots[i].rank == d.slots[best].rank and d.slots[i].id < d.slots[best].id):
        best = i
  if best >= 0:
    job = Job(id: d.slots[best].id, epoch: d.slots[best].epoch, ver: d.slots[best].ver,
      gen: d.slots[best].gen, key: d.slots[best].keys[d.slots[best].cursor],
      file: d.slots[best].file)
    result = true

func alive(d: ptr ReaderObj; id, epoch: int): bool =
  let i = d.slots.find(id)
  i >= 0 and d.slots[i].epoch == epoch

# ------------------------------------------------------------- reader thread ---

proc fileSource(f: File; path: string; size: int64): TiffSource =
  ## The bytes of an open file; a short or failed read gives an empty seq, which
  ## `openTiff` and `readPiece` answer with a sentence.
  TiffSource(size: size, read: proc (off: int64; n: int): seq[byte] {.gcsafe, raises: [].} =
    if n > 0:
      var b = newSeq[byte](n)
      try:
        f.setFilePos(off)
        if fs.readBuffer(f, path, addr b[0], n) == n:
          result = move b
      except CatchableError:
        discard)

proc closePic(o: var OpenPic) =
  if o.f != nil:
    close(o.f)
    o.f = nil
  o.tf = TiffFile()
  o.bufs.reset()

proc ceilMs(d: Duration): int =
  int(clamp((d.inNanoseconds + 999_999) div 1_000_000, 0, int64(int32.high)))

proc resplit(opened: var seq[OpenPic]) =
  ## Shares the decoded-block budget evenly among the open pictures.
  if opened.len > 0:
    let each = ReaderCacheTotal div opened.len
    for i in 0 ..< opened.len:
      opened[i].bufs.setCacheBudget(each)

proc closeOpen(opened: var seq[OpenPic]; id: int) =
  for i in 0 ..< opened.len:
    if opened[i].id == id:
      closePic(opened[i])
      opened.delete i
      resplit(opened)
      return

proc lookAt(file: PictureFile; why: var string): Outcome =
  ## Whether the file is the one that was opened.
  let name = nameOf(file.path)
  try:
    let info = fs.getFileInfo(file.path)
    if info.kind in {pcDir, pcLinkToDir}:
      why = name & " is a folder, not an underlay file."
      result = oUnreadable
    elif info.size != file.size or info.lastWriteTime != file.modified:
      why = name & " has changed since it was opened."
      result = oChanged
  except OSError:
    if fs.fileExists(file.path):
      why = name & " cannot be looked at."
    else:
      why = name & " is not found."
    result = oUnreadable
  except CatchableError:
    why = name & " cannot be looked at."
    result = oUnreadable

proc openPicture(job: Job; pic: var OpenPic; why: var string): Outcome =
  ## Opens the file and its structure on this thread.
  pic = OpenPic(id: job.id, epoch: job.epoch, checked: job.ver, checkedAt: getMonoTime(),
    file: job.file, path: job.file.path)
  result = lookAt(job.file, why)
  if result != oOk:
    return
  let name = nameOf(job.file.path)
  try:
    if not fs.open(pic.f, job.file.path):
      why = name & " cannot be opened."
      return oUnreadable
  except CatchableError:
    why = name & " cannot be opened."
    return oUnreadable
  var refusal = TiffRefusal()
  if not openTiff(fileSource(pic.f, job.file.path, job.file.size), name, pic.tf, refusal):
    why = refusal.text
    result = oUnreadable

proc deliver(d: ptr ReaderObj; job: Job; reply: sink PieceReply) =
  ## Hands the piece over when its slot is the one it was read for and its key is wanted
  ## and not yet delivered; else it is dropped.
  withLock d.lock:
    let i = d.slots.find(job.id)
    if i >= 0 and d.slots[i].epoch == job.epoch:
      var k = d.slots[i].cursor
      while k < d.slots[i].keys.len and not (d.slots[i].keys[k] == job.key and
          not d.slots[i].done[k]):
        inc k
      if k < d.slots[i].keys.len:
        d.slots[i].done[k] = true
        var r = reply
        r.gen = d.slots[i].gen
        d.outbox.add move(r)
        inc d.pieces

proc fail(d: ptr ReaderObj; job: Job; kind: ReplyKind; why: string) =
  ## Reports a picture once and stops its requests.
  withLock d.lock:
    let i = d.slots.find(job.id)
    if i >= 0 and d.slots[i].epoch == job.epoch and not d.slots[i].failed:
      d.slots[i].failed = true
      d.outbox.add PieceReply(picture: job.id, gen: d.slots[i].gen, kind: kind, note: why)

proc readOne(pic: var OpenPic; job: Job): PieceReply =
  ## Reads the piece of `job`; never raises.
  result = PieceReply(picture: job.id, gen: job.gen, kind: rkPiece, key: job.key)
  let level = job.key.level
  if level < 0 or level >= pic.tf.images.len:
    result.note = "there is no level " & $level
    return
  let img = pic.tf.images[level]
  let
    x0 = job.key.col * MaxPieceSide
    y0 = job.key.row * MaxPieceSide
  if job.key.col < 0 or job.key.row < 0 or x0 >= img.width or y0 >= img.height:
    result.note = "the piece lies outside the underlay"
    return
  let
    w = min(MaxPieceSide, img.width - x0)
    h = min(MaxPieceSide, img.height - y0)
  var rgba = newSeq[byte](w * h * 4)
  let got = readPiece(pic.tf, level, x0, y0, w, h, rgba, pic.bufs)
  result.width = w
  result.height = h
  result.damaged = got.damaged
  result.note = got.note
  if got.ok:
    result.rgba = move rgba

proc serve(d: ptr ReaderObj; opened: var seq[OpenPic]; job: Job) =
  var why = ""
  var outcome = oOk
  var at = -1
  for i in 0 ..< opened.len:
    if opened[i].id == job.id:
      at = i
  if at >= 0 and opened[at].epoch != job.epoch:
    closeOpen(opened, job.id)
    at = -1
  if at < 0:
    var pic = OpenPic()
    outcome = openPicture(job, pic, why)
    if outcome == oOk:
      opened.add move(pic)
      at = opened.high
      resplit(opened)
    else:
      closePic(pic)
  elif opened[at].checked != job.ver or opened[at].owed:
    if getMonoTime() - opened[at].checkedAt >= d.recheck:
      opened[at].checked = job.ver
      opened[at].checkedAt = getMonoTime()
      opened[at].owed = false
      outcome = lookAt(job.file, why)
    else:
      opened[at].owed = true # made once `recheck` has passed, at the latest when idle
  if outcome == oOk:
    var reply = readOne(opened[at], job)
    if reply.damaged > 0 or (reply.width > 0 and reply.rgba.len == 0):
      outcome = lookAt(job.file, why) # a block that cannot be read: has the file gone or changed?
    if outcome == oOk:
      d.deliver(job, reply)
  if outcome != oOk:
    closeOpen(opened, job.id)
    d.fail(job, if outcome == oChanged: rkChanged else: rkUnreadable, why)

proc run(d: ptr ReaderObj) {.thread.} =
  markWorkerThread()
  var opened: seq[OpenPic] = @[]
  try:
    while true:
      var job = Job()
      var have, stop = false
      var stale: seq[int] = @[]
      var owing: seq[int] = @[] # pictures whose skipped look is now due
      withLock d.lock:
        while true:
          stop = d.quit
          stale.setLen 0
          for i in 0 ..< opened.len:
            if not d.alive(opened[i].id, opened[i].epoch):
              stale.add opened[i].id
          if stop or stale.len > 0:
            break
          have = d.pick(job)
          if have:
            d.reading = true
            d.readId = job.id
            d.readSince = getMonoTime()
            break
          # idle: a look that was skipped is made when due (a change within `recheck` of the
          # last look must not go unreported when no later list comes)
          let now = getMonoTime()
          var soon = initDuration(days = 1)
          owing.setLen 0
          for i in 0 ..< opened.len:
            if opened[i].owed:
              let left = opened[i].checkedAt + d.recheck - now
              if left <= DurationZero:
                owing.add opened[i].id
              else:
                soon = min(soon, left)
          if owing.len > 0:
            break
          if soon < initDuration(days = 1):
            waitFor(d.wake, d.lock, ceilMs(soon))
          else:
            wait(d.wake, d.lock)
      for id in stale:
        closeOpen(opened, id)
      if stop:
        break
      for id in owing:
        for i in 0 ..< opened.len:
          if opened[i].id == id:
            var why = ""
            opened[i].owed = false
            opened[i].checkedAt = getMonoTime()
            let outcome = lookAt(opened[i].file, why)
            if outcome != oOk:
              let job = Job(id: id, epoch: opened[i].epoch)
              closeOpen(opened, id)
              d.fail(job, if outcome == oChanged: rkChanged else: rkUnreadable, why)
            break
      if have:
        try:
          d.serve(opened, job)
        except CatchableError:
          d.fail(job, rkUnreadable, nameOf(job.file.path) & " cannot be read.")
        withLock d.lock:
          d.reading = false
  finally:
    for i in 0 ..< opened.len:
      closePic(opened[i])
    opened.setLen 0
    clearCycleRoots()
    withLock d.lock:
      d.ended = true

# --------------------------------------------------------------- the handle ---

var
  stragLock: Lock
  stragglers: seq[ptr ReaderObj] = @[]
    ## Abandoned readers: their thread was stuck in a read when `stop` gave up on it.
initLock stragLock

proc sweepStragglers*(): int {.discardable.} =
  ## Joins and frees the abandoned readers whose thread has ended and whose handle is
  ## destroyed; the number still left (a stuck read, or a handle still alive).
  withLock stragLock:
    var kept: seq[ptr ReaderObj] = @[]
    for p in stragglers:
      var gone = false
      withLock p.lock:
        gone = p.ended and p.orphan
      if gone:
        joinThread(p.thread)
        deinitCond(p.wake)
        deinitLock(p.lock)
        `=destroy`(p[])
        deallocShared(p)
      else:
        kept.add p
    stragglers = kept
    result = stragglers.len

proc newUnderlayReader*(bound = DefaultWaiting; recheck = IdentityEvery): UnderlayReader =
  ## A reader with no thread yet: it starts with the first `want`. At most `bound` pieces
  ## wait undelivered. The file of a picture is looked at again for its identity at most
  ## every `recheck`.
  discard sweepStragglers()
  let p = cast[ptr ReaderObj](allocShared0(sizeof(ReaderObj)))
  initLock p.lock
  initCond p.wake
  p.bound = max(bound, 1)
  p.recheck = recheck
  UnderlayReader(p: p)

proc want*(r: UnderlayReader; picture: int; file: PictureFile; rank, gen: int;
    keys: openArray[PieceKey]; again: openArray[PieceKey] = []): bool =
  ## Sets the pieces wanted of `picture`, in priority order, replacing its list; `rank`
  ## orders pictures (0 the top picture is read first). A key already delivered for the
  ## picture (see the module comment) is not read again unless it is in `again`, the
  ## pieces the caller has lost. A picture whose `file` differs from the last given is a
  ## reopened one: its failure is forgotten and its replies removed. False when the
  ## reader is stopped or none, or `MaxUnderlays` pictures are already served. Never waits
  ## for the reader.
  if r.p == nil:
    return false
  result = true
  withLock r.p.lock:
    if r.p.quit or r.p.abandoned:
      return false
    var i = r.p.slots.find(picture)
    var held = initHashSet[PieceKey]() # keys the caller has already been sent
    if i < 0:
      if r.p.slots.len >= MaxUnderlays:
        return false
      r.p.slots.add Slot(id: picture)
      i = r.p.slots.high
      inc r.p.serial
      r.p.slots[i].epoch = r.p.serial
      r.p.slots[i].file = file
    elif not r.p.slots[i].file.same(file):
      r.p.purge(picture)
      inc r.p.serial
      r.p.slots[i].epoch = r.p.serial
      r.p.slots[i].file = file
      r.p.slots[i].failed = false
    else:
      for k in 0 ..< r.p.slots[i].keys.len:
        if r.p.slots[i].done[k]:
          held.incl r.p.slots[i].keys[k]
      for j in 0 ..< r.p.outbox.len:
        if r.p.outbox[j].picture == picture and r.p.outbox[j].kind == rkPiece:
          held.incl r.p.outbox[j].key
      for k in again:
        held.excl k
    inc r.p.serial
    r.p.slots[i].ver = r.p.serial
    r.p.slots[i].rank = rank
    r.p.slots[i].gen = gen
    r.p.slots[i].cursor = 0
    r.p.slots[i].keys.setLen keys.len
    r.p.slots[i].done = newSeq[bool](keys.len)
    var seen = initHashSet[PieceKey]()
    for k in 0 ..< keys.len:
      r.p.slots[i].keys[k] = keys[k]
      r.p.slots[i].done[k] = seen.containsOrIncl(keys[k]) or keys[k] in held
    if not r.p.started:
      createThread(r.p.thread, run, r.p)
      r.p.started = true
    signal r.p.wake

proc drop*(r: UnderlayReader; picture: int) =
  ## Ends the picture's service. When it returns, `take` gives nothing more for it.
  if r.p == nil:
    return
  withLock r.p.lock:
    let i = r.p.slots.find(picture)
    if i >= 0:
      r.p.slots.delete i
    r.p.purge(picture)
    signal r.p.wake

proc take*(r: UnderlayReader; dest: var seq[PieceReply]; limit = high(int)): int =
  ## Moves up to `limit` waiting replies, oldest first, to the end of `dest`; their
  ## number. Makes room for the reader.
  if r.p == nil:
    return 0
  withLock r.p.lock:
    let n = max(0, min(limit, r.p.outbox.len))
    for i in 0 ..< n:
      if r.p.outbox[i].kind == rkPiece: dec r.p.pieces
      dest.add move(r.p.outbox[i])
    if n > 0:
      var rest: seq[PieceReply] = @[]
      for i in n ..< r.p.outbox.len:
        rest.add move(r.p.outbox[i])
      r.p.outbox = move rest
      signal r.p.wake
    result = n

proc waiting*(r: UnderlayReader): int =
  ## Pieces waiting undelivered.
  if r.p == nil:
    return 0
  withLock r.p.lock:
    result = r.p.pieces

proc stalled*(r: UnderlayReader; after: Duration): int =
  ## The picture of the read in hand when it has lasted `after` or more; -1 for none.
  result = -1
  if r.p != nil:
    withLock r.p.lock:
      if r.p.reading and getMonoTime() - r.p.readSince >= after:
        result = r.p.readId

proc running*(r: UnderlayReader): bool =
  ## Whether the thread was started and has not been stopped.
  r.p != nil and r.p.started and not r.p.abandoned

proc stop*(r: UnderlayReader; deadline = getMonoTime() + ReaderStopWait): bool {.discardable.} =
  ## Refuses new requests and ends the thread, waiting for it until `deadline`: true when
  ## it has ended and been joined; false when a read held it (it is then left to end on
  ## its own, with its memory). Idempotent.
  if r.p == nil or not r.p.started:
    if r.p != nil:
      withLock r.p.lock:
        r.p.quit = true
    return true
  if r.p.abandoned:
    return false
  withLock r.p.lock:
    r.p.quit = true
    signal r.p.wake
  var ended = false
  while true:
    withLock r.p.lock:
      ended = r.p.ended
    if ended or getMonoTime() >= deadline:
      break
    sleep 1
  if ended:
    joinThread(r.p.thread)
    r.p.started = false
  else:
    withLock r.p.lock: # a read that returns later finds nothing to deliver to
      r.p.abandoned = true
      r.p.outbox.setLen 0
      r.p.pieces = 0
      r.p.slots.setLen 0
    withLock stragLock:
      stragglers.add r.p
  discard sweepStragglers()
  ended

proc `=destroy`*(x: UnderlayReader) =
  ## Stops the thread (waiting at most `ReaderStopWait`), and frees the shared object, or,
  ## when a read holds the thread, leaves it to `sweepStragglers`.
  if x.p != nil:
    discard x.stop()
    if x.p.abandoned:
      withLock x.p.lock:
        x.p.orphan = true
    elif not x.p.started:
      deinitCond(x.p.wake)
      deinitLock(x.p.lock)
      `=destroy`(x.p[])
      deallocShared(x.p)
