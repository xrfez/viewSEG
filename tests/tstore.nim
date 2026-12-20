## The database layer (`core/store/db`): every column type read back as written
## (empty text and blob, NUL bytes, the extremes, infinity; NaN becomes NULL, which
## SQLite has no NaN to keep), a transaction that raises leaving nothing behind,
## the schema brought up from nothing, an older file refused and left as it was
## (not converted in place), a file made by a newer program, a foreign SQLite
## file and a file that is not SQLite refused without a byte changed (one whose first
## page lives only in its -wal too), a new file's id in its main file before its
## first -wal, each point where its creation can stop, another program's file in
## every journal mode, state and kind of side file refused with its folder as it
## was (`foreign_matrix`), a writer and
## readers on connections of their own threads (readers never see half a
## transaction), the busy timeout, a FIFO refused without waiting for a writer, a
## backup that never overwrites, and the mount
## table read for network file systems. That a `Database` or a `Statement` cannot be
## copied is `tests/reject/rstorecopy.nim` and `rstorestmtcopy.nim`.
##
## Seen to fail: with the rollback taken out of `transaction`, "rollback: the row
## of the failed transaction stayed"; with the newer-version check taken out of
## `read`, "newer: the newer database was opened"; with the negative-version check
## taken out of `vet`, an index error (-1) from a version only in the -wal, and with
## the header's version read unsigned, "negative_version: ... schema 4294967295";
## with the application id not
## compared, "foreign: another program's file was opened"; with the busy timeout
## left at 0, "busy: the wait was not made"; with a busy failure in SQLite's words
## only, "busy: not said in plain words"; with the empty case of `bindBlob`
## removed, the empty blob is read from nothing (an index error); with the NULL
## cases of `columnFloat` and `columnInt` taken out, "null: ..."; with the
## current-row check of `column` taken out, "no_row: ..."; with `judgeOpened` not
## called, "foreign_hot: ..."; with `judgeOpened` taking a main file with bytes and
## id 0, "foreign_wal_first: ... was touched", and with `vet` also taking id 0 with
## a schema version, a file of version 1 opens with step 1 skipped ("foreign_no_id");
## with `precheck` passing a missing main file at once, "... an empty or missing
## file beside its -wal opened"; with every -journal judged to hold pages, the file
## left by a crash in `claim` is refused ("own_crash_windows: mid id"), and with none,
## "... an empty or missing file beside its -journal opened"; with `judgeOpened`
## taking id 0 or ignoring side files, "foreign_matrix: opened ...", and with it
## judging emptiness by SQLite's size, "... a main file of one byte ... was opened"; with
## files not listed when opened, "store_files: not known", and taken off the list at
## a close that leaves a statement, "store_files: a zombie's file was forgotten"; with
## the switch to the write-ahead log not tried again while busy, "wal_switch_waits:
## refused after 0.0006 s"; with side files followed when they are links, "side_links: opened beside a linked
## -journal (e)"; with `open`
## reading the header through a descriptor of its own, "locks_kept: a second open
## dropped the locks" and "... opening a zombie's file dropped its locks"; with
## the id written after the write-ahead log is on, the header of a new file holds no
## id ("id_before_wal"); with the older-file refusal taken out of `open`,
## "migrate_from_older: an older file was converted in place"; with the read-only
## check of `open` removed, "write_protected: ..."; with foreign keys left on during
## a new file's steps, the table rebuild fails, and with `foreign_key_check` removed
## "fk: a migration left a dangling row";
## with `backupTo` removing its target unreserved, "backup: ..."; with
## the refusal of `backupTo` back to one message of code 0, "backup: ... exists
## already"; with its failure removing the name whatever file it names,
## "backup_swap: a file that took the reserved name was removed", and with the copy
## not checked to be at the path, "backup_swap: a copy not at the path was taken for
## done"; with
## the regular-file check of `precheck` taken out, "fifo: open waited on a FIFO";
## with the link of the file itself not resolved, "network: the folder a link leads
## to is not checked"; with the mount comparison `>`, "network: the automount hid nfs4"; with the count of
## partly filled reads removed from the readers, "threads: no read overlapped"; with
## `dataVersion` reading `user_version`, "data_version: another connection's commit not seen";
## the old split query fails "schema_snapshot: expected four columns". Removing the table
## filter counts the view, ignoring schema objects misses the foreign view, and dropping
## the version or table count misses the newer or older refusal. With the table column
## ignored, "schema_snapshot: open ignores the table column". concurrent_creation is a
## smoke test that cannot fail if open goes back to two reads; the one-statement read
## is guarded by schema_snapshot.

import std/[algorithm, assertions, atomics, macros, math, os, strutils, times]
import viewSEG/core/store/[db, sqlite]
from viewSEG/core/store/db {.all.} import SchemaSnapshotSql

when defined(posix):
  from std/posix import geteuid # and posix.mkfifo, posix.open: qualified

const
  AppId = 0x56534547'i32
  Steps = [
    "CREATE TABLE t(id INTEGER PRIMARY KEY, n INTEGER NOT NULL) STRICT;",
    "CREATE TABLE u(id INTEGER PRIMARY KEY, t_id INTEGER NOT NULL REFERENCES t(id)) " &
      "STRICT; ALTER TABLE t ADD COLUMN note TEXT;"]

proc tempFolder(name: string): string =
  result = getTempDir() / ("tstore-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

when defined(windows):
  proc getFileType(h: int): uint32 {.importc: "GetFileType", stdcall, dynlib: "kernel32".}
  proc getFinalPathNameByHandleW(h: int; buf: ptr uint16; len, flags: uint32): uint32 {.
    importc: "GetFinalPathNameByHandleW", stdcall, dynlib: "kernel32".}

proc openHandlesUnder(dir: string): string =
  ## Windows: the handles of THIS process that name a file under `dir` (value and
  ## path), found by asking every handle value a disk file could have. "" elsewhere or
  ## when none is found.
  result = ""
  when defined(windows):
    # the last component only: Windows may print `dir` in its 8.3 short form while the
    # handle's path is the long one
    let root = dir.lastPathPart.toLowerAscii
    var buf = newSeq[uint16](1024)
    for v in countup(4, 65536, 4):
      if getFileType(v) == 1'u32: # FILE_TYPE_DISK: no pipe, so no wait on one
        let n = getFinalPathNameByHandleW(v, addr buf[0], 1024, 0)
        if n > 0 and n < 1024:
          var path = ""
          for i in 0 ..< int(n):
            path.add (if buf[i] < 128: char(buf[i]) else: '?')
          if root in path.toLowerAscii:
            result.add "  handle " & $v & ": " & path & "\n"

proc describeFolder(dir: string; depth = 0): string =
  ## Every entry under `dir` with its kind and size, one per line, for a failure message.
  result = ""
  try:
    for kind, f in walkDir(dir):
      let pad = repeat("  ", depth + 1)
      case kind
      of pcFile:
        result.add pad & "file " & f.extractFilename & ", " &
          (try: $getFileSize(f) except OSError: "size unknown") & " bytes\n"
      of pcDir:
        result.add pad & "folder " & f.extractFilename & "\n" & describeFolder(f, depth + 1)
      of pcLinkToFile:
        result.add pad & "link to a file " & f.extractFilename & "\n"
      of pcLinkToDir:
        result.add pad & "link to a folder " & f.extractFilename & "\n"
  except OSError as e:
    result.add "  (cannot list " & dir & ": " & e.msg & ")\n"

proc removeTree(dir: string) =
  ## Removes `dir`. Windows may keep a file busy for a moment after SQLite closed it (a
  ## scanner or indexer looking at it, or the system still releasing a mapped `-shm`), so
  ## a refusal there is tried again for up to 15 s before it is raised. When it is
  ## given up, the error says which path was refused (the OS error names it), what the
  ## folder holds, and which handles of this process still name a file under it.
  var tries = 0
  while true:
    try:
      removeDir(dir)
      break
    except OSError as e:
      inc tries
      if not defined(windows) or tries >= 150:
        let held = openHandlesUnder(dir)
        raise newException(OSError, "cannot remove " & dir & " after " & $tries &
          " tries: " & e.msg & "\nwhat is left in it:\n" & describeFolder(dir) &
          "handles of this process on files under it:\n" &
          (if held.len > 0: held else: "  none found\n"))
      sleep(100)

proc copyHot(source, dest: string) =
  ## `copyDir` for a folder whose database a connection still has open. On Windows
  ## SQLite holds byte-range locks on the `-shm`, so reading it fails there (this raised
  ## in the first hot WAL case and, hidden by the failed removal in `main`'s `finally`,
  ## left the case's connection open). The `-shm` is only an index of the `-wal` that
  ## SQLite rebuilds when it opens the copy, so it is the one file left out on Windows.
  createDir(dest)
  for kind, f in walkDir(source):
    doAssert kind == pcFile, f
    if defined(windows) and f.endsWith("-shm"):
      continue
    copyFile(f, dest / f.extractFilename)

proc rawBytes(path: string): string =
  readFile(path)

proc sizeNow(path: string): int =
  ## The size of a file a connection still holds open, read through a handle of our own:
  ## on Windows the size in the folder's entry (what `getFileSize` reads) is brought up
  ## to date only when the writer's handle is flushed or closed.
  readFile(path).len

proc snapshot(path: string): string =
  ## The main file and every side file SQLite may make or change, by name and bytes.
  for ext in ["", "-wal", "-shm", "-journal"]:
    if fileExists(path & ext):
      result.add ext & ":" & readFile(path & ext) & "\n"

proc rawExec(h: Sqlite3; sql: string) =
  doAssert sqlite3_exec(h, sql.cstring, nil, nil, nil) == SQLITE_OK, sql

proc rawOpen(path: string): Sqlite3 =
  result = nil
  doAssert sqlite3_open_v2(path.cstring, addr result,
    SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE, nil) == SQLITE_OK

proc folderSnapshot(dir: string): seq[string] =
  ## Every name in `dir` with the bytes of each file, sorted.
  for kind, f in walkDir(dir):
    result.add f.extractFilename & ":" & (if kind == pcFile: readFile(f) else: $kind)
  result.sort()

proc headerId(path: string): int32 =
  ## The application id in the main file's header (bytes 68..71, big-endian).
  let s = readFile(path)
  doAssert s.len >= 72, path & " has no header"
  result = cast[int32]((uint32(s[68]) shl 24) or (uint32(s[69]) shl 16) or
    (uint32(s[70]) shl 8) or uint32(s[71]))

macro raisesStore(call: untyped): ref StoreError =
  ## The `StoreError` that the body of the `proc () = ...` it is given raises, nil
  ## when it raises nothing. The body runs where it stands, not in a closure: a
  ## closure keeps what it uses in an environment that is never freed, so a
  ## `Database` used in one would stay open to the end of the program (on Windows
  ## the file then cannot be removed).
  call.expectKind nnkLambda
  let body = call.body
  result = quote do:
    block:
      var found: ref StoreError = nil
      try:
        `body`
      except StoreError:
        found = (ref StoreError)(getCurrentException())
      found

proc count(d: Database; table: string): int =
  let st = d.prepare("SELECT count(*) FROM " & table)
  doAssert st.step()
  result = int(st.columnInt(0))

macro assertOpenUsesTableColumn(opener: typed): untyped =
  # open must use the table column of SchemaSnapshotSql, not a later count.
  func hasDotField(node: NimNode; field: string): bool =
    if node.kind == nnkDotExpr and node.len == 2 and node[1].eqIdent(field):
      return true
    for child in node:
      if hasDotField(child, field):
        return true

  const src = staticRead("../src/viewSEG/core/store/db.nim")
  let ok = hasDotField(opener.getImpl, "tables") and
    "db.prepare(SchemaSnapshotSql)" in src
  let okNode = newLit(ok)
  result = quote do:
    doAssert `okNode`, "schema_snapshot: open ignores the table column"

proc checkSchema(d: Database; id, version, objects, tables: int64) =
  let st = d.prepare(SchemaSnapshotSql)
  doAssert st.columnCount == 4, "schema_snapshot: expected four columns"
  doAssert st.step()
  doAssert st.columnInt(0) == id and st.columnInt(1) == version
  doAssert st.columnInt(2) == objects, "schema_snapshot: wrong schema count"
  doAssert st.columnInt(3) == tables, "schema_snapshot: wrong table count"
  doAssert not st.step()

proc createSchema(path: string) {.thread.} =
  discard open(path, AppId, Steps)

# ---------------------------------------------------------- threads ---

type
  ReaderArg = object
    path: string
    reads: ptr Atomic[int]
    bad: ptr Atomic[int]
    partly: ptr Atomic[int] ## reads that saw a table partly filled
    started: ptr Atomic[int]
    done: ptr Atomic[bool]

const Batches = 30 # of 10 rows each

proc readerMain(a: ReaderArg) {.thread.} =
  ## Reads the row count over and over, on a connection of its own, until the
  ## writer is done.
  try:
    let d = open(a.path, AppId, Steps, dmReadOnly)
    discard a.started[].fetchAdd(1)
    var last = 0
    var finished = false
    while not finished:
      finished = a.done[].load # one more read after the writer's last commit
      let st = d.prepare("SELECT count(*) FROM t")
      if st.step():
        let n = int(st.columnInt(0))
        # whole batches only (10 rows a transaction), and never fewer than before
        if n mod 10 != 0 or n < last:
          discard a.bad[].fetchAdd(1)
        if n > 0 and n < 10 * Batches:
          discard a.partly[].fetchAdd(1)
        last = n
      discard a.reads[].fetchAdd(1)
  except StoreError:
    discard a.bad[].fetchAdd(1)
    discard a.started[].fetchAdd(1)

type FifoArg = object
  path: string
  mode: DatabaseMode
  code: ptr Atomic[int] ## the code of the refusal, -1 when it opened
  done: ptr Atomic[bool]

proc fifoMain(a: FifoArg) {.thread.} =
  try:
    discard open(a.path, AppId, Steps, a.mode)
    a.code[].store(-1)
  except StoreError as e:
    a.code[].store(e.code)
  GC_fullCollect() # frees the cycle buffer a caught exception left (ORC keeps it)
  a.done[].store(true)

type SwapArg = object
  path, target: string
  ready, go, done: ptr Atomic[bool]
  lost: ptr Atomic[bool] ## the backup said its copy is not at the path
  code: ptr Atomic[int]  ## the code of the backup's failure, -1 when it succeeded

proc descriptorsOf(path: string): int =
  ## How many descriptors of this process lead to `path` (Linux).
  result = 0
  for _, fd in walkDir("/proc/self/fd"):
    try:
      if expandSymlink(fd) == path:
        inc result
    except OSError:
      discard # closed meanwhile

proc swapMain(a: SwapArg) {.thread.} =
  ## Opens `path` read-only, waits for the word, then backs it up to `target`.
  try:
    let d = open(a.path, AppId, Steps, dmReadOnly, busyMs = 10_000)
    a.ready[].store(true)
    while not a.go[].load:
      sleep(1)
    try:
      d.backupTo(a.target)
      a.code[].store(-1)
    except StoreError as e:
      a.lost[].store("is not there" in e.msg)
      a.code[].store(e.code)
  except StoreError as e: # the open failed
    a.code[].store(1000 + e.code)
    a.ready[].store(true)
  GC_fullCollect() # as in fifoMain
  a.done[].store(true)

when defined(posix):
  proc lockedHere(path: string): bool =
    ## Whether this process holds a lock on the lock bytes of the database `path`
    ## (from 1 GiB on): asked by a child, as POSIX tells only another process.
    let pid = posix.fork()
    if pid == 0:
      let fd = posix.open(path.cstring, posix.O_RDWR)
      var fl = posix.Tflock(l_type: cshort(posix.F_WRLCK), l_whence: cshort(posix.SEEK_SET),
        l_start: posix.Off(0x4000_0000), l_len: posix.Off(512))
      let rc = posix.fcntl(fd, posix.F_GETLK, addr fl)
      posix.exitnow(if rc == 0 and fl.l_type != cshort(posix.F_UNLCK): 0 else: 1)
    var status: cint = 0
    doAssert posix.waitpid(pid, status, 0) == pid
    result = posix.WIFEXITED(status) and posix.WEXITSTATUS(status) == 0

proc leaveEarly(d: Database) =
  d.transaction:
    d.exec "INSERT INTO t(id, n) VALUES (10, 10)"
    return

proc main*() =
  let dir = tempFolder("main")
  try:
    block types:
      let d = open(dir / "types.db", AppId, [
        "CREATE TABLE v(k INTEGER PRIMARY KEY, i INTEGER, f REAL, s TEXT, b BLOB) STRICT;"])
      let ins = d.prepare("INSERT INTO v(k, i, f, s, b) VALUES (?1, ?2, ?3, ?4, ?5)")
      var k = 0
      # a template: a closure over `ins` would keep it, and the file, open for good
      template put(i: int64; f: float64; s: string; b: openArray[byte]) =
        inc k
        ins.reset()
        ins.bindInt(1, k)
        ins.bindInt(2, i)
        ins.bindFloat(3, f)
        ins.bindText(4, s)
        ins.bindBlob(5, b)
        doAssert not ins.step()
      put(int64.low, -0.0, "", [])
      put(int64.high, Inf, "ab\0cd", [0'u8, 255, 0, 7])
      put(0, 1.5e300, "grüße ✓", [1'u8])
      put(-1, NaN, "x", [])
      let sel = d.prepare("SELECT i, f, s, b FROM v ORDER BY k")
      doAssert sel.step()
      doAssert sel.columnInt(0) == int64.low
      doAssert sel.columnKind(0) == ckInt
      doAssert sel.columnFloat(1) == 0.0
      doAssert sel.columnKind(2) == ckText and sel.columnText(2) == ""
      doAssert sel.columnKind(3) == ckBlob, "empty blob came back as NULL"
      doAssert sel.columnBlob(3).len == 0
      doAssert sel.step()
      doAssert sel.columnInt(0) == int64.high
      doAssert sel.columnFloat(1) == Inf
      doAssert sel.columnText(2) == "ab\0cd" and sel.columnText(2).len == 5
      doAssert sel.columnBlob(3) == @[0'u8, 255, 0, 7]
      var viewed: seq[byte]
      withColumnBlob(sel, 3, bytes):
        viewed = @bytes
      doAssert viewed == @[0'u8, 255, 0, 7]
      doAssert sel.step()
      doAssert sel.columnFloat(1) == 1.5e300
      doAssert sel.columnText(2) == "grüße ✓"
      doAssert sel.step()
      doAssert sel.columnKind(1) == ckNull, "NaN is stored as NULL"
      doAssert sel.columnIsNull(1)
      doAssert isNaN(sel.columnFloat(1)), "null: a NULL float read back as a number"
      doAssert not sel.step()
      sel.reset()
      ins.reset()
      ins.bindInt(1, 99)
      ins.bindNull(2)
      ins.bindNull(3)
      ins.bindNull(4)
      ins.bindNull(5)
      doAssert not ins.step()
      let nulls = d.prepare("SELECT i, s, b FROM v WHERE k = 99")
      doAssert nulls.step()
      doAssert nulls.columnKind(0) == ckNull and nulls.columnKind(1) == ckNull
      doAssert nulls.columnText(1) == "" and nulls.columnBlob(2).len == 0
      doAssert nulls.columnIsNull(0)
      doAssert raisesStore(proc () = discard nulls.columnInt(0)) != nil,
        "null: a NULL integer read back as 0"
      doAssert isNaN(nulls.columnFloat(0))

    block no_row:
      let d = open(dir / "norow.db", AppId, Steps)
      let s = d.prepare("SELECT 42, 'x'")
      doAssert raisesStore(proc () = discard s.columnInt(0)) != nil,
        "no_row: read before the first step"
      doAssert raisesStore(proc () = discard s.columnKind(0)) != nil
      doAssert s.step()
      doAssert s.columnInt(0) == 42 and s.columnText(1) == "x"
      let past = raisesStore(proc () = discard s.columnInt(2))
      doAssert past != nil and "no row or no such column: 2" in past.msg,
        "no_row: a column past the last"
      doAssert raisesStore(proc () = discard s.columnText(7)) != nil
      doAssert raisesStore(proc () = discard s.columnBlob(2)) != nil
      doAssert raisesStore(proc () = discard s.columnFloat(-1)) != nil
      doAssert not s.step()
      doAssert raisesStore(proc () = discard s.columnInt(0)) != nil,
        "no_row: read after the last row"

    block bad_input:
      let d = open(dir / "bad.db", AppId, Steps)
      doAssert raisesStore(proc () = discard d.prepare("SELEKT 1")) != nil
      doAssert raisesStore(proc () = discard d.prepare("")) != nil
      doAssert raisesStore(proc () = discard d.prepare("INSERT INTO t(id, n) VALUES (1, 1); " &
        "INSERT INTO t(id, n) VALUES (2, 2)")) != nil, "prepare: a second statement was dropped"
      doAssert raisesStore(proc () = discard d.prepare("SELECT 1; garbage")) != nil
      discard d.prepare("SELECT 1; -- done\n /* more */ ;")
      discard d.prepare("SELECT 1;  ")
      doAssert d.count("t") == 0
      doAssert raisesStore(proc () = d.exec("INSERT INTO nowhere VALUES (1)")) != nil
      let st = d.prepare("INSERT INTO t(id, n) VALUES (?1, ?2)")
      doAssert raisesStore(proc () = st.bindInt(5, 1)) != nil # no such parameter
      doAssert raisesStore(proc () = st.bindInt(-1, 1)) != nil
      st.bindInt(1, 1)
      st.bindNull(2)
      let e = raisesStore(proc () = discard st.step())           # NOT NULL
      doAssert e != nil and e.code == StoreConstraint, "constraint"
      let fk = d.prepare("INSERT INTO u(id, t_id) VALUES (1, 77)")
      let e2 = raisesStore(proc () = discard fk.step())
      doAssert e2 != nil and e2.code == StoreConstraint, "foreign keys are on"

    block closed:
      var d = open(dir / "closed.db", AppId, Steps)
      d.close()
      doAssert not d.isOpen
      doAssert raisesStore(proc () = d.exec("SELECT 1")) != nil
      d.close() # twice is fine

    block rollback:
      let d = open(dir / "rb.db", AppId, Steps)
      d.transaction:
        d.exec "INSERT INTO t(id, n) VALUES (1, 1)"
      try:
        d.transaction:
          d.exec "INSERT INTO t(id, n) VALUES (2, 2)"
          raise newException(ValueError, "stop")
        doAssert false, "the exception was swallowed"
      except ValueError:
        discard
      doAssert d.count("t") == 1, "rollback: the row of the failed transaction stayed"
      # a failing statement inside rolls the earlier ones back too
      doAssert raisesStore(proc () =
        d.transaction:
          d.exec "INSERT INTO t(id, n) VALUES (3, 3)"
          d.exec "INSERT INTO t(id, n) VALUES (3, 3)") != nil
      doAssert d.count("t") == 1
      d.transaction: # the connection is usable and in no transaction
        d.exec "INSERT INTO t(id, n) VALUES (4, 4)"
      doAssert d.count("t") == 2
      # leaving the body by return or break rolls back, as the doc says
      d.leaveEarly()
      doAssert d.count("t") == 2, "rollback: a return committed"
      for _ in 1 .. 1:
        d.transaction:
          d.exec "INSERT INTO t(id, n) VALUES (11, 11)"
          break
      doAssert d.count("t") == 2, "rollback: a break committed"
      d.transaction:
        d.exec "INSERT INTO t(id, n) VALUES (12, 12)"
      doAssert d.count("t") == 3

    block migrate_from_nothing:
      let path = dir / "m0.db"
      block:
        let d = open(path, AppId, Steps)
        let st = d.prepare("PRAGMA user_version")
        doAssert st.step() and st.columnInt(0) == 2
        let ap = d.prepare("PRAGMA application_id")
        doAssert ap.step() and ap.columnInt(0) == AppId
        let jm = d.prepare("PRAGMA journal_mode")
        doAssert jm.step() and jm.columnText(0) == "wal"
        doAssert d.integrityCheck().len == 0
      block: # open again: nothing is applied twice
        let d = open(path, AppId, Steps)
        doAssert d.count("t") == 0

    block data_version:
      # moves for a connection when ANOTHER connection commits, not for its own commits
      let path = dir / "dv.db"
      let a = open(path, AppId, Steps)
      let b = open(path, AppId, Steps)
      let first = a.dataVersion
      doAssert a.dataVersion == first, "data_version: moved with nothing written"
      b.exec "INSERT INTO t(id, n) VALUES (1, 1)"
      let second = a.dataVersion
      doAssert second != first, "data_version: another connection's commit not seen"
      a.exec "INSERT INTO t(id, n) VALUES (2, 2)"
      doAssert a.dataVersion == second, "data_version: moved by its own commit"

    block in_transaction:
      let d = open(dir / "tx.db", AppId, Steps)
      doAssert not d.inTransaction
      d.transaction:
        doAssert d.inTransaction, "inTransaction: false inside a transaction"
      doAssert not d.inTransaction, "inTransaction: true after the commit"

    block schema_snapshot:
      assertOpenUsesTableColumn(db.open)
      let path = dir / "snapshot.db"
      writeFile(path, "")
      block:
        let empty = open(path, AppId, [], dmReadOnly)
        empty.checkSchema(0, 0, 0, 0)
      let d = open(path, AppId, [])
      d.checkSchema(AppId, 0, 0, 0)
      # Keep changes in the WAL so the main header passes and open must vet the row.
      d.exec "PRAGMA wal_autocheckpoint=0"
      d.exec "CREATE VIEW v AS SELECT 1"
      d.exec "PRAGMA application_id=0"
      d.checkSchema(0, 0, 1, 0)
      let foreign = raisesStore(proc () = discard open(path, AppId, Steps))
      doAssert foreign != nil and "application id 0" in foreign.msg,
        "schema_snapshot: missed a foreign view"
      d.exec "PRAGMA application_id=" & $AppId
      # A view counts for vet but does not make our version-zero file older.
      discard open(path, AppId, Steps)
      d.exec "CREATE TABLE extra(x)"
      d.checkSchema(AppId, Steps.len, 4, 3)
      d.exec "PRAGMA user_version=3"
      let newer = raisesStore(proc () = discard open(path, AppId, Steps))
      doAssert newer != nil and "newer" in newer.msg, "schema_snapshot: missed a newer version"
      d.exec "PRAGMA user_version=0"
      let older = raisesStore(proc () = discard open(path, AppId, Steps))
      doAssert older != nil and "older" in older.msg, "schema_snapshot: missed existing tables"

    block concurrent_creation:
      # Smoke test: cannot fail if open goes back to two reads. schema_snapshot
      # guards the one-statement read.
      for i in 0..<12:
        let path = dir / ("creation" & $i & ".db")
        discard open(path, AppId, []) # claimed WAL file, no schema yet
        var creator: Thread[string]
        createThread(creator, createSchema, path)
        try:
          let d = open(path, AppId, Steps)
          doAssert d.count("t") == 0 and d.count("u") == 0
        finally:
          joinThread(creator)

    block migrate_from_older:
      let path = dir / "m1.db"
      block:
        let d = open(path, AppId, Steps[0 .. 0])
        d.exec "INSERT INTO t(id, n) VALUES (1, 10)"
      let before = rawBytes(path)
      let e = raisesStore(proc () = discard open(path, AppId, Steps))
      doAssert e != nil and "older" in e.msg and "left as it is" in e.msg,
        (if e == nil: "migrate_from_older: an older file was converted in place" else: e.msg)
      doAssert rawBytes(path) == before,
        "migrate_from_older: an older file was converted in place"
      # a read-only open of a file that needs a step is refused, and changes nothing
      block:
        let p2 = dir / "m2.db"
        block:
          discard open(p2, AppId, Steps[0 .. 0])
        let before2 = rawBytes(p2)
        doAssert raisesStore(proc () = discard open(p2, AppId, Steps, dmReadOnly)) != nil
        doAssert rawBytes(p2) == before2
      # an existing file is refused before a later step runs, so a bad step changes nothing
      block:
        let p3 = dir / "m3.db"
        discard open(p3, AppId, Steps[0 .. 0])
        let before3 = rawBytes(p3)
        let bad = [Steps[0], "CREATE TABLE ok_then_fail(x); NOT SQL AT ALL;"]
        doAssert raisesStore(proc () = discard open(p3, AppId, bad)) != nil
        doAssert rawBytes(p3) == before3,
          "migrate_from_older: an older file was converted in place"
        let d = open(p3, AppId, Steps[0 .. 0])
        let tables = d.prepare("SELECT count(*) FROM sqlite_schema WHERE name = 'ok_then_fail'")
        doAssert tables.step() and tables.columnInt(0) == 0, "a failed step stayed"

    block newer:
      let path = dir / "newer.db"
      block:
        discard open(path, AppId, Steps)
      let before = rawBytes(path)
      let e = raisesStore(proc () = discard open(path, AppId, Steps[0 .. 0]))
      doAssert e != nil, "newer: the newer database was opened"
      doAssert "newer" in e.msg, e.msg
      doAssert raisesStore(proc () = discard open(path, AppId, Steps[0 .. 0], dmReadOnly)) != nil
      doAssert rawBytes(path) == before, "newer: the file was altered"

    block negative_version:
      # a file of ours with a negative user_version, in its main file and only in its
      # -wal (copied while the writer is open): refused, never a step at index -1
      let path = dir / "negative.db"
      block:
        discard open(path, AppId, Steps)
      let h = rawOpen(path)
      h.rawExec "PRAGMA wal_autocheckpoint=0; PRAGMA user_version=-1;"
      let inWal = dir / "negative-wal.db"
      copyFile(path, inWal)
      copyFile(path & "-wal", inWal & "-wal")
      doAssert sqlite3_close_v2(h) == SQLITE_OK # checkpoints: -1 in the main file
      for p in [path, inWal]:
        let target = p
        for m in [dmReadWrite, dmReadOnly]:
          let mode = m
          let e = raisesStore(proc () = discard open(target, AppId, Steps, mode))
          doAssert e != nil and "schema version -1" in e.msg,
            "negative_version: " & (if e == nil: "opened" else: e.msg)

    block foreign:
      let path = dir / "other.db"
      block:
        discard open(path, AppId + 1, Steps)
      let before = rawBytes(path)
      doAssert raisesStore(proc () = discard open(path, AppId, Steps)) != nil,
        "foreign: another program's file was opened"
      doAssert raisesStore(proc () = discard open(path, AppId, Steps, dmReadOnly)) != nil
      doAssert rawBytes(path) == before
      # a SQLite file with tables and no application id at all
      let plain = dir / "plain.db"
      block:
        var h: Sqlite3 = nil
        doAssert sqlite3_open_v2(plain.cstring, addr h,
          SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE, nil) == SQLITE_OK
        doAssert sqlite3_exec(h, "CREATE TABLE x(a)", nil, nil, nil) == SQLITE_OK
        doAssert sqlite3_close_v2(h) == SQLITE_OK
      let plainBefore = rawBytes(plain)
      doAssert raisesStore(proc () = discard open(plain, AppId, Steps)) != nil
      doAssert rawBytes(plain) == plainBefore

    block foreign_hot_files:
      # another program's file with a live WAL, and one with a hot rollback journal,
      # copied while its writer is still open: refusing them must not recover,
      # checkpoint or create anything beside them
      let wsrc = dir / "wsrc.db"
      let a = rawOpen(wsrc)
      a.rawExec "PRAGMA application_id=7; CREATE TABLE x(a); INSERT INTO x VALUES (1),(2);"
      a.rawExec "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;" &
        "INSERT INTO x VALUES (3),(4),(5);"
      let jsrc = dir / "jsrc.db"
      let b = rawOpen(jsrc)
      b.rawExec "PRAGMA application_id=7; PRAGMA cache_size=1; CREATE TABLE x(a);" &
        "INSERT INTO x VALUES (zeroblob(100000));"
      b.rawExec "BEGIN; UPDATE x SET a = zeroblob(200000);"
      for (src, side) in [(wsrc, "-wal"), (jsrc, "-journal")]:
        doAssert fileExists(src & side) and sizeNow(src & side) > 0, "no hot " & side
        for m in [dmReadWrite, dmReadOnly]:
          let mode = m
          let p = dir / ("hot" & side & $mode & ".db")
          copyFile(src, p)
          copyFile(src & side, p & side)
          let before = snapshot(p)
          doAssert raisesStore(proc () = discard open(p, AppId, Steps, mode)) != nil
          doAssert snapshot(p) == before,
            "foreign_hot: a foreign file with a hot " & side & " was touched"
          doAssert not fileExists(p & "-shm"), "foreign_hot: a -shm was made"
      discard sqlite3_close_v2(a)
      discard sqlite3_close_v2(b)

    block foreign_wal_first:
      # another program that turns the write-ahead log on first and only then makes
      # its tables (and sets its id): page 1 lives only in its -wal, and the main file
      # has id 0 and no tables. Refused untouched, copied while its writer is open
      # and as it is beside that writer
      for withId in [true, false]:
        let src = dir / ("wfirst" & $withId & ".db")
        let a = rawOpen(src)
        a.rawExec "PRAGMA journal_mode=WAL; CREATE TABLE notes(a);" &
          "INSERT INTO notes VALUES ('x');" & (if withId: "PRAGMA application_id=7;" else: "")
        doAssert headerId(src) == 0 and sizeNow(src & "-wal") > 0
        for m in [dmReadWrite, dmReadOnly]:
          let mode = m
          let p = dir / ("wfirst" & $withId & $mode & ".db")
          copyFile(src, p)
          copyFile(src & "-wal", p & "-wal")
          for q in [p, src]:
            let target = q
            let before = snapshot(target)
            doAssert raisesStore(proc () = discard open(target, AppId, Steps, mode)) != nil,
              "foreign_wal_first: opened"
            doAssert snapshot(target) == before,
              "foreign_wal_first: a file whose first page is in its -wal was touched"
          doAssert not fileExists(p & "-shm"), "foreign_wal_first: a -shm was made"
        discard sqlite3_close_v2(a)
      # an empty main file beside another program's -wal (SQLite would delete it) or
      # beside a -journal that holds bytes
      # the -journal with pages to put back
      let sideBytes = [rawBytes(dir / ("wfirsttrue" & $dmReadWrite & ".db-wal")),
        rawBytes(dir / ("hot-journal" & $dmReadWrite & ".db-journal"))]
      # and a missing main file beside them, which a read-write open would create
      for missing in [false, true]:
        for side in ["-wal", "-journal"]:
          let p = dir / ("emptymain" & $missing & side & ".db")
          if not missing:
            writeFile(p, "")
          writeFile(p & side, sideBytes[ord(side == "-journal")])
          let before = snapshot(p)
          for m in [dmReadWrite, dmReadOnly]:
            let mode = m
            let e = raisesStore(proc () = discard open(p, AppId, Steps, mode))
            doAssert e != nil, "foreign_wal_first: an empty or missing file beside its " &
              side & " opened"
            doAssert snapshot(p) == before and not fileExists(p & "-shm"),
              "foreign_wal_first: the " & side & " of an empty or missing file was touched"
            doAssert fileExists(p) != missing, "foreign_wal_first: the missing file was made"
    block foreign_no_id:
      # a main file with a page, no id and no tables is never ours (a file of ours
      # with bytes has its id), whatever its journal mode and schema version: with
      # version 1 it used to be taken and migrated from step 2, step 1 skipped
      for walMode in [false, true]:
        for version in [0, 1]:
          let p = dir / ("noid" & $walMode & $version & ".db")
          block:
            let h = rawOpen(p)
            h.rawExec (if walMode: "PRAGMA journal_mode=WAL;" else: "") &
              "CREATE TABLE x(a); DROP TABLE x; PRAGMA user_version=" & $version & ";"
            doAssert sqlite3_close_v2(h) == SQLITE_OK
          doAssert not fileExists(p & "-wal") and headerId(p) == 0
          for m in [dmReadWrite, dmReadOnly]:
            let mode = m
            let before = snapshot(p)
            doAssert raisesStore(proc () = discard open(p, AppId, Steps, mode)) != nil,
              "foreign_no_id: a file with no id was taken (wal " & $walMode & ", version " &
              $version & ")"
            doAssert snapshot(p) == before, "foreign_no_id: touched"

    block foreign_matrix:
      # another program's file in every journal mode, with or without an id, tables
      # and a schema version, closed, held open by its writer, or copied part way
      # through a transaction: refused, and its folder (every name and every byte)
      # as it was. The main file has bytes and no id of ours in each
      var walBytes, journalBytes = ""
      var n = 0
      for jm in ["DELETE", "TRUNCATE", "PERSIST", "MEMORY", "WAL", "OFF"]:
        for id in [0, 7]:
          for tables in [false, true]:
            for version in [0, 1]:
              for ending in ["closed", "held", "hot"]:
                inc n
                let label = jm & " id " & $id & " tables " & $tables & " version " &
                  $version & " " & ending
                let made = dir / ("mx" & $n)
                createDir(made)
                let h = rawOpen(made / "f.db")
                h.rawExec "PRAGMA journal_mode=" & jm & ";"
                if jm == "WAL":
                  h.rawExec "PRAGMA wal_autocheckpoint=0;"
                if id != 0:
                  h.rawExec "PRAGMA application_id=" & $id & ";"
                if version != 0:
                  h.rawExec "PRAGMA user_version=" & $version & ";"
                h.rawExec (if tables: "CREATE TABLE rec(a, b); INSERT INTO rec VALUES " &
                  "(1, randomblob(3000)), (2, randomblob(3000));"
                  else: "CREATE TABLE z(a); DROP TABLE z;")
                var judged = made
                if ending == "hot":
                  h.rawExec "PRAGMA cache_size=2; BEGIN;" & (if tables:
                    "UPDATE rec SET b = randomblob(3000); INSERT INTO rec SELECT a + 10, " &
                      "randomblob(5000) FROM rec;"
                    else: "CREATE TABLE new(a); INSERT INTO new VALUES (randomblob(9000)), " &
                      "(randomblob(9000));")
                  judged = dir / ("mx" & $n & "-copy")
                  copyHot(made, judged)
                  if jm == "WAL" and walBytes.len == 0:
                    walBytes = rawBytes(judged / "f.db-wal")
                  if jm == "DELETE" and tables and journalBytes.len == 0:
                    journalBytes = rawBytes(judged / "f.db-journal")
                if ending == "closed":
                  doAssert sqlite3_close_v2(h) == SQLITE_OK
                let p = judged / "f.db"
                doAssert getFileSize(p) > 0 and headerId(p) != AppId, label
                for m in [dmReadWrite, dmReadOnly]:
                  let mode = m
                  let before = folderSnapshot(judged)
                  let e = raisesStore(proc () = discard open(p, AppId, Steps, mode))
                  doAssert e != nil, "foreign_matrix: opened " & label & " " & $mode
                  doAssert folderSnapshot(judged) == before,
                    "foreign_matrix: touched " & label & " " & $mode
                if ending != "closed":
                  discard sqlite3_exec(h, "ROLLBACK", nil, nil, nil)
                  doAssert sqlite3_close_v2(h) == SQLITE_OK
                when defined(windows):
                  # on Windows a file that is still open cannot be removed: remove the
                  # connection's folder now, so a handle left by one case is named at
                  # that case (with its label), not once at the end of the whole test
                  try:
                    removeTree(made)
                  except OSError as e:
                    raise newException(OSError, "foreign_matrix: " & label & ": " & e.msg)
      # a missing or empty main file beside each kind of side file: taken only when no
      # side file holds data (a -wal with bytes, a -journal with pages to put back),
      # else refused with its folder as it was
      doAssert walBytes.len > 0 and journalBytes.len > 0
      doAssert journalBytes[16 .. 19] != "\0\0\0\0", "the journal has no pages"
      for missing in [false, true]:
        for wal in ["", "empty", "bytes"]:
          for journal in ["", "empty", "pages"]:
            inc n
            let label = (if missing: "missing" else: "empty") & " main, -wal " & wal &
              ", -journal " & journal
            let made = dir / ("mx" & $n)
            createDir(made)
            let p = made / "f.db"
            if not missing:
              writeFile(p, "")
            if wal.len > 0:
              writeFile(p & "-wal", if wal == "bytes": walBytes else: "")
            if journal.len > 0:
              writeFile(p & "-journal", if journal == "pages": journalBytes else: "")
            let data = wal == "bytes" or journal == "pages"
            for m in [dmReadOnly, dmReadWrite]:
              let mode = m
              let before = folderSnapshot(made)
              let e = raisesStore(proc () = discard open(p, AppId, Steps, mode))
              if data:
                doAssert e != nil and folderSnapshot(made) == before,
                  "foreign_matrix: " & label & " " & $mode & " was " &
                  (if e == nil: "opened" else: "touched")
              elif mode == dmReadWrite:
                doAssert e == nil, "foreign_matrix: " & label & " refused: " & e.msg
      # a main file of one byte is not empty (SQLite's own size of it is 0): refused
      # as not a database, alone and beside a -journal with pages
      for withJournal in [false, true]:
        inc n
        let made = dir / ("mx" & $n)
        createDir(made)
        let p = made / "f.db"
        writeFile(p, "x")
        if withJournal:
          writeFile(p & "-journal", journalBytes)
        for m in [dmReadWrite, dmReadOnly]:
          let mode = m
          let before = folderSnapshot(made)
          let e = raisesStore(proc () = discard open(p, AppId, Steps, mode))
          doAssert e != nil and folderSnapshot(made) == before,
            "foreign_matrix: a main file of one byte (-journal " & $withJournal & ", " &
            $mode & ") was " & (if e == nil: "opened" else: "touched")

    block side_links:
      when defined(posix):
        # a link where a side file goes: SQLite would follow it (delete, truncate or
        # write through it), so the file is refused, nothing is made and the link
        # and what it leads to stay as they are
        let far = dir / "links-far"
        createDir(far)
        writeFile(far / "precious.txt", "keep me")
        for (name, ext, target, made) in [("e", "-journal", far / "precious.txt", true),
            ("e2", "-journal", far / "notyet.db", false), ("e3", "-wal", far / "notyet-wal",
            false), ("e4", "-shm", far / "notyet-shm", false)]:
          let sub = dir / ("links-" & name)
          createDir(sub)
          let p = sub / "x.db"
          createSymlink(target, p & ext)
          for m in [dmReadWrite, dmReadOnly]:
            let mode = m
            let before = folderSnapshot(sub)
            let e = raisesStore(proc () = discard open(p, AppId, Steps, mode))
            doAssert e != nil, "side_links: opened beside a linked " & ext & " (" & name & ")"
            doAssert folderSnapshot(sub) == before and symlinkExists(p & ext) and
              not fileExists(p), "side_links: touched (" & name & ")"
            doAssert fileExists(target) == made, "side_links: the target was made (" &
              name & ")"
        doAssert readFile(far / "precious.txt") == "keep me"
        # a file of ours with a link for its -wal is refused too
        let own = dir / "links-own.db"
        block:
          discard open(own, AppId, Steps)
        createSymlink(far / "own-wal", own & "-wal")
        doAssert raisesStore(proc () = discard open(own, AppId, Steps)) != nil,
          "side_links: our file opened beside a linked -wal"
        doAssert not fileExists(far / "own-wal")

    block id_before_wal:
      # a new file of ours has the id in its main file while its first -wal holds
      # the migrations, so a crash at any point after the id is ours to open
      let path = dir / "idmain.db"
      let d = open(path, AppId, Steps)
      doAssert sizeNow(path & "-wal") > 0
      doAssert headerId(path) == AppId, "id_before_wal: the id is only in the -wal"

    block own_crash_windows:
      # the creation of a file of ours, stopped at each point: copies of the files
      # taken while a raw connection is part way
      # 1. an empty file beside an empty -wal or -journal: created
      for side in ["-wal", "-journal"]:
        let p = dir / ("crash-empty" & side & ".db")
        writeFile(p, "")
        writeFile(p & side, "")
        let d = open(p, AppId, Steps)
        doAssert d.count("t") == 0 and headerId(p) == AppId
      # 2. in the transaction that writes the id: an empty main file and a -journal
      # with no pages to put back (SQLite deletes it unread): opened, read-only too,
      # where the schema is then too old; the same journal cut short before its page
      # count, or before the end of its magic, too
      let src = dir / "crash-src.db"
      let h = rawOpen(src)
      h.rawExec "BEGIN IMMEDIATE; PRAGMA application_id=" & $AppId & ";"
      doAssert sizeNow(src) == 0 and sizeNow(src & "-journal") > 0
      let journal = rawBytes(src & "-journal")
      h.rawExec "COMMIT"
      doAssert sqlite3_close_v2(h) == SQLITE_OK
      doAssert journal.len >= 20 and journal[16 .. 19] == "\0\0\0\0"
      for cut in [journal.len, 12, 5]:
        let mid = dir / ("crash-mid" & $cut & ".db")
        writeFile(mid, "")
        writeFile(mid & "-journal", journal[0 ..< cut])
        let e = raisesStore(proc () = discard open(mid, AppId, Steps, dmReadOnly))
        doAssert e != nil and "older" in e.msg,
          "own_crash_windows: mid id, read-only: " & (if e == nil: "opened" else: e.msg)
        let d = open(mid, AppId, Steps)
        doAssert d.count("t") == 0 and headerId(mid) == AppId,
          "own_crash_windows: mid id not created"
      # 3. the id written to the main file, its -journal not yet deleted: the journal
      # is rolled back (to nothing) and the file is created
      let late = dir / "crash-late.db"
      copyFile(src, late)
      writeFile(late & "-journal", journal)
      doAssert headerId(late) == AppId
      block:
        let d = open(late, AppId, Steps)
        doAssert d.count("t") == 0 and headerId(late) == AppId
      # 4. the id committed, the write-ahead log not yet on: migrated
      let committed = dir / "crash-committed.db"
      copyFile(src, committed)
      block:
        let d = open(committed, AppId, Steps)
        let jm = d.prepare("PRAGMA journal_mode")
        doAssert jm.step() and jm.columnText(0) == "wal"
        doAssert d.count("u") == 0
      # 5. a file of ours with a hot -wal: opened, the commits in the -wal kept
      let w = rawOpen(committed)
      w.rawExec "PRAGMA wal_autocheckpoint=0; INSERT INTO t(id, n) VALUES (1, 1), (2, 2);"
      for m in [dmReadWrite, dmReadOnly]:
        let mode = m
        let p = dir / ("crash-wal" & $mode & ".db")
        copyFile(committed, p)
        copyFile(committed & "-wal", p & "-wal")
        doAssert sizeNow(p & "-wal") > 0
        let d = open(p, AppId, Steps, mode)
        doAssert d.count("t") == 2, "own_crash_windows: the -wal was lost"
      discard sqlite3_close_v2(w)

    block zero_length:
      let path = dir / "zero.db"
      writeFile(path, "")
      block:
        let d = open(path, AppId, Steps)
        doAssert d.count("t") == 0
      doAssert getFileSize(path) > 0, "zero_length: the empty file was not made a database"

    block garbage:
      let path = dir / "garbage.db"
      writeFile(path, "this is a text file, not a database, and it is long enough " &
        repeat("x", 300))
      let before = rawBytes(path)
      let e = raisesStore(proc () = discard open(path, AppId, Steps))
      doAssert e != nil and e.code == StoreNotADatabase, "garbage"
      doAssert raisesStore(proc () = discard open(path, AppId, Steps, dmReadOnly)) != nil
      doAssert rawBytes(path) == before
      doAssert raisesStore(proc () = discard open(dir / "nowhere" / "x.db", AppId, Steps)) !=
        nil
      doAssert raisesStore(proc () = discard open(dir / "absent.db", AppId, Steps,
        dmReadOnly)) != nil
      doAssert raisesStore(proc () = discard open("", AppId, Steps)) != nil

    block fifo:
      when defined(posix):
        # a FIFO named like a database is refused at once, never opened (opening it
        # waits for a writer forever)
        let path = dir / "fifo.db"
        doAssert posix.mkfifo(path.cstring, posix.Mode(0o600)) == 0
        for m in [dmReadWrite, dmReadOnly]:
          var code: Atomic[int]
          var done: Atomic[bool]
          var t: Thread[FifoArg]
          createThread(t, fifoMain, FifoArg(path: path, mode: m, code: addr code,
            done: addr done))
          let start = epochTime()
          while not done.load and epochTime() - start < 2.0:
            sleep(5)
          let waited = not done.load
          if waited:
            # unblock the reader with bytes that are not a database, so the test ends
            var fd = -1.cint
            while fd < 0:
              fd = posix.open(path.cstring, posix.O_WRONLY or posix.O_NONBLOCK)
            let junk = repeat('x', 200)
            discard posix.write(fd, junk.cstring, junk.len)
            discard posix.close(fd)
          joinThread(t)
          doAssert not waited, "fifo: open waited on a FIFO"
          doAssert code.load == StoreCantOpen, "fifo: refused with code " & $code.load

    block write_protected:
      when defined(posix):
        if geteuid() != 0: # root ignores the modes
          let sub = dir / "wp"
          createDir(sub)
          let path = sub / "wp.db"
          block:
            let d = open(path, AppId, Steps)
            doAssert d.count("t") == 0
          doAssert not fileExists(path & "-wal") and not fileExists(path & "-shm")
          let before = rawBytes(path)
          # the folder cannot take side files: a read-only open says so
          setFilePermissions(sub, {fpUserRead, fpUserExec})
          try:
            let e = raisesStore(proc () = discard open(path, AppId, Steps, dmReadOnly))
            doAssert e != nil, "write_protected: opened"
            doAssert e.code in [StoreCantOpen, StoreReadonly] and "write-protected" in e.msg and
              "side files" in e.msg, e.msg
          finally:
            setFilePermissions(sub, {fpUserRead, fpUserWrite, fpUserExec})
          doAssert rawBytes(path) == before
          # the file cannot be written: a read-write open raises instead of going on
          setFilePermissions(path, {fpUserRead})
          try:
            let e = raisesStore(proc () = discard open(path, AppId, Steps))
            doAssert e != nil and e.code == StoreReadonly,
              "write_protected: a read-only file was opened read-write"
          finally:
            setFilePermissions(path, {fpUserRead, fpUserWrite})

    block foreign_keys_in_migrations:
      # an existing file is not rebuilt in place
      let path = dir / "fk.db"
      block:
        let d = open(path, AppId, Steps)
        d.exec "INSERT INTO t(id, n) VALUES (1, 1)"
        d.exec "INSERT INTO u(id, t_id) VALUES (1, 1)"
      let before = rawBytes(path)
      let refused = raisesStore(proc () = discard open(path, AppId, @Steps &
        @["DROP TABLE t; CREATE TABLE t(id INTEGER PRIMARY KEY, n INTEGER NOT NULL);"]))
      doAssert refused != nil and "older" in refused.msg and "left as it is" in refused.msg,
        (if refused == nil: "fk: an older file was converted in place" else: refused.msg)
      doAssert rawBytes(path) == before, "fk: an older file was converted in place"
      # a new file's steps still rebuild a table, which needs foreign keys off
      let rebuild = @[Steps[0], Steps[1],
        "INSERT INTO t(id, n) VALUES (1, 1); INSERT INTO u(id, t_id) VALUES (1, 1);",
        "DROP TABLE t; CREATE TABLE t(id INTEGER PRIMARY KEY, n INTEGER NOT NULL, " &
          "note TEXT) STRICT; INSERT INTO t(id, n) VALUES (1, 5);"]
      block:
        let d = open(dir / "fk-new.db", AppId, rebuild)
        let fk = d.prepare("PRAGMA foreign_keys")
        doAssert fk.step() and fk.columnInt(0) == 1, "fk: not on after the migrations"
        doAssert d.count("u") == 1 and d.count("t") == 1, "fk: the rebuild failed"
      # a new file whose steps leave a row pointing nowhere is refused and rolled back
      let up = dir / "fk2.db"
      let broken = @Steps & @["INSERT INTO u(id, t_id) VALUES (9, 77);"]
      let e = raisesStore(proc () = discard open(up, AppId, broken))
      doAssert e != nil and e.code == StoreConstraint and "foreign key" in e.msg,
        "fk: a migration left a dangling row: " & (if e == nil: "opened" else: e.msg)
      let again = open(up, AppId, Steps)
      doAssert again.count("u") == 0, "fk: the broken migration stayed"

    block threads:
      # the readers must overlap the writer: count the reads that saw the table
      # partly filled and require some (a few tries, so a fast machine is not flaky)
      var sawPartly = false
      for attempt in 1 .. 5:
        if not sawPartly:
          let path = dir / ("threads" & $attempt & ".db")
          let w = open(path, AppId, Steps)
          var reads, bad, partly, started: Atomic[int]
          var done: Atomic[bool]
          var readers: array[4, Thread[ReaderArg]]
          for r in readers.mitems:
            createThread(r, readerMain, ReaderArg(path: path, reads: addr reads,
              bad: addr bad, partly: addr partly, started: addr started, done: addr done))
          while started.load < 4: # every reader is open before the writer starts
            sleep(1)
          let ins = w.prepare("INSERT INTO t(id, n) VALUES (?1, 0)")
          var id = 0
          for _ in 1 .. Batches:
            w.transaction:
              for _ in 1 .. 10:
                inc id
                ins.reset()
                ins.bindInt(1, id)
                doAssert not ins.step()
          done.store(true)
          joinThreads(readers)
          doAssert bad.load == 0, "threads: a reader failed or saw half a transaction"
          doAssert reads.load >= 4
          let late = open(path, AppId, Steps, dmReadOnly)
          doAssert late.count("t") == 300, "readers see what was committed"
          sawPartly = partly.load > 0
      doAssert sawPartly, "threads: no read overlapped the writer, nothing was tested"

    block locks_kept:
      when defined(posix):
        # a second connection of this process to an open file keeps the first one's
        # locks: reading the header would close a descriptor of the file and drop
        # them, and another process could then take the file from under it
        let path = dir / "locks.db"
        let first = open(path, AppId, Steps)
        first.exec "INSERT INTO t(id, n) VALUES (1, 1)"
        doAssert lockedHere(path), "locks_kept: the first connection holds no lock"
        block:
          let second = open(path, AppId, Steps, dmReadOnly)
          doAssert second.count("t") == 1
          doAssert lockedHere(path), "locks_kept: a second open dropped the locks"
        doAssert lockedHere(path), "locks_kept: closing the second dropped the locks"
        doAssert first.count("t") == 1
        # a connection closed while a statement still steps lives on with SQLite's
        # descriptor and locks (a zombie): opening the file again keeps them
        let zpath = dir / "zombie.db"
        var z = open(zpath, AppId, Steps)
        z.exec "INSERT INTO t(id, n) VALUES (1, 1), (2, 2)"
        let stepping = z.prepare("SELECT n FROM t")
        doAssert stepping.step()
        z.close()
        doAssert lockedHere(zpath), "locks_kept: the zombie holds no lock"
        block:
          let again = open(zpath, AppId, Steps)
          doAssert again.count("t") == 2
        doAssert lockedHere(zpath), "locks_kept: opening a zombie's file dropped its locks"
        doAssert stepping.step() and stepping.columnInt(0) == 2

    block store_files:
      # the files of a database open here are known, by any name of the main file,
      # with their side files, for as long as SQLite keeps them; others are not
      let path = dir / "known.db"
      let other = dir / "other.txt"
      writeFile(other, "x")
      doAssert not isStoreFile(path) and not isStoreFile(other)
      var a = open(path, AppId, Steps)
      for name in [path, path & "-wal", path & "-shm", path & "-journal"]:
        doAssert isStoreFile(name), "store_files: not known: " & name
      doAssert not isStoreFile(other) and not isStoreFile(dir / "absent.db")
      when defined(posix):
        createSymlink(path, dir / "known-link.db")
        doAssert isStoreFile(dir / "known-link.db") and isStoreFile(dir / "known-link.db-wal")
      block:
        let b = open(path, AppId, Steps, dmReadOnly)
        doAssert b.count("t") == 0
      doAssert isStoreFile(path), "store_files: closing one of two connections forgot it"
      a.close()
      doAssert not isStoreFile(path), "store_files: still known after the last close"
      # closed while a statement still steps: SQLite keeps the file, so does the list
      let zpath = dir / "known-zombie.db"
      var z = open(zpath, AppId, Steps)
      let stepping = z.prepare("SELECT 1")
      doAssert stepping.step()
      z.close()
      doAssert isStoreFile(zpath), "store_files: a zombie's file was forgotten"

    block wal_switch_waits:
      # a file just made ours (its id, the rollback journal, no tables) while another
      # connection holds its write lock, as a second program making the same file
      # does: the switch to the write-ahead log waits for it instead of giving up
      let path = dir / "switch.db"
      let h = rawOpen(path)
      h.rawExec "PRAGMA application_id=" & $AppId & ";"
      h.rawExec "BEGIN IMMEDIATE;"
      var t: Thread[Sqlite3]
      createThread(t, proc (x: Sqlite3) {.thread.} =
        sleep(300)
        discard sqlite3_exec(x, "COMMIT", nil, nil, nil), h)
      let started = epochTime()
      let e = raisesStore(proc () =
        let d = open(path, AppId, Steps, busyMs = 5000)
        doAssert d.count("t") == 0)
      let waited = epochTime() - started
      joinThread(t)
      doAssert sqlite3_close_v2(h) == SQLITE_OK
      doAssert e == nil, "wal_switch_waits: refused after " & $waited & " s: " & e.msg
      doAssert waited >= 0.25, "wal_switch_waits: opened without waiting"

    block busy_clamp:
      # a wait that does not fit a C int is clamped, not wrapped to 0 or a negative
      doAssert busyCint(int.high) == int32.high
      doAssert busyCint(0x1_0000_0000 + 300) == int32.high, "busy_clamp: wrapped"
      doAssert busyCint(-5) == 0 and busyCint(250) == 250

    block busy:
      let path = dir / "busy.db"
      let a = open(path, AppId, Steps)
      a.exec "BEGIN IMMEDIATE"
      a.exec "INSERT INTO t(id, n) VALUES (1, 1)"
      let b0 = open(path, AppId, Steps, busyMs = 0)
      let e = raisesStore(proc () = b0.exec "BEGIN IMMEDIATE")
      doAssert e != nil and e.code == StoreBusy, "busy: a second writer did not fail"
      let b1 = open(path, AppId, Steps, busyMs = 300)
      let started = epochTime()
      let e1 = raisesStore(proc () = b1.exec "BEGIN IMMEDIATE")
      doAssert e1 != nil and e1.code == StoreBusy
      doAssert epochTime() - started >= 0.25, "busy: the wait was not made"
      doAssert "another connection (another program, or another part of this one) is " &
        "using the database (waited up to 0.3 s)" in e1.msg,
        "busy: not said in plain words: " & e1.msg
      # a reader meanwhile sees the data before the open transaction, without waiting
      let r = open(path, AppId, Steps, dmReadOnly, busyMs = 0)
      doAssert r.count("t") == 0
      a.exec "COMMIT"
      b1.transaction:
        b1.exec "INSERT INTO t(id, n) VALUES (2, 2)"
      doAssert r.count("t") == 2

    block backup_and_check:
      let d = open(dir / "src.db", AppId, Steps)
      d.transaction:
        d.exec "INSERT INTO t(id, n) VALUES (1, 1), (2, 2)"
      let target = dir / "copy.db"
      d.backupTo(target)
      let c = open(target, AppId, Steps, dmReadOnly)
      doAssert c.count("t") == 2
      doAssert d.integrityCheck().len == 0
      let before = rawBytes(target)
      doAssert raisesStore(proc () = d.backupTo(target)) != nil
      doAssert rawBytes(target) == before, "backup: an existing file was overwritten"
      # a name that is taken raises with code 0, a file that cannot be made with
      # StoreCantOpen, and both say the system's reason
      let taken = raisesStore(proc () = d.backupTo(target))
      doAssert taken != nil and taken.code == 0 and
        osErrorMsg(OSErrorCode(when defined(windows): 80 else: 17)) in taken.msg,
        "backup: " & (if taken == nil: "made" else: taken.msg)
      doAssert raisesStore(proc () = d.backupTo(dir)) != nil
      let nowhere = raisesStore(proc () = d.backupTo(dir / "nowhere" / "c.db"))
      doAssert nowhere != nil and nowhere.code == StoreCantOpen and
        osErrorMsg(OSErrorCode(when defined(windows): 3 else: 2)) in nowhere.msg,
        "backup: " & (if nowhere == nil: "made" else: nowhere.msg)
      doAssert not fileExists(dir / "nowhere" / "c.db")
      # a file that is there already is never removed, whatever happens (an empty
      # one used to be taken for ours); a failed backup removes only what it made
      let held = dir / "held.db"
      writeFile(held, "mine")
      doAssert raisesStore(proc () = d.backupTo(held)) != nil
      doAssert readFile(held) == "mine", "backup: an existing file was removed"
      var closed = open(dir / "closed-src.db", AppId, Steps)
      closed.close()
      let failed = dir / "failed.db"
      doAssert raisesStore(proc () = closed.backupTo(failed)) != nil
      doAssert not fileExists(failed), "backup: the reserved file was left behind"
      let ok = dir / "ok2.db"
      d.backupTo(ok)
      doAssert fileExists(ok) and getFileSize(ok) > 0

    block backup_swap:
      when defined(linux):
        # another file takes the reserved name while the copy waits on a lock of its
        # source (a file of ours in the rollback journal), after SQLite attached the
        # target: the copy then goes into the unlinked file, and backupTo says so and
        # leaves the other file alone
        let src = dir / "swap-src.db"
        block:
          let h = rawOpen(src)
          h.rawExec "PRAGMA application_id=" & $AppId & ";" & Steps[0] & Steps[1] &
            "PRAGMA user_version=2;"
          doAssert sqlite3_close_v2(h) == SQLITE_OK
        let target = dir / "swap.db"
        var ready, go, done, lost: Atomic[bool]
        var code: Atomic[int]
        var t: Thread[SwapArg]
        createThread(t, swapMain, SwapArg(path: src, target: target, ready: addr ready,
          go: addr go, done: addr done, lost: addr lost, code: addr code))
        while not ready.load:
          sleep(1)
        let lock = rawOpen(src)
        lock.rawExec "BEGIN EXCLUSIVE"
        go.store(true)
        # attached: the reserved file has two descriptors, ours and SQLite's
        let start = epochTime()
        while descriptorsOf(target) < 2 and not done.load and epochTime() - start < 5.0:
          sleep(1)
        let attached = descriptorsOf(target) >= 2 and not done.load
        if attached:
          removeFile(target)
          writeFile(target, "theirs")
        lock.rawExec "ROLLBACK"
        joinThread(t)
        doAssert sqlite3_close_v2(lock) == SQLITE_OK
        doAssert attached, "backup_swap: the backup did not attach and wait"
        doAssert code.load == 0 and lost.load,
          "backup_swap: a copy not at the path was taken for done (code " & $code.load & ")"
        doAssert fileExists(target) and readFile(target) == "theirs",
          "backup_swap: a file that took the reserved name was removed"

    block network:
      let mounts = "overlay / overlay rw 0 0\n" &
        "srv:/export /mnt/data nfs4 rw 0 0\n" &
        "tmpfs /mnt/data/local tmpfs rw 0 0\n" &
        "//nas/share /mnt/my\\040share cifs rw 0 0\n"
      doAssert mountKind(mounts, "/home/a") == "overlay"
      doAssert mountKind(mounts, "/mnt/data") == "nfs4"
      doAssert mountKind(mounts, "/mnt/data/x/y") == "nfs4"
      doAssert mountKind(mounts, "/mnt/data/local/z") == "tmpfs"
      doAssert mountKind(mounts, "/mnt/database") == "overlay"
      doAssert mountKind(mounts, "/mnt/my share/q") == "cifs"
      # two mounts on one point: the last listed is on top
      let auto = "overlay / overlay rw 0 0\n" &
        "systemd-1 /mnt/nas autofs rw,fd=48 0 0\n" &
        "nas:/export /mnt/nas nfs4 rw 0 0\n"
      doAssert mountKind(auto, "/mnt/nas/x") == "nfs4", "network: the automount hid nfs4"
      let over = "/dev/sda1 /data ext4 rw 0 0\n//srv/s /data cifs rw 0 0\n"
      doAssert mountKind(over, "/data/q") == "cifs", "network: cifs over ext4 not seen"
      doAssert networkFileSystem(dir) == "" # a local folder
      # a link to the database is checked where the file really is too
      doAssert checkedFolders(dir / "absent.db") == @[dir]
      when defined(posix):
        let far = dir / "far"
        let near = dir / "near"
        createDir(far)
        createDir(near)
        writeFile(far / "real.db", "")
        createSymlink(far / "real.db", near / "link.db")
        let folders = checkedFolders(near / "link.db")
        doAssert folders.len == 2 and folders[0] == near and folders[1] == expandFilename(far),
          "network: the folder a link leads to is not checked: " & $folders
  finally:
    when defined(linux):
      # a file still open here cannot be removed on Windows
      for k in walkDir("/proc/self/fd"):
        let t = try: expandSymlink(k.path) except OSError: ""
        doAssert not t.startsWith(dir), "a database file is still open: " & t
    # a failed removal must not hide the failure that is already being raised
    let pending = getCurrentException()
    try:
      removeTree(dir)
    except OSError as e:
      if pending != nil:
        e.msg = "the test failed first with: " & pending.msg & "\n\nthen " & e.msg
      raise
  echo "tstore: ok"

when isMainModule:
  main()
