## Compares the words the Map window drew with the rows of its named read.

import std/[assertions, strutils]
import viewSEG/core/optiondocs
import viewSEG/ui/imgui/mapoutput

export mapDrawnWords

proc doAssertDrawnAreRows*(drawn: seq[DrawnWord]; rows: seq[OptionDoc];
    must: openArray[string]) =
  ## Compares the actual labels, previews and tips in the order the window submitted them.
  var previous = -1
  var seen: seq[string]
  for w in drawn:
    var index = -1
    for i, row in rows:
      if row.id == w.id:
        index = i
        break
    doAssert index >= 0, "drawn with no row: " & w.id
    doAssert index > previous, w.id & ": drawn out of row order"
    previous = index
    let r = rows[index]
    let iconOnly = w.id in ["map.zoom.out", "map.zoom.in", "map.fit", "map.back", "map.more"] or
      w.id.startsWith("map.underlay.up.") or w.id.startsWith("map.underlay.down.")
    if not (iconOnly or w.id.startsWith("map.underlay.opacity.") or
        w.id in ["map.colour.side", "map.colour.component"]):
      let suffix = w.label.find("##")
      var label = if suffix < 0: w.label else: w.label.substr(0, suffix - 1)
      if w.id in ["map.layers", "map.ruler"]:
        let afterIcon = label.find("  ")
        if afterIcon >= 0: label = label[afterIcon + 2..^1]
      doAssert r.label == label, w.id & ": drawn \"" & label & "\", row \"" & r.label & "\""
    if w.id in ["map.colour.by", "map.colour.side", "map.colour.component"] or
        w.id.startsWith("map.underlay.opacity."):
      doAssert r.value.toLowerAscii == w.value.toLowerAscii, w.id & ": drawn value " & w.value &
          ", row " & r.value
    doAssert r.explain == w.tip, w.id & ": drawn tip \"" & w.tip & "\", row \"" & r.explain & "\""
    seen.add w.id
  for id in must:
    doAssert id in seen, "not drawn: " & id

func mapRow*(rows: seq[OptionDoc]; id: string): OptionDoc =
  ## Finds a Map option by ID, with an empty row for a missing control.
  for row in rows:
    if row.id == id: return row
