## The processor time the calling thread has used, for tests that bound the work of one thread.
##
## A wall-clock bound on what a thread does fails on a loaded or slow machine: the thread is
## preempted (or sleeps) and the clock goes on. `threadCpuTime` counts only the time the thread
## ran: `clock_gettime(CLOCK_THREAD_CPUTIME_ID)` where POSIX has it, `GetThreadTimes` on Windows.
## Use a separate elapsed-time bound to include waits for locks, reads or sleeps.

import std/times

when defined(windows):
  import std/winlean

  proc getCurrentThread(): Handle {.stdcall, dynlib: "kernel32", importc: "GetCurrentThread".}

  proc getThreadTimes(thread: Handle; created, exited, kernel, user: var FILETIME): WINBOOL
    {.stdcall, dynlib: "kernel32", importc: "GetThreadTimes".}

  proc ticks(f: FILETIME): int64 =
    ## 100 ns units.
    (int64(f.dwHighDateTime) shl 32) or int64(uint32(f.dwLowDateTime))

  proc threadCpuTime*(): Duration =
    ## The kernel and user time the calling thread has used so far. Use differences of readings
    ## and allow for the system tick (about 15.6 ms) despite FILETIME's 100 ns units.
    var created, exited, kernel, user: FILETIME
    doAssert getThreadTimes(getCurrentThread(), created, exited, kernel, user) != 0
    initDuration(nanoseconds = (ticks(kernel) + ticks(user)) * 100)
else:
  import std/posix

  proc threadCpuTime*(): Duration =
    ## The processor time the calling thread has used so far. Only differences of it mean
    ## something.
    var ts: Timespec
    doAssert clock_gettime(CLOCK_THREAD_CPUTIME_ID, ts) == 0
    initDuration(seconds = int64(ts.tv_sec), nanoseconds = int64(ts.tv_nsec))

template threadCpuTimeOf*(body: untyped): Duration =
  ## The processor time `body` took the calling thread, by `threadCpuTime`.
  let t0 = threadCpuTime()
  body
  threadCpuTime() - t0
