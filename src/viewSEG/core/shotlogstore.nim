## The shot table's input from a shot log, and the jobs that set the shot table's
## template totals after an import and empty that table when the shot log is cleared.
##
## An import is merged by time with the question Remove or Keep
## (`core/app/shotimport`, from `shotInput` of its read); it is the only way a shot log
## reaches the table. A loaded log's save, cell edit, undo, redo or re-map writes no row.
## The typed fields of the mapped system columns and the cells of the user defined
## columns are supplied, and the text of a system column's cell where the typed field
## does not give it back, so the table keeps the file's text.
## After an import's merge committed while a survey geometry is loaded, the template
## totals are asked again from that geometry, so the new shots get them. A cancel
## before an ask sends nothing. A refused ask is logged once, with the store's words,
## and not asked again. The import's message says how many rows a merge left out of the
## table (a repeated time, a time that cannot be read) and names the first repeat.

import std/[math, options, times]
import parseSEG
import inbox, jobrows, jobs, jobsurvey, log, shotlog, shotsort
import records/[jobqueries, storeprotocol, storethread]

func keptReal(x: float64): Option[float64] =
  ## `some(x)` when `x` is finite; none when it is NaN or infinite (stored NULL).
  if x == x and abs(x) != Inf: some(x) else: none(float64)

func bit(on: bool): range[0..1] =
  if on: 1 else: 0

func roleAt(map: ShotLogMap; col: int): ColumnRole =
  if col < map.roles.len: map.roles[col] else: crText

func textName(headers: seq[string]; col: int): string =
  if col < headers.len and headers[col].len > 0: headers[col]
  else: "Column " & $(col + 1)

const RoleFields: array[ColumnRole, set[ShotField]] = [
  crIgnored: {}, crTime: {}, crGpsMicros: {}, crSequence: {sfSequence},
  crFileNumber: {sfFileNumber}, crStatus: {sfStatus}, crSailLine: {sfSailLine},
  crSourceLine: {sfSourceLine}, crShotPoint: {sfShotPoint}, crPointIndex: {sfPointIndex},
  crSourceDepth: {sfSourceDepth}, crWaterDepth: {sfWaterDepth}, crX: {sfX}, crY: {sfY},
  crZ: {sfZ}, crSourceType: {sfSourceType}, crSourceId: {sfSourceId},
  crUphole: {sfUphole}, crText: {}]
  ## the typed field a mapped system column supplies; the time is the key

proc shotInput*(view: ShotView; map: ShotLogMap; headers: seq[string]): ShotInput =
  ## The view as a merge input: the typed fields of the mapped system columns, a
  ## column of cells per user defined column, named as the grid names it, and one
  ## per system column holding its `ShotView.verbatim` texts ("" elsewhere, which
  ## drops a text an earlier merge stored). Validity
  ## is `shotValid`. A missing or non-finite real is none. `inputRow` is one-based.
  let hasStatus = crStatus in map.roles
  var cols: seq[int] = @[]
  let span = max(headers.len, map.roles.len)
  for c in 0 ..< span:
    let role = roleAt(map, c)
    result.fields.incl RoleFields[role]
    if role == crText:
      cols.add c
      result.columns.add ShotColumn(name: textName(headers, c))
  var columnOf: array[ColumnRole, int] ## a system column's place in `cells`
  for role in map.roles:
    if role in FieldRoles and columnOf[role] == 0:
      columnOf[role] = result.columns.len + 1
      result.columns.add ShotColumn(role: $role)
  var kept = 0 ## the next of `view.verbatim`
  for i, shot in view.rows:
    var row = ShotRow(inputRow: i + 1, timeUtcUs: shot.timeUtcUs,
      sourceLine: keptReal(shot.sourceLine), shotPoint: keptReal(shot.shotPoint),
      pointIndex: shot.pointIndex,
      valid: bit(shotValid(shot.status, hasStatus)),
      statusText: if hasStatus: shot.status else: "",
      sequence: shot.sequence, fileNumber: shot.fileNumber,
      sailLine: keptReal(shot.sailLine), sourceDepth: keptReal(shot.sourceDepth),
      waterDepth: keptReal(shot.waterDepth),
      x: keptReal(shot.x), y: keptReal(shot.y), z: keptReal(shot.z),
      uphole: keptReal(shot.uphole),
      sourceType: shot.sourceType, sourceId: shot.sourceId,
      cells: newSeq[string](result.columns.len),
      sorts: newSeq[CellSort](result.columns.len))
    for t in 0 ..< min(shot.texts.len, cols.len):
      row.cells[t] = shot.texts[t]
      if shot.texts[t].len > 0:
        row.sorts[t] = cellSortKey(shot.texts[t], map.decimalComma, map.sentinels)
    while kept < view.verbatim.len and view.verbatim[kept].row == int32(i):
      let at = columnOf[view.verbatim[kept].role] - 1
      if at >= 0:
        row.cells[at] = view.verbatim[kept].text
        if row.cells[at].len > 0:
          row.sorts[at] = cellSortKey(row.cells[at], map.decimalComma, map.sentinels)
      inc kept
    result.rows.add row

proc noteStore(to: Poster; job: JobId; text: string; severity = sevError) =
  if text.len == 0: return
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: severity, source: "shot log", text: text))

proc templateTotalsSpec*(held: string): JobSpec =
  ## The job that sets the shot table's template totals after an import. It needs
  ## `held` (the records database) to itself, so a hold on that file keeps it queued.
  JobSpec(title: "Count the template receivers of the shots", lane: jlBackground,
    exclusive: @[held], auto: true)

proc templateTotalsWork*(geo: ptr SurveyGeometry; access: RecordsAccess;
    to: Poster): JobWork {.jobMaker.} =
  ## Asks `access.store` to set every shot's template total from the X records of
  ## `geo`, which the caller keeps alive until the job ends. Sends nothing when `geo`
  ## is nil or the job is cancelled before the ask. A refusal is logged once and not
  ## asked again. Does not read a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or geo == nil or access.isNone: return
    let totals = templateOf(geo, ctx)
    if totals.stopped or ctx.cancelled: return
    let set = access.link.ask(jobRequest(access.store,
      templateReceiversPayload(totals.totals, totals.hasTemplate)), jobAskMs)
    if ctx.cancelled: return
    if set.kind != akOk: noteStore(to, ctx.id, set.why)

proc clearShotTableSpec*(held: string): JobSpec =
  ## The job that empties the shot table when the shot log is cleared. It needs
  ## `held` (the records database) to itself, so a hold on that file keeps it queued.
  JobSpec(title: "Clear the shot table", lane: jlBackground, exclusive: @[held], auto: true)

proc clearShotTableWork*(access: RecordsAccess; to: Poster): JobWork {.jobMaker.} =
  ## Asks one clear of `access.store`'s shot table. Sends nothing when cancelled
  ## before the ask. A refusal is logged once and not asked again. Does not read a
  ## file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(jobRequest(access.store, clearShotsPayload()), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteStore(to, ctx.id, answer.why)
