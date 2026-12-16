## The records database (`core/records`): the schema made through `db.open`, the
## round trip of what is stored (uint64 hashes with the top bit set, nanosecond
## times, a missing full hash), the unique index on the full hash, the stamp lookup
## with its confirmation and offers, compare-and-set on the edits, the treat parts,
## the clean-up of a content with nothing left, the change sequence, pages, counts,
## the compaction plan, and the plans SQLite chooses (an index for each lookup). The
## last block inserts 100 000 contents and times 1000 lookups.
##
## Seen to fail: with the unique index on `full` made a plain one, "unique: a
## duplicate full hash was accepted"; with `writeEdits` not testing the revision,
## "cas: a stale write was accepted"; with the `modified` test taken out of the
## lookup, "confirmed: another modification time was confirmed"; with `dropIfBare`
## never removing, "bare: the content stayed"; with the job tables left out of `counts`,
## "job rows: 0"; with `compact` removing the plan as given (not what the plan still
## holds), it removed 199, not 198 (`compact(...) == 198` failed).
##
## Travel meta: with the write bumping `changeSeq`, "seq: a meta write bumped changeSeq"; with `aheadOf` always false, "ahead: an edit write is not ahead".

import std/[monotimes, options, os, sequtils, strutils, times]
import viewSEG/core/store/db
import viewSEG/core/[edits, filememory, treatas]
import viewSEG/core/records/[queries, schema]

const Top = 0xF123_4567_89AB_CDEF'u64 ## the top bit set

proc tempFolder(name: string): string =
  result = getTempDir() / ("trecorddb-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc plan(d: Database; sql: string): string =
  let st = d.prepare("EXPLAIN QUERY PLAN " & sql)
  while st.step():
    result.add st.columnText(3) & "\n"

proc editsRow(at: int64; lists = "(editParts)"): EditsRow =
  EditsRow(changedAt: at, killed: 2, lists: lists)

proc newDb(dir, name: string): Database =
  open(dir / name, RecordsAppId, Migrations)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step()
  st.columnInt(0)

func rows(c: Counts): Counts =
  ## `c` without its job rows and size: what the tables of remembered files hold.
  Counts(contents: c.contents, withEdits: c.withEdits, withTreat: c.withTreat,
    sightings: c.sightings, apart: c.apart)

proc main*() =
  let dir = tempFolder("main")
  try:
    block creation:
      let d = newDb(dir, "c.vsdb")
      doAssert d.scalar("PRAGMA user_version") == Migrations.len
      doAssert d.scalar("PRAGMA application_id") == RecordsAppId
      doAssert d.currentSeq == 0
      doAssert d.counts.rows == Counts() and d.counts.bytes > 0
      doAssert RecordsFolder == "records" and RecordsFile == "records.vsdb"
      doAssert d.integrityCheck().len == 0

    block bits:
      let d = newDb(dir, "bits.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 1 shl 40, Top, none(uint64), 0, 1_763_200_961_123_456_789)
        discard d.upsertSighting(ch, id, "/d/a.sgy", "a.sgy", 1_763_200_961_123_456_789,
          1_763_200_962_000_000_001)
      let got = d.lookup([LookupItem(path: "/d/a.sgy",
        stamp: Stamp(size: 1 shl 40, quick: Top, modified: 1_763_200_961_123_456_789))])
      doAssert got[0].contents.len == 1, "bits: a hash with the top bit set did not come back"
      let c = got[0].contents[0]
      doAssert c.quick == Top and c.full.isNone, "bits: " & $c.quick
      doAssert c.firstSeen == 1_763_200_961_123_456_789 and c.confirmed
      doAssert c.traces == 0
      doAssert d.scalar("SELECT quick FROM content") < 0 # stored by its bit pattern
      let s = d.sightingsOf(id)
      doAssert s.len == 1 and s[0].modified == 1_763_200_961_123_456_789 and
        s[0].seenAt == 1_763_200_962_000_000_001
      d.writing ch:
        doAssert d.setFull(ch, id, 0xFFFF_FFFF_FFFF_FFFF'u64).outcome == sfSet
      doAssert d.listContents(10)[0].full == some(0xFFFF_FFFF_FFFF_FFFF'u64)

    block unique:
      let d = newDb(dir, "u.vsdb")
      d.writing ch:
        let a = d.upsertContent(ch, 100, 7, some(Top), 0, 1)
        let b = d.upsertContent(ch, 100, 7, none(uint64), 0, 2)
        let c = d.upsertContent(ch, 100, 7, none(uint64), 0, 3)
        doAssert b == c, "unique: an unhashed content was made twice"
        doAssert a != b
        # several unhashed rows are allowed by the index (made behind the proc's back)
        d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
          "VALUES(100, 7, 1, 1, 0)"
        d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
          "VALUES(100, 7, 1, 1, 0)"
        doAssert d.scalar("SELECT count(*) FROM content WHERE full IS NULL") == 3
      var refused = false
      try:
        d.exec "INSERT INTO content(size, quick, full, first_seen, last_seen, " &
          "changed_seq) VALUES(100, 7, " & $cast[int64](Top) & ", 1, 1, 0)"
      except StoreError as e:
        refused = e.code == StoreConstraint
      doAssert refused, "unique: a duplicate full hash was accepted"
      # two contents with one quick identity and different full hashes
      d.writing ch:
        let x = d.upsertContent(ch, 200, 9, some(1'u64), 0, 5)
        let y = d.upsertContent(ch, 200, 9, some(2'u64), 0, 5)
        doAssert x != y
        # setFull onto a taken hash says which content has it
        let z = d.upsertContent(ch, 200, 9, none(uint64), 0, 5)
        let dup = d.setFull(ch, z, 1'u64)
        doAssert dup.outcome == sfDuplicate and dup.other == some(x)
        doAssert d.setFull(ch, z, 3'u64).outcome == sfSet
        doAssert d.setFull(ch, z, 3'u64).outcome == sfSet, "full: again is not a change"
        doAssert d.setFull(ch, z, 4'u64).outcome == sfOtherHash,
          "full: a hash was replaced"
        doAssert d.setFull(ch, ContentId(99999), 4'u64).outcome == sfGone
      let got = d.lookup([LookupItem(path: "/p", stamp: Stamp(size: 200, quick: 9,
        modified: 1))])
      doAssert got[0].contents.len == 3 and got[0].contents[0].full == some(1'u64)

    block confirmed:
      let d = newDb(dir, "k.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 500, 11, none(uint64), 1200, 10)
        discard d.upsertSighting(ch, id, "/d/s.sgy", "s.sgy", 777, 10)
        discard d.writeEdits(ch, id, 0, editsRow(10))
      let same = d.lookup([LookupItem(path: "/elsewhere/s2.sgy",
        stamp: Stamp(size: 500, quick: 11, modified: 777)),
        LookupItem(path: "/d/s.sgy", stamp: Stamp(size: 500, quick: 11, modified: 778)),
        LookupItem(path: "/d/s.sgy", stamp: Stamp(size: 501, quick: 11, modified: 777))])
      doAssert same[0].contents.len == 1 and same[0].contents[0].confirmed,
        "confirmed: a moved file with its modification time was not confirmed"
      doAssert same[0].contents[0].edits.get.killed == 2
      doAssert same[0].contents[0].traces == 1200
      doAssert same[1].contents.len == 1 and not same[1].contents[0].confirmed,
        "confirmed: another modification time was confirmed"
      doAssert same[2].contents.len == 0
      # at /d/s.sgy the content with edits is offered when the size is another
      doAssert same[2].offers.len == 1 and same[2].offers[0].kind == okContent and
        same[2].offers[0].contentId == id and same[2].offers[0].modified == 777
      doAssert same[1].offers.len == 0, "offers: a matched content was offered too"
      d.writing ch:
        discard d.addApart(ch, "/d/s.sgy", "s.sgy", 9, some(Top), 5, 6, "pending", "(x)")
        discard d.addApart(ch, "/d/other", "other", 9, none(uint64), 5, 6, "unconfirmed", "(y)")
      let offered = d.lookup([LookupItem(path: "/d/s.sgy",
        stamp: Stamp(size: 9, quick: 1, modified: 1))])[0].offers
      doAssert offered.len == 2, $offered.len
      doAssert offered[0].kind == okApart and offered[0].why == "pending" and
        offered[0].quick == some(Top) and offered[1].kind == okContent

    block confirmed_of:
      let d = newDb(dir, "co.vsdb")
      var a, b: ContentId
      d.writing ch:
        a = d.upsertContent(ch, 40, 4, some(1'u64), 0, 1)
        b = d.upsertContent(ch, 40, 4, some(2'u64), 0, 1)
        discard d.upsertSighting(ch, a, "/x/a", "a", 50, 1)
      let item = LookupItem(path: "/x/a", stamp: Stamp(size: 40, quick: 4, modified: 50))
      doAssert d.lookup([item])[0].confirmedOf == some(a)
      d.writing ch:
        discard d.upsertSighting(ch, b, "/x/b", "b", 50, 1)
      let two = d.lookup([item])[0]
      doAssert two.contents.len == 2 and two.contents[0].confirmed and
        two.contents[1].confirmed
      doAssert two.confirmedOf.isNone, "confirmed: two flagged contents confirmed one"
      doAssert d.lookup([LookupItem(path: "/x", stamp: Stamp(size: 40, quick: 4,
        modified: 51))])[0].confirmedOf.isNone
      let got = d.contentsById([b, ContentId(99999), a])
      doAssert got.len == 2 and got[0].id == b and got[1].id == a,
        "byId: a missing id was not absent"
      doAssert d.contentsById([]).len == 0

    block gone_in_batch:
      let d = newDb(dir, "gone.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 1, 1, none(uint64), 0, 1)
      d.writing ch:
        discard d.writeEdits(ch, id, 0, editsRow(1))
        doAssert not d.setTreatPart(ch, ContentId(99999), tpKind, some("shot"), 2),
          "gone: a treat part was written for no content"
        doAssert not d.upsertSighting(ch, ContentId(99999), "/g", "g", 1, 1),
          "gone: a sighting was written for no content"
      doAssert d.editsOf(id).isSome, "gone: the batch was rolled back"
      doAssert d.counts.withTreat == 0 and d.counts.sightings == 0

    block misuse:
      let d = newDb(dir, "misuse.vsdb")
      var kept: ChangeSeq
      d.writing ch:
        kept = ch
        discard d.upsertContent(ch, 1, 1, none(uint64), 0, 1)
      var raised = false
      try:
        discard d.upsertContent(ChangeSeq(), 2, 2, none(uint64), 0, 1)
      except AssertionDefect:
        raised = true
      doAssert raised, "misuse: a zero ChangeSeq wrote"
      raised = false
      try:
        discard d.upsertContent(kept, 2, 2, none(uint64), 0, 1)
      except AssertionDefect:
        raised = true
      doAssert raised, "misuse: a ChangeSeq wrote after its commit"
      doAssert d.counts.contents == 1

    block seq_private:
      let d = newDb(dir, "priv.vsdb")
      doAssert not compiles(bumpSeq(d)), "seq: bumpSeq is exported"
      doAssert not compiles(ChangeSeq(n: 5)), "seq: a number can be made"
      doAssert not compiles(d.upsertContent(5, 1, 1, none(uint64), 0, 1)),
        "seq: an integer stands for a ChangeSeq"

    block cas:
      let d = newDb(dir, "cas.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 1, 1, none(uint64), 0, 1)
      d.writing ch:
        let w1 = d.writeEdits(ch, id, 0, editsRow(100, "(editParts (killed \"1\"))"))
        doAssert w1.outcome == ewWritten and w1.revision == 1
        let w2 = d.writeEdits(ch, id, 0, editsRow(101))
        doAssert w2.outcome == ewConflict, "cas: a second insert was accepted"
        doAssert w2.stored.get.revision == 1 and w2.stored.get.changedAt == 100
      d.writing ch:
        let w3 = d.writeEdits(ch, id, 1, editsRow(102, "(editParts)"))
        doAssert w3.outcome == ewWritten and w3.revision == 2
        let stale = d.writeEdits(ch, id, 1, editsRow(103))
        doAssert stale.outcome == ewConflict, "cas: a stale write was accepted"
        doAssert stale.stored.get.revision == 2 and stale.stored.get.changedAt == 102
        doAssert stale.stored.get.lists == "(editParts)"
      doAssert d.editsOf(id).get.revision == 2
      var none1: ContentId
      d.writing ch:
        none1 = d.upsertContent(ch, 2, 2, none(uint64), 0, 1)
        let gone = d.writeEdits(ch, none1, 5, editsRow(1))
        doAssert gone.outcome == ewConflict and gone.stored.isNone # no row, content there
        doAssert d.writeEdits(ch, ContentId(99999), 5, editsRow(1)).outcome == ewGone
        doAssert d.writeEdits(ch, ContentId(99999), 0, editsRow(1)).outcome == ewGone
      # a real edit set goes through the NIF text and back
      var ed: EditLists
      ed.lists[teKilled] = @[2, 6, 7, 8, 119]
      ed.lists[teReversed] = @[11]
      ed.allReversed = true
      let row = ed.toEditsRow(7)
      doAssert row.killed == 5 and row.reversed == 1 and row.allReversed
      d.writing ch:
        discard d.writeEdits(ch, none1, 0, row)
      var problems: seq[string]
      var outside = 0
      let back = d.editsOf(none1).get.toEditLists(problems, high(int), outside)
      doAssert problems.len == 0 and back.lists[teKilled] == ed.lists[teKilled] and
        back.lists[teReversed] == @[11] and back.allReversed

    block bare:
      let d = newDb(dir, "bare.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 1, 1, none(uint64), 0, 1)
        discard d.upsertSighting(ch, id, "/a", "a", 1, 1)
        discard d.writeEdits(ch, id, 0, editsRow(1))
        discard d.setTreatPart(ch, id, tpKind, some("shot"), 2)
      let before = d.currentSeq
      d.writing ch:
        d.deleteEdits(ch, id)
      doAssert d.counts.contents == 1 and d.counts.withEdits == 0
      doAssert d.contentsChangedSince(before).len == 1 and
        d.contentsChangedSince(before)[0].id == id,
        "changed: deleteEdits did not mark the content"
      d.writing ch:
        discard d.setTreatPart(ch, id, tpGrouping, some("flag"), 3)
        discard d.setTreatPart(ch, id, tpKind, none(string), 4)
      let t = d.listContents(5)[0].treat.get
      doAssert t.kind.isNone and t.grouping == some("flag") and t.sub.isNone and
        t.changedAt == 4
      d.writing ch:
        discard d.setTreatPart(ch, id, tpGrouping, none(string), 5)
      doAssert d.counts.contents == 1 and d.counts.withTreat == 0 and
        d.counts.sightings == 1, "bare: a write removed the content"
      doAssert d.compactionPlan(0, []).len == 1, "bare: not in the plan"
      doAssert d.compactionPlan(0, [id]).len == 0
      d.writing ch:
        doAssert d.removeBare(ch, [id]) == 0
        doAssert d.removeBare(ch, []) == 1
      doAssert d.counts.rows == Counts(), $d.counts # sightings went with it

    block job_rows_and_size:
      # the rows of the job tables together, and the file's size in pages; seen to fail with
      # the job tables left out of `counts`: "job rows: 0"
      let d = newDb(dir, "jobs.vsdb")
      let made = d.counts.jobRows # (rows a new database is made with, as job_meta's)
      d.exec "INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) " &
        "VALUES(1,'sps','RS','survey.sps','survey.sps',0,'')"
      d.exec "INSERT INTO preplot_receiver(line_key,point_key,idx,code,line,point,file) " &
        "VALUES('1.0','1.0',1,'',1,1,1), ('1.0','2.0',1,'',1,2,1), ('2.0','1.0',1,'',2,1,1)"
      d.exec "INSERT INTO preplot_source(line_key,point_key,idx,code,line,point,file) " &
        "VALUES('5.0','5.0',1,'',5,5,1)"
      let c = d.counts
      doAssert c.jobRows == made + 4, "job rows: " & $(c.jobRows - made)
      doAssert c.rows == Counts(), $c
      doAssert c.bytes > 0 and c.freeBytes in 0 .. c.bytes, $c
      d.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      doAssert c.bytes == getFileSize(dir / "jobs.vsdb"), $c.bytes & " bytes counted, " &
        $getFileSize(dir / "jobs.vsdb") & " on disk"

    block compaction:
      # 200 contents with large edits, last seen at 100: all in the plan at 500; then the plan
      # shown removed after one was seen again and with one kept: those two stay. The file is
      # not rebuilt: the freelist grows,
      # and a later write of the same size reuses those pages (the file does not grow by them)
      let d = newDb(dir, "compact.vsdb")
      var ids: seq[ContentId] = @[]
      d.writing ch:
        for i in 0 ..< 200:
          let id = d.upsertContent(ch, int64(10_000 + i), uint64(i + 1), none(uint64), 0, 100)
          discard d.writeEdits(ch, id, 0, editsRow(1, "(editParts " & "x".repeat(4000) & ")"))
          ids.add id
      let shown = d.compactionPlan(500, []).mapIt(it.id)
      doAssert shown.len == 200
      doAssert d.counts.contents == 200 and d.counts.withEdits == 200,
        "the plan removed contents before the removal"
      d.writing ch:
        d.touch(ch, [ids[0]], 1000) # seen again since the plan was shown
      d.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      let beforeFree = d.counts.freeBytes
      let beforePages = d.fileBytes
      d.writing ch:
        doAssert d.compact(ch, shown, 500, [ids[1]]) == 198
      let left = d.listContents(10).mapIt(it.id)
      doAssert left.len == 2 and ids[0] in left and ids[1] in left,
        "a content seen since the plan was shown, or kept, was removed"
      d.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      let afterFree = d.counts.freeBytes
      doAssert afterFree > beforeFree, "freelist did not grow: " & $beforeFree & " then " &
        $afterFree
      doAssert d.fileBytes == beforePages, "the file shrank: " & $beforePages & " to " &
        $d.fileBytes
      d.writing ch:
        for i in 0 ..< 198:
          let id = d.upsertContent(ch, int64(20_000 + i), uint64(i + 1), none(uint64), 0, 2000)
          discard d.writeEdits(ch, id, 0, editsRow(2, "(editParts " & "x".repeat(4000) & ")"))
      d.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      let reused = d.counts
      doAssert reused.freeBytes < afterFree, "a later write did not reuse free pages: " &
        $afterFree & " then " & $reused.freeBytes
      doAssert reused.bytes - beforePages < afterFree div 4,
        "the file grew by the writes instead of reusing space: " & $beforePages &
        " then " & $reused.bytes & " (free was " & $afterFree & ")"

    block two_paths:
      # one content seen at /p1 and /p2: its edits undone at /p1, then written at /p2
      let d = newDb(dir, "two.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 5, 5, none(uint64), 0, 1)
        discard d.upsertSighting(ch, id, "/p1", "p", 1, 1)
        discard d.upsertSighting(ch, id, "/p2", "p", 1, 1)
        discard d.writeEdits(ch, id, 0, editsRow(1))
      d.writing ch:
        d.deleteEdits(ch, id)
      d.writing ch:
        doAssert d.writeEdits(ch, id, 0, editsRow(2)).outcome == ewWritten
      doAssert d.counts.contents == 1 and d.counts.sightings == 2

    block sequence:
      let d = newDb(dir, "seq.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 1, 1, none(uint64), 0, 10)
        let other = d.upsertContent(ch, 2, 2, none(uint64), 0, 20)
        doAssert ch.value == 1 and other != id
      doAssert d.currentSeq == 1
      d.writing ch:
        discard d.upsertContent(ch, 3, 3, none(uint64), 0, 30)
        doAssert ch.value == 2
      d.writing ch:
        discard d.writeEdits(ch, id, 0, editsRow(1))
      doAssert d.currentSeq == 3
      let ch2 = d.contentsChangedSince(1)
      doAssert ch2.len == 2 and ch2[0].changedSeq == 2 and ch2[1].id == id and
        ch2[1].changedSeq == 3 and ch2[1].edits.isSome
      d.writing ch:
        d.touch(ch, [id], 99, opened = true)
      doAssert d.contentsChangedSince(3).len == 0, "sequence: a touch counted as a change"
      let seen = d.listContents(1)[0]
      doAssert seen.id == id and seen.lastSeen == 99 and seen.lastOpened == some(99'i64)
      # a rolled-back transaction leaves the number
      try:
        d.writing ch:
          discard d.upsertContent(ch, 4, 4, none(uint64), 0, 1)
          raise newException(ValueError, "no")
      except ValueError:
        discard
      doAssert d.currentSeq == 4 and d.counts.contents == 3

    block pages_and_compaction:
      let d = newDb(dir, "pg.vsdb")
      var ids: seq[ContentId]
      d.writing ch:
        for i in 1 .. 10:
          ids.add d.upsertContent(ch, int64(i), uint64(i), none(uint64), 0, int64(i) * 100)
          discard d.writeEdits(ch, ids[^1], 0, editsRow(1)) # not bare
      doAssert d.listContents(4).len == 4 and d.listContents(4)[0].size == 10
      doAssert d.listContents(4, 8).len == 2 and d.listContents(4, 8)[0].size == 2
      let plan = d.compactionPlan(450, [ids[0]])
      doAssert plan.len == 3 and plan[0].size == 2 and plan[2].size == 4, $plan.len
      d.writing ch:
        doAssert d.removeContents(ch, [ids[1], ids[2], ContentId(9999)]) == 2
      doAssert d.counts.contents == 8

    block plans:
      let d = newDb(dir, "plan.vsdb")
      # a template: a closure over `d` would keep the file open for good
      template uses(sql, index: string) =
        let p = d.plan(sql)
        doAssert index in p, "plan: " & sql & " ... no " & index & ": " & p
        doAssert "SCAN content" notin p and "SCAN sighting" notin p and
          "SCAN edits" notin p, "plan: a scan in " & sql & ": " & p
      uses(ContentByStampSql, "content_quick")
      uses(ContentByStampSql, "sighting_content")
      uses(OffersAtPathSql, "SEARCH s USING PRIMARY KEY (path=?)")
      uses(ApartAtPathSql, "apart_path")
      doAssert "PRIMARY KEY" in d.plan(SightingsUnderSql) and
        "SCAN" notin d.plan(SightingsUnderSql), "plan: path range: " & d.plan(SightingsUnderSql)
      uses(ChangedSinceSql, "content_changed")
      uses(ListPageSql, "content_seen")
      doAssert "content_full" in d.plan("SELECT id FROM content WHERE size = 1 AND " &
        "quick = 2 AND full = 3")
      # the range of a prefix reads the right sightings
      d.writing ch:
        let id = d.upsertContent(ch, 1, 1, none(uint64), 0, 1)
        for p in ["/d/a/1", "/d/a/2", "/d/b/1", "/d/a", "/d/a0", "/e"]:
          discard d.upsertSighting(ch, id, p, "n", 1, 1)
      var names: seq[string]
      for s in d.sightingsUnder("/d/a/"):
        names.add s.path
      doAssert names == @["/d/a/1", "/d/a/2"], $names
      doAssert d.sightingsUnder("").len == 6

    block guarded_and_changed:
      let d = newDb(dir, "guarded.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 10, 1, none(uint64), 0, 100)
        doAssert d.setTreatPartIfOlder(ch, id, tpKind, some("a"), 100), "no row: written"
        doAssert not d.setTreatPartIfOlder(ch, id, tpKind, some("b"), 100), "same time: kept"
        doAssert d.setTreatPartIfOlder(ch, id, tpKind, some("c"), 101), "newer: written"
        doAssert not d.setTreatPartIfOlder(ch, id, tpKind, some("d"), 50), "older: kept"
        doAssert not d.setTreatPartIfOlder(ch, ContentId(999), tpKind, some("d"), 500)
        doAssert d.upsertSightingIfNewer(ch, id, "/p", "p", 7, 200)
        doAssert not d.upsertSightingIfNewer(ch, id, "/p", "p", 3, 150), "older: kept"
        doAssert d.upsertSightingIfNewer(ch, id, "/p", "q", 9, 250)
      doAssert d.contentsById([id])[0].treat.get.kind == some("c")
      let sighted = d.sightingsOf(id)[0]
      doAssert sighted.seenAt == 250 and sighted.name == "q" and sighted.modified == 9
      var made: seq[ContentId]
      d.writing ch:
        for i in 0..<5:
          made.add d.upsertContent(ch, 20 + i, 2, none(uint64), 0, 100)
      let some3 = d.changedIds(d.currentSeq - 1, 3)
      doAssert some3.ids.len == 3 and some3.more and some3.currentSeq == d.currentSeq
      let all = d.changedIds(d.currentSeq - 1, 5)
      doAssert all.ids.len == 5 and not all.more and all.ids == made
      let none = d.changedIds(d.currentSeq, 5)
      doAssert none.ids.len == 0 and not none.more and none.currentSeq == d.currentSeq

    block treat_times:
      let d = newDb(dir, "treattimes.vsdb")
      var id: ContentId
      d.writing ch:
        id = d.upsertContent(ch, 30, 3, none(uint64), 0, 100)
        discard d.setTreatPart(ch, id, tpKind, some("mine"), 110)
        discard d.setTreatPart(ch, id, tpKind, none(string), 120) # the user clears it
      doAssert d.contentsById([id])[0].treat.isNone, "cleared: no choice is read"
      d.writing ch:
        doAssert not d.setTreatPartIfOlder(ch, id, tpKind, some("bulk"), 110),
          "an older bulk value won over the user's clearing"
        doAssert not d.setTreatPartIfOlder(ch, id, tpKind, some("bulk"), 120), "a tie: stored stays"
        doAssert d.setTreatPartIfOlder(ch, id, tpKind, some("later"), 121)
      doAssert d.contentsById([id])[0].treat.get.kind == some("later")
      # one part changed by the user does not stop an older value of another part
      var other: ContentId
      d.writing ch:
        other = d.upsertContent(ch, 31, 3, none(uint64), 0, 100)
        discard d.setTreatPart(ch, other, tpGrouping, some("flag"), 210)
        doAssert d.setTreatPartIfOlder(ch, other, tpKind, some("shot"), 200)
      let row = d.contentsById([other])[0].treat.get
      doAssert row.kind == some("shot") and row.grouping == some("flag") and
        row.kindAt == 200 and row.groupingAt == 210 and row.changedAt == 210
      # a cleared treat does not keep a content from being bare
      var bare: ContentId
      d.writing ch:
        bare = d.upsertContent(ch, 32, 3, none(uint64), 0, 100)
        discard d.setTreatPart(ch, bare, tpKind, some("x"), 5)
        discard d.setTreatPart(ch, bare, tpKind, none(string), 6)
      let withTreat = d.counts.withTreat
      doAssert withTreat == 2, "the cleared row is not a treat: " & $withTreat
      doAssert bare in d.compactionPlan(0, []).mapIt(it.id)
      d.writing ch:
        doAssert d.removeBare(ch, [id, other]) == 1
      doAssert d.contentsById([bare]).len == 0
      # equal times: the stored sighting stays
      d.writing ch:
        discard d.upsertSighting(ch, other, "/t", "first", 1, 500)
        doAssert not d.upsertSightingIfNewer(ch, other, "/t", "second", 2, 500)
      doAssert d.sightingsOf(other)[0].name == "first"

    block travel_meta:
      let d = newDb(dir, "tm.vsdb")
      let a = "0123456789abcdef0123456789abcdef"
      let b = "fedcba9876543210fedcba9876543210"
      let c = "00000000000000000000000000000001"
      doAssert d.readTravelMeta == TravelMeta(), "meta: a fresh database has meta"
      doAssert not d.aheadOf, "ahead: a fresh copy is ahead"
      let m = TravelMeta(projectId: a, copyId: b, generation: 12,
        writtenAt: 1_763_200_961_123_456_789, writtenBy: "host user", sourceSeq: 7,
        baseCopyId: c, baseGeneration: 11, baseStamp: "4096 1763200961123456789",
        writtenSeq: 5, pendingCopyId: a, pendingSeq: 6, projectFolder: "/d/p q",
        projectName: "Survey 1", lastOpenedAt: 1_763_200_999_000_000_000)
      d.writeTravelMeta m
      doAssert d.readTravelMeta == m, "meta: the round trip lost a field"
      doAssert d.currentSeq == 0, "seq: a meta write bumped changeSeq"
      var z = m
      z.writtenSeq = 0
      d.writeTravelMeta z
      doAssert d.aheadOf == false
      d.writing ch:
        discard d.upsertContent(ch, 10, 1, none(uint64), 0, 1)
      doAssert d.currentSeq == 1
      doAssert d.aheadOf, "ahead: an edit write is not ahead"
      var n = d.readTravelMeta
      n.writtenSeq = d.currentSeq
      d.writeTravelMeta n
      doAssert not d.aheadOf, "ahead: still ahead after recording"
      doAssert d.currentSeq == 1, "seq: a meta write bumped changeSeq"
      # a write inside a failed transaction leaves the old meta
      var o = n
      o.generation = 99
      o.projectName = "other"
      try:
        d.transaction:
          d.writeTravelMeta o
          raise newException(ValueError, "fail")
      except ValueError:
        discard
      doAssert d.readTravelMeta == n, "meta: a rolled back write stayed"
      doAssert d.readTravelMeta.unreadable == {}, "unreadable: a clean read names rows"
      # a refused write writes nothing, and names the field
      for (bad, field) in [(TravelMeta(projectId: "XYZ"), "projectId"),
          (TravelMeta(copyId: a.toUpperAscii), "copyId"),
          (TravelMeta(writtenBy: "x\ny"), "writtenBy"),
          (TravelMeta(baseStamp: 'x'.repeat(4097)), "baseStamp"),
          (TravelMeta(projectFolder: 'x'.repeat(65537)), "projectFolder"),
          (TravelMeta(projectName: 'x'.repeat(65537)), "projectName"),
          (TravelMeta(baseGeneration: -1), "baseGeneration")]:
        var msg = ""
        try:
          d.writeTravelMeta bad
        except StoreError as e:
          msg = e.msg
        doAssert msg.len > 0, "meta: a malformed value was written"
        doAssert msg.startsWith(field), "meta: the error does not name " & field & ": " & msg
        doAssert d.readTravelMeta == n, "meta: a refused write changed rows"
      # a folder and a name are stored as given
      var v = n
      v.projectFolder = "/d/a\nb\tc/" & 'p'.repeat(5000)
      v.projectName = "Sur\tvey\n\xC3\xA9\xE2\x82\xAC"
      d.writeTravelMeta v
      doAssert d.readTravelMeta == v, "meta: a folder or name did not round-trip"
      v.projectFolder = 'p'.repeat(65536)
      d.writeTravelMeta v
      doAssert d.readTravelMeta == v, "meta: a 65536 byte folder did not round-trip"
      d.writeTravelMeta n
      # a write opens its own transaction: a failure part way leaves the old rows
      d.exec "CREATE TRIGGER boom BEFORE UPDATE ON meta WHEN NEW.key = 'baseStamp' " &
        "BEGIN SELECT RAISE(ABORT, 'x'); END"
      var failed = false
      try:
        d.writeTravelMeta o
      except StoreError:
        failed = true
      doAssert failed, "meta: the trigger did not stop the write"
      doAssert not d.inTransaction, "meta: a failed write left a transaction open"
      doAssert d.readTravelMeta == n, "meta: a failed write kept part of the rows"
      d.exec "DROP TRIGGER boom"
      # rows written by hand, malformed: each reads as its own zero and is named
      d.exec "UPDATE meta SET text = 'not hex' WHERE key = 'projectId'"
      d.exec "UPDATE meta SET text = '" & a.toUpperAscii & "' WHERE key = 'copyId'"
      d.exec "UPDATE meta SET text = '" & 'z'.repeat(70000) & "' WHERE key = 'projectName'"
      d.exec "UPDATE meta SET text = 'a" & "\x01" & "b' WHERE key = 'writtenBy'"
      d.exec "UPDATE meta SET int = NULL WHERE key = 'generation'"
      d.exec "UPDATE meta SET int = -5 WHERE key = 'sourceSeq'"
      d.exec "UPDATE meta SET int = NULL, text = 'abc' WHERE key = 'writtenAt'"
      d.exec "UPDATE meta SET int = NULL, text = '12' WHERE key = 'baseGeneration'"
      d.exec "UPDATE meta SET text = NULL WHERE key = 'baseStamp'"
      d.exec "DELETE FROM meta WHERE key = 'pendingSeq'"
      let r = d.readTravelMeta
      doAssert r.projectId == "" and r.copyId == "" and r.projectName == "" and
        r.writtenBy == "" and r.generation == 0 and r.sourceSeq == 0 and
        r.writtenAt == 0 and r.baseStamp == "" and r.pendingSeq == 0 and
        r.baseGeneration == 0, "malformed: " & $r
      doAssert r.baseCopyId == c and r.pendingCopyId == a and
        r.projectFolder == n.projectFolder and r.writtenSeq == 1 and
        r.lastOpenedAt == n.lastOpenedAt, "malformed: a good row changed " & $r
      doAssert r.unreadable == {tmProjectId, tmCopyId, tmProjectName, tmWrittenBy,
        tmGeneration, tmSourceSeq, tmWrittenAt, tmBaseGeneration, tmBaseStamp},
        "unreadable: " & $r.unreadable
      # a write of a read that had unreadable rows is refused, and writes nothing
      var rm = r
      rm.lastOpenedAt = 5
      var refused = ""
      try:
        d.writeTravelMeta rm
      except StoreError as e:
        refused = e.msg
      doAssert refused.startsWith("the meta read had unreadable rows"), "refuse: " & refused
      doAssert d.readTravelMeta == r, "refuse: the refused write changed rows"
      rm.unreadable = {}
      d.writeTravelMeta rm
      doAssert d.readTravelMeta.lastOpenedAt == 5 and d.readTravelMeta.unreadable == {},
        "refuse: a cleared set was not written"
      # a row holding both a number and a text is unreadable
      let e = newDb(dir, "both.vsdb")
      e.writeTravelMeta m
      e.exec "UPDATE meta SET text = 'junk' WHERE key = 'generation'"
      e.exec "UPDATE meta SET int = 7 WHERE key = 'projectName'"
      let both = e.readTravelMeta
      doAssert both.unreadable == {tmGeneration, tmProjectName}, "both: " & $both.unreadable
      doAssert both.generation == 0 and both.projectName == "" and both.copyId == b
      # an unreadable writtenSeq counts as ahead, even with no edits
      let f = newDb(dir, "seq.vsdb")
      f.writeTravelMeta m
      f.exec "UPDATE meta SET int = NULL WHERE key = 'writtenSeq'"
      f.exec "UPDATE meta SET int = 0 WHERE key = 'changeSeq'"
      doAssert f.currentSeq == 0 and f.readTravelMeta.unreadable == {tmWrittenSeq}
      doAssert f.aheadOf, "ahead: an unreadable writtenSeq"
      doAssert d.integrityCheck().len == 0

    block timing:
      let d = newDb(dir, "big.vsdb")
      let t0 = getMonoTime()
      d.writing ch:
        for i in 1 .. 100_000:
          let id = d.upsertContent(ch, int64(i) * 1000, uint64(i) * 0x9E3779B97F4A7C15'u64,
            none(uint64), 5000, int64(i))
          discard d.upsertSighting(ch, id, "/data/line" & $(i mod 50) & "/shot" & $i & ".sgy",
            "shot" & $i & ".sgy", int64(i) * 7, int64(i))
          if i mod 5 == 0:
            discard d.writeEdits(ch, id, 0, editsRow(int64(i), "(editParts (killed \"1-50\"))"))
      let t1 = getMonoTime()
      var items: seq[LookupItem]
      for i in 1 .. 1000:
        let k = i * 97
        items.add LookupItem(path: "/data/line" & $(k mod 50) & "/shot" & $k & ".sgy",
          stamp: Stamp(size: int64(k) * 1000, quick: uint64(k) * 0x9E3779B97F4A7C15'u64,
            modified: int64(k) * 7))
      let found = d.lookup(items)
      let t2 = getMonoTime()
      for r in found:
        doAssert r.contents.len == 1 and r.contents[0].confirmed
      let insertMs = (t1 - t0).inMilliseconds
      let lookupMs = (t2 - t1).inMicroseconds
      echo "trecorddb: 100000 contents inserted in ", insertMs, " ms; 1000 lookups in ",
        lookupMs div 1000, ".", (lookupMs mod 1000) div 100, " ms (",
        lookupMs div 1000, " us each)"
      doAssert insertMs < 60_000 and lookupMs < 5_000_000, "timing: far slower than measured"
  finally:
    when defined(linux):
      # a file still open here cannot be removed on Windows
      for k in walkDir("/proc/self/fd"):
        let t = try: expandSymlink(k.path) except OSError: ""
        doAssert not t.startsWith(dir), "a database file is still open: " & t
    removeDir(dir)
  echo "trecorddb: ok"

when isMainModule:
  main()
