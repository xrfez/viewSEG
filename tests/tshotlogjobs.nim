## A shot log is read on a background job, and held on the application state.
##
## The job refuses a file over 256 MiB without opening it, and a cancel
## leaves the sink empty. A failed read is one sentence. With no project a
## log fills a shot table for this run only and is not stored; in a project whose database cannot be
## opened it is kept for the session too, with a warning. In a project the log reaches the
## shot table and nothing else: no copy under `shotlogs/` and no entry in the project
## document. A cell edit, its undo and its redo are written to the table; with the
## input file gone, a close and open brings the edited cell and the measured position
## back from the table, and loads no log. The file it was imported from is not modified.
## The project remembers the last column map. An import with no map given uses
## it when the file has the same columns and, with a header, the same names;
## a guess is used otherwise, and the completion sentence is only said when
## the remembered map was used. A header name longer than a shot log's name,
## after trimming, is not remembered and does not match. No project remembers nothing:
## an import with no map there guesses again.
##
## Seen to fail: with the cap refusal shortened, `over_the_cap` rejected
## "big.csv is too large."; with the copy saved again after an import
## (the loaded log's save), `table_edit_survives_reopen` rejected "a copy of the log was
## written"; with the stored copies loaded at reopen, it rejected "a log was loaded at
## reopen"; with the remembered map not applied, `remembered_map_on_the_job`
## rejected `usedLast`; with `decimalComma` left out of the
## map writer, `decimal_comma_survives_reopen` read `1,5` as not a number; with
## header names cut to 120 characters, `long_header_does_not_match` used the
## remembered map for a longer name, and `long_header_is_not_remembered` kept
## the re-mapped roles. With the warning left out of `tookShotImport`,
## `unavailable_database_says_not_kept` rejected "no warning that the shot log is not kept".
## With `settle` returning while a finish waited, `settle_reads_the_taken_end` rejected
## "the completion sentence was not said".
## With `holdShotCalls` holding `calls.join` when it is nil, a clang build with
## `-fsanitize=undefined -fno-sanitize-recover=all` stopped `write_without_a_join` with "member
## access within null pointer of type JoinedSurveyObj" (the nil made a `RootRef`); the default
## gcc build cannot see it.

import std/[options, os, strutils]
import viewSEG/core/[filesystem, jobs, project, shotlog, shotlogjobs, state]
import utils/[faultyfs, records, waiting]

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

proc stateOf(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc ended(jobs: Jobs; id: JobId): bool =
  let info = jobs.info(id)
  info.isSome and info.get.state in {jsDone, jsFailed, jsCancelled}

proc runImport(path: string; map = ShotLogMap(); given = false;
    remembered = ShotLogMap(); remember = false; headers: seq[string] = @[]):
    tuple[st: JobState; sink: ShotLogSink; error: string] =
  let jobs = initJobs()
  result.sink = ShotLogSink()
  let id = jobs.submit(importSpec(path), importShotLog(path, map, given, addr result.sink[],
    remembered, remember, headers))
  doAssert waitUntil(jobs.ended(id)), "the import did not finish: " & $jobs.stateOf(id)
  let info = jobs.info(id).get
  (info.state, result.sink, info.error)

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc timesSaid(st: AppState; words: string): int =
  for e in st.log:
    if words in e.text: inc result

proc tableRows(st: AppState): int =
  ## The shots of the project's shot table as last read; 0 before it is read.
  let table = st.shotTableView
  if table == nil: 0 else: table.view.rows.len

proc lastMap(st: AppState): ShotLogMap =
  ## The column map the project remembers from the last import it took.
  st.project.doc.lastShotMap.get.map

proc firstType(st: AppState): string =
  ## The source type of the shot table's first shot; "" before it is read.
  if st.tableRows == 0: "" else: st.shotTableView.view.rows[0].sourceType

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc sparse(path: string; bytes: int64) =
  var f: File
  doAssert open(f, path, fmWrite), "cannot create " & path
  f.setFilePos(bytes - 1)
  f.write("x")
  f.close()

var lane: Jobs
var opened: int
proc stopReading(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if not back and phase == "reading": discard lane.cancel(id)

proc countOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foOpen or op == foRead:
    {.cast(gcsafe).}: inc opened

proc main*() =
  let root = getTempDir() / ("viewseg-shotlog-" & $getCurrentProcessId())
  createDir(root)
  let original = readFile(Sample)

  block spec_names_the_file:
    doAssert importSpec(Sample).title == "Import shotlog.csv"
    doAssert importSpec(Sample).lane == jlBackground
    doAssert importSpec("").title == "Import shot log"

  block import_sample:
    let got = runImport(Sample)
    doAssert got.st == jsDone, got.error
    doAssert got.sink.result.ok
    doAssert got.sink.result.log.len == 6 and got.sink.result.log.width == 22
    doAssert got.sink.result.staged.rows.len == 6
    doAssert got.sink.result.staged.rows[0].shotPoint == some(101.0)
    doAssert got.sink.result.staged.rows[0].fileNumber.get == 1
    doAssert got.sink.result.map.delimiter == dlComma and got.sink.result.map.hasHeader
    doAssert got.sink.result.map.roles[0] == crSequence
    doAssert got.sink.result.map.roles[1] == crFileNumber
    doAssert readFile(Sample) == original

  block given_map:
    var m = initShotLogMap()
    m.delimiter = dlComma
    m.hasHeader = true
    m.roles = @[crText, crFileNumber]
    let got = runImport(Sample, m, given = true)
    doAssert got.st == jsDone, got.error
    doAssert got.sink.result.map.roles[0] == crText
    doAssert got.sink.result.map.roles[1] == crFileNumber
    doAssert got.sink.result.staged.rows[0].fileNumber.get == 1
    doAssert got.sink.result.staged.rows[0].sequence.isNone

  block over_the_cap:
    let big = root / "big.csv"
    sparse(big, ShotLogCap + 1)
    opened = 0
    setFsHook(countOpen)
    defer: setFsHook(nil)
    let got = runImport(big)
    doAssert got.st == jsFailed, $got.st & " " & got.error
    doAssert got.error == "big.csv is larger than 256 MiB and was not read.", got.error
    doAssert got.sink.result.reason == got.error
    doAssert not got.sink.result.ok and got.sink.result.log == nil
    doAssert opened == 0, "a file over the cap was opened (" & $opened & ")"
    doAssert '\n' notin got.error

  block cancel_leaves_the_sink:
    lane = initJobs()
    let sink = ShotLogSink()
    setJobHook(stopReading)
    defer: setJobHook(nil)
    let id = lane.submit(importSpec(Sample),
      importShotLog(Sample, ShotLogMap(), false, addr sink[]))
    doAssert waitUntil(lane.ended(id)), "the import did not finish: " & $lane.stateOf(id)
    doAssert lane.stateOf(id) == jsCancelled, $lane.stateOf(id) & " " & lane.info(id).get.error
    doAssert not sink.result.ok
    doAssert sink.result.reason.len == 0
    doAssert sink.result.log == nil
    doAssert sink.result.text.len == 0

  block failed_read_is_one_sentence:
    let bad = root / "bad.csv"
    writeFile(bad, "a,b\n1,2\n")
    install()
    fault(bad, fkFail, {foRead})
    defer:
      releaseAll()
      setFsHook(nil)
    let got = runImport(bad)
    doAssert got.st == jsFailed, $got.st & " " & got.error
    doAssert got.error == "bad.csv could not be read.", got.error
    doAssert got.sink.result.reason == got.error
    doAssert '\n' notin got.error and "stack" notin got.error.toLowerAscii

  block write_without_a_join:
    # a project's import is merged while no edit is asked: the merge's end holds the idle
    # edit's calls source, which has no survey join; the edit asked next has one
    let job = root / "JobNoJoin"
    var st = start(root / "config-nojoin")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not open"
    doAssert st.pendingShotEdit.job == NoJob and st.pendingShotEdit.calls.join.isNil,
      "the idle edit has a survey join"
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows == 6),
      "the log did not reach the shot table"
    let sourceType = st.shotTableView[].columnFor(crSourceType, "")
    doAssert sourceType >= 0, "the sample's columns were not guessed"
    st.apply Command(kind: ckEditShotCell, logRow: 0, logCol: sourceType,
      logCell: "EDITED")
    doAssert st.pendingShotEdit.job != NoJob, "the edit was not asked"
    doAssert not st.pendingShotEdit.calls.join.isNil, "the edit was given no survey join"
    doAssert st.settle(st.jobs.active.len == 0 and st.firstType == "EDITED"),
      "the edit did not reach the table"
    doAssert st.pendingShotEdit.calls.join.isNil, "the ended edit kept its survey join"
    discard st.shutdown()

  block no_project:
    var st = start(root / "config")
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not kept for the session"
    doAssert st.said(ShotLogNotStored)
    doAssert st.shotTableView.view.rows.len == 6
    doAssert st.shotTableView.view.rows[0].shotPoint == 101.0
    doAssert st.shotTableView.view.rows[0].fileNumber == some(1'i64)
    doAssert readFile(Sample) == original
    discard st.shutdown()

  block table_edit_survives_reopen:
    # edit, undo and redo a cell of the shot table, take the input away and reopen: the
    # table keeps the edit and the measured position; no copy and no log entry is saved
    let job = root / "JobTable"
    let input = root / "offline-shotlog.csv"
    copyFile(Sample, input)
    var st = start(root / "config-table")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: input)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.tableRows == 6), "the log did not reach the shot table"
    let sourceType = st.shotTableView[].columnFor(crSourceType, "")
    let x = st.shotTableView[].columnFor(crX, "")
    doAssert sourceType >= 0 and x >= 0, "the sample's columns were not guessed"
    let place = (st.shotTableView.view.rows[0].x, st.shotTableView.view.rows[0].y)
    doAssert place[0] == 2002585.0 and place[1] == 499560.0, $place
    st.apply Command(kind: ckEditShotCell, logRow: 0, logCol: sourceType,
      logCell: "EDITED")
    doAssert st.settle(st.jobs.active.len == 0 and st.firstType == "EDITED"),
      "the edit did not reach the table"
    st.apply Command(kind: ckUndoShotEdit)
    doAssert st.settle(st.jobs.active.len == 0 and st.firstType == "air"),
      "the undo did not reach the table"
    st.apply Command(kind: ckRedoShotEdit)
    doAssert st.settle(st.jobs.active.len == 0 and st.firstType == "EDITED"),
      "the redo did not reach the table"
    st.flushFiles()
    doAssert not dirExists(job / "shotlogs"), "a copy of the log was written"
    doAssert "(shotLogs" notin readFile(job.projectDirOf.documentOf),
      "the project document names a log"
    doAssert readFile(input) == original, "the input file was modified"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    removeFile(input)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.tableRows == 6),
      "the shot table was not read again"
    doAssert st.firstType == "EDITED", "the edit was lost at reopen: " & st.firstType
    doAssert (st.shotTableView.view.rows[0].x, st.shotTableView.view.rows[0].y) == place,
      "the measured position was lost"
    doAssert not st.said("could not be read"), "the reopen read a log"
    doAssert st.shotTableOnMap.points > 0, "the map does not show the table's shots"
    discard st.shutdown()

  block old_project_has_no_log:
    let job = root / "JobOld"
    var st = start(root / "config7")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and fileExists(job.projectDirOf.documentOf) and
      st.jobs.active.len == 0)
    doAssert st.tableRows == 0
    st.flushFiles()
    doAssert "shotLogs" notin readFile(job.projectDirOf.documentOf)
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0),
      "the old project did not open again"
    doAssert st.tableRows == 0, "an old project loaded a shot log"
    doAssert not st.said("could not be read")
    discard st.shutdown()

  const
    Table = "# day\nfile;shot;note;gpstb\n3;12;c;1300000001000000\n"
    TableCase = "# day\n FILE ;Shot; note ;gpstb\n4;13;d;1300000001000000\n"
    TableWide = "# day\nfile;shot;note;gpstb;extra\n5;14;e;1300000001000000;x\n"
    TableRenamed = "# day\nreel;shot;note;gpstb\n5;14;e;1300000001000000\n"

  block remembered_map_on_the_job:
    let path = root / "job-remember.csv"
    writeFile(path, Table)
    var remembered = initShotLogMap()
    remembered.delimiter = dlSemicolon
    remembered.skipLines = 1
    remembered.hasHeader = true
    remembered.roles = @[crText, crSequence, crText, crGpsMicros]
    let headers = @["file", "shot", "note", "gpstb"]
    let got = runImport(path, remember = true, remembered = remembered, headers = headers)
    doAssert got.st == jsDone, got.error
    doAssert got.sink.result.usedLast, "the remembered map was not used"
    doAssert got.sink.result.map.roles == remembered.roles
    doAssert got.sink.result.map.delimiter == dlSemicolon
    doAssert got.sink.result.map.skipLines == 1
    let cased = root / "job-case.csv"
    writeFile(cased, TableCase)
    let gotCase = runImport(cased, remember = true, remembered = remembered, headers = headers)
    doAssert gotCase.st == jsDone, gotCase.error
    doAssert gotCase.sink.result.usedLast, "capitals and end spaces did not fit"
    doAssert gotCase.sink.result.map.roles[1] == crSequence
    let wide = root / "job-wide.csv"
    writeFile(wide, TableWide)
    let gotWide = runImport(wide, remember = true, remembered = remembered, headers = headers)
    doAssert gotWide.st == jsDone, gotWide.error
    doAssert not gotWide.sink.result.usedLast, "an extra column used the remembered map"
    doAssert gotWide.sink.result.map.roles[1] == crShotPoint
    let renamed = root / "job-renamed.csv"
    writeFile(renamed, TableRenamed)
    let gotRenamed = runImport(renamed, remember = true, remembered = remembered,
      headers = headers)
    doAssert gotRenamed.st == jsDone, gotRenamed.error
    doAssert not gotRenamed.sink.result.usedLast, "a renamed header used the remembered map"
    doAssert gotRenamed.sink.result.map.roles[1] == crShotPoint
    var given = remembered
    given.roles = @[crText, crText, crText, crGpsMicros]
    let gotGiven = runImport(path, given, given = true, remembered = remembered,
      remember = true, headers = headers)
    doAssert gotGiven.st == jsDone, gotGiven.error
    doAssert not gotGiven.sink.result.usedLast, "a given map was treated as remembered"
    doAssert gotGiven.sink.result.map.roles == @[crText, crText, crText, crGpsMicros]

  block long_header_does_not_match:
    # A header longer than a shot log's name, after trimming, does not match a
    # remembered map either way: a longer file against the shared prefix, and
    # a prefix file against a longer remembered name. Cutting both to 120 would
    # make them the same.
    let prefix = "h".repeat(MaxShotLogName)
    let longer = root / "job-long-header.csv"
    let exact = root / "job-exact-header.csv"
    let padded = root / "job-padded-header.csv"
    writeFile(longer, prefix & "X;shot\n3;4\n")
    writeFile(exact, prefix & ";shot\n1;2\n")
    writeFile(padded, " " & prefix & " ;shot\n9;10\n")
    var remembered = initShotLogMap()
    remembered.delimiter = dlSemicolon
    remembered.hasHeader = true
    remembered.roles = @[crText, crSequence]
    let gotLong = runImport(longer, remember = true, remembered = remembered,
      headers = @[prefix, "shot"])
    doAssert gotLong.st == jsDone, gotLong.error
    doAssert not gotLong.sink.result.usedLast, "a long header used the remembered map"
    doAssert gotLong.sink.result.map.roles[1] == crShotPoint
    let gotCut = runImport(exact, remember = true, remembered = remembered,
      headers = @[prefix & "X", "shot"])
    doAssert gotCut.st == jsDone, gotCut.error
    doAssert not gotCut.sink.result.usedLast, "a cut remembered header matched"
    doAssert gotCut.sink.result.map.roles[1] == crShotPoint
    let gotSame = runImport(longer, remember = true, remembered = remembered,
      headers = @[prefix & "X", "shot"])
    doAssert gotSame.st == jsDone, gotSame.error
    doAssert not gotSame.sink.result.usedLast, "an equal long header used the remembered map"
    let gotExact = runImport(exact, remember = true, remembered = remembered,
      headers = @[prefix, "shot"])
    doAssert gotExact.st == jsDone, gotExact.error
    doAssert gotExact.sink.result.usedLast, "a header of 120 did not fit"
    let gotPad = runImport(padded, remember = true, remembered = remembered,
      headers = @[prefix, "shot"])
    doAssert gotPad.st == jsDone, gotPad.error
    doAssert gotPad.sink.result.usedLast, "a trimmed header of 120 did not fit"

  block remembered_map_survives_remove:
    let job = root / "JobRemember"
    let table = root / "remember.csv"
    let cased = root / "remember-case.csv"
    writeFile(table, Table)
    writeFile(cased, TableCase)
    var st = start(root / "config-remember")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not stored"
    doAssert st.lastMap.roles[0] == crFileNumber and
      st.lastMap.roles[1] == crShotPoint, "the first import did not guess"
    doAssert not st.said(ColumnsAsLast), "a guess said the remembered sentence"
    var changed = st.lastMap
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    doAssert st.project.doc.lastShotMap.isSome, "the re-map was not remembered"
    st.flushFiles()
    let doc = readFile(job.projectDirOf.documentOf)
    doAssert "(lastShotMap" in doc, "the remembered map was not written"
    doAssert "(headerName \"file\")" in doc, "the header names were not written"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the second import did not finish"
    doAssert st.lastMap.roles == @[crText, crSequence, crText, crGpsMicros],
      "the remembered roles were not used"
    doAssert st.said(ColumnsAsLast), "the completion sentence was not said"
    let saidOnce = st.timesSaid(ColumnsAsLast)
    st.apply Command(kind: ckImportShotLog, logPath: cased)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the cased import did not finish"
    doAssert st.lastMap.roles[1] == crSequence, "capitals and end spaces did not fit"
    doAssert st.timesSaid(ColumnsAsLast) == saidOnce + 1, "the cased import said nothing"
    discard st.shutdown()

  block decimal_comma_survives_reopen:
    # Import a semicolon log whose numbers use a comma, write the project
    # document and read it back, then import the same text with no map: the
    # remembered map is used and the depths are numbers.
    const Table = "shot;depth;gpstb\n1;1,5;1300000001000000\n2;2,25;1300000002000000\n"
    let job = root / "JobDecimal"
    let table = root / "decimal.csv"
    writeFile(table, Table)
    var st = start(root / "config-decimal")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not stored"
    doAssert st.lastMap.decimalComma, "the first import did not see a decimal comma"
    doAssert st.shotTableView.view.rows[0].sourceDepth == 1.5 and
      st.shotTableView.view.rows[1].sourceDepth == 2.25
    doAssert st.shotTableView.view.problems.count == 0
    st.flushFiles()
    let doc = readFile(job.projectDirOf.documentOf)
    doAssert "(decimalComma true)" in doc, "decimalComma was not written"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0),
      "the project did not reopen"
    doAssert st.project.doc.lastShotMap.isSome and
      st.project.doc.lastShotMap.get.map.decimalComma, "decimalComma did not come back"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the second import did not finish"
    doAssert st.said(ColumnsAsLast), "the remembered map was not used"
    doAssert st.lastMap.decimalComma, "the remembered map lost decimalComma"
    doAssert st.shotTableView.view.rows[0].sourceDepth == 1.5, "depth 1,5 was not 1.5"
    doAssert st.shotTableView.view.rows[1].sourceDepth == 2.25, "depth 2,25 was not 2.25"
    doAssert st.shotTableView.view.problems.count == 0, "the remembered map reported problems"
    discard st.shutdown()

  block remembered_map_survives_reopen:
    let job = root / "JobReopenMap"
    let table = root / "reopen.csv"
    writeFile(table, Table)
    var st = start(root / "config-reopen-map")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not stored"
    var changed = st.lastMap
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.tableRows > 0),
      "the project did not reopen"
    doAssert st.project.doc.lastShotMap.isSome, "the remembered map did not come back"
    doAssert st.project.doc.lastShotMap.get.map.roles[1] == crSequence
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the import after reopen did not finish"
    doAssert st.lastMap.roles == @[crText, crSequence, crText, crGpsMicros],
      "the map was not remembered after reopen"
    doAssert st.said(ColumnsAsLast)
    discard st.shutdown()

  block long_header_is_not_remembered:
    let prefix = "h".repeat(MaxShotLogName)
    let job = root / "JobLongHeader"
    let exact = root / "state-exact-header.csv"
    let longer = root / "state-long-header.csv"
    let other = root / "state-other-header.csv"
    writeFile(exact, prefix & ";shot;gpstb\n1;2;1300000001000000\n")
    writeFile(longer, prefix & "X;shot;gpstb\n3;4;1300000001000000\n")
    writeFile(other, prefix & "Y;shot;gpstb\n5;6;1300000001000000\n")
    var st = start(root / "config-long-header")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: exact)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    var changed = st.lastMap
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: exact, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    doAssert st.project.doc.lastShotMap.isSome and
      st.project.doc.lastShotMap.get.headers[0] == prefix
    let said = st.timesSaid(ColumnsAsLast)
    st.apply Command(kind: ckImportShotLog, logPath: longer)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the long import did not finish"
    # one time in every file: a guess reads "shot" as the shot point, the remembered map as
    # the sequence (the shot point then stays as stored)
    doAssert st.shotTableView.view.rows[0].shotPoint == 4.0,
      "a long header used the remembered map"
    doAssert st.timesSaid(ColumnsAsLast) == said, "a long header said the remembered sentence"
    var longMap = st.lastMap
    longMap.roles[1] = crFileNumber
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: longer, logMap: longMap, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.shotTableView.view.rows[0].fileNumber == some(4'i64)),
      "the import with the changed map did not finish"
    doAssert st.project.doc.lastShotMap.get.headers[0] == prefix, "a long header was remembered"
    doAssert st.project.doc.lastShotMap.get.map.roles[1] == crSequence,
      "re-mapping a long header was remembered"
    st.apply Command(kind: ckImportShotLog, logPath: other)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    doAssert st.shotTableView.view.rows[0].shotPoint == 6.0,
      "another long header used the remembered map"
    doAssert st.timesSaid(ColumnsAsLast) == said
    discard st.shutdown()

  block extra_column_is_guessed:
    let job = root / "JobWide"
    let table = root / "wide-base.csv"
    let wide = root / "wide.csv"
    writeFile(table, Table)
    writeFile(wide, TableWide)
    var st = start(root / "config-wide")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    var changed = st.lastMap
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    st.apply Command(kind: ckImportShotLog, logPath: wide)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the wide import did not finish"
    doAssert st.lastMap.roles.len == 5, "the extra column was not read"
    doAssert st.lastMap.roles[1] == crShotPoint, "an extra column used the remembered map"
    doAssert not st.said(ColumnsAsLast), "a guess said the remembered sentence"
    discard st.shutdown()

  block renamed_header_is_guessed:
    let job = root / "JobRenamed"
    let table = root / "renamed-base.csv"
    let renamed = root / "renamed.csv"
    writeFile(table, Table)
    writeFile(renamed, TableRenamed)
    var st = start(root / "config-renamed")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    var changed = st.lastMap
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    st.apply Command(kind: ckImportShotLog, logPath: renamed)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the renamed import did not finish"
    doAssert st.lastMap.roles[1] == crShotPoint,
      "a renamed header used the remembered map"
    doAssert not st.said(ColumnsAsLast), "a guess said the remembered sentence"
    discard st.shutdown()

  block given_map_wins:
    let job = root / "JobGiven"
    let table = root / "given.csv"
    writeFile(table, Table)
    var st = start(root / "config-given")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    var changed = st.lastMap
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.lastMap.roles[1] == crSequence), "the import with the changed map did not finish"
    var given = changed
    given.roles = @[crText, crText, crText, crGpsMicros]
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: given, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the given import did not finish"
    doAssert st.lastMap.roles == @[crText, crText, crText, crGpsMicros], "the given map was not used"
    doAssert not st.said(ColumnsAsLast), "a given map said the remembered sentence"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the import after a given map did not finish"
    doAssert st.lastMap.roles == @[crText, crText, crText, crGpsMicros],
      "the given map was not remembered"
    doAssert st.said(ColumnsAsLast)
    discard st.shutdown()

  block old_project_has_no_last_map:
    let job = root / "JobOldMap"
    let table = root / "old-map.csv"
    writeFile(table, Table)
    var st = start(root / "config-old-map")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and fileExists(job.projectDirOf.documentOf) and
      st.jobs.active.len == 0)
    st.flushFiles()
    doAssert "lastShotMap" notin readFile(job.projectDirOf.documentOf)
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "an old project did not open"
    doAssert st.project.doc.lastShotMap.isNone
    doAssert not st.said("left out") and not st.said("could not be read")
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    doAssert st.lastMap.roles[1] == crShotPoint, "an old project used a remembered map"
    doAssert not st.said(ColumnsAsLast)
    discard st.shutdown()

  block hostile_last_map_is_ignored:
    let job = root / "JobHostile"
    let table = root / "hostile.csv"
    writeFile(table, Table)
    var st = start(root / "config-hostile")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    let path = job.projectDirOf.documentOf
    let fresh = readFile(path)
    writeFile(path, fresh.replace("(version 1)",
      "(version 1) (lastShotMap (map (role \"not a role\")))"))
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "a hostile map stopped the open"
    doAssert st.project.doc.lastShotMap.isNone, "a hostile map was stored"
    doAssert st.project.doc.name.len > 0
    doAssert st.said("the remembered column map is left out"), "the bad role was not said"
    doAssert not st.said("the log is left out"), "a remembered map said a log was left out"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0)
    doAssert st.lastMap.roles[1] == crShotPoint, "a hostile map was used"
    doAssert not st.said(ColumnsAsLast)
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    var roles = ""
    for i in 1 .. 300: roles.add " (role \"text\")"
    writeFile(path, fresh.replace("(version 1)",
      "(version 1) (lastShotMap (map" & roles & "))"))
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0),
      "too many columns stopped the open"
    doAssert st.project.doc.lastShotMap.isNone, "an oversized map was stored"
    doAssert st.said("left out"), "too many columns were not said"
    discard st.shutdown()

  block unavailable_database_says_not_kept:
    # the project's database cannot be opened (its folder is a file): an import fills a
    # table for this run only, warns that the shot log is not kept, and writes nothing
    let config = root / "config-unavailable"
    createDir(config / "records")
    writeFile(config / "records" / "projects", "a file where the folder would be")
    let job = root / "JobUnavailable"
    var st = start(config)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsStatus.state == ssUnavailable and
      st.jobs.active.len == 0), "the project's database was not unavailable: " &
      $st.recordsStatus
    let before = readFile(config / "records" / "projects")
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.tableRows > 0 and st.jobs.active.len == 0),
      "the log did not fill the table for this run"
    doAssert st.shotTableState.session, "the table is not for this run only"
    doAssert st.timesSaid(ShotLogNotKept) == 1, "no warning that the shot log is not kept"
    for e in st.log:
      if ShotLogNotKept in e.text: doAssert e.severity == sevWarning, $e.severity
    doAssert not st.said(ShotLogNotStored)
    doAssert readFile(config / "records" / "projects") == before
    doAssert not dirExists(job / "shotlogs"), "a copy of the log was written"
    doAssert readFile(Sample) == original
    discard st.shutdown()

  block no_project_does_not_remember:
    let table = root / "session.csv"
    writeFile(table, Table)
    var st = start(root / "config-session")
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not kept for the session"
    var changed = guessMap(Table)
    changed.roles[0] = crText
    changed.roles[1] = crSequence
    # the map is changed by importing the file again with it (a log is not re-mapped)
    st.apply Command(kind: ckImportShotLog, logPath: table, logMap: changed, logMapped: true)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0 and
      st.shotTableView[].columnFor(crSequence, "") >= 0),
      "the import with the changed map did not finish"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and
      st.shotTableView[].columnFor(crSequence, "") < 0)
    doAssert st.shotTableView[].columnFor(crShotPoint, "") >= 0, "a session remembered a map"
    doAssert st.project.doc.lastShotMap.isNone
    doAssert not st.said(ColumnsAsLast)
    doAssert st.said(ShotLogNotStored)
    discard st.shutdown()

  block settle_reads_the_taken_end:
    # A job can end after takeFinished and before the condition is read: it is
    # not active, and what it made is applied when the end is taken. The next
    # two takes are held, which is all the old wait drained.
    let job = root / "JobSettle"
    let table = root / "settle.csv"
    writeFile(table, "file;shot;note;gpstb\n3;12;c;1300000001000000\n")
    var st = start(root / "config-settle")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the log was not stored"
    doAssert not st.said(ColumnsAsLast), "a guess said the remembered sentence"
    doAssert not st.jobs.finishPending, "a finish was still waiting"
    holdFinished(2)
    defer: holdFinished(0)
    st.apply Command(kind: ckImportShotLog, logPath: table)
    doAssert waitUntil(st.jobs.finishPending and st.jobs.active.len == 0),
      "the import did not end untaken"
    doAssert st.settle(st.jobs.active.len == 0 and st.tableRows > 0),
      "the import did not finish"
    doAssert st.said(ColumnsAsLast), "the completion sentence was not said"
    discard st.shutdown()

  removeDir(root)
  echo "tshotlogjobs: ok"

when isMainModule: main()
