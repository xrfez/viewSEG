## The Headers window's models in `core` and `view`, filled from each
## fixture: the Summary tab's lines (what the file is, the record shown and
## its counts, a SEG-D record's channel sets), read when the file is opened
## (`Session.facts`, on the open job's thread), for SEG-Y, SEG-D and SEG-2.
##
## The File headers tab's: a SEG-Y file's binary header fields and textual
## header, a SEG-D record's general headers, channel sets side by side (the
## fields that differ marked), and its extended and external headers as
## bytes, read by the Headers window's reader (`core/inspector`) off the UI
## thread when the tab is on screen (`ckInspect`).
##
## The coordinates in the Summary are worded as the join window words them
## (the units the headers say, the CRS text); a file joined with survey
## files gives the units confirmed for the join and the join itself, and the
## Trace tab's Header table starts with the keys the join gave, marked for
## each trace it gave them to; the Headers reader is asked again once the
## join has changed the keys.
##
## Seen to fail: with the traces pointed at last not kept
## (`chosenTraces` not returning `last`), "the trace pointed at last went";
## with the summary's record taken from the first gather
## whatever is shown (`s.records[0]`), `summaryOfASegyFile` found no FFID
## 12 for the second record; with the inspector keeping its holds,
## `inspectorReadsTheRecordShown` found "the inspector's hold did not end".
## With the request not made again after a join (`joins` left out of the
## comparison in `followInspect`), `theJoinedValues` found "not read again
## after the join"; with every key of a joined group marked for every trace
## (`row.joined[c] = true`), "@[true, true]"; with the trace table's
## marks of differing values cleared (`r.differs = false` after
## `fieldTable` in `traceTable`), "the channel sets that differ are not
## marked". With `dataText` taking every row (`copiedRows` not asked),
## `copiesAreBounded` found "50001 lines". With the pipeline compared by its
## length (`followInspect`'s `flow`, as it was), "not asked again for another
## AGC window". With code meanings absent from field rows, the sample format
## was bare 5 instead of "5 (4-byte IEEE float)".
## Without the unlisted fallback, sweep code 7 had an empty meaning.
## With an unlisted 0 not told apart, the taper type read "0 (not in the standard)"; with
## `unlistedFormat` left out of the SEG-Y formats, format 5 of Rev 0 read "4-byte IEEE
## float", and left out of the SEG-D ones, 8080 of Rev 2.1 "64-bit IEEE float, demultiplexed".
## With `traceRows` reading parseSEG's rows alone, `sourceBlockOfATraceExtension` found no
## ext2.phaseControl. With each revision gate of the SEG-D codes removed, `segdRevisionGates`
## named the code it let through.
## With the Rev 2 names enabled for Rev 1, code 29 became "electric field, in-line".
## With raw GH2 revision bytes, 00 01 and 00 00 gave the wrong Standard, sample
## format and channel type in the Summary and File headers.
## With the Rev 1 limits removed, trace edit 2 and array forming 17 gained
## names in Rev 0. Without testing for GH2, Rev 0 became Rev 1.
## Using record zero's rules for every trace gave the Rev 3.0 trace Rev 2.1 rules.
## With refused files forgotten, `inspectorRetriesWhenAFileIsFree` found
## "the inspector did not ask again". Retrying while the exclusive job still held the
## file gave "the inspector asked again while the file was busy".

import std/[assertions, intsets, monotimes, options, os, strutils, times]
import parseSEG
from parseSEG/model/traceindex import mindex
import processSEG/pipeline
import viewSEG/core/[channelsets, fielddocs, headercodes, inspector, properties, state]
import viewSEG/view/[byteview, headerviews]
import utils/[fixtures, waiting]

var inspectGate: Gate

func valueOf(lines: openArray[SummaryLine]; label: string; nth = 0): string =
  ## The value of the `nth` line labelled `label`; "" when there is none.
  var k = 0
  for l in lines:
    if not l.heading and l.label == label:
      if k == nth: return l.value
      inc k
  ""

func hasHeading(lines: openArray[SummaryLine]; start: string): bool =
  for l in lines:
    if l.heading and l.label.startsWith(start): return true
  false

proc shown(st: var AppState; path: string): Session =
  ## Opens `path` in the main panel and waits until it is shown.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path
  st.sessions[0]

func rowOf(rows: openArray[FieldRow]; blockName, field: string): FieldRow =
  for r in rows:
    if r.blockName == blockName and r.field == field: return r
  raise newException(KeyError, "no " & blockName & "." & field)

proc indexedFile(kind: SeismicKind): SeismicFile =
  result.mindex.kind = kind
  result.mindex.detected = true

proc rulesFor(kind: HeaderBlock; major, minor: int): HeaderRules =
  ## Rules from a minimal index for the code tables' boundary values.
  var f = indexedFile(if kind == hbSegyBinary: skSegy else: skSegd)
  case f.kind
  of skSegy:
    f.mindex.segy.revision = SegyRevision(major: uint8(major), minor: uint8(minor))
  of skSegd:
    let rev = SegdRevision(major: uint8(major), minor: uint8(minor))
    if major < 3:
      let gh1 = SegdGeneralHeader1(additionalGhBlocks: uint8(ord(major > 0)))
      f.mindex.segdRecords = @[SegdRecord(layout: slRev2, gh1: gh1, revision: rev)]
    else:
      f.mindex.segdRecords = @[SegdRecord(layout: slRev3, revision: rev)]
  else: discard
  result = f.rulesOf()

proc main*() =

  block inspectorRetriesWhenAFileIsFree:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      let other = st.shown(fx.mapShotSegy(0, 1))
      let path = fx.surveySegy()
      st.apply Command(kind: ckOpen, paths: @[path])
      let k = st.findPanel(MainPanel)
      doAssert st.settle(st.sessions.len == 2 and st.panel(MainPanel).laidOut and
        st.shownFile(k) == 1), "the second file was not shown"
      let trace = st.sessions[1].base + 3
      inspectGate.close()
      defer: inspectGate.open()
      let job = st.jobs.submit(JobSpec(title: "Hold the file", exclusive: @[path]),
        proc(ctx: JobContext) {.gcsafe.} = inspectGate.waitAt(ctx))
      # Changing gather lets the plot reader release its hold while the file stays shown.
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert waitUntil(st.jobs.info(job).get.state == jsRunning), "the exclusive job did not run"
      st.apply Command(kind: ckSelect, traces: @[other.base, trace], mode: smReplace)
      let view = TableView(fields: @["keys.channel"], scope: tsFile, rows: 3..3)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders, ipTraceSamples, ipTable},
        table: view)
      # The inspector posts before releasing its hold on the other file.
      doAssert waitUntil(st.jobs.held(other.path) == 0), "the inspector's hold did not end"
      discard st.drainInbox()
      let busy = st.inspection.answer
      doAssert busy.traces.len == 2, "no busy answer"
      doAssert busy.traces[0].id == other.base and busy.traces[0].rows.len > 0,
        "the other file's trace was not read while this file was busy"
      doAssert busy.traces[1].problem == "its file is busy" and busy.table.path.len == 0
      doAssert not st.inspection.waiting, "the inspector asked again while the file was busy"
      inspectGate.open()
      doAssert waitUntil(st.jobs.info(job).get.state == jsDone), "the exclusive job did not end"
      discard st.drainInbox()
      doAssert st.inspection.waiting, "the inspector did not ask again"
      doAssert st.settle(st.inspection.answer.gen > busy.gen), "no answer after the file freed"
      let answer = st.inspection.answer
      doAssert answer.table.path == path and answer.table.values == @[@[4.0]]
      let d = answer.traces[1]
      doAssert d.id == trace and d.problem.len == 0, d.problem
      doAssert d.rows.rowOf("trace", "fieldRecord").value == $FirstRecord
      doAssert d.samples.len == Samples and d.samples[0] == surveySample(0, 4, 0)
      doAssert answer.gen == busy.gen + 1 and not st.inspection.waiting,
        "the inspector asked more than once after the file was free"

  block revisionCodeWords:
    withFixtures fx:
      for (major, minor) in [(0'u8, 0'u8), (1'u8, 0'u8), (2'u8, 0'u8), (2'u8, 1'u8)]:
        var f = openSeismic(fx.codedSegy(major, minor))
        let facts = f.fileFacts
        let format = rowOf(facts.rows, "binary", "formatCode")
        let expectedFormat = if major == 0: "1 (4-byte IBM float)" else: "5 (4-byte IEEE float)"
        doAssert format.value == expectedFormat, "binary sample format: " & format.value
        doAssert rowOf(facts.rows, "binary", "measurementSystem").value == "2 (feet)"
        let sweep = rowOf(facts.rows, "binary", "sweepType")
        doAssert sweep.value == "7 (not in the standard)", "undefined sweep: " & sweep.value
        let taper = rowOf(f.traceRows(0), "trace", "taperType")
        doAssert taper.value == "0 (not set)", "taper type 0: " & taper.value
        let first = rowOf(f.traceRows(0), "trace", "traceIdCode")
        let expectedId = if major >= 2: "29 (electric field, in-line)"
                         else: "29 (optional use)"
        doAssert first.value == expectedId, "trace code by revision: " & first.value
        doAssert first.number == 29 and first.description == "Trace identification code"
        let second = f.traceRows(1)
        doAssert rowOf(second, "trace", "dataUse").value == "1 (production)"
        doAssert rowOf(second, "trace", "sweepType").value == "1 (linear)"
        let zero = rowOf(f.traceRows(2), "trace", "traceIdCode")
        let expectedZero = if major == 0: "0 (not set)" else: "0 (unknown)"
        doAssert zero.value == expectedZero, "zero trace code by revision: " & zero.value
        let table = fieldTable([facts.rows], ["Value"], skSegy)
        doAssert "Data sample format code\t" & expectedFormat & "\n" in tableText(table)
        f.close()

  block formatsReadWhateverTheRevision:
    # a sample format the revision does not list and that is read says both; one that no
    # revision lists is not in the standard
    for (kind, code, major, minor, want) in [
        (hbSegyBinary, 4, 0, 0, "4-byte fixed point with gain"),
        (hbSegyBinary, 5, 0, 0, "4-byte IEEE float, not in Rev 0"),
        (hbSegyBinary, 8, 0, 0, "1-byte signed integer, not in Rev 0"),
        (hbSegyBinary, 6, 0, 0, "8-byte IEEE float, not in Rev 0"),
        (hbSegyBinary, 8, 1, 0, "1-byte signed integer"),
        (hbSegyBinary, 6, 1, 0, "8-byte IEEE float, not in Rev 1"),
        (hbSegyBinary, 6, 2, 0, "8-byte IEEE float"),
        (hbSegyBinary, 13, 2, 1, "not in the standard"),
        (hbSegyBinary, 0, 0, 0, "not set"),
        (hbSegdGh1, 8036, 0, 0, "24-bit integer, demultiplexed, not in Rev 0"),
        (hbSegdGh1, 8038, 0, 0, "32-bit integer, demultiplexed, not in Rev 0"),
        (hbSegdGh1, 8058, 0, 0, "32-bit IEEE float, demultiplexed, not in Rev 0"),
        (hbSegdGh1, 8058, 1, 0, "32-bit IEEE float, demultiplexed"),
        (hbSegdGh1, 8048, 0, 0, "32-bit hexadecimal, demultiplexed"),
        (hbSegdGh1, 8080, 2, 1, "64-bit IEEE float, demultiplexed, not in Rev 2.1"),
        (hbSegdGh1, 8080, 3, 0, "64-bit IEEE float, demultiplexed"),
        (hbSegdGh1, 9036, 3, 0, "24-bit integer, demultiplexed, little-endian, not in Rev 3.0"),
        (hbSegdGh1, 9036, 3, 1, "24-bit integer, demultiplexed, little-endian"),
        (hbSegdGh1, 8099, 3, 1, "not in the standard")]:
      let got = headerCodeName(kind, "formatCode", code, rulesFor(kind, major, minor))
      doAssert got == want, "format " & $code & " of Rev " & $major & "." & $minor & ": " & got
    withFixtures fx:
      # Rev 0, format 5: the binary header, the Summary and Copy
      let path = fx.codedSegy(0, 0)
      var bytes = readFile(path)
      bytes[3225] = char(5) # binary.formatCode, big-endian
      writeFile(path, bytes)
      var st = initAppState()
      let s = st.shown(path)
      const want = "5 (4-byte IEEE float, not in Rev 0)"
      doAssert rowOf(s.facts.rows, "binary", "formatCode").value == want
      let summary = summaryLines(s, 0).valueOf("Sample format")
      doAssert summary == want, summary
      doAssert "Data sample format code\t" & want & "\n" in
        tableText(fieldTable([s.facts.rows], ["Value"], skSegy))
      st.shutdown()

  block summaryOfASegyFile:
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.surveySegy())
      let facts = s.facts
      doAssert facts.problems.len == 0, $facts.problems
      doAssert facts.summary.standard == skSegy and $facts.summary.revision == "2.1"
      doAssert facts.textEncoding in ["EBCDIC", "ASCII"]
      doAssert facts.text.len == 40 and facts.text[0].startsWith("C 1 C01 viewSEG test fixture") and
        facts.text[0].len == 80,
        $facts.text[0 .. 2]
      let lines = summaryLines(s, 1)
      doAssert lines.valueOf("Name") == "survey-clean.sgy"
      doAssert lines.valueOf("Standard") == "SEG-Y revision 2.1", lines.valueOf("Standard")
      doAssert lines.valueOf("Sample format") == "5 (4-byte IEEE float)"
      doAssert lines.valueOf("Samples decodable") == "yes"
      doAssert lines.valueOf("Traces") == $SurveyTraces
      doAssert lines.valueOf("Records") == $Shots
      doAssert lines.valueOf("Field records (FFID)") == $FirstRecord & " to " &
        $(FirstRecord + Shots - 1)
      doAssert lines.valueOf("Samples per trace") == $Samples
      doAssert lines.valueOf("Sample interval") == "2 ms"
      doAssert lines.valueOf("Trace length") == $Samples & " samples x 2 ms = " &
        $(Samples * 2) & " ms (last sample at " & $((Samples - 1) * 2) & " ms)"
      doAssert lines.valueOf("Units") == "metres", lines.valueOf("Units")
      # the record shown (the second): what tells it apart and its counts
      doAssert lines.hasHeading("The record shown: 2 of 3")
      doAssert lines.valueOf("Kind") == "shot record"
      doAssert lines.valueOf("FFID") == $(FirstRecord + 1)
      doAssert lines.valueOf("Source") == $(int(FirstSrcPoint) + 1), # no source line in it
        lines.valueOf("Source")
      doAssert lines.valueOf("Traces", 1) == $Channels & " (from trace " & $(Channels + 1) & ")"
      doAssert lines.valueOf("Seismic") == $Channels and lines.valueOf("Auxiliary") == "0"
      doAssert lines.valueOf("Dead") == "0"
      doAssert not lines.hasHeading("Channel sets")
      # copied as text: a value after its label and a tab
      doAssert "Sample interval\t2 ms\n" in summaryText(lines)
      st.shutdown()

  block recordLengthDiffers:
    # The header's record length and channel set ends are shown as the header
    # has them; a note is added when they are not N x dt. Seen to fail first:
    # the note removed (the row was the bare header value).
    withFixtures fx:
      var st = initAppState()
      let short = st.shown(fx.twoSetSegd())
      let a = summaryLines(short, 0)
      doAssert a.valueOf("Record length (header)") ==
          "998 ms (header; the channel sets end at 1000 ms)", a.valueOf("Record length (header)")
      doAssert a.valueOf("Set 3").endsWith("0 to 998 ms (header; " & $SegdSamples &
        " samples at 2 ms end at 1000 ms)"), a.valueOf("Set 3")
      st.shutdown()

  block recordLengthAgrees:
    withFixtures fx:
      var st = initAppState()
      let exact = st.shown(fx.exactLengthSegd())
      let b = summaryLines(exact, 0)
      doAssert b.valueOf("Record length (header)") == "1000 ms", b.valueOf("Record length (header)")
      doAssert b.valueOf("Set 3").endsWith("0 to 1000 ms"), b.valueOf("Set 3")
      doAssert "header;" notin b.valueOf("Set 1")
      st.shutdown()

  block recordLengthWithALateStart:
    # Sets starting at 100 ms end at 1100 ms: a header of 1100 ms is right, one
    # of 1000 ms (the span without the start) is flagged; and a Rev 3 set with
    # start and end 0 gets no note.
    withFixtures fx:
      var st = initAppState()
      let right = summaryLines(st.shown(fx.lateStartSegd(1100)), 0)
      doAssert right.valueOf("Record length (header)") == "1100 ms",
        right.valueOf("Record length (header)")
      doAssert right.valueOf("Set 3").endsWith("100 to 1100 ms"), right.valueOf("Set 3")
      let wrong = summaryLines(st.shown(fx.lateStartSegd(1000)), 0)
      doAssert wrong.valueOf("Record length (header)") ==
        "1000 ms (header; the channel sets end at 1100 ms)"
      st.shutdown()
    doAssert endTimeText(0, 0, 500, 2000, rev3 = true) == "0 to 0 ms"
    doAssert endTimeText(0, 0, 500, 2000) == "0 to 0 ms (header; 500 samples at 2 ms end at 1000 ms)"

  block summaryOfARecordShortOfTraces:
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.patchySegy())
      let short = summaryLines(s, PatchyShort)
      doAssert short.valueOf("Missing") == "5 of the " & $Channels &
        " seismic traces the file declares", short.valueOf("Missing")
      let dead = summaryLines(s, 1)
      doAssert dead.valueOf("Dead") == $PatchyDead.len, dead.valueOf("Dead")
      st.shutdown()

  block summaryOfASegdRecord:
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.twoSetSegd())
      doAssert s.facts.problems.len == 0, $s.facts.problems
      doAssert s.facts.text.len == 0 and s.facts.textEncoding == ""
      let lines = summaryLines(s, 0)
      doAssert lines.valueOf("Standard") == "SEG-D revision 3.0", lines.valueOf("Standard")
      doAssert lines.valueOf("Sample format") == "8058 (32-bit IEEE float, demultiplexed)"
      doAssert lines.valueOf("Byte order") == "" # always big-endian: not said
      doAssert lines.valueOf("File numbers") == $SegdRecordNo
      doAssert lines.hasHeading("Channel sets of the record shown (SEG-D record 1)")
      doAssert lines.valueOf("Set 1").startsWith("32 (time break), 1 trace, " & $SegdSamples &
        " samples at 2 ms"), lines.valueOf("Set 1")
      doAssert lines.valueOf("Set 3") == "16 (seismic), " & $SegdChannels & " traces, " &
        $SegdSamples & " samples at 2 ms, 0 to " & $(float64(SegdSamples - 1) * DtMs).int &
        " ms (header; " & $SegdSamples & " samples at 2 ms end at " &
        $(float64(SegdSamples) * DtMs).int & " ms)", lines.valueOf("Set 3")
      doAssert lines.valueOf("Set 5") == ""
      doAssert lines.valueOf("Auxiliary") == "2", lines.valueOf("Auxiliary")
      doAssert lines.valueOf("Seismic") == $(2 * SegdChannels)
      st.shutdown()

  block summaryOfTheDemoFiles:
    # A post-stack SEG-Y line with extended textual headers, a SEG-D shot, a
    # SEG-D record of Rev 2 and a SEG-2 line: every one says what it is.
    withFixtures fx:
      for name in demoFileNames:
        var st = initAppState()
        let s = st.shown(fx.demoFile(name))
        doAssert s.facts.problems.len == 0, name & ": " & $s.facts.problems
        let lines = summaryLines(s, 0)
        doAssert lines.valueOf("Name") == name
        doAssert lines.valueOf("Traces") == $s.len, name
        doAssert lines.valueOf("Samples decodable") == "yes", name
        # the coordinates as the join window gives them
        doAssert lines.valueOf("Units").startsWith($unitOf(s.crs.units)), name & ": " &
          lines.valueOf("Units")
        if s.crs.text.len > 0:
          doAssert lines.valueOf("Coordinate reference").startsWith($s.crs.format & ": "), name
        case s.file.kind
        of skSegy:
          doAssert s.facts.extendedText.len > 0, name
          doAssert lines.valueOf("Extended textual headers") == $s.facts.extendedText.len
          doAssert lines.valueOf("Sample format") == "1 (4-byte IBM float)", name
        of skSegd:
          doAssert lines.hasHeading("Channel sets of the record shown"), name
        of skSeg2:
          doAssert lines.valueOf("Standard").startsWith("SEG-2 revision"), name
          doAssert lines.valueOf("Byte order") == "little-endian", name
          doAssert rowOf(s.facts.rows, "file", "UNITS").value == "METERS"
          doAssert rowOf(s.file.traceRows(0), "trace", "RECEIVER").value == "VERTICAL_GEOPHONE"
        of skUnknown: doAssert false, name
        st.shutdown()

  block theJoinedValues:
    # Line 100's receivers are in the survey files, line 101's are not: the
    # trace of each, side by side, before and after the join.
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.stationsSegd())
      let survey = fx.surveySps()
      let (a, b) = (s.base + 1, s.base + SegdChannels + 1)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders})
      st.apply Command(kind: ckSelect, traces: @[a, b], mode: smReplace)
      doAssert st.settle(not st.inspection.waiting and st.inspection.answer.traces.len == 2)
      doAssert traceTable(st.inspection.answer.traces).rows[0].title != JoinedTitle,
        "joined values before a join"
      let before = summaryLines(s, 0, st.joins)
      doAssert before.valueOf("Units") == $unitOf(s.crs.units), before.valueOf("Units")
      doAssert not before.hasHeading("Survey imported")
      var files: seq[JoinFile]
      for p in [survey.s, survey.r, survey.x]: files.add JoinFile(path: p, kind: jkSps)
      st.apply Command(kind: ckJoin, joinFile: s.id, joinFiles: files,
        joinUnits: JoinUnits(survey: suMetres, file: suFeet))
      doAssert st.settle(st.joinReport.serial > 0 and st.joinUnderWay.job == NoJob)
      doAssert st.joinReport.outcome == joJoined, $st.joinReport.words
      doAssert st.settle(not st.inspection.waiting and st.inspection.answer.traces.len == 2 and
        st.inspection.answer.traces[0].joined != {}), "not read again after the join"
      let answer = st.inspection.answer.traces
      doAssert jgReceiverXy in answer[0].joined and jgReceiverXy notin answer[1].joined,
        $answer[0].joined & " " & $answer[1].joined
      let table = traceTable(answer)
      doAssert table.rows[0].title == JoinedTitle and table.columns.len == 2
      proc row(name: string): TableRow =
        for r in table.rows:
          if r.name == name: return r
        doAssert false, "no row " & name
      let rcvX = row("keys.rcvX")
      doAssert rcvX.joined == @[true, false], $rcvX.joined
      doAssert rcvX.values[0] == exactText(answer[0].keys.rcvX) and rcvX.differs, $rcvX
      doAssert row("keys.srcX").joined == @[true, true], "the source is joined for both"
      # the header fields that differ between the two traces are marked, the others not
      doAssert row("trace.channelSetNumber").differs, "the channel sets that differ are not marked"
      doAssert not row("trace.fileNumber").differs, "the same file number is marked"
      # then the headers' own fields, as the file holds them, unmarked
      let own = row("ext1.receiverLineNumber")
      doAssert own.joined.len == 0 and own.values == @["100", "101"], $own
      let after = summaryLines(s, 0, st.joins)
      doAssert after.valueOf("Units") == "feet (confirmed when the survey was imported; the " &
        "headers say " & $unitOf(s.crs.units) & ")", after.valueOf("Units")
      doAssert after.hasHeading("Survey imported")
      doAssert after.valueOf("Survey files") == survey.s.extractFilename & ", " &
        survey.r.extractFilename & ", " & survey.x.extractFilename, after.valueOf("Survey files")
      doAssert after.valueOf("Their units") == "metres"
      doAssert after.valueOf("Matched") == $SegdChannels & " of " & $(2 * SegdChannels) &
        " seismic traces", after.valueOf("Matched")
      doAssert after.valueOf("What it did").len > 0
      st.shutdown()

  block fileHeadersOfASegyFile:
    # The binary header's fields with their bytes in the block, the textual
    # header's 40 lines; a table of them with the block's title first.
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.surveySegy())
      let format = s.facts.rows.rowOf("binary", "formatCode")
      doAssert format.value == "5 (4-byte IEEE float)" and format.number == 5, $format
      doAssert (format.first, format.last) == (25, 26), $format # bytes 3225-3226
      doAssert format.offset == 3224 and format.blockOffset == 3200 and format.blockSize == 400
      doAssert format.description == "Data sample format code"
      let table = fieldTable([s.facts.rows], ["Value"], skSegy)
      doAssert table.rows[0].title.startsWith("Textual header (text, 3200 bytes at 0)"),
        table.rows[0].title
      var found = false
      for row in table.rows:
        if row.name == "binary.formatCode":
          doAssert row.bytes == "25-26" and row.values == @["5 (4-byte IEEE float)"] and
              not row.differs, $row
          found = true
      doAssert found
      doAssert "Data sample format code\t5 (4-byte IEEE float)\n" in tableText(table)
      st.shutdown()

  block segdRevisionSpellings:
    withFixtures fx:
      let rev2 = readFile(fx.demoFile("record.sgd"))
      let rev3 = readFile(fx.areasSegd())
      var failures: seq[string]
      for (major, minor, revision) in [(1, 0, "1.0"), (0, 1, "1.0"), (0, 0, "1.0"),
          (2, 0, "2.0"), (2, 1, "2.1"), (3, 0, "3.0"), (3, 1, "3.1")]:
        let path = fx.dir / ("revision-" & $major & "-" & $minor & ".sgd")
        var bytes = if major == 3: rev3 else: rev2
        bytes[SegdBlockSize + 10] = char(major)
        bytes[SegdBlockSize + 11] = char(minor)
        if major < 3:
          let firstSet = (1 + (ord(bytes[11]) shr 4)) * SegdBlockSize
          bytes[firstSet + 10] = char(0x50) # channel type 5
        writeFile(path, bytes)
        var st = initAppState()
        defer: st.shutdown()
        let s = st.shown(path)
        let lines = summaryLines(s, 0)
        let record = readRecordHeaders(s.file, 0)
        const format = "8058 (32-bit IEEE float, demultiplexed)"
        var wrong: seq[string]
        let standard = lines.valueOf("Standard")
        if standard != "SEG-D revision " & revision: wrong.add "Standard " & standard
        let summaryFormat = lines.valueOf("Sample format")
        if summaryFormat != format: wrong.add "Summary format " & summaryFormat
        let recordFormat = rowOf(record.rows, "gh1", "formatCode").value
        if recordFormat != format: wrong.add "File headers format " & recordFormat
        if major < 3:
          let summaryType = lines.valueOf("Set 1")
          if not summaryType.startsWith("5 (time counter),"): wrong.add "Summary set " & summaryType
          let recordType = rowOf(record.rows, "st1cs1", "channelType").value
          if recordType != "5 (time counter)": wrong.add "File headers channel type " & recordType
          let channel = channelSetText(s.file, 0)
          if channel != "1 · time counter": wrong.add "Trace channel set " & channel
        if wrong.len > 0:
          failures.add "GH2 " & $major & " " & $minor & ": " & wrong.join(", ")
      doAssert failures.len == 0, failures.join("\n")

  block segdFileWithoutRecords:
    let f = indexedFile(skSegd)
    doAssert f.rulesOf().revision == StandardRevision(), "empty SEG-D index"

  block segdRecordsOfDifferentRevisions:
    withFixtures fx:
      var legacy = readFile(fx.demoFile("record.sgd"))
      legacy[SegdBlockSize + 11] = char(1) # Rev 2.1
      let modern = readFile(fx.areasSegd())
      let path = fx.dir / "mixed.sgd"
      writeFile(path, legacy & modern)
      var f = openSeismic(path)
      doAssert f.index.segdRecords.len == 2
      let firstModern = f.index.segdRecords[0].traceCount
      doAssert f.rulesOf(0).revision == StandardRevision(major: 2, minor: 1)
      doAssert f.rulesOf(firstModern).revision == StandardRevision(major: 3),
        "the second record's trace needs Rev 3.0"
      let summary = f.fileFacts.summary
      doAssert summary.revision == StandardRevision(major: 2, minor: 1)
      doAssert summary.mixedRevisions, "Rev 2.1 and 3.0 are different revisions"
      doAssert rowOf(readRecordHeaders(f, 0).rows, "st1cs1", "channelType").value == "1 (seismic)"
      doAssert rowOf(readRecordHeaders(f, 1).rows, "st1cs1", "channelType").value == "32 (time break)"
      f.close()

  block segdRecordsOfTheSameRevision:
    withFixtures fx:
      var legacy = readFile(fx.demoFile("record.sgd"))
      legacy[SegdBlockSize + 10] = char(0)
      legacy[SegdBlockSize + 11] = char(1) # Alternate Rev 1.0
      var current = legacy
      current[SegdBlockSize + 10] = char(1)
      current[SegdBlockSize + 11] = char(0)
      let path = fx.dir / "two-spellings.sgd"
      writeFile(path, legacy & current)
      var f = openSeismic(path)
      doAssert f.index.segdRecords.len == 2
      let summary = f.fileFacts.summary
      doAssert summary.revision == StandardRevision(major: 1)
      doAssert not summary.mixedRevisions, "two spellings of Rev 1.0"
      f.close()

  block vibratorCodesOfBothSegdLayouts:
    withFixtures fx:
      for major in [2, 3]:
        let path = if major == 2: fx.demoFile("record.sgd") else: fx.areasSegd()
        var bytes = readFile(path)
        let source = if major == 2: 2 * SegdBlockSize else: 4 * SegdBlockSize
        if major == 2:
          bytes[SegdBlockSize + 11] = char(1) # Rev 2.1.
        else:
          bytes[source + 31] = char(0x15) # Rev 3 vibrator source description.
        bytes[source + 14] = char(1) # baseplate accelerometer
        bytes[source + 15] = char(3) # marine vibrator
        writeFile(path, bytes)
        var f = openSeismic(path)
        let record = readRecordHeaders(f, 0)
        let blockName = if major == 2: "gh3" else: "gh5"
        let phase = rowOf(record.rows, blockName, "phaseControl")
        doAssert phase.value == "1 (baseplate accelerometer)" and phase.first == 15, $phase
        let vibrator = rowOf(record.rows, blockName, "vibratorType")
        doAssert vibrator.value == "3 (marine)" and vibrator.first == 16, $vibrator
        let cs = rowOf(record.rows, "st1cs1", "channelType")
        let expected = if major == 2: "1 (seismic)" else: "32 (time break)"
        doAssert cs.value == expected, $cs
        doAssert rowOf(f.traceRows(0), "trace", "traceEdit").value == "0 (no edit)"
        f.close()

  block segdRevisionGates:
    # what a SEG-D revision added, or forbids, is not named in an earlier one
    for (kind, field, code, major, want) in [
        (hbSegdChannelSet, "channelType", 5, 0, "not in the standard"),
        (hbSegdChannelSet, "channelType", 5, 1, "time counter"),
        (hbSegdChannelSet, "channelType", 12, 0, "not in the standard"),
        (hbSegdChannelSet, "channelType", 12, 1, "auxiliary data trailer"),
        (hbSegdChannelSet, "channelType", 9, 0, "signature, filtered"),
        (hbSegdTrace, "traceEdit", 3, 1, "not in the standard"),
        (hbSegdTrace, "traceEdit", 3, 2, "edited by acquisition system"),
        (hbSegdTrace, "traceEdit", 0, 0, "no edit"),
        (hbSegdTrace, "traceEdit", 2, 0, "not in the standard"),
        (hbSegdTrace, "traceEdit", 2, 1, "intentionally zeroed"),
        (hbSegdGh1, "polarity", 9, 0, "unassigned"),
        (hbSegdGh1, "polarity", 15, 0, "unassigned"),
        (hbSegdGh1, "polarity", 9, 2, "not in the standard"),
        (hbSegdGh1, "polarity", 12, 2, "unassigned"),
        (hbSegdChannelSet, "arrayForming", 17, 0, "not in the standard"),
        (hbSegdChannelSet, "arrayForming", 17, 1, "1 group weighted, overlapping summation"),
        (hbSegdChannelSet, "arrayForming", 18, 2, "2 groups weighted, overlapping summation")]:
      let got = headerCodeName(kind, field, code, rulesFor(kind, major, 0))
      doAssert got == want, field & " " & $code & " of Rev " & $major & ": " & got

  block sourceBlockOfATraceExtension:
    # a source description block among a trace's header extensions says its codes as the
    # one among the general headers does
    withFixtures fx:
      var f = openSeismic(fx.sourceExtensionSegd())
      for (trace, field, want, at) in [(0, "phaseControl", "1 (baseplate accelerometer)", 15),
          (0, "vibratorType", "3 (marine)", 16), (1, "soilType", "4 (mud)", 18),
          (2, "emSourceType", "2 (loop coil)", 15)]:
        let row = rowOf(f.traceRows(trace), "ext2", field)
        doAssert row.value == want and row.first == at, $row
      f.close()

  block recordHeadersOfASegdRecord:
    # A SEG-D record's general headers, channel sets, extended and external
    # headers (their bytes), read as the inspector reads them.
    withFixtures fx:
      var f = openSeismic(fx.areasSegd(), keys = true)
      doAssert not f.log.hasErrors, $f.log.len
      let r = readRecordHeaders(f, 0)
      doAssert r.problem.len == 0, r.problem
      doAssert r.rows.rowOf("gh1", "formatCode").value == "8058 (32-bit IEEE float, demultiplexed)"
      doAssert r.rows.rowOf("gh1", "formatCode").description == "Data sample format code"
      let soil = r.rows.rowOf("gh5", "soilType")
      doAssert soil.value == "0 (water)" and soil.first == 18 and soil.last == 18, $soil
      var sets: seq[seq[FieldRow]]
      for x in r.rows:
        if x.blockName.startsWith("st") and "cs" in x.blockName:
          if sets.len == 0 or sets[^1][0].blockName != x.blockName: sets.add @[]
          sets[^1].add x
      doAssert sets.len == 4
      let table = fieldTable(sets, ["1", "2", "3", "4"], skSegd, byBlock = false)
      for row in table.rows:
        if row.name.endsWith(".channelType"):
          doAssert row.values == @["32 (time break)", "152 (source reference pilot)",
              "16 (seismic)", "16 (seismic)"] and row.differs, $row
        if row.name.endsWith(".scanTypeNumber"):
          doAssert row.values == @["1", "1", "1", "1"] and not row.differs, $row
      var areas: seq[RawBlock] # (the record's untyped general header block is raw too)
      for b in r.raw:
        if b.blockName in ["extended", "external"]: areas.add b
      doAssert areas.len == 2, $r.raw.len
      doAssert areas[0].blockName == "extended" and areas[0].size == 32
      doAssert areas[1].blockName == "external" and areas[1].size == 64
      var text = ""
      for b in areas[1].bytes: text.add char(b)
      doAssert text.startsWith(SegdExternalText), text
      doAssert dumpLines(areas[1].bytes) == 4
      let line = dumpLine(areas[1].bytes, areas[1].offset, 0)
      doAssert line.startsWith(toHex(areas[1].offset, 8) & "  76 69 65 77") and
        line.endsWith(SegdExternalText[0 .. 15]), line
      doAssert readRecordHeaders(openSeismic(fx.surveySegy()), 0).rows.len == 0 # not SEG-D
      f.close()

  block inspectorReadsTheRecordShown:
    # The File headers tab on screen (`ckInspect`): the record's headers are
    # read off the UI thread and come with the next drained answer; the
    # inspector's hold on the file ends; off screen, nothing is kept.
    withFixtures fx:
      var st = initAppState()
      let path = fx.areasSegd()
      discard st.shown(path)
      let reader = st.jobs.held(path) # the panel's reader's
      st.apply Command(kind: ckInspect, inspect: {ipRecord})
      doAssert st.inspection.answer.recordPath == "", "read on the UI thread"
      doAssert st.settle(st.inspection.answer.recordPath == path)
      let r = st.inspection.answer.record
      doAssert r.record == 0 and r.rows.len > 0 and r.raw.len == 3, r.problem
      doAssert not st.inspection.waiting
      doAssert waitUntil(st.jobs.held(path) == reader), "the inspector's hold did not end"
      st.apply Command(kind: ckInspect, inspect: {})
      doAssert st.inspection.answer.recordPath == "" and st.inspection.answer.traces.len == 0
      st.shutdown()

  block whichTracesTheTraceTabShows:
    # The selection; else the trace under the plot's pointer; else the traces
    # of the receiver under the map's pointer; else those pointed at last
    # (while "Follow the pointer" is on); the first 32, by id.
    var sel = Selection()
    doAssert chosenTraces(sel, true).by == cbNone
    sel.hover = 7
    doAssert chosenTraces(sel, true) == Chosen(by: cbPlotPointer, traces: @[7], total: 1)
    doAssert chosenTraces(sel, false).by == cbNone
    sel.hover = -1
    sel.hoverTraces = toIntSet([5, 3])
    doAssert chosenTraces(sel, true) == Chosen(by: cbMapPointer, traces: @[3, 5], total: 2)
    sel.hoverTraces = initIntSet()
    let last = Chosen(by: cbPlotPointer, traces: @[7], total: 1)
    doAssert chosenTraces(sel, true, last) == last, "the trace pointed at last went"
    doAssert chosenTraces(sel, false, last).by == cbNone
    doAssert chosenTraces(sel, true, Chosen(by: cbSelection, traces: @[2], total: 1)).by == cbNone
    for t in countdown(139, 100): sel.selected.incl t
    let many = chosenTraces(sel, true, last)
    doAssert many.by == cbSelection and many.total == 40 and many.traces.len == MaxInspected
    doAssert many.traces[0] == 100 and many.traces[^1] == 100 + MaxInspected - 1

  block inspectorReadsTraces:
    # The Trace tab on screen: the chosen traces' header fields and samples,
    # read off the UI thread; as recorded, then as displayed (a kill blanks a
    # trace, a reversal negates it, the display gain processes them).
    withFixtures fx:
      var st = initAppState()
      let path = fx.surveySegy()
      let s = st.shown(path)
      let reader = st.jobs.held(path)
      st.apply Command(kind: ckSelect, traces: @[s.base + 3, s.base + 7], mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders, ipTraceSamples})
      doAssert st.inspection.chosen.by == cbSelection
      doAssert st.inspection.answer.traces.len == 0, "read on the UI thread"
      doAssert st.settle(st.inspection.answer.traces.len == 2)
      for (k, channel) in [(0, 4), (1, 8)]:
        let d = st.inspection.answer.traces[k]
        doAssert d.problem.len == 0, d.problem
        doAssert d.id == s.base + channel - 1 and d.trace == channel - 1 and d.file == s.name
        doAssert d.rows.rowOf("trace", "fieldRecord").value == $FirstRecord
        doAssert d.rows.rowOf("trace", "fieldRecord").description ==
          fieldDescription(hbSegyTrace, "fieldRecord")
        doAssert d.samples.len == Samples and not d.displayed and d.dtMs == DtMs
        for i in 0 ..< Samples:
          doAssert d.samples[i] == surveySample(0, channel, i), $i
      let traces = st.inspection.answer.traces
      let table = fieldTable([traces[0].rows, traces[1].rows], ["4", "8"], skSegy)
      for row in table.rows:
        if row.name == "trace.fieldRecord": doAssert not row.differs, $row
        if row.name == "trace.groupX": doAssert row.differs, $row
      doAssert "Trace 4" in traceLabel(traces[0], false)
      doAssert dataText(traces).splitLines()[1].startsWith("0\t0\t" &
        sampleText(surveySample(0, 4, 0)) & '\t')
      doAssert waitUntil(st.jobs.held(path) == reader), "the inspector's hold did not end"
      # As displayed, with no gain: the killed trace blank, the reversed one negated.
      var d = st.panel(MainPanel).layers[0].display
      d.gain = dgNone
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base + 3],
        on: true)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[s.base + 7],
        on: true)
      var settings = st.settings
      settings.headers.asDisplayed = true
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.settle(st.inspection.answer.traces.len == 2 and
        st.inspection.answer.traces[0].displayed and not st.inspection.waiting)
      let shown = st.inspection.answer.traces
      for i in 0 ..< Samples:
        doAssert shown[0].samples[i] == 0, "the killed trace's sample " & $i
        doAssert shown[1].samples[i] == -surveySample(0, 8, i), "the reversed trace's sample " & $i
      # AGC: processed, so other values than recorded, all finite.
      d.gain = dgAgc
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      let before = st.inspection.answer.gen
      doAssert st.settle(st.inspection.answer.gen > before and not st.inspection.waiting)
      let agc = st.inspection.answer.traces[1]
      var other = false
      for i in 0 ..< Samples:
        doAssert abs(agc.samples[i]) < Inf
        if agc.samples[i] != -surveySample(0, 8, i): other = true
      doAssert other, "AGC changed nothing"
      # Off screen: nothing is kept, nothing is read.
      st.apply Command(kind: ckInspect, inspect: {})
      doAssert st.inspection.answer.traces.len == 0
      st.shutdown()

  block aLateAnswerIsNotKept:
    # The Trace tab asked for, then off screen at once (its tab or its window
    # closed) while its reader reads: the answer that comes after is dropped,
    # not kept off screen (up to 128 MiB of samples) or shown when the tab
    # comes back for other traces.
    withFixtures fx:
      var st = initAppState()
      let path = fx.surveySegy()
      let s = st.shown(path)
      let reader = st.jobs.held(path)
      st.apply Command(kind: ckSelect, traces: @[s.base, s.base + 1], mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders, ipTraceSamples})
      st.apply Command(kind: ckInspect, inspect: {})
      # its hold ends once it has posted its answer
      doAssert waitUntil(st.jobs.held(path) == reader), "the inspector's hold did not end"
      discard st.drainInbox()
      doAssert st.inspection.answer.traces.len == 0,
        "an answer taken off screen: " & $st.inspection.answer.traces.len & " traces"
      doAssert not st.inspection.waiting
      st.shutdown()

  block asDisplayedFollowsTheFileShown:
    # "As displayed" is the plot's processing, so only traces of the file the
    # plot shows are read so; a trace of another open file is read as
    # recorded, and read again, as displayed, once its file is shown.
    withFixtures fx:
      var st = initAppState()
      # two shots alike (the same gather kind and display: nothing else differs)
      discard st.shown(fx.mapShotSegy(0, 0))
      st.apply Command(kind: ckOpen, paths: @[fx.mapShotSegy(0, 1)])
      let k = st.findPanel(MainPanel)
      doAssert st.settle(st.sessions.len == 2 and st.panel(MainPanel).laidOut and
        st.shownFile(k) >= 0), "not opened"
      let notShown = 1 - st.shownFile(k) # (opening a file shows it)
      let (other, base) = (st.sessions[notShown].path, st.sessions[notShown].base)
      var settings = st.settings
      settings.headers.asDisplayed = true
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckSelect, traces: @[base], mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceSamples})
      doAssert st.settle(st.inspection.answer.traces.len == 1 and not st.inspection.waiting)
      doAssert not st.inspection.answer.traces[0].displayed
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
      doAssert st.settle(st.panel(MainPanel).laidOut and st.shownFile(k) >= 0 and
        st.sessions[st.shownFile(k)].path == other), "not shown"
      doAssert st.settle(st.inspection.answer.traces.len == 1 and
        st.inspection.answer.traces[0].displayed and not st.inspection.waiting),
        "not read again as displayed once its file is shown"
      st.shutdown()

  block asDisplayedFollowsTheSteps:
    # A step of the plot's pipeline given another parameter (the same number
    # of steps) asks for the samples as displayed again.
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.surveySegy())
      var settings = st.settings
      settings.headers.asDisplayed = true
      st.apply Command(kind: ckSettings, settings: settings)
      let k = st.findPanel(MainPanel)
      # (no command sets a pipeline yet: the panel's own, in place)
      let panel = cast[ptr Panel](addr st.panels[k])
      panel.layers[0].pipeline = initPipeline([agcOp(windowMs = 300)])
      st.apply Command(kind: ckSelect, traces: @[s.base + 2], mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceSamples})
      doAssert st.settle(st.inspection.answer.traces.len == 1 and not st.inspection.waiting and
        st.inspection.answer.traces[0].displayed)
      panel.layers[0].pipeline[0].agc.windowMs = 500
      discard st.drainInbox() # (which asks the reader for what changed, last)
      doAssert st.inspection.waiting, "not asked again for another AGC window"
      doAssert st.settle(not st.inspection.waiting)
      st.shutdown()

  block copiedTablesSayTheirColumns:
    # A table copied (Copy the table, Copy the column) starts with a line
    # naming its columns, so the values pasted elsewhere say which trace or
    # header they are of.
    let a = TraceDetail(trace: 3, file: "a.sgy", dtMs: 2, samples: @[1'f32, 2])
    let b = TraceDetail(trace: 7, file: "a.sgy", dtMs: 2, samples: @[3'f32, 4], displayed: true)
    let all = dataText([a, b])
    doAssert all.startsWith("Index\tTime (ms)\t" & traceLabel(a, false) & "\t" &
      traceLabel(b, false) & " as displayed\n0\t0\t1.0\t3.0\n"), all
    doAssert dataText([a, b], 1).startsWith("Index\tTime (ms)\t" & traceLabel(b, false) &
      " as displayed\n0\t0\t3.0\n")
    doAssert dataText([a, TraceDetail(trace: 1, file: "b.sgy", dtMs: 2,
      samples: @[5'f32])]).startsWith("Index\tTime (ms)\ta.sgy Trace 4\tb.sgy Trace 2\n")
    let table = FieldTable(columns: @["4", "8"], rows: @[TableRow(title: "Trace header"),
      TableRow(description: "Channel", name: "trace.channel", values: @["4", "8"])])
    doAssert tableText(table) == "Description\t4\t8\nTrace header\nChannel\t4\t8\n",
      tableText(table)
    doAssert tableText(table, 1) == "Description\t8\nTrace header\nChannel\t8\n"

  block copiesAreBounded:
    # A copy of the Data tab is made on the UI thread, in the frame of the
    # click: it takes at most `MaxCopiedValues` samples, the first rows of a
    # longer table (32 traces of a million samples were 400 MB of text).
    var many: seq[TraceDetail]
    for k in 0 ..< MaxInspected:
      many.add TraceDetail(trace: k, file: "a.sgy", dtMs: 1, samples: newSeq[float32](50_000))
    let t0 = getMonoTime()
    let text = dataText(many)
    let took = getMonoTime() - t0
    let rows = MaxCopiedValues div MaxInspected
    doAssert text.countLines - 1 == rows + 1, $(text.countLines - 1) & " lines" # and the names
    doAssert copiedRows(50_000, MaxInspected) == rows and copiedRows(10, MaxInspected) == 10
    doAssert dataText(many, 3).countLines - 1 == 50_000 + 1 # a column: all of it
    many[3].samples.setLen 300_000
    doAssert dataText(many, 3).countLines - 1 == MaxCopiedValues + 1
    doAssert copiedRows(3, 1) == 3 and copiedRows(0, 0) == 0
    echo "theaders: a copy of ", MaxCopiedValues, " samples: ", text.len div 1000, " kB in ",
      took.inMilliseconds, " ms"

  block bytesPastFourGiB:
    # A block's offsets past 4 GiB (a later record of a large SEG-D file, a
    # SEG-Y trailer) whole, not their last eight hex digits.
    let bytes = newSeq[byte](32)
    doAssert dumpLine(bytes, 0x1_2345_6780'i64, 1).startsWith("123456790  "),
      dumpLine(bytes, 0x1_2345_6780'i64, 1)
    doAssert dumpLine(bytes, 0x10, 0).startsWith("00000010  ")

  block longTextCutWhole:
    # A long first line (the CRS text in the Summary) is cut before a whole
    # character, never inside one.
    var text = ""
    for i in 0 ..< 99: text.add 'a'
    text.add "é" # two bytes, the 100th and 101st
    text.add "bbbbbb"
    let cut = firstLine(text)
    doAssert cut == text[0 ..< 99] & "...", cut

  block everyFieldDescribed:
    # Every field parseSEG names has words of its own, short enough for a
    # table's column.
    for k in HeaderBlock:
      for n in fieldNames(k):
        let d = fieldDescription(k, n)
        doAssert d.len > 0 and d.len <= 70, $k & "." & n & ": " & d
    doAssert fieldDescription(hbSegyTrace, "sourceX").startsWith("Source X coordinate")
    doAssert fieldDescription(hbSegyBinary, "formatCode") == "Data sample format code"
    doAssert fieldDescription(hbSeg2Trace, "SAMPLE_INTERVAL") == "Sample interval"
    doAssert wordsOf("receiverLineNumber") == "Receiver line number"
    doAssert wordsOf("tuple1Coord1") == "Tuple 1 coord 1" and wordsOf("") == ""

  block wordsOfHeaderBlocks:
    doAssert blockTitle("trace", skSegy) == "Trace header"
    doAssert blockTitle("ext1", skSegd) == "Trace header extension 1"
    doAssert blockTitle("gh12", skSegd) == "General header 12"
    doAssert blockTitle("st1cs3", skSegd) == "Channel set 3 (scan type 1)"
    doAssert blockTitle("st2skew", skSegd) == "Skew (scan type 2)"
    doAssert blockTitle("extended", skSegd) == "Extended header"
    doAssert blockTitle("extended", skSegy) == "Extended textual headers"
    doAssert blockTitle("label", skSegd) == "Storage unit label"
    doAssert blockTitle("file", skSeg2) == "File descriptor block"
    doAssert grouped(1234567) == "1 234 567" and grouped(-1000) == "-1 000" and grouped(12) == "12"
    doAssert bytesText(1) == "1 byte" and bytesText(2048) == "2 048 bytes (2.0 KiB)"
    doAssert latin1("caf\xE9\x01") == "café."
    doAssert exactText(2.0) == "2" and exactText(0.1) == "0.1"

  block findAField:
    # Find in a header table keeps the fields whose description, name or
    # value holds the text, each under its block's title.
    let rows = @[FieldRow(blockName: "binary", field: "jobId", description: "Job identification",
      value: "7", offset: 3200, size: 4, blockOffset: 3200, blockSize: 400),
      FieldRow(blockName: "binary", field: "sampleInterval", description: "Sample interval",
      value: "2000", offset: 3216, size: 2, blockOffset: 3200, blockSize: 400)]
    let t = fieldTable([rows], ["Value"], skSegy)
    doAssert t.rows.len == 3 and t.rows[0].title.len > 0
    doAssert t.rows[2].at == @[3216'i64] and t.rows[2].size == 2 and t.rows[2].blockName == "binary"
    let f = filtered(t, "INTERVAL")
    doAssert f.rows.len == 2 and f.rows[0].title == t.rows[0].title and
      f.rows[1].name == "binary.sampleInterval", $f.rows.len
    doAssert filtered(t, "2000").rows.len == 2, "a value is not found"
    doAssert filtered(t, "nothing").rows.len == 0
    doAssert filtered(t, " ").rows.len == 3

  block bytesReadEveryWay:
    # The hex pane's readings of a field's bytes.
    proc value(r: seq[Reading]; label: string): string =
      for x in r:
        if x.label == label: return x.value
    let two = byteReadings([0x07'u8, 0xD0])
    doAssert two.value("Integer, big-endian") == "2000" and
      two.value("Integer, little-endian") == "-12281" and two.value("Unsigned, little-endian") ==
      "53255", $two
    doAssert two.value("BCD") == "not BCD (a nibble past 9)"
    doAssert byteReadings([0x20'u8, 0x00]).value("BCD") == "2000"
    let four = byteReadings([0x42'u8, 0x64, 0x00, 0x00]) # IBM 100.0; IEEE 57.0
    doAssert four.value("IBM float") == "100" and four.value("IEEE float, big-endian") == "57"
    doAssert four.value("Text") == "Bd.." and four.value("Bytes") == "42 64 00 00"
    doAssert byteReadings([1'u8, 2, 3]).value("Unsigned, little-endian") == "197121"
    doAssert byteReadings([0xFF'u8]).value("Signed") == "-1"
    let eight = byteReadings([0x40'u8, 0x59, 0, 0, 0, 0, 0, 0])
    doAssert eight.value("IEEE float, big-endian") == "100"
    doAssert byteReadings([1'u8, 2, 3, 4, 5]).len == 0
    doAssert dumpColumn(0) == 10 and dumpColumn(7) == 31 and dumpColumn(8) == 35

  block blocksForTheHexPane:
    # The bytes of the blocks with named fields are read with the file (the
    # binary header), with a SEG-D record's headers and with a trace's.
    withFixtures fx:
      var st = initAppState()
      let s = st.shown(fx.surveySegy())
      var binary = -1
      for i, b in s.facts.blocks:
        if b.blockName == "binary": binary = i
      doAssert binary >= 0 and s.facts.blocks[binary].offset == 3200 and
        s.facts.blocks[binary].bytes.len == 400, $s.facts.blocks.len
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders})
      st.apply Command(kind: ckSelect, traces: @[s.base + 1], mode: smReplace)
      doAssert st.settle(not st.inspection.waiting and st.inspection.answer.traces.len == 1 and
        st.inspection.answer.traces[0].rows.len > 0)
      let d = st.inspection.answer.traces[0]
      doAssert d.blocks.len >= 1 and d.blocks[0].blockName == "trace" and
        d.blocks[0].bytes.len == 240, $d.blocks.len
      st.shutdown()
      var sd = initAppState()
      discard sd.shown(fx.twoSetSegd())
      sd.apply Command(kind: ckInspect, inspect: {ipRecord})
      doAssert sd.settle(not sd.inspection.waiting and sd.inspection.answer.record.rows.len > 0)
      doAssert sd.inspection.answer.record.blocks.len > 0 and
        sd.inspection.answer.record.blocks[0].blockName == "gh1",
            $sd.inspection.answer.record.blocks.len
      sd.shutdown()

  block stanzasOfTheDemoLine:
    # The demo post-stack line's extended textual headers: their stanzas,
    # each with its text or its bytes.
    withFixtures fx:
      for name in demoFileNames:
        var st = initAppState()
        let s = st.shown(fx.demoFile(name))
        if s.file.kind == skSegy and s.facts.extendedText.len > 0:
          doAssert s.facts.stanzas.len > 0, name & ": no stanza"
          var text = false
          for f in s.facts.stanzas:
            doAssert f.key.len > 0 and ":" in f.key
            if f.kind == skText and f.text.len > 0: text = true
          doAssert text, name & ": no text stanza"
        st.shutdown()

when isMainModule:
  main()
