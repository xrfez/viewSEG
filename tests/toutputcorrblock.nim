## The correlated Output correlates a block of traces in one pooled call. What
## it writes is what the one-trace call wrote, byte for byte.
##
## Each case is written twice from the same inputs, once with the pooled
## block call and once with `correlateInBlocks` off (one trace per call), and
## the two files, and the lines of their results, must be equal. The cases:
## SEG-Y to SEG-Y, SEG-D to SEG-D and SEG-D to SEG-Y; a stored sweep and a pilot
## in each record; dead traces, a marked auxiliary trace (shifted by its mark),
## an unmarked auxiliary trace, a reversed polarity, a time shift and an own
## filter; counts that are not a multiple of the block, exactly one block, one
## trace and one trace to a record.
##
## A cancel asked between blocks removes the part file; a file cut after it was
## opened fails that file only, and the next file is written.
##
## A pilot written with the plot's sort interleaves records, so the rows of a block
## belong to several plans: the plans are kept per record (a bounded cache, lowered
## here through `planCacheBytes` to hold two plans, one, or none beyond the newest),
## the rows of one plan are correlated together wherever they sit in the block, and
## the traces are written in their order. A record without a pilot fails the file
## the same way both paths.
##
## Seen to fail: block row `i` read at row `i + 1` of the source block (every
## trace differed); a plan's rows read back from their unsorted places (the interleaved
## cases differed); a cache that returns its first plan whatever the record (the pilot
## cases differed); a dead row given the live status of its neighbour (a dead
## trace written as a correlation, not zeros).

import std/[os, options, strutils]
import parseSEG
import processSEG
import viewSEG/core/[edits, jobs, outputbatch, outputjobs, panels, processing, references]
import utils/waiting

const
  DtMs = 2.0
  Record = 600
  SweepLen = 100
  Delays = [20, 50, 90]

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc delayedSweep(sweep: openArray[float32]; samples, delay: int): seq[float32] =
  result = newSeq[float32](samples)
  for i in 0 ..< samples:
    let j = i - delay
    if j >= 0 and j < sweep.len: result[i] = sweep[j]

type Layout = object
  records, live: int ## per record: live traces, then one dead, one pilot, one other auxiliary
  dead, aux: bool
  byPosition = false ## channel is the position in the record, so a sort interleaves records
  lacking = -1       ## the record that has no auxiliary traces, so no pilot

proc perRecord(l: Layout; r: int): int =
  l.live + ord(l.dead) + 2 * ord(l.aux and r != l.lacking)

proc traceCount(l: Layout): int =
  for r in 0 ..< l.records: result += l.perRecord(r)

proc writeSet(path: string; segd: bool; sweeps: seq[seq[float32]]; l: Layout) =
  ## One record for each of `sweeps`. Traces get their own noise-free content: a
  ## delayed sweep, scaled by its index, so every row of a block differs.
  let total = l.traceCount
  var wSegy: SeismicWriter
  if segd:
    wSegy = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: DtMs * 1000.0,
      numSamples: Record, time: 1_700_000_000.0))
  else:
    wSegy = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1,
      measurementSystem: 1, text: @["C01 correlated in blocks"]))
  var n = 0
  for r in 0 ..< l.records:
    let sweep = sweeps[r mod sweeps.len]
    let before = n
    var plan: seq[tuple[kind: char; at: int]] = @[]
    for i in 0 ..< l.live: plan.add (kind: 'L', at: i)
    if l.dead: plan.insert((kind: 'D', at: 0), min(1, plan.len))
    if l.aux and r != l.lacking:
      plan.add (kind: 'P', at: 0)
      plan.add (kind: 'O', at: 0)
    for (kind, at) in plan:
      var k = initTraceKeys()
      var buf: seq[float32]
      case kind
      of 'L':
        buf = delayedSweep(sweep, Record, Delays[at mod 3] + at)
        for v in buf.mitems: v *= 1.0'f32 + 0.01'f32 * float32(n mod 17)
        (k.traceCode, k.status) = (1'i16, tsLive)
      of 'D':
        buf = delayedSweep(sweep, Record, 0)
        buf[0] = 1
        (k.traceCode, k.status) = (2'i16, tsDead)
      of 'P':
        buf = delayedSweep(sweep, Record, 0)
        (k.traceCode, k.status) = (5'i16, tsAuxiliary)
      else:
        buf = newSeq[float32](Record)
        for j in 0 ..< Record: buf[j] = float32(j + 1)
        (k.traceCode, k.status) = (6'i16, tsAuxiliary)
      k.record = float64(7 + r)
      k.channel = float64(if l.byPosition: (n - before) mod l.perRecord(r) + 1 else: n + 1)
      k.intervalUs = DtMs * 1000.0
      k.t0Ms = 0.0
      k.time = 1_700_000_000.0
      if segd:
        wSegy.writeTrace(k, buf,
          channelType = if k.status == tsAuxiliary: sctOther else: sctSeismic)
      else: wSegy.writeTrace(k, buf)
      inc n
  doAssert n == total
  doAssert wSegy.close().len == 0, "the file did not close"

proc runWrite(file: var SeismicFile; source, dest: string; opts: OutputOptions;
    edits = FileEdits()): tuple[st: JobState; wrote: OutputResult; error: string] =
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, edits, @[source], addr sink[]))
  doAssert waitUntil(state(jobs, id) in {jsDone, jsFailed, jsCancelled}),
    "the write did not finish: " & $state(jobs, id)
  let info = jobs.info(id).get
  (info.state, sink.result, info.error)

proc editsFor(total: int): FileEdits =
  ## A reversal, a time shift and an own filter, each on traces spread over blocks.
  var reversed, shifted, filtered: seq[int] = @[]
  for t in 0 ..< total:
    if t mod 5 == 2: reversed.add t
    if t mod 7 == 3: shifted.add t
    if t mod 11 == 4: filtered.add t
  doAssert result.change(teReversed, reversed, true) == reversed.len
  doAssert result.setTimeShifts(shifted, 8.0, DtMs) == shifted.len
  let own = bounded(OwnFilter(spec: Processing(band: pbBandPass, f1: 8, f2: 12,
    f3: 40, f4: 50)))
  doAssert result.setOwnFilters(filtered, own) == filtered.len

proc sameBytes(file: var SeismicFile; source, dir, name: string; opts: OutputOptions;
    edits: FileEdits) =
  ## The pooled and the one-row writes, compared.
  let old = dir / (name & "-old.out")
  let batched = dir / (name & "-new.out")
  correlateInBlocks = false
  let a = runWrite(file, source, old, opts, edits)
  correlateInBlocks = true
  let b = runWrite(file, source, batched, opts, edits)
  doAssert a.st == jsDone, name & ": " & a.error & " / " & a.wrote.reason
  doAssert b.st == jsDone, name & ": " & b.error & " / " & b.wrote.reason
  let x = readFile(old)
  let y = readFile(batched)
  doAssert x.len > 0, name & " wrote nothing"
  doAssert x.len == y.len, name & ": " & $x.len & " bytes vs " & $y.len
  for i in 0 ..< x.len:
    doAssert x[i] == y[i], name & ": byte " & $i & " differs"
  doAssert a.wrote.lines == b.wrote.lines, name & ": result lines differ"
  doAssert a.wrote.written == b.wrote.written, name & ": written differs"

proc noPart(dir, stem: string) =
  doAssert not fileExists(dir / stem), stem & " was written"
  for kind, p in walkDir(dir):
    doAssert not extractFilename(p).startsWith(stem & ".part"),
      "a partial file was left: " & extractFilename(p)

proc main*() =
  let dir = getTempDir() / ("toutputcorrblock-" & $getCurrentProcessId())
  let srcDir = dir / "src"
  let outDir = dir / "out"
  createDir(srcDir)
  createDir(outDir)
  defer: removeDir(dir)
  let sweep = linearSweep(8.0, 80.0, float64(SweepLen) * DtMs, DtMs).sweepSamples(float32)
  let other = linearSweep(20.0, 60.0, float64(SweepLen) * DtMs, DtMs).sweepSamples(float32)
  let marks = @[AuxMarkEntry(position: 1, marked: true, ms: 500.0)]
  let stored = OutputCorrelation(reference: sweep, referenceDtMs: DtMs, projectMarks: marks)
  let pilot = OutputCorrelation(referenceDtMs: DtMs, projectMarks: marks,
    pilot: some(PilotRule(aux: true, trace: 1, startMs: 0.0,
    spanMs: float64(SweepLen) * DtMs)))
  var flags = OutputOptions(applyReversals: true, applyShifts: true, applyOwnFilters: true)
  defer: correlateInBlocks = true

  type Case = tuple[name: string; segdIn: bool; format: OutputFormat; pilot: bool;
    layout: Layout; edited: bool; cache: int]
  let cases: seq[Case] = @[
    ("segy-segy-stored", false, ofSegy, false,
      Layout(records: 1, live: 126, dead: true, aux: true), true, 0),
    ("segy-segy-pilot", false, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true), true, 0),
    ("segd-segd-stored", true, ofSegd, false,
      Layout(records: 1, live: 126, dead: true, aux: true), true, 0),
    ("segd-segy-stored", true, ofSegy, false,
      Layout(records: 1, live: 61, dead: true, aux: true), true, 0),
    ("segy-pilot-interleaved", false, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), false, 0),
    ("segy-pilot-interleaved-edited", false, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), true, 0),
    ("segy-pilot-evicting", false, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), true, 25_000),
    ("segy-pilot-one-plan-kept", false, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), false, 1),
    ("segd-segy-pilot-interleaved", true, ofSegy, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), true, 0),
    ("segd-segd-pilot-interleaved", true, ofSegd, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), true, 0),
    ("segd-segd-pilot-evicting", true, ofSegd, true,
      Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true), false, 25_000),
    ("one-block", false, ofSegy, false,
      Layout(records: 1, live: 61, dead: true, aux: true), false, 0),
    ("one-trace-records", false, ofSegy, false,
      Layout(records: 70, live: 1, dead: false, aux: false), false, 0),
    ("one-trace", false, ofSegy, false,
      Layout(records: 1, live: 1, dead: false, aux: false), false, 0),
    ("pilot-one-per-record", false, ofSegy, true,
      Layout(records: 70, live: 1, dead: false, aux: true), false, 0)]
  for c in cases:
    let path = srcDir / (c.name & (if c.segdIn: ".sgd" else: ".sgy"))
    writeSet(path, c.segdIn, @[sweep, other], c.layout)
    var file = openSeismic(path, keys = true)
    var opts = if c.edited: flags else: OutputOptions()
    opts.format = c.format
    if c.layout.byPosition: opts.sortKeys = @[SortKey(field: hfChannel)]
    opts.correlation = some(if c.pilot: pilot else: stored)
    if c.cache > 0: planCacheBytes = c.cache
    sameBytes(file, path, outDir, c.name, opts,
      if c.edited: editsFor(c.layout.traceCount) else: FileEdits())
    planCacheBytes = 64 shl 20
    file.close()

  block recordWithoutPilot:
    ## A record in the middle has no auxiliary trace to take a pilot from: the file
    ## fails with the same words both ways and no partial file is left, whether the
    ## plans are kept or not.
    let path = srcDir / "nopilot.sgy"
    let layout = Layout(records: 7, live: 20, dead: true, aux: true, byPosition: true,
      lacking: 3)
    writeSet(path, false, @[sweep, other], layout)
    var file = openSeismic(path, keys = true)
    defer: file.close()
    var opts = OutputOptions(format: ofSegy, correlation: some(pilot),
      sortKeys: @[SortKey(field: hfChannel)])
    correlateInBlocks = false
    let old = runWrite(file, path, outDir / "nopilot-old.out", opts)
    correlateInBlocks = true
    let fresh = runWrite(file, path, outDir / "nopilot-new.out", opts)
    planCacheBytes = 1
    let tiny = runWrite(file, path, outDir / "nopilot-tiny.out", opts)
    planCacheBytes = 64 shl 20
    doAssert old.st == jsFailed, "a record without a pilot was written one row at a time"
    for got in [fresh, tiny]:
      doAssert got.st == jsFailed, "a record without a pilot was written"
      doAssert got.error == old.error, got.error & " vs " & old.error
      doAssert got.wrote.reason == old.wrote.reason, got.wrote.reason & " vs " & old.wrote.reason
    doAssert old.error.len > 0
    for stem in ["nopilot-old.out", "nopilot-new.out", "nopilot-tiny.out"]: noPart(outDir, stem)

  block cancelBetweenBlocks:
    ## The progress report says no after the first block: the part file goes.
    let path = srcDir / "cancel.sgy"
    writeSet(path, false, @[sweep], Layout(records: 1, live: 150, dead: false, aux: true))
    var file = openSeismic(path, keys = true)
    defer: file.close()
    let dest = outDir / "cancel.out"
    var opts = OutputOptions(format: ofSegy, correlation: some(stored))
    let at = addr file
    let sink = OutputSink()
    var calls = 0
    let report = proc (done, total: int): bool {.gcsafe.} =
      {.cast(gcsafe).}:
        inc calls
        calls < 2
    let work = proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        writeOutput(ctx, at, path, dest, opts, FileEdits(), @[path], addr sink[], report)
    let jobs = initJobs()
    let id = jobs.submit(outputSpec(path, dest), work)
    doAssert waitUntil(state(jobs, id) in {jsDone, jsFailed, jsCancelled})
    doAssert state(jobs, id) == jsCancelled, "state " & $state(jobs, id)
    doAssert calls == 2, "the report was called " & $calls & " times"
    noPart(outDir, "cancel.out")

  block cutFileFailsThatFileOnly:
    ## A file cut after it was opened fails with no file left; the next file is fine.
    when not defined(windows):
      let cutPath = srcDir / "cut.sgy"
      writeSet(cutPath, false, @[sweep], Layout(records: 1, live: 150, dead: false, aux: true))
      var cut = openSeismic(cutPath, keys = true)
      defer: cut.close()
      var cutOld = openSeismic(cutPath, keys = true)
      defer: cutOld.close()
      let mid = cut.traceEntry(30)
      writeFile(cutPath, readFile(cutPath)[0 ..< int(mid.offset) + 100])
      let opts = OutputOptions(format: ofSegy, correlation: some(stored))
      let failed = runWrite(cut, cutPath, outDir / "cut.out", opts)
      doAssert failed.st == jsFailed, "a cut file was written correlated"
      correlateInBlocks = false
      let oneRow = runWrite(cutOld, cutPath, outDir / "cut-old.out", opts)
      correlateInBlocks = true
      doAssert oneRow.st == jsFailed, "a cut file was written by the one-row path"
      doAssert oneRow.error == failed.error, oneRow.error & " vs " & failed.error
      doAssert oneRow.wrote.reason == failed.wrote.reason,
        oneRow.wrote.reason & " vs " & failed.wrote.reason
      noPart(outDir, "cut-old.out")
      doAssert failed.wrote.removed, failed.wrote.reason
      noPart(outDir, "cut.out")
      let goodPath = srcDir / "good.sgy"
      writeSet(goodPath, false, @[sweep], Layout(records: 1, live: 70, dead: false, aux: true))
      var good = openSeismic(goodPath, keys = true)
      defer: good.close()
      let fine = runWrite(good, goodPath, outDir / "good.out", opts)
      doAssert fine.st == jsDone, fine.error & " / " & fine.wrote.reason
  echo "toutputcorrblock: ok"

when isMainModule: main()
