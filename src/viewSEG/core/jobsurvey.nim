## The job that fills the survey's job-table rows from a geometry already in
## memory, and the job that clears them.
##
## One fill writes the supplied R and S preplots, receiver results and template
## counts in one store transaction. A cancel before the request sends nothing.
## A refused ask is logged once, with the store's words, and not asked again.
## The shot log supplies the rows of `job_source`.

import std/[hashes, math, options, sets, tables, times]
import parseSEG
import processSEG/stack/binning
import inbox, jobs, log, relationcheck
import records/[foldread, jobqueries, storeprotocol, storethread]
from records/surveypoints import SurveyPointKey, surveyPointKey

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

proc placeBin(binning: Binning; sources, receivers: Table[(float64, float64), Coordinates];
    source, receiver: (float64, float64)): int =
  let s = sources.getOrDefault(source, Coordinates(x: NaN, y: NaN))
  let r = receivers.getOrDefault(receiver, Coordinates(x: NaN, y: NaN))
  if abs(s.x) < Inf and abs(s.y) < Inf and abs(r.x) < Inf and abs(r.y) < Inf:
    binning.binAt(s.x * 0.5 + r.x * 0.5, s.y * 0.5 + r.y * 0.5)
  else: -1

proc noteChanged(fromGeo, other: ptr SurveyGeometry; domain: RelationDomain; ctx: JobContext;
    binning: Binning; sources, receivers: Table[(float64, float64), Coordinates];
    into: var Table[(int, int), int64]): bool =
  ## Calls `fromGeo` makes and `other` does not, tallied by survey bin. True when cancelled.
  var seen = initHashSet[(float64, float64)]()
  var n = 0
  for rec in fromGeo[].records(domain):
    for run in fromGeo[].relationRuns(rec, domain):
      inc n
      if n mod 256 == 0 and ctx.cancelled: return true
      let k = stationKey(run.fixed.line, run.fixed.point, 0)
      if finitePair(k.line, k.point) and not seen.containsOrIncl((k.line, k.point)):
        let there = if other == nil: initHashSet[(float64, float64)]()
                    else: callsAt(other, domain, k.line, k.point)
        for called in callsAt(fromGeo, domain, k.line, k.point):
          if called notin there:
            let bin = if domain == rdSource:
              placeBin(binning, sources, receivers, (k.line, k.point), called)
            else: placeBin(binning, sources, receivers, called, (k.line, k.point))
            if bin >= 0:
              let loc = binning.location(bin)
              inc into.mgetOrPut((int(round(loc.inline)), int(round(loc.crossline))), 0)
  false

proc foldBinsOf(old, now: ptr SurveyGeometry; domain: RelationDomain; ctx: JobContext;
    binning: Binning; sources, receivers: Table[(float64, float64), Coordinates]): seq[FoldBin] =
  ## Bins of calls lost or gained on `domain`. Empty when the plans were not both here,
  ## or their content matches: a gained station is not a lost one.
  if old == nil or now == nil or binning.crosslines <= 0: return
  if identityOf(now, domain).len == 0 or identityOf(old, domain) == identityOf(now, domain):
    return
  var bins = initTable[(int, int), int64]()
  if noteChanged(old, now, domain, ctx, binning, sources, receivers, bins): return
  if noteChanged(now, old, domain, ctx, binning, sources, receivers, bins): return
  for k, n in bins: result.add FoldBin(inline: k[0], crossline: k[1], calls: n)

proc relationChangeOf*(old, now: ptr SurveyGeometry; ctx: JobContext; binning: Binning;
    sources, receivers: Table[(float64, float64), Coordinates]): RelationChange =
  ## `relationChangeOf` that also records the midpoint bin of each call lost or gained,
  ## when `binning` is the stored grid and the tables hold the stations' positions.
  ## A station that only gained a call stays off `sources` and `receivers`.
  result = relationChangeOf(old, now, ctx)
  if binning.crosslines <= 0: return
  result.x.foldBins = foldBinsOf(old, now, rdSource, ctx, binning, sources, receivers)
  result.o.foldBins = foldBinsOf(old, now, rdReceiver, ctx, binning, sources, receivers)

proc noteSurvey(to: Poster; job: JobId; text: string) =
  if text.len == 0: return
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(),
    severity: sevError, source: "survey", text: text))

proc reportConflicts(preplot: SurveyPreplot; to: Poster; ctx: JobContext) =
  for kind in preplot.supplied:
    var first = initTable[(string, SurveyPointKey), int]()
    let file = if kind == ppReceiver: "R" else: "S"
    for i, row in preplot.stations[kind]:
      if i mod 256 == 0 and ctx.cancelled: return
      let point = row.surveyPoint
      let key = surveyPointKey(point)
      let j = first.mgetOrPut((row.fileName, key), i)
      if j != i:
        let kept = preplot.stations[kind][j].surveyPoint
        let keptPosition = (kept.easting, kept.northing, kept.elevation)
        let position = (point.easting, point.northing, point.elevation)
        if position != keptPosition:
          let firstRow = if kept.n > 0: kept.n else: j + 1
          let otherRow = if point.n > 0: point.n else: i + 1
          to.post Msg(job: ctx.id, kind: mkLog, entry: LogEntry(time: getTime(),
            severity: sevWarning, source: "survey", text: file & " station " & key.line &
            "/" & key.point & " has conflicting positions in station rows " & $firstRow &
            " and " & $otherRow & ". Kept " & $keptPosition & "; skipped " & $position & "."))

proc fillSurveySpec*(held: string): JobSpec =
  ## The job that writes the survey in memory into the job tables. It needs
  ## `held` (the records database) to itself, so a hold on that file keeps it queued.
  ## Survey writes for that database run in submission order.
  JobSpec(title: "Store the survey", lane: jlBackground, exclusive: @[held], auto: true,
    ordered: true, cancellable: false)

proc storedGrid(access: RecordsAccess): tuple[id: int64; binning: Binning] =
  ## The job's stored grid, or id 0 when the store has none or does not answer.
  if access.isNone: return
  let answer = access.link.ask(foldTileRequest(access.store,
    FoldTileAsk(countedGrid: true, limit: 1)), jobAskMs)
  if answer.kind != akOk: return
  let g = answer.foldPage.grid
  if g.id <= 0 or g.inlines <= 0 or g.crosslines <= 0 or g.binAlong <= 0 or
      g.binAcross <= 0: return
  result.id = g.id
  result.binning = gridBinning(g.x0, g.y0, g.azimuthDeg, crosslineSpacing = g.binAlong,
    inlineSpacing = g.binAcross, inlines = g.inlines, crosslines = g.crosslines,
    firstInline = g.firstInline, firstCrossline = g.firstCrossline)

proc putStation(into: var Table[(float64, float64), Coordinates]; row: PreplotStation) =
  if row.easting.isNone or row.northing.isNone: return
  let (x, y) = (row.easting.get, row.northing.get)
  if x != x or y != y or abs(x) >= Inf or abs(y) >= Inf: return
  let k = stationKey(row.line, row.point, 0)
  let key = (k.line, k.point)
  if key notin into: into[key] = Coordinates(x: x, y: y)

proc positionsOf(preplot: ptr SurveyPreplot):
    tuple[sources, receivers: Table[(float64, float64), Coordinates]] =
  ## Preplot stations, index dropped, first listed kept. Nil: empty tables.
  result.sources = initTable[(float64, float64), Coordinates]()
  result.receivers = initTable[(float64, float64), Coordinates]()
  if preplot == nil: return
  for row in preplot.stations[ppSource]: result.sources.putStation(row)
  for row in preplot.stations[ppReceiver]: result.receivers.putStation(row)

proc fillSurveyWork*(access: RecordsAccess; geo: ptr SurveyGeometry; keep: bool;
    to: Poster; preplot: ptr SurveyPreplot = nil; old: ptr SurveyGeometry = nil): JobWork {.jobMaker.} =
  ## Builds the rows and counts from the retained `geo` in one request.
  ## With `keep`, a surviving station keeps a stored count when the fill supplies
  ## no O records. O records replace the counts, including zeros. Sends nothing
  ## when cancelled before the ask. A refusal is logged once.
  ## The caller keeps the geometries and preplot alive until the job ends. `old` is the
  ## survey last filled (nil: none this session): the stored counts' errors take what
  ## the new relation records change of it (`relationChangeOf`, D438), and a call lost
  ## or gained charges its bin when the stored grid and the preplot positions are known.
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
    let g = storedGrid(access)
    let pos = positionsOf(preplot)
    let change = relationChangeOf(old, geo, ctx, g.binning, pos.sources, pos.receivers)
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

proc surveyClearWork*(access: RecordsAccess; to: Poster): JobWork {.jobMaker.} =
  ## Asks one `clearSurveyRows` of `access.store`. Sends nothing when cancelled
  ## before the ask. A refusal is logged once and not asked again. Does not
  ## read a file, and does not delete a shot-log row.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled or access.isNone: return
    let answer = access.link.ask(
      jobRequest(access.store, clearSurveyPayload()), jobAskMs)
    if ctx.cancelled: return
    if answer.kind != akOk: noteSurvey(to, ctx.id, answer.why)
