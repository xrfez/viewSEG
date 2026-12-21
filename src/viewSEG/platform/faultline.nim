## One line for a Windows fault that ends the program.
##
## A structured exception nobody handles reaches the process's top-level
## filter: an invalid memory access on a worker thread, a failed read of a
## memory-mapped file (an in-page error), a stack overflow. On the main thread
## the C runtime's start-up code turns an invalid access, an illegal
## instruction and an arithmetic fault into a signal first, and Nim's handler
## of that signal reports it and ends the program before any filter runs; an
## `abort` or a `raise` from a C library is a signal too. `armFaultLine` puts a
## filter in front of the one already installed and a handler in front of
## those four signals' handlers. At the first fault, on the faulting thread, it
## writes one line to the handle given at start, for example
##
## `Fault: access violation writing address 0x0000000000000000 (exception
## 0xC0000005) at 0x00007FF6A1B21234, image base 0x00007FF6A1B20000, main thread 4321`
##
## (one line in the file). The thread that wrote it then has the crash dump
## written (`crashdump`) and any other faulting thread waits for that dump,
## each a bounded time. A dump not written gets a second line from the same
## thread, such as `No crash dump: not finished within 10 s`. The thread that
## wrote the line then ends the process itself, after the dump, with the
## exception's code (1 for a signal with no exception). A second fault waits
## for that dump, then `crashdump.Grace` for the thread that wrote the line to
## end the process with its lines written, and ends it if that thread did not.
## Nothing is handed on: Nim's stack
## trace and Windows' own crash report are not produced. The handlers after
## this line would wait on a lock a fault may hold, and under wine that wait
## never ended.
##
## A stack overflow is exception 0xC00000FD on every thread, its line "stack
## overflow (exception 0xC00000FD)": the Windows builds link a 16 MiB stack
## reserve (config.nims) and a worker commits only the 2 MiB Nim asks for, so
## its stack keeps a guard page below what is committed. A stack committed
## whole (a reserve at most a page past that commit) keeps none, and Windows reports
## its overflow as an access violation. An access that faults inside the
## faulting thread's own stack reserve can only be that end: its line says
## "stack overflow, access violation ... in the thread's stack reserve", with
## the code Windows gave.
##
## Each thread keeps `OverflowReserve` bytes at the end of its stack for the
## handlers of its own overflow (`SetThreadStackGuarantee`): Windows raises
## the overflow while that much is left, and copies the registers there and
## runs the handlers on it. Without it only what the last frame left is there,
## and a dispatch that does not fit ends the process with no handler run. The
## main thread is given it by `armFaultLine`, every thread started after that
## by a thread callback the C runtime has Windows call on each new thread
## before it runs (MinGW-w64's start-up code; not built for MSVC). The reserve
## works through the guard page, so a stack committed whole (above) gains
## nothing from it.
##
## Some start-up code (MinGW-w64's, where it does not ask the C runtime's own
## filter) calls the signal's handler itself, without the exception the
## runtime would otherwise keep for it. So a vectored handler, asked first
## about every exception, notes where the main thread's latest exception and
## its context lie, with a checksum of both; it writes nothing else and always
## lets the search go on. A main-thread signal with no exception from the runtime takes
## the note while the checksum still matches, which holds only while that
## exception is being dispatched: once it was handled, the stack it lay on is
## used again. A note never crosses threads, and an `abort` or a `raise` with
## no live note names the signal.
##
## The process is broken when this runs: the faulting thread may hold the
## heap's or the loader's lock, and an overflowed one has only the reserve
## above left. So the line is formatted into a fixed buffer of this module (no
## allocation, no Nim string, no frame bookkeeping, no check that could
## raise), and the handle, the image base and the main thread's id are taken
## at start, as is the address of `GetCurrentThreadStackLimits` (imported from
## kernel32 by name, looked up when the module starts). The faulting thread
## calls, in order:
##
## - in `onException`, the vectored handler, for every exception:
##   `GetCurrentThreadId`, as only the main thread's exception is noted;
## - in `onSignal`, before `report`: the C runtime's `__pxcptinfoptrs`, for
##   the signal's exception, and when it has none `GetCurrentThreadId`, as
##   only the main thread may take the note (`liveNote`);
## - in `report`: `GetCurrentThreadId`, for the thread the line names;
##   `GetCurrentThreadStackLimits` for every access violation that gives its
##   address (two parameters or more), to tell whether that address lies in
##   the thread's stack reserve; one `WriteFile` for the line;
## - in `dumpFault`, only when a dumper thread exists: `GetCurrentThreadId`, for
##   the thread the dump shows, `SetEvent`, to wake the dumper thread, and
##   `WaitForSingleObject`, to wait for the dump a bounded time (`awaitDump`:
##   only the wait);
## - a second `WriteFile` for a dump not written, then `GetCurrentProcess` and
##   `TerminateProcess` (the thread that wrote the line, and a second fault
##   after its wait and a `Sleep` of `Grace`), so nothing is handed on to
##   handlers that would wait for a lock a fault may hold.
##
## None of them takes either lock or loads a library; the dump itself is
## written on the dumper thread. The note is three words that only the main
## thread writes and reads. The first fault claims the buffer; a second one,
## on another thread or inside the first's writing, writes nothing and waits
## for the first's dump, then `Grace`, then ends the process too and is not
## handed on, so lines never recurse or interleave. Linux and macOS: nothing here.

when defined(windows):
  import std/atomics
  from std/winlean import Handle, INVALID_HANDLE_VALUE, writeFile, terminateProcess,
    getCurrentProcess
  from crashdump import DumpEnd, dumpFault, awaitDump, Grace

  type
    ExceptionRecord {.importc: "EXCEPTION_RECORD", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionCode: uint32
      ExceptionAddress: pointer
      NumberParameters: uint32
      ExceptionInformation: array[15, uint]

    Context {.importc: "CONTEXT", header: "<windows.h>", incompleteStruct.} = object
      ## The registers at the exception; only its bytes are read here.

    ExceptionPointers {.importc: "EXCEPTION_POINTERS", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionRecord: ptr ExceptionRecord
      ContextRecord: ptr Context

    TopLevelFilter = proc (info: ptr ExceptionPointers): clong {.stdcall, gcsafe, raises: [].}
    SignalHandler = proc (sig: cint) {.noconv, gcsafe, raises: [].}

    LineState = enum
      ## Who has the line: nobody yet, the first fault, or the disarm.
      armed, claimed, closed

    LineTurn = enum
      ## What a fault found: the line free (it wrote it), taken by another
      ## fault, or closed by the disarm.
      wroteLine, lineTaken, lineClosed

  proc setUnhandledExceptionFilter(filter: TopLevelFilter): TopLevelFilter {.stdcall,
    importc: "SetUnhandledExceptionFilter", header: "<windows.h>", raises: [].}
  proc getCurrentThreadId(): uint32 {.stdcall, importc: "GetCurrentThreadId",
    header: "<windows.h>", raises: [].}
  proc getCurrentThreadStackLimits(low, high: ptr uint) {.stdcall,
    importc: "GetCurrentThreadStackLimits", dynlib: "kernel32", raises: [].}
    ## The calling thread's stack reserve, from its own thread record.
  proc setThreadStackGuarantee(size: ptr culong): int32 {.stdcall,
    importc: "SetThreadStackGuarantee", header: "<windows.h>", raises: [].}
    ## Has the calling thread keep at least `size` bytes of stack for the
    ## handlers of its stack overflow; `size` then holds the previous amount.
  proc getModuleHandleW(name: pointer): pointer {.stdcall, importc: "GetModuleHandleW",
    header: "<windows.h>", raises: [].}
  proc addVectoredExceptionHandler(first: culong; handler: TopLevelFilter): pointer {.stdcall,
    importc: "AddVectoredExceptionHandler", header: "<windows.h>", raises: [].}
  proc removeVectoredExceptionHandler(handle: pointer): culong {.stdcall,
    importc: "RemoveVectoredExceptionHandler", header: "<windows.h>", raises: [].}
  proc c_signal(sig: cint; handler: SignalHandler): SignalHandler {.importc: "signal",
    header: "<signal.h>", raises: [].}
  proc c_raise(sig: cint): cint {.importc: "raise", header: "<signal.h>", raises: [].}
  proc signalException(): ptr pointer {.importc: "__pxcptinfoptrs",
    header: "<signal.h>", raises: [].}
    ## Where the C runtime keeps the exception it delivers as a signal on this
    ## thread; nil inside `raise`.
  proc sleep(ms: int32) {.stdcall, importc: "Sleep", header: "<windows.h>", raises: [].}
  proc getEnvironmentVariableA(name, buf: cstring; size: uint32): uint32 {.stdcall,
    importc: "GetEnvironmentVariableA", header: "<windows.h>", raises: [].}

  var
    SIGSEGV {.importc, header: "<signal.h>".}: cint
    SIGILL {.importc, header: "<signal.h>".}: cint
    SIGFPE {.importc, header: "<signal.h>".}: cint
    SIGABRT {.importc, header: "<signal.h>".}: cint

  const
    ExceptionContinueSearch = 0.clong
    ExceptionExecuteHandler = 1.clong
    OverflowReserve* = 32 * 1024
      ## Bytes of stack each thread keeps for the handlers of its stack
      ## overflow (`SetThreadStackGuarantee`), so the overflow is raised while
      ## that much is left. Windows copies the registers onto it first (a
      ## `CONTEXT` with the AVX-512 state, about 4 KiB, and its own dispatch
      ## frames, about 2 KiB); this module's handlers then take less than 2 KiB
      ## (the deepest call chain of a debug build). The rest is a margin for
      ## the system's filter, which the line's filter runs inside.

  var
    lineHandle = INVALID_HANDLE_VALUE
    imageBase: uint
    mainId: uint32
    state: Atomic[LineState]
    installed = false               ## the filter and the handlers are in front
    endHoldMs: int32                ## ms the thread that wrote the line waits before ending
    previousFilter: TopLevelFilter
    previousSignals: array[4, (cint, SignalHandler)]
    vectored: pointer               ## the note taker's registration
    noteRecord: ptr ExceptionRecord ## the main thread's latest exception
    noteContext: ptr Context
    noteSum: uint                   ## of the noted exception and context when noted
    notePointers: ExceptionPointers ## the live note, as the dump takes an exception
    line: array[320, char]          ## the fault's line; only the claiming thread writes it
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

  proc inOwnStack(r: ExceptionRecord): bool =
    ## Whether an access violation fell inside the stack reserve of the
    ## thread it happened on, where only the end past the stack in use can
    ## fault: a stack overflow with no guard page left.
    result = false
    if r.NumberParameters >= 2:
      var low, high = 0'u
      getCurrentThreadStackLimits(addr low, addr high)
      result = r.ExceptionInformation[1] >= low and r.ExceptionInformation[1] < high

  proc addException(r: ExceptionRecord) =
    ## The exception in words, its code and the address of the instruction.
    case r.ExceptionCode
    of 0xC0000005'u32:
      if inOwnStack(r):
        add("stack overflow, access violation")
        addAccess(r)
        add(" in the thread's stack reserve")
      else:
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

  proc checksum(r: ptr ExceptionRecord; c: ptr Context): uint =
    ## FNV-1a over the bytes of the exception and of its context.
    result = 14695981039346656037'u
    for (start, size) in [(cast[ptr UncheckedArray[byte]](r), sizeof(ExceptionRecord)),
        (cast[ptr UncheckedArray[byte]](c), sizeof(Context))]:
      for i in 0 ..< size:
        result = (result xor start[i]) * 1099511628211'u

  proc reserveOverflowStack() =
    ## Has the calling thread keep `OverflowReserve` bytes for the handlers.
    var size = culong(OverflowReserve)
    discard setThreadStackGuarantee(addr size)

  proc onThreadStart(module: pointer; reason: uint32; reserved: pointer) {.stdcall,
      exportc: "viewSEGThreadStart".} =
    ## The program's thread callback: Windows calls it on each new thread,
    ## on that thread, before its start routine runs (and holds the loader's
    ## lock meanwhile).
    const DllThreadAttach = 2'u32
    if reason == DllThreadAttach: reserveOverflowStack()

  proc onException(info: ptr ExceptionPointers): clong {.stdcall.} =
    ## The vectored handler: notes the main thread's exception, nothing else.
    if getCurrentThreadId() == mainId:
      noteRecord = info.ExceptionRecord
      noteContext = info.ContextRecord
      noteSum = checksum(noteRecord, noteContext)
    result = ExceptionContinueSearch

  proc liveNote(): ptr ExceptionPointers =
    ## The main thread's noted exception while it is still being dispatched.
    result = nil
    if getCurrentThreadId() == mainId and noteRecord != nil and
        checksum(noteRecord, noteContext) == noteSum:
      notePointers.ExceptionRecord = noteRecord
      notePointers.ContextRecord = noteContext
      result = addr notePointers

  proc writeLine(record: ptr ExceptionRecord; sig: cint): LineTurn =
    ## The first fault formats and writes its line; any later one, or one
    ## after the disarm, writes nothing.
    var expected = armed
    if not state.compareExchange(expected, claimed):
      result = if expected == claimed: lineTaken else: lineClosed
    else:
      result = wroteLine
      let thread = getCurrentThreadId()
      lineLen = 0
      add("Fault: ")
      if record != nil:
        addException(record[])
      else:
        addSignal(sig)
      add(", image base ")
      addAddress(imageBase)
      if thread == mainId: add(", main thread ") else: add(", worker thread ")
      addDecimal(thread)
      add("\n")
      # A failed write cannot be reported now.
      var written: int32
      discard writeFile(lineHandle, addr line[0], int32(lineLen), addr written, nil)

  proc writeNoDump(why: DumpEnd) =
    ## The second line, after the fault's own, when its dump was not written.
    lineLen = 0
    add("No crash dump: ")
    case why
    of dumpFailed: add("dbghelp could not write it")
    of dumpLate: add("not finished within 10 s")
    of dumpOff: add("none was readied at start")
    of dumpWritten: discard
    add("\n")
    var written: int32
    discard writeFile(lineHandle, addr line[0], int32(lineLen), addr written, nil)

  proc report(info: ptr ExceptionPointers; sig: cint): bool =
    ## Writes the line of the fault `info` (nil for a signal `sig` with no
    ## exception), then has its dump written, or waits for the dump of the
    ## fault that has the line. The thread that wrote the line, and a second
    ## fault that waited and then gave that thread `Grace` to end first, then
    ## end the process, so nothing is handed on. True
    ## only when the line was closed and the previous filter or handler should
    ## still run.
    case writeLine(if info != nil: info.ExceptionRecord else: nil, sig)
    of wroteLine:
      let ended = dumpFault(info)
      if ended != dumpWritten: writeNoDump(ended)
      let code = if info != nil: info.ExceptionRecord.ExceptionCode else: 1'u32
      # VIEWSEG_FAULT_END_HOLD=1, read at arm: a test waits here so a hand-on shows.
      if endHoldMs != 0: sleep(endHoldMs)
      discard terminateProcess(getCurrentProcess(), int(code))
      result = false
    of lineTaken:
      awaitDump()
      sleep(Grace) # the line's writer ends the process first, its lines written
      let code = if info != nil: info.ExceptionRecord.ExceptionCode else: 1'u32
      discard terminateProcess(getCurrentProcess(), int(code))
      result = false
    of lineClosed: result = true

  proc onFault(info: ptr ExceptionPointers): clong {.stdcall.} =
    ## The top-level filter. A fault that wrote the line, or a second fault
    ## after that dump, ends the process in `report`. Only a fault after the
    ## disarm goes on to the previous filter.
    if report(info, 0):
      result = if previousFilter != nil: previousFilter(info) else: ExceptionContinueSearch
    else:
      result = ExceptionExecuteHandler

  proc onSignal(sig: cint) {.noconv.} =
    ## The C runtime's signal for a fault on this thread, an abort or a raise.
    ## A fault that wrote the line, or a second fault after that dump, ends the
    ## process in `report`. After the disarm, the handler installed before runs,
    ## else the system's default. Without the runtime's exception, the main
    ## thread's live note stands in.
    var info: ptr ExceptionPointers = nil
    if sig != SIGABRT:
      info = cast[ptr ExceptionPointers](signalException()[])
      if info == nil: info = liveNote()
    if not report(info, sig): return
    for (s, handler) in previousSignals:
      if s == sig and cast[int](handler) > 1: # not SIG_DFL (0) or SIG_IGN (1)
        handler(sig)
        return
    discard c_signal(sig, nil)
    discard c_raise(sig)

  {.pop.}

  when not defined(vcc):
    # The C runtime's start-up code (MinGW-w64's) has Windows call every
    # pointer in the sections .CRT$XLA to .CRT$XLZ for each thread it starts.
    # The section is read-only once loaded, so the pointer is set in C.
    var threadCallback {.noinit, used, codegenDecl: "__attribute__((section(\".CRT$$XLB\"), " &
        "used)) $# const $# = viewSEGThreadStart".}:
      proc (module: pointer; reason: uint32; reserved: pointer) {.stdcall, raises: [].}

  proc armFaultLine*(handle: Handle): bool {.raises: [].} =
    ## Installs the filter, the signal handlers and the note taker of the
    ## module doc in front of the current ones; the first fault will write its
    ## line to `handle`.
    ## Nothing is written before a fault. False, with nothing installed, for
    ## an invalid handle (0 or `INVALID_HANDLE_VALUE`) and when already armed.
    ## Call on the main thread before the first worker starts, with a handle
    ## that stays open until `disarmFaultLine`.
    result = false
    if not installed and handle notin [0, INVALID_HANDLE_VALUE]:
      var hold: array[8, char]
      let n = getEnvironmentVariableA("VIEWSEG_FAULT_END_HOLD", cast[cstring](addr hold[0]),
        uint32(hold.len))
      endHoldMs = if n == 1 and hold[0] == '1': 3_000'i32 else: 0'i32
      reserveOverflowStack()
      lineHandle = handle
      imageBase = cast[uint](getModuleHandleW(nil))
      mainId = getCurrentThreadId()
      state.store(armed)
      noteRecord = nil
      vectored = addVectoredExceptionHandler(1, onException)
      previousFilter = setUnhandledExceptionFilter(onFault)
      for i, s in [SIGSEGV, SIGILL, SIGFPE, SIGABRT]:
        previousSignals[i] = (s, c_signal(s, onSignal))
      installed = true
      result = true

  proc faultUnderWay*(): bool {.raises: [].} =
    ## Whether a fault has the line: it may still be writing it and its dump.
    ## Any thread.
    result = state.load == claimed

  proc disarmFaultLine*(): bool {.raises: [].} =
    ## Puts back the filter and the signal handlers `armFaultLine` replaced,
    ## unless another was installed over them since (that one keeps calling
    ## through, and nothing is written), and removes the note taker. Returns
    ## false, with everything left in place, when a fault has claimed the line:
    ## it may still be writing to the handle and may hold the heap's lock,
    ## which removing the note taker takes, so the caller must leave the handle
    ## open and end the process (`crashdump.endAfterFault`). True when not
    ## armed. Main thread.
    var expected = armed
    result = not installed or state.compareExchange(expected, closed)
    if installed and result:
      let filter = setUnhandledExceptionFilter(previousFilter)
      if filter != onFault: discard setUnhandledExceptionFilter(filter)
      for (s, handler) in previousSignals:
        let current = c_signal(s, handler)
        if current != onSignal: discard c_signal(s, current)
      discard removeVectoredExceptionHandler(vectored)
      installed = false
