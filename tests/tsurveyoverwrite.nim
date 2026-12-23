## A lone R beside three X records replaced the whole survey. Removing the per-file
## check let a good file mask a bad one. Without the point requirement X alone cleared
## the stations. Without filtering, incomplete points reached the map and match.
## Skipping the relation field check for default columns kept bare X/O and SPS 2.1
## text identifiers. Overwrite then accepted files with no usable relations.
## Without the incomplete relation diagnostic, default imports reported no survey records.
## Unconditional text-name advice blamed missing channels in both SPS revisions.
## Omitting the warning hid the unread count.
## The format refusal for an empty input gave no count.
## Allowing text in chosen SPS 2.1 columns kept an extra X.
## Forgetting X before filtering let valid receivers hide the loss of every X.
## Updating an original without the relation check replaced its held X with a bare X.
## Assigning refusedTextName instead of accumulating it dropped the SPS 1.0 sentence
## when a text row was followed by a row with no channel.

import std/[assertions, json, options, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/app/surveyrequest
from viewSEG/core/flows/survey import lookAtOriginals
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
from viewSEG/core/surveyjobs import SurveyChunk
from viewSEG/remote/tools import Frontend, runCommand
import utils/[fixtures, records, waiting]

proc load(st: var AppState; paths: openArray[string]; overwrite = true; viaCommand = false;
    session = NoSession; choices = none(SpsChoices)) =
  let serial = st.joinReport.serial
  if viaCommand:
    st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
    var applied = false
    let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "overwrite": true,
      "joinFiles": [{"path": paths[0]}]}), applied)
    doAssert applied and not parseJson(answer)["isError"].getBool, answer
  else:
    let files = paths.mapIt(JoinFile(path: it, kind: (if it.endsWith(".p1"): jkP1 else: jkSps),
      choices: choices))
    st.apply Command(kind: ckJoin, joinFile: session, joinFiles: files,
      joinUnits: JoinUnits(survey: suMetres), overwrite: overwrite)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and
    st.jobs.active.len == 0), "survey import did not end"

proc checkSeed(st: AppState) =
  doAssert heldRows(st.recordsFile) == HeldRows(files: 2, receivers: Channels, sources: Shots),
    "held rows changed"
  doAssert st.project.doc.store.receivers == Channels and st.project.doc.store.sources == Shots
  var receivers, sources = 0
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile:
      receivers += layer.points[prReceiver].len
      sources += layer.points[prSource].len
  doAssert receivers == Channels and sources == Shots, "map changed"
  let g = st.projectSurvey()
  doAssert g != nil and g[].table.receivers.len == Channels and g[].table.sources.len == Shots,
    "match changed"
  readDb(st.recordsFile, proc(db: Database) =
    let q = db.prepare("SELECT count(*) FROM survey_file WHERE state=0")
    doAssert q.step() and q.columnInt(0) == 0, "refusal left drafts")

proc refused(st: var AppState; paths: openArray[string]; reason: string; viaCommand = false) =
  let start = st.log.nextSerial
  let held = st.project.doc.survey
  let geometry = st.projectSurvey()
  st.load(paths, viaCommand = viaCommand)
  doAssert st.joinReport.outcome == joFailed, "accepted " & paths[^1].extractFilename
  let errors = toSeq(st.log.since(start)).filterIt(
    it.source == "survey" and it.severity == sevError)
  doAssert errors.len == 1 and reason in errors[0].text, st.joinReport.words.join(" ")
  doAssert st.project.doc.survey == held and st.projectSurvey() == geometry
  st.checkSeed()

proc main*() =
  ## Checks which records Overwrite keeps and that a refusal leaves the held survey intact.
  withFixtures fx:
    let input = fx.surveySps()
    let job = fx.dir / "Project"
    let config = fx.dir / "config"
    let partial = fx.dir / "partial.r"
    let header = readFile(input.r).splitLines()[0] & "\n"
    let headers = header.repeat(110)
    let relations = readFile(input.x).splitLines().filterIt(it.startsWith("X")).join("\n") & "\n"
    writeFile(partial, headers & "R\n" & relations)
    let good = readFile(input.r)
    let receiver = readSps(input.r).points[0]
    let relation = readSps(input.x).relations[0]
    let numeric = encodeSps(relation, sps21)
    var line21 = numeric
    let span = specRelationColumns(sps21)[rfSrcLine]
    line21[span.first - 1 .. span.last - 1] = align("WEST", span.last - span.first + 1)
    var mixed = good
    for field in [pfEasting, pfNorthing, pfLine, pfPoint]:
      var line = encodeSps(receiver, sps21)
      let span = specPointColumns(sps21)[field]
      for col in span.first..span.last: line[col - 1] = ' '
      mixed.add line & "\n"
    let comment = "C " & repeat('a', 78) & "\n"
    let gap = comment.repeat(SurveyChunk div comment.len + 1)
    block overwrite:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.load([input.r, input.s], overwrite = false)
      st.checkSeed()
      block incompleteRelations:
        let chosen = initSpsChoices(sps21, relationColumns = some(specRelationColumns(sps21)))
        for name in ["named.x", "named.ops"]:
          let path = fx.dir / name
          writeFile(path, header & (line21 & "\n").repeat(3))
          for overwrite in [false, true]:
            for choices in [none(SpsChoices), some(chosen)]:
              st.load([input.r, path], overwrite = overwrite, choices = choices)
              let words = st.joinReport.words.join(" ")
              doAssert st.joinReport.outcome == joFailed and
                (name & " has no line with a field record, source, channel range and " &
                "receiver range (3 unread lines, nothing imported).") in words, words
              doAssert "You can set its columns in Import survey." in words, words
              doAssert ("Text line and point names count only in SPS 1.0." in words) ==
                choices.isNone, words
              st.checkSeed()
      block missingChannel:
        var failures: seq[string] = @[]
        for revision in [sps10, sps21]:
          let first = if revision == sps10: "H00 SPS format version num.     SPS 1.0;\n" else: header
          var row = relation
          row.fromChannel = MissingInt
          for name in ["channel.x", "channel.ops"]:
            let path = fx.dir / name
            row.recordType = if name.endsWith(".ops"): 'O' else: 'X'
            writeFile(path, first & encodeSps(row, revision) & "\n")
            for overwrite in [false, true]:
              st.load([input.r, path], overwrite = overwrite)
              let words = st.joinReport.words.join(" ")
              doAssert st.joinReport.outcome == joFailed and
                "channel range and receiver range (1 unread line, nothing imported)." in words, words
              if "Text line and point names count only in SPS 1.0." in words:
                failures.add $revision & " " & name & " overwrite=" & $overwrite
              st.checkSeed()
        doAssert failures.len == 0, "text advice for missing channel: " & failures.join(", ")
        block mixedTextThenNoChannel:
          let path = fx.dir / "mixed.x"
          var bare = relation
          bare.fromChannel = MissingInt
          writeFile(path, header & line21 & "\n" & encodeSps(bare, sps21) & "\n")
          for overwrite in [false, true]:
            st.load([input.r, path], overwrite = overwrite)
            let words = st.joinReport.words.join(" ")
            doAssert st.joinReport.outcome == joFailed, words
            doAssert "2 unread lines" in words, words
            doAssert "Text line and point names count only in SPS 1.0." in words, words
            st.checkSeed()
      st.refused([partial], "1 unread line")
      st.refused([partial], "1 unread line", viaCommand = true)
      st.refused([input.s, partial], "1 unread line")
      st.refused([input.r, partial], "1 unread line")
      st.refused([input.x], "no usable point")
      let onlyO = fx.dir / "only.ops"
      copyFile(input.x, onlyO)
      st.refused([onlyO], "no usable point")
      writeFile(partial, headers)
      st.refused([input.s, partial], "0 unread lines")
      writeFile(partial, "")
      st.refused([input.s, partial], "0 unread lines")
      writeFile(partial, headers & "R\n" & readFile(input.s))
      st.refused([partial], "1 unread line")
      writeFile(partial, headers & "R\n" & gap & readFile(input.s))
      st.refused([partial], "1 unread line")
      let p1 = fx.dir / "unnamed.p1"
      var shot = initP1Record()
      (shot.latitude, shot.longitude) = (43.0, -110.0)
      writeFile(p1, "H0100 P1/90\n" & encodeP1(shot) & "\n")
      st.refused([input.r, p1], "1 unread line")

    block reopen:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and st.jobs.active.len == 0)
      st.checkSeed()
      writeFile(partial, headers)
      st.load([partial], overwrite = false)
      doAssert st.joinReport.outcome == joMapOnly and st.project.doc.store.receivers == Channels
      let companion = fx.dir / "survey.ops"
      copyFile(input.x, companion)
      st.load([input.r, input.x, companion])
      let seed = HeldRows(files: 3, receivers: Channels, x: Shots, o: Shots)
      doAssert heldRows(st.recordsFile) == seed
      for letter in ["O", "X"]:
        writeFile(partial, good & letter & "\n")
        let start = st.log.nextSerial
        st.load([partial], overwrite = false)
        let held = heldRows(st.recordsFile)
        doAssert st.joinReport.outcome == joMapOnly and held.x == Shots and held.o == Shots,
          "Merge staged bare " & letter
        doAssert toSeq(st.log.since(start)).anyIt("1 unread line and" in it.text),
          "Merge did not count bare " & letter & " as unread"
        st.load([partial])
        doAssert st.joinReport.outcome == joFailed and
          ("no usable " & letter & " records (1 unread line)") in st.joinReport.words.join(" "),
          "Overwrite accepted bare " & letter & ": " & st.joinReport.words.join(" ")
        doAssert heldRows(st.recordsFile) == held, "Overwrite changed held rows after refusal"
      writeFile(partial, mixed)
      let start = st.log.nextSerial
      st.load([partial])
      doAssert st.joinReport.outcome == joMapOnly and st.project.doc.store.receivers == Channels
      doAssert toSeq(st.log.since(start)).anyIt("4 unread lines" in it.text),
        "incomplete points were not counted"
      writeFile(partial, headers & "R\n" & gap & good)
      st.load([partial])
      doAssert st.joinReport.outcome == joMapOnly, "later chunk did not supply R"
      var named = initSpsPoint(pkReceiver)
      (named.lineName, named.pointName) = ("WEST", "A")
      (named.easting, named.northing) = (0.0, 0.0)
      var x = relation
      x.srcLine = NaN
      x.srcLineName = "WEST"
      writeFile(partial, "H00 SPS format version num.     SPS 1.0;\n" &
        encodeSps(named, sps10) & "\n" & encodeSps(x, sps10) & "\n")
      st.load([partial])
      doAssert st.joinReport.outcome == joMapOnly and st.project.doc.store.receivers == 1 and
        st.project.doc.store.relations == 1, "unmapped names and zeros must count"
      writeFile(partial, good & line21 & "\n" & numeric & "\n")
      for overwrite in [false, true]:
        let start = st.log.nextSerial
        st.load([partial], overwrite = overwrite)
        doAssert st.joinReport.outcome == joMapOnly and heldRows(st.recordsFile).x == 1,
          "default SPS 2.1 columns must keep only the numeric X"
        doAssert toSeq(st.log.since(start)).anyIt("1 unread line and" in it.text),
          "the SPS 2.1 X with a text source line was not counted as unread"
      writeFile(partial, good & "X\n")
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer and st.jobs.active.len == 0)
      let serial = st.joinReport.serial
      let updateLog = st.log.nextSerial
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.joinReport.serial > serial and not st.importing and
        st.jobs.active.len == 0)
      doAssert st.joinReport.outcome == joMapOnly and heldRows(st.recordsFile).x == 1 and
        toSeq(st.log.since(updateLog)).anyIt("1 unread line and" in it.text),
        "Update did not count the bare X while retaining the held relation"

    block restoreRelations:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and st.jobs.active.len == 0)
      let held = heldRows(st.recordsFile)
      let g = st.projectSurvey()
      doAssert held.receivers == Channels and held.x == 1 and g != nil and
        g[].relationCount(rdSource) == 1, "reopen lost the filtered relation set: " & held.words
      let chosen = initSpsChoices(sps21, relationColumns = some(specRelationColumns(sps21)))
      writeFile(partial, good & line21 & "\n" & numeric & "\n")
      st.load([partial], overwrite = false, choices = some(chosen))
      doAssert st.joinReport.outcome == joMapOnly and heldRows(st.recordsFile).x == 1,
        "chosen SPS 2.1 columns must keep only the numeric X"
      st.load([partial])
      let kept = heldRows(st.recordsFile)
      doAssert st.joinReport.outcome == joMapOnly and kept.receivers == Channels and kept.x == 1,
        "Overwrite must use the saved SPS 2.1 columns, got " & kept.words
      writeFile(partial, good & line21 & "\n")
      st.load([partial])
      doAssert st.joinReport.outcome == joFailed and
        "no usable X records (1 unread line)" in st.joinReport.words.join(" "),
        "receivers hid the loss of every X, got " & st.joinReport.words.join(" ")

    writeFile(partial, mixed)
    for direct in [false, true]:
      var st = initAppState()
      defer: st.shutdown()
      if direct:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.stationsSegd())
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      let target = if direct: st.sessions[0].id else: NoSession
      st.load([partial], overwrite = false, session = target)
      let index = st.survey.findFile(partial)
      doAssert index >= 0 and st.survey.layers[index].counts[prReceiver].given == Channels,
        "incomplete points reached the map"
      doAssert toSeq(st.log.items).anyIt("4 unread lines" in it.text), "missing unread count"

when isMainModule:
  main()
