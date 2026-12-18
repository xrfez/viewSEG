## A keep writes what a save keeps only when the level admits it, without a window.
##
## At change, the door refuses a keep: it needs keep. Applied as an agent command,
## a station move and a trace rule are in effect and the document stays clean: the
## log says "for this run only". At keep, the same move given through the door is
## in the document and the project needs a save.
## Subfolders at change are listed and not written. Deleting a reference requires keep.
## A temporary reference or role choice expires when the project closes or the level
## drops below change. Use in References replaces the temporary selection and saves
## the new one in the project.
##
## A name pattern, a text or binary header, a project's auxiliary mark and a
## sensor follow that: at change the door refuses them, and applied as an agent
## command they are in effect, the project and settings files unchanged. At keep
## they are written. A window edit afterwards does not write the agent's entry. At
## look they are refused. A shot-log layout at change is in effect only and is
## not written into the settings. Removing, clearing or remapping a shot log,
## editing a cell, and undoing or redoing that edit, and a project folder or
## coordinate system, are refused below keep: each changes what the project is,
## and an overlay would disagree with files then read from disk. A vibrator QC
## profile or its weights at change are in effect and not stored; at keep they
## are stored in the project document, as a window's are. Dropping below change
## restores the project's reference and plot roles and drops these overlays.
##
## A window command is an edit of what is in effect, applied again to what a save
## writes. It does not copy the list in effect. An agent's move or rule below keep
## stays out of the records database when the user adds another; forgetting one the
## user kept does not take it out of the database. A window role or polarity edit
## saves the displayed choice for that layout alone, even after a temporary swap.
## Roles from the codes removes the choice for that layout. A project that
## cannot be written is not opened, so it shows no lists and takes no edits.
##
## Seen to fail: with `admitsKept` true for a change, "an agent's move at change was
## written" (the document held it and needed a save). With a window command writing
## the list in effect into the document, "the records database held the agent's move"
## (102 was stored, and 101 was gone after the agent's forget). With `writeLists`
## sending the lists in effect, the same "the records database held the agent's
## move". With the saved role list assigned from the list in effect, "the file
## held the agent's role". With an agent's vibrator profile at change refused
## instead of held, `hasVibProfileInEffect` (the profile was not in effect). With
## `applyEdit` not marking an edit that is absent from what a save writes, "a save
## of an overlay-only pattern at keep was not marked".
##
## Keeping equal choices failed "redundant override". Ignoring temporary roles failed
## "temporary roles missing". Leaving the reference in place below change failed
## "look kept the override".
## Treating a role edit as a keep failed "temporary roles saved". Skipping the override
## update for a window selection failed "window left an override".
## Refusing to save a layout found only in the temporary list lost the window swap.
## Treating an already absent saved role as an agent entry after Roles from the codes
## failed "roles from the codes reported an agent entry".
## Saving the live list when the saved role list was empty failed
## "window edit saved the other layout or lost the edited choice: weSwap".
## Clearing only the live id on deletion failed "deleted reference survived restart".
## Clearing every saved id on deletion failed "unrelated choice lost". Clearing the live
## selection unconditionally failed "deleted id hidden by a temporary selection".

import std/[assertions, json, options, os, sequtils, strutils]
import viewSEG/core/[agentlevels, analysis, edits, inbox, outputnames, outputtext,
  persist, project, references, shotlayout, state, stationmoves, tracerules,
  vibfolderconf, vibprofile]
import viewSEG/core/app/vibchoices
import viewSEG/core/records/liststore
import viewSEG/remote/[schema, tools]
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

proc agentCmd(command: JsonNode): Command =
  ## The same command, as an agent would give it, for a direct `apply`. The door
  ## refuses a keep below keep; the handler still holds it for the session.
  var kind: CommandKind
  let why = kindOf(command, kind)
  doAssert why.len == 0, why
  result = newCommand(kind)
  result.origin = coAgent
  var problems: seq[string]
  decodeFields(command, result, problems)
  doAssert problems.len == 0, $problems

proc doorRefusesKeep(st: var AppState; fe: Frontend; command: JsonNode) =
  var applied = false
  let raw = st.runCommand(fe, $command, applied)
  doAssert not applied, $command & ": " & raw
  doAssert "needs keep" in raw, $command & ": " & raw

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

proc lineIn(moves: StationMoves; line: float64): bool =
  for m in moves:
    if m.station.line == line: return true

proc ruleIn(rules: TraceRules; line: float64): bool =
  for r in rules:
    if r.station.line == line: return true

proc settingsText(st: var AppState; dir: string): string =
  st.flushFiles()
  let path = dir / SettingsFileName
  if fileExists(path): readFile(path) else: ""

proc patternOf(name: string): OutputPattern =
  OutputPattern(name: name, separator: nsDot, parts: @[
    NamePart(kind: npSrcLine), NamePart(kind: npStem)])

proc gridLayout(): ShotLayout =
  ShotLayout(columns: @[ShotColumnLayout(name: "shot point", width: 12.5),
    ShotColumnLayout(name: "sequence", hidden: true)])

const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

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

proc generate(st: var AppState; name: string): string =
  let made = GeneratedReference(name: name, law: rlLinear, f1Hz: 8, f2Hz: 40,
    durationMs: 200, dtMs: 2, amplitude: 1)
  st.apply Command(kind: ckGenerateReference, refGenerate: made)
  doAssert st.settle(st.references.entries.anyIt(it.name == name)), st.log[st.log.len - 1].text
  for entry in st.references.entries:
    if entry.name == name: return entry.id

proc main*() =
  withFixtures fx:
    let fe = Frontend()
    let cfg = fx.dir / "config"

    block moveAtChangeIsLiveOnly:
      var st = appIn(cfg)
      st.openJob(fx.dir / "change")
      st.agentLevel = alChange
      st.doorRefusesKeep(fe, moved())
      st.apply agentCmd(moved())
      doAssert st.stationMoves.len == 1, "the move is not in effect"
      doAssert st.project.doc.stationMoves.len == 0, "an agent's move at change was written"
      doAssert not st.needsSave(sdProject), "a move that was not kept needs a save"
      doAssert st.said("for this run only"), "the log did not say it is for this run only"
      doAssert st.takeNotKept
      let rule = %*{
        "kind": "trace rule", "ruleLine": 1001, "rulePoint": 101, "ruleIndex": 1,
        "ruleComponent": 12, "ruleKind": "killed", "ruleOn": true, "ruleFrom": 1772323230}
      st.doorRefusesKeep(fe, rule)
      st.apply agentCmd(rule)
      doAssert st.traceRules.len == 1 and st.project.doc.traceRules.len == 0,
        "an agent's rule at change was written"
      doAssert not st.needsSave(sdProject)
      doAssert st.takeNotKept
      discard st.agent(fe, %*{"kind": "subfolders", "subfolders": true})
      doAssert st.includesSubfolders and not st.project.doc.includeSubfolders,
        "subfolders at change were written"
      doAssert not st.needsSave(sdProject), "subfolders at change dirtied the document"
      let db = st.recordsFile
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      doAssert st.stationMoves.len == 0 and st.traceRules.len == 0,
        "closing the project left the overlay"
      st.shutdown()
      let gone = readListsAt(db)
      doAssert gone.moves.len == 0 and gone.rules.len == 0,
        "an agent's move at change was written to the records database"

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
      let db = st.recordsFile
      st.shutdown()
      doAssert lineIn(readListsAt(db).moves, 100),
        "a kept move was not in the records database"

    block windowStillWritesAtChange:
      var st = appIn(cfg / "window")
      st.openJob(fx.dir / "window")
      st.agentLevel = alChange
      st.apply Command(kind: ckStationMove, moveLine: 1, movePoint: 2, moveIndex: 0,
        moveX: 3.0, moveY: 4.0)
      doAssert st.project.doc.stationMoves.len == 1, "a window's move at change was not written"
      doAssert st.needsSave(sdProject)
      let db = st.recordsFile
      st.shutdown()
      doAssert lineIn(readListsAt(db).moves, 1),
        "a window's move was not in the records database"

    block dropBelowChange:
      var st = appIn(cfg / "drop")
      st.openJob(fx.dir / "drop")
      st.agentLevel = alChange
      st.doorRefusesKeep(fe, moved())
      st.apply agentCmd(moved())
      doAssert st.stationMoves.len == 1 and st.project.doc.stationMoves.len == 0
      st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert st.agentLevel == alLook
      doAssert st.stationMoves.len == 0, "dropping below change left the overlay"
      doAssert st.project.doc.stationMoves.len == 0
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).moves.len == 0,
        "dropping below change left a move in the records database"

    block matchingChoices:
      var choices = VibChoices()
      choices.choose("first", "first")
      choices.setRoles(@["layout"], @["layout"])
      doAssert choices.effectiveReference("second") == "second" and
        choices.roleOverride.isNone, "redundant override"

    block temporaryChoices:
      let job = fx.dir / "choices"
      let dir = cfg / "choices"
      var st = appIn(dir)
      st.openJob(job)
      doAssert st.settle(st.referencesLoaded)
      let first = st.generate("first")
      let second = st.generate("second")
      st.apply Command(kind: ckSelectReference, refId: first)
      st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile(referenceId: first))
      let w = st.openVib(fx.vibFourSegy())
      for level in [alChange, alKeep, alWrite]:
        st.useLiveAgentLevel(level)
        discard st.agent(fe, %*{"kind": "select reference", "refId": second})
        st.swapRoles(w, coAgent)
        doAssert st.chosenReference == second, "temporary reference missing"
        doAssert st.project.doc.referenceId == first, "temporary reference saved"
        doAssert st.vibRoleChoices.len == 1, "temporary roles missing"
        doAssert st.project.doc.vibRoles.len == 0, "temporary roles saved"
        let folder = st.vibQcConfig
        doAssert folder.ask.referenceId == second and folder.ask.layouts == st.vibRoleChoices
        if level == alChange:
          st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
        else:
          st.useLiveAgentLevel(alLook)
        doAssert st.chosenReference == first, "look kept the override"
        doAssert st.vibRoleChoices.len == 0, "look kept the roles"
      st.useLiveAgentLevel(alKeep)
      st.swapRoles(w, coAgent)
      discard st.agent(fe, %*{"kind": "select reference", "refId": ""})
      doAssert st.chosenReference.len == 0 and st.project.doc.referenceId == first
      doAssert st.vibQcConfig.profile.referenceId == first
      st.apply Command(kind: ckSelectReference, refId: second)
      doAssert st.chosenReference == second, "window left an override"
      doAssert st.vibRoleChoices.len == 1, "reference choice reset the roles"
      st.shutdown()
      var back = appIn(dir)
      back.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert back.settle(back.inProject)
      doAssert back.chosenReference == second, "window choice lost on restart"
      doAssert back.vibRoleChoices.len == 0, "temporary roles survived restart"
      let v = back.openVib(fx.vibFourSegy())
      back.swapRoles(v)
      back.useLiveAgentLevel(alWrite)
      back.rolesFromCodes(v, coAgent)
      doAssert back.vibRoleChoices.len == 0 and back.project.doc.vibRoles.len == 1
      back.useLiveAgentLevel(alLook)
      doAssert back.vibRoleChoices.len == 1
      let fresh = fx.dir / "fresh"
      back.apply Command(kind: ckNewProject, projectPath: fresh)
      doAssert back.settle(back.project.dir == fresh)
      doAssert back.chosenReference.len == 0 and back.vibRoleChoices.len == 0
      back.shutdown()

    block refusedDeleteLeavesTheKeptChoice:
      var st = appIn(cfg / "refs")
      st.openJob(fx.dir / "refs")
      doAssert st.settle(st.referencesLoaded)
      let id = st.generate("chosen")
      st.apply Command(kind: ckSelectReference, refId: id)
      st.agentLevel = alChange
      st.doorRefusesKeep(fe, %*{"kind": "delete reference", "refId": id})
      doAssert st.chosenReference == id, "a refused delete cleared the live choice"
      doAssert st.project.doc.referenceId == id, "a refused delete cleared the kept choice"
      st.apply Command(kind: ckRenameReference, refId: id, refNewName: "renamed")
      doAssert st.settle(st.references.entries.anyIt(it.id == id and it.name == "renamed"))
      doAssert st.chosenReference == id and st.project.doc.referenceId == id
      st.apply Command(kind: ckDeleteReference, refId: id)
      doAssert st.settle(st.chosenReference.len == 0)
      doAssert st.project.doc.referenceId.len == 0, "a window's delete left the kept choice"
      st.shutdown()

    block archiveEdits:
      for level in [alKeep, alWrite]:
        let dir = cfg / ("archive-" & $level)
        let job = fx.dir / ("archive-" & $level)
        var st = appIn(dir)
        st.openJob(job)
        doAssert st.settle(st.referencesLoaded)
        let id = st.generate("saved")
        st.apply Command(kind: ckSelectReference, refId: id)
        st.useLiveAgentLevel(alChange)
        let rename = %*{"kind": "rename reference", "refId": id, "refNewName": "renamed"}
        st.doorRefusesKeep(fe, rename)
        st.useLiveAgentLevel(level)
        discard st.agent(fe, rename)
        doAssert st.references.entries.anyIt(it.id == id and it.name == "renamed")
        doAssert st.chosenReference == id and st.project.doc.referenceId == id
        st.flushFiles()
        discard st.agent(fe, %*{"kind": "delete reference", "refId": id})
        doAssert st.chosenReference.len == 0, "deleted reference still selected"
        st.shutdown()
        var back = appIn(dir)
        back.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert back.settle(back.inProject and back.referencesLoaded)
        doAssert back.chosenReference.len == 0 and back.project.doc.referenceId.len == 0,
          "deleted reference survived restart"
        back.shutdown()

    block independentSelections:
      var st = appIn(cfg / "independent")
      st.openJob(fx.dir / "independent")
      doAssert st.settle(st.referencesLoaded)
      let saved = st.generate("saved")
      let other = st.generate("other")
      st.apply Command(kind: ckSelectReference, refId: saved)
      st.useLiveAgentLevel(alKeep)
      discard st.agent(fe, %*{"kind": "select reference", "refId": other})
      discard st.agent(fe, %*{"kind": "delete reference", "refId": other})
      doAssert st.chosenReference.len == 0 and st.project.doc.referenceId == saved,
        "unrelated choice lost"
      let live = st.generate("temporary")
      discard st.agent(fe, %*{"kind": "select reference", "refId": live})
      st.apply Command(kind: ckDeleteReference, refId: saved)
      doAssert st.settle(st.references.findId(saved) < 0)
      doAssert st.chosenReference == live and st.project.doc.referenceId.len == 0,
        "deleted id hidden by a temporary selection"
      st.useLiveAgentLevel(alLook)
      doAssert st.chosenReference.len == 0
      st.shutdown()

    block windowAddDoesNotSaveTheAgentsMove:
      var st = appIn(cfg / "edit-move")
      st.openJob(fx.dir / "edit-move")
      st.apply moveCmd(8101, 11)
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      doAssert st.stationMoves.len == 2 and st.project.doc.stationMoves.len == 1
      st.apply moveCmd(8103, 13)
      doAssert st.liveLines == @[8101.0, 8102.0, 8103.0], $st.liveLines
      let db = st.recordsFile
      st.shutdown()
      let kept = readListsAt(db)
      doAssert lineIn(kept.moves, 8101) and lineIn(kept.moves, 8103),
        "the records database lost a kept move"
      doAssert not lineIn(kept.moves, 8102), "the records database held the agent's move"

    block windowAddKeepsWhatTheAgentForgot:
      var st = appIn(cfg / "forget-move")
      st.openJob(fx.dir / "forget-move")
      st.apply moveCmd(8101, 11)
      st.agentLevel = alChange
      st.apply moveCmd(8101, 0, coAgent, forget = true)
      doAssert st.stationMoves.len == 0 and st.project.doc.stationMoves.len == 1
      st.apply moveCmd(8103, 13)
      doAssert st.liveLines == @[8103.0], $st.liveLines
      let db = st.recordsFile
      st.shutdown()
      let kept = readListsAt(db)
      doAssert lineIn(kept.moves, 8101) and lineIn(kept.moves, 8103),
        "the agent's forget was written to the records database"

    block windowAddDoesNotSaveTheAgentsRule:
      var st = appIn(cfg / "edit-rule")
      st.openJob(fx.dir / "edit-rule")
      st.apply ruleCmd(9101)
      st.agentLevel = alChange
      st.apply ruleCmd(9102, coAgent)
      st.apply ruleCmd(9103)
      doAssert st.traceRules.len == 3 and st.project.doc.traceRules.len == 2
      let db = st.recordsFile
      st.shutdown()
      let kept = readListsAt(db)
      doAssert ruleIn(kept.rules, 9101) and ruleIn(kept.rules, 9103),
        "the records database lost a kept rule"
      doAssert not ruleIn(kept.rules, 9102), "the records database held the agent's rule"

    block windowAddKeepsWhatTheAgentForgotRule:
      var st = appIn(cfg / "forget-rule")
      st.openJob(fx.dir / "forget-rule")
      st.apply ruleCmd(9101)
      st.agentLevel = alChange
      st.apply ruleCmd(9101, coAgent, forget = true)
      st.apply ruleCmd(9103)
      doAssert st.traceRules.len == 1
      let db = st.recordsFile
      st.shutdown()
      let kept = readListsAt(db)
      doAssert ruleIn(kept.rules, 9101) and ruleIn(kept.rules, 9103),
        "the agent's forget was written to the records database"

    block overlayOnlyMoveIsNotKept:
      var st = appIn(cfg / "only-move")
      st.openJob(fx.dir / "only-move")
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      st.apply moveCmd(8102, 99)
      doAssert st.stationMoves.len == 1 and st.stationMoves[0].x == 99
      doAssert st.said("the entry is the agent's for this session")
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).moves.len == 0,
        "an overlay-only move was written to the records database"

    block overlayOnlyRuleIsNotKept:
      var st = appIn(cfg / "only-rule")
      st.openJob(fx.dir / "only-rule")
      st.agentLevel = alChange
      st.apply ruleCmd(9102, coAgent)
      st.apply ruleCmd(9102, forget = true)
      doAssert st.traceRules.len == 0
      doAssert st.said("the entry is the agent's for this session")
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).rules.len == 0,
        "an overlay-only rule was written to the records database"

    block undoWritesBothCopies:
      var st = appIn(cfg / "undo-move")
      st.openJob(fx.dir / "undo-move")
      st.apply moveCmd(8101, 11)
      doAssert st.undoKeptEdit()
      doAssert st.stationMoves.len == 0
      doAssert st.said("Undone in what is in effect and in what a save writes.")
      doAssert st.redoKeptEdit()
      doAssert st.stationMoves.len == 1
      let db = st.recordsFile
      st.shutdown()
      doAssert lineIn(readListsAt(db).moves, 8101), "redo did not write the move"

    block undoClearsTheRecordsDatabase:
      var st = appIn(cfg / "undo-db")
      st.openJob(fx.dir / "undo-db")
      st.apply moveCmd(8101, 11)
      doAssert st.undoKeptEdit()
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).moves.len == 0, "undo left the move in the records database"

    block undoLeavesAnAgentsEntryUnwritten:
      var st = appIn(cfg / "undo-agent")
      st.openJob(fx.dir / "undo-agent")
      st.agentLevel = alChange
      st.apply moveCmd(8102, 12, coAgent)
      st.apply moveCmd(8102, 99)
      doAssert st.undoKeptEdit()
      doAssert st.stationMoves.len == 1 and st.stationMoves[0].x == 12
      doAssert st.said("Undone in what is in effect only")
      doAssert st.redoKeptEdit()
      doAssert st.stationMoves[0].x == 99
      doAssert st.said("Done again in what is in effect only")
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).moves.len == 0, "undo wrote an agent's move"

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

    block windowEditsTemporaryLayout:
      type Edit = enum
        weSwap, wePolarity, weCodes
      for edit in Edit:
        let dir = cfg / $edit
        let job = fx.dir / $edit
        var st = appIn(dir)
        st.openJob(job)
        st.useLiveAgentLevel(alChange)
        let four = st.openVib(fx.vibFourSegy())
        st.swapRoles(four, coAgent)
        let w = st.openVib(fx.vibOtherFourSegy())
        st.swapRoles(w, coAgent)
        let temporary = st.vibRoleChoices
        doAssert hasLayout(temporary, OtherLayout) and st.project.doc.vibRoles.len == 0
        let fourChoice = temporary.filterIt(it.startsWith(FourLayout & " "))
        doAssert fourChoice.len == 1
        case edit
        of weSwap:
          st.swapRoles(w)
        of wePolarity:
          var p = st.plots[w].params
          p.roles.groundForcePolarity = poReversed
          st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p)
          doAssert st.settle(not st.plots[w].waiting)
        of weCodes:
          st.rolesFromCodes(w)
          doAssert st.plots[w].params.roles.source == rsCodes
          doAssert not st.said("not kept, because the entry is the agent's"),
            "roles from the codes reported an agent entry"
        let chosen = st.vibRoleChoices
        let saved = st.project.doc.vibRoles
        doAssert chosen != temporary, "window edit left the roles unchanged: " & $edit
        doAssert fourChoice[0] in chosen, "window edit changed the other layout: " & $edit
        doAssert saved == chosen.filterIt(it != fourChoice[0]),
          "window edit saved the other layout or lost the edited choice: " & $edit
        doAssert saved.len == (if edit == weCodes: 0 else: 1)
        let file = st.savedFile(job)
        doAssert not fileHasLayout(file, FourLayout), "the file held the other layout: " & $edit
        doAssert fileHasLayout(file, OtherLayout) == (edit != weCodes)
        doAssert st.undoKeptEdit()
        doAssert st.vibRoleChoices == temporary and st.project.doc.vibRoles.len == 0
        doAssert st.redoKeptEdit()
        doAssert st.vibRoleChoices == chosen and st.project.doc.vibRoles == saved
        st.useLiveAgentLevel(alLook)
        doAssert st.vibRoleChoices == saved, "the other layout survived the level drop: " & $edit
        st.shutdown()
        var back = appIn(dir)
        back.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert back.settle(back.inProject)
        doAssert back.project.doc.vibRoles == saved, "window edit lost on restart: " & $edit
        doAssert back.vibRoleChoices == saved, "the other layout survived restart: " & $edit
        back.shutdown()

    block catalogAtChangeIsLiveOnly:
      var st = appIn(cfg / "catalog")
      st.openJob(fx.dir / "catalog")
      doAssert st.settle(st.jobs.active.len == 0)
      let project = st.savedFile(fx.dir / "catalog")
      let settings = st.settingsText(cfg / "catalog")
      st.agentLevel = alChange
      let text = %*{
        "kind": "output text", "textAction": "save", "textTemplate":
        {"name": "Agent", "encoding": "ascii", "lines": ["C 1 {stem}", "C 2"]}}
      st.doorRefusesKeep(fe, text)
      st.apply agentCmd(text)
      doAssert st.outputTextsInEffect.len == 1 and st.project.doc.outputTexts.len == 0,
        "an agent's text at change was written"
      doAssert st.takeNotKept
      doAssert st.said("for this run only")
      let binary = %*{
        "kind": "output binary", "binaryAction": "save", "binarySet":
        {"name": "Agent", "entries": [{"field": "jobId", "value": "7"}]}}
      st.doorRefusesKeep(fe, binary)
      st.apply agentCmd(binary)
      doAssert st.outputBinariesInEffect.len == 1 and st.project.doc.outputBinaries.len == 0
      doAssert st.takeNotKept
      let sensor = %*{
        "kind": "sensor", "sensorComponent": 2, "sensorValue": 2.032,
        "sensorUnit": "V/(in/s)"}
      st.doorRefusesKeep(fe, sensor)
      st.apply agentCmd(sensor)
      doAssert st.sensors.len == 1 and st.project.doc.sensors.len == 0,
        "an agent's sensor at change was written"
      doAssert st.takeNotKept
      let mark = %*{
        "kind": "project aux mark", "auxPosition": 2, "auxMarked": "yes",
        "auxShiftMs": 40.0}
      st.doorRefusesKeep(fe, mark)
      st.apply agentCmd(mark)
      doAssert st.projectAuxMarks.len == 1 and st.project.doc.auxMarks.len == 0
      doAssert st.takeNotKept
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Only"))
      doAssert st.outputPatternsInEffect.len == 1 and st.project.doc.outputPatterns.len == 0,
        "an agent's pattern at change was written"
      doAssert st.takeNotKept
      doAssert not st.needsSave(sdProject), "a change dirtied the document"
      doAssert st.savedFile(fx.dir / "catalog") == project, "the project file changed"
      doAssert st.settingsText(cfg / "catalog") == settings, "the settings file changed"
      st.apply Command(kind: ckOutputText, textAction: otaSave,
        textTemplate: OutputText(name: "Kept", lines: @["C 1 {stem}"]))
      st.apply Command(kind: ckNamePattern, patternAction: npaDelete,
        namePattern: OutputPattern(name: "Only"))
      let file = st.savedFile(fx.dir / "catalog")
      doAssert "Kept" in file, "the window's text was not saved"
      doAssert "Only" notin file, "the file held the agent's pattern"
      doAssert "Agent" notin file, "the file held the agent's text"
      doAssert st.outputTextsInEffect.len == 2 and st.project.doc.outputTexts.len == 1
      doAssert st.outputPatternsInEffect.len == 0
      doAssert st.said("the entry is the agent's for this session")
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      doAssert st.outputTextsInEffect.len == 0 and st.sensors.len == 0 and
        st.projectAuxMarks.len == 0, "closing the project left the overlay"
      st.shutdown()

    block overlayOnlyPatternSavedAtKeepIsNotKept:
      var st = appIn(cfg / "pattern-overlay")
      st.openJob(fx.dir / "pattern-overlay")
      let pattern = %*{"kind": "name pattern", "patternAction": "save", "namePattern": {
        "name": "Only", "separator": ".", "parts": [{"kind": "npSrcLine"}, {"kind": "npStem"}]}}
      st.agentLevel = alChange
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Only"))
      doAssert st.takeNotKept
      st.agentLevel = alKeep
      doAssert st.outputPatternsInEffect.len == 1 and st.project.doc.outputPatterns.len == 0
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Only"))
      doAssert st.takeNotKept, "a save of an overlay-only pattern at keep was not marked"
      doAssert st.said("the entry is the agent's for this session")
      doAssert "Only" notin st.savedFile(fx.dir / "pattern-overlay")
      st.agentLevel = alChange
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Only"))
      discard st.takeNotKept
      st.agentLevel = alKeep
      let answer = st.agent(fe, pattern)
      doAssert answer.hasKey("kept") and not answer["kept"].getBool, $answer
      doAssert "Only" notin st.savedFile(fx.dir / "pattern-overlay")
      st.shutdown()

    block catalogAtKeepIsWritten:
      var st = appIn(cfg / "catalog-keep")
      st.agentLevel = alKeep
      st.openJob(fx.dir / "catalog-keep")
      let text = st.agent(fe, %*{
        "kind": "output text", "textAction": "save", "textTemplate":
        {"name": "Agent", "encoding": "ascii", "lines": ["C 1 {stem}"]}})
      doAssert st.project.doc.outputTexts.len == 1, "a keep did not write the text"
      doAssert not text.hasKey("kept"), $text
      doAssert st.needsSave(sdProject)
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Kept"))
      doAssert st.project.doc.outputPatterns.len == 1
      doAssert not st.takeNotKept
      st.shutdown()

    block catalogAtLookIsRefused:
      var st = appIn(cfg / "catalog-look")
      st.openJob(fx.dir / "catalog-look")
      st.agentLevel = alLook
      let sensor = %*{
        "kind": "sensor", "sensorComponent": 2, "sensorValue": 2.032,
        "sensorUnit": "V/(in/s)"}
      st.doorRefusesKeep(fe, sensor)
      st.apply agentCmd(sensor)
      doAssert st.said("needs keep"), "a look was not refused"
      doAssert st.sensors.len == 0 and st.project.doc.sensors.len == 0
      doAssert not st.takeNotKept
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("No"))
      doAssert st.outputPatternsInEffect.len == 0 and st.said("needs keep")
      st.shutdown()

    block windowSensorDoesNotSaveTheAgentsRow:
      var st = appIn(cfg / "sensor-row")
      st.openJob(fx.dir / "sensor-row")
      st.agentLevel = alChange
      let sensor = %*{
        "kind": "sensor", "sensorComponent": 2, "sensorValue": 2.032,
        "sensorUnit": "V/(in/s)"}
      st.doorRefusesKeep(fe, sensor)
      st.apply agentCmd(sensor)
      st.apply Command(kind: ckSensor, sensorComponent: 1, sensorValue: 1.5,
        sensorUnit: "V/(m/s)")
      doAssert st.sensors.len == 2 and st.project.doc.sensors.len == 1
      doAssert st.project.doc.sensors[0].component == 1
      doAssert "2.032" notin st.savedFile(fx.dir / "sensor-row"),
        "the file held the agent's sensor"
      st.shutdown()

    block vibAtChangeIsLiveOnly:
      var st = appIn(cfg / "vib")
      st.openJob(fx.dir / "vib")
      doAssert st.settle(st.jobs.active.len == 0)
      let project = st.savedFile(fx.dir / "vib")
      st.agentLevel = alChange
      st.apply Command(kind: ckVibProfile, origin: coAgent,
        vibProfile: VibQcProfile(harmonics: 7))
      doAssert st.hasVibProfileInEffect and st.vibProfileInEffect.harmonics == 7
      doAssert not st.project.doc.hasVibProfile, "an agent's profile at change was stored"
      doAssert st.takeNotKept
      doAssert st.said("not stored")
      st.apply Command(kind: ckVibWeights, origin: coAgent,
        vibWeights: VibJobWeights(holdDownKg: 1000))
      doAssert st.vibWeightsInEffect.holdDownKg == 1000
      doAssert st.project.doc.vibJobWeights.holdDownKg != 1000
      doAssert st.takeNotKept
      doAssert not st.needsSave(sdProject)
      doAssert st.savedFile(fx.dir / "vib") == project, "the project file changed"
      st.shutdown()

    block vibAtKeepIsStored:
      var st = appIn(cfg / "vib-keep")
      st.openJob(fx.dir / "vib-keep")
      st.agentLevel = alKeep
      st.apply Command(kind: ckVibProfile, origin: coAgent,
        vibProfile: VibQcProfile(harmonics: 7))
      doAssert st.hasVibProfileInEffect and st.vibProfileInEffect.harmonics == 7
      doAssert st.project.doc.hasVibProfile and st.project.doc.vibProfile.harmonics == 7,
        "a keep did not store the profile"
      doAssert not st.takeNotKept, "a keep set kept false for a profile"
      doAssert "harmonics 7" in st.savedFile(fx.dir / "vib-keep") or
        "(harmonics 7)" in st.savedFile(fx.dir / "vib-keep"),
        "the project file did not hold the profile"
      st.apply Command(kind: ckVibWeights, origin: coAgent,
        vibWeights: VibJobWeights(holdDownKg: 1000))
      doAssert st.project.doc.vibJobWeights.holdDownKg == 1000,
        "a keep did not store the weights"
      doAssert not st.takeNotKept
      st.agentLevel = alLook
      st.apply Command(kind: ckVibProfile, origin: coAgent,
        vibProfile: VibQcProfile(harmonics: 9))
      doAssert st.hasVibProfileInEffect and st.vibProfileInEffect.harmonics == 7,
        "a look took the profile, or dropped the one stored"
      doAssert st.project.doc.vibProfile.harmonics == 7
      doAssert not st.takeNotKept
      st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile(harmonics: 7))
      doAssert st.project.doc.hasVibProfile and st.vibProfileInEffect.harmonics == 7,
        "a window's profile was not stored"
      st.shutdown()

    block folderAndCrsNeedKeep:
      var st = appIn(cfg / "folder")
      st.openJob(fx.dir / "folder")
      doAssert st.settle(st.jobs.active.len == 0)
      let data = fx.dir / "extra-data"
      createDir(data)
      let folders = st.project.doc.data.len
      st.agentLevel = alChange
      st.apply Command(kind: ckProjectFolder, origin: coAgent, folderAction: faAdd,
        folderPath: data)
      doAssert st.project.doc.data.len == folders, "a folder at change was written"
      doAssert st.said("needs keep")
      doAssert not st.needsSave(sdProject)
      st.apply Command(kind: ckProjectCrs, origin: coAgent, crsCode: "EPSG:4326")
      doAssert st.jobs.active.len == 0, "a coordinate system at change started a job"
      doAssert st.mapCrs.isNone
      doAssert st.said("needs keep")
      st.agentLevel = alKeep
      st.apply Command(kind: ckProjectFolder, origin: coAgent, folderAction: faAdd,
        folderPath: data)
      doAssert st.project.doc.data.len == folders + 1, "a keep did not add the folder"
      doAssert st.needsSave(sdProject)
      doAssert not st.takeNotKept
      st.shutdown()

    block shotLogBelowKeep:
      var st = appIn(cfg / "shot")
      st.openJob(fx.dir / "shot")
      st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
        "the shot log was not read"
      let project = st.savedFile(fx.dir / "shot")
      let settings = st.settingsText(cfg / "shot")
      proc firstCell(st: AppState): string =
        let v = st.shotTableView
        v[].shownCell(0, roleOf(v.columns[0]), v.columns[0].name)
      let cell = st.firstCell
      st.agentLevel = alChange
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: gridLayout())
      doAssert st.shotLayout == gridLayout(), "the layout is not in effect"
      doAssert st.takeNotKept
      doAssert st.said("for this run only")
      doAssert st.savedFile(fx.dir / "shot") == project, "the project file changed"
      doAssert st.settingsText(cfg / "shot") == settings, "the settings file changed"
      let windowLayout = ShotLayout(columns: @[
        ShotColumnLayout(name: "sequence", width: 4.0)])
      st.apply Command(kind: ckShotLayout, slogLayout: windowLayout)
      doAssert st.shotLayout == windowLayout
      doAssert st.project.doc.shotLayout == windowLayout, "the window's layout was not kept"
      doAssert st.settingsText(cfg / "shot") == settings, "the window's layout reached the settings"
      st.apply Command(kind: ckEditShotCell, origin: coAgent, logRow: 0,
        logCol: 0, logCell: "NO")
      doAssert st.firstCell == cell, "a cell edit below keep was applied"
      st.apply Command(kind: ckUndoShotEdit, origin: coAgent)
      st.apply Command(kind: ckRedoShotEdit, origin: coAgent)
      st.apply Command(kind: ckClearShotLog, origin: coAgent)
      doAssert st.shotTableListed, "a shot log below keep was removed"
      doAssert st.said("needs keep")
      st.agentLevel = alKeep
      var refusals = 0
      for e in st.log:
        if "needs keep" in e.text: inc refusals
      st.apply Command(kind: ckEditShotCell, origin: coAgent, logRow: 0,
        logCol: 0, logCell: "KEPT")
      doAssert st.settle(st.jobs.active.len == 0)
      var after = 0
      for e in st.log:
        if "needs keep" in e.text: inc after
      doAssert after == refusals, "a keep was refused the cell edit"
      doAssert not st.takeNotKept
      st.shutdown()

    block dropClearsTheNewOverlays:
      var st = appIn(cfg / "drop-new")
      st.openJob(fx.dir / "drop-new")
      st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      let four = st.openVib(fx.vibFourSegy())
      st.swapRoles(four)
      st.agentLevel = alChange
      let other = st.openVib(fx.vibOtherFourSegy())
      st.swapRoles(other, coAgent)
      doAssert hasLayout(st.vibRoleChoices, OtherLayout)
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: gridLayout())
      st.apply Command(kind: ckNamePattern, origin: coAgent, patternAction: npaSave,
        namePattern: patternOf("Only"))
      st.apply Command(kind: ckVibProfile, origin: coAgent,
        vibProfile: VibQcProfile(harmonics: 7))
      st.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert st.agentLevel == alLook
      doAssert not hasLayout(st.vibRoleChoices, OtherLayout), $st.vibRoleChoices
      doAssert hasLayout(st.vibRoleChoices, FourLayout), $st.vibRoleChoices
      doAssert st.shotLayout.isDefault, "dropping below change left the layout"
      doAssert st.outputPatternsInEffect.len == 0
      doAssert not st.hasVibProfileInEffect
      doAssert not fileHasLayout(st.savedFile(fx.dir / "drop-new"), OtherLayout)
      st.shutdown()

when isMainModule:
  main()
