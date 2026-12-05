## A stalled program grid folder must leave the first frame and the agent's
## grid search paths available.
## Runs alone: the first frame has a one-second deadline.
## Seen to fail: when startup called `ctx.gridDirs` before the first frame,
## the injected platform directory probe held it past the one-second deadline.
## Calling `ctx.vendorMapSources` at startup or loading maps on the project-opening lane
## also held the first frame past that deadline.
## Preparing an unnamed folder on a later load attempted a write to an empty path.

import std/[atomics, json, monotimes, options, os, tempfiles, times]
import utils/faultyfs {.all.}
import viewSEG/core/state
from viewSEG/core/vendormaps import VendorReadmeName
import viewSEG/platform/paths
import viewSEG/remote/tools
import viewSEG/ui/imgui/app

var unnamedWrite: Atomic[bool]

proc namedWrites(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path.len == 0:
    unnamedWrite.store(true)
    raise newOSError(OSErrorCode(22))
  hookCall(op, path)

proc main*() =
  unnamedWrite.store(false)
  let dir = createTempDir("viewseg-grid-startup-", "")
  defer: removeDir(dir)
  let config = dir / "config"
  createDir(config)
  let program = dir / "bin"
  let programGrids = program / "grids"
  let programMaps = program / "vendormaps"
  createDir(programMaps)
  let mapFile = programMaps / "startup.nif"
  writeFile(mapFile, """
(.nif27)
(vendormap "startup" (version 1) (match (format segy))
  (target (kind binaryHeaderBytes) (name binaryInfo)
    (field interval (at 17) (enc u16))))
""")
  var ctx = currentContext()
  ctx.appDir = program
  ctx.env = proc (name: string): string = ""
  ctx.isDir = proc (path: string): bool = fs.dirExists(path)
  faultyfs.install()
  setFsHook(namedWrites)
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  fault(programGrids, fkDelay, {foStat}, initDuration(milliseconds = 1200))
  fault(programMaps, fkDelay, {foStat}, initDuration(milliseconds = 1200))

  var
    firstFrame: Option[Duration]
    folders: seq[string]
    reported: JsonNode
    mapLoaded: bool
  let started = getMonoTime()
  let code = run(RunOptions(persist: true, configDir: some(config), pathContext: some(ctx),
    theme: forceDark, prepareVendorFolder: programMaps,
    logDir: some(dir / "logs"), indexCacheDir: some(dir / "index"),
    assetDirs: some(newSeq[string]()), userThemeDir: some(dir / "themes"),
    onFrame: proc (f: FrameInfo) =
    if firstFrame.isNone:
      firstFrame = some(getMonoTime() - started)
      folders = f.core.gridFolders
      let reply = f.core.stateReport(Frontend(), """{"parts":["project"]}""")
      reported = parseJson(parseJson(reply)["content"][0]["text"].getStr)["project"]["gridFolders"]
      release(programMaps)
    for m in f.core.vendorLoad.maps:
      if m.file == mapFile: mapLoaded = true
    if mapLoaded or unnamedWrite.load or getMonoTime() - started >= initDuration(seconds = 5):
      f.stop()))
  doAssert code == 0 and firstFrame.isSome, "startup did not draw a frame"
  doAssert firstFrame.get <= initDuration(seconds = 1),
    "first frame exceeded 1 s with a grid or vendor stat stalled"
  doAssert calls(foStat, programGrids) == 0, "startup statted a program grid folder"
  let expected = @[canonical(config / "default") / "grids", config / "grids", programGrids,
    dir / "grids"]
  doAssert folders == expected, "first-frame grid search paths: " & $folders
  doAssert reported == %expected, "agent grid search paths: " & $reported
  doAssert not unnamedWrite.load, "a vendor reload must not prepare an unnamed folder"
  doAssert mapLoaded, "the program vendor map loads after the stalled folder answers"
  doAssert fileExists(programMaps / VendorReadmeName), "the vendor worker prepares the program folder"

when isMainModule: main()
