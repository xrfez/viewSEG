## The jobs that store a shot log in the job tables, and that delete one when
## it leaves the project.
##
## A replace is built from the view already in memory. The file is not read
## again. One replace, or one delete, is asked of the store captured when the
## job was submitted. A cancel before that ask sends nothing. A refused ask is
## logged once, with the store's words, and not asked again.

import std/[math, options, times]
import inbox, jobrows, jobs, log, shotlog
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

proc sourceRows(view: ShotView; map: ShotLogMap; headers: seq[string]): seq[JobSourceRow] =
  ## One `JobSourceRow` per view row. Validity is `shotValid`. A missing or
  ## non-finite real is none. User-defined texts keep column order.
  let hasStatus = crStatus in map.roles
  let known = bit(hasStatus)
  var cols: seq[int] = @[]
  let span = max(headers.len, map.roles.len)
  for c in 0 ..< span:
    if roleAt(map, c) == crText: cols.add c
  for i, shot in view.rows:
    var row = JobSourceRow(rowN: int64(i),
      sourceLine: keptReal(shot.sourceLine), shotPoint: keptReal(shot.shotPoint),
      pointIndex: shot.pointIndex, timeUtcUs: shot.timeUtcUs,
      valid: bit(shotValid(shot.status, hasStatus)),
      statusText: if hasStatus: shot.status else: "",
      statusKnown: known,
      sequence: shot.sequence, fileNumber: shot.fileNumber,
      sailLine: keptReal(shot.sailLine), sourceDepth: keptReal(shot.sourceDepth),
      waterDepth: keptReal(shot.waterDepth),
      x: keptReal(shot.x), y: keptReal(shot.y), z: keptReal(shot.z),
      uphole: keptReal(shot.uphole),
      sourceType: shot.sourceType, sourceId: shot.sourceId)
    for t, value in shot.texts:
      let col = if t < cols.len: cols[t] else: span + (t - cols.len)
      row.texts.add JobSourceText(name: textName(headers, col), value: value)
    result.add row

proc noteStore(to: Poster; job: JobId; text: string) =
  if text.len == 0: return
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevError, source: "shot log", text: text))

proc storeShotLogSpec*(name, held: string): JobSpec =
  ## The job that writes shot log `name` into the job tables. It needs `held`
  ## (the records database) to itself, so a hold on that file keeps it queued.
  let title = if name.len == 0: "Store shot log" else: "Store " & name
  JobSpec(title: title, lane: jlBackground, exclusive: @[held], auto: true)

proc storeShotLogWork*(key: string; view: ShotView; map: ShotLogMap;
    headers: seq[string]; access: RecordsAccess; to: Poster): JobWork =
  ## Builds the rows from `view` and asks one replace of `access.store` for
  ## `key`. Sends nothing when cancelled before the ask. A refusal is logged
  ## once and not asked again. Does not read a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled: return
    let rows = sourceRows(view, map, headers)
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(
      jobRequest(access.store, replaceLogPayload(key, rows)), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteStore(to, ctx.id, answer.why)

proc deleteShotLogSpec*(name, held: string): JobSpec =
  ## The job that deletes shot log `name` from the job tables. It needs `held`
  ## (the records database) to itself, so a hold on that file keeps it queued.
  let title = if name.len == 0: "Drop shot log" else: "Drop " & name
  JobSpec(title: title, lane: jlBackground, exclusive: @[held], auto: true)

proc deleteShotLogWork*(key: string; access: RecordsAccess; to: Poster): JobWork =
  ## Asks one delete of `access.store` for `key`. Sends nothing when cancelled
  ## before the ask. A refusal is logged once and not asked again. A key that
  ## is not there is not a failure. Does not read a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(
      jobRequest(access.store, deleteLogPayload(key)), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteStore(to, ctx.id, answer.why)
