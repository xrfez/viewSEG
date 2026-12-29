## An agent runs Missing traces, Trace quality and Vibrator QC over a folder of synthetic files
## (`run missing traces`, `run trace quality`, `run vibrator qc`), waits, and reads the rows the
## window shows from the `missing`, `quality` and `vibratorQc` parts of `state`, paged. The run
## is the job a window's Run button starts: the part's rows are the sink the window reads. A
## run waiting behind another job of its lane is stopped by `cancel job` and reads
## "cancelled"; a run while one is going is refused as the window refuses it; below change the
## commands are refused. Running writes no file. An open Vibrator QC window follows such a run
## from its listing to its end, until the user picks a folder or files there: the pick is kept.
## Seen to fail, each guard removed alone: the refusal while a run goes (`reportdocs.whyNot`'s
## `RunGoingWhy`), "a run while one is going"; the unconfigured refusal (`vibratorRunWhy`),
## "Set a QC limit"; `ckRunQuality` at look (`NeedOf`), "below change"; the missing
## `vibFolder`
## refusal, "NeedVibFolderWhy"; the empty listing's refusal (`judgeListed`), "NoSignatureFiles";
## mixed `noRows` (`qualityRun`), "key not found: note"; `taken`, "key not found: taken";
## `notChecked`, "key not found: notChecked"; `unread`, "key not found: unread";
## `stopAnswered`'s `run.stage = rsCancelled`, state stayed "done"; the held skip of
## "has finished" (`ckCancelJob`), `not early.isError`; listing adopt (`adopt`'s `rsListing`),
## status "Judging the signature files."; the failed-listing adopt, haveList stayed true;
## judging follow (`consider`), status "Ready."; the ended-listing adopt, status "Ready.";
## the side sentence, `"Trace quality: every station of the" in doc`; the traces left out not
## counted for the side (`mainSide`), `run["side"]` was "receivers"; the window's state declared
## without its field defaults (`var ui: VibFolderUi`: job ids 0, so job 0 was polled), status
## "The CSV was written.". The Vibrator QC window's rule for following a run, each part removed
## alone: with the old guess that a listing of the window's is the run's, the user's folder
## after a failed run went back to the run's ("after a failed run", "after a stopped run");
## a pick not ending the following (`choose`), or a run shown again while not followed
## (`consider`), "a pick while a run lists"; no second look when the stage moved, or `adopt`
## not saying it follows, the judging status stayed "Ready."; `adopt` not noting the stage
## shown, the late stop stayed "Ready."; the wait for a job still stopping (`settled`),
## "the end was shown while the job was still stopping". On the window as it was, also
## "a pick while a run judges" and "a listing refused after it ended" (status "Ready.").
## A Vibrator QC run's files are compared once every save is written (`filesOf`): the set-up's
## settings are saved `SaveDelay` after they change, so a run slowed past it saw
## config/settings.nif appear. Without the flush before the run, "running wrote a file"
## (config/settings.nif), every time. The run's comparison uses complete snapshots; a layout
## save queued after it has a separate flushed snapshot (`ckLayout`): with `tree` instead of
## `filesOf` there, "a pending layout save escaped the final flush".
## With the limit direction saying "change one", "the agent's direction omits the verdict limits".

## Without the comparison to the current minimum the old summary survived a limit change.
## The old RMS wording fails the named run summary explanation check.
## Without SNR in the run summary, the unchecked scan lost its reason and null counts.
## With the minimum as the only comparison, changing the folder, subfolders, unknown kind,
## forced kind, station moves or exclusion radius served the earlier reading.
## With the project revision as the memo key, lowering agent access served the scan
## that used the dropped temporary station move.
## With a constant join revision outside projects, a second scan skipped the moved receiver.
## Without memo reuse, every read compared the moves again at the same revision.
## With the worker's state sent directly to the jobs part, the quality job read as done
## before the completion message was available.

import std/[algorithm, assertions, json, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[analysis, jobs, qualityjobs, qualityreport, reportdocs, reportrun, settings,
  state, stationmoves, vibfolderconf, vibfolderjobs]
from viewSEG/core/flows/records import listsEditProblem
from viewSEG/core/missingreport import ssReceivers
import viewSEG/remote/tools
import viewSEG/ui/imgui/vibfolderwindow
import viewSEG/view/[qualitywords, vibfolderwords]
import utils/[fixtures, kindfiles, noisefiles, sigfiles, waiting]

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

var stubborn: Gate

proc deaf(ctx: JobContext) {.gcsafe.} =
  ## A job that takes its time to stop: it hears a cancel only once `stubborn` opens (or
  ## after two minutes, so a failing test ends).
  for _ in 0 ..< 120_000:
    if stubborn.isOpen: break
    sleep 1
  ctx.checkCancelled()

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

proc filesOf(st: var AppState; dir: string): seq[string] =
  ## `tree(dir)` once every save `st` has due or waiting is written (`flushFiles`): a change
  ## is saved `SaveDelay` after it, which a slow run would otherwise see land.
  st.flushFiles()
  result = tree(dir)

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

proc frame(ui: var VibFolderUi; st: var AppState) =
  ## A frame of the program: the inbox is read, then the window looks at the run.
  discard st.drainInbox()
  ui.showAgentRun(st)

proc heldJudging(st: var AppState; folder: string): JobId =
  ## An agent's Vibrator QC run of `folder` whose listing has ended and whose judging waits
  ## behind the job returned, which waits at `gate`.
  gate.close()
  let first = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
  let asked = st.command(%*{"kind": "run vibrator qc", "vibFolder": folder})
  doAssert not asked.isError, asked
  let listing = JobId(asked.body["job"].getInt)
  gate.open()
  doAssert waitUntil(st.jobs.info(first).get.state == jsDone and
    st.jobs.info(listing).get.state in {jsRunning, jsDone}), "the listing did not start"
  gate.close()
  result = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
  doAssert waitUntil(st.jobs.info(listing).get.state == jsDone and
    st.jobs.info(result).get.state == jsRunning), "judging was not held"
  discard st.drainInbox()
  doAssert st.folderRun(frVibrator).stage == rsRunning, $st.folderRun(frVibrator).stage

proc runQuality(st: var AppState; folder: string): JsonNode =
  let set = st.command(%*{"kind": "report options", "reportWindow": "quality",
    "reportOptions": {"folder": folder}})
  doAssert not set.isError, set
  let ran = st.command(%*{"kind": "run trace quality"})
  doAssert not ran.isError, ran
  doAssert st.settle(st.ended("quality")), "the trace quality run did not end: " & folder
  st.runOf("quality", %*{"rows": 50})

proc main*() =
  block movedWithoutProject:
    withFixtures fx:
      let folder = fx.dir / "moves"
      createDir(folder)
      discard fx.mapShotSegd(0, 0, name = "moves/shot.sgd")
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckNoiseOptions,
        noiseOptions: NoiseOptions(choice: nocRadius, radius: 300))
      let first = st.runQuality(folder)
      let original = st.folderRun(frQuality)
      let tested = first["columns"].elems.find(%"noisyTested")
      doAssert tested >= 0 and first["rows"][0][tested].getInt == 0
      doAssert not st.inProject and st.qualityFolderMatches(original)
      st.apply Command(kind: ckStationMove, moveLine: 100, movePoint: 101, moveIndex: 1,
        moveX: 200, moveY: 400)
      doAssert st.stationMoves.len == 1
      let second = st.runQuality(folder)
      doAssert not st.qualityFolderMatches(original)
      doAssert second["rows"].elems.anyIt(it[0].getFloat == 100 and it[1].getFloat == 101 and
        it[tested].getInt == 1), "the second scan skipped the moved receiver"
      doAssert st.qualityJoin.moves == st.stationMoves
      doAssert st.qualityFolderMatches(st.folderRun(frQuality))
  block droppedStationMove:
    withFixtures fx:
      let folder = fx.dir / "moves"
      let project = fx.dir / "project"
      createDir(folder)
      discard fx.mapShotSegd(0, 0, name = "moves/shot.sgd")
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: project)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
        st.listsEditProblem.len == 0)
      st.apply Command(kind: ckNoiseOptions,
        noiseOptions: NoiseOptions(choice: nocRadius, radius: 300))
      let set = st.command(%*{"kind": "report options", "reportWindow": "quality",
        "reportOptions": {"folder": folder}})
      doAssert not set.isError, set
      st.useLiveAgentLevel(alChange)
      st.apply Command(kind: ckStationMove, origin: coAgent, moveLine: 100, movePoint: 101,
        moveIndex: 1, moveX: 200, moveY: 400)
      let moves = st.stationMoves
      doAssert moves.len == 1
      let ran = st.command(%*{"kind": "run trace quality"})
      doAssert not ran.isError, ran
      doAssert st.settle(st.ended("quality"))
      let scanned = st.runOf("quality", %*{"rows": 50})
      let noisyTested = scanned["columns"].elems.find(%"noisyTested")
      doAssert noisyTested >= 0 and scanned["rows"].elems.anyIt(
        it[0].getFloat == 100 and it[1].getFloat == 101 and it[noisyTested].getInt == 1),
        "the scan must test the moved receiver: " & $scanned["rows"][0]
      let run = st.folderRun(frQuality)
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 7)
      st.apply Command(kind: ckQcLimits, qcClearSnr: true)
      doAssert st.qualityFolderMatches(run)
      st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert st.stationMoves.len == 0
      let old = st.runOf("quality", %*{"rows": 1})
      let windowMatches = st.qualityFolderMatches(run)
      doAssert not windowMatches and old{"note"}.getStr == InputsChanged and
        not old.hasKey("summary") and old["rows"].len == 0,
        "dropping a temporary move must withhold both readers"
      st.useLiveAgentLevel(alChange)
      let again = st.command(%*{"kind": "run trace quality"})
      doAssert not again.isError, again
      doAssert st.settle(st.ended("quality"))
      let restored = st.runOf("quality", %*{"rows": 1})
      doAssert restored["rows"][0][noisyTested].getInt == 0,
        "a new scan must use the stored position"

      st.useLiveAgentLevel(alKeep)
      st.setStationMoves(moves, coWindow)
      doAssert not st.qualityFolderMatches(st.folderRun(frQuality)) and
        st.runOf("quality", %*{"rows": 1}){"note"}.getStr == InputsChanged,
        "replacing the list must withhold the scan"
      doAssert st.runQuality(folder).hasKey("summary")
      let keptRun = st.folderRun(frQuality)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert not st.qualityFolderMatches(keptRun) and
        st.runOf("quality", %*{"rows": 1}){"note"}.getStr == InputsChanged,
        "closing the project must withhold the scan"
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.inProject and st.stationMoves == moves and st.jobs.active.len == 0),
        "reopening must load the stored moves"
      doAssert not st.qualityFolderMatches(keptRun) and
        st.runOf("quality", %*{"rows": 1}){"note"}.getStr == InputsChanged,
        "reopening the project must withhold its earlier scan"
      let reopened = st.runQuality(folder)
      doAssert reopened["rows"][0][noisyTested].getInt == 1,
        "a new scan after reopening must use the stored move"

  block measuredSnr:
    withFixtures fx:
      let folder = fx.dir / "snr"
      createDir(folder)
      let shot = fx.noisyShot("snr/shot.sgy")
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(st.fileList.entries.anyIt(it.path == shot) and
        st.checkingWords(shot).len == 0), "the shot must be listed before forcing its kind"
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "shot")
      doAssert st.treatOf(shot).kind.isSome
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100)
      let run = st.runQuality(folder)
      let summary = run["summary"]
      let columns = run["columns"].mapIt(it.getStr)
      doAssert summary["minSnrDb"].getFloat == -100 and summary["snrTested"].getInt > 0 and
        summary["lowSnr"] == %0, "measured zero"
      for key in ["snrTested", "lowSnr"]:
        doAssert run["rows"][0][columns.find(key)] == summary[key], key
      proc stale(st: var AppState) =
        let old = st.runOf("quality", %*{"rows": 1})
        doAssert old{"note"}.getStr == "Minimum SNR changed. Run again." and
          old["rows"].len == 0 and not old.hasKey("summary"), "stale read"
      for minimum in [100.0, 8.0]:
        st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: minimum)
        st.stale()
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: -100)
      let back = st.runOf("quality", %*{"rows": 1})
      doAssert not back.hasKey("note") and back["summary"]["minSnrDb"].getFloat == -100 and
        back["rows"].len == 1, "the limit set back to the scan's serves the report"
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 6)
      st.apply Command(kind: ckQcLimits, qcClearSnr: true)
      st.stale()
      let unchecked = st.runQuality(folder)
      doAssert unchecked["summary"]["snrTested"].kind == JNull
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 0)
      st.stale()
      st.apply Command(kind: ckQcLimits, qcClearSnr: true)

      var otherInputs: seq[string] = @[]
      proc checkOtherInputs(st: var AppState; input: string) =
        let old = st.runOf("quality", %*{"rows": 1})
        if old.hasKey("summary") or old["rows"].len > 0:
          otherInputs.add input & " served the earlier reading"

      let settings = st.settings
      var changed = settings
      changed.quality.folder = fx.dir
      st.apply Command(kind: ckSettings, settings: changed)
      st.checkOtherInputs("another folder")
      changed = settings
      changed.quality.subfolders = not settings.quality.subfolders
      st.apply Command(kind: ckSettings, settings: changed)
      st.checkOtherInputs("changed subfolders")
      changed = settings
      changed.quality.untold = ukReceiver
      st.apply Command(kind: ckSettings, settings: changed)
      st.checkOtherInputs("changed unknown kind")
      st.apply Command(kind: ckSettings, settings: settings)
      let forcedShot = st.treatOf(shot).kind
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "continuous")
      doAssert st.treatOf(shot).kind != forcedShot, "the forced kind must change"
      st.checkOtherInputs("changed forced kind")
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "shot")
      st.apply Command(kind: ckStationMove, moveLine: 1, movePoint: 1, moveX: 200, moveY: 400)
      st.checkOtherInputs("changed station moves")
      block movesComparedOnce:
        let run = st.folderRun(frQuality)
        let before = run.movesCompared
        doAssert st.undoKeptEdit()
        for _ in 0 ..< 50:
          doAssert st.qualityFolderMatches(run), "undo must restore the scan's moves"
          doAssert st.runOf("quality", %*{"rows": 1}).hasKey("summary")
        doAssert run.movesCompared - before == 1, "the station moves were compared " &
          $(run.movesCompared - before) & " times for one revision"
        st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 7)
        st.stale()
        doAssert run.movesCompared == before + 1, "Minimum SNR must not recompare the moves"
        st.apply Command(kind: ckQcLimits, qcClearSnr: true)
        doAssert st.redoKeptEdit()
        st.checkOtherInputs("redone station move")
        doAssert st.undoKeptEdit()
      st.apply Command(kind: ckNoiseOptions, origin: coAgent,
        noiseOptions: NoiseOptions(choice: nocRadius, radius: 2000))
      st.checkOtherInputs("changed exclusion radius")
      doAssert otherInputs.len == 0, otherInputs.join("\n")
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
      proc jobState(id: int): string =
        result = ""
        for row in st.part("jobs"):
          if row["id"].getInt == id: return row["state"].getStr
      gate.close()
      defer: gate.open()
      discard st.jobs.submit(JobSpec(title: "Hold", lane: jlBackground, auto: true), held)
      let quality = st.command(%*{"kind": "run trace quality"})
      doAssert not quality.isError, quality
      let qualityId = quality.body["job"].getInt
      doAssert jobState(qualityId) == "queued", "a queued quality job must read as queued"
      gate.open()
      doAssert waitUntil(st.jobs.info(JobId(qualityId)).get.state == jsDone),
        "the quality worker did not finish"
      doAssert jobState(qualityId) == "running", "the quality job read as done before its message"
      doAssert jobState(job) == "done", "another finished job read as running"
      doAssert st.runOf("quality")["state"].getStr == "running"
      doAssert "a job's end, to be taken in" in st.busy(Frontend())
      const Done = "Trace quality in shots is done."
      doAssert Done notin st.part("messages").texts
      discard st.drainInbox()
      let first = st.runOf("quality", %*{"rows": 1})
      doAssert first["state"].getStr == "done", $first
      doAssert jobState(qualityId) == "done", "the quality job still reads as running"
      doAssert Done in st.part("messages").texts, "the quality run ended without its message"
      let columns = first["columns"].mapIt(it.getStr)
      doAssert columns[0 .. 1] == @["line", "point"] and "clipped" in columns and
        "seen" in columns, $columns
      let summary = first["summary"]
      doAssert summary{"snrNote"}.getStr ==
        "Low SNR not checked. Set Minimum SNR (dB) " &
        "in Project > Project settings... > QC limits.", "unchecked SNR"
      for key in ["snrTested", "lowSnr"]:
        doAssert summary[key].kind == JNull and first["rows"][0][columns.find(key)].kind == JNull,
          "null SNR"
      doAssert summary["minSnrDb"].kind == JNull
      let noisy = summary{"noisyNote"}.getStr
      doAssert noisy == QualitySink(st.folderRun(frQuality).sink).result.receivers.totals
        .noisyNote(ssReceivers) and noisy.startsWith("Noisy: louder"), noisy
      let report = QualitySink(st.folderRun(frQuality).sink).result.receivers
      doAssert first["total"].getInt == report.stations.len and report.stations.len > 1
      doAssert first["rows"].len == 1 and first["next"].getInt == 1, $first
      let r0 = report.stations[0]
      doAssert first["rows"][0][0] == %r0.line and first["rows"][0][1] == %r0.point
      doAssert first["rows"][0][columns.find("seen")] == %r0.seen
      let second = st.runOf("quality", %*{"rows": 1, "offset": 1})
      doAssert second["rows"][0][1] == %report.stations[1].point, $second
      block sideAllLeftOut:
        # the side given has more traces with those left out counted, so its note says why
        let sink = QualitySink(st.folderRun(frQuality).sink)
        let kept = sink.result.sources.totals
        sink.result.sources.totals = Totals(outside: 1_000_000)
        let run = st.runOf("quality", %*{"rows": 1})
        doAssert run["side"].getStr == "sources", $run["side"]
        doAssert "outside the template" in run["summary"]["noisyNote"].getStr, $run["summary"]
        sink.result.sources.totals = kept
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

      # stacked files alone: both reports say how many were left out and why, and no more
      let stackDir = fx.dir / "stacks"
      createDir(stackDir)
      writeStackedSegy(stackDir / "stack.sgy")
      const LeftOut = "1 stacked file was left out: a stacked section has no source or receiver."
      let stacks = st.runQuality(stackDir)
      doAssert stacks["notChecked"].getStr == LeftOut, $stacks
      let set = st.command(%*{"kind": "report options", "reportWindow": "missing",
        "reportOptions": {"folder": stackDir}})
      doAssert not set.isError, set
      let ran = st.command(%*{"kind": "run missing traces"})
      doAssert not ran.isError, ran
      doAssert st.settle(st.ended("missing")), "the missing traces run did not end"
      let gone = st.runOf("missing", %*{"rows": 50})
      doAssert gone["notChecked"].getStr == LeftOut, $gone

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
      doAssert refused.isError and "Set a QC limit" in refused.body.texts and
        "Limits..." in refused.body.texts and
        "Average phase or another of the first six limits." in refused.body.texts,
        "the agent's direction omits the verdict limits: " & $refused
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
      let before = st.filesOf(fx.dir)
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
      doAssert "Set from this sweep" in run["rows"][0][columns.find("sentence")].getStr,
        $run["rows"][0]
      for i, r in table.rows:
        let row = run["rows"][i]
        doAssert row[0] == %r.path.extractFilename and row[2] == %r.vibrator, $row
        doAssert row[columns.find("sentence")] == %vibfolderwords.sentenceOf(r), $row
      let afterRun = st.filesOf(fx.dir)
      var wrote = afterRun
      var had = before
      wrote.sort()
      had.sort()
      doAssert wrote == had, "running wrote a file: " & $afterRun

      # a layout save still waiting is not on disk until this separate flush writes it
      let layoutPath = fx.dir / "job" / "layout.nif"
      if fileExists(layoutPath): removeFile(layoutPath)
      st.apply Command(kind: ckLayout, arrangement: "[Window][Probe]\n")
      let afterLayout = st.filesOf(fx.dir)
      doAssert "job" / "layout.nif" in afterLayout,
        "a pending layout save escaped the final flush: " & $afterLayout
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

      # after a run that failed while listing, a folder the user picks is listed and kept
      var win = VibFolderUi()
      win.frame(st)
      doAssert win.agentShown.folder == sigs, $win.agentShown
      doAssert not st.command(%*{"kind": "run vibrator qc", "vibFolder": gone}).isError
      doAssert st.settle(st.ended("vibratorQc")), "the failed listing did not end"
      win.frame(st)
      doAssert win.agentShown.folder == gone and
        win.agentShown.status == st.folderRun(frVibrator).why, $win.agentShown
      win.setFolder(sigs)
      win.frame(st)
      win.frame(st)
      doAssert waitUntil((win.frame(st); not win.agentShown.listing)), "the list was not made"
      let afterFailed = win.agentShown
      doAssert afterFailed.folder == sigs and afterFailed.haveList and
        afterFailed.status == vibfolderwords.Ready, "after a failed run: " & $afterFailed
      # ... and after a run cancelled while listing, the subfolders tick lists again
      gate.close()
      let holdStopped = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let stopped = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not stopped.isError, stopped
      doAssert not st.command(%*{"kind": "cancel job", "job": stopped.body["job"].getInt}).isError
      gate.open()
      doAssert st.settle(st.ended("vibratorQc") and st.jobs.info(holdStopped).get.state == jsDone)
      win.frame(st)
      doAssert win.agentShown.status == vibfolderwords.Stopped and not win.agentShown.haveList,
        $win.agentShown
      win.setSubfolders(true)
      win.frame(st)
      win.frame(st)
      doAssert waitUntil((win.frame(st); not win.agentShown.listing)), "the list was not made"
      let afterStopped = win.agentShown
      doAssert afterStopped.folder == sigs and afterStopped.haveList and
        afterStopped.status == vibfolderwords.Ready, "after a stopped run: " & $afterStopped

      # a folder picked while an agent's run lists is kept, and stops that run
      let mine = fx.dir / "mine"
      discard datFile(mine, "mine.dat", SynthDat(samples: 6000, fileNumber: 7003))
      gate.close()
      let holdPick = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let listed = st.command(%*{"kind": "run vibrator qc", "vibFolder": sigs})
      doAssert not listed.isError, listed
      win.frame(st)
      doAssert win.agentShown.listing and win.agentShown.folder == sigs, $win.agentShown
      win.setFolder(mine)
      win.frame(st)
      doAssert waitUntil((win.frame(st); st.folderRun(frVibrator).stage == rsCancelled)),
        "the pick did not stop the run that was listing: " & $st.folderRun(frVibrator).stage
      doAssert win.agentShown.folder == mine and win.agentShown.listing,
        "a pick while a run lists: " & $win.agentShown
      gate.open()
      doAssert waitUntil((win.frame(st); not win.agentShown.listing)), "the pick was not listed"
      doAssert st.settle(st.jobs.info(holdPick).get.state == jsDone)
      let picked = win.agentShown
      doAssert picked.folder == mine and picked.haveList and
        picked.status == vibfolderwords.Ready, "a pick while a run lists: " & $picked
      doAssert not st.qcTitled(listed.body["job"].getInt), "the stopped run judged"

      # files picked while an agent's run judges are kept, and stop that run
      let judged = st.heldJudging(sigs)
      win.frame(st)
      doAssert win.agentShown.running and win.agentShown.folder == sigs, $win.agentShown
      win.setFiles(@[sigs / "one.dat"])
      win.frame(st)
      doAssert win.agentShown.folder.len == 0 and win.agentShown.listing and
        not win.agentShown.running, "a pick while a run judges: " & $win.agentShown
      doAssert waitUntil((win.frame(st); st.folderRun(frVibrator).stage == rsCancelled)),
        "the pick did not stop the run that was judging: " & $st.folderRun(frVibrator).stage
      gate.open()
      doAssert waitUntil((win.frame(st); not win.agentShown.listing)), "the files were not listed"
      doAssert st.settle(st.jobs.info(judged).get.state == jsDone)
      win.frame(st)
      let files = win.agentShown
      doAssert files.folder.len == 0 and files.haveList and not files.have and
        files.status == vibfolderwords.Ready, "a pick while a run judges: " & $files

      # a listing that ends after the frame's inbox was read, and is then refused: the
      # window's own look at the job says "Ready.", the run's reason replaces it
      gate.close()
      let holdEmpty = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground), held)
      let nothingListed = st.command(%*{"kind": "run vibrator qc", "vibFolder": empty})
      doAssert not nothingListed.isError, nothingListed
      win.frame(st)
      doAssert win.agentShown.listing and win.agentShown.folder == empty, $win.agentShown
      gate.open()
      doAssert waitUntil(st.jobs.info(holdEmpty).get.state == jsDone and
        st.jobs.info(JobId(nothingListed.body["job"].getInt)).get.state == jsDone),
        "the empty listing did not finish"
      win.showAgentRun(st)
      doAssert win.agentShown.status == vibfolderwords.Ready, $win.agentShown
      win.frame(st)
      let refusedShown = win.agentShown
      doAssert st.folderRun(frVibrator).stage == rsFailed and
        refusedShown.status == NoSignatureFiles and not refusedShown.haveList and
        refusedShown.folder == empty, "a listing refused after it ended: " & $refusedShown

      # a run stopped through the id its command answered reads cancelled at once, while its
      # judging job is still stopping: the window shows the end only when that job has ended
      # (the job fills the table as it ends)
      let listedFirst = st.jobs.submit(JobSpec(title: "listed", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} = discard)
      doAssert st.settle(st.jobs.info(listedFirst).get.state == jsDone)
      stubborn.close()
      let slow = st.jobs.submit(JobSpec(title: "judge", lane: jlBackground), deaf)
      st.reportRunsOf.listing(frVibrator, listedFirst, sigs, false, FolderListSink())
      st.reportRunsOf.judging(frVibrator, slow, FolderQcSink())
      doAssert waitUntil(st.jobs.info(slow).get.state == jsRunning), "the slow job did not start"
      win.frame(st)
      doAssert win.agentShown.running and win.agentShown.folder == sigs, $win.agentShown
      let stopSlow = st.command(%*{"kind": "cancel job", "job": int(listedFirst)})
      doAssert not stopSlow.isError, stopSlow
      doAssert st.folderRun(frVibrator).stage == rsCancelled and
        st.jobs.info(slow).get.state == jsRunning, $st.folderRun(frVibrator).stage
      win.frame(st)
      doAssert win.agentShown.running and win.agentShown.status != vibfolderwords.Stopped,
        "the end was shown while the job was still stopping: " & $win.agentShown
      stubborn.open()
      doAssert waitUntil((win.frame(st); not win.agentShown.running)), "the slow job did not stop"
      doAssert win.agentShown.status == vibfolderwords.Stopped, $win.agentShown

  block qualitySide:
    let doc = readFile(currentSourcePath().parentDir.parentDir / "docs" / "agent-control.md")
    doAssert "Trace quality: every station of the" in doc
    doAssert "side with more traces, named by `side`" in doc
    doAssert "not the window's \"With a problem\" filter" in doc
    doAssert "and Trace quality: the side the window shows" notin doc

when isMainModule:
  main()
