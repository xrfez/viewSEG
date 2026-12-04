## The project replaces copies by the SPS record kinds they hold.
## Treating a mixed SPS file as a whole-survey import removed the accepted R copy.

import std/[os, strutils]
import viewSEG/core/records/schema
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
import utils/[fixtures, records, waiting]

const Land = "samples/land/land"

proc importSurvey(st: var AppState; paths: varargs[string]) =
  var files: seq[JoinFile]
  for path in paths: files.add JoinFile(path: path, kind: jkSps)
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFiles: files)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and
    st.jobs.active.len == 0)
  doAssert st.project.survey == srLoaded, "the project did not finish importing the survey: " &
    st.project.surveyNote

proc surveyCopy(st: AppState; name: string): string =
  for copy in st.project.doc.survey:
    if copy.copy.extractFilename == name: return st.project.dir / copy.copy
  doAssert false, "the project has no copy of " & name

proc rows(path, sql: string): int64 =
  var count = -1'i64
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step()
    count = q.columnInt(0))
  result = count

proc main*() =
  block:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.importSurvey(Land & ".r")
      let receiver = st.surveyCopy("land.r")
      let before = readFile(receiver)
      let path = st.recordsFile
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec "UPDATE preplot_receiver SET elevation=-10"
      let mixed = fx.dir / "sources-and-relations.sps"
      writeFile(mixed, readFile(Land & ".s") & readFile(Land & ".x"))
      st.importSurvey(mixed)
      doAssert fileExists(receiver) and readFile(receiver) == before,
        "one S+X file removed the accepted R copy"
      doAssert st.surveyCopy("land.r") == receiver
      doAssert rows(path, "SELECT count(*) FROM preplot_receiver WHERE elevation=-10") == 96
      doAssert rows(path, "SELECT count(*) FROM job_receiver") == 96
      doAssert rows(path, "SELECT count(*) FROM preplot_source") == 6

      let csv = fx.dir / "source-stations.csv"
      writeFile(csv, "kind,line,point,x,y\nS,2001,101,10,20\n")
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: csv, kind: jkCsv, role: crColumn)])
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      let csvCopy = st.surveyCopy(csv.extractFilename)
      let mixedCopy = st.surveyCopy(mixed.extractFilename)
      let headerOnly = fx.dir / "empty.s"
      writeFile(headerOnly, readFile(Land & ".s").splitLines[0] & "\n")
      st.importSurvey(headerOnly)
      doAssert not fileExists(mixedCopy), "an earlier copy holding S stayed after S was replaced"
      doAssert fileExists(receiver), "a header-only S import removed the accepted R copy"
      doAssert fileExists(csvCopy), "an S import replaced a CSV table"
      doAssert rows(path, "SELECT count(*) FROM preplot_source") == 0

      removeFile(receiver)
      st.importSurvey(Land & ".r")
      doAssert fileExists(st.surveyCopy("land.r")), "the missing copy prevented reimporting R"
      discard st.shutdown()

  block:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.importSurvey(Land & ".x")
      let earlierX = st.surveyCopy("land.x")
      let directO = fx.dir / "relations.o"
      writeFile(directO, readFile(Land & ".x").replace("\nX", "\nO"))
      st.importSurvey(directO)
      discard st.surveyCopy(directO.extractFilename)
      doAssert fileExists(earlierX), "an O file replaced the X copy"
      discard st.shutdown()

when isMainModule:
  main()
