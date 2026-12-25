## SEG-D records of one shot, their auxiliary traces first, whose headers state the source
## in the general header: what a survey join meets. Rev 1 and 2.1 state its station and no
## coordinate or unit, Rev 3 a position too, in metres.

import std/options
import parseSEG
import fixtures

const
  Record* = 300
  SweepLen* = 60
  Receivers* = 4
  HeaderX* = OriginX + 1000.0 ## where the headers put the source; a survey has it elsewhere
  Clock = 1_700_000_000.0

type
  Kind* = enum
    rev1 = "Rev 1"
    rev21 = "Rev 2.1"
    rev3 = "Rev 3"

proc sweep*(): seq[float32] =
  result = newSeq[float32](SweepLen)
  for i in 0 ..< SweepLen: result[i] = float32((i * i) mod 17) - 8'f32

proc samplesFor*(channel: int; aux: bool): seq[float32] =
  ## The sweep: at sample 0 of an auxiliary trace, later on a seismic one.
  result = newSeq[float32](Record)
  let at = if aux: 0 else: 10 * channel
  for i, v in sweep(): result[at + i] = v

proc keysFor*(channel: int; aux: bool): TraceKeys =
  ## A trace of record 7 with the header's source; a seismic one has a receiver.
  result = initTraceKeys()
  (result.record, result.channel) = (float64(SegdRecordNo), float64(channel))
  (result.time, result.t0Ms, result.intervalUs) = (Clock, 0.0, DtMs * 1000)
  (result.srcLine, result.srcPoint, result.srcIndex) = (SrcLine, FirstSrcPoint, 1'i16)
  (result.srcX, result.srcY, result.srcZ) = (HeaderX, OriginY, 5.0)
  result.status = if aux: tsAuxiliary else: tsLive
  if not aux:
    (result.rcvLine, result.rcvPoint) = (RcvLine, FirstRcvPoint + float64(channel - 1))
    (result.rcvX, result.rcvY, result.rcvZ) = (OriginX, OriginY, 5.0)

proc writeRev3(path: string; aux: int) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: DtMs * 1000,
    numSamples: Record))
  for i in 0 ..< aux + Receivers:
    let isAux = i < aux
    let channel = if isAux: i + 1 else: i - aux + 1
    w.writeTrace(keysFor(channel, isAux), samplesFor(channel, isAux),
      channelType = (if isAux: sctOther else: sctSeismic))
  let log = w.close()
  doAssert log.len == 0, $log

proc writeOlder(path: string; kind: Kind; aux: int) =
  ## Rev 1 and 2.1: the headers have the source's station, no coordinate and no unit.
  let fmt = sd8058
  let (major, minor) = if kind == rev1: (1'u8, 0'u8) else: (2'u8, 1'u8)
  var r = SegdRecord(layout: slRev2, format: some(fmt),
    revision: SegdRevision(major: major, minor: minor))
  r.gh1 = SegdGeneralHeader1(fileNumber: SegdRecordNo, formatCode: ord(fmt), year: 26,
    additionalGhBlocks: 2, julianDay: 311, hour: 12, minute: 30, second: 5,
    manufacturerCode: 9, baseScanInterval16: 32, recordType: 8, recordLength: BcdAllF,
    scanTypesPerRecord: 1, channelSetsPerScanType: 2, skewBlocks: 0,
    extendedHeaderBlocks: 0, externalHeaderBlocks: 0)
  r.gh2 = some SegdGeneralHeader2(extFileNumber: SegdRecordNo, revisionMajor: major,
    revisionMinor: minor, extRecordLength: uint32(Record * int(DtMs)), blockNumber: 2)
  r.sourceHeaders = @[SegdGeneralHeaderN(sourceLineNumber: SrcLine,
    sourcePointNumber: FirstSrcPoint, sourcePointIndex: 1, blockNumber: 3, sourceSetNumber: 1)]
  var sets: seq[SegdChannelSetDescriptor]
  for (number, code, count) in [(1, 2, aux), (2, 1, Receivers)]:
    sets.add SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: number,
      endTime: uint16(Record * int(DtMs) div 2), channelCount: count, channelType: uint8(code),
      gainControl: 3, traceHeaderExtensions: 1, verticalStack: 1, arrayForming: 1)
  r.scanTypes = @[SegdScanType(layout: slRev2, descriptors: sets)]
  var traces: seq[SegdTrace]
  for i in 0 ..< aux + Receivers:
    let isAux = i < aux
    let channel = if isAux: i + 1 else: i - aux + 1
    var t = SegdTrace(layout: slRev2, index: i, numSamples: Record)
    t.header = SegdTraceHeader(fileNumber: SegdRecordNo, scanTypeNumber: 1,
      channelSetNumber: (if isAux: 1 else: 2), traceNumber: channel, traceHeaderExtensions: 1)
    t.ext1 = some(if isAux: SegdTraceHeaderExt1(samplesPerTrace: Record)
      else: SegdTraceHeaderExt1(receiverLineNumber: int32(RcvLine),
        receiverPointNumber: int32(FirstRcvPoint) + int32(channel - 1), receiverPointIndex: 1,
        samplesPerTrace: Record, sensorType: 2))
    t.samples = newSeq[byte](dataBytes(fmt, Record))
    encodeSamples(fmt, samplesFor(channel, isAux), t.samples)
    traces.add t
  r.traceCount = traces.len
  var sink = openDiskSink(path)
  try:
    let log = writeSegd(sink, SegdData(records: @[SegdRecordData(record: r, traces: traces)]))
    doAssert log.count(sevError) + log.count(sevFatal) == 0, $log
  finally:
    sink.close()

proc writeRecord*(path: string; kind: Kind; aux: int) =
  if kind == rev3: writeRev3(path, aux) else: writeOlder(path, kind, aux)

proc source*(k: TraceKeys): string =
  ## The source as text: NaN equals NaN there.
  $(k.srcLine, k.srcPoint, k.srcIndex, k.srcX, k.srcY, k.srcZ)

proc oneSource*(f: SeismicFile; want: TraceKeys; what: string) =
  for t in 0 ..< f.len:
    doAssert f.traceKeys(t).source == want.source, what & ": trace " & $t & " has source " &
      f.traceKeys(t).source & ", not " & want.source
