## This run's messages in the project's Logs folder: a run's messages, those said before the
## project was open first, land in order in a new Logs/messages-<start>.txt, one line each
## (`fileLine`); a second start makes a second file, also in the same second, and leaves the
## first alone; the file is only appended to (it grows, its earlier bytes stay); a file that
## cannot be written is said once, however many messages follow, and the run goes on; a run
## that does not ask for it writes none. The hand-over: at most every `HandEvery`, all at the
## quit; an entry handed over is written once, one the log dropped first is counted.
##
## Seen to fail: with `persist` and `flushFiles` not handing over, `oneRun` found no messages
## file; with the shutdown's hand-over left out, `oneRun`'s file did not grow by the last
## message; with `appendTo` trying a failed file again, `saidOnce` got 4 warnings; with the
## fresh name left out of the first append, `twoStarts` found one file holding both runs;
## with `handOver` starting before a project is open, `oneRun`'s file was Logs/ in the working
## folder; with the hand-over not waiting `HandEvery`, `notTooOften` found the second message
## written early; with `HandEvery` at 250 ms, `notTooOften` found the second message written
## at 500 ms; with no line for the dropped entries, `dropped` found none; with `handOver`
## not looking at `arm`, `notArmed` found a Logs folder.

import std/[algorithm, monotimes, os, sequtils, strutils, times]
import viewSEG/core/[diskio, inbox, log, state, threads]
import viewSEG/core/app/messagefile
import utils/waiting

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string; start = getTime(); logs = ""): AppState =
  ## A run whose settings folder is `config`, writing its messages file as the program does,
  ## in its default project; with `logs`, its session log there too.
  result = initAppState()
  if logs.len > 0: result.logTo(logs)
  result.logToProject(start)
  result.report(sevInfo, "test", "before the project")
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0),
    "the default project was not opened"

proc messageFiles(project: string): seq[string] =
  for kind, f in walkDir(project / LogsFolderName):
    if f.extractFilename.startsWith(MessagesFilePrefix): result.add f
  result.sort()

proc main*() =
  markUiThread()
  let tmp = getTempDir() / ("viewseg_tmessagefile_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block name:
    let at = parse("2026-12-09 05:01:22", "yyyy-MM-dd HH:mm:ss", utc()).toTime
    doAssert messagesFileName(at) == "messages-2026-12-09T05-01-22Z.txt", messagesFileName(at)

  block oneRun:
    var st = start(tmp / "one")
    let project = st.project.dir
    doAssert st.messagesFile.startsWith(project / LogsFolderName / MessagesFilePrefix),
      st.messagesFile
    st.report(sevWarning, "frame", "two lines\nof text")
    st.flushFiles()
    let files = messageFiles(project)
    doAssert files.len == 1, $files
    let early = readFile(files[0])
    let lines = early.splitLines
    doAssert lines[0].endsWith("info     [test] before the project"), lines[0]
    discard parse(lines[0][0 ..< 23], "yyyy-MM-dd HH:mm:ss'.'fff") # a time first
    let at = lines.find("    of text")
    doAssert at > 0 and lines[at - 1].endsWith("warning  [frame] two lines"), $lines
    var pos = 0 # every entry of the log, in order, and nothing more
    for e in st.log:
      for l in fileLine(e).splitLines:
        if l.len > 0:
          while pos < lines.len and lines[pos] != l: inc pos
          doAssert pos < lines.len, "missing or out of order: " & l
          inc pos
    doAssert lines.countIt(it.len > 0 and not it.startsWith("    ")) == st.log.len, early
    # only appended: it grows, and what was there stays
    st.report(sevError, "x", "the last thing said")
    st.shutdown() # no persist after the report: shutdown hands it over
    let later = readFile(files[0])
    doAssert later.len > early.len and later.startsWith(early), later
    doAssert later.endsWith("error    [x] the last thing said\n"), later

  block twoStarts:
    let at = getTime()
    var first = start(tmp / "two", at)
    let project = first.project.dir
    first.flushFiles()
    first.shutdown()
    let firstFiles = messageFiles(project)
    doAssert firstFiles.len == 1, $firstFiles
    let firstText = readFile(firstFiles[0])
    var second = start(tmp / "two", at) # the same second: a file of its own
    second.report(sevInfo, "test", "the second run")
    second.flushFiles()
    second.shutdown()
    let files = messageFiles(project)
    doAssert files.len == 2, $files
    doAssert readFile(firstFiles[0]) == firstText, "the first run's file was changed"
    let other = if files[0] == firstFiles[0]: files[1] else: files[0]
    doAssert other.endsWith("-2" & MessagesFileSuffix), other
    doAssert "the second run" in readFile(other)
    doAssert "the second run" notin firstText

  block saidOnce:
    # Logs is a file: the messages file cannot be made. Said once, with the session log
    # appended to in between, and the run goes on writing its session log.
    let config = tmp / "said"
    var st = start(config, logs = tmp / "saidlogs")
    let project = st.project.dir
    st.shutdown()
    removeDir(project / LogsFolderName)
    writeFile(project / LogsFolderName, "a file, not a folder")
    st = start(config, logs = tmp / "saidlogs")
    for i in 0 ..< 3:
      st.report(sevInfo, "test", "message " & $i)
      st.flushFiles()
      discard st.drainInbox()
    let said = st.log.toSeq.filterIt(it.text.startsWith("Could not write this run's messages"))
    doAssert said.len == 1, $said.mapIt(it.text)
    doAssert "Messages window" in said[0].text and project / LogsFolderName in said[0].text,
      said[0].text
    doAssert "message 2" in readFile(st.logFile), "the session log stopped"
    st.shutdown()

  block beforeProject:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    var log = initMessageLog()
    var mf = MessageFile()
    mf.arm()
    log.add(sevInfo, "test", "said at the start")
    let here = getCurrentDir()
    setCurrentDir(tmp)
    mf.handOver("", log, d, force = true) # no project yet: nothing written
    d.flush()
    setCurrentDir(here)
    doAssert not dirExists(tmp / LogsFolderName), "written before a project was open"
    doAssert mf.path == ""
    log.add(sevInfo, "test", "said in the project")
    mf.handOver(tmp / "early", log, d, force = true)
    d.flush()
    let lines = readFile(mf.path).splitLines
    doAssert lines.len == 3 and lines[0].endsWith("said at the start") and
      lines[1].endsWith("said in the project"), $lines
    d.stop()

  block notTooOften:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    var log = initMessageLog()
    var mf = MessageFile()
    mf.arm()
    let t0 = getMonoTime()
    log.add(sevInfo, "test", "first")
    mf.handOver(tmp / "often", log, d, t0)
    log.add(sevInfo, "test", "second")
    mf.handOver(tmp / "often", log, d, t0 + initDuration(milliseconds = 100))
    d.flush()
    doAssert "second" notin readFile(mf.path), "handed over again within HandEvery"
    mf.handOver(tmp / "often", log, d, t0 + initDuration(milliseconds = 500))
    d.flush()
    doAssert "second" notin readFile(mf.path), "handed over again within a second"
    mf.handOver(tmp / "often", log, d, t0 + HandEvery)
    d.flush()
    doAssert readFile(mf.path).count("second") == 1
    mf.handOver(tmp / "often", log, d, force = true) # nothing new: nothing written twice
    d.flush()
    doAssert readFile(mf.path).count("first") == 1
    d.stop()

  block dropped:
    let box = initInbox()
    var d = newDiskIo(box.poster)
    var log = initMessageLog(capacity = 5)
    var mf = MessageFile()
    mf.arm()
    for i in 0 ..< 3: log.add(sevInfo, "test", "early " & $i)
    mf.handOver(tmp / "dropped", log, d, force = true)
    for i in 0 ..< 8: log.add(sevInfo, "test", "late " & $i) # drops the early ones and 3 late
    mf.handOver(tmp / "dropped", log, d, force = true)
    d.flush()
    let lines = readFile(mf.path).splitLines
    doAssert lines.len == 10, $lines # 3 early, the note, 5 late, the final line break
    doAssert lines[2].endsWith("early 2") and lines[4].endsWith("late 3"), $lines
    doAssert lines[3] == "(3 messages were dropped before they could be written)", lines[3]
    doAssert lines.countIt("early 0" in it) == 1
    d.stop()

  block notArmed:
    var st = initAppState()
    st.rememberFilesIn(tmp / "quiet")
    st.keepDefaultProjectIn(tmp / "quiet")
    st.openDefaultProject()
    doAssert st.settled(st.inProject and st.jobs.active.len == 0)
    st.report(sevInfo, "test", "said")
    st.flushFiles()
    doAssert not dirExists(st.project.dir / LogsFolderName), "a test's run wrote Logs"
    doAssert st.messagesFile == ""
    st.shutdown()

  removeDir(tmp)

when isMainModule:
  main()
