## The job counts' shared preview: Missing and Quality asking for one selection share one scan,
## another kind of gather replaces it, a retired scan's late result is never published, and the
## preview goes with its last reader and with the project. Nothing outside the preview's own
## scratch folder is written, and that is empty once the scan is back. A changed trace edit,
## and a kind the user forced, replace the preview: the scan in force is not read again.
## Seen to fail with the join of a request of the same key removed (a second scan), with the
## generation check of a finished job removed (a late result published), with the retire at the
## last reader's close removed, with the retire at a project's leave removed, with a
## cancelled scan left in force, and with the preview key leaving out the edits (the kill is
## not in the scan asked for again), and leaving out the choice for files whose kind cannot be
## told on a file list (a file list applies it as a folder does). Each reader keeps its own
## preview: seen to fail with `fresh` ignored ("a run reads the files again"). With no O file loaded, the
## preview's missing traces mark their receiver side derived from the X records, as the Missing
## traces window does: seen to fail with the combined pass marking them not derived.

import std/[math, options, os, strutils, tables]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[filejobs, jobs, missingjobs, qualityjobs, reportdocs, shotfollowtarget, shotlog,
  state]
import viewSEG/core/app/jobcountsstate
import utils/[fixtures, waiting]

proc writeShot(path: string; time: float64; srcPoint = 99.0; receiverGather = false) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: time))
  for p in 1 .. 4:
    var k = initTraceKeys()
    k.record = float64(if receiverGather: p else: 7)
    k.channel = float64(p)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, (if receiverGather: float64(p) else: srcPoint),
      1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, (if receiverGather: 1.0 else: float64(p)),
      1'i16)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    var data = newSeq[float32](40)
    for i in 0 ..< 40: data[i] = float32(sin(float64(i + p) * 0.7))
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "file was not written: " & path

proc shotTime(path: string): int64 =
  let s = openSession(path)
  queryOfTrace(s.file, 0, s.file.index.keys[0]).timeUs.get

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc files(dir: string): seq[string] =
  for f in walkDirRec(dir): result.add f.relativePath(dir)

proc idle(): JobWork =
  result = proc (ctx: JobContext) {.gcsafe.} = discard

proc main*() =
  withFixtures fx:
    let shot = fx.dir / "shot.sgd"
    let receiver = fx.dir / "receiver.sgd"
    writeShot(shot, 1_700_000_000.0)
    writeShot(receiver, 1_700_000_500.0, receiverGather = true)
    let scratch = fx.dir / "scratch"
    createDir(scratch)
    let written = files(fx.dir)
    let log = ShotView(rows: @[Shot(timeUtcUs: some(shotTime(shot)), sourceLine: 1,
      shotPoint: 99)])
    var roster: seq[StationKey] = @[]
    for p in 1 .. 4: roster.add stationKey(10, float64(p), 0)
    let grid = gridBinning(0, 0, 90, crosslineSpacing = 50, inlineSpacing = 50,
      inlines = 4, crosslines = 4, clockwise = false)
    let inputs = newJobCountInputs(log, false, roster, nil, nil, some(grid), scratch)
    var st = initAppState()

    block both_reports_share_one_scan:
      let quality = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[shot])
      let gen = st.jobCounts.previewGen(jcQuality)
      doAssert quality != nil and st.jobCounts.previewStatus(jcQuality) == psRunning
      let missing = st.requestJobCountPreview(jcMissing, inputs, "inputs 1", @[shot])
      doAssert missing == quality and st.jobCounts.previewGen(jcQuality) == gen,
        "the same selection and inputs must join the scan in force, not start another"
      doAssert st.jobCounts.previewConsumers(jcQuality) == {jcMissing, jcQuality}
      doAssert settle(st, st.jobCounts.previewStatus(jcQuality) == psReady), "the preview did not finish"
      doAssert quality.result.ok and quality.result.jobCounted, quality.result.reason
      doAssert quality.result.jobCountsWhy.len == 0, quality.result.jobCountsWhy
      doAssert quality.result.jobCounts.issues.len == 0 and
        quality.result.jobCounts.fold.bins.len == 0 and
        quality.result.jobCounts.ownedReceivers.len == 0,
        "unshown job rows were kept"
      doAssert quality.result.receivers.stations.len == 4,
        "the station table was dropped: " & $quality.result.receivers.stations.len
      doAssert files(fx.dir) == written,
        "the preview writes nothing but its scratch data, gone with the scan: " & $files(fx.dir)

    block the_other_kind_replaces_it:
      let before = st.jobCounts.previewGen(jcQuality)
      let other = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[receiver])
      doAssert st.jobCounts.previewGen(jcQuality) > before and other != nil
      doAssert st.jobCounts.previewConsumers(jcQuality) == {jcQuality},
        "a new selection is the asking report's alone"
      doAssert st.jobCounts.previewStatus(jcMissing) == psReady and
        st.jobCounts.previewGen(jcMissing) == before,
        "a report that moves to another selection leaves the other report's preview"
      doAssert settle(st, st.jobCounts.previewStatus(jcQuality) == psReady)
      doAssert other.result.ok and other.result.jobCounted, other.result.reason
      doAssert files(fx.dir) == written

    block the_last_reader_and_the_project_retire_it:
      discard st.requestJobCountPreview(jcMissing, inputs, "inputs 1", @[receiver])
      doAssert st.jobCounts.previewConsumers(jcQuality) == {jcMissing, jcQuality}
      st.closeJobCounts(jcMissing)
      doAssert st.jobCounts.previewStatus(jcQuality) == psReady, "another report still reads it"
      st.closeJobCounts(jcQuality)
      doAssert st.jobCounts.previewStatus(jcQuality) == psNone and st.jobCounts.previewSink(
          jcQuality) == nil,
        "the last reader's close must retire the preview"

    block a_run_reads_afresh_but_joins_a_scan_under_way:
      discard st.requestJobCountPreview(jcMissingFolder, inputs, "inputs 1", @[shot],
        fresh = true)
      let gen = st.jobCounts.previewGen(jcMissingFolder)
      discard st.requestJobCountPreview(jcQualityFolder, inputs, "inputs 1", @[shot],
        fresh = true)
      doAssert st.jobCounts.previewGen(jcQualityFolder) == gen, "a running scan is joined"
      doAssert settle(st, st.jobCounts.previewStatus(jcMissingFolder) == psReady)
      discard st.requestJobCountPreview(jcQualityFolder, inputs, "inputs 1", @[shot],
        fresh = true)
      doAssert st.jobCounts.previewGen(jcQualityFolder) > gen, "a run reads the files again"
      st.closeJobCounts(jcMissingFolder)
      st.closeJobCounts(jcQualityFolder)

    block a_changed_edit_is_not_the_scan_in_force:
      let first = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[shot])
      doAssert settle(st, st.jobCounts.previewStatus(jcQuality) == psReady and first.result.ok),
        "the preview did not finish"
      doAssert first.result.receivers.totals.killed == 0, $first.result.receivers.totals
      let before = st.jobCounts.previewGen(jcQuality)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: shot)
      doAssert settle(st, st.sessions.len >= 1 and st.panel(MainPanel).laidOut and
        not st.editsChecking(shot)), "the file was not shown"
      var base = -1
      for s in st.sessions:
        if s.path == shot: base = s.base
      doAssert base >= 0, "the shot was not opened"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base], on: true)
      doAssert st.traceEdits(base) == {teKilled}, "the kill was not taken"
      let again = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[shot])
      doAssert st.jobCounts.previewGen(jcQuality) > before and again != first,
        "a changed edit must not reuse the preview"
      doAssert settle(st, st.jobCounts.previewStatus(jcQuality) == psReady and again.result.ok),
        again.result.reason
      doAssert again.result.receivers.totals.killed == 1, $again.result.receivers.totals
      let forcedBefore = st.jobCounts.previewGen(jcQuality)
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "continuous")
      doAssert st.forcedKinds.len == 1, "the forced kind was not taken"
      let forced = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[shot])
      doAssert st.jobCounts.previewGen(jcQuality) > forcedBefore and forced != again,
        "a changed forced kind must not reuse the preview"
      let untoldBefore = st.jobCounts.previewGen(jcQuality)
      var settings = st.settings
      settings.quality.untold = if settings.quality.untold == ukShot: ukReceiver else: ukShot
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.settings.quality.untold == settings.quality.untold, "the choice was not taken"
      let untold = st.requestJobCountPreview(jcQuality, inputs, "inputs 1", @[shot])
      doAssert st.jobCounts.previewGen(jcQuality) > untoldBefore and untold != forced,
        "a file list takes untold files as the choice says: a changed choice is another preview"
      st.closeJobCounts(jcQuality)

  block derived_o_records_are_marked_as_the_missing_window_marks_them:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
      doAssert settle(st, st.jobs.active.len == 0 and st.survey.layers.len >= 3)
      let gather = fx.mapReceiverSegy(1, 4)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: gather)
      doAssert settle(st, st.sessions.len > 0 and st.jobs.active.len == 0 and
        not st.derivedReceivers.isNil), "the O records were not derived"
      doAssert st.survey.listedLayer(rdReceiver) < 0, "no O file is loaded"
      let inputs = newJobCountInputs(ShotView(), false, @[], nil, nil)
      let preview = st.requestJobCountPreview(jcMissing, inputs, "inputs", @[gather])
      doAssert settle(st, st.jobCounts.previewStatus(jcMissing) == psReady), "the preview did not finish"
      doAssert preview.result.ok and preview.result.missingCounted, preview.result.reason
      let counted = preview.result.missing
      doAssert counted.ok, counted.reason
      # what the Missing traces window asks for: the X file, the derived O records, derived
      let x = st.survey.layers[st.relationsLayer].relations
      let alone = MissingSink()
      let id = st.jobs.submit(missingSpec("", @[gather]), scanMissing("", @[gather], addr x[],
        alone, "", st.forcedKinds, addr st.derivedReceivers[], true))
      doAssert waitUntil(st.jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert alone.result.ok, alone.result.reason
      doAssert counted.receiver.stats.derived and
        $counted.receiver == $alone.result.receiver and $counted.shot == $alone.result.shot,
        "the preview's missing figures and notes must be the window's: " &
          $counted.receiver.stats & " vs " & $alone.result.receiver.stats
      st.closeJobCounts(jcMissing)

  block a_late_result_is_not_published:
    let jobs = initJobs()
    var j = JobCountsState()
    proc ask(consumer: JobCountConsumer; key: string): JobId =
      j.requestPreview(jobs, consumer, JobCountRequest(key: key, spec: JobSpec(title: key),
        work: idle(), sink: RootRef()))
    let first = ask(jcQuality, "a")
    let second = ask(jcQuality, "b") # its only reader moves on: "a" is retired
    doAssert first != NoJob and second != NoJob and first != second
    discard j.ended(JobInfo(id: first, state: jsDone), jobs)
    doAssert j.previewStatus(jcQuality) == psRunning and j.previewJob(jcQuality) == second,
      "a replaced scan's result must not be published"
    discard j.ended(JobInfo(id: second, state: jsCancelled), jobs)
    doAssert j.previewStatus(jcQuality) == psNone, "a cancelled scan must retire its preview"
    let third = ask(jcQuality, "c")
    discard j.ended(JobInfo(id: third, state: jsDone), jobs)
    doAssert j.previewStatus(jcQuality) == psReady
    j.leavePreview(jobs)
    doAssert j.previewStatus(jcQuality) == psNone and j.previewConsumers(jcQuality) == {},
      "leaving the project must retire the preview"
  echo "tjobcountpreview: ok"

when isMainModule:
  main()
