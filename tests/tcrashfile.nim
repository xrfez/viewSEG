## Separate binary: launches itself with and without an inherited standard error.
## Without redirection the child left no file. Without clean-up it left an empty
## file. Redirecting an open stream swallowed the console diagnostic.
## Skipping the redirect before a worker failure, a signal or the runtime's
## allocation failure left no report in each case.
## Reopening stderr worked after closing it here, but left no report when
## the parent supplied no standard handles at process creation.
## Accepting a failed open installed hooks without a file. Skipping cleanup
## left the hooks installed after a normal return. Leaving the runtime's
## message writer alone left an empty file after a nil store.
## The Windows cases below run under wine with a cross-built test (docs/windows.md).
## Without the fault's line (platform/faultline.nim) a nil store on a worker,
## a stack overflow on either thread, an in-page error and a fault under the
## heap or loader lock left an empty file, a console run said nothing of a
## worker's fault, and a main-thread fault, a raised signal and an abort left
## only Nim's line ("workerfault: " and the like). Without the claim a second
## fault wrote a second line ("nested: 2 lines"). With the line's handle closed
## whatever the claim, the file was removed under a fault in progress
## ("quitfault: exit 8"). Without the closed state a later filter calling
## through wrote into a file opened after the close ("latefilter: other file").
## Without putting back a filter installed over the line's, that filter was
## dropped ("latefilter: lost"), and the tray's signal handler likewise
## ("latesignal"). Without the disarm the filter and the signal handlers stayed
## installed after a normal return (exit 10). Arming with no handle installed
## them anyway ("failed open changed the runtime hooks"); arming twice was not
## refused ("armed twice").
## Without the crash dump (platform/crashdump.nim) a fault left no `.dmp`
## ("no dump"). Writing the dump without its exception (as for an abort)
## failed the dump reader on every fault; asking for the whole memory failed
## its size bound.
## With the quit returning while a fault had the line (the cleanup before the
## quit rule), a worker faulting with the heap lock as the program quit did
## not end ("quitlocked did not end by itself"); without the quit's end the
## crash file was removed under the fault ("quitfault: exit 8", "piped
## quitfault: exit 8"); without the quit's wait for the dump the line saying
## it is missing was never written ("quitlocked: no dump").
## Without the faulting thread ending the process after the dump step, not only
## when that step is late, a main-thread fault is handed on and the next start
## quotes Nim's "SIGSEGV: Illegal storage access" after the fault's line
## (checkWarning under wine: "fault: @[...main thread 800 — SIGSEGV: Illegal
## storage access...]"). A worker faulting while another thread holds the heap
## lock was handed on and never ended ("heapheld did not end by itself").
## Without the second fault ending the process after the dump (it returned
## true, so the previous filter or handler ran), two workers faulting
## together, or a signal after another fault claimed the line, write HANDED
## while the first end waits: "handed: HANDED", "handedsignal: HANDED".
## With a second fault ending the process as soon as its wait for the dump
## returned, not after a grace, eight workers faulting at once with no dump
## readied left an empty crash file under wine ("manydumpoff run 1: ", in
## each of three runs). With the line's writer asking for a dump whose thread
## was never started, the same eight workers with dbghelp.dll not found left
## only the line ("manynodbghelp run 1: "), and with the dump never
## armed the line said "not finished within 10 s" ("manyunarmed run 1: ").
## Without the crash file's text and the dump's size in that message, a child
## that did not end said only "did not end by itself". Without the worker
## saying it runs before the holder takes the heap lock, a holder that locked
## while the worker was still starting left it stuck before its fault.
## Without the holder's timeout ending the process, a worker that never starts
## still quit 7 only when main's wait expired, racing the parent's kill
## ("worker that never starts: ended=true code=7 in 20069 ms").
## Windows' own job runs this test too: the "heapheld" and "quitlocked" runs
## are the check that the dump cannot leave the program hanging there.
## With the faulting thread removing the file of a dump not finished in time
## (a `DeleteFileW`, which takes the process heap), a worker that faulted with
## the loader lock never ended once a third thread had taken the heap and
## asked for that lock ("heaplater did not end by itself", under wine).
## A worker faulting while the loader lock is held leaves, under wine, a dump
## not finished in time, and the next start quotes the crash file's
## "No crash dump: not finished within 10 s" and removes the file the fault
## left ("latedump"; that removal is seen to fail in tcrashlogs). Without quoting
## that line, the next start named the unfinished dump ("latequote named an
## unfinished dump"); without requiring the dump to hold data, it named an
## empty one ("empty named an empty dump").
## Without the main thread's note of its exception, a signal handler called
## directly during a nil store, as MinGW-w64's start-up code does, said
## "translated: Fault: signal SIGSEGV raised". Without the note's checksum a
## later raise after a recovered access violation read its line from stack
## used again since ("handled: Fault: unknown exception"). Taking a note on a
## worker gave a raise on the main thread the worker's live fault
## ("workernoted"); using the note on any thread gave a worker's raise the
## main thread's ("mainnoted").
## Without the stack faultline has each thread keep for the handlers of its
## overflow (`SetThreadStackGuarantee`), the main thread kept none once armed
## ("reserve child failed 12"), and without the thread callback a worker kept
## none ("reserve child failed 13"). Linked with MinGW ld's default stack reserve
## (`-Wl,--stack,2097152` in place of config.nims' 16 MiB) a worker's reserve was
## a page past Nim's commit, with no guard page left ("reserve child failed 14").
## A worker's overflow must say Windows' stack overflow code: with
## "workeroverflow" made to raise a write in its stack reserve instead, its runs
## failed ("the file lacks the expected line", under wine).
## An overflow through frames of 4 KiB
## ("deepoverflow", "workerdeepoverflow") leaves the handlers only that kept
## stack; it runs on Windows itself: wine 8.0 raises the overflow within two
## pages of the stack's end whatever the thread keeps, and there the main thread
## never ended and a worker ended with exit code 1, both with no line. The
## overflows run 20 times each, as one that does not fit may fail only now and
## then (Windows' own job lost the line of "overflow" in some runs). Zig's probe
## touches every page, so under wine a 16 KiB frame that lands in the last page
## leaves the handler nothing and the child never ends. `wineOverflow` shifts
## that landing; real Windows keeps 32 KiB and is not shifted.
## Without the stack reserve rule a write that faulted in a worker's own stack
## reserve, as Windows reports a worker's stack overflow when no guard page is
## left (a stack no larger than Nim's commit), said only
## "access violation" ("stackreserve"); without its upper bound a write just
## above the stack said "stack overflow" ("stacktop"), and without its lower
## bound so did a worker's nil store ("fault unsaid", the inherited file).
## Every mode runs in up to three forms: "desktop-" with no standard handles
## (Explorer), "console-" with standard error a file (a redirected console),
## and plain with standard error the pipe the test reads (an agent's
## `--mcp-call`). Only the first makes a crash file; the others must leave the
## same words in the standard error they were given.
## Every mode of the list runs and is checked, whatever the earlier ones did.
## A failed check is kept as one block of the failure list (the mode, what was
## expected, the exit code, the crash file whole or "no file", the child's
## output when the run has a pipe), and the test fails once at the end with
## every block. The real faults come first in the list and the four imitations
## (translated, handled, mainnoted, workernoted) last, so the first block of a
## log is the one a user's own fault would show. A child still running after
## EndsWithin ms is ended by the test and its run is reported as "did not end".

import std/[assertions, monotimes, os, osproc, streams, strutils, tempfiles, times]
import viewSEG/core/crashlogs
import viewSEG/platform/crashfile
when defined(windows):
  from std/winlean import setStdHandle, STD_ERROR_HANDLE

const NilStore = "Fault: access violation writing address 0x0000000000000000 " &
  "(exception 0xC0000005) at 0x"
  ## the start of the line platform/faultline writes for a nil store

const
  StackOverflowCode = "(exception 0xC00000FD) at 0x"
    ## a stack overflow as Windows raises it while a guard page is left, as on
    ## every thread of a build with config.nims' stack reserve, and as wine does
  StackReserveWrite = " in the thread's stack reserve (exception 0xC0000005) at 0x"
    ## a worker's stack overflow as Windows reports it with no guard page left

const
  Repeated = ["overflow", "workeroverflow", "deepoverflow", "workerdeepoverflow"]
    ## modes whose plain form runs `Repeats` times
  Repeats = 20

const EndsWithin = 20_000'i32
  ## ms a child has to end by itself, else the test ends it: a dump under wine
  ## takes a few seconds

type
  Child = object
    ## One run of this program as a child.
    ended: bool    ## false when the test ended the child after `EndsWithin` ms
    code: int      ## its exit code; -1 when it was ended
    output: string ## its standard output and error together

  Drain = ref object
    stream: Stream
    text: string

proc drain(d: Drain) {.thread.} =
  var line: string
  while d.stream.readLine(line):
    d.text.add line & "\n"

proc runChild(args: seq[string]): Child =
  ## Runs this program with `args`. A thread reads its output while it runs, so
  ## a child that writes much cannot block on a full pipe; a child still running
  ## after `EndsWithin` ms is ended.
  let process = startProcess(getAppFilename(), args = args, options = {poStdErrToStdOut})
  let reader = Drain(stream: process.outputStream)
  var thread: Thread[Drain]
  createThread(thread, drain, reader)
  var waited = 0
  while process.peekExitCode == -1 and waited < EndsWithin.int:
    sleep(10)
    waited += 10
  result.ended = process.peekExitCode != -1
  if not result.ended:
    process.kill()
  result.code = process.waitForExit()
  if not result.ended:
    result.code = -1
  joinThread(thread)
  process.close()
  result.output = reader.text

proc leftBehind(session: string; output = ""): string =
  ## What a child that did not end left: the crash file's text, cut to a few
  ## hundred bytes, and the dump's size. A missing file is "no crash file" or
  ## "no dump", so a red run names which way the child stuck. A run with a
  ## pipe writes its line to the pipe, not to a crash file: with no crash file
  ## the text is the `output` it captured (the line and its dump sentence), cut
  ## the same way.
  const Kept = 400
  let crash = session.changeFileExt("crash")
  let dump = session.changeFileExt("dmp")
  var text = "no crash file"
  if fileExists(crash):
    let whole = readFile(crash)
    text = if whole.len > Kept: whole[0 ..< Kept] else: whole
    if text.len == 0: text = "0 bytes"
  elif output.len > 0:
    text = "output: " & (if output.len > Kept: output[0 ..< Kept] else: output)
  let dumpText = if fileExists(dump): $getFileSize(dump) & " bytes" else: "no dump"
  result = text & "; " & dumpText

proc checkLeftBehind(dir: string) =
  ## The words a stuck child is named by. No live child: the files are planted.
  let session = dir / "left.log"
  doAssert leftBehind(session) == "no crash file; no dump", leftBehind(session)
  writeFile(session.changeFileExt("crash"), "")
  doAssert leftBehind(session) == "0 bytes; no dump", leftBehind(session)
  let long = 'x'.repeat(401)
  writeFile(session.changeFileExt("crash"), long)
  writeFile(session.changeFileExt("dmp"), "MDMP")
  doAssert leftBehind(session) == long[0 ..< 400] & "; 4 bytes", leftBehind(session)
  removeFile(session.changeFileExt("crash"))
  # A pipe run: no crash file, the captured output stands in, cut to 400 bytes.
  let said = "Fault: nil store\nNo crash dump: not finished within 10 s\n"
  doAssert leftBehind(session, said) == "output: " & said & "; 4 bytes", leftBehind(session, said)
  doAssert leftBehind(session, long) == "output: " & long[0 ..< 400] & "; 4 bytes",
    leftBehind(session, long)
  removeFile(session.changeFileExt("dmp"))
  doAssert leftBehind(session, said) == "output: " & said & "; no dump", leftBehind(session, said)

proc report(mode, expected, path, exitText, output, problem: string): string =
  ## The block one failed mode adds to the failure list: what failed, what was
  ## expected, the exit code, the crash file (or redirected file) whole and the
  ## child's output.
  result = "mode " & mode & " failed: " & problem & "\n" &
    "  expected: " & (if expected.len > 0: expected else: "no crash file") & "\n" &
    "  exit code: " & exitText & "\n"
  if fileExists(path):
    result.add "  file " & path.extractFilename & ":\n" &
      readFile(path).strip(trailing = true).indent(4) & "\n"
  else:
    result.add "  file " & path.extractFilename & ": no file\n"
  result.add "  output: " &
    (if output.len > 0: "\n" & output.strip(trailing = true).indent(4) else: "none") & "\n"

when defined(windows) and not defined(console):
  import system {.all.} # call the runtime's failure path without exhausting memory
  from std/sequtils import keepItIf
  from std/winlean import STARTUPINFO, STARTF_USESTDHANDLES, PROCESS_INFORMATION, createProcessW,
    closeHandle, terminateProcess, waitForSingleObject, WAIT_OBJECT_0, getExitCodeProcess,
        getStdHandle, writeFile,
    STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, Handle, setHandleInformation, HANDLE_FLAG_INHERIT,
    createEvent, setEvent, createFileW, GENERIC_WRITE, FILE_SHARE_READ, CREATE_ALWAYS,
    FILE_ATTRIBUTE_NORMAL, INVALID_HANDLE_VALUE
  from viewSEG/platform/faultline import armFaultLine, disarmFaultLine, faultUnderWay,
    OverflowReserve
  from viewSEG/platform/crashdump import disarmCrashDump
  from viewSEG/platform/trayguard import guardFatalSignals, guardUnhandled

  type
    ExceptionRecord {.importc: "EXCEPTION_RECORD", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionCode: uint32
    ExceptionPointers {.importc: "EXCEPTION_POINTERS", header: "<windows.h>",
        incompleteStruct.} = object
      ExceptionRecord: ptr ExceptionRecord
    Observer = proc (info: ptr ExceptionPointers): clong {.stdcall, gcsafe, raises: [].}
    Filter = proc (info: pointer): clong {.stdcall, gcsafe, raises: [].}
    RawStart = proc (arg: pointer): uint32 {.stdcall, gcsafe, raises: [].}
    SignalHandler = proc (sig: cint) {.noconv, gcsafe, raises: [].}

  proc AddVectoredExceptionHandler(first: culong; handler: Observer): pointer {.stdcall,
    importc, header: "<windows.h>".}
  proc raiseSignal(signal: cint): cint {.cdecl, importc: "raise", header: "<signal.h>".}
  proc c_signal(sig: cint; handler: SignalHandler): SignalHandler {.importc: "signal",
    header: "<signal.h>".}
  proc abort() {.importc, header: "<stdlib.h>".}
  var
    SIGSEGV {.importc, header: "<signal.h>".}: cint
    SIGABRT {.importc, header: "<signal.h>".}: cint
  proc setUnhandledExceptionFilter(filter: Filter): Filter {.stdcall, dynlib: "kernel32",
    importc: "SetUnhandledExceptionFilter".}
  proc rawThread(attributes: pointer; stackSize: uint; start: RawStart; arg: pointer;
    flags: uint32; id: ptr uint32): Handle {.stdcall, dynlib: "kernel32",
    importc: "CreateThread".}
  proc raiseException(code, flags, count: uint32; arguments: ptr uint) {.stdcall,
    dynlib: "kernel32", importc: "RaiseException".}
  proc setErrorMode(mode: uint32): uint32 {.stdcall, dynlib: "kernel32",
    importc: "SetErrorMode".}
  proc getProcessHeap(): Handle {.stdcall, dynlib: "kernel32", importc: "GetProcessHeap".}
  proc heapLock(heap: Handle): int32 {.stdcall, dynlib: "kernel32", importc: "HeapLock".}
  proc ldrLockLoaderLock(flags: uint32; state: pointer; cookie: ptr uint): int32 {.stdcall,
    dynlib: "ntdll", importc: "LdrLockLoaderLock".}
  proc sleepFor(ms: int32) {.stdcall, dynlib: "kernel32", importc: "Sleep".}
  proc getCurrentThreadStackLimits(low, high: ptr uint) {.stdcall, dynlib: "kernel32",
    importc: "GetCurrentThreadStackLimits".}
  proc setThreadStackGuarantee(size: ptr culong): int32 {.stdcall, dynlib: "kernel32",
    importc: "SetThreadStackGuarantee".}
  proc getModuleHandleA(name: cstring): Handle {.stdcall, dynlib: "kernel32",
    importc: "GetModuleHandleA".}
  proc getProcAddress(module: Handle; name: cstring): pointer {.stdcall, dynlib: "kernel32",
    importc: "GetProcAddress".}

  proc setDefaultDllDirectories(flags: uint32): int32 {.stdcall, dynlib: "kernel32",
    importc: "SetDefaultDllDirectories".}

  let underWine = getProcAddress(getModuleHandleA("ntdll.dll"), "wine_get_version") != nil
    ## Wine keeps one signal table for all threads; real Windows' C runtime
    ## keeps SIGSEGV, SIGILL and SIGFPE per thread (see `checkExit`).

  const
    SemNoFaultBox = 0x0002'u32 # SEM_NOGPFAULTERRORBOX: no system dialog to wait on
    LoadLibrarySearchUserDirs = 0x400'u32
      ## LOAD_LIBRARY_SEARCH_USER_DIRS: with none added, a library named alone is not found
    ByNim = ["main", "worker", "defect", "signal", "memory", "abort"]
      ## ended by Nim's own handler, with exit code 1

  var
    gate, arrived, released: Handle ## events of the multi-thread modes
    filterCalls = 0                 ## a test filter's calls; the second is thread B's
    previous: Filter                ## the filter the test filter calls through to
    handedHandle: Handle            ## side file a handed-on fault writes HANDED into

  proc say(text: string) {.nimcall, gcsafe, raises: [].} =
    var written: int32
    discard writeFile(getStdHandle(STD_OUTPUT_HANDLE), text.cstring, int32(text.len),
      addr written, nil)

  proc cleanup() {.nimcall, gcsafe, raises: [].} =
    say("tray cleanup\n") # the handler installed after the line's still runs

  proc nilStore() =
    var target {.volatile.}: ptr int = nil
    target[] = 1

  proc translate(info: ptr ExceptionPointers): clong {.stdcall.} =
    # Like a startup handler that calls the registered function directly,
    # without the CRT supplying exception pointers. The fault is still live.
    let handler = c_signal(SIGSEGV, nil)
    handler(SIGSEGV)
    result = 0

  proc recover(info: ptr ExceptionPointers): clong {.stdcall.} =
    -1 # EXCEPTION_CONTINUE_EXECUTION after RaiseException

  proc holdFault(info: ptr ExceptionPointers): clong {.stdcall.} =
    # Keeps an access violation in its dispatch while another thread raises.
    if info.ExceptionRecord.ExceptionCode == 0xC0000005'u32:
      discard setEvent(arrived)
      discard waitForSingleObject(released, EndsWithin)
    result = 0 # EXCEPTION_CONTINUE_SEARCH

  proc handledAccess() {.thread.} =
    var args = [0'u, 0x1234'u]
    raiseException(0xC0000005'u32, 0, 2, addr args[0])

  proc wildJump() {.thread.} =
    let target {.volatile.} = cast[proc () {.cdecl, gcsafe.}](1)
    target()

  proc abortWorker() {.thread.} = abort()

  proc signalWorker() {.thread.} = discard raiseSignal(SIGSEGV)

  proc gatedSignal() {.thread.} =
    discard waitForSingleObject(arrived, EndsWithin)
    discard raiseSignal(SIGSEGV)

  proc overflow[Words: static int](depth: int): int {.stackTrace: off.} =
    ## Recurses with frames of `Words` words until the stack overflows (no
    ## call depth limit: no stack trace). A frame of 16 KiB leaves the
    ## handlers what its probe skipped; one of 4 KiB leaves them only the stack
    ## the thread keeps for them.
    var frame {.volatile.}: array[Words, int]
    frame[depth mod frame.len] = depth
    result = overflow[Words](depth + 1) + frame[0]

  proc wineOverflow(): int {.noinline, stackTrace: off.} =
    ## Main-thread overflow under wine. The pad stays live across the recursion
    ## so the faulting frame is not the one in the last page. Without it the
    ## parent's "overflow" never ended under wine (8 of 8 runs); with it, it
    ## ended in 8 of 8. Under wine this checks only that the overflow ends the
    ## process with a report; it does not measure where the frame lands, so it
    ## says nothing of the handlers' stack room (Windows runs "overflow" as is).
    var pad {.volatile.}: array[4992, byte]
    pad[0] = 1
    result = overflow[2048](0) + int(pad[0])

  proc keptStack(): int =
    ## The stack the calling thread keeps for the handlers of its overflow.
    var size = 0.culong # 0 asks without changing it
    doAssert setThreadStackGuarantee(addr size) != 0
    result = int(size)

  const NimCommit = 1024 * 256 * sizeof(int) - 4096
    ## the stack Nim's `createThread` commits for a thread (std/typedthreads'
    ## `ThreadStackSize`). Windows reserves the executable's stack reserve for
    ## it, or the commit rounded up to 1 MiB when that is larger.

  var
    workerKept: int  ## `keptStack` of the latest `keptWorker`
    workerSpan: uint ## the stack limits' span of the latest `keptWorker`

  proc keptWorker() {.thread.} =
    var low, high = 0'u
    getCurrentThreadStackLimits(addr low, addr high)
    workerSpan = high - low
    workerKept = keptStack()

  proc failWorker() {.thread.} =
    raise newException(ValueError, "worker failed")

  proc faultWorker() {.thread.} = nilStore()

  proc overflowWorker() {.thread.} = discard overflow[2048](0)

  proc deepOverflowWorker() {.thread.} = discard overflow[512](0)

  proc inPageWorker() {.thread.} =
    # Raised by hand: wine cannot pull a mapped file's drive away.
    var arguments = [0'u, 0x1000'u, 0xC000000E'u] # a read, its address, the status
    raiseException(0xC0000006'u32, 0, 3, addr arguments[0])

  proc raiseWrite(address: uint) =
    var arguments = [1'u, address] # a write, its address
    raiseException(0xC0000005'u32, 0, 2, addr arguments[0])

  proc stackReserveWorker() {.thread.} =
    # Raised by hand: a worker's stack keeps its guard page (config.nims'
    # reserve, and wine's), so its overflow is 0xC00000FD. A stack committed
    # whole would report it as a write to the reserve's uncommitted end.
    var low, high = 0'u
    getCurrentThreadStackLimits(addr low, addr high)
    raiseWrite(low + 0x980)

  proc stackTopWorker() {.thread.} =
    var low, high = 0'u
    getCurrentThreadStackLimits(addr low, addr high)
    raiseWrite(high) # the first byte above the stack: not in it

  proc heapLockedWorker() {.thread.} =
    discard heapLock(getProcessHeap())
    nilStore()

  proc heapRunningWorker() {.thread.} =
    ## Says it runs: starting a thread still needs the heap, and the holder
    ## waits for this before locking.
    discard setEvent(released)
    discard waitForSingleObject(gate, EndsWithin)
    nilStore()

  proc heapHolder() {.thread.} =
    # Shorter than the parent's kill. Returning here left main's quit(7) racing
    # that kill (exit 7 at 20069 ms); the timeout itself must end the process.
    if waitForSingleObject(released, EndsWithin div 2) != WAIT_OBJECT_0: quit(7)
    discard heapLock(getProcessHeap())
    discard setEvent(arrived)
    sleepFor(60_000) # holds it until the process ends

  proc loaderLockedWorker() {.thread.} =
    var cookie = 0'u
    discard ldrLockLoaderLock(0, nil, addr cookie)
    nilStore()

  proc loaderSaidWorker() {.thread.} =
    var cookie = 0'u
    discard ldrLockLoaderLock(0, nil, addr cookie)
    discard setEvent(arrived)
    nilStore()

  proc heapThenLoader() {.thread.} =
    ## Says it runs, as a thread cannot start under the loader lock. Then, 3 s
    ## into the wait of the worker's fault for its dump, takes the process heap
    ## and asks for the loader lock, which the faulting worker never gives.
    discard setEvent(released)
    discard waitForSingleObject(arrived, EndsWithin)
    sleepFor(3000)
    discard heapLock(getProcessHeap())
    var cookie = 0'u
    discard ldrLockLoaderLock(0, nil, addr cookie)

  proc gatedWorker() {.thread.} =
    discard waitForSingleObject(gate, EndsWithin)
    nilStore()

  proc rawFault(arg: pointer): uint32 {.stdcall.} =
    nilStore()

  proc secondFault(info: pointer): clong {.stdcall.} =
    ## Installed before the line's filter: the first fault starts a second one
    ## on another thread and waits for it to arrive here too.
    inc filterCalls
    if filterCalls == 1:
      var id = 0'u32
      discard rawThread(nil, 0, rawFault, nil, 0, addr id)
      discard waitForSingleObject(arrived, EndsWithin)
    else:
      discard setEvent(arrived)
    result = 0 # EXCEPTION_CONTINUE_SEARCH

  proc heldFault(info: pointer): clong {.stdcall.} =
    ## Installed before the line's filter: the fault stays in the handlers
    ## while the main thread returns normally.
    discard setEvent(arrived)
    discard waitForSingleObject(released, EndsWithin)
    result = 0

  proc laterFilter(info: pointer): clong {.stdcall.} =
    ## Installed over the line's filter and calling through to it.
    say("later filter\n")
    result = if previous != nil: previous(info) else: 0

  proc markHanded(info: pointer): clong {.stdcall.} =
    ## Installed before the line's filter: writes HANDED if a fault is handed on.
    const text = "HANDED\n"
    var written: int32
    discard writeFile(handedHandle, text.cstring, 7, addr written, nil)
    result = 0

  proc markSignal(sig: cint) {.noconv.} =
    ## Installed before the line's handler: writes HANDED if a signal is handed on.
    const text = "HANDED\n"
    var written: int32
    discard writeFile(handedHandle, text.cstring, 7, addr written, nil)

  proc run(worker: proc () {.thread, nimcall.}) =
    var thread: Thread[void]
    createThread(thread, worker)
    joinThread(thread)

  proc launch(mode, session: string; error: Handle = 0): int32 =
    ## Runs a child with no standard handles (as Explorer does), or with
    ## `error` as its standard error; it must end by itself in `EndsWithin`.
    var startup = STARTUPINFO(cb: sizeof(STARTUPINFO).int32, dwFlags: STARTF_USESTDHANDLES,
      hStdError: error)
    var process: PROCESS_INFORMATION
    let origin = if error == 0: "desktop" else: "file"
    let command = newWideCString(quoteShellCommand([getAppFilename(), mode, session, origin]))
    doAssert createProcessW(nil, command, nil, nil, 1, 0, nil, nil, startup, process) != 0
    defer:
      discard closeHandle(process.hThread)
      discard closeHandle(process.hProcess)
    if waitForSingleObject(process.hProcess, EndsWithin) != WAIT_OBJECT_0:
      discard terminateProcess(process.hProcess, 1) # the other modes still run
      # terminateProcess does not wait: let a dump still being written finish.
      discard waitForSingleObject(process.hProcess, 5000)
      doAssert false, mode & " did not end by itself: " & leftBehind(session)
    doAssert getExitCodeProcess(process.hProcess, result) != 0

  proc checkInherited(dir: string) =
    let session = dir / "inherited.log"
    let destination = dir / "stderr.txt"
    let run = runChild(@["inherited", session])
    doAssert run.code == 1 and "main thread failed" in run.output,
      "lost pipe output: " & run.output
    doAssert not fileExists(session.changeFileExt("crash")), "redirected pipe"
    block file:
      let stream = open(destination, fmWrite)
      defer: stream.close()
      let handle = stream.getOsFileHandle
      doAssert setHandleInformation(handle, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) != 0
      doAssert launch("inherited", session, handle) == 1, "inherited: exit"
      doAssert launch("inheritedfault", dir / "filefault.log", handle) != 0,
        "inheritedfault exited 0"
    let written = readFile(destination)
    doAssert "main thread failed" in written, "lost file output"
    doAssert NilStore in written and ", worker thread " in written, "fault unsaid: " & written
    doAssert not fileExists(session.changeFileExt("crash")), "redirected file"
    doAssert not fileExists(dir / "filefault.crash"), "redirected the fault's file"
    # From a console: the line goes to the inherited stream, where Nim's would.
    let fault = dir / "inheritedfault.log"
    let said = runChild(@["inheritedfault", fault]).output
    doAssert NilStore in said and ", worker thread " in said, "unsaid fault: " & said
    doAssert not fileExists(fault.changeFileExt("crash")), "redirected the fault's stream"

  proc lineOf(text: string): string =
    ## The one fault line of a crash file, checked whole.
    result = ""
    for line in text.splitLines:
      if line.startsWith("Fault: "):
        doAssert result.len == 0, $text.count("Fault: ") & " lines: " & text
        result = line
    doAssert result.len > 0 and " image base 0x" in result and
      (result.endsWith(" thread " & result.split(' ')[^1])), "no whole line: " & text

  proc le(data: string; at, size: int): uint64 =
    ## The little-endian number of `size` bytes at `at` in a dump.
    doAssert at >= 0 and at + size <= data.len, "dump cut short at " & $at
    result = 0
    for i in countdown(size - 1, 0): result = (result shl 8) or uint64(data[at + i])

  proc checkDump(path, mode, line: string) =
    ## What a dump reader needs, by the minidump format: the header, a stream
    ## directory inside the file, a thread list holding the thread the fault's
    ## `line` names with a stack, and the exception the line names on that
    ## thread (none for a signal without one). The dump is then removed, so
    ## the next run of the same session is checked on its own.
    const
      ThreadListStream = 3
      ExceptionStream = 6
      Memory64ListStream = 9 # only a dump of the whole memory has it
    doAssert fileExists(path), mode & ": no dump"
    let data = readFile(path)
    removeFile(path)
    let overflow = line.startsWith("Fault: stack overflow")
    # Small: stacks, not memory. An overflowed stack is whole (16 MiB reserved).
    let bound = (if overflow: 24 else: 8) * 1024 * 1024
    doAssert data.len in 1024 .. bound, mode & ": dump of " & $data.len & " bytes"
    doAssert le(data, 0, 4) == 0x504D444D'u64 and (le(data, 4, 4) and 0xFFFF) == 0xA793,
      mode & ": not a minidump"
    let thread = uint64(parseInt(line.split(' ')[^1]))
    let code =
      if " (exception 0x" in line: fromHex[uint64](line.split(" (exception 0x")[1][0 .. 7])
      else: 0'u64
    let streams = int(le(data, 8, 4))
    let directory = int(le(data, 12, 4))
    var threads, exceptionThread, exceptionCode = 0'u64
    var stacked = false
    for i in 0 ..< streams:
      let entry = directory + 12 * i
      let (kind, size, at) = (le(data, entry, 4), int(le(data, entry + 4, 4)),
        int(le(data, entry + 8, 4)))
      doAssert at + size <= data.len, mode & ": stream past the end"
      case kind
      of ThreadListStream:
        threads = le(data, at, 4)
        for t in 0 ..< int(threads):
          let record = at + 4 + 48 * t # MINIDUMP_THREAD
          let (stackSize, stackAt) = (int(le(data, record + 32, 4)), int(le(data, record + 36, 4)))
          doAssert stackAt + stackSize <= data.len, mode & ": stack past the end"
          if le(data, record, 4) == thread: stacked = stackSize > 0
      of ExceptionStream:
        exceptionThread = le(data, at, 4)
        exceptionCode = le(data, at + 8, 4)
      of Memory64ListStream:
        doAssert false, mode & ": the whole memory was dumped"
      else:
        discard
    # Wine 8.0 leaves out a thread whose whole stack overflowed (the danger build's).
    doAssert stacked or overflow, mode & ": no stack of thread " & $thread & " in " & $threads
    doAssert threads >= (if ", worker thread " in line: 2'u64 else: 1'u64), mode & ": threads"
    doAssert exceptionCode == code and exceptionThread == (if code == 0: 0'u64 else: thread),
      mode & ": exception " & exceptionCode.toHex & " on " & $exceptionThread

  proc checkExit(mode, path, expected: string; code: int; said = "") =
    ## Checks one run of `mode`, whose crash file is `path`. A desktop- run has
    ## no standard error and must leave its words in that file; any other run
    ## keeps the standard error it was given, which received `said`.
    let desktop = mode.startsWith("desktop-")
    let base = mode.split('-')[^1]
    var text = said
    if desktop and fileExists(path): text = readFile(path)
    if expected.len > 0 and base == "workersignal" and not underWine:
      # Real Windows: the C runtime keeps the actions of SIGSEGV, SIGILL and
      # SIGFPE per thread, and a new thread starts with the defaults, so a
      # worker's raise ends the process with exit code 3 before any handler.
      # Under wine the table is shared and the line names the signal.
      doAssert code == 3, mode & ": exit " & $code
      doAssert "Fault: " notin text, mode & ": " & text
      doAssert not fileExists(path.changeFileExt("dmp")), mode & ": a dump without a line"
    elif expected.len > 0:
      if base in ByNim:
        doAssert code == 1, "unexpected exit for " & mode & " " & $code
      else: # ended by the system
        doAssert code != 0, mode & " exited 0"
      doAssert fileExists(path) == desktop,
        (if desktop: "missing crash file for " else: "redirected ") & mode
      doAssert expected in text and ("ordinary diagnostic" in text) != desktop,
        "the file lacks the expected line or the diagnostic"
      if expected.startsWith("Fault: "):
        doAssert "SIGSEGV: Illegal storage access" notin text, mode & " handed on: " & text
        let line = lineOf(text)
        let worker = base notin ["fault", "signal", "abort", "overflow", "deepoverflow",
          "jump", "translated", "handled", "workernoted"]
        doAssert (", worker thread " in line) == worker, mode & ": " & line
        if line.startsWith("Fault: stack overflow"):
          doAssert StackOverflowCode in line or StackReserveWrite in line, mode & ": " & line
        # Under a lock dbghelp needs, the line may say the dump is missing.
        if base notin ["heaplock", "loaderlock"] or "\nNo crash dump: " notin text:
          checkDump(path.changeFileExt("dmp"), mode, line)
      else:
        doAssert not fileExists(path.changeFileExt("dmp")), mode & ": a dump without a line"
    else:
      doAssert code == 0, mode & " child failed " & $code
      doAssert not fileExists(path), "crash file after a clean exit"
      doAssert not fileExists(path.changeFileExt("dmp")), "dump after a clean exit"

  const QuitEndsWithin = 17 ## s: the quit's dump wait (10), its grace (2) and 5 for wine

  proc checkEnds(dir, mode: string; within: int; late = false) =
    ## A child that faults while a lock is held: started from Explorer (the
    ## crash file) and with a pipe (an agent's), it ends by itself within
    ## `within` s with a code that is not 0, and leaves the fault's line and
    ## either the dump or the line saying it is missing. `late`: under wine,
    ## where dbghelp waits for the loader lock, that line says the dump was
    ## not finished in time.
    for desktop in [true, false]:
      let session = dir / ((if desktop: "desktop-" else: "") & mode & ".log")
      let start = getMonoTime()
      var code = 0
      var text = ""
      if desktop:
        code = launch(mode, session)
        text = readFile(session.changeFileExt("crash"))
      else:
        let run = runChild(@[mode, session])
        doAssert run.ended, mode & " did not end by itself: " &
          leftBehind(session, run.output)
        (code, text) = (run.code, run.output)
      let took = (getMonoTime() - start).inSeconds
      doAssert took < within, mode & " took " & $took & " s"
      doAssert code notin [0, 7, 11], mode & ": exit " & $code
      let line = lineOf(text)
      doAssert NilStore in line, mode & ": " & text
      if "\nNo crash dump: " notin text:
        checkDump(session.changeFileExt("dmp"), mode, line)
      if late and underWine:
        doAssert "\nNo crash dump: not finished within 10 s\n" in text, mode & ": " & text

  proc checkNeverStarts(dir: string) =
    ## A worker that never signals must exit 7 from the holder's shorter wait,
    ## before the parent's kill, on the pipe and from Explorer.
    const bound = (EndsWithin div 2 + 3_000).int64
    block pipe:
      let session = dir / "nostart.log"
      let start = getMonoTime()
      let run = runChild(@["nostart", session])
      let took = (getMonoTime() - start).inMilliseconds
      doAssert run.ended and run.code == 7 and took < bound,
        "worker that never starts: ended=" & $run.ended & " code=" & $run.code &
        " in " & $took & " ms: " & leftBehind(session, run.output)
    block desktop:
      let session = dir / "desktop-nostart.log"
      let start = getMonoTime()
      let code = launch("nostart", session)
      let took = (getMonoTime() - start).inMilliseconds
      doAssert code == 7 and took < bound,
        "desktop worker that never starts: exit " & $code & " in " & $took & " ms: " &
        leftBehind(session)

  proc checkHeld(dir: string) =
    ## A fault in the handlers while the run returns normally: the file keeps
    ## its line and the system ends the process.
    let session = dir / "quitfault.log"
    let code = launch("quitfault", session)
    doAssert code notin [0, 7, 8, 9], "quitfault: exit " & $code
    let line = lineOf(readFile(session.changeFileExt("crash")))
    doAssert NilStore in line, "quitfault: " & line
    checkDump(session.changeFileExt("dmp"), "quitfault", line)
    # With a pipe (an agent's run) the quit ends the process too.
    let piped = runChild(@["quitfault", dir / "piped-quitfault.log"])
    doAssert piped.ended and piped.code notin [0, 7, 8, 9], "piped quitfault: exit " & $piped.code
    checkDump(dir / "piped-quitfault.dmp", "piped quitfault", lineOf(piped.output))
    let nested = dir / "nested.log"
    doAssert launch("nested", nested) != 0, "nested exited 0"
    let text = readFile(nested.changeFileExt("crash"))
    doAssert text.count("Fault: ") == 1, "nested: " & $text.count("Fault: ") & " lines"
    doAssert NilStore in lineOf(text) and text.endsWith("\n"), "nested: " & text
    checkDump(nested.changeFileExt("dmp"), "nested", lineOf(text))

  proc checkLate(dir: string) =
    ## Faults after the crash file was closed: nothing written, the program
    ## still ends by itself, and a filter installed later keeps calling.
    let late = dir / "latefault.log"
    doAssert launch("latefault", late) notin [0, 10], "latefault"
    doAssert not fileExists(late.changeFileExt("crash")), "crash file after the close"
    doAssert not fileExists(late.changeFileExt("dmp")), "latefault: dump after the close"
    doAssert readFile(late.changeFileExt("other")).len == 0, "latefault: other file"
    let filtered = dir / "latefilter.log"
    let said = runChild(@["latefilter", filtered])
    doAssert said.code notin [0, 10], "latefilter: exit " & $said.code
    doAssert "later filter" in said.output, "latefilter: lost: " & said.output
    doAssert "Fault: " notin said.output and readFile(filtered.changeFileExt("other")).len == 0,
      "latefilter: other file"
    doAssert not fileExists(filtered.changeFileExt("crash")), "crash file after the close"
    let signal = dir / "latesignal.log"
    let late2 = runChild(@["latesignal", signal])
    doAssert late2.code == 1 and "tray cleanup" in late2.output and
      "Fault: " notin late2.output, "latesignal: " & $late2.code & " " & late2.output

  proc noRedirect(path: string; diagnostics: var bool): CloseCrash {.nimcall.} = nil

  proc checkNotHanded(dir, mode: string) =
    ## Two faults, the second while the first end waits. A handler installed
    ## before the line writes HANDED if that fault is handed on. The process
    ## must end by itself, with one fault line and no HANDED. A signal's second
    ## fault ends with code 1 (no exception); the thread that wrote the line
    ## would have ended with the access violation.
    for desktop in [true, false]:
      let session = dir / ((if desktop: "desktop-" else: "") & mode & ".log")
      let mark = session.changeFileExt("handed")
      var ended = true
      var code = 0
      var text = ""
      try:
        if desktop:
          code = int(launch(mode, session))
          let crash = session.changeFileExt("crash")
          if fileExists(crash): text = readFile(crash)
        else:
          let run = runChild(@[mode, session])
          ended = run.ended
          code = run.code
          text = run.output
      except AssertionDefect as e:
        ended = false
        text = e.msg
      let label = (if desktop: "desktop-" else: "") & mode
      doAssert fileExists(mark), mode & ": no side file"
      doAssert "HANDED" notin readFile(mark), mode & ": HANDED"
      doAssert ended and code != 0, label & " did not end: " & text
      doAssert text.count("Fault: ") == 1, label & ": " & $text.count("Fault: ") &
        " lines: " & text
      doAssert NilStore in text, label & ": " & text
      doAssert "SIGSEGV: Illegal storage access" notin text, label & " handed on: " & text
      if mode == "handedsignal":
        doAssert (code and 0xFF) == 1, label & ": exit " & $code

  proc checkManyFaults(dir: string) =
    ## Eight workers fault at once with no dump readied: disarmed, its arm
    ## failed as dbghelp.dll could not be loaded, or never armed. The thread
    ## that wrote the line ends the process before the others, so every run's
    ## crash file holds that line and the one saying why there is no dump.
    for mode in ["manydumpoff", "manynodbghelp", "manyunarmed"]:
      for i in 1 .. Repeats:
        let session = dir / (mode & "-" & $i & ".log")
        let code = launch(mode, session)
        let crash = session.changeFileExt("crash")
        let text = if fileExists(crash): readFile(crash) else: "no file"
        let label = mode & " run " & $i
        doAssert code != 0, label & ": exit 0"
        doAssert text.count("Fault: ") == 1 and NilStore in text, label & ": " & text
        doAssert "No crash dump: none was readied at start" in text, label & ": " & text

  proc checkWarning(dir: string) =
    ## The next start quotes the line, alone or before Nim's own.
    for (mode, after) in [("workerfault", ""), ("fault", "")]:
      let sub = dir / ("next-" & mode)
      createDir(sub)
      discard launch(mode, sub / "viewSEG-20261215-000001-1.log")
      let line = lineOf(readFile(sub / "viewSEG-20261215-000001-1.crash"))
      let notes = startCrashLog(sub / "viewSEG-20261215-000002-2.log", noRedirect)
      finishCrashLog()
      doAssert notes.len == 1 and notes[0].text.endsWith(" — " & line & after &
        " Crash dump: " & sub / "viewSEG-20261215-000001-1.dmp"), mode & ": " & $notes

  proc checkLateDump(dir: string) =
    ## A fault while the loader lock is held. Under wine the dump does not
    ## finish, and the faulting thread leaves its file: the next start quotes
    ## the crash file's line instead of naming a dump, and removes that file.
    ## Where the dump is written, the next start names it.
    let sub = dir / "late"
    createDir(sub)
    let session = sub / "viewSEG-20261215-000003-1.log"
    let code = launch("latedump", session)
    let crash = session.changeFileExt("crash")
    let text = readFile(crash)
    let dump = session.changeFileExt("dmp")
    doAssert code != 0, "latedump: exit " & $code
    doAssert NilStore in text, "latedump: " & text
    let notes = startCrashLog(sub / "viewSEG-20261215-000004-2.log", noRedirect)
    finishCrashLog()
    doAssert notes.len == 1, "latedump: " & $notes
    if "\nNo crash dump: not finished within 10 s\n" in text:
      doAssert not fileExists(dump), "latedump: the next start left the unfinished dump"
      doAssert "No crash dump: not finished within 10 s" in notes[0].text,
        "latedump: " & $notes
      doAssert "Crash dump:" notin notes[0].text,
        "latedump named an unfinished dump: " & $notes
    else:
      checkDump(dump, "latedump", lineOf(text))
      doAssert notes[0].text.endsWith(" Crash dump: " & dump), "latedump: " & $notes
    let piped = runChild(@["latedump", sub / "viewSEG-20261215-000005-3.log"])
    doAssert piped.ended and piped.code != 0, "latedump pipe: exit " & $piped.code

proc nilRedirect(path: string; diagnostics: var bool): CloseCrash {.nimcall.} = nil

proc checkUnfinished(dir: string) =
  ## The next start names a dump only when the file holds data and the crash
  ## file does not say it is missing. Otherwise it quotes that line.
  proc one(sub, crashText, dump: string; writeDump: bool): string =
    let folder = dir / sub
    createDir(folder)
    let crash = folder / "viewSEG-20261215-000010-1.crash"
    writeFile(crash, crashText)
    if writeDump: writeFile(crash.changeFileExt("dmp"), dump)
    let notes = startCrashLog(folder / "viewSEG-20261215-000011-2.log", nilRedirect)
    finishCrashLog()
    doAssert notes.len == 1, sub & ": " & $notes
    notes[0].text

  let fault = "Fault: access violation writing address 0x0\n"
  let late = "No crash dump: not finished within 10 s"
  let failed = "No crash dump: dbghelp could not write it"
  let quoted = one("latequote", fault & late & "\n", "", true)
  doAssert late in quoted, "latequote: " & quoted
  doAssert "Crash dump:" notin quoted, "latequote named an unfinished dump: " & quoted
  let failedNote = one("failedquote", fault & failed & "\n", "MDMP", true)
  doAssert failed in failedNote and "Crash dump:" notin failedNote,
    "failedquote: " & failedNote
  let empty = one("empty", fault, "", true)
  doAssert "Crash dump:" notin empty, "empty named an empty dump: " & empty
  let named = one("named", fault, "MDMP", true)
  doAssert named.endsWith(" Crash dump: " & dir / "named" /
    "viewSEG-20261215-000010-1.dmp"), "named: " & named

proc child(mode, session: string) =
  if mode == "hang": # a child that never ends: the test ends it after EndsWithin ms
    sleep(60_000)
  when defined(windows):
    if paramCount() == 3 and paramStr(3) == "desktop":
      when not defined(console):
        for stream in [STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE]:
          if getStdHandle(stream) != 0: quit(4)
    elif mode in ["latefilter", "latesignal"]: # no line may reach a standard error
      stderr.close()
      doAssert setStdHandle(STD_ERROR_HANDLE, 0) != 0
    let writer = errorMessageWriter
    let memory = outOfMemHook
    when not defined(console):
      discard setErrorMode(SemNoFaultBox)
      gate = createEvent(nil, 1, 0, nil)
      arrived = createEvent(nil, 1, 0, nil)
      released = createEvent(nil, 1, 0, nil)
      if mode == "nested": discard setUnhandledExceptionFilter(secondFault)
      if mode == "quitfault": discard setUnhandledExceptionFilter(heldFault)
      if mode in ["handed", "handedsignal"]:
        putEnv("VIEWSEG_FAULT_END_HOLD", "1")
        handedHandle = createFileW(newWideCString(session.changeFileExt("handed")),
          GENERIC_WRITE, FILE_SHARE_READ, nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0)
        doAssert handedHandle != 0 and handedHandle != INVALID_HANDLE_VALUE,
          mode & ": no side file"
      if mode == "handed": discard setUnhandledExceptionFilter(markHanded)
      if mode == "handedsignal": discard c_signal(SIGSEGV, markSignal)
      let filter = setUnhandledExceptionFilter(nil)
      discard setUnhandledExceptionFilter(filter)
      let segv = c_signal(SIGSEGV, nil)
      discard c_signal(SIGSEGV, segv)
  when defined(windows) and not defined(console):
    let kept = getStdHandle(STD_ERROR_HANDLE) != 0 # the line's own for the process's life
    if mode == "manynodbghelp": # the arm finds no dbghelp.dll
      doAssert setDefaultDllDirectories(LoadLibrarySearchUserDirs) != 0, mode
    if mode == "manyunarmed": # the line armed by hand: its dump is never readied
      let crash = createFileW(newWideCString(session.changeFileExt("crash")), GENERIC_WRITE,
        FILE_SHARE_READ, nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0)
      doAssert armFaultLine(crash), mode & ": not armed"
    else:
      discard startCrashLog(session, redirectCrash)
  else:
    discard startCrashLog(session, redirectCrash)
  writeDiagnostic("ordinary diagnostic")
  if mode in ["main", "inherited"]:
    raise newException(ValueError, "main thread failed")
  when defined(windows) and not defined(console):
    let guarded = mode notin ["clean", "blocked"] # the tray's handlers go over the line's
    if guarded:
      guardFatalSignals(cleanup)
      guardUnhandled(cleanup)
    case mode
    of "worker": run(failWorker)
    of "defect": raise newException(AssertionDefect, "main thread defect")
    of "translated":
      doAssert AddVectoredExceptionHandler(0, translate) != nil
      nilStore()
    of "handled":
      doAssert AddVectoredExceptionHandler(0, recover) != nil
      handledAccess()
      discard raiseSignal(SIGSEGV)
    of "mainnoted": # a worker raises while the main thread's fault is live
      doAssert AddVectoredExceptionHandler(0, holdFault) != nil
      var thread: Thread[void]
      createThread(thread, gatedSignal)
      nilStore()
    of "workernoted": # the main thread raises while a worker's fault is live
      doAssert AddVectoredExceptionHandler(0, holdFault) != nil
      var thread: Thread[void]
      createThread(thread, faultWorker)
      discard waitForSingleObject(arrived, EndsWithin)
      discard raiseSignal(SIGSEGV)
    of "jump": wildJump()
    of "workerjump": run(wildJump)
    of "workerabort": run(abortWorker)
    of "workersignal": run(signalWorker)
    of "signal": discard raiseSignal(SIGSEGV)
    of "fault": nilStore()
    of "memory": raiseOutOfMem()
    of "abort": abort()
    of "workerfault", "inheritedfault", "nested": run(faultWorker)
    of "overflow":
      if underWine: discard wineOverflow()
      else: discard overflow[2048](0)
    of "workeroverflow": run(overflowWorker)
    of "deepoverflow": discard overflow[512](0)
    of "workerdeepoverflow": run(deepOverflowWorker)
    of "stackreserve": run(stackReserveWorker)
    of "stacktop": run(stackTopWorker)
    of "inpage": run(inPageWorker)
    of "heaplock": run(heapLockedWorker)
    of "loaderlock", "latedump": run(loaderLockedWorker)
    of "together":
      var threads: array[2, Thread[void]]
      for t in threads.mitems: createThread(t, gatedWorker)
      sleepFor(100)
      discard setEvent(gate)
      joinThreads(threads)
    of "handed":
      var threads: array[2, Thread[void]]
      for t in threads.mitems: createThread(t, gatedWorker)
      sleepFor(100)
      discard setEvent(gate)
      joinThreads(threads)
    of "handedsignal":
      var thread: Thread[void]
      createThread(thread, faultWorker)
      let start = getMonoTime()
      while not faultUnderWay() and (getMonoTime() - start).inMilliseconds < 5_000:
        sleepFor(10)
      if not faultUnderWay(): quit(7)
      discard raiseSignal(SIGSEGV)
      joinThread(thread)
    of "manydumpoff", "manyunarmed", "manynodbghelp":
      # eight workers fault at once with no dump readied
      if mode == "manydumpoff": disarmCrashDump()
      var threads: array[8, Thread[void]]
      for t in threads.mitems: createThread(t, gatedWorker)
      sleepFor(100)
      discard setEvent(gate)
      joinThreads(threads)
    of "quitlocked": # the quit meets a dump stuck behind the faulting worker's heap lock
      discard setErrorMode(SemNoFaultBox)
      var thread: Thread[void]
      createThread(thread, heapLockedWorker)
      sleepFor(1000)
      finishCrashLog()
      quit(11)
    of "heapheld": # a worker faults while another thread holds the heap lock
      var worker, holder: Thread[void]
      createThread(worker, heapRunningWorker) # made first: a new thread needs the heap
      createThread(holder, heapHolder) # waits until the worker runs, then locks
      if waitForSingleObject(arrived, EndsWithin) != WAIT_OBJECT_0: quit(7)
      discard setEvent(gate)
      joinThread(worker)
    of "nostart": # the worker never signals: the holder's shorter wait must exit 7
      var holder: Thread[void]
      createThread(holder, heapHolder)
      if waitForSingleObject(arrived, EndsWithin) != WAIT_OBJECT_0: quit(7)
    of "heaplater": # a worker faults with the loader lock; another thread then takes the heap
      var worker, third: Thread[void]
      createThread(third, heapThenLoader)
      if waitForSingleObject(released, EndsWithin) != WAIT_OBJECT_0: quit(7)
      createThread(worker, loaderSaidWorker)
      joinThread(worker)
    of "quitfault":
      var thread: Thread[void]
      createThread(thread, faultWorker)
      if waitForSingleObject(arrived, EndsWithin) != WAIT_OBJECT_0: quit(7)
      finishCrashLog()
      if not fileExists(session.changeFileExt("crash")): quit(8)
      discard setEvent(released)
      sleepFor(EndsWithin)
      quit(9)
    of "latesignal": # the tray's handler, installed over the line's, stays
      finishCrashLog()
      discard raiseSignal(SIGSEGV)
    of "latefault", "latefilter":
      if mode == "latefilter": previous = setUnhandledExceptionFilter(laterFilter)
      finishCrashLog()
      # Likely to reuse the crash file's handle value.
      let other = createFileW(newWideCString(session.changeFileExt("other")), GENERIC_WRITE,
        FILE_SHARE_READ, nil, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0)
      run(faultWorker)
      discard closeHandle(other)
    of "blocked":
      if errorMessageWriter != writer or outOfMemHook != memory: quit(5)
    of "reserve": # each thread keeps stack for the handlers of its overflow, past a guard page
      if keptStack() < OverflowReserve: quit(12)
      run(keptWorker)
      if workerKept < OverflowReserve: quit(13)
      # A guard page, and the kept stack, need room past what was committed.
      if workerSpan <= uint(NimCommit + OverflowReserve): quit(14)
    of "clean": # the crash file of a run without standard error is still empty
      let path = session.changeFileExt("crash")
      if fileExists(path) != (errorMessageWriter != writer): quit(2)
      if fileExists(path) and getFileSize(path) != 0: quit(3)
    else:
      discard
  finishCrashLog()
  when defined(windows):
    if errorMessageWriter != writer or outOfMemHook != memory: quit(6)
    when not defined(console):
      if not kept:
        let now = setUnhandledExceptionFilter(nil)
        discard setUnhandledExceptionFilter(now)
        let nowSegv = c_signal(SIGSEGV, nil)
        discard c_signal(SIGSEGV, nowSegv)
        if now != filter or (nowSegv != segv and not guarded): quit(10)
  if mode == "open": writeDiagnostic("still open")

proc main*() =
  ## Checks the file after the child has ended.
  if paramCount() in [2, 3]:
    child(paramStr(1), paramStr(2))
    return
  let dir = createTempDir("crash-", "")
  defer: removeDir(dir)
  checkLeftBehind(dir)
  checkUnfinished(dir)
  when defined(windows) and not defined(console):
    block arm:
      doAssert not armFaultLine(0) and not armFaultLine(INVALID_HANDLE_VALUE), "armed nowhere"
      let file = open(dir / "arm.txt", fmWrite)
      defer: file.close()
      doAssert armFaultLine(file.getOsFileHandle), "not armed"
      doAssert not armFaultLine(file.getOsFileHandle), "armed twice"
      doAssert disarmFaultLine(), "not disarmed"
    checkInherited(dir)
    let blocked = dir / "blocked.log"
    createDir(blocked.changeFileExt("crash"))
    doAssert launch("blocked", blocked) == 0, "failed open changed the runtime hooks"
    checkHeld(dir)
    checkEnds(dir, "quitlocked", QuitEndsWithin)
    checkEnds(dir, "heapheld", EndsWithin div 1000)
    checkNeverStarts(dir)
    checkEnds(dir, "heaplater", EndsWithin div 1000, late = true)
    checkLate(dir)
    checkWarning(dir)
    checkNotHanded(dir, "handed")
    checkNotHanded(dir, "handedsignal")
    checkManyFaults(dir)
    checkLateDump(dir)
  block hang:
    # A child that does not end is ended by the test and reported as not ended.
    let run = runChild(@["hang", dir / "hang.log"])
    doAssert not run.ended and run.code == -1, "the hanging child was not ended: " & $run.code
  const
    Jump = "Fault: access violation executing address 0x0000000000000001 " &
      "(exception 0xC0000005) at 0x0000000000000001"
    Raised = "Fault: signal SIGSEGV raised, image base 0x"
    Aborted = "Fault: abort (signal SIGABRT), image base 0x"
  var failures: seq[string]
  template checked(label, expect, path: string; exitText, output: var string;
      body: untyped) =
    ## Runs `body`, the checks of one run. A failed check becomes a block of
    ## `failures` with what the run left, and the next run is still checked.
    try:
      body
    except AssertionDefect as e:
      failures.add report(label, expect, path, exitText, output, e.msg)
  # The real faults first, the imitations last: see the header.
  var modes = @[("fault", NilStore), ("workerfault", NilStore),
      ("jump", Jump), ("workerjump", Jump),
      ("overflow", "Fault: stack overflow " & StackOverflowCode),
      ("workeroverflow", "Fault: stack overflow " & StackOverflowCode),
      ("deepoverflow", "Fault: stack overflow " & StackOverflowCode),
      ("workerdeepoverflow", "Fault: stack overflow " & StackOverflowCode),
      ("stackreserve", "Fault: stack overflow, access violation writing address 0x"),
      ("stacktop", "Fault: access violation writing address 0x"),
      ("inpage", "Fault: in-page error (a mapped file could not be read) reading address " &
        "0x0000000000001000, status 0xC000000E (exception 0xC0000006) at 0x"),
      ("abort", Aborted), ("workerabort", Aborted),
      ("signal", Raised), ("workersignal", Raised),
      ("main", "main thread failed"), ("worker", "worker failed"),
      ("defect", "main thread defect"), ("memory", "out of memory"),
      ("open", ""), ("clean", ""), ("reserve", ""),
      ("heaplock", NilStore), ("loaderlock", NilStore), ("together", NilStore),
      ("translated", NilStore), ("handled", Raised),
      ("mainnoted", Raised), ("workernoted", Raised)]
  when defined(windows) and not defined(console):
    if not underWine:
      # Real Windows: the worker's raise ends the process with exit code 3
      # before any handler (`checkExit`), so whether it would take the main
      # thread's note cannot be asked there.
      modes.keepItIf(it[0] != "mainnoted")
    else:
      # Wine raises the overflow within two pages of the end, whatever the
      # thread keeps for the handlers (above).
      modes.keepItIf(it[0] notin ["deepoverflow", "workerdeepoverflow"])
  for (mode, expected) in modes:
    let session = dir / (mode & ".log")
    let path = session.changeFileExt("crash")
    when defined(windows) and not defined(console):
      if mode != "open":
        let desktop = dir / ("desktop-" & mode & ".log")
        var exitText, output = "none"
        checked("desktop-" & mode, expected, desktop.changeFileExt("crash"), exitText, output):
          let code = launch(mode, desktop)
          exitText = $code
          checkExit("desktop-" & mode, desktop.changeFileExt("crash"), expected, code)
        if mode in ["main", "worker", "fault", "workerfault", "jump", "workerjump", "abort",
            "workerabort", "signal", "workersignal", "overflow", "workeroverflow", "deepoverflow",
            "workerdeepoverflow", "translated", "handled"]:
          let destination = dir / (mode & ".txt")
          var exitText, output = "none"
          checked("console-" & mode, expected, destination, exitText, output):
            var code: int32
            block inherited:
              let stream = open(destination, fmWrite)
              defer: stream.close()
              let handle = stream.getOsFileHandle
              doAssert setHandleInformation(handle, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) != 0
              code = launch(mode, session, handle)
            exitText = $code
            checkExit("console-" & mode, path, expected, code, readFile(destination))
    # An overflow that leaves the handlers too little stack may fail only now
    # and then (the CPU decides how much Windows copies onto it).
    let runs = when defined(windows): (if mode in Repeated: Repeats else: 1) else: 1
    for i in 1 .. runs:
      let label = if runs == 1: mode else: mode & " run " & $i
      var exitText, output = "none"
      checked(label, expected, path, exitText, output):
        let run = runChild(@[mode, session])
        exitText = if run.ended: $run.code
          else: "none: the test ended the child after " & $EndsWithin & " ms"
        output = run.output
        doAssert run.ended, mode & " did not end by itself: " &
          leftBehind(session, output)
        if mode == "open":
          doAssert "ordinary diagnostic" in output, "lost console output"
          doAssert "still open" in output, "closed console"
          doAssert "Fault: " notin output, "a clean run said a fault"
        when defined(windows) and not defined(console):
          checkExit(mode, path, expected, run.code, output)
        else:
          doAssert not fileExists(path), "redirected outside the Windows GUI"
          when not defined(windows):
            if mode == "main": doAssert "main thread failed" in output, output
  doAssert failures.len == 0,
    $failures.len & " modes failed:\n" & failures.join("\n")

when isMainModule:
  main()
