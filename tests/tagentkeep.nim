## A keep writes what a save keeps only when the level admits it, without a window.
##
## At change, an agent's station move and trace rule are in effect and the document
## stays clean: the log says "for this run only" and the tool answer says it was not
## kept. At keep, the same move is in the document and the project needs a save.
## Subfolders at change are listed and not written. An agent's deletion of the chosen
## reference does not clear the kept choice; a window's does. Closing the project, or
## dropping below change, drops what was in effect only.
##
## A window command is an edit of what is in effect, applied again to what a save
## writes. It does not copy the list in effect. An agent's move or rule below keep
## stays out of the file when the user adds another; forgetting one the user kept
## does not take it out of the file. The same for a plot role. Editing or removing
## an entry that is only in effect says it was not kept, because that entry is the
## agent's for this session.
##
## Seen to fail: with `admitsKept` true for a change, "an agent's move at change was
## written" (the document held it and needed a save). With a window command writing
## the list in effect into the document, "the file held the agent's move" (102 was
## saved, and 101 was gone after the agent's forget). With the saved role list
## assigned from the list in effect, "the file held the agent's role".

import std/[json, os, sequtils, strutils]
import viewSEG/core/[agentlevels, analysis, inbox, persist, references, state,
  stationmoves, tracerules]
import viewSEG/remote/tools
import utils/[fixtures, vibfiles, waiting]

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

proc moveCmd(line, x: float64; origin = coWindow; forget = false): Command =
  Command(kind: ckStationMove, origin: origin, moveLine: line, movePoint: 1,
    moveIndex: 0, moveX: x, moveY: 2.0, moveForget: forget)

proc ruleCmd(line: float64; origin = coWindow; forget = false): Command =
  Command(kind: ckTraceRule, origin: origin, ruleLine: line, rulePoint: 1,
    ruleIndex: 0, ruleComponent: 2, ruleKind: rkKilled, ruleOn: true,
    ruleAlways: true, ruleForget: forget)

proc savedFile(st: var AppState; dir: string): string =
  st.flushFiles()
  readFile(dir / "project.nif")

proc liveLines(st: AppState): seq[float64] =
  for m in st.stationMoves: result.add m.station.line

const
  FourLayout = "4/21.19.18.20"
  OtherLayout = "4/21.18.19.20"

proc openVib(st: var AppState; path: string): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  var at = -1
  doAssert st.settle((at = -1; (for i, s in st.sessions: (if s.path == path: at = i)); at >= 0) and
    st.panel(MainPanel).laidOut and st.shownFile(st.findPanel(MainPanel)) == at), path
  var base = 0
  for s in st.sessions:
    if s.path == path: base = s.base
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting)

proc swapRoles(st: var AppState; w: int; origin = coWindow) =
  var p = st.plots[w].params
  swap(p.roles.mass, p.roles.baseplate)
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: origin)
  doAssert st.settle(not st.plots[w].waiting)

proc rolesFromCodes(st: var AppState; w: int; origin = coWindow) =
  var p = st.plots[w].params
  p.roles = st.codeRoles(w)
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: origin)
  doAssert st.settle(not st.plots[w].waiting)

func hasLayout(choices: seq[string]; key: string): bool =
  for c in choices:
    if c.startsWith(key & " "): return true

func fileHasLayout(text, key: string): bool =
  for line in text.splitLines:
    if "vibRole" in line and (key & " ") in line: return true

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

    block windowAddDoesNotSaveTheAgentsMove:
      var st = appIn(cfg / "edit-move")
      st.openJob(fx.dir / "edit-move")
      st.apply moveCmd(8101, 11)
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      doAssert st.stationMoves.len == 2 and st.project.doc.stationMoves.len == 1
      st.apply moveCmd(8103, 13)
      let file = st.savedFile(fx.dir / "edit-move")
      doAssert "8101" in file and "8103" in file, "the file lost a kept move: " & file
      doAssert "8102" notin file, "the file held the agent's move"
      doAssert st.liveLines == @[8101.0, 8102.0, 8103.0], $st.liveLines
      st.shutdown()

    block windowAddKeepsWhatTheAgentForgot:
      var st = appIn(cfg / "forget-move")
      st.openJob(fx.dir / "forget-move")
      st.apply moveCmd(8101, 11)
      st.agentLevel = alChange
      st.apply moveCmd(8101, 0, coAgent, forget = true)
      doAssert st.stationMoves.len == 0 and st.project.doc.stationMoves.len == 1
      st.apply moveCmd(8103, 13)
      let file = st.savedFile(fx.dir / "forget-move")
      doAssert "8101" in file and "8103" in file, "the agent's forget was saved: " & file
      doAssert st.liveLines == @[8103.0], $st.liveLines
      st.shutdown()

    block windowAddDoesNotSaveTheAgentsRule:
      var st = appIn(cfg / "edit-rule")
      st.openJob(fx.dir / "edit-rule")
      st.apply ruleCmd(9101)
      st.agentLevel = alChange
      st.apply ruleCmd(9102, coAgent)
      st.apply ruleCmd(9103)
      let file = st.savedFile(fx.dir / "edit-rule")
      doAssert "9101" in file and "9103" in file, "the file lost a kept rule: " & file
      doAssert "9102" notin file, "the file held the agent's rule"
      doAssert st.traceRules.len == 3 and st.project.doc.traceRules.len == 2
      st.shutdown()

    block windowAddKeepsWhatTheAgentForgotRule:
      var st = appIn(cfg / "forget-rule")
      st.openJob(fx.dir / "forget-rule")
      st.apply ruleCmd(9101)
      st.agentLevel = alChange
      st.apply ruleCmd(9101, coAgent, forget = true)
      st.apply ruleCmd(9103)
      let file = st.savedFile(fx.dir / "forget-rule")
      doAssert "9101" in file and "9103" in file, "the agent's forget was saved: " & file
      doAssert st.traceRules.len == 1
      st.shutdown()

    block overlayOnlyMoveIsNotKept:
      var st = appIn(cfg / "only-move")
      st.openJob(fx.dir / "only-move")
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      st.apply moveCmd(8102, 99)
      let file = st.savedFile(fx.dir / "only-move")
      doAssert "8102" notin file, "an overlay-only move was saved"
      doAssert st.stationMoves.len == 1 and st.stationMoves[0].x == 99
      doAssert st.said("the entry is the agent's for this session")
      st.shutdown()

    block overlayOnlyRuleIsNotKept:
      var st = appIn(cfg / "only-rule")
      st.openJob(fx.dir / "only-rule")
      st.agentLevel = alChange
      st.apply ruleCmd(9102, coAgent)
      st.apply ruleCmd(9102, forget = true)
      let file = st.savedFile(fx.dir / "only-rule")
      doAssert "9102" notin file, "an overlay-only rule was saved"
      doAssert st.traceRules.len == 0
      doAssert st.said("the entry is the agent's for this session")
      st.shutdown()

    block undoWritesBothCopies:
      var st = appIn(cfg / "undo-move")
      st.openJob(fx.dir / "undo-move")
      st.apply moveCmd(8101, 11)
      doAssert st.undoKeptEdit()
      let file = st.savedFile(fx.dir / "undo-move")
      doAssert "8101" notin file, "undo left the move in the file"
      doAssert st.stationMoves.len == 0
      doAssert st.said("Undone in what is in effect and in what a save writes.")
      doAssert st.redoKeptEdit()
      let again = st.savedFile(fx.dir / "undo-move")
      doAssert "8101" in again, "redo did not write the move"
      doAssert st.stationMoves.len == 1
      st.shutdown()

    block undoLeavesAnAgentsEntryUnwritten:
      var st = appIn(cfg / "undo-agent")
      st.openJob(fx.dir / "undo-agent")
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      st.apply moveCmd(8102, 99)
      doAssert st.undoKeptEdit()
      let file = st.savedFile(fx.dir / "undo-agent")
      doAssert "8102" notin file, "undo wrote an agent's move"
      doAssert st.stationMoves.len == 1 and st.stationMoves[0].x == 12
      doAssert st.said("Undone in what is in effect only")
      doAssert st.redoKeptEdit()
      doAssert st.stationMoves[0].x == 99
      doAssert "8102" notin st.savedFile(fx.dir / "undo-agent")
      doAssert st.said("Done again in what is in effect only")
      st.shutdown()

    block windowAddDoesNotSaveTheAgentsRole:
      var st = appIn(cfg / "edit-role")
      st.openJob(fx.dir / "edit-role")
      let four = st.openVib(fx.vibFourSegy())
      st.swapRoles(four)
      st.agentLevel = alChange
      let other = st.openVib(fx.vibOtherFourSegy())
      st.swapRoles(other, coAgent)
      let long = st.openVib(fx.vibLongSegy())
      st.swapRoles(long)
      let file = st.savedFile(fx.dir / "edit-role")
      doAssert fileHasLayout(file, FourLayout), "the file lost a kept role: " & file
      doAssert not fileHasLayout(file, OtherLayout), "the file held the agent's role"
      doAssert "24/21.19.18.20" in file, "the file lost the later role"
      let live = st.vibRoleChoices
      doAssert hasLayout(live, FourLayout) and hasLayout(live, OtherLayout), $live
      doAssert live.anyIt(it.startsWith("24/")), $live
      st.shutdown()

    block windowAddKeepsWhatTheAgentForgotRole:
      var st = appIn(cfg / "forget-role")
      st.openJob(fx.dir / "forget-role")
      let four = st.openVib(fx.vibFourSegy())
      st.swapRoles(four)
      st.agentLevel = alChange
      st.rolesFromCodes(four, coAgent)
      let other = st.openVib(fx.vibOtherFourSegy())
      st.swapRoles(other)
      let file = st.savedFile(fx.dir / "forget-role")
      doAssert fileHasLayout(file, FourLayout), "the agent's forget was saved: " & file
      doAssert fileHasLayout(file, OtherLayout), "the later role was not saved"
      doAssert not hasLayout(st.vibRoleChoices, FourLayout), $st.vibRoleChoices
      doAssert hasLayout(st.vibRoleChoices, OtherLayout)
      st.shutdown()

    block overlayOnlyRoleIsNotKept:
      var st = appIn(cfg / "only-role")
      st.openJob(fx.dir / "only-role")
      st.agentLevel = alChange
      let other = st.openVib(fx.vibOtherFourSegy())
      st.swapRoles(other, coAgent)
      var p = st.plots[other].params
      p.roles.groundForcePolarity = poReversed
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[other].id, plotParams: p)
      doAssert st.settle(not st.plots[other].waiting)
      let file = st.savedFile(fx.dir / "only-role")
      doAssert not fileHasLayout(file, OtherLayout), "an overlay-only role was saved"
      doAssert hasLayout(st.vibRoleChoices, OtherLayout)
      doAssert st.said("the entry is the agent's for this session")
      doAssert st.undoKeptEdit()
      doAssert not fileHasLayout(st.savedFile(fx.dir / "only-role"), OtherLayout)
      doAssert st.said("Undone in what is in effect only")
      st.shutdown()

  when isMainModule:
    main()
