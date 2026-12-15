## Separate binary: launches itself with and without an inherited standard error.
## Without redirection the child left no file. Without clean-up it left an empty
## file. Redirecting an open stream swallowed the console diagnostic.

import std/[assertions, os, osproc, strutils, tempfiles]
import viewSEG/core/crashlogs
import viewSEG/platform/crashfile
when defined(windows):
  from std/winlean import setStdHandle, STD_ERROR_HANDLE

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
    if mode == "clean":
      let path = session.changeFileExt("crash")
      if not fileExists(path): quit(2)
      if getFileSize(path) != 0: quit(3)
  finishCrashLog()
  if mode == "open": writeDiagnostic("still open")

proc main*() =
  ## Checks the file after the child has ended.
  if paramCount() == 2:
    child(paramStr(1), paramStr(2))
    return
  let dir = createTempDir("crash-", "")
  defer: removeDir(dir)
  let session = dir / "viewSEG-20261214-132030-123.log"
  let path = session.changeFileExt("crash")
  for mode in ["open", "clean", "main"]:
    let (output, code) = execCmdEx(quoteShellCommand([getAppFilename(), mode, session]))
    if mode == "open":
      doAssert "ordinary diagnostic" in output, "lost console output"
      doAssert "still open" in output, "closed console"
    when defined(windows) and not defined(console):
      if mode == "main":
        doAssert code == 1 and fileExists(path), "missing crash file"
        let text = readFile(path)
        doAssert "main thread failed" in text and "ordinary diagnostic" notin text, text
      else:
        doAssert code == 0, "clean child failed " & $code
        doAssert not fileExists(path), "crash file after a clean exit"
    else:
      doAssert not fileExists(path), "redirected outside the Windows GUI"
      when not defined(windows):
        if mode == "main": doAssert "main thread failed" in output, output

when isMainModule:
  main()
