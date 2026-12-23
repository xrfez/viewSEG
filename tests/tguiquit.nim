## The quit on a disk slow to write the settings, in the running frontend,
## headless: a setting changed just before the quit, and every file opened
## in the settings' folder taking 1.5 s (`tests/utils/faultyfs`). The quit
## waits for the write, and meanwhile the window goes on drawing frames
## that say what it waits for ("saving"), its events taken; once `run`
## returns, the setting is in the settings file.
##
## The quit's own limit on the disk (5 s) is lifted here (`quitDiskLimit`):
## a real `fsync` on a busy machine takes seconds, and a quit that gave up
## then left no settings file, and this test failed at random.
##
## Seen to fail: with the window left as it was during the wait (no `tick`
## given to `shutdown`), "no frame said it was saving". With a saving frame
## that raised still followed by another, the run is killed by signal 6
## (Dear ImGui: Forgot to call UpdatePlatformWindows() in main loop after
## EndFrame()) instead of returning 0.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[monotimes, options, os, strutils, times]
import viewSEG/core/[geometry, persist, state]
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures, waiting]

proc main*() =

  install()

  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var saving = 0 # frames that said so
    var stopping = false
    var stoppedAt: MonoTime
    let since = getMonoTime()
    proc onFrame(f: FrameInfo) =
      if stopping:
        if f.markOf("saving").size.x > 0: inc saving
      elif f.index >= 10 and f.core.panels[f.core.findPanel(MainPanel)].laidOut:
        fault(config, fkDelay, {foOpen}, delay = initDuration(milliseconds = 1500))
        var s = f.core.settings
        s.theme = "nord" # a theme there is: one that is not falls back to "" at once
        f.apply Command(kind: ckSettings, settings: s)
        stopping = true
        stoppedAt = getMonoTime()
        f.stop()
      elif overdue(f.index, 600, since):
        f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config),
      logDir: some(config / "logs"), openPaths: @[fx.surveySegy()], windowSize: (1280, 800),
      theme: forceDark, userThemeDir: some(config / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      indexCacheDir: some(config / "cache"), onFrame: onFrame,
      quitDiskLimit: initDuration(seconds = 60)))
    let took = getMonoTime() - stoppedAt
    fault(config, fkNone)
    doAssert code == 0, "run() exit code " & $code
    doAssert stopping, "the setting was never changed"
    doAssert "(theme \"nord\")" in readFile(config / SettingsFileName),
      "the setting is not in the settings file"
    doAssert saving > 0, "no frame said it was saving (the quit took " &
      $took.inMilliseconds & " ms)"
    doAssert uiCalls().len == 0, "the UI thread called the file system:\n" &
      uiCalls().join("\n")
    echo "tguiquit: the quit waited ", took.inMilliseconds, " ms for the settings, ", saving,
      " frames saying so"

    # A hook that raises in the first saving frame: the quit still ends, and
    # the write is waited for. Another saving frame after that raise aborts.
    let config2 = fx.dir / "raise"
    createDir(config2)
    var raised = 0
    var stopping2 = false
    let since2 = getMonoTime()
    proc raising(f: FrameInfo) =
      if f.markOf("saving").size.x > 0:
        inc raised
        raise newException(ValueError, "saving frame failed")
      elif f.index >= 10 and f.core.panels[f.core.findPanel(MainPanel)].laidOut:
        fault(config2, fkDelay, {foOpen}, delay = initDuration(milliseconds = 1500))
        var s = f.core.settings
        s.theme = "nord"
        f.apply Command(kind: ckSettings, settings: s)
        stopping2 = true
        f.stop()
      elif overdue(f.index, 600, since2):
        f.stop()
    let code2 = run(RunOptions(persist: true, configDir: some(config2),
      logDir: some(config2 / "logs"), openPaths: @[fx.surveySegy()], windowSize: (1280, 800),
      theme: forceDark, userThemeDir: some(config2 / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      indexCacheDir: some(config2 / "cache"), onFrame: raising,
      quitDiskLimit: initDuration(seconds = 60)))
    fault(config2, fkNone)
    doAssert code2 == 0, "a raising saving frame did not end normally: exit " & $code2
    doAssert stopping2, "the setting was never changed"
    doAssert raised == 1, "saving frames after the raise: " & $raised
    doAssert "(theme \"nord\")" in readFile(config2 / SettingsFileName),
      "the setting is not in the settings file"
    echo "tguiquit: a raising saving frame ended normally, one frame"

when isMainModule:
  main()
