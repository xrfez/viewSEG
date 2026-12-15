## Supply the Windows runtime with stderr when the desktop supplied none.

when defined(windows) and not defined(console):
  from std/winlean import getStdHandle, STD_ERROR_HANDLE, INVALID_HANDLE_VALUE

proc redirectCrash*(path: string): bool =
  ## Reopens the CRT stream used by Nim's exception, signal and allocation
  ## failures. Inherited streams and console builds keep their own stderr.
  when defined(windows) and not defined(console):
    let handle = getStdHandle(STD_ERROR_HANDLE)
    result = handle in [0, INVALID_HANDLE_VALUE] and stderr.reopen(path, fmWrite)
  else:
    result = false
