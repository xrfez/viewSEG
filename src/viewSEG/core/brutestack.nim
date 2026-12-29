## Stacks one line of the survey fold grid into a new SEG-Y file.

import std/[math, options, os, strutils, times]
import parseSEG
import parseSEG/io/memsource
import parseSEG/model/[indexwalk, traceindex]
import processSEG/[batch, core/timeshift, stack/binning, stack/nmo, stack/stack,
  velocity/model]
import cmpgather, cutfile, edits, filejobs, filesystem, itempool, jobs, join, processing,
  receivergather, recordtime, seismicopen, session, stationmoves, threads, tracerules,
  vendormaps

type
  StackLineKind* {.pure.} = enum
    ## Which part of the survey grid to stack.
    Inline, Crossline, Line2D

  StackLine* = object
    ## One row or column of the survey grid, or the whole 2D line.
    kind*: StackLineKind ## An inline or crossline needs a 3D grid, Line2D a 2D one.
    index*: Natural      ## Zero-based inline or crossline index. Unused for Line2D.

  BruteStackFile* = object
    ## One recording and its own edits.
    path*: string     ## Opened read-only. The summary names up to five skipped files.
    kills*: seq[int]  ## Ascending source trace indices.
    edits*: FileEdits ## Additional kills, reversals, time shifts and own filters.

  BruteStackAsk* = object
    ## Inputs for one line of the survey fold grid.
    files*: seq[BruteStackFile]         ## Files in accumulation order.
    survey*: ptr SurveyGeometry         ## Read-only. The caller holds it until work returns.
    options*: JoinOptions               ## How to join survey positions to the recording's keys.
    moves*: StationMoves                ## Station positions applied after the survey join.
    grid*: Binning                      ## The project's survey fold grid.
    line*: StackLine                    ## The row, column or whole 2D line to stack.
    component*: Option[TraceSensor]     ## None selects all components.
    rules*: TraceRules                  ## Project kills, reversals and filters by station.
    projectUnit*: SurveyUnit            ## Unit of coordinates and velocities. Angles are refused.
    velocity*: seq[VelocityKnot]        ## Increasing positive times in ms, positive RMS velocities.
    stretchMute*: float64 = 0.3         ## Maximum fractional stretch. Inf disables the mute.
    folder*: string                     ## Output folder, created when a bin has fold.
    stem*: string                       ## File name with line and velocity, without .sgy.
    cacheDir*: string                   ## Recording index folder. Empty disables caching.
    memoryBudget*: int64 = 1'i64 shl 30 ## Estimated peak bytes for the stack job.
    workers*: Positive = 1              ## Sample prefetch and correction workers.

  BruteStackResult* = object
    ## The completed stack and its findings.
    path*: string       ## New SEG-Y file, empty when no bin has fold.
    said*: string       ## Trace counts, omitted recordings and limits of the written headers.
    filesStacked*: int  ## Files that gave at least one trace to the stack.
    tracesStacked*: int ## Traces added over all bins.
    binsWithFold*: int  ## Live bins. The file also has a dead trace for each empty bin.

  BruteStackReply* = proc (target: pointer; job: JobId; answer: sink BruteStackResult) {.
    nimcall, gcsafe.}
    ## Receives the answer on the job thread.

type
  LineGrid = object
    geometry, headers: Binning
    first, stride: int
    label: string

  Finding {.pure.} = enum
    NoPosition = "without a position or offset"
    Killed = "killed"
    BadAxis = "with missing samples or invalid timing"
    Interval = "at another sample interval (nothing resampled)"
    Start = "at a start that would need resampling"
    Decode = "unreadable"
    Muted = "without live samples after NMO"
    Filter = "with their own filter, stacked unfiltered"
    UnknownStart = "with an unknown start used as 0 ms"
    RoundedShift = "with a shift rounded to whole samples"
    HeaderPosition = "using a header position for at least one missing station"

  Counts = array[Finding, int]

  FileFindings = object
    counts: Counts
    unreadable: string
    problem: string ## The first error from opening the recording.
    contributed: bool
    empty: string   ## Why the file has no trace to look for on the line.
    offLine: bool   ## It has such traces and all are placed elsewhere.
    otherInterval: float64

  Selection = object
    ## Traces of one file for a single call of the stack, in file order.
    traces: seq[int]
    corrections: seq[TraceCorrection]

  Selections = array[bool, array[bool, Selection]]
    ## By whether the traces have their own filter, then by `Pick.headerPosition`.

  Pick = object
    trace, bin, samples: int
    dt, start, offset: float64
    correction: TraceCorrection
    unknownStart, filtered, roundedShift: bool
    headerPosition: bool ## The survey lacks one of its stations and no move places it.

  FileMemory = object
    ## Bytes held for one file. All zero when its scan failed.
    index, picks: int
    scan: int ## The most its scan held at once.

  FileScan = object
    picked: seq[Pick]
    stamp: FileInfo
    counts: Counts
    problem: string
    traces: int           ## In the file, of any kind.
    memory: FileMemory
    selected, onLine: int ## Live traces of the component, and those of them in a bin of the line.

  ReadyFile = object
    index: int
    stamp: FileInfo
    compatible: int

  ScanArgs = object
    ask: ptr BruteStackAsk
    line: LineGrid
    ready: ptr seq[ReadyFile] ## Nil during header preflight.

  Axis = object
    dt, first, lo, hi: float64 ## Time anchor in ms, bounds in samples relative to it.
    inSamples: int

func lineLabel(ask: BruteStackAsk): string =
  result = case ask.line.kind
    of Inline: "inline"
    of Crossline: "crossline"
    of Line2D: "2D line"
  if ask.grid.kind == bnGrid and ask.grid.len > 0:
    case ask.line.kind
    of Inline:
      if ask.line.index < ask.grid.inlines:
        result = "inline " & $ask.grid.location(ask.line.index * ask.grid.crosslines).inline
    of Crossline:
      if ask.line.index < ask.grid.crosslines:
        result = "crossline " & $ask.grid.location(ask.line.index).crossline
    of Line2D: discard

func bruteStackSpec*(ask: BruteStackAsk): JobSpec =
  ## A background job that opens its own files.
  JobSpec(title: "Brute stack " & ask.lineLabel, lane: jlBackground)

proc lineGrid(ask: BruteStackAsk): LineGrid =
  let grid = ask.grid
  result = LineGrid(label: ask.lineLabel, stride: 1)
  case ask.line.kind
  of Line2D:
    if grid.kind != bnLine:
      raise newException(RefusedJobError, "Choose the 2D line of a 2D survey grid.")
    result.geometry = grid
    result.headers = cdpBinning(1, grid.len)
  of Inline, Crossline:
    if grid.kind != bnGrid:
      raise newException(RefusedJobError, "Choose an inline or crossline of a 3D survey grid.")
    let alongInline = ask.line.kind == Inline
    let count = if alongInline: grid.inlines else: grid.crosslines
    if ask.line.index >= count:
      raise newException(RefusedJobError, "Choose a line inside the survey grid.")
    let ni = if alongInline: 1 else: grid.inlines
    let nc = if alongInline: grid.crosslines else: 1
    result.first = ask.line.index * (if alongInline: grid.crosslines else: 1)
    result.stride = if alongInline: 1 else: grid.crosslines
    let loc = grid.location(result.first)
    var di, dc = 1.0
    var clockwise = true
    if ni > 1:
      let next = grid.location(result.first + grid.crosslines)
      di = next.inline - loc.inline
      let az = degToRad(grid.azimuthDeg)
      clockwise = (next.x - loc.x) * cos(az) - (next.y - loc.y) * sin(az) > 0
    if nc > 1:
      dc = grid.location(result.first + 1).crossline - loc.crossline
    result.geometry = gridBinning(loc.x, loc.y, grid.azimuthDeg, grid.crosslineSpacing,
      grid.inlineSpacing, ni, nc, loc.inline, loc.crossline, clockwise, di, dc)
    result.headers = inlineCrosslineBinning(1, ni, 1, nc)

func indexOnLine(line: LineGrid; bin: int): int {.inline.} =
  let delta = bin - line.first
  result = -1
  if delta >= 0 and delta mod line.stride == 0:
    let i = delta div line.stride
    if i < line.headers.len: result = i

func finite(x: float64): bool {.inline.} = x.classify notin {fcNan, fcInf, fcNegInf}

proc velocityOf(pairs: seq[VelocityKnot]): VelocityFunction =
  if pairs.len == 0:
    raise newException(RefusedJobError, "Enter at least one time-velocity pair.")
  var previous = 0.0
  for i, pair in pairs:
    if not (pair.tMs.finite and pair.vrms.finite and pair.tMs > 0 and pair.vrms > 0):
      raise newException(RefusedJobError,
        "Time and velocity in pair " & $(i + 1) & " must be finite and above zero.")
    if pair.tMs <= previous:
      raise newException(RefusedJobError, "Times must rise from one velocity pair to the next.")
    previous = pair.tMs
  result = rmsVelocity(pairs)

func measurementSystem(unit: SurveyUnit): int16 =
  ## The SEG-Y code for `unit`. Raises `RefusedJobError` for an angle.
  case unit
  of suNotGiven: result = 0
  of suMetres: result = 1
  of suFeet, suUsFeet: result = 2
  of suDegrees, suArcSeconds, suDms:
    raise newException(RefusedJobError, "Brute stack needs a survey grid in units of distance.")

proc atHeaderPosition(ask: BruteStackAsk; key: TraceKeys): bool =
  ## Whether the survey lacks a station of the joined `key` and no move places it. The join's
  ## change marks cannot tell: it leaves a position alone that the header already gives.
  template stations: untyped = ask.survey[].table
  var place: Coordinates
  if not stations.sources.stationAt(key.srcLine, key.srcPoint, key.srcIndex, place):
    result = true
  elif not stations.receivers.stationAt(key.rcvLine, key.rcvPoint, key.rcvIndex, place):
    let receiver = StationKey(line: key.rcvLine, point: key.rcvPoint, index: key.rcvIndex)
    result = ask.moves.moveInForce(receiver, key.shotTime).isNone
  else:
    result = false

func sameStamp(a, b: FileInfo): bool {.inline.} =
  a.id == b.id and a.size == b.size and a.lastWriteTime == b.lastWriteTime

proc requireKeyOnly(path: string; progress: Progress) =
  # parseSEG's normal open demultiplexes SEG-D samples. Check for such records
  # through its header-only index before using that open.
  var f: File
  if not fs.open(f, path):
    raise newException(IOError, "the recording could not be opened")
  var head: array[8192, byte]
  let count =
    try: fs.readBuffer(f, path, addr head[0], head.len)
    finally: f.close()
  if count > 0:
    if detectKind(head.toOpenArray(0, count - 1)) == skSegd:
      fs.mappedRead(path, headers = true)
      let src = openMemFileSource(path)
      defer: src.close()
      let index = buildIndex(src, skSegd, progress = progress)
      for record in index.segdRecords:
        if record.multiplexed:
          raise newException(IOError, "multiplexed SEG-D needs a demultiplexed copy to stack")

proc checkFatal(log: DiagLog) =
  for d in log:
    if d.severity == sevFatal:
      raise newException(IOError, d.msg)

proc scan(it: ItemContext; args: ptr ScanArgs; index: int): FileScan {.nimcall, gcsafe.} =
  it.checkCancelled()
  let ask = args.ask
  let preparing = args.ready == nil
  let i = if preparing: index else: args.ready[][index].index
  template input: untyped = ask.files[i]
  {.cast(gcsafe).}:
    let stamp = fs.getFileInfo(input.path)
    if preparing:
      let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
        it.progress(done, total)
      requireKeyOnly(input.path, progress)
    elif not stamp.sameStamp(args.ready[][index].stamp):
      raise newException(IOError, "the recording changed after its time axis was read")
    var s = openKeys(input.path, ask.cacheDir, it)
    defer:
      s = nil
      clearCycleRoots()
    let file = s.filePtr
    if file[].kind == skUnknown:
      checkFatal(file[].log)
    for d in file[].log:
      if d.severity in {sevError, sevFatal}:
        result.problem = firstLine(d.msg)
        break
    discard it.joinCmpKeys(file, ask.survey, ask.options, ask.moves)
    result.traces = file[].len
    let rulesKill = ask.rules.anyKill
    for t, bin, key in it.cmpKeys(file[], ask.grid, ask.component):
      inc result.selected
      if bin == cmpUnplaced:
        inc result.counts[NoPosition]
      else:
        let local = args.line.indexOnLine(bin)
        if local >= 0:
          inc result.onLine
          let offset = key.cmpOffset
          let samples = int(file[].index.entries[t].numSamples)
          if cmpKilled(file[], t, input.kills, ask.rules, rulesKill) or
              input.edits.has(teKilled, t):
            inc result.counts[Killed]
          elif not offset.finite:
            inc result.counts[NoPosition]
          elif samples <= 0 or not (key.intervalUs > 0 and key.intervalUs < Inf) or
              key.t0Ms in [Inf, -Inf]:
            inc result.counts[BadAxis]
          else:
            var pick = Pick(trace: t, bin: local, offset: offset, samples: samples,
              dt: key.intervalUs, start: key.t0Ms, unknownStart: s.startUnknown(t))
            if not preparing:
              let reversed = (input.edits.has(teReversed, t) or
                ask.rules.ruleHolds(file[], t, rkReversed)) xor input.edits.allReversed
              let (shiftMs, dtMs) = (input.edits.shiftOf(t), pick.dt / 1000)
              # A stored shift is positive later, processSEG's correction positive earlier.
              pick.correction = TraceCorrection(polarity: (if reversed: -1 else: 1),
                shiftSamples: wholeSamples(-shiftMs, dtMs))
              pick.roundedShift = abs(shiftMs - snappedShiftMs(shiftMs, dtMs)) > 1e-6 * dtMs
              pick.filtered = input.edits.hasFilter(t) or ask.rules.ruleHolds(file[], t, rkFilter)
              pick.headerPosition = ask[].atHeaderPosition(key)
            result.picked.add pick
    if not stamp.sameStamp(fs.getFileInfo(input.path)):
      raise newException(IOError, "the recording changed while its keys were read")
    result.stamp = stamp
    # The join copies the keys a chunk at a time and lists the traces the survey does not
    # place. A growing list has room for up to twice its length. Both are freed before the
    # first pick.
    let joining = min(result.traces, JoinPlanChunk) * sizeof(TraceKeys) +
      2 * result.traces * sizeof(int)
    result.memory.index = file[].index.keys.capacity * sizeof(TraceKeys) +
      file[].index.entries.capacity * sizeof(TraceEntry)
    result.memory.picks = result.picked.capacity * sizeof(Pick)
    result.memory.scan = result.memory.index + max(joining, result.memory.picks)

func samplesFromAnchor(axis: Axis; pick: Pick): float64 {.inline.} =
  (pick.start - axis.first) * 1000 / axis.dt

func aligned(offset: float64): bool {.inline.} =
  abs(offset - round(offset)) <= 1e-6

proc planAxis(axis: var Axis; picked: seq[Pick]; found: var FileFindings): int =
  ## Counts compatible picks and sizes the full span without reading samples.
  for pick in picked:
    if axis.inSamples == 0:
      axis.dt = pick.dt
      axis.first = pick.start
    if pick.dt != axis.dt:
      if found.counts[Interval] == 0: found.otherInterval = pick.dt
      inc found.counts[Interval]
    else:
      let offset = axis.samplesFromAnchor(pick)
      if not offset.aligned:
        inc found.counts[Start]
      else:
        let first = round(offset)
        axis.lo = min(axis.lo, first)
        axis.hi = max(axis.hi, first + float64(pick.samples))
        axis.inSamples = max(axis.inSamples, pick.samples)
        inc result

proc addMemory(bytes: var int; count, itemSize: int) =
  if count > (high(int) - bytes) div itemSize:
    raise newException(ValueError, "the size overflows")
  bytes += count * itemSize

func memoryWords(bytes: int): string =
  "The estimate is " & $bytes & " bytes."

proc checkMemory(ask: BruteStackAsk; line: LineGrid; axis: Axis; memory: seq[FileMemory];
    ready: seq[ReadyFile]; opts: var BruteStackOptions): int =
  const
    # A trace and its correction in a growing list with room for up to twice its length.
    # processSEG copies the traces and finds their corrections through a table of up to
    # three slots for each, a slot being a hash, a key and a value.
    SelectedBytes = 2 * (sizeof(int) + sizeof(TraceCorrection)) + sizeof(int) +
      3 * 3 * sizeof(int)
  let bins = line.geometry.len
  let prefix = "The line has " & $bins & " bins. "
  let budget = "The budget is " & $ask.memoryBudget &
    (if ask.memoryBudget == 1: " byte." else: " bytes.")
  try:
    let span = axis.hi - axis.lo
    if not (span < float64(high(int))):
      raise newException(ValueError, "the time span is too large")
    opts.samples = int(span)
    opts.startMs = axis.first + axis.lo * (axis.dt / 1000)
    result = bruteStackMemory(float32, bins, opts.samples, axis.inSamples, opts.workers,
      opts.chunkTraces, opts.maxRingBytes, opts.velocityCacheBytes)
    # A scan joins a file, then collects its picks (`FileMemory.scan` is the larger). The
    # estimate is the largest of these moments:
    # - Before the plan, a scan beside the picks of the file before. The kernel holds nothing
    #   yet, nor does it in the first scan of the second pass, which holds no more.
    # - A file's traces stacked: the kernel, the index, picks and selections, beside the scan
    #   of the next ready file or alone. That scan without the stacked file holds less.
    var scanning, stacking = 0
    for i, file in memory:
      scanning = max(scanning, file.scan + (if i > 0: memory[i - 1].picks else: 0))
    for i, file in ready:
      let held = memory[file.index].index + memory[file.index].picks +
        file.compatible * SelectedBytes
      stacking = max(stacking, held +
        (if i < ready.high: memory[ready[i + 1].index].scan else: 0))
    result.addMemory(stacking, 1)
    result = max(result, scanning)
    result.addMemory(ready.capacity, sizeof(ReadyFile))
    result.addMemory(ask.files.len, sizeof(FileFindings) + sizeof(FileMemory))
  except ValueError:
    raise newException(RefusedJobError, prefix & "The memory estimate overflows. " & budget)
  if int64(result) > ask.memoryBudget:
    raise newException(RefusedJobError, prefix & memoryWords(result) & " " & budget)

iterator names(base, extension: string): string =
  yield base & extension
  var n = 2
  while true:
    yield base & " " & $n & extension
    inc n

proc claimPart(base: string): string =
  for path in names(base, ".part"):
    if fs.createExclusive(path):
      return path

proc writeSection(part: string; stack: StackResult[float32]; system: int16): string =
  let log = writeStack(part, stack, SegyOutputOptions(measurementSystem: system))
  checkFatal(log)

  # All bins share one delay. Read its representation once, without duplicating the
  # writer's choice of SEG-Y time scalar or building an index for the section.
  fs.mappedRead(part, headers = true)
  let src = openMemFileSource(part)
  defer: src.close()
  var reader = openSegy(src, headersOnly = true)
  var trace: SegyTrace
  if not reader.readTrace(trace):
    raise newException(IOError, "Cannot read the first trace of the written stack.")
  let delay = reader.file.traceKeys(trace).t0Ms
  result = ""
  if abs(delay - stack.startMs) > 1e-6:
    result.add " The stack starts at " & $round(stack.startMs, 6) & " ms. SEG-Y stores " &
      $delay & " ms."
  for i in 0..<stack.binning.len:
    let loc = stack.binning.location(i)
    if loc.x == 0 and loc.y == 0:
      result.add " The centre of trace " & $(i + 1) &
        " is (0, 0). The reader treats that position as unknown."
      break

proc readStackKeys(ctx: JobContext; path, cacheDir: string; scan: FileScan; axis: Axis;
    headers: Binning; file: var SeismicFile; picked: var Selections; found: var Counts) =
  ## Opens `path` for samples with the line's bins in its keys and sorts its traces into `picked`.
  fs.unmappedFail(path)
  fs.mappedRead(path, headers = true)
  let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    ctx.progress(done, total)
  file = openSeismicFile(path, keys = true, progress = progress,
    opts = OpenOptions(cache: indexCacheFile(cacheDir, path), vendors: currentVendors()))
  if not scan.stamp.sameStamp(fs.getFileInfo(path)):
    raise newException(IOError, "the recording changed after its positions were read")
  for pick in scan.picked:
    if pick.dt == axis.dt:
      let offset = axis.samplesFromAnchor(pick)
      if offset.aligned:
        let t = pick.trace
        let loc = headers.location(pick.bin)
        template k: untyped = file.mindex.keys[t]
        k.ensemble = loc.cdp
        k.inline = loc.inline
        k.crossline = loc.crossline
        k.moveStart(pick.start)
        k.offset = pick.offset
        picked[pick.filtered][pick.headerPosition].traces.add t
        picked[pick.filtered][pick.headerPosition].corrections.add pick.correction
        inc found[UnknownStart], ord(pick.unknownStart)
        inc found[RoundedShift], ord(pick.roundedShift)

func plural(n: int; noun: string): string =
  $n & " " & noun & (if n == 1: "" else: "s")

func countWords(counts: Counts): seq[string] =
  for finding, n in counts:
    if n > 0:
      result.add n.plural("trace") & " " & $finding

proc summary(answer: BruteStackResult; title: string; files: seq[BruteStackFile];
    findings: seq[FileFindings]; intervalUs: float64; sectionWritten: bool;
        memory: string): string =
  result = title & " stacked " & answer.tracesStacked.plural("trace") & " from " &
    answer.filesStacked.plural("file") & " into " & answer.binsWithFold.plural("bin") &
    " with fold."
  if sectionWritten:
    result.add " The stack stores bin positions and leaves the source and receiver station " &
      "names blank."
  result.add memory
  var total: Counts
  var names: seq[string] = @[]
  var unreadable, empty, offLine = 0
  for i, found in findings:
    let words = countWords(found.counts)
    for kind, n in found.counts: inc total[kind], n
    if found.unreadable.len > 0: inc unreadable
    if found.empty.len > 0: inc empty
    let elsewhere = found.offLine and words.len == 0 and found.empty.len == 0
    inc offLine, ord(elsewhere)
    if not found.contributed and names.len < 5:
      var reasons = words
      if elsewhere: reasons.add "no trace on the line"
      if found.empty.len > 0: reasons.add found.empty
      if found.problem.len > 0: reasons.add found.problem
      if found.otherInterval > 0:
        reasons.add "other interval " & $(found.otherInterval / 1000) & " ms"
      if found.unreadable.len > 0:
        reasons.add "unreadable (" & found.unreadable & ")"
      names.add files[i].path.extractFilename & " (" & reasons.join(", ") & ")"
  var totals = countWords(total)
  if unreadable > 0:
    totals.add unreadable.plural("unreadable file")
  if empty > 0:
    totals.add empty.plural("file") & " without a trace to stack"
  if offLine > 0:
    result.add " " & $offLine & (if offLine == 1: " file has" else: " files have") &
      " no trace on the line."
  if totals.len > 0:
    result.add " Findings: " & totals.join(", ") & "."
    if total[Interval] > 0: result.add " Stack interval " & $(intervalUs / 1000) & " ms."
  let missing = files.len - answer.filesStacked
  if missing > 0:
    result.add " " & missing.plural("file") & " gave no trace. " & names.join(", ")
    if missing > names.len: result.add ", and " & (missing - names.len).plural("more file")
    result.add "."

proc bruteStackWork*(ask: sink BruteStackAsk; target: pointer;
    reply: BruteStackReply): JobWork {.jobMaker.} =
  ## Uses the first usable trace's interval and time grid. Compatible starts and lengths
  ## extend the window. Before decoding, checks the kernel and overlapping file buffers
  ## against the byte budget. Files stack in list order.
  ## Refuses a survey in an angle unit before it reads a file.
  ## Counts stacked traces using a header position for at least one missing station.
  ## Counts listed files that gave no trace and names up to five with their first read error.
  ## A recording that changes between passes or during accumulation fails the job.
  ## Reports a start rounded by SEG-Y and a bin centre read as unknown at (0, 0).
  ## Writes all bins to the first free `stem.sgy`, `stem 2.sgy`, ... in `folder` when any
  ## bin has fold. The caller keeps target alive until work returns. A failed or cancelled
  ## job gives no reply.
  var mine = ask
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    let velocity = velocityOf(mine.velocity)
    if mine.survey == nil:
      raise newException(RefusedJobError, "Import the survey (relations) to lay the bins.")
    if mine.survey[].relationCount(rdSource) == 0 and mine.survey[].relationCount(rdReceiver) == 0:
      raise newException(RefusedJobError, "Import the survey (relations) to lay the bins.")
    let system = measurementSystem(mine.projectUnit)
    if mine.folder.len == 0 or mine.stem.extractFilename != mine.stem or
        not isValidFilename(mine.stem):
      raise newException(RefusedJobError, "Choose a folder and a file name for the stack.")
    let line = lineGrid(mine)
    var opts: BruteStackOptions
    try:
      opts = initBruteStackOptions(nmo = initNmoParams(maxStretch = mine.stretchMute),
        workers = mine.workers)
    except ValueError as e:
      raise newException(RefusedJobError, e.msg)
    opts.velocityCacheBytes = 0 # A function has one velocity column.
    var velocityWords = newSeqOfCap[string](mine.velocity.len)
    for pair in mine.velocity: velocityWords.add $pair.tMs & " ms at " & $pair.vrms
    let title = "Brute stack " & line.label & " (" & velocityWords.join(", ") & ")"

    var axis: Axis
    var ready: seq[ReadyFile] = @[]
    var findings = newSeq[FileFindings](mine.files.len)
    var memory = newSeq[FileMemory](mine.files.len)
    var args = ScanArgs(ask: addr mine, line: line)
    # The slot is freed before take runs. During take only the next file can enter.
    let twoFiles = ItemOptions(window: 1)
    ctx.setPhase "checking stack headers"
    proc prepare(i: int; outcome: sink ItemOutcome[FileScan]) {.gcsafe.} =
      if outcome.ok:
        template read: untyped = outcome.value
        findings[i].counts = read.counts
        findings[i].problem = read.problem
        findings[i].offLine = read.onLine == 0
        memory[i] = read.memory
        if read.traces == 0:
          findings[i].empty = "without traces"
        elif read.selected == 0:
          findings[i].empty =
            if mine.component.isSome: "without a live trace of the component"
            else: "without a live trace"
        let compatible = axis.planAxis(read.picked, findings[i])
        if compatible > 0:
          ready.add ReadyFile(index: i, stamp: read.stamp, compatible: compatible)
      elif outcome.failure.cancelled:
        raise newException(JobCancelledError, "cancelled")
      else:
        findings[i].unreadable = firstLine(outcome.failure.msg)

    if ctx.parallelItems(mine.files.len, addr args, scan, prepare, twoFiles).stopped:
      raise newException(JobCancelledError, "cancelled")
    var answer = BruteStackResult()
    let base = mine.folder / mine.stem
    var part, precision, estimate = ""
    defer:
      if part.len > 0: fs.removeFile(part)
    if ready.len > 0:
      estimate = " " & memoryWords(mine.checkMemory(line, axis, memory, ready, opts))
      args.ready = addr ready
      var acc: StackAccumulator[float32]
      proc take(i: int; outcome: sink ItemOutcome[FileScan]) {.gcsafe.} =
        let j = ready[i].index
        let path = mine.files[j].path
        if outcome.ok:
          var file: SeismicFile
          defer: file.close()
          var picked: Selections
          var counted: Counts
          try:
            ctx.setPhase "opening stack samples from " & path.extractFilename
            ctx.checkCancelled()
            {.cast(gcsafe).}:
              readStackKeys(ctx, path, mine.cacheDir, outcome.value, axis, line.headers,
                file, picked, counted)
            fs.unmappedFail(path)
            fs.mappedRead(path)
          except SegCancelledError:
            raise newException(JobCancelledError, "cancelled")
          except JobCancelledError:
            raise
          except CatchableError as e:
            raise newException(IOError, path.extractFilename & " — " & firstLine(e.msg))
          ctx.setPhase "stacking " & path.extractFilename
          ctx.checkCancelled()
          let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
            when defined(testJobOrder):
              if done < total: ctx.setPhase("stacked a chunk")
            ctx.progress(done, total)
          var stacked = 0
          # The accumulator only counts what a call left out, so the traces to be counted
          # once added go in by calls of their own.
          for filtered in false..true:
            for headerPosition in false..true:
              template part: untyped = picked[filtered][headerPosition]
              if part.traces.len > 0:
                let (failed, skipped) = (acc.failed, acc.skipped)
                try:
                  {.cast(gcsafe).}:
                    acc.bruteStackInto(file, part.traces, line.headers, velocity, opts,
                      part.corrections, progress)
                except SegCancelledError:
                  raise newException(JobCancelledError, "cancelled")
                ctx.checkCancelled()
                let (undecoded, muted) = (acc.failed - failed, acc.skipped - skipped)
                let added = part.traces.len - undecoded - muted
                inc counted[Decode], undecoded
                inc counted[Muted], muted
                if filtered: inc counted[Filter], added
                if headerPosition: inc counted[HeaderPosition], added
                inc stacked, added
          # A mapped read past a cut can give zeros. Neither those nor sums made
          # from a changed recording can be taken back out of the accumulator.
          let cut = cutWhy(file)
          if cut.len > 0:
            raise newException(IOError, path.extractFilename & " — " & cut)
          if not outcome.value.stamp.sameStamp(fs.getFileInfo(path)):
            raise newException(IOError, path.extractFilename & " changed while it was stacked.")
          findings[j].contributed = stacked > 0
          inc answer.filesStacked, ord(findings[j].contributed)
          for kind, n in counted: inc findings[j].counts[kind], n
        elif outcome.failure.cancelled:
          raise newException(JobCancelledError, "cancelled")
        else:
          raise newException(IOError, path.extractFilename & " — " & firstLine(
              outcome.failure.msg))

      ctx.setPhase "placing traces on the stack line"
      if ctx.parallelItems(ready.len, addr args, scan, take, twoFiles).stopped:
        raise newException(JobCancelledError, "cancelled")
      if acc.dtMs > 0:
        ctx.setPhase "making the stacked section"
        {.cast(gcsafe).}:
          var stack = acc.finishBruteStack(line.headers)
          # The processing headers gave each row an exact dense bin index. Publish the
          # corresponding survey numbers and centres, including the original numbering gaps.
          stack.binning = line.geometry
          answer.tracesStacked = stack.stacked
          for fold in stack.binTraces:
            inc answer.binsWithFold, ord(fold > 0)
          if answer.binsWithFold > 0:
            try:
              fs.createDir(mine.folder)
              part = claimPart(base)
              ctx.setPhase "writing the stack"
              precision = writeSection(part, stack, system)
            except CatchableError as e:
              raise newException(IOError, "Cannot write " & base & ".sgy. " & firstLine(e.msg))
    answer.said = summary(answer, title, mine.files, findings, axis.dt, part.len > 0, estimate) &
      precision
    clearCycleRoots()
    ctx.setPhase "publishing the stack"
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    if part.len > 0:
      for dest in names(base, ".sgy"):
        if fs.moveNoReplace(part, dest):
          part = ""
          answer.path = dest
          break
    reply(target, ctx.id, answer)
