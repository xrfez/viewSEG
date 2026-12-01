## What is said to the store thread (`storethread`) and what it says back: plain
## values only. A request holds strings, integers and sequences of the value types
## of `queries`; an answer holds the same. Nothing here is a `ref`, a `Database` or
## a `Statement`, so a request is moved to the thread and an answer is moved to the
## inbox (or to the job thread that asked) with nothing shared.
##
## This module sits below `inbox`, which carries the answers as messages, and below
## `storethread`, which makes them.

import std/[options, os]
import ../store/db
import ../[edits, treatas]
import ./[queries, traveldecide, travelnames]

type
  StoreId* = distinct int32
    ## One open database of the thread, named by the caller before it is open.

  RequestId* = distinct uint64
    ## One request, numbered in the order the thread took them. An answer carries the
    ## id of its request, so a receiver can drop one it no longer waits for.

  StoreKind* = enum
    skUser    ## the program's own database (no project open)
    skProject ## a project's database

  StoreState* = enum
    ssOpening     ## the thread is opening the file (it may wait on a busy one)
    ssReady       ## open for reading and writing
    ssReadOnly    ## open for reading only
    ssUnavailable ## it could not be opened, with the reason in words
    ssClosed      ## closed on request

  TravelSpec* = object
    ## What the thread needs to open a project's records by the decision of
    ## `traveldecide`: the working copy and the copy fetched from the project folder both
    ## lie on local disks (in the key folder), and nothing here is opened in the project
    ## folder itself.
    keyFolder*: string ## the project's folder of working copies (`travelnames.localDir`);
                         ## "" when the project has no key: its records live for the session
    incoming*: string ## the local path the folder copy was fetched to; "" when none was
    incomingStamp*: string ## that copy's size and modification time in the project folder,
                             ## as text (kept as the base's stamp when the copy is used)
    fetchError*: string ## "" or why the fetch failed: the folder copy then counts as
                          ## unreadable, whatever `incoming` holds
    projectId*: string ## the project's own id; "" for a project made before ids
    folder*: string ## the project folder (canonical): for the orphan list and the words
    name*: string ## the project's name, for the orphan list
    writable*: bool ## this program holds the project's lock and may write it

  WriteBack* = enum
    ## What the later write-back is to do with the project, as the open decided.
    wbNever   ## nothing is written back (read-only, or this run only)
    wbNormal  ## written back when the records were worked on
    wbAtOnce  ## written back now: the working copy holds work the folder does not
    wbHeld    ## nothing until the folder copy reads again
    wbBlocked ## nothing while the unusable file is in the project folder

  TravelStatus* = object
    ## How a project's records were opened. Everything the write-back needs to know of
    ## the decision is here; `decided` is false for a database opened by path alone.
    decided*: bool
    outcome*: OpenOutcome
    row*: int ## the decision's row (0: the open's own, not from the table)
    severity*: Severity
    words*: string ## what to say now, "" for nothing
    afterWords*: string ## said only once the file in the project folder was renamed
                          ## (`folderAside`), which this thread does not do
    writeBack*: WriteBack
    confirmPending*: bool ## the pending copy was written: the base is now that copy
    expectAbsent*: bool ## the first write-back expects no file at its target
    offerImport*: bool ## `asidePath` holds work the folder does not
    asidePath*: string ## where the working copy was set aside, "" when it was not
    folderAside*: string ## the name the unusable file in the project folder is to take
                           ## ("" for none); the file itself is as it was

  StoreStatus* = object
    ## What the thread says about one database: a message of its own.
    store*: StoreId
    path*: string
    kind*: StoreKind
    state*: StoreState
    why*: string          ## `ssUnavailable`: the reason, in words
    travel*: TravelStatus ## a project opened by `openProject`

  StoreChange* = object
    ## Another connection (another program, or a second window) changed contents.
    store*: StoreId
    changeSeq*: int64    ## the highest `changed_seq` read
    ids*: seq[ContentId] ## the contents written since the last report
    overflow*: bool      ## too many to list: `ids` is empty, and everything is read again

  WriteKind* = enum
    wkEdits           ## `writeEdits`: compare-and-set of a content's edits
    wkTreat           ## `setTreatPart` (interactive writes only)
    wkTreatIfOlder    ## `setTreatPartIfOlder`: a stored treat that is newer stays
    wkSighting        ## `upsertSighting` (interactive writes only)
    wkSightingIfNewer ## `upsertSightingIfNewer`: `seen_at` never moves backwards
    wkContent         ## `upsertContent`, and `upsertSighting` too when `path` is not empty
    wkFull            ## `setFull`
    wkTouch           ## `touch`
    wkPause           ## waits `ms` once the rest of its chunk is committed (pacing a bulk write; tests)
    wkRemove          ## `removeContents` of `ids` (interactive writes only)
    wkRemoveApart     ## `removeApart` of the row `apart` (interactive writes only)
    wkMake
      ## `makeContentAt` (a file's content, found only by its path and time when it has no
      ## full hash), and with `encode` its first edits written in the same write
      ## (`writeEdits`, expecting the row the content has: none for a new one)
    wkJoin ## `joinContents` of `ids[0]` into `ids[1]` (interactive writes only)

  WriteOp* = object
    ## One write. The fields a kind does not use stay at their defaults; build one
    ## with the procs below.
    kind*: WriteKind
    id*: ContentId ## all but `wkContent`, `wkPause`
    expected*: int64 ## `wkEdits`: the revision the caller read (0: no row)
    row*: EditsRow ## `wkEdits`
    lists*: EditLists
      ## `wkEdits` with `encode`: the edits, made into `row` on the store thread
      ## (`toEditsRow`: a list of a million traces is a third of a second's work)
    encode*: bool ## `wkEdits`: `row` is made from `lists` and `row.changedAt`
    part*: TreatPart ## `wkTreat`
    value*: Option[string] ## `wkTreat`: none is automatic
    path*, name*: string ## `wkSighting`, `wkContent`
    modified*: int64 ## `wkSighting`, `wkContent`
    now*: int64 ## the time to record, Unix nanoseconds
    size*: int64 ## `wkContent`
    quick*: uint64 ## `wkContent`
    full*: Option[uint64] ## `wkContent`; `wkFull`: the hash to set
    traces*: int ## `wkContent`
    ids*: seq[ContentId] ## `wkTouch`, `wkRemove`
    apart*: int64 ## `wkRemoveApart`
    opened*: bool ## `wkTouch`
    ms*: int ## `wkPause`

  WriteResult* = object
    ## What one write came to, in the order the writes were given.
    failed*: string
      ## empty when the write was made; else why not, in words: a `StoreError` rolled
      ## back the whole batch it was in, and every write of that batch says so
    edits*: EditsWrite ## `wkEdits`
    done*: bool
      ## the treat and sighting kinds: false when the content is gone, or, for the
      ## guarded ones, the stored value was newer and stayed
    id*: ContentId ## `wkContent`
    full*: FullSet ## `wkFull`
    removed*: int64 ## `wkRemove`: how many of the contents existed
    join*: JoinOutcome ## `wkJoin`
    why*: string ## `wkJoin`: what could not be read, when it was not done

  PlaceAs* = enum
    ## How a write-back's place ended (`rqPlaced`). A mirror of the disk thread's
    ## outcome, so this module does not depend on the inbox.
    paWritten ## the copy is in the project folder
    paMoved ## the file there was not the one this computer last wrote; nothing was written
    paFailed ## the copy could not be placed; the file there is as it was

  RequestKind* = enum
    rqOpen      ## open a database (interactive)
    rqClose     ## close it (interactive)
    rqLookup    ## `lookup` (interactive)
    rqContents  ## `contentsById` (interactive); the answer is `rows`
    rqSightings ## `sightingsOf` each of `ids` (interactive); the answer is `sightings`
    rqWrite     ## writes, committed with every other write taken in the turn (interactive)
    rqFence     ## answered when everything handed in before it is done (interactive)
    rqSnapshot  ## hand a snapshot to the disk thread now, when one is owed (interactive)
    rqPlaced    ## the disk thread's report of a write-back (interactive)
    rqBackup    ## `VACUUM INTO` `path` (interactive): a copy for the project folder, after queued writes
    rqInspect   ## read a fetched copy at `path` (interactive); the answer's `inspectProblem`
    rqBulkWrite ## chunks of writes, a transaction each (bulk)
    rqPage      ## `listContents` (bulk); the answer is `rows`
    rqPlan      ## `compactionPlan` (bulk); the answer is `rows`

  Request* = object
    ## Build one with the procs below; `send` and `ask` of `storethread` give it its id.
    store*: StoreId
    kind*: RequestKind
    path*: string               ## `rqOpen`
    storeKind*: StoreKind       ## `rqOpen`
    mode*: DatabaseMode         ## `rqOpen`
    travel*: Option[TravelSpec] ## `rqOpen`: a project's records (`path` and `mode` are
                                ## then made from it)
    items*: seq[LookupItem]     ## `rqLookup`
    ids*: seq[ContentId]        ## `rqContents`, `rqSightings`; `rqPlan`: the contents to spare
    ops*: seq[WriteOp]          ## `rqWrite`
    chunks*: seq[seq[WriteOp]]  ## `rqBulkWrite`
    limit*, offset*: int        ## `rqPage`
    seenBefore*: int64          ## `rqPlan`
    writeBack*: bool            ## `rqClose`, `rqBulkWrite`: hand a snapshot over before answering
    placeKey*: string           ## `rqPlaced`: the copy id the place was asked with
    placeRequest*: int          ## `rqPlaced`: the place's number
    placeAs*: PlaceAs           ## `rqPlaced`
    placeStamp*: string         ## `rqPlaced`: the file's stamp, when known
    placeStampKnown*: bool      ## `rqPlaced`: false when the file could not be looked at
    placeWords*: string         ## `rqPlaced`: why a place failed, or why a stamp is unknown
    projectId*: string          ## `rqBackup`, `rqInspect`: the project the copy must belong to
    bareClose*: bool            ## `rqClose`: do not hand a write-back; the caller replaces the file
    truncateWal*: bool          ## `rqClose`: checkpoint TRUNCATE before the connection goes
    dropClose*: bool            ## `rqClose`: give up a close still held; the connection stays

  AnswerKind* = enum
    akOk          ## made: the payload fields are filled
    akUnavailable ## the database is not open (or cannot take it), or the thread has stopped
    akFailed      ## a read failed: `why` says how
    akDropped     ## a bulk request the stop did not run (or ran only in part)
    akTimeout     ## `ask` only: the deadline came first

  Answer* = object
    store*: StoreId
    request*: RequestId
    kind*: AnswerKind
    why*: string
    lookups*: seq[Lookup]      ## `rqLookup`
    rows*: seq[ContentRow]     ## `rqContents`, `rqPage`, `rqPlan`
    sightings*: seq[Sighting]  ## `rqSightings`: those of each content in turn, the latest first
    results*: seq[WriteResult] ## `rqWrite`; `rqBulkWrite`: the chunk `chunk`'s
    chunk*: int
      ## `rqBulkWrite`: the chunk `results` is of (from 0); the last answer of the request
      ## has `final` set and `chunk` the number of chunks done
    final*: bool ## `rqBulkWrite`: the request is over (done, or dropped)
    placing*: bool ## a snapshot was handed to the disk thread
    placeKey*: string ## that snapshot's copy id, so the place can be waited for
    placeRequest*: int ## that place's number
    inspectProblem*: int8 ## `rqInspect`: `CopyProblem` ordinal; 0 is a good copy

const
  NoStore* = StoreId(0)
  NoRequest* = RequestId(0)

proc `==`*(a, b: StoreId): bool {.borrow.}
proc `==`*(a, b: RequestId): bool {.borrow.}
proc `$`*(a: StoreId): string {.borrow.}
proc `$`*(a: RequestId): string {.borrow.}

func isBulk*(k: RequestKind): bool =
  ## Whether the thread runs a request of this kind only when no interactive one waits.
  k in {rqBulkWrite, rqPage, rqPlan}

# --------------------------------------------------------------- writes ---

func editsOp*(id: ContentId; expected: int64; row: EditsRow): WriteOp =
  WriteOp(kind: wkEdits, id: id, expected: expected, row: row)

func editsOp*(id: ContentId; expected: int64; lists: sink EditLists; changedAt: int64;
    extra = ""): WriteOp =
  ## `editsOp` of `lists`, made into a row on the store thread, not the caller's; `extra`
  ## (what a later version wrote, as it was read) is written back unchanged.
  WriteOp(kind: wkEdits, id: id, expected: expected, lists: lists, encode: true,
    row: EditsRow(changedAt: changedAt, extra: extra))

func treatOp*(id: ContentId; part: TreatPart; value: Option[string]; now: int64): WriteOp =
  WriteOp(kind: wkTreat, id: id, part: part, value: value, now: now)

func treatIfOlderOp*(id: ContentId; part: TreatPart; value: Option[string];
    now: int64): WriteOp =
  WriteOp(kind: wkTreatIfOlder, id: id, part: part, value: value, now: now)

func sightingIfNewerOp*(id: ContentId; path, name: string; modified, now: int64): WriteOp =
  WriteOp(kind: wkSightingIfNewer, id: id, path: path, name: name, modified: modified,
    now: now)

func sightingOp*(id: ContentId; path, name: string; modified, now: int64): WriteOp =
  WriteOp(kind: wkSighting, id: id, path: path, name: name, modified: modified, now: now)

func contentOp*(size: int64; quick: uint64; full: Option[uint64]; traces: int; now: int64;
    path = ""; name = ""; modified = 0'i64): WriteOp =
  ## A content to make or find; with a `path` it is also seen there.
  WriteOp(kind: wkContent, size: size, quick: quick, full: full, traces: traces, now: now,
    path: path, name: name, modified: modified)

func fullOp*(id: ContentId; full: uint64): WriteOp =
  WriteOp(kind: wkFull, id: id, full: some(full))

func touchOp*(ids: seq[ContentId]; now: int64; opened = false): WriteOp =
  WriteOp(kind: wkTouch, ids: ids, now: now, opened: opened)

func pauseOp*(ms: int): WriteOp =
  WriteOp(kind: wkPause, ms: ms)

func makeOp*(size: int64; quick: uint64; full: Option[uint64]; traces: int; now: int64;
    path, name: string; modified: int64): WriteOp =
  ## The content of the file at `path` (`makeContentAt`), made or found.
  WriteOp(kind: wkMake, size: size, quick: quick, full: full, traces: traces, now: now,
    path: path, name: name, modified: modified)

func makeOp*(size: int64; quick: uint64; full: Option[uint64]; traces: int; now: int64;
    path, name: string; modified: int64; lists: sink EditLists; extra = ""): WriteOp =
  ## `makeOp` with the content's first edits, written in the same write: one transaction, so
  ## a content is never left made without them.
  WriteOp(kind: wkMake, size: size, quick: quick, full: full, traces: traces, now: now,
    path: path, name: name, modified: modified, lists: lists, encode: true,
    row: EditsRow(changedAt: now, extra: extra))

func joinOp*(dup, keep: ContentId; now: int64): WriteOp =
  ## `dup` joined into `keep` (`joinContents`).
  WriteOp(kind: wkJoin, ids: @[dup, keep], now: now)

func removeOp*(ids: seq[ContentId]): WriteOp =
  ## The contents go, with their sightings, edits and treat.
  WriteOp(kind: wkRemove, ids: ids)

func removeApartOp*(apart: int64): WriteOp =
  WriteOp(kind: wkRemoveApart, apart: apart)

# ------------------------------------------------------------- requests ---

func openRequest*(store: StoreId; path: string; kind: StoreKind;
    mode = dmReadWrite): Request =
  Request(store: store, kind: rqOpen, path: path, storeKind: kind, mode: mode)

func openProjectRequest*(store: StoreId; spec: TravelSpec): Request =
  ## Opens a project's records as `traveldecide` says; `path` is the working copy's.
  Request(store: store, kind: rqOpen, path: spec.keyFolder / WorkingName,
    storeKind: skProject, mode: if spec.writable: dmReadWrite else: dmReadOnly,
    travel: some(spec))

func closeRequest*(store: StoreId; writeBack = false; bare = false;
    truncate = false): Request =
  ## Closes the database. With `writeBack`, when the working records are ahead and a
  ## write-back is allowed, a snapshot is handed to the disk thread first and the answer
  ## carries `placing`, `placeKey` and `placeRequest`, so the caller can wait for that
  ## place before it lets the project's lock go. A write-back already due is handed over
  ## the same way even when `writeBack` is false, so a close does not drop it. When a
  ## snapshot is already outstanding, the close waits for that place and, if the working
  ## copy is still ahead, hands a new snapshot; the answer names that later one, never
  ## the one that was already outstanding. A write accepted after the close was asked is
  ## in the snapshot the answer names; a write after that snapshot is handed is refused
  ## with the closing words, including one taken after the place is reported and the
  ## connection has gone.
  ## When the snapshot fails, the answer carries the error and no `placing`: a write
  ## queued meanwhile is then only in the local database, not in any folder copy.
  ## The answer comes once that snapshot is handed over, not once the folder has the
  ## file. The connection stays until that place is reported (the counters move then)
  ## and is closed at once when nothing was handed over.
  ## `bare` closes without handing a write-back, even one already due. Import uses it:
  ## the local file is about to be replaced, and nothing may be written into the project
  ## folder. A write-back already handed over is still waited for; none is started.
  ## `truncate` runs `wal_checkpoint(TRUNCATE)` as the connection goes: only Import, whose
  ## place of a closed database needs an empty `-wal`. Every other close leaves that to
  ## sqlite.
  Request(store: store, kind: rqClose, writeBack: writeBack, bareClose: bare,
    truncateWal: truncate)

func dropCloseRequest*(store: StoreId): Request =
  ## Gives up a close still held for `store`. The connection stays. `akUnavailable` when
  ## the database is already gone, or the close was already answered and will finish.
  Request(store: store, kind: rqClose, dropClose: true)

func lookupRequest*(store: StoreId; items: seq[LookupItem]): Request =
  Request(store: store, kind: rqLookup, items: items)

func contentsRequest*(store: StoreId; ids: seq[ContentId]): Request =
  Request(store: store, kind: rqContents, ids: ids)

func sightingsRequest*(store: StoreId; ids: seq[ContentId]): Request =
  Request(store: store, kind: rqSightings, ids: ids)

func writeRequest*(store: StoreId; ops: seq[WriteOp]): Request =
  Request(store: store, kind: rqWrite, ops: ops)

func fenceRequest*(store: StoreId): Request =
  Request(store: store, kind: rqFence)

func backupRequest*(store: StoreId; path: string; projectId = ""): Request =
  ## A compacted copy of `store` at `path` (`VACUUM INTO`). The name must be free: the
  ## store refuses to overwrite. Asked, not sent: the job waits for the copy. With a
  ## project id, the snapshot is stamped as that project's folder copy before the answer.
  Request(store: store, kind: rqBackup, path: path, projectId: projectId)

func inspectRequest*(store: StoreId; path, projectId: string): Request =
  ## Reads the fetched copy at `path` (`inspectCopy`) on the store thread. The answer is
  ## `akOk` for a good copy of `projectId`, otherwise `akFailed` with `inspectProblem`.
  Request(store: store, kind: rqInspect, path: path, projectId: projectId)

func guarded*(kind: WriteKind): bool =
  ## Whether a bulk write may hold it: a newer value cannot lose to it.
  kind notin {wkTreat, wkSighting, wkRemove, wkRemoveApart, wkJoin, wkMake}

func bulkWriteRequest*(store: StoreId; chunks: seq[seq[WriteOp]]; writeBack = false): Request =
  ## Only guarded writes (`guarded`): any other is a `Defect`, the caller's mistake.
  ## With `writeBack`, a snapshot is handed over after the last chunk when one is owed;
  ## the final answer then carries `placing`, as a close's does.
  for chunk in chunks:
    for op in chunk:
      doAssert op.kind.guarded, "a bulk write holds only guarded writes (see `guarded`)"
  Request(store: store, kind: rqBulkWrite, chunks: chunks, writeBack: writeBack)

func snapshotRequest*(store: StoreId): Request =
  ## Asks for a snapshot now, when one is owed. The answer carries `placing` once the
  ## snapshot is handed to the disk thread, or `placing` false and `why` when it is not.
  Request(store: store, kind: rqSnapshot)

func placedRequest*(store: StoreId; key: string; request: int; outcome: PlaceAs;
    stamp: string; stampKnown: bool; words = ""): Request =
  ## The disk thread's report of a write-back. `key` is the copy id the place was asked
  ## with; a report whose key is not the one outstanding is ignored.
  Request(store: store, kind: rqPlaced, placeKey: key, placeRequest: request,
    placeAs: outcome, placeStamp: stamp, placeStampKnown: stampKnown, placeWords: words)

func whyInvalid*(req: Request): string =
  ## Why the thread would refuse the request, in words; "" when it is whole. Checked
  ## on the caller's thread, for requests built by hand.
  func bad(op: WriteOp; bulk: bool): string =
    if op.kind == wkFull and op.full.isNone:
      "a wkFull write without a hash"
    elif bulk and not op.kind.guarded:
      "a bulk write holds only guarded writes, not " & $op.kind
    else:
      ""
  case req.kind
  of rqWrite:
    for op in req.ops:
      result = bad(op, false)
      if result.len > 0:
        return
  of rqBulkWrite:
    for chunk in req.chunks:
      for op in chunk:
        result = bad(op, true)
        if result.len > 0:
          return
  of rqOpen, rqClose, rqLookup, rqContents, rqSightings, rqFence, rqSnapshot, rqPlaced,
      rqBackup, rqInspect, rqPage, rqPlan:
    discard

func pageRequest*(store: StoreId; limit, offset: int): Request =
  Request(store: store, kind: rqPage, limit: limit, offset: offset)

func planRequest*(store: StoreId; seenBefore: int64; keep: seq[ContentId]): Request =
  Request(store: store, kind: rqPlan, seenBefore: seenBefore, ids: keep)
