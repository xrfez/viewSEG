## A stalled program grid folder must leave the first frame and the agent's
## grid search paths available.
## Runs alone: the first frame has a one-second deadline.
## Seen to fail: with the startup grid directory check routed through
## `fs.dirExists` so faultyfs could hold it, the first frame exceeded 1 s.

import std/[json, monotimes, options, os, tempfiles, times]
import utils/faultyfs
import viewSEG/core/state
import viewSEG/remote/tools
import viewSEG/ui/imgui/app

proc main*() =
  let dir = createTempDir("viewseg-grid-startup-", "")
  defer: removeDir(dir)
  let config = dir / "config"
  createDir(config)
  let programGrids = getAppDir() / "grids"
  faultyfs.install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  fault(programGrids, fkHang, {foStat})

  var
    firstFrame: Option[Duration]
    folders: seq[string]
    reported: JsonNode
  let started = getMonoTime()
  let code = run(RunOptions(persist: true, configDir: some(config), theme: forceDark,
    logDir: some(dir / "logs"), indexCacheDir: some(dir / "index"),
    assetDirs: some(newSeq[string]()), userThemeDir: some(dir / "themes"),
    onFrame: proc (f: FrameInfo) =
    if firstFrame.isNone:
      firstFrame = some(getMonoTime() - started)
      folders = f.core.gridFolders
      let reply = f.core.stateReport(Frontend(), """{"parts":["project"]}""")
      reported = parseJson(parseJson(reply)["content"][0]["text"].getStr)["project"]["gridFolders"]
    f.stop()))
  doAssert code == 0 and firstFrame.isSome, "startup did not draw a frame"
  doAssert firstFrame.get <= initDuration(seconds = 1),
    "first frame exceeded 1 s with a grid stat stalled"
  doAssert calls(foStat, programGrids) == 0, "startup statted a program grid folder"
  let expected = @[canonical(config / "default") / "grids", config / "grids", programGrids,
    getAppDir().parentDir / "grids"]
  doAssert folders == expected, "first-frame grid search paths: " & $folders
  doAssert reported == %expected, "agent grid search paths: " & $reported

when isMainModule: main()
