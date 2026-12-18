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

when defined(testMapWords):
  type
    DrawnWord* = object
      ## The arguments used to draw one Map control, in submission order.
      id*: string    ## Its option row ID.
      label*: string ## The caption passed to the widget, if it has one.
      tip*: string   ## The help passed to the tooltip, if it has one.
      value*: string ## The preview or value text passed to the widget, if captured.

    WordKind = enum
      wkLabel, wkTip, wkValue

  var frameWords {.threadvar.}: seq[DrawnWord]

  proc beginMapWords*() =
    ## Starts the Map's argument capture for this frame.
    frameWords.setLen(0)

  proc mapDrawnWords*(): lent seq[DrawnWord] =
    ## Borrows the Map control arguments captured in the most recent frame.
    result = frameWords

  proc captureWord(id, text: string; kind: WordKind): string =
    if frameWords.len == 0 or frameWords[^1].id != id:
      frameWords.add DrawnWord(id: id)
    case kind
    of wkLabel: frameWords[^1].label = text
    of wkTip: frameWords[^1].tip = text
    of wkValue: frameWords[^1].value = text
    result = text

template mapLabelArg*(id, text: string): string =
  ## Passes the actual widget label through the test capture.
  when defined(testMapWords): captureWord(id, text, wkLabel)
  else: text

template mapTipArg*(id, text: string): string =
  ## Passes the actual tooltip argument through the test capture.
  when defined(testMapWords): captureWord(id, text, wkTip)
  else: text

template mapValueArg*(id, text: string): string =
  ## Passes the actual widget preview or value text through the test capture.
  when defined(testMapWords): captureWord(id, text, wkValue)
  else: text

proc tip*(text: string) =
  ## Wraps map help at `TipWidth`, including during a press. A tip near the
  ## edge can still open its own window. The focus filter in `frames` keeps
  ## Dear ImGui from clearing the pressed item when that window gets focus.
  if text.len == 0: return
  if igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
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
