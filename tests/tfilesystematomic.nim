## `fs.writeTextAtomic` (`core/filesystem`): the text lands whole, and a write
## or a move that fails leaves the old file as it was and no temporary file
## beside it.
##
## A full disk (a size limit in a forked child) or a failing sync raises
## `IOError` and leaves the old file's bytes.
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
  removeDir(dir)
  echo "tfilesystematomic: ok"

when isMainModule:
  main()
