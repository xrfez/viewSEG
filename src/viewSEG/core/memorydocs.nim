## The File memory controls, shared by the window and the named `memoryOptions` read.

import std/[options, sequtils]
import agentlevel, optiondocs, state

type
  MemoryOption* = enum
    ## The controls in draw order, with their stable row IDs.
    moRemove = "memory.remove"
    moGone = "memory.gone"
    moRefresh = "memory.refresh"
    moCompact = "memory.compact"
    moOld = "memory.old"
    moDays = "memory.days"
    moAge = "memory.age"
    moConfirmRemove = "memory.confirm.remove"
    moConfirmCancel = "memory.confirm.cancel"
    moCompactGo = "memory.compact.go"
    moCompactCancel = "memory.compact.cancel"

  MemoryChoices* = object
    ## Counts and the window's choices, when drawing a control.
    selected*: bool                             ## a file from the current list is selected
    days*: Option[int]                          ## the user's threshold, supplied by the window
    gone*, old*: int                            ## counts of files matching each removal
    confirmingForget*, confirmingCompact*: bool ## which confirmation is shown

func row(option: MemoryOption; label, explain: string; why = ""; value = "";
    unit = ""; change = ""; refused = ""): OptionDoc =
  result = OptionDoc(id: $option, label: label, explain: explain, value: value, unit: unit,
    available: why.len == 0, whyNot: why, change: change, refused: refused)
  if why.len > 0:
    result.explain = why

proc memoryDoc*(state: AppState; option: MemoryOption; choices: MemoryChoices): OptionDoc =
  ## Gives the label, tooltip and availability for one control with the current choices.
  const
    Listing = "The file memory is being read"
    ForgetClosed = "The removal confirmation is opened in File memory"
    CompactClosed = "The Remove old records confirmation is opened in File memory"
    UserChoice = "The user does this in the window."
    InWindow = ". The window's choice"
  let drawn = choices.days.isSome ## the window supplied its selection and days
  let listing = state.memoryList.listing
  case option
  of moRemove:
    let why = if listing: Listing
      elif drawn and not choices.selected: "Select a file in the list"
      else: ""
    result = row(option, "Remove", "Forget the file selected in the list" &
      (if drawn: "" else: InWindow & " is the selected file"), why,
      refused = writeRefused(ckForgetFiles))
  of moGone:
    let why = if listing: Listing
      elif choices.gone == 0: "No listed files are marked gone"
      else: ""
    result = row(option, "Remove the gone (" & $choices.gone & ")",
      "Forget the files that are not where they were last seen", why,
      refused = writeRefused(ckForgetFiles))
  of moRefresh:
    result = row(option, "Refresh", "Read the file memory again", if listing: Listing else: "",
      change = "command \"" & $ckFileMemory & "\", then \"" & $ckLookDatabase &
        "\". Read the results in memory. Requires look.")
  of moCompact:
    let page = state.recordsPage
    let why = if state.fileIdentifying: IdentifyingWhy
      elif page.compacting: "A removal of old records is under way"
      elif page.planWhy.len > 0: page.planWhy
      elif not page.planned: "The removal plan has not been read"
      elif page.plan.len == 0: "The plan removes nothing"
      else: ""
    result = row(option, "Remove old records",
      "Remove what the plan names. The file keeps its size and reuses the space; asks first",
      why, refused = writeRefused(ckCompactDatabase))
  of moOld:
    let why = if listing: Listing
      elif drawn and choices.old == 0: "No listed files match the number of days"
      else: ""
    result = row(option, "Remove those not opened for",
      "Forget the files not opened for this many days or more" &
      (if drawn: " (" & $choices.old & " now)" else: InWindow & " is the number of days"),
      why, refused = writeRefused(ckForgetFiles))
  of moDays:
    let value = if choices.days.isSome: $choices.days.get else: ""
    result = row(option, "days",
      "Files not opened for this many days or more are the ones that button forgets",
      value = value, unit = "days", refused = UserChoice)
  of moAge:
    result = row(option, "days: the age limit for removing old records (0: none)",
      "A file not seen for this many days is in the plan, and each time the records " &
      "database opens, a plan holding one opens this window (nothing goes unless you " &
      "confirm it). 0: no age limit, and nothing done by itself. Kept in the settings",
      value = $state.settings.recordsAgeDays, unit = "days", refused = writeRefused(ckSettings))
  of moConfirmRemove:
    result = row(option, "Remove",
      "Forget these files' edits, choices and pick marks (the files themselves stay)",
      if choices.confirmingForget: "" else: ForgetClosed, refused = writeRefused(ckForgetFiles))
  of moConfirmCancel:
    result = row(option, "Cancel", "Keep them in the file memory (Escape)",
      if choices.confirmingForget: "" else: ForgetClosed, refused = UserChoice)
  of moCompactGo:
    let why = if not choices.confirmingCompact: CompactClosed
      elif state.fileIdentifying: IdentifyingWhy
      else: ""
    result = row(option, "Remove old records",
      "Remove what is listed. The file keeps its size and reuses the space (it starts " &
      "at once; work goes on)", why, refused = writeRefused(ckCompactDatabase))
  of moCompactCancel:
    result = row(option, "Cancel", "Keep everything (Escape)",
      if choices.confirmingCompact: "" else: CompactClosed, refused = UserChoice)

proc memoryDocs*(state: AppState; choices: MemoryChoices): array[MemoryOption, OptionDoc] =
  ## Gives the controls in draw order with the frontend's current choices.
  for option in MemoryOption:
    result[option] = state.memoryDoc(option, choices)

proc memoryDocs*(state: AppState): array[MemoryOption, OptionDoc] =
  ## Gives the controls from AppState. The window holds the user's selection, days and
  ## confirmations.
  let gone = state.memoryList.records.countIt(it.gone)
  result = state.memoryDocs(MemoryChoices(gone: gone))
