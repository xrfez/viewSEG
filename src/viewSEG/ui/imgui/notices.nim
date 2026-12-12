## The notices of background jobs that ended, as the main window shows them:
## each stays on screen for a few seconds in the bottom-right corner, over the
## status bar, and a click on them brings the Jobs window forward. `Notices`
## keeps its fields to itself; `ui/imgui/app` holds one and draws it every
## frame with the notices the application state has taken so far.

import imguin/cimgui
import ../../core/state
import ../../view/theme
import icons, marks, messages, style, windows

const
  NoticeSeconds = 5.0 ## how long a notice stays on screen

type
  Notices* = object
    ## The core's notices taken so far and the ones on screen.
    noticed: int                  ## the core's notices taken so far (serials)
    shown: seq[(Notice, float64)] ## notices on screen, and since when

proc drawNotices*(n: var Notices; core: AppState; theme: Theme; marks: var Marks;
    wins: var WindowsUi) =
  ## Takes the core's new notices, draws those taken within the last five
  ## seconds in the main window's bottom-right corner over the status bar, and
  ## brings the Jobs window forward (the notices leave) when one is clicked.
  for x in core.notices:
    if x.serial >= n.noticed:
      n.shown.add (x, igGetTime())
      n.noticed = x.serial + 1
  var kept: seq[(Notice, float64)]
  for x in n.shown:
    if igGetTime() - x[1] < NoticeSeconds: kept.add x
  n.shown = kept
  if kept.len == 0: return
  let vp = igGetMainViewport()
  let pad = igGetStyle().WindowPadding
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x - pad.x,
    y: vp.WorkPos.y + vp.WorkSize.y - pad.y), ImGui_Cond_Always.cint, ImVec2_c(x: 1, y: 1))
  igSetNextWindowViewport(vp.ID)
  igPushStyleColor_Vec4(ImGui_Col_WindowBg.cint, vec4(theme.roles[rlPopup]))
  const flags = ImGui_WindowFlags_NoDecoration.cint or ImGui_WindowFlags_AlwaysAutoResize.cint or
    ImGui_WindowFlags_NoSavedSettings.cint or ImGui_WindowFlags_NoFocusOnAppearing.cint or
    ImGui_WindowFlags_NoNav.cint or ImGui_WindowFlags_NoDocking.cint
  if igBegin("##notices", nil, flags):
    marks.markWindow("notice")
    for (x, _) in kept:
      let level = levelOf(x.severity)
      let icon = if level == mlError: IconError else: IconCheck
      let colour = if level == mlError: theme.roles[rlError]
                   else: theme.roles[rlInfo]
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
      igTextUnformatted(icon.cstring, nil)
      igPopStyleColor(1)
      igSameLine(0, -1)
      igTextUnformatted(x.text.cstring, nil)
    if igIsWindowHovered(0) and igIsMouseClicked_Bool(ImGui_MouseButton_Left.cint, false):
      wins.bringForward(awJobs)
      n.shown.setLen 0
  igEnd()
  igPopStyleColor(1)
