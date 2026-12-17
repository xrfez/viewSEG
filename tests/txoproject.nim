## A project's survey holds X records (source domain) and O records (receiver domain)
## at the same time, and says so: a survey of S, R, X and an `.ops` file of O records
## imported in one import is kept whole, counted apart (`StoreInfo.relations` for X,
## `receiverRelations` for O), reloaded with both domains and the same (source station,
## receiver station) pairs; an O file added by a second import leaves the X records
## alone. The stored part decides the domain even when the extension suggests the other.
##
## Seen to fail with a missing X file on the second import, with both domains counted
## as X, and with the counts read from the project document after a save.
##
## Headless.

import std/[algorithm, assertions, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[join, project, projectnif]
import viewSEG/core/records/schema
import viewSEG/core/store/db
import viewSEG/core/state {.all.}
import utils/[fixtures, records, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc surveyLayers(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: inc result

proc pairs(g: SurveyGeometry; d: RelationDomain): seq[string] =
  ## Every (source station, receiver station) the domain's relations give, sorted.
  for rec in g.records(d):
    for (_, r) in g.relations(rec, d):
      result.add $r.source.line & ":" & $r.source.point & ":" & $r.source.index & " > " &
        $r.receiver.line & ":" & $r.receiver.point & ":" & $r.receiver.index
  result.sort

proc onSurveyLoaded(st: var AppState; why: string) =
  doAssert st.settle(st.inProject and st.project.survey == srLoaded and
    st.surveyLayers == st.project.doc.survey.len), why & ": " & $st.project.survey &
    " " & st.project.surveyNote & " " & $st.surveyLayers

proc counts(st: AppState): tuple[x, o: int; xPairs, oPairs: seq[string]] =
  ## What the survey files' layers hold, domain by domain.
  for l in st.survey.layers:
    if l.origin == loSurveyFile and not l.relations.isNil:
      result.x += l.relations[].relationCount(rdSource)
      result.o += l.relations[].relationCount(rdReceiver)
      result.xPairs.add l.relations[].pairs(rdSource)
      result.oPairs.add l.relations[].pairs(rdReceiver)
  result.xPairs.sort
  result.oPairs.sort

proc heldRelations(path: string): array[RelationDomain, int] =
  var counts: array[RelationDomain, int]
  readDb(path, proc (db: Database) =
    let rows = db.prepare("""
      SELECT p.kind,sum(p.records) FROM survey_part p JOIN survey_file f ON p.file=f.id
      WHERE f.state=1 AND p.kind IN ('x','o') GROUP BY p.kind
      """)
    while rows.step():
      let domain = if rows.columnText(0) == "x": rdSource else: rdReceiver
      counts[domain] = int(rows.columnInt(1)))
  result = counts

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let record = field / "stations-only.sgd"
    moveFile(fx.stationsSegd(), record)
    let survey = fx.surveySps()
    # the O records of the survey, as the library derives them, in an .ops file
    var reference = initSurveyGeometry()
    reference.addSps(survey.s)
    reference.addSps(survey.r)
    reference.addSps(survey.x)
    let ops = fx.dir / "survey.ops"
    block:
      var o = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")], relations: reference.receiverRelations())
      doAssert writeSps(o, ops).len == 0
    var both = reference
    both.addSps(ops)
    let wantX = both.relationCount(rdSource)
    let wantO = both.relationCount(rdReceiver)
    doAssert wantX > 0 and wantO > 0 and wantX != wantO, $(wantX, wantO)
    let wantMade = reference.receiverRelations().len
    let js = surveyOf(both, [survey.s, survey.r, survey.x, ops])
    doAssert js.xRelations == wantX and js.oRelations == wantO and
      js.relations == wantX + wantO, "the join's survey counts them apart: " & $js.relations
    let xPairs = both.pairs(rdSource)
    let oPairs = both.pairs(rdReceiver)
    doAssert xPairs.len > 0 and oPairs.len > 0
    let config = fx.dir / "config"
    let job = fx.dir / "Both"

    var database = ""
    block oneImport:
      var st = start(config)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len >= 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps), JoinFile(path: ops, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      st.onSurveyLoaded "the survey was not kept"
      doAssert st.settle(st.project.surveyHeld)
      database = st.recordsFile
      let info = st.project.doc.store
      doAssert info.relations == wantX and info.receiverRelations == wantO,
        "both domains are counted apart: " & $info
      let c = st.counts
      doAssert (c.x, c.o) == (wantX, wantO), "both domains are on the map: " & $(c.x, c.o)
      doAssert c.xPairs == xPairs and c.oPairs == oPairs
      st.flushFiles()
      st.shutdown()
    doAssert heldRelations(database) == [wantX, wantO], "wrong held counts"
    doAssert "(store " notin readFile(documentOf(job)), "saved stale counts"

    block reopened:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
      st.onSurveyLoaded "the project's survey did not come back"
      let info = st.project.doc.store
      doAssert info.relations == wantX and info.receiverRelations == wantO, $info
      let c = st.counts
      doAssert (c.x, c.o) == (wantX, wantO), "both domains are back: " & $(c.x, c.o)
      doAssert c.xPairs == xPairs and c.oPairs == oPairs, "the station pairs are the same"
      var said: seq[string] = @[]
      for l in st.survey.layers:
        if l.origin == loSurveyFile: said.add l.summary
      doAssert said.anyIt(" X records for " in it) and said.anyIt(" O records for " in it) and
        said.allIt("relation record" notin it), $said
      st.shutdown()

    block oldDocument:
      # a document of an earlier build, written by hand: `relations` held X and O together,
      # so the split is unknown
      let old = "(.nif27)\n(.vendor \"viewSEG\")\n(project\n (version 1)\n (name \"Old\")\n" &
        " (survey\n  (store (format 1) (bytes 4096) (hash \"51f3a0c4e2d4b6a7\") (sources 3)\n" &
        "   (receivers 24) (relations 27)))\n)\n"
      var problems: seq[string] = @[]
      let doc = readProject(old, "project.nif", problems)
      doAssert doc.store.relations == 27 and not doc.store.splitKnown, $doc.store

    block storedDomain:
      # Give both held relation files misleading names without changing their parts.
      block:
        let db = open(database, RecordsAppId, Migrations)
        db.exec """
          UPDATE survey_file SET name='source.ops',path=path||'.ops'
            WHERE state=1 AND contents='X';
          UPDATE survey_file SET name='receiver.x',path=path||'.x'
            WHERE state=1 AND contents='O'
          """
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      st.onSurveyLoaded "the project's survey did not come back"
      let c = st.counts
      doAssert st.project.doc.survey.anyIt(it.original.absolute.endsWith(".x.ops")) and
        st.project.doc.survey.anyIt(it.original.absolute.endsWith(".ops.x"))
      doAssert c.xPairs == xPairs and c.oPairs == oPairs, "the stored domain was lost"
      st.shutdown()

    block secondImport:
      let dir = fx.dir / "Second"
      var st = start(config)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len >= 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: dir, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      var before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      st.onSurveyLoaded "the first import did not come"
      doAssert st.settle(st.project.surveyHeld)
      # an X-only import makes the O file from its X records and keeps it too: the survey is
      # the three files and the made one, and its O records are the ones the X records give
      doAssert st.settle(st.project.doc.survey.len == 4 and not st.oFileRunning and
        st.jobs.active.len == 0), "the made O file was not kept: " & $st.project.doc.store
      doAssert st.project.doc.store.relations == wantX and
        st.project.doc.store.receiverRelations == wantMade, $st.project.doc.store
      before = st.joinReport.serial
      # (the Import survey window lists the files already imported: the import is the whole list)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps), JoinFile(path: ops, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      doAssert st.settle(st.project.survey == srLoaded and
        st.project.doc.store.receiverRelations == wantO), "the O file was not added: " &
        $st.project.doc.store
      doAssert st.project.doc.store.relations == wantX, "the X records are kept: " &
        $st.project.doc.store
      let c = st.counts
      doAssert c.xPairs == xPairs and c.oPairs == oPairs
      st.flushFiles()
      st.shutdown()
  block omittedRelation:
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let record = field / "stations-only.sgd"
      moveFile(fx.stationsSegd(), record)
      let survey = fx.surveySps()
      var g = initSurveyGeometry()
      g.addSps(survey.x)
      let ops = fx.dir / "survey.ops"
      var o = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")], relations: g.receiverRelations())
      doAssert writeSps(o, ops).len == 0
      var st = start(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len >= 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Keep X", dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      template importFiles(paths: openArray[string]) =
        let before = st.joinReport.serial
        var files: seq[JoinFile] = @[]
        for q in paths: files.add JoinFile(path: q, kind: jkSps)
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
        doAssert st.settle(st.joinReport.serial > before and not st.importing)
        doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
          not st.surveyBusy)
      importFiles([survey.s, survey.r, survey.x])
      let xCount = st.project.doc.store.relations
      doAssert xCount > 0
      importFiles([survey.s, survey.r, ops])
      doAssert st.project.doc.survey.anyIt(it.original == placeOf(st.project.dir, survey.x)),
        "the X file was dropped"
      doAssert heldRelations(st.recordsFile)[rdSource] == xCount, "the X records were deleted"
      doAssert st.project.doc.store.relations == xCount and
        st.project.doc.store.receiverRelations == o.relations.len, $st.project.doc.store
      st.shutdown()
  echo "txoproject: ok"

when isMainModule: main()
