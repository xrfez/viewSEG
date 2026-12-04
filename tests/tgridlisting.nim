## Injects a native directory read error after the first grid entry on Linux.
## Seen to fail when the directory reader treated EIO as end of listing, or when
## the counter treated a listing's missing-path error as a missing folder.
## Leaving stale errno set made a complete listing look like a read failure.
## Treating links to directories as files counted a directory link ending in .tif.
## Skipping metadata for unknown entry types counted directories as grids.
## With -d:gridMetadataFault and --dynlibOverride:kernel32 on Windows, a failed
## metadata lookup after opening the folder left its handle valid.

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

when defined(windows) and defined(gridMetadataFault):
  import std/winlean

  const NetNameDeleted = 64'i32
  var failedHandle = INVALID_HANDLE_VALUE

  proc failMetadata(handle: Handle; info: ptr BY_HANDLE_FILE_INFORMATION): WINBOOL {.
      exportc: "GetFileInformationByHandle", stdcall.} =
    failedHandle = handle
    setLastError(NetNameDeleted)
    result = 0

  proc checkMetadataFailure(folder: string) =
    let counted = countGridFiles(folder)
    doAssert counted == GridFileCount(problem: osErrorMsg(OSErrorCode(NetNameDeleted)).splitLines[0]),
      "a metadata failure preserves its reason: " & $counted
    doAssert failedHandle != INVALID_HANDLE_VALUE, "metadata failed after opening the folder"
    var flags: DWORD
    let stillOpen = getHandleInformation(failedHandle, addr flags) != 0
    if stillOpen: discard closeHandle(failedHandle)
    doAssert not stillOpen, "a failed Windows grid metadata query must close the folder handle"
    echo "tgridlisting: failed Windows metadata query closed its handle"

proc vanishedAfterStat(op: FsOp; path: string) =
  if op == foList: raise newOSError(OSErrorCode(2), path)

proc main*() =
  let folder = createTempDir("grid-listing-", "")
  defer: removeDir(folder)
  when defined(windows) and defined(gridMetadataFault):
    checkMetadataFailure(folder)
    return
  writeFile(folder / "a.tif", "grid")
  writeFile(folder / "b.gtx", "grid")
  doAssert countGridFiles(folder / "missing") == GridFileCount(),
    "a missing grid folder has no count error"
  doAssert countGridFiles(folder / "a.tif") ==
    GridFileCount(problem: "Expected a folder at this path."),
    "a grid folder must be a directory"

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
