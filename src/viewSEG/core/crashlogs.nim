## Crash files and their crash dumps beside the session logs. The main thread owns the platform's
## fatal error reporting from startup until normal return.

import std/[algorithm, os, strutils, times]
import filesystem
from log import sevWarning
from persist import Note, SessionLogPrefix

const
  KeptCrashes = 5
  QuotedBytes = 4096 ## the end of a crash file read for its warning, where the error is
  FaultBytes = 512   ## the start read for a Windows fault's line, which is written first

type CloseCrash* = proc () {.nimcall, raises: [].}
  ## Restores the runtime hooks, removes a fault's filter, ends the crash
  ## dump's thread and closes this run's crash file. When a fault is already
  ## under way it does not return: it waits a bounded time for that fault's
  ## dump and ends the process with exit code 1, the file kept with its line.

var
  crashPath {.threadvar.}: string
  closeCrash {.threadvar.}: CloseCrash
  reported {.threadvar.}: string ## the crash file this start warned about
  told {.threadvar.}: string     ## the text of the warning this start reported
  drawn {.threadvar.}: bool      ## Messages drew that warning's row this start

proc writeDiagnostic*(text: string) {.raises: [].} =
  ## Writes `text` as a line on stderr, after "viewSEG: ", unless this thread
  ## opened a crash file (`startCrashLog`). Other threads still try stderr.
  ## A failed write is ignored. Ordinary diagnostics never use the crash file.
  if crashPath.len == 0:
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard

func faultIn(text: string): string =
  ## The first Windows fault's line ("Fault: ...", platform/faultline) in `text`.
  for line in text.splitLines:
    if line.startsWith("Fault:"):
      return line
  ""

func noDumpIn(text: string): string =
  ## A line that the dump is missing ("No crash dump: ...") in `text`.
  for line in text.splitLines:
    if line.startsWith("No crash dump:"):
      return line
  ""

func errorLine(head, text: string): string =
  ## The failure a crash file names, from its first `FaultBytes` (`head`) and
  ## its last `QuotedBytes` (`text`). The runtime writes the frames first and
  ## the error last: the line starting "Error:", else a signal's ("SIGSEGV:
  ## ...") or "out of memory". A Windows fault's line ("Fault: ...") is written
  ## before the runtime's own, usually first in the file: it comes first, then
  ## " — " and the runtime's line when there is one. With neither, the last
  ## line that is not blank.
  var error, signal, last = ""
  for line in text.splitLines:
    if line.startsWith("Error:"):
      error = line
    elif line.startsWith("SIG") or line.startsWith("out of memory"):
      signal = line
    if not line.isEmptyOrWhitespace:
      last = line
  var fault = faultIn(text)
  if fault.len == 0: fault = faultIn(head)
  let runtime = if error.len > 0: error else: signal
  result =
    if fault.len == 0: (if runtime.len > 0: runtime else: last)
    elif runtime.len == 0: fault
    else: fault & " — " & runtime

func dumpOf(crash: string): string =
  ## The crash dump written beside the crash file `crash`, seen or not.
  let stem = if crash.endsWith(".seen.crash"): crash[0 ..< ^".seen.crash".len]
    else: crash.changeFileExt("")
  result = stem & ".dmp"

proc readQuoted(path: string; head, text: var string): bool =
  ## The first `FaultBytes` and the last `QuotedBytes` of `path`. False when
  ## the file cannot be opened.
  var file: File
  if not fs.open(file, path):
    return false
  head = newString(FaultBytes)
  text = newString(QuotedBytes)
  try:
    head.setLen(fs.readBuffer(file, path, addr head[0], head.len))
    file.setFilePos(max(0, fs.getFileSize(path) - QuotedBytes))
    text.setLen(fs.readBuffer(file, path, addr text[0], text.len))
  finally:
    fs.closeChecked(file, path)
  true

proc lastWords(path: string): string =
  ## The failure the crash file at `path` names, read from its first
  ## `FaultBytes` and its last `QuotedBytes` only: an arbitrary file is never
  ## loaded at startup.
  var head, text: string
  if not readQuoted(path, head, text):
    return "Could not read the crash file."
  errorLine(head, text)

proc missingDump(path: string): string =
  ## The crash file's line that its dump is missing, or "" when it does not
  ## say so. Read from the same ends as `lastWords`.
  var head, text: string
  if not readQuoted(path, head, text):
    return ""
  result = noDumpIn(head)
  if result.len == 0: result = noDumpIn(text)

proc holdsData(path: string): bool =
  ## A file that exists and is not empty. A missing file, or one whose size
  ## cannot be read, does not.
  try:
    fs.fileExists(path) and fs.getFileSize(path) > 0
  except OSError:
    false

proc emptyFile(path: string): bool =
  ## A file whose size reads as 0. One whose size cannot be read is not.
  try:
    fs.getFileSize(path) == 0
  except OSError:
    false

proc modified(path: string): Time =
  try:
    fs.getLastModificationTime(path)
  except OSError:
    initTime(0, 0)

proc newer(path: string; at: Time; best: string; bestAt: Time): bool =
  ## Whether `path` written at `at` is later than `best`; a tie goes to the larger name.
  best.len == 0 or at > bestAt or (at == bestAt and path > best)

proc removeWithDump(path: string) =
  ## Removes the crash file `path` and its dump (a dump goes with itself).
  discard fs.tryRemoveFile(path)
  discard fs.tryRemoveFile(dumpOf(path))

proc previousRun(dir: string): seq[Note] =
  ## The newest unrenamed nonempty crash file and the newest empty one, each
  ## by the time it was written, not by the time in its name. The nonempty file
  ## is warned about, with its dump when that file holds data and the crash
  ## file does not say the dump is missing; otherwise that line is quoted and
  ## the dump, left unfinished by the fault, is removed. The
  ## empty one is said
  ## and removed when it is also newer than every other crash file; other empty
  ## files are removed unsaid, with their dumps. Seen files, and dumps whose
  ## crash file is gone, count toward the five kept; a crash file goes with its
  ## dump. An empty dump was never written: it is removed and counts nowhere.
  result = @[]
  var crashes: seq[string] = @[]
  var seen: seq[string] = @[]
  var dumps: seq[string] = @[]
  var unwritten: seq[string] = @[] # empty dumps
  var newest = ""
  var newestAt = initTime(0, 0)
  var newestEmpty = ""
  var newestEmptyAt = initTime(0, 0)
  for kind, path in fs.walkDir(dir):
    let name = path.extractFilename
    if kind == pcFile and name.startsWith(SessionLogPrefix):
      if name.endsWith(".dmp"):
        if emptyFile(path): unwritten.add path
        else: dumps.add path
      elif name.endsWith(".seen.crash"):
        seen.add path
      elif name.endsWith(".crash"):
        crashes.add path
        let at = modified(path)
        if fs.getFileSize(path) == 0:
          if newer(path, at, newestEmpty, newestEmptyAt):
            newestEmpty = path
            newestEmptyAt = at
        elif newer(path, at, newest, newestAt):
          newest = path
          newestAt = at
  for path in unwritten: discard fs.tryRemoveFile(path)
  let sayEmpty = newestEmpty.len > 0 and
    (newest.len == 0 or not newer(newest, newestAt, newestEmpty, newestEmptyAt))
  var keep: seq[string] = @[]
  var owned: seq[string] = @[] # dumps that go with a crash file that remains
  for path in crashes:
    if fs.getFileSize(path) == 0:
      if path != newestEmpty or not sayEmpty:
        removeWithDump(path)
    elif path != newest:
      keep.add path
  for path in seen: keep.add path
  for path in crashes & seen:
    if not (sayEmpty and path == newestEmpty):
      owned.add dumpOf(path)
  for path in dumps:
    if path notin owned: keep.add path
  keep.sort()
  let room = KeptCrashes - (if newest.len > 0: 1 else: 0)
  if keep.len > room:
    for i in 0 ..< keep.len - room:
      removeWithDump(keep[i])
  if newest.len > 0:
    reported = newest
    told = "An earlier run ended unexpectedly. " & newest & " — " & lastWords(newest)
    let dump = dumpOf(newest)
    let missing = missingDump(newest)
    if missing.len > 0:
      # The fault's thread removes nothing (platform/crashdump): what it left
      # of a dump it says is missing goes here.
      told.add " " & missing
      discard fs.tryRemoveFile(dump)
    elif holdsData(dump):
      told.add " Crash dump: " & dump
    result.add (sevWarning, told)
  if sayEmpty:
    result.add (sevWarning, "The last run ended without a message")
    discard fs.tryRemoveFile(newestEmpty)

proc noteCrashDrawn*(text: string) {.raises: [].} =
  ## The Messages list showed at least half the height of the row for `text`
  ## inside its clip. If it was the startup crash warning, it counts as told
  ## on a normal return.
  if told.len > 0 and text == told:
    drawn = true

proc startCrashLog*(session: string;
    redirect: proc (path: string; diagnostics: var bool): CloseCrash {.nimcall.}):
    seq[Note] =
  ## Before starting the window, keep the newest five crash files (seen files
  ## and dumps without a crash file included; a crash file's dump goes with it).
  ## The newest file is the one written last. A nonempty file that has not been
  ## renamed is a warning, naming its dump when that file holds data and the
  ## crash file does not say it is missing, else quoting that line and removing
  ## the unfinished dump; an empty dump is removed too. The warning stays until its row is visible in
  ## the Messages list and this run returns normally (`finishCrashLog` renames
  ## that file `.seen.crash`). When the newest crash file is empty, the line "The last run
  ## ended without a message" is said as well, and the file removed. A session log does not mark it, and
  ## no name's time is read. Offer this session's crash file to the platform even
  ## if a previous file could not be read. `redirect` returns a cleanup procedure
  ## on success and nil when the platform leaves its error reporting unchanged;
  ## it sets `diagnostics` when Nim's fatal diagnostics now go to the crash file
  ## (`writeDiagnostic` then stays silent).
  drawn = false
  told = ""
  reported = ""
  result = @[]
  let dir = session.parentDir
  try:
    fs.createDir(dir)
    result = previousRun(dir)
  except OSError, IOError:
    discard
  let path = session.changeFileExt("crash")
  var diagnostics = false
  closeCrash = redirect(path, diagnostics)
  if diagnostics:
    crashPath = path

proc finishCrashLog*() =
  ## Restores error reporting. When the Messages list showed this start's warning, renames
  ## the reported file to `.seen.crash`. Removes this run's crash file after a
  ## normal return; when a fault is already under way, the platform's cleanup
  ## ends the process instead and the file stays (`CloseCrash`). Never call
  ## during exception unwinding.
  if drawn and reported.len > 0:
    try:
      fs.moveFile(reported, reported.changeFileExt(".seen.crash"))
    except OSError, IOError:
      discard
  if closeCrash != nil:
    closeCrash()
    closeCrash = nil
  if crashPath.len > 0:
    discard fs.tryRemoveFile(crashPath)
    crashPath = ""
  drawn = false
  told = ""
  reported = ""
