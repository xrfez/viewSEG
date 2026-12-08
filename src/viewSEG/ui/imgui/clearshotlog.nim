## The confirmation of Clear shot log (Project > Clear shot log...): one dialog, one command
## (`ckClearShotLog`). It opens in the middle of the main window.
##
## A writable project's table is emptied in its database at once and cannot be brought back
## by undo (cell edits are not kept). A table for this run only is cleared, and the project's
## stored shot log is not changed. Either way the log file on disk is not touched, and the
## confirmation says which.

import imguin/cimgui
import ../../core/state
import ../../view/shotlogwords
import chrome, icons, marks, placement

type
  ClearShotLogUi* = object
    ## The dialog's own state between frames.
    asked: bool ## open it next frame

const
  ClearShotLogWords* = "Clear shot log"
  ClearShotLogId = "Clear shot log?###shotlog.clear"

proc ask*(ui: var ClearShotLogUi) =
  ## Opens the confirmation next frame.
  ui.asked = true

proc drawClearShotLog*(ui: var ClearShotLogUi; session: bool; marks: var Marks): seq[Command] =
  ## The confirmation while it is open: Clear shot log sends `ckClearShotLog`, Cancel (or
  ## Escape) changes nothing. `session` is a table for this run only: the question says
  ## the project's stored shot log is not changed.
  if ui.asked:
    igOpenPopup_Str(ClearShotLogId.cstring, 0)
    ui.asked = false
  centreModal(ClearShotLogId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 26, y: 0),
    ImVec2_c(x: igGetFontSize() * 34, y: 4000), nil, nil)
  if igBeginPopupModal(ClearShotLogId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("shotlog.clear")
    let question = clearShotLogQuestion(session)
    igTextWrapped("%s", question.cstring)
    igSeparator()
    if igButton((IconTrash & "  " & ClearShotLogWords).cstring, ImVec2_c(x: 0, y: 0)):
      result.add Command(kind: ckClearShotLog)
      igCloseCurrentPopup()
    marks.mark("shotlog.clear.confirm")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape,
        false):
      igCloseCurrentPopup()
    marks.mark("shotlog.clear.cancel")
    igEndPopup()
