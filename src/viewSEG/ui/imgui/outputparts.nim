## The small pieces the Output window and its editors share: the output the
## window hands back, the text-buffer helpers, job cancelling, the tooltip and
## wrapped coloured text.

import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[geometry, jobs, state]
import style
from ./refoutput import cutAtRune

type
  OutputOutput* = object ## What drawing the Output window asks the caller to do.
    commands*: seq[Command]
    askSource*, askDest*, askText*, askLog*: bool
    askAt*: string

proc bufText*(buf: openArray[char]): string =
  ## The NUL-ended text in `buf`; "" when it is empty.
  if buf.len == 0 or buf[0] == '\0': return ""
  $cast[cstring](addr buf[0])

proc setBuf*(buf: var openArray[char]; text: string) =
  ## Puts `text` in `buf`, cut to leave room for the ending NUL (before a character of several
  ## bytes that would not fit whole), and clears the rest. `buf` must hold at least one
  ## character (the NUL).
  let n = text.cutAtRune(buf.high)
  if n > 0: copyMem(addr buf[0], addr text[0], n)
  for i in n ..< buf.len: buf[i] = '\0'

proc cancelJob*(st: AppState; id: var JobId) =
  ## Asks job `id` to cancel when there is one and sets it to `NoJob`, also
  ## when the job refuses (a protected job runs on).
  if id != NoJob:
    discard st.jobs.cancel(id)
    id = NoJob

proc itemTip(text: string; flags: cint) =
  if igIsItemHovered(flags) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc tip*(text: string) =
  ## Shows `text` as a tooltip while the last item is hovered, even when disabled.
  itemTip(text, ImGui_HoveredFlags_ForTooltip.cint or ImGui_HoveredFlags_AllowWhenDisabled.cint)

proc hoverFull*(text: string) =
  ## Shows the full contents of a results cell while it is hovered.
  if text.len == 0: return
  itemTip(text, ImGui_HoveredFlags_ForTooltip.cint)

proc wrappedIn*(text: string; colour: Rgba) =
  ## Draws `text` in `colour`, wrapped at the window's edge.
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)
