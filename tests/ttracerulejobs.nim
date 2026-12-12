## Trace rules (`core/tracerules`) read by the jobs that open the files themselves: the
## recorded fold, the Trace quality scan and a batch write (its files' own positions kept,
## the rules matched on the stations the survey's X records give, as the plot shows them).
## A rule's kill is found in the job, from the keys of the file it opens, so the answer is
## the same whether or not the file is open in a panel; a rule-killed trace is counted as
## killed, exactly as one the file's own edits kill, and it is counted in its bin all the same.
## (The Missing traces scan looks at no edit, a file's or a rule's.)
##
## The station 1001/101 is killed from the second record on (`Second`): five of the 575 traces
## of the sample's shots file. For the scans, two one-trace files of one station, the second
## recorded later than the rule's start.
##
## Seen to fail: with the rule's kills left out of the bins again, "a rule's killed traces are
## counted in their bins" failed; with the job's rule kills not added (`ActualInputs.rules` ignored),
## "the rule's kills were not counted" found 0 killed; with the rule kills found only for the
## files open in a panel (the earlier way), "the key follows what is open" failed; with the
## rules left out of `QualityJoin`, "the file tab did not count the rule's kill" found 0;
## with the batch matching the rules on the file's own header keys, "the summary does not
## count the rules' edits"; with the loading-survey line not added, "the loading survey is not
## said" failed.
##
## Seen to fail under -d:addressSanitizer: with `folderScan` given a temporary `QualityNote()`,
## "heap-use-after-free" in the scan's worker.

import std/[math, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[edits, filememory, foldactual, foldjobs, jobs, join, outputbatch,
  outputjobs, qualityjobs, qualityreport, recordingkind, settings, state, tracerules,
  stationindex]
import utils/[fixtures, waiting]

const
  Land = currentSourcePath.parentDir.parentDir / "samples" / "land"
  Shots = Land / "shots.sgy"
  Second = 1772323230.0 ## the time of the second record
  Comp = 12
  Station = StationKey(line: 1001, point: 101, index: 1)
  Scan = StationKey(line: 10, point: 1, index: 1)
  Early = 1_700_000_000.0

proc killRule(station: StationKey; component: int; fromTime: float64): TraceRule =
  TraceRule(station: station, component: component, kind: rkKilled, on: true,
    fromTime: fromTime)

proc ruleCmd(): Command =
  Command(kind: ckTraceRule, ruleLine: Station.line, rulePoint: Station.point,
    ruleIndex: Station.index, ruleComponent: Comp, ruleKind: rkKilled, ruleOn: true,
    ruleFrom: Second)

proc counted(st: var AppState; rules: TraceRules; kills: seq[int]): FoldResult =
  ## The recorded fold of the shots file, from a job that is given `rules` and the file's own
  ## `kills`; nothing is open in a panel.
  let inp = new ActualInputs
  inp.files.add ActualFile(path: Shots, size: getFileSize(Shots), kills: kills)
  inp.rules = rules
  inp.key = "shots"
  let sink = FoldSink()
  let want = foldInputs(st.survey, NaN, NaN, fkActual, inp)
  discard st.jobs.submit(foldSpec(fkActual), foldWork(want.stations, want.binAlong,
    want.binAcross, want.maxCells, want.kind, want.split, want.known,
    (if want.relations.isNil: nil else: addr want.relations[]),
    (if want.actual.isNil: nil else: addr want.actual[]), addr sink[]))
  doAssert waitUntil(st.jobs.active.len == 0), "the fold did not finish"
  doAssert sink.result.ok, sink.result.reason
  sink.result

proc oneTrace(path: string; time: float64) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 8,
    time: time))
  var k = initTraceKeys()
  k.record = 1
  k.channel = 1
  k.srcLine = 1
  k.srcPoint = 1
  k.srcIndex = 1
  k.rcvLine = Scan.line
  k.rcvPoint = Scan.point
  k.rcvIndex = Scan.index
  k.intervalUs = 2000
  k.component = 1
  k.sensorType = 1
  k.status = tsLive
  w.writeTrace(k, newSeq[float32](8))
  doAssert w.close().len == 0, "file was not written: " & path

proc scanned(folder: string; paths: seq[string]; rules: TraceRules; edits = EditsSnapshot();
    whole = false): StationRow =
  ## The receiver station's row of a scan of the one file in `paths` (the File tab) or, with
  ## `whole`, of the folder (the Folder tab), under `rules`.
  var forced = initTable[string, RecordingKind]()
  for p in paths: forced[p.normalizedPath] = rkShotGather
  let jobs = initJobs()
  let sink = QualitySink()
  let join = QualityJoin(rules: rules)
  let note = QualityNote() # `folderScan` keeps only its address: it lives as long as the job
  let work =
    if whole: folderScan(folder, false, "", edits, addr sink[], addr note[], NoiseSettings(),
      forced, join = join)
    else: fileScan(paths[0], "", edits, addr sink[], NoiseSettings(), forced, join = join)
  let id = jobs.submit(qualitySpec(paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the scan did not finish"
  doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error & sink.result.reason
  for r in sink.result.receivers.stations:
    if r.line == Scan.line and r.point == Scan.point: return r
  doAssert false, "no row for the station"

proc batchRun(ask: BatchAsk): BatchSink =
  ## Runs the batch to its end and returns what it said.
  let jobs = initJobs()
  result = BatchSink()
  let id = jobs.submit(outputBatchSpec(ask), outputBatchWork(ask, RecordsAccess(), @[], addr result[]))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  doAssert jobs.info(id).get.state == jsDone and result.result.written == 1,
    jobs.info(id).get.error & " / " & result.result.reason & " / " & $result.result.items

proc main*() =
  var st = initAppState()
  st.apply Command(kind: ckLoadSurvey, paths: @[Land / "land.s", Land / "land.r",
    Land / "land.x"])
  doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 3)

  block theRecordedFold:
    var rules: TraceRules
    doAssert rules.put(killRule(Station, Comp, Second))
    let plain = st.counted(TraceRules(), @[])
    let ruled = st.counted(rules, @[])
    doAssert plain.killed == 0, "a count with no rule killed a trace"
    doAssert ruled.killed == 5, "the rule's kills were not counted: " & $ruled.killed
    doAssert ruled.traces == plain.traces and ruled.binned == plain.binned and
      ruled.counts == plain.counts, "a rule's killed traces are counted in their bins"
    # exactly what the file's own kills of those traces give
    let own = st.counted(TraceRules(), @[96, 192, 288, 384, 480])
    doAssert own.killed == ruled.killed and own.binned == ruled.binned and
      own.counts == ruled.counts, "a rule's kill is not the file's"
    # a rule that kills and a file kill of the same trace: counted once
    let both = st.counted(rules, @[96])
    doAssert both.killed == 5 and both.counts == ruled.counts

  block theKeyDoesNotFollowWhatIsOpen:
    withFixtures fx:
      var other = initAppState()
      other.rememberFilesIn(fx.dir / "config")
      other.apply Command(kind: ckBrowse, paths: @[Land])
      doAssert other.settle(not other.fileList.scanning and other.fileList.folder == Land)
      other.apply ruleCmd()
      let closed = actualInputs(other)
      doAssert closed.rules.len == 1 and closed.files.len > 0
      other.apply Command(kind: ckShowFile, panel: MainPanel, path: Shots)
      doAssert other.settle(other.sessions.len == 1 and other.panel(MainPanel).laidOut)
      let open = actualInputs(other)
      doAssert open.key == closed.key and open.files.mapIt(it.id) == closed.files.mapIt(it.id),
        "the key follows what is open"
      doAssert open.files.allIt(it.kills.len == 0), "a rule's kill was made the file's own"
      other.apply Command(kind: ckTraceRule, ruleLine: Station.line, rulePoint: Station.point,
        ruleIndex: Station.index, ruleComponent: Comp, ruleKind: rkKilled, ruleFrom: Second,
        ruleForget: true)
      doAssert actualInputs(other).key != closed.key, "the key does not name the rules"
      other.shutdown()

  block theQualityScan:
    withFixtures fx:
      let dir = fx.dir / "quality"
      createDir dir
      let (a, b) = (dir / "a.sgd", dir / "b.sgd")
      oneTrace(a, Early)
      oneTrace(b, Early + 100)
      var rules: TraceRules
      doAssert rules.put(killRule(Scan, 1, Early + 50))
      # the File tab: the later file's trace is killed, the earlier one's is not
      doAssert scanned(dir, @[b], rules).killed == 1, "the file tab did not count the rule's kill"
      doAssert scanned(dir, @[b], TraceRules()).killed == 0
      doAssert scanned(dir, @[a], rules).killed == 0
      # the Folder tab: one of the two
      let folder = scanned(dir, @[a, b], rules, whole = true)
      doAssert folder.seen == 2 and folder.killed == 1, "the folder tab: " & $folder
      # the same as the file's own kill of that trace
      var snap = EditsSnapshot()
      var own = FileEdits()
      doAssert own.change(teKilled, [0], true) == 1
      snap.byKey[b] = own
      let asOwn = scanned(dir, @[a, b], TraceRules(), snap, whole = true)
      doAssert asOwn.seen == folder.seen and asOwn.killed == folder.killed and
        asOwn.bad == folder.bad, "a rule's kill is not counted as the file's"

  block theBatchOfFilesNotOpen:
    # A file whose headers name no receiver station, its stations from the survey's X
    # records, written by a batch that opens it with the file's own positions kept: the
    # rules are matched on the joined stations, as the plot of the open file shows them
    withFixtures fx:
      let sps = fx.surveySps()
      var survey = initSurveyGeometry()
      for path in [sps.s, sps.r, sps.x]: survey.addSps(path)
      let inDir = fx.dir / "in"
      createDir inDir
      let rec = inDir / "rec.sgd"
      var w = openSeismicWriter(rec, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 8,
        time: Early))
      for channel in 1 .. 4:
        var k = initTraceKeys()
        (k.record, k.channel, k.intervalUs, k.component, k.sensorType, k.status) =
          (float64(FirstRecord), float64(channel), 2000.0, 1'u8, 1'u8, tsLive)
        var buf = newSeq[float32](8)
        for i in 0 ..< 8: buf[i] = float32(channel * 10 + i + 1)
        w.writeTrace(k, buf)
      doAssert w.close().len == 0
      var raw = openSeismic(rec, keys = true)
      doAssert raw.traceKeys(1).rcvPoint.isNaN, "the header names a station"
      doAssert raw.applySurvey(survey, overwrite = true) > 0
      let joined = raw.traceKeys(1)
      doAssert joined.rcvLine == RcvLine and joined.rcvPoint == FirstRcvPoint + 1 and
        joined.time == Early, $joined
      var rules: TraceRules
      doAssert rules.put(TraceRule(station: StationKey(line: RcvLine, point: FirstRcvPoint + 1,
        index: joined.rcvIndex), component: int(joined.component), kind: rkKilled, on: true,
        fromTime: Early - 10))
      doAssert rules.put(TraceRule(station: StationKey(line: RcvLine, point: FirstRcvPoint + 2,
        index: joined.rcvIndex), component: int(joined.component), kind: rkReversed, on: true,
        fromTime: Early - 10))
      let ask = BatchAsk(root: inDir, items: @[BatchItem(source: rec, relative: "rec.sgd")],
        destRoot: fx.dir / "out", options: OutputOptions(format: ofSegy, applyReversals: true,
        dropKilled: true, writeSessionPositions: false, rules: rules),
        project: BatchProject(survey: addr survey, options: JoinOptions(coordinates: hcReplace)))
      let sink = batchRun(ask)
      let lines = sink.result.items[0].lines
      doAssert "1 killed trace was left out, 1 of them by a project rule." in lines and
        "1 trace had its polarity reversed, 1 of them by a project rule." in lines,
        "the summary does not count the rules' edits: " & $lines
      var back = openSeismic(fx.dir / "out" / "rec.sgy", keys = true)
      doAssert back.len == 3, "the rule-killed trace was written"
      proc samplesOf(f: SeismicFile; t: int): seq[float32] =
        let x = f.readTraces(t .. t)
        for j in 0 ..< x.shape[1]: result.add x[0, j]
      doAssert samplesOf(back, 0) == samplesOf(raw, 0) and
        samplesOf(back, 1) == samplesOf(raw, 2).mapIt(-it) and
        samplesOf(back, 2) == samplesOf(raw, 3), "not as the rules hold on the joined stations"
      doAssert back.traceKeys(0).rcvPoint.isNaN, "the file's own positions were not kept"
      back.close()
      raw.close()
      # the survey still loading: the rules were matched on the file's own stations, said
      var loading = ask
      loading.project = BatchProject(loading: true)
      loading.destRoot = fx.dir / "out-loading"
      let said = batchRun(loading).result.items[0].lines
      doAssert BatchRulesOnOwnStations in said, "the loading survey is not said: " & $said
      loading.destRoot = fx.dir / "out-loading-plain"
      loading.options.rules = TraceRules()
      let plain = batchRun(loading).result.items[0].lines
      doAssert BatchRulesOnOwnStations notin plain, "said with no rule: " & $plain
  st.shutdown()

when isMainModule:
  main()
  echo "ttracerulejobs: done"
