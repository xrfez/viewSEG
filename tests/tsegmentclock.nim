## Where a continuous recording's segments start, read from the trace headers
## through a vendor map (`segmentClock`), and the cut that uses it. The
## recording is a SEG-D Rev 3 record of six traces of 40 samples at 2 ms, made
## by a made-up manufacturer (code 77): every trace is the same receiver
## (line 100, point 101) and has the record's one general-header time, its
## channel is its trace number, and a vendor block (type 0xB0) holds its own
## start time as a 64-bit count of microseconds. Trace i holds the values
## i * 40 + j, so a sample names its instant. No Rev 2 writer is available,
## so Rev 3 stands in: the trace-header vendor block is the same code path.
##
## Seen to fail with a deliberate fault: the cut's streams made from the keys
## with the clock unused ("components 6"); "us GPS" read as UTC ("start of 0:
## 1456358418.0"). With unconditional vendor clocks, ordinary keys changed. With
## the per-record check, repeated auxiliaries and a repeated live station changed shot keys.
## Ignoring a failed first read left the problems empty. With the count of unread headers
## not asked, a file cut short while open and one whose reads failed for a while changed some
## keys and said nothing ("a cut file changed its clocks"); asking the file's own flag
## instead refused the starts after an earlier failed read ("an earlier failed read").
## Each reader of that plan was left without its own question of the count: the slice wrote
## a shot ("268 traces have no start time in their headers and were left out."), its count
## stood ("a count stood over headers it could not read"), the dialog's facts gave 332
## segments, the list told "rkReceiverSliced" and the report took it for the file's kind.
## Leaving out a receiver known by its channel alone, accepting invalid starts, or
## reading a SEG-Y map at open also failed the respective tests below.
## Reusing one GPS offset across a leap second changed a recorded instant.
## With the slice's own GPS conversion its start inside a leap second was not the keys'.
## Without the catch, a number past int64 raised.
## Reading only the first maker's clock block gave trace 7 the wrong start.
## Erasing a missing or invalid clock lost the header time. Ignoring the file kind changed
## a time-sliced gather. Without a segment boundary a repeated live station changed keys.
## Skipping the live, station, interval or record checks triggered extra header passes.
## Adding an empty problem reported one on a successful read.
## Ignoring the clock's unread headers changed the plot's order and let Output continue.
## Taking the last read error named the wrong byte offset, and letting the read error
## escape the sort left the plot waiting for its order.
## Keeping the failed keys in the plot prevented retrying the same sort. Reporting a
## superseded sort's error or stop put a stray failure in Messages.
## Leaving out the periodic stop check kept the drive from resuming during the sort.
## Without the stop check after the header pass, a late Cancel reported the read error.
## Sorting a queued source by its old keys reported a failure for the newer order.
## Letting either sort error escape the writer left a partial file with no result sink.
## Moving the slice's time zero by 20 ms failed "time zero of record 0"; leaving
## the start out of the written headers failed "first sample of record 0".

import std/[algorithm, assertions, math, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
import parseSEG/io/diskio
from parseSEG/model/traceindex import mindex, unsafeCache
from parseSEG/private/readcache import dropUnpinned
import parseSEG/segd/blocks
import processSEG
import processSEG/continuous/slice
import viewSEG/core/[correlateview, cutfile, cutgather, cutgatherjobs, edits, filejobs,
  filesystem, inbox, jobs, log, openchoice, outputbatch, outputjobs, ownstarts, panels,
  recordingkind, reader, recordingprobe, reportside, segmentclock, session, shotlog, state,
  vendormaps]
from viewSEG/core/flows/fftwindows import liveTraces
from viewSEG/core/unknownstart import takeStarts
from utils/kindfiles import spec, writeSpecs, writeSegySpecs, writeMultiplexed
from utils/reopenfiles import writeSeg2
import utils/[faultyfs, fixtures, waiting, tilefixtures]

const
  Segments = 6
  SegLen = 40
  DtUs = 2000'i64
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  Leap = 18'i64                      # GPS minus UTC in 2026
  GpsEpochUs = 315_964_800_000_000'i64

func gpsOf(utcUs: int64): int64 =
  utcUs - GpsEpochUs + Leap * 1_000_000

func segStart(i: int): int64 =
  BaseUs + int64(i) * SegLen * DtUs

func mapText(unit: string): string =
  "(.nif27)\n(vendormap \"clock-test\" (version 1) (match (format segd) (rev 3.0 3.1) " &
    "(manufacturer 77))\n  (target (kind block) (type 0xB0) (where traceHeader) " &
    "(name vendorClock)\n    (field firstSampleTime (at 1) (enc i64) (sentinel 0) " &
    "(unit \"" & unit & "\"))))\n"

proc registryOf(dir, unit: string): VendorRegistry =
  createDir(dir)
  writeFile(dir / "clock.nif", mapText(unit))
  let load = loadVendorFolders(@[VendorFolder(dir: dir, origin: voProject)])
  doAssert load.registry.maps.len == 1, $load.problems
  load.registry

proc blk(t: uint8): seq[byte] =
  result = newSeq[byte](32)
  result[31] = t

proc makeRecording(path: string; raw: openArray[int64]; noStation = false;
    sensor: openArray[uint8] = []; points: openArray[int32] = []; manufacturer = 77;
    auxiliaries = 0) =
  ## One record, a trace per entry of `raw`: its vendor start-time count
  ## (0: the absent sentinel).
  let fmt = sd8058
  var r = SegdRecord(layout: slRev3, format: some(fmt),
    revision: SegdRevision(major: 3, minor: 0))
  r.generalBlocks.add blk(0x11)
  r.gh1 = SegdGeneralHeader1(fileNumber: 7, formatCode: ord(fmt), year: 26,
    additionalGhBlocks: 3, julianDay: 60, hour: 0, minute: 0, second: 0,
    manufacturerCode: manufacturer, baseScanInterval16: 32, recordType: 8,
    recordLength: BcdAllF, scanTypesPerRecord: 1, channelSetsPerScanType: 1)
  let endUs = int32(DtUs * (SegLen - 1))
  r.gh2Rev3 = SegdGeneralHeader2Rev3(extFileNumber: 7, revisionMajor: 3,
    extRecordLength: uint32(endUs), blockType: 2)
  r.gh3 = SegdGeneralHeader3(timeZero: gpsOf(BaseUs), blockType: 3)
  r.scanTypes = @[SegdScanType(layout: slRev3, descriptorsRev3: @[
    SegdChannelSetDescriptorRev3(scanTypeNumber: 1, channelSetNumber: 1, channelType: 0x10,
      endTime: endUs, numSamples: SegLen, descaleMultiplier: 1.0, channelsInSet: uint32(raw.len),
      samplingInterval: uint32(DtUs), traceHeaderExtensions: 2, verticalStack: 1,
      blockType1: 0x30, blockType2: 0x31, blockType3: 0x32)])]
  let live = raw.len - auxiliaries
  if auxiliaries > 0:
    r.gh1.channelSetsPerScanType = 2
    var aux = r.scanTypes[0].descriptorsRev3[0]
    aux.channelSetNumber = 2
    aux.channelType = 0x20
    aux.channelsInSet = uint32(auxiliaries)
    r.scanTypes[0].descriptorsRev3[0].channelsInSet = uint32(live)
    r.scanTypes[0].descriptorsRev3.add aux
  var traces: seq[SegdTrace] = @[]
  for tn in 1 .. raw.len:
    var t = SegdTrace(layout: slRev3, index: traces.len, numSamples: SegLen)
    t.header = SegdTraceHeader(fileNumber: 7, scanTypeNumber: 1, channelSetNumber: 1,
      traceNumber: tn, traceHeaderExtensions: 2)
    if tn > live:
      t.header.channelSetNumber = 2
      t.header.traceNumber = tn - live
    t.ext1Rev3 = some SegdTraceHeaderExt1Rev3(
      receiverLineNumber: (if noStation: 0 else: 100),
      receiverPointNumber: (if noStation: 0 elif points.len > 0: points[tn - 1] else: 101),
      receiverPointIndex: 1, numSamples: SegLen,
      sensorType: (if sensor.len > 0: sensor[tn - 1] else: 2'u8), blockType: 0x40)
    var vendor = blk(0xB0)
    for i in 0 .. 7: vendor[i] = byte((raw[tn - 1] shr (8 * (7 - i))) and 255)
    t.extensions = vendor
    var v = newSeq[float32](SegLen)
    for j in 0 ..< SegLen: v[j] = float32((tn - 1) * SegLen + j)
    t.samples = newSeq[byte](dataBytes(fmt, SegLen))
    encodeSamples(fmt, v, t.samples)
    traces.add t
  computeRev3Sizes(r, traces)
  r.traceCount = traces.len
  let sink = openDiskSink(path)
  try:
    let log = writeSegd(sink, SegdData(records: @[SegdRecordData(record: r, traces: traces)]))
    doAssert log.len == 0, $log
  finally:
    sink.close()

proc gpsStarts(): seq[int64] =
  for i in 0 ..< Segments: result.add gpsOf(segStart(i))

proc planOf(f: var SeismicFile; c: SegmentClock): SliceStreams =
  let meta = chunkMeta(f, 0 ..< f.len, dtMs = 2.0)
  if c.fromHeaders: initSliceStreams(meta, c.times, c.receivers) else: initSliceStreams(meta)

proc samplesOf(f: SeismicFile; trace: int): seq[float32] =
  let x = f.readTraces(trace .. trace)
  result.setLen x.shape[1]
  for j in 0 ..< result.len: result[j] = x[0, j]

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

proc shotsAt(offsetsUs: openArray[int64]): CutShots =
  var text = ""
  for i, o in offsetsUs: text.add $(101 + i) & "," & $(BaseUs + o) & "\n"
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  shotsInTime(shots(parseShotLog(text, m), m).rows)

type KeyBits = array[sizeof(TraceKeys), byte]

proc keyBits(f: SeismicFile): seq[KeyBits] =
  for i in 0..<f.len: result.add cast[KeyBits](f.traceKeys(i))

when not defined(windows):
  from std/posix import Off, truncate
  from utils/blindreads import blindReads, seeAgain

var
  cutName: string
  headerPasses: int

when not defined(windows):
  proc cutBeforeThePass(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
    ## Cuts `cutName` down to its first bytes when its headers are about to be read the
    ## second time: the first is the open's, the second the pass over every trace.
    {.cast(gcsafe).}:
      if op == foHeaders and path.extractFilename == cutName:
        inc headerPasses
        if headerPasses == 2: discard truncate(path.cstring, Off(64))

proc failFirstRead(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foHeaders:
    setFsHook(nil)
    raise newException(OSError, "Input/output error")

proc sameSessionKeys(path: string; failedRead = false) =
  var original = openSeismic(path, keys = true)
  defer: original.close()
  discard original.takeStarts()
  if failedRead: setFsHook(failFirstRead)
  defer: setFsHook(nil)
  let s = openSession(path)
  defer: discard s.close()
  if failedRead:
    doAssert s.facts.problems.len == 1, "first read went unreported"
    doAssert "own start times cannot be read now (Input/output error)" in s.facts.problems[0]
  else:
    doAssert s.facts.problems.len == 0, $s.facts.problems
  doAssert s.len == original.len and s.len > 0, path
  for i in 0..<s.len:
    doAssert cast[KeyBits](s.file.traceKeys(i)) == cast[KeyBits](original.traceKeys(i)),
      path.extractFilename & ": key bits changed at trace " & $(i + 1)

proc main*() =
  withFixtures fx:
    let rec = fx.dir / "rec"
    createDir(rec)
    let gps = registryOf(fx.dir / "gps", "us GPS")
    let utc = registryOf(fx.dir / "utc", "us UTC")
    let good = rec / "good.sgd"
    makeRecording(good, gpsStarts())
    var f = openSeismic(good, keys = true)
    defer: f.close()
    doAssert f.len == Segments
    for i in 1 ..< Segments:
      doAssert f.traceKeys(i).time == f.traceKeys(0).time, "the keys' time differs"

    block shotsKeepHeaderKeys:
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let a = gpsOf(segStart(0))
      let b = gpsOf(segStart(2))
      for allTimed in [false, true]:
        let path = rec / ("auxiliaries-" & $allTimed & ".sgd")
        let t = if allTimed: a else: 0'i64
        makeRecording(path, [t, t, t, t, a, b], points = [1'i32, 2, 3, 4, 5, 5], auxiliaries = 2)
        sameSessionKeys(path)
        var shot = openSeismic(path, keys = true)
        defer: shot.close()
        doAssert shot.traceKeys(4).status == tsAuxiliary
        discard shot.takeOwnStarts(gps, proc (done, total: int64): bool =
          doAssert false, "auxiliaries triggered a header pass")
      let path = rec / "live-twice.sgd"
      makeRecording(path, [a, a + 3, 0, 0], points = [1'i32, 1, 2, 3])
      sameSessionKeys(path)

    block failedHeaderRead:
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      sameSessionKeys(good, failedRead = true)

    block readsThatReallyFail:
      ## No hook: the file's own reads fail, which `vendorTrace` turns into a trace without
      ## blocks. POSIX only: a mapped file cannot be cut on Windows, and the descriptors are
      ## swapped with `dup2`.
      when not defined(windows):
        var starts: seq[int64] = @[]
        for i in 0..<600: starts.add gpsOf(segStart(i))
        let cutPath = rec / "cut-while-open.sgd"
        makeRecording(cutPath, starts)
        var cut = openSeismic(cutPath, keys = true, opts = OpenOptions(access: faMapped))
        defer: cut.close()
        discard cut.takeStarts()
        var before = keyBits(cut)
        doAssert truncate(cutPath.cstring, Off(getFileSize(cutPath) - 20_000)) == 0
        var got = cut.takeOwnStarts(gps)
        doAssert keyBits(cut) == before and not got.changed, "a cut file changed its clocks"
        doAssert "trace headers could not be read)" in got.problem, got.problem

        let farPath = rec / "drive-fails.sgd"
        makeRecording(farPath, starts)
        var far = openSeismic(farPath, keys = true, opts = OpenOptions(access: faUnmapped))
        defer: far.close()
        doAssert far.access == faUnmapped
        discard far.takeStarts()
        before = keyBits(far)
        far.unsafeCache.dropUnpinned()
        copyFile(farPath, rec / "blind.sgd")
        let swapped = blindReads(farPath, rec / "blind.sgd")
        doAssert swapped.len > 0, "no descriptor of the file was found"
        var calls = 0
        got = far.takeOwnStarts(gps, proc (done, total: int64): bool =
          inc calls
          if calls == 3: seeAgain(swapped) # the first 256 headers were asked of a dead drive
          true)
        doAssert calls >= 3, "the reads were not failed and mended: " & $calls
        doAssert keyBits(far) == before and not got.changed,
          "a drive that failed for a while changed some clocks"
        doAssert "(256 of 600 trace headers could not be read)" in got.problem, got.problem
        # The file's flag stays up for this open, and the drive answers again: every start
        # is read, so nothing is refused.
        doAssert far.readFailed
        got = far.takeOwnStarts(gps)
        doAssert got.changed and got.problem.len == 0, "an earlier failed read: " & got.problem
        for i in 0..<far.len:
          doAssert far.traceKeys(i).firstSampleUs == some(segStart(i)), "start of " & $i

        publishVendors(gps)
        defer: publishVendors(VendorRegistry())
        block drive_answers_during_the_sort:
          far.unsafeCache.dropUnpinned()
          let blocked = blindReads(farPath, rec / "blind.sgd")
          doAssert blocked.len > 0
          var checks = 0
          defer:
            if checks < 2: seeAgain(blocked)
          doAssertRaises IOError:
            discard vendorStartsOf(addr far, farPath, proc (): bool =
              inc checks
              if checks == 2: seeAgain(blocked)
              result = false)
          doAssert checks >= 2, "the drive did not resume during the sort"

        # The slice and its count plan from the same pass. The later half of the file is in
        # the cache and the earlier headers are asked of the dead drive: left to itself the
        # plan leaves those traces out, and a shot in the later half is counted and written.
        far.unsafeCache.dropUnpinned()
        for i in far.len div 2..<far.len: doAssert not vendorTrace(far, i, gps).unread
        let dead = blindReads(farPath, rec / "blind.sgd")
        # (what the Headers window shows of such a trace)
        let shown = vendorTrace(far, 0, gps)
        doAssert shown.unread and shown.problems.len == 1 and
          shown.problems[0].startsWith("the vendor blocks of the trace cannot be read: "),
          $shown.problems
        let jobs = initJobs()
        let late = shotsAt([int64(far.len - 100) * SegLen * DtUs + 10_000])
        let opts = initCutOptions(40.0, -20.0)
        createDir(fx.dir / "out")
        let sliced = runCut(jobs, far, farPath, fx.dir / "out" / "far.sgd", late, opts)
        doAssert sliced.st == jsFailed and driveWords("") in sliced.res.reason,
          "a slice went on over headers it could not read: " & $sliced.st & " " &
          sliced.res.reason & " " & $sliced.res.lines
        doAssert not fileExists(fx.dir / "out" / "far.sgd")
        var flight = jobs.startHeldCount(addr far, farPath, late, opts, nil, "")
        doAssert waitUntil(flight.over(jobs)), "the count did not finish"
        let counted = flight.take()
        doAssert counted.reason == driveWords(""),
          "a count stood over headers it could not read: " & counted.reason
        # The dialog's facts are made from the same plan: their job fails in the same words.
        let sink = RecordingSink()
        let asked = jobs.submit(JobSpec(title: "facts", lane: jlBackground, reads: @[farPath]),
          recordingFactsWork(addr far, farPath, 2.0, gps, addr sink[]))
        doAssert waitUntil(jobs.info(asked).get.state in {jsDone, jsFailed, jsCancelled})
        doAssert jobs.info(asked).get.state == jsFailed and not sink.facts.ready,
          "facts were made over headers that could not be read: " & $sink.facts.segments
        doAssert driveWords("") in jobs.info(asked).get.error, jobs.info(asked).get.error
        seeAgain(dead)

    block noKindOverUnreadHeaders:
      ## The list's kind and the report's side are told from the same plan. Cut down to its
      ## first bytes after the open, a file gives no header: by its keys alone every trace
      ## starts with the record, which is no continuous gather. (600 traces: a cut is found
      ## where a page of the mapped file is gone, and six traces lie in its first page.)
      when not defined(windows):
        var starts: seq[int64] = @[]
        for i in 0..<600: starts.add gpsOf(segStart(i))
        let listed = rec / "listed.sgd"
        makeRecording(listed, starts)
        let sound = kindOfFile(listed, gps)
        doAssert sound.outcome == poKnown and sound.kind == rkReceiverContinuous, $sound
        cutName = listed.extractFilename
        headerPasses = 0
        setFsHook(cutBeforeThePass)
        let probed = kindOfFile(listed, gps)
        setFsHook(nil)
        doAssert headerPasses == 2, "the file was not cut before its pass: " & $headerPasses
        doAssert probed.outcome == poNone,
          "the list told a kind over headers it could not read: " & $probed.kind

        # A session whose keys hold the record's time: opened before the map was loaded.
        let sided = rec / "sided.sgd"
        makeRecording(sided, starts)
        let s = openSession(sided)
        defer: discard s.close()
        publishVendors(gps)
        defer: publishVendors(VendorRegistry())
        doAssert autoKindOf(s, sided, nil) == some(rkReceiverContinuous)
        doAssert truncate(sided.cstring, Off(64)) == 0
        let side = autoKindOf(s, sided, nil)
        doAssert side.isNone, "the report took a kind over headers it could not read: " & $side

    block keysChangeOnlyForSegments:
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let parts = [gpsOf(segStart(0)), gpsOf(segStart(1))]
      for name in ["sameClock", "differentReceiver", "differentComponent", "noStation", "oneValid"]:
        let path = rec / (name & ".sgd")
        case name
        of "sameClock": makeRecording(path, [parts[1], parts[1]])
        of "differentReceiver": makeRecording(path, parts, points = [101'i32, 102'i32])
        of "differentComponent": makeRecording(path, parts, sensor = [2'u8, 3'u8])
        of "oneValid": makeRecording(path, [parts[1], 0'i64])
        else: makeRecording(path, parts, noStation = true)
        sameSessionKeys(path)
      let specs = [spec(0, 0), spec(0, 40)]
      sameSessionKeys(writeSpecs(rec, "per-slice.sgd", specs))
      sameSessionKeys(writeSegySpecs(rec, "shot.sgy", specs))
      let mux = rec / "mux.sgd"
      writeMultiplexed(mux)
      sameSessionKeys(mux)
      let seg2 = rec / "shot.seg2"
      writeSeg2(seg2, 4)
      sameSessionKeys(seg2)

    block channelAloneIsAReceiverWhereTheKindSaysSo:
      # No station and no coordinates: the kind and the slice chain the segments of one
      # channel, so the keys take their starts too.
      let path = rec / "sameUnplacedChannel.sgd"
      makeRecording(path, gpsStarts(), noStation = true)
      var unplaced = openSeismic(path, keys = true)
      defer: unplaced.close()
      for k in unplaced.mindex.keys.mitems: k.channel = 1
      doAssert unplaced.takeOwnStarts(gps).changed, "one unplaced channel kept the record's time"
      for i in 0..<Segments:
        doAssert unplaced.traceKeys(i).firstSampleUs == some(segStart(i)), "start of " & $i

    block noRepeatedReceiverOrInterval:
      let path = rec / "two-records.sgd"
      let one = rec / "single.sgd"
      makeRecording(one, [gpsOf(segStart(1))])
      writeFile(path, readFile(one) & readFile(one))
      var pair = openSeismic(path, keys = true)
      defer: pair.close()
      let unexpected: Progress = proc (done, total: int64): bool =
        doAssert false, "unexpected header pass"
      doAssert not pair.takeOwnStarts(gps, unexpected).changed
      var untimed = openSeismic(good, keys = true)
      defer: untimed.close()
      for k in untimed.mindex.keys.mitems: k.intervalUs = NaN
      doAssert not untimed.takeOwnStarts(gps, unexpected).changed

    block segyClockFieldDoesNotReadHeaders:
      let dir = fx.dir / "segy-clock"
      createDir(dir)
      writeFile(dir / "clock.nif", """(.nif27)
(vendormap "segy-clock" (version 1) (match (format segy))
  (target (kind traceHeaderBytes) (name standardBytes)
    (field firstSampleTime (at 115) (enc u16) (unit "us UTC"))))
""")
      let load = loadVendorFolders(@[VendorFolder(dir: dir, origin: voProject)])
      doAssert load.registry.maps.len == 1, $load.problems
      let path = writeSegySpecs(rec, "segy-clock.sgy", [spec(0, 0), spec(0, 40)])
      var segy = openSeismic(path, keys = true)
      defer: segy.close()
      doAssert startFieldDeclared(segy, load.registry)
      var reads = 0
      doAssert not segy.takeOwnStarts(load.registry, proc (done, total: int64): bool =
        inc reads
        true).changed
      doAssert reads == 0, "the SEG-Y map read trace headers"

    block correlatedViewKeepsItsRawKeys:
      let raw = openSession(writeSpecs(rec, "correlated.sgd", [spec(0, 0)]))
      defer: discard raw.close()
      let before = raw.file.traceKeys(0)
      let view = newCorrelateView(default(CorrelationPlan[float32]), @[], raw.path,
        default(HashSet[int]), default(HashSet[int]), SegLen, SegLen, 2.0, 0.0,
        default(Table[int, int]))
      let correlated = raw.asCorrelatedView(view)
      defer: discard correlated.close()
      type KeyBits = array[sizeof(TraceKeys), byte]
      doAssert cast[KeyBits](correlated.file.traceKeys(0)) == cast[KeyBits](before)

    block invalidStartsKeepHeaderTime:
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let path = rec / "outside-clock-range.sgd"
      makeRecording(path, [gpsOf(segStart(0)), -1'i64, gpsOf(segStart(2)), high(int64),
        7_258_118_400_000_000'i64 - 1, gpsOf(segStart(3))])
      let s = openSession(path)
      defer: discard s.close()
      doAssert s.file.traceKeys(2).firstSampleUs == some(segStart(2))
      doAssert s.file.traceKeys(1).firstSampleUs == some(BaseUs),
        "negative start lost header time"
      for i in 3 .. 4:
        doAssert s.file.traceKeys(i).firstSampleUs == some(BaseUs),
          "invalid start lost header time"
      doAssert not s.filePtr[].takeOwnStarts(gps).changed, "the same starts again were a change"

    block aNumberPastInt64IsNoStart:
      let field = VendorFieldFact(name: FirstSampleTimeField, unit: UnitUtc,
        value: "99999999999999999999")
      var decoder = StartDecoder()
      doAssert decoder.startUs(VendorShown(blocks: @[VendorBlockFact(fields: @[field])])) == -1

    block startsAcrossALeapSecond:
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      # Four consecutive UTC starts including one encoded inside the inserted second.
      let cutover = utcUsToGpsUs(1_483_228_800_000_000'i64) # 2017-01-01 UTC
      let starts = [cutover - 1_080_001, cutover, cutover - 919_999, cutover + 160_001]
      let path = rec / "leap-boundary.sgd"
      makeRecording(path, starts)
      let s = openSession(path)
      defer: discard s.close()
      for i, raw in starts:
        doAssert s.file.traceKeys(i).firstSampleUs == some(gpsUsToUtcUs(raw)),
          "the GPS hour reused an offset across a leap second"
      let slice = segmentClock(s.file, gps)
      for i, raw in starts:
        doAssert slice.times[i] == toPosixSeconds(gpsUsToUtcUs(raw)),
          "the slice and the keys give another start to segment " & $(i + 1)

    block derivedMemoryKeepsHeaderKeys:
      let text = readFile(good)
      var bytes = newSeq[byte](text.len)
      for i, c in text: bytes[i] = byte(c)
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let s = newSession(good, openSeismicBytes(bytes, good, keys = true))
      defer: discard s.close()
      s.asDerived()
      type KeyBits = array[sizeof(TraceKeys), byte]
      for i in 0..<s.len:
        doAssert cast[KeyBits](s.file.traceKeys(i)) == cast[KeyBits](f.traceKeys(i)),
          "a derived memory session took a vendor start"

    block missingStartKeepsHeaderTime:
      publishVendors(utc)
      defer: publishVendors(VendorRegistry())
      let path = rec / "missing.sgd"
      makeRecording(path, [segStart(0), 0'i64, segStart(2)])
      sameSessionKeys(path) # two steps apart, so the file is time sliced
      let last = rec / "last-segment.sgd"
      makeRecording(last, [segStart(3)])
      let together = rec / "two-parts.sgd"
      writeFile(together, readFile(path) & readFile(last))
      let s = openSession(together)
      defer: discard s.close()
      doAssert s.file.recordCount == 2 and s.len == 4
      doAssert s.file.traceKeys(0).firstSampleUs == some(segStart(0))
      let missing = s.file.traceKeys(1)
      doAssert missing.firstSampleUs == some(BaseUs), "missing start lost header time"
      doAssert s.file.traceKeys(2).firstSampleUs == some(segStart(2))
      doAssert s.file.traceKeys(3).firstSampleUs == some(segStart(3)),
        "the last segment in a separate record kept the header time"

    block firstRecordWithoutMappedClock:
      let shot = rec / "unmapped-shot.sgd"
      makeRecording(shot, [gpsOf(segStart(1))], manufacturer = 78)
      let path = rec / "unmapped-then-segments.sgd"
      writeFile(path, readFile(shot) & readFile(good))
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let s = openSession(path)
      defer: discard s.close()
      doAssert s.file.recordCount == 2 and s.len == Segments + 1
      doAssert s.file.traceKeys(s.len - 1).firstSampleUs == some(segStart(Segments - 1)),
        "only the first record's map was checked"

    block recordsWithDifferentClockUnits:
      let dir = fx.dir / "mixed-units"
      createDir(dir)
      writeFile(dir / "gps.nif", mapText("us GPS"))
      writeFile(dir / "utc.nif", mapText("us UTC").replace("clock-test", "utc-clock")
        .replace("manufacturer 77", "manufacturer 78").replace("vendorClock", "otherClock"))
      let load = loadVendorFolders(@[VendorFolder(dir: dir, origin: voProject)])
      doAssert load.registry.maps.len == 2, $load.problems
      publishVendors(load.registry)
      defer: publishVendors(VendorRegistry())
      let utcRecord = rec / "utc-part.sgd"
      makeRecording(utcRecord, [segStart(6), segStart(7)], manufacturer = 78)
      let pair = rec / "mixed-units.sgd"
      writeFile(pair, readFile(good) & readFile(utcRecord))
      let s = openSession(pair)
      defer: discard s.close()
      doAssert s.file.recordCount == 2
      for i in 0..<s.len:
        doAssert s.file.traceKeys(i).firstSampleUs == some(segStart(i)),
          "wrong clock for trace " & $(i + 1)

    block six_segments_are_one_receiver:
      let c = segmentClock(f, gps)
      doAssert c.fromHeaders and c.leftOut == 0
      for i in 0 ..< Segments:
        doAssert c.times[i] == toPosixSeconds(segStart(i)), "start of " & $i & ": " & $c.times[i]
        doAssert c.receivers[i] == 0, "receivers " & $c.receivers
      let streams = planOf(f, c)
      doAssert streams.receiverCount == 1, "receivers " & $streams.receiverCount
      doAssert streams.overlaps.len == 0
      let window = SliceWindow(startMs: -20.0, lengthMs: 40.0)
      let shot = initSliceShot(toPosixSeconds(BaseUs + 90_000), 1.0)
      let plan = planSlices(streams, [shot], window, soShotRecords, saNearest)
      doAssert plan.receiverCount == 1 and plan.timingIssues.len == 0

    block the_dialog_facts_follow_the_clock:
      # what the dialog shows: one component, one recording, not six receivers
      let with = describeRecording(planRecording(addr f, good, 2.0, gps))
      doAssert with.ready and with.kind == rkReceiverContinuous, $with
      doAssert with.components == 1 and with.segments == Segments and with.boundaries == 5, $with
      doAssert abs(with.lastTime - with.firstTime - 6 * 40 * 0.002) < 1e-6, $with
      let without = describeRecording(planRecording(addr f, good, 2.0, VendorRegistry()))
      doAssert without.components == Segments and without.segments == Segments, $without

    block without_the_map_the_keys_are_used:
      let c = segmentClock(f, VendorRegistry())
      doAssert not c.fromHeaders and c.leftOut == 0 and c.times.len == 0
      doAssert planOf(f, c).receiverCount == Segments, "N receivers of one trace each"

    block gps_and_utc_differ_by_the_leap_seconds:
      let g = segmentClock(f, gps)
      let u = segmentClock(f, utc)
      doAssert u.fromHeaders
      let want = float64(GpsEpochUs - Leap * 1_000_000) / 1e6
      for i in 0 ..< Segments:
        doAssert abs((g.times[i] - u.times[i]) - want) < 1e-3,
          "start differs by " & $(g.times[i] - u.times[i]) & " s, not " & $want
      let raw = gpsStarts()[0]
      doAssert abs(u.times[0] - float64(raw) / 1e6) < 1e-6, "UTC is used as is"
      doAssert gpsMicrosToUtcMicros(raw) == BaseUs, "the leap seconds are 18"

    block a_trace_without_the_field_is_left_out:
      var raw = gpsStarts()
      raw[2] = 0
      let path = rec / "one-missing.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let c = segmentClock(g, gps)
      doAssert c.fromHeaders and c.leftOut == 1, "left out " & $c.leftOut
      doAssert c.times[2].isNaN, "the time is NaN, not the keys' time"
      doAssert c.times[3] == toPosixSeconds(segStart(3))
      let streams = planOf(g, c)
      doAssert streams.untimed == @[2], "untimed " & $streams.untimed
      var none = gpsStarts()
      for v in none.mitems: v = 0
      let path2 = rec / "none.sgd"
      makeRecording(path2, none)
      var h = openSeismic(path2, keys = true)
      defer: h.close()
      let d = segmentClock(h, gps)
      doAssert not d.fromHeaders and d.leftOut == 0, "no trace had the field"

    block another_unit_or_a_wild_value_falls_back:
      let other = registryOf(fx.dir / "feet", "ft")
      let c = segmentClock(f, other)
      doAssert not c.fromHeaders, "a unit that is no time was used"
      var raw = gpsStarts()
      raw[1] = high(int64) - 5
      raw[4] = -3
      let path = rec / "wild.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let d = segmentClock(g, gps)
      doAssert d.fromHeaders and d.leftOut == 2, "left out " & $d.leftOut

    block starts_closer_than_a_trace_are_an_overlap:
      # (equal starts are two channels now, not an overlap)
      var raw = gpsStarts()
      raw[3] = raw[2] + 20_000
      let path = rec / "overlap.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let streams = planOf(g, segmentClock(g, gps))
      doAssert streams.receiverCount == 1 and streams.overlaps.len >= 1,
        "overlaps " & $streams.overlaps.len

    block the_cut_equals_the_model:
      # Shots at 90 ms and 250 ms: windows of 40 ms from 20 ms before, across
      # the boundaries at 80 ms and 240 ms. Fails when the clock is unused.
      let jobs = initJobs()
      let outDir = fx.dir / "out"
      createDir(outDir)
      let shots = shotsAt([90_000'i64, 250_000])
      let opts = initCutOptions(40.0, -20.0)
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let dest = outDir / "cut.sgd"
      let got = runCut(jobs, f, good, dest, shots, opts)
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      doAssert got.res.components == 1, "components " & $got.res.components
      doAssert got.res.segmentsFromHeaders and got.res.segmentsWithoutTime == 0
      doAssert "Segment times were read from the trace headers." in got.res.lines
      doAssert got.res.timingIssues == 0 and got.res.overlapsMismatched == 0
      sameSessionKeys(dest)
      var o = openSeismic(dest, keys = true)
      defer: o.close()
      doAssert o.len == 2
      for s in 0 .. 1:
        let shotUs = shots.shots[s].timeUs
        let zero = o.recordTimeZeroUs(s)
        # Time zero is the shot. The channel set states the start, so a reader
        # sees the first sample 20 ms before it.
        doAssert zero.isSome, "time zero of record " & $s
        doAssert zero.get == shotUs, "time zero of record " & $s & ": " & $zero.get
        let first = o.traceKeys(s).firstSampleUs
        doAssert first.isSome, "first sample of record " & $s
        doAssert first.get == shotUs - 20_000,
          "first sample of record " & $s & ": " & $first.get
        let g0 = int((shotUs - 20_000 - BaseUs + DtUs div 2) div DtUs)
        let got = samplesOf(o, s)
        doAssert got.len == 20
        for j in 0 ..< 20:
          doAssert got[j] == float32(g0 + j), "record " & $s & " sample " & $j & ": " &
            $got[j] & " vs " & $(g0 + j)

    block the_result_counts_the_traces_without_a_time:
      var raw = gpsStarts()
      raw[5] = 0
      let path = rec / "missing-last.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let got = runCut(initJobs(), g, path, fx.dir / "out" / "cut2.sgd",
        shotsAt([90_000'i64]), initCutOptions(40.0, -20.0))
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      doAssert got.res.segmentsWithoutTime == 1
      doAssert "1 trace has no start time in its headers and was left out." in got.res.lines,
        $got.res.lines
      # the trace left out does not replace the data of segment 1 (record 0 at 90 ms)
      var o = openSeismic(fx.dir / "out" / "cut2.sgd", keys = true)
      defer: o.close()
      let s0 = samplesOf(o, 0)
      for j in 0 ..< s0.len:
        doAssert s0[j] == float32(35 + j), "sample " & $j & ": " & $s0[j]

    block three_like_typed_components_keep_their_channels:
      # 3 channels x 2 segments at one station, all of one component code
      var raw: seq[int64]
      for seg in 0 .. 1:
        for c in 0 .. 2: raw.add gpsOf(segStart(seg))
      let path = rec / "comp.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let c = segmentClock(g, gps)
      doAssert c.receivers[0] == c.receivers[3] and c.receivers[1] == c.receivers[4] and
        c.receivers[2] == c.receivers[5], $c.receivers
      doAssert c.receivers[0] != c.receivers[1] and c.receivers[1] != c.receivers[2], $c.receivers
      doAssert c.unevenChannels == 0
      doAssert planOf(g, c).receiverCount == 3
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let got = runCut(initJobs(), g, path, fx.dir / "out" / "comp.sgd",
        shotsAt([60_000'i64]), initCutOptions(40.0, -20.0))
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      doAssert got.res.components == 3, "components " & $got.res.components
      var o = openSeismic(fx.dir / "out" / "comp.sgd", keys = true)
      defer: o.close()
      doAssert o.len == 3, "traces " & $o.len
      for t in 0 .. 2:
        let v = samplesOf(o, t)
        doAssert v.len == 20 and v[0] == float32(t * 40 + 20) and v[19] == float32(t * 40 + 39),
          "trace " & $t & ": " & $v

    block uneven_channels_are_counted:
      # three traces at the first start time, two at the second
      let raw = @[gpsOf(segStart(0)), gpsOf(segStart(0)), gpsOf(segStart(0)),
        gpsOf(segStart(1)), gpsOf(segStart(1))]
      let path = rec / "uneven.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      doAssert segmentClock(g, gps).unevenChannels == 1

    block a_channel_that_misses_a_segment_refuses_the_cut:
      # three like-typed channels of one station, the second missing its third segment: the
      # later channel would take its place, so no record is written
      var raw: seq[int64]
      for seg in 0 ..< 5:
        for c in 0 ..< 3:
          if not (seg == 2 and c == 1): raw.add gpsOf(segStart(seg))
      let path = rec / "s7.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let facts = describeRecording(planRecording(addr g, path, 2.0, gps))
      doAssert facts.kind == rkReceiverContinuous and facts.unevenChannels == 1, $facts
      doAssert cutRefusal(facts) == "The channels of one component type at a station cannot " &
        "be told apart and one of them misses a segment, so the records cannot be " &
        "assembled safely.", cutRefusal(facts)
      let dest = fx.dir / "out" / "s7.sgd"
      let got = runCut(initJobs(), g, path, dest, shotsAt([190_000'i64]),
        initCutOptions(40.0, -20.0))
      doAssert got.st == jsFailed and "cannot be told apart" in got.res.reason, got.res.reason
      doAssert not fileExists(dest)

    block like_typed_geophones_with_a_hydrophone_one_missing_a_segment:
      # a hydrophone and three geophones of one type; the third channel misses segment 1
      var raw: seq[int64]
      var sensors: seq[uint8]
      for seg in 0 ..< 4:
        for c in 0 ..< 4:
          if not (seg == 1 and c == 2):
            raw.add gpsOf(segStart(seg))
            sensors.add [1'u8, 2, 2, 2][c]
      let path = rec / "u5b.sgd"
      makeRecording(path, raw, sensor = sensors)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let facts = describeRecording(planRecording(addr g, path, 2.0, gps))
      doAssert facts.unevenChannels == 1 and cutRefusal(facts).len > 0, $facts
      # all four channels present in every segment: the cut goes on
      var even: seq[int64]
      for seg in 0 ..< 4:
        for c in 0 ..< 4: even.add gpsOf(segStart(seg))
      makeRecording(rec / "u5.sgd", even, sensor = [1'u8, 2, 2, 2, 1, 2, 2, 2, 1, 2, 2, 2,
        1, 2, 2, 2])
      var h = openSeismic(rec / "u5.sgd", keys = true)
      defer: h.close()
      let ok = describeRecording(planRecording(addr h, rec / "u5.sgd", 2.0, gps))
      doAssert ok.unevenChannels == 0 and cutRefusal(ok) == "", $ok

    block the_kind_looks_at_the_first_starts_and_the_cut_at_all:
      # twelve segments of one receiver, the tenth ten samples late: the dialog's facts (the
      # first KindStarts starts) say continuous, the cut places every segment and refuses
      var raw: seq[int64]
      for seg in 0 ..< 12:
        raw.add gpsOf(segStart(seg) + (if seg == 9: 10 * DtUs else: 0))
      let path = rec / "late.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let plan = planRecording(addr g, path, 2.0, gps)
      doAssert describeRecording(plan).kind == rkReceiverContinuous
      let all = describeRecording(plan, AllStarts)
      doAssert all.kind == rkReceiverSliced and all.offTrace == 10, $all
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let dest = fx.dir / "out" / "late.sgd"
      let got = runCut(initJobs(), g, path, dest, shotsAt([90_000'i64]),
        initCutOptions(40.0, -20.0))
      doAssert got.st == jsFailed and "time-sliced receiver gather" in got.res.reason,
        got.res.reason
      doAssert not fileExists(dest)

    block type_codes_of_zero_still_tell_the_channels_apart:
      # three channels of one station, every sensor type 0, four segments
      var raw: seq[int64]
      for seg in 0 ..< 4:
        for c in 0 ..< 3: raw.add gpsOf(segStart(seg))
      let path = rec / "zeros.sgd"
      makeRecording(path, raw, sensor = [0'u8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let facts = describeRecording(planRecording(addr g, path, 2.0, gps))
      doAssert facts.kind == rkReceiverContinuous and facts.components == 3, $facts
      doAssert facts.unevenChannels == 0, $facts

    block records_keep_the_order_of_the_file:
      # station 102 for every recorded segment, then station 101, each a geophone Z (sensor
      # 2), a hydrophone (1) and a geophone X (3). Station by station, so the receiver does
      # not change from trace to trace. Every record is still 102 Z, 102 H, 102 X, 101 Z,
      # 101 H, 101 X, also after a dropout.
      var raw: seq[int64]
      var sensors: seq[uint8]
      var points: seq[int32]
      let present = [0, 1, 3, 4] # segment 2 was not recorded
      for point in [102'i32, 101]:
        for seg in present:
          for sensor in [2'u8, 1, 3]:
            raw.add gpsOf(segStart(seg))
            sensors.add sensor
            points.add point
      let path = rec / "order.sgd"
      makeRecording(path, raw, sensor = sensors, points = points)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let clock = segmentClock(g, gps)
      let perStation = present.len * 3
      for row in 0 ..< raw.len:
        doAssert clock.receivers[row] == (row div perStation) * 3 + row mod 3,
          "row " & $row & ": " & $clock.receivers
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let dest = fx.dir / "out" / "order.sgd"
      # shots at the start of segments 0, 3 and 4 (the one after the dropout)
      let got = runCut(initJobs(), g, path,
        dest, shotsAt([20_000'i64, 20_000 + 3 * 80_000, 20_000 + 4 * 80_000]),
        initCutOptions(40.0, -20.0))
      doAssert got.st == jsDone, got.error & " / " & got.res.reason
      var o = openSeismic(dest, keys = true)
      defer: o.close()
      doAssert o.len == 18, "traces " & $o.len
      let segmentIndex = [0, 2, 3] # the position of the shot's segment among those recorded
      for shot in 0 ..< 3:
        for t in 0 ..< 6:
          let source = (t div 3) * perStation + segmentIndex[shot] * 3 + t mod 3
          let v = samplesOf(o, shot * 6 + t)
          doAssert v[0] == float32(source * 40), "shot " & $shot & " trace " & $t & ": " & $v[0]

    block traces_without_a_station_are_not_merged:
      var raw: seq[int64]
      for c in 0 ..< 6: raw.add gpsOf(segStart(0))
      let path = rec / "nostation.sgd"
      makeRecording(path, raw, noStation = true)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let c = segmentClock(g, gps)
      doAssert c.fromHeaders
      doAssert planOf(g, c).receiverCount == 6, "receivers " & $planOf(g, c).receiverCount
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let got = runCut(initJobs(), g, path, fx.dir / "out" / "nostation.sgd",
        shotsAt([30_000'i64]), initCutOptions(40.0, -20.0))
      # no receiver line and point and one segment each: a shot gather, refused before
      # any output
      doAssert got.st == jsFailed, "the cut was not refused"
      doAssert "shot gather" in got.res.reason, got.res.reason
      doAssert not fileExists(fx.dir / "out" / "nostation.sgd")

    block no_declaring_map_means_no_header_pass:
      # a map that applies but names no start time field, and one that names it
      # for another format, are not read for the clock
      let other = registryOf(fx.dir / "feet2", "ft")
      doAssert startFieldDeclared(f, gps)
      doAssert not startFieldDeclared(f, VendorRegistry())
      var bare = VendorRegistry()
      let text = "(.nif27)\n(vendormap \"bare\" (version 1) (match (format segd))\n" &
        "  (target (kind block) (type 0xB0) (where traceHeader) (name other)\n" &
        "    (field somethingElse (at 1) (enc i64))))\n"
      createDir(fx.dir / "bare")
      writeFile(fx.dir / "bare" / "bare.nif", text)
      let load = loadVendorFolders(@[VendorFolder(dir: fx.dir / "bare", origin: voProject)])
      doAssert load.registry.maps.len == 1, $load.problems
      doAssert not startFieldDeclared(f, load.registry)
      doAssert not segmentClock(f, load.registry).fromHeaders
      doAssert other.maps.len == 1
      for reg in [VendorRegistry(), load.registry, other]:
        publishVendors(reg)
        defer: publishVendors(VendorRegistry())
        sameSessionKeys(good)
      var opened = openSeismic(good, keys = true)
      defer: opened.close()
      for reg in [VendorRegistry(), load.registry]:
        doAssert not opened.takeOwnStarts(reg, proc (done, total: int64): bool =
          doAssert false, "a map with no start field read trace headers").changed

    block twelve_traces_with_and_without_their_map:
      var raw: seq[int64]
      for i in 0 ..< 12: raw.add gpsOf(segStart(i))
      let path = rec / "twelve.sgd"
      makeRecording(path, raw)
      var g = openSeismic(path, keys = true)
      defer: g.close()
      let with = describeRecording(planRecording(addr g, path, 2.0, gps))
      doAssert with.kind == rkReceiverContinuous and with.components == 1, $with
      let without = describeRecording(planRecording(addr g, path, 2.0, VendorRegistry()))
      doAssert without.kind == rkReceiverSliced and without.slicedWhy == swSameStart, $without
      publishVendors(VendorRegistry())
      let dest = fx.dir / "out" / "cut3.sgd"
      let got = runCut(initJobs(), g, path, dest, shotsAt([90_000'i64]),
        initCutOptions(40.0, -20.0))
      doAssert got.st == jsFailed, "the cut was not refused"
      doAssert "time-sliced receiver gather" in got.res.reason, got.res.reason
      doAssert "vendor header map" in got.res.reason, got.res.reason
      doAssert not fileExists(dest)

    block sorting_by_time_reads_the_recorders_own_starts:
      # The six segments are in the file latest first, and share the keys' one
      # time: the Time order (core/sorting) puts them earliest first only by the
      # start times of the trace headers, which the panel's reader takes from
      # `segmentClock`. Without the map the traces tie, and stay in the file's
      # order.
      # Seen to fail with the reader not passing `startOf`: the tile held 0 ..< 6.
      var raw = gpsStarts()
      raw.reverse
      let path = rec / "backwards.sgd"
      makeRecording(path, raw)
      proc tileOrder(withMap: bool): seq[int] =
        publishVendors(if withMap: gps else: VendorRegistry())
        var st = initAppState()
        st.apply Command(kind: ckOpen, paths: @[path])
        doAssert st.settle(st.panel(MainPanel).layout.traces == Segments)
        let id = st.findPanel(MainPanel)
        var v = fitAll(st.panel(MainPanel).layout, 800, 600)
        v.traces = Span(lo: -0.5, hi: float64(Segments) - 0.5)
        st.apply Command(kind: ckView, panel: MainPanel, view: v)
        st.apply Command(kind: ckSort, panel: MainPanel,
          order: @[SortKey(field: hfStartTime)])
        let main = st.panel(MainPanel)
        doAssert st.settle(st.tiles(id).len > 0 and not main.pending.isEmpty and
          st.tiles(id).lastTile.request == main.pending and
          st.tiles(id).lastTile.request.gen >= main.orderGen)
        result = st.tiles(id).lastTile.traces
        st.shutdown()
      defer: publishVendors(VendorRegistry())
      doAssert tileOrder(true) == @[5, 4, 3, 2, 1, 0], "with the map"
      doAssert tileOrder(false) == @[0, 1, 2, 3, 4, 5], "without the map"

    block output_sorts_by_the_recorders_own_starts:
      # The same file as the plot's Time order, written with that sort: the
      # traces come out earliest first as the plot shows them (5 ... 0), by
      # the vendor start times, not tied and left in the file's order.
      # Seen to fail with the output job not passing `startOf`: the written
      # file held 0 ..< 6.
      var raw = gpsStarts()
      raw.reverse
      let path = rec / "outsort.sgd"
      makeRecording(path, raw)
      proc written(withMap: bool): seq[int] =
        publishVendors(if withMap: gps else: VendorRegistry())
        var src = openSeismic(path, keys = true)
        defer: src.close()
        let dest = fx.dir / "out" / (if withMap: "sorted-map.sgd" else: "sorted-none.sgd")
        let sink = OutputSink()
        let jobs = initJobs()
        let id = jobs.submit(outputSpec(path, dest), outputWork(addr src, path, dest,
          OutputOptions(format: ofSegd, sortKeys: @[SortKey(field: hfStartTime)]),
          FileEdits(), @[path], addr sink[]))
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
          "the write did not finish"
        doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
        var back = openSeismic(dest, keys = true)
        defer: back.close()
        doAssert back.len == Segments
        for k in 0 ..< Segments: result.add int(samplesOf(back, k)[0]) div SegLen
      defer: publishVendors(VendorRegistry())
      doAssert written(true) == @[5, 4, 3, 2, 1, 0], "with the map"
      doAssert written(false) == @[0, 1, 2, 3, 4, 5], "without the map"

    block queued_source_and_order:
      let path = rec / "queued-sort.sgd"
      makeRecording(path, toSeq(0..<Segments).mapIt(gpsOf(segStart(it))))
      var src = openSeismic(path, keys = true)
      defer: src.close()
      publishVendors(gps)
      defer: publishVendors(VendorRegistry())
      let jobs = initJobs()
      defer: jobs.stop()
      let box = initInbox()
      var rd = newPanelReader(MainPanel, box.poster, jobs.holdRelease)
      defer: rd.stop()
      install()
      defer:
        releaseAll()
        setFsHook(nil)
        setIoHook(nil)
      var source = ReaderSource(gen: 1, file: addr src, path: path, traces: 0..<Segments,
        filter: TraceFilter(seismic: true), order: @[SortKey(field: hfStartTime)])
      fault(path, fkHang, {foHeaders})
      doAssert jobs.hold(path)
      rd.show(source)
      doAssert waitUntil(hung() == 1)
      source.gen = 2
      doAssert jobs.hold(path)
      rd.show(source)
      rd.sortBy(3, @[SortKey(field: hfTrace, descending: true)])
      fault(path, fkFail, {foHeaders})
      var messages: seq[Msg] = @[]
      doAssert waitUntil(block:
        box.drainInto(messages)
        messages.anyIt(it.kind == mkOrder and it.orderGen == 3))
      let i = messages.findIt(it.kind == mkOrder and it.orderGen == 3)
      template reply: untyped = messages[i]
      doAssert reply.sortFailure.text.len == 0 and reply.positions == toSeq(0..<Segments).reversed,
        "the superseded source order answered for the newer order"

    when not defined(windows):
      block unread_start_times:
        const TraceCount = 600
        const Failure = "Could not sort by Start time"
        let path = rec / "sort-retry.sgd"
        let blind = fx.dir / "sort-blind.sgd"
        var raw = toSeq(0..<TraceCount).mapIt(gpsOf(segStart(it)))
        raw[1] = 0
        makeRecording(path, raw)
        copyFile(path, blind)
        let outDir = fx.dir / "sort-out"
        createDir(outDir)
        publishVendors(gps)
        defer: publishVendors(VendorRegistry())
        var st = initAppState(watchEvery = initDuration(hours = 1))
        defer: st.shutdown()
        st.apply Command(kind: ckReopen, reopenPath: path,
          openChoice: OpenChoice(access: acUnmapped))
        template plotPanel: untyped = st.panel(MainPanel)
        doAssert st.settle(st.sessions.len == 1 and plotPanel.shown.len == TraceCount)
        let src = st.sessions[0].filePtr
        doAssert src[].access == faUnmapped
        let prior = @[SortKey(field: hfTrace, descending: true)]
        st.apply Command(kind: ckSort, panel: MainPanel, order: prior)
        let descending = toSeq(0..<TraceCount).reversed
        doAssert st.settle(plotPanel.shown == descending)
        var v = fitAll(plotPanel.layout, 800, 600)
        v.traces = Span(lo: -0.5, hi: 0.5)
        st.apply Command(kind: ckView, panel: MainPanel, view: v)
        let pickBefore = liveTraces(st, st.findPanel(MainPanel), 0)
        doAssert TraceCount - 1 in pickBefore[0] and 0 notin pickBefore[0], $(pickBefore[0])

        install()
        defer:
          releaseAll()
          setFsHook(nil)
          setIoHook(nil)
        let timeOrder = @[SortKey(field: hfStartTime)]
        let orders = [timeOrder, @[SortKey(field: hfChannelSet)] & timeOrder,
          timeOrder & @[vendorKey("firstSampleTime")]]
        for i, order in orders:
          fault(path, fkHang, {foHeaders})
          st.apply Command(kind: ckSort, panel: MainPanel, order: order)
          doAssert waitUntil(hung() == 1), "the Start time sort did not read headers"
          src[].unsafeCache.dropUnpinned()
          if i == 0:
            for t in TraceCount div 2..<TraceCount:
              doAssert not vendorTrace(src[], t, gps).unread
          let swapped = blindReads(path, blind)
          doAssert swapped.len > 0
          block:
            defer: seeAgain(swapped)
            release(path)
            doAssert st.settle(plotPanel.shown.len == TraceCount)
            doAssert plotPanel.shown == descending, "an unread header changed the plot's order"
            let problems = toSeq(st.log.items).filterIt(Failure in it.text)
            doAssert problems.len == i + 1, "expected one Start time failure per request"
            let why = problems[^1].text
            let offset = src[].traceEntry(0).offset + SegdTraceHeaderSize + SegdBlockSize
            doAssert "could not be read at byte " & $offset in why, why
          doAssert plotPanel.layers[0].order == prior, "the failed keys blocked retry"
          doAssert liveTraces(st, st.findPanel(MainPanel), 0) == pickBefore,
            "the FFT picked traces from the failed order"

        st.apply Command(kind: ckSpectrumPanel, onScreen: true)
        let picked = pickBefore[0].mapIt(it + st.sessions[0].base)
        doAssert st.settle(st.spectra[0].traces == picked and
          not st.spectra[0].waiting and st.spectra[0].spectrum.raw.len > 0),
          "the live FFT did not use the retained order"
        st.apply Command(kind: ckSpectrumPanel, onScreen: false)

        doAssert src[].readFailed, "the earlier read did not fail"
        st.apply Command(kind: ckSort, panel: MainPanel, order: orders[^1])
        let sorted = @[0] & toSeq(2..<TraceCount) & @[1]
        doAssert st.settle(plotPanel.shown.len == TraceCount)
        doAssert plotPanel.shown == sorted, "retry did not sort or a trace without a start is not last"
        doAssert toSeq(st.log.items).allIt(it.text.len > 0), "a successful sort logged a failure"

        let messagesBefore = toSeq(st.log.items).len
        for fail in [true, false]:
          fault(path, fkHang, {foHeaders})
          st.apply Command(kind: ckSort, panel: MainPanel, order: timeOrder)
          doAssert waitUntil(hung() == 1)
          st.apply Command(kind: ckSort, panel: MainPanel, order: prior)
          if fail: fault(path, fkFail, {foHeaders})
          else: release(path)
          doAssert st.settle(plotPanel.shown == descending), "the newer order did not win"
          release(path)
          doAssert toSeq(st.log.items).len == messagesBefore,
            "a superseded sort reported a failure"

        let jobs = initJobs()
        defer: jobs.stop()
        let options = OutputOptions(format: ofSegd, sortKeys: timeOrder)
        let dest = outDir / "one.sgd"
        let output = OutputSink()
        for sink in [addr output[], nil]:
          fault(path, fkHang, {foHeaders})
          let one = jobs.submit(outputSpec(path, dest), outputWork(src, path, dest, options,
            FileEdits(), @[path], sink))
          doAssert waitUntil(hung() == 1)
          block:
            src[].unsafeCache.dropUnpinned()
            let swapped = blindReads(path, blind)
            doAssert swapped.len > 0
            defer: seeAgain(swapped)
            doAssert jobs.cancel(one)
            release(path)
            doAssert waitUntil(jobs.info(one).get.state in {jsDone, jsCancelled, jsFailed})
          doAssert jobs.info(one).get.state == jsCancelled
          doAssert toSeq(walkDir(outDir)).len == 0, "Cancel left a partial file"
          if sink != nil:
            doAssert "The sort was stopped." in output.result.reason, output.result.reason
            doAssert output.result.removed, output.result.reason

        # Keep the later header pages resident while the early reads fail.
        src[].unsafeCache.dropUnpinned()
        for t in TraceCount div 2..<TraceCount:
          doAssert not vendorTrace(src[], t, gps).unread
        let swapped = blindReads(path, blind)
        doAssert swapped.len > 0
        defer: seeAgain(swapped)
        for sink in [addr output[], nil]:
          let failed = jobs.submit(outputSpec(path, dest), outputWork(src, path, dest, options,
            FileEdits(), @[path], sink))
          doAssert waitUntil(jobs.info(failed).get.state in {jsDone, jsCancelled, jsFailed})
          let job = jobs.info(failed).get
          doAssert job.state == jsFailed
          doAssert "vendor blocks of the trace cannot be read" in job.error,
            "Output went past the unread headers: " & job.error
          doAssert toSeq(walkDir(outDir)).len == 0, "A read failure left a partial file"
          if sink != nil:
            doAssert "vendor blocks of the trace cannot be read" in output.result.reason,
              output.result.reason
            doAssert output.result.removed, output.result.reason

        let batch = BatchSink()
        let ask = BatchAsk(root: rec, destRoot: outDir, options: options,
          items: @[BatchItem(source: path, relative: path.extractFilename),
            BatchItem(source: good, relative: good.extractFilename)])
        let id = jobs.submit(outputBatchSpec(ask), outputBatchWork(ask, RecordsAccess(),
          @[OpenFile(path: path, file: src)], addr batch[]))
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsCancelled, jsFailed})
        doAssert batch.result.failed == 1 and batch.result.written == 1, $batch.result.items
        doAssert batch.result.items[0].outcome == boFailed
        doAssert "vendor blocks of the trace cannot be read" in batch.result.items[0].why,
          batch.result.items[0].why
        doAssert toSeq(walkDir(outDir)).len == 1

      block sorting_a_cut_file:
        let path = rec / "cut-sort.sgd"
        makeRecording(path, toSeq(0..<600).mapIt(gpsOf(segStart(it))))
        var src = openSeismic(path, keys = true, opts = OpenOptions(access: faMapped))
        defer: src.close()
        publishVendors(gps)
        defer: publishVendors(VendorRegistry())
        let dest = fx.dir / "cut-sort.sgy"
        let jobs = initJobs()
        defer: jobs.stop()
        install()
        defer:
          releaseAll()
          setFsHook(nil)
          setIoHook(nil)
        fault(path, fkHang, {foHeaders})
        let output = OutputSink()
        let id = jobs.submit(outputSpec(path, dest), outputWork(addr src, path, dest,
          OutputOptions(format: ofSegy, sortKeys: @[SortKey(field: hfStartTime)]),
          FileEdits(), @[path], addr output[]))
        doAssert waitUntil(hung() == 1), "the SEG-Y write did not reach the header pass"
        doAssert truncate(path.cstring, Off(src.traceEntry(3).offset)) == 0
        release(path)
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsCancelled, jsFailed})
        doAssert jobs.info(id).get.state == jsFailed
        doAssert "vendor blocks of the trace cannot be read" in output.result.reason and
          "was cut short" in output.result.reason, output.result.reason
        doAssert output.result.removed and not fileExists(dest) and
          toSeq(walkFiles(dest & ".part-*")).len == 0
        setFsHook(nil)
        var checks = 0
        doAssertRaises JobCancelledError:
          discard vendorStartsOf(addr src, path, proc (): bool =
            inc checks
            result = checks == 4) # Three checks during the pass, then one before using its result.

  echo "tsegmentclock ok"

when isMainModule:
  main()
