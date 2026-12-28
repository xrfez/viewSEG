## The question a project change or a quit asks while work the user ordered is
## still writing: stop it and go on, or stay.

import imguin/cimgui
import marks, placement

type
  LeaveChoice* = enum
    ## What the user answered this frame.
    lcNone ## nothing yet
    lcGoOn ## stop the work and go on
    lcStay ## change nothing

const
  LeaveWords* = "This work is still writing:"
  LeaveGoOnWords* = "Stop it and go on"
  LeaveStayWords* = "Stay"
  LeaveSurveyWords* = "A survey step being written is finished first."
  LeaveDoneWords* = "It has finished."
  LeaveId = "Still writing###leave.ask"

proc drawLeaveAsk*(asking: bool; work: openArray[string]; marks: var Marks): LeaveChoice =
  ## The question while `asking`, naming `work`. Escape is Stay.
  result = lcNone
  if not asking: return
  if not igIsPopupOpen_Str(LeaveId.cstring, 0): igOpenPopup_Str(LeaveId.cstring, 0)
  centreModal(LeaveId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 26, y: 0),
    ImVec2_c(x: igGetFontSize() * 34, y: 4000), nil, nil)
  let modal = beginModal(LeaveId, ImGui_WindowFlags_AlwaysAutoResize.cint)
  var stay = modal.dismissed
  if modal.shown:
    marks.markWindow("leave.ask")
    igTextWrapped("%s", LeaveWords.cstring)
    if work.len == 0: igTextWrapped("%s", LeaveDoneWords.cstring)
    for title in work:
      igBullet()
      igTextWrapped("%s", title.cstring)
    igTextWrapped("%s", LeaveSurveyWords.cstring)
    igSeparator()
    if igButton(LeaveGoOnWords.cstring, ImVec2_c(x: 0, y: 0)): result = lcGoOn
    marks.mark("leave.ask.goon")
    igSameLine(0, -1)
    if igButton(LeaveStayWords.cstring, ImVec2_c(x: 0, y: 0)):
      stay = true
    marks.mark("leave.ask.stay")
    if stay or result != lcNone: igCloseCurrentPopup()
    endModal()
  if stay: result = lcStay
