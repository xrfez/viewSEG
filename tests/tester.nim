## Test runner: compiles the suite once and runs every `tests/t*.nim` file in
## a process of its own, several files at a time.
##
##   nim c -r tests/tester.nim [--jobs:N] [--runs:N] [--timeout:S] [--separate] [flags] [files]
##
## - The files are one program (`tests/alltests.nim`, written here, not a test
##   of its own). It is compiled once; each file is then `alltests <name>`, so
##   a crash or leftover state in one cannot reach another. A failure names
##   its file. `nim c -r tests/tfoo.nim` still runs that file alone: its body
##   is `proc main*()`, called only when the file is the main module.
## - A file whose header holds `## Separate binary: <why>` is compiled alone,
##   as every file used to be: it runs itself again, or it needs its own
##   compiler switches. `--separate` compiles every file alone, for when the
##   one program does not build.
## - Compiler flags (`-d:release`, `-d:addressSanitizer`, ...) are passed to the
##   compiler for every test, so one runner build serves each mode (the test
##   tasks in config.nims).
## - `--jobs:N` works on N files at a time; the default is the number of CPU
##   cores. `--jobs:1` takes one file after another (`nim testSerial`).
## - `--runs:N` limits concurrent test runs. The default is one run per eight
##   processors, with at least one run. `--jobs` caps both limits.
## - **Memory.** A job is started beside one already going only while at least
##   `NIM_DEV_MIN_GB` GB (6 when not set or no number) are available, by
##   `MemAvailable` of `/proc/meminfo`, read at most once a second; with none
##   going one always starts. The one compile of all tests gets as many C
##   compilers as fit the memory beyond that at 3/4 GB each, at least 2 and at
##   most one a core. A caller-supplied `--parallelBuild` overrides that count.
##   Without a usable `MemAvailable` reading, the runner uses the processor
##   count. When jobs waited, a line before the counts reports how often and
##   the peak number of jobs started concurrently.
## - `--once`: a failed run is not run again (below).
## - `--timeout:S` stops a test whose run takes more than S seconds (default
##   300), or whose compile takes more than four times that, and reports it as
##   failed. A file whose header holds `## Compiles the program: <why>` builds
##   the program, or a large part of it, while it runs: its run gets the
##   compile's limit, the first time and when it runs again.
## - `--no-display` leaves out the files that need a display (`tgui*`, and any
##   that imports the window code or the GL layer: `tests/utils/displaytests`):
##   for a machine without an X server or OpenGL, such as CI's Windows job.
##   `--no-timing` leaves out the files whose header says `## Runs alone:` (they
##   measure times, which a shared virtual machine does not keep);
##   `--only-timing` keeps only those (CI's Windows job runs them apart, as
##   their time bounds are about the machine, but their file work matters).
## - File names (`tgui` or `tgui.nim`) run only those files.
##
## On Windows: files whose header holds `## Not on Windows: <why>` are left out
## (they use POSIX sockets, signals or a file mode) and so are the reject tests
## (they read the compiler's output); the rest run one at a
## time in the environment as it is, each run's output going straight to the
## console under a line naming it, a run past `--timeout` ended.
##
## What the files do not share:
## - **A display.** Each run gets a new Xvfb server (1920x1080x24, the screen
##   CI's xvfb-run gives), so windows, focus and the pointer are never shared and
##   the pointer starts at the screen's centre. DISPLAY names it; the Wayland
##   desktop, if any, is out of reach (no WAYLAND_DISPLAY, an empty runtime
##   folder), so no window reaches a desktop. Without Xvfb, or off POSIX, files
##   go one at a time in the environment as it is.
## - **Folders and builds.** Tests make their temporary folders per process (the
##   process id in the name, or `tests/utils/fixtures.nim`). The one program is
##   `bin/alltests`, with one Nim cache; a file compiled alone keeps its own
##   executable in `bin/` and its own cache. A compile that shares the machine
##   with runs gets a share of the cores (`--parallelBuild`). The one program
##   is compiled before any run.
## - **The CPU.** The GUI tests step in frames, but Dear ImGui keeps time in
##   seconds (key repeat, double clicks), and slow frames change what a test
##   sees. So compilers run at the lowest priority, the run limit follows
##   `--runs` or its processor-based default, and a run comes before a compile.
## - **Time.** A file whose header holds a line `## Runs alone: <why>` asserts a
##   time bound, measures times, or counts on frames as fast as an idle
##   machine's: it is compiled with the others and run by itself after all of
##   them, so their load cannot fail it.
##
## A file's output, the compiler's and the test's, is kept and printed whole
## when the file ends, under a line that says how it ended and how long it took.
## A run that fails is run again once, by itself, after all the others (on a
## new display): a file that then passes is reported as **flaky** (its first
## output is printed too), one that fails again as **failed**. The run ends
## by naming the flaky files and the failed ones, the last line giving both
## counts, with exit code 1 if any file failed. `--once` runs nothing again.
## A file that does not compile is never run again.
## Ctrl+C stops every process the runner started. `bin/testtimes.txt` keeps how
## long each file took, so that the longest start first next time.
##
## Helper modules must not start with `t` (they live in `tests/utils/`).
##
## **Reject tests**, `tests/reject/r*.nim`, must *fail* to compile (to C, with
## the same flags): each holds a line `## Expect: <text>`, and the compiler's
## output must contain that text. They check contracts that `compiles()` cannot
## see, such as a `=copy` that is an error.

import std/[algorithm, monotimes, os, osproc, sequtils, strutils, tables, tempfiles, times]
import utils/[displaytests, memorygate]

when defined(posix):
  import std/posix
  import utils/xdisplay
else:
  import std/streams

const
  DefaultTimeout = 300                      ## seconds a run may take; a compile, four times that
  CompilesLine = "## Compiles the program:" ## its run gets a compile's limit
  Screen = "1920x1080x24"
  SeparateLine = "## Separate binary:"      ## compiled alone; the rest of the line says why
  ExpectLine = "## Expect: "
  AggregateFile = "alltests.nim"            ## generated, not a test; one program for the rest
  TimesFile = "testtimes.txt"               ## in bin/: "<file> <compile s> <run s>" a line

type
  Step = enum
    compileStep, runStep

  TestFile = object
    path, name, exe, log: string
    reject: bool    ## must fail to compile, printing `want`
    want: string
    alone: bool     ## runs by itself, after the others
    compiles: bool  ## its run builds the program, so has a compile's limit
    joined: bool    ## runs from the one program, not a binary of its own
    took: array[Step, Duration]
    failure: string ## why it failed; "" while it passes
    first: string   ## why its first run failed, when it is run again
    done: bool      ## reported

  Options = object
    jobs, runs: int  ## steps at a time, of which runs
    timeout: Duration
    once: bool       ## a failed run is not run again
    separate: bool   ## every file compiled alone, as before
    noDisplay: bool  ## the files that need a display are left out
    noTiming: bool   ## the files that run alone (they measure times) are left out
    onlyTiming: bool ## only the files that run alone are run
    flags, only: seq[string]

  Took = tuple[compile, run: float64] ## seconds

  Ended = object    ## how a process ended, once it has
    done: bool
    failure: string ## "" for exit code 0

proc header(path: string): seq[string] =
  ## The comment lines a test file starts with.
  for line in lines(path):
    if not line.startsWith("#"):
      return
    result.add line

proc expected(path: string): string =
  ## The text after `## Expect: ` in reject test `path`.
  for line in lines(path):
    if line.startsWith(ExpectLine):
      return line[ExpectLine.len .. ^1].strip
  ""

func seconds(d: Duration): string =
  formatFloat(d.inMilliseconds.float64 / 1000, ffDecimal, 1) & " s"

# --------------------------------------------------------------- processes --

var stopSignal: cint ## Ctrl+C, a hang-up or a kill, once one comes

when defined(posix):
  proc strsignal(sig: cint): cstring {.importc, header: "<string.h>".}
  proc setpriority(which: cint; who: Id; prio: cint): cint {.importc,
    header: "<sys/resource.h>".}
  var PRIO_PROCESS {.importc, header: "<sys/resource.h>".}: cint

  proc interrupted(sig: cint) {.noconv.} =
    stopSignal = sig

  proc spawn(argv, env: openArray[string]; log: string): Pid =
    ## Starts `argv` (its first item a path) with the environment `env`, in a
    ## process group of its own, reading nothing and appending its stdout and
    ## stderr to the file `log`.
    var actions: Tposix_spawn_file_actions
    var attr: Tposix_spawnattr
    discard posix_spawn_file_actions_init(actions)
    discard posix_spawn_file_actions_addopen(actions, 0, "/dev/null", O_RDONLY, Mode(0))
    discard posix_spawn_file_actions_addopen(actions, 1, log.cstring,
      O_WRONLY or O_CREAT or O_APPEND, Mode(0o644))
    discard posix_spawn_file_actions_adddup2(actions, 1, 2)
    discard posix_spawnattr_init(attr)
    discard posix_spawnattr_setflags(attr, POSIX_SPAWN_SETPGROUP)
    discard posix_spawnattr_setpgroup(attr, 0)
    let args = allocCStringArray(argv)
    let vars = allocCStringArray(env)
    let err = posix_spawn(result, argv[0].cstring, actions, attr, args, vars)
    deallocCStringArray(args)
    deallocCStringArray(vars)
    discard posix_spawn_file_actions_destroy(actions)
    discard posix_spawnattr_destroy(attr)
    if err != 0:
      raise newException(OSError, "cannot start " & argv[0] & ": " & $strerror(err))

  proc lowPriority(pid: Pid) =
    discard setpriority(PRIO_PROCESS, Id(pid), 19)

  func describe(status: cint): string =
    if WIFSIGNALED(status):
      "killed by signal " & $WTERMSIG(status) & " (" & $strsignal(WTERMSIG(status)) & ")"
    elif WEXITSTATUS(status) != 0:
      "exit code " & $WEXITSTATUS(status)
    else:
      ""

  proc ended(pid: Pid): Ended =
    ## Whether process `pid` has ended, and how.
    var status: cint
    let got = waitpid(pid, status, WNOHANG)
    if got == pid:
      result = Ended(done: true, failure: describe(status))
    elif got < 0:
      result = Ended(done: true, failure: "lost (" & $strerror(errno) & ")")

  proc stop(pid: Pid; sig = SIGKILL) =
    ## Sends `sig` to the process group of `pid`, and waits for `pid` to end:
    ## two seconds, then it is killed.
    discard killpg(pid, sig)
    let deadline = getMonoTime() + initDuration(seconds = 2)
    while not ended(pid).done:
      if getMonoTime() > deadline:
        discard killpg(pid, SIGKILL)
      sleep 5

  # ------------------------------------------------------------ displays --

  type Display = object ## an Xvfb server started for one run
    pid: Pid
    number: int

  var nextDisplay = 500 + int(getpid()) mod 100 * 50
    ## the display number to try next; far from xvfb-run's (99 up), and apart
    ## from another runner's

  proc readLine(fd: cint; timeout: Duration): string =
    ## A line from `fd` within `timeout`; "" if it closes or the time passes.
    let deadline = getMonoTime() + timeout
    var buf: array[16, char]
    while '\n' notin result:
      let left = (deadline - getMonoTime()).inMilliseconds
      if left <= 0:
        return ""
      var p = TPollfd(fd: fd, events: POLLIN)
      let got = poll(addr p, 1, cint(left))
      if got < 0 and errno != EINTR: # a signal only cuts the wait short
        return ""
      if got > 0:
        let n = read(fd, addr buf, buf.len)
        if n <= 0:
          return ""
        for i in 0 ..< n:
          result.add buf[i]
    result = result.strip

  proc greets(n: int; timeout: Duration): bool =
    ## Whether the X server of display `n` accepts a client within `timeout`:
    ## a connection to its socket, and the server's "success" to the
    ## connection setup (no authorization, as Xvfb started here asks none).
    let path = "/tmp/.X11-unix/X" & $n
    let deadline = getMonoTime() + timeout
    while getMonoTime() < deadline:
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
      if fd.cint < 0:
        return false
      var a: Sockaddr_un
      a.sun_family = TSa_Family(AF_UNIX)
      for i, c in path: a.sun_path[i] = c
      var ok = false
      if connect(fd, cast[ptr SockAddr](addr a), SockLen(sizeof(a))) == 0:
        # little-endian, protocol 11.0, no authorization name or data
        var setup = [byte 0x6c, 0, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        if write(fd.cint, addr setup, setup.len) == setup.len:
          var p = TPollfd(fd: fd.cint, events: POLLIN)
          let left = max(1, (deadline - getMonoTime()).inMilliseconds)
          if poll(addr p, 1, cint(left)) > 0:
            var answer: byte
            ok = read(fd.cint, addr answer, 1) == 1 and answer == 1
      discard close(fd)
      if ok:
        return true
      sleep 50
    false

  proc startDisplay(prefix: seq[string]; xvfb: string; env: seq[string];
      log: string): Display =
    ## A new Xvfb server on a display nobody uses, once it takes clients: it
    ## says so on `-displayfd`, and then answers a client's connection setup.
    ## A display another program takes at the same moment is lost in the race
    ## (the second server cannot listen) and the next number is tried, as is
    ## one that does not answer in time.
    ##
    ## `-noreset`: by default an X server resets when its last client leaves,
    ## and a client that connects meanwhile is refused. A test that opens the
    ## window twice (`run` twice) connects again at once, and under load it
    ## found no display ("x11,wayland not available", 11 of 300 connections
    ## one after another at a load of 130, none with `-noreset`).
    var failures = 0
    while result.pid == 0:
      let n = nextDisplay
      inc nextDisplay
      if not taken(n):
        var fds: array[0..1, cint]
        if pipe(fds) != 0:
          raiseOSError(osLastError(), "a pipe for Xvfb")
        discard fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        let pid = spawn(prefix & @[xvfb, ":" & $n, "-displayfd", $fds[1], "-screen", "0",
          Screen, "-nolisten", "tcp", "-noreset"], env, log)
        discard close(fds[1])
        let ready = readLine(fds[0], initDuration(seconds = 30)) == $n and
          greets(n, initDuration(seconds = 30))
        discard close(fds[0])
        if ready:
          result = Display(pid: pid, number: n)
        else:
          stop(pid, SIGTERM) # a killed X server leaves its socket behind
          inc failures
          if failures == 20:
            raise newException(OSError, "Xvfb does not start:\n" & readFile(log))

  proc stopDisplay(d: var Display) =
    if d.pid > 0:
      stop(d.pid, SIGTERM) # it removes its socket
      d = Display()

else:
  # One process at a time here (`--jobs` is 1): `spawn` runs it to its end.
  type
    Pid = int
    Display = object
      number: int

  var
    lastEnded: Ended
    spawnLimit = initDuration(seconds = DefaultTimeout)
      ## how long the next `spawn` may take; set by `start` (a compile gets more)

  proc spawn(argv, env: openArray[string]; log: string): Pid =
    ## Runs `argv` to its end in this environment, or for `spawnLimit` (it is
    ## then ended). Its output is not kept in `log`: it goes straight to the
    ## console, under a line that names the run, as nothing else runs beside
    ## it.
    discard env
    discard log
    let what = if argv.len > 2 and argv[1] == "c": "compiling " & argv[^1]
               else: argv[0].extractFilename & " " & argv[1 .. ^1].join(" ")
    echo "--- ", what
    flushFile(stdout)
    let began = getMonoTime()
    let p = startProcess(argv[0], args = argv[1 .. ^1], options = {poParentStreams})
    let code = p.waitForExit(int(spawnLimit.inMilliseconds))
    p.close()
    let took = getMonoTime() - began
    lastEnded = Ended(done: true, failure: processFailure(code, took, spawnLimit))
    1

  proc lowPriority(pid: Pid) = discard
  proc ended(pid: Pid): Ended = lastEnded
  proc stop(pid: Pid) = discard
  proc stopDisplay(d: var Display) = discard

# ------------------------------------------------------------------ runner --

type
  Job = object ## a step being taken
    file: int
    step: Step
    pid: Pid
    started: MonoTime
    display: Display

  Runner = object
    opts: Options
    files: seq[TestFile]
    nim, testDir, binDir, logDir, xvfb: string
    prefix: seq[string]     ## what a run or a display is started through
    env, runEnv, build: seq[string]
    aggregate: string       ## the one program, when any file joins it
    aggregateTook: Duration
    queue: seq[(int, Step)] ## what can start, the next first
    later: seq[int]         ## compiled, waiting to run alone
    jobs: seq[Job]
    slots, runSlots: int
    reported: int
    rerun: bool             ## a failed run runs again alone, once
    memory: MemoryGate

func defaultRuns*(processors: int; jobs: Positive): int =
  ## Gives one run per eight processors, with a minimum of one and a maximum of `jobs`.
  min(jobs, max(1, processors div 8))

proc parseOptions(params: seq[string]): Options =
  let processors = countProcessors()
  result = Options(jobs: processors, timeout: initDuration(seconds = DefaultTimeout))
  for p in params:
    let (key, value) = (p.split(':', 1)[0], p.split(':', 1)[^1])
    if key in ["--jobs", "-j"]:
      result.jobs = parseInt(value)
    elif key == "--runs":
      result.runs = parseInt(value)
    elif key == "--timeout":
      result.timeout = initDuration(seconds = parseInt(value))
    elif p == "--once":
      result.once = true
    elif p == "--separate":
      result.separate = true
    elif p == "--no-display":
      result.noDisplay = true
    elif p == "--no-timing":
      result.noTiming = true
    elif p == "--only-timing":
      result.onlyTiming = true
    elif p.startsWith("-"):
      result.flags.add p
    else:
      result.only.add p.changeFileExt("nim")
  result.jobs = max(1, result.jobs)
  result.runs = if result.runs > 0: min(result.runs, result.jobs)
    else: defaultRuns(processors, result.jobs)

proc testFiles(testDir, binDir, logDir: string; opts: Options): seq[TestFile] =
  ## The test files (all, or those named in `only`), then the reject tests.
  ## A file joins the one program unless `separate`, or its header asks to be
  ## compiled alone. When no file is named, those the platform and the
  ## switches leave out (`leftOut`) are not listed.
  let (only, separate) = (opts.only, opts.separate)
  for f in walkFiles(testDir / "t*.nim"):
    let name = f.extractFilename
    if name != "tester.nim" and (only.len == 0 or name in only):
      let head = header(f)
      if only.len == 0 and leftOut(f, head, opts.noDisplay, opts.noTiming,
          defined(windows), opts.onlyTiming).len > 0:
        continue
      result.add TestFile(path: f, name: name, log: logDir / name & ".log",
        exe: binDir / name.changeFileExt(ExeExt),
        alone: head.anyIt(it.startsWith(AloneLine)),
        compiles: head.anyIt(it.startsWith(CompilesLine)),
        joined: not separate and not head.anyIt(it.startsWith(SeparateLine)))
  for name in only:
    if not result.anyIt(it.name == name):
      quit "FAILURE no test file " & name & " in " & testDir
  # Not on Windows, where a run's output is not kept to be read: the contracts
  # they check do not depend on the system.
  if only.len == 0 and not defined(windows):
    for f in walkFiles(testDir / "reject" / "r*.nim"):
      result.add TestFile(path: f, name: "reject/" & f.extractFilename, reject: true,
        want: expected(f), log: logDir / f.extractFilename & ".log")

proc readTimes(path: string): Table[string, Took] =
  ## The seconds each file took last time.
  if fileExists(path):
    for line in lines(path):
      let parts = line.splitWhitespace
      if parts.len == 3:
        try:
          result[parts[0]] = (parseFloat(parts[1]), parseFloat(parts[2]))
        except ValueError:
          discard # a damaged line: that file counts as new

proc writeTimes(r: Runner) =
  ## Keeps how long each file took, with the times of the files not run now
  ## (while they exist).
  let path = r.binDir / TimesFile
  var times = readTimes(path)
  for f in r.files:
    if f.done and not f.reject:
      times[f.name] = (f.took[compileStep].inMilliseconds / 1000,
        f.took[runStep].inMilliseconds / 1000)
  var text = ""
  for name in toSeq(times.keys).sorted:
    if fileExists(r.testDir / name):
      text.add name & " " & $times[name].compile & " " & $times[name].run & "\n"
  createDir(r.binDir)
  writeFile(path, text)

proc initRunner(opts: Options): Runner =
  let testDir = currentSourcePath().parentDir
  result = Runner(opts: opts, nim: getCurrentCompilerExe(), testDir: testDir, rerun: not opts.once,
    memory: initMemoryGate(minGb(getEnv(MinGbVar))),
    binDir: testDir.parentDir / "bin", logDir: createTempDir("viewseg-tests-", ""))
  result.files = testFiles(testDir, result.binDir, result.logDir, opts)
  if result.files.len == 0:
    quit "FAILURE no tests found in " & testDir
  when defined(posix):
    result.xvfb = findExe("Xvfb")
    if defined(linux) and findExe("setpriv").len > 0:
      # a run, or a display, ends when the runner does, even killed outright
      result.prefix = @[findExe("setpriv"), "--pdeathsig", "TERM", "--"]
  result.slots = if result.xvfb.len > 0: min(opts.jobs, result.files.len) else: 1
  result.runSlots = min(opts.runs, result.slots)
  for key, value in envPairs():
    result.env.add key & "=" & value
    if result.xvfb.len == 0 or key notin ["DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR"]:
      result.runEnv.add key & "=" & value
  if "-d:addressSanitizer" in opts.flags:
    let suppression = testDir / "times-lsan.supp"
    let lsanOptions = getEnv("LSAN_OPTIONS")
    let lsanEnv = "LSAN_OPTIONS=suppressions=\"" & suppression & "\"" &
      (if lsanOptions.len > 0: ":" & lsanOptions else: "")
    var hasLsanEnv = false
    for i in 0 ..< result.runEnv.len:
      if result.runEnv[i].startsWith("LSAN_OPTIONS="):
        result.runEnv[i] = lsanEnv
        hasLsanEnv = true
    if not hasLsanEnv:
      result.runEnv.add lsanEnv
  if result.xvfb.len > 0:
    # Wayland's default socket is looked for in the runtime folder: an empty
    # one keeps every window on Xvfb, as on CI.
    let runtime = result.logDir / "runtime"
    createDir(runtime)
    setFilePermissions(runtime, {fpUserRead, fpUserWrite, fpUserExec})
    result.runEnv.add "XDG_RUNTIME_DIR=" & runtime
  result.build = @["--hints:off",
    "--parallelBuild:" & $max(1, countProcessors() div result.slots)]
  # The longest runs first (new files count as longest), the files that run
  # alone last: they wait for the others anyway.
  let times = readTimes(result.binDir / TimesFile)
  proc cost(f: TestFile): (bool, float64, float64) =
    let t = times.getOrDefault(f.name, (Inf, Inf))
    (f.alone, -t.run, -t.compile)
  var order = toSeq(0 ..< result.files.len)
  let files = result.files
  order.sort(proc (a, b: int): int = cmp(cost(files[a]), cost(files[b])))
  for i in order:
    let f = result.files[i]
    if f.joined and f.alone:
      result.later.add i # no compile of its own; it waits to run alone
    elif f.joined:
      result.queue.add (i, runStep)
    else:
      result.queue.add (i, compileStep)

func limit(timeout: Duration; f: TestFile; step: Step): Duration =
  ## How long `step` of `f` may take, when a run may take `timeout`.
  if step == compileStep or f.compiles: timeout * 4 else: timeout

proc start(r: Runner; i: int; step: Step): Job =
  let f = r.files[i]
  result = Job(file: i, step: step, started: getMonoTime())
  if step == compileStep:
    let args = if f.reject:
                 @["--compileOnly", "--path:" & r.testDir.parentDir / "src",
                   "--nimcache:" & r.logDir / "cache-" & f.path.extractFilename]
               else: @["--out:" & f.exe]
    when not defined(posix):
      spawnLimit = limit(r.opts.timeout, f, step)
    result.pid = spawn(@[r.nim, "c"] & r.build & r.opts.flags & args & @[f.path], r.env, f.log)
    lowPriority(result.pid)
  else:
    var env = r.runEnv
    when defined(posix):
      if r.xvfb.len > 0:
        result.display = startDisplay(r.prefix, r.xvfb, r.env, r.logDir / f.name & ".xvfb.log")
        env.add "DISPLAY=:" & $result.display.number
    let argv = if f.joined: @[r.aggregate, f.name.changeFileExt("")] else: @[f.exe]
    when not defined(posix):
      spawnLimit = limit(r.opts.timeout, f, step)
    result.pid = spawn(r.prefix & argv, env, f.log)

proc report(r: var Runner; f: var TestFile) =
  inc r.reported
  f.done = true
  let output = if fileExists(f.log): readFile(f.log) else: ""
  let took = if f.reject: ""
             else: " (compile " & seconds(f.took[compileStep]) & (if f.took[runStep] >
               Duration(): ", run " & seconds(f.took[runStep]) else: "") & ")"
  let verdict =
    if f.first.len == 0: (if f.failure.len == 0: ": passed" else: ": FAILED, " & f.failure)
    elif f.failure.len == 0: ": FLAKY, passed alone (its first run: " & f.first & ")"
    else: ": FAILED again alone, " & f.failure & " (its first run: " & f.first & ")"
  echo "[", align($r.reported, len($r.files.len)), "/", r.files.len, "] ", f.name, verdict, took
  if output.len > 0:
    stdout.write output
    if not output.endsWith("\n"):
      stdout.write "\n"
  elif f.failure.len > 0:
    echo "  (no output)"
  flushFile(stdout)

proc finish(r: var Runner; j: var Job; e: Ended) =
  ## Step `j` ended as `e`: what follows from it.
  let i = j.file
  r.files[i].took[j.step] = getMonoTime() - j.started
  stopDisplay(j.display)
  template f: untyped = r.files[i]
  if j.step == compileStep and f.reject:
    if e.failure.len == 0:
      f.failure = "compiled, but must not"
    elif f.want.len == 0:
      f.failure = "no `" & ExpectLine.strip & "` line"
    elif f.want notin readFile(f.log):
      f.failure = "did not compile, but without `" & f.want & "`"
    r.report(f)
  elif j.step == compileStep and e.failure.len > 0:
    f.failure = "did not compile, " & e.failure
    r.report(f)
  elif j.step == compileStep and f.alone:
    r.later.add i
  elif j.step == compileStep:
    r.queue.insert((i, runStep), 0)
  else:
    let xlog = r.logDir / f.name & ".xvfb.log"
    if e.failure.len > 0 and fileExists(xlog) and readFile(xlog).len > 0:
      let output = open(f.log, fmAppend)
      output.write "Xvfb's output:\n" & readFile(xlog)
      output.close()
    if fileExists(xlog):
      removeFile(xlog)
    if e.failure.len > 0 and f.first.len == 0 and r.rerun:
      # Run again by itself at the end: a file that fails only beside the
      # others is flaky, one that fails twice a failure. Its output now, in
      # full, so that a flaky file's failure is seen too.
      f.first = e.failure
      echo "[", align("", len($r.files.len) * 2 + 1), "] ", f.name, ": FAILED, ", e.failure,
        " (", seconds(f.took[runStep]), "): it runs again alone at the end"
      let output = if fileExists(f.log): readFile(f.log) else: ""
      stdout.write output
      if output.len > 0 and not output.endsWith("\n"):
        stdout.write "\n"
      removeFile(f.log)
      flushFile(stdout)
      r.later.add i
    else:
      f.failure = e.failure
      r.report(f)

proc next(r: Runner): int =
  ## Where in the queue the next step to start is: a run if one may start,
  ## else a compile; -1 for none.
  let runsFree = r.jobs.countIt(it.step == runStep) < r.runSlots
  for k, (i, step) in r.queue:
    if step == compileStep or runsFree:
      return k
  -1

proc aggregateSource(names: seq[string]): string =
  ## The one program: each name is a test module, called as `alltests <name>`.
  result = "## Generated by tests/tester.nim. Not a test file: one program for\n"
  result.add "## the suite. `alltests <name>` runs that test; `alltests --list`\n"
  result.add "## prints the names.\n\n"
  result.add "import std/os\n\n"
  for n in names:
    result.add "from " & n & " import nil\n"
  result.add "\nconst Names = [\n"
  for n in names:
    result.add "  \"" & n & "\",\n"
  result.add "]\n\n"
  result.add "proc run(name: string) =\n"
  result.add "  case name\n"
  for n in names:
    result.add "  of \"" & n & "\": " & n & ".main()\n"
  result.add "  else:\n"
  result.add "    quit \"FAILURE no test \" & name\n\n"
  result.add "when isMainModule:\n"
  result.add "  let args = commandLineParams()\n"
  result.add "  if args.len == 0:\n"
  result.add "    quit \"usage: alltests <name> | alltests --list\"\n"
  result.add "  elif args[0] == \"--list\":\n"
  result.add "    for n in Names:\n"
  result.add "      echo n\n"
  result.add "  else:\n"
  result.add "    run(args[0])\n"

proc writeIfChanged(path, text: string) =
  if not fileExists(path) or readFile(path) != text:
    writeFile(path, text)

proc ensureAggregate(path: string; names: seq[string]) =
  ## Writes `path` as nimpretty would, and leaves it when it already matches,
  ## so a warm compile is not a rewrite.
  let raw = path & ".raw"
  writeFile(raw, aggregateSource(names))
  let pretty = findExe("nimpretty")
  if pretty.len > 0:
    let code = execShellCmd(quoteShellCommand([pretty, "--indent:2", "--maxLineLen:100", raw]))
    if code != 0:
      quit "FAILURE nimpretty failed on the generated test program"
  writeIfChanged(path, readFile(raw))
  removeFile(raw)

proc waitFor(pid: Pid; limit: Duration): Ended =
  ## Until `pid` ends, or `limit` passes (it is then stopped).
  let started = getMonoTime()
  while true:
    result = ended(pid)
    if result.done:
      return
    if stopSignal != 0:
      stop(pid)
      return Ended(done: true, failure: "stopped")
    if getMonoTime() - started > limit:
      stop(pid)
      return Ended(done: true, failure: "timed out after " & $limit.inSeconds & " s, stopped")
    sleep 20

proc compileAggregate(r: var Runner) =
  ## Compiles the one program, if any file joins it. A failure stops the run:
  ## `--separate` is the way around a program that does not build.
  var names: seq[string] = @[]
  for f in r.files:
    if f.joined:
      names.add f.name.changeFileExt("")
  if names.len == 0:
    return
  names.sort()
  let src = r.testDir / AggregateFile
  ensureAggregate(src, names)
  r.aggregate = r.binDir / "alltests".addFileExt(ExeExt)
  let log = r.logDir / "alltests.compile.log"
  let compilers = r.memory.compileJobs(countProcessors())
  let args = @[r.nim, "c", "--hints:off", "--parallelBuild:" & $compilers,
    "--out:" & r.aggregate] & r.opts.flags & @[src]
  echo "Compiling ", names.len, " tests as one binary, ", compilers, " C compilers at a time"
  let started = getMonoTime()
  var pid: Pid
  when not defined(posix):
    spawnLimit = r.opts.timeout * 4
  try:
    pid = spawn(args, r.env, log)
  except OSError as e:
    quit "FAILURE cannot compile the test binary: " & e.msg
  let e = waitFor(pid, r.opts.timeout * 4)
  r.aggregateTook = getMonoTime() - started
  if e.failure.len > 0:
    let output = if fileExists(log): readFile(log) else: ""
    if output.len > 0:
      stdout.write output
      if not output.endsWith("\n"):
        stdout.write "\n"
    quit "FAILURE the test binary did not compile, " & e.failure &
      ". Run again with --separate."
  echo "  one binary in ", seconds(r.aggregateTook)

proc runAll(r: var Runner) =
  ## Runs everything, unless a signal stops the runner. The one program is
  ## compiled first, so a run never starts before it exists.
  r.compileAggregate()
  while r.reported < r.files.len and stopSignal == 0:
    if r.jobs.len == 0 and r.queue.len == 0:
      # all the others are done: the files that run alone, one by one
      doAssert r.later.len > 0, "nothing left to start"
      for i in r.later:
        r.queue.add (i, runStep)
      r.later.setLen 0
      (r.slots, r.runSlots) = (1, 1)
    var k = r.next
    while r.jobs.len < r.slots and k >= 0 and r.memory.mayStart(r.jobs.len):
      let (i, step) = r.queue[k]
      r.queue.delete k
      try:
        r.jobs.add r.start(i, step)
        r.memory.recordStart(r.jobs.len)
      except OSError as e:
        r.files[i].failure = "could not start: " & e.msg
        r.report(r.files[i])
      k = r.next
    sleep 10
    k = 0
    while k < r.jobs.len:
      var e = ended(r.jobs[k].pid)
      let most = limit(r.opts.timeout, r.files[r.jobs[k].file], r.jobs[k].step)
      if not e.done and getMonoTime() - r.jobs[k].started > most:
        stop(r.jobs[k].pid)
        e = Ended(done: true, failure: "timed out after " & $most.inSeconds & " s, stopped")
      if e.done:
        r.finish(r.jobs[k], e)
        r.jobs.delete k
      else:
        inc k

proc main() =
  var r = initRunner(parseOptions(commandLineParams()))
  when defined(posix):
    for sig in [SIGINT, SIGTERM, SIGHUP]:
      discard signal(sig, interrupted)
  let alone = r.files.countIt(it.alone)
  echo "Testing ", r.files.len, " files", r.opts.flags.mapIt(" " & it).join, " (", r.slots,
    " at a time, ", r.runSlots, (if r.runSlots == 1: " run" else: " runs"),
    (if r.xvfb.len > 0: ", each on a display of its own" else: ""),
    (if alone > 0: "; " & $alone & " run alone at the end" else: ""), ")"
  if r.xvfb.len == 0 and r.opts.jobs > 1:
    echo "  no Xvfb: one file at a time, on the display this environment has"
  let began = getMonoTime()
  try:
    r.runAll()
  finally:
    for j in r.jobs.mitems:
      stop(j.pid)
      stopDisplay(j.display)
    removeDir(r.logDir)
  r.writeTimes()
  if stopSignal != 0:
    quit "Stopped by signal " & $stopSignal & " (" & $r.reported & " of " & $r.files.len &
      " files done)"
  var slowest = r.files.filterIt(not it.reject)
  slowest.sort(proc (a, b: TestFile): int =
    cmp(b.took[compileStep] + b.took[runStep], a.took[compileStep] + a.took[runStep]))
  let aloneRuns = r.files.filterIt(it.alone).mapIt(it.took[runStep])
  echo r.files.len, " test files in ", seconds(getMonoTime() - began),
    (if alone > 0: " (the " & $alone & " run alone: " &
      seconds(aloneRuns.foldl(a + b, Duration())) & ")" else: ""),
    "; the slowest: ", slowest[0 ..< min(3, slowest.len)].mapIt(it.name & " " &
      seconds(it.took[compileStep] + it.took[runStep])).join(", ")
  let failed = r.files.filterIt(it.failure.len > 0)
  let flaky = r.files.filterIt(it.failure.len == 0 and it.first.len > 0)
  for f in flaky:
    echo "  FLAKY ", f.name, ": ", f.first, ", then passed alone"
  for f in failed:
    echo "  FAILED ", f.name, ": ", f.failure,
      (if f.first.len > 0: " (twice: first " & f.first & ")" else: "")
  let flakyText = $flaky.len & " flaky (failed, then passed alone)" &
    (if flaky.len > 0: ": " & flaky.mapIt(it.name).join(", ") else: "")
  if r.memory.waitNote.len > 0:
    echo "  ", r.memory.waitNote
  if failed.len > 0:
    quit "FAILURE " & $failed.len & " of " & $r.files.len & " test files failed: " &
      failed.mapIt(it.name).join(", ") & "; " & flakyText
  echo "All ", r.files.len, " test files passed; 0 failed, ", flakyText, "."

when isMainModule:
  main()
