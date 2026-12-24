## The Trace quality scan given job count inputs counts the job subtotal and missing traces
## in the same pass as the station tables. The published result keeps what the windows show:
## the station tables, the job subtotal (`traces`) and the missing figures. Keyed rows, fold,
## issues and any spill file are dropped. A receiver row is still found without walking the
## list (`receiverRecordRow`).
## Seen to fail with the drop removed (rows, fold or a spill file kept), with the station
## tables or the subtotal changed by the drop, with the missing count taken after the
## survey join (a file whose headers name one wrong receiver, and none on the other traces,
## counted as holding the survey's), and with the receiver row found by walking the whole
## receiver list for each trace (5000 lookups against 200 000 receivers took 18 s, not
## milliseconds).
## With the unit omitted from the first-break call, the scan measured traces whose
## offsets the join had written in degrees.
## Each trace the record's first breaks measured adds its SNR to its receiver and its shot in
## the rows the preview drops (read through `jobRowsTap`); seen to fail with the first breaks
## left out of the job feed.
## A shot table made of two logs' rows, with a joined survey, counts the expected subtotal
## and leaves the station tables of a scan without job counts and the figures of the Missing
## traces job.
## Removing the geometry checks caused a nil dereference. Without the template filter check,
## a scan with neither job counts nor a template filter derived O records.

import std/[assertions, atomics, math, monotimes, options, os, strutils, tables, times]
import parseSEG
import processSEG/stack/binning
import processSEG/synth
import viewSEG/core/[components, edits, filejobs, filesystem, firstbreakjobs, firstbreaks,
  foldjobs, jobs, join, missingjobs, noisearea, qualityjobs, recordingkind,
  session, shotfollowtarget, shotlog, survey, surveyjobs]
import viewSEG/core/records/jobcountrows
import utils/[fixtures, qualityfolders, shotinputs, waiting]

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
    inputs: JobCountInputs; join = QualityJoin(); templateOnly = true): QualityJobResult =
  let sink = QualitySink()
  let jobs = initJobs()
  let work = scanQuality(paths, initTable[string, FileEdits](), addr sink[], "",
    NoiseSettings(templateOnly: templateOnly), forcedKinds(paths, kind),
    relations = (if x.isNil: nil else: addr x[]), receivers = (if o.isNil: nil else: addr o[]),
    join = join,
    jobCounts = JobCountScan(inputs: (if inputs.isNil: nil else: addr inputs[])))
  let id = jobs.submit(qualitySpec(paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the scan did not finish"
  doAssert sink.result.ok, sink.result.reason
  sink.result

proc missingScan(paths: seq[string]; kind: RecordingKind; x: ref SurveyGeometry;
    o: ref SurveyGeometry = nil): MissingJobResult =
  ## What the Missing traces job reports for these files, from its own opens.
  let sink = MissingSink()
  let jobs = initJobs()
  let work = scanMissing("", paths, (if x.isNil: nil else: addr x[]), addr sink[], "",
    forcedKinds(paths, kind), (if o.isNil: nil else: addr o[]))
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

proc unshownGone(r: QualityJobResult; name: string) =
  ## Keyed rows, fold and issues are not shown, so a finished scan does not keep them.
  let c = r.jobCounts
  doAssert c.sources.len == 0 and c.receivers.len == 0 and c.ownedReceivers.len == 0 and
    c.issues.len == 0 and c.fold.bins.len == 0 and c.fold.noCoordinates == 0 and
    c.fold.outside == 0, name & ": unshown job rows were kept: sources " & $c.sources.len &
    " receivers " & $c.receivers.len & " issues " & $c.issues.len & " fold " & $c.fold.bins.len

proc scanRows(paths: seq[string]; kind: RecordingKind; x, o: ref SurveyGeometry;
    logs: openArray[ShotView]; stations: array[PointRole, FoldStations]; joinScan: bool;
    scratch, layout: string): QualityJobResult =
  ## The files scanned with job count inputs of one shot table, the rows of `logs` in order,
  ## and `stations` in a joined survey. The station tables are those of the scan without
  ## job counts, the missing figures the Missing traces job's, and the rows the windows do
  ## not show are not kept.
  var all = ShotView()
  for log in logs: all.rows.add log.rows
  let joined = newJoinedSurvey(x, stations)
  let join = if joinScan: QualityJoin(survey: addr joined[]) else: QualityJoin()
  result = scan(paths, kind, x, o,
    newJobCountInputs(tableOf(all), joined, x, o, scratchDir = scratch), join)
  let plain = scan(paths, kind, x, o, nil, join)
  doAssert result.jobCounted and result.jobCountsWhy.len == 0,
    layout & ": not counted: '" & result.jobCountsWhy & "'"
  doAssert $result.receivers == $plain.receivers and $result.sources == $plain.sources,
    layout & ": station tables differ"
  unshownGone(result, layout)
  doAssert result.missingCounted, layout & ": missing not counted"
  sameMissing(result.missing, missingScan(paths, kind, x, o))

const SnrTraces = 48

proc writeSnrShot(path: string; time: float64) =
  ## A shot of `SnrTraces` hydrophones, receivers 10/1 .. 10/48 at offsets 100 m + 50 m each,
  ## of white noise with a sine from the first break on: every third trace strong, the next
  ## weak, the next noise alone; receiver 10/8 dead (not measured).
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1000, time: time))
  var buf = newSeq[float32](1000)
  for i in 0 ..< SnrTraces:
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs) = (7.0, float64(i + 1), 2000.0)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(i + 1), 1'i16)
    (k.component, k.sensorType) = (1'u8, 1'u8)
    k.offset = 100 + 50 * float64(i)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (0.0, 0.0, k.offset, 0.0)
    k.status = if i == 7: tsDead else: tsLive
    let amp = 0.1 * sqrt(2 * [100.0, 1.0, 0.0][i mod 3])
    let at = 20 + 0.4 * k.offset
    for j in 0 ..< buf.len:
      let t = float64(j) * 2
      buf[j] = if t >= at: float32(amp * sin(2 * PI * 25 * (t - at) / 1000)) else: 0
    buf.addNoise(0.1, int64(i + 1))
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "file was not written: " & path

var tappedShot: Atomic[int64] ## the time of the shot whose row `tapSnr` reads

type TappedRow = object
  all, own: (float64, int64)

# Per receiver point, with the shot's All tally at index 0.
var tappedRows: array[SnrTraces + 1, TappedRow]

proc tapSnr(rows: JobCountRows) {.nimcall, gcsafe.} =
  {.cast(gcsafe).}:
    for p in 1 .. SnrTraces:
      let key = stationKey(10, float64(p), 0)
      if key in rows.receivers:
        let r = rows.receivers[key]
        tappedRows[p] = TappedRow(all: (r.all.snrSum, r.all.snrCount),
          own: (r.components[ckHydrophone].snrSum, r.components[ckHydrophone].snrCount))
    let shot = tappedShot.load
    if shot in rows.sources:
      let r = rows.sources[shot]
      tappedRows[0].all = (r.all.snrSum, r.all.snrCount)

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
      let inputs = tableInputs(log, roster, x, nil, some(grid), scratch)
      opens.store(0)
      let counted = scan(@[shotPath], rkShotGather, x, nil, inputs, join)
      setFsHook(nil)
      doAssert opens.load == plainOpens and plainOpens > 0,
        "the rows must come from the report's own opens and reads: " & $opens.load & " vs " & $plainOpens
      doAssert $counted.receivers == $plain.receivers and $counted.sources == $plain.sources,
        "the report must be the same with job count inputs"
      doAssert not plain.jobCounted and plain.jobCounts.sources.len == 0
      doAssert counted.jobCounted and counted.jobCountsWhy.len == 0, counted.jobCountsWhy
      doAssert counted.jobCounts.traces == 8, "the job subtotal: " & $counted.jobCounts.traces
      doAssert counted.receivers.stations.len == 8, "the station table: " &
        $counted.receivers.stations.len
      unshownGone(counted, "one pass")
      doAssert not plain.missingCounted and counted.missingCounted
      sameMissing(counted.missing, missingScan(@[shotPath], rkShotGather, x))
      var left: seq[string] = @[]
      for f in walkFiles(scratch / "*"): left.add f
      doAssert left.len == 0, "the selection's scratch data must go with it: " & $left

    block each_measured_trace_adds_its_snr_before_the_preview_drops_the_rows:
      # Seen to fail with the record's first breaks left out of the job feed: "receiver 1:
      # (all: (0.0, 0), own: (0.0, 0)) not B1's 17.55911480845002".
      let path = fx.dir / "snr.sgd"
      writeSnrShot(path, 1_700_000_500.0)
      var f = openSeismic(path, keys = true)
      let b1 = breaksOfRecord(addr f, path, 0 ..< f.len, [])
      f.close()
      doAssert b1.snr.measured >= SnrTraces div 2, "B1 measured " & $b1.snr
      var stations: array[PointRole, FoldStations]
      stations[prSource] = FoldStations(stations: @[Station(line: 1, point: 99, index: 1)],
        xs: @[0.0], ys: @[0.0])
      var snrRoster: seq[StationKey] = @[]
      for p in 1 .. SnrTraces:
        stations[prReceiver].stations.add Station(line: 10, point: float64(p), index: 1)
        stations[prReceiver].xs.add 50 + 50 * float64(p)
        stations[prReceiver].ys.add 0.0
        snrRoster.add stationKey(10, float64(p), 0)
      let sx = surveyOf(xRec(7, "1.00", "99.00", 1, SnrTraces, 10, 1, SnrTraces))
      let sjoined = newJoinedSurvey(sx, stations)
      let inputs = tableInputs(ShotView(rows: @[Shot(timeUtcUs: some(shotTime(path)),
        sourceLine: 1, shotPoint: 99)]), snrRoster, sx, nil, scratchDir = scratch)
      tappedRows = default(typeof(tappedRows))
      tappedShot.store(shotTime(path))
      jobRowsTap = tapSnr
      let r = scan(@[path], rkShotGather, sx, nil, inputs, QualityJoin(survey: addr sjoined[]))
      jobRowsTap = nil
      doAssert r.jobCountsWhy.len == 0 and r.jobCounts.traces == SnrTraces,
        "not counted: " & r.jobCountsWhy & " " & $r.jobCounts.traces
      var (sum, count) = (0.0, 0'i64)
      for i in 0 ..< SnrTraces:
        let db = b1.snrDb[i]
        let want = if db.isNaN: (0.0, 0'i64) else: (db, 1'i64)
        doAssert tappedRows[i + 1].all == want and tappedRows[i + 1].own == want,
          "receiver " & $(i + 1) & ": " & $tappedRows[i + 1] & " not B1's " & $db
        if not db.isNaN: (sum, count) = (sum + db, count + 1)
      doAssert tappedRows[0].all == (sum, count),
        "the shot: " & $tappedRows[0].all & " not " & $(sum, count)

      for x in stations[prReceiver].xs.mitems: x /= 100000
      let angular = newJoinedSurvey(sx, move stations, JoinOptions(coordinates: hcReplace))
      jobRowsTap = tapSnr
      let geographic = scan(@[path], rkShotGather, sx, nil, inputs,
        QualityJoin(survey: addr angular[], positionUnit: suDegrees))
      jobRowsTap = nil
      doAssert geographic.jobCountsWhy.len == 0 and geographic.jobCounts.traces == SnrTraces,
        "the angular survey lost traces"
      doAssert tappedRows[0].all == (0.0, 0'i64),
        "measured angular offsets: " & $tappedRows[0].all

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
      let inputs = tableInputs(shots, @[stationKey(20, 90, 0)], xs, o, scratchDir = scratch)
      let r = scan(@[a, b], rkReceiverSliced, xs, o, inputs)
      doAssert r.jobCountsWhy.len == 0, r.jobCountsWhy
      doAssert r.jobCounts.traces == 2, "the job subtotal: " & $r.jobCounts.traces
      unshownGone(r, "split receiver")
      let noRelations = tableInputs(shots, @[stationKey(20, 90, 0)], nil, nil, scratchDir = scratch)
      let unmatched = scan(@[a, b], rkReceiverSliced, nil, nil, noRelations)
      doAssert unmatched.jobCountsWhy.len == 0 and unmatched.jobCounts.traces == 0,
        "a receiver gather without X or O records must stay unmatched"
      let before = derivedBuilds.load
      discard scan(@[a], rkReceiverSliced, xs, nil, nil, templateOnly = false)
      doAssert derivedBuilds.load == before,
        "a scan without job counts or a template filter derived O records"

    block a_table_of_two_logs_rows_with_a_joined_survey_counts:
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
      var plain = a
      for shot in plain.rows.mitems: shot.status = ""
      for (layout, logs) in [("status column", [a, b]),
          ("no status text", [plain, b]), ("logs swapped", [b, a])]:
        let r = scanRows(paths, rkShotGather, xb, nil, logs, listed, true, scratch, layout)
        doAssert r.jobCounts.traces == 12, layout & ": the layout must count: " &
          $r.jobCounts.traces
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
      let r = scanRows(@[ra, rb], rkReceiverSliced, xs, o, [first, second], one, false,
        scratch, "sliced receiver files")
      doAssert r.jobCounts.traces == 2, "sliced receiver files: " & $r.jobCounts.traces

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
      let inputs = tableInputs(log, roster, x, nil, some(grid), scratch)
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
      let inputs = tableInputs(log, roster, x, nil)
      let counted = scan(@[gone], rkShotGather, x, nil, inputs)
      doAssert counted.missingCounted and counted.missing.skipped.len == 1
      sameMissing(counted.missing, missingScan(@[gone], rkShotGather, x))

    block two_listings_keep_the_subtotal:
      # 10/1 listed twice. The published result keeps the subtotal, not the fold the first
      # listing would decide (`tjobcountfold`).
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
      let shots = ShotView(rows: @[Shot(timeUtcUs: some(shotTime(twice)),
        sourceLine: 1, shotPoint: 99)])
      let inputs = tableInputs(shots, @[stationKey(10, 1, 0)], x, nil,
        some(grid), scratch)
      let r = scan(@[twice], rkShotGather, x, nil, inputs,
        QualityJoin(survey: addr listed[]))
      doAssert r.jobCountsWhy.len == 0, r.jobCountsWhy
      doAssert r.jobCounts.traces == 1, "two listings of one station are one trace: " &
        $r.jobCounts.traces
      doAssert r.receivers.stations.len > 0, "the station table was dropped"
      unshownGone(r, "two listings")

    block a_mix_gives_no_rows:
      let a = fx.dir / "ra.sgd"
      let inputs = tableInputs(log, roster, x, nil)
      let sink = QualitySink()
      let jobs = initJobs()
      var kinds = forcedKinds([shotPath], rkShotGather)
      for k, v in forcedKinds([a], rkReceiverSliced): kinds[k] = v
      let id = jobs.submit(qualitySpec(@[shotPath, a]), scanQuality(@[shotPath, a],
        initTable[string, FileEdits](), addr sink[], "", NoiseSettings(), kinds,
        relations = addr x[], jobCounts = JobCountScan(inputs: addr inputs[])))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert sink.result.mixed.len > 0
      doAssert sink.result.jobCounted and sink.result.jobCountsWhy == sink.result.mixed,
        "a mixed selection is not counted: " & sink.result.jobCountsWhy
      unshownGone(sink.result, "mix")

    block a_spill_is_dropped_with_the_rows:
      let n = InMemoryRows + 1
      let path = fx.dir / "spill.sgd"
      var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 8, time: 1_700_003_000.0))
      for p in 1 .. n:
        var k = initTraceKeys()
        k.record = 7
        k.channel = float64(p)
        (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
        (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(p), 1'i16)
        k.intervalUs = 2000
        k.component = 1
        k.sensorType = 1
        k.status = tsLive
        var data = newSeq[float32](8)
        data[0] = 1
        w.writeTrace(k, data)
      doAssert w.close().len == 0, "file was not written: " & path
      let xs = surveyOf(xRec(7, "1.00", "99.00", 1, n, 10, 1, n))
      var roster: seq[StationKey] = @[]
      for p in 1 .. n: roster.add stationKey(10, float64(p), 0)
      let shots = ShotView(rows: @[Shot(timeUtcUs: some(shotTime(path)),
        sourceLine: 1, shotPoint: 99)])
      let inputs = tableInputs(shots, roster, xs, nil, scratchDir = scratch)
      let r = scan(@[path], rkShotGather, xs, nil, inputs)
      doAssert r.jobCounts.traces == int64(n), "the job subtotal: " & $r.jobCounts.traces
      doAssert r.receivers.stations.len == n, "the station table: " & $r.receivers.stations.len
      unshownGone(r, "spill")
      var left: seq[string] = @[]
      for f in walkFiles(scratch / "*"): left.add f
      doAssert left.len == 0, "the spill file was kept: " & $left
  echo "tjobcountscan: ok"

when isMainModule:
  main()
