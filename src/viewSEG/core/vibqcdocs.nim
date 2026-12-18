## What each control of the Vibrator QC window says about itself: one table of labels and
## sentences that the window's tooltips and the agent's `vibratorQcOptions` read, so the two
## cannot differ. The window is one: it judges the signature files of a folder, or files the
## user picks, against the project's vibrator QC configuration.
##
## An agent starts a run with `run vibrator qc` (a folder and whether its subfolders are run
## too) and reads the run in the `vibratorQc` part. It cannot pick files, tick or untick
## them, or filter and sort the rows: those rows say so in `refused`. A row's `value` is
## the latest run's, as the window follows an agent's run; what the user has chosen in the
## window and not run is the window's own.

import optiondocs, reportrun, state, vibfolderconf, vibfolderjobs, vibfolderqc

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
      explain: "Stops the run that is listing or judging the files."),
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
    vqAll: OptionDoc(id: "all", label: "All", explain: "Ticks every file listed."),
    vqNone: OptionDoc(id: "none", label: "None", explain: "Unticks every file listed."),
    vqSelection: OptionDoc(id: "selection", label: "File selection",
      explain: "Tick the files to run: only ticked files are judged. A new list has every file" &
        " ticked."),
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

func running(run: FolderRun): bool {.inline.} =
  run.stage in {rsListing, rsRunning}

func listedCount(run: FolderRun): int =
  let listed = FolderListSink(run.listSink)
  if listed.isNil: 0 else: listed.files.len

func whyNot(option: VibQcOption; st: AppState; config: VibQcConfig): string =
  ## Why the control cannot be used now, by the latest run; "" when it can.
  let run = st.folderRun(frVibrator)
  case option
  of vqRun: result = st.vibratorRunWhy(config)
  of vqCancel:
    if not run.running: result = NoRunGoing
  of vqCopy, vqExport:
    if run.stage != rsDone: result = NoRows
  of vqFolder, vqFiles, vqSubfolders:
    if run.running: result = RunGoingWhy
  of vqAll, vqNone, vqSelection:
    if run.serial == 0: result = NothingChosen
    elif run.stage == rsListing: result = ListingPhase
    elif run.why == NoSignatureFiles: result = NoFiles
    elif run.running: result = RunGoingWhy
  of vqTabFiles, vqTabResults, vqFilter, vqSort: discard

func valueOf(option: VibQcOption; run: FolderRun): string =
  ## The latest run's folder and subfolder choice; "" for the rest.
  case option
  of vqFolder: (if run.serial == 0: "" elif run.folder.len > 0: run.folder else: "none")
  of vqSubfolders: (if run.serial == 0: "" elif run.subfolders: "on" else: "off")
  else: ""

func vibratorQcDocs*(st: AppState): seq[OptionDoc] =
  ## The window's controls in draw order, with the latest run's folder and the reason a
  ## control cannot be used now.
  let run = st.folderRun(frVibrator)
  let config = vibQcConfig(st)
  for option in VibQcOption:
    var row = vibQcWords(option)
    row.id = "vibratorQc." & row.id
    row.value = option.valueOf(run)
    row.whyNot = option.whyNot(st, config)
    row.available = row.whyNot.len == 0
    case option
    of vqRun, vqFolder, vqSubfolders: row.change = RunChange
    of vqCancel:
      row.change = "command \"" & $ckCancelJob & "\": job (the id `" & $ckRunVibratorQc &
        "` answered; it stops the listing and the judging)."
    else: row.refused = Refusals[option]
    result.add row
