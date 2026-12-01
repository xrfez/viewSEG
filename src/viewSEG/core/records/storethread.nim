## The one thread that owns every connection to a records database (`schema`), so
## that no other thread opens, waits on or holds a `Database`. Shaped like
## `core/diskio`: a shared-heap object, a lock and a condition, and `stop` with a
## deadline.
##
## **What crosses threads.** Requests and answers are plain values (`storeprotocol`):
## strings, integers, and sequences of the value types of `queries`. A request is
## moved into the queue under the lock (a push, so the caller never waits for a
## disk); an answer is moved to the program's inbox as a message (`Poster`), or to
## the job thread that `ask`ed. No `Database`, `Statement` or `ref` ever leaves the
## thread: `Slot`, which holds a connection, exists only on it, and the statements
## of `queries` are locals that end before the proc returns, so a connection is
## never closed with a statement alive (the file is then off `isStoreFile`'s list).
##
## **Two classes.** Interactive requests (open, close, lookup, contents by id,
## write, fence) are taken before bulk ones (bulk write, page, plan). A bulk
## write is a list of chunks, each its own transaction; between two chunks the
## thread takes every interactive request waiting, so a lookup waits for at most one
## chunk. Interactive requests are answered in the order handed in, and a read sees
## every write handed in before it (a run of consecutive writes is committed
## before the read that follows it). Bulk work may be overtaken by interactive
## writes, so a bulk write accepts only GUARDED writes, which a newer value cannot
## lose to: edits (compare-and-set), `setFull`, a treat part only if what is stored
## is older (`wkTreatIfOlder`), a sighting that never moves `seen_at` backwards
## (`wkSightingIfNewer`), a content, a touch, a pause. `bulkWriteRequest` refuses
## the others (a `Defect`: the caller's mistake).
##
## **Group commit.** The thread takes the whole interactive queue at once (a turn).
## A run of consecutive writes in it, to one database, is ONE `writing` transaction,
## one change number. Each request's writes are in a SAVEPOINT of their own: a
## `StoreError` rolls that request back (each of its writes is answered `failed`
## with the words) and the others in the run stand. If the commit itself fails,
## every write of the run is answered `failed`. The thread goes on.
##
## **Edit writes and the caller's protocol.** There is no coalescing: every edit
## write is applied in the order handed in, with its own `expected`, and answered
## with its own outcome and revision. A caller that hands in write B before A's
## answer arrived counts up: B expects what A expected, plus one. If A's content is
## gone, B is gone too; if A conflicts because another program wrote ONCE since, B
## expects that program's revision and is written over its row unmerged, so a caller
## that must not lose another's write keeps one edits write of a content in flight
## at a time (the program does, but at the quit) and resolves a conflict from the
## stored row in the answer. Two callers who both expect revision r get one
## `ewWritten` and one `ewConflict`, whether their writes fall in one turn or two.
##
## **Answers.** Each request has an id (`send`, `ask`); its answer carries it, with
## the store's id, so a receiver drops one it no longer waits for. A database
## that could not be opened is `ssUnavailable` with the reason, and every request
## for it is answered `akUnavailable` at once, never queued behind it. Open runs on
## this thread (it may wait up to 30 s on a busy file); a `StoreBusy` while
## creating a new file (two programs making it at once) is tried again a few times.
##
## **Links.** A `StoreLink` (`link`) is a copyable handle a job's closure carries to
## `send` and `ask` from its thread: a count on the shared object keeps it alive
## while a link does (a job left to a drive that does not answer may outlive the
## thread), and a link to a thread that has stopped is answered `akUnavailable`.
##
## **Ask.** `ask` is for job threads: it goes through the same queue, so its answer
## reflects every write handed in before it, and it waits up to a deadline. The
## waiter is a small shared object with two counts (the asker's and the thread's)
## and a state word under its own lock: at the deadline the asker marks it
## abandoned and lets go; the thread's later answer finds it abandoned, is
## dropped, and the last count frees the waiter. A timeout does not cancel the
## request: a write asked for may still be made. `ask` refuses (a `Defect`) to
## run on the store thread, where it would wait for itself.
##
## **Polling.** About once a second, between turns, the thread reads
## `data_version` of each open connection; when another connection committed, it
## reads the contents changed since the last change number it knows (at most
## `MaxChanged` of them) and posts `mkRecordsChanged` with those ids, then takes the
## database's current change number as known. Its own commits do not move its
## `data_version`, and a change number that follows its own is taken as its own.
## The same poll writes a project's records back when one is due.
##
## **Write-back.** A snapshot of the working database (`makeFolderCopy`) is handed
## to the disk thread (`placeDb`), which puts it in the project folder only when the
## file there is still the one this computer last wrote. The counters move only when
## that place is reported (`rqPlaced`) and the copy id is the one outstanding. One
## place is outstanding at a time. A close that arrives while one is outstanding waits
## for that place, then hands a new snapshot if the working copy is still ahead, and
## the answer names that later snapshot. A write accepted after the close was asked is
## in it, or refused with the closing words if it arrived after that snapshot was handed.
## When the snapshot fails, the close answers with the error, once, and does not claim
## placing; a write queued while the snapshot was made is kept in the local database,
## which the failed copy left open, or refused with the closing words if that database
## can no longer take a write. It happens when a close
## or a bulk write asks,
## on a snapshot request, at once after an open that says so, and a short while
## after the last commit that held the user's work. A quit during the snapshot,
## before it is handed over, removes the snapshot and puts the pending rows back;
## it does not wait for a place already handed over.
##
## **Stop.** `stop(deadline)` refuses further requests, then: interactive requests
## still queued are run, and their writes committed; a bulk request is dropped at
## the next chunk boundary (answered `akDropped`, the chunks done counted), and the
## chunk in hand is finished; then the connections are closed and the thread is
## joined. A transaction is never left open: only the thread ends one. When the
## deadline passes first, `stop` says so (false) and leaves the thread to end on its
## own (`stuckOn` says what it is held on); a quit with the process killed leaves
## SQLite's own crash recovery.
##
## **Checked by a model.** A small TLA-style model (tlanif) of the waiter and its
## two counts, the two queue classes, the stop (drain the interactive queue, refuse
## after quit, drop the bulk) and the check-and-sleep under the lock found no flaw,
## and each of those guards was shown load-bearing. It has an untimed wait (the
## timed wait of the poll only wakes earlier). It does NOT cover the poll,
## `data_version`, the savepoints or the open retry; tests cover those.
##
## **Known limits.** `open` runs on this thread and may wait up to 30 s on a file
## another program holds: every other database's requests wait meanwhile.

import std/[atomics, locks, monotimes, options, os, times]
import ../[inbox, threads, timedwait]
import ../diskio
import ../filesystem
import ../store/db
import ./[queries, schema, storeprotocol, travelnames, travelopen, travelstore]

const
  StoreStopWait* = initDuration(seconds = 5)
    ## how long `stop` waits for the thread by default
  MaxChanged = 10_000 ## more contents than this in one report: `overflow`, no list
  OpenRetries = 5
  OpenRetryMs = 200

var storeBusyMs* = 30_000
  ## how long a connection waits for another program's write lock before a write fails
  ## (`db.open`'s `busyMs`); set before a thread opens a database (a test shortens it)

var pollEveryMs* = 1_000
  ## how often the thread looks for another program's writes and a due write-back;
  ## a test shortens it so a "nothing happened" wait is past a poll, not a second

proc pollEvery(): Duration =
  initDuration(milliseconds = pollEveryMs)

var travelIdleMs* = 30_000
  ## how long after the last commit that held the user's work a write-back becomes due;
  ## a test shortens it

var walTruncates* = 0
  ## how many closes ran `wal_checkpoint(TRUNCATE)`. Only a close asked with `truncate`
  ## does; an ordinary close does not.

var travelBackoffMs* = [30_000, 60_000, 120_000, 300_000]
  ## how long after a failed place the next try waits, then the next, and so on (the last
  ## is kept); a test shortens them

var travelSkipPlace* = false
  ## Tests: after a snapshot, do not hand it over and do not undo it (a crash between the
  ## snapshot and the handing over).

var travelGateWriteBack* = false
  ## Tests: a due write-back waits in the poll until `travelGateGo` is set, after setting
  ## `travelGateEntered`, so a request can be queued before the snapshot starts.
var travelGateEntered*: Atomic[int]
var travelGateGo*: Atomic[int]
var travelFailAhead* = false
  ## Tests: reading whether a write-back is owed raises, so the error is said and the
  ## write-back stays due.
var travelFailConfirm* = false
  ## Tests: the confirmation's meta write raises, so the real error is kept.
var pauseGate* = false
  ## Tests: a `pauseOp` waits until `pauseRelease` reaches its hit, so the test can queue
  ## work while the chunk is in hand, instead of sleeping a fixed time.
var pauseHits*: Atomic[int]
var pauseRelease*: Atomic[int]

const
  ProjectFile = "project.nif"
    ## the file a project folder has when it is really there (an empty mount is not)
  UserWork = {wkEdits, wkTreat, wkTreatIfOlder, wkMake, wkJoin, wkRemove, wkRemoveApart}
    ## commits of these move the idle time; a touch, a sighting, a content or a hash does not
  DivergenceWhy = "The folder's records.vsdb was changed by another computer or replaced " &
    "since this one read it. This computer's records are kept here and set aside and " &
    "offered for import when the project is next opened. Working on one project from two " &
    "computers at once is not supported."
  StampLostWhy = "The records were written into the project folder, but the folder could " &
    "not be looked at afterwards. Nothing more is written back in this run."
  NoDiskWhy = "There is no disk thread, so nothing is written back."
  ClosingWrite = "the database is closing, so this write is not kept"

type
  Waiter = object
    lock: Lock
    ready: Cond
    state: int ## 0 waiting, 1 answered, 2 abandoned by the asker
    refs: int  ## the asker's and the thread's; changed atomically
    answer: Answer

  Queued = object
    req: Request
    id: RequestId
    waiter: ptr Waiter ## nil for a request answered through the inbox

  StoreObj = object
    lock: Lock
    changed, over: Cond
    inter, bulk: seq[Queued]
    quit, started, ended, abandoned: bool
    nextStore: int32
    nextRequest: uint64
    busy: bool
    current: string  ## `busy`: what the thread is doing
    poster: Poster
    thread: Thread[ptr StoreObj]
    links: int       ## the `StoreThread` and every `StoreLink`; changed atomically
    disk: ptr DiskIo ## not owned; nil means nothing is written back

  StoreThread* = object
    ## The store thread. Move-only; destroying it stops the thread. A default
    ## `StoreThread` is none: requests given to it are refused.
    p: ptr StoreObj

  StoreLink* = object
    ## A handle of the store thread for a job's thread (`link`): copyable, it keeps the
    ## shared object alive. A default `StoreLink` is none: requests given to it are refused.
    p: ptr StoreObj

  Slot = object
    ## One database, on the thread.
    id: StoreId
    path: string
    kind: StoreKind
    state: StoreState
    why: string
    db: Database
    travel: TravelStatus   ## a project's records: how they were opened
    view: string           ## a read-only view file made at the open, removed at the close
    lastSeq: int64         ## the highest change number this thread knows of
    lastVersion: int64     ## `data_version` as last read
    projectFolder: string  ## the project folder a write-back places into; "" for none
    keyFolder: string      ## the working copies' folder, where a snapshot is made
    due: bool              ## a write-back is owed once `dueAt` has passed
    dueAt: MonoTime
    outstandingKey: string ## the copy id handed over and not yet reported; "" for none
    outstandingN: int
    outstandingGen: int64
    outgoing: string       ## the snapshot's path, while one is outstanding or left by a crash
    diverged: bool         ## the folder's file was not the one this computer last wrote
    stampLost: bool        ## a place landed but its stamp could not be recorded
    failures: int          ## failed places since the last one that landed
    failureSaid: bool      ## the failure has been said once this run
    placedOnce: bool       ## a place has landed since the open
    confirmFailed: bool    ## a place landed but the counters could not be written
    closing: bool          ## the close was answered; the connection waits for the place
    closeHeld: bool        ## a close is waiting to be answered for a snapshot taken after it
    waitedPlace: bool      ## that close arrived while a snapshot was already outstanding
    closeQ: Queued         ## the close, while `closeHeld`
    closeFail: string      ## a snapshot for this close failed; said once, on the answer
    truncateWal: bool      ## this close checkpoints TRUNCATE as the connection goes

  Turn = enum
    tuInteractive, tuBulk, tuPoll, tuStop

  Worker = object
    d: ptr StoreObj
    slots: seq[Slot]
    nextPoll: MonoTime
    active: Queued       ## the bulk request in hand, when `hasActive`
    hasActive: bool
    cursor: int          ## its next chunk
    failedWhy: string    ## the first chunk of the request in hand that failed
    nextPlace: int       ## the next write-back's number
    closed: seq[StoreId] ## a close removed this id; a later write still says it is closing

proc release(p: ptr StoreObj) =
  ## Drops one count of the shared object; the last one frees it.
  if atomicDec(p.links) == 0:
    deinitCond(p.changed)
    deinitCond(p.over)
    deinitLock(p.lock)
    `=destroy`(p[])
    deallocShared(p)

proc `=destroy`*(x: StoreLink) =
  if x.p != nil:
    release(x.p)

proc `=wasMoved`*(x: var StoreLink) =
  x.p = nil

proc `=copy`*(dest: var StoreLink; src: StoreLink) =
  if src.p != nil:
    atomicInc src.p.links
  if dest.p != nil:
    release(dest.p)
  dest.p = src.p

proc `=dup`*(src: StoreLink): StoreLink =
  if src.p != nil:
    atomicInc src.p.links
  result.p = src.p

var onStore {.threadvar.}: bool

proc markStoreThread*() =
  ## The store thread marks itself; a test may mark a thread of its own to see
  ## `ask` refuse there.
  onStore = true

proc onStoreThread*(): bool =
  ## Whether the calling thread is marked as the store thread.
  onStore

# ------------------------------------------------------------------ waiter ---

proc newWaiter(): ptr Waiter =
  result = cast[ptr Waiter](allocShared0(sizeof(Waiter)))
  initLock result.lock
  initCond result.ready
  result.refs = 2

proc letGo(w: ptr Waiter) =
  ## Drops one count; the last one frees the waiter (and an answer left in it).
  if atomicDec(w.refs) == 0:
    deinitCond w.ready
    deinitLock w.lock
    `=destroy`(w[])
    deallocShared w

proc deliver(w: ptr Waiter; ans: sink Answer) =
  ## The thread's: hands the answer over unless the asker gave up, then lets go.
  withLock w.lock:
    if w.state == 0:
      w.answer = ans
      w.state = 1
      signal w.ready
  letGo w

proc ceilMs(d: Duration): int =
  int(clamp((d.inNanoseconds + 999_999) div 1_000_000, 0, int64(int32.high)))

proc await(w: ptr Waiter; deadline: MonoTime; late: sink Answer): Answer =
  ## The asker's: the answer, or `late` (a timeout) at `deadline`.
  withLock w.lock:
    while w.state == 0:
      let left = deadline - getMonoTime()
      if left <= DurationZero:
        break
      waitFor(w.ready, w.lock, ceilMs(left))
    if w.state == 1:
      result = move w.answer
    else:
      w.state = 2
      result = late
  letGo w

# ------------------------------------------------------------------ worker ---

proc status(w: Worker; s: Slot) =
  w.d.poster.post Msg(kind: mkRecordsState, recStatus: StoreStatus(store: s.id,
    path: s.path, kind: s.kind, state: s.state, why: s.why, travel: s.travel))

proc answerFor(q: Queued; kind = akOk; why = ""): Answer =
  Answer(store: q.req.store, request: q.id, kind: kind, why: why)

proc message(k: RequestKind; final: bool; ans: sink Answer): Msg =
  case k
  of rqLookup: Msg(kind: mkRecordsLookedUp, recAnswer: ans)
  of rqWrite: Msg(kind: mkRecordsWritten, recAnswer: ans)
  of rqBulkWrite:
    if final: Msg(kind: mkRecordsDone, recAnswer: ans)
    else: Msg(kind: mkRecordsWritten, recAnswer: ans)
  of rqContents, rqSightings, rqPage: Msg(kind: mkRecordsPage, recAnswer: ans)
  of rqPlan: Msg(kind: mkRecordsPlan, recAnswer: ans)
  of rqFence, rqOpen, rqClose, rqSnapshot, rqPlaced, rqBackup, rqInspect:
    Msg(kind: mkRecordsDone, recAnswer: ans)

proc reply(d: ptr StoreObj; q: var Queued; ans: sink Answer) =
  ## Gives the answer to the asker, or posts it. A request with a waiter has one answer.
  if q.waiter != nil:
    let wt = q.waiter
    q.waiter = nil
    deliver(wt, ans)
  else:
    let final = ans.final
    d.poster.post message(q.req.kind, final, ans)

proc find(w: Worker; id: StoreId): int =
  result = -1
  for i in 0..<w.slots.len:
    if w.slots[i].id == id:
      return i

proc whyNot(w: Worker; id: StoreId; i: int; writing: bool): string =
  ## Why the database of slot `i` (-1: none) cannot take the request; "" when it can.
  ## A write to an id whose close has already removed the slot is still the closing
  ## refusal: the slot going and the write being taken are not one order.
  if i < 0:
    if writing and id in w.closed: ClosingWrite
    else: "there is no such database"
  elif w.slots[i].state == ssUnavailable:
    w.slots[i].why
  elif writing and w.slots[i].state == ssReadOnly:
    "the database is open read-only"
  elif writing and w.slots[i].closing:
    ClosingWrite
  else:
    ""

proc openOnce(s: var Slot; mode: DatabaseMode; code: var int): bool =
  try:
    s.db = db.open(s.path, RecordsAppId, Migrations, mode, busyMs = storeBusyMs)
    result = true
  except StoreError as e:
    code = e.code
    s.why = e.msg
  except CatchableError as e:
    code = 0
    s.why = e.msg

proc quitting(w: Worker): bool =
  withLock w.d.lock:
    result = w.d.quit

proc dropView(s: var Slot) =
  ## Closes the connection and removes the read-only view file made for it, if any.
  if s.view.len > 0:
    if s.db.isOpen:
      s.db.close()
    for side in ["", "-wal", "-shm", "-journal"]:
      try:
        fs.removeClosedDb(s.view & side)
      except CatchableError:
        discard # a copy of the folder's: the next open of this project makes its own
    s.view = ""

proc openProjectStore(w: var Worker; q: Queued) =
  ## A project's records, opened by the decision table (`travelopen`).
  var s = Slot(id: q.req.store, path: q.req.path, kind: q.req.storeKind, state: ssOpening)
  if q.req.travel.isSome:
    s.projectFolder = q.req.travel.get.folder
    s.keyFolder = q.req.travel.get.keyFolder
  w.status(s)
  var opened = openProject(q.req.travel.get, storeBusyMs)
  s.path = opened.path
  s.state = opened.state
  s.why = opened.why
  s.travel = opened.travel
  s.view = opened.view
  s.db = move opened.db
  if s.state in {ssReady, ssReadOnly}:
    try:
      s.lastVersion = s.db.dataVersion
      s.lastSeq = s.db.currentSeq
    except CatchableError as e:
      s.db.close()
      s.state = ssUnavailable
      s.why = e.msg
  if s.travel.writeBack == wbAtOnce and s.state == ssReady:
    s.due = true
    s.dueAt = getMonoTime()
  let at = w.find(s.id)
  if at >= 0:
    dropView(w.slots[at]) # (the older open's view goes with it, before the new state is said)
    w.slots.delete at
  w.status(s)
  w.slots.add move(s)

proc openStore(w: var Worker; q: Queued) =
  if q.req.travel.isSome:
    w.openProjectStore(q)
    return
  var s = Slot(id: q.req.store, path: q.req.path, kind: q.req.storeKind, state: ssOpening)
  w.status(s)
  let isNew = try: not fs.fileExists(s.path) or fs.getFileSize(s.path) == 0
    except OSError: true
  if isNew and q.req.mode == dmReadWrite and q.req.storeKind in {skUser, skProject} and
      s.path.parentDir.len > 0:
    try:
      fs.createDir(s.path.parentDir) # (its folder, under the configuration)
    except OSError, IOError:
      discard # the open says why it cannot be made
  var tries = 0
  var opened = false
  var code = 0
  while not opened:
    opened = openOnce(s, q.req.mode, code)
    if not opened:
      if code == StoreBusy and isNew and tries < OpenRetries and not w.quitting():
        inc tries
        sleep OpenRetryMs
      else:
        break
  if opened:
    s.state = if q.req.mode == dmReadOnly: ssReadOnly else: ssReady
    s.why = ""
    try:
      s.lastVersion = s.db.dataVersion
      s.lastSeq = s.db.currentSeq
    except CatchableError as e:
      s.db.close()
      s.state = ssUnavailable
      s.why = e.msg
  else:
    s.state = ssUnavailable
  let at = w.find(s.id)
  if at >= 0:
    dropView(w.slots[at]) # (the older open's view goes with it, before the new state is said)
    w.slots.delete at # the id was used twice: the newer open replaces the older
  w.status(s)
  w.slots.add move(s)

# -------------------------------------------------------------- write-back ---

type Handed = object
  placing: bool
  key: string
  n: int
  why: string

proc asideWanted(s: Slot): string =
  ## The name an unusable file in the project folder is to take, when the open asked for
  ## that. The records thread does not rename it.
  if s.travel.writeBack == wbBlocked: s.travel.folderAside else: ""

proc blockedWhy(s: Slot): string =
  ## The file cannot be used and is left as it is. This thread does not rename it.
  ## `asideWanted` is the name a later step would use; it is not said to the user.
  discard asideWanted(s)
  "The records file in the project folder cannot be used and is left as it is, so nothing " &
    "is written back. The records stay on this computer until that file is moved away or replaced."

proc cannotWriteBack(s: Slot): string =
  ## Why a write-back must not be attempted; "" when it may (it may still not be owed).
  if s.outstandingKey.len > 0:
    "A write-back is already being written into the project folder."
  elif s.state == ssReadOnly:
    "The database is open read-only, so nothing is written back."
  elif s.travel.writeBack == wbNever:
    "Nothing is written back for this database."
  elif s.travel.writeBack == wbBlocked:
    blockedWhy(s)
  elif s.travel.writeBack == wbHeld:
    "The records in the project folder could not be read, so nothing is written back."
  elif s.diverged:
    DivergenceWhy
  elif s.confirmFailed:
    if s.why.len > 0: s.why
    else: "The records could not be confirmed in the working copy, so nothing more is written back."
  elif s.stampLost:
    StampLostWhy
  elif s.state != ssReady or not s.travel.decided:
    "Nothing is written back for this database."
  elif s.projectFolder.len == 0 or s.keyFolder.len == 0:
    "There is no project folder, so nothing is written back."
  else:
    ""

proc owed(s: Slot): bool =
  ## Whether a snapshot is owed now: the records are ahead, the open's first copy has not
  ## landed, or a failed place is still owed.
  if s.state != ssReady or not s.db.isOpen: return false
  if s.travel.writeBack notin {wbNormal, wbAtOnce}: return false
  if s.diverged or s.stampLost or s.confirmFailed or s.outstandingKey.len > 0: return false
  if travelFailAhead:
    raise newException(StoreError, "the records could not be read")
  if s.db.aheadOf: return true
  (s.travel.writeBack == wbAtOnce and not s.placedOnce) or s.failures > 0

proc noteUserWork(s: var Slot) =
  ## A commit that held the user's work: the idle time starts now, unless the open's
  ## write is already due and has not landed, or a failed place still owns the timer.
  if s.travel.writeBack notin {wbNormal, wbAtOnce}: return
  if s.diverged or s.stampLost or s.closing: return
  if s.travel.writeBack == wbAtOnce and not s.placedOnce and s.due and
      s.dueAt <= getMonoTime():
    return
  if s.failures > 0 and s.due:
    return # a failed place keeps its back-off; an edit does not bring it forward
  s.due = true
  s.dueAt = getMonoTime() + initDuration(milliseconds = travelIdleMs)

proc landedUserWork(groups: seq[seq[WriteOp]]; results: seq[seq[WriteResult]]): bool =
  for g in 0 ..< min(groups.len, results.len):
    for o in 0 ..< min(groups[g].len, results[g].len):
      if groups[g][o].kind in UserWork and results[g][o].failed.len == 0:
        return true

proc removeCopy(path: string) =
  if path.len == 0: return
  for side in ["", "-wal", "-shm", "-journal"]:
    try:
      fs.removeClosedDb(path & side)
    except CatchableError:
      discard

proc restorePending(db: Database; prior: TravelMeta) =
  ## Puts the pending rows back as they were before a snapshot that was not handed over.
  if not db.isOpen: return
  db.transaction:
    var m = db.readTravelMeta
    m.pendingCopyId = prior.pendingCopyId
    m.pendingSeq = prior.pendingSeq
    db.writeTravelMeta(m)

proc sayWhy(w: Worker; s: var Slot; why: string) =
  s.why = why
  w.status(s)

proc backoffOf(failures: int): int =
  if travelBackoffMs.len == 0: return travelIdleMs
  let i = min(max(failures, 1), travelBackoffMs.len) - 1
  travelBackoffMs[i]

proc fillPlacing(ans: var Answer; h: Handed) =
  ans.placing = h.placing
  ans.placeKey = h.key
  ans.placeRequest = h.n
  if ans.why.len == 0 and h.why.len > 0:
    ans.why = h.why

proc handOver(w: var Worker; s: var Slot): Handed =
  ## Steps of a write-back: refuse, read the meta, snapshot, abandon on a quit, hand over.
  let refused = cannotWriteBack(s)
  if refused.len > 0:
    if s.travel.writeBack notin {wbNormal, wbAtOnce} or s.diverged or s.stampLost or
        s.state != ssReady or s.outstandingKey.len > 0:
      if s.outstandingKey.len == 0: s.due = false
    return Handed(why: refused)
  if w.d.disk == nil:
    return Handed(why: NoDiskWhy)
  var isOwed = false
  try:
    isOwed = owed(s)
  except CatchableError as e:
    return Handed(why: e.msg) # the error is said; the write-back stays due
  if not isOwed:
    s.due = false
    return
  var stored: TravelMeta
  try:
    stored = s.db.readTravelMeta
  except CatchableError as e:
    return Handed(why: e.msg)
  if stored.unreadable != {}:
    return Handed(why: "Rows of the working records cannot be read, so nothing is written back.")
  if not isProjectId(stored.projectId):
    return Handed(why: "The working records have no project id, so nothing is written back.")
  inc w.nextPlace
  let n = w.nextPlace
  let path = s.keyFolder / outgoingName(Natural(getCurrentProcessId()), Natural(n))
  var made: TravelMeta
  try:
    var asked = stored
    asked.writtenBy = "this computer"
    asked.writtenAt = 0
    made = s.db.makeFolderCopy(path, asked)
  except CatchableError as e:
    return Handed(why: e.msg)
  if w.quitting():
    removeCopy(path)
    try: restorePending(s.db, stored)
    except CatchableError: discard
    return Handed(why: "The write-back was stopped before it was handed over.")
  if travelSkipPlace:
    s.outgoing = path
    return Handed(why: "The snapshot was left unhanded.")
  let expect = if s.travel.expectAbsent: "" else: stored.baseStamp
  w.d.disk.placeDb(path, s.projectFolder / FolderCopyName, made.copyId, n, expect,
    s.projectFolder / ProjectFile)
  s.outstandingKey = made.copyId
  s.outstandingN = n
  s.outstandingGen = made.generation
  s.outgoing = path
  s.due = false
  Handed(placing: true, key: made.copyId, n: n)

proc finishClose(w: var Worker; i: int) =
  let id = w.slots[i].id
  if id notin w.closed:
    w.closed.add id
  if w.slots[i].truncateWal and w.slots[i].db.isOpen:
    try:
      w.slots[i].db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
      inc walTruncates
    except CatchableError:
      discard
  let closed = Slot(id: id, path: w.slots[i].path, kind: w.slots[i].kind, state: ssClosed)
  dropView(w.slots[i])
  w.slots.delete i
  w.status(closed)

proc confirmPlaced(w: var Worker; i: int; q: Queued) =
  ## Moves the counters once the outstanding copy is the one reported written.
  var s = addr w.slots[i]
  let known = q.req.placeStampKnown
  var lostWhy = ""
  try:
    s.db.transaction:
      if travelFailConfirm:
        raise newException(StoreError, "the meta could not be written")
      var m = s.db.readTravelMeta
      if s.outstandingKey.len == 0 or m.pendingCopyId != s.outstandingKey:
        raise newException(StoreError, "the pending copy is not the one just written")
      m.baseCopyId = s.outstandingKey
      m.baseGeneration = s.outstandingGen
      if known and q.req.placeStamp.len > 0:
        m.baseStamp = q.req.placeStamp
      m.writtenSeq = m.pendingSeq
      m.pendingCopyId = ""
      m.pendingSeq = 0
      s.db.writeTravelMeta(m)
  except CatchableError as e:
    lostWhy = e.msg
  s.outstandingKey = ""
  s.outstandingN = 0
  s.outgoing = ""
  s.placedOnce = true
  s.travel.expectAbsent = false
  if not known:
    s.failures = 0
    s.failureSaid = false
    s.stampLost = true
    s.due = false
    w.sayWhy(s[], StampLostWhy)
  elif lostWhy.len > 0:
    s.confirmFailed = true
    s.due = false
    w.sayWhy(s[], lostWhy)
  elif s.closing:
    s.failures = 0
    s.failureSaid = false
    s.why = ""
    w.status(s[])
  else:
    s.failures = 0
    s.failureSaid = false
    s.why = ""
    w.status(s[])
    var ahead = false
    try: ahead = s.db.aheadOf
    except CatchableError: ahead = false
    if ahead and s.travel.writeBack in {wbNormal, wbAtOnce}:
      s.due = true
      s.dueAt = getMonoTime() + initDuration(milliseconds = travelIdleMs)

proc placedTurn(w: var Worker; q: var Queued) =
  let i = w.find(q.req.store)
  if i < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
    return
  let key = q.req.placeKey
  if key.len == 0 or key != w.slots[i].outstandingKey or
      q.req.placeRequest != w.slots[i].outstandingN:
    w.d.reply(q, q.answerFor()) # a late or empty report: the counters stay
    return
  var why = ""
  case q.req.placeAs
  of paWritten:
    w.confirmPlaced(i, q)
    if w.slots[i].stampLost: why = StampLostWhy
    elif w.slots[i].confirmFailed: why = w.slots[i].why
  of paMoved:
    w.slots[i].diverged = true
    w.slots[i].due = false
    w.slots[i].outstandingKey = ""
    w.slots[i].outgoing = ""
    why = DivergenceWhy
    w.sayWhy(w.slots[i], why)
  of paFailed:
    w.slots[i].outstandingKey = ""
    w.slots[i].outgoing = ""
    inc w.slots[i].failures
    if not w.slots[i].closing:
      w.slots[i].due = true
      w.slots[i].dueAt = getMonoTime() + initDuration(milliseconds = backoffOf(w.slots[i].failures))
      if not w.slots[i].failureSaid:
        w.slots[i].failureSaid = true
        why = "The records could not be written into the project folder"
        if q.req.placeWords.len > 0: why.add ": " & q.req.placeWords
        why.add ". It will be tried again."
        w.sayWhy(w.slots[i], why)
    elif q.req.placeWords.len > 0:
      why = q.req.placeWords
  var ans = q.answerFor()
  ans.why = why
  w.d.reply(q, ans)
  if w.slots[i].closing:
    w.finishClose(i)

proc maybeWriteBack(w: var Worker; s: var Slot) =
  if w.quitting() or s.closing or s.closeHeld or w.d.disk == nil: return
  if s.outstandingKey.len > 0 or not s.due: return
  if getMonoTime() < s.dueAt: return
  if travelGateWriteBack:
    travelGateEntered.store(1)
    while travelGateGo.load == 0 and not w.quitting():
      sleep 5
  withLock w.d.lock:
    if w.d.inter.len > 0:
      return # an interactive request is waiting: the poll does not start a snapshot
  let handed = w.handOver(s)
  if handed.why.len > 0 and not s.failureSaid:
    s.failureSaid = true
    w.sayWhy(s, handed.why)

proc dropHeldClose(w: var Worker; q: var Queued) =
  ## Gives up a close still held. The connection stays. A close already answered (the
  ## place will close it) is not undone.
  let i = w.find(q.req.store)
  if i < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
    return
  if w.slots[i].closing:
    w.d.reply(q, q.answerFor(akUnavailable, "the database is closing"))
    return
  if w.slots[i].closeHeld:
    var held = move w.slots[i].closeQ
    w.slots[i].closeHeld = false
    w.slots[i].truncateWal = false
    w.slots[i].waitedPlace = false
    w.slots[i].closeFail = ""
    var given = held.answerFor(akUnavailable, "the close was given up")
    w.d.reply(held, given)
  w.d.reply(q, q.answerFor())

proc closeStore(w: var Worker; q: var Queued) =
  ## Holds the close. It is answered once a snapshot taken after it has been handed,
  ## or at once when nothing is to be written back. A snapshot already outstanding is
  ## not the one the answer names. `dropClose` gives up a close still held.
  if q.req.dropClose:
    w.dropHeldClose(q)
    return
  let i = w.find(q.req.store)
  if i < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
    return
  if w.slots[i].closing or w.slots[i].closeHeld:
    w.d.reply(q, q.answerFor(akUnavailable, "the database is closing"))
    return
  w.slots[i].truncateWal = q.req.truncateWal
  w.slots[i].waitedPlace = w.slots[i].outstandingKey.len > 0
  w.slots[i].closeHeld = true
  w.slots[i].closeQ = move q

proc writesWaiting(w: Worker; id: StoreId): bool =
  ## A write for `id` is queued, or a bulk write of it still has a chunk to run.
  if w.hasActive and w.active.req.store == id and w.active.req.kind == rqBulkWrite and
      w.cursor < w.active.req.chunks.len:
    return true
  withLock w.d.lock:
    for q in w.d.inter:
      if q.req.store == id and q.req.kind in {rqWrite, rqBulkWrite}:
        return true
    for q in w.d.bulk:
      if q.req.store == id and q.req.kind == rqBulkWrite:
        return true

proc refuseFrom(w: var Worker; src: var seq[Queued]; id: StoreId) =
  var kept = newSeqOfCap[Queued](src.len)
  for i in 0..<src.len:
    if src[i].req.store == id and src[i].req.kind in {rqWrite, rqBulkWrite}:
      var ans = src[i].answerFor(akUnavailable, ClosingWrite)
      if src[i].req.kind == rqBulkWrite: ans.final = true
      w.d.reply(src[i], ans)
    else:
      kept.add move src[i]
  src = move kept

proc refuseQueuedWrites(w: var Worker; id: StoreId) =
  ## The slot is about to go. A write still queued for it is refused, not dropped.
  if w.hasActive and w.active.req.store == id and w.active.req.kind == rqBulkWrite:
    var ans = w.active.answerFor(akUnavailable, ClosingWrite)
    ans.final = true
    ans.chunk = w.cursor
    w.d.reply(w.active, ans)
    w.hasActive = false
  withLock w.d.lock:
    w.refuseFrom(w.d.inter, id)
    w.refuseFrom(w.d.bulk, id)

proc keepFailedWrite(w: var Worker; i: int; why: string): bool =
  ## A failed snapshot must not drop a write queued while it was made. True: the close
  ## stays held so the local database can take the write. False: nothing is waiting, or
  ## the write was refused because that database can no longer take one.
  if not w.writesWaiting(w.slots[i].id): return false
  if w.slots[i].state == ssReady and w.slots[i].db.isOpen:
    if w.slots[i].closeFail.len == 0: w.slots[i].closeFail = why
    return true
  w.refuseQueuedWrites(w.slots[i].id)
  false

proc answerHeldClose(w: var Worker; i: int) =
  ## Answers a held close from a snapshot taken after the close, never from an older one.
  if not w.slots[i].closeHeld: return
  if w.slots[i].outstandingKey.len > 0 or w.writesWaiting(w.slots[i].id): return
  var handed = Handed()
  if w.slots[i].closeFail.len > 0:
    handed.why = w.slots[i].closeFail # said once; the snapshot is not tried again
  else:
    let want = not w.slots[i].closeQ.req.bareClose and (
      w.slots[i].closeQ.req.writeBack or w.slots[i].waitedPlace or
      (w.slots[i].due and w.slots[i].dueAt <= getMonoTime()))
    if want:
      if w.d.disk == nil:
        if w.slots[i].closeQ.req.writeBack: handed.why = NoDiskWhy
      else:
        handed = w.handOver(w.slots[i])
        if w.slots[i].outstandingKey.len > 0 and w.writesWaiting(w.slots[i].id):
          return # that snapshot missed a write queued while it was made; wait, then another
  if not handed.placing and handed.why.len > 0 and w.keepFailedWrite(i, handed.why):
    return
  var ans = w.slots[i].closeQ.answerFor()
  fillPlacing(ans, handed)
  var q = move w.slots[i].closeQ
  w.slots[i].closeHeld = false
  w.slots[i].waitedPlace = false
  if handed.placing:
    w.slots[i].closing = true
    w.d.reply(q, ans) # the connection stays until the place is reported
  else:
    if handed.why.len > 0 and w.keepFailedWrite(i, handed.why):
      w.slots[i].closeHeld = true
      w.slots[i].closeQ = move q
      return
    if w.writesWaiting(w.slots[i].id):
      w.refuseQueuedWrites(w.slots[i].id)
    w.finishClose(i) # before the answer: the asker may replace the file at once
    w.d.reply(q, ans)

proc answerHeldCloses(w: var Worker) =
  var i = w.slots.len - 1
  while i >= 0:
    if i < w.slots.len and w.slots[i].closeHeld:
      w.answerHeldClose(i)
    dec i

# ---------------------------------------------------------------- reading ---

proc readFor(w: Worker; q: var Queued) =
  ## A lookup, contents by id, page or plan.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, false)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  else:
    var ans = q.answerFor()
    try:
      case q.req.kind
      of rqLookup: ans.lookups = w.slots[i].db.lookup(q.req.items)
      of rqContents: ans.rows = w.slots[i].db.contentsById(q.req.ids)
      of rqSightings:
        for id in q.req.ids:
          ans.sightings.add w.slots[i].db.sightingsOf(id)
      of rqPage:
        ans.rows = w.slots[i].db.listContents(max(q.req.limit, 0), max(q.req.offset, 0))
      of rqPlan: ans.rows = w.slots[i].db.compactionPlan(q.req.seenBefore, q.req.ids)
      else: discard
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
    w.d.reply(q, ans)

# ---------------------------------------------------------------- writing ---

proc applyOp(db: Database; ch: ChangeSeq; op: WriteOp): WriteResult =
  case op.kind
  of wkEdits:
    var row = op.row
    if op.encode:
      row = toEditsRow(op.lists, op.row.changedAt)
      row.extra = op.row.extra
    result.edits = db.writeEdits(ch, op.id, op.expected, row)
  of wkMake:
    result.id = db.makeContentAt(ch, op.size, op.quick, op.full, max(op.traces, 0), op.now,
      op.path, op.name, op.modified)
    result.done = true
    if op.encode:
      var row = toEditsRow(op.lists, op.row.changedAt)
      row.extra = op.row.extra
      result.edits = db.writeEdits(ch, result.id, 0, row) # (a content that has edits: a
                                                         # conflict, merged by the caller)
  of wkJoin:
    var problems: seq[string] = @[]
    result.join = db.joinContents(ch, op.ids[0], op.ids[1], op.now, problems)
    result.done = result.join.done
    if problems.len > 0: result.why = problems[0]
  of wkTreat:
    result.done = db.setTreatPart(ch, op.id, op.part, op.value, op.now)
  of wkTreatIfOlder:
    result.done = db.setTreatPartIfOlder(ch, op.id, op.part, op.value, op.now)
  of wkSighting:
    result.done = db.upsertSighting(ch, op.id, op.path, op.name, op.modified, op.now)
  of wkSightingIfNewer:
    result.done = db.upsertSightingIfNewer(ch, op.id, op.path, op.name, op.modified, op.now)
  of wkContent:
    result.id = db.upsertContent(ch, op.size, op.quick, op.full, max(op.traces, 0), op.now)
    result.done = true
    if op.path.len > 0:
      discard db.upsertSighting(ch, result.id, op.path, op.name, op.modified, op.now)
  of wkFull:
    result.full = db.setFull(ch, op.id, op.full.get)
    result.done = true
  of wkTouch:
    db.touch(ch, op.ids, op.now, op.opened)
    result.done = true
  of wkPause:
    result.done = true
  of wkRemove:
    result.removed = db.removeContents(ch, op.ids)
    result.done = true
  of wkRemoveApart:
    db.removeApart(ch, op.apart)
    result.done = true

proc commit(w: var Worker; i: int; groups: seq[seq[WriteOp]]; failed: var string):
    seq[seq[WriteResult]] =
  ## The writes of `groups` (one group a request) in ONE transaction of slot `i`,
  ## applied in order, their results in the same shape. A group is a SAVEPOINT of its
  ## own: a `StoreError` in it rolls that group back and answers each of its writes
  ## `failed`; the other groups stand. A failure of the transaction itself fails all.
  ## `failed` gets the first failure's words.
  var pause = 0
  var real = false ## some write other than a pause: a transaction is needed
  for g in 0..<groups.len:
    result.add newSeq[WriteResult](groups[g].len)
    for op in groups[g]:
      if op.kind == wkPause:
        pause += max(op.ms, 0)
      else:
        real = true
  var number = 0'i64
  try:
    template conn: untyped = w.slots[i].db
    if real:
      conn.writing ch:
        number = ch.value
        for g in 0..<groups.len:
          conn.exec "SAVEPOINT request"
          try:
            for o in 0..<groups[g].len:
              result[g][o] = applyOp(conn, ch, groups[g][o])
            conn.exec "RELEASE request"
          except StoreError as e:
            if not conn.inTransaction:
              raise # SQLite rolled the whole transaction back (full disk, I/O error, a
                    # RAISE(ROLLBACK)): the savepoint is gone, and `ROLLBACK TO` would
                    # only replace the true words with "no such savepoint"
            conn.exec "ROLLBACK TO request"
            conn.exec "RELEASE request"
            if failed.len == 0:
              failed = e.msg
            for o in 0..<groups[g].len:
              result[g][o] = WriteResult(failed: e.msg)
      if number == w.slots[i].lastSeq + 1:
        w.slots[i].lastSeq = number # no other program wrote between: this one is ours
    else:
      for g in 0..<groups.len:
        for o in 0..<groups[g].len:
          result[g][o].done = true
  except CatchableError as e:
    failed = e.msg
    for g in 0..<groups.len:
      for o in 0..<groups[g].len:
        result[g][o] = WriteResult(failed: e.msg)
  if pause > 0:
    if pauseGate:
      let n = pauseHits.fetchAdd(1) + 1
      while pauseRelease.load < n and not w.quitting():
        sleep 5
    else:
      sleep pause # after the transaction: the write lock is not held while waiting

proc writesTurn(w: var Worker; batch: var seq[Queued]; first, last: int) =
  ## The run of writes `first..<last` of a turn: one transaction a database.
  var stores: seq[StoreId]
  for k in first..<last:
    if batch[k].req.store notin stores:
      stores.add batch[k].req.store
  for sid in stores:
    var members: seq[int]
    for k in first..<last:
      if batch[k].req.store == sid:
        members.add k
    let i = w.find(sid)
    let why = w.whyNot(sid, i, true)
    if why.len > 0:
      for k in members:
        w.d.reply(batch[k], batch[k].answerFor(akUnavailable, why))
    else:
      var groups: seq[seq[WriteOp]]
      for k in members:
        groups.add move(batch[k].req.ops)
      var failed = ""
      var results = w.commit(i, groups, failed)
      if landedUserWork(groups, results):
        noteUserWork(w.slots[i])
      for n in 0..<members.len:
        var ans = batch[members[n]].answerFor()
        ans.results = move results[n]
        w.d.reply(batch[members[n]], ans)

proc chunkTurn(w: var Worker) =
  ## One chunk (or the whole of a page or plan) of the bulk request in hand.
  template q: untyped = w.active
  case q.req.kind
  of rqBulkWrite:
    if w.cursor < q.req.chunks.len:
      let i = w.find(q.req.store)
      let why = w.whyNot(q.req.store, i, true)
      if why.len > 0:
        var ans = q.answerFor(akUnavailable, why)
        ans.final = true
        ans.chunk = w.cursor
        w.d.reply(q, ans)
        w.hasActive = false
      else:
        var ans = q.answerFor()
        ans.chunk = w.cursor
        var failed = ""
        var user = false
        for op in q.req.chunks[w.cursor]:
          if op.kind in UserWork: user = true
        var results = w.commit(i, @[move(q.req.chunks[w.cursor])], failed)
        if user and failed.len == 0:
          noteUserWork(w.slots[i])
        ans.results = move results[0]
        if failed.len > 0 and w.failedWhy.len == 0:
          w.failedWhy = failed
        inc w.cursor
        w.d.reply(q, ans)
    if w.hasActive and w.cursor >= q.req.chunks.len:
      var handed = Handed()
      if q.req.writeBack:
        let i = w.find(q.req.store)
        if i >= 0 and w.d.disk != nil and not w.slots[i].closeHeld and
            not w.slots[i].closing:
          handed = w.handOver(w.slots[i])
        elif i >= 0 and w.d.disk == nil:
          handed.why = NoDiskWhy
      var fin = q.answerFor(if w.failedWhy.len > 0: akFailed else: akOk, w.failedWhy)
      fin.final = true
      fin.chunk = w.cursor
      fillPlacing(fin, handed)
      w.d.reply(q, fin)
      w.hasActive = false
  of rqPage, rqPlan:
    w.readFor(q)
    w.hasActive = false
  else:
    w.hasActive = false
  if not w.hasActive:
    reset w.active
    w.cursor = 0
    w.failedWhy = ""

proc backupTurn(w: var Worker; q: var Queued) =
  ## A compacted copy of the open database at `q.req.path`. Refuses a missing or closing
  ## database, and never overwrites: `backupTo` reserves the name first. With a project
  ## id, the snapshot is stamped as that project's folder copy; a stamp that fails
  ## removes the snapshot.
  let at = w.find(q.req.store)
  if at < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
  elif w.slots[at].closing or w.slots[at].closeHeld:
    w.d.reply(q, q.answerFor(akUnavailable,
      "The database is closing, so nothing more is written."))
  else:
    try:
      w.slots[at].db.backupTo(q.req.path)
      if isProjectId(q.req.projectId):
        stampSnapshot(q.req.path, q.req.projectId)
      w.d.reply(q, q.answerFor())
    except CatchableError as e:
      try: fs.removeClosedDb(q.req.path)
      except CatchableError: discard
      w.d.reply(q, q.answerFor(akFailed, e.msg))

proc inspectTurn(w: var Worker; q: var Queued) =
  ## Reads the fetched copy at `q.req.path` on this thread. Never opens the project folder.
  let reading = inspectCopy(q.req.path, q.req.projectId)
  var ans = q.answerFor(if reading.problem == cpGood: akOk else: akFailed, reading.words)
  ans.inspectProblem = int8(ord(reading.problem))
  w.d.reply(q, ans)

proc interactiveTurn(w: var Worker; batch: var seq[Queued]) =
  var i = 0
  while i < batch.len:
    case batch[i].req.kind
    of rqWrite:
      var j = i
      while j < batch.len and batch[j].req.kind == rqWrite:
        inc j
      w.writesTurn(batch, i, j)
      i = j
    of rqOpen:
      w.openStore(batch[i])
      inc i
    of rqClose:
      w.closeStore(batch[i])
      inc i
    of rqSnapshot:
      let at = w.find(batch[i].req.store)
      var handed = Handed()
      if at < 0:
        handed.why = "there is no such database"
      elif w.slots[at].closing or w.slots[at].closeHeld:
        handed.why = "The database is closing, so nothing more is written back."
      elif w.d.disk == nil:
        handed.why = NoDiskWhy
      else:
        handed = w.handOver(w.slots[at])
      var ans = batch[i].answerFor(if at < 0: akUnavailable else: akOk)
      fillPlacing(ans, handed)
      w.d.reply(batch[i], ans)
      inc i
    of rqPlaced:
      w.placedTurn(batch[i])
      inc i
    of rqFence:
      w.d.reply(batch[i], batch[i].answerFor())
      inc i
    of rqBackup:
      w.backupTurn(batch[i])
      inc i
    of rqInspect:
      w.inspectTurn(batch[i])
      inc i
    else:
      w.readFor(batch[i])
      inc i

proc dropBulk(w: var Worker; rest: var seq[Queued]) =
  ## At the stop: the bulk request in hand and those waiting are answered dropped.
  if w.hasActive:
    var ans = w.active.answerFor(akDropped, "stopped after " & $w.cursor & " of " &
      $w.active.req.chunks.len & " chunks")
    ans.final = true
    ans.chunk = w.cursor
    w.d.reply(w.active, ans)
    w.hasActive = false
  for q in rest.mitems:
    var ans = q.answerFor(akDropped, "stopped before it began")
    ans.final = true
    w.d.reply(q, ans)
  rest.setLen 0

# ----------------------------------------------------------------- polling ---

proc poll(w: var Worker) =
  w.nextPoll = getMonoTime() + pollEvery()
  for s in w.slots.mitems:
    if s.state in {ssReady, ssReadOnly}:
      try:
        let version = s.db.dataVersion
        if version != s.lastVersion:
          let found = s.db.changedIds(s.lastSeq, MaxChanged)
          s.lastVersion = version # only once the read worked: else the next poll tries again
          s.lastSeq = max(s.lastSeq, found.currentSeq)
          if found.ids.len > 0:
            w.d.poster.post Msg(kind: mkRecordsChanged, recChange: StoreChange(store: s.id,
              changeSeq: s.lastSeq, ids: if found.more: @[] else: found.ids,
              overflow: found.more))
      except CatchableError:
        discard # a read that fails now is tried again at the next poll
  for s in w.slots.mitems:
    w.maybeWriteBack(s)

# -------------------------------------------------------------------- loop ---

proc run(d: ptr StoreObj) {.thread.} =
  markStoreThread()
  markWorkerThread()
  var w = Worker(d: d, nextPoll: getMonoTime() + pollEvery())
  var batch: seq[Queued]
  var rest: seq[Queued]
  var turn = tuPoll
  while turn != tuStop:
    withLock d.lock:
      d.busy = false
      while true:
        if d.inter.len > 0:
          swap(batch, d.inter)
          turn = tuInteractive
          d.current = "a request of the records database"
        elif d.quit:
          swap(rest, d.bulk)
          turn = tuStop
        elif w.hasActive or d.bulk.len > 0:
          if not w.hasActive:
            w.active = move d.bulk[0]
            d.bulk.delete 0
            w.hasActive = true
            w.cursor = 0
            w.failedWhy = ""
          turn = tuBulk
          d.current = "a bulk request of the records database"
        else:
          let left = w.nextPoll - getMonoTime()
          if left > DurationZero:
            waitFor(d.changed, d.lock, ceilMs(left))
          turn = tuPoll
        if turn != tuPoll or getMonoTime() >= w.nextPoll:
          break
      d.busy = turn in {tuInteractive, tuBulk}
    case turn
    of tuInteractive:
      w.interactiveTurn(batch)
      batch.setLen 0
    of tuBulk: w.chunkTurn()
    of tuStop: w.dropBulk(rest)
    of tuPoll: discard
    if turn != tuStop:
      w.answerHeldCloses()
    if getMonoTime() >= w.nextPoll and turn != tuStop:
      w.poll()
  for s in w.slots.mitems:
    dropView(s)
  reset w.slots # the connections close here, before the thread says it has ended
  clearCycleRoots()
  withLock d.lock:
    d.busy = false
    d.ended = true
    signal d.over

# --------------------------------------------------------------- public API ---

proc endThread(p: ptr StoreObj; deadline: MonoTime): bool =
  ## Asks the thread to end and waits for it until `deadline`: true when it has
  ## ended (and is joined), or was never started.
  withLock p.lock:
    p.quit = true
    signal p.changed
    while p.started and not p.ended:
      let left = deadline - getMonoTime()
      if left <= DurationZero:
        break
      waitFor(p.over, p.lock, ceilMs(left))
    result = p.ended or not p.started
    p.abandoned = not result
  if result and p.started:
    joinThread(p.thread)
    withLock p.lock:
      p.started = false

proc `=destroy`*(x: StoreThread) =
  if x.p != nil and endThread(x.p, getMonoTime() + StoreStopWait):
    # else the thread still runs: its memory stays with it
    release(x.p)

proc `=wasMoved`*(x: var StoreThread) =
  x.p = nil

proc `=copy`*(dest: var StoreThread; src: StoreThread) {.error.}
proc `=dup`*(src: StoreThread): StoreThread {.error.}

proc newStoreThread*(poster: sink Poster; disk: ptr DiskIo = nil): StoreThread =
  ## Starts the thread; it reports through `poster`. `disk`, when not nil, is the disk
  ## thread a write-back hands a snapshot to; it is not owned. Nil means nothing is
  ## written back, and a close that asks says so.
  let p = cast[ptr StoreObj](allocShared0(sizeof(StoreObj)))
  initLock p.lock
  initCond p.changed
  initCond p.over
  p.poster = poster
  p.disk = disk
  p.links = 1
  result = StoreThread(p: p)
  createThread(p.thread, run, p)
  p.started = true

proc push(p: ptr StoreObj; req: sink Request; waiter: ptr Waiter): RequestId =
  ## Queues a request. The lock must be held. `NoRequest` once stopped.
  if p.quit:
    return NoRequest
  inc p.nextRequest
  result = RequestId(p.nextRequest)
  let bulk = isBulk(req.kind)
  let q = Queued(req: req, id: result, waiter: waiter)
  if bulk:
    p.bulk.add q
  else:
    p.inter.add q
  signal p.changed

proc sendOn(p: ptr StoreObj; req: sink Request): RequestId =
  if p == nil:
    return NoRequest
  let why = req.whyInvalid
  if why.len > 0:
    withLock p.lock:
      if p.quit:
        return NoRequest
      inc p.nextRequest
      result = RequestId(p.nextRequest)
    p.poster.post message(req.kind, true, Answer(store: req.store, request: result,
      kind: akFailed, why: "refused: " & why, final: true))
    return
  withLock p.lock:
    result = push(p, req, nil)

proc send*(x: StoreThread; req: sink Request): RequestId =
  ## Hands a request to the thread and goes on; its answer comes through the inbox
  ## with the id returned. `NoRequest` when the thread has stopped (nothing is
  ## answered then). A wait here is a push under a lock, never a disk.
  sendOn(x.p, req)

proc send*(x: StoreLink; req: sink Request): RequestId =
  ## `send` through a link, from any thread.
  sendOn(x.p, req)

proc link*(x: StoreThread): StoreLink =
  ## A handle of the thread for a job's thread (none for none).
  if x.p != nil:
    atomicInc x.p.links
  StoreLink(p: x.p)

func isNone*(x: StoreThread): bool {.inline.} =
  ## Whether no thread was started.
  x.p == nil

func isNone*(x: StoreLink): bool {.inline.} =
  ## Whether the link is to no thread.
  x.p == nil

proc openStore*(x: StoreThread; path: string; kind: StoreKind; mode = dmReadWrite): StoreId =
  ## Starts opening the database at `path` (made when it is not there, read-write; the
  ## user's own and a project's, with their folder),
  ## and names it at once: requests for it may follow, and are served after the open.
  ## The state comes through the inbox (`mkRecordsState`). `NoStore` once stopped.
  if x.p == nil:
    return NoStore
  withLock x.p.lock:
    inc x.p.nextStore
    result = StoreId(x.p.nextStore)
    if push(x.p, openRequest(result, path, kind, mode), nil) == NoRequest:
      result = NoStore

proc openProject*(x: StoreThread; spec: TravelSpec): StoreId =
  ## Starts opening a project's records by the decision table (`travelopen`) and names the
  ## database at once, as `openStore` does. The state, with how the records were opened
  ## (`StoreStatus.travel`), comes through the inbox; a project whose records live for the
  ## session only is `ssUnavailable` with the words in `why`. `NoStore` once stopped.
  if x.p == nil:
    return NoStore
  withLock x.p.lock:
    inc x.p.nextStore
    result = StoreId(x.p.nextStore)
    if push(x.p, openProjectRequest(result, spec), nil) == NoRequest:
      result = NoStore

proc closeStore*(x: StoreThread; store: StoreId): RequestId =
  ## Closes the database, after the requests handed in before. Its state
  ## (`ssClosed`) comes through the inbox, and the request is answered (`mkRecordsDone`;
  ## `akUnavailable` for a database that is not open).
  x.send(closeRequest(store))

proc askOn(p: ptr StoreObj; req: sink Request; deadlineMs: int): Answer =
  doAssert not onStore, "ask on the store thread would wait for its own answer"
  doAssert req.kind notin {rqBulkWrite, rqOpen},
    "a bulk write and an open are sent, not asked"
  let why = req.whyInvalid
  if why.len > 0:
    return Answer(store: req.store, kind: akFailed, why: "refused: " & why)
  let started = getMonoTime()
  let store = req.store
  let wt = newWaiter()
  var id = NoRequest
  if p != nil:
    withLock p.lock:
      id = push(p, req, wt)
  if id == NoRequest:
    letGo wt
    letGo wt
    result = Answer(store: store, kind: akUnavailable, why: "the store thread has stopped")
  else:
    result = await(wt, started + initDuration(milliseconds = max(deadlineMs, 0)),
      Answer(store: store, request: id, kind: akTimeout,
        why: "no answer within " & $deadlineMs & " ms"))

proc ask*(x: StoreThread; req: sink Request; deadlineMs: int): Answer =
  ## A job thread's request, answered here: the same queue as `send`, so the answer
  ## reflects every write handed in before it. At the deadline the answer is
  ## `akTimeout` (the request is not cancelled: the thread still runs it, and its
  ## answer is dropped). `akUnavailable` when the thread has stopped. Not for a
  ## bulk write or an open (`send` those), and a `Defect` on the store thread,
  ## which would wait for itself. A close is answered only once the connection is gone.
  askOn(x.p, req, deadlineMs)

proc ask*(x: StoreLink; req: sink Request; deadlineMs: int): Answer =
  ## `ask` through a link (a job's thread).
  askOn(x.p, req, deadlineMs)

proc stop*(x: StoreThread; deadline = getMonoTime() + StoreStopWait): bool {.discardable.} =
  ## Refuses further requests, runs the interactive ones still queued (their writes
  ## are committed), drops the bulk ones at the next chunk boundary, closes the
  ## connections and joins the thread, waiting until `deadline`: true when it has
  ## ended; false when the deadline came first, and the thread is then left to end
  ## on its own (`stuckOn`). Idempotent.
  x.p == nil or endThread(x.p, deadline)

proc stuckOn*(x: StoreThread): string =
  ## What the thread is held on, when `stop` left it; "" for nothing.
  if x.p != nil:
    withLock x.p.lock:
      if x.p.abandoned and x.p.busy:
        result = x.p.current

# ------------------------------------------------------------- access ---

var jobAskMs* = 10_000
  ## how long a job waits for an answer of the records database (`ask`); a test shortens it

type RecordsAccess* = object
  ## A job's way to the records database: a link to the store thread and the database a
  ## file's records go to.
  link*: StoreLink
  store*: StoreId

func isNone*(a: RecordsAccess): bool {.inline.} =
  ## Whether nothing is remembered: no thread, or no database.
  a.link.isNone or a.store == NoStore
