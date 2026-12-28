## What the plot window's modules share, below all of them: what the window
## asks its caller for (`PanelOutput`, filled by whichever part of the window
## the user acts in), the change of view its controls ask the plot for
## (`ViewAsk`) and the tooltips of those controls.

import std/strutils
import imguin/cimgui
from explainmenu import TipWidth
from ../../core/seismicdocs import auxHint

export auxHint
import ../../core/[geometry, state]
import menus, style

type
  PanelOutput* = object
    ## What the plot window asks for.
    commands*: seq[Command]
    actions*: set[MenuAction]
    showTraceEdits*: bool ## Bring Headers forward for the trace edits requested.
    showSensors*: bool    ## Show the project's Sensors, for constants to type.
    pick*: Pick           ## what lies under the mouse; `noPick()` when it is not over the plot
    notes*: seq[string]   ## warnings for the log (a scale that is not a number)
    stepFile*: int
      ## Page Down (1) or Page Up (-1) at the last or first record of a signature file: the
      ## Files window's next or previous file is wanted (its order and filters), as its arrow
      ## keys would show it

  ViewAskKind* = enum
    vaNone, vaFit, vaZoomIn, vaZoomOut, vaTraceScale, vaTimeScale

  ViewAsk* = object
    ## A change of view asked for by the controls.
    kind*: ViewAskKind
    value*: float64 ## the scale typed

proc tipDrawn*(text: string; dim = Rgba(); submenuOpen = false): bool =
  ## The last item's tooltip. A line that starts "Shortcut: " is drawn in
  ## `dim` when that colour is set. None while `submenuOpen`: the tooltip would be
  ## drawn over the item's open submenu. Returns true when the tooltip is drawn.
  if not submenuOpen and igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and
      igBeginItemTooltip():
    result = true
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    var rest = text
    while rest.len > 0:
      let nl = rest.find('\n')
      let row = if nl >= 0: rest[0 ..< nl] else: rest
      rest = if nl >= 0: rest[nl + 1 .. ^1] else: ""
      let shade = dim.a > 0 and row.startsWith("Shortcut: ")
      if shade: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(dim))
      igTextUnformatted(row.cstring, nil)
      if shade: igPopStyleColor(1)
    igPopTextWrapPos()
    igEndTooltip()

proc tip*(text: string; dim = Rgba(); submenuOpen = false) {.inline.} =
  ## The last item's tooltip. A line that starts "Shortcut: " is drawn in
  ## `dim` when that colour is set. None while `submenuOpen`: the tooltip would be
  ## drawn over the item's open submenu.
  discard tipDrawn(text, dim, submenuOpen)

proc tipAlways*(text: string) =
  ## A tooltip that shows on a disabled item too.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
