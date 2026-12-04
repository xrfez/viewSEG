## Folder launch capture follows the SDL link mode chosen by the build configuration.
## Seen to fail when the build fell back to shared SDL without `-d:sdlShared`.

when defined(linux):
  import std/[os, osproc, strtabs, tempfiles]

  const probe = """
import folderlaunch

static:
  doAssert canCaptureFolderLaunches == defined(expectCapture),
    "folder launch capture must match the selected SDL link mode"
"""
  const pkgConfig = """
#!/bin/sh
case "$1" in
  --variable=libdir) printf '%s\n' "$PWD/lib" ;;
esac
"""

proc main*() =
  ## Checks static SDL, automatic shared fallback, and explicitly shared SDL.
  when defined(linux):
    let root = currentSourcePath().parentDir.parentDir
    let work = createTempDir("viewseg-grid-launch-", "")
    defer: removeDir(work)
    copyFile(root / "config.nims", work / "config.nims")
    writeFile(work / "probe.nim", probe)
    writeFile(work / "pkg-config", pkgConfig)
    setFilePermissions(work / "pkg-config", {fpUserRead, fpUserWrite, fpUserExec})
    createDir(work / "lib")
    let env = newStringTable(modeCaseSensitive)
    for key, value in envPairs(): env[key] = value
    env["PATH"] = work & PathSep & getEnv("PATH")

    proc check(mode: string; flags: openArray[string]) =
      let args = @[getCurrentCompilerExe(), "c", "--compileOnly", "--skipParentCfg",
        "--skipUserCfg", "--hints:off", "--warnings:off", "--path:" & root / "tests/utils",
        "--nimcache:" & work / "cache"] & @flags & @[work / "probe.nim"]
      let (output, code) = execCmdEx(quoteShellCommand(args), env = env, workingDir = work)
      doAssert code == 0, mode & ": " & output

    check("automatic shared SDL", [])
    writeFile(work / "lib/libSDL3.a", "")
    check("static SDL", ["-d:expectCapture"])
    check("explicit shared SDL", ["-d:sdlShared"])

when isMainModule:
  main()
