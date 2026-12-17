## What each option of the Files window says about itself: one table that both the
## window's labels and tooltips and the agent's `state` read (`fileList`'s `options`)
## draw from, so the two cannot differ. It gives `OptionDoc` rows, as `optiondocs` does
## for the map.
##
## The window draws `filesLabel` and `filesTip`; `filesDocs` gives the same words, with
## the value now, to the agent.

import std/[options, os]
import filekinds, optiondocs, state, windowbook

type
  FilesOption* = enum
    ## The Files window's controls that hold an option or do a thing the agent can too.
    foFilter = "filter"
    foFollow = "follow"
    foSubfolders = "subfolders"
    foSignatures = "signatures"
    foFolder = "folder"
    foOpenFolder = "open-folder"
    foRefresh = "refresh"
    foUp = "up"
    foController = "controller"
    foVibrator = "vibrator"

const
  FollowWords* = "Follow the latest file"
    ## The action's words, in the menu and on the Files button
  FollowHelp* = "On: each file that appears in the folder listed is shown in the " &
    "plot once it is completely written (its size has stopped changing and it is whole). " &
    "Off: the plot stays on the file you chose; new files are marked in Files."
    ## What Follow the latest file does, in the menu and in Files
  OpenFolderWords* = "Open folder..."
    ## The open-folder button's tip, before its shortcut

  FilterChange = "command \"" & $ckWindows & "\": window \"files\", windowPatch.filter (the" &
    " text; \"\" shows every file). For the session. Requires keep."
  FollowChange = "command \"" & $ckFollowLatest & "\": followLatest (true or false)." &
    " Requires keep."
  SubfoldersChange = "command \"" & $ckSubfolders & "\": subfolders (true when not given)." &
    " For the session."
  BrowseChange = "command \"" & $ckBrowse & "\": paths (the folder to list)."
  SweepChange = "command \"" & $ckWindows & "\": window \"files\", windowPatch.controller" &
    " (the serial) or windowPatch.vibrator (the ID); below 0 is all. Requires keep."

func filesLabel*(o: FilesOption): string =
  ## The option's words as the window shows them (the window may put an icon before).
  case o
  of foFilter: "Filter by name"
  of foFollow: FollowWords
  of foSubfolders: "Include subfolders"
  of foSignatures: "Signature files"
  of foFolder: "Folder"
  of foOpenFolder: OpenFolderWords
  of foRefresh: "Refresh"
  of foUp: "Folder above"
  of foController: "Controller"
  of foVibrator: "Vibrator"

func upState*(st: AppState): tuple[ok: bool, words: string] =
  ## Whether the folder above can be listed, and the words that say it or why not.
  let folder = st.fileList.folder
  if folder.len == 0: (false, "The list holds chosen files, not a folder")
  elif folder.isRootDir: (false, "The folder is at the top of its drive")
  else: (true, "List the folder above this one")

func filesTip*(o: FilesOption; st: AppState): string =
  ## The option's tooltip: what it does, as the window shows it now.
  case o
  of foFilter:
    "Show only the files whose names (or, with the subfolders included, whose " &
      "subfolders) hold every word typed here"
  of foFollow:
    FollowWords & ": " & (if st.settings.files.followLatest: "on" else: "off") & ".\n" &
      FollowHelp
  of foSubfolders:
    "List the seismic files of every folder below this one too, with the folder " &
      "each is in shown in the Folder column. Kept with the project when one is open, " &
      "else in the settings."
  of foSignatures:
    "List a vibrator controller's .dat and .vib signature files, step through them and " &
      "follow them like seismic files. Off: they stay in the scan, counted, and are left " &
      "out of the table, the arrow keys and Follow the latest file; an explicit open " &
      "always works."
  of foFolder:
    let title = st.fileList.title
    (if title.len > 0: title & "\n" else: "") & "The folders opened before are in this list."
  of foOpenFolder: OpenFolderWords
  of foRefresh: "List the folder again"
  of foUp: st.upState.words
  of foController:
    "Show only this controller's sweeps. A .vib takes its controller from the .dat of its " &
      "sweep, never from the folder it is in. A .vib with no .dat has no controller."
  of foVibrator:
    "Show only this vibrator's sweeps (the vibrator ID in the .dat's QC record; a .vib " &
      "takes it from the .dat of its sweep)"

func signatureEntries(st: AppState): int =
  # Index through the borrowed listing. Iterating its entries by value copies the sequence.
  template entries: untyped = st.fileList.entries
  for i in 0..<entries.len:
    if entries[i].kind in SignatureFileKinds: inc result

func onOff(on: bool): string =
  if on: "on" else: "off"

func filesDocs*(st: AppState): seq[OptionDoc] =
  ## The Files window's options in the order the window draws them, with their value now.
  let book = st.windows.files
  template list: untyped = st.fileList
  let sweeps = st.settings.files.listSignatureFiles and st.signatureEntries > 0
  let sweepWhy = if not st.settings.files.listSignatureFiles: "Signature files is off"
    else: "the listing holds no signature files"
  for o in FilesOption:
    var d = OptionDoc(id: "files." & $o, label: filesLabel(o), explain: filesTip(o, st),
      available: true)
    case o
    of foFilter:
      (d.value, d.change) = (book.filter, FilterChange)
    of foFollow:
      (d.value, d.change) = (onOff(st.settings.files.followLatest), FollowChange)
      d.explain = FollowHelp
    of foSubfolders:
      (d.value, d.change) = (onOff(st.includesSubfolders), SubfoldersChange)
    of foSignatures:
      d.value = onOff(st.settings.files.listSignatureFiles)
      d.refused = "no command sets it: it is the window's tick (the same as in Settings)"
    of foFolder:
      (d.value, d.change) = (list.folder, BrowseChange)
    of foOpenFolder:
      d.refused = "it opens the system's folder dialog; an agent lists a folder with browse"
    of foRefresh:
      let asked = list.folder.len > 0 or list.asked.len > 0
      (d.available, d.change) = (asked, BrowseChange)
      if not asked: d.whyNot = "nothing has been listed"
    of foUp:
      let (ok, words) = st.upState
      (d.available, d.change) = (ok, BrowseChange)
      if ok: d.explain = words else: d.whyNot = words
    of foController:
      d.value = if book.controller.isSome and book.controller.get >= 0:
        $book.controller.get else: "all"
      (d.change, d.available) = (SweepChange, sweeps or d.value != "all")
      if not d.available: d.whyNot = sweepWhy
    of foVibrator:
      d.value = if book.vibrator.isSome and book.vibrator.get >= 0:
        $book.vibrator.get else: "all"
      (d.change, d.available) = (SweepChange, sweeps or d.value != "all")
      if not d.available: d.whyNot = sweepWhy
    result.add d
