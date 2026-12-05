## The project replaces copies by the SPS record kinds they hold.
## Treating a mixed SPS file as a whole-survey import removed the accepted R copy.
## Dropping an earlier copy on any overlap lost its 12 X relations or 96 receivers.
## Keeping every kind of the earlier copy restored its obsolete source points.
## Rescanning a kept copy without its selection brought back superseded X records.
## Trusting only the file head skipped a copy still supplying records after replacement.
## Without saving the accepted kinds, rebuilding the store restored superseded records.
## Ignoring the receiver domain of X cards in an O file removed the accepted X copy.

import std/[os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[identity, projectnif]
import viewSEG/core/records/schema
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
import utils/[fixtures, records, waiting]

const Land = "samples/land/land"

proc importSurvey(st: var AppState; paths: varargs[string]) =
  var files: seq[JoinFile]
  for path in paths: files.add JoinFile(path: path, kind: jkSps)
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFiles: files)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and
    st.jobs.active.len == 0)
  doAssert st.project.survey == srLoaded, "the project did not finish importing the survey: " &
    st.project.surveyNote

proc surveyCopy(st: AppState; name: string): string =
  for copy in st.project.doc.survey:
    if copy.copy.extractFilename == name: return st.project.dir / copy.copy
  doAssert false, "the project has no copy of " & name

proc rows(path, sql: string): int64 =
  var count = -1'i64
  readDb(path, proc (db: Database) =
    let q = db.prepare(sql)
    doAssert q.step()
    count = q.columnInt(0))
  result = count

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc main*() =
  block splitMixedCopy:
    var losses: seq[string]
    for (ext, expected) in [(".x", 12), (".r", 96)]:
      withFixtures fx:
        let config = fx.dir / "config"
        let project = fx.dir / "Project"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: project)
        doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
        let mixed = fx.dir / "mixed.sps"
        let source = fx.dir / "shots.s"
        let oldSources = readFile(Land & ".s")
        # Put the other kind beyond the file-type probe.
        let text = oldSources & "C late records\n".repeat(400) & readFile(Land & ext)
        writeFile(mixed, text)
        for line in oldSources.splitLines:
          if line.startsWith("S"):
            writeFile(source, line & "\n")
            break
        st.importSurvey(mixed)
        let kept = st.surveyCopy(mixed.extractFilename)
        template count(): int =
          if ext == ".x": st.projectSurvey()[].relationCount(rdSource)
          else: st.project.doc.store.receivers
        doAssert count() == expected
        st.importSurvey(source)
        if count() != expected:
          losses.add "S+" & ext[1..^1].toUpperAscii & " then S kept " & $count() &
            " of " & $expected
        else:
          doAssert readFile(kept) == text, "the kept mixed copy changed"
          doAssert st.projectSurvey()[].sourceCount == 1,
            "the geometry kept superseded S records"
          doAssert st.project.doc.store.sources == 1, "the store kept superseded S records"
          doAssert st.survey.held - {scORecords} == (if ext == ".x": {scSources, scXRecords}
            else: {scSources, scReceivers}), "the map lost a retained kind"
          doAssert rows(st.recordsFile, "SELECT count(*) FROM preplot_source") == 1
          if ext == ".r":
            doAssert rows(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 96
        discard st.shutdown()
        if losses.len == 0:
          removeFile(project / SurveyStoreName)
          st = start(config)
          st.apply Command(kind: ckOpenProject, projectPath: project)
          doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
          doAssert st.projectSurvey()[].sourceCount == 1, "rebuild restored superseded S records"
          doAssert count() == expected, "rebuild lost the retained kind"
          if ext == ".x":
            st.importSurvey(Land & ".x")
            doAssert not fileExists(kept), "the old copy remained after its last kind was replaced"
          else:
            # Update to a file that still has S but whose accepted R part is now empty.
            writeFile(mixed, oldSources)
            st.lookAtOriginals()
            doAssert st.settle(st.project.offer)
            st.apply Command(kind: ckUpdateSurvey)
            doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
            doAssert count() == 0
            doAssert st.projectSurvey()[].sourceCount == 1, "Update revived superseded S records"
            doAssert rows(st.recordsFile, "SELECT count(*) FROM preplot_receiver") == 0,
              "Update did not clear the now-empty accepted R kind"
            doAssert rows(st.recordsFile, "SELECT count(*) FROM preplot_source") == 1
            st.importSurvey(kept)
            doAssert st.projectSurvey()[].sourceCount == 6, "an explicit import kept the old selection"
            doAssert st.project.doc.survey.len == 1, "the same copy was kept twice"
          discard st.shutdown()
    doAssert losses.len == 0, losses.join("; ")

  block resumeMixedCopy:
    withFixtures fx:
      let config = fx.dir / "config"
      let project = fx.dir / "Project"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: project)
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      let mixed = fx.dir / "mixed.sps"
      writeFile(mixed, readFile(Land & ".s") & readFile(Land & ".r") & readFile(Land & ".x"))
      st.importSurvey(mixed)
      let oldO = st.surveyCopy("mixed.ops")
      let source = project / "resumed.x"
      var text = ""
      for line in lines(Land & ".x"):
        text.add line & "\n"
        if line.startsWith("X"): break
      writeFile(source, text)
      var t: Time
      let id = quickIdentity(source, t)
      var doc = st.project.doc
      doc.importing = @[ImportFile(kind: jkSps, known: true, size: id.size, quick: id.quick,
        modified: t, original: ProjectPath(absolute: source))]
      discard st.shutdown()
      writeFile(project / ProjectFileName, projectDocument(doc))
      st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: project)
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert not st.project.doc.hasImport
      doAssert st.projectSurvey()[].sourceCount == 6
      doAssert st.projectSurvey()[].receiverCount == 96
      doAssert st.projectSurvey()[].relationCount(rdSource) == 1,
        "the resumed X import retained superseded X records"
      doAssert st.project.doc.store.relations == 1
      doAssert not fileExists(oldO), "replacing X kept the earlier generated O copy"
      doAssert st.project.doc.survey.anyIt(it.copy.extractFilename == "mixed.sps")
      st.importSurvey(Land & ".r")
      doAssert st.project.doc.store.relations == 1, "replacing R restored superseded X records"
      let db = st.recordsFile
      doAssert rows(db, "SELECT count(*) FROM preplot_source") == 6
      doAssert rows(db, "SELECT count(*) FROM preplot_receiver") == 96
      # Updating the mixed copy now only updates S, even when the new file is empty.
      writeFile(mixed, readFile(Land & ".s").splitLines[0] & "\n")
      st.lookAtOriginals()
      doAssert st.settle(st.project.offer)
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert rows(db, "SELECT count(*) FROM preplot_source") == 0,
        "Update did not clear the now-empty accepted S kind"
      doAssert rows(db, "SELECT count(*) FROM preplot_receiver") == 96
      discard st.shutdown()

  block:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.importSurvey(Land & ".r")
      let receiver = st.surveyCopy("land.r")
      let before = readFile(receiver)
      let path = st.recordsFile
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec "UPDATE preplot_receiver SET elevation=-10"
      let mixed = fx.dir / "sources-and-relations.sps"
      writeFile(mixed, readFile(Land & ".s") & readFile(Land & ".x"))
      st.importSurvey(mixed)
      doAssert fileExists(receiver) and readFile(receiver) == before,
        "one S+X file removed the accepted R copy"
      doAssert st.surveyCopy("land.r") == receiver
      doAssert rows(path, "SELECT count(*) FROM preplot_receiver WHERE elevation=-10") == 96
      doAssert rows(path, "SELECT count(*) FROM job_receiver") == 96
      doAssert rows(path, "SELECT count(*) FROM preplot_source") == 6

      let csv = fx.dir / "source-stations.csv"
      writeFile(csv, "kind,line,point,x,y\nS,2001,101,10,20\n")
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: csv, kind: jkCsv, role: crColumn)])
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      let csvCopy = st.surveyCopy(csv.extractFilename)
      let mixedCopy = st.surveyCopy(mixed.extractFilename)
      let headerOnly = fx.dir / "empty.s"
      writeFile(headerOnly, readFile(Land & ".s").splitLines[0] & "\n")
      st.importSurvey(headerOnly)
      doAssert fileExists(mixedCopy), "a header-only S import removed the accepted X copy"
      doAssert st.project.doc.store.sources == 0, "a header-only S import kept old sources"
      doAssert st.project.doc.store.relations == 12, "a header-only S import lost old relations"
      doAssert fileExists(receiver), "a header-only S import removed the accepted R copy"
      doAssert fileExists(csvCopy), "an S import replaced a CSV table"
      doAssert rows(path, "SELECT count(*) FROM preplot_source") == 0

      removeFile(receiver)
      st.importSurvey(Land & ".r")
      doAssert fileExists(st.surveyCopy("land.r")), "the missing copy prevented reimporting R"
      discard st.shutdown()

  for receiverDomain in [false, true]:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.importSurvey(Land & ".x")
      let earlierX = st.surveyCopy("land.x")
      let ext = if receiverDomain: ".ops" else: ".o"
      let directO = fx.dir / ("relations" & ext)
      let cards = readFile(Land & ".x")
      writeFile(directO, if receiverDomain: cards else: cards.replace("\nX", "\nO"))
      st.importSurvey(directO)
      discard st.surveyCopy(directO.extractFilename)
      doAssert fileExists(earlierX), "an O file with extension " & ext & " replaced the X copy"
      discard st.shutdown()

when isMainModule:
  main()
