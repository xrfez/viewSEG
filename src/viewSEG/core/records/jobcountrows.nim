## Keyed R/S contributions from one recording. The scan supplies the
## effective gather kind, joined trace keys and measurements in file order.
## A shot is keyed by its time (UTC microseconds), never by a log index or a
## row number (D386). Presence uses shot/receiver pairs; trace quality also
## distinguishes the component. A build given a grid also reduces the called traces
## to fold at their joined survey positions (`jobcountfold`, D440). Each measured unit's
## signal-to-noise ratio (dB) is summed and counted once (`JobTraceObservation.snrDb`,
## `JobTraceCounts.snrSum`). The job tables keep the totals and their errors.

import std/[algorithm, math, options, sequtils, sets, tables]
import parseSEG
import processSEG/qc/amplitude
import processSEG/stack/binning
import ./jobcountfold
import ../[components, jobrows, qualityreport, relationcheck, shotfollow, shotlog]
import ../store/db

type
  JobTraceObservation* = object ## One trace with reliable keys from an open recording.
    keys*: TraceKeys            ## Joined station keys, trace status and component codes.
    shot*: ShotQuery            ## For a sliced receiver gather, use queryOfTrace on the joined keys.
    flags*: set[AmplitudeFlag]  ## Overlapping amplitude findings from the trace measurement.
    rms*: Option[float64]       ## Linear RMS in the measured units, absent without a measurement.
    killed*: bool               ## Effective trace kill. The keys still establish presence.
    decodeFailed*: bool         ## Sample decoding failed. Reliable keys still establish presence.
    noisyTested*: bool          ## The trace passed the noisy test's eligibility and distance checks.
    noisy*: bool                ## The trace exceeded the noisy limit if tested.
    weakTested*: bool           ## The trace passed the weak test's eligibility and distance checks.
    weak*: bool                 ## The trace fell below the weak limit if tested.
    source*, receiver*: Coordinates = Coordinates(x: NaN, y: NaN)
      ## The survey positions the join chose for its source and receiver, in the grid's
      ## basis; NaN when the survey has none. Only a build with a grid reads them.
    receiverRow*: int ## Where that receiver record is listed in the survey files (fold ties).
    snrDb*: Option[float64]
      ## The signed SNR (dB) of the measured unit the trace carries (`snrwindows.SnrCarry`):
      ## none when it carries none (not measured, or another trace of its node carries it).
    snrNode*: bool ## `snrDb` is its node's: it counts in All alone, in no component group.

  JobTraceCounts* = object         ## Measured trace totals for all or one named component.
    traces*: int64                 ## Distinct eligible physical trace keys, including kills.
    unusable*: int64               ## Selected copies with header-dead, all-zero or failed-decode data.
    nonKilled*: int64              ## Physical keys with at least one copy after trace-specific kills.
    faults*: array[Finding, int64] ## Individual findings on the selected copies. May overlap.
    rmsSum*: float64               ## Sum of the finite per-trace linear RMS values in the measured units.
    rmsCount*: int64               ## RMS weight. Includes measured zero and excludes failed decodes.
    noisyTested*: int64            ## Denominator for the noisy count, after eligibility and distance checks.
    noisy*: int64                  ## Number of tested traces that exceeded the noisy limit.
    weakTested*: int64             ## Denominator for the weak count, after eligibility and distance checks.
    weak*: int64                   ## Number of tested traces that fell below the weak limit.
    missingComponents*: int64      ## Component gaps among present stations for this file.
    snrSum*: float64
      ## Sum of the signed SNR (dB) of the measured units: a node once, in All alone; any other
      ## unit in All and its component's group.
    snrCount*: int64 ## Measured units in `snrSum`. An unmeasured unit adds to neither.
    snrAbsSum*: float64 ## Sum of the measured units' absolute dB for attribution errors.

  JobCountRow* = object ## Called and present stations, with their trace totals.
    owned*: bool
      ## On S: the selection holds this shot's own gather, matched to it, measured or not.
      ## Always false on R (`ownedReceivers`).
    expected*: int64 ## Distinct called shot/receiver pairs. On R, only valid shots count.
    loaded*: int64 ## Called pairs with any eligible trace. On R, only valid shots count.
    all*: JobTraceCounts ## Aggregate across all components, including unclassified codes.
    components*: array[ckHydrophone .. ckCrossline, JobTraceCounts] ## Totals by named group.

  JobCountIssue* = enum ## What was excluded, or why two trace copies competed.
    jciUnmatched, jciUnplaced, jciUnlisted, jciDuplicate

const
  InMemoryRows* = 16_384
    ## Rows of one side kept in memory. Past this, further rows spill to a scratch file.

type
  RowSpill = ref object
    ## The spilled rows of one result that still holds them. A `ref` so copies share the
    ## file; it is removed when the last copy goes. A finished preview drops its rows, so
    ## it does not keep the file.
    db: Database
    readSource, writeSource, readReceiver, writeReceiver: Statement

  HeldRows*[K] = object
    ## One side's rows of a result, by key (`JobCountRows.sources`, `JobCountRows.receivers`):
    ## the first `InMemoryRows` in memory, the rest in a scratch file that the result's copies
    ## share. Read one row with `[]`, ask for a key with `contains`; `len` counts both places.
    live: Table[K, JobCountRow]
    spill: RowSpill
    spilled: int

  JobCountRows* = object                           ## A file's measured rows and diagnostic counts.
    path*: string ## The recording path carried with row contributions and diagnostics.
    traces*: int64 ## Distinct eligible physical trace keys: the job's share of the measured.
    sources*: HeldRows[int64]                      ## Shot time, UTC microseconds since 1970.
    receivers*: HeldRows[StationKey]               ## Rounded line and point, index zero.
    ownedReceivers*: HashSet[StationKey]           ## Matched sliced receiver gathers.
    issues*: Table[(JobCountIssue, string), int64] ## Counts by category and reason.
    fold*: JobFoldCounts ## Fold of the called traces of valid shots; empty without a grid.
    spill: RowSpill                                ## nil until a side passes `InMemoryRows`

  JobCountPlan* = object        ## Timed shots of the log given, found by time, and the receiver roster.
    index: ShotIndex
    shots: seq[ShotState]
    firstRow: Table[int64, int] ## a time's first row; a later row with that time is not used (D386)
    receivers: HashSet[StationKey]

  ShotState = object
    valid, timed: bool
    station: StationKey
    time: int64

  StationPair = tuple[shot: int64, receiver: StationKey] ## `shot` is the time, not a row.

  ComponentId = range[0..260]
  ComponentSet = set[ComponentId]
  ComponentKinds = array[ComponentId, set[ComponentKind]] ## the kinds each component was seen as

  Measurement = object
    kind: ComponentKind
    killed, nonKilled, unusable: bool
    faults: set[Finding]
    rms: Option[float64]
    noisyTested, noisy, weakTested, weak: bool
    snr: Option[float64]    ## the unit's dB the copy carries
    snrGroup: ComponentKind ## the group `snr` counts in beside All; `ckOther` for none

  JobCountBuild* = object ## One file's temporary calls and deduplicated observations.
    rows: JobCountRows
    workspace: Database
    call, called, seen, unlisted, trace, own, sourceSeen, receiverSeen: Statement
      ## after `workspace`: fields are destroyed last first, so the statements are
      ## finalised before the connection closes and its file can be removed
    fold: JobFoldReducer
    folding: bool ## a grid was given: `fold` reduces the observed traces
    scratchDir: string ## where a spilled R/S table's file goes

type
  JobOwner* = object
    ## A gather the file owns: a shot (`shot`, its time) of a shot gather, or a
    ## receiver (`receiver`) of a sliced receiver gather, with its row as the file's
    ## rows count it.
    shot*: int64
    receiver*: StationKey
    counts*: JobCountRow

  JobCall* = object
    ## One called shot/receiver pair of a file, as a destination row of the owner that
    ## calls it: the other side's share of that pair alone, counted as the file's rows
    ## count it (a shot gather credits a receiver only from a valid shot). `bin` is the
    ## grid bin of the pair's traces (the lowest when its components fall in several);
    ## -1 when none was placed, so always for an invalid shot.
    owner*: int ## index in `JobFileRows.owners`
    shot*: int64
    receiver*: StationKey
    counts*: JobCountRow
    bin*: int = -1

  JobOwnerBin* = object
    ## The fold one owner adds in one grid bin.
    owner*: int ## index in `JobFileRows.owners`
    bin*: int
    fold*: int64

  JobFileRows* = object
    ## One file's rows split by owner (`finishJobFileRows`), for a commit of that file:
    ## each owner's row, each of its calls and the fold of its traces per bin. The calls'
    ## counts add up to the file's destination rows, and the bins to its fold.
    rows*: JobCountRows ## the file's rows, as `finishJobCountRows` gives them
    shotGathers*: bool ## the owners are shots; else receivers
    owners*: seq[JobOwner]
    calls*: seq[JobCall]
    bins*: seq[JobOwnerBin]

const RepeatedTime = "shot time is repeated in the log"

func placed(station: StationKey): bool =
  hasStation(station.line, station.point)

proc initJobCountPlan*(log: ShotView; receivers: openArray[StationKey];
    hasStatusColumn: bool): JobCountPlan =
  ## Snapshot the timed shots of `log` and imported R membership. The rows are read in
  ## place. A shot's key is its time, never a row number. Of rows that share a time only
  ## the first is a shot; traces matched to a later one are diagnosed. Indices on R
  ## collapse to one station. The station roster may come from an imported preplot.
  result.index = buildShotIndex(log)
  for shot in log.rows:
    let station = stationKey(shot.sourceLine, shot.shotPoint, 0)
    let timed = shot.timeUtcUs.isSome
    let time = if timed: shot.timeUtcUs.get else: 0'i64
    let state = ShotState(valid: shotValid(shot.status, hasStatusColumn),
      timed: timed, station: station, time: time)
    result.shots.add state
    if timed and time notin result.firstRow: result.firstRow[time] = result.shots.high
  for receiver in receivers:
    let key = stationKey(receiver.line, receiver.point, 0)
    if key.placed: result.receivers.incl key

proc initJobCountBuild*(path: string; scratchDir: string): JobCountBuild =
  ## Start a worker-local reduction with an exact, spillable workspace: a scratch
  ## database file in `scratchDir`, the program's index cache folder, else the
  ## temp folder; never a data folder. A folder that cannot take the file raises
  ## StoreError, and a later StoreError invalidates the build. Discard the build
  ## to release the workspace and remove its file. Past `InMemoryRows` on a side,
  ## the rows spill to a scratch file in `scratchDir` too.
  result = JobCountBuild(rows: JobCountRows(path: path),
    workspace: openScratch(scratchDir, "jobcount"), scratchDir: scratchDir)
  # The database lives for one file's reduction, so its pages can spill without a
  # rollback journal.
  result.workspace.exec("""
    PRAGMA cache_size = -2048; PRAGMA journal_mode = OFF;
    BEGIN;
    CREATE TABLE calls (
      shot INTEGER, line REAL, point REAL, seen INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (shot, line, point)
    ) WITHOUT ROWID;
    CREATE TABLE unlisted (
      shot INTEGER, line REAL, point REAL, PRIMARY KEY (shot, line, point)
    ) WITHOUT ROWID;
    CREATE TABLE observations (
      shot INTEGER, line REAL, point REAL, component INTEGER,
      kind INTEGER, rank INTEGER, non_killed INTEGER, unusable INTEGER,
      faults INTEGER, rms REAL, noisy_tested INTEGER, noisy INTEGER,
      weak_tested INTEGER, weak INTEGER, snr REAL, snr_group INTEGER,
      duplicates INTEGER NOT NULL DEFAULT 0, UNIQUE (shot, line, point, component)
    );
    CREATE TABLE owned (shot INTEGER PRIMARY KEY) WITHOUT ROWID;
    CREATE TABLE source_seen (
      line REAL, point REAL, component INTEGER, PRIMARY KEY (line, point, component)
    ) WITHOUT ROWID;
    CREATE TABLE receiver_seen (
      line REAL, point REAL, component INTEGER, PRIMARY KEY (line, point, component)
    ) WITHOUT ROWID;
    """)
  result.call = result.workspace.prepare(
    "INSERT OR IGNORE INTO calls(shot, line, point) VALUES (?, ?, ?)")
  result.called = result.workspace.prepare(
    "SELECT 1 FROM calls WHERE shot=? AND line=? AND point=?")
  result.seen = result.workspace.prepare(
    "UPDATE calls SET seen=1 WHERE shot=? AND line=? AND point=? AND seen=0")
  result.unlisted = result.workspace.prepare(
    "INSERT OR IGNORE INTO unlisted VALUES (?, ?, ?)")
  result.own = result.workspace.prepare("INSERT OR IGNORE INTO owned VALUES (?)")
  result.sourceSeen = result.workspace.prepare(
    "INSERT OR IGNORE INTO source_seen VALUES (?, ?, ?)")
  result.receiverSeen = result.workspace.prepare(
    "INSERT OR IGNORE INTO receiver_seen VALUES (?, ?, ?)")
  result.trace = result.workspace.prepare("""
    INSERT INTO observations(
      shot, line, point, component, kind, rank, non_killed, unusable,
      faults, rms, noisy_tested, noisy, weak_tested, weak, snr, snr_group
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(shot, line, point, component) DO UPDATE SET
      rank = max(rank, excluded.rank),
      non_killed = max(non_killed, excluded.non_killed),
      kind = CASE WHEN excluded.rank > rank THEN excluded.kind ELSE kind END,
      unusable = CASE WHEN excluded.rank > rank THEN excluded.unusable ELSE unusable END,
      faults = CASE WHEN excluded.rank > rank THEN excluded.faults ELSE faults END,
      rms = CASE WHEN excluded.rank > rank THEN excluded.rms ELSE rms END,
      noisy_tested = CASE WHEN excluded.rank > rank THEN excluded.noisy_tested ELSE noisy_tested END,
      noisy = CASE WHEN excluded.rank > rank THEN excluded.noisy ELSE noisy END,
      weak_tested = CASE WHEN excluded.rank > rank THEN excluded.weak_tested ELSE weak_tested END,
      weak = CASE WHEN excluded.rank > rank THEN excluded.weak ELSE weak END,
      snr = CASE WHEN excluded.rank > rank THEN excluded.snr ELSE snr END,
      snr_group = CASE WHEN excluded.rank > rank THEN excluded.snr_group ELSE snr_group END,
      duplicates = duplicates + 1
    """)

proc initJobCountBuild*(path: string; grid: Binning; scratchDir: string): JobCountBuild =
  ## Start a reduction that also counts fold on `grid` (`initJobFoldReducer`): each
  ## observed trace of a valid shot adds at its joined survey positions. Spilled fold
  ## identities go to a scratch file in `scratchDir`, removed with the build.
  result = initJobCountBuild(path, scratchDir)
  result.fold = initJobFoldReducer(grid, scratchDir)
  result.folding = true

proc bindPair(stmt: Statement; pair: StationPair) =
  stmt.bindInt(1, pair.shot.int64)
  stmt.bindFloat(2, pair.receiver.line)
  stmt.bindFloat(3, pair.receiver.point)

proc runPair(stmt: Statement; pair: StationPair): bool =
  stmt.bindPair(pair)
  result = stmt.step()
  stmt.reset()

proc issue(b: var JobCountBuild; kind: JobCountIssue; reason: string) =
  inc b.rows.issues.mgetOrPut((kind, reason), 0'i64)

proc noteUnlisted(b: var JobCountBuild; pair: StationPair; reason: string) =
  discard b.unlisted.runPair(pair)
  if b.workspace.changes == 1:
    b.issue(jciUnlisted, reason)

func firstOfTime(plan: JobCountPlan; row: int): bool =
  ## Whether timed `row` is the first row of its time, the one that is the shot (D386).
  plan.firstRow.getOrDefault(plan.shots[row].time, -1) == row

func shotKey(plan: JobCountPlan; query: ShotQuery; why: var string): Option[int64] =
  ## The matched shot's time, or none when the match is missing or untimed. A
  ## match to a later row of a repeated time is none too, and sets `why`.
  let matched = plan.index.match(query)
  if matched.row < 0 or matched.rule == mrNumbers: return
  let shot = plan.shots[matched.row]
  if not shot.timed: return
  if plan.firstOfTime(matched.row): result = some(shot.time)
  else: why = RepeatedTime

func stateOf(plan: JobCountPlan; time: int64): ShotState =
  let row = plan.firstRow.getOrDefault(time, -1)
  if row >= 0: result = plan.shots[row]

func reportingKind(keys: TraceKeys): ComponentKind =
  if keys.traceCode == 0: kindOf(keys.sensorType)
  else: kindOf(componentOf(keys))

func physicalComponent(keys: TraceKeys): ComponentId =
  let code = componentOf(keys)
  # Group indices identify SEG-D components even when their sensor families agree.
  # SEG-Y codes for the same axis share a key outside the raw code range.
  if keys.traceCode != 0:
    let kind = kindOf(code)
    if kind != ckOther: return 256 + ord(kind)
  result = ComponentId(code)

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
      if t.snrDb.isSome and abs(t.snrDb.get) < Inf:
        result.snr = t.snrDb
        result.snrGroup = if t.snrNode: ckOther else: result.kind

func copyRank(m: Measurement): int64 =
  if m.killed or m.unusable: 0'i64
  elif m.rms.isSome: 2'i64
  else: 1'i64

func faultMask(faults: set[Finding]): int64 =
  for finding in faults:
    result = result or (1'i64 shl ord(finding))

proc observe(b: var JobCountBuild; pair: StationPair; t: JobTraceObservation; valid: bool) =
  discard b.seen.runPair(pair)
  if b.folding:
    b.fold.add JobFoldObservation(shot: pair.shot, receiver: pair.receiver,
      sourcePosition: t.source, receiverPosition: t.receiver, receiverRow: t.receiverRow,
      component: uint16(physicalComponent(t.keys)), status: t.keys.status, called: true,
      valid: valid, killed: t.killed)
  let m = measurement(t)
  b.trace.bindPair(pair)
  b.trace.bindInt(4, physicalComponent(t.keys).int64)
  b.trace.bindInt(5, ord(m.kind).int64)
  b.trace.bindInt(6, m.copyRank)
  b.trace.bindInt(7, int64(m.nonKilled))
  b.trace.bindInt(8, int64(m.unusable))
  b.trace.bindInt(9, faultMask(m.faults))
  if m.rms.isSome: b.trace.bindFloat(10, m.rms.get)
  else: b.trace.bindNull(10)
  b.trace.bindInt(11, int64(m.noisyTested))
  b.trace.bindInt(12, int64(m.noisy))
  b.trace.bindInt(13, int64(m.weakTested))
  b.trace.bindInt(14, int64(m.weak))
  if m.snr.isSome: b.trace.bindFloat(15, m.snr.get)
  else: b.trace.bindNull(15)
  b.trace.bindInt(16, ord(m.snrGroup).int64)
  discard b.trace.step()
  b.trace.reset()

proc addShotGather*(b: var JobCountBuild; plan: JobCountPlan; shot: ShotQuery;
    calls: JobShotCalls; traces: openArray[JobTraceObservation]) =
  ## Reduce one shot gather. Use queryOfTrace for the gather's shot query and
  ## jobShotCalls for the X selection. Submit each gather with its own calls.
  var why = "shot has no unique time"
  let key = plan.shotKey(shot, why)
  if key.isNone:
    b.issue(jciUnmatched, why)
  elif calls.record < 0:
    b.issue(jciUnmatched, calls.why)
  else:
    let time = key.get
    b.own.bindInt(1, time)
    discard b.own.step()
    b.own.reset()
    for (line, point) in calls.receivers:
      discard b.call.runPair((time, stationKey(line, point, 0)))
    for trace in traces:
      if trace.keys.isSeismic:
        let receiver = stationKey(trace.keys.rcvLine, trace.keys.rcvPoint, 0)
        if not receiver.placed:
          b.issue(jciUnplaced, "trace has no receiver station")
        elif (receiver.line, receiver.point) notin calls.receivers:
          b.noteUnlisted((time, receiver), "receiver is outside the shot calls")
        elif receiver notin plan.receivers:
          b.issue(jciUnplaced, "called receiver is absent from the survey roster")
        else:
          b.observe((time, receiver), trace, plan.stateOf(time).valid)

proc addReceiverGather*(b: var JobCountBuild; plan: JobCountPlan; geometry: SurveyGeometry;
    station: StationKey; traces: openArray[JobTraceObservation]) =
  ## Reduce a part of a sliced receiver gather. O can be loaded or derived.
  ## Every timed reshoot at a called source contributes its own opportunity;
  ## a row whose time an earlier row holds contributes none. Each file carries
  ## its receiver's whole plan as `expected`, on the receiver and on every
  ## called shot; a receiver split over files has that plan counted once, by
  ## `jobcountswitches.decide`.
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
          if plan.shots[row].timed and plan.firstOfTime(row):
            discard b.call.runPair((plan.shots[row].time, receiver))
    if not found:
      b.issue(jciUnmatched, NoORecord)
      return
    b.rows.ownedReceivers.incl receiver
  for trace in traces:
    if trace.keys.isSeismic:
      var why = "trace has no unique time"
      let key = plan.shotKey(trace.shot, why)
      if key.isNone:
        b.issue(jciUnmatched, why)
      else:
        let time = key.get
        let pair = (time, receiver)
        let logged = plan.stateOf(time)
        let source = stationKey(trace.keys.srcLine, trace.keys.srcPoint, 0)
        if not logged.station.placed:
          b.issue(jciUnplaced, "timed shot has no source station")
        elif not source.placed:
          b.issue(jciUnplaced, "trace has no source station")
        elif source != logged.station:
          b.issue(jciUnmatched, "trace source station differs from the timed shot")
        elif not b.called.runPair(pair):
          b.noteUnlisted(pair, "shot is outside the receiver calls")
        else:
          b.observe(pair, trace, logged.valid)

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

proc tallySnr(counts: var JobTraceCounts; db: float64) =
  counts.snrSum += db
  counts.snrAbsSum += abs(db)
  inc counts.snrCount

proc tally(row: var JobCountRow; kind: ComponentKind; m: Measurement) =
  row.all.tally(m)
  if kind != ckOther: row.components[kind].tally(m)
  if m.snr.isSome:
    row.all.tallySnr(m.snr.get)
    if m.snrGroup != ckOther: row.components[m.snrGroup].tallySnr(m.snr.get)

proc noteSeen(stmt: Statement; station: StationKey; component: ComponentId) =
  stmt.bindFloat(1, station.line)
  stmt.bindFloat(2, station.point)
  stmt.bindInt(3, component.int64)
  discard stmt.step()
  stmt.reset()

iterator componentSets[K](stmt: Statement; keyOf: proc (s: Statement): K {.nimcall, gcsafe.};
    column: int): tuple[key: K; seen: ComponentSet] =
  ## The components of each key of `stmt`, whose rows come ordered by key, the component in
  ## `column`: one key's rows at a time, so no table of every key is held.
  var seen: ComponentSet = {}
  var at: K
  var started = false
  while stmt.step():
    let key = keyOf(stmt)
    if started and key != at:
      yield (at, seen)
      seen = {}
    at = key
    started = true
    seen.incl ComponentId(stmt.columnInt(column))
  if started: yield (at, seen)

proc stationOf(s: Statement): StationKey =
  StationKey(line: s.columnFloat(0), point: s.columnFloat(1))

proc shotOf(s: Statement): int64 = s.columnInt(0)

proc componentPlan(stations: Statement): ComponentSet =
  ## The plan of the stations of `stations` (line, point, component in station order): a
  ## component is planned when at least two stations and at least half of them have it.
  var seenAt: array[ComponentId, int]
  var count = 0
  for _, seen in stations.componentSets(stationOf, 2):
    inc count
    for component in seen:
      inc seenAt[component]
  for component, n in seenAt:
    if n >= 2 and n >= count - n:
      result.incl component

proc noteMissing(row: var JobCountRow; missing: ComponentSet; kinds: ComponentKinds) =
  for component in missing:
    inc row.all.missingComponents
    for kind in ckHydrophone .. ckCrossline:
      if kinds[component] == {kind}: inc row.components[kind].missingComponents

proc countPair(row: var JobCountRow; present: int64) =
  inc row.expected
  inc row.loaded, present

proc columnPair(stmt: Statement): StationPair =
  (stmt.columnInt(0), StationKey(line: stmt.columnFloat(1), point: stmt.columnFloat(2)))

proc columnMeasurement(stmt: Statement): Measurement =
  result.kind = ComponentKind(stmt.columnInt(4))
  result.nonKilled = stmt.columnInt(5) != 0
  result.unusable = stmt.columnInt(6) != 0
  let faults = stmt.columnInt(7)
  for finding in Finding:
    if (faults and (1'i64 shl ord(finding))) != 0:
      result.faults.incl finding
  if not stmt.columnIsNull(8): result.rms = some(stmt.columnFloat(8))
  result.noisyTested = stmt.columnInt(9) != 0
  result.noisy = stmt.columnInt(10) != 0
  result.weakTested = stmt.columnInt(11) != 0
  result.weak = stmt.columnInt(12) != 0
  if not stmt.columnIsNull(13): result.snr = some(stmt.columnFloat(13))
  result.snrGroup = ComponentKind(stmt.columnInt(14))

proc rowBytes(row: JobCountRow): array[sizeof(JobCountRow), byte] =
  copyMem(addr result[0], addr row, sizeof(row))

proc rowFrom(bytes: openArray[byte]): JobCountRow =
  if bytes.len != sizeof(result):
    raise newException(StoreError, "a spilled job row has the wrong size")
  if bytes.len > 0: copyMem(addr result, addr bytes[0], sizeof(result))

proc startSpill(dir: string): RowSpill =
  var db = openScratch(dir, "jobrows")
  db.exec "PRAGMA cache_size = -1024; PRAGMA journal_mode = OFF; " &
    "CREATE TABLE sources(shot INTEGER PRIMARY KEY, row BLOB NOT NULL) WITHOUT ROWID; " &
    "CREATE TABLE receivers(line REAL, point REAL, idx INTEGER, row BLOB NOT NULL, " &
    "PRIMARY KEY(line, point, idx)) WITHOUT ROWID; BEGIN"
  result = RowSpill(db: move(db))
  result.readSource = result.db.prepare("SELECT row FROM sources WHERE shot = ?1")
  result.writeSource = result.db.prepare(
    "INSERT INTO sources(shot, row) VALUES (?1, ?2) " &
    "ON CONFLICT(shot) DO UPDATE SET row = excluded.row")
  result.readReceiver = result.db.prepare(
    "SELECT row FROM receivers WHERE line = ?1 AND point = ?2 AND idx = ?3")
  result.writeReceiver = result.db.prepare(
    "INSERT INTO receivers(line, point, idx, row) VALUES (?1, ?2, ?3, ?4) " &
    "ON CONFLICT(line, point, idx) DO UPDATE SET row = excluded.row")

proc openSpill(rows: var JobCountRows; dir: string) =
  if rows.spill != nil: return
  rows.spill = startSpill(dir)
  rows.sources.spill = rows.spill
  rows.receivers.spill = rows.spill

proc readSource(s: RowSpill; shot: int64): Option[JobCountRow] =
  let q {.cursor.} = s.readSource
  defer: q.reset()
  q.bindInt(1, shot)
  if q.step():
    q.withColumnBlob(0, bytes):
      result = some(rowFrom(bytes))

proc writeSource(s: RowSpill; shot: int64; row: JobCountRow) =
  let q {.cursor.} = s.writeSource
  defer: q.reset()
  q.bindInt(1, shot)
  q.bindBlob(2, rowBytes(row))
  discard q.step()

proc readReceiver(s: RowSpill; key: StationKey): Option[JobCountRow] =
  let q {.cursor.} = s.readReceiver
  defer: q.reset()
  q.bindFloat(1, key.line)
  q.bindFloat(2, key.point)
  q.bindInt(3, key.index.int64)
  if q.step():
    q.withColumnBlob(0, bytes):
      result = some(rowFrom(bytes))

proc writeReceiver(s: RowSpill; key: StationKey; row: JobCountRow) =
  let q {.cursor.} = s.writeReceiver
  defer: q.reset()
  q.bindFloat(1, key.line)
  q.bindFloat(2, key.point)
  q.bindInt(3, key.index.int64)
  q.bindBlob(4, rowBytes(row))
  discard q.step()

template editSource(rows: var JobCountRows; shot: int64; dir: string; body: untyped) =
  block:
    var spillBuf: JobCountRow
    var onSpill = false
    if shot notin rows.sources.live:
      if rows.spill != nil:
        let found = rows.spill.readSource(shot)
        if found.isSome:
          spillBuf = found.get
          onSpill = true
        elif rows.sources.live.len >= InMemoryRows:
          onSpill = true
          inc rows.sources.spilled
        else:
          rows.sources.live[shot] = JobCountRow()
      elif rows.sources.live.len >= InMemoryRows:
        openSpill(rows, dir)
        onSpill = true
        inc rows.sources.spilled
      else:
        rows.sources.live[shot] = JobCountRow()
    if onSpill:
      block:
        template row: var JobCountRow {.inject.} = spillBuf
        body
      rows.spill.writeSource(shot, spillBuf)
    else:
      block:
        template row: var JobCountRow {.inject.} = rows.sources.live[shot]
        body

template editReceiver(rows: var JobCountRows; key: StationKey; dir: string; body: untyped) =
  block:
    var spillBuf: JobCountRow
    var onSpill = false
    if key notin rows.receivers.live:
      if rows.spill != nil:
        let found = rows.spill.readReceiver(key)
        if found.isSome:
          spillBuf = found.get
          onSpill = true
        elif rows.receivers.live.len >= InMemoryRows:
          onSpill = true
          inc rows.receivers.spilled
        else:
          rows.receivers.live[key] = JobCountRow()
      elif rows.receivers.live.len >= InMemoryRows:
        openSpill(rows, dir)
        onSpill = true
        inc rows.receivers.spilled
      else:
        rows.receivers.live[key] = JobCountRow()
    if onSpill:
      block:
        template row: var JobCountRow {.inject.} = spillBuf
        body
      rows.spill.writeReceiver(key, spillBuf)
    else:
      block:
        template row: var JobCountRow {.inject.} = rows.receivers.live[key]
        body

proc `[]`*(held: HeldRows[int64]; shot: int64): JobCountRow =
  ## The shot's row, from memory or the scratch file.
  if shot in held.live: return held.live[shot]
  if held.spill != nil:
    let found = held.spill.readSource(shot)
    if found.isSome: return found.get
  raise newException(KeyError, "key not found")

proc `[]`*(held: HeldRows[StationKey]; key: StationKey): JobCountRow =
  ## The receiver's row, from memory or the scratch file.
  if key in held.live: return held.live[key]
  if held.spill != nil:
    let found = held.spill.readReceiver(key)
    if found.isSome: return found.get
  raise newException(KeyError, "key not found")

proc contains*(held: HeldRows[int64]; shot: int64): bool =
  ## Whether the shot, by its time, has a row, in memory or in the scratch file.
  shot in held.live or (held.spill != nil and held.spill.readSource(shot).isSome)

proc contains*(held: HeldRows[StationKey]; key: StationKey): bool =
  ## Whether the receiver (rounded line and point, index zero) has a row, in memory or in the
  ## scratch file.
  key in held.live or (held.spill != nil and held.spill.readReceiver(key).isSome)

func len*[K](held: HeldRows[K]): int =
  ## Rows of this side, in memory and in the scratch file.
  held.live.len + held.spilled

func memorySources*(rows: JobCountRows): int {.inline.} =
  ## Source rows still in memory. At most `InMemoryRows` once a side has spilled.
  rows.sources.live.len

func memoryReceivers*(rows: JobCountRows): int {.inline.} =
  ## Receiver rows still in memory.
  rows.receivers.live.len

proc addCalledPair*(b: var JobCountBuild; shot: int64; receiver: StationKey) =
  ## Record one called shot/receiver pair, for a scale check of the row spill.
  discard b.call.runPair((shot, receiver))

proc finishJobCountRows*(b: sink JobCountBuild; plan: JobCountPlan): JobCountRows =
  ## Consume the file's workspace and return keyed row contributions. Only
  ## R applies validity. Raises ValueError if a finite RMS sum overflows and
  ## StoreError if the scratch workspace cannot be read. A side past
  ## `InMemoryRows` spills further rows to a scratch file in the build's folder
  ## as they are accumulated, not after the whole table is in memory; the
  ## components seen at each station are gathered in the workspace, not in memory.
  let dir = b.scratchDir
  result = move(b.rows)
  if b.folding: result.fold = b.fold.foldCounts
  var sourceKinds, receiverKinds: ComponentKinds
  var duplicates = 0'i64
  block: # its statements are finalised at its end, before `b` closes the workspace and
    # removes its file (a file with a statement still open cannot be removed on Windows)
    let owned = b.workspace.prepare("SELECT shot FROM owned")
    while owned.step():
      editSource(result, owned.columnInt(0), dir):
        row.owned = true
    for receiver in result.ownedReceivers:
      editReceiver(result, receiver, dir): discard
    let calls = b.workspace.prepare("SELECT shot, line, point, seen FROM calls")
    while calls.step():
      let pair = calls.columnPair()
      let present = calls.columnInt(3)
      editSource(result, pair.shot, dir):
        row.countPair(present)
      if plan.stateOf(pair.shot).valid and pair.receiver in plan.receivers:
        editReceiver(result, pair.receiver, dir):
          row.countPair(present)
    # Rowid keeps the first occurrence order, including keys whose copy was replaced.
    let observations = b.workspace.prepare("""
      SELECT shot, line, point, component, kind, non_killed, unusable, faults, rms,
        noisy_tested, noisy, weak_tested, weak, snr, snr_group, duplicates
      FROM observations ORDER BY rowid
      """)
    while observations.step():
      let pair = observations.columnPair()
      let m = observations.columnMeasurement()
      let component = ComponentId(observations.columnInt(3))
      editSource(result, pair.shot, dir):
        row.tally(m.kind, m)
      sourceKinds[component].incl m.kind
      let shot = plan.stateOf(pair.shot)
      if shot.station.placed: b.sourceSeen.noteSeen(shot.station, component)
      if shot.valid:
        editReceiver(result, pair.receiver, dir):
          row.tally(m.kind, m)
        receiverKinds[component].incl m.kind
        b.receiverSeen.noteSeen(pair.receiver, component)
      inc duplicates, observations.columnInt(15)
      inc result.traces
    # A source's plan is its station's: reshoots at one point pool their components.
    let sourcePlan = componentPlan(b.workspace.prepare(
      "SELECT line, point, component FROM source_seen ORDER BY line, point"))
    let shots = b.workspace.prepare(
      "SELECT shot, component FROM observations ORDER BY shot")
    for shot, seen in shots.componentSets(shotOf, 1):
      editSource(result, shot, dir):
        row.noteMissing(sourcePlan - seen, sourceKinds)
    const receiversSeen = "SELECT line, point, component FROM receiver_seen ORDER BY line, point"
    let receiverPlan = componentPlan(b.workspace.prepare(receiversSeen))
    let receivers = b.workspace.prepare(receiversSeen)
    for receiver, seen in receivers.componentSets(stationOf, 2):
      editReceiver(result, receiver, dir):
        row.noteMissing(receiverPlan - seen, receiverKinds)
  if duplicates > 0:
    result.issues[(jciDuplicate, "repeated shot, receiver and component")] = duplicates

proc finishJobFileRows*(b: sink JobCountBuild; plan: JobCountPlan;
    shotGathers: bool): JobFileRows =
  ## Consume a build fed with ONE file's gathers, all shot gathers (`shotGathers`) or all
  ## receiver gathers, and split its rows by owner (`JobFileRows`): the owners are the
  ## shots the file matched, or the receivers whose gathers it holds; each called pair is
  ## a call of its owner. A shot gather's call credits its receiver only when the shot is
  ## valid and the receiver is in the roster, as `finishJobCountRows` credits it; an
  ## invalid shot's calls identify its template, and its file changes only its own
  ## source row and file links. Fold is split by the owner of each placed trace. Raises as
  ## `finishJobCountRows`.
  result.shotGathers = shotGathers
  var callAt = initTable[StationPair, int]()
  var ownerBins = initTable[(int, int), int64]()
  var ownedShots: seq[int64] = @[]
  block: # its statements are finalised before the workspace closes
    let owned = b.workspace.prepare("SELECT shot FROM owned ORDER BY shot")
    while owned.step(): ownedShots.add owned.columnInt(0)
    let calls = b.workspace.prepare(
      "SELECT shot, line, point, seen FROM calls ORDER BY shot, line, point")
    while calls.step():
      let pair = calls.columnPair()
      callAt[pair] = result.calls.len
      var call = JobCall(shot: pair.shot, receiver: pair.receiver)
      if not shotGathers:
        call.counts.countPair(calls.columnInt(3))
      elif plan.stateOf(pair.shot).valid and pair.receiver in plan.receivers:
        call.counts.countPair(calls.columnInt(3))
      result.calls.add call
    let observations = b.workspace.prepare("""
      SELECT shot, line, point, component, kind, non_killed, unusable, faults, rms,
        noisy_tested, noisy, weak_tested, weak, snr, snr_group
      FROM observations ORDER BY rowid
      """)
    while observations.step():
      let pair = observations.columnPair()
      if pair in callAt and (not shotGathers or plan.stateOf(pair.shot).valid):
        let m = observations.columnMeasurement()
        result.calls[callAt[pair]].counts.tally(m.kind, m)
  let placed = if b.folding: b.fold.placedBins.toSeq else: @[]
  result.rows = finishJobCountRows(move b, plan)
  var ownerAt = initTable[StationPair, int]()
  if shotGathers:
    for shot in ownedShots:
      ownerAt[(shot, StationKey())] = result.owners.len
      result.owners.add JobOwner(shot: shot, counts: result.rows.sources[shot])
  else:
    var keys = result.rows.ownedReceivers.toSeq
    keys.sort(proc (a, b: StationKey): int = cmp((a.line, a.point), (b.line, b.point)))
    for key in keys:
      ownerAt[(0'i64, key)] = result.owners.len
      result.owners.add JobOwner(receiver: key, counts: result.rows.receivers[key])
  template ownerOf(shot: int64; receiver: StationKey): StationPair =
    if shotGathers: (shot, StationKey()) else: (0'i64, receiver)
  for call in result.calls.mitems:
    call.owner = ownerAt.getOrDefault(ownerOf(call.shot, call.receiver), -1)
  for p in placed:
    let pair = (p.shot, p.receiver)
    if pair in callAt:
      let at = callAt[pair]
      if result.calls[at].bin < 0 or p.bin < result.calls[at].bin:
        result.calls[at].bin = p.bin
    let owner = ownerAt.getOrDefault(ownerOf(p.shot, p.receiver), -1)
    if owner >= 0:
      ownerBins.mgetOrPut((owner, p.bin), 0'i64) += 1
  for key, fold in ownerBins:
    result.bins.add JobOwnerBin(owner: key[0], bin: key[1], fold: fold)
  result.bins.sort(proc (a, b: JobOwnerBin): int = cmp((a.owner, a.bin), (b.owner, b.bin)))
