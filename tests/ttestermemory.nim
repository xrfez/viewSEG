## The runner's memory limit (`tests/utils/memorygate`, tests/tester.nim):
##
## - `MemAvailable` is read from the text of `/proc/meminfo`, with and without
##   the line; `NIM_DEV_MIN_GB` is 6 when not set or no number;
## - a job waits only beside another, the file is read at most once a second,
##   and the C compilers of the one compile fit the memory;
## - on Linux, a copy of the runner in a folder of its own runs small tests:
##   one at a time with `NIM_DEV_MIN_GB=9999`, beside each other with 0, and
##   the one compile under 9999 runs two C compilers at once.
##
## Seen to fail: with the gate not asked by the runner, the tests under 9999
## found each other running; with `going == 0` not allowed, a gate short of
## memory never started a job; with the file read at every call, the second
## call within a second saw the new text; with the compile given one compiler
## a core, more than two ran at once.

import std/[monotimes, options, os, osproc, sequtils, strutils, tempfiles, times]
import utils/memorygate

const Probe = """
import std/[os, sequtils]

proc main*() =
  let dir = getEnv("MEMORY_PROBE_DIR")
  let me = dir / "NAME.going"
  writeFile(me, "")
  writeFile(dir / "NAME.started", "")
  if getEnv("MEMORY_PROBE_TOGETHER") == "1":
    var waited = 0
    while toSeq(walkFiles(dir / "*.started")).len < 3:
      doAssert waited < 120_000, "NAME ran without the others beside it"
      sleep 50
      waited += 50
  else:
    sleep 1500
    let going = toSeq(walkFiles(dir / "*.going"))
    doAssert going.len == 1, "beside each other: " & $going
  removeFile(me)

when isMainModule:
  main()
"""

const CountingCompiler = """#!/bin/sh
# gcc, noting how many of these run at once
: > "$MEMORY_PROBE_DIR/cc.$$"
sleep 0.5
ls "$MEMORY_PROBE_DIR" | grep -c '^cc[.]' >> "$MEMORY_PROBE_DIR/at-once"
rm "$MEMORY_PROBE_DIR/cc.$$"
exec gcc "$@"
"""

proc rules(dir: string) =
  block the_parse:
    let text = "MemTotal:       65000000 kB\nMemFree:         1000 kB\n" &
      "MemAvailable:   12345678 kB\nBuffers:  5 kB\n"
    doAssert availableKb(text) == some(12345678'i64)
    doAssert availableKb("MemTotal: 65000000 kB\nMemFree: 1000 kB\n").isNone
    doAssert availableKb("MemAvailable: kB\n").isNone
    doAssert availableKb("").isNone

  block the_variable:
    doAssert minGb("") == 6.0
    doAssert minGb("many") == 6.0
    doAssert minGb("12x") == 6.0
    doAssert minGb("nan") == 6.0
    doAssert minGb("0") == 0.0
    doAssert minGb("2.5") == 2.5
    doAssert minGb("9999") == 9999.0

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
    doAssert not g.mayStart(1, at(0))
    doAssert not g.mayStart(1, at(10))
    doAssert g.waitNote == "waited for memory 1 time, up to 1 job at once", g.waitNote
    put(6.0)
    doAssert not g.mayStart(1, at(999)), "read again within a second"
    doAssert g.mayStart(1, at(1000))
    put(1.0)
    doAssert not g.mayStart(2, at(2000))
    doAssert g.waitNote == "waited for memory 2 times, up to 2 jobs at once", g.waitNote

  block no_meminfo_no_limit:
    var g = initMemoryGate(9999, dir / "not-there")
    doAssert g.mayStart(31, at(0))
    doAssert g.compileJobs(32, at(0)) == 32
    doAssert g.waitNote == ""

  block the_compilers:
    proc jobs(free, least: float; most: int): int =
      put(free)
      var g = initMemoryGate(least, file)
      g.compileJobs(most, at(0))
    doAssert jobs(12, 6, 32) == 8
    doAssert jobs(6.5, 6, 32) == 2
    doAssert jobs(1, 6, 32) == 2
    doAssert jobs(100, 6, 32) == 32
    doAssert jobs(100, Inf, 32) == 2
    doAssert jobs(1, 6, 1) == 1

proc runner(dir: string) =
  ## The runner itself, copied with its helpers so that its one program, its
  ## `bin/` and its caches are not this suite's.
  let tests = currentSourcePath().parentDir
  createDir(dir / "tests" / "utils")
  for name in ["tester.nim", "utils/displaytests.nim", "utils/memorygate.nim",
      "utils/xdisplay.nim"]:
    copyFile(tests / name, dir / "tests" / name)
  for (name, head) in [("ta", ""), ("tb", ""), ("tc", "## Separate binary: the test says so\n"),
      ("td", "## Runs alone: the test says so\n")]:
    writeFile(dir / "tests" / name & ".nim", head & Probe.replace("NAME", name))
  let exe = dir / "tester".addFileExt(ExeExt)
  let (built, buildCode) = execCmdEx(quoteShellCommand([getCurrentCompilerExe(), "c",
    "--hints:off", "--warnings:off", "--nimcache:" & dir / "cache-tester", "--out:" & exe,
    dir / "tests" / "tester.nim"]))
  doAssert buildCode == 0, built

  let marks = dir / "marks"

  proc run(least: string; together: bool; jobs: int; files: seq[string] = @[];
      cache = "cache"): string =
    removeDir(marks)
    createDir(marks)
    putEnv("MEMORY_PROBE_DIR", marks)
    putEnv("MEMORY_PROBE_TOGETHER", if together: "1" else: "0")
    putEnv(MinGbVar, least)
    let (output, code) = execCmdEx(quoteShellCommand(@[exe, "--jobs:" & $jobs, "--runs:3",
      "--once", "--nimcache:" & dir / cache] & files))
    doAssert code == 0, output
    let count = if files.anyIt(not it.startsWith("-")): 2 else: 4
    doAssert "All " & $count & " test files passed" in output, output
    output

  let before = (getEnv(MinGbVar), existsEnv(MinGbVar))
  defer:
    if before[1]: putEnv(MinGbVar, before[0])
    else: delEnv(MinGbVar)
  let few = $min(2, countProcessors()) & " C compilers at a time"

  block short_of_memory_one_at_a_time:
    let output = run("9999", together = false, jobs = 4)
    doAssert few in output, output
    # the last line but the counts, which stay last
    let lines = output.strip.splitLines
    doAssert lines[^2].strip == "waited for memory 2 times, up to 1 job at once", output

  block the_one_compile_keeps_to_them:
    let compiler = dir / "counting-gcc"
    writeFile(compiler, CountingCompiler)
    setFilePermissions(compiler, {fpUserRead, fpUserWrite, fpUserExec})
    # a cache of its own, so that there is C to compile; two files that are
    # both in the one program, so that no other compile runs
    discard run("9999", together = false, jobs = 1,
      files = @["ta", "tb", "--gcc.exe:" & compiler], cache = "cache-counted")
    let atOnce = readFile(marks / "at-once").splitWhitespace.mapIt(parseInt(it))
    doAssert max(atOnce) == min(2, countProcessors()), "C compilers at once: " & $atOnce

  block one_job_never_waits:
    let output = run("9999", together = false, jobs = 1)
    doAssert "waited for memory" notin output, output
    doAssert output.strip.splitLines[^2].strip.len > 0, "an empty note:\n" & output

  if findExe("Xvfb").len > 0: # without it the runner takes one file at a time
    block enough_memory_beside_each_other:
      let output = run("0", together = true, jobs = 4)
      doAssert "waited for memory" notin output, output

proc main*() =
  let dir = createTempDir("viewSEG-ttestermemory-", "")
  defer: removeDir(dir)
  rules(dir)
  when defined(linux):
    runner(dir)

when isMainModule:
  main()
