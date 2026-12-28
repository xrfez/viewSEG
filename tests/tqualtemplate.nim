## The Trace quality report judges and counts only the traces the record's template lists
## (a shot's X record, a receiver gather's O records) when a relation file is loaded and the
## noise setting `templateOnly` is on, and says how many traces it left out. The file tab
## (one file), the folder tab (any number of threads) and the CSV give the same figures. With
## `templateOnly` off, or no relation file, every trace is judged as before.
##
## Fixtures: a shot of 8 receiver stations whose X record lists the first 5 (station 5 is
## clipped; 6 is dead in its header, 7 and 8 are clipped), and a receiver recording 5 sources
## whose O record lists the first 3 (source 3 is clipped, 4 is dead, 5 clipped).
##
## A record whose headers name no source station takes it from the survey on the map, joined
## in memory as the recorded fold joins it. A record whose template is still not known is
## measured whole and counted by why, in the totals, the words and the CSV. Given X records
## and no O records, the job derives the receivers' O records from the X records itself.
##
## The job reads the relation records by address: the app keeps them for it until its work is
## back (`holdGeometry`), so the state letting go of its own `ref` meanwhile changes nothing.
##
## Seen to fail: with the leaving out switched off in the scan (`measure` never asking
## `leftOutOfTemplate`), `a_shot_s_unlisted_*` saw 8 traces where 5 were expected. With the
## `holdGeometry` call left out of `the_relations_are_held_*`, the records were freed under the
## job and another geometry took their place: it left out 0 traces where 3 were expected. The
## call is `holdGeometry`, which `core/state` passes on from the flows. With
## the join left out of `qualityItem`, `a_record_whose_headers_name_no_source_*` measured 8
## traces where 5 were expected; with `measuredWhole` never called, it counted no record whole.
## With the answer named by the relation records' addresses and Only inside the template alone
## (as the window named it), `an_answer_is_named_by_*` saw no change for another exclusion edge.
## With `absorb` keeping only the last file's count of the traces left out (or of the records
## measured whole), `a_folder_of_six_*` saw 3 where 18 were expected (1 where 6 were).
## With no O records derived in the job, `a_receiver_gather_with_only_x_records_*` measured the
## five records whole. With the traces at no station not left out of a known template (as a
## trace whose headers name no station is never outside it), `a_known_template_leaves_out_*`
## measured 8 traces where 5 were expected and counted none at no station; with `absorb` not
## summing them, the folder counted 3 where 18 were expected. With the sink and the note
## captured by the works as `ref`s (as before), `the_work_holds_no_ref_*` saw them shared; with
## `holdRef` left out, the state did not hold them for the job. With the survey joined made
## in each scan and the O records derived at the start of every scan given X records only (as
## before), `the_survey_joined_is_made_once_*` counted 3 joins where 1 was expected and 1
## derivation for shot gathers; with `qualityJoin` making a new one for each call,
## `the_app_makes_what_a_scan_joins_once_*` saw it made again for the same survey; with it
## never let go of, it was kept after the survey went. With each record of a receiver gather
## counted whole (as before), `a_record_whose_template_is_not_known_*` counted 5 where 1
## receiver gather was expected; with `absorb` summing the gathers of every file, 3 where 2.
## With the reason worded as before ("with no source station"), the words did not say what
## would place the source.
## Under the rule of parseSEG 0.22.2 (a source listed twice under one record keeps both
## spreads), keeping only the first-listed run of a source (the rule before it) gave the
## winning-calls block 5 traces where 6 are expected, and the both-spreads block 6 where 8 are
## expected. The record noise mask using that rule counted traces 7 and 8 outside where none
## are expected.
## With the killed traces not taken from the ones not judged, or with the outside, no-station
## or not-judged reason left out of the note, `the_noisy_note_of_random_files_*` found numbers
## that do not add up to the traces written.

import std/[atomics, math, options, os, random, sequtils, strutils, tables]
import parseSEG
from processSEG/qc/record import tmAuto, tmChannel, tmStation
import viewSEG/core/[breakmodel, edits, filejobs, filesystem, firstbreaks, foldjobs, inbox, jobs,
  state, noisearea, qualityjobs, qualityreport, recordqc, recordingkind, reportside, session, survey]
import viewSEG/view/qualitywords
import utils/[fixtures, qualityfolders, waiting]

const H00 = "H00 SPS format version number   SPS 2.1;"

proc put(line: var string; at: int; text: string) =
  let i = at - 1
  for j, c in text:
    if i + j < line.len: line[i + j] = c

proc xRec(record: int; srcLine, srcPoint: string; fromCh, toCh, rcvLine, fromR,
    toR: int): string =
  result = repeat(' ', 80)
  result[0] = 'X'
  put(result, 2, "T1")
  put(result, 8, align($record, 8))
  put(result, 16, "11")
  put(result, 18, align(srcLine, 10))
  put(result, 28, align(srcPoint, 10))
  put(result, 38, "1")
  put(result, 39, align($fromCh, 5))
  put(result, 44, align($toCh, 5))
  put(result, 49, "1")
  put(result, 50, align($rcvLine & ".00", 10))
  put(result, 60, align($fromR & ".00", 10))
  put(result, 70, align($toR & ".00", 10))
  put(result, 80, "1")

proc surveyOf(line: string): ref SurveyGeometry =
  var g = SurveyGeometry()
  g.addSps(parseSps(H00 & "\n" & line))
  result = new SurveyGeometry
  result[] = g

proc quiet(): seq[float32] =
  result = newSeq[float32](40)
  for i in 0 ..< 40: result[i] = float32(sin(float64(i) * 0.7) * (1.0 + float64(i) * 0.013))

proc clipped(): seq[float32] =
  result = quiet()
  for i in 4 .. 6: result[i] = 1000
  for i in 8 .. 10: result[i] = -1000
  for i in 20 .. 22: result[i] = 1000
  for i in 24 .. 26: result[i] = -1000

proc writeFile(path: string; rows: openArray[tuple[rcvLine, rcvPoint, srcLine, srcPoint: float64;
    dead, loud: bool]]; perTrace: bool) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: 1_700_000_000.0))
  for i, r in rows:
    var k = initTraceKeys()
    k.record = float64(if perTrace: i + 1 else: 7)
    k.channel = float64(i + 1)
    k.srcLine = r.srcLine
    k.srcPoint = r.srcPoint
    k.srcIndex = 1
    k.rcvLine = r.rcvLine
    k.rcvPoint = r.rcvPoint
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    k.status = if r.dead: tsDead else: tsLive
    w.writeTrace(k, if r.dead: newSeq[float32](40) elif r.loud: clipped() else: quiet())
  doAssert w.close().len == 0, "file was not written: " & path

proc shotFile(path: string) =
  ## Shot 99 of line 1 at receivers 1 .. 8 of line 10; station 5 clipped, 6 dead, 7 and 8 clipped.
  var rows: seq[tuple[rcvLine, rcvPoint, srcLine, srcPoint: float64; dead, loud: bool]]
  for p in 1 .. 8:
    rows.add (rcvLine: 10.0, rcvPoint: float64(p), srcLine: 1.0, srcPoint: 99.0,
      dead: p == 6, loud: p in {5, 7, 8})
  writeFile(path, rows, false)

proc receiverFile(path: string) =
  ## Receiver 90 of line 20 recording sources 1 .. 5 of line 5; 3 clipped, 4 dead, 5 clipped.
  var rows: seq[tuple[rcvLine, rcvPoint, srcLine, srcPoint: float64; dead, loud: bool]]
  for s in 1 .. 5:
    rows.add (rcvLine: 20.0, rcvPoint: 90.0, srcLine: 5.0, srcPoint: float64(s),
      dead: s == 4, loud: s in {3, 5})
  writeFile(path, rows, true)

proc run(work: JobWork; paths: seq[string]; sink: QualitySink; threads = 0) =
  let jobs = initJobs()
  if threads > 0: jobs.setItemThreads(threads)
  let id = jobs.submit(qualitySpec(paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the scan did not finish"
  doAssert sink.result.ok, sink.result.reason

proc shotRows(srcLine, srcPoint: float64; rcv: bool): seq[tuple[rcvLine, rcvPoint, srcLine,
    srcPoint: float64; dead, loud: bool]] =
  ## The shot of `shotFile` (record 7), its source station `srcLine`/`srcPoint` (0, 0: none),
  ## its receivers' stations in the headers only when `rcv`.
  for p in 1 .. 8:
    result.add (rcvLine: (if rcv: 10.0 else: 0.0), rcvPoint: (if rcv: float64(p) else: 0.0),
      srcLine: srcLine, srcPoint: srcPoint, dead: p == 6, loud: p in {5, 7, 8})

proc csvCell(csv, column: string): string =
  ## The cell of `column` in the one line of a totals CSV.
  let lines = csv.splitLines
  let at = lines[0].split(',').find(column)
  doAssert at >= 0, "no column " & column & " in " & lines[0]
  lines[1].split(',')[at]

proc mapSurvey(): array[PointRole, FoldStations] =
  ## The survey files' stations as the map holds them: source 1/99, receivers 10/1 .. 10/8.
  result[prSource] = FoldStations(stations: @[Station(line: 1, point: 99, index: 1)],
    xs: @[500.0], ys: @[0.0])
  for p in 1 .. 8:
    result[prReceiver].stations.add Station(line: 10, point: float64(p), index: 1)
    result[prReceiver].xs.add float64(p) * 25
    result[prReceiver].ys.add 100.0

func addrOf(g: ref SurveyGeometry): ptr SurveyGeometry =
  if g.isNil: nil else: addr g[]

proc scanOne(path: string; kind: RecordingKind; relations, receivers: ref SurveyGeometry;
    templateOnly = true; threads = 0; join = QualityJoin();
    traceMatch = tmAuto): QualityJobResult =
  let sink = QualitySink()
  run(scanQuality(@[path], initTable[string, FileEdits](), addr sink[], "",
    NoiseSettings(templateOnly: templateOnly), forcedKinds([path], kind),
    relations = relations.addrOf, receivers = receivers.addrOf, join = join,
    traceMatch = traceMatch), @[path], sink, threads)
  sink.result

type RandomCounts = object
  ## What `randomGather` wrote, each seismic trace in one class at most: `broken` ones have
  ## no usable samples.
  seismic, outside, noStation, killed, broken: int

proc randomGather(path: string; r: var Rand; side: StationSide; comps, listed: int;
    killed: var FileEdits): RandomCounts =
  ## A shot of source 1/99 (`ssReceivers`) or a gather of receiver 1/99 (`ssSources`): 8 to 30
  ## far ends of line 10, points from 1 on, `comps` traces at each, near ones louder. At random
  ## a trace is auxiliary, dead in its header, all zero, constant or without a finite sample, its
  ## far end is not named, or it is killed (in `killed`). A `listed` over 0 is the last point of
  ## the template, which takes a trace before the kill does.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 200, time: 1_700_000_000.0, receiverGather: side == ssSources))
  var at = 0
  for p in 1 .. r.rand(8 .. 30):
    let named = r.rand(9) > 0
    for c in 0 ..< comps:
      var k = initTraceKeys()
      (k.record, k.channel, k.intervalUs, k.status) = (7.0, float64(at + 1), 2000.0, tsLive)
      (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (1.0, 99.0, 1'i16)
      if named: k.offset = 25.0 * float64(p)
      let (line, point) = if named: (10.0, float64(p)) else: (0.0, 0.0)
      if side == ssReceivers:
        (k.rcvLine, k.rcvPoint) = (line, point)
        (k.srcX, k.srcY) = (1000.0, 1000.0)
        if named: (k.rcvX, k.rcvY) = (1000.0 + k.offset, 1000.0)
      else:
        (k.srcLine, k.srcPoint) = (line, point)
        (k.rcvX, k.rcvY) = (1000.0, 1000.0)
        if named: (k.srcX, k.srcY) = (1000.0 + k.offset, 1000.0)
      # one hydrophone, or the three geophones of an unrotated node
      k.component = uint8(if comps == 1: 1 else: 2 + c)
      k.sensorType = k.component
      var channelType = sctSeismic
      let gain = r.rand(0.5 .. 2.0) * (if p < 4: 20.0 else: 1.0)
      var samples = newSeq[float32](200)
      for x in samples.mitems: x = float32(gain * r.gauss())
      let fault = r.rand(24)
      case fault
      of 0: (k.status, channelType) = (tsAuxiliary, sctTimeBreak)
      of 1: k.status = tsDead
      of 2: samples = newSeq[float32](200)
      of 3: samples = newSeqWith(200, 5'f32)
      of 4: samples = newSeqWith(200, float32(NaN))
      else: discard
      w.writeTrace(k, samples, channelType = channelType)
      let kill = r.rand(9) == 0
      if kill: discard killed.change(teKilled, [at], true)
      inc at
      if fault > 0:
        inc result.seismic
        if listed > 0 and not named: inc result.noStation
        elif listed > 0 and p > listed: inc result.outside
        elif kill: inc result.killed
        elif fault < 5: inc result.broken
  doAssert w.close().len == 0, "file was not written: " & path

proc noteCounts(note: string): CountTable[string] =
  ## The numbers of a noisy note by the words after them: "of" the total, "tested", "left out"
  ## (their sum, given with two reasons or more) and each reason.
  const Opening = "usual spread. "
  var said = note[note.find(Opening) + Opening.len ..< note.find(". Area: ")]
  while '(' in said: said.delete(said.find('(') - 1 .. said.find(')')) # the area's own numbers
  for part in said.split({',', ';', ':'}):
    let words = part.strip.splitWhitespace
    if words[0] == "of": result["of"] = parseInt(words[1])
    elif words[1] == "noisy": result["tested"] = parseInt(words[3])
    elif words[1 .. ^1] == ["left", "out"]: result["left out"] = parseInt(words[0])
    else:
      var reason = words[1 .. ^1].join(" ")
      reason.removeSuffix(" left out")
      result[reason] = parseInt(words[0])

var gate: Gate
var reached: Atomic[bool]
var mainThread: int

proc holdOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op in {foOpen, foMapped} and path.endsWith("held.sgd") and getThreadId() != mainThread:
      reached.store(true)
      var waited = 0
      while not gate.isOpen and waited < 60_000:
        sleep 1
        inc waited

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =
  block a_shot_s_unlisted_traces_are_left_out_and_counted_apart:
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      shotFile(path)
      let x = surveyOf(xRec(1, "1.00", "99.00", 1, 5, 10, 1, 5))
      let r = scanOne(path, rkShotGather, x, nil).receivers
      doAssert r.totals.traces == 5, "traces " & $r.totals.traces
      doAssert r.totals.stations == 5 and r.stations.len == 5, "stations " & $r.stations.len
      doAssert r.totals.bad == 1 and r.totals.counts[qfHeaderDead] == 0,
        "bad " & $r.totals.bad & ", " & $r.totals
      doAssert r.totals.outside == 3, "outside " & $r.totals.outside
      for row in r.stations: doAssert row.point <= 5.0, "station " & $row.point
      doAssert csvCell(totalsCsv(r.totals), "outside the template") == "3", totalsCsv(r.totals)
      doAssert r.totals.unknown == default(array[TemplateUnknown, int]), $r.totals
      # the file tab and the folder tab are the same
      let sink = QualitySink()
      let note = QualityNote()
      run(folderScan(fx.dir, false, "", EditsSnapshot(), addr sink[], addr note[],
        NoiseSettings(), forcedKinds([path], rkShotGather), relations = x.addrOf), @[path],
        sink, 4)
      doAssert sink.result.receivers.totals == r.totals
      doAssert stationsCsv(sink.result.receivers.stations) == stationsCsv(r.stations)

  block a_shot_uses_the_same_winning_calls_as_missing:
    withFixtures fx:
      let path = fx.dir / "competing.sgd"
      shotFile(path)
      let winner = xRec(1, "1.00", "99.00", 1, 5, 10, 1, 5) & "\n" &
        xRec(1, "1.00", "99.00", 9, 9, 10, 9, 9) & "\n" &
        xRec(1, "1.00", "99.00", 1, 1, 10, 6, 6)
      let other = xRec(7, "1.00", "99.00", 1, 4, 10, 1, 4)
      let x = surveyOf(winner & "\n" & other)
      let r = scanOne(path, rkShotGather, x, nil).receivers.totals
      # channel 1 is listed twice: at receiver 1 and at its reshoot to receiver 6; both count
      doAssert r.traces == 6 and r.outside == 2 and r.counts[qfHeaderDead] == 1,
        "the six recorded stations of the winning X template count, both spreads of " &
        "channel 1 included: " & $r
      let tie = xRec(7, "1.00", "99.00", 1, 5, 10, 2, 6) & "\n" &
        xRec(7, "1.00", "99.00", 7, 7, 10, 7, 7) & "\n" &
        xRec(7, "1.00", "99.00", 9, 9, 10, 9, 9)
      let ambiguous = scanOne(path, rkShotGather, surveyOf(winner & "\n" & tie),
        nil).receivers.totals
      doAssert ambiguous.traces == 8 and ambiguous.unknown[tuNoRecord] == 1,
        "equally good different calls must leave Quality's whole-record fallback: " & $ambiguous
      let byChannel = scanOne(path, rkShotGather, surveyOf(winner), nil,
        traceMatch = tmChannel).receivers.totals
      doAssert byChannel.traces == 8 and byChannel.unknown[tuByChannel] == 1,
        "channel-only matches must leave Quality's whole-record fallback: " & $byChannel

  block both_spreads_kept_quality_and_record_noise_agree:
    withFixtures fx:
      let path = fx.dir / "overlap.sgd"
      shotFile(path)
      # channels 1 and 2 are listed twice (receivers 1 and 2, then 7 and 8); both spreads count
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 6, 10, 1, 6) & "\n" &
        xRec(7, "1.00", "99.00", 1, 2, 10, 7, 8))
      let r = scanOne(path, rkShotGather, x, nil).receivers.totals
      doAssert r.traces == 8 and r.outside == 0 and r.counts[qfHeaderDead] == 1,
        "all eight traces are inside the template with both spreads kept: " & $r

      let store = initJobs()
      let opened = openSession(path)
      for templateOnly in [true, false]:
        let box = initInbox()
        let sid = SessionId(1)
        let noise = NoiseWork(on: true, settings: NoiseSettings(templateOnly: templateOnly),
          key: (sid, 0, opened.keysRevision, newSeq[int](), newSeq[uint8](),
            BreakModel(), pbSmoothed))
        let id = store.submit(JobSpec(title: "noise", lane: jlBackground, reads: @[path]),
          recordQcWork(opened.filePtr, path, sid, 0, 0, 0 ..< opened.len, rdSource, x.addrOf,
            "X", tmAuto, default(Placed), true, @[], @[], @[], noise, box.poster))
        doAssert waitUntil(store.info(id).get.state in {jsDone, jsFailed, jsCancelled})
        var messages: seq[Msg] = @[]
        box.drainInto(messages)
        let checked = toSeq(0..<messages.len).filterIt(
          messages[it].kind == mkRecordQc and not messages[it].qcGeometryOnly)
        doAssert checked.len == 1, "record noise result did not arrive"
        let summary = messages[checked[0]].qcNoise
        doAssert summary.ready
        if templateOnly:
          doAssert summary.outsideCount == r.outside and not summary.outsideAt(6) and
            not summary.outsideAt(7), "record noise must agree with Quality: both spreads kept"
        else:
          doAssert summary.outsideCount == 0, "template-only off must leave the noise mask empty"
        doAssert messages[checked[0]].qcHits[mfUnlisted].traces == newSeq[int](),
          "no trace may be marked as unlisted when both spreads are kept"

  block a_folder_of_six_shots_is_the_same_on_one_thread_and_on_four:
    withFixtures fx:
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5))
      for (folder, source, outside, whole) in [("listed", 99.0, 18, 0), ("unnamed", 0.0, 0, 6)]:
        let dir = fx.dir / folder
        createDir(dir)
        var paths: seq[string] = @[]
        for i in 1 .. 6:
          paths.add dir / ("shot" & $i & ".sgd")
          writeFile(paths[^1], shotRows((if source == 0: 0.0 else: 1.0), source, true), false)
        var digests: seq[string] = @[]
        for threads in [1, 4]:
          let sink = QualitySink()
          let note = QualityNote()
          run(folderScan(dir, false, "", EditsSnapshot(), addr sink[], addr note[],
            NoiseSettings(), forcedKinds(paths, rkShotGather), relations = x.addrOf), paths,
            sink, threads)
          let t = sink.result.receivers.totals
          doAssert t.files == 6 and t.outside == outside and t.unknown[tuNoStation] == whole and
            t.traces == 6 * (8 - outside div 6), folder & " on " & $threads & ": " & $t
          digests.add digest(sink.result)
        doAssert digests[0] == digests[1], folder

  block templateOnly_off_or_no_relation_file_judges_every_trace:
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      shotFile(path)
      let x = surveyOf(xRec(1, "1.00", "99.00", 1, 5, 10, 1, 5))
      for r in [scanOne(path, rkShotGather, x, nil, templateOnly = false).receivers,
                scanOne(path, rkShotGather, nil, nil).receivers]:
        doAssert r.totals.traces == 8 and r.totals.outside == 0 and r.totals.bad == 4 and
          r.totals.counts[qfHeaderDead] == 1, $r.totals

  block a_receiver_gather_s_unlisted_sources_are_left_out:
    withFixtures fx:
      let path = fx.dir / "receiver.sgd"
      receiverFile(path)
      # an O record: the receiver is in the source columns, the sources in the receiver's
      var o = xRec(1, "20.00", "90.00", 1, 3, 5, 1, 3)
      o[0] = 'O'
      let rec = surveyOf(o)
      let r = scanOne(path, rkReceiverSliced, nil, rec).sources
      doAssert r.totals.traces == 3, "traces " & $r.totals.traces
      doAssert r.totals.bad == 1 and r.totals.counts[qfHeaderDead] == 0, $r.totals
      doAssert r.totals.outside == 2, "outside " & $r.totals.outside
      let all = scanOne(path, rkReceiverSliced, nil, rec, templateOnly = false).sources
      doAssert all.totals.traces == 5 and all.totals.outside == 0, $all.totals

  block a_receiver_gather_with_only_x_records_derives_its_o_records:
    withFixtures fx:
      let path = fx.dir / "receiver.sgd"
      receiverFile(path)
      # sources 1 .. 3 of line 5 each recorded receiver 90 of line 20: its O records, derived
      var lines: seq[string] = @[]
      for s in 1 .. 3: lines.add xRec(s, "5.00", $s & ".00", 1, 1, 20, 90, 90)
      let x = surveyOf(lines.join("\n"))
      let r = scanOne(path, rkReceiverSliced, x, nil).sources
      doAssert r.totals.traces == 3 and r.totals.outside == 2, $r.totals
      doAssert r.totals.unknown == default(array[TemplateUnknown, int]), $r.totals

  block a_record_whose_headers_name_no_source_takes_it_from_the_survey_joined:
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      writeFile(path, shotRows(0, 0, true), false)
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5))
      let js = newJoinedSurvey(x, mapSurvey())
      let joined = scanOne(path, rkShotGather, x, nil,
        join = QualityJoin(survey: addr js[])).receivers
      doAssert joined.totals.traces == 5 and joined.totals.outside == 3, $joined.totals
      doAssert joined.totals.unknown == default(array[TemplateUnknown, int]), $joined.totals
      doAssert wholeLine(joined.totals, ssReceivers) == ""
      # not joined (a template generated from S and R files, no X file): measured whole, and
      # said so, with what would place the source
      let whole = scanOne(path, rkShotGather, x, nil).receivers
      doAssert whole.totals.traces == 8 and whole.totals.outside == 0, $whole.totals
      doAssert whole.totals.unknown[tuNoStation] == 1, $whole.totals
      doAssert "1 record was measured whole: its template is not known (1 with no source " &
        "station: load the relation file or a survey that places the source)" in
        statisticLines(whole.totals, ssReceivers, false), $statisticLines(whole.totals,
        ssReceivers, false)
      doAssert csvCell(totalsCsv(whole.totals), "records measured whole: " & $tuNoStation) ==
        "1", totalsCsv(whole.totals)

  block a_known_template_leaves_out_the_traces_at_no_station_and_says_so:
    withFixtures fx:
      # no station in the headers at all; the survey places the source and the channels its
      # X record lists (1 .. 5), never channels 6 .. 8
      let path = fx.dir / "shot.sgd"
      writeFile(path, shotRows(0, 0, false), false)
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5))
      let js = newJoinedSurvey(x, mapSurvey())
      let join = QualityJoin(survey: addr js[])
      let r = scanOne(path, rkShotGather, x, nil, join = join).receivers
      doAssert r.totals.traces == 5 and r.totals.outside == 0 and r.totals.noStation == 3, $r.totals
      doAssert r.totals.stations == 5 and r.stations.len == 5, $r.stations.len
      doAssert r.totals.unknown == default(array[TemplateUnknown, int]), $r.totals
      let words = statisticLines(r.totals, ssReceivers, false)
      doAssert "3 traces at no station (not placed by the headers or the survey): left out" in
        words, $words
      doAssert csvCell(totalsCsv(r.totals), "at no station") == "3", totalsCsv(r.totals)
      doAssert csvCell(totalsCsv(r.totals), "outside the template") == "0", totalsCsv(r.totals)
      # not joined, the template is not known: measured whole as before, and said
      let whole = scanOne(path, rkShotGather, x, nil).receivers.totals
      doAssert whole.traces == 8 and whole.noStation == 0 and whole.unknown[tuNoStation] == 1,
        $whole
      # a folder of six such shots: summed over the files, on one thread and on four
      var paths: seq[string] = @[]
      for i in 1 .. 6:
        paths.add fx.dir / ("more" & $i & ".sgd")
        writeFile(paths[^1], shotRows(0, 0, false), false)
      for threads in [1, 4]:
        let sink = QualitySink()
        run(scanQuality(paths, initTable[string, FileEdits](), addr sink[], "", NoiseSettings(),
          forcedKinds(paths, rkShotGather), relations = addr x[], join = join), paths, sink,
          threads)
        let t = sink.result.receivers.totals
        doAssert t.files == 6 and t.traces == 30 and t.noStation == 18, $threads & ": " & $t

  block a_template_that_lists_no_channel_of_the_file_leaves_every_trace_out:
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      shotFile(path)
      let x = surveyOf(xRec(7, "1.00", "99.00", 20, 20, 10, 20, 20))
      let r = scanOne(path, rkShotGather, x, nil).receivers
      doAssert r.stations.len == 0 and r.totals.outside == 8, $r.totals
      doAssert emptyRowsLine(r, false, none(float64)) == qualitywords.NoStations
      # a receiver whose O record lists none of the file's sources: the sources' side, all
      # left out, is the one shown, with its note
      let rpath = fx.dir / "receiver.sgd"
      receiverFile(rpath)
      var listed = xRec(1, "20.00", "90.00", 1, 3, 5, 20, 22)
      listed[0] = 'O'
      let got = scanOne(rpath, rkReceiverSliced, nil, surveyOf(listed))
      doAssert got.sources.totals.outside == 5 and got.sources.totals.traces == 0 and
        got.receivers.totals.outside == 0, $got.sources.totals
      doAssert mainSide(got.receivers.totals, got.sources.totals) == ssSources
      doAssert "5 left out: 0 near the receiver (area set automatically), 5 outside the " &
        "template." in got.sources.totals.noisyNote(ssSources),
        got.sources.totals.noisyNote(ssSources)

  block the_noisy_note_of_random_files_counts_every_trace_once_on_both_sides:
    withFixtures fx:
      var r = initRand(829)
      for side in StationSide:
        let near = if side == ssSources: "near the receiver" else: "near the source"
        let reasons = [near, "outside the template", "at no station", "killed", "not judged"]
        var seen = initCountTable[string]()
        for i in 1 .. 40:
          let comps = r.sample([1, 1, 3])
          let listed = if r.rand(1) == 0: 0 else: r.rand(1 .. 30)
          let path = fx.dir / ($side & $i & ".sgd")
          var edits = {path: FileEdits()}.toTable
          let wrote = randomGather(path, r, side, comps, listed, edits[path])
          var relation: ref SurveyGeometry = nil
          if listed > 0:
            var line = xRec(7, "1.00", "99.00", 1, listed, 10, 1, listed)
            if side == ssSources: line[0] = 'O'
            relation = surveyOf(line)
          let noise = r.sample([NoiseSettings(), NoiseSettings(choice: ncRadius, radius: 130.5),
            NoiseSettings(choice: ncSteps, steps: 2), NoiseSettings(choice: ncTime, edgeMs: 60)])
          let sink = QualitySink()
          let shot = side == ssReceivers
          run(scanQuality(@[path], edits, addr sink[], "", noise,
            forcedKinds([path], if shot: rkShotGather else: rkReceiverSliced),
            relations = (if shot: relation.addrOf else: nil),
            receivers = (if shot: nil else: relation.addrOf), traceMatch = tmStation),
            @[path], sink)
          let t = if shot: sink.result.receivers.totals else: sink.result.sources.totals
          let note = t.noisyNote(side)
          let said = noteCounts(note)
          let why = $side & " " & $i & ": " & note & " wrote " & $wrote & " " & $t
          var left = 0
          for reason in reasons:
            left += said[reason]
            seen.inc(reason, said[reason])
          seen.inc("tested", said["tested"])
          doAssert said["of"] == wrote.seismic, why
          doAssert said["tested"] + left == wrote.seismic, why
          if "left out" in said: doAssert said["left out"] == left, why
          doAssert said["outside the template"] == wrote.outside, why
          doAssert said["at no station"] == wrote.noStation, why
          doAssert said["killed"] == wrote.killed, why
          if comps == 1:
            # no node to tell apart: every trace with usable samples is judged
            doAssert said["not judged"] == wrote.broken, why
        for what in reasons: doAssert seen[what] > 0, $side & ": no file had a trace " & what
        doAssert seen["tested"] > 0, $side & ": no trace was tested"

  block a_record_whose_template_is_not_known_is_counted_by_why:
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5))
      writeFile(path, shotRows(0, 0, false), false) # no station at all
      var t = scanOne(path, rkShotGather, x, nil).receivers.totals
      doAssert t.traces == 8 and t.unknown[tuNoStation] == 1, $t
      writeFile(path, shotRows(1, 77, true), false) # a source with no X record
      t = scanOne(path, rkShotGather, x, nil).receivers.totals
      doAssert t.traces == 8 and t.unknown[tuNoRecord] == 1 and t.unknown[tuNoStation] == 0, $t
      doAssert wholeLine(t, ssReceivers) == "1 record was measured whole: its template is not " &
        "known (1 whose X record is not found)", wholeLine(t, ssReceivers)
      # only O records loaded: the shot's side has no template, and that is said too
      var o = xRec(1, "20.00", "90.00", 1, 3, 5, 1, 3)
      o[0] = 'O'
      t = scanOne(path, rkShotGather, nil, surveyOf(o)).receivers.totals
      doAssert t.traces == 8 and t.unknown[tuNoRecord] == 1, $t
      # no relation file at all: every record whole, none counted
      t = scanOne(path, rkShotGather, nil, nil).receivers.totals
      doAssert t.traces == 8 and t.unknown == default(array[TemplateUnknown, int]), $t
      # a receiver whose O records are not found: one gather, however many its records (five,
      # a trace each) and files; two receivers are two
      let rpath = fx.dir / "receiver.sgd"
      receiverFile(rpath)
      var other = xRec(1, "20.00", "91.00", 1, 3, 5, 1, 3)
      other[0] = 'O'
      let elsewhere = surveyOf(other)
      let r = scanOne(rpath, rkReceiverSliced, nil, elsewhere).sources.totals
      doAssert r.traces == 5 and r.unknown[tuNoRecord] == 1, $r
      doAssert wholeLine(r, ssSources) == "1 receiver gather was measured whole: its template " &
        "is not known (1 whose O records are not found)", wholeLine(r, ssSources)
      doAssert csvCell(totalsCsv(r, ssSources), "receiver gathers measured whole: " &
        $tuNoRecord) == "1", totalsCsv(r, ssSources)
      let again = fx.dir / "again.sgd"
      receiverFile(again)
      let third = fx.dir / "third.sgd"
      var rows: seq[tuple[rcvLine, rcvPoint, srcLine, srcPoint: float64; dead, loud: bool]]
      for s in 1 .. 2:
        rows.add (rcvLine: 20.0, rcvPoint: 92.0, srcLine: 5.0, srcPoint: float64(s),
          dead: false, loud: false)
      writeFile(third, rows, true)
      for threads in [1, 4]:
        let paths = @[rpath, again, third]
        let sink = QualitySink()
        run(scanQuality(paths, initTable[string, FileEdits](), addr sink[], "", NoiseSettings(),
          forcedKinds(paths, rkReceiverSliced), receivers = addr elsewhere[]), paths, sink,
          threads)
        let t = sink.result.sources.totals
        doAssert t.traces == 12 and t.unknown[tuNoRecord] == 2, $threads & ": " & $t
        doAssert wholeLine(t, ssSources) == "2 receiver gathers were measured whole: their " &
          "template is not known (2 whose O records are not found)", wholeLine(t, ssSources)

  block an_answer_is_named_by_its_inputs_never_by_an_address:
    withFixtures fx:
      let plan = fx.dir / "plan.x"
      writeFile(plan, H00 & "\n" & xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5) & "\n")
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      let none = st.qualityInputsKey
      st.apply Command(kind: ckLoadSurvey, paths: @[plan])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 1)
      let first = st.qualityInputsKey
      doAssert first != none
      st.apply Command(kind: ckClearSurvey)
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 0)
      doAssert st.qualityInputsKey == none
      # the same file loaded again is another layer: its answers are not the old ones
      st.apply Command(kind: ckLoadSurvey, paths: @[plan])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 1)
      let again = st.qualityInputsKey
      doAssert again != first
      # every noise setting the figures depend on, not only Only inside the template
      var settings = st.settings
      settings.noise.edgeMs = 250
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.qualityInputsKey != again
      st.shutdown()

  block the_relations_are_held_for_the_job_until_its_work_is_back:
    mainThread = getThreadId()
    withFixtures fx:
      let path = fx.dir / "held.sgd"
      shotFile(path)
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      var x = surveyOf(xRec(1, "1.00", "99.00", 1, 5, 10, 1, 5))
      gate.close()
      reached.store(false)
      setFsHook(holdOpen)
      let sink = QualitySink()
      let id = st.jobs.submit(qualitySpec(@[path]), scanQuality(@[path],
        initTable[string, FileEdits](), addr sink[], "", NoiseSettings(),
        forcedKinds([path], rkShotGather), relations = addr x[]))
      st.holdGeometry(id, x)
      doAssert waitUntil(reached.load), "the job did not reach its file"
      x = nil # the state's own `ref` goes (a layer unloaded): only the hold keeps them
      # a geometry made now takes the memory of one freed: one that lists every station
      let other = surveyOf(xRec(1, "1.00", "99.00", 1, 8, 10, 1, 8))
      gate.open
      doAssert st.settle(st.jobs.info(id).get.state in {jsDone, jsFailed}),
        "the scan did not finish"
      setFsHook(nil)
      doAssert sink.result.ok, sink.result.reason
      doAssert sink.result.receivers.totals.outside == 3,
        "outside " & $sink.result.receivers.totals.outside
      doAssert other[].relationCount(rdSource) == 1
      st.shutdown()

  block the_survey_joined_is_made_once_and_o_records_only_for_a_receiver_gather:
    withFixtures fx:
      let shot = fx.dir / "shot.sgd"
      writeFile(shot, shotRows(0, 0, true), false)
      let x = surveyOf(xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5))
      let js = newJoinedSurvey(x, mapSurvey())
      let before = (joinBuilds.load, derivedBuilds.load)
      for i in 1 .. 3:
        let r = scanOne(shot, rkShotGather, x, nil, join = QualityJoin(survey: addr js[]))
        doAssert r.receivers.totals.traces == 5, $r.receivers.totals
      # one geometry for the three scans of one survey; no O records for shot gathers
      doAssert joinBuilds.load == before[0] + 1 and derivedBuilds.load == before[1],
        $(joinBuilds.load - before[0]) & " joins, " & $(derivedBuilds.load - before[1]) &
        " derivations"
      # receiver gathers on four threads: their O records derived once for the job
      var lines: seq[string] = @[]
      for s in 1 .. 3: lines.add xRec(s, "5.00", $s & ".00", 1, 1, 20, 90, 90)
      let xs = surveyOf(lines.join("\n"))
      var paths: seq[string] = @[]
      for i in 1 .. 4:
        paths.add fx.dir / ("receiver" & $i & ".sgd")
        receiverFile(paths[^1])
      let sink = QualitySink()
      run(scanQuality(paths, initTable[string, FileEdits](), addr sink[], "", NoiseSettings(),
        forcedKinds(paths, rkReceiverSliced), relations = addr xs[]), paths, sink, 4)
      doAssert sink.result.sources.totals.traces == 12 and
        sink.result.sources.totals.outside == 8, $sink.result.sources.totals
      doAssert derivedBuilds.load == before[1] + 1, $(derivedBuilds.load - before[1])

  block the_app_makes_what_a_scan_joins_once_for_each_survey:
    withFixtures fx:
      let plan = fx.dir / "plan.x"
      writeFile(plan, H00 & "\n" & xRec(7, "1.00", "99.00", 1, 5, 10, 1, 5) & "\n")
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckLoadSurvey, paths: @[plan])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 1)
      let first = st.qualityJoin
      doAssert st.qualityJoin == first, "made again for the same survey"
      discard st.drainInbox()
      doAssert st.qualityJoin == first, "let go of while the survey is the same"
      # the same file loaded again is another survey: made anew, the old one let go of
      st.apply Command(kind: ckClearSurvey)
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 0)
      doAssert st.keptJoin.isNil, "kept after the survey went"
      st.apply Command(kind: ckLoadSurvey, paths: @[plan])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len == 1)
      let again = st.qualityJoin
      doAssert again != first and again.key != first.key
      st.shutdown()

  block the_work_holds_no_ref_of_its_sink_or_note:
    # the work fills the sink and sets the note through their addresses (it is destroyed on the
    # job's thread: a `ref` in it would be counted there and on the UI thread at once); the
    # app keeps them for the job (`holdRef`) and lets go once its work is back
    mainThread = getThreadId()
    withFixtures fx:
      let path = fx.dir / "held.sgd"
      shotFile(path)
      let x = surveyOf(xRec(1, "1.00", "99.00", 1, 5, 10, 1, 5))
      let sink = QualitySink()
      let note = QualityNote()
      block:
        let one = scanQuality(@[path], initTable[string, FileEdits](), addr sink[])
        let file = fileScan(path, "", EditsSnapshot(), addr sink[], NoiseSettings())
        let all = folderScan(fx.dir, false, "", EditsSnapshot(), addr sink[], addr note[],
          NoiseSettings())
        doAssert isUniqueRef(sink) and isUniqueRef(note), "a work holds the sink or the note"
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      gate.close()
      reached.store(false)
      setFsHook(holdOpen)
      let id = st.jobs.submit(qualitySpec(@[fx.dir]), folderScan(fx.dir, false, "",
        EditsSnapshot(), addr sink[], addr note[], NoiseSettings(),
        forcedKinds([path], rkShotGather),
        relations = addr x[]))
      st.holdGeometry(id, x)
      for pin in [RootRef(sink), note]: st.holdRef(id, pin)
      doAssert waitUntil(reached.load), "the job did not reach its file"
      doAssert not isUniqueRef(sink) and not isUniqueRef(note), "the state does not hold them"
      gate.open
      doAssert st.settle(st.jobs.info(id).get.state in {jsDone, jsFailed} and
        isUniqueRef(sink) and isUniqueRef(note)), "the state still holds them after the job"
      setFsHook(nil)
      doAssert sink.result.ok, sink.result.reason
      doAssert sink.result.receivers.totals.outside == 3, $sink.result.receivers.totals
      doAssert not note.capped
      st.shutdown()

when isMainModule:
  main()
