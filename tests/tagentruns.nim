## An agent runs Missing traces, Trace quality and Vibrator QC over a folder of synthetic files
## (`run missing traces`, `run trace quality`, `run vibrator qc`), waits, and reads the rows the
## window shows from the `missing`, `quality` and `vibratorQc` parts of `state`, paged. The run
## is the job a window's Run button starts: the part's rows are the sink the window reads. A
## run waiting behind another job of its lane is stopped by `cancel job` and reads
## "cancelled"; a run while one is going is refused as the window refuses it; below change the
## commands are refused. Running writes no file.
## Seen to fail, each guard removed alone: the refusal while a run goes (`reportdocs.whyNot`'s
## `RunGoingWhy`), "a run while one is going"; the unconfigured refusal (`vibratorRunWhy`),
## "NotConfigured"; `ckRunQuality` at look (`NeedOf`), "below change"; the missing `vibFolder`
## refusal, "NeedVibFolderWhy"; the empty listing's refusal (`judgeListed`), "NoSignatureFiles";
## mixed `noRows` (`qualityRun`), "key not found: note"; `taken`, "key not found: taken";
## `notChecked`, "key not found: notChecked"; `unread`, "key not found: unread";
## `stopAnswered`'s `run.stage = rsCancelled`, state stayed "done"; the held skip of
## "has finished" (`ckCancelJob`), `not early.isError`; listing adopt (`adopt`'s `rsListing`),
## status "Judging the signature files."; the failed-listing adopt, haveList stayed true;
## judging follow (`consider`), status "Ready."; the ended-listing adopt, status "Ready.";
## the side sentence, `"Trace quality: the side with" in doc`; the window's state declared
## without its field defaults (`var ui: VibFolderUi`: job ids 0, so job 0 was polled), status
## "The CSV was written.".

import std/[json, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[analysis, jobs, qualityjobs, qualityreport, reportdocs, reportrun, settings,
  state, vibfolderconf, vibfolderjobs]
import viewSEG/remote/tools
import viewSEG/ui/imgui/vibfolderwindow
import viewSEG/view/[qualitywords, vibfolderwords]
import utils/[fixtures, sigfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc body(answer: string): JsonNode = parseJson(parseJson(answer)["content"][0]["text"].getStr)

proc isError(answer: string): bool = parseJson(answer)["isError"].getBool

proc texts(n: JsonNode): string =
  ## Every string `n` holds, a line each.
  result = ""
  case n.kind
  of JString: result = n.getStr & "\n"
  of JArray:
    for e in n: result.add texts(e)
  of JObject:
    for _, v in n: result.add texts(v)
  else: discard

var gate: Gate

proc held(ctx: JobContext) {.gcsafe.} = gate.waitAt(ctx)

proc command(st: var AppState; c: JsonNode): string =
  var applied = false
  st.runCommand(Frontend(), $c, applied)

proc part(st: var AppState; name: string; ask = newJObject()): JsonNode =
  ## The part `name` of one `state` call, with `ask`'s other arguments.
  ask["parts"] = %*[name]
  st.stateReport(Frontend(), $ask).body[name]

proc runOf(st: var AppState; name: string; ask = newJObject()): JsonNode =
  let p = st.part(name, ask)
  if name == "vibratorQc": p else: p["run"]

proc ended(st: var AppState; name: string): bool =
  st.runOf(name)["state"].getStr notin ["running", "listing"]

proc tree(dir: string): seq[string] =
  for f in walkDirRec(dir): result.add f.relativePath(dir)

proc writeTraceAt(w: var SeismicWriter; record, channel: int; line, point: float64;
    samples: openArray[float32]; srcPoint = 1.0) =
  var k = initTraceKeys()
  k.record = float64(record)
  k.channel = float64(channel)
  k.srcLine = 1
  k.srcPoint = srcPoint
  k.srcIndex = 1
  k.rcvLine = line
  k.rcvPoint = point
  k.rcvIndex = 1
  k.intervalUs = 2000
  k.component = 1
  k.sensorType = 1
  k.status = tsLive
  w.writeTrace(k, samples)

proc zeros(n: int): seq[float32] = newSeq[float32](n)

proc oneTrace(path: string; record: int) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 8, time: 1_700_000_000.0))
  w.writeTraceAt(record, 1, 5, 1, zeros(8))
  doAssert w.close().len == 0, path

proc receiverGather(path: string) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 8, time: 1_700_000_000.0, receiverGather: true))
  let z = zeros(8)
  for shot in 1 .. 3:
    w.writeTraceAt(2, shot, 10, 7, z, srcPoint = float64(shot))
  doAssert w.close().len == 0, path

proc qcTitled(st: AppState; after: int): bool =
  for j in st.jobs.list:
    if int(j.id) > after and j.spec.title == "Vibrator QC": return true
  false

proc runQuality(st: var AppState; folder: string): JsonNode =
  let set = st.command(%*{"kind": "report options", "reportWindow": "quality",
    "reportOptions": {"folder": folder}})
  doAssert not set.isError, set
  let ran = st.command(%*{"kind": "run trace quality"})
  doAssert not ran.isError, ran
  doAssert st.settle(st.ended("quality")), "the trace quality run did not end: " & folder
  st.runOf("quality", %*{"rows": 50})

proc main*() =
  block missingAndQuality:
    withFixtures fx:
      let sps = fx.mapSps()
      let shots = fx.dir / "shots"
      createDir(shots)
      discard fx.mapShotSegd(0, 0, {mdMissing}, name = "shots" / "a.sgd")
      discard fx.mapShotSegd(0, 1, {mdClipped}, name = "shots" / "b.sgd")
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 3)
      let before = tree(fx.dir)
      let unset = st.command(%*{"kind": "run trace quality"})
      doAssert unset.isError and NeedFolderWhy in unset.body.texts, unset
      for window in ["missing", "quality"]:
        let set = st.command(%*{"kind": "report options", "reportWindow": window,
          "reportOptions": {"folder": shots}})
        doAssert not set.isError, set

      # Missing traces: the job is answered; the rows are those of the sink the window reads
      let asked = st.command(%*{"kind": "run missing traces"})
      doAssert not asked.isError, asked
      let job = asked.body["job"].getInt
      doAssert job > 0 and asked.body["run"].getStr == "running", asked
      doAssert st.settle(st.ended("missing")), "the missing traces run did not end"
      let missing = st.runOf("missing", %*{"rows": 50})
      doAssert missing["state"].getStr == "done" and missing["job"].getInt == job, $missing
      doAssert missing["folder"].getStr == shots and missing["side"].getStr == "receivers"
      doAssert missing["columns"] == %*["line", "point", "missing"], $missing["columns"]
      let side = QualitySink(st.folderRun(frMissing).sink).result.missing.shot
      doAssert side.rows.len > 0, "the planted missing receiver was not found"
      doAssert missing["total"].getInt == side.rows.len and missing["rows"].len == side.rows.len
      for i, r in side.rows:
        doAssert missing["rows"][i] == %*[r.line, r.point, r.missing], $missing["rows"][i]
      # all parts: the run's state without rows
      let all = st.stateReport(Frontend(), "{}").body["missing"]["run"]
      doAssert all["state"].getStr == "done" and all["rows"].len == 0, $all

      # Trace quality: one page of one row, then the next
      let quality = st.command(%*{"kind": "run trace quality"})
      doAssert not quality.isError, quality
      doAssert st.settle(st.ended("quality")), "the trace quality run did not end"
      let first = st.runOf("quality", %*{"rows": 1})
      doAssert first["state"].getStr == "done", $first
      let columns = first["columns"].mapIt(it.getStr)
      doAssert columns[0 .. 1] == @["line", "point"] and "clipped" in columns and
        "seen" in columns, $columns
      let report = QualitySink(st.folderRun(frQuality).sink).result.receivers
      doAssert first["total"].getInt == report.stations.len and report.stations.len > 1
      doAssert first["rows"].len == 1 and first["next"].getInt == 1, $first
      let r0 = report.stations[0]
      doAssert first["rows"][0][0] == %r0.line and first["rows"][0][1] == %r0.point
      doAssert first["rows"][0][columns.find("seen")] == %r0.seen
      let second = st.runOf("quality", %*{"rows": 1, "offset": 1})
      doAssert second["rows"][0][1] == %report.stations[1].point, $second
      var clipped = 0
      for s in report.stations: clipped += s.counts[qfClipped]
      doAssert clipped > 0, "the planted clipped trace was not found"
      doAssert tree(fx.dir) == before, "running wrote a file: " & $tree(fx.dir)

      # a run waiting behind another job of its lane: refused again, then cancelled
      gate.close()
      let blocker = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let waiting = st.command(%*{"kind": "run missing traces"})
      doAssert not waiting.isError, waiting
      let again = st.command(%*{"kind": "run missing traces"})
      doAssert again.isError and RunGoingWhy in again.body.texts, again
      let cancel = st.command(%*{"kind": "cancel job", "job": waiting.body["job"].getInt})
      doAssert not cancel.isError, cancel
      gate.open()
      doAssert st.settle(st.ended("missing") and st.jobs.info(blocker).get.state == jsDone)
      doAssert st.runOf("missing")["state"].getStr == "cancelled", $st.runOf("missing")

      # a mix of shot and receiver gathers: the window's note, and no table
      let mixed = fx.dir / "mixed"
      createDir(mixed)
      discard fx.mapShotSegd(0, 0, {}, name = "mixed/shot.sgd")
      receiverGather(mixed / "receiver.sgd")
      let mix = st.runQuality(mixed)
      let mixSink = QualitySink(st.folderRun(frQuality).sink).result
      doAssert mixSink.mixed.len > 0, "the mixed folder was measured"
      doAssert mix["state"].getStr == "done" and mix["note"].getStr == mixSink.mixed, $mix
      doAssert mix["rows"].len == 0 and "side" notin mix and "summary" notin mix, $mix

      # files that failed to open, were left out, or were taken: the window's sentences
      let takenDir = fx.dir / "taken"
      createDir(takenDir)
      discard fx.mapShotSegd(0, 1, {}, name = "taken/shot.sgd")
      oneTrace(takenDir / "untold.sgd", 3)
      writeFile(takenDir / "notes.txt", "not seismic\n")
      let took = st.runQuality(takenDir)
      let tookSink = QualitySink(st.folderRun(frQuality).sink).result
      doAssert tookSink.taken.len > 0 and tookSink.unread.len > 0, $tookSink.unread
      doAssert took["taken"].getStr == tookSink.taken, $took
      doAssert took["unread"].getStr == unreadNote(tookSink.unread), $took
      var sawNotes = false
      for f in took["unreadFiles"]:
        if f["path"].getStr.endsWith("notes.txt"):
          doAssert f["why"].getStr == "not a SEG-Y, SEG-D or SEG-2 file", $f
          sawNotes = true
      doAssert sawNotes, $took["unreadFiles"]

      let leftDir = fx.dir / "left"
      createDir(leftDir)
      oneTrace(leftDir / "only.sgd", 4)
      let left = st.runQuality(leftDir)
      let leftSink = QualitySink(st.folderRun(frQuality).sink).result
      doAssert leftSink.notChecked.len > 0, $leftSink.notChecked
      doAssert left["notChecked"].getStr == notCheckedNote(leftSink.notChecked), $left
      doAssert "taken" notin left, $left

      # below change: refused, and nothing runs
      let serial = st.folderRun(frQuality).serial
      st.agentLevel = alLook
      let low = st.command(%*{"kind": "run trace quality"})
      doAssert low.isError and st.folderRun(frQuality).serial == serial, low

  block vibratorQc:
    withFixtures fx:
      let sigs = fx.dir / "sigs"
      discard datFile(sigs, "one.dat", SynthDat(samples: 6000, fileNumber: 7001))
      discard datFile(sigs, "two.dat", SynthDat(samples: 6000, fileNumber: 7002, vibrator: 13))
      let configDir = fx.dir / "config"
      createDir(configDir)
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(configDir, loadSettings(configDir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let refused = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert refused.isError and NotConfigured in refused.body.texts, refused
      # the configuration: what the user sets in a Vibrator signature window
      let one = sigs / "one.dat"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: one)
      doAssert st.settle(st.sessions.len > 0 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[st.sessions[0].base])
      let w = st.plots.high
      doAssert st.settle(st.plots[w].result.gen > 0 and not st.plots[w].waiting)
      var p = st.plots[w].params
      p.targetPct = 60
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p)
      doAssert st.settle(not st.plots[w].waiting and vibQcConfig(st).configured and
        vibQcConfig(st).blocked.len == 0 and not st.fileList.scanning)
      let before = tree(fx.dir)
      let unnamed = st.command(%*{"kind": "run vibrator qc"})
      doAssert unnamed.isError and NeedVibFolderWhy in unnamed.body.texts, unnamed

      let asked = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not asked.isError, asked
      doAssert asked.body["run"].getStr == "listing" and asked.body["job"].getInt > 0, asked
      doAssert st.settle(st.ended("vibratorQc")), "the vibrator QC run did not end"
      let run = st.runOf("vibratorQc", %*{"rows": 10})
      doAssert run["state"].getStr == "done" and run["listed"].getInt == 2, $run
      let columns = run["columns"].mapIt(it.getStr)
      doAssert columns[0] == "file" and "verdict" in columns and "measures" in columns
      let table = FolderQcSink(st.folderRun(frVibrator).sink).result
      doAssert run["total"].getInt == 2 and table.rows.len == 2, $run
      for i, r in table.rows:
        let row = run["rows"][i]
        doAssert row[0] == %r.path.extractFilename and row[2] == %r.vibrator, $row
        doAssert row[columns.find("sentence")] == %r.sentence, $row
      doAssert tree(fx.dir) == before, "running wrote a file: " & $tree(fx.dir)
      # a folder with no signature file: listed, then failed with the reason
      let empty = fx.dir / "empty"
      createDir(empty)
      doAssert not st.command(%*{"kind": "run vibrator qc", "vibFolder": empty}).isError
      doAssert st.settle(st.ended("vibratorQc")), "the empty run did not end"
      let nothing = st.runOf("vibratorQc")
      doAssert nothing["state"].getStr == "failed" and nothing["why"].getStr == NoSignatureFiles,
        $nothing

      # cancelling the answered id after listing has ended does not leave judging queued
      let again = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not again.isError, again
      let listedId = again.body["job"].getInt
      doAssert waitUntil(st.jobs.info(JobId(listedId)).get.state == jsDone),
        "the listing did not finish"
      let early = st.command(%*{"kind": "cancel job", "job": listedId})
      doAssert not early.isError, early
      doAssert st.settle(st.ended("vibratorQc")), "the cancelled run did not end"
      doAssert st.runOf("vibratorQc")["state"].getStr == "cancelled", $st.runOf("vibratorQc")
      doAssert not st.qcTitled(listedId), "judging was queued after the answered id was cancelled"

      # cancelling it while listing is queued leaves no judging job
      gate.close()
      let holder = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let queued = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not queued.isError, queued
      let queuedId = queued.body["job"].getInt
      let queuedCancel = st.command(%*{"kind": "cancel job", "job": queuedId})
      doAssert not queuedCancel.isError, queuedCancel
      gate.open()
      doAssert st.settle(st.ended("vibratorQc") and st.jobs.info(holder).get.state == jsDone)
      doAssert st.runOf("vibratorQc")["state"].getStr == "cancelled", $st.runOf("vibratorQc")
      doAssert not st.qcTitled(queuedId), "judging was queued after listing was cancelled"

      # the open window adopts a run on a new serial: while it lists, once it judges, and
      # when listing fails, the previous table does not stay
      var ui = VibFolderUi()
      let planted = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not planted.isError, planted
      doAssert st.settle(st.ended("vibratorQc")), "the planted run did not end"
      ui.showAgentRun(st)
      doAssert ui.agentShown.have and ui.agentShown.folder == sigs and
        ui.agentShown.status == vibfolderwords.Ready, $ui.agentShown
      gate.close()
      let blockList = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let showing = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not showing.isError, showing
      let showingId = showing.body["job"].getInt
      ui.showAgentRun(st)
      let during = ui.agentShown
      doAssert during.listing and during.folder == sigs and not during.have and
        during.status == vibfolderwords.Listing, $during
      gate.open()
      doAssert waitUntil(st.jobs.info(blockList).get.state == jsDone and
        st.jobs.info(JobId(showingId)).get.state in {jsRunning, jsDone}),
        "the listing did not start"
      gate.close()
      let behind = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      doAssert waitUntil(st.jobs.info(JobId(showingId)).get.state == jsDone and
        st.jobs.info(behind).get.state == jsRunning), "judging was not held"
      discard st.drainInbox()
      doAssert st.folderRun(frVibrator).stage == rsRunning, $st.folderRun(frVibrator).stage
      ui.showAgentRun(st)
      let judgingShown = ui.agentShown
      doAssert judgingShown.running and not judgingShown.listing and
        judgingShown.status == vibfolderwords.Judging, $judgingShown
      let stopJudging = st.command(%*{"kind": "cancel job", "job": showingId})
      doAssert not stopJudging.isError, stopJudging
      gate.open()
      doAssert st.settle(st.ended("vibratorQc") and st.jobs.info(behind).get.state == jsDone)
      doAssert st.runOf("vibratorQc")["state"].getStr == "cancelled", $st.runOf("vibratorQc")
      let qc = st.folderRun(frVibrator).job
      doAssert qc != NoJob and st.jobs.info(qc).get.state == jsCancelled, $st.jobs.info(qc)
      ui.showAgentRun(st)
      doAssert ui.agentShown.status == vibfolderwords.Stopped, $ui.agentShown
      let gone = fx.dir / "no-such-vib-folder"
      let failed = st.command(%*{"kind": "run vibrator qc", "vibFolder": gone})
      doAssert not failed.isError, failed
      doAssert st.settle(st.ended("vibratorQc")), "the failed listing did not end"
      ui.showAgentRun(st)
      let failedShown = ui.agentShown
      doAssert failedShown.folder == gone and not failedShown.have and
        not failedShown.haveList and failedShown.status == st.folderRun(frVibrator).why and
        st.folderRun(frVibrator).stage == rsFailed, $failedShown
      # listing already finished, then the answered id is cancelled before judging is queued:
      # the open window shows stopped, not a finished list and not the previous table
      let againPlanted = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not againPlanted.isError, againPlanted
      doAssert st.settle(st.ended("vibratorQc")), "the table to replace did not end"
      ui.showAgentRun(st)
      doAssert ui.agentShown.have, $ui.agentShown
      gate.close()
      let holdLate = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let late = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not late.isError, late
      let lateId = late.body["job"].getInt
      ui.showAgentRun(st)
      doAssert ui.agentShown.listing and not ui.agentShown.have, $ui.agentShown
      gate.open()
      doAssert waitUntil(st.jobs.info(holdLate).get.state == jsDone and
        st.jobs.info(JobId(lateId)).get.state == jsDone), "the late listing did not finish"
      let stopLate = st.command(%*{"kind": "cancel job", "job": lateId})
      doAssert not stopLate.isError, stopLate
      ui.showAgentRun(st)
      let lateShown = ui.agentShown
      doAssert lateShown.status == vibfolderwords.Stopped and not lateShown.have and
        not lateShown.haveList and lateShown.folder == sigs, $lateShown
      doAssert st.settle(st.ended("vibratorQc"))

  block qualitySide:
    let doc = readFile(currentSourcePath().parentDir.parentDir / "docs" / "agent-control.md")
    doAssert "Trace quality: the side with" in doc
    doAssert "more traces, named by `side`" in doc
    doAssert "and Trace quality: the side the window shows" notin doc

when isMainModule:
  main()
