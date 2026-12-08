## Clear shot log in `core`, without a window (`ckClearShotLog`, Project > Clear shot log...):
##
## - no log loaded: the command is ignored, and the log says so;
## - outside a project: the table held for this run is gone (its rows, the map's shot layer),
##   the files read are the same bytes and still there, and the log said it was cleared;
## - in a project: the shot table is emptied (no copy under `shotlogs/` is ever written), a
##   project saved and opened again has no log and no shots, and the remembered column map is
##   left as it was;
## - two imports outside a project are one table, cleared by one command;
## - a log read while the command comes: the read is cancelled and nothing of it arrives later;
## - a project opened again reads its shot table, which has shots: Clear shot log is
##   offered and empties the table;
## - a table for this run only (the project's database cannot be opened) makes the dialog and
##   the Clear tip say this run's table is cleared and the stored shot log is not changed;
##   a writable project says what it says today. The Import tip names a project whose database
##   cannot be opened, and no read-only project.
##
## Seen to fail: with the table's clear left out, "Clear left the shot table"; with the jobs
## under way not cancelled, "a log arrived after Clear"; with the map's layers kept, "the map
## keeps the shot layer"; with `if session` left out of `clearShotLogQuestion`, "the dialog
## does not say this run's table"; with `if session` left out of `clearShotLogHelp`, "the
## tip does not say this run's table"; with the old Import tip restored, "the import tip lacks
## the new sentence"; with docs/project.md saying Clear always empties the table,
## "docs/project.md still says Clear always empties the table".

import std/[os, options, strutils, tables]
import viewSEG/core/[shotlog, state, survey]
import viewSEG/remote/schema
import viewSEG/view/shotlogwords
import utils/waiting

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc tableShots(st: AppState): int =
  ## The shots of the project's shot table as last read; 0 before it is read.
  let table = st.shotTableView
  if table == nil: 0 else: table.view.rows.len

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc shotLayers(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loShotLog: inc result

proc main*() =
  let root = getTempDir() / ("viewseg-clearshotlog-" & $getCurrentProcessId())
  createDir(root)
  defer: removeDir(root)
  let original = readFile(Sample)
  let second = root / "second.csv"
  writeFile(second, original)

  block nothing_to_clear:
    var st = start(root / "config-none")
    doAssert st.cutMenuProblem == CutNeedLog
    st.apply Command(kind: ckClearShotLog)
    doAssert st.said("no shot log is loaded"), "nothing to clear is ignored"
    discard st.shutdown()

  block outside_a_project:
    var st = start(root / "config-out")
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    st.apply Command(kind: ckImportShotLog, logPath: second)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0), "the logs were not read"
    doAssert st.shotLayers == 1, "two imports are not one table on the map"
    st.apply Command(kind: ckClearShotLog)
    doAssert not st.shotTableListed, "a log was kept"
    doAssert st.shotLayers == 0, "the map keeps the shot layer"
    doAssert st.said("The shot log was cleared"), "the clear is not said"
    doAssert readFile(Sample) == original and readFile(second) == original,
      "the log file changed"
    doAssert st.cutMenuProblem == CutNeedLog
    discard st.shutdown()
    doAssert readFile(Sample) == original

  block in_a_project:
    let job = root / "JobClear"
    var st = start(root / "config-in")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
      st.tableShots > 0), "the import did not reach the shot table"
    doAssert not dirExists(job / "shotlogs"), "a copy was written"
    let remembered = st.project.doc.lastShotMap.isSome
    doAssert remembered, "the import remembered no map"
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(st.tableShots == 0 and st.jobs.active.len == 0),
      "Clear left the shot table"
    doAssert st.project.doc.lastShotMap.isSome == remembered, "the remembered map changed"
    doAssert readFile(Sample) == original, "the log file changed"
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    doAssert not st.shotTableListed and st.tableShots == 0, "a cleared log came back"
    discard st.shutdown()

  block a_read_under_way:
    var st = start(root / "config-way")
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    st.apply Command(kind: ckClearShotLog)
    doAssert not st.said("no shot log is loaded"), "a read under way is a log to clear"
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert not st.shotTableListed, "a log arrived after Clear"
    discard st.shutdown()

  block table_after_reopen:
    let job = root / "JobAgain"
    var st = start(root / "config-again")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and st.tableShots > 0)
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.tableShots > 0),
      "the shot table was not read"
    doAssert st.shotTableListed, "the table's shots cannot be cleared"
    st.apply Command(kind: ckClearShotLog)
    doAssert not st.said("no shot log is loaded"), "the table's shots were ignored"
    doAssert st.settle(st.tableShots == 0 and st.jobs.active.len == 0),
      "Clear left the shot table"
    doAssert not st.shotTableListed
    discard st.shutdown()

  block session_table_says_this_run:
    let job = root / "JobLocked"
    let config = root / "config-locked"
    createDir(config / "records")
    writeFile(config / "records" / "projects", "not a database")
    var st = start(config)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.recordsStatus.state == ssUnavailable and st.inProject),
      "the database was not reported unavailable"
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.shotTableListed and st.shotTableState.session and
      st.jobs.active.len == 0), "the import was not a table for this run"
    let session = st.shotTableState.session
    let question = clearShotLogQuestion(session)
    let help = clearShotLogHelp(session)
    doAssert "this run's table" in question, "the dialog does not say this run's table"
    doAssert "stored shot log is not changed" in question,
      "the dialog does not say the stored shot log is not changed"
    doAssert "keeps none" notin question, "the dialog still says the table keeps none"
    doAssert "this run's table" in help, "the tip does not say this run's table"
    doAssert "stored shot log is not changed" in help,
      "the tip does not say the stored shot log is not changed"
    doAssert "keeps no copy" notin help, "the tip still says the project keeps no copy"
    discard st.shutdown()

  block writable_says_what_it_says_today:
    let job = root / "JobWords"
    var st = start(root / "config-words")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.shotTableListed and not st.shotTableState.session and
      st.jobs.active.len == 0), "a writable project held a session table"
    let question = clearShotLogQuestion(st.shotTableState.session)
    let help = clearShotLogHelp(st.shotTableState.session)
    doAssert question == "Remove the shot log? The Shot log window empties and the " &
      "map loses the shots, and an open project's shot table keeps none. The log files on " &
      "disk are not touched.", "a writable project does not say what it says today"
    doAssert help == "Remove the imported shot log: the Shot log window empties, the map loses " &
      "its shots, and a project keeps no copy of it. The log file on disk is not touched",
      "a writable project's tip does not say what it says today"
    discard st.shutdown()

  block import_tip_and_the_pages:
    doAssert "A project whose database cannot be opened keeps the file for this run only" in
      ImportTip, "the import tip lacks the new sentence"
    doAssert "database cannot be opened" in ImportTip,
      "the import tip omits a database that cannot be opened"
    doAssert "keeps the file for this run only" in ImportTip,
      "the import tip omits this run only"
    doAssert "kept with the project" in ImportTip, "the import tip drops the writable case"
    let rootDocs = currentSourcePath().parentDir.parentDir / "docs"
    let page = readFile(rootDocs / "project.md")
    doAssert "this run's table" in page, "docs/project.md omits this run's table"
    doAssert "stored shot log is not changed" in page,
      "docs/project.md omits that the stored shot log is not changed"
    doAssert "Clear shot log empties the table." notin page,
      "docs/project.md still says Clear always empties the table"
    let guide = readFile(rootDocs / "user" / "QUICKSTART.md")
    doAssert "stored shot log is not changed" in guide,
      "the user guide omits that the stored shot log is not changed"
    let clearDoc = Docs.kinds.getOrDefault("clear shot log")
    doAssert "stored shot log is not changed" in clearDoc,
      "the agent clear doc omits that the stored shot log is not changed"
    let importDoc = Docs.kinds.getOrDefault("import shot log")
    doAssert "A project whose database cannot be opened keeps the file for this run only" in
      importDoc, "the agent import doc lacks the new sentence"
    doAssert "database cannot be opened" in importDoc,
      "the agent import doc omits a database that cannot be opened"
    doAssert "keeps the file for this run only" in importDoc,
      "the agent import doc omits this run only"
  echo "tclearshotlog: ok"

when isMainModule: main()
