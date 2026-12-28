## The core file limit of a child that crashes on purpose.
##
## A test that ends its child by a real signal (SIGSEGV, SIGABRT) leaves a core
## file, and on a desktop each core is a crash notice. The crash is meant, so the
## child limits its own core first, soft and hard, to 1 byte: with 0 the system's
## core handler is still called and still reports. Only the child is limited,
## never the tester or the test program, so a crash nobody meant stays visible.
## Linux only; elsewhere nothing is set.

when defined(linux):
  import std/posix
  const RlimitCore = 4.cint # RLIMIT_CORE on Linux

proc limitCoreFile*(): bool =
  ## Sets this process's core file limit to 1 byte, soft and hard. Call it in a
  ## child just before the crash. Returns false when the kernel limits differ.
  when defined(linux):
    var limit = RLimit(rlim_cur: 1, rlim_max: 1)
    discard setrlimit(RlimitCore, limit)
    discard getrlimit(RlimitCore, limit)
    result = limit.rlim_cur == 1 and limit.rlim_max == 1
  else:
    result = true

when defined(linux):
  proc coreFileLimit*(): (int, int) =
    ## The soft and hard core file limits of this process, as the kernel reads them.
    var limit: RLimit
    discard getrlimit(RlimitCore, limit) # reading a known resource always succeeds
    result = (limit.rlim_cur, limit.rlim_max)
