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
## With the unaligned report's match number kept, the late sweeps' `alignment.match`
## is a number, not null. With a different sweep still reporting its alignment shift,
## `alignment.shiftMs` and `alignment.match` are numbers, not null.
## With the old write-class sentence, the write approval wording check failed.

import std/[json, os, strutils]
import viewSEG/core/[agentlevel, agentlevels, state]
import viewSEG/remote/tools
import viewSEG/view/agentwords
import utils/[chosenref, vibsynth, waiting]

proc body(answer: string): JsonNode =
  ## The JSON a tool's text holds.
  parseJson(parseJson(answer)["content"][0]["text"].getStr)

proc seen(st: AppState): string =
  ## What a failed wait needs: the files open, the plots, the jobs still running and the log.
  result = "files:"
  for s in st.sessions: result.add " " & s.path.extractFilename
  result.add "\nplots:"
  for p in st.plots: result.add " (gen " & $p.result.gen & ", waiting " & $p.waiting & ")"
  result.add "\nactive jobs:"
  for j in st.jobs.active: result.add " [" & j.spec.title & " " & $j.state & "]"
  for e in st.log: result.add "\n  " & e.text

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
      let writeClass = $classCount(nWrite) & " kinds have the write class. They need write and " &
        "the user's approval in Messages. A run grant covers the same kind of write into the " &
        "same folder."
      doAssert a["classes"]["write"].getStr == writeClass, "state should explain write approval"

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
    defer:
      discard st.shutdown()
      if dirExists(dir):
        for kind, path in walkDir(dir):
          if kind != pcDir: removeFile(path)
        removeDir(dir)
    st.readyArchive(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: planPath)
    var planAt = -1
    doAssert st.settle((planAt = -1; (for i, s in st.sessions:
      (if s.path == planPath: planAt = i)); planAt >= 0)), planPath & " not shown; " & st.seen
    var planBase = 0
    for s in st.sessions:
      if s.path == planPath: planBase = s.base
    discard st.chooseStored(dir, planBase, "plan")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: latePath)
    var lateAt = -1
    doAssert st.settle((lateAt = -1; (for i, s in st.sessions:
      (if s.path == latePath: lateAt = i)); lateAt >= 0) and
      st.shownFile(st.findPanel(MainPanel)) == lateAt), latePath & " not shown; " & st.seen
    var lateBase = 0
    for s in st.sessions:
      if s.path == latePath: lateBase = s.base
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[lateBase])
    let w = st.plots.high
    doAssert st.settle(st.plots[w].result.gen > 0 and not st.plots[w].waiting),
      "the plot did not end; " & st.seen
    let plots = st.stateReport(fe, """{"parts":["plots"]}""").body["plots"]
    doAssert plots.len > 0, "no plot in state"
    let planJson = plots[^1]["plan"]
    doAssert planJson["compared"].getBool, $planJson
    doAssert planJson["delayFails"].getBool, $planJson
    doAssert planJson["delay"].getStr == "no clear match", $planJson["delay"]
    let sentence = "the aux reference does not match the project's reference within " &
      "2 s: the sweep did not start at the planned time, or it is not the planned sweep"
    doAssert plots[^1]["verdictLine"].getStr == "✗ FAIL: " & sentence,
      plots[^1]["verdictLine"].getStr
    doAssert planJson["sweep"].getStr == sentence, planJson["sweep"].getStr
    doAssert planJson["limits"].len == 0, $planJson["limits"]
    doAssert plots[^1]["qcLimits"].len == 0, $plots[^1]["qcLimits"]
    doAssert not plots[^1].hasKey("windowStats"), $plots[^1].hasKey("windowStats")
    doAssert "pilot" notin ($plots[^1]).toLowerAscii, $plots[^1]
    doAssert planJson.hasKey("ownRecord") and not planJson.hasKey("ownPilot"), $planJson
    doAssert "1995" notin plots[^1]["verdictLine"].getStr
    doAssert "aligned" notin plots[^1]["verdictLine"].getStr
    doAssert "the last" notin plots[^1]["verdictLine"].getStr
    for plot in plots[^1]["plots"]:
      for c in plot["curves"]:
        let name = c["name"].getStr
        doAssert "stored reference" notin name and "against the stored reference" notin name,
          name
    proc openLate(s: SynthSweep; name: string): JsonNode =
      let path = dir / name
      writeVibSegy(path, four(s), 1.0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      var at = -1
      doAssert st.settle((at = -1; (for i, ses in st.sessions:
        (if ses.path == path: at = i)); at >= 0)), path & " not shown; " & st.seen
      var base = 0
      for ses in st.sessions:
        if ses.path == path: base = ses.base
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
      let w = st.plots.high
      doAssert st.settle(st.plots[w].result.gen > 0 and not st.plots[w].waiting),
        "the plot did not end; " & st.seen
      st.stateReport(fe, """{"parts":["plots"]}""").body["plots"][^1]
    for (s, name) in [
        (SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000, delayMs: 2050),
          "late2050.sgy"),
        (SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000, delayMs: 3000),
          "late3000.sgy"),
        (SynthSweep(f0: 8, f1: 80, seconds: 12, tailS: 0.001, amp: 1000), "twelve.sgy")]:
      let win = openLate(s, name)
      doAssert win["verdictLine"].getStr == "✗ FAIL: " & sentence, name & " " &
        win["verdictLine"].getStr
      doAssert win["plan"]["delay"].getStr == "no clear match", name
      # the stored reference's place is unaligned, with no match number (null)
      doAssert win["alignment"]["kind"].getStr == "unaligned", $win["alignment"]
      doAssert win["alignment"]["match"].kind == JNull, $win["alignment"]
      doAssert win["qcLimits"].len == 0, name
      doAssert not win.hasKey("windowStats"), name
    let zero = openLate(SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000),
      "zero.sgy")
    doAssert zero["verdict"].getStr == "pass", zero["verdictLine"].getStr
    doAssert zero["plan"]["delay"].kind == JFloat, $zero["plan"]["delay"]
    doAssert zero["alignment"]["words"].getStr.startsWith(
      "the project's reference aligned to the aux reference: "), $zero["alignment"]
    doAssert "pilot" notin ($zero).toLowerAscii, $zero
    doAssert "the delay is 0" in zero["plan"]["sweep"].getStr, zero["plan"]["sweep"].getStr
    doAssert "after lining up" notin zero["verdictLine"].getStr, zero["verdictLine"].getStr
    let half = openLate(SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000,
      delayMs: 0.5), "half.sgy")
    doAssert half["plan"]["shiftMs"].kind == JFloat, $half["plan"]
    doAssert half["verdictLine"].getStr.startsWith("✗ FAIL: the sweep started 0.5 ms late"),
      half["verdictLine"].getStr
    doAssert "after lining up by 0.5 ms" in half["verdictLine"].getStr, half["verdictLine"].getStr
    # a different sweep: the delay is measured, not said, and the alignment numbers are null
    let other = openLate(SynthSweep(f0: 8, f1: 44, seconds: 5, tailS: 5.001, amp: 1000),
      "other.sgy")
    doAssert other["plan"]["sweepFails"].getBool, $other["plan"]
    doAssert "lining up" notin other["verdictLine"].getStr, other["verdictLine"].getStr
    doAssert "ms earlier" notin other["verdictLine"].getStr and
      "ms later" notin other["verdictLine"].getStr, other["verdictLine"].getStr
    doAssert other["alignment"]["shiftMs"].kind == JNull, $other["alignment"]
    doAssert other["alignment"]["match"].kind == JNull, $other["alignment"]
    doAssert other["plan"]["shiftMs"].kind == JNull, $other["plan"]
    doAssert other["plan"]["delay"].kind == JNull, $other["plan"]
    doAssert "aligned to the aux reference" notin other["alignment"]["words"].getStr,
      $other["alignment"]
    let inside = SynthSweep(f0: 8, f1: 80, seconds: 10, tailS: 0.001, amp: 1000,
      delayMs: 1990)
    let insidePath = dir / "inside.sgy"
    writeVibSegy(insidePath, four(inside), 1.0)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: insidePath)
    var insideAt = -1
    doAssert st.settle((insideAt = -1; (for i, s in st.sessions:
      (if s.path == insidePath: insideAt = i)); insideAt >= 0)),
      insidePath & " not shown; " & st.seen
    var insideBase = 0
    for s in st.sessions:
      if s.path == insidePath: insideBase = s.base
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[insideBase])
    let w2 = st.plots.high
    doAssert st.settle(st.plots[w2].result.gen > 0 and not st.plots[w2].waiting),
      "the plot did not end; " & st.seen
    let again = st.stateReport(fe, """{"parts":["plots"]}""").body["plots"]
    let measured = again[^1]["plan"]
    doAssert measured["delayFails"].getBool, $measured
    doAssert measured["delay"].kind == JFloat, $measured["delay"]
    doAssert abs(measured["delay"].getFloat - 1990) < 1, $measured["delay"]
    doAssert again[^1]["verdictLine"].getStr.startsWith("✗ FAIL: the sweep started"),
      again[^1]["verdictLine"].getStr
    doAssert "1990" in again[^1]["verdictLine"].getStr, again[^1]["verdictLine"].getStr
    doAssert "after lining up" in again[^1]["verdictLine"].getStr, again[^1]["verdictLine"].getStr

when isMainModule:
  main()
