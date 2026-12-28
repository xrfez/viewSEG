## A background job writes one open seismic file as SEG-Y or SEG-D, with the
## edits asked for, and never the source. No option: samples and key headers
## match. Each option changes only what it names. A path that exists, or that
## sits in an open file's folder, is refused. A cancel and a write that the
## drive refuses leave no file.
##
## Seen to fail: with the sort's vendor notes not added to the result's lines, `unknownVendorKey`
## found no note; with `dropKilled` ignored, the killed-trace counts failed
## (`written == n - 1`); with a reversal left unapplied, "a reversed trace
## was not negated". With `applyPreparedTrace` passing no shift, "a spike at
## sample 100 was not written at 104". With that write not using the plot's
## sample path, "the written trace is not the panel reader's whole trace".
##
## Runs on samples/land/shots.sgy and samples/land/shots.sgd.
## Seen to fail: a cancel asked as a signature file's bytes were written was
## not looked for after the write, so the part was renamed and the job said
## done.
## Removing a directory link with `removeDir` deleted the marker in its target.
## With every filter designed at trace 0's interval, a SEG-D file whose trace
## 0 is an auxiliary at 4 ms filtered seismic trace 1 at 4 ms: "own: sample 0
## -0.15360254 vs -0.08667881", and shifted it by 2 samples, not 4: "shift:
## sample 3 0.46603155 vs 0.0".

## Without the session starts, SEG-Y output wrote every segment at the first start.
## With SEG-D written from the keys as they are, a first trace without a start failed the
## write ("SEG-D record 7 has no recording time") and a later one took the first trace's,
## unsaid. With the first known start in place of the earliest, the case "later" failed.

import std/[math, os, sequtils, strutils, tables]
when defined(windows):
  from std/winlean import nil
else:
  from std/posix import Stat, stat, fstat, dup2, O_WRONLY
import parseSEG
import parseSEG/model/traceindex
from parseSEG/private/readcache import dropUnpinned
import processSEG/pipeline
import processSEG/core/[basic, rows, types, workspace]
import viewSEG/core/[cutfile, edits, filekinds, filesystem, jobs, outputjobs, panels, processing,
    sorting, state]
from viewSEG/core/filejobs import openSession
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import utils/[faultyfs, sigfiles, waiting, tilefixtures]

const root = currentSourcePath().parentDir.parentDir

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc dropDirLink(link: string) =
  ## Removes a directory symlink, not its target. Failure is ignored: cleanup
  ## of a temp link must not fail the test.
  try:
    when defined(windows):
      if winlean.removeDirectoryW(newWideCString(link)) == 0:
        raiseOSError(osLastError(), link)
    else:
      removeFile(link)
  except OSError:
    discard

var sortLane: Jobs
var sigLane: Jobs

proc sortStopHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if back or phase != "writing": return
  discard sortLane.cancel(id)

proc sigWriteHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if back or phase != "writing the signature file": return
  discard sigLane.cancel(id)

proc runJob(file: var SeismicFile; source, dest: string; opts: OutputOptions;
    edits: FileEdits; opens: seq[string]): tuple[st: JobState; wrote: OutputResult; error: string] =
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, edits, opens, addr sink[]))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the write did not finish: " & $jobs.state(id)
  let info = jobs.info(id).get
  (info.state, sink.result, info.error)

when not defined(windows):
  proc blindReadsOf(path, scratch: string): int =
    ## Swaps every descriptor this process holds on `path` for a write-only
    ## one of `scratch`, a copy made here, so the next read through it fails
    ## as a drive's would while the size asked of it is unchanged; the count
    ## swapped. `path` itself is not touched.
    var want, st: Stat
    doAssert stat(path.cstring, want) == 0, "no " & path
    copyFile(path, scratch)
    let blind = posix.open(scratch.cstring, O_WRONLY)
    doAssert blind >= 0, "no " & scratch
    for fd in 0.cint ..< 1024.cint:
      if fd != blind and fstat(fd, st) == 0 and st.st_ino == want.st_ino and
          st.st_dev == want.st_dev:
        doAssert dup2(blind, fd) == fd
        inc result
    discard posix.close(blind)

proc samplesOf(f: SeismicFile; trace: int): seq[float32] =
  let x = f.readTraces(trace .. trace)
  result.setLen x.shape[1]
  for j in 0 ..< result.len: result[j] = x[0, j]

proc sameNum(a, b: float64): bool =
  if a.isNaN: b.isNaN else: a == b

proc sameKeys(a, b: TraceKeys): bool =
  sameNum(a.record, b.record) and sameNum(a.channel, b.channel) and
    sameNum(a.srcLine, b.srcLine) and sameNum(a.srcPoint, b.srcPoint) and
    sameNum(a.rcvLine, b.rcvLine) and sameNum(a.rcvPoint, b.rcvPoint) and
    a.component == b.component and sameNum(a.inline, b.inline) and
    sameNum(a.crossline, b.crossline) and sameNum(a.intervalUs, b.intervalUs) and
    a.status == b.status

proc keyText(k: TraceKeys): string =
  "record " & $k.record & " channel " & $k.channel & " status " & $k.status

proc filtered(samples: seq[float32]; dtMs: float64; pipe: Pipeline): seq[float32] =
  ## `samples` through `pipe`, as the plot runs a filter, with no gain.
  result = samples
  if pipe.len == 0 or result.len == 0 or not (dtMs > 0): return
  var keys = @[initTraceKeys()]
  keys[0].status = tsLive
  let rows = rowsOf(keys, @[result.len])
  let plan = pipe.compile(float32, dtMs, result.len, recordSamples = result.len)
  var ws = initWorkspace()
  ws.reserve(plan)
  plan.apply(rowBlock(result, 1, result.len), initChunkMeta(rows, dtMs), ws)

proc sortedTraces(file: SeismicFile; traces: seq[int]; keys: openArray[SortKey]): seq[int] =
  if traces.len < 2: return traces
  var perm: seq[int] = @[]
  let rows = file.rowsOf(traces)
  doAssert sortRowsInto(rows, keys, perm)
  result.setLen traces.len
  for i, row in perm: result[i] = traces[row]

proc recordsOf(file: SeismicFile): seq[seq[int]] =
  var rec = -1
  for i in 0 ..< file.len:
    let r = if file.kind == skSegd: int(file.traceEntry(i).record) else: 0
    if result.len == 0 or r != rec:
      result.add @[]
      rec = r
    result[^1].add i

proc writeAuxFirstSegd(path: string; auxUs: int) =
  ## SEG-D, 2 ms, 400 samples: trace 0 an auxiliary, traces 1 and 2 seismic,
  ## a spike at sample 100 on a slow wave. The keys writer stores one
  ## interval, so the auxiliary's set is given `auxUs` by editing that field.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000.0,
    numSamples: 400, time: 1_700_000_000.0))
  for i in 0 .. 2:
    var buf = newSeq[float32](400)
    for j in 0 ..< buf.len: buf[j] = float32(sin(float64(j) * 0.2) + 0.3 * sin(float64(j) * 1.1))
    buf[100] = 4
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (7.0, float64(i + 1), 0.0, 2000.0)
    k.time = 1_700_000_000.0
    k.status = if i == 0: tsAuxiliary else: tsLive
    w.writeTrace(k, buf, channelType = if i == 0: sctOther else: sctSeismic)
  doAssert w.close().len == 0, "the auxiliary-first file did not close"
  if auxUs == 2000: return
  var f = openSeismic(path, keys = true)
  let rec = f.index.segdRecords[0]
  var which = -1
  for i, d in rec.scanTypes[0].descriptorsRev3:
    if d.channelType == uint8(ord(sctOther)): which = i
  doAssert which >= 0, "the auxiliary channel set was not written"
  let at = int(rec.offset) + 3 * SegdBlockSize + rec.generalBlocks.len + which * 96 + 23
  f.close()
  var bytes = readFile(path)
  doAssert ord(bytes[at]) == 0 and ord(bytes[at + 1]) == 0x07 and ord(bytes[at + 2]) == 0xD0,
    "interval bytes at " & $at & " are not 2000"
  bytes[at] = chr((auxUs shr 16) and 0xFF)
  bytes[at + 1] = chr((auxUs shr 8) and 0xFF)
  bytes[at + 2] = chr(auxUs and 0xFF)
  writeFile(path, bytes)

proc writeSynthetic(path: string; segdOut: bool; rev: SegyRevision; t0Ms = 0.0) =
  ## Three live traces of 120 samples, 2 ms: a SEG-Y file of revision `rev`, or
  ## a SEG-D one (3.0) when `segdOut`.
  var w =
    if segdOut: openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000.0,
      numSamples: 120, time: 1_700_000_000.0))
    else: openSeismicWriter(path, SegyOutputOptions(revision: rev, traceSorting: 1,
      measurementSystem: 1))
  for i in 0 .. 2:
    var buf = newSeq[float32](120)
    for j in 0 ..< buf.len: buf[j] = float32(sin(float64(j + i) * 0.3))
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (7.0, float64(i + 1), t0Ms, 2000.0)
    k.time = 1_700_000_000.0
    k.status = tsLive
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "the synthetic file did not close"

proc revisionOf(path: string): string =
  var f = openSeismic(path, keys = false)
  result = $f.summary.revision
  f.close()

proc main*() =
  install()
  let
    land = root / "samples" / "land"
    segy = land / "shots.sgy"
    segd = land / "shots.sgd"
  doAssert fileExists(segy) and fileExists(segd), "samples/land shots are not here"
  let dir = getTempDir() / ("viewseg-output-" & $getCurrentProcessId())
  createDir(dir)
  var srcBytes = readFile(segy)
  var sgdBytes = readFile(segd)

  block continuousStartsInWrittenFiles:
    let sourceDir = dir / "continuous"
    createDir(sourceDir)
    let path = sourceDir / "continuous.sgd"
    writeClockRecording(path, toSeq(0..<6).mapIt(clockStart(it)))
    publishVendors(clockRegistry(dir / "clockmaps"))
    defer: publishVendors(VendorRegistry())
    let s = openSession(path)
    defer: discard s.close()
    for (format, name) in [(ofSegy, "continuous.sgy"), (ofSegd, "continuous.sgd")]:
      let dest = dir / name
      let got = runJob(s.filePtr[], path, dest, OutputOptions(format: format), FileEdits(), @[path])
      doAssert got.st == jsDone, got.error
      # The SEG-D copy carries the vendor block, which the next open decodes.
      let written = openSession(dest)
      defer: discard written.close()
      doAssert written.len == 6
      for i in 0..<written.len:
        doAssert written.file.traceKeys(i).firstSampleUs.get(0) == gpsUsToUtcUs(clockStart(i)),
          name & " lost the start of segment " & $(i + 1)

  block unknownStartsInSegdFromKeys:
    let sourceDir = dir / "undated"
    createDir(sourceDir)
    publishVendors(clockRegistry(dir / "clockmaps"))
    defer: publishVendors(VendorRegistry())
    let late = utcUsToGpsUs(4_102_444_800_000_000'i64) # 2100-01-01: SEG-D holds 1950 to 2049
    let (a, b, c) = (clockStart(0), clockStart(1), clockStart(2))
    let header = gpsUsToUtcUs(a) # the record's time in its general headers
    const
      One = "1 trace has no start time of its own: SEG-D gives it the record's."
      Two = "2 traces have no start time of their own: SEG-D gives them the record's."
    type Case = tuple[name: string; starts, killed: seq[int64]; wanted: seq[int64]; line: string]
    let cases: seq[Case] = @[
      ("first", @[a, 0'i64, c], @[0'i64], @[a, c], One),
      ("second", @[a, 0'i64, b, c], @[3'i64], @[a, a, b], One),
      ("later", @[c, 0'i64, b, a], @[2'i64], @[c, a, a], One),
      ("afterRange", @[b, late, c, 0'i64, a], @[4'i64], @[b, a, c, a], Two),
      ("allUnusable", @[late, late + 80_000, b], @[2'i64], @[b, b], Two),
      ("none", @[a, b, c], @[1'i64], @[a, c], "")]
    for (name, starts, killed, wanted, line) in cases:
      let path = sourceDir / (name & ".sgd")
      writeClockRecording(path, starts)
      let s = openSession(path)
      defer: discard s.close()
      var edits: FileEdits
      for t in killed: doAssert edits.change(teKilled, [int(t)], true) == 1
      let dest = dir / ("undated-" & name & ".sgd")
      let got = runJob(s.filePtr[], path, dest, OutputOptions(format: ofSegd, dropKilled: true),
        edits, @[path])
      doAssert got.st == jsDone, name & ": " & got.error
      doAssert got.wrote.lines.filterIt("start time of" in it) ==
        (if line.len > 0: @[line] else: @[]), name & ": " & $got.wrote.lines
      var written = openSeismic(dest, keys = true)
      defer: written.close()
      doAssert written.len == wanted.len
      for i, us in wanted:
        doAssert written.traceKeys(i).firstSampleUs == some(gpsUsToUtcUs(us)),
          name & ": the start of written trace " & $(i + 1) & " is " &
          $written.traceKeys(i).firstSampleUs

    block noKnownStartInTheRecord:
      let path = sourceDir / "bare.sgd"
      writeClockRecording(path, [late, late + 80_000, 0'i64])
      let s = openSession(path)
      defer: discard s.close()
      var edits: FileEdits
      doAssert edits.change(teKilled, [2], true) == 1
      let dest = dir / "undated-bare.sgd"
      let got = runJob(s.filePtr[], path, dest, OutputOptions(format: ofSegd, dropKilled: true),
        edits, @[path])
      doAssert got.st == jsDone, got.error
      doAssert Two in got.wrote.lines, $got.wrote.lines
      var written = openSeismic(dest, keys = true)
      defer: written.close()
      for i in 0 ..< written.len:
        doAssert written.traceKeys(i).firstSampleUs == some(header),
          "the record's header time was not used"

    block correlatedFromTheKeys:
      let path = sourceDir / "sweeps.sgd"
      writeClockRecording(path, [a, 0'i64, c])
      let s = openSession(path)
      defer: discard s.close()
      var edits: FileEdits
      doAssert edits.change(teKilled, [0], true) == 1
      let dest = dir / "undated-correlated.sgd"
      let sweep = (0 ..< 8).mapIt(float32(it mod 3) - 1)
      let got = runJob(s.filePtr[], path, dest, OutputOptions(format: ofSegd, dropKilled: true,
        correlation: some(OutputCorrelation(reference: sweep, referenceDtMs: 2.0))), edits, @[path])
      doAssert got.st == jsDone, got.error
      doAssert got.wrote.lines.count(One) == 1, $got.wrote.lines
      var written = openSeismic(dest, keys = true)
      defer: written.close()
      doAssert written.traceKeys(0).firstSampleUs == some(header)
      doAssert written.traceKeys(1).firstSampleUs == some(gpsUsToUtcUs(c))

    block segySourceWithoutTimes:
      # Record 1 has no time; record 2 has one, or one before 1950, which SEG-D cannot hold.
      for dated in [true, false]:
        let path = sourceDir / ("segy-" & $dated & ".sgy")
        var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
        for i in 0 .. 1:
          var k = initTraceKeys()
          (k.record, k.channel, k.t0Ms, k.intervalUs) = (float64(i + 1), 1.0, 0.0, 2000.0)
          if i == 1: k.time = if dated: 1_700_000_000.0 else: -700_000_000.0
          k.status = tsLive
          w.writeTrace(k, newSeq[float32](16))
        doAssert w.close().len == 0
        var src = openSeismic(path, keys = true)
        defer: src.close()
        let dest = dir / ("undated-segy-" & $dated & ".sgd")
        let got = runJob(src, path, dest, OutputOptions(format: ofSegd), FileEdits(), @[path])
        if dated:
          doAssert got.st == jsDone, got.error
          doAssert One in got.wrote.lines, $got.wrote.lines
          var written = openSeismic(dest, keys = true)
          defer: written.close()
          doAssert written.traceKeys(0).firstSampleUs == some(1_700_000_000_000_000'i64)
        else:
          doAssert got.st == jsFailed and not fileExists(dest)
          doAssert "no trace of the file has a recording time." in got.wrote.reason,
            got.wrote.reason
          # The header read is the file's: one that fails is said, and a copy in memory has none.
          fault(path, fkFail, {foHeaders})
          defer: release(path)
          let failed = runJob(src, path, dest, OutputOptions(format: ofSegd), FileEdits(), @[path])
          doAssert failed.st == jsFailed and path in failed.wrote.reason, failed.wrote.reason
          var copy = openSeismicBytes(cast[seq[byte]](readFile(path)), path, keys = true)
          defer: copy.close()
          let inMemory = runJob(copy, path, dest, OutputOptions(format: ofSegd), FileEdits(),
            @[path])
          doAssert "has a recording time" in inMemory.wrote.reason, inMemory.wrote.reason

  block streamsWithoutAWholeFileList:
    ## Seen to fail: `groups` held every trace, and a second `sortRowsInto`
    ## sorted the whole file again before anything was written.
    let text = readFile(currentSourcePath().parentDir.parentDir / "src/viewSEG/core/outputjobs.nim")
    var sorts = 0
    for line in text.splitLines:
      if "sortRowsInto(" in line.split('#')[0]: inc sorts
    doAssert sorts <= 1, "the whole file is sorted more than once: " & $sorts
    doAssert "seq[seq[int]]" notin text, "every record is listed before writing"

  block sortStopsWhenCancelled:
    ## Seen to fail: the sort was not given a stop, so a cancel asked as the
    ## write began was not seen until after the sort, and the job did not say
    ## the sort was stopped.
    var src = openSeismic(segy, keys = true)
    let dest = dir / "sort-cancel.sgy"
    sortLane = initJobs()
    let sink = OutputSink()
    setJobHook(sortStopHook)
    defer: setJobHook(nil)
    let keys = @[SortKey(field: hfChannel, descending: true)]
    let id = sortLane.submit(outputSpec(segy, dest),
      outputWork(addr src, segy, dest, OutputOptions(format: ofSegy, sortKeys: keys),
        FileEdits(), @[segy], addr sink[]))
    doAssert waitUntil(sortLane.state(id) in {jsDone, jsFailed, jsCancelled}),
      "the sort did not finish: " & $sortLane.state(id)
    doAssert sortLane.state(id) == jsCancelled, "a cancel during the sort was not a cancel: " &
      $sortLane.state(id) & " " & sink.result.reason
    doAssert "sort was stopped" in sink.result.reason, sink.result.reason
    doAssert not fileExists(dest), "a cancelled sort left a file"
    src.close()

  block noOptions:
    for (path, kind, name) in [(segy, ofSegy, "shots.sgy"), (segd, ofSegd, "shots.sgd")]:
      var src = openSeismic(path, keys = true)
      let dest = dir / ("plain-" & name)
      let got = runJob(src, path, dest, OutputOptions(format: kind), FileEdits(), @[path])
      doAssert got.st == jsDone, name & " " & got.error & " / " & got.wrote.reason
      doAssert got.wrote.ok and got.wrote.written == src.len and got.wrote.dropped == 0
      var back = openSeismic(dest, keys = true)
      doAssert back.len == src.len, name & " wrote " & $back.len
      for i in 0 ..< src.len:
        doAssert samplesOf(back, i) == samplesOf(src, i), name & " trace " & $i & " samples"
        doAssert sameKeys(back.traceKeys(i), src.traceKeys(i)),
          name & " trace " & $i & " keys " & keyText(back.traceKeys(i)) & " vs " &
          keyText(src.traceKeys(i))
      back.close()
      src.close()
      removeFile(dest)

  block eachOption:
    var src = openSeismic(segy, keys = true)
    let n = src.len
    let dt = src.sampleIntervalUs(0) / 1000.0
    block reversed:
      var edits: FileEdits
      doAssert edits.change(teReversed, [3], true) == 1
      let dest = dir / "reversed.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, applyReversals: true),
        edits, @[segy])
      doAssert got.st == jsDone, got.error
      var back = openSeismic(dest, keys = true)
      var expect = samplesOf(src, 3)
      reversePolarity(expect)
      doAssert samplesOf(back, 3) == expect, "a reversed trace was not negated"
      doAssert samplesOf(back, 2) == samplesOf(src, 2), "a neighbour was reversed"
      back.close()
      removeFile(dest)
    block killed:
      var edits: FileEdits
      doAssert edits.change(teKilled, [5], true) == 1
      let dest = dir / "killed.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, dropKilled: true),
        edits, @[segy])
      doAssert got.st == jsDone, got.error
      doAssert got.wrote.written == n - 1 and got.wrote.dropped == 1
      var back = openSeismic(dest, keys = true)
      doAssert back.len == n - 1
      doAssert samplesOf(back, 4) == samplesOf(src, 4)
      doAssert samplesOf(back, 5) == samplesOf(src, 6), "a killed trace was written"
      back.close()
      removeFile(dest)
    block everyTraceKilled:
      ## Seen to fail: every trace was left out, but dropped stayed 0.
      var edits: FileEdits
      doAssert edits.change(teKilled, toSeq(0 ..< n), true) == n
      let dest = dir / "all-killed.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, dropKilled: true),
        edits, @[segy])
      doAssert got.st == jsFailed, got.error & " / " & got.wrote.reason
      doAssert got.wrote.written == 0
      doAssert got.wrote.dropped == n, "dropped was " & $got.wrote.dropped & ", not " & $n
      doAssert not fileExists(dest), "a write of nothing left a file"
      doAssert "left out" in got.wrote.reason
    block keptKilled:
      ## Seen to fail: a killed trace that was kept was written as recorded,
      ## so the reversal was not applied.
      var edits: FileEdits
      doAssert edits.change(teKilled, [4], true) == 1
      doAssert edits.change(teReversed, [4], true) == 1
      let dest = dir / "kept-killed.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, dropKilled: false,
        applyReversals: true), edits, @[segy])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      doAssert got.wrote.written == n and got.wrote.dropped == 0
      var back = openSeismic(dest, keys = true)
      doAssert back.len == n, "a kept killed trace was left out"
      var expect = samplesOf(src, 4)
      reversePolarity(expect)
      doAssert samplesOf(back, 4) == expect, "a kept killed trace was not reversed"
      doAssert samplesOf(back, 3) == samplesOf(src, 3), "a neighbour was reversed"
      back.close()
      removeFile(dest)
    block ownFilter:
      var edits: FileEdits
      let own = bounded(OwnFilter(spec: Processing(band: pbBandPass, f1: 8, f2: 12, f3: 40,
        f4: 50)))
      doAssert edits.setOwnFilters([2], own) == 1
      let dest = dir / "own.sgy"
      let got = runJob(src, segy, dest,
        OutputOptions(format: ofSegy, applyOwnFilters: true), edits, @[segy])
      doAssert got.st == jsDone, got.error
      var back = openSeismic(dest, keys = true)
      let expect = filtered(samplesOf(src, 2), dt, own.ownPipeline(dt))
      doAssert samplesOf(back, 2) == expect, "the own filter is not the plot path"
      doAssert samplesOf(back, 1) == samplesOf(src, 1), "a neighbour was filtered"
      back.close()
      removeFile(dest)
    block appliedNotes:
      # each file's notes say what was applied to its samples, only what applies
      var edits: FileEdits
      doAssert edits.change(teReversed, [3, 4], true) == 2
      doAssert edits.change(teKilled, [5], true) == 1
      doAssert edits.setOwnFilters([1, 2], bounded(OwnFilter(spec: Processing(band: pbBandPass,
        f1: 8, f2: 12, f3: 40, f4: 50)))) == 2
      doAssert edits.setTimeShifts([0], 8.0, 2.0) == 1
      let dest = dir / "applied.sgy"
      let all = runJob(src, segy, dest, OutputOptions(format: ofSegy, applyReversals: true,
        dropKilled: true, applyOwnFilters: true, applyShifts: true), edits, @[segy])
      doAssert all.st == jsDone, all.error
      for want in ["2 traces had their polarity reversed.", "2 traces had their own filters " &
          "applied.", "1 trace was time shifted.", "1 killed trace was left out."]:
        doAssert want in all.wrote.lines, want & " is not in " & $all.wrote.lines
      removeFile(dest)
      let none = runJob(src, segy, dest, OutputOptions(format: ofSegy), edits, @[segy])
      for line in none.wrote.lines:
        doAssert not line.endsWith("reversed.") and not line.endsWith("applied.") and
          not line.endsWith("shifted.") and not line.endsWith("left out."),
          "a note says something was applied that was not: " & line
      removeFile(dest)
      # "instead" filters with Processing ticked and Own filters off are not applied
      var instead: FileEdits
      doAssert instead.setOwnFilters([1, 2], bounded(OwnFilter(place: fpInstead,
        spec: Processing(band: pbBandPass, f1: 8, f2: 12, f3: 40, f4: 50)))) == 2
      let plot = bounded(Processing(band: pbHighCut, f3: 40, f4: 50))
      let held = runJob(src, segy, dest, OutputOptions(format: ofSegy, applyProcessing: true,
        processing: plot), instead, @[segy])
      doAssert held.st == jsDone, held.error
      doAssert "2 traces have a filter of their own that is not applied: they are written " &
        "unfiltered." in held.wrote.lines, $held.wrote.lines
      removeFile(dest)
    block plotFilter:
      let plot = bounded(Processing(band: pbHighCut, f3: 40, f4: 50))
      let dest = dir / "plot.sgy"
      let got = runJob(src, segy, dest,
        OutputOptions(format: ofSegy, applyProcessing: true, processing: plot), FileEdits(),
        @[segy])
      doAssert got.st == jsDone, got.error
      var back = openSeismic(dest, keys = true)
      let expect = filtered(samplesOf(src, 1), dt, plot.filterPipeline(dt))
      doAssert samplesOf(back, 1) == expect, "the plot filter is not the plot path"
      doAssert samplesOf(back, 1) != samplesOf(src, 1), "the plot filter changed nothing"
      doAssert "The written traces will be filtered: high-cut 40-50 Hz." in got.wrote.lines,
        "the notes do not say what was filtered: " & $got.wrote.lines
      back.close()
      removeFile(dest)
      let bare = runJob(src, segy, dest,
        OutputOptions(format: ofSegy, applyProcessing: true), FileEdits(), @[segy])
      doAssert bare.st == jsDone, bare.error
      doAssert "The Seismic window has no filter on." in bare.wrote.lines,
        "the notes do not say no filter was on: " & $bare.wrote.lines
      removeFile(dest)
    block sorted:
      let keys = @[SortKey(field: hfChannel, descending: true)]
      let dest = dir / "sorted.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, sortKeys: keys),
        FileEdits(), @[segy])
      doAssert got.st == jsDone, got.error
      var back = openSeismic(dest, keys = true)
      let want = sortedTraces(src, toSeq(0 ..< n), keys)
      doAssert back.len == n
      for i, t in want:
        doAssert sameKeys(back.traceKeys(i), src.traceKeys(t)),
          "sort place " & $i & " is not trace " & $t
      back.close()
      removeFile(dest)
    block unknownVendorKey:
      # a vendor key the file has no field of leaves the order, and says so in the lines
      let dest = dir / "unknown.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy,
        sortKeys: @[vendorKey("noSuchField")]), FileEdits(), @[segy])
      doAssert got.st == jsDone, got.error
      doAssert got.wrote.lines.anyIt("'noSuchField'" in it), got.wrote.lines.join("; ")
      removeFile(dest)
    src.close()

  block segdUnknownVendorKey:
    var src = openSeismic(segd, keys = true)
    let dest = dir / "unknown.sgd"
    let got = runJob(src, segd, dest, OutputOptions(format: ofSegd,
      sortKeys: @[vendorKey("noSuchField")]), FileEdits(), @[segd])
    doAssert got.st == jsDone, got.error
    doAssert got.wrote.lines.anyIt("'noSuchField'" in it), got.wrote.lines.join("; ")
    src.close()

  block segdSortStaysInRecords:
    var src = openSeismic(segd, keys = true)
    let keys = @[SortKey(field: hfChannel, descending: true)]
    let dest = dir / "sorted.sgd"
    let got = runJob(src, segd, dest, OutputOptions(format: ofSegd, sortKeys: keys),
      FileEdits(), @[segd])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    var said = false
    for line in got.wrote.lines:
      if "within each record" in line: said = true
    doAssert said, "a sort that crosses records was not said: " & got.wrote.lines.join("; ")
    var back = openSeismic(dest, keys = true)
    var at = 0
    for g in recordsOf(src):
      let want = sortedTraces(src, g, keys)
      for t in want:
        doAssert sameNum(back.traceKeys(at).channel, src.traceKeys(t).channel),
          "SEG-D sort place " & $at
        inc at
    back.close()
    src.close()
    removeFile(dest)

  block segdOptions:
    var src = openSeismic(segd, keys = true)
    let n = src.len
    let dt = src.sampleIntervalUs(0) / 1000.0
    block reversed:
      var edits: FileEdits
      doAssert edits.change(teReversed, [3], true) == 1
      let dest = dir / "rev.sgd"
      let got = runJob(src, segd, dest, OutputOptions(format: ofSegd, applyReversals: true),
        edits, @[segd])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      var back = openSeismic(dest, keys = true)
      var expect = samplesOf(src, 3)
      reversePolarity(expect)
      doAssert samplesOf(back, 3) == expect, "a SEG-D reversed trace was not negated"
      doAssert samplesOf(back, 2) == samplesOf(src, 2)
      back.close()
      removeFile(dest)
    block killed:
      var edits: FileEdits
      doAssert edits.change(teKilled, [5], true) == 1
      let dest = dir / "kill.sgd"
      let got = runJob(src, segd, dest, OutputOptions(format: ofSegd, dropKilled: true),
        edits, @[segd])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      doAssert got.wrote.written == n - 1 and got.wrote.dropped == 1
      var back = openSeismic(dest, keys = true)
      doAssert back.len == n - 1
      doAssert samplesOf(back, 4) == samplesOf(src, 4)
      doAssert samplesOf(back, 5) == samplesOf(src, 6), "a killed SEG-D trace was written"
      back.close()
      removeFile(dest)
    block ownFilter:
      var edits: FileEdits
      let own = bounded(OwnFilter(spec: Processing(band: pbBandPass, f1: 8, f2: 12, f3: 40,
        f4: 50)))
      doAssert edits.setOwnFilters([2], own) == 1
      let dest = dir / "own.sgd"
      let got = runJob(src, segd, dest, OutputOptions(format: ofSegd, applyOwnFilters: true),
        edits, @[segd])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      var back = openSeismic(dest, keys = true)
      doAssert samplesOf(back, 2) == filtered(samplesOf(src, 2), dt, own.ownPipeline(dt))
      doAssert samplesOf(back, 1) == samplesOf(src, 1)
      back.close()
      removeFile(dest)
    src.close()

  block acrossFormats:
    var src = openSeismic(segy, keys = true)
    createDir(dir / "a")
    createDir(dir / "b")
    let mid = dir / "a" / "across.sgd"
    let back = dir / "b" / "across.sgy"
    let toSegd = runJob(src, segy, mid, OutputOptions(format: ofSegd), FileEdits(), @[segy])
    doAssert toSegd.st == jsDone, toSegd.error & " / " & toSegd.wrote.reason
    var midFile = openSeismic(mid, keys = true)
    let toSegy = runJob(midFile, mid, back, OutputOptions(format: ofSegy), FileEdits(), @[mid])
    doAssert toSegy.st == jsDone, toSegy.error & " / " & toSegy.wrote.reason
    var round = openSeismic(back, keys = true)
    doAssert round.len == src.len
    for i in 0 ..< src.len:
      doAssert samplesOf(round, i) == samplesOf(src, i), "SEG-Y to SEG-D and back, trace " & $i
    round.close()
    midFile.close()
    src.close()
    removeFile(mid)
    removeFile(back)

  block refused:
    var src = openSeismic(segy, keys = true)
    let marker = dir / "exists.sgy"
    writeFile(marker, "hello")
    let got = runJob(src, segy, marker, OutputOptions(format: ofSegy), FileEdits(), @[segy])
    doAssert got.st == jsFailed, "an existing file was overwritten"
    doAssert "already exists" in got.wrote.reason
    doAssert readFile(marker) == "hello"
    doAssert readFile(segy) == srcBytes
    let inside = land / "refused-output.sgy"
    let folder = runJob(src, segy, inside, OutputOptions(format: ofSegy), FileEdits(), @[segy])
    doAssert folder.st == jsFailed, "a file in the source folder was written"
    doAssert not fileExists(inside), inside
    doAssert "folder" in folder.wrote.reason
    doAssert readFile(segy) == srcBytes
    src.close()
    removeFile(marker)

  block symlinkedFolder:
    ## Seen to fail: a destination under a symlinked folder was not resolved,
    ## so it was not refused as inside an open file's folder. Creating the
    ## link raises `OSError` where it is not allowed; the block is skipped.
    ## `removeFile` (DeleteFile) and `removeDir` on a directory link raise
    ## "Access is denied" or walk into the target.
    let real = dir / "real-folder"
    createDir(real)
    let marker = real / "kept.txt"
    writeFile(marker, "kept")
    let link = dir / "linked-folder"
    var made = false
    try:
      createSymlink(real, link)
      made = true
    except OSError:
      echo "symlinkedFolder: skipped, a directory symlink could not be created"
    if made:
      let why = refuseDestination(link / "out.sgy", @[real / "open.sgy"])
      doAssert "folder" in why, "a symlinked folder was not resolved: " & why
      # A folder that is not there yet is resolved by its nearest existing folder (seen to
      # fail on Windows, where a short name was kept for it and not for the open file).
      let deep = refuseDestination(link / "new" / "out.sgy", @[real / "open.sgy"])
      doAssert "folder" in deep, "a missing folder under a symlink was not resolved: " & deep
      doAssert refuseDestination(dir / "elsewhere.sgy", @[real / "open.sgy"]).len == 0,
        "a path outside the folder was refused"
      dropDirLink(link)
      doAssert readFile(marker) == "kept", "removing the link changed its target"
    dropDirLink(link)
    try:
      removeFile(marker)
      removeDir(real)
    except OSError:
      discard

  block stepsBackThroughLink:
    ## Seen to fail (the old `canon` folded `..` as text before any link was
    ## resolved): `out/lnk/../new.sgy` was judged to lie beside `out`, not in
    ## the real parent of the link's target, so it was not refused; and an open
    ## file reached through a link protected the link's folder, not the
    ## target's. POSIX only: a Windows link needs rights the test cannot assume.
    when not defined(windows):
      let top = dir / "stepsback"
      createDir(top / "real" / "src" / "sub")
      createDir(top / "out")
      createDir(top / "elsewhere")
      writeFile(top / "real" / "src" / "open.sgy", "x")
      createSymlink(top / "real" / "src" / "sub", top / "out" / "lnk")
      let open = @[top / "real" / "src" / "open.sgy"]
      doAssert "folder" in refuseDestination(top & "/out/lnk/../new.sgy", open),
        "a path that leaves a linked folder by .. was not resolved"
      doAssert refuseDestination(top & "/out/lnk/../deeper/new.sgy", open).len > 0
      doAssert refuseDestination(
        top & "/out/lnk/missing/../../new.sgy", open) == StepsBackRefusal
      doAssert refuseDestination(top & "/out/lnk/./new.sgy", open).len > 0
      doAssert refuseDestination(top & "/elsewhere/./new.sgy", open).len == 0,
        "a . part in an existing folder was refused"
      # an open file given as a link protects the target's folder
      createSymlink(top / "real" / "src" / "open.sgy", top / "out" / "via.sgy")
      doAssert "folder" in refuseDestination(top / "real" / "src" / "new.sgy",
        @[top / "out" / "via.sgy"]), "an open file given as a link protected the link's folder"
      doAssert "folder" in refuseDestination(top / "out" / "new.sgy",
        @[top / "out" / "via.sgy"]), "a link's own folder was not protected"
      doAssert refuseDestination(top & "/elsewhere/new/./x.sgy", open).len == 0
      doAssert refuseDestination(top & "/out/lnk/./missing/../x.sgy", open) == StepsBackRefusal
      removeFile(top / "out" / "via.sgy")
      removeFile(top / "out" / "lnk")
      removeDir(top)

  block cancelRemovesTheFile:
    var src = openSeismic(segy, keys = true)
    let dest = dir / "cancelled.sgy"
    fault(segy, fkHang, {foMapped})
    let jobs = initJobs()
    let sink = OutputSink()
    let id = jobs.submit(outputSpec(segy, dest),
      outputWork(addr src, segy, dest, OutputOptions(format: ofSegy), FileEdits(), @[segy],
          addr sink[]))
    doAssert waitUntil(hung() > 0), "the write did not reach the file"
    doAssert jobs.cancel(id)
    release(segy)
    doAssert waitUntil(jobs.state(id) == jsCancelled), "cancel did not stop the write: " &
      $jobs.state(id) & " " & sink.result.reason
    doAssert not fileExists(dest), "a cancelled write left a file"
    doAssert "removed" in sink.result.reason
    src.close()

  block writeFailure:
    var src = openSeismic(segy, keys = true)
    let dest = dir / "failed.sgy"
    fault(dest, fkFail, {foWrite})
    let got = runJob(src, segy, dest, OutputOptions(format: ofSegy), FileEdits(), @[segy])
    doAssert got.st == jsFailed, "a refused write was said done"
    doAssert got.wrote.reason.len > 0, "a refused write gave no reason"
    doAssert not fileExists(dest)
    doAssert readFile(segy) == srcBytes
    release(dest)
    src.close()

  block aFileThatAppearsIsKept:
    ## Seen to fail: the writer renamed onto a file put at the destination
    ## while the write hung, so "kept" was gone and nothing said it appeared.
    var src = openSeismic(segy, keys = true)
    let dest = dir / "appeared.sgy"
    fault(segy, fkHang, {foMapped})
    let jobs = initJobs()
    let sink = OutputSink()
    let id = jobs.submit(outputSpec(segy, dest),
      outputWork(addr src, segy, dest, OutputOptions(format: ofSegy), FileEdits(), @[segy],
          addr sink[]))
    doAssert waitUntil(hung() > 0), "the write did not reach the file"
    writeFile(dest, "kept")
    release(segy)
    doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
      "the write did not finish: " & $jobs.state(id)
    doAssert jobs.state(id) == jsFailed, "a file that appeared was overwritten: " & $jobs.state(id)
    doAssert readFile(dest) == "kept", "the destination was replaced"
    doAssert "appeared while writing" in sink.result.reason, sink.result.reason
    doAssert sink.result.path.len > 0 and sink.result.path != dest, sink.result.path
    doAssert fileExists(sink.result.path), "the output was not kept as the part file"
    doAssert not sink.result.removed
    removeFile(dest)
    removeFile(sink.result.path)
    src.close()

  block cancelDoesNotDeleteTheirs:
    ## Seen to fail: cancel unlinked the destination, so a file put there
    ## while the write hung was deleted.
    var src = openSeismic(segy, keys = true)
    let dest = dir / "not-ours.sgy"
    fault(segy, fkHang, {foMapped})
    let jobs = initJobs()
    let sink = OutputSink()
    let id = jobs.submit(outputSpec(segy, dest),
      outputWork(addr src, segy, dest, OutputOptions(format: ofSegy), FileEdits(), @[segy],
          addr sink[]))
    doAssert waitUntil(hung() > 0), "the write did not reach the file"
    writeFile(dest, "kept")
    doAssert jobs.cancel(id)
    release(segy)
    doAssert waitUntil(jobs.state(id) == jsCancelled), "cancel did not stop the write: " &
      $jobs.state(id) & " " & sink.result.reason
    doAssert readFile(dest) == "kept", "cancel deleted a file that was not ours"
    doAssert "removed" in sink.result.reason
    var left = false
    for kind, path in walkDir(dir):
      if kind == pcFile and path.extractFilename.startsWith("not-ours.sgy.part-"): left = true
    doAssert not left, "cancel left the part file"
    removeFile(dest)
    src.close()

  block timeShift:
    ## A spike at sample 100, +8 ms at 2 ms, is written at 104, same length.
    ## With the option off it stays at 100. Seen to fail with the shift left
    ## off the write: the spike was still at sample 100.
    let srcDir = dir / "spike-src"
    let outDir = dir / "spike-out"
    createDir(srcDir)
    createDir(outDir)
    let path = srcDir / "spike.sgy"
    var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1,
      text: @["C01 viewSEG test: a spike at sample 100"]))
    var buf = newSeq[float32](200)
    buf[100] = 1
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) = (1.0, 1.0, 0.0, 2000.0, tsLive)
    w.writeTrace(k, buf)
    doAssert w.close().len == 0
    var src = openSeismic(path, keys = true)
    var edits: FileEdits
    doAssert edits.setTimeShifts([0], 8.0, 2.0) == 1
    doAssert edits.shiftOf(0) == 8.0
    let dest = outDir / "shifted.sgy"
    let got = runJob(src, path, dest, OutputOptions(format: ofSegy, applyShifts: true),
      edits, @[path])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    var back = openSeismic(dest, keys = true)
    let wrote = samplesOf(back, 0)
    doAssert wrote.len == 200, "a shifted trace changed length: " & $wrote.len
    doAssert wrote[104] == 1'f32 and wrote[100] == 0'f32,
      "a spike at sample 100 was not written at 104"
    back.close()
    removeFile(dest)
    let destOff = outDir / "unshifted.sgy"
    let off = runJob(src, path, destOff, OutputOptions(format: ofSegy), edits, @[path])
    doAssert off.st == jsDone, off.error & " / " & off.wrote.reason
    var plain = openSeismic(destOff, keys = true)
    let kept = samplesOf(plain, 0)
    doAssert kept.len == 200 and kept[100] == 1'f32 and kept[104] == 0'f32,
      "a shift left off was written at 104"
    plain.close()
    removeFile(destOff)
    src.close()

  block sameAsThePlot:
    ## One trace with a reversal, a shift, an own filter and the plot's
    ## filters: the written samples are the panel reader's whole trace.
    ## Display gain is none, so the reader does not add a scale. Seen to fail
    ## with the shift left off the write.
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: segy)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    var d = st.panel(MainPanel).layers[0].display
    d.gain = dgNone
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    let lay = st.panel(MainPanel).layout
    var view = fitAll(lay, 800, 2 * lay.samples)
    view.traces = Span(lo: -0.5, hi: float64(min(lay.traces, 8)) - 0.5)
    st.apply Command(kind: ckView, panel: MainPanel, view: view)
    let base = st.sessions[0].base
    let trace = 2
    let plot = bounded(Processing(band: pbHighCut, f3: 40, f4: 50))
    let own = bounded(OwnFilter(spec: Processing(band: pbBandPass, f1: 8, f2: 12, f3: 40,
      f4: 50)))
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + trace],
      on: true)
    st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[base + trace], on: true,
      ms: 8.0)
    st.apply Command(kind: ckProcessing, panel: MainPanel, processing: plot)
    st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + trace], on: true,
      processing: own.spec, filterPlace: fpAfter)
    proc answered(st: AppState): bool =
      let p = st.panel(MainPanel)
      not p.pending.isEmpty and p.pending.gen == p.requestGen and st.tiles(0).len > 0 and
        st.tiles(0).lastTile.request == p.pending
    doAssert st.settle(answered(st)), "the plot did not answer"
    template tile: untyped = st.tiles(0).lastTile
    doAssert tile.request.decimation == 1, $tile.request
    var row = -1
    for i, t in tile.traces:
      if t == trace: row = i
    doAssert row >= 0, "trace 3 is not in the tile"
    let shown = tile.data[row * tile.columns ..< (row + 1) * tile.columns]
    let edits = st.editsOf(0)
    doAssert edits.effectivelyReversed(trace) and edits.shiftOf(trace) == 8.0
    doAssert shown.len == lay.samples, "the reader did not keep the whole trace: " & $shown.len
    st.shutdown()
    var src = openSeismic(segy, keys = true)
    doAssert shown.len == samplesOf(src, trace).len
    let dest = dir / "same-as-plot.sgy"
    let got = runJob(src, segy, dest, OutputOptions(format: ofSegy, applyReversals: true,
      applyShifts: true, applyOwnFilters: true, applyProcessing: true, processing: plot),
      edits, @[segy])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    var back = openSeismic(dest, keys = true)
    doAssert samplesOf(back, trace) == shown,
      "the written trace is not the panel reader's whole trace"
    doAssert samplesOf(back, trace) != samplesOf(src, trace), "the options changed nothing"
    back.close()
    src.close()
    removeFile(dest)

  block ownIntervalPerTrace:
    ## Two SEG-D files with the same seismic samples, trace 0 an auxiliary at
    ## 4 ms in one and 2 ms in the other. An own filter, or a time shift, on
    ## seismic trace 1 is designed at its own 2 ms in both, so the written
    ## trace 1 is the same.
    let srcDir = dir / "auxfirst-src"
    let outDir = dir / "auxfirst-out"
    createDir(srcDir)
    createDir(outDir)
    let odd = srcDir / "aux4.sgd"
    let even = srcDir / "aux2.sgd"
    writeAuxFirstSegd(odd, 4000)
    writeAuxFirstSegd(even, 2000)
    var a = openSeismic(odd, keys = true)
    var b = openSeismic(even, keys = true)
    doAssert a.sampleIntervalUs(0) == 4000.0, $a.sampleIntervalUs(0)
    doAssert a.sampleIntervalUs(1) == 2000.0 and b.sampleIntervalUs(0) == 2000.0
    doAssert samplesOf(a, 1) == samplesOf(b, 1), "the seismic samples differ"
    var filtered: FileEdits
    doAssert filtered.setOwnFilters([1], bounded(OwnFilter(spec: Processing(band: pbBandPass,
      f1: 8, f2: 12, f3: 40, f4: 50)))) == 1
    var shifted: FileEdits
    doAssert shifted.setTimeShifts([1], 8.0, 2.0) == 1
    for (name, opts, edits) in [
        ("own", OutputOptions(format: ofSegd, applyOwnFilters: true), filtered),
        ("shift", OutputOptions(format: ofSegd, applyShifts: true), shifted)]:
      let toA = outDir / (name & "-aux4.sgd")
      let toB = outDir / (name & "-aux2.sgd")
      let gotA = runJob(a, odd, toA, opts, edits, @[odd, even])
      doAssert gotA.st == jsDone, gotA.error & " / " & gotA.wrote.reason
      let gotB = runJob(b, even, toB, opts, edits, @[odd, even])
      doAssert gotB.st == jsDone, gotB.error & " / " & gotB.wrote.reason
      var wa = openSeismic(toA, keys = true)
      var wb = openSeismic(toB, keys = true)
      let x = samplesOf(wa, 1)
      let y = samplesOf(wb, 1)
      doAssert x.len == y.len, name & ": count " & $x.len & " vs " & $y.len
      for j in 0 ..< x.len:
        doAssert x[j] == y[j], name & ": sample " & $j & " " & $x[j] & " vs " & $y[j]
      doAssert x != samplesOf(a, 1), name & ": trace 1 was not changed"
      wa.close()
      wb.close()
    a.close()
    b.close()

  block cancelDuringSignatureWrite:
    ## Seen to fail: the cancel asked as the signature bytes were written was
    ## not seen after the write, so the part was renamed into place.
    let path = vibFile(dir / "sig", "0007.VIB", SynthVib(afterTrigger: 40, taperFrames: 4))
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len >= 1), "did not open " & path.extractFilename
    let s = st.sessions[0]
    let dest = dir / "cancelled-sig.segd"
    sigLane = initJobs()
    let sink = OutputSink()
    setJobHook(sigWriteHook)
    defer: setJobHook(nil)
    let id = sigLane.submit(outputSpec(path, dest),
      outputWork(s.filePtr, path, dest, OutputOptions(format: ofSegd), FileEdits(),
        @[path], addr sink[], s.signature))
    doAssert waitUntil(sigLane.state(id) in {jsDone, jsFailed, jsCancelled}),
      "the write did not finish: " & $sigLane.state(id)
    doAssert sigLane.state(id) == jsCancelled, "a cancel during the write was not a cancel: " &
      $sigLane.state(id) & " " & sink.result.reason
    doAssert not fileExists(dest), "a cancelled signature write left a file"
    doAssert "removed" in sink.result.reason, sink.result.reason
    var left = false
    for kind, part in walkDir(dir):
      if kind == pcFile and part.extractFilename.startsWith("cancelled-sig.segd.part-"):
        left = true
    doAssert not left, "cancel left the part file"
    st.shutdown()

  block revisionChoice:
    ## Seen to fail: with the revision left out of the writers, "SEG-Y rev 0"
    ## read back as 1.0 (`revision of rev1-to-0`), the SEG-D 3.1 output as 3.0,
    ## the refusal never came ("an explicit SEG-D revision for a SEG-D source
    ## was written"), and a Rev 2.1 source written as Rev 0 listed no notes.
    createDir(dir / "revsrc")
    let one = dir / "revsrc" / "rev1.sgy"
    let two = dir / "revsrc" / "rev21.sgy"
    let seg = dir / "revsrc" / "rev3.sgd"
    writeSynthetic(one, false, SegyRevision(major: 1, minor: 0))
    writeSynthetic(two, false, SegyRevision(major: 2, minor: 1))
    writeSynthetic(seg, true, SegyRevision())
    doAssert revisionOf(one) == "1.0" and revisionOf(two) == "2.1"
    var notes = initTable[string, seq[string]]()
    for (source, name) in [(one, "rev1"), (two, "rev21"), (seg, "rev3")]:
      for choice in @[orSame, orSegy0, orSegy1, orSegy20, orSegy21]:
        var src = openSeismic(source, keys = true)
        let dest = dir / (name & "-to-" & $choice & ".sgy")
        let got = runJob(src, source, dest, OutputOptions(format: ofSegy, revision: choice),
          FileEdits(), @[source])
        doAssert got.st == jsDone and got.wrote.ok, name & " " & $choice & " " & got.wrote.reason
        let want =
          if choice == orSame: (if name == "rev1": "1.0" elif name == "rev21": "2.1" else: "2.1")
          else: $choice.major & "." & $choice.minor
        doAssert revisionOf(dest) == want,
          "revision of " & name & "-to-" & $choice & " is " & revisionOf(dest) & ", not " & want
        notes[name & $choice] = got.wrote.lines
        src.close()
    doAssert readFile(dir / "rev1-to-same.sgy") == readFile(dir / "rev1-to-segy1.sgy"),
      "'same' differs from the source's own revision chosen"
    doAssert notes["rev21segy0"].len > notes["rev21same"].len,
      "a Rev 2.1 file written as Rev 0 listed no notes: " & $notes["rev21segy0"]
    # SEG-Y source or SEG-D source, written as SEG-D
    for choice in [orSame, orSegd30, orSegd31]:
      var src = openSeismic(one, keys = true)
      let dest = dir / ("rev1-to-" & $choice & ".sgd")
      let got = runJob(src, one, dest, OutputOptions(format: ofSegd, revision: choice),
        FileEdits(), @[one])
      doAssert got.st == jsDone and got.wrote.ok, $choice & " " & got.wrote.reason
      let want = if choice == orSegd31: "3.1" else: "3.0"
      doAssert revisionOf(dest) == want, "SEG-D " & $choice & " read back as " & revisionOf(dest)
      src.close()
    block keysPathLoss:
      ## Seen to fail: with the sentences left out, "no sentence for Rev 0".
      let frac = dir / "revsrc" / "frac.sgd"
      writeSynthetic(frac, true, SegyRevision(), t0Ms = 2.6)
      var probe = openSeismic(frac, keys = true)
      let before = probe.traceKeys(0).t0Ms
      probe.close()
      doAssert before == 2.6, "the SEG-D source holds a start time of " & $before
      for (choice, said) in [(orSegy0, RevisionZeroKeysLoss), (orSegy1, RevisionOneKeysLoss),
          (orSegy20, "")]:
        var src = openSeismic(frac, keys = true)
        let dest = dir / ("frac-to-" & $choice & ".sgy")
        let got = runJob(src, frac, dest, OutputOptions(format: ofSegy, revision: choice),
          FileEdits(), @[frac])
        doAssert got.wrote.ok, got.wrote.reason
        if said.len > 0:
          doAssert said in got.wrote.lines,
            "no sentence for " & $choice & ": " & $got.wrote.lines
        doAssert RevisionZeroKeysLoss notin got.wrote.lines or choice == orSegy0
        doAssert RevisionOneKeysLoss notin got.wrote.lines or choice == orSegy1
        var back = openSeismic(dest, keys = true)
        let t0 = back.traceKeys(0).t0Ms
        back.close()
        src.close()
        if choice == orSegy0: doAssert t0 == 3.0, "Rev 0 holds a start time of " & $t0
        else: doAssert t0 == 2.6, "Rev " & $choice & " holds a start time of " & $t0
    block explicitSegdForSegd:
      var src = openSeismic(seg, keys = true)
      let dest = dir / "segd-explicit.sgd"
      let got = runJob(src, seg, dest, OutputOptions(format: ofSegd, revision: orSegd31),
        FileEdits(), @[seg])
      doAssert not got.wrote.ok and "its own revision" in got.wrote.reason,
        "an explicit SEG-D revision for a SEG-D source was written: " & got.wrote.reason
      doAssert not fileExists(dest), "the refused write left a file"
      doAssert "partial file" notin got.wrote.reason, got.wrote.reason
      doAssert calls(foOpen, dest) + calls(foWrite, dest) == 0,
        "the refused write touched the destination's folder"
      src.close()
    block wrongStandard:
      var src = openSeismic(one, keys = true)
      let dest = dir / "wrong.sgy"
      let got = runJob(src, one, dest, OutputOptions(format: ofSegy, revision: orSegd30),
        FileEdits(), @[one])
      doAssert not got.wrote.ok and "does not apply" in got.wrote.reason, got.wrote.reason
      doAssert "partial file" notin got.wrote.reason, got.wrote.reason
      src.close()
    doAssert revisionChoices(ofSegy, {fkSegy}) == @[orSame, orSegy0, orSegy1, orSegy20, orSegy21]
    doAssert revisionChoices(ofSegd, {fkSegy}) == @[orSame, orSegd30, orSegd31]
    doAssert revisionChoices(ofSegd, {fkSegy, fkSegd}) == @[orSame]
    doAssert revisionChoices(ofSegd, {fkDat}) == @[orSame]

  block cutShortDuringTheWrite:
    ## A file truncated mid-trace after it was opened. The first read of that
    ## trace returns a zero tail and no error unless the write asks `cutShort`.
    ## Seen to fail: with that ask taken out, the job finished and left a file.
    ## Windows will not shrink a mapped file.
    when not defined(windows):
      let cutPath = dir / "cut-while-open.sgy"
      writeSynthetic(cutPath, false, SegyRevision(major: 1, minor: 0))
      var src = openSeismic(cutPath, keys = true)
      let last = src.len - 1
      let earlier = src.traceEntry(last - 1)
      let tail = src.traceEntry(last)
      let earlierData = earlier.offset + int64(earlier.headerBytes)
      let span = tail.offset - earlierData
      doAssert span mod int64(earlier.numSamples) == 0
      let sampleBytes = span div int64(earlier.numSamples)
      let data = tail.offset + int64(tail.headerBytes)
      let cutAt = data + (int64(tail.numSamples) div 2) * sampleBytes
      doAssert cutAt > data and cutAt < getFileSize(cutPath)
      writeFile(cutPath, readFile(cutPath)[0 ..< int(cutAt)])
      let outDir = getTempDir() / ("viewseg-cutout-" & $getCurrentProcessId())
      createDir(outDir)
      let dest = outDir / "cut-while-open-out.sgy"
      let got = runJob(src, cutPath, dest, OutputOptions(), FileEdits(), @[cutPath])
      doAssert got.st == jsFailed, "a cut file was written: " & got.wrote.reason
      doAssert got.wrote.reason.startsWith(cutWords(false) & "."), got.wrote.reason
      doAssert got.wrote.removed, got.wrote.reason
      doAssert not fileExists(dest), "the finished name was left"
      src.close()
      try: removeDir(outDir)
      except OSError: discard

  block cutShortAtTheHeaderOrEmpty:
    ## A file truncated to its 3600 header bytes, or to nothing, after it was
    ## opened: the first trace lies wholly past the cut, so its read fails the
    ## row. The job still names the shared words, with a full stop, and
    ## removes the part file.
    ## Seen to fail: with the samples read keeping no log, that read raised and
    ## the reason was parseSEG's words ("trace samples lie past its new end")
    ## with no full stop; the read keeps a log now, so the trace is a failed
    ## row and the ask after the read (`cutWhy`) finds the cut.
    ## Windows will not shrink a mapped file.
    when not defined(windows):
      let outDir = getTempDir() / ("viewseg-cutempty-" & $getCurrentProcessId())
      createDir(outDir)
      for cutAt in [3600'i64, 0'i64]:
        let cutPath = dir / ("cut-to-" & $cutAt & ".sgy")
        writeSynthetic(cutPath, false, SegyRevision(major: 1, minor: 0))
        var src = openSeismic(cutPath, keys = true)
        writeFile(cutPath, readFile(cutPath)[0 ..< int(cutAt)])
        let dest = outDir / ("cut-to-" & $cutAt & "-out.sgy")
        let got = runJob(src, cutPath, dest, OutputOptions(), FileEdits(), @[cutPath])
        doAssert got.st == jsFailed, "a cut file was written at " & $cutAt
        doAssert got.wrote.reason.startsWith(cutWords(false) & "."),
          $cutAt & ": " & got.wrote.reason
        doAssert got.wrote.removed, $cutAt & ": " & got.wrote.reason
        doAssert not fileExists(dest), "the finished name was left at " & $cutAt
        src.close()
      try: removeDir(outDir)
      except OSError: discard

  block driveFailsAnUnmappedRead:
    ## A file read unmapped (as one on a network share is) whose drive fails
    ## during the write: its cache is emptied and its descriptor swapped for a
    ## write-only one, so the read of the first trace's samples really fails.
    ## The job says the shared drive words and removes the part file.
    ## Seen to fail: with the samples read keeping no log, the reason was the
    ## library's "1 trace(s) could not be decoded; trace 0: the trace's
    ## samples could not be read (an I/O error: a network share or disk that
    ## failed); read them again (pass a log to read past them)". With the
    ## `dcIo` arm taken out of readSamples, it was the row's own words: "trace
    ## 0 could not be decoded: the trace's samples could not be read (an I/O
    ## error: a network share or disk that failed); read them again."
    ## The descriptor is found with `fstat` and swapped with `dup2`: POSIX only.
    when not defined(windows):
      var src = openSeismic(segy, keys = true, opts = OpenOptions(access: faUnmapped))
      doAssert src.access == faUnmapped
      src.unsafeCache.dropUnpinned()
      doAssert blindReadsOf(segy, dir / "blind") > 0, "no descriptor of the file was found"
      let dest = dir / "drive-failed.sgy"
      let got = runJob(src, segy, dest, OutputOptions(format: ofSegy), FileEdits(), @[segy])
      doAssert got.st == jsFailed, "a file whose drive failed was written"
      doAssert got.wrote.reason.startsWith(driveWords("") & "."), got.wrote.reason
      doAssert got.wrote.removed, got.wrote.reason
      doAssert not fileExists(dest), "the finished name was left"
      src.close()

  doAssert readFile(segy) == srcBytes and readFile(segd) == sgdBytes
  dropDirLink(dir / "linked-folder")
  try:
    removeDir(dir)
  except OSError:
    dropDirLink(dir / "linked-folder")
    try:
      removeDir(dir)
    except OSError:
      discard
  echo "toutputjobs: ok"

when isMainModule:
  main()
