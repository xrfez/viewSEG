## The O file made from the imported survey's X records (`core/ofile`,
## `autoOWork`): the O records equal parseSEG's `receiverRelations`,
## written in the X file's revision with its H records, and read back they
## give the pairs of source and receiver stations the X records gave, none
## lost and none made up (samples/land, samples/obn, samples/vibroseis, with
## and without several channels per station). The job: a cancel leaves no
## file, a folder that cannot be made fails with the reason, an existing file
## is replaced whole. A receiver
## gather is checked by Missing traces the same against the O file as
## against the X records it was made from, and the O file loaded with its X
## file gives every receiver the X records' sources. Several X files give what
## one file of their records gives (a shot point shot again in the second is
## one more trace, and a source point listed with two spreads keeps the
## receivers of both), the components of every file are counted, a receiver with
## more traces than SPS 2.1 numbers is an error that names it (nothing is
## written), and the peak memory of two files is about one file's.
##
## Seen to fail: with the last O record left out of the file, "not the library's"
## (land, by the record count); with the H records left out, "H records differ"; with a cancel not
## checked before the write, "a cancelled job wrote the file". With the pairs of an earlier file left out of a later
## one, "a pair two files give is not two traces: 9" and "the reshoot on day 2 is lost: 9
## pairs"; with the components counted by the first file's setting, "components: 0 with the
## one-component file first"; with a receiver's traces cut into further gathers, "a
## receiver's traces were cut into gathers"; with a set of every pair kept for that, "two
## files take 43376 KiB at their peak, one 3016 KiB". With only the spread of a source's
## lowest record number written, "deriveOFile lost a listed spread of source 11:
## @[(101.0, 11.0), (102.0, 11.0)]". With the later source's runs of a shared channel
## left out of sourceGeometry, "two sources on channels 1-3 wrote 3 pairs, not 6".
## With the left-out sentence put back in autoOSentences, the sentences contained
## "left out". With a shared X number's channels collapsed
## before the split by source, "two files drop a source of a shared X number:
## @[(101.0, 11.0), (102.0, 11.0), (301.0, 33.0), (302.0, 33.0)] against
## @[(101.0, 11.0), (102.0, 11.0), (201.0, 22.0), (202.0, 22.0), (301.0, 33.0),
## (302.0, 33.0)]".

import std/[algorithm, os, osproc, sequtils, sets, strutils, tables]
when defined(linux):
  import std/posix
  const RlimitFsize = 1.cint # RLIMIT_FSIZE on Linux
import parseSEG
import viewSEG/core/[jobs, missingjobs, missingreport, ofile, shotlogsps, state]
from viewSEG/core/surveyjobs import derivedReceiverRecords
from viewSEG/core/app/surveyrequest import initSurveyFileSpec
import utils/waiting

const
  root = currentSourcePath().parentDir.parentDir
  Surveys = [
    root / "samples" / "land" / "land.x",
    root / "samples" / "obn" / "obn.x",
    root / "samples" / "vibroseis" / "survey" / "vibroseis.x"]

proc key(s: StationKey): string =
  $s.line & ":" & $s.point & ":" & $s.index

proc xPairs(g: SurveyGeometry): HashSet[string] =
  for rec in g.records(rdSource):
    for (_, rel) in g.relations(rec, rdSource):
      if rel.component <= 1: result.incl key(rel.source) & ">" & key(rel.receiver)

proc oPairs(g: SurveyGeometry): HashSet[string] =
  for rec in g.records(rdReceiver):
    for (_, rel) in g.relations(rec, rdReceiver):
      if rel.component <= 1: result.incl key(rel.source) & ">" & key(rel.receiver)

proc geometryOf(path: string; multi: bool): SurveyGeometry =
  result = initSurveyGeometry()
  result.multiComponent = multi
  result.addSps(path)

proc headLines(text: string): seq[string] =
  for l in text.splitLines:
    if l.startsWith("H"): result.add l.strip(leading = false)

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

var lane: Jobs

proc cancelAtWrite(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if not back and phase == "Writing": discard lane.cancel(id)

proc runOFile(g: ref SurveyGeometry; source, dest: string):
    tuple[st: JobState; sink: AutoOSink] =
  ## The job that makes the O file of `g` and writes it to `dest`; a reason the file was not
  ## made or written is `sink.summary.error`.
  lane = initJobs()
  let sink = AutoOSink(sources: @[source], targets: @[dest])
  let id = lane.submit(autoOSpec(dest.extractFilename, @[dest]), autoOWork(@[addr g[]],
    initSurveyFileSpec(source), addr sink[]))
  doAssert waitUntil(lane.state(id) in {jsDone, jsFailed, jsCancelled}),
    "the job did not finish: " & $lane.state(id)
  if sink.kind in {aoMemory, aoFailed} and sink.summary.error.len == 0:
    sink.summary.error = sink.why
  (lane.state(id), sink)

proc oFileSentences(s: OFileSummary; name: string; sources: openArray[string]): string =
  autoOSentences(AutoOSink(kind: aoMade, path: "/project/" & name, summary: s), sources)

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true
  false

proc put(line: var string; at: int; text: string) =
  for j, c in text: line[at - 1 + j] = c

proc xRec(record: int; srcPoint: int; fromCh, toCh, fromR, toR: int): string =
  result = "X" & repeat(' ', 79)
  result.put(2, "T1")
  result.put(8, align($record, 8))
  result.put(16, "11")
  result.put(18, align("1.00", 10))
  result.put(28, align($srcPoint & ".00", 10))
  result.put(38, "1")
  result.put(39, align($fromCh, 5))
  result.put(44, align($toCh, 5))
  result.put(49, "1")
  result.put(50, align("10.00", 10))
  result.put(60, align($fromR & ".00", 10))
  result.put(70, align($toR & ".00", 10))
  result.put(80, "1")

proc receiverFile(path: string; record: int; receiver: float64; sources: openArray[float64]) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0, receiverGather: true))
  let samples = @[0'f32]
  for i, src in sources:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(i + 1)
    k.srcLine = 1
    k.srcPoint = src
    k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = receiver
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    w.writeTrace(k, samples)
  doAssert w.close().len == 0, "receiver file was not written: " & path

proc relation(rec: int; srcPoint: float64; fromCh, toCh: int; rcvLine, fromR, toR: float64):
    SpsRelation =
  result = initSpsRelation()
  result.fieldRecord = rec
  (result.srcLine, result.srcPoint) = (1.0, srcPoint)
  (result.fromChannel, result.toChannel) = (int64(fromCh), int64(toCh))
  (result.rcvLine, result.fromReceiver, result.toReceiver) = (rcvLine, fromR, toR)

proc pairCounts(g: SurveyGeometry; domain: RelationDomain): CountTable[string] =
  ## Every source and receiver pair of `domain`'s relations, as often as they give it.
  for rec in g.records(domain):
    for (_, rel) in g.relations(rec, domain):
      if rel.component <= 1: result.inc key(rel.source) & ">" & key(rel.receiver)

proc geometryOf(rels: seq[SpsRelation]; multi: bool): ref SurveyGeometry =
  result = new SurveyGeometry
  result[] = initSurveyGeometry()
  result[].multiComponent = multi
  result[].addSps(SpsFile(relations: rels), rdSource)

proc sameRecords(a, b: seq[SpsRelation]): bool =
  ## Whether two lists of O records are the same, record for record.
  result = a.len == b.len
  for i in 0 ..< min(a.len, b.len):
    let (x, y) = (a[i], b[i])
    if x.fieldRecord != y.fieldRecord or x.srcLine != y.srcLine or x.srcPoint != y.srcPoint or
        x.srcIndex != y.srcIndex or x.fromChannel != y.fromChannel or
        x.toChannel != y.toChannel or x.rcvLine != y.rcvLine or
        x.fromReceiver != y.fromReceiver or x.toReceiver != y.toReceiver or
        x.rcvIndex != y.rcvIndex:
      return false

const PeakVar = "VIEWSEG_OFILE_PEAK" ## set in the run of this test that measures memory

proc peakSurvey(stations: int; files: int): seq[ref SurveyGeometry] =
  ## 40 shots on source line 1, each recorded by 50 receiver lines of `stations` stations
  ## (one X record per line), in `files` files of as many shots each.
  let shots = 40 div files
  for f in 0 ..< files:
    var rels: seq[SpsRelation]
    for r in 1 .. shots:
      for l in 1 .. 50:
        rels.add relation(r, float64(f * shots + r), (l - 1) * stations + 1, l * stations,
          float64(100 + l), 1, float64(stations))
    result.add geometryOf(rels, false)

proc measurePeak(spec: string) =
  ## The memory the O records of a `peakSurvey` take at their peak, said on stdout.
  let parts = spec.split(':')
  let gs = peakSurvey(parseInt(parts[1]), parseInt(parts[0]))
  # Nim's heap counters do not exist under -d:useMalloc (`nim asan`): no peak said there
  when not defined(useMalloc):
    let before = getMaxMem()
  var made = deriveOFile(gs, SpsFile())
  let text = renderOFile(made.file, made.summary)
  doAssert text.len > 0 and made.summary.pairs == 40 * 50 * parseInt(parts[1]), $made.summary
  when not defined(useMalloc):
    echo "peak ", getMaxMem() - before

proc peakOf(files, stations: int): int =
  putEnv(PeakVar, $files & ":" & $stations)
  defer: delEnv(PeakVar)
  var cmd = quoteShell(getAppFilename())
  for p in commandLineParams(): cmd.add " " & quoteShell(p)
  let (output, code) = execCmdEx(cmd)
  doAssert code == 0, output
  for l in output.splitLines:
    if l.startsWith("peak "): return parseInt(l[5 .. ^1])
  doAssert false, "no peak said: " & output

proc main*() =
  if existsEnv(PeakVar):
    measurePeak(getEnv(PeakVar))
    return
  let dir = getTempDir() / ("viewseg-ofile-" & $getCurrentProcessId())
  removeDir(dir)
  createDir(dir)
  defer: removeDir(dir)

  block derived_equals_the_library_and_loses_nothing:
    for path in Surveys:
      doAssert fileExists(path), "missing " & path
      let head = readFile(path)
      for multi in [false, true]:
        let g = geometryOf(path, multi)
        let made = deriveOFile(g, parseSps(head, path))
        let expected = g.receiverRelations(1, 'O')
        doAssert made.file.relations.len == expected.len and expected.len > 0, path
        for i, r in made.file.relations:
          doAssert r.recordType == 'O' and r.fieldRecord == expected[i].fieldRecord and
            r.fromChannel == expected[i].fromChannel and r.toChannel == expected[i].toChannel and
            r.fromReceiver == expected[i].fromReceiver and r.toReceiver == expected[i].toReceiver,
            "record " & $i & " of " & path & " is not the library's"
        let t = spsText(made.file)
        doAssert not t.log.hasErrors, path
        # Read back with the library, as the import would.
        var back = initSurveyGeometry()
        back.multiComponent = multi
        back.addSps(parseSps(t.text, "x.ops"))
        doAssert back.relationCount(rdReceiver) == expected.len, path
        doAssert back.relationCount(rdSource) == 0
        let was = g.xPairs
        let now = back.oPairs
        doAssert was.len > 0 and was == now, "pairs differ in " & path & ": " & $was.len &
          " against " & $now.len
        doAssert made.summary.pairs >= was.len, $made.summary
        doAssert made.summary.records == expected.len
        doAssert made.summary.receivers == int(expected[^1].fieldRecord)
        # The layout: the X file's H records, then 80-column O records.
        doAssert headLines(t.text) == headLines(head), "H records differ in " & path
        for l in t.text.splitLines:
          if l.len > 0 and l[0] != 'H':
            doAssert l[0] == 'O' and l.len == 80, "not an O record of 80 columns: " & l

  block shared_channels_each_source_keeps_its_receivers:
    # Two different sources share record 7 and channels 1-3. Each keeps its own
    # receivers: 6 pairs, and the sentences do not say any station was left out.
    # Seen to fail: with the later source's runs left out of sourceGeometry,
    # "two sources on channels 1-3 wrote 3 pairs, not 6". With the left-out
    # sentence put back in autoOSentences, the sentences contained "left out".
    var g = initSurveyGeometry()
    g.addSps(parseSps("H00 SPS format version number   SPS 2.1;\n" &
      xRec(7, 11, 1, 3, 1, 3) & "\n" & xRec(7, 22, 1, 3, 4, 6)))
    let made = deriveOFile(g, SpsFile())
    doAssert made.summary.pairs == 6, "two sources on channels 1-3 wrote " &
      $made.summary.pairs & " pairs, not 6"
    var heard: seq[(float64, float64)] = @[]
    for r in made.file.relations:
      for p in int(r.fromReceiver) .. int(r.toReceiver):
        heard.add (r.srcPoint, float64(p))
    doAssert heard.sorted == @[(1.0, 11.0), (2.0, 11.0), (3.0, 11.0),
      (4.0, 22.0), (5.0, 22.0), (6.0, 22.0)], $heard
    doAssert "left out" notin oFileSentences(made.summary, "o.ops", ["a.x"])
    let derived = derivedReceiverRecords(g)
    for (rcv, src) in [(1.0, 11.0), (3.0, 11.0), (4.0, 22.0), (6.0, 22.0)]:
      var sources: seq[float64] = @[]
      for rec in derived.recordsAt(stationKey(10, rcv, 0), rdReceiver):
        for run in derived.relationRuns(rec, rdReceiver):
          for i in 0 ..< run.stations: sources.add run.station(i).point
      doAssert sources == @[src], $rcv & ": " & $sources

  block shared_x_number_keeps_every_source:
    # Seen to fail: both O derivations gave X7's channels 1-2 to source 11 alone,
    # so receivers 201-202 (source 22's) had no O record (D446).
    var g = initSurveyGeometry()
    let second = xRec(7, 22, 1, 2, 201, 202)
    g.addSps(parseSps("H00 SPS format version number   SPS 2.1;\n" & xRec(7, 11, 1, 2, 101,
      102) & "\n" & second))
    let made = deriveOFile(g, SpsFile())
    var heard: seq[(float64, float64)] = @[]
    for r in made.file.relations:
      for p in int(r.fromReceiver) .. int(r.toReceiver):
        heard.add (r.srcPoint, float64(p))
    doAssert heard.sorted == @[(101.0, 11.0), (102.0, 11.0), (201.0, 22.0), (202.0, 22.0)],
      $heard
    let derived = derivedReceiverRecords(g)
    for (rcv, src) in [(201.0, 22.0), (101.0, 11.0)]:
      var sources: seq[float64] = @[]
      for rec in derived.recordsAt(stationKey(10, rcv, 0), rdReceiver):
        for run in derived.relationRuns(rec, rdReceiver):
          for i in 0 ..< run.stations: sources.add run.station(i).point
      doAssert sources == @[src], $rcv & ": " & $sources

  block every_listed_spread:
    # Source 11 record 1 calls 101-102, record 2 calls 201-202. With no shot to compare,
    # the O records hold every receiver listed for the source.
    var g = initSurveyGeometry()
    g.addSps(parseSps("H00 SPS format version number   SPS 2.1;\n" &
      xRec(1, 11, 1, 2, 101, 102) & "\n" & xRec(2, 11, 1, 2, 201, 202)))
    let made = deriveOFile(g, SpsFile())
    var heard: seq[(float64, float64)] = @[] # an O record's receiver, and a source it lists
    for r in made.file.relations:
      for p in int(r.fromReceiver) .. int(r.toReceiver): heard.add (r.srcPoint, float64(p))
    doAssert heard.sorted == @[(101.0, 11.0), (102.0, 11.0), (201.0, 11.0), (202.0, 11.0)],
      "deriveOFile lost a listed spread of source 11: " & $heard
    doAssert made.summary.pairs == 4, $made.summary
    let derived = derivedReceiverRecords(g)
    for rcv in [101.0, 102.0, 201.0, 202.0]:
      var sources: seq[float64] = @[]
      for rec in derived.recordsAt(stationKey(10, rcv, 0), rdReceiver):
        for run in derived.relationRuns(rec, rdReceiver):
          for i in 0 ..< run.stations: sources.add run.station(i).point
      doAssert sources == @[11.0], "the derived O records of receiver " & $rcv & ": " & $sources

  block several_channels_per_station:
    let g = geometryOf(root / "samples" / "obn" / "obn.x", true)
    let made = deriveOFile(g, SpsFile())
    var channels, stations = 0
    for rec in g.records(rdSource):
      for run in g.relationRuns(rec, rdSource):
        channels += run.stations * run.components
        stations += run.stations
    doAssert channels > stations, "obn.x has no component runs here"
    doAssert made.summary.components == channels - stations, $made.summary
    doAssert made.summary.pairs == stations, $made.summary
    let said = oFileSentences(made.summary, "obn.ops", ["obn.x"])
    doAssert "have no component" in said or "no component" in said, said

  block file_written_beside_and_atomically:
    let source = dir / "land.x"
    copyFile(Surveys[0], source)
    let before = readFile(source)
    let g = new SurveyGeometry
    g[] = geometryOf(source, false)
    let dest = dir / "out" / "land.ops"
    let got = runOFile(g, source, dest)
    doAssert got.st == jsDone and got.sink.summary.error.len == 0, got.sink.summary.error
    doAssert got.sink.summary.file == dest and fileExists(dest)
    doAssert readFile(source) == before, "the X file was opened for writing"
    doAssert toSeq(walkFiles(dir / "out" / "*")) == @[dest], "a temporary file was left"
    var back = initSurveyGeometry()
    back.addSps(dest)
    doAssert back.oPairs == g[].xPairs
    # An existing file is replaced whole.
    writeFile(dest, "old\n")
    let again = runOFile(g, source, dest)
    doAssert again.sink.summary.error.len == 0 and readFile(dest).startsWith("H00")

  block cancel_leaves_no_file:
    let source = dir / "land.x"
    let g = new SurveyGeometry
    g[] = geometryOf(source, false)
    let dest = dir / "cancelled.ops"
    setJobHook(cancelAtWrite)
    defer: setJobHook(nil)
    let got = runOFile(g, source, dest)
    doAssert got.st == jsCancelled, $got.st
    doAssert not fileExists(dest), "a cancelled job wrote the file"
    doAssert toSeq(walkFiles(dir / "cancelled*")).len == 0, "a temporary file was left"

  block unwritable_folder_fails_with_the_reason:
    let source = dir / "land.x"
    let g = new SurveyGeometry
    g[] = geometryOf(source, false)
    let dest = source / "inside.ops" # a file where the folder should be
    let got = runOFile(g, source, dest)
    doAssert got.sink.summary.error.len > 0, "no failure for a folder that cannot be made"
    doAssert got.sink.summary.file.len == 0
    doAssert fileExists(source) and not dirExists(source)
    let missing = runOFile(g, dir / "gone.x", dir / "gone.ops")
    doAssert "cannot read" in missing.sink.summary.error and not fileExists(dir / "gone.ops"),
      missing.sink.summary.error

  block o_file_loaded_with_its_x_file:
    # The written O file and its X file in one geometry, both domains: every receiver
    # station's sources are the X records' for it, as often.
    for path in Surveys:
      let g = new SurveyGeometry
      g[] = geometryOf(path, false)
      let dest = dir / path.extractFilename.changeFileExt(".ops")
      let got = runOFile(g, path, dest)
      doAssert got.sink.summary.error.len == 0, got.sink.summary.error
      var both = initSurveyGeometry()
      both.addSps(path)
      both.addSps(dest)
      doAssert both.relationCount(rdReceiver) == got.sink.summary.records
      let x = both.pairCounts(rdSource)
      doAssert x.len > 0 and x == both.pairCounts(rdReceiver), "the O file's pairs are not " &
        "the X records' in " & path

  block full_disk_is_an_error:
    when defined(linux):
      # A file size limit stands for a full disk: the write comes up short.
      let dest = dir / "full.ops"
      writeFile(dest, "OLD")
      var old: RLimit
      doAssert getrlimit(RlimitFsize, old) == 0
      var small = old
      small.rlim_cur = 1000
      let was = signal(SIGXFSZ, SIG_IGN)
      doAssert setrlimit(RlimitFsize, small) == 0
      let err = writeBeside(dest, repeat('O', 3000), replace = true)
      doAssert setrlimit(RlimitFsize, old) == 0
      discard signal(SIGXFSZ, was)
      doAssert err.len > 0, "a truncated file was reported as written: '" & err & "'"
      doAssert readFile(dest) == "OLD", "the target was touched"
      doAssert toSeq(walkFiles(dir / "full.ops*")) == @[dest], "a temporary file was left"

  block every_x_file_is_used:
    # Two files give receivers 1 to 3 the sources (1, 2) and (2, 3): source 2 is in both.
    const H00 = "H00 SPS format version number   SPS 2.1;"
    let one = dir / "one.x"
    let two = dir / "two.x"
    writeFile(one, [H00, xRec(1, 1, 1, 3, 1, 3), xRec(2, 2, 1, 3, 1, 3)].join("\n") & "\n")
    writeFile(two, [H00, xRec(1, 2, 1, 3, 1, 3), xRec(2, 3, 1, 3, 1, 3)].join("\n") & "\n")
    var union = initHashSet[string]()
    var each: seq[ref SurveyGeometry]
    for p in [one, two]:
      let g = new SurveyGeometry
      g[] = geometryOf(p, false)
      each.add g
      union.incl g[].xPairs
    doAssert union.len == 9
    let made = deriveOFile(each, parseSps(readFile(one), one))
    doAssert made.summary.sources == 3 and made.summary.receivers == 3, $made.summary
    var back = initSurveyGeometry()
    back.addSps(parseSps(spsText(made.file).text, "both.ops"))
    doAssert back.oPairs == union, "pairs differ: " & $back.oPairs.len & " against " & $union.len
    doAssert made.summary.pairs == 12, "a pair two files give is not two traces: " &
      $made.summary.pairs

  block several_x_files_are_one_file:
    # Shot point 5 is shot on day 1 and again on day 2, each day's records numbered from 1:
    # the two files give what one file of the four shots gives, record for record.
    const H00 = "H00 SPS format version number   SPS 2.1;"
    let day1 = dir / "day1.x"
    let day2 = dir / "day2.x"
    let both = dir / "days.x"
    writeFile(day1, [H00, xRec(1, 5, 1, 3, 1, 3), xRec(2, 6, 1, 3, 1, 3)].join("\n") & "\n")
    writeFile(day2, [H00, xRec(1, 5, 1, 3, 1, 3), xRec(2, 7, 1, 3, 1, 3)].join("\n") & "\n")
    writeFile(both, [H00, xRec(1, 5, 1, 3, 1, 3), xRec(2, 6, 1, 3, 1, 3),
      xRec(3, 5, 1, 3, 1, 3), xRec(4, 7, 1, 3, 1, 3)].join("\n") & "\n")
    var days: seq[ref SurveyGeometry]
    for p in [day1, day2]:
      let g = new SurveyGeometry
      g[] = geometryOf(p, false)
      days.add g
    let whole = new SurveyGeometry
    whole[] = geometryOf(both, false)
    let head = readHead(initSurveyFileSpec(day1))
    let two = deriveOFile(days, head)
    let one = deriveOFile([whole], head)
    doAssert two.summary.pairs == 12 and one.summary.pairs == 12,
      "the reshoot on day 2 is lost: " & $two.summary.pairs & " pairs"
    doAssert sameRecords(two.file.relations, one.file.relations),
      "two files give other O records than one: " & $two.file.relations.len & " against " &
      $one.file.relations.len
    doAssert two.summary == one.summary, $two.summary & " / " & $one.summary
    # One source listed twice under one field record, on channels 1-3 and 3-5 (parseSEG
    # D57): both spreads are kept, so all 12 pairs are written.
    let overlap = geometryOf(@[relation(1, 1, 1, 3, 10, 1, 3), relation(1, 1, 3, 5, 10, 3, 5)],
      false)
    let o = deriveOFile([overlap, overlap], SpsFile())
    doAssert o.summary.pairs == 12, $o.summary
    doAssert "left out" notin oFileSentences(o.summary, "o.ops", ["a.x", "b.x"])

  block shared_channels_of_two_files:
    # Record 7 lists source 11 channels 1-2 receivers 101-102 and source 22
    # channels 1-2 receivers 201-202, in one of two X files; the other lists
    # source 33 channels 1-2 receivers 301-302. Seen to fail: the two files
    # wrote 4 pairs and dropped source 22; the same records in one file wrote 6.
    const H00 = "H00 SPS format version number   SPS 2.1;"
    let shared = dir / "shared7.x"
    let other = dir / "other33.x"
    let both = dir / "shared-both.x"
    writeFile(shared, [H00, xRec(7, 11, 1, 2, 101, 102),
      xRec(7, 22, 1, 2, 201, 202)].join("\n") & "\n")
    writeFile(other, [H00, xRec(1, 33, 1, 2, 301, 302)].join("\n") & "\n")
    writeFile(both, [H00, xRec(7, 11, 1, 2, 101, 102), xRec(7, 22, 1, 2, 201, 202),
      xRec(1, 33, 1, 2, 301, 302)].join("\n") & "\n")
    var files: seq[ref SurveyGeometry]
    for p in [shared, other]:
      let g = new SurveyGeometry
      g[] = geometryOf(p, false)
      files.add g
    let whole = new SurveyGeometry
    whole[] = geometryOf(both, false)
    let two = deriveOFile(files, SpsFile())
    let one = deriveOFile([whole], SpsFile())
    proc heard(rels: seq[SpsRelation]): seq[(float64, float64)] =
      for r in rels:
        for p in int(r.fromReceiver) .. int(r.toReceiver):
          result.add (r.srcPoint, float64(p))
      result.sort()
    let got = heard(two.file.relations)
    let want = heard(one.file.relations)
    doAssert got == want, "two files drop a source of a shared X number: " & $got &
      " against " & $want
    doAssert two.summary.pairs == 6 and one.summary.pairs == 6, $two.summary

  block components_are_counted_in_every_file:
    # One file of one component, one of three per station: the further components of the
    # second are counted whichever file comes first.
    let single = geometryOf(@[relation(1, 5, 1, 3, 10, 1, 3)], false)
    var r = relation(1, 9, 1, 6, 10, 1, 2)
    r.channelIncrement = 3
    let three = geometryOf(@[r], true)
    var want = single[].pairCounts(rdSource)
    for k, n in three[].pairCounts(rdSource): want.inc(k, n)
    for order in [@[single, three], @[three, single]]:
      var made = deriveOFile(order, SpsFile())
      doAssert made.summary.components == 4, "components: " & $made.summary.components &
        " with the " & (if order[0][].multiComponent: "three" else: "one") &
        "-component file first"
      doAssert made.summary.pairs == 5, $made.summary
      var back = initSurveyGeometry()
      back.addSps(parseSps(renderOFile(made.file, made.summary), "c.ops"))
      doAssert back.pairCounts(rdReceiver) == want, "pairs differ"

  block revision_1_0_that_does_not_fit_is_written_as_2_1:
    # 10 005 receivers on one line: more gathers than SPS 1.0's four digits number.
    var g = initSurveyGeometry()
    g.addSps(SpsFile(relations: @[relation(1, 1, 1, 10_005, 10, 1, 10_005)]), rdSource)
    var head = SpsFile(revision: sps10, revisionDeclared: true)
    head.headers = @[SpsHeader(code: "00", description: "SPS format version num.",
      data: "SPS001;")]
    var made = deriveOFile(g, head)
    doAssert made.summary.revision == sps10
    let text = renderOFile(made.file, made.summary)
    doAssert made.summary.error.len == 0 and made.summary.widened and
      made.summary.revision == sps21, $made.summary
    doAssert "SPS 2.1" in text.splitLines[0], text.splitLines[0]
    var back = initSurveyGeometry()
    back.addSps(parseSps(text, "w.ops"))
    doAssert back.oPairs == g.xPairs and back.oPairs.len == 10_005
    doAssert "written as SPS 2.1" in oFileSentences(made.summary, "w.ops", ["w.x"])
    # One that fits stays SPS 1.0.
    var small = initSurveyGeometry()
    small.addSps(SpsFile(relations: @[relation(1, 1, 1, 5, 10, 1, 5)]), rdSource)
    var m2 = deriveOFile(small, head)
    let t2 = renderOFile(m2.file, m2.summary)
    doAssert not m2.summary.widened and m2.summary.revision == sps10 and
      "SPS001" in t2.splitLines[0], t2.splitLines[0]

  block receiver_with_more_traces_than_the_columns_hold:
    # 100 005 sources recorded by receiver 10 1: SPS 2.1 numbers 99 999 traces. A gather is
    # never cut in two (its traces would be numbered from 1 again, and a trace of it found
    # in two gathers or in none): nothing is written, and the receiver is named.
    var rels: seq[SpsRelation]
    for i in 1 .. 100_005: rels.add relation(i, float64(i), 1, 1, 10, 1, 1)
    rels.add relation(200_000, 1, 1, 1, 10, 2, 2)
    let g = geometryOf(rels, false)
    var made = deriveOFile(g[], SpsFile())
    let text = renderOFile(made.file, made.summary)
    doAssert text.len == 0, "a receiver's traces were cut into gathers"
    let why = made.summary.error
    doAssert "line 10, point 1 " in why and "100005" in why and "99999" in why and
      "SPS 2.1" in why, why
    let source = dir / "many.x"
    writeFile(source, "H00 SPS format version number   SPS 2.1;\n")
    createDir(dir / "many")
    let got = runOFile(g, source, dir / "many" / "many.ops")
    doAssert got.sink.summary.error == why and got.sink.summary.file.len == 0, $got.sink.summary
    doAssert toSeq(walkFiles(dir / "many" / "*")).len == 0, "a file was written"
    # 10 005 traces do not fit SPS 1.0's four digits: written as SPS 2.1, in one gather.
    var fewer: seq[SpsRelation]
    for i in 1 .. 10_005: fewer.add relation(i, float64(i), 1, 1, 10, 1, 1)
    let gf = geometryOf(fewer, false)
    var m = deriveOFile(gf[], SpsFile(revision: sps10, revisionDeclared: true))
    let t = renderOFile(m.file, m.summary)
    doAssert t.len > 0 and m.summary.widened and m.summary.revision == sps21 and
      m.summary.records == 1, $m.summary
    var back = initSurveyGeometry()
    back.addSps(parseSps(t, "f.ops"))
    doAssert back.oPairs == gf[].xPairs and back.expectedChannels(1, rdReceiver) == 10_005

  block peak_memory_follows_the_relations:
    # The O records of 40 shots, in one file or in two: two files take about what one does,
    # at two sizes (four times the pairs), so nothing is held per pair beyond the relations.
    when not defined(useMalloc):
      for stations in [50, 200]:
        let one = peakOf(1, stations)
        let two = peakOf(2, stations)
        doAssert two - one < 2 shl 20 + one div 4, "two files take " & $(two shr 10) &
          " KiB at their peak, one " & $(one shr 10) & " KiB (" & $stations & " stations a line)"

  block what_does_not_fit_names_the_o_record:
    var g = initSurveyGeometry()
    g.addSps(SpsFile(relations: @[relation(1, 1, 1, 1, 12_345_678_901.0, 1, 1)]), rdSource)
    var made = deriveOFile(g, SpsFile())
    let text = renderOFile(made.file, made.summary)
    doAssert text.len == 0 and made.summary.error.len > 0
    doAssert "O record" in made.summary.error and "X." notin made.summary.error,
      made.summary.error

  block head_is_read_to_the_first_record:
    # 4 000 H26 records (over 300 KB), then 60 000 X records (5 MB): all the H
    # records are copied, the X records are not read.
    var text = "H00 SPS format version num.     SPS 2.1;\n"
    for i in 0 ..< 4000: text.add "H26 " & align($i, 70) & "\n"
    let hp = dir / "bighead.x"
    var body = newStringOfCap(17_000_000)
    body.add text
    for i in 1 .. 60_000: body.add xRec(i, i, 1, 3, 1, 3) & "\n"
    writeFile(hp, body)
    let head = readHead(initSurveyFileSpec(hp))
    doAssert head.headers.len == 4001, "H records: " & $head.headers.len
    doAssert head.revision == sps21 and head.relations.len < 20_000,
      "the file was read past its head: " & $head.relations.len
    doAssert headLines(spsText(SpsFile(headers: head.headers)).text).len == 4001
    var asked = ""
    try:
      discard readHead(initSurveyFileSpec(hp), limit = 100_000)
    except IOError as e:
      asked = e.msg
    doAssert "bighead.x" in asked and "run past" in asked, asked
    let through = new SurveyGeometry
    through[] = geometryOf(hp, false)
    let made = runOFile(through, hp, dir / "bighead.ops")
    doAssert made.sink.summary.error.len == 0 and made.sink.summary.headers == 4001,
      $made.sink.summary
    # A file of records only has no head, and a short one with no end of line is read.
    writeFile(dir / "nohead.x", xRec(1, 1, 1, 3, 1, 3))
    doAssert readHead(initSurveyFileSpec(dir / "nohead.x")).headers.len == 0
    doAssert readHead(initSurveyFileSpec(dir / "nohead.x")).relations.len == 1

  block missing_traces_the_same_from_x_and_from_o:
    # Three shots recorded by three receivers on line 10.
    var lines = @["H00 SPS format version number   SPS 2.1;",
      xRec(1, 1, 1, 3, 1, 3), xRec(2, 2, 1, 3, 1, 3),
      xRec(3, 3, 1, 3, 1, 3)]
    let xs = parseSps(lines.join("\n"), "m.x")
    var gx = initSurveyGeometry()
    gx.addSps(xs)
    let made = deriveOFile(gx, xs)
    var go = initSurveyGeometry()
    go.addSps(parseSps(spsText(made.file).text, "m.ops"))
    doAssert go.relationCount(rdSource) == 0 and go.relationCount(rdReceiver) == 3
    let folder = dir / "gathers"
    createDir(folder)
    # Receiver 2's gather has sources 1 and 3: source 2 is missing from it.
    let file = folder / "node2.sgd"
    receiverFile(file, 9, 2.0, [1.0, 3.0])
    var gxo = gx
    gxo.addSps(parseSps(spsText(made.file).text, "m.ops"))
    var totals: seq[string]
    for rels in [gx, go, gxo]:
      let relations = new SurveyGeometry
      relations[] = rels
      let jobs = initJobs()
      let sink = MissingSink()
      let id = jobs.submit(missingSpec(folder, @[file]),
        scanMissing(folder, @[file], addr relations[], addr sink[], ""))
      doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}),
        "the scan did not finish"
      doAssert jobs.state(id) == jsDone, jobs.info(id).get.error
      doAssert sink.result.ok, sink.result.reason
      let t = sink.result.receiver.stats
      doAssert t.inTemplate == 3 and t.found == 2 and t.missing == 1, $t
      totals.add [t.files, t.records, t.inTemplate, t.found, t.missing, t.expectedInRecords,
        t.presentInRecords, t.missingInRecords].join(",") & $sink.result.unmatched
    doAssert totals[0] == totals[1] and totals[0] == totals[2],
      "Missing traces differs: " & totals.join(" / ")

when isMainModule:
  main()
