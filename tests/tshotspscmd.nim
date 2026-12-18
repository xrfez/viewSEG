## The command that writes the shot table as an SPS file: it refuses an empty table with
## the reason and no file name; its job refuses a name in use by a file or a folder (nothing is replaced)
## without a file call on the UI thread, and with a good name starts a job that writes
## the file the core writer makes for the table's rows, logs the sentences and keeps the
## outcome line, the file's path and the table's revision. A cell edited in the table is
## in the file. A row the columns cannot hold is counted and named, not written. With no
## project the import fills a table for this run: a cell edit is refused and said (the
## file is input only), and the export writes that table.
##
## Seen to fail: with the failure sentence left without its final stop, the name-in-use
## outcome was "... already exists" without the stop.
## Seen to fail: with a stop appended unconditionally, "The SPS export failed: The
## destination cannot be written.." doubled the stop of the write failure.
## Seen to fail: with the failure text numbering rows from 0, "row 0" is in it.
## Seen to fail: with the command doing nothing, "the export wrote no file". With
## the edit refused in silence, "the edit of the run's table was not refused".
## With the left-out rows left out of the outcome, "the outcome does not say a
## row was left out". With the empty table's refusal removed, "an empty table was not
## refused". With the export reading the loaded log's rows, "the table's edit is not in
## the file".
## Seen to fail: with the no-shot-point refusal removed from shotSpsWhy, "a table with no
## shot point was not refused" (the command started a job) and the sps.run row had no reason.
## Seen to fail: with the job passing `replace = true`, "an existing file was
## replaced". With the command asking the drive whether the name is taken, the
## list of file calls on the UI thread is not empty.

import std/[options, os, strutils]
import parseSEG
import viewSEG/core/[optiondocs, shotlog, shotlogsps, threads]
import viewSEG/core/app/shottable
import viewSEG/core/state {.all.}
import utils/[faultyfs, fixtures, waiting]

const T0 = 1_709_251_200_000_000'i64 ## 2024-03-01 00:00:00 UTC, in microseconds

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true
  false

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  var settings = result.settings
  settings.files.prepareNext = false
  result.apply Command(kind: ckSettings, settings: settings)

proc at(s: int): string = $(T0 + int64(s) * 1_000_000)

proc mapOf(roles: seq[ColumnRole]): ShotLogMap =
  result = initShotLogMap()
  result.hasHeader = true
  result.roles = roles
  result.dateTimePattern = EpochMicros

proc project(st: var AppState; dir: string) =
  st.apply Command(kind: ckNewProject, projectPath: dir)
  doAssert st.settle(st.inProject and st.jobs.active.len == 0),
    "the project did not open"

proc importInto(st: var AppState; path: string; map: ShotLogMap; rows: int) =
  ## Imports `path` into the project's table, which the export reads.
  st.apply Command(kind: ckImportShotLog, logPath: path, logMap: map, logMapped: true)
  doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0 and
    st.shotTableView != nil and st.shotTableView.view.rows.len == rows),
    "the log did not reach the shot table"

proc main*() =
  withFixtures fx:
    let dir = fx.dir
    let logPath = dir / "shots.csv"
    # The third row has no easting: SPS cannot hold it, so it is left out.
    writeFile(logPath, "point,line,x,y,time\n1000,10,500.5,2000.5," & at(0) & "\n" &
      "1001,10,501.5,2001.5," & at(10) & "\n1002,10,,2002.5," & at(20) & "\n")
    let map = mapOf(@[crShotPoint, crSourceLine, crX, crY, crTime])
    var opts = initShotSpsOptions()
    opts.pointCode = "V1"

    block no_project:
      var st = start(dir / "config-a")
      st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
        "the log was not read"
      # No project: the table is for this run; an edit of row 0's shot point is refused
      let point = st.shotTableView[].columnFor(crShotPoint, "")
      st.apply Command(kind: ckEditShotCell, logRow: 0, logCol: point, logCell: "1500")
      doAssert st.settle(st.jobs.active.len == 0), "the edit did not finish"
      doAssert st.said(SessionNotEdited), "the edit of the run's table was not refused"
      doAssert st.shotTableView.view.rows[0].shotPoint == 1000.0, "the log's row was changed"
      # ... and the export writes the run's table
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: dir / "run.sps")
      doAssert st.settle(not st.spsRunning and st.jobs.active.len == 0)
      doAssert fileExists(dir / "run.sps"), "the run's table was not exported"
      doAssert "1000" in readFile(dir / "run.sps")
      discard st.shutdown()

    block no_shot_point_is_refused:
      # rows, but none has a shot point: the window's Export is dimmed with NoSpsRows
      let noPointLog = dir / "nopoint.csv"
      writeFile(noPointLog, "line,x,y,time\n10,500.5,2000.5," & at(0) & "\n" &
        "10,501.5,2001.5," & at(10) & "\n")
      var st = start(dir / "config-np")
      st.project(dir / "jobnp")
      st.importInto(noPointLog, mapOf(@[crSourceLine, crX, crY, crTime]), 2)
      doAssert not st.shotTableView[].hasShotPoint, "the table has a shot point"
      let dest = dir / "np.sps"
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: dest)
      doAssert not st.spsRunning and st.jobs.active.len == 0,
        "a table with no shot point was not refused"
      doAssert st.log[st.log.len - 1].text ==
        "Ignored \"export SPS\": " & NoSpsRows,
        "the refusal: " & st.log[st.log.len - 1].text
      doAssert st.shotSpsWhy(true) == NoSpsRows and st.shotLogWhy(slSpsRun) == NoSpsRows,
        "the command and the window's tip say different things"
      doAssert not fileExists(dest), "a file was written"
      discard st.shutdown()

    block export_writes_the_table:
      var st = start(dir / "config-b")
      st.project(dir / "job")
      let dest = dir / "out" / "shots.sps"
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: dest)
      doAssert not st.spsRunning and st.said(EmptyShotTable), "an empty table was not refused"
      st.importInto(logPath, map, 3)
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: "")
      doAssert not st.spsRunning and st.said("no file name")
      # the first shot's point edited in the table, by its time
      let table = st.shotTableView
      var col = -1
      for i, c in table.columns:
        if roleOf(c) == crShotPoint: col = i
      st.apply Command(kind: ckEditShotCell, logCol: col,
        logTime: table.view.rows[0].timeUtcUs, logCell: "1500")
      doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView.revision > table.revision),
        "the edit did not reach the table"
      doAssert st.shotTableView.view.rows[0].shotPoint == 1500.0
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: dest)
      doAssert st.spsRunning, "the export did not start"
      doAssert st.spsOutcomeRevision == st.shotTableView.revision
      doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0),
        "the export did not finish"
      doAssert fileExists(dest), "the export wrote no file: " & st.spsOutcome
      doAssert st.spsWritten == dest.canonical, st.spsWritten
      let want = toSps(st.shotTableView.view, opts)
      doAssert readFile(dest) == want.text, "the file is not what the core writes"
      let back = readSps(dest, SpsOptions(revision: sps21))
      doAssert back.points.len == 2 and back.points[0].point == 1500.0 and
        back.points[1].point == 1001.0, "the table's edit is not in the file"
      doAssert "Wrote 2 rows to shots.sps" in st.spsOutcome, st.spsOutcome
      doAssert "1 row was left out" in st.spsOutcome and
        "row 3 easting is missing" in st.spsOutcome,
        "the outcome does not say a row was left out: " & st.spsOutcome
      doAssert st.said("Wrote 2 rows"), "the sentences are not in the log"
      # The job refuses a name in use, a file's or a folder's, and keeps what is there.
      let before = readFile(dest)
      let folder = dir / "folder.sps"
      createDir(folder)
      writeFile(folder / "inside", "kept")
      install()
      markUiThread()
      for taken in [dest, folder]:
        st.apply Command(kind: ckExportShotSps, spsOptions: initShotSpsOptions(),
          spsDest: taken)
        doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0)
        doAssert readFile(dest) == before, "an existing file was replaced"
        doAssert st.spsOutcome == "The SPS export failed: " & taken.canonical & " already exists.",
          st.spsOutcome
        doAssert st.spsWritten.len == 0 and st.said(st.spsOutcome)
      doAssert uiCalls().len == 0, "the UI thread called the file system: " & $uiCalls()
      setFsHook(nil)
      setIoHook(nil)
      doAssert dirExists(folder) and readFile(folder / "inside") == "kept",
        "an existing folder was replaced"
      block punctuated_failure:
        setFsHook(proc (op: FsOp; path: string) =
          if op == foWrite and path.extractFilename == "punctuated.sps":
            raise newException(OSError, "The destination cannot be written."))
        defer: setFsHook(nil)
        let rejected = dir / "punctuated.sps"
        st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: rejected)
        doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0)
        doAssert st.spsOutcome == "The SPS export failed: The destination cannot be written.",
          st.spsOutcome
        doAssert not fileExists(rejected) and st.spsWritten.len == 0 and st.said(st.spsOutcome)
      for kind, path in walkDir(dir):
        doAssert not path.endsWith(".tmp"), "a temporary file was left: " & path
      discard st.shutdown()

    block nothing_to_write:
      var st = start(dir / "config-c")
      st.project(dir / "blank-job")
      let only = dir / "blank.csv"
      # Five rows with a shot point and no easting: none can be written. The
      # failure names rows from 1 and a missing value as missing.
      var text = "line,point,x,y,time\n"
      for k in 1 .. 5: text.add "9," & $k & ",," & $(k + 1) & "," & at(k) & "\n"
      writeFile(only, text)
      st.importInto(only, mapOf(@[crSourceLine, crShotPoint, crX, crY, crTime]), 5)
      let dest = dir / "blank.sps"
      st.apply Command(kind: ckExportShotSps, spsOptions: opts, spsDest: dest)
      doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0)
      doAssert st.spsOutcome.startsWith("The SPS export failed"), st.spsOutcome
      doAssert "row 1 easting is missing" in st.spsOutcome and "row 0" notin st.spsOutcome and
        "nan" notin st.spsOutcome, "the failure's wording: " & st.spsOutcome
      doAssert "; 2 more rows" in st.spsOutcome, "more must count rows: " & st.spsOutcome
      doAssert not fileExists(dest) and st.spsWritten.len == 0
      discard st.shutdown()

when isMainModule:
  main()
