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
## Without the mark count or the shared kept check the plan or File memory loses a file.
## Without the latest mark time a late write is compacted away. Older marks must not age it.
## Without the empty-table fallback an earlier read-only database cannot be planned.
## Without exact spellings a corrupt source or verdict is accepted. Changing >= to > in
## the join replaces the survivor's override on a tie. Without tracking consecutive writes
## a poll reports our own mark or misses the intervening writer.
## Without the mark count in OffersAtPathSql (or its copy into the offer) an earlier output
## with two edits and two pick marks is listed, said and reported by the agent as edits
## only, while Forget removes the marks.
## Keeping the first cached offer makes a rewritten, reopened file report one pick mark
## after a second connection has added another, for both earlier-output variants.
## Without the count in the unconfirmed warning, the fixture with matching size and quick
## hash, a changed time and no full hash reports only its edits.
## Without clearing the path's cached offers before rebuilding, reopening after another
## connection removes a content leaves that output in the Project and agent lists.

import std/[assertions, json, locks, options, os, sequtils, strutils, tempfiles, times]
from std/importutils import privateAccess
import viewSEG/core/[edits, identity, inbox, jobs, state]
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, travelnames, travelstore]
from viewSEG/core/stationmoves import MaxMoveNote
import viewSEG/core/records/storethread {.all.}
import viewSEG/core/store/db
from viewSEG/remote/tools import Frontend, stateReport
import viewSEG/view/memorylist
import utils/[fixtures, records, waiting]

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
  d.writing(ch):
    discard d.upsertContent(ch, 100, 7, none(uint64), 2, 10)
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

proc fileMemory(dir: string) =
  let config = dir / "memory"
  createDir(config / RecordsFolder)
  let d = open(recordsFileIn(config), RecordsAppId, Migrations)
  var id, bare: ContentId
  d.writing(ch):
    id = d.upsertContent(ch, 100, 7, none(uint64), 2, 10)
    bare = d.upsertContent(ch, 100, 8, none(uint64), 2, 60)
    doAssert d.upsertSighting(ch, id, dir / "old.sgy", "old.sgy", 10, 10)
  d.writePicks(id, @[Manual, Judgment])
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(config)
  doAssert st.settle(st.recordsReady and not st.recordsPage.looking)
  st.apply Command(kind: ckLookDatabase)
  st.apply Command(kind: ckFileMemory)
  doAssert st.settle(st.recordsPage.planned and not st.recordsPage.looking and
    st.memoryList.listed and st.memoryList.records.allIt(not it.looking))
  let page = st.recordsPage
  doAssert page.plan.mapIt(it.id) == @[id, bare]
  doAssert "1 not seen since" in planWords(page.plan, page.planBefore), "plan called marks empty"
  let rows = memoryRows(st.memoryList.records)
  doAssert rows.len == 1, "wrong File memory rows"
  doAssert rows[0].kept == "2 pick marks", "wrong kept words"
  doAssert planNames(page.plan, rows) == @["old.sgy  (2 pick marks)"], "plan omitted marks"
  doAssert goneRows(rows) == @[0] and notOpenedFor(rows, 1) == @[0]
  doAssert page.plan[0].marks == 2 and page.dbCounts.withMarks == 1
  doAssert "2 pick marks" in countsWords(page.dbCounts), "counts omitted marks"
  let answer = parseJson(st.stateReport(Frontend(), """{"parts":["memory"]}"""))
  let memory = parseJson(answer["content"][0]["text"].getStr)["memory"]
  doAssert memory["files"][0]["kept"].getStr == "2 pick marks", "memory omitted marks"
  doAssert memory["files"][0]["marks"].getInt == 2
  doAssert memory["database"]["withMarks"].getInt == 1
  doAssert memory["database"]["marks"].getInt == 2, "memory count omitted marks"
  doAssert memory["database"]["plan"]["keeping"].getInt == 1, "memory plan omitted marks"
  var late = Unknown
  late.madeAt = page.planBefore + 1
  d.writePicks(id, @[late, Manual])
  d.writing(ch):
    doAssert d.compact(ch, page.plan.mapIt(it.id), page.planBefore, []) == 1, "late mark lost"
  d.writePicks(id, @[Judgment])
  doAssert d.contentsById([id])[0].lastSeen == late.madeAt, "older mark aged content"
  doAssert d.readAll(id) == @[Manual, Judgment, late]
  let item = LookupItem(stamp: Stamp(size: 100, quick: 7, modified: 10))
  doAssert d.lookup([item])[0].contents[0].marks == 3
  doAssert d.contentsChangedSince(0)[0].marks == 3
  st.apply Command(kind: ckFileMemory)
  doAssert st.settle(not st.memoryList.listing)
  st.apply Command(kind: ckForgetFiles, forget: @[rows[0].doc])
  doAssert st.settle(st.allWritten and st.memoryList.records.len == 0)
  doAssert st.log.anyIt("Forgot old.sgy (3 pick marks" in it.text), "Forget omitted marks"
  doAssert d.readAll(id).len == 0, "Forget left marks"

proc earlierOutput(config: string; unconfirmed: bool) =
  withFixtures fx:
    const Traces = 1000
    const Seen = 1_700_000_000'i64 * 1_000_000_000
    let shown = fx.dir / "field" / "line7.sgy"
    createDir(shown.parentDir)
    copyFile(fx.manyTracesSegy(Traces, 40), shown)
    setLastModificationTime(shown, initTime(1_700_000_100, 0))
    var modified: Time
    let stamp = quickIdentity(shown, modified)
    let oldSize = if unconfirmed: stamp.size else: stamp.size + 4096
    let warning = if unconfirmed: "are not confirmed" else: "are not applied"
    createDir(config / RecordsFolder)
    var d = open(recordsFileIn(config), RecordsAppId, Migrations)
    var id: ContentId
    var lists = EditLists()
    lists.lists[teKilled] = @[3, 4]
    d.writing(ch):
      id = d.upsertContent(ch, oldSize, stamp.quick, none(uint64), Traces, Seen)
      doAssert d.upsertSighting(ch, id, shown, "line7.sgy", Seen, Seen)
      doAssert d.writeEdits(ch, id, 0, lists.toEditsRow(Seen)).outcome == ewWritten
    d.writePicks(id, @[Manual])
    d.close()
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
    doAssert st.settle(st.earlierOf(shown).len == 1), "the earlier output is not listed"
    let first = st.earlierOf(shown)[0]
    doAssert first.unconfirmed == unconfirmed and first.marks == 1
    let warnings = st.log.filterIt(warning in it.text)
    doAssert warnings.len == 1, "the earlier output warning was not logged once"
    let message = warnings[0].text
    doAssert "2 killed, 1 pick mark" in message, "the earlier output warning omitted the mark count"
    doAssert "Apply copies only the edits." in message and
      "Forget removes the edits and any pick marks." in message,
      "the earlier output warning did not say what Apply and Forget do"

    d = open(recordsFileIn(config), RecordsAppId, Migrations)
    d.writePicks(id, @[Judgment])
    var other: ContentId
    if unconfirmed:
      d.writing(ch):
        other = d.upsertContent(ch, stamp.size + 4096, stamp.quick, none(uint64),
          Traces, Seen)
        doAssert d.upsertSighting(ch, other, shown, "line7.sgy", Seen, Seen)
        doAssert d.writeEdits(ch, other, 0, lists.toEditsRow(Seen)).outcome == ewWritten
    else:
      let item = LookupItem(path: shown, stamp: Stamp(size: stamp.size, quick: stamp.quick))
      doAssert d.lookup([item])[0].offers[0].marks == 2, "the offer lost its marks"
      doAssert d.lookup([item], noMarks = true)[0].offers[0].marks == 0
    d.close()
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
    var contents = readFile(shown)
    let middle = 3600 + (Traces div 2) * (240 + 40 * 4) + 240
    contents[middle] = char(ord(contents[middle]) xor 0x40)
    writeFile(shown, contents)
    setLastModificationTime(shown, modified + initDuration(seconds = 10))
    doAssert quickIdentity(shown, modified).quick == stamp.quick
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
    doAssert st.settle(st.sessions.len == 1 and st.sessions[0].modified == modified and
      st.recordState(shown) == rsNew and st.jobs.active.len == 0), "the rewrite was not looked up"
    let offers = st.earlierOf(shown)
    doAssert offers.len == (if unconfirmed: 2 else: 1), "an earlier output was lost or duplicated"
    let refreshed = offers.filterIt(it.doc == first.doc)
    doAssert refreshed.len == 1 and refreshed[0].unconfirmed == unconfirmed
    doAssert refreshed[0].marks == 2, "the reopened output kept a stale mark count"
    doAssert st.log.countIt(warning in it.text) == 1, "the earlier output was warned about twice"
    let answer = parseJson(st.stateReport(Frontend(), """{"parts":["project"]}"""))
    let earlier = parseJson(answer["content"][0]["text"].getStr)["project"]["earlierOutputs"]
      .getElems.filterIt(it["key"].getStr == first.doc)
    doAssert earlier.len == 1 and earlier[0]["marks"].getInt == 2 and
      earlier[0]["kept"].getStr == "2 killed, 2 pick marks",
      "the agent's list omitted the marks"

    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
    d = open(recordsFileIn(config), RecordsAppId, Migrations)
    d.writing(ch):
      if unconfirmed: doAssert d.compact(ch, [other], Seen + 1, []) == 1
      else: doAssert d.removeContents(ch, [id]) == 1
    d.close()
    let reopened = modified + initDuration(seconds = 10)
    setLastModificationTime(shown, reopened)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
    doAssert st.settle(st.sessions.len == 1 and st.sessions[0].modified == reopened and
      st.recordState(shown) == rsNew and st.jobs.active.len == 0), "the reopen was not looked up"
    let keys = if unconfirmed: @[first.doc] else: @[]
    doAssert st.earlierOf(shown).mapIt(it.doc) == keys, "reopen kept a removed earlier output"
    let report = parseJson(st.stateReport(Frontend(), """{"parts":["project"]}"""))
    let rows = parseJson(report["content"][0]["text"].getStr)["project"]["earlierOutputs"].getElems
    doAssert rows.mapIt(it["key"].getStr) == keys, "the agent's list kept a removed earlier output"
    doAssert st.log.countIt(warning in it.text) == 1, "the earlier output was warned about twice"
    if not unconfirmed: return

    st.apply Command(kind: ckForgetFiles, forget: @[first.doc])
    doAssert st.settle(st.allWritten and st.earlierOf(shown).allIt(it.doc != first.doc))
    doAssert st.log.anyIt("(2 killed, 2 pick marks" in it.text), "Forget omitted marks"
    var after = open(recordsFileIn(config), RecordsAppId, Migrations, dmReadOnly)
    doAssert after.readAll(id).len == 0, "Forget left marks"
    after.close()

proc changeNotice(path: string) =
  # Drive each poll explicitly so the other connection's commit cannot race a timer.
  privateAccess(StoreObj)
  privateAccess(Worker)
  privateAccess(Slot)
  privateAccess(Queued)
  let box = initInbox()
  var queue = StoreObj(poster: box.poster())
  let store = StoreId(1)
  var worker = Worker(d: addr queue, slots: @[Slot(id: store, kind: skProject, state: ssReady,
    db: open(path, RecordsAppId, Migrations))])
  let side = open(path, RecordsAppId, Migrations)
  var ours, theirs: ContentId
  side.writing(ch):
    ours = side.upsertContent(ch, 100, 1, none(uint64), 2, 10)
  worker.poll()
  var mail: seq[Msg] = @[]
  box.drainInto(mail)
  var q = Queued(req: picksWriteRequest(store, ours, @[Manual]))
  worker.picksTurn(q)
  side.writing(ch):
    theirs = side.upsertContent(ch, 100, 2, none(uint64), 2, 10)
  worker.poll()
  mail = @[]
  box.drainInto(mail)
  doAssert mail.anyIt(it.kind == mkRecordsDone and it.recAnswer.kind == akOk)
  doAssert mail.anyIt(it.kind == mkRecordsChanged and it.recChange.ids == @[theirs]),
    "local mark reported"
  side.writing(ch):
    theirs = side.upsertContent(ch, 100, 3, none(uint64), 2, 10)
  q = Queued(req: picksWriteRequest(store, ours, @[Judgment]))
  worker.picksTurn(q)
  worker.poll()
  mail = @[]
  box.drainInto(mail)
  doAssert mail.anyIt(it.kind == mkRecordsChanged and theirs in it.recChange.ids),
    "foreign write skipped"

proc main*() =
  let dir = createTempDir("tpickstore-", "")
  defer: removeDir(dir)
  fileMemory(dir)
  earlierOutput(dir / "earlier", unconfirmed = false)
  earlierOutput(dir / "unconfirmed", unconfirmed = true)
  changeNotice(dir / "notice.vsdb")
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
    var tied = Manual
    tied.pickMs = some(19.0)
    discard th.checked(picksWriteRequest(project, keep, @[tied]))
    let joined = th.checked(writeRequest(project, @[joinOp(dup, keep, 55)]))
    doAssert joined.results[0].join.done, joined.results[0].failed
    doAssert th.checked(picksReadRequest(project, keep)).picks == @[tied, Judgment, override],
      "join lost winning mark"
    doAssert th.checked(picksReadRequest(project, dup)).picks.len == 0
    discard th.checked(picksWriteRequest(project, keep, @[Unknown]))
    doAssert th.checked(picksReadRequest(project, keep)).picks == @[tied, Judgment, Unknown]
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
    doAssert "1 pick mark," in countsWords(d.counts)
    doAssert keptWords(EditLists(), 1) == "1 pick mark", "singular pick count"
    doAssert keptWords(EditLists()) == "nothing", "empty pick count"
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
        ("source='auto'", "trace 0"), ("source='u_ser'", "trace 0"), ("verdict='n_one'", "trace 0"),
            ("pick_ms=NULL", "trace 0"), ("trace=5", "trace 5")]:
      d.exec "UPDATE pick_mark SET " & bad & " WHERE trace=0"
      skipped = @[]
      doAssert d.readPicks(id, skipped).len == 1, "bad row read: " & bad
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
    let plan = th.ask(planRequest(ro, 0, @[]), WaitMs)
    doAssert plan.kind == akOk and plan.rows.len == 1, "read-only plan failed"
    doAssert not plan.rows[0].keepsSomething and plan.rows[0].marks == 0
    let item = LookupItem(stamp: Stamp(size: 100, quick: 7))
    doAssert th.checked(lookupRequest(ro, @[item])).lookups[0].contents == plan.rows
    doAssert th.checked(contentsRequest(ro, @[plan.rows[0].id])).rows == plan.rows
    doAssert th.checked(pageRequest(ro, 5, 0)).rows == plan.rows
    doAssert "0 pick marks" in countsWords(th.checked(countsRequest(ro)).counts)
    discard th.checked(closeRequest(ro))
    let opened = th.openStore(older, skProject)
    let id = th.addContent(opened, 9)
    discard th.checked(picksWriteRequest(opened, id, @[Manual, Judgment]))
    doAssert th.checked(picksReadRequest(opened, id)).picks == @[Manual, Judgment]
    var side = open(older, RecordsAppId, Migrations)
    side.exec "UPDATE pick_mark SET source='u_ser' WHERE source='user'"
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
