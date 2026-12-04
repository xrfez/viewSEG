## The job that fills the survey's job-table rows from a geometry already in
## memory, and the job that clears them.
##
## One fill writes the supplied R and S preplots, receiver results and template
## counts in one store transaction. A cancel before the request sends nothing.
## A refused ask is logged once, with the store's words, and not asked again.
## The shot log supplies the rows of `job_source`.

import std/[math, options, sets, tables, times]
import parseSEG
import inbox, jobs, log
import records/[jobqueries, storeprotocol, storethread]

func finitePair(line, point: float64): bool {.inline.} =
  line == line and point == point and abs(line) != Inf and abs(point) != Inf

proc countSources(g: ptr SurveyGeometry; records: openArray[int64]): int64 =
  ## Distinct source line and point the O `records` call for, as `calledOf` counts
  ## them. A non-finite station is not counted: a row is only a finite line and point.
  var listed = initHashSet[(float64, float64)]()
  for rec in records:
    for run in g[].relationRuns(rec, rdReceiver):
      for i in 0 ..< run.stations:
        let st = run.station(i)
        if finitePair(st.line, st.point):
          listed.incl((st.line, st.point))
  int64(listed.len)

proc sourceGeo(g, o: ptr SurveyGeometry): ptr SurveyGeometry =
  ## The geometry whose O records count `template_sources`. `o` when it has
  ## some (the made O file, loaded after the joined geometry); else `g`.
  if o != nil and o[].relationCount(rdReceiver) > 0: o
  elif g != nil and g[].relationCount(rdReceiver) > 0: g
  else: nil

iterator receiverStations(g, sources: ptr SurveyGeometry;
    preplot: ptr SurveyPreplot): tuple[line, point: float64] =
  if preplot == nil:
    for key in g[].table.receivers.keys:
      yield (key.line, key.point)
  else:
    if ppReceiver in preplot.supplied or preplot.csvReceivers.len > 0:
      for row in preplot.stations[ppReceiver]: yield (row.line, row.point)
      for row in preplot.csvReceivers: yield (row.line, row.point)
    elif sources != nil:
      for rec in sources[].records(rdReceiver):
        for run in sources[].relationRuns(rec, rdReceiver):
          yield (run.fixed.line, run.fixed.point)

proc receiverRows(g, o: ptr SurveyGeometry; preplot: ptr SurveyPreplot; ctx: JobContext): tuple[
    rows: seq[JobReceiverRow]; stopped: bool] {.gcsafe.} =
  ## One row per finite receiver line and point of `g`, index dropped. No O
  ## records in `o` or `g`: `templateSources` stays none. O loaded and this
  ## station absent: 0.
  let sources = sourceGeo(g, o)
  var seen = initHashSet[(float64, float64)]()
  var n = 0
  for key in receiverStations(g, sources, preplot):
    inc n
    if n mod 256 == 0 and ctx.cancelled:
      return (newSeq[JobReceiverRow](), true)
    if finitePair(key.line, key.point) and
        not seen.containsOrIncl((key.line, key.point)):
      var row = JobReceiverRow(line: key.line, point: key.point)
      if sources == nil:
        row.templateSources = none(int64)
      else:
        let recs = sources[].recordsAt(stationKey(key.line, key.point, 0), rdReceiver)
        if recs.len == 0: row.templateSources = some(0'i64)
        else: row.templateSources = some(countSources(sources, recs))
      result.rows.add row
  if ctx.cancelled: return (newSeq[JobReceiverRow](), true)

proc templateOf*(g: ptr SurveyGeometry; ctx: JobContext): tuple[
    totals: seq[TemplateReceivers]; hasTemplate: bool; stopped: bool] {.gcsafe.} =
  ## X-record totals of `g`. No X record: `hasTemplate` false (the column stays
  ## NULL). Several X records of one source are the union of their receiver line
  ## and point, index dropped. `stopped` when a cancel was asked before the walk
  ## finished: the totals are then empty and must not be written.
  if g == nil or ctx.cancelled:
    return (newSeq[TemplateReceivers](), false, true)
  if g[].relationCount(rdSource) == 0: return
  result.hasTemplate = true
  var bySource = initTable[(float64, float64), HashSet[(float64, float64)]]()
  for rec in g[].records(rdSource):
    if ctx.cancelled:
      return (newSeq[TemplateReceivers](), false, true)
    for run in g[].relationRuns(rec, rdSource):
      if finitePair(run.fixed.line, run.fixed.point):
        let src = (run.fixed.line, run.fixed.point)
        if src notin bySource:
          bySource[src] = initHashSet[(float64, float64)]()
        for i in 0 ..< run.stations:
          let st = run.station(i)
          if finitePair(st.line, st.point):
            bySource[src].incl((st.line, st.point))
  if ctx.cancelled:
    return (newSeq[TemplateReceivers](), false, true)
  for src, recs in bySource:
    result.totals.add TemplateReceivers(line: src[0], point: src[1],
      receivers: int64(recs.len))

proc noteSurvey(to: Poster; job: JobId; text: string) =
  if text.len == 0: return
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevError, source: "survey", text: text))

func stationPosition(row: PreplotStation): tuple[easting, northing, elevation: Option[float64]] =
  (row.easting, row.northing, row.elevation)

proc reportConflicts(preplot: SurveyPreplot; to: Poster; ctx: JobContext) =
  for kind in preplot.supplied:
    var first = initTable[(float64, float64), int]()
    let file = if kind == ppReceiver: "R" else: "S"
    for i, row in preplot.stations[kind]:
      if i mod 256 == 0 and ctx.cancelled: return
      let j = first.mgetOrPut((row.line, row.point), i)
      if j != i:
        let kept = preplot.stations[kind][j]
        if row.stationPosition != kept.stationPosition:
          let firstRow = if kept.ordinal > 0: kept.ordinal else: j + 1
          let otherRow = if row.ordinal > 0: row.ordinal else: i + 1
          to.post Msg(job: ctx.id, kind: mkLog, entry: LogEntry(time: getTime(),
            severity: sevWarning, source: "survey", text: file & " station " & $row.line &
            "/" & $row.point & " has conflicting positions in station rows " & $firstRow &
            " and " & $otherRow & ". Kept " & $kept.stationPosition &
            "; skipped " & $row.stationPosition & "."))

proc selectStationFiles(preplot: SurveyPreplot; files: seq[int]; ctx: JobContext): SurveyPreplot =
  ## Copy only the station ranges that belong to retained files, in file order.
  result.csvReceivers = preplot.csvReceivers
  for i in files:
    if ctx.cancelled: return
    let file = preplot.files[i]
    for kind in file.supplied:
      result.supplied.incl kind
      let first = if i == 0: 0 else: preplot.files[i - 1].ends[kind]
      let after = file.ends[kind]
      if first < after:
        result.stations[kind].add preplot.stations[kind].toOpenArray(first, after - 1)

proc fillSurveySpec*(held: string): JobSpec =
  ## The job that writes the survey in memory into the job tables. It needs
  ## `held` (the records database) to itself, so a hold on that file keeps it queued.
  ## Survey writes for that database run in submission order.
  JobSpec(title: "Store the survey", lane: jlBackground, exclusive: @[held], auto: true,
    ordered: true)

proc fillSurveyWork*(access: RecordsAccess; geo, oGeo: ptr SurveyGeometry;
    keep: bool; to: Poster; preplot: ptr SurveyPreplot = nil;
    stationFiles = none(seq[int])): JobWork =
  ## Builds the rows from `geo` and asks one `replaceSurvey` of `access.store`.
  ## `oGeo`, when it has O records, is where `template_sources` is counted. With
  ## `keep`, a station that remains keeps a stored count when these rows bring
  ## none. Sends nothing when cancelled before the ask. A refusal is logged once
  ## and not asked again. Does not read a file. Either pointer may be nil; `geo`
  ## nil sends nothing. A supplied preplot holds placed station rows in file order.
  ## The caller keeps the geometry and preplot alive until the job ends.
  ## When `stationFiles` gives input file indices in order, only
  ## those files supply preplot rows. The first retained position wins.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or geo == nil or access.isNone: return
    var selected: SurveyPreplot
    let data = if preplot != nil and stationFiles.isSome:
                 selected = selectStationFiles(preplot[], stationFiles.get, ctx)
                 addr selected
               else: preplot
    let rows = receiverRows(geo, oGeo, data, ctx)
    if rows.stopped or ctx.cancelled: return
    let totals = templateOf(geo, ctx)
    if totals.stopped or ctx.cancelled: return
    var stations = none(SurveyPreplot)
    if data != nil:
      reportConflicts(data[], to, ctx)
      if ctx.cancelled: return
      stations = some(data[])
    let answer = access.link.ask(jobRequest(access.store,
      replaceSurveyPayload(rows.rows, totals.totals, totals.hasTemplate, keep, stations)), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteSurvey(to, ctx.id, answer.why)

proc surveyClearSpec*(held: string): JobSpec =
  ## The job that empties the survey's job-table rows. It needs `held` (the
  ## records database) to itself, so a hold on that file keeps it queued.
  ## Survey writes for that database run in submission order.
  JobSpec(title: "Clear survey tables", lane: jlBackground, exclusive: @[held],
    auto: true, ordered: true)

proc surveyClearWork*(access: RecordsAccess; to: Poster): JobWork =
  ## Asks one `clearSurveyRows` of `access.store`. Sends nothing when cancelled
  ## before the ask. A refusal is logged once and not asked again. Does not
  ## read a file, and does not delete a shot-log row.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(
      jobRequest(access.store, clearSurveyPayload()), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteSurvey(to, ctx.id, answer.why)
