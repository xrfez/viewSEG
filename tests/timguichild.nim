## Every ImGui child needs its EndChild, whatever BeginChild returned. Seen failing:
## EndChild indented into the if at surveypreviewdraw.nim:175 (closed inside its
## condition), the EndChild before the return at shotlogwindow.nim:785 deleted (returns
## with the child open), and the EndChild at crschooser.nim:208 deleted (never closed).

import std/[assertions, os]
from std/parseutils import skip, skipWhitespace
from std/strutils import endsWith, find, splitLines

const UiDir = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui" / "imgui"

type
  Opening = enum
    whenTrue  ## `if igBeginChild`: the EndChild follows the if
    whenFalse ## `if not igBeginChild`: EndChild then return on the false branch
    always    ## `discard igBeginChild`

  Child = tuple[number, indent: int, opening: Opening]

func isCode(line: string): bool =
  let indent = line.skipWhitespace()
  indent < line.len and line[indent] != '#'

func closes(line: string): bool =
  ## The line calls igEndChild, alone or after a one-line `if x:`.
  let at = line.find("igEndChild(")
  at >= 0 and line.find('#') notin 0..<at

func returns(line: string; indent: int): bool =
  let n = line.skip("return", indent)
  n > 0 and (indent + n == line.len or line[indent + n] == ' ')

func codeLine(lines: seq[string]; i, step: int): int =
  ## The nearest code line from `i` on in direction `step`, or -1.
  result = i
  while result in 0..lines.high and not lines[result].isCode:
    result += step
  if result notin 0..lines.high: result = -1

proc main*() =
  ## Pair each BeginChild with the EndChild that closes it, file by file.
  block childWindows:
    for path in walkDirRec(UiDir):
      if path.endsWith(".nim"):
        let lines = readFile(path).splitLines()
        var stack: seq[Child] = @[]
        for i, line in lines:
          let indent = line.skipWhitespace()
          if line.skip("if igBeginChild", indent) > 0:
            stack.add((i + 1, indent, whenTrue))
          elif line.skip("if not igBeginChild", indent) > 0:
            stack.add((i + 1, indent, whenFalse))
          elif line.skip("discard igBeginChild", indent) > 0:
            stack.add((i + 1, indent, always))
          elif stack.len > 0 and line.closes:
            let next = lines.codeLine(i + 1, 1)
            if next < 0 or not lines[next].returns(indent):
              let child = stack.pop()
              doAssert child.opening == always or indent <= child.indent, path & ":" &
                $child.number & " closes the child inside its BeginChild condition"
          elif stack.len > 0 and line.returns(indent):
            let previous = lines.codeLine(i - 1, -1)
            doAssert previous >= 0 and lines[previous].closes,
              path & ":" & $(i + 1) & " returns with the child of line " &
              $stack[^1].number & " open"
        doAssert stack.len == 0,
          path & ":" & $stack[^1].number & " opens a child that no EndChild closes"

when isMainModule: main()
