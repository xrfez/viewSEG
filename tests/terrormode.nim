## A removed disk fails a read at once and shows no system dialog box: the program asks
## Windows for `SEM_FAILCRITICALERRORS` at start (`platform/errormode.nim`).
##
## Seen to fail: with the `SetErrorMode` call removed, the call reported no
## `SEM_FAILCRITICALERRORS` bit under wine ("the call did not report the bit"). Elsewhere than
## Windows there is no such mode: the call does nothing and says so.
##
## Cross-built and run under wine (docs/windows.md); on Windows itself in CI's native job.

import std/assertions
import viewSEG/platform/errormode

when defined(windows):
  proc getErrorMode(): uint32 {.importc: "GetErrorMode", stdcall, dynlib: "kernel32".}
  proc setErrorMode(mode: uint32): uint32 {.importc: "SetErrorMode", stdcall,
      dynlib: "kernel32".}

proc main*() =
  block fail_critical_errors:
    when defined(windows):
      discard setErrorMode(0x8002) # another bit already set: it must stay
      doAssert failCriticalErrors(), "the call did not report the bit"
      let mode = getErrorMode()
      doAssert (mode and 1) != 0, "the mode lacks the bit: " & $mode
      doAssert (mode and 0x8002) == 0x8002, "another bit was dropped: " & $mode
    else:
      doAssert not failCriticalErrors(), "there is no error mode here"

when isMainModule:
  main()
