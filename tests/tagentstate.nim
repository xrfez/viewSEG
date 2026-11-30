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
      doAssert "refused at every level" in a["classes"]["write"].getStr, $a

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

when isMainModule:
  main()
