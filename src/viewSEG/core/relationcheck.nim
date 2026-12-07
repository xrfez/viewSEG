## The one rule for checking a shot or a receiver gather against the survey's
## relation records (X: a shot's receivers, `rdSource`; O: a receiver's shots,
## `rdReceiver`, loaded or made from the X records), used by the Missing traces
## report, the Records window and the record shown.
##
## A shot is checked against the X records at its source station, a receiver
## gather against the O records at its receiver station (`relationside` tells
## which a gather is, from its stations). The record number in an X or O record
## and a file's FFID are never used to find or choose a relation record, not as
## a fallback or a tie-breaker: a gather that cannot be matched by station is
## unmatched, with the reason in words.
##
## - Several X records at one source (a reshoot): each distinct template is
##   checked, the one that shares the most stations with the data wins, then the
##   one that lacks the fewest; a tie between different templates is unmatched
##   (`bestOfSeveral`).
## - A receiver with several O records: their union is the template
##   (`calledSources`), found by `receiverRecords`; where the survey has the
##   receiver's point at several indices the data's index must say which.
## - A project's receiver plan uses every O range at the receiver's line and
##   point, across all indices (`jobReceiverRuns`). Job shot calls use the
##   same X record choice as Missing and require station matching.

import std/[algorithm, math, sets, tables]
import parseSEG
import processSEG/qc/record
import processSEG/survey/relwalk
import components, jobs, mapkinds, relationside

export relationside

const
  NoReceiverStation* = "no receiver station in the trace headers: it could only be " &
    "matched to the survey by its record number, which is not trusted"
  NoSourceStation* = "no source station in the trace headers: the sources this receiver " &
    "recorded cannot be told"
  NoXRecords* = "the survey has no X records"
  NoORecord* = "no O record matches this receiver"
  UnknownIndex* = "the trace headers give no receiver index (0) and the survey has this " &
    "point at several indices"

func indexNamesNone*(side: string; index: int16; indices: openArray[int16]): string =
  ## Why a gather is unmatched when its headers give its station (`side`: "source",
  ## "receiver") an `index` that is none of the `indices` the survey has the point at.
  var sorted = @indices
  sorted.sort
  result = "the trace headers give " & side & " index " & $index &
    " and the survey has this point at indices "
  for i, x in sorted:
    if i > 0: result.add(if i == sorted.high: " and " else: ", ")
    result.add $x
  result.add " only: the index names " & (if sorted.len == 2: "neither" else: "none of them")

func wholeRecord*(f: float64): int64 =
  ## The record number `f`, or −1 when it is not a whole number.
  if f == f and abs(f) < 9e18 and float64(int64(f)) == f: int64(f) else: -1

func fieldId*(c: RecordCompleteness): int64 =
  ## The header record number, or −1 when it is not a whole number.
  wholeRecord(c.fieldRecord)

func unmatchedWhy*(c: RecordCompleteness): string =
  ## Why a shot record could not be checked against an X record; "" when it
  ## can. A record is never matched to the survey by its record number alone:
  ## without the source station in the trace headers it is not checked.
  if not c.hasSource:
    "no source station in the trace headers: it could only be matched to the survey by " &
      "its record number, which is not trusted"
  elif c.recordMatch == rmFieldRecord and c.sourceMismatch:
    "the record's source station has no X record; X record " & $c.xpsRecord &
      ", matched by file number alone, belongs to another source"
  elif c.xpsRecord < 0: "no X record matches this source"
  else: ""

func templateStations*(g: SurveyGeometry; record: int64): seq[StationKey] =
  ## The entries the relation record `record` calls for, one for each channel
  ## relation (`addGather` counts the stations in them).
  for (_, rel) in g.channelRelations(record): result.add rel.receiver

const SeveralFit* = "several survey records at this source station fit equally: the " &
  "record number alone would decide, and it is not trusted"

proc byPoint(g: SurveyGeometry; rows: TraceRows; c: var RecordCompleteness) =
  ## Recounts `c` (a shot's check, traces matched by station) with a station as its line
  ## and point, the index never telling two apart: a receiver point the X record calls (at
  ## any index) is present when a seismic trace of the data is at it (at any index), else
  ## missing; a point a live trace holds that the record lists at no index is unlisted; a
  ## point with two traces of one component is recorded twice. `c.missingStations` keeps the
  ## record's entries of the missing points.
  var have = initHashSet[(float64, float64)]() # the points of the data's seismic traces
  var live = initHashSet[(float64, float64)]() # those of its live traces
  var seen = initHashSet[((float64, float64), uint8)]()
  var twice = initHashSet[(float64, float64)]()
  for i in 0 ..< rows.len:
    let k = rows.keysAt(i)
    if k.isSeismic and hasStation(k.rcvLine, k.rcvPoint):
      let st = stationKey(k.rcvLine, k.rcvPoint, 0)
      let at = (st.line, st.point)
      have.incl at
      if k.status != tsDead: live.incl at
      if seen.containsOrIncl((at, componentOf(k))): twice.incl at
  var planned = initHashSet[(float64, float64)]()
  var lost = initHashSet[(float64, float64)]()
  for st in g.templateStations(c.xpsRecord):
    let at = (st.line, st.point)
    if not planned.containsOrIncl(at) and at notin have: lost.incl at
  var lostStations: seq[StationKey] = @[]
  for st in c.missingStations:
    if (st.line, st.point) in lost: lostStations.add st
  var unlisted = 0
  for at in live:
    if at notin planned: inc unlisted
  c.expected = planned.len
  c.missing = lost.len
  c.present = c.expected - c.missing
  c.missingStations = lostStations
  c.unlisted = unlisted
  c.duplicates = twice.len

proc templateOf*(g: SurveyGeometry; record: int64; byChannel: bool):
    HashSet[tuple[channel: int64; station: StationKey]] =
  ## What X record `record` calls for, as compared between records: its
  ## stations (line and point: the index never tells two apart), and their channels when
  ## traces are matched by channel.
  result = initHashSet[tuple[channel: int64; station: StationKey]]()
  for (channel, rel) in g.channelRelations(record):
    result.incl (channel: (if byChannel: int64(channel) else: 0'i64),
      station: stationKey(rel.receiver.line, rel.receiver.point, 0))

proc bestOfSeveral*[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows;
    first: RecordCompleteness; ctx: C; traceMatch = tmAuto):
    tuple[c: RecordCompleteness; why: string] =
  ## The shot `rows` checked against each X record at its source station
  ## (`first.candidates`, more than one), the record number left out: the one
  ## whose template shares the most stations with the data, and of those the one
  ## that lacks the fewest, a station being its line and point (`byPoint`) when traces
  ## are matched by station. Records with the same template (a reshoot of one
  ## patch) are checked once. A tie on both between different templates is
  ## `why` (`SeveralFit`).
  var keys = newSeq[TraceKeys](rows.len)
  for i in 0 ..< keys.len: keys[i] = rows.keysAt(i)
  let counts = newSeq[int](keys.len)
  let byChannel = first.traceMatch == tmChannel
  var templates: seq[HashSet[tuple[channel: int64; station: StationKey]]] = @[]
  var tied = false
  result = (c: first, why: SeveralFit)
  var best = (present: -1, missing: 0)
  for record in first.candidates:
    ctx.checkCancelled()
    let calls = g.templateOf(record, byChannel)
    if calls notin templates:
      templates.add calls
      # The number put in the keys only makes the library check that one record.
      for k in keys.mitems: k.record = float64(record)
      let view = rowsOf(keys, counts)
      var c = g.recordCompleteness(view, rmSourceStation, traceMatch)
      if c.traceMatch == tmStation and c.xpsRecord == record: g.byPoint(view, c)
      if c.present > best.present or (c.present == best.present and c.missing < best.missing):
        c.fieldRecord = first.fieldRecord
        (best, tied, result.c) = ((present: c.present, missing: c.missing), false, c)
      elif c.present == best.present and c.missing == best.missing:
        tied = true
  result.why = if tied: SeveralFit else: ""

proc fixedIndices(g: SurveyGeometry; records: openArray[int64]; domain: RelationDomain):
    seq[int16] =
  ## The indices (0 read as 1) the fixed station of the relation `records` of `domain` (an
  ## X record's source, an O record's receiver) has, each once.
  for rec in records:
    for run in g.relationRuns(rec, domain):
      let i = if run.fixed.index == 0: 1'i16 else: run.fixed.index
      if i notin result: result.add i
      break

proc shotCheckInGeometry[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows;
    ctx: C; traceMatch: TraceMatch): tuple[c: RecordCompleteness; why: string] =
  if g.relationCount(rdSource) == 0:
    result.c.xpsRecord = -1
    result.why = NoXRecords
    return
  var view = rows
  result.c = g.recordCompleteness(view, rmAuto, traceMatch)
  var keys: seq[TraceKeys] = @[]
  var counts: seq[int] = @[]
  let src = result.c.source
  if result.c.hasSource and src.index != 0 and result.c.candidates.len == 0:
    let all = g.recordsAt(stationKey(src.line, src.point, 0))
    let indices = g.fixedIndices(all, rdSource)
    if indices.len > 1:
      # The point is at several indices, and the headers' is none of them.
      result.why = indexNamesNone("source", src.index, indices)
      return
    if indices.len == 1:
      # The X records at the source's point are at another index, and only there: theirs.
      keys = newSeq[TraceKeys](rows.len)
      for i in 0 ..< keys.len:
        keys[i] = rows.keysAt(i)
        if keys[i].status != tsAuxiliary: keys[i].srcIndex = 0 # (0: any index)
      counts = newSeq[int](keys.len)
      view = rowsOf(keys, counts)
      result.c = g.recordCompleteness(view, rmAuto, traceMatch)
      result.c.source = src
  if result.c.recordMatch == rmSourceStation and result.c.candidates.len > 1:
    # Several X records at this source: the data decides, never the record number.
    (result.c, result.why) = g.bestOfSeveral(view, result.c, ctx, traceMatch)
  elif result.c.traceMatch == tmStation and unmatchedWhy(result.c).len == 0:
    g.byPoint(view, result.c) # (`bestOfSeveral` counted each record so)
  if result.why.len == 0: result.why = unmatchedWhy(result.c)

type
  JobCallStations* = HashSet[(float64, float64)] ## Called line and point pairs.
  JobShotCalls* = object        ## The selected X record or the reason it cannot supply job calls.
    record*: int64 = -1         ## X record number, or -1 when no job calls are established.
    receivers*: JobCallStations ## Distinct receiver line and point pairs called by the source.
    why*: string                ## Empty on success.
    channelOnly*: bool          ## The X record was matched by channel.

func lists*(calls: JobCallStations; line, point: float64): bool =
  ## Whether the calls include this station, using the survey's station precision.
  let st = stationKey(line, point, 0)
  (st.line, st.point) in calls

proc sharesXRecord(g: SurveyGeometry; records: openArray[int64]): bool =
  for record in records:
    var fixed: StationKey
    var haveFixed = false
    for run in g.relationRuns(record):
      if haveFixed and run.fixed != fixed: return true
      (fixed, haveFixed) = (run.fixed, true)

proc sourceGeometry(g: SurveyGeometry; records: openArray[int64]):
    tuple[geometry: SurveyGeometry; originalNumbers: seq[int64]] =
  # Give each source's X record its own number for the existing completeness check.
  # A shared channel is then owned by the earlier run of that source.
  var numbers: Table[(int64, StationKey), int64]
  var relations: seq[SpsRelation] = @[]
  for record in records:
    if record >= 0:
      for run in g.relationRuns(record):
        let number = numbers.mgetOrPut((record, run.fixed), int64(result.originalNumbers.len))
        if number == int64(result.originalNumbers.len): result.originalNumbers.add record
        relations.add SpsRelation(fieldRecord: number, recordIncrement: 1,
          srcLine: run.fixed.line, srcPoint: run.fixed.point, srcIndex: int(run.fixed.index),
          fromChannel: run.fromChannel, toChannel: run.toChannel - int64(run.components - 1),
          channelIncrement: int(run.channelStep), rcvLine: run.line,
          fromReceiver: run.firstPoint, toReceiver: run.lastPoint, rcvIndex: int(run.index))
  result.geometry.multiComponent = g.multiComponent
  result.geometry.addSps(SpsFile(relations: move(relations)))

proc firstListedSpreads*(g: SurveyGeometry): Table[(float64, float64), int64] =
  ## The lowest field-record number at each source line and point of `g`.
  ## `records` lists a station's records ascending and does not expose file
  ## order, so this is the first listed when the file is in record order (a
  ## merged file is: each file's records numbered on after the ones before).
  for record in g.records(rdSource):
    for run in g.relationRuns(record):
      let src = (run.fixed.line, run.fixed.point)
      if src notin result: result[src] = record

proc hasSeveralSpreads(g: SurveyGeometry): bool =
  var seen = initTable[(float64, float64), int64]()
  for record in g.records(rdSource):
    for run in g.relationRuns(record):
      let src = (run.fixed.line, run.fixed.point)
      if src in seen and seen[src] != record: return true
      if src notin seen: seen[src] = record

proc listedSourceGeometry(g: SurveyGeometry): SurveyGeometry =
  ## X relations reduced to each source's first-listed spread. A number several
  ## sources share is one record for each, so a channel both list stays each one's.
  let first = g.firstListedSpreads()
  var numbers: Table[(int64, StationKey), int64]
  var relations: seq[SpsRelation] = @[]
  var next = 0'i64
  for record in g.records(rdSource):
    if record >= 0:
      for run in g.relationRuns(record):
        let src = (run.fixed.line, run.fixed.point)
        if src in first and first[src] != record: continue
        let number = numbers.mgetOrPut((record, run.fixed), next)
        if number == next: inc next
        relations.add SpsRelation(fieldRecord: number, recordIncrement: 1,
          srcLine: run.fixed.line, srcPoint: run.fixed.point, srcIndex: int(run.fixed.index),
          fromChannel: run.fromChannel, toChannel: run.toChannel - int64(run.components - 1),
          channelIncrement: int(run.channelStep), rcvLine: run.line,
          fromReceiver: run.firstPoint, toReceiver: run.lastPoint, rcvIndex: int(run.index))
  result.multiComponent = g.multiComponent
  result.addSps(SpsFile(relations: move(relations)))

proc receiverRelationsBySource*(g: SurveyGeometry; firstGather = 1'i64; recordType = 'O'):
    seq[SpsRelation] =
  ## parseSEG's `receiverRelations` of `g`. A source listed with several spreads
  ## contributes only its first-listed one (the lowest field-record number at
  ## its line and point): there is no recorded data here to choose a better fit
  ## (D446). An X record number that several sources share is read as one record
  ## for each source, so a channel both list is each one's. Where every source
  ## has one spread and no number is shared, the library's own result.
  if g.hasSeveralSpreads():
    result = g.listedSourceGeometry().receiverRelations(firstGather, recordType)
  else:
    var records: seq[int64] = @[]
    for rec in g.records(rdSource): records.add rec
    if g.sharesXRecord(records):
      result = g.sourceGeometry(records).geometry.receiverRelations(firstGather, recordType)
    else:
      result = g.receiverRelations(firstGather, recordType)

proc checkShot[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows; ctx: C;
    traceMatch: TraceMatch; entries: var seq[StationKey]):
    tuple[c: RecordCompleteness; why: string] =
  template check(geometry: SurveyGeometry) =
    result = geometry.shotCheckInGeometry(rows, ctx, traceMatch)
    if result.why.len == 0: entries = geometry.templateStations(result.c.xpsRecord)
  for i in 0 ..< rows.len:
    let k = rows.keysAt(i)
    if k.isSeismic and hasStation(k.srcLine, k.srcPoint):
      let source = stationKey(k.srcLine, k.srcPoint, k.srcIndex)
      var records = g.recordsAt(source)
      if records.len == 0: records = g.recordsAt(stationKey(source.line, source.point, 0))
      if g.sharesXRecord(records):
        let scoped = g.sourceGeometry(records)
        check(scoped.geometry)
        for record in result.c.candidates.mitems:
          record = scoped.originalNumbers[int(record)]
        if result.c.xpsRecord >= 0:
          result.c.xpsRecord = scoped.originalNumbers[int(result.c.xpsRecord)]
          result.c.recordMismatch = not result.c.fieldRecord.isNaN and
            result.c.fieldRecord != float64(result.c.xpsRecord)
        return
      break
  check(g)

proc shotCheck*[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows; ctx: C;
    traceMatch = tmAuto): tuple[c: RecordCompleteness; why: string] =
  ## The shot `rows` checked against its X record, found by its source station
  ## alone (`recordCompleteness`; one record's result when the station has
  ## one, `bestOfSeveral` when it has several), a station being its line and point
  ## (`byPoint`) when traces are matched by station. `why` is not empty when the
  ## shot is unmatched: the reason in words, and `c` is not a basis for a check.
  ## A match the library made by the FFID (a source with no X record, or no
  ## source in the headers) is refused by `unmatchedWhy`. The source is its line and
  ## point too: its index tells X records apart only where the survey has the point at
  ## several source indices.
  ## If an X number is reused, only runs at the selected source supply calls.
  var unused: seq[StationKey] = @[]
  result = g.checkShot(rows, ctx, traceMatch, unused)

proc shotCheck*[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows; ctx: C;
    entries: var seq[StationKey]; traceMatch = tmAuto):
    tuple[c: RecordCompleteness; why: string] =
  ## Check the shot and replace `entries` with what the winning X record calls for at the
  ## shot's source, one entry for each channel relation (`templateStations`): the
  ## receivers chosen for the shot, never looked up again by the record number, which
  ## another source's X record may share (D446). Empty when the shot is unmatched.
  entries.setLen 0
  result = g.checkShot(rows, ctx, traceMatch, entries)

proc shotCheck*[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows; ctx: C;
    calls: var JobCallStations; traceMatch = tmAuto): tuple[c: RecordCompleteness; why: string] =
  ## Check the shot and replace `calls` with the winning X channel relations' receiver
  ## stations. An unmatched or channel-only check leaves the call set empty.
  calls.clear()
  var entries: seq[StationKey] = @[]
  result = g.checkShot(rows, ctx, traceMatch, entries)
  if result.why.len == 0 and result.c.traceMatch == tmStation:
    for st in entries: calls.incl (st.line, st.point)

proc jobShotCalls*[C: JobContext | ItemContext](g: SurveyGeometry; rows: TraceRows;
    ctx: C; traceMatch = tmAuto): JobShotCalls =
  ## Resolve a shot's call set using Missing's X selection and station matching.
  ## The failure reason is available even when the survey check matched by channel.
  result = JobShotCalls(record: -1)
  let checked = g.shotCheck(rows, ctx, result.receivers, traceMatch)
  if checked.why.len > 0:
    result.why = checked.why
  elif checked.c.traceMatch != tmStation:
    result.why = "the traces are matched by channel and their receiver stations cannot be told"
    result.channelOnly = true
  else:
    result.record = checked.c.xpsRecord

iterator jobReceiverRuns*(g: SurveyGeometry; receiver: StationKey): RelationRun =
  ## All O ranges for this receiver's line and point, across records and indices.
  ## Accepts loaded or derived O geometry. The ranges can be walked against a shot-log index.
  let key = stationKey(receiver.line, receiver.point, 0)
  for record in g.recordsAt(key, rdReceiver):
    for run in g.relationRuns(record, rdReceiver):
      if run.fixed.line == key.line and run.fixed.point == key.point:
        yield run

proc jobReceiverSources*(g: SurveyGeometry; receiver: StationKey): JobCallStations =
  ## The receiver plan's distinct source line and point pairs. Overlapping ranges
  ## and source indices at one point contribute one station.
  for run in g.jobReceiverRuns(receiver):
    for i in 0 ..< run.stations:
      let st = run.station(i)
      if abs(st.line) < Inf and abs(st.point) < Inf:
        result.incl (st.line, st.point)

type ORecord* = tuple[index: int16; sources: seq[StationKey]]

func samePoint(a, b: StationKey): bool {.inline.} =
  ## Whether `a` and `b` are one station by line and point (keyed as parseSEG keys them).
  let (x, y) = (stationKey(a.line, a.point, 0), stationKey(b.line, b.point, 0))
  x.line == y.line and x.point == y.point

proc oRecordsAt*(g: SurveyGeometry; station: StationKey): seq[ORecord] =
  ## The O records of the receiver at `station`'s line and point, at any index,
  ## when they are stored as source-domain records (the receiver as the record's
  ## source, the sources as its receivers: the Missing traces report's form): the
  ## receiver index each is for (0 read as 1) and the sources it calls for.
  ## Only the relations of the receiver itself: another receiver's O record may share the
  ## number (D446).
  for rec in g.recordsAt(station):
    var r: ORecord = (index: -1'i16, sources: @[])
    for (_, rel) in g.channelRelations(rec):
      if rel.source.samePoint(station):
        if r.index < 0: r.index = (if rel.source.index == 0: 1'i16 else: rel.source.index)
        r.sources.add rel.receiver
    if r.index >= 0: result.add r

func calledSources*(records: openArray[ORecord]): seq[StationKey] =
  ## The sources every one of `records` calls for, each once: several O
  ## records of one receiver are one template.
  var listed = initHashSet[StationKey]()
  for rec in records:
    for s in rec.sources:
      if not listed.containsOrIncl(s): result.add s

func namesSource*(keys: openArray[TraceKeys]; traces: Slice[int]): bool =
  ## Whether the headers of `traces` name a source station (a trace that is not
  ## auxiliary): a receiver gather with none cannot be told what it recorded.
  for t in traces:
    if keys[t].status != tsAuxiliary and hasStation(keys[t].srcLine, keys[t].srcPoint):
      return true

proc calledOf*(g: SurveyGeometry; records: openArray[int64]; at: StationKey):
    seq[StationKey] =
  ## The sources the O `records` (`rdReceiver`) call for together, each station
  ## once: a station is its line and point, as the Missing traces report counts it, so
  ## a point called at two indices is one station (the first entry's). The template of a
  ## receiver; the Records window, the shown record and the box all count these. Only the
  ## runs of the receiver `at` (by line and point) count: another receiver's O record may
  ## share the number (D446).
  var listed = initHashSet[(float64, float64)]()
  for record in records:
    for run in g.relationRuns(record, rdReceiver):
      if run.fixed.samePoint(at):
        for i in 0 ..< run.stations:
          let st = run.station(i)
          if not listed.containsOrIncl((st.line, st.point)): result.add st

proc gatherReceiver*(keys: openArray[TraceKeys]; traces: Slice[int]):
    tuple[found: bool; station: StationKey] =
  ## The receiver station (line, point and index) of the first seismic trace of
  ## `traces` whose headers name one.
  for t in traces:
    let k = keys[t]
    if not result.found and k.isSeismic and hasStation(k.rcvLine, k.rcvPoint):
      result = (true, stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex))

proc receiverRecords*(g: SurveyGeometry; rcv: StationKey):
    tuple[records: seq[int64]; why: string] =
  ## The O records (`rdReceiver`) of receiver `rcv`, by its station alone: all
  ## of them, their union being the template. A station is its line and point: its index
  ## tells the records apart only where the survey has the point at several receiver
  ## indices; there the records of `rcv`'s index are the receiver's, and where `rcv` names
  ## none (0) they are not told, and `why` says so. `why` is empty when they are.
  let all = g.recordsAt(stationKey(rcv.line, rcv.point, 0), rdReceiver)
  let indices = g.fixedIndices(all, rdReceiver)
  if all.len == 0:
    result.why = NoORecord
  elif indices.len <= 1:
    result.records = all
  elif rcv.index == 0:
    result.why = UnknownIndex
  else:
    for rec in all:
      if g.fixedIndices([rec], rdReceiver) == @[rcv.index]: result.records.add rec
    if result.records.len == 0: result.why = indexNamesNone("receiver", rcv.index, indices)

type Plan* = Table[(float64, float64), set[int16]]
  ## the stations a record plans, by line and point: their indices

func lists*(p: Plan; line, point: float64): bool =
  ## Whether the plan lists the station of a trace: a station is its line and point, as
  ## the Missing traces report counts it; the index is not part of it.
  (line, point) in p

proc plannedOf*(g: SurveyGeometry; records: openArray[int64]; domain: RelationDomain;
    at: StationKey): Plan =
  ## What `records` plan together (several O records of one receiver: their union) for the
  ## record's fixed station `at` (an X record's source, an O record's receiver), by line and
  ## point: another station's relations may share the number (D446).
  for record in records:
    for run in g.relationRuns(record, domain):
      if run.fixed.samePoint(at):
        for i in 0 ..< run.stations:
          let st = run.station(i)
          result.mgetOrPut((st.line, st.point), {}).incl st.index

func recordsWords(records: openArray[int64]): string =
  for i, r in records:
    if i > 0: result.add ", "
    result.add $r

proc placeTraces*(hits: var array[MapFilter, FilterHits]; keys: openArray[TraceKeys];
    base: int; traces: Slice[int]; g: SurveyGeometry; records: openArray[int64];
    domain: RelationDomain; at: StationKey; plan: Plan | JobCallStations) =
  ## The record's (`traces` of `keys`; trace 0 survey-wide `base`) traces at
  ## stations the relation `records` of `domain` (one X record; the O records of
  ## one receiver, their union) do not plan
  ## (`mfUnlisted`) and recorded twice (`mfDuplicate`), placed by their
  ## receiver (a shot) or source (a receiver gather) station, a station being its line
  ## and point (the index never tells two apart), keyed as
  ## parseSEG keys stations (to 1/100: a SEG-D station decoded from a binary
  ## fraction is the survey file's). For a receiver gather also the counts,
  ## and the stations planned it lacks (`mfMissing`); a shot's are
  ## `shotCheck`'s, set before. Pass the resolved membership as `plan`. `at` is the
  ## record's fixed station (the shot's source, the gather's receiver).
  var seen: Table[((float64, float64), uint8), int] # station and component: first trace
  var have: HashSet[(float64, float64)] # the sources heard, by line and point
  var dupStations: HashSet[(float64, float64)]
  var firsts: HashSet[int] # the first trace of each key recorded twice, listed
  for t in traces:
    let k = keys[t]
    if k.isSeismic:
      let (line, point) = if domain == rdSource: (k.rcvLine, k.rcvPoint)
                          else: (k.srcLine, k.srcPoint)
      if hasStation(line, point):
        let st = stationKey(line, point, 0)
        have.incl (st.line, st.point)
        if not plan.lists(st.line, st.point) and k.status != tsDead:
          hits[mfUnlisted].traces.add base + t
        let key = ((st.line, st.point), componentOf(k))
        if key in seen:
          dupStations.incl (st.line, st.point)
          if not firsts.containsOrIncl(seen[key]):
            hits[mfDuplicate].traces.add base + seen[key]
          hits[mfDuplicate].traces.add base + t
        else: seen[key] = t
  if domain == rdReceiver:
    # Counted here: the O records' sources the gather lacks, by line and point as the
    # Missing traces report counts them (`calledOf`).
    var unlisted: HashSet[(float64, float64)]
    let called = g.calledOf(records, at)
    for st in called:
      if (st.line, st.point) notin have: hits[mfMissing].stations.add st
    for t in hits[mfUnlisted].traces:
      let k = keys[t - base]
      let st = stationKey(k.srcLine, k.srcPoint, 0)
      unlisted.incl (st.line, st.point)
    hits[mfMissing].count = hits[mfMissing].stations.len
    let which = (if records.len == 1: "O record " else: "O records ") & recordsWords(records)
    hits[mfMissing].note = "shots of the " & $called.len & " " & which & " plans"
    hits[mfUnlisted].count = unlisted.len
    hits[mfUnlisted].note = "sources of its traces that " & which & " does not list"
    hits[mfDuplicate].count = dupStations.len
    hits[mfDuplicate].note = "sources with two traces of one component"

proc placeTraces*(hits: var array[MapFilter, FilterHits]; keys: openArray[TraceKeys];
    base: int; traces: Slice[int]; g: SurveyGeometry; records: openArray[int64];
    domain: RelationDomain; at: StationKey) =
  ## Place findings against the stations the given relation records list for their fixed
  ## station `at`.
  hits.placeTraces(keys, base, traces, g, records, domain, at,
    g.plannedOf(records, domain, at))

proc placeTraces*(hits: var array[MapFilter, FilterHits]; keys: openArray[TraceKeys];
    base: int; traces: Slice[int]; g: SurveyGeometry; record: int64; domain: RelationDomain;
    at: StationKey) =
  ## `placeTraces` for one relation record.
  hits.placeTraces(keys, base, traces, g, [record], domain, at)
