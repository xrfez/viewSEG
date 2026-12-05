## A failed final flush of an updated survey copy leaves the old copy in place.
## Seen to fail: with `flushFile` unchecked, the test misses the error report; the published
## copy still matches all 365 source bytes.
## Returning after posting an Import or Update failure leaves its job marked done.
## Announcing the already-reported job failure again produces two Messages entries.
## With a survey-file load left cancellable, a queued survey import step was removed.
## A second survey request during an import gives the survey-busy refusal.
import std/[atomics, json, monotimes, options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[filesystem, state]
import viewSEG/remote/tools
import viewSEG/view/joblist
import utils/[faultyfs, fixtures, waiting]

var copyWrites: Atomic[int]

proc failFinalCopyFlush(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path.endsWith(".tmp") and path.contains("survey.s."):
    copyWrites.atomicInc(1)
    if copyWrites.load() == 2:
      raise newException(OSError, "drive gone (simulated)")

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
  ## Checks that a failed final flush is reported and leaves the old survey copy intact.
  withFixtures fx:
    let survey = fx.surveySps()
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    let importSurvey = Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
      JoinFile(path: survey.x, kind: jkSps)])
    block queued_import_step:
      # A first import in a project of its own: its read waits queued behind held work.
      var held = initAppState()
      held.rememberFilesIn(fx.dir / "held-config")
      held.apply Command(kind: ckNewProject, projectPath: fx.dir / "Held")
      doAssert held.settle(held.inProject and held.projectOpening.len == 0)
      var gate: Gate
      defer: gate.open()
      discard held.jobs.submit(JobSpec(title: "Hold survey work"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      held.apply importSurvey
      let queued = held.jobs.active[^1]
      doAssert queued.state == jsQueued and queued.spec.title.startsWith("Load ")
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
      gate.open()
      doAssert held.settle(held.project.survey == srLoaded and held.project.doc.hasStore and
        not held.project.doc.hasImport and held.jobs.active.len == 0)
      held.shutdown()
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    let copyPath = job / "survey" / "files" / "survey.s"
    install()
    fault(copyPath & ".", fkFail, {foWrite})
    st.apply importSurvey
    doAssert st.settle(st.project.survey == srFailed and st.jobs.active.len == 0)
    let failedImport = st.latestJob("Keep the survey in the project")
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
    st.apply importSurvey
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.hasStore and
      not st.project.doc.hasImport and st.jobs.active.len == 0)
    doAssert st.latestJob("Keep the survey in the project").state == jsDone
    let before = readFile(copyPath)

    var sf = readSps(survey.s)
    var point = sf.points[^1]
    point.point += 1
    point.pointName = ""
    point.easting += 50
    sf.points.add point
    sf.order.setLen 0
    sleep 20
    doAssert writeSps(sf, survey.s).len == 0

    st.shutdown()
    var again = initAppState()
    again.rememberFilesIn(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.project.survey == srLoaded and
      again.project.offer)
    install()
    fault(copyPath & ".", fkFail, {foWrite})
    again.apply Command(kind: ckUpdateSurvey)
    doAssert again.settle(again.project.surveyNote.len > 0 and again.jobs.active.len == 0)
    let failedUpdate = again.latestJob("Update the project's survey")
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
    doAssert failedImport.state == jsFailed and failedUpdate.state == jsFailed,
      "survey Import ended " & $failedImport.state & "; survey Update ended " &
      $failedUpdate.state
    doAssert failedImport.error.len > 0 and failedUpdate.error.len > 0
    again.checkJobLists(failedUpdate)
    again.shutdown()

    again = initAppState()
    again.rememberFilesIn(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.settle(again.inProject and again.project.survey == srLoaded and
      again.project.offer)
    copyWrites.store(0)
    setFsHook(failFinalCopyFlush)
    again.apply Command(kind: ckUpdateSurvey)
    let ended = again.settle(again.jobs.active.len == 0)
    setFsHook(nil)
    doAssert ended, "the update job did not end"
    var copyErrorReports = 0
    var projectReported = false
    for entry in again.log:
      if entry.severity == sevError and "drive gone (simulated)" in entry.text:
        inc copyErrorReports
        if entry.source == "project": projectReported = true
    doAssert copyErrorReports == 1,
      "the copy error was reported " & $copyErrorReports & " times"
    doAssert projectReported, "Messages lost the project's copy error"
    doAssert not again.notices.anyIt("drive gone (simulated)" in it.text),
      "a duplicate copy error was shown as a notice"
    doAssert readFile(copyPath) == before, "the short copy replaced the old one"
    for f in walkFiles(job / "survey" / "files" / "*.tmp"):
      doAssert false, "a temporary file is left: " & f
    again.shutdown()

when isMainModule: main()
