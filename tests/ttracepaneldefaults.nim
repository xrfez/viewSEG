## The trace menu keeps its explicit defaults when a panel is constructed and when a
## sequence of panels grows; a plain `var x: TracePanelUi` is zero-filled and keeps none.
##
## Seen to fail: removing menuUnder's -1 default made the first and seq-grown values 0.

import std/[assertions, importutils]
import viewSEG/core/state
import viewSEG/ui/imgui/[tracepanel, tracemenus]

privateAccess(TracePanelUi)
privateAccess(TraceMenusUi)

proc checkDefaults(tp: TracePanelUi; under: int; kind: typeof(ckSelectPoints)) =
  doAssert tp.menus.menuUnder == under
  doAssert tp.menus.menuStations.kind == kind

proc main*() =
  checkDefaults(TracePanelUi(), -1, ckSelectPoints)

  var x: TracePanelUi
  checkDefaults(x, 0, ckOpen)

  var panels: seq[TracePanelUi]
  panels.setLen(1)
  checkDefaults(panels[0], -1, ckSelectPoints)

when isMainModule:
  main()
