## Looks up the tooltip text exposed by the coordinate chooser's named state read.

import std/[assertions, json]
import viewSEG/remote/tools
from viewSEG/ui/imgui/app import FrameInfo, core, frontend

proc crsTipMark*(f: FrameInfo; id, mark: string): string =
  ## Returns the tooltip mark expected for the named chooser row.
  let reply = parseJson(f.core.stateReport(f.frontend, """{"parts":["crsOptions"]}"""))
  let part = parseJson(reply["content"][0]["text"].getStr)
  for row in part["crsOptions"]["options"]:
    if row["id"].getStr == id:
      let explain = row["explain"].getStr
      doAssert explain.len > 0, id & " has no explanation"
      result = mark & ".tip:" & explain
      break
  doAssert result.len > 0, id & " is missing from crsOptions"
