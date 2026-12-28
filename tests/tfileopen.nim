## Opening files through the interactive job: a SEG-Y and a SEG-D file open
## with progress, then success; the index cache is written under the folder
## the state is given and read back on the next open, a stale one is not
## used, a folder that cannot be written only warns, and the folder keeps its
## size budget; a cancel stops a running open, posts nothing and leaves the
## lane free; a damaged file is reported in the log with where it is damaged,
## and nothing raises; the seismic files are never changed.
##
## Seen to fail: with `openCached` omitting `cache` from its `openIndex` call,
## `cacheIsReadBack` found the file indexed again; with
## the save left out, it found no cache file; with `pruneIndexCache` deleting
## newest first, `pruneKeepsTheBudget` deleted the cache just written; with the
## progress hook always returning true and the check after the open left
## out, `cancelStopsARunningOpen` found the job done and a session posted
## (either alone still cancels it); with `openCached` omitting `progress` from
## its `openIndex` call, `progressReachesTheEnd` saw no calls, and so with the job's own
## progress left out of that hook ("indexing" at 0 of 0).
##
## Without the session's vendor start extraction, a drop opened with the record clock.
## With the open's progress not handed on to the read of the starts, "from disk: progress"
## showed the walk's; with its answer ignored, "the read went on after the cancel".
##
## Delaying the first progress call until after the mapped read left the walk's progress.
## A failed drive used to report only the second header read.
##
## Runs alone: it bounds the time stopping the jobs takes (1 s).

import std/[atomics, options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[filejobs, filesystem, state]
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, spec, writeClockRecording, writeSpecs
import utils/[fixtures, waiting]

var
  gates: array[2, Gate]
  walked: Gate        ## closed: the job that walked a file waits before it goes on
  walker: Atomic[int] ## the thread that last read a file's map; 0 for none

proc holdAfterWalk(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## An open looks at its file's size and time first thing after the walk.
  if op == foMapped: walker.store(getThreadId())
  elif op == foStat and walker.load == getThreadId(): discard waitUntil(walked.isOpen)

var
  startsPath: string ## the file whose header reads are held and counted
  startsHeld: Gate   ## closed: they wait
  startReads: Atomic[int]

proc holdStarts(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foHeaders and path == startsPath:
      startReads += 1
      discard waitUntil(startsHeld.isOpen)

proc failStarts(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foHeaders: raise newException(OSError, "Input/output error")

func has(log: MessageLog; part: string; severity = sevInfo): bool =
  for e in log:
    if part in e.text and e.severity == severity: return true
  false

proc jobTitled(st: AppState; title: string): JobInfo =
  for j in st.jobs.list:
    if j.spec.title == title: return j
  raise newException(KeyError, "no job " & title)

proc openCmd(paths: varargs[string]): Command = Command(kind: ckOpen, paths: @paths)

type Snapshot = tuple[bytes: string; time: Time]

proc snapshot(path: string): Snapshot = (readFile(path), getLastModificationTime(path))

proc closeAll(st: var AppState) =
  while st.sessions.len > 0:
    let name = st.sessions[0].name
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.log.has("Closed " & name & "."))

proc gatedOpen(path: string; to: Poster): JobWork =
  ## An open that starts only when gate 0 opens, whatever was asked of it
  ## meanwhile: a cancel then reaches it while it runs.
  let open = openWork(path, to)
  result = proc (ctx: JobContext) {.gcsafe.} =
    let deadline = getMonoTime() + Patience * 2
    while not gates[0].isOpen and getMonoTime() < deadline: sleep 1
    open(ctx)

proc main*() =

  block cacheFileNames:
    let a = indexCacheFile("/cache", "/data/a/shot.sgy")
    doAssert a.startsWith("/cache" / "shot.sgy-") and a.endsWith(IndexCacheExt), a
    doAssert a == indexCacheFile("/cache", "/data/a/shot.sgy"), "not the same on every call"
    doAssert a != indexCacheFile("/cache", "/data/b/shot.sgy"), "two folders share a cache"
    doAssert indexCacheFile("", "/data/a/shot.sgy") == ""
    let long = indexCacheFile("/c", "/d/" & 'x'.repeat(300) & ".sgy")
    doAssert long.extractFilename.len < 100, long

  block progressReachesTheEnd:
    # The hook runs on the opening thread about every MiB and once at the end.
    withFixtures fx:
      for path in [fx.surveySegy(), fx.twoSetSegd()]:
        let title = "Open " & path.extractFilename
        var st = initAppState()
        walked.close()
        walker.store(0)
        setFsHook(holdAfterWalk)
        defer:
          walked.open()
          setFsHook(nil)
        st.apply openCmd(path)
        doAssert waitUntil(walker.load != 0 and st.jobTitled(title).progress.done > 0,
          initDuration(seconds = 20)), "no progress: " & $st.jobTitled(title).progress
        template p: untyped = st.jobTitled(title).progress
        doAssert waitUntil(p.done == getFileSize(path), initDuration(seconds = 20)) and
          p.total == p.done and p.phase == "indexing", path.extractFilename & ": " & $p
        walked.open()
        doAssert st.settle(st.sessions.len == 1)
        doAssert st.jobTitled(title).state == jsDone
        doAssert p.phase == "reading the records and headers", $p
        doAssert st.log.count(sevWarning) + st.log.count(sevError) + st.log.count(sevFatal) == 0
        st.shutdown()

  block cacheIsReadBack:
    withFixtures fx:
      let cacheDir = fx.dir / "cache" / "index"
      for path in [fx.surveySegy(), fx.twoSetSegd()]:
        let name = path.extractFilename
        let before = snapshot(path)
        var st = initAppState(indexCache = cacheDir)
        doAssert st.indexCache == cacheDir
        st.apply openCmd(path)
        doAssert st.settle(st.sessions.len == 1)
        doAssert not st.sessions[0].file.fromCache
        doAssert st.log.has("Opened " & name & ": "), name
        doAssert not st.log.has("(index from the cache)")
        let cache = indexCacheFile(cacheDir, path)
        doAssert fileExists(cache), "no index cache " & cache
        st.closeAll()
        st.apply openCmd(path)
        doAssert st.settle(st.sessions.len == 1)
        doAssert st.sessions[0].file.fromCache, name & " was indexed again"
        doAssert st.log.has("(index from the cache)."), name
        doAssert st.jobTitled("Open " & name).state == jsDone
        doAssert st.sessions[0].len == (if name.endsWith(".sgy"): SurveyTraces else: 2 +
          2 * SegdChannels), $st.sessions[0].len
        st.shutdown()
        doAssert snapshot(path) == before, "opening changed " & name

  block droppedSegmentsReopenedFromCache:
    withFixtures fx:
      let path = fx.dir / "continuous.sgd"
      let cacheDir = fx.dir / "index"
      writeClockRecording(path, [clockStart(0), clockStart(1)])
      var st = initAppState(indexCache = cacheDir)
      defer: st.shutdown()
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      st.apply Command(kind: ckBrowse, paths: @[path], showFirst: true, projectDrop: true)
      doAssert st.settle(st.sessions.len == 1), "the drop did not open"
      doAssert not st.sessions[0].file.fromCache
      let stamp = some(gpsUsToUtcUs(clockStart(1)))
      doAssert st.sessions[0].file.traceKeys(1).firstSampleUs == stamp,
        "the dropped file read the record clock"
      let cache = indexCacheFile(cacheDir, path)
      var original = openSeismic(path, keys = true, opts = OpenOptions(cache: cache))
      defer: original.close()
      doAssert original.fromCache
      doAssert original.traceKeys(1).time == original.traceKeys(0).time,
        "the cache saved derived segment clocks"
      st.closeAll()
      st.apply openCmd(path)
      doAssert st.settle(st.sessions.len == 1)
      doAssert st.sessions[0].file.fromCache
      doAssert st.sessions[0].file.traceKeys(1).firstSampleUs == stamp,
        "the cached file read the record clock"

  block cancelledWhileTheStartsAreRead:
    # Each open is held at its first header read, cancelled there and let go: it must not
    # read on. The open without a current index cache walks the file first.
    withFixtures fx:
      const Traces = 9000
      let path = fx.dir / "continuous.sgd"
      writeClockRecording(path, toSeq(0 ..< Traces).mapIt(clockStart(it)))
      let mixed = fx.dir / "mixed.sgd"
      writeFile(mixed, readFile(writeSpecs(fx.dir, "other.sgd", [spec(0, 0)])) & readFile(path))
      publishVendors(clockRegistry(fx.dir / "maps"))
      let jobs = initJobs()
      let box = initInbox()
      defer:
        startsHeld.open()
        jobs.stop()
        setFsHook(nil)
        publishVendors(VendorRegistry())
      let cache = indexCacheFile(fx.dir / "index", path)
      proc scan(path, cacheDir: string): JobWork =
        result = proc (ctx: JobContext) {.gcsafe.} =
          discard openScanSession(path, cacheDir, proc (done, total: int64): bool =
            ctx.progress(done, total))
      proc plain(path: string): JobWork =
        result = proc (ctx: JobContext) {.gcsafe.} =
          discard openSession(path, proc (done, total: int64): bool = ctx.progress(done, total))
      let opens: seq[tuple[name, path: string; total: int; work: JobWork]] = @[
        ("from disk", path, Traces, openWork(path, box.poster, cache)),
        ("from the index cache", path, Traces, openWork(path, box.poster, cache)),
        ("ahead", path, Traces, prepareWork(path, box.poster, cache, 0 .. 9, 1, 0 .. 9)),
        ("in a scan", path, Traces, scan(path, fx.dir / "scan")),
        ("in a scan from the cache", path, Traces, scan(path, fx.dir / "scan")),
        ("by a session", path, Traces, plain(path)),
        ("with maps that differ", mixed, Traces + 1, openWork(mixed, box.poster))]
      for (name, file, total, work) in opens:
        startsPath = file
        startReads.store 0
        startsHeld.close()
        setFsHook(holdStarts)
        let id = jobs.submit(JobSpec(title: "Open " & name, lane: jlInteractive, reads: @[file]),
          work)
        doAssert waitUntil(startReads.load == 1), name & ": no header read was marked"
        let shown = jobs.info(id).get.progress
        doAssert shown.done == 0 and shown.total == total, name & ": progress " & $shown
        discard jobs.cancel(id)
        startsHeld.open()
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}), name
        doAssert jobs.info(id).get.state == jsCancelled, name & ": " & $jobs.info(id).get.state
        doAssert startReads.load == 1, name & ": the read went on after the cancel, " &
          $startReads.load & " header reads"
      doAssert fileExists(cache), "the open kept no index cache"
      setFsHook(failStarts)
      let id = jobs.submit(JobSpec(title: "Open unread", lane: jlInteractive, reads: @[path]),
        proc (ctx: JobContext) {.gcsafe.} =
        let s = openSession(path)
        if s.file.traceKeys(1).time != s.file.traceKeys(0).time or s.facts.problems.len != 2:
          raise newException(ValueError, "starts that could not be read changed the keys, or " &
            "nothing was said: " & $s.facts.problems))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error

  block staleCacheIsNotUsed:
    # The file changed after its cache was saved: parseSEG walks it again and
    # says why, and the open saves a new cache.
    withFixtures fx:
      let cacheDir = fx.dir / "index"
      let path = fx.dir / "copy.sgy"
      copyFile(fx.surveySegy(), path)
      var st = initAppState(indexCache = cacheDir)
      st.apply openCmd(path)
      doAssert st.settle(st.sessions.len == 1)
      st.closeAll()
      let cache = indexCacheFile(cacheDir, path)
      let saved = getLastModificationTime(cache)
      copyFile(fx.surveySegy(pdSpike), path)
      setLastModificationTime(path, getTime() + initDuration(seconds = 5))
      st.apply openCmd(path)
      doAssert st.settle(st.sessions.len == 1)
      doAssert not st.sessions[0].file.fromCache, "a stale cache was used"
      doAssert st.log.has("was not used"), "the log does not say why the cache was not used"
      doAssert getLastModificationTime(cache) != saved, "no new cache was saved"

  block unwritableCacheOnlyWarns:
    withFixtures fx:
      let path = fx.surveySegy()
      writeFile(fx.dir / "a-file", "")
      var st = initAppState(indexCache = fx.dir / "a-file" / "index")
      st.apply openCmd(path)
      doAssert st.settle(st.sessions.len == 1), "the file did not open"
      doAssert st.log.has("Cannot save the index cache of " & path.extractFilename, sevWarning)
      doAssert st.log.count(sevError) == 0

  block pruneKeepsTheBudget:
    withFixtures fx:
      let dir = fx.dir / "index"
      createDir(dir)
      let now = getTime()
      for i in 0 ..< 5: # a.pidx used longest ago, e.pidx last
        let p = dir / ($chr(ord('a') + i) & IndexCacheExt)
        writeFile(p, 'x'.repeat(1000))
        setLastModificationTime(p, now - initDuration(hours = 5 - i))
      writeFile(dir / "notes.txt", 'x'.repeat(5000)) # not a cache: never counted or deleted
      let keep = dir / ("a" & IndexCacheExt) # just written
      let gone = pruneIndexCache(dir, budget = 2500, keep = keep)
      doAssert gone == @[dir / ("b" & IndexCacheExt), dir / ("c" & IndexCacheExt),
        dir / ("d" & IndexCacheExt)], $gone
      doAssert fileExists(keep) and fileExists(dir / ("e" & IndexCacheExt))
      doAssert fileExists(dir / "notes.txt")
      doAssert pruneIndexCache(dir, budget = 1_000_000).len == 0
      doAssert pruneIndexCache(fx.dir / "missing", budget = 0).len == 0

  block cancelStopsARunningOpen:
    withFixtures fx:
      let path = fx.surveySegy()
      let jobs = initJobs()
      let box = initInbox()
      let job = jobs.submit(JobSpec(title: "Open", lane: jlInteractive, reads: @[path]),
        gatedOpen(path, box.poster))
      doAssert waitUntil(jobs.info(job).get.state == jsRunning)
      doAssert jobs.cancel(job)
      gates[0].open()
      doAssert waitUntil(jobs.info(job).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(job).get.state == jsCancelled, $jobs.info(job).get.state
      var mail: seq[Msg]
      box.drainInto(mail)
      for m in mail:
        doAssert m.kind != mkOpened, "a cancelled open posted its file"
      # The lane is free: the next open runs, and stopping waits for nothing.
      let next = jobs.submit(JobSpec(title: "Open again", lane: jlInteractive, reads: @[path]),
        openWork(path, box.poster))
      doAssert waitUntil(jobs.info(next).get.state == jsDone)
      box.drainInto(mail)
      doAssert mail.len == 1 and mail[0].kind == mkOpened
      let t0 = getMonoTime()
      jobs.stop()
      doAssert getMonoTime() - t0 < initDuration(seconds = 1), "a job was still running"

  block damagedFilesAreReported:
    withFixtures fx:
      let survey = readFile(fx.surveySegy())
      let cut = fx.dir / "cut.sgy"
      writeFile(cut, survey[0 ..< survey.len - 700]) # the last trace loses 700 bytes
      let segd = readFile(fx.twoSetSegd())
      let stub = fx.dir / "stub.sgd"
      writeFile(stub, segd[0 ..< 2000])
      var st = initAppState()
      st.apply openCmd(cut, stub)
      doAssert st.settle(st.sessions.len == 2)
      var found = false
      for e in st.log:
        if e.source == "cut.sgy" and e.severity == sevFatal and "bytes" in e.text:
          doAssert e.loc.trace == SurveyTraces - 1 and e.offset > 0, $e.loc & " " & $e.offset
          doAssert e.loc.file == cut
          found = true
      doAssert found, "no diagnostic for the cut trace"
      doAssert st.log.has("Opened cut.sgy: " & $(SurveyTraces - 1) & " traces")
      var stubbed = false
      for e in st.log:
        if e.source == "stub.sgd" and e.severity == sevFatal: stubbed = true
      doAssert stubbed, "no diagnostic for the cut SEG-D file"

when isMainModule:
  main()
