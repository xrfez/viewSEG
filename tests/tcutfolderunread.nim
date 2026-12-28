## Separate binary: built with -d:parseSegUnmapped (tcutfolderunread.nims), so that the
## folder slice's own open reads a file unmapped, as it does on a network share.
## Not on Windows: the descriptors are swapped with `dup2`.
##
## A folder slice whose drive stops answering once a file is open, while the start times of
## its traces are read: the file is left out in the drive's words. The reads fail in earnest
## (`utils/blindreads`); no hook of the program raises.
##
## Seen failing with the count of unread headers not asked: the file was judged by its keys
## and taken for one to slice ("a folder slice judged a file over headers it could not
## read: ", no reason to leave it out).

import std/[assertions, os, sequtils]
import parseSEG
import viewSEG/core/[cutfile, cutfolderjobs, cutgather, filesystem, jobs, shotlog]
from viewSEG/core/filejobs import indexCacheFile
from viewSEG/core/vendormaps import publishVendors
from utils/blindreads import Swapped, blindReads, forget
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import utils/waiting

const BaseUs = 1_772_323_200_000_000'i64 # the first start of `writeClockRecording`, UTC

var
  source, blind: string
  swapped: Swapped

proc deadDrive(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## The drive of `source` stops answering when its trace headers are about to be read, once
  ## the job holds it open.
  {.cast(gcsafe).}:
    if op == foHeaders and path.extractFilename == source.extractFilename and
        swapped.len == 0:
      swapped = blindReads(source, blind)

proc checked(jobs: Jobs; plan: FolderPlan): FolderFile =
  var flight = jobs.startFolder(plan, KnownFacts())
  doAssert waitUntil(flight.over(jobs)), "the job did not finish"
  let res = flight.take().res
  doAssert res.files.len == 1, $res.files
  res.files[0]

proc main*() =
  doAssert DefaultAccess == faUnmapped, "built without -d:parseSegUnmapped"
  let dir = getTempDir() / ("viewseg-cutfolderunread-" & $getCurrentProcessId())
  removeDir(dir)
  let folder = dir / "in"
  createDir(folder)
  defer: removeDir(dir)
  source = folder / "starts.sgd"
  blind = dir / "blind.sgd"
  writeClockRecording(source, toSeq(0..<9000).mapIt(clockStart(it)))
  copyFile(source, blind)
  # The job's open takes the index from its cache, so no trace header is in memory when the
  # pass asks for it.
  createDir(dir / "cache")
  var f = openSeismic(source, keys = true)
  f.saveIndex(indexCacheFile(dir / "cache", source))
  f.close()
  publishVendors(clockRegistry(dir / "maps"))
  defer: publishVendors(VendorRegistry())
  var m = initShotLogMap()
  m.hasHeader = false
  m.roles = @[crFileNumber, crTime]
  m.dateTimePattern = EpochMicros
  let rows = shots(parseShotLog("1," & $(BaseUs + 2_000_000) & "\n", m), m).rows
  let jobs = initJobs()
  let plan = FolderPlan(folder: folder, destFolder: dir / "out", rows: rows,
    opts: initCutOptions(1000.0), cacheDir: dir / "cache")
  let sound = checked(jobs, plan)
  doAssert sound.sliceable, sound.skip
  setFsHook(deadDrive)
  let dead = checked(jobs, plan)
  setFsHook(nil)
  doAssert swapped.len > 0, "no descriptor of the file was found"
  forget(swapped)
  doAssert dead.skip == driveWords(""),
    "a folder slice judged a file over headers it could not read: " & dead.skip

when isMainModule:
  main()
