## Crash files beside the session logs. Only the runtime writes to a redirected
## stderr. The main thread owns the redirect from startup until normal return.

import std/[algorithm, os, strutils]
import filesystem
from persist import SessionLogPrefix

const KeptCrashes = 5

var crashPath {.threadvar.}: string

proc writeDiagnostic*(text: string) {.raises: [].} =
  ## Writes a normal diagnostic to the original stderr when available.
  if crashPath.len == 0:
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard

proc startCrashLog*(session: string; redirect: proc (path: string): bool {.nimcall.}) =
  ## Before starting the window, keep the newest five nonempty files and offer this
  ## session's crash path to the platform. An inaccessible folder is harmless.
  let dir = session.parentDir
  try:
    fs.createDir(dir)
    var crashes: seq[string] = @[]
    for kind, path in fs.walkDir(dir):
      let name = path.extractFilename
      if kind == pcFile and name.startsWith(SessionLogPrefix) and name.endsWith(".crash"):
        if fs.getFileSize(path) == 0:
          discard fs.tryRemoveFile(path)
        else:
          crashes.add path
    crashes.sort()
    for i in 0 ..< crashes.len - KeptCrashes:
      discard fs.tryRemoveFile(crashes[i])
    let path = session.changeFileExt("crash")
    if redirect(path):
      crashPath = path
  except OSError, IOError:
    discard

proc finishCrashLog*() =
  ## Called only after a normal return, never during exception unwinding.
  if crashPath.len > 0:
    stderr.close()
    discard fs.tryRemoveFile(crashPath)
    crashPath = ""
