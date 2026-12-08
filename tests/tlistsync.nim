## A project's station moves and trace rules with its records database (`app/listsync`).
##
## Opened again, a project with two moves and two rules has not read them when it is first
## open: a window's move, a window's rule and an agent's move made then are refused with
## "the project is still opening", and the database keeps all it held. Once the lists are
## read, the same edits are added to them: four moves and three rules are stored.
##
## A write the database refuses (another connection holds its write lock) is said once in
## Messages, "The station moves were not kept: ...", the move stays in effect, and a second
## refused write is not said again; once a write is kept, both lists are stored and nothing
## is marked not kept. A failed answer of a database no longer open is said and does not mark
## the one open now.
##
## Seen to fail: with the refusal taken out of the command dispatch (`lists.opening`),
## "the edit made while opening was not refused"; with that check and the read's checks
## also left out, "stored after the edits: @[3.0, 4.0]" (the two stored moves were gone).
## With `takeStatus` ending the wait at the store's "opening" status, "the stored moves were
## not read: @[]". With the write's request not kept as `rwLists`, "the failed write was not
## said"; with a failure said every time, "a second failure was said again"; with an answer of
## another database marking the one open, "a failed write of the database left marked the one
## open"; with a kept write not clearing the mark, "a kept write left the mark".

import std/[importutils, json, os, sequtils, strutils, tables]
import viewSEG/core/[agentlevels, log, stationmoves, tracerules]
import viewSEG/core/state {.all.}
import viewSEG/core/store/db
import viewSEG/core/records/[liststore, schema, storeprotocol, storethread]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

proc start(config: string): AppState =
  createDir(config)
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): int =
  st.log.countIt(part in it.text)

proc moveCmd(line: float64): Command =
  Command(kind: ckStationMove, moveLine: line, movePoint: 1, moveIndex: 0, moveX: line * 10,
    moveY: 2.0)

proc ruleCmd(line: float64): Command =
  Command(kind: ckTraceRule, ruleLine: line, rulePoint: 1, ruleIndex: 0, ruleComponent: 2,
    ruleKind: rkKilled, ruleOn: true, ruleAlways: true)

func agentMove(line: float64): string =
  $(%*{"kind": "station move", "moveLine": line, "movePoint": 1, "moveIndex": 0,
    "moveX": line * 10, "moveY": 2.0})

proc listsRead(st: var AppState): bool =
  st.settle(st.inProject and not st.listSync.opening)

proc lines(moves: StationMoves): seq[float64] =
  for m in moves: result.add m.station.line

proc answered(st: var AppState): bool =
  ## Every write handed to the store thread has its answer taken.
  privateAccess(AppState)
  waitUntil((discard st.drainInbox(); st.recRequests.len == 0))

proc failedWrites(job, config: string) =
  storeBusyMs = 300 # (a locked database answers soon)
  var st = start(config)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.listsRead(), "the project was not made"
  var other = open(st.recordsFile, RecordsAppId, Migrations, dmReadWrite)
  other.exec("BEGIN IMMEDIATE")
  st.apply moveCmd(5)
  doAssert st.answered(), "the write was not answered"
  doAssert st.said("The station moves were not kept: ") == 1, "the failed write was not said"
  doAssert st.listSync.unkept.len > 0, "the failed write is not marked"
  doAssert st.stationMoves.lines == @[5.0], "the move is not in effect"
  st.apply ruleCmd(5)
  doAssert st.answered()
  doAssert st.said("were not kept") == 1, "a second failure was said again"
  other.exec("COMMIT")
  other.close()
  st.apply moveCmd(6)
  doAssert st.answered()
  doAssert st.listSync.unkept.len == 0, "a kept write left the mark"
  let db = st.recordsFile
  st.shutdown()
  storeBusyMs = 30_000
  let kept = readListsAt(db)
  doAssert kept.moves.lines == @[5.0, 6.0] and kept.rules.len == 1, $kept.moves.lines

proc staleAnswer() =
  var sync = ListSync()
  sync.restart(StoreId(2), project = true)
  var said = initMessageLog()
  sync.written(Answer(store: StoreId(1)), "disk full", said)
  doAssert said.len == 1, "a failed write of the database left was not said"
  doAssert sync.unkept.len == 0, "a failed write of the database left marked the one open"
  sync.written(Answer(store: StoreId(2)), "disk full", said)
  doAssert sync.unkept == "disk full" and said.len == 2

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let job = fx.dir / "job"

    block editWhileOpening:
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.listsRead(), "the project was not made"
      for line in [1.0, 2.0]:
        st.apply moveCmd(line)
        st.apply ruleCmd(line)
      let db = st.recordsFile
      st.shutdown()
      doAssert readListsAt(db).moves.len == 2 and readListsAt(db).rules.len == 2

      var again = start(config)
      again.agentLevel = alKeep
      again.apply Command(kind: ckOpenProject, projectPath: job)
      # one drain at a time: the open status is posted after the drain that opens the project
      doAssert waitUntil((discard again.drainInbox(); again.inProject)), "not opened"
      doAssert again.listSync.opening, "the open-read came with the open"
      again.apply moveCmd(3)
      again.apply ruleCmd(3)
      var applied = false
      let raw = again.runCommand(Frontend(), agentMove(4), applied)
      doAssert again.said(StillOpeningWords) == 3, "the edit made while opening was not refused"
      doAssert "still opening" in raw, raw
      doAssert again.listsRead(), "the lists were not read"
      doAssert again.project.doc.stationMoves.lines == @[1.0, 2.0],
        "the stored moves were not read: " & $again.project.doc.stationMoves.lines
      doAssert again.project.doc.traceRules.len == 2
      again.apply moveCmd(3)
      again.apply ruleCmd(3)
      discard again.runCommand(Frontend(), agentMove(4), applied)
      doAssert applied
      doAssert waitUntil((discard again.drainInbox(); again.jobs.active.len == 0))
      again.shutdown()
      let kept = readListsAt(db)
      doAssert kept.moves.lines == @[1.0, 2.0, 3.0, 4.0],
        "stored after the edits: " & $kept.moves.lines
      doAssert kept.rules.len == 3, "stored rules: " & $kept.rules.len

    block writeFailed:
      failedWrites(fx.dir / "failing", fx.dir / "config2")

    block stale:
      staleAnswer()

when isMainModule:
  main()
