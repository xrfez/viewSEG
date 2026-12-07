## The jobs that merge a shot log into the project's shot table, and that empty
## that table when the shot log is cleared.
##
## Until the shot-log import itself merges by time, a save stores the view already
## in memory: the file is not read again. Its rows are merged by time in Keep mode
## (a time the table holds and this log lacks stays, so another log's shots stay),
## as a plan and then a commit, asked of the store captured when the job was
## submitted. The typed fields of the mapped system columns and the cells of the
## user defined columns are supplied. A row without a time is not stored. When a
## survey geometry was loaded at submit, the template totals are asked again after
## that merge, from the geometry, on the same request path. A cancel before an ask
## sends nothing. A refused ask is logged once, with the store's words, and not
## asked again.

import std/[math, options, times]
import parseSEG
import inbox, jobrows, jobs, jobsurvey, log, shotlog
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

proc shotInput(view: ShotView; map: ShotLogMap; headers: seq[string]): ShotInput =
  ## The view as a merge input: the typed fields of the mapped system columns, and
  ## a column of cells per user defined column, named as the grid names it. Validity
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
      cells: newSeq[string](cols.len))
    for t in 0 ..< min(shot.texts.len, cols.len):
      row.cells[t] = shot.texts[t]
    result.rows.add row

proc noteStore(to: Poster; job: JobId; text: string) =
  if text.len == 0: return
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevError, source: "shot log", text: text))

proc storeShotLogSpec*(name, held: string): JobSpec =
  ## The job that merges shot log `name` into the shot table. It needs `held`
  ## (the records database) to itself, so a hold on that file keeps it queued.
  let title = if name.len == 0: "Store shot log" else: "Store " & name
  JobSpec(title: title, lane: jlBackground, exclusive: @[held], auto: true)

proc storeShotLogWork*(view: ShotView; map: ShotLogMap; headers: seq[string];
    access: RecordsAccess; to: Poster; geo: ptr SurveyGeometry = nil): JobWork =
  ## Builds the merge input from `view`, asks `access.store` for its plan, then
  ## commits it in Keep mode. When `geo` is not nil, asks the template totals from
  ## it after that merge returns, so a log stored after the survey was loaded gets
  ## them. Sends nothing when cancelled before an ask. A refusal is logged once and
  ## not asked again; so is a plan the table no longer fits. Does not read a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled: return
    let input = shotInput(view, map, headers)
    if ctx.cancelled or access.isNone: return
    let plan = access.link.ask(jobRequest(access.store, planShotsPayload(input)), jobAskMs)
    if ctx.cancelled: return
    if plan.kind != akOk:
      noteStore(to, ctx.id, plan.why)
      return
    let merged = access.link.ask(jobRequest(access.store,
      mergeShotsPayload(input, answerShotPlan(plan.shotPlan, remove = false))), jobAskMs)
    if ctx.cancelled: return
    if merged.kind != akOk:
      noteStore(to, ctx.id, merged.why)
      return
    if not merged.shotMerge.committed:
      noteStore(to, ctx.id, "The shot log was not stored: the shot table changed " &
        "while it was being stored.")
      return
    if geo == nil: return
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

proc clearShotTableWork*(access: RecordsAccess; to: Poster): JobWork =
  ## Asks one clear of `access.store`'s shot table. Sends nothing when cancelled
  ## before the ask. A refusal is logged once and not asked again. Does not read a
  ## file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(jobRequest(access.store, clearShotsPayload()), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteStore(to, ctx.id, answer.why)
