## A project change while work the user ordered is still writing, in the state,
## headless: Close, Open, New and a dropped project folder are held and asked
## about; Stay changes nothing and the work goes on; going on carries the change
## out once, survey work waited for. With nothing writing there is no question.
## The work is an Output batch's job that runs until it is cancelled, then a
## real survey import held in its copy; the jobs that Clear survey, Backup,
## Import database and Generate a reference start are marked as ordered writing.
##
## Seen to fail, one at a time: without the check in the close arm, "Close was
## not asked about"; without the check in `openProject`, "Open was not asked
## about"; with `ckNewProject` or the drop passing no `leaving`, "New was not
## asked about" and "the drop was not asked about"; with `answer` not setting
## `stopsWork`, "going on did not leave"; with `userWrite` off the keep job,
## "the import is not named".

import std/[options, os, sequtils]
import viewSEG/core/[jobs, join, outputbatch, references, state, surveystore]
import utils/[fixtures, steps, waiting]

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config, job: string; data: seq[string]): AppState =
  ## A window's run in the project `job`, which a start's default project precedes.
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0)
  result.apply Command(kind: ckNewProject, projectPath: job, dataFolders: data)
  doAssert result.settled(result.project.dir == job and result.jobs.active.len == 0),
    "the project was not made"
  result.relaunchOnProjectChange(true)
  result.askBeforeLeaving(true)

proc batch(st: var AppState; out0: string): JobId =
  ## An Output batch that writes until it is cancelled.
  st.jobs.submit(outputBatchSpec(BatchAsk(destRoot: out0)), proc (ctx: JobContext) {.gcsafe.} =
    while true:
      ctx.checkCancelled()
      sleep 1)

proc writes(st: AppState; title: string): bool =
  st.jobs.list.anyIt(it.spec.title == title and it.spec.userWrite)

proc main*() =
  withFixtures fx:
    installSteps()
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let source = fx.surveySps()
    let survey = (s: field / source.s.extractFilename, r: field / source.r.extractFilename,
      x: field / source.x.extractFilename)
    for (src, dst) in [(source.s, survey.s), (source.r, survey.r), (source.x, survey.x)]:
      copyFile(src, dst)

    block nothing_writing:
      var st = start(config, fx.dir / "Quiet", @[field])
      doAssert st.writingWork.len == 0
      st.apply Command(kind: ckCloseProject)
      doAssert not st.leaveAsking and st.relaunchWanted, "asked with nothing writing"
      discard st.shutdown()

    block an_output_batch:
      let job = fx.dir / "Batch"
      var st = start(config, job, @[field])
      let id = st.batch(fx.dir / "out")
      doAssert st.writingWork == @["Write files to out"], $st.writingWork

      proc stays(st: var AppState; id: JobId; what: string) =
        doAssert st.leaveAsking, what & " was not asked about"
        st.answerLeave(goOn = false)
        discard st.drainInbox()
        let info = st.jobs.info(id).get
        doAssert not st.leaveAsking and not st.relaunchWanted and st.projectOpening.len == 0 and
          st.project.dir == job and not info.cancelRequested and
          info.state in {jsQueued, jsRunning}, "Stay changed something after " & what

      st.apply Command(kind: ckCloseProject)
      st.stays(id, "Close")
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Quiet")
      st.stays(id, "Open")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Unmade")
      st.stays(id, "New")
      doAssert not dirExists(fx.dir / "Unmade"), "New made the folder before the answer"
      st.apply Command(kind: ckBrowse, paths: @[fx.dir / "Quiet"], projectDrop: true)
      doAssert st.settled(st.leaveAsking), "the drop was not asked about"
      st.stays(id, "the drop")

      st.apply Command(kind: ckCloseProject)
      st.answerLeave(goOn = true)
      doAssert not st.leaveAsking and st.relaunchWanted, "going on did not leave"
      discard st.shutdown()
      # (the quit cancels the batch: D362)

    block a_survey_import:
      let copying = "copying survey.r into the project"
      var st = start(config, fx.dir / "Import", @[field])
      holdStep(copying)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settled(inStep(copying).len == 1), "the copy did not begin"
      doAssert "Keep the survey in the project" in st.writingWork,
        "the import is not named: " & $st.writingWork
      st.apply Command(kind: ckCloseProject)
      doAssert st.leaveAsking, "Close during an import was not asked about"
      st.answerLeave(goOn = true)
      discard st.drainInbox()
      let waited = not st.relaunchWanted and not st.leaveAsking
      releaseStep(copying)
      doAssert waited, "going on overtook the survey copy"
      doAssert st.settled(st.relaunchWanted), "the change did not follow the survey work"
      doAssert not st.leaveAsking, "asked a second time"
      discard st.shutdown()

    block other_ordered_writes:
      var st = start(config, fx.dir / "Others", @[field])
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settled(st.project.survey == srLoaded and st.jobs.active.len == 0)
      st.apply Command(kind: ckClearSurvey)
      doAssert st.writes("Remove the survey from the project"), "Clear survey"
      doAssert st.writes("Clear survey tables"), "Clear survey's tables"
      doAssert st.settled(st.jobs.active.len == 0)
      st.apply Command(kind: ckBackupDatabase)
      doAssert st.writes("Backup the records database"), "Backup"
      doAssert st.settled(st.jobs.active.len == 0)
      st.apply Command(kind: ckImportDatabase, confirmed: true)
      doAssert st.writes("Import the records database"), "Import"
      doAssert st.settled(st.jobs.active.len == 0)
      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "door", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200, dtMs: 2,
        amplitude: 1))
      doAssert st.writes("Generate a reference"), "Generate"
      doAssert st.settled(st.jobs.active.len == 0)
      discard st.shutdown()

when isMainModule: main()
