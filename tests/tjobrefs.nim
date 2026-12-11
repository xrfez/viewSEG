## A Vibrator folder listing (the window's and an agent run's), a Vibrator QC run, a
## shot-log import and the table it shows for this run only each fill a sink, or read a
## staged file, that a window or the state names too. The work reaches that object through
## its address and holds no `ref` of it (a `ref` would be counted on the job's thread and on
## the UI thread at once), and its submitter pins it (`holdRef`) until the work is back.
## Each test holds the job (at its phase, or queued behind a job of the test held at its
## phase), lets the owner drop its own reference as a user does (a new listing or run, Clear
## shot log, the import taken, a project opened), and sees the object still held for that
## job: the test's own copy is not unique. Once the job is taken, the copy is unique again.
##
## A plain build cannot see a write into freed memory. Built with -d:useMalloc
## (AddressSanitizer), the test lets go of its own copy before the job goes on, so a missing
## pin is a use after free the sanitizer reports when the job still writes or reads.
##
## Seen to fail, each removed alone (plain build): `submitJudge`'s `holdRef`, `qc_replaced`
## ("the state did not hold the first QC run's sink while it ran"); `runVibrator`'s,
## `agent_listing_replaced` ("... the stopped listing's sink ..."); `importShotLogCmd`'s,
## `import_cleared` ("... the cleared import's sink ..."); `tookShotImport`'s pin of the
## import's sink, `session_staged_held` ("... the staged file ..."), and of the table's sink,
## `session_left` ("... the table's sink ..."); `sessionTableWork` writing through the
## sink's `ref` (the address taken inside the closure), `work_holds_no_ref` ("the table job
## holds its sink"). Under AddressSanitizer, the QC run's and the staged file's pins removed
## give a heap-use-after-free on the job's thread (`finish` and `sessionTableWork`); the
## others end in the same assertion, since a cancelled listing or import, and a table job
## taken off the queue, write nothing.
## The window's own listing (`submitList`) needs a display; `list_replaced` runs the same
## submit and pin.

import std/[atomics, importutils, monotimes, os, times]
import viewSEG/core/[command, jobs, project, reportrun, shotlog, shotlogjobs, state, vibfolderconf,
  vibfolderjobs, vibfolderqc, vibprofile]
import viewSEG/core/app/[reportruns, shottable]
import viewSEG/core/records/jobqueries
import utils/waiting

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

var
  gate: Gate
  arm: Atomic[bool]
  seen: Atomic[int]

proc holdPhase(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if back or phase.len == 0 or not arm.load: return
  arm.store(false)
  seen.store(seen.load + 1)
  let deadline = getMonoTime() + initDuration(seconds = 30)
  while not gate.isOpen and getMonoTime() < deadline:
    sleep 1

proc ended(jobs: Jobs; id: JobId): bool =
  let info = jobs.info(id)
  info.isSome and info.get.state in {jsDone, jsFailed, jsCancelled}

proc holdWork(): JobWork =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase("hold")

proc armHook() =
  gate.close()
  seen.store(0)
  arm.store(true)
  setJobHook(holdPhase)

proc holdLane(jobs: Jobs) =
  ## Holds the background lane with a job of the test: what is queued behind it waits.
  armHook()
  discard jobs.submit(JobSpec(title: "hold", lane: jlBackground), holdWork())
  doAssert waitUntil(seen.load == 1), "the background lane was not held"

proc openState(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

template letGo(copy: untyped) =
  ## Under AddressSanitizer the test's own copy goes before the job goes on.
  when defined(useMalloc): copy = nil

template unique(copy: untyped): bool =
  ## Whether the test's copy is the last reference; always so once it has let go.
  copy.isNil or isUniqueRef(copy)

template finish(st: var AppState) =
  gate.open()
  setJobHook(nil)
  discard st.shutdown()

proc stageSession(st: var AppState; staged: var ShotLogSink; table: var ShotTableSink) =
  ## Imports the sample with no project and takes its end while the background lane is
  ## held: the table for this run only is then queued behind it. `staged` (the import's
  ## sink, which holds the staged file the table job reads) and `table` (what that job
  ## fills) are the test's own copies; the state has dropped its import entry.
  privateAccess(AppState)
  privateAccess(typeof(st.shotWork[0]))
  privateAccess(ShotTable)
  st.apply Command(kind: ckImportShotLog, logPath: Sample)
  doAssert st.shotWork.len == 1, "the import was not submitted"
  let read = st.shotWork[0].job
  staged = st.shotWork[0].sink
  doAssert waitUntil(st.jobs.ended(read)), "the import did not end"
  st.jobs.holdLane()
  doAssert waitUntil((discard st.drainInbox(); st.shotWork.len == 0)),
    "the import's end was not taken"
  table = st.shotTable.sink
  doAssert table != nil and st.jobs.info(st.shotTable.job).get.state == jsQueued,
    "no table for this run only waits behind the held lane"

proc main*() =
  privateAccess(AppState)
  let root = getTempDir() / ("viewseg-jobrefs-" & $getCurrentProcessId())
  createDir(root)
  let config = root / "config"
  createDir(config)
  let junk = root / "notes.txt"
  writeFile(junk, "x")
  let missing = root / "missing.vib"
  let choice = FolderChoice(files: @[junk])

  block work_holds_no_ref:
    var st = openState(config)
    defer: finish(st)
    let listed = FolderListSink()
    let judged = FolderQcSink()
    let read = ShotLogSink()
    let list = folderListWork(choice, listed)
    let judge = folderQcWork(VibQcAsk(), VibJobWeights(), @[], judged)
    let imported = importShotLog(Sample, ShotLogMap(), false, read)
    doAssert isUniqueRef(listed), "the listing's work holds its sink"
    doAssert isUniqueRef(judged), "the QC run's work holds its sink"
    doAssert isUniqueRef(read), "the import's work holds its sink"
    doAssert list != nil and judge != nil and imported != nil
    st.jobs.holdLane()
    let input = new ShotInput
    let table = ShotTableSink()
    privateAccess(ShotTable)
    var t = ShotTable()
    let job = t.holdSessionTable(st.jobs, input, table)
    t.sink = nil
    doAssert isUniqueRef(input), "the table job holds the staged file"
    doAssert isUniqueRef(table), "the table job holds its sink"
    doAssert st.jobs.cancel(job), "the queued table job was not taken off"

  block list_replaced:
    # the window's listing (`submitList`): a new choice replaces its sink while it runs
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = FolderListSink()
    let job = st.jobs.submit(folderListSpec(choice), folderListWork(choice, sink))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the list job did not reach its phase"
    var first = sink
    sink = FolderListSink()
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.ended(job)), "the replaced list job did not end"
    doAssert pinned, "the state did not hold the listing's sink while it ran"
    doAssert first.unique, "the state still holds the listing's sink after it"
    if not first.isNil: doAssert first.files.len == 1, "the list job did not fill the sink"

  block qc_replaced:
    var st = openState(config)
    defer: finish(st)
    armHook()
    let files = @[FolderListed(path: missing)]
    var first = st.judgeFiles(VibQcConfig(), files, FolderChoice())
    let job = st.folderRun(frVibrator).job
    doAssert waitUntil(seen.load == 1), "the QC run did not reach its phase"
    discard st.judgeFiles(VibQcConfig(), files, FolderChoice())
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the replaced QC run did not end"
    doAssert st.jobs.info(job).get.state == jsDone, "the first QC run did not run to its end"
    doAssert pinned, "the state did not hold the first QC run's sink while it ran"
    doAssert first.unique, "the state still holds the first QC run's sink after it"
    if not first.isNil: doAssert first.result.rows.len == 1, "the QC job did not fill the sink"

  block agent_listing_replaced:
    var st = openState(config)
    defer: finish(st)
    privateAccess(typeof(st.vibProfileOverlay))
    st.vibProfileOverlay.on = true
    armHook()
    st.apply Command(kind: ckRunVibratorQc, vibFolder: root)
    let job = st.folderRun(frVibrator).listJob
    doAssert job != NoJob, "the agent's run did not list"
    doAssert waitUntil(seen.load == 1), "the agent's listing did not reach its phase"
    var first = FolderListSink(st.folderRun(frVibrator).listSink)
    st.apply Command(kind: ckCancelJob, job: job)
    st.apply Command(kind: ckRunVibratorQc, vibFolder: root)
    doAssert st.folderRun(frVibrator).listJob notin [NoJob, job],
      "the agent's run did not start again"
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the agent's listings did not end"
    doAssert pinned, "the state did not hold the stopped listing's sink while it ran"
    doAssert first.unique, "the state still holds the stopped listing's sink after it"

  block import_cleared:
    var st = openState(config)
    defer: finish(st)
    privateAccess(typeof(st.shotWork[0]))
    armHook()
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert waitUntil(seen.load == 1), "the import command did not reach reading"
    var first = st.shotWork[0].sink
    st.apply Command(kind: ckClearShotLog)
    doAssert st.shotWork.len == 0, "Clear shot log kept the import"
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the cleared import did not end"
    doAssert pinned, "the state did not hold the cleared import's sink while it read"
    doAssert first.unique, "the state still holds the cleared import's sink after it"

  block session_staged_held:
    var st = openState(config)
    defer: finish(st)
    var staged: ShotLogSink = nil
    var table: ShotTableSink = nil
    st.stageSession(staged, table)
    let pinned = not staged.unique
    letGo(staged)
    table = nil
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 6), "the table for this run only was not shown"
    doAssert pinned, "the state did not hold the staged file while its table job waited"
    doAssert staged.unique, "the state still holds the staged file after its table job"

  block session_left:
    # a project opened: the table for this run only goes with the session before
    var st = openState(config)
    defer: finish(st)
    var staged: ShotLogSink = nil
    var table: ShotTableSink = nil
    st.stageSession(staged, table)
    st.apply Command(kind: ckNewProject, projectPath: root / "Job")
    privateAccess(ShotTable)
    doAssert waitUntil((discard st.drainInbox(); st.shotTable.sink == nil),
      initDuration(seconds = 10)), "opening a project kept the table for this run only"
    let pinned = not table.unique
    letGo(table)
    staged = nil
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the table job of the session left did not end"
    doAssert pinned, "the state did not hold the table's sink while its job waited"
    doAssert table.unique, "the state still holds the table's sink after its job"

  block import_fills:
    var st = openState(config)
    defer: discard st.shutdown()
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 6), "the import did not fill the table"

when isMainModule:
  main()
