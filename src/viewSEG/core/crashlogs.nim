## Crash files beside the session logs. While one is open on stderr, the
## runtime writes its fatal diagnostics there and `writeDiagnostic` on the main
## thread writes nothing. The main thread owns the redirect from startup until
## normal return.

import std/[algorithm, os, strutils]
import filesystem
from log import sevWarning
from persist import Note, SessionLogPrefix, SessionLogSuffix

const
  KeptCrashes = 5
  QuotedBytes = 4096 ## the end of a crash file read for its warning, where the error is

var crashPath {.threadvar.}: string

proc writeDiagnostic*(text: string) {.raises: [].} =
  ## Writes `text` as a line on stderr, after "viewSEG: ", unless this thread
  ## opened a crash file on stderr (`startCrashLog`): then it writes nothing.
  ## A call from another thread does not see that file and writes the line
  ## into it, where it stays if the run then dies. A failed write is ignored.
  if crashPath.len == 0:
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard

func errorLine(text: string): string =
  ## The line of a crash file's `text` that names the failure. The runtime
  ## writes the frames first and the error last: the line starting "Error:",
  ## else a signal's ("SIGSEGV: ...") or "out of memory", else the last line
  ## that is not blank.
  var error, fault, last = ""
  for line in text.splitLines:
    if line.startsWith("Error:"):
      error = line
    elif line.startsWith("SIG") or line.startsWith("out of memory"):
      fault = line
    if not line.isEmptyOrWhitespace:
      last = line
  result = if error.len > 0: error elif fault.len > 0: fault else: last

proc lastWords(path: string): string =
  ## The failure the crash file at `path` names, read from its last
  ## `QuotedBytes` only: an arbitrary file is never loaded at startup.
  var file: File
  if not fs.open(file, path):
    return "Could not read the crash file."
  var text = newString(QuotedBytes)
  try:
    file.setFilePos(max(0, fs.getFileSize(path) - QuotedBytes))
    text.setLen(fs.readBuffer(file, path, addr text[0], text.len))
  finally:
    fs.closeChecked(file, path)
  errorLine(text)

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

  # The newest run's log or crash file names the last run. A start that opened
  # its window writes its session log after reporting the warning, so the
  # warning is said once; a start that returned before has none, and the next
  # start says it. A failure before the session log has only the crash file.
  if latest in crashes:
    result.add (sevWarning, "The last run ended unexpectedly. " & latest & " — " &
      lastWords(latest))

proc startCrashLog*(session: string; redirect: proc (path: string): bool {.nimcall.}): seq[Note] =
  ## Before starting the window, keep the newest five nonempty crash files and
  ## return a warning when the latest run left one: the newest session log or
  ## crash file in the folder names that run. The warning is said until a
  ## start writes its session log `session`, which it does after reporting it.
  ## Offer this session's crash file to the platform even if a previous file
  ## could not be read.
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
