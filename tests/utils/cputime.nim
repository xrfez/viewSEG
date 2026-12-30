## The processor time the calling thread has used, for tests that bound the work of one thread.
##
## A wall-clock bound on what a thread does fails on a loaded or slow machine: the thread is
## preempted (or sleeps) and the clock goes on. `threadCpuTime` counts only the time the thread
## ran: `clock_gettime(CLOCK_THREAD_CPUTIME_ID)` where POSIX has it, `GetThreadTimes` on Windows.
## Use a separate elapsed-time bound to include waits for locks, reads or sleeps.

import std/times

const
  CpuClockTickMs* = when defined(windows): 15.625 else: 0.0
    ## The tick allowance in milliseconds for the Windows CPU clock.

when defined(windows):
  import std/[math, winlean]

  proc getCurrentThread(): Handle {.stdcall, dynlib: "kernel32", importc: "GetCurrentThread".}

  proc getThreadTimes(thread: Handle; created, exited, kernel, user: var FILETIME): WINBOOL
    {.stdcall, dynlib: "kernel32", importc: "GetThreadTimes".}

  proc ticks(f: FILETIME): int64 =
    ## 100 ns units.
    (int64(f.dwHighDateTime) shl 32) or int64(uint32(f.dwLowDateTime))

  proc threadCpuTime(thread: Handle): Duration =
    var created, exited, kernel, user: FILETIME
    doAssert getThreadTimes(thread, created, exited, kernel, user) != 0
    result = initDuration(nanoseconds = (ticks(kernel) + ticks(user)) * 100)

  proc threadCpuTime*(): Duration =
    ## The calling thread's CPU time. Allow for the system tick (about 15.6 ms).
    threadCpuTime(getCurrentThread())

  proc threadCpuTime*[T](thread: Thread[T]): Duration =
    ## The live thread's CPU time. Allow for the system tick (about 15.6 ms).
    threadCpuTime(thread.handle)
else:
  import std/[algorithm, posix]

  proc threadCpuTime(clock: ClockId): Duration =
    var ts: Timespec
    doAssert clock_gettime(clock, ts) == 0
    result = initDuration(seconds = int64(ts.tv_sec), nanoseconds = int64(ts.tv_nsec))

  proc threadCpuTime*(): Duration =
    ## The processor time the calling thread has used so far. Only differences of it mean
    ## something.
    threadCpuTime(CLOCK_THREAD_CPUTIME_ID)

  proc threadCpuTime*[T](thread: Thread[T]): Duration =
    ## The processor time the live thread has used so far.
    var clock: ClockId
    doAssert pthread_getcpuclockid(Pthread(thread.handle), clock) == 0
    result = threadCpuTime(clock)

func cpuPerFrame*(samples: openArray[float64]): float64 =
  ## Summarizes a nonempty series of consecutive frame CPU times in milliseconds.
  when defined(windows):
    # Averaging cancels tick rounding between consecutive frames.
    result = sum(samples) / float64(samples.len)
  else:
    let ordered = samples.sorted
    result = ordered[ordered.len div 2]

template threadCpuTimeOf*(body: untyped): Duration =
  ## The processor time `body` took the calling thread, by `threadCpuTime`.
  let t0 = threadCpuTime()
  body
  threadCpuTime() - t0
