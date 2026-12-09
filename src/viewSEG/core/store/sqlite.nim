## The raw binding to the SQLite C library, compiled into the program from the
## amalgamation in `third_party/sqlite3/`. Private to `core/store`: callers use
## `store/db`. No system SQLite is ever loaded (no `dynlib`), so a machine's own
## copy, whatever its version or options, cannot change what the program does.
##
## Compile options (every one is a decision; the amalgamation is not edited):
## - `SQLITE_THREADSAFE=1` (serialized): each connection belongs to one thread by
##   our rule, so the mutex is never contended and costs a few nanoseconds a call;
##   in exchange a slip in that rule is a wait, not a corrupted heap.
## - `SQLITE_DEFAULT_MEMSTATUS=0`: no global allocation counters behind a mutex
##   (the program does not read them); malloc stays lock-free across threads.
## - `SQLITE_DEFAULT_WAL_SYNCHRONOUS=1`: a WAL database syncs at checkpoints, not at
##   every commit (a power cut loses the last commits, never corrupts).
## - `SQLITE_OMIT_LOAD_EXTENSION`: no loadable extensions, so no `dlopen` of a file
##   a database or a user names, and no `-ldl`.
## - `SQLITE_OMIT_SHARED_CACHE`: the shared cache is deprecated and not wanted.
## - `SQLITE_OMIT_DEPRECATED`: only the supported interfaces are compiled in.
## - `SQLITE_DQS=0`: "double quotes" are identifiers only, never a string by accident.
## - `SQLITE_ENABLE_RTREE`: the `R*Tree` index, for station coordinates.
## - `SQLITE_LIKE_DOESNT_MATCH_BLOBS`: LIKE and GLOB on a blob are not matches.
## - `SQLITE_USE_ALLOCA`: small scratch memory on the stack.
## - WAL is part of the library (no option); `-O2` is SQLite's own advice and is
##   given in debug builds too, so tests do not run the library unoptimised;
##   `-w` silences the warnings of code we do not own.
## No other optional module is enabled (JSON is in the default build).
##
## The object is compiled once per cache (Nim keys it by file and flags), so it
## costs a single compile of about 30 s on a cold cache and nothing after.

const
  sqliteFlags = "-O2 -w -DSQLITE_THREADSAFE=1 -DSQLITE_DEFAULT_MEMSTATUS=0 " &
    "-DSQLITE_DEFAULT_WAL_SYNCHRONOUS=1 -DSQLITE_OMIT_LOAD_EXTENSION " &
    "-DSQLITE_OMIT_SHARED_CACHE -DSQLITE_OMIT_DEPRECATED -DSQLITE_DQS=0 " &
    "-DSQLITE_ENABLE_RTREE -DSQLITE_LIKE_DOESNT_MATCH_BLOBS -DSQLITE_USE_ALLOCA"

# relative to this file; written with "/" so the Windows cross-build finds it too
{.compile("../../../../third_party/sqlite3/sqlite3.c", sqliteFlags).}

type
  Sqlite3* = ptr object ## a connection (`sqlite3*`)
  Stmt* = ptr object ## a prepared statement (`sqlite3_stmt*`)
  IoMethods* {.incompleteStruct.} = object
    ## The first members of `sqlite3_io_methods`, in its order (only these are used).
    iVersion*: cint
    xClose*: proc (f: SqliteFile): cint {.cdecl, gcsafe.}
    xRead*: proc (f: SqliteFile; buf: pointer; n: cint; offset: int64): cint {.cdecl, gcsafe.}
    xWrite*: pointer
    xTruncate*: pointer
    xSync*: pointer
    xFileSize*: proc (f: SqliteFile; size: ptr int64): cint {.cdecl, gcsafe.}
  SqliteFileObj* {.incompleteStruct.} = object
    ## `sqlite3_file`: an open file of a VFS, its methods first.
    pMethods*: ptr IoMethods
  SqliteFile* = ptr SqliteFileObj

const
  SQLITE_OK* = 0.cint
  SQLITE_BUSY* = 5.cint
  SQLITE_ROW* = 100.cint
  SQLITE_DONE* = 101.cint
  SQLITE_OPEN_READONLY* = 0x1.cint
  SQLITE_OPEN_READWRITE* = 0x2.cint
  SQLITE_OPEN_CREATE* = 0x4.cint
  SQLITE_OPEN_URI* = 0x40.cint
  SQLITE_OPEN_FULLMUTEX* = 0x10000.cint
  SQLITE_INTEGER* = 1.cint
  SQLITE_FLOAT* = 2.cint
  SQLITE_TEXT* = 3.cint
  SQLITE_BLOB* = 4.cint
  SQLITE_NULL* = 5.cint
  SQLITE_DBCONFIG_DEFENSIVE* = 1010.cint
  SQLITE_FCNTL_FILE_POINTER* = 7.cint
  SQLITE_IOERR_SHORT_READ* = 522.cint

let SQLITE_TRANSIENT* = cast[pointer](-1) ## SQLite copies the bound bytes at once

{.push cdecl, importc.}
proc sqlite3_libversion*(): cstring
proc sqlite3_open_v2*(filename: cstring; db: ptr Sqlite3; flags: cint; vfs: cstring): cint
proc sqlite3_close_v2*(db: Sqlite3): cint
proc sqlite3_exec*(db: Sqlite3; sql: cstring; cb: pointer; arg: pointer;
  err: ptr cstring): cint
proc sqlite3_free*(p: pointer)
proc sqlite3_errmsg*(db: Sqlite3): cstring
proc sqlite3_errstr*(code: cint): cstring
proc sqlite3_busy_timeout*(db: Sqlite3; ms: cint): cint
proc sqlite3_db_config*(db: Sqlite3; op: cint): cint {.varargs.}
proc sqlite3_changes64*(db: Sqlite3): int64
proc sqlite3_get_autocommit*(db: Sqlite3): cint
proc sqlite3_last_insert_rowid*(db: Sqlite3): int64
proc sqlite3_db_readonly*(db: Sqlite3; name: cstring): cint
proc sqlite3_db_handle*(st: Stmt): Sqlite3
proc sqlite3_next_stmt*(db: Sqlite3; st: Stmt): Stmt
proc sqlite3_file_control*(db: Sqlite3; name: cstring; op: cint; arg: pointer): cint
proc sqlite3_set_clientdata*(db: Sqlite3; name: cstring; data: pointer;
  destructor: pointer): cint
proc sqlite3_get_clientdata*(db: Sqlite3; name: cstring): pointer
proc sqlite3_prepare_v2*(db: Sqlite3; sql: cstring; n: cint; st: ptr Stmt;
  tail: ptr cstring): cint
proc sqlite3_step*(st: Stmt): cint
proc sqlite3_reset*(st: Stmt): cint
proc sqlite3_clear_bindings*(st: Stmt): cint
proc sqlite3_finalize*(st: Stmt): cint
proc sqlite3_bind_parameter_count*(st: Stmt): cint
proc sqlite3_bind_int64*(st: Stmt; i: cint; v: int64): cint
proc sqlite3_bind_double*(st: Stmt; i: cint; v: cdouble): cint
proc sqlite3_bind_text*(st: Stmt; i: cint; s: cstring; n: cint; d: pointer): cint
proc sqlite3_bind_blob*(st: Stmt; i: cint; p: pointer; n: cint; d: pointer): cint
proc sqlite3_bind_zeroblob*(st: Stmt; i: cint; n: cint): cint
proc sqlite3_bind_null*(st: Stmt; i: cint): cint
proc sqlite3_column_count*(st: Stmt): cint
proc sqlite3_data_count*(st: Stmt): cint
proc sqlite3_column_type*(st: Stmt; i: cint): cint
proc sqlite3_column_bytes*(st: Stmt; i: cint): cint
proc sqlite3_column_int64*(st: Stmt; i: cint): int64
proc sqlite3_column_double*(st: Stmt; i: cint): cdouble
proc sqlite3_column_text*(st: Stmt; i: cint): pointer
proc sqlite3_column_blob*(st: Stmt; i: cint): pointer
{.pop.}
