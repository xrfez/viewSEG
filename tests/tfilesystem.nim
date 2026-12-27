## The file system seam (`core/fs`) and its test side (`tests/utils/faultyfs`):
## a slow, a hung and a failing path behave as a network drive would, and
## no module of `core` or `remote` calls the file system but through the
## seam, however the call is written (`fileExists(p)`, `fileExists p`,
## `p.fileExists`, `os.fileExists(p)`); the calls the program makes past
## it, all of them on its own folders or on a thread of their own, are
## listed (`PastTheSeam`), so a new one fails until it is placed; and no
## module that runs on the UI thread calls parseSEG's readers of a file's
## map, which the seam cannot see. `MapReadsOnUi` lists allowed call lines by file,
## with one entry per call. Removing the old interval allowances exposed
## sampleIntervalUs in both the plot request and the time shift.
## Without refusing a linked destination folder, taking a database deleted the working
## database at the link target.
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
## p.fileExists". Removing `traceHeaderRows` from the scan missed
## `s.file.traceHeaderRows(i)`. With every `flock` failure returned not locked and
## `failure` empty, `aLockTheKernelCannotTakeIsSaid` waited out the wait and
## reported an empty failure ("empty failure"). With `ui/imgui/lookstate.nim`
## off `PastTheSeam`, the scan names its `fileExists` (the theme chosen).
## With the shape allowance restored, `newMapReadIsRefused` says "a new traceKeys
## was allowed". Ignoring the exact line makes `aChangedMapReadIsRefused` say
## "a changed map-reader line was allowed". Letting an entry cover several calls makes
## `aCopiedMapReadIsRefused` say "a second copy of a listed line was allowed".
## Dropping the file match makes `aMapAllowanceIsLocalToItsFile` say
## "an allowance was applied in another file". Skipping Nim's identifier normalization
## or backtick-quoted calls makes `newMapReadIsRefused` say "a new traceKeys was allowed".
## Omitting the stale-entry diagnostic makes `aStaleMapAllowanceIsNamed` say
## "a stale entry was not named". The scan names a new call with "traceKeys
## (reads a file's map on the UI thread)" or "sampleIntervalUs (reads a file's map
## on the UI thread)". With exact spelling or parentheses required for the
## new key reads, `aKeyReadIsRefused` missed read_trace_keys or prepareKeys.
## For a missing line it says "MapReadsOnUi lists <line> in <file>,
## which no longer calls it".
## Assuming an absent lock file is available makes the ENOLCK probe report it can open.
## Tracking creation on ordinary locking reports a new file on the untracked call.
## Reopening an exclusively created lock file leaves the original descriptor open.
## Giving the Windows probe a shared handle makes "the probe accepted a shared reader" fail.
## The pre-install recorder check protects the Windows lock initialization at module load.
## Skipping the POSIX pathname check accepts a lock on a file whose name was replaced.
## Allowing removal after unlock lets the old lock remove the file while another caller holds it.
## Opening the lock file without `O_CLOEXEC` lets a program started by the killed one keep
## its lock: `aKilledProgramLetsItsLockGo` says "a killed program's lock was still held".

import std/[assertions, monotimes, os, sequtils, strutils, times]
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
  MapAllowance = object
    file, line, why: string

const
  FsCalls = ["fileExists", "dirExists", "getFileInfo", "getFileSize",
    "getLastModificationTime", "setLastModificationTime", "walkDir", "walkFiles", "walkDirRec",
    "walkPattern", "readFile", "writeFile", "readLines", "createDir", "existsOrCreateDir",
    "removeFile", "tryRemoveFile", "moveFile", "copyFile", "removeDir", "copyDir", "moveDir",
    "readBuffer", "expandFilename", "expandSymlink", "symlinkExists", "sameFile",
    "getFilePermissions", "setFilePermissions", "getCreationTime", "getLastAccessTime",
    "fileNewer", "createSymlink", "newFileStream", "openFileStream", "existsFile", "existsDir"]
    ## the std/os (and streams) calls that touch the file system
  MapReaders = ["traceHeaders", "traceHeaderRows", "traceKeys", "traceKeysInto", "readTraces",
    "readTracesInto",
    "newPrefetcher", "textHeader", "binaryHeader", "copyBytes", "openSeismic", "openSeismicFile",
    "saveIndex", "crsText", "startTimeMsInto", "maxSamples", "seg2Trace", "sampleIntervalUs",
    "headerKeysInto", "ensureKeys", "readTraceKeys", "readHeaderKeys", "prepareKeys"]
    ## parseSEG's calls that can read a seismic file's map (or the file), and the
    ## forms of them in `core/headers` (`traceHeaderRows`) and `core/unknownstart` (the
    ## last three). A
    ## scalar `traceKeys` is the cached keys, not that read; the bulk form and
    ## `sampleIntervalUs` are. A page a drive does not deliver holds the thread
    ## that touches it
  PlotsFlow = "core/flows/plots.nim"
  CachedTraceKeys = "one index: reads cached trace keys"
  MapReadsOnUi = [
    MapAllowance(file: PlotsFlow,
      line: "if t in 0 ..< f[].len and t notin killed and f[].traceKeys(t).status != tsDead:",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "if s.filePtr[].traceKeys(t).traceCode == VibReferenceCode: return aux",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "s.filePtr[].traceKeys(local).traceCode == VibReferenceCode: result = n",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "result.add(if t in 0 ..< s.filePtr[].len: " &
        "s.filePtr[].traceKeys(t).traceCode else: 0'i16)",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "codes.add state.sessions[i].filePtr[].traceKeys(local).traceCode",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "for t in 0 ..< min(5, s.filePtr[].len): codes.add s.filePtr[].traceKeys(t).traceCode",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "codes.add(if t in 0 ..< s.filePtr[].len: " &
        "s.filePtr[].traceKeys(t).traceCode else: 0'i16)",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "let c = s.filePtr[].traceKeys(t).traceCode",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "if s.filePtr[].traceKeys(t).traceCode in [VibReferenceCode, VibSetAMassCode,",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "case s.filePtr[].traceKeys(t).traceCode",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "let keys = state.sessions[i].filePtr[].traceKeys(local)",
      why: CachedTraceKeys),
    MapAllowance(file: PlotsFlow,
      line: "if f[].traceKeys(t).traceCode == SweepTraceCode: return t",
      why: CachedTraceKeys)]
    # Each entry covers one call on the exact stripped line. A missing line fails.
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
    ("ui/imgui/asserts.nim", "open",
      "a failed Dear ImGui check, appended to the session log and flushed at once, so a death " &
      "right after it leaves the line"),
    ("ui/imgui/fonts.nim", "fileExists readFile", "the bundled fonts, at start"),
    ("platform/paths.nim", "dirExists writeFile removeFile createDir",
      "the program's own folders, probed at start"),
    ("platform/diskspace.nim", "dirExists",
      "free space of the drive a folder is on; a missing folder is walked to its parent"),
    ("platform/winres.nim", "writeFile", "at compile time"),
    ("platform/crashfile.nim", "writeFile",
      "Win32 WriteFile on the crash file's own handle, only as the program dies"),
    ("platform/faultline.nim", "writeFile",
      "Win32 WriteFile of a fault's line to the handle opened at start, only as the program dies"),
    ("core/versions.nim", "fileExists", "the libraries' nimble files, at compile time"),
    ("platform/trayhost.nim", "getFileInfo",
      "the session bus's socket in $XDG_RUNTIME_DIR, a local in-memory folder"),
    ("view/filetable.nim", "getFileInfo",
      "the system time zone's identity, once before drawing Files rows"),
    ("core/store/db.nim", "expandFilename fileExists getFileInfo readBuffer readFile " &
      "symlinkExists tryRemoveFile open",
      "the database layer looks at its own files by stat; it opens the header of a lone " &
      "journal and of a main database file (a copy not open here) and reserves a backup " &
      "name itself, which `fs` would refuse"),
    ]
    ## every call past the seam the program makes, and why it may: each on
    ## the program's own folders, or on a thread of its own
  UiThread = ["core/state.nim", "core/appstate.nim", "core/outputdocs.nim",
    "core/outputtextdocs.nim", "core/outputbinarydocs.nim", "core/app/",
    "core/reads/",
    "core/flows/", "remote/", "view/", "ui/"]
    ## modules (or folders) whose code runs on the UI thread; `core/reads/` and
    ## `core/flows/` are folders. The scan includes the trace edits read.

func code(line: string): string =
  ## `line` without its comment and its string literals.
  var inString = false
  for i, c in line:
    if c == '"' and (i == 0 or line[i - 1] != '\\'): inString = not inString
    elif not inString:
      if c == '#': break
      result.add c

func callsIn(text: string; names: openArray[string]; mapScan = false):
    seq[tuple[line: int; name: string]] =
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
      let word = line[w ..< e]
      let name = if mapScan:
                   # Nim preserves the first letter when comparing identifier spellings.
                   case word[0] & word[1 .. ^1].normalize()
                   of "tracekeys": "traceKeys"
                   of "sampleintervalus": "sampleIntervalUs"
                   of "tracekeysinto": "traceKeysInto"
                   of "headerkeysinto": "headerKeysInto"
                   of "ensurekeys": "ensureKeys"
                   of "readtracekeys": "readTraceKeys"
                   of "readheaderkeys": "readHeaderKeys"
                   of "preparekeys": "prepareKeys"
                   else: word
                 else: word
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
        (after.startsWith(" ") and after.strip.len > 0 and
          after.strip[0] notin {'=', ':', ',', ')', ']'})
      # Count these names in bare and backtick-quoted calls too.
      if called or (mapScan and name in ["traceKeys", "sampleIntervalUs", "traceKeysInto",
          "headerKeysInto", "ensureKeys", "readTraceKeys", "readHeaderKeys", "prepareKeys"]):
        result.add (i + 1, name)

func allowanceMiss(a: MapAllowance): string =
  "MapReadsOnUi lists " & a.line & " in " & a.file & ", which no longer calls it"

func mapReadProblems(rel, text: string; allowed: openArray[MapAllowance]): seq[string] =
  # Consume one hit per entry so a duplicate line still has an unmatched call.
  result = @[]
  let lines = text.splitLines()
  var hits = callsIn(text, MapReaders, mapScan = true)
  for a in allowed:
    if a.file == rel:
      let hit = hits.mapIt(lines[it.line - 1].strip()).find(a.line)
      if hit >= 0:
        hits.delete(hit)
      else:
        result.add allowanceMiss(a)
  for (line, name) in hits:
    result.add rel & ":" & $line & ": " & name & " (reads a file's map on the UI thread)"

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

  when defined(posix):
    block aTakeRefusesALinkedDestination:
      let source = dir / "take-source"
      let target = dir / "take-target"
      let dest = dir / "take-link"
      const name = "records.vsdb"
      createDir(source)
      createDir(target)
      writeFile(source / name, "offered")
      writeFile(target / name, "kept")
      createSymlink(target, dest)
      doAssertRaises(IOError):
        discard fs.moveDbFolder(source, dest, name,
          proc (path: string; logged: bool): DbContent = dcEmpty)
      doAssert symlinkExists(dest) and readFile(target / name) == "kept"
      doAssert readFile(source / name) == "offered"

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
        "let h = s.file.traceHeaderRows(i)", "let s = newFileStream(p)",
        "discard f.sampleIntervalUs(i)", "discard f.traceKeys([0])"]:
      doAssert callsIn(form, @FsCalls & @MapReaders).len == 1, "not seen: " & form
    for fine in ["if fs.fileExists(p): discard", "## fileExists(p) in a doc comment",
        "proc fileExists*(_: FileSystem; path: string): bool =", "say \"fileExists(p)\"",
        "for k, f in fs.walkDir(d): discard", "let exists = fileExists"]:
      doAssert callsIn(fine, @FsCalls & @MapReaders).len == 0, "seen: " & fine

  let plotSource = readFile(currentSourcePath().parentDir.parentDir / "src/viewSEG" / PlotsFlow)
  let listed = "  if f[].traceKeys(t).traceCode == SweepTraceCode: return t"

  block aMapAllowanceIsLocalToItsFile:
    let problems = mapReadProblems("core/flows/base.nim", listed, MapReadsOnUi)
    doAssert problems.len == 1 and
      problems[0].endsWith(": traceKeys (reads a file's map on the UI thread)"),
      "an allowance was applied in another file: " & problems.join("\n")

  block newMapReadIsRefused:
    for form in ["f[].traceKeys(s.gathers[g].traces)", "f[].traceKeys(@[0, 1])",
        "f[].traceKeys(toSeq(0 ..< 4))", "f[].traceKeys(r)", "traceKeys(f, ids)",
        "f[].traceKeys([0])", "f[].traceKeys(0 .. 3)", "f[].traceKeys(i)", "traceKeys f, ids",
        "f[].traceKeys(\n    ids)", "f[].trace_Keys(ids)", "`traceKeys`(f, ids)"]:
      let copy = plotSource & "\nproc added() =\n  discard " & form & "\n"
      let problems = mapReadProblems(PlotsFlow, copy, MapReadsOnUi)
      doAssert problems.len == 1 and
        problems[0].endsWith(": traceKeys (reads a file's map on the UI thread)"),
        "a new traceKeys was allowed: " & form & "\n" & problems.join("\n")

    for form in ["f.sampleIntervalUs(i)", "`sample_IntervalUs`(f, i)"]:
      let copy = plotSource & "\nproc added() =\n  discard " & form & "\n"
      let problems = mapReadProblems(PlotsFlow, copy, MapReadsOnUi)
      doAssert problems.len == 1, "a new sampleIntervalUs was allowed: " & form
      doAssert problems[0].endsWith(": sampleIntervalUs (reads a file's map on the UI thread)"),
        "a new sampleIntervalUs was allowed: " & form & "\n" & problems.join("\n")

  block aKeyReadIsRefused:
    # parseSEG's key reads and the forms `core/unknownstart` gives them.
    var missed: seq[string]
    for (name, form) in [("traceKeysInto", "f[].traceKeysInto(0 .. 3, keys)"),
        ("headerKeysInto", "f[].headerKeysInto([0], keys)"), ("ensureKeys", "f[].ensureKeys()"),
        ("readTraceKeys", "f[].readTraceKeys(0 .. 3, keys)"),
        ("readHeaderKeys", "f[].readHeaderKeys([0], keys)"), ("prepareKeys", "f[].prepareKeys()"),
        ("traceKeysInto", "f[].trace_keys_into(0 .. 3, keys)"),
        ("headerKeysInto", "f[].header_KEYS_into([0], keys)"),
        ("ensureKeys", "f[].ensure_keys()"),
        ("readTraceKeys", "f[].read_trace_keys(0..1, keys)"),
        ("readHeaderKeys", "f[].read_header_keys([0], keys)"),
        ("prepareKeys", "f[].prepare_keys()"),
        ("prepareKeys", "f[].prepareKeys")]:
      let problems = mapReadProblems("core/reads/files.nim", "proc added() =\n  " & form & "\n", [])
      if problems.len != 1:
        missed.add form
      else:
        doAssert problems[0].endsWith(": " & name & " (reads a file's map on the UI thread)"),
          problems.join("\n")
    doAssert missed.len == 0, "new key reads were allowed: " & missed.join(", ")

  block aCopiedMapReadIsRefused:
    let copy = plotSource.replace(listed, listed & "\n" & listed)
    let problems = mapReadProblems(PlotsFlow, copy, MapReadsOnUi)
    doAssert problems.len == 1 and
      problems[0].endsWith(": traceKeys (reads a file's map on the UI thread)"),
      "a second copy of a listed line was allowed: " & problems.join("\n")

  block aChangedMapReadIsRefused:
    let copy = plotSource.replace(listed, listed.replace("(t)", "(t + 1)"))
    let problems = mapReadProblems(PlotsFlow, copy, MapReadsOnUi)
    doAssert problems.anyIt(it.endsWith(": traceKeys (reads a file's map on the UI thread)")),
      "a changed map-reader line was allowed: " & problems.join("\n")

  block aStaleMapAllowanceIsNamed:
    let copy = plotSource.replace(listed, "")
    let problems = mapReadProblems(PlotsFlow, copy, MapReadsOnUi)
    doAssert problems == @["MapReadsOnUi lists " & listed.strip & " in " & PlotsFlow &
      ", which no longer calls it"], "a stale entry was not named: " & problems.join("\n")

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
