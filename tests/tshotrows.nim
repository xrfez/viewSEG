## A shot log's job rows follow its import, remove and clear, never an open.
##
## The import stores the log's rows. Opening the project again leaves them as
## they are; opening it with its database gone loads the log for the map and
## leaves the job table empty (the rows come from an import, not an open).
## Removing one stored log deletes its key and leaves another. Clear shot log
## deletes every stored name it removes.
##
## Seen to fail: with `tookShotLoad` storing the loaded log again,
## `open_never_refills` rejected "an open refilled the log's rows". With the
## delete left out of `removeShotLogCmd`, `remove_one` rejected "a removed log
## kept its rows".
## With the delete left out of `clearShotLogCmd`, `clear_both` rejected
## "Clear left the first log's rows".

import std/os
import viewSEG/core/state
import viewSEG/core/store/db
import utils/[records, waiting]

const CsvA = "sequence,file number,source line,shot point,index,status,note\n" &
  "1,101,10,1000,1,1,alpha\n" &
  "2,102,11,1001,2,0,beta\n" &
  "3,103,12,1002,3,void,gamma\n"
const CsvB = "sequence,file number,source line,shot point,index,status\n" &
  "4,201,20,2000,1,1\n" &
  "5,202,21,2001,2,1\n"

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

proc keyCount(path, key: string): int64 =
  var n: int64 = -1
  readDb(path, proc (db: Database) =
    let q = db.prepare("SELECT count(*) FROM job_source WHERE log_key = ?1")
    q.bindText(1, key)
    doAssert q.step()
    n = q.columnInt(0))
  doAssert n >= 0, path
  n

proc forgetDb(path: string) =
  for suffix in ["", "-wal", "-shm", "-journal"]:
    let f = path & suffix
    if fileExists(f): removeFile(f)

proc openNew(st: var AppState; job: string) =
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
    "the project did not open"

proc importBoth(st: var AppState; a, b: string) =
  st.apply Command(kind: ckImportShotLog, logPath: a)
  st.apply Command(kind: ckImportShotLog, logPath: b)
  doAssert st.settle(st.shotLogCount == 2 and st.jobs.active.len == 0),
    "the logs were not stored"

proc main*() =
  let root = getTempDir() / ("viewseg-shotrows-" & $getCurrentProcessId())
  removeDir(root)
  createDir(root)
  let csvA = root / "three.csv"
  let csvB = root / "two.csv"
  writeFile(csvA, CsvA)
  writeFile(csvB, CsvB)

  block open_never_refills:
    let config = root / "config-open"
    let job = root / "JobOpen"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.apply Command(kind: ckImportShotLog, logPath: csvA)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not stored"
    let rows = int64(st.shotView(0).rows.len)
    let key = st.shotLogStored(0)
    doAssert rows > 0 and key.len > 0
    doAssert keyCount(db, key) == rows, "the save did not store the log"
    doAssert jobCount(db) == rows, "the save stored a different count"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not close"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.shotLogCount == 1 and st.recordsReady and
      st.jobs.active.len == 0), "the open did not load the log"
    doAssert keyCount(db, key) == rows, "an open doubled or dropped the rows"
    doAssert jobCount(db) == rows, "an open changed the count"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not close again"
    forgetDb(db)
    doAssert not fileExists(db), "the database was not dropped"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.shotLogCount == 1 and st.recordsReady and
      st.jobs.active.len == 0), "the log was not loaded"
    doAssert st.shotLogStored(0) == key
    doAssert int64(st.shotView(0).rows.len) == rows
    doAssert keyCount(db, key) == 0, "an open refilled the log's rows"
    doAssert jobCount(db) == 0, "an open stored job rows"
    discard st.shutdown()

  block remove_one:
    let config = root / "config-remove"
    let job = root / "JobRemove"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.importBoth(csvA, csvB)
    let keyA = st.shotLogStored(0)
    let keyB = st.shotLogStored(1)
    let rowsB = int64(st.shotView(1).rows.len)
    doAssert keyA != keyB and keyCount(db, keyA) > 0 and keyCount(db, keyB) == rowsB
    st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not removed"
    doAssert keyCount(db, keyA) == 0, "a removed log kept its rows"
    doAssert keyCount(db, keyB) == rowsB, "another log's rows were deleted"
    discard st.shutdown()

  block clear_both:
    let config = root / "config-clear"
    let job = root / "JobClear"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.importBoth(csvA, csvB)
    let keyA = st.shotLogStored(0)
    let keyB = st.shotLogStored(1)
    doAssert keyCount(db, keyA) > 0 and keyCount(db, keyB) > 0
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(st.shotLogCount == 0 and st.jobs.active.len == 0),
      "the logs were not cleared"
    doAssert keyCount(db, keyA) == 0, "Clear left the first log's rows"
    doAssert keyCount(db, keyB) == 0, "Clear left the second log's rows"
    doAssert jobCount(db) == 0, "Clear left job rows"
    discard st.shutdown()

  removeDir(root)
  echo "tshotrows: ok"

when isMainModule: main()
