## Capture Nim's fatal diagnostics when Windows supplied no standard error, and
## a fault's line (`faultline`) and crash dump (`crashdump`) where those diagnostics go.

when defined(windows):
  from std/os import changeFileExt
  from std/winlean import Handle, getStdHandle, STD_ERROR_HANDLE, INVALID_HANDLE_VALUE
  from faultline import armFaultLine, disarmFaultLine, faultUnderWay
  from crashdump import armCrashDump, disarmCrashDump, endAfterFault

  proc closeFault() {.nimcall, raises: [].} =
    # A fault already under way ends this process, not the normal return.
    if faultUnderWay(): endAfterFault()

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
    # A fault that has claimed the line may still be writing it and its dump:
    # it ends the process, and the file stays with its line.
    if not disarmFaultLine(): endAfterFault()
    disarmCrashDump()
    discard closeHandle(crashFile)

proc redirectCrash*(path: string; diagnostics: var bool): (proc () {.nimcall, raises: [].}) =
  ## Routes fatal errors to a separate file at `path` and sets `diagnostics`
  ## when Windows gave no standard error (outside a console build). On Windows
  ## a fault's line (`armFaultLine`) goes to that file until the cleanup, else
  ## to an inherited stderr for the rest of the process, and its crash dump
  ## (`armCrashDump`) to `path` with the extension `.dmp`. Returns the cleanup,
  ## which ends the process (`endAfterFault`) when a fault is already under
  ## way. Nil, with `diagnostics` false, on other systems and when there is
  ## neither a file nor a standard error. The CRT cannot reliably reopen stderr
  ## if it was absent at startup.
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
    # Nothing when there is no stderr either; no dump without the line. With
    # stderr both stay for the rest of the process; the cleanup only waits for
    # a fault already under way.
    if armFaultLine(lineTo):
      discard armCrashDump(path.changeFileExt("dmp"))
      if result == nil: result = closeFault
  else:
    discard path
