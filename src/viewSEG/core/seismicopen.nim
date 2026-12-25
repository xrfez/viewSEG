## Opens seismic files by path: the one call of parseSEG's `openSeismic` in the program.
##
## parseSEG reads a multiplexed SEG-D file from a temporary demultiplexed copy, whose name is
## made of the process id, the time and a counter each thread keeps for itself. Two threads can
## make the same name at the same moment: one file then reads the other's samples, with no
## error. Such opens take turns here (`copyTurn`); every other file is opened at once.
##
## This goes with the parseSEG release that names its copies at random. When `atlas.lock` holds
## that release, remove `copyTurn`, `takeTurn`, `readHead`, `mayBeMultiplexed` and the refused
## copy of `openSeismicFile`, which is then `openSeismic(path, keys, progress, opts)` alone, and
## the parts of `tests/tdemuxopen.nim` that name them.

import std/[locks, options, os, strutils]
import parseSEG
import parseSEG/segd/blocks
import filesystem, threads

const
  HeadBytes = 8192               ## what parseSEG tells the standard from
  LabelBytes = 128               ## a SEG-D storage unit label
  TurnPollMs = 5                 ## between two looks at the turn, each of which asks for a cancel
  CopyPrefix = "parseseg_demux_" ## how parseSEG's name of a copy starts

var copyTurn: Lock
  ## Held while parseSEG makes and opens a demultiplexed copy. It cannot deadlock: its holder
  ## runs only parseSEG's open and the caller's progress callback, and no thread opens a file
  ## while it holds a lock that those two take.
initLock copyTurn

proc readHead(path: string): seq[byte] {.raises: [IOError].} =
  ## The first `HeadBytes` of `path`; empty when they cannot be read, which the open then
  ## reports in its own words.
  result = @[]
  var f: File
  if fs.open(f, path):
    try:
      result.setLen HeadBytes
      result.setLen fs.readBuffer(f, path, addr result[0], HeadBytes)
    except IOError:
      result.setLen 0
    finally:
      close(f)

func mayBeMultiplexed*(head: openArray[byte]; kind = skUnknown): bool =
  ## Whether the file that starts with `head` is multiplexed SEG-D by the format code of its
  ## first General Header, behind a storage unit label too, or cannot be told. `kind` is the
  ## standard it is read as; `skUnknown` detects it.
  if head.len == 0:
    result = kind in {skUnknown, skSegd}
  else:
    let standard = if kind == skUnknown: detectKind(head) else: kind
    if standard != skSegd or isTocFile(head):
      result = false # (only Rev 3 has a table of contents, and it has no multiplexed formats)
    else:
      let at = if isStorageUnitLabel(head): LabelBytes else: 0
      if head.len < at + SegdBlockSize:
        result = true
      else:
        let gh = decodeBlock[SegdGeneralHeader1](head.toOpenArray(at, at + SegdBlockSize - 1))
        result = toSegdFormat(gh.formatCode).isNone

proc takeTurn(progress: Progress) =
  ## Waits for `copyTurn`. Raises `SegCancelledError`, without the turn, when `progress`
  ## returns false meanwhile.
  if progress == nil:
    acquire copyTurn
  else:
    while not tryAcquire(copyTurn):
      if not progress(0, 0):
        raise newException(SegCancelledError, "cancelled while another file was opened")
      sleep TurnPollMs

proc openSeismicFile*(path: string; keys = false; progress: Progress = nil;
    opts = OpenOptions()): SeismicFile {.gcsafe.} =
  ## parseSEG's `openSeismic`, with multiplexed SEG-D files opened one at a time in the whole
  ## program. `progress` is also called with 0 of 0 while such an open waits for another, and
  ## cancels the wait. Worker-only: it reads the file. Raises as `openSeismic` does, and
  ## `IOError` for a database file (`fs.refuseDbFile`).
  assertWorkerThread()
  # parseSEG's record sources are objects with methods, which Nim cannot prove GC-safe. An open
  # touches no global GC'd memory: parseSEG's viewer guide opens files on a job thread.
  {.cast(gcsafe).}:
    var alone = mayBeMultiplexed(readHead(path), opts.kind)
    if not alone:
      # A later record can be multiplexed though the first is not. No file can be made below
      # the seismic file itself, so parseSEG cannot make its copy here, out of turn.
      var refused = opts
      refused.demuxDir = path
      try:
        result = openSeismic(path, keys, progress, refused)
      except IOError as e:
        if path / CopyPrefix notin e.msg: raise
        alone = true
    if alone:
      takeTurn(progress)
      try:
        result = openSeismic(path, keys, progress, opts)
      finally:
        release copyTurn
