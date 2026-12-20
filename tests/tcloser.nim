## The files the viewer lets go of are closed, on the closer's thread
## (`core/closer`): stepping through a folder's files, each file stepped
## away from is unmapped and its descriptor closed once its close job has
## run, so the files open stay one however many are stepped through; the
## quit closes the last.
##
## Seen to fail: with the closer's thread taking each file in place under
## its lock (`s = move files[0]` inside `withLock`, then `s = nil`), which
## Nim 2.4 compiles as a plain store, no file was ever closed: "step0.sgy is
## still mapped" after its close, and every file stepped through stayed
## mapped and open to the end of the run.
##
## An explicit Close says "Closed <file>" once the closer has let the file go, not when the
## close is queued: with the closer held, the close job ends and nothing is said, the file reads
## as closing and stays mapped; released, the line comes and the file is no longer mapped.
## Seen to fail: with the line logged where the close job ends (before the hand-over), "Closed"
## was said while the file was still mapped and held.
##
## At quit, the session log still gets "Closed <file>" when the closer holds the file, and when
## mkClosed is already posted and not drained. Seen to fail: the written log had no Closed line
## for quit.sgy (the closer still held it) and for posted.sgy (the release was already posted).
##
## A path the closer still holds opens again at once, nothing is refused; its released entry is
## then dropped without a word (the file is not free), so no Closed is said for that close and
## the file reads as closing no longer. Seen to fail: with the refusal that stood before, "the
## reopen did not open" ("is still closing and is not free to replace" logged); with `takeClosed`
## returning on a mapped path instead of dropping the entry, "the released entry was left"; with
## no mapped check at all, "Closed was said for a file open again".
## An open still in flight counts as a mapping: with `mapsPath` not reading `opening`, "Closed
## was said while an open of the file was in flight". Waiting for any inbox message sometimes
## failed with "the released entry was left" before the real release arrived.
## If a second session is already mapped,
## "Closed" waits until that session is closed too. Seen to fail: "Closed was said while a
## session still maps the file".
##
## At a quit whose disk thread does not end in time (the session log's own write is slow), the
## release already posted is still in the session log, from the drain before the log is handed
## over. Seen to fail, with that drain removed: "the session log has no Closed line when the
## disk thread did not end".
##
## Two mappings the closer still holds (Close, Show File again, then Close again, or a
## quiet step to another file): the first release says nothing and leaves one entry; the
## second explicit release says "Closed"; a quiet second close says none. Seen to fail:
## with one release dropping every released entry, "the first release said Closed" and
## "the first release left no entry"; with the quiet check left out, "a quiet second
## close said Closed"; with "Closed" said while a closing entry remains, "the first
## release said Closed".
## A file prepared ahead counts as an open, so that release says no "Closed" (and the
## line may stay unsaid). Seen to fail: with `mapsPath` not reading the prepared
## session, "Closed was said for a file prepared ahead".
## The same holds while the prepare job is still opening the file. Seen to fail with
## the in-flight prepare check removed from `mapsPath`: "Closed was said while a
## prepare of the file was in flight".
##
## Linux only: it reads the process's maps and descriptors in /proc.

import std/[assertions, importutils, os, strutils, times]
import viewSEG/core/[appstate, filejobs, state, surveyjobs]
from viewSEG/core/viewport import fitAll
import utils/[faultyfs, fixtures, waiting]

proc main*() =

  when not defined(linux):
    echo "tcloser: skipped (reads /proc/self)"
  else:
    proc mapped(path: string): bool =
      ## Whether the process maps `path` now.
      for line in readFile("/proc/self/maps").splitLines:
        if line.endsWith(path): return true
      false

    proc descriptors(dir: string): int =
      ## How many descriptors the process has open on files in `dir`.
      for kind, fd in walkDir("/proc/self/fd"):
        try:
          if expandSymlink(fd).startsWith(dir): inc result
        except OSError:
          discard # closed meanwhile

    withFixtures fx:
      let dir = fx.dir / "folder"
      createDir(dir)
      const Files = 6
      for i in 0 ..< Files:
        copyFile(fx.surveySegy, dir / ("step" & $i & ".sgy"))
      var st = initAppState()
      var s = st.settings
      s.files.prepareNext = false # only the file shown is open
      st.apply Command(kind: ckSettings, settings: s)
      for i in 0 ..< Files:
        let path = dir / ("step" & $i & ".sgy")
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
          st.panel(MainPanel).laidOut), "step" & $i & ".sgy shown"
        doAssert mapped(path)
        if i > 0:
          let before = dir / ("step" & $(i - 1) & ".sgy")
          doAssert st.settle(not mapped(before)), before.extractFilename &
            " is still mapped after its close"
        doAssert st.settle(descriptors(dir) <= 1), "descriptors open on the folder's files: " &
          $descriptors(dir)
      discard st.shutdown()
      doAssert not mapped(dir / ("step" & $(Files - 1) & ".sgy")), "the quit closes the last file"
      echo "tcloser: ", Files, " files stepped through, one open at a time"

    block closedLine:
      withFixtures fx:
        let path = fx.dir / "closed.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        var s = st.settings
        s.files.prepareNext = false
        st.apply Command(kind: ckSettings, settings: s)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and mapped(path))
        proc said(st: AppState): bool =
          for e in st.log:
            if e.text == "Closed closed.sgy.": return true
        proc drained(st: var AppState): bool =
          discard st.drainInbox()
          st.said
        st.holdCloser(true)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
        # the close job has ended; the closer holds the file
        doAssert not waitUntil(st.drained, initDuration(milliseconds = 300))
        doAssert not st.said, "Closed was said before the closer let the file go"
        doAssert st.isClosing(path) and mapped(path)
        st.holdCloser(false)
        doAssert st.settle(st.said), "Closed was never said"
        doAssert not mapped(path) and not st.isClosing(path), "Closed was said with the file held"
        discard st.shutdown()

    proc closedIn(path: string): bool =
      if not fileExists(path): return false
      "Closed " in readFile(path)

    block quitHeld:
      # The closer still holds the file when quit writes the session log. The line is missing
      # until a release that ends only at closer.stop is written after the disk thread stops.
      withFixtures fx:
        let path = fx.dir / "quit.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        var s = st.settings
        s.files.prepareNext = false
        st.apply Command(kind: ckSettings, settings: s)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and mapped(path))
        st.holdCloser(true)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
        doAssert st.isClosing(path) and mapped(path)
        st.logTo(fx.dir)
        discard st.shutdown()
        doAssert not mapped(path), "the quit left quit.sgy mapped"
        doAssert closedIn(st.logFile), "the session log has no Closed line for a file the closer held"

    block quitPosted:
      # mkClosed is already posted, and not drained, when quit writes the log.
      withFixtures fx:
        let path = fx.dir / "posted.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        var s = st.settings
        s.files.prepareNext = false
        st.apply Command(kind: ckSettings, settings: s)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and mapped(path))
        st.holdCloser(true)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
        st.logTo(fx.dir)
        st.holdCloser(false)
        doAssert waitUntil(not mapped(path) and st.mailWaiting),
          "the closer did not post the release"
        discard st.shutdown()
        doAssert closedIn(st.logFile), "the session log has no Closed line for a release already posted"

    proc closedCount(st: AppState; name: string): int =
      let line = "Closed " & name & "."
      for e in st.log:
        if e.text == line: inc result

    proc closingFile(st: var AppState; path: string) =
      var s = st.settings
      s.files.prepareNext = false
      st.apply Command(kind: ckSettings, settings: s)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and mapped(path))
      st.holdCloser(true)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
      doAssert st.isClosing(path) and mapped(path)

    proc reopenWhileHeld(kind: CommandKind) =
      # Opened again (Show File, Open or Show Trace) while the closer holds the file: it opens,
      # and the release that follows says no Closed and leaves no closing entry.
      withFixtures fx:
        let path = fx.dir / "again.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        st.closingFile(path)
        case kind
        of ckOpen: st.apply Command(kind: ckOpen, paths: @[path])
        of ckShowTrace:
          st.apply Command(kind: ckShowTrace, panel: MainPanel, path: path, traceIndex: 0,
            recordIndex: -1)
        else: st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.sessions.len == 1 and st.sessions[0].path == path,
          "the reopen did not open (" & $kind & ")"
        doAssert st.isClosing(path) and mapped(path)
        st.holdCloser(false)
        doAssert waitUntil(st.mailWaiting), "the closer did not post the release"
        discard st.drainInbox()
        doAssert st.closedCount("again.sgy") == 0, "Closed was said for a file open again"
        doAssert not st.isClosing(path), "the released entry was left (" & $kind & ")"
        doAssert st.sessions.len == 1 and mapped(path)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.closedCount("again.sgy") == 1 and not mapped(path) and
          not st.isClosing(path)), "Closed was not said for the second close"
        discard st.shutdown()

    block reopenHeld:
      for kind in [ckShowFile, ckOpen, ckShowTrace]: reopenWhileHeld(kind)

    block secondMap:
      # A second session already mapped (the open was not the public command) must keep
      # "Closed" unsaid until that session is closed too.
      withFixtures fx:
        let path = fx.dir / "second.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        st.closingFile(path)
        privateAccess(AppState)
        privateAccess(Pending)
        let job = st.jobs.submit(JobSpec(title: "Open second.sgy", lane: jlInteractive,
          reads: @[path]), openFileWork(path, st.inbox.poster,
          indexCacheFile(st.indexCache, path)))
        st.opening.add Pending(job: job, path: path, panel: MainPanel,
          surveyOpen: new SurveyOpen)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
          st.panel(MainPanel).laidOut), "the second open was not laid out"
        doAssert mapped(path) and st.isClosing(path)
        st.holdCloser(false)
        doAssert waitUntil(st.mailWaiting), "the closer did not post the first release"
        discard st.drainInbox()
        doAssert st.closedCount("second.sgy") == 0,
          "Closed was said while a session still maps the file"
        doAssert not st.isClosing(path) and st.sessions.len == 1 and mapped(path)
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.closedCount("second.sgy") == 1 and not mapped(path) and
          not st.isClosing(path)), "Closed was not said once no session mapped the file"
        discard st.shutdown()

    proc closingOf(st: AppState; path: string): int =
      privateAccess(AppState)
      privateAccess(Pending)
      for p in st.closing:
        if p.path == path: inc result

    proc twoHeld(quietSecond: bool) =
      # Close, Show File again, then a second close, with the closer holding both.
      # One release drops the oldest entry and says nothing; the second says Closed
      # only when that close was explicit.
      withFixtures fx:
        let path = fx.dir / (if quietSecond: "quiet.sgy" else: "two.sgy")
        let other = fx.dir / "other.sgy"
        copyFile(fx.surveySegy, path)
        if quietSecond: copyFile(fx.surveySegy, other)
        var st = initAppState()
        st.closingFile(path)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
          st.panel(MainPanel).laidOut), "the file was not shown again"
        doAssert st.closingOf(path) == 1 and st.isClosing(path) and mapped(path)
        if quietSecond:
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
          doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == other and
            st.jobs.active.len == 0), "stepping away did not show the other file"
        else:
          st.apply Command(kind: ckClose, file: st.sessions[0].id)
          doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0),
            "the second close did not end"
        doAssert st.closingOf(path) == 2 and mapped(path),
          "the closer does not hold two mappings"
        privateAccess(AppState)
        st.holdCloser(false)
        # Take the closer's two releases one at a time even if both have arrived.
        var releases: seq[Msg] = @[]
        doAssert waitUntil(block:
          var mail: seq[Msg] = @[]
          st.inbox.drainInto(mail)
          for msg in mail.mitems:
            if msg.kind == mkClosed and msg.closedPath == path:
              releases.add move msg
            else:
              st.heldMail.add move msg
          releases.len >= 2), "the closer did not post both releases"
        doAssert releases.len == 2, "the closer posted more than two releases"
        let name = path.extractFilename
        st.heldMail.add releases[0]
        discard st.drainInbox()
        doAssert st.closedCount(name) == 0, "the first release said Closed"
        doAssert st.closingOf(path) == 1 and st.isClosing(path),
          "the first release left no entry"
        st.heldMail.add releases[1]
        discard st.drainInbox()
        if quietSecond:
          doAssert st.closedCount(name) == 0, "a quiet second close said Closed"
        else:
          doAssert st.closedCount(name) == 1, "the second release did not say Closed"
        doAssert st.closingOf(path) == 0 and not st.isClosing(path), "a closing entry was left"
        doAssert not mapped(path), "the closer left the file mapped"
        let said = st.closedCount(name)
        discard st.shutdown()
        doAssert st.closedCount(name) == said, "a later release said Closed again"

    block twoMappings:
      twoHeld(false)
      twoHeld(true)

    install()

    proc prepareWhileClosing(inFlight: bool) =
      # The release of b comes while a is shown and b is being prepared or already prepared.
      withFixtures fx:
        let folder = fx.dir / "prep"
        createDir(folder)
        let a = folder / "a.sgy"
        let b = folder / "b.sgy"
        copyFile(fx.surveySegy, a)
        copyFile(fx.surveySegy, b)
        var st = initAppState(watchEvery = initDuration(hours = 1))
        st.apply Command(kind: ckBrowse, paths: @[folder], showFirst: true)
        doAssert st.settle(not st.fileList.scanning and st.panel(MainPanel).laidOut),
          "the first file was not shown"
        let bPath = canonical(b)
        st.holdCloser(true)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == bPath and
          st.panel(MainPanel).laidOut and st.jobs.active.len == 0), "b was not shown"
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0 and
          st.isClosing(bPath)), "b was not closing"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == canonical(a) and
          st.panel(MainPanel).laidOut), "a was not shown again"
        st.apply Command(kind: ckView, panel: MainPanel,
          view: fitAll(st.panel(MainPanel).layout, 800, 600))
        doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0 and st.jobs.active.len == 0),
          "a has no tile"
        doAssert st.closingOf(bPath) == 1 and mapped(bPath)
        if inFlight: fault(bPath, fkHang, {foMapped})
        try:
          st.apply Command(kind: ckPrepare, panel: MainPanel, path: b)
          if inFlight:
            doAssert waitUntil(hung() >= 1), "the prepare job was not held"
            doAssert not st.hasPrepared(bPath), "b was already prepared"
          else:
            doAssert st.settle(st.hasPrepared(bPath)), "b was not prepared ahead"
          st.holdCloser(false)
          doAssert st.settle(not st.isClosing(bPath)), "the released entry was left"
          if inFlight:
            doAssert st.closedCount("b.sgy") == 0,
              "Closed was said while a prepare of the file was in flight"
          else:
            doAssert st.closedCount("b.sgy") == 0, "Closed was said for a file prepared ahead"
        finally:
          if inFlight: release(bPath)
        doAssert st.settle(st.hasPrepared(bPath)), "the prepared file was dropped"
        doAssert mapped(bPath), "the prepared file was not mapped"
        discard st.shutdown()

    block preparedAhead:
      prepareWhileClosing(false)

    block prepareInFlight:
      prepareWhileClosing(true)

    block reopenInFlight:
      # The release comes while an open of the path is still in flight (held in the file
      # system): no Closed, the entry dropped; the open then lays the file out.
      withFixtures fx:
        let path = fx.dir / "flight.sgy"
        copyFile(fx.surveySegy, path)
        var st = initAppState()
        st.closingFile(path)
        fault(path, fkHang)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert waitUntil(hung() >= 1), "the open was not held"
        st.holdCloser(false)
        doAssert st.settle(not st.isClosing(path)), "the released entry was left"
        doAssert st.closedCount("flight.sgy") == 0,
          "Closed was said while an open of the file was in flight"
        fault(path, fkNone)
        release(path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
          "the open in flight was not laid out"
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.closedCount("flight.sgy") == 1 and not mapped(path))
        discard st.shutdown()

    block quitDiskSlow:
      # The disk thread does not end within the quit's limit (the session log's own write is
      # slow), so nothing is added to the log after it: a release already posted must be taken
      # before the log is handed over. The slow write still ends, with what it was handed.
      withFixtures fx:
        let path = fx.dir / "held.sgy"
        copyFile(fx.surveySegy, path)
        let logs = fx.dir / "logs"
        createDir(logs)
        var st = initAppState()
        st.closingFile(path)
        # (the log is opened first at the quit, and that open is slow)
        fault(logs, fkDelay, {foOpen}, delay = initDuration(milliseconds = 1500))
        st.logTo(logs)
        st.holdCloser(false)
        doAssert waitUntil(not mapped(path) and st.mailWaiting),
          "the closer did not post the release"
        let ended = st.shutdown(diskLimit = initDuration(milliseconds = 300))
        doAssert not ended, "the disk thread ended within the quit's limit"
        doAssert waitUntil(closedIn(st.logFile), initDuration(seconds = 5)),
          "the session log has no Closed line when the disk thread did not end"
        fault(logs, fkNone)
    setFsHook(nil)

when isMainModule:
  main()
