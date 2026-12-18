## A project change while work the user ordered is still writing, in the state,
## headless: Close, Open, New and a dropped project folder are held and asked
## about; Stay changes nothing and the work goes on; going on carries the change
## out once, survey work waited for. With nothing writing there is no question.
## The work is an Output batch's job that runs until it is cancelled, then a
## real survey import held at its database write; the jobs that Clear survey, Backup,
## Import database and Generate a reference start are marked as ordered writing.
##
## Seen to fail, one at a time: without the check in the close arm, "Close was
## not asked about"; without the check in `openProject`, "Open was not asked
## about"; with `ckNewProject` or the drop passing no `leaving`, "New was not
## asked about" and "the drop was not asked about"; with `answer` not setting
## `stopsWork`, "going on did not leave"; with `userWrite` off the keep job,
## "the import is not named". Waiting for a copy missed the database write.
## Returning early for an agent's Close of the default project failed with
## "the default project's Close from agent control did not log a message".
##
## A shot-log import's merge is that writing work, named as the import of the
## log, so Quit (the list Close, Open and New ask from) asks while it runs; the
## compare, which writes nothing, does not. The steps are held at the phase the
## ask names. Seen to fail: with `userWrite` off the merge job, "Quit did not
## ask about the import: @[]".

import std/[options, os, sequtils, strutils]
import viewSEG/core/[jobs, join, outputbatch, references, state]
import viewSEG/core/app/shotimport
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

const
  ComparePhase = "comparing the shot log with the shot table"
  MergePhase = "merging the shot log into the shot table"
  LogText = "gpstb,note\n1300000001000000,alpha\n"

proc acceptImport(st: var AppState; path: string): string =
  ## A menu import of `path`, accepted at its column map. The log's name.
  writeFile(path, LogText)
  st.apply Command(kind: ckImportShotLog, logPath: path, logShowMap: true)
  doAssert st.settled(st.shotImportMapping.open and st.jobs.active.len == 0),
    "the column map was not shown"
  let offer = st.shotImportMapping
  st.apply Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review,
    logMap: offer.map)
  offer.name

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

    block the_default_project_is_not_asked_about:
      # Close in the default project changes nothing, so it is neither held nor refused
      # while work writes. Seen to fail with the leave question put before that check
      # (`d.leaves and` dropped in `closeProject`): "the default project's Close from a
      # window was asked about".
      var st = initAppState()
      st.rememberFilesIn(config)
      st.keepDefaultProjectIn(config)
      st.openDefaultProject()
      doAssert st.settled(st.inProject and st.jobs.active.len == 0)
      st.askBeforeLeaving(true)
      discard st.batch(fx.dir / "out")
      doAssert st.writingWork.len == 1, $st.writingWork
      for origin in [coWindow, coAgent]:
        let serial = st.log.nextSerial
        st.apply Command(kind: ckCloseProject, origin: origin)
        doAssert st.log.nextSerial > serial,
          "the default project's Close from " & $origin & " did not log a message"
        var said = ""
        for entry in st.log.since(serial): said = entry.text
        doAssert not st.leaveAsking and said.startsWith("The default project stays open"),
          "the default project's Close from " & $origin & " was asked about: " & said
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
      const storing = "Storing the survey"
      var st = start(config, fx.dir / "Import", @[field])
      holdStep(storing)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settled(inStep(storing).len == 1), "the database write did not begin"
      doAssert "Import the survey" in st.writingWork,
        "the import is not named: " & $st.writingWork
      st.apply Command(kind: ckCloseProject)
      doAssert st.leaveAsking, "Close during an import was not asked about"
      st.answerLeave(goOn = true)
      discard st.drainInbox()
      let waited = not st.relaunchWanted and not st.leaveAsking
      releaseStep(storing)
      doAssert waited, "going on overtook the survey write"
      doAssert st.settled(st.relaunchWanted), "the change did not follow the survey work"
      doAssert not st.leaveAsking, "asked a second time"
      discard st.shutdown()

    block no_records_home_generate_writes_nothing:
      # Seen to fail: without the leave's empty-home check the archive is `references`
      # beside the working directory, and the Generate writes there. The Generate is refused
      # by `refsWritable` (reads/survey.nim) only while the archive in force is empty.
      let home = getCurrentDir()
      let cwd = fx.dir / "NoHomeCwd"
      createDir(cwd)
      setCurrentDir(cwd)
      var st = initAppState()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "NoHome", dataFolders: @[field])
      doAssert st.settled(st.project.dir == fx.dir / "NoHome" and st.jobs.active.len == 0),
        "the project was not made"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settled(st.project.dir.len == 0 and st.jobs.active.len == 0),
        "Close did not leave the project"
      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "door", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200, dtMs: 2,
        amplitude: 1))
      doAssert not st.writes("Generate a reference"), "a Generate with no archive was submitted"
      doAssert st.settled(st.jobs.active.len == 0)
      var entries = 0
      for _ in walkDir(cwd): inc entries
      doAssert entries == 0, "a Generate after a test-only Close wrote to the working directory"
      discard st.shutdown()
      setCurrentDir(home)

    block other_ordered_writes:
      var st = start(config, fx.dir / "Others", @[field])
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settled(st.project.survey == srLoaded and st.jobs.active.len == 0)
      st.apply Command(kind: ckClearSurvey)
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

    block a_compare_does_not_ask:
      holdStep(ComparePhase)
      var st = start(config, fx.dir / "CompareLog", @[field])
      doAssert st.settled(st.recordsStatus.state == ssReady), "no records database"
      discard st.acceptImport(fx.dir / "compare-log.csv")
      doAssert st.settled(inStep(ComparePhase).len == 1), "the compare did not run"
      doAssert st.writingWork.len == 0, "Quit asked during a compare: " & $st.writingWork
      st.apply Command(kind: ckCloseProject)
      doAssert not st.leaveAsking and st.relaunchWanted, "Close asked during a compare"
      releaseStep(ComparePhase)
      discard st.shutdown()

    block a_merge_asks:
      holdStep(MergePhase)
      let job = fx.dir / "MergeLog"
      var st = start(config, job, @[field])
      doAssert st.settled(st.recordsStatus.state == ssReady), "no records database"
      let named = "the import of " & st.acceptImport(fx.dir / "merge-log.csv")
      doAssert st.settled(inStep(MergePhase).len == 1), "the merge did not run"
      doAssert st.writingWork == @[named],
        "Quit did not ask about the import: " & $st.writingWork

      proc stays(st: var AppState; what: string) =
        doAssert st.leaveAsking, what & " was not asked about"
        doAssert named in st.writingWork, what & " did not name the import: " & $st.writingWork
        st.answerLeave(goOn = false)
        discard st.drainInbox()
        doAssert not st.leaveAsking and not st.relaunchWanted and st.project.dir == job and
          inStep(MergePhase).len == 1, "Stay changed something after " & what

      st.apply Command(kind: ckCloseProject)
      st.stays("Close")
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Quiet")
      st.stays("Open")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "UnmadeLog")
      st.stays("New")
      doAssert not dirExists(fx.dir / "UnmadeLog"), "New made the folder before the answer"
      st.apply Command(kind: ckCloseProject, origin: coAgent)
      let said = st.log[st.log.len - 1].text
      doAssert strutils.find(said, named) >= 0 and strutils.find(said, "cancel job") >= 0 and
        not st.leaveAsking and st.project.dir == job,
        "an agent's close was not refused: " & said
      releaseStep(MergePhase)
      discard st.shutdown()

when isMainModule: main()
