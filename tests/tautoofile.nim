## Keeping points without coordinates gave 26 held receivers instead of 25.
## Without checking for X, a station-only import announced missing O records.
## Ignoring a chosen O file gave the same notice for an X and O pair.
## An import naming two X files is refused before it can replace the held survey.
## O relations derived from X are held with their provenance, restored from the database
## and replaced with the X. Choosing an O alongside X uses the chosen records.
## Without generating O at import the packed O relation count was zero.
## With the import's overwrite mode disconnected, an R-only overwrite left S, X and O held.
## Reusing the old relation domains left template counts after an R-only overwrite.
## Without the overwrite notice, the R-only import's loss of relations went unsaid.
## With the pre-job "Replaces" line still logged for a window import, a failed overwrite
## logged "Replaces the whole survey (R 24 stations, S 3 stations, X 3 records, O 24 records).".
## With the finished sentence still saying "then holds", the R-only overwrite did not
## say the project now holds no relations.
## Without the project import guard, an overwrite at change level ran a map-only import.
## Predicting relations from names warned that an X record in a .sps file would be lost.
## With the counts filled from the map again, the overwrite sentence said R 24 stations for
## the 25 the records database holds; without the held counts on a failed rebuild or a failed
## restore it said R 0; with emptiness read from the counts, an empty project was replaced.

import std/[assertions, importutils, json, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/ofile
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey import lookAtOriginals
from viewSEG/core/records/schema import Migrations, RecordsAppId
import viewSEG/core/store/db
from viewSEG/remote/stateparts import stateReport
from viewSEG/remote/tools import Frontend, runCommand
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

proc importAll(st: var AppState; files: seq[JoinFile]; overwrite = false) =
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files,
    joinUnits: JoinUnits(survey: suMetres), overwrite: overwrite)
  doAssert st.settle(st.joinReport.serial > before and not st.importing and
    st.jobs.active.len == 0), "the import did not end"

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

func sentence(h: HeldRows): string =
  ## The overwrite sentence for what `h` counts.
  if h.files == 0: "The project holds no survey yet."
  else: "Replaces the whole survey (" & h.words & ")."

proc saysHeld(st: AppState; path: string): HeldRows =
  ## Checks the overwrite sentence and the agent's survey part against the records database
  ## after `path`.
  result = heldRows(st.recordsFile)
  let said = overwriteSurveyWords(st.project.doc)
  doAssert said == result.sentence, path & ": " & said & " against " & result.sentence
  let reply = st.stateReport(Frontend(), """{"parts": ["project"]}""")
  let part = parseJson(parseJson(reply)["content"][0]["text"].getStr)
  let survey = part["project"]["survey"]
  let agent = HeldRows(files: survey["files"].len, receivers: survey["receivers"].getInt,
    sources: survey["sources"].getInt, x: survey["relations"].getInt,
    o: survey["receiverRelations"].getInt)
  doAssert agent == result, path & ": the agent's part said " & $agent & " against " & $result

proc reopenedAny(fx: Fixtures; job: string): AppState =
  ## `job` opened again, its survey restored or failed.
  result = initAppState()
  result.rememberFilesIn(fx.dir / "config")
  result.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert result.settle(result.inProject and result.projectOpening.len == 0 and
    result.project.survey in {srLoaded, srFailed} and result.jobs.active.len == 0)

proc main*() =
  installSteps()
  privateAccess(ProjectState)
  block held_counts:
    # The sentence counted stations on the map and X files: R 24 for the planted 25, "no
    # survey" after an O-only import, S 0 after a failed rebuild and R 0 after a failed
    # restore. Broken by filling the counts from the map again (state.nim, takeRestored).
    withFixtures fx:
      let planted = fx.plantedSps()
      let job = fx.dir / "Held"
      var st = initAppState()
      st.openProject(fx, job)
      doAssert st.saysHeld("an empty project").files == 0
      let x = readSps(planted.x)
      var geometry = initSurveyGeometry()
      geometry.addSps(x)
      let onlyO = fx.dir / "held.ops"
      doAssert writeSps(deriveOFile(geometry, x).file, onlyO).len == 0
      st.importAll(sps(onlyO))
      let o = st.saysHeld("an O-only import")
      doAssert o.o > 0 and o.receivers == 0 and o.x == 0, $o
      st.importAll(sps(planted.r, planted.s, planted.x))
      let first = st.saysHeld("stations at zero coordinates")
      doAssert first.receivers == Channels + 1 and first.sources == Shots + 1 and
        first.receivers != st.project.joinSurvey.stations[prReceiver], $first
      let path = st.recordsFile
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec """
          CREATE TRIGGER break_rebuild AFTER UPDATE OF state ON survey_file
          WHEN NEW.state=1 AND NEW.name='planted.x'
          BEGIN UPDATE survey_part SET hash=~hash WHERE file=NEW.id; END
          """
      st.importAll(sps(planted.r, planted.s, planted.x), overwrite = true)
      doAssert st.joinReport.outcome == joFailed and
        st.project.doc.survey.anyIt(it.original.absolute == planted.x), "the import was not held"
      let rebuilt = st.saysHeld("a committed import whose rebuild failed")
      doAssert rebuilt.sources == first.sources and rebuilt.x == Shots, $rebuilt
      discard st.shutdown()
      var broken = reopenedAny(fx, job)
      doAssert broken.project.survey == srFailed
      doAssert broken.saysHeld("a reopen whose restore failed") == rebuilt
      discard broken.shutdown()
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec "DROP TRIGGER break_rebuild"
        db.exec """
          UPDATE survey_part SET hash=~hash
          WHERE file IN (SELECT id FROM survey_file WHERE name='planted.x')
          """
      var again = reopenedAny(fx, job)
      doAssert again.project.survey == srLoaded
      doAssert again.saysHeld("a reopen") == rebuilt
      discard again.shutdown()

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
      st.shutdown()


  block sessionRelations:
    withFixtures fx:
      let sv = fx.surveySps()
      var st = initAppState()
      defer: st.shutdown()
      st.importAll(sps(sv.s))
      doAssert not st.said("No O file is made"), "O notice for stations alone"
      let x = readSps(sv.x)
      var geometry = initSurveyGeometry()
      geometry.addSps(x)
      let chosen = fx.dir / "chosen.ops"
      doAssert writeSps(deriveOFile(geometry, x).file, chosen).len == 0
      st.importAll(sps(sv.x, chosen))
      doAssert st.layerWith(false) and st.layerWith(true)
      doAssert not st.said("No O file is made"), "O notice despite chosen O"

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

  block overwrite_survey:
    withFixtures fx:
      let first = fx.surveySpsIn("one", "", "")
      let second = fx.surveySpsIn("two", "", "")
      let job = fx.dir / "Project"
      var st = initAppState()
      st.openProject(fx, job)
      defer: st.shutdown()
      st.importAll(sps(second.r))
      doAssert st.times("the project now holds no relations") == 0,
        "a merge without relations gave an overwrite notice"
      let x = readSps(first.x)
      var geometry = initSurveyGeometry()
      geometry.addSps(x)
      let onlyO = fx.dir / "only.ops"
      doAssert writeSps(deriveOFile(geometry, x).file, onlyO).len == 0
      st.importAll(sps(second.r, onlyO), overwrite = true)
      doAssert st.project.doc.store.relations == 0 and st.project.doc.store.receiverRelations > 0
      doAssert st.times("the project now holds no relations") == 0,
        "an overwrite with R and O records claimed the project held no relations"
      st.importAll(sps(first.r, first.s, first.x))
      st.checkO("one.ops")
      st.importAll(sps(second.r), overwrite = true)
      let store = st.project.doc.store
      doAssert store.sources == 0 and store.relations == 0 and store.receiverRelations == 0,
        "R-only overwrite left S, X or O held"
      doAssert st.kept(1) and not st.layerWith(false) and not st.layerWith(true)
      doAssert st.oNames().len == 0
      readDb(st.recordsFile, proc(db: Database) =
        let receivers = db.prepare("SELECT count(*) FROM job_receiver WHERE template_sources " &
          "IS NOT NULL")
        doAssert receivers.step() and receivers.columnInt(0) == 0,
          "R-only overwrite used the old relations for receiver template counts")
      doAssert st.times("the project now holds no relations") == 1

      let serial = st.joinReport.serial
      let words = heldRows(st.recordsFile).sentence
      doAssert words == "Replaces the whole survey (R " & $Channels &
        " stations, S 0 stations, X 0 records, O 0 records).", words
      let disguisedX = first.x.changeFileExt("sps")
      copyFile(first.x, disguisedX)
      let args = $(%*{"kind": "join geometry",
        "overwrite": true, "joinFiles": [{"path": first.r}, {"path": first.s},
          {"path": disguisedX}]})
      st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      var applied = false
      let refused = st.runCommand(Frontend(), args, applied)
      doAssert parseJson(refused)["isError"].getBool and
        "overwrite requires a project import" in refused, "overwrite ran a map-only import"
      doAssert st.joinReport.serial == serial and st.jobs.active.len == 0
      st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      let answer = st.runCommand(Frontend(), args, applied)
      doAssert applied and not parseJson(answer)["isError"].getBool and words in answer, answer
      doAssert st.project.doc.store == store, "the answer must precede publication"
      for e in st.log:
        doAssert not ("Survey imported with" in e.text and "no longer name" in e.text),
          "a sentence counted omitted stations when none were omitted"
      doAssert "holds no relations" notin answer, "an overwrite with X records warned of none"
      doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
      doAssert st.kept(4)
      st.checkO("one.ops")
      doAssert st.times("the project now holds no relations") == 1,
        "an overwrite with X records claimed the project held no relations"

      let held = st.project.doc.survey
      let refusedAt = st.log.nextSerial
      st.importAll(sps(second.r, fx.dir / "missing.r"), overwrite = true)
      doAssert st.joinReport.outcome == joFailed and st.project.doc.survey == held,
        "a failed overwrite replaced the held survey"
      for e in st.log.since(refusedAt):
        doAssert "replaced" notin e.text and "Replaces the whole survey" notin e.text, e.text
      doAssert st.times("the project now holds no relations") == 1,
        "a refused overwrite claimed the project held no relations"
      st.checkO("one.ops")

      block rollback:
        var db = open(st.recordsFile, RecordsAppId, Migrations)
        db.exec "CREATE TRIGGER refuse_publish BEFORE UPDATE OF state ON survey_file " &
          "WHEN NEW.state=1 BEGIN SELECT RAISE(ABORT, 'cannot publish the survey'); END"
        db.close()
        st.importAll(sps(second.r), overwrite = true)
        doAssert st.joinReport.outcome == joFailed and st.said("cannot publish the survey")
        doAssert st.project.doc.survey == held, "the failed transaction changed the held map"
        st.checkO("one.ops")
        readDb(st.recordsFile, proc(db: Database) =
          let rows = db.prepare("SELECT count(*) FROM survey_file WHERE state=1")
          doAssert rows.step() and rows.columnInt(0) == held.len,
            "the failed transaction deleted survey files")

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
