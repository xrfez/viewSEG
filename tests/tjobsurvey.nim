## Without extension precedence, the keep-level import refused long.p190.
## Without the per-file check an unnamed P1 replaced all three sources. Counting a P1
## record that names no shot as unread everywhere changed the count of the Merge sentence.
## Without the cleanup on open, obsolete P1 parts stayed in the survey. Without
## the notice for missing P1 originals, a held SPS file hid Import again.
## Deleting a P1 file that still owned source rows failed with FOREIGN KEY constraint failed.
## With no cleanup transaction, a refused part deletion left the first file deleted.
## Letting that refusal escape made the database unavailable. Listing the rolled-back
## legacy-only file as held hid Import again.
## Without the loading check, matching did not wait for the held files.
## An import populates held survey rows and template counts. Reopen builds the map
## from the held survey and preserves edits in the database. Clear empties the survey
## and template counts while keeping the shot log. Ordered imports and clears finish
## before Close, quit or project switch, and keep other survey requests out.
## Committing a failed receiver write left newly merged points behind.
## Accepting a second survey request during publication changed the pending survey.
## Using the receiver's actual index in jobReceiverRuns hid the X call at index 1
## from an index-2 lookup, while the stored station count still included both calls.
## With P1 grid positions held only in packed parts, the P1-only import left no source rows.
## Packing an unnamed card added metadata, and skipping the payload-size
## check consumed the cursor before refusing the block. Treating an angular P1 as a grid P1
## lost its angular source count. Superseding an incoming draft or a file with retained points
## refused publication. Skipping placement for grid P1 rows lost the layer's placement report.
## Keying a blank reshoot 0, not the S file's default index 1, held one shot of a P1 and an
## S file as two sources. Skipping gridless shots lost rows. Using angles for a mixed
## file drew an extra shot. Accepting unnamed grid cards invented a station. Reading
## other logical formats as P1 admitted a synthetic P2 shot. A lone ordinate in a row
## gave it an incomplete position. Keeping grid pairs in parts duplicated positions.
## With the format check in the read loop, a late non-survey file made a direct
## join parse the preceding S file twice and a project import parse it before refusing.
## Ignoring an open failure reported
## the wrong reason. Ignoring the chosen SPS kind dropped a readable project original.
## Skipping the relation field check passed an incomplete X to the geometry builder
## and hid its unread count in map loads and direct joins.
## Omitting the relation warning hid the count. Emitting it unconditionally warned
## about zero unread lines for a complete relation file.
## Without `d.close()` at the end of heldPointsAndRollback, the database stayed open until
## `main` returned (`fill` captures it, so it lives in main's closure environment), and on
## Windows the final removeDir failed with a sharing violation on held-survey.vsdb.
## Without the join refusal, "a CSV join request started work"; without the units
## refusal, "a CSV units request started work".

import std/[assertions, atomics, json, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
import viewSEG/core/[filekinds, filesystem, inbox, jobs, jobsurvey, ofile]
from viewSEG/core/app/surveyrequest import initSpsChoices, initSurveyFileSpec, initSurveyRequest
import viewSEG/core/records/[jobqueries, schema, storeprotocol, surveyparts, surveypoints]
from viewSEG/core/records/storethread import ask, newStoreThread, openStore, stop
import viewSEG/core/state {.all.}
import viewSEG/core/surveyjobs {.all.}
import viewSEG/core/store/db
from viewSEG/core/flows/survey import lookAtOriginals, submitSurveyFill
from viewSEG/core/relationcheck import jobReceiverSources
from viewSEG/remote/tools import Frontend, runCommand
import utils/[records, steps, waiting]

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
    st.jobs.active.len == 0),
    "the survey was not stored: " & $st.project.survey & " " & $st.project.doc.survey.len

proc fenceStore(st: var AppState) =
  let access = st.recordsAccess
  let stored = access.link.ask(fenceRequest(access.store), int(Patience.inMilliseconds))
  doAssert stored.kind == akOk, stored.why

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

const
  PrecheckSource = "precheck.s"
  PrecheckOther = "precheck-other.s"
  PrecheckUnread = "precheck-unread.r"

var
  sourceReads, readsBeforeSniff: Atomic[int]
  otherRead: Atomic[bool]

proc watchSurveyReads(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  let name = path.extractFilename
  if op == foOpen and name == PrecheckUnread:
    raiseOSError(OSErrorCode(13), path)
  if op == foRead and name == PrecheckOther:
    otherRead.store(true)

proc countSurveyParses(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase == "Reading " & PrecheckSource or phase.startsWith("reading " & PrecheckSource & " ("):
    discard sourceReads.fetchAdd(1)
    if not otherRead.load(): discard readsBeforeSniff.fetchAdd(1)

proc checkSurveyPreflight(root: string) =
  let source = root / PrecheckSource
  let other = root / PrecheckOther
  copyFile(Land & ".s", source)
  writeFile(other, "A text file with no survey records.\n")
  var failures: seq[string] = @[]
  for door in ["direct join", "project import", "remote join"]:
    var st = start(root / ("config-precheck-" & door))
    if door == "project import": st.openNew(root / "JobPrecheck")
    st.show()
    let before = st.joinReport.serial
    sourceReads.store(0)
    readsBeforeSniff.store(0)
    otherRead.store(false)
    setJobHook(countSurveyParses)
    setFsHook(watchSurveyReads)
    try:
      if door == "remote join":
        st.useLiveAgentLevel(alChange)
        var files = newJArray()
        for path in [source, other]: files.add %*{"path": path, "kind": "SPS"}
        var applied = false
        let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": files}),
          applied)
        doAssert applied and not parseJson(reply)["isError"].getBool, reply
      else:
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: sps(source, other))
      doAssert st.settle(st.joinReport.serial > before and not st.importing and
          st.jobs.active.len == 0)
    finally:
      setFsHook(nil)
      setJobHook(nil)
    doAssert st.said(PrecheckOther & " is not an SPS or SEG P1"), st.joinReport.words.join(" ")
    let expected = ord(door != "project import")
    if sourceReads.load() != expected or readsBeforeSniff.load() != 0:
      failures.add door & " parsed S " & $sourceReads.load() & " times (" &
        $readsBeforeSniff.load() & " before the refusal), expected " & $expected & " after the sniff"
    if door == "project import":
      doAssert st.joinReport.outcome == joFailed
      doAssert cell(st.recordsFile, "SELECT count(*) FROM survey_file") == 0
    else:
      doAssert st.joinReport.outcome == joJoined, st.joinReport.words.join(" ")
    discard st.shutdown()
  doAssert failures.len == 0, failures.join("; ")

  block csvRequests:
    var st = start(root / "config-precheck-table")
    st.show()
    doAssert st.settle(st.jobs.active.len == 0), "the open file jobs did not finish"
    let table = root / "stations.CSV"
    writeFile(table, "kind,line,point,x,y,z\nS,2001,101,2002585,499560,828\n")
    const refusal = "A survey must use SPS or SEG P1 files, so CSV tables cannot be read as a survey."
    let files = sps(source) & @[JoinFile(path: table, kind: jkSps)]
    let before = st.log.nextSerial
    let jobs = st.jobs.list.len
    let join = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
    doAssert st.jobs.list.len == jobs and st.joinReport.serial == join and
      st.joinUnderWay.job == NoJob,
      "a CSV join request started work"
    var messages: seq[string]
    for entry in st.log.since(before): messages.add entry.text
    doAssert messages == @[refusal], $messages
    let unitsAt = st.log.nextSerial
    st.apply Command(kind: ckSurveyUnits, unitsOf: files)
    doAssert st.jobs.list.len == jobs and st.heads.len == 0, "a CSV units request started work"
    messages.setLen 0
    for entry in st.log.since(unitsAt): messages.add entry.text
    doAssert messages == @[refusal], $messages
    discard st.shutdown()

  block missingAndUnreadableFiles:
    var st = start(root / "config-precheck-files")
    st.show()
    let gone = root / "precheck-gone.r"
    let unread = root / PrecheckUnread
    copyFile(Land & ".r", unread)
    setFsHook(watchSurveyReads)
    try:
      st.joinAt(Shots, sps(source, gone, unread))
    finally:
      setFsHook(nil)
    doAssert st.said("there is no file " & gone), st.joinReport.words.join(" ")
    doAssert st.said(PrecheckUnread & " cannot be read"), st.joinReport.words.join(" ")
    discard st.shutdown()

  block chosenFormat:
    var st = start(root / "config-precheck-chosen")
    st.openNew(root / "JobPrecheckChosen")
    var card = ""
    for line in lines(source):
      if line.startsWith("S"):
        card = line
        break
    doAssert card.len == 80
    card[0] = 'A'
    let forced = root / "forced.stations"
    writeFile(forced, "Survey title\n" & card)
    let choices = initSpsChoices(revision = sps21, headerLines = 1, readAs = sraSources)
    st.apply Command(kind: ckJoin, joinFiles: @[
      JoinFile(path: forced, kind: jkSps, choices: some(choices))])
    doAssert st.settle(st.joinReport.serial > 0 and not st.importing and st.jobs.active.len == 0)
    doAssert st.joinReport.outcome == joMapOnly, "the pre-check refused the chosen SPS kind: " &
      st.joinReport.words.join(" ")
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 1
    discard st.shutdown()

proc main*() =
  doAssert fileExists(Land & ".s") and fileExists(Land & ".r") and fileExists(Land & ".x") and
    fileExists(Shots) and fileExists(Obn & ".s") and fileExists(Obn & ".r") and
    fileExists(Obn & ".x") and fileExists(ObnSgd), "samples are not there"
  let root = getTempDir() / ("viewseg-jobsurvey-" & $getCurrentProcessId())
  removeDir(root)
  createDir(root)
  let csv = root / "two.csv"
  writeFile(csv, Csv)

  checkSurveyPreflight(root)

  block relationSelection:
    let mixed = root / "mixed.r"
    let complete = root / "complete.ops"
    writeFile(mixed, readFile(Land & ".r") & "\nX\n")
    copyFile(Land & ".x", complete)
    let warning = "mixed.r has 1 unread line missing required X/O fields."
    block mapLoad:
      var st = start(root / "config-relation-map")
      defer: discard st.shutdown()
      st.apply Command(kind: ckLoadSurvey, paths: @[mixed, complete])
      doAssert st.settle(st.jobs.active.len == 0)
      let layer = st.survey.findFile(mixed)
      let companion = st.survey.findFile(complete)
      doAssert layer >= 0 and not st.survey.layers[layer].suppliesX and companion >= 0 and
        st.survey.layers[companion].oRecords > 0, "map load staged an incomplete X or lost O"
      doAssert st.said(warning), "map load omitted the unread relation count"
      doAssert not st.said("complete.ops has 0 unread lines"), "complete O got an unread warning"
    block directJoin:
      var st = start(root / "config-relation-join")
      defer: discard st.shutdown()
      st.show()
      st.useLiveAgentLevel(alChange)
      var applied = false
      let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": [
        {"path": mixed}, {"path": absolutePath(Land & ".s")},
        {"path": absolutePath(Land & ".x")}, {"path": complete}]}), applied)
      doAssert applied and not parseJson(reply)["isError"].getBool, reply
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing and st.jobs.active.len == 0)
      doAssert st.joinReport.outcome == joJoined, "an incomplete X counted as a second supplier"
      doAssert st.said(warning), "direct join omitted the unread relation count"
    block geometryRebuild:
      let request = initSurveyRequest(@[initSurveyFileSpec(mixed, fkSpsReceiver),
        initSurveyFileSpec(complete, fkSpsReceiverRelation)])
      let box = initInbox()
      let poster = box.poster
      let jobs = initJobs()
      let id = jobs.submit(JobSpec(title: "Read the survey originals"),
        proc (ctx: JobContext) {.gcsafe.} =
        let g = readGeometry(request, [], ctx, poster)
        doAssert not toSeq(g.log).anyIt("without a usable record" in it.msg),
          "geometry rebuild received an incomplete X"
        doAssert g.table.receivers.len == 96 and g.relationCount(rdReceiver) > 0)
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error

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
        st.jobs.active.len == 0), "indexed receiver survey was not stored"
      st.fenceStore()
      let db = st.recordsFile
      doAssert cell(db, "SELECT count(*) FROM job_receiver") == 1,
        "receiver indices " & $indices & " should share one job row"
      let stored = cell(db, "SELECT template_sources FROM job_receiver WHERE line=10 AND point=20")
      doAssert cell(db, "SELECT count(DISTINCT file) FROM survey_part WHERE kind='o'") == 1,
        "the X file should produce one O file"
      let survey = st.projectSurvey()
      doAssert survey != nil, "the held survey was not made into the project's map"
      let calls = survey[].jobReceiverSources(stationKey(receiver.line, receiver.point, 2))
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
    doAssert not st.project.surveyHeld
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

  block commandP190:
    var st = start(root / "config-command-p190")
    defer: discard st.shutdown()
    st.openNew(root / "Project-p190")
    let path = root / "long.p190"
    let cards = repeat("H" & repeat(' ', 79) & "\n", 60)
    writeFile(path, cards & readFile(Land & ".p1"))
    st.useLiveAgentLevel(alKeep)
    var applied = false
    let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": [
      {"path": path, "kind": "SPS"}]}), applied)
    doAssert applied and not parseJson(reply)["isError"].getBool, reply
    doAssert st.settle(st.joinReport.serial > 0 and st.jobs.active.len == 0)
    doAssert st.joinReport.outcome == joMapOnly, "keep-level import refused long.p190"
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 6,
      "keep-level import lost long.p190 shotpoints"
    let layer = st.survey.findFile(path)
    doAssert layer >= 0 and st.survey.layers[layer].kind == fkP1
    let records = st.recordsFile
    removeFile(path)
    discard st.shutdown()
    st = start(root / "config-command-p190")
    st.apply Command(kind: ckOpenProject, projectPath: root / "Project-p190")
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    doAssert st.recordsFile == records and st.survey.findFile(path) >= 0
    doAssert st.survey.layers[st.survey.findFile(path)].kind == fkP1,
      "reopen lost long.p190's kind after its original was removed"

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
    doAssert cell(db, "SELECT count(*) FROM survey_part") == 0
    st.useLiveAgentLevel(alKeep)
    let before = st.joinReport.serial
    applied = false
    let kept = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": files}),
      applied)
    doAssert applied and not parseJson(kept)["isError"].getBool, kept
    doAssert st.settle(st.joinReport.serial > before and not st.importing and st.jobs.active.len == 0)
    doAssert st.project.surveyHeld, "the keep-level import left no held survey"
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") > 0
    doAssert cell(db, "SELECT count(*) FROM preplot_source") > 0
    doAssert cell(db, "SELECT count(*) FROM survey_part WHERE kind='o'") > 0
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
    let x = readSps(Land & ".x")
    var geometry = initSurveyGeometry()
    geometry.addSps(x)
    doAssert writeSps(deriveOFile(geometry, x).file, oFile).len == 0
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
    doAssert st.settle(st.jobs.active.len == 0)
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
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE loaded_sources=7") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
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
    doAssert cell(st.recordsFile, "SELECT count(*) FROM survey_file WHERE contents='O'") == 1 and
      cell(st.recordsFile, "SELECT count(*) FROM survey_file WHERE name='second.ops'") == 1
    doAssert cell(st.recordsFile, "SELECT template_sources FROM job_receiver " &
      "WHERE line=1001 AND point=101") == 1, "discarded O counted its shot"
    let layer = st.survey.findFile(second)
    doAssert layer >= 0 and $st.survey.layers[layer].kind == "SPS O",
      "the held O file lost its receiver-domain label"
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
    var st = start(root / "config-held-station-file")
    st.openNew(root / "JobHeldStationFile")
    st.show()
    st.joinAt(Shots, sps(Land & ".s", Land & ".r", savedSource, savedReceiver))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE easting=2002588") == 1
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver WHERE easting=2000003") == 1
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96
    discard st.shutdown()

  block p1Survey:
    let p1Path = root / "grid.p1"
    let sPath = root / "grid.s"
    let anglesPath = root / "angles.p1"
    const p1Head = "H0100 P1/90\nH1500 Geodetic datum as plotted WGS 84\n"
    var shot = initP1Record()
    (shot.lineName, shot.point, shot.reshoot) = ("2001", 101.0, 'A')
    (shot.easting, shot.northing) = (500010.0, 6000000.0)
    (shot.latitude, shot.longitude) = (43.0, -110.0)
    (shot.dayOfYear, shot.hour, shot.minute, shot.second) = (17, 12, 30, 59)
    let first = encodeP1(shot)
    shot.easting = 500019
    let repeat = encodeP1(shot)
    (shot.point, shot.easting) = (102.0, 500020.0)
    shot.reshoot = ' '
    let second = encodeP1(shot)
    var unnamed = initP1Record()
    (unnamed.latitude, unnamed.longitude) = (43.0, -110.0)
    let p1Text = p1Head & @[first, repeat, second, encodeP1(unnamed)].join("\n") & "\n"
    writeFile(p1Path, p1Text)
    (shot.point, shot.easting, shot.northing) = (104.0, NaN, NaN)
    writeFile(anglesPath, p1Head & encodeP1(shot) & "\n")
    let mixedPath = root / "mixed.p1"
    shot.point = 102
    shot.easting = 500020
    writeFile(mixedPath, p1Head & first & "\n" & encodeP1(shot) & "\n")
    shot.easting = NaN
    let overlapPath = root / "overlap.p1"
    shot.point = 101
    shot.reshoot = 'A'
    writeFile(overlapPath, p1Head & encodeP1(shot) & "\n")
    let emptyPath = root / "empty.p1"
    (unnamed.easting, unnamed.northing) = (500099.0, 6000000.0)
    writeFile(emptyPath, p1Head & encodeP1(unnamed) & "\n")
    var source = initSpsPoint(pkSource)
    (source.line, source.point, source.index) = (2001.0, 101.0, 2)
    (source.easting, source.northing) = (500030.0, 6000000.0)
    var extra = source
    (extra.point, extra.easting) = (103.0, 500040.0)
    var blank = source
    (blank.point, blank.index, blank.easting) = (102.0, 1, 500025.0)
    let headers = @[SpsHeader(code: "00", description: "SPS format version num.",
      data: "SPS 2.1;")]
    doAssert writeSps(SpsFile(headers: headers, points: @[source, blank, extra]), sPath).len == 0

    let xPath = root / "grid.x"
    let relation = SpsRelation(recordType: 'X', fieldRecord: 1, recordIncrement: 1,
      instrumentCode: '1', srcLine: 2001, srcPoint: 101, srcIndex: 2, fromChannel: 1,
      toChannel: 1, channelIncrement: 1, rcvLine: 10, fromReceiver: 20, toReceiver: 20, rcvIndex: 1)
    doAssert writeSps(SpsFile(headers: headers, relations: @[relation]), xPath).len == 0
    let field = root / "p1shots"
    createDir(field)
    var writer = openSeismicWriter(field / "shot.sgy",
      SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var key = initTraceKeys()
    (key.record, key.channel, key.intervalUs, key.status) = (1.0, 1.0, 2000.0, tsLive)
    writer.writeTrace(key, [1.0'f32, 2.0'f32])
    doAssert writer.close().len == 0

    let p1 = JoinFile(path: p1Path, kind: jkP1)
    let spsFile = JoinFile(path: sPath, kind: jkSps)
    proc waitImport(st: var AppState; before: int) =
      doAssert st.settle(st.joinReport.serial > before and not st.importing and
        st.jobs.active.len == 0), "P1 import did not finish"
      doAssert st.joinReport.outcome in {joMapOnly, joJoined}, st.joinReport.words.join(" ")
      doAssert st.project.survey == srLoaded, st.project.surveyNote

    proc importFiles(st: var AppState; files: varargs[JoinFile]) =
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @files)
      st.waitImport(before)

    proc checkSource(st: AppState; point, x: int; index = 2'i16) =
      let station = Station(line: 2001, point: float64(point), index: index)
      let key = stationKey(station.line, station.point, station.index)
      let survey = st.projectSurvey()
      doAssert survey != nil and key in survey[].table.sources and
        survey[].table.sources[key].x == float64(x), "held geometry disagrees at " & $point
      var found = 0
      for layer in st.survey.layers:
        let at = layer.stationPoint(prSource, station)
        if at >= 0:
          inc found
          doAssert layer.points[prSource].index.x(at) == float64(x),
            "map source disagrees at " & $point
          doAssert layer.placed.points == layer.points[prSource].len,
            "held P1 source rows bypassed placement"
      doAssert found == 1, "expected one map source at " & $point
      var given = 0
      for layer in st.survey.layers:
        if layer.origin == loSurveyFile: given += layer.counts[prSource].given
      doAssert given == st.project.doc.store.sources, "the map and the held count disagree"
      doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source WHERE line=2001 AND point=" &
        $point & " AND idx=" & $index & " AND easting=" & $x & " AND northing=6000000") == 1,
        "held source row disagrees at " & $point

    proc checkGather(st: var AppState; expected: float64) =
      st.importFiles(JoinFile(path: xPath, kind: jkSps))
      st.apply Command(kind: ckBrowse, paths: @[field])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == field)
      st.apply Command(kind: ckReceiverGather, gatherLine: 10, gatherPoint: 20, gatherComponent: -1)
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.anyIt(it.gathered)),
        "the mixed survey did not give a receiver gather"
      let gather = st.sessions.filterIt(it.gathered)[0]
      doAssert gather.file.index.keys.len == 1
      let x = gather.file.index.keys[0].srcX
      doAssert x == expected or (x.isNaN and expected.isNaN),
        "receiver gather source " & $x & " expected " & $expected
      st.apply Command(kind: ckClose, file: gather.id)
      doAssert st.settle(st.jobs.active.len == 0 and not st.sessions.anyIt(it.gathered))

    block logicalFormats:
      var parsed = ParsedSurveyFile()
      var details = 0
      proc countPart(part: sink SurveyPart; relations: openArray[SpsRelation]) =
        details += part.records
      let foreign = PLogicalFile(format: pfP2, records: @[shot])
      doAssert parsed.stageP1(P1File(files: @[foreign]), countPart) == 0
      doAssert parsed.points[spSource].len == 0 and details == 0, "accepted P2 card"

      var line = initP1Record()
      line.lineName = "only line"
      var point = initP1Record()
      point.pointName = "only point"
      let named = PLogicalFile(format: pfP1, records: @[line, point, unnamed])
      doAssert parsed.stageP1(P1File(files: @[named]), countPart) == 1, "unnamed record not told"
      doAssert parsed.points[spSource].len == 2 and details == 2, "wrong named shots"
      doAssert parsed.points[spSource][1].pointName == point.pointName
      doAssert parsed.unread == 0, "a P1 record naming no shot was counted unread on Merge"
      var partial = shot
      partial.northing = 12
      doAssert parsed.stageP1(P1File(files: @[PLogicalFile(format: pfP1,
        records: @[unnamed, partial])]), countPart) == 1
      doAssert parsed.points[spSource][^1].easting.isNone and
        parsed.points[spSource][^1].northing.isNone, "incomplete grid position"

    block sourceMerges:
      var st = start(root / "config-source-merges")
      defer: discard st.shutdown()
      st.openNew(root / "SourceMerges")
      for path in [mixedPath, emptyPath, overlapPath, anglesPath, p1Path]:
        let file = JoinFile(path: path, kind: jkP1)
        for p1First in false..(path != emptyPath):
          for overwrite in [false, true]:
            let before = st.joinReport.serial
            let firstFile = if p1First: file else: spsFile
            let lastFile = if p1First: spsFile else: file
            st.apply Command(kind: ckJoin, joinFiles: @[firstFile], overwrite: true)
            st.waitImport(before)
            let serial = st.joinReport.serial
            st.apply Command(kind: ckJoin, joinFiles: @[lastFile], overwrite: overwrite)
            if overwrite and path == emptyPath:
              doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
              doAssert st.joinReport.outcome == joFailed, "unnamed P1 replaced sources"
              doAssert "1 unread line" in st.joinReport.words.join(" ")
            else:
              st.waitImport(serial)
            let onlyP1 = overwrite and not p1First and path != emptyPath
            let expected =
              if onlyP1:
                if path in [anglesPath, overlapPath]: 1
                else: 2
              elif not overwrite and path == anglesPath: 4
              else: 3
            let missing = ord(path == mixedPath and not p1First)
            var given, drawn = 0
            for layer in st.survey.layers:
              if layer.origin == loSurveyFile:
                given += layer.counts[prSource].given
                drawn += layer.points[prSource].len
            let db = st.recordsFile
            let rows = cell(db, "SELECT count(*) FROM preplot_source")
            let absent = cell(db, "SELECT count(*) FROM preplot_source " &
              "WHERE easting IS NULL AND northing IS NULL")
            let label = path.extractFilename & " first=" & $p1First & " overwrite=" & $overwrite
            doAssert rows == expected and st.project.doc.store.sources == expected and
              given == expected and drawn == expected - missing and absent == missing, label
            let x =
              if p1First: 500030.0
              elif path in [mixedPath, p1Path]: 500010.0
              elif path == overlapPath: -110.0
              elif onlyP1: NaN
              else: 500030.0
            st.checkGather(x)

    block p1AloneAndUpdate:
      let job = root / "JobP1Survey"
      var st = start(root / "config-p1-survey")
      defer: discard st.shutdown()
      st.openNew(job)
      st.importFiles(p1)
      let db = st.recordsFile
      doAssert cell(db, "SELECT count(*) FROM preplot_source") == 2,
        "P1 alone did not hold two source rows"
      doAssert st.project.doc.store.sources == 2, "P1 source counts included packed metadata"
      doAssert st.said("1 with conflicting positions"), "P1 repeat was not reported"
      doAssert st.said("0 unread lines"), "Merge counted a P1 record naming no shot unread"
      doAssert cell(db, "SELECT count(*) FROM survey_file WHERE contents='S'") == 1,
        "P1 metadata listed the same kind twice"
      readDb(db, proc (d: Database) =
        let id = d.prepare("SELECT id FROM survey_file WHERE name='grid.p1'")
        doAssert id.step()
        let info = d.surveyPartPage(id.columnInt(0)).get.part
        doAssert info.kind == spP1Info and info.records == 3,
          "P1 metadata included an unnamed record"
        var cursor = initBlockCursor(info.data)
        doAssertRaises DamagedPartError:
          discard cursor.readP1Info(100)
        let record = cursor.readP1Info(uint32(info.records)).records[0]
        doAssert record.easting.isNaN and record.northing.isNaN, "P1 parts duplicated grid positions"
        doAssert (record.reshoot, record.latitude, record.longitude) == ('A', 43.0, -110.0)
        doAssert (record.dayOfYear, record.hour, record.minute, record.second) == (17, 12, 30, 59))
      st.checkSource(101, 500010)
      st.checkSource(102, 500020, 1)

      (shot.point, shot.easting, shot.northing, shot.reshoot) = (101.0, 500050.0, 6000000.0, 'A')
      writeFile(p1Path, p1Head & encodeP1(shot) & "\n")
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer)
      let before = st.joinReport.serial
      st.apply Command(kind: ckUpdateSurvey)
      st.waitImport(before)
      doAssert st.project.doc.store.sources == 2, "Update lost the omitted P1 source"
      st.checkSource(101, 500050)
      st.checkSource(102, 500020, 1)
      writeFile(p1Path, readFile(mixedPath))
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer)
      let serial = st.joinReport.serial
      st.apply Command(kind: ckUpdateSurvey)
      st.waitImport(serial)
      doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE point=102 AND " &
        "easting IS NULL AND northing IS NULL") == 1, "Update retained a stale position"
      st.checkSource(101, 500010)
      st.checkGather(500010)
      writeFile(p1Path, p1Text)

    for p1First in [true, false]:
      let suffix = $p1First
      let job = root / ("JobMixedP1" & suffix)
      var st = start(root / ("config-mixed-p1-" & suffix))
      defer: discard st.shutdown()
      st.openNew(job)
      if p1First:
        st.importFiles(p1)
        st.importFiles(spsFile)
      else:
        st.importFiles(spsFile)
        st.importFiles(p1)
      let db = st.recordsFile
      doAssert cell(db, "SELECT count(*) FROM preplot_source") == 3,
        "mixing P1 and S lost a source"
      doAssert st.project.doc.store.sources == 3, "mixed sources were miscounted"
      st.checkSource(101, if p1First: 500030 else: 500010)
      st.checkSource(102, if p1First: 500025 else: 500020, 1)
      st.checkSource(103, 500040)
      doAssert cell(db, "SELECT count(*) FROM survey_part p JOIN survey_file f ON p.file=f.id " &
        "WHERE f.name='grid.p1'") > 0, "mixing P1 and S lost the P1 parts"

      st.importFiles(JoinFile(path: anglesPath, kind: jkP1))
      doAssert cell(db, "SELECT count(*) FROM preplot_source") == 4,
        "angles-only P1 did not add a source row"
      doAssert cell(db, "SELECT count(*) FROM preplot_source WHERE point=104 AND " &
        "idx=1 AND easting=-110 AND northing=43") == 1, "missing longitude and latitude"
      doAssert cell(db, "SELECT count(*) FROM survey_part p JOIN survey_file f ON p.file=f.id " &
        "WHERE f.name='angles.p1'") > 0, "angles-only P1 lost its parts"
      doAssert st.project.doc.store.sources == 4, "angles-only shotpoint was not counted once"
      let layer = st.survey.findFile(anglesPath)
      doAssert layer >= 0 and st.survey.layers[layer].points[prSource].len == 1,
        "angles-only P1 lost its map source"
      st.checkSource(102, if p1First: 500025 else: 500020, 1)
      st.checkSource(103, 500040)
      st.importFiles(JoinFile(path: anglesPath, kind: jkP1))
      doAssert st.project.doc.store.sources == 4, "reimport counted the same P1 original twice"

      st.checkGather(if p1First: 500030.0 else: 500010.0)

      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[p1], overwrite: true)
      st.waitImport(before)
      doAssert st.project.doc.store.sources == 2 and st.project.doc.store.relations == 0,
        "P1 overwrite kept earlier files"
      st.checkSource(101, 500010)
      st.checkSource(102, 500020, 1)

    block p1AgentAndImportAgain:
      let job = root / "JobP1Again"
      var st = start(root / "config-p1-agent")
      st.openNew(job)
      st.useLiveAgentLevel(alKeep)
      var applied = false
      let reply = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": [
        {"path": p1Path, "kind": "SEG P1"}, {"path": anglesPath, "kind": "SEG P1"}]}), applied)
      doAssert applied and not parseJson(reply)["isError"].getBool, reply
      st.waitImport(0)
      doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 3
      st.checkSource(101, 500010)
      st.flushFiles()
      discard st.shutdown()

      var again = start(root / "config-p1-again")
      defer: discard again.shutdown()
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.recordsReady and again.jobs.active.len == 0)
      doAssert again.surveyNotice.len > 0, "the P1 original was not offered for Import again"
      let before = again.joinReport.serial
      again.apply Command(kind: ckImportAgain)
      again.waitImport(before)
      doAssert again.project.doc.store.sources == 3, "Import again miscounted the P1 sources"
      again.checkSource(101, 500010)
      again.checkSource(102, 500020, 1)
      again.checkGather(500010)

    for (withSps, keepP1Rows, refuseFirstCleanup) in [
        (false, false, false), (true, false, false), (true, true, false), (true, true, true)]:
      let suffix = $withSps & "-" & $keepP1Rows & "-" & $refuseFirstCleanup
      let job = root / ("OldShots" & suffix)
      let config = root / ("old-shots-" & suffix)
      var st = start(config)
      st.openNew(job)
      st.importFiles(p1, JoinFile(path: anglesPath, kind: jkP1))
      if withSps: st.importFiles(spsFile)
      st.flushFiles()
      let path = st.recordsFile
      discard st.shutdown()
      proc reopen(st: var AppState) =
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.recordsStatus.state in {ssReady, ssUnavailable} and
          st.jobs.active.len == 0 and (st.recordsStatus.state == ssUnavailable or
              not st.surveyBusy)),
          "the project did not finish opening"
        doAssert st.recordsReady, st.recordsStatus.why

      block oldParts:
        let db = open(path, RecordsAppId, Migrations)
        db.transaction:
          if not keepP1Rows:
            db.exec "DELETE FROM preplot_source WHERE file IN " &
              "(SELECT id FROM survey_file WHERE kind='p1')"
          db.exec "UPDATE survey_part SET kind='p1' WHERE kind='p1info'"
          db.exec "INSERT INTO survey_part(file,n,kind,records,hash,data) " &
            "SELECT file,n+1,'p1angles',records,0,X'' FROM survey_part WHERE kind='p1'"
      if keepP1Rows and not refuseFirstCleanup:
        block readonlyOpen:
          let box = initInbox()
          let th = newStoreThread(box.poster())
          defer: doAssert th.stop()
          for _ in 1..2:
            let id = th.openStore(path, skProject, dmReadOnly)
            let reply = th.ask(Request(store: id, kind: rqHeldSurveyFiles), 10_000)
            doAssert reply.kind == akOk and reply.surveyCounts.sources == 4, reply.why
            doAssert cell(path, "SELECT count(*) FROM survey_part") == 4,
              "a read-only open changed the obsolete parts"
            doAssert cell(path, "SELECT count(*) FROM survey_file WHERE kind='p1'") == 2,
              "a read-only open changed the P1 files"
            doAssert th.ask(closeRequest(id), 10_000).kind == akOk

      if refuseFirstCleanup:
        block refuseCleanup:
          let db = open(path, RecordsAppId, Migrations)
          db.exec """
            CREATE TRIGGER refuse_p1_cleanup BEFORE DELETE ON survey_part
            WHEN OLD.kind='p1angles' AND OLD.file IN
              (SELECT id FROM survey_file WHERE name='angles.p1')
            BEGIN
              SELECT CASE WHEN EXISTS (SELECT 1 FROM survey_file WHERE name='grid.p1')
                THEN RAISE(ABORT,'expected the legacy-only file to have been deleted') END;
              SELECT RAISE(FAIL,'legacy P1 cleanup refused');
            END;
            """
        block openWithRefusal:
          var back = start(config)
          defer: discard back.shutdown()
          back.reopen()
          doAssert back.said("legacy P1 cleanup refused"), "cleanup did not reach the failing write"
          doAssert cell(path, "SELECT count(*) FROM survey_part") == 4,
            "the failed cleanup changed the obsolete parts"
          doAssert cell(path, "SELECT count(*) FROM survey_file WHERE kind='p1'") == 2,
            "the failed cleanup changed the P1 files"
          doAssert back.project.doc.store.sources == 4, "the failed cleanup hid held sources"
          doAssert "Import again" in back.surveyNotice, "the failed cleanup hid Import again"
        block allowCleanup:
          let db = open(path, RecordsAppId, Migrations)
          db.exec "DROP TRIGGER refuse_p1_cleanup"

      for reopenAgain in [false, true]:
        var back = start(config)
        defer: discard back.shutdown()
        back.reopen()
        doAssert cell(path, "SELECT count(*) FROM survey_part") == 0, "obsolete P1 parts"
        doAssert back.project.doc.unheld.len == (if keepP1Rows: 1 else: 2) and
          back.project.doc.unheld.allIt(it.kind == jkP1), "missing P1 originals"
        doAssert back.project.doc.store.sources == (if keepP1Rows: 4 elif withSps: 3 else: 0)
        if withSps:
          back.checkSource(101, 500030)
          back.checkSource(103, 500040)
        if keepP1Rows:
          doAssert cell(path,
            "SELECT count(*) FROM preplot_source p JOIN survey_file f ON p.file=f.id " &
            "WHERE f.name='angles.p1' AND p.point=104 AND p.easting=-110 AND p.northing=43") == 1,
            "the cleanup lost or moved a held P1 source"
        let notice = back.surveyNotice
        doAssert "SEG P1" in notice and notice.count("Import again") == 1, "missing P1 notice"
        if reopenAgain:
          let serial = back.joinReport.serial
          back.apply Command(kind: ckImportAgain)
          back.waitImport(serial)
          doAssert back.surveyNotice.len == 0 and back.project.doc.unheld.len == 0
          doAssert back.project.doc.store.sources == (if withSps: 4 else: 3)
          back.checkSource(101, 500010)
          back.checkSource(102, 500020, 1)
          if withSps: back.checkSource(103, 500040)
          back.checkGather(500010)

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
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM preplot_source") == 6
    st.flushFiles()
    discard st.shutdown()
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.project.survey == srLoaded and again.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 96
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96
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

  for quitting in [false, true]:
    let config = root / ("config-import-mail-" & $quitting)
    let job = root / ("JobImportMail-" & $quitting)
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert st.jobs.hold(db)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srKeeping and st.importing)
    let importJob = st.jobs.active.filterIt(it.spec.title == "Import the survey")[0].id
    discard st.jobs.release(db)
    doAssert waitUntil(st.jobs.info(importJob).get.state == jsDone), "the import did not commit"
    if not quitting:
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.flushFiles()
    discard st.shutdown()
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.jobs.active.len == 0)
    doAssert again.survey.layers.anyIt(it.points[prReceiver].len == 96),
      (if quitting: "Quit" else: "Close") & " forgot the committed survey before taking its mail"
    discard again.shutdown()

  block switchDuringPublication:
    let config = root / "config-switch-import"
    let job = root / "JobSwitchImport"
    var st = start(config)
    st.openNew(job)
    installSteps()
    const storing = "Storing the survey"
    holdStep(storing)
    let next = root / "JobSwitchImportNext"
    try:
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
      doAssert st.settle(inStep(storing).len == 1), "the import did not reach publication"
      st.apply Command(kind: ckNewProject, projectPath: next)
      doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith("Make the project") and
        it.spec.title.endsWith("JobSwitchImportNext") and it.state == jsDone))
      doAssert st.project.dir == job, "project switch overtook a publishing survey import"
    finally:
      releaseStep(storing)
    doAssert st.settle(st.project.dir == next)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.project.dir == job and st.jobs.active.len == 0)
    doAssert st.survey.layers.anyIt(it.points[prReceiver].len == 96),
      "project switch forgot the published receiver rows"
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
    doAssert cell(db, "SELECT count(*) FROM preplot_receiver") == 0, "Close left receiver rows"
    st.flushFiles()
    discard st.shutdown()


  block importDuringClear:
    var st = start(root / "config-clear-busy")
    let job = root / "JobClearBusy"
    st.openNew(job)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    let db = st.recordsFile
    doAssert st.jobs.hold(db)
    st.apply Command(kind: ckClearSurvey)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s"))
    let refused = st.said(Busy)
    discard st.jobs.release(db)
    doAssert refused, "Import was accepted during Clear"
    doAssert st.settle(st.jobs.active.len == 0 and not st.importing)
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 0
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_source") == 0
    discard st.shutdown()

  block requestsDuringPublication:
    let job = root / "JobBusyPublication"
    var st = start(root / "config-busy-publication")
    st.openNew(job)
    installSteps()
    const storing = "Storing the survey"
    holdStep(storing)
    try:
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r"))
      doAssert st.settle(inStep(storing).len == 1), "R did not reach publication"
      for cmd in [Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s")),
          Command(kind: ckClearSurvey), Command(kind: ckUpdateSurvey),
          Command(kind: ckLoadSurvey, paths: @[Land & ".s"])]:
        let before = st.log.nextSerial
        st.apply cmd
        var refused = false
        for e in st.log.since(before): refused = refused or e.text == Busy
        doAssert refused, $cmd.kind & " was accepted during R publication"
      for cmd in [Command(kind: ckOpen, paths: @[Land & ".s"]),
          Command(kind: ckBrowse, paths: @[Land & ".s"], origin: coAgent),
          Command(kind: ckShowFile, panel: MainPanel, path: Land & ".s", origin: coAgent)]:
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
      releaseStep(storing)
    doAssert st.settle(st.project.survey == srLoaded and not st.importing and st.jobs.active.len == 0)
    doAssert not st.survey.layers.anyIt(it.points[prSource].len == 6)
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
    block:
      let d = open(st.recordsFile, RecordsAppId, Migrations)
      d.exec "UPDATE preplot_receiver SET elevation=-10"
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".s", Land & ".x"))
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(st.recordsFile, "SELECT count(*) FROM preplot_receiver WHERE elevation=-10") == 96,
      "S+X rewrote the accepted R rows"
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
    var d = open(path, RecordsAppId, Migrations)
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
    d.close() # `fill` keeps `d` alive until main returns: Windows cannot remove an open file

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
      again.shotTableView != nil and again.jobs.active.len == 0),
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

  block missingDatabase:
    let job = root / "JobMissingDatabase"
    var original = start(root / "config-original-database")
    original.openNew(job)
    original.apply Command(kind: ckJoin, joinFile: NoSession,
      joinFiles: sps(Land & ".r", Land & ".s"))
    doAssert original.settle(original.project.survey == srLoaded and original.jobs.active.len == 0)
    original.flushFiles()
    discard original.shutdown()
    var st = start(root / "config-fresh-database")
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.project.dir == job and st.recordsReady and st.jobs.active.len == 0)
    let db = st.recordsFile
    # The document still names the two files the new database lacks; nothing is restored.
    doAssert st.project.survey == srNone and st.survey.layers.len == 0 and
      not st.project.surveyHeld and st.project.doc.unheld.len == 2,
      "the new database unexpectedly restored survey layers"
    doAssert st.jobs.list.allIt(it.spec.title != fillSurveySpec(db).title),
      "opening a project with a new database submitted a survey fill"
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

  block close_while_queued:
    let config = root / "config-queue"
    let job = root / "JobQueue"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert st.jobs.hold(db), "the records file could not be held"
    st.apply Command(kind: ckJoin, joinFiles: sps(Land & ".s", Land & ".r", Land & ".x"))
    doAssert st.settle(st.storeQueued(db)), "the import was not held queued"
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
    doAssert st.projectSurveyLoading, "matching did not wait for the held files"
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

  block carried_rematch:
    ## Reopening seismic carries the match against the held X and O.
    var st = start(root / "config-carried")
    st.openNew(root / "JobCarried")
    let db = st.recordsFile
    st.show()
    let path = st.sessions[0].diskPath
    st.joinAt(path, sps(Land & ".s", Land & ".r", Land & ".x"),
      JoinOptions(multiComponent: true))
    st.surveyStored()
    let imports = st.jobs.list.countIt(it.spec.title.startsWith("Import the survey"))
    st.apply Command(kind: ckReopen, reopenPath: path)
    doAssert st.settle(st.said("matching the survey again") and st.jobs.active.len == 0 and
      st.joins.anyIt(it.session == st.sessionAt(path))),
      "the reopened seismic file did not rematch the held survey"
    doAssert st.jobs.list.countIt(it.spec.title.startsWith("Import the survey")) == imports,
      "a carried rematch imported the survey again"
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
    doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
    doAssert cell(db, "SELECT count(*) FROM job_receiver") == 96 + ObnReceivers,
      "a merge lost receivers from the earlier survey"
    doAssert cell(db, "SELECT count(*) FROM survey_file WHERE contents='X'") == 1
    doAssert cell(db, "SELECT count(*) FROM survey_file WHERE name='land.x'") == 0
    doAssert cell(db, "SELECT count(*) FROM job_receiver WHERE template_sources > 0") > 0,
      "the other survey's O file did not count a receiver"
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
