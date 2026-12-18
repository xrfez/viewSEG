## Trace-rule history spans the window, the plot menu and command callers.
## A project whose file has no id is given one at open: its rule is kept at a reopen. Seen to
## fail with no id given: "a project given an id at open said its rules are not kept".
## Seen to fail with history recorded only for window edits: undo lost both rules
## after a window put followed by an agent put. With the kind filter removed,
## Undo rules undid a station move. Without the import guard, generic history traversal
## was allowed while the database was being imported. Without replacement invalidation
## an equal import left the overlay, and without the opening guard an edit changed the
## rules before the store could read them.
## Removing the origin check let an agent undo through the window command. Without the
## revision check an old group changed the rules. Ignoring a refused group's validation
## changed its kept entries even though the whole group was invalid. With the pair equality
## check removed, a normalized no-op advanced the revision. Without the initial-open refusal
## a single edit was replayed into the new project. Without the group's busy check a removal
## ran during import. Without the history actions skipping the revision check, a second Undo
## sent with the first's revision was refused ("a second Undo pressed before the first was
## applied was refused"). Without the empty-history words, that Undo said nothing of its own.
## Without counting kept rules only when the store is writable, a read-only group's words said
## "to keep". Without the description on the rule step, "Undo names the agent's change" failed
## ("remove 3 rules" stayed after the agent edit).
## With the tick count passed to groupSaid, Set on with two of three already on
## failed with "Set on counted the ticks instead of the changed rule".

import std/[assertions, importutils, json, os, strutils, tables]
from parseSEG/model/traceindex import stationKey
import viewSEG/core/[filesystem, state, stationmoves, tracerules]
import viewSEG/core/app/listsync
from viewSEG/core/flows/files import surveyBusy
import viewSEG/core/records/[storeprotocol, storethread]
import viewSEG/core/store/db
import utils/[faultyfs, fixtures, listprojects, records, vibfiles, waiting]
import viewSEG/remote/[schema, tools]

func ruleCmd(line: float64; origin = coWindow; on = true; forget = false): Command =
  Command(kind: ckTraceRule, origin: origin, ruleLine: line, rulePoint: 1,
    ruleComponent: 2, ruleKind: rkKilled, ruleOn: on, ruleAlways: true, ruleForget: forget)

func lines(rules: TraceRules): seq[float64] =
  for rule in rules:
    result.add rule.station.line

proc agentRule(state: var AppState; line: float64): bool =
  let raw = state.runCommand(Frontend(), $(%*{"kind": "trace rule", "ruleLine": line,
    "rulePoint": 1, "ruleComponent": 2, "ruleKind": "killed", "ruleOn": true,
    "ruleAlways": true}), result)
  if not result:
    doAssert "needs keep" in raw, raw

privateAccess(AppState)

proc start(config: string): AppState =
  createDir(config)
  result = initAppState()
  result.rememberFilesIn(config)

proc openProject(state: var AppState; project: string; make = false) =
  let cmd = if make: Command(kind: ckNewProject, projectPath: project)
            else: Command(kind: ckOpenProject, projectPath: project)
  state.apply cmd
  doAssert state.settle(state.inProject and state.projectOpening.len == 0 and
    not state.surveyBusy), "the project did not open"

proc listsWritten(state: var AppState): bool =
  state.settle(state.recRequests.len == 0)

func said(state: AppState; words: string; since = 0): bool =
  for entry in state.log.since(since):
    if words in entry.text: return true
  result = false

proc projectChanges(root: string) =
  let project = root / "project"
  let config = root / "config"
  var state = start(config)
  defer: state.shutdown()
  state.apply ruleCmd(1)
  state.useLiveAgentLevel(alChange)
  state.apply ruleCmd(2, coAgent)
  state.openProject(project, make = true)
  doAssert state.traceRules.lines == @[1.0], "New did not carry only kept rules"
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(), "New kept rule history"
  doAssert state.rulesUndoWords.len == 0 and state.rulesRedoWords.len == 0,
    "a project change left a rule description"
  doAssert state.listsWritten()

  state.apply ruleCmd(3)
  state.apply Command(kind: ckOpenProject, projectPath: root / "missing")
  doAssert state.settle(state.projectOpening.len == 0)
  doAssert state.undoKeptEdit() and state.traceRules.lines == @[1.0],
    "a failed open discarded the current project's history"
  doAssert state.redoKeptEdit()
  doAssert state.listsWritten()

  state.apply ruleCmd(4, coAgent)
  doAssert state.undoKeptEdit() and state.traceRules.lines == @[1.0, 3.0]
  state.apply Command(kind: ckCloseProject)
  doAssert state.settle(not state.inProject)
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(), "leave kept rule history"
  state.openProject(project)
  doAssert state.traceRules.lines == @[1.0, 3.0], "reopen did not read the kept rules"
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(), "reopen kept rule history"

  state.apply ruleCmd(5, coAgent)
  state.apply ruleCmd(6, coAgent)
  doAssert state.undoKeptEdit()
  state.useLiveAgentLevel(alLook)
  doAssert state.traceRules.lines == @[1.0, 3.0]
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(), "level drop kept rule history"

proc idlessProject(root: string) =
  let project = root / "idless"
  let config = root / "config"
  makeIdless(project, config)
  var state = start(config)
  defer: state.shutdown()
  state.openProject(project)
  doAssert not state.said(NoIdKept), "a project given an id at open said its rules are not kept"
  state.apply ruleCmd(1)
  doAssert state.undoTraceRules() and state.traceRules.len == 0
  doAssert state.redoTraceRules() and state.traceRules.lines == @[1.0]
  state.apply Command(kind: ckCloseProject)
  doAssert state.settle(not state.inProject)
  state.openProject(project)
  doAssert state.traceRules.lines == @[1.0], "the rule of a project given an id was not kept"
  doAssert not state.undoTraceRules()

proc replacedDatabase(root: string) =
  let project = root / "project"
  var state = start(root / "config")
  defer: state.shutdown()
  state.openProject(project, make = true)
  state.apply ruleCmd(1)
  doAssert state.listsWritten()
  let backupSerial = state.log.nextSerial
  state.apply Command(kind: ckBackupDatabase)
  doAssert state.settle(not state.backupRunning and
    state.said("Backed up the records database", backupSerial))

  state.useLiveAgentLevel(alChange)
  state.apply ruleCmd(2, coAgent)
  state.apply ruleCmd(3, coAgent)
  doAssert state.undoKeptEdit()
  var replacement: TraceRules
  doAssert replacement.put(TraceRule(station: stationKey(9, 1, 0),
    component: 2, kind: rkKilled, on: true, always: true))

  block failedImportReopens:
    install()
    fault(state.recordsFile.parentDir / "records.vsdb.", fkFail, {foWrite})
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    let serial = state.log.nextSerial
    state.apply Command(kind: ckImportDatabase, confirmed: true)
    doAssert state.settle(state.recordsReady and not state.importRunning and
      state.said("The records database was not replaced", serial))
    doAssert state.traceRules.lines == @[1.0, 2.0], "a failed import erased the overlay"
    doAssert state.redoKeptEdit() and state.traceRules.lines == @[1.0, 2.0, 3.0],
      "a failed import erased redo"
    doAssert state.undoKeptEdit()

  let serial = state.log.nextSerial
  let before = state.rulesRevision
  state.apply Command(kind: ckImportDatabase, confirmed: true)
  doAssert state.importRunning
  state.setTraceRules(replacement, coWindow)
  state.apply ruleCmd(7)
  state.apply ruleCmd(2, forget = true)
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(),
    "history traversal was allowed during import"
  doAssert state.rulesRevision == before and state.traceRules.lines == @[1.0, 2.0],
    "a trace-rule edit was allowed during import"
  state.apply Command(kind: ckTraceRulesAction, rulesAction: traRemove,
    rulesKeys: @[state.traceRules[0].ruleKey], rulesRevision: state.rulesRevision)
  doAssert state.traceRules.lines == @[1.0, 2.0],
    "a group edit was allowed during import"
  doAssert state.settle(not state.importRunning and state.recordsReady and
    state.said("Imported the records database", serial))
  doAssert state.traceRules.lines == @[1.0], "replacement with equal kept rules left the overlay"
  doAssert state.rulesRevision > before, "database replacement left stale rule selections"
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(),
    "database replacement left old rule steps"

proc writeRefused(root: string) =
  var state = start(root / "config")
  defer: state.shutdown()
  state.openProject(root / "project", make = true)
  state.apply ruleCmd(1)
  state.apply ruleCmd(2)
  doAssert state.listsWritten()
  doAssert state.undoKeptEdit() and state.listsWritten()

  # Use the real read-only store and keep history while it waits for its opening answer.
  discard state.records.closeStore(state.recordsStore)
  state.recordsStore = state.records.openStore(state.recordsFile, skProject, dmReadOnly)
  state.lists.restart(state.recordsStore, project = true)
  let revision = state.rulesRevision
  state.setTraceRules(TraceRules(), coWindow)
  state.apply ruleCmd(1, forget = true)
  doAssert state.rulesRevision == revision and state.traceRules.lines == @[1.0],
    "a trace-rule edit was allowed while lists were opening"
  doAssert not state.undoKeptEdit() and not state.redoKeptEdit(),
    "history traversal was allowed while lists were opening"
  state.apply Command(kind: ckTraceRulesAction, rulesAction: traRemove,
    rulesKeys: @[ruleKey(stationKey(1, 1, 0), 2, rkKilled, 0, true)],
        rulesRevision: state.rulesRevision)
  doAssert state.traceRules.lines == @[1.0],
    "a group edit was allowed while opening"
  doAssert state.settle(state.recordsStatus.state == ssReadOnly)
  doAssert state.traceRules.lines == @[1.0]
  doAssert state.redoKeptEdit() and state.traceRules.lines == @[1.0, 2.0],
    "refusal while opening popped redo"
  doAssert state.listsWritten()
  doAssert state.undoKeptEdit() and state.undoKeptEdit()
  doAssert state.traceRules.len == 0 and state.listsWritten()
  doAssert "read-only" in state.listSync.unkept(lpRules),
    "a read-only write did not mark the empty rule list unkept"
  doAssert state.redoKeptEdit() and state.traceRules.lines == @[1.0]

proc readOnlyGroup(root: string) =
  var state = start(root / "config")
  defer: state.shutdown()
  state.openProject(root / "project", make = true)
  state.apply ruleCmd(1)
  state.apply ruleCmd(2)
  doAssert state.listsWritten()
  discard state.records.closeStore(state.recordsStore)
  state.recordsStore = state.records.openStore(state.recordsFile, skProject, dmReadOnly)
  state.lists.restart(state.recordsStore, project = true)
  doAssert state.settle(state.recordsStatus.state == ssReadOnly)
  let serial = state.log.nextSerial
  state.apply Command(kind: ckTraceRulesAction, rulesAction: traSetOff,
    rulesKeys: @[state.traceRules[0].ruleKey, state.traceRules[1].ruleKey],
    rulesRevision: state.rulesRevision)
  doAssert state.said("2 for this session", serial),
    "a read-only group did not say the rules are for this session"
  doAssert not state.said("to keep", serial),
    "a read-only group counted rules to keep"

proc writeFailed(root: string) =
  let wait = storeBusyMs
  storeBusyMs = 50
  defer: storeBusyMs = wait
  var state = start(root / "config")
  defer: state.shutdown()
  state.openProject(root / "project", make = true)
  state.apply ruleCmd(1)
  doAssert state.listsWritten()
  var other = lockWrites(state.recordsFile)
  defer: unlockWrites(other)
  state.apply ruleCmd(1, forget = true)
  doAssert state.traceRules.len == 0 and state.listsWritten()
  doAssert state.listSync.unkept(lpRules).len > 0, "a failed write did not mark the empty rule list"
  doAssert state.undoKeptEdit() and state.traceRules.lines == @[1.0]
  doAssert state.redoKeptEdit() and state.traceRules.len == 0
  doAssert state.listsWritten()

proc rulesAction(state: var AppState; action: TraceRulesAction;
    keys: seq[RuleKey] = @[]; origin = coWindow) =
  state.apply Command(kind: ckTraceRulesAction, rulesAction: action,
    rulesKeys: keys, rulesRevision: state.rulesRevision, origin: origin)

proc described() =
  block putForgetAndList:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    doAssert state.rulesUndoWords == "kill 1/1", state.rulesUndoWords
    state.apply ruleCmd(1, on = false)
    doAssert state.rulesUndoWords == "end kill 1/1", state.rulesUndoWords
    state.apply ruleCmd(1, forget = true)
    doAssert state.rulesUndoWords == "remove kill 1/1", state.rulesUndoWords
    var replacement: TraceRules
    doAssert replacement.put(TraceRule(station: stationKey(4, 1, 0), component: 2,
      kind: rkKilled, on: true, always: true))
    state.setTraceRules(replacement, coWindow)
    doAssert state.rulesUndoWords == "replace with 1 rule", state.rulesUndoWords
    state.useLiveAgentLevel(alKeep)
    state.setTraceRules(TraceRules(), coAgent)
    doAssert state.rulesUndoWords == "agent: replace with 0 rules", state.rulesUndoWords
    doAssert state.undoTraceRules()
    doAssert state.rulesRedoWords == "agent: replace with 0 rules", state.rulesRedoWords

  block groupThenAgent:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.apply ruleCmd(2)
    state.apply ruleCmd(3)
    var keys: seq[RuleKey]
    for rule in state.traceRules: keys.add rule.ruleKey
    state.rulesAction(traSetOff, keys)
    doAssert state.rulesUndoWords == "set 3 rules off", state.rulesUndoWords
    state.rulesAction(traSetOn, keys)
    doAssert state.rulesUndoWords == "set 3 rules on", state.rulesUndoWords
    state.rulesAction(traRemove, keys)
    doAssert state.rulesUndoWords == "remove 3 rules", state.rulesUndoWords
    state.useLiveAgentLevel(alKeep)
    state.apply ruleCmd(9, coAgent)
    doAssert state.rulesUndoWords == "agent: kill 9/1",
      "Undo names the agent's change: " & state.rulesUndoWords
    let said = state.rulesUndoWords
    doAssert state.undoTraceRules()
    doAssert state.rulesRedoWords == said, state.rulesRedoWords
    doAssert state.rulesUndoWords == "remove 3 rules", state.rulesUndoWords

  block atTheCap:
    var state = initAppState()
    defer: state.shutdown()
    for line in 1..33:
      state.apply ruleCmd(float64(line))
    doAssert state.rulesUndoable == 32, "the cap did not keep 32 rule steps"
    doAssert state.rulesUndoWords == "kill 33/1", state.rulesUndoWords
    doAssert state.undoTraceRules()
    doAssert state.rulesRedoWords == "kill 33/1", state.rulesRedoWords
    doAssert state.rulesUndoWords == "kill 32/1", state.rulesUndoWords

proc boundaries() =
  withFixtures fx:
    projectChanges(fx.dir / "projects")
    idlessProject(fx.dir / "no-id")
    replacedDatabase(fx.dir / "import")
    writeRefused(fx.dir / "readonly")
    readOnlyGroup(fx.dir / "readonly-group")
    writeFailed(fx.dir / "failed")

proc groups(root: string) =
  var state = start(root / "config")
  defer: state.shutdown()
  state.openProject(root / "project", make = true)
  var filter = ruleCmd(1)
  filter.ruleKind = rkFilter
  filter.rulePlace = fpInstead
  filter.ruleProcessing = Processing(notches: @[NotchFilter(on: true, hz: 50, widthHz: 2,
    harmonics: 3)])
  state.apply filter
  state.useLiveAgentLevel(alChange)
  filter.origin = coAgent
  filter.rulePlace = fpAfter
  filter.ruleProcessing.notches[0].hz = 60
  state.apply filter
  state.apply ruleCmd(2, coAgent)
  doAssert state.listsWritten()
  let keptBefore = state.project.doc.traceRules
  let liveBefore = state.traceRules
  let keys = @[liveBefore[1].ruleKey, liveBefore[0].ruleKey]
  let revision = state.rulesRevision
  let projectRevision = state.project.revision
  let serial = state.log.nextSerial
  state.rulesAction(traSetOff, keys)
  doAssert state.rulesRevision == revision + 1 and state.project.revision == projectRevision + 1,
    "a group did not advance each revision once"
  doAssert state.recRequests.len == 1, "a group did not queue exactly one list write"
  doAssert state.said("1 to keep, 1 for this session", serial)
  doAssert state.rulesUndoWords == "set 2 rules off", "a rule in both lists was counted twice"
  doAssert not state.traceRules[0].on and not state.traceRules[1].on
  doAssert state.traceRules[0].filter == liveBefore[0].filter
  doAssert state.project.doc.traceRules.len == 1
  doAssert not state.project.doc.traceRules[0].on
  doAssert state.project.doc.traceRules[0].filter == keptBefore[0].filter
  doAssert state.listsWritten()

  state.rulesAction(traUndo)
  doAssert state.traceRules == liveBefore and state.project.doc.traceRules == keptBefore
  doAssert state.listsWritten()
  let undone = state.rulesRevision
  state.rulesAction(traSetOn, keys)
  state.rulesAction(traRemove, @[keys[1], keys[1]])
  state.rulesAction(traRemove, @[keys[1], ruleKey(stationKey(99, 1, 0), 2, rkKilled, 0, true)])
  doAssert state.rulesRevision == undone and state.recRequests.len == 0,
    "an invalid or equal group changed the revision or queued a write"
  state.apply Command(kind: ckTraceRulesAction, rulesAction: traRemove,
    rulesKeys: keys, rulesRevision: revision)
  doAssert state.rulesRevision == undone and state.recRequests.len == 0,
    "a stale group changed the revision or queued a write"
  state.rulesAction(traRedo)
  doAssert not state.traceRules[0].on and not state.traceRules[1].on,
    "a refused or equal group cleared redo"

  state.rulesAction(traSetOn, keys)
  doAssert state.traceRules == liveBefore and state.project.doc.traceRules == keptBefore
  state.rulesAction(traRemove, keys)
  doAssert state.traceRules.len == 0 and state.project.doc.traceRules.len == 0
  state.rulesAction(traUndo)
  doAssert state.traceRules == liveBefore and state.project.doc.traceRules == keptBefore,
    "one undo did not restore the entire removed group"
  state.rulesAction(traRedo)
  doAssert state.traceRules.len == 0 and state.project.doc.traceRules.len == 0
  doAssert state.listsWritten()

  state.apply ruleCmd(10)
  state.apply ruleCmd(11)
  state.apply ruleCmd(12, on = false)
  doAssert state.listsWritten()
  let rules = state.traceRules
  doAssert rules.len == 3 and rules[0].on and rules[1].on and not rules[2].on
  let selected = @[rules[0].ruleKey, rules[1].ruleKey, rules[2].ruleKey]
  state.rulesAction(traSetOn, selected)
  doAssert state.traceRules[2].on and state.rulesUndoWords == "set 1 rule on",
    "Set on counted the ticks instead of the changed rule: " & state.rulesUndoWords

proc windowOnly() =
  var state = initAppState()
  defer: state.shutdown()
  state.useLiveAgentLevel(alWrite)
  state.apply ruleCmd(1)
  state.rulesAction(traUndo, origin = coAgent)
  doAssert state.traceRules.lines == @[1.0], "an agent undid a rule through the window command"
  var applied = false
  let raw = state.runCommand(Frontend(), $(%*{"kind": "trace rules action",
    "rulesAction": "traUndo"}), applied)
  doAssert not applied and "The user does this in the window." in raw, raw
  doAssert ckTraceRulesAction notin Offered
  doAssert takes(ckTraceRulesAction).len == 0
  doAssert %($ckTraceRulesAction) notin commandSchema()["properties"]["kind"]["enum"]
  state.rulesAction(traUndo)
  doAssert state.traceRules.len == 0

proc staleAfterOpen(root: string) =
  let project = root / "project"
  makeIdless(project, root / "prepare")
  var state = initAppState() # no records database: the open waits for no lists
  defer: state.shutdown()
  state.apply ruleCmd(1)
  let selection = @[state.traceRules[0].ruleKey]
  state.apply Command(kind: ckOpenProject, projectPath: project)
  state.rulesAction(traSetOff, selection)
  state.apply ruleCmd(7)
  doAssert state.settle(state.inProject and
    state.said("the trace rules have changed, so select them again")),
    "a queued rules action was not refused at its old revision after opening"
  doAssert state.traceRules.len == 0 and not state.undoTraceRules(),
    "a single rule was replayed into the opening project"

proc plotRoleAndFileHistory(fx: Fixtures) =
  var state = initAppState()
  defer: state.shutdown()
  let path = fx.vibPlainSegy()
  state.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert state.settle(state.sessions.len == 1 and state.panel(MainPanel).laidOut)
  let trace = state.sessions[0].base
  state.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[trace], on: true)
  state.apply ruleCmd(1)
  state.apply Command(kind: ckOpenPlot, plotView: avVibrator,
    plotTraces: @[trace, trace + 1, trace + 2, trace + 3])
  doAssert state.settle(state.plots.len == 1 and state.plots[0].result.gen > 0 and
    not state.plots[0].waiting)
  var params = state.plots[0].params
  swap(params.roles.groundForce, params.roles.baseplate)
  state.apply Command(kind: ckPlotDisplay, plot: state.plots[0].id, plotParams: params)
  let roles = state.vibRoleChoices()
  doAssert roles.len == 1
  state.rulesAction(traUndo)
  doAssert state.traceRules.len == 0
  doAssert state.vibRoleChoices() == roles, "Undo rules undid a plot role"
  doAssert state.editsOf(0).has(teKilled, 0), "Undo rules undid a file edit"
  state.rulesAction(traRedo)
  state.apply Command(kind: ckUndoEdit, panel: MainPanel)
  doAssert not state.editsOf(0).has(teKilled, 0)
  doAssert state.traceRules.lines == @[1.0] and state.vibRoleChoices() == roles
  var reopen = Command(kind: ckReopen, reopenPath: path)
  reopen.openChoice.verifyAll = true
  state.apply reopen
  doAssert state.settle(state.sessions.len == 1 and state.sessions[0].facts.opened.choice.verifyAll)
  state.rulesAction(traUndo)
  doAssert state.traceRules.len == 0, "reopening the seismic file cleared rule history"

proc main*() =
  block everyActor:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.useLiveAgentLevel(alChange)
    doAssert not state.agentRule(2)
    state.useLiveAgentLevel(alKeep)
    doAssert state.agentRule(2)
    doAssert state.traceRules.lines == @[1.0, 2.0]
    doAssert state.undoKeptEdit()
    doAssert state.traceRules.lines == @[1.0], "undo lost the earlier window rule"
    doAssert state.redoKeptEdit()
    doAssert state.traceRules.lines == @[1.0, 2.0]

  block equalPutsKeepRedo:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.apply ruleCmd(2)
    doAssert state.undoKeptEdit()
    let revision = state.rulesRevision
    var same = ruleCmd(1.001)
    same.ruleFrom = 5.0
    state.apply same
    state.apply ruleCmd(3, forget = true)
    doAssert state.rulesRevision == revision, "an equal or refused put changed the rules revision"
    doAssert state.redoKeptEdit(), "an equal or refused put cleared redo"
    doAssert state.traceRules.lines == @[1.0, 2.0]

  block sessionAndKept:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.useLiveAgentLevel(alChange)
    state.apply ruleCmd(1, coAgent, on = false)
    state.apply ruleCmd(1, on = false)
    doAssert not state.traceRules[0].on and not state.project.doc.traceRules[0].on
    doAssert state.undoKeptEdit()
    doAssert not state.traceRules[0].on and state.project.doc.traceRules[0].on,
      "undo of a kept-only change did not restore the pair"
    doAssert state.undoKeptEdit()
    doAssert state.traceRules[0].on and state.project.doc.traceRules[0].on
    doAssert state.redoKeptEdit()
    doAssert not state.traceRules[0].on and state.project.doc.traceRules[0].on,
      "redo of an overlay-only change wrote the kept list"
    state.rulesAction(traSetOff, @[state.traceRules[0].ruleKey])
    doAssert state.rulesUndoWords == "set 1 rule off", "a kept-only change was not counted"
    state.apply ruleCmd(2, coAgent)
    state.apply ruleCmd(2, forget = true)
    doAssert state.traceRules.lines == @[1.0]
    doAssert state.undoKeptEdit() and state.traceRules.lines == @[1.0, 2.0]
    doAssert state.project.doc.traceRules.lines == @[1.0]
    doAssert state.redoKeptEdit() and state.traceRules.lines == @[1.0]

  block wholeListAndBranch:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    var replacement: TraceRules
    doAssert replacement.put(TraceRule(station: stationKey(2, 1, 0),
      component: 2, kind: rkKilled, on: true, always: true))
    state.setTraceRules(replacement, coWindow)
    doAssert state.traceRules == replacement and state.project.doc.traceRules == replacement
    doAssert state.undoKeptEdit() and state.traceRules.lines == @[1.0]
    state.apply ruleCmd(3)
    doAssert not state.redoKeptEdit(), "a changed put left redo on the old branch"
    doAssert state.traceRules.lines == @[1.0, 3.0]

  block kindFiltered:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveX: 10, moveY: 2)
    doAssert state.undoTraceRules()
    doAssert state.stationMoves.len == 1, "Undo rules undid a station move"
    doAssert state.traceRules.len == 0
    doAssert not state.undoTraceRules()
    doAssert state.undoKeptEdit()
    doAssert state.stationMoves.len == 0
    doAssert state.redoTraceRules()
    doAssert state.stationMoves.len == 0, "Redo rules redid a station move"
    doAssert state.traceRules.lines == @[1.0]
    doAssert state.redoKeptEdit()
    doAssert state.stationMoves.len == 1

  block sharedCap:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    for line in 1..32:
      state.apply Command(kind: ckStationMove, moveLine: float64(line),
        movePoint: 1, moveX: float64(line), moveY: 2)
    for i in 1..32:
      doAssert state.undoKeptEdit()
    doAssert state.stationMoves.len == 0
    doAssert not state.undoKeptEdit() and state.traceRules.lines == @[1.0],
      "the shared history did not evict its oldest rule"

  block doublePress:
    var state = initAppState()
    defer: state.shutdown()
    state.apply ruleCmd(1)
    state.apply ruleCmd(2)
    let revision = state.rulesRevision
    let serial = state.log.nextSerial
    let undo = Command(kind: ckTraceRulesAction, rulesAction: traUndo,
      rulesRevision: revision)
    state.apply undo
    state.apply undo
    doAssert state.traceRules.len == 0,
      "a second Undo pressed before the first was applied was refused"
    doAssert not state.said("select them again", serial),
      "Undo was refused with selection words"
    state.apply undo
    doAssert state.said("no trace-rule edit to undo", serial),
      "an Undo with nothing to undo said nothing of its own"
    let redo = Command(kind: ckTraceRulesAction, rulesAction: traRedo,
      rulesRevision: 0)
    state.apply redo
    state.apply redo
    doAssert state.traceRules.lines == @[1.0, 2.0],
      "a second Redo pressed before the first was applied was refused"
    state.apply redo
    doAssert state.said("no trace-rule edit to redo", serial),
      "a Redo with nothing to redo said nothing of its own"

  described()
  boundaries()
  windowOnly()
  withFixtures fx:
    groups(fx.dir / "group")
    staleAfterOpen(fx.dir / "stale")
    plotRoleAndFileHistory(fx)

when isMainModule:
  main()
