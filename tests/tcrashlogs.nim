## Without the empty-file check a nonempty crash disappeared too. Without
## the name filter an unrelated empty file was removed.

import std/[assertions, os, tempfiles]
import viewSEG/core/crashlogs

proc main*() =
  ## Exercises startup on a prepared log folder.
  let dir = createTempDir("crashes-", "")
  defer: removeDir(dir)
  let session = dir / "viewSEG-20261215-090000-14.log"
  let empty = dir / "viewSEG-20261214-090000-13.crash"
  let full = dir / "viewSEG-20261213-090000-12.crash"
  let other = dir / "other.crash"
  writeFile(empty, "")
  writeFile(full, "failure")
  writeFile(other, "")
  startCrashLog(session, proc (path: string): bool {.nimcall.} = false)
  finishCrashLog()
  doAssert not fileExists(empty), "empty crash kept"
  doAssert fileExists(full), "lost crash text"
  doAssert fileExists(other), "removed unrelated file"

when isMainModule:
  main()
