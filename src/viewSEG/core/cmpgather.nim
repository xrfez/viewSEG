## Collects a common-midpoint bin as an in-memory seismic session.
##
## The traces lie on one time axis by the receiver gather's rule (`GatherAxis`): the first trace
## kept sets the start, the interval and the length. A trace that starts at another time is
## shifted by whole samples, padded or cut; one that would have to be resampled, or that has no
## sample in the window, is left out. The summary names up to five affected files and counts
## the rest. An unknown start counts as 0, and the session names the traces that had one
## (`Session.startUnknown`).
##
## Offsets are unsigned distances between the joined positions after station moves, in the
## project's unit. The gather's header names that unit. A trace with a midpoint but without
## both positions has no offset and stands last.

import std/[algorithm, math, options, os, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG/core/rows
import processSEG/stack/binning
import cutfile, filejobs, filesystem, identity, itempool, jobs, join, memoryjobs, receivergather,
  seismicopen, session, stationmoves, surveyjobs, threads, tracerules, vendormaps
import app/gathersources
import records/storethread

type
  CmpGatherFile* = object
    ## A listed seismic file and its saved or in-session kills.
    path*: string
    size*: int64
    kills*: seq[int] ## Ascending source trace indices.

  CmpGatherAsk* = object
    ## Inputs for one bin of the survey fold grid.
    files*: seq[CmpGatherFile]      ## In Files window order.
    survey*: ptr SurveyGeometry     ## Read-only. The caller keeps it alive until the work returns.
    options*: JoinOptions
    moves*: StationMoves
    grid*: Binning
    inline*, crossline*: Natural    ## Zero-based indices within the grid.
    title*: string                  ## The labelled bin when requested from the fold grid.
    component*: Option[TraceSensor] ## None selects all components.
    rules*: TraceRules
    projectUnit*: SurveyUnit        ## Of the project's survey, `suNotGiven` for none.
    cacheDir*: string
    access*: RecordsAccess
    maxTraces*: Natural             ## Zero uses the receiver gather trace limit.
    maxBytes*: int64                ## Nonpositive uses the receiver gather sample byte limit.

  CmpGatherResult* = object
    ## What a completed CMP gather job produced.
    session*: Session       ## Nil when no trace was collected.
    said*: string           ## Counts and the files they came from.
    looks*: seq[SourceLook] ## In session source order.
    killed*: seq[int]       ## Ascending row indices in the sorted session.

  CmpGatherReply* = proc (target: pointer; job: JobId; answer: sink CmpGatherResult) {.
    nimcall, gcsafe.}
    ## Receives the answer on the job thread. Queue it to show it on another thread.

  Candidate = object
    trace: GatherTrace ## Without its samples.
    samples: int       ## How many its file holds.
    killed: bool

  FileScan = object
    candidates: seq[Candidate]
    unplaced, matches, badInterval: int
    identity: FileIdentity
    modified: Time
    traceCount: int

  ScanArgs = object
    ask: ptr CmpGatherAsk
    bin, maxTraces: int

  Fit = object
    ## What of one file's scan the gather takes.
    axis: GatherAxis ## The gather's, set by the file's first trace when it had none.
    kept: seq[int]   ## Indices in `FileScan.candidates`.
    misfits: int     ## Traces that cannot lie on the axis.
    why: string      ## Why the first of them cannot.
    limited: bool    ## A limit was reached.

static:
  doAssert plainData(FileScan)

const
  CancelEvery = 4096
  cmpUnplaced* = -2 ## A trace without a finite midpoint. Outside the grid is -1.

func cmpGatherSpec*(ask: CmpGatherAsk): JobSpec =
  ## The background job opens its own files, independently of open sessions.
  let title = if ask.title.len > 0: ask.title else: "CMP gather " & $ask.inline & "/" &
    $ask.crossline
  JobSpec(title: title, lane: jlBackground)

func finite(x: float64): bool {.inline.} = x.classify notin {fcNan, fcInf, fcNegInf}

proc joinCmpKeys*(it: ItemContext; file: ptr SeismicFile; survey: ptr SurveyGeometry;
    options: JoinOptions; moves: StationMoves): OwnJoin =
  ## Places the keys of a recording held by this thread, with cancellation during the join.
  if file[].kind == skUnknown:
    raise newException(IOError, "the recording format could not be read")
  let report = proc (done, total: int): bool {.gcsafe, raises: [].} =
    it.progress(done, total)
  result = joinOwnFile(file, survey, options, moves, report)

iterator cmpKeys*(it: ItemContext; file: SeismicFile; grid: Binning;
    component: Option[TraceSensor]): tuple[trace, bin: int; key: TraceKeys] =
  ## Yields live or unknown-status keys of the selected component in trace order.
  ## Derives missing midpoints and includes keys outside the grid as well as unplaced keys.
  for t in 0..<file.len:
    if t mod CancelEvery == 0 and not it.progress(t, file.len): it.checkCancelled()
    var k = file.traceKeys(t)
    if k.status in {tsLive, tsUnknown} and
        (component.isNone or sensorsMatch(sensorOf(file.kind, k), component.get)):
      if not (finite(k.cmpX) and finite(k.cmpY)):
        k.deriveGeometry(overwrite = true)
      let bin =
        if finite(k.cmpX) and finite(k.cmpY): grid.binAt(k.cmpX, k.cmpY)
        else: cmpUnplaced
      yield (t, bin, k)

func cmpKilled*(file: SeismicFile; trace: int; kills: seq[int]; rules: TraceRules;
    rulesKill: bool): bool {.inline.} =
  ## Combines the recording's ascending kill list with enabled project kill rules.
  kills.binarySearch(trace) >= 0 or (rulesKill and rules.ruleHolds(file, trace, rkKilled))

func cmpOffset*(k: TraceKeys): float64 {.inline.} =
  ## Unsigned distance between the input positions. A missing coordinate gives NaN.
  hypot(k.rcvX - k.srcX, k.rcvY - k.srcY)

proc scan(it: ItemContext; args: ptr ScanArgs; index: int): FileScan {.nimcall, gcsafe.} =
  let ask = args.ask
  template source: untyped = ask.files[index]
  var s: Session = nil
  try:
    {.cast(gcsafe).}:
      s = openKeys(source.path, ask.cacheDir, it)
      let file = s.filePtr
      let joined = it.joinCmpKeys(file, ask.survey, ask.options, ask.moves)
      let rulesKill = ask.rules.anyKill
      result = FileScan(traceCount: file[].len)
      for t, bin, key in it.cmpKeys(file[], ask.grid, ask.component):
        if bin == cmpUnplaced:
          inc result.unplaced
        elif bin == args.bin:
          let samples = int(file[].index.entries[t].numSamples)
          if samples <= 0 or not (key.intervalUs > 0 and key.intervalUs < Inf):
            inc result.badInterval
          else:
            inc result.matches
            if result.candidates.len < args.maxTraces:
              let killed = cmpKilled(file[], t, source.kills, ask.rules, rulesKill)
              var k = key
              k.offset = cmpOffset(k)
              var trace = gatherTrace(s, k, t, joined.bases)
              if trace.moved.isSome:
                let b = trace.moved.get
                trace.moved.get.offset = hypot(b.rcvX - k.srcX, b.rcvY - k.srcY)
              result.candidates.add Candidate(samples: samples, killed: killed, trace: trace)
      if result.candidates.len > 0:
        result.identity = quickIdentity(source.path, result.modified)
        if result.identity.size != s.size or result.modified != s.modified:
          raise newException(IOError, "it changed while its positions were read")
  finally:
    s = nil
    clearCycleRoots()

func fit(scan: FileScan; axis: GatherAxis; rows, maxTraces: int; maxBytes: int64): Fit =
  ## The traces of `scan` that fit on `axis` and, after `rows` traces, within the limits.
  result = Fit(axis: axis)
  for i, candidate in scan.candidates:
    if result.axis.length == 0:
      result.axis = initGatherAxis(candidate.trace.keys, candidate.samples)
    let interval = candidate.trace.keys.intervalUs
    let why =
      if interval != result.axis.intervalUs:
        "has interval " & $(interval / 1000) & " ms, gather interval " &
          $(result.axis.intervalUs / 1000) & " ms, nothing is resampled"
      else:
        result.axis.misfit(candidate.trace.keys, candidate.samples)
    let count = rows + result.kept.len + 1
    if why.len > 0:
      if result.misfits == 0: result.why = why
      inc result.misfits
    # The limits cover both an individual source trace and the padded gather.
    elif count > maxTraces or int64(candidate.samples) * sizeof(float32) > maxBytes or
        int64(count) * int64(result.axis.length) * sizeof(float32) > maxBytes:
      result.limited = true
      break
    else: result.kept.add i

proc readSamples(ctx: JobContext; path, cacheDir: string; scan: FileScan; fit: Fit;
    source: int32; order: int; look: var SourceLook): tuple[axis: GatherAxis;
    rows: seq[GatherRow]] =
  ## The kept traces of `path` on the gather's axis, and that axis with them counted.
  # The key scan closed its file. Check the stamp before reopening for samples.
  let before = fs.getFileInfo(path)
  if before.size != scan.identity.size or before.lastWriteTime != scan.modified:
    raise newException(IOError, "it changed after its positions were read")
  fs.unmappedFail(path)
  fs.mappedRead(path)
  let cache = indexCacheFile(cacheDir, path)
  let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    ctx.progress(done, total)
  var file = openSeismicFile(path, progress = progress,
    opts = OpenOptions(cache: cache, vendors: currentVendors()))
  defer: file.close()
  result = (fit.axis, newSeqOfCap[GatherRow](fit.kept.len))
  for i in fit.kept:
    ctx.checkCancelled()
    var trace = scan.candidates[i].trace
    let original = scan.candidates[i].samples
    let count = result.axis.samplesToRead(trace.keys, original)
    if not file.inMemory: fs.mappedRead(path)
    var log: DiagLog
    let samples = file.readTraces([int(trace.trace)], 0..<count, log)
    let cut = cutWhy(file)
    if cut.len > 0:
      raise newException(IOError, cut)
    if log.hasErrors:
      raise newException(IOError, "a trace could not be read")
    when defined(testJobOrder):
      ctx.setPhase("read " & $rowBlock(samples).cols & " gather samples")
    trace.samples = @(rowBlock(samples).rowPtr(0).toOpenArray(0, count - 1))
    result.rows.add result.axis.place(trace, source, order + result.rows.len, original)
  look = SourceLook(path: path, traces: scan.traceCount)
  look.identity = quickIdentity(path, look.modified)
  if look.identity != scan.identity or look.modified != scan.modified:
    raise newException(IOError, "it changed after its positions were read")

func compareOffset(a, b: GatherRow): int =
  ## By distance, with missing offsets last.
  template offsetOf(r: GatherRow): float64 =
    (if r.keys.offset.isNaN: Inf else: r.keys.offset)
  result = cmp(offsetOf(a), offsetOf(b))

proc build(ctx: JobContext; title: string; bin: int; rows: var seq[GatherRow];
    killedAt: seq[bool]; paths: seq[string]; unit: SurveyUnit;
    killed: var seq[int]; missing: var int): Session =
  # Stable sort keeps ties in file order, then trace order.
  rows.sort(compareOffset)
  for i, row in rows.mpairs:
    # The CMP bin is one record. Source records are reachable through trace provenance.
    row.keys.ensemble = float64(bin + 1)
    row.keys.record = row.keys.ensemble
    if killedAt[row.order]: killed.add i
    if row.keys.offset.isNaN: inc missing
  result = gatherSession(ctx, title, rows, paths, unit, 2, unit)
  result.markCmpGather()

func traces(n: int): string = $n & (if n == 1: " trace" else: " traces")

proc cmpGatherWork*(ask: sink CmpGatherAsk; target: pointer;
    reply: CmpGatherReply): JobWork {.jobMaker.} =
  ## Collects live or unknown-status traces in one survey bin, including killed traces.
  ## Each file supplies up to the trace limit in file order before time-axis checks, so a
  ## rejected candidate can leave a later usable trace beyond the limit.
  ## Sorts by source-receiver distance in the project's unit after station moves.
  ## Traces missing either position come last and are counted in the summary.
  ## The first contributing trace sets the time axis. `Session.sourceSpan` gives a trace's own.
  ## The caller keeps target alive until work returns. Refusal or cancellation gives no reply.
  let maxTraces = if ask.maxTraces > 0: min(ask.maxTraces, gatherTraces) else: gatherTraces
  let maxBytes = if ask.maxBytes > 0: min(ask.maxBytes, gatherBytes) else: gatherBytes
  let budget = gatherReadBudget
  var mine = ask
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    if mine.survey == nil or (mine.survey[].relationCount(rdSource) == 0 and
        mine.survey[].relationCount(rdReceiver) == 0):
      raise newException(RefusedJobError, "Import the survey (relations) to lay the bins.")
    if mine.grid.kind notin {bnLine, bnGrid} or mine.inline >= mine.grid.inlines or
        mine.crossline >= mine.grid.crosslines:
      raise newException(RefusedJobError, "Choose a bin inside the survey grid.")

    let bin = mine.inline * mine.grid.crosslines + mine.crossline
    let title = cmpGatherSpec(mine).title
    var args = ScanArgs(ask: addr mine, bin: bin, maxTraces: maxTraces)
    var costs = newSeq[int64](mine.files.len)
    for i, f in mine.files: costs[i] = max(0'i64, f.size)
    var rows: seq[GatherRow] = @[]
    var killedAt: seq[bool] = @[] # by `GatherRow.order`
    var paths: seq[string] = @[]
    var answer = CmpGatherResult()
    var others: seq[string] = @[] # each file with something left out, and what
    var axis = GatherAxis()
    var full = false

    proc take(i: int; outcome: sink ItemOutcome[FileScan]) {.closure, gcsafe.} =
      ctx.checkCancelled()
      let path = mine.files[i].path
      var problems: seq[string] = @[]
      if outcome.ok:
        let part = outcome.value
        assert part.candidates.len <= maxTraces, "the file scan exceeds the candidate limit"
        if part.unplaced > 0:
          problems.add(traces(part.unplaced) & " without a position")
        if part.badInterval > 0:
          problems.add(traces(part.badInterval) & " with missing samples or an invalid interval")
        if part.matches > 0:
          var fit = Fit(axis: axis, limited: true)
          if not full: fit = part.fit(axis, rows.len, maxTraces, maxBytes)
          if fit.misfits > 0:
            problems.add(traces(fit.misfits) &
              (if fit.misfits == 1: ", it " else: ", the first ") & fit.why)
          let beyond = part.matches - fit.kept.len - fit.misfits
          if beyond > 0:
            problems.add(traces(beyond) & " beyond the limits")
          if fit.kept.len > 0:
            try:
              var look = SourceLook()
              ctx.setPhase "reading samples from " & path.extractFilename
              {.cast(gcsafe).}:
                let read = readSamples(ctx, path, mine.cacheDir, part, fit, int32(paths.len),
                  rows.len, look)
              axis = read.axis
              rows.add read.rows
              for i in fit.kept: killedAt.add part.candidates[i].killed
              full = fit.limited
              paths.add path
              answer.looks.add look
            except SegCancelledError:
              raise newException(JobCancelledError, "cancelled")
            except JobCancelledError:
              raise
            except CatchableError as e:
              problems.add(e.msg)
            ctx.setPhase "scanning for " & title
          else:
            full = fit.limited
      elif outcome.failure.cancelled:
        raise newException(JobCancelledError, "cancelled")
      else:
        problems.add(outcome.failure.msg)
      if problems.len > 0: others.add path.extractFilename & " (" & problems.join("; ") & ")"

    ctx.setPhase "scanning for " & title
    let ran = ctx.parallelItems(mine.files.len, addr args, scan, take,
      ItemOptions(cost: costs, budget: budget))
    if ran.taken < mine.files.len:
      raise newException(JobCancelledError, "cancelled")
    var words = ""
    if rows.len > 0:
      words = gatherWords(axis, mine.projectUnit)
      var missing = 0
      ctx.setPhase "making the CMP gather"
      {.cast(gcsafe).}:
        lookUpSources(answer.looks, mine.access)
        answer.session = build(ctx, title, bin, rows, killedAt, paths, mine.projectUnit,
          answer.killed, missing)
      if missing > 0:
        words.add " " & traces(missing) & " without an offset (missing source or receiver)."
    answer.said = title & " gathered " & traces(rows.len) & " from " & $paths.len &
      (if paths.len == 1: " file." else: " files.") & leftOutWords(others) & words
    clearCycleRoots()
    ctx.setPhase "publishing the CMP gather"
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    reply(target, ctx.id, answer)
