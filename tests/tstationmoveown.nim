## What a station move asks of its neighbours: the header position of a trace is read once for
## a trace (a header of (0, 0) too) from the open file's own headers; it is offered
## only when the file's units are the survey's; "Remove" takes only the moves that serve this
## station's index; a hostile note or position is refused or cleaned; moves made with no project
## are kept in the project made next, with a rule made then, and the new database's empty
## open-read does not replace them; a header move says that a dated move of the station keeps
## its time.
##
## Seen to fail: when the job reopened the path, a multiplexed file's receiver position
## was not read, and a renamed SEG-Y file's receiver position was not read.
## With a not-read header posted as a NaN position, the "was not read" tip said "no
## position";  with `askOwnPosition` not remembering a "no position" answer, the second ask of
## a (0, 0) header started a second read; with `movesAppliedTo` listing every index's move, the
## "any index" move was returned for a station with a move of its own; with `headerMoveOffered`
## still refusing moves under 1 m, "a move of half a metre is not offered". With the open-read
## applied although the carry's write is owed (`not s.pending` left out of `takeStatus`), "the
## moves did not come along". With the gather's header choice still saying the header is being
## read, "still being read" in that tip.

import std/[assertions, math, options, os, sequtils, strutils, unicode]
import parseSEG
import viewSEG/core/[filesystem, openchoice, project, state, stationmoves, tracerules]
import viewSEG/core/records/liststore
import utils/[farsurvey, faultyfs, fixtures, kindfiles, waiting]

func near(a, b: float64): bool =
  abs(a - b) <= 0.01

proc said(st: AppState; words: string): bool =
  st.log.anyIt(words in it.text)

proc moveCmd(point, x, y: float64; index = 1; fromTime = none(float64)): Command =
  Command(kind: ckStationMove, moveLine: 100, movePoint: point, moveIndex: index, moveX: x,
    moveY: y, moveHasFrom: fromTime.isSome, moveFrom: fromTime.get(0.0))

proc joined(st: var AppState; fx: Fixtures; units: JoinUnits) =
  let sps = fx.surveyFarther()
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
    JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
    JoinFile(path: sps.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
    joinUnits: units)
  doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob)

proc main*() =
  block zeroHeaderReadOnce:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.stationsSegd())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let id = st.sessions[0].base + 1
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      st.apply Command(kind: ckOwnPosition, ownTrace: id) # while it is being read
      doAssert st.settle(st.jobs.active.len == 0)
      st.apply Command(kind: ckOwnPosition, ownTrace: id) # once it is known to give none
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.ownPositionOf(id).isNone, "a header of (0, 0) gave a position"
      doAssert st.ownPositionReads == 1, "the header was read " & $st.ownPositionReads & " times"
      st.shutdown()

  block multiplexedWithoutAnIndexCache:
    withFixtures fx:
      let path = fx.dir / "mixed.sgd"
      writeMultiplexed(path)
      # The multiplexed scans have no receiver coordinates. The following record has
      # them, and its headers are also in the copy held by the open file.
      writeFile(path, readFile(path) & readFile(fx.twoSetSegd()))
      var st = initAppState() # no index cache
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let s = st.sessions[0]
      doAssert s.file.demuxPath.len > 0
      let local = 4 + 2 # four multiplexed channels, then time break, pilot and first receiver
      let id = s.base + local
      let receiver = s.file.index.keys[local]
      doAssert receiver.rcvX > 1000 and receiver.rcvY > 1000
      doAssert st.ownPositionState(id).kind == opReading
      doAssert "still being read" in ownPositionTip(opReading, "", "receiver 100/101")
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.ownPositionState(id).kind != opReading)
      let pos = st.ownPositionOf(id)
      doAssert pos.isSome and near(pos.get.x, receiver.rcvX) and near(pos.get.y, receiver.rcvY),
        "the multiplexed file's receiver position was not read: " & $st.ownPositionState(id)
      st.apply Command(kind: ckOwnPosition, ownTrace: s.base)
      doAssert st.settle(st.ownPositionState(s.base).kind != opReading)
      doAssert st.ownPositionState(s.base).kind == opNone
      let tip = ownPositionTip(opNone, "", "receiver 100/101")
      doAssert "gives receiver 100/101 no position" in tip and "not read" notin tip, tip

  when not defined(windows):
    block renamedAndReplaced:
      withFixtures fx:
        let path = fx.surveySegy()
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        let s = st.sessions[0]
        let id = s.base + 3
        let receiver = s.file.index.keys[3]
        let next = s.file.index.keys[4]
        st.joined(fx, JoinUnits(survey: suMetres, file: suMetres))
        doAssert not near(s.file.index.keys[3].rcvX, receiver.rcvX)
        moveFile(path, path & ".moved")
        st.apply Command(kind: ckOwnPosition, ownTrace: id)
        doAssert st.settle(st.jobs.active.len == 0)
        let pos = st.ownPositionOf(id)
        doAssert pos.isSome and near(pos.get.x, receiver.rcvX) and near(pos.get.y, receiver.rcvY),
          "the renamed file's receiver position was not read: " & $st.ownPositionState(id)
        removeFile(path & ".moved")
        copyFile(fx.fixedLengthSegy(), path)
        st.apply Command(kind: ckOwnPosition, ownTrace: id + 1)
        doAssert st.settle(st.jobs.active.len == 0)
        let second = st.ownPositionOf(id + 1)
        doAssert second.isSome and near(second.get.x, next.rcvX) and near(second.get.y, next.rcvY),
          "the replacement's coordinates were read"

  block sampledAndWalked:
    # Both SEG-Y index types can read an own position without an index cache.
    withFixtures fc:
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fc.fixedLengthSegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.sessions[0].facts.opened.sampled, "the fixture is not opened by sampling"
      let id = st.sessions[0].base + 3
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.ownPositionState(id).kind != opReading)
      doAssert st.ownPositionState(id).kind == opGiven, "a sampled file's position was not read"
      doAssert near(st.ownPositionOf(id).get.x, 1004)
      st.shutdown()
    withFixtures fd:
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fd.surveySegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert not st.sessions[0].facts.opened.sampled
      let id = st.sessions[0].base + 3
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.ownPositionState(id).kind != opReading)
      doAssert st.ownPositionState(id).kind == opGiven, "a walked file's position was not read"
      doAssert near(st.ownPositionOf(id).get.x, rcvX(4))
      st.shutdown()

  block unreadableHeader:
    install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    withFixtures fx:
      let path = fx.fixedLengthSegy()
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let id = st.sessions[0].base + 1
      fault(path, fkFail, {foHeaders})
      defer: release(path)
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.jobs.active.len == 0)
      let (kind, why) = st.ownPositionState(id)
      doAssert kind == opNotRead and "its drive went away or fails" in why,
        "no read failure was reported: " & $st.ownPositionState(id)
      let tip = ownPositionTip(kind, why, "receiver 100/101")
      doAssert st.ownPositionOf(id).isNone and "was not read" in tip and
        "no position" notin tip, tip

  block unitsAndOptions:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.twoSetSegd())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let id = st.sessions[0].base + 2
      doAssert st.headerUnitsProblem(id).len == 0, "no join, no problem"
      st.joined(fx, JoinUnits(survey: suFeet, file: suMetres))
      let why = st.headerUnitsProblem(id)
      doAssert "metres" in why and "feet" in why and "type the position" in why, why
      st.shutdown()
    withFixtures fz:
      # The held headers use the session's forced SEG-Y choice.
      var st = initAppState(indexCache = fz.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fz.surveySegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckReopen, reopenPath: st.sessions[0].path,
        openChoice: OpenChoice(standard: scSegy))
      doAssert st.settle(st.sessions.len == 1 and
        st.sessions[0].facts.opened.choice.standard == scSegy and st.panel(MainPanel).laidOut),
        "not reopened"
      let id = st.sessions[0].base + 3
      let kept = st.sessions[0].file.index.keys[3].rcvX
      st.apply Command(kind: ckOwnPosition, ownTrace: id)
      doAssert st.settle(st.ownPositionOf(id).isSome), "no position read with the forced standard"
      doAssert near(st.ownPositionOf(id).get.x, kept) and kept > 1000
      st.shutdown()
    withFixtures fy:
      var st = initAppState(indexCache = fy.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fy.twoSetSegd())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.joined(fy, JoinUnits(survey: suMetres, file: suMetres))
      doAssert st.headerUnitsProblem(st.sessions[0].base + 2).len == 0
      st.shutdown()

  block removeOnlyThisIndex:
    var st = initAppState()
    st.apply moveCmd(101, 1, 1, index = 0) # any index
    st.apply moveCmd(101, 2, 2, index = 1)
    let one = stationKey(100, 101, 1)
    let two = stationKey(100, 101, 2)
    doAssert st.movesAppliedTo(one).mapIt(it.x) == @[2.0], "index 1 has its own move"
    doAssert st.movesAppliedTo(two).mapIt(it.x) == @[1.0], "index 2 takes the any-index move"
    st.apply moveCmd(101, 3, 3, index = 1, fromTime = some(1.7e9))
    doAssert st.movesAppliedTo(one).len == 2
    st.shutdown()

  block hostile:
    var st = initAppState()
    var c = moveCmd(101, 1, 1)
    c.moveNote = "a\nb\x01c" & repeat("é", 200)
    st.apply c
    let note = st.project.doc.stationMoves[0].note
    doAssert note.len <= 256 and '\n' notin note and '\x01' notin note and
      note.startsWith("a b c"), note
    doAssert note.validateUtf8 == -1, "the note was cut inside a character"
    st.apply moveCmd(102, 2e9, 1)
    st.apply moveCmd(103, 1, -2e9)
    var far = moveCmd(104, 1, 1)
    far.movePoint = 1e9
    st.apply far
    far = moveCmd(104, 1, 1)
    far.moveLine = -1e8
    st.apply far
    doAssert st.project.doc.stationMoves.len == 1, "a hostile move was kept"
    doAssert st.said("within 1000000000") and st.said("below 100000000")
    st.shutdown()

  block gatherHeaderTip:
    # a file still says the header is being read; a gather says the choice is not offered
    let reading = ownPositionTip(opReading, "", "receiver 100/101")
    doAssert "still being read" in reading and "not offered" notin reading, reading
    let gather = ownPositionTip(opReading, "", "receiver 100/101", onGather = true)
    doAssert "Not offered on a receiver gather" in gather and "show the file itself" in gather and
      "still being read" notin gather, gather
    doAssert "still being read" notin ownPositionTip(opNone, "", "receiver 100/105",
      onGather = true)

  block datedKept:
    var st = initAppState()
    st.apply moveCmd(101, 5, 5, fromTime = some(1.7e9))
    st.apply moveCmd(101, 6, 6)
    doAssert st.said("A move of this station from a time on is kept")
    st.shutdown()

  block headerMoveAnySize:
    # a header position half a metre off is offered; the same position is not
    var st = initAppState()
    doAssert st.headerMoveOffered(0.5), "a move of half a metre is not offered"
    doAssert not st.headerMoveOffered(0), "a move of nothing is offered"
    st.shutdown()

  block carriedIntoNewProject:
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply moveCmd(101, 7000, 1)
      st.apply moveCmd(102, 7100, 1)
      st.apply Command(kind: ckTraceRule, ruleLine: 100, rulePoint: 101, ruleIndex: 1,
        ruleComponent: 2, ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
      let field = fx.dir / "field"
      let job = fx.dir / "job"
      createDir(field)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      # (`settle` waits for the new database's open-read too: it is empty and comes after)
      doAssert not st.listSync.opening, "the new database's lists were not read"
      doAssert st.project.doc.stationMoves.len == 2, "the moves did not come along"
      doAssert st.project.doc.traceRules.len == 1, "the rule did not come along"
      doAssert st.said("2 station moves made before the project are kept in it")
      let db = st.recordsFile
      st.shutdown()
      doAssert "(move" notin readFile(documentOf(job)), "the moves were written into the project file"
      doAssert readListsAt(db).moves.len == 2, "the moves were not kept in the records database"
      doAssert readListsAt(db).rules.len == 1, "the rule was not kept in the records database"

when isMainModule:
  main()
