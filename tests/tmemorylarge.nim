## What is remembered about a file, with large lists: a million traces killed one in two
## (a row of about 7 MB) written through the store thread (`core/records/storethread`) and read
## back whole from the records database; a file's list of a million rows as CSV (about 25 MB)
## is imported, read and taken apart off the UI thread, so no frame that takes it in is held;
## the traces past the file's last are said and left out.
##
## (The CSV of a million rows took 505 ms to take apart in a release build, on the UI thread
## before: `takeImported`.)
##
## Runs alone: it bounds the time a frame takes (25 ms) and reports the time a million kills
## take to be made a row and handed over.

import std/[monotimes, options, os, strutils, times]
import viewSEG/core/[edits, inbox, state]
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema, storeprotocol, storethread]
import utils/[fixtures, owntime, records, waiting]

proc waitFor(box: Inbox; pred: proc (m: Msg): bool): Msg =
  ## The first message posted to `box` that `pred` holds for, waited for (the others dropped).
  var got: seq[Msg]
  var found = false
  let deadline = getMonoTime() + Patience
  while not found and getMonoTime() < deadline:
    box.drainInto(got)
    for m in got.mitems:
      if not found and pred(m): (result, found) = (move m, true)
    got.setLen 0
    if not found: sleep 1
  doAssert found, "no message came"

proc answerTo(box: Inbox; id: RequestId): Answer =
  ## The answer to request `id` of the store thread posting to `box`, waited for.
  box.waitFor(proc (m: Msg): bool =
    m.kind in {mkRecordsWritten, mkRecordsDone} and m.recAnswer.request == id).recAnswer

proc storeOf(box: Inbox; th: StoreThread; path: string): StoreId =
  ## The records database at `path`, opened by `th` and ready.
  let store = th.openStore(path, skUser)
  let m = box.waitFor(proc (m: Msg): bool =
    m.kind == mkRecordsState and m.recStatus.store == store and
      m.recStatus.state != ssOpening)
  doAssert m.recStatus.state == ssReady, $m.recStatus
  store

proc main*() =

  let tmp = getTempDir() / ("viewseg_tmemorylarge_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block millionScattered:
    let box = initInbox()
    var th = newStoreThread(box.poster)
    let path = tmp / RecordsFile
    let store = box.storeOf(th, path)
    let now = nsOf(getTime())
    let made = box.answerTo(th.send(writeRequest(store, @[contentOp(1 shl 33, 0xfeed'u64,
      some(7'u64), 2_000_000, now, tmp / "big.sgy", "big.sgy", now)])))
    doAssert made.kind == akOk and made.results.len == 1 and made.results[0].failed.len == 0
    let id = made.results[0].id
    var l = EditLists()
    for i in 0 ..< 1_000_000: l.lists[teKilled].add 2 * i
    let t0 = ownTime()
    let sent = th.send(writeRequest(store, @[editsOp(id, 0, toEditsRow(l, now))]))
    let took = ownTime() - t0
    echo "tmemorylarge: a million kills made a row and handed over in ",
      took.inMilliseconds, " ms"
    let ans = box.answerTo(sent)
    doAssert ans.kind == akOk and ans.results[0].failed.len == 0, ans.results[0].failed
    doAssert ans.results[0].edits.outcome == ewWritten, $ans.results[0].edits.outcome
    th.stop()
    var d = open(path, RecordsAppId, Migrations, dmReadOnly)
    try:
      let row = d.editsOf(id)
      doAssert row.isSome and row.get.lists.len > 4 shl 20, "not a large row"
      var problems: seq[string] = @[]
      var outside = 0
      doAssert row.get.toEditLists(problems, high(int), outside) == l,
        "the large row did not read back whole"
      doAssert problems.len == 0, $problems
    finally:
      d.close()

  block millionRowsImported:
    withFixtures fx:
      let a = fx.surveySegy()
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.decided(a)), $st.recordState(a)
      let n = st.sessions[0].len
      var csv = CsvHeader & "\n"
      for i in 0 ..< 1_000_000: csv.add $(2 * i + 1) & ",1234,567,killed,big.sgy\n"
      let list = fx.dir / "big.csv"
      writeFile(list, csv)
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: list)
      var longest = Duration()
      proc logText(st: AppState): string =
        for e in st.log: result.add e.text & "\n"
      doAssert waitUntil((
        let t0 = ownTime()
        discard st.drainInbox()
        longest = max(longest, ownTime() - t0)
        not st.editsOf(0).isEmpty or "Cannot import" in st.logText), initDuration(seconds = 60))
      let said = st.logText
      doAssert not st.editsOf(0).isEmpty, said
      doAssert st.editsOf(0).len(teKilled) == (n + 1) div 2, $st.editsOf(0).len(teKilled)
      doAssert "past the last trace" in said, said
      doAssert longest < initDuration(milliseconds = 25),
        "taking in the import held a frame " & $longest.inMilliseconds & " ms"
      doAssert st.settle(st.allWritten)
      doAssert editsAt(fx.dir / "config", a).lists[teKilled].len == (n + 1) div 2,
        dumpRows(fx.dir / "config")
      st.shutdown()

  removeDir(tmp)
  echo "tmemorylarge: ok"

when isMainModule:
  main()
