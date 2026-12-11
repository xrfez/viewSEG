## A listing, a folder QC and a shot-log import used to share their sink `ref` with
## the UI thread. Dropping it while the job was still in its phase freed it under
## the worker (`SIGSEGV: Illegal storage access. (Attempt to read from nil?)`).
## Each maker now writes through the sink's address, and the submitter keeps the
## sink until the work is back. The session table reads the staged file the same
## way; that job names no phase, so a stand-in of the same shape is held instead.
## `reparseShotLog` still shares its sink.
##
## Seen to fail, each guard removed alone: the list job capturing the sink `ref`
## again (`folderListWork`'s address taken inside the closure), `list_dropped`,
## `SIGSEGV: Illegal storage access. (Attempt to read from nil?)`; the import the
## same way (`importShotLog`), `import_dropped`, the same SIGSEGV. `{.acyclic.}`
## taken off `FolderListSink` alone, the address still taken outside, passed.
## `submitJudge`'s `holdRef` removed alone, passed. `folderQcWork`'s address
## taken inside the closure, passed (`holdRef` still keeps the sink).

import std/[atomics, monotimes, os, times]
import viewSEG/core/[command, jobs, project, reportrun, shotlog, shotlogjobs, state,
  vibfolderconf, vibfolderjobs, vibfolderqc, vibprofile]
import viewSEG/core/app/reportruns
import utils/waiting

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

type
  StandObj = object of RootObj
    n: int
  Stand = ref StandObj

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

proc standWork(sink: Stand): JobWork =
  let into = if sink.isNil: nil else: addr sink[]
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase("session")
    if into != nil: into.n = 1

proc armHook() =
  gate.close()
  seen.store(0)
  arm.store(true)
  setJobHook(holdPhase)

proc openState(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

template finish(st: var AppState) =
  gate.open()
  setJobHook(nil)
  discard st.shutdown()

proc main*() =
  let root = getTempDir() / ("viewseg-jobrefs-" & $getCurrentProcessId())
  createDir(root)
  let config = root / "config"
  createDir(config)
  let junk = root / "notes.txt"
  writeFile(junk, "x")
  let missing = root / "missing.vib"
  let choice = FolderChoice(files: @[junk])

  block list_dropped:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = FolderListSink()
    let job = st.jobs.submit(folderListSpec(choice), folderListWork(choice, sink))
    doAssert waitUntil(seen.load == 1), "the list job did not reach its phase"
    discard st.jobs.cancel(job)
    sink = nil
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the dropped list job did not end"

  block list_copied:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = FolderListSink()
    let job = st.jobs.submit(folderListSpec(choice), folderListWork(choice, sink))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the list job did not reach its phase"
    let copy = sink
    sink = FolderListSink()
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the copied list job did not end"
    doAssert copy.files.len == 1, "the list job did not fill the sink"

  block qc_dropped:
    var st = openState(config)
    defer: finish(st)
    armHook()
    let files = @[FolderListed(path: missing)]
    var sink = st.judgeFiles(VibQcConfig(), files, FolderChoice())
    doAssert waitUntil(seen.load == 1), "the QC run did not reach its phase"
    sink = nil
    discard st.judgeFiles(VibQcConfig(), files, FolderChoice())
    gate.open()
    doAssert waitUntil(st.jobs.active.len == 0), "the replaced QC run did not end"

  block qc_copied:
    var st = openState(config)
    defer: finish(st)
    armHook()
    let files = @[FolderListed(path: missing)]
    let sink = st.judgeFiles(VibQcConfig(), files, FolderChoice())
    doAssert waitUntil(seen.load == 1), "the QC run did not reach its phase"
    let copy = sink
    gate.open()
    doAssert waitUntil(st.jobs.ended(st.folderRun(frVibrator).job)), "the QC run did not end"
    doAssert copy.result.rows.len == 1, "the QC job did not fill the sink"

  block import_dropped:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = ShotLogSink()
    let job = st.jobs.submit(importSpec(Sample),
      importShotLog(Sample, ShotLogMap(), false, sink))
    doAssert waitUntil(seen.load == 1), "the import did not reach reading"
    discard st.jobs.cancel(job)
    sink = nil
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the dropped import did not end"

  block import_copied:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = ShotLogSink()
    let job = st.jobs.submit(importSpec(Sample),
      importShotLog(Sample, ShotLogMap(), false, sink))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the import did not reach reading"
    let copy = sink
    sink = ShotLogSink()
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the copied import did not end"
    doAssert copy.result.ok and copy.result.staged.rows.len == 6, "the import did not fill the sink"

  block import_cleared:
    var st = openState(config)
    defer: finish(st)
    armHook()
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert waitUntil(seen.load == 1), "the import command did not reach reading"
    st.apply Command(kind: ckClearShotLog)
    gate.open()
    doAssert waitUntil(st.jobs.active.len == 0), "the cleared import did not end"

  block session_dropped:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = Stand()
    let job = st.jobs.submit(JobSpec(title: "session", lane: jlBackground), standWork(sink))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the stand-in did not reach its phase"
    sink = nil
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the dropped stand-in did not end"

  block session_copied:
    var st = openState(config)
    defer: finish(st)
    armHook()
    var sink = Stand()
    let job = st.jobs.submit(JobSpec(title: "session", lane: jlBackground), standWork(sink))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the stand-in did not reach its phase"
    let copy = sink
    sink = Stand()
    gate.open()
    doAssert waitUntil(st.jobs.ended(job)), "the copied stand-in did not end"
    doAssert copy.n == 1, "the stand-in did not fill the sink"

  block import_fills:
    var st = openState(config)
    defer: discard st.shutdown()
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 6), "the import did not fill the table"

when isMainModule:
  main()
