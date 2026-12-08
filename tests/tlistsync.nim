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
## A project whose file still holds two moves and a rule (an older version's nodes) says at
## the open "2 station moves and 1 trace rule in this project's file were not carried over".
##
## Seen to fail: with the refusal taken out of the command dispatch (`lists.opening`),
## "the edit made while opening was not refused"; with that check and the read's checks
## also left out, "stored after the edits: @[3.0, 4.0]" (the two stored moves were gone).
## With `takeStatus` ending the wait at the store's "opening" status, "the stored moves were
## not read: @[]". With the write's request not kept as `rwLists`, "the failed write was not
## said"; with a failure said every time, "a second failure was said again"; with an answer of
## another database marking the one open, "a failed write of the database left marked the one
## open"; with a kept write not clearing the mark, "a kept write left the mark". With the
## message said whatever the counts, "a file with no old lists was said". With the empty-list
## mark left out of the Project window, "the empty moves list does not mark a failed write";
## with it left out of the Trace rules window, "the empty rules list does not mark a failed
## write". With a failed moves write marking every list, "a moves failure marked the rules".
## With an older kept answer clearing `owed`, "an older kept answer cleared the newer write's
## owed list". With the session-only notice not said at open, "the notice was not said";
## with it said for a project that has an id, "a project with an id was said to keep lists
## for this session"; with the window line left out, "does not say the session-only
## notice".

import std/[importutils, json, os, sequtils, strutils, tables]
import viewSEG/core/[agentlevels, log, project, stationmoves, tracerules]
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

proc lastMoveMarked(job, config: string) =
  ## Removing the only move while the database is locked leaves that list empty and marked,
  ## and does not mark the rules.
  storeBusyMs = 300
  var st = start(config)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.listsRead(), "the project was not made"
  st.apply moveCmd(5)
  st.apply ruleCmd(5)
  doAssert st.answered(), "the kept writes were not answered"
  doAssert st.listSync.unkept.len == 0
  var other = open(st.recordsFile, RecordsAppId, Migrations, dmReadWrite)
  other.exec("BEGIN IMMEDIATE")
  st.apply Command(kind: ckStationMove, moveLine: 5, movePoint: 1, moveIndex: 0,
    moveForget: true)
  doAssert st.answered(), "the refused write was not answered"
  doAssert st.stationMoves.len == 0, "the last move was not removed"
  doAssert st.listSync.unkept(lpMoves).len > 0,
    "removing the last move while the write fails is not marked"
  doAssert st.listSync.unkept(lpRules).len == 0, "a moves failure marked the rules"
  doAssert st.traceRules.len == 1
  other.exec("COMMIT")
  other.close()
  st.shutdown()
  storeBusyMs = 30_000

proc olderKept() =
  ## A kept answer of an older write leaves the newer write's list owed, so its failure
  ## names that list and not both.
  var sync = ListSync()
  sync.restart(StoreId(2), project = true)
  privateAccess(ListSync)
  sync.owed = {lpMoves, lpRules}
  sync.handed = @[(id: RequestId(1), parts: {lpMoves}), (id: RequestId(2), parts: {lpRules})]
  var said = initMessageLog()
  sync.written(Answer(store: StoreId(2), request: RequestId(1)), "", said)
  doAssert lpRules in sync.owed, "an older kept answer cleared the newer write's owed list"
  doAssert lpMoves notin sync.owed, "an older kept answer left its own list owed"
  sync.written(Answer(store: StoreId(2), request: RequestId(2)), "disk full", said)
  var text = ""
  for e in said: text.add e.text
  doAssert "trace rules" in text, text
  doAssert "station moves and" notin text, text
  doAssert sync.unkept(lpRules).len > 0, "the newer write's list is not marked"
  doAssert sync.unkept(lpMoves).len == 0, "a kept list was marked"

proc emptyBranchMarks() =
  ## The empty-list branch of each window draws that list's not-kept sentence.
  let root = currentSourcePath().parentDir.parentDir
  let moves = readFile(root / "src" / "viewSEG" / "ui" / "imgui" / "projectwindow.nim")
  let at = moves.find("if moves.len == 0:")
  doAssert at >= 0, "the moves empty branch is gone"
  let rest = moves[at ..< moves.find("\n  else:", at)]
  doAssert "unkept(lpMoves)" in rest, "the empty moves list does not mark a failed write"
  let rules = readFile(root / "src" / "viewSEG" / "ui" / "imgui" / "ruleswindow.nim")
  let atRules = rules.find("if ui.rows.len == 0:")
  doAssert atRules >= 0, "the rules empty branch is gone"
  let rulesRest = rules[atRules ..< rules.find("\n    else:", atRules)]
  doAssert "were not kept in the project" in rulesRest,
    "the empty rules list does not mark a failed write"

proc cutId(text: var string) =
  let at = text.find("(id ")
  doAssert at >= 0, text
  let ending = text.find(')', at)
  doAssert ending > at, text
  text.delete(at .. ending)

proc noIdProject(job, config: string) =
  ## A writable project whose file has no id says, at each open, that its lists are kept
  ## for this session only, and an edit of a move is gone at the next open.
  doAssert noIdNotice("", true) == NoIdKept
  doAssert noIdNotice("", false) == "", "a project that is not writable was given the notice"
  doAssert noIdNotice("0123456789abcdef0123456789abcdef", true) == "",
    "a project with an id was given the notice"
  var st = start(config)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.listsRead(), "the project was not made"
  doAssert st.said(NoIdKept) == 0, "a project with an id was said to keep lists for this session"
  st.shutdown()
  var text = readFile(documentOf(job))
  cutId(text)
  writeFile(documentOf(job), text)
  var again = start(config)
  again.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert again.listsRead(), "the id-less project was not opened"
  again.apply moveCmd(7)
  doAssert again.stationMoves.len == 1, "the move was not made"
  doAssert again.said(NoIdKept) == 1, "the notice was not said"
  again.shutdown()
  var third = start(config)
  third.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert third.listsRead(), "the id-less project was not opened again"
  doAssert third.said(NoIdKept) == 1, "the notice was not said again"
  doAssert third.stationMoves.len == 0, "a session-only move was kept"
  third.shutdown()
  let root = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui" / "imgui"
  for name in ["projectwindow.nim", "ruleswindow.nim"]:
    let src = readFile(root / name)
    doAssert "noIdNotice(" in src, name & " does not say the session-only notice"

proc oldNodes(job, config: string) =
  var st = start(config)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.listsRead(), "the project was not made"
  doAssert st.said("in this project's file") == 0, "a file with no old lists was said"
  st.shutdown()
  var text = readFile(documentOf(job))
  let at = text.find("(name ")
  doAssert at > 0, text
  text.insert("(stationMoves (move (line 1.0) (point 2.0) (x 3.0) (y 4.0)) " &
    "(move (line 5.0) (point 6.0) (x 7.0) (y 8.0))) (traceRules (rule (line 1.0) " &
    "(point 2.0) (index 1) (component 2) (kind killed) (on true))) ", at)
  writeFile(documentOf(job), text)
  var again = start(config)
  again.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert again.listsRead(), "the project was not opened"
  doAssert again.said("2 station moves and 1 trace rule in this project's file were not " &
    "carried over") == 1, "the old file's lists were not said"
  doAssert again.project.doc.stationMoves.len == 0 and again.project.doc.traceRules.len == 0
  again.shutdown()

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

    block oldFile:
      oldNodes(fx.dir / "old", fx.dir / "config3")

    block emptyMarked:
      lastMoveMarked(fx.dir / "empty", fx.dir / "config4")
      olderKept()
      emptyBranchMarks()

    block noId:
      noIdProject(fx.dir / "noid", fx.dir / "config5")

when isMainModule:
  main()
