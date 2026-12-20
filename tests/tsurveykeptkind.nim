## For a name with no survey kind, Import uses the prefix even if the command supplies
## another format. Reopen uses the held rows and parts after originals disappear.
## Counting angular P1 parts separately doubled the same six SPS sources on the map.
## Leaving angles out of the source rows lost their positions on reopen.
## Reading P1 details during restore let a damaged part hide valid source rows.
## Re-importing an unread original leaves the previous held map and rows.
## Without saving the told kind, a source-named file with R records reopened as SPS R.
## With .sps in the extension table, .sps files holding X, R or mixed records imported and
## reopened as SPS S.
## Reusing a displayed layer let an edited original's old eastings into the import.
## Superseding a different original lost its angular P1 parts. Superseding other formats
## lost P1 details on an SPS import or tried to remove a file that still supplied receivers.

import std/[assertions, os, sequtils, strutils]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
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
