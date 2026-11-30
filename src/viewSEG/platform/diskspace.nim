## Free space of the drive a folder is on.
##
## A folder that does not exist yet is answered from its nearest existing
## parent. A failure, or a path with no existing parent in 64 steps, is below
## 0: the caller does not refuse a write for a number it does not have.
##
## Linux uses `statvfs` (`f_bavail` blocks the caller may use, times
## `f_frsize`). Windows uses `GetDiskFreeSpaceExW`. Tests pass a `DiskProbe`
## and never call the OS. `core` does not import this; the program passes the
## number in.

import std/os

when defined(windows):
  import std/widestrs
  proc getDiskFreeSpaceExW(dir: WideCString; freeCaller, total, free: ptr uint64): int32 {.
    importc: "GetDiskFreeSpaceExW", dynlib: "kernel32.dll", stdcall.}
else:
  type
    StatVfs {.importc: "struct statvfs", header: "<sys/statvfs.h>", completeStruct.} = object
      f_bsize: culong
      f_frsize: culong
      f_blocks: uint64
      f_bfree: uint64
      f_bavail: uint64
      f_files: uint64
      f_ffree: uint64
      f_favail: uint64
      f_fsid: culong
      f_flag: culong
      f_namemax: culong
  proc c_statvfs(path: cstring; buf: ptr StatVfs): cint {.importc: "statvfs",
    header: "<sys/statvfs.h>".}

  static:
    doAssert sizeof(culong) == 8

type
  DiskProbe* = object
    ## A stand-in for the OS, so a test never asks a drive.
    isDir*: proc (path: string): bool {.nimcall, raises: [].}
    freeOf*: proc (path: string): int64 {.nimcall, raises: [].}

proc parentOf(path: string): string =
  let p = path.parentDir
  if p == path: "" else: p

proc nearest*(path: string; isDir: proc (path: string): bool {.nimcall, raises: [].}): string =
  ## The nearest existing directory at or above `path`. "" when none in 64 steps.
  var cur = path
  for _ in 0 ..< 64:
    if cur.len == 0: return ""
    if isDir(cur): return cur
    let up = parentOf(cur)
    if up.len == 0 or up == cur: return ""
    cur = up
  ""

proc freeSpace*(path: string; probe: DiskProbe): int64 =
  ## Free bytes on the drive `path` is on, through `probe`. Below 0 when no
  ## existing parent is found or the probe has no number.
  let dir = nearest(path, probe.isDir)
  if dir.len == 0: return -1
  probe.freeOf(dir)

proc realIsDir(path: string): bool {.nimcall, gcsafe, raises: [].} =
  dirExists(path)

proc realFree(path: string): int64 {.nimcall, gcsafe, raises: [].} =
  when defined(windows):
    var freeCaller, total, free: uint64
    let name = newWideCString(path)
    if getDiskFreeSpaceExW(name, addr freeCaller, addr total, addr free) == 0: return -1
    if freeCaller > uint64(int64.high): int64.high else: int64(freeCaller)
  else:
    var st: StatVfs
    if c_statvfs(path.cstring, addr st) != 0: return -1
    if st.f_frsize == 0: return -1
    let blocks = st.f_bavail
    let unit = uint64(st.f_frsize)
    if unit == 0 or blocks > uint64(int64.high) div unit: int64.high
    else: int64(blocks * unit)

proc freeSpace*(path: string): int64 {.gcsafe, raises: [].} =
  ## Free bytes a caller may use on the drive `path` is on. Below 0 when it
  ## cannot be read. Not for the UI thread: a slow drive holds the caller.
  ## The walk is written out here: a proc value is not gcsafe to call.
  var cur = path
  for _ in 0 ..< 64:
    if cur.len == 0: return -1
    if realIsDir(cur): return realFree(cur)
    let up = parentOf(cur)
    if up.len == 0 or up == cur: return -1
    cur = up
  -1
