## Multiplexed SEG-D files can be opened together through `core/seismicopen`,
## including behind a storage unit label and after a demultiplexed record.
## With the old open lock restored, `multiplexedFilesOpenTogether` failed because
## the second multiplexed file had to wait.
## Without `fs.refuseDbFile`, "a database file was opened". Without the worker guard,
## "expected raising 'AssertionDefect'".
## With `openSeismic` called in `core/references`, `oneModuleOpensFiles` names that file.

import std/[assertions, atomics, locks, monotimes, os, sequtils, strutils, times]
import parseSEG
from parseSEG/segd/demux import demultiplexSegd
import viewSEG/core/[filejobs, seismicopen, session, threads]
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

  block multiplexedFilesOpenTogether:
    let segy = fx.oneTraceSegy()
    let labelled = fx.dir / "labelled.sgd"
    let label = head(15, label = true)
    var bytes = newString(128)
    for i in 0 ..< 128: bytes[i] = char(label[i])
    writeFile(labelled, bytes & readFile(mux[1]))
    # The first header of this one does not tell: its second record is multiplexed.
    let mixed = fx.dir / "mixed.sgd"
    writeFile(mixed, readFile(plain) & readFile(mux[1]))
    var h = Holder(path: mux[0])
    var t: Thread[ptr Holder]
    createThread(t, holdOpen, addr h)
    defer:
      h.letGo.store true
      joinThread(t)
    let deadline = getMonoTime() + initDuration(milliseconds = HoldMs)
    while not h.inside.load and getMonoTime() < deadline: sleep(1)
    doAssert h.inside.load, "the first open did not reach progress"
    doAssert opensAtOnce(mux[1]), "the second multiplexed file had to wait"
    doAssert opensAtOnce(labelled), "the multiplexed file behind a label had to wait"
    var f = openSeismicFile(mixed, progress = refuseWait)
    defer: f.close()
    doAssert f.demuxPath.len > 0 and f.len == 8, "the later record was not demultiplexed"
    doAssert opensAtOnce(plain) and opensAtOnce(segy), "a non-multiplexed file had to wait"
    doAssert not h.opened.load, "the first open finished before the second"

  block cancellationAndCopyFailure:
    doAssertRaises SegCancelledError:
      discard openSeismicFile(mux[0],
        progress = proc (done, total: int64): bool {.gcsafe, raises: [].} = false)
    doAssertRaises IOError:
      discard openSeismicFile(mux[0], opts = OpenOptions(demuxDir: fx.dir / "missing"))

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
