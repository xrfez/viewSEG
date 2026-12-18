## A menu row that is both a button and a submenu. Dear ImGui has no such row: an item
## (`igMenuItem_Bool`) does its action on a click, a menu (`igBeginMenu`) opens a list. Here
## the row is a menu, so the pointer, the arrow keys and the opening delay behave as for
## every other submenu (it opens on hover, on Enter and on the Right arrow, closes when the
## pointer leaves it, and may become a window of its own beyond the main window); a click on
## the row's label area (anywhere left of the arrow) does the main action at once and closes
## the whole menu, as a plain item does. The row's shortcut text and tick are drawn as a
## plain item draws them, one column to the left of where the arrow stands.
##
## Use:
##
## .. code-block:: nim
##   let row = splitMenu("Kill", "K", ticked, enabled)
##   if row.clicked: doIt()
##   if row.open:
##     if igMenuItem_Bool("Kill all of its station", nil, false, true): doMore()
##   row.endSplitMenu()
##
## `row.open` is false on the frame of a click. With the submenu open the current window is
## the submenu's, so a mark or a tooltip for the row itself uses `markRow` and `splitHovered`,
## not the item functions.

import std/strutils
import imguin/cimgui
from explainmenu import TipWidth
import marks

type
  SplitRow* = object
    open*: bool        ## the submenu is open: draw its items
    clicked*: bool     ## the label area was clicked: do the main action
    ticked: bool       ## the tick is drawn
    begun: bool        ## `igBeginMenu` returned true: `igEndMenu` is due
    min, max: ImVec2_c ## the row's rectangle

func arrowWidth(): float32 =
  igGetFontSize() * 1.2

proc splitMenu*(label, shortcut: string; ticked, enabled: bool): SplitRow =
  ## The row `label` (unique in its menu), with `shortcut` shown dim at its right and a tick
  ## when `ticked`; dim and inert when not `enabled`. Always pair with `endSplitMenu`.
  let fs = igGetFontSize()
  let sc = if shortcut.len > 0: igCalcTextSize(shortcut.cstring, nil, false,
      -1).x else: 0'f32
  # The label is padded with spaces so the menu's width holds the shortcut and the tick.
  let room = arrowWidth() + (if sc > 0: sc + fs * 0.5 else: 0'f32)
  let space = igCalcTextSize(" ", nil, false, -1).x
  let padded = label & ' '.repeat(int(room / space) + 1)
  let dl = igGetWindowDrawList()
  # An open submenu is a popup above this window: without `AllowWhenBlockedByPopup` the
  # window then counts as not hovered, and a click on the row would do nothing.
  let parentHovered = igIsWindowHovered(ImGui_HoveredFlags_AllowWhenBlockedByPopup.cint)
  let begun = igBeginMenu(padded.cstring, enabled)
  let lo = igGetItemRectMin()
  let hi = igGetItemRectMax()
  let col = igGetColorU32_Col((if enabled: ImGui_Col_Text else: ImGui_Col_TextDisabled).cint, 1)
  if sc > 0:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: hi.x - arrowWidth() * 2 - sc,
        y: lo.y),
      igGetColorU32_Col(ImGui_Col_TextDisabled.cint, 1), shortcut.cstring, nil)
  if ticked:
    igRenderCheckMark(dl, ImVec2_c(x: hi.x - arrowWidth() * 2 + fs * 0.4,
      y: lo.y + fs * 0.067), col, fs * 0.866)
  let hover = igIsMouseHoveringRect(lo, ImVec2_c(x: hi.x - arrowWidth(),
      y: hi.y), false)
  let click = enabled and parentHovered and hover and igIsMouseClicked_Bool(0, false)
  SplitRow(open: begun and not click, clicked: click, ticked: ticked,
    begun: begun, min: lo,
    max: hi)

proc endSplitMenu*(row: SplitRow) =
  ## Ends the row: closes the submenu's list, and the whole menu when the row was clicked.
  if row.begun: igEndMenu()
  if row.clicked: igCloseCurrentPopup()

proc splitHovered*(row: SplitRow): bool =
  ## The pointer is over the row (its label area or its arrow).
  igIsMouseHoveringRect(row.min, row.max, false)

proc markRow*(marks: var Marks; name: string; row: SplitRow) =
  ## Marks the row's rectangle (the whole row, arrow included) as `name`, and the tick's as
  ## `name.tick` while it is drawn.
  marks.markRect(name, row.min, row.max)
  if row.ticked:
    let fs = igGetFontSize()
    let x = row.max.x - arrowWidth() * 2 + fs * 0.4
    marks.markRect(name & ".tick", ImVec2_c(x: x, y: row.min.y),
      ImVec2_c(x: x + fs * 0.866, y: row.max.y))

proc splitTip*(row: SplitRow; text: string) =
  ## A tooltip for the row while the pointer is over it and no submenu is open.
  if not row.begun and row.splitHovered and igBeginTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
