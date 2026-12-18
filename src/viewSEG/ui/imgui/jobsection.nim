## The Project window's "Job counts" section: whether counts are stored and of which
## gathers, a change of that kind, the R and S switches of the adds to come, and Clear job
## counts. A change of kind and Clear are asked first (`ui/imgui/clearjobcounts`). Before the
## first add no gathers are counted: a switch not chosen is shown as left to that add's
## files, which is what the add does.

import std/options
import imguin/cimgui
from explainmenu import TipWidth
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
  igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igEndTooltip()

proc dim(t: Theme; text: string) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("%s", text.cstring)
  igPopStyleColor(1)

proc drawSide(label, mark: string; now: Option[JobSwitch]; byFiles: bool;
    marks: var Marks): string =
  ## One side's choices. `byFiles`: the gathers counted are not set yet, so a first choice
  ## leaves the side to the files of the first add (`now` none). Returns the word of the
  ## choice clicked ("default" for that one), else "".
  result = ""
  igTextUnformatted(label.cstring, nil)
  if byFiles:
    igSameLine(0, -1)
    if igRadioButton_Bool(("by the files##" & mark).cstring, now.isNone) and now.isSome:
      result = "default"
    marks.mark(mark & ".files")
    if now.isNone: marks.mark(mark & " is by the files")
  for (choice, word) in [(jswAppend, "append"), (jswOverwrite, "overwrite")]:
    igSameLine(0, -1)
    let on = now == some(choice)
    if igRadioButton_Bool((word & "##" & mark).cstring, on) and not on:
      result = word
    marks.mark(mark & "." & word)
    if on: marks.mark(mark & " is " & word)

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
  let why = clearRefusal(st.jobCounts.writing, true)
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
  # Before the first add no gathers are counted: that add's files set them, and with them
  # each side the user did not choose. Only a choice is shown as one until then.
  let unset = kind notin ["shot", "receiver"]
  if view.have and unset:
    t.dim("Not set yet: the first add's files set it.")
  let choice = st.jobCounts.switchChoice
  var shown = choice
  if not unset:
    let now = chosenSwitches(if kind == "receiver": jgkReceiver else: jgkShot, choice)
    shown = JobSwitchChoice(receivers: some(now.receivers), sources: some(now.sources))
  let receivers = drawSide("Receivers", "project.job.receivers", shown.receivers, unset, marks)
  if shown.receivers.isNone: t.dim("By the files: " & byFilesWords(true) & ".")
  let sources = drawSide("Sources", "project.job.sources", shown.sources, unset, marks)
  if shown.sources.isNone: t.dim("By the files: " & byFilesWords(false) & ".")
  if receivers.len > 0 or sources.len > 0:
    result.commands.add Command(kind: ckJobSwitches, jobReceivers: receivers,
      jobSources: sources)
  for (counted, word, whose) in [(jgkShot, "shot", "Shot gathers: "),
      (jgkReceiver, "receiver", "Receiver gathers: ")]:
    if unset or kind == word:
      # (not set yet: what each kind of files would meet, named for its gathers)
      let now = chosenSwitches(counted, choice)
      let tag = if unset: "." & word else: ""
      if ownerSwitch(counted, now) == jswAppend:
        t.dim((if unset: whose else: "") & OwnAppendWarning)
        marks.mark("project.job.warning.append" & tag)
      if destinationSwitch(counted, now) == jswOverwrite:
        t.dim((if unset: whose else: "") & OtherOverwriteWarning)
        marks.mark("project.job.warning.overwrite" & tag)
  igBeginDisabled(why.len > 0)
  if igButton((IconTrash & "  " & ClearJobCountsWords & "...").cstring, ImVec2_c(x: 0, y: 0)):
    result.clear = true
  igEndDisabled()
  tip(if why.len > 0: why else: ClearJobCountsHelp)
  marks.mark("project.job.clear")
