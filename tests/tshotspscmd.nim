## The command that writes a loaded shot log as an SPS file: it refuses an
## unknown log and no file name, its job refuses a name in use by a file or a
## folder (nothing is replaced) without a file call on the UI thread, and
## with a good name starts a job that writes the file the core writer makes for
## the same rows, logs the sentences and keeps the outcome line and the file's
## path. A row the columns cannot hold is counted and named, not written. With no
## project there is no shot table, so a cell edit is refused and said (the file is
## input only), and the file written holds the rows as read.
##
## Seen to fail: with the failure text numbering rows from 0, "row 0" is in it.
## Seen to fail: with the command doing nothing, "the export wrote no file". With
## the name in use not refused, "the name in use was not refused". With the edit
## refused in silence, "the edit with no shot table was not refused".
## With the left-out rows left out of the outcome, "the outcome does not say a
## row was left out".
## Seen to fail: with the job passing `replace = true`, "an existing file was
## replaced". With the command asking the drive whether the name is taken, the
## list of file calls on the UI thread is not empty.

import std/[os, strutils]
import parseSEG
import viewSEG/core/[shotlog, shotlogsps, threads]
import viewSEG/core/state {.all.}
import utils/[faultyfs, waiting]

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true
  false

proc start(): AppState =
  result = initAppState()
  var settings = result.settings
  settings.files.prepareNext = false
  result.apply Command(kind: ckSettings, settings: settings)

proc main*() =
  let dir = getTempDir() / ("viewseg-spscmd-" & $getCurrentProcessId())
  removeDir(dir)
  createDir(dir)
  defer: removeDir(dir)
  let logPath = dir / "shots.csv"
  # The third row has no easting: SPS cannot hold it, so it is left out.
  writeFile(logPath, "point,line,x,y\n1000,10,500.5,2000.5\n1001,10,501.5,2001.5\n" &
    "1002,10,,2002.5\n")
  var map = initShotLogMap()
  map.hasHeader = true
  map.roles = @[crShotPoint, crSourceLine, crX, crY]
  var opts = initShotSpsOptions()
  opts.pointCode = "V1"

  block export_writes_the_file:
    var st = start()
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0),
      "the log was not read"
    let dest = dir / "out" / "shots.sps"
    st.apply Command(kind: ckExportShotSps, spsLog: 5, spsOptions: opts, spsDest: dest)
    doAssert not st.spsRunning and st.said("no such shot log")
    st.apply Command(kind: ckExportShotSps, spsLog: 0, spsOptions: opts, spsDest: "")
    doAssert not st.spsRunning and st.said("no file name")
    # No project, no shot table: an edit of row 0's shot point is refused and said.
    st.apply Command(kind: ckEditShotCell, logIndex: 0, logRow: 0, logCol: 0, logCell: "1500")
    doAssert st.settle(st.jobs.active.len == 0 and not st.shotLogBusy(0)),
      "the edit did not finish"
    doAssert st.said(ShotEditNeedsTable), "the edit with no shot table was not refused"
    doAssert st.shotView(0).rows[0].shotPoint == 1000.0, "the log's row was changed"
    st.apply Command(kind: ckExportShotSps, spsLog: 0, spsOptions: opts, spsDest: dest)
    doAssert st.spsRunning, "the export did not start"
    doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0),
      "the export did not finish"
    doAssert fileExists(dest), "the export wrote no file: " & st.spsOutcome
    doAssert st.spsWritten == dest.canonical, st.spsWritten
    let want = toSps(st.shotView(0), opts)
    doAssert readFile(dest) == want.text, "the file is not what the core writes"
    let back = readSps(dest, SpsOptions(revision: sps21))
    doAssert back.points.len == 2 and back.points[0].point == 1000.0,
      "the file does not hold the rows as read"
    doAssert "Wrote 2 rows to shots.sps" in st.spsOutcome, st.spsOutcome
    doAssert "1 row was left out" in st.spsOutcome and "row 3 easting is missing" in st.spsOutcome,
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
      st.apply Command(kind: ckExportShotSps, spsLog: 0, spsOptions: initShotSpsOptions(),
        spsDest: taken)
      doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0)
      doAssert readFile(dest) == before, "an existing file was replaced"
      doAssert st.spsOutcome == "The SPS export failed: " & taken.canonical & " already exists",
        st.spsOutcome
      doAssert st.spsWritten.len == 0 and st.said(st.spsOutcome)
    doAssert uiCalls().len == 0, "the UI thread called the file system: " & $uiCalls()
    setFsHook(nil)
    setIoHook(nil)
    doAssert dirExists(folder) and readFile(folder / "inside") == "kept",
      "an existing folder was replaced"
    for kind, path in walkDir(dir):
      doAssert not path.endsWith(".tmp"), "a temporary file was left: " & path
    discard st.shutdown()

  block nothing_to_write:
    var st = start()
    let only = dir / "blank.csv"
    # Five rows with a shot point and no easting: none can be written. The
    # failure names rows from 1 and a missing value as missing.
    writeFile(only, "line,point,x,y\n9,1,,2\n9,2,,3\n9,3,,4\n9,4,,5\n9,5,,6\n")
    var m = initShotLogMap()
    m.hasHeader = true
    m.roles = @[crSourceLine, crShotPoint, crX, crY]
    st.apply Command(kind: ckImportShotLog, logPath: only, logMap: m, logMapped: true)
    doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
    let dest = dir / "blank.sps"
    st.apply Command(kind: ckExportShotSps, spsLog: 0, spsOptions: opts, spsDest: dest)
    doAssert st.settle(not st.spsRunning and st.spsOutcome.len > 0)
    doAssert st.spsOutcome.startsWith("The SPS export failed"), st.spsOutcome
    doAssert "row 1 easting is missing" in st.spsOutcome and "row 0" notin st.spsOutcome and
      "nan" notin st.spsOutcome, "the failure's wording: " & st.spsOutcome
    doAssert "; 2 more rows" in st.spsOutcome, "more must count rows: " & st.spsOutcome
    doAssert not fileExists(dest) and st.spsWritten.len == 0
    discard st.shutdown()

when isMainModule:
  main()
