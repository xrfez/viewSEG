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

import std/[os, strutils]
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
    of "read": hit = op == foRead
    of "copy", "sync":
      if op == foWrite and (if copying: path == dstName else: path.endsWith(".tmp")):
        inc stepWrites
        hit = stepWrites == (if stepFails == "copy": 1 else: 2)
    of "rename": hit = op == foWrite and path == dstName
    of "folder": hit = op == foWrite and path == dstName.parentDir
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
  for kind, p in walkDir(dir):
    result.add p.extractFilename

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
    fs.placeClosedDb(src, dst)
    doAssert readFile(dst) == readFile(src) and readFile(src).len > 200000
    removeFile(dst)
    fs.placeClosedDb(src, dst) # a destination that is not there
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
      refusedClosed name & " placed from": fs.placeClosedDb(p, dst)
      refusedClosed name & " placed over": fs.placeClosedDb(src, p)
      doAssert readFile(p) == "plain " & name, "a file of another name changed"
      removeFile(p)
    # a side file is no copy source or destination
    writeFile(dst & "-wal", "")
    refusedClosed "wal copied": fs.copyClosedDb(dst & "-wal", dir / "n.vsdb")
    refusedClosed "wal placed": fs.placeClosedDb(src, dst & "-wal")
    removeFile(dst & "-wal")
    doAssert not fileExists(dir / "n.vsdb") and not fileExists(dst)
    # a seismic file under a database name through a link or a second name
    when not defined(windows):
      createSymlink(seis, dir / "link.vsdb")
      refusedClosed "link removed": fs.removeClosedDb(dir / "link.vsdb")
      refusedClosed "link copied": fs.copyClosedDb(dir / "link.vsdb", dst)
      refusedClosed "link placed over": fs.placeClosedDb(src, dir / "link.vsdb")
      removeFile(dir / "link.vsdb")
      createHardlink(seis, dir / "hard.vsdb")
      refusedClosed "hard link removed": fs.removeClosedDb(dir / "hard.vsdb")
      refusedClosed "hard link placed over": fs.placeClosedDb(src, dir / "hard.vsdb")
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
    refusedClosed "open placed over": fs.placeClosedDb(src, dst)
    refusedClosed "open copied from": fs.copyClosedDb(dst, dir / "n.vsdb")
    openPath = src
    refusedClosed "open placed from": fs.placeClosedDb(src, dst)
    refusedClosed "open copied over": fs.copyClosedDb(dst, src)
    setStoreCheck(nil)
    doAssert readFile(dst) == "old open db" and not fileExists(dir / "n.vsdb")
    # not closed cleanly: a log with content beside the main file
    for ext in ["-wal", "-journal"]:
      writeFile(src & ext, "unmerged")
      refusedClosed ext & " beside the source": fs.copyClosedDb(src, dir / "n.vsdb")
      refusedClosed ext & " beside the source": fs.placeClosedDb(src, dst)
      removeFile(src & ext)
      writeFile(dst & ext, "unmerged")
      refusedClosed ext & " beside the destination": fs.placeClosedDb(src, dst)
      fs.removeClosedDb(dst & ext) # the side file alone may go
      doAssert not fileExists(dst & ext)
    writeFile(src & "-wal", "") # an empty log is not unfinished work
    fs.placeClosedDb(src, dst)
    doAssert readFile(dst) == readFile(src)
    removeFile(src & "-wal")
    # a step that fails: the destination is as it was, nothing is left behind
    writeFile(src, "small db bytes")
    dstName = dst
    copying = false
    for step in ["read", "copy", "sync", "rename"]:
      writeFile(dst, "old db")
      let had = leftovers(dir)
      stepFails = step
      stepWrites = 0
      setFsHook(failStep)
      var raised = false
      try:
        fs.placeClosedDb(src, dst)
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
    refusedClosed "absent source placed": fs.placeClosedDb(dir / "none.vsdb", dst)
    doAssert not fileExists(dst)
    # the folder sync after the rename fails: reported, the new file is in place
    writeFile(dst, "old db")
    stepFails = "folder"
    copying = false
    setFsHook(failStep)
    var raised = false
    try:
      fs.placeClosedDb(src, dst)
    except IOError:
      raised = true
    setFsHook(nil)
    doAssert raised, "the folder sync failure was not reported"
    doAssert readFile(dst) == readFile(src), "the new file is in place"
    doAssert not fileExists(dst & "." & $getCurrentProcessId() & ".tmp")
    removeFile(dst)
    # set aside: renamed in its folder, never over a file
    writeFile(src, "small db bytes")
    fs.setAsideClosedDb(src, dir / "aside.vsdb")
    doAssert not fileExists(src) and readFile(dir / "aside.vsdb") == "small db bytes"
    writeFile(src, "other bytes")
    refusedClosed "aside over a file": fs.setAsideClosedDb(src, dir / "aside.vsdb")
    doAssert readFile(src) == "other bytes" and readFile(dir / "aside.vsdb") == "small db bytes"
    refusedClosed "aside a seismic name": fs.setAsideClosedDb(seis, dir / "n.vsdb")
    refusedClosed "aside to a seismic name": fs.setAsideClosedDb(src, dir / "n.sgy")
    createDir(dir / "sub")
    refusedClosed "aside to another folder": fs.setAsideClosedDb(src, dir / "sub" / "n.vsdb")
    openPath = src
    setStoreCheck(isOpen)
    refusedClosed "aside of an open one": fs.setAsideClosedDb(src, dir / "n.vsdb")
    setStoreCheck(nil)
    writeFile(src & "-wal", "unmerged")
    refusedClosed "aside with a log": fs.setAsideClosedDb(src, dir / "n.vsdb")
    removeFile(src & "-wal")
    doAssert readFile(src) == "other bytes" and not fileExists(dir / "n.vsdb")
    # the rename fails (write named for the aside name): the source stays
    stepFails = "rename"
    dstName = dir / "n.vsdb"
    setFsHook(failStep)
    var asideRaised = false
    try:
      fs.setAsideClosedDb(src, dir / "n.vsdb")
    except OSError, IOError:
      asideRaised = true
    setFsHook(nil)
    doAssert asideRaised and readFile(src) == "other bytes" and not fileExists(dir / "n.vsdb"),
      "a failed set-aside moved or lost the file"
    removeFile(src)
    removeFile(dir / "aside.vsdb")
    removeDir(dir / "sub")
    removeFile(seis)
  removeDir(dir)
  echo "tfilesystematomic: ok"

when isMainModule:
  main()
