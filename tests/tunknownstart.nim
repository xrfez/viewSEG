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
## called `ensureKeys` itself was named ("keys read past the start rule").

import std/[assertions, macros, math, options, os, sequtils, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import parseSEG/segd/[reader, writer, headers, samples]
import parseSEG/io/diskio
import processSEG/pipeline
from processSEG/adapters import chunkMeta
import processSEG/core/[basic, rows, types, workspace]
import viewSEG/core/[command, correlateread, edits, filejobs, filesystem, firstbreaks,
  inbox, jobs, leapfile, outputjobs, panels, receivergather, recordingkind, recordingprobe,
  references, session, sorting, state, unknownstart]
import viewSEG/core/app/pickstate {.all.}
import viewSEG/core/records/[pickstore, queries, storeprotocol]
import utils/[fixtures, waiting]

const
  Samples = 32
  RawReads = ["traceKeysInto", "headerKeysInto", "ensureKeys"]
    ## the calls that give keys with the unknown delays parseSEG found
  Station = (line: 20.0, point: 10.0) ## the receiver of every trace `writeRecord` makes

proc writeRecord(path: string; sets: array[3, int]; day = 60) =
  # `day`: the record's day of the year.
  var r = SegdRecord(layout: slRev2, format: some(sd8058),
    revision: SegdRevision(major: 2, minor: 1), traceCount: 3)
  r.gh1 = SegdGeneralHeader1(fileNumber: 5, formatCode: ord(sd8058), year: 26,
    additionalGhBlocks: 1, julianDay: day, baseScanInterval16: 32, recordType: 8,
    recordLength: BcdAllF, scanTypesPerRecord: 1, channelSetsPerScanType: 1)
  r.gh2 = some(SegdGeneralHeader2(extFileNumber: 5, revisionMajor: 2, revisionMinor: 1,
    extRecordLength: 2 * Samples, blockNumber: 2))
  r.scanTypes = @[SegdScanType(layout: slRev2, descriptors: @[
    SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1, endTime: Samples,
      channelCount: 3, channelType: 1, traceHeaderExtensions: 1)])]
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

func rawReads(source: string): seq[string] =
  # The lines of `source` that name one of `RawReads`, in any spelling Nim accepts. A
  # comment after code counts, so a string that holds a `#` cannot hide a call.
  result = @[]
  for line in source.splitLines:
    if not line.strip.startsWith('#'):
      for word in line.split(AllChars - IdentChars):
        for name in RawReads:
          if nimIdentNormalize(word) == nimIdentNormalize(name): result.add(line.strip)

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
  doAssert mail.len == 1 and mail[0].kind == mkGathered
  doAssert not mail[0].gathered.isNil, mail[0].gatherSaid
  result = mail[0].gathered

proc correlated(raw: string; limit: int64): tuple[count: int; unknown: seq[int]; view: bool] =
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

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "in")
    let path = fx.dir / "in" / "unknown.sgd"
    let control = fx.dir / "in" / "zero.sgd"
    writeRecord(path, [1, 2, 1])
    writeRecord(control, [1, 1, 1])
    let jobs = initJobs()
    defer: jobs.stop()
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
      doAssert mail.len == 1 and mail[0].kind == mkTraceRead and mail[0].readKeys.t0Ms == 0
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
      doAssert g.len == 6 and g.gatherSource(0) == early and g.gatherSource(5) == control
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
          let got = raw.correlated(limit)
          doAssert got.view == (limit == 1)
          doAssert got.count == unknown.len and got.unknown == unknown,
            name & " limit " & $limit & ": " & $got
      markWorkerThread() # the opens below are a worker's, not the app state's thread's

    block rawReadsStayInOnePlace:
      for form in ["  f.ensureKeys()", "let k = headerKeysInto(f, 0..1, keys)",
          "f[].trace_keysInto(0..1, keys) # read", "from parseSEG import ensureKeys"]:
        doAssert rawReads(form).len == 1, "not seen: " & form
      doAssert rawReads("  ## as `ensureKeys` does\n  file.prepareKeys()").len == 0
      let src = currentSourcePath().parentDir.parentDir / "src"
      var found: seq[string] = @[]
      for file in walkDirRec(src):
        if file.endsWith(".nim"):
          let rel = file.relativePath(src).replace('\\', '/')
          for line in rawReads(readFile(file)):
            if rel != "viewSEG/core/unknownstart.nim": found.add(rel & ": " & line)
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

when isMainModule:
  main()
