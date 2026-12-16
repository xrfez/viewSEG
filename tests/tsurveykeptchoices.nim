## Kept SPS choices for a copy and an interrupted import. Omitting the choices
## changes the file lines. Accepting a broken field or skipping the range check
## leaves a partial description or loses the warning. Writing absent ranges as
## numbers changes the entry, and ignoring kind leaves SPS choices on SEG P1.
## A forced receiver import alone stored one point. Without choices on Update
## it stored zero after a second row was added. Omitting them on resume or
## rebuild also loses those stations.
## Exposing the internal choices through the command codec fails to build
## a JSON form for the maps. Dropping the copy's choices also breaks the
## rewrite that keeps generated O records and the one removing unused copies.
## Without the import request's kept-choice fallback, an agent's join puts a
## station read with standard columns at the wrong easting.
from std/importutils import privateAccess
import std/[assertions, json, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[join, project, projectnif, spatial, surveystore]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey import projectChanged
from viewSEG/remote/schema import decode, schemaOf, toJson
from viewSEG/remote/tools import Frontend, runCommand
import utils/[fixtures, steps, waiting]
import viewSEG/core/app/surveyrequest

const
  DefaultLine =
    """(file (kind sps) (copy "survey/files/r.sps") (path "../survey/r.sps")""" &
    """ (size 10) (modified 0 0) (quick "0000000000000001"))"""
  ForcedLine =
    """(file (kind sps) (readAs receivers) (headerLines 14)""" &
    """ (copy "survey/files/r.txt") (path "../r.txt") (size 9) (modified 0 0)""" &
    """ (quick "00000000000000a2"))"""
  PickedLine =
    """(file (kind sps) (revision "1.0") (headerLines 3) (points (line 2 17)""" &
    """ (point 18 25) (index 26 26) (code 27 28) (staticCorrection 29 32)""" &
    """ (pointDepth 33 36) (seismicDatum 37 40) (upholeTime 41 42) (waterDepth 43 45)""" &
    """ (easting 46 54) (northing 55 65) (elevation 66 71) (dayOfYear 72 74) (time))""" &
    """ (copy "survey/files/s.sps")"""

func picked(): SpsChoices =
  var cols = specPointColumns(sps10)
  cols[pfWater] = Columns(first: 43, last: 45)
  cols[pfEasting] = Columns(first: 46, last: 54)
  cols[pfNorthing] = Columns(first: 55, last: 65)
  cols[pfTime] = Columns()
  result = initSpsChoices(revision = sps10, headerLines = 3, pointColumns = some(cols))

proc checkDocument() =
  var doc = ProjectDoc(name: "Land")
  let r = ProjectPath(path: "../r.txt")
  let s = ProjectPath(path: "../s.sps")
  doc.survey = @[SurveyCopy(copy: "survey/files/r.sps",
    original: ProjectPath(path: "../survey/r.sps"), size: 10, quick: 1),
    SurveyCopy(copy: "survey/files/r.txt", original: r, size: 9, quick: 0xa2,
      choices: initSpsChoices(readAs = sraReceivers, headerLines = 14)),
    SurveyCopy(copy: "survey/files/s.sps", original: s, choices: picked())]
  let both = initSpsChoices(sps10, picked().pointColumns, some(specRelationColumns(sps21)), 3)
  doc.importing = @[ImportFile(original: s, choices: both)]
  let text = doc.projectDocument
  doAssert DefaultLine in text, "default entry changed"
  doAssert ForcedLine in text and PickedLine in text, "wrong SPS choices"
  doAssert "(relations (fieldTape 2 7) (fieldRecord 8 15)" in text, "lost relation map"
  var warnings: seq[string] = @[]
  let back = readProject(text, "project.nif", warnings)
  doAssert warnings.len == 0, $warnings
  doAssert back.survey == doc.survey and back.importing == doc.importing, "changed choices"
  let p1 = readProject(text.replace("(kind sps)", "(kind p1)"), "project.nif", warnings)
  doAssert p1.survey[1].choices == SpsChoices() and p1.importing[0].choices == SpsChoices(),
    "P1 kept SPS choices"
  for (old, bad) in [("(time)", "(unknown)"), ("(time)", ""), ("(time)", "(time) (time)"),
      ("(time)", "(line 2 17)"), ("(time)", "1"), ("(time)", "(time 0 0)"), ("(time)", "(time 75)"),
      ("(time)", "(time 75 80 81)"), ("(time)", "(time 75 x)"),
      ("(point 18 25)", "(point 17 25)"), ("(line 2 17)", "(line 2 9223372036854775807)"),
      ("(headerLines 3)", "(headerLines -1)"), ("(headerLines 3)", "(headerLines 3 4)"),
      ("(headerLines 3)", "(headerLines 1) (headerLines 2)"),
      ("(headerLines 3)", "(headerLines none)"), ("(headerLines 3)", "(readAs other)"),
      ("(headerLines 3)", "(readAs \"sources\")"), ("(revision \"1.0\")", "(revision \"7\")")]:
    warnings.setLen 0
    let broken = readProject(text.replace(old, bad), "project.nif", warnings)
    doAssert warnings.len == 2, "expected one warning per entry for " & bad
    for warning in warnings:
      doAssert "columns kept for s.sps" in warning and "read by the specification" in warning
    doAssert broken.survey.len == 3 and broken.survey[1] == doc.survey[1]
    doAssert broken.survey[2].copy == doc.survey[2].copy and broken.importing.len == 1
    doAssert broken.survey[2].choices == SpsChoices() and
      broken.importing[0].choices == SpsChoices(), "partial choices for " & bad

const Headers = """
H00 SPS format version num.     SPS V2.1;
H01 Description of survey area  North field;
H26 one more header row
"""

type Sample = enum
  smForced, smPicked, smStandard, smP1

func supplied(sample: Sample): Option[SpsChoices] =
  case sample
  of smForced, smP1:
    result = some(initSpsChoices(readAs = sraReceivers, headerLines = 3))
  of smPicked:
    var cols = specPointColumns(sps21)
    swap(cols[pfEasting], cols[pfNorthing])
    result = some(initSpsChoices(sps21, some(cols), headerLines = 3))
  of smStandard: result = none(SpsChoices)

proc station(sample: Sample; number: int): string =
  if sample == smP1:
    var p = initP1Record()
    (p.lineName, p.point, p.easting, p.northing) = ("23", float64(number), 400000.0, 6200000.0)
    (p.latitude, p.longitude) = (43.0, -110.0)
    result = encodeP1(p)
  else:
    var p = initSpsPoint(pkReceiver)
    (p.line, p.point) = (23.0, float64(number))
    (p.easting, p.northing) = (400000.5, 6200000.5)
    if sample == smPicked: swap(p.easting, p.northing)
    result = encodeSps(p, sps21)
    if sample == smForced: result[0] = ' '
  result.add '\n'

proc messages(st: AppState): string =
  result = st.project.surveyNote
  for e in st.log: result.add "\n" & e.text

proc start(config, job, field: string; reopen = false): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  if reopen: result.apply Command(kind: ckOpenProject, projectPath: job)
  else: result.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert result.settle(result.inProject and result.projectOpening.len == 0 and
    result.jobs.active.len == 0 and not result.surveyBusy), result.messages

proc expect(st: AppState; sample: Sample; count: int; choices: SpsChoices; stage: string) =
  let d = st.project.doc
  doAssert st.project.survey == srLoaded and d.survey.len == 1 and not d.hasImport,
    stage & st.messages
  doAssert d.survey[0].choices == choices, stage & " lost choices"
  let role = if sample == smP1: prSource else: prReceiver
  if sample == smP1:
    doAssert d.survey[0].kind == jkP1 and d.store.sources == count, stage & st.messages
  else:
    doAssert d.survey[0].kind == jkSps and d.store.receivers == count, stage & st.messages
  var shown = 0
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile:
      let points = layer.points[role]
      shown += points.len
      if sample != smP1:
        for i in 0..<points.len:
          doAssert points.index.x(i) == 400000.5, stage & " wrong easting"
  doAssert shown == count, stage & st.messages

proc checkReads(sample: Sample) =
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    let job = fx.dir / "Job"
    let document = job / "project.nif"
    let store = job / "survey" / "survey.bin"
    createDir(field)
    let path = field / "north.r"
    let text = (if sample == smP1: "H0100 P1/90\nH1500 Geodetic datum as plotted WGS 84\n" else: Headers) &
        sample.station(1)
    writeFile(path, text)
    let choices = if sample == smP1: SpsChoices() else: sample.supplied.get(SpsChoices())
    let copying = "copying north.r into the project"
    var interrupted = ""
    block first:
      var st = start(config, job, field)
      defer: st.shutdown()
      holdStep(copying)
      try:
        st.apply Command(kind: ckJoin, joinFile: NoSession,
          joinFiles: @[JoinFile(path: path, kind: jkSps, choices: sample.supplied)])
        doAssert st.settle(inStep(copying).len == 1 and st.project.doc.importing.len == 1 and
          st.project.doc.importing[0].known), st.messages
        doAssert st.project.doc.importing[0].choices == choices, "noted import lost choices"
        st.flushFiles()
        interrupted = readFile(document)
        doAssert "(importing" in interrupted, "missing interrupted import"
      finally:
        releaseStep(copying)
      doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
      st.expect(sample, 1, choices, "Import")
    removeDir(job / "survey")
    writeFile(document, interrupted)
    block resume:
      var st = start(config, job, field, reopen = true)
      defer: st.shutdown()
      st.expect(sample, 1, choices, "Resume")
    rewriteFile(path, text & sample.station(2))
    block update:
      var st = start(config, job, field, reopen = true)
      defer: st.shutdown()
      st.expect(sample, 1, choices, "Reopen")
      doAssert st.settle(st.project.originals.len == 1 and
        st.project.originals[0].state == osChanged), st.messages
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
      st.expect(sample, 2, choices, "Update")
    for damaged in [false, true]:
      if damaged: rewriteFile(store, "broken")
      else: removeFile(store)
      var st = start(config, job, field, reopen = true)
      defer: st.shutdown()
      st.expect(sample, 2, choices, "Rebuild")
    block reimport:
      if sample == smPicked:
        var st = start(config, job, field, reopen = true)
        defer: st.shutdown()
        st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
        let copy = job.partOf(st.project.doc.survey[0].copy)
        let separate = field / "separate.r"
        writeFile(separate, Headers & station(smStandard, 1))
        for (input, count, failure) in [(path, 2, "agent import did not read with the kept columns"),
            (copy, 2, "agent import of a copy did not read with the kept columns"),
            (separate, 1, "agent import of a new file used another file's kept columns")]:
          var applied = false
          let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry",
            "joinFiles": [{"path": input, "kind": "SPS"}]}), applied)
          doAssert applied and not parseJson(answer)["isError"].getBool, answer
          doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
          let layer = st.survey.findFile(input)
          doAssert layer >= 0, st.messages
          let points = st.survey.layers[layer].points[prReceiver]
          doAssert points.len == count and points.index.x(0) == 400000.5, failure
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: "samples/land/shots.sgy")
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[JoinFile(path: path)])
        doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
        st.expect(sample, 2, choices, "Window reimport")
    if sample == smForced:
      var st = start(config, job, field, reopen = true)
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: "samples/land/shots.sgy")
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      let changed = initSpsChoices(readAs = sraReceivers, headerLines = 4)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: path, kind: jkSps, choices: some(changed))])
      doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
      st.expect(sample, 1, changed, "New choices")
    let saved = readFile(document)
    let broken = saved.replace("(copy \"survey/files/north.r\")",
      "(points (line 2 11)) (copy \"survey/files/north.r\")")
    doAssert broken != saved
    rewriteFile(document, broken)
    var st = start(config, job, field, reopen = true)
    defer: st.shutdown()
    doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].choices == SpsChoices()
    doAssert st.log.countIt("columns kept for north.r" in it.text) == 1, st.messages

proc checkRewrites() =
  withFixtures fx:
    let files = fx.surveySps()
    let field = fx.dir / "field"
    createDir(field)
    var st = start(fx.dir / "config", fx.dir / "Job", field)
    defer: st.shutdown()
    let receivers = initSpsChoices(pointColumns = some(specPointColumns(sps21)))
    let relations = initSpsChoices(relationColumns = some(specRelationColumns(sps21)))
    st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: files.s),
      JoinFile(path: files.r, choices: some(receivers)),
      JoinFile(path: files.x, choices: some(relations))], joinUnits: JoinUnits(survey: suMetres))
    doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy and
      not st.oFileRunning), st.messages
    doAssert st.project.doc.survey.len == 4, st.messages
    doAssert st.project.doc.survey[1].choices == receivers and
      st.project.doc.survey[2].choices == relations, "generated O lost choices"
    # Simulate the restore flagging an older duplicate for removal at the next save.
    privateAccess(AppState)
    privateAccess(typeof(st.project))
    st.project.unused.add st.project.doc.survey[0].copy
    st.projectChanged()
    doAssert st.settle(st.jobs.active.len == 0 and not st.surveyBusy), st.messages
    doAssert st.project.doc.survey.len == 3 and st.project.doc.survey[0].choices == receivers and
      st.project.doc.survey[1].choices == relations, "removing an unused copy lost choices"

proc checkCommand() =
  var file = JoinFile(path: "north.r", choices: smForced.supplied)
  doAssert "choices" notin schemaOf(JoinFile)["properties"]
  doAssert "choices" notin toJson(file)
  var errors: seq[string] = @[]
  decode(%*{"choices": {}}, file, "file", errors)
  doAssert errors == @["file: no field \"choices\""], $errors

proc main*() =
  ## Checks SPS descriptions in the project document.
  checkCommand()
  checkDocument()
  installSteps()
  checkRewrites()
  for sample in Sample: checkReads(sample)

when isMainModule: main()
