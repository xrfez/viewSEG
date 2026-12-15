## Crash files beside the session logs. Only the runtime writes to a redirected
## stderr. The main thread owns the redirect from startup until normal return.

import std/[algorithm, os, strutils]
import filesystem
from log import sevWarning
from persist import Note, SessionLogPrefix, SessionLogSuffix

const KeptCrashes = 5

var crashPath {.threadvar.}: string

proc writeDiagnostic*(text: string) {.raises: [].} =
  ## Writes a normal diagnostic to the original stderr when available.
  if crashPath.len == 0:
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard

proc firstLine(path: string): string =
  # A release diagnostic fits in a few KiB. Never load an arbitrary file at startup.
  var file: File
  if not fs.open(file, path):
    return "Could not read the crash file."
  var text = newString(4096)
  try:
    text.setLen(fs.readBuffer(file, path, addr text[0], text.len))
  finally:
    fs.closeChecked(file, path)
  for line in text.splitLines:
    return line

proc previousRun(dir: string): seq[Note] =
  result = @[]
  var crashes: seq[string] = @[]
  var latest = ""
  for kind, path in fs.walkDir(dir):
    let name = path.extractFilename
    if kind == pcFile and name.startsWith(SessionLogPrefix):
      case name.splitFile.ext
      of SessionLogSuffix:
        latest = max(latest, path.changeFileExt("crash"))
      of ".crash":
        latest = max(latest, path)
        if fs.getFileSize(path) == 0:
          discard fs.tryRemoveFile(path)
        else:
          crashes.add path
      else:
        discard
  crashes.sort()
  for i in 0 ..< crashes.len - KeptCrashes:
    discard fs.tryRemoveFile(crashes[i])

  # A clean run has only a session log. An early failure can have only stderr.
  if latest in crashes and not latest.endsWith(".seen.crash"):
    let seen = latest.changeFileExt("seen.crash")
    let line = firstLine(latest)
    if fs.moveNoReplace(latest, seen):
      result.add (sevWarning, "The last run ended unexpectedly. " & seen & " — " & line)

proc startCrashLog*(session: string; redirect: proc (path: string): bool {.nimcall.}): seq[Note] =
  ## Before starting the window, keep the newest five nonempty crash files and
  ## return a warning once for a crash of the latest run. Offer this session's
  ## path to the platform even if a previous file could not be read.
  result = @[]
  let dir = session.parentDir
  try:
    fs.createDir(dir)
    result = previousRun(dir)
  except OSError, IOError:
    discard
  let path = session.changeFileExt("crash")
  if redirect(path):
    crashPath = path

proc finishCrashLog*() =
  ## Called only after a normal return, never during exception unwinding.
  if crashPath.len > 0:
    stderr.close()
    discard fs.tryRemoveFile(crashPath)
    crashPath = ""
