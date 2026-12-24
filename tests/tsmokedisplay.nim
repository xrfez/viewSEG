## No X server of `tools/` or `tests/` starts without a display number of its
## own: Xvfb would take the lowest it believes free, and where /tmp/.X11-unix
## is shared with a host that can be the desktop's, whose socket it replaces.
## `tools/smoke`'s choice is run against a script that stands in for Xvfb and
## a folder that stands in for /tmp: no X server starts here. The test
## runner's own choice (`utils/xdisplay`) is asked about the same entries.
##
## Seen to fail: with `smoke`'s start as `-displayfd` with no number,
## `everyStartNamesItsDisplay` names its line. With `taken` left out, or its
## lock file or its socket folder alone, `takenDisplaysAreSkipped` fails; with
## `fileExists` in place of `lstat` it fails on the socket. With one try only,
## `aServerThatDoesNotStartIsPassedOver` fails; with the first line taken as
## the answer, `startsOnTheNumberItNames` fails. With the runner's `taken`
## asking `fileExists` and `symlinkExists`, `theRunnerSeesEveryEntry` fails on
## the socket; with its lock file or its socket folder left out, on that one.
## With `stopXvfb` waiting 5 ms, `aStoppedServerTidiesUp` fails.
## With the fake X11 sockets under a 90-byte TMPDIR, `takenDisplaysAreSkipped`
## failed with "socket path too long".
##
## Not on Windows: there is no X server, and `tools/smoke` is POSIX code.

import std/[net, os, osproc, strutils, tempfiles]
import ../tools/smoke
import utils/[fixtures, xdisplay]

const
  FakeXvfb = """#!/bin/sh
here=$(dirname "$0")
echo "$*" >> "$here/calls"
case "$1" in :*) ;; *) echo "no display named"; exit 1 ;; esac
n=${1#:}
if [ -e "$here/refuse$n" ]; then echo "(EE) cannot listen on $n"; exit 1; fi
echo "a warning first"
echo "$n"
exec sleep 30
"""
    ## records its arguments, and answers as Xvfb does on `-displayfd 1`

const SlowXvfb = """#!/bin/sh
here=$(dirname "$0")
n=${1#:}
touch "$here/left$n"
trap 'sleep 0.5; rm "$here/left$n"; exit 0' TERM
echo "$n"
i=0
while [ $i -lt 200 ]; do sleep 0.05; i=$((i+1)); done
"""
  ## as Xvfb, but slow to leave: it removes its file half a second after
  ## being asked to, as a server removes its socket and lock file

const Root = currentSourcePath().parentDir.parentDir

proc unnumbered(source: string): seq[int] =
  ## The lines of `source` that start an X server without naming its display:
  ## a `-displayfd` argument with no `":" & $n` just before it, or the program
  ## named in a file that has no `-displayfd` at all (line 0). Asking whether the
  ## program is installed (`findExe("Xvfb").len`) starts nothing.
  result = @[]
  var at = source.find("\"-displayfd\"")
  if at < 0 and "\"Xvfb\"" in source.replace("findExe(\"Xvfb\").len"):
    result.add 0
  while at >= 0:
    if "\":\" & $" notin source[max(0, at - 40) ..< at]:
      result.add source[0 ..< at].count('\n') + 1
    at = source.find("\"-displayfd\"", at + 1)

proc theScanSeesAnUnnumberedStart() =
  doAssert unnumbered("""start("Xvfb", ["-displayfd", "1"])""") == @[1],
    "not seen: -displayfd with no display"
  doAssert unnumbered("""start("Xvfb", ["-screen", "0"])""") == @[0],
    "not seen: Xvfb with neither"
  doAssert unnumbered("""start("Xvfb", [":" & $n, "-displayfd", "1"])""").len == 0
  doAssert unnumbered("""if findExe("Xvfb").len > 0: discard""").len == 0
  doAssert unnumbered("""let x = findExe("Xvfb"); start(x, ["-screen", "0"])""") == @[0],
    "not seen: a start of the program findExe found"

proc everyStartNamesItsDisplay() =
  var sources = @[Root / "config.nims"]
  for dir in ["tools", "tests"]:
    for f in walkDirRec(Root / dir):
      if f.splitFile.ext in [".nim", ".nims", ".sh"] and
          f.extractFilename != currentSourcePath().extractFilename:
        sources.add f
  var found: seq[string] = @[]
  for f in sources:
    for line in unnumbered(readFile(f)):
      found.add f.relativePath(Root) & ":" & $line
  doAssert found.len == 0, "an X server starts without a display number: " & found.join(", ")

proc fakeIn(dir: string): string =
  result = dir / "Xvfb"
  writeFile(result, FakeXvfb)
  setFilePermissions(result, {fpUserRead, fpUserWrite, fpUserExec})
  createDir(dir / ".X11-unix")

proc started(dir: string; first = 0): string =
  ## The display `startXvfb` gives with the stand-in of `dir`, stopped again.
  let (p, display) = startXvfb(dir / "Xvfb", dir, first)
  stopXvfb(p)
  display

proc startsOnTheNumberItNames(dir: string) =
  discard fakeIn(dir)
  doAssert started(dir, first = 7) == ":407"
  doAssert readFile(dir / "calls").startsWith(":407 -displayfd 1 ")
  doAssert started(dir, first = 199) == ":499", "outside Displays"

proc takenDisplaysAreSkipped(dir: string) =
  discard fakeIn(dir)
  writeFile(dir / ".X400-lock", "")
  let socket = newSocket(AF_UNIX, SOCK_STREAM, IPPROTO_IP)
  defer: socket.close()
  socket.bindUnix(dir / ".X11-unix" / "X401")
  createSymlink(dir / "gone", dir / ".X11-unix" / "X402")
  let display = started(dir)
  doAssert display == ":403", "a taken display was used: " & display
  doAssert readFile(dir / "calls").startsWith(":403 "), "a server started on a taken display"

proc aStoppedServerTidiesUp(dir: string) =
  writeFile(dir / "Xvfb", SlowXvfb)
  setFilePermissions(dir / "Xvfb", {fpUserRead, fpUserWrite, fpUserExec})
  discard started(dir)
  doAssert not fileExists(dir / "left400"), "the server was killed before it had tidied up"

proc theRunnerSeesEveryEntry(dir: string) =
  createDir(dir / ".X11-unix")
  writeFile(dir / ".X500-lock", "")
  let socket = newSocket(AF_UNIX, SOCK_STREAM, IPPROTO_IP)
  defer: socket.close()
  socket.bindUnix(dir / ".X11-unix" / "X501")
  createSymlink(dir / "gone", dir / ".X11-unix" / "X502")
  doAssert taken(500, dir), "the runner: a lock file not seen"
  doAssert taken(501, dir), "the runner: a socket with no lock file not seen"
  doAssert taken(502, dir), "the runner: a link not seen"
  doAssert not taken(503, dir), "the runner: a free display called taken"

proc aServerThatDoesNotStartIsPassedOver(dir: string) =
  discard fakeIn(dir)
  writeFile(dir / "refuse400", "")
  doAssert started(dir) == ":401"
  for n in Displays:
    writeFile(dir / ("refuse" & $n), "")
  var said = ""
  try:
    discard started(dir)
  except OSError as e:
    said = e.msg
  doAssert "cannot listen" in said, "no failure, or one without Xvfb's words: " & said

proc main*() =
  theScanSeesAnUnnumberedStart()
  everyStartNamesItsDisplay()
  for run in [startsOnTheNumberItNames, aServerThatDoesNotStartIsPassedOver,
      aStoppedServerTidiesUp]:
    let dir = createTempDir("vsd", "")
    try:
      run(dir)
    finally:
      removeDir(dir)
  for run in [takenDisplaysAreSkipped, theRunnerSeesEveryEntry]:
    withFixtures fx:
      run(fx.socketDir)

when isMainModule:
  main()
