## Dear ImGui's checks do not abort a release build: `utils/assertprobe.nim` is
## built with `-d:release` and makes two checks fail while the frontend runs. It
## must carry on and show both in the Messages window.
##
## A new failed check is also appended to the session log and flushed at once, so a death
## right after it leaves its line (`logChecksTo`). Seen to fail: with the append in
## `viewsegImAssert` removed, the log file did not exist; with `logChecksTo` not called by
## the test, the same.
##
## Seen to fail: without the force-included `imassert.h` (asserts.nim's
## `passC`), the release probe died with SIGABRT at the first check.
##
## The first build of the probe compiles Dear ImGui in release mode, which
## takes a minute; later runs reuse its cache. Needs a display, like tgui.
##
## Needs a display: it builds and starts the window code, which the Windows
## job (no display, no GLFW) does not.
##
## Compiles the program: it builds the window code in release mode.

import std/[os, osproc, strutils]
import viewSEG/ui/imgui/asserts {.all.}

proc main*() =
  block check_line_reaches_the_log_at_once:
    let log = getTempDir() / ("viewseg_assertlog_" & $getCurrentProcessId() & ".log")
    try:
      logChecksTo(log)
      viewsegImAssert("a == b", "some/dir/imgui.cpp", 42)
      viewsegImAssert("a == b", "some/dir/imgui.cpp", 42) # a repeat adds no line
      viewsegImAssert("c", "imgui.cpp", 7)
      logChecksTo("")
      viewsegImAssert("d", "imgui.cpp", 8) # not logged once switched off
      let lines = readFile(log).splitLines
      doAssert lines.len == 3 and lines[2] == "", $lines
      doAssert "`a == b` failed (imgui.cpp:42)" in lines[0], lines[0]
      doAssert "`c` failed (imgui.cpp:7)" in lines[1], lines[1]
    finally:
      removeFile(log)

  let
    testDir = currentSourcePath().parentDir
    exe = getTempDir() / ("viewseg_assertprobe_" & $getCurrentProcessId()).addFileExt(ExeExt)
  try:
    let build = execCmdEx(quoteShellCommand([getCurrentCompilerExe(), "c", "-d:release",
      "--hints:off", "--warnings:off", "--path:" & testDir.parentDir / "src", "-o:" & exe,
      testDir / "utils" / "assertprobe.nim"]))
    doAssert build.exitCode == 0, "the probe did not build:\n" & build.output
    let (output, code) = execCmdEx(quoteShell(exe))
    # (the probe's output holds the two checks it makes fail on purpose, so it is shown
    # only when an assertion below fails)
    doAssert code == 0, "the release probe exited with " & $code & ":\n" & output
    doAssert "Internal display error: Dear ImGui's check" in output, output
  finally:
    removeFile(exe)

when isMainModule:
  main()
