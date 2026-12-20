## A small Windows crash dump for a fault that ends the program.
##
## `faultline` writes the fault's line first; the thread that wrote it then
## asks for a minidump of the threads and their stacks, not of the whole
## memory, beside the crash file (`dumpFault`), and every other faulting
## thread waits for that dump (`awaitDump`). The thread that wrote the line
## then ends the process (`faultline`). A second fault waits for the dump,
## then `Grace` for that thread to end the process first, and ends it if that
## thread did not. Nothing is handed on: Nim's stack trace and Windows'
## own crash report are not produced.
##
## The process is broken when this runs: the faulting thread may hold the
## heap's or the loader's lock, or have almost no stack left. So everything is
## made at start: the dump's path, `MiniDumpWriteDump`'s address, two events and
## a thread that waits for the fault. The faulting thread only records the
## fault, wakes that thread and waits for it, at most `DumpWait` (10 s); the
## waiting thread opens the dump and writes it, leaving itself out. If dbghelp
## or the file system blocks on a lock a faulting thread holds, the wait ends
## and `dumpFault` says so: the line's writer says the dump is missing when it
## was not written, and ends the process either way (`faultline`). The faulting
## thread removes nothing: the
## file of a dump not written stays, empty or cut short, until the next start
## removes it (core/crashlogs).
##
## Nothing here ends the process except at quit: a normal return that finds a
## fault already under way (`endAfterFault`) waits for that fault's dump at
## most `DumpWait`, then `Grace` in case the faulting thread ends the process
## first, and then ends the process with exit code 1, so a dump stuck on a
## lock cannot keep the quit from ending.

when defined(windows):
  import std/[atomics, dynlib]
  from std/winlean import Handle, INFINITE, WAIT_OBJECT_0, GENERIC_WRITE, CREATE_ALWAYS,
    FILE_ATTRIBUTE_NORMAL, INVALID_HANDLE_VALUE, createFileW, closeHandle, createEvent,
    setEvent, waitForSingleObject, getCurrentProcess, terminateProcess

  type
    # dbghelp.h packs its structures to 4 bytes.
    DumpException {.packed.} = object
      ## `MINIDUMP_EXCEPTION_INFORMATION`.
      threadId: uint32
      pointers: pointer ## `EXCEPTION_POINTERS*`
      clientPointers: int32

    DumpCallbackInput {.packed.} = object
      ## `MINIDUMP_CALLBACK_INPUT` up to the thread id of its union.
      processId: uint32
      process: Handle
      kind: uint32
      threadId: uint32

    DumpCallback = proc (param: pointer; input: ptr DumpCallbackInput;
      output: pointer): int32 {.stdcall, gcsafe, raises: [].}

    DumpCallbackInformation {.bycopy.} = object
      ## `MINIDUMP_CALLBACK_INFORMATION`.
      routine: DumpCallback
      param: pointer

    ThreadStart = proc (arg: pointer): uint32 {.stdcall, gcsafe, raises: [].}
    MiniDumpWriteDumpFn = proc (process: Handle; pid: uint32; file: Handle; kind: uint32;
      exception: ptr DumpException; user: pointer;
      callback: ptr DumpCallbackInformation): int32 {.stdcall, gcsafe, raises: [].}

    Stage = enum
      ## Who owns the dumper thread: nobody yet, the first fault, or the disarm.
      ## Read only while there is a dumper thread: with none, `armed` (the
      ## default) readies nothing.
      armed, dumping, disarmed

    DumpEnd* = enum
      ## What became of a fault's dump: written whole, failed (dbghelp or the
      ## file said no), not finished within `DumpWait`, or none was readied.
      dumpWritten, dumpFailed, dumpLate, dumpOff

  static:
    doAssert sizeof(DumpException) == 16
    when sizeof(pointer) == 8:
      doAssert offsetOf(DumpCallbackInput, threadId) == 16

  proc createThread(attributes: pointer; stackSize: uint; start: ThreadStart; arg: pointer;
    flags: uint32; id: ptr uint32): Handle {.stdcall, dynlib: "kernel32",
    importc: "CreateThread", raises: [].}
  proc resetEvent(event: Handle): int32 {.stdcall, dynlib: "kernel32", importc: "ResetEvent",
    raises: [].}
  proc getCurrentThreadId(): uint32 {.stdcall, dynlib: "kernel32",
    importc: "GetCurrentThreadId", raises: [].}
  proc getCurrentProcessId(): uint32 {.stdcall, dynlib: "kernel32",
    importc: "GetCurrentProcessId", raises: [].}
  proc sleep(ms: int32) {.stdcall, dynlib: "kernel32", importc: "Sleep", raises: [].}

  const
    IncludeThreadCallback = 3'u32
    DumpWait = 10_000'i32    ## ms a faulting thread, or the quit, waits for the dump
    Grace* = 2_000'i32
      ## ms the quit, and a second fault, wait after the dump for the thread
      ## that wrote the line to end the process, so that thread's line and the
      ## one saying the dump is missing are written. Nothing is handed on.
    DumperStack = 256 * 1024 ## dbghelp walks every thread's stack on this one
    StackSizeIsReservation = 0x10000'u32
    MiniDumpWithUnloadedModules = 0x20'u32
    MiniDumpWithThreadInfo = 0x1000'u32
    DumpKind = MiniDumpWithUnloadedModules or MiniDumpWithThreadInfo
      ## `MiniDumpNormal` plus these: threads, stacks, modules; no heap

  var
    dumpPath: WideCStringObj ## made at start: nothing is allocated at the fault
    writeDump: MiniDumpWriteDumpFn
    asked, done: Handle      ## kept for the process's life: a fault is recorded; it is written
    dumper: Handle
    dumperId: uint32
    stage: Atomic[Stage]
    dumped: Atomic[bool]     ## the dumper wrote the whole dump
    fault: pointer           ## the fault's `EXCEPTION_POINTERS`; nil for a raised signal
    faultThread: uint32

  {.push stackTrace: off, lineTrace: off, checks: off.}
  # Runs in a broken process: no frame bookkeeping, and no check that could
  # raise a Defect there.

  proc leaveDumperOut(param: pointer; input: ptr DumpCallbackInput; output: pointer): int32 {.
      stdcall.} =
    ## Keeps the dumper's own thread, which only runs dbghelp, out of the dump.
    result = int32(input.kind != IncludeThreadCallback or input.threadId != dumperId)

  proc writeFault() =
    ## The dumper thread's work after a fault: the dump.
    let file = createFileW(dumpPath, GENERIC_WRITE, 0, nil, CREATE_ALWAYS,
      FILE_ATTRIBUTE_NORMAL, 0)
    var exception = DumpException(threadId: faultThread, pointers: fault)
    var callback = DumpCallbackInformation(routine: leaveDumperOut)
    if file != INVALID_HANDLE_VALUE:
      dumped.store(writeDump(getCurrentProcess(), getCurrentProcessId(), file, DumpKind,
        if fault != nil: addr exception else: nil, nil, addr callback) != 0)
      discard closeHandle(file)

  proc waitForFault(arg: pointer): uint32 {.stdcall.} =
    ## The dumper thread: idle until a fault, or the disarm, wakes it.
    if waitForSingleObject(asked, INFINITE) == WAIT_OBJECT_0 and stage.load == dumping:
      writeFault()
    discard setEvent(done)
    result = 0

  proc dumpFault*(pointers: pointer): DumpEnd {.raises: [].} =
    ## On the thread whose fault has the line: has the dump written, with the
    ## fault's `EXCEPTION_POINTERS` (nil for a raised signal), and waits for it,
    ## at most `DumpWait`. `dumpOff` at once when no dump was readied (the arm
    ## failed or never ran) or after the disarm.
    ## A dump not written leaves its file, empty or cut short, for the next
    ## start to remove: nothing is removed here, as deleting a file takes the
    ## process heap, whose lock a fault may hold for good.
    result = dumpOff
    var expected = armed
    if dumper != 0 and stage.compareExchange(expected, dumping):
      fault = pointers
      faultThread = getCurrentThreadId()
      discard setEvent(asked)
      result =
        if waitForSingleObject(done, DumpWait) != WAIT_OBJECT_0: dumpLate
        elif dumped.load: dumpWritten
        else: dumpFailed

  proc awaitDump*() {.raises: [].} =
    ## On any other faulting thread: waits for the dump of the fault that has
    ## the line, at most `DumpWait`.
    if dumper != 0:
      discard waitForSingleObject(done, DumpWait)

  {.pop.}

proc armCrashDump*(path: string): bool =
  ## On Windows, readies a dump to `path` for the fault `faultline` writes a
  ## line for: loads dbghelp and starts the thread that will write it. Nothing
  ## is written before a fault. False, with nothing started, when dbghelp, an
  ## event or the thread could not be had, when already armed, and on other
  ## systems. Call on the main thread before the first worker starts;
  ## `disarmCrashDump` undoes it.
  result = false
  when defined(windows):
    if dumper == 0:
      if writeDump == nil:
        let dbghelp = loadLib("dbghelp.dll")
        if dbghelp != nil:
          writeDump = cast[MiniDumpWriteDumpFn](dbghelp.symAddr("MiniDumpWriteDump"))
      if asked == 0: asked = createEvent(nil, 0, 0, nil)
      if done == 0: done = createEvent(nil, 1, 0, nil)
      if writeDump != nil and asked != 0 and done != 0 and resetEvent(done) != 0:
        dumpPath = newWideCString(path)
        stage.store(armed)
        dumper = createThread(nil, DumperStack, waitForFault, nil, StackSizeIsReservation,
          addr dumperId)
        result = dumper != 0
  else:
    discard path

proc endAfterFault*() {.noreturn, raises: [].} =
  ## At a normal return that finds a fault already under way: waits for its
  ## dump at most `DumpWait`, then `Grace` in case the faulting thread ends
  ## the process first, with the fault's own code, then ends the process with
  ## exit code 1. Never returns: whatever the faulting thread holds, nothing
  ## else runs at exit. Elsewhere than on Windows it just ends with code 1.
  when defined(windows):
    if done != 0: discard waitForSingleObject(done, DumpWait)
    sleep(Grace)
    discard terminateProcess(getCurrentProcess(), 1)
  quit(QuitFailure) # not reached on Windows

proc disarmCrashDump*() {.raises: [].} =
  ## After a normal return, once no fault can have the line any more: ends the
  ## dump's thread, waiting for it at most `DumpWait`. No effect when not
  ## armed or when a dump was asked for (that fault had the line, and
  ## `endAfterFault` ends the process instead).
  when defined(windows):
    if dumper != 0:
      var expected = armed
      if stage.compareExchange(expected, disarmed):
        discard setEvent(asked) # the thread sets `done` and ends without writing
        discard waitForSingleObject(dumper, DumpWait)
        discard closeHandle(dumper)
        dumper = 0
