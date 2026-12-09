## Pickers check their remembered folders off the UI thread. Project > Open uses
## a folder that answers in 50 ms. Each stalled Export settings check opens at
## the system default within the wait limit. With two checks still stalled,
## Export layout opens in its remembered folder with the proposed file name.
##
## Seen to fail with the synchronous check or with no wait limit:
## "picker start check exceeded 1.2 s". With late probes joined before they reply,
## the second stalled click exceeds 1.2 s. With the per-folder veto restored,
## "Export layout lost its remembered folder or proposed file name". Without waiting for a reply,
## "the quick check lost the remembered folder". Treating the ordinary proposal
## as explicit also loses the remembered folder.
##
## Runs alone: it bounds the time from the click to the dialog request (1.2 s).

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
  ## Checks that pickers probe independently and open within the wait limit.
  withFixtures fx:
    let config = fx.dir / "config"
    let folder = config / "remembered"
    let other = config / "layouts"
    createDir(folder)
    createDir(other)
    var settings = Settings(recentProjects: @[fx.dir / "last-project"])
    settings.pickerPlaces = @[PickerPlace(name: "openProject", folder: folder),
      PickerPlace(name: "exportSettings", folder: folder),
      PickerPlace(name: "exportLayout", folder: other)]
    writeFile(config / SettingsFileName, settingsDocument(settings))
    install()
    fault(folder, fkDelay, {foStat}, initDuration(milliseconds = 50))
    defer:
      setFsHook(nil)
      setIoHook(nil)

    let kinds = [dkOpenProject, dkExportSettings, dkExportSettings, dkExportLayout,
      dkExportSettings]
    let menus = ["Project", "Project", "Project", "Window", "Project"]
    let items = ["Open project...", "Export settings...", "Export settings...",
      "Export layout...", "Export settings..."]
    var asked = 0
    var menuFor = -1
    var itemFor = -1
    var clickedAt: MonoTime
    proc dialogs(kind: DialogKind; location: string): seq[string] =
      doAssert kind == kinds[asked], $kind
      let elapsed = getMonoTime() - clickedAt
      doAssert elapsed < initDuration(milliseconds = 1200),
        "picker start check exceeded 1.2 s: " & $elapsed
      case asked
      of 0:
        doAssert location == folder & DirSep, "the quick check lost the remembered folder"
      of 3:
        doAssert location == other / "viewSEG-layout.nif",
          "Export layout lost its remembered folder or proposed file name"
      else:
        doAssert location == "", "Export settings did not use the system default"
        doAssert caller(foStat, folder) != getThreadId(), "picker checked the folder on the UI thread"
        let expectedCalls = if asked == 4: 4 else: 1 + asked
        doAssert calls(foStat, folder) == expectedCalls,
          "wrong number of calls to the stalled folder"
      inc asked

    proc onFrame(f: FrameInfo) =
      if asked == kinds.len:
        f.stop()
      elif menuFor != asked:
        let menu = f.markOf("menu." & menus[asked])
        if menu.size.x > 0:
          if asked == 1:
            fault(folder, fkDelay, {foStat}, initDuration(seconds = 30))
          f.click(menu)
          menuFor = asked
      elif itemFor != asked:
        let item = f.markOf("menu." & items[asked])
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
    doAssert asked == kinds.len, "the clicks did not open all five dialogs"
    echo "tguipickerstall: ok"

when isMainModule:
  main()
