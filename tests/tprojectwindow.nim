## Clear survey in the Project window (`project.survey.clear`): in the survey
## block, only when a survey is imported, above Underlays. Shown as it was
## before the underlay list was added to that window.
##
## Seen to fail: with the button under Underlays, "Clear survey
## (project.survey.clear) is not in the survey block, above Underlays"; with
## it drawn when none is imported, the same (the button is outside the survey
## `else`).

import std/[os, strutils]

proc main*() =
  let path = currentSourcePath().parentDir.parentDir / "src/viewSEG/ui/imgui/projectwindow.nim"
  let lines = readFile(path).splitLines
  var hasLine = -1
  var elseLine = -1
  var buttonLine = -1
  var underLine = -1
  for i, line in lines:
    let s = line.strip
    if hasLine < 0 and s.startsWith("if not p.doc.hasSurvey"):
      hasLine = i
    elif hasLine >= 0 and elseLine < 0 and s == "else:":
      elseLine = i
    if "\"project.survey.clear\"" in line: buttonLine = i
    if s.startsWith("let underlaysOpen = igCollapsingHeader_TreeNodeFlags(\"Underlays"): underLine = i
  doAssert hasLine >= 0 and elseLine > hasLine and buttonLine > elseLine and
    underLine > buttonLine,
    "Clear survey (project.survey.clear) is not in the survey block, above Underlays"

when isMainModule:
  main()
