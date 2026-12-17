## Trace-rule history spans the window, the plot menu and command callers.
## Seen to fail with history recorded only for window edits: undo lost both rules
## after a window put followed by an agent put. With the kind filter removed,
## Undo rules undid a station move.

import std/[assertions, json, strutils]
from parseSEG/model/traceindex import stationKey
import viewSEG/core/[state, stationmoves, tracerules]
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

when isMainModule:
  main()
