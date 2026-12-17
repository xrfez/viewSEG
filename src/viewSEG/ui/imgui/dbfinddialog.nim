## The question a project opened with no records database of its own asks when this computer
## holds the one of its id whose folder is gone (`core/app/dbfind`): Use it here takes it, New
## empty database does not. It opens in the middle of the main window whenever the question is
## asked, and stays until one of the two is clicked: the project's records database waits for
## the answer. The answer is the user's click only: no command carries it.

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
  DbFindUseWords* = "Use it here"
  DbFindNewWords* = "New empty database"
  DbFindId = "Use this project's records database?###records.find"

proc drawDbFind*(ui: var DbFindUi; st: AppState; marks: var Marks): DbFindAnswer =
  ## Use it here answers yes, New empty database no; the question is fixed while it is open.
  result = dfNone
  let find = st.dbFind
  if find.asking and find.revision != ui.shownRevision:
    ui.shownRevision = find.revision
    ui.question = find.question
    igOpenPopup_Str(DbFindId.cstring, 0)
  centreModal(DbFindId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 28, y: 0),
    ImVec2_c(x: igGetFontSize() * 42, y: 4000), nil, nil)
  if igBeginPopupModal(DbFindId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("records.find")
    igTextWrapped("%s", ui.question.cstring)
    igSeparator()
    if igButton((IconRecords & "  " & DbFindUseWords).cstring, ImVec2_c(x: 0, y: 0)):
      result = dfUse
      igCloseCurrentPopup()
    marks.mark("records.find.use")
    igSameLine(0, -1)
    if igButton(DbFindNewWords.cstring, ImVec2_c(x: 0, y: 0)):
      result = dfNew
      igCloseCurrentPopup()
    marks.mark("records.find.new")
    if not find.asking: igCloseCurrentPopup() # (left, or answered elsewhere)
    igEndPopup()

proc takeAnswer*(st: var AppState; answer: DbFindAnswer) =
  ## Gives the program what the dialog's buttons said this frame, if anything.
  if answer != dfNone: st.answerDbFind(yes = answer == dfUse)
