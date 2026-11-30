## The file system keeps away from the program's database files: while a database
## is open, no call of `fs` opens, reads, copies, moves, removes, locks or writes
## the database's main file or its `-wal`, `-shm` or `-journal` file (closing any
## descriptor of such a file would drop the locks SQLite holds on it), each refusing
## with an `IOError` that says why; the same by file identity, so a link to the main
## file under another name is refused too, and only while the database is open; a
## name in capital letters is refused as well. A folder listing and the folder's
## watch leave these names out, the quick identity and a file's open refuse them,
## and afterwards the database's lock is still held (checked from a child process,
## as POSIX tells only another process).
##
## The calls made for closed databases (`copyClosedDb`, `placeClosedDb`, `removeClosedDb`)
## refuse the open database too, as a source, a destination and a removal (its
## `-wal` beside it as well), leave it and its lock as they were, and work on a
## closed one.
##
## Seen to fail (closed databases): with the store's check left out of `closedProblem`,
## "open: placed over".
##
## Seen to fail: with `refuse` taken out of `fs.open`, "names open: not refused"; with the
## store not setting the file system's check, "link open: not refused"; with `hasDbName`
## comparing case-sensitively, "capitals open: not refused"; with the listing not
## skipping these names, "listing: .../x.vsdb"; with the sniff of the watch not
## catching the refusal, the watch thread died on the link ("alias.dat is a viewSEG
## database file").

import std/[os, strutils, times]
import viewSEG/core/store/db
import viewSEG/core/[filejobs, filelist, filesystem, identity, inbox, recordingprobe, state,
  threads, watch]
import parseSEG
import viewSEG/core/references
import utils/[fixtures, waiting]
when defined(posix):
  from std/posix import nil

const
  AppId = 0x56534547'i32
  Steps = ["CREATE TABLE t(id INTEGER PRIMARY KEY, n INTEGER NOT NULL) STRICT;"]
  Words = "is a viewSEG database file: it is read only through the database"

proc tempFolder(name: string): string =
  result = getTempDir() / ("tfsguard-" & name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

when defined(posix):
  proc lockedHere(path: string; start = 0x4000_0000; len = 512): bool =
    ## Whether this process holds a lock on the bytes `start` ..< `start + len` of `path` (by
    ## default the lock bytes of a database's main file; the shared memory file's are at 128).
    let pid = posix.fork()
    if pid == 0:
      let fd = posix.open(path.cstring, posix.O_RDWR)
      var fl = posix.Tflock(l_type: cshort(posix.F_WRLCK), l_whence: cshort(posix.SEEK_SET),
        l_start: posix.Off(start), l_len: posix.Off(len))
      let rc = posix.fcntl(fd, posix.F_GETLK, addr fl)
      posix.exitnow(if rc == 0 and fl.l_type != cshort(posix.F_UNLCK): 0 else: 1)
    var status: cint = 0
    doAssert posix.waitpid(pid, status, 0) == pid
    result = posix.WIFEXITED(status) and posix.WEXITSTATUS(status) == 0

template refusedOpen(label: string; body: untyped) =
  ## `body` raises the refusal of a database that is open.
  var said = ""
  try:
    body
  except IOError as e:
    said = e.msg
  doAssert " is open" in said, label & ": not refused (" & said & ")"

template refused(label: string; body: untyped) =
  ## `body` raises the database refusal.
  var said = ""
  try:
    body
  except IOError as e:
    said = e.msg
  doAssert Words in said, label & ": not refused (" & said & ")"

proc refusedEverywhere(label, path, other: string) =
  ## Every call of `fs` that would open a descriptor on `path` refuses it.
  var f: File
  refused label & " open": discard fs.open(f, path)
  refused label & " open for writing": discard fs.open(f, path, fmReadWrite)
  refused label & " readFile": discard fs.readFile(path)
  refused label & " copy from": fs.copyFile(path, other)
  refused label & " copy to": fs.copyFile(other, path)
  refused label & " move from": fs.moveFile(path, other)
  refused label & " move to": fs.moveFile(other, path)
  refused label & " remove": fs.removeFile(path)
  refused label & " atomic write": fs.writeTextAtomic(path, "x")
  refused label & " exclusive": discard fs.createExclusive(path)
  refused label & " move no replace from": discard fs.moveNoReplace(path, other & ".n")
  refused label & " move no replace to": discard fs.moveNoReplace(other, path)
  refused label & " guard": fs.refuseDbFile(path)
  doAssert not fs.tryRemoveFile(path), label & ": tryRemoveFile removed it"
  var lock = fs.lockFile(path, initDuration(milliseconds = 10))
  doAssert not lock.locked and Words in lock.failure, label & ": locked: " & lock.failure
  fs.unlock(lock)
  doAssert not fileExists(other & ".n"), label & ": a move went through"

proc main*() =
  let dir = tempFolder("main")
  markWorkerThread()
  try:
    let main = dir / "x.vsdb"
    let other = dir / "plain.txt"
    writeFile(other, "plain")
    var d = open(main, AppId, Steps)
    d.exec "INSERT INTO t(id, n) VALUES (1, 1)"
    doAssert fileExists(main & "-wal"), "the write-ahead log was not made"
    doAssert fileExists(main & "-shm"), "the shared memory file was not made"
    writeFile(dir / "plain.txt-journal", "")
    let before = getFileInfo(main)

    block names:
      for ext in ["", "-wal", "-shm", "-journal"]:
        refusedEverywhere("names " & ext, main & ext, other)
      # a name that is no file at all, and capitals
      refusedEverywhere("absent", dir / "absent.vsdb", other)
      refusedEverywhere("capitals", dir / "Y.VSDB", other)
      refusedEverywhere("capital side", dir / "Y.Vsdb-WAL", other)
      doAssert fs.readFile(other) == "plain", "a plain file is read as before"
      var f: File
      doAssert fs.open(f, other)
      f.close()
      fs.copyFile(other, dir / "copy.txt")
      doAssert hasDbName("a/B.VsDb-Shm") and not hasDbName("a.vsdbx") and not hasDbName("vsdb")


    block closedCalls:
      var spare = open(dir / "spare.vsdb", AppId, Steps)
      spare.close()
      let before = readFile(dir / "spare.vsdb")
      refusedOpen "closed copy from open": fs.copyClosedDb(main, dir / "c1.vsdb")
      refusedOpen "closed copy over open": fs.copyClosedDb(dir / "spare.vsdb", main)
      refusedOpen "closed place from open": discard fs.placeClosedDb(main, dir / "c1.vsdb")
      refusedOpen "closed place over open": discard fs.placeClosedDb(dir / "spare.vsdb", main)
      refusedOpen "closed remove open": fs.removeClosedDb(main)
      for ext in ["-wal", "-shm", "-journal"]:
        refusedOpen "closed remove open " & ext: fs.removeClosedDb(main & ext)
      refusedOpen "closed set aside open": discard fs.setAsideClosedDb(main, dir / "c1.vsdb")
      doAssert not fileExists(dir / "c1.vsdb"), "a refused call made a file"
      doAssert fileExists(main) and fileExists(main & "-wal")
      when defined(posix):
        doAssert lockedHere(main), "the open database lost its lock"
      # a closed database: copied, placed, removed
      fs.copyClosedDb(dir / "spare.vsdb", dir / "c2.vsdb")
      doAssert fs.placeClosedDb(dir / "spare.vsdb", dir / "c3.vsdb") == poSynced
      doAssert readFile(dir / "c2.vsdb") == before and readFile(dir / "c3.vsdb") == before
      fs.removeClosedDb(dir / "c2.vsdb")
      doAssert fs.setAsideClosedDb(dir / "c3.vsdb", dir / "c4.vsdb") == poSynced
      doAssert not fileExists(dir / "c3.vsdb") and readFile(dir / "c4.vsdb") == before
      fs.removeClosedDb(dir / "c4.vsdb")
      doAssert not fileExists(dir / "c2.vsdb") and not fileExists(dir / "c4.vsdb")
      # and what the store has open still reads through the database
      d.exec "INSERT INTO t(id, n) VALUES (2, 2)"

    when defined(posix):
      block link:
        # another name for the open database is refused by its file identity
        let alias = dir / "alias.dat"
        createSymlink(main, alias)
        refusedEverywhere("link", alias, other)
        let hard = dir / "hard.dat"
        createHardlink(main, hard)
        refusedEverywhere("hard link", hard, other)
        # the side files too: opening and closing any descriptor of the shared memory
        # file drops SQLite's locks on it
        let shmLink = dir / "shmlink.dat"
        createSymlink(main & "-shm", shmLink)
        refusedEverywhere("link to -shm", shmLink, other)
        let walHard = dir / "walhard.dat"
        createHardlink(main & "-wal", walHard)
        refusedEverywhere("hard link to -wal", walHard, other)
        let shmHard = dir / "shmhard.dat"
        createHardlink(main & "-shm", shmHard)
        refusedEverywhere("hard link to -shm", shmHard, other)
        # a link to a database that is not open leads to a database name
        var closed = open(dir / "closed.vsdb", AppId, Steps)
        closed.close()
        let closedLink = dir / "closedlink.dat"
        createSymlink(dir / "closed.vsdb", closedLink)
        refusedEverywhere("link to a closed database", closedLink, other)

    when defined(posix):
      block opened_through_a_link:
        # SQLite keeps the side files beside the link's target: a hard link to the real
        # -shm under another name is refused, and its lock stays
        createDir(dir / "real")
        let real = dir / "real" / "y.vsdb"
        let viaLink = dir / "ylink.vsdb"
        var d2 = open(real, AppId, Steps) # made at the real place
        d2.close()
        createSymlink(real, viaLink)
        var linked = open(viaLink, AppId, Steps)
        linked.exec "INSERT INTO t(id, n) VALUES (1, 1)"
        doAssert fileExists(real & "-shm"), "the shared memory file is not beside the target"
        let shmHard = dir / "ylinkshm.dat"
        createHardlink(real & "-shm", shmHard)
        refusedEverywhere("hard link to the target's -shm", shmHard, other)
        doAssert lockedHere(real & "-shm", 128, 1), "the lock was lost through a link"
        linked.close()

    block listing:
      var capped = false
      let names = listedNames(@[dir], capped = capped)
      for n in names:
        doAssert not hasDbName(n), "listing: " & n
      doAssert (dir / "plain.txt") in names, "listing: a plain file is missing"
      let tree = listedNames(@[dir], recursive = true, capped = capped)
      for n in tree:
        doAssert not hasDbName(n), "listing: tree " & n
      doAssert (dir / "plain.txt") in tree

    block watch:
      let fx = newFixtures()
      copyFile(fx.surveySegy, dir / "seis.sgy")
      fx.remove()
      var st = initAppState()
      let box = initInbox()
      var w = newFolderWatch(box.poster, initDuration(milliseconds = 10))
      w.watch(1, @[dir], @[])
      var seen: seq[string] = @[]
      doAssert waitUntil((block:
        var got: seq[Msg] = @[]
        box.drainInto(got)
        for m in got:
          for f in m.watched: seen.add f.path
        (dir / "seis.sgy") in seen)), "watch: a seismic file was not seen"
      sleep 100 # a few looks more
      var got: seq[Msg] = @[]
      box.drainInto(got)
      for m in got:
        for f in m.watched: seen.add f.path
      for p in seen:
        doAssert not hasDbName(p), "watch: " & p
      w.stop()
      st.shutdown()
      markWorkerThread()

    block identity_and_open:
      var modified: Time
      refused "quick identity": discard quickIdentity(main, modified)
      refused "full hash": discard fullHash(main & "-wal")
      refused "open job": discard openSession(main)
      refused "open job side": discard openSession(main & "-shm")
      doAssert kindOfFile(main, VendorRegistry()).outcome == poNone,
        "the kind of a database file is none"
      refused "reference": discard readReferenceFile(main)

    when defined(posix):
      doAssert lockedHere(main), "the lock was lost to a refused call"
      doAssert lockedHere(main & "-shm", 128, 1), "the shared memory lock was lost to a refused call"
    doAssert getFileInfo(main).size == before.size, "the main file changed"

    d.close()
    when defined(posix):
      # no database open on the file now: a hard link has no database name, and is no
      # open database's file; a link to the name is still refused by what it leads to
      var f: File
      doAssert fs.open(f, dir / "hard.dat"), "hard link: still refused after the close"
      f.close()
      refused "link after the close": discard fs.open(f, dir / "alias.dat")
  finally:
    removeDir(dir)
  echo "tfsguard: ok"

when isMainModule:
  main()
