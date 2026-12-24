## An undescribed SEG-D channel set has no start delay. Compare its trace with a
## described one starting at zero, including a reread and a cached open.
##
## Without the fallback, the receiver time was NaN, power gain skipped the row,
## a 6 ms pick fell outside nan to nan and both forms of each key read returned NaN.
## Dropping the reread fallback left the stored start NaN. Saving the index after
## substitution lost the unknown delay. Forcing 8 ms at the writer changed the output.
## Applying the fallback unconditionally erased known delays. Counting every trace
## marked known zeros, and ignoring the raw session lost the correlated view's count.
## Always saving a scan rewrote its cache. Skipping the cancellation check after
## reading the headers posted the cancelled file. Leaving the probe's keys raw
## hid a recording whose delays were all unknown. Skipping the fallback when
## building missing keys broke the end-to-end times.
##
## A receiver gather and a correlated copy are made of keys that already read 0. Without
## the source's indices the gather's first rows were all known ("gather row 1") and the
## copy of three unknown traces said 0, where the view of the same file said 3. An output
## that only made its missing keys kept the NaN ("output keys 0", sorted "output keys 1").
## Without a phase of its own the reading of the headers ran as "indexing". A job that
## called `ensureKeys` itself was named ("keys read past the start rule"). Scanning whole
## lines flagged "trailing comment" and "quoted identifier" and missed "after block comment".
## Without the unknown start in the details, the header column, copied text and agent
## replies omitted the notice. Without the open and output notes, the counts were absent,
## including after the leap-second reread. Treating a source-header copy as a
## conversion failed "source-header output count".
## With the log still saying how the start was written, the layout file's like-source
## SEG-Y omitted "3 traces have an unknown start time (drawn from 0)." (its bytes
## 109-110 already held 700).
## With the keys' 0 handed to referenceDelay, the shifted reference's bytes 109-110
## were -100 and RefDelayUnread was not said. With "as displayed" after the start
## note, the copied data header was "start time unknown (drawn from 0) as displayed".

import std/[assertions, json, math, options, os, sequtils, sets, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import parseSEG/segd/[reader, writer, headers, samples]
import parseSEG/io/diskio
import processSEG/pipeline
from processSEG/adapters import chunkMeta
import processSEG/core/[rows, types, workspace]
import viewSEG/core/[command, correlateread, edits, filejobs, filesystem, firstbreaks,
  inbox, jobs, leapfile, outputbatch, outputjobs, panels, receivergather, recordingkind,
  recordingprobe,
  references, session, state, unknownstart]
import viewSEG/core/app/pickstate {.all.}
import viewSEG/core/records/[pickstore, queries, storeprotocol]
from viewSEG/core/flows/geometry import takeGathered
from viewSEG/core/records/storethread import RecordsAccess
from viewSEG/remote/tools import askTraceHeaders, headersAnswer, stateReport, Frontend
from viewSEG/core/headers import TraceDetail
from viewSEG/view/headerviews import dataText, noIntervalText, tableText, traceLabel, traceTable
from viewSEG/view/outputlog import logText, RunRecord
import utils/[fixtures, waiting]

const
  Samples = 32
  RawReads = ["traceKeysInto", "headerKeysInto", "ensureKeys"]
    ## the calls that give keys with the unknown delays parseSEG found
  Station = (line: 20.0, point: 10.0) ## the receiver of every trace `writeRecord` makes

proc writeRecord(path: string; sets: openArray[int]; day = 60) =
  # `day`: the record's day of the year.
  var r = SegdRecord(layout: slRev2, format: some(sd8058),
    revision: SegdRevision(major: 2, minor: 1), traceCount: sets.len)
  r.gh1 = SegdGeneralHeader1(fileNumber: 5, formatCode: ord(sd8058), year: 26,
    additionalGhBlocks: 1, julianDay: day, baseScanInterval16: 32, recordType: 8,
    recordLength: BcdAllF, scanTypesPerRecord: 1, channelSetsPerScanType: 1)
  r.gh2 = some(SegdGeneralHeader2(extFileNumber: 5, revisionMajor: 2, revisionMinor: 1,
    extRecordLength: 2 * Samples, blockNumber: 2))
  r.scanTypes = @[SegdScanType(layout: slRev2, descriptors: @[
    SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1, endTime: Samples,
      channelCount: sets.len, channelType: 1, traceHeaderExtensions: 1)])]
  var traces: seq[SegdTrace] = @[]
  for i, number in sets:
    var t = SegdTrace(layout: slRev2, index: i, numSamples: Samples)
    t.header = SegdTraceHeader(fileNumber: 5, scanTypeNumber: 1, channelSetNumber: number,
      traceNumber: 1, traceHeaderExtensions: 1)
    t.ext1 = some(SegdTraceHeaderExt1(receiverLineNumber: 20, receiverPointNumber: 10,
      receiverPointIndex: 1, samplesPerTrace: Samples, sensorType: 2))
    var data: array[Samples, float64]
    for j in 0..<Samples: data[j] = float64(j + 1)
    t.samples = newSeq[byte](dataBytes(sd8058, Samples))
    encodeSamples(sd8058, data, t.samples)
    traces.add(t)
  let sink = openDiskSink(path)
  defer: sink.close()
  let log = writeSegd(sink, SegdData(records: @[SegdRecordData(record: r, traces: traces)]))
  doAssert log.len == 0, $log

proc writeLate(path: string) =
  # One trace of the same receiver whose first sample is at 8 ms.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: Samples))
  var k = initTraceKeys()
  (k.status, k.record, k.channel) = (tsLive, 9.0, 1.0)
  (k.rcvLine, k.rcvPoint) = (Station.line, Station.point)
  (k.intervalUs, k.t0Ms, k.time) = (2000.0, 8.0, 1_700_000_000.0)
  w.writeTrace(k, newSeq[float32](Samples))
  doAssert w.close().len == 0, "the late file was not written"

proc storedDelay(path: string; trace: int): int =
  ## Bytes 109-110 of trace `trace`, as a signed 16-bit big-endian value.
  var f = openSeismic(path)
  let at = int(f.traceEntry(trace).offset) + 108
  f.close()
  let bytes = readFile(path)
  let u = int(uint8(bytes[at])) shl 8 or int(uint8(bytes[at + 1]))
  if u >= 32768: u - 65536 else: u

proc writeMovedDelay(path: string) =
  # Three traces whose bytes 109-110 hold 700, and a Layout stanza that gives
  # those bytes another name, so the delay reads as unknown.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  w.addTextStanza("SEG", "Layout",
    """<segy-layout><entry name="other2" byte="109" type="int2"/></segy-layout>""",
    "text/xml")
  for i in 0 .. 2:
    var data = newSeq[float32](Samples)
    for j in 0 ..< Samples: data[j] = float32(j + 1)
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs, k.t0Ms) = (7.0, float64(i + 1), 2000.0, 700.0)
    if i == 1: (k.traceCode, k.status) = (5'i16, tsAuxiliary)
    else: (k.traceCode, k.status) = (1'i16, tsLive)
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "the layout file was not written"

proc writeSweep(path: string) =
  # Eight samples at the layout file's interval, shorter than its record.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  var k = initTraceKeys()
  (k.intervalUs, k.status, k.traceCode) = (2000.0, tsLive, 1'i16)
  var data = newSeq[float32](8)
  for j in 0 ..< 8: data[j] = float32(j + 1)
  w.writeTrace(k, data)
  doAssert w.close().len == 0, "the sweep was not written"

proc writeVibrator(path: string; unknown: openArray[int]) =
  # Three traces of one described channel set, then those of `unknown` renamed to a set the
  # record does not describe. A correlated copy can be written of this file's channel types.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: Samples,
    time: 1_700_000_000.0))
  for i in 0..2:
    var k = initTraceKeys()
    (k.status, k.record, k.channel) = (tsLive, 7.0, float64(i + 1))
    (k.intervalUs, k.t0Ms, k.time) = (2000.0, 0.0, 1_700_000_000.0)
    var data = newSeq[float32](Samples)
    for j in 0..<Samples: data[j] = float32(j + 1)
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "the vibrator file was not written"
  var f = openSeismic(path, keys = true)
  let entries = f.index.entries
  f.close()
  var bytes = readFile(path)
  for i in unknown: bytes[int(entries[i].offset) + 3] = '\x02' # the set's number, BCD
  writeFile(path, bytes)

func normName(s: string): string =
  ## Nim's identifier equality: the first character as it is, the rest without
  ## case and underscores. An operator is kept as it is.
  if s.len == 0 or s[0] notin IdentStartChars: return s
  result = $s[0]
  for c in s.toOpenArray(1, s.high):
    if c != '_': result.add c.toLowerAscii

func codeNames(s: string): HashSet[string] =
  ## The identifiers the Nim code `s` uses (comments, doc comments and string
  ## and character literals left out), normalized.
  result = initHashSet[string]()
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '#':
      let (opener, closer) = if s.continuesWith("##[", i): ("##[", "]##") else: ("#[", "]#")
      if s.continuesWith(opener, i):
        var depth = 1
        i += opener.len
        while i < s.len:
          if s.continuesWith(opener, i):
            inc depth
            i += opener.len
          elif s.continuesWith(closer, i):
            dec depth
            i += closer.len
            if depth == 0: break
          else: inc i
      else:
        while i < s.len and s[i] != '\n': inc i
    elif s.continuesWith("\"\"\"", i):
      i += 3
      while i < s.len and not s.continuesWith("\"\"\"", i): inc i
      i += 3
      while i < s.len and s[i] == '"': inc i
    elif c == '"':
      let raw = i > 0 and s[i - 1] in IdentChars
      inc i
      while i < s.len and s[i] != '"' and s[i] != '\n':
        if s[i] == '\\' and not raw: inc i
        inc i
      inc i
    elif c == '\'':
      if i > 0 and s[i - 1] in IdentChars:
        inc i # a literal's type suffix: 1'u8
      else:
        inc i
        if i < s.len and s[i] == '\\': inc i
        while i < s.len and s[i] != '\'' and s[i] != '\n': inc i
        inc i
    elif c == '`':
      let e = s.find('`', i + 1)
      if e < 0: i = s.len
      else:
        result.incl normName(s[i + 1 ..< e])
        i = e + 1
    elif c in IdentStartChars:
      let start = i
      while i < s.len and s[i] in IdentChars: inc i
      result.incl normName(s[start ..< i])
    elif c in Digits:
      while i < s.len and s[i] in IdentChars: inc i
    else:
      inc i

func rawReads(source: string): seq[string] =
  let names = codeNames(source)
  for name in RawReads:
    if normName(name) in names: result.add name

proc run(jobs: Jobs; work: sink JobWork) =
  let id = jobs.submit(JobSpec(title: "Trace times", lane: jlInteractive), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  let info = jobs.info(id).get
  doAssert info.state == jsDone, info.error

proc opened(jobs: Jobs; path, cache: string): Session =
  let box = initInbox()
  jobs.run(openWork(path, box.poster, cache))
  var mail: seq[Msg] = @[]
  box.drainInto(mail)
  result = nil
  for msg in mail:
    if msg.kind == mkOpened: result = msg.session
  doAssert not result.isNil

proc gain(s: Session): seq[float32] =
  let layer = Layer(display: DisplaySettings(gain: dgExponential, timeGain: tgPower, power: 1))
  let plan = layer.displayPipeline(gkShot).compile(float32, 2.0, Samples, recordSamples = Samples)
  var ws = initWorkspace()
  ws.reserve(plan)
  let samples = s.file.readTraces(1..1)
  result = newSeq[float32](Samples)
  for i in 0..<Samples: result[i] = float32(samples[0, i])
  plan.apply(rowBlock(result, 1, Samples), chunkMeta(s.file, 1..1, dtMs = 2.0), ws)

proc gathered(jobs: Jobs; files: openArray[string]): Session =
  # The receiver gather of `files` at `Station`.
  var ask = GatherAsk(line: Station.line, point: Station.point, component: AnyComponent)
  for path in files: ask.files.add(GatherFile(path: path, size: getFileSize(path)))
  let box = initInbox()
  jobs.run(gatherWork(ask, box.poster))
  var mail: seq[Msg] = @[]
  box.drainInto(mail)
  doAssert mail.len == 1
  doAssert mail[0].kind == mkGathered
  doAssert not mail[0].gathered.isNil, mail[0].gatherSaid
  result = mail[0].gathered

const
  UnknownWords = "unknown (drawn from 0)"
  OpenWords = "pair.sgd: the start time of 1 of 2 traces is not known; they are drawn from 0."
  OutputWords = "1 trace has an unknown start time (drawn from 0)."

proc body(reply: string): JsonNode =
  parseJson(parseJson(reply)["content"][0]["text"].getStr)

proc inspectStarts(st: var AppState; s: Session; traces: seq[int]; missing: openArray[int];
    failures: var seq[string]; label: string) =
  st.apply Command(kind: ckSelect, traces: traces.mapIt(s.base + it), mode: smReplace)
  st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders, ipTraceSamples})
  doAssert st.settle(not st.inspection.waiting and st.inspection.answer.traces.len == traces.len)
  let details = st.inspection.answer.traces
  let table = traceTable(details)
  let report = st.stateReport(Frontend(), """{"parts":["headers"]}""").body
  let read = report["headers"]["trace"]["read"]
  doAssert read.len == details.len
  doAssert table.columns.len == details.len
  for i, d in details:
    doAssert d.trace == traces[i] and d.problem.len == 0, d.problem
    let unknown = d.trace in missing
    if (UnknownWords in traceLabel(d, false)) != unknown:
      failures.add label & " trace " & $d.trace & " details"
    if (UnknownWords in table.columns[i]) != unknown:
      failures.add label & " trace " & $d.trace & " header column"
    if (UnknownWords in tableText(table, i)) != unknown:
      failures.add label & " trace " & $d.trace & " copied headers"
    if (UnknownWords in dataText(details, i)) != unknown:
      failures.add label & " trace " & $d.trace & " copied data"
    var call = st.askTraceHeaders($(%*{"trace": d.id}))
    doAssert st.settle(st.headersAnswer(call))
    let answer = call.answer.body
    for (kind, reply) in [("state reply", read[i]), ("headers reply", answer)]:
      let saysUnknown = if unknown:
        reply.hasKey("startTime") and reply["startTime"].getStr == UnknownWords
      else: not reply.hasKey("startTime")
      if not saysUnknown: failures.add label & " trace " & $d.trace & " " & kind

proc correlated(raw: string; limit: int64; missing: openArray[int]): tuple[count: int; unknown: seq[
    int]; view: bool] =
  # What the correlated session of `raw` says of its starts, asked for as the user does.
  # Above `limit` bytes the session is a view of the raw file, else a copy.
  var st = initAppState(watchEvery = initDuration(hours = 1))
  defer: discard st.shutdown()
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  st.rememberFilesIn(raw.parentDir / "config")
  st.setCorrelateLimit(limit)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: raw)
  doAssert st.settle(st.sessions.len == 1 and st.referencesLoaded), "the raw file was not opened"
  let name = raw.extractFilename & $limit
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: name,
    trace: st.sessions[0].base, fromMs: 0, toMs: 8))
  doAssert st.settle(st.references.entries.anyIt(it.name == name)), "the sweep was not stored"
  for e in st.references.entries:
    if e.name == name: st.apply Command(kind: ckSelectReference, refId: e.id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.jobs.active.len == 0 and
    (not st.correlateOn or st.sessions.anyIt(it.derived))) and st.correlateOn,
    "no correlated record: " & st.log.mapIt(it.text).join(" / ")
  result = (0, @[], false)
  for s in st.sessions:
    if s.derived:
      (result.count, result.view) = (s.unknownStartCount, s.isCorrelatedView)
      for t in 0..<s.len:
        doAssert s.file.traceKeys(t).t0Ms == 0
        if s.startUnknown(t): result.unknown.add(t)
      var failures: seq[string]
      st.inspectStarts(s, toSeq(0..<s.len), missing, failures, "correlated")
      doAssert failures.len == 0, failures.join(", ")

func pick(s: Session): string =
  let breaks = FirstBreaks(state: bkDone, pickMs: @[0.0, 2.0, 4.0], dtMs: 2)
  let target = markTarget(true, StoreId(1), ssReady, "", PanelId(1), true, s, fsConfirmed,
    ContentId(1), true, true, breaks)
  let cmd = Command(kind: ckPickVerdict, origin: coAgent, trace: s.base + 1,
    pickMs: some(6.0), reason: "first arrival")
  result = target.pickWords(cmd)
  if result.len == 0:
    doAssert target.markOf(cmd, 1, 1).pickMs == cmd.pickMs

proc converted(jobs: Jobs; file: ptr SeismicFile; path, dest: string;
    options = OutputOptions(format: ofSegy)): float64 =
  let sink = OutputSink()
  jobs.run(outputWork(file, path, dest, options, FileEdits(), @[path], addr sink[]))
  var f = openSeismic(dest, keys = true)
  defer: f.close()
  doAssert f.len == 3
  result = f.traceKeys(1).t0Ms

proc times(s: Session): seq[float64] =
  let plan = planRecording(s.filePtr, s.path, 2.0, VendorRegistry())
  doAssert plan.receivers[1] == plan.receivers[2]
  result = plan.endToEndTimes()

var reading, resume: Gate

proc pauseAtHeaders(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foHeaders:
    reading.open()
    discard waitUntil(resume.isOpen)

proc cancelOpen(jobs: Jobs; path: string) =
  let box = initInbox()
  reading.close()
  resume.close()
  setFsHook(pauseAtHeaders)
  defer:
    resume.open()
    setFsHook(nil)
  let id = jobs.submit(JobSpec(title: "Open", lane: jlInteractive), openWork(path, box.poster))
  doAssert waitUntil(reading.isOpen)
  let phase = jobs.info(id).get.progress.phase
  doAssert phase == "reading the records and headers", "phase: " & phase
  doAssert jobs.cancel(id)
  resume.open()
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  doAssert not box.hasMail, "cancelled open posted its file"

proc checkStarts(s: Session) =
  doAssert s.unknownStartCount == 1 and s.startUnknown(1), "unknown trace not tracked"
  doAssert not s.startUnknown(0) and not s.startUnknown(2)
  doAssert not s.startUnknown(-1) and not s.startUnknown(3)
  doAssert s.file.traceKeys(1).t0Ms == 0, "stored start"

proc spoken(jobs: Jobs; root: string) =
  let path = root / "in" / "pair.sgd"
  let known = root / "in" / "known.sgd"
  let both = root / "in" / "both.sgd"
  writeRecord(path, [1, 2])
  writeRecord(known, [1, 1])
  writeRecord(both, [2, 2])
  var st = initAppState(watchEvery = initDuration(hours = 1))
  defer: discard st.shutdown()
  st.rememberFilesIn(root / "spokenConfig")
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  var failures: seq[string]
  for file in [path, known]:
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: file)
    doAssert st.settle(st.shownFile(0) >= 0 and st.sessions[st.shownFile(0)].path == file)
    let s = st.sessions[st.shownFile(0)]
    if file == path:
      if st.log.mapIt(it.text).count(OpenWords) != 1: failures.add "opening message"
      st.inspectStarts(s, @[0, 1], [1], failures, "mixed file")
      let leaps = currentLeapTable()
      defer: useLeapTable(leaps)
      let revision = s.keysRevision
      st.apply Command(kind: ckAddLeap, leapYear: 2027, leapMonth: 1, leapStep: 1)
      doAssert st.settle(s.keysRevision > revision), "no reread"
      if st.log.mapIt(it.text).count(OpenWords) != 1: failures.add "message after reread"
      st.inspectStarts(s, @[0, 1], [1], failures, "reread")
    else:
      if st.log.anyIt(it.text.startsWith("known.sgd: the start time")):
        failures.add "known-file message"
      st.inspectStarts(s, @[0, 1], [], failures, "known file")
  let gather = jobs.gathered([path])
  st.takeGathered(Msg(job: NoJob, kind: mkGathered, gathered: gather))
  doAssert gather.len == 2
  let missing = toSeq(0..<gather.len).filterIt(gather.gatherSourceTrace(it) == 1)
  doAssert missing.len == 1
  st.inspectStarts(gather, @[0, 1], missing, failures, "receiver gather")
  let sink = BatchSink()
  let ask = BatchAsk(root: path.parentDir, destRoot: root / "spokenOutput",
    options: OutputOptions(format: ofSegy), items: @[
      BatchItem(source: path, relative: path.extractFilename),
      BatchItem(source: known, relative: known.extractFilename),
      BatchItem(source: both, relative: both.extractFilename)])
  jobs.run(outputBatchWork(ask, RecordsAccess(), @[], addr sink[]))
  doAssert sink.result.written == 3, $sink.result
  if OutputWords notin sink.result.items[0].lines: failures.add "output count"
  if OutputWords notin logText(RunRecord(), sink.result, [0'i64, 0, 0]):
    failures.add "exported log count"
  if sink.result.items[1].lines.anyIt("unknown start time" in it):
    failures.add "known-file output count"
  if "2 traces have an unknown start time (drawn from 0)." notin
      sink.result.items[2].lines:
    failures.add "plural output count"
  let live = jobs.opened(path, "")
  defer: discard live.close()
  for (drop, killed) in [(false, 1), (true, 1), (true, 0)]:
    var edits: FileEdits
    discard edits.change(teKilled, [killed], on = true)
    var held = ask
    held.destRoot = root / ("spokenHeld" & $drop & $killed)
    held.items = @[ask.items[0]]
    held.options.dropKilled = drop
    let saved = BatchSink()
    jobs.run(outputBatchWork(held, RecordsAccess(), @[OpenFile(path: path, file: live.filePtr,
      edits: edits, unknownStarts: live.unknownIndicesPtr)], addr saved[]))
    doAssert saved.result.written == 1, $saved.result
    doAssert saved.result.writtenTraces == (if drop: 1 else: 2)
    if (OutputWords in saved.result.items[0].lines) == (drop and killed == 1):
      failures.add "held file output count with drop " & $drop & ", killed " & $killed
    var written = openSeismic(saved.result.items[0].destination, keys = true)
    defer: written.close()
    for t in 0..<written.len:
      doAssert written.traceKeys(t).t0Ms == 0
  var copied = ask
  copied.destRoot = root / "spokenCopy"
  copied.items = @[ask.items[0]]
  copied.options.format = ofSegd
  let saved = BatchSink()
  jobs.run(outputBatchWork(copied, RecordsAccess(), @[], addr saved[]))
  doAssert saved.result.written == 1, $saved.result
  doAssert saved.result.writtenTraces == 2
  if OutputWords notin saved.result.items[0].lines:
    failures.add "source-header output count"
  var headersCopy = openSeismic(saved.result.items[0].destination, keys = true)
  defer: headersCopy.close()
  doAssert headersCopy.len == 2
  doAssert headersCopy.traceKeys(1).t0Ms.isNaN, "the original delay header was changed"
  doAssert failures.len == 0, failures.join(", ")

proc layoutKept(jobs: Jobs; root: string) =
  ## A SEG-Y whose Layout stanza gives bytes 109-110 another meaning, written
  ## like its source: those bytes stay 700 and the log says only the count.
  createDir(root / "layoutIn")
  let src = root / "layoutIn" / "layout.sgy"
  writeMovedDelay(src)
  for t in 0 .. 2: doAssert storedDelay(src, t) == 700, "source byte " & $t
  var raw = openSeismic(src, keys = true)
  defer: raw.close()
  doAssert raw.traceKeys(0).t0Ms.isNaN, "the layout still reads a delay"
  let sink = BatchSink()
  let ask = BatchAsk(root: src.parentDir, destRoot: root / "layoutOut",
    options: OutputOptions(format: ofSegy),
    items: @[BatchItem(source: src, relative: src.extractFilename)])
  jobs.run(outputBatchWork(ask, RecordsAccess(), @[], addr sink[]))
  doAssert sink.result.written == 1, $sink.result
  let dest = sink.result.items[0].destination
  var held = 0
  for t in 0 .. 2:
    let got = storedDelay(dest, t)
    if got != 700: inc held
  doAssert held == 0, "layout output changed bytes 109-110"
  const sentence = "3 traces have an unknown start time (drawn from 0)."
  doAssert sentence in sink.result.items[0].lines, sink.result.items[0].lines.join(" | ")

proc layoutShifted(jobs: Jobs; root: string) =
  ## The same file, its reference trace delayed by 100 ms, written correlated
  ## like its source: bytes 109-110 stay 700 and RefDelayUnread is said.
  createDir(root / "shiftIn")
  let src = root / "shiftIn" / "layout.sgy"
  writeMovedDelay(src)
  let sweep = root / "sweep.sgy"
  writeSweep(sweep)
  let sink = BatchSink()
  let ask = BatchAsk(root: src.parentDir, destRoot: root / "shiftOut",
    options: OutputOptions(format: ofSegy),
    items: @[BatchItem(source: src, relative: src.extractFilename)],
    correlate: BatchCorrelate(on: true, name: "sweep", path: sweep,
      projectMarks: @[AuxMarkEntry(position: 1, marked: true, ms: 100.0)]))
  jobs.run(outputBatchWork(ask, RecordsAccess(), @[], addr sink[]))
  doAssert sink.result.written == 1, $sink.result
  let dest = sink.result.items[0].destination
  doAssert storedDelay(dest, 1) == 700, "reference bytes " & $storedDelay(dest, 1)
  doAssert RefDelayUnread in sink.result.items[0].lines, sink.result.items[0].lines.join(" | ")

proc labelOrder() =
  ## "as displayed" stands before the unknown-start note.
  var d = TraceDetail(trace: 1, startUnknown: true, displayed: true, samples: @[1.0'f32],
    dtMs: 2.0, t0Ms: 0.0, intervalKnown: true)
  let text = dataText([d])
  doAssert "Trace 2 as displayed — start time unknown (drawn from 0)" in text, text
  doAssert noIntervalText(1) == "The file gives no sample interval for Trace 2: the " &
    "times count its samples, 1 ms each."

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "in")
    let path = fx.dir / "in" / "unknown.sgd"
    let control = fx.dir / "in" / "zero.sgd"
    writeRecord(path, [1, 2, 1])
    writeRecord(control, [1, 1, 1])
    let jobs = initJobs()
    defer: jobs.stop()
    jobs.spoken(fx.dir)
    let cache = indexCacheFile(fx.dir / "cache", path)
    let zero = jobs.opened(control, "")
    defer: discard zero.close()
    let s = jobs.opened(path, cache)
    defer: discard s.close()
    var raw = openSeismic(path, keys = true, opts = OpenOptions(cache: cache))
    defer: raw.close()
    doAssert raw.fromCache and raw.traceKeys(1).t0Ms.isNaN, "cache lost unknown delay"
    doAssert zero.unknownStartCount == 0
    let expected = zero.times()
    doAssert expected[0] > 0 and expected[2] > expected[1] and expected[1] > expected[0]
    let gained = zero.gain()
    doAssert gained[1] != 2.0
    doAssert zero.pick() == ""
    let written = jobs.converted(zero.filePtr, control, fx.dir / "zero.sgy")
    doAssert written == 0, "output delay"
    for pass in 0..1:
      s.checkStarts()
      doAssert s.times() == expected, "receiver times"
      doAssert s.gain() == gained, "power gain"
      let why = s.pick()
      doAssert why.len == 0, why
      doAssert jobs.converted(s.filePtr, path, fx.dir / ($pass & ".sgy")) == written, "output delay"
      if pass == 0:
        let box = initInbox()
        jobs.run(leapRereadWork(s.filePtr, path, s.id, jobs.holdRelease, box.poster))

    block decoded:
      var lazy = openSeismic(path)
      defer: lazy.close()
      doAssert not lazy.hasKeys
      var keys: array[2, TraceKeys]
      lazy.readTraceKeys([1, 0], keys)
      doAssert keys[0].t0Ms == 0, "array decode"
      lazy.readTraceKeys(0..1, keys)
      doAssert keys[1].t0Ms == 0, "range decode"
      s.file.readHeaderKeys([2, 1], keys)
      doAssert keys[1].t0Ms == 0, "header array"
      s.file.readHeaderKeys(1..2, keys)
      doAssert keys[0].t0Ms == 0, "header range"
      let box = initInbox()
      jobs.run(traceHeadersWork(addr lazy, path, s.size, 1, box.poster))
      var mail: seq[Msg] = @[]
      box.drainInto(mail)
      doAssert mail.len == 1
      doAssert mail[0].kind == mkTraceRead and mail[0].readKeys.t0Ms == 0
      let made = planRecording(addr lazy, path, 2.0, VendorRegistry())
      doAssert made.endToEndTimes() == expected, "late keys"

    block lateOutput:
      # A file handed to the output without its keys: the job makes them.
      for i, options in [OutputOptions(format: ofSegy),
          OutputOptions(format: ofSegy, sortKeys: @[SortKey(field: hfChannel)])]:
        var lazy = openSeismic(path)
        defer: lazy.close()
        doAssert not lazy.hasKeys
        let dest = fx.dir / ("late" & $i & ".sgy")
        doAssert jobs.converted(addr lazy, path, dest, options) == written, "output delay"
        doAssert lazy.hasKeys and lazy.traceKeys(1).t0Ms == 0, "output keys " & $i

    block gather:
      # The record read last is the earliest, so its traces are the gather's first rows.
      let early = fx.dir / "in" / "early.sgd"
      writeRecord(early, [1, 2, 1], day = 59)
      let g = jobs.gathered([control, early])
      defer: discard g.close()
      doAssert g.len == 6
      doAssert g.gatherSource(0) == early and g.gatherSource(5) == control
      for t in 0..<g.len:
        doAssert g.startUnknown(t) == (g.gatherSource(t) == early and g.gatherSourceTrace(t) == 1),
          "gather row " & $t
      doAssert g.unknownStartCount == 1, "gather count " & $g.unknownStartCount
      let known = jobs.gathered([control])
      defer: discard known.close()
      doAssert known.len == 3 and known.unknownStartCount == 0

    block gatherStartsElsewhere:
      # Drawn as a start at 0 on an axis from 8 ms, and still said to be unknown.
      let late = fx.dir / "in" / "late.sgd"
      writeLate(late)
      let g = jobs.gathered([late, path])
      defer: discard g.close()
      doAssert g.len == 4 and g.unknownStartCount == 1
      for t in 0..<g.len:
        doAssert g.file.traceKeys(t).t0Ms == 8, "gather start"
        if g.startUnknown(t):
          doAssert g.gatherSource(t) == path and g.gatherSourceTrace(t) == 1
          doAssert g.sourceSpan(t).a == 0
          let x = g.file.readTraces(t..t)
          doAssert x[0, 0] == 5 and x[0, Samples - 5] == Samples and x[0, Samples - 1] == 0,
            "samples not shifted from 0 ms"

    block correlation:
      for (name, unknown) in [("three", @[0, 1, 2]), ("one", @[1]), ("none", @[])]:
        let raw = fx.dir / "in" / (name & ".sgd")
        raw.writeVibrator(unknown)
        for limit in [MaxPrepareBytes, 1'i64]:
          let got = raw.correlated(limit, unknown)
          doAssert got.view == (limit == 1)
          doAssert got.count == unknown.len and got.unknown == unknown,
            name & " limit " & $limit & ": " & $got
      markWorkerThread() # the opens below are a worker's, not the app state's thread's

    block rawReadsStayInOnePlace:
      for form in ["  f.ensureKeys()", "let k = headerKeysInto(f, 0..1, keys)",
          "f[].trace_keysInto(0..1, keys) # read", "from parseSEG import ensureKeys"]:
        doAssert rawReads(form).len == 1, "not seen: " & form
      doAssert rawReads("  ## as `ensureKeys` does\n  file.prepareKeys()").len == 0
      var failures: seq[string]
      for (label, code, count) in [
          ("trailing comment", "file.prepareKeys() # wraps ensureKeys", 0),
          ("quoted identifier", "echo \"ensureKeys\"", 0),
          ("escaped quote", "echo \"quoted \\\" ensureKeys\"", 0),
          ("raw string", "echo r\"a \"\" ensureKeys\"", 0),
          ("multiline string", "echo \"\"\"\nensureKeys\n\"\"\"", 0),
          ("nested block comment", "#[ from disk #[ nested ]#\nensureKeys ]#", 0),
          ("after block comment", "#[ from disk ]# file.ensureKeys()", 1),
          ("after doc block", "##[ from disk ]## file.ensureKeys()", 1),
          ("after a string with a hash", "echo \"#\"; file.ensureKeys()", 1)]:
        if rawReads(code).len != count: failures.add label
      doAssert failures.len == 0, failures.join(", ")
      let src = currentSourcePath().parentDir.parentDir / "src"
      var found: seq[string] = @[]
      for file in walkDirRec(src):
        if file.endsWith(".nim"):
          let rel = file.relativePath(src).replace('\\', '/')
          for name in rawReads(readFile(file)):
            if rel != "viewSEG/core/unknownstart.nim": found.add(rel & ": " & name)
      doAssert found.len == 0, "keys read past the start rule:\n" & found.join("\n")
      doAssert rawReads(readFile(src / "viewSEG/core/unknownstart.nim")).len > 0

    block lateSession:
      let late = newSession(path, openSeismic(path))
      defer: discard late.close()
      late.checkStarts()

    block cacheHit:
      let cached = jobs.opened(path, cache)
      defer: discard cached.close()
      doAssert cached.file.fromCache
      cached.checkStarts()

    block scan:
      let dir = fx.dir / "scan"
      let index = indexCacheFile(dir, path)
      let fresh = openScanSession(path, dir, nil)
      defer: discard fresh.close()
      fresh.checkStarts()
      var file = openSeismic(path, keys = true, opts = OpenOptions(cache: index))
      defer: file.close()
      doAssert file.fromCache and file.traceKeys(1).t0Ms.isNaN, "scan cache lost unknown delay"
      setLastModificationTime(index, fromUnix(1_700_000_000))
      let saved = getLastModificationTime(index)
      let hit = openScanSession(path, dir, nil)
      defer: discard hit.close()
      doAssert hit.file.fromCache and getLastModificationTime(index) == saved, "scan rewrote cache"
      hit.checkStarts()

    block memory:
      var file = openSeismicBytes(raw.copyBytes(0, int(s.size)), path, keys = true)
      file.mindex.keys[0].t0Ms = -12.5
      file.mindex.keys[2].t0Ms = 8.0
      let held = newSession(path, file)
      defer: discard held.close()
      doAssert held.file.traceKeys(0).t0Ms == -12.5 and held.file.traceKeys(2).t0Ms == 8.0,
        "known delays changed"
      held.checkStarts()
      let built = initCorrelateView(held.filePtr, [1.0'f32, -1, 1, -1], 2.0, [])
      doAssert built.refusal.len == 0, built.refusal
      let view = held.asCorrelatedView(built.view)
      defer: discard view.close()
      doAssert view.unknownStartCount == 1, "view lost unknown delay"
      view.checkStarts()

    block otherOpens:
      let direct = openSession(path)
      defer: discard direct.close()
      direct.checkStarts()
      let probe = kindOfFile(path, VendorRegistry())
      doAssert probe.outcome == poKnown and probe == kindOfFile(control, VendorRegistry())
      let all = fx.dir / "in" / "all.sgd"
      writeRecord(all, [2, 2, 2])
      doAssert kindOfFile(all, VendorRegistry()) == probe, "probe lost all traces"
      doAssert readReferenceFile(all) == readReferenceFile(control)
      let every = openSession(all)
      defer: discard every.close()
      doAssert every.unknownStartCount == 3
      for i in 0..<every.len:
        doAssert every.startUnknown(i) and every.file.traceKeys(i).t0Ms == 0
    jobs.cancelOpen(path)
    jobs.layoutKept(fx.dir)
    jobs.layoutShifted(fx.dir)
    labelOrder()

when isMainModule:
  main()
