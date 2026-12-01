## The store thread (`core/records/storethread`): a write then a lookup sees the
## write; a request of 5000 writes is one commit; edit writes are applied in order with
## their own `expected` (two callers expecting one revision: one is written, one a
## conflict with the stored row; a chain counting up ends at the same revision in one
## turn or three; a chain whose first conflicts conflicts throughout); a bulk write
## holds only guarded writes and an older bulk value never replaces a newer one handed
## in later; an interactive request is served between two bulk chunks; another
## connection's write is noticed and posted, and the thread's own are not, also after a
## foreign commit that changed no content; a compare-and-set conflict between two store
## threads on one file is reported with the stored row; a request that fails in a run
## is rolled back alone; an `ask` at its deadline returns the timeout and the thread
## goes on (its late answer dropped); `ask` is refused on the store thread; `stop` with
## requests queued commits the interactive ones and drops the bulk ones, and with a
## short deadline reports that it did not finish; a database that cannot be opened is
## unavailable with the reason and its requests are answered; a closed database is off
## `isStoreFile`'s list, and closing an unknown one is refused.
##
## Seen to fail: with a request's writes not in a savepoint of their own, the middle
## request's failure failed the other two; with `treatIfOlderOp` run as a plain treat,
## "the user's new stays"; with the edit writes of a run collapsed into the last (the
## earlier design), "the second is a conflict"; with a bulk chunk taken before the
## interactive requests, "between: the lookup waited for the whole bulk write"; with the
## asker freeing the waiter when it gives up (no count for the thread), AddressSanitizer
## reported a heap-use-after-free in `deliver` (`asksAtTheDeadline`); with `ask` not
## refusing on the store thread, "refused: ask ran on the store thread"; with the stop
## not running the interactive queue, "no answer to request" in `stopWithRequestsQueued`;
## with the poll keeping its last change number when no content changed, "an own write
## was reported as foreign"; with a close removing the slot before a later write was
## taken, the words were "there is no such database" instead of the closing ones; with
## the new open's state posted before the old view was dropped, "the replaced open's
## view is gone".
##
## A project's records opened through the thread (`openProject`, by the decision tables of
## `traveldecide`), with real files in temporary folders: every row of the writable table and
## of the read-only table (the outcome, which files exist afterwards, the working copy's meta
## and content, the words, the status the write-back will read); a project with no id and
## one with no key folder touch nothing; a read-only project makes nothing and removes only
## its own fetched copy, and its view is gone at the close; an older-version folder copy is
## held, not renamed; a working copy with unreadable meta (or another project's) is set aside
## whole; stale fetched copies and snapshots go and set-aside files stay; a failed write
## (the file-system hook, one or two in a row) at every step of the new, take, set-aside and
## unreadable-meta paths leaves the old state, the new one, or the one between with the
## records whole and set aside.
##
## A run that dies (a child process ended at each file-system call of an open) leaves the
## records whole and in a state the next open understands, for a take, rows 11 and 13 and an
## unreadable working copy: the next open's row is the take's own or "in step with the folder's
## copy", every set-aside file is named in its words with `offerImport` set (unless the dead
## run had told of it), and the open after says nothing more. Also: a fetched copy of another
## run is swept only when old; a read-only open with no key folder makes nothing; a leftover
## journal or write-ahead log with no working copy is told in plain words; a store replaced by
## a newer open drops its view; a working copy that cannot be opened after the take names the
## aside.
##
## Seen to fail for travel (the code edited, the test run, the edit undone): without the
## project id written into the working meta, "carries the project's id"; with set-aside files
## swept as stale, "the aside is named"; a read-only open sweeping the key folder, the view
## row; a failed set-aside ignored, "st.state == ssReady or kind == cBad" (the fetched copy
## taken over the working copy); an unreadable meta not noticed, row 2 after the aside; the
## words of the rename said before it is made, "no word of a rename"; the pending copy not
## confirmed, the base after row 10; the view not removed at the close, "the view is
## removed"; no guard for a missing key folder, "an id with no key folder"; the taken copy's
## id not made the base, row 2's base; no note in the aside, "says when and why"; the hold
## mapped to a normal write-back, row 14; with the working meta written after the rename
## instead of before it, the dying runs' next open ("third:"); with the announcement of
## asides left out, "the aside is announced"; with the age test of fetched copies left out,
## the stale files; with the put-back left out, "put back when the take fails"; with the
## leftover words left out, "A leftover"; with the key-folder guard left out, "There are no
## records to show"; with the view not dropped on replacement, "the replaced open's view is
## gone"; with the aside not named when the reopen fails, the reopen block. The suffix test
## of the sweep is not covered: the file system refuses other names itself.
##
## Runs alone: it times things (a poll within 2 s, deadlines of tens of milliseconds).

import std/[algorithm, atomics, monotimes, options, os, strutils, times]
import viewSEG/core/[diskio, inbox, treatas]
import viewSEG/core/store/db
import viewSEG/core/[filesystem]
import viewSEG/core/records/[queries, schema, storeprotocol, storethread, traveldecide,
  travelnames, travelopen, travelstore]
import utils/waiting

const Now = 1_763_200_961_123_456_789'i64

type Mail = object
  ## Everything the thread posted so far, in order.
  box: Inbox
  all: seq[Msg]

proc tempFolder(name: string): string =
  result = getTempDir() / ("trecordthread-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc pump(m: var Mail) =
  var got: seq[Msg]
  m.box.drainInto(got)
  for x in got:
    m.all.add x

proc isAnswer(x: Msg): bool =
  x.kind in {mkRecordsLookedUp, mkRecordsWritten, mkRecordsPage, mkRecordsPlan, mkRecordsDone}

proc indexOf(m: var Mail; pred: proc (x: Msg): bool; since = 0): int =
  ## The first message from `since` that `pred` holds for, waiting for one; -1 on timeout.
  let deadline = getMonoTime() + initDuration(seconds = 30)
  result = -1
  while result < 0 and getMonoTime() < deadline:
    m.pump()
    for i in since..<m.all.len:
      if pred(m.all[i]):
        result = i
        break
    if result < 0:
      sleep 2

proc answerTo(m: var Mail; id: RequestId; final = false): Answer =
  ## The answer to request `id` (for a bulk write: its last), waited for.
  let at = m.indexOf(proc (x: Msg): bool =
    x.isAnswer and x.recAnswer.request == id and (not final or x.recAnswer.final))
  doAssert at >= 0, "no answer to request " & $id
  m.all[at].recAnswer

proc stateOf(m: var Mail; store: StoreId; states: set[StoreState]): StoreStatus =
  let at = m.indexOf(proc (x: Msg): bool =
    x.kind == mkRecordsState and x.recStatus.store == store and x.recStatus.state in states)
  doAssert at >= 0, "the state of store " & $store & " never became one asked for"
  m.all[at].recStatus

type Rig = object
  mail: Mail
  th: StoreThread

proc newRig(): Rig =
  result.mail.box = initInbox()
  result.th = newStoreThread(result.mail.box.poster())

proc opened(r: var Rig; path: string; mode = dmReadWrite): StoreId =
  result = r.th.openStore(path, skProject, mode)
  discard r.mail.stateOf(result, {ssReady, ssReadOnly, ssUnavailable})

proc contentAt(i: int; path = ""): WriteOp =
  contentOp(1000 + i, uint64(i + 1), none(uint64), 0, Now, path, "f" & $i & ".sgy", Now)

proc newContent(r: Rig; store: StoreId; i: int): ContentId =
  let ans = r.th.ask(writeRequest(store, @[contentAt(i)]), 30_000)
  doAssert ans.kind == akOk and ans.results[0].failed.len == 0
  ans.results[0].id

proc editsRow(killed: int64): EditsRow =
  EditsRow(changedAt: Now, killed: killed, lists: "(editParts)")

proc contentCount(d: Database): int64 =
  d.counts.contents

proc stampOf(i: int): LookupItem =
  LookupItem(path: "/d/f" & $i & ".sgy", stamp: Stamp(size: 1000 + i, quick: uint64(i + 1),
    modified: Now))

var refused: Atomic[int]

proc askOnStoreThread(th: ptr StoreThread) {.thread.} =
  markStoreThread()
  try:
    discard th[].ask(lookupRequest(StoreId(1), @[]), 100)
  except AssertionDefect:
    refused.store 1


# ----------------------------------------------------- a project's records ---

const
  Pid = "0123456789abcdef0123456789abcdef"
  Other = "fedcba9876543210fedcba9876543210"
  BaseCopy = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  Stamp = "4096 1763200961"

type
  Fx = object
    ## One scenario's folders: the project folder, the key folder of the working copies and
    ## a scratch folder for making copies.
    root, key, folder, scratch: string

  FCopy = object
    ## A copy made for the project folder.
    copyId: string
    generation: int64

var fxCount = 0

proc scenario(dir, name: string): Fx =
  inc fxCount
  result.root = dir / (name & $fxCount)
  result.key = result.root / "key"
  result.folder = result.root / "project"
  result.scratch = result.root / "scratch"
  createDir(result.folder)
  createDir(result.scratch)

proc work(fx: Fx): string =
  fx.key / WorkingName

proc folderFile(fx: Fx): string =
  fx.folder / FolderCopyName

proc names(dir: string): seq[string] =
  ## The file names in `dir`, sorted; none when it is not there. The `-wal` and `-shm` files a
  ## read-only look at a database makes are left out.
  if dirExists(dir):
    for k, p in walkDir(dir):
      let n = p.extractFilename
      if not (n.endsWith("-wal") or n.endsWith("-shm")):
        result.add n
    result.sort

proc asides(fx: Fx): seq[string] =
  for n in fx.key.names:
    if n.startsWith("aside-"): result.add n

proc scalarText(path, sql: string): string =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    let st = c.prepare(sql)
    result = if st.step(): st.columnText(0) else: ""
  finally:
    c.close()

proc contents(path: string): string =
  ## The sizes of the contents a database holds, sorted and joined; "none" for no file.
  if fileExists(path):
    scalarText(path, "SELECT coalesce(group_concat(size), '') FROM " &
      "(SELECT size FROM content ORDER BY size)")
  else:
    "none"

proc metaOf(path: string): TravelMeta =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    result = c.readTravelMeta
  finally:
    c.close()

proc seqOf(path: string): int64 =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    result = c.currentSeq
  finally:
    c.close()

proc makeLocal(fx: Fx; tag: int; changeSeq, writtenSeq: int64; baseCopy = ""; baseGen = 0'i64;
    pendingCopy = ""; pendingSeq = 0'i64; id = Pid) =
  ## The working copy: one content of size `tag`, the counts and the base as given.
  createDir(fx.key)
  var c = open(fx.work, RecordsAppId, Migrations)
  try:
    c.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
      $tag & ", 1, 1, 1, " & $changeSeq & ")"
    c.exec "UPDATE meta SET int = " & $changeSeq & " WHERE key = 'changeSeq'"
    c.writeTravelMeta(TravelMeta(projectId: id, baseCopyId: baseCopy, baseGeneration: baseGen,
      baseStamp: "old", writtenSeq: writtenSeq, pendingCopyId: pendingCopy,
      pendingSeq: pendingSeq, projectFolder: "/old", projectName: "old"))
  finally:
    c.close()

proc makeFolder(fx: Fx; tag: int; baseGen = 0'i64): FCopy =
  ## A copy in the project folder holding one content of size `tag`, generation baseGen + 1.
  let w = fx.scratch / "w.vsdb"
  let o = fx.scratch / "o.vsdb"
  removeFile w
  removeFile o
  var c = open(w, RecordsAppId, Migrations)
  try:
    c.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
      $tag & ", 1, 1, 1, 3)"
    c.exec "UPDATE meta SET int = 3 WHERE key = 'changeSeq'"
    c.writeTravelMeta(TravelMeta(projectId: Pid, baseGeneration: baseGen))
    let m = c.makeFolderCopy(o, TravelMeta(projectId: Pid, baseGeneration: baseGen,
      writtenBy: "host user"))
    result = FCopy(copyId: m.copyId, generation: m.generation)
  finally:
    c.close()
  removeFile fx.folderFile
  moveFile(o, fx.folderFile)

proc patchVersion(path: string; version: int) =
  ## Puts `version` in the file's schema version field (a header edit by hand).
  var f: File
  doAssert open(f, path, fmReadWriteExisting)
  f.setFilePos(60)
  f.write "\0\0\0" & char(version)
  f.close()

proc garbage(fx: Fx) =
  writeFile(fx.folderFile, "this is not a database at all, nor a copy of one\n")

proc tweakLocal(fx: Fx; sql: string) =
  var c = open(fx.work, RecordsAppId, Migrations)
  try:
    c.exec sql
  finally:
    c.close()

proc spec(fx: Fx; fetch: bool; writable = true; id = Pid; fetchError = ""): TravelSpec =
  ## The request for the scenario; `fetch` copies the project folder's file into the key
  ## folder as the open job would.
  var incoming = ""
  if fetch:
    createDir(fx.key)
    incoming = fx.key / incomingName(getCurrentProcessId())
    copyFile(fx.folderFile, incoming)
  TravelSpec(keyFolder: fx.key, incoming: incoming, incomingStamp: Stamp, projectId: id,
    folder: fx.folder, name: "proj", writable: writable, fetchError: fetchError)

proc runOpen(r: var Rig; sp: TravelSpec): StoreStatus =
  ## Opens the project, takes the state it settles on, and closes it again.
  let id = r.th.openProject(sp)
  result = r.mail.stateOf(id, {ssReady, ssReadOnly, ssUnavailable})
  discard r.th.closeStore(id)
  discard r.mail.stateOf(id, {ssClosed})

proc folderBytes(fx: Fx): string =
  if fileExists(fx.folderFile): readFile(fx.folderFile) else: ""

proc said(st: StoreStatus; part: string): bool =
  part in st.travel.words

var failLo, failHi, failSeen: Atomic[int]
var failPrefix: string

proc failHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Fails the writes (calls of kind `foWrite`) numbered `failLo`..`failHi` under `failPrefix`.
  {.cast(gcsafe).}:
    if op == foWrite and path.startsWith(failPrefix):
      let n = failSeen.fetchAdd(1) + 1
      if n >= failLo.load and n <= failHi.load:
        raise newException(OSError, "injected failure of write " & $n & " at " & path)

proc corruptHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## When the folder of `failPrefix` is synced and a working copy stands there, the working
  ## copy is replaced by junk: the moment after a rename has put it in place.
  {.cast(gcsafe).}:
    if op == foWrite and path == failPrefix and fileExists(failPrefix / WorkingName):
      try:
        writeFile(failPrefix / WorkingName, "junk, not a database")
      except IOError:
        discard

proc travelBlocks(dir: string) =
  var r = newRig()

  block row1NothingAnywhere:
    let fx = scenario(dir, "r1")
    let st = r.runOpen(fx.spec(false))
    doAssert st.state == ssReady and st.travel.row == 1 and st.travel.outcome == ooNewEmpty
    doAssert st.travel.words == "" and st.travel.severity == svNone
    doAssert st.travel.writeBack == wbNormal
    doAssert fx.key.names == @[WorkingName], $fx.key.names
    doAssert contents(fx.work) == ""
    let m = fx.work.metaOf
    doAssert m.projectId == Pid and m.projectFolder == fx.folder and m.projectName == "proj" and
      m.lastOpenedAt > 0, "the working copy carries the project's id"
    doAssert m.baseCopyId == "" and fx.folder.names.len == 0

  block row2FolderBecomesWorking:
    let fx = scenario(dir, "r2")
    let f = fx.makeFolder(7)
    let before = fx.folderBytes
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssReady and st.travel.row == 2 and st.travel.outcome == ooTakeFolder
    doAssert st.travel.words == "" and st.travel.writeBack == wbNormal
    doAssert fx.key.names == @[WorkingName], "the fetched copy was taken: " & $fx.key.names
    doAssert contents(fx.work) == "7"
    let m = fx.work.metaOf
    doAssert m.baseCopyId == f.copyId and m.baseGeneration == f.generation and
      m.baseStamp == Stamp and m.projectId == Pid and m.writtenSeq == fx.work.seqOf and
      m.pendingCopyId == "" and m.copyId == "", "the base is the copy taken"
    doAssert fx.folderBytes == before, "the project folder's file is as it was"

  block row3FetchFailed:
    let fx = scenario(dir, "r3")
    let st = r.runOpen(fx.spec(false, fetchError = "the share went away"))
    doAssert st.state == ssUnavailable and st.travel.row == 3 and
      st.travel.outcome == ooSessionOnly and st.travel.severity == svWarning
    doAssert st.said("share went away") and st.travel.writeBack == wbNever
    doAssert fx.key.names.len == 0, "nothing was made: " & $fx.key.names

  block row4FolderDamaged:
    let fx = scenario(dir, "r4")
    fx.garbage
    let before = fx.folderBytes
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssReady and st.travel.row == 4 and
      st.travel.outcome == ooAsideFolderNewEmpty and st.travel.writeBack == wbBlocked
    doAssert st.travel.folderAside.startsWith(fx.folder / "damaged-") and
      st.travel.folderAside.endsWith(".vsdb")
    doAssert "renamed to " & st.travel.folderAside in st.travel.afterWords
    doAssert "renamed" notin st.travel.words and st.said("not changed"),
      "no word of a rename that was not made"
    doAssert fx.folder.names == @[FolderCopyName] and fx.folderBytes == before,
      "the project folder is as it was"
    doAssert fx.key.names == @[WorkingName] and contents(fx.work) == ""

  block row5FolderNewer:
    let fx = scenario(dir, "r5")
    discard fx.makeFolder(7)
    patchVersion(fx.folderFile, 2)
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssUnavailable and st.travel.row == 5 and
      st.travel.outcome == ooSessionOnly and st.said("newer version")
    doAssert fx.key.names.len == 0, "the fetched copy is gone and nothing was made"

  block row6AndRow7NoFolderFile:
    let fx = scenario(dir, "r6")
    fx.makeLocal(5, 2, 2)
    let st = r.runOpen(fx.spec(false))
    doAssert st.travel.row == 6 and st.travel.outcome == ooUseLocal and st.travel.words == ""
    doAssert st.travel.writeBack == wbNormal and not st.travel.expectAbsent
    # it had a base: the folder's file was removed
    let fy = scenario(dir, "r6b")
    fy.makeLocal(5, 2, 2, baseCopy = BaseCopy, baseGen = 3)
    let sy = r.runOpen(fy.spec(false))
    doAssert sy.travel.row == 6 and sy.travel.outcome == ooUseLocalWriteBack and
      sy.travel.severity == svWarning and sy.travel.expectAbsent and
      sy.travel.writeBack == wbAtOnce, "written back at once, expecting no file"
    doAssert fy.work.metaOf.baseCopyId == BaseCopy and contents(fy.work) == "5"
    let fz = scenario(dir, "r7")
    fz.makeLocal(5, 4, 2)
    let sz = r.runOpen(fz.spec(false))
    doAssert sz.travel.row == 7 and sz.travel.outcome == ooUseLocalWriteBack and
      sz.travel.severity == svInfo and sz.travel.expectAbsent
    doAssert contents(fz.work) == "5" and fz.work.metaOf.writtenSeq == 2

  block row8And9FolderIsBase:
    let fx = scenario(dir, "r8")
    let f = fx.makeFolder(7)
    fx.makeLocal(5, 3, 3, baseCopy = f.copyId, baseGen = f.generation)
    let st = r.runOpen(fx.spec(true))
    doAssert st.travel.row == 8 and st.travel.outcome == ooUseLocal and st.travel.words == ""
    doAssert contents(fx.work) == "5", "the working copy is used, the folder's not taken"
    doAssert fx.key.names == @[WorkingName], "the fetched copy is gone: " & $fx.key.names
    doAssert fx.work.metaOf.baseStamp == Stamp and fx.work.metaOf.baseCopyId == f.copyId
    let fy = scenario(dir, "r9")
    let g = fy.makeFolder(7)
    fy.makeLocal(5, 6, 3, baseCopy = g.copyId, baseGen = g.generation)
    let sy = r.runOpen(fy.spec(true))
    doAssert sy.travel.row == 9 and sy.travel.outcome == ooUseLocalWriteBack and
      sy.travel.severity == svInfo and not sy.travel.expectAbsent
    doAssert contents(fy.work) == "5" and fy.asides.len == 0

  block row10FolderIsPending:
    let fx = scenario(dir, "r10")
    let f = fx.makeFolder(7)
    fx.makeLocal(5, 3, 1, baseCopy = BaseCopy, baseGen = 1, pendingCopy = f.copyId,
      pendingSeq = 3)
    let st = r.runOpen(fx.spec(true))
    doAssert st.travel.row == 8 and st.travel.confirmPending and
      st.travel.outcome == ooUseLocal
    var m = fx.work.metaOf
    doAssert m.baseCopyId == f.copyId and m.baseGeneration == f.generation and
      m.writtenSeq == 3 and m.pendingCopyId == "" and m.pendingSeq == 0 and
      m.baseStamp == Stamp, "the pending copy is the base now"
    doAssert contents(fx.work) == "5" and fx.asides.len == 0, "nothing set aside"
    let fy = scenario(dir, "r10b")
    let g = fy.makeFolder(7)
    fy.makeLocal(5, 5, 1, baseCopy = BaseCopy, baseGen = 1, pendingCopy = g.copyId,
      pendingSeq = 3)
    let sy = r.runOpen(fy.spec(true))
    doAssert sy.travel.row == 9 and sy.travel.confirmPending and
      sy.travel.writeBack == wbAtOnce
    m = fy.work.metaOf
    doAssert m.baseCopyId == g.copyId and m.writtenSeq == 3 and fy.work.seqOf == 5,
      "work after the pending copy stays ahead"

  block rows11To13OtherLine:
    # row 11: in step, the folder's copy is of another line and newer
    let fx = scenario(dir, "r11")
    let f = fx.makeFolder(7, baseGen = 4)
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let st = r.runOpen(fx.spec(true))
    doAssert st.travel.row == 11 and st.travel.outcome == ooSetAsideTakeFolder and
      st.travel.offerImport and st.travel.severity == svWarning
    doAssert fx.asides.len == 1 and st.travel.asidePath == fx.key / fx.asides[0],
      "the aside is named in the status: " & $fx.asides
    doAssert st.said(st.travel.asidePath)
    doAssert fx.key.names == @[fx.asides[0], WorkingName], "the fetched copy is gone"
    doAssert contents(fx.work) == "7" and contents(st.travel.asidePath) == "5",
      "the folder's records are in use and the working records are kept whole"
    let m = fx.work.metaOf
    doAssert m.baseCopyId == f.copyId and m.baseGeneration == 5 and m.baseStamp == Stamp
    let note = block:
      var c = open(st.travel.asidePath, RecordsAppId, Migrations, dmReadOnly)
      defer: c.close()
      c.readAsideNote
    doAssert note.at > 0 and note.why.len > 0, "the aside says when and why"
    doAssert st.travel.asidePath.metaOf.projectId == Pid
    # row 12: an older generation (a restore)
    let fy = scenario(dir, "r12")
    discard fy.makeFolder(7, baseGen = 1)
    fy.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 6)
    let sy = r.runOpen(fy.spec(true))
    doAssert sy.travel.row == 12 and sy.travel.outcome == ooSetAsideTakeFolder
    doAssert contents(fy.work) == "7" and contents(sy.travel.asidePath) == "5"
    # row 13: the working copy was ahead: offered for import
    let fz = scenario(dir, "r13")
    discard fz.makeFolder(7, baseGen = 1)
    fz.makeLocal(5, 6, 3, baseCopy = BaseCopy, baseGen = 1)
    let sz = r.runOpen(fz.spec(true))
    doAssert sz.travel.row == 13 and sz.travel.offerImport and
      sz.travel.outcome == ooSetAsideTakeFolder
    doAssert contents(fz.work) == "7" and contents(sz.travel.asidePath) == "5"

  block row14FolderUnreadable:
    let fx = scenario(dir, "r14")
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let st = r.runOpen(fx.spec(false, fetchError = "timed out"))
    doAssert st.state == ssReady and st.travel.row == 14 and
      st.travel.outcome == ooUseLocalHold and st.travel.writeBack == wbHeld
    doAssert st.said("timed out") and contents(fx.work) == "5"
    doAssert fx.work.metaOf.projectId == Pid and fx.work.metaOf.baseCopyId == BaseCopy

  block row15FolderDamagedLocalUsed:
    let fx = scenario(dir, "r15")
    fx.garbage
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let before = fx.folderBytes
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssReady and st.travel.row == 15 and
      st.travel.outcome == ooAsideFolderUseLocal and st.travel.expectAbsent and
      st.travel.writeBack == wbBlocked and st.travel.folderAside.len > 0
    doAssert contents(fx.work) == "5" and fx.folderBytes == before and
      fx.folder.names == @[FolderCopyName]
    doAssert "renamed" notin st.travel.words and "renamed" in st.travel.afterWords

  block row16FolderNewerLocalUntouched:
    let fx = scenario(dir, "r16")
    discard fx.makeFolder(7)
    patchVersion(fx.folderFile, 2)
    fx.makeLocal(5, 6, 3, baseCopy = BaseCopy, baseGen = 1)
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssUnavailable and st.travel.row == 16 and
      st.travel.outcome == ooSessionOnly
    doAssert contents(fx.work) == "5" and fx.work.seqOf == 6 and
      fx.work.metaOf.writtenSeq == 3 and fx.work.metaOf.projectFolder == "/old",
      "the working copy is as it was, meta too"
    doAssert fx.key.names == @[WorkingName]

  block row17CountsWentBackwards:
    let fx = scenario(dir, "r17")
    let f = fx.makeFolder(7)
    fx.makeLocal(5, 3, 5, baseCopy = f.copyId, baseGen = f.generation)
    let st = r.runOpen(fx.spec(true))
    doAssert st.travel.row == 17 and st.travel.outcome == ooSetAsideTakeFolder
    doAssert contents(fx.work) == "7" and contents(st.travel.asidePath) == "5"

  block readOnlyTable:
    # L present, F none: the working copy, read-only
    let fx = scenario(dir, "ro1")
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let metaBefore = fx.work.metaOf
    let id = r.th.openProject(fx.spec(false, writable = false))
    var st = r.mail.stateOf(id, {ssReady, ssReadOnly, ssUnavailable})
    doAssert st.state == ssReadOnly and st.travel.outcome == ooReadOnlyLocal and
      st.travel.row == 1 and st.travel.writeBack == wbNever
    let w = r.th.ask(writeRequest(id, @[contentAt(1)]), 30_000)
    doAssert w.kind == akUnavailable, "no write"
    discard r.th.closeStore(id)
    discard r.mail.stateOf(id, {ssClosed})
    doAssert fx.work.metaOf == metaBefore and contents(fx.work) == "5"
    doAssert fx.asides.len == 0 and fx.key.names == @[WorkingName]
    # L present, F = base: the same
    let fy = scenario(dir, "ro2")
    let f = fy.makeFolder(7)
    fy.makeLocal(5, 3, 3, baseCopy = f.copyId, baseGen = f.generation)
    st = r.runOpen(fy.spec(true, writable = false))
    doAssert st.state == ssReadOnly and st.travel.outcome == ooReadOnlyLocal
    doAssert fy.key.names == @[WorkingName], "only its own fetched copy was removed"
    # no L, F readable: a view of the folder's copy, gone at the close
    let fz = scenario(dir, "ro3")
    discard fz.makeFolder(7)
    let folderBefore = fz.folderBytes
    let vid = r.th.openProject(fz.spec(true, writable = false))
    st = r.mail.stateOf(vid, {ssReady, ssReadOnly, ssUnavailable})
    let view = fz.key / viewName(getCurrentProcessId())
    doAssert st.state == ssReadOnly and st.travel.outcome == ooReadOnlyView and
      st.travel.row == 2 and st.path == view, st.path
    doAssert fz.key.names == @[view.extractFilename], $fz.key.names
    doAssert contents(view) == "7"
    discard r.th.closeStore(vid)
    discard r.mail.stateOf(vid, {ssClosed})
    doAssert fz.key.names.len == 0, "the view is removed at the close: " & $fz.key.names
    doAssert fz.folderBytes == folderBefore and fz.folder.names == @[FolderCopyName]
    # L present, F of another line: the view too, L as it was
    let fw = scenario(dir, "ro4")
    discard fw.makeFolder(7, baseGen = 4)
    fw.makeLocal(5, 6, 3, baseCopy = BaseCopy, baseGen = 1)
    let wm = fw.work.metaOf
    let wid = r.th.openProject(fw.spec(true, writable = false))
    st = r.mail.stateOf(wid, {ssReady, ssReadOnly, ssUnavailable})
    doAssert st.travel.outcome == ooReadOnlyView
    discard r.th.closeStore(wid)
    discard r.mail.stateOf(wid, {ssClosed})
    doAssert fw.work.metaOf == wm and contents(fw.work) == "5" and fw.asides.len == 0
    doAssert fw.key.names == @[WorkingName]
    # nothing at all, or a copy that cannot be read: no records
    let fv = scenario(dir, "ro5")
    st = r.runOpen(fv.spec(false, writable = false))
    doAssert st.state == ssUnavailable and st.travel.outcome == ooReadOnlySession
    doAssert fv.key.names.len == 0, "nothing was made in a read-only project"
    let fu = scenario(dir, "ro6")
    fu.garbage
    st = r.runOpen(fu.spec(true, writable = false))
    doAssert st.travel.outcome == ooReadOnlySession and fu.key.names.len == 0 and
      fu.folder.names == @[FolderCopyName]

  block noIdTouchesNothing:
    let fx = scenario(dir, "noid")
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    discard fx.makeFolder(7)
    let keyBefore = fx.key.names
    let folderBefore = fx.folderBytes
    var sp = fx.spec(true, id = "")
    var st = r.runOpen(sp)
    doAssert st.state == ssUnavailable and st.travel.outcome == ooSessionOnly and
      st.said("no id yet")
    doAssert fx.work.metaOf.baseCopyId == BaseCopy and contents(fx.work) == "5" and
      fx.folderBytes == folderBefore and fx.asides.len == 0
    # no key folder either: nothing is made anywhere
    let fy = scenario(dir, "noid2")
    let rootBefore = fy.root.names
    sp = fy.spec(false, id = "")
    sp.keyFolder = ""
    st = r.runOpen(sp)
    doAssert st.state == ssUnavailable and st.travel.outcome == ooSessionOnly
    doAssert fy.root.names == rootBefore and not dirExists(fy.key)
    # an id with no key folder is session only too
    sp.projectId = Pid
    st = r.runOpen(sp)
    doAssert st.state == ssUnavailable and st.travel.outcome == ooSessionOnly

  block olderCopyIsHeld:
    let fx = scenario(dir, "old")
    discard fx.makeFolder(7)
    patchVersion(fx.folderFile, 0)
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let before = fx.folderBytes
    let st = r.runOpen(fx.spec(true))
    doAssert st.travel.row == 14 and st.travel.outcome == ooUseLocalHold and
      st.travel.writeBack == wbHeld and st.said("older version"), st.travel.words
    doAssert fx.folderBytes == before and fx.folder.names == @[FolderCopyName],
      "the older copy is not renamed"
    doAssert contents(fx.work) == "5" and fx.asides.len == 0
    let fy = scenario(dir, "old2")
    discard fy.makeFolder(7)
    patchVersion(fy.folderFile, 0)
    let sy = r.runOpen(fy.spec(true))
    doAssert sy.travel.row == 3 and sy.state == ssUnavailable and sy.said("older version")
    doAssert fy.key.names.len == 0

  block unreadableWorkingMetaIsSetAside:
    let fx = scenario(dir, "bad")
    let f = fx.makeFolder(7)
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    fx.tweakLocal "UPDATE meta SET text = 'zz' WHERE key = 'baseCopyId'"
    let st = r.runOpen(fx.spec(true))
    doAssert st.state == ssReady and st.travel.row == 2 and st.travel.outcome == ooTakeFolder
    doAssert st.said("unreadable") and st.travel.severity == svWarning
    doAssert fx.asides.len == 1 and contents(fx.key / fx.asides[0]) == "5",
      "the working copy is kept whole"
    doAssert contents(fx.work) == "7" and fx.work.metaOf.baseCopyId == f.copyId
    # no folder file: a new empty working copy, the old one kept
    let fy = scenario(dir, "bad2")
    fy.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    fy.tweakLocal "UPDATE meta SET text = 'zz' WHERE key = 'pendingCopyId'"
    let sy = r.runOpen(fy.spec(false))
    doAssert sy.travel.row == 1 and sy.said("kept at ") and fy.asides.len == 1
    doAssert contents(fy.work) == "" and contents(fy.key / fy.asides[0]) == "5"
    # another project's working copy is treated alike
    let fz = scenario(dir, "other")
    fz.makeLocal(5, 3, 3, id = Other)
    let sz = r.runOpen(fz.spec(false))
    doAssert sz.travel.row == 1 and fz.asides.len == 1 and
      contents(fz.key / fz.asides[0]) == "5" and fz.work.metaOf.projectId == Pid

  block staleTemporaryFilesGo:
    let fx = scenario(dir, "stale")
    fx.makeLocal(5, 3, 3)
    let own = incomingName(getCurrentProcessId())
    for n in ["incoming-1.vsdb", "incoming-2.vsdb", "incoming-2.vsdb-wal", own,
        "outgoing-1-2.vsdb", "outgoing-9-1.vsdb-journal", "incoming-readme.txt",
        "outgoing-notes", "view-4.vsdb", "notes.txt"]:
      writeFile(fx.key / n, "x")
    # another run's fetched copy, a while old, goes; a fresh one (it may be fetching now)
    # stays; this run's own goes whatever its age
    let old = getTime() - initDuration(minutes = 11)
    for n in ["incoming-2.vsdb", "incoming-2.vsdb-wal"]:
      setLastModificationTime(fx.key / n, old)
    discard fx.makeFolder(7)
    writeFile(fx.key / "aside-20200101-000000.vsdb", "keep")
    let st = r.runOpen(fx.spec(false))
    doAssert st.state == ssReady
    doAssert fx.key.names == @["aside-20200101-000000.vsdb", "incoming-1.vsdb",
      "incoming-readme.txt", "notes.txt", "outgoing-notes", WorkingName, "view-4.vsdb"],
      $fx.key.names
    # a read-only open leaves another run's files alone
    let fy = scenario(dir, "stale2")
    fy.makeLocal(5, 3, 3)
    writeFile(fy.key / "outgoing-1-2.vsdb", "x")
    discard r.runOpen(fy.spec(false, writable = false))
    doAssert fy.key.names == @["outgoing-1-2.vsdb", WorkingName]

  block readOnlyWithoutKeyFolder:
    # nothing to keep a view in: no records, and the fetched copy is not touched
    let fx = scenario(dir, "rokey")
    discard fx.makeFolder(7)
    var sp = fx.spec(true, writable = false)
    let kept = sp.incoming
    sp.keyFolder = ""
    let st = r.runOpen(sp)
    doAssert st.state == ssUnavailable and st.travel.outcome == ooReadOnlySession and
      st.travel.row == 3 and st.said("There are no records to show")
    doAssert fileExists(kept) and fx.key.names == @[kept.extractFilename]
    doAssert not fileExists("view-" & $getCurrentProcessId() & ".vsdb")

  block aFetchedCopyOutsideTheKeyFolderIsNotWrittenTo:
    let fx = scenario(dir, "outside")
    discard fx.makeFolder(7)
    let before = fx.folderBytes
    var sp = fx.spec(false)
    sp.incoming = fx.folderFile # (the project folder's own file, not a local copy)
    let st = r.runOpen(sp)
    doAssert st.state == ssUnavailable and st.said("not in this project's local folder"),
      st.travel.words
    doAssert fx.folderBytes == before and fx.folder.names == @[FolderCopyName],
      "the file is as it was and nothing lies beside it: " & $fx.folder.names
    doAssert not fileExists(fx.work), "nothing was taken"

  block leftoverJournalIsSaidPlainly:
    for side in ["-journal", "-wal"]:
      for withFolder in [false, true]:
        let fx = scenario(dir, "left" & side)
        createDir(fx.key)
        # (a journal that holds pages to put back, or a write-ahead log with bytes)
        writeFile(fx.work & side, if side == "-wal": "leftovers of a crashed run" else:
          "\xd9\xd5\x05\xf9\x20\xa1\x63\xd7" & "\0\0\0\0\0\0\0\0" & "\0\0\0\5" &
          "\0".repeat(512))
        if withFolder:
          discard fx.makeFolder(7)
        let st = r.runOpen(fx.spec(withFolder))
        doAssert st.state == ssUnavailable and st.travel.outcome == ooSessionOnly, $st.travel
        doAssert st.said("A leftover") and st.said(WorkingName & side) and
          st.said("move it out of " & fx.key & " and open the project again") and
          st.said("kept for this session only") and st.why == st.travel.words, st.travel.words
        doAssert st.travel.words.count("session only") == 1, st.travel.words
        doAssert fileExists(fx.work & side) and not fileExists(fx.work),
          "the leftover is not touched and nothing is made beside it"

  block aStoreReplacedByANewerOpenDropsItsView:
    let fx = scenario(dir, "view1")
    discard fx.makeFolder(7)
    let fy = scenario(dir, "view2")
    discard fy.makeFolder(7)
    let first = fx.key / viewName(getCurrentProcessId())
    discard r.th.send(openProjectRequest(StoreId(7777), fx.spec(true, writable = false)))
    discard r.mail.stateOf(StoreId(7777), {ssReadOnly})
    doAssert fileExists(first)
    r.mail.pump()
    let n = r.mail.all.len
    discard r.th.send(openProjectRequest(StoreId(7777), fy.spec(true, writable = false)))
    doAssert r.mail.indexOf(proc (x: Msg): bool =
      x.kind == mkRecordsState and x.recStatus.store == StoreId(7777) and
        x.recStatus.state == ssReadOnly, n) >= 0
    doAssert not fileExists(first), "the replaced open's view is gone"
    doAssert fileExists(fy.key / viewName(getCurrentProcessId()))
    discard r.th.closeStore(StoreId(7777))
    discard r.mail.stateOf(StoreId(7777), {ssClosed})
    doAssert fy.key.names.len == 0

  block aFailedReopenAfterTheTakeNamesTheAside:
    # the working copy cannot be opened after the folder's records took its place: the
    # records of this computer, set aside, are named in the words and the reason
    let fx = scenario(dir, "reopen")
    discard fx.makeFolder(7, baseGen = 4)
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    failPrefix = fx.key
    setFsHook(corruptHook)
    let st = r.runOpen(fx.spec(true))
    setFsHook(nil)
    doAssert st.state == ssUnavailable and fx.asides.len == 1, $st.travel
    let aside = fx.key / fx.asides[0]
    doAssert st.travel.asidePath == aside and
      st.why.endsWith(" The records of this computer are kept at " & aside & "."), st.why
    doAssert st.travel.words == st.why and contents(aside) == "5"

  block failuresLeaveOldOrNew:
    # a failed write at each step of each path: the work is whole in the old state or the
    # new one, whichever the status says
    type Case = enum cNew, cTake, cAside, cBad
    var restored = false ## a failed take was undone by putting the working copy back
    var seen: array[Case, set[0 .. 2]] ## old, new, between: which states each path reached
    for kind in Case:
      for pair in [false, true]:
        var lo = 1
        var ran = true
        while ran:
          let fx = scenario(dir, "f" & $kind & $pair & "_")
          var folderTag = 0
          case kind
          of cNew: discard
          of cTake:
            discard fx.makeFolder(7)
          of cAside:
            discard fx.makeFolder(7, baseGen = 4)
            fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
          of cBad:
            discard fx.makeFolder(7)
            fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
            fx.tweakLocal "UPDATE meta SET text = 'zz' WHERE key = 'baseCopyId'"
          folderTag = if kind == cNew: 0 else: 7
          let sp = fx.spec(kind != cNew)
          failPrefix = fx.key
          failSeen.store 0
          failLo.store lo
          failHi.store(if pair: lo + 1 else: lo)
          setFsHook(failHook)
          let st = r.runOpen(sp)
          setFsHook(nil)
          ran = failSeen.load >= lo
          let L = contents(fx.work)
          var held = ""
          for a in fx.asides:
            held.add contents(fx.key / a) & ";"
          let why = $kind & " fail " & $lo & (if pair: "+1" else: "") & ": " & L & " | " &
            held & " | " & $fx.key.names & " | " & st.travel.words
          case kind
          of cNew:
            doAssert L in ["none", ""] and held == "", why
          of cTake:
            # old: no working copy, the fetched copy waits; new: the folder's records
            doAssert (L == "none" and fileExists(sp.incoming)) or L == "7", why
          of cAside, cBad:
            # the working records (5) are never lost. New: the folder's records are the
            # working copy and the old ones are aside. Old: nothing moved. Between (the
            # aside is made, the folder's records could not be taken, and the working
            # copy could not be put back): no working copy, the old records aside, the
            # fetched copy waiting, and the status says the records are session only
            doAssert (L == "7" and held == "5;") or (L == "5" and held == "") or
              (L == "none" and held == "5;" and st.state == ssUnavailable and
              fileExists(sp.incoming)), why
            if L == "5":
              doAssert st.state == ssReady or kind == cBad, why
            if st.travel.outcome == ooUseLocalHold:
              doAssert st.travel.writeBack == wbHeld, why
            if kind == cAside and not pair and L == "5" and
                st.said("cannot take the project folder's records"):
              restored = true
            seen[kind].incl(if L == "5": 0 elif L == "7": 1 else: 2)
          if st.travel.asidePath.len > 0:
            doAssert fileExists(st.travel.asidePath) or fileExists(fx.work), why
          inc lo
          doAssert lo < 40, "the failure loop does not end"
    doAssert restored, "the working copy is put back when the take fails"
    doAssert seen[cAside] == {0, 1, 2} and seen[cBad] == {0, 1, 2},
      "every state was reached: " & $seen
  doAssert r.th.stop()


# ------------------------------------------------------------- a run that dies ---

when defined(posix):
  from std/posix import nil

  var crashAt, crashSeen: int
  var crashPrefix: string

  proc crashHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
    ## Ends the process, as a crash does, at the `crashAt`th call under `crashPrefix`.
    {.cast(gcsafe).}:
      if path.startsWith(crashPrefix):
        inc crashSeen
        if crashSeen == crashAt:
          posix.exitnow(77)

  proc dyingOpen(sp: TravelSpec; k: int): bool =
    ## Opens the project in a child process that dies at the `k`th file-system call; true
    ## when it did (false: the open ran to its end).
    crashAt = k
    crashSeen = 0
    crashPrefix = sp.keyFolder
    let child = posix.fork()
    if child == 0:
      setFsHook(crashHook)
      var o = openProject(sp, 2000)
      if o.db.isOpen:
        o.db.close()
      posix.exitnow(0)
    var status: cint
    discard posix.waitpid(child, status, 0)
    result = posix.WEXITSTATUS(status) == 77

  type CrashCase = enum ccTake, ccRow11, ccRow13, ccBadWithFolder, ccBadAlone

  proc told(path: string): bool =
    ## Whether the user was told of the set-aside file (a file that cannot be read: no).
    try:
      var c = open(path, RecordsAppId, Migrations, dmReadOnly)
      try:
        result = c.readAsideNote.told
      finally:
        c.close()
    except CatchableError:
      result = false

  proc crashBlocks(dir: string) =
    ## A run that dies at each file-system call of an open: the next open finds the
    ## records whole, in a state the table knows (never a diverged one it did not make),
    ## names every aside the user was not told of, and the open after says nothing more.
    for kind in CrashCase:
      var k = 1
      var crashed = true
      while crashed:
        let fx = scenario(dir, "crash" & $kind)
        case kind
        of ccTake: discard fx.makeFolder(7)
        of ccRow11:
          discard fx.makeFolder(7, baseGen = 4)
          fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
        of ccRow13:
          discard fx.makeFolder(7, baseGen = 1)
          fx.makeLocal(5, 6, 3, baseCopy = BaseCopy, baseGen = 1)
        of ccBadWithFolder, ccBadAlone:
          if kind == ccBadWithFolder:
            discard fx.makeFolder(7)
          fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
          fx.tweakLocal "UPDATE meta SET text = 'zz' WHERE key = 'baseCopyId'"
        let hasFolder = kind != ccBadAlone
        crashed = dyingOpen(fx.spec(hasFolder), k)
        let why = $kind & " dying at call " & $k & ": "
        # (a new run has another process id: the dead run's fetched copy is an old file)
        let oldFiles = getTime() - initDuration(minutes = 11)
        for n in fx.key.names:
          if n.startsWith("incoming-"):
            setLastModificationTime(fx.key / n, oldFiles)
        let heldBefore = fx.work.contents == "5" or (fx.asides.len == 1 and
          contents(fx.key / fx.asides[0]) == "5")
        doAssert heldBefore or kind == ccTake, why & "the working records are whole " &
          $fx.key.names
        var toldBefore: seq[string]
        for a in fx.asides:
          if told(fx.key / a): toldBefore.add a
        proc again(n: int): TravelOpen =
          var sp = fx.spec(false)
          if hasFolder:
            sp.incoming = fx.key / incomingName(n)
            copyFile(fx.folderFile, sp.incoming)
          result = openProject(sp, 2000)
        var second = again(900_001 + k)
        let w = second.travel.words
        let rows = case kind
          of ccTake: {2, 8}
          of ccRow11: {11, 2, 8}
          of ccRow13: {13, 2, 8}
          of ccBadWithFolder: {2, 8}
          of ccBadAlone: {1, 6}
        doAssert second.state == ssReady and second.travel.row in rows,
          why & "row " & $second.travel.row & " " & w
        if second.db.isOpen:
          second.db.close()
        for a in fx.asides:
          if a notin toldBefore:
            doAssert (fx.key / a) in w and second.travel.offerImport,
              why & "the aside is announced: " & w
        doAssert kind == ccTake or fx.asides.len == 1, why & $fx.key.names
        doAssert kind != ccTake or fx.asides.len == 0, why & $fx.key.names
        doAssert fx.work.contents == (if hasFolder: "7" else: ""), why & "the folder's records"
        if kind != ccTake:
          doAssert contents(fx.key / fx.asides[0]) == "5", why & "the working records are kept"
        if kind in {ccRow11, ccRow13, ccBadWithFolder, ccTake} and not crashed:
          doAssert second.travel.row == 8 and second.travel.words == "", why & w
        # the open after that has nothing more to say about any aside
        var third = again(910_001 + k)
        doAssert third.state == ssReady and third.travel.row in {1, 6, 8} and
          third.travel.words == "" and not third.travel.offerImport and
          third.travel.severity == svNone, why & "third: " & third.travel.words
        third.db.close()
        inc k
        doAssert k < 300, "the crash loop does not end"
      doAssert k > 8, $kind & ": the open has more than a few calls to die at"

# ----------------------------------------------------------- write-back ---

type
  DiskHold = ref object
    d: DiskIo
  Wb = object
    mail: Mail
    hold: DiskHold
    th: StoreThread
    seen: int

proc newWb(): Wb =
  result.mail.box = initInbox()
  result.hold = DiskHold(d: newDiskIo(result.mail.box.poster()))
  result.th = newStoreThread(result.mail.box.poster(), addr result.hold.d)

proc projectFile(fx: Fx) =
  writeFile(fx.folder / "project.nif", "project: test\n")

proc stamped(fx: Fx; fetch: bool; writable = true; id = Pid; fetchError = ""): TravelSpec =
  result = fx.spec(fetch, writable, id, fetchError)
  if fileExists(fx.folderFile):
    result.incomingStamp = copyStamp(fx.folderFile)

proc inStep(fx: Fx): FCopy =
  result = fx.makeFolder(3)
  fx.makeLocal(3, 3, 3, baseCopy = result.copyId, baseGen = result.generation)
  fx.projectFile()

proc openUp(w: var Wb; sp: TravelSpec): StoreId =
  result = w.th.openProject(sp)
  discard w.mail.stateOf(result, {ssReady, ssReadOnly, ssUnavailable})

proc relay(w: var Wb; store: StoreId) =
  w.mail.pump()
  while w.seen < w.mail.all.len:
    let x = w.mail.all[w.seen]
    inc w.seen
    if x.kind == mkRecordsPlaced:
      let outcome = case x.placedAs
        of plWritten: paWritten
        of plMoved: paMoved
        of plFailed: paFailed
      discard w.th.send(placedRequest(store, x.placedKey, x.placedRequest, outcome,
        x.placedStamp, x.placedStampKnown, x.placedError))

proc placedCount(w: var Wb): int =
  w.mail.pump()
  for x in w.mail.all:
    if x.kind == mkRecordsPlaced: inc result

proc waitPlaced(w: var Wb; store: StoreId): Msg =
  let deadline = getMonoTime() + initDuration(seconds = 30)
  while getMonoTime() < deadline:
    w.mail.pump()
    for i in 0 ..< w.mail.all.len:
      if w.mail.all[i].kind == mkRecordsPlaced:
        result = w.mail.all[i]
        w.relay(store)
        return
    sleep 5
  doAssert false, "no place was reported"

proc ahead(w: var Wb; store: StoreId) =
  let made = w.th.ask(writeRequest(store, @[contentAt(9)]), 30_000)
  doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why

proc divergence(s: string): bool =
  let a = s.find("records.vsdb was changed by another computer or replaced")
  let b = s.find("kept here and set aside and offered for import")
  let c = s.find("two computers at once is not supported")
  a >= 0 and b > a and c > b

var holdEntered, holdGo: Atomic[int]
var armPath: string
var armStat: Atomic[int]

proc holdSnap(stage: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
  if stage == tsSnapshotted:
    holdEntered.store(1)
    while holdGo.load == 0:
      sleep 5

proc failHeldSnap(stage: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
  ## Holds at the snapshot, then raises, so a write can be queued before the failure.
  if stage == tsSnapshotted:
    holdEntered.store(1)
    while holdGo.load == 0:
      sleep 5
    raise newException(OSError, "the disk is full")

proc armStampHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite and path == armPath:
      armStat.store(1)
    elif op == foStat and path == armPath and armStat.load == 1:
      raise newException(OSError, "cannot look at the folder afterwards")

proc failPlaceHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite and path == armPath:
      raise newException(OSError, "the disk is full")

proc writeBackBlocks(dir: string) =
  ## A snapshot handed to the disk thread, and the counters moved only when it reports
  ## the copy that was handed over. The idle time and the back-off are shortened here.
  ##
  ## Seen to fail: with the snapshot not handed over, `closeWritesBack` found no file;
  ## with a close that is not ahead still placing, `closeNotAheadWritesNothing`; with the
  ## moved words left out, `movedStopsAndSays`; with an unknown stamp treated as another
  ## computer, `stampUnknownStops`; with every commit moving the idle time,
  ## `notDueOnTouchesAlone`; with the idle time not moved by an edit, `dueAfterIdleOnUserWork`;
  ## with a second place started while one was outstanding, `noSecondOutstanding`; with a
  ## failed place not tried again, `failedBacksOff`; with a blocked open still placing,
  ## `blockedNeverWrites`; with a read-only close placing, `readOnlyNeverWrites`; with a
  ## missing project id handed over, `noProjectIdRefused`; with a stale incoming taken,
  ## `staleIncomingIgnored`; with the confirmation using `writing`, `metaWriteBumpsNoSeq`;
  ## with a stop during a snapshot leaving the snapshot, `stopDuringSnapshotLeavesNoOutgoing`;
  ## with a crash between the snapshot and the handing over losing the edit,
  ## `crashAfterSnapshotBeforeHandOver`; with a placed copy whose answer was lost not
  ## confirmed, `crashAfterHandOverBeforeAnswer`; with a torn place taking the folder's
  ## old copy, `crashInsidePlace`. With the open's at-once write not made due,
  ## `atOnceWritesWhenAbsent`; with a content write moving the idle time,
  ## `notDueOnTouchesAlone`; with an edit pulling a failed place forward of its back-off,
  ## `editDoesNotPullAFailureForward`; with a held open still placing, `heldNeverWrites`;
  ## with a missing disk thread left unsaid, `noDiskSaysSo`; with the poll starting a
  ## snapshot while a request waited, `aWaitingRequestIsNotBehindASnapshot`; with a failed
  ## snapshot dropping a write queued during it, `closeSnapshotFailsKeepsTheQueuedWrite`.
  travelIdleMs = 60_000
  travelBackoffMs = [30_000, 60_000, 120_000, 300_000]
  travelSkipPlace = false
  travelFailAhead = false
  travelFailConfirm = false

  block closeWritesBack:
    var w = newWb()
    let fx = scenario(dir, "wbclose")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    doAssert w.mail.stateOf(st, {ssReady}).travel.row == 8
    w.ahead(st)
    let seq = fx.work.seqOf
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert ans.placing and ans.placeKey.len == 32, ans.why
    flush(addr w.hold.d)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plWritten, $placed.placedAs & " " & placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    doAssert w.mail.stateOf(st, {ssClosed}).state == ssClosed
    let m = fx.work.metaOf
    doAssert m.pendingCopyId == "" and m.baseCopyId == ans.placeKey, $m.baseCopyId
    doAssert m.writtenSeq == seq and fx.work.seqOf == seq, "the confirmation bumps no changeSeq"
    doAssert "1009" in contents(fx.folderFile), contents(fx.folderFile)
    doAssert "1009" in contents(fx.work)

  block closeNotAheadWritesNothing:
    var w = newWb()
    let fx = scenario(dir, "wbnone")
    discard fx.inStep()
    let before = fx.folderBytes
    let st = w.openUp(fx.stamped(true))
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and ans.why == "", ans.why
    doAssert w.mail.stateOf(st, {ssClosed}).state == ssClosed
    flush(addr w.hold.d)
    doAssert fx.folderBytes == before and w.placedCount == 0

  block movedStopsAndSays:
    var w = newWb()
    let fx = scenario(dir, "wbmoved")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    writeFile(fx.folderFile, "replaced since this computer read it\n")
    let replaced = fx.folderBytes
    w.ahead(st)
    let id = w.th.send(snapshotRequest(st))
    let ans = w.mail.answerTo(id)
    doAssert ans.placing, ans.why
    flush(addr w.hold.d)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plMoved, $placed.placedAs
    discard w.th.ask(fenceRequest(st), 30_000)
    w.mail.pump()
    var said = false
    for x in w.mail.all:
      if x.kind == mkRecordsState and x.recStatus.store == st and x.recStatus.why.divergence:
        said = true
    doAssert said, "the divergence is said on the status"
    doAssert fx.folderBytes == replaced
    travelIdleMs = 50
    w.ahead(st)
    let quiet = getMonoTime() + initDuration(milliseconds = 200)
    while getMonoTime() < quiet:
      w.mail.pump()
      flush(addr w.hold.d)
      doAssert w.placedCount == 1, "nothing more is written once the folder has diverged"
      sleep 20
    travelIdleMs = 60_000

  block stampUnknownStops:
    var w = newWb()
    let fx = scenario(dir, "wbstamp")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    armPath = fx.folderFile
    armStat.store(0)
    setFsHook(armStampHook)
    let id = w.th.send(snapshotRequest(st))
    let ans = w.mail.answerTo(id)
    doAssert ans.placing, ans.why
    flush(addr w.hold.d)
    setFsHook(nil)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plWritten and not placed.placedStampKnown, placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    w.mail.pump()
    var why = ""
    for x in w.mail.all:
      if x.kind == mkRecordsState and x.recStatus.store == st and "looked at" in x.recStatus.why:
        why = x.recStatus.why
    doAssert "looked at" in why and "another computer" notin why, why
    let m = fx.work.metaOf
    doAssert m.pendingCopyId == "" and m.writtenSeq > 0
    travelIdleMs = 50
    let quiet = getMonoTime() + initDuration(milliseconds = 200)
    while getMonoTime() < quiet:
      w.mail.pump()
      flush(addr w.hold.d)
      doAssert w.placedCount == 1, "nothing more is written when the stamp was not known"
      sleep 20
    travelIdleMs = 60_000

  block dueAfterIdleOnUserWork:
    var w = newWb()
    let fx = scenario(dir, "wbdue")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    let made = w.th.ask(writeRequest(st, @[contentAt(1)]), 30_000)
    doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
    let cid = made.results[0].id
    travelIdleMs = 80
    let edited = w.th.ask(writeRequest(st, @[editsOp(cid, 0, editsRow(1))]), 30_000)
    doAssert edited.kind == akOk and edited.results[0].edits.outcome == ewWritten, edited.why
    let early = getMonoTime() + initDuration(milliseconds = 40)
    while getMonoTime() < early:
      sleep 5
    flush(addr w.hold.d)
    doAssert w.placedCount == 0, "not due in the first moment"
    let late = getMonoTime() + initDuration(seconds = 30)
    var seen = false
    while getMonoTime() < late and not seen:
      flush(addr w.hold.d)
      w.mail.pump()
      seen = w.placedCount > 0
      if not seen: sleep 20
    doAssert seen, "an edit makes a write-back due"
    travelIdleMs = 60_000

  block notDueOnTouchesAlone:
    var w = newWb()
    let fx = scenario(dir, "wbtouch")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    let cid = w.th.ask(writeRequest(st, @[contentAt(2)]), 30_000).results[0].id
    travelIdleMs = 80
    discard w.th.ask(writeRequest(st, @[
      touchOp(@[cid], Now, true), sightingOp(cid, "/d/f.sgy", "f.sgy", Now, Now),
      fullOp(cid, 9'u64), contentAt(3)]), 30_000)
    let late = getMonoTime() + initDuration(milliseconds = 200)
    while getMonoTime() < late:
      flush(addr w.hold.d)
      w.mail.pump()
      sleep 20
    doAssert w.placedCount == 0,
      "a touch, a sighting, a hash and a content do not make a write-back due"
    travelIdleMs = 60_000

  block noSecondOutstanding:
    var w = newWb()
    let fx = scenario(dir, "wbonce")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let a = w.th.send(snapshotRequest(st))
    let first = w.mail.answerTo(a)
    doAssert first.placing, first.why
    let b = w.th.send(snapshotRequest(st))
    let second = w.mail.answerTo(b)
    doAssert not second.placing and "already" in second.why, second.why
    flush(addr w.hold.d)
    doAssert w.placedCount == 1

  block failedBacksOff:
    var w = newWb()
    let fx = scenario(dir, "wbfail")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let seq = fx.work.seqOf
    armPath = fx.folderFile
    travelBackoffMs[0] = 80
    setFsHook(failPlaceHook)
    let id = w.th.send(snapshotRequest(st))
    doAssert w.mail.answerTo(id).placing
    flush(addr w.hold.d)
    setFsHook(nil)
    let failed = w.waitPlaced(st)
    doAssert failed.placedAs == plFailed, failed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    w.mail.pump()
    var said = false
    for x in w.mail.all:
      if x.kind == mkRecordsState and "tried again" in x.recStatus.why: said = true
    doAssert said
    let late = getMonoTime() + initDuration(seconds = 30)
    var again = false
    while getMonoTime() < late and not again:
      flush(addr w.hold.d)
      w.mail.pump()
      again = w.placedCount >= 2
      if not again: sleep 20
    doAssert again, "a failed place is tried again"
    w.relay(st)
    discard w.th.ask(fenceRequest(st), 30_000)
    let m = fx.work.metaOf
    doAssert m.pendingCopyId == "" and m.writtenSeq == seq, $m.writtenSeq
    travelBackoffMs[0] = 30_000

  block editDoesNotPullAFailureForward:
    var w = newWb()
    let fx = scenario(dir, "wbeditfail")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    let made = w.th.ask(writeRequest(st, @[contentAt(8)]), 30_000)
    doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
    let cid = made.results[0].id
    armPath = fx.folderFile
    travelBackoffMs[0] = 4_000
    travelIdleMs = 40
    setFsHook(failPlaceHook)
    let id = w.th.send(snapshotRequest(st))
    doAssert w.mail.answerTo(id).placing
    flush(addr w.hold.d)
    setFsHook(nil)
    let failed = w.waitPlaced(st)
    doAssert failed.placedAs == plFailed, failed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    let edited = w.th.ask(writeRequest(st, @[editsOp(cid, 0, editsRow(1))]), 30_000)
    doAssert edited.kind == akOk and edited.results[0].failed.len == 0, edited.why
    let early = getMonoTime() + initDuration(milliseconds = 1800)
    while getMonoTime() < early:
      flush(addr w.hold.d)
      w.mail.pump()
      sleep 20
    doAssert w.placedCount == 1,
      "an edit does not bring a failed place forward of its back-off"
    let late = getMonoTime() + initDuration(seconds = 30)
    var again = false
    while getMonoTime() < late and not again:
      flush(addr w.hold.d)
      w.mail.pump()
      again = w.placedCount >= 2
      if not again: sleep 20
    doAssert again, "the failed place is still tried on its back-off"
    travelBackoffMs[0] = 30_000
    travelIdleMs = 60_000

  block atOnceWritesWhenAbsent:
    var w = newWb()
    let fx = scenario(dir, "wbatonce")
    fx.makeLocal(5, 2, 2, baseCopy = BaseCopy, baseGen = 3)
    fx.projectFile()
    let st = w.openUp(fx.stamped(false))
    let opened = w.mail.stateOf(st, {ssReady})
    doAssert opened.travel.writeBack == wbAtOnce and opened.travel.expectAbsent, $opened.travel.row
    let late = getMonoTime() + initDuration(seconds = 30)
    var seen = false
    while getMonoTime() < late and not seen:
      flush(addr w.hold.d)
      w.mail.pump()
      seen = w.placedCount > 0
      if not seen: sleep 20
    doAssert seen, "a folder file that is gone is written back at the open, not after the idle time"
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plWritten, $placed.placedAs & " " & placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    doAssert "5" == contents(fx.folderFile), contents(fx.folderFile)
    doAssert fx.work.metaOf.pendingCopyId == "" and fx.work.metaOf.writtenSeq == 2

  block heldNeverWrites:
    var w = newWb()
    let fx = scenario(dir, "wbheld")
    fx.makeLocal(5, 4, 2, baseCopy = BaseCopy, baseGen = 1)
    fx.projectFile()
    let st = w.openUp(fx.stamped(false, fetchError = "timed out"))
    doAssert w.mail.stateOf(st, {ssReady}).travel.writeBack == wbHeld
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and "could not be read" in ans.why, ans.why
    flush(addr w.hold.d)
    doAssert w.placedCount == 0 and not fileExists(fx.folderFile)

  block noDiskSaysSo:
    var r = newRig()
    let fx = scenario(dir, "wbnil")
    discard fx.inStep()
    let before = fx.folderBytes
    let st = r.th.openProject(fx.stamped(true))
    discard r.mail.stateOf(st, {ssReady})
    let id = r.th.send(closeRequest(st, writeBack = true))
    let ans = r.mail.answerTo(id)
    doAssert not ans.placing and "no disk thread" in ans.why, ans.why
    doAssert r.mail.stateOf(st, {ssClosed}).state == ssClosed
    doAssert fx.folderBytes == before

  block aWaitingRequestIsNotBehindASnapshot:
    var w = newWb()
    let fx = scenario(dir, "wbgate")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    let made = w.th.ask(writeRequest(st, @[contentAt(4)]), 30_000)
    doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
    travelIdleMs = 0
    travelGateWriteBack = true
    travelGateEntered.store(0)
    travelGateGo.store(0)
    let edited = w.th.ask(writeRequest(st, @[editsOp(made.results[0].id, 0, editsRow(1))]),
      30_000)
    doAssert edited.kind == akOk and edited.results[0].failed.len == 0, edited.why
    let gateLate = getMonoTime() + initDuration(seconds = 30)
    while travelGateEntered.load == 0 and getMonoTime() < gateLate:
      sleep 20
    doAssert travelGateEntered.load == 1, "the due write-back reached the poll"
    let look = w.th.send(lookupRequest(st, @[]))
    travelGateGo.store(1)
    let ans = w.mail.answerTo(look)
    doAssert ans.kind == akOk, ans.why
    flush(addr w.hold.d)
    doAssert w.placedCount == 0, "a waiting request is not sat behind a snapshot"
    travelGateWriteBack = false
    let late = getMonoTime() + initDuration(seconds = 30)
    var seen = false
    while getMonoTime() < late and not seen:
      flush(addr w.hold.d)
      w.mail.pump()
      seen = w.placedCount > 0
      if not seen: sleep 20
    doAssert seen, "the write-back still happens once the request has been taken"
    travelIdleMs = 60_000

  block blockedNeverWrites:
    var w = newWb()
    let fx = scenario(dir, "wbblock")
    fx.garbage
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    fx.projectFile()
    let before = fx.folderBytes
    let st = w.openUp(fx.stamped(true))
    let opened = w.mail.stateOf(st, {ssReady})
    doAssert opened.travel.writeBack == wbBlocked and opened.travel.folderAside.len > 0
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and "cannot be used" in ans.why and "left as it is" in ans.why, ans.why
    doAssert "moved away or replaced" in ans.why and "set aside" notin ans.why
    doAssert opened.travel.folderAside notin ans.why
    flush(addr w.hold.d)
    doAssert fx.folderBytes == before and w.placedCount == 0

  block readOnlyNeverWrites:
    var w = newWb()
    let fx = scenario(dir, "wbro")
    discard fx.inStep()
    let before = fx.folderBytes
    let st = w.openUp(fx.stamped(true, writable = false))
    doAssert w.mail.stateOf(st, {ssReadOnly}).state == ssReadOnly
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and "read-only" in ans.why, ans.why
    flush(addr w.hold.d)
    doAssert fx.folderBytes == before and w.placedCount == 0

  block noProjectIdRefused:
    var w = newWb()
    let fx = scenario(dir, "wbid")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let pending = fx.work.metaOf.pendingCopyId
    fx.tweakLocal("DELETE FROM meta WHERE key = 'projectId'")
    let id = w.th.send(snapshotRequest(st))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and "project id" in ans.why, ans.why
    flush(addr w.hold.d)
    doAssert w.placedCount == 0 and fx.work.metaOf.pendingCopyId == pending

  block staleIncomingIgnored:
    var w = newWb()
    let fx = scenario(dir, "wbstale")
    fx.makeLocal(5, 3, 3, baseCopy = BaseCopy, baseGen = 1)
    let incoming = fx.key / incomingName(getCurrentProcessId())
    writeFile(incoming, "a stale fetched copy that must not be read\n")
    var sp = fx.spec(false)
    sp.fetchError = "the share could not be read"
    sp.incoming = incoming
    let st = w.openUp(sp)
    doAssert w.mail.stateOf(st, {ssReady}).state == ssReady
    doAssert not fileExists(incoming), "a stale incoming is removed"
    doAssert contents(fx.work) == "5", "the stale file was not taken"

  block metaWriteBumpsNoSeq:
    var w = newWb()
    let fx = scenario(dir, "wbseq")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let seq = fx.work.seqOf
    let id = w.th.send(snapshotRequest(st))
    doAssert w.mail.answerTo(id).placing
    flush(addr w.hold.d)
    discard w.waitPlaced(st)
    discard w.th.ask(fenceRequest(st), 30_000)
    doAssert fx.work.seqOf == seq and fx.work.metaOf.writtenSeq == seq

  block stopDuringSnapshotLeavesNoOutgoing:
    holdEntered.store(0)
    holdGo.store(0)
    defer:
      holdGo.store(1)
      setTravelFaultHook(nil)
    var w = newWb()
    let fx = scenario(dir, "wbstop")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let pending = fx.work.metaOf.pendingCopyId
    setTravelFaultHook(holdSnap)
    discard w.th.send(snapshotRequest(st))
    let deadline = getMonoTime() + initDuration(seconds = 5)
    while holdEntered.load == 0 and getMonoTime() < deadline:
      sleep 5
    doAssert holdEntered.load == 1, "the snapshot was not reached"
    doAssert not w.th.stop(getMonoTime() + initDuration(milliseconds = 40))
    holdGo.store(1)
    setTravelFaultHook(nil)
    doAssert w.th.stop()
    for n in fx.key.names:
      doAssert not n.startsWith("outgoing-"), n
    doAssert fx.work.metaOf.pendingCopyId == pending

  block crashAfterSnapshotBeforeHandOver:
    travelSkipPlace = true
    var w = newWb()
    let fx = scenario(dir, "wbcrash1")
    discard fx.inStep()
    let before = fx.folderBytes
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let id = w.th.send(snapshotRequest(st))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and fx.work.metaOf.pendingCopyId.len > 0, ans.why
    doAssert w.th.stop()
    travelSkipPlace = false
    var w2 = newWb()
    let again = w2.openUp(fx.stamped(true))
    let opened = w2.mail.stateOf(again, {ssReady})
    doAssert opened.travel.row == 9, $opened.travel.row
    doAssert "1009" in contents(fx.work)
    doAssert fx.folderBytes == before

  block crashAfterHandOverBeforeAnswer:
    var w = newWb()
    let fx = scenario(dir, "wbcrash2")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let id = w.th.send(snapshotRequest(st))
    doAssert w.mail.answerTo(id).placing
    flush(addr w.hold.d)
    doAssert w.placedCount == 1
    doAssert w.th.stop() # the report is not relayed: the answer is lost
    var w2 = newWb()
    let again = w2.openUp(fx.stamped(true))
    let opened = w2.mail.stateOf(again, {ssReady})
    doAssert opened.travel.confirmPending, $opened.travel.row
    doAssert opened.travel.row in {8, 9}
    doAssert "1009" in contents(fx.work)
    doAssert fx.work.metaOf.baseCopyId.len == 32 and fx.work.metaOf.pendingCopyId == ""

  block crashInsidePlace:
    var w = newWb()
    let fx = scenario(dir, "wbcrash3")
    discard fx.inStep()
    let before = fx.folderBytes
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let torn = fx.folderFile & "." & $getCurrentProcessId() & ".tmp"
    writeFile(torn, "torn")
    armPath = fx.folderFile
    travelBackoffMs[0] = 60_000
    setFsHook(failPlaceHook)
    let id = w.th.send(snapshotRequest(st))
    doAssert w.mail.answerTo(id).placing
    flush(addr w.hold.d)
    setFsHook(nil)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plFailed, placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    doAssert w.th.stop()
    doAssert fileExists(torn)
    var w2 = newWb()
    let again = w2.openUp(fx.stamped(true))
    discard w2.mail.stateOf(again, {ssReady})
    doAssert "1009" in contents(fx.work), "the working copy is still ahead"
    doAssert fx.folderBytes == before, "the folder copy is the old one"
    travelBackoffMs[0] = 30_000

  block bulkWritesBack:
    var w = newWb()
    let fx = scenario(dir, "wbbulk")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    let id = w.th.send(bulkWriteRequest(st, @[@[contentAt(4)]], writeBack = true))
    let fin = w.mail.answerTo(id, final = true)
    doAssert fin.placing, fin.why
    flush(addr w.hold.d)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plWritten, placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    doAssert "1004" in contents(fx.folderFile)

  block closeDuringOutstandingWritesTheLastEdit:
    ## A close while a snapshot is outstanding waits for that place, then hands a new one
    ## if a later edit is ahead, and names that later snapshot. A write accepted after the
    ## close was asked is in it; a write after it was handed is refused.
    ## Seen to fail: the close answered placing for the older key (the same 32-byte id)
    ## before that place was released, the folder copy was "3,1009", and the write after
    ## the answer was akOk.
    var w = newWb()
    let fx = scenario(dir, "wbhold")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let snap = w.th.send(snapshotRequest(st))
    let first = w.mail.answerTo(snap)
    doAssert first.placing and first.placeKey.len == 32, first.why
    let second = w.th.ask(writeRequest(st, @[contentAt(7)]), 30_000)
    doAssert second.kind == akOk and second.results[0].failed.len == 0, second.why
    let closeId = w.th.send(closeRequest(st, writeBack = true))
    let after = w.th.ask(writeRequest(st, @[contentAt(5)]), 30_000)
    doAssert after.kind == akOk and after.results[0].failed.len == 0, after.why
    let early = getMonoTime() + initDuration(milliseconds = 400)
    var claimed = false
    while getMonoTime() < early:
      w.mail.pump()
      for x in w.mail.all:
        if x.isAnswer and x.recAnswer.request == closeId:
          claimed = true
      if claimed: break
      sleep 10
    doAssert not claimed, "a close does not claim the snapshot already outstanding"
    let ansBy = getMonoTime() + initDuration(seconds = 30)
    var ans: Answer
    var gotAns = false
    while getMonoTime() < ansBy and not gotAns:
      w.relay(st)
      for x in w.mail.all:
        if x.isAnswer and x.recAnswer.request == closeId:
          ans = x.recAnswer
          gotAns = true
      if not gotAns: sleep 10
    doAssert gotAns and ans.placing and ans.placeKey.len == 32 and
      ans.placeKey != first.placeKey, ans.why
    let refused = w.th.ask(writeRequest(st, @[contentAt(6)]), 30_000)
    doAssert refused.kind == akUnavailable and "closing" in refused.why, refused.why
    let closedBy = getMonoTime() + initDuration(seconds = 30)
    var closed = false
    while getMonoTime() < closedBy and not closed:
      w.relay(st)
      for x in w.mail.all:
        if x.kind == mkRecordsState and x.recStatus.store == st and
            x.recStatus.state == ssClosed:
          closed = true
      if not closed: sleep 10
    doAssert closed, "the place that ends the close was not reported"
    let afterGone = w.th.ask(writeRequest(st, @[contentAt(8)]), 30_000)
    doAssert afterGone.kind == akUnavailable and "closing" in afterGone.why, afterGone.why
    flush(addr w.hold.d)
    let deadline = getMonoTime() + initDuration(seconds = 30)
    var later = Msg()
    var got = false
    while getMonoTime() < deadline and not got:
      w.mail.pump()
      var n = 0
      for x in w.mail.all:
        if x.kind == mkRecordsPlaced:
          inc n
          if n >= 2:
            later = x
            got = true
      if not got: sleep 10
    doAssert got and later.kind == mkRecordsPlaced and later.placedKey == ans.placeKey
    w.relay(st)
    discard w.th.ask(fenceRequest(st), 30_000)
    let folder = contents(fx.folderFile)
    doAssert "1009" in folder and "1007" in folder and "1005" in folder, folder
    doAssert "1006" notin folder and "1008" notin folder

  block successClearsTheFailure:
    ## Seen to fail: after a disk-full place was retried and landed, the last status still
    ## said it would be tried again.
    var w = newWb()
    let fx = scenario(dir, "wbclear")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    armPath = fx.folderFile
    travelBackoffMs[0] = 80
    setFsHook(failPlaceHook)
    let id = w.th.send(snapshotRequest(st))
    let handed = w.mail.answerTo(id)
    doAssert handed.placing, handed.why
    flush(addr w.hold.d)
    setFsHook(nil)
    let failed = w.waitPlaced(st)
    doAssert failed.placedAs == plFailed, failed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    let late = getMonoTime() + initDuration(seconds = 30)
    var again = false
    while getMonoTime() < late and not again:
      flush(addr w.hold.d)
      w.mail.pump()
      again = w.placedCount >= 2
      if not again: sleep 20
    doAssert again, "the place is tried again"
    w.relay(st)
    discard w.th.ask(fenceRequest(st), 30_000)
    w.mail.pump()
    var why = "unset"
    for x in w.mail.all:
      if x.kind == mkRecordsState and x.recStatus.store == st:
        why = x.recStatus.why
    doAssert why == "", "the last status why is [" & why & "]"
    travelBackoffMs[0] = 30_000

  block aheadErrorIsSaidAndRetried:
    ## Seen to fail: a write-back that could not read the records said nothing (why empty,
    ## said 0 times) and was not tried again.
    var w = newWb()
    let fx = scenario(dir, "wbahead")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    travelIdleMs = 40
    let made = w.th.ask(writeRequest(st, @[contentAt(2)]), 30_000)
    doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
    let edited = w.th.ask(writeRequest(st, @[editsOp(made.results[0].id, 0, editsRow(1))]),
      30_000)
    doAssert edited.kind == akOk and edited.results[0].failed.len == 0, edited.why
    travelFailAhead = true
    let late = getMonoTime() + initDuration(seconds = 30)
    var why = ""
    var said = 0
    while getMonoTime() < late and why.len == 0:
      w.mail.pump()
      said = 0
      for x in w.mail.all:
        if x.kind == mkRecordsState and x.recStatus.store == st and
            "could not be read" in x.recStatus.why:
          why = x.recStatus.why
          inc said
      if why.len == 0: sleep 20
    doAssert "could not be read" in why, why
    doAssert said == 1, "said " & $said & " times"
    doAssert w.placedCount == 0
    travelFailAhead = false
    let againBy = getMonoTime() + initDuration(seconds = 30)
    var seen = false
    while getMonoTime() < againBy and not seen:
      flush(addr w.hold.d)
      w.mail.pump()
      seen = w.placedCount > 0
      if not seen: sleep 20
    doAssert seen, "an error does not clear the write-back that is due"
    travelIdleMs = 60_000
    travelFailAhead = false

  block closeSaysTheReadError:
    ## A close whose write-back cannot read the records says that and does not claim placing.
    ## Seen to fail: the close's why was empty and the store closed as if nothing was owed.
    var w = newWb()
    let fx = scenario(dir, "wbcloseerr")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let before = fx.folderBytes
    travelFailAhead = true
    let id = w.th.send(closeRequest(st, writeBack = true))
    let ans = w.mail.answerTo(id)
    doAssert not ans.placing and "could not be read" in ans.why, ans.why
    doAssert w.mail.stateOf(st, {ssClosed}).state == ssClosed
    flush(addr w.hold.d)
    doAssert fx.folderBytes == before and w.placedCount == 0
    travelFailAhead = false

  block confirmKeepsTheRealError:
    ## Seen to fail: a meta write that failed was said as the folder not being looked at,
    ## and the retry said the same.
    var w = newWb()
    let fx = scenario(dir, "wbconfirm")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    travelFailConfirm = true
    let id = w.th.send(snapshotRequest(st))
    let handed = w.mail.answerTo(id)
    doAssert handed.placing, handed.why
    flush(addr w.hold.d)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plWritten, placed.placedError
    discard w.th.ask(fenceRequest(st), 30_000)
    w.mail.pump()
    var why = ""
    for x in w.mail.all:
      if x.kind == mkRecordsState and x.recStatus.store == st and x.recStatus.why.len > 0:
        why = x.recStatus.why
    doAssert "the meta could not be written" in why, why
    doAssert "looked at" notin why and "another computer" notin why, why
    travelFailConfirm = false
    let again = w.th.ask(snapshotRequest(st), 30_000)
    doAssert not again.placing and "the meta could not be written" in again.why, again.why
    doAssert "another computer" notin again.why
    flush(addr w.hold.d)
    doAssert w.placedCount == 1
    travelFailConfirm = false

  block missingProjectFileIsNotWritten:
    ## A missing project file fails the place; the folder copy is not written.
    ## Seen to fail: with the project file not passed as beside, the place was plWritten
    ## and the folder bytes changed.
    var w = newWb()
    let fx = scenario(dir, "wbnif")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    removeFile(fx.folder / "project.nif")
    let before = fx.folderBytes
    let id = w.th.send(snapshotRequest(st))
    let handed = w.mail.answerTo(id)
    doAssert handed.placing, handed.why
    flush(addr w.hold.d)
    let placed = w.waitPlaced(st)
    doAssert placed.placedAs == plFailed, $placed.placedAs & " " & placed.placedError
    doAssert "the project folder is not there" in placed.placedError, placed.placedError
    doAssert fx.folderBytes == before

  block closeSnapshotFailsKeepsTheQueuedWrite:
    ## A close whose snapshot raises before the copy is handed over does not drop a
    ## write queued during the backup. The close answers placing false with that error,
    ## once; the write is kept in the local database, which the failed copy left open.
    ## Seen to fail: with the wait only when outstandingKey was set, the write was
    ## akUnavailable "there is no such database" and 1005 was not in the local database.
    holdEntered.store(0)
    holdGo.store(0)
    defer:
      holdGo.store(1)
      setTravelFaultHook(nil)
    var w = newWb()
    let fx = scenario(dir, "wbfailq")
    discard fx.inStep()
    let st = w.openUp(fx.stamped(true))
    w.ahead(st)
    let before = fx.folderBytes
    setTravelFaultHook(failHeldSnap)
    let closeId = w.th.send(closeRequest(st, writeBack = true))
    let reached = getMonoTime() + initDuration(seconds = 30)
    while holdEntered.load == 0 and getMonoTime() < reached:
      sleep 5
    doAssert holdEntered.load == 1, "the snapshot was not reached"
    let writeId = w.th.send(writeRequest(st, @[contentAt(5)]))
    holdGo.store(1)
    let ans = w.mail.answerTo(closeId)
    doAssert not ans.placing and "the disk is full" in ans.why, ans.why
    let written = w.mail.answerTo(writeId)
    doAssert written.kind == akOk and written.results.len == 1 and
      written.results[0].failed.len == 0, written.why
    doAssert w.mail.stateOf(st, {ssClosed}).state == ssClosed
    discard w.th.ask(fenceRequest(st), 30_000)
    var said = 0
    for x in w.mail.all:
      if x.isAnswer and "the disk is full" in x.recAnswer.why: inc said
      elif x.kind == mkRecordsState and "the disk is full" in x.recStatus.why: inc said
    doAssert said == 1, "said " & $said & " times"
    doAssert w.th.stop()
    doAssert "1005" in contents(fx.work), contents(fx.work)
    doAssert "1005" notin contents(fx.folderFile) and fx.folderBytes == before

proc armPause() =
  pauseHits.store(0)
  pauseRelease.store(0)
  pauseGate = true

proc releasePause() =
  pauseRelease.store(1_000_000)
  pauseGate = false

proc main*() =
  pollEveryMs = 20
  let dir = tempFolder("main")
  try:
    block writeThenLookup:
      var r = newRig()
      let path = dir / "a.vsdb"
      let st = r.opened(path)
      doAssert r.mail.stateOf(st, {ssReady}).state == ssReady
      doAssert isStoreFile(path), "an open database is on the list"
      let id = r.newContent(st, 1)
      # a write handed in, then a lookup handed in: the lookup sees the write
      let w = r.th.send(writeRequest(st, @[
        sightingOp(id, "/d/f1.sgy", "f1.sgy", Now, Now), editsOp(id, 0, editsRow(7))]))
      let l = r.th.send(lookupRequest(st, @[stampOf(1)]))
      let wa = r.mail.answerTo(w)
      doAssert wa.kind == akOk and wa.results[0].done
      doAssert wa.results[1].edits.outcome == ewWritten and wa.results[1].edits.revision == 1
      let la = r.mail.answerTo(l)
      doAssert la.kind == akOk and la.store == st
      doAssert la.lookups[0].contents.len == 1, "lookup found one content"
      doAssert la.lookups[0].contents[0].confirmed
      doAssert la.lookups[0].contents[0].edits.get.killed == 7, "lookup: the write is seen"
      # the same through ask: the answer reflects the writes handed in before it
      discard r.th.send(writeRequest(st, @[editsOp(id, 1, editsRow(8))]))
      let again = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert again.lookups[0].contents[0].edits.get.killed == 8, "ask: the write is seen"
      doAssert again.lookups[0].contents[0].edits.get.revision == 2
      # contents by id, a page, a plan
      let byId = r.th.ask(contentsRequest(st, @[id, ContentId(99999)]), 30_000)
      doAssert byId.rows.len == 1 and byId.rows[0].id == id
      let page = r.th.ask(pageRequest(st, 10, 0), 30_000)
      doAssert page.kind == akOk and page.rows.len == 1
      let plan = r.th.ask(planRequest(st, Now - 1, @[]), 30_000)
      doAssert plan.kind == akOk and plan.rows.len == 0, "the content has edits: not planned"

    block oneCommit:
      var r = newRig()
      let path = dir / "commit.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      let seq0 = other.currentSeq
      let version0 = other.dataVersion
      var ops: seq[WriteOp]
      for i in 0..<5000:
        ops.add contentAt(i, "/d/f" & $i & ".sgy")
      let ans = r.th.ask(writeRequest(st, ops), 60_000)
      doAssert ans.kind == akOk and ans.results.len == 5000
      doAssert ans.results[4999].failed.len == 0 and ans.results[4999].id != ans.results[0].id
      doAssert other.contentCount == 5000
      doAssert other.currentSeq == seq0 + 1,
        "one commit: the change number moved " & $(other.currentSeq - seq0) & " times"
      doAssert other.dataVersion == version0 + 1, "one commit: the data version moved once"
      # the thread's own commit is not reported as a change
      sleep 80
      r.mail.pump()
      doAssert r.mail.all.len > 0
      for x in r.mail.all:
        doAssert x.kind != mkRecordsChanged, "an own write was reported as a change"

    block editChains:
      var r = newRig()
      let path = dir / "chains.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      var marker = 50
      template behindSlow(body: untyped) =
        ## `body` runs while the thread is in a bulk chunk, so what it hands in
        ## is queued and taken as one turn
        block:
          inc marker
          armPause()
          let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(marker), pauseOp(1)]]))
          doAssert waitUntil(pauseHits.load >= 1), "the slow chunk began"
          body
          releasePause()
          discard r.mail.answerTo(slow, final = true)
      proc written(a: Answer; rev: int64) =
        doAssert a.kind == akOk and a.results[0].edits.outcome == ewWritten and
          a.results[0].edits.revision == rev, "expected revision " & $rev & ", got " &
          $a.results[0].edits.outcome & " " & $a.results[0].edits.revision
      let x = r.newContent(st, 1)
      r.th.ask(writeRequest(st, @[editsOp(x, 0, editsRow(1))]), 30_000).written(1)
      # two callers who both expect revision 1: one is written, the other a conflict
      # with the stored row, in one turn and in two
      var a, b: RequestId
      behindSlow:
        a = r.th.send(writeRequest(st, @[editsOp(x, 1, editsRow(10))]))
        b = r.th.send(writeRequest(st, @[editsOp(x, 1, editsRow(20))]))
      r.mail.answerTo(a).written(2)
      let lost = r.mail.answerTo(b)
      doAssert lost.results[0].edits.outcome == ewConflict, "the second is a conflict"
      doAssert lost.results[0].edits.stored.get.killed == 10, "with the first's row"
      r.th.ask(writeRequest(st, @[editsOp(x, 2, editsRow(30))]), 30_000).written(3)
      let again = r.th.ask(writeRequest(st, @[editsOp(x, 2, editsRow(40))]), 30_000)
      doAssert again.results[0].edits.outcome == ewConflict and
        again.results[0].edits.stored.get.killed == 30
      # a chain counting up its revision, in one turn: each is answered its own revision
      var ids: seq[RequestId]
      behindSlow:
        for k in 0..<3:
          ids.add r.th.send(writeRequest(st, @[editsOp(x, 3 + k, editsRow(100 + k))]))
      for k in 0..<3:
        r.mail.answerTo(ids[k]).written(4 + k)
      # and the same chain over three turns ends at the same revision
      for k in 0..<3:
        r.th.ask(writeRequest(st, @[editsOp(x, 6 + k, editsRow(200 + k))]), 30_000).written(7 + k)
      doAssert other.editsOf(x).get.revision == 9 and other.editsOf(x).get.killed == 202
      # a chain whose first write conflicts: all three do
      var conflicts: seq[RequestId]
      behindSlow:
        for k in 0..<3:
          conflicts.add r.th.send(writeRequest(st, @[editsOp(x, 1 + k, editsRow(300 + k))]))
      for k in 0..<3:
        let a = r.mail.answerTo(conflicts[k])
        doAssert a.results[0].edits.outcome == ewConflict, "write " & $k & " is a conflict"
        doAssert a.results[0].edits.stored.get.revision == 9
      # a chain on a content that is gone: all are gone
      other.writing ch:
        discard other.removeContents(ch, [x])
      for k in 0..<2:
        let a = r.th.ask(writeRequest(st, @[editsOp(x, 9 + k, editsRow(1))]), 30_000)
        doAssert a.results[0].edits.outcome == ewGone

    block guardedBulk:
      var r = newRig()
      let path = dir / "guarded.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let x = r.newContent(st, 1)
      doAssert r.th.ask(writeRequest(st, @[
        sightingOp(x, "/d/f1.sgy", "f1.sgy", Now, Now + 50)]), 30_000).kind == akOk
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(2), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      # an older value handed in as bulk work, then the user's newer one, interactive
      let old = r.th.send(bulkWriteRequest(st, @[@[
        treatIfOlderOp(x, tpKind, some("old"), Now + 10),
        sightingIfNewerOp(x, "/d/f1.sgy", "f1.sgy", Now, Now + 10)]]))
      let user = r.th.send(writeRequest(st, @[treatOp(x, tpKind, some("new"), Now + 20)]))
      releasePause()
      doAssert r.mail.answerTo(user).results[0].done
      let oldDone = r.mail.answerTo(old)
      doAssert not oldDone.results[0].done and not oldDone.results[1].done, "the old one stays out"
      discard r.mail.answerTo(old, final = true)
      discard r.mail.answerTo(slow, final = true)
      doAssert other.contentsById([x])[0].treat.get.kind == some("new"), "the user's new stays"
      doAssert other.sightingsOf(x)[0].seenAt == Now + 50, "seen_at did not move back"
      # a bulk treat newer than the stored one is written
      let newer = r.th.send(bulkWriteRequest(st, @[@[
        treatIfOlderOp(x, tpKind, some("newest"), Now + 30)]]))
      doAssert r.mail.answerTo(newer).results[0].done
      doAssert other.contentsById([x])[0].treat.get.kind == some("newest")
      # a bulk write holds only guarded writes; a hand-built one is refused, not run
      let unguarded = @[@[treatOp(x, tpKind, some("z"), Now)]]
      var refusedBulk = false
      try:
        discard bulkWriteRequest(st, unguarded)
      except AssertionDefect:
        refusedBulk = true
      doAssert refusedBulk, "bulkWriteRequest took an unguarded write"
      let byHand = Request(store: st, kind: rqBulkWrite,
        chunks: @[@[sightingOp(x, "/d/z", "z", Now, Now)]])
      let refusedId = r.th.send(byHand)
      let refusedAns = r.mail.answerTo(refusedId)
      doAssert refusedAns.kind == akFailed and "guarded" in refusedAns.why
      let noHash = r.th.ask(writeRequest(st, @[WriteOp(kind: wkFull, id: x)]), 30_000)
      doAssert noHash.kind == akFailed and "hash" in noHash.why
      doAssert r.th.ask(fenceRequest(st), 30_000).kind == akOk, "the thread lives"

    block between:
      var r = newRig()
      let path = dir / "between.vsdb"
      let st = r.opened(path)
      let id = r.newContent(st, 1)
      var chunks: seq[seq[WriteOp]]
      for c in 0..<3:
        chunks.add @[contentAt(10 + c), pauseOp(1)]
      armPause()
      let bulk = r.th.send(bulkWriteRequest(st, chunks))
      doAssert waitUntil(pauseHits.load >= 1), "chunk 0 is in hand"
      let l = r.th.send(lookupRequest(st, @[stampOf(1)]))
      releasePause()
      let c0 = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsWritten and x.recAnswer.request == bulk and x.recAnswer.chunk == 0)
      doAssert c0 >= 0
      let la = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsLookedUp and x.recAnswer.request == l)
      doAssert la >= 0
      let last = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsWritten and x.recAnswer.request == bulk and x.recAnswer.chunk == 2)
      let fin = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsDone and x.recAnswer.request == bulk)
      doAssert last >= 0 and fin >= 0
      doAssert la < last, "between: the lookup waited for the whole bulk write"
      doAssert la < fin and last < fin
      let done = r.mail.all[fin].recAnswer
      doAssert done.final and done.chunk == 3 and done.kind == akOk
      for c in 0..<3:
        let at = r.mail.indexOf(proc (x: Msg): bool =
          x.kind == mkRecordsWritten and x.recAnswer.request == bulk and
            x.recAnswer.chunk == c)
        doAssert r.mail.all[at].recAnswer.results[0].id != id
        doAssert r.mail.all[at].recAnswer.results[1].done

    block noticed:
      var r = newRig()
      let path = dir / "noticed.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      var made: ContentId
      other.writing ch:
        made = other.upsertContent(ch, 4242, 7, none(uint64), 0, Now)
      let wrote = getMonoTime()
      let at = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.store == st)
      doAssert at >= 0, "another connection's write was not noticed"
      doAssert getMonoTime() - wrote < initDuration(seconds = 2), "noticed within 2 s"
      let change = r.mail.all[at].recChange
      doAssert made in change.ids and not change.overflow
      doAssert change.changeSeq == 1
      # and the next write is noticed too, without the first again
      other.writing ch:
        discard other.upsertContent(ch, 4243, 8, none(uint64), 0, Now)
      let isSecond = proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.changeSeq == 2
      let more = r.mail.indexOf(isSecond, at + 1)
      doAssert more >= 0 and r.mail.all[more].recChange.ids.len == 1
      # another program's commit that moves the change number without changing a
      # content (a touch) is taken in, so the thread's own write that follows is not
      # reported as foreign by the next foreign write
      other.writing ch:
        other.touch(ch, [made], Now)
      sleep 80
      let mine = r.newContent(st, 7)
      var theirs: ContentId
      other.writing ch:
        theirs = other.upsertContent(ch, 4244, 9, none(uint64), 0, Now)
      let last = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and theirs in x.recChange.ids)
      doAssert last >= 0
      doAssert mine notin r.mail.all[last].recChange.ids, "an own write was reported as foreign"

    block conflict:
      var a = newRig()
      var b = newRig()
      let path = dir / "two.vsdb"
      # both make the file at once
      let sa = a.th.openStore(path, skProject)
      let sb = b.th.openStore(path, skProject)
      doAssert a.mail.stateOf(sa, {ssReady, ssUnavailable}).state == ssReady
      doAssert b.mail.stateOf(sb, {ssReady, ssUnavailable}).state == ssReady
      let id = a.newContent(sa, 1)
      let lookedA = a.th.ask(writeRequest(sa, @[editsOp(id, 0, editsRow(11))]), 30_000)
      doAssert lookedA.results[0].edits.outcome == ewWritten
      let lostB = b.th.ask(writeRequest(sb, @[editsOp(id, 0, editsRow(22))]), 30_000)
      doAssert lostB.kind == akOk
      doAssert lostB.results[0].edits.outcome == ewConflict, "the second write is a conflict"
      doAssert lostB.results[0].edits.stored.get.killed == 11, "the stored row comes back"
      let kept = a.th.ask(lookupRequest(sa, @[stampOf(1)]), 30_000)
      doAssert kept.lookups[0].contents[0].edits.get.killed == 11, "the first write is kept"
      # B is told what A wrote
      let told = b.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and id in x.recChange.ids)
      doAssert told >= 0
      let again = b.th.ask(writeRequest(sb, @[editsOp(id, 1, editsRow(33))]), 30_000)
      doAssert again.results[0].edits.outcome == ewWritten and
        again.results[0].edits.revision == 2

    block failedBatch:
      var r = newRig()
      let path = dir / "fail.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      let id = r.newContent(st, 1)
      other.exec "CREATE TRIGGER nosight BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ABORT, 'no sightings today'); END"
      let before = other.contentCount
      let bad = r.th.ask(writeRequest(st, @[contentAt(2),
        sightingOp(id, "/d/x", "x", Now, Now)]), 30_000)
      doAssert bad.kind == akOk
      for res in bad.results:
        doAssert "no sightings today" in res.failed, "each write says why: " & res.failed
      doAssert other.contentCount == before, "the batch was rolled back"
      other.exec "DROP TRIGGER nosight"
      let good = r.th.ask(writeRequest(st, @[contentAt(2)]), 30_000)
      doAssert good.results[0].failed.len == 0, "the thread went on"
      doAssert other.contentCount == before + 1
      # one bad request of a run does not fail its neighbours
      other.exec "CREATE TRIGGER nosight BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ABORT, 'no sightings today'); END"
      let held = other.contentCount
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(40), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      let first = r.th.send(writeRequest(st, @[contentAt(41)]))
      let middle = r.th.send(writeRequest(st, @[contentAt(42), sightingOp(id, "/d/y", "y", Now,
        Now)]))
      let third = r.th.send(writeRequest(st, @[contentAt(43)]))
      releasePause()
      doAssert r.mail.answerTo(first).results[0].failed.len == 0
      let mid = r.mail.answerTo(middle)
      doAssert mid.results.len == 2
      for res in mid.results:
        doAssert "no sightings today" in res.failed
      doAssert r.mail.answerTo(third).results[0].failed.len == 0, "the third stands"
      discard r.mail.answerTo(slow, final = true)
      doAssert other.contentCount == held + 1 + 2, "the middle one was rolled back alone"
      other.exec "DROP TRIGGER nosight"
      # SQLite ends the whole transaction (a RAISE(ROLLBACK)): the true words come back,
      # not "no such savepoint"
      other.exec "CREATE TRIGGER hardstop BEFORE INSERT ON sighting BEGIN " &
        "SELECT RAISE(ROLLBACK, 'the trigger ended the transaction'); END"
      let hard = r.th.ask(writeRequest(st, @[contentAt(44), sightingOp(id, "/d/z", "z", Now,
        Now)]), 30_000)
      for res in hard.results:
        doAssert "the trigger ended the transaction" in res.failed, res.failed
      other.exec "DROP TRIGGER hardstop"
      doAssert r.th.ask(writeRequest(st, @[contentAt(45)]), 30_000).results[0].failed.len == 0

    block asksAtTheDeadline:
      var r = newRig()
      let path = dir / "ask.vsdb"
      let st = r.opened(path)
      let other = open(path, RecordsAppId, Migrations)
      discard r.newContent(st, 1)
      armPause()
      let slow = r.th.send(bulkWriteRequest(st, @[@[contentAt(2), pauseOp(1)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      let began = getMonoTime()
      let late = r.th.ask(lookupRequest(st, @[stampOf(1)]), 60)
      let took = getMonoTime() - began
      doAssert late.kind == akTimeout, "the ask came back before its deadline's end"
      doAssert took >= initDuration(milliseconds = 50) and
        took < initDuration(milliseconds = 600), "the deadline held: " & $took
      releasePause()
      discard r.mail.answerTo(slow, final = true)
      # the thread is alive, and answers what comes now
      let ok = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert ok.kind == akOk and ok.lookups[0].contents.len == 1
      # deadlines of a few milliseconds race the thread's answer: either is whole
      var timeouts, answers = 0
      for i in 0..<300:
        let a = r.th.ask(lookupRequest(st, @[stampOf(1)]), i mod 3)
        case a.kind
        of akTimeout: inc timeouts
        of akOk:
          doAssert a.lookups.len == 1
          inc answers
        else: doAssert false, "an ask came to " & $a.kind
      doAssert timeouts + answers == 300
      let last = r.th.ask(lookupRequest(st, @[stampOf(1)]), 30_000)
      doAssert last.kind == akOk

    block refusedOnTheStoreThread:
      var r = newRig()
      var t: Thread[ptr StoreThread]
      refused.store 0
      createThread(t, askOnStoreThread, addr r.th)
      joinThread t
      doAssert refused.load == 1, "refused: ask ran on the store thread"
      doAssert not onStoreThread()

    block stopWithRequestsQueued:
      var r = newRig()
      let path = dir / "stop.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let base = other.contentCount
      armPause()
      let bulk = r.th.send(bulkWriteRequest(st, @[@[contentAt(100), pauseOp(1)],
        @[contentAt(101)], @[contentAt(102)], @[contentAt(103)]]))
      let second = r.th.send(bulkWriteRequest(st, @[@[contentAt(104)]]))
      doAssert waitUntil(pauseHits.load >= 1), "the chunk is in hand"
      var writes: seq[RequestId]
      for i in 0..<3:
        writes.add r.th.send(writeRequest(st, @[contentAt(200 + i)]))
      # stop sets quit; the pause gate notices and the queued writes are taken first
      doAssert r.th.stop(getMonoTime() + initDuration(seconds = 20))
      releasePause()
      for id in writes:
        let a = r.mail.answerTo(id)
        doAssert a.kind == akOk and a.results[0].failed.len == 0
      doAssert other.contentCount == base + 1 + 3, "stop: the queued writes were lost"
      other.close()
      doAssert not isStoreFile(path), "a stopped thread holds no database"
      let fin = r.mail.answerTo(bulk, final = true)
      doAssert fin.kind == akDropped and fin.chunk == 1, "stopped after chunk " & $fin.chunk
      doAssert r.mail.answerTo(second, final = true).kind == akDropped
      # each request has exactly one last answer
      r.mail.pump()
      var lastOf = 0
      for x in r.mail.all:
        if x.isAnswer and x.recAnswer.request == bulk and x.recAnswer.final:
          inc lastOf
      doAssert lastOf == 1
      doAssert r.th.send(lookupRequest(st, @[])) == NoRequest, "refused after the stop"
      doAssert r.th.ask(lookupRequest(st, @[]), 100).kind == akUnavailable
      doAssert r.th.openStore(path, skUser) == NoStore
      doAssert r.th.stop(), "stop twice"

    block stopPastItsDeadline:
      var r = newRig()
      let path = dir / "late.vsdb"
      let st = r.opened(path)
      var other = open(path, RecordsAppId, Migrations)
      let base = other.contentCount
      discard r.th.send(bulkWriteRequest(st, @[@[contentAt(300), pauseOp(200)]]))
      doAssert waitUntil(other.contentCount == base + 1)
      doAssert not r.th.stop(getMonoTime() + initDuration(milliseconds = 100)),
        "the deadline came first: stop says so"
      doAssert r.th.stuckOn.len > 0
      doAssert not other.inTransaction
      doAssert r.th.stop(getMonoTime() + initDuration(seconds = 20)), "it ends on its own"
      doAssert r.th.stuckOn.len == 0
      other.close()
      doAssert not isStoreFile(path)

    block unavailable:
      var r = newRig()
      # a parent that is a file cannot be made a folder: the open says why. A missing
      # folder of a project store is created (the database is made empty).
      writeFile(dir / "not-a-folder", "x")
      let missing = dir / "not-a-folder" / "x.vsdb"
      let st = r.th.openStore(missing, skProject)
      let said = r.mail.stateOf(st, {ssUnavailable, ssReady})
      doAssert said.state == ssUnavailable and said.why.len > 0, "the reason is given"
      doAssert r.mail.stateOf(st, {ssOpening}).state == ssOpening
      let foreign = dir / "foreign.vsdb"
      writeFile(foreign, "this is not a database file, only some text " & "x".repeat(200))
      let sf = r.opened(foreign)
      let bad = r.mail.stateOf(sf, {ssUnavailable, ssReady})
      doAssert bad.state == ssUnavailable and bad.why.len > 0
      doAssert readFile(foreign).startsWith("this is not"), "a foreign file is left alone"
      for store in [st, sf, StoreId(777)]:
        let a = r.th.ask(lookupRequest(store, @[stampOf(1)]), 30_000)
        doAssert a.kind == akUnavailable and a.why.len > 0, "a lookup is answered"
        let w = r.th.ask(writeRequest(store, @[contentAt(1)]), 30_000)
        doAssert w.kind == akUnavailable
        let posted = r.th.send(writeRequest(store, @[contentAt(1)]))
        let pa = r.mail.answerTo(posted)
        doAssert pa.kind == akUnavailable and pa.store == store
      let bulk = r.th.send(bulkWriteRequest(st, @[@[contentAt(1)]]))
      doAssert r.mail.answerTo(bulk, final = true).kind == akUnavailable
      doAssert not isStoreFile(missing)
      let lost = r.th.ask(fenceRequest(st), 30_000)
      doAssert lost.kind == akOk, "a fence is answered whatever the database"

    block readOnly:
      var r = newRig()
      let path = dir / "ro.vsdb"
      let rw = r.opened(path)
      let id = r.newContent(rw, 1)
      doAssert r.th.ask(fenceRequest(rw), 30_000).kind == akOk
      let ro = r.opened(path, dmReadOnly)
      doAssert r.mail.stateOf(ro, {ssReadOnly}).state == ssReadOnly
      let w = r.th.ask(writeRequest(ro, @[editsOp(id, 0, editsRow(1))]), 30_000)
      doAssert w.kind == akUnavailable and "read-only" in w.why
      doAssert r.th.ask(lookupRequest(ro, @[stampOf(1)]), 30_000).lookups[0].contents.len == 1
      # a write through the read-write one is noticed by the read-only one
      discard r.th.ask(writeRequest(rw, @[editsOp(id, 0, editsRow(5))]), 30_000)
      let told = r.mail.indexOf(proc (x: Msg): bool =
        x.kind == mkRecordsChanged and x.recChange.store == ro and id in x.recChange.ids)
      doAssert told >= 0

    block closing:
      var r = newRig()
      let path = dir / "close.vsdb"
      let st = r.opened(path)
      discard r.newContent(st, 1)
      doAssert isStoreFile(path)
      let closeId = r.th.closeStore(st)
      doAssert r.mail.stateOf(st, {ssClosed}).state == ssClosed
      doAssert r.mail.answerTo(closeId).kind == akOk, "the close is answered"
      let closeAgain = r.th.closeStore(st)
      doAssert r.mail.answerTo(closeAgain).kind == akUnavailable, "closing an unknown store is refused"
      doAssert not isStoreFile(path), "no statement outlives its connection"
      let a = r.th.ask(lookupRequest(st, @[]), 30_000)
      doAssert a.kind == akUnavailable
      # it can be opened again, as a store of its own
      let again = r.opened(path)
      doAssert r.th.ask(lookupRequest(again, @[stampOf(1)]), 30_000).lookups[0].contents.len == 1
      doAssert r.th.stop()
      doAssert not isStoreFile(path)
    when defined(posix):
      crashBlocks(dir)
    travelBlocks(dir)
    writeBackBlocks(dir)
  finally:
    removeDir(dir)
  echo "trecordthread: ok"

when isMainModule:
  main()
