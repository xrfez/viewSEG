## An imported shot log of a writable project is merged into the shot table by time.
##
## The import is the only writer from a shot log: no log stays loaded beside the table, so
## after an import answered Remove the grid shows the table's shots and nothing brings
## the removed shots or an older file's columns back.
## No project writes no job row; a project with no id (made by 0.5.1 and earlier) is given
## one at open and stores the log in its own database. A close while the store
## job is still queued writes nothing, and does not log a refusal. A refused ask is
## logged once, with the store's words, and not asked again.
##
## The merge returns each time whose validity it changed, in the same transaction:
## an insert, a status change, a removal. Reordered rows, an unchanged repeat (0
## new), a file without a status and a Keep change nothing; a Remove lists the
## removed times. A duplicate time is reported and its first row kept. Cells of a
## kept time and of an omitted column stay. A time removed and brought back is a
## new shot without the old one's results. A save that leaves rows out (a repeated
## time, a time that cannot be read) says so in one info line with the counts and
## the repeat; a clean save says nothing of it.
##
## Seen to fail: with the Keep merge of the loaded log put back after its re-map,
## `loaded_log_never_writes` rejected "a re-map of the old log wrote the table", and
## `import_edit_remap` "a re-map took the table's edit back". With the table not read
## again when an import's merge commits (`tookShotMerge`), `edit_by_time` rejected "the
## late log was not stored". With every row's validity
## compared whether or not the file supplies a status, `transitions` listed a change
## for a file without one ("a file without a status changed validity"). With the
## removals left out of the changes, `transitions` missed the removed times of a
## Remove.
##
## An import goes to the table through its plan: a file that only grows the table is
## merged at once; one that lacks stored times asks Remove, Keep or Cancel, writes
## nothing before the answer, and a Cancel leaves the revision as it was. A stale answer
## is ignored, a table changed while the question was open asks again, Clear shot log
## drops a waiting import, a log mapped without a time is refused, and the message
## counts new, total, removed and skipped rows and names the first repeated time.
## A menu import (`logShowMap`) holds the file at its column map before any plan or
## refusal: a guessed time is not written until Apply, a time the guess missed can be
## chosen and is then imported, and Cancel writes nothing and leaves the revision.
## A GPSTB or Time (UTC) cell is the shot's key: a window's or an agent's edit of it is
## refused with a message and changes nothing. Seen to fail: with the time-column check
## left out of `editShotCellCmd`, "a time cell edit was not refused (a window)".
## The rows an import left out for a repeated time are the grid's problems until the next
## import or a clear, with a project and with none. Seen to fail: with a committed merge
## not keeping them (`tookShotMerge`), "the problems lack the repeated rows: @[]"; with
## the table for this run not keeping them (`tookShotTable`), "the run's table lacks the
## repeated rows: @[]"; with Clear shot log keeping them in a project (`clearShotLogCmd`),
## "Clear shot log kept the repeated rows".
## The problems the last import's reader found are on the table's row of their time.
## Seen to fail: with a committed merge not keeping them (`tookShotMerge`), "the bad X is
## not on its shot's row: @[]"; with them not placed again when a view comes
## (`tookShotTable`), "the bad X is not on its shot's row: @[-1]"; with the table for this
## run not keeping them (`tookShotImport`), "the run's table lost the bad X: @[]"; with
## Clear shot log keeping them, "Clear shot log kept the problems".
## Seen to fail: with a cell sorted by the map in force instead of its stored key,
## `writer_format_sort` ordered the shot points `@[2, 4, 1, 0, 3]` (2, 4.5, 10, 1.5,
## empty) instead of `@[0, 2, 4, 1, 3]`. With a stored empty key sorted as text, or
## read back from the database as text, its descending sort put the first import's
## sentinel first (`@[3, 1, 4, 2, 0]`); with the loaded log's grid over the table not
## reading the stored keys, that grid's descending sort gave `@[3, 0, 1, 4, 2]`.
## Seen to fail, each guard removed alone: the refusal ("a log without a time was not
## refused"), the merge at once when nothing is missing (`import_edit_remap`: "the log
## was not stored"), the question's number ("a stale answer was taken"), the committed
## check ("a changed table was not asked again"), the drop in `dropShotLogs` ("Clear shot
## log left the question open").
## Seen to fail, each `shotTableView != nil` guard of a settle removed alone: the guard of
## the former no-id block (`again.shotTableView != nil`) died with a SEGV on a nil read under
## ThreadSanitizer (run 2 of its build); the other two guards are not reached with a nil
## view (the settle before each one has the view), so removing them alone passed.
## With no id given at open, "a project with no id was not given one".
##
## The whole table is read back in one transaction (`readShotTable`), ascending by
## time, each shot with its stable id and one cell per catalogued column; its view
## (`toShotTableView`) has the shots with NaN for a field no file gave, and a follow
## index and a map layer of its own. Seen to fail: with the cells put on the row
## after theirs, `table_read` read "c" at time 10; with the map layer made only
## through a column map, the view had no layer.
##
## A cell edit writes the cell and the typed field it carries in one transaction
## (`editShotCell`), keeps the shot's id, time and results, and moves the revision; a
## blank removes the cell; a shot no longer there writes nothing. Through the app, an
## edit, undo and redo name the cell by shot id and column and are kept only once
## written; a new edit clears redo; the history keeps the last 1,000 steps; the time's
## column is refused (D392); an accepted import and a new project clear the history.
## Seen to fail: with the typed field left out of `editShotCell`, `table_edit` read
## the old status's validity; with the cap's drop left out, `table_history` held
## 1,001 steps; with the time's refusal left out, the time edit was asked of the store;
## with `clearShotHistory` not called when a merge ends, the history outlived an import;
## with the era check left out, a step written after a clear was kept; with the
## line-break refusal left out, it was asked of the store; with the busy refusal
## left out, a second edit was asked while one was written.
##
## A cell edit command names its shot by time (`logTime`): a row number gone stale
## writes no other shot, and a time the table lacks writes nothing. Seen to fail:
## with `logTime` not looked at, "the shot at that time was not edited"; with the
## refusal left out, "a shot not in the table was not refused".
##
## With no loaded log, a cell edit names its column by the table's catalogue and its shot
## by time (`catalogueEdit`). Seen to fail, each check removed alone: the time's absence
## (UnpackDefect), a time the table lacks and a column past the catalogue (IndexDefect),
## the time's column ("a time column was edited"), the line break ("a line break was
## written").
## Every block shuts its program state down, so its project's lock is closed before the
## folder is removed: without that in two blocks, Windows (and wine) failed the removal with
## "Sharing violation" on JobSkipped's lock file.

import std/[math, options, os, strutils]
import std/importutils
from parseSEG import SurveyGeometry, initSurveyGeometry
import viewSEG/core/[command, jobs, shotlog, shotlogstore, shotsort, state]
import viewSEG/core/app/[shotimport, shottable]
import viewSEG/core/records/[jobqueries, schema, storeprotocol]
from viewSEG/core/records/storethread import ask, jobAskMs
import viewSEG/core/store/db
import utils/[records, waiting]

privateAccess(AppState)

const
  Head = "gpstb,note\n" ## a log keyed by GPSTB microseconds, with one user defined column
  ShotRevision = "SELECT shot_revision FROM job_meta WHERE id = 1"
  NoteSql = "SELECT count(*) FROM job_source_text WHERE value = "

const Csv = "sequence,file number,source line,shot point,index,status,note,gpstb\n" &
  "1,101,10,1000,1,1,alpha,1300000001000000\n" &
  "2,102,11,1001,2,0,beta,1300000002000000\n" &
  "3,103,12,1002,3,void,gamma,1300000003000000\n"

const CsvSkip = "sequence,file number,source line,shot point,index,status,note,gpstb\n" &
  "1,101,10,1000,1,1,alpha,1300000001000000\n" &
  "2,102,11,1001,2,1,beta,1300000002000000\n" &
  "3,103,12,1002,3,1,gamma,1300000002000000\n" &
  "4,104,13,1003,4,1,delta,\n"
  ## row 3 repeats row 2's time; row 4 has no time

func nth(k: int): string =
  ## The id of the shot `k` in time order (from 0), as SQL.
  "(SELECT id FROM job_source ORDER BY time_utc_us LIMIT 1 OFFSET " & $k & ")"

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc lastSaid(st: AppState): string =
  for e in st.log: result = e.text

proc timesSaid(st: AppState; words: string): int =
  for e in st.log:
    if words in e.text: inc result

proc imported(st: AppState): int =
  ## The imports the shot table took (each says so once in Messages).
  st.timesSaid(" imported into the shot table: ")

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc jobCount(path: string): int64 =
  var n: int64 = 0
  readDb(path, proc (db: Database) =
    let q = db.prepare("SELECT count(*) FROM job_source")
    doAssert q.step()
    n = q.columnInt(0))
  n

proc cellInt(path, sql: string): int64 =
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

proc cellText(path, sql: string): string =
  var s = ""
  var seen = false
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step(), sql
    s = q.columnText(0)
    seen = true)
  doAssert seen, sql
  s

proc textCount(path, value: string; row: int): int64 =
  var n: int64 = 0
  let sql = "SELECT count(*) FROM job_source_text t " &
    "JOIN job_source s ON s.id = t.source_id " &
    "WHERE s.id = " & nth(row) & " AND t.value = '" & value & "'"
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step(), sql
    n = q.columnInt(0))
  n

proc headerCol(st: AppState; header: string): int =
  ## The shot table's column of the user column `header`, or -1.
  if st.shotTableView == nil: -1 else: st.shotTableView[].columnFor(crText, header)

proc roleCol(st: AppState; role: ColumnRole): int =
  ## The shot table's column of `role`, or -1 (a time is never one: it is the key).
  if st.shotTableView == nil: -1 else: st.shotTableView[].columnFor(role, "")

proc storeQueued(st: AppState; path: string): bool =
  for id in st.jobs.queued(jlBackground):
    let info = st.jobs.info(id)
    if info.isSome and path in info.get.spec.exclusive: return true

proc mergeKeep(st: AppState; text: string) =
  ## Merges the log `text` into the shot table in Keep mode, asked from this thread.
  let m = guessMap(text)
  let log = parseShotLog(text, m)
  let input = shotInput(shots(log, m), m, columnNames(log, m, log.width))
  let access = st.recordsAccess
  let plan = access.link.ask(jobRequest(access.store, planShotsPayload(input)), jobAskMs)
  doAssert plan.kind == akOk, plan.why
  let merged = access.link.ask(jobRequest(access.store,
    mergeShotsPayload(input, answerShotPlan(plan.shotPlan, remove = false))), jobAskMs)
  doAssert merged.kind == akOk and merged.shotMerge.committed, merged.why

proc openNew(st: var AppState; job: string) =
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
    "the project did not open"

proc main*() =
  let root = getTempDir() / ("viewseg-shotstore-" & $getCurrentProcessId())
  removeDir(root)
  createDir(root)
  let csv = root / "three.csv"
  writeFile(csv, Csv)

  block import_edit_remap:
    let config = root / "config-save"
    let job = root / "JobSave"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert jobCount(db) == 0, "job rows before a save"
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0),
      "the log was not stored"
    doAssert jobCount(db) == 3, "a saved log did not store three rows"
    doAssert not st.said("is in the file more than once"), "a clean save reported a repeat"
    doAssert not st.said("could not be read"), "a clean save reported a time"
    doAssert cellInt(db, "SELECT count(DISTINCT time_utc_us) FROM job_source") == 3
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE id = " & nth(0)) == 1
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE id = " & nth(1)) == 0
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE id = " & nth(2)) == 0
    doAssert cellInt(db, "SELECT status_known FROM job_source WHERE id = " & nth(0)) == 1
    doAssert cellText(db, "SELECT status_text FROM job_source WHERE id = " & nth(2)) == "void"
    doAssert cellInt(db, "SELECT file_number FROM job_source WHERE id = " & nth(0)) == 101
    doAssert cellInt(db, "SELECT sequence FROM job_source WHERE id = " & nth(1)) == 2
    doAssert cellInt(db, "SELECT point_index FROM job_source WHERE id = " & nth(2)) == 3
    doAssert cellInt(db, "SELECT source_line FROM job_source WHERE id = " & nth(1)) == 11
    doAssert cellInt(db, "SELECT shot_point FROM job_source WHERE id = " & nth(0)) == 1000
    doAssert textCount(db, "alpha", 0) == 1
    doAssert textCount(db, "beta", 1) == 1
    doAssert cellInt(db,
      "SELECT count(*) FROM job_source WHERE loaded_receivers IS NOT NULL") == 0
    let note = st.headerCol("note")
    doAssert note >= 0, "the note column was not kept"
    st.apply Command(kind: ckEditShotCell, logRow: 0, logCol: note,
      logCell: "EDITED")
    doAssert st.settle(textCount(db, "EDITED", 0) == 1 and st.jobs.active.len == 0),
      "the edit did not reach the table"
    doAssert jobCount(db) == 3, "an edit changed the row count"
    doAssert textCount(db, "alpha", 0) == 0, "the edit was not the shot's cell"
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE id = " & nth(2)) == 0
    doAssert cellText(db, "SELECT status_text FROM job_source WHERE id = " & nth(2)) == "void"
    discard st.shutdown()

  block loaded_log_never_writes:
    # a,b imported, then B,c answered Remove: the table holds B and c with B's cells
    var st = start(root / "config-loaded")
    st.openNew(root / "JobLoaded")
    let db = st.recordsFile
    let first = root / "loaded-first.csv"
    let later = root / "loaded-later.csv"
    writeFile(first, Head & "1300000010000000,a\n1300000020000000,b\n")
    writeFile(later, Head & "1300000020000000,B\n1300000030000000,c\n")
    st.apply Command(kind: ckImportShotLog, logPath: first)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: later)
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0)
    st.apply Command(kind: ckAnswerShotImport, shotAsked: st.shotImportQuestion.asked,
      shotAnswer: siaRemove)
    doAssert st.settle(st.imported == 2 and st.jobs.active.len == 0)
    let revision = cellInt(db, ShotRevision)
    proc holdsLater(db: string; revision: int64): bool =
      jobCount(db) == 2 and cellInt(db, NoteSql & "'B'") == 1 and
        cellInt(db, NoteSql & "'c'") == 1 and cellInt(db, NoteSql & "'a'") == 0 and
        cellInt(db, NoteSql & "'b'") == 0 and cellInt(db, ShotRevision) == revision
    doAssert holdsLater(db, revision), "the Remove import did not leave B and c"
    let note = st.headerCol("note")
    doAssert note >= 0 and st.shotTableView[].shownCell(0, crText, "note") == "B",
      "the grid does not show the table's first shot"
    discard st.shutdown()

  block time_cell_is_refused:
    # the shot's time (GPSTB or UTC) is its key: the table holds no cell for it, so no
    # window's or agent's edit of any column changes it
    var st = start(root / "config-time")
    st.openNew(root / "JobTimeCell")
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    doAssert st.roleCol(crGpsMicros) < 0 and st.roleCol(crTime) < 0, "the time is a cell"
    let time = st.shotTableView.view.rows[0].timeUtcUs
    doAssert time.isSome
    for origin in [coWindow, coAgent]:
      for col in 0 ..< st.shotTableView.columns.len:
        st.apply Command(kind: ckEditShotCell, origin: origin, logRow: 0, logCol: col,
          logCell: "1300000009000000")
        doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.shotTableView.view.rows[0].timeUtcUs == time,
        "the time was edited (" & $origin & ")"
    discard st.shutdown()

  block catalogue_edit_checks:
    # a cell edit with no loaded log names its column by the catalogue and its shot by
    # time (`catalogueEdit`): each check alone
    var v = ShotTableView(ids: @[11'i64, 22], columns: @[ShotColumn(role: $crGpsMicros),
      ShotColumn(role: $crTime), ShotColumn(name: "note")])
    v.view.rows = @[Shot(timeUtcUs: some(100'i64), texts: @["", "", "alpha"]),
      Shot(timeUtcUs: some(200'i64), texts: @["", "", "beta"])]
    let ok = v.catalogueEdit(some(200'i64), 2, "gamma")
    doAssert ok.why.len == 0 and not ok.refused and ok.shot == 22 and
      ok.column.name == "note" and ok.before == "beta", "the edit was not asked: " & ok.why
    doAssert v.catalogueEdit(none(int64), 2, "x").why == NoShot, "an edit without a time"
    doAssert v.catalogueEdit(some(150'i64), 2, "x").why == NoShot, "a time the table lacks"
    for col in [-1, 3]:
      let e = v.catalogueEdit(some(100'i64), col, "x")
      doAssert e.why == NoTableColumn and not e.refused, "column " & $col & ": " & e.why
    for col in [0, 1]:
      let e = v.catalogueEdit(some(100'i64), col, "x")
      doAssert e.why == ShotTimeIsKey and e.refused, "a time column was edited: " & e.why
    for cell in ["a\nb", "a\rb"]:
      let e = v.catalogueEdit(some(100'i64), 2, cell)
      doAssert e.why == ShotLogLineBreak and e.refused, "a line break was written: " & e.why

  block edit_by_time:
    # a command names its shot by time: a row number gone stale writes nothing else
    let late = root / "late.csv"
    writeFile(late, "shot point,note,UTC microseconds\n7,seven,1709251270000000\n" &
      "8,eight,1709251280000000\n")
    let early = root / "early.csv"
    writeFile(early, "shot point,note,UTC microseconds\n1,one,1709251210000000\n")
    var st = start(root / "config-time")
    st.openNew(root / "JobTime")
    st.apply Command(kind: ckImportShotLog, logPath: late)
    doAssert st.settle(st.shotTableView != nil and st.shotTableView.view.rows.len == 2 and
      st.jobs.active.len == 0), "the late log was not stored"
    st.apply Command(kind: ckImportShotLog, logPath: early)
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0)
    st.apply Command(kind: ckAnswerShotImport, shotAsked: st.shotImportQuestion.asked,
      shotAnswer: siaKeep)
    doAssert st.settle(st.shotTableView != nil and st.shotTableView.view.rows.len == 3 and
      st.jobs.active.len == 0), "the early log was not stored"
    let db = st.recordsFile
    proc point(time: int64): int64 =
      cellInt(db, "SELECT shot_point FROM job_source WHERE time_utc_us = " & $time)
    # row 0 was the shot at ...270 before the early shot came in
    st.apply Command(kind: ckEditShotCell, logRow: 0,
      logTime: some(1709251270000000'i64), logCol: st.roleCol(crShotPoint), logCell: "70")
    doAssert st.settle(st.jobs.active.len == 0 and point(1709251270000000'i64) == 70),
      "the shot at that time was not edited"
    doAssert point(1709251210000000'i64) == 1, "another shot was written"
    # Revert cell is the same command with the file's text
    st.apply Command(kind: ckEditShotCell, logRow: 0,
      logTime: some(1709251270000000'i64), logCol: st.roleCol(crShotPoint), logCell: "7")
    doAssert st.settle(st.jobs.active.len == 0 and point(1709251270000000'i64) == 7),
      "the revert did not reach its shot"
    doAssert point(1709251210000000'i64) == 1
    st.apply Command(kind: ckEditShotCell, logRow: 0,
      logTime: some(5'i64), logCol: st.roleCol(crShotPoint), logCell: "99")
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.said(NoShot), "a shot not in the table was not refused"
    doAssert point(1709251210000000'i64) == 1, "a shot not in the table wrote row 0"
    discard st.shutdown()

  block no_project:
    var st = start(root / "config-none")
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotTableView != nil and st.recordsReady and
      st.jobs.active.len == 0)
    doAssert st.said(ShotLogNotStored) and st.shotTableState.session and st.imported == 0
    doAssert jobCount(recordsFileIn(root / "config-none")) == 0
    doAssert not st.said("does not hold job rows")
    discard st.shutdown()

  block no_id:
    let config = root / "config-noid"
    let job = root / "JobNoId"
    var st = start(config)
    st.openNew(job)
    let projectDb = st.recordsFile
    discard st.shutdown()
    let doc = documentOf(job)
    var text = readFile(doc)
    let at = text.find("(id ")
    doAssert at >= 0, text
    let close = text.find(')', at)
    doAssert close > at, text
    text.delete(at .. close)
    writeFile(doc, text)
    var again = start(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.project.doc.id.len > 0 and
      again.recordsReady), "a project with no id was not given one"
    let given = again.recordsFile
    doAssert given != recordsFileIn(config) and given != projectDb, given
    again.apply Command(kind: ckImportShotLog, logPath: csv)
    # its own database keeps the table
    doAssert again.settle(again.imported == 1 and again.jobs.active.len == 0),
      "the log was not stored"
    doAssert not again.shotTableState.session, "the table was kept for this run only"
    doAssert jobCount(given) == 3, "a project given an id did not store three rows"
    doAssert jobCount(recordsFileIn(config)) == 0, "a project given an id wrote the user database"
    doAssert jobCount(projectDb) == 0, "the import wrote the database of the id taken away"
    doAssert not again.said("does not hold job rows")
    doAssert not again.said("there is no such database")
    discard again.shutdown()

  block close_while_queued:
    let config = root / "config-queue"
    let job = root / "JobQueue"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    doAssert st.jobs.hold(db), "the records file could not be held"
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.storeQueued(db)), "the store job was not held queued"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject), "the project did not close"
    discard st.jobs.release(db)
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "a job was still running after the close"
    doAssert jobCount(db) == 0, "a queued store wrote the project database"
    doAssert jobCount(recordsFileIn(config)) == 0, "a queued store wrote the user database"
    doAssert not st.said("there is no such database")
    doAssert not st.said("does not hold job rows")
    discard st.shutdown()

  block refused_ask_is_logged_once:
    var st = start(root / "config-refuse")
    doAssert st.settle(st.recordsReady), "the user database did not open"
    let before = st.timesSaid("there is no such database")
    var access = st.recordsAccess
    access.store = StoreId(999)
    let geo = new SurveyGeometry
    geo[] = initSurveyGeometry()
    let id = st.jobs.submit(templateTotalsSpec(st.recordsFile),
      templateTotalsWork(addr geo[], access, st.inbox.poster))
    doAssert st.settle(st.jobs.info(id).get.state == jsDone and
      st.timesSaid("there is no such database") == before + 1),
      "a refused ask was not logged once"
    doAssert jobCount(st.recordsFile) == 0
    discard st.shutdown()

  block skipped_reported:
    let config = root / "config-skipped"
    let job = root / "JobSkipped"
    let skip = root / "skipped.csv"
    writeFile(skip, CsvSkip)
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.apply Command(kind: ckImportShotLog, logPath: skip)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0),
      "the log was not stored"
    doAssert jobCount(db) == 2, "the table does not hold the first two rows only"
    doAssert st.timesSaid("imported into the shot table") == 1,
      "the import did not report its merge once"
    doAssert st.said("1 row was skipped: the time could not be read.") and
      st.said("row 2 was kept and row 3 left out"),
      "the report did not name the repeat and the unreadable time"
    discard st.shutdown()
  block grown_log_merges_without_a_question:
    let config = root / "config-grow"
    var st = start(config)
    st.openNew(root / "JobGrow")
    let db = st.recordsFile
    let two = root / "grow-two.csv"
    let three = root / "grow-three.csv"
    writeFile(two, Head & "1300000010000000,a\n1300000020000000,b\n")
    writeFile(three, Head & "1300000010000000,a\n1300000020000000,b\n1300000030000000,c\n")
    st.apply Command(kind: ckImportShotLog, logPath: two)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: three)
    doAssert st.settle(st.imported == 2 and st.jobs.active.len == 0),
      "a grown log was not merged at once"
    doAssert not st.said("The import waits"), "a grown log asked"
    doAssert st.said("grow-three imported into the shot table: 1 new, 3 total."),
      st.lastSaid
    doAssert jobCount(db) == 3
    st.apply Command(kind: ckImportShotLog, logPath: three)
    doAssert st.settle(st.imported == 3 and st.jobs.active.len == 0)
    doAssert st.said("grow-three imported into the shot table: 0 new, 3 total.")
    discard st.shutdown()

  block missing_times_ask_keep_remove_cancel:
    for answer in ShotImportAnswer:
      let config = root / ("config-ask-" & $answer)
      var st = start(config)
      st.openNew(root / ("JobAsk-" & $answer))
      let db = st.recordsFile
      let first = root / "ask-first.csv"
      let later = root / "ask-later.csv"
      writeFile(first, Head & "1300000010000000,a\n1300000020000000,b\n")
      writeFile(later, Head & "1300000020000000,B\n1300000030000000,c\n")
      st.apply Command(kind: ckImportShotLog, logPath: first)
      doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: later)
      doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0),
        "a log lacking a stored time did not ask"
      let q = st.shotImportQuestion
      doAssert q.missing == 1 and q.name == "ask-later", $q
      doAssert st.said(importQuestion("ask-later", 1))
      doAssert jobCount(db) == 2 and st.imported == 1, "the import wrote before the answer"
      doAssert cellInt(db, NoteSql & "'c'") == 0
      st.apply Command(kind: ckAnswerShotImport, shotAsked: q.asked + 1, shotAnswer: answer)
      doAssert st.said("that shot-log question is not open"), "a stale answer was taken"
      doAssert st.shotImportQuestion.asked == q.asked
      let revision = cellInt(db, ShotRevision)
      st.apply Command(kind: ckAnswerShotImport, shotAsked: q.asked, shotAnswer: answer)
      doAssert st.settle(st.shotImportQuestion.asked == 0 and st.jobs.active.len == 0)
      case answer
      of siaKeep:
        doAssert st.said("ask-later imported into the shot table: 1 new, 3 total.")
        doAssert jobCount(db) == 3 and st.imported == 2
        doAssert cellInt(db, NoteSql & "'a'") == 1 and cellInt(db, NoteSql & "'B'") == 1
      of siaRemove:
        doAssert st.said("ask-later imported into the shot table: 1 new, 2 total, 1 removed.")
        doAssert jobCount(db) == 2 and st.imported == 2
        doAssert cellInt(db, NoteSql & "'a'") == 0, "the removed shot kept its cell"
      of siaCancel:
        doAssert st.said("The import of ask-later was cancelled")
        doAssert jobCount(db) == 2 and st.imported == 1
        doAssert cellInt(db, ShotRevision) == revision, "a cancel moved the revision"
        doAssert cellInt(db, NoteSql & "'c'") == 0
      discard st.shutdown()

  block table_changed_asks_again:
    let config = root / "config-changed"
    var st = start(config)
    st.openNew(root / "JobChanged")
    let db = st.recordsFile
    let first = root / "changed-first.csv"
    let later = root / "changed-later.csv"
    writeFile(first, Head & "1300000010000000,a\n1300000020000000,b\n")
    writeFile(later, Head & "1300000020000000,b\n1300000030000000,c\n")
    st.apply Command(kind: ckImportShotLog, logPath: first)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: later)
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0)
    let q = st.shotImportQuestion
    # another writer merges time 40 in Keep mode while the question is open
    st.mergeKeep(Head & "1300000040000000,d\n")
    doAssert jobCount(db) == 3
    st.apply Command(kind: ckAnswerShotImport, shotAsked: q.asked, shotAnswer: siaRemove)
    doAssert st.settle(st.shotImportQuestion.asked > q.asked and st.jobs.active.len == 0),
      "a changed table was not asked again"
    doAssert st.shotImportQuestion.missing == 2
    doAssert st.said("The shot table changed while changed-later was being merged")
    doAssert jobCount(db) == 3, "a stale answer wrote"
    st.apply Command(kind: ckAnswerShotImport, shotAsked: st.shotImportQuestion.asked,
      shotAnswer: siaRemove)
    doAssert st.settle(st.imported == 2 and st.jobs.active.len == 0)
    doAssert st.said("changed-later imported into the shot table: 1 new, 2 total, 2 removed.")
    discard st.shutdown()

  block clear_drops_a_waiting_import:
    var st = start(root / "config-dropped")
    st.openNew(root / "JobDropped")
    let db = st.recordsFile
    let first = root / "dropped-first.csv"
    let later = root / "dropped-later.csv"
    writeFile(first, Head & "1300000010000000,a\n1300000020000000,b\n")
    writeFile(later, Head & "1300000030000000,c\n")
    st.apply Command(kind: ckImportShotLog, logPath: first)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: later)
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0)
    let q = st.shotImportQuestion
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(not st.shotTableListed and st.jobs.active.len == 0)
    doAssert st.shotImportQuestion.asked == 0, "Clear shot log left the question open"
    st.apply Command(kind: ckAnswerShotImport, shotAsked: q.asked, shotAnswer: siaKeep)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert jobCount(db) == 0 and st.imported == 1, "a dropped import was merged"
    discard st.shutdown()

  block no_time_is_refused:
    var st = start(root / "config-notime")
    st.openNew(root / "JobNoTime")
    let flat = root / "flat.csv"
    writeFile(flat, "file number,shot point\n1,100\n")
    st.apply Command(kind: ckImportShotLog, logPath: flat)
    doAssert st.settle(st.said("flat was not imported") and st.jobs.active.len == 0),
      "a log without a time was not refused"
    doAssert st.said(noTime("flat"))
    doAssert st.imported == 0 and jobCount(st.recordsFile) == 0
    discard st.shutdown()

  block map_before_write:
    var st = start(root / "config-map")
    st.openNew(root / "JobMap")
    let db = st.recordsFile
    let held = root / "map-held.csv"
    writeFile(held, Head & "1300000001000000,a\n")
    st.apply Command(kind: ckImportShotLog, logPath: held, logShowMap: true)
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "the map was not held before the write"
    doAssert st.imported == 0 and jobCount(db) == 0,
      "the import wrote before the map was accepted"
    doAssert not st.said("was not imported")
    let offer = st.shotImportMapping
    st.apply Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review + 1,
      logMap: offer.map)
    doAssert st.said("that column map is not open"), "a stale accept was taken"
    doAssert st.shotImportMapping.open
    st.apply Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review,
      logMap: offer.map)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0),
      "an accepted map was not imported"
    doAssert jobCount(db) == 1
    st.apply Command(kind: ckImportShotLog, logPath: held, logShowMap: true)
    doAssert st.settle(st.imported == 2 and st.jobs.active.len == 0),
      "a remembered map with a time did not import"
    doAssert not st.shotImportMapping.open, "a remembered map with a time opened the dialog"
    doAssert st.said(ColumnsAsLast)
    discard st.shutdown()

  block correct_missed_time:
    var st = start(root / "config-missed")
    st.openNew(root / "JobMissed")
    let db = st.recordsFile
    let missed = root / "missed.csv"
    writeFile(missed, "note,ticks\na,1300000001000000\n")
    st.apply Command(kind: ckImportShotLog, logPath: missed, logShowMap: true)
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "a missed time did not open the map"
    doAssert not st.said("was not imported"), "a missed time was refused before the map"
    doAssert st.imported == 0 and jobCount(db) == 0
    var map = st.shotImportMapping.map
    var ticks = -1
    for c in 0 ..< st.shotImportMapping.log.width:
      if st.shotImportMapping.log.columnName(c) == "ticks": ticks = c
    doAssert ticks >= 0, "the ticks column was not read"
    while map.roles.len <= ticks: map.roles.add crText
    map.roles[ticks] = crGpsMicros
    st.apply Command(kind: ckImportShotLog, logAcceptMap: true,
      logReview: st.shotImportMapping.review, logMap: map)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0),
      "a corrected time was not imported"
    doAssert jobCount(db) == 1
    doAssert st.shotTableView.view.rows[0].timeUtcUs.isSome, "the corrected row has no time"
    discard st.shutdown()

  block cancel_map_writes_nothing:
    var st = start(root / "config-mapcancel")
    st.openNew(root / "JobMapCancel")
    let db = st.recordsFile
    let csv = root / "cancel-map.csv"
    writeFile(csv, Head & "1300000001000000,a\n")
    st.apply Command(kind: ckImportShotLog, logPath: csv, logShowMap: true)
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0)
    let review = st.shotImportMapping.review
    let revision = cellInt(db, ShotRevision)
    st.apply Command(kind: ckImportShotLog, logDropMap: true, logReview: review + 1)
    doAssert st.said("that column map is not open"), "a stale cancel was taken"
    doAssert st.shotImportMapping.open
    st.apply Command(kind: ckImportShotLog, logDropMap: true, logReview: review)
    doAssert st.settle(not st.shotImportMapping.open and st.jobs.active.len == 0)
    doAssert st.said("The import of cancel-map was cancelled")
    doAssert st.imported == 0 and jobCount(db) == 0
    doAssert cellInt(db, ShotRevision) == revision, "a cancelled map moved the revision"
    discard st.shutdown()

  block accept_without_time_is_refused:
    var st = start(root / "config-acceptnone")
    st.openNew(root / "JobAcceptNone")
    let db = st.recordsFile
    let flat = root / "accept-flat.csv"
    writeFile(flat, "file number,shot point\n1,100\n")
    st.apply Command(kind: ckImportShotLog, logPath: flat, logShowMap: true)
    doAssert st.settle(st.shotImportMapping.open and st.jobs.active.len == 0),
      "a map without a time did not open"
    doAssert not st.said("was not imported"), "a map without a time was refused before accept"
    let offer = st.shotImportMapping
    let revision = cellInt(db, ShotRevision)
    st.apply Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review,
      logMap: offer.map)
    doAssert st.settle(st.said(noTime("accept-flat")) and st.jobs.active.len == 0),
      "an accepted map without a time was not refused"
    doAssert st.imported == 0 and jobCount(db) == 0
    doAssert cellInt(db, ShotRevision) == revision, "a refused map moved the revision"
    discard st.shutdown()

  block message_counts_skipped_and_duplicates:
    var st = start(root / "config-diag")
    st.openNew(root / "JobDiag")
    let diag = root / "diag.csv"
    writeFile(diag, Head & "1300000010000000,a\n,b\n1300000020000000,c\n1300000010000000,d\n1300000020000000,e\n")
    st.apply Command(kind: ckImportShotLog, logPath: diag)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    doAssert st.said("diag imported into the shot table: 2 new, 2 total. 1 row was " &
      "skipped: the time could not be read. Time 2021-03-17 "), st.lastSaid
    doAssert st.said(".000000 UTC is in the file more than once: row 1 was kept and row 4 " &
      "left out (2 rows left out in all)."), st.lastSaid
    proc leftRows(st: AppState): seq[(int, int)] =
      for d in st.shotTableState.leftOut: result.add (d.row, d.firstRow)
    doAssert st.leftRows == @[(4, 1), (5, 3)], "the problems lack the repeated rows: " &
      $st.leftRows
    let clean = root / "clean.csv"
    writeFile(clean, Head & "1300000010000000,a\n1300000020000000,c\n")
    st.apply Command(kind: ckImportShotLog, logPath: clean)
    doAssert st.settle(st.imported == 2 and st.jobs.active.len == 0)
    doAssert st.leftRows.len == 0, "a clean import kept the last one's repeats"
    st.apply Command(kind: ckImportShotLog, logPath: diag)
    doAssert st.settle(st.imported == 3 and st.jobs.active.len == 0)
    doAssert st.leftRows.len == 2, $st.leftRows
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(not st.shotTableListed and st.jobs.active.len == 0), "not cleared"
    doAssert st.leftRows.len == 0, "Clear shot log kept the repeated rows"
    discard st.shutdown()
    # with no project the table is for this run: its repeated rows are listed and said too
    var free = start(root / "config-diag-free")
    free.apply Command(kind: ckImportShotLog, logPath: diag)
    doAssert free.settle(free.shotTableListed and free.jobs.active.len == 0), "not shown"
    doAssert free.leftRows == @[(4, 1), (5, 3)], "the run's table lacks the repeated rows: " &
      $free.leftRows
    doAssert free.said(".000000 UTC is in the file more than once: row 1 was kept and row 4 " &
      "left out (2 rows left out in all)."), free.lastSaid
    free.apply Command(kind: ckClearShotLog)
    doAssert free.settle(not free.shotTableListed and free.jobs.active.len == 0)
    doAssert free.leftRows.len == 0, "Clear shot log kept the run's repeated rows"
    discard free.shutdown()

  block import_problems_on_table_rows:
    # the last import's reader problems are on the table's row of their time, with a
    # project and with none, until the next import or a clear
    let found = root / "found.csv"
    writeFile(found, "shot point,X,UTC microseconds\n1,abc,1300000030000000\n" &
      "2,5,1300000010000000\n")
    proc foundAt(st: AppState): seq[int] =
      ## The rows of the problems that name the bad X.
      for p in st.shotTableState.problems.items:
        if "abc" in p.text: result.add p.row
    var st = start(root / "config-found")
    st.openNew(root / "JobFound")
    st.apply Command(kind: ckImportShotLog, logPath: found)
    doAssert st.settle(st.imported == 1 and st.jobs.active.len == 0)
    doAssert st.shotTableView.view.rowOfTime(1300000030000000) == 1
    doAssert st.foundAt == @[1], "the bad X is not on its shot's row: " & $st.foundAt
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(not st.shotTableListed and st.jobs.active.len == 0), "not cleared"
    doAssert st.shotTableState.problems.count == 0, "Clear shot log kept the problems"
    discard st.shutdown()
    var free = start(root / "config-found-free")
    free.apply Command(kind: ckImportShotLog, logPath: found)
    doAssert free.settle(free.shotTableListed and free.jobs.active.len == 0), "not shown"
    doAssert free.foundAt == @[1], "the run's table lost the bad X: " & $free.foundAt
    discard free.shutdown()

  block transitions:
    var d = open(root / "transitions.vsdb", RecordsAppId, Migrations)
    proc row(t: int64; valid: range[0..1]; note: string; n = 0): ShotRow =
      ShotRow(inputRow: n, timeUtcUs: some(t), valid: valid, statusText: $valid,
        cells: @[note])
    proc input(rows: seq[ShotRow]; fields = {sfStatus}): ShotInput =
      ShotInput(fields: fields, columns: @[ShotColumn(name: "Note")], rows: rows)
    proc merge(inp: ShotInput; remove = false): ShotMerge =
      result = d.mergeShotLog(inp, answerShotPlan(d.planShotMerge(inp), remove))
      doAssert result.committed
    proc ch(t: int64; a, b: ShotValidity): ValidityChange =
      ValidityChange(timeUtcUs: t, before: a, after: b)
    proc scalar(sql: string): int64 =
      let st = d.prepare(sql)
      doAssert st.step(), sql
      doAssert not st.columnIsNull(0), sql
      st.columnInt(0)
    proc isNull(sql: string): bool =
      let st = d.prepare(sql)
      doAssert st.step(), sql
      st.columnIsNull(0)
    proc note(t: int64): string =
      let st = d.prepare("SELECT value FROM job_source_text x JOIN job_source s " &
        "ON s.id = x.source_id WHERE s.time_utc_us = " & $t)
      if st.step(): st.columnText(0) else: "<none>"
    try:
      var r = merge(input(@[row(10, 1, "a"), row(20, 0, "b"), row(30, 1, "c")]))
      doAssert r.changes == @[ch(10, svAbsent, svValid), ch(20, svAbsent, svVoid),
        ch(30, svAbsent, svValid)], $r.changes
      let ten = scalar("SELECT id FROM job_source WHERE time_utc_us = 10")
      d.exec "UPDATE job_source SET loaded_receivers = 17, fault_spiky = 2 WHERE id = " & $ten
      r = merge(input(@[row(30, 1, "c"), row(10, 1, "a"), row(20, 0, "b")]))
      doAssert r.added == 0 and r.total == 3 and r.changes.len == 0, "reordered: " & $r
      doAssert scalar("SELECT id FROM job_source WHERE time_utc_us = 10") == ten
      r = merge(input(@[row(30, 1, "c"), row(10, 1, "a"), row(20, 0, "b")]))
      doAssert r.added == 0 and r.total == 3 and r.changes.len == 0, "repeat: " & $r
      r = merge(input(@[row(10, 0, ""), row(20, 0, "b"), row(30, 0, "c")], fields = {}))
      doAssert r.changes.len == 0, "a file without a status changed validity: " & $r.changes
      r = merge(input(@[row(10, 0, "a"), row(20, 1, "b"), row(30, 1, "c")]))
      doAssert r.changes == @[ch(10, svValid, svVoid), ch(20, svVoid, svValid)], $r.changes
      doAssert scalar("SELECT loaded_receivers FROM job_source WHERE id = " & $ten) == 17,
        "a status change lost the shot's results"
      r = merge(input(@[row(10, 0, "a"), row(20, 1, "b")]))
      doAssert r.changes.len == 0 and r.total == 3, "Keep: " & $r
      doAssert note(30) == "c", "a kept time lost its cell"
      r = merge(input(@[row(20, 1, "b", 1), row(40, 1, "d", 2), row(40, 0, "x", 3)]),
        remove = true)
      doAssert r.changes == @[ch(10, svVoid, svAbsent), ch(30, svValid, svAbsent),
        ch(40, svAbsent, svValid)], $r.changes
      doAssert r.added == 1 and r.removed == 2 and r.total == 2, $r
      doAssert r.duplicates == @[ShotDuplicate(timeUtcUs: 40, firstRow: 2, row: 3)]
      doAssert note(40) == "d"
      doAssert scalar("SELECT count(*) FROM job_source_text") == 2, "a removed shot's cells stayed"
      r = merge(input(@[row(10, 1, "again"), row(20, 1, "b"), row(40, 1, "d")]))
      doAssert r.changes == @[ch(10, svAbsent, svValid)], $r.changes
      let back = scalar("SELECT id FROM job_source WHERE time_utc_us = 10")
      doAssert back != ten, "a removed time came back under its old id"
      doAssert isNull("SELECT loaded_receivers FROM job_source WHERE id = " & $back),
        "a new shot took its removed predecessor's results"
      doAssert isNull("SELECT fault_spiky FROM job_source WHERE id = " & $back)
      r = merge(input(@[row(50, 0, "e")], fields = {}))
      doAssert r.changes == @[ch(50, svAbsent, svValid)], "no status: " & $r.changes
    finally:
      d.close()

  block table_read:
    var d = open(root / "read.vsdb", RecordsAppId, Migrations)
    try:
      proc row(t: int64; note: string; x = NaN): ShotRow =
        ShotRow(inputRow: 1, timeUtcUs: some(t), valid: 1, statusText: "ok",
          sourceLine: some(10.0), shotPoint: some(float64(t)),
          x: (if x == x: some(x) else: none(float64)),
          y: (if x == x: some(x) else: none(float64)), cells: @[note])
      let inp = ShotInput(fields: {sfStatus, sfSourceLine, sfShotPoint, sfX, sfY},
        columns: @[ShotColumn(name: "Note")],
        rows: @[row(30, "c", 300.0), row(10, "a", 100.0), row(20, "", 200.0)])
      doAssert d.mergeShotLog(inp, answerShotPlan(d.planShotMerge(inp), false)).committed
      let t = d.readShotTable()
      doAssert t.rows.len == 3 and t.ids.len == 3
      doAssert t.columns == @[ShotColumn(name: "Note")] and t.columnIds.len == 1
      for k, at in [10'i64, 20, 30]:
        doAssert t.rows[k].timeUtcUs == some(at), "not ascending by time"
        let st = d.prepare("SELECT id FROM job_source WHERE time_utc_us = " & $at)
        doAssert st.step() and st.columnInt(0) == t.ids[k], "the id of " & $at
      doAssert t.rows[0].cells == @["a"], "time 10 read " & $t.rows[0].cells
      doAssert t.rows[1].cells == @[""] and t.rows[2].cells == @["c"]
      doAssert t.rows[0].statusText == "ok" and t.rows[0].valid == 1
      doAssert t.rows[2].x == some(300.0) and t.rows[0].sequence.isNone
      let rev = d.prepare("SELECT shot_revision FROM job_meta")
      doAssert rev.step() and rev.columnInt(0) == t.revision
      let v = toShotTableView(t)
      doAssert v.ids == t.ids and v.revision == t.revision
      doAssert v.view.rows.len == 3 and v.view.rows[1].texts == @[""]
      doAssert v.view.rows[0].shotPoint == 10.0 and v.view.rows[0].sailLine.isNaN
      doAssert v.view.rows[0].timeUtcUs == some(10'i64)
      doAssert v.index != nil, "no follow index"
      doAssert v.layer != nil, "the view had no layer"
    finally:
      d.close()

  block table_edit:
    var d = open(root / "edit.vsdb", RecordsAppId, Migrations)
    try:
      let inp = ShotInput(fields: {sfStatus}, columns: @[ShotColumn(name: "Note")],
        rows: @[ShotRow(inputRow: 1, timeUtcUs: some(10'i64), valid: 1, statusText: "ok",
          cells: @["a"])])
      doAssert d.mergeShotLog(inp, answerShotPlan(d.planShotMerge(inp), false)).committed
      let before = d.readShotTable()
      let id = before.ids[0]
      d.exec "UPDATE job_source SET loaded_receivers = 17 WHERE id = " & $id
      var e = d.editShotCell(ShotEdit(shot: id, column: ShotColumn(name: "Note"), value: "b"))
      doAssert e.done and e.revision == before.revision + 1
      doAssert e.columnId == before.columnIds[0]
      let status = typedEdit(id, ShotColumn(role: $crStatus), "void", initShotLogMap())
      doAssert status.fields == {sfStatus} and status.typed.valid == 0
      e = d.editShotCell(status)
      doAssert e.done
      var t = d.readShotTable()
      doAssert t.ids == @[id] and t.rows[0].timeUtcUs == some(10'i64)
      doAssert t.rows[0].valid == 0, "the status edit left validity " & $t.rows[0].valid
      doAssert t.rows[0].statusText == "void"
      doAssert t.columns == @[ShotColumn(name: "Note"), ShotColumn(role: $crStatus)]
      doAssert t.rows[0].cells == @["b", "void"]
      let point = typedEdit(id, ShotColumn(role: $crShotPoint), "1001.5", initShotLogMap())
      doAssert d.editShotCell(point).done
      doAssert d.readShotTable().rows[0].shotPoint == some(1001.5)
      doAssert d.editShotCell(ShotEdit(shot: id, column: ShotColumn(name: "Note"))).done
      t = d.readShotTable()
      doAssert t.rows[0].cells[0] == "", "a blank kept the cell"
      let st = d.prepare("SELECT loaded_receivers FROM job_source WHERE id = " & $id)
      doAssert st.step() and st.columnInt(0) == 17, "an edit lost the shot's results"
      let gone = d.editShotCell(ShotEdit(shot: id + 100, column: ShotColumn(name: "Note"),
        value: "x"))
      doAssert not gone.done and d.readShotTable().revision == t.revision
      doAssertRaises StoreError:
        discard d.editShotCell(ShotEdit(shot: id, column: ShotColumn(), value: "x"))
    finally:
      d.close()

  block table_history:
    let config = root / "config-table"
    var st = start(config)
    st.openNew(root / "JobTable")
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    template v(): untyped = st.shotTableView
    doAssert st.settle(v != nil and v.view.rows.len == 3 and st.jobs.active.len == 0),
      "the shot table was not read after the import"
    let note = v.columns.find(ShotColumn(name: "note"))
    doAssert note >= 0, $v.columns
    let id = v.ids[0]
    template cellNow(): string = v.view.rows[v.ids.find(id)].texts[note]
    template quiet(): bool =
      st.jobs.active.len == 0 and not st.shotTableState.editing and
        not st.shotTableState.loading
    st.editShotTableCell(id, ShotColumn(name: "note"), "alpha", "X1")
    doAssert st.settle(quiet() and cellNow() == "X1"), "the edit was not shown"
    doAssert st.shotTableState.undoCount == 1
    st.editShotTableCell(id, ShotColumn(name: "note"), "X1", "X2")
    doAssert st.settle(quiet() and cellNow() == "X2")
    st.undoShotTableEdit()
    doAssert st.settle(quiet() and cellNow() == "X1"), "undo"
    doAssert st.shotTableState.undoCount == 1 and st.shotTableState.redoCount == 1
    st.redoShotTableEdit()
    doAssert st.settle(quiet() and cellNow() == "X2"), "redo"
    doAssert st.shotTableState.undoCount == 2 and st.shotTableState.redoCount == 0
    st.undoShotTableEdit()
    doAssert st.settle(quiet() and cellNow() == "X1")
    st.editShotTableCell(id, ShotColumn(name: "note"), "X1", "X3")
    doAssert st.settle(quiet() and cellNow() == "X3")
    doAssert st.shotTableState.redoCount == 0, "a new edit kept redo"
    let rev = v.revision
    st.editShotTableCell(id, ShotColumn(role: $crGpsMicros), "1", "2")
    doAssert st.said(TimeNotEditable), "the time edit was not refused"
    doAssert st.settle(quiet()) and v.revision == rev and st.shotTableState.undoCount == 2,
      "the time edit was asked of the store"
    st.editShotTableCell(id, ShotColumn(name: "note"), "X3", "a\nb")
    doAssert st.said(CellBreak), "a line break was asked of the store"
    st.editShotTableCell(id, ShotColumn(name: "note"), "X3", "Y1")
    st.editShotTableCell(id, ShotColumn(name: "note"), "Y1", "Y2")
    doAssert st.said(EditBusy), "a second edit was asked while one was written"
    doAssert st.settle(quiet() and cellNow() == "Y1")
    st.undoShotTableEdit()
    doAssert st.settle(quiet() and cellNow() == "X3")
    privateAccess(ShotTable)
    for k in 0 ..< ShotEditCap - 2:
      st.shotTable.undo.add ShotStep(shot: id, column: ShotColumn(name: "note"),
        before: "x", after: "x")
    st.editShotTableCell(id, ShotColumn(name: "note"), "X3", "X4")
    doAssert st.settle(quiet() and cellNow() == "X4")
    doAssert st.shotTableState.undoCount == ShotEditCap,
      "the history held " & $st.shotTableState.undoCount & " steps"
    doAssert st.shotTable.undo[^1].after == "X4" and st.shotTable.undo[^1].columnId > 0
    st.editShotTableCell(id, ShotColumn(name: "note"), "X4", "X5")
    st.shotTable.clearShotHistory()
    doAssert st.settle(quiet() and cellNow() == "X5")
    doAssert st.shotTableState.undoCount == 0, "a step written after a clear was kept"
    st.editShotTableCell(id, ShotColumn(name: "note"), "X5", "X6")
    doAssert st.settle(quiet() and cellNow() == "X6")
    doAssert st.shotTableState.undoCount == 1
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(quiet() and st.imported == 2)
    doAssert st.shotTableState.undoCount == 0, "the history outlived an import"
    st.editShotTableCell(id, ShotColumn(name: "note"), "alpha", "X7")
    doAssert st.settle(quiet() and st.shotTableState.undoCount == 1)
    st.openNew(root / "JobTable2")
    doAssert st.settle(quiet())
    doAssert st.shotTableState.undoCount == 0, "the history outlived the project"
    doAssert v == nil or v.view.rows.len == 0, "the old project's table stayed"
    discard st.shutdown()

  block writer_format_sort:
    # a comma decimal written by one import still sorts as a number after a later
    # import whose map uses a point, and that import's sentinel still sorts as empty
    let comma = root / "comma.csv"
    writeFile(comma, "gpstb;shot point\n" &
      "1300000001000000;1,5\n" &
      "1300000002000000;10\n" &
      "1300000003000000;2\n" &
      "1300000004000000;MISS\n")
    let point = root / "point.csv"
    writeFile(point, "ticks,station,depth\n1300000005000000,4.5,other\n")
    proc withMap(decimalComma: bool; roles: seq[ColumnRole]; sentinel: string): ShotLogMap =
      result = initShotLogMap()
      result.delimiter = if decimalComma: dlSemicolon else: dlComma
      result.decimalComma = decimalComma
      result.hasHeader = true
      result.roles = roles
      result.sentinels = if sentinel.len > 0: @[sentinel] else: @[]
    var st = start(root / "config-sort")
    st.openNew(root / "JobSort")
    st.apply Command(kind: ckImportShotLog, logPath: comma, logMapped: true,
      logMap: withMap(true, @[crGpsMicros, crShotPoint], "MISS"))
    doAssert st.settle(st.shotTableView != nil and st.shotTableView.view.rows.len == 4 and
      st.jobs.active.len == 0), "the comma log was not stored: " & st.lastSaid
    st.apply Command(kind: ckImportShotLog, logPath: point, logMapped: true,
      logMap: withMap(false, @[crGpsMicros, crShotPoint, crText], "-999.25"))
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0),
      "the point log did not ask Keep: " & st.lastSaid
    st.apply Command(kind: ckAnswerShotImport, shotAsked: st.shotImportQuestion.asked,
      shotAnswer: siaKeep)
    doAssert st.settle(st.shotTableView != nil and st.shotTableView.view.rows.len == 5 and
      st.jobs.active.len == 0), "the point log was not kept: " & st.lastSaid
    let v = st.shotTableView
    doAssert not st.shotTableMap.decimalComma, "the last map still has a decimal comma"
    doAssert "MISS" notin st.shotTableMap.sentinels
    var col = -1
    for i, c in v.columns:
      if c.role == $crShotPoint: col = i
    doAssert col >= 0, "shot point was not catalogued"
    doAssert v[].shownCell(0, crShotPoint, "") == "1,5", v[].shownCell(0, crShotPoint, "")
    doAssert v[].shownCell(3, crShotPoint, "") == "MISS", v[].shownCell(3, crShotPoint, "")
    doAssert textCount(st.recordsFile, "1,5", 0) == 1, "the stored cell was rewritten"
    let sort = newSortBuild(v.view.rows.len, [RowKey(col: col, kind: rkNumber)])
    doAssert st.shotSortStep(sort, v.view.rows.len)
    doAssert sort.order == @[0'i32, 2, 4, 1, 3], $sort.order
    # descending puts text first and an empty cell last: only this tells the first
    # import's sentinel, an empty cell, from a text cell
    let down = newSortBuild(v.view.rows.len,
      [RowKey(col: col, kind: rkNumber, descending: true)])
    doAssert st.shotSortStep(down, v.view.rows.len)
    doAssert down.order == @[1'i32, 4, 2, 0, 3], "descending: " & $down.order
    discard st.shutdown()

  removeDir(root)
  echo "tshotstore: ok"

when isMainModule: main()
