## A project brought without its database. Without the notice the project report
## gave no explanation. Skipping the original checks lost the list of missing paths.
## Counting a generated O as an original gave the wrong file count. Ignoring the saved
## choices or system lost them in the held listing. Without the check on admission
## the command ran again for a held survey. Ignoring the outstanding database
## question or the restore showed the notice too early. Without a minimum of
## one original even an empty project showed the notice.
## Import again reads each original's kept kinds only: a combined R, S and X file that kept
## its receivers gives them alone, the X file the relations. Seen to fail with the kinds not
## passed, or not honoured for relations: "Name one relation file: all.sps and new.x both hold
## relations"; with points not filtered, sources came back.
## A project without an id (made by 0.5.1 and earlier) is given one at open, and with it its
## own database: the survey not there is said, and `import survey again` brings it in. Seen to
## fail with no id given at open: "a project without an id was not given one". With no records
## database to import into, the refusal names `import survey again`, not "join geometry". Seen
## to fail: with the database check left out of the Import again arm, the line named "join
## geometry".
## A store that failed to open still has an ID. With no check that the store is writable,
## Import again was admitted for that store and only failed on its job.
## Searching for the raw Windows path missed the escaped NIF string and added no legacy copy.
import std/[assertions, importutils, json, options, os, strutils, times]
import parseSEG
import viewSEG/core/[agentlevels, crsdef, jobs, join, project, projectnif, state]
import viewSEG/core/app/[surveyrequest, surveystate]
from viewSEG/core/survey import SurveyContent
from viewSEG/core/appstate import AppState
from viewSEG/core/nif import nifString
from viewSEG/core/records/storeprotocol import RequestId
from viewSEG/core/records/travelnames import localDir, projectKey, canonicalFolder, WorkingName,
  isProjectId
from viewSEG/core/flows/files import surveyBusy
from viewSEG/remote/tools import Frontend, runCommand, stateReport
import utils/[fixtures, waiting]

proc report(st: AppState): JsonNode =
  let reply = parseJson(st.stateReport(Frontend(), """{"parts":["project"]}"""))
  result = parseJson(reply["content"][0]["text"].getStr)["project"]["survey"]

proc again(st: var AppState; ignored = false) =
  var applied = false
  let reply = st.runCommand(Frontend(), """{"kind":"import survey again"}""", applied)
  doAssert applied, reply
  let answer = parseJson(parseJson(reply)["content"][0]["text"].getStr)
  doAssert answer["ignored"].getBool == ignored, "unexpected Import again admission: " & reply
  doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0)

proc ignoredLine(st: AppState): string =
  for e in st.log:
    if "Ignored" in e.text: result = e.text

proc main*() =
  withFixtures fx:
    let dir = fx.dir / "Field"
    let data = fx.dir / "data"
    createDir(data)
    createDir(dir / "survey" / "files")
    let paths = fx.surveySps()
    let kept = initSpsChoices(readAs = sraReceivers)
    let system = some(SourceCrs(def: CrsDef(code: "EPSG:2278"), origin: coUser))
    let r = data / "field.r"
    let s = data / "field.s"
    let x = data / "field.x"
    copyFile(paths.r, r)
    copyFile(paths.s, dir / "survey" / "files" / "field.s")
    var doc = ProjectDoc(id: "0123456789abcdef0123456789abcdef", name: "Field", imported: fromUnix(1_704_067_200))
    doc.unheld = @[
      SurveyEntry(kind: jkSps, choices: kept, crs: system,
        original: ProjectPath(path: "../data/field.r", absolute: fx.dir / "gone.r")),
      SurveyEntry(kind: jkSps, original: ProjectPath(absolute: s)),
      SurveyEntry(kind: jkSps, original: placeOf(dir, x)),
      SurveyEntry(kind: jkSps, original: ProjectPath(path: "survey/made/field.ops"))]
    let absolute = "(absolute " & nifString(s) & ")"
    let legacy = projectDocument(doc).replace(absolute, absolute & " (copy \"survey/files/field.s\")")
    doAssert "(copy " in legacy
    writeFile(documentOf(dir), legacy)
    let config = fx.dir / "config"
    var st = initAppState()
    st.rememberFilesIn(config)
    defer: st.shutdown()
    st.apply Command(kind: ckOpenProject, projectPath: dir)
    doAssert st.settle(st.inProject and not st.surveyBusy and st.jobs.active.len == 0)
    const notice = "The survey of this project (3 files, imported 2024-01-01) is not on this computer"
    block checking:
      privateAccess(AppState)
      let pending = RequestId(1_000_001)
      st.survey.askedHeld(pending)
      doAssert notice notin $st.report, "notice before the database answered"
      doAssert st.survey.tookHeld(pending)
      st.project.survey = srLoading
      doAssert notice notin $st.report, "notice during restore"
      st.project.survey = srNone
    let survey = st.report
    doAssert ($survey).count(notice) == 1, "missing or repeated survey notice"
    doAssert not st.project.surveyHeld and survey["files"].len == 0
    st.agentLevel = alKeep
    st.again()
    let note = st.report["note"].getStr
    doAssert s in note and x in note and r notin note, "missing originals not listed"
    doAssert not st.project.surveyHeld and st.project.doc.unheld.len == 4
    copyFile(paths.s, s)
    copyFile(paths.x, x)
    st.again()
    doAssert st.project.surveyHeld and st.project.survey == srLoaded, st.project.surveyNote
    doAssert st.project.doc.survey.len == 4 and st.project.doc.unheld.len == 0
    doAssert st.project.doc.survey[0].choices == kept, "reading choices lost"
    doAssert st.project.doc.survey[0].crs == system, "source system lost"
    doAssert st.project.doc.store.receivers > 0 and st.project.doc.store.relations > 0
    doAssert st.report["notice"].getStr.len == 0 and st.project.surveyNote.len == 0
    let imported = st.project.doc.imported
    st.again(ignored = true)
    doAssert st.project.doc.imported == imported, "import repeated for a held survey"

    block keptKinds:
      # all.sps held R, S and X; new.x replaced its relations and its S went (an overwrite
      # kept R): each is read for what it kept
      let combined = fx.dir / "Combined"
      createDir(combined)
      var text = readFile(paths.r)
      for path in [paths.s, paths.x]:
        for line in readFile(path).splitLines:
          if line.len > 0 and line[0] != 'H': text.add line & "\n"
      writeFile(data / "all.sps", text)
      copyFile(paths.x, data / "new.x")
      var kept = ProjectDoc(id: "1123456789abcdef0123456789abcdef", name: "Combined")
      kept.unheld = @[
        SurveyEntry(kind: jkSps, onlyKinds: {scReceivers},
          original: ProjectPath(absolute: data / "all.sps")),
        SurveyEntry(kind: jkSps, onlyKinds: {scXRecords},
          original: ProjectPath(absolute: data / "new.x"))]
      writeFile(documentOf(combined), projectDocument(kept))
      var k = initAppState()
      k.rememberFilesIn(fx.dir / "config2")
      defer: k.shutdown()
      k.agentLevel = alKeep
      k.apply Command(kind: ckOpenProject, projectPath: combined)
      doAssert k.settle(k.inProject and not k.surveyBusy and k.jobs.active.len == 0)
      k.again()
      doAssert k.project.surveyHeld, k.project.surveyNote
      var names: seq[string] = @[]
      for c in k.project.doc.survey: names.add c.original.absolute.extractFilename
      doAssert "all.sps" in names and "new.x" in names, $names
      doAssert k.project.doc.store.relations > 0 and k.project.doc.store.receivers > 0 and
        k.project.doc.store.sources == 0, $k.project.doc.store
    block noId:
      let plain = fx.dir / "Plain"
      createDir(plain)
      var bare = ProjectDoc(name: "Plain")
      bare.unheld = @[SurveyEntry(kind: jkSps, original: ProjectPath(absolute: s))]
      writeFile(documentOf(plain), projectDocument(bare))
      var n = initAppState()
      n.rememberFilesIn(fx.dir / "config3")
      defer: n.shutdown()
      n.agentLevel = alKeep
      n.apply Command(kind: ckOpenProject, projectPath: plain)
      doAssert n.settle(n.inProject and not n.surveyBusy and n.jobs.active.len == 0)
      doAssert isProjectId(n.project.doc.id), "a project without an id was not given one"
      let shown = n.report["notice"].getStr
      doAssert "is not on this computer" in shown, "a project given an id showed no notice: " &
        shown
      n.again()
      doAssert n.project.surveyHeld, n.project.surveyNote

    block noDatabase:
      # no records database in this run: the refusal names the command that was sent
      let field2 = fx.dir / "Field two"
      createDir(field2)
      copyFile(documentOf(dir), documentOf(field2))
      var none = initAppState()
      defer: none.shutdown()
      none.agentLevel = alKeep
      none.apply Command(kind: ckOpenProject, projectPath: field2)
      doAssert none.settle(none.inProject and not none.surveyBusy and none.jobs.active.len == 0)
      doAssert none.report["notice"].getStr.len > 0
      none.again(ignored = true)
      let line = none.ignoredLine
      doAssert line == "Ignored \"import survey again\": the project's records database is " &
        "unavailable.", line

    block failedDatabase:
      let cfg = fx.dir / "broken config"
      let broken = fx.dir / "Broken"
      createDir(broken)
      let missing = ProjectDoc(id: doc.id, name: "Broken", unheld: @[
        SurveyEntry(kind: jkSps, original: ProjectPath(absolute: s))])
      writeFile(documentOf(broken), projectDocument(missing))
      let store = localDir(cfg, projectKey(doc.id, canonicalFolder(broken))) / WorkingName
      createDir(store.parentDir)
      writeFile(store, "invalid records database")
      var failed = initAppState()
      failed.rememberFilesIn(cfg)
      defer: failed.shutdown()
      failed.agentLevel = alKeep
      failed.apply Command(kind: ckOpenProject, projectPath: broken)
      doAssert failed.settle(failed.inProject and failed.recordsStatus.state == ssUnavailable and
        not failed.surveyBusy and failed.jobs.active.len == 0)
      doAssert failed.report["notice"].getStr.len > 0
      failed.again(ignored = true)
      doAssert failed.ignoredLine ==
        "Ignored \"import survey again\": the project's records database is unavailable."

when isMainModule:
  main()
