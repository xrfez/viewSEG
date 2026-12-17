## Commands, dialog requests, and shared widgets for the map window.

import std/[math, strutils]
import imguin/cimgui
from ../../core/command import Command
from ../../core/numbertext import toFloatGuarded
from ../../core/survey import PointRole, prSource, prReceiver
import marks
from explainmenu import TipWidth

type
  MapOutput* = object       ## What the map window asks for.
    commands*: seq[Command] ## Commands to apply after drawing.
    cursor*: string         ## the pointer's coordinates for the status bar; "" off the map
    needCatalog*: bool
      ## the coordinate-system chooser wants the list of systems: ask the state for it
    addUnderlay*: bool
      ## the gear's "Add underlay..." was chosen: the app shows the file dialog and adds each
      ## file chosen
    findUnderlay*: string
      ## a row's **Find...** was chosen: the underlay it names; the app shows the file dialog
      ## and relinks it to the file chosen

type DrawnWord* = object
  ## The words a control was last drawn with, for the tests that compare them with its row.
  id*, label*, tip*: string

proc say*(drawn: var seq[DrawnWord]; id, label, tip: string): string {.discardable.} =
  ## Notes the label and the tooltip a control is drawn with, and gives the tooltip back to be
  ## drawn, so that what is noted is what is drawn.
  drawn.add DrawnWord(id: id, label: label, tip: tip)
  result = tip

proc tip*(text: string) =
  ## Wraps map help at `TipWidth`, including during a press. A tip near the
  ## edge can still open its own window. The focus filter in `frames` keeps
  ## Dear ImGui from clearing the pressed item when that window gets focus.
  if text.len == 0: return
  if igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc button*(label: string; marks: var Marks; mark: string): bool =
  ## Draws and marks a button, returning whether it was clicked.
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  marks.mark(mark)

proc wrapped*(text: string) =
  ## Dim text, wrapped at the popover's width.
  igPushTextWrapPos(igGetCursorPosX() + 34 * igGetFontSize())
  igTextDisabled("%s", text.cstring)
  igPopTextWrapPos()

func colourRole*(side: int): PointRole =
  ## Returns the survey point role for a station colour side.
  if side == 1: prSource else: prReceiver

proc binBox*(id: string; buf: var array[24, char]; hint: string): bool =
  ## A text box for a bin size: true once the user has finished typing into it.
  igSetNextItemWidth(round(igCalcTextSize("00000000", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  discard igInputTextWithHint(id.cstring, hint.cstring, cast[cstring](addr buf[0]),
    csize_t(buf.len), 0, nil, nil)
  igIsItemDeactivatedAfterEdit()

func numberText*(v: float64): string =
  ## `v` as a box shows it: "5", "0.5".
  if v == round(v) and abs(v) < 1e15: $int64(v) else: $v

proc fillBox*(buf: var array[24, char]; text: string) =
  ## Copies text into the input buffer, leaving room for a NUL terminator.
  for i in 0 ..< buf.len: buf[i] = '\0'
  for i in 0 ..< min(text.len, buf.len - 1): buf[i] = text[i]

proc boxValue*(buf: array[24, char]): float64 =
  ## Reads a bin size. Blank is zero and an invalid size is -1.
  var text = ""
  for c in buf:
    if c == '\0': break
    text.add c
  text = text.strip
  if text.len == 0: return 0
  try: result = toFloatGuarded(text)
  except ValueError: result = -1
  if not (result > 0 and result < 1e12): result = -1
