## What an analysis window asks its caller for, and the number boxes, limit
## boxes and popovers the plot windows share.

import std/[math, strutils, tables]
import imguin/cimgui
from ../../core/numbertext import toFloatGuarded
import ../../core/[state, units]
import ../../view/theme
import chrome, marks, style

type
  PlotWindowsOutput* = object
    commands*: seq[Command]
    notes*: seq[string]   ## a value the boxes refused, in the unit the user typed
    openReferences*: bool ## the References button was pressed

const
  TipWrapEm* = 36'f32  ## the width, in font sizes, a tooltip wraps at
  NoteWrapEm* = 30'f32 ## the width, in font sizes, of a `wrapped` paragraph

proc tip*(text: string) =
  ## A tooltip of `text` while the item is hovered, including when it is disabled. The text
  ## wraps at `TipWrapEm` font sizes, so a long one stays inside the window.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPos().x + TipWrapEm * igGetFontSize())
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc follow*(line: ControlLine; width: float32) =
  ## The next control of `width` on this line when it fits before the Freeze
  ## pin (or the window's right, once the line has wrapped), else the next.
  if line.fitsBefore(width, igGetStyle().ItemSpacing.x):
    igSameLine(0, -1)

proc textBoxWidth*(text: string; box: float32): float32 =
  ## The width of the label `text`, the gap after it, and a box of width `box`.
  igCalcTextSize(text, nil, false, -1).x + igGetStyle().ItemSpacing.x + box

proc checkWidth*(label: string): float32 =
  ## The width of a checkbox and its `label`.
  igGetFrameHeight() + igGetStyle().ItemInnerSpacing.x +
    igCalcTextSize(label.cstring, nil, false, -1).x

proc buttonWidth*(text: string): float32 =
  ## The width of a button labelled `text`.
  igCalcTextSize(text, nil, false, -1).x + 2 * igGetStyle().FramePadding.x

func markName*(w: AnalysisWindow): string =
  ## The window's mark (and screenshot target): "new plot 2".
  "new plot " & $w.id

proc fitBoxWidth(text: cstring; width: float32): float32 =
  ## The width of a number box: `width` at least, more when `text` needs it (a long number is
  ## never cut off), up to the room left on the line.
  let fit = round(igCalcTextSize(text, nil, false, -1).x + 2 * igGetStyle().FramePadding.x + 2)
  min(max(width, fit), max(width, igGetContentRegionAvail().x))

proc numberBox*(id: string; value: float64; width: float32; typed: var float64): bool =
  ## A box for a number: true once the user has finished typing into it.
  var v = cdouble(value)
  igSetNextItemWidth(fitBoxWidth(sensible(value).cstring, width))
  discard igInputDouble(id.cstring, addr v, 0, 0, "%.9g", 0)
  typed = float64(v)
  igIsItemDeactivatedAfterEdit()

type HeldBox = object
  text: array[64, char]
  active: bool ## the box had the keyboard last frame: its text is the user's

var heldBoxes: Table[string, HeldBox]
  ## A limit box's text while it is being edited. Refilling from the stored
  ## value every frame wipes a number the user has not finished.

proc limitBox*(id: string; value: float64; width: float32; typed: var float64): bool =
  ## A box for a limit, empty when it has none (NaN): true once the user
  ## has finished typing into it; nothing typed (or not a number) is none.
  if id notin heldBoxes: heldBoxes[id] = HeldBox()
  if not heldBoxes[id].active:
    zeroMem(addr heldBoxes[id].text[0], heldBoxes[id].text.len)
    let text = if value.isNaN: "" else: sensible(value)
    for i, c in text:
      if i < heldBoxes[id].text.high: heldBoxes[id].text[i] = c
  igSetNextItemWidth(fitBoxWidth(cast[cstring](addr heldBoxes[id].text[0]), width))
  discard igInputText(id.cstring, cast[cstring](addr heldBoxes[id].text[0]),
    csize_t(heldBoxes[id].text.len), ImGui_InputTextFlags_CharsScientific.cint, nil, nil)
  heldBoxes[id].active = igIsItemActive()
  let got = $cast[cstring](addr heldBoxes[id].text[0])
  typed = try: toFloatGuarded(got.strip) except ValueError: NaN
  igIsItemDeactivatedAfterEdit()

proc placePopover*(left, top: float32; size: ImVec2_c) =
  ## A popover's place: its left edge at `left`, its top at `top`, moved as far as needed to
  ## stay inside the main window (past its edge it would be a window of the desktop's own),
  ## and never larger than it.
  let vp = igGetMainViewport()
  let x = max(vp.WorkPos.x, min(left, vp.WorkPos.x + vp.WorkSize.x - size.x))
  let y = max(vp.WorkPos.y, min(top, vp.WorkPos.y + vp.WorkSize.y - size.y))
  igSetNextWindowPos(ImVec2_c(x: x, y: y), ImGui_Cond_Always.cint, ImVec2_c(x: 0, y: 0))
  igSetNextWindowSizeConstraints(ImVec2_c(x: 0, y: 0), vp.WorkSize, nil, nil)

proc group*(title, name: string; marks: var Marks) =
  ## A headed group of the settings wheel, marked `name`.group `title`.
  igSeparatorText(title.cstring)
  marks.mark(name & ".group " & title)

proc wrapped*(text: string; t: Theme; em = NoteWrapEm; colour = rlTextDim) =
  ## A paragraph of `em` font sizes' width in the muted (or another role's) colour.
  igPushTextWrapPos(igGetCursorPos().x + em * igGetFontSize())
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[colour]))
  igTextUnformatted(text.cstring, nil)
  igPopStyleColor(1)
  igPopTextWrapPos()
