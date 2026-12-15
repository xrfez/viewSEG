## Without the empty-file check a nonempty crash disappeared too. Without
## the name filter an unrelated empty file was removed. Without pruning
## the sixth nonempty file survived.

## Quoting the file's first line quoted a frame or "Traceback", not the error;
## reading only its start missed the error of a file over the bound.

## Without checking the newest run an older crash was reported. Without
## remembering a warning, the same crash was reported twice. Ignoring an open
## failure lost its explanation. Marking the crash seen by renaming it at start
## lost the warning of a start that returned before its window opened.
## A failed frame capture wrote to stderr directly, bypassing writeDiagnostic.

import std/[assertions, os, strutils, tempfiles]
from viewSEG/core/log import sevWarning
from viewSEG/core/persist import Note
import viewSEG/core/[crashlogs, filesystem]

const
  ReleaseException = "app.nim(1160)            runWindow\n" &
    "Error: unhandled exception: forced frame failure [ValueError]\n"
    ## A release build: the raising frame, then the error.
  CheckedException = "Traceback (most recent call last)\r\n" &
    "viewSEG.nim(312)         viewSEG\r\n" &
    "app.nim(1160)            runWindow\r\n" &
    "Error: unhandled exception: index 3 not in 0 .. 2 [IndexDefect]\r\n"
    ## A checked build (stack and line traces on), as the Windows runtime writes it.
  CheckedFault = "Traceback (most recent call last)\r\n" &
    "viewSEG.nim(312)         viewSEG\r\n" &
    "app.nim                  runWindow\r\n" &
    "SIGSEGV: Illegal storage access. (Attempt to read from nil?)\r\n"

proc failOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foOpen: raise newException(OSError, "read denied")

proc start(session: string): seq[Note] =
  ## A start that returns before its window opens: it writes no session log.
  result = startCrashLog(session, proc (path: string): CloseCrash {.nimcall.} = nil)
  finishCrashLog()

proc opened(session: string): seq[Note] =
  ## A start that opened its window: its session log, written after the
  ## warning was reported, names the newest run from then on.
  result = start(session)
  writeFile(session, "The last run ended unexpectedly.\n")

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
    writeFile(previous & ".crash", ReleaseException)
    let notes = start(session)
    doAssert notes.len == 1, "missing warning"
    doAssert notes[0].severity == sevWarning
    let text = notes[0].text
    doAssert "last run ended unexpectedly" in text and previous & ".crash" in text, text
    doAssert text.endsWith(" — Error: unhandled exception: forced frame failure [ValueError]"),
      "quoted the frame, not the error: " & text
    doAssert opened(dir / "viewSEG-20261214-100000-14.log").len == 1, "early start lost the warning"
    doAssert fileExists(previous & ".crash") and readFile(previous & ".crash") == ReleaseException,
      "crash file changed"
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

  block errorLine:
    # What the runtime writes: the frames first, the error last.
    for (name, written, quoted) in [
        ("100201", CheckedException, "Error: unhandled exception: index 3 not in 0 .. 2 " &
          "[IndexDefect]"),
        ("100202", CheckedFault, "SIGSEGV: Illegal storage access. (Attempt to read from nil?)"),
        ("100203", "app.nim(1160)            runWindow\r\nout of memory\r\n", "out of memory"),
        ("100204", "app.nim(1160)            runWindow\nlast words\n\n  \n", "last words"),
        ("100205", repeat("frames.nim(1)            frame\n", 300) & ReleaseException,
          "Error: unhandled exception: forced frame failure [ValueError]"),
        ("100206", ReleaseException & "SIGABRT: Abnormal termination.\nviewSEG: late\n",
          "Error: unhandled exception: forced frame failure [ValueError]"),
        ("100207", CheckedFault & "viewSEG: late\n",
          "SIGSEGV: Illegal storage access. (Attempt to read from nil?)")]:
      writeFile(dir / ("viewSEG-20261214-" & name & "-13.crash"), written)
      let notes = start(session)
      doAssert notes.len == 1 and notes[0].text.endsWith(" — " & quoted), name & ": " & $notes

  block longFile:
    # A file far over the bound is read from its end only, and the quote stays short.
    writeFile(dir / "viewSEG-20261214-100208-13.crash", ReleaseException & repeat('x', 100_000))
    let notes = start(session)
    doAssert notes.len == 1 and notes[0].text.len < 4096 + 200, "unbounded quote"
    doAssert notes[0].text.endsWith(repeat('x', 64)), notes[0].text[^80..^1]

  block oneWriter:
    # The window run's modules write to stderr only through `writeDiagnostic`,
    # which is silent while the main thread has a crash file open.
    let src = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"
    var direct: seq[string] = @[]
    for part in ["core", "platform", "ui", "view"]:
      for path in walkDirRec(src / part):
        if path.endsWith(".nim") and path.extractFilename != "crashlogs.nim":
          var n = 0
          for line in lines(path):
            inc n
            if "stderr.write" in line:
              direct.add path.relativePath(src) & ":" & $n
    doAssert direct.len == 0, "stderr written around writeDiagnostic: " & $direct

when isMainModule:
  main()
