## The job that cuts a continuous recording into one record per shot and
## writes it to a real file. The recording is built here: two components, three
## source traces each of 3000 samples at 2 ms whose values are a ramp (a sample
## names its instant): they start every 2950 samples, so each repeats 50 samples
## of the one before (the files agree in one recording and differ in another),
## and the box was off for one segment after the second, so 2900 samples are
## missing there.
##
## Each was seen to fail with a deliberate fault: the window read from one
## column off ("trace 0 sample 0: 1013.0 vs 1012.0"); the record number
## not set (the writer refused it); the channel left as the source's ("channel
## of trace 0"); the origin of the time left unrecorded ("time zero of record
## 0 ... vs ..."); the overlaps never compared (0 of 4); the gaps not counted
## (0 samples); the file numbers used although they decrease ("record 101
## follows record 105"); the part file not removed on a cancel; the existing
## destination not refused first ("The file appeared while writing"); every row
## dropped after each shot ("read 122100 for a union of 8000"); a record's
## headers counted short (written 50544, estimated 50160); a start 10 µs before
## the end written as an all-zero record ("shotsWritten 2"); a dropped shot's
## point index counted as written as 0 ("pointIndexOutOfRange 2"); the written
## records numbered 1 and 2 although their file numbers rise ("record 1.0").
## A count that plans every shot before it looks for a cancel finishes done
## when one is asked for after the first batch ("the count finished before a
## later batch checked for a cancel"). With a wide-gap file read as continuous,
## the job wrote it ("tcutgatherjob ok" and the file existed). With `overSpace`
## returning "", a drive of one free byte still finished the slice (`done`).
## Counting a Timestamp on each trace gave "written 59640, estimated 60088".
## With a fixed metre label, a recording in feet sliced with a shot log in metres
## said 1 instead of 0. Omitting the unit note hid the mismatch.
## With the slice's unit asking only for the shot log's X/Y, joined receivers in metres
## kept a feet label ("joined receivers code 2"). The note advised Output's Keep the
## file's own positions, which a slice does not have.
## With the station extension off, a slice lost the shot's line and point index.
## Ignoring receiver stations lost their names when the shot log had no station.
## Counting an extension on unnamed traces overestimated the slice.

import std/[assertions, atomics, math, monotimes, os, sequtils, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import processSEG
import processSEG/continuous/slice
import processSEG/core/[rows, workspace]
import viewSEG/core/[cutgather, cutgatherjobs, filesystem, jobs, join, recordtime, shotlog,
  writeest]
import utils/waiting

const
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  DtUs = 2000'i64
  SegLen = 3000
  Starts = [0, 2950, 8850, 11800]    ## first sample of each source trace: step 2950, one missed
  StartMs = -100.0
  LengthMs = 2000.0
  Window = 1000                      ## LengthMs / 2 ms

type Recording = object
  path: string
  data: array[2, array[4, seq[float32]]] ## per component, per source trace

func ramp(comp, k: int): float32 =
  float32(100_000 * comp + k)

proc makeRecording(path: string; differ: bool; xy = false; z = false): Recording =
  ## The continuous file. With `differ`, the later trace of each component
  ## disagrees with the earlier one over the 50 overlapping samples. Each component has its
  ## own trace code: this fixture has no station extension, and an uncoded channel that changes
  ## reads as a shot gather.
  result.path = path
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for seg in 0 .. 3:
    for comp in 0 .. 1:
      var samples = newSeq[float32](SegLen)
      for j in 0 ..< SegLen:
        samples[j] = ramp(comp, Starts[seg] + j)
        if differ and seg in [1, 3] and j < 50: samples[j] += 1
      result.data[comp][seg] = samples
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(seg + 1)
      k.channel = float64(comp + 11)
      k.traceCode = [12'i16, 14][comp]
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000) + float64(Starts[seg]) * 0.002
      k.rcvLine = 1
      k.rcvPoint = 7
      if z: k.rcvZ = 5
      if xy:
        k.rcvX = 1000 + float64(comp)
        k.rcvY = 2000
      w.writeTrace(k, samples)
  discard w.close()

func model(rec: Recording; comp, k: int): float32 =
  ## What the recording holds at sample `k`: the later trace wins; 0 in a gap
  ## or outside.
  for seg in 0 .. 3:
    if k >= Starts[seg] and k < Starts[seg] + SegLen:
      result = rec.data[comp][seg][k - Starts[seg]]

func covered(k: int): bool =
  for seg in 0 .. 3:
    if k >= Starts[seg] and k < Starts[seg] + SegLen: return true

func firstSample(shotUs: int64): int =
  ## The nearest sample to the window start, by integer arithmetic.
  let us = shotUs + int64(StartMs * 1000) - BaseUs
  int((us + DtUs div 2) div DtUs)

proc logOf(files: openArray[int]; offsetsUs: openArray[int64]): ShotView =
  ## A log of `file,UTC microseconds` rows.
  var text = ""
  for i in 0 ..< files.len:
    text.add $files[i] & "," & $(BaseUs + offsetsUs[i]) & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  shots(parseShotLog(text, m), m)

const
  # Windows overlap (2.0 s and 2.6 s; 6.0 s and 6.4 s), the third reaches the
  # overlap of the source traces, the fifth the first 150 samples of the gap, the
  # seventh the second overlap; microseconds are kept.
  Offsets = [2_123_456'i64, 2_600_000, 6_000_000, 6_400_000, 10_300_000, 17_800_000,
    23_700_000]
  Files = [101, 102, 103, 104, 105, 106, 107]

var
  mappedCalls: Atomic[int] ## reads of the recording's map seen by the hook
  failFrom: Atomic[int]    ## from this call on the hook raises (0: never)
  napMs: Atomic[int]       ## each call from `napFrom` on sleeps this long
  napFrom: Atomic[int]
  hookPath: string

proc countingHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  var mine = false
  {.cast(gcsafe).}:
    mine = path == hookPath
  if op in {foMapped, foHeaders} and mine:
    let n = mappedCalls.fetchAdd(1) + 1
    let nap = if n >= napFrom.load(): napMs.load() else: high(int)
    if nap > 0 and nap != high(int): sleep nap
    let at = failFrom.load()
    if at > 0 and n >= at: raise newException(OSError, "Input/output error")

type Ran = tuple[st: JobState; res: CutResult; error: string]

proc runCut(jobs: Jobs; f: var SeismicFile; source, dest: string; shots: CutShots;
    opts: CutOptions): Ran =
  let sink = CutSink()
  let id = jobs.submit(cutGatherSpec(source, dest),
    cutGatherWork(addr f, source, dest, shots, opts, addr sink[]))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the cut did not finish"
  let info = jobs.info(id).get
  (info.state, sink.result, info.error)

proc samplesOf(f: SeismicFile; trace: int): seq[float32] =
  let x = f.readTraces(trace .. trace)
  result.setLen x.shape[1]
  for j in 0 ..< result.len: result[j] = x[0, j]

proc partFiles(dir: string): seq[string] =
  for kind, path in walkDir(dir):
    if ".part-" in path: result.add path

var
  countPhases: Atomic[int]
  countHold: Atomic[bool]
  countGate: Gate

proc countHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the shot count at its third "counting", after the first batch of the plan.
  discard id
  if back or phase != "counting" or not countHold.load: return
  if countPhases.fetchAdd(1) + 1 < 3: return
  let deadline = getMonoTime() + Patience
  while not countGate.isOpen and getMonoTime() < deadline: sleep 1

proc main*() =
  let dir = getTempDir() / ("viewseg-cutjob-" & $getCurrentProcessId())
  removeDir(dir)
  let outDir = dir / "out"
  createDir(dir / "rec")
  createDir(outDir)
  defer: removeDir(dir)
  let same = makeRecording(dir / "rec" / "same.sgy", differ = false)
  let diff = makeRecording(dir / "rec" / "diff.sgy", differ = true)
  var srcSame = openSeismic(same.path, keys = true)
  var srcDiff = openSeismic(diff.path, keys = true)
  defer:
    srcSame.close()
    srcDiff.close()
  let jobs = initJobs()
  let opts = initCutOptions(LengthMs, StartMs)
  let view = logOf(Files, Offsets)
  let shots = shotsInTime(view.rows)
  doAssert shots.shots.len == 7 and shots.increasing

  block over_space_writes_nothing:
    ## Seen to fail: the free-space check ran after the part file was created,
    ## so a full drive still left `cut-full.sgd.part-<random>`.
    setDriveFree(proc (folder: string): int64 {.nimcall, gcsafe, raises: [].} = 1)
    defer: setDriveFree(nil)
    let dest = outDir / "cut-full.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, shots, opts)
    doAssert got.st == jsFailed, $got.st & " / " & got.res.reason
    doAssert got.res.reason.startsWith("Not done: it needs "), got.res.reason
    doAssert "about" notin got.res.reason, got.res.reason
    doAssert got.res.reason.endsWith(" and the folder " & outDir & " has " &
      sizeWords(1) & " free."), got.res.reason
    doAssert not fileExists(dest), "a full drive left the destination"
    doAssert partFiles(outDir).len == 0, "a full drive left a part file: " &
      partFiles(outDir).join(", ")

  block one_segment_of_four_components_is_sliced_right:
    # a Z, an X, a Y and a hydrophone of one station, one start: one continuous segment
    # SEG-D: SEG-Y has no slot for the receiver line
    let path = dir / "rec" / "four.sgd"
    var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
      numSamples: SegLen))
    for comp in 0 .. 3:
      var samples = newSeq[float32](SegLen)
      for j in 0 ..< SegLen: samples[j] = ramp(comp, j)
      var k = initTraceKeys()
      k.status = tsLive
      k.record = 1
      k.channel = float64(comp + 11)
      k.component = uint8(comp + 1)
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000)
      k.rcvLine = 1
      k.rcvPoint = 7
      w.writeTrace(k, samples)
    discard w.close()
    var src = openSeismic(path, keys = true)
    defer: src.close()
    let one = shotsInTime(logOf([201], [1_500_000'i64]).rows)
    let dest = outDir / "cut-four.sgd"
    let got = runCut(jobs, src, path, dest, one, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    doAssert got.res.ok and got.res.shotsWritten == 1 and got.res.components == 4, $got.res
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 4
    let k0 = firstSample(BaseUs + 1_500_000)
    for c in 0 .. 3:
      let samples = samplesOf(f, c)
      doAssert samples.len == Window
      for j in 0 ..< Window:
        doAssert samples[j] == ramp(c, k0 + j), "component " & $c & " sample " & $j

  block samples_numbers_and_time_zero:
    # Fails when the window comes from the wrong column, the record number is
    # not the file number, the channel is the source's, or the time origin
    # stays the shot's instant.
    let dest = outDir / "cut-same.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, shots, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    doAssert got.res.ok and got.res.shotsWritten == 7
    doAssert got.res.components == 2 and got.res.samples == Window
    doAssert got.res.recordsFromFileNumbers
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 14
    for s in 0 ..< 7:
      let shotUs = BaseUs + Offsets[s]
      for c in 0 .. 1:
        let t = s * 2 + c
        let keys = f.traceKeys(t)
        doAssert keys.record == float64(Files[s]), "record of trace " & $t & ": " & $keys.record
        doAssert keys.channel == float64(c + 1), "channel of trace " & $t
        let zero = f.timeZeroOfRecord(t)
        doAssert zero.isSome and zero.get == shotUs,
          "time zero of record " & $s & ": " & $zero & " vs " & $shotUs
        let got = samplesOf(f, t)
        doAssert got.len == Window
        let k0 = firstSample(shotUs)
        for j in 0 ..< Window:
          doAssert cast[uint32](got[j]) == cast[uint32](same.model(c, k0 + j)),
            "trace " & $t & " sample " & $j & ": " & $got[j] & " vs " & $same.model(c, k0 + j)

  block segy_output_time_and_samples:
    # SEG-Y output with a start before and after the shot. Fails when the
    # writer is given the first sample's instant as time zero ("time zero of
    # record 0 (start -100): -100000 us off").
    for startMs in [-100.0, 40.0]:
      let dest = outDir / ("cut-segy" & $int(startMs) & ".sgy")
      let o = initCutOptions(LengthMs, startMs, standard = csSegy)
      let got = runCut(jobs, srcSame, same.path, dest, shots, o)
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      var f = openSeismic(dest, keys = true)
      defer: f.close()
      doAssert f.len == 14
      for s in 0 ..< 7:
        let shotUs = BaseUs + Offsets[s]
        let k0 = int((shotUs + int64(startMs * 1000) - BaseUs + DtUs div 2) div DtUs)
        for c in 0 .. 1:
          let t = s * 2 + c
          let zero = f.timeZeroOfRecord(t)
          doAssert zero.isSome and zero.get == shotUs,
            "time zero of record " & $s & " (start " & $startMs & "): " &
            $(zero.get(0) - shotUs) & " us off"
          let first = f.traceKeys(t).firstSampleUs
          doAssert first.isSome and first.get == shotUs + int64(startMs * 1000),
            "first sample of record " & $s & " (start " & $startMs & "): " &
            $(first.get(0) - shotUs - int64(startMs * 1000)) & " us off"
          let data = samplesOf(f, t)
          for j in 0 ..< Window:
            doAssert cast[uint32](data[j]) == cast[uint32](same.model(c, k0 + j)),
              "trace " & $t & " sample " & $j

  block equals_extract_of_whole_block:
    # The whole source in memory, cut by the library's own `extractInto`.
    var whole = srcSame.readTraces(0 ..< srcSame.len)
    let meta = chunkMeta(srcSame, 0 ..< srcSame.len)
    let plan = planSlices(meta, shots.shots, SliceWindow(startMs: StartMs, lengthMs: LengthMs),
      soShotRecords, saNearest)
    var cutRef = zeros[float32](plan.len, plan.samples)
    var rep = initSliceReport(plan)
    var ws = initWorkspace()
    ws.reserve(sliceWorkspace(float32, plan))
    extractInto(plan, rowBlock(whole), rowBlock(cutRef), meta, rep, ws)
    var f = openSeismic(outDir / "cut-same.sgd", keys = true)
    defer: f.close()
    doAssert f.len == plan.len
    for t in 0 ..< plan.len:
      let got = samplesOf(f, t)
      for j in 0 ..< plan.samples:
        doAssert cast[uint32](got[j]) == cast[uint32](cutRef[t, j]),
          "trace " & $t & " sample " & $j

  block overlaps_and_gap:
    # Fails when overlaps are never compared, a match and a mismatch are not
    # told apart, the later trace does not win, or gaps are not counted.
    let sameRes = runCut(jobs, srcSame, same.path, outDir / "ov-same.sgd", shots, opts)
    doAssert sameRes.st == jsDone, sameRes.error
    doAssert sameRes.res.overlapsCompared == 4 and sameRes.res.overlapsMatched == 4 and
      sameRes.res.overlapsMismatched == 0, $sameRes.res.overlapsCompared
    let diffRes = runCut(jobs, srcDiff, diff.path, outDir / "ov-diff.sgd", shots, opts)
    doAssert diffRes.st == jsDone, diffRes.error
    doAssert diffRes.res.overlapsCompared == 4 and diffRes.res.overlapsMismatched == 4 and
      diffRes.res.overlapsMatched == 0
    doAssert diffRes.res.mismatches.len == 4 and
      "source traces 1 and 3" in diffRes.res.mismatches[0], $diffRes.res.mismatches
    doAssert diffRes.res.lines.anyIt("differ" in it)
    var expectedGap = 0
    for s in 0 ..< 7:
      let k0 = firstSample(BaseUs + Offsets[s])
      for j in 0 ..< Window:
        if not covered(k0 + j): inc expectedGap, 2
    doAssert expectedGap == 300, $expectedGap
    doAssert sameRes.res.gapSamples == expectedGap, $sameRes.res.gapSamples
    # The later trace wins in the output, over the overlapping samples.
    var f = openSeismic(outDir / "ov-diff.sgd", keys = true)
    defer: f.close()
    let got = samplesOf(f, 2 * 2) # shot 3 reaches the overlap at its first samples
    let k0 = firstSample(BaseUs + Offsets[2])
    doAssert k0 == 2950
    doAssert got[0] == ramp(0, 2950) + 1, "the later trace did not win: " & $got[0]
    doAssert got[49] == ramp(0, 2999) + 1 and got[50] == ramp(0, 3000)

  block start_zero_with_both_kinds_of_overlap:
    # The window starts at the shot (start 0). (i) Records overlap each other: the
    # shots 2.12 s and 2.6 s apart by less than the 2 s length, each read on its own, so
    # both records hold the shared samples. (ii) Source segments overlap: the third
    # shot's window (5 s to 7 s) reaches the 50 repeated samples at 5.9 s. Fails when a
    # shared sample is dropped from the later record, when the later trace does not win,
    # or when the overlap is not compared.
    let zeroOpts = initCutOptions(LengthMs, 0.0)
    let early = shotsInTime(logOf([301, 302, 303], [2_123_456'i64, 2_600_000, 5_000_000]).rows)
    for (rec, src, name) in [(same, addr srcSame, "same"), (diff, addr srcDiff, "diff")]:
      let dest = outDir / ("zero-" & name & ".sgd")
      let got = runCut(jobs, src[], rec.path, dest, early, zeroOpts)
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      if name == "same":
        doAssert got.res.overlapsCompared > 0 and got.res.overlapsMismatched == 0
      else:
        doAssert got.res.overlapsMismatched > 0
      var f = openSeismic(dest, keys = true)
      defer: f.close()
      for s in 0 ..< 3:
        let shotUs = BaseUs + [2_123_456'i64, 2_600_000, 5_000_000][s]
        let k0 = int((shotUs - BaseUs + DtUs div 2) div DtUs)
        for c in 0 .. 1:
          let data = samplesOf(f, s * 2 + c)
          for j in 0 ..< Window:
            doAssert cast[uint32](data[j]) == cast[uint32](rec.model(c, k0 + j)),
              name & " record " & $s & " component " & $c & " sample " & $j
    # the first two records share samples: the 2 s windows 476 ms apart
    var z = openSeismic(outDir / "zero-same.sgd", keys = true)
    defer: z.close()
    let a = samplesOf(z, 0)
    let b = samplesOf(z, 2)
    let shift = int((2_600_000 - 2_123_456) div DtUs) # 238 samples
    for j in shift ..< Window: doAssert a[j] == b[j - shift], "shared sample " & $j

  block numbering_by_sequence:
    # Fails when file numbers are used although they do not increase.
    let bad = logOf([105, 101, 103, 104, 102, 106, 107], Offsets)
    let sh = shotsInTime(bad.rows)
    doAssert not sh.increasing
    let dest = outDir / "seq.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, sh, opts)
    doAssert got.st == jsDone, got.error
    doAssert not got.res.recordsFromFileNumbers
    doAssert got.res.lines.anyIt("numbered 1 to 7" in it), $got.res.lines
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    for s in 0 ..< 7:
      doAssert f.traceKeys(2 * s).record == float64(s + 1)

  block untimed_rows_and_point_index:
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crPointIndex, crTime]
    m.dateTimePattern = EpochMicros
    var raw = ""
    raw.add "101,3," & $(BaseUs + 3_000_000) & "\n"
    raw.add "102,4,\n"
    raw.add "103,300," & $(BaseUs + 4_000_000) & "\n"
    let v = shots(parseShotLog(raw, m), m)
    let sh = shotsInTime(v.rows)
    let got = runCut(jobs, srcSame, same.path, outDir / "pi.sgd", sh, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.shotsWritten == 2 and got.res.shotsDropped == 1
    doAssert got.res.pointIndexOutOfRange == 1

  block samples_read_once:
    # 60 shots 100 ms apart, each window 1000 samples: the sum of the windows
    # is 60000 samples a component, the union 1590. Fails when the buffer
    # never drops or does not keep what the next window reads.
    var files: seq[int] = @[]
    var offs: seq[int64] = @[]
    for i in 0 ..< 60:
      files.add 200 + i
      offs.add 2_000_000'i64 + int64(i) * 100_000
    let sh = shotsInTime(logOf(files, offs).rows)
    let got = runCut(jobs, srcSame, same.path, outDir / "many.sgd", sh, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.shotsWritten == 60
    let union = 2 * (59 * 50 + Window + 50) # one run of the windows, both components
    doAssert got.res.samplesRead >= union - 2 * 50, $got.res.samplesRead
    doAssert got.res.samplesRead <= union + 2 * 50 + 2 * 100,
      "read " & $got.res.samplesRead & " for a union of " & $union

  block samples_fetched_within_source_length:
    # Four source traces a component, two overlaps, a gap: every shot's window
    # is read from the buffer, so no more than the source is decoded. Fails
    # when every overlap is compared at once or a row is dropped and read again.
    let got = runCut(jobs, srcSame, same.path, outDir / "len.sgd", shots, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.overlapsCompared == 4
    doAssert got.res.samplesRead <= 2 * 4 * SegLen,
      "read " & $got.res.samplesRead & " of " & $(2 * 4 * SegLen)

  block segd_size_equals_estimate:
    # The shared start delay is stored in the channel set, saving 32 bytes per trace.
    let dest = outDir / "size.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, shots, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.expectedBytes > 0 and got.res.bytesWritten == getFileSize(dest)
    doAssert got.res.bytesWritten == got.res.expectedBytes,
      "written " & $got.res.bytesWritten & ", estimated " & $got.res.expectedBytes

  block sliceUnits:
    let rec = makeRecording(dir / "rec" / "feet.sgy", differ = false, xy = true)
    var f = openSeismic(rec.path, keys = true)
    defer: f.close()
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime, crX, crY]
    m.dateTimePattern = EpochMicros
    let row = "1," & $(BaseUs + Offsets[0]) & ",900,2000"
    let placed = shotsInTime(shots(parseShotLog(row, m), m).rows)
    for (unit, xy, code) in [(suMetres, true, 0), (suUsFeet, true, 2), (suMetres, false, 2)]:
      var o = initCutOptions(LengthMs, StartMs, standard = csSegy)
      o.units = JoinUnits(survey: unit, file: suFeet)
      let dest = outDir / (unit.unitWord & $xy & ".sgy")
      let got = runCut(jobs, f, rec.path, dest, (if xy: placed else: shots), o)
      doAssert got.st == jsDone, got.error & got.res.reason
      var back = openSeismic(dest, keys = true)
      defer: back.close()
      doAssert back.index.segy.binary.measurementSystem == code, "slice code " & $code
      doAssert "" notin got.res.lines, "empty slice note"
      let said = got.res.lines.join(" ")
      doAssert ("two units" in said) == (code == 0), "slice unit warning"
      if code == 0:
        doAssert "(recording in feet, the shot log's X/Y in metres)" in said, said
        doAssert "Import survey" in said and "Keep the file's own" notin said, said
      if xy:
        let k = back.traceKeys(0)
        doAssert k.srcX == 900 and k.rcvX == 1000 and k.offset == 100, $k.offset
    # Receivers the survey placed count as the shot log's X/Y do.
    for t in 0..<f.len:
      f.mindex.keys[t].rcvLine = 25
      f.mindex.keys[t].rcvPoint = 301.125
      f.mindex.keys[t].rcvIndex = 3
      f.mindex.markJoined(t, {jgReceiverXy, jgReceiverStation})
    for (xy, whose) in [(false, "survey positions"),
        (true, "survey positions and the shot log's X/Y")]:
      var o = initCutOptions(LengthMs, StartMs, standard = csSegy)
      o.units = JoinUnits(survey: suMetres, file: suFeet)
      let dest = outDir / ("joined" & $xy & ".sgy")
      let got = runCut(jobs, f, rec.path, dest, (if xy: placed else: shots), o)
      doAssert got.st == jsDone, got.error & got.res.reason
      var back = openSeismic(dest, keys = true)
      defer: back.close()
      doAssert back.index.segy.binary.measurementSystem == 0,
        "joined receivers code " & $back.index.segy.binary.measurementSystem
      let k = back.traceKeys(0)
      doAssert k.rcvLine == 25 and k.rcvPoint == 301.125 and k.rcvIndex == 3,
        "the slice lost the joined receiver station"
      let said = got.res.lines.join(" ")
      doAssert "(recording in feet, " & whose & " in metres)" in said, said
      doAssert "Keep the file's own" notin said, said

  block segy_size_equals_estimate:
    # SEG-Y output with and without source and receiver positions. Fails when
    # the estimate leaves out the extended text block and the 240-byte header
    # extension of every trace ("written 69520, estimated 62960").
    let withXy = makeRecording(dir / "rec" / "xy.sgy", differ = false, xy = true)
    var srcXy = openSeismic(withXy.path, keys = true)
    defer: srcXy.close()
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime, crSourceLine, crShotPoint, crX, crY]
    m.dateTimePattern = EpochMicros
    var raw = ""
    for i in 0 ..< 7:
      raw.add $Files[i] & "," & $(BaseUs + Offsets[i]) & ",5," & $(100 + i) & "," &
        $(500 + i) & ",600\n"
    let placed = shotsInTime(shots(parseShotLog(raw, m), m).rows)
    let o = initCutOptions(LengthMs, StartMs, standard = csSegy)
    var n = 0
    for (src, path, sh) in [(addr srcSame, same.path, shots), (addr srcSame, same.path, placed),
        (addr srcXy, withXy.path, shots), (addr srcXy, withXy.path, placed)]:
      inc n
      let dest = outDir / ("est" & $n & ".sgy")
      let got = runCut(jobs, src[], path, dest, sh, o)
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      doAssert got.res.bytesWritten == getFileSize(dest)
      doAssert got.res.bytesWritten == got.res.expectedBytes,
        "written " & $got.res.bytesWritten & ", estimated " & $got.res.expectedBytes

  block writer_notes_name_the_destination:
    # A receiver elevation without X/Y makes the writer note what it left out.
    # Fails when the note carries the part file's path ("... .sgd.part-3e39...").
    let withZ = makeRecording(dir / "rec" / "z.sgy", differ = false, z = true)
    var srcZ = openSeismic(withZ.path, keys = true)
    defer: srcZ.close()
    let dest = outDir / "note.sgd"
    let got = runCut(jobs, srcZ, withZ.path, dest, shots, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    let notes = got.res.lines.filterIt("not written" in it)
    doAssert notes.len == 1, $got.res.lines
    doAssert not (".part-" in notes[0]) and "note.sgd" in notes[0] and
      not (outDir in notes[0]), notes[0]

  block overlaps_outside_every_record:
    # Two early shots reach only the first source trace, so no overlap is
    # needed. Fails when those overlaps are counted as not compared ("4 overlaps
    # were not compared.").
    let early = shotsInTime(logOf([101, 102], [Offsets[0], Offsets[1]]).rows)
    let got = runCut(jobs, srcSame, same.path, outDir / "early.sgd", early, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.overlapsCompared == 0 and got.res.overlapsNotRead == 0 and
      got.res.overlapsOutside == 4, $got.res.overlapsOutside
    doAssert not got.res.lines.anyIt("not compared" in it), $got.res.lines
    doAssert got.res.lines.anyIt("4 overlaps between traces lie outside every record" in it and
      it.endsWith("not needed.")), $got.res.lines

  block failure_reasons_read_as_sentences:
    # Fails when a reason without a full stop runs into the sentence about the
    # partial file ("...no space left The partial file was removed.").
    doAssert failureReason("Cancelled.", true, true) ==
      "Cancelled. The partial file was removed."
    doAssert failureReason("The disk is full", true, true) ==
      "The disk is full. The partial file was removed."
    doAssert failureReason("The disk is full", true, false) ==
      "The disk is full. The partial file could not be removed."
    doAssert failureReason("The disk is full", false, false) == "The disk is full."
    doAssert failureReason("", true, true) == "The partial file was removed."
    doAssert writeFailure("No space left on device") ==
      "Writing the file failed: No space left on device."

  block segy_keeps_source_station:
    # With the station header disabled, the SEG-Y slice lost the source line and index.
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime, crSourceLine, crShotPoint, crPointIndex]
    m.dateTimePattern = EpochMicros
    var raw = ""
    for i in 0 ..< 7:
      raw.add $Files[i] & "," & $(BaseUs + Offsets[i]) & ",5," & $(100 + i) & "," & $i & "\n"
    let placed = shotsInTime(shots(parseShotLog(raw, m), m).rows)
    let segy = initCutOptions(LengthMs, StartMs, standard = csSegy)
    let dest = outDir / "line.sgy"
    let withLine = runCut(jobs, srcSame, same.path, dest, placed, segy)
    doAssert withLine.st == jsDone, withLine.error
    var back = openSeismic(dest, keys = true)
    defer: back.close()
    let station = back.traceKeys(withLine.res.components)
    doAssert station.srcLine == placed.shots[1].srcLine, "the slice lost the source line"
    doAssert station.srcPoint == placed.shots[1].srcPoint, "the slice lost the source point"
    doAssert station.srcIndex == placed.shots[1].srcIndex, "the slice lost the point index"
    let without = runCut(jobs, srcSame, same.path, outDir / "noline.sgy", shots, segy)
    doAssert without.st == jsDone, without.error
    doAssert not without.res.lines.anyIt("source line" in it), $without.res.lines
    let segd = runCut(jobs, srcSame, same.path, outDir / "line.sgd", placed, opts)
    doAssert segd.st == jsDone, segd.error
    doAssert not segd.res.lines.anyIt("source line" in it), $segd.res.lines

  block existing_destination_refused:
    # Fails when the part file is claimed (and the check made) after work.
    let dest = outDir / "keep.sgd"
    writeFile(dest, "keep me")
    let got = runCut(jobs, srcSame, same.path, dest, shots, opts)
    doAssert got.st == jsFailed
    doAssert "already exists" in got.res.reason, got.res.reason
    doAssert readFile(dest) == "keep me"
    doAssert partFiles(outDir).len == 0

  block cancel_leaves_nothing:
    # Fails when the part file stays after a cancel.
    let dest = outDir / "cancel.sgd"
    let sink = CutSink()
    var calls = 0
    let f = addr srcSame
    let id = jobs.submit(cutGatherSpec(same.path, dest), proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        cutGather(ctx, f, same.path, dest, shots, opts, addr sink[], report =
          proc (done, total: int64): bool {.gcsafe.} =
            {.cast(gcsafe).}:
              inc calls
              calls < 4))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsCancelled, $jobs.info(id).get.state
    doAssert calls == 4, "cancelled at call " & $calls
    doAssert sink.result.removed
    doAssert not fileExists(dest)
    doAssert partFiles(outDir).len == 0, $partFiles(outDir)
    doAssert not walkDir(outDir).toSeq.anyIt(".tmp" in it.path)

  block failure_without_sink_leaves_no_part:
    # Fails when a cut with no result sink leaves its part file after a failure
    # that is not a cancel: the report raises on its second call, which is after
    # the part file was claimed and before any abort.
    let dest = outDir / "nosink.sgd"
    var calls = 0
    let f = addr srcSame
    let id = jobs.submit(cutGatherSpec(same.path, dest), proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        cutGather(ctx, f, same.path, dest, shots, opts, nil, report =
          proc (done, total: int64): bool {.gcsafe.} =
            {.cast(gcsafe).}:
              inc calls
              if calls == 2: raise newException(ValueError, "injected failure")
              true))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsFailed, $jobs.info(id).get.state
    doAssert calls == 2, "failed at call " & $calls
    doAssert not fileExists(dest)
    var stray: seq[string] = @[]
    for kind, path in walkDir(outDir):
      if extractFilename(path).startsWith("nosink.sgd.part-"): stray.add path
    doAssert stray.len == 0, $stray

  block cutter_failure_and_cancel_end_both_threads:
    # The cutter thread reads the recording and the job thread writes. Fails when a read
    # that fails on the cutter does not reach the job as its failure ("Writing the file
    # failed: Input/output error"), leaves the part file, or leaves a thread running (the
    # job would not end within 10 s); when a cancel while the writer waits for a slow
    # cutter does not end the cutter (the job ends only after it, so it stays running);
    # Seen failing: the cutter's failure not raised on the job thread (the job said it was
    # done); the stop of a failing writer left out (see the block after this one).
    let limit = initDuration(seconds = 10)
    hookPath = same.path
    setFsHook(countingHook)
    defer: setFsHook(nil)
    # how many reads a whole cut makes, to put a failure in its last one
    mappedCalls.store 0
    failFrom.store 0
    napMs.store 0
    napFrom.store 1
    let whole = runCut(jobs, srcSame, same.path, outDir / "count.sgd", shots, opts)
    doAssert whole.st == jsDone, whole.error
    let reads = mappedCalls.load()
    doAssert reads > 3, $reads
    for at in 1 .. reads:
      let what = "read " & $at
      let dest = outDir / "fault.sgd"
      mappedCalls.store 0
      failFrom.store at
      napFrom.store at # the failing read comes late: the writer has written every record
      napMs.store 100
      let sink = CutSink()
      let id = jobs.submit(cutGatherSpec(same.path, dest),
        cutGatherWork(addr srcSame, same.path, dest, shots, opts, addr sink[]))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}, limit),
        what & ": the job did not end"
      doAssert jobs.info(id).get.state == jsFailed, what & ": " & $jobs.info(id).get.state
      doAssert "Reading the recording failed: Input/output error" in sink.result.reason and
        "partial file was removed" in sink.result.reason, what & ": " & sink.result.reason
      doAssert not fileExists(dest), what
      doAssert partFiles(outDir).len == 0, what & ": " & $partFiles(outDir)
    failFrom.store 0
    napFrom.store 1
    napMs.store 0
    # the headers of a recording opened without its keys cannot be read: a read, not a write
    block:
      var bare = openSeismic(same.path, keys = false)
      defer: bare.close()
      mappedCalls.store 0
      failFrom.store 1
      let got = runCut(jobs, bare, same.path, outDir / "bare.sgd", shots, opts)
      failFrom.store 0
      doAssert got.st == jsFailed and "Reading the recording failed" in got.res.reason,
        got.res.reason
      doAssert not fileExists(outDir / "bare.sgd")
    # a cancel while the writer waits for a slow cutter
    napMs.store 40
    mappedCalls.store 0
    block:
      let dest = outDir / "slowcancel.sgd"
      let sink = CutSink()
      var calls = 0
      let f = addr srcSame
      let id = jobs.submit(cutGatherSpec(same.path, dest), proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          cutGather(ctx, f, same.path, dest, shots, opts, addr sink[], report =
            proc (done, total: int64): bool {.gcsafe.} =
              {.cast(gcsafe).}:
                inc calls
                calls < 3))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}, limit),
        "the cancelled job did not end"
      doAssert jobs.info(id).get.state == jsCancelled, $jobs.info(id).get.state
      doAssert sink.result.removed and not fileExists(dest)
      doAssert partFiles(outDir).len == 0
      # the cutter stopped at the cancel: it made no more reads once the job had ended
      let seen = mappedCalls.load()
      sleep 200
      doAssert mappedCalls.load() == seen, "the cutter went on after the job ended"
    napMs.store 0
    mappedCalls.store 0

  block writer_failure_stops_a_cutter_waiting_for_a_slot:
    # More shots than the ring holds, and a report that raises on its second call: the
    # cutter waits for a free slot when the job fails. Fails (the job does not end within
    # 10 s) when the failing job does not stop the cutter before it joins it.
    var fs: seq[int] = @[]
    var offs: seq[int64] = @[]
    for i in 0 ..< 30:
      fs.add 500 + i
      offs.add 300_000'i64 * i
    let many = shotsInTime(logOf(fs, offs).rows)
    let dest = outDir / "manyfail.sgd"
    var calls = 0
    let f = addr srcSame
    let id = jobs.submit(cutGatherSpec(same.path, dest), proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        cutGather(ctx, f, same.path, dest, many, opts, nil, report =
          proc (done, total: int64): bool {.gcsafe.} =
            {.cast(gcsafe).}:
              inc calls
              if calls == 2: raise newException(ValueError, "injected failure")
              true))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled},
      initDuration(seconds = 10)), "the failed job did not end"
    doAssert jobs.info(id).get.state == jsFailed
    doAssert partFiles(outDir).len == 0

  block a_shot_that_starts_outside_the_file_is_not_written:
    # One shot inside, one before the first sample, one past the end. Before the
    # fix the two outside shots were written as all-zero records (shotsWritten 3,
    # every sample of those records 0). One record is written; the other two are
    # counted and named. A log whose every shot starts outside writes no file.
    let offs = [-5_000_000'i64, Offsets[0], 40_000_000]
    let sh = shotsInTime(logOf([11, 12, 13], offs).rows)
    let dest = outDir / "cut-outside.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, sh, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    doAssert got.res.ok and got.res.shotsWritten == 1, $got.res.shotsWritten
    doAssert got.res.lines.anyIt(
      "2 shots are not written (its record does not start inside a recording): " &
      "file 11, file 13." in it), $got.res.lines
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 2
    doAssert samplesOf(f, 0).anyIt(it != 0), "the shot inside the file came out as zeros"
    let none = outDir / "cut-none.sgd"
    let empty = shotsInTime(logOf([21, 22], [-5_000_000'i64, 40_000_000]).rows)
    let refused = runCut(jobs, srcSame, same.path, none, empty, opts)
    doAssert refused.st == jsFailed, $refused.st & " / " & refused.res.reason
    doAssert "the start of no shot's record is inside this recording" in refused.res.reason,
      refused.res.reason
    doAssert not fileExists(none), "a file was written though no shot starts inside it"
    doAssert partFiles(outDir).len == 0

  block windows_past_both_ends_of_the_recording:
    # One shot's window starts before the first sample (not written), another
    # starts inside and ends after the last (written, zero-padded). Every sample
    # of a written record is compared with a model built one sample at a time:
    # what the recording lacks is 0. Fails when the fetch copies a different span
    # than it was asked for (a sample off, the part the source lacks not 0).
    const Lens = [3000, 3000, 3000]
    let path = dir / "rec" / "short.sgy"
    var data: seq[float32] = @[]
    var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var at = 0
    for seg in 0 .. 2:
      var samples = newSeq[float32](Lens[seg])
      for j in 0 ..< Lens[seg]:
        samples[j] = ramp(0, at + j)
        data.add samples[j]
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(seg + 1)
      k.channel = 11
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000) + float64(at) * 0.002
      k.rcvLine = 1
      k.rcvPoint = 7
      w.writeTrace(k, samples)
      at += Lens[seg]
    discard w.close()
    var src = openSeismic(path, keys = true)
    defer: src.close()
    let offs = [50_000'i64, 5_000_000, 17_500_000]
    let sh = shotsInTime(logOf([301, 302, 303], offs).rows)
    let dest = outDir / "cut-short.sgd"
    let got = runCut(jobs, src, path, dest, sh, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    # the window that starts before the file is not written; the one that starts
    # inside and runs past the end still is, zero-padded
    doAssert got.res.ok and got.res.shotsWritten == 2, $got.res
    doAssert got.res.lines.anyIt("file 301" in it and "not written" in it), $got.res.lines
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 2
    for n, s in [1, 2]:
      let k0 = int(floorDiv(BaseUs + offs[s] + int64(StartMs * 1000) - BaseUs + DtUs div 2,
        DtUs))
      let samples = samplesOf(f, n)
      doAssert samples.len == Window
      for j in 0 ..< Window:
        let k = k0 + j
        let want = if k >= 0 and k < data.len: data[k] else: 0'f32
        doAssert cast[uint32](samples[j]) == cast[uint32](want),
          "shot " & $s & " sample " & $j & ": " & $samples[j] & " vs " & $want
    doAssert BaseUs + offs[0] + int64(StartMs * 1000) < BaseUs
    doAssert firstSample(BaseUs + offs[2]) + Window > data.len

  block a_start_within_the_alignment_tolerance_of_the_end_is_not_written:
    # 10 µs before the exclusive end (2 ms samples: inside the 0.01-sample
    # tolerance). Nearest alignment places that start on the sample after the
    # last. Before the fix the stored fraction was 0, the span check kept the
    # shot, and an all-zero record was written (shotsWritten 2).
    const EndOff = int64(14800) * DtUs # last segment starts at 11800, 3000 samples
    let zero = initCutOptions(LengthMs, 0.0)
    let sh = shotsInTime(logOf([11, 12], [2_000_000'i64, EndOff - 10]).rows)
    let dest = outDir / "cut-tail.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, sh, zero)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    doAssert got.res.shotsWritten == 1, $got.res.shotsWritten
    doAssert got.res.lines.anyIt("file 12" in it and "not written" in it), $got.res.lines
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 2
    doAssert f.traceKeys(0).record == 11.0
    doAssert samplesOf(f, 0).anyIt(it != 0), "the shot inside the file came out as zeros"

  block a_dropped_shot_is_not_counted_as_written_with_a_bad_point_index:
    # The shot past the end has a point index the writer cannot hold, and so
    # does one that is written. Before the fix the dropped shot was counted
    # too ("pointIndexOutOfRange 2") and said to have been written as 0.
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crPointIndex, crTime]
    m.dateTimePattern = EpochMicros
    var raw = ""
    raw.add "11,3," & $(BaseUs + 2_000_000) & "\n"
    raw.add "12,300," & $(BaseUs + 40_000_000) & "\n"
    raw.add "13,400," & $(BaseUs + 4_000_000) & "\n"
    let sh = shotsInTime(shots(parseShotLog(raw, m), m).rows)
    let got = runCut(jobs, srcSame, same.path, outDir / "pi-out.sgd", sh, opts)
    doAssert got.st == jsDone, got.error
    doAssert got.res.shotsWritten == 2 and got.res.shotsOutside == 1, $got.res
    doAssert got.res.pointIndexOutOfRange == 1, $got.res.pointIndexOutOfRange
    doAssert got.res.lines.anyIt("1 shot has a point index the file cannot hold (written as 0)." in
      it), $got.res.lines

  block record_numbers_of_the_shots_that_are_written:
    # The middle row of the log starts past the end and is not written. In time
    # order the written file numbers are 10 then 20, which rise, so those records
    # keep the file numbers. Before a numbering taken from the whole log (10, 20,
    # 15 does not rise), the written records were 1 and 2 ("record 1.0").
    let sh = shotsInTime(logOf([20, 15, 10], [4_000_000'i64, 40_000_000, 2_000_000]).rows)
    let dest = outDir / "cut-renum.sgd"
    let got = runCut(jobs, srcSame, same.path, dest, sh, opts)
    doAssert got.st == jsDone, got.error & " / " & got.res.reason
    doAssert got.res.shotsWritten == 2 and got.res.shotsOutside == 1, $got.res
    doAssert got.res.recordsFromFileNumbers, $got.res.lines
    doAssert got.res.lines.anyIt("numbered by the shots' file numbers" in it), $got.res.lines
    var f = openSeismic(dest, keys = true)
    defer: f.close()
    doAssert f.len == 4
    doAssert f.traceKeys(0).record == 10.0, $f.traceKeys(0).record
    doAssert f.traceKeys(2).record == 20.0, $f.traceKeys(2).record

  block a_count_of_shots_inside_the_file:
    # 70 shots a second in, 4 ms apart: each record starts inside. A count that
    # planned them in batches still keeps every one.
    var files = newSeq[int](70)
    var offs = newSeq[int64](70)
    for i in 0 ..< 70:
      files[i] = i + 1
      offs[i] = 1_000_000 + int64(i) * 4_000
    let sh = shotsInTime(logOf(files, offs).rows)
    var flight = jobs.startHeldCount(addr srcSame, same.path, sh, opts, nil, "")
    doAssert waitUntil(flight.over(jobs)), "the count did not finish"
    let got = flight.take()
    doAssert got.reason.len == 0, got.reason
    doAssert got.held.shots.len == 70, $got.held.shots.len
    doAssert got.outside == 0, $got.outside

  block a_cancel_between_batches_of_the_plan:
    # 130 shots: the count names "counting" once before the plan, then again
    # before each batch of 64. The third time is after the first batch was
    # planned. Before the check, the only "counting" is the one before the
    # plan, and the job finishes done.
    var files = newSeq[int](130)
    var offs = newSeq[int64](130)
    for i in 0 ..< 130:
      files[i] = i + 1
      offs[i] = 1_000_000 + int64(i) * 4_000
    let sh = shotsInTime(logOf(files, offs).rows)
    countPhases.store(0)
    countHold.store(true)
    countGate.close()
    setJobHook(countHook)
    defer:
      countGate.open()
      countHold.store(false)
      setJobHook(nil)
    let flight = jobs.startHeldCount(addr srcSame, same.path, sh, opts, nil, "")
    let id = flight.job
    let planned = waitUntil(countPhases.load >= 3 or
      jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert planned and countPhases.load >= 3,
      "the count finished before a later batch checked for a cancel: " &
      $jobs.info(id).get.state
    doAssert jobs.cancel(id)
    countGate.open()
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
      "the count did not finish"
    doAssert jobs.info(id).get.state == jsCancelled, "the count was not cancelled: " &
      $jobs.info(id).get.state

  block a_wide_gap_receiver_gather_is_refused:
    # one receiver, a 2 s trace every 4 s: on the step, and no trace follows the one before
    let path = dir / "rec" / "wide.sgd"
    var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 1000))
    for i in 0 ..< 4:
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(i + 1)
      k.channel = 1
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000) + float64(i * 2000) * 0.002
      k.rcvLine = 1
      k.rcvPoint = 7
      var samples = newSeq[float32](1000)
      for j in 0 ..< 1000: samples[j] = float32(i * 1000 + j)
      w.writeTrace(k, samples)
    discard w.close()
    var src = openSeismic(path, keys = true)
    defer: src.close()
    let one = shotsInTime(logOf([201], [500_000'i64]).rows)
    let dest = outDir / "cut-wide.sgd"
    let got = runCut(jobs, src, path, dest, one, opts)
    let why = "No trace follows the one before it: every gap is two or more trace lengths, " &
      "so this is a time-sliced receiver gather."
    doAssert got.st == jsFailed and why in got.res.reason, got.res.reason & " / " & got.error
    doAssert not fileExists(dest)

  echo "tcutgatherjob ok"

when isMainModule:
  main()
