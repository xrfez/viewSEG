## Starting a new copy of the program that goes on when this one ends: a
## project change quits the program and starts it again in the project chosen.

import std/osproc

proc startCopy*(exe: string; args: openArray[string]): string {.raises: [].} =
  ## Starts the program `exe` with `args`, each one argument as it is (no
  ## shell), on this program's standard input, output and error, and does not
  ## wait for it: it goes on when this program ends. "" when it was started;
  ## else why it was not.
  try:
    let p = startProcess(exe, args = args, options = {poParentStreams})
    p.close() # with the parent's streams there is no pipe: nothing of the child is closed
  except OSError, IOError:
    result = getCurrentExceptionMsg()
    if result.len == 0: result = "the system gave no reason"
