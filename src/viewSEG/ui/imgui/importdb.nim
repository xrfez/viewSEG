## The confirmation of Import (Project > Database > Import): one dialog, one command
## (`ckImportDatabase`). It opens in the middle of the main window. Cancel is the default.
## The question is fixed when the dialog opens.

import imguin/cimgui
import ../../core/state
import chrome, icons, marks, placement

type
  ImportDbUi* = object
    ## The dialog's own state between frames.
    asked: bool
    question: string

const
  ImportDbWords* = "Import"
  ImportDbId = "Import the records database?###records.import"

proc ask*(ui: var ImportDbUi; question: string) =
  ## Opens the confirmation next frame, with `question` fixed while it is open.
  ui.asked = true
  ui.question = question

proc drawImportDb*(ui: var ImportDbUi; marks: var Marks): seq[Command] =
  ## Import sends `ckImportDatabase` confirmed. Cancel (or Escape) changes nothing.
  if ui.asked:
    igOpenPopup_Str(ImportDbId.cstring, 0)
    ui.asked = false
  centreModal(ImportDbId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 28, y: 0),
    ImVec2_c(x: igGetFontSize() * 42, y: 4000), nil, nil)
  if igBeginPopupModal(ImportDbId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("records.import")
    igTextWrapped("%s", ui.question.cstring)
    igSeparator()
    if igButton((IconRecords & "  " & ImportDbWords).cstring, ImVec2_c(x: 0, y: 0)):
      result.add Command(kind: ckImportDatabase, confirmed: true)
      igCloseCurrentPopup()
    marks.mark("records.import.confirm")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      igCloseCurrentPopup()
    igSetItemDefaultFocus()
    marks.mark("records.import.cancel")
    igEndPopup()
