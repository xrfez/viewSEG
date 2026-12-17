## A small, safe layer over SQLite for the program's own database files and scratch data.
##
## Threading rule: a `Database` is opened on ONE thread and never shared. The
## program runs ORC with non-atomic reference counts, so no `ref` may be reachable
## from two threads; likewise no `Database` or `Statement` crosses a thread. Each
## thread that needs the file opens its own connection from a plain path string.
## Several readers and one writer on separate connections work (WAL).
##
## The file must be on a local disk: SQLite's locking is not reliable on a network
## file system, so `open` refuses a folder it can tell is one (Linux: the mount's
## type in /proc/self/mounts; Windows: a UNC path or a remote drive). Where it
## cannot tell (macOS, unusual mounts) the rule stands, but nothing checks it.
##
## A read-only open never changes the main file, but beside a WAL database it may
## leave `-wal` and `-shm` side files, so it needs a folder that can take them.
##
## THE RULE FOR THE REST OF THE PROGRAM: while any connection of this process is
## open on a database, no other code may open and close a descriptor of its main
## file or of its `-wal`, `-shm` or `-journal`: no `readFile`, `copyFile`, hash,
## folder snapshot or preview of them. Closing any descriptor of a file drops every
## POSIX lock the process holds on it, SQLite's too, and another program can then
## change or delete the files under the open connection. Code that reads files of
## its own asks `isStoreFile` first and leaves those alone; a copy of a database is
## made with `backupTo` only. This module keeps the rule itself: `open` reads a
## header through SQLite's own handle, and side files only by `stat` (and the
## header of a `-journal` beside a missing or empty main file, which no connection
## can have open).
##
## Failures are one catchable `StoreError` that carries SQLite's result code and
## message; a corrupt, locked or foreign file never raises a Defect.

import std/[locks, monotimes, os, strutils, times]
import ../filesystem
import ./sqlite

type
  StoreError* = object of CatchableError
    code*: int ## SQLite's primary result code, or 0 when the failure is ours

  DatabaseMode* = enum
    dmReadWrite ## opens the file, creating it; an existing older file is refused
    dmReadOnly  ## opens an existing file; refuses one that needs a newer schema

  ColumnKind* = enum
    ckNull
    ckInt
    ckFloat
    ckText
    ckBlob

  FileIdentity = tuple[device: DeviceId; file: FileId]

  Database* = object
    ## An open connection. Closed when it goes out of scope; cannot be copied.
    h: Sqlite3
    id: FileIdentity ## of its main file, in the list of `isStoreFile` when `listed`
    listed: bool
    scratch: string  ## `openScratch`: its file, removed when the connection closes

  Statement* = object
    ## A prepared statement of one `Database`, finalised when it goes out of scope.
    ## It must not outlive the thread of its connection. Parameters and columns
    ## count from 1 and 0.
    h: Stmt

const
  StoreBusy* = 5 ## the file is locked by another connection past the busy timeout
  StoreLocked* = 6
  StoreReadonly* = 8
  StoreCorrupt* = 11
  StoreCantOpen* = 14
  StoreConstraint* = 19
  StoreNotADatabase* = 26
  MaxTextBytes = int32.high.int

# ---------------------------------------------------------------- errors ---

proc storeError(code: int; msg: string): ref StoreError =
  result = newException(StoreError, msg)
  result.code = code and 0xff

const BusyKey = "store.busyMs" ## the busy wait of a connection, kept by SQLite with it

proc inWords(db: Sqlite3; code: cint; sqliteWords: string): string =
  ## SQLite's words for the result `code`, after plain ones when the file was busy.
  if (code and 0xff) == SQLITE_BUSY and db != nil:
    let ms = cast[int](sqlite3_get_clientdata(db, BusyKey))
    result = "another connection (another program, or another part of this one) " &
      "is using the database (waited up to " &
      formatFloat(ms / 1000, ffDecimal, 1) & " s): " & sqliteWords
  else:
    result = sqliteWords

proc fail(db: Sqlite3; code: cint; what: string) {.noreturn.} =
  ## Raises for the result `code` of `what`, with SQLite's own words.
  let words = if db == nil: $sqlite3_errstr(code) else: $sqlite3_errmsg(db)
  raise storeError(code, what & ": " & inWords(db, code, words))

proc toCint(n: int; what: string): cint =
  if n < 0 or n > MaxTextBytes:
    raise storeError(0, what & ": " & $n & " bytes is more than SQLite takes")
  result = cint(n)

# ------------------------------------------------- files open in this process ---

type ListedFile = tuple[id: FileIdentity; count: int; path: cstring]

var
  listLock: Lock
  listedFiles: ptr UncheckedArray[ListedFile]
    ## The main files of this process's connections (identity, how many connections,
    ## and the path they were opened by, to find their side files), for
    ## `isStoreFile` and nothing else (`open` never asks it), under `listLock`; on
    ## the shared heap.
  listedLen, listedCap: int

initLock(listLock)

proc sharedCopy(s: string): cstring =
  let p = cast[cstring](allocShared0(s.len + 1))
  if s.len > 0: copyMem(p, s.cstring, s.len)
  p

proc list(id: FileIdentity; path: string) =
  withLock listLock:
    var i = 0
    while i < listedLen and listedFiles[i].id != id:
      inc i
    if i < listedLen:
      inc listedFiles[i].count
    else:
      if listedLen == listedCap:
        listedCap = max(8, 2 * listedCap)
        listedFiles = cast[ptr UncheckedArray[ListedFile]](
          reallocShared(listedFiles, listedCap * sizeof(listedFiles[0])))
      listedFiles[listedLen] = (id, 1, sharedCopy(path))
      inc listedLen

proc unlist(id: FileIdentity) =
  withLock listLock:
    var i = 0
    while i < listedLen and listedFiles[i].id != id:
      inc i
    if i < listedLen:
      dec listedFiles[i].count
      if listedFiles[i].count == 0:
        deallocShared(listedFiles[i].path)
        listedFiles[i] = listedFiles[listedLen - 1]
        dec listedLen

const SideFiles = ["-wal", "-shm", "-journal"]

proc isListed(id: FileIdentity): bool =
  ## Whether `id` is an open database's main file, or one of its side files (a hard
  ## link to one counts): the side files are looked at by `stat` and may not exist.
  var mains: seq[string] = @[]
  withLock listLock:
    for i in 0 ..< listedLen:
      if listedFiles[i].id == id: return true
      mains.add $listedFiles[i].path
  for main in mains:
    for ext in SideFiles:
      try:
        if getFileInfo(main & ext).id == id: return true
      except OSError:
        discard # not there
  result = false

proc isStoreFile*(path: string): bool =
  ## Whether `path` is the main file of a database this process has open, or one of
  ## its `-wal`, `-shm` or `-journal` files (named so, whether or not it exists yet).
  ## Code that opens files of its own (hashes, copies, previews, folder scans) asks
  ## first and leaves these alone: see the rule at the top of this module. The files
  ## are known by their device and number, so a link or a second name for the main
  ## file or a side file counts. A file stays listed while a connection of it is
  ## open, and for good once one is closed while a statement of it is not finalised
  ## (SQLite keeps its descriptor and locks then). Files only other programs have
  ## open are not known. It only looks at files (`stat`), never opens one.
  result = false
  var mains = @[path]
  for ext in SideFiles:
    if path.endsWith(ext):
      mains.add path[0 ..< path.len - ext.len]
  for main in mains:
    try:
      result = result or isListed(getFileInfo(main).id)
    except OSError:
      discard # nothing there

proc storeCheck(path: string): bool {.nimcall, gcsafe, raises: [].} =
  {.cast(gcsafe).}:
    isStoreFile(path)

proc release(h: Sqlite3; id: FileIdentity; listed: bool) =
  ## Closes the connection `h` and takes its file off the list, unless a statement of
  ## it lives on: SQLite then keeps the connection, its descriptor and its locks
  ## until the statement is finalised, which the list cannot see, so the file stays.
  let zombie = sqlite3_next_stmt(h, nil) != nil
  discard sqlite3_close_v2(h)
  if listed and not zombie:
    unlist(id)

# -------------------------------------------------------------- database ---

proc `=destroy`*(x: Database) =
  if x.h != nil:
    release(x.h, x.id, x.listed) # a zombie until its statements are finalised
    if x.scratch.len > 0: discard fs.tryRemoveFile(x.scratch)
  `=destroy`(x.scratch)

proc `=wasMoved`*(x: var Database) =
  x.h = nil
  x.listed = false
  wasMoved(x.scratch)

proc `=copy`*(dest: var Database; src: Database) {.error.}

proc `=dup`*(src: Database): Database {.error.}

proc `=destroy`*(x: Statement) =
  if x.h != nil:
    discard sqlite3_finalize(x.h)

proc `=wasMoved`*(x: var Statement) =
  x.h = nil

proc `=copy`*(dest: var Statement; src: Statement) {.error.}

proc `=dup`*(src: Statement): Statement {.error.}

proc isOpen*(db: Database): bool =
  db.h != nil

proc handle(db: Database): Sqlite3 =
  if db.h == nil:
    raise storeError(0, "the database is closed")
  result = db.h

proc close*(db: var Database) =
  ## Closes the connection at once. Using it afterwards raises `StoreError`.
  if db.h != nil:
    release(db.h, db.id, db.listed)
    if db.scratch.len > 0: discard fs.tryRemoveFile(db.scratch)
    db.h = nil
    db.listed = false
    db.scratch = ""

proc exec*(db: Database; sql: string) =
  ## Runs the statements of `sql` (no parameters, no rows wanted).
  let h = db.handle
  var err: cstring = nil
  let rc = sqlite3_exec(h, sql.cstring, nil, nil, addr err)
  if rc != SQLITE_OK:
    var words = if err != nil: $err else: $sqlite3_errstr(rc)
    if err != nil:
      sqlite3_free(err)
    raise storeError(rc, inWords(h, rc, words))

proc changes*(db: Database): int64 =
  ## Rows the last insert, update or delete changed.
  sqlite3_changes64(db.handle)

proc inTransaction*(db: Database): bool =
  ## Whether a transaction is open on this connection.
  sqlite3_get_autocommit(db.handle) == 0

proc lastInsertRowId*(db: Database): int64 =
  sqlite3_last_insert_rowid(db.handle)

# ------------------------------------------------------------ statements ---

proc prepare*(db: Database; sql: string): Statement =
  ## Compiles one statement. Raises when `sql` is not valid, holds nothing, or holds
  ## more than one statement (only whitespace, comments and `;` may follow the first).
  let h = db.handle
  var st: Stmt = nil
  var tail: cstring = nil
  let rc = sqlite3_prepare_v2(h, sql.cstring, toCint(sql.len, "prepare"), addr st,
    addr tail)
  if rc != SQLITE_OK:
    fail(h, rc, "prepare")
  if st == nil:
    raise storeError(0, "prepare: the statement is empty")
  result = Statement(h: st) # finalised by its destructor if the check below raises
  let used = cast[int](tail) - cast[int](sql.cstring)
  if used < sql.len:
    # what follows is empty when SQLite compiles it to no statement at all
    var more: Stmt = nil
    let rc2 = sqlite3_prepare_v2(h, tail, cint(sql.len - used), addr more, nil)
    if more != nil:
      discard sqlite3_finalize(more)
    if rc2 != SQLITE_OK or more != nil:
      raise storeError(0, "prepare: more than one statement (use exec for scripts)")

proc check(s: Statement; rc: cint; what: string) =
  if rc != SQLITE_OK:
    fail(sqlite3_db_handle(s.h), rc, what)

proc live(s: Statement): Stmt =
  if s.h == nil:
    raise storeError(0, "the statement is finalised")
  result = s.h

proc index(i: int): cint =
  if i < 0 or i > 32766:
    raise storeError(0, "no such parameter: " & $i)
  result = cint(i)

proc column(s: Statement; i: int): cint =
  ## The index `i` of a column of the current row; raises when there is no current
  ## row (before `step`, after it returned false) or the row has no such column.
  let h = s.live
  if i < 0 or i >= int(sqlite3_data_count(h)):
    raise storeError(0, "no row or no such column: " & $i)
  result = cint(i)

proc bindInt*(s: Statement; i: int; v: int64) =
  ## Parameters count from 1.
  s.check(sqlite3_bind_int64(s.live, index(i), v), "bind")

proc bindFloat*(s: Statement; i: int; v: float64) =
  ## A NaN is stored as NULL by SQLite (it has no NaN value): bind NULL on purpose
  ## and keep the meaning in the schema.
  s.check(sqlite3_bind_double(s.live, index(i), v), "bind")

proc bindText*(s: Statement; i: int; v: string) =
  ## The text is copied by SQLite before this returns.
  s.check(sqlite3_bind_text(s.live, index(i), v.cstring, toCint(v.len, "bind"),
    SQLITE_TRANSIENT), "bind")

proc bindBlob*(s: Statement; i: int; v: openArray[byte]) =
  ## The bytes are copied by SQLite before this returns. An empty blob is stored
  ## as an empty blob, not as NULL.
  if v.len == 0:
    s.check(sqlite3_bind_zeroblob(s.live, index(i), 0), "bind")
  else:
    s.check(sqlite3_bind_blob(s.live, index(i), addr v[0],
      toCint(v.len, "bind"), SQLITE_TRANSIENT), "bind")

proc bindNull*(s: Statement; i: int) =
  s.check(sqlite3_bind_null(s.live, index(i)), "bind")

proc clearBindings*(s: Statement) =
  discard sqlite3_clear_bindings(s.live)

proc step*(s: Statement): bool =
  ## Advances: true when a row is ready to read, false when the statement is done.
  ## Raises on every other outcome, a locked file past the busy timeout (code
  ## `StoreBusy`) included.
  let h = s.live
  let rc = sqlite3_step(h)
  case rc
  of SQLITE_ROW: result = true
  of SQLITE_DONE: result = false
  else: fail(sqlite3_db_handle(h), rc, "step")

proc reset*(s: Statement) =
  ## Rewinds the statement to run again; bindings stay (see `clearBindings`).
  discard sqlite3_reset(s.live)

proc columnCount*(s: Statement): int =
  int(sqlite3_column_count(s.live))

proc columnKind*(s: Statement; i: int): ColumnKind =
  ## Reading a column of a statement with no current row, or past its last column,
  ## raises `StoreError` (as every `column...` proc does).
  case sqlite3_column_type(s.live, s.column(i))
  of SQLITE_INTEGER: ckInt
  of SQLITE_FLOAT: ckFloat
  of SQLITE_TEXT: ckText
  of SQLITE_BLOB: ckBlob
  else: ckNull

proc columnIsNull*(s: Statement; i: int): bool =
  sqlite3_column_type(s.live, s.column(i)) == SQLITE_NULL

proc columnInt*(s: Statement; i: int): int64 =
  ## Raises `StoreError` on NULL: a NULL is not a number, and 0 would hide it. Test
  ## `columnIsNull` first where NULL is allowed.
  let h = s.live
  let c = s.column(i)
  if sqlite3_column_type(h, c) == SQLITE_NULL:
    raise storeError(0, "column " & $i & " is NULL, not an integer")
  result = sqlite3_column_int64(h, c)

proc columnFloat*(s: Statement; i: int): float64 =
  ## NaN and NULL are the same thing for a float column: SQLite stores a NaN as NULL,
  ## so NULL reads back as NaN (never as 0.0).
  let h = s.live
  let c = s.column(i)
  if sqlite3_column_type(h, c) == SQLITE_NULL:
    result = NaN
  else:
    result = sqlite3_column_double(h, c)

proc columnText*(s: Statement; i: int): string =
  ## The text of the column, copied (it may hold NUL bytes). NULL reads as "".
  let h = s.live
  let c = s.column(i)
  let p = sqlite3_column_text(h, c) # first: the length is that of the text
  let n = int(sqlite3_column_bytes(h, c))
  result = newString(n)
  if n > 0 and p != nil:
    copyMem(addr result[0], p, n)

proc columnBlob*(s: Statement; i: int): seq[byte] =
  ## The bytes of the column, copied. NULL and an empty blob read as empty (use
  ## `columnIsNull` to tell them apart).
  let h = s.live
  let c = s.column(i)
  let p = sqlite3_column_blob(h, c)
  let n = int(sqlite3_column_bytes(h, c))
  result = newSeq[byte](n)
  if n > 0 and p != nil:
    copyMem(addr result[0], p, n)

template withColumnBlob*(s: Statement; i: int; name, body: untyped) =
  ## Runs `body` with `name` an `openArray[byte]` over SQLite's own bytes of the
  ## column: nothing is copied. The view is valid only inside `body`, and only until
  ## the statement steps, resets or is read as another type.
  block:
    let h = s.live
    let c = s.column(i)
    let p = sqlite3_column_blob(h, c)
    let n = int(sqlite3_column_bytes(h, c))
    let view = cast[ptr UncheckedArray[byte]](p)
    template name(): untyped {.inject.} =
      toOpenArray(view, 0, n - 1)
    body

# --------------------------------------------------------- one-off reads ---

proc queryInt(db: Database; sql: string): int64 =
  ## The first column of the first row of `sql` as an integer, 0 when no row.
  let st = db.prepare(sql)
  if st.step():
    result = st.columnInt(0)

proc queryTexts(db: Database; sql: string; limit: int): seq[string] =
  let st = db.prepare(sql)
  while result.len < limit and st.step():
    result.add st.columnText(0)

# ----------------------------------------------------------- transactions ---

proc rollbackQuietly*(db: Database) =
  ## Ends an open transaction without raising (used while an error propagates).
  if db.h != nil:
    discard sqlite3_exec(db.h, "ROLLBACK", nil, nil, nil)

template transaction*(db: Database; body: untyped) =
  ## `BEGIN IMMEDIATE`, `body`, `COMMIT`: the write lock is taken first, so a
  ## writer waits (the busy timeout) instead of failing half way. Any exception
  ## rolls back and goes on, and so does leaving `body` by `return` or `break`: only
  ## reaching its end commits. `db` is named three times: pass a name. No nesting.
  db.exec "BEGIN IMMEDIATE"
  var transactionDone = false
  try:
    body
    db.exec "COMMIT"
    transactionDone = true
  finally:
    if not transactionDone:
      db.rollbackQuietly()

# ------------------------------------------------------- network file systems ---

const NetworkFileSystems = ["nfs", "nfs4", "cifs", "smb3", "smbfs", "smb2", "afs", "ncpfs",
  "coda", "ceph", "glusterfs", "lustre", "fuse.sshfs", "fuse.glusterfs", "fuse.rclone",
  "davfs", "fuse.davfs"]

when defined(windows):
  proc getDriveTypeW(root: WideCString): uint32 {.importc: "GetDriveTypeW", stdcall,
    dynlib: "kernel32".}

proc mountKind*(mounts, dir: string): string =
  ## The file system type of the mount that holds `dir` (an absolute path with its
  ## links resolved), from the text of /proc/self/mounts: the longest mount point
  ## that is a parent of `dir` wins, and of two mounts on the same point the LAST
  ## listed (the one on top: an automount's real file system follows its autofs
  ## entry). "" when none is listed.
  result = ""
  var best = -1
  for line in mounts.splitLines:
    let f = line.splitWhitespace
    if f.len >= 3:
      let mount = f[1].replace("\\040", " ")
      let inside = dir == mount or mount == "/" or dir.startsWith(mount & "/")
      if inside and mount.len >= best:
        best = mount.len
        result = f[2]

proc networkFileSystem*(folder: string): string =
  ## What kind of network file system `folder` is on ("nfs", "cifs", "network drive"),
  ## or "" when it is local or cannot be told.
  result = ""
  when defined(linux):
    try:
      # first: touching the folder triggers an automount, so the table lists it
      let path = expandFilename(folder)
      let kind = mountKind(readFile("/proc/self/mounts"), path)
      if kind in NetworkFileSystems:
        result = kind
    except OSError, IOError:
      discard
  elif defined(windows):
    let path = absolutePath(folder)
    if path.startsWith("\\\\") and not path.startsWith("\\\\?\\") or
        path.toUpperAscii.startsWith("\\\\?\\UNC\\"):
      result = "network share"
    elif path.len >= 2 and path[1] == ':':
      if getDriveTypeW(newWideCString(path[0 .. 1] & "\\")) == 4: # DRIVE_REMOTE
        result = "network drive"

proc checkedFolders*(path: string): seq[string] =
  ## The folders `open` checks for a network file system: the folder `path` names,
  ## and, when the file exists, the folder it really is in (a link in a local folder
  ## may lead onto a network share). Windows does not resolve links here.
  let folder = path.parentDir
  result = @[if folder.len == 0: "." else: folder]
  if fileExists(path): # follows links
    try:
      let real = expandFilename(path).parentDir
      if real notin result:
        result.add real
    except OSError:
      discard

# ------------------------------------------------------------------- open ---

proc toWal(db: Database; busyMs: int) =
  ## `PRAGMA journal_mode=WAL`, tried again while it is busy until `busyMs` is up:
  ## the switch turns a read transaction into a write one, and SQLite gives up at
  ## once, without its busy wait, while another connection holds the write lock (as
  ## one making the same new file does).
  let deadline = getMonoTime() + initDuration(milliseconds = busyMs)
  var wait = 1
  var done = false
  while not done:
    try:
      let now = queryTexts(db, "PRAGMA journal_mode=WAL", 1)
      if now.len == 0 or now[0].toLowerAscii != "wal":
        raise storeError(0, "cannot use the write-ahead log on this file system")
      done = true
    except StoreError as e:
      if e.code != StoreBusy or getMonoTime() >= deadline:
        raise
      sleep(wait)
      wait = min(2 * wait, 50)

proc settle(db: Database; mode: DatabaseMode; busyMs: int) =
  ## The settings every connection gets. Foreign keys stay off until `open` has run
  ## the migrations (a `PRAGMA foreign_keys` inside a transaction has no effect).
  if mode == dmReadWrite:
    db.toWal(busyMs)
    db.exec "PRAGMA synchronous=NORMAL"
  db.exec "PRAGMA foreign_keys=OFF"
  db.exec "PRAGMA trusted_schema=OFF"

proc vet(id: int64; version: int; hasTables: bool; appId: int32; newest: int) =
  ## Raises for a foreign file (another application id, or none and tables or a
  ## schema version: a file of ours without its id is new and empty), for a negative
  ## schema version (no step makes one) and for one made by a newer program.
  if id == 0 and (hasTables or version != 0) or id != 0 and id != int64(appId):
    raise storeError(0, "this is not a database of this program (application id " &
      $id & ")")
  if version < 0:
    raise storeError(0, "the schema version " & $version & " is not one this program " &
      "writes; the file is left as it is")
  if version > newest:
    raise storeError(0, "this database was made by a newer version of the program " &
      "(schema " & $version & ", this one knows " & $newest & "); it is left as it is")

proc read(db: Database; appId: int32; newest: int): int =
  ## The schema version of an existing file, after checking that it is ours:
  ## raises for a foreign file and for one made by a newer program. One statement,
  ## so one snapshot: another connection that makes the file meanwhile is not seen
  ## half way (its id not yet, its tables already).
  let st = db.prepare("SELECT (SELECT application_id FROM pragma_application_id), " &
    "(SELECT user_version FROM pragma_user_version), " &
    "(SELECT count(*) FROM sqlite_schema)")
  discard st.step() # a SELECT of values always gives its row
  let version = int(st.columnInt(1))
  vet(st.columnInt(0), version, st.columnInt(2) > 0, appId, newest)
  result = version

proc journalHasPages(path: string): bool =
  ## Whether the rollback journal `path` holds pages to put back: its header is the
  ## journal magic, then (bytes 16..19) the page count of the database before the
  ## transaction. One without the whole magic yet, or of a database that had no
  ## pages, holds nothing to replay, and SQLite deletes it unread beside an empty
  ## main file (`hasHotJournal`). One that cannot be read is judged to hold some.
  const Magic = [0xd9'u8, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7]
  var f: File
  if not system.open(f, path, fmRead):
    return true
  var head: array[20, byte]
  var got = 0
  try:
    got = f.readBuffer(addr head[0], head.len)
  finally:
    f.close()
  result = got == head.len and head.toOpenArray(0, Magic.high) == Magic and
    (head[16] or head[17] or head[18] or head[19]) != 0

proc sideWithData(path: string): string =
  ## The side file ("-wal" or "-journal") of the database `path` that holds data
  ## SQLite would use or delete, "" when none does: anything but an empty regular
  ## file holds data, except a `-journal` with no pages to put back.
  result = ""
  for ext in ["-wal", "-journal"]:
    if result.len == 0:
      try:
        let info = getFileInfo(path & ext, followSymlink = false)
        let regular = info.kind == pcFile and not info.isSpecial
        if not regular or (info.size > 0 and (ext == "-wal" or journalHasPages(path & ext))):
          result = ext
      except OSError:
        discard # not there

proc refuseSides(path: string) =
  ## Raises when a side file of the missing or empty main file `path` holds data,
  ## unless the main file has bytes by now (another connection of ours made it).
  let side = sideWithData(path)
  if side.len > 0:
    var size = 0'i64
    try:
      size = getFileInfo(path).size
    except OSError:
      discard # still missing
    if size == 0:
      raise storeError(0, "this is not a database of this program, or one it " &
        "never finished creating (the file is missing or empty and its " & side &
        " file holds data); it is left as it is")

proc precheck(path: string) =
  ## What is judged before SQLite opens `path`, by `stat` alone (no descriptor of
  ## the main file is opened): anything but a regular file (or a link to one) is
  ## refused, as opening a FIFO waits for a writer forever; so is a file with a link
  ## for a side file; a missing or empty main file is judged by its side files
  ## (`refuseSides`), so a refusal creates nothing. Side files are only looked at
  ## (`lstat`), except the header of a `-journal` (`journalHasPages`).
  var info = default(FileInfo)
  var there = true
  try:
    info = getFileInfo(path)
  except OSError:
    there = false
  if there and (info.kind != pcFile or info.isSpecial): # a FIFO is a special pcFile
    raise storeError(StoreCantOpen, "not a regular file")
  for ext in ["-wal", "-journal", "-shm"]:
    # SQLite would follow a link there: write, truncate or delete through it
    if symlinkExists(path & ext):
      raise storeError(StoreCantOpen, "its " & ext & " file is a link; it is left as " &
        "it is")
  if not there or info.size == 0:
    refuseSides(path)

proc judgeOpened(h: Sqlite3; path: string; appId: int32; newest: int) =
  ## Judges the file SQLite has just opened from its size and first bytes, read
  ## through SQLite's own handle before any statement runs: no statement has
  ## recovered a hot journal or WAL, checkpointed or made a `-shm` yet (a statement
  ## on a foreign file would), and no descriptor of ours touches the main file. It
  ## is the file SQLite has, whatever happened to the path since `precheck`. The
  ## header's schema version can lag behind a WAL that holds a newer one, so `open`
  ## checks again once statements run.
  ##
  ## A file of ours carries the application id in its main file from its first
  ## committed write on (`claim`), so a main file with bytes and without our id is
  ## never ours, whatever its tables, version or journal mode. Only a missing or
  ## empty main file is taken, and only when no side file beside it holds data.
  var f: SqliteFile = nil
  if sqlite3_file_control(h, "main", SQLITE_FCNTL_FILE_POINTER, addr f) != SQLITE_OK or
      f == nil or f.pMethods == nil:
    raise storeError(StoreCantOpen, "the file cannot be read")
  # empty when not even one byte can be read: SQLite's own size of a file of one
  # byte is 0 (`unixFileSize`), and such a file is not empty
  var first: array[1, byte]
  let r1 = f.pMethods.xRead(f, addr first[0], 1, 0)
  if r1 == SQLITE_IOERR_SHORT_READ:
    refuseSides(path) # emptied, or made by another connection, since it was looked at
  elif r1 != SQLITE_OK:
    fail(nil, r1, "read")
  else:
    var head: array[108, byte]
    let rc = f.pMethods.xRead(f, addr head[0], cint(head.len), 0)
    if rc != SQLITE_OK and rc != SQLITE_IOERR_SHORT_READ:
      fail(nil, rc, "read")
    const Magic = "SQLite format 3\0"
    var sqlite = rc == SQLITE_OK # a short read: fewer bytes than a header
    for i in 0 ..< Magic.len:
      sqlite = sqlite and head[i] == byte(Magic[i])
    if not sqlite:
      raise storeError(StoreNotADatabase, "file is not a database")
    proc be32(at: int): uint32 =
      (uint32(head[at]) shl 24) or (uint32(head[at + 1]) shl 16) or
        (uint32(head[at + 2]) shl 8) or uint32(head[at + 3])
    let id = int64(cast[int32](be32(68)))
    if id != int64(appId):
      raise storeError(0, "this is not a database of this program (application id " &
        $id & "); it is left as it is")
    vet(id, int(cast[int32](be32(60))), false, appId, newest) # signed, as SQLite

proc claim(db: Database; appId: int32; newest: int) =
  ## Writes the application id into a file that has none (a new or empty one), in a
  ## transaction of its own and in the rollback journal, before `settle` turns the
  ## write-ahead log on: so a file of ours has the id in its main file from its first
  ## committed write, which is what `judgeOpened` relies on. A crash part way leaves
  ## an empty main file beside a `-journal` with no pages to put back, which opens.
  if db.queryInt("PRAGMA application_id") == 0:
    db.transaction:
      # again inside the lock: another connection may have claimed it meanwhile
      discard db.read(appId, newest)
      if db.queryInt("PRAGMA application_id") == 0:
        if queryTexts(db, "PRAGMA journal_mode", 1) == @["wal"]:
          raise storeError(0, "this is not a database of this program (it uses the " &
            "write-ahead log and has no application id)")
        db.exec "PRAGMA application_id=" & $appId

proc busyCint*(ms: int): cint =
  ## A busy wait in milliseconds as SQLite takes it: never negative, never wrapped.
  cint(clamp(ms, 0, int(int32.high)))

var scratchCount {.threadvar.}: int # this thread's scratch files so far, for their names

proc openScratch*(dir: string; stem: string): Database =
  ## Opens a private, disposable database in a new file in folder `dir`, on the current
  ## thread: `<dir>/<stem>.<thread>.<n>.<process id>.tmp`. Its pages stay in SQLite's cache
  ## and spill to that file only, never to a folder SQLite picks itself (`TMPDIR`,
  ## `SQLITE_TMPDIR`), so the caller chooses the disk: the program's index cache folder, else
  ## the temp folder. The file is removed when the connection closes (a crash leaves it). A
  ## folder that cannot take the file raises `StoreError`.
  inc scratchCount
  var f: File
  var path = ""
  try:
    path = fs.createTemporary(f, dir / stem & "." & $getThreadId() & "." & $scratchCount)
    fs.closeChecked(f, path)
  except IOError as e:
    if path.len > 0: discard fs.tryRemoveFile(path)
    raise storeError(0, "open a scratch database: " & e.msg)
  let flags = SQLITE_OPEN_READWRITE or SQLITE_OPEN_FULLMUTEX
  var h: Sqlite3 = nil
  let rc = sqlite3_open_v2(path.cstring, addr h, flags, nil)
  result = Database(h: h, scratch: path) # removed by the destructor if anything below raises
  if rc != SQLITE_OK:
    if h == nil: discard fs.tryRemoveFile(path)
    fail(h, rc, "open the scratch database " & path)

proc fileUri(path: string): string =
  ## `path` as an SQLite file URI (its `%`, `?` and `#` escaped), for the immutable mode.
  result = "file:"
  let p = when defined(windows): "/" & path.replace('\\', '/') else: path
  for c in p:
    if c in {'%', '?', '#'} or c < ' ': result.add '%' & toHex(ord(c), 2)
    else: result.add c
  result.add "?immutable=1"

var betweenSchemaReads* {.threadvar.}: proc () {.nimcall, gcsafe.}
  ## Called from a read-write `open` after the schema version is read and before
  ## the table count, inside that read transaction (a test's hook). Nil unless set
  ## on this thread. Cleared before the call, so it is not re-entered.

proc readVersionAndTables(db: Database; appId: int32; newest: int):
    tuple[version, tables: int] =
  ## The schema version and the table count in one deferred read transaction
  ## (`BEGIN`, not `BEGIN IMMEDIATE`: a write lock is not taken just to look).
  ## A creation's schema steps commit only after `settle` has set
  ## `journal_mode=WAL`. In that mode a read transaction sees one snapshot from
  ## its first read until it ends: another connection's commit in between is not
  ## visible (SQLite, "Isolation In SQLite"; WAL, "Concurrency"). Two autocommit
  ## statements can straddle that commit (version 0, then tables already there)
  ## and refuse a new file as older. A retry of that refusal is not used: the
  ## same sentence refuses a file that is older, and this read does not produce
  ## the false pair. Seen not at all, the caller takes the write lock, which
  ## waits as for a busy database, and reads the version again.
  db.exec "BEGIN"
  var done = false
  try:
    result.version = db.read(appId, newest)
    if betweenSchemaReads != nil:
      let hook = betweenSchemaReads
      betweenSchemaReads = nil
      hook()
    result.tables = int(db.queryInt(
      "SELECT count(*) FROM sqlite_schema WHERE type = 'table'"))
    db.exec "COMMIT"
    done = true
  finally:
    if not done:
      db.rollbackQuietly()

proc open*(path: string; appId: int32; migrations: openArray[string];
    mode = dmReadWrite; busyMs = 30_000; immutable = false): Database =
  ## Opens (read-write: creates) the database file `path`.
  ## `appId` (not 0) names the program's files: a SQLite file with another id or a
  ## file that is not SQLite is refused. `migrations` are SQL scripts in order:
  ## step n takes a new file from version n-1 to n, and the file's `user_version`
  ## says how many have been applied. They run only for a new file (version 0 and
  ## no tables), in one transaction. An existing file whose version is older is
  ## refused untouched: it is not converted in place. A file whose version is newer
  ## than `migrations` holds is refused untouched.
  ## A read-write open reads the version and the table count in one deferred read
  ## transaction, so a creation another connection commits in that window is seen
  ## whole or not at all. Seen not at all, this open waits for that connection's
  ## lock as it does for a busy database, then reads the version again under its
  ## own write lock, instead of refusing the file as older.
  ## A file that is not ours is refused from its size and first bytes, read through
  ## SQLite's handle before any statement runs: a foreign file's hot journal or WAL
  ## is not recovered, checkpointed or given a `-shm` (an empty or missing file is
  ## created).
  ## Only a missing or empty file is made ours: its application id is committed in
  ## the rollback journal, as its first write, before the write-ahead log is turned
  ## on, so a file of ours with bytes in it has the id in its main file. A file with
  ## bytes and without our id is refused whatever it holds, and so is an empty or
  ## missing one beside a `-wal` with bytes or a `-journal` with pages to put back
  ## (SQLite would delete either). A crash while the id is
  ## written leaves an empty file beside a `-journal` with no pages, which opens (and
  ## so does a second program opening the file meanwhile); a crash at any later
  ## point opens and recovers. A foreign file that happens to carry this program's
  ## application id is taken as ours: the id is the only mark a file has.
  ## Read-write sets the write-ahead log, `synchronous=NORMAL`, foreign keys, and
  ## waits up to `busyMs` for another connection's lock (a reader with no wait
  ## fails while a writer commits); a write-protected file raises `StoreReadonly`.
  ## The 30 s default is long because the first commit of a new file was seen to
  ## take 18 s on a busy disk; `open` therefore never runs on the UI thread.
  ## A new file's steps run with foreign keys OFF (a table rebuild needs it; the
  ## pragma has no effect inside a transaction), then `PRAGMA foreign_key_check`
  ## runs before the commit: rows that break a key roll the steps back and raise
  ## `StoreError`. Foreign keys are ON once `open` returns.
  ## Read-only never changes the main file, so a file that needs a newer schema is
  ## refused. It may still create `-wal` and `-shm` side files beside a WAL
  ## database, so the folder must allow that (else `StoreError`, code `StoreCantOpen`
  ## or `StoreReadonly`, says so). `immutable` (read-only only) uses SQLite's immutable
  ## mode instead: no lock is taken, no side file is made or read, so a write-ahead log
  ## beside the file is not seen. Use it only for a file nothing writes, with no `-wal`
  ## beside it, to read it leaving nothing behind.
  doAssert not immutable or mode == dmReadOnly, "an immutable open is read-only"
  doAssert appId != 0, "an application id of 0 names no program"
  if path.len == 0:
    raise storeError(0, "open: no file name")
  for folder in checkedFolders(path):
    let net = networkFileSystem(folder)
    if net.len > 0:
      raise storeError(0, "open " & path & ": the folder is on a network file system (" &
        net & "); the database needs a local disk")
  try:
    precheck(path) # before SQLite: a refused missing file is not created
  except StoreError as e:
    raise storeError(e.code, "open " & path & ": " & e.msg)
  result = Database()
  let flags = (if mode == dmReadOnly: SQLITE_OPEN_READONLY
    else: SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE) or SQLITE_OPEN_FULLMUTEX or
    (if immutable: SQLITE_OPEN_URI else: 0)
  var h: Sqlite3 = nil
  let name = if immutable: fileUri(path) else: path
  let rc = sqlite3_open_v2(name.cstring, addr h, flags, nil)
  result.h = h # closed by the destructor if anything below raises
  if rc != SQLITE_OK:
    fail(h, rc, "open " & path)
  try:
    judgeOpened(h, path, appId, migrations.len) # before any statement
  except StoreError as e:
    raise storeError(e.code, "open " & path & ": " & e.msg)
  try:
    result.id = getFileInfo(path).id
    # SQLite puts the side files beside a link's target, so the list keeps the real path
    let real = try: expandFilename(path) except OSError: absolutePath(path)
    list(result.id, real)
    result.listed = true
    setStoreCheck(storeCheck) # from now on the file system refuses these files
  except OSError:
    discard # gone again: SQLite reports it
  discard sqlite3_busy_timeout(h, busyCint(busyMs))
  discard sqlite3_set_clientdata(h, BusyKey, cast[pointer](int(busyCint(busyMs))), nil)
  discard sqlite3_db_config(h, SQLITE_DBCONFIG_DEFENSIVE, 1.cint, nil)
  if mode == dmReadWrite and sqlite3_db_readonly(h, "main") == 1:
    # SQLite opens a write-protected file read-only without a word
    raise storeError(StoreReadonly, "open " & path & ": the file is write-protected")
  try:
    if mode == dmReadOnly:
      let version = result.read(appId, migrations.len)
      if version < migrations.len:
        raise storeError(0, "this database is older than the program (schema " &
          $version & ", needs " & $migrations.len & ") and is open read-only")
      result.settle(mode, busyMs)
    else:
      # an existing older file is never converted in place. Only a new file
      # (version 0, no tables) gets its schema created. The refusal is before any write.
      # version and tables come from one read transaction: a creation committed
      # between the two reads is seen whole or not at all.
      let looked = result.readVersionAndTables(appId, migrations.len)
      let version = looked.version
      let tables = looked.tables
      if version < migrations.len and (version > 0 or tables > 0):
        raise storeError(0, "this database is older than the program (schema " &
          $version & ", needs " & $migrations.len & "); it is left as it is")
      result.claim(appId, migrations.len) # before the write-ahead log
      result.settle(mode, busyMs)
      # no write lock unless there is something to write: an up-to-date file opens
      # while another connection is writing
      if version < migrations.len:
        doAssert version == 0 and tables == 0,
          "open does not convert an older file in place"
        result.transaction:
          # again inside the lock: another process may have migrated meanwhile
          let now = result.read(appId, migrations.len)
          for n in now ..< migrations.len:
            result.exec migrations[n]
            result.exec "PRAGMA user_version=" & $(n + 1)
          # before the commit, so a violation rolls the migrations back
          let broken = result.prepare("PRAGMA foreign_key_check")
          if broken.step():
            raise storeError(StoreConstraint, "a migration left rows that break a " &
              "foreign key (table " & broken.columnText(0) & ")")
    result.exec "PRAGMA foreign_keys=ON"
  except StoreError as e:
    # a WAL file read with no `-shm` to use and none to make fails in either way
    if mode == dmReadOnly and e.code in [StoreCantOpen, StoreReadonly]:
      raise storeError(e.code, "open " & path & ": the folder is write-protected " &
        "and a read-only open needs to create its side files (-wal, -shm) there")
    raise storeError(e.code, "open " & path & ": " & e.msg)

# ------------------------------------------------------- a file's first bytes ---

const HeaderLen* = 100 ## the bytes of a database file's header

proc readHeader*(path: string; head: var array[HeaderLen, byte]): int =
  ## Reads up to `HeaderLen` bytes from the start of the file `path` with a descriptor of
  ## its own, and gives how many it got; raises `IOError` when it cannot be opened or read, and for a
  ## file of a database this process has open (`isStoreFile`).
  ## For a file that no connection of ours has open (a copy fetched from elsewhere): it is
  ## how a caller learns, before SQLite sees the file, that it must not be opened at all
  ## (SQLite writes side files beside a file in the write-ahead mode, even to read it).
  if isStoreFile(path):
    raise newException(IOError, path & " is open in the store: closing a second " &
      "descriptor of it would drop SQLite's locks")
  var f: File
  if not system.open(f, path, fmRead):
    raise newException(IOError, "cannot open " & path)
  try:
    result = f.readBuffer(addr head[0], head.len)
  finally:
    f.close()

type SchemaLook* = enum
  slOlder    ## this program's file, and older than the version asked for
  slNotOlder ## missing, empty, foreign, current, newer, not a database, held, or unreadable
  slUnread   ## the header was read and says ours and older, but the live version cannot be read

proc probeVersion(path: string; busyMs: int): tuple[version, cookie: int] =
  ## The `user_version` and schema cookie (`schema_version`) a read-only connection
  ## sees, in one snapshot; version -1 when they cannot be read. May create `-shm`.
  ## Does not change the main file and does not migrate. The file is listed while
  ## the connection is open, and taken off the list on close.
  result = (-1, 0)
  var h: Sqlite3 = nil
  let rc = sqlite3_open_v2(path.cstring, addr h,
    SQLITE_OPEN_READONLY or SQLITE_OPEN_FULLMUTEX, nil)
  if h == nil: return
  var held = Database(h: h)
  if rc != SQLITE_OK: return
  try:
    held.id = getFileInfo(path).id
    let real = try: expandFilename(path) except OSError: absolutePath(path)
    list(held.id, real)
    held.listed = true
    discard sqlite3_busy_timeout(h, busyCint(busyMs))
    let st = held.prepare("SELECT (SELECT user_version FROM pragma_user_version), " &
      "(SELECT schema_version FROM pragma_schema_version)")
    discard st.step() # a SELECT of values always gives its row
    result = (int(st.columnInt(0)), int(st.columnInt(1)))
  except CatchableError:
    result = (-1, 0)

proc schemaVersion*(path: string; appId: int32; newest: int; busyMs = 30_000):
    tuple[look: SchemaLook; version: int] {.raises: [].} =
  ## How old the database at `path` is, without migrating it and without changing
  ## its main file. `slOlder` when it is this program's (`appId`) and its live
  ## schema version is below `newest`: `version` is that. A write-ahead log that
  ## holds a newer version than the header is read through a read-only connection
  ## (`probeVersion`), which may create `-shm`. `slNotOlder` when it is missing,
  ## empty, foreign, current, newer, or not a database, when it is a new file with
  ## our id and no schema yet (version 0, schema cookie 0: no table was ever made in
  ## it; another open is making it, or one stopped before its first schema step was
  ## committed, and `open` makes its schema), when this process already
  ## holds it (the open that holds it already judged it; a second descriptor is
  ## not taken), or when the header cannot be read. An unreadable header does not
  ## show the file is older: the caller opens it, and that open names a real
  ## failure. `slUnread` only when the header was read, says it is ours and older,
  ## but the live version cannot be read: the caller must not migrate it.
  result = (slNotOlder, 0)
  if newest <= 0 or appId == 0 or path.len == 0: return
  if isStoreFile(path): return
  var info: FileInfo
  try:
    info = getFileInfo(path, followSymlink = false)
  except OSError:
    return
  if info.kind != pcFile or info.size < HeaderLen: return
  var head: array[HeaderLen, byte]
  var got = 0
  try:
    got = readHeader(path, head)
  except CatchableError:
    return
  if got < HeaderLen: return
  const Magic = "SQLite format 3\0"
  for i, c in Magic:
    if head[i] != byte(c): return
  func be32(at: int): uint32 =
    (uint32(head[at]) shl 24) or (uint32(head[at + 1]) shl 16) or
      (uint32(head[at + 2]) shl 8) or uint32(head[at + 3])
  if cast[int32](be32(68)) != appId: return
  var ver = int(cast[int32](be32(60)))
  var cookie = int(be32(40))
  if ver < 0 or ver >= newest: return
  try:
    if sideWithData(path).len > 0:
      let live = probeVersion(path, busyMs)
      if live.version < 0: return (slUnread, 0)
      if live.version >= newest: return
      (ver, cookie) = live
    if ver > 0 or cookie != 0: # version 0 with no schema is new, not older
      result = (slOlder, ver)
  except CatchableError:
    result = (slUnread, 0)

# ----------------------------------------------------------- care of a file ---

proc dataVersion*(db: Database): int64 =
  ## SQLite's `data_version`: it differs from the last value read on this connection
  ## when another connection committed a change since (this connection's own commits
  ## do not move it). Compare it for equality only.
  db.queryInt("PRAGMA data_version")

proc integrityCheck*(db: Database; limit = 100): seq[string] =
  ## The problems `PRAGMA integrity_check` finds, at most `limit`; empty when the
  ## file is sound.
  for line in queryTexts(db, "PRAGMA integrity_check(" & $max(limit, 1) & ")", limit):
    if line != "ok":
      result.add line

proc schemaGaps*(db: Database; migrations: openArray[string]): seq[string] =
  ## What `migrations` define that `db` lacks: a table, index, trigger or view by its
  ## name, a column as `table.column`, in the order the steps make them. Empty when
  ## `db` holds all of it (it may hold more). The steps run on a private in-memory
  ## database, never on `db` and never on a file. A database whose version says
  ## current but that an earlier build of the same step made shows here.
  var h: Sqlite3 = nil
  let rc = sqlite3_open_v2(":memory:", addr h, SQLITE_OPEN_READWRITE or
    SQLITE_OPEN_CREATE or SQLITE_OPEN_FULLMUTEX, nil)
  var made = Database(h: h)
  if rc != SQLITE_OK:
    fail(h, rc, "open the reference schema")
  for step in migrations:
    made.exec step
  let names = made.prepare("SELECT type, name FROM sqlite_schema WHERE type IN " &
    "('table', 'index', 'trigger', 'view') AND name NOT LIKE 'sqlite_%' ORDER BY rowid")
  let columns = made.prepare("SELECT name FROM pragma_table_info(?1)")
  let has = db.prepare("SELECT 1 FROM sqlite_schema WHERE type = ?1 AND name = ?2")
  let hasColumn = db.prepare("SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2")
  while names.step():
    let kind = names.columnText(0)
    let name = names.columnText(1)
    has.reset()
    has.bindText(1, kind)
    has.bindText(2, name)
    if not has.step():
      result.add name
    elif kind == "table":
      columns.reset()
      columns.bindText(1, name)
      while columns.step():
        let column = columns.columnText(0)
        hasColumn.reset()
        hasColumn.bindText(1, name)
        hasColumn.bindText(2, column)
        if not hasColumn.step():
          result.add name & "." & column

when defined(windows):
  from std/winlean import nil
else:
  from std/posix import nil

type Reserved = object
  ## A file made by an exclusive create and held open while it is written, so that
  ## no other file can take its identity (device and number) meanwhile.
  id: tuple[device: DeviceId; file: FileId]
  when defined(windows):
    h: winlean.Handle
  else:
    fd: cint

proc nameTaken(err: OSErrorCode): bool =
  when defined(windows):
    int32(err) in [80'i32, 183] # ERROR_FILE_EXISTS, ERROR_ALREADY_EXISTS
  else:
    int32(err) == posix.EEXIST

proc reserve(path: string): Reserved =
  ## Makes an empty file at `path` only if nothing is there and holds it open. A
  ## name that is taken raises with code 0, a file that cannot be made with
  ## `StoreCantOpen`; both say the system's reason.
  var err = OSErrorCode(0)
  when defined(windows):
    # shared, so that SQLite can write it and it can be removed while it is held
    let h = winlean.createFileW(newWideCString(path), winlean.GENERIC_READ,
      winlean.FILE_SHARE_READ or winlean.FILE_SHARE_WRITE or winlean.FILE_SHARE_DELETE,
      nil, winlean.CREATE_NEW, winlean.FILE_ATTRIBUTE_NORMAL, 0)
    var info = default(winlean.BY_HANDLE_FILE_INFORMATION)
    if h == winlean.INVALID_HANDLE_VALUE:
      err = osLastError()
    elif winlean.getFileInformationByHandle(h, addr info) == 0:
      err = osLastError()
      discard winlean.closeHandle(h)
      discard tryRemoveFile(path) # made just now
    else:
      # the identity as `getFileInfo` gives it
      let index = uint64(cast[uint32](info.nFileIndexLow)) or
        (uint64(cast[uint32](info.nFileIndexHigh)) shl 32)
      result = Reserved(h: h, id: (DeviceId(info.dwVolumeSerialNumber), cast[FileId](index)))
  else:
    let fd = posix.open(path.cstring, posix.O_CREAT or posix.O_EXCL or posix.O_WRONLY or
      posix.O_CLOEXEC, posix.Mode(0o600))
    if fd < 0:
      err = osLastError()
    else:
      try:
        result = Reserved(fd: fd, id: getFileInfo(FileHandle(fd)).id)
      except OSError as e:
        err = OSErrorCode(e.errorCode)
        discard posix.close(fd)
        discard tryRemoveFile(path) # made just now
  if err != OSErrorCode(0):
    raise storeError(if nameTaken(err): 0 else: StoreCantOpen,
      "backup: " & path & ": " & osErrorMsg(err))

proc release(r: Reserved) =
  when defined(windows):
    discard winlean.closeHandle(r.h)
  else:
    discard posix.close(r.fd)

proc removeIfHeld(r: Reserved; path: string) =
  ## Removes `path` while it still names the held file: not when another file, or a
  ## link, has taken the name since.
  try:
    let now = getFileInfo(path, followSymlink = false)
    if now.kind == pcFile and now.id == r.id:
      discard tryRemoveFile(path)
  except OSError:
    discard # nothing there any more

proc backupTo*(db: Database; path: string) =
  ## Writes a compacted, consistent copy of the database to `path` (`VACUUM INTO`),
  ## even while other connections write. Refuses to overwrite an existing file: the
  ## name is reserved with an exclusive create first and held open while the copy is
  ## written; on a failure it is removed only while it still names that reserved
  ## file, never a file that was there before or took its place; when another file
  ## took the name while the copy was written, it raises. A name that is taken
  ## raises with code 0, a file that cannot be made with `StoreCantOpen`; both say
  ## the system's reason.
  if path.len == 0:
    raise storeError(StoreCantOpen, "backup: no file name")
  let held = reserve(path)
  try:
    let st = db.prepare("VACUUM INTO ?1")
    st.bindText(1, path)
    discard st.step()
    # the copy went into the file SQLite attached by name before it waited for the
    # source: is that still the file the name gives?
    var there = false
    try:
      there = getFileInfo(path, followSymlink = false).id == held.id
    except OSError:
      discard # gone
    if not there:
      raise storeError(0, "backup: " & path & ": the copy is not there (another file " &
        "took the name while it was written)")
  except StoreError:
    held.removeIfHeld(path) # ours: reserved above
    raise
  finally:
    held.release()
