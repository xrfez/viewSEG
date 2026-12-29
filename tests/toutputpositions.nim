## The like path writes survey-join and station-move positions into the output
## headers, and says so. The option off keeps the source headers and says the
## session's positions were not written. With nothing joined or moved, the
## SEG-Y binary header and traces and all SEG-D bytes match the template
## writer. A value with no slot
## is counted in the result lines, and the sentence is what was stored, after
## the writer closed. The keys path (another format, or a dropped trace) honours
## the same tick: off writes the session's positions and says so; on writes the
## file's own header positions and says which source.
##
## Seen to fail: the like path copied the source headers, so a joined receiver
## stayed at 1 (`rcvX` 1, not the survey easting) and the result had no
## "traces changed" line. The keys path wrote the session's 500000 with the
## tick on and no line saying so. A Rev 2.1 file with no coordinate slot said
## "1 traces changed" while the bytes matched a write that stored nothing.
##
## A batch of files this job opens itself takes the project's survey join and
## station moves per file, as one open file written alone does: both files of
## a batch carry the joined and moved positions, equal to writing each alone;
## a file the survey does not cover keeps its own positions and the result
## line says so; nothing set keeps the old line.
##
## Seen to fail: with `BatchAsk.project` ignored, the batch files kept the
## header easting 1 (`a batch file kept the header easting 1`) and said the
## batch wrote the file's own positions.
## Passing no survey to the batch join failed "the batch did not write the SEG P1 source position".
##
## Synthetic files only, from the join fixtures' survey.
## Without the survey positions card after close, the single joined write failed with
## "single joined write lost the survey positions card".
## Seen to fail with POSITIONS reopening the source path: an SPS X join with a
## later receiver aborted single and both batch writes after a rename. Replacing
## the path with a file holding the joined point hid the card on a station-only join.
## Removing the point comparison added a card for an unchanged SEG-2 point. Removing
## the SEG-2 decoder choice, in-memory bypass, or SEG-D extension bound stopped the write.
## With keep-own reopening the source, a replacement supplied receiver X 87500
## for the held samples. The same writes run again after unlinking the input.
## Sniffing held inputs for batch planning opened the old path. Ignoring the
## keep-own tick or the writer kind produced position notes for the wrong write.
## With a fixed metre label, SEG-D in US survey feet wrote 1 instead of 2 and a
## metre recording with US survey positions wrote 1 instead of 0. Omitting the
## copy override kept a mixed file labelled in feet. Omitting the read marker bypassed
## a failed drive. Labelling SEG-D too added an unwarranted unit warning.
## Without the typed-value check, the mixed-unit code replaced the client's 1.
## Without the batch grid unit or SEG-2 descriptor, the output lost its feet label.
## With the unit asking whether anything was joined, a survey that gave only line and
## point numbers, or positions only to a killed trace left out, blanked a metre label
## ("line and point numbers only (SEG-Y): code 0, wanted 1"; the batch: "Coordinates are in
## two units"). With the source point of a trace left out counted, the card was written
## ("the card with the joined trace left out: true").
## With the standard-headers-only SEG-Y writer, the SEG-D round trip lost
## station keys and the survey matched none of the written traces.
## Writing joined keys alone in the template path drops the station extension.
## Counting a dropped or absent station reserved a needless extension. Allowing
## the extension in older revisions refused the write. Reporting loss in Rev 2
## or overlooking an older write's template station block gave the wrong notes.
## Scanning a template's keys as a conversion reported station loss for a source
## point stored in the standard header.
## Treating the retained Layout of a downgraded file as a Rev 2 template reported
## the same station loss when it was copied again.

import std/[assertions, math, options, os, sequtils, strutils, tempfiles]
when not defined(windows):
  import std/atomics
import parseSEG
import parseSEG/model/traceindex
from viewSEG/core/filejobs import openSession
from viewSEG/core/pick import Pick
from viewSEG/core/readout import text, rfSource, rfReceiver
from viewSEG/core/session import close, file, filePtr
import viewSEG/core/[edits, filememory, filesystem, jobs, join, outputbatch, outputjobs,
  outputbinary, sigtypes, stationmoves]
when not defined(windows):
  import viewSEG/core/outputnames
import viewSEG/core/records/storethread
import utils/[fixtures, waiting]

func near(a, b: float64; tol = 0.05): bool =
  if a.isNaN or b.isNaN: a.isNaN and b.isNaN
  else: abs(a - b) <= tol

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc runWrite(file: var SeismicFile; source, dest: string; opts: OutputOptions;
    edits = FileEdits(); signature = SignatureFacts()):
    tuple[st: JobState; wrote: OutputResult; error: string] =
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, edits, @[source], addr sink[], signature))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the write did not finish: " & $jobs.state(id)
  let info = jobs.info(id).get
  (info.state, sink.result, info.error)

proc loadSurvey(paths: SpsPaths): SurveyGeometry =
  result = initSurveyGeometry()
  result.addSps(paths.s)
  result.addSps(paths.r)
  result.addSps(paths.x)

proc stationTemplate(fx: Fixtures; outDir: string) =
  let src = fx.dir / "station-template.sgy"
  let log = convertFile(fx.stationsSegd(), src)
  doAssert not log.isFatal
  var source = openSeismic(src, keys = true)
  defer: source.close()
  let original = source.traceKeys(1)
  doAssert not original.srcLine.isNaN and not original.rcvPoint.isNaN
  let point = original.rcvPoint + 0.25
  source.mindex.keys[1].rcvPoint = point
  source.mindex.markJoined(1, {jgReceiverStation})
  let dest = outDir / "station-template-output.sgy"
  let got = runWrite(source, src, dest, OutputOptions(format: ofSegy, writeSessionPositions: true))
  doAssert got.st == jsDone, got.wrote.reason & " " & got.error
  var written = openSeismic(dest, keys = true)
  defer: written.close()
  let back = written.traceKeys(1)
  doAssert back.srcLine == original.srcLine, "the template source line was lost"
  doAssert back.rcvLine == original.rcvLine, "the template receiver line was lost"
  doAssert back.rcvPoint == point, "the joined fractional receiver point was lost"
  doAssert back.rcvIndex == original.rcvIndex, "the template receiver index was lost"
  let olderDir = outDir / "downgraded"
  createDir(olderDir)
  let older = olderDir / "station-template-rev1.sgy"
  let downgraded = runWrite(source, src, older,
    OutputOptions(format: ofSegy, revision: orSegy1))
  doAssert downgraded.st == jsDone, downgraded.wrote.reason & " " & downgraded.error
  doAssert downgraded.wrote.lines.anyIt("leave out the station extension" in it),
    "the older revision did not report template station loss"
  var plain = openSeismic(older, keys = true)
  defer: plain.close()
  doAssert plain.traceKeys(1).srcPoint == original.srcPoint
  let copied = runWrite(plain, older, outDir / "station-template-rev1-copy.sgy",
    OutputOptions(format: ofSegy, revision: orSegy1))
  doAssert copied.st == jsDone, copied.wrote.reason & " " & copied.error
  doAssert not copied.wrote.lines.anyIt("leave out the station extension" in it),
    "the template kept its standard source point but reported station loss"

proc stationRoundTrip(fx: Fixtures; outDir: string) =
  let path = fx.stationsSegd()
  let source = openSession(path)
  defer: discard source.close()
  let dest = outDir / "stations-round-trip.sgy"
  let got = runWrite(source.filePtr[], path, dest, OutputOptions(format: ofSegy))
  doAssert got.st == jsDone, got.wrote.reason & " " & got.error

  let written = openSession(dest)
  defer: discard written.close()
  doAssert written.file.index.segy.revision == SegyRevision(major: 2, minor: 1)
  doAssert written.file.len == source.file.len, "the SEG-D round trip changed the trace count"
  var failures: seq[string] = @[]
  for t in 0..<source.file.len:
    let a = source.file.traceKeys(t)
    let b = written.file.traceKeys(t)
    for (name, want, read) in [("source line", a.srcLine, b.srcLine),
        ("source point", a.srcPoint, b.srcPoint), ("receiver line", a.rcvLine, b.rcvLine),
        ("receiver point", a.rcvPoint, b.rcvPoint),
        ("source index", float64(a.srcIndex), float64(b.srcIndex)),
        ("receiver index", float64(a.rcvIndex), float64(b.rcvIndex))]:
      if not near(want, read, 0):
        failures.add "trace " & $t & " " & name & " read as " & $read & ", expected " & $want

  # S and R points exercise the station keys without falling back to an X record.
  let paths = fx.surveySps()
  var survey = initSurveyGeometry()
  survey.addSps(paths.s)
  survey.addSps(paths.r)
  let before = planJoin(source.filePtr, survey, JoinOptions(), proc (done, total: int): bool = true)
  doAssert before.matched == SegdChannels, "the survey fixture did not match the SEG-D stations"
  let after = planJoin(written.filePtr, survey, JoinOptions(), proc (done, total: int): bool = true)
  if after.matched != before.matched:
    failures.add "survey matched " & $after.matched & " written traces, expected " & $before.matched
  doAssert failures.len == 0, failures.join("\n")
  let pick = Pick(inside: true, found: true, keys: written.file.traceKeys(1))
  doAssert pick.text(rfSource) == "1 / 1001", "the plot's source readout lost its line or point"
  doAssert pick.text(rfReceiver) == "100 / 101", "the plot's receiver readout lost its line or point"
  let bytes = readFile(dest)
  doAssert bytes[3506..3507] == "\0\2", "Rev 2.1 binary extension count"
  doAssert "PSEGD001" in bytes[3600..<int(written.file.index.segy.firstTraceOffset)]
  var legacy = openSeismicWriterBytes(SegyOutputOptions(traceSorting: 1,
    measurementSystem: written.file.index.segy.binary.measurementSystem))
  for t in 0..<source.file.len:
    let row = source.file.readTraces(t..t)
    var samples = newSeq[float32](row.shape[1])
    for i in 0..<samples.len: samples[i] = row[0, i]
    legacy.writeTrace(source.file.traceKeys(t), samples)
  let oldBytes = legacy.finishBytes()
  var old = openSeismicBytes(oldBytes, "standard-headers.sgy")
  defer: old.close()
  for i in 3200..<3600:
    if i notin 3504..3507:
      doAssert byte(bytes[i]) == oldBytes[i], "the binary header changed at byte " & $(i + 1)
  for t in 0..<written.file.len:
    let entry = written.file.traceEntry(t)
    let start = int(entry.offset)
    doAssert entry.headerBytes == 720 and bytes[start + 396..start + 397] == "\0\2",
      "each trace must state its two additional headers"
    doAssert bytes[start + 712..start + 719] == "PSEGD001"
    let oldStart = int(old.traceEntry(t).offset)
    for i in 0..<480:
      if i notin 396..397:
        doAssert byte(bytes[start + i]) == oldBytes[oldStart + i],
          "a standard trace header changed at byte " & $(i + 1)
    for i in 0..<int(entry.numSamples) * 4:
      doAssert byte(bytes[start + 720 + i]) == oldBytes[oldStart + 480 + i],
        "a sample changed"

proc stationRevisions(fx: Fixtures; outDir: string) =
  let path = fx.stationsSegd()
  var source = openSeismic(path, keys = true)
  defer: source.close()
  let point = source.traceKeys(1).rcvPoint + 0.125
  source.mindex.keys[1].rcvPoint = point
  source.mindex.markJoined(1, {jgReceiverStation})
  for revision in [orSegy0, orSegy1, orSegy20]:
    let dest = outDir / ($revision & "-stations.sgy")
    let got = runWrite(source, path, dest,
      OutputOptions(format: ofSegy, revision: revision, writeSessionPositions: true))
    doAssert got.st == jsDone, got.wrote.reason & " " & got.error
    var back = openSeismic(dest, keys = true)
    defer: back.close()
    doAssert back.index.segy.revision.major == revision.major
    if revision == orSegy20:
      let bytes = readFile(dest)
      doAssert bytes[3506..3509] == "\0\0\0\2", "Rev 2.0 binary extension count"
      let start = int(back.traceEntry(1).offset)
      doAssert bytes[start + 396..start + 397] == "\0\2", "Rev 2.0 trace extension count"
      doAssert back.traceKeys(1).rcvPoint == point, "Rev 2.0 fractional point"
      doAssert not got.wrote.lines.anyIt("leave out the station extension" in it),
        "Rev 2 reported station loss"
    else:
      doAssert back.traceKeys(1).rcvPoint.isNaN and back.traceEntry(1).headerBytes == 240
      doAssert got.wrote.lines.anyIt("leave out the station extension" in it),
        "the older revision did not report station loss"

  let unnamedPath = fx.numberedSetsSegd()
  var unnamed = openSeismic(unnamedPath, keys = true)
  defer: unnamed.close()
  unnamed.mindex.keys[1].rcvLine = 5
  unnamed.mindex.markJoined(1, {jgReceiverStation})
  var edits: FileEdits
  doAssert edits.change(teKilled, [1], true) == 1
  for keepOwn in [false, true]:
    let dest = outDir / ("no-written-station-" & $keepOwn & ".sgy")
    let got = runWrite(unnamed, unnamedPath, dest, OutputOptions(format: ofSegy,
      writeSessionPositions: not keepOwn, dropKilled: not keepOwn), edits)
    doAssert got.st == jsDone, got.wrote.reason & " " & got.error
    var back = openSeismic(dest, keys = true)
    defer: back.close()
    doAssert back.index.segy.binary.maxAddlTraceHeaders == 1,
      "a station absent from the written keys reserved an extension"

proc twoTimes(dir: string; name = "two-times.sgy"; first = FirstRecord): string =
  ## Two shots, two channels, header coordinates (1, 1), so a join replaces
  ## them. Times are stamped on the keys after open: the writer does not
  ## store `TraceKeys.time` in these headers.
  result = dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    measurementSystem: 1))
  var buf = newSeq[float32](8)
  for i in 0 ..< buf.len: buf[i] = float32(i + 1)
  for shot in 0 .. 1:
    for channel in 1 .. 2:
      var k = initTraceKeys()
      k.record = float64(first + shot)
      k.channel = float64(channel)
      (k.srcX, k.srcY, k.rcvX, k.rcvY) = (1.0, 1.0, 1.0, 1.0)
      (k.t0Ms, k.intervalUs, k.status) = (0.0, DtMs * 1000, tsLive)
      w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log

proc stampTime(f: var SeismicFile; t: int; time: float64) =
  f.mindex.keys[t].time = time

proc likeCopy(file: var SeismicFile; dest: string) =
  ## The template writer the like path uses when nothing was joined or moved.
  var w = openSeismicWriter(dest, like = file)
  var samples = newSeq[float32]()
  for t in 0 ..< file.len:
    let x = file.readTraces(t .. t)
    samples.setLen x.shape[1]
    for j in 0 ..< samples.len: samples[j] = x[0, j]
    w.writeTrace(file, t, samples)
  discard w.close()

proc tinySegd(dir: string): string =
  result = dir / "tiny.sgd"
  var o = SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4)
  var w = openSeismicWriter(result, o)
  var buf = @[1.0'f32, 2, 3, 4]
  var k = initTraceKeys()
  (k.record, k.channel, k.time, k.t0Ms, k.intervalUs, k.status) =
    (1.0, 1.0, 1_700_000_000.0, 0.0, 2000.0, tsLive)
  w.writeTrace(k, buf, channelType = sctSeismic)
  let log = w.close()
  doAssert log.len == 0, $log

func holds(line, text: string): bool = line.find(text) >= 0

func says(lines: seq[string]; text: string): bool =
  for line in lines:
    if holds(line, text): return true

proc segdAt(dir, name: string; x: float64; traces: int; point = NaN): string =
  ## SEG-D Rev 3 traces with receiver X `x` and an optional source point.
  result = dir / name
  var w = openSeismicWriter(result, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4))
  var buf = @[1.0'f32, 2, 3, 4]
  for i in 0 ..< traces:
    var k = initTraceKeys()
    (k.record, k.channel, k.time, k.rcvX, k.rcvY, k.srcX, k.srcY) =
      (1.0, float64(i + 1), 1_700_000_000.0, x, 2.0, 3.0, 4.0)
    if not point.isNaN:
      (k.srcLine, k.srcPoint) = (1.0, point)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    w.writeTrace(k, buf, channelType = sctSeismic)
  let log = w.close()
  doAssert log.len == 0, $log

proc markReceiver(f: var SeismicFile; x: float64) =
  ## Puts receiver X `x` on every trace and marks it as a join, so the writer
  ## treats it as a session position. A missing Y is filled too: both
  ## coordinates have to be known before a writer tries to store them.
  for t in 0 ..< f.len:
    f.mindex.keys[t].rcvX = x
    if f.mindex.keys[t].rcvY.isNaN: f.mindex.keys[t].rcvY = 2.0
    f.mindex.markJoined(t, {jgReceiverXy})

proc rev21(dir: string): string =
  ## One Rev 2.1 trace, no trace-header extension: no coordinate slot.
  result = dir / "rev21.sgd"
  let ns = 4
  let fmt = sd8058
  var r = SegdRecord(layout: slRev2, format: some(fmt),
    revision: SegdRevision(major: 2, minor: 1))
  r.gh1 = SegdGeneralHeader1(fileNumber: 1, formatCode: ord(fmt), year: 26,
    additionalGhBlocks: 2, julianDay: 311, hour: 12, minute: 30, second: 5,
    manufacturerCode: 9, baseScanInterval16: 32, recordType: 8, recordLength: BcdAllF,
    scanTypesPerRecord: 1, channelSetsPerScanType: 1, skewBlocks: 0,
    extendedHeaderBlocks: 0, externalHeaderBlocks: 0)
  r.gh2 = some SegdGeneralHeader2(extFileNumber: 1, revisionMajor: 2, revisionMinor: 1,
    generalTrailerBlocks: 0, extRecordLength: uint32(2 * ns), blockNumber: 2)
  r.sourceHeaders = @[SegdGeneralHeaderN(sourceLineNumber: 1, sourcePointNumber: 1,
    sourcePointIndex: 1, blockNumber: 3, sourceSetNumber: 1)]
  let seis = SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1,
    endTime: uint16(ns), channelCount: 1, channelType: 1, gainControl: 3,
    traceHeaderExtensions: 0, verticalStack: 1, arrayForming: 1)
  r.scanTypes = @[SegdScanType(layout: slRev2, descriptors: @[seis])]
  r.traceCount = 1
  var t = SegdTrace(layout: slRev2, index: 0, numSamples: ns)
  t.header = SegdTraceHeader(fileNumber: 1, scanTypeNumber: 1, channelSetNumber: 1,
    traceNumber: 1, traceHeaderExtensions: 0)
  var vals = newSeq[float64](ns)
  for i in 0 ..< ns: vals[i] = float64(i + 1)
  t.samples = newSeq[byte](dataBytes(fmt, ns))
  encodeSamples(fmt, vals, t.samples)
  var d = SegdData(records: @[SegdRecordData(record: r, traces: @[t])])
  var sink = openDiskSink(result)
  try:
    let log = writeSegd(sink, d)
    doAssert log.count(sevError) + log.count(sevFatal) == 0, $log
  finally:
    sink.close()

proc hasCount(lines: seq[string]): bool =
  for line in lines:
    if holds(line, "not written in ") and holds(line, " traces"): return true

proc runCases(fx: Fixtures; outDir: string) =
  let survey = loadSurvey(fx.surveySps())
  let path = twoTimes(fx.dir)
  var f = openSeismic(path, keys = true)
  let t0 = 1_700_000_000.0
  let t1 = 1_700_001_000.0
  stampTime(f, 0, t0)
  stampTime(f, 1, t0)
  stampTime(f, 2, t1)
  stampTime(f, 3, t1)
  doAssert f.applySurvey(survey, overwrite = true) == 4, "the join did not change every trace"
  var moves = StationMoves()
  moves.add StationMove(station: StationKey(line: RcvLine, point: FirstRcvPoint, index: 0),
    fromTime: some(t1), x: 7000, y: OriginY)
  var bases: seq[ReceiverBase] = @[]
  doAssert f.applyFileMoves(moves, bases) > 0, "the move changed nothing"
  doAssert near(f.traceKeys(0).rcvX, rcvX(1)), "before the time the survey stands"
  doAssert near(f.traceKeys(2).rcvX, 7000), "at the time the move stands"
  let movedOff = abs(7000.0 - srcX(1))

  block written:
    let dest = outDir / "joined.sgy"
    let got = runWrite(f, path, dest, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert not says(got.wrote.lines, "session's positions were not written"),
      "a write that used session positions claimed it kept the file's own positions"
    var back = openSeismic(dest, keys = true)
    doAssert "POSITIONS: from the project's survey" in back.textHeader,
      "single joined write lost the survey positions card"
    doAssert near(back.traceKeys(0).rcvX, rcvX(1)) and near(back.traceKeys(0).rcvY, OriginY),
      "a joined trace kept the source easting " & $back.traceKeys(0).rcvX
    doAssert near(back.traceKeys(1).rcvX, rcvX(2)), "channel 2 was not the survey"
    doAssert near(back.traceKeys(2).rcvX, 7000) and near(back.traceKeys(2).rcvY, OriginY),
      "the moved station was not written at its time"
    doAssert near(back.traceKeys(3).rcvX, rcvX(2)), "the other station was moved too"
    doAssert near(back.traceKeys(0).offset, abs(rcvX(1) - srcX(0)), 1.0),
      "the offset did not follow the survey position"
    doAssert near(back.traceKeys(2).offset, movedOff, 1.0),
      "the offset did not follow the move"
    doAssert near(back.traceKeys(0).srcX, srcX(0), 1.0), "the source position was not written"
    var note = false
    for line in got.wrote.lines:
      if holds(line, "traces changed"): note = true
    doAssert note, "no note that positions were written: " & $got.wrote.lines
    back.close()

  block kept:
    let dest = outDir / "own.sgy"
    var opts = OutputOptions(format: ofSegy)
    opts.writeSessionPositions = false
    let got = runWrite(f, path, dest, opts)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    var said = false
    for line in got.wrote.lines:
      if holds(line, "session's positions were not written"): said = true
    doAssert said, "the result did not say positions were not written: " & $got.wrote.lines
    doAssert not says(got.wrote.lines, "file's own positions were written from its header keys"),
      "the template path claimed it wrote positions from keys"
    var back = openSeismic(dest, keys = true)
    doAssert near(back.traceKeys(0).rcvX, 1) and near(back.traceKeys(2).rcvX, 1),
      "the option off wrote the session position " & $back.traceKeys(2).rcvX
    back.close()

  block sameBytes:
    let segy = fx.dir / "plain.sgy"
    var w = openSeismicWriter(segy, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var buf = @[1.0'f32, 2, 3, 4]
    var k = initTraceKeys()
    (k.record, k.channel, k.srcX, k.srcY, k.rcvX, k.rcvY) = (1.0, 1.0, 10.0, 20.0, 30.0, 40.0)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    w.writeTrace(k, buf)
    doAssert w.close().len == 0
    var plain = openSeismic(segy, keys = true)
    doAssert not plain.index.joined
    let copied = outDir / "plain-out.sgy"
    let twin = outDir / "plain-like.sgy"
    let got = runWrite(plain, segy, copied, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, got.error
    likeCopy(plain, twin)
    doAssert readFile(copied)[TextHeaderSize..^1] == readFile(twin)[TextHeaderSize..^1],
      "SEG-Y with no join changed the binary or trace bytes"
    plain.close()

    let segd = tinySegd(fx.dir)
    var sd = openSeismic(segd, keys = true)
    doAssert not sd.index.joined
    let sdOut = outDir / "tiny-out.sgd"
    let sdTwin = outDir / "tiny-like.sgd"
    let gotd = runWrite(sd, segd, sdOut, OutputOptions(format: ofSegd))
    doAssert gotd.st == jsDone, gotd.error & " / " & gotd.wrote.reason
    likeCopy(sd, sdTwin)
    doAssert readFile(sdOut) == readFile(sdTwin), "SEG-D with no join was not the template writer"
    sd.close()

  block noSlot:
    let src = fx.stationsSegd()
    var g = openSeismic(src, keys = true)
    doAssert g.applySurvey(survey, overwrite = true) > 0, "the stations file did not join"
    let dest = outDir / "joined.sgd"
    let got = runWrite(g, src, dest, OutputOptions(format: ofSegd,
      units: JoinUnits(survey: suUsFeet, file: suMetres)))
    doAssert not got.wrote.lines.says("two units"), "SEG-D acquired a unit warning"
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert hasCount(got.wrote.lines),
      "a value with no slot was not counted: " & $got.wrote.lines
    doAssert says(got.wrote.lines, "where the format has a place for them"),
      "a partial write still claimed every trace changed: " & $got.wrote.lines
    g.close()

  block droppedNotCounted:
    var edits: FileEdits
    doAssert edits.change(teKilled, [0], true) == 1
    let dest = outDir / "dropped.sgy"
    var opts = OutputOptions(format: ofSegy, dropKilled: true)
    let got = runWrite(f, path, dest, opts, edits)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert says(got.wrote.lines, "(3 traces changed)"),
      "a dropped joined trace was counted: " & $got.wrote.lines
    doAssert says(got.wrote.lines, "where the format has a place for them"),
      "stations with no slot were claimed stored: " & $got.wrote.lines
    doAssert not says(got.wrote.lines, "(4 traces changed)"), $got.wrote.lines

  block keysOwn:
    let src = segdAt(fx.dir, "own-x.sgd", 1.0, 1)
    var g = openSeismic(src, keys = true)
    doAssert near(g.traceKeys(0).rcvX, 1), "the file's own X was not 1"
    markReceiver(g, 500_000)
    let dest = outDir / "own-x.sgy"
    var opts = OutputOptions(format: ofSegy)
    opts.writeSessionPositions = false
    let got = runWrite(g, src, dest, opts)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert says(got.wrote.lines, "file's own positions were written"),
      "the keys path did not say the file's own positions were written: " & $got.wrote.lines
    doAssert says(got.wrote.lines, "header keys"),
      "the result did not say which source: " & $got.wrote.lines
    var back = openSeismic(dest, keys = true)
    doAssert near(back.traceKeys(0).rcvX, 1),
      "the tick on wrote the session X " & $back.traceKeys(0).rcvX
    back.close()
    g.close()

  block keysJoinedSourceRenamed:
    # A joined receiver already stores a position; a joined source station beside it must
    # not make the write reopen the input by its path (renamed after the open here).
    let src = segdAt(fx.dir, "moved-src.sgd", 1.0, 1)
    var g = openSeismic(src, keys = true)
    markReceiver(g, 500_000)
    g.mindex.keys[0].srcPoint = 77.0
    g.mindex.markJoined(0, {jgReceiverXy, jgSourceStation})
    let gone = fx.dir / "moved-src-gone.sgd"
    moveFile(src, gone)
    let dest = outDir / "moved-src.sgy"
    let got = runWrite(g, src, dest, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, "joined source write aborted: " & got.error & " / " &
      got.wrote.reason
    var back = openSeismic(dest, keys = true)
    doAssert "POSITIONS: from the project's survey" in back.textHeader,
      "joined source write lost the survey positions card"
    back.close()
    g.close()
    moveFile(gone, src)

  block keysSession:
    let src = segdAt(fx.dir, "session-x.sgd", 1.0, 2)
    var g = openSeismic(src, keys = true)
    markReceiver(g, 500_000)
    var edits: FileEdits
    doAssert edits.change(teKilled, [1], true) == 1
    let dest = outDir / "session-x.sgy"
    let got = runWrite(g, src, dest, OutputOptions(format: ofSegy, dropKilled: true), edits)
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert says(got.wrote.lines, "(1 traces changed)"),
      "the keys path did not say the session positions were written: " & $got.wrote.lines
    doAssert not says(got.wrote.lines, "(2 traces changed)"), $got.wrote.lines
    var back = openSeismic(dest, keys = true)
    doAssert "POSITIONS: from the project's survey" in back.textHeader,
      "keys-based write lost the survey positions card"
    doAssert back.len == 1
    doAssert near(back.traceKeys(0).rcvX, 500_000),
      "the tick off did not write the session X " & $back.traceKeys(0).rcvX
    back.close()
    g.close()

  block noSlotRev21:
    let src = rev21(fx.dir)
    block sourceStation:
      var held = openSeismic(src, keys = true)
      defer: held.close()
      held.mindex.keys[0].srcPoint = 77.0
      held.mindex.markJoined(0, {jgSourceStation})
      let dest = outDir / "rev21-source.sgy"
      let got = runWrite(held, src, dest, OutputOptions(format: ofSegy))
      doAssert got.st == jsDone, "Rev 2.1 source point write aborted: " & got.wrote.reason
      var back = openSeismic(dest, keys = true)
      defer: back.close()
      doAssert back.traceKeys(0).srcPoint == 77.0
      doAssert "POSITIONS: from the project's survey" in back.textHeader
    var g = openSeismic(src, keys = true)
    doAssert g.len == 1, "the Rev 2.1 file did not open"
    markReceiver(g, 500_000)
    let dest = outDir / "rev21-out.sgd"
    let twin = outDir / "rev21-like.sgd"
    let got = runWrite(g, src, dest, OutputOptions(format: ofSegd))
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    likeCopy(g, twin)
    doAssert readFile(dest) == readFile(twin), "a no-slot write changed the header bytes"
    doAssert says(got.wrote.lines, "could not be written in this format"),
      "a no-slot write claimed positions were written: " & $got.wrote.lines
    doAssert not says(got.wrote.lines, "traces changed"), $got.wrote.lines
    g.close()

  block tooLarge:
    let src = fx.dir / "huge.sgy"
    var w = openSeismicWriter(src, SegyOutputOptions(traceSorting: 1, measurementSystem: 1,
      revision: SegyRevision(major: 1, minor: 0)))
    var buf = @[1.0'f32, 2, 3, 4]
    var k = initTraceKeys()
    (k.record, k.channel, k.rcvX, k.rcvY) = (1.0, 1.0, 10.0, 20.0)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    w.writeTrace(k, buf)
    doAssert w.close().len == 0
    var g = openSeismic(src, keys = true)
    markReceiver(g, 1e16)
    let dest = outDir / "huge-out.sgy"
    let got = runWrite(g, src, dest, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    doAssert says(got.wrote.lines, "could not be written in this format"),
      "a value too large was counted as written: " & $got.wrote.lines
    doAssert not says(got.wrote.lines, "traces changed"), $got.wrote.lines
    var back = openSeismic(dest, keys = true)
    doAssert near(back.traceKeys(0).rcvX, 10),
      "a value too large was stored: " & $back.traceKeys(0).rcvX
    back.close()
    g.close()

  block signatureKeys:
    let src = fx.dir / "sig-image.sgy"
    var w = openSeismicWriter(src, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var buf = @[1.0'f32, 2, 3, 4]
    var k = initTraceKeys()
    (k.record, k.channel, k.time, k.rcvX, k.rcvY) = (1.0, 1.0, 1_700_000_000.0, 1.0, 2.0)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    w.writeTrace(k, buf)
    doAssert w.close().len == 0
    let raw = readFile(src)
    var bytes = newSeq[byte](raw.len)
    if raw.len > 0: copyMem(addr bytes[0], unsafeAddr raw[0], raw.len)
    # A different file at the path, so a second open of the path is not the image.
    writeFile(src, "not a seismic file")
    var mem = openSeismicBytes(bytes, src, keys = true)
    markReceiver(mem, 500_000)
    let sig = SignatureFacts(kind: sgVib)
    block noted:
      let dest = outDir / "sig-session.sgd"
      var opts = OutputOptions(format: ofSegd, applyReversals: true)
      let got = runWrite(mem, src, dest, opts, signature = sig)
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      doAssert says(got.wrote.lines, "(1 traces changed)"),
        "a signature on the keys path stored positions with no note: " & $got.wrote.lines
    block kept:
      let dest = outDir / "sig-own.sgd"
      var opts = OutputOptions(format: ofSegd, applyReversals: true)
      opts.writeSessionPositions = false
      let got = runWrite(mem, src, dest, opts, signature = sig)
      doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
      doAssert says(got.wrote.lines, "file's own positions were written"),
        "a signature kept no note of its own positions: " & $got.wrote.lines
      var back = openSeismic(dest, keys = true)
      doAssert near(back.traceKeys(0).rcvX, 1),
        "the signature wrote the session X " & $back.traceKeys(0).rcvX
      back.close()
    mem.close()

  f.close()

proc runIt(ask: BatchAsk; openFiles: seq[OpenFile] = @[]): BatchResult =
  let jobs = initJobs()
  let sink = BatchSink()
  let id = jobs.submit(outputBatchSpec(ask), outputBatchWork(ask, RecordsAccess(), openFiles,
    addr sink[]))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the batch did not finish"
  doAssert jobs.state(id) == jsDone, jobs.info(id).get.error & " / " & sink.result.reason
  result = sink.result

proc relationSurvey(withReceiver: bool): SurveyGeometry =
  result = initSurveyGeometry()
  result.addSps(SpsFile(relations: @[SpsRelation(fieldRecord: 1, recordIncrement: 1,
    recordType: 'X', instrumentCode: '1', srcLine: 3.0, srcPoint: FirstSrcPoint, srcIndex: 1,
    fromChannel: 1, toChannel: 2, channelIncrement: 1, rcvLine: RcvLine,
    fromReceiver: FirstRcvPoint,
    toReceiver: FirstRcvPoint + 1, rcvIndex: 1)]))
  if withReceiver:
    result.addSps(SpsFile(points: @[SpsPoint(kind: pkReceiver, line: RcvLine,
      point: FirstRcvPoint + 1, index: 1, easting: rcvX(2), northing: OriginY,
      elevation: Elevation)]))

proc renameAtPart(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  # The writer claims its part after the batch has opened and joined the input.
  if op == foWrite and path.extractFilename.startsWith("batch-source.sgy.part-"):
    setFsHook(nil)
    let src = path.parentDir.parentDir / "relations-in" / "batch-source.sgd"
    try:
      moveFile(src, src & ".moved")
    except IOError as e:
      raise newException(OSError, e.msg, e)

proc refuseVirtualHeaderRead(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foHeaders and path.extractFilename == "virtual-source.seg2":
    raise newException(OSError, "header read reached the file system for an in-memory input")

proc refuseUnitRead(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foHeaders: raise newException(OSError, "unit header read")

proc checkRelationOutput(dest: string; withReceiver = false; card = true) =
  var back = openSeismic(dest, keys = true)
  defer: back.close()
  doAssert back.len == 2
  doAssert back.traceKeys(0).srcPoint == FirstSrcPoint, "the joined source point was lost"
  if withReceiver:
    doAssert near(back.traceKeys(1).rcvX, rcvX(2)), "the later joined receiver was lost"
  doAssert ("POSITIONS: from the project's survey" in back.textHeader) == card,
    if card: "the SPS X join lost the survey positions card"
    else: "the unchanged source point claimed survey positions"

when not defined(windows):
  var heldPathOpened: Atomic[bool]

  proc noteHeldOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
    if op == foOpen and path.extractFilename == "held.sgd":
      heldPathOpened.store(true)

  proc runHeldKeepOwnCases(outDir: string) =
    let root = currentSourcePath().parentDir.parentDir
    let inDir = outDir / "held-in"
    createDir(inDir)
    let leaf = "held.sgd"
    let src = inDir / leaf
    block twoTraces:
      var sample = openSeismic(root / "samples" / "vib" / "vib_uncorrelated.sgd", keys = true)
      defer: sample.close()
      let first = sample.traceKeys(0)
      var writer = openSeismicWriter(src, SegdOutputOptions(sampleIntervalUs: first.intervalUs,
        numSamples: int(sample.traceEntry(0).numSamples)))
      for t in 0 .. 1:
        let trace = sample.readTraces(t .. t)
        var row = newSeq[float32](trace.shape[1])
        for j in 0 ..< row.len:
          row[j] = trace[0, j]
        writer.writeTrace(sample.traceKeys(t), row, channelType = sctSeismic)
      let log = writer.close()
      doAssert log.len == 0, $log
    var f = openSeismic(src, keys = true, opts = OpenOptions(access: faMapped))
    defer: f.close()
    doAssert f.len == 2 and f.access == faMapped
    let original = [f.traceKeys(0), f.traceKeys(1)]
    doAssert original[0].srcPoint == 103.0 and original[0].rcvX != 87500.0
    for t in 0 ..< f.len:
      f.mindex.keys[t].srcPoint = FirstSrcPoint
      f.mindex.markJoined(t, {jgSourceStation})
    doAssert f.traceKeys(0).srcPoint == FirstSrcPoint
    moveFile(src, src & ".moved")
    discard segdAt(inDir, leaf, 87500.0, 2, point = FirstSrcPoint)
    let opts = OutputOptions(format: ofSegy, writeSessionPositions: false)
    let openFiles = @[OpenFile(path: src, file: addr f)]
    let pattern = OutputPattern(separator: nsDot, parts: @[NamePart(kind: npSrcPoint, pad: 4)])
    heldPathOpened.store(false)
    setFsHook(noteHeldOpen)
    defer: setFsHook(nil)

    proc checkOwn(dest: string) =
      var back = openSeismic(dest, keys = true)
      defer: back.close()
      doAssert back.len == original.len
      for t in 0 ..< back.len:
        let key = original[t]
        let got = back.traceKeys(t)
        doAssert near(got.rcvX, key.rcvX), "keep-own wrote receiver X " & $got.rcvX
        doAssert got.srcPoint == key.srcPoint, "keep-own wrote source point " & $got.srcPoint
        let expected = f.readTraces(t .. t)
        let written = back.readTraces(t .. t)
        doAssert written.shape == expected.shape
        for j in 0 ..< written.shape[1]:
          doAssert written[0, j] == expected[0, j], "keep-own changed the held samples"
      doAssert "POSITIONS: from the project's survey" notin back.textHeader

    for part in ["replaced", "removed"]:
      let dest = outDir / (part & "-single.sgy")
      let single = runWrite(f, src, dest, opts)
      doAssert single.st == jsDone, single.wrote.reason
      checkOwn(dest)

      var ask = BatchAsk(root: inDir, items: @[BatchItem(source: src, relative: leaf)],
        destRoot: outDir / (part & "-batch"), options: opts)
      let batch = runIt(ask, openFiles)
      doAssert batch.written == 1, $batch.items
      doAssert not heldPathOpened.load(), "batch planning opened the path of a held input"
      checkOwn(batch.items[0].destination)

      ask.destRoot = outDir / (part & "-named")
      ask.pattern = pattern
      let named = runIt(ask, openFiles)
      doAssert named.written == 1, $named.items
      doAssert named.items[0].destination.extractFilename == "0103.sgy",
        "keep-own used the wrong source point in the name: " & named.items[0].destination
      checkOwn(named.items[0].destination)

      let joinedDest = outDir / (part & "-survey.sgy")
      let joined = runWrite(f, src, joinedDest, OutputOptions(format: ofSegy))
      doAssert joined.st == jsDone, joined.wrote.reason
      checkRelationOutput(joinedDest)
      if part == "replaced":
        removeFile(src)
        removeFile(src & ".moved")

proc runJoinedConversionCases(outDir: string) =
  var survey = relationSurvey(true)
  let opts = OutputOptions(format: ofSegy, writeSessionPositions: true)
  let inDir = outDir / "relations-in"
  createDir(inDir)

  block singleRenamed:
    let src = segdAt(inDir, "single-source.sgd", 1.0, 2)
    var f = openSeismic(src, keys = true)
    defer: f.close()
    doAssert f.applySurvey(survey, overwrite = true) == 2
    doAssert f.index.joinedGroups(0) == {jgSourceStation, jgReceiverStation}
    doAssert jgReceiverXy in f.index.joinedGroups(1)
    moveFile(src, src & ".moved")
    let dest = outDir / "single-source.sgy"
    let got = runWrite(f, src, dest, opts)
    doAssert got.st == jsDone, "single SPS X write aborted: " & got.wrote.reason
    checkRelationOutput(dest, withReceiver = true)

  block batchHeldRenamed:
    let src = segdAt(inDir, "batch-held.sgd", 1.0, 2)
    var f = openSeismic(src, keys = true)
    defer: f.close()
    doAssert f.applySurvey(survey, overwrite = true) == 2
    moveFile(src, src & ".moved")
    let ask = BatchAsk(root: inDir, items: @[BatchItem(source: src, relative: "batch-held.sgd")],
      destRoot: outDir / "batch-held", options: opts)
    let got = runIt(ask, @[OpenFile(path: src, file: addr f)])
    doAssert got.written == 1, "batch with held SPS X input aborted: " & $got.items
    checkRelationOutput(got.items[0].destination, withReceiver = true)

  block batchOpenedRenamed:
    let src = segdAt(inDir, "batch-source.sgd", 1.0, 2)
    let ask = BatchAsk(root: inDir, items: @[BatchItem(source: src, relative: "batch-source.sgd")],
      destRoot: outDir / "batch-opened", options: opts,
      project: BatchProject(survey: addr survey, options: JoinOptions(coordinates: hcReplace)))
    setFsHook(renameAtPart)
    defer: setFsHook(nil)
    let got = runIt(ask)
    doAssert fileExists(src & ".moved"), "the batch source was never renamed"
    doAssert got.written == 1, "batch with SPS X input opened by the job aborted: " & $got.items
    checkRelationOutput(got.items[0].destination, withReceiver = true)

  block stationOnly:
    let stations = relationSurvey(false)
    let src = segdAt(inDir, "station-only.sgd", 1.0, 2)
    var f = openSeismic(src, keys = true)
    defer: f.close()
    doAssert f.traceKeys(0).srcPoint.isNaN, "the original already held a source point"
    doAssert f.applySurvey(stations, overwrite = true) == 2
    doAssert f.index.joinedGroups(0) == {jgSourceStation, jgReceiverStation}
    doAssert f.index.joinedGroups(1) == {jgSourceStation, jgReceiverStation}
    moveFile(src, src & ".moved")
    discard segdAt(inDir, src.extractFilename, 1.0, 2, FirstSrcPoint)
    let dest = outDir / "station-only.sgy"
    let got = runWrite(f, src, dest, opts)
    doAssert got.st == jsDone, got.wrote.reason
    checkRelationOutput(dest)

  block unchangedSourcePoint:
    let src = inDir / "station-only.seg2"
    var descriptor = initSeg2File()
    descriptor.traceCount = 2
    descriptor["UNITS"] = "FEET"
    var w = openSeg2Writer(src, descriptor)
    for channel in 1..2:
      var trace = Seg2Trace(formatCode: 4)
      trace["SHOT_SEQUENCE_NUMBER"] = "1"
      trace["CHANNEL_NUMBER"] = $channel
      trace["SOURCE_STATION_NUMBER"] = $FirstSrcPoint
      trace["SAMPLE_INTERVAL"] = "0.002"
      w.writeTrace(trace, [1.0'f32, 2, 3, 4])
    w.close()
    doAssert w.log.len == 0, $w.log
    var disk = openSeismic(src)
    let bytes = disk.copyBytes(0, int(disk.mappedSize))
    disk.close()
    let name = inDir / "virtual-source.seg2"
    var f = openSeismicBytes(bytes, name, keys = true)
    defer: f.close()
    doAssert f.traceKeys(0).srcPoint == FirstSrcPoint and f.traceKeys(0).srcLine.isNaN
    doAssert f.applySurvey(relationSurvey(false)) == 2
    doAssert f.index.joinedGroups(0) == {jgSourceStation, jgReceiverStation}
    setFsHook(refuseVirtualHeaderRead)
    defer: setFsHook(nil)
    let dest = outDir / "unchanged-point.sgy"
    let got = runWrite(f, name, dest, opts)
    doAssert got.st == jsDone, got.wrote.reason
    checkRelationOutput(dest, card = false)
    var back = openSeismic(dest, keys = true)
    defer: back.close()
    let joined = f.traceKeys(0)
    let saved = back.traceKeys(0)
    doAssert saved.srcLine == joined.srcLine and saved.srcPoint == joined.srcPoint and
      saved.rcvLine == joined.rcvLine and saved.rcvPoint == joined.rcvPoint,
      "the SEG-2 conversion lost the joined stations"
    doAssert ord(readFile(dest)[3255]) == 2, "SEG-2 feet"

type LandPoint = object
  x, y, z: float64

proc landFile(path: string; source: LandPoint; receivers: openArray[LandPoint]; unit: int16;
    crs = ""; text: seq[string] = @[]) =
  let segd = path.endsWith(".sgd")
  var w =
    if segd: openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4,
      crsText: crs))
    else: openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: unit,
      text: text))
  for i, r in receivers:
    var k = initTraceKeys()
    (k.record, k.channel, k.time) = (1.0, float64(i + 1), 1_700_000_000.0)
    (k.srcX, k.srcY, k.srcZ) = (source.x, source.y, source.z)
    (k.rcvX, k.rcvY, k.rcvZ) = (r.x, r.y, r.z)
    k.deriveGeometry(overwrite = true)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    if segd: w.writeTrace(k, @[1'f32, 2, 3, 4], channelType = sctSeismic)
    else: w.writeTrace(k, @[1'f32, 2, 3, 4])
  doAssert w.close().len == 0

proc landSurvey(source: LandPoint; receivers: openArray[LandPoint]): SurveyGeometry =
  result = initSurveyGeometry()
  let last = FirstRcvPoint + float64(receivers.high)
  var points = @[SpsPoint(kind: pkSource, line: SrcLine, point: FirstSrcPoint, index: 1,
    easting: source.x, northing: source.y, elevation: source.z)]
  for i, r in receivers:
    points.add SpsPoint(kind: pkReceiver, line: RcvLine, point: FirstRcvPoint + float64(i),
      index: 1, easting: r.x, northing: r.y, elevation: r.z)
  result.addSps(SpsFile(points: points, relations: @[SpsRelation(fieldRecord: 1,
    recordIncrement: 1, recordType: 'X', instrumentCode: '1', srcLine: SrcLine,
    srcPoint: FirstSrcPoint, srcIndex: 1, fromChannel: 1, toChannel: receivers.len,
    channelIncrement: 1, rcvLine: RcvLine, fromReceiver: FirstRcvPoint, toReceiver: last,
    rcvIndex: 1)]))

const
  LandSource = LandPoint(x: 1_800_010, y: 600_000)
  LandReceivers = [LandPoint(x: 1_801_000, y: 600_100), LandPoint(x: 1_801_110, y: 600_100)]
  Foot = "((OGP:P1/11 CRS))\nHC,1,6,1,foot\n"
  Feet = "((OGP:P1/11 CRS))\nHC,1,6,1,feet\n"
  UsFoot = "((OGP:P1/11 CRS))\nHC,1,6,1,US survey foot\n"
  Metre = "((OGP:P1/11 CRS))\nHC,1,6,1,metre\n"

proc unitCases(dir: string) =
  let input = dir / "unit-input"
  createDir(input)
  var survey = landSurvey(LandSource, LandReceivers)
  var moved = LandReceivers
  for r in moved.mitems: r.x += 10
  var n = 0
  proc check(crs: string; code: int16; surveyUnit: SurveyUnit; want: int;
      mixed = false; file = suNotGiven; typed = ""; original = false; keep = false) =
    inc n
    let src = input / ($n & (if crs.len > 0: ".sgd" else: ".sgy"))
    let dest = dir / ($n & ".sgy")
    let plain = dir / ("plain" & $n & ".sgy")
    let what = "unit row " & $n
    landFile(src, LandPoint(x: 1_800_000, y: 600_000),
      (if original: LandReceivers else: moved), code, crs)
    var f = openSeismic(src, keys = true)
    defer: f.close()
    if surveyUnit != suNotGiven:
      doAssert f.applySurvey(survey, overwrite = true) == 2, what
    var opts = OutputOptions(format: ofSegy, writeSessionPositions: not keep,
      units: JoinUnits(survey: surveyUnit, file: file, fileFromHeaders: file == suNotGiven))
    if typed.len > 0:
      opts.headerBinary = some(OutputBinary(name: "Client", entries:
        @[BinaryEntry(field: "measurementSystem", value: typed)]))
    let got = runWrite(f, src, dest, opts)
    doAssert got.st == jsDone, what & got.wrote.reason & got.error
    let a = readFile(dest)
    var back = openSeismic(dest, keys = true)
    defer: back.close()
    let text = back.textHeader
    doAssert "COORDINATE UNITS" notin text and "US survey feet" notin text, what & " extra card"
    let actual = ord(a[3254]) * 256 + ord(a[3255])
    doAssert actual == want, what & " code " & $actual
    doAssert "" notin got.wrote.lines, "empty unit note"
    doAssert got.wrote.lines.says("two units") == mixed, what & " unit warning"
    if mixed:
      doAssert got.wrote.lines.says($surveyUnit) and got.wrote.lines.says("Import survey"), what
    if surveyUnit != suNotGiven and not keep:
      let k = back.traceKeys(1)
      doAssert near(k.srcX, LandSource.x) and near(k.rcvX, LandReceivers[1].x), what
    opts.units = JoinUnits()
    doAssert runWrite(f, src, plain, opts).st == jsDone
    let b = readFile(plain)
    doAssert a.toOpenArray(3600, a.high) == b.toOpenArray(3600, b.high), what & " trace bytes"
    for i in 0..<3600:
      if i notin [3254, 3255]:
        doAssert a[i] == b[i], what & " header byte " & $(i + 1)

  # CRS (empty for SEG-Y), binary code, survey, expected code, mixed and choices.
  check(UsFoot, 0, suUsFeet, 2)
  check(Metre, 0, suUsFeet, 0, mixed = true)
  check("", 2, suUsFeet, 2)
  check("", 2, suNotGiven, 2)
  check("", 2, suMetres, 0, mixed = true)
  check("", 1, suUsFeet, 0, mixed = true, original = true)
  check("", 1, suUsFeet, 2, file = suUsFeet, original = true)
  check("", 1, suMetres, 2, typed = "2")
  check("", 2, suUsFeet, 0, file = suFeet, typed = "0")
  check(Feet, 0, suUsFeet, 2)
  check(Foot, 0, suUsFeet, 2)
  check(UsFoot, 0, suNotGiven, 2)
  check(Metre, 0, suMetres, 1)
  check("", 0, suNotGiven, 0)
  check("", 0, suUsFeet, 2)
  check("", 2, suMetres, 2, keep = true)
  check("", 2, suMetres, 1, mixed = true, typed = "1")
  check(UsFoot, 0, suUsFeet, 0, typed = "0")
  check("((OGP:P1/11 CRS))\nHC,1,6,1,degree\n", 0, suNotGiven, 1)

  block clientCard:
    let src = input / "client.sgy"
    let dest = dir / "client.sgy"
    const Card = "COORDINATE UNITS: METRES, GRID ZONE 17"
    landFile(src, LandSource, moved, 1, text = @[Card])
    var f = openSeismic(src, keys = true)
    defer: f.close()
    let got = runWrite(f, src, dest, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, got.error
    var back = openSeismic(dest)
    defer: back.close()
    doAssert Card in back.textHeader, "client card"
    let correlated = dir / "correlated.sgy"
    let opts = OutputOptions(format: ofSegy, units: JoinUnits(file: suFeet),
      correlation: some(OutputCorrelation(reference: @[1'f32, -1], referenceDtMs: 2,
        referenceName: "short")))
    let written = runWrite(f, src, correlated, opts)
    doAssert written.st == jsDone, written.error
    doAssert ord(readFile(correlated)[3255]) == 2, "correlated file unit"
    setFsHook(refuseUnitRead)
    defer: setFsHook(nil)
    let failed = runWrite(f, src, dir / "read.sgy", OutputOptions(format: ofSegy))
    doAssert failed.st == jsFailed and "unit header read" in failed.wrote.reason,
      "unmarked unit read"

proc partSurveyCases(dir: string) =
  ## A survey bears on the unit only through a coordinate, elevation or offset it gave a
  ## trace that is written. The recording says metres, the survey US survey feet.
  let input = dir / "part-input"
  createDir(input)
  const Own = LandPoint(x: 1_800_000, y: 600_000)
  let relation = SpsRelation(fieldRecord: 1, recordIncrement: 1, recordType: 'X',
    instrumentCode: '1', srcLine: SrcLine, srcPoint: FirstSrcPoint, srcIndex: 1, fromChannel: 1,
    toChannel: 2, channelIncrement: 1, rcvLine: RcvLine, fromReceiver: FirstRcvPoint,
    toReceiver: FirstRcvPoint + 1, rcvIndex: 1)
  proc surveyOf(points: seq[SpsPoint]): SurveyGeometry =
    result = initSurveyGeometry()
    result.addSps(SpsFile(points: points, relations: @[relation]))
  func receiver(i: int; p: LandPoint): SpsPoint =
    SpsPoint(kind: pkReceiver, line: RcvLine, point: FirstRcvPoint + float64(i), index: 1,
      easting: p.x, northing: p.y, elevation: p.z)
  var raised = LandReceivers
  for r in raised.mitems: r.z = 25
  let
    numbers = surveyOf(@[])
    elevations = surveyOf(@[receiver(0, raised[0]), receiver(1, raised[1])])
    second = surveyOf(@[receiver(1, LandPoint(x: 1_801_120, y: 600_100))])
    same = surveyOf(@[receiver(0, LandReceivers[0]), receiver(1, LandReceivers[1])])
  var n = 0
  var wrong: seq[string] = @[]
  proc check(what: string; survey: SurveyGeometry; want: int; kill = false; drop = false;
      move = false; unit = suUsFeet; correlate = false) =
    for segd in [false, true]:
      inc n
      let src = input / ($n & (if segd: ".sgd" else: ".sgy"))
      let dest = dir / ("part" & $n & ".sgy")
      let said = what & (if segd: " (SEG-D)" else: " (SEG-Y)")
      landFile(src, Own, LandReceivers, 1, (if segd: Metre else: ""))
      var f = openSeismic(src, keys = true)
      defer: f.close()
      doAssert f.applySurvey(survey, overwrite = true) == 2, said & ": the join"
      if move:
        var moves = StationMoves()
        moves.add StationMove(station: StationKey(line: RcvLine, point: FirstRcvPoint,
          index: 1), x: 1_801_005, y: 600_100)
        var bases: seq[ReceiverBase] = @[]
        doAssert f.applyFileMoves(moves, bases) > 0, said & ": the move"
      var edits = FileEdits()
      if kill: doAssert edits.change(teKilled, [1], true) == 1
      var opts = OutputOptions(format: ofSegy, dropKilled: drop,
        units: JoinUnits(survey: unit, fileFromHeaders: true))
      if correlate:
        opts.correlation = some(OutputCorrelation(reference: @[1'f32, -1], referenceDtMs: 2,
          referenceName: "short"))
      let got = runWrite(f, src, dest, opts, edits)
      doAssert got.st == jsDone, said & got.wrote.reason & got.error
      if segd and correlate:
        var back = openSeismic(dest, keys = true)
        defer: back.close()
        doAssert back.traceKeys(0).srcLine == f.traceKeys(0).srcLine and
          back.traceKeys(0).rcvPoint == f.traceKeys(0).rcvPoint,
          "the correlated conversion lost the joined stations"
      let bytes = readFile(dest)
      let code = ord(bytes[3254]) * 256 + ord(bytes[3255])
      if code != want: wrong.add said & ": code " & $code & ", wanted " & $want
      if got.wrote.lines.says("two units") != (want == 0):
        wrong.add said & ": the sentence, " & $got.wrote.lines

  check("line and point numbers only", numbers, 1)
  check("line and point numbers only, correlated", numbers, 1, correlate = true)
  check("elevations only", elevations, 0)
  check("one trace of two", second, 0)
  check("the one trace killed and written", second, 0, kill = true)
  check("the one trace killed and left out", second, 1, kill = true, drop = true)
  check("the survey's numbers are the recording's own", same, 1)
  check("numbers only and a station moved", numbers, 0, move = true)
  check("a station moved, no survey unit known", numbers, 1, move = true, unit = suNotGiven)
  doAssert wrong.len == 0, wrong.join("\n")

  block cardOfTracesLeftOut:
    # The POSITIONS card: a source point given only to a trace left out is not in the file.
    var first = relation
    first.toChannel = 1
    first.toReceiver = FirstRcvPoint
    var one = initSurveyGeometry()
    one.addSps(SpsFile(relations: @[first]))
    for drop in [false, true]:
      let src = input / ("card" & $drop & ".sgd")
      let dest = dir / ("card" & $drop & ".sgy")
      landFile(src, Own, LandReceivers, 1, Metre)
      var f = openSeismic(src, keys = true)
      defer: f.close()
      doAssert f.applySurvey(one, overwrite = true) == 1
      var edits = FileEdits()
      doAssert edits.change(teKilled, [0], true) == 1
      let got = runWrite(f, src, dest, OutputOptions(format: ofSegy, dropKilled: drop), edits)
      doAssert got.st == jsDone, got.wrote.reason & got.error
      var back = openSeismic(dest)
      defer: back.close()
      doAssert ("POSITIONS: from the project's survey" in back.textHeader) == not drop,
        "the card with the joined trace left out: " & $drop

proc runBatchCases(fx: Fixtures; outDir: string) =
  var survey = loadSurvey(fx.surveySpsIn("batch", "feet", "0.3048006096"))
  let inDir = outDir / "batch-in"
  createDir(inDir)
  let a = twoTimes(inDir, "a.sgy")
  let b = twoTimes(inDir, "b.sgy")
  let c = twoTimes(inDir, "c.sgy", first = 9000)
  var moves = StationMoves()
  moves.add StationMove(station: StationKey(line: RcvLine, point: FirstRcvPoint, index: 0),
    x: 7000, y: OriginY)
  let withProject = BatchProject(survey: addr survey, options: JoinOptions(coordinates: hcReplace),
    moves: moves)

  proc items(names: varargs[string]): seq[BatchItem] =
    for n in names: result.add BatchItem(source: inDir / n, relative: n)

  # What writing each file alone gives: the session's join, then the moves.
  proc alone(path, dest: string; join = true) =
    var f = openSeismic(path, keys = true)
    if join:
      doAssert f.applySurvey(survey, overwrite = true) > 0, "the join changed nothing"
      var bases: seq[ReceiverBase] = @[]
      doAssert f.applyFileMoves(moves, bases) > 0, "the move changed nothing"
    let got = runWrite(f, path, dest, OutputOptions(format: ofSegy))
    doAssert got.st == jsDone, got.error & " / " & got.wrote.reason
    f.close()

  proc sameBytes(x, y: string) =
    var fx = openSeismic(x, keys = true)
    var fy = openSeismic(y, keys = true)
    doAssert fx.len == fy.len
    for t in 0 ..< fx.len:
      let (p, q) = (fx.traceKeys(t), fy.traceKeys(t))
      doAssert near(p.rcvX, q.rcvX) and near(p.rcvY, q.rcvY) and near(p.srcX, q.srcX) and
        near(p.srcY, q.srcY) and near(p.offset, q.offset, 1.0),
        "trace " & $t & " differs from writing the file alone: rcvX " & $p.rcvX & " vs " & $q.rcvX
    fx.close()
    fy.close()

  block p1Positions:
    var shot = initP1Record()
    shot.lineName = $int(SrcLine)
    shot.point = FirstSrcPoint
    shot.easting = srcX(0)
    shot.northing = OriginY
    let logical = PLogicalFile(format: pfP1, records: @[shot])
    var p1 = initSurveyGeometry()
    p1.addP1(P1File(files: @[logical]))
    let record = fx.stationsSegd()
    let dest = outDir / "batch-p1"
    let one = BatchAsk(root: fx.dir, destRoot: dest,
      items: @[BatchItem(source: record, relative: record.extractFilename)],
      options: OutputOptions(format: ofSegy, writeSessionPositions: true),
      project: BatchProject(survey: addr p1, options: JoinOptions(coordinates: hcReplace)))
    let wrote = runIt(one)
    doAssert wrote.written == 1, $wrote
    var back = openSeismic(dest / "stations-only.sgy", keys = true)
    defer: back.close()
    let key = back.traceKeys(1)
    doAssert near(key.srcX, srcX(0)) and near(key.srcY, OriginY),
      "the batch did not write the SEG P1 source position"
    doAssert says(wrote.items[0].lines, BatchJoinedSurvey), $wrote.items[0].lines

  let ask = BatchAsk(root: inDir, items: items("a.sgy", "b.sgy", "c.sgy"),
    destRoot: outDir / "batch-out", options: OutputOptions(format: ofSegy,
    writeSessionPositions: true), mirrorFolders: true, project: withProject)
  let got = runIt(ask)
  doAssert got.written == 3 and got.failed == 0, $got
  for n in ["a.sgy", "b.sgy"]:
    let dest = outDir / "batch-out" / n
    var back = openSeismic(dest, keys = true)
    doAssert "POSITIONS: from the project's survey" in back.textHeader,
      "batch-opened file lost the survey positions card"
    doAssert near(back.traceKeys(0).rcvX, 7000) and near(back.traceKeys(0).rcvY, OriginY),
      "a batch file kept the header easting " & $back.traceKeys(0).rcvX
    doAssert near(back.traceKeys(1).rcvX, rcvX(2)), "channel 2 was not the survey's: " &
        $back.traceKeys(1).rcvX & " vs " & $rcvX(2)
    doAssert near(back.traceKeys(3).rcvX, rcvX(2)), "channel 2 of shot 2 was not the survey's"
    back.close()
    alone(inDir / n, outDir / ("alone-" & n))
    sameBytes(dest, outDir / ("alone-" & n))
    let r = got.items[if n == "a.sgy": 0 else: 1]
    doAssert says(r.lines, "US survey feet") and ord(readFile(dest)[3255]) == 0,
      "batch survey unit"
    doAssert says(r.lines, BatchJoinedBoth), "no joined line: " & $r.lines
    doAssert not says(r.lines, BatchOwnPositions), $r.lines
  block numbersOnly:
    # An X file alone, in US survey feet: every trace is joined, by line and point only.
    var relations = initSurveyGeometry()
    relations.addSps(fx.surveySpsIn("batch", "feet", "0.3048006096").x)
    doAssert unitOf(relations.gridUnit) == suUsFeet, "the X file names no unit"
    var numbers = ask
    numbers.project = BatchProject(survey: addr relations,
      options: JoinOptions(coordinates: hcReplace))
    numbers.destRoot = outDir / "batch-numbers"
    numbers.items = items("a.sgy", "b.sgy")
    let wrote = runIt(numbers)
    doAssert wrote.written == 2, $wrote
    for r in wrote.items:
      doAssert says(r.lines, BatchJoinedSurvey), "the X file joined nothing: " & $r.lines
      doAssert not says(r.lines, "two units"), $r.lines
      doAssert readFile(r.destination)[3254 .. 3255] == "\0\1",
        "a batch with an X file alone lost the metre label"
  # The file the survey does not cover keeps its own positions, even with the move
  # (the move names a station its traces do not have), and says so.
  var cover = openSeismic(outDir / "batch-out" / "c.sgy", keys = true)
  doAssert "POSITIONS: from the project's survey" notin cover.textHeader,
    "uncovered file claimed survey positions"
  doAssert near(cover.traceKeys(0).rcvX, 1), "an uncovered file was changed"
  cover.close()
  doAssert says(got.items[2].lines, BatchSurveyNotCovered), $got.items[2].lines
  # Which sentence: by what applied.
  proc linesOf(project: BatchProject; name: string): seq[string] =
    var one = ask
    one.project = project
    one.destRoot = outDir / ("batch-" & name)
    one.items = items("a.sgy")
    runIt(one).items[0].lines
  block sentences:
    let surveyOnly = linesOf(BatchProject(survey: addr survey,
      options: JoinOptions(coordinates: hcReplace)), "survey")
    doAssert says(surveyOnly, BatchJoinedSurvey) and not says(surveyOnly, BatchJoinedBoth),
      $surveyOnly
    # Moves alone: a record whose headers name their stations (the twoTimes
    # files name none, so a move finds nothing there before a join).
    createDir(outDir / "mv-in")
    copyFile(fx.stationsSegd(), outDir / "mv-in" / "rec.sgd")
    var mv = ask
    mv.project = BatchProject(moves: moves)
    mv.root = outDir / "mv-in"
    mv.items = @[BatchItem(source: outDir / "mv-in" / "rec.sgd", relative: "rec.sgd")]
    mv.destRoot = outDir / "mv-out"
    let movesOnly = runIt(mv).items[0].lines
    doAssert says(movesOnly, BatchJoinedMoves), $movesOnly
    var m = openSeismic(outDir / "mv-out" / "rec.sgy", keys = true)
    doAssert near(m.traceKeys(1).rcvX, 7000) and not near(m.traceKeys(2).rcvX, 7000),
      "a move alone changed more than its station: " & $m.traceKeys(1).rcvX
    m.close()
    # A survey that places only the sources: the survey changed the file, so it is
    # not "not covered".
    var sourcesOnly = initSurveyGeometry()
    let sps = fx.surveySps()
    sourcesOnly.addSps(sps.s)
    sourcesOnly.addSps(sps.x)
    let placed = linesOf(BatchProject(survey: addr sourcesOnly,
      options: JoinOptions(coordinates: hcReplace)), "sources")
    doAssert says(placed, BatchJoinedSurvey) and not says(placed, BatchSurveyNotCovered),
      $placed
    let loading = linesOf(BatchProject(loading: true), "loading")
    doAssert says(loading, BatchSurveyLoading) and not says(loading, BatchOwnPositions),
      $loading
  # Nothing set: the old line, and the file's own positions.
  var bare = ask
  bare.project = BatchProject()
  bare.destRoot = outDir / "batch-bare"
  bare.items = items("a.sgy")
  let plain = runIt(bare)
  doAssert says(plain.items[0].lines, BatchOwnPositions), $plain.items[0].lines
  var own = openSeismic(outDir / "batch-bare" / "a.sgy", keys = true)
  doAssert near(own.traceKeys(0).rcvX, 1), "no project: the file was changed"
  own.close()

proc main*() =
  let outDir = createTempDir("viewseg-outpos-", "")
  try:
    withFixtures fx:
      stationTemplate(fx, outDir)
      stationRoundTrip(fx, outDir)
      stationRevisions(fx, outDir)
      runCases(fx, outDir)
      runBatchCases(fx, outDir)
    unitCases(outDir)
    partSurveyCases(outDir)
    runJoinedConversionCases(outDir)
    when not defined(windows):
      runHeldKeepOwnCases(outDir)
  finally:
    removeDir(outDir)

when isMainModule:
  main()
