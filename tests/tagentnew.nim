## An agent's New copies the arrangement the frontend has now, not the copy last reported,
## on both paths that apply it: Allow once (`takeAsks`) and a grant already given
## (`runCommand`). Empty text, or no hook, leaves the copy the state already has.
##
## Seen to fail: with New reading `state.arrangement` and not the live hook, "Allow once
## saved the lagging arrangement" and "the grant saved the lagging arrangement". With empty
## text copied over the state's, "empty text replaced the arrangement". With a nil hook
## called, the run dies instead of "a nil hook left the state's arrangement".

import std/[json, options, os, strutils]
import viewSEG/core/[agentask, layouts, project, state]
import viewSEG/remote/[control, tools]
import utils/[fixtures, waiting]

const
  Lagging = "[Window][Lagging]\nPos=1,1\nSize=10,10\nCollapsed=0\n\n"
  OnceLive = "[Docking][Once]\nPos=2,2\nSize=20,20\n\n"
  GrantLive = "[Docking][Grant]\nPos=3,3\nSize=30,30\n\n"
  KeptText = "[Docking][Kept]\nPos=4,4\nSize=40,40\n\n"
  NilKept = "[Docking][NilKept]\nPos=5,5\nSize=50,50\n\n"

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc layoutOf(dir: string): string =
  var problems: seq[string] = @[]
  readLayout(readFile(dir / ProjectLayoutName), ProjectLayoutName, problems).imgui

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.keepDefaultProjectIn(config)
    st.openDefaultProject()
    doAssert st.settled(st.inProject and st.jobs.active.len == 0)
    st.relaunchOnProjectChange(false)
    st.askBeforeLeaving(false)
    st.useLiveAgentLevel(alWrite)
    st.apply Command(kind: ckLayout, arrangement: Lagging)
    var live = OnceLive
    var fe = Frontend(arrangement: proc (): string = live)
    var control: AgentControl

    let onceDir = fx.dir / "Once"
    var applied = false
    let asked = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": onceDir,
      "projectName": "Once"}), applied)
    doAssert not applied and "asked" in asked, "Allow once was not asked: " & asked
    doAssert st.openAsks.len == 1, "no ask was parked"
    doAssert st.answer(st.openAsks[0].id, aaOnce).len == 0
    control.serve(st, fe)
    doAssert st.settled(dirExists(onceDir) and fileExists(onceDir / ProjectLayoutName) and
      st.project.dir.endsWith("/Once") and st.projectOpening.len == 0 and
      st.jobs.active.len == 0), "Allow once did not make the project"
    let onceText = layoutOf(onceDir)
    doAssert OnceLive in onceText, "Allow once saved the lagging arrangement: " & onceText
    doAssert Lagging notin onceText, "Allow once kept the lag: " & onceText

    live = GrantLive
    let grantDir = fx.dir / "Grant"
    applied = false
    let parked = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": grantDir,
      "projectName": "bad/name"}), applied)
    doAssert not applied and "asked" in parked, "the grant was not asked: " & parked
    doAssert st.answer(st.openAsks[0].id, aaRun).len == 0
    control.serve(st, fe)
    doAssert st.settled(st.jobs.active.len == 0)
    doAssert not dirExists(grantDir), "a name with '/' was made"
    live = GrantLive & "[Window][Applied]\n"
    applied = false
    let granted = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": grantDir,
      "projectName": "Grant"}), applied)
    doAssert applied, "the grant did not apply: " & granted
    doAssert st.settled(fileExists(grantDir / ProjectLayoutName) and
      st.project.dir.endsWith("/Grant") and st.projectOpening.len == 0 and
      st.jobs.active.len == 0), "the grant did not make the project: " & granted
    let grantText = layoutOf(grantDir)
    doAssert "Applied" in grantText, "the grant saved the lagging arrangement: " & grantText
    doAssert Lagging notin grantText and OnceLive notin grantText, grantText

    let emptyDir = fx.dir / "Empty"
    applied = false
    let emptyAsk = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": emptyDir,
      "projectName": "bad/name"}), applied)
    doAssert not applied and "asked" in emptyAsk, "empty was not asked: " & emptyAsk
    doAssert st.answer(st.openAsks[0].id, aaRun).len == 0
    control.serve(st, fe)
    doAssert not dirExists(emptyDir), "a name with '/' was made for empty"
    st.apply Command(kind: ckLayout, arrangement: KeptText)
    live = ""
    applied = false
    let emptied = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": emptyDir,
      "projectName": "Empty"}), applied)
    doAssert applied, "empty text was not applied under the grant: " & emptied
    doAssert st.settled(fileExists(emptyDir / ProjectLayoutName) and
      st.project.dir.endsWith("/Empty") and st.projectOpening.len == 0 and
      st.jobs.active.len == 0), emptied
    let emptyText = layoutOf(emptyDir)
    doAssert KeptText in emptyText, "empty text replaced the arrangement: " & emptyText

    let nilDir = fx.dir / "NilKept"
    applied = false
    let nilAsk = st.runCommand(fe, $(%*{"kind": "new project", "projectPath": nilDir,
      "projectName": "bad/name"}), applied)
    doAssert not applied and "asked" in nilAsk, "nil was not asked: " & nilAsk
    doAssert st.answer(st.openAsks[0].id, aaRun).len == 0
    control.serve(st, fe)
    doAssert not dirExists(nilDir), "a name with '/' was made for nil"
    st.apply Command(kind: ckLayout, arrangement: NilKept)
    let bare = Frontend()
    applied = false
    let niled = st.runCommand(bare, $(%*{"kind": "new project", "projectPath": nilDir,
      "projectName": "NilKept"}), applied)
    doAssert applied, "a nil hook did not apply: " & niled
    doAssert st.settled(fileExists(nilDir / ProjectLayoutName)), niled
    let nilText = layoutOf(nilDir)
    doAssert NilKept in nilText, "a nil hook did not keep the state's arrangement: " & nilText
    discard st.shutdown()
    echo "tagentnew: ok"

when isMainModule:
  main()
