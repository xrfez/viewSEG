## The file system, as the viewer calls it: every call the viewer makes to
## the file system itself, for the user's files and its own, goes through
## `fs` (`fs.getFileInfo(path)`, `fs.walkDir(dir)`, `fs.open(f, path)`), so
## that a drive that answers slowly, stops answering or fails can be tested
## without one.
##
## A network drive can take seconds over a `stat`, stop answering for
## minutes, or go away while a file is open. The viewer copes by never
## calling the file system on the UI thread (docs/architecture.md,
## "Network drives") and by never waiting without a bound for a thread that
## may be stuck in it; this module is where that is tested from.
##
## - **The calls.** Each mirrors the `std/os` call of its name, with the same
##   results and errors, and is preceded by the *hook* (`setFsHook`): none in
##   the program, so a call costs one atomic load more than the call itself.
##   A test's hook (`tests/utils/faultyfs`) sees each call's kind (`FsOp`) and
##   path, and may make it slow (it returns late, or moves `now` on), hang
##   (it blocks until the test lets it go) or fail (it raises `OSError`, as a
##   drive that went away does: then a call that answers with a `bool` says
##   false, and a read raises `IOError`, as `std/os` does). A close
##   (`closeChecked`, `foClose`) is seen after the file is closed, not before,
##   and a failed close raises `IOError` in the words a full disk's close uses,
##   with the file already closed.
## - **Mapped reads.** parseSEG reads a seismic file through a memory map, and
##   its reads cannot go through here: a page of the map that the drive does
##   not deliver holds the thread that touched it, in the kernel, and one it
##   cannot deliver at all ends the program (SIGBUS on POSIX, an in-page
##   error on Windows) until parseSEG guards its maps. `mappedRead` marks the
##   places where such a read is about to happen (the open's walk of the
##   headers, each chunk a panel's reader takes in): it does nothing but call
##   the hook, so a test hangs or slows the thread there as the kernel would.
##   A read of header blocks alone (a file's own headers read with its open,
##   a record's or a trace's the Headers window shows) is marked apart
##   (`headers = true`, `foHeaders`), so that a test can hold those alone.
##   What stays untestable: a fault inside parseSEG's own decode threads, and
##   the crash on a page that cannot be read.
## - **Database files.** While a database is open (`core/store/db`), a call that
##   would open a descriptor on one of its files refuses it with an `IOError`
##   ("... is a viewSEG database file: it is read only through the database"):
##   closing any descriptor of such a file drops the locks SQLite holds on it.
##   The names `.vsdb`, `.vsdb-wal`, `.vsdb-shm` and `.vsdb-journal` are refused
##   in any letter case, and the store's check (`setStoreCheck`) refuses a link or
##   another name for an open database. `refuseDbFile` is for code that hands a
##   path to a library which opens files itself.
## - **Its clock.** `fs.now` is the monotonic clock plus what a test hook has
##   moved it on (`advanceFsClock`): the times the viewer measures against
##   the file system (how long a read took, how long a job has not answered)
##   are taken from it, so a test simulates a slow drive or a minute's hang
##   without waiting for it.
##
## Paths are made absolute and normalized without the file system
## (`core/state`'s `canonical`): that touches no drive. The program's
## assets (themes, fonts: `view/theme`, `ui/imgui/fonts`) and the probe of
## its own folders at start (`platform/paths`) are read outside this module,
## from the program's folder and the configuration folder.

import std/[atomics, monotimes, os, strutils, times]
when defined(windows):
  from std/winlean import nil
else:
  from std/posix import nil

export FileInfo, PathComponent, FileMode, MonoTime

type
  FsOp* = enum
    ## What a call does, for the hook.
    foStat = "stat"          ## asks a file's or a folder's kind, size or time, or whether it exists
    foList = "list"          ## reads a folder's names
    foOpen = "open"          ## opens a file, to read or to write
    foRead = "read"          ## reads bytes from a file opened here
    foWrite = "write"        ## makes a folder, moves, copies or removes a file, sets its time
    foMapped = "mapped read" ## the mapped memory of a seismic file is read next (parseSEG)
    foHeaders = "header read"
      ## the same, for header blocks alone: a file's own, a record's, a trace's
    foClose = "close"
      ## closes a file opened here, after the close. Its own kind, not
      ## `foWrite`: a close is not a write the existing faults named, and
      ## `fault`'s default set stays those kinds, so a test does not start
      ## failing closes it did not ask for.

  FileSystem* = object
    ## The file system the viewer calls: `fs`. Its calls are those of
    ## `std/os` of the same names, through the hook.

  FsHook* = proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].}
    ## Called before each call (after it for a close: `foClose`), on the thread
    ## that makes it; it may sleep, block, or raise `OSError` to fail the call.

  StoreCheck* = proc (path: string): bool {.nimcall, gcsafe, raises: [].}
    ## Whether `path` is a file of a database this program has open (the store's
    ## `isStoreFile`). It must only look at the file (stat), never open it.

const fs* = FileSystem()
  ## The file system: `fs.getFileInfo(path)`.

var
  hook: Atomic[pointer]       # an `FsHook`; nil for none
  ioHook: Atomic[pointer]     # a test seam: raises `IOError` (an unmapped read that fails)
  offset: Atomic[int64]       # ns `now` is ahead of the monotonic clock
  storeCheck: Atomic[pointer] # a `StoreCheck`; nil until the store opens a database

proc setFsHook*(h: FsHook) =
  ## Calls `h` before every call from now on (after a close); nil for none (tests).
  hook.store(cast[pointer](h))

proc setIoHook*(h: proc (path: string) {.nimcall, gcsafe, raises: [IOError].}) =
  ## Calls `h` from `mappedRead` after the file-system hook; nil for none.
  ## A test uses it to make a read raise `IOError`, as an unmapped read that
  ## fails does (`parseSEG`'s `raiseReadFailed`).
  ioHook.store(cast[pointer](h))

proc setStoreCheck*(check: StoreCheck) =
  ## Makes every call that would open a descriptor on a file refuse the files
  ## `check` names, whatever their names (a link, a second name): the store
  ## sets it when it opens its first database. This module knows no database.
  storeCheck.store(cast[pointer](check))

const DbSuffixes = [".vsdb", ".vsdb-wal", ".vsdb-shm", ".vsdb-journal"]

func hasDbName*(path: string): bool =
  ## Whether `path` ends with the name of a database file or of one of its side
  ## files, in any letter case (Windows names are not case-sensitive).
  result = false
  for suffix in DbSuffixes:
    if path.len >= suffix.len and
        cmpIgnoreCase(path[path.len - suffix.len .. path.high], suffix) == 0:
      return true

proc isDbFile(path: string): bool {.raises: [].} =
  ## By name; by the name a link leads to (a database that is not open too); and
  ## by file identity, through the store's check. Looks at files only (`lstat`,
  ## `realpath`, `stat`), never opens one.
  result = hasDbName(path)
  if not result:
    try:
      if os.symlinkExists(path): result = hasDbName(os.expandFilename(path))
    except OSError:
      discard # it does not resolve: judged as before
  if not result:
    let check = cast[StoreCheck](storeCheck.load(moRelaxed))
    result = check != nil and check(path)

proc refusal(path: string): string =
  path & " is a viewSEG database file: it is read only through the database"

proc refuse(path: string) {.raises: [IOError].} =
  ## Raises `IOError` for a database file or a side file of one: any descriptor
  ## the program closes on it drops the locks SQLite holds on it.
  if isDbFile(path): raise newException(IOError, refusal(path))

proc refuseDbFile*(_: FileSystem; path: string) {.raises: [IOError].} =
  ## Raises `IOError` ("... is a viewSEG database file: it is read only through the
  ## database") when `path` is a database file or a side file of one. Called before
  ## handing a path to code that opens files itself (parseSEG).
  refuse(path)

proc advanceFsClock*(d: Duration) =
  ## Moves `fs.now` on by `d`, as if that much time had passed (tests: a slow
  ## or a hung drive, without waiting).
  discard offset.fetchAdd(d.inNanoseconds)

proc now*(_: FileSystem): MonoTime {.inline.} =
  ## The clock the viewer measures its waits on the file system with: the
  ## monotonic clock, plus what a test moved it on.
  getMonoTime() + initDuration(nanoseconds = offset.load(moRelaxed))

template enter(op: FsOp; path: string) =
  let h = cast[FsHook](hook.load(moRelaxed))
  if h != nil: h(op, path)

# ----------------------------------------------------------------- stat --

proc getFileInfo*(_: FileSystem; path: string; followSymlink = true): FileInfo {.
    raises: [OSError].} =
  ## `os.getFileInfo`: raises `OSError` when `path` cannot be looked at.
  enter(foStat, path)
  os.getFileInfo(path, followSymlink)

proc isDirectory*(_: FileSystem; path: string): bool {.raises: [OSError].} =
  ## Checks whether `path` leads to a directory. Raises `OSError` if metadata cannot be read.
  when defined(windows):
    enter(foStat, path)
    let handle = winlean.createFileW(newWideCString(path), 0'i32,
      winlean.FILE_SHARE_DELETE or winlean.FILE_SHARE_READ or winlean.FILE_SHARE_WRITE,
      nil, winlean.OPEN_EXISTING, winlean.FILE_FLAG_BACKUP_SEMANTICS, 0)
    if handle == winlean.INVALID_HANDLE_VALUE: raiseOSError(osLastError(), path)
    defer: discard winlean.closeHandle(handle)
    var info: winlean.BY_HANDLE_FILE_INFORMATION
    if winlean.getFileInformationByHandle(handle, addr info) == 0:
      raiseOSError(osLastError(), path)
    const kindMask = winlean.FILE_ATTRIBUTE_DIRECTORY or winlean.FILE_ATTRIBUTE_REPARSE_POINT
    result = (info.dwFileAttributes and kindMask) == winlean.FILE_ATTRIBUTE_DIRECTORY
  else:
    result = fs.getFileInfo(path).kind == pcDir

proc fileExists*(_: FileSystem; path: string): bool {.raises: [].} =
  ## `os.fileExists`: false also when the drive does not answer.
  try:
    enter(foStat, path)
  except OSError:
    return false
  os.fileExists(path)

proc dirExists*(_: FileSystem; path: string): bool {.raises: [].} =
  ## `os.dirExists`: false also when the drive does not answer.
  try:
    enter(foStat, path)
  except OSError:
    return false
  os.dirExists(path)

proc sameFile*(_: FileSystem; a, b: string): bool {.raises: [OSError].} =
  ## `os.sameFile`: whether two paths name one file; raises `OSError` when
  ## either cannot be looked at.
  enter(foStat, a)
  enter(foStat, b)
  os.sameFile(a, b)

proc getFileSize*(_: FileSystem; path: string): int64 {.raises: [OSError].} =
  ## `os.getFileSize`; of the file a link points to, on Windows too (where
  ## `os.getFileSize` answers the link's own size, 0).
  enter(foStat, path)
  when defined(windows):
    os.getFileInfo(path).size
  else:
    os.getFileSize(path)

proc isRegularFile*(_: FileSystem; path: string): bool {.raises: [].} =
  ## Whether `path`, followed through links, is a plain file: not a folder, a
  ## pipe, a socket or a device (opening a pipe waits for a writer, forever).
  ## False also when it is not there or the drive does not answer.
  try:
    enter(foStat, path)
    when defined(windows):
      result = os.getFileInfo(path).kind == pcFile
    else:
      var st: posix.Stat
      result = posix.stat(path.cstring, st) == 0 and posix.S_ISREG(st.st_mode)
  except OSError:
    result = false

proc getLastModificationTime*(_: FileSystem; path: string): Time {.raises: [OSError].} =
  ## `os.getLastModificationTime`.
  enter(foStat, path)
  os.getLastModificationTime(path)

when defined(windows):
  proc finalPathNameByHandle(h: winlean.Handle; buf: WideCString; size: int32;
    flags: int32): int32 {.importc: "GetFinalPathNameByHandleW", dynlib: "kernel32", stdcall.}

  proc getLongPathNameW(short: WideCString; long: WideCString; size: int32): int32 {.
    importc: "GetLongPathNameW", dynlib: "kernel32", stdcall.}

  proc longPath(path: string): string =
    ## `path` with its 8.3 short names written out; "" when Windows cannot say (the path is
    ## not there, the drive does not answer).
    let wide = newWideCString(path)
    var buf = newWideCString(1024)
    var got = getLongPathNameW(wide, buf, 1024)
    if got > 1024:
      buf = newWideCString(got)
      got = getLongPathNameW(wide, buf, got)
    if got > 0:
      result = $buf

  proc finalPath(path: string): string =
    ## The path `path` leads to with its links resolved, as Windows gives it
    ## (the file's own letter case); "" when it cannot be had.
    let h = winlean.createFileW(newWideCString(path), 0'i32,
      winlean.FILE_SHARE_READ or winlean.FILE_SHARE_WRITE or winlean.FILE_SHARE_DELETE, nil,
      winlean.OPEN_EXISTING, winlean.FILE_FLAG_BACKUP_SEMANTICS, 0)
    if h == winlean.INVALID_HANDLE_VALUE:
      return ""
    var buf = newWideCString(1024)
    var got = finalPathNameByHandle(h, buf, 1024, 0)
    if got > 1024:
      buf = newWideCString(got)
      got = finalPathNameByHandle(h, buf, got, 0)
    discard winlean.closeHandle(h)
    if got > 0:
      result = $buf
      if result.startsWith("\\\\?\\UNC\\"):
        result = "\\\\" & result.substr(8)
      elif result.startsWith("\\\\?\\"):
        result = result.substr(4)

proc expandFilename*(_: FileSystem; path: string): string {.raises: [OSError].} =
  ## `os.expandFilename`: the full path, with its links resolved (on Windows
  ## `os.expandFilename` leaves links alone, so `GetFinalPathNameByHandle`
  ## does it, when it can; failing that `GetLongPathName` writes out 8.3 short names such as
  ## `RUNNER~1`). A drive letter mapped to a network share is not resolved to its UNC path
  ## here: that would ask the network.
  enter(foStat, path)
  when defined(windows):
    result = os.expandFilename(path)
    let final = finalPath(result)
    if final.len > 0:
      result = final
    else:
      # no handle to the folder (a right it denies): at least the short names are written out
      let long = longPath(result)
      if long.len > 0:
        result = long
  else:
    result = os.expandFilename(path)

# ----------------------------------------------------------------- list --

iterator walkDir*(_: FileSystem; dir: string; relative = false;
    checkDir = false): tuple[kind: PathComponent; path: string] =
  ## `os.walkDir`. With `checkDir`, raises `OSError` if opening the folder fails.
  enter(foList, dir)
  for x in os.walkDir(dir, relative = relative, checkDir = checkDir):
    yield x

when not defined(windows):
  proc checkedLinkKind(path: string): PathComponent =
    var info: posix.Stat
    if posix.stat(path.cstring, info) == 0:
      result = if posix.S_ISDIR(info.st_mode): pcLinkToDir else: pcLinkToFile
    else:
      let code = osLastError()
      if code notin [OSErrorCode(posix.ENOENT), OSErrorCode(posix.ENOTDIR)]:
        raiseOSError(code, path)
      result = pcLinkToFile

  proc checkedEntryKind(path: string): PathComponent =
    var info: posix.Stat
    if posix.lstat(path.cstring, info) != 0:
      raiseOSError(osLastError(), path)
    if posix.S_ISLNK(info.st_mode):
      result = checkedLinkKind(path)
    elif posix.S_ISDIR(info.st_mode):
      result = pcDir
    else:
      result = pcFile

iterator walkDirChecked*(_: FileSystem; dir: string): tuple[kind: PathComponent; path: string] =
  ## Lists the immediate children of `dir`. Raises `OSError` if opening or
  ## reading the directory fails, including a failure to resolve a link's type.
  ## Missing link targets are still listed as links to files.
  enter(foList, dir)
  when defined(windows):
    for entry in os.walkDir(dir, checkDir = true):
      yield entry
  else:
    let handle = posix.opendir(dir.cstring)
    if handle == nil: raiseOSError(osLastError(), dir)
    defer: discard posix.closedir(handle)
    while true:
      posix.errno = 0
      let entry = posix.readdir(handle)
      if entry == nil:
        if posix.errno != 0: raiseOSError(osLastError(), dir)
        break
      let name = $cast[cstring](addr entry.d_name)
      if name notin [".", ".."]:
        let path = dir / name
        let kind =
          when compiles(entry.d_type):
            case entry.d_type
            of posix.DT_DIR: pcDir
            of posix.DT_LNK: checkedLinkKind(path)
            of posix.DT_UNKNOWN: checkedEntryKind(path)
            else: pcFile
          else:
            checkedEntryKind(path)
        yield (kind, path)

iterator walkFiles*(_: FileSystem; pattern: string): string =
  ## `os.walkFiles`.
  enter(foList, pattern.parentDir)
  for x in os.walkFiles(pattern):
    yield x

# ----------------------------------------------------------- open, read --

proc open*(_: FileSystem; f: var File; path: string; mode = fmRead): bool {.
    raises: [IOError].} =
  ## `open(File)`: false when it cannot be opened, the drive failing too. Raises
  ## `IOError` for a database file (see `fs.refuseDbFile`).
  try:
    enter(foOpen, path)
  except OSError:
    return false
  refuse(path)
  open(f, path, mode)

proc openForUpdate*(_: FileSystem; path: string): File =
  ## Opens an existing file for reading and writing without truncation or read-ahead.
  ## A second read must see changes another program made since the first.
  enter(foOpen, path)
  refuse(path)
  result = open(path, fmReadWriteExisting, bufSize = 0)

proc getFileInfo*(_: FileSystem; f: File; path: string): FileInfo =
  ## Reads the identity, size and times of the open file, even if its name has changed.
  enter(foStat, path)
  result = os.getFileInfo(f)

proc seek*(_: FileSystem; f: File; offset: int64) {.inline.} =
  ## Positions an open file for the next read or write at byte `offset`.
  f.setFilePos(offset)

proc readBuffer*(_: FileSystem; f: File; path: string; buffer: pointer; len: Natural): int {.
    raises: [IOError].} =
  ## `readBuffer` from `f`, opened here from `path`.
  try:
    enter(foRead, path)
  except OSError as e:
    raise newException(IOError, e.msg)
  readBuffer(f, buffer, len)

proc readFile*(_: FileSystem; path: string): string {.raises: [IOError].} =
  ## `os.readFile`. Raises `IOError` for a database file.
  try:
    enter(foOpen, path)
  except OSError as e:
    raise newException(IOError, e.msg)
  refuse(path)
  try:
    enter(foRead, path)
  except OSError as e:
    raise newException(IOError, e.msg)
  system.readFile(path)

proc mappedRead*(_: FileSystem; path: string; headers = false) {.raises: [OSError].} =
  ## Marks that the mapped memory of seismic file `path` is read next (by
  ## parseSEG), its header blocks alone with `headers`: nothing but the hook,
  ## which may hold the thread as a drive that does not answer would, or
  ## raise as one that went away.
  enter(if headers: foHeaders else: foMapped, path)

proc unmappedFail*(_: FileSystem; path: string) {.raises: [IOError].} =
  ## A test seam: raises `IOError` when a test has asked for an unmapped
  ## read that fails (`setIoHook`). Nothing in production. The Headers
  ## reader calls it beside `mappedRead`, so that failure stays in the part
  ## that read.
  let r = cast[proc (path: string) {.nimcall, gcsafe, raises: [IOError].}](ioHook.load(moRelaxed))
  if r != nil: r(path)

# ---------------------------------------------------------------- write --

proc writeBuffer*(_: FileSystem; f: File; path: string; buffer: pointer; len: Natural): int {.
    raises: [IOError].} =
  ## `writeBuffer` to `f`, opened here from `path`.
  try:
    enter(foWrite, path)
  except OSError as e:
    raise newException(IOError, e.msg)
  writeBuffer(f, buffer, len)

proc writeAll*(_: FileSystem; f: File; path, bytes: string) =
  ## Writes the entire string, including embedded zeros. Raises on a short write.
  enter(foWrite, path)
  f.write(bytes)

proc createDir*(_: FileSystem; dir: string) {.raises: [OSError, IOError].} =
  ## `os.createDir`.
  enter(foWrite, dir)
  os.createDir(dir)

proc existsOrCreateDir*(_: FileSystem; dir: string): bool {.raises: [OSError, IOError].} =
  ## Creates `dir` under an existing parent. True when `dir` already existed.
  enter(foWrite, dir)
  os.existsOrCreateDir(dir)

proc moveRaw(source, dest: string) {.raises: [OSError, IOError, Exception].} =
  ## `os.moveFile`, tried again on Windows (see `moveFile`); no refusal, no hook.
  when defined(windows):
    var attempt = 0
    while true:
      try:
        os.moveFile(source, dest)
        return
      except OSError as e:
        inc attempt
        if attempt >= 10 or e.errorCode notin [5'i32, 32, 33]:
          raise
        sleep 20
  else:
    os.moveFile(source, dest)

proc moveFile*(_: FileSystem; source, dest: string) {.raises: [OSError, IOError, Exception].} =
  ## `os.moveFile`. On Windows, a file another program has open (a reader of
  ## the document, a virus scanner, the indexer) cannot be replaced until that
  ## program lets go, which takes milliseconds: the move is tried again for
  ## about a fifth of a second when Windows says access denied, sharing or lock
  ## violation, before it fails.
  refuse(source)
  refuse(dest)
  enter(foWrite, dest)
  moveRaw(source, dest)

proc copyFile*(_: FileSystem; source, dest: string) {.raises: [OSError, IOError, Exception].} =
  ## `os.copyFile`.
  refuse(source)
  refuse(dest)
  enter(foWrite, dest)
  os.copyFile(source, dest)

proc removeFile*(_: FileSystem; path: string) {.raises: [OSError, IOError].} =
  ## `os.removeFile`. Raises `IOError` for a database file.
  refuse(path)
  enter(foWrite, path)
  os.removeFile(path)

proc tryRemoveDir*(_: FileSystem; dir: string): bool {.raises: [].} =
  ## `os.removeDir`, including its contents. False when the removal fails.
  try:
    enter(foWrite, dir)
    os.removeDir(dir)
    true
  except OSError:
    false

when defined(windows):
  proc removeDirectory(path: WideCString): int32 {.
    stdcall, importc: "RemoveDirectoryW", header: "<windows.h>".}

proc tryRemoveEmptyDir*(_: FileSystem; dir: string): bool {.raises: [].} =
  ## Removes only an empty folder. True also when it is already absent.
  try:
    enter(foWrite, dir)
  except OSError:
    return false
  when defined(windows):
    result = removeDirectory(newWideCString(dir)) != 0 or
      osLastError().int32 in [2'i32, 3] # ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
  else:
    result = posix.rmdir(dir.cstring) == 0 or posix.errno == posix.ENOENT

proc tryRemoveFile*(_: FileSystem; path: string): bool {.raises: [].} =
  ## `os.tryRemoveFile`: false when the file stays (the drive failing too, or a
  ## database file, which is never removed here).
  try:
    enter(foWrite, path)
  except OSError:
    return false
  if isDbFile(path): return false
  when defined(windows):
    # a file another program has open stays until it lets go (see `moveFile`):
    # tried again on access denied, sharing and lock violations only
    for attempt in 1 .. 5:
      if os.tryRemoveFile(path): return true
      if attempt == 5 or osLastError().int32 notin [5'i32, 32, 33]: return false
      sleep 20
    false
  else:
    os.tryRemoveFile(path)

when defined(windows):
  proc c_commit(fd: cint): cint {.importc: "_commit", header: "<io.h>".}
  proc c_fileno(f: File): cint {.importc: "_fileno", header: "<stdio.h>".}

proc diskDidNotTake(path: string; err: OSErrorCode): string =
  ## "the disk did not take <path>: <what the system said>", or without the
  ## cause when `err` is 0.
  result = "the disk did not take " & path
  if err.int32 != 0: result.add ": " & osErrorMsg(err)

proc notTaken(path: string): string =
  ## "the disk did not take <path>: <what the system said>"; call it right after
  ## the failing call, so that nothing has changed the error code.
  diskDidNotTake(path, osLastError())

proc closeHookFailure(path: string; e: ref OSError): string =
  ## The sentence a refused close gives (`notTaken`), from a hook that failed
  ## it. A code uses the system's words for it, so a full disk reads as one
  ## the system closed; words alone are kept when the hook gave no code.
  if e.errorCode != 0: diskDidNotTake(path, OSErrorCode(e.errorCode))
  elif e.msg.len > 0: "the disk did not take " & path & ": " & e.msg
  else: "the disk did not take " & path

# defined further down, with the C calls they use
proc syncChecked*(_: FileSystem; f: File; path: string) {.raises: [IOError], gcsafe.}
proc closeChecked*(_: FileSystem; f: File; path: string) {.raises: [IOError], gcsafe.}
proc createNew*(_: FileSystem; f: var File; path: string; readWrite = false): bool {.
    raises: [OSError, IOError], gcsafe.}

proc makeTemporary(f: var File; dest, verb: string): string {.raises: [IOError].} =
  ## The naming and the exclusive creation of `createTemporary`, without its refusal;
  ## a failure reads "cannot <verb> <dest>: <cause>".
  let base = dest & "." & $getCurrentProcessId()
  for n in 0 .. 9:
    let name = base & (if n == 0: "" else: "." & $n) & ".tmp"
    try:
      if fs.createNew(f, name): return name
    except OSError as e:
      raise newException(IOError, "cannot " & verb & " " & dest & ": " & e.msg)
  raise newException(IOError,
    "cannot " & verb & " " & dest & ": no free name for a temporary file")

proc createTemporary*(_: FileSystem; f: var File; dest: string): string {.raises: [IOError].} =
  ## Makes and opens (for writing) a new temporary file beside `dest`, named
  ## `<dest>.<process id>.tmp`, or with `.1` to `.9` before `.tmp` when that name
  ## is taken (a file a crash left, a link someone put there): a name already in
  ## use is never opened, followed or replaced. Returns its name; raises
  ## `IOError` when `dest` is a database file or no name is free.
  refuse(dest)
  makeTemporary(f, dest, "write")

proc writeTextTemporary*(_: FileSystem; path, text: string): string {.
    raises: [IOError, OSError, Exception].} =
  ## `text` written to a new temporary file beside `path` (see
  ## `createTemporary`), flushed, synced to the disk and closed; returns its
  ## name, for the caller to move over `path`. `path` itself is not touched.
  ## When any step fails (a full disk, a reached quota, a drive that dropped)
  ## the temporary file is removed and `IOError` reads
  ## "cannot write <path>: <cause>".
  var f: File
  result = fs.createTemporary(f, path)
  var opened = true
  var done = false
  try:
    try:
      if text.len > 0 and fs.writeBuffer(f, result, addr text[0], text.len) != text.len:
        raise newException(IOError, notTaken(result))
      fs.syncChecked(f, result)
      opened = false # closed by the next call, whatever it says
      fs.closeChecked(f, result)
      done = true
    except IOError as e:
      raise newException(IOError, "cannot write " & path & ": " & e.msg)
  finally:
    if opened: close(f)
    if not done: discard fs.tryRemoveFile(result)

proc writeTextAtomic*(_: FileSystem; path, text: string) {.raises: [IOError, OSError, Exception].} =
  ## `text` written to `path` through a temporary file beside it
  ## (`writeTextTemporary`), then moved over `path`: a reader sees the old file
  ## or the whole new one. When any of those steps fails (a full disk, a
  ## reached quota, a drive that dropped) `path` is left as it was, the
  ## temporary file this call made is removed, and `IOError` reads
  ## "cannot write <path>: <cause>".
  let tmp = fs.writeTextTemporary(path, text)
  var done = false
  try:
    fs.moveFile(tmp, path)
    done = true # (in place: nothing of ours left to remove)
  finally:
    if not done: discard fs.tryRemoveFile(tmp)

# ------------------------------------------------- closed database files --

const ClosedSideSuffixes = ["-wal", "-journal"]

when defined(windows):
  type FileId = tuple[volume, index: int64]
    ## The volume serial number and the file index (`GetFileInformationByHandle`).

  proc idOfInfo(info: FileInfo): FileId =
    (int64(info.id.device), int64(info.id.file))
else:
  type FileId = tuple[dev: posix.Dev; ino: posix.Ino]

  proc idOf(st: posix.Stat): FileId =
    (st.st_dev, st.st_ino)

  proc idOfPath(path: string; id: var FileId): bool =
    ## False when `path` cannot be examined; its errno is then in `posix.errno`.
    var st: posix.Stat
    result = posix.lstat(cstring(path), st) == 0
    if result: id = idOf(st)

proc idOfOpen(f: File; id: var FileId): bool =
  ## The identity of the file the open `f` holds; false when that cannot be had.
  when defined(windows):
    try:
      id = idOfInfo(os.getFileInfo(f))
      true
    except OSError:
      false
  else:
    var st: posix.Stat
    result = posix.fstat(getFileHandle(f), st) == 0
    if result: id = idOf(st)

func isMainDbName(path: string): bool =
  path.len >= 5 and cmpIgnoreCase(path[path.len - 5 .. path.high], ".vsdb") == 0

type
  Looked = tuple[there, plain: bool; size: int64]
    ## What lies at a name: whether anything, whether a plain file with one name
    ## (not a link, a folder, a pipe, a socket, a device or a hard link), its size.

proc lookAt(path: string): Looked {.raises: [OSError].} =
  ## Looks at `path` without following a link. Only "not found" (the name or a
  ## folder before it is not there) says nothing lies there; any other failure
  ## raises `OSError`.
  result = (false, false, 0'i64)
  when defined(windows):
    try:
      let info = os.getFileInfo(path, followSymlink = false)
      result = (true, info.kind == pcFile and info.linkCount <= 1, info.size)
    except OSError as e:
      if e.errorCode notin [2'i32, 3]: raise # ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
  else:
    var st: posix.Stat
    if posix.lstat(cstring(path), st) == 0:
      result = (true, posix.S_ISREG(st.st_mode) and st.st_nlink <= 1, int64(st.st_size))
    elif posix.errno notin [posix.ENOENT, posix.ENOTDIR]:
      raiseOSError(osLastError())

proc isPlainFile*(_: FileSystem; path: string): bool {.raises: [].} =
  ## Whether a regular file with one name lies at `path`, looked at without following a
  ## link: false for a link, a folder, a pipe, a socket, a device, a file with another
  ## name (a hard link), a name that is not there and one that cannot be looked at.
  try:
    enter(foStat, path)
    let at = lookAt(path)
    result = at.there and at.plain
  except OSError:
    result = false

proc closedProblem(path: string; main: bool): string {.raises: [].} =
  ## Why `path` is not a closed database file this module may copy, place over or
  ## remove, or "" when it is. A file is accepted only when:
  ## - its name ends in `.vsdb` (`main`) or is one of the side file names too
  ##   (any letter case): a seismic file, or any other name, is never accepted;
  ## - what is there (if anything) is a plain file with one name: no link, no
  ##   folder, no pipe, socket or device, no hard link, so a database name cannot
  ##   lead to another file; a name the system cannot look at for any reason but
  ##   "not found" is a problem too;
  ## - the store does not hold it open (`setStoreCheck`: by file identity);
  ## - for a main file, no `-wal` or `-journal` with content lies beside it: the
  ##   main file alone is then not the whole database (a crash left it, or
  ##   another program has it open), and replacing it would corrupt it.
  if not (if main: isMainDbName(path) else: hasDbName(path)):
    return path & " is not the name of a database file"
  try:
    enter(foStat, path)
    let at = lookAt(path)
    if at.there and not at.plain:
      return path & " is not a plain file with one name"
  except OSError as e:
    return "cannot look at " & path & ": " & e.msg
  let check = cast[StoreCheck](storeCheck.load(moRelaxed))
  if check != nil and check(path): return path & " is open: it is closed first"
  if main:
    for ext in ClosedSideSuffixes:
      let side = path & ext
      try:
        enter(foStat, side)
        let at = lookAt(side)
        if at.there and (at.size > 0 or not at.plain):
          return path & " has a " & ext[1 .. ^1] & " beside it: it is not closed cleanly"
      except OSError as e:
        return "cannot look at " & side & ": " & e.msg
  ""

proc requireClosed(path: string; main: bool) {.raises: [IOError].} =
  let why = closedProblem(path, main)
  if why.len > 0: raise newException(IOError, why)

proc copyInto(source, name: string; f: File) {.raises: [IOError].} =
  ## Streams the plain file `source` into `f`, opened here from `name`, and syncs
  ## and closes it; `f` is closed whatever happens.
  var src: File = nil
  var closed = false
  try:
    try:
      enter(foOpen, source)
    except OSError as e:
      raise newException(IOError, e.msg)
    if not system.open(src, source, fmRead):
      raise newException(IOError, "cannot read " & source)
    var buf = newString(65536)
    while true:
      try:
        enter(foRead, source)
      except OSError as e:
        raise newException(IOError, e.msg)
      let n = system.readBuffer(src, addr buf[0], buf.len)
      if n == 0:
        if not system.endOfFile(src): raise newException(IOError, "cannot read " & source)
        break
      if fs.writeBuffer(f, name, addr buf[0], n) != n:
        raise newException(IOError, notTaken(name))
    fs.syncChecked(f, name)
    closed = true # closed by the next call, whatever it says
    fs.closeChecked(f, name)
  finally:
    if src != nil: close(src)
    if not closed: close(f)

type PlaceOutcome* = enum
  ## How far a call that puts a database file in place got: the file is in place
  ## either way.
  poSynced ## the file is in place and the folder's entry is on the disk
  poNotSynced ## the file is in place, but the folder's entry may not survive a power cut

proc removeOurs(path: string; ours: FileId): bool {.raises: [].} =
  ## Removes the file this module made at `path` and did not finish (a database
  ## name: `tryRemoveFile` would refuse it), only while the name still is that
  ## file (`ours`, its identity when made): a file another program put there
  ## since is left alone. False when our file stays because it could not be removed.
  try:
    enter(foWrite, path)
  except OSError:
    return false
  when defined(windows):
    try:
      # (the name is looked at, never followed: a link put there is not our file)
      if idOfInfo(os.getFileInfo(path, followSymlink = false)) != ours: return true
    except OSError as e:
      return e.errorCode in [2'i32, 3] # not found: nothing of ours stays; else unknown
    for attempt in 1 .. 5:
      if os.tryRemoveFile(path): return true
      if attempt == 5 or osLastError().int32 notin [5'i32, 32, 33]: return false
      sleep 20
    false
  else:
    var now: FileId
    if not idOfPath(path, now): result = posix.errno == posix.ENOENT
    elif now != ours: result = true
    else: result = posix.unlink(cstring(path)) == 0 or posix.errno == posix.ENOENT

proc copyClosedDb*(_: FileSystem; source, dest: string) {.
    raises: [IOError, OSError, Exception].} =
  ## Copies the closed database `source` to the new file `dest`, flushed and synced.
  ## Both names end in `.vsdb`, neither file is open in the store (`closedProblem`:
  ## also no link, no hard link, no pipe, no `-wal` or `-journal` with content beside
  ## either), and `dest` must not exist. Raises `IOError` otherwise, or when a step
  ## fails ("cannot copy <source>: <cause>"); `dest` is then removed again, never
  ## left half written, but only while the name still is the file this call made
  ## (when that cannot be removed the message ends "a partial copy may remain at
  ## <dest>").
  ##
  ## The caller serialises: call it only from the thread that opens that database,
  ## and never while any connection of ours has `source` or `dest` open (the store's
  ## check sees only what it has registered).
  requireClosed(source, true)
  requireClosed(dest, true)
  var f: File
  var made = false
  try:
    made = fs.createNew(f, dest)
  except OSError as e:
    raise newException(IOError, "cannot copy " & source & ": " & e.msg)
  if not made: raise newException(IOError, dest & " exists already")
  var ours: FileId
  if not idOfOpen(f, ours):
    let why = notTaken(dest)
    close(f)
    discard os.tryRemoveFile(dest) # just made by the exclusive creation above
    raise newException(IOError, "cannot copy " & source & ": " & why)
  var failure = ""
  var done = false
  try:
    copyInto(source, dest, f)
    done = true
  except IOError as e:
    failure = e.msg
  if not done:
    if not removeOurs(dest, ours): failure.add "; a partial copy may remain at " & dest
    raise newException(IOError, "cannot copy " & source & ": " & failure)

proc syncFolder(dir: string) {.raises: [IOError].} =
  ## Asks the system to record the new name in the folder `dir` (POSIX). Windows has
  ## no such call: a move within one volume is not flushed there.
  when not defined(windows):
    let fd = posix.open(cstring(dir), posix.O_RDONLY or posix.O_CLOEXEC)
    if fd < 0: raise newException(IOError, notTaken(dir))
    let failed = posix.fsync(fd) != 0
    let msg = if failed: notTaken(dir) else: ""
    discard posix.close(fd)
    if failed: raise newException(IOError, msg)

proc syncParent*(_: FileSystem; path: string) =
  ## Persists a new directory entry on POSIX. Windows has no folder sync.
  when not defined(windows):
    let folder = path.parentDir
    enter(foWrite, folder)
    syncFolder(folder)

proc syncFolderOf(path: string): PlaceOutcome {.raises: [].} =
  ## Syncs the folder that holds `path` (`parentDir` says "." for a bare name, and
  ## that is what the hook sees): `poNotSynced` when that fails. The file is in
  ## place already.
  let folder = path.parentDir
  try:
    enter(foWrite, folder)
    syncFolder(folder)
    result = poSynced
  except CatchableError:
    result = poNotSynced

proc placeClosedDb*(_: FileSystem; source, dest: string;
    stop: proc (): bool {.gcsafe, raises: [].} = nil): PlaceOutcome {.
    raises: [IOError, OSError, Exception].} =
  ## Puts a copy of the closed database `source` in `dest`'s place, as
  ## `writeTextAtomic` does a text: the copy is made into a temporary file beside
  ## `dest` (new, see `createTemporary`), synced and closed, renamed over `dest`,
  ## and the folder is synced. A reader sees the old database or the whole new one.
  ## The same rules as `copyClosedDb`, except that `dest` may exist (it is
  ## replaced). Raises `IOError` ("cannot place <dest>: <cause>") when a step up to
  ## and including the rename fails: `dest` is then as it was and the temporary
  ## file is removed. The new file is in place once the rename has succeeded; when
  ## the folder sync after it fails the call does not raise, it answers
  ## `poNotSynced` (the folder's entry may not survive a power cut).
  ##
  ## `stop`, when given, is asked once the destination is entered and before the
  ## rename: the last look before the point of no return. True leaves `dest` as it
  ## was, removes the temporary file and raises `IOError` ("cannot place <dest>:
  ## stopped").
  ##
  ## The caller serialises: call it only from the thread that opens that database,
  ## and never while any connection of ours has `source` or `dest` open. Placing
  ## into the project folder is safe only because nothing of ours opens the folder
  ## copy directly.
  requireClosed(source, true)
  requireClosed(dest, true)
  var f: File
  let tmp = makeTemporary(f, dest, "place")
  var done = false
  try:
    try:
      copyInto(source, tmp, f)
      enter(foWrite, dest)
      if not stop.isNil and stop():
        raise newException(IOError, "stopped")
      moveRaw(tmp, dest)
      done = true # (in place: nothing of ours left to remove)
    except CatchableError as e:
      raise newException(IOError, "cannot place " & dest & ": " & e.msg)
  finally:
    if not done: discard fs.tryRemoveFile(tmp)
  syncFolderOf(dest)

proc removeClosedDb*(_: FileSystem; path: string) {.raises: [IOError, OSError].} =
  ## Removes the database file `path` (`.vsdb`, or its `-wal`, `-shm` or
  ## `-journal`) when it is closed: `closedProblem` without the side file rule
  ## (the side files of a closed database are removed one by one). Raises
  ## `IOError` for any other name, a link, a folder, a pipe, or a file the store has
  ## open; a file that is not there is no error. On Windows a file another program
  ## has open is tried again for a moment (see `tryRemoveFile`).
  ##
  ## The caller serialises: call it only from the thread that opens that database,
  ## and never while any connection of ours has it open.
  requireClosed(path, false)
  enter(foWrite, path)
  when defined(windows):
    for attempt in 1 .. 5:
      try:
        os.removeFile(path)
        return
      except OSError as e:
        if attempt == 5 or e.errorCode notin [5'i32, 32, 33]: raise
        sleep 20
  else:
    os.removeFile(path)

proc setLastModificationTime*(_: FileSystem; path: string; t: Time) {.raises: [OSError].} =
  ## `os.setLastModificationTime`.
  enter(foWrite, path)
  os.setLastModificationTime(path, t)

# ----------------------------------------------------------------- lock --

when defined(windows):
  from std/winlean import nil
else:
  from std/posix import nil
  proc c_flock(fd: cint; op: cint): cint {.importc: "flock", header: "<sys/file.h>".}
  const LockEx = 2.cint # LOCK_EX
  const LockNb = 4.cint # LOCK_NB

type
  FileLock* = object
    ## A lock between programs taken on a file (`lockFile`); none when not
    ## `locked`.
    when defined(windows):
      handle: winlean.Handle
    else:
      fd: cint
    locked*: bool
    failure*: string ## why it was not taken, other than another program holding it; "" otherwise
    created*: bool ## this call created the file, when creation was tracked

  LockProbe* = object
    ## The availability of a lock, observed without keeping a handle.
    available*: bool ## the lock was taken and released
    failure*: string ## an error opening or checking it, distinct from a held lock

when not defined(windows):
  proc namesLockedFile(path: string; fd: cint): bool {.raises: [OSError].} =
    enter(foStat, path)
    var held, named: posix.Stat
    result = posix.fstat(fd, held) == 0 and posix.stat(path.cstring, named) == 0 and
      idOf(held) == idOf(named)

proc tryFileLock(path: string; wait: Duration; trackCreation: bool): FileLock {.raises: [].} =
  try:
    enter(foOpen, path)
  except OSError as e:
    return FileLock(failure: e.msg)
  if isDbFile(path): return FileLock(failure: refusal(path))
  let deadline = getMonoTime() + wait
  when defined(windows):
    let name = newWideCString(path)
    while true:
      let h = winlean.createFileW(name, winlean.GENERIC_READ or winlean.GENERIC_WRITE,
        0, nil, winlean.OPEN_ALWAYS, winlean.FILE_ATTRIBUTE_NORMAL, 0)
      if h != winlean.INVALID_HANDLE_VALUE:
        return FileLock(handle: h, locked: true,
          created: trackCreation and osLastError().int32 != 183) # ERROR_ALREADY_EXISTS
      let err = osLastError()
      # a sharing or lock violation is another program holding it; any other
      # failure is the file itself
      if err.int32 != 32 and err.int32 != 33: return FileLock(failure: osErrorMsg(err))
      if getMonoTime() >= deadline: return
      sleep 5
  else:
    let flags = posix.O_RDWR or posix.O_CLOEXEC
    var fd: cint
    if trackCreation:
      fd = posix.open(path.cstring, flags or posix.O_CREAT or posix.O_EXCL, 0o666)
      result.created = fd >= 0
      if fd < 0 and posix.errno == posix.EEXIST:
        fd = posix.open(path.cstring, flags)
    else:
      fd = posix.open(path.cstring, flags or posix.O_CREAT, 0o666)
    if fd < 0:
      let err = osLastError()
      result.failure = osErrorMsg(err)
      return
    while true:
      # per open file: two locks of one program on the same file exclude each other too
      if c_flock(fd, LockEx or LockNb) == 0:
        # A rollback can unlink the old file while this opener still has it open.
        try:
          if namesLockedFile(path, fd):
            result.fd = fd
            result.locked = true
            return
          result.failure = "the lock file changed or could not be checked"
        except OSError as e:
          result.failure = e.msg
        discard posix.close(fd)
        return
      let err = osLastError()
      # EAGAIN / EWOULDBLOCK: another program holds it. EINTR is retried for
      # the wait, then said. Any other failure is the lock itself (ENOLCK,
      # EOPNOTSUPP, ...), as Windows sets failure for every error but 32 and 33.
      let held = err.int32 == int32(posix.EAGAIN) or
        err.int32 == int32(posix.EWOULDBLOCK)
      if not held and err.int32 != int32(posix.EINTR):
        discard posix.close(fd)
        result.failure = osErrorMsg(err)
        return
      if getMonoTime() >= deadline:
        discard posix.close(fd)
        if held: return
        result.failure = osErrorMsg(err)
        return
      sleep 5

proc lockFile*(_: FileSystem; path: string; wait: Duration;
    trackCreation = false): FileLock {.raises: [].} =
  ## Takes the lock of `path` (made when there is none) that other programs
  ## (and other `FileLock`s of this one) taking it wait for, waiting up to
  ## `wait` for one that holds it. Not `locked`, with `failure` empty, when
  ## another program still holds it at the end of the wait. Not `locked`,
  ## with `failure` set, when the file cannot be opened or the lock call
  ## fails for another reason (a drive without locks, no lock records left).
  ## The system lets it go when the program ends, however it ends. Let it go
  ## with `unlock`. A database file is never locked here (`failure` says so).
  ## On POSIX, an open lock file that no longer matches `path` is refused.
  ## With `trackCreation`, `created` reports whether this call made the file,
  ## even when taking the lock then fails.
  result = tryFileLock(path, wait, trackCreation)

proc unlock*(_: FileSystem; l: var FileLock) {.raises: [].} =
  ## Lets the lock `lockFile` took go.
  if l.locked:
    when defined(windows): discard winlean.closeHandle(l.handle)
    else: discard posix.close(l.fd)
    l.locked = false

proc tryRemoveCreatedLock*(_: FileSystem; path: string; l: FileLock): bool {.raises: [].} =
  ## Takes back the file created by `lockFile` at `path`, keeping its lock held.
  ## True if this call has no file to take back or the created file is gone.
  ## On Windows the exclusive handle prevents removal, so the file is kept.
  if not l.created: return true
  when defined(windows):
    result = false
  else:
    var held: posix.Stat
    result = l.locked and posix.fstat(l.fd, held) == 0 and removeOurs(path, idOf(held))

proc probeLockFile*(_: FileSystem; path: string): LockProbe {.raises: [].} =
  ## Tries the lock once, creates the lock file if needed, then releases any lock taken.
  ## The file stays in place so later opens keep locking the same file.
  var attempt = fs.lockFile(path, initDuration())
  result = LockProbe(available: attempt.locked, failure: attempt.failure)
  fs.unlock(attempt)

proc createExclusive*(_: FileSystem; path: string): bool {.raises: [OSError, IOError].} =
  ## Creates a new empty file at `path`. True when it did. False when `path`
  ## already exists: that file is left as it is and never opened. Raises
  ## `OSError` when it cannot be created for another reason (no folder, a
  ## drive that does not answer), and `IOError` for a database file name.
  refuse(path)
  enter(foWrite, path)
  when defined(windows):
    let name = newWideCString(path)
    let h = winlean.createFileW(name, winlean.GENERIC_WRITE, 0, nil, winlean.CREATE_NEW,
      winlean.FILE_ATTRIBUTE_NORMAL, 0)
    if h != winlean.INVALID_HANDLE_VALUE:
      discard winlean.closeHandle(h)
      return true
    if osLastError().int32 == 80: return false # ERROR_FILE_EXISTS
    raiseOSError(osLastError())
  else:
    let fd = posix.open(cstring(path), posix.O_WRONLY or posix.O_CREAT or posix.O_EXCL or
      posix.O_CLOEXEC, 0o666)
    if fd >= 0:
      discard posix.close(fd)
      return true
    if posix.errno == posix.EEXIST: return false
    raiseOSError(osLastError())

type
  MoveStep* = enum
    ## The ways `moveNoReplace` moves a file, in the order it tries them.
    msRename ## one call that renames and refuses to replace (Linux, macOS)
    msLink   ## a hard link at `dst`, then `src` removed
    msCopy   ## `dst` created exclusively and filled, then `src` removed

when not defined(windows):
  type StepResult = enum
    srMoved
    srExists      ## `dst` exists: nothing was changed
    srUnsupported ## this drive or system cannot do the step: try the next

  const AtFdcwd = -100.cint # AT_FDCWD
  when defined(linux):
    proc syscall(n: clong): clong {.importc, header: "<unistd.h>", varargs.}
    let sysRenameat2 {.importc: "SYS_renameat2", header: "<sys/syscall.h>".}: clong
  elif defined(macosx):
    proc renamexNp(src, dst: cstring; flags: cuint): cint
      {.importc: "renamex_np", header: "<stdio.h>".}

  proc noHardLinks*(err: int): bool =
    ## Whether `err` (an `errno`) from `link` says that the drive has no
    ## hard links or not here (FAT, exFAT, many network shares and FUSE
    ## mounts), so that the step must give way to a copy.
    err in [int(posix.EPERM), int(posix.EOPNOTSUPP), int(posix.ENOTSUP), int(posix.ENOSYS),
      int(posix.EMLINK), int(posix.EXDEV), int(posix.EINVAL)]

  proc noRenameFlag*(err: int): bool =
    ## Whether `err` from the no-replace rename says that the kernel or the
    ## drive does not know the flag (or the two names are on different
    ## drives), so that the step must give way to a link.
    err in [int(posix.ENOSYS), int(posix.EINVAL), int(posix.EOPNOTSUPP), int(posix.ENOTSUP),
      int(posix.EXDEV), int(posix.EPERM)]

  proc failWith(err: int) {.noreturn, raises: [OSError].} =
    raiseOSError(OSErrorCode(err))

  proc renameStep(src, dst: string): StepResult {.raises: [OSError].} =
    when defined(linux) or defined(macosx):
      when defined(linux):
        let rc = syscall(sysRenameat2, clong(AtFdcwd), cstring(src), clong(AtFdcwd),
          cstring(dst), clong(1)) # RENAME_NOREPLACE
      else:
        let rc = renamexNp(cstring(src), cstring(dst), 4.cuint)             # RENAME_EXCL
      if rc == 0: return srMoved
      let err = int(posix.errno)
      if err == int(posix.EEXIST): return srExists
      if noRenameFlag(err): return srUnsupported
      failWith(err)
    else:
      discard src
      discard dst
      srUnsupported

  type MoveFault* = enum
    ## What a test makes go wrong in `moveNoReplaceUsing`.
    mfUnlinkGone  ## removing `src` removes it but reports an error (a retried unlink)
    mfUnlinkFails ## removing `src` fails and leaves it
    mfDstSwapped  ## the `dst` this call made is replaced by another file before cleanup
    mfStatFails   ## looking at `src` after a failed removal answers EIO
    mfSrcRemoved  ## `src` is removed after the copy loop, as if by another program

  proc dropOurs(dst: string; ours: FileId; faults: set[MoveFault]) =
    ## Removes `dst` only while it is still the file this call made.
    if mfDstSwapped in faults:
      # the other file is made while ours still exists, then renamed over it: a file system
      # may give a freed inode number to the next file made, which would pass for ours
      let other = dst & ".swapped"
      let fd = posix.open(cstring(other), posix.O_WRONLY or posix.O_CREAT or posix.O_EXCL, 0o666)
      if fd >= 0:
        discard posix.close(fd)
        try: os.moveFile(other, dst)
        except CatchableError: discard
    var now: FileId
    if idOfPath(dst, now) and now == ours: discard posix.unlink(cstring(dst))

  proc removeSrc(src: string; faults: set[MoveFault]): int =
    ## Removes `src`; the errno of a failure, else 0.
    if mfUnlinkFails in faults: return int(posix.EIO)
    let rc = posix.unlink(cstring(src))
    if mfUnlinkGone in faults: return int(posix.EIO)
    if rc != 0: int(posix.errno) else: 0

  type SrcState = enum
    ssPresent ## `src` is certainly there
    ssGone    ## `src` is certainly not there
    ssUnknown ## the drive could not say

  proc srcState(src: string; faults: set[MoveFault]): SrcState =
    ## An unlink that reported an error may still have removed the file (a
    ## retried unlink on a network drive): then the move is complete.
    var id: FileId
    if mfStatFails in faults: ssUnknown
    elif idOfPath(src, id): ssPresent
    elif posix.errno == posix.ENOENT: ssGone
    else: ssUnknown

  proc failKept(err: int) {.noreturn, raises: [OSError].} =
    ## The removal of `src` failed and the drive cannot say whether `src` is
    ## still there: `dst` stays, so that the data is on the drive in any case.
    raiseOSError(OSErrorCode(err), "the destination was kept, the source may be gone")

  proc finishRemoval(src, dst: string; ours: FileId; err: int;
      faults: set[MoveFault]) {.raises: [OSError].} =
    ## After a failed removal of `src`: returns when the move is complete
    ## (`src` is certainly gone); else raises, and drops `dst` only while
    ## `src` is certainly present.
    case srcState(src, faults)
    of ssGone: discard
    of ssPresent:
      dropOurs(dst, ours, faults)
      failWith(err)
    of ssUnknown: failKept(err)

  proc linkStep(src, dst: string; faults: set[MoveFault]): StepResult {.raises: [OSError].} =
    var ours: FileId # the link shares `src`'s file
    if not idOfPath(src, ours): failWith(int(posix.errno))
    if posix.link(cstring(src), cstring(dst)) == 0:
      let err = removeSrc(src, faults)
      if err != 0: finishRemoval(src, dst, ours, err, faults)
      return srMoved
    let err = int(posix.errno)
    if err == int(posix.EEXIST): return srExists
    if noHardLinks(err): return srUnsupported
    failWith(err)

  proc copyStep(src, dst: string; failAfter: int;
      faults: set[MoveFault]): StepResult {.raises: [OSError].} =
    ## Creates `dst` exclusively, so an existing file is never touched and
    ## the one made here is ours to remove again on any failure.
    let inFd = posix.open(cstring(src), posix.O_RDONLY or posix.O_CLOEXEC)
    if inFd < 0: failWith(int(posix.errno))
    let outFd = posix.open(cstring(dst), posix.O_WRONLY or posix.O_CREAT or posix.O_EXCL or
      posix.O_CLOEXEC, 0o666)
    if outFd < 0:
      let err = int(posix.errno)
      discard posix.close(inFd)
      if err == int(posix.EEXIST): return srExists
      failWith(err)
    var
      ours: FileId # made by the open above, so ours to remove again
      st: posix.Stat
    if posix.fstat(outFd, st) == 0: ours = idOf(st)
    else:
      let err = int(posix.errno)
      discard posix.close(inFd)
      discard posix.close(outFd)
      discard posix.unlink(cstring(dst)) # just made by the open above
      failWith(err)
    var
      buf: array[65536, byte]
      err = 0
      written = 0
    while err == 0:
      if failAfter >= 0 and written >= failAfter:
        err = int(posix.EIO) # injected by a test
      else:
        let n = posix.read(inFd, addr buf[0], buf.len)
        if n == 0: break
        if n < 0:
          if posix.errno != posix.EINTR: err = int(posix.errno)
        else:
          var at = 0
          while at < n and err == 0:
            let w = posix.write(outFd, addr buf[at], n - at)
            if w < 0:
              if posix.errno != posix.EINTR: err = int(posix.errno)
            elif w == 0:
              err = int(posix.EIO) # no progress: not a reason to spin
            else:
              at += w
          written += n
    if err == 0 and posix.fsync(outFd) != 0: err = int(posix.errno)
    if posix.close(outFd) != 0 and err == 0: err = int(posix.errno)
    discard posix.close(inFd)
    if mfSrcRemoved in faults: discard posix.unlink(cstring(src))
    if err != 0: # the copy itself failed: whatever became of `src`, `dst` is partial
      dropOurs(dst, ours, faults)
      failWith(err)
    let removed = removeSrc(src, faults)
    if removed != 0: finishRemoval(src, dst, ours, removed, faults)
    srMoved

  proc moveNoReplaceUsing*(src, dst: string; steps: set[MoveStep] = {msRename, msLink, msCopy};
      failCopyAfter = -1; faults: set[MoveFault] = {}): bool {.raises: [OSError].} =
    ## `moveNoReplace` without the hook, limited to `steps`: a step left out
    ## answers as a drive that cannot do it would, so the next one runs.
    ## `failCopyAfter >= 0` makes the copy fail once that many bytes were
    ## written, and `faults` make the removal of `src` or the cleanup go wrong
    ## (both for tests). Raises `OSError` when no step can move the file.
    var r = srUnsupported
    if msRename in steps: r = renameStep(src, dst)
    if r == srUnsupported and msLink in steps: r = linkStep(src, dst, faults)
    if r == srUnsupported and msCopy in steps: r = copyStep(src, dst, failCopyAfter, faults)
    case r
    of srMoved: true
    of srExists: false
    of srUnsupported: failWith(int(posix.EOPNOTSUPP))

proc moveNoReplaceRaw(src, dst: string): bool {.raises: [OSError, IOError].} =
  ## The move of `moveNoReplace`, without its refusals and its hook call.
  when defined(windows):
    const
      ErrorAlreadyExists = 183'i32 # not a winlean constant
      ErrorFileExists = 80'i32
    let fromName = newWideCString(src)
    let toName = newWideCString(dst)
    # no MOVEFILE_REPLACE_EXISTING: fail when `dst` exists. COPY_ALLOWED (2)
    # lets a move across drives copy, and never replaces either; WRITE_THROUGH
    # (8) flushes such a copy before the call returns.
    if winlean.moveFileExW(fromName, toName, 2 or 8) != 0: return true
    let err = osLastError().int32
    if err == ErrorAlreadyExists or err == ErrorFileExists: return false
    raiseOSError(osLastError())
  else:
    moveNoReplaceUsing(src, dst)

proc moveNoReplace*(_: FileSystem; src, dst: string): bool {.raises: [OSError, IOError].} =
  ## Moves `src` onto `dst` only when `dst` does not exist. True when it did:
  ## `src` is gone and `dst` is that file. False when `dst` already exists:
  ## both files are left as they are, and neither is opened. Raises `OSError`
  ## for any other failure (no folder, a drive that does not answer). Never
  ## replaces a file, even when two movers race for `dst`. Atomic where the
  ## system can rename without replacing or link (so another program cannot
  ## see a partial `dst`); on a drive with neither (FAT, exFAT, some network
  ## shares) or across drives it copies into a `dst` created exclusively, and
  ## removes that `dst` again when the copy fails. Raises `IOError` for a
  ## database file on either side.
  refuse(src)
  refuse(dst)
  enter(foWrite, dst)
  moveNoReplaceRaw(src, dst)

proc moveNoReplaceRetrying(src, dst: string): bool {.raises: [OSError, IOError].} =
  ## `moveNoReplaceRaw`; on Windows tried again for about a fifth of a second when a
  ## file another program has open says access denied, sharing or lock violation
  ## (see `moveFile`).
  when defined(windows):
    var attempt = 0
    while true:
      try:
        return moveNoReplaceRaw(src, dst)
      except OSError as e:
        inc attempt
        if attempt >= 10 or e.errorCode notin [5'i32, 32, 33]: raise
        sleep 20
  else:
    moveNoReplaceRaw(src, dst)

const AsideSideSuffixes = ["-wal", "-shm", "-journal"]

proc sidePresent(path: string): bool {.raises: [IOError, OSError].} =
  enter(foStat, path)
  lookAt(path).there

proc restoreSides(path, aside: string; moved: seq[string]) {.raises: [IOError, OSError].} =
  ## Puts side files already moved onto `aside` back beside `path`.
  for ext in moved:
    let back = path & ext
    let gone = aside & ext
    enter(foWrite, back)
    if not moveNoReplaceRetrying(gone, back):
      raise newException(IOError, back & " exists already; " & gone & " was set aside")

proc setAsideClosedDb*(_: FileSystem; path, aside: string; moveSides = false): PlaceOutcome {.
    raises: [IOError, OSError].} =
  ## Renames the closed database `path` to `aside`, a `.vsdb` name in the same
  ## folder, and syncs the folder: a database that cannot be used is kept, out of
  ## the way. The same rules as `copyClosedDb` for both names (no open database,
  ## no link, no `-wal` or `-journal` with content beside `path`). It never
  ## replaces a file: when `aside` exists the call raises `IOError` and both files
  ## stay (the caller chooses another name; none is made up here). Raises
  ## `IOError` too when `aside` is in another folder, and `OSError` when the move
  ## fails: `path` is then where it was. Once the move has succeeded the file is in
  ## place: when the folder sync after it fails the call does not raise, it answers
  ## `poNotSynced` (the folder's entry may not survive a power cut).
  ##
  ## With `moveSides`, a `-wal`, `-shm` or `-journal` beside `path` is renamed onto
  ## the same suffix of `aside` first (an empty one too), and put back when the
  ## main file cannot be moved. Without it, a contentful `-wal` or `-journal`
  ## refuses the call and nothing is moved.
  ##
  ## The caller serialises: call it only from the thread that opens that database,
  ## and never while any connection of ours has `path` or `aside` open.
  if path.parentDir != aside.parentDir:
    raise newException(IOError, aside & " is not in the folder of " & path)
  if not moveSides:
    requireClosed(path, true)
    requireClosed(aside, true)
    enter(foWrite, aside)
    if not moveNoReplaceRetrying(path, aside):
      raise newException(IOError, aside & " exists already")
    return syncFolderOf(aside)
  requireClosed(path, false)
  requireClosed(aside, true)
  var present: seq[string] = @[]
  for ext in AsideSideSuffixes:
    let side = path & ext
    if not sidePresent(side): continue
    let dest = aside & ext
    requireClosed(dest, false)
    if sidePresent(dest):
      raise newException(IOError, dest & " exists already")
    present.add ext
  var moved: seq[string] = @[]
  proc putBack(why: string) =
    if moved.len == 0: return
    try:
      restoreSides(path, aside, moved)
    except OSError as back:
      raise newException(IOError, why & "; putting a side file back failed: " & back.msg)
    except IOError as back:
      raise newException(IOError, why & "; putting a side file back failed: " & back.msg)
  try:
    for ext in present:
      let dest = aside & ext
      enter(foWrite, dest)
      if not moveNoReplaceRetrying(path & ext, dest):
        raise newException(IOError, dest & " exists already")
      moved.add ext
    requireClosed(path, true)
    enter(foWrite, aside)
    if not moveNoReplaceRetrying(path, aside):
      raise newException(IOError, aside & " exists already")
  except OSError as e:
    putBack(e.msg)
    raise
  except IOError as e:
    putBack(e.msg)
    raise
  syncFolderOf(aside)

proc renameDbDir(dir, dest: string): bool {.raises: [IOError, OSError].} =
  # Renames a directory on the same volume without replacing an existing directory.
  when defined(windows):
    result = moveNoReplaceRaw(dir, dest) # (a folder is never copied across drives)
  else:
    case renameStep(dir, dest)
    of srMoved: result = true
    of srExists: result = false
    of srUnsupported:
      # no rename that refuses to replace: one that replaces an empty folder only
      if lookAt(dest).there: return false
      proc cRename(a, b: cstring): cint {.importc: "rename", header: "<stdio.h>".}
      if cRename(cstring(dir), cstring(dest)) != 0: failWith(int(posix.errno))
      result = true

type
  DbContent* = enum
    ## What a records check found in a database.
    dcEmpty      ## no records: the database may be replaced
    dcRecords    ## a row beyond what its schema makes: never replaced
    dcUnreadable ## missing or unreadable: never replaced

  RecordsCheck* = proc (path: string; logged: bool): DbContent {.nimcall, gcsafe, raises: [].}
    ## Tells what the database at `path` holds, read with its WAL when `logged`.

proc checkedDbFiles(dir, name: string; contentOf: RecordsCheck): seq[string] =
  # A missing folder needs no replacement. An existing one must have a readable main file.
  result = @[]
  if not sidePresent(dir): return
  if fs.getFileInfo(dir, followSymlink = false).kind != pcDir:
    raise newException(IOError, dir & " is not a plain directory")
  let wal = name & "-wal"
  let allowed = [name, wal, name & "-shm"]
  var logged = false
  for _, path in fs.walkDirChecked(dir):
    let file = path.lastPathPart
    if file notin allowed:
      raise newException(IOError, dir & " also contains " & file)
    requireClosed(path, false)
    logged = logged or file == wal
  case contentOf(dir / name, logged)
  of dcEmpty: discard
  of dcRecords:
    raise newException(IOError, "the records database in " & dir & " holds records now")
  of dcUnreadable:
    raise newException(IOError, "the records database in " & dir & " cannot be read")
  # A read of the WAL can create the SHM. Removal of an absent side file is harmless.
  result = @allowed

proc asideOf(dest: string): string {.inline.} = dest & ".before-take"

proc asideRefusal(aside: string): ref IOError =
  # The error being handled, said of the earlier move's folder; the folder is named unless
  # the error names it or a file in it.
  let why = getCurrentExceptionMsg()
  result = newException(IOError, "cannot clear an earlier move's folder" &
    (if aside in why: ": " else: " " & aside & ": ") & why)

proc checkedAside(aside, name: string; contentOf: RecordsCheck): seq[string] =
  try:
    result = checkedDbFiles(aside, name, contentOf)
  except OSError, IOError:
    raise asideRefusal(aside)

proc checkDbDestination*(_: FileSystem; dest, workingName: string;
    contentOf: RecordsCheck) =
  ## Checks the destination as `moveDbFolder` does before replacing it. Raises if the
  ## folder exists and does not contain just an empty working database and its optional
  ## WAL and SHM, or cannot be checked. When the folder exists, a previous take's
  ## `.before-take` folder must pass the same checks. Removes and renames nothing.
  if checkedDbFiles(dest, workingName, contentOf).len > 0:
    discard checkedAside(asideOf(dest), workingName, contentOf)

proc clearStaleAside(aside, name: string; contentOf: RecordsCheck) =
  let files = checkedAside(aside, name, contentOf)
  try:
    for file in files:
      fs.removeClosedDb(aside / file)
    if files.len > 0 and not fs.tryRemoveEmptyDir(aside):
      raise newException(IOError, "cannot remove " & aside)
  except OSError, IOError:
    raise asideRefusal(aside)

proc checkDbSource*(_: FileSystem; dir: string) {.raises: [IOError, OSError].} =
  ## Validates the source of a database move without renaming it.
  ## The source must be a plain directory containing plain files with one name.
  ## Database files must be closed. A failed check reports the path and reason.
  if fs.getFileInfo(dir, followSymlink = false).kind != pcDir:
    raise newException(IOError, dir & " is not a plain directory")
  for _, path in fs.walkDirChecked(dir):
    if hasDbName(path):
      requireClosed(path, false)
    else:
      try:
        enter(foStat, path)
        if not lookAt(path).plain:
          raise newException(IOError, path & " is not a plain file")
      except OSError as e:
        raise newException(IOError, "cannot look at " & path & ": " & e.msg)

proc moveDbFolder*(_: FileSystem; dir, dest, workingName: string;
    contentOf: RecordsCheck): bool {.raises: [IOError, OSError].} =
  ## Renames a closed database's folder and syncs its parent. The source must be a plain
  ## directory of plain files with one name, and every database file must be closed.
  ## Raises when a check or rename fails. Returns false if the destination exists at the rename.
  ##
  ## Only a working database and its WAL and SHM may be replaced in the destination or
  ## cleared from a previous take's `.before-take` folder, which is looked at only when
  ## the destination exists to be set aside. Neither folder may be a link.
  ## `contentOf` checks the main file with its WAL if present and must return
  ## `dcUnreadable` for a missing or unreadable database. A failed take restores the
  ## previous folder or keeps it aside and reports both failures if it cannot be put back.
  ##
  ## The caller serialises database opens and moves for both folders. The move never copies.
  fs.checkDbSource(dir)
  let files = checkedDbFiles(dest, workingName, contentOf)
  if files.len == 0:
    enter(foWrite, dest)
    result = renameDbDir(dir, dest)
  else:
    let aside = asideOf(dest)
    clearStaleAside(aside, workingName, contentOf)
    try:
      enter(foWrite, aside)
      if not renameDbDir(dest, aside): raise newException(IOError, "it exists already")
    except OSError, IOError:
      raise newException(IOError, "cannot set the empty records database aside as " & aside &
        ": " & getCurrentExceptionMsg())
    var takeError = "the destination exists already"
    try:
      enter(foWrite, dest)
      result = renameDbDir(dir, dest)
    except IOError as e:
      takeError = e.msg
      raise
    except OSError as e:
      takeError = e.msg
      raise
    finally:
      try:
        if not result and not renameDbDir(aside, dest):
          raise newException(IOError, dest & " exists already")
      except IOError, OSError:
        raise newException(IOError, takeError & ". Also cannot put the empty records database " &
          "back from " & aside & " (" & getCurrentExceptionMsg() & ")")
    if result:
      for name in files:
        try:
          fs.removeClosedDb(aside / name)
        except OSError, IOError:
          discard # The take succeeded. Leave any file that could not be removed.
      discard fs.tryRemoveEmptyDir(aside)
  if result: discard syncFolderOf(dest)

# ------------------------------------- checked writes, files that are new --

proc c_fflush(f: File): cint {.importc: "fflush", header: "<stdio.h>".}
proc c_ferror(f: File): cint {.importc: "ferror", header: "<stdio.h>".}
proc c_fclose(f: File): cint {.importc: "fclose", header: "<stdio.h>".}
when not defined(windows):
  let cNoFollow {.importc: "O_NOFOLLOW", header: "<fcntl.h>".}: cint
else:
  proc c_close(fd: cint): cint {.importc: "_close", header: "<io.h>".}
  proc c_open_osfhandle(h: int; flags: cint): cint {.importc: "_open_osfhandle",
    header: "<io.h>".}

proc flushChecked*(_: FileSystem; f: File; path: string) {.raises: [IOError].} =
  ## Pushes what was written to `f` (opened here from `path`) to the system,
  ## and raises `IOError` when that fails or an earlier buffered write did
  ## (a full disk, a size limit): `flushFile` says nothing of either.
  try:
    enter(foWrite, path)
  except OSError as e:
    raise newException(IOError, e.msg)
  if c_fflush(f) != 0 or c_ferror(f) != 0:
    raise newException(IOError, notTaken(path)) # (errno is read first)

proc syncChecked*(_: FileSystem; f: File; path: string) {.raises: [IOError].} =
  ## `flushChecked`, then asks the OS to put the file on the disk (`fsync`,
  ## `_commit` on Windows) and raises `IOError` when that fails.
  fs.flushChecked(f, path)
  when defined(windows):
    let failed = c_commit(c_fileno(f)) != 0
  else:
    let failed = posix.fsync(getFileHandle(f)) != 0
  if failed: raise newException(IOError, notTaken(path))

proc closeChecked*(_: FileSystem; f: File; path: string) {.raises: [IOError].} =
  ## Closes `f`, and raises `IOError` when the close reports an error (the
  ## last buffered bytes did not reach the file). `f` is closed either way:
  ## never close it again.
  ##
  ## The hook sees `foClose` after that close, so a test can fail it as a close
  ## that reports an error would, without closing `f` twice or leaving it open.
  ## The raised `IOError` uses the same words as a close the system refused;
  ## a close the system refused wins over a failure from the hook.
  let failed = c_fclose(f) != 0
  let err = if failed: osLastError() else: OSErrorCode(0)
  try:
    enter(foClose, path)
  except OSError as e:
    if not failed:
      raise newException(IOError, closeHookFailure(path, e))
  if failed:
    raise newException(IOError, diskDidNotTake(path, err))

proc createNew*(_: FileSystem; f: var File; path: string; readWrite = false): bool {.
    raises: [OSError, IOError].} =
  ## Creates the new file `path` and opens it, in one step that follows no
  ## link and replaces nothing: true with `f` open (for writing, and reading
  ## too when `readWrite`), false when anything is at `path` (a link too: it
  ## is not followed). Raises `OSError` for another failure. Nothing can
  ## swap `path` between the creation and the open, as it can when a file is
  ## created and then opened by name. (Windows: `CREATE_NEW` with the reparse
  ## point opened, not followed; written for Windows, not run there.)
  enter(foOpen, path)
  when defined(windows):
    let access = if readWrite: winlean.GENERIC_READ or winlean.GENERIC_WRITE
      else: winlean.GENERIC_WRITE
    # 0x00200000: FILE_FLAG_OPEN_REPARSE_POINT
    let h = winlean.createFileW(newWideCString(path), access, 0, nil, winlean.CREATE_NEW,
      winlean.FILE_ATTRIBUTE_NORMAL or 0x00200000'i32, 0)
    if h == winlean.INVALID_HANDLE_VALUE:
      if osLastError().int32 == 80: return false # ERROR_FILE_EXISTS
      raiseOSError(osLastError())
    let fd = c_open_osfhandle(cast[int](h), 0x8000) # _O_BINARY
    if fd < 0:
      discard winlean.closeHandle(h)
      discard winlean.deleteFileW(newWideCString(path))
      raise newException(IOError, "cannot open " & path)
    if not system.open(f, FileHandle(fd), (if readWrite: fmReadWrite else: fmWrite)):
      discard c_close(fd) # closes the handle too
      discard winlean.deleteFileW(newWideCString(path))
      raise newException(IOError, "cannot open " & path)
    true
  else:
    let access = if readWrite: posix.O_RDWR else: posix.O_WRONLY
    let fd = posix.open(cstring(path), access or posix.O_CREAT or posix.O_EXCL or
      cNoFollow or posix.O_CLOEXEC, 0o666)
    if fd < 0:
      if posix.errno == posix.EEXIST: return false
      raiseOSError(osLastError())
    if not system.open(f, FileHandle(fd), (if readWrite: fmReadWrite else: fmWrite)):
      discard posix.close(fd)
      discard posix.unlink(cstring(path)) # the file this call made
      raise newException(IOError, "cannot open " & path)
    true

proc makeOwnerFolder*(_: FileSystem; path: string): bool {.raises: [OSError, IOError].} =
  ## Makes the folder `path` (its parent must exist) for its owner alone
  ## (mode 0700 on POSIX; on Windows the folder's inherited rights). False
  ## when anything is at `path` already.
  enter(foWrite, path)
  when defined(windows):
    if os.dirExists(path) or os.fileExists(path): return false
    os.createDir(path)
    true
  else:
    if posix.mkdir(cstring(path), 0o700) == 0: return true
    if posix.errno == posix.EEXIST: return false
    raiseOSError(osLastError())

proc privateFolderProblem*(_: FileSystem; path: string): string {.raises: [OSError].} =
  ## Why `path` is not a folder only its owner can change, or "" when it is:
  ## a link, not a folder, owned by another user, or writable by its group or
  ## by others. POSIX only: on Windows it answers "" and checks nothing. It
  ## checks the folder itself, not its ancestors: a parent that another user
  ## can write in (and that is not sticky) lets that user rename the folder
  ## away, so the parent must be the user's own too.
  enter(foStat, path)
  when defined(windows):
    ""
  else:
    var st: posix.Stat
    if posix.lstat(cstring(path), st) != 0: raiseOSError(osLastError())
    if posix.S_ISLNK(st.st_mode): "it is a link"
    elif not posix.S_ISDIR(st.st_mode): "it is not a folder"
    elif st.st_uid != posix.geteuid(): "it belongs to another user"
    elif (uint32(st.st_mode) and 0o022'u32) != 0: "its group or others can write in it"
    else: ""
