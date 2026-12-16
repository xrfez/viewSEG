## The held set, the map and the reopened map agree when files supply different kinds.
## Replacing all S records on a point merge loses stations the new file does not name.
## Clearing a mixed row when its X is replaced loses its retained receiver and source records.

import std/[os, strutils]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
import utils/[fixtures, records, waiting]

const Land = "samples/land/land"

proc importSurvey(st: var AppState; paths: varargs[string]) =
  var files: seq[JoinFile] = @[]
  for path in paths: files.add JoinFile(path: path, kind: jkSps)
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFiles: files)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and st.jobs.active.len == 0)
  doAssert st.joinReport.outcome == joMapOnly, st.joinReport.words.join(" ")

proc rows(path, sql: string): int64 =
  var count = -1'i64
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step()
    count = q.columnInt(0))
  result = count

proc mapCount(st: AppState; role: PointRole): int =
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile: result += layer.counts[role].given

proc checkMap(st: AppState; x: int) =
  let db = st.recordsFile
  doAssert st.mapCount(prSource) == 6
  doAssert st.mapCount(prReceiver) == 96
  doAssert rows(db, "SELECT count(*) FROM preplot_source") == st.mapCount(prSource)
  doAssert rows(db, "SELECT count(*) FROM preplot_receiver") == st.mapCount(prReceiver)
  doAssert rows(db, "SELECT count(*) FROM job_receiver") == 96
  doAssert st.projectSurvey()[].relationCount(rdSource) == x
  doAssert rows(db, "SELECT sum(records) FROM survey_part WHERE kind='x'") == x
  doAssert st.survey.held - {scORecords} == {scSources, scReceivers, scXRecords}
  doAssert rows(db, "SELECT count(*) FROM survey_file WHERE state=0") == 0

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let project = fx.dir / "Project"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: project)
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    let mixed = fx.dir / "mixed.sps"
    let source = fx.dir / "shots.s"
    let receiver = fx.dir / "receivers.o"
    let relations = readFile(Land & ".x")
    let oldSources = readFile(Land & ".s")
    writeFile(mixed, oldSources & "C late records\n".repeat(400) &
      readFile(Land & ".r") & relations)
    for line in oldSources.splitLines:
      if line.startsWith("S"):
        writeFile(source, line & "\n")
        break
    st.importSurvey(mixed)
    st.checkMap(12)
    st.importSurvey(source)
    st.checkMap(12)
    let db = st.recordsFile
    doAssert rows(db, "SELECT count(*) FROM preplot_source JOIN survey_file f ON f.id=file " &
      "WHERE f.name='shots.s'") == 1
    doAssert rows(db, "SELECT count(*) FROM preplot_source JOIN survey_file f ON f.id=file " &
      "WHERE f.name='mixed.sps'") == 5
    var one = ""
    for line in relations.splitLines:
      one.add line & "\n"
      if line.startsWith("X"): break
    let replacement = fx.dir / "replacement.x"
    writeFile(replacement, one)
    writeFile(receiver, relations.replace("\nX", "\nO"))
    st.importSurvey(replacement, receiver)
    st.checkMap(1)
    doAssert rows(db, "SELECT count(*) FROM survey_part p JOIN survey_file f ON f.id=p.file " &
      "WHERE p.kind='x' AND f.name='mixed.sps'") == 0
    doAssert rows(db, "SELECT count(*) FROM survey_file WHERE made_from<>''") == 0
    doAssert rows(db, "SELECT count(*) FROM survey_part p JOIN survey_file f ON f.id=p.file " &
      "WHERE p.kind='o' AND f.name='receivers.o'") > 0
    doAssert not fileExists(project / SurveyStoreName)
    removeFile(mixed)
    removeFile(source)
    removeFile(replacement)
    removeFile(receiver)
    discard st.shutdown()
    st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: project)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    doAssert st.projectSurvey() != nil, st.project.surveyNote
    st.checkMap(1)
    discard st.shutdown()

when isMainModule:
  main()
