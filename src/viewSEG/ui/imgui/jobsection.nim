## The Project window's "Job counts" section: whether counts are stored and of which
## gathers, a change of that kind, the R and S switches of the adds to come, and Clear job
## counts. A change of kind and Clear are asked first (`ui/imgui/clearjobcounts`). Before the
## first add no gathers are counted: a switch not chosen is shown as left to that add's
## files, which is what the add does.

import std/options
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/state
from ../../core/optiondocs import OptionDoc
from ../../core/projectdocs import ProjectOption, poJobClear, poJobReceiver, poJobShot,
  poReceiversAppend, poReceiversFiles, poReceiversOverwrite, poSourcesAppend, poSourcesFiles,
  poSourcesOverwrite
import ../../view/theme
import icons, marks, style
from ../../core/records/jobcountread import CountState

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

func help(row: OptionDoc): string =
  ## The tooltip of a row: the reason it cannot be used now, else what it does.
  if not row.available and row.whyNot.len > 0: row.whyNot else: row.explain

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
    rows: array[3, OptionDoc]; marks: var Marks): string =
  ## One side's choices. `byFiles`: the gathers counted are not set yet, so a first choice
  ## leaves the side to the files of the first add (`now` none). Returns the word of the
  ## choice clicked ("default" for that one), else "".
  result = ""
  igTextUnformatted(label.cstring, nil)
  if byFiles:
    igSameLine(0, -1)
    if igRadioButton_Bool((rows[0].label & "##" & mark).cstring, now.isNone) and now.isSome:
      result = "default"
    tip(rows[0].help)
    marks.mark(mark & ".files")
    if now.isNone: marks.mark(mark & " is by the files")
  for (choice, word, row) in [(jswAppend, "append", rows[1]), (jswOverwrite, "overwrite", rows[2])]:
    igSameLine(0, -1)
    let on = now == some(choice)
    if igRadioButton_Bool((row.label & "##" & mark).cstring, on) and not on:
      result = word
    tip(row.help)
    marks.mark(mark & "." & word)
    if on: marks.mark(mark & " is " & word)

proc drawJobSection*(st: AppState; t: Theme; marks: var Marks;
    docs: array[ProjectOption, OptionDoc]): JobSectionOutput =
  ## The section, collapsed until opened. Its labels and tooltips are the rows of `docs`
  ## (`projectDocs`).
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
  for (word, row) in [("shot", docs[poJobShot]), ("receiver", docs[poJobReceiver])]:
    igSameLine(0, -1)
    if igRadioButton_Bool(row.label.cstring, kind == word) and kind != word:
      result.kind = word
    tip(row.help)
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
  let receivers = drawSide("Receivers", "project.job.receivers", shown.receivers, unset,
    [docs[poReceiversFiles], docs[poReceiversAppend], docs[poReceiversOverwrite]], marks)
  if shown.receivers.isNone: t.dim("By the files: " & byFilesWords(true) & ".")
  let sources = drawSide("Sources", "project.job.sources", shown.sources, unset,
    [docs[poSourcesFiles], docs[poSourcesAppend], docs[poSourcesOverwrite]], marks)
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
  igBeginDisabled(not docs[poJobClear].available)
  if igButton((IconTrash & "  " & docs[poJobClear].label).cstring, ImVec2_c(x: 0, y: 0)):
    result.clear = true
  igEndDisabled()
  tip(docs[poJobClear].help)
  marks.mark("project.job.clear")
