## The launch flag through the running frontend, headless: `--mcp-level` sets
## the live level, and a quit does not write that level into the settings file.
## The window's own place save may rewrite the file, so this checks the saved
## level, not the bytes. The byte-for-byte quit is `tagentlive`.
##
## Seen to fail: with the launch override not applied, the live level stayed
## keep (`alKeep`).
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[options, os, strutils, times]
import viewSEG/core/[agentlevels, persist, state]
import viewSEG/ui/imgui/app
import utils/fixtures

proc main*() =

  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var s = Settings(theme: "everforest-dark")
    let file = config / SettingsFileName
    writeFile(file, settingsDocument(s))
    var seen = alKeep
    var frames = 0
    proc onFrame(f: FrameInfo) =
      inc frames
      seen = f.core.agentLevel
      f.stop()
    let code = run(RunOptions(persist: true, configDir: some(config),
      logDir: some(config / "logs"), windowSize: (800, 600), theme: forceDark,
      userThemeDir: some(config / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      indexCacheDir: some(config / "cache"), onFrame: onFrame,
      agentLevel: some(alLook), quitDiskLimit: initDuration(seconds = 60)))
    doAssert code == 0, "run() exit code " & $code
    doAssert frames > 0, "the window never drew a frame"
    doAssert seen == alLook, "the flag did not set the live level (" & $seen & ")"
    let saved = readFile(file)
    doAssert "(level look)" notin saved, saved
    doAssert "(level keep)" in saved, saved

when isMainModule:
  main()
