## Trace-rule history spans the window, the plot menu and command callers.
## Seen to fail with history recorded only for window edits: undo lost both rules
## after a window put followed by an agent put. With the kind filter removed,
## Undo rules undid a station move. Without the import guard, generic history traversal
## was allowed while the database was being imported. Without replacement invalidation
## an equal import left the overlay, and without the opening guard an edit changed the
## rules before the store could read them.

import std/[assertions, importutils, json, os, strutils, tables]
from parseSEG/model/traceindex import stationKey
import viewSEG/core/[filesystem, state, stationmoves, tracerules]
import viewSEG/core/app/listsync
from viewSEG/core/flows/files import surveyBusy
import viewSEG/core/records/[storeprotocol, storethread]
import viewSEG/core/store/db
import utils/[faultyfs, fixtures, listprojects, records, waiting]
import viewSEG/remote/tools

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
  doAssert state.said(NoIdKept)
  state.apply ruleCmd(1)
  doAssert state.undoTraceRules() and state.traceRules.len == 0
  doAssert state.redoTraceRules() and state.traceRules.lines == @[1.0]
  state.apply Command(kind: ckCloseProject)
  doAssert state.settle(not state.inProject)
  state.openProject(project)
  doAssert state.traceRules.len == 0 and not state.undoTraceRules()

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

proc boundaries() =
  withFixtures fx:
    projectChanges(fx.dir / "projects")
    idlessProject(fx.dir / "no-id")
    replacedDatabase(fx.dir / "import")
    writeRefused(fx.dir / "readonly")
    writeFailed(fx.dir / "failed")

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

  boundaries()

when isMainModule:
  main()
