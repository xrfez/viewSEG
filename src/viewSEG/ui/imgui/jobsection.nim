## The Project window's "Job counts" section: whether counts are stored and of which
## gathers, a change of that kind, the R and S switches of the adds to come, and Clear job
## counts. A change of kind and Clear are asked first (`ui/imgui/clearjobcounts`).

import imguin/cimgui
import ../../core/state
import ../../view/theme
import icons, marks, style
from ../../core/records/jobcountread import CountState
from clearjobcounts import ClearJobCountsHelp, ClearJobCountsWords

type
  JobSectionOutput* = object
    ## What the section asks of the frontend this frame.
    read*: bool   ## the section is on screen: keep its look at the job fresh
    clear*: bool  ## Clear job counts was clicked
    kind*: string ## the other gather kind was clicked: "shot" or "receiver"
    commands*: seq[Command]

const
  OwnAppendWarning = "Append on the rows the gathers own adds other content to what they " &
    "hold: use it only for data that does not overlap."
  OtherOverwriteWarning = "Overwrite on the other side resets each row the files reach, " &
    "then builds it from that add's files only: add every file that reaches those rows."

proc tip(text: string) =
  if text.len == 0 or not igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) or not igBeginItemTooltip():
    return
  igPushTextWrapPos(igGetFontSize() * 30)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igEndTooltip()

proc dim(t: Theme; text: string) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("%s", text.cstring)
  igPopStyleColor(1)

proc drawSide(label, mark: string; now: JobSwitch; marks: var Marks): string =
  ## One side's two choices. Returns the word of the choice clicked, else "".
  result = ""
  igTextUnformatted(label.cstring, nil)
  for (choice, word) in [(jswAppend, "append"), (jswOverwrite, "overwrite")]:
    igSameLine(0, -1)
    if igRadioButton_Bool((word & "##" & mark).cstring, now == choice) and now != choice:
      result = word
    marks.mark(mark & "." & word)
    if now == choice: marks.mark(mark & " is " & word)

proc drawJobSection*(st: AppState; t: Theme; marks: var Marks): JobSectionOutput =
  ## The section, collapsed until opened.
  result = JobSectionOutput()
  let open = igCollapsingHeader_TreeNodeFlags("Job counts##jobcounts", 0)
  marks.mark("project.job")
  if not open: return
  result.read = true
  template view: untyped = st.jobCounts.job
  var kind = ""
  if view.have:
    kind = view.page.kind
    let started = view.page.state != cpEmpty
    igTextUnformatted((if started: "Counts: stored" else: "Counts: none yet").cstring, nil)
    marks.mark("project.job." & (if started: "started" else: "empty"))
  else:
    let why = if view.why.len > 0: view.why else: "reading..."
    igTextWrapped("%s", ("Counts: " & why).cstring)
  let why = clearRefusal(st.jobCounts.writing, true, st.readOnlyWhy)
  igBeginDisabled(why.len > 0 or not view.have)
  igTextUnformatted("Gathers counted:", nil)
  for (word, label) in [("shot", "Shot gathers"), ("receiver", "Receiver gathers")]:
    igSameLine(0, -1)
    if igRadioButton_Bool(label.cstring, kind == word) and kind != word:
      result.kind = word
    tip(why)
    marks.mark("project.job.kind." & word)
    if kind == word: marks.mark("project.job.kind is " & word)
  igEndDisabled()
  if view.have and kind.len == 0:
    t.dim("Not set yet: the first add sets it.")
  let counted = if kind == "receiver": jgkReceiver else: jgkShot
  let now = chosenSwitches(counted, st.jobCounts.switchChoice)
  let receivers = drawSide("Receivers", "project.job.receivers", now.receivers, marks)
  let sources = drawSide("Sources", "project.job.sources", now.sources, marks)
  if receivers.len > 0 or sources.len > 0:
    result.commands.add Command(kind: ckJobSwitches, jobReceivers: receivers,
      jobSources: sources)
  let own = if counted == jgkShot: now.sources else: now.receivers
  let other = if counted == jgkShot: now.receivers else: now.sources
  if own == jswAppend:
    t.dim(OwnAppendWarning)
    marks.mark("project.job.warning.append")
  if other == jswOverwrite:
    t.dim(OtherOverwriteWarning)
    marks.mark("project.job.warning.overwrite")
  igBeginDisabled(why.len > 0)
  if igButton((IconTrash & "  " & ClearJobCountsWords & "...").cstring, ImVec2_c(x: 0, y: 0)):
    result.clear = true
  igEndDisabled()
  tip(if why.len > 0: why else: ClearJobCountsHelp)
  marks.mark("project.job.clear")
