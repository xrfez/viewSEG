## What each control of the Vibrator QC window says about itself: one table of labels and
## sentences that the window's tooltips and the agent's `vibratorQcOptions` read, so the two
## cannot differ. The window is one: it judges the signature files of a folder, or files the
## user picks, against the project's vibrator QC configuration.
##
## An agent starts a run with `run vibrator qc` (a folder and whether its subfolders are run
## too) and reads the run in the `vibratorQc` part. It cannot pick files, tick or untick
## them, or filter and sort the rows: those rows say so in `refused`. The frontend supplies
## the current choices and the window's reasons, including edits made between runs.

import jobs, optiondocs, reportrun, state, vibfolderconf, vibfolderqc

export optiondocs.OptionDoc

type
  VibQcOption* = enum
    ## A control of the Vibrator QC window, in draw order.
    vqRun = "run"
    vqCancel = "cancel"
    vqCopy = "copy"
    vqExport = "export"
    vqTabFiles = "tab.files"
    vqFolder = "folder"
    vqFiles = "files"
    vqSubfolders = "subfolders"
    vqAll = "all"
    vqNone = "none"
    vqSelection = "selection"
    vqTabResults = "tab.results"
    vqFilter = "filter"
    vqSort = "sort"

  VibQcValues* = object   ## The current choices and reasons from the Vibrator QC window.
    folder*: string       ## The chosen folder, empty when there is none.
    files*: string        ## The window's summary of the files chosen individually.
    subfolders*: bool     ## Whether Include subfolders is ticked.
    selection*: string    ## The count of ticked and listed files shown in the window.
    filter*: string       ## The text typed into the results filter.
    sort*: string         ## The results column and sort direction.
    runWhy*: string       ## The reason Run is unavailable, empty when it can run.
    selectionWhy*: string ## Why the list offers no ticks to edit, empty when it has files.
    listing*: bool        ## The window is listing files for the choice.
    judging*: bool        ## The window is judging the files and shows Cancel.
    haveResults*: bool    ## The window holds a results table, including after cancellation.

const
  NothingChosen* = "Choose a folder or files."
  NoTicked* = "Tick at least one file."
  NoRows* = "No results yet. Choose a folder or files, tick them and choose Run."
  NoFiles* = "No signature files in this folder."
  NoRunGoing* = "No run is going."
  NoCommand = "No command is offered to an agent: "
  RunChange = "command \"" & $ckRunVibratorQc & "\": vibFolder (the folder whose signature" &
    " files are all judged), vibSubfolders (also the folders inside it). Requires change."
  Words: array[VibQcOption, OptionDoc] = [
    vqRun: OptionDoc(id: "run", label: "Run",
      explain: "Judges the ticked files against the project's vibrator QC configuration (set in" &
        " a Vibrator signature window). Needs that configuration, a folder or files chosen and" &
        " at least one file ticked."),
    vqCancel: OptionDoc(id: "cancel", label: "Cancel",
      explain: "Asks to stop judging the files."),
    vqCopy: OptionDoc(id: "copy", label: "Copy",
      explain: "Copies the whole results table as text, not only the rows the filter shows."),
    vqExport: OptionDoc(id: "export", label: "Export CSV...",
      explain: "Writes the whole results table, not only the rows the filter shows, to a CSV" &
        " file you choose."),
    vqTabFiles: OptionDoc(id: "tab.files", label: "Files",
      explain: "The folder or files to judge, and which of them to run."),
    vqFolder: OptionDoc(id: "folder", label: "Folder...",
      explain: "Choose a folder: its vibrator signature files are listed, all ticked. Nothing is" &
        " judged until you press Run."),
    vqFiles: OptionDoc(id: "files", label: "Files...",
      explain: "Choose signature files one by one instead of a folder. They replace the folder" &
        " chosen."),
    vqSubfolders: OptionDoc(id: "subfolders", label: "Include subfolders",
      explain: "Also run the files in the folders under the chosen folder. Off: only the files" &
        " in the folder itself."),
    vqAll: OptionDoc(id: "all", label: "All",
      explain: "Ticks every file listed for the next Run."),
    vqNone: OptionDoc(id: "none", label: "None",
      explain: "Unticks every file listed for the next Run."),
    vqSelection: OptionDoc(id: "selection", label: "File selection",
      explain: "The next Run judges the ticked files. A new list has every file ticked."),
    vqTabResults: OptionDoc(id: "tab.results", label: "Results",
      explain: "What the last run found: a row per file, with the totals above the tabs."),
    vqFilter: OptionDoc(id: "filter", label: "Filter the rows",
      explain: "Shows only the rows whose file, kind, pair, sentence, polarity, problem," &
        " warnings or verdict hold the text typed here, ignoring case."),
    vqSort: OptionDoc(id: "sort", label: "Column headers",
      explain: "Sorts the rows by the column; click it again to reverse. Warnings does not" &
        " sort.")]
  Refusals: array[VibQcOption, string] = [
    vqRun: "", vqCancel: "",
    vqCopy: NoCommand & "the clipboard is the window's; the rows are in `vibratorQc`.",
    vqExport: NoCommand & "the window asks where to write; the rows are in `vibratorQc`.",
    vqTabFiles: NoCommand & "a tab is the window's own view.",
    vqFolder: "", vqFiles: NoCommand & "a run judges every signature file of a folder.",
    vqSubfolders: "",
    vqAll: NoCommand & "a run judges every signature file of a folder.",
    vqNone: NoCommand & "a run judges every signature file of a folder.",
    vqSelection: NoCommand & "a run judges every signature file of a folder.",
    vqTabResults: NoCommand & "a tab is the window's own view.",
    vqFilter: NoCommand & "the rows of a run are in `vibratorQc`, whole.",
    vqSort: NoCommand & "the rows of a run are in `vibratorQc`, in the table's order."]

func vibQcWords*(option: VibQcOption): OptionDoc {.inline.} =
  ## The label and tooltip of the control as the window draws them, without a value.
  Words[option]

func runWhyFor*(config: VibQcConfig; chosen, listing, listed: bool; ticked: int): string =
  ## Why the window's Run is greyed, as its tooltip says; "" when it can run. `chosen`: a
  ## folder or files are chosen; `listing`: the list is being made; `listed`: it is made.
  if not config.configured: NotConfigured
  elif config.blocked.len > 0: config.blocked
  elif not chosen: NothingChosen
  elif listing or not listed: ListingPhase
  elif ticked == 0: NoTicked
  else: ""

func whyNot(option: VibQcOption; values: VibQcValues): string =
  case option
  of vqRun: result = values.runWhy
  of vqCancel:
    if values.listing: result = ListingPhase
    elif not values.judging: result = NoRunGoing
  of vqCopy, vqExport, vqSort:
    if not values.haveResults: result = NoRows
  of vqFolder, vqFiles, vqSubfolders:
    if values.judging: result = RunGoingWhy
  of vqAll, vqNone, vqSelection: result = values.selectionWhy
  of vqTabFiles, vqTabResults, vqFilter: discard

func valueOf(option: VibQcOption; values: VibQcValues): string =
  case option
  of vqFolder: values.folder
  of vqFiles: values.files
  of vqSubfolders: (if values.subfolders: "on" else: "off")
  of vqSelection: values.selection
  of vqFilter: values.filter
  of vqSort: values.sort
  else: ""

func vibratorQcDocs*(st: AppState; values: VibQcValues): seq[OptionDoc] =
  ## The window's controls in draw order, using its live choices and disabled reasons.
  let run = st.folderRun(frVibrator)
  for option in VibQcOption:
    var row = vibQcWords(option)
    row.id = "vibratorQc." & row.id
    row.value = option.valueOf(values)
    row.whyNot = option.whyNot(values)
    row.available = row.whyNot.len == 0
    case option
    of vqRun, vqFolder, vqSubfolders: row.change = RunChange
    of vqCancel:
      let job = if run.listJob != NoJob:
          "`vibratorQc.listJob` (asks the listing or judging to stop)"
        else: "`vibratorQc.job` (asks judging to stop)"
      row.change = "command \"" & $ckCancelJob & "\": job from " & job & "."
    else: row.refused = Refusals[option]
    result.add row

func vibratorQcDocs*(st: AppState): seq[OptionDoc] =
  ## The controls with the starting choices, for a read without a frontend.
  st.vibratorQcDocs(VibQcValues(
    runWhy: runWhyFor(vibQcConfig(st), false, false, false, 0), selectionWhy: NothingChosen))
