## A shot log's rows follow its import and the clear, never an open.
##
## The import merges the log's rows into the project's shot table by time. Opening
## the project again loads no log (the project keeps no copy) and leaves the rows as
## they are; opening it with its database gone leaves the shot table empty (the rows
## come from an import, not an open). A second log merges in Keep mode beside the
## first; removing a loaded log, even the last, leaves the table as it is; Clear shot
## log empties it.
##
## An agent's import may give its own answer to the missing-shots question (D477): with
## `logAnswer` remove the shots the file lacks go at once and Messages counts them; keep
## leaves them; cancel is refused; without an answer the question waits for the user and
## nothing is written. Seen to fail: with the answer left out of `question` (every import
## asks), `agent_answer` rejected "an import with its own answer did not merge"; with the
## cancel refusal left out of `importShotLogCmd`, it rejected "an import's own cancel was
## not refused".
##
## Seen to fail: with the store job's answer Remove instead of Keep, `remove_one`
## rejected "the second log removed the first one's shots". With the clear left out
## of `clearShotLogCmd`, `clear_both` rejected "Clear left job rows". With the table
## cleared when the last log is removed, `remove_only` rejected "removing the only
## log emptied the shot table".

import std/[options, os, strutils]
import viewSEG/core/state
import viewSEG/core/store/db
import utils/[records, waiting]

const CsvA = "sequence,file number,source line,shot point,index,status,note,gpstb\n" &
  "1,101,10,1000,1,1,alpha,1300000001000000\n" &
  "2,102,11,1001,2,0,beta,1300000002000000\n" &
  "3,103,12,1002,3,void,gamma,1300000003000000\n"
const CsvB = "sequence,file number,source line,shot point,index,status,gpstb\n" &
  "4,201,20,2000,1,1,1400000004000000\n" &
  "5,202,21,2001,2,1,1400000005000000\n"
const Between = 1_650_000_000_000_000'i64
  ## after log A's times, before log B's (GPSTB counts from 1980: as UTC since 1970 the
  ## logs' times are about 315964800 s later)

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

proc countOf(path: string; fromB: bool): int64 =
  ## The shots of log A, or of log B, by their times.
  var n: int64 = -1
  readDb(path, proc (db: Database) =
    let q = db.prepare("SELECT count(*) FROM job_source WHERE (time_utc_us > ?1) = ?2")
    q.bindInt(1, Between)
    q.bindInt(2, if fromB: 1 else: 0)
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

proc keepAsked(st: var AppState) =
  ## Answers Keep when an import asks about shots the other log brought.
  let q = st.shotImportQuestion
  if q.asked > 0:
    st.apply Command(kind: ckAnswerShotImport, shotAsked: q.asked, shotAnswer: siaKeep)

proc importBoth(st: var AppState; a, b: string) =
  st.apply Command(kind: ckImportShotLog, logPath: a)
  st.apply Command(kind: ckImportShotLog, logPath: b)
  doAssert st.settle((st.keepAsked(); st.shotLogCount == 2 and st.jobs.active.len == 0)),
    "the logs were not stored"

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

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
    doAssert rows > 0
    doAssert countOf(db, false) == rows, "the save did not store the log"
    doAssert jobCount(db) == rows, "the save stored a different count"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not close"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0 and
      st.shotTableView != nil and st.shotTableView.view.rows.len == rows),
      "the open did not read the shot table"
    doAssert st.shotLogCount == 0, "an open loaded a log"
    doAssert countOf(db, false) == rows, "an open doubled or dropped the rows"
    doAssert jobCount(db) == rows, "an open changed the count"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not close again"
    forgetDb(db)
    doAssert not fileExists(db), "the database was not dropped"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0),
      "the project did not open"
    doAssert st.shotLogCount == 0, "an open loaded a log"
    doAssert countOf(db, false) == 0, "an open refilled the log's rows"
    doAssert jobCount(db) == 0, "an open stored job rows"
    discard st.shutdown()

  block remove_one:
    let config = root / "config-remove"
    let job = root / "JobRemove"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.importBoth(csvA, csvB)
    let rowsA = int64(st.shotView(0).rows.len)
    let rowsB = int64(st.shotView(1).rows.len)
    doAssert countOf(db, true) == rowsB, "the second log was not stored"
    doAssert countOf(db, false) == rowsA, "the second log removed the first one's shots"
    st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not removed"
    doAssert countOf(db, false) == rowsA, "removing one log changed the shot table"
    doAssert countOf(db, true) == rowsB, "another log's rows were deleted"
    discard st.shutdown()

  block remove_only:
    let config = root / "config-remove-only"
    let job = root / "JobRemoveOnly"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.apply Command(kind: ckImportShotLog, logPath: csvA)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not stored"
    let rows = int64(st.shotView(0).rows.len)
    doAssert rows > 0 and jobCount(db) == rows, "the log's rows were not stored"
    st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
    doAssert st.settle(st.shotLogCount == 0 and st.jobs.active.len == 0),
      "the log was not removed"
    doAssert jobCount(db) == rows, "removing the only log emptied the shot table"
    discard st.shutdown()

  block clear_both:
    let config = root / "config-clear"
    let job = root / "JobClear"
    var st = start(config)
    st.openNew(job)
    let db = st.recordsFile
    st.importBoth(csvA, csvB)
    doAssert countOf(db, false) > 0 and countOf(db, true) > 0
    st.apply Command(kind: ckClearShotLog)
    doAssert st.settle(st.shotLogCount == 0 and st.jobs.active.len == 0),
      "the logs were not cleared"
    doAssert jobCount(db) == 0, "Clear left job rows"
    discard st.shutdown()

  block agent_answer:
    var st = start(root / "config-answer")
    st.openNew(root / "JobAnswer")
    let db = st.recordsFile
    st.agentLevel = alKeep
    st.apply Command(kind: ckImportShotLog, origin: coAgent, logPath: csvA)
    doAssert st.settle(st.jobs.active.len == 0 and countOf(db, false) > 0), "A was not stored"
    let rowsA = countOf(db, false)
    # no answer: the question waits for the user, nothing is written
    st.apply Command(kind: ckImportShotLog, origin: coAgent, logPath: csvB)
    doAssert st.settle(st.shotImportQuestion.asked > 0 and st.jobs.active.len == 0),
      "an import without an answer did not ask"
    doAssert countOf(db, false) == rowsA and countOf(db, true) == 0,
      "the import wrote before the question was answered"
    st.apply Command(kind: ckAnswerShotImport, shotAsked: st.shotImportQuestion.asked,
      shotAnswer: siaCancel)
    doAssert st.settle(st.shotImportQuestion.asked == 0 and st.jobs.active.len == 0)
    # cancel is not an import's own answer
    st.apply Command(kind: ckImportShotLog, origin: coAgent, logPath: csvB,
      logAnswer: some(siaCancel))
    doAssert st.said("an import's own answer is remove or keep"),
      "an import's own cancel was not refused"
    doAssert st.jobs.active.len == 0 and st.shotImportQuestion.asked == 0
    # remove: A's shots go without a question, and Messages counts them
    st.apply Command(kind: ckImportShotLog, origin: coAgent, logPath: csvB,
      logAnswer: some(siaRemove))
    doAssert st.settle(st.jobs.active.len == 0 and countOf(db, true) > 0),
      "an import with its own answer did not merge"
    doAssert st.shotImportQuestion.asked == 0, "an import with its own answer asked"
    doAssert countOf(db, false) == 0, "the answer remove left the shots the file lacks"
    doAssert st.said($rowsA & " shots of the shot table are not in two: removed with " &
      "their results, as the import asked."), "the removed shots were not counted"
    doAssert st.said(", " & $rowsA & " removed."), "the summary did not count the removed"
    let rowsB = countOf(db, true)
    # keep: B's shots stay beside A's
    st.apply Command(kind: ckImportShotLog, origin: coAgent, logPath: csvA,
      logAnswer: some(siaKeep))
    doAssert st.settle(st.jobs.active.len == 0 and countOf(db, false) == rowsA),
      "an import with the answer keep did not merge"
    doAssert countOf(db, true) == rowsB, "the answer keep removed shots"
    doAssert st.said($rowsB & " shot" & (if rowsB == 1: "" else: "s") & " of the shot table " &
      (if rowsB == 1: "is" else: "are") & " not in three: kept, as the import asked."),
      "the kept shots were not said"
    discard st.shutdown()

  removeDir(root)
  echo "tshotrows: ok"

when isMainModule: main()
