## Which X display numbers the test runner leaves alone.

import std/[os, posix]

proc taken*(n: int; tmp = "/tmp"): bool =
  ## Whether display `n` may be in use: a lock file, or any entry in
  ## .X11-unix under `tmp` (a socket or a link). That folder may be a host's, shared with a
  ## container, whose servers no lock file here tells of, and a new X server
  ## replaces the socket of its display: so a socket there is never taken over.
  for f in [tmp / (".X" & $n & "-lock"), tmp / ".X11-unix" / ("X" & $n)]:
    var info: Stat
    if lstat(f.cstring, info) == 0: # `fileExists` is false for a socket
      return true
  false
