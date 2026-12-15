## Without the empty-file check a nonempty crash disappeared too. Without
## the name filter an unrelated empty file was removed. Without pruning
## the sixth nonempty file survived.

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

  block retention:
    for i in 1..7:
      writeFile(dir / ("viewSEG-20261214-09000" & $i & "-1.crash"), "error")
    startCrashLog(session, proc (path: string): bool {.nimcall.} = false)
    finishCrashLog()
    doAssert not fileExists(dir / "viewSEG-20261214-090002-1.crash"), "sixth crash kept"
    doAssert fileExists(dir / "viewSEG-20261214-090003-1.crash"), "fifth crash removed"
    doAssert fileExists(other), "pruned unrelated file"

when isMainModule:
  main()
