## Reading and writing the records database (`schema.nim`) through a `Database`.
##
## Every proc takes the connection it works on: no globals, no threads. A `Database`
## belongs to one thread (see `core/store/db`), so the caller owns that rule.
##
## **Reads** are plain procs. `lookup` reads a batch under one snapshot.
##
## **Writes** need a `ChangeSeq`, which only `writing` hands out: it opens a write
## transaction (`BEGIN IMMEDIATE`), bumps `meta.changeSeq` once, runs its body, and
## commits, so a write outside a transaction does not compile and one transaction is
## one sequence number. A proc that sets `content.changed_seq` sets the transaction's
## number; "what changed since" is then `contentsChangedSince`. Touching `last_seen`
## or `last_opened` does not count as a change. The seen-or-not question of a
## deleted content is not answered by `changed_seq`: a row that is gone is gone.
##
## Hashes are uint64 stored by bit pattern, times int64 Unix nanoseconds, as the
## schema says. Failures are `StoreError`. A compare-and-set that loses is not a
## failure: `writeEdits` says so in its result.

import std/[math, options, sequtils, sets, strutils, times]
import ../store/db
import ../[edits, filememory, identity, nif, recordingkind, traceorder, treatas]

type
  ContentId* = distinct int64 ## the compact key of one file content

  ChangeSeq* = object
    n: int64
    ## the sequence number of one write transaction; see `writing`

  Stamp* = object
    ## What a file looks like from outside, to tell it again.
    size*: int64
    quick*: uint64   ## the hash of its first and last 64 KiB
    modified*: int64 ## its modification time, Unix nanoseconds

  EditsRow* = object
    ## The user's edits of one content. The counts let a list or a page show a file
    ## without parsing `lists`.
    revision*: int64 ## 1 for a row just made, +1 per write; ignored when writing
    changedAt*: int64
    killed*, reversed*, excluded*, filtered*, shifted*, aux*: int64
    allReversed*: bool
    lists*: string ## the edit parts as NIF text (`filememory.editPartsText`)
    extra*: string ## nodes a later version wrote, kept as read; "" for none

  TreatRow* = object
    ## What the user said to treat a content as; `none` is automatic.
    kind*, grouping*, sub*: Option[string]
    kindAt*, groupingAt*, subAt*: int64 ## when each part was last set or cleared
    changedAt*: int64                   ## the newest of the three
                        ## A row whose parts are all automatic is never read as a `TreatRow` (the user
                                        ## chose nothing), but stays stored: it keeps the times of the clearing.

  ContentRow* = object
    ## One content with what is kept for it.
    id*: ContentId
    size*: int64
    quick*: uint64
    full*: Option[uint64] ## none until the whole file has been hashed
    traces*: int64        ## the trace count when last seen, 0 when not known
    firstSeen*, lastSeen*: int64
    lastOpened*: Option[int64]
    changedSeq*: int64
    confirmed*: bool
      ## a lookup only: a sighting has the stamp's modification time. It says only that
      ## this content's stamp matches: with several contents flagged nothing is
      ## confirmed, so callers ask `confirmedOf`.
    edits*: Option[EditsRow]
    treat*: Option[TreatRow]
    marks*: int64 ## Stored pick marks for this content, zero without a pick table.

  OfferKind* = enum
    okApart   ## an edit set tied to no confirmed content
    okContent ## another content with edits, seen at the same path

  Offer* = object
    ## Edits that may belong to the file at a path, offered and never applied alone.
    kind*: OfferKind
    apartId*: int64             ## okApart: the row
    contentId*: ContentId       ## okContent: the content
    name*, why*, lists*: string ## `why` is 'pending' or 'unconfirmed' for okApart, "" else
    size*: int64
    quick*: Option[uint64]
    modified*, madeAt*: int64
    traces*: int64              ## okContent: its trace count when last seen, 0 when not known
    marks*: int64               ## okContent: its stored pick marks (Forget removes them too)

  LookupItem* = object
    path*: string
    stamp*: Stamp

  Lookup* = object
    ## The answer for one `LookupItem`.
    contents*: seq[ContentRow] ## those with the stamp's size and quick hash
    offers*: seq[Offer]

  EditsOutcome* = enum
    ewWritten  ## the row is written at `revision`
    ewConflict ## another program wrote first: `stored` is the row as it is (none: no row)
    ewGone     ## the content does not exist (removed meanwhile)

  EditsWrite* = object
    ## The outcome of `writeEdits`.
    outcome*: EditsOutcome
    revision*: int64          ## the new revision when `ewWritten`
    stored*: Option[EditsRow] ## when `ewConflict`

  FullOutcome* = enum
    sfSet       ## the content has the full hash (it had it already)
    sfOtherHash ## it already has a different full hash: nothing changed
    sfDuplicate ## another content has this size, quick and full hash: nothing changed
    sfGone      ## the content does not exist

  FullSet* = object
    ## The outcome of `setFull`.
    outcome*: FullOutcome
    other*: Option[ContentId] ## `sfDuplicate`: the content that has the hash

  Sighting* = object
    path*, name*: string
    contentId*: ContentId
    modified*, seenAt*: int64

  Counts* = object
    ## What the records database holds (`counts`).
    contents*, withEdits*, withTreat*, sightings*, apart*: int64
    marks*: int64     ## Stored pick marks across all files.
    withMarks*: int64 ## Files with at least one stored pick mark.
    jobRows*: int64   ## the rows of the job tables together (`JobTablePrefixes`)
    bytes*: int64     ## the database file's size, all its pages
    freeBytes*: int64 ## the part of `bytes` that is free pages: space a later write reuses

proc `==`*(a, b: ContentId): bool {.borrow.}
proc `$`*(a: ContentId): string {.borrow.}

proc value*(ch: ChangeSeq): int64 =
  ## The sequence number of the transaction.
  ch.n

const TreatColumns: array[TreatPart, string] = ["kind", "grouping", "sub"]

func bits(x: uint64): int64 {.inline.} = cast[int64](x)
func unbits(x: int64): uint64 {.inline.} = cast[uint64](x)

# ------------------------------------------------------------- reading ---

const
  ContentColumns = "c.id, c.size, c.quick, c.full, c.traces, c.first_seen, " &
    "c.last_seen, c.last_opened, c.changed_seq, "
  EditsColumns = ", e.revision, e.changed_at, e.killed, e.reversed, e.excluded, " &
    "e.filtered, e.shifted, e.aux, e.all_reversed, e.lists, e.extra, " &
    "t.kind, t.grouping, t.sub, t.changed_at, t.kind_at, t.grouping_at, t.sub_at, " &
    "(SELECT count(*) FROM pick_mark WHERE content_id = c.id)"
  ContentFrom = " FROM content c LEFT JOIN edits e ON e.content_id = c.id " &
    "LEFT JOIN treat t ON t.content_id = c.id "
  ContentByStampSql* = "SELECT " & ContentColumns &
    "EXISTS(SELECT 1 FROM sighting s WHERE s.content_id = c.id AND s.modified = ?3)" &
    EditsColumns & ContentFrom & "WHERE c.size = ?1 AND c.quick = ?2 ORDER BY c.id"
    ## the lookup of the contents with a stamp's size and quick hash (`?1` size,
    ## `?2` quick bits, `?3` modified)
  OffersAtPathSql* = "SELECT s.content_id, s.name, c.size, c.quick, s.modified, " &
    "e.changed_at, e.lists, c.traces, " &
    "(SELECT count(*) FROM pick_mark WHERE content_id = s.content_id) " &
    "FROM sighting s JOIN edits e ON e.content_id = s.content_id " &
    "JOIN content c ON c.id = s.content_id WHERE s.path = ?1"
    ## other contents with edits seen at a path (`?1`), each with its pick mark count
  ApartAtPathSql* = "SELECT id, name, size, quick, modified, made_at, why, lists " &
    "FROM apart WHERE path = ?1"
    ## the edit sets set apart at a path (`?1`)
  SightingsUnderSql* = "SELECT path, content_id, name, modified, seen_at FROM sighting " &
    "WHERE path >= ?1 AND path < ?2 ORDER BY path"
    ## the sightings in a range of paths (`?1` first, `?2` past the last)
  ChangedSinceSql* = "SELECT " & ContentColumns & "0" & EditsColumns & ContentFrom &
    "WHERE c.changed_seq > ?1 ORDER BY c.changed_seq, c.id"
    ## the contents written after a sequence number (`?1`)
  ListPageSql* = "SELECT " & ContentColumns & "0" & EditsColumns & ContentFrom &
    "ORDER BY c.last_seen DESC, c.id DESC LIMIT ?1 OFFSET ?2"
    ## a page of contents, the most recently seen first

proc prepareWithMarks(db: Database; sql: string; noMarks: bool): Statement =
  # A read-only database from before pick_mark sees an empty set in both the
  # count and the bare-content test. No table is created on that connection.
  if noMarks:
    db.prepare("WITH pick_mark(content_id) AS (SELECT NULL WHERE 0) " & sql)
  else:
    db.prepare(sql)

proc optInt(st: Statement; i: int): Option[int64] =
  if st.columnIsNull(i): none(int64) else: some(st.columnInt(i))

proc optText(st: Statement; i: int): Option[string] =
  if st.columnIsNull(i): none(string) else: some(st.columnText(i))

proc editsAt(st: Statement; at: int): EditsRow =
  ## The edits columns from column `at`: revision, changed_at, six counts,
  ## all_reversed, lists, extra.
  EditsRow(revision: st.columnInt(at), changedAt: st.columnInt(at + 1),
    killed: st.columnInt(at + 2), reversed: st.columnInt(at + 3),
    excluded: st.columnInt(at + 4), filtered: st.columnInt(at + 5),
    shifted: st.columnInt(at + 6), aux: st.columnInt(at + 7),
    allReversed: st.columnInt(at + 8) != 0, lists: st.columnText(at + 9),
    extra: st.columnText(at + 10))

proc contentAt(st: Statement): ContentRow =
  ## A row of `ContentColumns`, the confirmed flag, then `EditsColumns`.
  result = ContentRow(id: ContentId(st.columnInt(0)), size: st.columnInt(1),
    quick: unbits(st.columnInt(2)), traces: (if st.columnIsNull(4): 0 else: st.columnInt(4)),
    firstSeen: st.columnInt(5), lastSeen: st.columnInt(6),
    lastOpened: st.optInt(7), changedSeq: st.columnInt(8),
    confirmed: st.columnInt(9) != 0, marks: st.columnInt(28))
  if not st.columnIsNull(3):
    result.full = some(unbits(st.columnInt(3)))
  if not st.columnIsNull(10):
    result.edits = some(st.editsAt(10))
  if not (st.columnIsNull(21) and st.columnIsNull(22) and st.columnIsNull(23)):
    result.treat = some(TreatRow(kind: st.optText(21), grouping: st.optText(22),
      sub: st.optText(23), changedAt: st.columnInt(24), kindAt: st.columnInt(25),
      groupingAt: st.columnInt(26), subAt: st.columnInt(27)))

template reading(db: Database; body: untyped) =
  ## One snapshot for the reads of `body`.
  db.exec "BEGIN"
  try:
    body
  finally:
    db.rollbackQuietly()

proc apartOffers(st: Statement): seq[Offer] =
  while st.step():
    result.add Offer(kind: okApart, apartId: st.columnInt(0), name: st.columnText(1),
      size: st.columnInt(2),
      quick: (if st.columnIsNull(3): none(uint64) else: some(unbits(st.columnInt(3)))),
      modified: st.columnInt(4), madeAt: st.columnInt(5), why: st.columnText(6),
      lists: st.columnText(7))

proc lookup*(db: Database; items: openArray[LookupItem]; noMarks = false): seq[Lookup] =
  ## For each item (in order): the contents with its size and quick hash, each marked
  ## `confirmed` when a sighting of it has the stamp's modification time, with their
  ## edits, treat and pick count (zero for `noMarks`). Offers at the path include
  ## edit sets set apart there and other contents with edits seen there, excluding
  ## those already in `contents`.
  ## All items are read under one snapshot.
  result = newSeq[Lookup](items.len)
  let byStamp = db.prepareWithMarks(ContentByStampSql, noMarks)
  let apart = db.prepare(ApartAtPathSql)
  let atPath = db.prepareWithMarks(OffersAtPathSql, noMarks)
  db.reading:
    for i, item in items:
      byStamp.reset()
      byStamp.bindInt(1, item.stamp.size)
      byStamp.bindInt(2, bits(item.stamp.quick))
      byStamp.bindInt(3, item.stamp.modified)
      var known = initHashSet[int64]()
      while byStamp.step():
        let row = contentAt(byStamp)
        known.incl int64(row.id)
        result[i].contents.add row
      apart.reset()
      apart.bindText(1, item.path)
      result[i].offers.add apartOffers(apart)
      atPath.reset()
      atPath.bindText(1, item.path)
      while atPath.step():
        let id = atPath.columnInt(0)
        if id notin known:
          result[i].offers.add Offer(kind: okContent, contentId: ContentId(id),
            name: atPath.columnText(1), size: atPath.columnInt(2),
            quick: some(unbits(atPath.columnInt(3))), modified: atPath.columnInt(4),
            madeAt: atPath.columnInt(5), lists: atPath.columnText(6),
            traces: if atPath.columnIsNull(7): 0 else: atPath.columnInt(7),
            marks: atPath.columnInt(8))

proc confirmedOf*(l: Lookup): Option[ContentId] =
  ## The content a lookup confirms: some only when exactly one content has a sighting
  ## with the stamp's modification time.
  var found = 0
  for c in l.contents:
    if c.confirmed:
      inc found
      result = some(c.id)
  if found != 1:
    result = none(ContentId)

proc rows(db: Database; sql: string; a, b: int64; noMarks: bool): seq[ContentRow] =
  let st = db.prepareWithMarks(sql, noMarks)
  st.bindInt(1, a)
  if b >= 0:
    st.bindInt(2, b)
  while st.step():
    result.add contentAt(st)

proc currentSeq*(db: Database): int64 =
  ## The sequence number of the last write transaction (0 for none yet).
  let st = db.prepare("SELECT int FROM meta WHERE key = 'changeSeq'")
  if st.step():
    result = st.columnInt(0)

proc contentsChangedSince*(db: Database; since: int64; noMarks = false): seq[ContentRow] =
  ## The contents written after sequence number `since`, oldest change first.
  ## Pick counts are zero on an earlier database without the table (`noMarks`).
  db.rows(ChangedSinceSql, since, -1, noMarks)

type ChangedIds* = object
  ## What `changedIds` found.
  ids*: seq[ContentId] ## the changed contents, oldest change first, at most `limit`
  more*: bool          ## there are more than `limit`
  currentSeq*: int64   ## the change number of the last write transaction, in the same snapshot

proc changedIds*(db: Database; since: int64; limit: Natural): ChangedIds =
  ## The ids of the contents written after change number `since`, at most `limit`,
  ## with the current change number, all under one snapshot.
  db.reading:
    let st = db.prepare("SELECT id FROM content WHERE changed_seq > ?1 " &
      "ORDER BY changed_seq, id LIMIT ?2")
    st.bindInt(1, since)
    st.bindInt(2, int64(limit) + 1)
    while st.step():
      if result.ids.len < int(limit):
        result.ids.add ContentId(st.columnInt(0))
      else:
        result.more = true
    result.currentSeq = db.currentSeq

proc listContents*(db: Database; limit: Natural; offset: Natural = 0;
    noMarks = false): seq[ContentRow] =
  ## A page of contents with edits, treat and pick counts (zero for `noMarks`),
  ## the most recently seen first.
  db.rows(ListPageSql, int64(limit), int64(offset), noMarks)

proc contentsById*(db: Database; ids: openArray[ContentId]; noMarks = false): seq[ContentRow] =
  ## The contents with these ids, in the order given; one that does not exist is
  ## absent from the result. Pick counts are zero for `noMarks`.
  let st = db.prepareWithMarks("SELECT " & ContentColumns & "0" & EditsColumns & ContentFrom &
    "WHERE c.id = ?1", noMarks)
  for id in ids:
    st.reset()
    st.bindInt(1, int64(id))
    if st.step():
      result.add contentAt(st)

proc editsOf*(db: Database; id: ContentId): Option[EditsRow] =
  ## The edits row of a content, none when it has none.
  let st = db.prepare("SELECT revision, changed_at, killed, reversed, excluded, " &
    "filtered, shifted, aux, all_reversed, lists, extra FROM edits WHERE content_id = ?1")
  st.bindInt(1, int64(id))
  if st.step():
    result = some(st.editsAt(0))

proc sightingsOf*(db: Database; id: ContentId): seq[Sighting] =
  ## Where a content was seen, the latest first.
  let st = db.prepare("SELECT path, content_id, name, modified, seen_at FROM sighting " &
    "WHERE content_id = ?1 ORDER BY seen_at DESC, path")
  st.bindInt(1, int64(id))
  while st.step():
    result.add Sighting(path: st.columnText(0), contentId: ContentId(st.columnInt(1)),
      name: st.columnText(2), modified: st.columnInt(3), seenAt: st.columnInt(4))

proc pathUpper(prefix: string): string =
  ## The smallest string past every string that starts with `prefix`: the prefix with
  ## its last byte raised ("" when there is none: the prefix is empty or all 0xFF).
  result = prefix
  while result.len > 0 and result[^1] == '\xFF':
    result.setLen result.len - 1
  if result.len > 0:
    result[^1] = char(ord(result[^1]) + 1)

proc sightingsUnder*(db: Database; prefix: string): seq[Sighting] =
  ## The sightings whose path starts with `prefix` (a folder with its separator),
  ## in path order, by a range of the primary key.
  let upper = pathUpper(prefix)
  let st = db.prepare(if upper.len > 0: SightingsUnderSql else:
    "SELECT path, content_id, name, modified, seen_at FROM sighting " &
      "WHERE path >= ?1 ORDER BY path")
  st.bindText(1, prefix)
  if upper.len > 0:
    st.bindText(2, upper)
  while st.step():
    result.add Sighting(path: st.columnText(0), contentId: ContentId(st.columnInt(1)),
      name: st.columnText(2), modified: st.columnInt(3), seenAt: st.columnInt(4))

const JobTablePrefixes* = ["job_", "preplot_", "shot_"]
  ## the tables of the project's job (its sources, receivers, preplot, shots, grids and
  ## counts), whose rows `Counts.jobRows` adds up

proc pragmaInt(db: Database; name: string): int64 =
  let st = db.prepare("PRAGMA " & name)
  if st.step(): result = st.columnInt(0)

proc fileBytes*(db: Database): int64 =
  ## The size of the database file: its pages (what a checkpoint leaves on disk).
  db.pragmaInt("page_count") * db.pragmaInt("page_size")

proc counts*(db: Database; noMarks = false): Counts =
  ## Counts contents, files with edits, choices or pick marks, individual marks,
  ## sightings, set-apart edit sets and job rows. Includes total and free file sizes.
  ## Both pick counts are zero for `noMarks`. Runs on the store thread.
  proc one(db: Database; table: string): int64 =
    let st = db.prepare("SELECT count(*) FROM " & table)
    if st.step(): result = st.columnInt(0)
  result = Counts(contents: db.one("content"), withEdits: db.one("edits"),
    withTreat: db.one("treat WHERE kind IS NOT NULL OR grouping IS NOT NULL OR " &
      "sub IS NOT NULL"), sightings: db.one("sighting"), apart: db.one("apart"))
  let marks = db.prepareWithMarks("SELECT count(*), count(DISTINCT content_id) FROM pick_mark",
    noMarks)
  discard marks.step()
  result.marks = marks.columnInt(0)
  result.withMarks = marks.columnInt(1)
  var tables: seq[string] = @[]
  let names = db.prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
  while names.step():
    let name = names.columnText(0)
    if JobTablePrefixes.anyIt(name.startsWith(it)): tables.add name
  for t in tables:
    result.jobRows += db.one("\"" & t & "\"")
  result.bytes = db.fileBytes
  result.freeBytes = db.pragmaInt("freelist_count") * db.pragmaInt("page_size")

const NoPickMarks = "NOT EXISTS(SELECT 1 FROM pick_mark WHERE content_id = c.id)"

proc compactionPlan*(db: Database; seenBefore: int64;
    keep: openArray[ContentId]; noMarks = false): seq[ContentRow] =
  ## The contents last seen before `seenBefore` (Unix ns), and every bare content (no
  ## edits, treat or pick marks) whenever seen, except those in `keep` or held by a job:
  ## what removing old records would take, oldest first. Nothing is removed here.
  ## An earlier database without the pick table (`noMarks`) has no marks.
  var spared = initHashSet[int64]()
  for id in keep:
    spared.incl int64(id)
  let st = db.prepareWithMarks("SELECT " & ContentColumns & "0" & EditsColumns & ContentFrom &
    "WHERE (c.last_seen < ?1 OR (e.revision IS NULL AND " & NoPickMarks &
    " AND (t.content_id IS NULL OR " &
    "(t.kind IS NULL AND t.grouping IS NULL AND t.sub IS NULL)))) AND NOT EXISTS(" &
    "SELECT 1 FROM job_owner_file WHERE content_id = c.id) " &
    "ORDER BY c.last_seen, c.id", noMarks)
  st.bindInt(1, seenBefore)
  while st.step():
    let row = contentAt(st)
    if int64(row.id) notin spared:
      result.add row

# ------------------------------------------------------------- writing ---

proc exists(db: Database; id: ContentId): bool =
  let st = db.prepare("SELECT 1 FROM content WHERE id = ?1")
  st.bindInt(1, int64(id))
  st.step()

proc need(db: Database; ch: ChangeSeq) =
  ## A write proc runs inside the transaction `writing` opened, with its number.
  doAssert ch.n > 0 and db.inTransaction,
    "a write of the records database outside `writing`"

proc bumpSeq(db: Database): ChangeSeq =
  db.exec "UPDATE meta SET int = int + 1 WHERE key = 'changeSeq'"
  let st = db.prepare("SELECT int FROM meta WHERE key = 'changeSeq'")
  if not st.step():
    raise newException(StoreError, "the records database has no changeSeq")
  result = ChangeSeq(n: st.columnInt(0))

template writing*(db: Database; seqName, body: untyped) =
  ## A write transaction: `seqName` (a `ChangeSeq`) is this transaction's number, one
  ## more than the last. An exception rolls everything back, the number too.
  db.transaction:
    let seqName {.inject.} = bumpSeq(db)
    body

proc upsertContent*(db: Database; ch: ChangeSeq; size: int64; quick: uint64;
    full: Option[uint64]; traces: Natural; now: int64): ContentId =
  ## The content with exactly this size, quick hash and full hash (none: one not
  ## hashed yet), made if there is none. Its `last_seen` becomes `now`, and `traces`
  ## is kept when not 0. Use `setFull` to add the hash to one made without it.
  need(db, ch)
  let find = db.prepare("SELECT id FROM content WHERE size = ?1 AND quick = ?2 " &
    "AND full IS ?3")
  find.bindInt(1, size)
  find.bindInt(2, bits(quick))
  if full.isSome: find.bindInt(3, bits(full.get)) else: find.bindNull(3)
  if find.step():
    result = ContentId(find.columnInt(0))
    let up = db.prepare("UPDATE content SET last_seen = max(last_seen, ?2), " &
      "traces = CASE WHEN ?3 > 0 THEN ?3 ELSE traces END, changed_seq = ?4 WHERE id = ?1")
    up.bindInt(1, int64(result))
    up.bindInt(2, now)
    up.bindInt(3, int64(traces))
    up.bindInt(4, ch.n)
    discard up.step()
  else:
    let ins = db.prepare("INSERT INTO content(size, quick, full, traces, first_seen, " &
      "last_seen, changed_seq) VALUES(?1, ?2, ?3, nullif(?4, 0), ?5, ?5, ?6)")
    ins.bindInt(1, size)
    ins.bindInt(2, bits(quick))
    if full.isSome: ins.bindInt(3, bits(full.get)) else: ins.bindNull(3)
    ins.bindInt(4, int64(traces))
    ins.bindInt(5, now)
    ins.bindInt(6, ch.n)
    discard ins.step()
    result = ContentId(db.lastInsertRowId)

proc setFull*(db: Database; ch: ChangeSeq; id: ContentId; full: uint64): FullSet =
  ## Records the whole-file hash of a content. A hash already set is never replaced by
  ## a different one (`sfOtherHash`). When another content already has the same size,
  ## quick hash and full hash, nothing changes and that content is returned in
  ## `other` (`sfDuplicate`): the two are one file's content, and the caller merges.
  need(db, ch)
  let st = db.prepare("UPDATE content SET full = ?2, changed_seq = ?3 " &
    "WHERE id = ?1 AND (full IS NULL OR full = ?2)")
  st.bindInt(1, int64(id))
  st.bindInt(2, bits(full))
  st.bindInt(3, ch.n)
  try:
    discard st.step()
    if db.changes > 0:
      result = FullSet(outcome: sfSet)
    else:
      let there = db.prepare("SELECT 1 FROM content WHERE id = ?1")
      there.bindInt(1, int64(id))
      result = FullSet(outcome: if there.step(): sfOtherHash else: sfGone)
  except StoreError as e:
    if e.code != StoreConstraint:
      raise
    let other = db.prepare("SELECT o.id FROM content o, content c WHERE c.id = ?1 " &
      "AND o.size = c.size AND o.quick = c.quick AND o.full = ?2")
    other.bindInt(1, int64(id))
    other.bindInt(2, bits(full))
    if other.step():
      result = FullSet(outcome: sfDuplicate, other: some(ContentId(other.columnInt(0))))
    else:
      raise

proc upsertSighting*(db: Database; ch: ChangeSeq; id: ContentId; path, name: string;
    modified, now: int64): bool =
  ## Records that the content was seen at `path` with that modification time (the
  ## row for the path and content is replaced), and that the content was seen `now`.
  ## False when the content does not exist (removed meanwhile): nothing is written.
  need(db, ch)
  if not db.exists(id):
    return false
  let st = db.prepare("INSERT INTO sighting(path, content_id, name, modified, seen_at) " &
    "VALUES(?1, ?2, ?3, ?4, ?5) ON CONFLICT(path, content_id) DO UPDATE SET " &
    "name = excluded.name, modified = excluded.modified, seen_at = excluded.seen_at")
  st.bindText(1, path)
  st.bindInt(2, int64(id))
  st.bindText(3, name)
  st.bindInt(4, modified)
  st.bindInt(5, now)
  discard st.step()
  let up = db.prepare("UPDATE content SET last_seen = max(last_seen, ?2), " &
    "changed_seq = ?3 WHERE id = ?1")
  up.bindInt(1, int64(id))
  up.bindInt(2, now)
  up.bindInt(3, ch.n)
  discard up.step()
  result = true

proc touch*(db: Database; ch: ChangeSeq; ids: openArray[ContentId]; now: int64;
    opened = false) =
  ## Sets `last_seen` (and `last_opened` when `opened`) to `now` for each content.
  ## It is not a change: `changed_seq` stays.
  need(db, ch)
  let st = db.prepare("UPDATE content SET last_seen = max(last_seen, ?2), " &
    "last_opened = CASE WHEN ?3 THEN max(coalesce(last_opened, 0), ?2) ELSE " &
    "last_opened END WHERE id = ?1")
  for id in ids:
    st.reset()
    st.bindInt(1, int64(id))
    st.bindInt(2, now)
    st.bindInt(3, if opened: 1 else: 0)
    discard st.step()

proc writeEdits*(db: Database; ch: ChangeSeq; id: ContentId; expected: int64;
    row: EditsRow): EditsWrite =
  ## Writes the edits of a content if the stored revision is `expected` (0: there is
  ## no row yet). On success the revision becomes `expected + 1` and is returned. On
  ## a conflict (another program wrote first) nothing changes and the stored row is
  ## returned, never an exception. A content that does not exist is `ewGone`, for
  ## `expected` 0 and above alike.
  need(db, ch)
  if not db.exists(id):
    return EditsWrite(outcome: ewGone)
  var changed = false
  if expected == 0:
    let st = db.prepare("INSERT INTO edits(content_id, revision, changed_at, killed, " &
      "reversed, excluded, filtered, shifted, aux, all_reversed, lists, extra) " &
      "VALUES(?1, 1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11) " &
      "ON CONFLICT(content_id) DO NOTHING")
    st.bindInt(1, int64(id))
    st.bindInt(2, row.changedAt)
    st.bindInt(3, row.killed)
    st.bindInt(4, row.reversed)
    st.bindInt(5, row.excluded)
    st.bindInt(6, row.filtered)
    st.bindInt(7, row.shifted)
    st.bindInt(8, row.aux)
    st.bindInt(9, if row.allReversed: 1 else: 0)
    st.bindText(10, row.lists)
    if row.extra.len > 0: st.bindText(11, row.extra) else: st.bindNull(11)
    discard st.step()
    changed = db.changes > 0
  else:
    let st = db.prepare("UPDATE edits SET revision = revision + 1, changed_at = ?3, " &
      "killed = ?4, reversed = ?5, excluded = ?6, filtered = ?7, shifted = ?8, " &
      "aux = ?9, all_reversed = ?10, lists = ?11, extra = ?12 " &
      "WHERE content_id = ?1 AND revision = ?2")
    st.bindInt(1, int64(id))
    st.bindInt(2, expected)
    st.bindInt(3, row.changedAt)
    st.bindInt(4, row.killed)
    st.bindInt(5, row.reversed)
    st.bindInt(6, row.excluded)
    st.bindInt(7, row.filtered)
    st.bindInt(8, row.shifted)
    st.bindInt(9, row.aux)
    st.bindInt(10, if row.allReversed: 1 else: 0)
    st.bindText(11, row.lists)
    if row.extra.len > 0: st.bindText(12, row.extra) else: st.bindNull(12)
    discard st.step()
    changed = db.changes > 0
  if changed:
    result = EditsWrite(outcome: ewWritten, revision: expected + 1)
    let up = db.prepare("UPDATE content SET changed_seq = ?2 WHERE id = ?1")
    up.bindInt(1, int64(id))
    up.bindInt(2, ch.n)
    discard up.step()
  else:
    result = EditsWrite(outcome: ewConflict, stored: db.editsOf(id))

proc deleteEdits*(db: Database; ch: ChangeSeq; id: ContentId) =
  ## Removes the edits row of a content. The content stays, even when it is left
  ## with no edits, treat or pick marks (`removeBare` and `compactionPlan` take those).
  need(db, ch)
  let st = db.prepare("DELETE FROM edits WHERE content_id = ?1")
  st.bindInt(1, int64(id))
  discard st.step()
  if db.changes > 0:
    let up = db.prepare("UPDATE content SET changed_seq = ?2 WHERE id = ?1")
    up.bindInt(1, int64(id))
    up.bindInt(2, ch.n)
    discard up.step()

proc setTreatPart*(db: Database; ch: ChangeSeq; id: ContentId; part: TreatPart;
    value: Option[string]; now: int64): bool =
  ## Sets one part of the treat row (none: automatic) and that part's time, making the
  ## row if need be. The row is never removed: one whose parts are all automatic stays
  ## as the record that the user cleared them (`setTreatPartIfOlder` reads the times).
  ## False when the content does not exist (removed meanwhile): nothing is written.
  need(db, ch)
  if not db.exists(id):
    return false
  let make = db.prepare("INSERT INTO treat(content_id, changed_at) VALUES(?1, ?2) " &
    "ON CONFLICT(content_id) DO NOTHING")
  make.bindInt(1, int64(id))
  make.bindInt(2, now)
  discard make.step()
  # the column name comes from a constant, never from the caller
  let st = db.prepare("UPDATE treat SET " & TreatColumns[part] & " = ?2, " &
    TreatColumns[part] & "_at = ?3, changed_at = max(changed_at, ?3) WHERE content_id = ?1")
  st.bindInt(1, int64(id))
  if value.isSome: st.bindText(2, value.get) else: st.bindNull(2)
  st.bindInt(3, now)
  discard st.step()
  let up = db.prepare("UPDATE content SET changed_seq = ?2 WHERE id = ?1")
  up.bindInt(1, int64(id))
  up.bindInt(2, ch.n)
  discard up.step()
  result = true

proc setTreatPartIfOlder*(db: Database; ch: ChangeSeq; id: ContentId; part: TreatPart;
    value: Option[string]; now: int64): bool =
  ## `setTreatPart`, but only when THAT PART was last set or cleared before `now` (no
  ## row counts as time 0): a newer choice of the user, a clearing too, is never
  ## overwritten by an older one (a bulk write handed in before it), and a change to
  ## another part does not stop it. At an equal time the stored value stays. False
  ## when nothing was written (the content is gone, or the stored time is `now` or later).
  need(db, ch)
  let st = db.prepare("SELECT " & TreatColumns[part] & "_at FROM treat WHERE content_id = ?1")
  st.bindInt(1, int64(id))
  if st.step() and st.columnInt(0) >= now:
    return false
  result = db.setTreatPart(ch, id, part, value, now)

proc upsertSightingIfNewer*(db: Database; ch: ChangeSeq; id: ContentId; path, name: string;
    modified, now: int64): bool =
  ## `upsertSighting`, but a sighting already stored with a `seen_at` as late as `now`
  ## or later stays as it is: only a strictly newer one replaces it. False when nothing
  ## was written (no such content, or the stored sighting is as new or newer).
  need(db, ch)
  if not db.exists(id):
    return false
  let st = db.prepare("INSERT INTO sighting(path, content_id, name, modified, seen_at) " &
    "VALUES(?1, ?2, ?3, ?4, ?5) ON CONFLICT(path, content_id) DO UPDATE SET " &
    "name = excluded.name, modified = excluded.modified, seen_at = excluded.seen_at " &
    "WHERE excluded.seen_at > sighting.seen_at")
  st.bindText(1, path)
  st.bindInt(2, int64(id))
  st.bindText(3, name)
  st.bindInt(4, modified)
  st.bindInt(5, now)
  discard st.step()
  let written = db.changes > 0
  let up = db.prepare("UPDATE content SET last_seen = max(last_seen, ?2), " &
    "changed_seq = CASE WHEN ?4 THEN ?3 ELSE changed_seq END WHERE id = ?1")
  up.bindInt(1, int64(id))
  up.bindInt(2, now)
  up.bindInt(3, ch.n)
  up.bindInt(4, if written: 1 else: 0)
  discard up.step()
  result = written

proc addApart*(db: Database; ch: ChangeSeq; path, name: string; size: int64;
    quick: Option[uint64]; modified, madeAt: int64; why, lists: string): int64 =
  ## Sets an edit set aside (`why`: 'pending' or 'unconfirmed'); its row id.
  need(db, ch)
  let st = db.prepare("INSERT INTO apart(path, name, size, quick, modified, made_at, " &
    "why, lists) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)")
  st.bindText(1, path)
  st.bindText(2, name)
  st.bindInt(3, size)
  if quick.isSome: st.bindInt(4, bits(quick.get)) else: st.bindNull(4)
  st.bindInt(5, modified)
  st.bindInt(6, madeAt)
  st.bindText(7, why)
  st.bindText(8, lists)
  discard st.step()
  result = db.lastInsertRowId

proc removeApart*(db: Database; ch: ChangeSeq; id: int64) =
  ## Forgets one set-aside edit set.
  need(db, ch)
  let st = db.prepare("DELETE FROM apart WHERE id = ?1")
  st.bindInt(1, id)
  discard st.step()

proc dropContents(db: Database; ids: openArray[ContentId]): int64 =
  let links = db.prepare("DELETE FROM job_owner_file WHERE content_id = ?1")
  let st = db.prepare("DELETE FROM content WHERE id = ?1")
  for id in ids:
    links.reset()
    links.bindInt(1, int64(id))
    discard links.step()
    st.reset()
    st.bindInt(1, int64(id))
    discard st.step()
    result += db.changes

proc removeContents*(db: Database; ch: ChangeSeq; ids: openArray[ContentId]): int64 =
  ## Removes the contents, with their sightings, edits, treat, pick marks and owner-file links,
  ## and returns the number removed.
  need(db, ch)
  db.dropContents(ids)

proc compact*(db: Database; ch: ChangeSeq; planned: openArray[ContentId]; seenBefore: int64;
    keep: openArray[ContentId]): int64 =
  ## Removes the contents of `planned` (a plan the user was shown) that
  ## `compactionPlan(seenBefore, keep)` still holds. A mark made at or after the cutoff
  ## advances the last sighting past the age test. The caller includes open and edited
  ## files to spare in `keep`. Returns the number removed.
  need(db, ch)
  var still = initHashSet[int64]()
  for r in db.compactionPlan(seenBefore, keep):
    still.incl int64(r.id)
  var going: seq[ContentId] = @[]
  for id in planned:
    if int64(id) in still: going.add id
  db.dropContents(going)

proc removeBare*(db: Database; ch: ChangeSeq; keep: openArray[ContentId]): int64 =
  ## Removes contents with no edits, treat or pick marks (with their sightings), whenever
  ## last seen, except those in `keep` or held by a job. Returns the number removed.
  need(db, ch)
  var spared = initHashSet[int64]()
  for id in keep:
    spared.incl int64(id)
  var bare: seq[ContentId]
  let st = db.prepare("SELECT c.id FROM content c WHERE NOT EXISTS(SELECT 1 FROM " &
    "edits WHERE content_id = c.id) AND NOT EXISTS(SELECT 1 FROM treat " &
    "WHERE content_id = c.id AND (kind IS NOT NULL OR grouping IS NOT NULL OR " &
    "sub IS NOT NULL)) AND " & NoPickMarks &
    " AND NOT EXISTS(SELECT 1 FROM job_owner_file WHERE " &
    "content_id = c.id)")
  while st.step():
    if st.columnInt(0) notin spared:
      bare.add ContentId(st.columnInt(0))
  result = db.removeContents(ch, bare)

proc makeContentAt*(db: Database; ch: ChangeSeq; size: int64; quick: uint64;
    full: Option[uint64]; traces: Natural; now: int64; path, name: string;
    modified: int64): ContentId =
  ## The content of the file at `path`, seen there now with modification time `modified`:
  ## with its full hash, the one of that hash (`upsertContent`); without it, only a content
  ## with no hash already seen at this very path and time (the same file looked at again),
  ## else a new one: two files of one size and ends are never taken for one content by those
  ## alone (their hashes join them later, `joinContents`). The sighting is recorded either way.
  need(db, ch)
  var found = false
  if full.isNone:
    let st = db.prepare("SELECT c.id FROM content c JOIN sighting s ON s.content_id = c.id " &
      "WHERE c.size = ?1 AND c.quick = ?2 AND c.full IS NULL AND s.path = ?3 AND " &
      "s.modified = ?4 ORDER BY c.id LIMIT 1")
    st.bindInt(1, size)
    st.bindInt(2, bits(quick))
    st.bindText(3, path)
    st.bindInt(4, modified)
    if st.step():
      result = ContentId(st.columnInt(0))
      found = true
  if not found and full.isSome:
    result = db.upsertContent(ch, size, quick, full, traces, now)
  elif not found:
    let ins = db.prepare("INSERT INTO content(size, quick, full, traces, first_seen, " &
      "last_seen, changed_seq) VALUES(?1, ?2, NULL, nullif(?3, 0), ?4, ?4, ?5)")
    ins.bindInt(1, size)
    ins.bindInt(2, bits(quick))
    ins.bindInt(3, int64(traces))
    ins.bindInt(4, now)
    ins.bindInt(5, ch.n)
    discard ins.step()
    result = ContentId(db.lastInsertRowId)
  discard db.upsertSighting(ch, result, path, name, modified, now)

# ------------------------------------------------------ edits as a row ---

proc toEditsRow*(ed: EditLists; changedAt: int64): EditsRow =
  ## `ed` as a row to write: its counts and `editPartsText`.
  EditsRow(changedAt: changedAt, killed: ed.lists[teKilled].len,
    reversed: ed.lists[teReversed].len, excluded: ed.lists[teExcluded].len,
    filtered: ed.filters.len, shifted: ed.shifts.len, aux: ed.auxMarks.len,
    allReversed: ed.allReversed, lists: editPartsText(ed))

proc readLists*(text: string; problems: var seq[string]; upTo: int;
    outside: var int): EditLists =
  ## The edits of a row's `lists` (`readEditParts`); text that is not NIF, or holds no
  ## `editParts` node (another program's, a later version's), is a problem, never an
  ## exception: a row comes from another program and is read on the UI thread.
  try:
    result = readEditParts(text, problems, upTo, outside)
  except NifError as e:
    problems.add e.msg

proc toEditLists*(row: EditsRow; problems: var seq[string]; upTo: int;
    outside: var int): EditLists =
  ## The edits a row holds (`readLists`).
  readLists(row.lists, problems, upTo, outside)

type JoinOutcome* = object
  ## What `joinContents` came to.
  done*: bool              ## false: one of the two is gone, nothing changed
  edits*: Option[EditsRow] ## the kept content's edits row afterwards
  differed*: bool          ## the two had different edits

proc joinContents*(db: Database; ch: ChangeSeq; dup, keep: ContentId; now: int64;
    problems: var seq[string]): JoinOutcome =
  ## Makes `dup` part of `keep` (two rows found to be one content: the same full hash): their
  ## edits merged (`merged` from none: each one's edits kept), each treat part the newer of
  ## the two, `dup`'s sightings and pick marks moved to `keep`, and `dup` removed.
  ## The later mark wins per trace and source, with ties going to `keep`. Unreadable lists
  ## leave both rows as they are (`problems` says why).
  need(db, ch)
  if not (db.exists(dup) and db.exists(keep)):
    return
  let a = db.editsOf(dup)
  let b = db.editsOf(keep)
  if a.isSome:
    var outside = 0
    let before = problems.len
    let la = readLists(a.get.lists, problems, high(int), outside)
    let lb = if b.isSome: readLists(b.get.lists, problems, high(int), outside)
             else: EditLists()
    if problems.len > before:
      return
    let joined = merged(EditLists(), lb, la)
    result.differed = joined != lb
    if result.differed or b.isNone:
      var row = toEditsRow(joined, now)
      row.extra = if b.isSome: b.get.extra else: a.get.extra
      let expected = if b.isSome: b.get.revision else: 0'i64
      discard db.writeEdits(ch, keep, expected, row)
  for part in TreatPart:
    let col = TreatColumns[part]
    let st = db.prepare("SELECT d." & col & ", d." & col & "_at FROM treat d WHERE " &
      "d.content_id = ?1 AND d." & col & "_at > coalesce((SELECT k." & col & "_at FROM " &
      "treat k WHERE k.content_id = ?2), -1)")
    st.bindInt(1, int64(dup))
    st.bindInt(2, int64(keep))
    if st.step():
      let value = if st.columnIsNull(0): none(string) else: some(st.columnText(0))
      discard db.setTreatPart(ch, keep, part, value, st.columnInt(1))
  let mv = db.prepare("INSERT INTO sighting(path, content_id, name, modified, seen_at) " &
    "SELECT path, ?2, name, modified, seen_at FROM sighting WHERE content_id = ?1 " &
    "ON CONFLICT(path, content_id) DO UPDATE SET name = excluded.name, " &
    "modified = excluded.modified, seen_at = excluded.seen_at " &
    "WHERE excluded.seen_at > sighting.seen_at")
  mv.bindInt(1, int64(dup))
  mv.bindInt(2, int64(keep))
  discard mv.step()
  let relink = db.prepare("INSERT OR IGNORE INTO job_owner_file(side, owner_id, " &
    "content_id, contribution_rev) SELECT side, owner_id, ?2, contribution_rev FROM " &
    "job_owner_file WHERE content_id = ?1")
  relink.bindInt(1, int64(dup))
  relink.bindInt(2, int64(keep))
  discard relink.step()
  for table in ["job_source", "job_receiver", "job_applied"]:
    let moved = db.prepare("UPDATE " & table & " SET content_id = ?2 WHERE content_id = ?1")
    moved.bindInt(1, int64(dup))
    moved.bindInt(2, int64(keep))
    discard moved.step()
  let marks = db.prepare("""UPDATE OR REPLACE pick_mark AS d SET content_id=?2
    WHERE d.content_id=?1 AND NOT EXISTS (
      SELECT 1 FROM pick_mark k WHERE k.content_id=?2 AND k.trace=d.trace
        AND k.source=d.source AND k.made_at>=d.made_at)""")
  marks.bindInt(1, int64(dup))
  marks.bindInt(2, int64(keep))
  discard marks.step()
  discard db.removeContents(ch, [dup])
  result.done = true
  result.edits = db.editsOf(keep)

# ------------------------------------------------------ treat as a row ---

func partValue*(t: TreatAs; part: TreatPart): Option[string] =
  ## One part of `t` as the treat row keeps it (none: automatic).
  case part
  of tpKind:
    if t.kind.isSome: some(kindName(t.kind.get)) else: none(string)
  of tpGrouping:
    if t.grouping.isSome: some(groupingName(t.grouping.get)) else: none(string)
  of tpSubSort:
    if t.subSort.isSome: some(subSortName(t.subSort.get)) else: none(string)

func toTreatAs*(row: TreatRow): TreatAs =
  ## What a treat row says the content is treated as; a word this version does not know
  ## (a later version's) is automatic.
  if row.kind.isSome:
    var k: RecordingKind
    if parseKindName(row.kind.get, k): result.kind = some(k)
  if row.grouping.isSome:
    var g: TraceGrouping
    if parseGroupingName(row.grouping.get, g): result.grouping = some(g)
  if row.sub.isSome:
    var s: TraceSubSort
    if parseSubSortName(row.sub.get, s): result.subSort = some(s)

func treatOf*(row: ContentRow): TreatAs =
  ## What a content is treated as (all automatic when it has no treat row).
  if row.treat.isSome: toTreatAs(row.treat.get) else: TreatAs()

func keepsSomething*(row: ContentRow): bool =
  ## Whether File memory lists this content for its edits, choice or pick marks.
  (row.edits.isSome and row.edits.get.lists.len > 0) or row.treatOf.isSet or row.marks > 0

# ------------------------------------------------------------- times ---

func nsOf*(t: Time): int64 =
  ## A time as the database keeps it: Unix nanoseconds.
  t.toUnix * 1_000_000_000 + t.nanosecond

func timeOfNs*(ns: int64): Time =
  ## A time the database keeps, as a `Time`.
  initTime(floorDiv(ns, 1_000_000_000), int(floorMod(ns, 1_000_000_000)))

func stampOf*(id: FileIdentity; modified: Time): Stamp =
  ## The stamp of a file of quick identity `id` modified at `modified`.
  Stamp(size: id.size, quick: id.quick, modified: nsOf(modified))

# ------------------------------------------------------------- keys ---

type RecordKeyKind* = enum
  kcContent ## a content: "c" and its id
  kcApart   ## a row set apart: "a" and its id

func recordKey*(id: ContentId): string =
  ## How a content is named to the user's commands (Forget) and the lists.
  "c" & $int64(id)

func apartKey*(id: int64): string =
  ## How an edit set set apart is named (`recordKey`).
  "a" & $id

func parseRecordKey*(s: string; kind: var RecordKeyKind; id: var int64): bool =
  ## Whether `s` is a key `recordKey` or `apartKey` gives, and which.
  if s.len < 2 or s[0] notin {'c', 'a'}:
    return false
  var n = 0'i64
  for i in 1..<s.len:
    if s[i] notin {'0'..'9'} or n > (high(int64) - 9) div 10:
      return false
    n = n * 10 + int64(ord(s[i]) - ord('0'))
  if n <= 0 or (s.len > 2 and s[1] == '0'):
    return false
  kind = if s[0] == 'c': kcContent else: kcApart
  id = n
  true

# ----------------------------------------------------------- travel meta ---

type
  TravelKey* = enum
    ## One value per `meta` row `TravelMeta` holds.
    tmProjectId, tmCopyId, tmGeneration, tmWrittenAt, tmWrittenBy, tmSourceSeq,
    tmBaseCopyId, tmBaseGeneration, tmBaseStamp, tmWrittenSeq, tmPendingCopyId,
    tmPendingSeq, tmProjectFolder, tmProjectName, tmLastOpenedAt

  TravelMeta* = object
    ## The `meta` rows that say which project a records database belongs to and where
    ## it stands against its copy in the project folder. A row that is absent reads as
    ## its zero value ("" or 0), which is "no meta": a database with none of the rows
    ## reads as `TravelMeta()`. A row that is present but unreadable also reads as zero
    ## and is named in `unreadable` (see `readTravelMeta`); `writeTravelMeta` ignores it.
    projectId*: string ## the project's id (32 lowercase hex), or ""
    copyId*: string ## a folder copy's own id (32 hex), or ""
    generation*: int64 ## a folder copy's write-back count in its line; 0: none
    writtenAt*: int64 ## a folder copy: Unix nanoseconds
    writtenBy*: string ## a folder copy: host and user words
    sourceSeq*: int64 ## a folder copy: the working database's `changeSeq` it was made at
    baseCopyId*: string ## the working database: the folder copy it last wrote or took
    baseGeneration*: int64 ## that copy's generation
    baseStamp*: string ## that copy's size and modification time, as text
    writtenSeq*: int64 ## the working database: its `changeSeq` when that copy was made
    pendingCopyId*: string ## a copy handed for writing, not yet confirmed
    pendingSeq*: int64 ## the `changeSeq` that copy was made at
    projectFolder*: string ## the folder last opened, for the orphan list
    projectName*: string ## the project's name, for the orphan list
    lastOpenedAt*: int64 ## Unix nanoseconds
    unreadable*: set[TravelKey] ## rows present but unreadable; empty from a clean read

const
  MetaTextMax = 4096   ## the longest text a meta row may hold
  MetaLabelMax = 65536 ## the longest project folder or name, stored as given
  CopyIdLen = 32       ## an id: 32 lowercase hex digits

func isHexId(s: string): bool =
  if s.len != CopyIdLen:
    return false
  for c in s:
    if c notin {'0'..'9', 'a'..'f'}:
      return false
  true

func isMetaWord(s: string): bool =
  ## Short text without control characters (a newline would break a listing).
  if s.len > MetaTextMax:
    return false
  for c in s:
    if c < ' ' or c == '\x7f':
      return false
  true

func okId(s: string): bool = s.len == 0 or s.isHexId

func okLabel(s: string): bool = s.len <= MetaLabelMax

proc readTravelMeta*(db: Database): TravelMeta =
  ## The travel rows of `meta`. It never raises and a bad row never changes the other
  ## fields. A row that is absent reads as that field's zero value: "not recorded".
  ## A row that is present but unreadable (a number where text belongs or the reverse,
  ## a row holding both a number and a text, NULL, a negative number, an id that is not 32 lowercase hex digits, a text over
  ## 4096 bytes or with a control character, a project folder or name over 65536
  ## bytes) also reads as zero and is named in `unreadable`. A caller treats a working
  ## database with any unreadable row as one to set aside, and a folder copy with one
  ## as damaged.
  let st = db.prepare("SELECT key, int, text FROM meta")
  while st.step():
    let isInt = st.columnKind(1) == ckInt
    let isText = st.columnKind(2) == ckText
    let num = if isInt: st.columnInt(1) else: -1'i64
    let txt = if isText: st.columnText(2) else: ""
    template number(key: TravelKey; field: untyped) =
      if num >= 0 and not isText: result.field = num else: result.unreadable.incl key
    template ident(key: TravelKey; field: untyped) =
      if isText and not isInt and txt.okId: result.field = txt else: result.unreadable.incl key
    template word(key: TravelKey; field: untyped) =
      if isText and not isInt and txt.isMetaWord: result.field = txt else: result.unreadable.incl key
    template label(key: TravelKey; field: untyped) =
      if isText and not isInt and txt.okLabel: result.field = txt else: result.unreadable.incl key
    case st.columnText(0)
    of "projectId": ident(tmProjectId, projectId)
    of "copyId": ident(tmCopyId, copyId)
    of "generation": number(tmGeneration, generation)
    of "writtenAt": number(tmWrittenAt, writtenAt)
    of "writtenBy": word(tmWrittenBy, writtenBy)
    of "sourceSeq": number(tmSourceSeq, sourceSeq)
    of "baseCopyId": ident(tmBaseCopyId, baseCopyId)
    of "baseGeneration": number(tmBaseGeneration, baseGeneration)
    of "baseStamp": word(tmBaseStamp, baseStamp)
    of "writtenSeq": number(tmWrittenSeq, writtenSeq)
    of "pendingCopyId": ident(tmPendingCopyId, pendingCopyId)
    of "pendingSeq": number(tmPendingSeq, pendingSeq)
    of "projectFolder": label(tmProjectFolder, projectFolder)
    of "projectName": label(tmProjectName, projectName)
    of "lastOpenedAt": number(tmLastOpenedAt, lastOpenedAt)
    else: discard

proc setMeta(db: Database; key: string; n: int64; text: string; isNum: bool) =
  let st = db.prepare("INSERT INTO meta(key, int, text) VALUES(?1, ?2, ?3) " &
    "ON CONFLICT(key) DO UPDATE SET int = excluded.int, text = excluded.text")
  st.bindText(1, key)
  if isNum: st.bindInt(2, n) else: st.bindNull(2)
  if isNum: st.bindNull(3) else: st.bindText(3, text)
  discard st.step()

proc writeTravelMeta*(db: Database; m: TravelMeta) =
  ## Writes every travel row, all or none (inside the caller's transaction when one is
  ## open, else in one of its own). It does NOT bump `changeSeq`: a meta write is not
  ## an edit, and `unreadable` is not written. Raises `StoreError`, writing nothing,
  ## and naming the field, for an id that is not "" or 32 lowercase hex digits, a
  ## `writtenBy` or `baseStamp` over 4096 bytes or with a control character, a
  ## `projectFolder` or `projectName` over 65536 bytes (any other text is stored as
  ## given), or a negative number.
  ##
  ## A read with unreadable rows is refused: a read-modify-write must not turn a
  ## damaged row into a clean zero (`m.unreadable` must be empty; a caller that means to
  ## overwrite clears the set itself).
  ##
  ## A caller that wraps it in its own transaction uses `transaction`, never `writing`:
  ## `writing` bumps `changeSeq`, so the copy would read as ahead for ever. The
  ## `StoreError` must propagate out of that transaction: catching it inside and
  ## committing keeps a part of the rows.
  if m.unreadable != {}:
    var names: seq[string]
    for k in m.unreadable:
      names.add $k
    raise newException(StoreError,
      "the meta read had unreadable rows: " & names.join(", "))
  for (name, id) in {"projectId": m.projectId, "copyId": m.copyId,
      "baseCopyId": m.baseCopyId, "pendingCopyId": m.pendingCopyId}:
    if not id.okId:
      raise newException(StoreError, name & " must be 32 lowercase hex digits")
  for (name, w) in {"writtenBy": m.writtenBy, "baseStamp": m.baseStamp}:
    if not w.isMetaWord:
      raise newException(StoreError,
        name & " is over " & $MetaTextMax & " bytes or holds a control character")
  for (name, w) in {"projectFolder": m.projectFolder, "projectName": m.projectName}:
    if not w.okLabel:
      raise newException(StoreError, name & " is over " & $MetaLabelMax & " bytes")
  for (name, n) in {"generation": m.generation, "writtenAt": m.writtenAt,
      "sourceSeq": m.sourceSeq, "baseGeneration": m.baseGeneration,
      "writtenSeq": m.writtenSeq, "pendingSeq": m.pendingSeq,
      "lastOpenedAt": m.lastOpenedAt}:
    if n < 0:
      raise newException(StoreError, name & " is negative")
  proc all(db: Database) =
    db.setMeta("projectId", 0, m.projectId, false)
    db.setMeta("copyId", 0, m.copyId, false)
    db.setMeta("generation", m.generation, "", true)
    db.setMeta("writtenAt", m.writtenAt, "", true)
    db.setMeta("writtenBy", 0, m.writtenBy, false)
    db.setMeta("sourceSeq", m.sourceSeq, "", true)
    db.setMeta("baseCopyId", 0, m.baseCopyId, false)
    db.setMeta("baseGeneration", m.baseGeneration, "", true)
    db.setMeta("baseStamp", 0, m.baseStamp, false)
    db.setMeta("writtenSeq", m.writtenSeq, "", true)
    db.setMeta("pendingCopyId", 0, m.pendingCopyId, false)
    db.setMeta("pendingSeq", m.pendingSeq, "", true)
    db.setMeta("projectFolder", 0, m.projectFolder, false)
    db.setMeta("projectName", 0, m.projectName, false)
    db.setMeta("lastOpenedAt", m.lastOpenedAt, "", true)
  if db.inTransaction:
    db.all
  else:
    db.transaction:
      db.all

type OpenStamp* = object
  ## What a project's working database records of the project each time it is opened: the
  ## rows `projectFolder`, `projectName` and `lastOpenedAt` of `TravelMeta`, which the list
  ## of this computer's project databases reads. An empty `folder` stamps nothing.
  folder*: string ## the project folder, as it was opened
  name*: string ## the project's name
  at*: int64 ## Unix nanoseconds

proc stampOpened*(db: Database; stamp: OpenStamp) =
  ## Writes `stamp` into the three rows it holds, in one transaction that bumps no
  ## `changeSeq` (a meta write is not an edit), leaving every other row as it is. Raises
  ## `StoreError`, writing nothing, for a folder or name over 65536 bytes or a negative time.
  for (name, w) in {"projectFolder": stamp.folder, "projectName": stamp.name}:
    if not w.okLabel:
      raise newException(StoreError, name & " is over " & $MetaLabelMax & " bytes")
  if stamp.at < 0:
    raise newException(StoreError, "lastOpenedAt is negative")
  db.transaction:
    db.setMeta("projectFolder", 0, stamp.folder, false)
    db.setMeta("projectName", 0, stamp.name, false)
    db.setMeta("lastOpenedAt", stamp.at, "", true)

proc aheadOf*(db: Database): bool =
  ## Whether edits were written since the last copy was recorded: `changeSeq`
  ## is above `writtenSeq` (0 when never recorded), or the `writtenSeq` row is unreadable.
  let m = db.readTravelMeta
  tmWrittenSeq in m.unreadable or db.currentSeq > m.writtenSeq

type AsideNote* = object
  ## Why and when a working database was set aside; both zero for one that was not.
  at*: int64   ## Unix nanoseconds
  why*: string ## in words, at most 4096 bytes without control characters
  told*: bool  ## the user was told of this file (`markAsideTold`)

proc writeAsideNote*(db: Database; note: AsideNote) =
  ## Records `note` in the `meta` rows `asideAt` and `asideWhy`, without bumping `changeSeq`
  ## (inside the caller's transaction when one is open, else in one of its own). The words are
  ## cut to what a meta word may hold and lose their control characters.
  var why = ""
  for c in note.why:
    if why.len < MetaTextMax and c >= ' ' and c != '\x7f':
      why.add c
  proc both(db: Database) =
    db.setMeta("asideAt", max(note.at, 0), "", true)
    db.setMeta("asideWhy", 0, why, false)
  if db.inTransaction:
    db.both
  else:
    db.transaction:
      db.both

proc readAsideNote*(db: Database): AsideNote =
  ## The note `writeAsideNote` made; zeros when there is none or a row cannot be read.
  let st = db.prepare("SELECT key, int, text FROM meta WHERE key IN " &
    "('asideAt', 'asideWhy', 'asideTold')")
  while st.step():
    if st.columnText(0) == "asideTold":
      result.told = st.columnKind(1) == ckInt and st.columnInt(1) == 1
    elif st.columnText(0) == "asideAt" and st.columnKind(1) == ckInt:
      result.at = max(st.columnInt(1), 0)
    elif st.columnText(0) == "asideWhy" and st.columnKind(2) == ckText:
      result.why = st.columnText(2)

proc markAsideTold*(db: Database) =
  ## Records that the user was told of this set-aside database (the `asideTold` row), in one
  ## transaction that bumps no `changeSeq`.
  db.transaction:
    db.setMeta("asideTold", 1, "", true)
