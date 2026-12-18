## A receiver gather's source files and what is remembered of each (`core/app/gathersources`,
## the gather job's one lookup `lookUpSources`): the gather shows each trace with its file's
## remembered edits, also of files not opened in this run, and says what it does not show.
##
## - `addSourceEdits` maps a file's edits onto the gather's numbers: a trace reversed on its own or
##   by its file's reverse-all is reversed, one reversed both ways is not; kills, exclusions,
##   own filters and time shifts follow their trace. `take` binds the one content a lookup
##   confirms, with its revision and lists; contents not confirmed by the time are
##   `ssUnconfirmed`; none, with another content's edits at the path, `ssChanged`.
## - A first run edits three shot files (kills, a reversal, an exclusion) and ends; one file is
##   then rewritten, and one copied under another name and time. A second run, which opens
##   only a file with no edits, gathers the station: the remembered kill and reversal and
##   exclusion of the files never opened in it are shown on the gather's traces, each source
##   is bound (its content, its edits' revision, its trace count), the rewritten file's
##   edits and the copy's are not shown and the sentence says why. A regather replaces the
##   bindings; a second gather asked while one runs is refused.
## - A file opened in the run and rewritten on disk before the gather shows neither its open
##   edits nor its old ones. A file whose first and last bytes cannot be read is said to be
##   not known.
## - The records database not answering in time: nothing remembered is shown, the gather is
##   made and says so; with nothing remembered in the run, the gather is made and says nothing
##   of it.
## - The records database cannot be opened: a closed file's session edits are not shown on
##   traces read after that file was rewritten, and the gather says it changed on disk; an
##   unchanged closed file's session edits are shown.
##
## Seen to fail: with the job asking nothing (before this was built) "a's kill" found no kill
## on the gather; with the confirmed content not taken (`take`), the same; with the
## not-confirmed branch taken out, the copy's kill showed; with the offers not looked at, "the
## rewritten file" was not said; with `showsOpen`'s identity test taken out, b's open
## reversal showed after b was rewritten; with the unread test in the job taken out, b's
## unreadable ends were not said; with the failed answer not handed to each source, no
## sentence said the lookup failed; with the reverse-all ignored in `addSourceEdits`, "allReversed"
## failed; with the session stamp not compared in `showsOpen`, "a's kill shows after the
## rewrite"; with the changed mark not set, "the gather does not say the file changed".
## With an unavailable project database, the survey join timed out before the rewrite.
## With the wait for the file's release taken out of `rewriteShot`, or the reader or the held
## closer not waited for, "b let go while a reader holds it" / "b let go while the closer holds
## it" failed (Linux can replace an open file, so the rewrite alone showed nothing).
## Rewriting a closed file before a frame took its close job's end, under wine (and on
## Windows), was refused for good: "cannot move the output into place: Access denied".

import std/[atomics, options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[edits, identity, processing, receivergather, session, state, filesystem]
import viewSEG/core/app/gathersources
import viewSEG/core/records/[queries, storeprotocol, storethread]
import utils/[fixtures, gatherfiles, records, waiting]

const
  Samples = 16
  Time0 = 1_700_000_000.0
  Station = (line: 100.0, point: 105.0) ## channel 5 of a record the X file lists
  AtStation = 4                         ## that trace's index in a shot file

var unreadable: string ## a path whose opening the fs hook fails, off the UI thread
var mainThread: int

proc failOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foRead and path == unreadable and getThreadId() != mainThread:
      raise newException(OSError, "the drive did not answer")

proc shotFile(path: string; record: int64; time: float64; extra = 0'f32) =
  ## A record of 30 channels of the map fixture's survey: its X file places channel 5 at
  ## receiver 100/105.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 30:
    var k = initTraceKeys()
    (k.record, k.channel, k.srcPoint, k.time) = (float64(record), float64(ch),
      1000.0 + float64(record), time)
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](Samples)
    for i in 0 ..< Samples: buf[i] = float32(int(record) * 1000 + ch * 10) + float32(i) + extra
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc rewriteShot(st: var AppState; path: string; record: int64; time: float64;
    extra: float32) =
  ## `shotFile` over a file this run had open and has closed. Its session leaves the list
  ## at once, but the file is held until its close job has ended and the closer thread has let
  ## it go (`closeSession`); until then Windows refuses the move over it ("Access is denied").
  ## The wait has a deadline (`Patience`): a closer that is slow to run does not end it early.
  doAssert st.settle(not st.sessions.anyIt(it.path == path) and not st.isClosing(path)),
    "not closed: " & path
  shotFile(path, record, time, extra)

proc start(config: string): AppState =
  result = initAppState()
  if config.len > 0: result.rememberFilesIn(config)

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path

proc openFile(st: var AppState; path: string) =
  ## Shows `path` and waits until what is remembered of it is decided.
  st.show(path)
  doAssert st.settle(st.decided(path) and not st.remembering(path).looking),
    "not decided: " & path

proc edit(st: var AppState; edit: TraceEdit; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: edit,
    edited: @[st.sessions[^1].base + trace], on: true)

proc written(st: var AppState): bool = st.settle(st.allWritten and st.jobs.active.len == 0)

proc joinSurvey(st: var AppState; fx: Fixtures) =
  ## The map fixture's survey on the map, joined to the shown file: it places the traces.
  st.apply Command(kind: ckJoin, joinFile: st.sessions[^1].id, joinFiles: @[
    JoinFile(path: fx.mapSps.s, kind: jkSps), JoinFile(path: fx.mapSps.r, kind: jkSps),
    JoinFile(path: fx.mapXps, kind: jkSps)])
  doAssert st.settle(not st.importing and st.survey.layers.len >= 3 and
    st.jobs.active.len == 0)

proc gatherSaid(st: AppState): string =
  ## The newest sentence of what a gather came to.
  for i in countdown(st.log.len - 1, 0):
    if st.log[i].text.startsWith("Gathered") or st.log[i].text.startsWith("No listed file"):
      return st.log[i].text

proc gather(st: var AppState; dir: string; hook: FsHook = nil): Session =
  ## Lists `dir` and gathers the station, with `hook` on the file system meanwhile; the gather.
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
  setFsHook(hook)
  defer: setFsHook(nil)
  let before = st.log.len
  st.apply Command(kind: ckReceiverGather, gatherLine: Station.line, gatherPoint: Station.point,
    gatherComponent: 0, gatherFamily: sfSegy)
  doAssert st.settle(st.jobs.active.len == 0 and st.log.len > before and
    st.gatherSaid.startsWith("Gathered") and st.sessions.anyIt(it.gathered)),
    "no gather came: " & st.gatherSaid
  for s in st.sessions:
    if s.gathered: result = s

proc lookOf(st: AppState; g: Session; name: string): SourceLook =
  for look in st.gatherSourcesOf(g):
    if look.path.extractFilename == name: return look
  doAssert false, name & " is not a source of the gather: " & st.gatherSaid

proc indexOf(g: Session; name: string): int =
  result = -1
  for t in 0 ..< g.len:
    if g.gatherSource(t).extractFilename == name: return t

proc mapping() =
  block allReversed:
    let s = gatherSession([0, 1, 2]) # trace g from file g, its trace 2 + g there
    var file0, file1 = EditLists()
    file0.lists[teReversed] = @[2]
    file0.allReversed = true # its trace 2 reversed both ways: as recorded
    file1.allReversed = true
    file1.lists[teKilled] = @[3]
    file1.lists[teExcluded] = @[3]
    file1.filters = @[FilterEntry(trace: 3, filter: OwnFilter())]
    file1.shifts = @[ShiftEntry(trace: 3, ms: 4.0)]
    var lists = EditLists()
    let byFile = s.tracesBySource
    doAssert byFile == @[@[0], @[1], @[2]], $byFile
    lists.addSourceEdits(s, byFile[1], file1)
    lists.addSourceEdits(s, byFile[0], file0)
    lists.settle()
    doAssert lists.lists[teReversed] == @[1], $lists
    doAssert lists.lists[teKilled] == @[1] and lists.lists[teExcluded] == @[1]
    doAssert lists.filters.len == 1 and lists.filters[0].trace == 1
    doAssert lists.shifts == @[ShiftEntry(trace: 1, ms: 4.0)]
    doAssert not lists.allReversed
  block standing:
    var row = ContentRow(id: ContentId(7), confirmed: true,
      edits: some(EditsRow(revision: 3, lists: "")))
    var look = SourceLook()
    look.take(Lookup(contents: @[row]))
    doAssert look.standing == ssRemembered and look.content == ContentId(7) and
      look.revision == 3, $look.standing
    look = SourceLook()
    row.confirmed = false
    look.take(Lookup(contents: @[row]))
    doAssert look.standing == ssUnconfirmed
    look = SourceLook()
    look.take(Lookup(offers: @[Offer(kind: okApart)]))
    doAssert look.standing == ssNothing
    look.take(Lookup(offers: @[Offer(kind: okContent)]))
    doAssert look.standing == ssChanged

proc main*() =
  mainThread = getThreadId()
  mapping()
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    let config = fx.dir / "config"
    let (a, b, c, d) = (dir / "a-shot1.sgy", dir / "b-shot2.sgy", dir / "c-shot3.sgy",
      dir / "d-shot5.sgy")
    shotFile(a, 1, Time0 + 300)
    shotFile(b, 2, Time0 + 200)
    shotFile(c, 3, Time0 + 100)
    shotFile(d, 5, Time0 + 400)
    block firstRun:
      var st = start(config)
      st.openFile(a)
      st.edit(teKilled, AtStation)
      st.edit(teKilled, 0) # (not at the station)
      st.openFile(b)
      st.edit(teReversed, AtStation)
      st.edit(teExcluded, AtStation)
      st.openFile(c)
      st.edit(teKilled, AtStation)
      doAssert st.written
      st.shutdown()
    # c is rewritten (other bytes, its edits stay its old content's); e is a's copy of
    # another time: of a's size and ends, not confirmed by its time
    let e = dir / "e-copy.sgy"
    shotFile(c, 3, Time0 + 100, extra = 0.5)
    copyFile(a, e)
    setLastModificationTime(e, getLastModificationTime(a) - initDuration(hours = 1))

    block secondRun:
      var st = start(config)
      st.openFile(d)
      st.joinSurvey(fx)
      let g = st.gather(dir)
      let said = st.gatherSaid
      # time order c, b, a, e (a's time, later in file order), d
      doAssert g.len == 5 and g.indexOf("a-shot1.sgy") == 2 and g.indexOf("e-copy.sgy") == 3,
        said
      let shown = st.editsAt(g.path).shown
      doAssert shown.lists[teKilled] == @[2], "a's kill: " & $shown & " " & said
      doAssert shown.lists[teReversed] == @[1] and shown.lists[teExcluded] == @[1], $shown
      let la = st.lookOf(g, "a-shot1.sgy")
      doAssert la.standing == ssRemembered and la.content != ContentId(0) and
        la.revision >= 1 and la.traces == 30 and la.lists.lists[teKilled] == @[0, AtStation],
        $la.standing & " " & $la.revision
      doAssert st.lookOf(g, "c-shot3.sgy").standing == ssChanged, dumpRows(config)
      doAssert st.lookOf(g, "e-copy.sgy").standing == ssUnconfirmed
      doAssert st.lookOf(g, "d-shot5.sgy").standing == ssNothing
      doAssert "1 trace is killed in its file or by a project rule: marked K, not drawn." in
        said, said
      doAssert "The edits remembered of 2 files not open in this session are shown." in said,
        said
      doAssert "Not shown: the edits of c-shot3.sgy, which has changed on disk since its " &
        "edits were kept." in said, said
      doAssert "Not shown: the edits remembered of e-copy.sgy, not yet known to be its own " &
        "(open it to check)." in said, said
      # a regather replaces the bindings; a second gather while one runs is refused
      st.apply Command(kind: ckReceiverGather, gatherLine: Station.line,
        gatherPoint: Station.point, gatherComponent: 0, gatherFamily: sfSegy)
      st.apply Command(kind: ckReceiverGather, gatherLine: Station.line,
        gatherPoint: Station.point, gatherComponent: 0, gatherFamily: sfSegy)
      doAssert st.log.anyIt("already being collected" in it.text)
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.anyIt(it.gathered and
        it.path != g.path))
      doAssert st.gathersBound == 1 and st.gatherSourcesOf(g).len == 0
      # b opened in this run, then rewritten on disk: neither its open reversal nor its old
      # one is shown
      st.openFile(b)
      doAssert st.editsAt(b).has(teReversed, AtStation)
      # a reader holds b across the switch to d, then the closer is held: the file is not
      # let go (so a rewrite would wait) until the reader and the closer have both let go
      proc freed(st: var AppState): bool =
        discard st.drainInbox()
        not st.isClosing(b)
      doAssert st.jobs.hold(b)
      st.show(d)
      doAssert not waitUntil(st.freed, initDuration(milliseconds = 300)),
        "b let go while a reader holds it"
      st.holdCloser(true)
      doAssert st.jobs.release(b)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert not waitUntil(st.freed, initDuration(milliseconds = 300)),
        "b let go while the closer holds it"
      st.holdCloser(false)
      st.rewriteShot(b, 2, Time0 + 200, extra = 0.5)
      let g2 = st.gather(dir)
      doAssert st.lookOf(g2, "b-shot2.sgy").standing == ssChanged
      doAssert "Not shown: the edits of b-shot2.sgy, c-shot3.sgy, which have changed on disk " &
        "since their edits were kept." in st.gatherSaid, st.gatherSaid
      doAssert st.editsAt(g2.path).shown.lists[teReversed].len == 0,
        "b's reversal shows: " & $st.editsAt(g2.path).shown
      # a file whose first and last bytes cannot be read is not known
      unreadable = a
      let g3 = st.gather(dir, failOpen)
      doAssert st.lookOf(g3, "a-shot1.sgy").standing == ssUnread
      doAssert "What is remembered of a-shot1.sgy is not known (its first and last bytes " &
        "could not be read" in st.gatherSaid, st.gatherSaid
      doAssert st.editsAt(g3.path).shown.lists[teKilled].len == 0
      st.shutdown()

    block unavailable:
      # the records database does not answer in time: the gather is made, nothing remembered
      # is shown, and that is said
      var st = start(config)
      st.openFile(d)
      st.joinSurvey(fx)
      let was = jobAskMs
      # the store is paused, so the lookup cannot be answered before its deadline
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      let access = st.recordsAccess
      doAssert not access.isNone, "no records database to pause"
      doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) != NoRequest,
        "the pause was not queued"
      doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the pause"
      jobAskMs = 0
      try:
        let g = st.gather(dir)
        doAssert g.len == 5 and st.editsAt(g.path).isEmpty, $st.editsAt(g.path).shown
        doAssert "What is remembered of the files could not be looked up (the records " &
          "database did not answer in time): no remembered edit is shown." in st.gatherSaid,
          st.gatherSaid
      finally:
        jobAskMs = was
        pauseRelease.store(1_000_000)
        pauseGate = false
      st.shutdown()

    block nothingRemembered:
      # nothing is remembered in this run: the gather is made, shows the edits of this run,
      # and says nothing of what is remembered
      var st = start("")
      st.show(d)
      st.joinSurvey(fx)
      st.edit(teKilled, AtStation) # (kept for the session: shown in the gather too)
      let g = st.gather(dir)
      doAssert g.len == 5 and st.editsAt(g.path).shown.lists[teKilled] == @[4],
        $st.editsAt(g.path).shown
      doAssert "remembered" notin st.gatherSaid, st.gatherSaid
      doAssert st.gatherSourcesOf(g).allIt(it.standing == ssNotLooked)
      st.shutdown()

    block sessionRewrite:
      # With the database unavailable, only the unchanged closed file's edits are shown.
      let locked = fx.dir / "config-locked"
      createDir(locked)
      writeFile(locked / "records", "not a folder")
      var st = start(locked)
      doAssert st.settle(st.recordsStatus.state == ssUnavailable and
        st.jobs.active.len == 0), "the database was not reported unavailable"
      st.openFile(a)
      doAssert st.recordState(a) == rsSession, $st.recordState(a)
      st.edit(teKilled, AtStation)
      st.openFile(b)
      st.edit(teKilled, AtStation)
      st.show(d)
      doAssert st.settle(not st.sessions.anyIt(it.path == a) and
        not st.sessions.anyIt(it.path == b))
      st.joinSurvey(fx)
      st.rewriteShot(a, 1, Time0 + 300, extra = 0.5)
      let g = st.gather(dir)
      let said = st.gatherSaid
      let shown = st.editsAt(g.path).shown
      let aAt = g.indexOf("a-shot1.sgy")
      let bAt = g.indexOf("b-shot2.sgy")
      doAssert aAt >= 0 and bAt >= 0, said
      doAssert aAt notin shown.lists[teKilled],
        "a's kill shows after the rewrite: " & $shown & " " & said
      doAssert bAt in shown.lists[teKilled], "b's kill is not shown: " & $shown & " " & said
      doAssert "changed on disk" in said and "a-shot1.sgy" in said,
        "the gather does not say the file changed: " & said
      doAssert "b-shot2.sgy" notin said, "the unchanged file is said to have changed: " & said
      st.shutdown()

when isMainModule:
  main()
