## The job counts' shared preview of `samples/land` (what the Missing traces and Trace quality
## windows read), the shot log import into the records database, and job counts' add and clear
## on the same set: time and peak memory. The add is counted against a shot log made from the
## gathers' own times.
##
##   nim c -d:release -r tools/jobcountbench.nim           every table
##   <bin> preview | import | jobs <work folder>           one measurement, one line
##
## Each measurement runs in a process of its own: one warmup, then ten runs; the table
## gives the median and the largest of each figure. The preview's scan runs one item at a
## time. `peakKiB` is the process's peak resident memory (the preview's process has already
## loaded the survey and the shot log, so that figure includes them). `walB` is the records
## database's write-ahead log (emptied just before the add or the import, so it is that
## step's largest). `tempB` is the largest total of the add's scratch and SQLite temporary
## files seen by a thread that looks every 50 microseconds: a shorter-lived file can be
## missed. `apply2Ms` is the store's apply of the second file (from the first file's ask
## coming back to the second's). `apply1MaxMs` is a ceiling for the first file's: it also
## holds the end of the second file's count and its content hash. `phases` lists when the
## add named its phases (4 a file counted, 1 the first ask next, 2 a file sent, 3 the
## clear), read after the clear so the clear's phase is in the list. `-d:scansOnly` leaves
## out `jobs`.

import std/[algorithm, atomics, monotimes, options, os, osproc, strutils, tables, times]
import parseSEG
import ../src/viewSEG/core/[filejobs, jobs, qualityjobs, shotfollowtarget, state]
import ../src/viewSEG/core/records/[schema, storeprotocol]
import ../src/viewSEG/core/store/db
when not defined(scansOnly):
  import ../src/viewSEG/core/app/jobcountcommit

const
  Land = currentSourcePath().parentDir.parentDir / "samples" / "land"
  Runs = 10

func ms(d: Duration): float64 = float64(d.inMicroseconds) / 1000

func fmt3(x: float64): string = formatFloat(x, ffDecimal, 3)

proc peakKiB(): int =
  for line in lines("/proc/self/status"):
    if line.startsWith("VmHWM:"):
      return parseInt(line.splitWhitespace[1])

proc sizeOr0(path: string): int =
  if fileExists(path): int(getFileSize(path)) else: 0

# ------------------------------------------------- the records database --

template waitFor(st: var AppState; cond: untyped) =
  let since = getMonoTime()
  while true:
    discard st.drainInbox()
    st.persist()
    if cond: break
    doAssert getMonoTime() - since < initDuration(seconds = 60), "timed out"
    sleep(1)

proc count(path, sql: string): int =
  let d = open(path, RecordsAppId, Migrations, dmReadOnly)
  let q = d.prepare(sql)
  doAssert q.step(), sql
  int(q.columnInt(0))

proc emptyWal(path: string) =
  let d = open(path, RecordsAppId, Migrations)
  d.exec "PRAGMA wal_checkpoint(TRUNCATE)"

proc project(work: string; data: seq[string]): AppState =
  result = initAppState()
  result.rememberFilesIn(work / "cfg")
  result.keepDefaultProjectIn(work / "cfg")
  result.openDefaultProject()
  result.waitFor(result.inProject and result.jobs.active.len == 0)
  result.apply Command(kind: ckNewProject, projectPath: work / "job", dataFolders: data)
  result.waitFor(result.project.dir == work / "job" and result.jobs.active.len == 0 and
    result.recordsStatus.state == ssReady)
  result.jobs.setItemThreads(1)

proc writeGatherLog(path: string) =
  ## A shot log of the sample gathers themselves: `shotlog.csv` of the set is a log of
  ## other times, against which no trace is counted. Before the app marks the UI thread.
  var text = "Time (UTC),source line,source point,index\n"
  let s = openSession(Land / "shots.sgd")
  var record = int64.low
  for i in 0 ..< s.file.index.keys.len:
    let k = s.file.index.keys[i]
    if int64(k.record) != record:
      record = int64(k.record)
      let us = queryOfTrace(s.file, i, k).timeUs.get
      text.add fromUnix(us div 1_000_000).utc.format("yyyy-MM-dd HH:mm:ss") & "." &
        align($(us mod 1_000_000), 6, '0') & "," & $k.srcLine & "," & $k.srcPoint & ",1\n"
  writeFile(path, text)

proc loaded(work: string): AppState =
  ## The project the preview and the add both read: the sample gathers, the survey and a
  ## shot log of those gathers, on an `AppState` as the other rows use.
  let data = work / "data"
  createDir(data)
  for name in ["shots.sgd", "shots.sgy"]: copyFile(Land / name, data / name)
  writeGatherLog(work / "gathers.csv")
  result = project(work, @[data])
  result.apply Command(kind: ckLoadSurvey,
    paths: @[Land / "land.s", Land / "land.r", Land / "land.x"])
  result.waitFor(result.jobs.active.len == 0 and result.survey.layers.len >= 3)
  result.apply Command(kind: ckImportShotLog, logPath: work / "gathers.csv")
  result.waitFor(result.shotTableListed and result.jobs.active.len == 0)

proc gathersOf(work: string): seq[string] =
  @[work / "data" / "shots.sgd", work / "data" / "shots.sgy"]

proc previewUntilReady(st: var AppState; paths: seq[string]): QualitySink =
  ## What both windows read: the inputs the app builds (`appJobCountInputs`), then
  ## `requestJobCountPreview`, until that preview is ready. One scan fills both reports.
  let (inputs, key) = st.appJobCountInputs
  result = st.requestJobCountPreview(jcQuality, inputs, key, paths,
    untold = some(ukNotChecked), title = "Trace quality", auto = true)
  st.waitFor(st.jobCounts.previewStatus(jcQuality) == psReady and st.jobs.active.len == 0)
  doAssert result != nil
  doAssert result.result.ok, result.result.reason
  doAssert result.result.jobCounted and result.result.jobCountsWhy.len == 0,
    result.result.jobCountsWhy
  doAssert result.result.missingCounted and result.result.missing.ok,
    result.result.missing.reason

proc previewRun(work: string) =
  ## From the windows' preview ask until its result arrives. The project is already loaded.
  var st = loaded(work)
  let t0 = getMonoTime()
  let sink = st.previewUntilReady(gathersOf(work))
  let t = ms(getMonoTime() - t0)
  doAssert sink.result.jobCounts.traces > 0, "the preview counted no traces"
  let peak = peakKiB()
  discard st.shutdown()
  echo "ms=", fmt3(t), " peakKiB=", peak, " traces=", sink.result.jobCounts.traces

proc importRun(work: string) =
  ## From the command until the database holds the log's 200 rows and no job is left.
  ## Read from the database, so the same code times an older tree.
  var st = project(work, @[])
  let records = st.recordsFile
  emptyWal(records)
  var t = 0.0
  block:
    let d = open(records, RecordsAppId, Migrations, dmReadOnly)
    let rows = d.prepare("SELECT COUNT(*) FROM job_source")
    proc held(): bool =
      doAssert rows.step()
      result = rows.columnInt(0) == 200
      rows.reset()
    let t0 = getMonoTime()
    st.apply Command(kind: ckImportShotLog, logPath: Land / "shotlog.csv")
    st.waitFor(st.jobs.active.len == 0 and held())
    t = ms(getMonoTime() - t0)
  let wal = sizeOr0(records & "-wal")
  let peak = peakKiB()
  discard st.shutdown()
  echo "ms=", fmt3(t), " peakKiB=", peak, " walB=", wal, " closedDbB=", sizeOr0(records)

# ----------------------------------------------------------- job counts --

when not defined(scansOnly):
  var
    watching: Atomic[bool]
    tempPeak: Atomic[int]
    marks: array[64, tuple[at: MonoTime; kind: int]]
    marked: Atomic[int]

  proc watchTemp() {.thread.} =
    while watching.load:
      var total = 0
      for kind, fd in walkDir("/proc/self/fd"):
        try:
          let to = expandSymlink(fd)
          if ".tmp" in to or "etilqs" in to:
            total += int(getFileInfo(fd, followSymlink = true).size)
        except OSError:
          discard
      if total > tempPeak.load: tempPeak.store(total)
      let t0 = getMonoTime()
      while getMonoTime() - t0 < initDuration(microseconds = 50): cpuRelax()

  proc mark(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
    let kind =
      if phase == CommitPhase: 1
      elif phase == FileSentPhase: 2
      elif phase == ClearPhase: 3
      elif phase == "reporting": 4 # the end of one file's count
      else: 0
    if kind == 0: return
    let i = marked.fetchAdd(1)
    if i < marks.len:
      {.cast(gcsafe).}: marks[i] = (getMonoTime(), kind)

  proc jobsRun(work: string) =
    var st = loaded(work)
    let records = st.recordsFile
    let sink = st.previewUntilReady(gathersOf(work))
    emptyWal(records)
    doAssert sink.result.jobCounts.traces > 0, "the preview counted no traces"
    setJobHook(mark)
    watching.store(true)
    var watcher: Thread[void]
    createThread(watcher, watchTemp)
    var t0 = getMonoTime()
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true,
      jobConsumer: ord(jcQuality) + 1)
    st.waitFor(not st.jobCounts.writing and st.jobs.active.len == 0)
    let addMs = ms(getMonoTime() - t0)
    let addT0 = t0
    watching.store(false)
    joinThread(watcher)
    let wal = sizeOr0(records & "-wal")
    doAssert st.jobCounts.commitRun.applied, st.jobCounts.commitRun.why & " " &
      $st.jobCounts.commitRun.outcomes
    for one in st.jobCounts.commitRun.outcomes:
      doAssert one.applied, $one
    var sent: seq[MonoTime] = @[]
    var counted: MonoTime
    for i in 0 ..< min(marked.load, marks.len):
      if marks[i].kind == 2: sent.add marks[i].at
      elif marks[i].kind == 4 and sent.len == 0: counted = marks[i].at
    doAssert sent.len == 2, "sent " & $sent.len
    let bins = count(records, "SELECT COUNT(*) FROM job_bin WHERE fold > 0")
    let fold = count(records, "SELECT COALESCE(SUM(fold), 0) FROM job_bin")
    t0 = getMonoTime()
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
    st.waitFor(not st.jobCounts.writing and st.jobs.active.len == 0)
    let clearMs = ms(getMonoTime() - t0)
    doAssert st.jobCounts.commitRun.applied, st.jobCounts.commitRun.why
    doAssert count(records, "SELECT COUNT(*) FROM job_bin WHERE fold > 0") == 0
    var phases: seq[string] = @[]
    for i in 0 ..< min(marked.load, marks.len):
      phases.add $marks[i].kind & "@" & fmt3(ms(marks[i].at - addT0))
    let peak = peakKiB()
    discard st.shutdown()
    echo "addMs=", fmt3(addMs), " apply1MaxMs=",
      fmt3(ms(sent[0] - counted)), " apply2Ms=", fmt3(ms(sent[1] - sent[0])), " clearMs=",
      fmt3(clearMs), " walB=", wal, " tempB=", tempPeak.load, " bins=", bins, " fold=", fold,
      " peakKiB=", peak, " phases=", phases.join(",")

# ---------------------------------------------------------------- table --

proc table(what: string) =
  var got = initOrderedTable[string, seq[float64]]()
  var last = ""
  for run in 0 .. Runs: # run 0 is the warmup
    let work = getTempDir() / ("jobcountbench-" & $getCurrentProcessId() & "-" & what &
      "-" & $run)
    createDir(work)
    for name in ["CONFIG", "DATA", "CACHE", "STATE"]: # never the user's own folders
      putEnv("XDG_" & name & "_HOME", work / name.toLowerAscii)
    let (text, code) = execCmdEx(quoteShellCommand([getAppFilename(), what, work]))
    removeDir(work)
    if code != 0:
      quit(what & " failed:\n" & text)
    if run > 0:
      last = text.strip.splitLines[^1]
      for pair in last.splitWhitespace:
        let kv = pair.split('=', 1)
        if kv[0] != "phases": got.mgetOrPut(kv[0], @[]).add parseFloat(kv[1])
  echo what
  for key, values in got.mpairs:
    values.sort()
    echo "  ", key, " median=", fmt3((values[(Runs - 1) div 2] + values[Runs div 2]) / 2),
      " min=", fmt3(values[0]), " max=", fmt3(values[^1])
  if "phases=" in last: echo "  ", last[last.find("phases=") .. ^1]

proc main() =
  let args = commandLineParams()
  if args.len == 0:
    for what in ["preview", "import"]: table(what)
    when not defined(scansOnly): table("jobs")
    return
  case args[0]
  of "preview": previewRun(args[1])
  of "import": importRun(args[1])
  of "jobs":
    when not defined(scansOnly): jobsRun(args[1])
  else: quit("unknown measurement: " & args[0])

when isMainModule:
  main()
