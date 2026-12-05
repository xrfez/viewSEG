## The words of the agent level (`view/agentwords`): a label and a line for
## each level, the line for a run started at another level than the saved one
## (empty when they agree), and the status line's chip.
##
## Seen to fail: with `startedAtLine` returning its sentence even for equal
## levels, `same_level_says_nothing` failed.
## With the old Write label, the approval and run-grant wording check failed.

import std/strutils
import viewSEG/core/agentlevels
import viewSEG/view/agentwords

proc main*() =
  block each_level:
    for level in AgentLevel:
      doAssert levelLabel(level).len > 0 and levelLine(level).endsWith(".") or
        levelLine(level).endsWith("(the default)"), $level
    doAssert levelLine(alLook) == "Read what is shown; change nothing."
    doAssert levelLine(alChange) == "Change what is shown, for this session; nothing is kept."
    doAssert levelLine(alWrite) == "Also request supported file writes outside the project.",
      "the Write level should describe supported writes"
    doAssert StillRefused.startsWith("Approve these writes in Messages. Allow for this run " &
      "covers the same kind of write into the same folder until the project changes or the " &
      "program closes."), "the Write explanation should describe the run grant"
    doAssert "(the default)" in levelLine(alKeep)
    doAssert "(the default)" notin levelLine(alLook)

  block same_level_says_nothing:
    for level in AgentLevel:
      doAssert startedAtLine(level, level) == ""

  block differing_level_says_both:
    let line = startedAtLine(alLook, alKeep)
    doAssert line.startsWith("This run was started at look; the saved level is keep."), line

  block chip:
    doAssert levelChip(alKeep) == "Agent: keep"
    doAssert levelChip(alWrite) == "Agent: write"

when isMainModule:
  main()
  echo "tagentwords: ok"
