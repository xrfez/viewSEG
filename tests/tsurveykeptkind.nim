## For a name with no survey kind, Import uses the prefix even if the command supplies
## another format. Reopen uses the held rows and parts after originals disappear.
## Counting angular P1 parts separately doubled the same six SPS sources on the map.
## Leaving angles out of the source rows lost their positions on reopen.
## Reading P1 details during restore let a damaged part hide valid source rows.
## Re-importing an unread original leaves the previous held map and rows.
## Without saving the told kind, a source-named file with R records reopened as SPS R.
## With .sps in the extension table, .sps files holding X, R or mixed records imported and
## reopened as SPS S.
## Without saving the kind its read-as used, north.txt (no telling name) read as receivers
## was unknown on import and reopen; reading the read-as kind for any file made named.s SPS R.
## renamed.s: a SEG P1 named .s is read as SPS and nothing of it is imported.
## With the told kind kept in the reading choices and no schema step, a project's database
## from before it reopened older.r as unknown instead of setting the database aside.
## Without the check of a held told kind, unreadable.r reopened with a kind of "SPS Q" read
## as unknown.
## Reusing a displayed layer let an edited original's old eastings into the import.
## Superseding a different original lost its angular P1 parts. Superseding other formats
## lost P1 details on an SPS import or tried to remove a file that still supplied receivers.

import std/[assertions, json, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
from viewSEG/core/app/surveyrequest import initSpsChoices
from viewSEG/remote/tools import Frontend
from viewSEG/remote/stateparts import stateReport
from viewSEG/core/records/schema import RecordsAppId, Migrations
import utils/[fixtures, records, waiting]

const Land = "samples/land/land"

proc rows(st: AppState; sql: string): int64 =
  var count = -1'i64
  readDb(st.recordsFile, proc(db: Database) =
    let query = db.prepare(sql)
    doAssert query.step()
    count = query.columnInt(0))
  result = count

proc mapCount(st: AppState; role: PointRole): int =
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile:
      result += layer.counts[role].given

proc openProject(config, project: string; reopen = false): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  if reopen:
    result.apply Command(kind: ckOpenProject, projectPath: project)
  else:
    result.apply Command(kind: ckNewProject, projectPath: project)
  doAssert result.settle(result.inProject and result.recordsReady and result.jobs.active.len == 0)

proc importFile(st: var AppState; path: string; guess: JoinFileKind) =
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: path, kind: guess)])
  doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)

proc checkSources(st: AppState; p1: bool) =
  doAssert st.mapCount(prSource) == 6, "missing map sources"
  doAssert st.project.doc.store.sources == 6
  doAssert st.rows("SELECT count(*) FROM preplot_source") == 6, "missing source rows"
  if p1:
    let layer = st.survey.findFile(st.project.doc.survey[0].original.absolute)
    doAssert layer >= 0 and st.survey.layers[layer].headLatLon, "lost angular placement"
  doAssert st.rows("SELECT coalesce(sum(records),0) FROM survey_part WHERE kind='p1info'") ==
    (if p1: 6 else: 0)

proc main*() =
  withFixtures fx:
    block savedKind:
      let path = fx.dir / "receivers.s"
      copyFile(Land & ".r", path)
      let config = fx.dir / "config-told"
      let project = fx.dir / "Project-told"
      for reopen in [false, true]:
        var st = openProject(config, project, reopen)
        defer: discard st.shutdown()
        if not reopen: st.importFile(path, jkSps)
        let layer = st.survey.findFile(path)
        doAssert st.mapCount(prReceiver) == 96 and st.rows(
          "SELECT count(*) FROM preplot_receiver") == 96, "lost the file's R records"
        doAssert layer >= 0 and st.survey.layers[layer].kind == fkSpsSource,
          "receivers.s lost its SPS S kind (reopen: " & $reopen & ")"
        if not reopen: removeFile(path)

    block spsByContent:
      let mixed = readFile(Land & ".x") &
        readFile(Land & ".r").splitLines.filterIt(not it.startsWith('H')).join("\n")
      var files: seq[(string, FileKind)]
      for (name, text, kind) in [("west.sps", readFile(Land & ".x"), fkSpsRelation),
          ("job_R.sps", readFile(Land & ".r"), fkSpsReceiver), ("mixed.sps", mixed, fkSps)]:
        writeFile(fx.dir / name, text)
        files.add (fx.dir / name, kind)
      for (path, kind) in files:
        let config = fx.dir / ("config-" & path.extractFilename)
        let project = fx.dir / ("Project-" & path.extractFilename)
        for reopen in [false, true]:
          var st = openProject(config, project, reopen)
          defer: discard st.shutdown()
          if not reopen: st.importFile(path, jkSps)
          let layer = st.survey.findFile(path)
          doAssert layer >= 0 and st.survey.layers[layer].kind == kind,
            path.extractFilename & " was not " & $kind & " (reopen: " & $reopen & ")"

    block olderDatabase:
      # A database from before the told kind's column is set aside whole at reopen (D147):
      # its files never reopen as unknown.
      let path = fx.dir / "older.r"
      copyFile(Land & ".r", path)
      let config = fx.dir / "config-older"
      let project = fx.dir / "Project-older"
      var st = openProject(config, project)
      st.importFile(path, jkSps)
      doAssert st.survey.findFile(path) >= 0
      let database = st.recordsFile
      discard st.shutdown()
      block:
        var db = open(database, RecordsAppId, Migrations)
        try:
          if db.prepare("SELECT 1 FROM pragma_table_info('survey_file') " &
              "WHERE name='told_kind'").step():
            db.exec "ALTER TABLE survey_file DROP COLUMN told_kind"
          db.exec "UPDATE survey_file SET choices=json_remove(choices, '$.toldKind')"
        finally:
          db.close()
      st = openProject(config, project, reopen = true)
      defer: discard st.shutdown()
      let layer = st.survey.findFile(path)
      doAssert layer < 0, "older.r reopened from an older database as " &
        $st.survey.layers[layer].kind
      doAssert st.log.anyIt("The old file is now at" in it.text),
        "the older database was not set aside: " & st.log.mapIt(it.text).join(" | ")
      doAssert st.rows("SELECT count(*) FROM survey_file") == 0

    block unreadableToldKind:
      # A told kind the program does not know is refused, never read as unknown.
      let path = fx.dir / "unreadable.r"
      copyFile(Land & ".r", path)
      let config = fx.dir / "config-unreadable"
      let project = fx.dir / "Project-unreadable"
      var st = openProject(config, project)
      st.importFile(path, jkSps)
      let database = st.recordsFile
      discard st.shutdown()
      block:
        var db = open(database, RecordsAppId, Migrations)
        try:
          db.exec "UPDATE survey_file SET told_kind='SPS Q'"
        finally:
          db.close()
      st = openProject(config, project, reopen = true)
      defer: discard st.shutdown()
      doAssert st.survey.findFile(path) < 0, "unreadable.r reopened with an unknown told kind"
      doAssert st.log.anyIt("unreadable.r: unknown told kind" in it.text),
        st.log.mapIt(it.text).join(" | ")

    block readAsKind:

      # D673's file: no telling name, content the check cannot tell, read with read-as.
      let path = fx.dir / "north.txt"
      proc forced(line: float64): string =
        # Three header cards and five R records with a blank first column.
        result = ""
        for i in 1..3: result.add alignLeft("H0" & $i & " Header", 80) & "\n"
        for n in 1..5:
          var p = initSpsPoint(pkReceiver)
          (p.line, p.point, p.easting, p.northing) = (line, float64(n), 400000.5, 6200000.5)
          var record = encodeSps(p, sps21)
          record[0] = ' '
          result.add record & "\n"
      writeFile(path, forced(23))
      # A name that tells its kind keeps it, whatever the read-as.
      let named = fx.dir / "named.s"
      writeFile(named, forced(24))
      let config = fx.dir / "config-readas"
      let project = fx.dir / "Project-readas"
      for reopen in [false, true]:
        var st = openProject(config, project, reopen)
        defer: discard st.shutdown()
        if not reopen:
          let serial = st.joinReport.serial
          let choices = some(initSpsChoices(readAs = sraReceivers, headerLines = 3))
          st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: path, kind: jkSps,
            choices: choices), JoinFile(path: named, kind: jkSps, choices: choices)])
          doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
          doAssert st.joinReport.outcome == joMapOnly, st.joinReport.words.join(" ")
        let layer = st.survey.findFile(path)
        doAssert layer >= 0 and st.survey.layers[layer].kind == fkSpsReceiver,
          "north.txt read as receivers was " & (if layer < 0: "missing" else: $st.survey.layers[
            layer].kind) & " (reopen: " & $reopen & ")"
        let s = st.survey.findFile(named)
        doAssert s >= 0 and st.survey.layers[s].kind == fkSpsSource,
          "named.s read as receivers lost its SPS S kind (reopen: " & $reopen & ")"
        # The CRS chooser proposes from survey layers; the agent's state names the kind.
        doAssert st.survey.layers[layer].kind.isSurvey
        let report = parseJson(parseJson(st.stateReport(Frontend(), """{"parts":["survey"]}""")
          )["content"][0]["text"].getStr)
        doAssert report["survey"].getElems.anyIt(it["name"].getStr == "north.txt" and
          it["kind"].getStr == "SPS R"), "the agent's state: " & $report["survey"]

    block renamedP1:
      # D668: a SEG P1 named .s is told S by its name and read as SPS: none of its data lines
      # is read, so nothing is imported, and the import's sentence counts them unread.
      let path = fx.dir / "renamed.s"
      copyFile(Land & ".p1", path)
      var st = openProject(fx.dir / "config-renamed", fx.dir / "Project-renamed")
      defer: discard st.shutdown()
      st.importFile(path, jkP1)
      let words = st.joinReport.words.join(" ")
      doAssert "0 point records added" in words and "6 unread lines" in words, words
      doAssert st.rows("SELECT count(*) FROM preplot_source") == 0, "renamed.s was read as P1"
      doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].kind == jkSps,
        "renamed.s was not read as SPS"

    for p1 in [false, true]:
      let path = fx.dir / (if p1: "renamed.dat" else: "stations.dat")
      let guess = if p1: jkSps else: jkP1
      let actual = if p1: jkP1 else: jkSps
      let config = fx.dir / ("config-" & $p1)
      let project = fx.dir / ("Project-" & $p1)
      copyFile(Land & (if p1: ".p1" else: ".s"), path)
      var st = openProject(config, project)
      st.importFile(path, guess)
      doAssert st.joinReport.outcome == joMapOnly, st.joinReport.words.join(" ")
      doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].kind == actual
      st.checkSources(p1)
      removeFile(path)
      let database = st.recordsFile
      discard st.shutdown()
      if p1:
        var db = open(database, RecordsAppId, Migrations)
        try:
          db.exec "UPDATE survey_part SET hash=0 WHERE kind='p1info'"
        finally:
          db.close()
      st = openProject(config, project, reopen = true)
      doAssert st.project.doc.survey.len == 1 and st.project.doc.survey[0].kind == actual
      st.checkSources(p1)
      st.importFile(path, guess)
      doAssert st.joinReport.outcome == joFailed and path.extractFilename in
        st.joinReport.words.join(" ")
      st.checkSources(p1)
      doAssert st.rows("SELECT count(*) FROM survey_file WHERE state=0") == 0
      let rcv = Land & ".r"
      st.importFile(rcv, jkSps)
      doAssert st.mapCount(prReceiver) == 96
      doAssert st.rows("SELECT count(*) FROM preplot_receiver") == 96
      st.checkSources(p1)
      if p1:
        st.importFile(Land & ".s", jkSps)
        doAssert st.rows("SELECT count(*) FROM preplot_source") == 6
        doAssert st.mapCount(prSource) == 6 and st.project.doc.store.sources == 6
        doAssert st.rows("SELECT count(*) FROM survey_part WHERE kind='p1info'") == 1
        st.importFile(Land & ".p1", jkP1)
        doAssert st.rows("SELECT count(*) FROM preplot_source") == 6
        doAssert st.mapCount(prSource) == 6 and st.project.doc.store.sources == 6
        doAssert st.rows("SELECT count(*) FROM survey_part WHERE kind='p1info'") == 2
        doAssert st.mapCount(prReceiver) == 96
        doAssert st.rows("SELECT count(*) FROM preplot_receiver") == 96
        writeFile(path, readFile(Land & ".s"))
        st.importFile(path, jkSps)
        doAssert st.joinReport.outcome == joMapOnly
        doAssert st.rows("SELECT count(*) FROM survey_part WHERE kind='p1info'") == 2,
          "SPS replaced P1 details at the same path"
        writeFile(path, readFile(Land & ".r"))
        st.importFile(path, jkSps)
        writeFile(path, readFile(Land & ".p1"))
        st.importFile(path, jkP1)
        doAssert st.joinReport.outcome == joMapOnly, st.joinReport.words.join(" ")
        doAssert st.rows("SELECT count(*) FROM preplot_receiver") == 96,
          "P1 replaced a receiver original at the same path"
      discard st.shutdown()
    block rewrittenOriginal:
      let config = fx.dir / "config-edited"
      let project = fx.dir / "Edited"
      let source = fx.dir / "edited.s"
      let original = readFile(Land & ".s")
      writeFile(source, original)
      let timestamp = getLastModificationTime(source)
      var st = openProject(config, project)
      st.apply Command(kind: ckLoadSurvey, paths: @[source])
      doAssert st.settle(st.survey.findFile(source) >= 0 and st.jobs.active.len == 0)
      let old = st.survey.findFile(source)
      doAssert st.survey.layers[old].points[prSource].index.x(0) == 2002585
      writeFile(source, original.replace("2002585.0", "2002586.0"))
      setLastModificationTime(source, timestamp)
      st.importFile(source, jkSps)
      doAssert st.joinReport.outcome == joMapOnly
      doAssert st.rows("SELECT count(*) FROM preplot_source WHERE easting=2002586") == 6
      let updated = st.survey.findFile(source)
      doAssert st.survey.layers[updated].points[prSource].index.x(0) == 2002586
      discard st.shutdown()
      st = openProject(config, project, reopen = true)
      let restored = st.survey.findFile(source)
      doAssert st.survey.layers[restored].points[prSource].index.x(0) == 2002586
      discard st.shutdown()
    for order in ["RSX", "RXS", "SRX", "SXR", "XRS", "XSR"]:
      var st = openProject(fx.dir / ("config-" & order), fx.dir / order)
      for kind in order:
        st.importFile(Land & "." & kind.toLowerAscii, jkSps)
        doAssert st.joinReport.outcome == joMapOnly
      st.checkSources(false)
      doAssert st.mapCount(prReceiver) == 96
      doAssert st.rows("SELECT count(*) FROM preplot_receiver") == 96
      doAssert st.projectSurvey()[].relationCount(rdSource) == 12
      doAssert st.rows("SELECT sum(records) FROM survey_part WHERE kind='x'") == 12
      discard st.shutdown()

when isMainModule:
  main()
