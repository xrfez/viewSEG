## **Add job counts** on a File or Folder tab. Drawn even when it cannot run, with the
## reason on the tip. A press asks first; Yes sends `ckAddJobCounts` confirmed for that
## tab's reader. Cancel and Escape send nothing.

import std/tables
import imguin/cimgui
import ../../core/[reportdocs, state]
from explainmenu import TipWidth
import marks, placement

var openAsk: Table[string, bool]

proc tip(text: string) =
  if text.len == 0 or not igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) or not igBeginItemTooltip():
    return
  igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igEndTooltip()

proc drawAddJobCounts*(st: AppState; marks: var Marks; prefix: string; folderTab: bool;
    fileConsumer, folderConsumer: JobCountConsumer; commands: var seq[Command]) =
  ## The button for the tab on screen. `prefix` is the window's mark (`missing`, `quality`).
  ## Disabled when no project is open, an add or a clear is
  ## running, or this tab's preview is not ready. Yes is the only press that adds.
  let consumer = if folderTab: folderConsumer else: fileConsumer
  let why = st.qualityAddWhy(consumer)
  let quality = consumer in {jcQuality, jcQualityFolder}
  let option = if folderTab: qoFolderAdd else: qoFileAdd
  let missing = if folderTab: moFolderAdd else: moFileAdd
  let id = "Add the job counts?###" & prefix & ".addjob.ask"
  igBeginDisabled(why.len > 0)
  if igButton(QualityAddLabel.cstring, ImVec2_c(x: 0, y: 0)) and why.len == 0:
    openAsk[prefix] = true
  igEndDisabled()
  marks.mark(prefix & ".addjob")
  if why.len > 0: marks.mark(prefix & ".addjob.off")
  tip(if why.len > 0: why elif quality: option.qualityTip else: missing.missingTip)
  if openAsk.getOrDefault(prefix):
    igOpenPopup_Str(id.cstring, 0)
    openAsk[prefix] = false
  centreModal(id)
  if igBeginPopupModal(id.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    igTextUnformatted("Add the job counts of this selection?".cstring, nil)
    for side in switchWords(st.jobCounts.switchChoice):
      igTextUnformatted(side.cstring, nil)
    marks.mark(prefix & ".addjob.switches")
    igSeparator()
    if igButton(qoAddConfirm.qualityLabel.cstring, ImVec2_c(x: 0, y: 0)):
      commands.add Command(kind: ckAddJobCounts, jobConfirmed: true,
        jobConsumer: ord(consumer) + 1)
      igCloseCurrentPopup()
    marks.mark(prefix & ".addjob.confirm")
    tip(if quality: qoAddConfirm.qualityTip else: moAddConfirm.missingTip)
    igSameLine(0, -1)
    if igButton(qoAddCancel.qualityLabel.cstring, ImVec2_c(x: 0, y: 0)) or
        igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      igCloseCurrentPopup()
    igSetItemDefaultFocus()
    marks.mark(prefix & ".addjob.cancel")
    tip(if quality: qoAddCancel.qualityTip else: moAddCancel.missingTip)
    igEndPopup()
