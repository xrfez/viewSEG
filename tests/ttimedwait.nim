## `waitFor` (`core/timedwait`): a wait of 50 ms returns after about that long, and a
## wait that is signalled returns early.
##
## Seen to fail: with the timeout read as seconds, the first wait took 50 s (the test
## stopped it); with the wait ignoring the signal, the second took its whole 5 s.
##
## Runs alone: it times things.

import std/[locks, monotimes, os, times]
import viewSEG/core/timedwait

var
  lock: Lock
  cond: Cond
  ready: bool

proc signaller() {.thread.} =
  sleep 30
  withLock lock:
    ready = true
    signal cond

proc main*() =
  initLock lock
  initCond cond
  block timesOut:
    let t0 = getMonoTime()
    withLock lock:
      waitFor(cond, lock, 50)
    let took = getMonoTime() - t0
    doAssert took >= initDuration(milliseconds = 40) and
      took < initDuration(milliseconds = 500), "a wait of 50 ms took " & $took
  block signalled:
    var t: Thread[void]
    ready = false
    let t0 = getMonoTime()
    createThread(t, signaller)
    withLock lock:
      while not ready:
        waitFor(cond, lock, 5000)
    let took = getMonoTime() - t0
    joinThread t
    doAssert took < initDuration(milliseconds = 1500), "a signalled wait took " & $took
  deinitCond cond
  deinitLock lock
  echo "ttimedwait: ok"

when isMainModule:
  main()
