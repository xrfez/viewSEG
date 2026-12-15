## Separate binary: launches itself with and without an inherited standard error.
## Without redirection the child left no file. Without clean-up it left an empty
## file. Redirecting an open stream swallowed the console diagnostic.
## Skipping the redirect before a worker failure, a signal or the runtime's
## allocation failure left no report in each case.

import std/[assertions, os, osproc, strutils, tempfiles]
import viewSEG/core/crashlogs
import viewSEG/platform/crashfile
when defined(windows):
  from std/winlean import setStdHandle, STD_ERROR_HANDLE

when defined(windows) and not defined(console):
  import system {.all.} # call the runtime's failure path without exhausting memory
  from viewSEG/platform/trayguard import guardFatalSignals, guardUnhandled

  proc raiseSignal(signal: cint): cint {.cdecl, importc: "raise", header: "<signal.h>".}
  var SIGSEGV {.importc, header: "<signal.h>".}: cint

  proc cleanup() {.nimcall, gcsafe, raises: [].} =
    discard

  proc failWorker() {.thread.} =
    raise newException(ValueError, "worker failed")

proc child(mode, session: string) =
  when defined(windows):
    if mode != "open":
      stderr.close()
      doAssert setStdHandle(STD_ERROR_HANDLE, 0) != 0
  discard startCrashLog(session, redirectCrash)
  writeDiagnostic("ordinary diagnostic")
  if mode == "main":
    raise newException(ValueError, "main thread failed")
  when defined(windows) and not defined(console):
    guardFatalSignals(cleanup)
    guardUnhandled(cleanup)
    case mode
    of "worker":
      var worker: Thread[void]
      createThread(worker, failWorker)
      joinThread(worker)
    of "defect":
      raise newException(AssertionDefect, "main thread defect")
    of "signal":
      discard raiseSignal(SIGSEGV)
    of "memory":
      raiseOutOfMem()
    of "clean":
      let path = session.changeFileExt("crash")
      if not fileExists(path): quit(2)
      if getFileSize(path) != 0: quit(3)
    else:
      discard
  finishCrashLog()
  if mode == "open": writeDiagnostic("still open")

proc main*() =
  ## Checks the file after the child has ended.
  if paramCount() == 2:
    child(paramStr(1), paramStr(2))
    return
  let dir = createTempDir("crash-", "")
  defer: removeDir(dir)
  for (mode, expected) in [("open", ""), ("clean", ""), ("main", "main thread failed"),
      ("worker", "worker failed"), ("defect", "main thread defect"), ("signal", "SIGSEGV"),
      ("memory", "out of memory")]:
    let session = dir / (mode & ".log")
    let path = session.changeFileExt("crash")
    let (output, code) = execCmdEx(quoteShellCommand([getAppFilename(), mode, session]))
    if mode == "open":
      doAssert "ordinary diagnostic" in output, "lost console output"
      doAssert "still open" in output, "closed console"
    when defined(windows) and not defined(console):
      if expected.len > 0:
        doAssert code == 1 and fileExists(path), "missing crash file for " & mode & " " & $code
        let text = readFile(path)
        doAssert expected in text and "ordinary diagnostic" notin text, mode & ": " & text
      else:
        doAssert code == 0, "clean child failed " & $code
        doAssert not fileExists(path), "crash file after a clean exit"
    else:
      doAssert not fileExists(path), "redirected outside the Windows GUI"
      when not defined(windows):
        if mode == "main": doAssert "main thread failed" in output, output

when isMainModule:
  main()
