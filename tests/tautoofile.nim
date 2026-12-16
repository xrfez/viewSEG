## An import naming two X files is refused before it can replace the held survey.
## O relations derived from X are held with their provenance, restored from the database
## and replaced with the X. Choosing an O alongside X uses the chosen records.
## Without generating O at import the packed O relation count was zero.

import std/[os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/ofile
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
import utils/[fixtures, records, steps, waiting]

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true

proc times(st: AppState; text: string): int =
  for e in st.log:
    if text in e.text: inc result

proc layerWith(st: AppState; O: bool): bool =
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    if l.origin == loSurveyFile and (if O: l.relationRuns > l.xRuns else: l.xRuns > 0):
      return true

proc importAll(st: var AppState; files: seq[JoinFile]) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files,
    joinUnits: JoinUnits(survey: suMetres))
  doAssert st.settle(st.joinReport.serial > before and not st.importing and
    not st.oFileRunning and st.jobs.active.len == 0), "the import did not end"

proc folder(dir: string): Table[string, string] =
  ## The names and bytes of the files directly in `dir`.
  for f in walkFiles(dir / "*"): result[f.extractFilename] = readFile(f)

proc openProject(st: var AppState; fx: Fixtures; job: string) =
  let field = fx.dir / "field"
  createDir(field)
  st.rememberFilesIn(fx.dir / "config")
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)

proc kept(st: AppState; names: int): bool =
  st.project.survey == srLoaded and st.jobs.active.len == 0 and
    st.project.doc.survey.len == names

proc reopened(fx: Fixtures; job: string): AppState =
  result = initAppState()
  result.rememberFilesIn(fx.dir / "config")
  result.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert result.settle(result.inProject and result.projectOpening.len == 0 and
    result.project.survey == srLoaded and result.jobs.active.len == 0)

proc oNames(st: AppState; generated = true): seq[string] =
  var names: seq[string] = @[]
  readDb(st.recordsFile, proc(db: Database) =
    let condition = if generated: "<>''" else: "=''"
    let q = db.prepare("SELECT DISTINCT f.name FROM survey_file f " &
      "JOIN survey_part p ON p.file=f.id WHERE p.kind='o' AND f.state=1 " &
      "AND f.made_from" & condition & " ORDER BY f.name")
    while q.step():
      names.add q.columnText(0))
  result = names

proc checkO(st: AppState; name: string; generated = true) =
  doAssert st.layerWith(true) and st.layerWith(false), "the held map lost X or O"
  doAssert st.oNames(generated) == @[name], "the project holds the wrong O relations"
  doAssert st.oNames(not generated).len == 0
  let relations = st.projectSurvey()[].relationCount(rdReceiver)
  readDb(st.recordsFile, proc(db: Database) =
    let q = db.prepare("SELECT sum(records) FROM survey_part WHERE kind='o'")
    doAssert q.step() and q.columnInt(0) == relations,
      "packed O records and the map disagree"
    doAssert q.columnInt(0) > 0, "no generated O records were held")

proc main*() =
  installSteps()
  block no_project_no_file:
    withFixtures fx:
      let sv = fx.surveySps()
      let before = folder(fx.dir)
      var st = initAppState()
      st.importAll(sps(sv.s, sv.r, sv.x))
      doAssert folder(fx.dir) == before, "a file was written or changed beside the survey"
      doAssert st.layerWith(false) and not st.layerWith(true)
      doAssert st.said("No O file is made (no project is open): receiver gathers and the " &
        "receiver-side reports take the receivers' shots from the X records."), "not said"
      doAssert st.oFileWritten.len == 0
      st.shutdown()


  block storedAndReplaced:
    withFixtures fx:
      let first = fx.surveySpsIn("one", "", "")
      let second = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Project"
      let before = folder(fx.dir)
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(first.s, first.r, first.x))
      doAssert st.kept(4), $st.project.doc.survey.mapIt(it.original.absolute) & " " &
        st.joinReport.words.join(" ")
      st.checkO("one.ops")
      doAssert st.times("Survey imported") == 1
      doAssert folder(fx.dir) == before and toSeq(walkDirRec(job / "survey")).len == 0,
        "import wrote a loose survey file"
      let refused = st.times("both hold relations")
      let held = st.project.doc.survey
      st.apply Command(kind: ckJoin, joinFile: NoSession,
        joinFiles: sps(first.s, first.r, first.x, second.x),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.times("Name one relation file: one.x and two.x both hold relations") ==
        refused + 1, "the two-X import was not refused"
      doAssert st.kept(4) and st.project.doc.survey == held
      st.checkO("one.ops")
      st.importAll(sps(first.s, first.r, second.x))
      st.checkO("two.ops")
      var geometry = initSurveyGeometry()
      let x = readSps(second.x)
      geometry.addSps(x)
      var chosen = deriveOFile(geometry, x).file
      let userO = fx.dir / "chosen.ops"
      doAssert writeSps(chosen, userO).len == 0
      st.importAll(sps(second.x, userO))
      st.checkO("chosen.ops", generated = false)
      st.importAll(sps(second.x))
      st.checkO("two.ops")
      let updated = SpsFile(headers: x.headers, revision: x.revision,
        relations: x.relations[0 ..< 2])
      doAssert writeSps(updated, second.x).len == 0
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer and st.jobs.active.len == 0)
      let serial = st.joinReport.serial
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
      st.checkO("two.ops")
      doAssert st.projectSurvey()[].relationCount(rdSource) == 2
      for path in [first.s, first.r, first.x, second.x, userO]:
        removeFile(path)
      discard st.shutdown()
      var again = reopened(fx, job)
      again.checkO("two.ops")
      doAssert again.projectSurvey()[].relationCount(rdSource) == 2
      doAssert again.times("Survey imported") == 0
      discard again.shutdown()

  block names_with_spaces_and_letters:
    withFixtures fx:
      let sv = fx.surveySps()
      let odd = fx.dir / "Über blick"
      createDir(odd)
      var files: seq[string] = @[]
      for (src, ext) in [(sv.s, ".s"), (sv.r, ".r"), (sv.x, ".x")]:
        files.add odd / ("ünï survey" & ext)
        copyFile(src, files[^1])
      let job = fx.dir / "Job 9"
      var st = initAppState()
      st.openProject(fx, job)
      st.importAll(sps(files[0], files[1], files[2]))
      doAssert st.settle(st.kept(4) and st.layerWith(true))
      doAssert "ünï survey.ops" in st.oNames
      doAssert toSeq(walkFiles(odd / "*")).len == 3, "a file was made beside the X file"
      st.shutdown()

  block closeAndSwitchWait:
    withFixtures fx:
      let sv = fx.surveySps()
      let first = fx.dir / "First"
      let second = fx.dir / "Second"
      var st = initAppState()
      st.openProject(fx, first)
      const phase = "Storing the survey"
      for switch in [true, false]:
        let job = if switch: first else: second
        holdStep(phase)
        try:
          st.apply Command(kind: ckJoin, joinFiles: sps(sv.s, sv.r, sv.x))
          doAssert st.settle(inStep(phase).len == 1), "import did not reach the transaction"
          st.apply Command(kind: ckJoin, joinFiles: sps(sv.x))
          doAssert st.said("Survey work is running: try again when it ends")
          if switch:
            st.apply Command(kind: ckNewProject, projectPath: second)
          else:
            st.apply Command(kind: ckCloseProject)
          discard st.drainInbox()
          doAssert st.project.dir == job, "leaving the project overtook its import"
        finally:
          releaseStep(phase)
        if switch:
          doAssert st.settle(st.project.dir == second and st.jobs.active.len == 0)
        else:
          doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      discard st.shutdown()
      for job in [first, second]:
        var again = reopened(fx, job)
        again.checkO("survey.ops")
        discard again.shutdown()

when isMainModule:
  main()
