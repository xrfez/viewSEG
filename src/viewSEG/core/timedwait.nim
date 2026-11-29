## A wait on a condition with a timeout, which `std/locks` does not have.
##
## `waitFor` returns when the condition is signalled, when `ms` milliseconds have
## passed, or spuriously: the caller loops on its own predicate and its own
## deadline (a monotonic clock), as it does for any condition wait. The lock must
## be held, and is held again on return.
##
## The timeout is on a MONOTONIC clock, so a step of the wall clock does not
## lengthen or cut a wait: Windows' `SleepConditionVariableCS` takes a relative
## time; macOS has `pthread_cond_timedwait_relative_np` (relative); elsewhere
## `pthread_cond_clockwait` with `CLOCK_MONOTONIC` (glibc 2.30 and later, musl,
## FreeBSD 13), which takes the clock per call, so the condition needs no attribute
## and `std/locks`' `Cond` serves.

import std/locks

when defined(windows):
  proc sleepConditionVariableCS(c: var Cond; l: var Lock; ms: int32): int32 {.stdcall,
    importc: "SleepConditionVariableCS", dynlib: "kernel32".}

  proc waitFor*(cond: var Cond; lock: var Lock; ms: int) =
    ## Waits on `cond` for at most `ms` milliseconds (the lock held).
    discard sleepConditionVariableCS(cond, lock, int32(clamp(ms, 0, int(int32.high))))
elif defined(macosx):
  import std/posix

  proc relativeWait(c: var Cond; l: var Lock; ts: ptr Timespec): cint {.
    importc: "pthread_cond_timedwait_relative_np", header: "<pthread.h>".}

  proc waitFor*(cond: var Cond; lock: var Lock; ms: int) =
    ## Waits on `cond` for at most `ms` milliseconds (the lock held).
    let ms = max(ms, 0)
    var rel = Timespec(tv_sec: Time(ms div 1000), tv_nsec: clong(ms mod 1000) * 1_000_000)
    discard relativeWait(cond, lock, addr rel)
else:
  import std/posix

  proc clockWait(c: var Cond; l: var Lock; clock: cint; ts: ptr Timespec): cint {.
    importc: "pthread_cond_clockwait", header: "<pthread.h>".}

  proc waitFor*(cond: var Cond; lock: var Lock; ms: int) =
    ## Waits on `cond` for at most `ms` milliseconds (the lock held).
    var at: Timespec
    discard clock_gettime(CLOCK_MONOTONIC, at)
    let total = int64(at.tv_nsec) + int64(max(ms, 0)) * 1_000_000
    at.tv_sec = Time(int64(at.tv_sec) + total div 1_000_000_000)
    at.tv_nsec = clong(total mod 1_000_000_000)
    discard clockWait(cond, lock, cint(CLOCK_MONOTONIC), addr at)
