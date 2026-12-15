## Without the empty-file check a nonempty crash disappeared too. Without
## the name filter an unrelated empty file was removed. Without pruning
## the sixth nonempty file survived.

## Without checking the newest run an older crash was reported. Without
## remembering a warning, the same crash was reported twice. Ignoring an open
## failure lost its explanation. Ignoring a lost rename reported another file.

import std/[assertions, os, strutils, tempfiles]
from viewSEG/core/log import sevWarning
from viewSEG/core/persist import Note
import viewSEG/core/[crashlogs, filesystem]

proc failOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foOpen: raise newException(OSError, "read denied")

proc claimFirst(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path.endsWith(".seen.crash"):
    try:
      writeFile(path, "already claimed")
    except IOError as e:
      raise newException(OSError, e.msg)

proc start(session: string): seq[Note] =
  result = startCrashLog(session, proc (path: string): bool {.nimcall.} = false)
  finishCrashLog()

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
  doAssert start(session).len == 0, "empty last run reported"
  doAssert not fileExists(empty), "empty crash kept"
  doAssert fileExists(full), "lost crash text"
  doAssert fileExists(other), "removed unrelated file"

  block retention:
    for i in 1..7:
      writeFile(dir / ("viewSEG-20261214-09000" & $i & "-1.crash"), "error")
    writeFile(dir / "viewSEG-20261214-090008-1.log", "normal")
    doAssert start(session).len == 0, "clean last run reported"
    doAssert not fileExists(dir / "viewSEG-20261214-090002-1.crash"), "sixth crash kept"
    doAssert fileExists(dir / "viewSEG-20261214-090003-1.crash"), "fifth crash removed"
    doAssert fileExists(other), "pruned unrelated file"

  block warning:
    let previous = dir / "viewSEG-20261214-100000-13"
    writeFile(previous & ".log", "normal messages")
    writeFile(previous & ".crash", "a failure here\r\nsecond line\n")
    let notes = start(session)
    doAssert notes.len == 1, "missing warning"
    doAssert notes[0].severity == sevWarning
    let text = notes[0].text
    let kept = previous & ".seen.crash"
    doAssert "last run ended unexpectedly" in text and kept in text, text
    doAssert "a failure here" in text and "second line" notin text and '\r' notin text, text
    doAssert readFile(kept) == "a failure here\r\nsecond line\n"
    doAssert start(session).len == 0, "warning repeated"
    writeFile(dir / "viewSEG-20261214-100001-13.crash", "out of memory")
    let early = start(session)
    doAssert early.len == 1 and "out of memory" in early[0].text, "lost early crash"

  block inaccessible:
    writeFile(dir / "viewSEG-20261214-100002-13.crash", "unreadable")
    setFsHook(failOpen)
    defer: setFsHook(nil)
    let notes = start(session)
    doAssert notes.len == 1 and "Could not read" in notes[0].text, "open failure lost"

  block claimed:
    let previous = dir / "viewSEG-20261214-100003-13"
    writeFile(previous & ".crash", "this run")
    setFsHook(claimFirst)
    defer: setFsHook(nil)
    doAssert start(session).len == 0, "reported another file"
    doAssert readFile(previous & ".seen.crash") == "already claimed"

when isMainModule:
  main()
