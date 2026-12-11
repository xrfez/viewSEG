## What is remembered about files (the records database, `core/records`, through `core/state`)
## when the order of things goes against it: a write still in flight, another program writing
## or removing a row meanwhile, a quit or a project change while the store thread is busy, a
## check that is cut short, two files of one content, two of one size and ends, and rows a
## later version wrote. Each block has a configuration folder of its own:
##
## - parkedBack: a file rewritten loses its edits; written back as it was (the same bytes and
##   time) it is its first content again, and its edits come back with their history;
## - conflictInFlight, conflictAtQuit: another program writes a row while this one's write is
##   in flight and a second edit waits behind it: both programs' edits are kept, also at a
##   quit, and the other program's row is never written over;
## - baseFollowsWrites: an edit taken back after another program wrote the row stays taken
##   back (the base of the merge is what was written last);
## - slowQuit, slowProjectSwitch: a store thread busy for seconds holds neither the quit nor a
##   project change for long, and what was not confirmed written is said;
## - forgetWhileChecking, offersWhenHashConfirmsAnother, cannotBeReadThenRecovered,
##   quitWhileChecking: a file checked by the hash of every byte while its content is
##   forgotten, while another content of its size and ends is offered, while it cannot be
##   read, and at a quit;
## - duplicateJoin, twinsAtQuit: two files of the same bytes are joined into one content once
##   their hashes tell; two of one size and ends and another middle are never taken for one;
## - goneRemade: a content another program removed is made again, said once;
## - sameSizeSameTimeRewrite: a rewrite that keeps the size and the time is still seen;
## - linkedUndo: a copy and its file share their edits and their history;
## - extraKeptAndUnreadable, notEditParts: what a later version wrote in a row is written back
##   as it was; a row whose lists cannot be read (also lists that are not edit parts at all)
##   is said once and left as it is;
## - removedIdReused: when another program forgets a content and makes one of another file,
##   this run's next write does not go into that file's row;
## - reshowBusyStore: a file shown again is read again at its ends only, never waiting for a
##   busy store; lateWarningAtQuit: a warning that comes during the quit's hand-over is said;
## - joinedCandidates, linkedCopySighted: a row joined away is no file's candidate any more,
##   and a copy bound with its file is seen, so its stamp confirms it next time;
## - closeProjectBusy, sameTimeTwins: a write in flight and one behind it are stored at a
##   project change; two files of one size, ends and time are two rows;
## - writeFailSaidAndReset, lookupAskedAgain: a write failure is said once until a write is
##   made; a lookup with no answer is asked again and said.
##
## Seen to fail: with `confirm` never taking back the parked edits, "the history did not come
## back"; with `writeEdits` handing over a second write while one is in flight (counting up),
## "the other program's kill was lost"; with `takeEditsWritten` keeping the old base after a
## write, "the kill taken back came back"; with ids given again, removedIdReused, "another
## file's row was written over"; with `readEditParts` raising out of `confirm`, notEditParts
## ended the program (an unhandled `NifError` on lists that hold no `editParts` node); with
## the check of a file shown again asking the store, "the edits waited for the store"; with
## `tellLateWarnings` not taking what the hand-over held back, "the late warning was not
## said"; with `takeJoinedEdits` leaving the candidates, "a row joined away is still a candidate";
## with `link` writing no sighting, the copy was checked again (linkedCopySighted); with the
## hand-over not waiting at a project change, closeProjectBusy lost the kills; with
## `makeContentAt` matching by size, ends and time at any path, "the twins are one row"; with
## the hand-over not taking the store's answer (kept for the next drain instead), "the
## conflict was not merged at the quit" and closeProjectBusy stored the kills without 9 (the
## edit behind the write in flight is handed over only once that write's answer is taken).
## slowProjectSwitch passes so: its store is held past `HandOverWait`, so no answer comes
## within the wait either way, and the next drain takes it.

import std/[importutils, monotimes, options, os, sequtils, strutils, tables, times]
when defined(posix):
  from std/posix import getuid

proc modeZeroIsReadable(): bool =
  ## Whether a file of mode 000 can still be read here: by root, and on Windows, where the
  ## mode does not keep a reader out.
  when defined(posix): getuid() == 0
  else: true
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/reads/files
import viewSEG/core/appstate
import viewSEG/core/[edits, filememory, identity, pathlist]
import viewSEG/core/store/db
import viewSEG/core/records/[schema, storeprotocol, storethread]
import utils/[fixtures, records, steps, waiting]

privateAccess(AppState)
privateAccess(Bound)
privateAccess(Remembered)

const
  Time0 = 1_700_000_000.0
  Traces = 30
  Hashing = "reading every byte"

proc shotFile(path: string; record: int64; time: float64; samples = 16; bump = 0'f32;
    bumpTrace = -1) =
  ## A shot of `Traces` traces of `samples` samples; `bump` added to every sample (to trace
  ## `bumpTrace` only, when it is not -1): another content of the same size.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. Traces:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record)
    k.time = time
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](samples)
    for i in 0 ..< samples:
      buf[i] = float32(int(record) * 1000 + ch * 10) + float32(i) * 0.37'f32
      if bumpTrace < 0 or bumpTrace == ch - 1: buf[i] += bump
    w.writeTrace(k, buf)
  doAssert w.close().len == 0

proc at(path: string; seconds: int64) =
  ## Sets the modification time of `path` to a whole second (kept exactly when set again).
  setLastModificationTime(path, initTime(seconds, 0))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc shownPath(st: AppState; panel = MainPanel): string =
  let k = st.findPanel(panel)
  let i = if k >= 0: st.shownFile(k) else: -1
  if i >= 0: st.sessions[i].path else: ""

proc show(st: var AppState; path: string; panel = MainPanel) =
  st.apply Command(kind: ckShowFile, panel: panel, path: path)

proc openFile(st: var AppState; path: string; panel = MainPanel) =
  ## Shows `path` in `panel` and waits until what is remembered of it is decided.
  st.show(path, panel)
  doAssert st.settle(st.shownPath(panel) == path and st.decided(path) and
    not st.remembering(path).looking),
    "not opened: " & path & " (" & $st.recordState(path) & ")"

proc checking(st: var AppState; path: string): bool =
  ## Shows `path` and waits until it is checked by a hash held at its step.
  st.show(path)
  st.settle(st.shownPath == path and st.recordState(path) == rsChecking and
    inStep(Hashing).len == 1)

proc edit(st: var AppState; edit: TraceEdit; trace: int; on = true; panel = MainPanel) =
  let i = st.shownFile(st.findPanel(panel))
  st.apply Command(kind: ckEdit, panel: panel, edit: edit, edited: @[st.sessions[i].base +
    trace], on: on)

proc kills(st: AppState; panel = MainPanel): seq[int] =
  st.editsOf(st.findPanel(panel)).shown.lists[teKilled]

proc said(st: AppState; words: string; severity = sevInfo): int =
  for e in st.log:
    if words in e.text and e.severity == severity: inc result

proc written(st: var AppState): bool =
  ## Every edit handed to the store thread and answered, and no hash under way.
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc content(st: AppState; path: string): ContentId =
  ContentId(st.remembering(path).content)

proc holdStore(st: var AppState; ms: int) =
  ## Makes the run's store thread busy for `ms` (a pause in a bulk write), so that what is
  ## handed to it next waits.
  doAssert st.records.send(bulkWriteRequest(st.recordsStore, @[@[pauseOp(ms)]])) != NoRequest
  sleep 50 # (the thread has the pause in hand before what follows)

proc killsOf(traces: seq[int]): EditLists =
  result = EditLists()
  result.lists[teKilled] = traces

proc otherProgram(config: string; body: proc (db: Database) {.closure.}) =
  ## `body` on a read-write connection of the records database of `config` that is not the
  ## run's: another viewSEG.
  var conn = open(recordsFileIn(config), RecordsAppId, Migrations, dmReadWrite)
  try:
    body(conn)
  finally:
    conn.close()

proc theirEdits(config: string; c: ContentId; expected: int64; traces: seq[int]) =
  ## Another program writes the kills of content `c` over revision `expected`.
  otherProgram(config, proc (db: Database) =
    db.writing ch:
      doAssert db.writeEdits(ch, c, expected, killsOf(traces).toEditsRow(nsOf(getTime()))).
        outcome == ewWritten)

proc seedRow(config, path: string; lists, extra: string): EditsRow =
  ## A content of the file at `path`, seen there at its modification time (confirmed at once
  ## when it is opened), whose edits row holds `lists` and `extra` as they are; that row.
  var modified: Time
  let id = quickIdentity(path, modified)
  createDir(config / RecordsFolder)
  otherProgram(config, proc (db: Database) =
    db.writing ch:
      let c = db.upsertContent(ch, id.size, id.quick, none(uint64), Traces, nsOf(modified))
      doAssert db.upsertSighting(ch, c, path, path.extractFilename, nsOf(modified),
        nsOf(modified))
      let row = EditsRow(changedAt: nsOf(modified), killed: 1, lists: lists, extra: extra)
      doAssert db.writeEdits(ch, c, 0, row).outcome == ewWritten)
  rowAt(config, path).get.edits.get

proc rememberKill(config, path: string; trace: int) =
  ## A run that kills `trace` of the file at `path` and takes its hash, then quits.
  var st = start(config)
  st.openFile(path)
  st.edit(teKilled, trace)
  doAssert st.written
  doAssert rowAt(config, path).get.full.isSome, dumpRows(config)
  st.shutdown()

proc main*() =
  installSteps()
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    var n = 0
    proc fresh(): string =
      ## A configuration folder of its own.
      inc n
      fx.dir / ("config" & $n)

    block parkedBack:
      let config = fresh()
      let b = dir / "park-b.sgy"
      let c = dir / "park-c.sgy"
      shotFile(b, 2, Time0 + 200)
      shotFile(c, 3, Time0 + 100)
      b.at(1_700_000_000)
      let bytes = readFile(b)
      let was = getLastModificationTime(b)
      var st = start(config)
      st.openFile(b)
      st.edit(teKilled, 4)
      doAssert st.written
      let first = st.content(b)
      st.openFile(c)
      removeFile(b)
      shotFile(b, 2, Time0 + 201, bump = 0.5)
      setLastModificationTime(b, was + initDuration(seconds = 9))
      st.openFile(b)
      doAssert st.recordState(b) == rsNew and 4 notin st.kills, "the kill stayed"
      st.openFile(c)
      writeFile(b, bytes)
      setLastModificationTime(b, was)
      st.openFile(b)
      doAssert st.recordState(b) == rsConfirmed and st.content(b) == first,
        $st.recordState(b) & " " & dumpRows(config)
      doAssert st.kills == @[4], "the kill did not come back: " & $st.kills
      doAssert st.editsOf(0).canUndo, "the history did not come back"
      doAssert st.said("holds again", sevInfo) == 1
      st.shutdown()

    proc inFlight(config, x: string; quit: bool) =
      ## Another program writes kill 20 after kill 3; kill 5 is handed over to a busy store
      ## thread, and kill 6 waits behind it; with `quit`, the run quits at once.
      shotFile(x, 4, Time0)
      var st = start(config)
      st.openFile(x)
      st.edit(teKilled, 3)
      doAssert st.written
      let c = st.content(x)
      doAssert rowAt(config, x).get.edits.get.revision == 1
      theirEdits(config, c, 1, @[3, 20])
      st.holdStore(300)
      st.edit(teKilled, 5)
      discard st.drainInbox()
      doAssert st.bound[int64(c)].writing != NoRequest, "kill 5 was not handed over"
      st.edit(teKilled, 6)
      if quit:
        st.shutdown()
        let l = editsAt(config, x).lists[teKilled]
        doAssert 20 in l, "the other program's kill was lost: " & dumpRows(config)
        doAssert l == @[3, 5, 6, 20] or st.said("were not confirmed written", sevWarning) == 1,
          dumpRows(config)
      else:
        discard st.drainInbox()
        doAssert st.written
        doAssert editsAt(config, x).lists[teKilled] == @[3, 5, 6, 20],
          "the other program's kill was lost: " & dumpRows(config)
        doAssert st.kills == @[3, 5, 6, 20], $st.kills
        st.shutdown()

    block conflictInFlight:
      inFlight(fresh(), dir / "flight.sgy", quit = false)

    block conflictAtQuit:
      inFlight(fresh(), dir / "flight-quit.sgy", quit = true)

    block conflictTakenAtQuit:
      # The conflicting write's answer is still in the inbox at the quit. The hand-over
      # takes it in, merges, and writes again: the warning is not said.
      let config = fresh()
      let x = dir / "taken-quit.sgy"
      shotFile(x, 4, Time0)
      var st = start(config)
      st.openFile(x)
      st.edit(teKilled, 3)
      doAssert st.written
      let c = st.content(x)
      theirEdits(config, c, 1, @[3, 20])
      st.edit(teKilled, 5)
      discard st.shutdown(initDuration(seconds = 5))
      let l = editsAt(config, x).lists[teKilled]
      doAssert l == @[3, 5, 20], "the conflict was not merged at the quit: " & $l
      doAssert st.said("were not confirmed written", sevWarning) == 0, "the hand-over gave up"

    block baseFollowsWrites:
      let config = fresh()
      let x = dir / "base.sgy"
      shotFile(x, 5, Time0)
      var st = start(config)
      st.openFile(x)
      st.edit(teKilled, 1) # the content is made with it
      doAssert st.written
      st.edit(teKilled, 3) # written over the row: the base of the next merge
      doAssert st.written
      doAssert rowAt(config, x).get.edits.get.revision == 2
      theirEdits(config, st.content(x), 2, @[1, 3, 9])
      st.edit(teKilled, 3, on = false)
      doAssert st.written
      doAssert editsAt(config, x).lists[teKilled] == @[1, 9],
        "the kill taken back came back: " & dumpRows(config)
      doAssert st.kills == @[1, 9], "the kill taken back came back: " & $st.kills
      st.shutdown()

    block slowQuit:
      let config = fresh()
      var st = start(config)
      let panels = [MainPanel, st.addPanel(), st.addPanel()]
      for k in 0 .. 2:
        let x = dir / ("slow-" & $k & ".sgy")
        shotFile(x, 11 + k, Time0)
        st.openFile(x, panels[k])
      st.holdStore(3000)
      for k in 0 .. 2: st.edit(teKilled, k + 1, panel = panels[k])
      let began = getMonoTime()
      st.shutdown()
      let took = getMonoTime() - began
      doAssert took < initDuration(seconds = 7), "the quit took " & $took
      doAssert rowsWithEdits(config).len == 3 or
        st.said("were not confirmed written", sevWarning) == 1, dumpRows(config)

    block slowProjectSwitch:
      let config = fresh()
      let field = fx.dir / "switch-field"
      createDir(field)
      let x = field / "switch.sgy"
      shotFile(x, 14, Time0)
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "switch-job",
        dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.openFile(x)
      st.holdStore(3000)
      st.edit(teKilled, 2)
      let db = st.recordsFile
      st.apply Command(kind: ckCloseProject)
      doAssert not st.inProject
      doAssert st.said("before the project changed", sevWarning) == 1
      doAssert st.settle(st.allWritten)
      doAssert waitUntil(editsIn(db, x).lists[teKilled] == @[2]), dumpOf(db)
      st.shutdown()

    block forgetWhileChecking:
      let config = fresh()
      let b = dir / "forget.sgy"
      shotFile(b, 6, Time0)
      b.at(1_700_000_100)
      rememberKill(config, b, 4)
      b.at(1_700_000_109)
      var st = start(config)
      holdStep(Hashing)
      doAssert st.checking(b), $st.recordState(b)
      st.apply Command(kind: ckForgetFiles, forget: @[recordKey(rowAt(config, b).get.id)])
      doAssert st.settle(st.allWritten)
      doAssert countsIn(config).contents == 0, dumpRows(config)
      releaseStep(Hashing)
      doAssert st.written
      doAssert st.recordState(b) == rsNew, $st.recordState(b)
      doAssert 4 notin st.kills, "the forgotten kill is shown"
      st.edit(teKilled, 7)
      doAssert st.written
      let rows = rowsIn(config)
      doAssert rows.len == 1 and rows[0].listsOf.lists[teKilled] == @[7], dumpRows(config)
      st.shutdown()

    block offersWhenHashConfirmsAnother:
      let config = fresh()
      let b = dir / "offer.sgy"
      shotFile(b, 7, Time0)
      b.at(1_700_000_200)
      var modified: Time
      let id = quickIdentity(b, modified)
      let c1 = seedContentWithChoice(config, id, dir / "elsewhere.sgy",
        modified - initDuration(hours = 2), some(fullHash(b)))
      let c2 = seedContentWithChoice(config, id, b, modified - initDuration(hours = 1),
        none(uint64), edits = killsOf(@[6]))
      var st = start(config)
      holdStep(Hashing)
      doAssert st.checking(b), $st.recordState(b)
      releaseStep(Hashing)
      doAssert st.settle(st.recordState(b) == rsConfirmed and not st.remembering(b).looking),
        $st.recordState(b)
      doAssert st.content(b) == c1, dumpRows(config)
      doAssert st.kills.len == 0, "the unconfirmed kill was applied"
      let offers = st.earlierOf(b)
      doAssert offers.len == 1 and offers[0].doc == recordKey(c2) and offers[0].unconfirmed and
        offers[0].edits.lists[teKilled] == @[6], $offers.mapIt((it.doc, it.unconfirmed))
      st.shutdown()

    block cannotBeReadThenRecovered:
      if modeZeroIsReadable():
        echo "cannotBeReadThenRecovered: skipped (a file of mode 000 is readable here)"
      else:
        let config = fresh()
        let b = dir / "unreadable.sgy"
        shotFile(b, 8, Time0)
        b.at(1_700_000_300)
        rememberKill(config, b, 4)
        b.at(1_700_000_309)
        let perms = getFilePermissions(b)
        var st = start(config)
        holdStep(Hashing)
        doAssert st.checking(b), $st.recordState(b)
        setFilePermissions(b, {})
        releaseStep(Hashing)
        doAssert st.settle(st.jobs.active.len == 0 and
          "cannot be checked" in st.checkingWords(b)), st.checkingWords(b)
        doAssert st.recordState(b) == rsChecking and st.kills.len == 0
        setFilePermissions(b, perms)
        st.show(b)
        doAssert st.settle(st.recordState(b) == rsConfirmed and
          not st.remembering(b).looking), $st.recordState(b) & " " & st.checkingWords(b)
        doAssert st.kills == @[4], $st.kills
        st.shutdown()

    block duplicateJoin:
      let config = fresh()
      let p = dir / "dup-p.sgy"
      let q = dir / "dup-q.sgy"
      shotFile(p, 9, Time0)
      copyFile(p, q)
      p.at(1_700_000_400)
      q.at(1_700_000_460)
      var st = start(config)
      let two = st.addPanel()
      holdStep(Hashing) # (two of one size and ends are hashed at once: held, they stay two)
      st.show(p)
      st.show(q, two)
      doAssert st.settle(st.decided(p) and st.decided(q) and st.shownPath(two) == q)
      doAssert st.recordState(p) == rsNew and st.recordState(q) == rsNew
      st.edit(teKilled, 2)
      st.edit(teKilled, 7, panel = two)
      doAssert st.settle(st.allWritten and inStep(Hashing).len == 2), dumpRows(config)
      doAssert countsIn(config).contents == 2, dumpRows(config)
      releaseStep(Hashing)
      doAssert st.written
      doAssert countsIn(config).contents == 1, dumpRows(config)
      doAssert rowsIn(config)[0].listsOf.lists[teKilled] == @[2, 7], dumpRows(config)
      doAssert st.kills == @[2, 7] and st.kills(two) == @[2, 7], $st.kills & $st.kills(two)
      doAssert st.said("their edits are joined", sevInfo) == 1
      st.shutdown()

    block goneRemade:
      let config = fresh()
      let x = dir / "gone.sgy"
      shotFile(x, 10, Time0)
      var st = start(config)
      st.openFile(x)
      st.edit(teKilled, 3)
      doAssert st.written
      let c = st.content(x)
      otherProgram(config, proc (db: Database) =
        db.writing ch:
          doAssert db.removeContents(ch, [c]) == 1)
      st.edit(teKilled, 5)
      doAssert st.written
      doAssert st.said("record was removed by another viewSEG", sevInfo) == 1
      var rows = rowsWithEdits(config)
      doAssert rows.len == 1 and rows[0].listsOf.lists[teKilled] == @[3, 5], dumpRows(config)
      st.edit(teKilled, 8)
      doAssert st.written
      rows = rowsWithEdits(config)
      doAssert rows.len == 1 and rows[0].listsOf.lists[teKilled] == @[3, 5, 8], dumpRows(config)
      doAssert st.said("record was removed by another viewSEG", sevInfo) == 1
      st.shutdown()

    block twinsAtQuit:
      let config = fresh()
      # about 480 KiB each, so that trace 15 is past the first and last 64 KiB
      let p = dir / "twin-p.sgy"
      let q = dir / "twin-q.sgy"
      shotFile(p, 12, Time0, samples = 4000)
      shotFile(q, 12, Time0, samples = 4000, bump = 1, bumpTrace = 15)
      p.at(1_700_000_500)
      q.at(1_700_000_530)
      block firstRun:
        var st = start(config)
        let two = st.addPanel()
        holdStep(Hashing) # (two of one size and ends are hashed at once: held)
        st.show(p)
        st.show(q, two)
        doAssert st.settle(st.decided(p) and st.decided(q) and st.shownPath(two) == q)
        doAssert st.remembering(p).identity.quick == st.remembering(q).identity.quick
        st.edit(teKilled, 2)
        st.edit(teKilled, 11, panel = two)
        doAssert st.settle(st.allWritten and inStep(Hashing).len == 2), dumpRows(config)
        st.shutdown()
        releaseStep(Hashing)
      block nextRun:
        var st = start(config)
        st.openFile(q)
        doAssert st.recordState(q) == rsConfirmed, $st.recordState(q) & " " & dumpRows(config)
        doAssert st.kills == @[11], "the twin's kill is shown: " & $st.kills
        st.shutdown()

    block sameSizeSameTimeRewrite:
      let config = fresh()
      let b = dir / "same-b.sgy"
      let c = dir / "same-c.sgy"
      shotFile(b, 13, Time0)
      shotFile(c, 14, Time0)
      b.at(1_700_000_600)
      var st = start(config)
      st.openFile(b)
      st.edit(teKilled, 4)
      doAssert st.written
      st.openFile(c)
      let was = getLastModificationTime(b)
      let size = getFileSize(b)
      removeFile(b)
      shotFile(b, 13, Time0, bump = 0.5)
      setLastModificationTime(b, was)
      doAssert getFileSize(b) == size and getLastModificationTime(b) == was
      let before = st.said("was rewritten", sevWarning)
      st.openFile(b)
      doAssert st.said("was rewritten", sevWarning) == before + 1, "the rewrite was not said"
      doAssert st.recordState(b) == rsNew, $st.recordState(b)
      doAssert 4 notin st.kills, "the rewritten file shows the earlier content's kill"
      st.shutdown()

    block linkedUndo:
      let config = fresh()
      let a = dir / "link-a.sgy"
      let a2 = dir / "link-a2.sgy"
      shotFile(a, 15, Time0)
      a.at(1_700_000_700)
      rememberKill(config, a, 3)
      copyFile(a, a2)
      a2.at(1_700_000_700)
      var st = start(config)
      let two = st.addPanel()
      st.openFile(a2)
      doAssert st.recordState(a2) == rsConfirmed and st.kills == @[3], $st.kills
      st.edit(teKilled, 3, on = false)
      st.openFile(a, two)
      doAssert st.recordState(a) == rsConfirmed and st.content(a) == st.content(a2)
      doAssert st.kills.len == 0 and st.kills(two).len == 0,
        "the kill taken back came back: " & $st.kills & $st.kills(two)
      st.edit(teKilled, 5, panel = two)
      doAssert st.kills == @[5] and st.kills(two) == @[5]
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.kills.len == 0 and st.kills(two).len == 0,
        "Undo on the copy did not take the kill off: " & $st.kills & $st.kills(two)
      doAssert st.written
      doAssert editsAt(config, a).isEmpty, dumpRows(config)
      st.shutdown()

    block quitWhileChecking:
      let config = fresh()
      let b = dir / "quit-checking.sgy"
      shotFile(b, 16, Time0)
      b.at(1_700_000_800)
      rememberKill(config, b, 4)
      let row = rowAt(config, b).get.edits.get
      b.at(1_700_000_809)
      block run2:
        var st = start(config)
        holdStep(Hashing)
        doAssert st.checking(b), $st.recordState(b)
        st.edit(teKilled, 9)
        doAssert st.said("its edits wait", sevWarning) == 1
        st.shutdown()
        releaseStep(Hashing)
      doAssert rowAt(config, b).get.edits.get == row, dumpRows(config)
      block run3:
        var st = start(config)
        st.show(b)
        doAssert st.settle(st.recordState(b) == rsConfirmed and
          not st.remembering(b).looking), $st.recordState(b)
        doAssert st.kills == @[4], $st.kills
        st.shutdown()

    proc unreadable(config, y: string; lists: string) =
      ## A row whose lists cannot be read: said once, an edit is shown, the row left as it is.
      let bad = seedRow(config, y, lists, "")
      var st = start(config)
      st.openFile(y)
      doAssert st.said("cannot all be read", sevWarning) == 1
      st.edit(teKilled, 2)
      doAssert st.kills == @[2], "the edit was not shown: " & $st.kills
      doAssert st.written
      doAssert rowAt(config, y).get.edits.get == bad, "the row that cannot be read was written"
      st.shutdown()

    block extraKeptAndUnreadable:
      let config = fresh()
      const Extra = "(laterPart (weight 7))"
      let x = dir / "extra.sgy"
      shotFile(x, 17, Time0)
      x.at(1_700_000_900)
      discard seedRow(config, x, editPartsText(killsOf(@[1])), Extra)
      var st = start(config)
      st.openFile(x)
      doAssert st.recordState(x) == rsConfirmed and st.kills == @[1], $st.kills
      st.edit(teKilled, 2)
      doAssert st.written
      let row = rowAt(config, x).get
      doAssert row.listsOf.lists[teKilled] == @[1, 2] and row.edits.get.extra == Extra,
        dumpRows(config)
      st.shutdown()
      let y = dir / "unreadable-row.sgy"
      shotFile(y, 18, Time0)
      y.at(1_700_000_950)
      unreadable(fresh(), y, "(editParts (killed \"x\"))")

    block removedIdReused:
      # another program forgets the content of the newest id and makes one of another file,
      # which SQLite may give the same id: this run's next write is not that file's
      let config = fresh()
      let x = dir / "reused.sgy"
      shotFile(x, 19, Time0)
      var st = start(config)
      st.openFile(x)
      st.edit(teKilled, 3)
      doAssert st.written
      let c = st.content(x)
      var other: ContentId
      otherProgram(config, proc (db: Database) =
        db.writing ch:
          doAssert db.removeContents(ch, [c]) == 1
          other = db.upsertContent(ch, 999, 12345, none(uint64), 0, nsOf(getTime()))
          doAssert db.upsertSighting(ch, other, "/elsewhere/g.sgy", "g.sgy", 1, nsOf(getTime()))
          doAssert db.writeEdits(ch, other, 0, killsOf(@[9]).toEditsRow(nsOf(getTime()))).
            outcome == ewWritten)
      st.edit(teKilled, 5)
      doAssert st.written
      let theirs = rowsIn(config).filterIt(it.size == 999)
      doAssert theirs.len == 1 and theirs[0].listsOf.lists[teKilled] == @[9],
        "another file's row was written over (content " & $int64(other) & ", ours " &
        $int64(c) & "): " & dumpRows(config)
      doAssert editsAt(config, x).lists[teKilled] == @[3, 5], dumpRows(config)
      st.shutdown()

    block notEditParts:
      # lists that are not the edit parts at all
      let y = dir / "not-edit-parts.sgy"
      shotFile(y, 20, Time0)
      y.at(1_700_000_990)
      unreadable(fresh(), y, "(killed \"x\")")

    block reshowBusyStore:
      # shown again at its size and time: only its ends are read, the store not waited for
      let config = fresh()
      let f = dir / "reshow-f.sgy"
      let h = dir / "reshow-h.sgy"
      shotFile(f, 31, Time0)
      shotFile(h, 32, Time0)
      var st = start(config)
      st.openFile(f)
      st.edit(teKilled, 1)
      doAssert st.written
      st.openFile(h)
      st.holdStore(4000)
      let began = getMonoTime()
      st.show(f)
      doAssert st.settle(st.shownPath == f and not st.editsChecking(f)),
        st.checkingWords(f)
      doAssert getMonoTime() - began < initDuration(milliseconds = 2500),
        "the edits waited for the store: " & $(getMonoTime() - began)
      st.edit(teKilled, 2)
      doAssert st.kills == @[1, 2], "the edit was refused: " & $st.kills
      st.shutdown()

    block lateWarningAtQuit:
      # a warning of the disk thread that comes while the quit hands records over is said
      let config = fresh()
      let x = dir / "late.sgy"
      shotFile(x, 33, Time0)
      var st = start(config)
      st.openFile(x)
      st.holdStore(1500)
      st.edit(teKilled, 3) # (a write the hand-over waits for)
      const Late = "Could not save the test's document: a disk that failed at the quit"
      st.inbox.poster.post Msg(job: NoJob, kind: mkLog, entry: LogEntry(severity: sevWarning,
        source: "files", text: Late))
      st.shutdown()
      doAssert st.said(Late, sevWarning) == 1, "the late warning was not said"

    block joinedCandidates:
      if modeZeroIsReadable():
        echo "joinedCandidates: skipped (a file of mode 000 is readable here)"
      else:
        # a file checked against two rows of one content keeps neither the row joined away
        let config = fresh()
        let p = dir / "jc-p.sgy"
        let q = dir / "jc-q.sgy"
        let r = dir / "jc-r.sgy"
        shotFile(p, 34, Time0)
        copyFile(p, q)
        copyFile(p, r)
        p.at(1_700_001_000)
        q.at(1_700_001_060)
        r.at(1_700_001_120)
        var st = start(config)
        let two = st.addPanel()
        holdStep(Hashing)
        st.show(p)
        st.show(q, two)
        doAssert st.settle(st.decided(p) and st.decided(q) and st.shownPath(two) == q)
        st.edit(teKilled, 2)
        st.edit(teKilled, 7, panel = two)
        doAssert st.settle(st.allWritten and countsIn(config).contents == 2), dumpRows(config)
        doAssert st.checking(r), $st.recordState(r)
        doAssert st.remembered[st.rememberedAt(r)].candidates.len == 2
        setFilePermissions(r, {}) # (its hash fails: it stays checked)
        releaseStep(Hashing)
        doAssert st.settle(st.jobs.active.len == 0 and st.allWritten and
          countsIn(config).contents == 1), dumpRows(config)
        let kept = rowsIn(config)[0].id
        let left = st.remembered[st.rememberedAt(r)].candidates
        doAssert left.allIt(it.id == kept), "a row joined away is still a candidate"
        setFilePermissions(r, {fpUserRead, fpUserWrite})
        st.shutdown()

    block linkedCopySighted:
      # the copy bound with the file is seen too: next run its stamp confirms it, no hash
      let config = fresh()
      let f = dir / "ls-f.sgy"
      let g = dir / "ls-g.sgy"
      shotFile(f, 35, Time0, samples = 4000)
      copyFile(f, g)
      f.at(1_700_002_000)
      g.at(1_700_002_030)
      block run1:
        var st = start(config)
        let two = st.addPanel()
        st.openFile(f)
        st.openFile(g, two)
        st.edit(teKilled, 2)
        doAssert st.written
        doAssert st.remembering(g).content == st.remembering(f).content and
          st.remembering(g).content != 0, dumpRows(config)
        st.shutdown()
      var st = start(config)
      holdStep(Hashing)
      st.show(g)
      doAssert st.settle(st.shownPath == g and st.decided(g)), $st.recordState(g)
      doAssert st.recordState(g) == rsConfirmed and inStep(Hashing).len == 0,
        "the copy was hashed again: " & $st.recordState(g)
      doAssert st.kills == @[2], $st.kills
      releaseStep(Hashing)
      st.shutdown()

    block closeProjectBusy:
      # a write in flight and an edit behind it at a project change: both stored
      let config = fresh()
      let field = fx.dir / "busy-field"
      createDir(field)
      let z = field / "busy.sgy"
      shotFile(z, 36, Time0)
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "busy-job",
        dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.openFile(z)
      st.edit(teKilled, 7)
      doAssert st.written
      st.holdStore(300)
      st.edit(teKilled, 8)
      discard st.drainInbox() # the write of 8 in flight
      st.edit(teKilled, 9)
      let db = st.recordsFile
      st.apply Command(kind: ckCloseProject)
      doAssert not st.inProject
      doAssert editsIn(db, z).lists[teKilled] == @[7, 8, 9], dumpOf(db)
      doAssert st.said("before the project changed", sevWarning) == 0
      st.shutdown()

    block sameTimeTwins:
      # two files of one size, ends and time, other middles, at two paths: never one row
      let config = fresh()
      let p = dir / "st-p.sgy"
      let q = dir / "st-q.sgy"
      shotFile(p, 37, Time0, samples = 4000)
      shotFile(q, 37, Time0, samples = 4000, bump = 1, bumpTrace = 15)
      p.at(1_700_003_000)
      q.at(1_700_003_000)
      var st = start(config)
      let two = st.addPanel()
      holdStep(Hashing)
      st.show(p)
      st.show(q, two)
      doAssert st.settle(st.decided(p) and st.decided(q) and st.shownPath(two) == q)
      st.edit(teKilled, 2)
      doAssert st.settle(st.allWritten), dumpRows(config)
      st.edit(teKilled, 11, panel = two)
      doAssert st.settle(st.allWritten), dumpRows(config)
      doAssert countsIn(config).contents == 2, "the twins are one row: " & dumpRows(config)
      doAssert st.kills == @[2] and st.kills(two) == @[11], $st.kills & $st.kills(two)
      releaseStep(Hashing)
      doAssert st.written
      st.shutdown()

    block writeFailSaidAndReset:
      # a write another program's lock refuses is said; once one is made, the next failure
      # is said again
      let config = fresh()
      let f = dir / "wf.sgy"
      shotFile(f, 38, Time0)
      storeBusyMs = 300
      var st = start(config)
      st.openFile(f)
      st.edit(teKilled, 1)
      doAssert st.written
      proc locked(st: var AppState; trace: int): int =
        var conn = open(recordsFileIn(config), RecordsAppId, Migrations, dmReadWrite)
        let before = st.said("cannot be written", sevWarning)
        conn.exec("BEGIN IMMEDIATE")
        st.edit(teKilled, trace)
        doAssert waitUntil((discard st.drainInbox(); st.said("cannot be written",
          sevWarning) > before), initDuration(seconds = 10)), "the failure was not said"
        conn.exec("COMMIT")
        conn.close()
        st.said("cannot be written", sevWarning)
      doAssert st.locked(2) == 1
      st.edit(teKilled, 3)
      doAssert st.written
      doAssert st.locked(4) == 2, "the second failure was not said"
      st.edit(teKilled, 5)
      doAssert st.written
      doAssert editsAt(config, f).lists[teKilled] == @[1, 2, 3, 4, 5], dumpRows(config)
      st.shutdown()
      storeBusyMs = 30_000

    block lookupAskedAgain:
      # a lookup with no answer in `lookupWait` is asked again, said once, and decided later.
      # Seen to fail with the database's own look at its open on the interactive lane: the
      # open waited behind it for the held store, and the lookup was answered, never asked
      # again
      let config = fresh()
      let f = dir / "reask.sgy"
      shotFile(f, 39, Time0)
      lookupWait = initDuration(milliseconds = 300)
      jobAskMs = 200 # (the identification's own ask gives up first)
      var st = start(config)
      doAssert st.settle(st.recordsReady)
      st.holdStore(2500)
      st.show(f)
      doAssert waitUntil((discard st.drainInbox(); st.said("asked again") >= 1),
        initDuration(seconds = 15)), $st.recordState(f)
      doAssert st.editsChecking(f)
      lookupWait = initDuration(seconds = 10)
      jobAskMs = 10_000
      doAssert waitUntil((discard st.drainInbox(); st.decided(f)), initDuration(seconds = 20))
      doAssert st.recordState(f) == rsNew
      st.shutdown()

when isMainModule:
  main()
