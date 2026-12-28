## What is said to the store thread (`storethread`) and what it says back: plain
## values only. A request holds strings, integers and sequences of the value types
## of `queries`, `jobqueries` and `pickstore`. No message holds a `ref`,
## a `Database` or a `Statement`, so a request is moved to the thread and an answer
## is moved to the inbox (or to the job thread that asked) with nothing shared.
## A job-table operation is `rqJob`: the operation and its rows, for the store named
## when the request was made. A shot-log merge is two of them: `joPlanShots` reads
## the plan and writes nothing, `joMergeShots` commits the input with the answer.
## A page of the stored job counts is `rqJobCountRead` (`jobCountReadRequest`).
## A page of the stored fold is `rqFoldTiles` (`foldTileRequest`).
## Survey parts stage and page one part per bulk request. The survey write publishes them.
## Station moves and trace rules are `rqListsRead` and `rqListsWrite` (`liststore`).
##
## This module sits below `inbox`, which carries the answers as messages, and below
## `storethread`, which makes them.

import std/options
import ../store/db
import ../[edits, stationmoves, tracerules, treatas]
import ./[foldread, jobcountread, jobcountwrite, jobqueries, pickstore, queries, surveyparts]

from surveypoints import SurveyPointKind, HeldSurveyPoint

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

  StoreStatus* = object
    ## What the thread says about one database: a message of its own.
    store*: StoreId
    path*: string
    kind*: StoreKind
    state*: StoreState
    why*: string                ## `ssUnavailable`: the reason, in words
    hasLists*: bool             ## a project database was opened and its lists were read
    stationMoves*: StationMoves ## with `hasLists`: the moves stored there
    traceRules*: TraceRules     ## with `hasLists`: the rules stored there

  StoreChange* = object
    ## Another connection (another program, or a second window) changed contents.
    store*: StoreId
    changeSeq*: int64    ## the highest `changed_seq` read
    ids*: seq[ContentId] ## the contents written since the last report
    overflow*: bool      ## too many to list: `ids` is empty, and everything is read again
    tables*: bool
      ## the database changed and `ids` names no content: job tables, or another table
      ## this connection does not list. A content change leaves this false
    own*: bool
      ## a job-table write of this connection committed (`rqJob`), not another
      ## connection's: `tables` is true and `ids` empty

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

  JobOp* = enum
    joPlanShots         ## `planShotMerge` of `shots`; the answer's `shotPlan`
    joMergeShots        ## `mergeShotLog` of `shots` with `answer`; the answer's `shotMerge`
    joClearShots        ## `clearShotTable`
    joReplaceReceivers  ## `replaceReceivers` of `receivers`
    joTemplateReceivers ## `setTemplateReceivers` of `totals` when `hasTemplate`
    joReplaceSurvey     ## `replaceSurvey` of `receivers` and `totals`, one transaction
    joCommitSurvey      ## Publishes a staged survey and its derived rows.
    joClearSurvey       ## `clearSurveyRows`
    joCommitFile        ## `commitJobFile` of `fileCommit`, one transaction
    joRemoveFiles       ## `removeJobFiles` of `fileRemove`, one transaction a file
    joEditShot          ## `editShotCell` of `edit`; the answer's `shotEdited`
    joClearCounts       ## `clearJobCounts` of `countClear`, one transaction

  JobPayload* = object
    ## One job-table operation and the rows it writes. The fields an operation does
    ## not use stay at their defaults.
    op*: JobOp
    shots*: ShotInput ## `joPlanShots`, `joMergeShots`
    answer*: ShotAnswer ## `joMergeShots`
    edit*: ShotEdit ## `joEditShot`
    calls*: ShotCallSet ## `joMergeShots`, `joEditShot`: the calls of the measured shots moved
    receivers*: seq[JobReceiverRow] ## `joReplaceReceivers`, `joReplaceSurvey`
    totals*: seq[TemplateReceivers] ## `joTemplateReceivers`, `joReplaceSurvey`
    preplot*: Option[SurveyPreplot] ## Ordered station files supplied with a survey fill.
    hasTemplate*: bool
      ## `joTemplateReceivers`, `joReplaceSurvey`: false clears every source's total
    hasReceiverTemplate*: bool
      ## `joReplaceSurvey`: O records supply the counts, including zeros for omissions.
    keepSources*: bool ## `joReplaceSurvey`: preserve a station's count when rows bring none.
    relations*: RelationChange ## `joReplaceSurvey`.
    surveyCommit*: SurveyCommit ## Staged files and point records for publication.
    surveyParts*: SurveyPartCommit ## `joReplaceSurvey`: packed kinds to replace and files to hold.
    fileCommit*: JobFileCommit ## `joCommitFile`
    fileRemove*: JobFileRemove ## `joRemoveFiles`
    countClear*: JobCountClear ## `joClearCounts`

  RequestKind* = enum
    rqOpen            ## open a database (interactive)
    rqClose           ## close it (interactive)
    rqLookup          ## `lookup` (interactive)
    rqContents        ## `contentsById` (interactive); the answer is `rows`
    rqSightings       ## `sightingsOf` each of `ids` (interactive); the answer is `sightings`
    rqWrite           ## writes, committed with every other write taken in the turn (interactive)
    rqJob
      ## one job-table operation (`JobPayload`) for the store named at submit, one
      ## transaction (interactive): a stop commits it or it was never started
    rqFence ## answered when everything handed in before it is done (interactive)
    rqJobCountRead
      ## `readJobCounts` of `countAsk` for a project's store (interactive); the answer's
      ## `countPage`
    rqStationAttr
      ## `readStationAttrs` of `attrAsk` for a project's store (interactive); the answer's
      ## `stationPage`
    rqFoldTiles
      ## `readFoldTiles` of `foldAsk` for a project's store (interactive); the answer's
      ## `foldPage`
    rqBackup ## `VACUUM INTO` `path` (interactive): a copy for the project folder, after queued writes
    rqInspect ## read a fetched copy at `path` (interactive); the answer's `inspectProblem`
    rqCounts ## `counts` (interactive); the answer's `counts`
    rqCompact
      ## `compact` of the plan `ids` (`seenBefore`, sparing `spare`), one write and no
      ## rebuild (interactive); the answer's `compacted`
    rqBulkWrite ## chunks of writes, a transaction each (bulk)
    rqPage ## `listContents` (bulk); the answer is `rows`
    rqPlan ## `compactionPlan` (bulk); the answer is `rows`
    rqShots ## `readShotTable` (interactive); the answer is `shotTable`
    rqPicksRead ## First-break marks for one content of a project.
    rqPicksWrite ## Keep or remove marks for one content.
    rqListsRead
      ## `readLists` of the open project store, or of `path` when that is set
      ## (interactive). The answer has `listsRead` and the two lists
    rqListsWrite
      ## `writeLists` of `stationMoves` and `traceRules` for the project store
      ## named at submit, one transaction (interactive). Refused on the user's
      ## database. Not a bulk write

    rqBeginSurveyFile ## Creates an incoming file with its headers (bulk).
    rqStageSurveyPart ## Stages one packed part of an incoming file (bulk).
    rqSurveyPartPage ## Reads one packed part of a held file (bulk).
    rqHeldSurveyFiles ## Lists held survey files and their headers, and counts what they hold (bulk).
    rqSurveyPointPage ## Reads one page of a held file's points, in the file's order (bulk).
    rqDropSurveyDraft ## Discards a staged file (bulk).

  Request* = object
    ## Build one with the procs below; `send` and `ask` of `storethread` give it its id.
    store*: StoreId
    kind*: RequestKind
    path*: string                     ## `rqOpen`; `rqListsRead`: a file to read, else the open store
    storeKind*: StoreKind             ## `rqOpen`
    mode*: DatabaseMode               ## `rqOpen`
    stamp*: OpenStamp                 ## `rqOpen` of a project's database: what is recorded of the project
    items*: seq[LookupItem]           ## `rqLookup`
    ids*: seq[ContentId]
      ## `rqContents`, `rqSightings`; `rqPlan`: the contents to spare; `rqCompact`: the plan
    ops*: seq[WriteOp]                ## `rqWrite`
    whole*: bool
      ## `rqWrite`: all or none: an edits write another program came first to (`ewConflict`)
      ## or whose content is gone (`ewGone`) rolls every write of the request back
      ## (`NotWhole`)
    job*: JobPayload ## `rqJob`: the operation and its rows
    countAsk*: CountAsk ## `rqJobCountRead`
    attrAsk*: AttrAsk ## `rqStationAttr`
    foldAsk*: FoldTileAsk ## `rqFoldTiles`
    chunks*: seq[seq[WriteOp]] ## `rqBulkWrite`
    limit*, offset*: int ## `rqPage`
    seenBefore*: int64 ## `rqPlan`, `rqCompact`
    spare*: seq[ContentId] ## `rqCompact`: the contents kept whatever the plan says
    projectId*: string
      ## `rqBackup`, `rqInspect`: the project the copy must belong to.
      ## `rqListsRead`: the project the lists are for, copied onto the answer
    pickContent*: ContentId ## The source file's content for either pick request.
    picks*: seq[PickMark] ## The marks to store for `rqPicksWrite`.
    removeUserPicks*: seq[int64] ## User trace ordinals to delete before replacing marks.
    pickSources*: seq[LookupItem] ## Source stamps to recheck before keeping hand picks.
    stationMoves*: StationMoves ## `rqListsWrite`
    traceRules*: TraceRules ## `rqListsWrite`
    truncateWal*: bool ## `rqClose`: checkpoint TRUNCATE before the connection goes
    dropClose*: bool ## `rqClose`: give up a close still held; the connection stays

    surveyDraft*: SurveyFileDraft ## `rqBeginSurveyFile`.
    surveyFile*: int64
      ## `rqStageSurveyPart`, `rqSurveyPartPage`, `rqSurveyPointPage`, `rqDropSurveyDraft`.
    partNumber*: Natural ## `rqStageSurveyPart`: ordinal of the incoming part.
    surveyPart*: SurveyPart ## `rqStageSurveyPart`: the packed records of one part.
    afterPart*: int64 ## `rqSurveyPartPage`: ordinal before the first part to take.
    surveyPointKind*: SurveyPointKind ## Point kind for `rqSurveyPointPage`.
    afterRecord*: int64 = -1
      ## `rqSurveyPointPage`: the file's record (`n`) before the first point to take.

  Compacted* = object
    ## What a removal of old records did. The file is not rebuilt: it keeps its size and a
    ## later write reuses the freed pages.
    removed*: int64 ## the contents removed

  RecordsLook* = object
    ## What a job of the File memory window read of a records database (`mkRecordsInfo`):
    ## the counts and the compaction plan.
    counts*: Counts
    countsWhy*: string ## why the counts could not be read; "" when they were
    plan*: seq[ContentRow] ## what a compaction would remove, the oldest first
    planBefore*: int64 ## the plan's age limit: contents last seen before it (Unix ns; 0: none)
    planWhy*: string ## why the plan could not be made; "" when it was
    auto*: bool ## the look the opening of the database asked for, with the age limit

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
    lookups*: seq[Lookup]               ## `rqLookup`
    rows*: seq[ContentRow]              ## `rqContents`, `rqPage`, `rqPlan`
    sightings*: seq[Sighting]           ## `rqSightings`: those of each content in turn, the latest first
    results*: seq[WriteResult]          ## `rqWrite`; `rqBulkWrite`: the chunk `chunk`'s
    chunk*: int
      ## `rqBulkWrite`: the chunk `results` is of (from 0); the last answer of the request
      ## has `final` set and `chunk` the number of chunks done
    final*: bool ## `rqBulkWrite`: the request is over (done, or dropped)
    inspectProblem*: int8 ## `rqInspect`: `CopyProblem` ordinal; 0 is a good copy
    shotPlan*: ShotMergePlan ## `rqJob` of `joPlanShots`
    shotMerge*: ShotMerge ## `rqJob` of `joMergeShots`
    jobFile*: JobFileResult ## `rqJob` of `joCommitFile`
    jobFiles*: seq[JobFileResult] ## `rqJob` of `joRemoveFiles`
    jobClear*: JobClearResult ## `rqJob` of `joClearCounts`
    countPage*: CountPage ## `rqJobCountRead`
    stationPage*: StationPage ## `rqStationAttr`
    foldPage*: FoldTilePage ## `rqFoldTiles`
    shotTable*: StoredShotTable ## `rqShots`
    shotEdited*: ShotEdited ## `rqJob` of `joEditShot`
    counts*: Counts ## `rqCounts`
    compacted*: Compacted ## `rqCompact`
    picks*: seq[PickMark] ## Marks returned by `rqPicksRead`.
    listsRead*: bool ## `rqListsRead`: the lists below were asked for
    stationMoves*: StationMoves ## `rqListsRead`
    traceRules*: TraceRules ## `rqListsRead`
    projectId*: string ## `rqListsRead`: the project the request named

    surveyFiles*: seq[HeldSurveyFile] ## Held survey provenance.
    surveyCounts*: HeldSurveyCounts ## `rqHeldSurveyFiles`: what those files hold.
    surveyPoints*: seq[HeldSurveyPoint] ## One page of held points.
    surveyReport*: SurveyCommitReport ## The outcome of publication.
    surveyFile*: int64 ## `rqBeginSurveyFile`: ID of the incoming file.
    surveyPart*: Option[SurveyPartPage] ## `rqSurveyPartPage`: the next held part, if any.

const
  NoStore* = StoreId(0)
  NotWhole* = "not written: another write of the same request could not be made"
    ## what each write of a `whole` request says when another of its writes was not made
  NoRequest* = RequestId(0)

proc `==`*(a, b: StoreId): bool {.borrow.}
proc `==`*(a, b: RequestId): bool {.borrow.}
proc `$`*(a: StoreId): string {.borrow.}
proc `$`*(a: RequestId): string {.borrow.}

func isBulk*(k: RequestKind): bool =
  ## Whether the thread runs a request of this kind only when no interactive one waits.
  k in {rqBulkWrite, rqPage, rqPlan, rqBeginSurveyFile, rqStageSurveyPart, rqSurveyPartPage,
    rqHeldSurveyFiles, rqSurveyPointPage, rqDropSurveyDraft}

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
    mode = dmReadWrite; stamp = OpenStamp()): Request =
  ## `stamp` is written into a project's database once it is open for writing.
  Request(store: store, kind: rqOpen, path: path, storeKind: kind, mode: mode, stamp: stamp)

func closeRequest*(store: StoreId; truncate = false): Request =
  ## Closes the database once the writes handed in before it are done; the answer comes
  ## when the connection is gone, so the caller may replace the file at once. In one
  ## batch the close is finished just before a later open, and at the end of the turn,
  ## not right after the close, so a withdrawal queued behind it still finds it held.
  ## A write accepted after the close was asked is made first; one refused with the
  ## closing words came after the connection went. Nothing is written to the project folder.
  ## `truncate` runs `wal_checkpoint(TRUNCATE)` as the connection goes: only Import, whose
  ## place of a closed database needs an empty `-wal`. Every other close leaves that to
  ## sqlite.
  Request(store: store, kind: rqClose, truncateWal: truncate)

func dropCloseRequest*(store: StoreId): Request =
  ## Gives up a close still held for `store`. The connection stays. `akUnavailable` when
  ## the database is already gone, or the close was already answered and will finish.
  Request(store: store, kind: rqClose, dropClose: true)

func lookupRequest*(store: StoreId; items: sink seq[LookupItem]): Request =
  ## Takes ownership of the lookup items.
  Request(store: store, kind: rqLookup, items: items)

func contentsRequest*(store: StoreId; ids: sink seq[ContentId]): Request =
  ## Takes ownership of the content IDs to read.
  Request(store: store, kind: rqContents, ids: ids)

func sightingsRequest*(store: StoreId; ids: sink seq[ContentId]): Request =
  ## Takes ownership of the content IDs whose sightings are requested.
  Request(store: store, kind: rqSightings, ids: ids)

func writeRequest*(store: StoreId; ops: sink seq[WriteOp]; whole = false): Request =
  ## The writes `ops`, one transaction with the others of the store thread's turn: a
  ## `StoreError` rolls them all back. With `whole`, so does an edits write that is not made
  ## (`Request.whole`).
  ## Takes ownership of `ops`.
  Request(store: store, kind: rqWrite, ops: ops, whole: whole)

func planShotsPayload*(input: sink ShotInput): JobPayload =
  ## `planShotMerge` of `input`: what a merge would do, nothing written.
  JobPayload(op: joPlanShots, shots: input)

func mergeShotsPayload*(input: sink ShotInput; answer: sink ShotAnswer;
    calls: sink ShotCallSet = ShotCallSet()): JobPayload =
  ## `mergeShotLog` of `input` with `answer`, which a plan of the same input gave
  ## (`answerShotPlan`), and the `calls` of the measured shots it moves.
  JobPayload(op: joMergeShots, shots: input, answer: answer, calls: calls)

func editShotPayload*(edit: sink ShotEdit; calls: sink ShotCallSet = ShotCallSet()):
    JobPayload =
  ## `editShotCell` of `edit`: one cell and its typed field, and the `calls` of the
  ## shot when its status change moves it, one transaction.
  JobPayload(op: joEditShot, edit: edit, calls: calls)

func clearShotsPayload*(): JobPayload =
  ## `clearShotTable`: every shot, its cells and results, and the column catalogue.
  JobPayload(op: joClearShots)

func replaceReceiversPayload*(rows: sink seq[JobReceiverRow]): JobPayload =
  ## `replaceReceivers` of `rows`. An empty `rows` deletes every station.
  JobPayload(op: joReplaceReceivers, receivers: rows)

func templateReceiversPayload*(totals: sink seq[TemplateReceivers];
    hasTemplate: bool): JobPayload =
  ## `setTemplateReceivers`. With `hasTemplate` false, every source total becomes
  ## NULL and `totals` is ignored.
  JobPayload(op: joTemplateReceivers, totals: totals, hasTemplate: hasTemplate)

func replaceSurveyPayload*(receivers: sink seq[JobReceiverRow];
    totals: sink seq[TemplateReceivers]; hasTemplate: bool;
    keepSources = false; preplot: sink Option[SurveyPreplot] = none(SurveyPreplot);
    hasReceiverTemplate = false; relations: sink RelationChange = RelationChange();
    surveyParts: sink SurveyPartCommit = SurveyPartCommit()): JobPayload =
  ## Replaces the supplied preplots, receiver stations and template totals in one transaction.
  ## With `hasTemplate` false, every source total becomes NULL and `totals` is ignored.
  ## With `hasReceiverTemplate`, a partial fill resets omitted receiver counts to zero.
  ## With no O counts and `keepSources`, a station that remains keeps its stored count.
  ## `relations` is the accepted relation change the stored counts' errors take.
  ## `surveyParts` replaces held packed kinds and publishes incoming files in that transaction.
  ## Takes ownership of the supplied rows, totals, preplot, relation change and part changes.
  JobPayload(op: joReplaceSurvey, receivers: receivers, totals: totals,
    hasTemplate: hasTemplate, hasReceiverTemplate: hasReceiverTemplate,
    keepSources: keepSources, preplot: preplot, relations: relations, surveyParts: surveyParts)

func beginSurveyFileRequest*(store: StoreId; file: sink SurveyFileDraft): Request =
  ## Creates the incoming file and its headers. The answer gives its `surveyFile` ID.
  Request(store: store, kind: rqBeginSurveyFile, surveyDraft: file)

func stageSurveyPartRequest*(store: StoreId; file: int64; n: Natural;
    part: sink SurveyPart): Request =
  ## Stages one part of an incoming file. Wait for its answer before publishing the file.
  Request(store: store, kind: rqStageSurveyPart, surveyFile: file, partNumber: n, surveyPart: part)

func surveyPartPageRequest*(store: StoreId; file: int64; after = -1'i64): Request =
  ## Reads the next held part of a file, starting after `after`. The answer is `surveyPart`.
  Request(store: store, kind: rqSurveyPartPage, surveyFile: file, afterPart: after)

func clearSurveyPayload*(): JobPayload =
  ## Empties the project survey and receiver results, and clears every shot template total.
  JobPayload(op: joClearSurvey)

func commitFilePayload*(file: sink JobFileCommit): JobPayload =
  ## `commitJobFile` of `file`: one file, one transaction.
  JobPayload(op: joCommitFile, fileCommit: file)

func removeFilesPayload*(group: sink JobFileRemove): JobPayload =
  ## `removeJobFiles` of `group`.
  JobPayload(op: joRemoveFiles, fileRemove: group)

func clearCountsPayload*(clear: JobCountClear): JobPayload =
  ## `clearJobCounts` of `clear`: one transaction, the kind change included.
  JobPayload(op: joClearCounts, countClear: clear)

func jobRequest*(store: StoreId; job: sink JobPayload): Request =
  ## The job-table write `job` for `store`, the project store's id captured at
  ## submit. Refused, not applied to another database, when that store is no longer
  ## open, is read-only, or is the user's own database. A stop commits a request
  ## already handed; one not yet handed is not sent. Not a bulk write.
  doAssert store != NoStore, "a job write names no store"
  Request(store: store, kind: rqJob, job: job)

func jobCountReadRequest*(store: StoreId; ask: CountAsk): Request =
  ## A page of the stored job counts of `store`, the project store's id captured when
  ## it was asked. Answered `akUnavailable`, and nothing read from another database,
  ## when that store is no longer open or is the user's own database. Not a bulk read.
  Request(store: store, kind: rqJobCountRead, countAsk: ask)

func foldTileRequest*(store: StoreId; ask: FoldTileAsk): Request =
  ## A page of stored fold bins of `store` (`readFoldTiles`). Answered
  ## `akUnavailable`, and nothing read from another database, when that store is no
  ## longer open or is the user's own database. Not a bulk read.
  Request(store: store, kind: rqFoldTiles, foldAsk: ask)

func stationAttrRequest*(store: StoreId; ask: AttrAsk): Request =
  ## A page of stored station figures of `store` (`readStationAttrs`). Answered
  ## `akUnavailable`, and nothing read from another database, when that store is no
  ## longer open or is the user's own database. Not a bulk read.
  Request(store: store, kind: rqStationAttr, attrAsk: ask)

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

func bulkWriteRequest*(store: StoreId; chunks: sink seq[seq[WriteOp]]): Request =
  ## Only guarded writes (`guarded`): any other is a `Defect`, the caller's mistake.
  ## Takes ownership of `chunks`.
  for chunk in chunks:
    for op in chunk:
      doAssert op.kind.guarded, "a bulk write holds only guarded writes (see `guarded`)"
  Request(store: store, kind: rqBulkWrite, chunks: chunks)

func notFinite(x: float64): bool {.inline.} =
  x != x or abs(x) == Inf

func whyJob(job: JobPayload): string =
  ## Why a job-table payload is not whole; "" when it is.
  case job.op
  of joPlanShots, joMergeShots:
    return shotInputProblem(job.shots)
  of joReplaceReceivers:
    for row in job.receivers:
      if notFinite(row.line) or notFinite(row.point):
        return "a receiver station is not finite"
  of joTemplateReceivers:
    if job.hasTemplate:
      for total in job.totals:
        if notFinite(total.line) or notFinite(total.point):
          return "a template station is not finite"
  of joReplaceSurvey, joCommitSurvey:
    for row in job.receivers:
      if notFinite(row.line) or notFinite(row.point):
        return "a receiver station is not finite"
    if job.hasTemplate:
      for total in job.totals:
        if notFinite(total.line) or notFinite(total.point):
          return "a template station is not finite"
  of joEditShot:
    return shotEditProblem(job.edit)
  of joClearShots, joClearSurvey, joClearCounts:
    discard
  of joCommitFile:
    return jobFileProblem(job.fileCommit)
  of joRemoveFiles:
    return jobRemoveProblem(job.fileRemove)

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
  of rqJob:
    if req.store == NoStore:
      return "a job write names no store"
    return whyJob(req.job)
  of rqJobCountRead:
    if req.store == NoStore:
      return "a job-count read names no store"
    if req.countAsk.component notin -1..3:
      return "a component group is -1 (all) or 0..3, not " & $req.countAsk.component
  of rqStationAttr:
    if req.store == NoStore:
      return "a station read names no store"
    if req.attrAsk.component notin -1..3:
      return "a component group is -1 (all) or 0..3, not " & $req.attrAsk.component
  of rqFoldTiles:
    if req.store == NoStore:
      return "a fold read names no store"
  of rqListsWrite:
    if req.store == NoStore:
      return "a lists write names no store"
  of rqOpen, rqClose, rqLookup, rqContents, rqSightings, rqFence, rqBackup, rqInspect,
      rqPage, rqPlan, rqShots, rqCounts, rqCompact, rqListsRead, rqPicksRead, rqPicksWrite,
      rqBeginSurveyFile, rqStageSurveyPart, rqSurveyPartPage, rqHeldSurveyFiles,
      rqSurveyPointPage, rqDropSurveyDraft:
    discard

func pageRequest*(store: StoreId; limit, offset: int): Request =
  Request(store: store, kind: rqPage, limit: limit, offset: offset)

func planRequest*(store: StoreId; seenBefore: int64; keep: seq[ContentId]): Request =
  Request(store: store, kind: rqPlan, seenBefore: seenBefore, ids: keep)

func countsRequest*(store: StoreId): Request =
  ## What `store` holds and the size of its file (`counts`).
  Request(store: store, kind: rqCounts)

func compactRequest*(store: StoreId; planned: sink seq[ContentId]; seenBefore: int64;
    spare: sink seq[ContentId]): Request =
  ## Removes what is left of the plan `planned` (made with `seenBefore`), sparing `spare`,
  ## then deletes them in one transaction (`compact`); the file is not rebuilt.
  ## Takes ownership of both ID lists.
  Request(store: store, kind: rqCompact, ids: planned, seenBefore: seenBefore, spare: spare)

func shotsRequest*(store: StoreId): Request =
  ## The whole shot table of `store`, one revision (`readShotTable`).
  Request(store: store, kind: rqShots)

func listsReadRequest*(store: StoreId; path = ""; projectId = ""): Request =
  ## The station moves and trace rules of the open project store, or of the file
  ## at `path` when that is set (the store may be `NoStore`). `projectId` is
  ## copied onto the answer so a late one can be dropped. Not a bulk read.
  Request(store: store, kind: rqListsRead, path: path, projectId: projectId)

func listsWriteRequest*(store: StoreId; moves: StationMoves; rules: TraceRules): Request =
  ## Replaces both lists of `store`, the project store's id captured at submit,
  ## one transaction. Refused, not applied to another database, when that store
  ## is no longer open, is read-only, or is the user's own database.
  doAssert store != NoStore, "a lists write names no store"
  Request(store: store, kind: rqListsWrite, stationMoves: moves, traceRules: rules)

func picksReadRequest*(store: StoreId; id: ContentId): Request {.inline.} =
  ## All marks on content `id` in this project. A store that could not be opened
  ## answers `akUnavailable`; a stored row that is not a valid mark is left out and logged.
  Request(store: store, kind: rqPicksRead, pickContent: id)

func picksWriteRequest*(store: StoreId; id: ContentId;
    marks: sink seq[PickMark]; removeUser: sink seq[int64] = @[];
    sources: sink seq[LookupItem] = @[]): Request {.inline.} =
  ## Keeps `marks` and removes user rows together after verifying `sources`. A closed store,
  ## the user's database, a read-only store and one that could not be opened refuse the write
  ## (`akUnavailable`; the last two with the same words).
  Request(store: store, kind: rqPicksWrite, pickContent: id, picks: marks,
    removeUserPicks: removeUser, pickSources: sources)
