## Collects a common-midpoint bin as an in-memory seismic session.

import std/[algorithm, math, options, os, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG/core/rows
import processSEG/stack/binning
import cutfile, filejobs, filesystem, identity, itempool, jobs, join, memoryjobs, receivergather,
  session, stationmoves, surveyjobs, threads, tracerules, vendormaps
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
    component*: Option[TraceSensor] ## None selects all components.
    rules*: TraceRules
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
    keys: TraceKeys
    groups: set[JoinGroup]
    base: Option[ReceiverBase]
    trace, samples: int
    killed: bool

  FileScan = object
    candidates: seq[Candidate]
    unplaced, matches, badInterval: int
    interval: float64
    identity: FileIdentity
    modified: Time
    traceCount: int

  ScanArgs = object
    ask: ptr CmpGatherAsk
    bin, maxTraces: int

  SampleRow = typeof(readTraces(default(SeismicFile), [0], 0..0))

  Row = object
    trace: Candidate
    source: int32
    samples: SampleRow

static:
  doAssert plainData(FileScan)

const CancelEvery = 4096

func cmpGatherSpec*(ask: CmpGatherAsk): JobSpec =
  ## The background job opens its own files, independently of open sessions.
  JobSpec(title: "CMP gather " & $ask.inline & "/" & $ask.crossline, lane: jlBackground)

func finite(x: float64): bool {.inline.} = x.classify notin {fcNan, fcInf, fcNegInf}

proc scan(it: ItemContext; args: ptr ScanArgs; index: int): FileScan {.nimcall, gcsafe.} =
  let ask = args.ask
  template source: untyped = ask.files[index]
  var s: Session = nil
  try:
    {.cast(gcsafe).}:
      s = openKeys(source.path, ask.cacheDir, it)
      let file = s.filePtr
      if file[].kind == skUnknown:
        raise newException(IOError, "the recording format could not be read")
      let reportJoin = proc (done, total: int): bool {.gcsafe, raises: [].} =
        it.progress(done, total)
      let joined = joinOwnFile(file, ask.survey, ask.options, ask.moves, reportJoin)
      let rulesKill = ask.rules.anyKill
      result = FileScan(traceCount: file[].len)
      for t in 0..<file[].len:
        if t mod CancelEvery == 0 and not it.progress(t, file[].len): it.checkCancelled()
        var k = file[].traceKeys(t)
        if k.status in {tsLive, tsUnknown} and
            (ask.component.isNone or sensorsMatch(sensorOf(file[].kind, k), ask.component.get)):
          if not (finite(k.cmpX) and finite(k.cmpY)):
            k.deriveGeometry()
          if not (finite(k.cmpX) and finite(k.cmpY)):
            inc result.unplaced
          elif ask.grid.binAt(k.cmpX, k.cmpY) == args.bin:
            let samples = int(file[].index.entries[t].numSamples)
            if samples <= 0 or not (k.intervalUs > 0 and k.intervalUs < Inf):
              inc result.badInterval
            else:
              if result.interval == 0: result.interval = k.intervalUs
              if k.intervalUs != result.interval:
                inc result.badInterval
              else:
                inc result.matches
                if result.candidates.len < args.maxTraces:
                  let base = joined.bases.binarySearch(t, proc (b: ReceiverBase; i: int): int =
                    cmp(b.index, i))
                  let killed = source.kills.binarySearch(t) >= 0 or
                    (rulesKill and ask.rules.ruleHolds(file[], t, rkKilled))
                  result.candidates.add Candidate(keys: k, groups: file[].index.joinedGroups(t),
                    trace: t, samples: samples, killed: killed,
                    base: if base >= 0: some(joined.bases[base]) else: none(ReceiverBase))
      if result.candidates.len > 0:
        result.identity = quickIdentity(source.path, result.modified)
        if result.identity.size != s.size or result.modified != s.modified:
          raise newException(IOError, "it changed while its positions were read")
  finally:
    s = nil
    clearCycleRoots()

proc readSamples(ctx: JobContext; path, cacheDir: string; scan: FileScan;
    kept: int; source: int32; look: var SourceLook): seq[Row] =
  # The key scan closed its file. Check the stamp before reopening for samples.
  let before = fs.getFileInfo(path)
  if before.size != scan.identity.size or before.lastWriteTime != scan.modified:
    raise newException(IOError, "it changed after its positions were read")
  fs.unmappedFail(path)
  fs.mappedRead(path)
  let cache = indexCacheFile(cacheDir, path)
  let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    ctx.progress(done, total)
  var file = openSeismic(path, progress = progress,
    opts = OpenOptions(cache: cache, vendors: currentVendors()))
  defer: file.close()
  result = newSeqOfCap[Row](kept)
  for i in 0..<kept:
    ctx.checkCancelled()
    let row = scan.candidates[i]
    if not file.inMemory: fs.mappedRead(path)
    var log: DiagLog
    let samples = file.readTraces([row.trace], 0..<row.samples, log)
    let cut = cutWhy(file)
    if cut.len > 0:
      raise newException(IOError, cut)
    if log.hasErrors:
      raise newException(IOError, "a trace could not be read")
    result.add Row(trace: row, source: source, samples: samples)
  look = SourceLook(path: path, traces: scan.traceCount)
  look.identity = quickIdentity(path, look.modified)
  if look.identity != scan.identity or look.modified != scan.modified:
    raise newException(IOError, "it changed after its positions were read")

func compareOffset(a, b: Row): int =
  let x = if a.trace.keys.offset.isNaN: Inf else: a.trace.keys.offset
  let y = if b.trace.keys.offset.isNaN: Inf else: b.trace.keys.offset
  result = cmp(x, y)

proc build(ctx: JobContext; title: string; bin: int; rows: var seq[Row]; paths: seq[string];
    killed: var seq[int]): Session =
  # Stable sort keeps ties in file order, then trace order.
  rows.sort(compareOffset)
  let key = freshGatherKey(title)
  var writer = openSeismicWriterBytes(SegyOutputOptions(traceSorting: 2), key)
  var fileOf, traceOf = newSeq[int32](rows.len)
  var moved: seq[ReceiverBase] = @[]
  for i, row in rows.mpairs:
    ctx.checkCancelled()
    # The CMP bin is one record. Source records are reachable through trace provenance.
    row.trace.keys.ensemble = float64(bin + 1)
    row.trace.keys.record = row.trace.keys.ensemble
    let samples = rowBlock(row.samples).rowPtr(0)
    writer.writeTrace(row.trace.keys, samples.toOpenArray(0, row.trace.samples - 1))
    reset(row.samples)
    (fileOf[i], traceOf[i]) = (row.source, int32(row.trace.trace))
    if row.trace.killed: killed.add i
    if row.trace.base.isSome:
      var base = row.trace.base.get
      base.index = i
      moved.add base
  let bytes = writer.finishBytes()
  let size = int64(bytes.len)
  var file = openSeismicBytes(bytes, key, keys = true)
  for i, row in rows:
    file.mindex.keys[i] = row.trace.keys
    file.mindex.markJoined(i, row.trace.groups)
  result = newSession(key, file, size, getTime())
  result.asGathered(title, paths, fileOf, traceOf, moved = moved)

proc note(findings: var string; path, problem: string) =
  findings.add " " & path.extractFilename & " (" & problem & ")."

func traces(n: int): string = $n & (if n == 1: " trace" else: " traces")

proc cmpGatherWork*(ask: sink CmpGatherAsk; target: pointer;
    reply: CmpGatherReply): JobWork {.jobMaker.} =
  ## Collects live or unknown-status traces in one survey bin, including killed traces.
  ## Keeps a prefix in file and trace order within the limits, then sorts it by offset.
  ## The first contributing file sets the sample interval. Source sample axes stay intact.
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
    var rows: seq[Row] = @[]
    var paths: seq[string] = @[]
    var answer = CmpGatherResult()
    var findings = ""
    var interval = 0.0
    var bytes = 0'i64
    var full = false

    proc take(i: int; outcome: sink ItemOutcome[FileScan]) {.closure, gcsafe.} =
      ctx.checkCancelled()
      let path = mine.files[i].path
      if outcome.ok:
        let part = outcome.value
        assert part.candidates.len <= maxTraces, "the file scan exceeds the candidate limit"
        if part.unplaced > 0:
          findings.note(path, traces(part.unplaced) & " without a position")
        if part.badInterval > 0:
          findings.note(path, traces(part.badInterval) & " with missing samples or a different " &
            "sample interval within the file")
        if part.matches > 0:
          if interval > 0 and part.interval != interval:
            findings.note(path, traces(part.matches) & " left out at " &
              $(part.interval / 1000) & " ms, gather interval " & $(interval / 1000) &
              " ms, nothing is resampled")
          else:
            var kept = 0
            var nextBytes = bytes
            var limited = full
            for candidate in part.candidates:
              if full or rows.len + kept >= maxTraces or
                  int64(candidate.samples) * sizeof(float32) > maxBytes - nextBytes:
                limited = true
                break
              nextBytes += int64(candidate.samples) * sizeof(float32)
              inc kept
            if part.matches > kept:
              findings.note(path, traces(part.matches - kept) & " beyond the limits")
            if kept > 0:
              try:
                var look = SourceLook()
                ctx.setPhase "reading samples from " & path.extractFilename
                {.cast(gcsafe).}:
                  rows.add readSamples(ctx, path, mine.cacheDir, part, kept, int32(paths.len), look)
                bytes = nextBytes
                interval = part.interval
                full = limited
                paths.add path
                answer.looks.add look
              except SegCancelledError:
                raise newException(JobCancelledError, "cancelled")
              except JobCancelledError:
                raise
              except CatchableError as e:
                findings.note(path, e.msg)
              ctx.setPhase "scanning for " & title
            else:
              full = limited
      elif outcome.failure.cancelled:
        raise newException(JobCancelledError, "cancelled")
      else:
        findings.note(path, outcome.failure.msg)

    ctx.setPhase "scanning for " & title
    let ran = ctx.parallelItems(mine.files.len, addr args, scan, take,
      ItemOptions(cost: costs, budget: budget))
    if ran.taken < mine.files.len:
      raise newException(JobCancelledError, "cancelled")
    if rows.len > 0:
      ctx.setPhase "making the CMP gather"
      {.cast(gcsafe).}:
        lookUpSources(answer.looks, mine.access)
        answer.session = build(ctx, title, bin, rows, paths, answer.killed)
    answer.said = title & " gathered " & traces(rows.len) & " from " & $paths.len &
      (if paths.len == 1: " file." else: " files.") & findings
    clearCycleRoots()
    ctx.setPhase "publishing the CMP gather"
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    reply(target, ctx.id, answer)
