## A stack uses the chosen velocity and the survey's CMP bins.
## With an empty job, the typed velocity produced no section.
## A fixed velocity flattened the wrong event. Removing kills, reversal or shift changed
## the section. Ignoring timing let incompatible traces reach the stack, and removing
## the budget check let it run. Ignoring the chunk callback kept decoding after cancel.
## Bypassing the publication check sent a cancelled answer.
## A shift passed on without its sign turned moved the event the other way. Without the
## cut, empty and off-line findings a listed file was missing from the summary. Without the
## check after the read, a file cut meanwhile was not named. Counting filters before the
## stack counted a trace that never entered it.

import std/[assertions, atomics, math, options, os, sequtils, strutils, tempfiles]
import parseSEG
import parseSEG/model/traceindex
import processSEG/[stack/binning, velocity/model]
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
    stretchMute: Inf)
  let jobs = initJobs()
  defer: jobs.stop()
  jobs.setItemThreads(2)
  block typedVelocity:
    let got = jobs.collect(ask)
    doAssert got.info.state == jsDone and got.replies == 1 and got.answer.session != nil,
      "typed velocity produced no section: " & got.info.error
    for i in 0..1:
      doAssert got.answer.session.samples(i)[300] > 0.9,
        "the typed velocity did not flatten the event"
    var slower = ask
    slower.velocity = @[VelocityKnot(tMs: 600, vrms: 1400)]
    let other = jobs.collect(slower)
    doAssert other.answer.session.samples(0)[300] < 0.65,
      "a different velocity also flattened the event"

  block lineAndFold:
    let got = jobs.collect(ask).answer
    let s = got.session
    doAssert s.file.inMemory and s.file.len == 2 and got.filesStacked == 2 and
      got.tracesStacked == 4 and got.binsWithFold == 2, "wrong inline membership"
    doAssert "inline 11" in s.name and "2000" in s.name, "the section lost its line or velocity"
    for i in 0..1:
      let k = s.file.traceKeys(i)
      doAssert k.inline == 11 and k.crossline == float64(21 + 3 * i) and
        k.cmpX == float64(1000 + 200 * i) and k.cmpY == 1000, "wrong survey bin headers"
      doAssert s.fold(i) == jobs.cmpCount(ask, 0, i), "inline fold differs from the live CMP count"
    var cross = ask
    cross.line = StackLine(kind: Crossline)
    let c = jobs.collect(cross).answer.session
    doAssert c.file.len == 2 and c.file.traceKeys(1).inline == 13 and
      c.file.traceKeys(1).cmpY == 800, "wrong crossline membership or direction"
    for i in 0..1:
      doAssert c.fold(i) == jobs.cmpCount(ask, i, 0),
        "crossline fold differs from the live CMP count"
    var twoD = ask
    twoD.line = StackLine(kind: Line2D)
    twoD.grid = lineBinning(1000, 1000, 90, 200, 3, firstCdp = 4, maxOffLine = 25, cdpStep = 2)
    let d = jobs.collect(twoD).answer.session
    doAssert d.file.len == 2 and d.file.traceKeys(1).ensemble == 6 and
      d.fold(1) == jobs.cmpCount(twoD, 0, 1), "wrong membership or numbering for the 2D line"

  block corrections:
    var edited = ask
    edited.files[0].kills = @[1]
    discard edited.files[1].edits.change(teKilled, [1], true)
    discard edited.files[1].edits.change(teReversed, [0], true)
    let got = jobs.collect(edited).answer
    doAssert got.session.file.len == 1 and got.tracesStacked == 2 and "2 traces killed" in got.said,
      "file kills did not remove the traces"
    doAssert abs(got.session.samples(0)[300]) < 0.1, "reversal was lost"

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
      let stacked = jobs.collect(shifted).answer.session.samples(0)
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
    doAssert got.tracesStacked == 1 and got.session.samples(0)[300] > 0.9,
      "the survey join or component selection changed the stack"
    let station = stationKey(10, 1, 1)
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkReversed, always: true, on: true))
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkFilter, always: true, on: true, filter: OwnFilter(spec: Processing(band: pbLowCut))))
    let filtered = jobs.collect(joined).answer
    doAssert filtered.session.samples(0)[300] < -0.9 and "stacked unfiltered" in filtered.said,
      "the reversal rule or the skipped filter was lost"
    doAssert joined.rules.put(TraceRule(station: station, component: 12,
      kind: rkKilled, always: true, on: true))
    let killed = jobs.collect(joined).answer
    doAssert killed.session == nil and "1 trace killed" in killed.said,
      "a kill rule left the trace in the stack"
    var moved = ask
    moved.files = @[input]
    moved.component = joined.component
    moved.moves.add StationMove(station: station, x: 1400, y: 1000)
    let relocated = jobs.collect(moved).answer
    doAssert relocated.session.file.traceKeys(0).crossline == 24,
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
    doAssert got.tracesStacked == 1 and got.session.file.traceKeys(0).t0Ms == 0 and
      "unknown start used as 0 ms" in got.said, "the unknown start was not used as zero"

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
    doAssert got.answer.session.file.traceKeys(0).t0Ms == -4,
      "an aligned earlier start did not extend the section"
    for words in ["one-ms.sgy", "another sample interval", "different-start.sgy",
        "start that would need resampling", "unplaced.sgy", "without a position",
        "missing.sgy", "unreadable"]:
      doAssert words in got.answer.said, got.answer.said
    for i in 0..3:
      mixed.files.add write(dir / ("extra-" & $i & ".sgy"), @[source])
      mixed.files[^1].kills = @[0]
    let named = jobs.collect(mixed).answer.said
    doAssert "extra-0.sgy" in named and "extra-1.sgy" notin named and "3 more files" in named,
      "more than five files were named: " & named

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
    let whole = readFile(write(dir / "whole.sgy", @[row, row]).path)
    let one = readFile(write(dir / "one.sgy", @[row]).path)
    let traceBytes = whole.len - one.len
    proc cutTo(name: string; bytes: string; size: int): BruteStackFile =
      writeFile(dir / name, bytes[0..<size])
      result = BruteStackFile(path: dir / name)
    proc alone(f: BruteStackFile; component = none(TraceSensor)): BruteStackResult =
      var pair = ask
      pair.files = @[second, f]
      pair.component = component
      pair.cacheDir = dir / "indexes"
      discard jobs.collect(pair)
      result = jobs.collect(pair).answer # with the saved index, as a second stack reads it
    let short = alone(cutTo("cut-second.sgy", whole, whole.len - traceBytes div 2))
    doAssert short.tracesStacked == 3 and short.filesStacked == 2 and
      "1 file cut short" in short.said and "cut-second.sgy (the file was cut short" in short.said,
      "a file that lost its last trace was not named: " & short.said
    for (name, size) in [("cut-samples.sgy", one.len - traceBytes div 2),
        ("cut-header.sgy", one.len - traceBytes + 100)]:
      let got = alone(cutTo(name, one, size))
      doAssert got.tracesStacked == 2 and name & " (the file was cut short" in got.said,
        "a file cut inside its only trace was not named: " & got.said
    # Revision 2 with one trailer record declared and none there: every trace is whole.
    var noTrailer = whole
    noTrailer[3500] = '\2'
    noTrailer[3531] = '\1'
    let untailed = alone(cutTo("no-trailer.sgy", noTrailer, noTrailer.len))
    doAssert untailed.tracesStacked == 4 and "no-trailer.sgy" notin untailed.said,
      "a file without its trailer was said to be cut: " & untailed.said
    let bare = alone(cutTo("bare.sgy", one, one.len - traceBytes))
    doAssert "bare.sgy (without traces)" in bare.said, "an empty file was not named: " & bare.said
    let elsewhere = alone(write(dir / "elsewhere.sgy", @[
      Input(record: 3, channel: 1, centre: 1000, north: 800)]))
    doAssert "1 file has no trace on the line." in elsewhere.said and
      "elsewhere.sgy" notin elsewhere.said,
      "a file off the line was not counted, or was named: " & elsewhere.said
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
    doAssert "Findings" notin jobs.collect(ask).answer.said, "whole files got findings"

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
    invalid.line.index = 2
    doAssert "inside the survey grid" in jobs.collect(invalid).info.error
    invalid.line = StackLine(kind: Line2D)
    doAssert "of a 2D survey grid" in jobs.collect(invalid).info.error
    invalid = ask
    invalid.grid = lineBinning(1000, 1000, 90, 200, 3)
    doAssert "of a 3D survey grid" in jobs.collect(invalid).info.error
    invalid = ask
    invalid.projectUnit = suDegrees
    doAssert "units of distance" in jobs.collect(invalid).info.error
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
    let one = jobs.collect(single).answer.session
    jobs.setItemThreads(8)
    let eight = jobs.collect(many).answer.session
    doAssert one.bytes == eight.bytes, "one worker and eight workers wrote different bytes"

  installSteps()
  block changedSource:
    for phase in ["placing traces on the stack line", "opening stack samples from replaced.sgy"]:
      let rows = @[Input(record: 1, channel: 1, centre: 1000, north: 1000)]
      let original = write(dir / "replaced.sgy", rows)
      var pending = ask
      pending.files = @[original, second]
      holdStep(phase)
      defer: releaseStep(phase)
      var got: Run
      let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
      doAssert waitUntil(id in inStep(phase)), "stack did not reach " & phase
      discard write(original.path, rows & rows)
      releaseStep(phase)
      doAssert jobs.done(id).state == jsDone and got.answer.tracesStacked == 2 and
        "replaced.sgy" in got.answer.said and "recording changed" in got.answer.said,
        "a changed recording was read after " & phase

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

  block cancelledPublication:
    const phase = "publishing the stack"
    holdStep(phase)
    defer: releaseStep(phase)
    var got: Run
    let id = jobs.submit(bruteStackSpec(ask), bruteStackWork(ask, addr got, receive))
    doAssert waitUntil(id in inStep(phase)), "stack did not reach publication"
    let asked = jobs.cancel(id)
    releaseStep(phase)
    doAssert asked and jobs.done(id).state == jsCancelled and got.replies == 0,
      "a publication cancelled before commit sent an answer"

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
      pending.files = @[record, second]
      var got: Run
      let id = jobs.submit(bruteStackSpec(pending), bruteStackWork(pending, addr got, receive))
      doAssert waitUntil(chunks.load > 0), "stack did not reach a sample chunk"
      let bytes = readFile(record.path)
      writeFile(record.path, bytes[0 ..< bytes.len * 3 div 5])
      releaseChunk.open()
      doAssert jobs.done(id).state == jsDone and
        "cut-later.sgy" in got.answer.said and cutWords(false) in got.answer.said,
        "a file cut while it was stacked was not named: " & got.answer.said

when isMainModule:
  main()
