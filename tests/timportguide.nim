## The Quickstart tells users to wait for protected project import steps.
## Seen to fail with the old advice to wait or cancel in Open and to use
## the Cancel control beside progress or in Jobs in Import survey.
## With Cancel offered unconditionally in Jobs, its protected import exception was missing.

import std/strutils

const Guide = staticRead("../docs/user/QUICKSTART.md")

proc main*() =
  let guide = Guide.splitWhitespace.join(" ")
  var offered: seq[string]
  for (section, advice) in [("Open", "Messages says to wait or cancel"),
      ("Import survey", "**Cancel** (beside the progress, or in the Jobs window)")]:
    if advice in guide: offered.add section
  doAssert offered.len == 0, "Quickstart offers Cancel in " & offered.join(" and ")
  let start = Guide.find("\n## Jobs\n")
  doAssert start >= 0, "Quickstart's Jobs section is missing"
  let finish = Guide.find("\n## ", start + 1)
  let jobs = Guide.substr(start, (if finish < 0: Guide.high else: finish - 1)).
    splitWhitespace.join(" ")
  doAssert "**Cancel** appears when the job can be stopped." in jobs and
    "Cancel is unavailable during protected project import steps." in jobs,
    "Quickstart's Jobs section is missing the protected import exception"

when isMainModule:
  main()
