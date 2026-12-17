## Without the empty-file check a nonempty crash disappeared too. Without
## the name filter an unrelated empty file was removed. Without pruning
## the sixth nonempty file survived.

## Quoting the file's first line quoted a frame or "Traceback", not the error;
## reading only its start missed the error of a file over the bound.
## Seen to fail: quoting the runtime's line alone dropped a Windows fault's line
## written before it, or after 300 frames; quoting the fault's line alone
## dropped the runtime's; looking for it in the file's start only missed one
## written after a worker's frames.

## Without checking the newest run an older crash was reported. Without
## remembering a warning, the same crash was reported twice. Ignoring an open
## failure lost its explanation. Marking the crash seen by renaming it at start
## lost the warning of a start that returned before its window opened.
## A failed frame capture wrote to stderr directly, bypassing writeDiagnostic.
## A newer session log, or a later time in a name, hid a crash the user had
## not been shown. Seen to fail: with the session log still marking the warning
## shown, a drawn start did not rename the file and the next start was silent.
## The newest empty crash was removed with no line (`@[]`). Seen to fail: with
## the empty file hiding an older nonempty one (one shared "newest" pick), an
## error followed by silent ends was never named. With the mark set for any row
## text, a row that is not the crash note counted as the warning told.
## Seen to fail, one at a time: a warning naming a dump that is not there; every
## dump counted on its own (the sixth crash's dump and a kept crash pruned); an
## empty or pruned crash file removed without its dump; a seen file's dump taken
## for one whose crash file is gone; the runtime's SIGSEGV line quoted instead
## of the fault's own line.
## The dump of an empty crash file that was said and removed did not count, so
## the oldest kept crash survived ("oldest kept: empty dump did not count").
## The fault's thread removes nothing, so the next start does. Seen to fail, one
## at a time: without removing the dump of a crash file that says it is missing
## ("late: unfinished dump left"); with an empty dump kept like any other
## ("empty: unfinished dump left", and with that case left out of the loop,
## "empty dump left").

import std/[assertions, os, strutils, tempfiles, times]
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
  FaultLine = "Fault: access violation writing address 0x0000000000000000 (exception " &
    "0xC0000005) at 0x00007FF6A1B21234, image base 0x00007FF6A1B20000, main thread 4321"
    ## platform/faultline's line, written first, before the runtime's own

proc failOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foOpen: raise newException(OSError, "read denied")

proc nilRedirect(path: string; diagnostics: var bool): CloseCrash {.nimcall.} = nil

proc start(session: string): seq[Note] =
  ## A start that returns before Messages is drawn.
  result = startCrashLog(session, nilRedirect)
  finishCrashLog()

proc drawn(session: string): seq[Note] =
  ## A start whose Messages body was drawn, then a normal return.
  result = startCrashLog(session, nilRedirect)
  for n in result: noteCrashDrawn(n.text)
  finishCrashLog()

proc stamp(path: string; age: int) =
  setLastModificationTime(path, getTime() - initDuration(hours = age))

proc ageCrashes(dir: string) =
  ## Later writes in this folder are the newest run, not a file stamped ahead.
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".crash") and not path.endsWith(".seen.crash"):
      stamp(path, 1)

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
  let olderEmpty = dir / "viewSEG-20261212-090000-11.crash"
  writeFile(olderEmpty, "")
  stamp(full, 2)
  stamp(empty, 1)
  stamp(olderEmpty, 3)
  let silent = start(session)
  doAssert silent.len == 2 and "failure" in silent[0].text and
    silent[1].text == "The last run ended without a message", $silent
  doAssert not fileExists(empty), "empty crash kept"
  doAssert not fileExists(olderEmpty), "older empty crash kept"
  doAssert fileExists(full), "lost crash text"
  doAssert fileExists(full), "lost crash text"
  doAssert fileExists(other), "removed unrelated file"

  block retention:
    for i in 1..7:
      writeFile(dir / ("viewSEG-20261214-09000" & $i & "-1.crash"), "error")
    writeFile(dir / "viewSEG-20261214-090008-1.log", "normal")
    let kept = start(session)
    doAssert kept.len == 1 and "090007" in kept[0].text, "session log hid the crash"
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
    doAssert "earlier run ended unexpectedly" in text and previous & ".crash" in text, text
    doAssert text.endsWith(" — Error: unhandled exception: forced frame failure [ValueError]"),
      "quoted the frame, not the error: " & text
    doAssert drawn(dir / "viewSEG-20261214-100000-14.log").len == 1, "drawn start lost the warning"
    doAssert not fileExists(previous & ".crash"), "not renamed after Messages drew it"
    doAssert readFile(previous & ".seen.crash") == ReleaseException, "crash text changed"
    let again = start(session)
    if again.len > 0:
      doAssert previous notin again[0].text, "warning repeated: " & again[0].text
    writeFile(dir / "viewSEG-20261214-100001-13.crash", "out of memory")
    let early = start(session)
    doAssert early.len == 1 and "out of memory" in early[0].text, "lost early crash"
    doAssert fileExists(dir / "viewSEG-20261214-100001-13.crash"), "renamed before Messages drew it"

  block errorThenSilent:
    let errored = dir / "viewSEG-20261216-010101-1.crash"
    writeFile(errored, ReleaseException)
    for i in 1..3:
      writeFile(dir / ("viewSEG-20261216-02010" & $i & "-1.crash"), "")
      let notes = start(session)
      doAssert notes.len == 2 and errored in notes[0].text and
        notes[1].text == "The last run ended without a message", $notes
      doAssert fileExists(errored), "renamed before Messages drew it"
    let told = startCrashLog(session, nilRedirect)
    noteCrashDrawn("some other row")
    finishCrashLog()
    doAssert fileExists(errored), "another row marked the crash told"
    doAssert told.len == 1 and errored in told[0].text, $told
    discard drawn(session)
    doAssert fileExists(errored.changeFileExt(".seen.crash")), "drawn crash not renamed"
    for n in start(session):
      doAssert errored notin n.text, "told crash said again"

  block clockBack:
    let namedLater = dir / "viewSEG-20990101-010101-1.crash"
    let ranLater = dir / "viewSEG-20200101-010101-1.crash"
    writeFile(namedLater, "named later")
    writeFile(ranLater, "ran later")
    stamp(namedLater, 2)
    setLastModificationTime(ranLater, getTime() + initDuration(seconds = 30))
    writeFile(dir / "viewSEG-20990102-010101-1.log", "later still")
    let notes = start(session)
    doAssert notes.len == 1 and ranLater in notes[0].text, $notes
    doAssert namedLater notin notes[0].text, notes[0].text
    doAssert fileExists(ranLater), "renamed before Messages drew it"

  block twoEnds:
    let older = dir / "viewSEG-20261215-010101-1.crash"
    let newer = dir / "viewSEG-20261215-010102-1.crash"
    writeFile(older, "first fault")
    writeFile(newer, "second fault")
    stamp(older, 1)
    setLastModificationTime(newer, getTime() + initDuration(seconds = 30))
    let notes = start(session)
    doAssert notes.len == 1 and newer in notes[0].text and older notin notes[0].text, $notes
    doAssert fileExists(older) and fileExists(newer)

  block seenThenEnded:
    let path = dir / "viewSEG-20261215-020202-1.crash"
    writeFile(path, "ended outside")
    setLastModificationTime(path, getTime() + initDuration(seconds = 30))
    let notes = startCrashLog(session, nilRedirect)
    doAssert notes.len == 1 and path in notes[0].text, $notes
    noteCrashDrawn(notes[0].text)
    let again = start(session)
    doAssert again.len == 1 and path in again[0].text, "a kill after the draw was taken as told"
    doAssert fileExists(path) and not fileExists(path.changeFileExt(".seen.crash"))
    ageCrashes(dir)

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
          "SIGSEGV: Illegal storage access. (Attempt to read from nil?)"),
        ("100211", FaultLine & "\n", FaultLine),
        ("100212", FaultLine & "\r\n" & CheckedFault, FaultLine & " — " &
          "SIGSEGV: Illegal storage access. (Attempt to read from nil?)"),
        ("100213", FaultLine & "\n" & repeat("frames.nim(1)            frame\n", 300) &
          ReleaseException, FaultLine & " — " &
          "Error: unhandled exception: forced frame failure [ValueError]"),
        ("100214", repeat("frames.nim(1)            frame\n", 30) & ReleaseException &
          FaultLine & "\n", FaultLine & " — " &
          "Error: unhandled exception: forced frame failure [ValueError]")]:
      writeFile(dir / ("viewSEG-20261214-" & name & "-13.crash"), written)
      let notes = start(session)
      doAssert notes.len == 1 and notes[0].text.endsWith(" — " & quoted), name & ": " & $notes

  block dumps:
    # A dump goes with its crash file; one whose crash file is gone counts alone.
    let folder = dir / "dumps"
    createDir(folder)
    let here = folder / "viewSEG-20261220-090000-30.log"
    let fault = "Fault: access violation writing address 0x0000000000000000 " &
      "(exception 0xC0000005) at 0x00007FF6A1B2C3D4, image base 0x00007FF6A1B20000, " &
      "worker thread 4120"
    var crashes: seq[string] = @[]
    for i in 1..6:
      let path = folder / ("viewSEG-20261220-08000" & $i & "-1.crash")
      writeFile(path, "app.nim(1160)            runWindow\n" & fault & "\n" &
        "SIGSEGV: Illegal storage access. (Attempt to read from nil?)\n")
      writeFile(path.changeFileExt("dmp"), "MDMP")
      stamp(path, 7 - i)
      crashes.add path
    let orphan = folder / "viewSEG-20261220-075959-1.dmp"
    let foreign = folder / "other.dmp"
    let killed = folder / "viewSEG-20261220-070000-1.crash"
    for path in [orphan, foreign, killed.changeFileExt("dmp")]: writeFile(path, "MDMP")
    writeFile(killed, "")
    stamp(killed, 9)
    let notes = start(here)
    doAssert notes.len == 1 and notes[0].text == "An earlier run ended unexpectedly. " &
      crashes[5] & " — " & fault & " — SIGSEGV: Illegal storage access. (Attempt to read " &
      "from nil?) Crash dump: " & crashes[5].changeFileExt("dmp"), $notes
    doAssert not fileExists(orphan) and not fileExists(crashes[0]), "oldest kept"
    doAssert not fileExists(crashes[0].changeFileExt("dmp")), "pruned crash left its dump"
    doAssert not fileExists(killed.changeFileExt("dmp")), "empty crash left its dump"
    for path in crashes[1..5]:
      doAssert fileExists(path) and fileExists(path.changeFileExt("dmp")), path
    doAssert fileExists(foreign), "removed a dump not of ours"
    doAssert drawn(here).len == 1
    let seen = crashes[5].changeFileExt(".seen.crash")
    doAssert fileExists(seen)
    let undumped = folder / "viewSEG-20261220-080007-1.crash"
    writeFile(undumped, "Error: no dump")
    setLastModificationTime(undumped, getTime() + initDuration(seconds = 30))
    let next = start(here)
    doAssert next.len == 1 and next[0].text.endsWith(" — Error: no dump"), $next
    doAssert fileExists(crashes[5].changeFileExt("dmp")), "lost the seen file's dump"
    doAssert not fileExists(crashes[1]) and fileExists(crashes[2]), "seen dump counted alone"

  block saidDump:
    # The dump of an empty crash file that was said and removed counts in the five.
    let folder = dir / "saiddump"
    createDir(folder)
    let here = folder / "viewSEG-20261221-100000-1.log"
    var kept: seq[string] = @[]
    for i in 1..5:
      let path = folder / ("viewSEG-20261221-08000" & $i & "-1.crash")
      writeFile(path, "Error: kept " & $i)
      writeFile(path.changeFileExt("dmp"), "MDMP")
      stamp(path, 6 - i)
      kept.add path
    let empty = folder / "viewSEG-20261221-080006-1.crash"
    writeFile(empty, "")
    writeFile(empty.changeFileExt("dmp"), "MDMP")
    stamp(empty, 0)
    let notes = start(here)
    doAssert notes.len == 2 and notes[1].text == "The last run ended without a message" and
      " — Error: kept 5" in notes[0].text, $notes
    doAssert not fileExists(empty), "said empty file kept"
    doAssert fileExists(empty.changeFileExt("dmp")), "said empty dump removed"
    doAssert not fileExists(kept[0]) and not fileExists(kept[0].changeFileExt("dmp")),
      "oldest kept: empty dump did not count"
    for path in kept[1..4]:
      doAssert fileExists(path) and fileExists(path.changeFileExt("dmp")), path

  block unfinished:
    # The faulting thread removes nothing: the next start removes the dump its
    # crash file says is missing, and an empty one, and names neither.
    for (name, said, held) in [
        ("late", "No crash dump: not finished within 10 s", "MDMP cut short"),
        ("failed", "No crash dump: dbghelp could not write it", "MD"), ("empty", "", "")]:
      let folder = dir / ("unfinished-" & name)
      createDir(folder)
      let crash = folder / "viewSEG-20261222-080001-1.crash"
      writeFile(crash, FaultLine & "\n" & (if said.len > 0: said & "\n" else: ""))
      writeFile(crash.changeFileExt("dmp"), held)
      let notes = start(folder / "viewSEG-20261222-090000-2.log")
      doAssert notes.len == 1 and notes[0].text == "An earlier run ended unexpectedly. " &
        crash & " — " & FaultLine & (if said.len > 0: " " & said else: ""), name & ": " & $notes
      doAssert not fileExists(crash.changeFileExt("dmp")), name & ": unfinished dump left"
      doAssert fileExists(crash), name & ": crash file removed"
    # An empty dump whose crash file is gone counts nowhere, a written one stays.
    let folder = dir / "unfinished-count"
    createDir(folder)
    var kept: seq[string] = @[]
    for i in 1..5:
      let path = folder / ("viewSEG-20261222-08000" & $i & "-1.crash")
      writeFile(path, "Error: kept " & $i)
      writeFile(path.changeFileExt("dmp"), "MDMP")
      stamp(path, 6 - i)
      kept.add path
    let orphan = folder / "viewSEG-20261222-085959-1.dmp"
    let foreign = folder / "other.dmp"
    for path in [orphan, foreign]: writeFile(path, "")
    let notes = start(folder / "viewSEG-20261222-090000-2.log")
    doAssert notes.len == 1 and notes[0].text.endsWith(" — Error: kept 5 Crash dump: " &
      kept[4].changeFileExt("dmp")), $notes
    doAssert not fileExists(orphan), "empty dump left"
    doAssert fileExists(foreign), "removed a dump not of ours"
    for path in kept:
      doAssert fileExists(path) and fileExists(path.changeFileExt("dmp")),
        "an empty dump took a kept crash's place: " & path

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
