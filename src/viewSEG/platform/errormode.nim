## No system dialog box for a failed disk access, on Windows.
##
## By default Windows answers a read or open on a removed disk or an empty drive
## with a message box ("There is no disk in the drive") that waits for a click
## and holds the thread that asked. With `SEM_FAILCRITICALERRORS` set the call
## fails at once instead, and the program reports the failure in its own words.

when defined(windows):
  const FailCriticalErrors = 0x0001'u32 ## `SEM_FAILCRITICALERRORS`

  proc getErrorMode(): uint32 {.importc: "GetErrorMode", stdcall, dynlib: "kernel32".}
  proc setErrorMode(mode: uint32): uint32 {.importc: "SetErrorMode", stdcall,
      dynlib: "kernel32".}

proc failCriticalErrors*(): bool =
  ## Asks Windows, for the whole process, to fail an access to a removed disk
  ## instead of showing a dialog box; the other bits of the error mode stay as
  ## they were. True when the mode has the bit now; false elsewhere than Windows.
  when defined(windows):
    discard setErrorMode(getErrorMode() or FailCriticalErrors)
    result = (getErrorMode() and FailCriticalErrors) != 0
  else:
    result = false
