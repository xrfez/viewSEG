## A failed final flush of an updated survey copy leaves the old copy in place.
## Seen to fail: with `flushFile` unchecked, the test misses the error report; the published
## copy still matches all 365 source bytes.
## A survey copy whose close alone fails is refused: the old copy stays, no temporary
## is left, and the message is the one a full disk's close gives.
## Seen to fail: with the copy's close unchecked (`close` instead of `closeChecked`),
## "a failed close was not refused".
## Returning after posting an Import or Update failure leaves its job marked done.
## Announcing the already-reported job failure again produces two Messages entries.
## With a survey-file load left cancellable, a queued survey import step was removed.
## A second survey request during an import gives the survey-busy refusal.
## Project open sweeps abandoned survey writes. With the open sweep absent,
## "abandoned survey file remains" fails.
## Removing the name, recorded-path, regular-file or directory checks removes protected files.
## Dropping a failed removal's warning leaves the refused backup unreported.
## Dropping reports for failed metadata checks or directory listings leaves the sweep failure unreported.
## With a second restore delayed after reopening and the wait bypassed,
## and the wait taken on `project.surveyJob` alone (cleared when the restore's message
## arrives, while its restore and fill jobs still run), the test failed with
## "updating a survey did not sweep abandoned files" (or "no job named Update the project's
## survey") when each job's end was delayed 150 ms; the wait is now on `surveyBusy`.
## With host-only separators in the relative lookup, the folder of the same name beside
## the project wins over the existing nested data folder.
import std/[atomics, json, monotimes, options, os, sequtils, strutils, times]
when not defined(windows):
  from std/posix import mkfifo
import parseSEG
import viewSEG/core/[filesystem, project, projectnif]
import viewSEG/core/state {.all.}
from viewSEG/core/projectjobs import lookPlace
import viewSEG/remote/tools
import viewSEG/view/joblist
import utils/[faultyfs, fixtures, waiting]

var copyWrites: Atomic[int]

proc failFinalCopyFlush(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path.endsWith(".tmp") and path.contains("survey.s."):
    copyWrites.atomicInc(1)
    if copyWrites.load() == 2:
      raise newException(OSError, "drive gone (simulated)")

when defined(windows):
  const DiskFull = 112'i32 # ERROR_DISK_FULL
else:
  const DiskFull = 28'i32 # ENOSPC, the code a full disk's close reports

proc failCopyClose(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Fails only the close of the survey.s temporary, as a full disk's close.
  if op == foClose and path.endsWith(".tmp") and path.contains("survey.s."):
    raise newOSError(OSErrorCode(DiskFull))

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc waitForSurvey(st: var AppState) =
  doAssert st.settle(not st.surveyBusy), "the survey job did not settle before Update"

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

proc checkSurveySweep(root: string) =
  let job = root / "Sweep"
  let config = root / "sweep-config"
  let copies = job.partOf(SurveyCopies)
  let store = job.partOf(SurveyStoreName)
  createDir(copies)
  let recorded = SurveyCopies & "/recorded.7.old"
  let original = SurveyStoreName & ".29.tmp"
  writeFile(job.documentOf, projectDocument(ProjectDoc(name: "Sweep", survey: @[
    SurveyCopy(copy: recorded, kind: jkSps, original: ProjectPath(path: original))])))
  let blocked = copies / "blocked.18.old"
  let abandoned = [copies / "missing.s.17.old", copies / "survey.r.0.tmp", store & ".19.tmp"]
  let preserved = [job.partOf(recorded), job / "outside.17.old", job.partOf(original),
    store, copies / "notes.old", copies / "17.old", copies / "..17.old", copies / "...17.old",
    copies / "notes.x.old", copies / ".17.old", copies / "notes.017.old", copies / "notes.-1.old",
    copies / "notes.17.txt", copies / "notes.17.old.txt", copies /
        "notes.9999999999999999999999.old",
    store & ".x.tmp", store & ".19.old", store.parentDir / "other.19.tmp",
    store.parentDir / "survey.bin.extra.19.tmp"]
  for path in abandoned: writeFile(path, "abandoned")
  for path in preserved: writeFile(path, "keep")
  writeFile(blocked, "blocked")
  let nested = copies / "folder.17.old"
  createDir(nested)
  let nestedFile = nested / "file.17.old"
  writeFile(nestedFile, "keep")
  when not defined(windows):
    let colon = copies / "drive:name.17.old"
    writeFile(colon, "keep")
    let linkedFile = copies / "link.17.old"
    let pipe = copies / "pipe.17.old"
    createSymlink(preserved[1], linkedFile)
    doAssert mkfifo(pipe.cstring, 0o600) == 0

  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  fault(blocked, fkFail, {foWrite})
  block explicitOpen:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject), "a refused survey cleanup blocked project open"
    for path in abandoned:
      doAssert not fileExists(path), "abandoned survey file remains: " & path.extractFilename
    for path in preserved:
      doAssert fileExists(path) and readFile(path) == "keep",
        "survey cleanup removed a user file: " & path.extractFilename
    doAssert not fileExists(copies / "missing.s"), "the abandoned backup was restored"
    doAssert fileExists(nestedFile), "survey cleanup entered a subfolder"
    when not defined(windows):
      doAssert fileExists(colon), "survey cleanup removed a name with a colon"
      doAssert symlinkExists(linkedFile), "survey cleanup removed a link"
      let pipeThere = try: getFileInfo(pipe, followSymlink = false).isSpecial
                      except OSError: false
      doAssert pipeThere, "survey cleanup removed a pipe"
    doAssert fileExists(blocked), "the refused cleanup did not leave the backup"
    doAssert st.log.anyIt(it.severity == sevWarning and "blocked.18.old" in it.text),
      "the refused survey cleanup was not logged"

  fault(blocked, fkNone)
  block startupOpen:
    writeFile(store & ".23.tmp", "abandoned")
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.openStartupProject(some(job), coWindow, @[])
    doAssert st.settle(st.inProject), "the startup project did not open"
    doAssert not (fileExists(blocked) or fileExists(store & ".23.tmp")),
      "startup did not sweep abandoned survey files"

  let unreadable = copies / "unreadable.24.old"
  writeFile(unreadable, "abandoned")
  fault(unreadable, fkFail, {foStat})
  block metadataFailure:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.log.anyIt(it.severity == sevWarning and "unreadable.24.old" in it.text),
      "the failed survey metadata check was not reported in Messages"

  fault(unreadable, fkNone)
  let unlisted = copies / "unlisted.25.old"
  writeFile(unlisted, "abandoned")
  fault(copies, fkFail, {foList})
  block listingFailure:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.log.anyIt(it.severity == sevWarning and "survey files in " & copies in it.text),
      "the failed survey directory listing was not reported in Messages"
  fault(copies, fkNone)

  fault(job.partOf(SurveyFolder), fkFail, {foStat})
  block surveyFolderMetadataFailure:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.log.anyIt(it.severity == sevWarning and "survey folder " &
      job.partOf(SurveyFolder) in it.text), "the survey folder metadata failure was not reported"
  fault(job.partOf(SurveyFolder), fkNone)

  fault(copies, fkFail, {foStat})
  block copiesFolderMetadataFailure:
    var st = initAppState()
    defer: discard st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.log.anyIt(it.severity == sevWarning and "survey files folder " &
      copies in it.text), "the survey copies folder metadata failure was not reported"
  fault(copies, fkNone)

  when not defined(windows):
    let outsideSurvey = root / "Outside survey"
    createDir(outsideSurvey / "files")
    let outsideStore = outsideSurvey / "survey.bin.17.tmp"
    let outsideCopy = outsideSurvey / "files" / "file.s.17.old"
    writeFile(outsideStore, "keep")
    writeFile(outsideCopy, "keep")
    for part in [SurveyFolder, SurveyCopies]:
      let linkedJob = root / ("Linked " & part.extractFilename)
      let link = linkedJob.partOf(part)
      createDir(link.parentDir)
      writeFile(linkedJob.documentOf, projectDocument(ProjectDoc(name: "Linked sweep")))
      createSymlink((if part == SurveyFolder: outsideSurvey else: outsideSurvey / "files"), link)
      var st = initAppState()
      defer: discard st.shutdown()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckOpenProject, projectPath: linkedJob)
      doAssert st.settle(st.inProject)
      doAssert fileExists(outsideStore) and fileExists(outsideCopy),
        "survey cleanup followed a directory link: " & part

## Checks project open's abandoned survey-file sweep and failed copy-flush reporting.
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

  withFixtures sweep:
    checkSurveySweep(sweep.dir)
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
    let store = job.partOf(SurveyStoreName)
    let keepBackup = job.partOf(SurveyCopies) / "keep.s.101.old"
    let keepTemp = store & ".101.tmp"
    writeFile(keepBackup, "abandoned")
    writeFile(keepTemp, "abandoned")
    st.apply importSurvey
    doAssert st.settle(st.project.survey == srLoaded and st.project.doc.hasStore and
      not st.project.doc.hasImport and st.jobs.active.len == 0)
    doAssert not (fileExists(keepBackup) or fileExists(keepTemp)),
      "keeping a survey did not sweep abandoned files"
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
    again.waitForSurvey()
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
    let updateBackup = job.partOf(SurveyCopies) / "update.s.102.old"
    let updateTemp = store & ".102.tmp"
    writeFile(updateBackup, "abandoned")
    writeFile(updateTemp, "abandoned")
    again.waitForSurvey()
    copyWrites.store(0)
    setFsHook(failFinalCopyFlush)
    again.apply Command(kind: ckUpdateSurvey)
    let ended = again.settle(again.jobs.active.len == 0)
    setFsHook(nil)
    doAssert ended, "the update job did not end"
    doAssert not (fileExists(updateBackup) or fileExists(updateTemp)),
      "updating a survey did not sweep abandoned files"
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

    block close_fails_alone:
      ## Only the close fails. Writes and the flush succeed; the copy is refused.
      var third = initAppState()
      third.rememberFilesIn(config)
      third.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert third.settle(third.inProject and third.project.survey == srLoaded and
        third.project.offer)
      third.waitForSurvey()
      setFsHook(failCopyClose)
      third.apply Command(kind: ckUpdateSurvey)
      let ended = third.settle(third.jobs.active.len == 0)
      setFsHook(nil)
      doAssert ended, "the close-failed update did not end"
      let failedClose = third.latestJob("Update the project's survey")
      let cause = osErrorMsg(OSErrorCode(DiskFull)).splitLines[0]
      doAssert failedClose.state == jsFailed, "a failed close was not refused"
      doAssert failedClose.error.startsWith("the disk did not take ") and
        failedClose.error.endsWith(": " & cause) and "survey.s." in failedClose.error,
        "close message is not a full disk's: " & failedClose.error
      var closeReports = 0
      for entry in third.log:
        if entry.severity == sevError and entry.source == "project" and
            failedClose.error in entry.text:
          inc closeReports
      doAssert closeReports == 1, "the full-disk close was reported " & $closeReports & " times"
      doAssert readFile(copyPath) == before, "a failed close replaced the old copy"
      for f in walkFiles(job / "survey" / "files" / "*.tmp"):
        doAssert false, "a temporary file is left: " & f
      third.shutdown()

when isMainModule: main()
