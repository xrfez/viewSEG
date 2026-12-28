## The question a project opened with no records database of its own asks when this computer
## holds the one of its id whose folder is gone (`core/app/dbfind`). Use it here takes it.
## Use this folder's database tries to open the project's own database. The question opens in
## the middle of the main window. Dismissing it uses this folder's database.

import imguin/cimgui
import ../../core/state
from ../../core/app/dbfind import asking, question, revision
import chrome, icons, marks, placement

type
  DbFindUi* = object
    ## The dialog's own state between frames.
    shownRevision: int ## the revision of the question it was opened for (a question has 1 or more)
    question: string

  DbFindAnswer* = enum
    ## What the dialog's buttons said this frame.
    dfNone, dfUse, dfNew

const
  DbFindUseWords = "Use it here"
  DbFindOwnWords = "Use this folder's database"
  DbFindId = "Use this project's records database?###records.find"

proc drawDbFind*(ui: var DbFindUi; st: AppState; marks: var Marks): DbFindAnswer =
  ## Use it here answers yes. Use this folder's database answers no.
  result = dfNone
  let find = st.dbFind
  if find.asking and find.revision != ui.shownRevision:
    ui.shownRevision = find.revision
    ui.question = find.question
    igOpenPopup_Str(DbFindId.cstring, 0)
  centreModal(DbFindId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 28, y: 0),
    ImVec2_c(x: igGetFontSize() * 42, y: 4000), nil, nil)
  let modal = beginModal(DbFindId, ImGui_WindowFlags_AlwaysAutoResize.cint)
  var useFolder = modal.dismissed
  if modal.shown:
    marks.markWindow("records.find")
    igTextWrapped("%s", ui.question.cstring)
    igSeparator()
    if igButton((IconRecords & "  " & DbFindUseWords).cstring, ImVec2_c(x: 0, y: 0)):
      result = dfUse
      igCloseCurrentPopup()
    marks.mark("records.find.use")
    igSameLine(0, -1)
    if igButton(DbFindOwnWords.cstring, ImVec2_c(x: 0, y: 0)):
      useFolder = true
      igCloseCurrentPopup()
    marks.mark("records.find.new")
    if not find.asking: igCloseCurrentPopup() # (left, or answered elsewhere)
    endModal()
  if useFolder: result = dfNew

proc takeAnswer*(st: var AppState; answer: DbFindAnswer) =
  ## Gives the program what the dialog's buttons said this frame, if anything.
  if answer != dfNone: st.answerDbFind(yes = answer == dfUse)
