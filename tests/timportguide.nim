## The Quickstart tells users to wait for protected project import steps.
## Seen to fail with the old advice to wait or cancel in Open and to use
## the Cancel control beside progress or in Jobs in Import survey.

import std/strutils

const Guide = staticRead("../docs/user/QUICKSTART.md")

proc main*() =
  let guide = Guide.splitWhitespace.join(" ")
  var offered: seq[string]
  for (section, advice) in [("Open", "Messages says to wait or cancel"),
      ("Import survey", "**Cancel** (beside the progress, or in the Jobs window)")]:
    if advice in guide: offered.add section
  doAssert offered.len == 0, "Quickstart offers Cancel in " & offered.join(" and ")

when isMainModule:
  main()
