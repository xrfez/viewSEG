## This run's messages as plain text in the project's Logs folder: one new file
## each start of the program (a relaunch into a project is a start),
## `<project folder>/Logs/messages-<start time>.txt`, the start time in UTC
## ("messages-2026-12-09T05-01-22Z.txt"). Each message is appended as one line
## (`fileLine`), in order, the messages said before the project was open first;
## the file is never rewritten, and an earlier start's file is left alone (two
## starts in one second: the second file is `...Z-2.txt`).
##
## The UI thread only hands the new entries over, by serial (`since`), at most
## every `HandEvery` (and at the quit, all), to the disk thread (`core/diskio`),
## which appends and flushes. An entry handed over is written even when the log
## drops it later; one the log dropped before it was handed over is counted in a
## line of its own; none is written twice. A file that cannot be written is said
## once, and nothing more is written to it this run: the program goes on.

import std/[monotimes, os, times]
import ../[diskio, log]

const
  LogsFolderName* = "Logs" ## the project's folder of the messages files
  MessagesFilePrefix* = "messages-"
  MessagesFileSuffix* = ".txt"
  HandEvery* = initDuration(seconds = 1)
    ## the least time between two hand-overs, but at the quit

type
  MessageFile* = object
    ## This run's messages file; none until `arm` and an open project.
    start: Time  ## when the program started; names the file
    armed: bool  ## the run writes one (the program does; tests choose)
    path: string ## where, once a project is open; "" before
    handed: int  ## the serial of the next entry to hand over
    at: MonoTime ## when entries were handed over last

proc messagesFileName*(start: Time): string =
  ## The name of the messages file of a run that started at `start`:
  ## "messages-2026-12-09T05-01-22Z.txt" (UTC). Names sort by start.
  MessagesFilePrefix & start.utc.format("yyyy-MM-dd'T'HH-mm-ss'Z'") & MessagesFileSuffix

proc arm*(mf: var MessageFile; start = getTime()) =
  ## From now on, the run's messages go to a messages file named by `start`, in
  ## the project open first (`handOver`), from the run's first message on.
  mf.start = start
  mf.armed = true

proc started*(mf: MessageFile): string =
  ## The program's ISO-8601 UTC start time with nine fractional digits, or "" until `arm`.
  if mf.armed: mf.start.utc.format("yyyy-MM-dd'T'HH:mm:ss.fffffffff'Z'") else: ""

func path*(mf: MessageFile): lent string {.inline.} =
  ## The file asked for (the disk thread adds `-2` when a file has the name);
  ## "" before a project is open, or when the run writes none.
  mf.path

proc handOver*(mf: var MessageFile; projectDir: string; log: MessageLog; disk: DiskIo;
    now = getMonoTime(); force = false) =
  ## Hands the entries of `log` not handed over yet to `disk` to append, when
  ## `HandEvery` has passed since the last time or with `force` (the quit, a
  ## test). The first, once `projectDir` (the project open) is not "", starts
  ## the file in its Logs folder; it stays there for the run.
  if not mf.armed or mf.handed == log.nextSerial: return
  if mf.path.len == 0:
    if projectDir.len == 0: return
    mf.path = projectDir / LogsFolderName / messagesFileName(mf.start)
  if not force and now - mf.at < HandEvery: return
  mf.at = now
  var text = ""
  let first = log.nextSerial - log.len
  if mf.handed < first:
    text.add "(" & $(first - mf.handed) & " messages were dropped before they " &
      "could be written)\n"
  var entries = newSeqOfCap[LogEntry](log.nextSerial - max(mf.handed, first))
  for e in log.since(mf.handed):
    entries.add e
  mf.handed = log.nextSerial
  disk.append(mf.path, text, "this run's messages", entries, fresh = true)
