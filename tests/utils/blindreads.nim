## A drive that stops answering, for tests: the reads of an open file fail in earnest (the
## system refuses them), with no hook of the program in between. POSIX only: the
## descriptors are swapped with `dup2`. A file read unmapped fails so; a mapped file's
## memory does not ask its descriptor again.

import std/assertions
from std/posix import Stat, O_WRONLY, stat, fstat, dup, dup2

type Swapped* = seq[tuple[fd, kept: cint]]
  ## The descriptors `blindReads` swapped, each with the copy that still reads the file.

proc blindReads*(path, blind: string): Swapped =
  ## Swaps every descriptor this process holds on `path` for a write-only one of `blind`,
  ## a copy of `path` the caller made, so a read through it fails as a drive's would while
  ## the size asked of it is unchanged. `seeAgain` puts the descriptors back.
  result = @[]
  var want, st: Stat
  doAssert stat(path.cstring, want) == 0, "no " & path
  let unreadable = posix.open(blind.cstring, O_WRONLY)
  doAssert unreadable >= 0, "no " & blind
  var held: seq[cint] = @[]
  for fd in 0.cint..<1024.cint:
    if fd != unreadable and fstat(fd, st) == 0 and st.st_ino == want.st_ino and
        st.st_dev == want.st_dev:
      held.add fd
  for fd in held:
    let kept = dup(fd)
    doAssert kept >= 0 and dup2(unreadable, fd) == fd
    result.add (fd, kept)
  discard posix.close(unreadable)

proc seeAgain*(swapped: Swapped) =
  ## Puts back what `blindReads` swapped. Only while the file is still open: a descriptor
  ## closed since may be another file's by now (`forget` then).
  for s in swapped:
    doAssert dup2(s.kept, s.fd) == s.fd
    discard posix.close(s.kept)

proc forget*(swapped: Swapped) =
  ## Closes the copies `blindReads` kept, for a file that was closed while its reads failed.
  for s in swapped: discard posix.close(s.kept)
