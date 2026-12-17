## A project closed and opened again at once is not found held by the close that has not been
## carried out yet: the lock is let go on a job (a close on a share may wait), so a program that
## opens the project lets a release still waiting go itself. Without that, the second open is
## refused ("another program has it open", its own owner's note).
##
## The first program's lane is held by a job that waits for a gate, so its release of the lock
## is queued and cannot run; a second program (its own jobs) opens the project then.
##
## Seen to fail: with the open not letting a staged release go (`letGo` in `openProjectWork`
## left out), the second program's open is refused.
## With a Windows last folder joined as written, Linux misses the nested folder. With
## the stored spelling ignored when remembering it again, the reopen rewrites that path.
##
## A reopened project whose records database holds no survey file starts no survey job and
## says nothing of one: no "Load the project's survey" in Jobs, no notice, no Messages line,
## and the map stays empty. Seen to fail: with the open restoring unasked (the open's
## `askHeldSurvey` replaced by `restoreSurvey(layers = true)`), the job is listed and its
## "is done." notice is said. With the question left out of `surveyBusy`, survey work does
## not wait for it; with the answer's file count not checked, an empty answer starts the job.
##
## An older project's survey entry that its records database lacks stays in the document,
## unchanged and unread, through a reopen's restore, an import and the save. Seen to fail:
## with the restore's held files written over the document's listing, the reopen dropped it.
## With the copy-name writer and the old project state report, the document named copies
## and the listing did not show the original as "not imported on this computer".
##
## Without the held check a partially held survey also showed the notice.
## Without the file count check even a blank project showed one.
## Counting the listing as a survey left the receiver at X 0 after a move to 7100.
## Without waiting for the database answer a saved move ran ahead of the join.
## Without draining the queue on an empty answer it stayed at the header position.
## Quick; headless.

import std/[assertions, importutils, json, os, sequtils, strutils]
import viewSEG/core/[appstate, jobs, join, project, projectnif, state, stationmoves]
import parseSEG
import viewSEG/core/app/surveystate
from viewSEG/core/inbox import Msg, MsgKind
from viewSEG/core/state {.all.} import takeRecords
import viewSEG/core/records/storeprotocol
from viewSEG/core/flows/files import surveyBusy
from viewSEG/remote/tools import Frontend, stateReport
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond))

var gate: Gate

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc main*() =
  block foreignLastFolder:
    withFixtures fx:
      let job = fx.dir / "Remembered"
      let data = fx.dir / "data"
      let nested = data / "Day1" / "raw"
      let config = fx.dir / "config"
      createDir(nested)
      var st = start(config)
      st.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[data]))
      doAssert st.settle(st.inProject)
      st.shutdown()
      var problems: seq[string] = @[]
      var doc = readProject(readFile(documentOf(job)), "Remembered", problems)
      doAssert problems.len == 0, $problems
      doc.lastFolder = r"0|Day1\raw"
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      defer: st.shutdown()
      st.apply(Command(kind: ckOpenProject, projectPath: job))
      doAssert st.settle(st.inProject and st.fileList.folder.len > 0 and not st.fileList.scanning)
      doAssert st.fileList.folder == nested, "reopen missed the remembered nested data folder"
      doAssert st.project.doc.lastFolder == doc.lastFolder,
        "reopen rewrote the remembered folder's spelling"

  block surveyless:
    withFixtures fx:
      let job = fx.dir / "Plain"
      let config = fx.dir / "config"
      var st = start(config)
      st.apply(Command(kind: ckNewProject, projectPath: job))
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.shutdown()
      st = start(config)
      defer: st.shutdown()
      st.apply(Command(kind: ckOpenProject, projectPath: job))
      doAssert st.settle(st.inProject and not st.surveyBusy and st.jobs.active.len == 0),
        "the reopen did not settle"
      const title = "Load the project's survey"
      doAssert st.jobs.list.allIt(it.spec.title != title), "a survey-less reopen made a job"
      doAssert "is not on this computer" notin st.stateReport(Frontend(),
          """{"parts":["project"]}"""),
        "notice without originals"
      doAssert st.notices.allIt(title notin it.text), "a survey-less reopen said a notice"
      doAssert st.log.toSeq.allIt(title notin it.text), "a survey-less reopen said a message"
      doAssert st.project.survey == srNone and st.survey.layers.len == 0
      # While the question is out, survey work waits for it (an import); a close, an open
      # and the quit do not (tests/tleaveheld.nim).
      block asking:
        privateAccess(AppState)
        st.survey.askedHeld(RequestId(1_000_000))
        doAssert st.surveyBusy, "survey work did not wait for the question"
        st.takeRecords(Msg(kind: mkRecordsPage, recAnswer: Answer(store: st.recordsStore,
          kind: akOk, request: RequestId(1_000_000))))
        doAssert not st.surveyBusy and st.jobs.active.len == 0, "an empty answer started work"

  block oldListing:
    # An older project's document names survey files its records database lacks: old.s,
    # never imported here, and land.r. The reopen's restore (the database holds land.s) and
    # an import keep old.s after the held files, unchanged, its original not looked at; the
    # import of land.r lists it once; the save keeps old.s. A project whose database holds
    # nothing keeps them through an import too; Clear survey takes them away.
    withFixtures fx:
      let land = currentSourcePath().parentDir.parentDir / "samples" / "land"
      let config = fx.dir / "config"
      let field = fx.dir / "field"
      createDir(field)
      let old = SurveyEntry(kind: jkSps,
        original: ProjectPath(path: "../field/old.s", absolute: field / "old.s"), size: 123,
        quick: 7, full: 9)
      let oldR = SurveyEntry(kind: jkSps,
        original: ProjectPath(absolute: land / "land.r"), size: 5)
      proc imported(st: var AppState; name: string; files: int): bool =
        st.apply Command(kind: ckJoin, joinFile: NoSession,
          joinFiles: @[JoinFile(path: land / name, kind: jkSps)])
        st.settle(st.project.doc.survey.len == files and not st.surveyBusy and
          st.jobs.active.len == 0)
      proc reopenWithOld(job: string; held: bool): AppState =
        var st = start(config)
        st.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[field]))
        doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        if held: doAssert st.imported("land.s", 1), "land.s was not imported"
        st.shutdown()
        var problems: seq[string] = @[]
        var doc = readProject(readFile(documentOf(job)), "Old", problems)
        doAssert problems.len == 0, $problems
        doc.unheld.add @[old, oldR]
        let legacy = projectDocument(doc).replace(
          "(quick \"0000000000000007\")",
          "(copy \"survey/files/old.s\") (quick \"0000000000000007\")").replace(
          "(size 5) (modified 0 0)", "(copy \"survey/files/land.r\") (size 5) (modified 0 0)")
        doAssert legacy.count("(copy ") == 2, "the fixture must use old copy names"
        let copies = [job / "survey" / "files" / "old.s", job / "survey" / "files" / "land.r"]
        createDir(copies[0].parentDir)
        for copy in copies: copyFile(land / "land.r", copy)
        let store = job / "survey" / "survey.bin"
        let made = job / "survey" / "made" / "land.o"
        createDir(made.parentDir)
        writeFile(store, "an older binary survey")
        writeFile(made, "an older generated relation")
        writeFile(documentOf(job), legacy)
        result = start(config)
        result.apply(Command(kind: ckOpenProject, projectPath: job))
        doAssert result.settle(result.inProject and not result.surveyBusy and
          result.jobs.active.len == 0), "the reopen did not settle"
        doAssert readFile(store) == "an older binary survey" and
          readFile(made) == "an older generated relation", "reopen changed the legacy survey folder"
        for copy in copies:
          doAssert readFile(copy) == readFile(land / "land.r"),
            "reopen changed a legacy survey copy"
        let report = parseJson(result.stateReport(Frontend(), """{"parts":["project"]}"""))
        let survey = parseJson(report["content"][0]["text"].getStr)["project"]["survey"]
        doAssert ("is not on this computer" in $survey) == (not held),
          "notice disagrees with held survey"
        doAssert survey.hasKey("unheld") and survey["unheld"].len == 2 and
          survey["unheld"][0]["state"].getStr == "not imported on this computer" and
          survey["unheld"][0]["original"].getStr == old.original.absolute and
          survey["files"].len == ord(held),
          "the project report did not list the legacy survey as not imported"
      block held:
        let job = fx.dir / "Old"
        var st = reopenWithOld(job, held = true)
        doAssert st.project.survey == srLoaded
        doAssert st.project.doc.survey.mapIt(it.original.displayName) ==
          @["land.s"], "the reopen counted files the database lacks"
        doAssert st.project.doc.unheld == @[old, oldR], "the reopen dropped the lacking entries"
        doAssert st.project.originals.len == 1, "a lacking file's original was looked at"
        doAssert st.imported("land.r", 2), "land.r was not imported once: " &
          $st.project.doc.survey.mapIt(it.original.displayName)
        doAssert st.project.doc.unheld == @[old], "the import changed the lacking file's entry"
        st.shutdown()
        var problems: seq[string] = @[]
        let saved = readFile(documentOf(job))
        doAssert "(copy " notin saved and "survey/files/" notin saved,
          "the saved document still names survey copies"
        let doc = readProject(saved, "Old", problems)
        doAssert doc.survey.len == 0 and doc.unheld.len == 3 and doc.unheld[^1] == old,
          "the save dropped or changed the file its database lacks"
      block empty:
        let job = fx.dir / "OldEmpty"
        let record = fx.stationsSegd()
        var st = reopenWithOld(job, held = false)
        defer: st.shutdown()
        doAssert not st.project.surveyHeld and st.survey.layers.len == 0 and
          st.project.doc.store == StoreInfo(), "the old survey was read into the database"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        var moves = StationMoves()
        moves.add StationMove(station: StationKey(line: RcvLine + 1, point: FirstRcvPoint),
          x: 7100, y: OriginY)
        st.setStationMoves(moves, coWindow)
        doAssert st.stationMoves.len == 1
        doAssert st.settle(st.sessions[0].file.index.keys[13].rcvX == 7100),
          "a listed survey blocked the move to X 7100"
        doAssert not st.crsLocked and not st.surveyInEffect
        st.shutdown()
        st = start(config)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.stationMoves.len == 1 and not st.surveyBusy)
        # Hold the answer across file open, independently of the records thread's timing.
        block waiting:
          privateAccess(AppState)
          let request = RequestId(1_000_001)
          st.survey.askedHeld(request)
          defer:
            st.takeRecords(Msg(kind: mkRecordsPage, recAnswer: Answer(kind: akOk,
              request: request, store: st.recordsStore)))
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
          doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
            st.jobs.active.len == 0)
          doAssert st.sessions[0].file.index.keys[13].rcvX == 0, "move ran ahead of the answer"
        doAssert st.settle(st.jobs.active.len == 0 and not st.jobs.finishPending and
            not st.surveyBusy)
        doAssert st.sessions[0].file.index.keys[13].rcvX == 7100,
          "empty answer stranded the saved move"
        doAssert st.imported("land.s", 1) and st.project.doc.unheld == @[old, oldR],
          "the import into an empty database lost the entries it lacks"
        st.apply Command(kind: ckClearSurvey)
        doAssert st.settle(not st.project.surveyHeld and st.project.doc.unheld.len == 0 and
          not st.surveyBusy and st.jobs.active.len == 0), "Clear survey left the listing"
        doAssert st.imported("land.s", 1), "Clear survey left the lacking files to come back"

  withFixtures fx:
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    let other = fx.dir / "config2"
    createDir(other)
    var first = start(config)
    first.apply Command(kind: ckNewProject, projectPath: job)
    doAssert first.settle(first.inProject)
    discard first.settle(first.jobs.active.len == 0)
    # the lane is busy: the release the close queues cannot run
    gate.close()
    discard first.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive,
      cancellable: false), proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}: gate.waitAt(ctx))
    first.apply Command(kind: ckCloseProject)
    doAssert not first.inProject
    var second = start(other)
    second.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert second.settle(second.inProject), "the project did not open"
    gate.open()
    second.apply Command(kind: ckCloseProject)
    discard second.settle(not second.inProject and second.jobs.active.len == 0)
    discard first.settle(first.jobs.active.len == 0)
    discard second.shutdown()
    discard first.shutdown()
    echo "tprojectreopen: ok"

when isMainModule: main()
