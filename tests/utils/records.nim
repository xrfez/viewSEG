## Helpers for the tests of what is remembered about files: the records database a run keeps
## (`rememberFilesIn`: `<config>/records/records.vsdb`), read by the test through a
## connection of its own (read-only, beside the run's store thread), and the waits on where an
## opened file stands (`RecordState`).

import std/[options, os, tables, times]
import viewSEG/core/[edits, filememory, identity, state, treatas]
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema]

export queries

proc recordsFileIn*(config: string): string =
  ## The records database of a run whose configuration folder is `config`.
  config / RecordsFolder / RecordsFile

proc readDb*(path: string; body: proc (db: Database) {.closure.}) =
  ## `body` on a read-only connection of the records database at `path`; nothing when it is
  ## not there.
  if path.len > 0 and fileExists(path):
    var conn = open(path, RecordsAppId, Migrations, dmReadOnly)
    try:
      body(conn)
    finally:
      conn.close()

type HeldRows* = object
  ## What a records database holds, counted from its own rows: a station per point row (each
  ## fixture station has one code), the X and O records of the published survey files.
  files*, receivers*, sources*, x*, o*: int

proc heldRows*(path: string): HeldRows =
  ## The survey the records database at `path` holds.
  var counts = HeldRows()
  readDb(path, proc (db: Database) =
    let q = db.prepare("""
      SELECT (SELECT count(*) FROM survey_file WHERE state=1),
        (SELECT count(*) FROM preplot_receiver), (SELECT count(*) FROM preplot_source),
        (SELECT coalesce(sum(records),0) FROM survey_part p JOIN survey_file f ON f.id=p.file
          WHERE f.state=1 AND p.kind='x'),
        (SELECT coalesce(sum(records),0) FROM survey_part p JOIN survey_file f ON f.id=p.file
          WHERE f.state=1 AND p.kind='o')
      """)
    doAssert q.step()
    counts = HeldRows(files: q.columnInt(0).int, receivers: q.columnInt(1).int,
      sources: q.columnInt(2).int, x: q.columnInt(3).int, o: q.columnInt(4).int))
  result = counts

func counted(n: int; noun: string): string = $n & " " & noun & (if n == 1: "" else: "s")

func words*(h: HeldRows): string =
  ## `h` as the Project window and the overwrite sentence name it.
  "R " & counted(h.receivers, "station") & ", S " & counted(h.sources, "station") & ", X " &
    counted(h.x, "record") & ", O " & counted(h.o, "record")

proc readRecords(config: string; body: proc (db: Database) {.closure.}) =
  readDb(recordsFileIn(config), body)

proc rowsIn*(config: string): seq[ContentRow] =
  ## Every content the database holds (none when there is no database), the most recently
  ## seen first.
  var rows: seq[ContentRow] = @[]
  readRecords(config, proc (db: Database) = rows = db.listContents(1_000_000))
  rows

proc sightingsIn*(config: string): seq[Sighting] =
  ## Every sighting the database holds, in path order.
  var found: seq[Sighting] = @[]
  readRecords(config, proc (db: Database) = found = db.sightingsUnder(""))
  found

proc countsIn*(config: string): Counts =
  ## How many rows each table holds (all 0 with no database).
  var c = Counts()
  readRecords(config, proc (db: Database) = c = db.counts)
  c

proc listsOf*(row: ContentRow): EditLists =
  ## The edits a content row holds (none for none).
  if row.edits.isSome:
    var problems: seq[string] = @[]
    var outside = 0
    result = row.edits.get.toEditLists(problems, high(int), outside)
    doAssert problems.len == 0, $problems

proc rowAt*(config, path: string): Option[ContentRow] =
  ## The content last seen at `path` (the sighting seen latest); none when none was.
  var best: Sighting
  var found = false
  for s in sightingsIn(config):
    if s.path == path and (not found or s.seenAt > best.seenAt):
      (best, found) = (s, true)
  if found:
    for r in rowsIn(config):
      if r.id == best.contentId:
        return some(r)

proc editsAt*(config, path: string): EditLists =
  ## The edits remembered for the content last seen at `path`; none when nothing is.
  let r = rowAt(config, path)
  if r.isSome: r.get.listsOf else: EditLists()

proc rowAtDb*(db, path: string): Option[ContentRow] =
  ## `rowAt` of the records database at `db` (a project's own, or the user's).
  var best: Sighting
  var found = false
  var rows: seq[ContentRow] = @[]
  readDb(db, proc (d: Database) =
    for s in d.sightingsUnder(""):
      if s.path == path and (not found or s.seenAt > best.seenAt):
        (best, found) = (s, true)
    if found: rows = d.listContents(1_000_000))
  if found:
    for r in rows:
      if r.id == best.contentId: return some(r)

proc editsIn*(db, path: string): EditLists =
  ## `editsAt` of the records database at `db` (a project's own, or the user's).
  var best: Sighting
  var found = false
  var rows: seq[ContentRow] = @[]
  readDb(db, proc (d: Database) =
    for s in d.sightingsUnder(""):
      if s.path == path and (not found or s.seenAt > best.seenAt):
        (best, found) = (s, true)
    if found: rows = d.listContents(1_000_000))
  if found:
    for r in rows:
      if r.id == best.contentId: return r.listsOf
  EditLists()

proc countsOf*(db: string): Counts =
  ## How many rows each table of the database at `db` holds (all 0 when it is not there).
  var c = Counts()
  readDb(db, proc (d: Database) = c = d.counts)
  c

proc dumpOf*(db: string): string =
  ## The database at `db`, a line each (for a failing assertion's message).
  var sightings = initTable[int64, seq[string]]()
  var rows: seq[ContentRow] = @[]
  readDb(db, proc (d: Database) =
    for s in d.sightingsUnder(""):
      sightings.mgetOrPut(int64(s.contentId), @[]).add s.name
    rows = d.listContents(1_000_000))
  for r in rows:
    result.add $r.id & " size " & $r.size & " full " & $r.full.isSome & " edits " &
      keptWords(r.listsOf) & " at " & $sightings.getOrDefault(int64(r.id)) & "\n"

proc treatAt*(config, path: string): TreatAs =
  ## What the content last seen at `path` is treated as; automatic when nothing is remembered.
  let r = rowAt(config, path)
  if r.isSome: r.get.treatOf else: TreatAs()

proc rowsWithEdits*(config: string): seq[ContentRow] =
  ## The contents with edits that are not empty.
  for r in rowsIn(config):
    if not r.listsOf.isEmpty: result.add r

func recordState*(st: AppState; path: string): RecordState {.inline.} =
  ## Where the open file at `path` stands (`rsSession` for one not opened).
  st.remembering(path).state

func decided*(st: AppState; path: string): bool =
  ## Whether what is remembered of the open file at `path` is decided: its edits are taken
  ## (it is new, confirmed, or kept for the session).
  st.remembering(path).state in {rsNew, rsConfirmed, rsSession}

func recordsReady*(st: AppState): bool =
  ## Whether the run's records database is open.
  st.recordsStatus.state == ssReady

func allWritten*(st: AppState): bool =
  ## Whether no write of what is remembered waits for the store thread's answer, and every
  ## kept edit of an open file was handed over (the store thread then has it).
  st.recordsQuiet

proc dumpRows*(config: string): string =
  ## The database's contents, a line each (for a failing assertion's message).
  var sightings = initTable[int64, seq[string]]()
  for s in sightingsIn(config):
    sightings.mgetOrPut(int64(s.contentId), @[]).add s.name
  for r in rowsIn(config):
    result.add $r.id & " size " & $r.size & " full " & $r.full.isSome & " edits " &
      keptWords(r.listsOf) & " treat " & $r.treatOf.isSet & " at " &
      $sightings.getOrDefault(int64(r.id)) & "\n"

proc seedContentWithChoice*(config: string; id: FileIdentity; at: string; seen: Time;
    full: Option[uint64]; treat = TreatAs(); edits = EditLists()): ContentId =
  ## A content of the size and ends of `id`, seen at `at` at `seen`, with what the user forced
  ## (`treat`) and `edits` when they are not empty, put in the records database of `config`
  ## (made when there is none) before a run.
  createDir(config / RecordsFolder)
  var conn = open(recordsFileIn(config), RecordsAppId, Migrations, dmReadWrite)
  try:
    conn.writing ch:
      result = conn.upsertContent(ch, id.size, id.quick, full, 0, nsOf(seen))
      doAssert conn.upsertSighting(ch, result, at, at.extractFilename, nsOf(seen), nsOf(seen))
      for part in TreatPart:
        if partValue(treat, part).isSome:
          doAssert conn.setTreatPart(ch, result, part, partValue(treat, part), nsOf(seen))
      if not edits.isEmpty:
        doAssert conn.writeEdits(ch, result, 0, edits.toEditsRow(nsOf(seen))).outcome ==
          ewWritten
  finally:
    conn.close()
