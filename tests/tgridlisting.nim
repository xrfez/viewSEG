## Injects a native directory read error after the first grid entry on Linux.
## Seen to fail when the directory reader treated EIO as end of listing, or when
## the counter treated a listing's missing-path error as a missing folder.
## Leaving stale errno set made a complete listing look like a read failure.
## Treating links to directories as files counted a directory link ending in .tif.
## Skipping metadata for unknown entry types counted directories as grids.

import std/[os, strutils, tempfiles]
import viewSEG/core/[filesystem, gridfolders]

when defined(linux):
  import std/posix

  {.passL: "-Wl,--wrap=readdir".}

  var readingGrids, sawGrid, leaveStaleError, unknownEntryTypes: bool

  proc realReadDir(dir: ptr DIR): ptr Dirent {.importc: "__real_readdir", cdecl.}

  proc readDir(dir: ptr DIR): ptr Dirent {.exportc: "__wrap_readdir", cdecl.} =
    if readingGrids and sawGrid:
      errno = EIO
      return nil
    result = realReadDir(dir)
    if readingGrids and result != nil:
      let name = $cast[cstring](addr result.d_name)
      sawGrid = name == "a.tif" or name == "b.gtx"
    if leaveStaleError and result != nil: errno = EIO
    if unknownEntryTypes and result != nil: result.d_type = DT_UNKNOWN

proc vanishedAfterStat(op: FsOp; path: string) =
  if op == foList: raise newOSError(OSErrorCode(2), path)

proc main*() =
  let folder = createTempDir("grid-listing-", "")
  defer: removeDir(folder)
  writeFile(folder / "a.tif", "grid")
  writeFile(folder / "b.gtx", "grid")

  when defined(linux):
    readingGrids = true
    let partial = countGridFiles(folder)
    readingGrids = false
    doAssert sawGrid, "the fault followed a grid entry"
    doAssert partial == GridFileCount(problem: osErrorMsg(OSErrorCode(EIO))),
      "a partial listing reports EIO and discards its count: " & $partial

  setFsHook(vanishedAfterStat)
  let vanished = countGridFiles(folder)
  setFsHook(nil)
  doAssert vanished == GridFileCount(problem: osErrorMsg(OSErrorCode(2)).splitLines()[0]),
    "a missing path during listing is a read failure: " & $vanished

  when defined(linux): leaveStaleError = true
  let complete = countGridFiles(folder)
  when defined(linux): leaveStaleError = false
  doAssert complete == GridFileCount(files: 2), "a complete listing gives its count: " & $complete

  var entries = 0
  for kind, path in fs.walkDirChecked(folder):
    doAssert kind == pcFile and path in [folder / "a.tif", folder / "b.gtx"],
      "a listing only yields its children"
    inc entries
  doAssert entries == 2
  doAssertRaises OSError:
    for _ in fs.walkDirChecked(folder / "missing"):
      discard

  when defined(posix):
    createDir(folder / "sub.tif")
    createSymlink(folder / "sub.tif", folder / "directory-link.tif")
    createSymlink(folder / "a.tif", folder / "file-link.tif")
    doAssert countGridFiles(folder) == GridFileCount(files: 3),
      "only the link to a file adds a grid to the count"
    when defined(linux):
      unknownEntryTypes = true
      let unknown = countGridFiles(folder)
      unknownEntryTypes = false
      doAssert unknown == GridFileCount(files: 3),
        "entries with unknown types use their metadata to read the count"

when isMainModule:
  main()
