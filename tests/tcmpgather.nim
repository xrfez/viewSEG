## A CMP gather uses the actual fold's joined positions and keeps source trace indices.
## The empty job, unfiltered bin and unsorted rows failed the membership check.
## Keeping source record numbers split the in-memory gather.
## Removing either kill source, station moves, component selection or the skip count failed.
## Removing interval checks or limits and reversing rows with several workers failed.
## Removing refusals for missing relations or an invalid bin failed, as did publishing on cancel.
## With each trace on its own start, "the spikes are not on one line".
## Keeping header offsets hid the survey distance, changed the order and made Fill and
## Replace disagree. Dropping the distance calculation also lost the offset saved for undo.
## Removing the missing-offset checks lost the count or put a missing offset first.
## With no limit on the files named, all 30 were.
## Reading whole unshifted traces kept eight long buffers. Cutting shifted reads lost a spike.
## Using the length read as the source length lost the cut count and the original span.
## Checking the first interval per file lost a matching trace. Ignoring the zero fallback for
## an unknown delay broke alignment. Without the per-row cancel check, writing continued.
## Dropping the source's flag where a trace is taken, placed or handed to the session gave
## "CMP gather count 0". Taking the rows by their file order named the wrong trace.
## Skipping the final source identity check accepted a replacement with the same size and time.
## With a row given the gather's start and its first sample's clock kept, `stampedDelays`
## said "CMP [2.0, 6.0]: 1 shot time is 2026-03-01 00:00:00.004".
## Without the gather exclusion the position filter tried to judge synthetic headers.

import std/[assertions, atomics, importutils, math, options, os, sequtils, strutils,
  tempfiles, times]
import parseSEG
import processSEG/[qc/fold, stack/binning]
import viewSEG/core/[cmpgather, components, foldactual, jobs, join, receivergather, session,
  state, stationmoves, tracerules]
from viewSEG/core/flows/files import adoptDerived, showReplacing
import utils/[gatherpositions, shotclocks, steps, waiting]

type
  Row = tuple[path: string; trace: int; offset: float64]
  Run = object
    info: JobInfo
    answer: CmpGatherResult
    posts: int

proc geometry(): SurveyGeometry =
  result = initSurveyGeometry()
  result.addSource(1, 1, 1, 100, 100)
  for i, x in [120.0, 110.0, 170.0, 110.0]:
    result.addReceiver(10, float64(i + 1), 1, x, 100)
  for shot in 1..2:
    result.addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: shot,
      recordIncrement: 1, srcLine: 1, srcPoint: 1, srcIndex: 1, fromChannel: 1, toChannel: 4,
      channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 4, rcvIndex: 1)]))

proc writeShot(path: string; interval: float64; base: int): CmpGatherFile =
  var writer = openSeismicWriter(path, SegyOutputOptions())
  for i in 0..5:
    var k = initTraceKeys()
    k.record = if i == 5: 3.0 elif base == 10: 1.0 else: 2.0
    k.ensemble = float64(base)
    k.channel = float64(if i == 4: 4 else: i + 1)
    k.status = if i == 4: tsDead else: tsLive
    k.traceCode = if i == 3: 13 else: 12
    k.intervalUs = interval
    writer.writeTrace(k, @[float32(base + i), 0'f32, -1, 2])
  doAssert writer.close().len == 0
  result = CmpGatherFile(path: path, size: getFileSize(path))

proc receive(target: pointer; job: JobId; answer: sink CmpGatherResult) {.nimcall, gcsafe.} =
  let run = cast[ptr Run](target)
  inc run.posts
  run.answer = answer

proc done(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.active.len == 0), "CMP job did not finish"
  result = jobs.info(id).get

proc collect(jobs: Jobs; ask: CmpGatherAsk): Run =
  let id = jobs.submit(cmpGatherSpec(ask), cmpGatherWork(ask, addr result, receive))
  result.info = jobs.done(id)

proc rows(s: Session): seq[Row] =
  if s != nil:
    for i in 0..<s.file.len:
      result.add (s.gatherSource(i).extractFilename, s.gatherSourceTrace(i),
        s.file.traceKeys(i).offset)

proc samples(s: Session): seq[float32] =
  var log: DiagLog
  result = s.file.readTraces(0..<s.file.len, 0..0, log).toFlatSeq

proc actualCount(jobs: Jobs; ask: CmpGatherAsk): int =
  var counts = initFoldMap(ask.grid)
  var inputs = ActualInputs()
  for f in ask.files:
    inputs.files.add ActualFile(path: f.path, size: f.size)
  let input = addr inputs
  let output = addr counts
  let work: JobWork = proc (ctx: JobContext) {.gcsafe.} =
    var totals: seq[int32] = @[]
    var parts: seq[ActualPart] = @[]
    discard countActual(ctx, input, [], ask.survey, ask.grid, FoldSplit(), output[], totals, parts)
  let id = jobs.submit(JobSpec(title: "Actual fold"), work)
  let info = jobs.done(id)
  doAssert info.state == jsDone, info.error
  result = int(counts.fold.toFlatSeq[ask.inline * ask.grid.crosslines + ask.crossline])

proc writeOne(path: string; channel: int; samples: seq[float32]; startMs = 0.0; interval = 2000.0;
    offset = NaN; system = 0'i16): CmpGatherFile =
  ## One live trace of record 1. Channels 1 and 2 are 20 and 10 from the source, in one bin.
  var writer = openSeismicWriter(path, SegyOutputOptions(measurementSystem: system))
  var k = initTraceKeys()
  k.record = 1
  k.channel = float64(channel)
  k.status = tsLive
  k.t0Ms = startMs
  k.intervalUs = interval
  if not offset.isNaN: k.offset = offset
  writer.writeTrace(k, samples)
  doAssert writer.close().len == 0
  result = CmpGatherFile(path: path, size: getFileSize(path))

proc line(s: Session; trace: int): seq[float32] =
  ## Every sample of one trace of the gather.
  var log: DiagLog
  result = s.file.readTraces([trace], 0..<int(s.file.index.entries[trace].numSamples),
    log).toFlatSeq

proc startTimes(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  ## A spike at 6 ms of source time stands on one sample whatever its file's start.
  let zero = writeOne(dir / "zero.sgy", 2, @[0'f32, 0, 0, 9])
  let late = writeOne(dir / "late.sgy", 2, @[0'f32, 9, 0, 0], startMs = 4)
  var ask = base
  ask.files = @[zero, late]
  let got = jobs.collect(ask).answer
  doAssert got.session.line(0) == @[0'f32, 0, 0, 9] and
    got.session.line(1) == @[0'f32, 0, 0, 9], "the spikes are not on one line"
  for i in 0..1:
    doAssert got.session.file.traceKeys(i).t0Ms == 0, "a start is not the gather's"
  doAssert got.session.sourceSpan(0) == 0.0..6.0 and got.session.sourceSpan(1) == 4.0..10.0,
    "the source's own times are lost"
  doAssert "1 trace starts at another time and was shifted to the gather's; 1 of them lost " &
    "samples at an end." in got.said, got.said
  # the first trace kept sets the start, also when it is the later one
  ask.files = @[late, zero]
  let other = jobs.collect(ask).answer
  doAssert other.session.line(0) == @[0'f32, 9, 0, 0] and
    other.session.line(1) == @[0'f32, 9, 0, 0] and
    other.session.file.traceKeys(1).t0Ms == 4, "an earlier start was not cut"

  # a part of a sample away, or wholly outside: left out and named, nothing is resampled
  ask.files = @[zero, writeOne(dir / "part.sgy", 2, @[0'f32, 9, 0, 0], startMs = 1),
    writeOne(dir / "far.sgy", 2, @[0'f32, 9, 0, 0], startMs = 8),
    writeOne(dir / "early.sgy", 2, @[0'f32, 9, 0, 0], startMs = -8), late]
  let some = jobs.collect(ask).answer
  doAssert some.session.rows.mapIt(it.path) == @["zero.sgy", "late.sgy"], "a misfit was taken"
  doAssert "part.sgy (1 trace, it starts 1 ms from the gather's start, not a whole number of " &
    "samples)" in some.said, some.said
  for name in ["far", "early"]:
    doAssert name & ".sgy (1 trace, it starts outside the gather's time window)" in some.said,
      some.said
  # a trace left out is not held to the limits: one too long for them does not end the gather
  ask.files = @[zero, writeOne(dir / "long-part.sgy", 2, newSeq[float32](9), startMs = 1), late]
  ask.maxBytes = 32
  doAssert jobs.collect(ask).answer.session.rows.len == 2, "a misfit ended the gather"
  ask.maxBytes = 0

  # one length: the first trace's
  ask.files = @[zero, writeOne(dir / "short.sgy", 2, @[1'f32, 2]),
    writeOne(dir / "long.sgy", 2, @[1'f32, 2, 3, 4, 5, 6])]
  let lengths = jobs.collect(ask).answer
  doAssert lengths.session.line(1) == @[1'f32, 2, 0, 0] and
    lengths.session.line(2) == @[1'f32, 2, 3, 4], "the lengths are not the gather's"
  doAssert "The gather has 4 samples per trace, as the first file has: 1 shorter trace padded " &
    "with zeros, 1 longer trace cut." in lengths.said, lengths.said
  # The byte limit covers the padded gather and each source trace before cutting.
  ask.maxBytes = 28
  let padded = jobs.collect(ask).answer
  doAssert padded.session.rows.len == 1 and "short.sgy (1 trace beyond the limits)" in
    padded.said, "a padded trace passed the byte limit: " & padded.said
  ask.files = @[ask.files[1], ask.files[2], ask.files[1]]
  ask.maxBytes = 20
  let whole = jobs.collect(ask).answer
  doAssert whole.session.rows.len == 1 and "long.sgy (1 trace beyond the limits)" in whole.said and
    "short.sgy (1 trace beyond the limits)" in whole.said,
    "a longer trace passed the byte limit: " & whole.said

var shortReads, longReads, extraWrites: Atomic[int]

proc countSteps(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  case phase
  of "read 4 gather samples": shortReads.atomicInc
  of "read 65536 gather samples": longReads.atomicInc
  of "wrote a gather trace": extraWrites.atomicInc
  else: discard

proc mixedFile(path: string; intervals: openArray[int]; count: int): CmpGatherFile =
  var writer = openSeismicWriter(path, SegyOutputOptions())
  var k = initTraceKeys()
  k.record = 1
  k.channel = 2
  k.status = tsLive
  var data = newSeq[float32](count)
  for i, interval in intervals:
    k.intervalUs = float64(interval)
    data[3] = float32(i + 1)
    writer.writeTrace(k, data)
  doAssert writer.close().len == 0
  result = CmpGatherFile(path: path, size: getFileSize(path))

proc sourceLengths(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  var ask = base
  let first = writeOne(dir / "axis.sgy", 2, @[0'f32, 0, 0, 9])
  let long = mixedFile(dir / "long-records.sgy", newSeqWith(8, 2000), 65_536)
  ask.files = @[first, long]
  shortReads.store(0)
  longReads.store(0)
  setJobHook(countSteps)
  defer: setJobHook(nil)
  let got = jobs.collect(ask).answer
  doAssert got.session.rows.len == 9 and "8 longer traces cut" in got.said,
    "wrong number of cut traces in " & got.said
  for i in 1..8:
    doAssert got.session.line(i) == @[0'f32, 0, 0, float32(i)] and
      got.session.sourceSpan(i) == 0.0..131070.0, "cut lost samples or source span"
  doAssert shortReads.load == 9 and longReads.load == 0,
    "expected four samples per read, full reads " & $longReads.load

  # An early trace can contribute samples from beyond the first four.
  ask.files = @[first, writeOne(dir / "early-long.sgy", 2, @[0'f32, 0, 0, 0, 0, 9], startMs = -4)]
  let shifted = jobs.collect(ask).answer.session
  doAssert shifted.line(1) == shifted.line(0), "a shifted read lost its last sample"

proc mixedIntervals(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  var ask = base
  ask.files = @[writeOne(dir / "anchor.sgy", 2, @[0'f32, 0, 0, 9]),
    mixedFile(dir / "mixed.sgy", [1000, 2000], 4)]
  let got = jobs.collect(ask).answer
  doAssert got.session.rows.mapIt(it.trace) == @[0, 1] and
    got.session.line(1) == @[0'f32, 0, 0, 2], "the matching second trace was lost"
  doAssert "mixed.sgy (1 trace" in got.said and "nothing is resampled" in got.said and
    "within the file" notin got.said, got.said

proc writeUnknown(path: string; channel: int; samples: seq[float32]): CmpGatherFile =
  ## As `writeOne`, with a layout that gives byte 109 to another field: no delay is known.
  let raw = writeOne(path & ".raw", channel, samples, startMs = 2)
  var data = readSegy(raw.path)
  var ext = initExtendedTextHeader()
  ext.addText("SEG", "Layout",
    "<segy-layout><entry name=\"other\" byte=\"109\" type=\"int2\"/></segy-layout>", "text/xml")
  ext.addEndText()
  data.file.extended = ext
  data.file.binary.numExtTextHeaders = int16(ext.recordCount)
  let sink = openDiskSink(path)
  var writer = openSegyWriter(sink, data.file, initSegyWriteOptions(data.file))
  writer.writeTrace(data.traces[0])
  writer.close()
  sink.close()
  var file = openSeismic(path, keys = true)
  doAssert file.traceKeys(0).t0Ms.isNaN, "the layout still has a delay"
  file.close()
  result = CmpGatherFile(path: path, size: getFileSize(path))

proc unknownStart(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  var ask = base
  ask.files = @[writeUnknown(dir / "unknown.sgy", 2, @[0'f32, 0, 0, 9]),
    writeOne(dir / "known.sgy", 2, @[0'f32, 9, 0, 0], startMs = 4)]
  let s = jobs.collect(ask).answer.session
  doAssert s.file.traceKeys(0).t0Ms == 0 and s.line(0) == s.line(1),
    "unknown delay was not placed at zero"

proc namesUnknownStarts(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  ## The unknown trace is read first and stands last, being the farther one.
  let known = writeOne(dir / "near-known.sgy", 2, @[0'f32, 0, 0, 9])
  var ask = base
  ask.files = @[writeUnknown(dir / "far-unknown.sgy", 1, @[0'f32, 0, 0, 9]), known]
  let s = jobs.collect(ask).answer.session
  doAssert s.rows == @[("near-known.sgy", 0, 10.0), ("far-unknown.sgy", 0, 20.0)],
    "the two traces did not change places"
  doAssert s.unknownStartCount == 1, "CMP gather count " & $s.unknownStartCount
  doAssert s.startUnknown(1) and not s.startUnknown(0), "CMP gather names the wrong trace"
  ask.files = @[known]
  let measured = jobs.collect(ask).answer.session
  doAssert measured.rows.len == 1 and measured.unknownStartCount == 0,
    "a known start of 0 is called unknown"

proc joinedOffsets(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  let spike = @[0'f32, 0, 0, 9]
  let stale = writeOne(dir / "stale.sgy", 1, spike, offset = 500, system = 1)
  let signed = writeOne(dir / "signed.sgy", 1, spike, offset = -20, system = 1)
  let near = writeOne(dir / "near.sgy", 2, spike, offset = 10, system = 1)
  let feet = writeOne(dir / "feet.sgy", 1, spike, offset = 33, system = 2)
  var ask = base
  ask.projectUnit = suMetres
  ask.grid = lineBinning(110, 100, 90, 20, 2)
  ask.files = @[stale, signed, near, feet]
  let fill = jobs.collect(ask).answer
  doAssert fill.session.file.inMemory and fill.session.derived,
    "a CMP gather needs a derived session without a disk file for Recorded positions"
  let rows = fill.session.rows
  doAssert rows.filterIt(it.path == "stale.sgy")[0].offset == 20,
    "header 500 hid the survey distance of 20"
  doAssert rows.filterIt(it.path in ["near.sgy", "signed.sgy"]).mapIt(it.offset) == @[10.0, 20],
    "signed offsets changed the order"
  doAssert rows.filterIt(it.path == "feet.sgy")[0].offset == 20 and
    "converted" notin fill.said and "feet" notin fill.said, "a file label changed the distance"
  doAssert rows.mapIt(it.path) == @["near.sgy", "stale.sgy", "signed.sgy", "feet.sgy"] and
    rows.mapIt(it.offset) == @[10.0, 20, 20, 20], "one station pair has different offsets"
  doAssert "without an offset" notin fill.said, "reported missing offsets for placed traces"
  doAssert fill.session.crs.measurement == 1 and fill.session.gatherUnitOff.len == 0
  ask.options.coordinates = hcReplace
  let replaced = jobs.collect(ask).answer
  doAssert replaced.session.rows == rows and replaced.said == fill.said and
    replaced.session.samples == fill.session.samples, "Fill and Replace disagree"

  block positionCheck:
    var st = initAppState()
    defer: st.shutdown()
    st.adoptDerived(replaced.session)
    st.checkGatherPositions()

  ask.options = base.options
  ask.projectUnit = suNotGiven
  ask.files = @[feet]
  let unnamed = jobs.collect(ask).answer
  doAssert unnamed.session.crs.measurement == 0 and "no length unit" in unnamed.said,
    "the file supplied a missing project unit"
  ask.projectUnit = suFeet
  ask.files = @[stale]
  let project = jobs.collect(ask).answer.session
  doAssert project.crs.measurement == 2 and project.rows[0].offset == 20,
    "the project unit was lost"
  ask.projectUnit = suMetres
  ask.files = @[feet]
  ask.moves.add StationMove(station: stationKey(10, 1, 1), x: 112, y: 109)
  let moved = jobs.collect(ask).answer.session
  doAssert moved.rows[0].offset == 15 and moved.gatherOffsetScale == @[1.0] and
    moved.gatherMoved.len == 1 and moved.gatherMoved[0].offset == 20,
    "station move or undo used the header unit"

  # A midpoint can put a trace in the bin even when a position is missing.
  let path = dir / "midpoint.sgy"
  var writer = openSeismicWriter(path, SegyOutputOptions(measurementSystem: 1))
  var k = initTraceKeys()
  k.record = 3
  k.channel = 1
  k.status = tsLive
  k.intervalUs = 2000
  k.offset = 1
  (k.cmpX, k.cmpY) = (110.0, 100.0)
  writer.writeTrace(k, spike)
  doAssert writer.close().len == 0
  ask = base
  ask.projectUnit = suMetres
  ask.files = @[CmpGatherFile(path: path, size: getFileSize(path)), near]
  let missing = jobs.collect(ask).answer
  doAssert missing.session.rows.mapIt(it.path) == @["near.sgy", "midpoint.sgy"] and
    missing.session.rows[^1].offset.isNaN, "trace without both positions did not stand last"
  doAssert "1 trace without an offset" in missing.said, "missing offset was not counted"
  swap(ask.files[0], ask.files[1])
  doAssert jobs.collect(ask).answer.session.rows[^1].offset.isNaN,
    "a missing offset moved ahead of a distance"

proc namedFiles(jobs: Jobs; base: CmpGatherAsk; dir: string) =
  ## Thirty files at another interval: five are named, the rest counted.
  let spike = @[0'f32, 0, 0, 9]
  var ask = base
  ask.files = @[writeOne(dir / "first.sgy", 2, spike)]
  for i in 0..<30:
    ask.files.add writeOne(dir / "rate" & $i & ".sgy", 2, spike, interval = 1000)
  let said = jobs.collect(ask).answer.said
  doAssert said.count(".sgy") == 5 and "rate4.sgy" in said and "and 25 more files." in said, said

proc main*() =
  let dir = createTempDir("viewseg-cmp-", "")
  defer: removeDir(dir)
  var survey = geometry()
  let grid = gridBinning(110, 100, 90, 20, 20, 2, 2)
  let a = writeShot(dir / "a.sgy", 2000, 10)
  let b = writeShot(dir / "b.sgy", 2000, 20)
  let c = writeShot(dir / "other-rate.sgy", 1000, 30)
  let jobs = initJobs()
  defer: jobs.stop()
  jobs.setItemThreads(1)
  let ask = CmpGatherAsk(files: @[a, b], survey: addr survey, grid: grid)
  let expected = @[("a.sgy", 1, 10.0), ("a.sgy", 3, 10.0), ("b.sgy", 1, 10.0),
    ("b.sgy", 3, 10.0), ("a.sgy", 0, 20.0), ("b.sgy", 0, 20.0)]

  block stampedDelays:
    for delays in [[2.0, 6.0], [6.0, 2.0]]:
      var stamped = ask
      stamped.files = @[]
      for i, delay in delays:
        let path = dir / ("stamp-" & $int(delays[0]) & "-" & $i & ".sgd")
        var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 16))
        var k = initTraceKeys()
        (k.record, k.channel, k.status) = (float64(i + 1), 2.0, tsLive)
        (k.t0Ms, k.intervalUs) = (delay, 2000.0)
        w.writeStamped(k, MidnightUs, newSeq[float32](16))
        doAssert w.close().len == 0
        stamped.files.add CmpGatherFile(path: path, size: getFileSize(path))
      let run = jobs.collect(stamped)
      doAssert run.info.state == jsDone, run.info.error
      let s = run.answer.session
      doAssert not s.isNil, run.answer.said
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(dir / "config")
      # Publish the completed job's session to the real panel and table readers.
      privateAccess(AppState)
      s.register(SessionId(1), 0)
      st.sessions.add s
      st.showReplacing(st.findPanel(MainPanel), s.id, 0)
      st.checkGatherClocks(delays[0], "CMP " & $delays)

  block membership:
    let got = jobs.collect(ask)
    doAssert got.info.state == jsDone and got.posts == 1, got.info.error
    doAssert got.answer.session.rows == expected, "CMP bin membership or offset order"
    doAssert got.answer.session.gathers.len == 1, "the CMP session must open as one gather"
    doAssert got.answer.session.file.len == jobs.actualCount(ask), "CMP count differs from fold"
    doAssert got.answer.session.samples == @[11'f32, 13, 21, 23, 10, 20], "wrong source samples"
    doAssert got.answer.looks.mapIt(it.path) == @[a.path, b.path], "wrong source lookups"
    doAssert "a.sgy (1 trace without a position)" in got.answer.said, got.answer.said

  block ownKill:
    var killed = ask
    killed.files[0].kills = @[0]
    let got = jobs.collect(killed).answer
    doAssert got.session.rows == expected and got.killed == @[4], "own kill must mark its row"

  block ruleKill:
    var ruled = ask
    doAssert ruled.rules.put(TraceRule(station: stationKey(10, 2, 1), component: 12,
      kind: rkKilled, always: true, on: true))
    let got = jobs.collect(ruled).answer
    doAssert got.session.rows == expected and got.killed == @[0, 2], "rule kills must mark rows"

  block stationMove:
    var moved = ask
    moved.moves.add StationMove(station: stationKey(10, 1, 1), x: 160, y: 100)
    let before = jobs.collect(moved).answer.session.rows
    moved.crossline = 1
    let after = jobs.collect(moved).answer.session.rows
    doAssert before == expected[0..3] and after == @[("a.sgy", 0, 60.0), ("b.sgy", 0, 60.0),
      ("a.sgy", 2, 70.0), ("b.sgy", 2, 70.0)], "station move must change the bin"

  block component:
    var selected = ask
    selected.component = some(TraceSensor(kind: ckVertical))
    let got = jobs.collect(selected).answer.session.rows
    doAssert got == @[expected[0], expected[2], expected[4], expected[5]], "wrong component"

  block intervalAndThreads:
    var mixed = ask
    mixed.files = @[a, c, b]
    jobs.setItemThreads(1)
    let single = jobs.collect(mixed).answer
    doAssert single.session.rows == expected and "other-rate.sgy" in single.said and
      "1.0 ms" in single.said and "nothing is resampled" in single.said, "sample interval mismatch"
    jobs.setItemThreads(4)
    let parallel = jobs.collect(mixed).answer
    doAssert parallel.session.rows == single.session.rows and
      parallel.session.samples == single.session.samples and parallel.said == single.said,
      "CMP result differs with several item threads"

  block limits:
    var limited = ask
    limited.maxTraces = 2
    let byCount = jobs.collect(limited).answer
    doAssert byCount.session.rows == @[expected[0], expected[4]] and
      "a.sgy (1 trace without a position; 1 trace beyond the limits)" in byCount.said and
      "b.sgy (1 trace without a position; 3 traces beyond the limits)" in byCount.said,
      "trace limit"
    limited.maxTraces = 0
    limited.maxBytes = 16
    let byBytes = jobs.collect(limited).answer
    doAssert byBytes.session.rows == @[expected[4]] and
      "a.sgy (1 trace without a position; 2 traces beyond the limits)" in byBytes.said and
      "b.sgy (1 trace without a position; 3 traces beyond the limits)" in byBytes.said,
      "sample byte limit"

  startTimes(jobs, ask, dir)
  unknownStart(jobs, ask, dir)
  namesUnknownStarts(jobs, ask, dir)
  sourceLengths(jobs, ask, dir)
  mixedIntervals(jobs, ask, dir)
  joinedOffsets(jobs, ask, dir)
  namedFiles(jobs, ask, dir)

  block noRelations:
    var empty = initSurveyGeometry()
    var missing = ask
    missing.survey = addr empty
    let got = jobs.collect(missing)
    doAssert got.info.refused and "Import the survey (relations)" in got.info.error and
      got.posts == 0, "missing relations must refuse the job"

  block outsideGrid:
    var outside = ask
    outside.crossline = grid.crosslines
    let got = jobs.collect(outside)
    doAssert got.info.refused and "inside the survey grid" in got.info.error and
      got.posts == 0, "a bin outside the grid must refuse the job"

  installSteps()
  defer: setJobHook(nil)
  block changedSource:
    const phase = "reading samples from a.sgy"
    let stamp = fromUnix(1_700_000_000)
    setLastModificationTime(a.path, stamp)
    holdStep(phase)
    defer: releaseStep(phase)
    var got: Run
    let id = jobs.submit(cmpGatherSpec(ask), cmpGatherWork(ask, addr got, receive))
    doAssert waitUntil(id in inStep(phase)), "CMP job did not reach the sample read"
    let replaced = writeShot(a.path, 2000, 100)
    doAssert replaced.size == a.size
    setLastModificationTime(a.path, stamp)
    doAssert getLastModificationTime(a.path) == stamp
    releaseStep(phase)
    doAssert jobs.done(id).state == jsDone and got.answer.looks.mapIt(it.path) == @[b.path] and
      "a.sgy (1 trace without a position; it changed after its positions were read)" in
      got.answer.said,
      "a source replaced after the key scan must be left out"

  block unreadStart:
    # a file whose samples cannot be read sets no axis: the next one does
    const phase = "reading samples from late-first.sgy"
    let first = writeOne(dir / "late-first.sgy", 2, @[0'f32, 9, 0, 0], startMs = 4)
    var asked = ask
    asked.files = @[first, writeOne(dir / "zero.sgy", 2, @[0'f32, 0, 0, 9])]
    holdStep(phase)
    defer: releaseStep(phase)
    var got: Run
    let id = jobs.submit(cmpGatherSpec(asked), cmpGatherWork(asked, addr got, receive))
    doAssert waitUntil(id in inStep(phase)), "CMP job did not reach the sample read"
    discard writeOne(first.path, 2, @[0'f32, 9, 0, 0, 0, 0], startMs = 4)
    releaseStep(phase)
    doAssert jobs.done(id).state == jsDone and got.answer.session.rows.len == 1 and
      got.answer.session.line(0) == @[0'f32, 0, 0, 9] and
      got.answer.session.file.traceKeys(0).t0Ms == 0 and "shifted" notin got.answer.said,
      "a file that was left out set the time axis: " & got.answer.said

  block cancel:
    const phase = "publishing the CMP gather"
    holdStep(phase)
    defer: releaseStep(phase)
    var got: Run
    let id = jobs.submit(cmpGatherSpec(ask), cmpGatherWork(ask, addr got, receive))
    doAssert waitUntil(id in inStep(phase)), "CMP job did not reach publication"
    let cancelled = jobs.cancel(id)
    releaseStep(phase)
    doAssert cancelled and jobs.done(id).state == jsCancelled and got.posts == 0,
      "a cancelled CMP job posted a result"

  block cancelWriting:
    const phase = "wrote a gather trace"
    holdStep(phase)
    defer: releaseStep(phase)
    var got: Run
    let id = jobs.submit(cmpGatherSpec(ask), cmpGatherWork(ask, addr got, receive))
    doAssert waitUntil(id in inStep(phase)), "CMP job did not write the first trace"
    let cancelled = jobs.cancel(id)
    extraWrites.store(0)
    setJobHook(countSteps)
    releaseStep(phase)
    doAssert cancelled and jobs.done(id).state == jsCancelled and got.posts == 0
    doAssert extraWrites.load == 0, "writer continued after cancellation"

when isMainModule:
  main()
