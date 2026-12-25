## Seismic files opened at the same moment through the program's own open
## (`core/seismicopen`). parseSEG's copies of two multiplexed SEG-D files can get one name on
## two threads, and one file then reads the other's samples: those opens take turns, all others
## go on at once.
##
## Seen to fail, each guard of `core/seismicopen` removed alone:
## - the turn itself: `filesOpenedAtOnceKeepTheirSamples` ("of 400 opens 12 read the other
##   file's samples and 3 failed"), and `onlyMultiplexedFilesWait` ("waited [false, false,
##   false]");
## - the copy refused out of turn (`refused.demuxDir`): "waited [true, true, false]";
## - the turn given up in a `finally`: "a cancelled open kept the turn";
## - the cancel looked for while waiting: "waited [false, false, false]", when the open
##   that holds the turn gives up after `HoldMs`;
## - an open's own `IOError` raised again: "a file cut while it was opened";
## - an unreadable head left to the open: "no head";
## - the worker assertion: "expected raising 'AssertionDefect'";
## - in `mayBeMultiplexed`, the label ("8015"), no bytes ("a file that could not be read"), the
##   standard asked for ("read as SEG-2"), a short header ("a header cut short") and a table of
##   contents ("a table of contents").
## With `openSeismic` called in `core/references`, `oneModuleOpensFiles` names that file.

import std/[assertions, atomics, locks, monotimes, os, sequtils, strutils, times]
import parseSEG
from parseSEG/segd/demux import demultiplexSegd
import viewSEG/core/[filejobs, filesystem, seismicopen, session, threads]
import utils/[fixtures, reopenfiles]

const
  Openers = 8
  OpensEach = 50
  WakeUs = 200
  HoldMs = 3_000 ## long past what a test needs: a wait that cannot be cancelled ends then
  SrcDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"
  LibraryOpens = ["openSeismic", "copyWithGeometry", "convertWithGeometry", "convertFile",
    "convertJoined", "convertToSeg2", "convertSeg2ToSegd", "importHeaders"]
    ## parseSEG's calls that open a seismic file by its path to read it

type
  Gate = object
    ## Lets `Openers` threads through together, again and again. They sleep until all are
    ## there (a busy wait takes the processor from the thread the others wait for), then go on
    ## at `go`, a moment later, when all are awake.
    lock: Lock
    all: Cond
    waiting, round: int
    go: MonoTime

  Race = object
    ## Two files that every thread opens in turn, all threads at the same moment.
    files: array[2, string]
    wanted: array[2, seq[float32]]
    start: Gate
    names, wrong, failed: Atomic[int]

  Holder = object
    ## An open of `path` that stays in parseSEG until `letGo`, `HoldMs` at most.
    path: string
    inside, letGo, opened: Atomic[bool]

proc meet(g: var Gate) =
  var go: MonoTime
  withLock g.lock:
    let round = g.round
    inc g.waiting
    if g.waiting == Openers:
      g.waiting = 0
      inc g.round
      g.go = getMonoTime() + initDuration(microseconds = WakeUs)
      broadcast g.all
    else:
      while g.round == round: wait(g.all, g.lock)
    go = g.go
  while getMonoTime() < go: cpuRelax()

proc samplesOf(file: SeismicFile): seq[float32] =
  let rows = file.readTraces(0 ..< file.len)
  result = @[]
  for row in 0 ..< rows.shape[0]:
    for i in 0 ..< rows.shape[1]: result.add float32(rows[row, i])

proc openInStep(race: ptr Race) {.thread.} =
  # The library's counter is each thread's own: opens in step make the same names.
  {.cast(gcsafe).}:
    let me = race.names.fetchAdd(1)
    for i in 0 ..< OpensEach:
      let which = (me + i) mod 2
      race.start.meet()
      try:
        let s = openSession(race.files[which])
        if samplesOf(s.filePtr[]) != race.wanted[which]: race.wrong.atomicInc
        discard s.close()
      except CatchableError:
        race.failed.atomicInc

proc runRace(files: array[2, string]) =
  var race = Race(files: files)
  for i, path in files:
    var f = openSeismicFile(path)
    doAssert f.demuxPath.len > 0, "not read from a demultiplexed copy: " & path
    race.wanted[i] = samplesOf(f)
    f.close()
  doAssert race.wanted[0].len > 0 and race.wanted[0].len == race.wanted[1].len
  doAssert race.wanted[0] != race.wanted[1]
  initLock race.start.lock
  initCond race.start.all
  defer:
    deinitCond race.start.all
    deinitLock race.start.lock
  var threads: array[Openers, Thread[ptr Race]]
  for t in threads.mitems: createThread(t, openInStep, addr race)
  joinThreads(threads)
  doAssert race.wrong.load == 0 and race.failed.load == 0, "of " & $(Openers * OpensEach) &
    " opens " & $race.wrong.load & " read the other file's samples and " & $race.failed.load &
    " failed"

proc holdOpen(h: ptr Holder) {.thread.} =
  let progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    h.inside.store true
    var ms = 0
    while not h.letGo.load and ms < HoldMs:
      sleep 1
      inc ms
    true
  try:
    var f = openSeismicFile(h.path, progress = progress)
    h.opened.store f.len > 0
    f.close()
  except CatchableError:
    discard

proc refuseWait(done, total: int64): bool {.gcsafe, raises: [].} =
  ## Goes on with an open, and cancels one that has to wait its turn (0 of 0).
  total > 0

proc opensAtOnce(path: string): bool =
  ## Whether `path` opens without waiting for another open.
  try:
    var f = openSeismicFile(path, progress = refuseWait)
    result = f.len > 0
    f.close()
  except SegCancelledError:
    result = false

proc head(code: int; label = false): seq[byte] =
  ## The start of a SEG-D file of format `code`.
  result = @[]
  if label: result.add SegdStorageUnitLabel(storageUnitSeqNum: "1", revision: "SD1.0",
    structure: "RECORD").encoded
  result.add SegdGeneralHeader1(fileNumber: 12, formatCode: code, year: 85,
    julianDay: 123).encoded
  result.setLen result.len + 512

func libraryOpens(text: string): seq[string] =
  ## The names of `LibraryOpens` that the code of Nim source `text` uses, however Nim lets
  ## them be written. A name in a comment is none.
  func same(name: string): string = name[0] & name[1 .. ^1].replace("_", "").toLowerAscii
  result = @[]
  let words = text.replace("_", "").toLowerAscii
  var named = false
  for name in LibraryOpens: named = named or name.toLowerAscii in words
  let lines = if named: text.splitLines else: @[] # (most sources name none: a quick look)
  for line in lines:
    for (word, isSep) in line.split('#')[0].tokenize(AllChars - IdentChars):
      if not isSep:
        for name in LibraryOpens:
          if same(word) == same(name): result.add name

proc main*() =
  let fx = newFixtures()
  defer: fx.remove()
  let mux = [fx.dir / "a.sgd", fx.dir / "b.sgd"]
  for i, path in mux: writeMux(path, lowBits = uint8(i * 0x40))
  let plain = fx.dir / "plain.sgd"
  doAssert not demultiplexSegd(mux[0], plain).hasErrors

  block filesOpenedAtOnceKeepTheirSamples:
    runRace(mux)

  block onlyMultiplexedFilesWait:
    let segy = fx.oneTraceSegy()
    let labelled = fx.dir / "labelled.sgd"
    let label = head(15, label = true)
    var bytes = newString(128)
    for i in 0 ..< 128: bytes[i] = char(label[i])
    writeFile(labelled, bytes & readFile(mux[1]))
    # The first header of this one does not tell: its second record is multiplexed.
    let mixed = fx.dir / "mixed.sgd"
    writeFile(mixed, readFile(plain) & readFile(mux[1]))
    doAssert opensAtOnce(labelled)
    var f = openSeismicFile(mixed)
    doAssert f.demuxPath.len > 0 and f.len == 8, "not read from a demultiplexed copy"
    f.close()
    var h = Holder(path: mux[0])
    var t: Thread[ptr Holder]
    createThread(t, holdOpen, addr h)
    while not h.inside.load: sleep 1
    let
      others = opensAtOnce(plain) and opensAtOnce(segy)
      waits = [not opensAtOnce(mux[1]), not opensAtOnce(labelled), not opensAtOnce(mixed)]
    h.letGo.store true
    joinThread t
    doAssert others, "a file that is not multiplexed waited"
    doAssert waits == [true, true, true], "multiplexed, behind a label, in a later record: " &
      "waited " & $waits
    doAssert h.opened.load
    doAssert opensAtOnce(mux[1]), "a cancelled wait or the open before it kept the turn"

  block aCancelAndAFailureLetGo:
    doAssertRaises SegCancelledError:
      discard openSeismicFile(mux[0],
        progress = proc (done, total: int64): bool {.gcsafe, raises: [].} = false)
    doAssert opensAtOnce(mux[1]), "a cancelled open kept the turn"
    doAssertRaises IOError:
      discard openSeismicFile(mux[0], opts = OpenOptions(demuxDir: fx.dir / "missing"))
    doAssert opensAtOnce(mux[1]), "a failed open kept the turn"

  block theFirstFailureIsTheAnswer:
    when not defined(windows): # (a mapped file cannot be cut there)
      let cut = fx.oneTraceSegy()
      let start = readFile(cut)[0 ..< 3600]
      var error = ""
      try:
        discard openSeismicFile(cut, progress = proc (done, total: int64): bool {.gcsafe,
            raises: [].} =
          try: writeFile(cut, start)
          except IOError: discard
          true)
      except IOError as e:
        error = e.msg
      doAssert "cut short" in error, "a file cut while it was opened: \"" & error & "\""

  block aHeadThatCannotBeReadIsLeftToTheOpen:
    setFsHook proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
      if op == foRead and path.endsWith("plain.sgd"): raise newException(OSError, "no head")
    defer: setFsHook nil
    doAssert opensAtOnce(plain)

  block aDatabaseFileIsRefused:
    let db = fx.dir / "records.vsdb"
    writeFile(db, readFile(plain))
    var error = ""
    try: discard openSeismicFile(db, opts = OpenOptions(kind: skSegd))
    except IOError as e: error = e.msg
    doAssert "database file" in error, "a database file was opened"

  block theUiThreadDoesNotOpen:
    when ThreadGuards:
      markUiThread()
      defer: markWorkerThread()
      doAssertRaises AssertionDefect: discard openSeismicFile(plain)

  block theFirstHeaderTells:
    for code in [15, 22, 24, 36, 38, 42, 44, 48, 58]:
      doAssert mayBeMultiplexed(head(code), skSegd), $code
      doAssert mayBeMultiplexed(head(code, label = true)), $code & " behind a label"
      doAssert not mayBeMultiplexed(head(8000 + code), skSegd), $(8000 + code)
      doAssert not mayBeMultiplexed(head(8000 + code, label = true)), $(8000 + code)
    doAssert mayBeMultiplexed(head(15)), "not detected"
    doAssert mayBeMultiplexed([]), "a file that could not be read"
    doAssert not mayBeMultiplexed([], skSeg2), "read as SEG-2"
    doAssert mayBeMultiplexed(head(8058, label = true)[0 ..< 140]), "a header cut short"
    doAssert mayBeMultiplexed(head(1234), skSegd), "an unknown format"
    doAssert not mayBeMultiplexed(head(15), skSegy), "read as SEG-Y"
    var toc = newSeq[byte](512)
    for i, c in TocIdentifier: toc[i] = byte(c)
    doAssert not mayBeMultiplexed(toc), "a table of contents"

  block oneModuleOpensFiles:
    doAssert libraryOpens("f = open_seismic p\n`openSeismic`(p); parseSEG.convertFile(a, b)") ==
      @["openSeismic", "openSeismic", "convertFile"]
    doAssert libraryOpens("w = openSeismicWriter(p) # openSeismic\nopenSeismicFile(p)").len == 0
    var users: seq[string] = @[]
    for path in walkDirRec(SrcDir):
      if path.endsWith(".nim"):
        for name in libraryOpens(readFile(path)):
          users.add path.relativePath(SrcDir, '/') & ": " & name
    doAssert users.deduplicate == @["core/seismicopen.nim: openSeismic"],
      "only core/seismicopen opens a seismic file through parseSEG: " & users.join(", ")

when isMainModule: main()
