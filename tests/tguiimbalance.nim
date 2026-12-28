## A GUI test run fails when Dear ImGui finds a mistake in what the program
## draws: a Pop...() with nothing to pop, a Begin without its End, a leaked ID.
## A debug build aborts at the check; a release build carries on, and `run`
## raises at its end for a run with a frame hook. `utils/imbalanceprobe.nim` is
## built in both modes and makes one such mistake on request.
##
## Seen to fail: with the `stray` exit-code assertion reversed to expect success,
## the debug probe failed the assertion.
##
## Needs a display: run under the tester, which gives each file its own.
##
## Compiles the program: it builds the window code, debug and release.

import std/[os, osproc, strutils]

proc probe(mode: string) =
  let
    testDir = currentSourcePath().parentDir
    exe = getTempDir() / ("viewseg_imbalance_" & mode & "_" & $getCurrentProcessId()).addFileExt(ExeExt)
  try:
    var args = @[getCurrentCompilerExe(), "c", "--hints:off", "--warnings:off",
      "--path:" & testDir.parentDir / "src", "-o:" & exe]
    if mode == "release": args.add "-d:release"
    args.add testDir / "utils" / "imbalanceprobe.nim"
    let build = execCmdEx(quoteShellCommand(args))
    doAssert build.exitCode == 0, "the probe did not build:\n" & build.output
    let fine = execCmdEx(quoteShellCommand([exe, "ok"]))
    doAssert fine.exitCode == 0, mode & ": a balanced run must pass:\n" & fine.output
    # The debug probe aborts on purpose. A core limit of 1 byte keeps the system's crash
    # handler from filing a report of it (a limit of 0 does not, for a piped handler).
    let quiet = when defined(linux): @["prlimit", "--core=1", "--"] else: @[]
    let bad = execCmdEx(quoteShellCommand(quiet & @[exe, "stray"]))
    doAssert bad.exitCode != 0, mode & ": a Pop with nothing pushed must fail the run"
    doAssert "PopStyleColor" in bad.output, mode & ":\n" & bad.output
  finally:
    removeFile(exe)

proc main*() =
  for mode in ["debug", "release"]:
    probe(mode)
  echo "tguiimbalance: ok"

when isMainModule: main()
