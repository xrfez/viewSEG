## Station moves and trace rules in the records database (`liststore`, `schema`).
## A write replaces both lists in one transaction. A read rebuilds them through
## `add` and `put` and raises on a bad ordinal, a gap in `n`, a duplicate, or an
## index out of range. Opening a project store reads them; a failed read leaves
## the database unavailable and does not install empty lists. A write to the
## user's database is refused. A path read of a missing file is empty.
##
## Seen to fail: with the deletes skipped, "UNIQUE constraint failed:
## station_move.n". With the kind check skipped, "value out of range: 9".
## With the `n` check skipped, "a gap was read". With the index check skipped,
## "value out of range: 40000". With the duplicate-length check skipped, "a
## duplicate move was read". With the user-store refusal skipped, "the user's
## database took a lists write". With a failed read left ready, "a bad lists
## table opened ready". With the `has_from` check removed, "a time flag of 2
## was accepted". With the notch foreign key removed, "a notch with no rule
## was accepted".

import std/[monotimes, options, os, strutils, times]
import parseSEG
import viewSEG/core/[inbox, processing, stationmoves, tracerules]
import viewSEG/core/store/db
import viewSEG/core/records/[liststore, schema, storeprotocol, storethread]

proc tempFolder(): string =
  result = getTempDir() / ("tliststore-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc sampleMoves(): StationMoves =
  var dated = StationMove(station: stationKey(12.34, 56.78, 2), x: 1.0 / 3.0, y: -2.5,
    note: "quoted \"note\" café")
  dated.fromTime = some(1_700_000_000.123456789)
  dated.elev = some(-1.25e-6)
  result.add dated
  result.add StationMove(station: stationKey(1.0, 2.0, -1), x: 0.0, y: 0.0)

proc sampleRules(): TraceRules =
  doAssert result.put(TraceRule(station: stationKey(12.34, 56.78, 2), component: 0,
    kind: rkKilled, on: true, always: true))
  doAssert result.put(TraceRule(station: stationKey(9.0, 9.0, 0), component: 1,
    kind: rkReversed, on: true, fromTime: 50.0))
  doAssert result.put(TraceRule(station: stationKey(3.5, 4.25, 1), component: 255,
    kind: rkFilter, on: false, fromTime: 100.5,
    filter: OwnFilter(place: fpInstead, spec: Processing(raw: true, aux: true, dc: dcMean,
      band: pbBandPass, notches: @[
        NotchFilter(on: false, hz: 50, widthHz: 1.5, harmonics: 3),
        NotchFilter(on: true, hz: 60, widthHz: 2, harmonics: 1)]))))

proc refused(d: Database; sql: string): bool =
  try:
    d.exec sql
  except StoreError as e:
    result = e.code == StoreConstraint

proc count(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

type Mail = object
  box: Inbox
  all: seq[Msg]

proc pump(m: var Mail) =
  var got: seq[Msg]
  m.box.drainInto(got)
  for x in got.mitems:
    m.all.add move x

proc stateOf(m: var Mail; store: StoreId): StoreStatus =
  let deadline = getMonoTime() + initDuration(seconds = 30)
  while getMonoTime() < deadline:
    m.pump()
    for x in m.all:
      if x.kind == mkRecordsState and x.recStatus.store == store and
          x.recStatus.state in {ssReady, ssReadOnly, ssUnavailable}:
        return x.recStatus
    sleep 2
  doAssert false, "the state of store " & $store & " never became one asked for"

proc main*() =
  doAssert ord(rkReversed) == 0 and ord(rkKilled) == 1 and ord(rkExcluded) == 2 and
    ord(rkFilter) == 3, "RuleKind ordinals changed"
  doAssert ord(fpAfter) == 0 and ord(fpInstead) == 1, "FilterPlace ordinals changed"
  doAssert ord(dcNone) == 0 and ord(dcMean) == 1 and ord(dcTrend) == 2,
    "DcRemoval ordinals changed"
  doAssert ord(pbNone) == 0 and ord(pbLowCut) == 1 and ord(pbHighCut) == 2 and
    ord(pbBandPass) == 3, "PassBand ordinals changed"
  let dir = tempFolder()
  try:
    let path = dir / "lists.vsdb"
    block roundTrip:
      var d = open(path, RecordsAppId, Migrations)
      let moves = sampleMoves()
      let rules = sampleRules()
      d.writeLists(moves, rules)
      let back = d.readLists()
      doAssert back.moves == moves, "moves did not round-trip"
      doAssert back.rules == rules, "rules did not round-trip"
      doAssert d.count("SELECT count(*) FROM trace_rule_notch") == 2
      var one = StationMoves()
      one.add StationMove(station: stationKey(8.0, 8.0, 0), x: 1.0, y: 2.0, note: "only")
      d.writeLists(one, TraceRules())
      let again = d.readLists()
      doAssert again.moves == one, "a second write left the first move"
      doAssert again.rules.len == 0
      doAssert d.count("SELECT count(*) FROM station_move") == 1
      doAssert d.count("SELECT count(*) FROM trace_rule") == 0
      doAssert d.count("SELECT count(*) FROM trace_rule_notch") == 0,
        "a second write left a notch"
      d.writeLists(StationMoves(), TraceRules())
      doAssert d.readLists() == (moves: StationMoves(), rules: TraceRules())
      doAssert d.refused("INSERT INTO station_move(n, line, point, idx, has_from, x, y, " &
        "has_elev, note) VALUES(0, 1, 2, 0, 2, 0, 0, 0, '')"),
        "a time flag of 2 was accepted"
      doAssert d.refused("INSERT INTO trace_rule_notch(rule_n, n, hz, width_hz, harmonics, " &
        "on_notch) VALUES(9, 0, 60, 2, 1, 1)"), "a notch with no rule was accepted"
      d.close()
      let at = readListsAt(path)
      doAssert at.moves.len == 0 and at.rules.len == 0
      let missing = readListsAt(dir / "no-such.vsdb")
      doAssert missing.moves.len == 0 and missing.rules.len == 0
    block badRows:
      var d = open(path, RecordsAppId, Migrations)
      d.writeLists(sampleMoves(), sampleRules())
      d.exec "UPDATE trace_rule SET kind = 9 WHERE n = 0"
      var badKind = false
      try:
        discard d.readLists()
      except ValueError as e:
        badKind = "not a known value" in e.msg
      doAssert badKind, "a bad kind was read"
      d.exec "UPDATE trace_rule SET kind = 1 WHERE n = 0"
      d.exec "UPDATE station_move SET n = n + 10"
      var gap = false
      try:
        discard d.readLists()
      except ValueError as e:
        gap = "not stored in order" in e.msg
      doAssert gap, "a gap was read"
      d.exec "UPDATE station_move SET n = n - 10"
      d.exec "UPDATE station_move SET idx = 40000 WHERE n = 0"
      var wide = false
      try:
        discard d.readLists()
      except ValueError as e:
        wide = "out of range" in e.msg
      doAssert wide, "an index out of range was read"
      d.exec "UPDATE station_move SET idx = 0 WHERE n = 0"
      d.exec "INSERT INTO station_move(n, line, point, idx, has_from, x, y, has_elev, note) " &
        "SELECT (SELECT max(n) + 1 FROM station_move), line, point, idx, has_from, x, y, " &
        "has_elev, note FROM station_move WHERE n = 0"
      var twice = false
      try:
        discard d.readLists()
      except ValueError as e:
        twice = "stored twice" in e.msg
      doAssert twice, "a duplicate move was read"
      d.close()
    block thread:
      var mail = Mail(box: initInbox())
      let th = newStoreThread(mail.box.poster())
      let id = th.openStore(path, skProject)
      let st = mail.stateOf(id)
      doAssert st.state == ssUnavailable, "a bad lists table opened ready"
      doAssert not st.hasLists, "a failed read installed lists"
      doAssert "not a known value" in st.why or "stored twice" in st.why or
        "out of range" in st.why or "not stored in order" in st.why, st.why
      doAssert th.stop()
    block writeThrough:
      var d = open(path, RecordsAppId, Migrations)
      d.exec "DELETE FROM trace_rule_notch"
      d.exec "DELETE FROM trace_rule"
      d.exec "DELETE FROM station_move"
      d.close()
      var mail = Mail(box: initInbox())
      let th = newStoreThread(mail.box.poster())
      let id = th.openStore(path, skProject)
      let st = mail.stateOf(id)
      doAssert st.state == ssReady and st.hasLists and st.stationMoves.len == 0 and
        st.traceRules.len == 0, "an open did not read the lists"
      let moves = sampleMoves()
      let rules = sampleRules()
      let wrote = th.ask(listsWriteRequest(id, moves, rules), 30_000)
      doAssert wrote.kind == akOk, wrote.why
      let read = th.ask(listsReadRequest(id), 30_000)
      doAssert read.kind == akOk and read.listsRead, read.why
      doAssert read.stationMoves == moves and read.traceRules == rules,
        "the store read did not see the write"
      let userPath = dir / "user.vsdb"
      let user = th.openStore(userPath, skUser)
      let userState = mail.stateOf(user)
      doAssert userState.state == ssReady and not userState.hasLists,
        "the user's database reported project lists"
      let refused = th.ask(listsWriteRequest(user, moves, rules), 30_000)
      doAssert refused.kind == akUnavailable, "the user's database took a lists write"
      doAssert "does not hold station moves" in refused.why, refused.why
      let gone = th.ask(listsReadRequest(NoStore, dir / "missing.vsdb", "p1"), 30_000)
      doAssert gone.kind == akOk and gone.listsRead and gone.projectId == "p1" and
        gone.stationMoves.len == 0 and gone.traceRules.len == 0, gone.why
      let byPath = th.ask(listsReadRequest(NoStore, path, "p1"), 30_000)
      doAssert byPath.kind == akOk and byPath.stationMoves == moves and
        byPath.traceRules == rules, "a path read did not see the project file"
      doAssert th.stop()
  finally:
    removeDir(dir)
  echo "tliststore: ok"

when isMainModule:
  main()
