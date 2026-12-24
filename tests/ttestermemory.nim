## The tester's job admission, peak concurrency and default parallelism, and
## the longer run limit of a file that compiles the program.
## Seen to fail with the gate bypassed in the runner, permission counted as
## a start, the cache refreshed at every call, overflowing memory parsed
## without recovery, or the default runs calculated from the job limit.
## The nested run also fails without Xvfb if it always expects a wait note.
## Seen to fail: with `or f.compiles` removed from the runner's `limit`, and
## with `compiles` not read from the header, the marked file was stopped on
## both its runs.

import std/[assertions, monotimes, options, os, tempfiles, times]
from tester import defaultRuns
import utils/memorygate

when defined(linux):
  import std/[osproc, strutils]

proc rules(dir: string) =
  block the_parse:
    let text = """
MemTotal:       65000000 kB
MemFree:         1000 kB
MemAvailable:   12345678 kB
Buffers:  5 kB
"""
    doAssert availableKb(text) == some(12345678'i64)
    doAssert availableKb("MemTotal: 65000000 kB\nMemFree: 1000 kB\n").isNone
    doAssert availableKb("MemAvailable: kB\n").isNone
    doAssert availableKb("").isNone
    doAssert availableKb("MemAvailable: 99999999999999999999999 kB\n").isNone,
      "an out-of-range memory reading must be unknown"

  block the_variable:
    doAssert minGb("") == 6.0, "an empty threshold must use the default"
    doAssert minGb("many") == 6.0
    doAssert minGb("12x") == 6.0, "a partially parsed threshold must use the default"
    doAssert minGb("nan") == 6.0, "a NaN threshold must use the default"
    doAssert minGb("0") == 0.0
    doAssert minGb("2.5") == 2.5
    doAssert minGb("9999") == 9999.0

  block the_runs:
    doAssert defaultRuns(4, 4) == 1
    doAssert defaultRuns(32, 32) == 4
    doAssert defaultRuns(32, 9) == 4, "--jobs:9 must still default to four runs on 32 processors"
    doAssert defaultRuns(32, 1) == 1, "--jobs:1 also limits runs to one"

  block the_compilers:
    func jobs(free, least: float; most: Positive): int =
      compileJobs(some(int64(free * 1024 * 1024)), least, most)
    doAssert jobs(12, 6, 32) == 8
    doAssert jobs(6.5, 6, 32) == 2
    doAssert jobs(1, 6, 32) == 2
    doAssert jobs(100, 6, 32) == 32
    doAssert jobs(100, Inf, 32) == 2
    doAssert jobs(1, 6, 1) == 1
    doAssert compileJobs(none(int64), 6, 32) == 32

  let file = dir / "meminfo"
  proc put(gb: float) =
    writeFile(file, "MemAvailable: " & $int(gb * 1024 * 1024) & " kB\n")
  let start = getMonoTime()
  proc at(ms: int): MonoTime = start + initDuration(milliseconds = ms)

  block the_gate:
    put(5.9)
    var g = initMemoryGate(6, file)
    doAssert g.waitNote == ""
    doAssert g.mayStart(0, at(0)), "with nothing going"
    g.recordStart(1)
    doAssert not g.mayStart(1, at(0))
    doAssert not g.mayStart(1, at(10))
    doAssert g.waitNote == "waited for memory 1 time, up to 1 job at once", g.waitNote
    put(6.0)
    doAssert not g.mayStart(1, at(999)), "read again within a second"
    doAssert g.mayStart(1, at(1000))
    # The second job was allowed but failed to start.
    put(1.0)
    doAssert not g.mayStart(1, at(2000))
    doAssert g.waitNote == "waited for memory 2 times, up to 1 job at once", g.waitNote
    put(6.0)
    doAssert g.mayStart(1, at(3000))
    g.recordStart(2)
    g.recordStart(1)
    put(1.0)
    doAssert not g.mayStart(1, at(4000))
    doAssert g.waitNote == "waited for memory 3 times, up to 2 jobs at once", g.waitNote

  block no_meminfo_no_limit:
    var g = initMemoryGate(9999, dir / "not-there")
    doAssert g.mayStart(31, at(0))
    doAssert g.compileJobs(32, at(0)) == 32
    doAssert g.waitNote == ""

when defined(linux):
  proc copyRunner(dir: string): string =
    ## Copies the runner and its helpers into `dir`/tests, which it returns.
    let tests = currentSourcePath().parentDir
    result = dir / "tests"
    createDir(result / "utils")
    for name in ["tester.nim", "utils/displaytests.nim", "utils/memorygate.nim",
        "utils/xdisplay.nim"]:
      copyFile(tests / name, result / name)

  proc runTester(dir: string; args: openArray[string]): tuple[output: string; exitCode: int] =
    ## Builds the runner copied into `dir` and runs it with `args`.
    execCmdEx(quoteShellCommand(@[getCurrentCompilerExe(), "c", "-r", "--hints:off",
      "--warnings:off", "--nimcache:" & dir / "cache-tester", dir / "tests" / "tester.nim",
      "--nimcache:" & dir / "cache-tests"] & @args))

  proc runner(dir: string) =
    let copy = copyRunner(dir)
    for (name, header) in [("ta", ""), ("tb", "## Separate binary: compile on its own\n"),
        ("tc", "## Runs alone: run after the others\n")]:
      writeFile(copy / name & ".nim", header & "proc main*() = discard\n\nwhen isMainModule: main()\n")

    let previous = getEnv(MinGbVar)
    let wasSet = existsEnv(MinGbVar)
    putEnv(MinGbVar, "9999")
    defer:
      if wasSet: putEnv(MinGbVar, previous)
      else: delEnv(MinGbVar)
    let (output, code) = runTester(dir, ["--jobs:4", "--runs:3", "--once"])
    doAssert code == 0, output
    let lines = output.strip.splitLines
    doAssert lines[^1].startsWith("All 3 test files passed; 0 failed, 0 flaky"), output
    if findExe("Xvfb").len > 0:
      doAssert lines[^2].strip == "waited for memory 1 time, up to 1 job at once", output
    else:
      doAssert "waited for memory" notin output, output

  proc runLimits(dir: string) =
    ## Two files whose runs outlast `--timeout`. The one that says it compiles
    ## the program fails its first run by itself, so that it also runs again.
    const
      Limit = 15 ## seconds; the compile of the two files has four times that
      Slow = "import std/os\n\nproc main*() =\n  sleep " & $((Limit + 3) * 1000) & "\n"
      Main = "\nwhen isMainModule: main()\n"
    let copy = copyRunner(dir)
    writeFile(copy / "tmarked.nim", "## Compiles the program: it only sleeps here\n" & Slow &
      "  if not fileExists(" & (dir / "ran").escape & "):\n" &
      "    writeFile(" & (dir / "ran").escape & ", \"\")\n" &
      "    quit 1\n" & Main)
    writeFile(copy / "tplain.nim", Slow & Main)
    let (output, code) = runTester(dir, ["--jobs:4", "--runs:2", "--timeout:" & $Limit])
    let stopped = "timed out after " & $Limit & " s, stopped"
    doAssert code != 0, output
    doAssert "FLAKY tmarked.nim: exit code 1, then passed alone" in output, output
    doAssert "FAILED tplain.nim: " & stopped & " (twice: first " & stopped & ")" in output, output

proc main*() =
  ## Checks the admission rules and the default limits, and on Linux runs a copy of the
  ## runner: with little memory, and with runs that outlast the time limit.
  let dir = createTempDir("viewSEG-ttestermemory-", "")
  defer: removeDir(dir)
  rules(dir)
  when defined(linux):
    runner(dir)
    runLimits(dir / "limits")

when isMainModule:
  main()
