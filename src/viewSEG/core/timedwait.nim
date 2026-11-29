## A wait on a condition with a timeout, which `std/locks` does not have.
##
## `waitFor` returns when the condition is signalled, when `ms` milliseconds have
## passed, or spuriously: the caller loops on its own predicate and its own
## deadline (a monotonic clock), as it does for any condition wait. The lock must
## be held, and is held again on return.

import std/locks

when defined(windows):
  proc sleepConditionVariableCS(c: var Cond; l: var Lock; ms: int32): int32 {.stdcall,
    importc: "SleepConditionVariableCS", dynlib: "kernel32".}

  proc waitFor*(cond: var Cond; lock: var Lock; ms: int) =
    ## Waits on `cond` for at most `ms` milliseconds (the lock held).
    discard sleepConditionVariableCS(cond, lock, int32(clamp(ms, 0, int(int32.high))))
else:
  import std/posix

  proc pthreadCondTimedWait(c: var Cond; l: var Lock; ts: ptr Timespec): cint {.
    importc: "pthread_cond_timedwait", header: "<pthread.h>".}

  proc waitFor*(cond: var Cond; lock: var Lock; ms: int) =
    ## Waits on `cond` for at most `ms` milliseconds (the lock held).
    var at: Timespec
    discard clock_gettime(CLOCK_REALTIME, at)
    let total = int64(at.tv_nsec) + int64(max(ms, 0)) * 1_000_000
    at.tv_sec = Time(int64(at.tv_sec) + total div 1_000_000_000)
    at.tv_nsec = clong(total mod 1_000_000_000)
    discard pthreadCondTimedWait(cond, lock, addr at)
