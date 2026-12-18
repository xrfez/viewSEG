## What each control of the Vibrator QC window says about itself: one table of labels and
## sentences that the window's tooltips and the agent's `vibratorQcOptions` read, so the two
## cannot differ. The window is one: it judges the signature files of a folder, or files the
## user picks, against the project's vibrator QC configuration.
##
## An agent starts a run with `run vibrator qc` (a folder and whether its subfolders are run
## too) and reads the run in the `vibratorQc` part. The rows describe what the application
## holds, the same whether the window is open, closed, never opened or the application is
## minimized: Folder and Include subfolders give the going or last run's; Run, Folder and
## Include subfolders are available when `run vibrator qc` would be accepted, else its
## refusal; Cancel, Copy and Export CSV... follow the run's stage. The files picked, the ticks,
## the filter and the sort are the user's unrun choices in the window: those rows give no
## value and say so.

import std/strutils
import jobs, optiondocs, reportrun, state, vibfolderconf, vibfolderqc
from filelist import MaxTreeFiles

export optiondocs.OptionDoc

type
  VibQcOption* = enum
    ## A control of the Vibrator QC window, in draw order.
    vqRun = "run"                ## the Run button
    vqCancel = "cancel"          ## the Cancel button, shown while judging
    vqCopy = "copy"              ## the Copy button of the results table
    vqExport = "export"          ## the Export CSV... button
    vqTabFiles = "tab.files"     ## the Files tab
    vqFolder = "folder"          ## the Folder... button
    vqFiles = "files"            ## the Files... button
    vqSubfolders = "subfolders"  ## the Include subfolders tick
    vqAll = "all"                ## the All button, ticking every listed file
    vqNone = "none"              ## the None button, unticking every listed file
    vqSelection = "selection"    ## the tick of each listed file
    vqTabResults = "tab.results" ## the Results tab
    vqFilter = "filter"          ## the filter box over the results
    vqSort = "sort"              ## the results' column headers, most of which sort

const
  NothingChosen* = "Choose a folder or files." ## Run greyed: nothing is chosen in the window.
  NoTicked* = "Tick at least one file." ## Run greyed: every listed file is unticked.
  NoRows* = "No results yet. Choose a folder or files, tick them and choose Run."
    ## Copy and Export CSV...: no run has given a results table.
  NoFiles* = "No signature files in this folder." ## The chosen folder lists no signature file.
  NoRunGoing* = "No run is going." ## Cancel: no run is listing or judging.
  CancelListingWhy* = "The window shows no Cancel while the files are listed; \"" &
    $ckCancelJob & "\" with `vibratorQc.listJob` stops the listing." ## Cancel during listing.
  UserChoiceWhy* = "The user's choice, in the window: it is not read here and an agent cannot" &
    " make it." ## The rows of the window's unrun choices: files, ticks, filter and sort.
  NoCommand = "No command is offered to an agent: "
  RunChange = "command \"" & $ckRunVibratorQc & "\": vibFolder (the folder whose listed" &
    " signature files are all judged), vibSubfolders (also the folders inside it; a listing" &
    " with subfolders stops at " & insertSep($MaxTreeFiles, ',') & " files). Requires change."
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
      explain: "Shows only the rows whose file, electronics or vibrator number, FFID, source" &
        " line, source point, kind, pair, verdict, outcome, sentence, polarity, problem, force" &
        " reason, warnings or weight notes hold the text typed here, ignoring case."),
    vqSort: OptionDoc(id: "sort", label: "Column headers",
      explain: "Sorts the rows by the column; click it again to reverse. FFID, Source line," &
        " Source point, Phase to the recorded reference, Recorded reference to the plan and" &
        " Warnings do not sort.")]
  Refusals: array[VibQcOption, string] = [
    vqRun: "", vqCancel: "",
    vqCopy: NoCommand & "the clipboard is the window's; the rows are in `vibratorQc`.",
    vqExport: NoCommand & "the window asks where to write; the rows are in `vibratorQc`.",
    vqTabFiles: NoCommand & "a tab is the window's own view.",
    vqFolder: "", vqFiles: NoCommand & "a run judges every listed signature file; recursively, the limit is 20,000 files.",
    vqSubfolders: "",
    vqAll: NoCommand & "a run judges every listed signature file; recursively, the limit is 20,000 files.",
    vqNone: NoCommand & "a run judges every listed signature file; recursively, the limit is 20,000 files.",
    vqSelection: NoCommand & "a run judges every listed signature file; recursively, the limit is 20,000 files.",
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

func whyNot(option: VibQcOption; st: AppState; run: FolderRun): string =
  case option
  of vqRun, vqFolder, vqSubfolders: result = st.vibratorRunWhy(vibQcConfig(st))
  of vqCancel:
    case run.stage
    of rsListing: result = CancelListingWhy
    of rsRunning: discard
    else: result = NoRunGoing
  of vqCopy, vqExport:
    if not (run.stage == rsDone or run.stage == rsCancelled and run.job != NoJob):
      result = NoRows
  of vqFiles, vqAll, vqNone, vqSelection, vqFilter, vqSort: result = UserChoiceWhy
  of vqTabFiles, vqTabResults: discard

func valueOf(option: VibQcOption; run: FolderRun): string =
  case option
  of vqFolder: run.folder
  of vqSubfolders: (if run.subfolders: "on" else: "off")
  else: ""

func vibratorQcDocs*(st: AppState): seq[OptionDoc] =
  ## The window's controls in draw order, described from the going or last run and the
  ## `run vibrator qc` command; the user's unrun choices in the window are not read.
  let run = st.folderRun(frVibrator)
  for option in VibQcOption:
    var row = vibQcWords(option)
    row.id = "vibratorQc." & row.id
    row.value = option.valueOf(run)
    row.whyNot = option.whyNot(st, run)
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
