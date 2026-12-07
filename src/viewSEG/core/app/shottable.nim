## The project's shot table as the program reads it: one immutable view of the whole
## committed table per revision, loaded on a worker from the project's database
## (`readShotTable`), with its follow index and map layer built there too. Every
## reader shares the view in force; a newer revision replaces it whole, and a load
## that ends after a newer one has been published is dropped. Session only: the table
## itself lives in the database.

import std/[math, options]
import ../[inbox, jobs, log, shotfollow, shotlog, shotmap, survey]
import ../records/[jobqueries, storeprotocol, storethread]

type
  ShotTableView* = object
    ## The shot table at one revision. `view.rows[i]` is the shot with stable id
    ## `ids[i]`, ascending by time; its `texts` hold one cell per catalogued column
    ## (`columns`, `columnIds`), "" where the shot has none. A typed field no file
    ## supplied is NaN, none or "".
    revision*: int64
    ids*: seq[int64]
    columns*: seq[ShotColumn]
    columnIds*: seq[int64]
    view*: ShotView
    index*: ref ShotIndex ## `buildShotIndex` of `view`, for follow
    layer*: ref SurveyLayer ## the shots with a position; nil when none has one

  ShotTableSink* = ref object
    ## Filled by the load job; read once it has ended.
    table*: ref ShotTableView
    why*: string ## the store's words when it could not be read

  ShotTable* = object
    ## The shot table view in force and the load that will replace it.
    current: ref ShotTableView ## nil until a load has ended
    job: JobId = NoJob
    sink: ShotTableSink
    again: bool                ## the table changed while a load ran: load once more after it

func nanOf(v: Option[float64]): float64 {.inline.} =
  if v.isSome: v.get else: NaN

func toShot(row: sink ShotRow): Shot =
  Shot(sequence: row.sequence, fileNumber: row.fileNumber, status: row.statusText,
    sailLine: nanOf(row.sailLine), sourceLine: nanOf(row.sourceLine),
    shotPoint: nanOf(row.shotPoint), pointIndex: row.pointIndex,
    timeUtcUs: row.timeUtcUs, sourceDepth: nanOf(row.sourceDepth),
    waterDepth: nanOf(row.waterDepth), x: nanOf(row.x), y: nanOf(row.y), z: nanOf(row.z),
    sourceType: row.sourceType, sourceId: row.sourceId, uphole: nanOf(row.uphole),
    texts: row.cells)

proc toShotTableView*(table: sink StoredShotTable): ShotTableView =
  ## The view of one read of the table, with its follow index and map layer.
  ## Worker-only: it walks every shot.
  result = ShotTableView(revision: table.revision, ids: move table.ids,
    columns: move table.columns, columnIds: move table.columnIds)
  result.view.rows = newSeq[Shot](table.rows.len)
  for i in 0 ..< table.rows.len:
    result.view.rows[i] = toShot(move table.rows[i])
  new result.index
  result.index[] = buildShotIndex(result.view)
  result.layer = tableLayer(result.view)

func view*(t: ShotTable): ref ShotTableView {.inline.} =
  ## The view in force; nil before the first load has ended. Never changed in
  ## place: a new revision is a new view.
  t.current

func revision*(t: ShotTable): int64 {.inline.} =
  ## The revision of the view in force; -1 when there is none.
  if t.current == nil: -1 else: t.current.revision

func loading*(t: ShotTable): bool {.inline.} =
  ## Whether a load is queued or running.
  t.job != NoJob

proc loadShotTableSpec*(): JobSpec =
  ## A read of the whole shot table; it holds no file.
  JobSpec(title: "Read the shot table", lane: jlBackground, auto: true)

proc loadShotTableWork*(access: RecordsAccess; sink: ShotTableSink): JobWork =
  ## Asks `access.store` for its shot table and makes the view of it. Sends nothing
  ## when cancelled before the ask. A refusal leaves `sink.table` nil and the
  ## store's words in `sink.why`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    var answer = access.link.ask(shotsRequest(access.store), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk:
      sink.why = if answer.why.len > 0: answer.why else: $answer.kind
      return
    var table: ref ShotTableView
    new table
    table[] = toShotTableView(move answer.shotTable)
    sink.table = table

proc loadShotTable*(t: var ShotTable; jobs: Jobs; access: RecordsAccess) =
  ## Reads the committed table again. While a load runs, one more is made after it
  ## ends, so the last change is always read.
  if access.isNone: return
  if t.job != NoJob:
    t.again = true
    return
  t.sink = ShotTableSink()
  t.job = jobs.submit(loadShotTableSpec(), loadShotTableWork(access, t.sink))

proc forgetShotTable*(t: var ShotTable; jobs: Jobs) =
  ## Drops the view and any load: the project or its database is no longer the
  ## one the view was read from.
  if t.job != NoJob: discard jobs.cancel(t.job)
  t = ShotTable()

proc tookShotTable*(t: var ShotTable; job: JobInfo; jobs: Jobs; access: RecordsAccess;
    log: var MessageLog): bool =
  ## Whether `job` was the table's load. A new view replaces the one in force when
  ## its revision is not older (`revision` then tells it changed); a refusal is
  ## logged.
  if t.job == NoJob or job.id != t.job: return false
  result = true
  let sink = t.sink
  t.job = NoJob
  t.sink = nil
  if sink != nil and sink.table != nil:
    if t.current == nil or sink.table.revision >= t.current.revision:
      t.current = sink.table
  elif sink != nil and sink.why.len > 0:
    log.add(sevWarning, "shot log", "The shot table could not be read: " & sink.why & ".")
  if t.again:
    t.again = false
    t.loadShotTable(jobs, access)
