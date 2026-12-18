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
## Linux only: it reads the process's maps and descriptors in /proc.

import std/[os, strutils, times]
import viewSEG/core/state
import utils/[fixtures, waiting]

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


when isMainModule:
  main()
