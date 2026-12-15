## One line for a Windows fault that ends the program.
##
## A structured exception nobody handles reaches the process's top-level
## filter: an invalid memory access on a worker thread, a failed read of a
## memory-mapped file (an in-page error), a stack overflow. On the main thread
## the C runtime turns an invalid access, an illegal instruction and an
## arithmetic fault into a signal first, and Nim's handler of that signal
## reports it and ends the program before any filter runs; an `abort` or a
## `raise` from a C library is a signal too. `armFaultLine` puts a filter in
## front of the one already installed and a handler in front of those four
## signals' handlers. At the first fault, on the faulting thread, it writes one
## line to the handle given at start, for example
##
## `Fault: access violation writing address 0x0000000000000000 (exception
## 0xC0000005) at 0x00007FF6A1B21234, image base 0x00007FF6A1B20000, main thread 4321`
##
## (one line in the file), and then hands the fault on to the filter or handler
## that was there before, so Nim and the system report and end the program as
## they would have. It never ends the process itself and nothing waits.
##
## The process is broken when this runs: the faulting thread may hold the
## heap's or the loader's lock, or have almost no stack left. So the line is
## formatted into a fixed buffer of this module (no allocation, no Nim string,
## no frame bookkeeping, no check that could raise), the handle, the image base
## and the main thread's id are taken at start, and the only calls are
## `GetCurrentThreadId`, one `WriteFile` and the C runtime's pointer to the
## signal's exception: none of them takes either lock or loads a library. The
## first fault claims the buffer; a second one, on another thread or inside
## the first's writing, writes nothing and is handed on at once, so lines never
## recurse or interleave. Linux and macOS: nothing here.

when defined(windows):
  import std/atomics
  from std/winlean import Handle, INVALID_HANDLE_VALUE, writeFile

  type
    ExceptionRecord {.importc: "EXCEPTION_RECORD", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionCode: uint32
      ExceptionAddress: pointer
      NumberParameters: uint32
      ExceptionInformation: array[15, uint]

    ExceptionPointers {.importc: "EXCEPTION_POINTERS", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionRecord: ptr ExceptionRecord

    TopLevelFilter = proc (info: ptr ExceptionPointers): clong {.stdcall, gcsafe, raises: [].}
    SignalHandler = proc (sig: cint) {.noconv, gcsafe, raises: [].}

    LineState = enum
      ## Who has the line: nobody yet, the first fault, or the disarm.
      armed, claimed, closed

  proc setUnhandledExceptionFilter(filter: TopLevelFilter): TopLevelFilter {.stdcall,
    importc: "SetUnhandledExceptionFilter", header: "<windows.h>", raises: [].}
  proc getCurrentThreadId(): uint32 {.stdcall, importc: "GetCurrentThreadId",
    header: "<windows.h>", raises: [].}
  proc getModuleHandleW(name: pointer): pointer {.stdcall, importc: "GetModuleHandleW",
    header: "<windows.h>", raises: [].}
  proc c_signal(sig: cint; handler: SignalHandler): SignalHandler {.importc: "signal",
    header: "<signal.h>", raises: [].}
  proc c_raise(sig: cint): cint {.importc: "raise", header: "<signal.h>", raises: [].}
  proc signalException(): ptr pointer {.importc: "__pxcptinfoptrs",
    header: "<signal.h>", raises: [].}
    ## Where the C runtime keeps the exception it delivers as a signal on this
    ## thread; nil inside `raise`.

  var
    SIGSEGV {.importc, header: "<signal.h>".}: cint
    SIGILL {.importc, header: "<signal.h>".}: cint
    SIGFPE {.importc, header: "<signal.h>".}: cint
    SIGABRT {.importc, header: "<signal.h>".}: cint

  const ExceptionContinueSearch = 0.clong

  var
    lineHandle = INVALID_HANDLE_VALUE
    imageBase: uint
    mainId: uint32
    state: Atomic[LineState]
    installed = false      ## the filter and the handlers are in front
    previousFilter: TopLevelFilter
    previousSignals: array[4, (cint, SignalHandler)]
    line: array[320, char] ## the fault's line; only the claiming thread writes it
    lineLen = 0

  {.push stackTrace: off, lineTrace: off, checks: off.}
  # Runs in a broken process: no frame bookkeeping, and no check that could
  # raise a Defect there.

  proc add(text: cstring) =
    var i = 0
    while text[i] != '\0' and lineLen < line.len:
      line[lineLen] = text[i]
      inc lineLen
      inc i

  proc addHex(value: uint; digits: int) =
    const HexDigits = "0123456789ABCDEF"
    add("0x")
    var shift = digits * 4
    while shift > 0 and lineLen < line.len:
      shift -= 4
      line[lineLen] = HexDigits[int((value shr shift) and 0xF)]
      inc lineLen

  proc addAddress(value: uint) = addHex(value, 2 * sizeof(pointer))

  proc addDecimal(value: uint32) =
    var digits: array[10, char]
    var n = 0
    var rest = value
    while rest > 0 or n == 0:
      digits[n] = char(ord('0') + int(rest mod 10))
      inc n
      rest = rest div 10
    while n > 0 and lineLen < line.len:
      dec n
      line[lineLen] = digits[n]
      inc lineLen

  proc addAccess(r: ExceptionRecord) =
    ## For an access violation or an in-page error: what was done, and where.
    if r.NumberParameters >= 2:
      case r.ExceptionInformation[0]
      of 0'u: add(" reading address ")
      of 1'u: add(" writing address ")
      of 8'u: add(" executing address ")
      else: add(" accessing address ")
      addAddress(r.ExceptionInformation[1])

  proc addException(r: ExceptionRecord) =
    ## The exception in words, its code and the address of the instruction.
    case r.ExceptionCode
    of 0xC0000005'u32:
      add("access violation")
      addAccess(r)
    of 0xC0000006'u32:
      add("in-page error (a mapped file could not be read)")
      addAccess(r)
      if r.NumberParameters >= 3:
        add(", status ")
        addHex(r.ExceptionInformation[2], 8)
    of 0xC00000FD'u32: add("stack overflow")
    of 0xC000001D'u32: add("illegal instruction")
    of 0xC0000096'u32: add("privileged instruction")
    of 0xC0000094'u32: add("integer division by zero")
    of 0xC0000095'u32: add("integer overflow")
    of 0xC000008C'u32: add("array bounds exceeded")
    of 0x80000002'u32: add("misaligned data")
    of 0xC000008D'u32 .. 0xC0000093'u32, 0xC00002B4'u32, 0xC00002B5'u32:
      add("floating-point fault")
    of 0xC0000374'u32: add("heap corruption")
    of 0xC0000409'u32: add("stack buffer overrun")
    of 0xC0000017'u32: add("out of memory")
    of 0x80000003'u32: add("breakpoint")
    of 0xE06D7363'u32: add("C++ exception")
    else: add("unknown exception")
    add(" (exception ")
    addHex(r.ExceptionCode, 8)
    add(") at ")
    addAddress(cast[uint](r.ExceptionAddress))

  proc addSignal(sig: cint) =
    ## A signal raised by a call, as `abort` and `raise` do: no exception.
    if sig == SIGABRT:
      add("abort (signal SIGABRT)")
    else:
      add("signal ")
      if sig == SIGSEGV: add("SIGSEGV")
      elif sig == SIGILL: add("SIGILL")
      elif sig == SIGFPE: add("SIGFPE")
      else: addDecimal(uint32(sig))
      add(" raised")

  proc writeLine(info: ptr ExceptionPointers; sig: cint) =
    ## The first fault formats and writes its line; any later one, or one
    ## after the disarm, writes nothing.
    var expected = armed
    if state.compareExchange(expected, claimed):
      let thread = getCurrentThreadId()
      lineLen = 0
      add("Fault: ")
      if info != nil and info.ExceptionRecord != nil:
        addException(info.ExceptionRecord[])
      else:
        addSignal(sig)
      add(", image base ")
      addAddress(imageBase)
      add(if thread == mainId: ", main thread " else: ", worker thread ")
      addDecimal(thread)
      add("\n")
      # A failed write cannot be reported now.
      var written: int32
      discard writeFile(lineHandle, addr line[0], int32(lineLen), addr written, nil)

  proc onFault(info: ptr ExceptionPointers): clong {.stdcall.} =
    ## The top-level filter; the previous filter then decides as before.
    writeLine(info, 0)
    result = if previousFilter != nil: previousFilter(info) else: ExceptionContinueSearch

  proc onSignal(sig: cint) {.noconv.} =
    ## The C runtime's signal for a fault on this thread, an abort or a raise;
    ## then the handler installed before, else the system's default.
    writeLine(if sig == SIGABRT: nil else: cast[ptr ExceptionPointers](signalException()[]), sig)
    for (s, handler) in previousSignals:
      if s == sig and cast[int](handler) > 1: # not SIG_DFL (0) or SIG_IGN (1)
        handler(sig)
        return
    discard c_signal(sig, nil)
    discard c_raise(sig)

  {.pop.}

  proc armFaultLine*(handle: Handle): bool {.raises: [].} =
    ## Installs the filter and the signal handlers of the module doc in front
    ## of the current ones; the first fault will write its line to `handle`.
    ## Nothing is written before a fault. False, with nothing installed, for
    ## an invalid handle (0 or `INVALID_HANDLE_VALUE`) and when already armed.
    ## Call on the main thread before the first worker starts, with a handle
    ## that stays open until `disarmFaultLine`.
    result = false
    if not installed and handle notin [0, INVALID_HANDLE_VALUE]:
      lineHandle = handle
      imageBase = cast[uint](getModuleHandleW(nil))
      mainId = getCurrentThreadId()
      state.store(armed)
      previousFilter = setUnhandledExceptionFilter(onFault)
      for i, s in [SIGSEGV, SIGILL, SIGFPE, SIGABRT]:
        previousSignals[i] = (s, c_signal(s, onSignal))
      installed = true
      result = true

  proc disarmFaultLine*(): bool {.raises: [].} =
    ## Puts back the filter and the signal handlers `armFaultLine` replaced,
    ## unless another was installed over them since (that one keeps calling
    ## through, and nothing is written). Returns false when a fault has
    ## claimed the line, which may still be writing to the handle: the caller
    ## must leave the handle open then. True when not armed. Main thread.
    var expected = armed
    result = not installed or state.compareExchange(expected, closed)
    if installed:
      let filter = setUnhandledExceptionFilter(previousFilter)
      if filter != onFault: discard setUnhandledExceptionFilter(filter)
      for (s, handler) in previousSignals:
        let current = c_signal(s, handler)
        if current != onSignal: discard c_signal(s, current)
      installed = false
