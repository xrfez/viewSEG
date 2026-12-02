## Makes `flock` fail with ENOLCK in this process, so a test can tell a lock
## the kernel cannot take from one another program holds. Linux only: a
## seccomp filter on the `flock` syscall. The filter stays until the process
## ends, so a test calls it in a forked child.

when defined(linux):
  import std/os

  type
    SockFilter = object
      code: uint16
      jt: uint8
      jf: uint8
      k: uint32
    SockFprog = object
      len: cushort
      filter: ptr SockFilter

  proc prctl(option: cint): cint {.importc, header: "<sys/prctl.h>", varargs.}
  let sysFlock {.importc: "SYS_flock", header: "<sys/syscall.h>".}: clong

  proc flockFailsEnolck*() =
    ## From here, `flock` fails with ENOLCK. Other calls are unchanged.
    ## Raises `OSError` when the filter cannot be installed.
    const
      BpfLdAbs = 0x20'u16
      BpfJeq = 0x15'u16
      BpfRet = 0x06'u16
      RetErrno = 0x00050000'u32
      RetAllow = 0x7fff0000'u32
      Enolck = 37'u32
      PrSetNoNewPrivs = 38.cint
      PrSetSeccomp = 22.cint
      SeccompFilter = 2.clong
    var filt = [
      SockFilter(code: BpfLdAbs, k: 0'u32),
      SockFilter(code: BpfJeq, jt: 0, jf: 1, k: uint32(sysFlock)),
      SockFilter(code: BpfRet, k: RetErrno or Enolck),
      SockFilter(code: BpfRet, k: RetAllow),
    ]
    var prog = SockFprog(len: 4.cushort, filter: addr filt[0])
    if prctl(PrSetNoNewPrivs, 1.clong, 0.clong, 0.clong, 0.clong) != 0 or
        prctl(PrSetSeccomp, SeccompFilter, addr prog, 0.clong, 0.clong) != 0:
      raiseOSError(osLastError(), "the flock filter was not installed")
