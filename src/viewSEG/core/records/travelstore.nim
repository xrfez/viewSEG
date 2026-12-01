## The two file-level steps of a records database that travels with its project: making the
## copy that goes into the project folder from the open working database, and reading a copy
## that was fetched from there. Both run on the records thread only (a `Database` is never
## shared), and neither touches the project folder: a copy is made at a local path and read
## from a local path, and the caller moves it to and from the folder.
##
## - `makeFolderCopy` takes a consistent snapshot of the working database into a new file,
##   gives the snapshot the meta of a folder copy (a new copy id, the next generation), leaves
##   it in the rollback-journal mode with no side file beside it, and notes in the working
##   database which copy was handed out. Any failure leaves no file behind and the working
##   database's rows as they were.
## - `readCopyInfo` opens a fetched copy read-only, checks it and reads its meta. It never
##   raises for a bad file, it writes nothing, and no `-wal`, `-shm` or `-journal` appears
##   beside it. Hand it only a copy that was already fetched to a local path: a path in
##   the project folder (which may be on a share) is never opened here.

import std/[os, strutils, sysrand, times]
import std/atomics
import ../filesystem
import ../store/db
import queries, schema, traveldecide, travelnames

type
  TravelStage* = enum
    ## The points of `makeFolderCopy` a test may fail (`setTravelFaultHook`).
    tsSnapshotted ## the snapshot is written
    tsStamped     ## the snapshot carries its meta and is closed
    tsPending     ## the pending rows are written in the working database, not yet committed

  TravelFaultHook* = proc (stage: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].}
    ## Called as each stage is reached; it may raise to fail the call there.

  CopyProblem* = enum
    ## What `inspectCopy` found, in more words than the kind of `FolderInfo` holds.
    cpGood         ## readable, ours, and the project asked for (if one was asked for)
    cpAbsent       ## nothing at the path
    cpDamaged      ## not a database, a failed check, or meta rows that cannot be read
    cpNotOurs      ## a database of another shape or application, or no copy meta
    cpOtherProject ## the meta names another project
    cpNewer        ## written by a newer version of the program
    cpOlder        ## written by an older version: ours and good, left as it is
    cpFailed       ## the read failed: the file may be fine

  CopyReading* = object
    ## `readCopyInfo`'s answer with the reason.
    info*: FolderInfo
    problem*: CopyProblem
    words*: string ## the reason in words, "" for a good copy

const
  WorkingOnlyKeys = ["baseCopyId", "baseGeneration", "baseStamp", "writtenSeq",
    "pendingCopyId", "pendingSeq", "projectFolder", "projectName", "lastOpenedAt"]
    ## The `meta` rows only a working database carries.
  SideSuffixes = ["-wal", "-shm", "-journal"]
  SqliteMagic = "SQLite format 3\0"

var faultHook: Atomic[pointer] # a `TravelFaultHook`; nil for none

proc setTravelFaultHook*(h: TravelFaultHook) =
  ## Calls `h` as each stage of `makeFolderCopy` is reached from now on; nil for none (tests).
  faultHook.store(cast[pointer](h))

proc fault(stage: TravelStage) =
  let h = cast[TravelFaultHook](faultHook.load(moRelaxed))
  if h != nil:
    h(stage)

proc newCopyId(): string =
  ## 32 lower-case hex characters from the system's random source.
  result = newStringOfCap(IdLen)
  for b in urandom(IdLen div 2):
    result.add toHex(int(b), 2).toLowerAscii

proc nowNs(): int64 =
  let t = getTime()
  t.toUnix * 1_000_000_000'i64 + int64(t.nanosecond)

type Look = enum
  laNothing ## nothing is there
  laPlain   ## a plain file
  laOther   ## a folder, a link, a pipe, or anything else
  laFailed  ## it could not be looked at

proc lookedAt(path: string): Look =
  ## What lies at `path` (a link is not followed), by `stat` alone.
  try:
    let info = fs.getFileInfo(path, followSymlink = false)
    result = if info.kind == pcFile: laPlain else: laOther
  except OSError as e:
    result = if e.errorCode in [2'i32, 3, 20]: laNothing else: laFailed
    # (not found; on Windows also a missing folder; not a folder)

proc sidesBeside(path: string): string =
  ## The first side file that exists beside `path` (as its name), or "".
  for suffix in SideSuffixes:
    if lookedAt(path & suffix) != laNothing:
      return suffix
  ""

# ------------------------------------------------------------ the snapshot ---

proc removeOutgoing(outgoing: string): string =
  ## Removes the snapshot and its side files; says which could not be removed, "" if all
  ## went.
  for suffix in ["", "-wal", "-shm", "-journal"]:
    try:
      fs.removeClosedDb(outgoing & suffix)
    except CatchableError as e:
      result.add "; " & outgoing & suffix & " stays: " & e.msg

proc journalMode(c: Database): string =
  let st = c.prepare("PRAGMA journal_mode")
  if st.step():
    result = st.columnText(0).toLowerAscii

proc stamp(path: string; meta: TravelMeta): TravelMeta =
  ## Opens the snapshot at `path`, puts it in the rollback-journal mode, writes the meta of
  ## a folder copy (and removes the rows only a working database has) and closes it. Gives
  ## the meta written.
  var c = db.open(path, RecordsAppId, Migrations)
  try:
    c.exec "PRAGMA journal_mode=DELETE"
    if c.journalMode != "delete":
      raise newException(StoreError, "the snapshot did not leave the write-ahead log")
    c.exec "PRAGMA synchronous=FULL"
    result = TravelMeta(projectId: meta.projectId, copyId: newCopyId(),
      generation: meta.baseGeneration + 1, writtenAt: meta.writtenAt,
      writtenBy: meta.writtenBy, sourceSeq: c.currentSeq)
    c.transaction:
      c.writeTravelMeta(result)
      for key in WorkingOnlyKeys:
        let del = c.prepare("DELETE FROM meta WHERE key = ?1")
        del.bindText(1, key)
        discard del.step()
  finally:
    c.close()

proc stampSnapshot*(path, projectId: string) =
  ## Stamps the snapshot already written at `path` as a folder copy of `projectId`.
  ## The store thread only. Does not touch a working database. Raises `StoreError`
  ## and leaves the file; the caller removes it.
  if not isProjectId(projectId):
    raise newException(StoreError,
      "the project id must be 32 lower-case hex characters")
  let asked = TravelMeta(projectId: projectId, baseGeneration: 0, writtenAt: nowNs(),
    writtenBy: "this computer")
  discard stamp(path, asked)
  let side = sidesBeside(path)
  if side.len > 0:
    raise newException(StoreError, "a " & side[1 .. ^1] & " file is left beside the copy")
  var head: array[HeaderLen, byte]
  if readHeader(path, head) < HeaderLen or head[18] != 1 or head[19] != 1:
    raise newException(StoreError, "the snapshot did not leave the write-ahead log")

proc importRefusal*(p: CopyProblem): string =
  ## What Import says when a fetched copy is not taken. `cpGood` is not a refusal.
  case p
  of cpGood: "Imported the records database."
  of cpAbsent, cpFailed:
    "The folder's copy could not be read, so it was not imported."
  of cpDamaged:
    "The folder's copy is not a records database, so it was not imported."
  of cpNotOurs:
    "The folder's copy is not this program's records copy, so it was not imported."
  of cpOtherProject:
    "The folder's copy belongs to another project, so it was not imported."
  of cpNewer:
    "The folder's copy was made by a newer version, so it was not imported."
  of cpOlder:
    "The folder's copy was made by an older version, so it was left as it is."

proc makeFolderCopy*(db: Database; outgoing: string; meta: TravelMeta): TravelMeta =
  ## Makes a folder copy of the open working database `db` at the new file `outgoing`
  ## (a `.vsdb` name on a local disk), and gives the meta the copy carries.
  ##
  ## `meta` is the working database's meta as the caller read it just before, with the time
  ## and the words to write: `projectId` (32 hex characters, the project's own),
  ## `baseGeneration` (the copy's generation is that plus one), `writtenAt` (Unix
  ## nanoseconds; 0 takes the time now) and `writtenBy`. The thread that makes the copy is
  ## the database's only writer, so no commit falls between the read and the snapshot.
  ## The working database must already carry its `projectId` row (whoever opens the
  ## project writes it before the first write-back): `projectId` and `baseGeneration` are
  ## compared with the database's own rows, and a difference is refused.
  ##
  ## The snapshot (`backupTo`: a refusal to overwrite, a consistent copy while others read)
  ## then gets a fresh random `copyId`, `sourceSeq` = the snapshot's own `changeSeq`, the
  ## journal mode DELETE, and none of the working-only rows; it is closed cleanly, so no
  ## `-wal`, `-shm` or `-journal` lies beside it. In `db`, `pendingCopyId` and `pendingSeq`
  ## are set to the copy and its `sourceSeq`, in one transaction that bumps no `changeSeq`.
  ##
  ## Raises `StoreError` for any failure, including a `meta` that is not usable, an
  ## `outgoing` that exists already (left alone) and rows of `db` that cannot be read. Of a
  ## snapshot that was made, nothing is left (the message says what could not be removed),
  ## and the pending rows are as they were.
  if not outgoing.endsWith(".vsdb"):
    raise newException(StoreError, "folder copy: " & outgoing & " is not a .vsdb name")
  if not isProjectId(meta.projectId):
    raise newException(StoreError,
      "folder copy: the project id must be 32 lower-case hex characters")
  if meta.baseGeneration < 0 or meta.baseGeneration >= high(int64):
    raise newException(StoreError,
      "folder copy: the base generation " & $meta.baseGeneration & " has no next one")
  let stored = db.readTravelMeta
  if stored.unreadable != {}:
    raise newException(StoreError, "folder copy: rows of the working database's meta " &
      "cannot be read")
  if stored.projectId != meta.projectId or stored.baseGeneration != meta.baseGeneration:
    raise newException(StoreError, "folder copy: the project id " & meta.projectId &
      " and base generation " & $meta.baseGeneration & " given are not the working " &
      "database's own (" & stored.projectId & ", " & $stored.baseGeneration & ")")
  var asked = meta
  if asked.writtenAt == 0:
    asked.writtenAt = nowNs()
  db.backupTo(outgoing) # raises with nothing left of its own making
  try:
    fault(tsSnapshotted)
    let made = stamp(outgoing, asked)
    fault(tsStamped)
    let side = sidesBeside(outgoing)
    if side.len > 0:
      raise newException(StoreError, "a " & side[1 .. ^1] & " file is left beside the copy")
    db.transaction: # not `writing`: a meta write is not an edit
      var working = db.readTravelMeta
      working.pendingCopyId = made.copyId
      working.pendingSeq = made.sourceSeq
      db.writeTravelMeta(working)
      fault(tsPending)
    result = made
  except CatchableError as e:
    let stayed = removeOutgoing(outgoing)
    let code = if e of StoreError: ((ref StoreError)(e)).code else: 0
    var failure = newException(StoreError, "folder copy " & outgoing & ": " & e.msg & stayed)
    failure.code = code
    failure.parent = e
    raise failure

# ------------------------------------------------------------- reading one ---

func be32(head: openArray[byte]; at: int): uint32 =
  (uint32(head[at]) shl 24) or (uint32(head[at + 1]) shl 16) or
    (uint32(head[at + 2]) shl 8) or uint32(head[at + 3])

proc quickCheck(c: Database): bool =
  let st = c.prepare("PRAGMA quick_check(1)")
  result = st.step() and st.columnText(0) == "ok"

proc timeWords(ns: int64): string =
  if ns <= 0:
    ""
  else:
    let c = civilTime(ns div 1_000_000_000) # (no time zone object: see `civilTime`)
    intToStr(c.year, 4) & "-" & intToStr(c.month, 2) & "-" & intToStr(c.day, 2) & " " &
      intToStr(c.hour, 2) & ":" & intToStr(c.minute, 2) & " UTC"

proc reading(kind: FolderKind; problem: CopyProblem; words: string): CopyReading =
  CopyReading(info: FolderInfo(kind: kind), problem: problem, words: words)

proc inspectCopy*(path: string; projectId = ""): CopyReading =
  ## Reads the folder copy that was fetched to the local `path`, as `readCopyInfo` does, and
  ## says why a copy is not good. Never raises for a bad file, and never writes: the file is
  ## opened read-only, a file in the write-ahead mode or one with a side file beside it is not
  ## opened at all (SQLite would write beside it), and no side file appears.
  ##
  ## Not good: `fkNone` for nothing at the path; `fkReadFailed` where the file may be fine
  ## (cannot be read, not a plain file or a link, a side file beside it, a file this process
  ## has open, locked for more than a second, no local disk, or written by an older version);
  ## `fkNewerSchema` from a newer version; `fkUnusable` for a file that is not a database,
  ## fails `quick_check`, has unreadable meta rows or none of a copy's, is another
  ## application's, or (when `projectId` is not "") names another project. `asidePath` is
  ## left "" for the caller, who knows the folder.
  case lookedAt(path)
  of laNothing:
    return reading(fkNone, cpAbsent, "there is no file")
  of laPlain:
    discard
  of laOther, laFailed:
    return reading(fkReadFailed, cpFailed, path & " is not a plain file that can be read")
  var head: array[HeaderLen, byte]
  var got = 0
  try:
    let side = sidesBeside(path)
    if side.len > 0:
      return reading(fkReadFailed, cpFailed,
        "a " & side[1 .. ^1] & " file lies beside the copy; it is not read")
    got = readHeader(path, head)
  except CatchableError as e:
    return reading(fkReadFailed, cpFailed, e.msg)
  var magic = got >= HeaderLen
  if magic:
    for i in 0 ..< SqliteMagic.len:
      magic = magic and head[i] == byte(SqliteMagic[i])
  if not magic:
    return reading(fkUnusable, cpDamaged, "the file is not a database")
  let appId = int64(cast[int32](be32(head, 68)))
  let version = int64(cast[int32](be32(head, 60)))
  if appId != int64(RecordsAppId):
    return reading(fkUnusable, cpNotOurs, "the database is not this program's")
  if version > Migrations.len:
    return reading(fkNewerSchema, cpNewer, "made by a newer version (schema " & $version & ")")
  if version < 0:
    return reading(fkUnusable, cpDamaged, "the schema version " & $version & " is not one " &
      "this program writes")
  if version < Migrations.len:
    return reading(fkReadFailed, cpOlder, "written by an older version of the program " &
      "(schema " & $version & "); it is left as it is")
  if head[18] == 2 or head[19] == 2:
    return reading(fkUnusable, cpNotOurs, "the database uses the write-ahead log, as a " &
      "folder copy never does")
  try:
    var c = db.open(path, RecordsAppId, Migrations, dmReadOnly, busyMs = 1000)
    try:
      if not c.quickCheck:
        return reading(fkUnusable, cpDamaged, "the database fails its check")
      let m = c.readTravelMeta
      if m.unreadable != {}:
        return reading(fkUnusable, cpDamaged, "rows of the meta cannot be read")
      if m.copyId.len == 0 or m.projectId.len == 0 or m.generation < 1:
        return reading(fkUnusable, cpNotOurs, "the database holds no copy meta")
      if m.generation == high(int64):
        return reading(fkUnusable, cpDamaged, "the copy's generation has no next one")
      if projectId.len > 0 and m.projectId != projectId:
        result = reading(fkUnusable, cpOtherProject, "the copy belongs to another project")
      else:
        result = reading(fkReadable, cpGood, "")
      result.info.projectId = m.projectId
      result.info.copyId = m.copyId
      result.info.generation = m.generation
      result.info.writtenBy = m.writtenBy
      result.info.writtenAtText = timeWords(m.writtenAt)
    finally:
      c.close()
  except StoreError as e:
    if e.code in [StoreCorrupt, StoreNotADatabase]:
      result = reading(fkUnusable, cpDamaged, e.msg)
    else:
      result = reading(fkReadFailed, cpFailed, e.msg)

proc readCopyInfo*(path: string; projectId = ""): FolderInfo =
  ## How the folder copy fetched to the local `path` reads: see `inspectCopy`, which also
  ## says why. Give `projectId` to have another project's copy told apart here; without it
  ## the copy's own id is in the result for the caller to compare.
  inspectCopy(path, projectId).info
