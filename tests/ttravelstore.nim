## The file steps of a records database copy in a project folder
## (`core/records/travelstore`): the stamp that makes a snapshot of the open database a folder
## copy, and the reading of a copy fetched from the folder.
## Without the SNR columns in step 5 a backup missing a part error was accepted.
##
## - a stamped snapshot reads back with generation 1, a new copy id each time, the project's
##   id, the rollback-journal mode, the working-only rows gone and no side file beside it; the
##   open database keeps its rows and its `changeSeq`; a project id that is not usable is
##   refused;
## - a copy that cannot be used is told apart: absent, damaged (truncated, random bytes, a
##   text file, an empty file, a meta row that cannot be read, a failed check), not ours
##   (another application, no copy meta, the write-ahead mode), another project's, newer;
##   a side file beside a copy is a failed read, never a rename;
## - reading never writes: the folder's names and the file's bytes are the same after.
##
## Seen to fail (the module edited, the test run, the edit undone): with the journal mode left
## as it was, "journal mode" (and the module's own check); with the generation base + 0 changed,
## "generation"; with the copy id fixed, "copy ids differ"; with the working-only rows kept,
## "baseCopyId" row count; with the check of the application id left out, "not ours"; with
## `quick_check` left out, "garbled page 3"; with the write-ahead header test left out,
## "write-ahead mode" (a side file appeared); with an unreadable row accepted, "damaged meta";
## with a newer schema read as damaged, "newer"; with the project id not compared, "another
## project"; with a copy of generation high(int64) accepted, "no next one"; with an older
## schema classed as damaged, "older"; with the side-file look before reading removed, "a -wal
## beside the copy"; with the read-only open's wait at its 30 s default, "the wait was"; with
## the header read of an open store file allowed, "a file open in the store"; with a link
## followed, "a link is read".

import std/[algorithm, assertions, monotimes, os, osproc, streams, strutils, sysrand, times]
when defined(posix):
  from std/posix import TPollfd, poll, POLLIN
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema, travelstore]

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

proc main*() =
  let dir = tempFolder("main")
  let fetched = tempFolder("fetched")
  try:
    let work = workingDb(dir)
    var firstCopy = ""

    block snapshot_reads_back:
      let out1 = dir / "outgoing-1-1.vsdb"
      work.backupTo(out1)
      stampSnapshot(out1, Pid)
      doAssert names(dir) == @["outgoing-1-1.vsdb", "records.vsdb"] or
        names(dir) == @["outgoing-1-1.vsdb", "records.vsdb", "records.vsdb-shm",
          "records.vsdb-wal"], "side files beside the copy: " & $names(dir)
      doAssert not fileExists(out1 & "-wal") and not fileExists(out1 & "-journal") and
        not fileExists(out1 & "-shm"), "side files beside the copy"
      doAssert headerMode(out1) == (1'u8, 1'u8), "journal mode"
      let r = readMeta(out1)
      doAssert r.generation == 1 and r.copyId.len == 32 and r.projectId == Pid, "generation"
      doAssert r.writtenBy == "this computer" and r.writtenAt > 0
      doAssert r.sourceSeq == 7
      firstCopy = r.copyId
      doAssert r.baseCopyId == "" and r.baseGeneration == 0 and r.writtenSeq == 0 and
        r.pendingCopyId == "" and r.projectFolder == "" and r.lastOpenedAt == 0,
        "working-only rows"
      var c = open(out1, RecordsAppId, Migrations, dmReadOnly)
      doAssert c.scalar("SELECT count(*) FROM content") == 2
      doAssert c.scalar("SELECT count(*) FROM meta WHERE key = 'baseCopyId'") == 0
      c.close()
      # the open database is as it was
      let after = work.readTravelMeta
      doAssert after.baseCopyId == BaseCopy and after.baseGeneration == 3 and
        after.writtenSeq == 5 and after.projectFolder == "/p" and after.pendingCopyId == ""
      doAssert work.currentSeq == 7, "changeSeq moved"
      # a second copy is another copy
      let out2 = dir / "outgoing-1-2.vsdb"
      work.backupTo(out2)
      stampSnapshot(out2, Pid)
      doAssert readMeta(out2).copyId != firstCopy, "copy ids differ"
      removeFile(out2)
      # a project id that is not usable is refused, and the snapshot is left to the caller
      let out3 = dir / "outgoing-1-3.vsdb"
      work.backupTo(out3)
      doAssertRaises StoreError:
        stampSnapshot(out3, "not an id")
      removeFile(out3)

    block reads_a_good_copy:
      let good = fetched / "incoming-1.vsdb"
      copyFile(dir / "outgoing-1-1.vsdb", good)
      let listing = names(fetched)
      let bytes = readFile(good)
      doAssert inspectCopy(good).problem == cpGood
      doAssert inspectCopy(good, Pid).problem == cpGood
      let other = inspectCopy(good, Other)
      doAssert other.problem == cpOtherProject, "another project"
      doAssert names(fetched) == listing and readFile(good) == bytes, "reading wrote"

    block absent_and_unreadable:
      doAssert inspectCopy(fetched / "none.vsdb").problem == cpAbsent
      let good = fetched / "incoming-1.vsdb"
      let listing = names(fetched)
      writeFile(good & "-journal", "x")
      doAssert inspectCopy(good).problem == cpFailed, "a side file beside the copy"
      removeFile(good & "-journal")
      createDir(fetched / "dir.vsdb")
      doAssert inspectCopy(fetched / "dir.vsdb").problem == cpFailed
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
        doAssert r.problem == cpDamaged,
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
        doAssert r.problem == cpDamaged,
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
        doAssert r.problem == cpDamaged,
          "damaged meta " & name & ": " & $r.problem & " " & r.words
        removeFile(path)

    block not_ours:
      let path = fetched / "foreign.vsdb"
      var f = open(path, 0x464f5245'i32, @["CREATE TABLE t(x)"])
      f.exec "INSERT INTO t VALUES(1)"
      f.exec "PRAGMA journal_mode=DELETE"
      f.close()
      var r = inspectCopy(path)
      doAssert r.problem == cpNotOurs, "not ours: " & r.words
      removeFile(path)
      # ours, but a working database: no copy meta
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "DELETE FROM meta WHERE key IN ('copyId', 'generation')")
      r = inspectCopy(path)
      doAssert r.problem == cpNotOurs, "no copy meta"
      removeFile(path)
      # the write-ahead mode: not opened, so no side file can appear
      var w = open(path, RecordsAppId, Migrations)
      w.writeTravelMeta(TravelMeta(projectId: Pid, copyId: BaseCopy, generation: 2))
      w.close()
      let listing = names(fetched)
      let bytes = readFile(path)
      doAssert headerMode(path) == (2'u8, 2'u8)
      r = inspectCopy(path)
      doAssert r.problem == cpNotOurs, "write-ahead mode"
      doAssert names(fetched) == listing and readFile(path) == bytes, "write-ahead mode"
      removeFile(path)

    block newer:
      let path = fetched / "newer.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "PRAGMA user_version = " & $(Migrations.len + 1))
      let listing = names(fetched)
      let bytes = readFile(path)
      doAssert inspectCopy(path).problem == cpNewer, "newer"
      doAssert names(fetched) == listing and readFile(path) == bytes
      removeFile(path)

    block high_generation_copy:
      let path = fetched / "high.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "UPDATE meta SET int = 9223372036854775807 WHERE key = 'generation'")
      let r = inspectCopy(path)
      doAssert r.problem == cpDamaged,
        "a generation with no next one: " & $r.problem
      removeFile(path)

    block older_copy_is_held:
      let path = fetched / "older.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "PRAGMA user_version = 0")
      let listing = names(fetched)
      let bytes = readFile(path)
      let r = inspectCopy(path)
      doAssert r.problem == cpOlder, "older: " & r.words
      doAssert "older version" in r.words
      doAssert names(fetched) == listing and readFile(path) == bytes
      removeFile(path)

    block missingSnrFigure:
      for column in ["error_snr_count", "snr_abs_sum"]:
        let path = fetched / "before-snr.vsdb"
        copyFile(fetched / "incoming-1.vsdb", path)
        var copy = open(path, RecordsAppId, Migrations, dmReadOnly)
        let present = copy.scalar("SELECT count(*) FROM pragma_table_info('job_receiver_part') " &
          "WHERE name='" & column & "'") == 1
        copy.close()
        if present:
          tweak(path, "ALTER TABLE job_receiver_part DROP COLUMN " & column)
        let bytes = readFile(path)
        let listing = names(fetched)
        let r = inspectCopy(path)
        doAssert r.problem == cpOlder, "accepted backup without " & column
        doAssert "job_receiver_part." & column in r.words, r.words
        doAssert readFile(path) == bytes and names(fetched) == listing
        removeFile(path)

    block incomplete_copy_is_held:
      # the current version, made by an earlier build of the step: a table is missing
      let path = fetched / "incomplete.vsdb"
      copyFile(fetched / "incoming-1.vsdb", path)
      tweak(path, "DROP TABLE job_owner_file")
      let bytes = readFile(path)
      let r = inspectCopy(path)
      doAssert r.problem == cpOlder, "a copy without job_owner_file: " & $r.problem
      doAssert "without job_owner_file" in r.words, r.words
      doAssert readFile(path) == bytes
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
        doAssert r.problem == cpFailed,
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
      doAssert r.problem == cpFailed, "a link is read"
      doAssert readFile(target) == bytes
      removeFile(link)
      removeFile(target)

    block a_file_open_here_is_refused:
      var head: array[HeaderLen, byte]
      doAssertRaises IOError:
        discard readHeader(dir / "records.vsdb", head)
      let r = inspectCopy(dir / "records.vsdb")
      doAssert r.problem == cpFailed,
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
              doAssert r.problem == cpFailed,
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

  finally:
    removeDir(dir)
    removeDir(fetched)
  echo "ttravelstore: ok"

when isMainModule:
  main()
