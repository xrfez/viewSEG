## A saved shot log of a writable project is stored in the job tables.
##
## Import, a cell edit and a re-map each save, and that save submits one
## replace of the view in memory. A read-only project, a project with no id
## and no project write no job row. A close while the store job is still
## queued writes nothing, and does not log a refusal. A refused ask is logged
## once, with the store's words, and not asked again.
##
## Seen to fail: with the submit left out of `tookShotSave`, `import_edit_remap`
## rejected "a saved log did not store three rows".

import std/[os, strutils]
import std/importutils
import viewSEG/core/[shotlog, shotlogstore, state]
import viewSEG/core/records/storeprotocol
import viewSEG/core/store/db
import utils/[records, waiting]

privateAccess(AppState)

const Csv = "sequence,file number,source line,shot point,index,status,note\n" &
  "1,101,10,1000,1,1,alpha\n" &
  "2,102,11,1001,2,0,beta\n" &
  "3,103,12,1002,3,void,gamma\n"

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc timesSaid(st: AppState; words: string): int =
  for e in st.log:
    if words in e.text: inc result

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
    "WHERE s.row_n = " & $row & " AND t.value = '" & value & "'"
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step(), sql
    n = q.columnInt(0))
  n

proc headerCol(st: AppState; header: string): int =
  result = -1
  for c in 0 ..< st.shotLogWidth(0):
    if st.shotLogColumn(0, c) == header: return c

proc roleCol(st: AppState; role: ColumnRole): int =
  result = -1
  for c, r in st.shotLogMap(0).roles:
    if r == role: return c

proc storeQueued(st: AppState; path: string): bool =
  for id in st.jobs.queued(jlBackground):
    let info = st.jobs.info(id)
    if info.isSome and path in info.get.spec.exclusive: return true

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
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not stored"
    doAssert st.shotLogStored(0).len > 0
    doAssert jobCount(db) == 3, "a saved log did not store three rows"
    doAssert cellText(db, "SELECT log_key FROM job_source WHERE row_n = 0") ==
      st.shotLogStored(0)
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE row_n = 0") == 1
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE row_n = 1") == 0
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE row_n = 2") == 0
    doAssert cellInt(db, "SELECT status_known FROM job_source WHERE row_n = 0") == 1
    doAssert cellText(db, "SELECT status_text FROM job_source WHERE row_n = 2") == "void"
    doAssert cellInt(db, "SELECT file_number FROM job_source WHERE row_n = 0") == 101
    doAssert cellInt(db, "SELECT sequence FROM job_source WHERE row_n = 1") == 2
    doAssert cellInt(db, "SELECT point_index FROM job_source WHERE row_n = 2") == 3
    doAssert cellInt(db, "SELECT source_line FROM job_source WHERE row_n = 1") == 11
    doAssert cellInt(db, "SELECT shot_point FROM job_source WHERE row_n = 0") == 1000
    doAssert textCount(db, "alpha", 0) == 1
    doAssert textCount(db, "beta", 1) == 1
    doAssert cellInt(db,
      "SELECT count(*) FROM job_source WHERE loaded_receivers IS NOT NULL") == 0
    let note = st.headerCol("note")
    doAssert note >= 0, "the note column was not kept"
    st.apply Command(kind: ckEditShotCell, logIndex: 0, logRow: 0, logCol: note,
      logCell: "EDITED")
    doAssert st.settle(st.shotCell(0, 0, note) == "EDITED" and st.jobs.active.len == 0),
      "the edited cell was not saved"
    doAssert jobCount(db) == 3, "an edit changed the row count"
    doAssert textCount(db, "EDITED", 0) == 1, "the edited cell was not stored"
    doAssert textCount(db, "alpha", 0) == 0, "the old text stayed"
    var mapped = st.shotLogMap(0)
    let statusCol = st.roleCol(crStatus)
    doAssert statusCol >= 0, "status was not a status column"
    mapped.roles[statusCol] = crText
    st.apply Command(kind: ckRemapShotLog, logIndex: 0, logMap: mapped)
    doAssert st.settle(st.jobs.active.len == 0 and st.roleCol(crStatus) < 0),
      "the re-map did not finish"
    doAssert jobCount(db) == 3, "a re-map changed the row count"
    doAssert cellInt(db, "SELECT status_known FROM job_source WHERE row_n = 0") == 0
    doAssert cellInt(db, "SELECT valid FROM job_source WHERE row_n = 2") == 1
    doAssert textCount(db, "void", 2) == 1, "the old status text was not stored"
    doAssert textCount(db, "EDITED", 0) == 1
    discard st.shutdown()

  block read_only:
    let config = root / "config-hold"
    let otherConfig = root / "config-ro"
    let job = root / "JobRo"
    var holder = start(config)
    holder.openNew(job)
    let projectDb = holder.recordsFile
    var other = start(otherConfig)
    other.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert other.settle(other.inProject and other.project.readOnly and
      other.jobs.active.len == 0), "the second program did not open read-only"
    other.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert other.settle(other.shotLogCount == 1 and other.recordsReady and
      other.jobs.active.len == 0)
    doAssert other.said(ReadOnlyShotLog)
    doAssert other.shotLogStored(0).len == 0
    doAssert jobCount(projectDb) == 0, "a read-only import wrote the project database"
    doAssert jobCount(other.recordsFile) == 0, "a read-only import wrote the user database"
    discard other.shutdown()
    discard holder.shutdown()

  block no_project:
    var st = start(root / "config-none")
    st.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert st.settle(st.shotLogCount == 1 and st.recordsReady and st.jobs.active.len == 0)
    doAssert st.said(ShotLogNotStored)
    doAssert st.shotLogStored(0).len == 0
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
    doAssert again.settle(again.inProject and again.project.doc.id.len == 0 and
      again.recordsReady), "a project with no id did not open"
    doAssert again.recordsFile == recordsFileIn(config), again.recordsFile
    again.apply Command(kind: ckImportShotLog, logPath: csv)
    doAssert again.settle(again.shotLogCount == 1 and again.jobs.active.len == 0)
    doAssert again.shotLogStored(0).len > 0, "a project with no id did not save the log"
    doAssert jobCount(again.recordsFile) == 0, "a project with no id wrote the user database"
    doAssert jobCount(projectDb) == 0, "a project with no id wrote the project database"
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
    let id = st.jobs.submit(storeShotLogSpec("x.csv", st.recordsFile),
      storeShotLogWork("x.csv", ShotView(), ShotLogMap(), @[], access, st.inbox.poster))
    doAssert st.settle(st.jobs.info(id).get.state == jsDone and
      st.timesSaid("there is no such database") == before + 1),
      "a refused ask was not logged once"
    doAssert jobCount(st.recordsFile) == 0
    discard st.shutdown()

  removeDir(root)
  echo "tshotstore: ok"

when isMainModule: main()
