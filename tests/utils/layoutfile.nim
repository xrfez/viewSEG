## A project's `layout.nif` as the tests of the window book compare it.

import viewSEG/core/layouts

proc withoutArrangement*(text: string): string =
  ## The layout file's text without its `(imgui "...")` arrangement, which Dear ImGui reports
  ## a frame after a change and which is rightly saved whenever that lands; the windows
  ## book stays whole.
  var problems: seq[string]
  var l = readLayout(text, "layout.nif", problems)
  l.imgui = ""
  layoutDocument(l)
