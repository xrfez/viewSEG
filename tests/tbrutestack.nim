## A stack uses the chosen velocity and the survey's CMP bins.
## With an empty job, the typed velocity produced no section.
## A fixed velocity flattened the wrong event. Removing kills, reversal or shift changed
## the section. Ignoring timing let incompatible traces reach the stack, and removing
## the budget check let it run. Ignoring the chunk callback kept decoding after cancel.
## Bypassing publication sent a cancelled answer. The in-memory result was a gather.
## Removing the exclusive part claim or the no-replace move lost an existing file.
## Without the folder and stem checks, output escaped its folder. Writing zero fold made a file.
## Skipping cleanup left a part after cancellation, a short write or a failed move.
## A shift passed on without its sign turned moved the event the other way. Without the
## empty and off-line findings a listed file was missing from the summary. Omitting
## the first error lost the reader's reason. Counting files with contributions hid names.
## Skipping a changed input between passes published a partial sum. Without the final
## stamp or cut check the job missed a change or lost the reason. Counting filters before the
## stack counted a trace that never entered it. Omitting the exact start and position
## left an unrepresentable half millisecond and a bin at the origin unexplained.
## Bypassing the header read check published a section missing its first trace.
## Refusing degrees alone stacked a survey in arc seconds or DMS. Without the station
## lookup nothing said that traces lay where their headers put them. Reading the join's
## change marks, or passing over the station moves, counted traces of known positions.
## Saying that the stack left station names blank even with no section gave a false note.
## Counting only the kernel let a file whose headers alone exceeded the budget stack.
## Dropping the checked sum overflowed when file buffers were added to the kernel estimate.
## Counting only picks during lookahead missed the survey join's copy of the next file's keys.
## Counting that copy for the next file alone let one file with few traces on the line stack
## in two thirds of its peak. Without the scans before the plan a large file off the line cost
## nothing, and neither did the picks waiting beside its scan. Adding the kernel to those scans
## counted memory not yet held. Leaving out the join's list of traces the survey lacks, or the
## copy and table the kernel makes of a selection, put the estimate under the measured peak.

import std/[assertions, atomics, math, options, os, sequtils, strutils, tempfiles, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG/[batch, core/rows, stack/binning, stack/nmo, stack/stack, velocity/model]
when defined(posix):
  from std/posix import RLimit, getrlimit, setrlimit, signal, SIGXFSZ, SIG_IGN, SIG_DFL
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint
import viewSEG/core/[brutestack, cmpgather, components, cutfile, edits, jobs, join, processing,
  receivergather, session, stationmoves, tracerules]
import utils/[faultyfs, steps, waiting]

type
  Run = object
    info: JobInfo
    answer: BruteStackResult
    replies: int

  Input = object
    record, channel: int
    centre, north, offset: float64
    delay: float64
    interval: float64 = 2000
    samples: int = 501
    amplitude: float32 = 1
    unplaced: bool
    midpointOnly: bool
    code: int = 12

  CmpRun = object
    answer: CmpGatherResult

proc write(path: string; rows: seq[Input]): BruteStackFile =
  var writer = openSeismicWriter(path, SegyOutputOptions(measurementSystem: 1))
  for row in rows:
    var k = initTraceKeys()
    k.record = float64(row.record)
    k.channel = float64(row.channel)
    k.traceCode = int16(row.code)
    k.status = tsLive
    k.t0Ms = row.delay
    k.intervalUs = row.interval
    if row.midpointOnly:
      k.cmpX = row.centre
      k.cmpY = row.north
    elif not row.unplaced:
      k.srcX = row.centre - row.offset / 2
      k.rcvX = row.centre + row.offset / 2
      k.srcY = row.north
      k.rcvY = row.north
    k.offset = 7 # The file's reported offset is unrelated to its geometry.
    var samples = newSeq[float32](row.samples)
    let event = hypot(600, row.offset / 2)
    for i in 0..<samples.len:
      let t = row.delay + float64(i) * row.interval / 1000
      let d = (t - event) / 5
      samples[i] = row.amplitude * float32(0.001 + exp(-d * d))
    writer.writeTrace(k, samples)
  doAssert writer.close().len == 0
  result = BruteStackFile(path: path)

proc receive(target: pointer; job: JobId; answer: sink BruteStackResult) {.nimcall, gcsafe.} =
  let run = cast[ptr Run](target)
  inc run.replies
  run.answer = answer

proc done(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.active.len == 0), "brute stack did not finish"
  result = jobs.info(id).get

proc collect(jobs: Jobs; ask: BruteStackAsk): Run =
  let id = jobs.submit(bruteStackSpec(ask), bruteStackWork(ask, addr result, receive))
  result.info = jobs.done(id)

proc opened(answer: BruteStackResult): Session =
  let path = answer.path
  doAssert fileExists(path), "missing stack file " & path & " " & answer.said
  result = newSession(path, openSeismic(path, keys = true))

proc empty(folder: string): bool =
  result = true
  for entry in walkDir(folder):
    return false

proc samples(s: Session; i: int): seq[float32] =
  var log: DiagLog
  result = s.file.readTraces([i], 0..<501, log).toFlatSeq
  doAssert not log.hasErrors

proc bytes(s: Session): seq[byte] =
  result = s.file.copyBytes(0, int(s.file.mappedSize))

proc writeMultiplexed(path: string): BruteStackFile =
  # One Rev 0 channel and four 2 ms scans, each carrying one IEEE sample.
  let header = SegdGeneralHeader1(fileNumber: 12, formatCode: 58, year: 85, julianDay: 123,
    baseScanInterval16: 32, unused20: [0'u8, 0, 0x12], recordType: 8, recordLength: 1,
    scanTypesPerRecord: 1, channelSetsPerScanType: 1, skewBlocks: 1)
  let channel = SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1,
    endTime: 4, channelCount: 1, channelType: 1, gainControl: 3)
  let sink = openDiskSink(path)
  defer: sink.close()
  sink.writeRecord(header.encoded)
  sink.writeRecord(channel.encoded)
  sink.writeRecord(default(array[32, byte]))
  for i in 0..3:
    sink.writeRecord([0xFF'u8, 0xFF, 0xFF, 1, 0, byte(2 * i), 0, 0, 0x3F, 0x80, 0, 0])
  result = BruteStackFile(path: path)

proc receiveCmp(target: pointer; job: JobId; answer: sink CmpGatherResult) {.nimcall, gcsafe.} =
  cast[ptr CmpRun](target).answer = answer

proc cmpCount(jobs: Jobs; ask: BruteStackAsk; i, j: Natural): int =
  var cmp = CmpGatherAsk(survey: ask.survey, options: ask.options, moves: ask.moves,
    grid: ask.grid, inline: i, crossline: j, component: ask.component, rules: ask.rules)
  for f in ask.files:
    cmp.files.add CmpGatherFile(path: f.path, size: getFileSize(f.path), kills: f.kills)
  var got: CmpRun
  let id = jobs.submit(cmpGatherSpec(cmp), cmpGatherWork(cmp, addr got, receiveCmp))
  let info = jobs.done(id)
  doAssert info.state == jsDone, info.error
  if got.answer.session != nil:
    result = got.answer.session.file.len - got.answer.killed.len

proc fold(s: Session; i: int): int =
  for field in s.file.traceHeaders(i):
    if field.field == "numHorzStacked":
      return parseInt($field.value)

var
  decodedFiles, chunks: Atomic[int]
  releaseChunk: Gate

proc countDecode(job: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if not back and phase.startsWith("stacking "):
    discard decodedFiles.fetchAdd(1)

proc countChunks(job: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if not back and phase == "stacked a chunk" and chunks.fetchAdd(1) == 0:
    discard waitUntil(releaseChunk.isOpen)

proc main*() =
  createDir(".scratch")
  let dir = createTempDir("test-brutestack-", "", absolutePath(".scratch"))
  defer: removeDir(dir)
  var survey = initSurveyGeometry()
  survey.addSource(1, 1, 1, 1000, 1000)
  survey.addReceiver(10, 1, 1, 1000, 1000)
  survey.addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 99,
    recordIncrement: 1, srcLine: 1, srcPoint: 1, srcIndex: 1, fromChannel: 1, toChannel: 1,
    channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 1, rcvIndex: 1)]))
  let first = write(dir / "first.sgy", @[
    Input(record: 1, channel: 1, centre: 1000, north: 1000, offset: 1000),
    Input(record: 1, channel: 2, centre: 1200, north: 1000, offset: 500),
    Input(record: 1, channel: 3, centre: 1000, north: 800, offset: 500)])
  let second = write(dir / "second.sgy", @[
    Input(record: 2, channel: 1, centre: 1000, north: 1000, offset: 0),
    Input(record: 2, channel: 2, centre: 1200, north: 1000, offset: 0)])
  let ask = BruteStackAsk(files: @[first, second], survey: addr survey,
    grid: gridBinning(1000, 1000, 90, 200, 200, 2, 3, firstInline = 11,
      firstCrossline = 21, inlineStep = 2, crosslineStep = 3),
    projectUnit: suMetres, velocity: @[VelocityKnot(tMs: 600, vrms: 2000)],
    stretchMute: Inf, folder: dir / "sections", stem: "inline 11 at 2000")
  let jobs = initJobs()
  defer: jobs.stop()
  jobs.setItemThreads(2)
  block typedVelocity:
    let got = jobs.collect(ask)
    doAssert got.info.state == jsDone and got.replies == 1 and got.answer.path.len > 0,
      "typed velocity produced no section: " & got.info.error
    let path = ask.folder / (ask.stem & ".sgy")
    doAssert got.answer.path == path, "the first name was skipped"
    let original = readFile(path)
    let section = got.answer.opened
    for i in 0..1:
      doAssert section.samples(i)[300] > 0.9,
        "the typed velocity did not flatten the event"
    var slower = ask
    slower.velocity = @[VelocityKnot(tMs: 600, vrms: 1400)]
    let other = jobs.collect(slower)
    doAssert other.answer.path == ask.folder / (ask.stem & " 2.sgy") and
      readFile(path) == original, "the second run replaced the first"
    doAssert other.answer.opened.samples(0)[300] < 0.65,
      "a different velocity also flattened the event"

  block lineAndFold:
    let got = jobs.collect(ask).answer
    let s = got.opened
    doAssert not s.file.inMemory and not s.gathered, "the stack was not an ordinary disk file"
    doAssert "leaves the source and receiver station names blank" in got.said
    doAssert s.file.len == 3 and got.filesStacked == 2 and
      got.tracesStacked == 4 and got.binsWithFold == 2, "wrong inline membership"
    doAssert not s.derived and s.gatherSource(0) == "" and
      s.file.index.segy.binary.traceSorting == 4 and s.file.index.segy.binary.measurementSystem == 1
    doAssert "inline 11" in s.name and "2000" in s.name, "the section lost its line or velocity"
    let grid = gridBinning(1000, 1000, 90, 200, 200, 1, 3, firstInline = 11,
      firstCrossline = 21, crosslineStep = 3)
    var acc: StackAccumulator[float32]
    for input in ask.files:
      var file = openSeismic(input.path, keys = true)
      defer: file.close()
      for i in 0..1:
        file.mindex.keys[i].deriveGeometry(overwrite = true)
      acc.bruteStackInto(file, 0..1, grid, rmsVelocity(ask.velocity),
        initBruteStackOptions(nmo = initNmoParams(maxStretch = Inf)))
    let stack = acc.finishBruteStack(grid)
    let rows = rowBlock(stack.data)
    for i in 0..2:
      let want = stack.stackKeys(i)
      let k = s.file.traceKeys(i)
      doAssert k.srcLine.isNaN and k.srcPoint.isNaN and k.rcvLine.isNaN and k.rcvPoint.isNaN,
        "a stack bin claimed a source or receiver station"
      doAssert k.ensemble == want.ensemble and k.status == want.status and
        k.intervalUs == want.intervalUs and k.t0Ms == want.t0Ms and k.inline == want.inline and
        k.crossline == want.crossline and k.cmpX == want.cmpX and k.cmpY == want.cmpY and
        s.fold(i) == stack.maxFold(i), "the file lost the stack keys of bin " & $i
      let actual = s.samples(i)
      doAssert equalMem(addr actual[0], rows.rowPtr(i), actual.len * sizeof(float32)),
        "samples differ from the accumulator in bin " & $i
    for i in 0..1:
      let k = s.file.traceKeys(i)
      doAssert k.inline == 11 and k.crossline == float64(21 + 3 * i) and
        k.cmpX == float64(1000 + 200 * i) and k.cmpY == 1000, "wrong survey bin headers"
      doAssert s.fold(i) == jobs.cmpCount(ask, 0, i), "inline fold differs from the live CMP count"
    var cross = ask
    cross.line = StackLine(kind: Crossline)
    let c = jobs.collect(cross).answer.opened
    doAssert c.file.len == 2 and c.file.traceKeys(1).inline == 13 and
      c.file.traceKeys(1).cmpY == 800, "wrong crossline membership or direction"
    for i in 0..1:
      doAssert c.fold(i) == jobs.cmpCount(ask, i, 0),
        "crossline fold differs from the live CMP count"
    var twoD = ask
    twoD.line = StackLine(kind: Line2D)
    twoD.grid = lineBinning(1000, 1000, 90, 200, 3, firstCdp = 4, maxOffLine = 25, cdpStep = 2)
    let d = jobs.collect(twoD).answer.opened
    doAssert d.file.len == 3 and d.file.traceKeys(1).ensemble == 6 and
      d.fold(1) == jobs.cmpCount(twoD, 0, 1), "wrong membership or numbering for the 2D line"

  block writtenUnits:
    for (unit, system) in [(suNotGiven, 0'i16), (suMetres, 1'i16), (suFeet, 2'i16),
        (suUsFeet, 2'i16)]:
      var measured = ask
      measured.projectUnit = unit
      let got = jobs.collect(measured)
      doAssert got.info.state == jsDone, $unit & " " & got.info.error
      doAssert got.answer.opened.file.index.segy.binary.measurementSystem == system,
        "wrong measurement system for " & $unit

  block countedWords:
    var few = ask
    few.files = @[write(dir / "single.sgy", @[
      Input(record: 1, channel: 1, centre: 1000, north: 1000)])]
    let one = jobs.collect(few).answer.said
    doAssert "stacked 1 trace from 1 file into 1 bin with fold." in one, one
    let several = jobs.collect(ask).answer.said
    doAssert "stacked 4 traces from 2 files into 2 bins with fold." in several, several
    for i in 0..5:
      few.files.add BruteStackFile(path: dir / ("absent-" & $i & ".sgy"))
    let six = jobs.collect(few).answer.said
    doAssert "6 files gave no trace." in six and six.endsWith(", and 1 more file."), six

  block headerPositions:
    # Record 99 has both stations in the survey, 98 only the source, 97 only the receiver.
    var partial = initSurveyGeometry()
    partial.addSource(1, 1, 1, 1000, 1000)
    partial.addReceiver(10, 1, 1, 1000, 1000)
    var relations: seq[SpsRelation] = @[]
    for (record, source, receiver) in [(99, 1.0, 1.0), (98, 1.0, 2.0), (97, 2.0, 1.0)]:
      relations.add SpsRelation(recordType: 'X', fieldRecord: record, recordIncrement: 1,
        srcLine: 1, srcPoint: source, srcIndex: 1, fromChannel: 1, toChannel: 1,
        channelIncrement: 1, rcvLine: 10, fromReceiver: receiver, toReceiver: receiver,
        rcvIndex: 1)
    partial.addSps(SpsFile(relations: relations))
    const words = "using a header position for at least one missing station"
    proc said(name: string; records: seq[int]; moves = StationMoves(); shifted = -1): string =
      var rows: seq[Input] = @[]
      for record in records:
        rows.add Input(record: record, channel: 1, centre: 1000, north: 1000)
      var placed = ask
      placed.survey = addr partial
      placed.files = @[write(dir / name, rows)]
      placed.moves = moves
      if shifted >= 0:
        discard placed.files[0].edits.setTimeShifts([shifted], 5000.0, 2.0)
      let got = jobs.collect(placed)
      doAssert got.info.state == jsDone, got.info.error
      doAssert got.answer.tracesStacked == records.len - ord(shifted >= 0), got.answer.said
      result = got.answer.said
    let known = said("known.sgy", @[99, 99])
    doAssert "Findings" notin known, "surveyed traces got findings " & known
    let none = said("strangers.sgy", @[1, 2, 3])
    doAssert "Findings: 3 traces " & words & "." in none, none
    let some = said("some.sgy", @[99, 1, 99])
    doAssert "Findings: 1 trace " & words & "." in some, some
    let ends = said("ends.sgy", @[98, 97, 99])
    doAssert "Findings: 2 traces " & words & "." in ends,
      "a trace with one station missing was not counted " & ends
    var moves: StationMoves
    moves.add StationMove(station: stationKey(10, 2, 1), x: 1000, y: 1000)
    let moved = said("moved.sgy", @[98, 97], moves)
    doAssert "Findings: 1 trace " & words & "." in moved,
      "a moved station still counted as the header's " & moved
    let muted = said("shifted.sgy", @[99, 1, 2], shifted = 1)
    doAssert "1 trace " & words in muted and "1 trace without live samples" in muted,
      "a muted trace was counted at its header's position " & muted
    var two = ask
    two.survey = addr partial
    let both = jobs.collect(two).answer
    doAssert both.tracesStacked == 4 and "Findings: 4 traces " & words & "." in both.said,
      "the files' counts were not summed " & both.said

  block corrections:
    var edited = ask
    edited.files[0].kills = @[1]
    discard edited.files[1].edits.change(teKilled, [1], true)
    discard edited.files[1].edits.change(teReversed, [0], true)
    let got = jobs.collect(edited).answer
    doAssert got.binsWithFold == 1 and got.tracesStacked == 2 and "2 traces killed" in got.said,
      "file kills did not remove the traces"
    doAssert abs(got.opened.samples(0)[300]) < 0.1, "reversal was lost"

    # At zero offset the correction leaves the trace as it is, so the stack of one trace is
    # what the display draws for it.
    var log: DiagLog
    var recorded = openSeismic(second.path)
    let source = recorded.readTraces([0], 0..<501, log).toFlatSeq
    recorded.close()
    for shiftMs in [20.0, -20.0]:
      var shifted = ask
      shifted.files = @[second]
      shifted.files[0].kills = @[1]
      discard shifted.files[0].edits.setTimeShifts([0], shiftMs, 2.0)
      var wanted = source
      wanted.applyStoredShift(shiftMs, 2.0)
      doAssert wanted.maxIndex == 300 + int(shiftMs / 2)
      let stacked = jobs.collect(shifted).answer.opened.samples(0)
      doAssert stacked.maxIndex == wanted.maxIndex, "a stored shift of " & $shiftMs &
        " ms peaks at sample " & $stacked.maxIndex & ", not " & $wanted.maxIndex
      for i, x in stacked:
        doAssert abs(x - wanted[i]) < 1e-4, "sample " & $i & " differs at a shift of " & $shiftMs

  block surveyAndRules:
    let input = write(dir / "joined.sgy", @[
      Input(record: 99, channel: 1, unplaced: true),
      Input(record: 1, channel: 1, centre: 1000, north: 1000, code: 13)])
    var joined = ask
    joined.files = @[input]
    joined.component = some(TraceSensor(kind: ckVertical))
    let got = jobs.collect(joined).answer
    doAssert got.tracesStacked == 1 and got.opened.samples(0)[300] > 0.9,
      "the survey join or component selection changed the stack"
    let station = stationKey(10, 1, 1)
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkReversed, always: true, on: true))
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkFilter, always: true, on: true, filter: OwnFilter(spec: Processing(band: pbLowCut))))
    let filtered = jobs.collect(joined).answer
    doAssert filtered.opened.samples(0)[300] < -0.9 and "stacked unfiltered" in filtered.said,
      "the reversal rule or the skipped filter was lost"
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkKilled, always: true, on: true))
    let killed = jobs.collect(joined).answer
    doAssert killed.path.len == 0 and "1 trace killed" in killed.said,
      "a kill rule left the trace in the stack"
    doAssert "leaves the source and receiver station names blank" notin killed.said,
      "an unwritten section reported its station headers"
    var moved = ask
    moved.files = @[input]
    moved.component = joined.component
    moved.moves.add StationMove(station: station, x: 1400, y: 1000)
    let relocated = jobs.collect(moved).answer.opened
    doAssert relocated.file.traceKeys(1).crossline == 24 and
      relocated.file.traceKeys(1).status == tsLive,
      "a moved station did not move the trace to its new bin"

    # Two traces with the same filter, one of them shifted off its own end.
    var muted = ask
    muted.files = @[second]
    discard muted.files[0].edits.setOwnFilters([0, 1],
      OwnFilter(spec: Processing(band: pbLowCut)))
    doAssert "2 traces with their own filter" in jobs.collect(muted).answer.said
    discard muted.files[0].edits.setTimeShifts([1], 5000.0, 2.0)
    let kept = jobs.collect(muted).answer
    doAssert kept.tracesStacked == 1 and "1 trace without live samples" in kept.said and
      "1 trace with their own filter" in kept.said,
      "a muted trace was counted as stacked unfiltered: " & kept.said

    muted.files.add first
    muted.files[0].kills = @[0]
    let single = jobs.collect(muted).answer
    doAssert single.tracesStacked == 2 and single.filesStacked == 1,
      "a file whose only trace was muted was counted as stacked"

  block unknownStart:
    let raw = write(dir / "raw-delay.sgy", @[
      Input(record: 1, channel: 1, centre: 1000, north: 1000, delay: 2)])
    var data = readSegy(raw.path)
    var ext = initExtendedTextHeader()
    ext.addText("SEG", "Layout",
      "<segy-layout><entry name=\"other\" byte=\"109\" type=\"int2\"/></segy-layout>", "text/xml")
    ext.addEndText()
    data.file.extended = ext
    data.file.binary.numExtTextHeaders = int16(ext.recordCount)
    let path = dir / "unknown-delay.sgy"
    let sink = openDiskSink(path)
    var writer = openSegyWriter(sink, data.file, initSegyWriteOptions(data.file))
    writer.writeTrace(data.traces[0])
    writer.close()
    sink.close()
    var withUnknown = ask
    withUnknown.files = @[BruteStackFile(path: path)]
    let got = jobs.collect(withUnknown).answer
    doAssert got.tracesStacked == 1 and got.opened.file.traceKeys(0).t0Ms == 0 and
      "unknown start used as 0 ms" in got.said, "the unknown start was not used as zero"

  block headerPrecision:
    let path = dir / "late.sg2"
    var header = initSeg2File()
    header.traceCount = 1
    var writer = openSeg2Writer(path, header)
    var trace = Seg2Trace(formatCode: 4)
    trace["DELAY"] = "4.0005"
    trace["SAMPLE_INTERVAL"] = "0.0005"
    trace["SOURCE_LOCATION"] = "-1 0 0"
    trace["RECEIVER_LOCATION"] = "1 0 0"
    writer.writeTrace(trace, newSeqWith(501, 1'f32))
    writer.close()
    var late = ask
    late.files = @[BruteStackFile(path: path)]
    late.grid = gridBinning(0, 0, 90, 200, 200, 1, 1, firstInline = 11, firstCrossline = 21)
    let got = jobs.collect(late)
    doAssert got.info.state == jsDone and got.answer.binsWithFold == 1,
      got.info.error & got.answer.said
    let section = got.answer.opened
    let k = section.file.traceKeys(0)
    doAssert k.inline == 11 and k.crossline == 21 and k.intervalUs == 500
    doAssert "4000.5 ms" in got.answer.said and $k.t0Ms & " ms" in got.answer.said,
      "the exact and written starts were lost " & got.answer.said
    doAssert "trace 1" in got.answer.said and "(0, 0)" in got.answer.said,
      "the origin was lost " & got.answer.said

  block timingAndUnreadable:
    var mixed = ask
    let source = Input(record: 3, channel: 1, centre: 1000, north: 1000)
    mixed.files.insert(write(dir / "one-ms.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 1000, interval: 1000)]), 1)
    mixed.files.add write(dir / "different-start.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 1000, delay: 1)])
    mixed.files.add write(dir / "aligned-start.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 1000, delay: -4)])
    mixed.files.add write(dir / "unplaced.sgy", @[
      Input(record: 3, channel: 1, unplaced: true)])
    mixed.files.add BruteStackFile(path: dir / "missing.sgy")
    let got = jobs.collect(mixed)
    doAssert got.info.state == jsDone and got.answer.tracesStacked == 5, got.info.error
    doAssert got.answer.opened.file.traceKeys(0).t0Ms == -4,
      "an aligned earlier start did not extend the section"
    for words in ["one-ms.sgy", "another sample interval", "different-start.sgy",
        "start that would need resampling", "unplaced.sgy", "without a position",
        "missing.sgy", "unreadable"]:
      doAssert words in got.answer.said, got.answer.said
    for i in 0..3:
      mixed.files.add write(dir / ("extra-" & $i & ".sgy"), @[source])
      mixed.files[^1].kills = @[0]
    discard mixed.files[0].edits.setOwnFilters([1],
      OwnFilter(spec: Processing(band: pbLowCut)))
    let named = jobs.collect(mixed).answer.said
    doAssert "8 files gave no trace" in named and "extra-0.sgy" in named and
      "extra-1.sgy" notin named and "3 more files" in named,
      "wrong count or names of files that gave no trace " & named

    mixed.files = @[write(dir / "mixed.sgy", @[source,
      Input(record: 3, channel: 2, centre: 1000, north: 1000, interval: 1000),
      Input(record: 3, channel: 3, centre: 1000, north: 1000, delay: 1),
      Input(record: 3, channel: 4, centre: 1000, north: 1000, midpointOnly: true)])]
    let part = jobs.collect(mixed)
    doAssert part.info.state == jsDone and part.answer.tracesStacked == 1,
      "incompatible traces reached the stack from a mixed file: " & part.info.error
    doAssert "without a position or offset" in part.answer.said,
      "a trace with only a midpoint lost its missing-offset count"

  block everyFileAccountedFor:
    let row = Input(record: 3, channel: 1, centre: 1000, north: 1000)
    let one = readFile(write(dir / "one.sgy", @[row]).path)
    proc alone(f: BruteStackFile; component = none(TraceSensor)): BruteStackResult =
      var pair = ask
      pair.files = @[second, f]
      pair.component = component
      pair.cacheDir = dir / "indexes"
      discard jobs.collect(pair)
      result = jobs.collect(pair).answer # with the saved index, as a second stack reads it
    for (name, data) in [("short.sgy", one.substr(0, one.high - 100)),
        ("unknown.sgy", "unknown format")]:
      let path = dir / name
      writeFile(path, data)
      var input = openSeismic(path, keys = true)
      defer: input.close()
      var why = ""
      for diag in input.log:
        if diag.severity in {sevError, sevFatal}:
          why = firstLine(diag.msg)
          break
      doAssert why.len > 0, "expected a reader error for " & name
      let got = alone(BruteStackFile(path: path))
      doAssert got.tracesStacked == 2 and "1 file gave no trace" in got.said and
        name in got.said and why in got.said, "lost the first error of " & name & " " & got.said
    let barePath = dir / "bare.sgy"
    writeFile(barePath, one.substr(0, 3599))
    let bare = alone(BruteStackFile(path: barePath))
    doAssert "bare.sgy (without traces" in bare.said, "an empty file was not named " & bare.said
    let elsewhere = alone(write(dir / "elsewhere.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 800)]))
    doAssert "1 file has no trace on the line." in elsewhere.said and
      "elsewhere.sgy (no trace on the line)" in elsewhere.said and
      "1 file gave no trace" in elsewhere.said,
      "a file off the line was missed " & elsewhere.said
    let unplaced = alone(write(dir / "nowhere.sgy", @[
      Input(record: 3, channel: 1, unplaced: true)]))
    doAssert "nowhere.sgy (1 trace without a position" in unplaced.said and
      "no trace on the line" notin unplaced.said,
      "a file without positions was not named, or was also counted: " & unplaced.said
    let other = alone(write(dir / "other.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 1000, code: 13)]),
      some(TraceSensor(kind: ckVertical)))
    doAssert other.tracesStacked == 2 and
      "other.sgy (without a live trace of the component)" in other.said,
      "a file of another component was not named: " & other.said

  block noFold:
    var noneLive = ask
    noneLive.folder = dir / "no fold"
    noneLive.files = @[second]
    discard noneLive.files[0].edits.setTimeShifts([0, 1], 5000.0, 2.0)
    let got = jobs.collect(noneLive)
    doAssert got.info.state == jsDone and got.replies == 1 and got.answer.path.len == 0 and
      got.answer.binsWithFold == 0 and not dirExists(noneLive.folder),
      "a line without fold wrote a section or lost the summary"

  block budgetBeforeSamples:
    var tight = ask
    tight.memoryBudget = 1
    decodedFiles.store(0)
    setJobHook(countDecode)
    let got = jobs.collect(tight)
    setJobHook(nil)
    doAssert got.replies == 0 and "3 bins" in got.info.error and
      "estimate" in got.info.error and "budget is 1 byte" in got.info.error,
      "over-budget stack was not refused: " & got.info.error
    doAssert decodedFiles.load == 0, "an over-budget stack started decoding"

  block stackMemory:
    const
      traceCount = 30_000
      sampleCount = 2
      headerBytes = traceCount * sizeof(TraceKeys)
    let recording = write(dir / "dense.sgy",
      newSeqWith(traceCount, Input(record: 1, channel: 1, centre: 1000, north: 1000,
        samples: sampleCount)))
    var dense = ask
    dense.files = @[recording]
    dense.folder = dir / "dense stack"
    let kernel = bruteStackMemory(float32, 3, sampleCount, sampleCount, dense.workers,
      velocityCacheBytes = 0)
    doAssert kernel < headerBytes
    dense.memoryBudget = headerBytes - 1
    decodedFiles.store(0)
    setJobHook(countDecode)
    let refused = jobs.collect(dense)
    setJobHook(nil)
    doAssert refused.replies == 0 and decodedFiles.load == 0,
      "stacked samples although headers alone exceeded the budget"
    doAssert not dirExists(dense.folder)

    let words = "The estimate is "
    let bytes = refused.info.error.split(words)[1].split(' ')[0].parseInt
    doAssert bytes > kernel + headerBytes, "picks and selections were missing"
    dense.memoryBudget = bytes - 1
    let short = jobs.collect(dense)
    doAssert short.replies == 0 and words & $bytes & " bytes." in short.info.error,
      "stack accepted a budget one byte short"
    dense.memoryBudget = bytes
    let exact = jobs.collect(dense)
    doAssert exact.info.state == jsDone and exact.answer.tracesStacked == traceCount and
      words & $bytes & " bytes." in exact.answer.said, "stack refused its exact budget"

    let next = dir / "next dense.sgy"
    copyFile(recording.path, next)
    dense.files.add BruteStackFile(path: next)
    let paired = jobs.collect(dense)
    doAssert paired.replies == 0 and words in paired.info.error,
      "the next file's index and picks were missing"
    let pairedBytes = paired.info.error.split(words)[1].split(' ')[0].parseInt
    doAssert pairedBytes >= bytes + 2 * headerBytes, "the survey join's key copy was missing"

    dense.files.setLen(1)
    dense.memoryBudget = 1
    var lo = 1
    var hi = high(int) div 2
    while lo < hi:
      let mid = lo + (hi - lo + 1) div 2
      try:
        discard bruteStackMemory(float32, 3, sampleCount, sampleCount, mid,
          velocityCacheBytes = 0)
        lo = mid
      except ValueError:
        hi = mid - 1
    # The largest representable kernel estimate leaves less room than the trace index.
    dense.workers = lo
    let overflow = jobs.collect(dense)
    doAssert overflow.replies == 0 and "The memory estimate overflows." in overflow.info.error,
      "adding file memory did not report estimate overflow"

  block memoryMoments:
    const
      many = 60_000
      few = 4
      keyBytes = many * sizeof(TraceKeys)
      indexBytes = keyBytes + many * sizeof(TraceEntry)
    proc recording(name: string; onLine, offLine: int; otherInterval = 0): BruteStackFile =
      var rows = newSeqWith(onLine, Input(record: 1, channel: 1, centre: 1000, north: 1000,
        samples: 2))
      rows.add newSeqWith(offLine, Input(record: 1, channel: 1, centre: 1000, north: 800,
        samples: 2))
      rows.add newSeqWith(otherInterval, Input(record: 1, channel: 1, centre: 1000,
        north: 1000, samples: 2, interval: 4000))
      result = write(dir / name, rows)
    proc estimate(files: varargs[BruteStackFile]): int =
      var tight = ask
      tight.files = @files
      tight.memoryBudget = 1
      let got = jobs.collect(tight)
      doAssert got.replies == 0 and "The estimate is " in got.info.error, got.info.error
      result = got.info.error.split("The estimate is ")[1].split(' ')[0].parseInt
    let kernel = bruteStackMemory(float32, 3, 2, 2, ask.workers, velocityCacheBytes = 0)
    let fewOnLine = recording("few on line.sgy", few, many - few)
    let offLine = recording("off line.sgy", 0, many)
    let small = recording("small.sgy", few, 0)
    let dense = recording("all on line.sgy", many div 2, 0)
    let halfFits = recording("half fits.sgy", many div 4, 0, otherInterval = many div 4)

    # The estimate before the key copy of the file being joined was counted.
    var tight = ask
    tight.files = @[fewOnLine]
    tight.folder = dir / "few on line"
    tight.memoryBudget = 17_727_080
    let refused = jobs.collect(tight)
    doAssert refused.replies == 0 and "The estimate is " in refused.info.error,
      "a budget without the join's key copy was accepted"

    let one = estimate(fewOnLine)
    doAssert one >= indexBytes + keyBytes + many * sizeof(int),
      "the join's list of traces the survey lacks was missing: " & $one
    doAssert one < kernel + indexBytes + keyBytes,
      "the kernel was counted before it holds anything: " & $one
    for files in [@[small, offLine], @[offLine, small]]:
      doAssert estimate(files) >= indexBytes + keyBytes, "a file off the line was not counted"
    doAssert estimate(small, fewOnLine) >= kernel + indexBytes + keyBytes,
      "the next file's scan was not counted beside the kernel"
    doAssert estimate(dense, offLine) >= estimate(small, offLine) + many div 2 * 64,
      "picks waiting beside the next scan were not counted"

    # Both files hold as many keys and picks. The kernel's table has at least 1.5 slots a trace.
    let selected = estimate(dense) - estimate(halfFits)
    doAssert selected >= many div 4 * (3 * sizeof(int) + sizeof(TraceCorrection) +
      3 * 3 * sizeof(int) div 2), "a selection's copy and table were not counted: " & $selected

  block multiplexed:
    var mixed = ask
    mixed.files.add writeMultiplexed(dir / "multiplexed.sgd")
    let got = jobs.collect(mixed)
    doAssert got.info.state == jsDone and got.answer.tracesStacked == 4 and
      "multiplexed SEG-D needs a demultiplexed copy" in got.answer.said,
      "header preflight did not identify multiplexed SEG-D: " & got.answer.said

  block invalidInputs:
    faultyfs.install()
    let reads = calls(foOpen, dir) + calls(foMapped, dir)
    for pairs in [newSeq[VelocityKnot](), @[VelocityKnot(tMs: NaN, vrms: 2000)],
        @[VelocityKnot(tMs: 0, vrms: 2000)], @[VelocityKnot(tMs: 600, vrms: Inf)],
        @[VelocityKnot(tMs: 600, vrms: -1)],
        @[VelocityKnot(tMs: 600, vrms: 2000), VelocityKnot(tMs: 500, vrms: 2000)]]:
      var invalid = ask
      invalid.velocity = pairs
      let got = jobs.collect(invalid)
      let message =
        if pairs.len == 0: "Enter at least one time-velocity pair"
        elif pairs.len == 1: "must be finite and above zero"
        else: "Times must rise"
      doAssert got.replies == 0 and message in got.info.error,
        "invalid velocity did not get its refusal: " & got.info.error
    var invalid = ask
    invalid.stem = "../outside"
    doAssert "file name" in jobs.collect(invalid).info.error, "accepted a path as the stem"
    invalid = ask
    invalid.folder = ""
    doAssert "folder" in jobs.collect(invalid).info.error, "accepted an empty output folder"
    invalid = ask
    invalid.line.index = 2
    doAssert "inside the survey grid" in jobs.collect(invalid).info.error
    invalid.line = StackLine(kind: Line2D)
    doAssert "of a 2D survey grid" in jobs.collect(invalid).info.error
    invalid = ask
    invalid.grid = lineBinning(1000, 1000, 90, 200, 3)
    doAssert "of a 3D survey grid" in jobs.collect(invalid).info.error
    for unit in [suDegrees, suArcSeconds, suDms]:
      invalid = ask
      invalid.projectUnit = unit
      invalid.folder = dir / "angles"
      let got = jobs.collect(invalid)
      doAssert "units of distance" in got.info.error and got.replies == 0 and
        not dirExists(invalid.folder), "stacked a survey in " & $unit & " " & got.answer.said
    invalid = ask
    invalid.survey = nil
    doAssert "Import the survey" in jobs.collect(invalid).info.error
    var noRelations = initSurveyGeometry()
    invalid.survey = addr noRelations
    doAssert "Import the survey" in jobs.collect(invalid).info.error
    invalid = ask
    invalid.stretchMute = 0
    doAssert "maxStretch must be positive" in jobs.collect(invalid).info.error
    doAssert calls(foOpen, dir) + calls(foMapped, dir) == reads,
      "invalid input caused a recording read"

  block deterministic:
    var single = ask
    var varied: seq[Input] = @[]
    for i in 0..600:
      varied.add Input(record: 1, channel: i + 1, centre: 1000, north: 1000,
        amplitude: [1e8'f32, -1e8, 0.25][i mod 3])
    single.files = @[write(dir / "order.sgy", varied), first, second]
    var many = single
    many.workers = 8
    jobs.setItemThreads(1)
    let one = jobs.collect(single).answer.opened
    jobs.setItemThreads(8)
    let eight = jobs.collect(many).answer.opened
    doAssert one.bytes == eight.bytes, "one worker and eight workers wrote different bytes"

  installSteps()
  block changedSource:
    for phase in ["placing traces on the stack line", "opening stack samples from replaced.sgy",
        "stacking replaced.sgy"]:
      let rows = @[Input(record: 1, channel: 1, centre: 1000, north: 1000)]
      let original = write(dir / "replaced.sgy", rows)
      var pending = ask
      pending.folder = dir / "changed"
      pending.files = @[second, original]
      holdStep(phase)
      defer: releaseStep(phase)
      var got: Run
      let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
      doAssert waitUntil(id in inStep(phase)), "stack did not reach " & phase
      case phase
      of "placing traces on the stack line":
        writeFile(original.path, readFile(original.path).substr(0, 3600))
      of "opening stack samples from replaced.sgy":
        discard write(original.path, rows & rows)
      else:
        setLastModificationTime(original.path, getLastModificationTime(original.path) -
          initDuration(seconds = 10))
      releaseStep(phase)
      let info = jobs.done(id)
      doAssert info.state == jsFailed and got.replies == 0 and "replaced.sgy" in info.error and
        "changed" in info.error and not dirExists(pending.folder),
        "a changed recording was accepted at " & phase & " " & info.error

    let rows = @[Input(record: 1, channel: 1, centre: 1000, north: 1000)]
    let original = write(dir / "changes-in-preflight.sgy", rows)
    var pending = ask
    pending.files = @[original, second]
    fault(original.path, fkHang, {foMapped})
    defer: release(original.path)
    var got: Run
    let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
    doAssert waitUntil(hung() > 0), "stack did not reach the header walk"
    discard write(original.path, rows & rows)
    release(original.path)
    doAssert jobs.done(id).state == jsDone and got.answer.tracesStacked == 2 and
      "changed while its keys were read" in got.answer.said,
      "the preflight accepted a recording changed during the header walk"

  block output:
    var outAsk = ask
    outAsk.folder = dir / "busy"
    createDir(outAsk.folder)
    let path = outAsk.folder / (outAsk.stem & ".sgy")
    let busy = outAsk.folder / (outAsk.stem & ".part")
    writeFile(busy, "unrelated")
    let got = jobs.collect(outAsk)
    doAssert got.answer.path == path and fileExists(path), "a busy part blocked a free name"
    doAssert readFile(busy) == "unrelated", "a pre-existing part was lost"
    outAsk.folder = first.path / "impossible"
    let blocked = jobs.collect(outAsk)
    doAssert blocked.info.state == jsFailed and blocked.replies == 0 and
      "impossible" in blocked.info.error, "folder failure was lost " & blocked.info.error
    outAsk.folder = dir / "failed"
    let dest = outAsk.folder / (outAsk.stem & ".sgy")
    const phase = "publishing the stack"
    holdStep(phase)
    defer: releaseStep(phase)
    var failed: Run
    let id = jobs.submit(bruteStackSpec(outAsk), bruteStackWork(outAsk, addr failed, receive))
    doAssert waitUntil(id in inStep(phase))
    fault(dest, fkFail, {foWrite})
    releaseStep(phase)
    let info = jobs.done(id)
    release(dest)
    doAssert info.state == jsFailed and failed.replies == 0 and empty(outAsk.folder),
      "a failed move left output"

  when defined(posix):
    block fullDrive:
      var limited = ask
      limited.folder = dir / "full"
      var original: RLimit
      doAssert getrlimit(rlimitFsize, original) == 0
      var limit = original
      limit.rlim_cur = 4096
      signal(SIGXFSZ, SIG_IGN)
      defer: signal(SIGXFSZ, SIG_DFL)
      doAssert setrlimit(rlimitFsize, limit) == 0
      defer: doAssert setrlimit(rlimitFsize, original) == 0
      let got = jobs.collect(limited)
      doAssert got.info.state == jsFailed and got.replies == 0 and empty(limited.folder),
        "a short write left output or sent an answer " & got.info.error

  block incompleteSection:
    var incomplete = ask
    incomplete.folder = dir / "incomplete"
    let part = incomplete.folder / (incomplete.stem & ".part")
    fault(part, fkHang, {foHeaders})
    defer: release(part)
    var got: Run
    let id = jobs.submit(bruteStackSpec(incomplete), bruteStackWork(incomplete, addr got, receive))
    doAssert waitUntil(hung() > 0), "stack did not check its header"
    writeFile(part, readFile(part).substr(0, 3599))
    release(part)
    let info = jobs.done(id)
    doAssert info.state == jsFailed and "first trace" in info.error and got.replies == 0 and
      empty(incomplete.folder), "a section without a first trace was published"

  block cancelledPublication:
    for phase in ["writing the stack", "publishing the stack"]:
      var pending = ask
      pending.folder = dir / phase
      holdStep(phase)
      defer: releaseStep(phase)
      var got: Run
      let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
      doAssert waitUntil(id in inStep(phase)), "stack did not reach " & phase
      doAssert not empty(pending.folder), "no part to cancel"
      let asked = jobs.cancel(id)
      releaseStep(phase)
      doAssert asked and jobs.done(id).state == jsCancelled and got.replies == 0 and
        empty(pending.folder), "cancel during " & phase & " left output or sent an answer"

  block cancelled:
    chunks.store(0)
    releaseChunk.close()
    setJobHook(countChunks)
    defer:
      releaseChunk.open()
      setJobHook(nil)
    var inputs: seq[Input] = @[]
    for i in 0..600:
      inputs.add Input(record: 1, channel: i + 1, centre: 1000, north: 1000)
    let record = write(dir / "cancel.sgy", inputs)
    var pending = ask
    pending.files = @[record, second]
    var got: Run
    let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
    doAssert waitUntil(chunks.load > 0), "stack did not reach a sample chunk"
    let asked = jobs.cancel(id)
    releaseChunk.open()
    doAssert asked and jobs.done(id).state == jsCancelled and got.replies == 0,
      "cancelled stack sent an answer"
    doAssert chunks.load == 1, "stack kept decoding chunks after cancellation"
    moveFile(record.path, dir / "closed.sgy")

  # Windows does not shrink a mapped file.
  when not defined(windows):
    block cutWhileStacking:
      chunks.store(0)
      releaseChunk.close()
      setJobHook(countChunks)
      defer:
        releaseChunk.open()
        setJobHook(nil)
      var inputs: seq[Input] = @[]
      for i in 0..600:
        inputs.add Input(record: 1, channel: i + 1, centre: 1000, north: 1000)
      let record = write(dir / "cut-later.sgy", inputs)
      var pending = ask
      pending.folder = dir / "cut later"
      pending.files = @[record, second]
      var got: Run
      let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
      doAssert waitUntil(chunks.load > 0), "stack did not reach a sample chunk"
      let bytes = readFile(record.path)
      writeFile(record.path, bytes[0 ..< bytes.len * 3 div 5])
      releaseChunk.open()
      let info = jobs.done(id)
      doAssert info.state == jsFailed and got.replies == 0 and "cut-later.sgy" in info.error and
        cutWords(false) in info.error and not dirExists(pending.folder),
        "lost the cut during stacking " & info.error

when isMainModule:
  main()
