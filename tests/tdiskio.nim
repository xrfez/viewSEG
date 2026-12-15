## The disk thread and the session log: a document is replaced whole, with
## no temporary file left and only the newest of a burst written; appends
## keep their order; a prune keeps the newest names and the file it spares;
## a file that cannot be written is said once, through the inbox; a named
## pipe is never read; `stop` writes what was left; two writes under a
## name no file has (two backups asked for under one name) are both kept.
## `AppState` writes each
## log entry to this run's
## session log, one line each, the entries logged before `logTo` first,
## prunes the old session logs, and writes the last entries at shutdown.
##
## A write whose flush fails (`syncFails`) leaves the old document and no
## temporary file, is said, and the thread goes on.
##
## Seen to fail: with the results of the flush, the sync and the close thrown
## away in the disk thread's write, `syncFails` found the old document replaced
## (the hook was not even reached); with `logTo` starting at the newest serial instead of the
## first kept entry, `sessionLog` lost the entry logged before it; with
## `shutdown` not calling `persist`, `lastWords` found no session log at
## all; with `appendTo` trying a failed file again, `unwritable` got 4
## warnings, not 2; under AddressSanitizer (`nim asan`), with the disk
## thread ending without `clearCycleRoots`, LeakSanitizer found the thread's
## list of cycle roots (16 KB, made by the exceptions `unwritable` causes)
## never freed; with `readFor` reading whatever it is given, `pipeIsNotRead`
## found the thread stuck in a named pipe's open (it waits for a writer);
## with a `fresh` write taken for an older document of its path (the
## newest-only rule of `leave`), `freshNeverDropped` found "a backup was
## dropped: @["second"]" (the cause of `tsettings`'s `twoResetsKeepBoth`
## failing about one run in nine under load: one backup, the settings before
## the first reset lost). On a slow disk at the quit (`slowDiskAtTheQuit`):
## with the disk thread waited for no longer than the other threads (0.8 s),
## "4 of the 8 named layouts written"; and with the settings and the layout
## not handed first either, settings.nif was not there. With every write
## given 0.8 s whether its folder answers or not (as it was),
## `oneSlowWriteAtTheQuit` found "the settings were not written: the quit
## gave up after 800 ms". With no helper for the tasks left first while the
## thread is held (`rescue`), `heldBeforeTheQuit` found "the settings were
## not written behind a write held before the quit".
##
## Placing a records copy (`placeDbWait`), seen to fail: with the stamp check left out, "MOVED"
## was "written" for a stamp that differed, for a file where none was expected and for one
## that was gone; with the outgoing copy not removed, `placeDbWait` found it left; with the
## stamp's time dropped, a
## replacement of the same size was written over; with a missing folder taken for a missing
## file, "folder gone" was moved, not failed; with the stamp's second look left out, a
## stat that failed once gave an error; with the copy that is the target removed, the
## file was gone after `placeDbWait(same, same)`; with a copy that cannot be looked at taken for
## another file, `placeDbWait` through a linked folder removed the project's own file; with `beside`
## ignored, an unmounted share's empty folder was written into; with the stamp's nanoseconds
## dropped, a replacement in the same second was written over; with `except Exception` narrower, the thread
## died on a failed place.
## Ignoring the append acknowledgement waited for a later write. Skipping
## the wait missed the event that releases the writer. With no tick check
## a normal append tried to call nil.

import std/[assertions, monotimes, options, os, sequtils, strutils, times]
import viewSEG/core/[diskio, inbox, layouts, log, nif, persist, state]
import utils/[faultyfs, waiting]
when not defined(windows):
  from std/posix import nil

proc warnings(box: Inbox): seq[string] =
  var mail: seq[Msg]
  box.drainInto(mail)
  for m in mail:
    if m.kind == mkLog and m.entry.severity == sevWarning: result.add m.entry.text

var syncArmed = false
var placeFault = "" ## "tmp": the temporary copy cannot be written; "folder": the folder sync fails
var placeFolder = ""
var placeTarget = ""
var statLeft = 0 ## the stats of `placeTarget` still to fail (armed by the rename onto it)
var statSource = "" ## the next stat of this path fails, once
var statArm = 0 ## how many to fail once the target is renamed over

proc failPlace(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite and path == placeTarget and statArm > 0:
      statLeft = statArm
      statArm = 0
    if op == foStat and statSource.len > 0 and path == statSource:
      statSource = ""
      raise newException(OSError, "drive gone (simulated)")
    if op == foStat and path == placeTarget and statLeft > 0:
      dec statLeft
      raise newException(OSError, "drive gone (simulated)")
    if op == foWrite and ((placeFault == "tmp" and path.endsWith(".tmp")) or
        (placeFault == "folder" and path == placeFolder)):
      if placeFault == "tmp": placeFault = "" # the first write only: its clean-up goes through
      raise newException(OSError, "drive gone (simulated)")

proc leftTemporaries(dir: string): seq[string] =
  for kind, f in walkDir(dir):
    if f.endsWith(".tmp"): result.add f

proc failFlushOnce(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if syncArmed and op == foWrite and path.endsWith(".tmp"):
      syncArmed = false
      raise newException(OSError, "drive gone (simulated)")

proc main*() =

  let tmp = getTempDir() / ("viewseg_tdiskio_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block replaceWhole:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let path = tmp / "a" / "doc.nif"
    d.replace(path, "first\n", "the document")
    d.flush()
    doAssert readFile(path) == "first\n"
    d.replace(path, "second\n", "the document")
    d.flush()
    doAssert readFile(path) == "second\n"
    for kind, f in walkDir(tmp / "a"):
      doAssert not f.endsWith(".tmp"), "a temporary file was left: " & f
    doAssert box.warnings.len == 0

  block syncFails:
    # a temporary file the drive does not take (the flush before the sync fails): the old
    # document stays whole, no temporary file is left, the failure is said, the thread goes on
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let path = tmp / "sync" / "doc.nif"
    d.replace(path, "good\n", "the document")
    d.flush()
    syncArmed = true
    setFsHook(failFlushOnce)
    d.replace(path, "never lands\n", "the document")
    d.flush()
    setFsHook(nil)
    doAssert not syncArmed, "the hook never fired"
    doAssert readFile(path) == "good\n", "the old document was replaced"
    for kind, f in walkDir(tmp / "sync"):
      doAssert not f.endsWith(".tmp"), "a temporary file was left: " & f
    let said = box.warnings
    doAssert said.len == 1 and said[0].startsWith("Could not save the document in " & path &
      ": ") and "drive gone" in said[0], $said
    d.replace(path, "after\n", "the document")
    d.flush()
    doAssert readFile(path) == "after\n", "the thread did not go on"
    d.stop()

  block temporaryNameTaken:
    # a link or a file someone else left at the temporary's name is neither followed, nor
    # truncated, nor removed; the write goes through the next name
    let box = initInbox()
    var d = newDiskIo(box.poster)
    createDir(tmp / "taken")
    let path = tmp / "taken" / "doc.nif"
    let name = path & "." & $getCurrentProcessId() & ".tmp"
    writeFile(path, "good\n")
    writeFile(tmp / "taken" / "other", "someone else's")
    var linked = false
    when not defined(windows):
      createSymlink(tmp / "taken" / "victim", name)
      writeFile(tmp / "taken" / "victim", "victim bytes")
      linked = true
    if not linked: writeFile(name, "someone else's")
    d.replace(path, "after\n", "the document")
    d.flush()
    doAssert readFile(path) == "after\n" and not symlinkExists(path)
    if linked:
      doAssert readFile(tmp / "taken" / "victim") == "victim bytes", "a link was followed"
      doAssert symlinkExists(name), "a link was removed"
    else:
      doAssert readFile(name) == "someone else's"
    doAssert box.warnings.len == 0
    d.stop()

  block burst:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let path = tmp / "burst.nif"
    for i in 0 ..< 200:
      d.replace(path, "version " & $i & "\n", "the document")
    d.stop() # writes what was left
    doAssert readFile(path) == "version 199\n"

  block appendsInOrder:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let path = tmp / "log" / "x.log"
    var want = ""
    for i in 0 ..< 500:
      let line = "line " & $i & "\n"
      want.add line
      d.append(path, line, "the log")
    d.flush()
    doAssert readFile(path) == want

  block entriesAreLinesInOrder:
    # Log entries given to an append become the session log's lines on the
    # disk thread, after the append's own text, in the order given, also when
    # appends are merged into one write.
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let path = tmp / "log" / "entries.log"
    proc entry(text: string): LogEntry =
      LogEntry(time: getTime(), severity: sevInfo, source: "test", text: text)
    d.append(path, "A\n", "the log")
    d.append(path, "", "the log", @[entry("one")])
    d.append(path, "B\n", "the log", @[entry("two"), entry("three")])
    d.append(path, "", "the log", @[entry("four")])
    let five = entry("five")
    d.replace(tmp / "log" / "whole.log", "head\n", "the export", entries = @[five])
    d.flush()
    var got: seq[string]
    for line in readFile(path).splitLines:
      if line.len > 0: got.add(if "[test] " in line: line.split("[test] ")[1] else: line)
    doAssert got == @["A", "one", "B", "two", "three", "four"], $got
    let whole = readFile(tmp / "log" / "whole.log")
    doAssert whole == "head\n" & fileLine(five), whole

  block documentsComeAsTrees:
    # A document read for an import comes with its NIF tree, made on the disk
    # thread, or with why it is not NIF.
    let box = initInbox()
    var d = newDiskIo(box.poster)
    writeFile(tmp / "good.nif", "(.nif27)\n(settings (version 1) (theme \"x\"))\n")
    writeFile(tmp / "bad.nif", "(settings (theme")
    d.read(tmp / "good.nif", rpImportSettings, 1 shl 20)
    d.read(tmp / "bad.nif", rpLoadLayout, 1 shl 20)
    d.flush()
    var mail: seq[Msg]
    box.drainInto(mail)
    var reads: seq[Msg]
    for m in mail.mitems:
      if m.kind == mkRead: reads.add move m
    doAssert reads.len == 2
    doAssert reads[0].docError == "" and reads[0].doc.len == 2 and
      reads[0].doc[1].isTree("settings"), reads[0].docError
    doAssert reads[1].doc.len == 0 and "bad.nif" in reads[1].docError, reads[1].docError

  block pruneKeepsTheNewest:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let dir = tmp / "prune"
    createDir(dir)
    for i in 10 .. 29:
      writeFile(dir / ("viewSEG-202611" & $i & "-000000-1.log"), "")
    writeFile(dir / "other.txt", "")
    let spare = dir / "viewSEG-20261110-000000-1.log" # the oldest name
    d.prune(dir, "viewSEG-", ".log", 5, spare)
    d.flush()
    var left: seq[string]
    for kind, f in walkDir(dir): left.add f.extractFilename
    doAssert "other.txt" in left
    doAssert spare.extractFilename in left
    for i in 25 .. 29:
      doAssert ("viewSEG-202611" & $i & "-000000-1.log") in left
    doAssert left.len == 7, $left

  block unwritable:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    writeFile(tmp / "plain", "a file, not a folder")
    d.replace(tmp / "plain" / "settings.nif", "x", "the settings")
    for i in 0 ..< 3:
      d.append(tmp / "plain" / "session.log", "line\n", "the session log")
      d.flush()
    let w = box.warnings
    doAssert w.len == 2, $w
    doAssert w[0].startsWith("Could not save the settings in " & tmp / "plain" / "settings.nif"), w[0]
    doAssert w[1].startsWith("Could not write the session log to "), w[1]
    doAssert "Messages window" in w[1]

  when not defined(windows):
    block pipeIsNotRead:
      let box = initInbox()
      var d = newDiskIo(box.poster)
      let pipe = tmp / "chosen.nif"
      doAssert posix.mkfifo(cstring(pipe), 0o600) == 0
      d.read(pipe, rpImportSettings, 1 shl 20)
      var got: seq[Msg]
      let answered = waitUntil((box.drainInto(got); got.anyIt(it.kind == mkRead)))
      # Free a thread stuck in the pipe's open, so a failure fails and does not hang.
      let fd = posix.open(cstring(pipe), posix.O_WRONLY or posix.O_NONBLOCK)
      if fd >= 0: discard posix.close(fd)
      doAssert answered, "the disk thread is stuck on the named pipe"
      for m in got:
        if m.kind == mkRead:
          doAssert m.readError == "it is not a regular file" and m.content == "", m.readError
      d.stop()
      removeFile(pipe)

  block noDisk:
    var d: DiskIo # none: work is dropped, nothing waits
    d.replace(tmp / "never.nif", "x", "nothing")
    d.flush()
    d.stop()
    doAssert not fileExists(tmp / "never.nif")

  block sessionLog:
    let dir = tmp / "logs"
    createDir(dir)
    for i in 0 ..< KeptSessionLogs + 5: # older runs' logs
      writeFile(dir / ("viewSEG-20200101-0000" & align($i, 2, '0') & "-1.log"), "old\n")
    var st = initAppState()
    st.report(sevInfo, "", "before the file") # logged before logTo
    st.logTo(dir)
    doAssert st.logFile.startsWith(dir / SessionLogPrefix) and
      st.logFile.endsWith(SessionLogSuffix), st.logFile
    st.report(sevWarning, "frame", "two lines\nof text")
    st.flushFiles()
    let text = readFile(st.logFile)
    let lines = text.splitLines
    doAssert lines.len == 4 and lines[3] == "", $lines # three lines, then the final line break
    doAssert lines[0].endsWith("info     before the file"), lines[0]
    doAssert lines[1].endsWith("warning  [frame] two lines"), lines[1]
    doAssert lines[2] == "    of text", lines[2]
    discard parse(lines[0][0 ..< 23], "yyyy-MM-dd HH:mm:ss'.'fff") # a time first
    var logs = 0
    for kind, f in walkDir(dir):
      if f.extractFilename.startsWith(SessionLogPrefix): inc logs
    doAssert logs == KeptSessionLogs, $logs & " session logs kept"
    st.shutdown()

  block lastWords:
    let dir = tmp / "logs2"
    var st = initAppState()
    st.logTo(dir)
    st.report(sevError, "x", "the last thing said")
    st.shutdown() # no persist after the report: shutdown writes it
    doAssert readFile(st.logFile).contains("error    [x] the last thing said")

  block freshNeverDropped:
    # Two writes under a name no file has (`fresh`, as two resets in one
    # second ask for one backup name) while the disk thread is busy: both are
    # kept, neither drops the other as an older document of the path.
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let dir = tmp / "fresh"
    createDir(dir)
    install()
    fault(dir / "busy", fkHang, {foOpen})
    d.replace(dir / "busy", "x", "a file the disk thread is held on")
    doAssert waitUntil(hung() == 1)
    d.replace(dir / "settings.nif.bak", "first", "a copy", fresh = true)
    d.replace(dir / "settings.nif.bak", "second", "a copy", fresh = true)
    release(dir / "busy")
    d.flush()
    var kept: seq[string]
    for kind, f in walkDir(dir):
      if "settings" in f.extractFilename: kept.add readFile(f)
    doAssert kept.len == 2 and "first" in kept and "second" in kept,
      "a backup was dropped: " & $kept
    releaseAll()

  block waitForOneBatch:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let before = tmp / "before"
    let after = tmp / "after"
    let path = tmp / "batch.log"
    fault(before, fkHang, {foOpen})
    fault(after, fkHang, {foOpen})
    defer: releaseAll()
    d.replace(before, "x", "earlier work")
    doAssert waitUntil(hung() == 1)
    d.append(path, "one", "the log")
    var ticks = 0
    proc tick() =
      inc ticks
      if ticks == 1:
        d.replace(after, "y", "later work")
        release(before)
        doAssert waitUntil(calls(foOpen, after) > 0), "the writer did not reach the later work"
    d.append(path, "two", "the log", tick = tick)
    doAssert ticks > 0, "no events taken while waiting for the log"
    doAssert ticks == 1, "waited past the log append"
    doAssert readFile(path) == "onetwo", "the merged append was not flushed"
    release(after)
    d.stop()

  block noSessionLog:
    var st = initAppState()
    st.report(sevInfo, "", "without a session log")
    st.flushLog(proc () = doAssert false, "waited without a session log")
    st.shutdown()

  block slowDiskAtTheQuit:
    # A slow configuration folder (every file opened there takes 100 ms, as
    # a slow disk or a loaded machine gives) and ten documents left to write
    # at the quit (eight named layouts saved just before it, then the
    # settings and the window layout changed): a second of writing, more than
    # the 0.8 s any one thread is waited for. The quit writes the settings
    # and the layout first and waits for the disk while it goes on: every
    # document is written when `shutdown` returns.
    let config = tmp / "slow"
    createDir(config)
    var st = initAppState()
    st.keepSettingsIn(config, LoadedSettings(saveable: true))
    st.keepLayoutsIn(config, [])
    st.apply Command(kind: ckLayout, arrangement: "[Window][before]\n")
    st.flushFiles()
    fault(config, fkDelay, {foOpen}, delay = initDuration(milliseconds = 100))
    for k in 1 .. 8: st.apply Command(kind: ckSaveLayout, layoutName: "named " & $k)
    var s = st.settings
    s.theme = "slow disk"
    st.apply Command(kind: ckSettings, settings: s)
    st.apply Command(kind: ckLayout, arrangement: "[Window][after]\n")
    let began = getMonoTime()
    let ended = st.shutdown()
    let took = getMonoTime() - began
    fault(config, fkNone)
    doAssert "slow disk" in readFile(config / SettingsFileName), "the settings were not written"
    var problems: seq[string]
    doAssert readLayout(readFile(config / LayoutFileName), LayoutFileName, problems).imgui ==
      "[Window][after]\n", "the layout was not written"
    var named = 0
    for kind, f in walkDir(config / LayoutsDirName):
      if f.endsWith(".nif"): inc named
    doAssert named == 8, $named & " of the 8 named layouts written"
    doAssert ended, "the disk thread was left"
    doAssert took < DiskQuitLimit, "the quit took " & $took
    echo "tdiskio: a quit on a slow disk wrote its 10 documents in ", took.inMilliseconds, " ms"

  block oneSlowWriteAtTheQuit:
    # One write that answers, but slowly: the settings' file opens in 1.5 s
    # (twice the 0.8 s a drive that does not answer is given). The folder
    # answers (its folder is looked at at once): the quit waits for it.
    let config = tmp / "slowone"
    createDir(config)
    var st = initAppState()
    st.keepSettingsIn(config, LoadedSettings(saveable: true))
    fault(config, fkDelay, {foOpen}, delay = initDuration(milliseconds = 1500))
    var s = st.settings
    s.theme = "one slow write"
    st.apply Command(kind: ckSettings, settings: s)
    let began = getMonoTime()
    let ended = st.shutdown(diskLimit = initDuration(seconds = 60)) # (a busy disk's `fsync` takes seconds)
    let took = getMonoTime() - began
    fault(config, fkNone)
    doAssert fileExists(config / SettingsFileName) and
      "one slow write" in readFile(config / SettingsFileName),
      "the settings were not written: the quit gave up after " & $took.inMilliseconds & " ms"
    doAssert ended, "the disk thread was left"
    echo "tdiskio: a quit waited ", took.inMilliseconds, " ms for one slow write of the settings"

  block heldBeforeTheQuit:
    # The disk thread held since well before the quit on a drive that does not
    # answer (a session log on a share): the settings, in another folder, are
    # still written at the quit, and the quit ends within the bound.
    let config = tmp / "heldconfig"
    let share = tmp / "heldshare"
    createDir(config)
    createDir(share)
    var st = initAppState()
    st.keepSettingsIn(config, LoadedSettings(saveable: true))
    fault(share, fkHang)
    st.logTo(share)
    st.report(sevInfo, "test", "a line for the session log on the share")
    st.persist()
    doAssert waitUntil(hung() >= 1), "the session log's write does not hang"
    sleep 1000 # (held for longer than the quit's bound before the quit)
    var s = st.settings
    s.theme = "held before"
    st.apply Command(kind: ckSettings, settings: s)
    let began = getMonoTime()
    let ended = st.shutdown()
    let took = getMonoTime() - began
    doAssert not ended, "the thread held on the share has ended"
    doAssert fileExists(config / SettingsFileName) and
      "held before" in readFile(config / SettingsFileName),
      "the settings were not written behind a write held before the quit"
    doAssert took < initDuration(milliseconds = 2500), "the quit took " & $took
    release(share)
    doAssert waitUntil(hung() == 0)
    echo "tdiskio: with the disk thread held on a share, the settings written; the quit took ",
      took.inMilliseconds, " ms"

  block entryWithLocation:
    var e = LogEntry(time: getTime(), severity: sevWarning, source: "a.sgy", text: "short",
      loc: Location(file: "/d/a.sgy", record: 2, trace: 71, field: "GH1.formatCode"),
      offset: 3200)
    doAssert fileLine(e).endsWith(
      "[a.sgy] short  (/d/a.sgy, record 2, trace 71, GH1.formatCode, byte 3200)\n"), fileLine(e)

  block placeDbWait:
    # a closed copy put in a project folder: written over the stamp expected, written where
    # no file is expected, moved (nothing written, the copy removed) when the file is not
    # as expected, failed (the folder's file as it was, nothing of ours left)
    setFsHook(nil) # (the file-system faults of the blocks before are over)
    let box = initInbox()
    var d = newDiskIo(box.poster)
    let dir = tmp / "place"
    createDir(dir)
    let target = dir / "records.vsdb"
    proc offer(name, bytes: string): string =
      result = dir / name
      writeFile(result, bytes)

    # no file expected, none there: written; the request is told back
    var out1 = offer("out1.vsdb", "first copy")
    var m = d.placeDbWait(out1, target, "", "")
    doAssert m.queued and m.outcome == plWritten and m.error == "", $m.outcome
    doAssert readFile(target) == "first copy"
    doAssert copyStamp(target).startsWith("10:"), copyStamp(target)
    doAssert not fileExists(out1), "the outgoing copy was left"
    doAssert leftTemporaries(dir).len == 0

    # the stamp of the copy last written expected: written over it
    let stamp1 = copyStamp(target)
    var out2 = offer("out2.vsdb", "second copy!")
    m = d.placeDbWait(out2, target, stamp1, "")
    doAssert m.outcome == plWritten
    doAssert readFile(target) == "second copy!" and not fileExists(out2)
    doAssert copyStamp(target) != stamp1
    let stamp2 = copyStamp(target)

    # another stamp than the file's: moved, nothing written, the copy removed
    var out3 = offer("out3.vsdb", "third copy")
    m = d.placeDbWait(out3, target, stamp1, "")
    doAssert m.outcome == plMoved and m.error == ""
    doAssert readFile(target) == "second copy!", "a moved target was written"
    doAssert not fileExists(out3), "the outgoing copy of a moved write was left"

    # a file where none is expected: moved
    var out4 = offer("out4.vsdb", "fourth")
    m = d.placeDbWait(out4, target, "", "")
    doAssert m.outcome == plMoved and readFile(target) == "second copy!" and not fileExists(out4)

    # no file where one is expected: moved, and nothing is made
    var out5 = offer("out5.vsdb", "fifth")
    m = d.placeDbWait(out5, dir / "gone.vsdb", stamp2, "")
    doAssert m.outcome == plMoved and not fileExists(dir / "gone.vsdb") and not fileExists(out5)
    doAssert leftTemporaries(dir).len == 0

    # the temporary copy cannot be written: failed, the target as it was, no temporary file,
    # the copy removed, the reason told; the thread goes on
    var out6 = offer("out6.vsdb", "sixth")
    placeFault = "tmp"
    setFsHook(failPlace)
    m = d.placeDbWait(out6, target, stamp2, "")
    setFsHook(nil)
    placeFault = ""
    doAssert m.outcome == plFailed and "drive gone" in m.error, m.error
    doAssert readFile(target) == "second copy!" and copyStamp(target) == stamp2,
      "the target changed"
    doAssert leftTemporaries(dir).len == 0, "a temporary file was left"
    doAssert not fileExists(out6), "the outgoing copy of a failed write was left"
    var out7 = offer("out7.vsdb", "seventh!")
    m = d.placeDbWait(out7, target, stamp2, "")
    doAssert m.outcome == plWritten and readFile(target) == "seventh!",
      "the thread did not go on"

    # the folder's entry cannot be synced: still written
    var out8 = offer("out8.vsdb", "eighth")
    placeFault = "folder"
    placeFolder = dir
    setFsHook(failPlace)
    m = d.placeDbWait(out8, target, copyStamp(target), "")
    setFsHook(nil)
    placeFault = ""
    doAssert m.outcome == plWritten and m.error == ""
    doAssert readFile(target) == "eighth"
    doAssert not fileExists(out8)

    # a copy that is not a database file name: failed, never raised out of the thread
    writeFile(dir / "plain.txt", "x")
    m = d.placeDbWait(dir / "plain.txt", target, copyStamp(target), "")
    doAssert m.outcome == plFailed and m.error.len > 0
    doAssert readFile(target) == "eighth"

    # the stat after the place fails once: tried again, the stamp is known
    let target2 = dir / "records2.vsdb"
    var out9 = offer("out9.vsdb", "ninth")
    m = d.placeDbWait(out9, target2, "", "")
    let stamp9 = copyStamp(target2)
    doAssert m.outcome == plWritten and m.error == "" and stamp9.len > 0
    var out10 = offer("out10.vsdb", "tenth!")
    placeTarget = target2
    statArm = 1
    setFsHook(failPlace)
    m = d.placeDbWait(out10, target2, stamp9, "")
    setFsHook(nil)
    doAssert m.outcome == plWritten and m.error == "",
      "the retry of the stamp: " & m.error
    doAssert not fileExists(out10)

    # ... fails twice: in place, the stamp unknown (not failed, not moved)
    var out11 = offer("out11.vsdb", "eleventh")
    statArm = 2
    setFsHook(failPlace)
    m = d.placeDbWait(out11, target2, copyStamp(target2), "")
    setFsHook(nil)
    placeTarget = ""
    doAssert m.outcome == plWritten and "drive gone" in m.error, m.error
    doAssert readFile(target2) == "eleventh" and not fileExists(out11)

    # the project folder is not there: failed, never moved, nothing written, copy removed
    let gone = dir / "unmounted"
    createDir(gone)
    writeFile(gone / "records.vsdb", "x")
    let goneStamp = copyStamp(gone / "records.vsdb")
    removeDir(gone)
    for expected in [goneStamp, ""]:
      var o = offer("outgone.vsdb", "twelfth")
      m = d.placeDbWait(o, gone / "records.vsdb", expected, "")
      doAssert m.outcome == plFailed and m.error.len > 0, "folder gone, expecting '" &
        expected & "': " & $m.outcome
      doAssert not dirExists(gone), "the folder was made"
      doAssert not fileExists(o), "the outgoing copy was left"

    # a replacement of the same size with another modification time is another file
    let swapped = dir / "swapped.vsdb"
    writeFile(swapped, "aaaa")
    let was = copyStamp(swapped)
    writeFile(swapped, "bbbb")
    setLastModificationTime(swapped, getTime() + initDuration(seconds = 100))
    var o13 = offer("out13.vsdb", "thirteenth")
    m = d.placeDbWait(o13, swapped, was, "")
    doAssert m.outcome == plMoved and readFile(swapped) == "bbbb", "same size, other time"

    # a stamp is made for a time far in the future and far in the past
    let far = dir / "far.vsdb"
    writeFile(far, "far")
    setLastModificationTime(far, parse("2300-01-02 03:04:05", "yyyy-MM-dd HH:mm:ss", utc()).toTime)
    doAssert copyStamp(far).startsWith("3:10"), copyStamp(far)
    setLastModificationTime(far, parse("1700-01-02 03:04:05", "yyyy-MM-dd HH:mm:ss", utc()).toTime)
    doAssert copyStamp(far).startsWith("3:-"), copyStamp(far)

    # the copy and the target are one file (the same name; two names of it): failed, and
    # the file is not removed
    let same = dir / "same.vsdb"
    writeFile(same, "same bytes")
    let sameStamp = copyStamp(same)
    m = d.placeDbWait(same, same, sameStamp, "")
    doAssert m.outcome == plFailed and readFile(same) == "same bytes", "the same name"
    when not defined(windows):
      let via = dir / "via.vsdb"
      createSymlink(same, via)
      m = d.placeDbWait(via, same, sameStamp, "")
      doAssert m.outcome == plFailed and readFile(same) == "same bytes" and
        symlinkExists(via), "two names"
      m = d.placeDbWait(same, via, sameStamp, "")
      doAssert m.outcome == plFailed and readFile(same) == "same bytes", "two names, reversed"

    # a copy that cannot be looked at is never removed, whatever its name: it may be the
    # target by another path (a linked folder); with a stale and with the right stamp
    when not defined(windows):
      let proj = dir / "proj"
      let keyDir = dir / "key"
      createDir(proj)
      createDir(keyDir)
      createSymlink(proj, keyDir / "linked")
      let viaLink = keyDir / "linked" / "records.vsdb"
      writeFile(proj / "records.vsdb", "project copy")
      let right = copyStamp(proj / "records.vsdb")
      for expected in ["1:1.1", right]:
        statSource = viaLink
        setFsHook(failPlace)
        m = d.placeDbWait(viaLink, proj / "records.vsdb", expected, "")
        setFsHook(nil)
        doAssert m.outcome == plFailed and "cannot be looked at" in m.error,
          m.error
        doAssert readFile(proj / "records.vsdb") == "project copy",
          "the target was removed (expecting '" & expected & "')"
      # (the same name written two ways is told by the names, before any stat)
      createDir(proj / "a")
      writeFile(proj / "a" / "records.vsdb", "in a")
      statSource = proj / "a" / ".." / "a" / "records.vsdb"
      setFsHook(failPlace)
      m = d.placeDbWait(proj / "a" / ".." / "a" / "records.vsdb", proj / "a" / "records.vsdb", "", "")
      setFsHook(nil)
      statSource = ""
      doAssert m.outcome == plFailed and readFile(proj / "a" / "records.vsdb") == "in a",
        "one name two ways"

    # `beside`: the project's own file must be there, or nothing is written
    let share = dir / "share"
    createDir(share)
    var o15 = offer("out15.vsdb", "fifteenth")
    m = d.placeDbWait(o15, share / "records.vsdb", "", share / "project.nif")
    doAssert m.outcome == plFailed and "project folder is not there" in m.error
    doAssert not fileExists(share / "records.vsdb") and not fileExists(o15)
    writeFile(share / "project.nif", "p")
    var o16 = offer("out16.vsdb", "sixteenth")
    m = d.placeDbWait(o16, share / "records.vsdb", "", share / "project.nif")
    doAssert m.outcome == plWritten and readFile(share / "records.vsdb") == "sixteenth"

    # the same second, another nanosecond: another file (skipped where the time is kept
    # to the second only)
    let ns = dir / "ns.vsdb"
    let base = parse("2001-02-03 04:05:06", "yyyy-MM-dd HH:mm:ss", utc()).toTime
    writeFile(ns, "aaaa")
    setLastModificationTime(ns, base + initDuration(milliseconds = 100))
    if getLastModificationTime(ns).nanosecond != 100_000_000:
      echo "tdiskio: this file system keeps no nanoseconds: the same-second check is skipped"
    else:
      let before = copyStamp(ns)
      writeFile(ns, "bbbb")
      setLastModificationTime(ns, base + initDuration(milliseconds = 200))
      var o17 = offer("out17.vsdb", "seventeenth")
      m = d.placeDbWait(o17, ns, before, "")
      doAssert m.outcome == plMoved and readFile(ns) == "bbbb", "same second, other nanosecond"

    # after the stop nothing is done, and the caller is told so and keeps the copy
    d.stop()
    var o14 = offer("out14.vsdb", "fourteenth")
    m = d.placeDbWait(o14, dir / "late.vsdb", "", "")
    doAssert not m.queued and m.outcome == plFailed and "has stopped" in m.error, m.error
    doAssert not fileExists(dir / "late.vsdb") and fileExists(o14)

  removeDir(tmp)

when isMainModule:
  main()
