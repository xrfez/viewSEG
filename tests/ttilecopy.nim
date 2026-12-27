## A tile of samples is never copied by accident: the compiler refuses the implicit
## `=dup` of `core/tiles.Tile` (a sink argument read again later), as it refuses `=copy`.
## `utils/tilecopyprobe.nim` takes such a tile and is built on its own; the build must fail
## with the refusal. Not seen to fail by the `=dup` line: with that line removed the
## probe still fails with the same message, because the compiler already refuses the
## implicit copy through `=copy`. This test guards the refusal, not the line.

import std/[os, osproc, strutils]

proc main*() =
  let
    testDir = currentSourcePath().parentDir
    exe = getTempDir() / ("viewseg_tiledup_" & $getCurrentProcessId())
  try:
    let build = execCmdEx(quoteShellCommand([getCurrentCompilerExe(), "c", "--hints:off",
      "--warnings:off", "--path:" & testDir.parentDir / "src", "-o:" & exe,
      testDir / "utils" / "tilecopyprobe.nim"]))
    doAssert build.exitCode != 0, "a copy of Tile built: " & build.output
    doAssert "'=dup' is not available for type <Tile>" in build.output, build.output
  finally:
    removeFile(exe)

when isMainModule:
  main()
