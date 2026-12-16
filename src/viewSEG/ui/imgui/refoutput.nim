## Commands and the shared name buffer and tooltip of the References window.

import imguin/cimgui
from ../../core/command import Command
from explainmenu import TipWidth

type
  ReferencesOutput* = object
    commands*: seq[Command]

proc setBuf*(buf: var string; text: string) =
  ## Copies `text` into `buf`, null-terminated, keeping at most 159 bytes (a
  ## character of several bytes at the cut is split).
  if buf.len < 160: buf.setLen 160
  let n = min(text.len, 159)
  for i in 0 ..< n: buf[i] = text[i]
  buf[n] = '\0'

proc bufText*(buf: string): string =
  ## What `buf` holds now, up to its first NUL (a text box may have edited
  ## it since), or "" when `buf` is empty.
  if buf.len == 0: "" else: $cast[cstring](addr buf[0])

proc tip*(text: string) =
  ## Shows `text`, wrapped, when the preceding item is hovered, including when it is disabled.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
