## The confirmation of Clear job counts (Project > Clear job counts, the Project window's
## button) and of a change of the gathers counted: one dialog, one command
## (`ckClearJobCounts`). It names the project it was asked for, and closes unanswered if
## another project, or none, is open by then.

import imguin/cimgui
import ../../core/state
import chrome, focus, icons, marks, placement

type
  ClearJobCountsUi* = object
    ## The dialog's own state between frames.
    asked: bool    ## open it next frame
    kind: string   ## the gathers to count from now on; "" for a plain clear
    dir: string    ## the folder of the project asked about
    origin: string ## the title of the window that asked; "" for the menu
    wasOpen: bool

const
  ClearJobCountsWords* = "Clear job counts"
  ClearJobCountsHelp* = "Zero every stored job count, error and fold of this project. " &
    "The survey, the shot log and the preplots stay"
    ## The tooltip of every Clear job counts button and menu item
  ClearJobCountsId = "Clear job counts?###jobcounts.clear"

proc ask*(ui: var ClearJobCountsUi; st: AppState; kind = ""; origin = "") =
  ## Opens the confirmation next frame, for the project open now. `kind` ("shot" or
  ## "receiver") asks for that change of the gathers counted; `origin` is the title of the
  ## window that asked and gets the focus back ("" for the menu).
  ui.asked = true
  ui.kind = kind
  ui.dir = st.project.dir
  ui.origin = origin

proc drawClearJobCounts*(ui: var ClearJobCountsUi; st: AppState; marks: var Marks): seq[Command] =
  ## The confirmation while it is open: its first button sends the confirmed
  ## `ckClearJobCounts`, Cancel (or Escape) changes nothing.
  if ui.asked:
    igOpenPopup_Str(ClearJobCountsId.cstring, 0)
    ui.asked = false
  centreModal(ClearJobCountsId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 26, y: 0),
    ImVec2_c(x: igGetFontSize() * 34, y: 4000), nil, nil)
  let showing = igBeginPopupModal(ClearJobCountsId.cstring, nil,
    ImGui_WindowFlags_AlwaysAutoResize.cint)
  if ui.origin.len > 0: ui.wasOpen.handBack(showing, ui.origin) else: ui.wasOpen = showing
  if showing:
    marks.markWindow("jobcounts.clear")
    if not st.inProject or st.project.dir != ui.dir:
      igCloseCurrentPopup()
    else:
      let question = jobCountQuestion(true, st.project.doc.name, ui.kind)
      igTextWrapped("%s", question.cstring)
      marks.mark("jobcounts.clear.question:" & question)
      let why = clearRefusal(st.jobCounts.writing, true, st.readOnlyWhy)
      if why.len > 0: igTextWrapped("%s", ("Not now: " & why & ".").cstring)
      igSeparator()
      let words = if ui.kind.len == 0: ClearJobCountsWords else: "Change and clear"
      igBeginDisabled(why.len > 0)
      if igButton((IconTrash & "  " & words).cstring, ImVec2_c(x: 0, y: 0)):
        result.add Command(kind: ckClearJobCounts, jobConfirmed: true,
          jobSetKind: ui.kind.len > 0, jobKind: ui.kind)
        igCloseCurrentPopup()
      igEndDisabled()
      marks.mark("jobcounts.clear.confirm")
      igSameLine(0, -1)
      if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape,
          false):
        igCloseCurrentPopup()
      marks.mark("jobcounts.clear.cancel")
    igEndPopup()
