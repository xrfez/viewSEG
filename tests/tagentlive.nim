## The live agent level, the settings field and the window command, without a
## window. The level round-trips through the settings file; a file that does
## not say it reads as keep; an agent command cannot set it, refused at the
## door in words; the launch override sets the live level and a quit leaves
## the settings file byte for byte as it was; a window command sets the live
## level and the one a save writes.
##
## Seen to fail: with the level not read back, `roundTrip` found it still keep;
## with the launch override not applied, `flagDoesNotWrite` found the live
## level still keep.
##
## The window's own place save can rewrite the settings file on a real quit, so
## the byte-for-byte check is this headless quit, which saves only when the
## kept settings changed.

import std/[json, os, strutils, times]
import viewSEG/core/[agentlevels, persist, settingsnif, state]
import viewSEG/remote/tools
import utils/fixtures

proc main*() =

  block roundTrip:
    var s = Settings()
    s.agent.level = alWrite
    var problems: seq[string]
    let back = readSettings(settingsDocument(s), "settings.nif", Settings(), problems)
    doAssert problems.len == 0, $problems
    doAssert back.agent.level == alWrite
    doAssert "(level write)" in settingsDocument(s)
    doAssert "(level keep)" in settingsDocument(Settings())

  block missingIsKeep:
    var problems: seq[string]
    let got = readSettings("(settings (version 1) (theme \"x\"))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0, $problems
    doAssert got.agent.level == alKeep and got.theme == "x"
    let bad = readSettings("(settings (version 1) (agent (level fly)))", "settings.nif",
      Settings(), problems)
    doAssert bad.agent.level == alKeep and problems.len > 0, $problems
    doAssert "look" in problems[0] and "write" in problems[0], problems[0]

  block agentCannotSetIt:
    var st = initAppState()
    var applied = false
    let answer = st.runCommand(Frontend(), """{"kind": "agent level", "agentLevel": "write"}""",
      applied)
    doAssert not applied
    doAssert "agent level" in answer and "may not" in answer, answer
    doAssert st.agentLevel == alKeep
    st.apply Command(kind: ckAgentLevel, origin: coAgent, agentLevel: alWrite)
    doAssert st.agentLevel == alKeep
    doAssert st.keptSettings.agent.level == alKeep
    discard st.shutdown(diskLimit = initDuration(seconds = 60))

  block windowSetsLiveAndKept:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      var s = Settings(theme: "nord")
      writeFile(dir / SettingsFileName, settingsDocument(s))
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))
      doAssert st.agentLevel == alKeep
      st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      doAssert st.agentLevel == alChange
      doAssert st.keptSettings.agent.level == alChange
      doAssert st.settings.agent.level == alChange
      discard st.shutdown(diskLimit = initDuration(seconds = 60))
      var problems: seq[string]
      let back = readSettings(readFile(dir / SettingsFileName), "settings.nif", Settings(),
        problems)
      doAssert problems.len == 0, $problems
      doAssert back.agent.level == alChange and back.theme == "nord"

  block flagDoesNotWrite:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      var s = Settings(theme: "nord")
      let file = dir / SettingsFileName
      writeFile(file, settingsDocument(s))
      let before = readFile(file)
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(file))
      doAssert st.agentLevel == alKeep
      st.useLiveAgentLevel(alLook)
      doAssert st.agentLevel == alLook
      doAssert st.keptSettings.agent.level == alKeep
      doAssert st.settings.agent.level == alKeep
      let answer = st.stateReport(Frontend(), """{"parts": ["program"]}""")
      let body = parseJson(parseJson(answer)["content"][0]["text"].getStr)
      doAssert body["program"]["agentLevel"].getStr == "look", answer
      discard st.shutdown(diskLimit = initDuration(seconds = 60))
      doAssert readFile(file) == before, "the launch override wrote the settings file"

when isMainModule:
  main()
