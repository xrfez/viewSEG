## A clipped child still needs EndChild. Leaving it inside the Files condition
## in vibfolderwindow.nim made this check fail at the opening line.

import std/[assertions, os]
from std/parseutils import skip, skipWhitespace
from std/strutils import endsWith

const
  UiDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui" / "imgui"
  Known = ["joindialog.nim", "surveypreviewdraw.nim", "columnstable.nim"]

proc main*() =
  ## Check each conditional BeginChild against its matching EndChild.
  block childWindows:
    for path in walkDirRec(UiDir):
      if path.endsWith(".nim") and path.extractFilename notin Known:
        var stack: seq[tuple[number, indent: int, conditional: bool]] = @[]
        var number = 0
        for line in lines(path):
          inc number
          let indent = line.skipWhitespace()
          let conditional = line.skip("if igBeginChild", indent) > 0
          if conditional or line.skip("discard igBeginChild", indent) > 0:
            stack.add((number, indent, conditional))
          elif stack.len > 0 and line.skip("igEndChild(", indent) > 0:
            let child = stack.pop()
            doAssert not (child.conditional and indent > child.indent),
              path & ":" & $child.number & " closes the child inside its BeginChild condition"

when isMainModule: main()
