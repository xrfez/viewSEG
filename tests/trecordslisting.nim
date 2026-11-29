## A folder of 5000 seismic files listed against a records database of 100 000 contents: the
## Files list reads what each file is treated as with its kind, one lookup a batch of files
## (`kindsWork`), and never walks what is remembered file by file. The time the listing takes
## to read every kind is printed with the database and without one (nothing remembered), and
## with it must stay within twice the time without it and a second; the 20 files the database
## has a choice for show it. The lookups alone (the 5000 stamps in batches of 16, on a
## connection of the test's own) are timed too, and must take under 2 s.
##
## Runs alone: it measures times.
##
## Seen to fail: with the post of a batch's kinds left inside the lookup's branch (as it was
## once), a listing with no database never ended ("the kinds were not read").

import std/[importutils, monotimes, options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/[filelist, identity, recordingkind, treatas]
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema]
import utils/[fixtures, records, waiting]

privateAccess(AppState)

const
  Files = 5000
  Contents = 100_000
  Chosen = 20 # files the database has a choice for
  Batch = 16

proc smallShot(path: string; record: int) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 2:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    (k.intervalUs, k.status) = (2000.0, tsLive)
    w.writeTrace(k, newSeq[float32](8))
  doAssert w.close().len == 0

proc listed(st: AppState): bool =
  not st.fileList.scanning and st.fileList.entries.len == Files and
    st.fileList.entries.allIt(it.kindState != ksUnread) and st.kindJob == NoJob

proc listTime(config, dir: string; remember: bool): Duration =
  var st = initAppState()
  if remember:
    st.rememberFilesIn(config)
    doAssert st.settle(st.recordsReady), $st.recordsStatus
  let began = getMonoTime()
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert waitUntil((discard st.drainInbox(); st.listed), initDuration(minutes = 2)),
    "the kinds were not read"
  result = getMonoTime() - began
  if remember:
    var shown = 0
    for e in st.fileList.entries:
      if e.treat.kind == some(rkReceiverContinuous): inc shown
    doAssert shown == Chosen, "the choices shown: " & $shown
  st.shutdown()

proc main*() =
  withFixtures fx:
    let dir = fx.dir / "many"
    let config = fx.dir / "config"
    createDir(dir)
    var stamps: seq[LookupItem] = @[]
    for i in 0 ..< Files:
      let path = dir / ("shot" & align($i, 5, '0') & ".sgy")
      smallShot(path, i + 1)
      var modified: Time
      let id = quickIdentity(path, modified)
      stamps.add LookupItem(path: path, stamp: stampOf(id, modified))
    # the database: 100 000 contents seen elsewhere, and a choice for 20 of the files
    let began = getMonoTime()
    createDir(config / RecordsFolder)
    var conn = open(recordsFileIn(config), RecordsAppId, Migrations, dmReadWrite)
    conn.writing ch:
      for n in 0 ..< Contents:
        let c = conn.upsertContent(ch, 1000 + n, uint64(n) * 0x9E3779B97F4A7C15'u64, none(uint64),
          0, 1)
        doAssert conn.upsertSighting(ch, c, "/elsewhere/f" & $n & ".sgy", "f" & $n & ".sgy", 1,
          1)
      for k in 0 ..< Chosen:
        let s = stamps[k * (Files div Chosen)]
        let c = conn.upsertContent(ch, s.stamp.size, s.stamp.quick, none(uint64), 0, 1)
        doAssert conn.upsertSighting(ch, c, s.path, s.path.extractFilename, s.stamp.modified, 1)
        doAssert conn.setTreatPart(ch, c, tpKind, some("continuous"), 1)
    echo "trecordslisting: ", Contents, " contents written in ",
      (getMonoTime() - began).inMilliseconds, " ms"
    # the lookups alone, as the listing asks them
    let looked = getMonoTime()
    var found = 0
    var i = 0
    while i < stamps.len:
      for l in conn.lookup(stamps.toOpenArray(i, min(i + Batch, stamps.len) - 1)):
        if confirmedOf(l).isSome: inc found
      i += Batch
    let lookups = getMonoTime() - looked
    conn.close()
    doAssert found == Chosen, $found
    echo "trecordslisting: ", Files, " stamps looked up in batches of ", Batch, ": ",
      lookups.inMilliseconds, " ms"
    doAssert lookups < initDuration(seconds = 2), "the lookups took " & $lookups
    let without = listTime(fx.dir / "none", dir, remember = false)
    let with = listTime(config, dir, remember = true)
    echo "trecordslisting: ", Files, " files listed, every kind read: ", with.inMilliseconds,
      " ms against ", Contents, " contents; ", without.inMilliseconds, " ms remembering nothing"
    doAssert with < without * 2 + initDuration(seconds = 1),
      "the listing with the database took " & $with & ", without " & $without

when isMainModule:
  main()
