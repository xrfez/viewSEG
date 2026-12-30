## A SEG-D recording cut into SEG-D keeps the source's own headers: the output
## is in the source's revision (Rev 2.1 here), its extended header and channel
## set descriptor (filter and gain fields) are the source's, each trace keeps
## the vendor header blocks of the segment that holds the shot's first sample,
## with the start time in them rewritten to the slice's first sample. The
## recording is built here: six segments of 40 samples at 2 ms per component,
## one or three components, each trace with two vendor blocks (a map names
## `firstSampleTime` in the first, in GPS microseconds).
##
## Without the SEG-Y start check both jobs accepted -4000.5. Rounding a valid delay
## moved the first sample on reopening. Checking Start first hid the two-record reason.
## Seen failing with the keys path forced for every source: "output is Rev 3,
## not Rev 2.1", the extended header, the filter fields and the vendor blocks
## lost. Seen failing with the start time left as the segment's: "start time of
## trace 3 ..." with a shot spanning two segments; with the trace number left
## as the source's: "trace number of trace 4".
## With unknown delays left in keys read before planning, only the first
## segment of a stamped Rev 3 recording could be placed. The carried slice,
## SEG-Y slice, correlated slice and shot count each found one shot of three.
## With `carryRefusal` not asking whether the traces state their own shot: "The writer
## refused every shot: record 101: SubsetPatch.time: trace 0 states its own shot"; without
## its call of `check`, no cancel was raised. With the facts not asking, "own: the facts
## give 404 header bytes a record"; asking the first trace only, "second: the facts give
## 648"; asking also in a channel set that starts later than 0, "later: the facts give 0".
## With the drive not asked before those headers are read: "an output was begun" by a slice,
## and "the facts were read from a dead drive".
## Without the relative-time refusal, checkRelativeTime reported "The writer refused every
## shot". Without the facts check, "relative time was offered carried headers".
## Without the check for a fallback reason, a carried slice reported a fallback.
## With the unread mark of the vendor blocks not asked, `checkUnreadCarry` saw no error.
## With the first timing word, or the sample skew, left as the source's: "first sample of
## trace 0 reads 1000 us late".

import std/[algorithm, assertions, math, options, os, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import parseSEG/segd/[reader, writer, headers, samples, rev3]
import parseSEG/io/diskio
import processSEG/continuous/slice
import viewSEG/core/[cutcarry, cutfile, cutfolderjobs, cutgather, cutgatherjobs, filesystem, jobs,
  recordingkind, recordtime, segmentclock, shotlog, vendormaps]
from viewSEG/core/filejobs import openSession
from viewSEG/core/references import ReferenceOrigin, writeReferenceFile
from viewSEG/core/session import close, filePtr, sourceSpan
from viewSEG/core/threads import markWorkerThread
from viewSEG/core/writeest import setDriveFree
import viewSEG/view/cutwords
import utils/waiting
from parseSEG/private/readcache import dropUnpinned
when not defined(windows):
  from utils/blindreads import blindReads, seeAgain

const
  Segments = 6
  SegLen = 40
  DtUs = 2000'i64
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  Leap = 18'i64                      # GPS minus UTC in 2026
  GpsEpochUs = 315_964_800_000_000'i64
  LengthMs = 60.0                    ## thirty samples
  Window = 30
  # the first sample of each window: segment 0 whole, segments 2 and 3, segment 5
  FirstSamples = [10, 100, 200]
  Files = [101, 102, 103]
  Map = "(.nif27)\n(vendormap \"carry-test\" (version 1) (match (format segd) " &
    "(manufacturer 77))\n  (target (kind traceExt) (extension 2) (name vendorClock)\n" &
    "    (field firstSampleTime (at 1) (enc i64) (sentinel 0) (unit \"us GPS\")))\n" &
    "  (target (kind traceExt) (extension 3) (name vendorTag)\n" &
    "    (field tag (at 1) (enc u16))))\n"

var base = BaseUs ## the instant of the recording's first sample
var scriptedFree: int64

proc scripted(folder: string): int64 {.nimcall, gcsafe, raises: [].} =
  discard folder
  {.cast(gcsafe).}:
    result = scriptedFree

func gpsOf(utcUs: int64): int64 =
  utcUs - GpsEpochUs + Leap * 1_000_000

proc sampleUs(k: int): int64 =
  base + int64(k) * DtUs

func holeUs(seg, holeAfter, holeSteps: int): int64 =
  ## How far segment `seg` is shifted when a whole gap follows `holeAfter` (-1: none).
  if holeAfter >= 0 and seg > holeAfter: int64(holeSteps) * int64(SegLen) * DtUs else: 0

func value(comp, k: int): float32 =
  float32(1000 * comp + k)

proc makeRecording(path: string; comps: int; fmt = sd8058;
    missing: seq[(int, int)] = @[]; split = 0; trigger = false; csUs = 0'i64; source = 9;
    holeAfter = -1; holeSteps = 0) =
  ## Rev 2.1, one record (two with `split`: the segments from it on are the second): an
  ## extended header, a source header, one channel set with filter and gain fields set, a
  ## trace per segment and component (segment by segment), each with two vendor blocks.
  ## With `trigger`, bytes 9-16 of the second vendor block repeat the first's start time.
  ## The channel set starts `csUs` (a multiple of 2 ms) after the record's time. The source
  ## header names line and point `source`; -1: the record has no source header. Segments
  ## after `holeAfter` start `holeSteps` lengths later (a whole gap; -1: none).
  var r = SegdRecord(layout: slRev2, format: some(fmt),
    revision: SegdRevision(major: 2, minor: 1))
  r.gh1 = SegdGeneralHeader1(fileNumber: 5, formatCode: ord(fmt), year: 26,
    additionalGhBlocks: (if source < 0: 1 else: 2), julianDay: 60, manufacturerCode: 77,
    baseScanInterval16: 32,
    recordType: 8, recordLength: BcdAllF, scanTypesPerRecord: 1, channelSetsPerScanType: 1,
    extendedHeaderBlocks: 1)
  r.gh2 = some SegdGeneralHeader2(extFileNumber: 5, revisionMajor: 2, revisionMinor: 1,
    extRecordLength: uint32(2 * SegLen * Segments), blockNumber: 2)
  if source >= 0:
    r.sourceHeaders = @[SegdGeneralHeaderN(extFileNumber: 5, sourceLineNumber: float64(source),
      sourcePointNumber: float64(source), sourcePointIndex: 1, blockNumber: 3,
      sourceSetNumber: 1)]
  r.extended = newSeq[byte](32)
  for i in 0 ..< 32: r.extended[i] = byte(90 + i)
  r.scanTypes = @[SegdScanType(layout: slRev2, descriptors: @[
    SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1,
      startTime: uint16(csUs div 2000), endTime: uint16(SegLen + csUs div 2000),
      channelCount: Segments * comps - missing.len, channelType: 1, traceHeaderExtensions: 3,
      aliasFilterFreq: 200, aliasFilterSlope: 72, lowCutFreq: 3, lowCutSlope: 18,
      notch1Freq: 500, gainControl: 3, verticalStack: 1)])]
  r.traceCount = Segments * comps - missing.len
  var all, all2: seq[SegdTrace]
  var order: seq[(int, int)] = @[]
  for seg in 0 ..< Segments:
    for c in 0 ..< comps:
      if (seg, c) notin missing: order.add (seg, c)
  for (seg, c) in order:
    let second = split > 0 and seg >= split
    template list: untyped = (if second: all2 else: all)
    var t = SegdTrace(layout: slRev2, index: list.len, numSamples: SegLen)
    t.header = SegdTraceHeader(fileNumber: 5, scanTypeNumber: 1, channelSetNumber: 1,
      traceNumber: list.len + 1, traceHeaderExtensions: 3'u8)
    t.ext1 = some SegdTraceHeaderExt1(receiverLineNumber: 2000, receiverPointNumber: 100,
      receiverPointIndex: 1, samplesPerTrace: uint32(SegLen), sensorType: uint8(2 + c))
    t.extensions = newSeq[byte](64)
    for i in 0 ..< 64: t.extensions[i] = byte(31 * list.len + 3 * i + 1)
    let start = gpsOf(sampleUs(seg * SegLen) + holeUs(seg, holeAfter, holeSteps))
    for i in 0 .. 7: t.extensions[i] = byte((start shr (8 * (7 - i))) and 255)
    if trigger:
      for i in 0 .. 7: t.extensions[40 + i] = t.extensions[i]
    var v = newSeq[float64](SegLen)
    for j in 0 ..< SegLen: v[j] = float64(value(c, seg * SegLen + j))
    t.samples = newSeq[byte](dataBytes(fmt, SegLen))
    encodeSamples(fmt, v, t.samples)
    if second: all2.add t else: all.add t
  var records = @[SegdRecordData(record: r, traces: all)]
  if split > 0:
    var r2 = r
    r2.scanTypes[0].descriptors[0].channelCount = all2.len
    r2.traceCount = all2.len
    r2.gh1.fileNumber = 6
    records[0].record.scanTypes[0].descriptors[0].channelCount = all.len
    records[0].record.traceCount = all.len
    records.add SegdRecordData(record: r2, traces: all2)
  let sink = openDiskSink(path)
  try:
    let log = writeSegd(sink, SegdData(records: records))
    doAssert log.len == 0, $log
  finally:
    sink.close()

proc makeSegy(path: string; comps: int; holeAfter = -1; holeSteps = 0) =
  ## The same recording as SEG-Y (always cut from keys): the reference for the samples.
  ## The same `holeAfter` and `holeSteps` as `makeRecording`. SEG-Y keeps no line or station,
  ## so each component has its own trace code: an uncoded channel that changes reads as a
  ## shot gather.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for seg in 0 ..< Segments:
    for c in 0 ..< comps:
      var samples = newSeq[float32](SegLen)
      for j in 0 ..< SegLen: samples[j] = value(c, seg * SegLen + j)
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(seg + 1)
      k.channel = float64(c + 11)
      k.component = uint8(c + 1)
      k.traceCode = [12'i16, 14, 13][c]
      k.intervalUs = 2000
      k.t0Ms = 0
      let startUs = sampleUs(seg * SegLen) + holeUs(seg, holeAfter, holeSteps)
      k.time = float64(startUs div 1_000_000) + float64(startUs mod 1_000_000) / 1e6
      k.rcvLine = 2000
      k.rcvPoint = 100
      w.writeTrace(k, samples)
  discard w.close()

proc shotUs(i: int): int64 =
  sampleUs(FirstSamples[i]) + 123 * int64(i)

proc shotsOf(withFiles: bool): CutShots =
  var text = ""
  let roles = if withFiles: @[crFileNumber, crTime, crSourceLine, crShotPoint]
    else: @[crTime, crSourceLine, crShotPoint]
  for i in 0 ..< 3:
    if withFiles: text.add $Files[i] & ","
    text.add $shotUs(i) & "," & $(20 + i) & "," & $(30 + i) & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = roles
  m.dateTimePattern = EpochMicros
  shotsInTime(shots(parseShotLog(text, m), m).rows)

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

proc runCutOpened(jobs: Jobs; path, dest: string; shots: CutShots; opts: CutOptions;
    session: bool): Ran =
  ## The slice of the file at `path` as a `session` holds it, the window's and an agent's
  ## way (its unknown delays are already 0), or as a bare open gives it, a folder's way.
  if session:
    let s = openSession(path)
    result = runCut(jobs, s.filePtr[], path, dest, shots, opts)
    discard s.close()
  else:
    var src = openSeismic(path, keys = true)
    defer: src.close()
    result = runCut(jobs, src, path, dest, shots, opts)

proc samplesOf(f: SeismicFile; trace: int): seq[float32] =
  let x = f.readTraces(trace .. trace)
  result.setLen x.shape[1]
  for j in 0 ..< result.len: result[j] = x[0, j]

proc headerBytes(f: SeismicFile; trace: int): seq[byte] =
  let e = f.traceEntry(trace)
  f.copyBytes(e.offset, e.headerBytes)

proc check(dir: string; jobs: Jobs; comps: int; reg: VendorRegistry) =
  let tag = "c" & $comps
  let path = dir / "rec" / ("rec-" & tag & ".sgd")
  let sgy = dir / "rec" / ("rec-" & tag & ".sgy")
  makeRecording(path, comps)
  makeSegy(sgy, comps)
  var src = openSeismic(path, keys = true)
  var ref0 = openSeismic(sgy, keys = true)
  defer:
    src.close()
    ref0.close()
  let opts = initCutOptions(LengthMs)
  let sh = shotsOf(true)
  doAssert sh.shots.len == 3

  # the same plan through the keys path: a SEG-Y source
  let keysDest = dir / "out" / ("keys-" & tag & ".sgd")
  let viaKeys = runCut(jobs, ref0, sgy, keysDest, sh, opts)
  doAssert viaKeys.st == jsDone and not viaKeys.res.carried, viaKeys.error
  var keys = openSeismic(keysDest, keys = true)
  defer: keys.close()
  doAssert keys.len == 3 * comps

  let dest = dir / "out" / ("carry-" & tag & ".sgd")
  let got = runCut(jobs, src, path, dest, sh, opts)
  doAssert got.st == jsDone, got.error & " / " & got.res.reason
  doAssert got.res.ok and got.res.carried and got.res.shotsWritten == 3 and
    got.res.shotsRefused == 0, $got.res
  doAssert got.res.revision == "Rev 2.1" and got.res.startRewritten == 3 * comps and
    got.res.startMissing == 0, $got.res
  doAssert "Rev 2.1" in got.res.lines[1] and "headers carried" in got.res.lines[1],
    got.res.lines.join("|")
  doAssert got.res.recordsFromFileNumbers
  doAssert abs(got.res.expectedBytes - got.res.bytesWritten) * 100 <= 5 * got.res.bytesWritten,
    "estimate " & $got.res.expectedBytes & ", written " & $got.res.bytesWritten
  doAssert got.res.sourceFormat == 0 and "format" notin got.res.lines.join("|")
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  doAssert g.kind == skSegd and g.len == 3 * comps, "traces " & $g.len
  doAssert g.index.segdRecords.len == 3

  for s in 0 ..< 3:
    let rec = g.index.segdRecords[s]
    let from0 = src.index.segdRecords[0]
    # the source's revision, extended header and channel set (filters, gain)
    doAssert rec.layout == slRev2 and rec.revision.major == 2 and rec.revision.minor == 1,
      "output is not Rev 2.1"
    doAssert rec.extended == from0.extended, "extended header of record " & $s
    let d = rec.scanTypes[0].descriptors[0]
    let d0 = from0.scanTypes[0].descriptors[0]
    doAssert d.aliasFilterFreq == 200 and d.aliasFilterSlope == 72 and d.lowCutFreq == 3 and
      d.lowCutSlope == 18 and d.notch1Freq == 500 and d.gainControl == 3,
      "filter fields of record " & $s
    doAssert d.aliasFilterFreq == d0.aliasFilterFreq and d.channelCount == comps and
      d.channelType == d0.channelType
    # the file number and the time of the shot log
    doAssert rec.gh1.fileNumber == Files[s], "file number of record " & $s
    # the record's time is its first sample's (Rev 2 holds whole seconds)
    let firstUs = shotUs(s)
    let t = fromUnix(firstUs div 1_000_000).utc
    doAssert rec.gh1.year == t.year mod 100 and rec.gh1.julianDay == t.yearday + 1 and
      rec.gh1.hour == t.hour and rec.gh1.minute == t.minute and rec.gh1.second == t.second,
      "time of record " & $s
    doAssert g.recordField(s, "gh3.sourceLineNumber").toFloat == float64(20 + s) and
      g.recordField(s, "gh3.sourcePointNumber").toFloat == float64(30 + s),
      "source line and point of record " & $s

    let seg = FirstSamples[s] div SegLen # the segment that holds the first sample
    for c in 0 ..< comps:
      let o = s * comps + c
      let sourceTrace = seg * comps + c
      let a = g.headerBytes(o)
      let b = src.headerBytes(sourceTrace)
      doAssert a.len == b.len, "header size of trace " & $o
      # the second vendor block and THE#1 are the source's; the first has the new start
      doAssert a[52 + 32 ..< 52 + 64] == b[52 + 32 ..< 52 + 64], "vendor block 3 of trace " & $o
      doAssert a[52 + 8 ..< 52 + 32] == b[52 + 8 ..< 52 + 32], "vendor block 2 of trace " & $o
      var start = 0'i64
      for i in 0 .. 7: start = (start shl 8) or int64(a[52 + i])
      doAssert start == gpsOf(firstUs), "start time of trace " & $o & ": " & $start
      doAssert int(g.traceField(o, "trace.traceNumber").intVal) == c + 1,
        "trace number of trace " & $o
      doAssert int(g.traceField(o, "ext1.receiverPointNumber").intVal) == 100
      # Rev 2 holds the record time in whole seconds, and the reader gives that as the time
      doAssert g.traceKeys(o).time == float64(firstUs div 1_000_000), "keys time of trace " & $o
      # the samples are the keys path's, bit for bit
      let mine = samplesOf(g, o)
      let theirs = samplesOf(keys, o)
      doAssert mine.len == Window and mine == theirs, "samples of trace " & $o
      for j in 0 ..< Window:
        doAssert mine[j] == value(c, FirstSamples[s] + j), "sample " & $j & " of trace " & $o

  # the viewer's own reader: a continuous gather whose segment starts are the shots' windows
  let clock = segmentClock(g, reg)
  doAssert clock.fromHeaders and clock.leftOut == 0
  for o in 0 ..< g.len:
    doAssert clock.times[o] == toPosixSeconds(shotUs(o div comps)),
      "clock of trace " & $o

  # sequential numbers when the log has none
  let plain = runCut(jobs, src, path, dir / "out" / ("plain-" & tag & ".sgd"), shotsOf(false), opts)
  doAssert plain.st == jsDone and plain.res.carried and not plain.res.recordsFromFileNumbers
  var p = openSeismic(dir / "out" / ("plain-" & tag & ".sgd"), keys = true)
  defer: p.close()
  for s in 0 ..< 3:
    doAssert p.index.segdRecords[s].gh1.fileNumber == s + 1

  # SEG-Y output still builds its headers from keys
  var segyOpts = opts
  segyOpts.standard = csSegy
  let toSegy = runCut(jobs, src, path, dir / "out" / ("out-" & tag & ".sgy"), sh, segyOpts)
  doAssert toSegy.st == jsDone and not toSegy.res.carried, toSegy.error
  var y = openSeismic(dir / "out" / ("out-" & tag & ".sgy"), keys = true)
  defer: y.close()
  doAssert y.kind == skSegy and y.len == 3 * comps

proc namedShots(pairs: openArray[(int, int64)]): CutShots =
  ## File number and time, epoch microseconds, no header.
  var text = ""
  for (f, u) in pairs: text.add $f & "," & $u & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  shotsInTime(shots(parseShotLog(text, m), m).rows)

proc gapShots(): CutShots =
  ## Time order: a shot of 1949 (before the file), a shot three days before the recording
  ## (before its first sample), the three good shots, a shot of 2060 (past the end).
  var us = @[-631_152_000_000_000'i64 - 864_000_000_000'i64, BaseUs - 3 * 86_400_000_000'i64]
  for i in 0 ..< 3: us.add shotUs(i)
  us.add 2_840_140_800_000_000'i64
  var pairs: seq[(int, int64)] = @[]
  for i, u in us: pairs.add (200 + i, u)
  namedShots(pairs)

proc checkGapsAndRefusals(dir: string; jobs: Jobs) =
  ## A shot whose start is before the file or past its end is not written and is named, not
  ## refused: the years the writer cannot hold lie outside this recording. A shot whose start
  ## lies in a gap between segments is written, and a trace no segment reaches is dead, as the
  ## keys path writes it. Seen failing: the outside shots still written or refused
  ## ("shotsWritten 4, shotsRefused 2"). Seen failing with a start in a gap counted outside:
  ## the dead trace is missing ("shotsWritten 1").
  let comps = 3
  let path = dir / "rec" / "gaps.sgd"
  makeRecording(path, comps)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let opts = initCutOptions(LengthMs)
  let all = gapShots()
  doAssert all.shots.len == 6, "the log kept " & $all.shots.len & " shots"
  let dest = dir / "out" / "gaps.sgd"
  let got = runCut(jobs, src, path, dest, all, opts)
  doAssert got.st == jsDone, got.error & " / " & got.res.reason
  doAssert got.res.carried and got.res.shotsWritten == 3 and got.res.shotsOutside == 3 and
    got.res.shotsRefused == 0, $got.res
  doAssert got.res.outsideNamed == @["file 200", "file 201", "file 205"], $got.res.outsideNamed
  let said = got.res.lines.join("|")
  doAssert "3 shots are not written" in said and "file 200" in said and "file 201" in said and
    "file 205" in said and "not written (its record does not start inside a recording)" in said,
    said
  doAssert "refused" notin said, said
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  doAssert g.len == 3 * comps and g.index.segdRecords.len == 3, "records " &
    $g.index.segdRecords.len
  for s in 0 ..< 3:
    doAssert g.index.segdRecords[s].gh1.fileNumber == 202 + s
    for c in 0 ..< comps:
      let o = s * comps + c
      doAssert g.traceField(o, "trace.traceEdit").intVal == 0, "trace " & $o & " is dead"
      let samples = samplesOf(g, o)
      for j in 0 ..< Window:
        doAssert samples[j] == value(c, FirstSamples[s] + j), "sample " & $j & " of trace " & $o

  # the same shot, before the file, is not written on the keys path either
  let sgy = dir / "rec" / "gaps.sgy"
  makeSegy(sgy, comps)
  var ref0 = openSeismic(sgy, keys = true)
  defer: ref0.close()
  let early = namedShots([(201, BaseUs - 3 * 86_400_000_000'i64)])
  let outside = runCut(jobs, ref0, sgy, dir / "out" / "gapkeys.sgd", early, opts)
  doAssert outside.st == jsFailed and not fileExists(dir / "out" / "gapkeys.sgd"),
    outside.error & outside.res.reason
  doAssert outside.res.reason == NoShotHeld & ".", outside.res.reason

  # a start in the gap between segment 0 and segment 1: inside, and every trace is dead
  let hole = dir / "rec" / "hole.sgd"
  let holeY = dir / "rec" / "hole.sgy"
  makeRecording(hole, comps, holeAfter = 0, holeSteps = 2)
  makeSegy(holeY, comps, holeAfter = 0, holeSteps = 2)
  var holeSrc = openSeismic(hole, keys = true)
  var holeRef = openSeismic(holeY, keys = true)
  defer:
    holeSrc.close()
    holeRef.close()
  let gapUs = BaseUs + 120_000 # window [+120 ms, +180 ms), the hole is [+80 ms, +240 ms)
  let liveUs = BaseUs + 260_000 # window starts 10 samples into the shifted segment 1
  let gapCut = runCut(jobs, holeSrc, hole, dir / "out" / "hole.sgd",
    namedShots([(210, gapUs), (211, liveUs)]), opts)
  doAssert gapCut.st == jsDone and gapCut.res.carried, gapCut.error & gapCut.res.reason
  doAssert gapCut.res.shotsWritten == 2 and gapCut.res.shotsOutside == 0 and
    gapCut.res.shotsRefused == 0, $gapCut.res
  var hg = openSeismic(dir / "out" / "hole.sgd", keys = true)
  defer: hg.close()
  doAssert hg.index.segdRecords.len == 2
  doAssert hg.index.segdRecords[0].gh1.fileNumber == 210
  doAssert hg.index.segdRecords[1].gh1.fileNumber == 211
  let viaKeys = runCut(jobs, holeRef, holeY, dir / "out" / "holekeys.sgd",
    namedShots([(210, gapUs)]), opts)
  doAssert viaKeys.st == jsDone and not viaKeys.res.carried, viaKeys.error & viaKeys.res.reason
  var k = openSeismic(dir / "out" / "holekeys.sgd", keys = true)
  defer: k.close()
  for c in 0 ..< comps:
    let dead = hg.traceField(c, "trace.traceEdit").intVal
    doAssert dead == 1 and dead == k.traceField(c, "trace.traceEdit").intVal,
      "trace edit of gap trace " & $c & " is " & $dead
    doAssert hg.traceKeys(c).status == tsDead
    for v in samplesOf(hg, c): doAssert v == 0'f32
  for c in 0 ..< comps:
    let o = comps + c
    doAssert hg.traceField(o, "trace.traceEdit").intVal == 0, "trace " & $o & " is dead"
    let samples = samplesOf(hg, o)
    for j in 0 ..< Window:
      doAssert samples[j] == value(c, SegLen + 10 + j), "sample " & $j & " of trace " & $o

proc checkSourceFormat(dir: string; jobs: Jobs) =
  ## A source in 24-bit integers: the output's samples are 32-bit floats, and it says so.
  let path = dir / "rec" / "int.sgd"
  makeRecording(path, 1, sd8036)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "int.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried and got.res.sourceFormat == 8036, $got.res
  doAssert "format 8036" in got.res.lines.join("|") and
    "32-bit floats" in got.res.lines.join("|"), got.res.lines.join("|")
  var g = openSeismic(dir / "out" / "int.sgd", keys = true)
  defer: g.close()
  for s in 0 ..< 3:
    let x = samplesOf(g, s)
    for j in 0 ..< Window: doAssert x[j] == value(0, FirstSamples[s] + j)

proc blockOf(t: uint8): seq[byte] =
  result = newSeq[byte](32)
  result[31] = t

proc put64(b: var seq[byte]; at: int; v: int64) =
  for i in 0 .. 7: b[at + i] = byte((v shr (8 * (7 - i))) and 255)

proc get64(b: openArray[byte]; at: int): int64 =
  for i in 0 .. 7: result = (result shl 8) or int64(b[at + i])

proc makeRev3(path: string; comps: int; csUs = 0'i64; place = false; secondSetUs = -1'i64;
    componentNumbers = false; shotUs = 0'i64; infoType = 0x20'u8; wordMs = 0.0;
    skew = 0'u8; relative = false; differentShots = false) =
  ## Rev 3.0, one record, a trace per segment and component with a Timestamp block (0x42) and
  ## a vendor block (0xB0) holding the segment's start in GPS microseconds; the channel set
  ## starts `csUs` after the record's time zero. With `place`, each trace has a vibrator
  ## Source Description block (0x15) and a Position block (0x50-0x52) before those two.
  ## With `secondSetUs`, two components, the second in a channel set of its own that starts
  ## `secondSetUs` after time zero (the traces set by set). With `componentNumbers`, a
  ## trace's number is its component's, so the keys alone tell the receivers apart. With
  ## `shotUs`, every trace states that shot's time (UTC microseconds) in an Additional Source
  ## Info block of type `infoType` after its Timestamp and vendor blocks. `wordMs` and
  ## `skew` are every trace's first timing word and sample skew. With `relative`,
  ## only the vendor block supplies absolute time. With `differentShots`, the source
  ## time differs by segment.
  let sets = if secondSetUs >= 0: 2 else: 1
  let extensions = 3 + (if place: 4 else: 0) + (if shotUs != 0: 1 else: 0)
  let fmt = sd8058
  var r = SegdRecord(layout: slRev3, format: some(fmt), revision: SegdRevision(major: 3, minor: 0))
  r.generalBlocks.add blockOf(0x11)
  r.gh1 = SegdGeneralHeader1(fileNumber: 7, formatCode: ord(fmt), year: 16,
    additionalGhBlocks: 3, julianDay: 366, manufacturerCode: 77, baseScanInterval16: 32,
    recordType: 8, recordLength: BcdAllF, scanTypesPerRecord: 1, channelSetsPerScanType: sets,
    extendedHeaderBlocks: 1)
  let endUs = int32(DtUs * (SegLen - 1))
  r.gh2Rev3 = SegdGeneralHeader2Rev3(extFileNumber: 7, revisionMajor: 3,
    extRecordLength: uint32(endUs), blockType: 2)
  let timeZero = if relative: 0'i64 else: utcUsToGpsUs(sampleUs(0)) - csUs
  r.gh3 = SegdGeneralHeader3(timeZero: timeZero, relativeTimeMode: uint8(relative),
    blockType: 3)
  r.extended = newSeq[byte](32)
  for i in 0 ..< 32: r.extended[i] = byte(90 + i)
  r.scanTypes = @[SegdScanType(layout: slRev3)]
  for n in 1 .. sets:
    let start = if n == 1: csUs else: secondSetUs
    r.scanTypes[0].descriptorsRev3.add SegdChannelSetDescriptorRev3(scanTypeNumber: 1,
      channelSetNumber: uint16(n), channelType: 0x10, startTime: int32(start),
      endTime: endUs + int32(start), numSamples: SegLen, descaleMultiplier: 1.0,
      channelsInSet: uint32(Segments * comps div sets), samplingInterval: uint32(DtUs),
      traceHeaderExtensions: uint8(extensions), verticalStack: 1, blockType1: 0x30,
      blockType2: 0x31, blockType3: 0x32)
  var order: seq[(int, int)] = @[]
  for seg in 0 ..< Segments:
    for c in 0 ..< comps: order.add (seg, c)
  if sets == 2: order.sort do (a, b: (int, int)) -> int: cmp(a[1], b[1])
  var all: seq[SegdTrace]
  for (seg, c) in order:
    block:
      var t = SegdTrace(layout: slRev3, index: all.len, numSamples: SegLen)
      t.header = SegdTraceHeader(fileNumber: 7, scanTypeNumber: 1,
        channelSetNumber: (if sets == 2: c + 1 else: 1),
        traceNumber: (if componentNumbers: c + 1 else: all.len + 1),
        traceHeaderExtensions: uint8(extensions), firstTimingWord: wordMs, sampleSkew: skew)
      t.ext1Rev3 = some SegdTraceHeaderExt1Rev3(receiverLineNumber: 100,
        receiverPointNumber: 101, receiverPointIndex: 1, numSamples: SegLen,
        sensorType: uint8(2 + c), blockType: 0x40)
      let start = utcUsToGpsUs(sampleUs(seg * SegLen))
      var ts = blockOf(0x42)
      ts.put64(0, if relative: int64(seg * SegLen) * DtUs else: start)
      var vendor = blockOf(0xB0)
      vendor.put64(0, start)
      for i in 8 .. 30: vendor[i] = byte(31 * all.len + 3 * i + 1)
      t.extensions = ts & vendor
      if shotUs != 0:
        var info = blockOf(infoType)
        let sourceUs = if differentShots: shotUs + int64(seg * SegLen) * DtUs else: shotUs
        info.put64(0, utcUsToGpsUs(sourceUs))
        t.extensions.add info
      if place:
        t.extensions = blockOf(0x15) & blockOf(0x50) & blockOf(0x51) & blockOf(0x52) &
          t.extensions
      var v = newSeq[float64](SegLen)
      for j in 0 ..< SegLen: v[j] = float64(value(c, seg * SegLen + j))
      t.samples = newSeq[byte](dataBytes(fmt, SegLen))
      encodeSamples(fmt, v, t.samples)
      all.add t
  computeRev3Sizes(r, all)
  r.traceCount = all.len
  let sink = openDiskSink(path)
  try:
    let log = writeSegd(sink, SegdData(records: @[SegdRecordData(record: r, traces: all)]))
    doAssert log.len == 0, $log
  finally:
    sink.close()

const
  Rev3Map = "(.nif27)\n(vendormap \"carry-test3\" (version 1) (match (format segd) " &
    "(rev 3.0 3.1) (manufacturer 77))\n  (target (kind block) (type 0xB0) " &
    "(where traceHeader) (name vendorClock)\n    (field firstSampleTime (at 1) (enc i64) " &
    "(sentinel 0) (unit \"us GPS\"))))\n"

func rev2Map(trigger: string; enc = "i64"; maker = 77): string =
  ## The Rev 2 map of manufacturer `maker` with a `triggerTime` field (encoding `enc`) in
  ## the second block, in unit `trigger` ("none": a field without a unit; "": no field).
  result = "(.nif27)\n(vendormap \"carry-test" & $maker & "\" (version 1) (match (format segd) " &
    "(rev 2.0 2.1) (manufacturer " & $maker & "))\n  (target (kind traceExt) (extension 2) " &
    "(name vendorClock)\n    (field firstSampleTime (at 1) (enc i64) (sentinel 0) " &
    "(unit \"us GPS\")))\n  (target (kind traceExt) (extension 3) (name vendorTag)\n" &
    "    (field tag (at 1) (enc u16))"
  if trigger == "none":
    result.add "\n    (field triggerTime (at 9) (enc " & enc & ") (sentinel 0))"
  elif trigger.len > 0:
    result.add "\n    (field triggerTime (at 9) (enc " & enc & ") (sentinel 0) (unit \"" & trigger &
      "\"))"
  result.add "))\n"

proc publishMaps(dir: string; texts: openArray[string]): VendorRegistry =
  let folder = dir / ("maps" & $texts.len & $texts[0].len & $texts[^1].len)
  removeDir(folder)
  createDir(folder)
  for i, t in texts: writeFile(folder / ("m" & $i & ".nif"), t)
  let load = loadVendorFolders(@[VendorFolder(dir: folder, origin: voProject)])
  doAssert load.registry.maps.len == texts.len, $load.problems
  publishVendors(load.registry)
  load.registry

proc checkRev2SourcePlace(dir: string; jobs: Jobs) =
  ## Rev 2: a record without a source header has no place for the log's source line and
  ## point, and says so; a log without them keeps the record's own and says so, unless the
  ## record's own are 0. Seen failing with either sentence never made ("nogh3: ..."), and
  ## with the record's own line and point not looked at ("zero: ...").
  base = BaseUs
  discard publishMaps(dir, [rev2Map("")])
  var timesOnly = ""
  for i in 0 ..< 3: timesOnly.add $Files[i] & "," & $shotUs(i) & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  let bare = shotsInTime(shots(parseShotLog(timesOnly, m), m).rows)
  const
    NoPlace = "The recording has no source header block: the shot log's source line and " &
      "point have no place in the output."
    Keeps = "The shot log has no source line or point: the records keep the recording's own."
  for (name, source, sh, noPlace, keeps) in [("nogh3", -1, shotsOf(true), true, false),
      ("own", 9, bare, false, true), ("zero", 0, bare, false, false)]:
    let path = dir / "rec" / ("src2-" & name & ".sgd")
    makeRecording(path, 1, source = source)
    var src = openSeismic(path, keys = true)
    defer: src.close()
    let got = runCut(jobs, src, path, dir / "out" / ("src2-" & name & ".sgd"), sh,
      initCutOptions(LengthMs))
    doAssert got.st == jsDone and got.res.carried and got.res.shotsWritten == 3,
      name & ": " & got.error & got.res.reason
    let said = got.res.lines.join("|")
    doAssert (NoPlace in said) == noPlace and (Keeps in said) == keeps, name & ": " & said

proc checkRoundedFormat(dir: string; jobs: Jobs) =
  ## A source in a format whose values a 32-bit float may not hold exactly (32-bit IBM
  ## floating point, 8048): the result says values may be rounded. Seen failing with 8048
  ## among the exact formats.
  let path = dir / "rec" / "ibm.sgd"
  makeRecording(path, 1, sd8048)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "ibm.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried and got.res.sourceFormat == 8048, $got.res
  let said = got.res.lines.join("|")
  doAssert "format 8048" in said and "values beyond 24 bits of precision are rounded" in said,
    said

proc checkRev2Time(dir: string; jobs: Jobs; csUs = 0'i64) =
  ## The first sample on a whole second: a Rev 2 record holds whole seconds, and the
  ## reader gives the first sample's time exactly. With a channel set that starts
  ## 4 ms after time zero, the record's time is 4 ms before the first sample, so the
  ## second before it: seen failing "1.0 s late" with the record's time the first sample's.
  base = BaseUs - 20_000
  defer: base = BaseUs
  let reg = publishMaps(dir, [rev2Map("")])
  let path = dir / "rec" / ("t2cs" & $csUs & ".sgd")
  makeRecording(path, 1, csUs = csUs)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  var text = "101," & $BaseUs & "\n" # sample 10
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  let sh = shotsInTime(shots(parseShotLog(text, m), m).rows)
  let dest = dir / "out" / ("t2cs" & $csUs & ".sgd")
  let got = runCut(jobs, src, path, dest, sh, initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
  doAssert "The headers were built" notin got.res.lines[0], "a carried slice reported a fallback"
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  let want = if csUs == 0: float64(BaseUs div 1_000_000) else: float64(BaseUs div 1_000_000 - 1)
  doAssert g.traceKeys(0).time == want,
    "record time of trace 0 is " & $(g.traceKeys(0).time - want) & " s late"
  doAssert g.traceKeys(0).t0Ms == float64(csUs) / 1000
  let x = samplesOf(g, 0)
  for j in 0 ..< Window: doAssert x[j] == value(0, 10 + j), "sample " & $j & " is " & $x[j]

proc checkRev3(dir: string; jobs: Jobs; comps: int; origin: int64; csUs = 0'i64) =
  ## Rev 3: the Timestamp block, the vendor start and General Header #3's time zero equal
  ## the slice's first sample to the microsecond, also across a GPS leap second (origin
  ## 2016-12-31 23:59:59.8 UTC). With a channel set that starts `csUs` after time zero, the
  ## Timestamp is still the first sample's: seen failing 4000 us off with the Timestamp
  ## override never sent (the writer's own patch adds the set's start to the record's time),
  ## and the samples are the first sample's: seen failing two samples early ("sample 0 of
  ## trace 0 is 8.0") with the headers' first-sample times taken as the traces' time zero;
  ## General Header #3's time zero plus the set's start is the first sample: seen failing
  ## "4000 us off" with the record's time set to the first sample's.
  base = origin
  defer: base = BaseUs
  let reg = publishMaps(dir, [rev2Map(""), Rev3Map])
  let tag = "r3c" & $comps & "o" & $(origin div 100_000_000_000_000) & "cs" & $csUs
  let path = dir / "rec" / (tag & ".sgd")
  makeRev3(path, comps, csUs)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  var text = ""
  for i in 0 ..< 3:
    text.add $(100 + i) & "," & $shotUs(i) & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  let sh = shotsInTime(shots(parseShotLog(text, m), m).rows)
  let dest = dir / "out" / (tag & ".sgd")
  let got = runCut(jobs, src, path, dest, sh, initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
  doAssert got.res.startRewritten == 3 * comps and got.res.startMissing == 0, $got.res
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  doAssert g.len == 3 * comps
  for s in 0 ..< 3:
    let firstUs = sampleUs(FirstSamples[s]) + 123 * int64(s)
    doAssert g.index.segdRecords[s].gh3.timeZero + csUs == utcUsToGpsUs(firstUs),
      "time zero of record " & $s & " plus the set's start is " &
      $(g.index.segdRecords[s].gh3.timeZero + csUs - utcUsToGpsUs(firstUs)) & " us off"
    for c in 0 ..< comps:
      let o = s * comps + c
      let a = g.headerBytes(o)
      doAssert a.get64(a.len - 64) == utcUsToGpsUs(firstUs),
        "timestamp of trace " & $o & " is " & $(a.get64(a.len - 64) - utcUsToGpsUs(firstUs)) &
        " us off"
      doAssert a.get64(a.len - 32) == utcUsToGpsUs(firstUs), "vendor start of trace " & $o
      doAssert g.traceKeys(o).time == toPosixSeconds(firstUs), "keys time of trace " & $o
      for j in 0 ..< Window:
        doAssert samplesOf(g, o)[j] == value(c, FirstSamples[s] + j),
          "sample " & $j & " of trace " & $o & " is " & $samplesOf(g, o)[j]
  let clock = segmentClock(g, reg)
  doAssert clock.fromHeaders and clock.leftOut == 0
  for o in 0 ..< g.len:
    doAssert clock.times[o] == toPosixSeconds(sampleUs(FirstSamples[o div comps]) +
      123 * int64(o div comps))

proc checkStarts(dir: string; jobs: Jobs) =
  ## The shot is at 0 ms in the sliced file, opened as the plot opens it, for a start before,
  ## at and after the shot: a Rev 3, a Rev 2 and a SEG-Y recording into both formats, from the
  ## file as a window or an agent holds it and from its folder. A SEG-D slice copies the
  ## recording's headers only for a start of 0, and says why it does not for another.
  ## Seen failing with the headers copied whatever the start: "rev3 into .sgd, start -200.0,
  ## file: the shot is drawn at 200.0 ms".
  const LongMs = 300.0 # holds the shot of a start 200 ms before it
  base = BaseUs
  discard publishMaps(dir, [rev2Map(""), Rev3Map])
  for source in ["rev3", "rev2", "segy"]:
    let folder = dir / "rec" / ("starts-" & source)
    createDir(folder / "in")
    let path = folder / "in" / ("rec" & (if source == "segy": ".sgy" else: ".sgd"))
    case source
    of "rev3": makeRev3(path, 1)
    of "rev2": makeRecording(path, 1)
    else: makeSegy(path, 1)
    block refusedStart:
      const Why = "A SEG-Y header cannot state a start of -4000.5 ms; the nearest it can is " &
        "-4001 ms."
      let opts = initCutOptions(LongMs, -4000.5, standard = csSegy)
      let log = @[Shot(timeUtcUs: some(sampleUs(10) + 4_000_500))]
      let outDir = folder / "refused"
      createDir(outDir)
      let dest = outDir / "one.sgy"
      let got = runCutOpened(jobs, path, dest, shotsInTime(log), opts, session = true)
      var flight = jobs.startFolder(FolderPlan(folder: folder / "in", destFolder: outDir,
        rows: log, opts: opts, cacheDir: dir / "cache", write: true), KnownFacts())
      doAssert waitUntil(flight.over(jobs))
      let (res, _) = flight.take()
      doAssert res.files.len == 1
      doAssert got.res.reason == Why and res.files[0].skip == Why,
        "wrong -4000.5 refusal, file: " & got.res.reason & ", folder: " & res.files[0].skip
      doAssert got.st == jsFailed and not fileExists(dest) and res.countWritten == 0
    for standard in CutStandard:
      var starts = @[-200.0, 0.0, 200.0]
      for sign in [-1.0, 1.0]:
        for ms in [32.766, 32.767, 32.77, 327.66, 327.67, 327.7, 3276.6, 3276.7, 3277.0,
            32766.0, 32767.0, 32770.0, 327660.0, 327670.0, 327700.0]:
          starts.add sign * ms
      if standard == csSegdRev3:
        starts.add [-4000.5, -40005.0, -200.345]
      for startMs in starts:
        let opts = initCutOptions(LongMs, startMs, standard = standard)
        var text = ""
        for i in 0 ..< 3:
          text.add $Files[i] & "," &
            $(sampleUs(FirstSamples[i]) - int64(round(startMs * 1000))) & "\n"
        var m = initShotLogMap()
        m.hasHeader = false
        m.roles = @[crFileNumber, crTime]
        m.dateTimePattern = EpochMicros
        let log = shots(parseShotLog(text, m), m).rows
        for wholeFolder in [false, true]:
          let name = source & " into " & standardExt(standard) & ", start " & $startMs &
            (if wholeFolder: ", folder" else: ", file")
          let outDir = folder / ("out" & standardExt(standard) & $startMs & $wholeFolder)
          createDir(outDir)
          var dest = outDir / ("rec" & standardExt(standard))
          var said = ""
          if wholeFolder:
            var flight = jobs.startFolder(FolderPlan(folder: folder / "in", destFolder: outDir,
              rows: log, opts: opts, cacheDir: dir / "cache", write: true), KnownFacts())
            doAssert waitUntil(flight.over(jobs)), name & " did not finish"
            let (res, _) = flight.take()
            doAssert res.files.len == 1, name & ": " & $res.files
            doAssert res.files[0].written, name & ": " & $res.files
            dest = res.files[0].dest
            said = res.files[0].line
          else:
            let got = runCutOpened(jobs, path, dest, shotsInTime(log), opts, session = true)
            doAssert got.st == jsDone, name & ": " & got.error & got.res.reason
            said = got.res.lines[0]
          let s = openSession(dest)
          defer: discard s.close()
          doAssert s.filePtr[].len == 3, name & " has " & $s.filePtr[].len & " traces"
          for o in 0 ..< 3:
            let fromMs = s.sourceSpan(o).a # where the plot draws the first sample
            doAssert abs(fromMs - startMs) < 1e-6, name & ": the shot is drawn at " &
              $(fromMs - startMs) & " ms"
            let x = samplesOf(s.filePtr[], o)
            for j in 0 ..< x.len:
              let k = FirstSamples[o] + j
              doAssert x[j] == (if k < Segments * SegLen: value(0, k) else: 0'f32),
                name & ": sample " & $j & " of trace " & $o & " is " & $x[j]
          let segdBoth = source != "segy" and standard == csSegdRev3
          doAssert ("the copied headers cannot state a start other than the shot" in said) ==
            (segdBoth and startMs != 0), name & ": " & said
          if segdBoth:
            let revision = s.filePtr[].index.segdRecords[0].revision
            doAssert (revision.major == 2) == (source == "rev2" and startMs == 0),
              name & " is Rev " & $revision.major

proc checkTimingWord(dir: string; jobs: Jobs; wordMs: float64; skew: uint8) =
  ## A Rev 3 recording whose traces have a first timing word or a sample skew: a reader adds
  ## both to the Timestamp, which holds the slice's first sample, so the slice has them at 0
  ## and its first sample reads back at that instant, with a known delay.
  base = BaseUs
  discard publishMaps(dir, [Rev3Map])
  let name = "word-" & $wordMs & "-" & $skew
  let path = dir / "rec" / (name & ".sgd")
  makeRev3(path, 1, wordMs = wordMs, skew = skew)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  doAssert src.traceKeys(0).firstSampleUs == some(sampleUs(0) + 1000),
    name & ": the source's first sample is not 1 ms after its Timestamp"
  let dest = dir / "out" / (name & ".sgd")
  let got = runCut(jobs, src, path, dest, shotsOf(true), initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried and got.res.shotsWritten == 3, $got.res
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  for o in 0 ..< 3:
    let k = g.traceKeys(o)
    let firstUs = shotUs(o)
    doAssert k.firstSampleUs == some(firstUs), name & ": first sample of trace " & $o &
      " reads " & $(k.firstSampleUs.get(0) - firstUs) & " us late"
    doAssert k.t0Ms == 0, name & ": delay of trace " & $o & " is " & $k.t0Ms
    doAssert samplesOf(g, o)[0] == value(0, FirstSamples[o]), name

proc checkMixedStarts(dir: string; jobs: Jobs) =
  ## Two components in channel sets that start 0 and 4 ms after time zero: the record's
  ## time is the first sample's less the earlier start, each trace's Timestamp is its own
  ## first sample's, the samples are the first sample's, and the result says the starts
  ## differ. Seen failing with the Timestamp override never sent ("timestamp of trace 1 is
  ## 4000 us off").
  base = BaseUs
  discard publishMaps(dir, [rev2Map(""), Rev3Map])
  let path = dir / "rec" / "mixed.sgd"
  makeRev3(path, 2, secondSetUs = 4000)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "mixed.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried and got.res.shotsWritten == 3, $got.res
  let said = got.res.lines.join("|")
  doAssert "The channel sets' start times differ" in said and "time stamp" in said, said
  var g = openSeismic(dir / "out" / "mixed.sgd", keys = true)
  defer: g.close()
  doAssert g.len == 6
  for s in 0 ..< 3:
    let firstUs = shotUs(s)
    doAssert g.index.segdRecords[s].gh3.timeZero == utcUsToGpsUs(firstUs),
      "time zero of record " & $s
    for o in 2 * s ..< 2 * s + 2:
      let c = int(g.traceField(o, "ext1.sensorType").intVal) - 2
      let a = g.headerBytes(o)
      doAssert a.get64(a.len - 64) == utcUsToGpsUs(firstUs), "timestamp of trace " & $o &
        " is " & $(a.get64(a.len - 64) - utcUsToGpsUs(firstUs)) & " us off"
      let x = samplesOf(g, o)
      for j in 0 ..< Window:
        doAssert x[j] == value(c, FirstSamples[s] + j), "sample " & $j & " of trace " & $o &
          " is " & $x[j]

proc checkTimestampKeys(dir: string; jobs: Jobs; csUs: int64; standard: CutStandard;
    sweepPath = ""; session = false) =
  ## A Rev 3 recording timed by its Timestamp blocks alone (no map names a start time), its
  ## channel set starting at zero or 4 ms after time zero. The Timestamp places every
  ## segment, even when the shot-relative delay is unknown. With a known 4 ms delay, using
  ## the Timestamp as time zero instead gives "sample 0 of trace 0 is 8.0".
  base = BaseUs
  publishVendors(VendorRegistry())
  let name = "tskeys-" & $csUs & "-" & $(sweepPath.len > 0) & $session &
    standardExt(standard)
  let path = dir / "rec" / (name & ".sgd")
  makeRev3(path, 1, csUs = csUs, componentNumbers = true)
  let correlating = sweepPath.len > 0
  var opts = initCutOptions(LengthMs, standard = standard)
  opts.sweepPath = sweepPath
  if correlating: opts.sweepName = "test sweep"
  let dest = dir / "out" / name
  let got = runCutOpened(jobs, path, dest, shotsOf(true), opts, session)
  doAssert got.st == jsDone, name & ": " & got.error & got.res.reason
  doAssert got.res.shotsWritten == 3 and got.res.shotsOutside == 0,
    name & " wrote " & $got.res.shotsWritten & " shots and found " & $got.res.shotsOutside &
    " outside"
  doAssert got.res.carried == (standard == csSegdRev3 and not correlating)
  doAssert not got.res.segmentsFromHeaders
  if correlating:
    doAssert got.res.correlatedWith == "test sweep" and got.res.samples == Window - 2
  else:
    var g = openSeismic(dest, keys = true)
    defer: g.close()
    for o in 0 ..< 3:
      let x = samplesOf(g, o)
      for j in 0 ..< Window:
        doAssert x[j] == value(0, FirstSamples[o] + j), name & ": sample " & $j & " of trace " &
          $o & " is " & $x[j]

proc makeFromKeys(path: string) =
  ## The recording of one component written from its keys, in one Rev 3 record: each segment
  ## at its own time, 500 ms after the shot its trace states.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: float64(DtUs),
    numSamples: SegLen))
  for seg in 0 ..< Segments:
    let us = sampleUs(seg * SegLen)
    var k = initTraceKeys()
    k.status = tsLive
    k.record = 7
    k.channel = float64(seg + 1)
    k.rcvLine = 100
    k.rcvPoint = 101
    k.intervalUs = float64(DtUs)
    k.time = toPosixSeconds(us)
    k.noteRecordedTime(toFirstSample, us)
    k.t0Ms = 500
    var samples = newSeq[float32](SegLen)
    for j in 0 ..< SegLen: samples[j] = value(0, seg * SegLen + j)
    w.writeTrace(k, samples, channelType = sctSeismic)
  discard w.close()

type OwnShotWay = enum
  ## How a recording whose traces state their own shot reaches the slice.
  byFile, bySession, byFolder

proc checkOwnShotOutput(dest, name: string) =
  ## Three records, the shots' times, the first samples' times and the samples.
  var g = openSeismic(dest, keys = true)
  defer: g.close()
  doAssert g.len == 3, name & " holds " & $g.len & " traces"
  for o in 0 ..< 3:
    let k = g.traceKeys(o)
    doAssert k.timeZeroOfRecord(g.kind) == some(shotUs(o)), name & ": shot time of trace " &
      $o & " is " & $k.timeZeroOfRecord(g.kind)
    doAssert k.firstSampleUs == some(shotUs(o)),
      name & ": first sample of trace " & $o & " is at " & $k.firstSampleUs
    let x = samplesOf(g, o)
    doAssert x.len == Window
    for j in 0 ..< Window:
      doAssert x[j] == value(0, FirstSamples[o] + j), name & ": sample " & $j & " of trace " &
        $o & " is " & $x[j]

proc checkOwnShot(dir: string; jobs: Jobs; fromKeys, mapped: bool; infoType: uint8;
    way: OwnShotWay; standard: CutStandard) =
  ## A Rev 3 recording whose traces state their own shot (a Timestamp and Additional Source
  ## Info, in a channel set that starts at 0): the writer cannot give such a trace the
  ## slice's record time, so the headers are built from the options, every shot is written
  ## and the result says why.
  base = BaseUs
  if mapped: discard publishMaps(dir, [Rev3Map])
  else: publishVendors(VendorRegistry())
  let name = "own-" & $fromKeys & "-" & $mapped & "-" & $infoType & "-" & $way
  let folder = dir / "rec" / name
  createDir(folder / "out")
  createDir(folder / "in")
  let path = folder / "in" / "own.sgd"
  if fromKeys: makeFromKeys(path)
  else: makeRev3(path, 1, componentNumbers = true, shotUs = sampleUs(0) - 500_000,
    infoType = infoType, differentShots = true)
  let opts = initCutOptions(LengthMs, standard = standard)
  if way == byFolder:
    var text = ""
    for i in 0 ..< 3: text.add $Files[i] & "," & $shotUs(i) & "\n"
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime]
    m.dateTimePattern = EpochMicros
    var flight = jobs.startFolder(FolderPlan(folder: folder / "in",
      destFolder: folder / "out", rows: shots(parseShotLog(text, m), m).rows, opts: opts,
      cacheDir: dir / "cache", write: true), KnownFacts())
    doAssert waitUntil(flight.over(jobs)), "the folder job did not finish"
    let (res, _) = flight.take()
    doAssert res.files.len == 1 and res.files[0].written and res.files[0].shotsWritten == 3,
      name & ": " & $res.files & res.reason
    checkOwnShotOutput(res.files[0].dest, name & standardExt(standard))
  else:
    let dest = folder / "out" / ("own" & standardExt(standard))
    let got = runCutOpened(jobs, path, dest, shotsOf(true), opts, way == bySession)
    doAssert got.st == jsDone, name & ": " & got.error & got.res.reason
    doAssert got.res.shotsWritten == 3 and got.res.shotsRefused == 0 and not got.res.carried,
      name & ": " & $got.res
    let said = got.res.lines.join("|")
    doAssert (standard == csSegdRev3) == ("The headers were built from the options, not " &
      "carried from the source: the recording's traces state their own shot's time" in said),
      name & ": " & said
    checkOwnShotOutput(dest, name & standardExt(standard))

proc checkRelativeTime(dir: string; jobs: Jobs; way: OwnShotWay) =
  base = BaseUs
  discard publishMaps(dir, [Rev3Map])
  let folder = dir / "rec" / ("relative-" & $way)
  createDir(folder / "in")
  createDir(folder / "out")
  let path = folder / "in" / "relative.sgd"
  makeRev3(path, 1, componentNumbers = true, relative = true)
  let opts = initCutOptions(LengthMs)
  if way == byFolder:
    var text = ""
    for i in 0..<3: text.add $Files[i] & "," & $shotUs(i) & "\n"
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime]
    m.dateTimePattern = EpochMicros
    var flight = jobs.startFolder(FolderPlan(folder: folder / "in",
      destFolder: folder / "out", rows: shots(parseShotLog(text, m), m).rows, opts: opts,
      cacheDir: dir / "cache", write: true), KnownFacts())
    doAssert waitUntil(flight.over(jobs)), "the relative-time folder job did not finish"
    let (res, _) = flight.take()
    doAssert res.files.len == 1 and res.files[0].written and res.files[0].shotsWritten == 3,
      $res.files & res.reason
    doAssert "the record is in relative time" in res.files[0].line, res.files[0].line
    checkOwnShotOutput(res.files[0].dest, $way)
  else:
    let dest = folder / "out" / "relative.sgd"
    let got = runCutOpened(jobs, path, dest, shotsOf(true), opts, way == bySession)
    doAssert got.st == jsDone, got.error & got.res.reason
    doAssert got.res.shotsWritten == 3 and got.res.shotsRefused == 0 and not got.res.carried,
      $got.res
    let said = got.res.lines.join("|")
    doAssert "the record is in relative time" in said, said
    checkOwnShotOutput(dest, $way)
  var file = openSeismic(path)
  defer: file.close()
  doAssert carryHeaderBytes(file, 1) == 0, "relative time was offered carried headers"

proc checkOwnShotStop(dir: string) =
  ## Reading the headers for it asks `check`, so a cancel stops it.
  let path = dir / "rec" / "own-stop.sgd"
  makeRev3(path, 1, componentNumbers = true)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let recording = planRecording(addr src, path, float64(DtUs) / 1000, VendorRegistry())
  let plan = planSlices(recording.streams, shotsOf(true).shots,
    SliceWindow(lengthMs: LengthMs), soShotRecords, saNearest)
  let rows = carryRows(plan)
  doAssert carryRefusal(src, plan, rows).len == 0
  doAssertRaises(JobCancelledError):
    discard carryRefusal(src, plan, rows, proc () {.gcsafe.} =
      raise newException(JobCancelledError, "stop"))

proc failingRead(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The recording `own-drive.sgd` on a drive that does not answer.
  if op in {foMapped, foHeaders} and path.extractFilename == "own-drive.sgd":
    raise newException(OSError, "Input/output error")

proc checkOwnShotDrive(dir: string; jobs: Jobs) =
  ## The headers are read through the file system's check: a drive that fails ends the slice
  ## before an output is begun, and ends the facts' job.
  publishVendors(VendorRegistry())
  let path = dir / "rec" / "own-drive.sgd"
  makeRev3(path, 1, componentNumbers = true, shotUs = BaseUs - 500_000)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  setFsHook(failingRead)
  defer: setFsHook(nil)
  let got = runCut(jobs, src, path, dir / "out" / "own-drive.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsFailed and "Reading the recording failed" in got.res.reason,
    got.res.reason
  doAssert "partial file" notin got.res.reason, "an output was begun: " & got.res.reason
  let sink = RecordingSink()
  let id = jobs.submit(JobSpec(title: "facts", lane: jlBackground, reads: @[path]),
    recordingFactsWork(addr src, path, float64(DtUs) / 1000, currentVendors(), addr sink[]))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed} and not jobs.workingOn(id))
  doAssert jobs.info(id).get.state == jsFailed, "the facts were read from a dead drive"

proc checkOwnShotFacts(dir: string; jobs: Jobs) =
  ## The window's facts say the headers of such a recording are not carried, also when its
  ## first channel set starts later than 0 and only the second states a shot; a set that
  ## starts later is carried, as is a recording without the block.
  publishVendors(VendorRegistry())
  for (name, csUs, secondUs, shotUs, carried) in [("none", 0, -1, 0'i64, true),
      ("own", 0, -1, BaseUs - 500_000, false), ("later", 4000, -1, BaseUs - 500_000, true),
      ("second", 4000, 0, BaseUs - 500_000, false)]:
    let path = dir / "rec" / ("facts-" & name & ".sgd")
    makeRev3(path, (if secondUs >= 0: 2 else: 1), csUs = int64(csUs),
      secondSetUs = int64(secondUs), componentNumbers = true, shotUs = shotUs)
    let s = openSession(path)
    let sink = RecordingSink()
    let id = jobs.submit(JobSpec(title: "facts", lane: jlBackground, reads: @[path]),
      recordingFactsWork(s.filePtr, path, float64(DtUs) / 1000, currentVendors(),
        addr sink[]))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed} and not jobs.workingOn(id))
    doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
    doAssert (sink.facts.carryHeaderBytes > 0) == carried, name & ": the facts give " &
      $sink.facts.carryHeaderBytes & " header bytes a record"
    discard s.close()

proc checkTimestampCount(dir: string; jobs: Jobs) =
  let path = dir / "rec" / "ts-count.sgd"
  makeRev3(path, 1)
  discard publishMaps(dir, [Rev3Map])
  var src = openSeismic(path, keys = true)
  defer: src.close()
  var flight = startHeldCount(jobs, addr src, path, shotsOf(true),
    initCutOptions(LengthMs), nil, path)
  doAssert waitUntil(flight.over(jobs)), "the shot count did not finish"
  let counted = flight.take()
  doAssert counted.reason.len == 0, counted.reason
  doAssert counted.held.shots.len == 3 and counted.outside == 0,
    "count held " & $counted.held.shots.len & " shots and found " & $counted.outside & " outside"

proc checkCutBeforeJob(dir: string; jobs: Jobs; reg: VendorRegistry) =
  ## A recording cut short after it was opened, before the slice starts: the job fails with
  ## the words for a cut file and leaves no output. Seen failing with the job done ("done"):
  ## the traces past the cut were read as traces without a start time.
  base = BaseUs
  publishVendors(reg)
  let path = dir / "rec" / "cut.sgd"
  makeRecording(path, 1)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  writeFile(path, readFile(path)[0 ..< int(src.traceEntry(2).offset + 10)])
  let dest = dir / "out" / "cut.sgd"
  let got = runCut(jobs, src, path, dest, shotsOf(true), initCutOptions(LengthMs))
  doAssert got.st == jsFailed, $got.st
  doAssert cutWords(false) in got.res.reason, got.res.reason
  doAssert not fileExists(dest) and not fileExists(dest & ".part")

proc checkUnreadCarry(dir: string; reg: VendorRegistry) =
  ## A Rev 2 trace's vendor blocks are read once, for its start field. A drive that stopped
  ## answering (the file is read unmapped) gives none: the trace is not one without the
  ## field. Seen failing with the mark not asked: no error was raised.
  when not defined(windows):
    base = BaseUs
    createDir(dir / "unread")
    let path = dir / "unread" / "rec.sgd"
    makeRecording(path, 1)
    var src = openSeismic(path, keys = true, opts = OpenOptions(access: faUnmapped))
    defer: src.close()
    var counts = StartCount()
    discard traceOverrides(src, 0, 1, sampleUs(10), reg, true, false, counts)
    doAssert counts.rewritten == 1 and counts.missing == 0, $counts
    src.unsafeCache.dropUnpinned()
    copyFile(path, dir / "unread" / "blind.sgd")
    let dead = blindReads(path, dir / "unread" / "blind.sgd")
    doAssertRaises(OSError):
      discard traceOverrides(src, 0, 1, sampleUs(10), reg, true, false, counts)
    seeAgain(dead)
    doAssert counts.missing == 0, "a trace that was not read was counted as without a start"

proc checkNoSourcePlace(dir: string; jobs: Jobs) =
  ## A Rev 3 recording without Source Description or Position blocks: the shot's source place
  ## has none, the result says so in its own words, naming the output, and the library's
  ## warning about the recording's file does not stand alone.
  base = BaseUs
  discard publishMaps(dir, [rev2Map(""), Rev3Map])
  let path = dir / "rec" / "noplace.sgd"
  makeRev3(path, 1)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "noplace.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
  let said = got.res.lines.join("|")
  doAssert "no place in the output" in said and "source line and point" in said, said
  doAssert "noplace.sgd" notin said.replace("noplace.sgd.part", ""), said
  # the receiver station is the recording's own, with source columns in the log too
  var g = openSeismic(dir / "out" / "noplace.sgd", keys = true)
  defer: g.close()
  for o in 0 ..< g.len:
    doAssert g.traceField(o, "ext1.receiverPointNumber").intVal == 101 and
      g.traceField(o, "ext1.receiverLineNumber").intVal == 100, "receiver station of trace " & $o

proc checkSourcePlace(dir: string; jobs: Jobs) =
  ## A Rev 3 recording whose traces have a Source Description block: the shot's source line
  ## and point are written there and read back, and the result does not say they have no
  ## place. Seen failing with the blocks looked for by field name, which the reader does not
  ## know for them ("no place in the output" said, the values written all the same).
  base = BaseUs
  discard publishMaps(dir, [rev2Map(""), Rev3Map])
  let path = dir / "rec" / "place.sgd"
  makeRev3(path, 1, place = true)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "place.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
  let said = got.res.lines.join("|")
  doAssert "no place in the output" notin said and "source description" notin said, said
  var g = openSeismic(dir / "out" / "place.sgd", keys = true)
  defer: g.close()
  doAssert g.len == 3
  for o in 0 ..< g.len:
    var line, point = NaN
    for row in g.traceHeaders(o):
      if row.field == "sourceLineNumber": line = row.value.toFloat
      if row.field == "sourcePointNumber": point = row.value.toFloat
    doAssert line == float64(20 + o) and point == float64(30 + o),
      "source of trace " & $o & ": " & $line & " " & $point
    doAssert g.traceKeys(o).srcLine == float64(20 + o)
  # the trace's own Timestamp is set by name, whatever the record's time gives it
  var counts = StartCount()
  let over = traceOverrides(src, 0, 1, sampleUs(10), currentVendors(), true, false, counts)
  var stamp = -1'i64
  for o in over:
    if o.name == "timestamp.timeZeroOfData": stamp = int64(o.value.toFloat)
  doAssert stamp == utcUsToGpsUs(sampleUs(10)), "the Timestamp override is " & $stamp
  doAssert sourceBlocks(src, 0) == (true, true)

proc checkTrigger(dir: string; jobs: Jobs) =
  ## A map that declares `triggerTime` beside the start: both are set to the slice's first
  ## sample, exactly; a map with the start only leaves the second block as carried; a
  ## trigger in a unit the viewer does not convert is left and counted.
  base = BaseUs
  let path = dir / "rec" / "trig.sgd"
  makeRecording(path, 1)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  for (unit, name) in [("us GPS", "both"), ("", "startonly"), ("ms of day", "other")]:
    discard publishMaps(dir, [rev2Map(unit)])
    let got = runCut(jobs, src, path, dir / "out" / ("trig-" & name & ".sgd"), shotsOf(true),
      initCutOptions(LengthMs))
    doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
    var g = openSeismic(dir / "out" / ("trig-" & name & ".sgd"), keys = true)
    defer: g.close()
    for s in 0 ..< 3:
      let firstUs = shotUs(s)
      let a = g.headerBytes(s)
      let b = src.headerBytes(FirstSamples[s] div SegLen)
      doAssert a.get64(52) == gpsOf(firstUs), name & ": start of trace " & $s
      if unit == "us GPS":
        doAssert a.get64(52 + 32 + 8) == gpsOf(firstUs), "trigger time of trace " & $s
      else:
        doAssert a.get64(52 + 32 + 8) == b.get64(52 + 32 + 8),
          name & ": trigger time of trace " & $s & " changed"
    let said = got.res.lines.join("|")
    case name
    of "both":
      doAssert got.res.triggerRewritten == 3 and got.res.triggerLeft == 0 and
        "start time was rewritten to the slice's in 3 traces and its trigger time in 3 traces" in
        said, said
    of "startonly":
      doAssert got.res.triggerRewritten == 0 and got.res.triggerLeft == 0 and
        "trigger" notin said, said
    else:
      doAssert got.res.triggerRewritten == 0 and got.res.triggerLeft == 3 and
        "3 traces keep the trigger time of the recording" in said, said

proc checkTriggerNoUnit(dir: string; jobs: Jobs) =
  ## A trigger field with no unit (a shipped map has one): in a recording whose trigger is
  ## its start time, in the same encoding, it takes the start's new value and is counted
  ## as rewritten; a trigger that differs from the start, or one in another encoding, is
  ## left and counted, with the sentence. Seen failing with the trigger left whatever it
  ## held ("same: trigger time of trace 0 is -20000 us off the first sample").
  base = BaseUs
  let same = dir / "rec" / "trig-same.sgd"
  let differs = dir / "rec" / "trig-differs.sgd"
  makeRecording(same, 1, trigger = true)
  makeRecording(differs, 1)
  for (name, path, enc) in [("same", same, "i64"), ("differs", differs, "i64"),
      ("encoding", same, "u64")]:
    discard publishMaps(dir, [rev2Map("none", enc)])
    var src = openSeismic(path, keys = true)
    defer: src.close()
    let dest = dir / "out" / ("trig-" & name & ".sgd")
    let got = runCut(jobs, src, path, dest, shotsOf(true), initCutOptions(LengthMs))
    doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
    var g = openSeismic(dest, keys = true)
    defer: g.close()
    let said = got.res.lines.join("|")
    for s in 0 ..< 3:
      let firstUs = shotUs(s)
      let a = g.headerBytes(s)
      let b = src.headerBytes(FirstSamples[s] div SegLen)
      doAssert a.get64(52) == gpsOf(firstUs), name & ": start of trace " & $s
      if name == "same":
        doAssert a.get64(52 + 32 + 8) == gpsOf(firstUs), name & ": trigger time of trace " & $s &
          " is " & $(a.get64(52 + 32 + 8) - gpsOf(firstUs)) & " us off the first sample"
      else:
        doAssert a.get64(52 + 32 + 8) == b.get64(52 + 32 + 8),
          name & ": trigger time of trace " & $s & " changed"
    if name == "same":
      doAssert got.res.triggerRewritten == 3 and got.res.triggerLeft == 0 and
        "its trigger time in 3 traces" in said, said
    else:
      doAssert got.res.triggerRewritten == 0 and got.res.triggerLeft == 3 and
        "3 traces keep the trigger time of the recording" in said, name & ": " & said

proc checkTriggerOtherMap(dir: string; jobs: Jobs) =
  ## A recording whose own map has no trigger field, with another manufacturer's map that
  ## has one loaded too: no trace is counted and nothing is said of a trigger. Seen failing
  ## with the count taken from every map loaded ("3 traces keep the trigger time").
  base = BaseUs
  discard publishMaps(dir, [rev2Map(""), rev2Map("ms of day", maker = 78)])
  let path = dir / "rec" / "trig-own.sgd"
  makeRecording(path, 1)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "trig-own.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried, got.error & got.res.reason
  let said = got.res.lines.join("|")
  doAssert got.res.startRewritten == 3 and got.res.triggerRewritten == 0 and
    got.res.triggerLeft == 0 and "trigger" notin said, said

proc checkFallback(dir: string; jobs: Jobs) =
  ## A recording of two records cannot be carried (a subset is made of one record's traces):
  ## the headers are built from the options, and the result says why. Fails with the line
  ## missing; the window's Format entry says the same, in `facts.carryHeaderBytes`.
  base = BaseUs
  discard publishMaps(dir, [rev2Map("")])
  let path = dir / "rec" / "two.sgd"
  makeRecording(path, 1, split = 3)
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "two.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and not got.res.carried, got.error & got.res.reason
  let said = got.res.lines.join("|")
  doAssert "The headers were built from the options, not carried from the source: " &
    "the traces the shots read lie in more than one record" in said, said
  let early = runCut(jobs, src, path, dir / "out" / "two-early.sgd", shotsOf(true),
    initCutOptions(LengthMs, -2.0))
  doAssert early.st == jsDone
  let words = early.res.lines.join("|")
  doAssert "more than one record of the recording, and the copied headers cannot state a start" in
    words, "missing source or start reason: " & words
  var g = openSeismic(dir / "out" / "two.sgd", keys = true)
  defer: g.close()
  doAssert g.index.segdRecords[0].revision.major == 3

proc makeMultiplexed(path: string) =
  ## Three multiplexed SEG-D records of one channel, 500 scans of 2 ms each (a second), one after the other:
  ## a recording of one receiver in segments, as the cut reads it.
  const scans = 500
  const bytesPerScan = 8 + 4
  func bcd6(n: int): array[3, byte] =
    var v = n
    for i in countdown(2, 0):
      result[i] = byte((v mod 10) or ((v div 10 mod 10) shl 4))
      v = v div 100
  var data: seq[byte] = @[]
  for seg in 0 .. 2:
    let g = SegdGeneralHeader1(fileNumber: 12 + seg, formatCode: 58, year: 26, julianDay: 60,
      hour: 0, minute: 0, second: seg, manufacturerCode: 9, baseScanInterval16: 32,
      unused20: bcd6(bytesPerScan), recordType: 8, recordLength: 1, scanTypesPerRecord: 1,
      channelSetsPerScanType: 1, skewBlocks: 1)
    data.add @(g.encoded)
    let d = SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1, startTime: 0,
      endTime: uint16(scans), channelCount: 1, channelType: 1, gainControl: 3)
    data.add @(d.encoded)
    for i in 0 ..< 32: data.add 0
    for scan in 0 ..< scans:
      let t = uint32(scan * 2 * 256)
      data.add [0xFF'u8, 0xFF, 0xFF, 0x41, byte(t shr 16), byte((t shr 8) and 0xFF),
        byte(t and 0xFF), 0]
      data.add [0x3F'u8, 0x80, 0, 0]
  writeFile(path, cast[string](data))

proc checkMultiplexedSpace(dir: string; jobs: Jobs) =
  ## A multiplexed SEG-D source is never carried (the writer takes no multiplexed template),
  ## so the space check is made on the exact size of the headers built from keys, not on the
  ## larger carried figure: a drive with room for that file is not refused, and one without
  ## is refused before any part file. Seen failing with the multiplexed source left a carry
  ## candidate (the check made on the carried figure, which is smaller here): a drive one
  ## byte short of the file written was not refused ("done").
  let path = dir / "rec" / "mux.sgd"
  makeMultiplexed(path)
  var text = $(BaseUs + 1_002_000) & ",1,1\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crTime, crSourceLine, crShotPoint]
  m.dateTimePattern = EpochMicros
  let shots = shotsInTime(shots(parseShotLog(text, m), m).rows)
  var src = openSeismic(path, keys = true, opts = OpenOptions(demuxDir: dir / "rec"))
  defer: src.close()
  doAssert src.demuxPath.len > 0, "the source was not demultiplexed"
  let opts = initCutOptions(8.0, 0.0)
  let first = runCut(jobs, src, path, dir / "out" / "mux-first.sgd", shots, opts)
  doAssert first.st == jsDone, first.error & first.res.reason
  doAssert not first.res.carried and first.res.expectedBytes > 0
  let said = first.res.lines.join("|")
  doAssert "not carried from the source: the recording holds multiplexed SEG-D" in said, said
  let need = first.res.expectedBytes
  defer: setDriveFree(nil)
  scriptedFree = need
  setDriveFree(scripted)
  let fits = runCut(jobs, src, path, dir / "out" / "mux-fits.sgd", shots, opts)
  doAssert fits.st == jsDone, fits.error & fits.res.reason
  doAssert fileExists(dir / "out" / "mux-fits.sgd")
  scriptedFree = need - 1
  let over = runCut(jobs, src, path, dir / "out" / "mux-over.sgd", shots, opts)
  doAssert over.st == jsFailed, $over.st
  doAssert over.res.reason.startsWith("Not done: it needs " & sizeWords(need) & " "),
    over.res.reason
  doAssert "about" notin over.res.reason, over.res.reason
  doAssert not fileExists(dir / "out" / "mux-over.sgd")
  for kind, f in walkDir(dir / "out"):
    doAssert ".part-" notin f, "a refused write left " & f

proc checkOrder(dir: string; jobs: Jobs) =
  ## A gap in one component only: its trace comes from a later segment, so the source order
  ## puts it last, and the trace numbers still follow the components in every record.
  ## Fails with the trace numbers left in output order ("trace number of component 1").
  base = BaseUs
  discard publishMaps(dir, [rev2Map("")])
  let path = dir / "rec" / "order.sgd"
  makeRecording(path, 3, missing = @[(2, 1)])
  var src = openSeismic(path, keys = true)
  defer: src.close()
  let got = runCut(jobs, src, path, dir / "out" / "order.sgd", shotsOf(true),
    initCutOptions(LengthMs))
  doAssert got.st == jsDone and got.res.carried and got.res.shotsRefused == 0, $got.res
  var g = openSeismic(dir / "out" / "order.sgd", keys = true)
  defer: g.close()
  var orders: seq[seq[int]] = @[]
  for s in 0 ..< 3:
    var comps: seq[int] = @[]
    for o in s * 3 ..< s * 3 + 3:
      let c = int(g.traceField(o, "ext1.sensorType").intVal) - 2
      comps.add c
      doAssert int(g.traceField(o, "trace.traceNumber").intVal) == c + 1,
        "trace number of component " & $c & " in record " & $s
    orders.add comps
  doAssert orders[1] == @[0, 2, 1], "the middle record is in source order: " & $orders

proc main*() =
  let dir = getTempDir() / ("viewseg-cutcarry-" & $getCurrentProcessId())
  removeDir(dir)
  createDir(dir)
  defer: removeDir(dir)
  createDir(dir / "maps")
  createDir(dir / "rec")
  createDir(dir / "out")
  writeFile(dir / "maps" / "clock.nif", Map)
  let load = loadVendorFolders(@[VendorFolder(dir: dir / "maps", origin: voProject)])
  doAssert load.registry.maps.len == 1, $load.problems
  publishVendors(load.registry)
  defer: publishVendors(VendorRegistry())
  let jobs = initJobs()
  for comps in [1, 3]:
    check(dir, jobs, comps, load.registry)
  checkRev2Time(dir, jobs)
  checkRev2Time(dir, jobs, csUs = 4000)
  for comps in [1, 3]:
    checkRev3(dir, jobs, comps, BaseUs)
    checkRev3(dir, jobs, comps, 1_483_228_799_800_000'i64) # over a GPS leap second
    checkRev3(dir, jobs, comps, BaseUs, csUs = 4000)
  checkStarts(dir, jobs)
  checkNoSourcePlace(dir, jobs)
  checkSourcePlace(dir, jobs)
  checkMixedStarts(dir, jobs)
  checkTimingWord(dir, jobs, 1.0, 0)
  checkTimingWord(dir, jobs, 0.0, 128) # half the 2 ms interval
  checkTrigger(dir, jobs)
  checkTriggerNoUnit(dir, jobs)
  checkTriggerOtherMap(dir, jobs)
  checkOrder(dir, jobs)
  checkFallback(dir, jobs)
  checkMultiplexedSpace(dir, jobs)
  checkTimestampCount(dir, jobs)
  for standard in [csSegdRev3, csSegy]:
    for way in OwnShotWay:
      checkOwnShot(dir, jobs, true, false, 0x20, way, standard)
      checkOwnShot(dir, jobs, false, false, 0x20, way, standard)
    checkOwnShot(dir, jobs, false, true, 0x1A, bySession, standard)
  for way in OwnShotWay: checkRelativeTime(dir, jobs, way)
  checkOwnShotStop(dir)
  checkOwnShotFacts(dir, jobs)
  checkOwnShotDrive(dir, jobs)
  let sweepPath = dir / "sweep.sgy"
  markWorkerThread()
  writeReferenceFile(sweepPath, "test sweep", float64(DtUs), [1.0'f32, -1.0'f32],
    ReferenceOrigin())
  for standard in [csSegdRev3, csSegy]:
    checkTimestampKeys(dir, jobs, 0, standard)
    checkTimestampKeys(dir, jobs, 0, standard, session = true)
    checkTimestampKeys(dir, jobs, 4000, standard)
    checkTimestampKeys(dir, jobs, 0, standard, sweepPath)
  when not defined(windows): # Windows refuses to cut a file that is mapped
    checkCutBeforeJob(dir, jobs, load.registry)
  checkUnreadCarry(dir, load.registry)
  publishVendors(load.registry)
  checkGapsAndRefusals(dir, jobs)
  checkSourceFormat(dir, jobs)
  checkRoundedFormat(dir, jobs)
  checkRev2SourcePlace(dir, jobs)
  # the window's Format entry: the source's revision for a SEG-D source, Rev 3 otherwise
  doAssert standardWords(csSegdRev3, true) == "SEG-D (the source's revision)"
  doAssert standardWords(csSegdRev3) == "SEG-D Rev 3" and standardWords(csSegy, true) == "SEG-Y"

when isMainModule:
  main()
