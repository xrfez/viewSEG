## In-memory R/S contributions from one recording. The scan supplies the
## effective gather kind, joined trace keys and measurements in file order.
## Rows are keyed within a pinned shot log and receiver roster. Presence uses
## shot/receiver pairs; trace quality also distinguishes the component.

import std/[math, options, sets, tables]
import parseSEG
import processSEG/qc/amplitude
import ../[components, jobrows, qualityreport, relationcheck, shotfollow, shotlog]

type
  JobTraceObservation* = object ## One trace with reliable keys from an open recording.
    keys*: TraceKeys
    shot*: ShotQuery            ## For a sliced receiver gather, use queryOfTrace on the joined keys.
    flags*: set[AmplitudeFlag]
    rms*: Option[float64]       ## Linear RMS in the measured units, absent without a measurement.
    killed*, decodeFailed*: bool
    noisyTested*, noisy*, weakTested*, weak*: bool

  JobTraceCounts* = object ## Measured trace totals for all or one named component.
    traces*, unusable*: int64
    nonKilled*: int64      ## Physical keys with at least one copy after trace-specific kills.
    faults*: array[Finding, int64]
    rmsSum*: float64
    rmsCount*: int64
    noisyTested*, noisy*, weakTested*, weak*: int64
    missingComponents*: int64

  JobCountRow* = object ## Called and present stations, with their trace totals.
    expected*, loaded*: int64
    all*: JobTraceCounts
    components*: array[ckHydrophone .. ckCrossline, JobTraceCounts]

  JobCountIssue* = enum ## What was excluded, or why two trace copies competed.
    jciUnmatched, jciUnplaced, jciUnlisted, jciDuplicate

  JobCountRows* = object                           ## A file's measured rows and diagnostic counts.
    path*: string
    sources*: Table[int, JobCountRow]              ## Zero-based row in the pinned shot log.
    receivers*: Table[StationKey, JobCountRow]     ## Rounded line and point, index zero.
    ownedSources*: HashSet[int]                    ## Matched shot gathers, including measured zero.
    ownedReceivers*: HashSet[StationKey]           ## Matched sliced receiver gathers.
    issues*: Table[(JobCountIssue, string), int64] ## Counts by category and reason.

  JobCountPlan* = object ## Pinned log index and roster, reusable for a file selection.
    index: ShotIndex
    shots: seq[ShotState]
    receivers: HashSet[StationKey]

  ShotState = object
    valid, timed: bool
    station: StationKey

  StationPair = tuple[shot: int, receiver: StationKey]
  TraceIdentity = tuple[pair: StationPair, component: int]

  Measurement = object
    kind: ComponentKind
    killed, nonKilled, unusable: bool
    faults: set[Finding]
    rms: Option[float64]
    noisyTested, noisy, weakTested, weak: bool

  JobCountBuild* = object            ## One file's temporary calls and deduplicated observations.
    rows: JobCountRows
    called: Table[StationPair, bool] # Whether a called pair was seen.
    unlisted: HashSet[StationPair]
    traces: OrderedTable[TraceIdentity, Measurement]

func placed(station: StationKey): bool =
  hasStation(station.line, station.point)

proc initJobCountPlan*(log: ShotView; receivers: openArray[StationKey];
    hasStatusColumn: bool): JobCountPlan =
  ## Snapshot the timed log and imported R membership. Indices on R collapse
  ## to one station. The station roster may come from an imported preplot.
  result.index = buildShotIndex(log)
  for shot in log.rows:
    let station = stationKey(shot.sourceLine, shot.shotPoint, 0)
    result.shots.add ShotState(valid: shotValid(shot.status, hasStatusColumn),
      timed: shot.timeUtcUs.isSome, station: station)
  for receiver in receivers:
    let key = stationKey(receiver.line, receiver.point, 0)
    if key.placed: result.receivers.incl key

func initJobCountBuild*(path: string): JobCountBuild =
  ## Start a reduction for the named recording.
  JobCountBuild(rows: JobCountRows(path: path))

proc issue(b: var JobCountBuild; kind: JobCountIssue; reason: string) =
  inc b.rows.issues.mgetOrPut((kind, reason), 0'i64)

proc noteUnlisted(b: var JobCountBuild; pair: StationPair; reason: string) =
  if not b.unlisted.containsOrIncl(pair):
    b.issue(jciUnlisted, reason)

func timedRow(plan: JobCountPlan; query: ShotQuery): int =
  let matched = plan.index.match(query)
  if matched.rule == mrNumbers: -1 else: matched.row

func reportingKind(keys: TraceKeys): ComponentKind =
  if keys.traceCode == 0: kindOf(keys.sensorType)
  else: kindOf(componentOf(keys))

func physicalComponent(keys: TraceKeys): int =
  let code = componentOf(keys)
  # Group indices identify SEG-D components even when their sensor families agree.
  # SEG-Y codes for the same axis share a key outside the raw code range.
  if keys.traceCode != 0:
    let kind = kindOf(code)
    if kind != ckOther: return 256 + ord(kind)
  result = int(code)

func measurement(t: JobTraceObservation): Measurement =
  result.kind = reportingKind(t.keys)
  result.killed = t.killed
  result.nonKilled = not t.killed
  if not t.killed:
    let dead = t.keys.status == tsDead
    result.faults = findingsOf(t.flags, dead)
    result.unusable = dead or t.decodeFailed or qfAllZero in result.faults
    if not (dead or t.decodeFailed):
      if qfAllZero in result.faults:
        result.rms = some(0.0)
      elif t.rms.isSome and abs(t.rms.get) < Inf:
        result.rms = t.rms
      result.noisyTested = t.noisyTested
      result.noisy = t.noisy
      result.weakTested = t.weakTested
      result.weak = t.weak

proc observe(b: var JobCountBuild; pair: StationPair; t: JobTraceObservation) =
  b.called[pair] = true
  let key = (pair, physicalComponent(t.keys))
  let measured = measurement(t)
  if b.traces.hasKey(key):
    let previous = b.traces[key]
    var selected = previous
    b.issue(jciDuplicate, "repeated shot, receiver and component")
    if (previous.killed or previous.unusable) and
        not (measured.killed or measured.unusable):
      selected = measured
    selected.nonKilled = previous.nonKilled or measured.nonKilled
    b.traces[key] = selected
  else:
    b.traces[key] = measured

proc addShotGather*(b: var JobCountBuild; plan: JobCountPlan; shot: ShotQuery;
    calls: JobShotCalls; traces: openArray[JobTraceObservation]) =
  ## Reduce one shot gather. Use queryOfTrace for the gather's shot query and
  ## jobShotCalls for the X selection. Submit each gather with its own calls.
  let row = plan.timedRow(shot)
  if row < 0:
    b.issue(jciUnmatched, "shot has no unique timed log row")
  elif calls.record < 0:
    b.issue(jciUnmatched, calls.why)
  else:
    b.rows.ownedSources.incl row
    for (line, point) in calls.receivers:
      discard b.called.mgetOrPut((row, stationKey(line, point, 0)), false)
    for trace in traces:
      if trace.keys.isSeismic:
        let receiver = stationKey(trace.keys.rcvLine, trace.keys.rcvPoint, 0)
        if not receiver.placed:
          b.issue(jciUnplaced, "trace has no receiver station")
        elif (receiver.line, receiver.point) notin calls.receivers:
          b.noteUnlisted((row, receiver), "receiver is outside the shot calls")
        elif receiver notin plan.receivers:
          b.issue(jciUnplaced, "called receiver is absent from the survey roster")
        else:
          b.observe((row, receiver), trace)

proc addReceiverGather*(b: var JobCountBuild; plan: JobCountPlan; geometry: SurveyGeometry;
    station: StationKey; traces: openArray[JobTraceObservation]) =
  ## Reduce a part of a sliced receiver gather. O can be loaded or derived.
  ## Every timed reshoot at a called source contributes its own opportunity.
  ## Trace presence requires joined source keys at the matched log station.
  ## Use the same O snapshot for all the parts of a file.
  let receiver = stationKey(station.line, station.point, 0)
  if receiver notin plan.receivers:
    b.issue(jciUnplaced, "gather has no receiver in the survey roster")
    return
  if receiver notin b.rows.ownedReceivers:
    var found = false
    for run in geometry.jobReceiverRuns(receiver):
      found = true
      for i in 0 ..< run.stations:
        let source = run.station(i)
        for row in plan.index.rowsAtStation(source.line, source.point):
          if plan.shots[row].timed: discard b.called.mgetOrPut((row, receiver), false)
    if not found:
      b.issue(jciUnmatched, NoORecord)
      return
    b.rows.ownedReceivers.incl receiver
  for trace in traces:
    if trace.keys.isSeismic:
      let row = plan.timedRow(trace.shot)
      let pair = (row, receiver)
      let source = stationKey(trace.keys.srcLine, trace.keys.srcPoint, 0)
      if row < 0:
        b.issue(jciUnmatched, "trace has no unique timed log row")
      elif not plan.shots[row].station.placed:
        b.issue(jciUnplaced, "timed log shot has no source station")
      elif not source.placed:
        b.issue(jciUnplaced, "trace has no source station")
      elif source != plan.shots[row].station:
        b.issue(jciUnmatched, "trace source station differs from the timed log shot")
      elif pair notin b.called:
        b.noteUnlisted(pair, "shot is outside the receiver calls")
      else:
        b.observe(pair, trace)

proc tally(counts: var JobTraceCounts; m: Measurement) =
  inc counts.traces
  inc counts.nonKilled, int64(m.nonKilled)
  if m.unusable: inc counts.unusable
  for finding in m.faults: inc counts.faults[finding]
  if m.rms.isSome:
    let sum = counts.rmsSum + m.rms.get
    if abs(sum) == Inf:
      raise newException(ValueError, "file RMS sum exceeds the finite range")
    counts.rmsSum = sum
    inc counts.rmsCount
  if m.noisyTested:
    inc counts.noisyTested
    inc counts.noisy, int64(m.noisy)
  if m.weakTested:
    inc counts.weakTested
    inc counts.weak, int64(m.weak)

proc tally(row: var JobCountRow; kind: ComponentKind; m: Measurement) =
  row.all.tally(m)
  if kind != ckOther: row.components[kind].tally(m)

proc countMissingComponents[K](rows: var Table[K, JobCountRow]) =
  # Use the report's file-wide rule for the named component groups.
  var stations = 0
  var seenAt: array[ckHydrophone .. ckCrossline, int]
  for row in rows.values:
    if row.loaded > 0:
      inc stations
      for kind in ckHydrophone .. ckCrossline:
        inc seenAt[kind], int(row.components[kind].traces > 0)
  for kind in ckHydrophone .. ckCrossline:
    if seenAt[kind] >= 2 and seenAt[kind] >= stations - seenAt[kind]:
      for row in rows.mvalues:
        if row.loaded > 0 and row.components[kind].traces == 0:
          inc row.all.missingComponents
          inc row.components[kind].missingComponents

proc countPair(row: var JobCountRow; present: int64) =
  inc row.expected
  inc row.loaded, present

proc finishJobCountRows*(b: sink JobCountBuild; plan: JobCountPlan): JobCountRows =
  ## Consume the file's workspace and return keyed row contributions. Only
  ## R applies validity. Raises ValueError if a finite RMS sum overflows.
  result = move(b.rows)
  for shot in result.ownedSources:
    discard result.sources.mgetOrPut(shot, JobCountRow())
  for receiver in result.ownedReceivers:
    discard result.receivers.mgetOrPut(receiver, JobCountRow())
  for pair, seen in b.called:
    let present = int64(seen)
    result.sources.mgetOrPut(pair.shot, JobCountRow()).countPair(present)
    if plan.shots[pair.shot].valid and pair.receiver in plan.receivers:
      result.receivers.mgetOrPut(pair.receiver, JobCountRow()).countPair(present)
  for key, m in b.traces:
    result.sources[key.pair.shot].tally(m.kind, m)
    if plan.shots[key.pair.shot].valid:
      result.receivers[key.pair.receiver].tally(m.kind, m)
  result.sources.countMissingComponents()
  result.receivers.countMissingComponents()
