## A write's size, and the free-space refusal, before anything is created.
##
## Seen to fail: the free-space check ran after the part file was created, so a
## full drive still left `<name>.part-<random>` beside a signature written as
## SEG-D. A copy's size was not the file's size. A missing folder was answered
## as unknown instead of from its parent. Unknown was refused.

import std/[os, osproc, strutils]
import parseSEG
import viewSEG/core/[agentlevel, cutgather, filesystem, jobs, outputjobs, state, threads,
  writeest, writeestimate]
import viewSEG/platform/diskspace
import utils/[faultyfs, sigfiles, waiting]

var
  fakeDirs: seq[string] = @[]
  driveAsks = 0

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
    doAssert figureWords(fgUpper) == "an upper bound"
    doAssert figureWords(fgUnknown) == "unknown"
    let exact = WriteEstimate(bytes: 1_500_000_000, figure: fgExact, files: 1)
    let upper = WriteEstimate(bytes: 1_500_000, figure: fgUpper, files: 1)
    let unknown = WriteEstimate(figure: fgUnknown)
    doAssert estimateWords(exact) == "1.5 GB (exact)", estimateWords(exact)
    doAssert estimateWords(upper) == "1.5 MB (an upper bound)", estimateWords(upper)
    doAssert estimateWords(unknown) == "unknown"
    doAssert overSpaceSentence(exact, 1_500_000) ==
      "Not done: it needs about 1.5 GB and the drive has 1.5 MB free."
    doAssert overFree(exact, 1_500_000_000 + 1_500_000_000 div 20 - 1)
    doAssert not overFree(exact, 1_500_000_000 + 1_500_000_000 div 20)
    doAssert not overFree(unknown, 0)
    doAssert not overFree(exact, -1)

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
    doAssert sink.result.reason.startsWith("Not done: it needs about "), sink.result.reason
    doAssert sink.result.reason.endsWith(" and the drive has " & sizeWords(1) & " free."),
      sink.result.reason
    doAssert not fileExists(dest), "a full drive left the destination"
    doAssert partFiles(dir, "full-sig.sgd").len == 0, "a full drive left a part file"
    doAssert calls(foWrite, dest) == 0, "a full drive still wrote: " & $calls(foWrite, dest)
    st.shutdown()
  setDriveFree(nil)

when isMainModule:
  main()

