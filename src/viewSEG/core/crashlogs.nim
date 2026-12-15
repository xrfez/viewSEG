## Crash files beside the session logs. The main thread owns the platform's
## fatal error reporting from startup until normal return.

import std/[algorithm, os, strutils, times]
import filesystem
from log import sevWarning
from persist import Note, SessionLogPrefix

const
  KeptCrashes = 5
  QuotedBytes = 4096 ## the end of a crash file read for its warning, where the error is

type CloseCrash* = proc () {.nimcall, raises: [].}
  ## Restores the runtime hooks and closes this run's crash file.

var
  crashPath {.threadvar.}: string
  closeCrash {.threadvar.}: CloseCrash
  reported {.threadvar.}: string ## the crash file this start warned about
  drawn {.threadvar.}: bool      ## Messages drew its body this start

proc writeDiagnostic*(text: string) {.raises: [].} =
  ## Writes `text` as a line on stderr, after "viewSEG: ", unless this thread
  ## opened a crash file (`startCrashLog`). Other threads still try stderr.
  ## A failed write is ignored. Ordinary diagnostics never use the crash file.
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

proc modified(path: string): Time =
  try:
    fs.getLastModificationTime(path)
  except OSError:
    initTime(0, 0)

proc previousRun(dir: string): seq[Note] =
  ## The newest unrenamed nonempty crash file, by the time it was written,
  ## not by the time in its name. An empty file of that newest run is said,
  ## then removed. Older empty files are removed. Seen files count toward
  ## the five kept.
  result = @[]
  var crashes: seq[string] = @[]
  var seen: seq[string] = @[]
  var newest = ""
  var newestAt = initTime(0, 0)
  for kind, path in fs.walkDir(dir):
    if kind != pcFile: continue
    let name = path.extractFilename
    if not name.startsWith(SessionLogPrefix): continue
    if name.endsWith(".seen.crash"):
      seen.add path
    elif name.endsWith(".crash"):
      crashes.add path
      let at = modified(path)
      if newest.len == 0 or at > newestAt or (at == newestAt and path > newest):
        newest = path
        newestAt = at
  var keep: seq[string] = @[]
  for path in crashes:
    if path == newest: continue
    if fs.getFileSize(path) == 0: discard fs.tryRemoveFile(path)
    else: keep.add path
  for path in seen: keep.add path
  keep.sort()
  let reserve = newest.len > 0 and fs.getFileSize(newest) > 0
  let room = KeptCrashes - (if reserve: 1 else: 0)
  if keep.len > room:
    for i in 0 ..< keep.len - room:
      discard fs.tryRemoveFile(keep[i])
  if newest.len == 0: return
  if fs.getFileSize(newest) == 0:
    result.add (sevWarning, "The last run ended without a message")
    discard fs.tryRemoveFile(newest)
  else:
    reported = newest
    result.add (sevWarning, "An earlier run ended unexpectedly. " & newest & " — " &
      lastWords(newest))

proc noteCrashDrawn*() {.raises: [].} =
  ## Messages drew its body. The warning this start reported, if any, counts
  ## as told when the run returns normally.
  drawn = true

proc startCrashLog*(session: string;
    redirect: proc (path: string): CloseCrash {.nimcall.}): seq[Note] =
  ## Before starting the window, keep the newest five crash files (seen files
  ## included). The newest file is the one written last. A nonempty file that
  ## has not been renamed is a warning, which stays until Messages has drawn it
  ## and this run returns normally (`finishCrashLog` renames that file
  ## `.seen.crash`). An empty file of that newest run is the line "The last run
  ## ended without a message", then removed. A session log does not mark it, and
  ## no name's time is read. Offer this session's crash file to the platform even
  ## if a previous file could not be read. `redirect` returns a cleanup procedure
  ## on success and nil when the platform leaves its error reporting unchanged.
  drawn = false
  reported = ""
  result = @[]
  let dir = session.parentDir
  try:
    fs.createDir(dir)
    result = previousRun(dir)
  except OSError, IOError:
    discard
  let path = session.changeFileExt("crash")
  let close = redirect(path)
  if close != nil:
    crashPath = path
    closeCrash = close

proc finishCrashLog*() =
  ## Restores error reporting. When Messages drew this start's warning, renames
  ## the reported file to `.seen.crash`. Removes this run's crash file after a
  ## normal return. Never call during exception unwinding.
  if drawn and reported.len > 0:
    try:
      fs.moveFile(reported, reported.changeFileExt(".seen.crash"))
    except OSError, IOError:
      discard
  if crashPath.len > 0:
    closeCrash()
    closeCrash = nil
    discard fs.tryRemoveFile(crashPath)
    crashPath = ""
  drawn = false
  reported = ""
