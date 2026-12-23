## A background job writes many files of one folder as SEG-Y or SEG-D, one
## file at a time, with that file's saved edits, and never the sources. A
## mirrored write keeps the sub folder. A killed trace is left out and a
## reversed trace is negated, in the file that has those edits only. A flat
## write that would reuse a name fails that file. A destination inside the
## source folder is refused before anything is written. One file the drive
## will not read is recorded and the rest are written. A cancel after the
## first file leaves that file and no part file.
##
## A vendor sort key that a file has no field of is said in that file's lines, as in one file's
## run. Seen to fail: with the batch dropping the writer's lines, `unknownVendorKey` found no note.
##
## The saved edits are those a run of the program kept in its records database (made with a
## real run, read by the batch through the access of another): applied when the file's stamp
## confirms them or the hash of every byte does (the file only touched), left out with words when
## the content is another (same size and ends), when none are found, and when the file changed
## while it was opened.
##
## Seen to fail: with the store's edits not applied, "a killed trace was written".
## Seen to fail: with `plain` a byte-identical copy of `edited` at the same
## time, `back.len == src.len` (that kill is this file's too).
## With the previous role words restored, the same reference trace was called
## `the aux reference` with aux 1 and `the recorded reference` with trace 4.
## Appending `of the record` unconditionally repeated it for trace 4.
##
## A chosen pattern replaces the leaf after the open. Seen to fail: with the
## rendered leaf ignored, the one-record file was `one.sgy` not
## `2001.0103.0001.sgy`; with only the first traces compared, shots.sgy was
## written (`a file of two shots was written`); with the clash check left
## off, the second file failed `The destination already exists.` not
## `2001.0103.0001.sgy is already the output of one.sgd.`; with the session
## station used, the name was `0999.sgy`; with signature facts left empty,
## the write failed `Controller is not in this file.`; with no pattern still
## locking the folder, exclusive was not the planned file names. With the
## folder left as given, `/tmp/out/` did not lock `/tmp/out` (`/tmp/out`,
## `/tmp/out/` and `/tmp/out/.` are one lock).
##
## A "Sensor serial" part: with the pattern's kinds not passed on, the file
## failed `Sensor serial is not in this file.`.
##
## A paired `.vib` is named from its `.dat`'s serial, not the folder number, whether or not it is
## the open session. Seen to fail: with `openSignature` given no pair, both writes failed
## `Controller is not in this file.`.
##
## Runs on copies of samples/land/shots.sgy, samples/land/shots.sgd and
## samples/vib/vib_uncorrelated.sgd.
## Without the survey positions card after close, the joined open file failed with
## "the joined batch lost the survey positions card".
## Reading original point keys for every name used the file's own point for a survey write.
## With a second open for rules, the worker opened the source more than once.
## Skipping the join for keep-own lost the rule's kill. Reporting joined positions for
## keep-own changed the batch's position note.
## Keeping the duplicate batch note made workerJoin report original positions twice.
## Ignoring cancellation in the join progress callback let the cancelled row say it joined.
## Leaving the library's raw name error made cutShortName miss the shared cut-short wording.

import std/[assertions, atomics, options, os, sequtils, strutils, tables, times]
when defined(windows):
  from std/winlean import nil
import parseSEG
import parseSEG/model/traceindex
import processSEG/core/basic
import viewSEG/core/[cutfile, edits, filesystem, identity, jobs, join, outputbatch, outputjobs,
  outputnames, panels, signatures, sigtypes, state, threads, tracerules, vendormaps]
from viewSEG/core/references import PilotRule
import viewSEG/core/records/storethread
import utils/[faultyfs, fixtures, records, sensorfiles, sigfiles, vendorfile, waiting]

const root = currentSourcePath().parentDir.parentDir

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc dropDirLink(link: string) =
  ## Removes a directory symlink, not its target. Failure is ignored: cleanup
  ## of a temp link must not fail the test. `removeDir` walks into the target.
  try:
    when defined(windows):
      if winlean.removeDirectoryW(newWideCString(link)) == 0:
        raiseOSError(osLastError(), link)
    else:
      removeFile(link)
  except OSError:
    discard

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

proc partLeft(dir: string): bool =
  if not dirExists(dir): return false
  for kind, path in walkDir(dir):
    if kind == pcDir and partLeft(path): return true
    elif kind == pcFile and ".part-" in path.extractFilename: return true

proc differ(path: string; by = 1) =
  ## Changes one sample of `path` inside the ends the quick identity hashes,
  ## so a copy of the same bytes is a different file and not merely a
  ## different time. The changed byte is a sample's least significant byte, with the bits of
  ## `by` flipped (another `by`, another content).
  var before: Time
  let old = quickIdentity(path, before)
  var f = openSeismic(path)
  let n = f.len
  doAssert n > 0, path
  let size = getFileSize(path)
  var at = -1
  for i in 0 ..< n:
    let e = f.traceEntry(i)
    if e.numSamples < 1: continue
    let lsb = e.offset + int64(e.headerBytes) + 3
    if lsb < 0 or lsb >= size: continue
    if lsb < QuickSpan or lsb >= size - QuickSpan:
      at = int(lsb)
      break
  f.close()
  doAssert at >= 0, "no sample in the ends of " & path
  var raw = readFile(path)
  raw[at] = char(ord(raw[at]) xor by)
  writeFile(path, raw)
  var g = openSeismic(path)
  doAssert g.len == n, "changing a sample broke " & path
  g.close()
  var after: Time
  let now = quickIdentity(path, after)
  doAssert now.size != old.size or now.quick != old.quick,
    "the changed sample did not change the file's identity"

proc runBatch(ask: BatchAsk; access: RecordsAccess; openFiles: seq[OpenFile]):
    tuple[st: JobState; wrote: BatchResult; error: string] =
  let jobs = initJobs()
  let sink = BatchSink()
  let id = jobs.submit(outputBatchSpec(ask), outputBatchWork(ask, access, openFiles, addr sink[]))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the batch did not finish: " & $jobs.state(id)
  let info = jobs.info(id).get
  (info.state, sink.result, info.error)

proc remember(config, path: string; kills: seq[int]; reverses: seq[int] = @[]) =
  ## One run of the program that opens `path`, kills and reverses those traces, and quits
  ## once the edits are in the records database (`<config>/records/records.vsdb`) with the
  ## hash of every byte of the content.
  var st = initAppState()
  st.rememberFilesIn(config)
  doAssert st.settle(st.recordsReady), $st.recordsStatus
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.anyIt(it.path == path and not it.derived) and
    st.shownFile(0) >= 0 and st.decided(path) and not st.remembering(path).looking),
    "not opened: " & path & " (" & $st.recordState(path) & ")"
  let base = st.sessions[st.shownFile(0)].base
  for trace in kills:
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + trace],
      on: true, origin: coWindow)
  for trace in reverses:
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + trace],
      on: true, origin: coWindow)
  doAssert st.settle(st.allWritten and st.jobs.active.len == 0), "the edits were not written"
  st.shutdown()

const LeadMarks = @[AuxMarkEntry(position: 1, marked: true, ms: 500.0)]
  ## the reference trace, the first auxiliary one, shifted 500 ms

var lane: Jobs
var refMaps = 0

proc countRef(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foMapped and path.endsWith("ref.sgy"):
    {.cast(gcsafe).}:
      inc refMaps

proc stopAtSecond(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if back or not phase.startsWith("file 2 of"): return
  discard lane.cancel(id)

proc stopAtJoin(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if not back and phase == "joining the file to the survey":
    discard lane.cancel(id)

proc itemOf(wrote: BatchResult; relative: string): BatchItemResult =
  for it in wrote.items:
    if it.relative == relative: return it
  doAssert false, "no result for " & relative

proc writeSweep(path: string; samples: openArray[float32]; us: float64) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  var k = initTraceKeys()
  k.intervalUs = us
  k.status = tsLive
  k.traceCode = 1
  w.writeTrace(k, @samples)
  doAssert w.close().len == 0, "the reference did not close"

proc writeRecord(path: string; n: int; us: float64) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for i in 0 .. 3:
    var buf = newSeq[float32](n)
    for j in 0 ..< n: buf[j] = float32(j + i + 1)
    var k = initTraceKeys()
    k.record = 7.0
    k.channel = float64(i + 1)
    k.intervalUs = us
    k.t0Ms = 0.0
    if i == 3: (k.traceCode, k.status) = (5'i16, tsAuxiliary)
    else: (k.traceCode, k.status) = (1'i16, tsLive)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "the record did not close"

proc writeSame(source, dest: string; sweep: seq[float32]; dtMs: float64) =
  var file = openSeismic(source, keys = true)
  let opts = OutputOptions(format: ofSegy, correlation: some(OutputCorrelation(
    reference: sweep, referenceDtMs: dtMs, projectMarks: LeadMarks)))
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, FileEdits(), @[source], addr sink[]))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the compared write did not finish"
  doAssert jobs.state(id) == jsDone, jobs.info(id).get.error & " / " & sink.result.reason
  file.close()

proc sameFile(a, b: string; listen: int) =
  var left = openSeismic(a, keys = true)
  var right = openSeismic(b, keys = true)
  doAssert left.len == right.len
  for t in 0 ..< left.len:
    let x = samplesOf(left, t)
    let y = samplesOf(right, t)
    doAssert x.len == listen and y.len == listen, "trace " & $t & " " & $x.len & " vs " & $y.len
    doAssert x == y, "trace " & $t & " differs"
  left.close()
  right.close()

var
  movingPath: string
  movingTo: Time
  movingMain: int
  movingStats: Atomic[int]   ## the batch thread's looks at the file (stats)
  movingOpened: Atomic[bool] ## the session read the file's headers: it is open
  movedAt: Atomic[int]       ## the look the time was moved at; 0 while it was not

proc moveAtStat(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Sets the time of `movingPath` on the batch thread's first look at it once the session
  ## has read its headers (it is open): the look for saved edits, whatever looks the path's
  ## checks make before the open.
  {.cast(gcsafe).}:
    if path == movingPath and getThreadId() != movingMain:
      if op == foHeaders: movingOpened.store(true)
      elif op == foStat:
        let n = movingStats.fetchAdd(1) + 1
        if movingOpened.load and movedAt.load == 0:
          movedAt.store(n)
          setLastModificationTime(path, movingTo)

when defined(posix):
  var changeSource: Atomic[bool]

  proc changeAfterOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
    # The first read of the session's held headers follows its open and stat.
    if op == foHeaders and path.endsWith("/rec.sgd") and changeSource.exchange(false):
      if fileExists(path & ".remove"):
        removeFile(path)
      else:
        try:
          moveFile(path, path & ".moved")
          if fileExists(path & ".replace"): moveFile(path & ".replace", path)
        except IOError as err:
          raise newException(OSError, err.msg, err)

proc main*() =
  block sameFolderLock:
    let shot = OutputPattern(name: "Shot", separator: nsDot,
      parts: @[NamePart(kind: npSrcLine, pad: 4)])
    proc locked(root: string): string =
      let ask = BatchAsk(destRoot: root, pattern: shot,
        items: @[BatchItem(source: "/tmp/in.sgy", relative: "in.sgy")])
      let spec = outputBatchSpec(ask)
      doAssert spec.exclusive.len == 1, $spec.exclusive
      spec.exclusive[0]
    let want = absolutePath("/tmp/out").normalizedPath
    let plain = locked("/tmp/out")
    let slashed = locked("/tmp/out/")
    let dotted = locked("/tmp/out/.")
    doAssert plain == slashed and slashed == dotted, plain & " / " & slashed & " / " & dotted
    doAssert plain == want, plain

  block workerJoin:
    withFixtures fx:
      let sps = fx.surveySps()
      var survey = initSurveyGeometry()
      for path in [sps.s, sps.r, sps.x]: survey.addSps(path)
      let sourceDir = fx.dir / "source"
      createDir(sourceDir)
      let source = sourceDir / "rec.sgd"
      const OwnX = 3210.0
      block input:
        var writer = openSeismicWriter(source, SegdOutputOptions(sampleIntervalUs: 2000,
          numSamples: 8, time: 1_700_000_000.0))
        for channel in 1..2:
          var keys = initTraceKeys()
          (keys.record, keys.channel, keys.intervalUs) = (float64(FirstRecord), float64(channel),
            2000.0)
          (keys.component, keys.sensorType, keys.status) = (1'u8, 1'u8, tsLive)
          (keys.rcvX, keys.rcvY) = (OwnX, 4321.0)
          writer.writeTrace(keys, [float32(channel), 0, 0, 0, 0, 0, 0, 0])
        doAssert writer.close().len == 0
      var held = openSeismic(source, keys = true)
      defer: held.close()
      doAssert held.traceKeys(0).rcvX == OwnX
      doAssert held.applySurvey(survey, overwrite = true) > 0
      let killed = held.traceKeys(1)
      var rules: TraceRules
      doAssert rules.put(TraceRule(station: StationKey(line: killed.rcvLine,
        point: killed.rcvPoint, index: killed.rcvIndex), component: int(killed.component),
        kind: rkKilled, on: true))
      let opened: seq[OpenFile] = @[OpenFile(path: source, file: addr held, edits: FileEdits(),
        signature: SignatureFacts())]
      install()
      defer:
        setFsHook(nil)
        setIoHook(nil)
      let baseAsk = BatchAsk(root: sourceDir, items: @[BatchItem(source: source,
        relative: "rec.sgd")], options: OutputOptions(format: ofSegy, dropKilled: true,
        rules: rules),
        project: BatchProject(survey: addr survey, options: JoinOptions(coordinates: hcReplace)))
      for surveyPositions in [false, true]:
        var ask = baseAsk
        ask.options.writeSessionPositions = surveyPositions
        var heldReads = 0
        for workerOpens in [false, true]:
          ask.destRoot = fx.dir / ("out-" & $surveyPositions & "-" & $workerOpens)
          resetCounts()
          let inputs = if workerOpens: @[] else: opened
          let got = runBatch(ask, RecordsAccess(), inputs)
          doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
          let item = itemOf(got.wrote, "rec.sgd")
          doAssert item.outcome == boWritten, item.why
          doAssert item.droppedTraces == 1, "the rule did not kill by joined station"
          var back = openSeismic(item.destination, keys = true)
          defer: back.close()
          doAssert back.len == 1 and samplesOf(back, 0) == samplesOf(held, 0)
          let wantX = if surveyPositions: held.traceKeys(0).rcvX else: OwnX
          doAssert back.traceKeys(0).rcvX == wantX, "wrong receiver position"
          doAssert ("POSITIONS: from the project's survey" in back.textHeader) == surveyPositions
          let reads = calls(foMapped, source)
          if workerOpens:
            # The writer reads samples from the held map in both cases. Opening the source
            # accounts for exactly one additional mapped read when the worker opens it.
            doAssert reads == heldReads + 1, "the worker opened the source more than once"
            if surveyPositions:
              doAssert BatchJoinedSurvey in item.lines, "the batch changed the position note"
            else:
              doAssert OwnPositionsWritten in item.lines, $item.lines
              doAssert BatchOwnPositions notin item.lines, "original positions were reported twice"
          else:
            heldReads = reads

      block likeKeepOwn:
        var ask = baseAsk
        ask.destRoot = fx.dir / "like-keep-own"
        ask.options.format = ofSegd
        ask.options.dropKilled = false
        ask.options.writeSessionPositions = false
        let got = runBatch(ask, RecordsAccess(), @[])
        let item = itemOf(got.wrote, "rec.sgd")
        doAssert item.outcome == boWritten, item.why
        doAssert PositionsNotWritten in item.lines, $item.lines
        doAssert BatchOwnPositions notin item.lines, "the copy reported original positions twice"

      block cancelJoin:
        var ask = baseAsk
        ask.destRoot = fx.dir / "cancel-join"
        ask.options.writeSessionPositions = true
        ask.items.add BatchItem(source: source, relative: "second.sgd")
        lane = initJobs()
        let sink = BatchSink()
        setJobHook(stopAtJoin)
        defer: setJobHook(nil)
        let id = lane.submit(outputBatchSpec(ask),
          outputBatchWork(ask, RecordsAccess(), @[], addr sink[]))
        doAssert waitUntil(lane.state(id) in {jsDone, jsFailed, jsCancelled}), "no end"
        doAssert lane.state(id) == jsCancelled and sink.result.cancelled, $sink.result
        doAssert sink.result.skipped == 2 and sink.result.written == 0, $sink.result
        for item in sink.result.items:
          doAssert item.outcome == boSkipped and item.why == "Cancelled.", $item
          doAssert BatchJoinedSurvey notin item.lines, "the cancelled join finished planning"
          doAssert not fileExists(item.destination), "a cancelled file was written"
        doAssert not partLeft(ask.destRoot), "a cancelled file left a part"

      when defined(posix):
        let original = readFile(source)
        setFsHook(changeAfterOpen)
        for change in ["rename", "replace", "remove"]:
          var ask = baseAsk
          ask.destRoot = fx.dir / change
          ask.options.writeSessionPositions = false
          if change != "rename": writeFile(source, original)
          if change == "replace": writeFile(source & ".replace", "replacement")
          if change == "remove": writeFile(source & ".remove", "")
          changeSource.store(true)
          let got = runBatch(ask, RecordsAccess(), @[])
          doAssert not changeSource.load, "the path stayed in place after the open"
          if change == "replace":
            doAssert readFile(source) == "replacement"
          else:
            doAssert not fileExists(source)
          doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
          let item = itemOf(got.wrote, "rec.sgd")
          doAssert item.outcome == boWritten, change & ": " & item.why
          doAssert item.droppedTraces == 1, "the rule lost its joined station after " & change
          var back = openSeismic(item.destination, keys = true)
          defer: back.close()
          doAssert back.traceKeys(0).rcvX == OwnX, "wrong receiver position after " & change
          doAssert back.len == 1 and samplesOf(back, 0) == samplesOf(held, 0)
          let sourceCard = back.index.segy.text.card(1)[4..^1].strip
          doAssert sourceCard == "SOURCE: " & source.extractFilename, sourceCard

  let
    land = root / "samples" / "land"
    segy = land / "shots.sgy"
    segd = land / "shots.sgd"
  doAssert fileExists(segy) and fileExists(segd), "samples/land shots are not here"
  let sampleSegy = readFile(segy)
  let sampleSegd = readFile(segd)
  let dir = getTempDir() / ("viewseg-outb-" & $getCurrentProcessId())
  let srcRoot = dir / "src"
  let config = dir / "config"
  createDir(srcRoot / "line1")
  createDir(srcRoot / "other")
  let plain = srcRoot / "shots.sgy"
  let edited = srcRoot / "line1" / "shots.sgy"
  let segdCopy = srcRoot / "other" / "extra.sgd"
  copyFile(segy, plain)
  copyFile(segy, edited)
  copyFile(segd, segdCopy)
  differ(plain)
  let plainBytes = readFile(plain)
  let editedBytes = readFile(edited)
  let segdBytes = readFile(segdCopy)
  var modified: Time
  let id = quickIdentity(edited, modified)
  var plainTime: Time
  let plainId = quickIdentity(plain, plainTime)
  doAssert plainId.size != id.size or plainId.quick != id.quick,
    "plain and edited are one file: the same size and ends"
  var lists: EditLists
  lists.lists[teKilled] = @[0]
  lists.lists[teReversed] = @[1]
  # what a run of the program kept of `edited`: the records database of `config`, read by the
  # batch through the access of a second run
  remember(config, edited, kills = @[0], reverses = @[1])
  var records = initAppState()
  records.rememberFilesIn(config)
  doAssert records.settle(records.recordsReady), $records.recordsStatus
  let access = records.recordsAccess
  doAssert not access.isNone, "the records database is not open"
  let kept = editsAt(config, edited)
  doAssert kept.lists[teKilled] == @[0] and kept.lists[teReversed] == @[1], dumpRows(config)
  let opts = OutputOptions(format: ofSegy, applyReversals: true, dropKilled: true)
  let items = @[
    BatchItem(source: plain, relative: "shots.sgy"),
    BatchItem(source: edited, relative: "line1" / "shots.sgy"),
    BatchItem(source: segdCopy, relative: "other" / "extra.sgd")]

  block unknownVendorKey:
    let dest = dir / "unknownkey"
    let sorted = OutputOptions(format: ofSegy, sortKeys: @[vendorKey("noSuchField")])
    let ask = BatchAsk(root: srcRoot, items: items[0 .. 1], destRoot: dest, options: sorted,
      mirrorFolders: true)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    for relative in ["shots.sgy", "line1" / "shots.sgy"]:
      let item = itemOf(got.wrote, relative)
      doAssert item.outcome == boWritten, relative
      doAssert item.lines.anyIt("'noSuchField'" in it), relative & ": " & item.lines.join("; ")

  block mirrored:
    let dest = dir / "mirror"
    let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest, options: opts,
      mirrorFolders: true)
    let spec = outputBatchSpec(ask)
    doAssert spec.lane == jlBackground
    doAssert spec.reads == @[plain, edited, segdCopy]
    doAssert spec.exclusive == @[dest / "shots.sgy", dest / "line1" / "shots.sgy",
      dest / "other" / "extra.sgy"]
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.reason.len == 0 and not got.wrote.cancelled
    doAssert got.wrote.written == 3 and got.wrote.failed == 0 and got.wrote.skipped == 0
    doAssert $boWritten == "written" and $boFailed == "failed" and $boSkipped == "skipped"
    var src = openSeismic(plain, keys = true)
    var back = openSeismic(dest / "shots.sgy", keys = true)
    doAssert back.len == src.len
    for i in 0 ..< src.len:
      doAssert samplesOf(back, i) == samplesOf(src, i), "an unedited file changed, trace " & $i
      doAssert sameKeys(back.traceKeys(i), src.traceKeys(i)), "keys of an unedited file changed"
    back.close()
    src.close()
    var ed = openSeismic(edited, keys = true)
    var wrote = openSeismic(dest / "line1" / "shots.sgy", keys = true)
    doAssert wrote.len == ed.len - 1, "a killed trace was written"
    var expect = samplesOf(ed, 1)
    reversePolarity(expect)
    doAssert samplesOf(wrote, 0) == expect, "a reversed trace was not negated"
    doAssert samplesOf(wrote, 1) == samplesOf(ed, 2), "a neighbour was reversed or dropped"
    doAssert sameKeys(wrote.traceKeys(0), ed.traceKeys(1))
    let editedItem = itemOf(got.wrote, "line1" / "shots.sgy")
    doAssert editedItem.outcome == boWritten and editedItem.droppedTraces == 1
    doAssert editedItem.writtenTraces == ed.len - 1
    wrote.close()
    ed.close()
    var sgd = openSeismic(segdCopy, keys = true)
    var sgdOut = openSeismic(dest / "other" / "extra.sgy", keys = true)
    doAssert sgdOut.len == sgd.len
    for i in 0 ..< sgd.len:
      doAssert samplesOf(sgdOut, i) == samplesOf(sgd, i), "SEG-D written as SEG-Y, trace " & $i
    sgdOut.close()
    sgd.close()
    doAssert not partLeft(dest)
    doAssert readFile(plain) == plainBytes and readFile(edited) == editedBytes and
      readFile(segdCopy) == segdBytes

  block revisionReachesEveryFile:
    ## Seen to fail: with `revision` not passed on to each file's write, the
    ## SEG-Y files read back as their own revisions, not 0.0.
    let dest = dir / "revised"
    for (format, choice, want) in [(ofSegy, orSegy0, "0.0"), (ofSegd, orSegd31, "3.1")]:
      let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest / $choice,
        options: OutputOptions(format: format, revision: choice), mirrorFolders: true)
      let got = runBatch(ask, access, @[])
      if format == ofSegd:
        # the SEG-D file in the folder is refused, the others are written
        doAssert got.wrote.written == 2 and got.wrote.failed == 1,
          "written " & $got.wrote.written & " failed " & $got.wrote.failed
        doAssert "its own revision" in itemOf(got.wrote, "other" / "extra.sgd").why
      else:
        doAssert got.wrote.written == 3 and got.wrote.failed == 0, got.wrote.reason
      for file in walkDirRec(dest / $choice):
        var f = openSeismic(file, keys = false)
        doAssert $f.summary.revision == want, file & " is " & $f.summary.revision
        f.close()

  block flatClash:
    let dest = dir / "flat"
    let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest, options: opts,
      mirrorFolders: false)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.written == 2 and got.wrote.failed == 1
    let clash = itemOf(got.wrote, "line1" / "shots.sgy")
    doAssert clash.outcome == boFailed
    doAssert "already the output of" in clash.why, clash.why
    doAssert fileExists(dest / "shots.sgy") and fileExists(dest / "extra.sgy")
    doAssert not fileExists(dest / "line1" / "shots.sgy")
    doAssert not partLeft(dest)

  block destInsideSource:
    let dest = srcRoot / "inside"
    let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest, options: opts,
      mirrorFolders: true)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsFailed, "a destination inside the source was written"
    doAssert "inside" in got.wrote.reason, got.wrote.reason
    doAssert "inside" in got.error, got.error
    doAssert got.wrote.written == 0 and got.wrote.items.len == 0
    doAssert not dirExists(dest), "a refused destination was created"
    doAssert readFile(plain) == plainBytes

  block oneUnreadable:
    install()
    defer: releaseAll()
    let badRoot = dir / "bad-src"
    let bad = badRoot / "gone" / "shots.sgy"
    createDir(bad.parentDir)
    copyFile(segy, bad)
    let dest = dir / "bad-out"
    let badItems = @[
      BatchItem(source: plain, relative: "shots.sgy"),
      BatchItem(source: bad, relative: "gone" / "shots.sgy"),
      BatchItem(source: segdCopy, relative: "other" / "extra.sgd")]
    fault(bad, fkFail)
    let ask = BatchAsk(root: badRoot, items: badItems, destRoot: dest, options: opts,
      mirrorFolders: true)
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.written == 2 and got.wrote.failed == 1
    let failed = itemOf(got.wrote, "gone" / "shots.sgy")
    doAssert failed.outcome == boFailed and failed.why.len > 0, failed.why
    doAssert fileExists(dest / "shots.sgy") and fileExists(dest / "other" / "extra.sgy")
    doAssert not dirExists(dest / "gone"), "an empty mirror folder was left"
    doAssert not partLeft(dest)
    doAssert readFile(bad) == sampleSegy

  block cancelAfterFirst:
    let dest = dir / "cancel"
    let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest, options: opts,
      mirrorFolders: true)
    lane = initJobs()
    let sink = BatchSink()
    setJobHook(stopAtSecond)
    defer: setJobHook(nil)
    let id = lane.submit(outputBatchSpec(ask), outputBatchWork(ask, access, @[], addr sink[]))
    doAssert waitUntil(lane.state(id) in {jsDone, jsFailed, jsCancelled}),
      "the cancel did not finish: " & $lane.state(id)
    doAssert lane.state(id) == jsCancelled, "a cancel was not a cancel: " & $lane.state(id) &
      " " & sink.result.reason
    doAssert sink.result.cancelled and sink.result.written == 1
    doAssert sink.result.skipped == 2, "unstarted files were not skipped: " & $sink.result.skipped
    doAssert fileExists(dest / "shots.sgy")
    doAssert not fileExists(dest / "line1" / "shots.sgy")
    doAssert not partLeft(dest)
    doAssert readFile(plain) == plainBytes and readFile(edited) == editedBytes

  block openFileOverridesStore:
    var src = openSeismic(edited, keys = true)
    var passed: FileEdits
    doAssert passed.change(teKilled, [2], true) == 1
    let dest = dir / "open-file"
    createDir(dest)
    let ask = BatchAsk(root: srcRoot, items: @[BatchItem(source: edited,
      relative: "line1" / "shots.sgy")], destRoot: dest, options: opts, mirrorFolders: false)
    var opens: seq[OpenFile] = @[]
    opens.add OpenFile(path: edited, file: addr src, edits: passed, signature: SignatureFacts())
    let got = runBatch(ask, access, opens)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    var back = openSeismic(dest / "shots.sgy", keys = true)
    doAssert back.len == src.len - 1, "the open file's kill was not the one written"
    doAssert samplesOf(back, 0) == samplesOf(src, 0), "the store's kill was applied instead"
    doAssert samplesOf(back, 1) == samplesOf(src, 1), "the store's reversal was applied instead"
    doAssert samplesOf(back, 2) == samplesOf(src, 3), "the passed kill was not left out"
    back.close()
    doAssert src.len > 0, "the passed file was closed"
    src.close()
    doAssert readFile(edited) == editedBytes

  block symlinkedRoot:
    ## Seen to fail: the destination root was resolved only through its parent,
    ## so a root that is itself a symlink to the source was not refused, a root
    ## linked to a sub folder or to the source's parent was not refused, and a
    ## root linked to an unrelated folder failed mirror mode ("No such file or
    ## directory" while creating the mirrored folder).
    let linkSrc = dir / "link-src"
    let linkSub = dir / "link-sub"
    let linkParent = dir / "link-parent"
    let unrelated = dir / "unrelated"
    let linkOk = dir / "link-ok"
    createDir(unrelated)
    var made = false
    try:
      createSymlink(srcRoot, linkSrc)
      createSymlink(srcRoot / "line1", linkSub)
      createSymlink(srcRoot.parentDir, linkParent)
      createSymlink(unrelated, linkOk)
      made = true
    except OSError:
      echo "symlinkedRoot: skipped, a directory symlink could not be created"
    if made:
      let one = @[BatchItem(source: plain, relative: "line1" / "shots.sgy")]
      let mirror = OutputOptions(format: ofSegy)
      proc runOne(dest: string): tuple[st: JobState; wrote: BatchResult; error: string] =
        runBatch(BatchAsk(root: srcRoot, items: one, destRoot: dest, options: mirror,
          mirrorFolders: true), RecordsAccess(), @[])
      let toSource = runOne(linkSrc)
      doAssert toSource.st == jsFailed, "a root linked to the source was written: " &
        toSource.error
      doAssert "source folder" in toSource.wrote.reason, toSource.wrote.reason
      doAssert "inside" notin toSource.wrote.reason, toSource.wrote.reason
      doAssert toSource.wrote.written == 0 and toSource.wrote.items.len == 0
      let toSub = runOne(linkSub)
      doAssert toSub.st == jsFailed, "a root linked to a sub folder was written: " &
        toSub.error
      doAssert "inside the source" in toSub.wrote.reason, toSub.wrote.reason
      doAssert toSub.wrote.written == 0
      let toParent = runOne(linkParent)
      doAssert toParent.st == jsFailed, "a root linked to the source's parent was written: " &
        toParent.error
      doAssert "source folder is inside" in toParent.wrote.reason, toParent.wrote.reason
      doAssert toParent.wrote.written == 0
      let toOther = runOne(linkOk)
      doAssert toOther.st == jsDone, toOther.error & " / " & toOther.wrote.reason
      doAssert toOther.wrote.written == 1 and toOther.wrote.failed == 0
      let want = expandFilename(unrelated) / "line1" / "shots.sgy"
      doAssert fileExists(want), "mirror mode did not write into the linked folder"
      doAssert sameFile(toOther.wrote.items[0].destination, want),
        toOther.wrote.items[0].destination
      let missing = linkOk / "new-out"
      let toMissing = runOne(missing)
      doAssert toMissing.st == jsDone, toMissing.error & " / " & toMissing.wrote.reason
      let wantMissing = expandFilename(unrelated) / "new-out" / "line1" / "shots.sgy"
      doAssert fileExists(wantMissing), "a root under a symlink was not resolved"
      doAssert sameFile(toMissing.wrote.items[0].destination, wantMissing),
        toMissing.wrote.items[0].destination
      doAssert readFile(plain) == plainBytes and readFile(edited) == editedBytes
    dropDirLink(linkSrc)
    dropDirLink(linkSub)
    dropDirLink(linkParent)
    dropDirLink(linkOk)

  block stepsBackRoot:
    ## Seen to fail: `..` after a link was folded as text, so a destination root
    ## `link/../newdir` (really beside the link's target) was judged beside the link.
    when not defined(windows):
      let top = dir / "stepsback-root"
      createDir(top / "real" / "src" / "sub")
      createDir(top / "out")
      createSymlink(top / "real" / "src" / "sub", top / "out" / "lnk")
      let why = refuseOutputRoot(top / "real" / "src", top & "/out/lnk/../newdir")
      doAssert why.len > 0, "a root that steps back through a link and a missing folder was allowed"
      doAssert refuseOutputRoot(top / "real", top & "/out/lnk/../newdir").len > 0
      doAssert refuseOutputRoot(top / "real" / "src", top / "out" / "newdir").len == 0
      doAssert refuseOutputRoot(top / "real" / "src", top & "/out/newdir/./x").len == 0
      doAssert refuseOutputRoot(top / "real" / "src", top & "/out/lnk/./missing/../x") ==
        StepsBackRefusal
      removeFile(top / "out" / "lnk")
      removeDir(top)

  block editLines:
    ## Seen to fail: an item's lines never said which saved edits were applied,
    ## nor that none were found.
    let dest = dir / "lines"
    let ask = BatchAsk(root: srcRoot, items: @[
      BatchItem(source: edited, relative: "line1" / "shots.sgy"),
      BatchItem(source: segdCopy, relative: "other" / "extra.sgd")],
      destRoot: dest, options: opts, mirrorFolders: true)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let applied = itemOf(got.wrote, "line1" / "shots.sgy")
    doAssert applied.lines.len == 4, $applied.lines
    doAssert applied.lines[2] == "1 trace had its polarity reversed.", applied.lines[2]
    doAssert applied.lines[3] == "1 killed trace was left out.", applied.lines[3]
    doAssert applied.lines[0] == "applied this file's saved edits: " & keptWords(lists),
      applied.lines[0]
    doAssert applied.lines[1] == BatchOwnPositions, applied.lines[1]
    doAssert "1 killed, 1 reversed" in applied.lines[0]
    let none = itemOf(got.wrote, "other" / "extra.sgd")
    doAssert "no saved edits were found for this file" in none.lines, $none.lines

  block hashConfirms:
    ## A copy of `edited` with the same content and another modification time: the stamp does
    ## not confirm it, the hash of every byte does, and the saved edits are applied.
    let touched = srcRoot / "touched.sgy"
    copyFile(edited, touched)
    setLastModificationTime(touched, modified + initDuration(seconds = 9))
    var touchedTime: Time
    discard quickIdentity(touched, touchedTime)
    doAssert touchedTime != modified, "the copy has the time of the file the edits are of"
    let dest = dir / "touched-out"
    let ask = BatchAsk(root: srcRoot, items: @[
      BatchItem(source: touched, relative: "touched.sgy")],
      destRoot: dest, options: opts, mirrorFolders: false)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, "touched.sgy")
    doAssert it.lines[0] == "applied this file's saved edits: " & keptWords(lists), $it.lines
    doAssert it.droppedTraces == 1, "the hash that agrees was not applied"

  block otherContent:
    ## The same size and ends, the middle changed, another time: the hash of every byte tells
    ## it is not the content the edits are of. Seen to fail: a record matched on size, ends and
    ## time was applied even when its hash of every byte was another file's, so a kill from
    ## that file was dropped from this one.
    let changed = srcRoot / "changed.sgy"
    copyFile(segy, changed)
    differ(changed, 2)
    let stamp = initTime(getTime().toUnix, 0)
    setLastModificationTime(changed, stamp)
    remember(config, changed, kills = @[0])
    var raw = readFile(changed)
    let mid = raw.len div 2
    raw[mid] = char(ord(raw[mid]) xor 0xff)
    writeFile(changed, raw)
    setLastModificationTime(changed, stamp + initDuration(seconds = 9))
    let dest = dir / "hash-out"
    let ask = BatchAsk(root: srcRoot, items: @[
      BatchItem(source: changed, relative: "changed.sgy")],
      destRoot: dest, options: opts, mirrorFolders: false)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let wrong = itemOf(got.wrote, "changed.sgy")
    doAssert "saved edits belong to a file with other content: not applied" in wrong.lines,
      $wrong.lines
    doAssert wrong.droppedTraces == 0, "a kill from another file's content was applied"
    doAssert "applied this file's saved edits" notin wrong.lines.join(" ")

  block changedWhileOpened:
    ## The file's time moves between the batch's opening of it and its look for saved edits:
    ## nothing is applied, and the item says why (the time is looked at again before the
    ## lookup, and again around the hash). Seen to fail: with the time moved on a look counted
    ## from the batch's start, once a check of the path before the open added a look, the time
    ## moved before the open and the file's own edits were rightly applied ("the time was not
    ## moved after the open" now says so).
    let moving = srcRoot / "moving.sgy"
    copyFile(segy, moving)
    differ(moving, 3)
    let stamp = initTime(getTime().toUnix, 0)
    setLastModificationTime(moving, stamp)
    remember(config, moving, kills = @[0])
    let dest = dir / "moving-out"
    let ask = BatchAsk(root: srcRoot, items: @[
      BatchItem(source: moving, relative: "moving.sgy")],
      destRoot: dest, options: opts, mirrorFolders: false)
    movingPath = moving
    movingStats.store(0)
    movingOpened.store(false)
    movedAt.store(0)
    movingTo = stamp + initDuration(seconds = 9)
    movingMain = getThreadId()
    setFsHook(moveAtStat)
    let got = runBatch(ask, access, @[])
    setFsHook(nil)
    # (moved before the open, the session would open the file as it is then, and its saved
    # edits would rightly be its own: the case would not be this one)
    doAssert movedAt.load > 0, "the time was not moved after the open: " &
      $movingStats.load & " looks, opened " & $movingOpened.load
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, "moving.sgy")
    doAssert "The file changed while it was opened; saved edits were not applied." in it.lines,
      $it.lines
    doAssert it.droppedTraces == 0, "edits were applied to a file that changed"

  block cancelBeforeFirst:
    ## Seen to fail: a cancel before the first item raised before any plan
    ## existed, so the result listed no items and the unwritten files were
    ## not skipped.
    install()
    defer: releaseAll()
    let dest = dir / "early-out"
    fault(dest, fkHang, {foStat})
    lane = initJobs()
    let sink = BatchSink()
    let ask = BatchAsk(root: srcRoot, items: items, destRoot: dest, options: opts,
      mirrorFolders: true)
    let id = lane.submit(outputBatchSpec(ask), outputBatchWork(ask, access, @[], addr sink[]))
    doAssert waitUntil(hung() >= 1), "the destination was not held before the first file"
    doAssert lane.cancel(id)
    release(dest)
    doAssert waitUntil(lane.state(id) in {jsDone, jsFailed, jsCancelled}),
      "the cancel did not finish: " & $lane.state(id)
    doAssert lane.state(id) == jsCancelled, "a cancel was not a cancel: " & $lane.state(id)
    doAssert sink.result.cancelled
    doAssert sink.result.written == 0 and sink.result.failed == 0
    doAssert sink.result.skipped == items.len, "unwritten files were not skipped: " &
      $sink.result.skipped & " items " & $sink.result.items.len
    doAssert sink.result.items.len == items.len
    for it in sink.result.items:
      doAssert it.outcome == boSkipped, $it.relative & " " & $it.outcome
    doAssert not dirExists(dest), "a destination was created after the cancel"
    doAssert readFile(plain) == plainBytes and readFile(edited) == editedBytes

  block sameFileTwoPaths:
    ## Two byte-identical copies with the same modification time are one file
    ## known under two paths: the saved edits are applied to both, and the
    ## item says so. Seen to fail: with the copies given different times,
    ## "applied this file's saved edits: 1 killed" was not in the second
    ## item's lines.
    let twinA = srcRoot / "twin-a.sgy"
    let twinB = srcRoot / "twin-b.sgy"
    copyFile(segy, twinA)
    differ(twinA, 4)
    copyFile(twinA, twinB)
    let twinBytes = readFile(twinA)
    let stamp = initTime(getTime().toUnix, 0)
    setLastModificationTime(twinA, stamp)
    setLastModificationTime(twinB, stamp)
    var timeA, timeB: Time
    let idA = quickIdentity(twinA, timeA)
    let idB = quickIdentity(twinB, timeB)
    doAssert timeA == stamp and timeB == stamp, "the copies' times were not the one stored"
    doAssert idA.size == idB.size and idA.quick == idB.quick, "the copies are not the same file"
    remember(config, twinA, kills = @[0])
    let dest = dir / "share-out"
    let ask = BatchAsk(root: srcRoot, items: @[
      BatchItem(source: twinA, relative: "twin-a.sgy"),
      BatchItem(source: twinB, relative: "twin-b.sgy")],
      destRoot: dest, options: opts, mirrorFolders: false)
    let got = runBatch(ask, access, @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    for rel in ["twin-a.sgy", "twin-b.sgy"]:
      let it = itemOf(got.wrote, rel)
      doAssert "applied this file's saved edits: 1 killed" in it.lines, $it.lines
      doAssert it.droppedTraces == 1, rel & " did not share the kill"
    var src = openSeismic(twinA, keys = true)
    var back = openSeismic(dest / "twin-b.sgy", keys = true)
    doAssert back.len == src.len - 1, "the shared kill was not applied to the other path"
    back.close()
    src.close()
    doAssert readFile(twinA) == twinBytes and readFile(twinB) == twinBytes

  block patternNames:
    let vib = root / "samples" / "vib" / "vib_uncorrelated.sgd"
    doAssert fileExists(vib), "samples/vib/vib_uncorrelated.sgd is not here"
    let shot = OutputPattern(name: "Shot", separator: nsDot, parts: @[
      NamePart(kind: npSrcLine, pad: 4), NamePart(kind: npSrcPoint, pad: 4),
      NamePart(kind: npRecord, pad: 4)])
    let recOnly = OutputPattern(name: "Rec", separator: nsDot,
      parts: @[NamePart(kind: npRecord, pad: 4)])
    let src = dir / "namesrc"
    createDir(src)
    let one = src / "one.sgd"
    let two = src / "two.sgd"
    let plain = src / "plain.sgd"
    copyFile(vib, one)
    copyFile(vib, two)
    copyFile(vib, plain)
    let segyOpts = OutputOptions(format: ofSegy)

    block renders:
      let dest = dir / "named-one"
      let ask = BatchAsk(root: src, items: @[BatchItem(source: one, relative: "one.sgd")],
        destRoot: dest, options: segyOpts, pattern: shot)
      doAssert outputBatchSpec(ask).exclusive == @[absolutePath(dest).normalizedPath],
        "the folder was not the lock"
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, "one.sgd")
      doAssert it.outcome == boWritten, it.why
      doAssert it.destination.extractFilename == "2001.0103.0001.sgy", it.destination
      doAssert fileExists(dest / "2001.0103.0001.sgy")
      doAssert not fileExists(dest / "one.sgy"), "the pattern was ignored"

    block refusesRecord:
      let dest = dir / "named-shots"
      let ask = BatchAsk(root: src, items: @[
        BatchItem(source: segy, relative: "shots.sgy"),
        BatchItem(source: one, relative: "one.sgd")],
        destRoot: dest, options: segyOpts, pattern: recOnly)
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let shots = itemOf(got.wrote, "shots.sgy")
      doAssert shots.outcome == boFailed, "a file of two shots was written"
      doAssert shots.why == "Record is not one value in this file.", shots.why
      doAssert not fileExists(dest / "shots.sgy")
      let kept = itemOf(got.wrote, "one.sgd")
      doAssert kept.outcome == boWritten, kept.why
      doAssert kept.destination.extractFilename == "0001.sgy", kept.destination

    block sameRenderedName:
      let dest = dir / "named-clash"
      let ask = BatchAsk(root: src, items: @[
        BatchItem(source: one, relative: "one.sgd"),
        BatchItem(source: two, relative: "two.sgd")],
        destRoot: dest, options: segyOpts, mirrorFolders: false, pattern: shot)
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let first = itemOf(got.wrote, "one.sgd")
      let second = itemOf(got.wrote, "two.sgd")
      doAssert first.outcome == boWritten, first.why
      doAssert second.outcome == boFailed, "the second file was written"
      doAssert second.why == "2001.0103.0001.sgy is already the output of one.sgd.", second.why
      doAssert fileExists(dest / "2001.0103.0001.sgy")

    block alreadyThere:
      let dest = dir / "named-exists"
      createDir(dest)
      writeFile(dest / "2001.0103.0001.sgy", "taken")
      let ask = BatchAsk(root: src, items: @[BatchItem(source: one, relative: "one.sgd")],
        destRoot: dest, options: segyOpts, pattern: shot)
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, "one.sgd")
      doAssert it.outcome == boFailed, "an existing destination was written"
      doAssert it.why == "The destination already exists.", it.why
      doAssert readFile(dest / "2001.0103.0001.sgy") == "taken"

    when not defined(windows):
      block cutShortName:
        let path = src / "cut-name.sgd"
        copyFile(one, path)
        var file = openSeismic(path, keys = true)
        defer: file.close()
        file.mindex.markJoined(0, {jgSourceStation})
        let dest = dir / "named-cut"
        let ask = BatchAsk(root: src, items: @[BatchItem(source: path, relative: "cut-name.sgd")],
          destRoot: dest, options: OutputOptions(format: ofSegy, writeSessionPositions: false),
          pattern: OutputPattern(name: "Point", parts: @[NamePart(kind: npSrcPoint)]))
        writeFile(path, "")
        let got = runBatch(ask, RecordsAccess(), @[OpenFile(path: path, file: addr file,
          edits: FileEdits(), signature: SignatureFacts())])
        let item = itemOf(got.wrote, "cut-name.sgd")
        doAssert item.outcome == boFailed, $item
        doAssert item.why == cutWords(false) & ".", item.why
        doAssert not fileExists(item.destination)

    block keepOwn:
      let held = src / "joined.sgd"
      copyFile(vib, held)
      var open = openSeismic(held, keys = true)
      for t in 0 ..< open.len: open.mindex.keys[t].srcPoint = 999.0
      open.mindex.joined = true
      let dest = dir / "named-own"
      let ask = BatchAsk(root: src, items: @[BatchItem(source: held, relative: "joined.sgd")],
        destRoot: dest, options: OutputOptions(format: ofSegy, writeSessionPositions: false),
        pattern: OutputPattern(name: "Point", separator: nsDot,
          parts: @[NamePart(kind: npSrcPoint, pad: 4)]))
      let got = runBatch(ask, RecordsAccess(), @[OpenFile(path: held, file: addr open,
        edits: FileEdits(), signature: SignatureFacts())])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, "joined.sgd")
      doAssert it.outcome == boWritten, it.why
      doAssert it.destination.extractFilename == "0103.sgy", it.destination
      doAssert not fileExists(dest / "0999.sgy"), "the joined station was used"
      var back = openSeismic(dest / "0103.sgy", keys = true)
      doAssert back.traceKeys(0).srcPoint == 103.0, "the name does not match the bytes"
      doAssert "POSITIONS: from the project's survey" notin back.textHeader,
        "the keep-own batch claimed survey positions"
      back.close()

      open.mindex.markJoined(0, {jgSourceStation})
      var joined = ask
      joined.destRoot = dir / "named-joined"
      joined.options.writeSessionPositions = true
      let joinedRun = runBatch(joined, RecordsAccess(), @[OpenFile(path: held, file: addr open,
        edits: FileEdits(), signature: SignatureFacts())])
      let joinedItem = itemOf(joinedRun.wrote, "joined.sgd")
      doAssert joinedItem.outcome == boWritten, joinedItem.why
      doAssert joinedItem.destination.extractFilename == "0999.sgy",
        "a write with survey positions used the file's own point in the name"
      var survey = openSeismic(joinedItem.destination, keys = true)
      defer: survey.close()
      doAssert survey.traceKeys(0).srcPoint == 999.0
      doAssert "POSITIONS: from the project's survey" in survey.textHeader,
        "the joined batch lost the survey positions card"

      for t in 0..<open.len: open.mindex.keys[t].srcPoint = 103.0
      open.mindex.keys[0].srcLine = 999.0
      joined.destRoot = dir / "named-line-only"
      let lineRun = runBatch(joined, RecordsAccess(), @[OpenFile(path: held, file: addr open,
        edits: FileEdits(), signature: SignatureFacts())])
      let lineItem = itemOf(lineRun.wrote, "joined.sgd")
      doAssert lineItem.outcome == boWritten, lineItem.why
      var lineOnly = openSeismic(lineItem.destination, keys = false)
      defer: lineOnly.close()
      doAssert "POSITIONS: from the project's survey" notin lineOnly.textHeader,
        "a source line with no slot claimed survey positions"
      open.close()

    block signatureFile:
      let dat = datFile(src, "ctrl.dat")
      let dest = dir / "named-dat"
      let ask = BatchAsk(root: src, items: @[BatchItem(source: dat, relative: "ctrl.dat")],
        destRoot: dest, options: segyOpts, pattern: OutputPattern(name: "Sig",
          separator: nsDot, parts: @[NamePart(kind: npController),
          NamePart(kind: npFileNumber)]))
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, "ctrl.dat")
      doAssert it.outcome == boWritten, it.why
      doAssert it.destination.extractFilename == "4321.7001.sgy", it.destination

    block noPattern:
      let dest = dir / "named-plain"
      let ask = BatchAsk(root: src, items: @[BatchItem(source: plain, relative: "plain.sgd")],
        destRoot: dest, options: segyOpts)
      doAssert outputBatchSpec(ask).exclusive == @[dest / "plain.sgy"]
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, "plain.sgd")
      doAssert it.outcome == boWritten, it.why
      doAssert it.destination.extractFilename == "plain.sgy", it.destination
      let sigDest = dir / "named-sigext"
      let dat = datFile(src, "same.dat")
      let vibSig = vibFile(src, "same.vib")
      let both = BatchAsk(root: src, items: @[
        BatchItem(source: dat, relative: "same.dat"),
        BatchItem(source: vibSig, relative: "same.vib")],
        destRoot: sigDest, options: segyOpts, mirrorFolders: false)
      let wrote = runBatch(both, RecordsAccess(), @[])
      doAssert wrote.st == jsDone, wrote.error & " / " & wrote.wrote.reason
      doAssert itemOf(wrote.wrote, "same.dat").destination.extractFilename == "same.dat.sgy"
      doAssert itemOf(wrote.wrote, "same.vib").destination.extractFilename == "same.vib.sgy"
      doAssert fileExists(sigDest / "same.dat.sgy") and fileExists(sigDest / "same.vib.sgy")

    block sensorSerial:
      let unitDir = dir / "unitsrc"
      createDir(unitDir)
      writeSensorFile(unitDir / "same.sgd", ["N0042", "N0042"])
      writeSensorFile(unitDir / "mixed.sgd", ["N0042", "N0043"])
      writeSensorFile(unitDir / "bare.sgd", ["", ""])
      let unit = OutputPattern(name: "Unit", separator: nsDot, parts: @[
        NamePart(kind: npText, text: "u"), NamePart(kind: npSensorSerial)])
      let dest = dir / "named-unit"
      let ask = BatchAsk(root: unitDir, destRoot: dest, options: OutputOptions(format: ofSegd),
        items: @[BatchItem(source: unitDir / "same.sgd", relative: "same.sgd"),
          BatchItem(source: unitDir / "mixed.sgd", relative: "mixed.sgd"),
          BatchItem(source: unitDir / "bare.sgd", relative: "bare.sgd")],
        pattern: unit)
      let got = runBatch(ask, RecordsAccess(), @[])
      let same = itemOf(got.wrote, "same.sgd")
      doAssert same.outcome == boWritten, same.why
      doAssert same.destination.extractFilename == "u.N0042.sgd", same.destination
      let mixed = itemOf(got.wrote, "mixed.sgd")
      doAssert mixed.outcome != boWritten and
        mixed.why == "Sensor serial is not one value in this file.", mixed.why
      let bare = itemOf(got.wrote, "bare.sgd")
      doAssert bare.outcome != boWritten and
        bare.why == "Sensor serial is not in this file.", bare.why
      # A pattern without the part names a file whose serials differ.
      let plainAsk = BatchAsk(root: unitDir, destRoot: dir / "named-unit-plain",
        options: OutputOptions(format: ofSegd),
        items: @[BatchItem(source: unitDir / "mixed.sgd", relative: "mixed.sgd")],
        pattern: OutputPattern(name: "Stem", separator: nsDot,
          parts: @[NamePart(kind: npStem)]))
      let plain = itemOf(runBatch(plainAsk, RecordsAccess(), @[]).wrote, "mixed.sgd")
      doAssert plain.outcome == boWritten, plain.why
      doAssert plain.destination.extractFilename == "mixed.sgd", plain.destination

    block vendorField:
      ## Seen to fail (broken, then restored): with the pattern's vendor names not passed to
      ## the renderer, both files failed with `Vendor field batch is not in this file.`.
      let vdir = dir / "vendorsrc"
      createDir(vdir)
      writeRecords(vdir / "a.sgd", [0])
      writeRecords(vdir / "b.sgd", [1])
      writeLines(vdir / "mixed.sgd")
      var reg: VendorRegistry
      reg.addMap loadVendorMap(MapText)
      publishVendors(reg)
      defer: publishVendors(VendorRegistry())
      let named = OutputPattern(name: "Batch", separator: nsUnderscore, parts: @[
        NamePart(kind: npStem), NamePart(kind: npVendor, text: "batch")])
      let dest = dir / "named-vendor"
      let ask = BatchAsk(root: vdir, destRoot: dest, options: OutputOptions(format: ofSegd),
        items: @[BatchItem(source: vdir / "a.sgd", relative: "a.sgd"),
          BatchItem(source: vdir / "b.sgd", relative: "b.sgd"),
          BatchItem(source: vdir / "mixed.sgd", relative: "mixed.sgd")],
        pattern: named)
      let got = runBatch(ask, RecordsAccess(), @[])
      let a = itemOf(got.wrote, "a.sgd")
      doAssert a.outcome == boWritten, a.why
      doAssert a.destination.extractFilename == "a_40.sgd", a.destination
      let b = itemOf(got.wrote, "b.sgd")
      doAssert b.outcome == boWritten, b.why
      doAssert b.destination.extractFilename == "b_41.sgd", b.destination
      let mixed = itemOf(got.wrote, "mixed.sgd")
      doAssert mixed.outcome != boWritten and
        mixed.why == "Vendor field batch is not one value in this file.", mixed.why
      # a field the maps do not know fails each file with a sentence naming it
      let unknown = BatchAsk(root: vdir, destRoot: dir / "named-vendor-unknown",
        options: OutputOptions(format: ofSegd),
        items: @[BatchItem(source: vdir / "a.sgd", relative: "a.sgd")],
        pattern: OutputPattern(name: "U", separator: nsDot,
          parts: @[NamePart(kind: npVendor, text: "nope")]))
      let lost = itemOf(runBatch(unknown, RecordsAccess(), @[]).wrote, "a.sgd")
      doAssert lost.outcome != boWritten and
        lost.why == "Vendor field nope is not in this file.", lost.why

    block leavesFolder:
      let dest = dir / "named-leave"
      let ask = BatchAsk(root: src, items: @[BatchItem(source: one, relative: ".." / "one.sgd")],
        destRoot: dest, options: segyOpts, pattern: shot)
      let got = runBatch(ask, RecordsAccess(), @[])
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      let it = itemOf(got.wrote, ".." / "one.sgd")
      doAssert it.outcome == boFailed, "a path that leaves the folder was written"
      doAssert "leaves the destination folder" in it.why, it.why

  block correlated:
    ## Seen to fail: with the correlation left off the write, `x.len == listen`
    ## was "trace 0 64 vs 48". Without the generated default, the batch
    ## header did not name its stored sweep.
    let src = dir / "corr-src"
    let dest = dir / "corr-out"
    let alone = dir / "corr-alone"
    createDir(src)
    var sweep = newSeq[float32](16)
    for i in 0 ..< sweep.len: sweep[i] = float32(i + 1) * 0.25
    let refPath = src / "ref.sgy"
    writeSweep(refPath, sweep, 2000.0)
    let a = src / "a.sgy"
    let b = src / "b.sgy"
    writeRecord(a, 64, 2000.0)
    writeRecord(b, 64, 2000.0)
    refMaps = 0
    setFsHook(countRef)
    let ask = BatchAsk(root: src, items: @[
      BatchItem(source: a, relative: "a.sgy"),
      BatchItem(source: b, relative: "b.sgy")],
      destRoot: dest, options: OutputOptions(format: ofSegy),
      correlate: BatchCorrelate(on: true, name: "sweep", path: refPath,
        projectMarks: LeadMarks))
    let got = runBatch(ask, RecordsAccess(), @[])
    setFsHook(nil)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.written == 2 and got.wrote.failed == 0, $got.wrote.failed
    doAssert got.wrote.referenceLoads == 1, "loaded " & $got.wrote.referenceLoads
    doAssert refMaps == 1, "the reference was mapped " & $refMaps & " times"
    doAssert got.wrote.correlatedWith == "sweep"
    for name in ["a.sgy", "b.sgy"]:
      var written = openSeismic(dest / name, keys = false)
      doAssert "REFERENCE: sweep" in written.textHeader, "batch header lost the sweep name"
      written.close()
    createDir(alone)
    writeSame(a, alone / "a.sgy", sweep, 2.0)
    writeSame(b, alone / "b.sgy", sweep, 2.0)
    sameFile(dest / "a.sgy", alone / "a.sgy", 48)
    sameFile(dest / "b.sgy", alone / "b.sgy", 48)
    var direct = openSeismic(alone / "a.sgy", keys = false)
    doAssert "REFERENCE: loaded sweep" in direct.textHeader, "unnamed loaded reference was lost"
    direct.close()

    var unnamed = ask
    unnamed.destRoot = dir / "corr-unnamed"
    unnamed.correlate.name = ""
    let unnamedRun = runBatch(unnamed, RecordsAccess(), @[])
    doAssert unnamedRun.wrote.written == 2, unnamedRun.error
    var unnamedFile = openSeismic(unnamed.destRoot / "a.sgy", keys = false)
    doAssert "REFERENCE: ref.sgy" in unnamedFile.textHeader, "unnamed sweep lost its filename"
    unnamedFile.close()

    var referenceCards: seq[string] = @[]
    for (aux, trace) in [(true, 1), (false, 4)]:
      var pilot = ask
      pilot.destRoot = dir / ("corr-pilot-" & $trace)
      pilot.correlate = BatchCorrelate(on: true, name: "First auxiliary",
        pilot: some(PilotRule(name: "First auxiliary", aux: aux, trace: trace, spanMs: 32.0)))
      let pilotRun = runBatch(pilot, RecordsAccess(), @[])
      doAssert pilotRun.wrote.written == 2, pilotRun.error & " " & $pilotRun.wrote.items
      var pilotFile = openSeismic(pilot.destRoot / "a.sgy", keys = false)
      referenceCards.add pilotFile.index.segy.text.card(3).strip()
      pilotFile.close()
    doAssert referenceCards == @[
      "C 3 REFERENCE: auxiliary trace 1 of the record: First auxiliary",
      "C 3 REFERENCE: trace 4 of the record: First auxiliary"],
      "record reference cards: " & $referenceCards

  block intervalMismatch:
    ## Seen to fail: with the correlation left off the write, the other interval
    ## was written (`a refused file was written`).
    let src = dir / "bad-int"
    let dest = dir / "bad-int-out"
    createDir(src)
    var sweep = newSeq[float32](16)
    for i in 0 ..< sweep.len: sweep[i] = 1.0
    let refPath = src / "ref.sgy"
    writeSweep(refPath, sweep, 2000.0)
    let good = src / "good.sgy"
    let bad = src / "bad.sgy"
    writeRecord(good, 64, 2000.0)
    writeRecord(bad, 64, 4000.0)
    let ask = BatchAsk(root: src, items: @[
      BatchItem(source: good, relative: "good.sgy"),
      BatchItem(source: bad, relative: "bad.sgy")],
      destRoot: dest, options: OutputOptions(format: ofSegy),
      correlate: BatchCorrelate(on: true, name: "sweep", path: refPath,
        projectMarks: LeadMarks))
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.written == 1 and got.wrote.failed == 1
    doAssert got.wrote.referenceLoads == 1, "loaded " & $got.wrote.referenceLoads
    let failed = itemOf(got.wrote, "bad.sgy")
    doAssert failed.outcome == boFailed
    doAssert "sampled every" in failed.why and "the record every" in failed.why, failed.why
    doAssert fileExists(dest / "good.sgy")
    doAssert not fileExists(dest / "bad.sgy"), "a refused file was written"
    let alone = dir / "bad-int-alone"
    createDir(alone)
    writeSame(good, alone / "good.sgy", sweep, 2.0)
    sameFile(dest / "good.sgy", alone / "good.sgy", 48)

  block signatureUncorrelated:
    ## Seen to fail: with the uncorrelated line left out, `said == 1` was
    ## `@["no saved edits were found for this file", "The batch wrote the file's own positions."]`.
    let src = dir / "sig-corr"
    let dest = dir / "sig-corr-out"
    createDir(src)
    var sweep = newSeq[float32](16)
    for i in 0 ..< sweep.len: sweep[i] = 0.5
    let refPath = src / "ref.sgy"
    writeSweep(refPath, sweep, 2000.0)
    let seismic = src / "rec.sgy"
    writeRecord(seismic, 64, 2000.0)
    let dat = datFile(src, "ctrl.dat")
    let ask = BatchAsk(root: src, items: @[
      BatchItem(source: seismic, relative: "rec.sgy"),
      BatchItem(source: dat, relative: "ctrl.dat")],
      destRoot: dest, options: OutputOptions(format: ofSegy),
      correlate: BatchCorrelate(on: true, name: "sweep", path: refPath,
        projectMarks: LeadMarks))
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert got.wrote.referenceLoads == 1
    doAssert itemOf(got.wrote, "rec.sgy").outcome == boWritten
    let sig = itemOf(got.wrote, "ctrl.dat")
    doAssert sig.outcome == boWritten, sig.why
    var said = 0
    for line in sig.lines:
      if line == SignatureUncorrelated: inc said
    doAssert said == 1, $sig.lines
    var back = openSeismic(dest / "rec.sgy", keys = true)
    doAssert back.traceEntry(0).numSamples == 48
    back.close()

  block pairedVibNotOpen:
    ## A ticked `.vib` that is not open. The folder two levels up is 9999; the serial is the
    ## `.dat`'s. Seen to fail: with `openSignature` given no pair, `Controller is not in this file.`.
    let src = dir / "pair-closed"
    let day = src / "9999" / "20010203"
    createDir(day)
    discard datFile(day, "sweep.dat", SynthDat(samples: 600, serial: 4321))
    let vib = vibFile(day, "sweep.vib")
    let dest = dir / "pair-closed-out"
    let rel = "9999" / "20010203" / "sweep.vib"
    let ask = BatchAsk(root: src, destRoot: dest, options: OutputOptions(format: ofSegy),
      items: @[BatchItem(source: vib, relative: rel)],
      pattern: OutputPattern(name: "Ctl", separator: nsDot,
        parts: @[NamePart(kind: npController)]))
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, rel)
    doAssert it.outcome == boWritten, it.why
    doAssert it.destination.extractFilename == "4321.sgy", it.destination

  block pairedVibOpenEmpty:
    ## Opened before the `.dat` was listed: the session has no controller. The `.dat` is on disk
    ## now. Seen to fail: with that empty signature used as it stood, `Controller is not in this
    ## file.`.
    let src = dir / "pair-open"
    let day = src / "9999" / "20010203"
    createDir(day)
    discard datFile(day, "sweep.dat", SynthDat(samples: 600, serial: 4321))
    let vib = vibFile(day, "sweep.vib")
    markWorkerThread() # openSignature reads the file: the test thread is the UI thread
    let opened = openSignature(vib)
    markUiThread()
    doAssert opened.signature.info.serialFrom == sfNone, "the open had a controller"
    let dest = dir / "pair-open-out"
    let rel = "9999" / "20010203" / "sweep.vib"
    let ask = BatchAsk(root: src, destRoot: dest, options: OutputOptions(format: ofSegy),
      items: @[BatchItem(source: vib, relative: rel)],
      pattern: OutputPattern(name: "Ctl", separator: nsDot,
        parts: @[NamePart(kind: npController)]))
    let got = runBatch(ask, RecordsAccess(), @[OpenFile(path: vib, file: opened.filePtr,
      edits: FileEdits(), signature: opened.signature)])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, rel)
    doAssert it.outcome == boWritten, it.why
    doAssert it.destination.extractFilename == "4321.sgy", it.destination

  block listedPairWins:
    ## The Files list's pair is the one used, not a `.dat` in the output folder. Seen to fail:
    ## with the caller's pair not returned, `Controller is not in this file.`.
    let src = dir / "pair-wins"
    createDir(src)
    discard datFile(src, "local.dat", SynthDat(samples: 600, serial: 1111))
    let vib = vibFile(src, "sweep.vib")
    let elsewhere = dir / "pair-wins-dat"
    let dat = datFile(elsewhere, "listed.dat", SynthDat(samples: 600, serial: 5555))
    let dest = dir / "pair-wins-out"
    let pair = SignaturePair(path: dat, controller: 5555, vibrator: 12, fileNumber: 7001,
      triggerNs: 1)
    let ask = BatchAsk(root: src, destRoot: dest, options: OutputOptions(format: ofSegy),
      items: @[BatchItem(source: vib, relative: "sweep.vib", pair: pair)],
      pattern: OutputPattern(name: "Ctl", separator: nsDot,
        parts: @[NamePart(kind: npController)]))
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, "sweep.vib")
    doAssert it.outcome == boWritten, it.why
    doAssert it.destination.extractFilename == "5555.sgy", it.destination

  block filesCellPair:
    ## The pair the Output window passes is the listed `.dat`, not a folder number.
    var list = FileList()
    let dat = "/tmp/listed.dat"
    let vib = "/tmp/listed.vib"
    list.entries = @[FileEntry(path: dat, name: "listed.dat", kind: fkDat,
      sweep: SweepInfo(kind: sgDat, controller: 5555, serialFrom: sfFile, fileNumber: 7001))]
    list.pairs[vib] = dat
    list.pairs[dat] = vib
    let pair = list.controllerPairOf(vib)
    doAssert pair.path == dat and pair.controller == 5555, $pair.controller
    doAssert list.controllerPairOf(dat).path.len == 0
    doAssert list.controllerPairOf("/tmp/other.vib").path.len == 0

  block loneVibStillRefused:
    ## A `.vib` with no `.dat`, in a folder numbered like a serial, still has no controller.
    let src = dir / "pair-lone"
    let day = src / "4321" / "20010203"
    createDir(day)
    let vib = vibFile(day, "alone.vib")
    let dest = dir / "pair-lone-out"
    let rel = "4321" / "20010203" / "alone.vib"
    let ask = BatchAsk(root: src, destRoot: dest, options: OutputOptions(format: ofSegy),
      items: @[BatchItem(source: vib, relative: rel)],
      pattern: OutputPattern(name: "Ctl", separator: nsDot,
        parts: @[NamePart(kind: npController)]))
    let got = runBatch(ask, RecordsAccess(), @[])
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    let it = itemOf(got.wrote, rel)
    doAssert it.outcome == boFailed, "a lone .vib was named from its folder"
    doAssert it.why == "Controller is not in this file.", it.why

  doAssert readFile(segy) == sampleSegy and readFile(segd) == sampleSegd
  doAssert readFile(plain) == plainBytes and readFile(edited) == editedBytes and
    readFile(segdCopy) == segdBytes
  records.shutdown()
  echo "toutputbatch: ok"

when isMainModule:
  main()
