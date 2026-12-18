## The file-level steps of the records database copy in a project folder: stamping the
## snapshot Backup makes as that project's folder copy, and reading a copy that was fetched
## from the folder before Import takes it. Both run off the UI thread, and neither touches
## the project folder: a copy is made at a local path and read from a local path, and the
## caller moves it to and from the folder.
##
## - `stampSnapshot` gives a snapshot of the open database the meta of a folder copy (a new
##   copy id, the project's id), leaves it in the rollback-journal mode with no side file
##   beside it, and checks that.
## - `inspectCopy` opens a fetched copy read-only, checks it and reads its meta. It never
##   raises for a bad file, it writes nothing, and no `-wal`, `-shm` or `-journal` appears
##   beside it. Hand it only a copy that was already fetched to a local path: a path in
##   the project folder (which may be on a share) is never opened here.
## - `olderSchema` is the schema version when a records file is this program's and older
##   than this one, and none otherwise. It does not rename the file.

import std/[options, os, strutils, sysrand, times]
import ../filesystem
import ../store/db
import queries, schema, travelnames

type
  CopyProblem* = enum
    ## What `inspectCopy` found.
    cpGood         ## readable, ours, and the project asked for (if one was asked for)
    cpAbsent       ## nothing at the path
    cpDamaged      ## not a database, a failed check, or meta rows that cannot be read
    cpNotOurs      ## a database of another shape or application, or no copy meta
    cpOtherProject ## the meta names another project
    cpNewer        ## written by a newer version of the program
    cpOlder        ## written by an older version: ours and good, left as it is
    cpFailed       ## the read failed: the file may be fine

  CopyReading* = object
    ## `inspectCopy`'s answer with the reason.
    problem*: CopyProblem
    words*: string ## the reason in words, "" for a good copy

const
  WorkingOnlyKeys = ["baseCopyId", "baseGeneration", "baseStamp", "writtenSeq",
    "pendingCopyId", "pendingSeq", "projectFolder", "projectName", "lastOpenedAt"]
    ## The `meta` rows only a working database carries.
  SideSuffixes = ["-wal", "-shm", "-journal"]
  SqliteMagic = "SQLite format 3\0"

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

# ------------------------------------------------------------- reading one ---

func be32(head: openArray[byte]; at: int): uint32 =
  (uint32(head[at]) shl 24) or (uint32(head[at + 1]) shl 16) or
    (uint32(head[at + 2]) shl 8) or uint32(head[at + 3])

proc quickCheck(c: Database): bool =
  let st = c.prepare("PRAGMA quick_check(1)")
  result = st.step() and st.columnText(0) == "ok"

proc reading(problem: CopyProblem; words: string): CopyReading =
  CopyReading(problem: problem, words: words)

proc inspectCopy*(path: string; projectId = ""): CopyReading =
  ## Reads the folder copy that was fetched to the local `path` and says why a copy is not
  ## good. Never raises for a bad file, and never writes: the file is opened read-only, a
  ## file in the write-ahead mode or one with a side file beside it is not opened at all
  ## (SQLite would write beside it), and no side file appears.
  ##
  ## Not good: `cpAbsent` for nothing at the path; `cpFailed` where the file may be fine
  ## (cannot be read, not a plain file or a link, a side file beside it, a file this process
  ## has open, locked for more than a second, no local disk); `cpOlder` from an older
  ## version; `cpNewer` from a newer version; `cpDamaged` or `cpNotOurs` for a file that is
  ## not a database, fails `quick_check`, has unreadable meta rows or none of a copy's, or
  ## is another application's; `cpOtherProject` when `projectId` is not "" and the copy
  ## names another project.
  case lookedAt(path)
  of laNothing:
    return reading(cpAbsent, "there is no file")
  of laPlain:
    discard
  of laOther, laFailed:
    return reading(cpFailed, path & " is not a plain file that can be read")
  var head: array[HeaderLen, byte]
  var got = 0
  try:
    let side = sidesBeside(path)
    if side.len > 0:
      return reading(cpFailed,
        "a " & side[1 .. ^1] & " file lies beside the copy; it is not read")
    got = readHeader(path, head)
  except CatchableError as e:
    return reading(cpFailed, e.msg)
  var magic = got >= HeaderLen
  if magic:
    for i in 0 ..< SqliteMagic.len:
      magic = magic and head[i] == byte(SqliteMagic[i])
  if not magic:
    return reading(cpDamaged, "the file is not a database")
  let appId = int64(cast[int32](be32(head, 68)))
  let version = int64(cast[int32](be32(head, 60)))
  if appId != int64(RecordsAppId):
    return reading(cpNotOurs, "the database is not this program's")
  if version > Migrations.len:
    return reading(cpNewer, "made by a newer version (schema " & $version & ")")
  if version < 0:
    return reading(cpDamaged, "the schema version " & $version & " is not one " &
      "this program writes")
  if version < Migrations.len:
    return reading(cpOlder, "written by an older version of the program " &
      "(schema " & $version & "); it is left as it is")
  if head[18] == 2 or head[19] == 2:
    return reading(cpNotOurs, "the database uses the write-ahead log, as a " &
      "folder copy never does")
  try:
    var c = db.open(path, RecordsAppId, Migrations, dmReadOnly, busyMs = 1000)
    try:
      if not c.quickCheck:
        return reading(cpDamaged, "the database fails its check")
      let gaps = c.schemaGaps(Migrations).withoutPickMark
      if gaps.len > 0:
        return reading(cpOlder, "written by an older version of the program (schema " &
          $version & ", without " & gaps[0] & "); it is left as it is")
      let m = c.readTravelMeta
      if m.unreadable != {}:
        return reading(cpDamaged, "rows of the meta cannot be read")
      if m.copyId.len == 0 or m.projectId.len == 0 or m.generation < 1:
        return reading(cpNotOurs, "the database holds no copy meta")
      if m.generation == high(int64):
        return reading(cpDamaged, "the copy's generation has no next one")
      if projectId.len > 0 and m.projectId != projectId:
        result = reading(cpOtherProject, "the copy belongs to another project")
      else:
        result = reading(cpGood, "")
    finally:
      c.close()
  except StoreError as e:
    if e.code in [StoreCorrupt, StoreNotADatabase]:
      result = reading(cpDamaged, e.msg)
    else:
      result = reading(cpFailed, e.msg)

proc olderSchema*(path: string; busyMs = 30_000): Option[int] {.raises: [].} =
  ## The schema version when `path` is this program's records database and older
  ## than this one. None when it is missing, not this program's, current, newer,
  ## or cannot be read: not-older is not a version. Does not rename and does not
  ## change the main file. A write-ahead log is read through a read-only
  ## connection, which may create `-shm` beside it.
  result = none(int)
  try:
    let looked = schemaVersion(path, RecordsAppId, Migrations.len, busyMs)
    if looked.look == slOlder: result = some(looked.version)
  except CatchableError:
    result = none(int)
