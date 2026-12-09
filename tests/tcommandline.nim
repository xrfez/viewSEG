## The command line: files to open, the options that print and exit, `--`
## for a file named like an option, and a bad option refused; agent
## control's options (`--mcp`, `--mcp-stdio`, `--mcp-call` with its tool,
## arguments and `--png`) and the socket `--paths` reports; `--reset-windows`,
## and what `--help` says of it.
##
## Seen to fail: with the coordinate check's expected easting changed, `coordsCheck` failed; with `--` not ending the options, `dashDash` refused
## "-odd.sgy" as an unknown argument; with `--mcp-call`'s arguments read as
## files, `agentOptions` saw "unknown argument --png=shot.png"; before
## `--reset-windows` was known, `resetWindows` saw "unknown argument
## --reset-windows"; with `--mcp-level` read as an unknown argument,
## `mcpLevel` found the run was an error; before `--project-by-agent` was known,
## `project` saw "unknown argument --project-by-agent". A positional project.nif used to
## stay among the files to browse after opening the default project.
## Passing absent grid directories to the coordinate check made `coordsCheck` fail.
## Treating /opt as its own parent hid /grids from the coordinate check.
## With the old bridge help, the offline prompt help check fails.
## With a bad `--fullscreen` value ignored, the first bad one fails the `fullscreen` block.

import std/[options, os, strutils, tempfiles]
import viewSEG
import viewSEG/core/[agentlevels, coords]
import viewSEG/platform/paths

proc main*() =

  block files:
    let c = parseCommandLine(["shot.sgd", "../data/survey.sgy"])
    doAssert c.action == caRun and c.files == @["shot.sgd", "../data/survey.sgy"], $c
    doAssert parseCommandLine([]).action == caRun and parseCommandLine([]).files.len == 0
    doAssert parseCommandLine(["", "a.sgy"]).files == @["a.sgy"], "an empty argument was kept"

  block printAndExit:
    doAssert parseCommandLine(["--version"]).action == caVersion
    doAssert parseCommandLine(["-v"]).action == caVersion
    doAssert parseCommandLine(["a.sgy", "--paths"]).action == caPaths
    doAssert parseCommandLine(["--where"]).action == caPaths
    doAssert parseCommandLine(["-h"]).action == caHelp
    doAssert parseCommandLine(["--coords-check"]).action == caCoordsCheck

  block coordsCheck:
    let dir = createTempDir("viewseg-coords-check-", "")
    defer: removeDir(dir)
    var ctx = currentContext()
    ctx.appDir = dir / "bin"
    let (text, ok) = coordsCheckReport(ctx)
    when HaveCoords:
      doAssert ok, text
      doAssert "500000.000 0.000" in text and text.startsWith("PROJ "), text
      doAssert "EPSG dataset" in text, text
      doAssert "grids: " & (ctx.appDir / GridFolderName) & " (not there)" in text, text
    else:
      doAssert not ok and "no coordinate library" in text, text

  block coordsCheckAtRoot:
    when HaveCoords:
      let ctx = PathContext(os: ofLinux, appDir: "/opt",
        env: proc (name: string): string = "",
        isDir: proc (path: string): bool = false,
        isWritableDir: proc (path: string): bool = false)
      let (text, ok) = coordsCheckReport(ctx)
      doAssert ok and "\ngrids: /grids (not there)\n" in text,
        "the coordinate check must report /grids: " & text

  block dashDash:
    let c = parseCommandLine(["a.sgy", "--", "-odd.sgy", "--version"])
    doAssert c.action == caRun and c.files == @["a.sgy", "-odd.sgy", "--version"], $c

  block badOption:
    let c = parseCommandLine(["--open", "a.sgy"])
    doAssert c.action == caError and c.error == "unknown argument --open", $c

  block agentOptions:
    let on = parseCommandLine(["--mcp", "a.sgy"])
    doAssert on.action == caRun and on.agent and on.socket == "" and on.files == @["a.sgy"], $on
    let at = parseCommandLine(["a.sgy", "--mcp=/run/v.sock"])
    doAssert at.action == caRun and at.agent and at.socket == "/run/v.sock", $at
    doAssert not parseCommandLine(["a.sgy"]).agent, "agent control is off by default"
    doAssert parseCommandLine(["--mcp="]).action == caError
    doAssert parseCommandLine(["--mcpx"]).action == caError
    doAssert parseCommandLine(["--", "--mcp"]).files == @["--mcp"]
    let bridge = parseCommandLine(["--mcp-stdio"])
    doAssert bridge.action == caMcpStdio and bridge.socket == ""
    doAssert "Prompts are available before the desktop starts. Tool calls use its socket." in
      Help.splitWhitespace.join(" "), "the bridge help should describe offline prompts"
    doAssert parseCommandLine(["--mcp-stdio=/s.sock", "x"]).socket == "/s.sock"
    let call = parseCommandLine(["--mcp-call=/s.sock", "state", """{"parts":["jobs"]}""",
      "--png=shot.png"])
    doAssert call.action == caMcpCall and call.socket == "/s.sock" and call.tool == "state" and
      call.arguments == """{"parts":["jobs"]}""" and call.png == "shot.png", $call
    doAssert parseCommandLine(["--mcp-call", "wait"]).arguments == ""
    for bad in [@["--mcp-call"], @["--mcp-call", "a", "{}", "c"], @["--mcp-call", "a", "--x"]]:
      doAssert parseCommandLine(bad).action == caError, $bad

  block mcpLevel:
    let c = parseCommandLine(["--mcp-level=change", "a.sgy"])
    doAssert c.action == caRun and c.agentLevel.isSome and c.agentLevel.get == alChange
    doAssert c.files == @["a.sgy"], $c
    doAssert parseCommandLine(["a.sgy"]).agentLevel.isNone
    doAssert parseCommandLine(["--mcp-level=look"]).agentLevel.get == alLook
    doAssert parseCommandLine(["--mcp-level=keep"]).agentLevel.get == alKeep
    doAssert parseCommandLine(["--mcp-level=write"]).agentLevel.get == alWrite
    let bare = parseCommandLine(["--mcp-level"])
    doAssert bare.action == caError and "look" in bare.error and "write" in bare.error, bare.error
    let empty = parseCommandLine(["--mcp-level="])
    doAssert empty.action == caError and "look" in empty.error and "write" in empty.error
    let bad = parseCommandLine(["--mcp-level=fly"])
    doAssert bad.action == caError and "fly" in bad.error and "look" in bad.error and
      "write" in bad.error and "unknown argument" notin bad.error, bad.error
    let after = parseCommandLine(["--", "--mcp-level=look"])
    doAssert after.agentLevel.isNone and after.files == @["--mcp-level=look"], $after
    doAssert "--mcp-level" in Help and "does not change the settings" in Help, Help

  block fullscreen:
    doAssert parseCommandLine(["--fullscreen=-1920,0"]).fullscreen == some((-1920, 0))
    for bad in ["--fullscreen=", "--fullscreen=1", "--fullscreen=a,0", "--fullscreen=1,2,3",
        "--fullscreen=99999999999999999999,0"]:
      doAssert parseCommandLine([bad]).action == caError, bad

  block project:
    let c = parseCommandLine(["--project=/p/Job", "--project-by-agent"])
    doAssert c.action == caRun and c.project == some("/p/Job") and c.projectByAgent, $c
    let typed = parseCommandLine(["--project=/p/Job"])
    doAssert typed.project == some("/p/Job") and not typed.projectByAgent, "a user's is the user's"
    let folder = "Field Project"
    let document = parseCommandLine(["--", folder / "project.nif"])
    doAssert document.project.isNone and document.files == @[folder / "project.nif"], $document
    let mixed = parseCommandLine(["record.sgy", folder / "project.nif"])
    doAssert mixed.project.isNone and mixed.files == @["record.sgy", folder / "project.nif"]
    doAssert parseCommandLine([folder]).files == @[folder] # checked on the open job
    doAssert parseCommandLine(["--project"]).project == some("")
    doAssert parseCommandLine(["a.sgy"]).project.isNone

  block resetWindows:
    let c = parseCommandLine(["--reset-windows", "a.sgy"])
    doAssert c.action == caRun and c.resetWindows and c.files == @["a.sgy"], $c
    doAssert not parseCommandLine(["a.sgy"]).resetWindows, "off by default"
    doAssert parseCommandLine(["a.sgy", "--reset-windows", "--mcp"]).resetWindows
    let after = parseCommandLine(["--", "--reset-windows"])
    doAssert not after.resetWindows and after.files == @["--reset-windows"], $after
    doAssert "--reset-windows" in Help and "primary screen" in Help and
      "Window > Reset the windows" in Help, Help

  block pathsReportsTheSocket:
    let report = pathsReport(currentContext())
    doAssert "\nagent socket: " in report and "viewSEG.sock\n" in report, report

when isMainModule:
  main()
