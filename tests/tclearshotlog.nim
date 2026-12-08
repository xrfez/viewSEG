## Clear shot log in `core`, without a window (`ckClearShotLog`, Project > Clear shot log...):
##
## - no log loaded: the command is ignored, and the log says so;
## - outside a project: every loaded log is gone (the count, the map's shot layers), the file it
##   was read from is the same bytes and still there, and the log said how many were cleared;
## - in a project: the shot table is emptied (no copy under `shotlogs/` is ever written), a
##   project saved and opened again has no log and no shots, and the remembered column map is
##   left as it was;
## - several logs are all cleared by one command;
## - a log read while the command comes: the read is cancelled and nothing of it arrives later;
## - a project opened again loads no log but its shot table has shots: Clear shot log is
##   allowed and empties the table.
##
## Seen to fail: with the table's clear left out, "Clear left the shot table"; with the jobs
## under way not cancelled, "a log arrived after Clear"; with the map's layers kept, "the map
## keeps the shot layer"; with `shotLogsHeld` counting only loaded logs, "the table's shots
## cannot be cleared".

import std/[os, options, strutils]
import viewSEG/core/[shotlog, state, survey]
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
    doAssert st.settle(st.shotLogCount == 2 and st.jobs.active.len == 0), "the logs were not read"
    doAssert st.shotLayers == 2
    st.apply Command(kind: ckClearShotLog)
    doAssert st.shotLogCount == 0, "a log was kept"
    doAssert st.shotLayers == 0, "the map keeps the shot layer"
    doAssert st.said("2 logs"), "the count is not said"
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
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0 and
      st.tableShots > 0), "the import did not reach the shot table"
    doAssert not dirExists(job / "shotlogs"), "a copy was written"
    let remembered = st.project.doc.lastShotMap.isSome
    doAssert remembered, "the import remembered no map"
    st.apply Command(kind: ckClearShotLog)
    doAssert st.shotLogCount == 0
    doAssert st.settle(st.tableShots == 0 and st.jobs.active.len == 0),
      "Clear left the shot table"
    doAssert st.project.doc.lastShotMap.isSome == remembered, "the remembered map changed"
    doAssert readFile(Sample) == original, "the log file changed"
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    doAssert st.shotLogCount == 0 and st.tableShots == 0, "a cleared log came back"
    discard st.shutdown()

  block a_read_under_way:
    var st = start(root / "config-way")
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    st.apply Command(kind: ckClearShotLog)
    doAssert not st.said("no shot log is loaded"), "a read under way is a log to clear"
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.shotLogCount == 0, "a log arrived after Clear"
    discard st.shutdown()

  block table_after_reopen:
    let job = root / "JobAgain"
    var st = start(root / "config-again")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0 and st.tableShots > 0)
    st.flushFiles()
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and st.tableShots > 0),
      "the shot table was not read"
    doAssert st.shotLogCount == 0, "an open loaded a log"
    doAssert st.shotLogsHeld == 1, "the table's shots cannot be cleared"
    st.apply Command(kind: ckClearShotLog)
    doAssert not st.said("no shot log is loaded"), "the table's shots were ignored"
    doAssert st.settle(st.tableShots == 0 and st.jobs.active.len == 0),
      "Clear left the shot table"
    doAssert st.shotLogsHeld == 0
    discard st.shutdown()
  echo "tclearshotlog: ok"

when isMainModule: main()
