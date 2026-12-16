## A survey imported into a writable project fills the receiver job rows and
## the template totals; Clear survey empties them.
##
## `samples/land` (96 receivers, 12 X records, 6 sources) is imported into a
## temporary project. With no shot log, `job_receiver` has 96 rows and
## `job_source` has none. A shot whose station is in the X file gets
## `template_receivers` 96, one that is not gets 0, whether the log is stored
## before the survey or after it. Closing and opening the project does not
## double the rows, and brings back the shot table (no log is loaded: the table is
## the log's only home); seen to fail: with the table's read at open left out, the
## reopen never settled. Clear survey deletes the receiver rows and sets the totals
## NULL; the shot-log rows and their valid flags stay. Close waits for a queued fill.
##
## An import of `.s` and `.r` only (no X, no O) provides 96 receiver rows
## without reopening the project, and `template_receivers` stays NULL.
##
## Without ordered import rows, full and partial imports missed the placed positions
## and the S conflict. Replacing receivers on an S or X refresh lost loaded counts.
## Allowing Jobs controls on project import readers let one file be stopped.
## Allowing the Jobs controls on survey fills moved them or discarded accepted work.
## Allowing the generated O job to move let it run ahead of its survey copy.
## Cancelling a queued R/S fill at a later S import lost the R rows. Trusting
## only the stored kind for a header-only S file left a stale source on reopen.
## Counting only the station geometry of a split X import lost the shot template.
## Skipping the refresh on a map-only copy left the old receivers until reopen.
## Reusing the import fill at open overwrote database edits, including shot-log edits.
## Rebuilding a missing map store at open also filled a fresh database.
## Omitting the import restore payload lost its stations. Reading only station
## geometry for O lost its counts.
## Dropping the reduced R input removed its surviving receiver and loaded count.
## A Change-level command joined the traces and left the project tables empty.
## Using only indexed geometry for receiver membership lost both receiver results
## in partialFills, where the worker is given the original ordered station rows.
## An unmapped first station hid the original row numbers in the conflict warning.
## Discarded station files contributed positions on import.
## Creating a project from the current map with the import fill enabled wrote receiver rows.
## Requiring an SPS R file for receiver results discarded the matched CSV receiver.
## Treating an empty receiver CSV as absent left the previous receiver results.
## Leaving the preplot deletes out of Clear survey left the seeded station rows behind.
## Without the fill after the retained copies were restored, the station import
## left receiver results empty.
## The generated O copy's restore supplies counts, including when seismic
## is reopened after the O layer arrives and while the fills are still queued.
## Replacing the accepted survey on an S-only copy lost 96 R rows on reopen.
## Starting the S copy before the pending R copy finished displaced the R copy.
## Keeping the generated O after replacing X blocked regeneration.
## Keeping omitted copies only for single-kind imports lost R on an S+X import.
## Treating a source CSV as a whole-survey import deleted the accepted R copy.
## Taking stale restore messages after Clear put an R layer back on the map.
## Closing before applying the copy's result forgot an accepted R copy.
## With a relation-file import writing the project's stations, `other_stations`
## rejected "an import of another survey stored the first survey's receivers".
## With the O-load fill not recounting the stations already written for its
## stamp, `other_stations` rejected "the other survey's O file did not count a
## receiver".
## After Clear, the new station survey must have no counts from the former O file. With a same-survey fill keeping no stored count, `drop_o_keeps`
## rejected "dropping the made O file then rematching dropped template_sources".
## Writing before the copy accepted a reduced R file even when its copy failed.
## Cancelling the receiver restore for a source-only import lost every R row.
## Filling from the join counted shots in an O file the project did not keep.
## Whole-survey replacement lost the accepted R copy and cancelled a queued R copy.
## Leaving before taking the copy's completed mail lost its accepted R file on reopen.
## Bypassing the Close wait on quit or switch left pending Clear jobs behind.
## Without survey admission checks, Import accepted an ordinary map reader's path
## and a second request could run during publication or Clear. Without retaining
## the busy state of an unprobed file open, its load was accepted after the probe.
## Without ordered map readers, Jobs cancelled a step of a projectless import.
## With a deadline, Quit left a held table clear pending.
## Keeping the old generated O across Update left its counts after regeneration stopped.
## An idle Jobs list let the test read preplot before a timed-out write committed.
## Waiting only until Jobs was idle after an empty S import left the previous
## sources: the fill's ask had timed out and the delete was still queued.
## Without filtering Update to changed copies, an S update refilled the empty R table.
## Without limiting O runs to their receiver, a shared gather number adds another
## receiver's shots to the union of overlapping and disjoint ranges.
## Using the receiver's actual index in jobReceiverRuns hid the X call at index 1
## from an index-2 lookup, while the stored station count still included both calls.

## Ignoring ordered work allowed Jobs to remove a queued survey restore.
## Omitting the ending on owner cancellation left the survey loading.
## Committing a failed receiver write left the newly merged points behind.

import std/[assertions, atomics, json, options, os, sequtils, sets, strutils, times]
import parseSEG
import viewSEG/core/[inbox, jobsurvey]
import viewSEG/core/records/[jobqueries, schema, storeprotocol, surveypoints]
from viewSEG/core/records/storethread import ask, jobAskMs, pauseGate, pauseHits,
  pauseRelease, send
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
from viewSEG/core/flows/survey import submitSurveyFill
from viewSEG/core/relationcheck import jobReceiverSources
from viewSEG/remote/tools import Frontend, runCommand
import utils/[faultyfs, records, steps, waiting]

const
  Land = "samples/land/land"
  Shots = "samples/land/shots.sgy"
  Obn = "samples/obn/obn"
  ObnSgd = "samples/obn/obn.sgd"
  ObnReceivers = 24
  Busy = "Survey work is running: try again when it ends"
  Csv = "sequence,file number,source line,shot point,index,status,note,gpstb\n" &
    "1,201,2001,101,1,1,in,1300000001000000\n" &
    "2,202,9,9,1,0,out,1300000002000000\n"

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc openNew(st: var AppState; job: string) =
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
    "the project did not open"

proc cell(path, sql: string): int64 =
  var n: int64 = 0
  var seen = false
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step(), sql
    doAssert not q.columnIsNull(0), sql
    n = q.columnInt(0)
    seen = true)
  doAssert seen, sql
  n

proc fenceStore(st: var AppState) =
  let access = st.recordsAccess
  let stored = access.link.ask(fenceRequest(access.store), int(Patience.inMilliseconds))
  doAssert stored.kind == akOk, stored.why

proc waitForQueuedFill(st: var AppState) =
  if pauseHits.load > pauseRelease.load:
    pauseRelease.store(pauseHits.load)
  st.fenceStore()

proc cellNull(path, sql: string): bool =
  var missing = false
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step(), sql
    missing = q.columnIsNull(0))
  missing

proc checkLandPositions(path: string) =
  readDb(path, proc (db: Database) =
    for (ext, table) in [(".r", "preplot_receiver"), (".s", "preplot_source")]:
      let file = parseSps(readFile(Land & ext))
      let query = db.prepare("SELECT easting,northing,elevation FROM " & table &
        " WHERE line=?1 AND point=?2")
      for station in file.points:
        query.bindFloat(1, station.line)
        query.bindFloat(2, station.point)
        doAssert query.step(), table & " " & $station.line & "/" & $station.point
        doAssert (query.columnFloat(0), query.columnFloat(1), query.columnFloat(2)) ==
          (station.easting, station.northing, station.elevation)
        query.reset())

proc show(st: var AppState) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: Shots)
  doAssert st.settle(st.sessions.len >= 1 and st.panel(MainPanel).laidOut),
    "the seismic file was not shown"

proc joinLand(st: var AppState) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
    joinFiles: sps(Land & ".s", Land & ".r", Land & ".x"))
  doAssert st.settle(st.joinReport.serial > before and not st.importing),
    "the join did not end"
  doAssert st.joinReport.outcome == joJoined, st.joinReport.words.join(" ")

proc joinStations(st: var AppState) =
  ## `.s` and `.r` only: stations, no X and no O.
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
    joinFiles: sps(Land & ".s", Land & ".r"))
  doAssert st.settle(st.joinReport.serial > before and not st.importing),
    "the join did not end"
  doAssert st.joinReport.outcome == joJoined, st.joinReport.words.join(" ")

proc surveyStored(st: var AppState) =
  ## The made O file is kept, and every fill it caused has ended.
  doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 4 and
    not st.oFileRunning and st.jobs.active.len == 0),
    "the survey was not stored: " & $st.project.survey & " " & $st.project.doc.survey.len

proc storeQueued(st: AppState; path: string): bool =
  for id in st.jobs.queued(jlBackground):
    let info = st.jobs.info(id)
    if info.isSome and path in info.get.spec.exclusive: return true

proc queuedFills(st: AppState; path: string): seq[JobId] =
  for id in st.jobs.queued(jlBackground):
    let spec = st.jobs.info(id).get.spec
    if spec.title == fillSurveySpec(path).title and path in spec.exclusive: result.add id

proc sessionAt(st: AppState; path: string): SessionId =
  let want = absolutePath(path)
  for s in st.sessions:
    if s.diskPath == want or s.diskPath == path: return s.id

proc showAt(st: var AppState; path: string) =
  ## Opens `path`. A project that already has a survey matches the file to it;
  ## that match is let end before the caller imports another survey.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessionAt(path) != NoSession and st.panel(MainPanel).laidOut and
    not st.importing and st.jobs.active.len == 0),
    "the seismic file was not shown (" & $st.sessions.len & " open)"

proc joinAt(st: var AppState; path: string; files: seq[JoinFile];
    options = JoinOptions(); outcomes = {joJoined}) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessionAt(path), joinFiles: files,
    joinOptions: options)
  doAssert st.settle(st.joinReport.serial > before and not st.importing),
    "the join did not end"
  doAssert st.joinReport.outcome in outcomes, st.joinReport.words.join(" ")

proc madeId(st: AppState): SurveyLayerId =
  for i in 0 ..< st.survey.layers.len:
    if st.isMadePath(st.survey.layers[i].path): return st.survey.layers[i].id

proc madeLoaded(st: AppState): bool =
  ## Whether the O file the program made is already a survey layer.
  for i in 0 ..< st.survey.layers.len:
    if st.isMadePath(st.survey.layers[i].path): return true

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true

proc main*() =
  doAssert fileExists(Land & ".s") and fileExists(Land & ".r") and fileExists(Land & ".x") and
    fileExists(Shots) and fileExists(Obn & ".s") and fileExists(Obn & ".r") and
    fileExists(Obn & ".x") and fileExists(ObnSgd), "samples are not there"
  let root = getTempDir() / ("viewseg-jobsurvey-" & $getCurrentProcessId())
  removeDir(root)
  createDir(root)
  let csv = root / "two.csv"
  writeFile(csv, Csv)

  block receiverPlanMatchesStoredCount:
    let headers = @[SpsHeader(code: "00", description: "SPS format version num.",
      data: "SPS 2.1;")]
    var receiver = initSpsPoint(pkReceiver)
    (receiver.line, receiver.point) = (10.0, 20.0)
    (receiver.easting, receiver.northing) = (500000.0, 6000000.0)
    let xPath = root / "indexed.x"
    var x = SpsFile(headers: headers)
    for index in 1..2:
      x.relations.add SpsRelation(recordType: 'X', fieldRecord: index, recordIncrement: 1,
        instrumentCode: '1', srcLine: 30, srcPoint: float64(index), srcIndex: 1,
        fromChannel: 1, toChannel: 1, channelIncrement: 1,
        rcvLine: receiver.line, fromReceiver: receiver.point, toReceiver: receiver.point,
        rcvIndex: index)
    doAssert writeSps(x, xPath).len == 0

    var mismatches: seq[string] = @[]
    for indices in [@[2], @[2, 0]]:
      var r = SpsFile(headers: headers)
      for index in indices:
        receiver.index = index
        r.points.add receiver
      let suffix = $indices.len
      let rPath = root / ("indexed-" & suffix & ".r")
      doAssert writeSps(r, rPath).len == 0
      let job = root / ("JobReceiverIndex" & suffix)
      var st = start(root / ("config-receiver-index-" & suffix))
      defer: discard st.shutdown()
      st.openNew(job)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(rPath, xPath))
      doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 3 and
        not st.oFileRunning and st.jobs.active.len == 0), "indexed receiver survey was not stored"
      st.fenceStore()
      let db = st.recordsFile
      doAssert cell(db, "SELECT count(*) FROM job_receiver") == 1,
        "receiver indices " & $indices & " should share one job row"
      let stored = cell(db, "SELECT template_sources FROM job_receiver WHERE line=10 AND point=20")
      let o = st.project.doc.survey.filterIt(it.copy.endsWith(".ops"))
      doAssert o.len == 1, "the X file should produce one O file"
      var geometry = initSurveyGeometry()
      geometry.addSps(parseSps(readFile(job / o[0].copy)))
      let calls = geometry.jobReceiverSources(stationKey(receiver.line, receiver.point, 2))
      if stored != 2 or calls != [(30.0, 1.0), (30.0, 2.0)].toHashSet:
        mismatches.add "receiver indices " & $indices & " stored " & $stored & " and returned " &
          $calls.len & " planned sources (expected sources 30/1 and 30/2)"
    doAssert mismatches.len == 0, mismatches.join("\n")

  block busyMapReader:
    var st = start(root / "config-busy-reader")
    st.openNew(root / "JobBusyReader")
    installSteps()
    let phase = "reading the survey file"
    holdStep(phase)
    try:
      st.apply Command(kind: ckLoadSurvey, paths: @[Land & ".r"])
      doAssert st.settle(inStep(phase).len == 1), "the map reader did not start"
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
      doAssert st.said(Busy),
        "Import accepted a file whose ordinary map read was still running"
    finally:
      releaseStep(phase)
    doAssert st.settle(st.jobs.active.len == 0 and not st.importing)
    doAssert not st.project.doc.hasSurvey
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 96
    discard st.shutdown()

  block busyBeforeOpenIdentifies:
    var st = start(root / "config-busy-open")
    st.openNew(root / "JobBusyOpen")
    let pending = absolutePath(root / "unlisted.s")
    writeFile(pending, readFile(Land & ".s"))
    let reading = "reading the survey file"
    installSteps()
    holdStep(reading)
    doAssert st.jobs.hold(pending)
    try:
      st.apply Command(kind: ckLoadSurvey, paths: @[Land & ".r"])
      doAssert st.settle(inStep(reading).len == 1), "the map reader did not start"
      st.apply Command(kind: ckOpen, paths: @[pending])
      releaseStep(reading)
      doAssert st.settle(not st.surveyLoading(absolutePath(Land & ".r")))
    finally:
      releaseStep(reading)
      discard st.jobs.release(pending)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.said(Busy), "An open requested during survey work was accepted after its probe"
    doAssert st.survey.findFile(pending) < 0
    discard st.shutdown()

  block commandJoin:
    var st = start(root / "config-command")
    st.openNew(root / "JobCommand")
    st.show()
    st.useLiveAgentLevel(alChange)
    var files = newJArray()
    for ext in [".r", ".s", ".x"]:
      files.add %*{"path": absolutePath(Land & ext), "kind": "SPS"}
    var applied = false
    let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": files}),
      applied)
    doAssert applied and not parseJson(reply)["isError"].getBool, reply
    doAssert st.settle(st.joinReport.serial > 0 and not st.importing and st.jobs.active.len == 0)
    doAssert st.joinReport.outcome == joJoined
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 0
    st.useLiveAgentLevel(alKeep)
    let before = st.joinReport.serial
    applied = false
    let kept = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": files}),
      applied)
    doAssert applied and not parseJson(kept)["isError"].getBool, kept
    doAssert st.settle(st.joinReport.serial > before and not st.importing and st.jobs.active.len == 0)
    doAssert st.project.doc.hasSurvey, "the keep-level import left no held survey"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") > 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") > 0
    discard st.shutdown()

  block partialImports:
    var st = start(root / "config-stations")
    let job = root / "JobStations"
    st.openNew(job)
    let db = st.recordsFile
    st.show()
    st.joinLand()
    st.surveyStored()
    let oFile = root / "receivers.ops"
    for copy in st.project.doc.survey:
      if copy.copy.endsWith(".ops"): copyFile(job / copy.copy, oFile)
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "UPDATE job_receiver SET loaded_sources=7"
    let changed = root / "changed.s"
    var contents = ""
    for line in lines(Land & ".s"):
      if line.startsWith("H"): contents.add(line & "\n")
      elif line.startsWith("S"):
        contents.add(line.replace("2001.00", "UNKNOWN") & "\n")
        contents.add(line.replace("2002585.0", "2002588.0") & "\n")
        contents.add(line & "\n")
        break
    writeFile(changed, contents)
    st.joinAt(Shots, sps(changed))
    doAssert st.settle(st.jobs.active.len == 0 and not st.importing)
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 7
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE line_key='UNKNOWN'") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    doAssert st.said("conflicting positions in station rows 2 and 3")
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources=6") == 96,
      "the S-only import changed counts from the accepted O file"
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
    st.joinAt(Shots, sps(Land & ".x"), outcomes = {joJoined, joNothing})
    doAssert st.settle(not st.oFileRunning and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 96
    doAssert cell(db, "SELECT count(*) FROM job_source WHERE template_receivers=96") == 1
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "UPDATE job_receiver SET template_sources=NULL"
    st.joinAt(Shots, sps(oFile), outcomes = {joJoined, joNothing})
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources=6") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE elevation=820") > 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    let reduced = root / "reduced.r"
    var receivers = ""
    for line in lines(Land & ".r"):
      if line.startsWith("H") or line.startsWith("R"):
        receivers.add(line & "\n")
        if line.startsWith("R"): break
    writeFile(reduced, receivers)
    st.joinAt(Shots, sps(reduced))
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 1
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    discard st.shutdown()

  block refusedCopy:
    var st = start(root / "config-refused-copy")
    let job = root / "JobRefusedCopy"
    st.openNew(job)
    st.show()
    st.joinStations()
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    let reduced = root / "copy-fails.r"
    var stations = ""
    for line in lines(Land & ".r"):
      if line.startsWith("H") or line.startsWith("R"):
        stations.add(line & "\n")
        if line.startsWith("R"): break
    writeFile(reduced, stations)
    faultyfs.install()
    faultyfs.fault(job / "survey" / "files" / "copy-fails.r", fkFail, {foWrite})
    try:
      st.joinAt(Shots, sps(reduced))
      doAssert st.settle(st.jobs.active.len == 0 and st.said("could not be kept"))
    finally:
      setFsHook(nil)
      setIoHook(nil)
    doAssert st.project.doc.survey.len == 2
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96, "refused R copy changed preplot"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96, "refused R copy deleted receivers"
    discard st.shutdown()

  block independentRestore:
    let config = root / "config-independent-restore"
    let job = root / "JobIndependentRestore"
    var st = start(config)
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    st.flushFiles()
    discard st.shutdown()
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "UPDATE preplot_receiver SET elevation=-5"
    installSteps()
    let phase = "making the survey kept in the project"
    holdStep(phase)
    var again = start(config)
    try:
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(inStep(phase).len == 1)
      again.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s"))
      doAssert again.said("Survey work is running: try again when it ends")
      doAssert not again.importing
    finally:
      releaseStep(phase)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    again.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s"))
    doAssert again.settle(again.joinReport.serial > 0 and again.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE elevation=-5") == 96,
      "reopen or an S import overwrote the edited receiver rows"
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    discard again.shutdown()

  block keptRelationFile:
    var st = start(root / "config-kept-relation")
    let job = root / "JobKeptRelation"
    st.openNew(job)
    st.show()
    st.joinStations()
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let first = root / "first.ops"
    let second = root / "second.ops"
    var templateFile = SpsFile(headers: @[SpsHeader(code: "00",
      description: "SPS format version num.", data: "SPS 2.1;")])
    for (path, shot) in [(first, 101.0), (second, 102.0)]:
      templateFile.relations = @[SpsRelation(recordType: 'O', fieldRecord: 1, recordIncrement: 1,
        instrumentCode: '1', srcLine: 1001, srcPoint: 101, srcIndex: 1, fromChannel: 1,
        toChannel: 1, channelIncrement: 1, rcvLine: 2001, fromReceiver: shot, toReceiver: shot,
        rcvIndex: 1)]
      doAssert writeSps(templateFile, path).len == 0
    st.joinAt(Shots, sps(first, second), outcomes = {joJoined, joNothing})
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert st.project.doc.survey.len == 3
    doAssert st.project.doc.survey.countIt(it.copy.endsWith(".ops")) == 1 and
      st.project.doc.survey.anyIt(it.copy.endsWith("second.ops"))
    doAssert cell(st.recordsFile, "SELECT template_sources FROM job_receiver " &
      "WHERE line=1001 AND point=101") == 1, "discarded O counted its shot"
    discard st.shutdown()

  block receiverPlanUnitesAllIndices:
    var st = start(root / "config-o-union")
    st.openNew(root / "JobOUnion")
    st.show()
    st.joinStations()
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let path = root / "union.ops"
    var relations: seq[SpsRelation] = @[]
    for (record, receiver, index, first, last) in
        [(1, 101, 1, 1, 3), (2, 101, 2, 3, 5), (3, 101, 2, 8, 9), (3, 102, 1, 10, 11)]:
      let channel = if receiver == 102: 3 else: 1
      relations.add SpsRelation(recordType: 'O', fieldRecord: record, recordIncrement: 1,
        instrumentCode: '1', srcLine: 1001, srcPoint: float64(receiver), srcIndex: index,
        fromChannel: channel, toChannel: channel + last - first, channelIncrement: 1,
        rcvLine: 2001, fromReceiver: float64(first), toReceiver: float64(last), rcvIndex: 1)
    let file = SpsFile(headers: @[SpsHeader(code: "00",
      description: "SPS format version num.", data: "SPS 2.1;")], relations: relations)
    doAssert writeSps(file, path).len == 0
    st.joinAt(Shots, sps(path), outcomes = {joJoined, joNothing})
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(st.recordsFile, "SELECT template_sources FROM job_receiver " &
      "WHERE line=1001 AND point=101") == 7, "receiver 101 needs the union of only its O ranges"
    doAssert cell(st.recordsFile, "SELECT template_sources FROM job_receiver " &
      "WHERE line=1001 AND point=102") == 2, "receiver 102 must only count its own O range"
    discard st.shutdown()

  block newFromMap:
    var st = start(root / "config-new-from-map")
    st.show()
    st.joinAt(Shots, sps(Land & ".s"))
    let receiverPath = absolutePath(Land & ".r")
    st.apply Command(kind: ckLoadSurvey, paths: @[receiverPath])
    doAssert st.settle(st.jobs.active.len == 0 and st.survey.findFile(receiverPath) >= 0)
    st.apply Command(kind: ckNewProject, projectPath: root / "JobNewFromMap", useSurvey: true)
    doAssert st.settle(st.inProject and st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert st.project.doc.survey.len == 2
    doAssert st.survey.layers.anyIt(it.points[prReceiver].len == 96)
    doAssert st.survey.layers.anyIt(it.points[prSource].len == 6)
    for table in ["preplot_receiver", "preplot_source", "job_receiver", "job_source"]:
      doAssert cell(st.recordsFile, "SELECT count(*) FROM " & table) == 0,
        "Creating a project from the map wrote rows to " & table
    discard st.shutdown()

  block keptStationFile:
    let savedSource = root / "kept-source.s"
    let savedReceiver = root / "kept-receiver.r"
    for (path, ext, letter, original, shifted) in [
        (savedSource, ".s", "S", "2002585.0", "2002588.0"),
        (savedReceiver, ".r", "R", "2000000.0", "2000003.0")]:
      var revision = ""
      for line in lines(Land & ext):
        if line.startsWith("H") or line.startsWith(letter):
          revision.add(line.replace(original, shifted) & "\n")
          if line.startsWith(letter): break
      writeFile(path, revision)
    for existing in [true, false]:
      let suffix = if existing: "-import" else: "-new"
      var st = start(root / ("config-kept-station-file" & suffix))
      let job = root / ("JobKeptStationFile" & suffix)
      if existing: st.openNew(job)
      st.show()
      st.joinAt(Shots, sps(Land & ".s", Land & ".r", savedSource, savedReceiver))
      if not existing:
        st.apply Command(kind: ckNewProject, projectPath: job, useSurvey: true)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.project.doc.survey.len == 2
      for copy in st.project.doc.survey:
        doAssert copy.copy.endsWith("kept-source.s") or copy.copy.endsWith("kept-receiver.r")
      if existing:
        doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 1,
          "discarded source positions for " & job
        doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
        doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 1
        doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver WHERE easting=2000003") == 1
        doAssert cell(st.recordsFile, "SELECT count(*) FROM job_receiver") == 1
      else:
        for table in ["preplot_receiver", "preplot_source", "job_receiver", "job_source"]:
          doAssert cell(st.recordsFile, "SELECT count(*) FROM " & table) == 0
      discard st.shutdown()

  block csvSurvey:
    let config = root / "config-csv-survey"
    let job = root / "JobCsvSurvey"
    var st = start(config)
    st.openNew(job)
    st.show()
    let stations = root / "stations.csv"
    writeFile(stations, "line,point,easting,northing\n1001,101,2000000,500000\n")
    st.joinAt(Shots, @[JoinFile(path: stations, kind: jkCsv, role: crReceivers)])
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE line=1001 AND point=101") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0
    writeFile(stations, "line,point,easting,northing\n")
    st.joinAt(Shots, @[JoinFile(path: stations, kind: jkCsv, role: crReceivers)],
      outcomes = {joJoined, joNothing})
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0,
      "header-only receiver CSV left old receiver rows"
    doAssert st.project.doc.survey.countIt(it.kind == jkCsv and it.role == crReceivers) == 1,
      "Replacing a receiver CSV kept the superseded copy"
    st.flushFiles()
    discard st.shutdown()
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "INSERT INTO job_receiver(line,point) VALUES(1001,101)"
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 1,
      "reopening a header-only receiver CSV changed the receiver table"
    discard again.shutdown()

  block p1Survey:
    var st = start(root / "config-p1-survey")
    st.openNew(root / "JobP1Survey")
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s", Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: @[JoinFile(path: Land & ".p1", kind: jkP1)])
    doAssert st.settle(st.joinReport.serial > before and st.project.survey == srLoaded and
      st.jobs.active.len == 0)
    # the P1 file supplies the sources: the R copy stays, the S copy goes
    let copies = st.project.doc.survey.mapIt(it.copy.extractFilename & " " & $it.kind)
    doAssert copies.len == 2 and "land.p1 SEG P1" in copies and "land.r SPS" in copies,
      $copies
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 6
    discard st.shutdown()

  block mapOnly:
    let config = root / "config-map-import"
    let job = root / "JobMapImport"
    var st = start(config)
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s", Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert st.joinReport.outcome == joMapOnly
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 6
    let empty = root / "map-empty.r"
    var headers = ""
    for line in lines(Land & ".r"):
      if line.startsWith("H"): headers.add(line & "\n")
    writeFile(empty, headers)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(empty))
    doAssert st.settle(st.joinReport.serial > before and not st.importing and st.jobs.active.len == 0)
    doAssert st.joinReport.outcome == joMapOnly
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96, "empty R changed held points"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    st.flushFiles()
    discard st.shutdown()
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    discard again.shutdown()

  block importReaderControls:
    var st = start(root / "config-reader-controls")
    doAssert not st.inProject
    installSteps()
    let phase = "reading the survey file"
    holdStep(phase)
    try:
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r", Land & ".s"))
      doAssert st.settle(inStep(phase).len == 1), "the survey reader did not start"
      let reader = inStep(phase)[0]
      let waiting = st.jobs.queued(jlInteractive).filterIt(
        st.jobs.info(it).get.spec.title.startsWith("Load land."))[0]
      st.apply Command(kind: ckCancelJob, job: reader)
      doAssert not st.jobs.info(reader).get.cancelRequested, "Jobs cancelled one survey reader"
      doAssert not st.jobs.reorder(waiting, 0), "Jobs moved one survey reader"
      doAssert st.jobs.remove(waiting) == jrRequired, "Jobs removed one survey reader"
      st.apply Command(kind: ckClearSurvey)
      doAssert st.said(Busy), "Clear was accepted during an import"
      doAssert not st.jobs.info(reader).get.cancelRequested, "Clear stopped the survey reader"
    finally:
      releaseStep(phase)
    doAssert st.settle(not st.importing and st.jobs.active.len == 0)
    doAssert st.survey.layers.len == 2
    discard st.shutdown()

  block queuedImports:
    let config = root / "config-queued-imports"
    let job = root / "JobQueuedImports"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.show()
    doAssert st.jobs.hold(db)
    st.joinStations()
    doAssert st.settle(st.project.survey == srLoaded and st.storeQueued(db))
    let revised = root / "queued-revision.s"
    var revision = ""
    for line in lines(Land & ".s"):
      if line.startsWith("H") or line.startsWith("S"):
        revision.add(line.replace("2002585.0", "2002588.0") & "\n")
        if line.startsWith("S"): break
    writeFile(revised, revision)
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: sps(revised))
    if not st.said(Busy):
      discard st.jobs.release(db)
      doAssert false, "Import overtook a held fill"
    let newer = st.queuedFills(db)[0]
    doAssert not st.jobs.reorder(newer, 0), "the survey fill could be moved"
    st.apply Command(kind: ckCancelJob, job: newer)
    doAssert st.jobs.info(newer).get.state == jsQueued, "the survey fill could be cancelled"
    st.apply Command(kind: ckRemoveJob, job: newer)
    doAssert st.jobs.info(newer).isSome, "the survey fill could be removed"
    discard st.jobs.release(db)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    st.joinAt(Shots, sps(revised))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6, "the import lost other stations"
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    let savedDeadline = jobAskMs
    pauseHits.store(0)
    pauseRelease.store(0)
    pauseGate = true
    jobAskMs = 150
    defer:
      pauseRelease.store(1)
      pauseGate = false
      jobAskMs = savedDeadline
    let access = st.recordsAccess
    doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) != NoRequest
    doAssert waitUntil(pauseHits.load == 1), "the store did not reach the pause"
    let empty = root / "empty.s"
    var headers = ""
    for line in lines(Land & ".s"):
      if line.startsWith("H"): headers.add(line & "\n")
    writeFile(empty, headers)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: sps(empty))
    doAssert st.settle(st.joinReport.serial > before and not st.importing)
    doAssert st.joinReport.outcome == joNothing
    discard st.jobs.release(db)
    doAssert st.settle(st.jobs.active.len == 0)
    let stale = cell(db, "SELECT count(*) FROM preplot_source")
    doAssert stale == 6, "a source station was lost (" & $stale & ")"
    st.waitForQueuedFill()
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96, "queued R import"
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6,
      "an empty source import removed stations"
    st.flushFiles()
    discard st.shutdown()
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "UPDATE preplot_source SET elevation=-5"
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE elevation=-5") == 6,
      "reopening an empty S changed the source table"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    discard again.shutdown()


  for quitting in [false, true]:
    let config = root / ("config-copy-mail-" & $quitting)
    let job = root / ("JobCopyMail-" & $quitting)
    var st = start(config)
    st.openNew(job)
    let folder = job / "survey"
    doAssert st.jobs.hold(folder)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srKeeping and not st.importing)
    let copyJob = st.jobs.queued(jlBackground).filterIt(
      st.jobs.info(it).get.spec.title == "Keep the survey in the project")[0]
    discard st.jobs.release(folder)
    doAssert waitUntil(st.jobs.info(copyJob).get.state == jsDone), "the copy did not commit"
    if not quitting:
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.flushFiles()
    discard st.shutdown()
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.jobs.active.len == 0)
    doAssert again.survey.layers.anyIt(it.points[prReceiver].len == 96),
      (if quitting: "Quit" else: "Close") & " forgot the accepted copy before taking its mail"
    discard again.shutdown()

  block switchDuringPublication:
    let config = root / "config-switch-copy"
    let job = root / "JobSwitchCopy"
    var st = start(config)
    st.openNew(job)
    faultyfs.install()
    let store = job / "survey" / "survey.bin"
    faultyfs.fault(store, fkHang, {foWrite})
    faultyfs.fault(store & ".", fkNone, {foWrite})
    let next = root / "JobSwitchCopyNext"
    try:
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
      doAssert st.settle(faultyfs.hung() == 1), "the copy did not reach publication"
      st.apply Command(kind: ckNewProject, projectPath: next)
      doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith("Make the project") and
        it.spec.title.endsWith("JobSwitchCopyNext") and it.state == jsDone))
      doAssert st.project.dir == job, "project switch overtook a publishing survey copy"
    finally:
      faultyfs.release(store)
      setFsHook(nil)
      setIoHook(nil)
    doAssert st.settle(st.project.dir == next)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.project.dir == job and st.jobs.active.len == 0)
    doAssert st.survey.layers.anyIt(it.points[prReceiver].len == 96),
      "project switch forgot the published receiver copy"
    discard st.shutdown()

  for quitting in [true, false]:
    let job = root / ("JobLeaveClear-" & $quitting)
    var st = start(root / ("config-leave-clear-" & $quitting))
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert st.jobs.hold(db)
    st.apply Command(kind: ckClearSurvey)
    doAssert st.storeQueued(db)
    if quitting:
      let jobs = addr st.jobs
      var ticks = 0
      discard st.shutdown(wait = initDuration(milliseconds = 1), tick = proc () {.raises: [].} =
        inc ticks
        if ticks == 1: sleep 10
        elif ticks == 2: discard jobs[].release(db))
      doAssert ticks >= 2, "Quit stopped waiting for the queued table clear"
      discard jobs[].release(db)
    else:
      let next = root / "JobSwitchClearNext"
      try:
        st.apply Command(kind: ckNewProject, projectPath: next)
        doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith("Make the project") and
          it.spec.title.endsWith("JobSwitchClearNext") and it.state == jsDone))
        doAssert st.project.dir == job, "project switch overtook the queued table clear"
      finally:
        discard st.jobs.release(db)
      doAssert st.settle(st.project.dir == next)
      discard st.shutdown()
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0,
      (if quitting: "Quit" else: "project switch") & " left the cleared receiver rows"

  block closeAfterClear:
    let job = root / "JobCloseClear"
    var st = start(root / "config-close-clear")
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert st.jobs.hold(db)
    st.apply Command(kind: ckClearSurvey)
    st.apply Command(kind: ckCloseProject)
    discard st.drainInbox()
    let waited = st.inProject and st.storeQueued(db)
    discard st.jobs.release(db)
    doAssert waited, "Close overtook the queued table clear"
    doAssert st.settle(not st.inProject), "Close did not finish after Clear"
    doAssert not dirExists(job / "survey"), "Close left the survey folder"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0, "Close left receiver rows"
    st.flushFiles()
    discard st.shutdown()


  block importDuringClear:
    var st = start(root / "config-clear-busy")
    let job = root / "JobClearBusy"
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let folder = job / "survey"
    doAssert st.jobs.hold(folder)
    st.apply Command(kind: ckClearSurvey)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s"))
    let refused = st.said(Busy)
    discard st.jobs.release(folder)
    doAssert refused, "Import was accepted during Clear"
    doAssert st.settle(st.jobs.active.len == 0 and not st.importing)
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 0
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 0
    discard st.shutdown()

  block requestsDuringPublication:
    let job = root / "JobBusyPublication"
    let savedDeadline = jobAskMs
    pauseHits.store(0)
    pauseRelease.store(0)
    pauseGate = true
    defer:
      pauseRelease.store(1)
      pauseGate = false
      jobAskMs = savedDeadline
    var st = start(root / "config-busy-publication")
    st.openNew(job)
    # Keep the write queued past the fill job's answer deadline.
    jobAskMs = 150
    let access = st.recordsAccess
    doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) != NoRequest
    doAssert waitUntil(pauseHits.load == 1), "the store did not reach the pause"
    faultyfs.install()
    let store = job / "survey" / "survey.bin"
    faultyfs.fault(store, fkHang, {foWrite})
    faultyfs.fault(store & ".", fkNone, {foWrite})
    try:
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
      doAssert st.settle(faultyfs.hung() == 1), "R did not reach publication"
      for cmd in [Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s")),
          Command(kind: ckClearSurvey), Command(kind: ckUpdateSurvey),
          Command(kind: ckLoadSurvey, paths: @[Land & ".s"])]:
        let before = st.log.nextSerial
        st.apply cmd
        var refused = false
        for e in st.log.since(before): refused = refused or e.text == Busy
        doAssert refused, $cmd.kind & " was accepted during R publication"
      for cmd in [Command(kind: ckOpen, paths: @[Land & ".s"]),
          Command(kind: ckBrowse, paths: @[Land & ".s"]),
          Command(kind: ckShowFile, panel: MainPanel, path: Land & ".s")]:
        let before = st.log.nextSerial
        st.apply cmd
        proc refused(state: AppState): bool =
          for entry in state.log.since(before):
            if entry.text == Busy: return true
        doAssert st.settle(st.refused), $cmd.kind & " opened a survey during R publication"
      st.useLiveAgentLevel(alChange)
      var applied = false
      let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": [
        {"path": absolutePath(Land & ".s"), "kind": "SPS"}]}), applied)
      doAssert applied and parseJson(reply)["isError"].getBool and Busy in reply, reply
    finally:
      faultyfs.release(store)
      setFsHook(nil)
      setIoHook(nil)
    doAssert st.settle(st.project.survey == srLoaded and not st.importing and st.jobs.active.len == 0)
    doAssert not st.survey.layers.anyIt(it.points[prSource].len == 6)
    proc releaseAndWaitForStore() =
      # The store keeps a queued write even when its job has given up waiting.
      pauseRelease.store(1)
      let stored = access.link.ask(fenceRequest(access.store), int(Patience.inMilliseconds))
      doAssert stored.kind == akOk, stored.why
    releaseAndWaitForStore()
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 0
    discard st.shutdown()

  block multiKindKeepsReceiver:
    let config = root / "config-omitted-receiver"
    let job = root / "JobOmittedReceiver"
    var st = start(config)
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let copy = job / st.project.doc.survey[0].copy
    let before = readFile(copy)
    block:
      let d = open(st.recordsFile, RecordsAppId, Migrations)
      d.exec "UPDATE preplot_receiver SET elevation=-10"
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s", Land & ".x"))
    doAssert st.settle(st.project.survey == srLoaded and not st.oFileRunning and
        st.jobs.active.len == 0)
    doAssert fileExists(copy) and readFile(copy) == before, "S+X removed the accepted R copy"
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver WHERE elevation=-10") == 96,
      "S+X rewrote the accepted R rows"
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 6
    let sources = root / "additional-sources.csv"
    writeFile(sources, "line,point\n2001,101\n")
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles:
      sps(Land & ".s") & @[JoinFile(kind: jkCsv, role: crSources, path: sources)])
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert fileExists(copy) and readFile(copy) == before,
      "S and a source CSV removed the project's R copy"
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver WHERE elevation=-10") == 96,
      "S and a source CSV rewrote the accepted R rows"
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 6
    st.flushFiles()
    discard st.shutdown()
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    doAssert again.survey.layers.anyIt(it.points[prReceiver].len == 96)
    doAssert again.survey.layers.anyIt(it.points[prSource].len == 6)
    discard again.shutdown()

  block clearBeforeRestoreMail:
    let config = root / "config-clear-restore"
    let job = root / "JobClearRestore"
    var st = start(config)
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    st.flushFiles()
    discard st.shutdown()
    installSteps()
    let phase = "making the survey kept in the project"
    holdStep(phase)
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    let restored = again.settle(inStep(phase).len == 1 and again.recordsReady)
    let restoreJob = if restored: inStep(phase)[0] else: NoJob
    releaseStep(phase)
    doAssert restored
    doAssert waitUntil(again.jobs.info(restoreJob).get.state == jsDone),
      "restore did not post its layers"
    again.apply Command(kind: ckClearSurvey)
    doAssert again.said(Busy), "Clear was accepted before the restore mail was handled"
    doAssert waitUntil((
      discard again.drainInbox()
      again.project.survey == srLoaded and not again.surveyBusy)),
      "the restore mail did not finish the survey operation"
    let db = again.recordsFile
    doAssert again.jobs.hold(db)
    var clears: seq[JobId] = @[]
    try:
      again.apply Command(kind: ckClearSurvey)
      doAssert not again.surveyInEffect, "Clear left the restored layer"
      clears = again.jobs.queued(jlBackground).filterIt(
        again.jobs.info(it).get.spec.title == "Clear survey tables")
      doAssert clears.len == 1, "Clear did not queue a table removal"
      doAssert not again.jobs.cancel(clears[0]), "the table removal could be cancelled"
    finally:
      discard again.jobs.release(db)
    doAssert waitUntil(again.jobs.info(clears[0]).get.state == jsDone),
      "the table removal did not finish"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0,
      "Clear left rows from the superseded restore"
    discard again.shutdown()

  block updateOnlyChangedStations:
    let job = root / "JobUpdateSource"
    let source = root / "update.s"
    let original = readFile(Land & ".s")
    writeFile(source, original)
    var st = start(root / "config-update-source")
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: sps(Land & ".r", source))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002585") == 6
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "DELETE FROM preplot_receiver"
    writeFile(source, original.replace("2002585.0", "2002588.0") & "\n")
    st.lookAtOriginals()
    doAssert st.settle(st.project.offer)
    st.apply Command(kind: ckUpdateSurvey)
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0,
      "Updating only S refilled the unchanged R table"
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 6,
      "Update did not write the changed source position"
    discard st.shutdown()

  block updatedXWithCancelledO:
    let job = root / "JobUpdateX"
    var st = start(root / "config-update-x")
    st.openNew(job)
    let x = root / "update.x"
    writeFile(x, readFile(Land & ".x"))
    st.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: sps(Land & ".r", Land & ".s", x))
    st.surveyStored()
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources=6") == 96
    var reduced = ""
    for line in lines(x):
      reduced.add line & "\n"
      if line.startsWith("X"): break
    writeFile(x, reduced)
    st.lookAtOriginals()
    doAssert st.settle(st.project.originals.anyIt(it.state == osChanged))
    installSteps()
    holdStep("Writing")
    st.apply Command(kind: ckUpdateSurvey)
    let writing = st.settle(inStep("Writing").len == 1)
    if writing: discard st.jobs.cancel(inStep("Writing")[0])
    releaseStep("Writing")
    doAssert writing, "the revised X did not start regenerating O"
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.project.doc.survey.allIt(not it.original.path.startsWith("survey/made/")), "Update kept the old generated O"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources IS NOT NULL") == 0,
      "Update kept old O counts after cancelling regeneration"
    discard st.shutdown()

  block partialFills:
    var st = start(root / "config-partial")
    st.openNew(root / "JobPartial")
    let db = st.recordsFile
    var geo = initSurveyGeometry()
    var box = initInbox()
    let r = PreplotStation(line: 15, point: 1, easting: some(100.0))
    let s = PreplotStation(line: 18, point: 3, elevation: some(80.25))
    let moved = PreplotStation(line: 18, point: 3, elevation: some(81.5))
    proc fill(data: SurveyPreplot) =
      discard st.jobs.submit(fillSurveySpec(db), fillSurveyWork(st.recordsAccess, addr geo,
        false, box.poster, addr data))
      doAssert st.settle(st.jobs.active.len == 0)
    var data = SurveyPreplot(supplied: {ppReceiver, ppSource})
    data.stations[ppReceiver] = @[r, r, PreplotStation(line: 15, point: 2)]
    data.stations[ppSource] = @[s, s, moved, PreplotStation(line: 18, point: 4)]
    fill(data)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE easting=100") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 2
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE elevation=80.25") == 1
    var messages: seq[Msg] = @[]
    box.drainInto(messages)
    var warnings: seq[string] = @[]
    for msg in messages:
      if msg.kind == mkLog: warnings.add msg.entry.text
    doAssert warnings.len == 1 and
      "S station 18.0/3.0 has conflicting positions in station rows 1 and 3" in warnings[0]
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "UPDATE job_receiver SET loaded_sources=7"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 2
    data = SurveyPreplot(supplied: {ppSource})
    data.stations[ppSource] = @[moved]
    fill(data)
    fill(SurveyPreplot())
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE elevation=81.5") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 2
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE easting=100") == 1
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 2
    data = SurveyPreplot(supplied: {ppReceiver})
    data.stations[ppReceiver] = @[r]
    fill(data)
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 1
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE point=2") == 0
    fill(SurveyPreplot(supplied: {ppReceiver}))
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 2
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 2
    discard st.shutdown()

  block heldPointsAndRollback:
    let path = root / "held-survey.vsdb"
    let d = open(path, RecordsAppId, Migrations)
    proc row(point, easting: float64; fileName: string; code = "";
        lineName = "1001"; n = 1): PreplotStation =
      PreplotStation(line: 12, point: point, easting: some(9000.0), fileName: fileName,
        record: some(SurveyPoint(lineName: lineName, line: some(1001.0), point: some(point),
          easting: some(easting), code: code, n: n)))
    proc fill(rows: seq[PreplotStation]) =
      var data = SurveyPreplot(supplied: {ppReceiver})
      data.stations[ppReceiver] = rows
      d.replaceSurvey([JobReceiverRow(line: 12, point: 2001)], [], false, preplot = some(data))
    fill(@[row(2001, 1, "a.r", "G1"), row(2001, 2, "a.r", "G2"), row(2002, 3, "a.r")])
    let a = cell(path, "SELECT id FROM survey_file WHERE state=1 AND name='a.r'")
    doAssert cell(path, "SELECT count(*) FROM survey_file WHERE state=1 AND name='a.r'") == 1,
      "a.r has no held file row"
    let b = @[row(2001, 4, "b.r", "G2"), row(2001, 5, "b.r", "G2", n = 2),
      row(2003, 6, "b.r", lineName = "1001.0")]
    fill(b)
    let held = d.surveyPointPage(spReceiver, 10)
    doAssert held.len == 3 and held[0].key.code == "G2", "the station kept stale codes"
    doAssert held[0].point.easting == some(4.0) and held[0].point.line == some(1001.0),
      "the held point was placed, mapped or overwritten by a repeat"
    doAssert held[1].point.easting == some(3.0) and held[1].file == a, "a.r lost its other station"
    doAssert held[2].key.line == held[0].key.line and held[2].file == held[0].file
    doAssert cell(path, "SELECT count(*) FROM survey_file WHERE state=1 AND name='b.r'") == 1,
      "b.r has no held file row"

    d.exec """
CREATE TRIGGER refuse_receiver BEFORE INSERT ON job_receiver BEGIN
  SELECT CASE WHEN NOT EXISTS (
    SELECT 1 FROM preplot_receiver p JOIN survey_file f ON p.file=f.id
    WHERE f.name='c.r' AND p.easting=7
  ) THEN RAISE(FAIL, 'expected to see the points before refusing the receiver') END;
  SELECT RAISE(FAIL, 'receiver write refused after points');
END;
"""
    var refused = false
    try:
      fill(@[row(2001, 7, "c.r"), row(2004, 8, "c.r")])
    except StoreError as error:
      refused = "receiver write refused after points" in error.msg
    doAssert refused, "the failure after the point merge did not reach the caller"
    doAssert d.surveyPointPage(spReceiver, 10) == held, "the failed import changed the points"
    doAssert cell(path, "SELECT count(*) FROM survey_file WHERE name='c.r'") == 0,
      "the failed import left its file row"
    doAssert cell(path, "SELECT count(*) FROM job_receiver WHERE line=12 AND point=2001") == 1
    d.clearSurveyRows()
    doAssert d.surveyPointPage(spReceiver, 10).len == 0
    doAssert cell(path, "SELECT count(*) FROM survey_file") == 0, "clear left survey files"

  block fill:
    let config = root / "config-fill"
    let job = root / "JobFill"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM job_source") == 0
    st.show()
    st.joinLand()
    st.surveyStored()
    checkLandPositions(db)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE line=1001 AND point=101 " &
      "AND easting=2000000 AND northing=500000 AND elevation=820") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE line=2001 AND point=101 " &
      "AND easting=2002585 AND northing=499560 AND elevation=828.4") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver p JOIN survey_file f ON p.file=f.id " &
      "WHERE f.name='land.r' AND f.state=1 AND f.contents='R'") == 96,
      "imported receivers have no held file"
    doAssert cell(db, "SELECT count(*) FROM preplot_source p JOIN survey_file f ON p.file=f.id " &
      "WHERE f.name='land.s' AND f.state=1 AND f.contents='S'") == 6,
      "imported sources have no held file"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96,
      "the survey did not store 96 receivers"
    doAssert cell(db, "SELECT count(*) FROM job_source") == 0,
      "the survey created a source row"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 6") == 96,
      "a receiver was not called by 6 sources"
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the log stored after the survey was not kept"
    doAssert cell(db, "SELECT count(*) FROM job_source") == 2
    doAssert cell(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001 " &
      "AND shot_point = 101") == 96, "a station in the X file did not get 96"
    doAssert cell(db, "SELECT template_receivers FROM job_source WHERE source_line = 9 " &
      "AND shot_point = 9") == 0, "a station absent from the X file was not 0"
    doAssert cell(db, "SELECT valid FROM job_source WHERE source_line = 2001") == 1
    doAssert cell(db, "SELECT valid FROM job_source WHERE source_line = 9") == 0
    st.flushFiles()
    discard st.shutdown()

    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "DELETE FROM preplot_receiver WHERE point=101"
      d.exec "UPDATE preplot_source SET elevation=-5"
      d.exec "UPDATE job_source SET valid=0"
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    # the shot table is the log's only home (D386): the open reads the table
    doAssert again.settle(again.inProject and again.project.survey == srLoaded and
      again.shotTableView != nil and not again.oFileRunning and again.jobs.active.len == 0),
      "the project did not come back with its survey"
    doAssert again.shotTableView.view.rows.len == 2,
      "the shot table did not come back with its 2 shots"
    doAssert again.surveyInEffect, "the survey map was not restored"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE point=101") == 0,
      "reopening recreated deleted receivers"
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE elevation=-5") == 6,
      "reopening overwrote edited source positions"
    doAssert cell(db, "SELECT count(*) FROM job_source WHERE valid=1") == 0,
      "reopening overwrote edited shots"
    doAssert again.jobs.list.allIt(it.spec.title != fillSurveySpec(db).title),
      "reopening submitted a survey fill"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96,
      "reopening changed the receiver rows"
    doAssert cell(db, "SELECT count(*) FROM job_source") == 2,
      "reopening doubled the source rows"
    doAssert cell(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001 " &
      "AND shot_point = 101") == 96
    doAssert again.jobs.hold(db)
    let preplot = new SurveyPreplot
    preplot.supplied = {ppReceiver, ppSource}
    preplot.stations[ppReceiver] = @[PreplotStation(line: 1001, point: 101)]
    preplot.stations[ppSource] = @[PreplotStation(line: 2001, point: 101)]
    let geo = new SurveyGeometry
    geo[] = initSurveyGeometry()
    again.submitSurveyFill(geo, "", preplot)
    doAssert again.storeQueued(db), "the survey fill was not queued before Clear survey"
    let pendingFill = again.queuedFills(db)[0]
    again.apply Command(kind: ckClearSurvey)
    let refused = again.said(Busy) and again.jobs.info(pendingFill).get.state == jsQueued
    discard again.jobs.release(db)
    doAssert refused, "Clear stopped a held survey fill"
    doAssert again.settle(again.jobs.active.len == 0)
    again.apply Command(kind: ckClearSurvey)
    doAssert again.settle(not again.surveyInEffect and again.jobs.active.len == 0),
      "Clear survey did not finish"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 0
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 0,
      "Clear survey left a receiver row"
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001"),
      "Clear survey left a template total"
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 9")
    doAssert cell(db, "SELECT count(*) FROM job_source") == 2,
      "Clear survey deleted a shot-log row"
    doAssert cell(db, "SELECT valid FROM job_source WHERE source_line = 2001") == 0
    doAssert cell(db, "SELECT valid FROM job_source WHERE source_line = 9") == 0
    discard again.shutdown()

  block missingMapStore:
    let job = root / "JobMissingMapStore"
    var original = start(root / "config-original-database")
    original.openNew(job)
    original.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: sps(Land & ".r", Land & ".s"))
    doAssert original.settle(original.project.survey == srLoaded and original.jobs.active.len == 0)
    original.flushFiles()
    discard original.shutdown()
    removeFile(job / "survey" / "survey.bin")
    var st = start(root / "config-fresh-database")
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.project.dir == job and st.recordsReady and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert st.project.survey == srLoaded, "the missing map store was not restored"
    doAssert st.jobs.list.allIt(it.spec.title != fillSurveySpec(db).title),
      "rebuilding the map store submitted a survey fill"
    for table in ["preplot_receiver", "preplot_source", "job_source", "job_receiver"]:
      doAssert cell(db, "SELECT count(*) FROM " & table) == 0, "open populated " & table
    discard st.shutdown()

  block log_before_survey:
    let config = root / "config-before"
    let job = root / "JobBefore"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM job_source") == 2
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001"),
      "a log stored before the survey got a template total"
    st.show()
    st.joinLand()
    st.surveyStored()
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96
    doAssert cell(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001 " &
      "AND shot_point = 101") == 96, "the survey fill did not set the total of a log stored first"
    doAssert cell(db, "SELECT template_receivers FROM job_source WHERE source_line = 9 " &
      "AND shot_point = 9") == 0
    discard st.shutdown()

  block no_relations:
    let config = root / "config-norels"
    let job = root / "JobNoRels"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001")
    st.show()
    st.joinStations()
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 2 and
      st.jobs.active.len == 0),
      "the station survey was not stored: " & $st.project.survey & " " &
      $st.project.doc.survey.len
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96,
      "the survey did not store 96 receivers"
    doAssert cell(db, "SELECT count(*) FROM job_source") == 2,
      "the survey created a source row"
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 2001"),
      "no X file still wrote template_receivers"
    doAssert cellNull(db, "SELECT template_receivers FROM job_source WHERE source_line = 9")
    doAssert cellNull(db, "SELECT template_sources FROM job_receiver WHERE line = " &
      "(SELECT line FROM job_receiver LIMIT 1)"),
      "no O file still wrote template_sources"
    discard st.shutdown()

  block new_project_stations:
    let config = root / "config-new"
    let job = root / "JobNew"
    var st = start(config)
    st.show()
    st.joinStations()
    doAssert st.joins.len > 0, "the station join was not kept"
    st.apply Command(kind: ckNewProject, projectPath: job, useSurvey: true)
    doAssert st.settle(st.inProject and st.recordsReady and st.project.survey == srLoaded and
      st.jobs.active.len == 0), "the new project did not keep the survey"
    doAssert st.survey.layers.anyIt(it.points[prReceiver].len == 96)
    doAssert cell(st.recordsFile, "SELECT count(*) FROM job_receiver") == 0,
      "Creating a project from the map wrote receiver results"
    discard st.shutdown()

  block close_while_queued:
    let config = root / "config-queue"
    let job = root / "JobQueue"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert st.jobs.hold(db), "the records file could not be held"
    st.show()
    st.joinLand()
    doAssert st.settle(st.storeQueued(db)), "the fill was not held queued"
    st.apply Command(kind: ckCloseProject)
    let waited = st.inProject
    discard st.jobs.release(db)
    doAssert waited, "Close left before the queued fill could run"
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not close after the fill"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96,
      "Close stopped the queued fill"
    doAssert cell(recordsFileIn(config), "SELECT count(*) FROM job_receiver") == 0,
      "a queued fill wrote the user database"
    discard st.shutdown()

  block cancelledRestore:
    let config = root / "config-cancel-restore"
    let job = root / "JobCancelRestore"
    block make:
      var st = start(config)
      st.openNew(job)
      st.show()
      st.joinLand()
      st.surveyStored()
      discard st.shutdown()
    var st = start(config)
    var gate: Gate
    defer: gate.open()
    discard st.jobs.submit(JobSpec(title: "Hold the restore lane", lane: jlBackground),
      proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}: gate.waitAt(ctx))
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.project.survey == srLoading), "survey restore was not requested"
    let restore = st.jobs.list.filterIt(it.spec.title == "Load the project's survey")
    doAssert restore.len == 1 and restore[0].state == jsQueued, "survey restore was not queued"
    st.apply Command(kind: ckRemoveJob, job: restore[0].id)
    doAssert st.jobs.info(restore[0].id).get.state == jsQueued,
      "Jobs removed an ordered survey restore"
    st.apply Command(kind: ckCancelJob, job: restore[0].id)
    doAssert st.jobs.info(restore[0].id).get.state == jsQueued,
      "Jobs cancelled an ordered survey restore"
    doAssert st.jobs.cancel(restore[0].id, force = true), "the owner could not retire the restore"
    discard st.drainInbox()
    doAssert st.project.survey == srNone, "the project still says its survey is loading"
    doAssert st.said("Load the project's survey was cancelled."), "restore did not end cancelled"
    st.apply Command(kind: ckBrowse, paths: @[Shots])
    doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len > 0)
    st.apply Command(kind: ckReceiverGather, gatherLine: 1, gatherPoint: 1, gatherComponent: -1)
    doAssert st.jobs.list.anyIt(it.spec.title.startsWith("Receiver gather")),
      "Receiver Gather was still blocked by the cancelled restore"
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "Receiver Gather did not finish"
    doAssert st.jobs.list.anyIt(it.spec.title.startsWith("Receiver gather") and it.state == jsDone),
      "Receiver Gather did not run after the restore was cancelled"
    discard st.shutdown()

  block o_before_restore:
    ## The made O file's mail is applied while the restore is still running
    ## (held at its first step), then the restore is let go. The counts must
    ## still be written.
    installSteps()
    let config = root / "config-before-restore"
    let job = root / "JobBeforeRestore"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    holdStep("Writing")
    holdStep("making the survey kept in the project")
    st.show()
    st.joinLand()
    doAssert st.settle(inStep("Writing").len == 1), "the O file did not reach the write"
    releaseStep("Writing")
    doAssert st.settle(inStep("making the survey kept in the project").len == 1 and
      madeLoaded(st) and st.project.survey == srLoading),
      "the made O file was not loaded while the restore still ran: survey " &
      $st.project.survey & " made " & $madeLoaded(st) & " held " &
      $inStep("making the survey kept in the project").len
    doAssert st.settle(st.jobs.active.len == 1), "only the split survey restore should still be running"
    let restoring = inStep("making the survey kept in the project")[0]
    st.apply Command(kind: ckCancelJob, job: restoring)
    doAssert not st.jobs.info(restoring).get.cancelRequested, "the survey restore could be cancelled"
    block:
      let d = open(db, RecordsAppId, Migrations)
      d.exec "DELETE FROM preplot_receiver"
      d.exec "DELETE FROM preplot_source"
    releaseStep("making the survey kept in the project")
    st.surveyStored()
    checkLandPositions(db)
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96,
      "the survey did not store 96 receivers"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 6") == 96,
      "a receiver was not called by 6 sources"
    discard st.shutdown()

  block carried_rematch:
    ## The records file is held until the made O file is loaded, so no count is
    ## stored yet. The seismic file is opened again with multi-component on.
    ## The generated O copy and its restore still supply the receiver counts.
    let config = root / "config-carried"
    let job = root / "JobCarried"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert st.jobs.hold(db), "the records file could not be held"
    st.show()
    let path = st.sessions[0].diskPath
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
      joinFiles: sps(Land & ".s", Land & ".r", Land & ".x"),
      joinOptions: JoinOptions(multiComponent: true))
    doAssert st.settle(st.joinReport.serial > before and not st.importing and
      madeLoaded(st) and st.storeQueued(db)),
      "the fill was not held until the made O file was loaded"
    let copiesBefore = st.log.countIt("is being copied into the project" in it.text)
    st.apply Command(kind: ckReopen, reopenPath: path)
    doAssert st.settle(said(st, "matching the survey again") and st.storeQueued(db)),
      "the survey fill was not held while seismic was reopened"
    discard st.jobs.release(db)
    doAssert st.settle(not st.importing and st.jobs.active.len == 0 and
      st.sessions.len >= 1), "the reopen did not end"
    doAssert said(st, "kept the survey join"),
      "the carried join did not keep the survey"
    doAssert st.log.countIt("is being copied into the project" in it.text) == copiesBefore,
      "a carried rematch submitted another survey copy"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 6") == 96,
      "a carried rematch dropped template_sources"
    discard st.shutdown()

  block other_no_o:
    ## Clear the preceding survey before importing stations without relations.
    let config = root / "config-other-no-o"
    let job = root / "JobOtherNoO"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.show()
    st.joinLand()
    st.surveyStored()
    doAssert madeLoaded(st), "the made O file was not loaded"
    st.apply Command(kind: ckClearSurvey)
    doAssert st.settle(not st.surveyInEffect and st.jobs.active.len == 0)
    st.showAt(ObnSgd)
    st.joinAt(ObnSgd, sps(Obn & ".s", Obn & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.survey.len == 2 and
      st.jobs.active.len == 0), "the station survey was not stored"
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == ObnReceivers,
      "an import of another survey stored the first survey's receivers"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 0") == 0,
      "a receiver of another survey was counted from the first survey's O file"
    discard st.shutdown()

  block other_stations:
    ## A survey with its own X file, imported while another survey's made O file
    ## is loaded, stores its own receivers, counted from its own O file.
    let config = root / "config-other"
    let job = root / "JobOther"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.show()
    st.joinLand()
    st.surveyStored()
    st.showAt(ObnSgd)
    st.joinAt(ObnSgd, sps(Obn & ".s", Obn & ".r", Obn & ".x"))
    st.surveyStored()
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == ObnReceivers,
      "an import of another survey stored the first survey's receivers"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources > 0") > 0,
      "the other survey's O file did not count a receiver"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 0") <
      ObnReceivers, "every receiver of the other survey was 0"
    discard st.shutdown()

  block drop_o_keeps:
    ## The counts are stored, the made O file is taken off the map, then the
    ## seismic file is opened again. The rematch must keep the counts.
    let config = root / "config-drop-o"
    let job = root / "JobDropO"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.show()
    let path = st.sessions[0].diskPath
    st.joinAt(path, sps(Land & ".s", Land & ".r", Land & ".x"),
      JoinOptions(multiComponent: true))
    st.surveyStored()
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 6") == 96
    let layer = st.madeId()
    doAssert layer != NoSurveyLayer, "the made O file was not loaded"
    st.apply Command(kind: ckUnloadSurvey, layer: layer)
    doAssert not madeLoaded(st), "the made O file was not unloaded"
    doAssert st.jobs.hold(db), "the records file could not be held"
    st.apply Command(kind: ckReopen, reopenPath: path)
    doAssert st.settle(said(st, "matching the survey again")), "the rematch did not start"
    doAssert not st.storeQueued(db), "rematching scheduled a survey fill"
    discard st.jobs.release(db)
    doAssert st.settle(not st.importing and st.jobs.active.len == 0),
      "the rematch did not end"
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources = 6") == 96,
      "dropping the made O file then rematching dropped template_sources"
    discard st.shutdown()

  removeDir(root)
  echo "tjobsurvey: ok"

when isMainModule: main()
