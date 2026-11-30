## The names of a project's records database as it travels: the working database kept in the
## program's own configuration folder, and the copy kept in the project folder. Everything
## here is a pure function of its text: nothing touches the file system, so a link is
## resolved by the caller (on a job) before the folder is named here.
##
## The working copies sit under `<config>/records/projects/<key>/`:
##
## - `records.vsdb`: the working database;
## - `incoming-<pid>.vsdb`: the folder copy fetched at an open;
## - `outgoing-<pid>-<n>.vsdb`: a snapshot on its way to the folder;
## - `view-<pid>.vsdb`: a read-only program's view of the folder copy;
## - `aside-<yyyymmdd-HHMMSS>.vsdb`: a working database set aside.
##
## The key is `<project id>-<folder hash>`: the 32 hex characters of the project's id and 16 of
## a fixed 64-bit FNV-1a of the canonical folder (`std/hashes` is not used: its values may
## change between Nim versions). The key, and so every name, is made of lower-case letters,
## digits and `-` only, whatever the id or the folder text was, so it is a safe name on Linux
## and on Windows (no reserved character, no device name, at most 49 characters).

import std/[math, os, strutils, times]
import schema

const
  ProjectsFolder* = "projects"  ## inside `RecordsFolder`: one folder per project key
  FolderCopyName* = RecordsFile ## the project folder's copy of the records database
  WorkingName* = RecordsFile    ## the working database's name inside its folder
  IdLen* = 32                   ## characters of a project id
  HashLen* = 16                 ## hex characters of the folder hash
  Fnv64Offset = 0xcbf29ce484222325'u64
  Fnv64Prime = 0x100000001b3'u64
  HexDigits = "0123456789abcdef"

func fnv1a64*(s: openArray[char]): uint64 =
  ## The 64-bit FNV-1a hash of the bytes of `s`. Its values never change.
  result = Fnv64Offset
  for c in s:
    result = (result xor uint64(ord(c))) * Fnv64Prime

func hex16*(x: uint64): string =
  ## `x` as 16 lower-case hex characters.
  result = newString(16)
  for i in 0 ..< 16:
    result[15 - i] = HexDigits[int((x shr (4 * i)) and 0xf)]

func isProjectId*(id: string): bool =
  ## True for 32 lower-case hex characters, the form a new project's id has.
  if id.len != IdLen:
    return false
  for c in id:
    if c notin {'0' .. '9', 'a' .. 'f'}:
      return false
  result = true

func isAbsoluteDrive(p: string): bool =
  ## `p` starts with a drive letter and a colon.
  p.len >= 2 and p[0] in {'a' .. 'z', 'A' .. 'Z'} and p[1] == ':'

func canonicalFolder*(path: string, windows = defined(windows)): string =
  ## The text a folder is named by, from a path whose links the caller has already resolved:
  ## separators made one (`/` on Linux; `\` on Windows, where `/` is a separator too), empty
  ## and `.` segments dropped, `..` taken against the segment before it (never above the
  ## root, nor above a UNC share), no trailing separator (except of a root). On Windows the
  ## `\\?\` prefix is dropped, the drive letter is followed by `\` and the ASCII letters are
  ## lower case. A path that is not absolute keeps its leading `..` segments; the caller
  ## passes an absolute one. Two spellings of one folder give one text; folders that differ
  ## in case on Linux, or in a character beyond ASCII's case on Windows, stay different.
  let sep = if windows: '\\' else: '/'
  var p = path
  var root = ""
  var floorCount = 0 ## segments `..` may not remove
  var absolute = false
  if windows:
    p = p.replace('/', '\\')
    if p.startsWith("\\\\?\\UNC\\"):
      p = "\\\\" & p.substr(8)
    elif p.startsWith("\\\\?\\") or p.startsWith("\\\\.\\"):
      p = p.substr(4)
    if isAbsoluteDrive(p):
      root = $p[0].toLowerAscii & ":"
      p = p.substr(2)
      absolute = p.startsWith('\\')
      if absolute:
        root.add '\\'
    elif p.startsWith("\\\\"):
      root = "\\\\"
      absolute = true
      floorCount = 2
    elif p.startsWith('\\'):
      root = "\\"
      absolute = true
  elif p.startsWith('/'):
    root = "/"
    absolute = true
  var segments: seq[string] = @[]
  for seg in p.split(sep):
    if seg.len == 0 or seg == ".":
      continue
    if seg == "..":
      if segments.len > floorCount and segments[^1] != "..":
        segments.setLen(segments.len - 1)
      elif not absolute:
        segments.add seg
    else:
      segments.add seg
  result = root & segments.join($sep)
  if windows:
    result = result.toLowerAscii

func projectKey*(id, canonical: string): string =
  ## The folder name of a project's working copies: `<id>-<folder hash>`, the hash of
  ## `canonical` (from `canonicalFolder`). An id that is not 32 lower-case hex characters
  ## (a hostile or damaged document) is replaced by `x` and the hash of its text, so the key
  ## stays a safe name and two different ids never give one key. The project's own id is
  ## `""` only for a project made before ids; its caller does not ask for a key.
  let who = if isProjectId(id): id else: "x" & hex16(fnv1a64(id))
  result = who & "-" & hex16(fnv1a64(canonical))

func localDir*(configDir, key: string): string =
  ## The folder of a project's working copies, in the configuration folder.
  configDir / RecordsFolder / ProjectsFolder / key

func incomingName*(pid: Natural): string =
  ## The folder copy fetched at an open by the program with process id `pid`.
  "incoming-" & $pid & ".vsdb"

func outgoingName*(pid, n: Natural): string =
  ## The `n`th snapshot on its way to the folder, made by process `pid`.
  "outgoing-" & $pid & "-" & $n & ".vsdb"

func viewName*(pid: Natural): string =
  ## The view of the folder copy a read-only program (process `pid`) opens.
  "view-" & $pid & ".vsdb"

type Civil* = tuple[year, month, day, hour, minute, second: int]
  ## A time of day on the calendar, in UTC.

func civilTime*(unix: int64): Civil =
  ## The calendar date and the time of day of `unix` seconds since 1970, in UTC, worked out
  ## by arithmetic alone: no time zone object is made (the standard library keeps one for
  ## each thread that asks for a zone, and a thread that ends leaves it behind).
  let days = floorDiv(unix, 86_400'i64)
  let secs = int(unix - days * 86_400)
  let z = days + 719_468
  let era = floorDiv(z, 146_097'i64)
  let doe = z - era * 146_097
  let yoe = (doe - doe div 1460 + doe div 36_524 - doe div 146_096) div 365
  let doy = doe - (365 * yoe + yoe div 4 - yoe div 100)
  let mp = (5 * doy + 2) div 153
  let month = int(if mp < 10: mp + 3 else: mp - 9)
  result = (year: int(yoe + era * 400) + (if month <= 2: 1 else: 0), month: month,
    day: int(doy - (153 * mp + 2) div 5 + 1), hour: secs div 3600, minute: secs mod 3600 div 60,
    second: secs mod 60)

func asideNameAt*(unix: int64): string =
  ## `asideName` of the UTC time `unix` (seconds since 1970).
  func two(n: int): string =
    intToStr(n, 2)

  let c = civilTime(unix)
  "aside-" & intToStr(c.year, 4) & two(c.month) & two(c.day) & "-" & two(c.hour) &
    two(c.minute) & two(c.second) & ".vsdb"

func asideName*(at: DateTime): string =
  ## The name a working database is set aside by, from the time (`yyyymmdd-HHMMSS`, as the
  ## fields of `at` say, no time zone applied).
  func two(n: int): string =
    intToStr(n, 2)

  "aside-" & intToStr(at.year, 4) & two(ord(at.month)) & two(at.monthday) & "-" &
    two(at.hour) & two(at.minute) & two(at.second) & ".vsdb"
