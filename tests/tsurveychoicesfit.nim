## Keeping a positioned point with no line name gave one unread line instead of two.
## Imports with selected SPS layouts need one record with all its required values.
## With the fit refusal removed, a read under stale columns published an unplaced station.
## Without the coordinate and relation field predicates, incomplete records could open Import.
## Reporting binary lines separately gave two messages for the refused forced read.
## Counting a revision alone as chosen columns refused a header-only file.
## With the unread records still staged, an Update blanked a held station's northing.
## With the old fit message, a forced relation read asked for point coordinates.
## With the counts written in the plural, one added point failed "one added station
## was counted in the plural", one unread line failed "the unread station was not
## counted", and one repeated record failed "one repeated station was counted in
## the plural".

import std/[assertions, json, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/app/surveyrequest
import viewSEG/core/state {.all.}
from viewSEG/core/flows/survey import lookAtOriginals
import viewSEG/core/store/db
from viewSEG/core/surveyjobs import SurveyChunk
from viewSEG/remote/tools import Frontend, runCommand
import utils/[fixtures, records, waiting]

const Header21 = "H00 SPS format version num.     SPS V2.1;\n"

proc station(n: int; shifted = false; hasEasting = true; hasNorthing = true): string =
  var point = initSpsPoint(pkReceiver)
  (point.line, point.point) = (23.0, float64(n))
  (point.easting, point.northing) = (400000.0, 6200000.0)
  result = encodeSps(point, sps21)
  if shifted:
    result[65..72] = if hasEasting: "400000.0" else: repeat(' ', 8)
    result[33..41] = if hasNorthing: "6200000.0" else: repeat(' ', 9)
  result.add '\n'

proc importFiles(st: var AppState; files: seq[JoinFile]) =
  st.apply Command(kind: ckJoin, joinFiles: files, joinUnits: JoinUnits(survey: suMetres))

proc finished(st: var AppState; serial: int) =
  doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0),
    "the import did not end"

proc refused(st: AppState; held: seq[SurveyEntry]; logStart: int; name, needs: string) =
  doAssert st.joinReport.outcome == joFailed, "a file with no fitting line was imported"
  doAssert st.project.doc.survey == held, "a refused import changed the held files"
  doAssert st.project.doc.store.receivers == 1, "a refused import changed the held points"
  var messages: seq[string] = @[]
  for entry in st.log.since(logStart):
    if entry.source == "survey" or entry.source == name: messages.add entry.text
  doAssert messages.len == 1 and name in messages[0] and "nothing imported" in messages[0] and
      "set its columns in Import survey" in messages[0] and needs in messages[0],
    "the fit refusal should give one sentence: " & $messages
  readDb(st.recordsFile, proc(db: Database) =
    let drafts = db.prepare("SELECT count(*) FROM survey_file WHERE state=0")
    doAssert drafts.step() and drafts.columnInt(0) == 0, "a refused import left staged files")

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let original = field / "original.r"
    let extra = field / "extra.r"
    let forced = field / "forced.txt"
    let headerOnly = field / "header.r"
    let inputs = fx.surveySps()
    var cols = specPointColumns(sps21)
    for field in {pfStatic, pfDepth, pfDatum, pfUphole, pfWater, pfElevation, pfDay}:
      cols[field] = Columns()
    cols[pfEasting] = Columns(first: 66, last: 73)
    cols[pfNorthing] = Columns(first: 34, last: 42)
    let picked = initSpsChoices(pointColumns = some(cols))
    doAssert picked.problems.len == 0
    writeFile(original, Header21 & station(1, shifted = true))
    writeFile(extra, Header21 & station(2))
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project", dataFolders: @[field])
    defer: st.shutdown()
    doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
    var serial = st.joinReport.serial
    let firstLog = st.log.nextSerial
    st.importFiles(@[JoinFile(path: original, choices: some(picked))])
    st.finished(serial)
    let held = st.project.doc.survey
    doAssert held.len == 1 and st.project.doc.store.receivers == 1,
      st.joinReport.words.join(" ")
    doAssert toSeq(st.log.since(firstLog)).anyIt("1 point record added," in it.text),
      "one added station was counted in the plural"

    block kept_choices:
      rewriteFile(original, Header21 & station(1, shifted = true, hasNorthing = false) &
        station(2, shifted = true, hasEasting = false))
      st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      var applied = false
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry",
        "joinFiles": [{"path": original}]}), applied)
      doAssert applied and not parseJson(answer)["isError"].getBool, answer
      st.finished(serial)
      st.refused(held, logStart, "original.r", "an easting and northing")

    block update_kept_choices:
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer and st.jobs.active.len == 0)
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.apply Command(kind: ckUpdateSurvey)
      st.finished(serial)
      st.refused(held, logStart, "original.r", "an easting and northing")

    block hand_picked_relation:
      let xcols = specRelationColumns(sps21)
      let fieldRecord = xcols[rfRecord]
      let x = readSps(inputs.x)
      var broken = encodeSps(x.relations[0], sps21)
      for column in fieldRecord.first..fieldRecord.last: broken[column - 1] = ' '
      writeFile(inputs.x, Header21 & broken & "\n")
      let chosen = initSpsChoices(relationColumns = some(xcols))
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: extra), JoinFile(path: inputs.x, choices: some(chosen))])
      st.finished(serial)
      st.refused(held, logStart, inputs.x.extractFilename, "a field record, source")

    block forced_kind:
      writeFile(forced, "stations for the north field\n\x01\x02\x03\n")
      let chosen = initSpsChoices(readAs = sraReceivers)
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: forced, choices: some(chosen))])
      st.finished(serial)
      st.refused(held, logStart, "forced.txt", "an easting and northing")

    block forced_relation:
      let chosen = initSpsChoices(readAs = sraRelation)
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: forced, choices: some(chosen))])
      st.finished(serial)
      st.refused(held, logStart, "forced.txt", "a field record, source, channel range and " &
        "receiver range")

    block late_fitting_line:
      let noNames = cols[pfLine]
      var late = station(3, shifted = true)
      for column in noNames.first..noNames.last: late[column - 1] = ' '
      let comment = "C " & repeat('a', 78) & "\n"
      writeFile(extra, Header21 & repeat(comment, SurveyChunk div comment.len + 1) &
        station(2, shifted = true, hasNorthing = false) & late & station(5, shifted = true))
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: extra, choices: some(picked))])
      st.finished(serial)
      doAssert st.joinReport.outcome == joMapOnly,
        "a valid later point did not open Import"
      doAssert toSeq(st.log.since(logStart)).anyIt("2 unread lines and" in it.text),
        "missing line and missing northing were not both counted"

    block named_relation:
      var relation = readSps(inputs.x).relations[0]
      relation.fieldRecord = 1
      (relation.srcLine, relation.srcPoint, relation.rcvLine) = (NaN, NaN, NaN)
      (relation.fromReceiver, relation.toReceiver) = (NaN, NaN)
      (relation.srcLineName, relation.srcPointName, relation.rcvLineName) = ("A", "B", "C")
      (relation.fromReceiverName, relation.toReceiverName) = ("D", "E")
      writeFile(inputs.x, encodeSps(relation, sps10) & "\n")
      let chosen = initSpsChoices(sps10, relationColumns = some(specRelationColumns(sps10)))
      serial = st.joinReport.serial
      st.importFiles(@[JoinFile(path: inputs.x, choices: some(chosen))])
      st.finished(serial)
      doAssert st.joinReport.outcome == joMapOnly, "revision 1.0 relation names must fit"

    block revision_only_choice:
      writeFile(headerOnly, Header21)
      serial = st.joinReport.serial
      st.importFiles(@[JoinFile(path: headerOnly, choices: some(initSpsChoices(sps21)))])
      st.finished(serial)
      doAssert st.joinReport.outcome == joMapOnly, "a chosen revision alone refused a file"

    block standard_header_only:
      writeFile(headerOnly, Header21)
      serial = st.joinReport.serial
      st.importFiles(@[JoinFile(path: headerOnly)])
      st.finished(serial)
      doAssert st.joinReport.outcome == joMapOnly, "a standard header-only file was refused"

    block unfit_record_keeps_position:
      # An Update whose line for a held station lacks the northing: the station keeps its
      # position and the sentence counts the line as unread.
      let positioned = "SELECT count(*) FROM preplot_receiver WHERE point=1 AND " &
        "northing IS NOT NULL"
      readDb(st.recordsFile, proc(db: Database) =
        let q = db.prepare(positioned)
        doAssert q.step() and q.columnInt(0) == 1, "the fixture station holds no position")
      writeFile(original, Header21 & station(1, shifted = true, hasNorthing = false) &
        station(2, shifted = true))
      st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: original, choices: some(picked))])
      st.finished(serial)
      doAssert toSeq(st.log.since(logStart)).anyIt("1 unread line and" in it.text),
        "the line without a northing was not counted as unread"
      readDb(st.recordsFile, proc(db: Database) =
        let q = db.prepare(positioned)
        doAssert q.step() and q.columnInt(0) == 1, "an unread line blanked a held position")

    block one_repeated:
      let twice = field / "twice.r"
      writeFile(twice, Header21 & station(4, shifted = true) & station(4, shifted = true))
      serial = st.joinReport.serial
      let logStart = st.log.nextSerial
      st.importFiles(@[JoinFile(path: twice, choices: some(picked))])
      st.finished(serial)
      doAssert toSeq(st.log.since(logStart)).anyIt("1 repeated record." in it.text),
        "one repeated station was counted in the plural"
      doAssert toSeq(st.log.since(logStart)).anyIt("1 point record added," in it.text),
        "one added station was counted in the plural"

when isMainModule: main()
