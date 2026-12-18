## Without pick_mark in the survey step a fresh database lacks the table.
## Without the join transfer the duplicate's verdict disappears on deletion.
## Without validation a bad mark can replace a good one.

## Without the bare-content exclusions, recent marks can be compacted away.
## Without project and availability checks, writes can go to the wrong store.
## Without the queued write check, close can pass a pending mark.

import std/[assertions, locks, options, os, strutils, tempfiles]
from std/importutils import privateAccess
import viewSEG/core/inbox
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, travelnames]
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
          wrote = msg.recAnswer.kind == akOk and not msg.recAnswer.picksSessionOnly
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
    doAssert d.readPicks(keep).len == 0, "orphan marks"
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
        doAssert d.readPicks(id) == @[Manual], "partial pick write"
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
    d.exec "UPDATE pick_mark SET polarity=2"
    try:
      discard d.readPicks(id)
      doAssert false, "invalid stored mark"
    except ValueError:
      discard
    d.exec "UPDATE pick_mark SET polarity=0, verdict='guess'"
    doAssertRaises ValueError:
      discard d.readPicks(id)
    d.exec "UPDATE pick_mark SET verdict='none', source='auto'"
    doAssertRaises ValueError:
      discard d.readPicks(id)

  block unavailable:
    let broken = dir / "broken.vsdb"
    writeFile(broken, "unreadable database")
    let session = th.openStore(broken, skProject)
    let id = ContentId(1)
    doAssert th.ask(contentsRequest(session, @[id]), WaitMs).kind == akUnavailable
    doAssert th.ask(picksWriteRequest(session, ContentId(0), @[Manual]), WaitMs).kind == akFailed,
      "invalid session content"
    let saved = th.checked(picksWriteRequest(session, id, @[Judgment, Manual]))
    doAssert saved.picksSessionOnly and saved.why.len > 0, "silent fallback"
    discard th.checked(picksWriteRequest(session, id, @[Unknown]))
    var bad = Manual
    bad.trace = -1
    doAssert th.ask(picksWriteRequest(session, id, @[override, bad]), WaitMs).kind == akFailed,
      "invalid session mark"
    let reply = th.checked(picksReadRequest(session, id))
    doAssert reply.picksSessionOnly and reply.picks == @[Manual, Judgment, Unknown]
    doAssert th.checked(picksReadRequest(session, ContentId(2))).picks.len == 0
    let user = th.openStore(dir / "own.vsdb", skUser)
    doAssert th.ask(picksReadRequest(user, id), WaitMs).kind == akUnavailable, "user read"
    doAssert th.ask(picksWriteRequest(user, id, @[Manual]), WaitMs).kind == akUnavailable
    discard th.checked(closeRequest(session))
    doAssert th.ask(picksReadRequest(session, id), WaitMs).kind == akUnavailable, "closed store"
    let again = th.openStore(broken, skProject)
    doAssert th.checked(picksReadRequest(again, id)).picks.len == 0
    let ro = th.openStore(path, skProject, dmReadOnly)
    doAssert th.ask(picksWriteRequest(ro, id, @[Manual]), WaitMs).kind == akUnavailable,
      "read-only write"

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
