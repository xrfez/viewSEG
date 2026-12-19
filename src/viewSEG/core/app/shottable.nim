## The project's shot table as the program reads it: one immutable view of the whole
## committed table per revision, loaded on a worker from the project's database
## (`readShotTable`), with its follow index and map layer built there too. Every
## reader shares the view in force; a newer revision replaces it whole, and a load
## that ends after a newer one has been published is dropped. Session only: the table
## itself lives in the database.
##
## A project whose database is not open keeps
## no table: an import then fills a table for this run only
## (`holdSessionTable`), made in memory from the staged file on a worker: the same view
## the grid, the map and the SPS export read. The worker reaches that file and the sink it
## fills through their addresses; the caller keeps both alive, and the file unchanged,
## until the work is back. Nothing is written; a load from a database
## does not replace it, and it goes with the view when the project or its database
## changes. It is not edited (`SessionNotEdited`).
##
## A cell edit goes through the store: the cell and the typed field it carries are
## written together (`editShotCell`), then the table is read again. Undo and redo
## write the same way, and name the cell by the shot's stable id and its column. A
## step enters the history only once the store has written it; a new edit clears
## redo; the history holds the last `ShotEditCap` steps. A shot's time is its key and
## cannot be edited (`TimeNotEditable`).
##
## The rows the last import left out because their file holds their time twice (the
## first row is kept) are kept beside the view (`leftOut`), for the grid's problems,
## until the next import, a clear, or the project changes; so are the problems its reader
## found, by the time of their row, shown on the table's row of that time (`problems`).

import std/[algorithm, math, options, strutils, tables, times]
import ../[jobrows, jobs, log, shotfollow, shotlayout, shotlog, shotlogjobs, shotmap,
  shotsort, survey]
import ../records/[jobqueries, storeprotocol, storethread]
import shotcalls

type
  ShotTableView* = object
    ## The shot table at one revision. `view.rows[i]` is the shot with stable id
    ## `ids[i]`, ascending by time; its `texts` hold one cell per catalogued column
    ## (`columns`, `columnIds`), "" where the shot has none. A typed field no file
    ## supplied is NaN, none or "".
    hasPoint: bool
    revision*: int64
    ids*: seq[int64]
    columns*: seq[ShotColumn]
    columnIds*: seq[int64]
    sorts*: seq[seq[CellSort]]
      ## per row, parallel to `columns`: the key stored with that cell. Unknown when
      ## the cell has none (the sort reads the shown text with the map in force).
    view*: ShotView
    index*: ref ShotIndex ## `buildShotIndex` of `view`, for follow
    layer*: ref SurveyLayer ## the shots with a position; nil when none has one

  ShotTableSinkObj* {.acyclic.} = object of RootObj
    ## Filled by the load job; read once it has ended. A table for this run only is
    ## filled through its address: its submitter keeps the sink alive until that job's
    ## work is back (`holdSessionTable`).
    ## It can hold no cycle (every `ref` it reaches is of a type that holds none), so it
    ## is `{.acyclic.}`: ORC never lists it as a possible cycle root nor walks into it,
    ## and a collection on the UI thread reads nothing the job writes.
    table*: ref ShotTableView
    why*: string ## the store's words when it could not be read
    left*: seq[ShotDuplicate] ## a table for this run only: the rows its file repeated
  ShotTableSink* = ref ShotTableSinkObj

  ShotStep* = object
    ## One cell edit that can be taken back: the shot by its stable id, the column by
    ## its catalogue entry and id, and the cell's text before and after.
    shot*: int64
    column*: ShotColumn
    columnId*: int64
    before*, after*: string
    beforeSort*, afterSort*: CellSort
      ## how `before` and `after` sorted when the step was asked, so undo and redo
      ## write that key back and do not read the text with a later map

  ShotEditSinkObj* {.acyclic.} = object of RootObj
    ## Filled by an edit job; read once it has ended. The submitter keeps it alive
    ## until that job's work is back (`holdRef`).
    edited*: ShotEdited
    asked*: bool ## the store answered
    why*: string ## the store's words when it refused
  ShotEditSink* = ref ShotEditSinkObj

  StepKind = enum
    skEdit, skUndo, skRedo

  ShotTable* = object
    ## The shot table view in force, the load that will replace it, the cell edit
    ## being written and the history of edits.
    current: ref ShotTableView ## nil until a load has ended
    job: JobId = NoJob
    sink: ShotTableSink
    again: bool ## the table changed while a load ran: load once more after it
    editJob: JobId = NoJob
    editSink: ShotEditSink
    editCalls: ShotCallSource ## the edit job's calls source, held until its work is back
    asking: ShotStep ## the step being written
    editKind: StepKind
    editEra: int ## `era` when the edit was asked
    era: int ## moves when the history is cleared: a step asked before is not kept
    undo, redo: seq[ShotStep]
    after: seq[JobId] ## merges and clears: when one ends, the table is read again
    runLayout: ShotLayout ## the grid's layout for this run only, while `runOnly`
    runOnly: bool ## an agent below keep laid the grid out: not what the project keeps
    session: bool ## the view is an import's for this run only: no database holds it
    read: seq[string] ## the shot-log files imports read for this table, each once
    left: seq[ShotDuplicate] ## the rows the last import left out for a repeated time
    found: seq[TimedProblem] ## the last import's reader's problems, by time
    foundCount: int ## the reader's problems in all
    problems: ProblemList ## `found` on the rows of the view in force
    imports: int ## moves with each import taken and each clear (`noteFound`)

const
  ShotEditCap* = 1000 ## steps of the edit history
  ShotTableLogId* = 1_000_000_003
    ## The id follow, the map layer and a row choice use for the shot table. It is not a
    ## loaded log's id (those start at 0). It is not negative: a map click treats a
    ## negative shot-log id as not a shot.
  ShotTablePath* = "shot table"
    ## The path of the shot table's map layer, and its name in the window book: the table
    ## is the project's, so the layer's size and tick are kept with the project.
  TimeNotEditable* = "A shot's time is its key and cannot be edited in the grid: " &
    "correct it in the log file and import the file again."
  EditBusy* = "The last cell edit is still being written."
  NoShot* = "The cell was not changed: the shot is no longer in the shot table."
  KeptChanging* = "the shot table kept changing while the shot's counts were being moved"
  CellBreak* = "The cell was not changed: it cannot hold a line break or a tab."
  NoTableColumn* = "The cell was not changed: that column is not in the shot table."
  ShotLogLineBreak* = "The cell was not changed: it cannot hold a line break."
  ShotTimeIsKey* = "a shot's time cannot be edited: it is the shot's key. Correct it in " &
    "the log file and import the file again"
    ## why an edit of a GPSTB or Time (UTC) cell is ignored (a re-map drops the undo
    ## history, so no undo or redo reaches one)
  NoShotTable* = "there is no shot table: open a project"
    ## why the table's grid layout is not set with no project open
  EmptyShotTable* = ## why an SPS export is refused when the table has no shot
    "the shot table holds no shots: import a shot log first"
  NoSpsRows* = ## why an SPS export is refused when no shot of the table has a shot point: the
                 ## Export tip and the agent's command and sps.run row all say it
    "No shot of the shot table has a shot point, so there is nothing to write as SPS."
  SpsRunning* = ## why an SPS export is refused while one is under way: the Export tip
                  ## and the agent's sps.run row both say it
    "An SPS export is already running."
  SessionNotEdited* = "The cell was not changed: this shot table is for this run only " &
    "(the project cannot keep it), and it is not edited."
    ## why a cell edit, undo or redo of a table held for this run only is refused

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
  result.sorts = newSeq[seq[CellSort]](table.rows.len)
  for i in 0 ..< table.rows.len:
    result.sorts[i] = move table.rows[i].sorts
    result.view.rows[i] = toShot(move table.rows[i])
    result.hasPoint = result.hasPoint or not result.view.rows[i].shotPoint.isNaN
  new result.index
  result.index[] = buildShotIndex(result.view)
  result.layer = tableLayer(result.view)

func hasShotPoint*(table: ShotTableView): bool {.inline.} =
  ## Whether any row has a shot point, as determined when the view was built.
  table.hasPoint

func session*(t: ShotTable): bool {.inline.} =
  ## Whether the view in force is an import's for this run only, which no database holds.
  t.session

proc noteRead*(t: var ShotTable; path: string) =
  ## Remembers that an import read the shot-log file `path` for this table.
  if path.len > 0 and path notin t.read: t.read.add path

func readFiles*(t: ShotTable): lent seq[string] {.inline.} =
  ## The shot-log files imports read for this table (`noteRead`), until it is forgotten:
  ## an export never writes over one of them.
  t.read

proc noteLeftOut*(t: var ShotTable; rows: seq[ShotDuplicate]) =
  ## Keeps `rows`, those the last import left out for a time its file held twice, in
  ## place of the ones before (an import that repeats no time clears them).
  t.left = rows

proc placeProblems(t: var ShotTable) =
  ## `found` on the rows of the view in force: a problem of a row whose time the table
  ## holds is on that row; one of a row it does not hold, or of no row, is on none (-1).
  t.problems = ProblemList(count: t.foundCount)
  for f in t.found:
    var p = f.problem
    p.row = if f.time.isSome and t.current != nil: t.current.view.rowOfTime(f.time.get)
            else: -1
    t.problems.items.add p

proc noteFound*(t: var ShotTable; found: seq[TimedProblem]; count: int) =
  ## Keeps the problems the last import's reader found (`count` in all), in place of the
  ## ones before.
  t.found = found
  t.foundCount = count
  inc t.imports
  t.placeProblems()

func importCount*(t: ShotTable): int {.inline.} =
  ## Moves with each import the table takes and each clear: a grid can tell a new log
  ## from an edit, which moves the revision only.
  t.imports

func problems*(t: ShotTable): lent ProblemList {.inline.} =
  ## The last import's problems on the rows of the view in force (`noteFound`).
  t.problems

func leftOut*(t: ShotTable): lent seq[ShotDuplicate] {.inline.} =
  ## The rows the last import left out for a time its file held twice (`noteLeftOut`).
  t.left

proc utcWords(us: int64): string =
  ## `us` (UTC microseconds since 1970) as a date and time to the microsecond.
  let secs = floorDiv(us, 1_000_000)
  let micros = us - secs * 1_000_000
  fromUnix(secs).utc.format("yyyy-MM-dd HH:mm:ss") & "." & align($micros, 6, '0') & " UTC"

proc leftOutWords*(rows: openArray[ShotDuplicate]): string =
  ## The sentence an import's message gives for `rows` left out for a repeated time,
  ## naming the first; "" for none.
  if rows.len == 0: return ""
  let d = rows[0]
  result = "Time " & utcWords(d.timeUtcUs) & " is in the file more than once: row " &
    $d.firstRow & " was kept and row " & $d.row & " left out"
  if rows.len > 1: result.add " (" & $rows.len & " rows left out in all)"
  result.add "."

proc leftOutText*(d: ShotDuplicate): string =
  ## One left-out row as the grid's problems list shows it.
  "row " & $d.row & " of the file: time " & utcWords(d.timeUtcUs) & " as row " &
    $d.firstRow & ", not in the shot table"

func view*(t: ShotTable): ref ShotTableView {.inline.} =
  ## The view in force; nil before the first load has ended. Never changed in
  ## place: a new revision is a new view.
  t.current

func listed*(t: ShotTable): bool {.inline.} =
  ## Whether the table has shots: a view is in force and it holds a row. The
  ## grid, the map, slicing, follow and the reports all read this.
  let table = t.view
  table != nil and table.view.rows.len > 0

func revision*(t: ShotTable): int64 {.inline.} =
  ## The revision of the view in force; -1 when there is none.
  if t.current == nil: -1 else: t.current.revision

func pendingUndo*(t: ShotTable): tuple[ok: bool; shot: int64; column: ShotColumn; text: string] =
  ## The step an undo would write back, or not `ok` when there is none.
  if t.undo.len == 0: return
  let s = t.undo[^1]
  (true, s.shot, s.column, s.before)

func pendingRedo*(t: ShotTable): tuple[ok: bool; shot: int64; column: ShotColumn; text: string] =
  ## The step a redo would write again, or not `ok` when there is none.
  if t.redo.len == 0: return
  let s = t.redo[^1]
  (true, s.shot, s.column, s.after)

func loading*(t: ShotTable): bool {.inline.} =
  ## Whether a load is queued or running.
  t.job != NoJob

func undoCount*(t: ShotTable): int {.inline.} =
  ## Steps undo can take back.
  t.undo.len

func redoCount*(t: ShotTable): int {.inline.} =
  ## Steps redo can write again.
  t.redo.len

func gridLayout*(t: ShotTable; kept: ShotLayout): ShotLayout =
  ## How the table's grid is laid out: `kept` (what the project keeps), or the layout
  ## an agent below keep set for this run.
  if t.runOnly: t.runLayout else: kept

proc dropRunLayout*(t: var ShotTable) =
  ## The grid's layout goes back to what the project keeps.
  t.runOnly = false
  t.runLayout = ShotLayout()

proc layOut*(t: var ShotTable; kept: var ShotLayout; layout: ShotLayout; keep: bool): bool =
  ## Lays the table's grid out as `layout`: kept (written into `kept`, and a layout for
  ## this run only is dropped) when `keep`, else for this run only, `kept` unchanged.
  ## True when `kept` changed.
  if keep:
    result = kept != layout
    kept = layout
    t.dropRunLayout()
  else:
    t.runLayout = layout
    t.runOnly = true

func editing*(t: ShotTable): bool {.inline.} =
  ## Whether a cell edit, undo or redo is being written.
  t.editJob != NoJob

proc clearShotHistory*(t: var ShotTable) =
  ## Forgets undo and redo: after an accepted import, Clear shot log, a database
  ## replacement or a project change, the steps no longer name the table's cells.
  t.undo.setLen 0
  t.redo.setLen 0
  inc t.era

proc loadShotTableSpec*(): JobSpec =
  ## A read of the whole shot table; it holds no file.
  JobSpec(title: "Read the shot table", lane: jlBackground, auto: true)

proc loadShotTableWork*(access: RecordsAccess; sink: ptr ShotTableSinkObj): JobWork
    {.jobMaker.} =
  ## Asks `access.store` for its shot table and makes the view of it, into `sink`
  ## (not nil). The caller keeps `sink` alive until the work is back (`holdRef`).
  ## Sends nothing when cancelled before the ask. A refusal leaves `sink.table` nil
  ## and the store's words in `sink.why`.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    var answer = access.link.ask(shotsRequest(access.store), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk:
      into.why = if answer.why.len > 0: answer.why else: $answer.kind
      return
    var table: ref ShotTableView
    new table
    table[] = toShotTableView(move answer.shotTable)
    into.table = table

proc loadShotTable*(t: var ShotTable; jobs: Jobs; access: RecordsAccess): JobHeld =
  ## Reads the committed table again. While a load runs, one more is made after it
  ## ends, so the last change is always read. A table held for this run only is not
  ## replaced by a read. Returns the job just asked, for the caller to pin
  ## (`holdRef`); `NoJob` when nothing was asked.
  if access.isNone or t.session: return
  if t.job != NoJob:
    t.again = true
    return
  t.sink = ShotTableSink()
  t.job = jobs.submit(loadShotTableSpec(), loadShotTableWork(access, addr t.sink[]))
  JobHeld(job: t.job, pin: t.sink)

proc sessionTable(input: ShotInput; revision: int64; left: var seq[ShotDuplicate]):
    StoredShotTable =
  ## `input` as a table no database holds: the first row of each readable time (as a
  ## merge keeps), ascending by time; shots and columns are numbered from 1. The rows
  ## left out for a repeated time are added to `left`.
  result = StoredShotTable(revision: revision, columns: input.columns,
    columnIds: newSeq[int64](input.columns.len))
  for k in 0 ..< input.columns.len: result.columnIds[k] = int64(k + 1)
  var first = initTable[int64, int]()
  var kept: seq[int] = @[]
  for i, row in input.rows:
    if row.timeUtcUs.isSome:
      let t = row.timeUtcUs.get
      let at = first.getOrDefault(t, -1)
      if at >= 0:
        left.add ShotDuplicate(timeUtcUs: t, firstRow: input.rows[at].inputRow,
          row: row.inputRow)
      else:
        first[t] = i
        kept.add i
  kept.sort(proc (a, b: int): int = cmp(input.rows[a].timeUtcUs.get,
    input.rows[b].timeUtcUs.get))
  result.rows = newSeqOfCap[ShotRow](kept.len)
  for i in kept:
    result.rows.add input.rows[i]
    result.ids.add int64(result.ids.len + 1)

proc sessionTableWork(input: ptr ShotInput; revision: int64;
    sink: ptr ShotTableSinkObj): JobWork {.jobMaker.} =
  ## Makes the view of `input` as a table for this run only, into `sink`. Both are
  ## addresses: the caller keeps them alive, and `input` unchanged, until the work
  ## is back. Sends nothing when cancelled before it starts.
  let rows = input
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled: return
    var table: ref ShotTableView
    new table
    table[] = toShotTableView(sessionTable(rows[], revision, into.left))
    into.table = table

proc holdSessionTable*(t: var ShotTable; jobs: Jobs; input: ref ShotInput;
    sink: ShotTableSink): JobId =
  ## Fills the table for this run only from an import no database takes (`input`, the
  ## staged file, not nil) into `sink` (a new one, not nil): its view replaces the one in
  ## force when the job ends, and the edit history goes. Nothing is written. The caller
  ## keeps `input` and `sink` alive, and `input` unchanged, until the returned job's work
  ## is back (`holdRef`): the work reaches both through their addresses and holds no
  ## `ref` of either.
  if t.job != NoJob: discard jobs.cancel(t.job)
  t.again = false
  t.session = true
  t.clearShotHistory()
  let revision = (if t.current == nil: 0'i64 else: t.current.revision) + 1
  t.sink = sink
  t.job = jobs.submit(JobSpec(title: "Show the shot log for this run", lane: jlBackground,
    auto: true), sessionTableWork(addr input[], revision, addr t.sink[]))
  t.job

proc reloadAfter*(t: var ShotTable; job: JobId) =
  ## Reads the table again when `job`, a merge or a clear of it, ends; the edit
  ## history is cleared then too (an accepted import or Clear shot log).
  if job != NoJob: t.after.add job

proc forgetShotTable*(t: var ShotTable; jobs: Jobs) =
  ## Drops the view, any load or edit, and the edit history: the project or its
  ## database is no longer the one the view was read from.
  if t.job != NoJob: discard jobs.cancel(t.job)
  if t.editJob != NoJob: discard jobs.cancel(t.editJob)
  t = ShotTable()

proc tookShotTable*(t: var ShotTable; job: JobInfo; jobs: Jobs; access: RecordsAccess;
    log: var MessageLog; pins: var seq[JobHeld]): bool =
  ## Whether `job` was the table's load, or a merge or clear given to `reloadAfter`.
  ## A new view replaces the one in force when its revision is not older
  ## (`revision` then tells it changed); a refusal is logged. A merge or clear that
  ## ended clears the edit history and reads the table again.
  let at = t.after.find(job.id)
  if at >= 0:
    t.after.delete(at)
    if job.state == jsDone:
      t.clearShotHistory()
      pins.add t.loadShotTable(jobs, access)
    return true
  if t.job == NoJob or job.id != t.job: return false
  result = true
  let sink = t.sink
  t.job = NoJob
  t.sink = nil
  if sink != nil and sink.table != nil:
    if t.current == nil or sink.table.revision >= t.current.revision:
      t.current = sink.table
      t.placeProblems()
      if t.session:
        t.left = sink.left
        if sink.left.len > 0: log.add(sevWarning, "shot log", leftOutWords(sink.left))
  elif sink != nil and sink.why.len > 0:
    log.add(sevWarning, "shot log", "The shot table could not be read: " & sink.why & ".")
  if t.again:
    t.again = false
    pins.add t.loadShotTable(jobs, access)

func roleOf*(column: ShotColumn): ColumnRole =
  result = crText
  if column.role.len > 0:
    try: result = parseEnum[ColumnRole](column.role)
    except ValueError: result = crText

func columnFor*(v: ShotTableView; role: ColumnRole; name: string): int =
  ## The catalogue column `role` names, or, for a user column, the one named `name`.
  ## -1 when the table has no such column (a system column is catalogued only once a
  ## cell of it has been edited). An ignored column is never one.
  result = -1
  if role == crIgnored: return
  for i, c in v.columns:
    let r = roleOf(c)
    if role != crText and r == role: return i
    if role == crText and r == crText and c.name == name: return i

func columnOf*(v: ShotTableView; role: ColumnRole; name: string): ShotColumn =
  ## The column an edit of `role` (or user column `name`) writes. A system column
  ## not yet catalogued is named by its role, so the store catalogues it.
  let i = v.columnFor(role, name)
  if i >= 0: return v.columns[i]
  if role == crText and name.len > 0: ShotColumn(name: name)
  elif role notin {crIgnored, crText}: ShotColumn(role: $role)
  else: ShotColumn()

func shownCell*(v: ShotTableView; row: int; role: ColumnRole; name: string): string =
  ## The text the grid shows for `role` (or user column `name`) of row `row`: the
  ## stored cell when this shot has one, otherwise the typed field. Cataloguing a
  ## column (one shot edited) does not hide the other shots' fields. A missing field
  ## is "". The time is not a cell here (the grid formats `timeUtcUs` itself).
  if row < 0 or row >= v.view.rows.len: return ""
  let shot = v.view.rows[row]
  let col = v.columnFor(role, name)
  if col >= 0 and col < shot.texts.len and shot.texts[col].len > 0: return shot.texts[col]
  fieldText(shot, role)

func tableKey*(role: ColumnRole; name: string): string =
  ## The name a grid layout keeps a column of the table under: a system column's role
  ## (`$role`, "SourcePoint"), a user defined column's own name. A log's column is kept
  ## under the name of the catalogue column it is imported into, so one layout holds
  ## for the table and for every log. "" for an ignored column.
  case role
  of crIgnored: ""
  of crText: name
  else: $role

func catalogueKeys*(v: ShotTableView): seq[string] =
  ## The names a layout keeps the catalogue's columns under (`tableKey`), in its order.
  result = newSeq[string](v.columns.len)
  for i, c in v.columns: result[i] = columnKey(tableKey(roleOf(c), c.name), i)

func logTableKeys*(names: openArray[string]; map: ShotLogMap): seq[string] =
  ## The names a layout keeps a log's columns under (`tableKey`), given the names the
  ## log's grid shows (`columnNames`) and its map: "" for an ignored column.
  result = newSeq[string](names.len)
  for c, name in names:
    result[c] = tableKey(if c < map.roles.len: map.roles[c] else: crText, name)

func catalogueMap*(v: ShotTableView; base: ShotLogMap): ShotLogMap =
  ## `base` (its decimal point and missing-value marks) with the catalogue's columns as
  ## its columns: how the table's grid reads, sorts and edits them, column `k` being
  ## catalogue column `k`.
  result = base
  result.roles = newSeq[ColumnRole](v.columns.len)
  result.names = newSeq[string](v.columns.len)
  for i, c in v.columns:
    result.roles[i] = roleOf(c)
    result.names[i] = c.name

type CatalogueEdit* = object
  ## A cell edit with no loaded log, checked against one view (`catalogueEdit`): the
  ## shot, the column and the cell as shown, or why nothing is asked.
  why*: string ## "" when the edit can be asked
  refused*: bool ## `why` refuses the command: a time column or a line break
  shot*: int64
  column*: ShotColumn
  before*: string

func catalogueEdit*(v: ShotTableView; time: Option[int64]; col: int;
    cell: string): CatalogueEdit =
  ## The edit of `cell` into catalogue column `col` (an index into `columns`) of the
  ## shot whose time is `time`. `NoShot` without a time or with one the table does not
  ## hold; `NoTableColumn` past the catalogue. A time column is the shot's key
  ## (`ShotTimeIsKey`) and a cell holds no line break (`ShotLogLineBreak`): both refuse.
  if time.isNone: return CatalogueEdit(why: NoShot)
  let row = v.view.rowOfTime(time.get)
  if row < 0 or row >= v.ids.len: return CatalogueEdit(why: NoShot)
  if col < 0 or col >= v.columns.len: return CatalogueEdit(why: NoTableColumn)
  let column = v.columns[col]
  let role = roleOf(column)
  if role in {crTime, crGpsMicros}: return CatalogueEdit(why: ShotTimeIsKey, refused: true)
  if '\n' in cell or '\r' in cell:
    return CatalogueEdit(why: ShotLogLineBreak, refused: true)
  CatalogueEdit(shot: v.ids[row], column: column, before: v.shownCell(row, role, column.name))

type TableRows = object
  table: ref ShotTableView
  columns: seq[tuple[role: ColumnRole; name: string]] ## per column of the grid
  at: seq[int] ## catalogue column of each grid column; -1 when the table has none

proc sortCell(s: TableRows; row, col: int): string =
  if col notin 0 ..< s.columns.len or row >= s.table.view.rows.len: return ""
  let (role, name) = s.columns[col]
  if role == crTime: # a whole number sorts exactly: the time's own order
    let us = s.table.view.rows[row].timeUtcUs
    return if us.isSome: $us.get else: ""
  s.table[].shownCell(row, role, name)

proc sortTime(s: TableRows; row: int): Option[int64] =
  if row < s.table.view.rows.len: s.table.view.rows[row].timeUtcUs else: none(int64)

proc sortKey(s: TableRows; row, col: int): CellSort =
  ## The key stored with this cell, or unknown when the shot has none.
  if s.table == nil or row < 0 or row >= s.table.sorts.len: return
  if col < 0 or col >= s.at.len: return
  let c = s.at[col]
  if c < 0 or c >= s.table.sorts[row].len: return
  s.table.sorts[row][c]

proc tableRows(table: ref ShotTableView;
    columns: seq[tuple[role: ColumnRole; name: string]]): TableRows =
  result = TableRows(table: table, columns: columns, at: newSeq[int](columns.len))
  for i, c in columns:
    result.at[i] = if table == nil: -1 else: table[].columnFor(c.role, c.name)

proc advanceTableSort*(sort: SortBuild; table: ref ShotTableView; map: ShotLogMap;
    batch: int): bool =
  ## Reads `batch` more rows of `table` into `sort`, a sort of its rows by catalogue
  ## columns (a key's column is an index into `columns`). A cell with a stored key
  ## sorts by that key; any other cell is read as `map` says (`catalogueMap`). True
  ## once the sort is done.
  var columns = newSeq[tuple[role: ColumnRole; name: string]](table.columns.len)
  for i, c in table.columns: columns[i] = (roleOf(c), c.name)
  sort.advanceFrom(tableRows(table, columns), map, batch)

proc advanceTableSort*(sort: SortBuild; table: ref ShotTableView;
    columns: seq[tuple[role: ColumnRole; name: string]]; map: ShotLogMap;
    batch: int): bool =
  ## As above, by the columns of a loaded log's grid over the table's rows (`columns`:
  ## what each shows, as `shownCell` takes it). A stored key sorts the cell; otherwise
  ## it is read as the log's `map` says.
  sort.advanceFrom(tableRows(table, columns), map, batch)

func keptReal(x: float64): Option[float64] {.inline.} =
  if x == x and abs(x) != Inf: some(x) else: none(float64)

proc typedEdit*(shot: int64; column: ShotColumn; text: string;
    map: ShotLogMap): ShotEdit =
  ## The edit that writes `text` into `column` of `shot`: for a system column, the
  ## field it carries too, read from `text` as an import with `map`'s sentinels,
  ## decimal comma and length unit reads it (a blank is missing). The time's column
  ## is not an edit (`TimeNotEditable`): the caller refuses it first.
  result = ShotEdit(shot: shot, column: column, value: text,
    sort: cellSortKey(text, map.decimalComma, map.sentinels))
  let role = roleOf(column)
  if role in {crText, crIgnored, crTime, crGpsMicros}: return
  var one = map
  one.delimiter = dlTab
  one.skipLines = 0
  one.hasHeader = false
  one.roles = @[role]
  one.names = @[""]
  one.timeSplit = default(TimeSplit)
  var v = Shot(sailLine: NaN, sourceLine: NaN, shotPoint: NaN, sourceDepth: NaN,
    waterDepth: NaN, x: NaN, y: NaN, z: NaN, uphole: NaN)
  if not text.isEmptyOrWhitespace:
    let rows = shots(parseShotLog(text, one), one).rows
    if rows.len > 0: v = rows[0]
  var r = ShotRow()
  case role
  of crSequence: (result.fields, r.sequence) = ({sfSequence}, v.sequence)
  of crFileNumber: (result.fields, r.fileNumber) = ({sfFileNumber}, v.fileNumber)
  of crStatus:
    result.fields = {sfStatus}
    r.statusText = v.status
    r.valid = if shotValid(v.status, true): 1 else: 0
  of crSailLine: (result.fields, r.sailLine) = ({sfSailLine}, keptReal(v.sailLine))
  of crSourceLine: (result.fields, r.sourceLine) = ({sfSourceLine}, keptReal(v.sourceLine))
  of crShotPoint: (result.fields, r.shotPoint) = ({sfShotPoint}, keptReal(v.shotPoint))
  of crPointIndex: (result.fields, r.pointIndex) = ({sfPointIndex}, v.pointIndex)
  of crSourceDepth:
    (result.fields, r.sourceDepth) = ({sfSourceDepth}, keptReal(v.sourceDepth))
  of crWaterDepth: (result.fields, r.waterDepth) = ({sfWaterDepth}, keptReal(v.waterDepth))
  of crX: (result.fields, r.x) = ({sfX}, keptReal(v.x))
  of crY: (result.fields, r.y) = ({sfY}, keptReal(v.y))
  of crZ: (result.fields, r.z) = ({sfZ}, keptReal(v.z))
  of crUphole: (result.fields, r.uphole) = ({sfUphole}, keptReal(v.uphole))
  of crSourceType: (result.fields, r.sourceType) = ({sfSourceType}, v.sourceType)
  of crSourceId: (result.fields, r.sourceId) = ({sfSourceId}, v.sourceId)
  of crText, crIgnored, crTime, crGpsMicros: discard
  result.typed = r

func pendingEdit*(t: ShotTable): tuple[job: JobId; calls: ShotCallSource] {.inline.} =
  ## The edit being written and the calls source its worker reads, while one is.
  (t.editJob, t.editCalls)

proc editShotSpec*(): JobSpec =
  ## One cell edit of the shot table; it holds no file.
  JobSpec(title: "Edit the shot table", lane: jlInteractive, auto: true)

proc editShotWork*(access: RecordsAccess; edit: ShotEdit; sink: ptr ShotEditSinkObj;
    src = ShotCallReader()): JobWork {.jobMaker.} =
  ## Asks `access.store` to write `edit`, into `sink` (not nil). The caller keeps
  ## `sink` alive until the work is back (`holdRef`). Sends nothing when cancelled
  ## before the ask. A status edit that moves a measured shot's counts is asked again
  ## with the shot's calls, found here in `src` and placed on the stored grid by its
  ## survey join (`callsWithFold`). The caller keeps what `src` reads alive until the
  ## job's work is back.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    var calls = ShotCallSet()
    var rounds = 0
    var asking = true
    while asking:
      inc rounds
      let answer = access.link.ask(jobRequest(access.store, editShotPayload(edit, calls)),
        jobAskMs)
      asking = false
      if answer.kind != akOk:
        into.why = if answer.why.len > 0: answer.why else: $answer.kind
      elif answer.shotEdited.needCalls.len == 0:
        into.asked = true
        into.edited = answer.shotEdited
      elif rounds < CallRounds and not ctx.cancelled:
        calls = callsWithFold(access, src, answer.shotEdited.needCalls, ctx)
        asking = true
      else:
        into.why = KeptChanging

proc storedSort(v: ShotTableView; shot: int64; column: ShotColumn): CellSort =
  ## The key stored with `column` of `shot`, or unknown when the shot has none.
  var row = -1
  for i, id in v.ids:
    if id == shot:
      row = i
      break
  if row < 0 or row >= v.sorts.len: return
  let col = v.columnFor(roleOf(column), column.name)
  if col < 0 or col >= v.sorts[row].len: return
  v.sorts[row][col]

proc submitStep(t: var ShotTable; jobs: Jobs; access: RecordsAccess; step: ShotStep;
    text: string; kind: StepKind; map: ShotLogMap; calls: ShotCallSource): JobHeld =
  t.editCalls = calls
  t.asking = step
  t.editKind = kind
  t.editEra = t.era
  t.editSink = ShotEditSink()
  var edit = typedEdit(step.shot, step.column, text, map)
  let kept = case kind
    of skUndo: step.beforeSort
    of skEdit, skRedo: step.afterSort
  if kept.known: edit.sort = kept
  t.editJob = jobs.submit(editShotSpec(), editShotWork(access, edit, addr t.editSink[],
    t.editCalls.reader))
  JobHeld(job: t.editJob, pin: t.editSink)

proc editShotTable*(t: var ShotTable; jobs: Jobs; access: RecordsAccess; shot: int64;
    column: ShotColumn; before, after: string; map: ShotLogMap; held: var JobHeld;
    calls = ShotCallSource()): string =
  ## Writes `after` into `column` of `shot` through the store, `before` being the
  ## cell as shown. Returns why it was refused, "" when it was asked: the time's
  ## column (`TimeNotEditable`), a line break or tab, an edit still being written,
  ## or no project database. An edit that changes nothing is not written. `calls`
  ## is where the edit's worker finds the shot's calls, and the survey join that
  ## places them on the stored grid, when a status change moves its stored counts; it
  ## is held here until the edit's work is back. `held` is the job just asked, for
  ## the caller to pin (`holdRef`); `NoJob` when nothing was asked.
  if roleOf(column) in {crTime, crGpsMicros}: return TimeNotEditable
  if '\n' in after or '\r' in after or '\t' in after: return CellBreak
  if t.session: return SessionNotEdited
  if t.editJob != NoJob: return EditBusy
  if access.isNone: return "The shot table is not open."
  if before == after: return ""
  let beforeSort = if t.current == nil: CellSort() else: t.current[].storedSort(shot, column)
  let afterSort = cellSortKey(after, map.decimalComma, map.sentinels)
  held = t.submitStep(jobs, access, ShotStep(shot: shot, column: column, before: before,
    after: after, beforeSort: beforeSort, afterSort: afterSort), after, skEdit, map, calls)

proc undoShotTable*(t: var ShotTable; jobs: Jobs; access: RecordsAccess;
    map: ShotLogMap; held: var JobHeld; calls = ShotCallSource()): string =
  ## Writes the last step's `before` back. Returns why it was refused, "" when it
  ## was asked or there is nothing to undo. `calls` and `held` as `editShotTable`.
  if t.session: return SessionNotEdited
  if t.editJob != NoJob: return EditBusy
  if access.isNone: return "The shot table is not open."
  if t.undo.len == 0: return ""
  let step = t.undo[^1]
  held = t.submitStep(jobs, access, step, step.before, skUndo, map, calls)

proc redoShotTable*(t: var ShotTable; jobs: Jobs; access: RecordsAccess;
    map: ShotLogMap; held: var JobHeld; calls = ShotCallSource()): string =
  ## Writes the last undone step's `after` again. As `undoShotTable`.
  if t.session: return SessionNotEdited
  if t.editJob != NoJob: return EditBusy
  if access.isNone: return "The shot table is not open."
  if t.redo.len == 0: return ""
  let step = t.redo[^1]
  held = t.submitStep(jobs, access, step, step.after, skRedo, map, calls)

proc push(s: var seq[ShotStep]; step: ShotStep) =
  if s.len >= ShotEditCap: s.delete(0)
  s.add step

proc keepStep(t: var ShotTable; step: ShotStep; columnId: int64) =
  var step = step
  step.columnId = columnId
  case t.editKind
  of skEdit:
    t.redo.setLen 0
    t.undo.push step
  of skUndo:
    t.undo.setLen(t.undo.len - 1)
    t.redo.push step
  of skRedo:
    t.redo.setLen(t.redo.len - 1)
    t.undo.push step

proc tookShotEdit*(t: var ShotTable; job: JobInfo; jobs: Jobs; access: RecordsAccess;
    log: var MessageLog; pins: var seq[JobHeld]): bool =
  ## Whether `job` was the table's cell edit. A written step enters the history (an
  ## edit clears redo; undo moves it to redo, redo back) and the table is read
  ## again; a refusal or a shot no longer there is logged and changes no history.
  if t.editJob == NoJob or job.id != t.editJob: return false
  result = true
  let sink = t.editSink
  var step = t.asking
  t.editJob = NoJob
  t.editSink = nil
  t.editCalls = ShotCallSource()
  if sink == nil or not sink.asked:
    let why = if sink != nil and sink.why.len > 0: sink.why else: job.error
    if why.len > 0: log.add(sevWarning, "shot log", "The cell was not changed: " & why & ".")
  elif not sink.edited.done:
    log.add(sevWarning, "shot log", NoShot)
    pins.add t.loadShotTable(jobs, access)
  else:
    if t.editEra == t.era: t.keepStep(step, sink.edited.columnId)
    pins.add t.loadShotTable(jobs, access)
