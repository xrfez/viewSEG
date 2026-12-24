## An expired wait reports its caller even if the process then exits silently.
## Seen to fail with the timeout diagnostic removed: the child printed nothing.
## The child call works through both the combined and standalone binaries.

import std/[assertions, os, osproc, strutils, times]
import utils/waiting

template wrappedWait(): bool =
  waitUntil(false, initDuration())

template sourceLine(): int = instantiationInfo().line

const WaitLine = sourceLine() + 2
proc forceTimeouts() =
  let direct = waitUntil(false, initDuration())
  let wrapped = wrappedWait()
  if direct or wrapped: quit(2)
  quit(1)

proc main*() =
  if commandLineParams() == @["twaiting", "timeout"]:
    doAssert waitUntil(true)
    forceTimeouts()
  else:
    let (output, code) = execCmdEx(quoteShellCommand([getAppFilename(), "twaiting", "timeout"]))
    doAssert code == 1, "forced wait exit " & $code & ": " & output
    let expected = @["twaiting.nim:" & $WaitLine & ": wait timed out",
      "twaiting.nim:" & $(WaitLine + 1) & ": wait timed out"]
    doAssert output.strip.splitLines == expected, "wrong timeout locations: " & output

when isMainModule:
  main()
