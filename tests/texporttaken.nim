## The files a report's Export CSV never writes over (`core/exporttaken`), without a window:
##
## - the files given as read by a scan, and the records database;
## - outside a project: the file a loaded shot log was read from, and a loaded survey file;
## - in a project: the folder's copy of the records database, the project document and the
##   file the log was read from; a shot log is not copied under `shotlogs/`;
## - a new file in the project folder is not one of them.
##
## Without the protected folder, an export could replace an unlisted survey copy.
## Seen to fail, each line of `exportTaken` left out alone: the records database ("the records
## database can be written over"), a shot log's file ("the shot-log file can be written
## over"), the map's survey files ("the survey file can be written over") and the project's
## files ("the database's folder copy can be written over").

import std/os
import viewSEG/core/[command, exporttaken, project, state]
import viewSEG/core/records/travelnames
import utils/waiting

const
  Land = currentSourcePath().parentDir.parentDir / "samples" / "land"
  ShotLog = Land / "shotlog.csv"
  Relations = Land / "land.x"

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc main*() =
  let root = getTempDir() / ("viewseg-exporttaken-" & $getCurrentProcessId())
  createDir(root)
  defer: removeDir(root)

  block outside_a_project:
    var st = start(root / "config-out")
    st.apply Command(kind: ckImportShotLog, logPath: ShotLog)
    st.apply Command(kind: ckLoadSurvey, paths: @[Relations])
    doAssert st.settle(st.shotTableListed and st.survey.layers.len > 0 and
      st.jobs.active.len == 0), "the shot log and the survey file were not read"
    let read = root / "line" / "one.sgd"
    let taken = exportTaken(st, [read])
    doAssert read in taken, "a file the scan read can be written over"
    doAssert st.recordsFile.len > 0 and normalizedPath(st.recordsFile) in taken,
      "the records database can be written over"
    doAssert normalizedPath(ShotLog) in taken, "the shot-log file can be written over"
    doAssert normalizedPath(Relations) in taken, "the survey file can be written over"
    doAssert root / "missing-traces.csv" notin taken
    discard st.shutdown()

  block in_a_project:
    let job = root / "JobExport"
    var st = start(root / "config-in")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
    st.apply Command(kind: ckImportShotLog, logPath: ShotLog)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the shot log was not loaded"
    let taken = exportTaken(st)
    doAssert normalizedPath(st.recordsFile) in taken, "the records database can be written over"
    doAssert normalizedPath(job / FolderCopyName) in taken,
      "the database's folder copy can be written over"
    doAssert job / "survey" / "files" / "old.s" in taken, "export allowed over legacy copy"
    doAssert normalizedPath(job.documentOf) in taken, "the project document can be written over"
    doAssert normalizedPath(ShotLog) in taken, "the shot-log file can be written over"
    doAssert normalizedPath(job / "missing-traces.csv") notin taken,
      "a new file in the project folder is refused"
    discard st.shutdown()
  echo "texporttaken: ok"

when isMainModule:
  main()
