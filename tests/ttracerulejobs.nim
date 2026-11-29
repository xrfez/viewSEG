## Trace rules (`core/tracerules`) read by the jobs that open the files themselves: the
## recorded fold and the Trace quality scan. A rule's kill is found in the job, from the keys
## of the file it opens, so the answer is the same whether or not the file is open in a
## panel; a rule-killed trace is counted as killed, exactly as one the file's own edits kill.
## (The Missing traces scan looks at no edit, a file's or a rule's.)
##
## The station 1001/101 is killed from the second record on (`Second`): five of the 575 traces
## of the sample's shots file. For the scans, two one-trace files of one station, the second
## recorded later than the rule's start.
##
## Seen to fail: with the job's rule kills not added (`ActualInputs.rules` ignored),
## "the rule's kills were not counted" found 0 killed; with the rule kills found only for the
## files open in a panel (the earlier way), "the key follows what is open" failed; with the
## rules left out of `QualityJoin`, "the file tab did not count the rule's kill" found 0.

import std/[os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[edits, foldactual, foldjobs, jobs, qualityjobs, qualityreport,
  recordingkind, settings, state, tracerules, stationindex]
import utils/waiting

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
  discard st.jobs.submit(foldSpec(fkActual), foldWork(want, sink))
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
  let work =
    if whole: folderScan(folder, false, "", edits, sink, QualityNote(), NoiseSettings(),
      forced, join = join)
    else: fileScan(paths[0], "", edits, sink, NoiseSettings(), forced, join = join)
  let id = jobs.submit(qualitySpec(paths), work)
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the scan did not finish"
  doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error & sink.result.reason
  for r in sink.result.receivers.stations:
    if r.line == Scan.line and r.point == Scan.point: return r
  doAssert false, "no row for the station"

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
    doAssert ruled.traces == plain.traces and ruled.binned == plain.binned - 5
    # exactly what the file's own kills of those traces give
    let own = st.counted(TraceRules(), @[96, 192, 288, 384, 480])
    doAssert own.killed == ruled.killed and own.binned == ruled.binned and
      own.counts == ruled.counts, "a rule's kill is not the file's"
    # a rule that kills and a file kill of the same trace: counted once
    let both = st.counted(rules, @[96])
    doAssert both.killed == 5 and both.counts == ruled.counts

  block theKeyDoesNotFollowWhatIsOpen:
    var other = initAppState()
    other.rememberFilesIn(getTempDir() / ("viewseg-rules-config-" & $getCurrentProcessId()))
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
    let dir = getTempDir() / ("viewseg-rules-quality-" & $getCurrentProcessId())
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
    removeDir dir
  st.shutdown()

when isMainModule:
  main()
  echo "ttracerulejobs: done"
