## Project > Open checks the remembered folder off the UI thread. A folder
## that answers in 50 ms is used. With a 30 s stall, two clicks send their own
## checks, then another opens at the system default without starting a third
## check. Another folder can still be checked.
##
## Seen to fail with the synchronous check or with no wait limit:
## "Project > Open exceeded 1.2 s". With late probes joined before they reply,
## the second stalled click exceeds 1.2 s. Without the per-folder limit,
## "wrong number of calls to the stalled folder". Without matching by folder,
## "another folder could not be checked". Without waiting for a reply,
## "the quick check lost the remembered folder". Treating the ordinary proposal
## as explicit also loses the remembered folder.

import std/[monotimes, options, os, times]
import viewSEG/core/[geometry, persist, state]
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures]

proc click(f: FrameInfo; r: Rect) =
  let at = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc main*() =
  withFixtures fx:
    let folder = fx.dir / "remembered"
    let other = fx.dir / "other"
    let config = fx.dir / "config"
    createDir(folder)
    createDir(other)
    createDir(config)
    writeFile(config / SettingsFileName, settingsDocument(
      Settings(recentProjects: @[fx.dir / "last-project"])))
    install()
    fault(folder, fkDelay, {foStat}, initDuration(milliseconds = 50))
    defer:
      setFsHook(nil)
      setIoHook(nil)

    var asked = 0
    var menuFor = -1
    var itemFor = -1
    var clickedAt: MonoTime
    proc dialogs(kind: DialogKind; location: string): seq[string] =
      doAssert kind == dkOpenProject, $kind
      let elapsed = getMonoTime() - clickedAt
      doAssert elapsed < initDuration(milliseconds = 1200),
        "Project > Open exceeded 1.2 s: " & $elapsed
      case asked
      of 0:
        doAssert location == folder & DirSep, "the quick check lost the remembered folder"
      of 1..3:
        doAssert location == "", "Project > Open did not use the system default"
        doAssert caller(foStat, folder) != getThreadId(), "picker checked the folder on the UI thread"
        doAssert calls(foStat, folder) == 1 + min(asked, 2),
          "wrong number of calls to the stalled folder"
      else:
        doAssert location == other & DirSep, "another folder could not be checked"
      inc asked

    proc onFrame(f: FrameInfo) =
      if asked == 5:
        f.stop()
      elif menuFor != asked:
        let menu = f.markOf("menu.Project")
        if menu.size.x > 0:
          case asked
          of 0:
            f.apply Command(kind: ckRememberPlace, placeName: "openProject", placePath: folder)
          of 1:
            fault(folder, fkDelay, {foStat}, initDuration(seconds = 30))
          of 4:
            f.apply Command(kind: ckRememberPlace, placeName: "openProject", placePath: other)
          else: discard
          f.click(menu)
          menuFor = asked
      elif itemFor != asked:
        let item = f.markOf("menu.Open project...")
        if item.size.x > 0:
          clickedAt = getMonoTime()
          f.click(item)
          itemFor = asked

    let code = run(RunOptions(maxFrames: 300, windowSize: (1400, 900), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"),
      userThemeDir: some(fx.dir / "themes"), dialogs: dialogs, onFrame: onFrame,
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"])))
    doAssert code == 0, "run() exit code " & $code
    doAssert asked == 5, "Project > Open did not open all five dialogs"
    echo "tguipickerstall: ok"

when isMainModule:
  main()
