## A write's size, and the free-space refusal, before anything is created.
##
## Seen to fail: the free-space check ran after the part file was created, so a
## full drive still left `<name>.part-<random>` beside a signature written as
## SEG-D. A copy's size was not the file's size. A missing folder was answered
## as unknown instead of from its parent. Unknown was refused. An exact figure
## of 10_000_000_000 against 10_250_000_000 free was refused, and so was an
## upper bound and a free space reported as 0.

import std/[os, osproc, strutils]
import parseSEG
import viewSEG/core/[agentlevel, cutgather, filesystem, jobs, outputjobs, signatures, state,
  threads, writeest, writeestimate]
import viewSEG/platform/diskspace
import utils/[faultyfs, sigfiles, waiting]

var
  fakeDirs: seq[string] = @[]
  driveAsks = 0
  scriptedFree: int64 = 1

proc scripted(folder: string): int64 {.nimcall, gcsafe, raises: [].} =
  discard folder
  scriptedFree

proc fakeIsDir(path: string): bool {.nimcall, raises: [].} =
  path in fakeDirs

proc countingFree(folder: string): int64 {.nimcall, gcsafe, raises: [].} =
  inc driveAsks
  1

proc oneByte(folder: string): int64 {.nimcall, gcsafe, raises: [].} =
  discard folder
  1

proc fakeFree(path: string): int64 {.nimcall, raises: [].} =
  if path == "/data/shots": 50 elif path == "/data": 1000 else: -1

proc partFiles(dir, name: string): seq[string] =
  for kind, path in walkDir(dir):
    if kind == pcFile and path.extractFilename.startsWith(name & ".part-"):
      result.add path

proc main*() =
  let dir = getTempDir() / ("viewseg-writespace-" & $getCurrentProcessId())
  createDir(dir)
  defer:
    setDriveFree(nil)
    removeDir(dir)

  block each_figure_is_said_rightly:
    doAssert figureWords(fgExact) == "exact"
    doAssert figureWords(fgAbout) == "about"
    doAssert figureWords(fgUpper) == "an upper bound"
    doAssert figureWords(fgUnknown) == "unknown"
    let exact = WriteEstimate(bytes: 1_500_000_000, figure: fgExact, files: 1,
      folder: "/data/shots")
    let upper = WriteEstimate(bytes: 1_500_000, figure: fgUpper, files: 1)
    let unknown = WriteEstimate(figure: fgUnknown)
    doAssert estimateWords(exact) == "1.5 GB (exact)", estimateWords(exact)
    doAssert estimateWords(upper) == "1.5 MB (an upper bound)", estimateWords(upper)
    doAssert estimateWords(unknown) == "unknown"
    doAssert overSpaceSentence(exact, 1_500_000) ==
      "Not done: it needs 1.5 GB and the folder /data/shots has 1.5 MB free."
    doAssert overFree(exact, 1_500_000_000 - 1)
    doAssert not overFree(exact, 1_500_000_000)
    doAssert not overFree(unknown, 0)
    doAssert not overFree(exact, -1)

  block a_figure_is_refused_only_at_its_low_end:
    ## Seen to fail: overFree added 5% to every figure, so an exact
    ## 10_000_000_000 against 10_250_000_000 free was refused ("it needs about
    ## 10.0 GB and the drive has 10.2 GB free"). An upper bound over free was
    ## refused. Free reported as 0 was refused. An about figure was refused
    ## when its low end still fitted.
    let need = 10_000_000_000'i64
    let free = 10_250_000_000'i64
    let exact = WriteEstimate(bytes: need, figure: fgExact, files: 1,
      folder: "/data/shots")
    doAssert not overFree(exact, free), "an exact figure that fits by 2.5% was refused"
    doAssert overFree(exact, need - 1), "an exact figure one byte over free was allowed"
    doAssert not overFree(exact, need), "an exact figure equal to free was refused"
    doAssert not overFree(exact, 0), "free reported as 0 was refused"
    doAssert not overFree(exact, -1)
    let upper = WriteEstimate(bytes: need, figure: fgUpper, files: 1,
      folder: "/data/shots")
    doAssert not overFree(upper, 1), "an upper bound over free was refused"
    let about = WriteEstimate(bytes: need, figure: fgAbout, eitherWay: 20, files: 1,
      folder: "/data/shots")
    let low = need - need div 20
    doAssert not overFree(about, low), "an about figure at its low end was refused"
    doAssert overFree(about, low - 1), "an about figure one byte under its low end was allowed"
    doAssert overSpaceSentence(exact, free) ==
      "Not done: it needs " & sizeWords(need) & " and the folder /data/shots has " &
      sizeWords(free) & " free.", overSpaceSentence(exact, free)
    doAssert "about" notin overSpaceSentence(exact, free)
    doAssert "drive" notin overSpaceSentence(exact, free)
    doAssert overSpaceSentence(about, low - 1) ==
      "Not done: it needs about " & sizeWords(need) & " and the folder /data/shots has " &
      sizeWords(low - 1) & " free.", overSpaceSentence(about, low - 1)
    driveAsks = 0
    setDriveFree(countingFree)
    doAssert overSpace("/data/shots", upper).len == 0
    doAssert driveAsks == 0, "an upper bound asked the drive"
    scriptedFree = 0
    setDriveFree(scripted)
    doAssert overSpace("/data/shots", exact).len == 0, "free reported as 0 refused"
    scriptedFree = need - 1
    let named = overSpace("/tmp/out", exact)
    doAssert named == "Not done: it needs " & sizeWords(need) &
      " and the folder /tmp/out has " & sizeWords(need - 1) & " free.", named
    setDriveFree(nil)

  block a_command_alone_is_unknown:
    var cmd = Command(kind: ckCutGather)
    cmd.cutDest = dir / "out.sgy"
    let bare = estimateWrite(cmd)
    doAssert bare.figure == fgUnknown and bare.files == 1 and bare.folder == dir, $bare
    doAssert estimateWords(bare) == "unknown"
    let held = estimateWrite(cmd, WriteFacts(sliceBytes: some(4000'i64)))
    doAssert held.figure == fgExact and held.bytes == 4000 and held.folder == dir, $held
    doAssert referenceBytes(1000) == 4000
    let look = estimateWrite(Command(kind: ckClearSelection))
    doAssert look.figure == fgUnknown and look.files == 0 and look.folder.len == 0

  block sizes_from_a_fake_fs:
    install()
    markWorkerThread()
    let copyPath = dir / "copy.bin"
    writeFile(copyPath, "0123456789")
    resetCounts()
    let copied = sizedWrite(skCopy, dir, source = copyPath)
    doAssert copied.figure == fgExact and copied.bytes == 10 and copied.files == 1, $copied
    doAssert calls(foStat, copyPath) >= 1, "a copy did not stat through fs"
    let stored = sizedWrite(skReference, dir, samples = 1000)
    doAssert stored.figure == fgExact and stored.bytes == 4000, $stored
    let opts = CutOptions(recordMs: 1000, standard: csSegy)
    let sliced = sizedWrite(skSlice, dir, opts = opts, shots = 3, components = 2,
      samplesPer = 500, station = true)
    doAssert sliced.bytes == estimateBytes(opts, 3, 2, 500, true, false, false), $sliced
    doAssert sliced.figure == fgExact
    let bound = sizedWrite(skSlice, dir, opts = opts, shots = 1, components = 1,
      samplesPer = 10, upper = true)
    doAssert bound.figure == fgUpper
    let missing = sizedWrite(skCopy, dir, source = dir / "no-such.bin")
    doAssert missing.figure == fgUnknown and estimateWords(missing) == "unknown", $missing
    let none = sizedWrite(skUnknown, dir)
    doAssert none.figure == fgUnknown and none.files == 0

  block a_missing_folder_uses_its_parent:
    fakeDirs = @["/data", "/data/shots"]
    let probe = DiskProbe(isDir: fakeIsDir, freeOf: fakeFree)
    doAssert freeSpace("/data/shots", probe) == 50
    doAssert freeSpace("/data/shots/new/out.sgy", probe) == 50
    doAssert freeSpace("/data/other/new", probe) == 1000
    doAssert freeSpace("/missing/x", probe) == -1
    let live = freeSpace(getTempDir())
    doAssert live > 0, "the temp drive's free space was " & $live
    when defined(linux):
      let text = execProcess("df", args = ["-B1", "--output=avail", getTempDir()],
        options = {poUsePath}).strip
      let avail = parseBiggestInt(text.splitLines[^1])
      doAssert live > avail div 2 and live < avail * 2, "diskspace " & $live & " df " & $avail

  block the_ui_thread_does_not_stat:
    markUiThread()
    install()
    resetCounts()
    driveAsks = 0
    setDriveFree(countingFree)
    var cmd = Command(kind: ckCutGather)
    cmd.cutDest = dir / "ui.sgy"
    let est = estimateWrite(cmd)
    doAssert est.figure == fgUnknown
    doAssert uiCalls().len == 0, "the UI thread stat: " & uiCalls().join("; ")
    doAssert driveAsks == 0, "the UI thread asked the drive"
    doAssert "not built" in writeRefused(ckCutGather)
    markWorkerThread()
    setDriveFree(nil)

  block a_signature_copy_writes_nothing_when_the_drive_is_full:
    ## Seen to fail: the check ran after `claimPart`, so the refusal left
    ## `full-sig.sgd.part-<random>`.
    let path = vibFile(dir / "sig", "0007.VIB", SynthVib(afterTrigger: 40, taperFrames: 4))
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len >= 1), "did not open " & path.extractFilename
    let s = st.sessions[0]
    doAssert s.signature.isSignature, "not a signature file"
    setDriveFree(oneByte)
    install()
    resetCounts()
    let dest = dir / "full-sig.sgd"
    let jobs = initJobs()
    let sink = OutputSink()
    let id = jobs.submit(outputSpec(path, dest),
      outputWork(s.filePtr, path, dest, OutputOptions(format: ofSegd), FileEdits(),
        @[path], sink, s.signature))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
      "the write did not finish"
    let info = jobs.info(id).get
    doAssert info.state == jsFailed, $info.state & " " & sink.result.reason
    doAssert sink.result.reason.startsWith("Not done: it needs "), sink.result.reason
    doAssert "about" notin sink.result.reason
    doAssert sink.result.reason.endsWith(" and the folder " & dir & " has " &
      sizeWords(1) & " free."), sink.result.reason
    doAssert not fileExists(dest), "a full drive left the destination"
    doAssert partFiles(dir, "full-sig.sgd").len == 0, "a full drive left a part file"
    doAssert calls(foWrite, dest) == 0, "a full drive still wrote: " & $calls(foWrite, dest)
    markWorkerThread()
    let need = int64(signatureSegdBytes(path, s.signature).len)
    doAssert need > 40, $need
    block fits_by_two_and_a_half_percent:
      ## Seen to fail: 5% was added to an exact copy, so a folder with 2.5%
      ## to spare refused a write that fits.
      let fitDest = dir / "fit-sig.sgd"
      scriptedFree = need + need div 40
      setDriveFree(scripted)
      let fitSink = OutputSink()
      let fitId = jobs.submit(outputSpec(path, fitDest),
        outputWork(s.filePtr, path, fitDest, OutputOptions(format: ofSegd), FileEdits(),
          @[path], fitSink, s.signature))
      doAssert waitUntil(jobs.info(fitId).get.state in {jsDone, jsFailed, jsCancelled}),
        "the write did not finish"
      doAssert jobs.info(fitId).get.state == jsDone, fitSink.result.reason
      doAssert fileExists(fitDest), "a copy that fits by 2.5% was not written"
    block one_byte_over:
      let overDest = dir / "over-sig.sgd"
      scriptedFree = need - 1
      setDriveFree(scripted)
      let overSink = OutputSink()
      let overId = jobs.submit(outputSpec(path, overDest),
        outputWork(s.filePtr, path, overDest, OutputOptions(format: ofSegd), FileEdits(),
          @[path], overSink, s.signature))
      doAssert waitUntil(jobs.info(overId).get.state in {jsDone, jsFailed, jsCancelled}),
        "the write did not finish"
      doAssert jobs.info(overId).get.state == jsFailed, $jobs.info(overId).get.state
      doAssert "about" notin overSink.result.reason, overSink.result.reason
      doAssert ("and the folder " & dir & " has ") in overSink.result.reason,
        overSink.result.reason
      doAssert not fileExists(overDest)
      doAssert partFiles(dir, "over-sig.sgd").len == 0, "one byte over left a part file"
    block free_reported_as_zero:
      let zeroDest = dir / "zero-sig.sgd"
      scriptedFree = 0
      setDriveFree(scripted)
      let zeroSink = OutputSink()
      let zeroId = jobs.submit(outputSpec(path, zeroDest),
        outputWork(s.filePtr, path, zeroDest, OutputOptions(format: ofSegd), FileEdits(),
          @[path], zeroSink, s.signature))
      doAssert waitUntil(jobs.info(zeroId).get.state in {jsDone, jsFailed, jsCancelled}),
        "the write did not finish"
      doAssert jobs.info(zeroId).get.state == jsDone, zeroSink.result.reason
      doAssert fileExists(zeroDest), "free reported as 0 refused a write"
    markUiThread()
    st.shutdown()
  setDriveFree(nil)

when isMainModule:
  main()

