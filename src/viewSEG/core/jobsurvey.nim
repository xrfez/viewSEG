## The job that fills the survey's job-table rows from a geometry already in
## memory, and the job that clears them.
##
## One fill writes the supplied R and S preplots, receiver results and template
## counts in one store transaction. A cancel before the request sends nothing.
## A refused ask is logged once, with the store's words, and not asked again.
## The shot log supplies the rows of `job_source`.

import std/[hashes, math, options, sets, tables, times]
import parseSEG
import inbox, jobs, log, relationcheck
import records/[jobqueries, storeprotocol, storethread]

func finitePair(line, point: float64): bool {.inline.} =
  line == line and point == point and abs(line) != Inf and abs(point) != Inf

iterator receiverStations(g, sources: ptr SurveyGeometry;
    preplot: ptr SurveyPreplot): tuple[line, point: float64] =
  if preplot == nil:
    for key in g[].table.receivers.keys:
      yield (key.line, key.point)
  else:
    if preplot[].hasReceiverStations:
      for row in preplot.stations[ppReceiver]: yield (row.line, row.point)
      for row in preplot.csvReceivers: yield (row.line, row.point)
    elif sources != nil:
      for rec in sources[].records(rdReceiver):
        for run in sources[].relationRuns(rec, rdReceiver):
          yield (run.fixed.line, run.fixed.point)

proc receiverRows(g, sources: ptr SurveyGeometry; preplot: ptr SurveyPreplot;
    ctx: JobContext): tuple[rows: seq[JobReceiverRow]; stopped: bool] {.gcsafe.} =
  ## One row per finite receiver line and point of `g`, index dropped. No O
  ## records in `g`: `templateSources` stays none. With O loaded it counts
  ## the union of the receiver's calls across indices, or 0 for an omitted receiver.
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
        let receiver = stationKey(key.line, key.point, 0)
        row.templateSources = some(int64(sources[].jobReceiverSources(receiver).len))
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

proc identityOf*(g: ptr SurveyGeometry; domain: RelationDomain): string =
  ## The content identity of `g`'s relation records of `domain` (X: `rdSource`, O:
  ## `rdReceiver`): the same records give the same identity whatever file holds
  ## them; "" when there are none.
  if g == nil or g[].relationCount(domain) == 0: return
  var h: Hash = 0
  var runs = 0
  for rec in g[].records(domain):
    for run in g[].relationRuns(rec, domain):
      inc runs
      h = h !& hash(run.fixed.line) !& hash(run.fixed.point) !& hash(run.stations)
      for i in 0 ..< run.stations:
        let st = run.station(i)
        h = h !& hash(st.line) !& hash(st.point)
  result = $runs & "-" & $cast[uint](!$h)

proc callsAt(g: ptr SurveyGeometry; domain: RelationDomain; line, point: float64):
    HashSet[(float64, float64)] =
  ## The stations the records of `domain` fixed at `line`, `point` call, index dropped.
  let key = stationKey(line, point, 0)
  for rec in g[].recordsAt(key, domain):
    for run in g[].relationRuns(rec, domain):
      if run.fixed.line == key.line and run.fixed.point == key.point:
        for i in 0 ..< run.stations:
          let st = run.station(i)
          if finitePair(st.line, st.point):
            let k = stationKey(st.line, st.point, 0)
            result.incl (k.line, k.point)

proc sideOf(old, now: ptr SurveyGeometry; domain: RelationDomain; ctx: JobContext):
    RelationSide =
  result.identity = identityOf(now, domain)
  if result.identity.len == 0 or old == nil or identityOf(old, domain) == result.identity:
    result.compared = old != nil
    return
  result.compared = true
  var fixedLost = initTable[(float64, float64), int64]()
  var calledLost = initTable[(float64, float64), int64]()
  var seen = initHashSet[(float64, float64)]()
  var n = 0
  for rec in old[].records(domain):
    for run in old[].relationRuns(rec, domain):
      inc n
      if n mod 256 == 0 and ctx.cancelled: return RelationSide()
      let k = stationKey(run.fixed.line, run.fixed.point, 0)
      if finitePair(k.line, k.point) and not seen.containsOrIncl((k.line, k.point)):
        let now = if now == nil: initHashSet[(float64, float64)]()
                  else: callsAt(now, domain, k.line, k.point)
        for called in callsAt(old, domain, k.line, k.point):
          if called notin now:
            inc fixedLost.mgetOrPut((k.line, k.point), 0)
            inc calledLost.mgetOrPut(called, 0)
  var fixed, called: seq[StationChange] = @[]
  for k, lost in fixedLost: fixed.add StationChange(line: k[0], point: k[1], removed: lost)
  for k, lost in calledLost: called.add StationChange(line: k[0], point: k[1], removed: lost)
  if domain == rdSource: (result.sources, result.receivers) = (fixed, called)
  else: (result.receivers, result.sources) = (fixed, called)

proc relationChangeOf*(old, now: ptr SurveyGeometry; ctx: JobContext): RelationChange =
  ## What an accepted survey `now` changes of the relation records `old` (nil: not in
  ## memory) on each side: its identity and, with both plans here, the calls each
  ## station lost (D438). A side `now` lacks is left as it is.
  RelationChange(x: sideOf(old, now, rdSource, ctx), o: sideOf(old, now, rdReceiver, ctx))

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

proc fillSurveySpec*(held: string): JobSpec =
  ## The job that writes the survey in memory into the job tables. It needs
  ## `held` (the records database) to itself, so a hold on that file keeps it queued.
  ## Survey writes for that database run in submission order.
  JobSpec(title: "Store the survey", lane: jlBackground, exclusive: @[held], auto: true,
    ordered: true, cancellable: false)

proc fillSurveyWork*(access: RecordsAccess; geo: ptr SurveyGeometry; keep: bool;
    to: Poster; preplot: ptr SurveyPreplot = nil; old: ptr SurveyGeometry = nil): JobWork =
  ## Builds the rows and counts from the retained `geo` in one request.
  ## With `keep`, a surviving station keeps a stored count when the fill supplies
  ## no O records. O records replace the counts, including zeros. Sends nothing
  ## when cancelled before the ask. A refusal is logged once.
  ## The caller keeps the geometries and preplot alive until the job ends. `old` is the
  ## survey last filled (nil: none this session): the stored counts' errors take what
  ## the new relation records change of it (`relationChangeOf`, D438).
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or geo == nil or access.isNone: return
    let sources = if geo[].relationCount(rdReceiver) > 0: geo else: nil
    let rows = receiverRows(geo, sources, preplot, ctx)
    if rows.stopped or ctx.cancelled: return
    let totals = templateOf(geo, ctx)
    if totals.stopped or ctx.cancelled: return
    var stations = none(SurveyPreplot)
    if preplot != nil:
      reportConflicts(preplot[], to, ctx)
      if ctx.cancelled: return
      stations = some(preplot[])
    let change = relationChangeOf(old, geo, ctx)
    if ctx.cancelled: return
    let answer = access.link.ask(jobRequest(access.store,
      replaceSurveyPayload(rows.rows, totals.totals, totals.hasTemplate, keep, stations,
        hasReceiverTemplate = sources != nil, relations = change)), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteSurvey(to, ctx.id, answer.why)

proc surveyClearSpec*(held: string): JobSpec =
  ## The job that empties the survey's job-table rows. It needs `held` (the
  ## records database) to itself, so a hold on that file keeps it queued.
  ## Survey writes for that database run in submission order.
  JobSpec(title: "Clear survey tables", lane: jlBackground, exclusive: @[held],
    auto: true, ordered: true, cancellable: false, userWrite: true)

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
