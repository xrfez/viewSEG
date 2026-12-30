## Cuts one continuous recording into one record per shot and writes it to a
## real file. A background job (`cutGatherWork`): the source is never
## modified, and only its sample windows are read, one source trace at a
## time, through the sliding buffer of `cutgather` (a sample is decoded once,
## however many shot windows cover it).
##
## The output has one record per shot whose start lies inside the recording. A shot
## whose start is outside is counted and named, not written; when every shot is
## outside, nothing is written. The record holds the recording's
## components (the receivers of the plan) as its traces, channel 1 to the
## number of components. The record number is the shot's file number when
## every shot has a usable one that increases in time order, else 1 to N in
## time order. The result says which.
##
## SEG-D headers built from trace keys are Rev 3 with time zero at the shot. A slice
## at the shot without correlation can copy eligible SEG-D headers, keeping the source
## revision and subtracting the channel-set delay from the first sample's time to set
## the record time. SEG-Y stores the exact start in its delay and time scalar.
## A point index that does not fit the writer is written as 0 and counted only for
## shots that are written.
##
## The plan is made once for the run. One thread does everything: the job's
## own. Shots are cut in time order; after each shot every overlap between
## recording segments that can be compared is compared and the buffer drops
## the samples no later shot reads.
##
## An existing destination is refused before any work. So is a slice whose
## smallest allowed size does not fit in the folder: an exact figure when
## those bytes exceed what is free, a carried figure (within 5% either way)
## when even its low end does. Nothing is created, not even a part file, and
## the result names the folder. The writer is otherwise given a part file
## beside the destination
## (`<name>.part-<random>`, created exclusively so it is ours);
## `fs.moveNoReplace` moves it onto the destination at the end. A cancel or a
## failure removes only the part file (and the writer's own temporary file).
## A read that fails leaves its piece as zeros, and the result counts the
## samples and the shots affected; a source cut short while it is open fails
## the job, since the output would look complete.
##
## Progress is in bytes: the writer reports none, so the bytes of a shot are
## counted from the size estimate as the shot is written, and the result has
## the file's size at the end.
##
## A count of the shots a slice would write (`startHeldCount`) reads the open
## file once and keeps its streams, so a later count of the same file, for
## another log, length or alignment, does not read it again. The window holds
## the cache and never copies the streams. Closing the window cancels a count
## still running. While it plans, the count checks for a cancel between batches
## of shots, so a large log does not run the plan to the end after one.

import std/[math, options, os, random, sequtils, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG
import processSEG/continuous/slice
import processSEG/core/[rows, workspace]
import cutcarry, cutcorrelate, cutfile, cutfills, cutgather, cutheaders, cutpipe,
    correlatejobs, filesystem, jobs, outputbinary, outputjobs, outputtext, outputunit,
    recordingkind,
    references, segmentclock, shotlog, threads, vendormaps, writeest

const
  NamedMax* = 5   ## how many overlaps and timing issues the result names
  DetailEvery = initDuration(milliseconds = 100)
  CountBatch = 64 ## shots planned between cancel checks
  CarryEitherWay = 20
    ## A carried slice's counted bytes are within 5% either way of what is written.

type
  CutResult* = object
    ## What a cut found. Filled when the job ends, including when it fails or
    ## is cancelled (then only `path`, `reason` and `removed` are set).
    ok*: bool
    path*, reason*: string
    removed*: bool ## the partial file of ours was removed
    shotsWritten*: int
    shotsDropped*: int ## rows of the log without a time
    shotsOutside*: int
      ## shots whose record does not start inside the recording (not written)
    outsideNamed*: seq[string] ## the first few of those, by file number or time
    duplicateTimes*: int ## shots with the time of the shot before them (kept)
    recordsFromFileNumbers*: bool
      ## true: the record numbers are the shots' file numbers; false: 1 to N
    pointIndexOutOfRange*: int
      ## written shots whose point index does not fit the writer (written as 0)
    fills*: FillNotes
      ## the filter, gain and sensor facts of the recording that the keys-built output took
      ## or has no place for
    fillOutput*: string ## where the facts with no place would have gone ("SEG-Y revision 2.1")
    provenanceIn*: string
      ## where the output says it was sliced, by which program, from which files ("the
      ## textual header"); "" when it does not
    unitNote*: string ## The recording and survey positions use different units.
    headerNotes*: seq[string]
      ## what the project's text template and binary set did in the SEG-Y output, as sentences
    textReplaced*: int
      ## characters of the file names that the output's character set cannot hold ("?")
    carried*: bool
      ## SEG-D from SEG-D: the output is in the source's revision, made of the
      ## source's own headers (`cutcarry`)
    sourceFormat*: int
      ## a carried output whose source samples are not IEEE float32: the source's format code
    revision*: string ## the revision of a carried output, "Rev 2.1"
    startRewritten*: int ## carried traces whose vendor start time was set to the slice's
    startMissing*: int ## carried traces with no vendor start time to set
    triggerRewritten*: int ## carried traces whose vendor trigger time was set to the slice's
    triggerLeft*: int ## carried traces with a vendor trigger time that was left as carried
    fallbackWhy*: string
      ## a SEG-D source cut into SEG-D whose headers were built from the options: why
    carryNotes*: seq[string] ## what a carried output keeps or has no place for, as sentences
    sourceXyDropped*: bool
      ## a carried Rev 2 output of shots that have source coordinates, which its
      ## headers have no place for
    shotsRefused*: int ## shots the writer refused (carried output); they are left out
    refusals*: seq[string] ## the first few reasons, with the shot's record number
    components*: int ## traces per record
    order*: CutOrder ## the order the traces of a record were written in
    orderCarried*: bool
      ## a grouped order was asked for, but the output keeps the recording's headers and so
      ## its order
    orderUncoded*: bool
      ## a grouped order was asked for, but no component is coded: the recording's order
    samples*: int ## samples per trace written
    correlatedWith*: string
      ## the stored sweep every record was correlated with ("" when none); `samples` is then the
      ## listen time
    sweepSamples*: int ## the sweep's length, in samples
    samplesRead*: int ## source samples decoded, each once (not shots x window)
    overlapsCompared*, overlapsMatched*, overlapsMismatched*: int
    overlapsNotRead*: int
      ## overlaps between two traces the records read whose samples could not be had
    overlapsOutside*: int
      ## overlaps with a trace no record reads: not needed, so not compared
    mismatches*: seq[string]
      ## the first few mismatching overlaps, named by source trace (from 1)
    segmentsFromHeaders*: bool ## the segments' start times were read from the trace headers
    endToEnd*: bool
      ## every trace of a component carries the same start time, so each receiver's traces were
      ## taken to follow one another end to end from the time of its first (the user said the
      ## file is continuous)
    segmentsWithoutTime*: int ## traces whose header had none (they are left out)
    skips*, missingSegments*: int ## places where whole segments were not recorded, and how many
    timingIssues*: int ## segments off the previous segment's sample grid
    timingNames*: seq[string] ## the first few, named by source trace (from 1)
    gapSamples*: int ## output samples no segment covers, over every trace
    failedSamples*: int ## output samples of pieces that could not be read
    shotsWithFailures*: int
    bytesWritten*, expectedBytes*: int64
    lines*: seq[string] ## plain sentences for the log

  SourceReadError* = object of CatchableError
    ## the recording could not be read while it was sliced (not a failure to write)

  CutSinkObj* {.acyclic.} = object of RootObj
    ## Filled when the job ends. Read it after the job is no longer running. The
    ## submitter keeps it alive until that job's work is back (`holdRef`).
    result*: CutResult
  CutSink* = ref CutSinkObj

  FetchState = object
    ## What the buffer's callback keeps between calls.
    file: ptr SeismicFile
    source: string
    tensor: Tensor[float32] # one row of `width` samples, reused
    width: int
    fetched: int            # samples decoded and handed over

proc cutGatherSpec*(source, dest: string): JobSpec =
  ## The job that cuts `source` into `dest`: background, reading `source`,
  ## needing `dest` to itself. The file must stay open until the job ends.
  JobSpec(title: "Slice " & extractFilename(source), lane: jlBackground, reads: @[source],
    exclusive: @[dest], userWrite: true)

proc claimPart(dest: string): string =
  ## An empty file next to `dest`, `<dest>.part-<random>`, created exclusively
  ## so it is ours. "" when every name tried already exists.
  const hex = "0123456789abcdef"
  var rng = initRand(getTime().toUnix * 1_000_000_007 + getTime().nanosecond +
    int64(getCurrentProcessId()) * 7919)
  for attempt in 0 ..< 16:
    var name = dest & ".part-"
    for k in 0 ..< 12: name.add hex[rng.rand(15)]
    if fs.createExclusive(name): return name
  ""

proc dropOurs(part: string): bool =
  ## Removes `part` and the writer's temporary file next to it
  ## (`<part>.<random>.tmp`). Never a destination name: `part` is a file this
  ## job created. True when `part` is gone.
  if part.len == 0: return false
  result = fs.tryRemoveFile(part)
  let folder = part.parentDir
  let dir = if folder.len == 0: "." else: folder
  let prefix = extractFilename(part) & "."
  try:
    for kind, path in fs.walkDir(dir):
      if kind in {pcFile, pcLinkToFile}:
        let name = extractFilename(path)
        if name.startsWith(prefix) and name.endsWith(".tmp"):
          discard fs.tryRemoveFile(path)
  except OSError:
    discard

func failureReason*(why: string; claimed, removed: bool): string =
  ## `why` as a sentence, then what became of the partial file when there was
  ## one (`claimed`).
  result = why
  if claimed:
    if result.len > 0:
      if result[^1] notin {'.', '!', '?'}: result.add '.'
      result.add ' '
    result.add (if removed: "The partial file was removed." else:
      "The partial file could not be removed.")
  elif result.len > 0 and result[^1] notin {'.', '!', '?'}:
    result.add '.'

func readFailure*(msg: string): string =
  ## An operating-system error from reading the recording, as a sentence.
  let first = firstLine(msg)
  "Reading the recording failed: " & first & (if first.endsWith('.'): "" else: ".")

template readingSource(body: untyped) =
  ## A failed read of the recording is a `SourceReadError`, not a failure to write.
  try:
    body
  except OSError as e:
    raise newException(SourceReadError, readFailure(e.msg))

func writeFailure*(msg: string): string =
  ## An operating-system error from the output, as a sentence.
  "Writing the file failed: " & msg & (if msg.endsWith('.'): "" else: ".")

proc abort(sink: ptr CutSinkObj; dest, part: string; claimed: bool; why: string; cancel: bool) =
  ## Ends the job. When `claimed`, removes only `part` (ours); `dest` is never
  ## touched.
  var removed = false
  if claimed: removed = dropOurs(part)
  let reason = failureReason(why, claimed, removed)
  if sink != nil:
    sink.result = CutResult(ok: false, path: dest, reason: reason, removed: removed)
  if cancel: raise newException(JobCancelledError, reason)
  raise newException(ValueError, reason)

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

proc makeFetch(st: ref FetchState): FetchProc =
  ## The buffer's callback: the sample window of one source trace, decoded
  ## alone (`readTracesInto` with a window), never the whole trace. A row of
  ## the planning view is the trace of the same number, as the view starts at
  ## trace 0. A file cut short fails the job; another failed read is `false`.
  result = proc (row, first, count: int; dst: var openArray[float32]): bool =
    let file = st.file
    if st.width != count:
      st.tensor = newTraceTensor[float32](1, count)
      st.width = count
    if not file[].inMemory: fs.mappedRead(st.source)
    var failed = 0
    try:
      failed = file[].readTracesInto(row .. row, first .. first + count - 1, st.tensor)
    except SegTruncatedError as e:
      raise newException(IOError, readProblem(e))
    if failed > 0:
      if file[].cutShort: raise newException(IOError, cutWhy(file[]))
      result = false
    else:
      # One block copy of the row; the check keeps the raw copy inside both buffers.
      let rowsOf = rowBlock(st.tensor)
      if count > 0:
        if count > rowsOf.cols or count > dst.len:
          raise newException(IndexDefect, "a fetch of " & $count & " samples does not fit")
        copyMem(addr dst[0], rowsOf.rowPtr(0), count * sizeof(float32))
      st.fetched += count
      result = true

proc readSweep*(path, name: string; sweep: var seq[float32]; dtMs: var float64): string =
  ## Reads the stored sweep at `path` on the worker, as the Output window does. "" when it is
  ## read and usable, else the sentence that says why not.
  try:
    let read = readReferenceFile(path)
    sweep = read.samples
    dtMs = if read.intervalUs > 0 and read.intervalUs < Inf: read.intervalUs / 1000.0 else: 0.0
    checkReference(sweep)
  except CatchableError as e:
    let why = e.msg.strip(chars = {'.'})
    result = "The sweep '" & name & "' could not be used: " & why & "."

func named(row: int): string =
  "source trace " & $(row + 1)

func overlapName(o: SliceOverlap): string =
  "source traces " & $(o.earlier + 1) & " and " & $(o.later + 1)

func cutLines(res: CutResult; opts: CutOptions): seq[string] =
  ## The plain sentences of the log for a finished cut.
  let standard =
    if opts.standard == csSegy: "SEG-Y"
    elif res.carried: "SEG-D"
    else: "SEG-D Rev 3"
  result.add "Sliced " & plural(res.shotsWritten, "shot", "shots") & " into " & standard &
    " records of " & plural(res.components, "trace", "traces") & ", " &
    plural(res.samples, "sample", "samples") & " each."
  if res.fallbackWhy.len > 0:
    result[0].add " The headers were built from the options, not carried from the source: " &
      res.fallbackWhy & "."
  if res.correlatedWith.len > 0:
    result.add "Each record was correlated with the sweep '" & res.correlatedWith &
      "' (" & $res.sweepSamples & " samples) and holds the listen time only, as a write of " &
      "the sliced file with Correlated does: 32-bit floats."
  if res.carried:
    result.add "The output was written in the source's revision (" & res.revision &
      ") with its headers carried: the extended header, the channel sets and each trace's " &
      "header blocks are the source's, taken from the segment that holds the first sample " &
      "of the shot's window (from the first segment the window reads when it starts in a " &
      "gap or before the recording)."
    if res.sourceFormat != 0:
      const exact = [8015, 8022, 8024, 8036, 8042, 8044]
      result.add "The source's samples are in format " & $res.sourceFormat &
        "; the output's are written as 32-bit floats (" &
        (if res.sourceFormat in exact: "no value changes" else:
          "values beyond 24 bits of precision are rounded") & ")."
    if res.startRewritten > 0 or res.triggerRewritten > 0:
      var line = "The vendor header's "
      if res.startRewritten > 0:
        line.add "start time was rewritten to the slice's in " &
          plural(res.startRewritten, "trace", "traces")
        if res.triggerRewritten > 0: line.add " and its "
      if res.triggerRewritten > 0:
        line.add "trigger time in " & plural(res.triggerRewritten, "trace", "traces")
      result.add line & "."
    if res.startMissing > 0:
      result.add plural(res.startMissing, "trace has", "traces have") &
        " no start time in its vendor header to rewrite."
    if res.triggerLeft > 0:
      result.add plural(res.triggerLeft, "trace keeps", "traces keep") &
        " the trigger time of the recording: its field is in a unit this program does not " &
        "convert, or has no unit and did not hold the start time's value."
    for n in res.carryNotes: result.add n
    if res.sourceXyDropped:
      result.add "A SEG-D Rev 2 record has no place for the source's coordinates; they are " &
        "left out."
  else:
    result.add fillLines(res.fills, res.fillOutput)
    if res.unitNote.len > 0: result.add res.unitNote
    result.add res.headerNotes
    if res.provenanceIn.len > 0:
      result.add "The " & res.provenanceIn.replace("the ", "") & " says the file was sliced by " &
        "viewSEG, from the recording and the shot log named there."
      if res.textReplaced > 0:
        result.add plural(res.textReplaced, "character", "characters") &
          " of those file names cannot be written in " & res.provenanceIn &
          " and " & (if res.textReplaced == 1: "is" else: "are") & " written as \"?\"."
  if res.orderCarried:
    result.add "The traces are in the recording's order: a SEG-D slice that keeps the " &
      "recording's headers cannot reorder them."
  elif res.orderUncoded:
    result.add "The components are not coded in the recording's headers, so the traces are " &
      "in the recording's order: each station's channels together."
  else:
    case res.order
    of coAsSource: discard
    of coByFlag:
      result.add "The traces of each record are grouped by flag: each station's components " &
        "together (vertical, inline, crossline, hydrophone), the stations in order."
    of coByComponent:
      result.add "The traces of each record are grouped by component (vertical, inline, " &
        "crossline, hydrophone), each component's stations in order."
  if res.recordsFromFileNumbers:
    result.add "The records are numbered by the shots' file numbers."
  else:
    result.add "The records are numbered 1 to " & $res.shotsWritten &
      " in time order: the file numbers are missing, not whole or not increasing."
  if res.shotsDropped > 0:
    result.add plural(res.shotsDropped, "row of the shot log has", "rows of the shot log have") &
      " no time and " & (if res.shotsDropped == 1: "was" else: "were") & " left out."
  if res.shotsOutside > 0:
    result.add outsideShotsLine(res.shotsOutside, res.outsideNamed)
  if res.duplicateTimes > 0:
    result.add plural(res.duplicateTimes, "shot has", "shots have") &
      " the time of the shot before it (kept)."
  if res.pointIndexOutOfRange > 0:
    result.add plural(res.pointIndexOutOfRange, "shot has", "shots have") &
      " a point index the file cannot hold (written as 0)."
  if res.overlapsCompared > 0:
    var line = "Compared " & plural(res.overlapsCompared, "overlap", "overlaps") &
      " between recording segments: " & $res.overlapsMatched & " match, " &
      $res.overlapsMismatched & " differ."
    if res.mismatches.len > 0:
      line.add " Differing: " & res.mismatches.join("; ") & "."
    result.add line
  if res.shotsRefused > 0:
    result.add plural(res.shotsRefused, "shot was", "shots were") &
      " refused by the writer and left out: " & res.refusals.join("; ") & "."
  if res.overlapsNotRead > 0:
    result.add plural(res.overlapsNotRead, "overlap was", "overlaps were") & " not compared."
  if res.overlapsOutside > 0:
    result.add plural(res.overlapsOutside, "overlap", "overlaps") &
      " between traces " & (if res.overlapsOutside == 1: "lies" else: "lie") &
      " outside every record and " &
      (if res.overlapsOutside == 1: "was" else: "were") & " not needed."
  if res.endToEnd:
    result.add "Every trace of a component carries the same start time, so each receiver's " &
      "traces were taken to follow one another end to end from the time of its first trace, " &
      "as you set the file to be continuous. If the recorder paused or lost traces, the times " &
      "are wrong: a vendor header map that names each trace's start time would give the real " &
      "ones."
  if res.segmentsFromHeaders:
    result.add "Segment times were read from the trace headers."
    if res.segmentsWithoutTime > 0:
      result.add(if res.segmentsWithoutTime == 1:
          "1 trace has no start time in its headers and was left out."
        else:
          $res.segmentsWithoutTime & " traces have no start time in their headers and " &
            "were left out.")
  if res.timingIssues > 0:
    result.add plural(res.timingIssues, "segment starts", "segments start") &
      " off the sample grid of the one before: " & res.timingNames.join("; ") & "."
  if res.skips > 0: result.add skipWords(res.skips, res.missingSegments)
  if res.gapSamples > 0:
    result.add plural(res.gapSamples, "sample", "samples") &
      " of the output fall in gaps between segments and are zeros."
  if res.failedSamples > 0:
    result.add plural(res.failedSamples, "sample", "samples") &
        " could not be read and are zeros, in " &
      plural(res.shotsWithFailures, "shot", "shots") & "."

type
  CarryTrace = object
    ## What the cutter worked out for one carried trace, from the source's headers.
    source: int        ## the source trace it is written like
    sourcePlace: bool  ## a Rev 3 trace that takes the shot's source place
    over: seq[HeaderOverride]
    counts: StartCount ## what `traceOverrides` counted for this trace alone

  CutRecord = object
    ## One shot's output record, made by the cutter and written by the job thread, handed
    ## over through a `CutPipe` (swapped, so each side reuses the buffers it gets back).
    shotUs, firstUs: int64 ## the shot's time, and its window's first sample
    shotFailed: bool
    samples: seq[float32] ## the traces in the order written, `width` each (see `CutterJob`)
    keys: seq[TraceKeys] ## per trace, with the record number and channel set
    gaps, failed: seq[int] ## per trace: output samples in gaps, and of unread pieces
    facts: seq[Facts]
    hasFacts: seq[bool] ## keys path: the trace's source facts are in `facts`
    traces: seq[int] ## carried path: the shot's source traces, ascending
    startsDiffer, rev3: bool ## the channel sets' starts differ; the source is Rev 3
    patch: SubsetPatch
    carried: seq[CarryTrace]

  CutterJob = object
    ## What the cutter thread reads (set before it starts, not changed while it runs) and
    ## hands back (`fetched`, `report`'s contents: read after the join).
    pipe: CutPipe[CutRecord]
    file: ptr SeismicFile
    source: string
    plan: ptr SlicePlan
    shots: ptr CutShots
    opts: ptr CutOptions
    numbers: ptr seq[int]
    rows: ptr CarryRows
    written: ptr seq[int]
    vendors: ptr VendorRegistry
    report: ptr SliceReport
    carry, startField: bool
    sweep: ptr seq[float32] ## correlate each record with this (nil: write as cut)
    sweepDtMs, dtMs: float64
    listen: int ## the samples of a correlated record's trace; 0 without a sweep
    fetched: int

proc cutShots(c: ptr CutterJob) =
  ## The cutter: makes the records `0 ..< shots` in order and places them in the pipe, then
  ## compares what overlaps are left. Reads the source file; never writes.
  template plan: untyped = c.plan[]
  template file: untyped = c.file[]
  let comps = plan.receiverCount
  let samples = plan.samples
  let correlating = c.sweep != nil
  let width = if correlating: c.listen else: samples ## samples of a trace of the record
  var ws = initWorkspace()
  ws.reserve(sliceWorkspace(float32, plan))
  # The cutter is already a thread of its own: a record's few rows are correlated here, on
  # its own workspace, with the call the Output window's unpooled path makes.
  var corrPlans: seq[CorrelationPlan[float32]] = @[]
  var corrWs = initWorkspace()
  var raw: seq[float32] = @[] ## the cut traces of the record, before they are correlated
  var dead: seq[bool] = @[]
  if correlating:
    corrPlans.add storedSweepPlan(c.sweep[], c.sweepDtMs, c.dtMs, samples)
    corrWs.reserve(corrPlans[0].workspaceSize)
    raw = newSeq[float32](comps * samples)
    dead = newSeq[bool](comps)
  var buf = initSourceBuffer()
  var st = new FetchState
  st.file = c.file
  st.source = c.source
  let fetch = makeFetch(st)
  var touched: seq[int] = @[]
  # the facts of the last source trace each receiver was cut from: its segments are
  # reached in time order, so an earlier one is not asked again
  var lastFacts = newSeq[tuple[trace: int; facts: Facts]](comps)
  for r in 0 ..< comps: lastFacts[r] = (-1, initFacts())
  var rec = CutRecord()
  try:
    var first, last = 0
    while c.pipe.takeChunk(first, last):
      for s in first ..< last:
        if c.pipe.stopped() != skNone: return
        let sh = c.shots[].shots[s]
        let firstUs = sh.timeUs + int64(round(c.opts[].startMs * 1000))
        rec.shotUs = sh.timeUs
        rec.firstUs = firstUs
        rec.samples.setLen comps * width
        rec.keys.setLen comps
        rec.gaps.setLen comps
        rec.failed.setLen comps
        rec.facts.setLen comps
        rec.hasFacts.setLen comps
        rec.carried.setLen(if c.carry: comps else: 0)
        touched.setLen 0
        var shotFailed = false
        var want = CarryShot()
        if c.carry:
          if not file.inMemory: fs.mappedRead(c.source, headers = true)
          want = carryShot(file, plan, c.rows[], s)
          rec.traces = want.traces
          rec.startsDiffer = want.startsDiffer
          rec.rev3 = isRev3(file, want.traces[0])
          # The record's time zero is its first sample's instant less the start of the
          # carried channel set, which keeps its start: a reader that adds the start finds
          # the first sample (Rev 3 counts both on the GPS clock). With sets of different
          # starts, the earliest; each Rev 3 trace's Timestamp is set to its own first sample.
          let zeroUs = if rec.rev3: gpsUsToUtcUs(utcUsToGpsUs(firstUs) - want.startUs)
            else: firstUs - want.startUs
          rec.patch = SubsetPatch(fileNumber: c.numbers[][s], time: toPosixSeconds(zeroUs))
          if not rec.rev3:
            rec.patch.headers = sourceHeaders(file, want.traces[0], sh.srcLine, sh.srcPoint,
              sh.srcIndex)
        for i in 0 ..< comps:
          let r = if c.carry: want.comps[i] else: c.written[][i]
          let trace = s * comps + r
          for pc in plan.pieces(trace):
            if pc.row >= 0 and pc.row notin touched: touched.add pc.row
          let at = i * samples
          let cutInto = if correlating: addr raw else: addr rec.samples
          if cutOne(plan, trace, buf, fetch, cutInto[].toOpenArray(at, at + samples - 1),
              c.report[], ws): shotFailed = true
          rec.gaps[i] = c.report[].gapSamples(trace)
          rec.failed[i] = c.report[].failedSamples(trace)
          var k = plan.sliceKeys(trace)
          k.record = float64(c.numbers[][s])
          if c.carry:
            let source = want.traces[i]
            k.channel = float64(r + 1)
            var ct = CarryTrace(source: source)
            ct.over = traceOverrides(file, source, want.ordinals[i], firstUs, c.vendors[],
              c.startField, plan.gapSamples(trace) >= plan.samples, ct.counts)
            if isRev3(file, source) and hasSourcePlace(k):
              ct.sourcePlace = true
              k.rcvLine = NaN
              k.rcvPoint = NaN
              k.rcvIndex = 0
              k.rcvX = NaN
              k.rcvY = NaN
              k.rcvZ = NaN
            rec.carried[i] = ct
          else:
            k.channel = float64(i + 1) # the trace's place in the record, as written
            # the facts of the recording's headers come from the segment that holds the
            # trace's first sample, each trace from its own
            # (a trace no segment reaches is dead and says nothing of a recording)
            let origin =
              if k.status == tsDead: -1
              else: firstRow(plan, trace, c.rows[].fallback[r])
            rec.hasFacts[i] = origin >= 0
            if origin >= 0:
              if lastFacts[r].trace != origin:
                if not file.inMemory: fs.mappedRead(c.source, headers = true)
                lastFacts[r] = (origin, sourceFacts(file, origin))
              rec.facts[i] = lastFacts[r].facts
          rec.keys[i] = k
        if correlating:
          # A dead trace comes out as zeros; the slice holds no auxiliary trace.
          for i in 0 ..< comps: dead[i] = rec.keys[i].status == tsDead
          corrPlans[0].correlateRows(raw, rec.samples, dead, samples, width, c.dtMs, corrWs)
        rec.shotFailed = shotFailed
        if not c.pipe.place(s, rec): return
        discard settleShot(plan, buf, fetch, c.report[], touched, s)
    discard checkOverlaps(plan, buf, fetch, c.report[], final = true)
  finally:
    c.fetched = st.fetched

proc cutterMain(c: ptr CutterJob) {.thread.} =
  ## The cutter thread. A failure stops the pipe with the first letter of the kind
  ## (`T` a source cut short, `O` an `OSError`, `E` any other; a `Defect` is not caught: it
  ## ends the program, as on the job thread) and its message.
  markWorkerThread()
  {.cast(gcsafe).}:
    try:
      cutShots(c)
    except SegTruncatedError as e:
      c.pipe.stopWith(skProducer, 'T' & readProblem(e))
    except OSError as e:
      c.pipe.stopWith(skProducer, 'O' & e.msg)
    except CatchableError as e:
      c.pipe.stopWith(skProducer, 'E' & e.msg)
    clearCycleRoots()

proc cutGather*(ctx: JobContext; file: ptr SeismicFile; source, dest: string;
    shots: CutShots; opts: CutOptions; sink: ptr CutSinkObj; openPaths: seq[string] = @[];
    report: proc (done, total: int64): bool {.gcsafe.} = nil) =
  ## Cuts `file` (open, with its keys or able to read them) at `shots` into
  ## `dest` on `ctx`'s thread, as `cutGatherWork` does. `sink` is that address;
  ## nil writes nothing into it, and a job that keeps it after this returns
  ## holds it (`holdRef`). `report` is told the
  ## bytes written of the expected and false from it cancels; nil asks the
  ## job (`ctx.progress`). `sink.result` is set before this returns, fails or
  ## is cancelled.
  if sink != nil: sink.result = CutResult(path: dest)
  var claimed = false
  var part = ""
  var tell = report
  if tell == nil:
    tell = proc (done, total: int64): bool {.gcsafe.} = ctx.progress(done, total)
  try:
    {.cast(gcsafe).}:
      var opens = openPaths
      opens.add source
      let refused = refuseDestination(dest, opens)
      if refused.len > 0: abort(sink, dest, part, false, refused, false)
      if fs.dirExists(dest):
        abort(sink, dest, part, false, "The destination is a folder.", false)
      if fs.fileExists(dest):
        abort(sink, dest, part, false, "The destination already exists.", false)
      if file == nil or not file[].isOpen:
        abort(sink, dest, part, false, "The source file is not open.", false)
      if file[].len == 0:
        abort(sink, dest, part, false, "The file has no traces.", false)
      if shots.shots.len == 0:
        abort(sink, dest, part, false, "The shot log has no shot with a time.", false)
      let dtMs = file[].sampleIntervalUs(0) / 1000
      let wrong = checkOptions(opts, dtMs)
      if wrong.len > 0: abort(sink, dest, part, false, wrong, false)
      # The stored sweep, read here (this is a worker) and judged against the recording
      # before anything is created.
      var sweep: seq[float32] = @[]
      var sweepDtMs = 0.0
      var listen = 0
      let correlating = opts.sweepPath.len > 0
      if correlating and opts.startMs != 0:
        abort(sink, dest, part, false, CorrelatedStartWhy, false)
      if correlating:
        let sweepWhy = readSweep(opts.sweepPath, opts.sweepName, sweep, sweepDtMs)
        if sweepWhy.len > 0: abort(sink, dest, part, false, sweepWhy, false)
        let mismatch = correlationWhy(sweep.len, sweepDtMs * 1000.0, opts.recordMs, dtMs)
        if mismatch.len > 0: abort(sink, dest, part, false, mismatch, false)
        listen = listenSamples(sweep.len, opts.recordMs, dtMs)
      ctx.setPhase "planning"
      var recording: RecordingPlan
      readingSource:
        recording = planRecording(file, source, dtMs, currentVendors(),
          proc () {.gcsafe.} = ctx.checkCancelled())
      # The vendor blocks are read without raising: a recording cut short reads as traces
      # without a start time, so the cut is looked for here, before the plan is judged.
      if file[].cutShort: abort(sink, dest, part, false, cutWhy(file[]), false)
      # (a drive's failed read of a file read unmapped is no cut: the clock counted it)
      if recording.clock.unread > 0: abort(sink, dest, part, false, driveWords(""), false)
      let clock = recording.clock
      let auto = describeRecording(recording, AllStarts)
      var facts = auto
      if opts.treatKind.isSome:
        facts.kind = opts.treatKind.get
        facts.forced = true
        if facts.kind == rkReceiverContinuous: facts.slicedWhy = swNone
      # forced continuous where the traces of a component all carry one start time: they follow
      # one another end to end from the first one's time
      let endToEnd = facts.forced and facts.kind == rkReceiverContinuous and
        auto.kind != rkReceiverContinuous and auto.slicedWhy == swSameStart
      if endToEnd and firstStartMissing(recording):
        abort(sink, dest, part, false, "The first trace of " & source.extractFilename &
          " has no start time, so its traces cannot be placed in time: load a vendor header " &
          "map that reads the start time.", false)
      let segmentTimes = if endToEnd: endToEndTimes(recording) else: recording.times
      let streams =
        if endToEnd: initSliceStreams(recording.meta, segmentTimes, recording.receivers)
        else: recording.streams
      let refusal = cutRefusal(facts)
      if refusal.len > 0: abort(sink, dest, part, false, refusal, false)
      let window = SliceWindow(startMs: opts.startMs, lengthMs: opts.recordMs)
      let span =
        if endToEnd:
          var placed = recording
          placed.times = segmentTimes
          describeRecording(placed, AllStarts)
        else: facts
      let firstUs = int64(round(span.firstTime * 1e6))
      let lastUs = int64(round(span.lastTime * 1e6))
      let probe = planSlices(streams, shots.shots, window, soShotRecords, opts.align)
      if probe.receiverCount == 0 or probe.len == 0:
        abort(sink, dest, part, false, "The recording has no live trace to slice.", false)
      var held = shots
      var outside = 0
      var outsideNamed: seq[string] = @[]
      if shots.shots.len > 0:
        var keep = newSeq[bool](shots.shots.len)
        for i, s in shots.shots:
          keep[i] = recordStartsInside(probe, i, firstUs, lastUs, s.timeUs, opts.startMs, dtMs)
          if not keep[i]:
            inc outside
            if outsideNamed.len < NamedMax: outsideNamed.add outsideShotWords(s)
        if outside == shots.shots.len:
          abort(sink, dest, part, false, NoShotHeld, false)
        if outside > 0:
          held = CutShots(dropped: shots.dropped, increasing: true)
          var prevFile = NaN
          for i, s in shots.shots:
            if not keep[i]: continue
            if held.shots.len > 0:
              if held.shots[^1].timeUs == s.timeUs: inc held.duplicateTimes
              if s.id.isNaN or prevFile.isNaN or not (s.id > prevFile): held.increasing = false
            elif s.id.isNaN: held.increasing = false
            prevFile = s.id
            held.shots.add s
            held.rows.add shots.rows[i]
            let bad = i < shots.pointIndexBad.len and shots.pointIndexBad[i]
            held.pointIndexBad.add bad
            if bad: inc held.pointIndexOutOfRange
      let plan =
        if outside == 0: probe
        else: planSlices(streams, held.shots, window, soShotRecords, opts.align)
      let comps = plan.receiverCount
      let numbered = recordNumbers(held)
      var anyStation, anySourceXY, anyReceiverXY, anySourceKey, stationHeader = false
      for s in held.shots:
        if not s.srcLine.isNaN or s.srcIndex != 0: anySourceKey = true
        if not (s.srcLine.isNaN or s.srcPoint.isNaN): anyStation = true
        if not (s.srcX.isNaN or s.srcY.isNaN): anySourceXY = true
        stationHeader = stationHeader or hasStationName(s.srcLine, s.srcPoint, s.srcIndex)
      for r in 0 ..< comps:
        let k = plan.receiverKeys(r)
        if not (k.rcvX.isNaN or k.rcvY.isNaN): anyReceiverXY = true
        stationHeader = stationHeader or hasStationName(k.rcvLine, k.rcvPoint, k.rcvIndex)
      let rows = carryRows(plan)
      # Why the source's headers are not carried (`carryRefusal`), judged before a writer
      # is opened; "" when they can be.
      var noCarry =
        if correlating: "correlated records are not the length of the recording's"
        elif opts.standard == csSegy: "the output is SEG-Y"
        else: ""
      if noCarry.len == 0:
        readingSource:
          # only a Rev 3 trace's headers are read for it
          if file[].kind == skSegd and isRev3(file[], 0) and not file[].inMemory:
            fs.mappedRead(source, headers = true)
          noCarry = carryRefusal(file[], plan, rows,
            proc () {.gcsafe.} = ctx.checkCancelled())
        # A copied channel set keeps its start, so a reader would draw the shot off 0 ms.
        if opts.startMs != 0:
          if noCarry.len > 0: noCarry.add ", and "
          noCarry.add "the copied headers cannot state a start other than the shot"
      let candidate = noCarry.len == 0
      let outSamples = if correlating: listen else: plan.samples
      # What the output says about itself (keys path only): text cards in SEG-Y's textual
      # header, which has them anyway; a SEG-D external header, which adds to each record.
      let provenance = sliceProvenance(source.extractFilename, opts.logName,
        held.shots.len, opts.startMs, if opts.standard == csSegy: teEbcdic else: teAscii,
        opts.sweepName, listen)
      let external = if opts.standard == csSegdRev3: externalHeaderOf(provenance) else: @[]
      # The project's text template and binary set, for a SEG-Y output (SEG-D has no use of
      # either): the template rendered for this file, else why not; the set's fields.
      var cards: seq[string] = @[]
      var cardsEncoding = teEbcdic
      var cardsProvenance = Provenance()
      var noted = Noted()
      var textName, binName = ""
      var binUsable = false ## the set holds no problem
      var binOver: seq[HeaderOverride] = @[]
      var binNotes, headerNotes: seq[string] = @[]
      if opts.standard == csSegy and opts.headerText.isSome:
        let t = opts.headerText.get
        textName = t.name
        var rcvKeys: seq[TraceKeys] = @[]
        for r in 0 ..< comps: rcvKeys.add plan.receiverKeys(r)
        let values = sliceTextValues(dest, numbered.numbers, held.shots, rcvKeys, nowUs(),
          (if correlating: opts.sweepName else: ""))
        let why = renderProblem(t, values)
        if why.len > 0: headerNotes.add sliceTextNotUsed(textName, why)
        else:
          cardsProvenance = sliceProvenance(source.extractFilename, opts.logName,
            held.shots.len, opts.startMs, t.encoding, opts.sweepName, listen)
          noted = withNotes(cardsOf(t, values), cardsProvenance)
          cards = noted.cards
          cardsEncoding = t.encoding
      if opts.standard == csSegy and opts.headerBinary.isSome:
        let b = opts.headerBinary.get
        binName = b.name
        let why = binaryProblem(b)
        if why.len > 0: headerNotes.add binaryNotUsed(binName, why)
        else:
          let made = overridesOf(b, SegyOutputOptions().revision)
          binUsable = true
          binOver = made.overrides
          binNotes = made.notes
      let keysBytes = estimateBytes(opts, held.shots.len, comps, outSamples, anyStation,
        anySourceXY, anyReceiverXY, stationHeader = stationHeader) +
        int64(held.shots.len) * int64(external.len)
      var expected = if candidate: carryBytes(file[], plan, rows, held.shots.len)
        else: keysBytes
      var res = CutResult(path: dest, shotsDropped: held.dropped,
        shotsOutside: outside, outsideNamed: outsideNamed,
        duplicateTimes: held.duplicateTimes,
        segmentsFromHeaders: clock.fromHeaders and not endToEnd, endToEnd: endToEnd,
        segmentsWithoutTime: clock.leftOut,
        skips: facts.skips, missingSegments: facts.missingSegments,
        recordsFromFileNumbers: numbered.fromFileNumber,
        pointIndexOutOfRange: held.pointIndexOutOfRange, components: comps,
        samples: outSamples, expectedBytes: expected,
        correlatedWith: (if correlating: opts.sweepName else: ""), sweepSamples: sweep.len)
      ctx.setPhase "slicing"
      if not tell(0, expected): abort(sink, dest, part, false, "Cancelled.", true)

      try:
        fs.refuseDbFile(dest)
      except IOError as e:
        abort(sink, dest, part, false, e.msg, false)
      # The figure already computed above (`estimateBytes`, or the carried
      # headers' own bytes). A carried slice is within 5% either way; the
      # keys path is the bytes that will be written. The kind is on the
      # figure, so this check cannot add a margin to an exact one.
      let est =
        if candidate:
          WriteEstimate(bytes: expected, folder: writeFolder(dest), files: 1,
            figure: fgAbout, eitherWay: CarryEitherWay)
        else:
          WriteEstimate(bytes: expected, folder: writeFolder(dest), files: 1,
            figure: fgExact)
      let spaceWhy = overSpace(est.folder, est)
      if spaceWhy.len > 0: abort(sink, dest, part, false, spaceWhy, false)
      part = claimPart(dest)
      if part.len == 0:
        abort(sink, dest, part, false, "The destination's folder has no free name.", false)
      claimed = true
      var w: SeismicWriter
      let intervalUs = round(dtMs * 1000)
      let vendors = currentVendors()
      # The one place the way of writing is chosen. A SEG-D source cut into SEG-D is
      # written like the source, so its extended header, channel sets and trace
      # header blocks (a vendor's own among them) are kept and the revision is its
      # own; everything else, a slice that starts off the shot and a source the writer
      # cannot copy (`carryRefusal`) among it, builds its headers from keys.
      let why = if candidate: openCarry(part, file[], vendors, w) else: noCarry
      let carry = why.len == 0
      var written = receiverOrder(plan, coAsSource).order
      if opts.order != coAsSource:
        if carry: res.orderCarried = true
        else:
          let asked = receiverOrder(plan, opts.order)
          if asked.coded:
            written = asked.order
            res.order = opts.order
          else: res.orderUncoded = true
      var surveyStored = false
      if carry:
        res.carried = true
        res.revision = revisionWords(file[], plan)
        res.sourceFormat = sourceFormat(file[], plan)
        let first = plan.tracesNeeded[0]
        if sessionPositions(file[]):
          res.carryNotes.add "Survey and moved receiver positions are not written: the " &
            "output keeps the source's own headers."
        if not isRev3(file[], first):
          res.sourceXyDropped = anySourceXY
          if hasSourceHeader(file[], first):
            if not anyStation and ownSource(file[], first):
              res.carryNotes.add "The shot log has no source line or point: the records " &
                "keep the recording's own."
          elif anyStation or anySourceKey:
            res.carryNotes.add "The recording has no source header block: the shot log's " &
              "source line and point have no place in the output."
        else:
          let blocks = sourceBlocks(file[], first)
          var missing: seq[string] = @[]
          if (anyStation or anySourceKey) and not blocks.description:
            missing.add "source line and point"
          if anySourceXY and not blocks.position: missing.add "source position"
          if missing.len > 0:
            res.carryNotes.add "The recording's traces have no source description or " &
              "position block to write to: the shot's " & missing.join(" and ") &
              " have no place in the output."
      else:
        if opts.standard == csSegdRev3 and file[].kind == skSegd: res.fallbackWhy = why
        if candidate: # the writer refused the source as a template
          expected = keysBytes
          res.expectedBytes = expected
        case opts.standard
        of csSegdRev3:
          w = openSeismicWriter(part, SegdOutputOptions(sampleIntervalUs: intervalUs,
            numSamples: outSamples))
        of csSegy:
          surveyStored = sliceSurveyPositionsStored(file[], recording, plan, segmentTimes)
          var unit = WrittenUnit()
          readingSource:
            unit = sliceUnit(file[], opts.units, surveyStored, anySourceXY)
          res.unitNote = unit.note
          let opened = openKeysSegy(part, cards, cardsEncoding, provenance.lines, binOver,
            unit.code.get(1'i16), stationHeader)
          w = opened.w
          if opened.textWhy.len > 0: headerNotes.add sliceTextNotUsed(textName, opened.textWhy)
          if opened.binWhy.len > 0: headerNotes.add binaryNotUsed(binName, opened.binWhy)
          elif binUsable:
            headerNotes.add binaryUsed(binName, opened.over.len)
            headerNotes.add binNotes
          cards = opened.cards
        res.provenanceIn =
          if opts.standard == csSegy: "the textual header" else: "the external header"
        res.textReplaced = provenance.replaced
        if cards.len > 0:
          headerNotes.add textUsed(textName)
          if noted.written: res.textReplaced = cardsProvenance.replaced
          else:
            res.provenanceIn = ""
            headerNotes.add "Text header: the note that the file was sliced by viewSEG is not " &
              "written: template '" & textName & "' leaves " & $noted.free & " of its " &
              $MaxTextLines & " cards free and the note takes " & $noted.need & "."
        res.headerNotes = headerNotes
        res.fillOutput =
          if opts.standard == csSegy: "SEG-Y revision " & $SegyOutputOptions().revision
          else: "SEG-D"

      # Who owns what while the slice runs. The cutter thread owns the source file's reads,
      # the plan's reads, `ws`, the source buffer, `sliceReport`, its fetch state and the
      # record it is filling; the job thread (this one) owns `w`, `res`, `startCount`,
      # `startsNoted`, the progress and the cancel. Nothing else is shared: a record crosses
      # in the pipe by swap, and `cutter`'s inputs are read-only while the thread runs. What
      # the cutter hands back at the end (`sliceReport`, `fetched`) is read after the join.
      # The writer hands the source file to the library for the headers a carried trace
      # keeps: those are reads of the open file, which parseSEG allows beside the cutter's.
      var sliceReport = initSliceReport(plan)
      prepareSliceReport(plan, sliceReport)
      var startCount = StartCount()
      var startsNoted = false
      var lastDetail = fs.now() - DetailEvery
      let total = held.shots.len
      let perShot = expected div total
      let samples = outSamples
      # The ring holds at most `ring` records, so the memory the hand-over takes is at most
      # (ring + 2) records (the cutter's and the writer's own beside the ring): about
      # 32 MiB of samples, whatever the number of shots (a record bigger than 16 MiB: 4).
      let recordBytes = comps * (samples * sizeof(float32) + 600)
      let ring = clamp((32 shl 20) div max(1, recordBytes), 2, 8)
      let pipe = newCutPipe[CutRecord](total, ring, total)
      let correlatedOver = if correlating and opts.standard == csSegy:
          @[headerOverride("trace.correlated", CorrelatedYes)]
        else: @[]
      var cutter = CutterJob(pipe: pipe, file: file, source: source, plan: addr plan,
        shots: addr held, opts: addr opts, numbers: addr numbered.numbers,
        rows: addr rows, written: addr written, vendors: addr vendors,
        report: addr sliceReport, carry: carry, startField: clock.fromHeaders,
        sweep: (if correlating: addr sweep else: nil), sweepDtMs: sweepDtMs, dtMs: dtMs,
        listen: listen)
      var thread: Thread[ptr CutterJob]
      var started = false
      var cancelled = false
      var allTaken = false
      try:
        try:
          createThread(thread, cutterMain, addr cutter)
          started = true
          var rec = CutRecord()
          var taken = 0
          while true:
            case pipe.takeNext(rec)
            of tkDone:
              allTaken = true
              break
            of tkStopped: break
            of tkRecord: discard
            let s = taken
            var refusal = ""
            var recStarted = false
            if carry:
              if rec.startsDiffer and not startsNoted:
                startsNoted = true
                res.carryNotes.add "The channel sets' start times differ: each record's time " &
                  "is its first sample's less the earliest of them, and " &
                  (if rec.rev3: "each trace's own time stamp holds its first sample's time."
                  else: "the traces of a set that starts later begin that much before the " &
                    "record's time plus their set's start.")
              # `startSubset` also ends the record before it. A record whose traces were all
              # written cannot fail there: each trace's count and end time are checked when it
              # is written, so a refusal here is this shot's own (its patch).
              try:
                w.startSubset(file[], rec.traces, rec.patch)
                recStarted = true
              except SegTruncatedError as e:
                # the recording was cut short while the job runs: the job fails, not the shot
                raise newException(IOError, readProblem(e))
              except ValueError, SegFormatError:
                refusal = getCurrentExceptionMsg()
            for i in 0 ..< comps:
              res.gapSamples += rec.gaps[i]
              res.failedSamples += rec.failed[i]
              let first = i * samples
              if carry:
                if refusal.len == 0:
                  let ct = rec.carried[i]
                  startCount.rewritten += ct.counts.rewritten
                  startCount.missing += ct.counts.missing
                  startCount.trigger += ct.counts.trigger
                  startCount.triggerLeft += ct.counts.triggerLeft
                  try:
                    if ct.sourcePlace:
                      # the receiver stays the source's own, whatever the session holds
                      w.writeTrace(file[], ct.source,
                        rec.samples.toOpenArray(first, first + samples - 1), rec.keys[i],
                        ct.over, SourceFields)
                    else:
                      w.writeTrace(file[], ct.source,
                        rec.samples.toOpenArray(first, first + samples - 1), ct.over)
                  except SegTruncatedError as e:
                    raise newException(IOError, readProblem(e))
                  except ValueError, SegFormatError:
                    # a format refusal is the shot's, like a caller error; an IOError is not
                    refusal = getCurrentExceptionMsg()
                    if recStarted: w.abandonRecord()
              else:
                var k = rec.keys[i]
                var fill = TraceFill()
                if rec.hasFacts[i]:
                  case opts.standard
                  of csSegdRev3: keysOnly(rec.facts[i], res.fills)
                  of csSegy:
                    fill = segyFill(rec.facts[i], res.fills)
                    if fill.traceCode != 0 and k.status != tsDead: k.traceCode = fill.traceCode
                case opts.standard
                of csSegdRev3:
                  k.time = toPosixSeconds(rec.firstUs)
                  k.noteRecordedTime(toFirstSample, rec.firstUs)
                  w.writeTrace(k, rec.samples.toOpenArray(first, first + samples - 1),
                    fill.overrides, channelType = sctSeismic, externalHeader = external)
                of csSegy:
                  # The SEG-Y writer takes `time` as time zero.
                  k.time = toPosixSeconds(rec.shotUs)
                  k.noteRecordedTime(toRecordTimeZero, rec.shotUs)
                  w.writeTrace(k, rec.samples.toOpenArray(first, first + samples - 1),
                    fill.overrides & correlatedOver, channelType = sctSeismic)
            pipe.written()
            if rec.shotFailed: inc res.shotsWithFailures
            if refusal.len > 0:
              inc res.shotsRefused
              if res.refusals.len < NamedMax:
                res.refusals.add "record " & $numbered.numbers[s] & ": " & refusal
            else:
              inc res.shotsWritten
            inc taken
            if not tell(perShot * int64(taken), expected):
              pipe.stopWith(skCancel, "Cancelled.")
              cancelled = true
              break
            let now = fs.now()
            if now - lastDetail >= DetailEvery:
              lastDetail = now
              ctx.setDetail $taken & " of " & $total & " shots"
        finally:
          # Every way out ends here: the cutter is stopped (unless it only has its last
          # comparison to finish) and joined before anything below reads what it handed
          # back or `abort` removes the part file.
          if started:
            if not allTaken: pipe.stopWith(skWriter)
            joinThread(thread)
        ctx.setDetail ""
        if cancelled: abort(sink, dest, part, claimed, "Cancelled.", true)
        if allTaken and carry and res.shotsWritten == 0:
          abort(sink, dest, part, claimed, "The writer refused every shot: " &
            res.refusals.join("; ") & ".", false)
        case pipe.stopped()
        of skProducer:
          let m = pipe.stopMessage()
          case m[0]
          of 'O': raise newException(SourceReadError, readFailure(m[1 .. ^1]))
          else: raise newException(IOError, m[1 .. ^1])
        of skNone: discard
        else: abort(sink, dest, part, claimed, "The slice stopped before its end.", false)
      finally:
        pipe.close()
      res.samplesRead = cutter.fetched
      res.startRewritten = startCount.rewritten
      res.startMissing = startCount.missing
      res.triggerRewritten = startCount.trigger
      res.triggerLeft = startCount.triggerLeft
      let log = w.close()
      if opts.standard == csSegy and cards.len == 0:
        writeSurveyPositionsCard(part, teEbcdic, 0, provenance.lines.len, provenance.lines.len,
          surveyStored)
      res.bytesWritten = try: fs.getFileSize(part) except OSError: expected
      for i, o in plan.overlaps:
        case sliceReport.overlapCheck(i).status
        of osNotRead:
          if plan.readsRow(o.earlier) and plan.readsRow(o.later): inc res.overlapsNotRead
          else: inc res.overlapsOutside
        of osMatch:
          inc res.overlapsCompared
          inc res.overlapsMatched
        of osMismatch:
          inc res.overlapsCompared
          inc res.overlapsMismatched
          if res.mismatches.len < NamedMax: res.mismatches.add overlapName(o)
      res.timingIssues = plan.timingIssues.len
      for issue in plan.timingIssues:
        if res.timingNames.len < NamedMax:
          res.timingNames.add named(issue.later) & " starts " & $(round(issue.residual * 100) /
            100) & " samples off the grid of " & named(issue.earlier)
      res.lines = cutLines(res, opts)
      let ownWords = res.carryNotes.anyIt("no place in the output" in it)
      for d in log:
        # The writer names the part file, which is gone by now.
        var line = ($d).replace(part, extractFilename(dest))
        if carry:
          # a carried output's geometry report names the source recording; the sentence
          # about the output's own headers says it already
          if not (ownWords and "not written in" in line):
            res.lines.add line.replace(file[].path, "the recording")
        else: res.lines.add line
      if not fs.moveNoReplace(part, dest):
        let kept = "The file appeared while writing; the output is kept as " & part & "."
        if sink != nil:
          res.ok = false
          res.path = part
          res.reason = kept
          sink.result = res
        claimed = false # the part file is the kept output, not a partial to drop
        raise newException(ValueError, kept)
      claimed = false
      res.ok = true
      if sink != nil: sink.result = res
  except JobCancelledError as e:
    if sink != nil and sink.result.reason.len == 0:
      abort(sink, dest, part, claimed, e.msg, true)
    elif sink == nil and claimed:
      discard dropOurs(part)
    raise
  except SegTruncatedError as e:
    # a header read of the recording found it cut short (the carried headers among them)
    if sink != nil and sink.result.reason.len == 0:
      abort(sink, dest, part, claimed, readProblem(e), false)
    elif sink == nil and claimed:
      discard dropOurs(part)
    raise
  except OSError as e:
    if sink != nil and sink.result.reason.len == 0:
      abort(sink, dest, part, claimed, writeFailure(e.msg), false)
    elif sink == nil and claimed:
      discard dropOurs(part)
    raise
  except CatchableError as e:
    if sink != nil and sink.result.reason.len == 0:
      abort(sink, dest, part, claimed, e.msg, false)
    elif sink == nil and claimed:
      discard dropOurs(part)
    raise

proc cutGatherWork*(file: ptr SeismicFile; source, dest: string; shots: CutShots;
    opts: CutOptions; sink: ptr CutSinkObj; openPaths: seq[string] = @[]): JobWork
    {.jobMaker.} =
  ## Cuts `file` at `shots` into `dest` on a job thread (submit it with
  ## `cutGatherSpec`; `file` stays open until the job ends), into `sink`. The
  ## caller keeps `sink` alive until the work is back (`holdRef`). `sink.result`
  ## is set before the job returns, fails or is cancelled. A cancel is looked for
  ## at each shot; either that or a failure removes the part file and says so.
  ## The destination name is never touched.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      cutGather(ctx, file, source, dest, shots, opts, into, openPaths)

type
  SliceSpan = ref object
    ## What a count needs of one recording, and nothing of the open file.
    streams: SliceStreams
    firstUs, lastUs: int64
    dtMs: float64

  HeldCacheObj* {.acyclic.} = object of RootObj
    ## Streams of one recording, kept so a later count does not read the file again.
    ## A count given its address reads it and does not change it; the submitter keeps
    ## it until the work is back (`holdRef`).
    key*: string
    span: SliceSpan
  HeldCache* = ref HeldCacheObj

  HeldCount* = object
    ## What a count of the shots a slice would write found. `reason` is why it could not;
    ## empty when the count stands, including when `held` is empty (every timed shot starts
    ## outside). `cache` is set when this count read the file.
    held*: CutShots
    outside*: int
    reason*: string
    cache*: HeldCache

  HeldFlight* = object
    ## A count in flight. The UI thread's; its work runs on a job thread.
    job*: JobId = NoJob
    output: ref HeldCount
    lent: HeldCache

proc readSpan(ctx: JobContext; file: ptr SeismicFile; source: string;
    opts: CutOptions): tuple[span: SliceSpan; reason: string] =
  ## The streams a count needs, built the way the slice builds them. A cancel is not caught.
  if file == nil or not file[].isOpen:
    return (nil, "The source file is not open.")
  if file[].len == 0:
    return (nil, "The file has no traces.")
  let dtMs = file[].sampleIntervalUs(0) / 1000
  let wrong = checkOptions(opts, dtMs)
  if wrong.len > 0: return (nil, wrong)
  ctx.setPhase "reading"
  ctx.checkCancelled()
  var recording = planRecording(file, source, dtMs, currentVendors(),
    proc () {.gcsafe.} = ctx.checkCancelled())
  if file[].cutShort: return (nil, cutWhy(file[]))
  if recording.clock.unread > 0: return (nil, driveWords(""))
  let auto = describeRecording(recording, AllStarts)
  var facts = auto
  if opts.treatKind.isSome:
    facts.kind = opts.treatKind.get
    facts.forced = true
    if facts.kind == rkReceiverContinuous: facts.slicedWhy = swNone
  let endToEnd = facts.forced and facts.kind == rkReceiverContinuous and
    auto.kind != rkReceiverContinuous and auto.slicedWhy == swSameStart
  if endToEnd and firstStartMissing(recording):
    return (nil, "The first trace of " & source.extractFilename &
      " has no start time, so its traces cannot be placed in time: load a vendor header " &
      "map that reads the start time.")
  let refusal = cutRefusal(facts)
  if refusal.len > 0: return (nil, refusal)
  let times = if endToEnd: endToEndTimes(recording) else: recording.times
  let streams =
    if endToEnd: initSliceStreams(recording.meta, times, recording.receivers)
    else: recording.streams
  var spanFacts = facts
  if endToEnd:
    var placed = recording
    placed.times = times
    spanFacts = describeRecording(placed, AllStarts)
  result.span = SliceSpan(streams: streams, dtMs: dtMs,
    firstUs: int64(round(spanFacts.firstTime * 1e6)),
    lastUs: int64(round(spanFacts.lastTime * 1e6)))

proc countFrom(ctx: JobContext; span: SliceSpan; shots: CutShots; opts: CutOptions): HeldCount =
  ## Which of `shots` a slice of `span` would write. Does not read a file. A cancel is
  ## checked between batches of shots, so a large log stops planning once one was asked for.
  let wrong = checkOptions(opts, span.dtMs)
  if wrong.len > 0:
    result.reason = wrong
    return
  let window = SliceWindow(startMs: opts.startMs, lengthMs: opts.recordMs)
  if shots.shots.len == 0:
    let probe = planSlices(span.streams, shots.shots, window, soShotRecords, opts.align)
    if probe.receiverCount == 0 or probe.len == 0:
      result.reason = "The recording has no live trace to slice."
      return
    let kept = shotsHeld(probe, shots, span.firstUs, span.lastUs, opts.startMs, span.dtMs)
    result.held = kept.held
    result.outside = kept.outside
    return
  var keep = newSeq[bool](shots.shots.len)
  var i = 0
  var saw = false
  while i < shots.shots.len:
    ctx.setPhase "counting"
    ctx.checkCancelled()
    let j = min(i + CountBatch, shots.shots.len)
    let probe = planSlices(span.streams, shots.shots.toOpenArray(i, j - 1), window,
      soShotRecords, opts.align)
    if not saw:
      if probe.receiverCount == 0 or probe.len == 0:
        result.reason = "The recording has no live trace to slice."
        return
      saw = true
    for k in 0 ..< j - i:
      keep[i + k] = recordStartsInside(probe, k, span.firstUs, span.lastUs,
        shots.shots[i + k].timeUs, opts.startMs, span.dtMs)
    i = j
  let kept = shotsKept(shots, keep)
  result.held = kept.held
  result.outside = kept.outside

proc countHeldWork(file: ptr SeismicFile; source: string; shots: CutShots; opts: CutOptions;
    cache: ptr HeldCacheObj; cacheKey: string; into: ptr HeldCount): JobWork {.jobMaker.} =
  ## Counts the shots whose record starts inside `source`, into `into` (not nil). `cache`
  ## (nil, or the streams of this file) is that address: the work reads it and does not
  ## change it. The caller keeps it until the work is back (`holdRef`).
  let kept = cache
  let box = into
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      var made: HeldCache = nil
      var counted = HeldCount()
      try:
        ctx.checkCancelled()
        var span: SliceSpan = nil
        if kept != nil and kept.span != nil and kept.key == cacheKey:
          span = kept.span
        else:
          let read = readSpan(ctx, file, source, opts)
          span = read.span
          counted.reason = read.reason
          if span != nil: made = HeldCache(key: cacheKey, span: span)
        if counted.reason.len == 0 and span != nil:
          ctx.setPhase "counting"
          ctx.checkCancelled()
          counted = countFrom(ctx, span, shots, opts)
          counted.cache = made
        elif counted.reason.len == 0:
          counted.reason = "The recording could not be read."
      except JobCancelledError:
        raise
      except SegCancelledError:
        raise newException(JobCancelledError, "cancelled")
      except CatchableError as e:
        counted.reason = if e.msg.len > 0: firstLine(e.msg) else: $e.name
        counted.cache = made
      box[] = counted

proc countHeldSpec(source: string; readFile: bool): JobSpec =
  JobSpec(title: "Count shots in " & extractFilename(source), lane: jlBackground,
    reads: if readFile: @[source] else: @[], auto: true)

proc startHeldCount*(jobs: Jobs; file: ptr SeismicFile; source: string; shots: CutShots;
    opts: CutOptions; cache: HeldCache; cacheKey: string): HeldFlight =
  ## Submits the count of the shots of `shots` whose record starts inside `source`. `cache` is
  ## reused when its key is `cacheKey`, and then the file is not read: the work is given that
  ## address, so keep the ref until the work is back (`holdRef`). Keep the flight until it is
  ## `over`, then `take` it, or `retire` it to give the job up.
  let reuse = cache != nil and cache.span != nil and cache.key == cacheKey
  let used = if reuse: cache else: nil
  let cachePtr = if used == nil: nil else: addr used[]
  result = HeldFlight(output: new HeldCount, lent: used)
  result.job = jobs.submit(countHeldSpec(source, not reuse),
    countHeldWork(if reuse: nil else: file, source, shots, opts,
      cachePtr, cacheKey, addr result.output[]))

proc ended*(f: HeldFlight; jobs: Jobs): bool =
  ## Whether the job is listed as over (or is gone). Its work may still run (`over` tells).
  if f.job == NoJob: return true
  let info = jobs.info(f.job)
  info.isNone or info.get.state notin {jsQueued, jsRunning}

proc over*(f: HeldFlight; jobs: Jobs): bool =
  ## Whether the job's work is back: over, and no thread runs it. Only then may the result be read.
  f.ended(jobs) and not jobs.workingOn(f.job)

proc take*(f: var HeldFlight): HeldCount =
  ## What the job made, once it is `over`. The flight names no job after.
  if f.output != nil: result = move f.output[]
  f = HeldFlight()

proc retire*(left: var seq[HeldFlight]; f: var HeldFlight; jobs: Jobs) =
  ## Gives the job of `f` up: it is cancelled, and what its work uses stays in `left` until the
  ## work is back (`dropOver`). The flight names no job after.
  if f.job != NoJob:
    discard jobs.cancel(f.job)
    left.add move f
  f = HeldFlight()

proc dropOver*(left: var seq[HeldFlight]; jobs: Jobs) =
  ## Lets go of the flights whose work is back.
  if left.len > 0: left.keepItIf(not it.over(jobs))

proc keepForStragglers*(flights: openArray[HeldFlight]; jobs: Jobs) =
  ## At the quit: what the work of a count left running uses stays to the end of the process,
  ## instead of being released under it.
  for f in flights:
    if f.job != NoJob and not f.over(jobs):
      if f.output != nil: GC_ref(f.output)
      if f.lent != nil: GC_ref(f.lent)
