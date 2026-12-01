## `fs.writeTextAtomic` (`core/filesystem`): the text lands whole, and a write
## or a move that fails leaves the old file as it was and no temporary file
## beside it.
##
## A full disk (a size limit in a forked child) or a failing sync raises
## `IOError` and leaves the old file's bytes.
##
## The closed-database calls (`copyClosedDb`, `placeClosedDb`, `removeClosedDb`) work
## only on `.vsdb` names (a seismic file or any other name is refused, nothing
## touched), refuse a database the store holds open, one with a `-wal` or `-journal`
## with content beside it, links and hard links; and a step that fails (read, copy,
## sync, rename) leaves the destination as it was and no temporary file or partial
## copy. A failed folder sync after the rename reports, with the new file in place.
##
## Seen to fail (closed databases): with the name check of `closedProblem` taken
## out, "other.sgy removed: not refused"; with the clean-up of `placeClosedDb` taken
## out, "sync: a temporary file was left"; with the store's check taken out,
## "open removed: not refused".
##
## Seen to fail: with the clean-up of the temporary file removed from
## `writeTextAtomic`, "a temporary file was left behind"; with the sync and the
## close unchecked again, "the failed sync was not reported", and the 2000-byte
## `fullDisk` case (a flush the limit cuts short, which the old routine renamed
## into place unreported) exited 1; with the temporary opened by name, not made
## new, `plantedLink` found the victim file overwritten.

import std/[algorithm, os, strutils]
when not defined(windows):
  import std/posix
  let rlimitFsize {.importc: "RLIMIT_FSIZE", header: "<sys/resource.h>".}: cint
import viewSEG/core/filesystem

var failNext = ""
var tmpWrites = 0 # the `foWrite` calls on a temporary file seen so far

proc syncFails(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Fails the second write-class call on the temporary: the flush that
  ## `syncChecked` starts with, after the one `writeBuffer` makes.
  {.cast(gcsafe).}:
    if op == foWrite and path.endsWith(".tmp"):
      inc tmpWrites
      if tmpWrites == 2: raise newException(OSError, "drive gone (simulated)")

proc faulty(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite and failNext.len > 0 and
        ((failNext == "write" and path.endsWith(".tmp")) or
        (failNext == "move" and not path.endsWith(".tmp"))):
      failNext = ""
      raise newException(OSError, "disk full (simulated)")

var openPath = ""
var stepFails = ""
var stepWrites = 0
var copying = false
var dstName = ""
var srcName = ""

var seenWrites: seq[string]

proc recordWrites(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite: seenWrites.add path

proc isOpen(path: string): bool {.nimcall, gcsafe, raises: [].} =
  {.cast(gcsafe).}:
    path == openPath

proc failStep(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  ## Fails one step of a place or a copy: the read of the source, the first write
  ## on the copy, its flush (the second: the source is one chunk), the rename (a
  ## write named for the destination), the folder sync (a write named for the
  ## folder).
  {.cast(gcsafe).}:
    var hit = false
    case stepFails
    of "read": hit = op == foRead and path == srcName
    of "unwritable":
      # the folder loses its write permission while the source is read
      hit = op == foRead and path == srcName
      if hit:
        {.cast(gcsafe).}:
          try: setFilePermissions(dstName.parentDir, {fpUserRead, fpUserExec})
          except OSError, IOError: discard
    of "copy", "sync":
      if op == foWrite and (if copying: path == dstName else: path.endsWith(".tmp")):
        inc stepWrites
        hit = stepWrites == (if stepFails == "copy": 1 else: 2)
    of "rename": hit = op == foWrite and path == dstName
    of "folder": hit = op == foWrite and path == dstName.parentDir
    of "stuck": hit = op == foWrite and path == dstName
    of "swap":
      # the first write on the destination fails; the removal of the partial copy is the
      # second write named for it, and just before it another file is put in its place
      # (the copy's own handle is closed by then: Windows does not let a file that is
      # open be replaced)
      if op == foWrite and path == dstName:
        inc stepWrites
        if stepWrites == 2:
          try:
            writeFile(dstName & ".swapped", "someone else's")
            moveFile(dstName & ".swapped", dstName)
          except IOError, OSError:
            discard
        hit = stepWrites == 1
    of "makeDir":
      # the destination becomes a folder with content between the check and the move
      if op == foWrite and path == dstName:
        try:
          createDir(dstName)
          writeFile(dstName / "inside", "x")
        except IOError:
          discard
    of "statDest": hit = op == foStat and path == dstName
    of "statLog": hit = op == foStat and path == dstName & "-wal"
    else: discard
    if hit: raise newException(OSError, "drive gone (simulated)")

template refusedClosed(label: string; body: untyped) =
  var said = ""
  try:
    body
  except IOError as e:
    said = e.msg
  doAssert said.len > 0, label & ": not refused"

proc leftovers(dir: string): seq[string] =
  ## The names in `dir`, sorted: a folder's own order differs between file systems.
  for kind, p in walkDir(dir):
    result.add p.extractFilename
  result.sort()

proc main*() =
  let dir = getTempDir() / ("vs-atomic-" & $getCurrentProcessId())
  createDir(dir)
  let target = dir / "log.txt"
  block whole:
    fs.writeTextAtomic(target, "hello")
    doAssert readFile(target) == "hello"
    fs.writeTextAtomic(target, "")
    doAssert readFile(target) == ""
    writeFile(target, "old")
    doAssert leftovers(dir) == @["log.txt"], $leftovers(dir)
  for failure in ["write", "move"]:
    writeFile(target, "old")
    setFsHook(faulty)
    failNext = failure
    var raised = false
    try:
      fs.writeTextAtomic(target, "new text")
    except CatchableError:
      raised = true
    setFsHook(nil)
    doAssert raised, failure & " did not raise"
    doAssert readFile(target) == "old", "the old file changed"
    doAssert leftovers(dir) == @["log.txt"], "a temporary file was left behind: " & $leftovers(dir)
  block syncFailure:
    writeFile(target, "old")
    tmpWrites = 0
    setFsHook(syncFails)
    var raised = false
    try:
      fs.writeTextAtomic(target, "new text")
    except IOError:
      raised = true
    setFsHook(nil)
    doAssert raised, "the failed sync was not reported"
    doAssert readFile(target) == "old", "the old file changed"
    doAssert leftovers(dir) == @["log.txt"], $leftovers(dir)
  when not defined(windows):
    block fullDisk:
      # writes beyond 1024 bytes fail, the signal ignored, as on a full disk. 2000
      # bytes stay in the stdio buffer: the flush fails, and the old routine renamed a
      # 1024-byte file over the target without a word. 5000 fail already at the write.
      for size in [2000, 5000]:
        writeFile(target, "old good bytes")
        let pid = fork()
        if pid == 0:
          var code = 2
          try:
            signal(SIGXFSZ, SIG_IGN)
            var rl = RLimit(rlim_cur: 1024, rlim_max: 1024)
            discard setrlimit(rlimitFsize, rl)
            try:
              fs.writeTextAtomic(target, 'x'.repeat(size))
              code = 1 # not reported
            except IOError as e:
              code = if readFile(target) != "old good bytes" or
                  leftovers(dir) != @["log.txt"]: 4
                elif not e.msg.contains("cannot write " & target & ": ") or
                  e.msg.endsWith(": "): 5
                else: 0
          except CatchableError:
            code = 3
          exitnow(cint(code))
        var status: cint
        discard waitpid(pid, status, 0)
        doAssert WIFEXITED(status) and WEXITSTATUS(status) == 0,
          $size & " bytes: the full disk was not reported (1), the old file or the folder " &
          "changed (4), or the message lacks the destination or a cause (5): " &
          $WEXITSTATUS(status)
        doAssert readFile(target) == "old good bytes"
  when not defined(windows):
    block plantedLink:
      # a link at the temporary's name is not followed and not moved into place
      let victim = dir / "victim.txt"
      writeFile(victim, "victim bytes")
      writeFile(target, "old")
      let name = target & "." & $getCurrentProcessId() & ".tmp"
      createSymlink(victim, name)
      fs.writeTextAtomic(target, "new text")
      doAssert readFile(victim) == "victim bytes", "the link's target was written"
      doAssert readFile(target) == "new text" and not symlinkExists(target)
      doAssert symlinkExists(name), "the link was removed"
      removeFile(name)
      removeFile(victim)
  block staleTemporary:
    # a regular file at the name is left alone (not truncated, not removed)
    writeFile(target, "old")
    let name = target & "." & $getCurrentProcessId() & ".tmp"
    writeFile(name, "someone else's")
    fs.writeTextAtomic(target, "new text")
    doAssert readFile(name) == "someone else's" and readFile(target) == "new text"
    removeFile(name)
  block noFreeName:
    writeFile(target, "old")
    let base = target & "." & $getCurrentProcessId()
    for n in 0 .. 9: writeFile(base & (if n == 0: "" else: "." & $n) & ".tmp", "x")
    var msg = ""
    try: fs.writeTextAtomic(target, "new text")
    except IOError as e: msg = e.msg
    doAssert msg.contains("cannot write " & target), msg
    doAssert readFile(target) == "old"
    for n in 0 .. 9: removeFile(base & (if n == 0: "" else: "." & $n) & ".tmp")
  block failureNamesDestination:
    writeFile(target, "old")
    tmpWrites = 0
    setFsHook(syncFails)
    var msg = ""
    try: fs.writeTextAtomic(target, "new text")
    except IOError as e: msg = e.msg
    setFsHook(nil)
    doAssert msg.startsWith("cannot write " & target & ": "), msg

  block closedDatabases:
    let src = dir / "a.vsdb"
    let dst = dir / "b.vsdb"
    let seis = dir / "line.sgy"
    let before = leftovers(dir)
    writeFile(seis, "seismic")
    writeFile(src, "NEW DB BYTES " & 'z'.repeat(200000))
    # happy paths
    fs.copyClosedDb(src, dst)
    doAssert readFile(dst) == readFile(src)
    refusedClosed "copy over an existing file": fs.copyClosedDb(src, dst)
    writeFile(dst, "old db")
    doAssert fs.placeClosedDb(src, dst) == poSynced
    doAssert readFile(dst) == readFile(src) and readFile(src).len > 200000
    removeFile(dst)
    doAssert fs.placeClosedDb(src, dst) == poSynced # a destination that is not there
    doAssert readFile(dst) == readFile(src)
    fs.removeClosedDb(dst)
    doAssert not fileExists(dst)
    fs.removeClosedDb(dst) # not there: no error
    # capitals, side files
    writeFile(dir / "C.VSDB", "x")
    fs.removeClosedDb(dir / "C.VSDB")
    for ext in ["-wal", "-shm", "-journal"]:
      writeFile(dst & ext, "x")
      fs.removeClosedDb(dst & ext)
      doAssert not fileExists(dst & ext)
    # other names: nothing touched, the file stays
    for name in ["other.sgy", "a.vsdbx", "vsdb", "a.vsdb.tmp", "a.vsdb-wal.bak"]:
      let p = dir / name
      writeFile(p, "plain " & name)
      refusedClosed name & " removed": fs.removeClosedDb(p)
      refusedClosed name & " copied from": fs.copyClosedDb(p, dir / "n.vsdb")
      refusedClosed name & " copied to": fs.copyClosedDb(src, p)
      refusedClosed name & " placed from": discard fs.placeClosedDb(p, dst)
      refusedClosed name & " placed over": discard fs.placeClosedDb(src, p)
      doAssert readFile(p) == "plain " & name, "a file of another name changed"
      removeFile(p)
    # a side file is no copy source or destination
    writeFile(dst & "-wal", "")
    refusedClosed "wal copied": fs.copyClosedDb(dst & "-wal", dir / "n.vsdb")
    refusedClosed "wal placed": discard fs.placeClosedDb(src, dst & "-wal")
    removeFile(dst & "-wal")
    doAssert not fileExists(dir / "n.vsdb") and not fileExists(dst)
    # a seismic file under a database name through a link or a second name
    when not defined(windows):
      createSymlink(seis, dir / "link.vsdb")
      refusedClosed "link removed": fs.removeClosedDb(dir / "link.vsdb")
      refusedClosed "link copied": fs.copyClosedDb(dir / "link.vsdb", dst)
      refusedClosed "link placed over": discard fs.placeClosedDb(src, dir / "link.vsdb")
      removeFile(dir / "link.vsdb")
      createHardlink(seis, dir / "hard.vsdb")
      refusedClosed "hard link removed": fs.removeClosedDb(dir / "hard.vsdb")
      refusedClosed "hard link placed over": discard fs.placeClosedDb(src, dir / "hard.vsdb")
      removeFile(dir / "hard.vsdb")
    createDir(dir / "folder.vsdb")
    refusedClosed "folder removed": fs.removeClosedDb(dir / "folder.vsdb")
    removeDir(dir / "folder.vsdb")
    doAssert readFile(seis) == "seismic" and not fileExists(dst)
    # open: by the store's check (the main file, and a side file's name)
    writeFile(dst, "old open db")
    openPath = dst
    setStoreCheck(isOpen)
    refusedClosed "open removed": fs.removeClosedDb(dst)
    refusedClosed "open placed over": discard fs.placeClosedDb(src, dst)
    refusedClosed "open copied from": fs.copyClosedDb(dst, dir / "n.vsdb")
    openPath = src
    refusedClosed "open placed from": discard fs.placeClosedDb(src, dst)
    refusedClosed "open copied over": fs.copyClosedDb(dst, src)
    setStoreCheck(nil)
    doAssert readFile(dst) == "old open db" and not fileExists(dir / "n.vsdb")
    # not closed cleanly: a log with content beside the main file
    for ext in ["-wal", "-journal"]:
      writeFile(src & ext, "unmerged")
      refusedClosed ext & " beside the source": fs.copyClosedDb(src, dir / "n.vsdb")
      refusedClosed ext & " beside the source": discard fs.placeClosedDb(src, dst)
      removeFile(src & ext)
      writeFile(dst & ext, "unmerged")
      refusedClosed ext & " beside the destination": discard fs.placeClosedDb(src, dst)
      fs.removeClosedDb(dst & ext) # the side file alone may go
      doAssert not fileExists(dst & ext)
    writeFile(src & "-wal", "") # an empty log is not unfinished work
    doAssert fs.placeClosedDb(src, dst) == poSynced
    doAssert readFile(dst) == readFile(src)
    removeFile(src & "-wal")
    # a step that fails: the destination is as it was, nothing is left behind
    writeFile(src, "small db bytes")
    dstName = dst
    srcName = src
    copying = false
    for step in ["read", "copy", "sync", "rename"]:
      writeFile(dst, "old db")
      let had = leftovers(dir)
      stepFails = step
      stepWrites = 0
      setFsHook(failStep)
      var raised = false
      try:
        discard fs.placeClosedDb(src, dst)
      except IOError, OSError:
        raised = true
      setFsHook(nil)
      doAssert raised, step & " did not raise"
      doAssert readFile(dst) == "old db", step & ": the old database changed"
      doAssert leftovers(dir) == had, step & ": a temporary file was left: " & $leftovers(dir)
    # a copy that fails leaves no partial file
    removeFile(dst)
    copying = true
    let had2 = leftovers(dir)
    for step in ["read", "copy", "sync"]:
      stepFails = step
      stepWrites = 0
      setFsHook(failStep)
      var raised = false
      try:
        fs.copyClosedDb(src, dst)
      except IOError, OSError:
        raised = true
      setFsHook(nil)
      doAssert raised, step & " did not raise (copy)"
      doAssert leftovers(dir) == had2,
        step & ": a partial copy was left: " & $leftovers(dir)
    # a source that is not there: nothing made
    refusedClosed "absent source": fs.copyClosedDb(dir / "none.vsdb", dst)
    refusedClosed "absent source placed": discard fs.placeClosedDb(dir / "none.vsdb", dst)
    doAssert not fileExists(dst)
    # the folder sync after the rename fails: no error, the new file is in place
    writeFile(dst, "old db")
    stepFails = "folder"
    copying = false
    setFsHook(failStep)
    let placedOutcome = fs.placeClosedDb(src, dst)
    setFsHook(nil)
    doAssert placedOutcome == poNotSynced, "the folder sync failure was not reported"
    doAssert readFile(dst) == readFile(src), "the new file is in place"
    doAssert not fileExists(dst & "." & $getCurrentProcessId() & ".tmp")
    removeFile(dst)
    # set aside: renamed in its folder, never over a file
    writeFile(src, "small db bytes")
    doAssert fs.setAsideClosedDb(src, dir / "aside.vsdb") == poSynced
    doAssert not fileExists(src) and readFile(dir / "aside.vsdb") == "small db bytes"
    writeFile(src, "other bytes")
    refusedClosed "aside over a file": discard fs.setAsideClosedDb(src, dir / "aside.vsdb")
    doAssert readFile(src) == "other bytes" and readFile(dir / "aside.vsdb") == "small db bytes"
    refusedClosed "aside a seismic name": discard fs.setAsideClosedDb(seis, dir / "n.vsdb")
    refusedClosed "aside to a seismic name": discard fs.setAsideClosedDb(src, dir / "n.sgy")
    createDir(dir / "sub")
    refusedClosed "aside to another folder":
      discard fs.setAsideClosedDb(src, dir / "sub" / "n.vsdb")
    openPath = src
    setStoreCheck(isOpen)
    refusedClosed "aside of an open one": discard fs.setAsideClosedDb(src, dir / "n.vsdb")
    setStoreCheck(nil)
    writeFile(src & "-wal", "unmerged")
    refusedClosed "aside with a log": discard fs.setAsideClosedDb(src, dir / "n.vsdb")
    removeFile(src & "-wal")
    doAssert readFile(src) == "other bytes" and not fileExists(dir / "n.vsdb")
    writeFile(src & "-wal", "wal bytes")
    writeFile(src & "-shm", "shm bytes")
    let sided = dir / "sided.vsdb"
    doAssert fs.setAsideClosedDb(src, sided, moveSides = true) == poSynced
    doAssert not fileExists(src) and not fileExists(src & "-wal") and not fileExists(src & "-shm")
    doAssert readFile(sided) == "other bytes" and readFile(sided & "-wal") == "wal bytes" and
      readFile(sided & "-shm") == "shm bytes"
    removeFile(sided)
    removeFile(sided & "-wal")
    removeFile(sided & "-shm")
    writeFile(src, "other bytes")
    # the rename fails (write named for the aside name): the source stays
    stepFails = "rename"
    dstName = dir / "n.vsdb"
    setFsHook(failStep)
    var asideRaised = false
    try:
      discard fs.setAsideClosedDb(src, dir / "n.vsdb")
    except OSError, IOError:
      asideRaised = true
    setFsHook(nil)
    doAssert asideRaised and readFile(src) == "other bytes" and not fileExists(dir / "n.vsdb"),
      "a failed set-aside moved or lost the file"
    # the folder sync fails after the move: in place, not synced, no error
    stepFails = "folder"
    dstName = dir / "n2.vsdb"
    setFsHook(failStep)
    let asideOutcome = fs.setAsideClosedDb(src, dstName)
    setFsHook(nil)
    doAssert asideOutcome == poNotSynced, "the failed folder sync of a set-aside was not reported"
    doAssert not fileExists(src) and readFile(dstName) == "other bytes"
    removeFile(dstName)
    writeFile(src, "other bytes")
    # the aside name becomes a folder after the check: nothing replaced, the source stays
    stepFails = "makeDir"
    dstName = dir / "n3.vsdb"
    setFsHook(failStep)
    var raceMsg = ""
    try:
      discard fs.setAsideClosedDb(src, dstName)
    except IOError as e:
      raceMsg = e.msg
    setFsHook(nil)
    doAssert raceMsg.contains("exists already") and readFile(src) == "other bytes" and
      readFile(dstName / "inside") == "x",
      "a set-aside replaced what appeared at its name: " & raceMsg
    removeDir(dstName)
    removeFile(src)
    removeFile(dir / "aside.vsdb")
    removeDir(dir / "sub")

    # the main name in capitals is a main name
    writeFile(src, "NEW DB BYTES " & 'z'.repeat(2000))
    writeFile(dir / "X.VSDB", "old")
    doAssert fs.placeClosedDb(src, dir / "X.VSDB") == poSynced
    doAssert readFile(dir / "X.VSDB") == readFile(src)
    fs.copyClosedDb(dir / "X.VSDB", dir / "x2.vsdb")
    doAssert readFile(dir / "x2.vsdb") == readFile(src)
    fs.removeClosedDb(dir / "x2.vsdb")
    fs.removeClosedDb(dir / "X.VSDB")
    # a copy is refused for a log with content beside the destination
    writeFile(dst & "-wal", "unmerged")
    refusedClosed "wal beside the copy's destination": fs.copyClosedDb(src, dst)
    doAssert not fileExists(dst), "a copy was made beside a log"
    removeFile(dst & "-wal")
    # a pipe under a database name is no plain file: refused, never opened
    when not defined(windows):
      let pipe = dir / "pipe.vsdb"
      doAssert mkfifo(cstring(pipe), Mode(0o600)) == 0
      refusedClosed "pipe removed": fs.removeClosedDb(pipe)
      refusedClosed "pipe copied from": fs.copyClosedDb(pipe, dst)
      refusedClosed "pipe placed from": discard fs.placeClosedDb(pipe, dst)
      refusedClosed "pipe placed over": discard fs.placeClosedDb(src, pipe)
      refusedClosed "pipe set aside": discard fs.setAsideClosedDb(pipe, dir / "n4.vsdb")
      removeFile(pipe)
      doAssert mkfifo(cstring(src & "-wal"), Mode(0o600)) == 0
      refusedClosed "pipe as a log": fs.copyClosedDb(src, dst)
      removeFile(src & "-wal")
      doAssert not fileExists(dst)
    # a name the system cannot look at is no absent name: refused
    for step in ["statDest", "statLog"]:
      stepFails = step
      dstName = dst
      setFsHook(failStep)
      var said = ""
      try:
        discard fs.placeClosedDb(src, dst)
      except IOError as e:
        said = e.msg
      setFsHook(nil)
      doAssert said.contains("cannot look at"), step & ": placed: " & said
      doAssert not fileExists(dst)
    when not defined(windows):
      if geteuid() != 0:
        # a folder that cannot be searched: the real error, not "not found"
        createDir(dir / "locked")
        writeFile(dir / "locked" / "k.vsdb", "x")
        setFilePermissions(dir / "locked", {})
        var said = ""
        try:
          fs.removeClosedDb(dir / "locked" / "k.vsdb")
        except IOError as e:
          said = e.msg
        finally:
          setFilePermissions(dir / "locked", {fpUserExec, fpUserRead, fpUserWrite})
        doAssert said.contains("cannot look at"), "an unreadable name was taken for absent: " & said
        removeDir(dir / "locked")
      # a folder that is a file in the way is "not found", not a refusal
      var said = ""
      try:
        fs.copyClosedDb(src, seis / "x.vsdb")
      except IOError as e:
        said = e.msg
      doAssert said.len > 0 and not said.contains("cannot look at"), said
    # the move itself fails (the destination became a folder with content): IOError
    removeFile(dst)
    stepFails = "makeDir"
    dstName = dst
    let hadBefore = leftovers(dir)
    setFsHook(failStep)
    var moveMsg = ""
    try:
      discard fs.placeClosedDb(src, dst)
    except IOError as e:
      moveMsg = e.msg
    setFsHook(nil)
    doAssert moveMsg.startsWith("cannot place " & dst & ": "), moveMsg
    doAssert readFile(dst / "inside") == "x" and
      leftovers(dir) == sorted(hadBefore & @[dst.extractFilename]), $leftovers(dir)
    removeDir(dst)
    # no free name for the temporary file: "cannot place"
    let tmpBase = dst & "." & $getCurrentProcessId()
    for n in 0 .. 9: writeFile(tmpBase & (if n == 0: "" else: "." & $n) & ".tmp", "x")
    var tmpMsg = ""
    try:
      discard fs.placeClosedDb(src, dst)
    except IOError as e:
      tmpMsg = e.msg
    doAssert tmpMsg.startsWith("cannot place " & dst), tmpMsg
    for n in 0 .. 9: removeFile(tmpBase & (if n == 0: "" else: "." & $n) & ".tmp")
    # a partial copy that cannot be unlinked (no write permission in its folder) is named
    when not defined(windows):
      if geteuid() != 0:
        stepFails = "unwritable"
        dstName = dst
        setFsHook(failStep)
        var unlinkMsg = ""
        try:
          fs.copyClosedDb(src, dst)
        except IOError as e:
          unlinkMsg = e.msg
        finally:
          setFsHook(nil)
          setFilePermissions(dir, {fpUserRead, fpUserWrite, fpUserExec})
        doAssert unlinkMsg.endsWith("a partial copy may remain at " & dst), unlinkMsg
        removeFile(dst)
    # a copy that fails is removed only while the name is still its own file
    stepFails = "swap"
    stepWrites = 0
    dstName = dst
    copying = true
    setFsHook(failStep)
    var swapMsg = ""
    try:
      fs.copyClosedDb(src, dst)
    except IOError as e:
      swapMsg = e.msg
    setFsHook(nil)
    doAssert swapMsg.len > 0 and not swapMsg.contains("may remain"), swapMsg
    doAssert fileExists(dst) and readFile(dst) == "someone else's",
      "another file at the name was removed with the partial copy"
    removeFile(dst)
    # and a partial copy that cannot be removed is named
    stepFails = "stuck"
    setFsHook(failStep)
    var stuckMsg = ""
    try:
      fs.copyClosedDb(src, dst)
    except IOError as e:
      stuckMsg = e.msg
    setFsHook(nil)
    doAssert stuckMsg.endsWith("a partial copy may remain at " & dst), stuckMsg
    removeFile(dst)
    # a name with no folder part syncs the current folder, "." for the hook
    let here = getCurrentDir()
    setCurrentDir(dir)
    try:
      writeFile("rel.vsdb", "NEW")
      setFsHook(recordWrites)
      seenWrites.setLen(0)
      doAssert fs.placeClosedDb("rel.vsdb", "rel2.vsdb") == poSynced
      doAssert "." in seenWrites, "the folder sync of a bare name skipped the hook: " & $seenWrites
      seenWrites.setLen(0)
      doAssert fs.setAsideClosedDb("rel2.vsdb", "rel3.vsdb") == poSynced
      setFsHook(nil)
      doAssert "." in seenWrites, "the set-aside's folder sync skipped the hook: " & $seenWrites
    finally:
      setFsHook(nil)
      setCurrentDir(here)
    removeFile(dir / "rel.vsdb")
    removeFile(dir / "rel3.vsdb")
    removeFile(src)
    removeFile(seis)
  removeDir(dir)
  echo "tfilesystematomic: ok"

when isMainModule:
  main()
