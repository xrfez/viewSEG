## The add job built when Add is pressed. It reads the store's generation, shot
## revision and grid once, lists the selected files (kind, content id, owner
## keys), then per file counts, asks the store, and drops that file's rows.
## Only files it asks are numbered. Shots come from the table the store holds,
## not from a loaded log. It does not touch the program state.

import std/[options, os, tables, times]
import processSEG/stack/binning
import ../filejobs
import ../jobs
import ../shotlog
import ../records/[jobcountrows, jobcountswitches, jobcountwrite, jobqueries, queries,
  storeprotocol, storethread]
import jobcountcommit, jobcountplan

type
  Listed = object
    path: string
    readable: bool
    kind: JobGatherKind
    content: ContentId
    owners: seq[(int64, float64, float64)]

  AddEnv* = object of RootObj
    ## What an add's callbacks read. The job holds its address; the UI thread keeps the ref.

  FeedCursor = ref object
    files: seq[Listed]
    at, ordinal, asked: int
    token, generation, shotRevision: int64
    spec: JobGridSpec
    switches: JobSwitches
    holders: Table[(int64, float64, float64), seq[ContentId]]
    env: ptr AddEnv
    counting: CountOne

  CountOne* = proc (env: ptr AddEnv; ctx: JobContext; path: string): tuple[rows: JobFileRows;
    read, told: bool] {.nimcall, gcsafe.}
    ## Counts `path` into rows the caller drops. `read` false: the file gave no rows.
    ## `told`: its kind is known (`rows.shotGathers`), even when it counted nothing.

  ContentOne* = proc (env: ptr AddEnv; ctx: JobContext; path: string): ContentId {.nimcall, gcsafe.}
    ## The content `path` already is, or a new one. `ContentId(0)` when it cannot.

  HeldOne* = proc (env: ptr AddEnv): tuple[read: bool; generation, shotRevision: int64;
    grid: Option[Binning]] {.nimcall, gcsafe.}
    ## The job tables, read once. `read` false: they could not be read.

  ArmShots* = proc (env: ptr AddEnv; shots: ShotView; hasStatus: bool) {.nimcall, gcsafe.}
    ## Installs the shot table on the add's own inputs. Not the preview's.

  PrepareGrid* = proc (env: ptr AddEnv; stored: Option[Binning]): tuple[spec: JobGridSpec;
    store: bool] {.nimcall, gcsafe.}
    ## The grid to bin on. `store` is true only when no grid is stored yet.

  AddBits* = object
    ## The selection copied at the press, and the store to ask.
    paths*: seq[string]
    folder*: string
    subfolders*: bool
    access*: RecordsAccess

var addCtx {.threadvar.}: JobContext

func nanOf(v: Option[float64]): float64 {.inline.} =
  if v.isSome: v.get else: NaN

func shotOf(row: ShotRow): Shot =
  ## `row` as a log row, with `valid` as the status the count reads (`void` / `good`).
  Shot(sequence: row.sequence, fileNumber: row.fileNumber,
    status: (if row.valid == 0: "void" else: "good"),
    sailLine: nanOf(row.sailLine), sourceLine: nanOf(row.sourceLine),
    shotPoint: nanOf(row.shotPoint), pointIndex: row.pointIndex,
    timeUtcUs: row.timeUtcUs, sourceDepth: nanOf(row.sourceDepth),
    waterDepth: nanOf(row.waterDepth), x: nanOf(row.x), y: nanOf(row.y), z: nanOf(row.z),
    sourceType: row.sourceType, sourceId: row.sourceId, uphole: nanOf(row.uphole),
    texts: row.cells)

proc readShots(access: RecordsAccess): tuple[view: ShotView; revision: int64; why: string] =
  ## The shot table, one ask. `why` when the store did not answer.
  if access.isNone:
    return (ShotView(), 0, "the records database is not open")
  let a = access.link.ask(shotsRequest(access.store), jobAskMs)
  if a.kind != akOk:
    return (ShotView(), 0, "the job tables could not be read")
  result.revision = a.shotTable.revision
  result.view.rows = newSeq[Shot](a.shotTable.rows.len)
  for i, row in a.shotTable.rows:
    result.view.rows[i] = shotOf(row)

proc listPaths(bits: AddBits): tuple[paths: seq[string]; why: string] =
  if bits.folder.len == 0 and bits.paths.len == 0:
    return (@[], NoFileStaged)
  var capped = false
  try:
    let roots = if bits.folder.len > 0: @[bits.folder] else: bits.paths
    result.paths = listedNames(roots, bits.folder.len > 0 and bits.subfolders, capped,
      proc (found: int): bool {.gcsafe, raises: [].} =
      discard addCtx.progress(int64(found), 0)
      not addCtx.cancelled)
  except OSError:
    result.why = "The folder could not be listed."

proc addStopped(): bool {.gcsafe.} = addCtx.cancelled

proc addSent() {.gcsafe.} = addCtx.setPhase(FileSentPhase)

proc nextStep(cursor: FeedCursor): tuple[step: AddStep; done: bool] {.gcsafe.} =
  if cursor.at >= cursor.files.len: return (AddStep(), true)
  let item = cursor.files[cursor.at]
  inc cursor.at
  if not item.readable:
    return (AddStep(path: item.path, readable: false), false)
  var got = if cursor.counting.isNil: (rows: JobFileRows(), read: false, told: false)
            else: cursor.counting(cursor.env, addCtx, item.path)
  if not got.read or (got.rows.owners.len == 0 and got.rows.rows.traces == 0):
    got.rows = JobFileRows()
    return (AddStep(path: item.path, readable: false), false)
  let commit = commitOf(got.rows, item.content, cursor.token, cursor.ordinal,
    cursor.asked, cursor.generation, cursor.shotRevision, 0, cursor.spec,
    cursor.switches, cursor.holders)
  got.rows = JobFileRows()
  inc cursor.ordinal
  (AddStep(path: item.path, readable: true, commit: commit), false)

proc feedOf(cursor: FeedCursor): AddFeed =
  result = proc (): tuple[step: AddStep; done: bool] {.gcsafe.} = nextStep(cursor)

proc runAddJob(bits: AddBits; env: ptr AddEnv; sink: ptr CountSinkObj; counting: CountOne;
    content: ContentOne; reading: HeldOne; arming: ArmShots; preparing: PrepareGrid;
    ctx: JobContext) {.gcsafe.} =
  ## Counts and asks `bits`. Fills `sink` before it returns. The generation, shot
  ## revision and grid are read before `CommitPhase`. `env` and `sink` are the caller's.
  var run = JobCountRun()
  addCtx = ctx
  try:
    let held = if reading.isNil:
        (read: false, generation: 0'i64, shotRevision: 0'i64, grid: none(Binning))
      else: reading(env)
    if not held.read:
      sink.run = JobCountRun(why: "the job tables could not be read")
      return
    let table = readShots(bits.access)
    if table.why.len > 0:
      sink.run = JobCountRun(why: table.why)
      return
    if not arming.isNil: arming(env, table.view, true)
    let grid = if preparing.isNil: (spec: JobGridSpec(), store: false)
               else: preparing(env, held.grid)
    ctx.setPhase(CommitPhase)
    if ctx.cancelled:
      sink.run = JobCountRun(why: "cancelled before the ask")
      return
    let listed = listPaths(bits)
    if ctx.cancelled:
      sink.run = JobCountRun(why: "cancelled before the ask")
      return
    if listed.why.len > 0:
      sink.run = JobCountRun(why: listed.why)
      return
    var files: seq[Listed] = @[]
    var kindSet = false
    var kind: JobGatherKind
    var mixed = false
    for path in listed.paths:
      ctx.checkCancelled()
      var got = if counting.isNil: (rows: JobFileRows(), read: false, told: false)
                else: counting(env, ctx, path)
      var item = Listed(path: path)
      if got.read and got.told:
        let fileKind = got.rows.kindOf
        if not kindSet:
          kind = fileKind
          kindSet = true
        elif fileKind != kind:
          mixed = true
        if got.rows.owners.len > 0 or got.rows.rows.traces > 0:
          let id = if content.isNil: ContentId(0) else: content(env, ctx, path)
          if int64(id) != 0:
            item.readable = true
            item.kind = fileKind
            item.content = id
            for o in got.rows.owners:
              item.owners.add got.rows.ownerKey(o)
      got.rows = JobFileRows()
      files.add item
      if mixed: break
    if mixed:
      sink.run = JobCountRun(why: MixedFiles)
      return
    var asked = 0
    for f in files:
      if f.readable: inc asked
    var holders = initTable[(int64, float64, float64), seq[ContentId]]()
    for f in files:
      if f.readable:
        for key in f.owners:
          holders.mgetOrPut(key, @[]).add f.content
    let token = max(1'i64, nsOf(getTime()))
    let switches = defaultSwitches(if kindSet and kind == jgkReceiver: jgkReceiver else: jgkShot)
    let kindName = if kindSet and kind == jgkReceiver: "receiver" else: "shot"
    let spec = if grid.store: grid.spec else: JobGridSpec()
    let cursor = FeedCursor(files: files, asked: asked, token: token,
      generation: held.generation, shotRevision: held.shotRevision, spec: spec,
      switches: switches, holders: holders, env: env, counting: counting)
    let feed = feedOf(cursor)
    run = runAdd(kindName, held.generation, held.shotRevision, false, feed,
      fileAsk(bits.access), addStopped, addSent)
    if grid.spec.on and run.applied:
      sink.usedSpec = grid.spec
  except JobCancelledError:
    if not run.applied and run.why.len == 0:
      run.why = "cancelled before the ask"
  except CatchableError as e:
    if not run.applied and run.why.len == 0:
      run.why = if e.msg.len > 0: e.msg else: $e.name
  sink.run = run

proc addJob*(bits: AddBits; env: ptr AddEnv; countOne: CountOne; contentOne: ContentOne;
    heldOne: HeldOne; arm: ArmShots; prepare: PrepareGrid; sink: ptr CountSinkObj): JobWork =
  ## The job that adds `bits`. `sink` is filled before the job ends. The generation,
  ## shot revision and grid are read before `CommitPhase`, so a cancel held there
  ## sends nothing, and a clear that lands while it is held is still refused.
  ## The work holds addresses, not refs: the caller keeps `env` and `sink` alive
  ## until the job is back, and the callbacks are nimcall, so the worker does not
  ## release an object the UI thread listed.
  let kept = bits
  let at = env
  let box = sink
  let counting = countOne
  let content = contentOne
  let reading = heldOne
  let arming = arm
  let preparing = prepare
  result = proc (ctx: JobContext) {.gcsafe.} =
    runAddJob(kept, at, box, counting, content, reading, arming, preparing, ctx)
