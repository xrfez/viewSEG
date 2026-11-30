## A keep writes what a save keeps only when the level admits it, without a window.
##
## At change, an agent's station move and trace rule are in effect and the document
## stays clean: the log says "for this run only" and the tool answer says it was not
## kept. At keep, the same move is in the document and the project needs a save.
## Subfolders at change are listed and not written. An agent's deletion of the chosen
## reference does not clear the kept choice; a window's does. Closing the project, or
## dropping below change, drops what was in effect only.
##
## Seen to fail: with `admitsKept` true for a change, "an agent's move at change was
## written" (the document held it and needed a save).

import std/[json, os, sequtils, strutils]
import viewSEG/core/[agentlevels, inbox, persist, references, state, stationmoves, tracerules]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

proc appIn(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))
  result.rememberFilesIn(dir)

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true
  false

proc answerOf(raw: string): JsonNode =
  parseJson(parseJson(raw)["content"][0]["text"].getStr)

proc agent(st: var AppState; fe: Frontend; command: JsonNode): JsonNode =
  var applied = false
  let raw = st.runCommand(fe, $command, applied)
  doAssert applied, $command & ": " & raw
  doAssert st.settle(busy(st, fe).len == 0), $command & ": " & $busy(st, fe)
  answerOf(raw)

proc openJob(st: var AppState; path: string) =
  st.apply Command(kind: ckNewProject, projectPath: path)
  doAssert st.settle(st.inProject), "the project was not opened: " & st.log[st.log.len - 1].text

proc moved(): JsonNode =
  %*{
    "kind": "station move", "moveLine": 100, "movePoint": 101, "moveIndex": 1,
    "moveX": 7000.0, "moveY": 1.0, "moveNote": "moved"}

proc main*() =
  withFixtures fx:
    let fe = Frontend()
    let cfg = fx.dir / "config"

    block moveAtChangeIsLiveOnly:
      var st = appIn(cfg)
      st.openJob(fx.dir / "change")
      st.agentLevel = alChange
      let answer = st.agent(fe, moved())
      doAssert st.stationMoves.len == 1, "the move is not in effect"
      doAssert st.project.doc.stationMoves.len == 0, "an agent's move at change was written"
      doAssert not st.needsSave(sdProject), "a move that was not kept needs a save"
      doAssert st.said("for this run only"), "the log did not say it is for this run only"
      doAssert answer.hasKey("kept") and not answer["kept"].getBool, $answer
      let rules = st.agent(fe, %*{
        "kind": "trace rule", "ruleLine": 1001, "rulePoint": 101, "ruleIndex": 1,
        "ruleComponent": 12, "ruleKind": "killed", "ruleOn": true, "ruleFrom": 1772323230})
      doAssert st.traceRules.len == 1 and st.project.doc.traceRules.len == 0,
        "an agent's rule at change was written"
      doAssert not st.needsSave(sdProject)
      doAssert rules.hasKey("kept") and not rules["kept"].getBool, $rules
      discard st.agent(fe, %*{"kind": "subfolders", "subfolders": true})
      doAssert st.includesSubfolders and not st.project.doc.includeSubfolders,
        "subfolders at change were written"
      doAssert not st.needsSave(sdProject), "subfolders at change dirtied the document"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      doAssert st.stationMoves.len == 0 and st.traceRules.len == 0,
        "closing the project left the overlay"
      st.shutdown()

    block moveAtKeepIsWritten:
      var st = appIn(cfg / "keep")
      st.agentLevel = alKeep
      st.openJob(fx.dir / "keep")
      let answer = st.agent(fe, moved())
      doAssert st.project.doc.stationMoves.len == 1, "a keep did not write the document"
      doAssert st.stationMoves.len == 1
      doAssert st.needsSave(sdProject), "a kept move does not need a save"
      doAssert st.said("in the project"), "the log did not say it is in the project"
      doAssert not answer.hasKey("kept"), $answer
      st.shutdown()

    block windowStillWritesAtChange:
      var st = appIn(cfg / "window")
      st.openJob(fx.dir / "window")
      st.agentLevel = alChange
      st.apply Command(kind: ckStationMove, moveLine: 1, movePoint: 2, moveIndex: 0,
        moveX: 3.0, moveY: 4.0)
      doAssert st.project.doc.stationMoves.len == 1, "a window's move at change was not written"
      doAssert st.needsSave(sdProject)
      st.shutdown()

    block dropBelowChange:
      var st = appIn(cfg / "drop")
      st.openJob(fx.dir / "drop")
      st.agentLevel = alChange
      discard st.agent(fe, moved())
      doAssert st.stationMoves.len == 1 and st.project.doc.stationMoves.len == 0
      st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert st.agentLevel == alLook
      doAssert st.stationMoves.len == 0, "dropping below change left the overlay"
      doAssert st.project.doc.stationMoves.len == 0
      st.shutdown()

    block agentDeleteLeavesTheKeptChoice:
      var st = appIn(cfg / "refs")
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      var made = GeneratedReference(name: "agent", law: rlLinear, f1Hz: 8, f2Hz: 40,
        durationMs: 200, dtMs: 2, amplitude: 1)
      st.apply Command(kind: ckGenerateReference, refGenerate: made)
      doAssert st.settle(st.references.entries.len >= 1), st.log[st.log.len - 1].text
      var id = ""
      for e in st.references.entries:
        if e.name == "agent": id = e.id
      doAssert id.len > 0
      st.apply Command(kind: ckSelectReference, refId: id)
      doAssert st.keptSettings.referenceId == id, "the window's choice was not kept"
      st.agentLevel = alChange
      discard st.agent(fe, %*{"kind": "delete reference", "refId": id})
      doAssert st.chosenReference.len == 0, "the deletion did not clear the live choice"
      doAssert st.keptSettings.referenceId == id, "an agent's delete cleared the kept choice"
      made.name = "window"
      st.apply Command(kind: ckGenerateReference, refGenerate: made)
      doAssert st.settle(st.references.entries.anyIt(it.name == "window")),
        st.log[st.log.len - 1].text
      var other = ""
      for e in st.references.entries:
        if e.name == "window": other = e.id
      doAssert other.len > 0
      st.apply Command(kind: ckSelectReference, refId: other)
      doAssert st.keptSettings.referenceId == other
      st.apply Command(kind: ckDeleteReference, refId: other)
      doAssert st.settle(st.chosenReference.len == 0)
      doAssert st.keptSettings.referenceId.len == 0,
        "a window's delete did not clear the kept choice"
      st.shutdown()

when isMainModule:
  main()
