## Without pick_mark in the survey step a fresh database lacks the table.
## Without the join transfer the duplicate's verdict disappears on deletion.
## Without validation a bad mark can replace a good one.

## Without the bare-content exclusions, recent marks can be compacted away.
## Without project and availability checks, writes can go to the wrong store.
## Without the queued write check, close can pass a pending mark.

## Without the in-place table a step-5 database an earlier build made (no pick_mark) is set
## aside on a writable open, refused on a read-only one, and its copy called older; without
## the refusal of a table that cannot be added, the store thread fails on the open.
## Without the one refusal an unopenable store keeps marks no request can name.
## Without the row skip one bad stored row hides every other mark of its content; without
## its log line the store thread drops it unsaid.
## Without the cut a reason grows without bound.

import std/[assertions, locks, options, os, sequtils, strutils, tempfiles]
from std/importutils import privateAccess
import viewSEG/core/inbox
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, travelnames, travelstore]
from viewSEG/core/stationmoves import MaxMoveNote
import viewSEG/core/records/storethread {.all.}
import viewSEG/core/store/db

const
  WaitMs = 30_000
  Judgment = PickMark(trace: 0, source: psAgent, verdict: pvBad, reason: "early by over 5 ms",
    snr: some(3.25), residualMs: some(-8.5), polarity: -1, algorithmMs: some(1.5),
    modelMs: some(10.0), basis: high(uint64), madeAt: 41)
  Manual = PickMark(trace: 0, source: psUser, pickMs: some(0.0), madeAt: 44)
  Unknown = PickMark(trace: 1, source: psAgent, verdict: pvCannotJudge, reason: "no signal",
    madeAt: 46)

proc checked(th: StoreThread; req: sink Request): Answer =
  result = th.ask(req, WaitMs)
  doAssert result.kind == akOk, result.why

proc addContent(th: StoreThread; store: StoreId; quick: uint64): ContentId =
  let ans = th.checked(writeRequest(store, @[contentOp(100, quick, none(uint64), 2, 10,
    "same.sgy", "same.sgy", 10)]))
  doAssert ans.results[0].failed.len == 0
  result = ans.results[0].id

proc earlierStepFive(path: string) =
  ## A database as a build of step 5 from before `pick_mark` made it, with a survey file
  ## and a shot.
  var d = open(path, RecordsAppId, Migrations[0..3] & Migrations[4].replace(AddPickMark, ""))
  d.exec "INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) " &
    "VALUES(1,'sps','RS','survey.sps','survey.sps',0,'')"
  d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
    "source_type, source_id) VALUES(7, 1, 'live', 1, 'airgun', 's1')"
  d.exec "PRAGMA journal_mode=DELETE"
  d.close()

proc readAll(d: Database; id: ContentId): seq[PickMark] =
  var skipped: seq[string] = @[]
  result = d.readPicks(id, skipped)
  doAssert skipped.len == 0, skipped[0]

proc kept(path: string): bool =
  ## The survey file and the shot `earlierStepFive` wrote are still there.
  var d = open(path, RecordsAppId, Migrations, dmReadOnly)
  result = d.prepare("SELECT 1 FROM survey_file WHERE name='survey.sps'").step() and
    d.prepare("SELECT 1 FROM job_source WHERE time_utc_us=7").step()
  d.close()

proc main*() =
  let dir = createTempDir("tpickstore-", "")
  defer: removeDir(dir)
  block fresh:
    let d = open(dir / "new.vsdb", RecordsAppId, Migrations)
    let st = d.prepare("""SELECT count(*) FROM pragma_table_list
      WHERE name = 'pick_mark' AND strict = 1 AND wr = 1""")
    doAssert st.step() and st.columnInt(0) == 1, "missing strict pick_mark"
    doAssert Migrations.len == 5, "picks need the survey step"

  let box = initInbox()
  let th = newStoreThread(box.poster())
  defer: th.stop()
  let path = dir / RecordsFile
  block previousStep:
    var old = open(path, RecordsAppId, Migrations[0..3])
    old.exec "INSERT INTO meta(key, int) VALUES ('old', 1)"
    old.close()
    let project = th.openStore(path, skProject)
    discard th.checked(closeRequest(project))
    let aside = dir / oldSchemaName(4, 1)
    doAssert fileExists(aside), "step four was not set aside"
    let before = open(aside, RecordsAppId, Migrations[0..3], dmReadOnly)
    doAssert before.prepare("SELECT 1 FROM meta WHERE key='old'").step()

  let first = th.openStore(path, skProject)
  let dup = th.addContent(first, 1)
  let keep = th.addContent(first, 2)
  let changed = th.addContent(first, 3)
  var override = Judgment
  override.trace = 1
  override.verdict = pvGood
  override.pickMs = some(12.75)
  override.reason = "within 5 ms"
  override.madeAt = 50
  block roundTrip:
    let sent = th.send(picksWriteRequest(first, dup, @[Unknown, Manual, Judgment]))
    let page = th.send(picksReadRequest(first, dup))
    discard th.checked(closeRequest(first))
    var mail: seq[Msg] = @[]
    box.drainInto(mail)
    var wrote, read = false
    for msg in mail:
      case msg.kind
      of mkRecordsDone:
        if msg.recAnswer.request == sent:
          wrote = msg.recAnswer.kind == akOk
      of mkRecordsPage:
        if msg.recAnswer.request == page:
          read = msg.recAnswer.picks == @[Manual, Judgment, Unknown]
      else: discard
    doAssert wrote and read, "pick mail did not round trip"

  let project = th.openStore(path, skProject)
  block reopened:
    doAssert th.checked(picksReadRequest(project, dup)).picks == @[Manual, Judgment, Unknown]
    doAssert th.checked(picksReadRequest(project, changed)).picks.len == 0
    doAssert not fileExists(dir / oldSchemaName(4, 2))
    doAssert not fileExists(dir / oldSchemaName(5, 1))
    discard th.checked(picksWriteRequest(project, keep, @[override]))
    var earlier = Judgment
    earlier.madeAt = 4
    discard th.checked(picksWriteRequest(project, keep, @[earlier]))
    let joined = th.checked(writeRequest(project, @[joinOp(dup, keep, 55)]))
    doAssert joined.results[0].join.done, joined.results[0].failed
    doAssert th.checked(picksReadRequest(project, keep)).picks == @[Manual, Judgment, override],
      "join lost verdict"
    doAssert th.checked(picksReadRequest(project, dup)).picks.len == 0
    discard th.checked(picksWriteRequest(project, keep, @[Unknown]))
    doAssert th.checked(picksReadRequest(project, keep)).picks == @[Manual, Judgment, Unknown]
    discard th.checked(closeRequest(project))

  block cleanup:
    let d = open(path, RecordsAppId, Migrations)
    doAssert d.compactionPlan(0, [changed]).len == 0, "planned recent mark"
    d.writing(ch):
      doAssert d.removeBare(ch, []) == 1, "removed recent mark"
    doAssert d.compactionPlan(100, []).len == 1
    d.writing(ch):
      doAssert d.compact(ch, [keep], 100, []) == 1, "old content stayed"
    doAssert d.readAll(keep).len == 0, "orphan marks"
    doAssert not d.prepare("SELECT 1 FROM pick_mark").step(), "cascade left marks"
    try:
      d.writePicks(keep, @[Manual])
      doAssert false, "missing content accepted"
    except StoreError as e:
      doAssert "missing content" in e.msg, "missing content not identified"

  block validation:
    let d = open(path, RecordsAppId, Migrations)
    var id: ContentId
    d.writing(ch):
      id = d.upsertContent(ch, 10, 1, none(uint64), 2, 22)
    d.writePicks(id, @[Manual])
    template invalid(field, value: untyped) =
      block:
        var mark = Judgment
        mark.field = value
        doAssertRaises ValueError:
          d.writePicks(id, @[Unknown, mark])
        doAssert d.readAll(id) == @[Manual], "partial pick write"
    try:
      d.writePicks(id, @[PickMark(source: psAgent, reason: "auto", algorithmMs: some(1.0))])
      doAssert false, "empty mark"
    except ValueError:
      discard
    invalid(trace, -1)
    invalid(trace, 2)
    invalid(polarity, 2)
    invalid(reason, "  ")
    invalid(verdict, pvNone)
    invalid(pickMs, some(NaN))
    invalid(snr, some(Inf))
    invalid(modelMs, some(NegInf))
    invalid(residualMs, some(Inf))
    invalid(algorithmMs, some(NaN))
    var other = Unknown
    other.reason = repeat("long ", 60)
    d.writePicks(id, @[other])
    var skipped: seq[string] = @[]
    let both = d.readPicks(id, skipped)
    doAssert skipped.len == 0 and both.len == 2
    doAssert both[1].reason.len == MaxMoveNote and both[1].reason == other.reason[0 ..< 256],
      "reason not cut"
    for (bad, trace) in [("polarity=2", "trace 0"), ("verdict='guess'", "trace 0"),
        ("source='auto'", "trace 0"), ("pick_ms=NULL", "trace 0"), ("trace=5", "trace 5")]:
      d.exec "UPDATE pick_mark SET " & bad & " WHERE trace=0"
      skipped = @[]
      doAssert d.readPicks(id, skipped).len == 1, "bad row hid the others: " & bad
      doAssert skipped.len == 1 and trace in skipped[0], "bad row not reported: " & bad
      d.exec "DELETE FROM pick_mark WHERE source='user' OR trace<>1"
      d.writePicks(id, @[Manual])

  block unavailable:
    let broken = dir / "broken.vsdb"
    writeFile(broken, "unreadable database")
    let session = th.openStore(broken, skProject)
    let id = ContentId(1)
    doAssert th.ask(contentsRequest(session, @[id]), WaitMs).kind == akUnavailable
    let refused = th.ask(picksWriteRequest(session, id, @[Judgment, Manual]), WaitMs)
    doAssert refused.kind == akUnavailable, "unopenable write"
    doAssert th.ask(picksReadRequest(session, id), WaitMs).kind == akUnavailable,
      "unopenable read"
    let user = th.openStore(dir / "own.vsdb", skUser)
    doAssert th.ask(picksReadRequest(user, id), WaitMs).kind == akUnavailable, "user read"
    doAssert th.ask(picksWriteRequest(user, id, @[Manual]), WaitMs).kind == akUnavailable
    discard th.checked(closeRequest(session))
    doAssert th.ask(picksReadRequest(session, id), WaitMs).kind == akUnavailable, "closed store"
    let ro = th.openStore(path, skProject, dmReadOnly)
    let readOnly = th.ask(picksWriteRequest(ro, id, @[Manual]), WaitMs)
    doAssert readOnly.kind == akUnavailable, "read-only write"
    doAssert readOnly.why == refused.why, "two answers: " & readOnly.why & " / " & refused.why
    discard th.checked(closeRequest(ro))

  block earlierStepFive:
    let five = dir / "five"
    createDir(five)
    let older = five / RecordsFile
    earlierStepFive(older)
    let copy = dir / "copy.vsdb"
    copyFile(older, copy)
    stampSnapshot(copy, repeat('a', 32))
    let looked = inspectCopy(copy)
    doAssert looked.problem == cpGood, "copy refused: " & looked.words
    let ro = th.openStore(older, skProject, dmReadOnly)
    doAssert th.checked(picksReadRequest(ro, ContentId(1))).picks.len == 0, "read-only unused"
    discard th.checked(closeRequest(ro))
    let opened = th.openStore(older, skProject)
    let id = th.addContent(opened, 9)
    discard th.checked(picksWriteRequest(opened, id, @[Manual, Judgment]))
    doAssert th.checked(picksReadRequest(opened, id)).picks == @[Manual, Judgment]
    var side = open(older, RecordsAppId, Migrations)
    side.exec "UPDATE pick_mark SET polarity=2 WHERE source='user'"
    side.close()
    var mail: seq[Msg] = @[]
    box.drainInto(mail)
    doAssert th.checked(picksReadRequest(opened, id)).picks == @[Judgment], "bad row via thread"
    discard th.checked(closeRequest(opened))
    mail = @[]
    box.drainInto(mail)
    doAssert mail.anyIt(it.kind == mkLog and "first-break mark of content " & $id & ", trace 0" in
      it.entry.text), "bad row not logged"
    doAssert toSeq(walkFiles(five / "*old-schema*")).len == 0, "step five set aside"
    doAssert kept(older), "survey or shot lost"
    var d = open(older, RecordsAppId, Migrations, dmReadOnly)
    doAssert d.schemaGaps(Migrations).len == 0
    d.close()
    let blocked = dir / "blocked"
    createDir(blocked)
    earlierStepFive(blocked / RecordsFile)
    var named = open(blocked / RecordsFile, RecordsAppId, Migrations)
    named.exec "CREATE INDEX pick_mark ON content(id)"
    named.close()
    let unaddable = th.openStore(blocked / RecordsFile, skProject)
    let answer = th.ask(picksReadRequest(unaddable, ContentId(1)), WaitMs)
    doAssert answer.kind == akUnavailable and "first-break marks" in answer.why,
      "unaddable table: " & answer.why
    discard th.checked(closeRequest(unaddable))
    doAssert toSeq(walkFiles(blocked / "*old-schema*")).len == 0, "unaddable set aside"
    doAssert kept(blocked / RecordsFile), "unaddable survey lost"

  block queued:
    privateAccess(StoreObj)
    privateAccess(Queued)
    privateAccess(Worker)
    var queue = StoreObj(inter: @[Queued(req: picksWriteRequest(project, keep, @[Manual]))])
    initLock(queue.lock)
    defer: deinitLock(queue.lock)
    let worker = Worker(d: addr queue)
    doAssert worker.writesWaiting(project), "close passed write"

when isMainModule:
  main()
