## Survey import is ordered and a second survey request is refused while it runs.
## Returning normally after a rejected transaction left its Jobs entry marked done.
## Announcing an already-reported job failure again produced duplicate Messages entries.
## With host-only separators in the relative lookup, the folder of the same name beside
## the project wins over the existing nested data folder.
import std/[json, monotimes, options, os, sequtils, strutils]
import viewSEG/core/[filesystem, state]
from viewSEG/core/projectjobs import lookPlace
import viewSEG/core/records/schema
import viewSEG/core/store/db
import viewSEG/remote/tools
import viewSEG/view/joblist
import utils/[fixtures, records, waiting]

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
        not held.project.doc.hasImport and held.jobs.active.len == 0)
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
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        let query = db.prepare("SELECT count(*) FROM survey_file")
        doAssert query.step() and query.columnInt(0) == 0, "refused import left survey files"
        db.exec "DROP TRIGGER refuse_publication"
      st.apply importSurvey
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      doAssert st.latestJob("Import the survey").state == jsDone
      discard st.shutdown()

when isMainModule:
  main()
