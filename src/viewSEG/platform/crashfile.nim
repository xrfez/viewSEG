## Capture Nim's fatal diagnostics when Windows supplied no standard error, and
## a fault's line (`faultline`) and crash dump (`crashdump`) where those diagnostics go.

when defined(windows):
  from std/os import changeFileExt
  from std/winlean import Handle, getStdHandle, STD_ERROR_HANDLE, INVALID_HANDLE_VALUE
  from faultline import armFaultLine, disarmFaultLine
  from crashdump import armCrashDump, disarmCrashDump

when defined(windows) and not defined(console):
  from std/winlean import createFileW, GENERIC_WRITE, FILE_SHARE_READ, CREATE_ALWAYS,
    FILE_ATTRIBUTE_NORMAL, writeFile, closeHandle

  # The window run owns the hooks until normal return. A dying worker
  # must see the same handle as the main thread.
  var
    crashFile = INVALID_HANDLE_VALUE
    previousWriter: typeof(errorMessageWriter)
    previousMemoryHook: typeof(outOfMemHook)

  proc writeCrash(text: string) {.nimcall, gcsafe, raises: [].} =
    # A synchronous disk write needs no flush at exit. There is nowhere else
    # to report an I/O failure during a fatal error.
    var written: int32
    discard writeFile(crashFile, text.cstring, int32(text.len), addr written, nil)

  proc memoryFailure() {.nimcall, gcsafe, raises: [].} =
    # raiseOutOfMem bypasses errorMessageWriter. Use only a literal here.
    writeCrash("out of memory\n")

  proc closeCrash() {.nimcall, raises: [].} =
    errorMessageWriter = previousWriter
    outOfMemHook = previousMemoryHook
    # A fault that has claimed the line may still be writing it and its dump,
    # and the process is ending: the open handle also keeps the file from removal.
    if disarmFaultLine():
      disarmCrashDump()
      discard closeHandle(crashFile)

proc redirectCrash*(path: string; diagnostics: var bool): (proc () {.nimcall, raises: [].}) =
  ## Routes fatal errors to a separate file at `path`, sets `diagnostics` and
  ## returns its cleanup procedure. Returns nil, with `diagnostics` false, for
  ## inherited stderr, console builds, other systems or a failed open. The CRT
  ## cannot reliably reopen stderr if it was absent at startup.
  ## On Windows a fault's line (`armFaultLine`) goes to the file until the
  ## cleanup, else to an inherited stderr for the rest of the process, and its
  ## crash dump (`armCrashDump`) to `path` with the extension `.dmp`.
  result = nil
  diagnostics = false
  when defined(windows):
    let error = getStdHandle(STD_ERROR_HANDLE)
    var lineTo = error
    when not defined(console):
      if error in [0, INVALID_HANDLE_VALUE]:
        let file = createFileW(newWideCString(path), GENERIC_WRITE, FILE_SHARE_READ, nil,
          CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0)
        if file != INVALID_HANDLE_VALUE:
          crashFile = file
          lineTo = file
          previousWriter = errorMessageWriter
          previousMemoryHook = outOfMemHook
          errorMessageWriter = writeCrash
          outOfMemHook = memoryFailure
          diagnostics = true
          result = closeCrash
    # Nothing when there is no stderr either; no dump without the line.
    if armFaultLine(lineTo):
      discard armCrashDump(path.changeFileExt("dmp"))
  else:
    discard path
