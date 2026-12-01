## The `agent` part of the `state` tool, and the sentences docs/agent-control.md
## says in the code's words.
##
## At each level the part names the level and three counts, which are worked out
## here from `NeedOf` and the two refused sets; the saved level appears only when
## it differs from the live one; `asks` is an empty list. The page holds the
## sentence an agent is told, the level choices as the window words them and the
## start flag.
##
## Seen to fail: with the part's `offeredNow` counting every class, the count at
## look was wrong; with `savedLevel` always given, the same-level check failed;
## with the page's "Settings > Agent" sentence edited, the page check failed.

import std/[json, os, strutils]
import viewSEG/core/[agentlevel, agentlevels, state]
import viewSEG/remote/tools
import viewSEG/view/agentwords
import utils/[chosenref, vibsynth, waiting]

proc body(answer: string): JsonNode =
  ## The JSON a tool's text holds.
  parseJson(parseJson(answer)["content"][0]["text"].getStr)

proc agentPart(st: AppState; fe: Frontend): JsonNode =
  st.stateReport(fe, """{"parts":["agent"]}""").body["agent"]

proc main*() =
  let fe = Frontend()

  block theCountsAtEachLevel:
    var st = initAppState()
    for level in AgentLevel:
      st.apply Command(kind: ckAgentLevel, agentLevel: level) # a window's: live and saved
      let a = st.agentPart(fe)
      var offered, refused = 0
      var higher: array[Need, int]
      for k in CommandKind:
        if k in FileRefusal or k in PreferenceRefusal: inc refused
        elif ord(NeedOf[k]) <= ord(level): inc offered
        else: inc higher[NeedOf[k]]
      doAssert a["level"].getStr == agentLevelWord(level), $a
      doAssert a["offeredNow"].getInt == offered, $a
      doAssert a["refusedAtEveryLevel"].getInt == refused, $a
      doAssert a["asks"].kind == JArray and a["asks"].len == 0, $a
      doAssert not a.hasKey("savedLevel"), $a
      var seen = 0
      for need in nLook .. nKeep:
        if ord(need) > ord(level):
          doAssert a["needHigherLevel"][needWord(need)].getInt == higher[need], $a
          inc seen
      doAssert a["needHigherLevel"].len == seen, $a
      doAssert a["classes"]["look"].getStr.startsWith($offeredCount(nLook) & " kind"), $a
      doAssert "allowed" in a["classes"]["look"].getStr, $a
      doAssert (level >= alChange) == ("allowed" in a["classes"]["change"].getStr), $a
      doAssert "asked first" in a["classes"]["write"].getStr, $a

  block theSavedLevelOnlyWhenItDiffers:
    var st = initAppState()
    st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
    st.useLiveAgentLevel(alLook) # the start flag: live only
    let a = st.agentPart(fe)
    doAssert a["level"].getStr == "look" and a["savedLevel"].getStr == "keep", $a
    st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
    doAssert not st.agentPart(fe).hasKey("savedLevel")

  block thePageSaysWhatTheCodeSays:
    let page = readFile(currentSourcePath().parentDir.parentDir / "docs" / "agent-control.md")
    let told = doorWords(ckProjectFolder, alChange, nKeep)
    doAssert told in page, told
    for level in AgentLevel:
      doAssert levelLine(level).replace(" (the default)", "") in page, levelLine(level)
    doAssert levelChip(alKeep).replace(agentLevelWord(alKeep), "<level>") in page
    doAssert "--mcp-level=look|change|keep|write" in page
    doAssert "`agent`" in page and "\"kept\": false" in page
    doAssert "`sweepDelaySamples`" in page and "`delayFails`" in page
    doAssert "no clear match" in page

  block anUnmeasuredDelayIsSaidInState:
    ## The state tool's plan names a delay that was not measured, not a sidelobe.
    ## Seen to fail: with `delay` left out of the plan JSON, the field was missing.
    let dir = getTempDir() / "viewseg-delay-state"
    createDir(dir)
    defer:
      if dirExists(dir):
        for kind, path in walkDir(dir):
          if kind != pcDir: removeFile(path)
        removeDir(dir)
    proc four(s: SynthSweep): array[4, seq[float32]] =
      let y = s.sweepRow
      [y, y, y, y]
    let plan = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000)
    let late = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000,
      delayMs: 2600)
    let planPath = dir / "plan.sgy"
    let latePath = dir / "late.sgy"
    writeVibSegy(planPath, four(plan), 1.0)
    writeVibSegy(latePath, four(late), 1.0)
    var st = initAppState()
    st.readyArchive(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: planPath)
    var planAt = -1
    doAssert st.settle((planAt = -1; (for i, s in st.sessions:
      (if s.path == planPath: planAt = i)); planAt >= 0)), planPath
    var planBase = 0
    for s in st.sessions:
      if s.path == planPath: planBase = s.base
    discard st.chooseStored(dir, planBase, "plan")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: latePath)
    var lateAt = -1
    doAssert st.settle((lateAt = -1; (for i, s in st.sessions:
      (if s.path == latePath: lateAt = i)); lateAt >= 0) and
      st.shownFile(st.findPanel(MainPanel)) == lateAt), latePath
    var lateBase = 0
    for s in st.sessions:
      if s.path == latePath: lateBase = s.base
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[lateBase])
    let w = st.plots.high
    doAssert st.settle(st.plots[w].result.gen > 0 and not st.plots[w].waiting)
    let plots = st.stateReport(fe, """{"parts":["plots"]}""").body["plots"]
    doAssert plots.len > 0, "no plot in state"
    let planJson = plots[^1]["plan"]
    doAssert planJson["compared"].getBool, $planJson
    doAssert planJson["delayFails"].getBool, $planJson
    doAssert planJson["delay"].getStr == "no clear match", $planJson["delay"]
    doAssert "1995" notin plots[^1]["verdictLine"].getStr
    doAssert "aligned" notin plots[^1]["verdictLine"].getStr
    let inside = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000,
      delayMs: 1990)
    let insidePath = dir / "inside.sgy"
    writeVibSegy(insidePath, four(inside), 1.0)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: insidePath)
    var insideAt = -1
    doAssert st.settle((insideAt = -1; (for i, s in st.sessions:
      (if s.path == insidePath: insideAt = i)); insideAt >= 0)), insidePath
    var insideBase = 0
    for s in st.sessions:
      if s.path == insidePath: insideBase = s.base
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[insideBase])
    let w2 = st.plots.high
    doAssert st.settle(st.plots[w2].result.gen > 0 and not st.plots[w2].waiting)
    let again = st.stateReport(fe, """{"parts":["plots"]}""").body["plots"]
    let measured = again[^1]["plan"]
    doAssert measured["delayFails"].getBool, $measured
    doAssert measured["delay"].kind == JFloat, $measured["delay"]
    doAssert abs(measured["delay"].getFloat - 1990) < 1, $measured["delay"]
    doAssert "1990" in again[^1]["verdictLine"].getStr, again[^1]["verdictLine"].getStr

when isMainModule:
  main()
