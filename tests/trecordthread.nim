## The store thread (`core/records/storethread`): a write then a lookup sees the
## write; a request of 5000 writes is one commit; edit writes are applied in order with
## their own `expected` (two callers expecting one revision: one is written, one a
## conflict with the stored row; a chain counting up ends at the same revision in one
## turn or three; a chain whose first conflicts conflicts throughout); a bulk write
## holds only guarded writes and an older bulk value never replaces a newer one handed
## in later; an interactive request is served between two bulk chunks; another
## connection's write is noticed and posted, and the thread's own are not, also after a
## foreign commit that changed no content; a compare-and-set conflict between two store
## threads on one file is reported with the stored row; a request that fails in a run
## is rolled back alone; an `ask` at its deadline returns the timeout and the thread
## goes on (its late answer dropped); `ask` is refused on the store thread; `stop` with
## requests queued commits the interactive ones and drops the bulk ones, and with a
## short deadline reports that it did not finish; a request asked whole is written all or not
## at all (one stale edits revision rolls back its other writes and the content it made); a database that cannot be opened is
## unavailable with the reason and its requests are answered; a closed database is off
## `isStoreFile`'s list, and closing an unknown one is refused; a file another open made
## but has not given its schema (our id, version 0, no table) is opened and given it, not
## set aside as older, while a version-0 file whose table is only in its log is older.
##
## Seen to fail: with a request's writes not in a savepoint of their own, the middle
## request's failure failed the other two; with `treatIfOlderOp` run as a plain treat,
## "the user's new stays"; with the edit writes of a run collapsed into the last (the
## earlier design), "the second is a conflict"; with a bulk chunk taken before the
## interactive requests, "between: the lookup waited for the whole bulk write"; with the
## asker freeing the waiter when it gives up (no count for the thread), AddressSanitizer
## reported a heap-use-after-free in `deliver` (`asksAtTheDeadline`); with `ask` not
## refusing on the store thread, "refused: ask ran on the store thread"; with the stop
## not running the interactive queue, "no answer to request" in `stopWithRequestsQueued`;
## with the poll keeping its last change number when no content changed, "an own write
## was reported as foreign"; with a close removing the slot before a later write was
## taken, the words were "there is no such database" instead of the closing ones
## (`writeAfterTheClose`); with `answerHeldCloses` not run before a later open in the
## batch, the new id's ready arrived before the old id's closed (`closeThenOpenSameBatch`);
## with every version 0 judged older, "a new file with no schema was slOlder", and with
## the log's schema cookie not read, "a table in the log was (look: slNotOlder, ...)"
## (`madeNotYetMigrated`); with the whole request's rollback taken out of `commit`, "x: " failed
## (x was written).
##
## Runs alone: it times things (a poll within 2 s, deadlines of tens of milliseconds).

import std/[atomics, monotimes, options, os, strutils, times]
import viewSEG/core/[inbox, treatas]
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema, storeprotocol, storethread]
import utils/waiting

const Now = 1_763_200_961_123_456_789'i64

type Mail = object
  ## Everything the thread posted so far, in order.
  box: Inbox
  all: seq[Msg]

proc tempFolder(name: string): string =
  result = getTempDir() / ("trecordthread-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc pump(m: var Mail) =
  var got: seq[Msg]
  m.box.drainInto(got)
  for x in got.mitems:
    m.all.add move x

proc isAnswer(x: Msg): bool =
  x.kind in {mkRecordsLookedUp, mkRecordsWritten, mkRecordsPage, mkRecordsPlan, mkRecordsDone}

proc indexOf(m: var Mail; pred: proc (x: Msg): bool; since = 0): int =
  ## The first message from `since` that `pred` holds for, waiting for one; -1 on timeout.
  let deadline = getMonoTime() + initDuration(seconds = 30)
  result = -1
  while result < 0 and getMonoTime() < deadline:
    m.pump()
    for i in since..<m.all.len:
      if pred(m.all[i]):
        result = i
        break
    if result < 0:
      sleep 2

proc answerTo(m: var Mail; id: RequestId; final = false): Answer =
  ## The answer to request `id` (for a bulk write: its last), waited for.
  let at = m.indexOf(proc (x: Msg): bool =
    x.isAnswer and x.recAnswer.request == id and (not final or x.recAnswer.final))
  doAssert at >= 0, "no answer to request " & $id
  m.all[at].recAnswer

proc stateOf(m: var Mail; store: StoreId; states: set[StoreState]): StoreStatus =
  let at = m.indexOf(proc (x: Msg): bool =
    x.kind == mkRecordsState and x.recStatus.store == store and x.recStatus.state in states)
  doAssert at >= 0, "the state of store " & $store & " never became one asked for"
  m.all[at].recStatus

type Rig = object
  mail: Mail
  th: StoreThread

proc newRig(): Rig =
  result.mail.box = initInbox()
  result.th = newStoreThread(result.mail.box.poster())

proc opened(r: var Rig; path: string; mode = dmReadWrite): StoreId =
  result = r.th.openStore(path, skProject, mode)
  discard r.mail.stateOf(result, {ssReady, ssReadOnly, ssUnavailable})

proc contentAt(i: int; path = ""): WriteOp =
  contentOp(1000 + i, uint64(i + 1), none(uint64), 0, Now, path, "f" & $i & ".sgy", Now)

proc newContent(r: Rig; store: StoreId; i: int): ContentId =
  let ans = r.th.ask(writeRequest(store, @[contentAt(i)]), 30_000)
  doAssert ans.kind == akOk and ans.results[0].failed.len == 0
  ans.results[0].id

proc editsRow(killed: int64): EditsRow =
  EditsRow(changedAt: Now, killed: killed, lists: "(editParts)")

proc contentCount(d: Database): int64 =
  d.counts.contents

proc stampOf(i: int): LookupItem =
  LookupItem(path: "/d/f" & $i & ".sgy", stamp: Stamp(size: 1000 + i, quick: uint64(i + 1),
    modified: Now))

var refused: Atomic[int]

proc askOnStoreThread(th: ptr StoreThread) {.thread.} =
  markStoreThread()
  try:
    discard th[].ask(lookupRequest(StoreId(1), @[]), 100)
  except AssertionDefect:
    refused.store 1


proc armPause() =
  pauseHits.store(0)
  pauseRelease.store(0)
  pauseGate = true

proc releasePause() =
  pauseRelease.store(1_000_000)
  pauseGate = false

proc main*() =
  pollEveryMs = 20
  let dir = tempFolder("main")
  try:
    block writeThenLookup:
      var r = newRig()
      let path = dir / "a.vsdb"
      let st = r.opened(path)
      doAssert r.mail.stateOf(st, {ssReady}).state == ssReady
      doAssert isStoreFile(path), "an open database is on the list"
      let id = r.newContent(st, 1)
      # a write handed in, then a lookup handed in: the lookup sees the write
      let w = r.th.send(writeRequest(st, @[
        sightingOp(id, "/d/f1.sgy", "f1.sgy", Now, Now), editsOp(id, 0, editsRow(7))]))
      let l = r.th.send(lookupRequest(st, @[stampOf(1)]))
      let wa = r.mail.answerTo(w)
      doAssert wa.kind == akOk and wa.results[0].done
      doAssert wa.results[1].edits.outcome == ewWritten and wa.results[1].edits.revision == 1
      let la = r.mail.answerTo(l)
      doAssert la.kind == akOk and la.store == st
      doAssert la.lookups[0].contents.len == 1, "lookup found one content"
      doAssert la.lookups[0].contents[0].confirmed
      doAssert la.lookups[0].contents[0].edits.get.killed == 7, "lookup: the write is seen"
      # the same through ask: the answer reflects the writes handed in before it
      discard r.th.send(writeRequest(st, @[editsOp(id, 1, editsRow(8))]))
      let again = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert again.lookups[0].contents[0].edits.get.killed == 8, "ask: the write is seen"
      doAssert again.lookups[0].contents[0].edits.get.revision == 2
      # contents by id, a page, a plan
      let byId = r.th.ask(contentsRequest(st, @[id, ContentId(99999)]), 30_000)
      doAssert byId.rows.len == 1 and byId.rows[0].id == id
      let page = r.th.ask(pageRequest(st, 10, 0), 30_000)
      doAssert page.kind == akOk and page.rows.len == 1
      let plan = r.th.ask(planRequest(st, Now - 1, @[]), 30_000)
      doAssert plan.kind == akOk and plan.rows.len == 0, "the content has edits: not planned"

    block wholeRequest:
      # a request of edits writes for several contents, all or none: one stale revision rolls
      # every write of it back, a content it made too; the same writes not whole stand
      var r = newRig()
      let st = r.opened(dir / "whole.vsdb")
      let (x, y) = (r.newContent(st, 1), r.newContent(st, 2))
      for id in [x, y]:
        doAssert r.th.ask(writeRequest(st, @[editsOp(id, 0, editsRow(1))]), 30_000).
          results[0].edits.outcome == ewWritten
      let ans = r.th.ask(writeRequest(st, @[editsOp(x, 1, editsRow(5)), editsOp(y, 0,
        editsRow(6)), contentAt(77)], whole = true), 30_000)
      doAssert ans.kind == akOk and ans.results.len == 3
      doAssert ans.results[0].failed == NotWhole, "x: " & ans.results[0].failed
      doAssert ans.results[1].failed.len == 0 and ans.results[1].edits.outcome == ewConflict and
        ans.results[1].edits.stored.get.revision == 1, "y keeps its conflict"
      doAssert ans.results[2].failed == NotWhole
      let rows = r.th.ask(contentsRequest(st, @[x, y]), 30_000).rows
      doAssert rows.len == 2 and rows[0].edits.get.revision == 1 and
        rows[1].edits.get.revision == 1, "nothing of the whole request was written"
      doAssert r.th.ask(pageRequest(st, 10, 0), 30_000).rows.len == 2, "no content was made"
      let apart = r.th.ask(writeRequest(st, @[editsOp(x, 1, editsRow(5)), editsOp(y, 0,
        editsRow(6))]), 30_000)
      doAssert apart.results[0].edits.outcome == ewWritten and
        apart.results[1].edits.outcome == ewConflict, "not whole: x is written alone"

    block oneCommit:
      var r = newRig()
      let path = dir / "commit.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      let seq0 = other.currentSeq
      let version0 = other.dataVersion
      var ops: seq[WriteOp]
      for i in 0..<5000:
        ops.add contentAt(i, "/d/f" & $i & ".sgy")
      let ans = r.th.ask(writeRequest(st, ops), 60_000)
      doAssert ans.kind == akOk and ans.results.len == 5000
      doAssert ans.results[4999].failed.len == 0 and ans.results[4999].id != ans.results[0].id
      doAssert other.contentCount == 5000
      doAssert other.currentSeq == seq0 + 1,
        "one commit: the change number moved " & $(other.currentSeq - seq0) & " times"
      doAssert other.dataVersion == version0 + 1, "one commit: the data version moved once"
      # the thread's own commit is not reported as a change
      sleep 80
      r.mail.pump()
      doAssert r.mail.all.len > 0
      for x in r.mail.all:
        doAssert x.kind != mkRecordsChanged, "an own write was reported as a change"

    block editChains:
      var r = newRig()
      let path = dir / "chains.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      var marker = 50
      template behindSlow(body: untyped) =
        ## `body` runs while the thread is in a bulk chunk, so what it hands in
        ## is queued and taken as one turn
        block:
          inc marker
          armPause()
          let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(marker), pauseOp(1)]]))
          doAssert waitUntil(pauseHits.load >= 1), "the slow chunk began"
          body
          releasePause()
          discard r.mail.answerTo(slow, final = true)
      proc written(a: Answer; rev: int64) =
        doAssert a.kind == akOk and a.results[0].edits.outcome == ewWritten and
          a.results[0].edits.revision == rev, "expected revision " & $rev & ", got " &
          $a.results[0].edits.outcome & " " & $a.results[0].edits.revision
      let x = r.newContent(st, 1)
      r.th.ask(writeRequest(st, @[editsOp(x, 0, editsRow(1))]), 30_000).written(1)
      # two callers who both expect revision 1: one is written, the other a conflict
      # with the stored row, in one turn and in two
      var a, b: RequestId
      behindSlow:
        a = r.th.send(writeRequest(st, @[editsOp(x, 1, editsRow(10))]))
        b = r.th.send(writeRequest(st, @[editsOp(x, 1, editsRow(20))]))
      r.mail.answerTo(a).written(2)
      let lost = r.mail.answerTo(b)
      doAssert lost.results[0].edits.outcome == ewConflict, "the second is a conflict"
      doAssert lost.results[0].edits.stored.get.killed == 10, "with the first's row"
      r.th.ask(writeRequest(st, @[editsOp(x, 2, editsRow(30))]), 30_000).written(3)
      let again = r.th.ask(writeRequest(st, @[editsOp(x, 2, editsRow(40))]), 30_000)
      doAssert again.results[0].edits.outcome == ewConflict and
        again.results[0].edits.stored.get.killed == 30
      # a chain counting up its revision, in one turn: each is answered its own revision
      var ids: seq[RequestId]
      behindSlow:
        for k in 0..<3:
          ids.add r.th.send(writeRequest(st, @[editsOp(x, 3 + k, editsRow(100 + k))]))
      for k in 0..<3:
        r.mail.answerTo(ids[k]).written(4 + k)
      # and the same chain over three turns ends at the same revision
      for k in 0..<3:
        r.th.ask(writeRequest(st, @[editsOp(x, 6 + k, editsRow(200 + k))]), 30_000).written(7 + k)
      doAssert other.editsOf(x).get.revision == 9 and other.editsOf(x).get.killed == 202
      # a chain whose first write conflicts: all three do
      var conflicts: seq[RequestId]
      behindSlow:
        for k in 0..<3:
          conflicts.add r.th.send(writeRequest(st, @[editsOp(x, 1 + k, editsRow(300 + k))]))
      for k in 0..<3:
        let a = r.mail.answerTo(conflicts[k])
        doAssert a.results[0].edits.outcome == ewConflict, "write " & $k & " is a conflict"
        doAssert a.results[0].edits.stored.get.revision == 9
      # a chain on a content that is gone: all are gone
      other.writing ch:
        discard other.removeContents(ch, [x])
      for k in 0..<2:
        let a = r.th.ask(writeRequest(st, @[editsOp(x, 9 + k, editsRow(1))]), 30_000)
        doAssert a.results[0].edits.outcome == ewGone

    block guardedBulk:
      var r = newRig()
      let path = dir / "guarded.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let x = r.newContent(st, 1)
      doAssert r.th.ask(writeRequest(st, @[
        sightingOp(x, "/d/f1.sgy", "f1.sgy", Now, Now + 50)]), 30_000).kind == akOk
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(2), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      # an older value handed in as bulk work, then the user's newer one, interactive
      let old = r.th.send(bulkWriteRequest(st, @[@[
        treatIfOlderOp(x, tpKind, some("old"), Now + 10),
        sightingIfNewerOp(x, "/d/f1.sgy", "f1.sgy", Now, Now + 10)]]))
      let user = r.th.send(writeRequest(st, @[treatOp(x, tpKind, some("new"), Now + 20)]))
      releasePause()
      doAssert r.mail.answerTo(user).results[0].done
      let oldDone = r.mail.answerTo(old)
      doAssert not oldDone.results[0].done and not oldDone.results[1].done, "the old one stays out"
      discard r.mail.answerTo(old, final = true)
      discard r.mail.answerTo(slow, final = true)
      doAssert other.contentsById([x])[0].treat.get.kind == some("new"), "the user's new stays"
      doAssert other.sightingsOf(x)[0].seenAt == Now + 50, "seen_at did not move back"
      # a bulk treat newer than the stored one is written
      let newer = r.th.send(bulkWriteRequest(st, @[@[
        treatIfOlderOp(x, tpKind, some("newest"), Now + 30)]]))
      doAssert r.mail.answerTo(newer).results[0].done
      doAssert other.contentsById([x])[0].treat.get.kind == some("newest")
      # a bulk write holds only guarded writes; a hand-built one is refused, not run
      let unguarded = @[@[treatOp(x, tpKind, some("z"), Now)]]
      var refusedBulk = false
      try:
        discard bulkWriteRequest(st, unguarded)
      except AssertionDefect:
        refusedBulk = true
      doAssert refusedBulk, "bulkWriteRequest took an unguarded write"
      let byHand = Request(store: st, kind: rqBulkWrite,
        chunks: @[@[sightingOp(x, "/d/z", "z", Now, Now)]])
      let refusedId = r.th.send(byHand)
      let refusedAns = r.mail.answerTo(refusedId)
      doAssert refusedAns.kind == akFailed and "guarded" in refusedAns.why
      let noHash = r.th.ask(writeRequest(st, @[WriteOp(kind: wkFull, id: x)]), 30_000)
      doAssert noHash.kind == akFailed and "hash" in noHash.why
      doAssert r.th.ask(fenceRequest(st), 30_000).kind == akOk, "the thread lives"

    block between:
      var r = newRig()
      let path = dir / "between.vsdb"
      let st = r.opened(path)
      let id = r.newContent(st, 1)
      var chunks: seq[seq[WriteOp]]
      for c in 0..<3:
        chunks.add @[contentAt(10 + c), pauseOp(1)]
      armPause()
      let bulk = r.th.send(bulkWriteRequest(st, chunks))
      doAssert waitUntil(pauseHits.load >= 1), "chunk 0 is in hand"
      let l = r.th.send(lookupRequest(st, @[stampOf(1)]))
      releasePause()
      let c0 = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsWritten and x.recAnswer.request == bulk and x.recAnswer.chunk == 0)
      doAssert c0 >= 0
      let la = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsLookedUp and x.recAnswer.request == l)
      doAssert la >= 0
      let last = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsWritten and x.recAnswer.request == bulk and x.recAnswer.chunk == 2)
      let fin = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsDone and x.recAnswer.request == bulk)
      doAssert last >= 0 and fin >= 0
      doAssert la < last, "between: the lookup waited for the whole bulk write"
      doAssert la < fin and last < fin
      let done = r.mail.all[fin].recAnswer
      doAssert done.final and done.chunk == 3 and done.kind == akOk
      for c in 0..<3:
        let at = r.mail.indexOf(proc (x: Msg): bool =
          x.kind == mkRecordsWritten and x.recAnswer.request == bulk and
            x.recAnswer.chunk == c)
        doAssert r.mail.all[at].recAnswer.results[0].id != id
        doAssert r.mail.all[at].recAnswer.results[1].done

    block noticed:
      var r = newRig()
      let path = dir / "noticed.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      var made: ContentId
      other.writing ch:
        made = other.upsertContent(ch, 4242, 7, none(uint64), 0, Now)
      let wrote = getMonoTime()
      let at = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.store == st)
      doAssert at >= 0, "another connection's write was not noticed"
      doAssert getMonoTime() - wrote < initDuration(seconds = 2), "noticed within 2 s"
      let change = r.mail.all[at].recChange
      doAssert made in change.ids and not change.overflow
      doAssert change.changeSeq == 1
      # and the next write is noticed too, without the first again
      other.writing ch:
        discard other.upsertContent(ch, 4243, 8, none(uint64), 0, Now)
      let isSecond = proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.changeSeq == 2
      let more = r.mail.indexOf(isSecond, at + 1)
      doAssert more >= 0 and r.mail.all[more].recChange.ids.len == 1
      # another program's commit that moves the change number without changing a
      # content (a touch) is taken in, so the thread's own write that follows is not
      # reported as foreign by the next foreign write
      other.writing ch:
        other.touch(ch, [made], Now)
      sleep 80
      let mine = r.newContent(st, 7)
      var theirs: ContentId
      other.writing ch:
        theirs = other.upsertContent(ch, 4244, 9, none(uint64), 0, Now)
      let last = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and theirs in x.recChange.ids)
      doAssert last >= 0
      doAssert mine notin r.mail.all[last].recChange.ids, "an own write was reported as foreign"

    block conflict:
      var a = newRig()
      var b = newRig()
      let path = dir / "two.vsdb"
      # both make the file at once
      let sa = a.th.openStore(path, skProject)
      let sb = b.th.openStore(path, skProject)
      doAssert a.mail.stateOf(sa, {ssReady, ssUnavailable}).state == ssReady
      doAssert b.mail.stateOf(sb, {ssReady, ssUnavailable}).state == ssReady
      let id = a.newContent(sa, 1)
      let lookedA = a.th.ask(writeRequest(sa, @[editsOp(id, 0, editsRow(11))]), 30_000)
      doAssert lookedA.results[0].edits.outcome == ewWritten
      let lostB = b.th.ask(writeRequest(sb, @[editsOp(id, 0, editsRow(22))]), 30_000)
      doAssert lostB.kind == akOk
      doAssert lostB.results[0].edits.outcome == ewConflict, "the second write is a conflict"
      doAssert lostB.results[0].edits.stored.get.killed == 11, "the stored row comes back"
      let kept = a.th.ask(lookupRequest(sa, @[stampOf(1)]), 30_000)
      doAssert kept.lookups[0].contents[0].edits.get.killed == 11, "the first write is kept"
      # B is told what A wrote
      let told = b.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and id in x.recChange.ids)
      doAssert told >= 0
      let again = b.th.ask(writeRequest(sb, @[editsOp(id, 1, editsRow(33))]), 30_000)
      doAssert again.results[0].edits.outcome == ewWritten and
        again.results[0].edits.revision == 2

    block madeNotYetMigrated:
      # what a store opening a new file meets when another open (or another program,
      # or one that stopped) has made it but not yet its schema: our id, version 0,
      # no table. It is new, not older: it is opened and given the schema, not set aside
      let sub = dir / "claimed"
      createDir(sub)
      let path = sub / "claimed.vsdb"
      var made = open(path, RecordsAppId, [])
      made.close()
      let looked = schemaVersion(path, RecordsAppId, Migrations.len)
      doAssert looked.look == slNotOlder, "a new file with no schema was " & $looked.look
      var r = newRig()
      let st = r.th.openStore(path, skProject)
      let now = r.mail.stateOf(st, {ssReady, ssUnavailable})
      doAssert now.state == ssReady, now.why
      for f in walkDir(sub, relative = true):
        doAssert f.path.startsWith("claimed.vsdb"), "the new file was set aside: " & f.path
      for m in r.mail.all:
        doAssert not (m.kind == mkLog and "older" in m.entry.text), m.entry.text
      discard r.newContent(st, 1) # the schema is there: a write lands
      # a version-0 file of ours that holds a table is older, as before, also when the
      # table is only in its write-ahead log
      let tabled = sub / "tabled.vsdb"
      var t = open(tabled, RecordsAppId, [])
      t.exec "PRAGMA wal_autocheckpoint=0"
      t.exec "CREATE TABLE t(x)"
      let copy = sub / "copied.vsdb"
      copyFile(tabled, copy)
      copyFile(tabled & "-wal", copy & "-wal")
      t.close()
      let old = schemaVersion(copy, RecordsAppId, Migrations.len)
      doAssert old.look == slOlder and old.version == 0, "a table in the log was " & $old

    block failedBatch:
      var r = newRig()
      let path = dir / "fail.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      let id = r.newContent(st, 1)
      other.exec "CREATE TRIGGER nosight BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ABORT, 'no sightings today'); END"
      let before = other.contentCount
      let bad = r.th.ask(writeRequest(st, @[contentAt(2),
        sightingOp(id, "/d/x", "x", Now, Now)]), 30_000)
      doAssert bad.kind == akOk
      for res in bad.results:
        doAssert "no sightings today" in res.failed, "each write says why: " & res.failed
      doAssert other.contentCount == before, "the batch was rolled back"
      other.exec "DROP TRIGGER nosight"
      let good = r.th.ask(writeRequest(st, @[contentAt(2)]), 30_000)
      doAssert good.results[0].failed.len == 0, "the thread went on"
      doAssert other.contentCount == before + 1
      # one bad request of a run does not fail its neighbours
      other.exec "CREATE TRIGGER nosight BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ABORT, 'no sightings today'); END"
      let held = other.contentCount
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(40), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      let first = r.th.send(writeRequest(st, @[contentAt(41)]))
      let middle = r.th.send(writeRequest(st, @[contentAt(42), sightingOp(id, "/d/y", "y", Now,
        Now)]))
      let third = r.th.send(writeRequest(st, @[contentAt(43)]))
      releasePause()
      doAssert r.mail.answerTo(first).results[0].failed.len == 0
      let mid = r.mail.answerTo(middle)
      doAssert mid.results.len == 2
      for res in mid.results:
        doAssert "no sightings today" in res.failed
      doAssert r.mail.answerTo(third).results[0].failed.len == 0, "the third stands"
      discard r.mail.answerTo(slow, final = true)
      doAssert other.contentCount == held + 1 + 2, "the middle one was rolled back alone"
      other.exec "DROP TRIGGER nosight"
      # SQLite ends the whole transaction (a RAISE(ROLLBACK)): the true words come back,
      # not "no such savepoint"
      other.exec "CREATE TRIGGER hardstop BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ROLLBACK, 'the trigger ended the transaction'); END"
      let hard = r.th.ask(writeRequest(st, @[contentAt(44), sightingOp(id, "/d/z", "z", Now,
        Now)]), 30_000)
      for res in hard.results:
        doAssert "the trigger ended the transaction" in res.failed, res.failed
      other.exec "DROP TRIGGER hardstop"
      doAssert r.th.ask(writeRequest(st, @[contentAt(45)]), 30_000).results[0].failed.len == 0

    block asksAtTheDeadline:
      var r = newRig()
      let path = dir / "ask.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      discard r.newContent(st, 1)
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(2), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      let began = getMonoTime()
      let late = r.th.ask(lookupRequest(st, @[stampOf(1)]), 60)
      let took = getMonoTime() - began
      doAssert late.kind == akTimeout, "the ask came back before its deadline's end"
      doAssert took >= initDuration(milliseconds = 50) and
        took < initDuration(milliseconds = 600), "the deadline held: " & $took
      releasePause()
      discard r.mail.answerTo(slow, final = true)
      # the thread is alive, and answers what comes now
      let ok = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert ok.kind == akOk and ok.lookups[0].contents.len == 1
      # deadlines of a few milliseconds race the thread's answer: either is whole
      var timeouts, answers = 0
      for i in 0..<300:
        let a = r.th.ask(lookupRequest(st, @[stampOf(1)]), i mod 3)
        case a.kind
        of akTimeout: inc timeouts
        of akOk:
          doAssert a.lookups.len == 1
          inc answers
        else: doAssert false, "an ask came to " & $a.kind
      doAssert timeouts + answers == 300
      let last = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert last.kind == akOk

    block refusedOnTheStoreThread:
      var r = newRig()
      var t: Thread[ptr StoreThread]
      refused.store 0
      createThread(t, askOnStoreThread, addr r.th)
      joinThread t
      doAssert refused.load == 1, "refused: ask ran on the store thread"
      doAssert not onStoreThread()

    block stopWithRequestsQueued:
      var r = newRig()
      let path = dir / "stop.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let base = other.contentCount
      armPause()
      let bulk = r.th.send(bulkWriteRequest(st, @[@[contentAt(100), pauseOp(1)],
        @[contentAt(101)], @[contentAt(102)], @[contentAt(103)]]))
      let second = r.th.send(bulkWriteRequest(st, @[@[contentAt(104)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      var writes: seq[RequestId]
      for i in 0..<3:
        writes.add r.th.send(writeRequest(st, @[contentAt(200 + i)]))
      # stop sets quit; the pause gate notices and the queued writes are taken first
      doAssert r.th.stop(getMonoTime() + initDuration(seconds = 20))
      releasePause()
      for id in writes:
        let a = r.mail.answerTo(id)
        doAssert a.kind == akOk and a.results[0].failed.len == 0
      doAssert other.contentCount == base + 1 + 3, "stop: the queued writes were lost"
      other.close()
      doAssert not isStoreFile(path), "a stopped thread holds no database"
      let fin = r.mail.answerTo(bulk, final = true)
      doAssert fin.kind == akDropped and fin.chunk == 1, "stopped after chunk " & $fin.chunk
      doAssert r.mail.answerTo(second, final = true).kind == akDropped
      # each request has exactly one last answer
      r.mail.pump()
      var lastOf = 0
      for x in r.mail.all:
        if x.isAnswer and x.recAnswer.request == bulk and x.recAnswer.final:
          inc lastOf
      doAssert lastOf == 1
      doAssert r.th.send(lookupRequest(st, @[])) == NoRequest, "refused after the stop"
      doAssert r.th.ask(lookupRequest(st, @[]), 100).kind == akUnavailable
      doAssert r.th.openStore(path, skUser) == NoStore
      doAssert r.th.stop(), "stop twice"

    block stopPastItsDeadline:
      var r = newRig()
      let path = dir / "late.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let base = other.contentCount
      discard r.th.send(bulkWriteRequest(st, @[@[contentAt(300), pauseOp(200)]]))
      doAssert waitUntil(other.contentCount == base + 1)
      doAssert not r.th.stop(getMonoTime() + initDuration(milliseconds = 100)),
        "the deadline came first: stop says so"
      doAssert r.th.stuckOn.len > 0
      doAssert not other.inTransaction
      doAssert r.th.stop(getMonoTime() + initDuration(seconds = 20)), "it ends on its own"
      doAssert r.th.stuckOn.len == 0
      other.close()
      doAssert not isStoreFile(path)

    block unavailable:
      var r = newRig()
      # a parent that is a file cannot be made a folder: the open says why. A missing
      # folder of a project store is created (the database is made empty).
      writeFile(dir / "not-a-folder", "x")
      let missing = dir / "not-a-folder" / "x.vsdb"
      let st = r.th.openStore(missing, skProject)
      let said = r.mail.stateOf(st, {ssUnavailable, ssReady})
      doAssert said.state == ssUnavailable and said.why.len > 0, "the reason is given"
      doAssert r.mail.stateOf(st, {ssOpening}).state == ssOpening
      let foreign = dir / "foreign.vsdb"
      writeFile(foreign, "this is not a database file, only some text " & "x".repeat(200))
      let sf = r.opened(foreign)
      let bad = r.mail.stateOf(sf, {ssUnavailable, ssReady})
      doAssert bad.state == ssUnavailable and bad.why.len > 0
      doAssert readFile(foreign).startsWith("this is not"), "a foreign file is left alone"
      for store in [st, sf, StoreId(777)]:
        let a = r.th.ask(lookupRequest(store, @[stampOf(1)]), 30_000)
        doAssert a.kind == akUnavailable and a.why.len > 0, "a lookup is answered"
        let w = r.th.ask(writeRequest(store, @[contentAt(1)]), 30_000)
        doAssert w.kind == akUnavailable
        let posted = r.th.send(writeRequest(store, @[contentAt(1)]))
        let pa = r.mail.answerTo(posted)
        doAssert pa.kind == akUnavailable and pa.store == store
      let bulk = r.th.send(bulkWriteRequest(st, @[@[contentAt(1)]]))
      doAssert r.mail.answerTo(bulk, final = true).kind == akUnavailable
      doAssert not isStoreFile(missing)
      let lost = r.th.ask(fenceRequest(st), 30_000)
      doAssert lost.kind == akOk, "a fence is answered whatever the database"

    block readOnly:
      var r = newRig()
      let path = dir / "ro.vsdb"
      let rw = r.opened(path)
      let id = r.newContent(rw, 1)
      doAssert r.th.ask(fenceRequest(rw), 30_000).kind == akOk
      let ro = r.opened(path, dmReadOnly)
      doAssert r.mail.stateOf(ro, {ssReadOnly}).state == ssReadOnly
      let w = r.th.ask(writeRequest(ro, @[editsOp(id, 0, editsRow(1))]), 30_000)
      doAssert w.kind == akUnavailable and "read-only" in w.why
      doAssert r.th.ask(lookupRequest(ro, @[stampOf(1)]), 30_000).lookups[0].contents.len == 1
      # a write through the read-write one is noticed by the read-only one
      discard r.th.ask(writeRequest(rw, @[editsOp(id, 0, editsRow(5))]), 30_000)
      let told = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.store == ro and id in x.recChange.ids)
      doAssert told >= 0

    block closing:
      var r = newRig()
      let path = dir / "close.vsdb"
      let st = r.opened(path)
      discard r.newContent(st, 1)
      doAssert isStoreFile(path)
      let closeId = r.th.closeStore(st)
      doAssert r.mail.stateOf(st, {ssClosed}).state == ssClosed
      doAssert r.mail.answerTo(closeId).kind == akOk, "the close is answered"
      let closeAgain = r.th.closeStore(st)
      doAssert r.mail.answerTo(closeAgain).kind == akUnavailable, "closing an unknown store is refused"
      doAssert not isStoreFile(path), "no statement outlives its connection"
      let a = r.th.ask(lookupRequest(st, @[]), 30_000)
      doAssert a.kind == akUnavailable
      # it can be opened again, as a store of its own
      let again = r.opened(path)
      doAssert r.th.ask(lookupRequest(again, @[stampOf(1)]), 30_000).lookups[0].contents.len == 1
      doAssert r.th.stop()
      doAssert not isStoreFile(path)

    block writeAfterTheClose:
      # the slot is gone: a write is refused with the closing words and nothing is written
      var r = newRig()
      let path = dir / "afterclose.vsdb"
      let st = r.opened(path)
      discard r.newContent(st, 1)
      let closeId = r.th.closeStore(st)
      doAssert r.mail.answerTo(closeId).kind == akOk
      let late = r.th.ask(writeRequest(st, @[contentAt(2)]), 30_000)
      doAssert late.kind == akUnavailable and
        late.why == "the database is closing, so this write is not kept", late.why
      let again = r.opened(path)
      let page = r.th.ask(pageRequest(again, 10, 0), 30_000)
      doAssert page.rows.len == 1, "the refused write was kept"
      doAssert r.th.stop()

    block closeThenOpenSameBatch:
      ## A close and an open of the same database, handed in with no wait between
      ## them while the thread is held in a bulk chunk, so both are one batch. The
      ## old id's closed state is posted before the new id's ready.
      var r = newRig()
      let path = dir / "reopen.vsdb"
      let oldId = r.opened(path)
      armPause()
      try:
        let slow = r.th.send(bulkWriteRequest(oldId, @[@[contentAt(1), pauseOp(1)]]))
        doAssert waitUntil(pauseHits.load >= 1), "the slow chunk began"
        let closeId = r.th.closeStore(oldId)
        let newId = r.th.openStore(path, skProject)
        releasePause()
        discard r.mail.answerTo(slow, final = true)
        let closedAt = r.mail.indexOf(proc (x: Msg): bool =
          x.kind == mkRecordsState and x.recStatus.store == oldId and
            x.recStatus.state == ssClosed)
        let answeredAt = r.mail.indexOf(proc (x: Msg): bool =
          x.isAnswer and x.recAnswer.request == closeId)
        let readyAt = r.mail.indexOf(proc (x: Msg): bool =
          x.kind == mkRecordsState and x.recStatus.store == newId and
            x.recStatus.state == ssReady)
        doAssert closedAt >= 0 and answeredAt >= 0 and readyAt >= 0,
          "closed " & $closedAt & " answer " & $answeredAt & " ready " & $readyAt
        doAssert closedAt < readyAt and answeredAt < readyAt,
          "the old id's closed answer arrived after the new id's ready: closed " &
          $closedAt & " answer " & $answeredAt & " ready " & $readyAt
      finally:
        releasePause()
      doAssert r.th.stop()
  finally:
    removeDir(dir)
  echo "trecordthread: ok"

when isMainModule:
  main()
