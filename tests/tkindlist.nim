## The kind of recording of each listed file, read in the background (`startKinds`): a folder
## listed gets each file's kind (`FileEntry.recording`) without anything being opened; a file the
## watch reports as changed is read again; an answer for a file that changed since it was read,
## or for a listing replaced since, is not kept; a file whose kind is not known takes it once it
## is shown.
##
## A change of the vendor maps (a new load, or the project's choice) sends every row back to unread
## and reads again.
##
## Seen to fail with a deliberate fault: with the entry marked unread by the watch taken out
## (`if not same: e.kindState = ksUnread`), "a changed file is not asked again"; with the size
## and time of an answer not compared in `takeKinds`, "an answer for a changed file was kept";
## with `rereadKinds` taken out of `takeVendor`, "the kind did not follow the map"; out of
## `setVendorChoice`, "the kind kept the map left off"; with the kinds job on the background
## lane, "the kinds are not read on the peeks lane"; with the shown file not asked for its facts
## (`rowAsks`), "the file shown did not give its row the kind"; with no answer taken from
## `kindCache` in `startKinds`, "a file listed again was read for its kind"; with the size and
## time of the session not compared in `kindFromOpen`, "a session of another time of the file
## gave the row its kind"; with `ownKeys` not asked, "the facts of joined keys gave the row its
## kind"; with the vendor maps' load not compared in `takeKinds`, "an answer of older vendor
## maps was kept"; with one kinds job for the whole folder (no `KindBatch` in `startKinds` and
## `kindsWork`), "one job read the folder" and, past that, "the peek waited for every kind of
## the folder"; with the finished kinds job not removed, "the Jobs window keeps every kinds
## job". With the live folder watch running and a pause after changing the session time,
## "the file was reopened during the time check". With only the time comparison removed
## from `takeKinds`, "a probe for an older file of the same size was kept". With the probe's
## answer kept in `takeKinds` whatever `openTells` says, "a probe that ended after the reopen's
## read replaced the open's facts"; with it cached so, "the late probe's answer was cached";
## with `recHave` not asked in `openTells`, "the probe's answer was not kept while the open's
## facts were not held"; with `recFacts.ready` not asked, "facts that are not ready kept the
## row"; with the row's path not compared to `recPath`, "the shown file's facts kept another
## row"; with `ownKeys` not asked, "the facts of joined keys gave the row its kind".
## Without `kindFromOpen` in `takeKinds`, "the row listed after the read has no kind".
## Copying a known late probe's order to the row or cache in `takeKinds` failed the
## corresponding order check with a forced kind.
## The shown file changes on disk by its time alone (its bytes stay the same): Windows refuses
## to replace a file while viewSEG maps it, and writing it anew there failed with "cannot move
## the output into place: Access denied".

import std/[assertions, importutils, options, os, sequtils, strutils, times]
import parseSEG
import parseSEG/model/traceindex
import viewSEG/core/state {.all.}
import viewSEG/core/[filejobs, filelist, filekinds, inbox, jobs, recordingkind, session,
  traceorder, vendormaps]
from viewSEG/core/watch import stop
import utils/[faultyfs, fixtures, kindfiles, waiting]

privateAccess(AppState)
privateAccess(Session)
privateAccess(VendorState)

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc kindOf(st: AppState; path: string): Option[RecordingKind] =
  let i = st.fileList.find(canonical(path))
  doAssert i >= 0, path & " is not listed"
  st.fileList.entries[i].recordingOf

proc orderOf(st: AppState; path: string): TraceOrder =
  st.fileList.entries[st.fileList.find(canonical(path))].traceOrder

proc listed(st: AppState; n: int): bool =
  not st.fileList.scanning and st.fileList.entries.len == n

proc main*() =
  block theCacheIsBoundedAndFollowsTheMaps:
    var c: KindCache
    let list = FileList(job: NoJob)
    let t = initTime(1_700_000_000, 0)
    for i in 0 .. MaxCachedKinds + 10:
      c.remember(KindAnswer(path: "/f" & $i, size: 10, modified: t, state: ksKnown,
        kind: rkShotGather), 1, list)
      doAssert c.len <= MaxCachedKinds, $c.len
    let e = FileEntry(path: "/f" & $(MaxCachedKinds + 10), size: 10, modified: t)
    doAssert c.cachedKind(e, 1).isSome
    doAssert c.cachedKind(e, 2).isNone, "an answer of other vendor maps was taken"
    doAssert c.cachedKind(FileEntry(path: e.path, size: 11, modified: t), 1).isNone
    doAssert c.cachedKind(FileEntry(path: e.path, size: 10, modified: t + initDuration(
      seconds = 1)), 1).isNone
    c.remember(KindAnswer(path: "/g", size: 1, modified: t, state: ksNone), 2, list)
    doAssert c.len == 1 and c.cachedKind(e, 1).isNone

  withFixtures fx:
    let dir = fx.dir / "folder"
    let cont = writeSpecs(dir, "a", [spec(0, 0), spec(0, 1000), spec(0, 2000)])
    let sliced = writeSpecs(dir, "b", [spec(0, 0), spec(0, 1000), spec(0, 2150), spec(0, 3150)])
    let shot = writeSpecs(dir, "c", [spec(0, 0), spec(1, 0), spec(2, 0)])
    var st = initAppState()
    # The test posts its own watch reports. Opening a file triggers a look regardless of the
    # interval, and a late report would reopen the file while its session time is changed.
    st.folderWatch.stop()

    block listedFilesGetTheirKinds:
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(st.listed(3) and st.jobs.list.allIt(it.state notin {jsQueued,
          jsRunning}) and
        st.fileList.entries.allIt(it.kindState != ksUnread)), "the kinds were not read"
      doAssert st.kindOf(cont) == some(rkReceiverContinuous)
      doAssert st.kindOf(sliced) == some(rkReceiverSliced)
      doAssert st.kindOf(shot) == some(rkShotGather)
      doAssert st.orderOf(cont) == TraceOrder(grouping: tgNone, subSort: tsByTime),
        "the row did not take the order"
      doAssert st.orderOf(shot) == TraceOrder(grouping: tgNone, subSort: tsByStation)
      doAssert st.sessions.len == 0, "reading the kinds opened a file"
      let reading = st.jobs.list.filterIt(it.spec.title == "Read what the files are")
      doAssert reading.len > 0 and reading.allIt(it.spec.lane == jlPeeks),
        "the kinds are not read on the peeks lane: " & $reading.mapIt(it.spec.lane)

    block aChangedFileIsReadAgain:
      # the continuous file is written again with a late start: time sliced
      discard writeSpecs(dir, "a", [spec(0, 0), spec(0, 1000), spec(0, 2150), spec(0, 3150),
        spec(0, 4150)])
      setLastModificationTime(cont, getLastModificationTime(cont) + initDuration(seconds = 5))
      let info = getFileInfo(cont)
      st.mailbox.post Msg(kind: mkWatched, watchGen: st.fileList.gen, watched: @[WatchedFile(
        path: canonical(cont), exists: true, kind: fkSegd, size: info.size,
        modified: info.lastWriteTime, listed: true)])
      discard st.drainInbox()
      doAssert st.kindOf(cont).isNone, "a changed file is not asked again"
      doAssert st.settle(st.kindOf(cont) == some(rkReceiverSliced)),
        "the changed file kept its old kind"

    block anAnswerForAChangedFileIsNotKept:
      let i = st.fileList.find(canonical(shot))
      st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
        kindsVendors: st.vendorGen, kinds: @[KindAnswer(
        path: canonical(shot), size: st.fileList.entries[i].size + 1,
        modified: st.fileList.entries[i].modified, state: ksKnown,
        kind: rkReceiverContinuous)])
      discard st.drainInbox()
      doAssert st.kindOf(shot) == some(rkShotGather), "an answer for a changed file was kept"
      doAssert st.orderOf(shot) == TraceOrder(grouping: tgNone, subSort: tsByStation),
        "the order of an answer for a changed file was kept"

    block anOlderProbeOfTheSameSizeIsNotKept:
      let e = st.fileList.entries[st.fileList.find(canonical(shot))]
      st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
        kindsVendors: st.vendorGen, kinds: @[KindAnswer(path: e.path, size: e.size,
        modified: e.modified - initDuration(seconds = 3), state: ksKnown,
        kind: rkReceiverContinuous)])
      discard st.drainInbox()
      doAssert st.kindOf(shot) == some(rkShotGather),
        "a probe for an older file of the same size was kept"

    block anAnswerForAnotherListingIsNotKept:
      let i = st.fileList.find(canonical(shot))
      st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen + 7,
        kindsVendors: st.vendorGen, kinds: @[KindAnswer(
        path: canonical(shot), size: st.fileList.entries[i].size,
        modified: st.fileList.entries[i].modified, state: ksKnown,
        kind: rkReceiverContinuous)])
      discard st.drainInbox()
      doAssert st.kindOf(shot) == some(rkShotGather), "an answer for another listing was kept"

    block anAnswerReadWithOlderVendorMapsIsNotKept:
      # a job that read with the maps in force before the last load ends late: its answers go
      let i = st.fileList.find(canonical(shot))
      let before = st.fileList.entries.mapIt((it.kindState, it.recording))
      st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
        kindsVendors: st.vendorGen - 1, kinds: @[KindAnswer(
        path: canonical(shot), size: st.fileList.entries[i].size,
        modified: st.fileList.entries[i].modified, state: ksKnown,
        kind: rkReceiverContinuous)])
      discard st.drainInbox()
      doAssert st.fileList.entries.mapIt((it.kindState, it.recording)) == before,
        "an answer of older vendor maps was kept"

    block aFileNotKnownTakesItsKindWhenItIsShown:
      # a file too large to be opened for its kind (posted so: the limit is 256 MiB): once the
      # file is open and shown, its row takes the kind of the facts of the whole file
      let i = st.fileList.find(canonical(sliced))
      st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
        kindsVendors: st.vendorGen, kinds: @[KindAnswer(
        path: canonical(sliced), size: st.fileList.entries[i].size,
        modified: st.fileList.entries[i].modified, state: ksNotKnown)])
      discard st.drainInbox()
      doAssert st.fileList.entries[i].kindState == ksNotKnown and st.kindOf(sliced).isNone
      st.apply Command(kind: ckOpen, paths: @[sliced])
      doAssert st.settle((st.watchRecording(false); st.kindOf(sliced).isSome)),
        "the file shown did not give its row the kind"
      doAssert st.kindOf(sliced) == some(rkReceiverSliced)

    block theOpenGivesTheKindOnlyForTheFileAsListed:
      # the file is open and shown; a probe answer that differs (posted so) gives way to the
      # open's facts for the same size and time, and stays when the listing saw another time or
      # when a join changed the keys the facts were made from
      let i = st.fileList.find(canonical(sliced))
      proc probeSays(st: var AppState; kind: RecordingKind) =
        # a probe still running would answer after this one and put its own kind back
        doAssert st.settle(st.kindJob == NoJob), "the kind probe did not end"
        st.recHave = false # (the open's facts, while held, keep the row: the next block)
        st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
          kindsVendors: st.vendorGen, kinds: @[KindAnswer(path: canonical(sliced),
          size: st.fileList.entries[i].size, modified: st.fileList.entries[i].modified,
          state: ksKnown, kind: kind)])
        discard st.drainInbox()
        doAssert st.kindOf(sliced) == some(kind), "the probe's answer was not kept while the " &
          "open's facts were not held: " & $st.kindOf(sliced)
      proc orderIsTheOpens(st: AppState) =
        doAssert st.orderOf(sliced) == st.recordingFacts.order, "the open's order did not win"
      proc readAgain(st: var AppState) =
        st.recHave = false # the shown file is read as a recording once more
        doAssert st.settle((st.watchRecording(true); st.recHave and st.recJob == NoJob))
        doAssert st.recordingFacts.ready and st.recordingFacts.kind == rkReceiverSliced
      st.probeSays(rkShotGather)
      st.readAgain()
      doAssert st.kindOf(sliced) == some(rkReceiverSliced), "the open's answer did not win"
      st.orderIsTheOpens()
      # the file was opened at another time than the one listed
      st.probeSays(rkShotGather)
      let k = st.sessions.len - 1
      let id = st.sessions[k].id
      let opened = st.sessions[k].modified
      st.sessions[k].modified = opened - initDuration(seconds = 3)
      st.readAgain()
      doAssert st.sessions[k].id == id, "the file was reopened during the time check"
      st.sessions[k].modified = opened
      doAssert st.kindOf(sliced) == some(rkShotGather),
        "a session of another time of the file gave the row its kind: " &
        $st.kindOf(sliced) & "; log: " & strutils.join(st.log.mapIt(it.text), " | ")
      # a join changed the keys the facts are made from
      st.sessions[k].filePtr[].mindex.joined = true
      st.readAgain()
      st.sessions[k].filePtr[].mindex.joined = false
      doAssert st.kindOf(sliced) == some(rkShotGather),
        "the facts of joined keys gave the row its kind"
      st.readAgain()
      doAssert st.kindOf(sliced) == some(rkReceiverSliced)

    block aProbeEndingAfterTheReopenKeepsTheOpensFacts:
      # the shown file changes on disk (its time; the session maps it, which Windows does not
      # let another program replace): the watch marks its row unread and starts a probe, the
      # file is opened anew and read whole; the probe ends after that read (its answer posted
      # then, a "?" as for a file above the whole-open limit). The open's facts stay, in the
      # row and in the cache; a kind the user chose wins over both (D280).
      let path = canonical(sliced)
      setLastModificationTime(sliced, getLastModificationTime(sliced) + initDuration(seconds = 7))
      let info = getFileInfo(sliced)
      st.mailbox.post Msg(kind: mkWatched, watchGen: st.fileList.gen, watched: @[WatchedFile(
        path: path, exists: true, kind: fkSegd, size: info.size, modified: info.lastWriteTime,
        listed: true)])
      discard st.drainInbox()
      doAssert st.kindJob != NoJob, "the watch did not ask the changed file's kind"
      proc readAnew(st: AppState): bool =
        let s = st.findSession(SessionId(st.recKey.session))
        st.recHave and st.recJob == NoJob and s >= 0 and st.recPath == path and
          st.sessions[s].modified == info.lastWriteTime
      doAssert st.settle((st.watchRecording(true); st.kindJob == NoJob and st.readAnew)),
        "the changed file was not opened and read anew"
      let i = st.fileList.find(path)
      proc late(st: var AppState; a: KindAnswer) =
        st.mailbox.post Msg(kind: mkKinds, kindsGen: st.fileList.gen,
          kindsVendors: st.vendorGen, kinds: @[a])
        discard st.drainInbox()
      st.late KindAnswer(path: path, size: info.size, modified: info.lastWriteTime,
        state: ksNotKnown)
      template e: untyped = st.fileList.entries[i]
      doAssert e.kindState == ksKnown and st.kindOf(sliced) == some(rkReceiverSliced),
        "a probe that ended after the reopen's read replaced the open's facts: " & $e.kindState
      doAssert st.orderOf(sliced) == st.recordingFacts.order, "the late probe's order was kept"
      let cached = st.kindCache.cachedKind(e, st.vendorGen)
      doAssert cached.isSome and cached.get.state == ksKnown and
        cached.get.kind == rkReceiverSliced, "the late probe's answer was cached: " & $cached
      # facts read without a live trace tell no kind: the probe's answer is kept
      st.recFacts.ready = false
      st.late KindAnswer(path: path, size: info.size, modified: info.lastWriteTime,
        state: ksNotKnown)
      doAssert e.kindState == ksNotKnown, "facts that are not ready kept the row"
      st.recFacts.ready = true
      st.kindFromOpen()
      doAssert st.kindOf(sliced) == some(rkReceiverSliced)
      # another listed file, of the shown one's size and time, takes its probe's answer
      let c = st.fileList.find(canonical(cont))
      let before = st.fileList.entries[c]
      let had = st.kindCache.cachedKind(before, st.vendorGen)
      st.files.entries[c].size = info.size
      st.files.entries[c].modified = info.lastWriteTime
      st.late KindAnswer(path: canonical(cont), size: info.size, modified: info.lastWriteTime,
        state: ksKnown, kind: rkShotGather)
      doAssert st.kindOf(cont) == some(rkShotGather), "the shown file's facts kept another row"
      st.files.entries[c] = before
      st.kindCache.remember(had.get, st.vendorGen, st.files)
      # A forced kind leaves the order from the open intact.
      let openOrder = st.recordingFacts.order
      let probeOrder = TraceOrder(grouping: tgNone, subSort: tsByStation)
      doAssert probeOrder != openOrder
      st.apply Command(kind: ckTreatAs, treatPath: sliced, treatKind: "shot")
      st.late KindAnswer(path: path, size: info.size, modified: info.lastWriteTime,
        state: ksKnown, kind: rkReceiverContinuous, order: probeOrder)
      doAssert st.kindOf(sliced) == some(rkShotGather), "the kind the user chose did not win"
      doAssert st.orderOf(sliced) == openOrder, "the known probe changed the row's order"
      let after = st.kindCache.cachedKind(e, st.vendorGen)
      doAssert after.isSome and after.get.order == openOrder,
        "the known probe changed the cached order"
      st.apply Command(kind: ckTreatAs, treatPath: sliced, treatKind: "automatic")
      doAssert st.kindOf(sliced) == some(rkReceiverSliced)

    block aNewListingStopsTheReading:
      let other = fx.dir / "other"
      let o = writeSpecs(other, "z", [spec(0, 0), spec(1, 0)])
      st.apply Command(kind: ckBrowse, paths: @[other])
      doAssert st.settle(st.listed(1) and st.jobs.list.allIt(it.state notin {jsQueued,
          jsRunning}) and st.kindOf(o).isSome)
      doAssert st.fileList.find(canonical(cont)) < 0
      doAssert st.kindOf(o) == some(rkShotGather)

    block aFolderListedAgainReadsNoFile:
      # every kind of the first folder was read before (the open gave one): listed again, each
      # row takes it at once and no file is opened for it
      install()
      try:
        let prefix = canonical(dir)
        resetCounts()
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(st.listed(3) and st.fileList.entries.allIt(it.kindState != ksUnread))
        doAssert st.kindOf(cont) == some(rkReceiverSliced)
        doAssert st.kindOf(sliced) == some(rkReceiverSliced)
        doAssert st.kindOf(shot) == some(rkShotGather)
        doAssert calls(foHeaders, prefix) + calls(foMapped, prefix) == 0,
          "a file listed again was read for its kind: " & $calls(foHeaders, prefix)
        doAssert st.jobs.list.filterIt(it.spec.title == "Read what the files are" and
          it.state in {jsQueued, jsRunning}).len == 0
        # a file whose time changed is read again; the others still are not
        setLastModificationTime(shot, getLastModificationTime(shot) + initDuration(seconds = 9))
        let other = fx.dir / "other"
        st.apply Command(kind: ckBrowse, paths: @[other])
        doAssert st.settle(st.listed(1))
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(st.listed(3) and st.fileList.entries.allIt(it.kindState != ksUnread))
        doAssert st.kindOf(shot) == some(rkShotGather)
        doAssert calls(foHeaders, canonical(shot)) > 0, "a changed file was not read again"
        doAssert calls(foHeaders, canonical(cont)) + calls(foHeaders, canonical(sliced)) == 0
        doAssert uiCalls().len == 0, $uiCalls()
      finally:
        setFsHook(nil)
        setIoHook(nil)
    st.shutdown()

    block sliceReadsBeforeTheFolderIsListed:
      let folder = fx.dir / "unlisted"
      let path = writeSpecs(folder, "a", [spec(0, 0), spec(0, 1000), spec(0, 2000)])
      var opened = initAppState()
      opened.folderWatch.stop()
      defer: opened.shutdown()
      opened.apply Command(kind: ckOpen, paths: @[path])
      doAssert opened.settle((opened.watchRecording(true); opened.recHave)),
        "Slice did not read the file"
      let facts = opened.recordingFacts
      doAssert facts.ready and facts.ownKeys and facts.kind == rkReceiverContinuous
      doAssert opened.fileList.entries.len == 0
      opened.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert opened.settle((opened.watchRecording(true); opened.kindJob != NoJob)),
        "the listing did not start a probe"
      let probe = opened.kindJob
      doAssert opened.settle((opened.watchRecording(true); opened.kindJob != probe)),
        "the probe did not finish"
      doAssert opened.kindOf(path) == some(facts.kind), "the row listed after the read has no kind"
      let row = opened.fileList.entries[0]
      doAssert row.traceOrderOf == some(facts.order), "the row did not take the open's order"
      let cached = opened.kindCache.cachedKind(row, opened.vendorGen)
      doAssert cached.isSome and cached.get.state == ksKnown and cached.get.kind == facts.kind and
        cached.get.order == facts.order, "the open's facts were not cached"
      doAssert opened.kindJob == NoJob, "a second probe started for the same file"

    block aVendorMapChangesWhatTheKindsAre:
      # the start times of this file live in a vendor block: without the map every trace is
      # its own receiver and the file is no continuous recording; with it, it is one
      let folder = fx.dir / "clocked"
      var raw: seq[int64] = @[]
      for i in 0 ..< ClockSegments: raw.add clockStart(i)
      createDir(folder)
      let path = folder / "clock.sgd"
      writeClockRecording(path, raw)
      discard clockRegistry(fx.dir / "clockmaps") # writes the map
      var v = initAppState()
      v.setVendorFolders(@[])
      doAssert v.settle(v.vendorGen == 1)
      v.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert v.settle(v.listed(1) and v.kindOf(path).isSome), "the kind was not read"
      doAssert v.kindOf(path) != some(rkReceiverContinuous), $v.kindOf(path)
      v.setVendorFolders(@[VendorFolder(dir: fx.dir / "clockmaps", origin: voUser)])
      discard v.drainInbox()
      doAssert v.settle(v.vendorGen == 2 and v.kindOf(path) == some(rkReceiverContinuous)),
        "the kind did not follow the map: " & $v.kindOf(path)
      # the other way: a map taken away
      v.setVendorFolders(@[])
      doAssert v.settle(v.vendorGen == 3 and v.kindOf(path).isSome and
        v.kindOf(path) != some(rkReceiverContinuous)), "the kind kept the map taken away"
      v.shutdown()

    block theKindsGiveWayOnTheirLane:
      # a folder of 40 files is read 16 at a time, a job each; work queued on the peeks lane
      # while one runs (a survey file's units) runs before the next, not after the folder
      let folder = fx.dir / "many"
      for n in 0 ..< 40: discard writeSpecs(folder, "m" & $n, [spec(0, 0), spec(0, 1000)])
      var h = initAppState()
      var kindJobs: seq[JobId] = @[]
      template noted(h: AppState): bool =
        (if h.kindJob != NoJob and h.kindJob notin kindJobs: kindJobs.add h.kindJob); true
      h.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert h.settle(h.noted and h.listed(40) and h.jobs.active.len == 0 and
        h.fileList.entries.allIt(it.kindState == ksKnown)), "the kinds were not read"
      proc reading(h: AppState): seq[JobInfo] =
        h.jobs.list.filterIt(it.spec.title == "Read what the files are")
      doAssert kindJobs.len >= 3, "one job read the folder: " & $kindJobs.len
      doAssert h.reading.len == 1 and h.reading[0].progress.total <= KindBatch,
        "the Jobs window keeps every kinds job: " & $h.reading.mapIt(it.progress.total)
      # every kind read again (as a change of the maps does), and at once another peek queued
      inc h.vendor.gen
      h.rereadKinds()
      doAssert h.kindJob != NoJob
      let peek = h.jobs.submit(JobSpec(title: "Read a survey file's units", lane: jlPeeks),
        proc (ctx: JobContext) {.gcsafe.} = discard)
      doAssert h.settle(h.jobs.active.len == 0 and
        h.fileList.entries.allIt(it.kindState == ksKnown)), "the kinds were not read again"
      let mine = h.jobs.list.filterIt(it.id == peek)[0]
      doAssert mine.state == jsDone
      doAssert h.reading[^1].startedAt > mine.finishedAt,
        "the peek waited for every kind of the folder"
      h.shutdown()

    block theProjectsVendorChoiceChangesWhatTheKindsAre:
      let folder = fx.dir / "clocked"
      var v = initAppState()
      v.rememberFilesIn(fx.dir / "config")
      v.setVendorFolders(@[VendorFolder(dir: fx.dir / "clockmaps", origin: voUser)])
      doAssert v.settle(v.vendorGen == 1)
      v.apply Command(kind: ckNewProject, projectPath: fx.dir / "kindjob", dataFolders: @[])
      doAssert v.settle(v.inProject and v.projectOpening.len == 0)
      v.apply Command(kind: ckBrowse, paths: @[folder])
      let path = folder / "clock.sgd"
      doAssert v.settle(v.listed(1) and v.kindOf(path) == some(rkReceiverContinuous))
      let gen = v.vendorGen
      v.apply Command(kind: ckVendorMap, vendorMap: "none")
      doAssert v.settle(v.vendorGen > gen and v.kindOf(path).isSome and
        v.kindOf(path) != some(rkReceiverContinuous)), "the kind kept the map left off"
      v.apply Command(kind: ckVendorMap, vendorMap: "automatic")
      doAssert v.settle(v.kindOf(path) == some(rkReceiverContinuous)),
        "the kind did not return with the map"
      v.flushFiles()
      v.shutdown()

when isMainModule:
  main()
