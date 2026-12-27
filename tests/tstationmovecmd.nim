## The station move command (`ckStationMove`) and the read of a trace's own header position
## (`ckOwnPosition`): a move is added, replaced by the same station and time, forgotten; with no
## project it holds for this run only and says so, and the file on disk is
## not changed; the message gives the distance; the open file's receiver keys follow the move and
## are restored when it is forgotten; the header position of a trace is the file's own after a
## survey join has overwritten the keys and a move has replaced them.
##
## Seen to fail: with `ownPositionOf` answering from the keys in memory, the header position
## after the join was the survey's 500050 and not the file's 500000.
## With `queueOpenMoves` forgetting a move while its job had not yet posted what it replaced,
## the keys stayed moved (about 2 runs in 10, then the wait for the restore ran out).
##
## The same holds for a move made while the project's question for its held survey files is
## still pending (`askingHeld`): the empty answer, and the unavailable one of a database
## that is locked, apply it (`takeHeldAsk` -> `dropOldJoins` -> `drainProjectMoves`), by the
## window, by an agent and by undo, with the record open before the move and opened after it.
## Sending the held-files request before the lists were read refused the move, leaving X at 7000
## instead of 500100. Omitting the drain left the header position where it was. "The database missing"
## in the `missingDatabase` blocks is a fresh empty one, an answer with no files; a database
## that cannot be opened answers `akUnavailable` (the locked blocks).
##
## A project with no survey uses the header position even when its database is missing
## or locked. Omitting the drain in `dropOldJoins` left receiver X at 500000 instead of
## 500400 after a locked database made the survey restore fail.

import std/[assertions, importutils, math, options, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[inbox, project, state, stationmoves]
from viewSEG/core/app/surveystate import SurveyState
from viewSEG/core/openchoice import OpenChoice
from viewSEG/core/flows/files import surveyBusy, surveyWorkRuns
import viewSEG/core/records/liststore
from viewSEG/core/store/db import Database
from viewSEG/core/records/storeprotocol import AnswerKind, NoRequest, StoreState, `==`
from viewSEG/core/records/storethread import storeBusyMs
import utils/[farsurvey, fixtures, listprojects, steps, waiting]

func near(a, b: float64): bool =
  abs(a - b) <= 0.01

proc said(st: AppState; words: string): bool =
  st.log.anyIt(words in it.text)

proc moveCmd(point, x, y: float64; was = (x: NaN, y: NaN); fromTime = none(float64)): Command =
  ## A move of receiver line 100, `point`, index 1.
  Command(kind: ckStationMove, moveLine: 100, movePoint: point, moveIndex: 1, moveX: x,
    moveY: y, moveWasX: was.x, moveWasY: was.y, moveHasWas: was.x == was.x,
    moveHasFrom: fromTime.isSome, moveFrom: fromTime.get(0.0), moveNote: "moved in the field")

proc showRecord(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
    "the record did not open"

proc asking(st: AppState): bool =
  ## The question for the held survey files is asked and not answered (`askingHeld`).
  st.surveyBusy and not st.surveyWorkRuns

proc checkReceiver(st: var AppState; x: float64) =
  doAssert st.settle(st.jobs.active.len == 0), "the move did not finish"
  let actual = st.sessions[0].file.index.keys[2].rcvX
  doAssert near(actual, x), "expected receiver X " & $x & ", got " & $actual

type Way = enum
  byWindow, byAgent, byUndo

proc holdHeldReply(st: var AppState): Msg =
  # Keep the store's actual reply aside so a record can open while the question is out.
  privateAccess(AppState)
  privateAccess(SurveyState)
  let request = st.survey.heldAsk
  doAssert request != NoRequest, "the held-files request did not follow the list read"
  var mail: seq[Msg] = @[]
  var reply = none(Msg)
  doAssert waitUntil(block:
    st.inbox.drainInto(mail)
    for message in mail.mitems:
      if message.kind == mkRecordsPage and message.recAnswer.request == request:
        reply = some(move message)
      else:
        st.heldMail.add(move message)
    reply.isSome), "the store did not answer the held-files request"
  result = move(reply.get)

proc movedWhileAsking(dir, config, job, record: string; way: Way; opened: bool; lockPath: string;
    base: float64) =
  ## Opens `job` and makes a move after the question for the held survey files is asked and
  ## before its answer is taken; the answer then applies it.
  privateAccess(AppState)
  privateAccess(SurveyState)
  let wait = storeBusyMs
  storeBusyMs = 100
  defer: storeBusyMs = wait
  let locked = lockPath.len > 0
  var other = if locked: lockWrites(lockPath) else: Database()
  defer:
    if locked: unlockWrites(other)
  var st = initAppState()
  st.rememberFilesIn(dir / config)
  defer: st.shutdown()
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert waitUntil((discard st.drainInbox(); st.inProject)), "the project did not open"
  doAssert st.listSync.opening and st.projectSurveyLoading,
    "matching did not wait for the database to open"
  doAssert st.survey.heldAsk == NoRequest, "the held-files request was sent before the list read"
  doAssert waitUntil((discard st.drainInbox(); not st.listSync.opening)), "the list read did not end"
  let reply = st.holdHeldReply()
  let answer = if locked: akUnavailable else: akOk
  doAssert reply.recAnswer.kind == answer and reply.recAnswer.surveyFiles.len == 0,
    "expected no held survey files and an answer of " & $answer
  let baseline = st.project.doc.stationMoves
  if base == 7000:
    doAssert baseline.mapIt(it.x) == @[7000.0, 7100.0], "the database's moves were not read"
  if opened:
    st.showRecord(record)
    st.checkReceiver(500000)
  doAssert st.asking, "the held-files question was not pending at the move"
  var expected = 500100.0
  case way
  of byWindow: st.apply moveCmd(101, 500100, 6000000)
  of byAgent:
    st.useLiveAgentLevel(alChange)
    var edit = moveCmd(101, 500200, 6000000)
    edit.origin = coAgent
    st.apply edit
    expected = 500200
  of byUndo:
    st.apply moveCmd(101, 500100, 6000000)
    doAssert st.undoKeptEdit(), "the pending move could not be undone"
    expected = base
  doAssert not st.said("the project is still opening"),
    "the pending station move was refused because its lists were still opening"
  doAssert st.asking, "the move took the answer"
  st.heldMail.add(reply)
  doAssert st.settle(not st.surveyBusy), "the held-files check did not finish"
  if not opened: st.showRecord(record)
  st.checkReceiver(expected)
  let kept = st.project.doc.stationMoves
  if way == byWindow:
    let expectedMoves = if base == 7000: @[expected, 7100.0] else: @[expected]
    doAssert kept.mapIt(it.x) == expectedMoves, "the window move did not merge with the saved list"
  else:
    doAssert kept == baseline, "the temporary or undone move changed the saved list"
  if not locked:
    doAssert st.settle(st.recRequests.len == 0), "the merged list's write did not finish"
    doAssert readListsAt(st.recordsFile).moves == kept, "the database did not keep the merged list"

proc main*() =
  block commandOnTheList:
    withFixtures fx:
      var st = initAppState()
      st.apply moveCmd(101, 500050, 6000000, (x: 500000.0, y: 6000000.0))
      doAssert st.project.doc.stationMoves.len == 1
      doAssert st.said("Receiver 100/101 is moved 50.0 units") and st.said(
          "(500050.00, 6000000.00)") and
        st.said("for this run only (no project is open)"), $st.log.mapIt(it.text)
      st.apply moveCmd(101, 7100, 1)
      doAssert st.project.doc.stationMoves.len == 1 and
        near(st.project.doc.stationMoves[0].x, 7100), "the same station and time replaces"
      st.apply moveCmd(101, 7200, 1, fromTime = some(1.7e9))
      doAssert st.project.doc.stationMoves.len == 2
      doAssert st.said("from 2023-11-14 22:13:20 UTC on")
      var forget = moveCmd(101, 0, 0, fromTime = some(1.7e9))
      forget.moveForget = true
      st.apply forget
      doAssert st.project.doc.stationMoves.len == 1 and st.said("is removed")
      st.apply forget
      doAssert st.said("no move of receiver 100/101 from 2023-11-14 22:13:20 UTC on is kept")
      var bad = moveCmd(101, NaN, 1)
      st.apply bad
      doAssert st.project.doc.stationMoves.len == 1, "a position that is no number was kept"
      bad = moveCmd(101, 1, 1)
      bad.moveIndex = -1
      st.apply bad
      doAssert st.project.doc.stationMoves.len == 1
      st.shutdown()

  block inAProject:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      let field = fx.dir / "field"
      let job = fx.dir / "job"
      createDir(field)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      let rev = st.project.revision
      st.apply moveCmd(101, 7000, 1)
      doAssert st.project.revision > rev, "the project was not marked changed"
      doAssert st.said("in the project") and not st.said("for this run only")
      let db = st.recordsFile
      st.shutdown()
      doAssert "stationMoves" notin readFile(documentOf(job)), "the move was written into the project file"
      let kept = readListsAt(db)
      doAssert kept.moves.len == 1 and near(kept.moves[0].x, 7000), "the move was not kept in the records database"

      let record = fx.twoSetSegd()
      block neverImported:
        var st = initAppState()
        st.rememberFilesIn(fx.dir / "config")
        defer: st.shutdown()
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady),
          "the project did not open"
        st.showRecord(record)
        st.checkReceiver(7000)
        st.apply moveCmd(101, 500100, 6000000)
        st.checkReceiver(500100)
        doAssert st.undoKeptEdit()
        st.checkReceiver(7000)
        st.useLiveAgentLevel(alChange)
        var edit = moveCmd(101, 500200, 6000000)
        edit.origin = coAgent
        st.apply edit
        st.checkReceiver(500200)
        let id = st.sessions[0].id
        st.apply Command(kind: ckReopen, reopenPath: record,
          openChoice: OpenChoice(verifyAll: true))
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id),
          "the record did not reopen"
        st.checkReceiver(500200)
        st.useLiveAgentLevel(alLook)
        st.checkReceiver(7000)

      block missingDatabase:
        var st = initAppState()
        st.rememberFilesIn(fx.dir / "other config")
        defer: st.shutdown()
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady),
          "the project did not open"
        doAssert st.recordsFile != db and not st.project.surveyHeld
        st.apply moveCmd(101, 500300, 6000000)
        st.showRecord(record)
        st.checkReceiver(500300)
        doAssert st.undoKeptEdit()
        st.checkReceiver(500000)
        st.apply moveCmd(101, 500350, 6000000)
        st.checkReceiver(500350)
        st.useLiveAgentLevel(alChange)
        var edit = moveCmd(101, 500360, 6000000)
        edit.origin = coAgent
        st.apply edit
        st.checkReceiver(500360)
        doAssert not st.surveyBusy

      block lockedDatabase:
        let wait = storeBusyMs
        storeBusyMs = 100
        defer: storeBusyMs = wait
        var other = lockWrites(db)
        defer: unlockWrites(other)
        const phase = "making the survey kept in the project"
        installSteps()
        defer: setJobHook(nil)
        var st = initAppState()
        st.rememberFilesIn(fx.dir / "config")
        defer: st.shutdown()
        holdStep(phase)
        defer: releaseStep(phase)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.recordsStatus.state == ssUnavailable and
          st.project.survey == srLoading and inStep(phase).len > 0), "no restore after the lock"
        st.showRecord(record)
        st.apply moveCmd(101, 500400, 6000000)
        releaseStep(phase)
        doAssert st.settle(st.project.survey == srFailed and not st.surveyBusy),
          "the failed restore did not end"
        st.checkReceiver(500400)
        doAssert st.undoKeptEdit()
        st.checkReceiver(500000)

  block movesWhileTheQuestionIsPending:
    for way in Way:
      for opened in [false, true]:
        withFixtures fx:
          let record = fx.twoSetSegd()
          let job = fx.dir / "job"
          var st = initAppState()
          st.rememberFilesIn(fx.dir / "config")
          createDir(fx.dir / "field")
          st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
          doAssert waitUntil((discard st.drainInbox(); st.inProject)), "the project was not made"
          doAssert waitUntil((discard st.drainInbox(); not st.listSync.opening)),
            "the new project's list read did not end"
          doAssert not st.surveyBusy, "a new project should not check for a held survey"
          st.apply moveCmd(101, 7000, 1)
          st.apply moveCmd(102, 7100, 2)
          let db = st.recordsFile
          st.shutdown()
          # A locked database gives an unavailable answer. Test it before changing its list.
          movedWhileAsking(fx.dir, "config", job, record, way, opened, db, 500000)
          # A database with saved moves and no survey files.
          movedWhileAsking(fx.dir, "config", job, record, way, opened, "", 7000)
          # A fresh database with neither moves nor survey files.
          movedWhileAsking(fx.dir, "other config", job, record, way, opened, "", 500000)

  block keysFollowAndOwnPosition:
    withFixtures fx:
      let own = fx.twoSetSegd()
      let sps = fx.surveyFarther()
      var st = initAppState(indexCache = fx.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: own)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.survey.findTraces(st.sessions[0].id) >= 0)
      let id = st.sessions[0].base + 2 # receiver line 100, point 101
      template keys(t: int): untyped = st.sessions[0].file.index.keys[t]
      doAssert near(keys(2).rcvX, 500000), "the header's own position"
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
          JoinFile(path: sps.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob)
      doAssert near(keys(2).rcvX, 500050), "the survey did not replace the header: " &
        $keys(2).rcvX
      doAssert st.ownPositionOf(id).isNone, "read before it was asked"
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.ownPositionOf(id).isSome), "the header position was not read"
      let header = st.ownPositionOf(id).get
      doAssert near(header.x, 500000) and near(header.y, 6000000),
        "the position is not the file's own: " & $header
      # a move replaces the keys; the header position stays the file's
      st.apply moveCmd(101, 500100, 6000000, (x: 500050.0, y: 6000000.0))
      doAssert st.said("Receiver 100/101 is moved 50.0 m:"), $st.log.mapIt(it.text)
      doAssert st.settle(near(keys(2).rcvX, 500100)), "the move did not reach the keys"
      doAssert near(keys(3).rcvX, rcvX(2) + 50.0), "another station kept the survey's position"
      doAssert near(st.ownPositionOf(id).get.x, 500000)
      var forget = moveCmd(101, 0, 0)
      forget.moveForget = true
      st.apply forget
      doAssert st.settle(near(keys(2).rcvX, 500050)), "forgetting did not restore the survey"
      doAssert near(st.ownPositionOf(id).get.x, 500000)
      st.shutdown()

when isMainModule:
  main()
