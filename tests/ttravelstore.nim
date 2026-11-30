## The two file steps of a records database that travels with its project
## (`core/records/travelstore`): the folder copy made from the open working database, and the
## reading of a copy fetched from the folder.
##
## - a copy reads back with the generation one above the base, a new copy id each time, the
##   rollback-journal mode, the working-only rows gone and no side file beside it; the working
##   database keeps its rows, gets the pending rows, and its `changeSeq` does not move;
## - a snapshot that fails at any stage (after the snapshot, after its meta, in the pending
##   write) leaves no file and the working rows as they were; a name that is taken, a folder
##   that is not there and a meta that is not usable are refused, the taken file untouched;
## - a copy that cannot be used is told apart: absent, damaged (truncated, random bytes, a
##   text file, an empty file, a meta row that cannot be read, a failed check), not ours
##   (another application, no copy meta, the write-ahead mode), another project's, newer;
##   a side file beside a copy is a failed read, never a rename;
## - reading never writes: the folder's names and the file's bytes are the same after.
##
## Seen to fail (the module edited, the test run, the edit undone): with the journal mode left
## as it was, "journal mode" (and the module's own check); with the generation base + 0, "generation"; with the copy id
## fixed, "copy ids differ"; with the working-only rows kept, "baseCopyId" row count; with the
## outgoing file left when the stamp fails, "snapshot fault left a file"; with the pending
## rows written outside the transaction, "pending rows survived a fault"; with `writing` for
## the pending write, "changeSeq moved"; with the check of the application id left out,
## "not ours"; with `quick_check` left out, "garbled page 3"; with the write-ahead header test
## left out, "write-ahead mode" (a side file appeared); with an unreadable row accepted,
## "damaged meta"; with a newer schema read as damaged, "newer"; with the project id not
## compared, "another project";
## with the overflow guard removed, "overflowing generation"; with a copy of generation
## high(int64) accepted, "no next one"; with an older schema classed as damaged, "older";
## with the side-file look before reading removed, "a -wal beside the copy"; with the
## read-only open's wait at its 30 s default, "the wait was"; with the caller's project id
## and base generation not compared to the database's, "refusals wrote" (or the wrong
## copy made); with the header read of an open store file allowed, "a file open in the
## store"; with the original exception not kept as parent, "the cause is the parent"; with
## the clean-up leaving side files, "a side file stays"; with a link followed, "a link is
## read"; with writtenAt 0 kept, "writtenAt 0 was not replaced"; with the side-file check
## after the stamp removed, "a side file stays (-wal)". Not killed: the early check of
## unreadable rows in the working database (the pending write refuses them later, with the
## same result), so only its cost differs.

import std/[algorithm, monotimes, os, osproc, streams, strutils, sysrand, times]
when defined(posix):
  from std/posix import TPollfd, poll, POLLIN
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema, travelstore, traveldecide]

const
  Pid = "0123456789abcdef0123456789abcdef"
  Other = "fedcba9876543210fedcba9876543210"
  BaseCopy = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

proc tempFolder(name: string): string =
  result = getTempDir() / ("ttravelstore-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc names(dir: string): seq[string] =
  for k, p in walkDir(dir):
    result.add p.extractFilename
  result.sort

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step()
  st.columnInt(0)

proc workingDb(dir: string; seq = 7): Database =
  ## A working database with a few rows, `changeSeq` as given and a base copy.
  result = open(dir / "records.vsdb", RecordsAppId, Migrations)
  result.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
    "VALUES(10, 1, 1, 1, " & $seq & "), (20, 2, 1, 1, " & $seq & ")"
  result.exec "UPDATE meta SET int = " & $seq & " WHERE key = 'changeSeq'"
  result.writeTravelMeta(TravelMeta(projectId: Pid, baseCopyId: BaseCopy,
    baseGeneration: 3, baseStamp: "10 20", writtenSeq: 5, projectFolder: "/p",
    projectName: "p", lastOpenedAt: 99))

const Asked = TravelMeta(projectId: Pid, baseGeneration: 3, writtenAt: 1_700_000_000_000_000_000,
  writtenBy: "host user")

proc readMeta(path: string): TravelMeta =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  result = c.readTravelMeta
  c.close()

proc tweak(path, sql: string) =
  ## Changes a copy by hand, leaving it in the journal mode a copy has.
  var c = open(path, RecordsAppId, Migrations)
  c.exec sql
  c.exec "PRAGMA journal_mode=DELETE"
  c.close()

proc headerMode(path: string): (byte, byte) =
  let s = readFile(path)
  (byte(s[18]), byte(s[19]))

type Fail = ref object of CatchableError

proc failAt(stage: TravelStage): TravelFaultHook =
  case stage
  of tsSnapshotted:
    result = proc (s: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
      if s == tsSnapshotted: raise Fail(msg: "fault")
  of tsStamped:
    result = proc (s: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
      if s == tsStamped: raise Fail(msg: "fault")
  of tsPending:
    result = proc (s: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
      if s == tsPending: raise Fail(msg: "fault")

var
  plantAt {.threadvar.}: string   ## the file the planting hook makes
  plantRaises {.threadvar.}: bool ## whether it then fails the call

proc plant(stage: TravelStage) {.nimcall, gcsafe, raises: [CatchableError].} =
  ## At `tsStamped`: a stray file beside the outgoing copy, and perhaps a failure.
  if stage == tsStamped:
    writeFile(plantAt, "stray")
    if plantRaises:
      raise Fail(msg: "fault")

proc main*() =
  let dir = tempFolder("main")
  let fetched = tempFolder("fetched")
  try:
    let work = workingDb(dir)
    var firstCopy = ""

    block copy_reads_back:
      let out1 = dir / "outgoing-1-1.vsdb"
      let m = work.makeFolderCopy(out1, Asked)
      doAssert m.generation == 4, "generation: " & $m.generation
      doAssert m.copyId.len == 32 and m.projectId == Pid
      doAssert m.sourceSeq == 7
      firstCopy = m.copyId
      doAssert names(dir) == @["outgoing-1-1.vsdb", "records.vsdb"] or
        names(dir) == @["outgoing-1-1.vsdb", "records.vsdb", "records.vsdb-shm",
          "records.vsdb-wal"], "side files beside the copy: " & $names(dir)
      doAssert not fileExists(out1 & "-wal") and not fileExists(out1 & "-journal") and
        not fileExists(out1 & "-shm"), "side files beside the copy"
      doAssert headerMode(out1) == (1'u8, 1'u8), "journal mode"
      let r = readMeta(out1)
      doAssert r.generation == 4 and r.copyId == m.copyId and r.projectId == Pid
      doAssert r.writtenAt == Asked.writtenAt and r.writtenBy == "host user"
      doAssert r.sourceSeq == 7
      doAssert r.baseCopyId == "" and r.baseGeneration == 0 and r.writtenSeq == 0 and
        r.pendingCopyId == "" and r.projectFolder == "" and r.lastOpenedAt == 0,
        "working-only rows"
      var c = open(out1, RecordsAppId, Migrations, dmReadOnly)
      doAssert c.scalar("SELECT count(*) FROM content") == 2
      doAssert c.scalar("SELECT count(*) FROM meta WHERE key = 'baseCopyId'") == 0
      c.close()
      # the working database
      let after = work.readTravelMeta
      doAssert after.pendingCopyId == m.copyId and after.pendingSeq == 7
      doAssert after.baseCopyId == BaseCopy and after.baseGeneration == 3 and
        after.writtenSeq == 5 and after.projectFolder == "/p"
      doAssert work.currentSeq == 7, "changeSeq moved"
      # a second copy is another copy
      let out2 = dir / "outgoing-1-2.vsdb"
      let m2 = work.makeFolderCopy(out2, Asked)
      doAssert m2.copyId != m.copyId, "copy ids differ"
      doAssert m2.generation == 4
      doAssert work.readTravelMeta.pendingCopyId == m2.copyId
      removeFile(out2)

    block reads_a_good_copy:
      let good = fetched / "incoming-1.vsdb"
      copyFile(dir / "outgoing-1-1.vsdb", good)
      let listing = names(fetched)
      let bytes = readFile(good)
      let info = readCopyInfo(good)
      doAssert info.kind == fkReadable and info.projectId == Pid and
        info.copyId == firstCopy and info.generation == 4
      doAssert info.writtenBy == "host user"
      doAssert info.writtenAtText == "2023-11-14 22:13 UTC", info.writtenAtText
      doAssert info.asidePath == ""
      doAssert readCopyInfo(good, Pid).kind == fkReadable
      let other = inspectCopy(good, Other)
      doAssert other.problem == cpOtherProject and other.info.kind == fkUnusable,
        "another project"
      doAssert other.info.projectId == Pid
      doAssert names(fetched) == listing and readFile(good) == bytes, "reading wrote"

    block absent_and_unreadable:
      doAssert readCopyInfo(fetched / "none.vsdb").kind == fkNone
      doAssert inspectCopy(fetched / "none.vsdb").problem == cpAbsent
      let good = fetched / "incoming-1.vsdb"
      let listing = names(fetched)
      writeFile(good & "-journal", "x")
      doAssert inspectCopy(good).problem == cpFailed, "a side file beside the copy"
      removeFile(good & "-journal")
      createDir(fetched / "dir.vsdb")
      doAssert readCopyInfo(fetched / "dir.vsdb").kind == fkReadFailed
      removeDir(fetched / "dir.vsdb")
      doAssert names(fetched) == listing

    block damaged_copies:
      let good = readFile(fetched / "incoming-1.vsdb")
      var noise = newString(8192) # (a string of its own: not a seq cast, which shares its memory)
      for i, b in urandom(8192):
        noise[i] = char(b)
      let cases = [("truncated copy", good[0 ..< good.len div 2]),
        ("header only", good[0 ..< 100]), ("random bytes", noise),
        ("a text file", "records of the survey\n".repeat(50)), ("empty", ""),
        ("short", "SQLite format 3\0")]
      for (name, content) in cases:
        let path = fetched / "bad.vsdb"
        writeFile(path, content)
        let listing = names(fetched)
        let r = inspectCopy(path)
        doAssert r.info.kind == fkUnusable and r.problem == cpDamaged,
          name & ": " & $r.problem & " " & r.words
        doAssert names(fetched) == listing and readFile(path) == content,
          name & ": reading wrote"
        removeFile(path)

    block garbled_pages:
      # a page of garbage inside a file whose header is fine: only the check sees it
      let good = readFile(fetched / "incoming-1.vsdb")
      let pageSize = (int(good[16]) shl 8) or int(good[17])
      doAssert good.len mod pageSize == 0 and good.len > 2 * pageSize
      for page in 2 .. good.len div pageSize:
        var bad = good
        for i in (page - 1) * pageSize ..< page * pageSize:
          bad[i] = '\x55'
        let path = fetched / "garbled.vsdb"
        writeFile(path, bad)
        let r = inspectCopy(path)
        doAssert r.info.kind == fkUnusable and r.problem == cpDamaged,
          "garbled page " & $page & ": " & $r.problem & " " & r.words
        removeFile(path)

    block damaged_meta:
      for (name, sql) in [("negative generation",
            "UPDATE meta SET int = -1 WHERE key = 'generation'"),
          ("text where a number is", "UPDATE meta SET int = NULL, text = 'x' " &
            "WHERE key = 'generation'"),
          ("a bad id", "UPDATE meta SET text = 'nothex' WHERE key = 'copyId'")]:
        let path = fetched / "meta.vsdb"
        copyFile(fetched / "incoming-1.vsdb", path)
        tweak(path, sql)
        let r = inspectCopy(path)
        doAssert r.info.kind == fkUnusable and r.problem == cpDamaged,
          "damaged meta " & name & ": " & $r.problem & " " & r.words
        removeFile(path)

    block not_ours:
      let path = fetched / "foreign.vsdb"
      var f = open(path, 0x464f5245'i32, @["CREATE TABLE t(x)"])
      f.exec "INSERT INTO t VALUES(1)"
      f.exec "PRAGMA journal_mode=DELETE"
      f.close()
      var r = inspectCopy(path)
      doAssert r.info.kind == fkUnusable and r.problem == cpNotOurs, "not ours: " & r.words
      removeFile(path)
      # ours, but a working database: no copy meta
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "DELETE FROM meta WHERE key IN ('copyId', 'generation')")
      r = inspectCopy(path)
      doAssert r.info.kind == fkUnusable and r.problem == cpNotOurs, "no copy meta"
      removeFile(path)
      # the write-ahead mode: not opened, so no side file can appear
      var w = open(path, RecordsAppId, Migrations)
      w.writeTravelMeta(TravelMeta(projectId: Pid, copyId: BaseCopy, generation: 2))
      w.close()
      let listing = names(fetched)
      let bytes = readFile(path)
      doAssert headerMode(path) == (2'u8, 2'u8)
      r = inspectCopy(path)
      doAssert r.info.kind == fkUnusable and r.problem == cpNotOurs, "write-ahead mode"
      doAssert names(fetched) == listing and readFile(path) == bytes, "write-ahead mode"
      removeFile(path)

    block newer:
      let path = fetched / "newer.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "PRAGMA user_version = 2")
      let listing = names(fetched)
      let bytes = readFile(path)
      doAssert readCopyInfo(path).kind == fkNewerSchema, "newer"
      doAssert names(fetched) == listing and readFile(path) == bytes
      removeFile(path)

    block snapshot_fails:
      let start = names(dir)
      let unchanged = work.readTravelMeta
      for stage in TravelStage:
        setTravelFaultHook(failAt(stage))
        let out3 = dir / "outgoing-1-3.vsdb"
        var raised = false
        try:
          discard work.makeFolderCopy(out3, Asked)
        except StoreError:
          raised = true
        setTravelFaultHook(nil)
        doAssert raised, "no StoreError at " & $stage
        doAssert names(dir) == start, "snapshot fault left a file: " & $stage
        doAssert work.readTravelMeta == unchanged, "pending rows survived a fault: " & $stage
        doAssert work.currentSeq == 7
      # the pending rows are those of the last copy that succeeded
      let kept = work.readTravelMeta
      doAssert kept.baseCopyId == BaseCopy and kept.writtenSeq == 5
      # a name that is taken is left alone
      let taken = dir / "taken.vsdb"
      writeFile(taken, "mine")
      var refused = false
      try:
        discard work.makeFolderCopy(taken, Asked)
      except StoreError:
        refused = true
      doAssert refused and readFile(taken) == "mine", "a taken name"
      removeFile(taken)
      # a folder that is not there; a meta that is not usable
      for (bad, m) in [(dir / "nodir" / "x.vsdb", Asked),
          (dir / "noid.vsdb", TravelMeta(baseGeneration: 3)),
          (dir / "name.txt", Asked)]:
        var refusedToo = false
        try:
          discard work.makeFolderCopy(bad, m)
        except StoreError:
          refusedToo = true
        doAssert refusedToo and not fileExists(bad), "refused: " & bad
      doAssert work.readTravelMeta == kept, "working rows as they were"
      doAssert names(dir) == start

    block overflow_and_database_meta:
      let start = names(dir)
      let kept = work.readTravelMeta
      var big = Asked
      big.baseGeneration = high(int64)
      work.writeTravelMeta(TravelMeta(projectId: Pid, baseCopyId: BaseCopy,
        baseGeneration: high(int64)))
      doAssertRaises StoreError:
        discard work.makeFolderCopy(dir / "big.vsdb", big)
      doAssert names(dir) == start, "an overflowing generation left a file"
      work.writeTravelMeta(kept)
      # the caller's meta must be the database's own
      var wrongId = Asked
      wrongId.projectId = Other
      var wrongGen = Asked
      wrongGen.baseGeneration = 4
      for m in [wrongId, wrongGen]:
        doAssertRaises StoreError:
          discard work.makeFolderCopy(dir / "wrong.vsdb", m)
      work.exec "UPDATE meta SET int = -1 WHERE key = 'writtenSeq'"
      doAssertRaises StoreError:
        discard work.makeFolderCopy(dir / "wrong.vsdb", Asked)
      work.exec "UPDATE meta SET int = 5, text = NULL WHERE key = 'writtenSeq'"
      doAssert names(dir) == start and work.readTravelMeta == kept, "refusals wrote"
      # the cause is kept
      setTravelFaultHook(failAt(tsStamped))
      try:
        discard work.makeFolderCopy(dir / "cause.vsdb", Asked)
        doAssert false
      except StoreError as e:
        doAssert e.parent != nil and e.parent of Fail, "the cause is the parent"
      setTravelFaultHook(nil)

    block leftovers_are_cleaned:
      let start = names(dir)
      let kept = work.readTravelMeta
      for (suffix, raises) in [("-journal", true), ("-wal", false), ("-shm", false)]:
        plantAt = dir / "plant.vsdb" & suffix
        plantRaises = raises
        setTravelFaultHook(plant)
        doAssertRaises StoreError:
          discard work.makeFolderCopy(dir / "plant.vsdb", Asked)
        setTravelFaultHook(nil)
        doAssert names(dir) == start, "a side file stays (" & suffix & ")"
        doAssert work.readTravelMeta == kept, "pending rows after a side file"

    block written_at_is_now:
      let out5 = dir / "outgoing-1-5.vsdb"
      var asked = Asked
      asked.writtenAt = 0
      let t0 = getTime()
      discard work.makeFolderCopy(out5, asked)
      let t1 = getTime()
      let at = readMeta(out5).writtenAt
      doAssert at >= t0.toUnix * 1_000_000_000'i64 and
        at <= (t1.toUnix + 1) * 1_000_000_000'i64, "writtenAt 0 was not replaced"
      removeFile(out5)

    block high_generation_copy:
      let path = fetched / "high.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "UPDATE meta SET int = 9223372036854775807 WHERE key = 'generation'")
      let r = inspectCopy(path)
      doAssert r.info.kind == fkUnusable and r.problem == cpDamaged,
        "a generation with no next one: " & $r.problem
      removeFile(path)

    block older_copy_is_held:
      let path = fetched / "older.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "PRAGMA user_version = 0")
      let listing = names(fetched)
      let bytes = readFile(path)
      let r = inspectCopy(path)
      doAssert r.info.kind == fkReadFailed and r.problem == cpOlder, "older: " & r.words
      doAssert "older version" in r.words
      doAssert names(fetched) == listing and readFile(path) == bytes
      removeFile(path)

    block real_wal_beside_a_copy:
      # a write-ahead database with a change not yet checkpointed: its -wal is real
      let live = tempFolder("live")
      try:
        let w = workingDb(live)
        w.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) " &
          "VALUES(30, 3, 1, 1, 8)"
        doAssert getFileSize(live / "records.vsdb-wal") > 0
        let path = fetched / "walbeside.vsdb"
        copyFile(fetched / "incoming-1.vsdb", path)
        copyFile(live / "records.vsdb-wal", path & "-wal")
        let listing = names(fetched)
        let bytes = readFile(path)
        let walBytes = readFile(path & "-wal")
        let r = inspectCopy(path)
        doAssert r.info.kind == fkReadFailed and r.problem == cpFailed,
          "a -wal beside the copy: " & $r.problem & " " & r.words
        doAssert names(fetched) == listing and not fileExists(path & "-shm"), "-shm made"
        doAssert readFile(path) == bytes and readFile(path & "-wal") == walBytes
        removeFile(path)
        removeFile(path & "-wal")
      finally:
        removeDir(live)

    block a_link_is_not_followed:
      let target = fetched / "target.vsdb"
      copyFile(fetched / "incoming-1.vsdb", target)
      let link = fetched / "link.vsdb"
      createSymlink(target, link)
      let bytes = readFile(target)
      let r = inspectCopy(link)
      doAssert r.info.kind == fkReadFailed and r.problem == cpFailed, "a link is read"
      doAssert readFile(target) == bytes
      removeFile(link)
      removeFile(target)

    block a_file_open_here_is_refused:
      var head: array[HeaderLen, byte]
      doAssertRaises IOError:
        discard readHeader(dir / "records.vsdb", head)
      let r = inspectCopy(dir / "records.vsdb")
      doAssert r.info.kind == fkReadFailed and r.problem == cpFailed,
        "a file open in the store: " & $r.problem

    when defined(posix):
      block a_locked_copy_fails_fast:
        let python = findExe("python3")
        if python.len == 0 or execCmd(quoteShell(python) & " -I -c \"import sqlite3\"") != 0:
          echo "ttravelstore: no python3 with sqlite3, the lock test is skipped"
        else:
          let path = fetched / "locked.vsdb"
          copyFile(fetched / "incoming-1.vsdb", path)
          let holder = startProcess(python, args = ["-I", "-c",
            "import sqlite3,sys\nc=sqlite3.connect(sys.argv[1],isolation_level=None)\n" &
            "c.execute('BEGIN EXCLUSIVE')\nprint('ready',flush=True)\nsys.stdin.readline()",
            path], options = {poUsePath})
          try:
            var waiting = TPollfd(fd: cint(holder.outputHandle), events: POLLIN)
            if poll(addr waiting, 1, 20_000) <= 0 or holder.outputStream.readLine() != "ready":
              holder.kill()
              echo "ttravelstore: the lock holder did not start, the lock test is skipped"
            else:
              let t0 = getMonoTime()
              let r = inspectCopy(path)
              let took = (getMonoTime() - t0).inMilliseconds
              doAssert r.info.kind == fkReadFailed and r.problem == cpFailed,
                "a locked copy: " & $r.problem & " " & r.words
              doAssert took < 10_000, "the wait was " & $took & " ms"
          finally:
            if holder.running:
              try:
                holder.inputStream.writeLine("")
                holder.inputStream.flush()
              except IOError:
                discard
              if waitForExit(holder, 5000) == -1: # still running
                holder.kill()
            discard holder.waitForExit()
            holder.close()
          removeFile(path)

    block pending_rolls_back:
      # the fault in the pending write: its rows are written inside the transaction, then lost
      let beforeFault = work.readTravelMeta
      setTravelFaultHook(failAt(tsPending))
      try:
        discard work.makeFolderCopy(dir / "outgoing-1-4.vsdb", Asked)
      except StoreError:
        discard
      setTravelFaultHook(nil)
      doAssert work.readTravelMeta == beforeFault, "pending rows survived a fault"
      doAssert not work.inTransaction

  finally:
    removeDir(dir)
    removeDir(fetched)
  echo "ttravelstore: ok"

when isMainModule:
  main()
