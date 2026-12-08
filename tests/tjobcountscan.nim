## The Trace quality scan given job count inputs reduces its files to the job's keyed rows and
## fold in the same pass, and counts missing traces from that open, before the survey join:
## the report is the same as without them, each file is opened as often, and a receiver split
## over two files is one receiver of the selection.
## Seen to fail with the feed of a measured file to the selection's reduction removed (no
## rows), with the mix guard removed (rows of a mixed selection), with one reduction per
## file summed instead of one for the selection (the split receiver expected twice), and
## with the missing count taken after the survey join (a file whose headers name one
## wrong receiver, and none on the other traces, counted as holding the survey's), and
## with the fold's receiver row left at 0 (the copy seen first decides a receiver listed
## twice), and with the receiver row found by walking the whole receiver list for each trace
## (5000 lookups against 200 000 receivers took 18 s, not milliseconds).
## Inputs that share several shot logs and a joined survey count what one log with a given
## roster counts. Seen to fail with the row offset of a later log left at 0 in the shot index
## ("status column: S row ...", a shot found at another log's row), with the roster made from
## the joined survey left empty ("status column: S row ...", no receiver loaded), and with the
## shared logs' status column never seen ("status column: R row ...", the shot marked not
## valid counted on its receivers).

import std/[atomics, math, monotimes, options, os, strutils, tables, times]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[edits, filejobs, filesystem, foldjobs, jobs, missingjobs, noisearea,
  qualityjobs, recordingkind,
  session, shotfollowtarget, shotlog, survey, surveyjobs]
import viewSEG/core/records/[jobcountfold, jobcountrows]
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

proc surveyOf(lines: varargs[string]): ref SurveyGeometry =
  var g = SurveyGeometry()
  g.addSps(parseSps(H00 & "\n" & lines.join("\n")))
  result = new SurveyGeometry
  result[] = g

proc samples(loud: bool): seq[float32] =
  result = newSeq[float32](40)
  for i in 0 ..< 40: result[i] = float32(sin(float64(i) * 0.7) * (1.0 + float64(i) * 0.013))
  if loud:
    for i in [4, 5, 6, 20, 21, 22]: result[i] = 1000
    for i in [8, 9, 10, 24, 25, 26]: result[i] = -1000

type Row = tuple[rcvLine, rcvPoint, srcLine, srcPoint: float64; dead, loud: bool]

proc writeFile(path: string; rows: openArray[Row]; time: float64; perTrace = false) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: time))
  for i, r in rows:
    var k = initTraceKeys()
    k.record = float64(if perTrace: i + 1 else: 7)
    k.channel = float64(i + 1)
    (k.srcLine, k.srcPoint, k.srcIndex) = (r.srcLine, r.srcPoint, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (r.rcvLine, r.rcvPoint, 1'i16)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    k.status = if r.dead: tsDead else: tsLive
    w.writeTrace(k, if r.dead: newSeq[float32](40) else: samples(r.loud))
  doAssert w.close().len == 0, "file was not written: " & path

proc shotTime(path: string): int64 =
  ## The time a scan matches the file's first trace by.
  let s = openSession(path)
  let k = s.file.index.keys[0]
  result = queryOfTrace(s.file, 0, k).timeUs.get

proc mapSurvey(): array[PointRole, FoldStations] =
  ## Source 1/99 at (500, 0); receivers 10/1 .. 10/8 at (25 p, 100).
  result[prSource] = FoldStations(stations: @[Station(line: 1, point: 99, index: 1)],
    xs: @[500.0], ys: @[0.0])
  for p in 1 .. 8:
    result[prReceiver].stations.add Station(line: 10, point: float64(p), index: 1)
    result[prReceiver].xs.add float64(p) * 25
    result[prReceiver].ys.add 100.0

var opens: Atomic[int]

proc countOpens(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op in {foOpen, foMapped, foHeaders} and path.endsWith(".sgd"): discard opens.fetchAdd(1)

proc scan(paths: seq[string]; kind: RecordingKind; x, o: ref SurveyGeometry;
    inputs: JobCountInputs; join = QualityJoin()): QualityJobResult =
  let sink = QualitySink()
  let jobs = initJobs()
  let work = scanQuality(paths, initTable[string, FileEdits](), sink, "",
    NoiseSettings(templateOnly: true), forcedKinds(paths, kind),
    relations = (if x.isNil: nil else: addr x[]), receivers = (if o.isNil: nil else: addr o[]),
    join = join,
    jobCounts = JobCountScan(inputs: (if inputs.isNil: nil else: addr inputs[])))
  let id = jobs.submit(qualitySpec(paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the scan did not finish"
  doAssert sink.result.ok, sink.result.reason
  sink.result

proc missingScan(paths: seq[string]; kind: RecordingKind; x: ref SurveyGeometry):
    MissingJobResult =
  ## What the Missing traces job reports for these files, from its own opens.
  let sink = MissingSink()
  let jobs = initJobs()
  let work = scanMissing("", paths, (if x.isNil: nil else: addr x[]), sink, "",
    forcedKinds(paths, kind))
  let id = jobs.submit(missingSpec("", paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the missing scan did not finish"
  doAssert sink.result.ok, sink.result.reason
  sink.result

proc sameMissing(got, want: MissingJobResult) =
  ## The combined pass's missing figures are the Missing traces job's, unjoined.
  doAssert got.ok == want.ok and got.reason == want.reason and $got.shot == $want.shot and
    $got.receiver == $want.receiver and got.unmatched == want.unmatched and
    got.skipped == want.skipped and got.notChecked == want.notChecked and
    got.mixed == want.mixed and got.taken == want.taken and $got.sides == $want.sides,
    "missing figures must be the unjoined keys: " & $got.shot.stats & " vs " &
      $want.shot.stats & " unmatched " & $got.unmatched & " vs " & $want.unmatched

proc sum(c: JobFoldCounts): int64 =
  for n in c.bins.values: result += n

proc shown[K](rows: HeldRows[K]; key: K): string =
  if key in rows: $rows[key] else: "absent"

proc sameCounts(shared, one: QualityJobResult; shots: openArray[int64];
    stations: openArray[StationKey]; layout: string) =
  ## The scan given shared logs and a joined survey (`shared`) counted what the scan given
  ## one log and a roster did (`one`): each S row of `shots`, each R row of `stations`, the
  ## issues, the owned receivers, the job subtotal and the missing figures.
  let (got, want) = (shared.jobCounts, one.jobCounts)
  doAssert shared.jobCounted and one.jobCounted and
    shared.jobCountsWhy.len + one.jobCountsWhy.len == 0,
    layout & ": not counted: '" & shared.jobCountsWhy & "' / '" & one.jobCountsWhy & "'"
  for t in shots:
    doAssert shown(got.sources, t) == shown(want.sources, t), layout & ": S row " & $t &
      ": " & shown(got.sources, t) & " vs " & shown(want.sources, t)
  for k in stations:
    doAssert shown(got.receivers, k) == shown(want.receivers, k), layout & ": R row " & $k &
      ": " & shown(got.receivers, k) & " vs " & shown(want.receivers, k)
  doAssert got.sources.len == want.sources.len and got.receivers.len == want.receivers.len,
    layout & ": rows " & $got.sources.len & "/" & $got.receivers.len & " vs " &
      $want.sources.len & "/" & $want.receivers.len
  doAssert got.issues == want.issues, layout & ": issues " & $got.issues & " vs " & $want.issues
  doAssert got.ownedReceivers == want.ownedReceivers,
    layout & ": owned receivers " & $got.ownedReceivers & " vs " & $want.ownedReceivers
  doAssert got.traces == want.traces,
    layout & ": job subtotal " & $got.traces & " vs " & $want.traces
  doAssert shared.missingCounted and one.missingCounted, layout & ": missing not counted"
  sameMissing(shared.missing, one.missing)

proc scanBoth(paths: seq[string]; kind: RecordingKind; x, o: ref SurveyGeometry;
    logs: openArray[ShotView]; stations: array[PointRole, FoldStations]; joinScan: bool;
    scratch: string): tuple[shared, one: QualityJobResult] =
  ## The same files scanned through both kinds of job count inputs: `logs` shared, with a
  ## nil among them, and `stations` in a joined survey; then `logs` as one log, whether any
  ## row has a status text, and the receiver stations as a roster.
  var all = ShotView()
  var status = false
  var views: seq[ref ShotView] = @[]
  for log in logs:
    views.add ownShotView(log)
    if views.len == 1: views.add nil
    for shot in log.rows:
      all.rows.add shot
      status = status or shot.status.len > 0
  var roster: seq[StationKey] = @[]
  for s in stations[prReceiver].stations: roster.add stationKey(s.line, s.point, 0)
  let joined = newJoinedSurvey(x, stations)
  let join = if joinScan: QualityJoin(survey: addr joined[]) else: QualityJoin()
  result.shared = scan(paths, kind, x, o,
    newJobCountInputs(views, joined, x, o, scratchDir = scratch), join)
  result.one = scan(paths, kind, x, o,
    newJobCountInputs(all, status, roster, x, o, scratchDir = scratch), join)

proc main*() =
  block a_trace_finds_its_receiver_row_without_walking_the_list:
    var list = FoldStations()
    for l in 0 ..< 200:
      for p in 0 ..< 1000:
        list.stations.add Station(line: float64(l), point: float64(p), index: 1)
        list.xs.add float64(p) * 25
        list.ys.add float64(l) * 100
    # 0/5 listed again at the same position (the later of the two), then at another
    list.stations.add Station(line: 0, point: 5, index: 1)
    list.xs.add 125.0
    list.ys.add 0.0
    list.stations.add Station(line: 0, point: 5, index: 1)
    list.xs.add 999.0
    list.ys.add 0.0
    let rows = initReceiverRows(addr list)
    var k = initTraceKeys()
    (k.rcvLine, k.rcvPoint, k.rcvIndex, k.rcvX, k.rcvY) = (0.0, 5.0, 1'i16, 125.0, 0.0)
    doAssert rows.receiverRecordRow(k, "") == 200_000,
      "the last listing at the applied position, as the walk found it"
    k.rcvX = 999.0
    doAssert rows.receiverRecordRow(k, "") == 200_001
    k.rcvIndex = 0
    (k.rcvLine, k.rcvPoint, k.rcvX, k.rcvY) = (3.0, 7.0, 175.0, 300.0)
    doAssert rows.receiverRecordRow(k, "") == 3007, "index 0 falls back to index 1"
    k.rcvX = 1.0
    doAssert rows.receiverRecordRow(k, "") == 0, "no listing at the applied position"
    let started = getMonoTime()
    var found = 0
    for t in 0 ..< 5000:
      let i = (t * 7919) mod 200_000
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (list.stations[i].line, list.stations[i].point, 1'i16)
      (k.rcvX, k.rcvY) = (list.xs[i], list.ys[i])
      if rows.receiverRecordRow(k, "") == i: inc found
    let took = getMonoTime() - started
    doAssert found == 5000
    doAssert took < initDuration(seconds = 2),
      "5000 lookups against 200 000 receivers took " & $took
  withFixtures fx:
    let shotPath = fx.dir / "shot.sgd"
    var rows: seq[Row] = @[]
    for p in 1 .. 8:
      rows.add (rcvLine: 10.0, rcvPoint: float64(p), srcLine: 1.0, srcPoint: 99.0,
        dead: p == 6, loud: p in {5, 7, 8})
    writeFile(shotPath, rows, 1_700_000_000.0)
    let time = shotTime(shotPath)
    let x = surveyOf(xRec(7, "1.00", "99.00", 1, 8, 10, 1, 8))
    var roster: seq[StationKey] = @[]
    for p in 1 .. 8: roster.add stationKey(10, float64(p), 0)
    let log = ShotView(rows: @[Shot(timeUtcUs: some(time), sourceLine: 1, shotPoint: 99)])
    let scratch = fx.dir / "cache"
    createDir(scratch)
    let grid = gridBinning(0, 0, 90, crosslineSpacing = 50, inlineSpacing = 50,
      inlines = 20, crosslines = 20, clockwise = false)
    var (relations, stations) = (x, mapSurvey())
    let joined = newJoinedSurvey(relations, move stations)
    let join = QualityJoin(survey: addr joined[])

    block one_pass_feeds_the_report_and_the_rows:
      setFsHook(countOpens)
      opens.store(0)
      let plain = scan(@[shotPath], rkShotGather, x, nil, nil, join)
      let plainOpens = opens.load
      let inputs = newJobCountInputs(log, false, roster, x, nil, some(grid), scratch)
      opens.store(0)
      let counted = scan(@[shotPath], rkShotGather, x, nil, inputs, join)
      setFsHook(nil)
      doAssert opens.load == plainOpens and plainOpens > 0,
        "the rows must come from the report's own opens and reads: " & $opens.load & " vs " & $plainOpens
      doAssert $counted.receivers == $plain.receivers and $counted.sources == $plain.sources,
        "the report must be the same with job count inputs"
      doAssert not plain.jobCounted and plain.jobCounts.sources.len == 0
      doAssert counted.jobCounted and counted.jobCountsWhy.len == 0, counted.jobCountsWhy
      let shot = counted.jobCounts.sources[time]
      doAssert shot.expected == 8 and shot.loaded == 8, $shot
      doAssert shot.all.traces == 8 and shot.all.unusable == 1, $shot.all
      doAssert counted.jobCounts.traces == 8, "the job subtotal: " & $counted.jobCounts.traces
      doAssert shot.all.rmsCount == 7, "the dead trace gives no RMS: " & $shot.all.rmsCount
      doAssert counted.jobCounts.receivers.len == 8
      doAssert counted.jobCounts.receivers[stationKey(10, 5, 0)].loaded == 1
      doAssert counted.jobCounts.fold.sum == 8 and counted.jobCounts.fold.noCoordinates == 0,
        "each called trace adds fold at its survey midpoint: " & $counted.jobCounts.fold
      doAssert not plain.missingCounted and counted.missingCounted
      sameMissing(counted.missing, missingScan(@[shotPath], rkShotGather, x))
      var left: seq[string] = @[]
      for f in walkFiles(scratch / "*"): left.add f
      doAssert left.len == 0, "the selection's scratch data must go with it: " & $left

    block a_receiver_split_over_two_files_is_one_receiver:
      # receiver 20/90 recording shots 5/1 (one file) and 5/2 (another); 5/3 is not in either
      let a = fx.dir / "ra.sgd"
      let b = fx.dir / "rb.sgd"
      writeFile(a, [(20.0, 90.0, 5.0, 1.0, false, false)], 1_700_000_100.0, true)
      writeFile(b, [(20.0, 90.0, 5.0, 2.0, false, true)], 1_700_000_200.0, true)
      let xs = surveyOf(xRec(1, "5.00", "1.00", 1, 1, 20, 90, 90),
        xRec(2, "5.00", "2.00", 1, 1, 20, 90, 90), xRec(3, "5.00", "3.00", 1, 1, 20, 90, 90))
      let o = new SurveyGeometry
      o[] = derivedReceiverRecords(xs[])
      let shots = ShotView(rows: @[
        Shot(timeUtcUs: some(shotTime(a)), sourceLine: 5, shotPoint: 1),
        Shot(timeUtcUs: some(shotTime(b)), sourceLine: 5, shotPoint: 2),
        Shot(timeUtcUs: some(1_700_000_300_000_000'i64), sourceLine: 5, shotPoint: 3)])
      let inputs = newJobCountInputs(shots, false, @[stationKey(20, 90, 0)], xs, o)
      let r = scan(@[a, b], rkReceiverSliced, xs, o, inputs)
      doAssert r.jobCountsWhy.len == 0, r.jobCountsWhy
      let receiver = r.jobCounts.receivers[stationKey(20, 90, 0)]
      doAssert receiver.expected == 3 and receiver.loaded == 2,
        "one plan for the receiver over both files: " & $receiver.expected & "/" &
          $receiver.loaded

    block shared_logs_and_a_joined_survey_count_as_one_log_and_a_roster:
      # shot gathers 1/99 .. 1/102, the last in no log, each calling receivers the survey
      # lists but for 10/8. Log a: 1/99 valid, a row with no time, 1/101 not valid. Log b:
      # 1/100, the time of 1/99 again, and a shot no file holds.
      const NoFile = 1_800_000_000_000_000'i64
      var paths: seq[string] = @[]
      var shotTimes: seq[int64] = @[]
      for s in 0 .. 3:
        var rows: seq[Row] = @[]
        for p in 1 .. 8:
          rows.add (rcvLine: 10.0, rcvPoint: float64(p), srcLine: 1.0,
            srcPoint: 99.0 + float64(s), dead: p == 6 and s == 0, loud: p in {5, 7} and s < 2)
        paths.add fx.dir / ("both" & $s & ".sgd")
        writeFile(paths[^1], rows, 1_700_001_000.0 + float64(s) * 100)
        shotTimes.add shotTime(paths[^1])
      let xb = surveyOf(xRec(7, "1.00", "99.00", 1, 8, 10, 1, 8),
        xRec(7, "1.00", "100.00", 1, 6, 10, 3, 8), xRec(7, "1.00", "101.00", 1, 8, 10, 1, 8),
        xRec(7, "1.00", "102.00", 1, 8, 10, 1, 8))
      let a = ShotView(rows: @[
        Shot(timeUtcUs: some(shotTimes[0]), sourceLine: 1, shotPoint: 99, status: "1"),
        Shot(sourceLine: 1, shotPoint: 50),
        Shot(timeUtcUs: some(shotTimes[2]), sourceLine: 1, shotPoint: 101, status: "0")])
      let b = ShotView(rows: @[
        Shot(timeUtcUs: some(shotTimes[1]), sourceLine: 1, shotPoint: 100),
        Shot(timeUtcUs: some(shotTimes[0]), sourceLine: 1, shotPoint: 99),
        Shot(timeUtcUs: some(NoFile), sourceLine: 1, shotPoint: 103)])
      var listed = mapSurvey()
      listed[prReceiver].stations.setLen 7
      listed[prReceiver].xs.setLen 7
      listed[prReceiver].ys.setLen 7
      var called: seq[StationKey] = @[]
      for p in 1 .. 8: called.add stationKey(10, float64(p), 0)
      var plain = a
      for shot in plain.rows.mitems: shot.status = ""
      for (layout, logs, receivers) in [("status column", [a, b], 5),
          ("no status text", [plain, b], 7), ("logs swapped", [b, a], 5)]:
        let r = scanBoth(paths, rkShotGather, xb, nil, logs, listed, true, scratch)
        sameCounts(r.shared, r.one, shotTimes & NoFile, called, layout)
        doAssert r.one.jobCounts.traces == 12 and r.one.jobCounts.issues.len == 3 and
          r.one.jobCounts.receivers.len == receivers, layout & ": the layout must count: " &
            $r.one.jobCounts.traces & " traces, R " & $r.one.jobCounts.receivers.len
      # receiver 20/90 sliced into two files, its shots 5/1 and 5/2 in the second log
      let ra = fx.dir / "botha.sgd"
      let rb = fx.dir / "bothb.sgd"
      writeFile(ra, [(20.0, 90.0, 5.0, 1.0, false, false)], 1_700_002_100.0, true)
      writeFile(rb, [(20.0, 90.0, 5.0, 2.0, false, true)], 1_700_002_200.0, true)
      let xs = surveyOf(xRec(1, "5.00", "1.00", 1, 1, 20, 90, 90),
        xRec(2, "5.00", "2.00", 1, 1, 20, 90, 90), xRec(3, "5.00", "3.00", 1, 1, 20, 90, 90))
      let o = new SurveyGeometry
      o[] = derivedReceiverRecords(xs[])
      let first = ShotView(rows: @[
        Shot(timeUtcUs: some(NoFile), sourceLine: 5, shotPoint: 3, status: "0")])
      let second = ShotView(rows: @[
        Shot(timeUtcUs: some(shotTime(ra)), sourceLine: 5, shotPoint: 1, status: "1"),
        Shot(timeUtcUs: some(shotTime(rb)), sourceLine: 5, shotPoint: 2, status: "1")])
      var one: array[PointRole, FoldStations]
      one[prReceiver] = FoldStations(stations: @[Station(line: 20, point: 90, index: 1)],
        xs: @[0.0], ys: @[0.0])
      let r = scanBoth(@[ra, rb], rkReceiverSliced, xs, o, [first, second], one, false, scratch)
      sameCounts(r.shared, r.one, [shotTime(ra), shotTime(rb), NoFile],
        [stationKey(20, 90, 0)], "sliced receiver files")
      doAssert r.one.jobCounts.traces == 2 and r.one.jobCounts.ownedReceivers.len == 1

    block unjoined_keys_when_the_join_would_fill_stations:
      # headers name the source and the channels, not the receivers: the survey join fills
      # those stations for the fold, and must not for the missing count
      # channel 1 names a station the X record does not; the rest name none. A read after the
      # join would fill those and count the survey's stations as held.
      let bare = fx.dir / "bare.sgd"
      var w = openSeismicWriter(bare, SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 40, time: 1_700_000_100.0))
      for ch in 1 .. 8:
        var k = initTraceKeys()
        k.record = 7
        k.channel = float64(ch)
        k.srcLine = 1
        k.srcPoint = 99
        k.srcIndex = 1
        k.intervalUs = 2000
        k.component = 1
        k.sensorType = 1
        k.status = tsLive
        if ch == 1:
          k.rcvLine = 10
          k.rcvPoint = 99
          k.rcvIndex = 1
        w.writeTrace(k, samples(false))
      doAssert w.close().len == 0, "file was not written: " & bare
      let alone = missingScan(@[bare], rkShotGather, x)
      doAssert alone.shot.stats.found == 0 and alone.shot.stats.missing == 8,
        "only the headers' stations count, and they are not the survey's: " & $alone.shot.stats
      setFsHook(countOpens)
      opens.store(0)
      let plain = scan(@[bare], rkShotGather, x, nil, nil, join)
      let plainOpens = opens.load
      let inputs = newJobCountInputs(log, false, roster, x, nil, some(grid), scratch)
      opens.store(0)
      let counted = scan(@[bare], rkShotGather, x, nil, inputs, join)
      setFsHook(nil)
      doAssert opens.load == plainOpens and plainOpens > 0,
        "missing figures must not open the file again: " & $opens.load & " vs " & $plainOpens
      doAssert $counted.receivers == $plain.receivers and $counted.sources == $plain.sources
      var joinedIn = false
      for s in counted.receivers.stations:
        if s.point >= 1 and s.point <= 8: joinedIn = true
      doAssert joinedIn, "the join must place receivers the headers did not name: " &
        $counted.receivers.stations
      doAssert counted.missingCounted
      sameMissing(counted.missing, alone)

    block an_unreadable_file_is_skipped_the_same_way:
      let gone = fx.dir / "gone.sgd"
      let inputs = newJobCountInputs(log, false, roster, x, nil)
      let counted = scan(@[gone], rkShotGather, x, nil, inputs)
      doAssert counted.missingCounted and counted.missing.skipped.len == 1
      sameMissing(counted.missing, missingScan(@[gone], rkShotGather, x))

    block the_first_listed_receiver_decides_the_bin:
      # 10/1 listed twice: index 1 at x=25, then index 2 at x=200. The file holds the later
      # listing first. Seen to fail with receiverRow left at 0 (the copy seen first wins).
      var stations: array[PointRole, FoldStations]
      stations[prSource] = FoldStations(stations: @[Station(line: 1, point: 99, index: 1)],
        xs: @[500.0], ys: @[0.0])
      stations[prReceiver].stations.add Station(line: 10, point: 1, index: 1)
      stations[prReceiver].xs.add 25.0
      stations[prReceiver].ys.add 100.0
      stations[prReceiver].stations.add Station(line: 10, point: 1, index: 2)
      stations[prReceiver].xs.add 200.0
      stations[prReceiver].ys.add 100.0
      let listed = newJoinedSurvey(x, stations)
      let twice = fx.dir / "twice.sgd"
      var w = openSeismicWriter(twice, SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 40, time: 1_700_000_300.0))
      for (ch, index) in [(1, 2'i16), (2, 1'i16)]:
        var k = initTraceKeys()
        k.record = 7
        k.channel = float64(ch)
        k.srcLine = 1
        k.srcPoint = 99
        k.srcIndex = 1
        k.rcvLine = 10
        k.rcvPoint = 1
        k.rcvIndex = index
        k.intervalUs = 2000
        k.component = 1
        k.sensorType = 1
        k.status = tsLive
        w.writeTrace(k, samples(false))
      doAssert w.close().len == 0, "file was not written: " & twice
      let firstBin = grid.binAt((500.0 + 25.0) * 0.5, 50.0)
      let laterBin = grid.binAt((500.0 + 200.0) * 0.5, 50.0)
      doAssert firstBin > 0 and laterBin > 0 and firstBin != laterBin
      let shots = ShotView(rows: @[Shot(timeUtcUs: some(shotTime(twice)),
        sourceLine: 1, shotPoint: 99)])
      let inputs = newJobCountInputs(shots, false, @[stationKey(10, 1, 0)], x, nil,
        some(grid), scratch)
      let r = scan(@[twice], rkShotGather, x, nil, inputs,
        QualityJoin(survey: addr listed[]))
      doAssert r.jobCountsWhy.len == 0, r.jobCountsWhy
      doAssert r.jobCounts.fold.bins.getOrDefault(firstBin) == 1 and
        laterBin notin r.jobCounts.fold.bins,
        "the receiver record listed first decides the bin: " & $r.jobCounts.fold.bins

    block a_mix_gives_no_rows:
      let a = fx.dir / "ra.sgd"
      let inputs = newJobCountInputs(log, false, roster, x, nil)
      let sink = QualitySink()
      let jobs = initJobs()
      var kinds = forcedKinds([shotPath], rkShotGather)
      for k, v in forcedKinds([a], rkReceiverSliced): kinds[k] = v
      let id = jobs.submit(qualitySpec(@[shotPath, a]), scanQuality(@[shotPath, a],
        initTable[string, FileEdits](), sink, "", NoiseSettings(), kinds,
        relations = addr x[], jobCounts = JobCountScan(inputs: addr inputs[])))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert sink.result.mixed.len > 0
      doAssert sink.result.jobCounted and sink.result.jobCounts.sources.len == 0 and
        sink.result.jobCountsWhy == sink.result.mixed,
        "a mixed selection is not counted: " & $sink.result.jobCounts.sources.len
  echo "tjobcountscan: ok"

when isMainModule:
  main()
