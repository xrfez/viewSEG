## Compares the words the Map window drew with the rows of its named read.

import std/assertions
import viewSEG/core/optiondocs
import viewSEG/ui/imgui/mapoutput

proc doAssertDrawnAreRows*(drawn: seq[DrawnWord]; rows: seq[OptionDoc];
    must: openArray[string]) =
  ## Every drawn control has a row of the same id whose label and explanation are the drawn
  ## label and tooltip, and each id of `must` was drawn.
  var seen: seq[string]
  for w in drawn:
    var found = false
    for r in rows:
      if r.id == w.id:
        found = true
        doAssert r.label == w.label, w.id & ": drawn \"" & w.label & "\", row \"" & r.label & "\""
        doAssert r.explain == w.tip, w.id & ": drawn tip \"" & w.tip & "\", row \"" & r.explain &
          "\""
    doAssert found, "drawn with no row: " & w.id
    seen.add w.id
  for id in must:
    doAssert id in seen, "not drawn: " & id

func mapRow*(rows: seq[OptionDoc]; id: string): OptionDoc =
  ## Finds a Map option by ID, with an empty row for a missing control.
  for row in rows:
    if row.id == id: return row
