## Every tooltip in the UI uses the shared wrap width. Seen to fail with a
## direct tooltip setter and with the wrap removed from Settings' tooltip.

import std/[algorithm, assertions, os, strutils]

proc main*() =
  let ui = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui"
  var files: seq[string]
  for file in walkDirRec(ui):
    if file.endsWith(".nim"):
      files.add file
  files.sort()

  var problems: seq[string]
  for file in files:
    let name = file.relativePath(ui)
    var opened = ""
    var wrapped = false
    var drewBeforeWrap = false
    var number = 0
    for raw in readFile(file).splitLines:
      inc number
      let line = raw.strip()
      if line.len > 0 and line[0] != '#':
        let where = name & ":" & $number
        if "igSetTooltip" in line or "igSetItemTooltip" in line:
          problems.add where & " uses a direct tooltip setter"
        if "igBeginTooltip" in line or "igBeginItemTooltip" in line:
          if opened.len > 0:
            problems.add opened & " has no tooltip end"
          opened = where
          wrapped = false
          drewBeforeWrap = false
        if opened.len > 0:
          if "igPushTextWrapPos" in line:
            wrapped = line == "igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)"
            if not wrapped:
              problems.add where & " uses a tooltip width other than TipWidth"
          if line.startsWith("igText") and not wrapped:
            drewBeforeWrap = true
          if "igEndTooltip" in line:
            if not wrapped or drewBeforeWrap:
              problems.add opened & " has no TipWidth wrap before its text"
            opened = ""
    if opened.len > 0:
      problems.add opened & " has no tooltip end"

  doAssert problems.len == 0, problems.join("\n")

when isMainModule: main()
