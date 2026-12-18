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
## A project with no survey uses the header position even when its database is missing
## or locked. Omitting the drain in `dropOldJoins` left receiver X at 500000 instead of
## 500400 after a locked database made the survey restore fail.

import std/[assertions, math, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[project, projectnif, state, stationmoves]
from viewSEG/core/openchoice import OpenChoice
from viewSEG/core/flows/files import surveyBusy
import viewSEG/core/records/liststore
from viewSEG/core/records/storeprotocol import StoreState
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

proc checkReceiver(st: var AppState; x: float64) =
  doAssert st.settle(st.jobs.active.len == 0), "the move did not finish"
  let actual = st.sessions[0].file.index.keys[2].rcvX
  doAssert near(actual, x), "expected receiver X " & $x & ", got " & $actual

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
        doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady)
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
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != id)
        st.checkReceiver(500200)
        st.useLiveAgentLevel(alLook)
        st.checkReceiver(7000)

      block missingDatabase:
        var st = initAppState()
        st.rememberFilesIn(fx.dir / "other config")
        defer: st.shutdown()
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady)
        doAssert st.recordsFile != db and not st.project.surveyHeld
        st.apply moveCmd(101, 500300, 6000000)
        st.showRecord(record)
        st.checkReceiver(500300)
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
