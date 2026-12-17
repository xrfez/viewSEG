## The counted rows of an add's files, parked between each file's one count and its
## ask. The add counts every file before it asks the first one (the whole add names
## the files that hold each owner, D475, and a mixed add writes nothing), so the rows
## wait here, in a scratch database the add's caller places (the program's index
## cache folder, else the temp folder), not in memory: the add holds one file's rows at a
## time, however many files it counts, and reads each file once.

import std/typetraits
import ../records/jobcountwrite
import ../store/db

type
  ParkedFiles* = object
    ## The parked rows of one add, by the file's place in it. The scratch file is
    ## removed when this is destroyed.
    db: Database
    put, take: Statement
      ## after `db`: fields are destroyed last first, so the statements are
      ## finalised before the connection closes and its file can be removed

proc bytesOf[T](rows: seq[T]): seq[byte] =
  static: doAssert supportsCopyMem(T), "a parked row must be plain data"
  result = newSeq[byte](rows.len * sizeof(T))
  if rows.len > 0: copyMem(addr result[0], addr rows[0], result.len)

proc rowsOf[T](bytes: seq[byte]): seq[T] =
  ## The whole rows in `bytes`.
  static: doAssert supportsCopyMem(T), "a parked row must be plain data"
  result = newSeq[T](bytes.len div sizeof(T))
  if result.len > 0: copyMem(addr result[0], addr bytes[0], result.len * sizeof(T))

proc openParked*(dir: string): ParkedFiles =
  ## An empty park in a new scratch file in `dir`. Raises `StoreError` when the
  ## folder cannot take it.
  result = ParkedFiles(db: openScratch(dir, "jobadd"))
  # (the rows live for one add and a crash leaves nothing to keep, so its pages spill
  # without a rollback journal and no write waits for the disk)
  result.db.exec("PRAGMA cache_size = -2048; PRAGMA journal_mode = OFF; " &
    "PRAGMA synchronous = OFF; " &
    "CREATE TABLE parked (at INTEGER PRIMARY KEY, owners BLOB NOT NULL, " &
    "destinations BLOB NOT NULL, bins BLOB NOT NULL)")
  result.put = result.db.prepare("INSERT INTO parked VALUES (?1, ?2, ?3, ?4)")
  result.take = result.db.prepare(
    "SELECT owners, destinations, bins FROM parked WHERE at = ?1")

proc park*(p: ParkedFiles; at: int; file: JobFileCommit) =
  ## Keeps the owner, destination and fold rows of `file` as file `at`.
  p.put.reset()
  p.put.bindInt(1, int64(at))
  p.put.bindBlob(2, bytesOf(file.owners))
  p.put.bindBlob(3, bytesOf(file.destinations))
  p.put.bindBlob(4, bytesOf(file.bins))
  discard p.put.step()

proc unpark*(p: ParkedFiles; at: int; file: var JobFileCommit) =
  ## Puts the rows parked as file `at` back into `file`. Raises `ValueError` when
  ## none were parked.
  p.take.reset()
  p.take.bindInt(1, int64(at))
  if not p.take.step():
    raise newException(ValueError, "no rows were parked for file " & $at)
  file.owners = rowsOf[JobKeyedRow](p.take.columnBlob(0))
  file.destinations = rowsOf[JobKeyedRow](p.take.columnBlob(1))
  file.bins = rowsOf[JobBinDelta](p.take.columnBlob(2))
