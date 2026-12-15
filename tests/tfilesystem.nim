## The file system seam (`core/fs`) and its test side (`tests/utils/faultyfs`):
## a slow, a hung and a failing path behave as a network drive would, and
## no module of `core` or `remote` calls the file system but through the
## seam, however the call is written (`fileExists(p)`, `fileExists p`,
## `p.fileExists`, `os.fileExists(p)`); the calls the program makes past
## it, all of them on its own folders or on a thread of their own, are
## listed (`PastTheSeam`), so a new one fails until it is placed; and no
## module that runs on the UI thread calls parseSEG's readers of a file's
## map, which the seam cannot see, but those listed (`MapReadsOnUi`) with
## what they read.
##
## Seen to fail: with `fs.walkDir` in `core/watch` written back as the
## `std/os` call, `everyCallGoesThroughTheSeam` names that line; with the
## hook's wait taken out of `fkHang`, `aHungCallWaits` fails. The check of
## the calls as they were (a call with its parenthesis, not after a dot,
## in `core` only) let `p.fileExists`, `os.dirExists(p)` and `fileExists p`
## through (`theScanSeesEveryForm`), and did not see the agent's `headers`
## tool read a trace's headers on the UI thread (`s.file.traceHeaders` in
## `remote/tools`, before it read them on a job). With `textHeader(1)`
## appended to `core/reads/files.nim` and `core/reads/` left off `UiThread`,
## the scan stays quiet; with the folder on the list it names that line
## (reads a file's map on the UI thread); the same with `textHeader(1)` appended
## to `core/flows/base.nim` and `core/flows/` left off. The scan is written by
## hand, not with `std/re` (which needs libpcre at run time); with its look
## back for a qualifier left out, `theScanSeesEveryForm` says "not seen: if
## p.fileExists". With every `flock` failure returned not locked and
## `failure` empty, `aLockTheKernelCannotTakeIsSaid` waited out the wait and
## reported an empty failure ("empty failure"). With `ui/imgui/lookstate.nim`
## off `PastTheSeam`, the scan names its `fileExists` (the theme chosen).
## With `core/flows/plots.nim` off `MapReadsOnUi`, the scan names its `sampleIntervalUs`
## (reads a file's map on the UI thread). A scalar `traceKeys(i)` is the cached lookup and
## passes; `traceKeys([0])` and `traceKeys(0 .. 3)` are named. A `sampleIntervalUs` outside
## `traceDtMs`, and a second one in it, are named. With `sampleIntervalUs` listed in
## `noSuch`, the check says "MapReadsOnUi lists sampleIntervalUs in core/flows/plots.nim in
## noSuch, which no longer calls it". With `traceKeys` listed for `core/flows/base.nim`,
## which does not call it, the check says "MapReadsOnUi lists traceKeys in
## core/flows/base.nim, which no longer calls it". With `discard s.filePtr[].traceKeys([0])`
## in `traceDtMs`, the scan says "core/flows/plots.nim:777: traceKeys (reads a file's map
## on the UI thread)". With `sampleIntervalUs` added in `followPlots`, the scan says
## "core/flows/plots.nim:2462: sampleIntervalUs (reads a file's map on the UI thread)".
## `core/state.nim`'s `editTraces` also calls it (a time shift when the panel has no
## interval): an older fault, allowed by naming that routine. Without that entry the
## scan names `core/state.nim:8651: sampleIntervalUs (reads a file's map on the UI thread)`.
## Assuming an absent lock file is available makes the ENOLCK probe report it can open.
## Tracking creation on ordinary locking reports a new file on the untracked call.
## Reopening an exclusively created lock file leaves the original descriptor open.
## Giving the Windows probe a shared handle makes "the probe accepted a shared reader" fail.
## The pre-install recorder check protects the Windows lock initialization at module load.
## Skipping the POSIX pathname check accepts a lock on a file whose name was replaced.
## Allowing removal after unlock lets the old lock remove the file while another caller holds it.
## Opening the lock file without `O_CLOEXEC` lets a program started by the killed one keep
## its lock: `aKilledProgramLetsItsLockGo` says "a killed program's lock was still held".

import std/[monotimes, os, sequtils, strutils, times]
import viewSEG/core/[filejobs, filekinds, threads]
import utils/[faultyfs, waiting]
when defined(linux):
  import std/[osproc, posix]
  import utils/flockfail

when defined(windows):
  import std/winlean

  proc getShortPathNameW(long, short: WideCString; size: int32): int32 {.
    importc: "GetShortPathNameW", dynlib: "kernel32", stdcall.}

type
  MapAllowance = tuple
    file, name, shape, routine, why: string
  MapHit = tuple
    line: int
    name, shape, routine: string

const
  FsCalls = ["fileExists", "dirExists", "getFileInfo", "getFileSize",
    "getLastModificationTime", "setLastModificationTime", "walkDir", "walkFiles", "walkDirRec",
    "walkPattern", "readFile", "writeFile", "readLines", "createDir", "existsOrCreateDir",
    "removeFile", "tryRemoveFile", "moveFile", "copyFile", "removeDir", "copyDir", "moveDir",
    "readBuffer", "expandFilename", "expandSymlink", "symlinkExists", "sameFile",
    "getFilePermissions", "setFilePermissions", "getCreationTime", "getLastAccessTime",
    "fileNewer", "createSymlink", "newFileStream", "openFileStream", "existsFile", "existsDir"]
    ## the std/os (and streams) calls that touch the file system
  MapReaders = ["traceHeaders", "traceKeys", "traceKeysInto", "readTraces", "readTracesInto",
    "newPrefetcher", "textHeader", "binaryHeader", "copyBytes", "openSeismic",
    "saveIndex", "crsText", "startTimeMsInto", "maxSamples", "seg2Trace", "sampleIntervalUs"]
    ## parseSEG's calls that can read a seismic file's map (or the file). A
    ## scalar `traceKeys` is the cached keys, not that read; the bulk form and
    ## `sampleIntervalUs` are. A page a drive does not deliver holds the thread
    ## that touches it
  MapReadsOnUi: array[3, MapAllowance] = [
    ("core/flows/plots.nim", "traceKeys", "scalar", "",
      "one index: the cached keys, not a read of the map"),
    ("core/flows/plots.nim", "sampleIntervalUs", "", "traceDtMs",
      "the interval when the cached one is missing: an older fault of stateplots.nim, " &
      "its own to-do"),
    ("core/state.nim", "sampleIntervalUs", "", "editTraces",
      "a time shift's interval when the panel has none: an older fault, its own to-do")]
    ## every map read a UI-thread module is allowed to make. A `traceKeys` entry names the
    ## call shape (`scalar`: one index). An inherited `sampleIntervalUs` names the routine
    ## it sits in. A stale entry (a shape or a routine the file no longer has) fails.
  PastTheSeam = [
    ("remote/server.nim", "dirExists createDir setFilePermissions",
      "the agents' socket folder, on the thread that makes the socket"),
    ("remote/client.nim", "writeFile", "`--mcp-call --png`: a process of its own, no window"),
    ("view/theme.nim", "dirExists walkDir getFileInfo readBuffer open",
      "theme files (64 KiB at most): at start, and when chosen and changed since; a database " &
      "file is refused first (`fs.refuseDbFile`)"),
    ("ui/imgui/app.nim", "fileExists", "the theme named at start: a path given with `.toml`"),
    ("ui/imgui/lookstate.nim", "fileExists", "the theme chosen"),
    ("ui/imgui/startup.nim", "createDir writeFile",
      "the start-up failure's log, before any window"),
    ("ui/imgui/fonts.nim", "fileExists readFile", "the bundled fonts, at start"),
    ("platform/paths.nim", "dirExists writeFile removeFile createDir",
      "the program's own folders, probed at start"),
    ("platform/diskspace.nim", "dirExists",
      "free space of the drive a folder is on; a missing folder is walked to its parent"),
    ("platform/winres.nim", "writeFile", "at compile time"),
    ("core/versions.nim", "fileExists", "the libraries' nimble files, at compile time"),
    ("platform/trayhost.nim", "getFileInfo",
      "the session bus's socket in $XDG_RUNTIME_DIR, a local in-memory folder"),
    ("core/store/db.nim", "expandFilename fileExists getFileInfo readBuffer readFile " &
      "symlinkExists tryRemoveFile open",
      "the database layer looks at its own files by stat; it opens the header of a lone " &
      "journal and of a main database file (a copy not open here) and reserves a backup " &
      "name itself, which `fs` would refuse"),
    ]
    ## every call past the seam the program makes, and why it may: each on
    ## the program's own folders, or on a thread of its own
  UiThread = ["core/state.nim", "core/appstate.nim", "core/app/", "core/reads/",
    "core/flows/", "remote/", "view/", "ui/"]
    ## modules (or folders) whose code runs on the UI thread; `core/reads/` and
    ## `core/flows/` are folders, so a module added there is scanned

func code(line: string): string =
  ## `line` without its comment and its string literals.
  var inString = false
  for i, c in line:
    if c == '"' and (i == 0 or line[i - 1] != '\\'): inString = not inString
    elif not inString:
      if c == '#': break
      result.add c

func callsIn(text: string; names: openArray[string]): seq[tuple[line: int; name: string]] =
  ## Each use of a call of `names` in Nim source `text`, however it is
  ## written: a call, a command, a method call, module-qualified; never one
  ## through the seam (`fs.`), nor a declaration of a proc of that name.
  ## A use is the whole word, after an optional `qualifier .` (a word, then
  ## a dot, spaces around it) and before an optional export `*`; one use is
  ## never the qualifier of the next.
  for i, raw in toSeq(text.splitLines).pairs:
    let line = code(raw)
    if line.strip.len == 0: continue
    var at = 0 # where the next use may begin
    var w = 0
    while w < line.len:
      if line[w] notin IdentStartChars or (w > 0 and line[w - 1] in IdentChars):
        inc w
        continue
      var e = w
      while e < line.len and line[e] in IdentChars: inc e
      let name = line[w ..< e]
      if name notin names:
        w = e
        continue
      var a = w # where the use begins: its qualifier, if any
      var qualifier = ""
      var q = w - 1
      while q >= at and line[q] in Whitespace: dec q
      if q >= at and line[q] == '.':
        var s = q - 1
        while s >= at and line[s] in Whitespace: dec s
        let last = s
        while s >= at and line[s] in IdentChars: dec s
        inc s
        if s <= last and line[s] in IdentStartChars and (s == 0 or line[s - 1] notin IdentChars):
          a = s
          qualifier = line[s .. last] & "."
      let exported = e < line.len and line[e] == '*'
      let b = if exported: e else: e - 1 # where the use ends
      at = b + 1
      w = at
      if qualifier == "fs.": continue # through the seam
      if exported or line[0 ..< a].strip.endsWith("proc") or
          line[0 ..< a].strip.endsWith("func") or line[0 ..< a].strip.endsWith("iterator"):
        continue # its declaration
      let after = line[b + 1 .. ^1]
      let called = qualifier.len > 0 or after.startsWith("(") or
        (after.startsWith(" ") and after.strip.len > 0 and after.strip[0] notin {'=', ':', ',', ')', ']'})
      if called: result.add (i + 1, name)

func indentOf(line: string): int =
  result = 0
  for c in line:
    if c == ' ': inc result
    else: break

func routineWord(line: string): string =
  ## The name when `line` (comments already stripped) is a routine header.
  result = ""
  var i = 0
  while i < line.len and line[i] in Whitespace: inc i
  var e = i
  while e < line.len and line[e] in IdentChars: inc e
  if e > i and line[i ..< e] in ["proc", "func", "method", "iterator", "template", "converter"]:
    i = e
    while i < line.len and line[i] in Whitespace: inc i
    e = i
    while e < line.len and line[e] in IdentChars: inc e
    if e > i and line[i] in IdentStartChars:
      result = line[i ..< e]

func enclosingRoutine(text: string; lineNo: int): string =
  ## The routine whose body holds 1-based `lineNo`, or "" at module level.
  result = ""
  var names: seq[string] = @[]
  var indents: seq[int] = @[]
  var number = 0
  for raw in text.splitLines:
    inc number
    if number > lineNo: break
    let stripped = code(raw).strip
    if stripped.len > 0:
      let ind = indentOf(raw)
      while indents.len > 0 and ind <= indents[^1]:
        discard indents.pop()
        discard names.pop()
      let name = routineWord(stripped)
      if name.len > 0:
        names.add name
        indents.add ind
  if names.len > 0: result = names[^1]

func shapeOf(line, name: string): string =
  ## "bulk" when `name`'s argument is an array (`[0]`) or a slice (`0 .. 3`);
  ## "scalar" when it is one value on this line; "" when the argument is not here.
  result = ""
  var at = 0
  var found = false
  while at < line.len and not found:
    let w = line.find(name, at)
    if w < 0:
      found = true
    else:
      let before = w == 0 or line[w - 1] notin IdentChars
      let after = w + name.len
      let afterOk = after >= line.len or line[after] notin IdentChars
      if before and afterOk:
        found = true
        var i = after
        while i < line.len and line[i] in Whitespace: inc i
        if i < line.len and line[i] == '(':
          inc i
          while i < line.len and line[i] in Whitespace: inc i
          if i < line.len and line[i] == '[':
            result = "bulk"
          elif i < line.len:
            var depth = 1
            var bulk = false
            while i < line.len and depth > 0 and not bulk:
              if line[i] == '(': inc depth
              elif line[i] == ')': dec depth
              elif line[i] == '[': inc depth
              elif line[i] == ']': dec depth
              elif depth == 1 and i + 1 < line.len and line[i] == '.' and line[i + 1] == '.':
                bulk = true
              if depth > 0: inc i
            if bulk: result = "bulk"
            elif depth == 0: result = "scalar"
      else:
        at = w + 1

func mapHits(text: string): seq[MapHit] =
  ## Each map-reader call of `text`, with its argument shape and its routine.
  result = @[]
  let lines = text.splitLines
  for (line, name) in callsIn(text, MapReaders):
    let raw = if line >= 1 and line <= lines.len: code(lines[line - 1]) else: ""
    result.add (line, name, shapeOf(raw, name), enclosingRoutine(text, line))

func allowanceMiss(a: MapAllowance): string =
  ## What a stale `MapReadsOnUi` entry says.
  result = "MapReadsOnUi lists " & a.name & " in " & a.file &
    (if a.shape.len > 0: " (" & a.shape & ")" else: "") &
    (if a.routine.len > 0: " in " & a.routine else: "") &
    ", which no longer calls it"

func mapReadProblems(rel, text: string; allowed: openArray[MapAllowance]): seq[string] =
  ## Map reads of UI-thread module `rel` that `allowed` does not cover, and entries of
  ## `allowed` for `rel` that `text` no longer has. A shape entry covers that shape only.
  ## A routine entry covers the one call in that routine: a second call is a map read.
  result = @[]
  let hits = mapHits(text)
  var taken = newSeq[bool](hits.len)
  for a in allowed:
    if a.file == rel:
      var match: seq[int] = @[]
      for i, h in hits:
        let shapeOk = a.shape.len == 0 or a.shape == h.shape
        let routineOk = a.routine.len == 0 or a.routine == h.routine
        if h.name == a.name and shapeOk and routineOk:
          match.add i
      if a.routine.len > 0 and match.len > 1:
        for i in match:
          result.add rel & ":" & $hits[i].line & ": " & hits[i].name &
            " (reads a file's map on the UI thread)"
          taken[i] = true
      elif match.len > 0:
        for i in match:
          taken[i] = true
      else:
        result.add allowanceMiss(a)
  for i, h in hits:
    if not taken[i]:
      result.add rel & ":" & $h.line & ": " & h.name &
        " (reads a file's map on the UI thread)"

proc stdOpens(text: string): seq[tuple[line: int; name: string]] =
  ## Each std call that opens a file by name, written as a call on one line: `open(f, path)`,
  ## `system.open(f, path, mode)`, `posix.open(path, flags)`, `memfiles.open(path)` and the
  ## `lines(path)` iterator (also `syncio.lines`), named "open" and "lines". The seam's own
  ## `fs.open` and a writer's `w.open "tag"` are not these. Not seen: the method form
  ## `f.open(path)`, command syntax (`open f, path`), a one-argument `open(x)` that returns a
  ## File, and calls split over lines.
  for i, raw in toSeq(text.splitLines).pairs:
    let line = code(raw)
    for (word, qualifiers, wanted) in [("open", ["", "system.", "syncio.", "posix."], 2),
        ("open", ["memfiles.", "memfiles.", "memfiles.", "memfiles."], 1),
        ("lines", ["", "syncio.", "io.", "system."], 1)]:
      var at = line.find(word & "(")
      while at >= 0:
        var q = at
        while q > 0 and line[q - 1] in IdentChars + {'.'}: dec q
        let qualifier = line[q ..< at]
        let args = line[at + word.len + 1 .. ^1]
        let close = args.find(')')
        let first = if close >= 0: args[0 ..< close] else: args
        let count = if first.strip.len == 0: 0 else: first.count(',') + 1
        let declared = line[0 ..< q].strip.endsWith("proc") or
          line[0 ..< q].strip.endsWith("iterator")
        if qualifier in qualifiers and count >= wanted and not declared:
          result.add (i + 1, word)
        at = line.find(word & "(", at + 1)

proc main*() =

  doAssert uiCalls().len == 0, "the recorder is empty before install"
  install()
  let dir = getTempDir() / "viewSEG-tfilesystem-" & $getCurrentProcessId()
  createDir(dir)
  writeFile(dir / "a.txt", "hello")
  let far = dir / "far"
  createDir(far)
  writeFile(far / "b.txt", "far away")

  block aSlowCallMovesTheClockOn:
    fault(far, fkSlow, delay = initDuration(seconds = 3))
    let t0 = fs.now()
    doAssert fs.fileExists(far / "b.txt")
    doAssert fs.now() - t0 >= initDuration(seconds = 3), "a slow stat moves fs.now on"
    doAssert fs.fileExists(dir / "a.txt"), "another path is not slow"
    release(far)

  block anExclusiveCreateMakesOnlyANewFile:
    ## Seen to fail: with `createExclusive` missing, this does not compile;
    ## with it opening an existing file, `a.txt` is no longer "hello".
    doAssert not fs.createExclusive(dir / "a.txt"), "an existing file is refused"
    doAssert fs.readFile(dir / "a.txt") == "hello"
    doAssert fs.createExclusive(dir / "new.txt")
    doAssert fs.readFile(dir / "new.txt") == ""
    fault(dir / "nope.txt", fkFail)
    doAssertRaises OSError: discard fs.createExclusive(dir / "nope.txt")
    doAssert not fs.fileExists(dir / "nope.txt")
    release(dir / "nope.txt")

  block aMoveDoesNotReplace:
    ## Seen to fail: with `moveNoReplace` missing, this does not compile;
    ## with it replacing, `there.txt` is no longer "kept".
    writeFile(dir / "from.txt", "moved")
    writeFile(dir / "there.txt", "kept")
    doAssert not fs.moveNoReplace(dir / "from.txt", dir / "there.txt"),
      "an existing file is not replaced"
    doAssert readFile(dir / "from.txt") == "moved"
    doAssert readFile(dir / "there.txt") == "kept"
    doAssert fs.moveNoReplace(dir / "from.txt", dir / "gone.txt")
    doAssert not fileExists(dir / "from.txt")
    doAssert readFile(dir / "gone.txt") == "moved"
    resetCounts()
    writeFile(dir / "from.txt", "again")
    doAssert fs.moveNoReplace(dir / "from.txt", dir / "seen.txt")
    doAssert calls(foWrite, dir / "seen.txt") >= 1, "the test double did not see the move"
    fault(dir / "bad-move.txt", fkFail)
    writeFile(dir / "from.txt", "stays")
    doAssertRaises OSError: discard fs.moveNoReplace(dir / "from.txt", dir / "bad-move.txt")
    doAssert readFile(dir / "from.txt") == "stays"
    doAssert not fileExists(dir / "bad-move.txt")
    release(dir / "bad-move.txt")

  block aFailingCallFails:
    fault(far, fkFail)
    doAssert not fs.fileExists(far / "b.txt"), "a failing drive: no such file"
    doAssert not fs.dirExists(far)
    doAssertRaises OSError: discard fs.getFileInfo(far / "b.txt")
    doAssertRaises IOError: discard fs.readFile(far / "b.txt")
    doAssert sniff(far / "b.txt") == fkUnknown
    doAssert fs.readFile(dir / "a.txt") == "hello"
    release(far)
    doAssert fs.readFile(far / "b.txt") == "far away", "the drive is back"

  block aHungCallWaits:
    fault(far, fkHang, {foStat})
    var t: Thread[string]
    proc look(path: string) {.thread.} =
      markWorkerThread()
      doAssert fs.fileExists(path)
    createThread(t, look, far / "b.txt")
    doAssert waitUntil(hung() == 1), "the stat hangs"
    sleep 20
    doAssert hung() == 1, "and stays hung"
    release(far)
    joinThread(t)
    doAssert hung() == 0

  block uiCallsAreKept:
    markUiThread()
    discard fs.fileExists(dir / "a.txt")
    doAssert uiCalls().len == 1 and "a.txt" in uiCalls()[0]
    markWorkerThread()

  block theScanSeesEveryForm:
    for form in ["if fileExists(p): discard", "if p.fileExists: discard", "discard os.dirExists(p)",
        "discard fileExists p", "for k, f in walkDir(d): discard", "let h = s.file.traceHeaders(i)",
        "let s = newFileStream(p)", "discard f.sampleIntervalUs(i)", "discard f.traceKeys([0])"]:
      doAssert callsIn(form, @FsCalls & @MapReaders).len == 1, "not seen: " & form
    for fine in ["if fs.fileExists(p): discard", "## fileExists(p) in a doc comment",
        "proc fileExists*(_: FileSystem; path: string): bool =", "say \"fileExists(p)\"",
        "for k, f in fs.walkDir(d): discard", "let exists = fileExists"]:
      doAssert callsIn(fine, @FsCalls & @MapReaders).len == 0, "seen: " & fine

  block aCachedLookupPasses:
    let text = "proc added() =\n  discard f.traceKeys(i)\n"
    let problems = mapReadProblems("core/flows/plots.nim", text, MapReadsOnUi)
    doAssert not problems.anyIt(it.startsWith("core/flows/plots.nim:") and "traceKeys" in it),
      "a scalar traceKeys was refused: " & problems.join("; ")

  block aBulkKeyReadIsRefused:
    for form in ["discard f.traceKeys([0])", "discard f.traceKeys(0 .. 3)",
        "discard f.traceKeys(0..<n)"]:
      let problems = mapReadProblems("core/flows/plots.nim", "proc added() =\n  " & form & "\n",
        MapReadsOnUi)
      doAssert problems.anyIt(it.startsWith("core/flows/plots.nim:") and "traceKeys" in it),
        "a bulk traceKeys was allowed: " & form

  block anotherIntervalReadIsRefused:
    let text = "proc added() =\n  discard f.sampleIntervalUs(0)\n"
    let problems = mapReadProblems("core/flows/plots.nim", text, MapReadsOnUi)
    doAssert problems.anyIt(it.startsWith("core/flows/plots.nim:") and "sampleIntervalUs" in it),
      "a new sampleIntervalUs was allowed"

  block aSecondIntervalReadInTheSameRoutineIsRefused:
    let text = "proc traceDtMs() =\n  discard f.sampleIntervalUs(0)\n" &
      "  discard f.sampleIntervalUs(1)\n"
    let problems = mapReadProblems("core/flows/plots.nim", text, MapReadsOnUi)
    doAssert problems.anyIt(it.startsWith("core/flows/plots.nim:") and "sampleIntervalUs" in it),
      "a second sampleIntervalUs in traceDtMs was allowed"

  block aStaleMapAllowanceIsNamed:
    let text = "proc traceDtMs() =\n  discard f.sampleIntervalUs(0)\n  discard f.traceKeys(i)\n"
    var allowed: seq[MapAllowance] = @[]
    for a in MapReadsOnUi: allowed.add a
    allowed.add ("core/flows/plots.nim", "sampleIntervalUs", "", "noSuch", "not there")
    let problems = mapReadProblems("core/flows/plots.nim", text, allowed)
    doAssert problems.anyIt("noSuch" in it), "a stale entry was not named: " & problems.join("; ")

  block theInheritedIntervalReadIsInTraceDtMs:
    let root = currentSourcePath().parentDir.parentDir / "src/viewSEG"
    var found = 0
    for h in mapHits(readFile(root / "core/flows/plots.nim")):
      if h.name == "sampleIntervalUs":
        inc found
        doAssert h.routine == "traceDtMs", "sampleIntervalUs is in " & h.routine
      elif h.name == "traceKeys":
        doAssert h.shape == "scalar", "plots.nim:" & $h.line & " is a " & h.shape & " traceKeys"
    doAssert found == 1, "expected one sampleIntervalUs in plots.nim, found " & $found
    found = 0
    for h in mapHits(readFile(root / "core/state.nim")):
      if h.name == "sampleIntervalUs":
        inc found
        doAssert h.routine == "editTraces", "sampleIntervalUs is in " & h.routine
    doAssert found == 1, "expected one sampleIntervalUs in state.nim, found " & $found

  block everyCallGoesThroughTheSeam:
    let src = currentSourcePath().parentDir.parentDir / "src/viewSEG"
    var found: seq[string]
    var used: seq[string]
    var uiSeen: seq[string] = @[]
    for path in walkDirRec(src):
      if not path.endsWith(".nim"): continue
      # the same on Windows
      let rel = path.relativePath(src).replace('\\', '/')
      if rel == "core/filesystem.nim": continue
      var allowed: seq[string]
      for (file, calls, why) in PastTheSeam:
        if rel == file: allowed = calls.splitWhitespace
      for (line, name) in callsIn(readFile(path), FsCalls) & stdOpens(readFile(path)):
        if name in allowed: used.add rel & " " & name
        elif rel.startsWith("core/") or rel.startsWith("remote/"):
          found.add rel & ":" & $line & ": " & name & " (call it through `fs`)"
        else:
          found.add rel & ":" & $line & ": " & name & " (past the seam: list it in PastTheSeam)"
      if UiThread.anyIt(rel.startsWith(it)):
        uiSeen.add rel
        for problem in mapReadProblems(rel, readFile(path), MapReadsOnUi):
          found.add problem
    doAssert found.len == 0, "file-system calls past the seam:\n" & found.join("\n")
    for (file, calls, why) in PastTheSeam:
      for c in calls.splitWhitespace:
        doAssert file & " " & c in used, "PastTheSeam lists " & c & " in " & file &
          ", which no longer calls it"
    for a in MapReadsOnUi:
      if a.file notin uiSeen:
        found.add allowanceMiss(a)
    doAssert found.len == 0, "a map-read allowance names a file that is not scanned:\n" &
      found.join("\n")

  when defined(windows):
    block oneFolderManySpellings:
      # a folder reached by its 8.3 short name or in other letter case is the folder the
      # seam names by its long name (a project's key is made from that text)
      let long = "viewSEG-tfilesystem-a-long-folder-name-" & $getCurrentProcessId()
      let target = dir / long
      createDir(target)
      let want = fs.expandFilename(target)
      doAssert fs.expandFilename(target.toUpperAscii).toLowerAscii == want.toLowerAscii
      var buf = newWideCString(1024)
      let got = getShortPathNameW(newWideCString(target), buf, 1024)
      doAssert got > 0 and got < 1024
      let short = $buf
      doAssert fs.expandFilename(short) == want, short & " is not " & want
      removeDir(target)

  when defined(linux):
    block aLockTheKernelCannotTakeIsSaid:
      # open succeeds, flock returns ENOLCK: not held, so the OS error is said
      # and the wait is not used up. The descriptor is closed.
      let path = dir / "nolock.txt"
      let trackedPath = dir / "nolock-tracked.txt"
      let probePath = dir / "nolock-probe.txt"
      let note = dir / "nolock.note"
      let pid = fork()
      if pid == 0:
        var code = 9
        try:
          flockFailsEnolck()
          proc fds(): int =
            for _, p in walkDir("/proc/self/fd"):
              discard p
              inc result
          let before = fds()
          let probe = fs.probeLockFile(probePath)
          let t0 = getMonoTime()
          let lock = fs.lockFile(path, initDuration(milliseconds = 1500))
          let tracked = fs.lockFile(trackedPath, initDuration(), trackCreation = true)
          let ms = (getMonoTime() - t0).inMilliseconds
          let after = fds()
          writeFile(note, lock.failure & "\n" & $ms)
          if probe.available or probe.failure != osErrorMsg(OSErrorCode(ENOLCK)): code = 6
          elif lock.locked: code = 1
          elif lock.failure.len == 0: code = 2
          elif lock.failure != osErrorMsg(OSErrorCode(ENOLCK)): code = 3
          elif lock.created or tracked.locked or not tracked.created or
              tracked.failure != lock.failure: code = 7
          elif ms >= 400: code = 4
          elif after != before: code = 5
          else: code = 0
        except CatchableError as e:
          try: writeFile(note, e.msg)
          except CatchableError: discard
          code = 9
        exitnow(cint(code))
      var status: cint
      doAssert waitpid(pid, status, 0) == pid
      let detail = if fileExists(note): readFile(note) else: ""
      doAssert WIFEXITED(status) and WEXITSTATUS(status) == 0,
        "a flock the kernel cannot take was not said (1 locked, 2 empty failure, " &
        "3 other text, 4 waited, 5 fd left open, 6 probe missed ENOLCK, " &
        "7 lock creation was not tracked correctly, 9 raised): " &
        $WEXITSTATUS(status) &
        " " & detail
      doAssert fileExists(path), "the open did not make the file"
      var ours = fs.lockFile(path, initDuration())
      doAssert ours.locked, "the failed lock left the file held: " & ours.failure
      fs.unlock(ours)

    block aKilledProgramLetsItsLockGo:
      # A program that takes a project's lock, starts another program (a new start of
      # itself, D368) and is then killed leaves no lock: the next program takes it at once.
      let path = dir / "killed.lock"
      let note = dir / "killed.note"
      let pid = fork()
      if pid == 0:
        var code = 0
        try:
          let lock = fs.lockFile(path, initDuration())
          if lock.locked:
            let started = startProcess("sleep", args = ["30"], options = {poUsePath})
            writeFile(note, $started.processID)
            while true: sleep 1000
          else:
            writeFile(note, "not locked: " & lock.failure)
            code = 1
        except CatchableError as e:
          try: writeFile(note, e.msg)
          except CatchableError: discard
          code = 9
        exitnow(cint(code))
      var started = 0
      try:
        doAssert waitUntil(fileExists(note) and readFile(note).len > 0), "the child said nothing"
        let said = readFile(note)
        doAssert said.allCharsInSet(Digits), "the child did not lock: " & said
        started = parseInt(said)
        var held = fs.lockFile(path, initDuration())
        doAssert not held.locked and held.failure.len == 0,
          "the child's lock was not held: " & held.failure
      finally:
        discard kill(pid, SIGKILL)
        var status: cint
        doAssert waitpid(pid, status, 0) == pid
      try:
        var after = fs.lockFile(path, initDuration())
        doAssert after.locked, "a killed program's lock was still held: " & after.failure
        fs.unlock(after)
      finally:
        if started > 0: discard kill(Pid(started), SIGKILL)

  when not defined(windows):
    block aLockOnAReplacedNameIsRefused:
      let path = dir / "changed.lock"
      fault(path, fkHang, {foStat})
      defer: release(path)
      proc take(path: string) {.thread.} =
        markWorkerThread()
        var attempt = fs.lockFile(path, initDuration())
        defer: fs.unlock(attempt)
        doAssert not attempt.locked and attempt.failure.len > 0,
          "accepted a lock on a file whose name was replaced"
      var t: Thread[string]
      createThread(t, take, path)
      doAssert waitUntil(hung() == 1), "the lock did not check its pathname"
      moveFile(path, path & ".old")
      writeFile(path, "replacement")
      release(path)
      joinThread(t)
      var current = fs.lockFile(path, initDuration())
      defer: fs.unlock(current)
      doAssert current.locked and readFile(path) == "replacement"

    block anUnlockedFileCannotBeRemoved:
      let path = dir / "unlocked.lock"
      var old = fs.lockFile(path, initDuration(), trackCreation = true)
      doAssert old.locked and old.created
      fs.unlock(old)
      var current = fs.lockFile(path, initDuration())
      defer: fs.unlock(current)
      doAssert current.locked
      doAssert not fs.tryRemoveCreatedLock(path, old) and fileExists(path),
        "an old lock removed the file while another caller held it"

  when defined(windows):
    block aSharedReaderPreventsAnExclusiveLock:
      let path = dir / "shared.lock"
      writeFile(path, "")
      let reader = createFileW(newWideCString(path), GENERIC_READ, FILE_SHARE_READ or
        FILE_SHARE_WRITE, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0)
      doAssert reader != INVALID_HANDLE_VALUE, "could not open the shared reader"
      defer: discard closeHandle(reader)
      let probe = fs.probeLockFile(path)
      var startup = fs.lockFile(path, initDuration())
      defer: fs.unlock(startup)
      doAssert not startup.locked, "startup took an exclusive handle while a reader held the file"
      doAssert not probe.available and probe.failure.len == 0, "the probe accepted a shared reader"

  removeDir(dir)
  echo "tfilesystem: ok"

when isMainModule:
  main()
