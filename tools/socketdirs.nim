## Short private directories for Unix sockets used by build tools and fixtures.

import std/[os, strutils]
from posix/posix_utils import mkdtemp

const SocketNameBytes* = 16 ## Maximum socket name length in bytes.

proc createSocketDir*(): string =
  ## Creates an owner-only directory with room for a `SocketNameBytes`-byte name.
  ## Tries the temporary root, /tmp and /var/tmp in order. Raises `OSError` if
  ## none can hold a short enough path. The caller removes the directory.
  const
    Prefix = "vs-"
    SuffixBytes = 6     # Added by mkdtemp.
    UnixPathLimit = 103 # Leave room for the terminator on macOS as well as Linux.
  let roots = [absolutePath(getTempDir()), "/tmp", "/var/tmp"]
  var failure = ""
  for root in roots:
    let prefix = root / Prefix
    if prefix.len + SuffixBytes + 1 + SocketNameBytes <= UnixPathLimit:
      try:
        return mkdtemp(prefix)
      except OSError as e:
        failure = " (" & e.msg & ")"
  raise newException(OSError, "cannot create a socket directory within " &
    $UnixPathLimit & " bytes under " & roots.join(", ") & failure)
