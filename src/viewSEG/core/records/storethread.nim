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
## write, pick read or write, a job-table write, fence) precede bulk ones (bulk write, page,
## plan). A job-table write is one transaction of its own, never a bulk chunk, and
## names the store it was made for: it is refused, not applied to another database,
## when that store is no longer open, the slot is read-only, or it is the user's
## own database. A bulk write is a list of chunks, each its own transaction; between
## two chunks the thread takes every interactive request waiting. Packed survey staging
## and reading are also bulk, one part per request. A lookup waits for at most one bulk
## chunk or part. Interactive requests are answered in the order handed in,
## and a read sees
## every write handed in before it (a run of consecutive writes is committed
## before the read that follows it). Bulk work may be overtaken by interactive
## writes, so a bulk write accepts only GUARDED writes, which a newer value cannot
## lose to: edits (compare-and-set), `setFull`, a treat part only if what is stored
## is older (`wkTreatIfOlder`), a sighting that never moves `seen_at` backwards
## (`wkSightingIfNewer`), a content, a touch, a pause. `bulkWriteRequest` refuses
## the others (a `Defect`: the caller's mistake). A hand pick's write or removal
## first reads its source files' stamps from disk on this thread (`quickIdentity`), so a drive
## that does not answer holds up every request behind it.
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
## for it is answered `akUnavailable` at once, never queued behind it. A pick write
## to it is refused with the same answer as one to a read-only store. Open runs on
## this thread (it may wait up to 30 s on a busy file). A writable database from
## an older schema, the user's or a project's, is renamed aside before that open,
## and a new empty one starts; a newer one is left for `db.open` to refuse. One of
## the current version that lacks a table, column, index or trigger of it (an
## earlier build of the same step made it) is closed and renamed aside the same way
## after the open. The log names the saved file and what the new database lacks.
## A missing `pick_mark` alone is the exception. A writable open adds
## it in place and a read-only open treats it as empty. A read-only database
## with any other gap is refused without renaming it. A `StoreBusy` while
## creating a new file (two programs making it at once) is tried again a few times.
## A creation another open commits while this one reads the schema is not refused
## as older: `open` reads the version and the table count in one transaction, and
## when that snapshot does not include the creation yet the write that follows
## waits as for a busy file.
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
## A job-table write it commits (`rqJob`, not a plan) is posted as `mkRecordsChanged`
## with `own` and `tables` set, so a reader of the job tables reads them again.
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
import ../[inbox, log, stationmoves, threads, timedwait, tracerules]
from ../identity import quickIdentity
import ../filesystem
import ../store/db
import ./[foldread, jobcountread, jobcountwrite, jobqueries, liststore, pickstore, queries, schema,
  storeprotocol, surveyparts, travelnames, travelstore]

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
  ## how often the thread looks for another program's writes; a test shortens it so a
  ## "nothing happened" wait is past a poll, not a second

proc pollEvery(): Duration =
  initDuration(milliseconds = pollEveryMs)

var walTruncates* = 0
  ## how many closes ran `wal_checkpoint(TRUNCATE)`. Only a close asked with `truncate`
  ## does; an ordinary close does not.

var pauseGate* = false
  ## Tests: a `pauseOp` waits until `pauseRelease` reaches its hit, so the test can queue
  ## work while the chunk is in hand, instead of sleeping a fixed time.
var pauseHits*: Atomic[int]
var pauseRelease*: Atomic[int]

const
  ClosingWrite = "the database is closing, so this write is not kept"
  NoPickWrites = "the project's records database is read-only or could not be opened, " &
    "so first-break marks are not kept"
  UserJobWrite = "the user's own database does not hold job rows"
  UserSurveyParts = "the user's own database does not hold a survey"
  UserCountRead = "the user's own database holds no job counts: they belong to a project"
  UserLists = "the user's own database does not hold station moves or trace rules"

from surveypoints import filePointPage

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
    current: string ## `busy`: what the thread is doing
    poster: Poster
    thread: Thread[ptr StoreObj]
    links: int      ## the `StoreThread` and every `StoreLink`; changed atomically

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
    noMarks: bool      ## read-only and without `pick_mark`: a pick read finds no marks
    lastSeq: int64     ## the highest change number this thread knows of
    lastVersion: int64 ## `data_version` as last read
    closeHeld: bool    ## a close is waiting for the writes handed in before it
    closeQ: Queued     ## the close, while `closeHeld`
    truncateWal: bool  ## this close checkpoints TRUNCATE as the connection goes

  Turn = enum
    tuInteractive, tuBulk, tuPoll, tuStop

  Worker = object
    d: ptr StoreObj
    slots: seq[Slot]
    nextPoll: MonoTime
    active: Queued       ## the bulk request in hand, when `hasActive`
    hasActive: bool
    cursor: int          ## its next chunk; for a survey clear, the parts removed
    failedWhy: string    ## the first chunk of the request in hand that failed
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

proc await(w: ptr Waiter; deadline: MonoTime; late: sink Answer;
    waitUntilAnswered = false): Answer =
  ## The asker's: the answer, or `late` (a timeout) at `deadline`.
  withLock w.lock:
    while w.state == 0:
      if waitUntilAnswered:
        wait(w.ready, w.lock)
      else:
        let left = deadline - getMonoTime()
        if left <= DurationZero: break
        waitFor(w.ready, w.lock, ceilMs(left))
    if w.state == 1:
      result = move w.answer
    else:
      w.state = 2
      result = late
  letGo w

# ------------------------------------------------------------------ worker ---

proc status(w: Worker; s: Slot; hasLists = false; moves = StationMoves();
    rules = TraceRules()) =
  w.d.poster.post Msg(kind: mkRecordsState, recStatus: StoreStatus(store: s.id,
    path: s.path, kind: s.kind, state: s.state, why: s.why, hasLists: hasLists,
    stationMoves: moves, traceRules: rules))

proc answerFor(q: Queued; kind = akOk; why = ""): Answer =
  Answer(store: q.req.store, request: q.id, kind: kind, why: why)

proc message(k: RequestKind; final: bool; ans: sink Answer): Msg =
  case k
  of rqLookup: Msg(kind: mkRecordsLookedUp, recAnswer: ans)
  of rqWrite, rqJob: Msg(kind: mkRecordsWritten, recAnswer: ans)
  of rqBulkWrite:
    if final: Msg(kind: mkRecordsDone, recAnswer: ans)
    else: Msg(kind: mkRecordsWritten, recAnswer: ans)
  of rqContents, rqSightings, rqPage, rqJobCountRead, rqStationAttr, rqFoldTiles, rqShots,
      rqCounts, rqListsRead, rqPicksRead, rqSurveyPartPage, rqHeldSurveyFiles, rqSurveyPointPage:
    Msg(kind: mkRecordsPage, recAnswer: ans)
  of rqPlan: Msg(kind: mkRecordsPlan, recAnswer: ans)
  of rqFence, rqOpen, rqClose, rqBackup, rqInspect, rqCompact, rqListsWrite, rqPicksWrite,
      rqBeginSurveyFile, rqStageSurveyPart, rqDropSurveyDraft:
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
  else:
    ""

proc say(w: Worker; text: string) =
  w.d.poster.post Msg(kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevWarning, source: "file memory", text: text))

proc freeOldName(dir: string; version: int): string =
  ## A free set-aside name in `dir` for schema `version`, or "" when none of the
  ## first hundred is free (the name and its side-file names).
  for n in 1 .. 100:
    let path = dir / oldSchemaName(version, n)
    var taken = fs.fileExists(path) or fs.dirExists(path)
    if not taken:
      for ext in ["-wal", "-shm", "-journal"]:
        if fs.fileExists(path & ext) or fs.dirExists(path & ext):
          taken = true
          break
    if not taken: return path

proc putAside(w: var Worker; s: var Slot; version: int; lacking: string): bool =
  ## Renames the closed database of `s`, written at schema `version`, aside and
  ## says so; true when it was. `lacking` names what of that schema it lacks ("" for
  ## an older version). A failure leaves the file and marks the slot unavailable.
  let what = "schema " & $version & (if lacking.len > 0: ", without " & lacking else: "")
  let aside = freeOldName(s.path.parentDir, version)
  if aside.len == 0:
    s.state = ssUnavailable
    s.why = "the records database was made by an older version (" & what &
      ") and could not be set aside (no free name), so it is not used"
    return false
  try:
    discard fs.setAsideClosedDb(s.path, aside, moveSides = true)
  except CatchableError as e:
    s.state = ssUnavailable
    s.why = "the records database was made by an older version (" & what &
      ") and could not be set aside (" & e.msg & "), so it is not used"
    return false
  # The user's own database holds no survey, shot log, job counts, station moves
  # or trace rules: there is nothing of a project to reimport.
  let lost =
    if s.kind == skProject:
      "the survey, shot log, job counts and fold, edits and kills, Treat as choices, " &
        "station moves, trace rules and first-break picks. Reimport the survey and shot " &
        "log, then recount the files. "
    else:
      "edits and kills, Treat as choices and first-break picks. "
  w.say("The records database was made by an older version (" & what &
    "). The old file is now at " & aside &
    ". The new database starts empty. Nothing carries over, including " & lost &
    "Records are read again as files are opened.")
  true

proc retireOlder(w: var Worker; s: var Slot; mode: DatabaseMode): bool =
  ## True when the open should go on. A writable database from an older schema,
  ## the user's or a project's, is renamed aside first (a new empty one then
  ## starts). A failure leaves the file, marks the slot unavailable, and says so.
  ## A read-only open is not renamed. A newer database is left for `openOnce`.
  result = true
  if mode != dmReadWrite: return
  let looked = schemaVersion(s.path, RecordsAppId, Migrations.len, storeBusyMs)
  if looked.look == slNotOlder: return
  if looked.look == slUnread:
    s.state = ssUnavailable
    s.why = "the records database may be from an older version and could not be " &
      "read, so it is not used"
    return false
  result = w.putAside(s, looked.version, "")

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

proc lacking(s: var Slot): string =
  ## The first table, column, index or trigger of the current schema the opened
  ## database lacks, "" when it holds them all. A database an earlier build of
  ## the same step made has the current version and not all of it. A missing
  ## `pick_mark` is not named: it sets `noMarks` instead.
  try:
    let all = s.db.schemaGaps(Migrations)
    let gaps = all.withoutPickMark
    s.noMarks = gaps.len < all.len
    if gaps.len > 0: gaps[0] else: ""
  except StoreError as e:
    "its schema (" & e.msg & ")"

proc addMarks(s: var Slot): bool =
  ## Adds `pick_mark` to the writable database of `s` when a build of step 5 from
  ## before the table made it: in place, with no version change (D677). Where the
  ## table is there, this neither writes nor waits for the write lock. False, with
  ## the database closed and `why` said, when the table cannot be added.
  try:
    s.db.exec AddPickMark
    result = true
  except StoreError as e:
    s.db.close()
    s.why = "the first-break marks table could not be added to the records database (" &
      e.msg & "), so it is not used"

proc retireIncompleteBeforeWrite(w: var Worker; s: var Slot): bool =
  # A writable open can change the journal mode. Check a readable existing file
  # before that, so saving an incomplete schema preserves the old file.
  let gap = block:
    var probe = Slot(path: s.path)
    var code = 0
    if not probe.openOnce(dmReadOnly, code):
      # The ordinary open handles recovery and reports any remaining failure.
      return true
    defer: probe.db.close()
    try:
      let gaps = probe.db.schemaGaps(Migrations).withoutPickMark
      if gaps.len > 0: gaps[0] else: ""
    except StoreError:
      ""
  result = gap.len == 0 or w.putAside(s, Migrations.len, gap)

proc retireIncomplete(w: var Worker; s: var Slot; mode: DatabaseMode; code: var int): bool =
  ## True when the opened database of `s` holds the whole current schema, or when
  ## it did not and was set aside (as an older one is, D305) and a new one opened
  ## in its place. A read-only one is not renamed: it is closed and not used.
  ## A missing `pick_mark` alone is allowed: a writable open then adds it
  ## (`addMarks`) and a read-only open works without it. The whole schema is checked
  ## before adding the marks table.
  let gap = s.lacking()
  if gap.len == 0:
    if mode == dmReadWrite and s.noMarks:
      s.noMarks = false
      return s.addMarks()
    return true
  s.noMarks = false
  s.db.close()
  if mode != dmReadWrite:
    s.why = "the records database was made by an older version (schema " &
      $Migrations.len & ", without " & gap & ") and is open read-only, so it is not used"
    return false
  if not w.putAside(s, Migrations.len, gap):
    return false
  openOnce(s, mode, code)

proc quitting(w: Worker): bool =
  withLock w.d.lock:
    result = w.d.quit

proc openStore(w: var Worker; q: Queued) =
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
  if not w.retireOlder(s, q.req.mode) or
      (q.req.mode == dmReadWrite and not isNew and not w.retireIncompleteBeforeWrite(s)):
    let at = w.find(s.id)
    if at >= 0: w.slots.delete at
    w.status(s)
    w.slots.add move(s)
    return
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
    opened = w.retireIncomplete(s, q.req.mode, code)
  var moves = StationMoves()
  var rules = TraceRules()
  var hasLists = false
  if opened:
    s.state = if q.req.mode == dmReadOnly: ssReadOnly else: ssReady
    s.why = ""
    if s.state == ssReady and s.kind == skProject and q.req.stamp.folder.len > 0:
      try:
        s.db.stampOpened(q.req.stamp)
      except CatchableError as e:
        w.say("The project's name and folder could not be recorded in its records " &
          "database (" & e.msg & "): Project > Database > Project databases... lists it " &
          "unnamed.")
    try:
      s.lastVersion = s.db.dataVersion
      s.lastSeq = s.db.currentSeq
      if s.state == ssReady and s.kind == skProject:
        # Every incoming survey file here is a dead import's: no other program can be
        # staging in this database. Its path is the project's own (reads/files.nim:465), and
        # it is opened only for a project whose folder lock this program holds: taken at
        # projectjobs.nim:306, an open refused at :233 without it, until the program ends.
        s.db.sweepSurveyParts()
        try:
          s.db.transaction:
            s.db.exec DropOldP1Parts
        except StoreError as e:
          w.say("The obsolete SEG P1 parts could not be removed (" & e.msg & ").")
        let read = s.db.readLists()
        moves = read.moves
        rules = read.rules
        hasLists = true
    except CatchableError as e:
      if s.db.isOpen: s.db.close()
      s.state = ssUnavailable
      s.why = e.msg
      moves = StationMoves()
      rules = TraceRules()
      hasLists = false
  else:
    s.state = ssUnavailable
  let at = w.find(s.id)
  if at >= 0:
    w.slots.delete at # the id was used twice: the newer open replaces the older
  w.status(s, hasLists, moves, rules)
  w.slots.add move(s)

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
  w.slots.delete i
  w.status(closed)

proc dropHeldClose(w: var Worker; q: var Queued) =
  ## Gives up a close still held. The connection stays.
  let i = w.find(q.req.store)
  if i < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
    return
  if w.slots[i].closeHeld:
    var held = move w.slots[i].closeQ
    w.slots[i].closeHeld = false
    w.slots[i].truncateWal = false
    var given = held.answerFor(akUnavailable, "the close was given up")
    w.d.reply(held, given)
  w.d.reply(q, q.answerFor())

proc closeStore(w: var Worker; q: var Queued) =
  ## Holds the close until the writes handed in before it are done, then closes
  ## (`answerHeldClose`). A close in a batch is finished just before a later open
  ## of that batch, and at the end of the turn, so that open posts ready only once
  ## the file can be replaced. It is not finished right after the close: a
  ## `dropClose` queued behind it still finds it held.
  if q.req.dropClose:
    w.dropHeldClose(q)
    return
  let i = w.find(q.req.store)
  if i < 0:
    w.d.reply(q, q.answerFor(akUnavailable, "there is no such database"))
    return
  if w.slots[i].closeHeld:
    w.d.reply(q, q.answerFor(akUnavailable, "the database is closing"))
    return
  w.slots[i].truncateWal = q.req.truncateWal
  w.slots[i].closeHeld = true
  w.slots[i].closeQ = move q

proc writesWaiting(w: Worker; id: StoreId): bool =
  ## A write for `id` is queued, or a bulk write of it still has a chunk to run.
  if w.hasActive and w.active.req.store == id and
      w.active.req.kind == rqBulkWrite and w.cursor < w.active.req.chunks.len:
    return true
  withLock w.d.lock:
    for q in w.d.inter:
      if q.req.store == id and
          q.req.kind in {rqWrite, rqJob, rqBulkWrite, rqListsWrite, rqPicksWrite}:
        return true
    for q in w.d.bulk:
      if q.req.store == id and q.req.kind in {rqBulkWrite, rqBeginSurveyFile, rqStageSurveyPart,
          rqDropSurveyDraft}:
        return true

proc answerHeldClose(w: var Worker; i: int) =
  ## Closes the database once no write for it is waiting, and answers the close after the
  ## connection is gone: the asker may replace the file at once.
  if not w.slots[i].closeHeld or w.writesWaiting(w.slots[i].id): return
  var q = move w.slots[i].closeQ
  w.slots[i].closeHeld = false
  w.finishClose(i)
  w.d.reply(q, q.answerFor())

proc answerHeldCloses(w: var Worker) =
  var i = w.slots.len - 1
  while i >= 0:
    if i < w.slots.len and w.slots[i].closeHeld:
      w.answerHeldClose(i)
    dec i

# ---------------------------------------------------------------- reading ---

proc readFor(w: Worker; q: var Queued) =
  ## A lookup, contents by id, page, plan, the shot table or the counts.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, false)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  else:
    var ans = q.answerFor()
    let noMarks = w.slots[i].noMarks
    try:
      case q.req.kind
      of rqLookup: ans.lookups = w.slots[i].db.lookup(q.req.items, noMarks)
      of rqContents: ans.rows = w.slots[i].db.contentsById(q.req.ids, noMarks)
      of rqSightings:
        for id in q.req.ids:
          ans.sightings.add w.slots[i].db.sightingsOf(id)
      of rqPage:
        ans.rows = w.slots[i].db.listContents(max(q.req.limit, 0), max(q.req.offset, 0), noMarks)
      of rqPlan:
        ans.rows = w.slots[i].db.compactionPlan(q.req.seenBefore, q.req.ids, noMarks)
      of rqShots: ans.shotTable = w.slots[i].db.readShotTable()
      of rqCounts: ans.counts = w.slots[i].db.counts(noMarks)
      else: discard
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
    w.d.reply(q, ans)

proc picksTurn(w: var Worker; q: var Queued) =
  ## A pick read or write of an open project store. A store that could not be opened
  ## and a read-only one refuse a write with one answer. A stored mark that cannot be
  ## read is left out of the answer and logged.
  let i = w.find(q.req.store)
  let writing = q.req.kind == rqPicksWrite
  if i < 0 or w.slots[i].kind != skProject:
    w.d.reply(q, q.answerFor(akUnavailable, "pick marks need an open project"))
    return
  let why = w.whyNot(q.req.store, i, writing)
  var ans = q.answerFor()
  if writing and w.slots[i].state in {ssUnavailable, ssReadOnly}:
    ans = q.answerFor(akUnavailable, NoPickWrites)
  elif why.len > 0:
    ans = q.answerFor(akUnavailable, why)
  elif not w.slots[i].noMarks:
    let id = q.req.pickContent
    try:
      if writing:
        for source in q.req.pickSources:
          var modified: Time
          let identity = quickIdentity(source.path, modified)
          if identity.size != source.stamp.size or identity.quick != source.stamp.quick or
              nsOf(modified) != source.stamp.modified:
            raise newException(IOError, source.path.extractFilename &
              " has changed on disk. Reopen the file or gather again.")
        let number = w.slots[i].db.writePicks(id, q.req.picks, q.req.removeUserPicks)
        if number == w.slots[i].lastSeq + 1:
          w.slots[i].lastSeq = number
      else:
        var skipped: seq[string] = @[]
        ans.picks = w.slots[i].db.readPicks(id, skipped)
        for mark in skipped:
          w.say("The stored first-break mark of " & mark & " is not valid and is not shown.")
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
  w.d.reply(q, ans)

proc listsReadTurn(w: Worker; q: var Queued) =
  ## The lists of a file at `path`, or of the open project store. A missing file
  ## is two empty lists. The user's database is not read.
  if q.req.path.len > 0:
    var ans = q.answerFor()
    ans.listsRead = true
    ans.projectId = q.req.projectId
    try:
      let read = readListsAt(q.req.path)
      ans.stationMoves = read.moves
      ans.traceRules = read.rules
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
      ans.listsRead = true
      ans.projectId = q.req.projectId
    w.d.reply(q, ans)
    return
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, false)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  elif w.slots[i].kind == skUser:
    w.d.reply(q, q.answerFor(akUnavailable, UserLists))
  else:
    var ans = q.answerFor()
    ans.listsRead = true
    ans.projectId = q.req.projectId
    try:
      let read = w.slots[i].db.readLists()
      ans.stationMoves = read.moves
      ans.traceRules = read.rules
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
      ans.listsRead = true
      ans.projectId = q.req.projectId
    w.d.reply(q, ans)

proc listsWriteTurn(w: Worker; q: var Queued) =
  ## Replaces both lists of the project store the request names. Refused, and
  ## nothing written, when that store is gone, read-only, or the user's own.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, true)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  elif w.slots[i].kind == skUser:
    w.d.reply(q, q.answerFor(akUnavailable, UserLists))
  else:
    try:
      w.slots[i].db.writeLists(q.req.stationMoves, q.req.traceRules)
      w.d.reply(q, q.answerFor())
    except CatchableError as e:
      w.d.reply(q, q.answerFor(akFailed, e.msg))

proc countReadTurn(w: Worker; q: var Queued) =
  ## A page of the stored job counts, of station figures, or of fold bins, of the store
  ## the request names. Refused, and nothing read, when that store is gone or is the
  ## user's own database.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, false)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  elif w.slots[i].kind == skUser:
    w.d.reply(q, q.answerFor(akUnavailable, UserCountRead))
  else:
    var ans = q.answerFor()
    try:
      if q.req.kind == rqStationAttr:
        ans.stationPage = w.slots[i].db.readStationAttrs(q.req.attrAsk)
      elif q.req.kind == rqFoldTiles:
        ans.foldPage = w.slots[i].db.readFoldTiles(q.req.foldAsk)
      else:
        ans.countPage = w.slots[i].db.readJobCounts(q.req.countAsk)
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

proc applyJob(db: Database; job: sink JobPayload; ans: var Answer) =
  ## One job-table operation, its own transaction. Not called from inside one. A
  ## plan, a merge or an edit puts what it read or did in `ans`.
  case job.op
  of joPlanShots: ans.shotPlan = db.planShotMerge(job.shots)
  of joMergeShots: ans.shotMerge = db.mergeShotLog(job.shots, job.answer, job.calls)
  of joClearShots: db.clearShotTable()
  of joEditShot: ans.shotEdited = db.editShotCell(job.edit, job.calls)
  of joReplaceReceivers: db.replaceReceivers(job.receivers)
  of joTemplateReceivers: db.setTemplateReceivers(job.totals, job.hasTemplate)
  of joReplaceSurvey:
    db.replaceSurvey(job.receivers, job.totals, job.hasTemplate, job.keepSources, job.preplot,
      job.hasReceiverTemplate, job.relations, job.surveyParts)
  of joCommitSurvey:
    ans.surveyReport = db.commitSurvey(job.surveyCommit, job.receivers, job.totals,
      job.hasTemplate, job.hasReceiverTemplate, job.keepSources, job.relations)
  of joClearSurvey: db.clearSurveyRows()
  of joCommitFile: ans.jobFile = db.commitJobFile(job.fileCommit)
  of joRemoveFiles: ans.jobFiles = db.removeJobFiles(job.fileRemove)
  of joClearCounts: ans.jobClear = db.clearJobCounts(job.countClear)

proc jobTurn(w: var Worker; q: var Queued) =
  ## One job-table write for the store the request names. Refused, and nothing
  ## written, when that store is gone, read-only, or the user's own database.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, true)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
  elif w.slots[i].kind == skUser:
    w.d.reply(q, q.answerFor(akUnavailable, UserJobWrite))
  else:
    try:
      var ans = q.answerFor()
      let writes = q.req.job.op != joPlanShots
      applyJob(w.slots[i].db, move q.req.job, ans)
      w.d.reply(q, ans)
      if writes:
        w.d.poster.post Msg(kind: mkRecordsChanged, recChange: StoreChange(store: q.req.store,
          changeSeq: w.slots[i].lastSeq, tables: true, own: true))
    except CatchableError as e:
      w.d.reply(q, q.answerFor(akFailed, e.msg))

func refuses(op: WriteOp; r: WriteResult): bool =
  ## Whether `op` is an edits write that was not made (`ewConflict`, `ewGone`).
  (op.kind == wkEdits or (op.kind == wkMake and op.encode)) and r.failed.len == 0 and
    r.edits.outcome != ewWritten

func allMade(ops: openArray[WriteOp]; results: openArray[WriteResult]): bool =
  ## Whether every edits write of `ops` was made (`refuses`).
  for o in 0..<ops.len:
    if refuses(ops[o], results[o]): return false
  true

proc commit(w: var Worker; i: int; groups: seq[seq[WriteOp]]; failed: var string;
    wholes: openArray[bool] = []): seq[seq[WriteResult]] =
  ## The writes of `groups` (one group a request) in ONE transaction of slot `i`,
  ## applied in order, their results in the same shape. A group is a SAVEPOINT of its
  ## own: a `StoreError` in it rolls that group back and answers each of its writes
  ## `failed`; the other groups stand. A failure of the transaction itself fails all.
  ## `failed` gets the first failure's words. A group whose `wholes` entry is true is
  ## rolled back too when one of its edits writes is not made (`refuses`): that write
  ## keeps its result, every other answers `NotWhole`.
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
            if g < wholes.len and wholes[g] and not allMade(groups[g], result[g]):
              conn.exec "ROLLBACK TO request"
              for o in 0..<groups[g].len:
                if not refuses(groups[g][o], result[g][o]):
                  result[g][o] = WriteResult(failed: NotWhole)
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
      var wholes: seq[bool]
      for k in members:
        groups.add move(batch[k].req.ops)
        wholes.add batch[k].req.whole
      var failed = ""
      var results = w.commit(i, groups, failed, wholes)
      for n in 0..<members.len:
        var ans = batch[members[n]].answerFor()
        ans.results = move results[n]
        w.d.reply(batch[members[n]], ans)

proc surveyPartTurn(w: Worker; q: var Queued) =
  ## Answers a survey part request in one turn.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, q.req.kind notin {rqSurveyPartPage, rqHeldSurveyFiles,
      rqSurveyPointPage})
  var ans = q.answerFor()
  if why.len > 0:
    ans = q.answerFor(akUnavailable, why)
  elif w.slots[i].kind == skUser:
    ans = q.answerFor(akUnavailable, UserSurveyParts)
  else:
    try:
      template db: untyped = w.slots[i].db
      case q.req.kind
      of rqBeginSurveyFile:
        ans.surveyFile = db.beginSurveyFile(q.req.surveyDraft)
      of rqStageSurveyPart:
        db.stageSurveyPart(q.req.surveyFile, q.req.partNumber, q.req.surveyPart)
      of rqSurveyPartPage:
        ans.surveyPart = db.surveyPartPage(q.req.surveyFile, q.req.afterPart)
      of rqHeldSurveyFiles:
        ans.surveyFiles = db.heldSurveyFiles()
        ans.surveyCounts = db.heldSurveyCounts()
      of rqSurveyPointPage:
        ans.surveyPoints = db.filePointPage(q.req.surveyPointKind, q.req.surveyFile, PartRecords,
          q.req.afterRecord)
      of rqDropSurveyDraft:
        db.dropSurveyDraft(q.req.surveyFile)
      else:
        assert false, "not a survey part request"
    except CatchableError as e:
      ans = q.answerFor(akFailed, e.msg)
  ans.final = true
  w.d.reply(q, ans)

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
        var results = w.commit(i, @[move(q.req.chunks[w.cursor])], failed)
        ans.results = move results[0]
        if failed.len > 0 and w.failedWhy.len == 0:
          w.failedWhy = failed
        inc w.cursor
        w.d.reply(q, ans)
    if w.hasActive and w.cursor >= q.req.chunks.len:
      var fin = q.answerFor(if w.failedWhy.len > 0: akFailed else: akOk, w.failedWhy)
      fin.final = true
      fin.chunk = w.cursor
      w.d.reply(q, fin)
      w.hasActive = false
  of rqPage, rqPlan:
    w.readFor(q)
    w.hasActive = false
  of rqBeginSurveyFile, rqStageSurveyPart, rqSurveyPartPage, rqHeldSurveyFiles,
      rqSurveyPointPage, rqDropSurveyDraft:
    w.surveyPartTurn(q)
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
  elif w.slots[at].closeHeld:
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

proc compactTurn(w: var Worker; q: var Queued) =
  ## Removes what is left of the plan the user was shown, in one write. The file is not
  ## rebuilt: its free pages stay in it and a later write reuses them. Refused, and nothing
  ## done, for a database a write is refused. A write that fails answers `akFailed` and
  ## leaves the rows (the transaction rolled back): nothing is half-done.
  let i = w.find(q.req.store)
  let why = w.whyNot(q.req.store, i, true)
  if why.len > 0:
    w.d.reply(q, q.answerFor(akUnavailable, why))
    return
  var ans = q.answerFor()
  template s: untyped = w.slots[i]
  try:
    var number = 0'i64
    s.db.writing ch:
      ans.compacted.removed = s.db.compact(ch, q.req.ids, q.req.seenBefore, q.req.spare)
      number = ch.value
    if number == s.lastSeq + 1:
      s.lastSeq = number # no other program wrote between: this one is ours
    w.d.reply(q, ans)
  except CatchableError as e:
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
    of rqJob:
      w.jobTurn(batch[i])
      inc i
    of rqOpen:
      w.answerHeldCloses()
      w.openStore(batch[i])
      inc i
    of rqClose:
      w.closeStore(batch[i])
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
    of rqCompact:
      w.compactTurn(batch[i])
      inc i
    of rqJobCountRead, rqStationAttr, rqFoldTiles:
      w.countReadTurn(batch[i])
      inc i
    of rqPicksRead, rqPicksWrite:
      w.picksTurn(batch[i])
      inc i
    of rqListsRead:
      w.listsReadTurn(batch[i])
      inc i
    of rqListsWrite:
      w.listsWriteTurn(batch[i])
      inc i
    else:
      w.readFor(batch[i])
      inc i

proc dropBulk(w: var Worker; rest: var seq[Queued]) =
  ## At the stop: the bulk request in hand and those waiting are answered dropped.
  if w.hasActive:
    let why = "stopped after " & $w.cursor & " of " & $w.active.req.chunks.len & " chunks"
    var ans = w.active.answerFor(akDropped, why)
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
          if found.ids.len > 0 or found.more:
            w.d.poster.post Msg(kind: mkRecordsChanged, recChange: StoreChange(store: s.id,
              changeSeq: s.lastSeq, ids: if found.more: @[] else: found.ids,
              overflow: found.more))
          else:
            w.d.poster.post Msg(kind: mkRecordsChanged, recChange: StoreChange(store: s.id,
              changeSeq: s.lastSeq, tables: true))
      except CatchableError:
        discard # a read that fails now is tried again at the next poll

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

proc newStoreThread*(poster: sink Poster): StoreThread =
  ## Starts the thread; it reports through `poster`.
  let p = cast[ptr StoreObj](allocShared0(sizeof(StoreObj)))
  initLock p.lock
  initCond p.changed
  initCond p.over
  p.poster = poster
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

proc acceptsRequests*(x: StoreThread): bool =
  ## Whether the thread accepts new requests at the time of the check.
  if x.p != nil:
    withLock x.p.lock:
      result = not x.p.quit

proc openStore*(x: StoreThread; path: string; kind: StoreKind; mode = dmReadWrite;
    stamp = OpenStamp()): StoreId =
  ## Starts opening the database at `path` (made when it is not there, read-write; the
  ## user's own and a project's, with their folder; a project's, opened for writing, records
  ## `stamp`: `stampOpened`),
  ## and names it at once: requests for it may follow, and are served after the open.
  ## The state comes through the inbox (`mkRecordsState`). `NoStore` once stopped.
  if x.p == nil:
    return NoStore
  withLock x.p.lock:
    inc x.p.nextStore
    result = StoreId(x.p.nextStore)
    if push(x.p, openRequest(result, path, kind, mode, stamp), nil) == NoRequest:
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
        why: "no answer within " & $deadlineMs & " ms"), waitUntilAnswered = deadlineMs < 0)

proc ask*(x: StoreThread; req: sink Request; deadlineMs: int): Answer =
  ## A job thread's request, answered here: the same queue as `send`, so the answer
  ## reflects every write handed in before it. At the deadline the answer is
  ## `akTimeout` (the request is not cancelled: the thread still runs it, and its
  ## answer is dropped). `akUnavailable` when the thread has stopped. Not for a
  ## bulk write or an open (`send` those), and a `Defect` on the store thread,
  ## which would wait for itself. A close is answered only once the connection is gone.
  askOn(x.p, req, deadlineMs)

proc ask*(x: StoreLink; req: sink Request; deadlineMs: int): Answer =
  ## `ask` through a link (a job's thread). A negative deadline waits for the
  ## definitive outcome of the request, including a held write.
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
