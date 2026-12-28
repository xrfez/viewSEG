## Without publishing project job and validation refusals, Create had no answer to read.
## Survey import is ordered and a second survey request is refused while it runs.
## Returning normally after a rejected transaction left its Jobs entry marked done.
## Announcing an already-reported job failure again produced duplicate Messages entries.
## With host-only separators in the relative lookup, the folder of the same name beside
## the project wins over the existing nested data folder.
## When a committed part failed its hash check, the import error left the old map
## visible without telling the user that the survey had been saved. Then the document kept
## its old options, units and files: the reopen rebuilt the committed survey without the
## import's line naming. A list of held files that cannot be read is said, not taken.

import std/[assertions, json, monotimes, options, os, sequtils, strutils]
import viewSEG/core/[filesystem, join, state, surveyunit]
from viewSEG/core/projectjobs import lookPlace
from viewSEG/core/outputbatch import BatchAsk, outputBatchSpec
import viewSEG/core/records/schema
import viewSEG/core/store/db
import viewSEG/remote/tools
import viewSEG/view/joblist
import utils/[faultyfs, fixtures, records, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc latestJob(st: AppState; title: string): JobInfo =
  let found = st.jobs.list.filterIt(it.spec.title == title)
  doAssert found.len > 0, "no job named " & title
  result = found[^1]

proc checkJobLists(st: AppState; job: JobInfo) =
  let rows = jobRows(st.jobs.list, default(array[JobLane, seq[JobId]]), getMonoTime())
  doAssert rows.finished.anyIt(it.id == job.id and it.detail.startsWith("failed") and
    job.error in it.detail), $rows.finished
  let response = parseJson(st.stateReport(Frontend(), """{"parts":["jobs"]}"""))
  let jobs = parseJson(response["content"][0]["text"].getStr)["jobs"]
  doAssert jobs.elems.anyIt(it["id"].getInt == int(job.id) and
    it["state"].getStr == "failed" and it["error"].getStr == job.error), $jobs

proc main*() =
  block newProjectOutcome:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      let occupied = fx.dir / (when defined(windows): "LAND" else: "land")
      let land = fx.dir / "land"
      createDir(occupied)
      writeFile(occupied / "notes.txt", "keep")
      st.apply Command(kind: ckNewProject, projectPath: land, newProjectAttempt: 1)
      doAssert st.settle(st.jobs.active.len == 0)
      let refused = st.newProjectOutcome(1)
      doAssert refused.isSome, "New project had no answer for a non-empty folder"
      doAssert "is not empty: a project is made" in refused.get, refused.get
      doAssert st.log[st.log.len - 1].text == refused.get
      doAssert readFile(occupied / "notes.txt") == "keep"

      let other = fx.dir / "Other"
      createDir(other)
      writeFile(other / "notes.txt", "keep")
      st.apply Command(kind: ckNewProject, origin: coAgent, projectPath: other)
      doAssert st.settle(st.jobs.active.len == 0)
      st.apply Command(kind: ckNewProject, origin: coAgent)
      doAssert st.newProjectOutcome(1) == refused, "an agent replaced the window's answer"

      st.apply Command(kind: ckNewProject, newProjectAttempt: 2)
      doAssert st.newProjectOutcome(2) == some("no folder was named for the project")
      st.apply Command(kind: ckNewProject, projectPath: land, projectName: "bad:name",
        newProjectAttempt: 3)
      doAssert "the project's name cannot be" in st.newProjectOutcome(3).get("")

      let retry = fx.dir / "Retry"
      st.apply Command(kind: ckNewProject, projectPath: retry, newProjectAttempt: 4)
      doAssert st.newProjectOutcome(4).isNone and st.newProjectOutcome(1).isNone,
        "the old refusal survived a new attempt"
      doAssert st.settle(st.project.dir == retry and st.jobs.active.len == 0)
      doAssert st.newProjectOutcome(4) == some(""), "the made project had no success answer"
      doAssert st.newProjectOutcome(1).isNone, "an old draft saw the new draft's answer"
      st.answerLeave(false)
      doAssert st.newProjectOutcome(4) == some(""), "Cancel replaced a finished answer"

      st.apply Command(kind: ckNewProject, projectPath: retry, newProjectAttempt: 5)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert "already" in st.newProjectOutcome(5).get(""), "existing project refusal was lost"

      faultyfs.install()
      defer:
        setFsHook(nil)
        setIoHook(nil)
      let blocked = fx.dir / "Blocked"
      for (attempt, op) in [(6, foOpen), (7, foWrite)]:
        faultyfs.fault(blocked, fkFail, {op})
        st.apply Command(kind: ckNewProject, projectPath: blocked, newProjectAttempt: attempt)
        doAssert st.settle(st.jobs.active.len == 0)
        let reason = st.newProjectOutcome(attempt).get("")
        doAssert reason.len > 0 and st.log[st.log.len - 1].text == reason,
          "the filesystem refusal was not available to the window"
      faultyfs.release(blocked)

      faultyfs.fault(land, fkHang, {foList})
      st.apply Command(kind: ckNewProject, projectPath: land, newProjectAttempt: 8)
      doAssert waitUntil(faultyfs.hung() > 0), "the first creation did not reach the disk"
      st.apply Command(kind: ckNewProject, projectPath: blocked, newProjectAttempt: 9)
      let busy = st.newProjectOutcome(9)
      faultyfs.release(land)
      doAssert "ask again once" in busy.get(""), "a busy Create had no refusal"
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.newProjectOutcome(9) == busy, "the older job replaced a newer answer"

      st.askBeforeLeaving(true)
      var gate: Gate
      defer: gate.open()
      proc holdOutput(ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx)
      discard st.jobs.submit(outputBatchSpec(BatchAsk(destRoot: fx.dir / "out")), holdOutput)
      st.apply Command(kind: ckNewProject, projectPath: blocked, newProjectAttempt: 10)
      doAssert st.leaveAsking and st.newProjectOutcome(10).isNone
      st.answerLeave(false)
      doAssert st.newProjectOutcome(10) == some("Project creation was cancelled."),
        "dismissing the leave confirmation left Create disabled"

      st.apply Command(kind: ckNewProject, projectPath: land / "Nested", dataFolders: @[land],
        newProjectAttempt: 11)
      doAssert "inside its data folder" in st.newProjectOutcome(11).get("")

      gate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      st.relaunchOnProjectChange(true)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Restart", newProjectAttempt: 12)
      doAssert st.settle(st.relaunchWanted)
      doAssert st.newProjectOutcome(12) == some(""), "creation for restart had no success answer"

  block foreignRelativePlace:
    withFixtures fx:
      let job = fx.dir / "Job"
      let nested = fx.dir / "Day1" / "RaW"
      let beside = fx.dir / "RaW"
      for dir in [job, nested, beside]: createDir(dir)
      let place = ProjectPath(path: r"..\Day1\RaW")
      doAssert lookPlace(place, job) == PlaceLook(state: psFound, path: nested),
        "the relative data folder lost to the folder of the same name beside the project"

  withFixtures fx:
    let survey = fx.surveySps()
    let importSurvey = Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
      JoinFile(path: survey.x, kind: jkSps)])
    block queued_import_step:
      # A first import in a project of its own: its database job waits queued behind held work.
      var held = initAppState()
      held.rememberFilesIn(fx.dir / "held-config")
      held.apply Command(kind: ckNewProject, projectPath: fx.dir / "Held")
      doAssert held.settle(held.inProject and held.recordsReady and held.projectOpening.len == 0)
      var gate: Gate
      defer: gate.open()
      discard held.jobs.submit(JobSpec(title: "Hold survey work"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert held.jobs.hold(held.recordsFile)
      held.apply importSurvey
      let queued = held.jobs.active[^1]
      doAssert queued.state == jsQueued and queued.spec.title == "Import the survey"
      let rows = jobRows(held.jobs.list, held.jobs.queues, fs.now())
      doAssert rows.queued.len > 0
      for row in rows.queued:
        doAssert not row.canRemove, "waiting survey import had a trash button: " & row.title
      held.apply Command(kind: ckLoadSurvey, paths: @[fx.dir / "another.x"])
      let refusal = held.log[held.log.len - 1].text
      doAssert refusal == "Survey work is running: try again when it ends",
        "unexpected survey-file refusal: " & refusal
      held.apply Command(kind: ckRemoveJob, job: queued.id, origin: coAgent)
      doAssert held.jobs.info(queued.id).isSome and
        "cannot be removed" in held.log[held.log.len - 1].text,
        "a queued survey import step was removed"
      discard held.jobs.release(held.recordsFile)
      gate.open()
      doAssert held.settle(held.project.survey == srLoaded and
        held.project.surveyHeld and held.jobs.active.len == 0)
      held.shutdown()

    block refusedPublication:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        db.exec """
          CREATE TRIGGER refuse_publication BEFORE UPDATE OF state ON survey_file
          WHEN NEW.state=1 BEGIN SELECT RAISE(ABORT,'test refused survey publication'); END
          """
      st.apply importSurvey
      doAssert st.settle(st.project.survey == srFailed and st.jobs.active.len == 0)
      let failed = st.latestJob("Import the survey")
      doAssert failed.state == jsFailed and "test refused survey publication" in failed.error
      st.checkJobLists(failed)
      var reports = 0
      for entry in st.log:
        if failed.error in entry.text: inc reports
      doAssert reports == 1, "the import failure was reported " & $reports & " times"
      doAssert not st.notices.anyIt(failed.error in it.text)
      doAssert not st.log.toSeq.anyIt("The survey was saved" in it.text)
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        let query = db.prepare("SELECT count(*) FROM survey_file")
        doAssert query.step() and query.columnInt(0) == 0, "refused import left survey files"
        db.exec "DROP TRIGGER refuse_publication"
      st.apply importSurvey
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.latestJob("Import the survey").state == jsDone
      discard st.shutdown()

    block rebuildAfterCommit:
      let job = fx.dir / "Rebuild"
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "rebuild-config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      let receivers = st.survey.findFile(survey.r)
      doAssert receivers >= 0 and st.survey.findFile(survey.x) < 0
      let previous = st.survey.layers[receivers].id
      let path = st.recordsFile
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec """
          CREATE TRIGGER break_rebuild AFTER UPDATE OF state ON survey_file
          WHEN NEW.state=1 AND NEW.name='survey.x'
          BEGIN UPDATE survey_part SET hash=~hash WHERE file=NEW.id; END
          """
      let serial = st.joinReport.serial
      var named = importSurvey
      named.joinOptions = JoinOptions(trailingDigits: true,
        lineNames: @[LineName(name: "L7", line: 7)])
      named.joinUnits = JoinUnits(survey: suFeet, file: suFeet)
      st.apply named
      doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
      let failed = st.latestJob("Import the survey")
      doAssert failed.state == jsFailed and "survey part hash does not match" in failed.error
      doAssert st.project.survey == srLoaded and st.survey.findFile(survey.x) < 0
      doAssert st.survey.layers[st.survey.findFile(survey.r)].id == previous
      # the records are committed: the document takes the import's options, units and files
      doAssert st.project.doc.options.trailingDigits and
        st.project.doc.options.lineNames == named.joinOptions.lineNames,
        "the committed import's line naming was not kept"
      doAssert st.project.doc.units.survey == suFeet and st.project.doc.units.file == suFeet
      let listed = st.project.doc.survey.mapIt(it.original.absolute)
      doAssert survey.s in listed and survey.r in listed and survey.x in listed,
        "the committed files are not the document's: " & $listed
      let messages = st.log.toSeq.filterIt(failed.error in it.text)
      doAssert messages.len == 1, $messages
      let message = messages[0].text
      doAssert "The survey was saved" in message and
        "keeps the previous map visible until you reopen the project" in message and
        message.splitLines.len == 1, message
      block:
        let db = open(path, RecordsAppId, Migrations)
        let query = db.prepare("""
          SELECT count(*) FROM survey_part p JOIN survey_file f ON p.file=f.id
          WHERE f.state=1 AND f.name='survey.x' AND p.kind='x'
          """)
        doAssert query.step() and query.columnInt(0) == 1, "the X part was not committed"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      block:
        let db = open(path, RecordsAppId, Migrations)
        db.exec "DROP TRIGGER break_rebuild"
        db.exec """
          UPDATE survey_part SET hash=~hash
          WHERE file IN (SELECT id FROM survey_file WHERE name='survey.x')
          """
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.survey.findFile(survey.x) >= 0, "reopen did not show the committed X"
      doAssert st.project.doc.options.lineNames == named.joinOptions.lineNames
      discard st.shutdown()

    block unlistedAfterCommit:
      # The rebuild fails because the held files cannot be listed: the document keeps what
      # it had, and the message says the list could not be read.
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "unlisted-config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Unlisted")
      doAssert st.settle(st.inProject and st.recordsReady and st.jobs.active.len == 0)
      st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        db.exec """
          CREATE TRIGGER break_listing AFTER UPDATE OF state ON survey_file
          WHEN NEW.state=1 AND NEW.name='survey.x'
          BEGIN UPDATE survey_file SET kind='unknown' WHERE id=NEW.id; END
          """
      let serial = st.joinReport.serial
      var named = importSurvey
      named.joinOptions = JoinOptions(trailingDigits: true)
      st.apply named
      doAssert st.settle(st.joinReport.serial > serial and st.jobs.active.len == 0)
      doAssert st.latestJob("Import the survey").state == jsFailed
      doAssert st.log.toSeq.anyIt("The survey was saved" in it.text and
        "The project's list of survey files could not be read" in it.text),
        st.log.toSeq.mapIt(it.text).join("\n")
      doAssert not st.project.doc.options.trailingDigits and st.project.doc.survey.len == 1,
        "an unread list was taken as the committed import's"
      discard st.shutdown()

when isMainModule:
  main()
