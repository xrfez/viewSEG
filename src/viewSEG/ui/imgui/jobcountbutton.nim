## **Add job counts** on a File or Folder tab. Drawn even when it cannot run, with the
## reason on the tip. A press asks `ckAddJobCounts` for that tab's reader.

import imguin/cimgui
import ../../core/state
import marks

proc tip(text: string) =
  if text.len == 0 or not igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) or not igBeginItemTooltip():
    return
  igPushTextWrapPos(igGetFontSize() * 30)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igEndTooltip()

proc drawAddJobCounts*(st: AppState; marks: var Marks; prefix: string; folderTab: bool;
    fileConsumer, folderConsumer: JobCountConsumer; commands: var seq[Command]) =
  ## The button for the tab on screen. `prefix` is the window's mark (`missing`, `quality`).
  ## Disabled when no project is open, the project is read-only, a capture or a commit is
  ## running, or this tab's preview is not ready.
  let consumer = if folderTab: folderConsumer else: fileConsumer
  let ready = st.jobCounts.previewStatus(consumer) == psReady
  var why = ""
  if not st.inProject: why = "no project is open"
  elif st.project.readOnly:
    why = "the project is open read-only (" &
      (if st.project.whyReadOnly.len > 0: st.project.whyReadOnly else: "it is read-only") & ")"
  elif st.jobCounts.writing: why = "job counts are being committed"
  elif not ready: why = "the preview is not ready"
  igBeginDisabled(why.len > 0)
  if igButton("Add job counts".cstring, ImVec2_c(x: 0, y: 0)) and why.len == 0:
    commands.add Command(kind: ckAddJobCounts, jobConfirmed: true,
      jobConsumer: ord(consumer) + 1)
  igEndDisabled()
  marks.mark(prefix & ".addjob")
  tip(why)
