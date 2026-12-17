## A project's chosen text header template is the text header of every SEG-Y
## file the Output writes (one file and a batch; the like path, which copies
## the source's headers, and the keys path, built from header keys): the
## template rendered for that file, in the template's character set (the
## source's own on the like path). Cards 39 and 40 stay the library's. With
## no template, the header names the source, trace edits, reference and version.
## A template that cannot be filled in for a file uses that same default
## header and the result line says why; the batch goes on.
##
## Seen to fail with strutils.escape restored. It escaped the apostrophe in O'Brien_L1.sgy
## and the double quotes and backslash in the reference name. Without `fullText`
## on the like path, the header was the source's ("C 1 {stem}" was not written).
## Without it on the keys path, the header was "WRITTEN BY parseSEG". With that path's
## `textEncoding` left EBCDIC, the ASCII template's file was EBCDIC. With `firstLast`
## empty, the `{record}` check for records 5 and 9 failed. It expected `5-9`.
## With a failed render still written, the file with record 0 held "{record}".
##
## Without the generated default, the first card did not name the source.
## With empty `fullText` sent to the library, a blank template was replaced
## by the source header.
## The edit fixtures distinguish enabled edits, applied edits and enabled filters
## that a trace excludes. The first interval check failed with filters above
## Nyquist reported as applied. The output text command reaches the generated
## header through the same dispatcher the client uses.
## Without forwarding the reference to the template renderer, the stored
## sweep and both record-trace references appeared as "REFERENCE: none".
## With a refused template reported the header it would have had, it did not
## say the viewSEG default text header was written.
##
## Without writing the survey positions card after close, the joined ASCII output failed
## with "joined: wrong survey positions card".
## With keep-own reopening the input, a text template failed after the input was unlinked.
## With the session's keys used for template ranges, the held range became 999-999.
## Without translating a truncated header read, the cut template reported the library's words.
##
## Runs on a copy of samples/land/shots.sgy and samples/land/shots.sgd and on
## small files written here.

import std/[assertions, json, options, os, sequtils, strutils]
import parseSEG
import parseSEG/model/traceindex
when not defined(windows):
  from viewSEG/core/cutfile import cutWords
import viewSEG/core/[edits, jobs, outputbatch, outputjobs, outputtext, processing, state,
  vendormaps]
from viewSEG/core/references import PilotRule
from viewSEG/core/versions import ViewSEGVersion
import viewSEG/remote/tools
import utils/[vendorfile, waiting]

const root = currentSourcePath().parentDir.parentDir

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc tpl(encoding: TextEncoding; lines: varargs[string]): Option[OutputText] =
  some(OutputText(name: "Survey", encoding: encoding, lines: @lines))

proc runOne(source, dest: string; opts: OutputOptions; edits = FileEdits();
    keys = true): OutputResult =
  var file = openSeismic(source, keys = keys)
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(source, dest),
    outputWork(addr file, source, dest, opts, edits, @[source], addr sink[]))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}), "the write did not finish"
  doAssert jobs.state(id) == jsDone, jobs.info(id).get.error & " / " & sink.result.reason
  file.close()
  sink.result

proc cardsOf(path: string): seq[string] =
  var f = openSeismic(path, keys = false)
  result = f.textHeader.split('\n')
  f.close()

proc padded(line: string): string = line & repeat(' ', 80 - line.len)

proc encodingOf(path: string): TextEncoding =
  var f = openSeismic(path, keys = false)
  result = f.index.segy.text.encoding
  f.close()

proc writeSmall(path: string; encoding: TextEncoding; records: openArray[float64];
    dead = -1; aux = -1; text = @["SMALL SOURCE"]; lastPoint = 103.0) =
  ## One trace per record number.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1,
    textEncoding: encoding, text: text))
  for i, r in records:
    var k = initTraceKeys()
    k.record = r
    k.srcPoint = if i == records.high: lastPoint else: 103.0
    k.channel = float64(i + 1)
    k.intervalUs = 2000.0
    if i == dead: (k.traceCode, k.status) = (2'i16, tsDead)
    elif i == aux: (k.traceCode, k.status) = (5'i16, tsAuxiliary)
    else: (k.traceCode, k.status) = (1'i16, tsLive)
    var samples: array[16, float32]
    samples[0] = float32(i)
    samples[1] = 1.0
    w.writeTrace(k, samples)
  doAssert w.close().len == 0

proc main*() =
  let land = root / "samples" / "land"
  let base = getTempDir() / ("viewseg-otw-" & $getCurrentProcessId())
  let inDir = base / "in"
  let dir = base / "out" ## every output; sources are in `inDir`
  createDir(inDir)
  createDir(dir)
  let segy = inDir / "shots.sgy"
  let segd = inDir / "shots.sgd"
  copyFile(land / "shots.sgy", segy)
  copyFile(land / "shots.sgd", segd)
  let ebcdic = tpl(teEbcdic, "C 1 FROM {stem}", "C 2 FILE {file}", "", "C 4 \xc3\xa9t\xc3\xa9",
    "C 5 WRITTEN {date}")
  let wantLines = @["C 1 FROM shots", "C 2 FILE shots.sgy", "", "C 4 \xc3\xa9t\xc3\xa9"]

  proc check(cards: seq[string]; stem, file: string) =
    doAssert cards.len == 40
    doAssert cards[0] == padded("C 1 FROM " & stem), cards[0]
    doAssert cards[1] == padded("C 2 FILE " & file), cards[1]
    doAssert cards[2] == padded(""), "a blank line was not blank"
    doAssert cards[3] == padded("C 4 \xe9t\xe9"), "Latin-1 bytes: " & cards[3]
    doAssert cards[4].startsWith("C 5 WRITTEN 20") and cards[4].len == 80, cards[4]
    for i in 5 ..< 38: doAssert cards[i] == padded(""), "card " & $(i + 1)
    doAssert cards[38].startsWith("C39"), "card 39 is the library's: " & cards[38]
    doAssert "END TEXTUAL HEADER" in cards[39], "card 40 is the library's: " & cards[39]

  block likeEbcdic:
    let dest = dir / "like-ebcdic.sgy"
    let r = runOne(segy, dest, OutputOptions(format: ofSegy, headerText: ebcdic))
    doAssert r.ok
    doAssert "Text header: template 'Survey'." in r.lines, $r.lines
    check(cardsOf(dest), "shots", "shots.sgy")
    doAssert encodingOf(dest) == teEbcdic

  block keysEbcdic:
    let dest = dir / "keys-ebcdic.sgy"
    let r = runOne(segd, dest, OutputOptions(format: ofSegy, headerText: ebcdic))
    doAssert r.ok
    doAssert "Text header: template 'Survey'." in r.lines, $r.lines
    let cards = cardsOf(dest)
    doAssert cards[0] == padded("C 1 FROM shots") and cards[1] == padded("C 2 FILE shots.sgd"),
      cards[0] & "|" & cards[1]
    doAssert cards[38].startsWith("C39") and "END TEXTUAL HEADER" in cards[39]
    doAssert encodingOf(dest) == teEbcdic

  block keysAscii:
    let dest = dir / "keys-ascii.sgy"
    let t = tpl(teAscii, "C 1 {stem}", "C 2 ABC {record:2}")
    let r = runOne(segd, dest, OutputOptions(format: ofSegy, headerText: t))
    doAssert r.ok and "Text header: template 'Survey'." in r.lines, $r.lines
    doAssert encodingOf(dest) == teAscii, "the ASCII template was written as EBCDIC"
    let cards = cardsOf(dest)
    doAssert cards[0] == padded("C 1 shots") and cards[1] == padded("C 2 ABC 01-06"), cards[1]

  block likeAscii:
    let small = inDir / "small-ascii.sgy"
    writeSmall(small, teAscii, [5.0, 5.0])
    let t = tpl(teAscii, "C 1 {stem} R{record:3}")
    let dest = dir / "like-ascii.sgy"
    let r = runOne(small, dest, OutputOptions(format: ofSegy, headerText: t))
    doAssert r.ok and "Text header: template 'Survey'." in r.lines, $r.lines
    doAssert encodingOf(dest) == teAscii
    doAssert cardsOf(dest)[0] == padded("C 1 small-ascii R005"), cardsOf(dest)[0]
    # An EBCDIC template on an ASCII source takes the source's character set.
    let dest2 = dir / "like-recoded.sgy"
    let r2 = runOne(small, dest2, OutputOptions(format: ofSegy,
      headerText: tpl(teEbcdic, "C 1 {stem}")))
    doAssert r2.ok
    doAssert encodingOf(dest2) == teAscii
    doAssert cardsOf(dest2)[0] == padded("C 1 small-ascii")
    var said = false
    for l in r2.lines:
      if "own character set (ASCII)" in l: said = true
    doAssert said, $r2.lines

  block quotedName:
    let quoted = inDir / "O'Brien_L1.sgy"
    copyFile(segy, quoted)
    let dest = dir / "quoted-out.sgy"
    let run = runOne(quoted, dest, OutputOptions(format: ofSegy))
    doAssert run.ok, $run.lines
    let card = cardsOf(dest)[0]
    doAssert card == padded("C 1 SOURCE: " & quoted.extractFilename),
      "the source name must keep its apostrophe. Card was " & card

  block blankTemplate:
    let dest = dir / "blank.sgy"
    let run = runOne(segy, dest, OutputOptions(format: ofSegy, headerText: tpl(teEbcdic)))
    doAssert run.ok and "Text header: template 'Survey'." in run.lines, $run.lines
    let cards = cardsOf(dest)
    doAssert cards[0..<38] == newSeqWith(38, padded("")),
      "a blank template was replaced by the source header"
    doAssert "END TEXTUAL HEADER" in cards[39]

  block defaultHeader:
    for source in [segy, segd]:
      let plain = dir / "plain-" & source.extractFilename & ".sgy"
      let templated = dir / "templated-" & source.extractFilename & ".sgy"
      let a = runOne(source, plain, OutputOptions(format: ofSegy))
      doAssert a.ok
      for l in a.lines: doAssert not l.startsWith("Text header"), l
      let cards = cardsOf(plain)
      doAssert cards[0] == padded("C 1 SOURCE: " & source.extractFilename),
        "default header does not name the source: " & cards[0]
      doAssert cards[1] == padded("C 2 EDITS: none")
      doAssert cards[2] == padded("C 3 REFERENCE: none")
      doAssert cards[3] == padded("C 4 WRITTEN BY viewSEG " & ViewSEGVersion)
      let b = runOne(source, templated, OutputOptions(format: ofSegy,
        headerText: tpl(teEbcdic, "C 1 CHANGED")))
      doAssert b.ok
      let x = readFile(plain)
      let y = readFile(templated)
      doAssert x.len == y.len
      doAssert x[0 ..< 3200] != y[0 ..< 3200], "the template did not change the header"
      doAssert x[3200 .. ^1] == y[3200 .. ^1], "more than the text header changed"
  block defaultEdits:
    let source = inDir / "edited.sgy"
    writeSmall(source, teAscii, [5.0, 5.0, 9.0])
    var edits: FileEdits
    discard edits.change(teReversed, [0], true)
    discard edits.change(teKilled, [1], true)
    discard edits.setTimeShifts([0], 2.0, 2.0)
    let dest = dir / "edited-out.sgy"
    let opts = OutputOptions(format: ofSegy, applyReversals: true, applyShifts: true,
      dropKilled: true)
    let r = runOne(source, dest, opts, edits, keys = false)
    doAssert r.ok and r.written == 2 and r.dropped == 1, r.reason
    doAssert encodingOf(dest) == teAscii
    let cards = cardsOf(dest)
    doAssert cards[1] == padded("C 2 EDITS: polarity reversals, time shifts, killed traces omitted"),
      cards[1]
    doAssert "FIRST SOURCE RECORD: 5" in cards[4], "default header lost the first field record"
    doAssert padded("C 1 SMALL SOURCE") in cards, "default header lost the source card"
    let noKeys = dir / "edited-without-keys.sgy"
    doAssert runOne(source, noKeys, OutputOptions(format: ofSegy), keys = false).ok,
      "default header needs to work on a source opened without keys"
    let ignored = dir / "edited-ignored.sgy"
    doAssert runOne(source, ignored, OutputOptions(format: ofSegy), edits).ok
    doAssert cardsOf(ignored)[1] == padded("C 2 EDITS: none"), "disabled edits were reported"
    let custom = dir / "edited-custom.sgy"
    var chosen = opts
    chosen.headerText = tpl(teAscii, "C 1 {edits}", "C 2 {reference}", "C 3 {version}")
    doAssert runOne(source, custom, chosen, edits).ok
    doAssert cardsOf(custom)[0] == padded("C 1 polarity reversals, time shifts, killed traces omitted")
    doAssert cardsOf(custom)[1] == padded("C 2 none")
    doAssert cardsOf(custom)[2] == padded("C 3 " & ViewSEGVersion)

  block correlatedReference:
    let source = inDir / "reference.sgy"
    writeSmall(source, teAscii, [5.0, 5.0, 5.0, 5.0], aux = 3)
    let header = tpl(teAscii, "C 1 REFERENCE: {reference}")
    let stored = OutputCorrelation(reference: @[0.0'f32, 1.0, 0.5], referenceDtMs: 2.0,
      referenceName: "Stored sweep")
    let auxiliary = OutputCorrelation(pilot: some(PilotRule(name: "First auxiliary", aux: true,
      trace: 1, spanMs: 6.0)))
    let position = OutputCorrelation(pilot: some(PilotRule(name: "First auxiliary",
      trace: 4, spanMs: 6.0)))
    var cards: seq[string] = @[]
    for i, correlation in [stored, auxiliary, position]:
      let dest = dir / ("reference-" & $i & ".sgy")
      let r = runOne(source, dest, OutputOptions(format: ofSegy, headerText: header,
        correlation: some(correlation)))
      doAssert r.ok, r.reason
      cards.add cardsOf(dest)[0]
    doAssert cards == @[
      padded("C 1 REFERENCE: Stored sweep"),
      padded("C 1 REFERENCE: auxiliary trace 1 of the record: First auxiliary"),
      padded("C 1 REFERENCE: trace 4 of the record: First auxiliary")], $cards

  block agentChoosesDefault:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(base / "config")
    st.apply Command(kind: ckNewProject, projectPath: base / "project", dataFolders: @[inDir])
    doAssert waitUntil((discard st.drainInbox(); st.inProject and st.projectOpening.len == 0)),
      "the project for the output text command was not made"
    st.apply Command(kind: ckOutputText, textAction: otaSave, textTemplate: ebcdic.get)
    st.apply Command(kind: ckOutputText, textAction: otaChoose, textTemplate: ebcdic.get)
    doAssert st.outputTextInEffect == "Survey"
    st.useLiveAgentLevel(alKeep)
    let args = %*{"kind": "output text", "textAction": "choose", "textTemplate": {"name": ""}}
    var applied = false
    let answer = parseJson(st.runCommand(Frontend(), $args, applied))
    doAssert applied and not answer{"isError"}.getBool, $answer
    let chosen = chosenText(st.outputTextsInEffect, st.outputTextInEffect)
    let dest = dir / "agent-default.sgy"
    doAssert runOne(segy, dest, OutputOptions(format: ofSegy, headerText: chosen)).ok
    doAssert cardsOf(dest)[0] == padded("C 1 SOURCE: shots.sgy"),
      "the output text command did not restore the generated header"

  block editsOnlyOnWrittenTraces:
    let source = inDir / "dead-and-dropped.sgy"
    writeSmall(source, teEbcdic, [5.0, 5.0, 5.0], dead = 0, aux = 2)
    var edits: FileEdits
    discard edits.change(teReversed, [0, 1], true)
    discard edits.change(teKilled, [1], true)
    discard edits.setTimeShifts([2], 2.0, 2.0)
    let opts = OutputOptions(format: ofSegy, applyReversals: true, applyShifts: true,
      dropKilled: true, applyOwnFilters: true)
    let dest = dir / "dead-and-dropped-out.sgy"
    doAssert runOne(source, dest, opts, edits).ok
    doAssert cardsOf(dest)[1] == padded("C 2 EDITS: killed traces omitted"),
      "an edit on a dead or dropped trace, or a shift on an auxiliary trace, was reported"

  block filterProvenance:
    let source = inDir / "filters.sgy"
    writeSmall(source, teEbcdic, [5.0, 5.0])
    let filter = bounded(Processing(band: pbBandPass, f1: 8, f2: 12, f3: 40, f4: 50))
    var edits: FileEdits
    discard edits.setOwnFilters([0], OwnFilter(spec: filter))
    let dest = dir / "filters-out.sgy"
    let opts = OutputOptions(format: ofSegy, applyOwnFilters: true,
      applyProcessing: true, processing: filter)
    doAssert runOne(source, dest, opts, edits).ok
    doAssert cardsOf(dest)[1] == padded("C 2 EDITS: trace filters, Seismic window filters"),
      "the applied filters were not reported"
    discard edits.setOwnFilters([0], OwnFilter(spec: filter, place: fpInstead))
    discard edits.change(teExcluded, [1], true)
    let excluded = dir / "plot-excluded.sgy"
    doAssert runOne(source, excluded, opts, edits).ok
    doAssert cardsOf(excluded)[1] == padded("C 2 EDITS: trace filters"),
      "the excluded Seismic window filters were reported"

  block editsSkippedAtTheSampleInterval:
    let source = inDir / "sample-interval.sgy"
    writeSmall(source, teEbcdic, [5.0])
    let filter = bounded(Processing(notches: @[NotchFilter(on: true, hz: 300, widthHz: 4)]))
    var edits: FileEdits
    discard edits.setOwnFilters([0], OwnFilter(spec: filter))
    let filterOpts = OutputOptions(format: ofSegy, applyOwnFilters: true,
      applyProcessing: true, processing: filter)
    let filterDest = dir / "no-filter-at-interval.sgy"
    doAssert runOne(source, filterDest, filterOpts, edits).ok
    doAssert cardsOf(filterDest)[1] == padded("C 2 EDITS: none"),
      "filters above Nyquist were reported"
    discard edits.setTimeShifts([0], 0.5, 0.5)
    let shiftDest = dir / "no-shift-at-interval.sgy"
    let shiftOpts = OutputOptions(format: ofSegy, applyShifts: true)
    doAssert runOne(source, shiftDest, shiftOpts, edits).ok
    doAssert cardsOf(shiftDest)[1] == padded("C 2 EDITS: none"),
      "a shift that rounded to zero was reported"

  block editsWithReference:
    let source = inDir / (repeat('x', 90) & ".sgy")
    writeSmall(source, teAscii, [5.0])
    var edits: FileEdits
    discard edits.change(teReversed, [0], true)
    let opts = OutputOptions(format: ofSegy, applyReversals: true,
      correlation: some(OutputCorrelation(reference: @[1.0'f32, 2.0'f32],
        referenceDtMs: 2.0, referenceName: "First \"sweep\"\\x")))
    let dest = dir / "edited-correlated.sgy"
    doAssert runOne(source, dest, opts, edits).ok
    let cards = cardsOf(dest)
    doAssert cards[0][12..^1] & cards[1][4..^1].strip == source.extractFilename,
      "a wrapped source name was not readable"
    doAssert cards[2] == padded("C 3 EDITS: polarity reversals")
    doAssert cards[3] == padded("C 4 REFERENCE: First \"sweep\"\\x"),
      "the reference name must keep its quotes and backslash. Card was " & cards[3]
    doAssert cards[4] == padded("C 5 WRITTEN BY viewSEG " & ViewSEGVersion)
    var longName = opts
    var reference = opts.correlation.get
    reference.referenceName = repeat('x', 700)
    longName.correlation = some(reference)
    let longDest = dir / "long-reference.sgy"
    doAssert runOne(source, longDest, longName).ok
    let bounded = cardsOf(longDest)
    doAssert bounded[10].endsWith("..."), "a long reference must fit in eight cards"
    doAssert bounded[11] == padded("C12 WRITTEN BY viewSEG " & ViewSEGVersion)

  block sourceCardsFit:
    var text = newSeq[string](38)
    let source = inDir / "source-cards.sgy"
    let dest = dir / "source-cards-out.sgy"
    text[0] = "FIRST SOURCE CARD"
    text[37] = "LAST SOURCE CARD"
    writeSmall(source, teAscii, [5.0], text = text)
    doAssert runOne(source, dest, OutputOptions(format: ofSegy)).ok
    let sparse = cardsOf(dest)
    doAssert "FIRST SOURCE CARD" in sparse[5] and "LAST SOURCE CARD" in sparse[6],
      "blank source cards displaced source text"

    var sourceBytes = readFile(source)
    sourceBytes[4] = '\x80'
    writeFile(source, sourceBytes)
    let cleanedDest = dir / "source-cards-cleaned.sgy"
    doAssert runOne(source, cleanedDest, OutputOptions(format: ofSegy)).ok,
      "an invalid source character prevented the output"
    doAssert cardsOf(cleanedDest)[5] == padded("C 1  IRST SOURCE CARD")

    for i in 0..<text.len: text[i] = "Original card " & $(i + 1)
    let denseSource = inDir / "dense-source.sgy"
    let denseDest = dir / "dense-out.sgy"
    writeSmall(denseSource, teEbcdic, [5.0], text = text)
    doAssert runOne(denseSource, denseDest, OutputOptions(format: ofSegy)).ok,
      "a full source text header overflowed the output cards"
    let dense = cardsOf(denseDest)
    doAssert "Original card 1" in dense[5] and "Original card 33" in dense[37]
    doAssert dense[38].startsWith("C39") and "END TEXTUAL HEADER" in dense[39]

  block firstLastRecords:
    let small = inDir / "two-records.sgy"
    writeSmall(small, teEbcdic, [5.0, 5.0, 9.0])
    for (name, source) in [("like", small)]:
      let dest = dir / "firstlast-" & name & ".sgy"
      let r = runOne(source, dest, OutputOptions(format: ofSegy,
        headerText: tpl(teEbcdic, "C 1 RECORD {record}")))
      doAssert r.ok, r.reason
      doAssert cardsOf(dest)[0] == padded("C 1 RECORD 5-9"), cardsOf(dest)[0]

  block negativeRange:
    ## Seen to fail: with the hyphen kept, the card read `C 1 RECORD -5-3`.
    let small = inDir / "negative-records.sgy"
    writeSmall(small, teEbcdic, [-5.0, -5.0, 3.0])
    let dest = dir / "negative.sgy"
    let r = runOne(small, dest, OutputOptions(format: ofSegy,
      headerText: tpl(teEbcdic, "C 1 RECORD {record}")))
    doAssert r.ok, r.reason
    doAssert cardsOf(dest)[0] == padded("C 1 RECORD -5 to 3"), cardsOf(dest)[0]

  block vendorToken:
    ## Seen to fail (broken, then restored): with the template's vendor names not passed on,
    ## the card kept `{vendor:batch}` and the result said it was not in the file.
    var reg: VendorRegistry
    reg.addMap loadVendorMap(MapText)
    publishVendors(reg)
    defer: publishVendors(VendorRegistry())
    let source = inDir / "vendor-one.sgd"
    writeRecords(source, [1])
    let again = dir / "vendor-one.sgy"
    let ok = runOne(source, again, OutputOptions(format: ofSegy, headerText: tpl(teEbcdic,
      "C 1 BATCH {vendor:batch}")))
    doAssert ok.ok, ok.reason
    doAssert cardsOf(again)[0] == padded("C 1 BATCH 41"), cardsOf(again)[0]
    let two = inDir / "vendor-two.sgd"
    writeLines(two)
    let ranged = dir / "vendor-two.sgy"
    doAssert runOne(two, ranged, OutputOptions(format: ofSegy, headerText: tpl(teEbcdic,
      "C 1 BATCH {vendor:batch}"))).ok
    doAssert cardsOf(ranged)[0] == padded("C 1 BATCH 40-41"), cardsOf(ranged)[0]
    let lost = dir / "vendor-nope.sgy"
    let missing = runOne(two, lost, OutputOptions(format: ofSegy, headerText: tpl(teEbcdic,
      "C 1 {vendor:nope}")))
    var why = ""
    for l in missing.lines:
      if l.startsWith("Text header:"): why = l
    doAssert "{vendor:nope} is not in this file." in why, why

  block renderFails:
    let dest = dir / "failed.sgy"
    let plain = dir / "failed-plain.sgy"
    doAssert runOne(segy, plain, OutputOptions(format: ofSegy)).ok
    let r = runOne(segy, dest, OutputOptions(format: ofSegy,
      headerText: tpl(teEbcdic, "C 1 {vibrator}")))
    doAssert r.ok, r.reason
    doAssert r.written > 0
    var said = ""
    for l in r.lines:
      if l.startsWith("Text header:"): said = l
    doAssert said == "Text header: template 'Survey' was not used for this file: Line 1: " &
      "{vibrator} is not in this file. The viewSEG default text header was written.", said
    doAssert readFile(dest) == readFile(plain), "a failed template changed the file"

  block batchPerFile:
    let src = inDir / "batch"
    let outDir = base / "batch-out"
    createDir(src)
    createDir(outDir)
    createDir(base / "mem")
    writeSmall(src / "one.sgy", teEbcdic, [5.0, 5.0])
    writeSmall(src / "zero.sgy", teEbcdic, [0.0, 0.0])
    writeSmall(src / "three.sgy", teEbcdic, [7.0, 7.0])
    let items = @[BatchItem(source: src / "one.sgy", relative: "one.sgy"),
      BatchItem(source: src / "zero.sgy", relative: "zero.sgy"),
      BatchItem(source: src / "three.sgy", relative: "three.sgy")]
    let ask = BatchAsk(root: src, items: items, destRoot: outDir,
      options: OutputOptions(format: ofSegy,
        headerText: tpl(teEbcdic, "C 1 {stem} REC {record}")))
    let jobs = initJobs()
    let sink = BatchSink()
    let id = jobs.submit(outputBatchSpec(ask),
      outputBatchWork(ask, RecordsAccess(), @[], addr sink[]))
    doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}), "the batch did not end"
    doAssert jobs.state(id) == jsDone, jobs.info(id).get.error
    let got = sink.result
    doAssert got.written == 3 and got.failed == 0, $got.written & "/" & $got.failed
    doAssert cardsOf(outDir / "one.sgy")[0] == padded("C 1 one REC 5")
    doAssert cardsOf(outDir / "three.sgy")[0] == padded("C 1 three REC 7")
    let zero = cardsOf(outDir / "zero.sgy")
    doAssert zero[0] == padded("C 1 SOURCE: zero.sgy"),
      "the file the template cannot fill uses the default header"
    doAssert "FIRST SOURCE RECORD" notin zero[4], "a missing record number was stamped"
    var said: seq[string] = @[]
    for it in got.items:
      for l in it.lines:
        if l.startsWith("Text header:"): said.add it.relative & ": " & l
    doAssert said.len == 3, $said
    doAssert "one.sgy: Text header: template 'Survey'." in said, $said
    doAssert said[1].startsWith("zero.sgy: Text header: template 'Survey' was not used"), said[1]

  block lowestHighest:
    let small = inDir / "unordered.sgy"
    writeSmall(small, teEbcdic, [5.0, 9.0, 3.0])
    let dest = dir / "unordered-out.sgy"
    let r = runOne(small, dest, OutputOptions(format: ofSegy,
      headerText: tpl(teEbcdic, "C 1 RECORD {record}")))
    doAssert r.ok, r.reason
    doAssert cardsOf(dest)[0] == padded("C 1 RECORD 3-9"), cardsOf(dest)[0]

  block refusedAtOpenKeepsCharset:
    # The library refuses an ASCII header that reads as a tape label; the
    # file is then the one a write with no template makes, EBCDIC bytes too.
    let t = tpl(teAscii, "0001SYTEST", repeat(' ', 48) & "CX")
    let plain = dir / "label-plain.sgy"
    doAssert runOne(segd, plain, OutputOptions(format: ofSegy)).ok
    let dest = dir / "label.sgy"
    let r = runOne(segd, dest, OutputOptions(format: ofSegy, headerText: t))
    doAssert r.ok, r.reason
    var said = false
    for l in r.lines:
      if l.startsWith("Text header: template 'Survey' was not used for this file:"): said = true
      doAssert l != "Text header: template 'Survey'.", "said it was used"
    doAssert said, $r.lines
    doAssert readFile(dest) == readFile(plain), "the header is not the one with no template"

  block defaultPositionCard:
    let source = inDir / "position-card.sgy"
    writeSmall(source, teAscii, [5.0, 6.0])
    var file = openSeismic(source, keys = true)
    defer: file.close()
    let jobs = initJobs()
    proc checkPositions(name: string; opts: OutputOptions; edits = FileEdits();
        expected = false) =
      let dest = dir / (name & ".sgy")
      let sink = OutputSink()
      let id = jobs.submit(outputSpec(source, dest),
        outputWork(addr file, source, dest, opts, edits, @[source], addr sink[]))
      doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.state(id) == jsDone, jobs.info(id).get.error & sink.result.reason
      let cards = cardsOf(dest)
      doAssert cards.anyIt("POSITIONS: from the project's survey" in it) == expected,
        name & ": wrong survey positions card"
      if expected:
        for i, card in cards:
          if "POSITIONS:" in card:
            doAssert card == padded(cardPrefix(i + 1) & "POSITIONS: from the project's survey"),
              card
            # A provenance card: the source's carried card follows it, not the other way.
            doAssert cards[0 ..< i].anyIt("WRITTEN BY" in it),
              name & ": not after the provenance cards"
            doAssert "SMALL SOURCE" in cards[i + 1], name & ": the carried card did not follow"

    let plain = OutputOptions(format: ofSegy)
    checkPositions("unjoined", plain)
    file.mindex.keys[0].rcvX = 123.0
    file.mindex.keys[0].rcvY = 456.0
    file.mindex.markJoined(0, {jgReceiverXy})
    checkPositions("joined", plain, expected = true)
    let rewritten = base / "rewritten.sgy"
    doAssert runOne(dir / "joined.sgy", rewritten, plain).ok
    doAssert cardsOf(rewritten).allIt("POSITIONS:" notin it),
      "a copied source card claimed positions for a new write"
    var correlated = plain
    correlated.correlation = some(OutputCorrelation(reference: @[1.0'f32, 2.0'f32],
      referenceDtMs: 2.0))
    checkPositions("joined-correlated", correlated, expected = true)
    var own = plain
    own.writeSessionPositions = false
    checkPositions("keep-own", own)
    var templated = plain
    templated.headerText = tpl(teAscii, "C 1 CUSTOM HEADER")
    checkPositions("custom", templated)
    templated.headerText = tpl(teAscii, "C 1 {vendor:missing}")
    checkPositions("template-fallback", templated, expected = true)
    var edits: FileEdits
    discard edits.change(teKilled, [0], true)
    var dropped = plain
    dropped.dropKilled = true
    checkPositions("joined-trace-dropped", dropped, edits)
    file.mindex.keys[0].rcvX = 1e16
    checkPositions("joined-position-does-not-fit", plain)

  block ownPositionsKept:
    # A join changed the keys; with the session's positions off the headers
    # keep the file's own, and so does the template.
    let small = inDir / "joined.sgy"
    writeSmall(small, teEbcdic, repeat(5.0, 65), lastPoint = 104.0)
    let dest = dir / "joined-out.sgy"
    var open = openSeismic(small, keys = true)
    for t in 0 ..< open.len: open.mindex.keys[t].srcPoint = 999.0
    open.mindex.joined = true
    when not defined(windows):
      removeFile(small)
    let jobs = initJobs()
    let sink = OutputSink()
    let opts = OutputOptions(format: ofSegy, writeSessionPositions: false,
      headerText: tpl(teEbcdic, "C 1 POINT {srcPoint}"))
    let id = jobs.submit(outputSpec(small, dest),
      outputWork(addr open, small, dest, opts, FileEdits(), @[small], addr sink[]))
    doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}), "no end"
    doAssert jobs.state(id) == jsDone, jobs.info(id).get.error & sink.result.reason
    open.close()
    doAssert cardsOf(dest)[0] == padded("C 1 POINT 103-104"),
      "keep-own template used the wrong range: " & cardsOf(dest)[0]

  when not defined(windows):
    block ownTemplateCutShort:
      let small = inDir / "cut-template.sgy"
      writeSmall(small, teAscii, [5.0, 5.0])
      var file = openSeismic(small, keys = true)
      defer: file.close()
      file.mindex.keys[0].srcPoint = 999.0
      file.mindex.joined = true
      writeFile(small, "")
      doAssert file.cutShort
      let dest = dir / "cut-template.sgy"
      let jobs = initJobs()
      let sink = OutputSink()
      let opts = OutputOptions(format: ofSegy, writeSessionPositions: false,
        headerText: tpl(teAscii, "C 1 POINT {srcPoint}"))
      let id = jobs.submit(outputSpec(small, dest),
        outputWork(addr file, small, dest, opts, FileEdits(), @[small], addr sink[]))
      doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}), "no end"
      doAssert jobs.state(id) == jsFailed, "a cut file supplied template values"
      doAssert sink.result.reason.startsWith(cutWords(false) & "."), sink.result.reason
      doAssert not fileExists(dest)

  block charsetWords:
    let small = inDir / "ascii-words.sgy"
    writeSmall(small, teAscii, [5.0])
    let dest = dir / "ascii-words-out.sgy"
    let plain = dir / "ascii-words-plain.sgy"
    doAssert runOne(small, plain, OutputOptions(format: ofSegy)).ok
    let r = runOne(small, dest, OutputOptions(format: ofSegy,
      headerText: tpl(teEbcdic, "C 1 \xc3\xa9t\xc3\xa9")))
    doAssert r.ok, r.reason
    doAssert "Text header: template 'Survey' was not used for this file: this file keeps " &
      "its own character set (ASCII), and line 1 column 5 holds a character ASCII cannot " &
      "hold. The viewSEG default text header was written." in r.lines, $r.lines
    for l in r.lines: doAssert "own character set (ASCII)." notin l, l
    doAssert readFile(dest) == readFile(plain)

  removeDir(base)
  echo "toutputtextwrite: ok"

when isMainModule:
  main()
